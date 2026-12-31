//===-- IR/CJStructTypeGCInfo.cpp -- gc info utilities --------------------===//
//
// Copyright (c) Huawei Technologies Co., Ltd. 2025. All rights reserved.
// This source file is part of the Cangjie project, licensed under Apache-2.0
// with Runtime Library Exception.
//
// See https://cangjie-lang.cn/pages/LICENSE for license information.
//
//===----------------------------------------------------------------------===//
//
// This file contains utility functions to generate gc info for llvm types
//
//===----------------------------------------------------------------------===//

#include "llvm/IR/CJStructTypeGCInfo.h"
#include "llvm/ADT/SmallPtrSet.h"
#include "llvm/ADT/SmallVector.h"
#include "llvm/TargetParser/Triple.h"

#include "llvm/IR/CJIntrinsics.h"
#include "llvm/IR/GlobalValue.h"
#include "llvm/IR/Instructions.h"
#include "llvm/IR/IntrinsicInst.h"
#include "llvm/IR/Intrinsics.h"
#include "llvm/IR/Operator.h"
#include "llvm/Support/ErrorHandling.h"
#include <limits>

using namespace llvm;

bool llvm::isCJPlainStorage(const Value *Ptr) {
  if (!Ptr)
    return false;
  SmallVector<const Value *, 8> Worklist{Ptr};
  SmallPtrSet<const Value *, 16> Seen;
  bool SawPlainLeaf = false;
  while (!Worklist.empty()) {
    const Value *V = Worklist.pop_back_val();
    if (!Seen.insert(V).second)
      continue;
    auto *PTy = dyn_cast<PointerType>(V->getType());
    if (!PTy)
      return false;

    if (auto *Phi = dyn_cast<PHINode>(V)) {
      if (Phi->getNumIncomingValues() == 0)
        return false;
      for (const Value *Incoming : Phi->incoming_values())
        Worklist.push_back(Incoming);
      continue;
    }
    if (auto *Sel = dyn_cast<SelectInst>(V)) {
      Worklist.push_back(Sel->getTrueValue());
      Worklist.push_back(Sel->getFalseValue());
      continue;
    }
    if (auto *GEP = dyn_cast<GEPOperator>(V)) {
      Worklist.push_back(GEP->getPointerOperand());
      continue;
    }
    if (auto *II = dyn_cast<IntrinsicInst>(V)) {
      switch (II->getIntrinsicID()) {
      case Intrinsic::ptrmask:
      case Intrinsic::launder_invariant_group:
      case Intrinsic::strip_invariant_group:
        Worklist.push_back(II->getArgOperand(0));
        continue;
      default:
        break;
      }
    }
    if (auto *Op = dyn_cast<Operator>(V)) {
      switch (Op->getOpcode()) {
      case Instruction::Select:
        Worklist.push_back(Op->getOperand(1));
        Worklist.push_back(Op->getOperand(2));
        continue;
      case Instruction::IntToPtr:
        return false;
      case Instruction::AddrSpaceCast: {
        const Value *Src = Op->getOperand(0);
        auto *SrcTy = dyn_cast<PointerType>(Src->getType());
        if (!SrcTy || SrcTy->getAddressSpace() == 1)
          return false;
        Worklist.push_back(Src);
        continue;
      }
      case Instruction::BitCast:
      case Instruction::Freeze:
        Worklist.push_back(Op->getOperand(0));
        continue;
      default:
        break;
      }
    }
    if (isa<AllocaInst>(V)) {
      SawPlainLeaf = true;
      continue;
    }
    // Fail closed for every non-alloca leaf (including GlobalValue, null,
    // undef, and arbitrary AS0 arguments/calls/loads which may alias globals).
    return false;
  }
  return SawPlainLeaf;
}

