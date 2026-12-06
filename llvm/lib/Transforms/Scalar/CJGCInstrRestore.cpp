//===- CJGCInstrRestore.cpp - -----------------------------------------*- C++
//-*-===//
//
// Copyright (c) Huawei Technologies Co., Ltd. 2026. All rights reserved.
// This source file is part of the Cangjie project, licensed under Apache-2.0
// with Runtime Library Exception.
//
// See https://cangjie-lang.cn/pages/LICENSE for license information.
//
//===----------------------------------------------------------------------===//
//
// This file provides interface to "Cangjie GC Instruction Restore" pass.
//
// This pass will restore load/store to gcread/gcwrite in pass pipeline ending.
//===----------------------------------------------------------------------===//

#include "llvm/Transforms/Scalar/CJGCInstrRestore.h"
#include "llvm/ADT/DenseSet.h"
#include "llvm/ADT/Triple.h"
#include "llvm/Analysis/ValueTracking.h"
#include "llvm/IR/Constants.h"
#include "llvm/IR/Function.h"
#include "llvm/IR/IRBuilder.h"
#include "llvm/IR/InstIterator.h"
#include "llvm/IR/InstrTypes.h"
#include "llvm/IR/Instruction.h"
#include "llvm/IR/Instructions.h"
#include "llvm/IR/Value.h"
#include "llvm/Pass.h"
#include "llvm/Transforms/Scalar.h"
#include "llvm/Transforms/Scalar/CJGCInstrReplace.h"

using namespace llvm;

#define DEBUG_TYPE "CJGCInstrRestore"

PreservedAnalyses CJGCInstrRestore::run(Function &F,
                                        FunctionAnalysisManager &FAM) {
  if (F.hasCangjieGC() && runImpl(F)) {
    return PreservedAnalyses::none();
  }
  return PreservedAnalyses::all();
}

bool CJGCInstrRestore::runImpl(Function &F) {
  LLVM_DEBUG(dbgs() << "CJGCInstrRestore: " << F.getName().str() << " start."
                    << "\n");
  initContainer();
  collectLSInstr(F);
  bool changed = restoreLSInstrToGCInstr();

  LLVM_DEBUG({
    if (changed) {
      dbgs() << "CJGCInstrRestore: " << F.getName().str() << " changed."
             << "\n";
    }
  });

  LLVM_DEBUG(dbgs() << "CJGCInstrRestore: " << F.getName().str() << " end."
                    << "\n");

  return changed;
}

void CJGCInstrRestore::initContainer() {
  LSInstrDispatchMap.clear();
  LoadForGCReadRefs.clear();
  StoreForGCWriteRefs.clear();
  ValueToBasePointer.clear();
  LSInstrDispatchMap[Intrinsic::cj_gcread_ref] = &LoadForGCReadRefs;
  LSInstrDispatchMap[Intrinsic::cj_gcwrite_ref] = &StoreForGCWriteRefs;
}

static bool hasGCInstrMarker(const Instruction &I, StringRef Kind,
                             Intrinsic::ID IID) {
  auto *Tag = I.getMetadata(Kind);
  if (!Tag || Tag->getNumOperands() != 1)
    return false;
  auto *ID = mdconst::dyn_extract<ConstantInt>(Tag->getOperand(0));
  return ID && ID->equalsInt(IID);
}