bool llvm::isCJMutThisArg(const Argument *Arg) {
  if (!Arg)
    return false;
  const Function *F = Arg->getParent();
  unsigned ThisIndex = F->hasParamAttribute(0, Attribute::StructRet) ? 1 : 0;
  auto IsAS1Ptr = [](Type *Ty) {
    auto *PT = dyn_cast<PointerType>(Ty);
    return PT && PT->getAddressSpace() == 1;
  };
  return F->hasFnAttribute("record_mut") && Arg->getArgNo() == ThisIndex &&
         ThisIndex + 1 < F->arg_size() && IsAS1Ptr(Arg->getType()) &&
         IsAS1Ptr(F->getArg(ThisIndex + 1)->getType());
}

bool llvm::isManagedAS1RefLoad(const LoadInst &LI) {
  if (!LI.isSimple())
    return false;
  auto *ValTy = dyn_cast<PointerType>(LI.getType());
  if (!ValTy || ValTy->getAddressSpace() != 1)
    return false;
  if (LI.getPointerAddressSpace() != 1)
    return false;
  if (LI.getMetadata("cj.colored.value") || LI.getMetadata("cj.plain.slot"))
    return false;
  return !isCJPlainStorage(LI.getPointerOperand());
}

bool llvm::isManagedAS1RefStore(const StoreInst &SI) {
  if (!SI.isSimple())
    return false;
  auto *ValTy = dyn_cast<PointerType>(SI.getValueOperand()->getType());
  if (!ValTy || ValTy->getAddressSpace() != 1)
    return false;
  if (SI.getPointerAddressSpace() != 1)
    return false;
  if (SI.getMetadata("cj.plain.slot"))
    return false;
  return !isCJPlainStorage(SI.getPointerOperand());
}

bool llvm::isManagedAS1RefAccess(const Instruction &I) {
  if (const auto *LI = dyn_cast<LoadInst>(&I))
    return isManagedAS1RefLoad(*LI);
  if (const auto *SI = dyn_cast<StoreInst>(&I))
    return isManagedAS1RefStore(*SI);
  return false;
}

StructType *llvm::getCJLayoutStructType(const MDNode *MD) {
  if (!MD || MD->getNumOperands() != 1)
    return nullptr;
  auto *CM = dyn_cast_or_null<ConstantAsMetadata>(MD->getOperand(0).get());
  if (!CM)
    return nullptr;
  return dyn_cast_or_null<StructType>(CM->getType());
}

MDNode *llvm::createCJLayoutMetadata(StructType *ST) {
  assert(ST && "Expected non-null StructType for layout metadata");
  return MDNode::get(ST->getContext(),
                     {ConstantAsMetadata::get(UndefValue::get(ST))});
}

static StructType *lookupParamLayoutMD(const MDNode *MD, unsigned ArgNo) {
  if (!MD || (MD->getNumOperands() % 2) != 0)
    return nullptr;
  for (unsigned I = 0, E = MD->getNumOperands(); I < E; I += 2) {
    auto *IdxCM = dyn_cast_or_null<ConstantAsMetadata>(MD->getOperand(I).get());
    auto *IdxCI =
        IdxCM ? dyn_cast<ConstantInt>(IdxCM->getValue()) : nullptr;
    if (!IdxCI || IdxCI->getZExtValue() != ArgNo)
      continue;
    auto *TyCM =
        dyn_cast_or_null<ConstantAsMetadata>(MD->getOperand(I + 1).get());
    return TyCM ? dyn_cast_or_null<StructType>(TyCM->getType()) : nullptr;
  }
  return nullptr;
}

static MDNode *updateParamLayoutMD(LLVMContext &C, const MDNode *OldMD,
                                   unsigned ArgNo, StructType *ST) {
  SmallVector<Metadata *, 8> Ops;
  bool Replaced = false;
  if (OldMD && (OldMD->getNumOperands() % 2) == 0) {
    for (unsigned I = 0, E = OldMD->getNumOperands(); I < E; I += 2) {
      auto *IdxCM =
          dyn_cast_or_null<ConstantAsMetadata>(OldMD->getOperand(I).get());
      auto *IdxCI =
          IdxCM ? dyn_cast<ConstantInt>(IdxCM->getValue()) : nullptr;
      if (IdxCI && IdxCI->getZExtValue() == ArgNo) {
        if (ST) {
          Ops.push_back(IdxCM);
          Ops.push_back(ConstantAsMetadata::get(UndefValue::get(ST)));
        }
        Replaced = true;
      } else {
        Ops.push_back(OldMD->getOperand(I).get());
        Ops.push_back(OldMD->getOperand(I + 1).get());
      }
    }
  }
  if (!Replaced && ST) {
    Ops.push_back(ConstantAsMetadata::get(
        ConstantInt::get(Type::getInt32Ty(C), ArgNo)));
    Ops.push_back(ConstantAsMetadata::get(UndefValue::get(ST)));
  }
  return Ops.empty() ? nullptr : MDNode::get(C, Ops);
}

StructType *llvm::getCJParamLayout(const Function *F, unsigned ArgNo) {
  if (!F)
    return nullptr;
  return lookupParamLayoutMD(F->getMetadata("cj.param.layouts"), ArgNo);
}

void llvm::setCJParamLayout(Function &F, unsigned ArgNo, StructType *ST) {
  MDNode *NewMD = updateParamLayoutMD(F.getContext(),
                                      F.getMetadata("cj.param.layouts"), ArgNo,
                                      ST);
  F.setMetadata("cj.param.layouts", NewMD);
}

StructType *llvm::getCJCallParamLayout(const CallBase *CB, unsigned ArgNo) {
  if (!CB)
    return nullptr;
  return lookupParamLayoutMD(CB->getMetadata("cj.param.layouts"), ArgNo);
}

void llvm::setCJCallParamLayout(CallBase &CB, unsigned ArgNo, StructType *ST) {
  MDNode *NewMD = updateParamLayoutMD(CB.getContext(),
                                      CB.getMetadata("cj.param.layouts"), ArgNo,
                                      ST);
  CB.setMetadata("cj.param.layouts", NewMD);
}

static MDNode *remapParamLayoutMD(LLVMContext &C, const MDNode *OldMD,
                                  ArrayRef<int> OldToNewArgNo,
                                  bool PreserveTrailingVarArgs,
                                  unsigned NewFixedArgCount) {
  if (!OldMD || (OldMD->getNumOperands() % 2) != 0)
    return nullptr;
  SmallVector<Metadata *, 8> Ops;
  for (unsigned I = 0, E = OldMD->getNumOperands(); I < E; I += 2) {
    auto *IdxCM =
        dyn_cast_or_null<ConstantAsMetadata>(OldMD->getOperand(I).get());
    auto *IdxCI = IdxCM ? dyn_cast<ConstantInt>(IdxCM->getValue()) : nullptr;
    if (!IdxCI)
      continue;
    uint64_t OldIdx = IdxCI->getZExtValue();
    unsigned NewIdx = 0;
    if (OldIdx < OldToNewArgNo.size()) {
      if (OldToNewArgNo[OldIdx] < 0)
        continue;
      NewIdx = static_cast<unsigned>(OldToNewArgNo[OldIdx]);
    } else if (PreserveTrailingVarArgs) {
      NewIdx = NewFixedArgCount +
               static_cast<unsigned>(OldIdx - OldToNewArgNo.size());
    } else {
      continue;
    }
    Ops.push_back(ConstantAsMetadata::get(
        ConstantInt::get(Type::getInt32Ty(C), NewIdx)));
    Ops.push_back(OldMD->getOperand(I + 1).get());
  }
  return Ops.empty() ? nullptr : MDNode::get(C, Ops);
}