namespace {

bool operandTypeCheck(Type *Ty) {
  if (!Ty->isPointerTy()) {
    return false;
  }
  auto *PtrTy = dyn_cast<PointerType>(Ty);
  if (PtrTy->getAddressSpace() != 1) {
    return false;
  }
  return true;
}

bool isFromAlloc(Value *V, std::set<Value *> &Visited) {
  auto *Source = getUnderlyingObject(V);
  // A cycle adds no provenance. Continue checking the other incoming values.
  if (!Visited.insert(Source).second)
    return true;
  if (auto *Phi = dyn_cast<PHINode>(Source))
    return llvm::all_of(Phi->incoming_values(), [&](Value *Incoming) {
      return isFromAlloc(Incoming, Visited);
    });
  if (auto *Select = dyn_cast<SelectInst>(Source))
    return isFromAlloc(Select->getTrueValue(), Visited) &&
           isFromAlloc(Select->getFalseValue(), Visited);
  return isa<AllocaInst>(Source);
}

bool shouldRestore(Value *Reference, Value *Slot) {
  if (!operandTypeCheck(Reference->getType()) ||
      !operandTypeCheck(Slot->getType()))
    return false;
  std::set<Value *> Visited;
  return !isFromAlloc(Slot, Visited);
}

Value *castToTargetType(Value *V, IRBuilder<> &IRB, Type *TargetType) {
  if (V->getType() == TargetType) {
    return V;
  }
  auto *VTy = V->getType();
  assert(VTy->isPointerTy() &&
         "invalid type in CJGCInstrRestore pass castToValueOperandType.");
  auto *PtrTy = dyn_cast<PointerType>(VTy);
  auto *TargetPtrTy = dyn_cast<PointerType>(TargetType);
  bool AddressSpaceEqual =
      PtrTy->getAddressSpace() == TargetPtrTy->getAddressSpace();
  Value *Res = nullptr;
  if (!AddressSpaceEqual) {
    if (TargetPtrTy->isOpaque())
      return IRB.CreateAddrSpaceCast(V, TargetType);
    Type *TmpType = PointerType::getWithSamePointeeType(
        TargetPtrTy, PtrTy->getAddressSpace());
    Res = IRB.CreateBitCast(V, TmpType);
    Res = IRB.CreateAddrSpaceCast(Res, TargetType);
  } else {
    Res = IRB.CreateBitCast(V, TargetType);
  }
  return Res;
}

PointerType *getBarrierBaseType(LLVMContext &Ctx) {
  return PointerType::get(Type::getInt8Ty(Ctx), 1);
}

inline Value *castToI8AddrSpace1PtrType(Value *V, IRBuilder<> &IRB) {
  return castToTargetType(V, IRB, getBarrierBaseType(IRB.getContext()));
}

// i8 addrspace(1)* addrspace(1)*
inline Value *castToI8AddrSpace1PtrTypeAddrSpace1PtrType(Value *V, IRBuilder<> &IRB) {
  LLVMContext &Ctx = IRB.getContext();
  return castToTargetType(
      V, IRB, PointerType::get(PointerType::get(Type::getInt8Ty(Ctx), 1), 1));
}

bool isMutThisArg(Argument *Arg) {
  const Function *F = Arg->getParent();
  unsigned ThisIndex = F->hasParamAttribute(0, Attribute::StructRet) ? 1 : 0;
  return F->hasFnAttribute("record_mut") && Arg->getArgNo() == ThisIndex &&
         ThisIndex + 1 < F->arg_size();
}

Value *getLeafBasePointer(Value *Source, const Module &M) {
  if (auto *Arg = dyn_cast<Argument>(Source)) {
    if (isMutThisArg(Arg)) {
      auto *Base = Arg->getParent()->getArg(Arg->getArgNo() + 1);
      if (Base->getType()->isPointerTy())
        return Base;
    }
  }

  LLVMContext &Ctx = M.getContext();
  if (isa<AllocaInst>(Source))
    return ConstantPointerNull::get(getBarrierBaseType(Ctx));
  if (isa<GlobalVariable>(Source)) {
    Triple TT(M.getTargetTriple());
    // Non-Android AArch64 uses the high bit of the field address instead.
    if (!TT.isAArch64() || TT.isAndroid())
      return ConstantExpr::getIntToPtr(ConstantInt::get(Type::getInt64Ty(Ctx), 1),
                                       getBarrierBaseType(Ctx));
  }
  return Source;
}

Value *getBasePointer(Value *Slot, Function *F,
                      SmallDenseMap<Value *, Value *> &ValueToBasePointer) {
  assert(Slot->getType()->isPointerTy() &&
         "Unexpected operand type in getBasePointer!");
  auto *Source = getUnderlyingObject(Slot);
  if (auto *Base = ValueToBasePointer.lookup(Source))
    return Base;

  LLVMContext &Ctx = F->getContext();
  auto *TargetType = getBarrierBaseType(Ctx);
  if (auto *Select = dyn_cast<SelectInst>(Source)) {
    // Cache the result before descending in case an arm leads back via a PHI.
    auto *Placeholder = PoisonValue::get(TargetType);
    auto *BaseSelect = SelectInst::Create(Select->getCondition(), Placeholder,
                                         Placeholder, "", Select);
    ValueToBasePointer[Select] = BaseSelect;
    IRBuilder<> Builder(BaseSelect);
    auto *TrueBase =
        getBasePointer(Select->getTrueValue(), F, ValueToBasePointer);
    auto *FalseBase =
        getBasePointer(Select->getFalseValue(), F, ValueToBasePointer);
    BaseSelect->setTrueValue(castToTargetType(TrueBase, Builder, TargetType));
    BaseSelect->setFalseValue(castToTargetType(FalseBase, Builder, TargetType));
    return BaseSelect;
  }

  auto *Phi = dyn_cast<PHINode>(Source);
  if (!Phi)
    return getLeafBasePointer(Source, *F->getParent());

  auto *BasePhi =
      PHINode::Create(TargetType, Phi->getNumIncomingValues(), "", Phi);
  ValueToBasePointer[Phi] = BasePhi;
  for (unsigned I = 0; I < Phi->getNumIncomingValues(); ++I) {
    auto *Base = getBasePointer(Phi->getIncomingValue(I), F, ValueToBasePointer);
    if (Base->getType() != TargetType) {
      IRBuilder<> Builder(Ctx);
      if (auto *Def = dyn_cast<Instruction>(Base)) {
        BasicBlock *BB = Def->getParent();
        auto It = isa<PHINode>(Def) ? BB->getFirstInsertionPt()
                                   : std::next(Def->getIterator());
        Builder.SetInsertPoint(BB, It);
      } else {
        BasicBlock &Entry = F->getEntryBlock();
        Builder.SetInsertPoint(&Entry, Entry.getFirstInsertionPt());
      }
      Base = castToTargetType(Base, Builder, TargetType);
    }
    BasePhi->addIncoming(Base, Phi->getIncomingBlock(I));
  }
  return BasePhi;
}

void addMetadataToGCInstr(CallBase *RestoreGCInstr, Instruction *Inst) {
  RestoreGCInstr->copyMetadata(*Inst);
  RestoreGCInstr->setMetadata(CJGCInstrReplace::GC_READ_REF_IID, nullptr);
  RestoreGCInstr->setMetadata(CJGCInstrReplace::GC_WRITE_REF_IID, nullptr);
}

bool restoreGCReadRef(SmallVector<Instruction *, 4> *Instrs, SmallDenseMap<Value *, Value *> &ValueToBasePointer) {
  bool Changed = false;
  SmallVector<Instruction *, 4> ToBeErased;
  for (auto *LI : *Instrs) {
    if (shouldRestore(LI, LI->getOperand(0))) {
      Changed = true;
      IRBuilder<> IRB(LI);
      Module *M = IRB.GetInsertBlock()->getModule();
      Function *IntrinsicFunc =
          Intrinsic::getDeclaration(M, Intrinsic::cj_gcread_ref);
      auto *BasePtr = castToI8AddrSpace1PtrType(
          getBasePointer(LI->getOperand(0), LI->getFunction(), ValueToBasePointer), IRB);
      auto *DerivedPtr =
          castToI8AddrSpace1PtrTypeAddrSpace1PtrType(LI->getOperand(0), IRB);
      auto *GCInstr = IRB.CreateCall(IntrinsicFunc, {BasePtr, DerivedPtr});
      addMetadataToGCInstr(GCInstr, LI);
      auto * ReplacerValue = castToTargetType(GCInstr, IRB, LI->getType());
      LI->replaceAllUsesWith(ReplacerValue);
      LI->eraseFromParent();
    }
  }
  return Changed;
}

bool restoreGCWriteRef(SmallVector<Instruction *, 4> *Instrs, SmallDenseMap<Value *, Value *> &ValueToBasePointer) {
  bool Changed = false;
  SmallVector<Instruction *, 4> ToBeErased;
  for (auto *SI : *Instrs) {
    if (shouldRestore(SI->getOperand(0), SI->getOperand(1))) {
      Changed = true;
      IRBuilder<> IRB(SI);
      Module *M = IRB.GetInsertBlock()->getModule();
      Function *IntrinsicFunc =
          Intrinsic::getDeclaration(M, Intrinsic::cj_gcwrite_ref);
      auto *BasePtr = castToI8AddrSpace1PtrType(
          getBasePointer(SI->getOperand(1), SI->getFunction(), ValueToBasePointer), IRB);
      auto *ValuePtr = castToI8AddrSpace1PtrType(SI->getOperand(0), IRB);
      auto *DerivedPtr =
          castToI8AddrSpace1PtrTypeAddrSpace1PtrType(SI->getOperand(1), IRB);
      SmallVector<Value *, 4> Args{ValuePtr, BasePtr, DerivedPtr};
      if (unsigned Strength = cast<StoreInst>(SI)->getCJStoreStrength())
        Args.push_back(IRB.getInt32(Strength));
      auto *GCInstr = IRB.CreateCall(IntrinsicFunc, Args);
      addMetadataToGCInstr(GCInstr, SI);
      ToBeErased.push_back(SI);
    }
  }
  for (auto *I : ToBeErased) {
    I->eraseFromParent();
  }
  return Changed;
}

} // namespace