void llvm::remapCJParamLayouts(Function &NewF, const Function &OldF,
                               ArrayRef<int> OldToNewArgNo) {
  const MDNode *OldMD = OldF.getMetadata("cj.param.layouts");
  if (!OldMD && !NewF.getMetadata("cj.param.layouts"))
    return;
  MDNode *NewMD =
      remapParamLayoutMD(NewF.getContext(), OldMD, OldToNewArgNo, false, 0);
  NewF.setMetadata("cj.param.layouts", NewMD);
}

void llvm::remapCJCallParamLayouts(CallBase &NewCB, const CallBase &OldCB,
                                   ArrayRef<int> OldToNewArgNo,
                                   bool PreserveTrailingVarArgs,
                                   unsigned NewFixedArgCount) {
  const MDNode *OldMD = OldCB.getMetadata("cj.param.layouts");
  if (!OldMD)
    return;
  MDNode *NewMD =
      remapParamLayoutMD(NewCB.getContext(), OldMD, OldToNewArgNo,
                         PreserveTrailingVarArgs, NewFixedArgCount);
  NewCB.setMetadata("cj.param.layouts", NewMD);
}

StructType *llvm::getCJExtensionDefLayout(LLVMContext &C) {
  Type *Int8PtrTy = PointerType::get(C, 0);
  // Matches runtime ExtensionData (ExtensionData.h, ATTR_PACKED(4)) and
  // CGType::GetOrCreateExtensionDefType.
  return StructType::get(C, {Type::getInt32Ty(C), Type::getInt8Ty(C),
                             Type::getInt8Ty(C), Type::getInt16Ty(C), Int8PtrTy,
                             Int8PtrTy, Int8PtrTy, Int8PtrTy});
}

Type *llvm::getCJPointeeType(const Value *V, const Instruction *Site) {
  if (!V || !V->getType()->isPointerTy())
    return nullptr;
  if (Site) {
    if (auto *AggMD = Site->getMetadata(LLVMContext::MD_cj_agg))
      return getCJLayoutStructType(AggMD);
  }

  // stripPointerCasts also strips zero-index GEPs. Even the first field
  // of a struct can have a different type from the enclosing allocation.
  while (isa<BitCastOperator, AddrSpaceCastOperator>(V)) {
    V = cast<Operator>(V)->getOperand(0);
    if (!V->getType()->isPointerTy())
      return nullptr;
  }
  if (auto *AI = dyn_cast<AllocaInst>(V))
    return AI->getAllocatedType();
  if (auto *GV = dyn_cast<GlobalValue>(V))
    return GV->getValueType();
  if (auto *GEP = dyn_cast<GEPOperator>(V))
    return GEP->getResultElementType();
  if (auto *Arg = dyn_cast<Argument>(V)) {
    if (auto *Ty = Arg->getParamStructRetType())
      return Ty;
    if (auto *Ty = Arg->getParamByValType())
      return Ty;
    // Known-size Cangjie value parameters retain their layout via function-level
    // !cj.param.layouts metadata when opaque pointers erase the pointee type.
    if (Arg->getType()->isPointerTy() &&
        Arg->getType()->getPointerAddressSpace() == 0) {
      if (auto *ST = getCJParamLayout(Arg->getParent(), Arg->getArgNo())) {
        SmallPtrSet<Type *, 8> Visited;
        if (ST->isSized(&Visited))
          return ST;
      }
    }
  }
  if (auto *CB = dyn_cast<CallBase>(V)) {
    if (auto *Ty = getCJLayoutStructType(CB->getMetadata("gc_type")))
      return Ty;
    if (CB->getIntrinsicID() == Intrinsic::cj_malloc_object ||
        CB->getIntrinsicID() == Intrinsic::cj_malloc_array) {
      auto *TI = dyn_cast<GlobalVariable>(
          CB->getArgOperand(0)->stripPointerCasts());
      if (TI)
        if (auto *Ty = getCJLayoutStructType(TI->getMetadata("RelatedType")))
          return Ty;
    }
  }
  return getCJTypedPointeeType(cast<PointerType>(V->getType()));
}

// Recover the complete named record from native stack or global storage.
// All native operands must agree on the layout and the full copy size.
static StructType *getCopiedStructType(const CallBase &Call) {
  using namespace cangjie;
  const DataLayout &DL = Call.getModule()->getDataLayout();
  auto *Size = dyn_cast<ConstantInt>(getSize(&Call));
  if (!Size)
    return nullptr;
  StructType *Found = nullptr;
  for (Value *Arg : {getSource(&Call), getDest(&Call)}) {
    if (Arg->getType()->getPointerAddressSpace() != 0)
      continue;
    const Value *Base = Arg->stripPointerCasts();
    Type *Ty = nullptr;
    if (auto *AI = dyn_cast<AllocaInst>(Base))
      Ty = AI->isArrayAllocation() ? nullptr : AI->getAllocatedType();
    else if (auto *GV = dyn_cast<GlobalVariable>(Base))
      Ty = GV->getValueType();
    auto *Cand = dyn_cast_or_null<StructType>(Ty);
    if (!Cand || !Cand->hasName() || !Cand->isSized())
      return nullptr;
    TypeSize Bytes = DL.getTypeAllocSize(Cand);
    if (Bytes.isScalable() || Size->getValue() != Bytes.getFixedValue() ||
        (Found && Found != Cand))
      return nullptr;
    Found = Cand;
  }
  return Found;
}

Constant *CJStructTypeGCInfo::getOrInsertStructBarrierGCTib(
    const CallBase &Call, StringRef PassName) {
  StructType *ST = nullptr;
  if (const MDNode *MD = Call.getMetadata(LLVMContext::MD_cj_agg)) {
    ST = getCJLayoutStructType(MD);
    if (!ST)
      report_fatal_error(PassName + ": malformed AggType", false);
    if (!ST->isSized())
      report_fatal_error(PassName + ": unsized AggType", false);
  }

  // A non-static barrier can omit AggType when the copied operands prove
  // a concrete struct layout of the barrier's size.
  if (!ST) {
    ST = getCopiedStructType(Call);
    if (!ST) {
      report_fatal_error(PassName + ": missing AggType of '" +
                             Call.getCalledFunction()->getName() + "' in '" +
                             Call.getFunction()->getName() +
                             "', and the copy does not prove a struct layout "
                             "of its size",
                         /*gen_crash_diag=*/false);
    }
  }

  auto &Info = getOrInsertTypeGCInfo(ST);
  std::string KeyStr = Info.BMInfo.BMStr;
  unsigned AlignPad = ((KeyStr.length() + 7) & (~7u)) - KeyStr.length();
  if (AlignPad != 0)
    KeyStr.append(AlignPad, '0');
  std::string BitMapName = ".cj.bitmap.";
  static constexpr char Hex[] = "0123456789abcdef";
  for (unsigned I = 0; I < KeyStr.length(); I += 8) {
    uint8_t Byte = 0;
    for (unsigned B = 0; B < 8; ++B)
      if (KeyStr[I + B] == '1')
        Byte |= static_cast<uint8_t>(1u << B);
    BitMapName.push_back(Hex[Byte >> 4]);
    BitMapName.push_back(Hex[Byte & 0xf]);
  }

  Type *DstType = PointerType::get(M.getContext(), 0);
  Constant *BitMapGV =
      getOrInsertBitMap(Info.BMInfo.BMStr, DstType, BitMapName);
  assert(BitMapGV && "BitMapGV get or insert fail");
  return BitMapGV;
}

TypeGCInfo &CJStructTypeGCInfo::getOrInsertTypeGCInfo(StructType *ST,
                                                      bool IsArrayType) {
  auto Itr = Type2GCInfo.find(ST);
  if (Itr != Type2GCInfo.end()) {
    return Itr->second;
  }

  if (IsArrayType) {
    return insertArrayTypeGCInfo(ST);
  }
  return insertNonArrayTypeGCInfo(ST);
}