namespace llvm {

bool canRestoreCJGCInstrBase(Value *Base, Value *Slot, const Module &M) {
  // Match merges on the same incoming edges or select condition before
  // comparing leaf bases. In particular, a PHI may carry a previous
  // iteration's value of an incoming SSA definition.
  using BaseAndSlot = std::pair<Value *, Value *>;
  SmallVector<BaseAndSlot, 8> Worklist{{Base, Slot}};
  SmallDenseSet<BaseAndSlot, 8> Visited;
  while (!Worklist.empty()) {
    auto [Candidate, Field] = Worklist.pop_back_val();
    Candidate = Candidate->stripPointerCasts();
    auto *Source = getUnderlyingObject(Field);
    if (!Visited.insert({Candidate, Source}).second)
      continue;

    if (auto *Phi = dyn_cast<PHINode>(Source)) {
      auto *BasePhi = dyn_cast<PHINode>(Candidate);
      if (!BasePhi || BasePhi->getParent() != Phi->getParent())
        return false;
      for (unsigned I = 0; I < Phi->getNumIncomingValues(); ++I)
        Worklist.emplace_back(
            BasePhi->getIncomingValueForBlock(Phi->getIncomingBlock(I)),
            Phi->getIncomingValue(I));
    } else if (auto *Select = dyn_cast<SelectInst>(Source)) {
      auto *BaseSelect = dyn_cast<SelectInst>(Candidate);
      if (!BaseSelect || BaseSelect->getCondition() != Select->getCondition())
        return false;
      Worklist.emplace_back(BaseSelect->getTrueValue(), Select->getTrueValue());
      Worklist.emplace_back(BaseSelect->getFalseValue(), Select->getFalseValue());
    } else if (Candidate != getLeafBasePointer(Source, M)->stripPointerCasts()) {
      return false;
    }
  }
  return true;
}

} // namespace llvm