TypeGCInfo &CJStructTypeGCInfo::insertArrayTypeGCInfo(StructType *ST) {
  // 2: ArrayLaout.xxx = type {%ArrayBase, [0 x type(i8*|prim|struct)]}
  assert(ST->getNumElements() == 2 && "ArrayLayout's elemNums should be 2");
  auto *AT = dyn_cast<ArrayType>(ST->getElementType(1));
  assert(AT != nullptr && "ArrayLayout[1] should be ArrayType");

  auto ElemType = AT->getArrayElementType();
  // set size to element's size
  uint64_t ElemSize = DL.getTypeAllocSize(ElemType).getFixedValue();
  if (ElemSize > std::numeric_limits<uint32_t>::max())
    report_fatal_error("Cangjie GC array element size exceeds 32-bit limit");
  Type2GCInfo[ST].ObjSize = static_cast<uint32_t>(ElemSize);
  auto Itr = Type2GCInfo.find(ST);
  Itr->second.ElementType = ElemType;
  StructType *ElemST = nullptr;
  if (ElemType->isStructTy()) {
    ElemST = dyn_cast<StructType>(ElemType);
  } else if (ElemType->isArrayTy()) {
    uint64_t NumElements = ElemType->getArrayNumElements();
    SmallVector<Type *, 8> Elements(NumElements,
                                    ElemType->getArrayElementType());
    ElemST = StructType::get(M.getContext(), Elements);
  } else if (auto *VT = dyn_cast<VectorType>(ElemType)) {
    if (isReferenceType(VT->getElementType()))
      ElemST = StructType::get(M.getContext(), ArrayRef<Type *>(ElemType));
  }
  // structArray' BitMap is element struct's BitMap
  if (ElemST != nullptr) {
    auto &ElemTypeGCInfo = getOrInsertTypeGCInfo(ElemST);
    Itr->second.BMInfo = ElemTypeGCInfo.BMInfo;
  } else if (isReferenceType(ElemType)) {
    Itr->second.BMInfo.HasRef = true;
  }
  return Itr->second;
}

static bool containsReferenceType(Type *Ty) {
  if (Ty->isPointerTy())
    return Ty->getPointerAddressSpace() == 1;
  if (auto *ST = dyn_cast<StructType>(Ty))
    return llvm::any_of(ST->elements(), containsReferenceType);
  if (auto *AT = dyn_cast<ArrayType>(Ty))
    return containsReferenceType(AT->getElementType());
  if (auto *VT = dyn_cast<VectorType>(Ty))
    return containsReferenceType(VT->getElementType());
  return false;
}

void CJStructTypeGCInfo::getOrInsertArrayTypeGCInfo(
    ArrayType *AT, BitMapInfo &BMInfo, uint64_t &CurSize) {
  uint64_t NumElements = AT->getArrayNumElements();
  Type *ET = AT->getArrayElementType();
  if (!containsReferenceType(ET)) {
    CurSize += NumElements * DL.getTypeAllocSize(ET).getFixedValue();
    return;
  }
  for (uint64_t Idx = 0; Idx < NumElements; ++Idx) {
    if (ET->isArrayTy()) {
      getOrInsertArrayTypeGCInfo(cast<ArrayType>(ET), BMInfo, CurSize);
      continue;
    }
    fillBMInfo(ET, BMInfo, CurSize);
  }
}

void CJStructTypeGCInfo::fillBMInfo(Type *Ty, BitMapInfo &BMInfo,
                                    uint64_t &CurSize) {
  uint64_t BaseOff = CurSize;
  if (auto *SubST = dyn_cast<StructType>(Ty)) { // it is a value type
    // Walk nested fields using the accumulated true outer byte offset so
    // packed inner structs embedded at unaligned outer offsets (whose leaf
    // reference fields are still PtrSize-aligned in the outer struct) record
    // exact offsets, matching CJMetadata.cpp::processAggregateTypeOffsets.
    const StructLayout *SubSL = DL.getStructLayout(SubST);
    for (unsigned Idx = 0, E = SubST->getNumElements(); Idx < E; ++Idx) {
      uint64_t FieldOff = BaseOff + SubSL->getElementOffset(Idx);
      Type *ElemTy = SubST->getElementType(Idx);
      if (auto *AT = dyn_cast<ArrayType>(ElemTy)) {
        getOrInsertArrayTypeGCInfo(AT, BMInfo, FieldOff);
      } else {
        fillBMInfo(ElemTy, BMInfo, FieldOff);
      }
    }
  } else if (auto *AT = dyn_cast<ArrayType>(Ty)) {
    uint64_t ElemOff = BaseOff;
    getOrInsertArrayTypeGCInfo(AT, BMInfo, ElemOff);
  } else if (auto *VT = dyn_cast<VectorType>(Ty)) {
    Type *ElemTy = VT->getElementType();
    if (isReferenceType(ElemTy)) {
      auto *FVT = dyn_cast<FixedVectorType>(VT);
      if (!FVT)
        report_fatal_error(
            "Scalable vector of GC pointers is unsupported in Cangjie GC "
            "layout");
      uint64_t ElemSize = DL.getTypeAllocSize(ElemTy).getFixedValue();
      for (unsigned Idx = 0, E = FVT->getNumElements(); Idx < E; ++Idx) {
        uint64_t LaneOff = BaseOff + Idx * ElemSize;
        if (LaneOff % PtrSize != 0)
          report_fatal_error(
              "Cangjie GC reference field offset must be pointer-size aligned");
        BMInfo.BMStr[LaneOff / PtrSize] = '1';
        BMInfo.HasRef = true;
      }
    }
  } else if (isReferenceType(Ty)) {
    if (BaseOff % PtrSize != 0)
      report_fatal_error(
          "Cangjie GC reference field offset must be pointer-size aligned");
    // set 1 for addr pointer
    BMInfo.BMStr[BaseOff / PtrSize] = '1';
    BMInfo.HasRef = true;
  }
  CurSize = BaseOff + DL.getTypeAllocSize(Ty).getFixedValue();
}

TypeGCInfo &CJStructTypeGCInfo::insertNonArrayTypeGCInfo(StructType *ST) {
  const StructLayout *SL = DL.getStructLayout(ST);
  // init new TypeGCInfo
  TypeGCInfo &Info = Type2GCInfo[ST];
  uint64_t SizeInBytes = SL->getSizeInBytes();
  if (SizeInBytes > std::numeric_limits<uint32_t>::max())
    report_fatal_error("Cangjie GC struct size exceeds 32-bit limit");
  Info.ObjSize = static_cast<uint32_t>(SizeInBytes);
  Info.BMInfo.HasRef = false;
  // 1 bit represent 1 PtrSize(4 bytes or 8 bytes)
  uint64_t NumSlots =
      (SizeInBytes + static_cast<uint64_t>(PtrSize) - 1) / PtrSize;
  Info.BMInfo.BMStr = std::string(NumSlots, '0');
  uint64_t CurSize = 0;
  for (unsigned Idx = 0, E = ST->getNumElements(); Idx < E; ++Idx) {
    auto *SubType = ST->getElementType(Idx);
    CurSize = SL->getElementOffset(Idx);

    if (auto AT = dyn_cast<ArrayType>(SubType)) {
      getOrInsertArrayTypeGCInfo(AT, Info.BMInfo, CurSize);
    } else {
      fillBMInfo(SubType, Info.BMInfo, CurSize);
    }
  }
  if (!Info.BMInfo.HasRef) {
    Info.BMInfo.BMStr = std::string();
  }

  uint64_t AlignSize = CurSize;
  if (!ST->isPacked()) {
    auto STAlign = DL.getABITypeAlign(ST).value();
    AlignSize = (AlignSize + STAlign - 1) & (~(STAlign - 1));
  }
  assert(CurSize == Info.ObjSize || AlignSize == Info.ObjSize);
  return Info;
}