void CJGCInstrRestore::dispatchLSInstr(Instruction *Instr) {
  // Use explicit tags when present. LLVM passes can drop arbitrary metadata
  // or introduce scalar accesses, so keep the typed fallback for managed IR.
  // Both paths retain the type and provenance check at restoration.
  if (auto *Store = dyn_cast<StoreInst>(Instr)) {
    if (Store->isSimple() &&
        (hasGCInstrMarker(*Store, CJGCInstrReplace::GC_WRITE_REF_IID,
                          Intrinsic::cj_gcwrite_ref) ||
         operandTypeCheck(Store->getValueOperand()->getType())))
      StoreForGCWriteRefs.push_back(Store);
  } else if (auto *Load = dyn_cast<LoadInst>(Instr)) {
    if (Load->isSimple() &&
        (hasGCInstrMarker(*Load, CJGCInstrReplace::GC_READ_REF_IID,
                          Intrinsic::cj_gcread_ref) ||
         operandTypeCheck(Load->getType())))
      LoadForGCReadRefs.push_back(Load);
  }
}

void CJGCInstrRestore::collectLSInstr(Function &F) {
  for (auto &I : instructions(F))
    dispatchLSInstr(&I);
}

bool CJGCInstrRestore::restoreLSInstrToGCInstr() {
  bool Changed = false;
  for (auto [IID, Instrs] : LSInstrDispatchMap) {
    switch (IID) {
    case Intrinsic::cj_gcread_ref:
      Changed |= restoreGCReadRef(Instrs, ValueToBasePointer);
      break;
    case Intrinsic::cj_gcwrite_ref:
      Changed |= restoreGCWriteRef(Instrs, ValueToBasePointer);
      break;
    default:
      break;
    }
  }
  return Changed;
}