Constant *CommonBitmap::insertBitMapU64(const std::string &BMStr,
                                        Type *CommonBMType) {
  uint64_t Value = 0;
  for (unsigned I = 0, J = BMStr.length(); I < J; ++I) {
    if (BMStr[I] == '1') {
      Value |= (uint64_t)1 << I;
    }
  }
  Value |= (uint64_t)1 << 63;
  auto bitmap = ConstantInt::get(Type::getInt64Ty(M.getContext()), Value);
  return ConstantExpr::getIntToPtr(bitmap, CommonBMType);
}

Constant *CommonBitmap::insertBitMapGV(const std::string &BMStr,
                                       Type *CommonBMType,
                                       const std::string &BitMapName) {
  std::string GVName =
      StringRef(BitMapName).starts_with(".cj.bitmap.")
          ? BitMapName
          : (BitMapName + ".bitmap");
  if (auto *Existing = M.getNamedGlobal(GVName))
    return ConstantExpr::getBitCast(Existing, CommonBMType);

  unsigned BodySize = BMStr.length() / 8; // 8: to calculate Bytes
  // create ST: {int32, int8[]}
  SmallVector<Type *, 8> TypeBody(BodySize + 1,
                                  Type::getInt8Ty(M.getContext()));
  TypeBody[0] = Type::getInt32Ty(M.getContext());
  auto *BMType =
      llvm::StructType::create(M.getContext(), TypeBody, "BitMapInstance");
  // creat bitMap global value
  SmallVector<Constant *, 8> BMBody(BodySize + 1); // 8: preset size of vector
  int CurIdx = 0;
  BMBody[CurIdx++] =
      ConstantInt::get(Type::getInt32Ty(M.getContext()), BodySize);
  unsigned Value = 0;
  for (unsigned I = 0, J = BMStr.length(); I < J; ++I) {
    if (BMStr[I] == '1') {
      Value |= 1 << (I % 8); // 8: string to char, 8 bits of every char
    }
    if ((I + 1) % 8 == 0) { // 8: string to char, 8 bits of every char
      BMBody[CurIdx++] =
          ConstantInt::get(Type::getInt8Ty(M.getContext()), Value);
      Value = 0;
    }
  }

  auto *BMGlobalVariable =
      cast<GlobalVariable>(M.getOrInsertGlobal(GVName, BMType));
  BMGlobalVariable->setInitializer(ConstantStruct::get(BMType, BMBody));
  BMGlobalVariable->setLinkage(GlobalVariable::LinkOnceODRLinkage);
  BMGlobalVariable->setVisibility(GlobalVariable::HiddenVisibility);
  BMGlobalVariable->addAttribute("CFileGCTib");
  return ConstantExpr::getBitCast(BMGlobalVariable, CommonBMType);
}

Constant *CommonBitmap::getOrInsertBitMap(const std::string &BMStr,
                                          Type *CommonBMType,
                                          const std::string &BitMapName) {
  std::string KeyStr = BMStr;
  unsigned KeyStrLen = KeyStr.length();
  // 7: aligned to 8
  unsigned AlignStrLen = ((KeyStrLen + 7) & (~7)) - KeyStrLen;
  if (AlignStrLen != 0) {
    KeyStr += std::string(AlignStrLen, '0');
  }

  auto Itr = BitMapStr2Constant.find(KeyStr);
  // use first generated bitmap const's name for all same bitmap in the module
  if (Itr != BitMapStr2Constant.end()) {
    return Itr->second;
  }

  Constant *BMConst = nullptr;
  if (BMStr.length() < 64 && !Triple(M.getTargetTriple()).isArch32Bit()) {
    BMConst = insertBitMapU64(BMStr, CommonBMType);
  } else {
    BMConst = insertBitMapGV(KeyStr, CommonBMType, BitMapName);
  }

  BitMapStr2Constant[KeyStr] = BMConst;
  return BMConst;
}
