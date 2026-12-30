//===-- CJStackPointerInserter.cpp - Cangjie Insert Stack Pointers---------===//
//
// Copyright (c) Huawei Technologies Co., Ltd. 2025. All rights reserved.
// This source file is part of the Cangjie project, licensed under Apache-2.0
// with Runtime Library Exception.
//
// See https://cangjie-lang.cn/pages/LICENSE for license information.
//
//===----------------------------------------------------------------------===//
//
// This file implements the High-performance stack-pointers analysis pass. For
// each statepoint machine instruction in the function, this pass calculates
// the set of stack pointers that are lived after the instruction (i.e., the
// instruction calculates the stack pointer that may be used after the
// instruction, these stack pointers may be in registers or stack slots).
//
//===----------------------------------------------------------------------===//

#include "llvm/CodeGen/CJStackPointerInserter.h"
#include "llvm/ADT/DenseMap.h"
#include "llvm/ADT/DenseSet.h"
#include "llvm/ADT/PostOrderIterator.h"
#include "llvm/ADT/StringSwitch.h"
#include "llvm/Analysis/ValueTracking.h"
#include "llvm/CodeGen/CJMetadata.h"
#include "llvm/CodeGen/MachineDominators.h"
#include "llvm/CodeGen/MachineFrameInfo.h"
#include "llvm/CodeGen/MachineInstr.h"
#include "llvm/CodeGen/MachineInstrBuilder.h"
#include "llvm/CodeGen/MachineRegisterInfo.h"
#include "llvm/CodeGen/Passes.h"
#include "llvm/CodeGen/PseudoSourceValue.h"
#include "llvm/CodeGen/TargetInstrInfo.h"
#include "llvm/CodeGen/TargetLowering.h"
#include "llvm/CodeGen/TargetOpcodes.h"
#include "llvm/IR/CJStructTypeGCInfo.h"
#include "llvm/IR/Instructions.h"
#include "llvm/IR/Statepoint.h"
#include "llvm/MC/MCAsmInfo.h"
#include "llvm/Support/Debug.h"
#include "llvm/Support/ErrorHandling.h"
#include "llvm/Support/raw_ostream.h"
#include "llvm/Target/TargetMachine.h"
#include <algorithm>
#include <limits>
#include <queue>

using namespace llvm;

namespace llvm {
extern cl::opt<bool> EnableStackGrow;
}

char CJStackPointerInserter::ID = 0;
char &llvm::CJStackPointerInserterID = CJStackPointerInserter::ID;
void llvm::initializeCJStackPointerInserterPass(PassRegistry &) {}
namespace {
static RegisterPass<CJStackPointerInserter> X("cangjie-stack-pointer-inserter", "Cangjie Stack Pointers Inserter", false, false);

// Output log information and terminate the program.
void Check(bool Condition, const Twine &Message) {
  if (!Condition) {
    dbgs() << "CJStackPointerInserter-Check: " << Message << "\n";
    report_fatal_error("Broken function found, compilation aborted!");
  }
}

// Incoming stack arguments are identified by their ABI byte offset. Other
// fixed objects (or an unused argument) can break allocation-order numbering.
std::optional<int> findPointerArgFI(const MachineFrameInfo &MFI, int64_t Offset) {
  std::optional<int> Result;
  for (int FI = MFI.getObjectIndexBegin(); FI < 0; ++FI) {
    if (MFI.isDeadObjectIndex(FI))
      continue;
    int64_t Start = MFI.getObjectOffset(FI), Size = MFI.getObjectSize(FI);
    if (Start >= Offset + 8 || Start + Size <= Offset)
      continue;
    if (Result || Start != Offset || Size != 8 || MFI.isSpillSlotObjectIndex(FI))
      return std::nullopt;
    Result = FI;
  }
  return Result;
}

// StackMaps encodes stack-pointer slots as 8-byte steps from the frame base
// and aborts on any other offset (see calculateStackSlots). Fixed objects
// already have their final offsets. A non-fixed object can still be aligned by
// prologue/epilogue insertion unless the local stack block has laid it out.
bool canAlignStackPtrSlot(const MachineFrameInfo &MFI, int FI,
                          int64_t ByteOffset) {
  if (ByteOffset % 8 != 0)
    return false;
  if (MFI.isFixedObjectIndex(FI))
    return (MFI.getObjectOffset(FI) + ByteOffset) % 8 == 0;
  if (MFI.getUseLocalStackAllocationBlock() && MFI.isObjectPreAllocated(FI))
    return MFI.getObjectAlign(FI) >= Align(8);
  return true;
}

// Map a DWARF register number to the target's pointer-sized physical register.
// On AArch64, getLLVMRegNum(0..8, false) returns 32-bit W0..W8 whose pointer
// super-register in GPR64sp is X0..X8.
static MCPhysReg getPointerRegFromDwarf(const TargetRegisterInfo *TRI,
                                        unsigned DwarfReg) {
  std::optional<MCRegister> R = TRI->getLLVMRegNum(DwarfReg, false);
  if (!R)
    return 0;
  const TargetRegisterClass *PointerRC = TRI->getPointerRegClass();
  if (PointerRC->contains(*R))
    return R->id();
  for (MCPhysReg Super : TRI->superregs(*R)) {
    if (PointerRC->contains(Super))
      return Super;
  }
  return 0;
}

// Integer argument registers of the Cangjie calling convention, in assignment
// order. This matches X86RegisterInfo::getArgRegs / AArch64RegisterInfo::
// getArgRegs of the LLVM 15 fork. The ABI DWARF numbers are mapped through
// TargetRegisterInfo, so the target-independent pass needs no target enums.
static SmallVector<MCPhysReg, 8> getCJArgRegs(const MachineFunction &MF,
                                              const TargetRegisterInfo *TRI) {
  const Triple &TT = MF.getTarget().getTargetTriple();
  ArrayRef<unsigned> Dwarf;
  // SysV x86-64: rdi, rsi, rdx, rcx, r8, r9.
  static const unsigned X86SysV[] = {5, 4, 1, 2, 8, 9};
  // Win64: rcx, rdx, r8, r9.
  static const unsigned X86Win64[] = {2, 1, 8, 9};
  // AAPCS64: x0-x7.
  static const unsigned AArch64[] = {0, 1, 2, 3, 4, 5, 6, 7};
  if (TT.isX86() && TT.isArch64Bit())
    Dwarf = MF.getTarget().getMCAsmInfo().usesWindowsCFI()
                ? ArrayRef<unsigned>(X86Win64)
                : ArrayRef<unsigned>(X86SysV);
  else if (TT.isAArch64())
    Dwarf = AArch64;
  SmallVector<MCPhysReg, 8> Regs;
  for (unsigned D : Dwarf) {
    MCPhysReg R = getPointerRegFromDwarf(TRI, D);
    if (!R)
      return {};
    Regs.push_back(R);
  }
  return Regs;
}

// AArch64 passes the sret pointer in x8 (DWARF 8).
static MCPhysReg getCJSRetReg(const TargetRegisterInfo *TRI) {
  return getPointerRegFromDwarf(TRI, 8);
}

bool parseFuncArgPointers(MachineFunction &MF, FuncArgPointers &AllArgPtrs,
                          FuncArgPointers &OutArgPtrs) {
  const Function &F = MF.getFunction();
  const DataLayout &DL = MF.getDataLayout();
  const Triple &TT = MF.getTarget().getTargetTriple();
  const auto *TRI = MF.getSubtarget().getRegisterInfo();
  if (F.isVarArg() || (F.getCallingConv() != CallingConv::C &&
                       F.getCallingConv() != CallingConv::CangjieGC))
    return false;
  // A return value demoted by lowering adds an implicit sret argument that
  // is absent from F.args().
  if (!F.getReturnType()->isVoidTy()) {
    const TargetLowering &TLI = *MF.getSubtarget().getTargetLowering();
    SmallVector<ISD::OutputArg, 4> Outs;
    GetReturnInfo(F.getCallingConv(), F.getReturnType(), F.getAttributes(),
                  Outs, TLI, DL);
    if (!TLI.CanLowerReturn(F.getCallingConv(), MF, F.isVarArg(), Outs,
                            F.getContext(), F.getReturnType()))
      return false;
  }
  const SmallVector<MCPhysReg, 8> Regs = getCJArgRegs(MF, TRI);
  const bool Win64 = TT.isX86() && TT.isArch64Bit() &&
                     MF.getTarget().getMCAsmInfo().usesWindowsCFI();
  const bool DarwinPCS = TT.isAArch64() && TT.isOSDarwin() &&
                         F.getCallingConv() != CallingConv::CangjieGC;
  unsigned GPR = 0, FPR = 0;
  int64_t StackOffset = Win64 ? 32 : 0;
  bool Precise = true;
  const unsigned ThisIdx = F.hasParamAttribute(0, Attribute::StructRet) ? 1 : 0;
  const bool HasGCBaseArgs =
      !F.hasFnAttribute("c2cj") && !F.hasFnAttribute("cjstub");
  // Classify even the last argument: CCPassIndirect can turn a trailing
  // Win64 vector/f80 or an AArch64 scalable vector into a stack address.
  for (const Argument &Arg : F.args()) {
    Type *Ty = Arg.getType();
    if (!Ty->isSized() || Arg.hasPassPointeeByValueCopyAttr() || Arg.hasByRefAttr() ||
        Arg.hasNestAttr() || Arg.hasSwiftSelfAttr() || Arg.hasSwiftErrorAttr() ||
        Arg.hasAttribute(Attribute::SwiftAsync) || Arg.hasInRegAttr())
      return false;
    TypeSize Size = DL.getTypeAllocSize(Ty);
    if (Size.isScalable())
      return false;
    if (!Size.getFixedValue())
      continue;
    if (Ty->isPointerTy() && Size.getFixedValue() != 8)
      return false;
    // Ordinary AS1 base objects are covered by the GC map, except at the
    // entry stack check. A mutator receiver can be a derived pointer into
    // the caller's stack (see CJIRVerifier).
    const bool StackArg =
        Ty->isPointerTy() &&
        (!HasGCBaseArgs || Ty != PointerType::get(Type::getInt8Ty(F.getContext()), 1) ||
         Arg.hasStructRetAttr() ||
         (F.hasFnAttribute("record_mut") && Arg.getArgNo() == ThisIdx));
    if (Arg.hasStructRetAttr() && TT.isAArch64()) {
      MCPhysReg Reg = getCJSRetReg(TRI);
      if (!Reg)
        return false;
      AllArgPtrs.Regs.push_back(Reg);
      OutArgPtrs.Regs.push_back(Reg);
      continue;
    }

    const bool FP = Ty->isHalfTy() || Ty->isFloatTy() || Ty->isDoubleTy();
    if (!FP && !Ty->isPointerTy() && !Ty->isIntegerTy(128) &&
        !(Ty->isIntegerTy() && Ty->getIntegerBitWidth() <= 64)) {
      // Aggregate classification and exotic legalized types may consume
      // multiple register banks. Never guess a following pointer's location.
      return false;
    }
    unsigned Slots = divideCeil(DL.getTypeSizeInBits(Ty).getFixedValue(), 64);
    uint64_t Bytes = DarwinPCS ? Size.getFixedValue() : 8;
    uint64_t StackAlign = TT.isX86() ? 8 : Bytes;
    if (Slots == 2 && TT.isAArch64() && !DarwinPCS)
      GPR = alignTo(GPR, 2);
    if (FP && !Win64) {
      if (FPR++ < 8)
        continue;
    } else if (GPR + Slots <= Regs.size()) {
      if (Ty->isPointerTy())
        AllArgPtrs.Regs.push_back(Regs[GPR]);
      if (StackArg)
        OutArgPtrs.Regs.push_back(Regs[GPR]);
      GPR += Slots;
      continue;
    } else if (Slots == 2) {
      if (Win64) {
        // Win64 assigns the legalized i64 halves separately across remaining
        // GPRs and 8-byte aligned stack slots.
        Bytes = 8 * (Slots - (Regs.size() - GPR));
        GPR = Regs.size();
      } else if (TT.isX86()) {
        // SysV x86-64 (CC_X86_64_I128) allocates i128 wholly on a 16-byte
        // aligned stack slot when fewer than 2 GPRs remain, leaving any last
        // free GPR (r9) available for subsequent arguments.
        Bytes = 16;
        StackAlign = 16;
      } else {
        // AArch64 puts both halves on a 16-byte boundary and shadows any
        // remaining odd GPR (x7) when the pair cannot fit in registers.
        Bytes = 16;
        StackAlign = 16;
        GPR = Regs.size();
      }
    }

    StackOffset = alignTo(StackOffset, StackAlign);
    if (Ty->isPointerTy()) {
      auto FI = findPointerArgFI(MF.getFrameInfo(), StackOffset);
      if (FI && !canAlignStackPtrSlot(MF.getFrameInfo(), *FI, 0)) {
        Precise = false;
      } else if (FI) {
        AllArgPtrs.FIs.push_back(*FI);
        if (StackArg)
          OutArgPtrs.FIs.push_back(*FI);
      } else if (StackArg) {
        Precise = false;
      }
    }
    StackOffset += Bytes;
  }
  return Precise;
}

class SPType {
public:
  enum TypeID {
    RegTyID = 0,
    SlotTyID,
  };

  SPType(TypeID ID, int SubclassData) : ID(ID), SubclassData(SubclassData) {}

  TypeID getTypeID() const { return ID; }
  int getSubclassData() const { return SubclassData; }

private:
  TypeID ID : 2;         // The current base type of this type.
  int SubclassData : 30; // Space for subclasses to store data.
};

class RegSPType : public SPType {
public:
  explicit RegSPType(int Reg) : SPType(RegTyID, Reg) {}

  int getReg() { return getSubclassData(); }

  /// Implement support type inquiry through isa, cast, and dyn_cast.
  static bool classof(const SPType *T) { return T->getTypeID() == RegTyID; }
};

class SlotSPType : public SPType {
public:
  SlotSPType(int Data, int Offset) : SPType(SlotTyID, Data), Offset(Offset) {}

  SlotInfo getSlot() const {
    SlotInfo SI(getSubclassData(), Offset);
    return SI;
  }

  /// Implement support type inquiry through isa, cast, and dyn_cast.
  static bool classof(const SPType *T) { return T->getTypeID() == SlotTyID; }

private:
  int Offset = 0;
};

class StackOperand {
public:
  struct StackSlotAccess {
    int FI;
    int ByteOffset;
    Register Reg;
    bool IsDead = false;
  };

  static int getAnySlotOffset() { return std::numeric_limits<int>::min(); }

  const Triple &Target;

  StackOperand(const Triple &Target) : Target(Target) {}

  // Returns the number of bytes offset from the loaded stack address.
  // SlotInfo.second is normalized to byte offsets on both X86 and AArch64 so
  // StackPointerAnalysis, StackLives, filterGCPointer, and STATEPOINT
  // IndirectMemRefOp frame-index elimination all share one uniform unit.
  int getLoadStackOffset(const MachineInstr &MI) const {
    if (Target.isX86()) {
      // x86: $r0 = MOV64rm %stack, 1, $noreg, 8, $noreg
      return MI.getOperand(4).getImm();
    } else if (Target.isAArch64()) {
      // aarch64: $x0 = LDRXui %stack, 1 (scaled by 8 bytes)
      return MI.getOperand(2).getImm() * 8;
    }
    Check(false, "Incorrect target type");
    return -1;
  }

  // Returns the number of bytes offset from the stored stack address.
  int getStoreStackOffset(const MachineInstr &MI) const {
    if (Target.isX86()) {
      // x86: MOV64mr %stack, 1, $noreg, 24, $noreg, $rbx
      return MI.getOperand(3).getImm();
    } else if (Target.isAArch64()) {
      // aarch64: STRXui $x20, %stack, 3 (scaled by 8 bytes)
      return MI.getOperand(2).getImm() * 8;
    }
    Check(false, "Incorrect target type");
    return -1;
  }

  // The destination register is operand 0 for both x86 and aarch64.
  Register getLoadReg(const MachineInstr &MI) const {
    return MI.getOperand(0).getReg();
  }

  Register getStoreReg(const MachineInstr &MI) const {
    if (Target.isX86()) {
      // x86: MOV64mr %stack, 1, $noreg, 24, $noreg, $rbx
      return MI.getOperand(5).getReg();
    } else if (Target.isAArch64()) {
      // aarch64: STRXui $x20, %stack, 3
      return MI.getOperand(0).getReg();
    }
    Check(false, "Incorrect target type");
    return -1;
  }

  static bool isNonPointerLoad(const MachineInstr &MI,
                               const MachineFunction &MF,
                               const TargetRegisterInfo *TRI) {
    if (MI.mayStore() || MI.isCall() || MI.isInlineAsm())
      return false;
    // A sub-8-byte load (including sign/zero-extending loads into 64-bit GPRs)
    // cannot load an 8-byte pointer.
    if (MI.hasOneMemOperand()) {
      const MachineMemOperand *MMO = *MI.memoperands_begin();
      if (MMO->getMemoryType().isValid() && MMO->getSize().getValue() < 8)
        return true;
    }
    // Any load whose explicit defs lie strictly outside the pointer register
    // class (e.g. XMM/YMM/ZMM, scalar FP, mask regs, sub-64-bit GPRs, or
    // AArch64 W/B/H/S/D/Q) is a non-pointer load.
    const TargetRegisterClass *PointerRC = TRI->getPointerRegClass();
    bool HasExplicitRegDef = false;
    for (const MachineOperand &MO : MI.defs()) {
      if (MO.isImplicit() || !MO.isReg() || !MO.getReg())
        continue;
      HasExplicitRegDef = true;
      if (PointerRC->contains(MO.getReg()))
        return false;
    }
    return HasExplicitRegDef;
  }

  static bool findConstantX86FIAddr(const MachineInstr &MI, unsigned &BaseIdx,
                                    int &FI, int64_t &Offset) {
    for (unsigned Idx = 0; Idx + 4 < MI.getNumOperands(); ++Idx) {
      if (MI.getOperand(Idx).isFI() && MI.getOperand(Idx + 1).isImm() &&
          MI.getOperand(Idx + 1).getImm() == 1 &&
          MI.getOperand(Idx + 2).isReg() && !MI.getOperand(Idx + 2).getReg() &&
          MI.getOperand(Idx + 3).isImm() && MI.getOperand(Idx + 4).isReg() &&
          !MI.getOperand(Idx + 4).getReg()) {
        BaseIdx = Idx;
        FI = MI.getOperand(Idx).getIndex();
        Offset = MI.getOperand(Idx + 3).getImm();
        return true;
      }
    }
    return false;
  }

  bool extractConstantFIStackAccess(const MachineFunction &MF,
                                    const TargetInstrInfo *TII,
                                    const TargetRegisterInfo *TRI,
                                    const MachineInstr &MI, int &FI,
                                    int64_t &Offset, unsigned &Width) const {
    TypeSize MemWidth = TypeSize::getFixed(0);
    if (MI.mayLoad() && !MI.mayStore() &&
        TII->isLoadFromStackSlot(MI, FI, MemWidth) &&
        MemWidth.getKnownMinValue() > 0) {
      Width = MemWidth.getKnownMinValue();
      Offset = 0;
      return true;
    }
    MemWidth = TypeSize::getFixed(0);
    if (MI.mayStore() && !MI.mayLoad() &&
        TII->isStoreToStackSlot(MI, FI, MemWidth) &&
        MemWidth.getKnownMinValue() > 0) {
      Width = MemWidth.getKnownMinValue();
      Offset = 0;
      return true;
    }
    if (Target.isAArch64()) {
      SmallVector<const MachineOperand *, 1> Bases;
      bool Scalable = false;
      LocationSize LocationWidth = LocationSize::precise(0);
      if (TII->getMemOperandsWithOffsetWidth(MI, Bases, Offset, Scalable,
                                             LocationWidth, TRI) &&
          !Scalable && Bases.size() == 1 && Bases[0]->isFI() &&
          LocationWidth.getValue() > 0) {
        FI = Bases[0]->getIndex();
        Width = LocationWidth.getValue();
        return true;
      }
      return false;
    }
    if (Target.isX86()) {
      unsigned BaseIdx = 0;
      if (!findConstantX86FIAddr(MI, BaseIdx, FI, Offset))
        return false;
      const bool IsStore = MI.mayStore() && !MI.mayLoad();
      const bool IsLoad = MI.mayLoad() && !MI.mayStore();
      // Reject masked / lane-extract / RMW stores: an unconditional X86 store
      // to a constant FI address has exactly 6 explicit operands (5 address
      // operands + 1 source operand). Masked stores (e.g. VPMASKMOVQmr,
      // VMOVDQU64Zmrk) have >= 7 explicit operands and may leave zero-masked
      // lanes untouched, so we must never unconditionally erase slots for them.
      if (MI.mayStore() && (!IsStore || BaseIdx != 0 ||
                            MI.getNumExplicitOperands() != 6))
        return false;
      if (MI.hasOneMemOperand()) {
        const MachineMemOperand *MMO = *MI.memoperands_begin();
        if (MMO->getMemoryType().isValid() &&
            (!MMO->getMemoryType().isVector() ||
             !MMO->getMemoryType().isScalable()) &&
            MMO->getSize().getValue() > 0) {
          Width = static_cast<unsigned>(MMO->getSize().getValue());
          return true;
        }
      }
      auto InferRegOpWidth = [&](unsigned OpIdx) -> unsigned {
        if (OpIdx >= MI.getNumExplicitOperands() ||
            !MI.getOperand(OpIdx).isReg() || !MI.getOperand(OpIdx).getReg())
          return 0;
        if (const TargetRegisterClass *RC =
                TII->getRegClass(MI.getDesc(), OpIdx))
          return TRI->getSpillSize(*RC);
        const TargetRegisterClass *MinRC =
            TRI->getMinimalPhysRegClass(MI.getOperand(OpIdx).getReg());
        return MinRC ? TRI->getRegSizeInBits(*MinRC) / 8 : 0;
      };
      if (IsStore) {
        // Never infer store byte width from the source register's spill size
        // when no valid MMO is present: narrowing stores (e.g. VMOVLPDmr,
        // MOVHPDmr) write fewer bytes than their VR128/VR256 source register
        // and would otherwise erase adjacent live tracked slots.
        if (MI.getOperand(5).isImm()) {
          StringRef Op = TII->getName(MI.getOpcode());
          Width = StringSwitch<unsigned>(Op)
                      .Case("MOV8mi", 1)
                      .Case("MOV16mi", 2)
                      .Case("MOV32mi", 4)
                      .Case("MOV64mi32", 8)
                      .Default(0);
          return Width > 0;
        }
        return false;
      }
      if (IsLoad && BaseIdx >= 1) {
        Width = InferRegOpWidth(0);
        return Width > 0;
      }
    }
    return false;
  }

  bool isKnownNonPointerStore(const MachineFunction &MF,
                              const TargetInstrInfo *TII,
                              const TargetRegisterInfo *TRI,
                              const MachineInstr &MI, StringRef Op) const {
    if (!MI.mayStore() || MI.mayLoad() || MI.isCall() || MI.isInlineAsm() ||
        MI.getNumExplicitDefs() != 0)
      return false;
    const TargetRegisterClass *PointerRC = TRI->getPointerRegClass();
    int FI = 0;
    TypeSize MemBytes = TypeSize::getFixed(0);
    if (Register SrcReg = TII->isStoreToStackSlot(MI, FI, MemBytes))
      return !PointerRC->contains(SrcReg);
    if (Target.isX86()) {
      unsigned BaseIdx = 0;
      int64_t Offset = 0;
      // Only unconditional 6-operand non-pointer stores (excluding masked and
      // lane-extract stores) with a known exact byte width (immediate store or
      // single valid non-scalable MMO) preserve precision.
      if (findConstantX86FIAddr(MI, BaseIdx, FI, Offset) && BaseIdx == 0 &&
          MI.getNumExplicitOperands() == 6) {
        const MachineOperand &SrcMO = MI.getOperand(5);
        if (SrcMO.isImm())
          return true;
        if (SrcMO.isReg() &&
            (!SrcMO.getReg() || !PointerRC->contains(SrcMO.getReg())) &&
            MI.hasOneMemOperand()) {
          const MachineMemOperand *MMO = *MI.memoperands_begin();
          if (MMO->getMemoryType().isValid() &&
              (!MMO->getMemoryType().isVector() ||
               !MMO->getMemoryType().isScalable()) &&
              MMO->getSize().getValue() > 0)
            return true;
        }
      }
    } else if (Target.isAArch64()) {
      SmallVector<const MachineOperand *, 1> Bases;
      int64_t Offset = 0;
      LocationSize Width = LocationSize::precise(0);
      bool Scalable = false;
      if (TII->getMemOperandsWithOffsetWidth(MI, Bases, Offset, Scalable, Width,
                                             TRI) &&
          !Scalable && Bases.size() == 1 && Bases[0]->isFI() && Width.getValue() > 0) {
        bool AllNonPtr = true;
        for (unsigned I = 0, E = MI.getNumExplicitOperands(); I < E; ++I) {
          const MachineOperand &MO = MI.getOperand(I);
          if (&MO == Bases[0])
            break;
          if (!MO.isReg() || (MO.getReg() && PointerRC->contains(MO.getReg()))) {
            AllNonPtr = false;
            break;
          }
        }
        if (AllNonPtr)
          return true;
      }
    }
    return StringSwitch<bool>(Op)
        .Cases({"MOV8mr", "MOV16mr", "MOV32mr", "MOV8mi", "MOV16mi", "MOV32mi"}, true)
        .Cases({"STRBBui", "STRHHui", "STRWui", "STPWi", "STNPWi"}, true)
        .Default(false);
  }

  // Decode 8-byte stack-slot loads uniformly for both forward SP propagation
  // and backward liveness: covers zero-offset loads (isLoadFromStackSlot),
  // non-zero offset MOV64rm / CMOV64rm / LDRXui / LDURXi, AArch64 pair loads
  // LDPXi / LDNPXi (both lanes), and records any unrecognized FI load in
  // UnknownLoadFIs so backward liveness conservatively preserves active slots.
  void decodeStackLoads(const MachineFunction &MF, const TargetInstrInfo *TII,
                        const TargetRegisterInfo *TRI, const MachineInstr &MI,
                        SmallVectorImpl<StackSlotAccess> &Loads,
                        SmallVectorImpl<int> &UnknownLoadFIs) const {
    if (!MI.mayLoad() || MI.isDebugOrPseudoInstr() ||
        isStatepointOpcode(MI.getOpcode()))
      return;

    int FI = 0;
    TypeSize MemBytes = TypeSize::getFixed(0);
    if (TII->isLoadFromStackSlot(MI, FI, MemBytes) && !MemBytes.isZero()) {
      if (MemBytes == 8 &&
          TRI->getPointerRegClass()->contains(getLoadReg(MI))) {
        Loads.push_back({FI, getLoadStackOffset(MI), getLoadReg(MI),
                         MI.getOperand(0).isDead()});
      }
      return;
    }

    SmallVector<int, 2> LoadFIs;
    auto AddFI = [&](int Idx) {
      if (!llvm::is_contained(LoadFIs, Idx))
        LoadFIs.push_back(Idx);
    };
    for (const MachineOperand &MO : MI.operands()) {
      if (MO.isFI())
        AddFI(MO.getIndex());
    }
    for (const MachineMemOperand *MMO : MI.memoperands()) {
      if (!MMO->isLoad())
        continue;
      if (const auto *FPSV = dyn_cast_or_null<FixedStackPseudoSourceValue>(
              MMO->getPseudoValue())) {
        AddFI(FPSV->getFrameIndex());
      }
    }
    if (LoadFIs.empty())
      return;

    StringRef OpcName = TII->getName(MI.getOpcode());
    for (int LoadFI : LoadFIs) {
      if (Target.isX86()) {
        if (OpcName == "MOV64rm" && MI.getNumOperands() >= 6 &&
            MI.getOperand(0).isReg() && MI.getOperand(1).isFI() &&
            MI.getOperand(1).getIndex() == LoadFI &&
            MI.getOperand(2).isImm() && MI.getOperand(2).getImm() == 1 &&
            MI.getOperand(3).isReg() && MI.getOperand(3).getReg() == 0 &&
            MI.getOperand(4).isImm() && MI.getOperand(5).isReg() &&
            MI.getOperand(5).getReg() == 0) {
          Loads.push_back({LoadFI, static_cast<int>(MI.getOperand(4).getImm()),
                           MI.getOperand(0).getReg(),
                           MI.getOperand(0).isDead()});
          continue;
        }
        if ((OpcName == "CMOV64rm" || OpcName == "ADD64rm" ||
             OpcName == "SUB64rm") &&
            MI.getNumOperands() >= 7 && MI.getOperand(0).isReg() &&
            MI.getOperand(2).isFI() && MI.getOperand(2).getIndex() == LoadFI &&
            MI.getOperand(3).isImm() && MI.getOperand(3).getImm() == 1 &&
            MI.getOperand(4).isReg() && MI.getOperand(4).getReg() == 0 &&
            MI.getOperand(5).isImm() && MI.getOperand(6).isReg() &&
            MI.getOperand(6).getReg() == 0) {
          Loads.push_back({LoadFI, static_cast<int>(MI.getOperand(5).getImm()),
                           MI.getOperand(0).getReg(),
                           MI.getOperand(0).isDead()});
          continue;
        }
        if (isNonPointerLoad(MI, MF, TRI)) {
          unsigned BaseIdx = 0;
          int AddrFI = 0;
          int64_t Offset = 0;
          if (findConstantX86FIAddr(MI, BaseIdx, AddrFI, Offset) &&
              AddrFI == LoadFI)
            continue;
        }
      } else if (Target.isAArch64()) {
        if ((OpcName == "LDPXi" || OpcName == "LDNPXi") &&
            MI.getNumOperands() >= 4 && MI.getOperand(0).isReg() &&
            MI.getOperand(1).isReg() && MI.getOperand(2).isFI() &&
            MI.getOperand(2).getIndex() == LoadFI && MI.getOperand(3).isImm()) {
          int BaseByteOff = static_cast<int>(MI.getOperand(3).getImm()) * 8;
          Loads.push_back({LoadFI, BaseByteOff, MI.getOperand(0).getReg(),
                           MI.getOperand(0).isDead()});
          Loads.push_back({LoadFI, BaseByteOff + 8, MI.getOperand(1).getReg(),
                           MI.getOperand(1).isDead()});
          continue;
        }
        if (OpcName == "LDRXui" && MI.getNumOperands() >= 3 &&
            MI.getOperand(0).isReg() && MI.getOperand(1).isFI() &&
            MI.getOperand(1).getIndex() == LoadFI && MI.getOperand(2).isImm()) {
          Loads.push_back({LoadFI,
                           static_cast<int>(MI.getOperand(2).getImm()) * 8,
                           MI.getOperand(0).getReg(),
                           MI.getOperand(0).isDead()});
          continue;
        }
        if (OpcName == "LDURXi" && MI.getNumOperands() >= 3 &&
            MI.getOperand(0).isReg() && MI.getOperand(1).isFI() &&
            MI.getOperand(1).getIndex() == LoadFI && MI.getOperand(2).isImm()) {
          Loads.push_back({LoadFI, static_cast<int>(MI.getOperand(2).getImm()),
                           MI.getOperand(0).getReg(),
                           MI.getOperand(0).isDead()});
          continue;
        }
        if (isNonPointerLoad(MI, MF, TRI))
          continue;
      }
      UnknownLoadFIs.push_back(LoadFI);
    }
  }

  // Decode exact 8-byte stack-slot stores (zero-offset, non-zero offset
  // MOV64mr/STRXui/STURXi, and AArch64 STPXi/STNPXi pairs) for StackLives.
  void decodeExact8ByteStackStores(
      const TargetInstrInfo *TII, const MachineInstr &MI,
      SmallVectorImpl<StackSlotAccess> &Stores) const {
    if (!MI.mayStore() || MI.isDebugOrPseudoInstr() ||
        isStatepointOpcode(MI.getOpcode()))
      return;

    int FI = 0;
    TypeSize MemBytes = TypeSize::getFixed(0);
    if (TII->isStoreToStackSlot(MI, FI, MemBytes) && !MemBytes.isZero()) {
      if (MemBytes == 8) {
        Stores.push_back({FI, getStoreStackOffset(MI), getStoreReg(MI), false});
      }
      return;
    }

    StringRef OpcName = TII->getName(MI.getOpcode());
    if (Target.isX86()) {
      if ((OpcName == "MOV64mr" || OpcName == "MOV64mi32") &&
          MI.getNumOperands() >= 6 && MI.getOperand(0).isFI() &&
          MI.getOperand(1).isImm() && MI.getOperand(1).getImm() == 1 &&
          MI.getOperand(2).isReg() && MI.getOperand(2).getReg() == 0 &&
          MI.getOperand(3).isImm() && MI.getOperand(4).isReg() &&
          MI.getOperand(4).getReg() == 0) {
        Register SrcReg =
            MI.getOperand(5).isReg() ? MI.getOperand(5).getReg() : Register();
        Stores.push_back({MI.getOperand(0).getIndex(),
                          static_cast<int>(MI.getOperand(3).getImm()), SrcReg,
                          false});
      }
    } else if (Target.isAArch64()) {
      if ((OpcName == "STPXi" || OpcName == "STNPXi") &&
          MI.getNumOperands() >= 4 && MI.getOperand(2).isFI() &&
          MI.getOperand(3).isImm()) {
        int StoreFI = MI.getOperand(2).getIndex();
        int BaseByteOff = static_cast<int>(MI.getOperand(3).getImm()) * 8;
        Register R0 =
            MI.getOperand(0).isReg() ? MI.getOperand(0).getReg() : Register();
        Register R1 =
            MI.getOperand(1).isReg() ? MI.getOperand(1).getReg() : Register();
        Stores.push_back({StoreFI, BaseByteOff, R0, false});
        Stores.push_back({StoreFI, BaseByteOff + 8, R1, false});
      } else if (OpcName == "STRXui" && MI.getNumOperands() >= 3 &&
                 MI.getOperand(1).isFI() && MI.getOperand(2).isImm()) {
        Register R0 =
            MI.getOperand(0).isReg() ? MI.getOperand(0).getReg() : Register();
        Stores.push_back({MI.getOperand(1).getIndex(),
                          static_cast<int>(MI.getOperand(2).getImm()) * 8, R0,
                          false});
      } else if (OpcName == "STURXi" && MI.getNumOperands() >= 3 &&
                 MI.getOperand(1).isFI() && MI.getOperand(2).isImm()) {
        Register R0 =
            MI.getOperand(0).isReg() ? MI.getOperand(0).getReg() : Register();
        Stores.push_back({MI.getOperand(1).getIndex(),
                          static_cast<int>(MI.getOperand(2).getImm()), R0,
                          false});
      }
    }
  }
};

/// Use data flow analysis to calculate the stack-pointer set on statepoint.
class StackPointerAnalysis : public StackOperand {
public:
  StackPointerAnalysis(MachineFunction &MF,
                       SetVector<MachineInstr *> &Statepoints,
                       StatepointLives &Data, FuncArgPointers &ArgPtrs,
                       bool &Precise)
      : StackOperand(MF.getTarget().getTargetTriple()), MF(MF),
        TII(MF.getSubtarget().getInstrInfo()),
        TRI(MF.getSubtarget().getRegisterInfo()), Statepoints(Statepoints),
        Data(Data), ArgPtrs(ArgPtrs), Precise(Precise) {}

  ~StackPointerAnalysis() { clearSPData(); }

  void computeStackPointerMap() {
    // Process predecessors before successors, including when a backedge
    // changes an earlier block. FIFO can propagate each loop update through
    // the whole remaining function before revisiting the loop header.
    DenseMap<MachineBasicBlock *, unsigned> Order;
    for (auto *MBB : ReversePostOrderTraversal<MachineFunction *>(&MF))
      Order[MBB] = Order.size();
    for (auto &MBB : MF)
      if (!Order.count(&MBB))
        Order[&MBB] = Order.size();
    auto Later = [&](MachineBasicBlock *A, MachineBasicBlock *B) {
      return Order.lookup(A) > Order.lookup(B);
    };
    std::priority_queue<MachineBasicBlock *, SmallVector<MachineBasicBlock *, 32>,
                        decltype(Later)>
        Worklist(Later);
    DenseSet<MachineBasicBlock *> InWorklist;
    auto Enqueue = [&](MachineBasicBlock *MBB) {
      if (InWorklist.insert(MBB).second)
        Worklist.push(MBB);
    };
    MapVector<MachineBasicBlock *, SetVector<SPType *>> Ins, Outs;
    MapVector<MachineBasicBlock *, SetVector<SPType *>> OutArgIns, OutArgOuts;

    // Calculate the livein register of each BB.
    computeLiveinRegs();

    // Seed the stack pointer for each individual block
    for (MachineBasicBlock &MBB : MF) {
      if (MBB.isEntryBlock()) {
        // Initialize seeds as input parameters (potential ancestor pointers).
        initialSPData(Ins[&MBB]);
        Outs[&MBB] = Ins[&MBB];
        OutArgIns[&MBB] = Ins[&MBB];
        OutArgOuts[&MBB] = OutArgIns[&MBB];
      } else {
        Ins[&MBB].clear();
        Outs[&MBB].clear();
        OutArgIns[&MBB].clear();
        OutArgOuts[&MBB].clear();
      }

      transferSPData(MBB, Outs[&MBB], OutArgOuts[&MBB]);
      if (!Outs[&MBB].empty() || !OutArgOuts[&MBB].empty()) {
        for (auto *Succ : MBB.successors()) {
          Enqueue(Succ);
        }
      }
    }

    // Iterate until stable
    while (!Worklist.empty()) {
      MachineBasicBlock *MBB = Worklist.top();
      Worklist.pop();
      // A changed output may enqueue this block again through a backedge.
      InWorklist.erase(MBB);
      SetVector<SPType *> Tmp = Ins[MBB];
      SetVector<SPType *> OutTmp = OutArgIns[MBB];
      const auto OldSize = Tmp.size();
      const auto OldOutSize = OutTmp.size();
      for (auto *Pred : MBB->predecessors()) {
        Tmp.set_union(Outs[Pred]);
        OutTmp.set_union(OutArgOuts[Pred]);
      }

      // assert: OldLiveIn is a subset of NewLiveIn
      if (Tmp.size() == OldSize && OutTmp.size() == OldOutSize) {
        // If the sets are the same size, then we didn't actually add anything
        // when unioning our successors SPSet.  Thus, the SPSet of this block
        // hasn't changed.
        continue;
      }

      // Remember the input before transfer modifies it. Duplicate worklist
      // entries need no replay until a predecessor contributes a new pointer.
      Ins[MBB] = Tmp;
      OutArgIns[MBB] = OutTmp;
      transferSPData(*MBB, Tmp, OutTmp);
      // assert: OldLiveOut is a subset of NewLiveOut
      if (Outs[MBB].size() != Tmp.size() ||
          OutArgOuts[MBB].size() != OutTmp.size()) {
        Outs[MBB] = Tmp;
        OutArgOuts[MBB] = OutTmp;
        for (auto *Succ : MBB->successors()) {
          Enqueue(Succ);
        }
      }
    }
  }

  bool isLocalAllocaFI(int FI) const {
    const MachineFrameInfo &MFI = MF.getFrameInfo();
    return !MFI.isFixedObjectIndex(FI) && MFI.getObjectAllocation(FI) != nullptr;
  }

  static bool hasTrackedOutSlot(const SetVector<SPType *> &OutTmp) {
    return any_of(OutTmp, [](SPType *SP) { return isa<SlotSPType>(SP); });
  }

  void transferSPData(MachineBasicBlock &MBB, SetVector<SPType *> &Tmp,
                      SetVector<SPType *> &OutTmp) {
    updateLiveInRegs(MBB, Tmp);
    updateLiveInRegs(MBB, OutTmp);

    for (MachineInstr &MI : MBB) {
      if (MI.isDebugOrPseudoInstr())
        continue;

      // STATEPOINT metadata (GC and deopt locations) describes the suspended
      // caller. Only the call operands and implicit uses reach the callee.
      // A provably local-frame alloca points into the current frame (already
      // watermarked), never into an ancestor frame above FA, UNLESS an incoming
      // OutArgPtr has been stored into a stack slot (OutTmp contains a slot),
      // in which case passing a local-alloca address lets the callee reload the
      // stored ancestor pointer.
      const bool HasOutSlot = hasTrackedOutSlot(OutTmp);
      auto IsPotentialAncestorOperand = [&](const MachineOperand &MO) {
        if (MO.isFI())
          return HasOutSlot || !isLocalAllocaFI(MO.getIndex());
        if (HasOutSlot && isTrackedReg(MO, Tmp))
          return true;
        return isTrackedReg(MO, OutTmp);
      };
      if (Statepoints.contains(&MI)) {
        StatepointOpers SI(&MI);
        if (SI.isCJStackCheck())
          continue;
        for (unsigned I = SI.getNCallArgsPos() + 1; I < SI.getVarIdx(); ++I)
          if (IsPotentialAncestorOperand(MI.getOperand(I)))
            Precise = false;
        if (any_of(MI.implicit_operands(), IsPotentialAncestorOperand))
          Precise = false;
        updateSPDataInStatepoint(&MI, Tmp);
        removeDeadReg(MI, Tmp);
        removeDeadReg(MI, OutTmp);
        continue;
      }

      const bool HasFI = any_of(
          MI.operands(), [](const MachineOperand &MO) { return MO.isFI(); });
      const bool HasNonLocalFI = any_of(MI.operands(), [&](const MachineOperand &MO) {
        return MO.isFI() && !isLocalAllocaFI(MO.getIndex());
      });
      if (Tmp.empty() && !HasFI && !MI.isInlineAsm())
        continue;
      StringRef Op = TII->getName(MI.getOpcode());
      SmallSet<Register, 2> ProducedSPRegs;
      SmallSet<Register, 2> ProducedOutRegs;
      const bool ReadsReg =
          any_of(MI.operands(), [&](const MachineOperand &MO) {
            return isTrackedReg(MO, Tmp);
          });
      const bool ReadsOutReg =
          any_of(MI.operands(), [&](const MachineOperand &MO) {
            return isTrackedReg(MO, OutTmp);
          });
      if (MI.isInlineAsm()) {
        Precise = false;
      } else if (MI.isCall()) {
        // Both a derived return value and a write through an argument can
        // escape the modeled register/slot transfer.
        if (ReadsReg || HasFI || touchesTrackedFI(MI, Tmp))
          Precise = false;
      } else if (MI.isCompare() && MI.getNumExplicitDefs() == 0 &&
                 !MI.mayStore() &&
                 (Op.starts_with("CMP") || Op.starts_with("TEST"))) {
        // Integer compares/tests only produce flags, including folded loads.
      } else if (MI.mayStore()) {
        transferStore(MI, Op, Tmp, OutTmp, ReadsReg);
      } else if (MI.mayLoad()) {
        transferLoad(MI, Op, Tmp, OutTmp, ReadsReg, ReadsOutReg,
                     ProducedSPRegs, ProducedOutRegs);
      } else if (isPointerArithmetic(Op)) {
        // FI operands form stack addresses even without a pointer argument.
        if ((ReadsReg || HasFI) && !MI.getOperand(0).isDead() &&
            !TRI->isConstantPhysReg(MI.getOperand(0).getReg())) {
          Register DstReg = MI.getOperand(0).getReg();
          ProducedSPRegs.insert(DstReg);
          if (ReadsOutReg || HasNonLocalFI)
            ProducedOutRegs.insert(DstReg);
        }
      } else if (std::optional<DestSourcePair> Copy = TII->isCopyInstr(MI)) {
        const MachineOperand &Dst = *Copy->Destination;
        if (isTrackedReg(*Copy->Source, Tmp) && Dst.isReg() && !Dst.isDead()) {
          if (TRI->getPointerRegClass()->contains(Dst.getReg())) {
            ProducedSPRegs.insert(Dst.getReg());
            if (isTrackedReg(*Copy->Source, OutTmp))
              ProducedOutRegs.insert(Dst.getReg());
          } else {
            Precise = false;
          }
        }
      } else if (Op != "RET" && Op != "RET64" && Op != "RET_ReallyLR" &&
                 (ReadsReg || HasFI || touchesTrackedFI(MI, Tmp))) {
        // An unknown FI operand can materialize the address of the slot.
        Precise = false;
      }

      for (Register Reg : ProducedSPRegs)
        Tmp.insert(getSPData(Reg));
      for (Register Reg : ProducedOutRegs)
        OutTmp.insert(getSPData(Reg));
      removeDeadReg(MI, Tmp, ProducedSPRegs);
      removeDeadReg(MI, OutTmp, ProducedOutRegs);
    }
  }

private:
  MachineFunction &MF;
  const TargetInstrInfo *TII;
  const TargetRegisterInfo *TRI;
  SetVector<MachineInstr *> &Statepoints;
  StatepointLives &Data;
  FuncArgPointers &ArgPtrs;
  bool &Precise;
  DenseMap<MachineBasicBlock *, SmallSet<SPType *, 16>> LiveinRegs;

  // Cache All stack pointer data and clear it later.
  SmallVector<SPType *, 128> CacheSPData;

  // Keeps track of the offsets of stack slot.
  DenseMap<int, SPType *> SPRegsMap;
  DenseMap<SlotInfo, SPType *> SPSlotsMap;

  SPType *getSPData(int Data, int Offset = 0, bool isReg = true) {
    if (isReg) {
      if (SPRegsMap.count(Data)) {
        return SPRegsMap[Data];
      }

      RegSPType *RegSP = new RegSPType(Data);
      CacheSPData.push_back(RegSP);
      SPRegsMap[Data] = RegSP;
      return RegSP;
    } else {
      // stack slot
      SlotInfo SI(Data, Offset);
      if (SPSlotsMap.count(SI)) {
        return SPSlotsMap[SI];
      }

      SlotSPType *SlotSP = new SlotSPType(Data, Offset);
      CacheSPData.push_back(SlotSP);
      SPSlotsMap[SI] = SlotSP;
      return SlotSP;
    }
  }

  bool isTrackedReg(const MachineOperand &MO, const SetVector<SPType *> &Tmp) {
    if (!MO.isReg() || !MO.isUse() || MO.isUndef() || !MO.getReg() ||
        Tmp.empty())
      return false;
    if (Tmp.contains(SPRegsMap.lookup(MO.getReg())))
      return true;
    for (MCRegAliasIterator R(MO.getReg(), TRI, false); R.isValid(); ++R)
      if (Tmp.contains(SPRegsMap.lookup(*R)))
        return true;
    return false;
  }

  static bool hasTrackedFI(int FI, const SetVector<SPType *> &Tmp) {
    return any_of(Tmp, [FI](SPType *SP) {
      auto *Slot = dyn_cast<SlotSPType>(SP);
      return Slot && Slot->getSlot().first == FI;
    });
  }

  static bool isPointerArithmetic(StringRef Op) {
    return StringSwitch<bool>(Op)
        .Cases({"LEA64r", "ADD64rr", "ADD64ri8", "ADD64ri32"}, true)
        .Cases({"SUB64rr", "SUB64ri8", "SUB64ri32", "INC64r", "DEC64r"}, true)
        .Cases({"AND64ri8", "AND64ri32", "OR64ri8", "OR64ri32", "CMOV64rr"}, true)
        .Cases({"ADDXri", "ADDXrr", "ADDXrs", "ADDXrx", "ADDXrx64"}, true)
        .Cases({"SUBXri", "SUBXrr", "SUBXrs", "SUBXrx", "SUBXrx64"}, true)
        .Cases({"ADDSXri", "ADDSXrr", "ADDSXrs", "ADDSXrx", "ADDSXrx64"}, true)
        .Cases({"SUBSXri", "SUBSXrr", "SUBSXrs", "SUBSXrx", "SUBSXrx64"}, true)
        .Cases({"ANDXri", "ORRXri", "ORRXrr", "ORRXrs"}, true)
        .Cases({"CSELXr", "CSINCXr", "CSINVXr", "CSNEGXr"}, true)
        .Default(false);
  }

  bool touchesTrackedFI(const MachineInstr &MI,
                        const SetVector<SPType *> &Tmp) {
    for (const MachineOperand &MO : MI.operands())
      if (MO.isFI() && hasTrackedFI(MO.getIndex(), Tmp))
        return true;
    for (const MachineMemOperand *MMO : MI.memoperands())
      if (const auto *PSV = dyn_cast_or_null<FixedStackPseudoSourceValue>(
              MMO->getPseudoValue()))
        if (hasTrackedFI(PSV->getFrameIndex(), Tmp))
          return true;
    return false;
  }

  // Instruction selection can copy adjacent integer fields of a Cangjie
  // aggregate parameter with one GPR load. Its address may be on the caller's
  // stack, but the loaded word consists of independent sub-pointer-sized fields.
  bool loadsNarrowIntegerFields(const MachineInstr &MI) const {
    if (!MI.hasOneMemOperand())
      return false;
    const MachineMemOperand *MMO = *MI.memoperands_begin();
    const Value *Addr = MMO->getValue();
    if (!Addr || !Addr->hasOneUse() || MMO->getOffset() || MMO->getSize().getValue() != 8)
      return false;
    // Use the original access as well as its ABI layout. A pointer load
    // through a type-punned field must still propagate to the destination.
    auto *Load = dyn_cast<LoadInst>(*Addr->user_begin());
    auto *Lanes = Load ? dyn_cast<FixedVectorType>(Load->getType()) : nullptr;
    if (!Lanes || Lanes->getNumElements() < 2 ||
        !Lanes->getElementType()->isIntegerTy())
      return false;
    const DataLayout &DL = MF.getDataLayout();
    if (DL.getTypeSizeInBits(Lanes) != 64 ||
        Lanes->getElementType()->getIntegerBitWidth() % 8 != 0)
      return false;
    int64_t Offset;
    auto *Arg = dyn_cast<Argument>(
        GetPointerBaseWithConstantOffset(Addr, Offset, DL));
    if (!Arg || Offset < 0 ||
        !getCJParamLayout(Arg->getParent(), Arg->getArgNo()))
      return false;
    auto *ST = dyn_cast_or_null<StructType>(getCJPointeeType(Arg));
    if (!ST || !ST->isSized())
      return false;
    auto *Layout = DL.getStructLayout(ST);
    if (uint64_t(Offset) + MMO->getSize().getValue() > Layout->getSizeInBytes())
      return false;
    unsigned First = Layout->getElementContainingOffset(Offset);
    if (Lanes->getNumElements() > ST->getNumElements() - First)
      return false;
    uint64_t LaneBytes = DL.getTypeStoreSize(Lanes->getElementType());
    for (unsigned I = 0; I < Lanes->getNumElements(); ++I)
      if (ST->getElementType(First + I) != Lanes->getElementType() ||
          Layout->getElementOffset(First + I) != Offset + I * LaneBytes)
        return false;
    return true;
  }

  static bool overlapsTrackedSlot(int FI, int64_t AccessByteOff,
                                  unsigned MemBytes,
                                  const SetVector<SPType *> &Tmp) {
    return any_of(Tmp, [FI, AccessByteOff, MemBytes](SPType *SP) {
      auto *Slot = dyn_cast<SlotSPType>(SP);
      if (!Slot || Slot->getSlot().first != FI)
        return false;
      int64_t SlotByteOff = Slot->getSlot().second;
      return SlotByteOff < AccessByteOff + static_cast<int64_t>(MemBytes) &&
             SlotByteOff + 8 > AccessByteOff;
    });
  }

  void transferLoad(const MachineInstr &MI, StringRef Op,
                    const SetVector<SPType *> &Tmp,
                    const SetVector<SPType *> &OutTmp, bool ReadsReg,
                    bool ReadsOutReg, SmallSet<Register, 2> &Produced,
                    SmallSet<Register, 2> &ProducedOut) {
    if (Tmp.empty())
      return;
    bool Folded = Op == "ADD64rm" || Op == "SUB64rm" || Op == "CMOV64rm";
    bool Word = Folded || Op == "MOV64rm" || Op == "LDRXui" || Op == "LDURXi";
    bool Pair = Op == "LDPXi" || Op == "LDNPXi";
    if (!Word && !Pair) {
      // Loads into non-pointer registers (including SSE/AVX/AVX-512/NEON) are
      // precise when they neither dereference a tracked register nor overlap a
      // tracked stack-pointer slot.
      if (ReadsReg) {
        Precise = false;
        return;
      }
      int FI = 0;
      int64_t Offset = 0;
      unsigned Width = 0;
      if (extractConstantFIStackAccess(MF, TII, TRI, MI, FI, Offset, Width)) {
        if (overlapsTrackedSlot(FI, Offset, Width, Tmp))
          Precise = false;
      } else if (touchesTrackedFI(MI, Tmp)) {
        Precise = false;
      }
      return;
    }
    SmallVector<StackSlotAccess, 2> Loads;
    SmallVector<int, 2> UnknownLoadFIs;
    decodeStackLoads(MF, TII, TRI, MI, Loads, UnknownLoadFIs);
    for (int FI : UnknownLoadFIs)
      if (hasTrackedFI(FI, Tmp))
        Precise = false;
    for (const StackSlotAccess &L : Loads) {
      if (L.IsDead || TRI->isConstantPhysReg(L.Reg))
        continue;
      SPType *SlotSP = SPSlotsMap.lookup({L.FI, L.ByteOffset});
      if (Tmp.contains(SlotSP))
        Produced.insert(L.Reg);
      if (OutTmp.contains(SlotSP))
        ProducedOut.insert(L.Reg);
    }
    // A dereference through a tracked register can itself load a pointer.
    // When an incoming OutArgPtr has been stored into any stack slot, an
    // indirect load through a local-alloca pointer can reload that OutArgPtr.
    // Folded arithmetic/selects also read their register input and can define
    // flags implicitly.
    if (ReadsReg && (Folded || Pair || !loadsNarrowIntegerFields(MI))) {
      const bool IndirectOutLoad = Loads.empty() && hasTrackedOutSlot(OutTmp);
      const TargetRegisterClass *PointerRC = TRI->getPointerRegClass();
      for (const MachineOperand &Def : MI.defs())
        if (!Def.isDead() && !TRI->isConstantPhysReg(Def.getReg()) &&
            PointerRC->contains(Def.getReg())) {
          Produced.insert(Def.getReg());
          if (ReadsOutReg || IndirectOutLoad)
            ProducedOut.insert(Def.getReg());
        }
    }
  }

  void transferStore(MachineInstr &MI, StringRef Op, SetVector<SPType *> &Tmp,
                     SetVector<SPType *> &OutTmp, bool ReadsReg) {
    if (Tmp.empty())
      return;
    SmallVector<StackSlotAccess, 2> Stores;
    bool Word = Op == "MOV64mr" || Op == "MOV64mi32" || Op == "STRXui" ||
                Op == "STURXi" || Op == "STPXi" || Op == "STNPXi";
    if (Word)
      decodeExact8ByteStackStores(TII, MI, Stores);
    if (!Stores.empty()) {
      for (const auto &S : Stores) {
        eraseOverlappingSlots(S.FI, S.ByteOffset, 8, Tmp);
        eraseOverlappingSlots(S.FI, S.ByteOffset, 8, OutTmp);
        SPType *RegSP = SPRegsMap.lookup(S.Reg);
        if (!Tmp.contains(RegSP))
          continue;
        // A word copied to an unencodable offset (e.g. a vectorized copy of a
        // pointer-free field at byte 20) cannot be recorded in the stack map.
        if (canAlignStackPtrSlot(MF.getFrameInfo(), S.FI, S.ByteOffset)) {
          SPType *SlotSP = getSPData(S.FI, S.ByteOffset, false);
          Tmp.insert(SlotSP);
          if (OutTmp.contains(RegSP))
            OutTmp.insert(SlotSP);
        } else {
          Precise = false;
        }
      }
      return;
    }

    if (Word) {
      // With no exact destination, an ordinary scalar write through a
      // pointer is safe only if the value being written is untracked.
      unsigned Src = Target.isX86() ? 5 : 0;
      if (isTrackedReg(MI.getOperand(Src), Tmp) ||
          ((Op == "STPXi" || Op == "STNPXi") &&
           isTrackedReg(MI.getOperand(1), Tmp)))
        Precise = false;
    } else {
      // An opaque write (including a read-modify-write) can copy or
      // transform a pointer. Non-pointer stack stores (SSE/AVX/AVX-512/NEON/FP
      // and narrow scalars) without tracked register inputs remain precise.
      if (ReadsReg || !isKnownNonPointerStore(MF, TII, TRI, MI, Op))
        Precise = false;
    }

    int FI = 0;
    int64_t Offset = 0;
    unsigned MemBytes = 0;
    if (extractConstantFIStackAccess(MF, TII, TRI, MI, FI, Offset, MemBytes)) {
      eraseOverlappingSlots(FI, Offset, MemBytes, Tmp);
      eraseOverlappingSlots(FI, Offset, MemBytes, OutTmp);
    } else {
      invalidateStoredSlots(MI, Tmp);
      invalidateStoredSlots(MI, OutTmp);
    }
  }

  void clearSPData() {
    for (auto SP : CacheSPData) {
      delete SP;
    }
    CacheSPData.clear();
    SPRegsMap.clear();
    SPSlotsMap.clear();
  }

  // The SP data is initialized to the pointer parameter of the function.
  void initialSPData(SetVector<SPType *> &In) {
    for (int Reg : ArgPtrs.Regs) {
      SPType *SP = getSPData(Reg);
      In.insert(SP);
    }
    for (int FI : ArgPtrs.FIs) {
      SPType *SP = getSPData(FI, 0, false);
      In.insert(SP);
    }
  }

  void computeLiveinRegs() {
    for (MachineBasicBlock &MBB : MF) {
      for (const auto &LI : MBB.liveins()) {
        assert(Register::isPhysicalRegister(LI.PhysReg) &&
               "Cannot have a live-in virtual register!");
        const TargetRegisterClass *RC = TRI->getMinimalPhysRegClass(LI.PhysReg);
        unsigned RegSize = TRI->getRegSizeInBits(*RC);
        if (RegSize == 64) { // 64: Register bit width
          SPType *SP = getSPData(LI.PhysReg);
          LiveinRegs[&MBB].insert(SP);
        }
      }
    }
  }

  void eraseOverlappingRegs(Register Reg, SetVector<SPType *> &Tmp,
                            const SmallSet<Register, 2> &PreserveRegs) {
    Tmp.remove_if([&](SPType *SP) {
      auto *RegSP = dyn_cast<RegSPType>(SP);
      if (!RegSP)
        return false;
      Register CurReg = RegSP->getReg();
      if (PreserveRegs.count(CurReg))
        return false;
      return TRI->regsOverlap(Reg, CurReg);
    });
  }

  void eraseOverlappingSlots(int FI, int64_t StoreByteOff, unsigned MemBytes,
                             SetVector<SPType *> &Tmp) {
    Tmp.remove_if([&](SPType *SP) {
      auto *SlotSP = dyn_cast<SlotSPType>(SP);
      if (!SlotSP)
        return false;
      SlotInfo SI = SlotSP->getSlot();
      if (SI.first != FI)
        return false;
      int64_t SlotByteOff = SI.second;
      if (SlotByteOff >= StoreByteOff + MemBytes ||
          SlotByteOff + 8 <= StoreByteOff)
        return false;
      // A partial overwrite may leave a value pointing into the same frame.
      if (StoreByteOff > SlotByteOff ||
          StoreByteOff + MemBytes < SlotByteOff + 8)
        Precise = false;
      return true;
    });
  }

  void eraseAllSlotsInFI(int FI, SetVector<SPType *> &Tmp) {
    Tmp.remove_if([&](SPType *SP) {
      auto *SlotSP = dyn_cast<SlotSPType>(SP);
      return SlotSP && SlotSP->getSlot().first == FI;
    });
  }

  // Maintain the legacy statepoint locations even after precision was lost.
  // Any constant-address FI store is already handled by
  // extractConstantFIStackAccess; remaining FI stores have dynamic offsets.
  void invalidateStoredSlots(const MachineInstr &MI, SetVector<SPType *> &Tmp) {
    for (const MachineOperand &MO : MI.operands()) {
      if (!MO.isFI())
        continue;
      int FI = MO.getIndex();
      // With a dynamic offset an apparent overwrite might miss a live slot.
      if (hasTrackedFI(FI, Tmp)) {
        Precise = false;
        const MachineFrameInfo &MFI = MF.getFrameInfo();
        if (MFI.isSpillSlotObjectIndex(FI) && MFI.getObjectSize(FI) <= 8)
          eraseAllSlotsInFI(FI, Tmp);
      }
    }
  }

  void removeDeadReg(MachineInstr &MI, SetVector<SPType *> &Tmp,
                     const SmallSet<Register, 2> &ProducedSPRegs =
                         SmallSet<Register, 2>()) {
    const bool IsStatepoint = isStatepointOpcode(MI.getOpcode());
    SmallSet<Register, 8> PreservedTiedDefs;
    if (IsStatepoint) {
      // Live tied defs on a STATEPOINT relocate an existing pointer register in
      // place. Preserve them across both the RegMask and their own killed tied
      // use operand so the pointer remains tracked at subsequent statepoints.
      for (unsigned i = 0; i < MI.getNumOperands(); ++i) {
        const MachineOperand &MO = MI.getOperand(i);
        if (MO.isReg() && MO.getReg() != 0 && MO.isDef() && MO.isTied() &&
            !MO.isDead()) {
          unsigned UseIdx = MI.findTiedOperandIdx(i);
          const MachineOperand &UseMO = MI.getOperand(UseIdx);
          if (UseMO.isReg() && UseMO.getReg() != 0 &&
              Tmp.contains(getSPData(UseMO.getReg()))) {
            PreservedTiedDefs.insert(MO.getReg());
          }
        }
      }
    }

    for (unsigned i = 0; i < MI.getNumOperands(); ++i) {
      MachineOperand &MO = MI.getOperand(i);
      if (MO.isRegMask()) {
        Tmp.remove_if([&](SPType *SP) {
          auto *RegSP = dyn_cast<RegSPType>(SP);
          return RegSP && !PreservedTiedDefs.count(RegSP->getReg()) &&
                 MO.clobbersPhysReg(RegSP->getReg());
        });
        continue;
      }

      if (!MO.isReg() || MO.getReg() == 0)
        continue;

      Register MOReg = MO.getReg();
      assert(Register::isPhysicalRegister(MOReg) &&
             "Cannot be a virtual register in Operand!");
      if (MO.isDef()) {
        if (PreservedTiedDefs.count(MOReg))
          continue;
        eraseOverlappingRegs(MOReg, Tmp, ProducedSPRegs);
      } else if (MO.isKill()) {
        if (PreservedTiedDefs.count(MOReg))
          continue;
        eraseOverlappingRegs(MOReg, Tmp, ProducedSPRegs);
      }
    }
  }

  // Filter out non-livein registers in SPSet.
  void updateLiveInRegs(MachineBasicBlock &MBB, SetVector<SPType *> &SPSet) {
    for (auto It = SPSet.begin(); It != SPSet.end();) {
      if (auto *RegSP = dyn_cast<RegSPType>(*It)) {
        if (!LiveinRegs[&MBB].contains(RegSP)) {
          It = SPSet.erase(It);
          continue;
        }
      }
      ++It;
    }
  }

  void updateSPDataInStatepoint(MachineInstr *MI, SetVector<SPType *> &SPSet) {
    for (SPType *SP : SPSet) {
      if (auto *SPReg = dyn_cast<RegSPType>(SP)) {
        Data[MI].Regs.insert(SPReg->getReg());
      } else {
        auto *SPSlot = dyn_cast<SlotSPType>(SP);
        assert(SPSlot && "Incorrect SP data.");
        Data[MI].Slots.insert(SPSlot->getSlot());
      }
    }
  }
};

class StackLives : public StackOperand {
public:
  // Represent the live analysis data for stacks.
  MapVector<MachineBasicBlock *, SetVector<SlotInfo>> KillSet;
  MapVector<MachineBasicBlock *, SetVector<SlotInfo>> LiveSet;
  MapVector<MachineBasicBlock *, SetVector<SlotInfo>> LiveIn;
  MapVector<MachineBasicBlock *, SetVector<SlotInfo>> LiveOut;

  StackLives(MachineFunction &MF, FuncArgPointers &ArgPtrs)
      : StackOperand(MF.getTarget().getTargetTriple()), MF(MF),
        TII(MF.getSubtarget().getInstrInfo()), MFI(MF.getFrameInfo()),
        TRI(MF.getSubtarget().getRegisterInfo()), MRI(MF.getRegInfo()),
        DL(MF.getDataLayout()), ArgPtrs(ArgPtrs) {}

  void computeStackKillSet(MachineBasicBlock *MBB) {
    for (auto &MI : *MBB) {
      // Once an address has escaped the direct FI accesses, a later
      // register-indirect reload is invisible to backward slot liveness.
      if (!MI.isDebugOrPseudoInstr() && !MI.mayLoadOrStore())
        for (const MachineOperand &MO : MI.operands())
          if (MO.isFI())
            AddressTaken.insert(MO.getIndex());
      SmallVector<StackSlotAccess, 2> Stores;
      decodeExact8ByteStackStores(TII, MI, Stores);
      for (const StackSlotAccess &S : Stores) {
        int FI = S.FI;
        if (MFI.getObjectAllocation(FI))
          continue;

        if (MFI.isFixedObjectIndex(FI)) {
          if (isPointerByFixedObject(FI)) {
            insertLiveSet(KillSet[MBB], FI, S.ByteOffset);
          }
          continue;
        }

        if (MFI.isSpillSlotObjectIndex(FI)) {
          // The spill is a define point of the stack pointer.
          insertLiveSet(KillSet[MBB], FI, S.ByteOffset);
          continue;
        }
        // Other stack temporaries keep their forward state at snapshots.
      }
    }
  }

  // Apply the transfer function of a single instruction when walking a basic
  // block backwards: `LiveTmp` holds the stack pointers that are live after
  // `MI`, and is updated to the stack pointers that are live before it.
  void computeStackLiveStep(MachineInstr &MI, SetVector<SlotInfo> &LiveTmp) {
    if (MI.isDebugOrPseudoInstr() || isStatepointOpcode(MI.getOpcode()))
      return;

    if (MI.mayLoad()) {
      SmallVector<StackSlotAccess, 2> Loads;
      SmallVector<int, 2> UnknownLoadFIs;
      decodeStackLoads(MF, TII, TRI, MI, Loads, UnknownLoadFIs);
      for (const StackSlotAccess &L : Loads) {
        int FI = L.FI;
        int ByteOff = L.ByteOffset;
        const AllocaInst *AI = MFI.getObjectAllocation(FI);
        if (AI != nullptr) {
          assert(MFI.isAliasedObjectIndex(FI));
          if (isPointerByLocalStack(AI, ByteOff)) {
            insertLiveSet(LiveTmp, FI, ByteOff);
          }
          continue;
        }
        if (MFI.isFixedObjectIndex(FI)) {
          if (isPointerByFixedObject(FI)) {
            insertLiveSet(LiveTmp, FI, ByteOff);
          }
          continue;
        }
        if (MFI.isSpillSlotObjectIndex(FI)) {
          // The reload is a use point of the stack pointer.
          insertLiveSet(LiveTmp, FI, ByteOff);
          continue;
        }
        // Other stack temporaries keep their forward state at snapshots.
      }
      for (int UFI : UnknownLoadFIs) {
        if (MFI.getObjectAllocation(UFI) != nullptr ||
            MFI.isSpillSlotObjectIndex(UFI) ||
            (MFI.isFixedObjectIndex(UFI) && isPointerByFixedObject(UFI))) {
          insertLiveSet(LiveTmp, UFI, getAnySlotOffset());
        }
      }
      if (!Loads.empty() || !UnknownLoadFIs.empty())
        return;
    }

    if (MI.mayStore()) {
      SmallVector<StackSlotAccess, 2> Stores;
      decodeExact8ByteStackStores(TII, MI, Stores);
      for (const StackSlotAccess &S : Stores) {
        int FI = S.FI;
        int ByteOff = S.ByteOffset;
        const AllocaInst *AI = MFI.getObjectAllocation(FI);
        if (AI != nullptr) {
          assert(MFI.isAliasedObjectIndex(FI));
          if (isPointerByLocalStack(AI, ByteOff)) {
            insertLiveSet(LiveTmp, FI, ByteOff);
          }
          continue;
        }
        if (MFI.isFixedObjectIndex(FI)) {
          if (isPointerByFixedObject(FI)) {
            insertLiveSet(LiveTmp, FI, ByteOff);
          }
          continue;
        }
        if (MFI.isSpillSlotObjectIndex(FI)) {
          // The spill is a define point of the stack pointer.
          removeLiveSet(LiveTmp, FI, ByteOff);
          continue;
        }
        // Other stack temporaries keep their forward state at snapshots.
      }
    }
  }

  void computeStackLiveIn(MachineBasicBlock::reverse_iterator Begin,
                          MachineBasicBlock::reverse_iterator End,
                          SetVector<SlotInfo> &LiveTmp) {
    for (auto &MI : make_range(Begin, End))
      computeStackLiveStep(MI, LiveTmp);
  }

  void computeStackLiveness() {
    SmallSetVector<MachineBasicBlock *, 32> Worklist;

    // Seed the liveness for each individual block
    for (MachineBasicBlock &MBBs : MF) {
      MachineBasicBlock *MBB = &MBBs;
      KillSet[MBB].clear();
      LiveSet[MBB].clear();
      LiveOut[MBB].clear();
      computeStackKillSet(MBB);
      computeStackLiveIn(MBB->rbegin(), MBB->rend(), LiveSet[MBB]);

      LiveIn[MBB] = LiveOut[MBB];
      LiveIn[MBB].set_subtract(KillSet[MBB]);
      LiveIn[MBB].set_union(LiveSet[MBB]);
      if (!LiveIn[MBB].empty())
        Worklist.insert(MBB->pred_begin(), MBB->pred_end());
    }

    // Propagate that liveness until stable
    while (!Worklist.empty()) {
      MachineBasicBlock *MBB = Worklist.pop_back_val();

      // Compute our new liveout set, then exit early if it hasn't changed
      // despite the contribution of our successor.
      SetVector<SlotInfo> TmpLiveOut = LiveOut[MBB];
      const auto OldLiveOutSize = TmpLiveOut.size();
      for (MachineBasicBlock *Succ : MBB->successors()) {
        assert(LiveIn.count(Succ));
        TmpLiveOut.set_union(LiveIn[Succ]);
      }

      // assert OutLiveOut is a subset of LiveOut
      if (OldLiveOutSize == TmpLiveOut.size()) {
        // If the sets are the same size, then we didn't actually add anything
        // when unioning our successors LiveIn.  Thus, the LiveIn of this block
        // hasn't changed.
        continue;
      }
      LiveOut[MBB] = TmpLiveOut;

      // Apply the effects of this basic block
      SetVector<SlotInfo> LiveTmp = TmpLiveOut;
      LiveTmp.set_subtract(KillSet[MBB]);
      LiveTmp.set_union(LiveSet[MBB]);

      assert(LiveIn.count(MBB));
      SetVector<SlotInfo> &OldLiveIn = LiveIn[MBB];
      // assert: OldLiveIn is a subset of LiveTmp
      if (OldLiveIn.size() != LiveTmp.size()) {
        LiveIn[MBB] = LiveTmp;
        Worklist.insert(MBB->pred_begin(), MBB->pred_end());
      }
    }
  }

  /// Record \p LiveTmp as the live set of the statepoint \p MI.
  void snapshotStatepointLiveness(MachineInstr &MI,
                                  const SetVector<SlotInfo> &LiveTmp,
                                  StatepointLives &LiveData) {
    LiveData[&MI].Slots.remove_if([&](SlotInfo V) {
      int FI = V.first;
      if (AddressTaken.contains(FI))
        return false;
      if (const AllocaInst *AI = MFI.getObjectAllocation(FI)) {
        if (!isPointerByLocalStack(AI, V.second))
          return false;
      } else if (!MFI.isSpillSlotObjectIndex(FI) &&
                 !isPointerByFixedObject(FI)) {
        return false;
      }
      return !LiveTmp.contains(V) &&
             !LiveTmp.contains(std::make_pair(V.first, getAnySlotOffset()));
    });
  }

  /// Compute the live stack pointer set of every statepoint of the function.
  ///
  /// Every basic block is walked backwards only once: the running live set is
  /// snapshotted into each statepoint met during the walk. Restarting the walk
  /// from the end of the block for every single statepoint made this analysis
  /// quadratic in the block length, which dominated the compile time of huge
  /// array literals (thousands of statepoints inside a single basic block).
  ///
  /// \p StatepointsPerMBB holds the number of statepoints of each block, so
  /// that the walk can stop as soon as the last statepoint of the block has
  /// been seen. \c MBB.rbegin() is the bundle aware iterator, hence bundled
  /// instructions are visited through their bundle header, exactly as the
  /// previous per-statepoint walk that also started at \c MBB->rbegin().
  void analyzeAllStatepointLiveness(
      const SetVector<MachineInstr *> &Statepoints, StatepointLives &LiveData,
      const DenseMap<MachineBasicBlock *, size_t> &StatepointsPerMBB) {
    for (MachineBasicBlock &MBB : MF) {
      assert(LiveOut.count(&MBB));

      size_t Remaining = StatepointsPerMBB.lookup(&MBB);
      if (Remaining == 0)
        continue;

      SetVector<SlotInfo> LiveTmp = LiveOut[&MBB];
      for (auto It = MBB.rbegin(), End = MBB.rend(); It != End; ++It) {
        MachineInstr &MI = *It;
        if (!Statepoints.count(&MI)) {
          computeStackLiveStep(MI, LiveTmp);
          continue;
        }
        // `LiveTmp` is the live set of `MI` itself, so record it before the
        // transfer function of `MI` is applied.
        snapshotStatepointLiveness(MI, LiveTmp, LiveData);
        if (--Remaining == 0)
          break;
        computeStackLiveStep(MI, LiveTmp);
      }
    }
  }

private:
  MachineFunction &MF;
  const TargetInstrInfo *TII;
  const MachineFrameInfo &MFI;
  const TargetRegisterInfo *TRI;
  const MachineRegisterInfo &MRI;
  const DataLayout &DL;
  DenseSet<int> AddressTaken;
  FuncArgPointers &ArgPtrs;

  void insertLiveSet(SetVector<SlotInfo> &LiveTmp, int FI, int Offset) {
    assert(FI < MFI.getObjectIndexEnd() && "The FI exceeds the object range.");
    LiveTmp.insert(std::make_pair(FI, Offset));
  }

  void removeLiveSet(SetVector<SlotInfo> &LiveTmp, int FI, int Offset) {
    LiveTmp.remove(std::make_pair(FI, Offset));
  }

  bool isPointerInArray(ArrayType *AT, const int64_t Imm, int64_t CurPos = 0) {
    uint64_t Num = AT->getNumElements();
    Type *ElementType = AT->getElementType();
    if (Imm < CurPos)
      return false;
    if (ElementType->isPointerTy()) {
      uint64_t PtrSize = DL.getPointerSize();
      uint64_t ArraySize = PtrSize * Num;
      if (PtrSize == 0 || static_cast<uint64_t>(Imm - CurPos) >= ArraySize)
        return false;
      return static_cast<uint64_t>(Imm - CurPos) % PtrSize == 0;
    } else if (StructType *EST = dyn_cast<StructType>(ElementType)) {
      uint64_t StructSize = DL.getStructLayout(EST)->getSizeInBytes();
      uint64_t ArraySize = StructSize * Num;
      if (StructSize == 0 || static_cast<uint64_t>(Imm - CurPos) >= ArraySize)
        return false;
      int64_t Offset =
          CurPos +
          static_cast<int64_t>((static_cast<uint64_t>(Imm - CurPos) /
                                StructSize) *
                               StructSize);
      return isPointerInStruct(EST, Imm, Offset);
    } else if (ArrayType *EAT = dyn_cast<ArrayType>(ElementType)) {
      TypeSize ElemTS = DL.getTypeAllocSize(EAT);
      if (ElemTS.isScalable())
        return false;
      uint64_t ElementSize = ElemTS.getFixedValue();
      uint64_t ArraySize = ElementSize * Num;
      if (ElementSize == 0 || static_cast<uint64_t>(Imm - CurPos) >= ArraySize)
        return false;
      int64_t Offset =
          CurPos +
          static_cast<int64_t>((static_cast<uint64_t>(Imm - CurPos) /
                                ElementSize) *
                               ElementSize);
      return isPointerInArray(EAT, Imm, Offset);
    }
    return false;
  }

  // Calculate the location of the field where the imm is located by greedy.
  bool isPointerInStruct(StructType *ST, const int64_t Imm,
                         int64_t CurPos = 0) {
    const StructLayout *Layout = DL.getStructLayout(ST);
    uint64_t StructSize = Layout->getSizeInBytes();
    if (Imm < CurPos || static_cast<uint64_t>(Imm - CurPos) >= StructSize)
      return false;
    unsigned Cur = 0;
    unsigned Next = Cur + 1;
    for (; Cur < ST->getNumElements(); Cur++, Next++) {
      if (Next < ST->getNumElements()) {
        int64_t NextOffset =
            static_cast<int64_t>(Layout->getElementOffset(Next)) + CurPos;
        if (NextOffset <= Imm) {
          continue;
        }
      }

      int64_t Offset =
          static_cast<int64_t>(Layout->getElementOffset(Cur)) + CurPos;
      Type *ET = ST->getElementType(Cur);
      if (ET->isPointerTy()) {
        return Offset == Imm;
      } else if (StructType *EST = dyn_cast<StructType>(ET)) {
        return isPointerInStruct(EST, Imm, Offset);
      } else if (ArrayType *EAT = dyn_cast<ArrayType>(ET)) {
        return isPointerInArray(EAT, Imm, Offset);
      } else {
        return false;
      }
    }
    return false;
  }

  bool isPointerByLocalStack(const AllocaInst *AI, int ByteOffset) {
    if (ByteOffset < 0)
      return false;
    Type *AllocTy = AI->getAllocatedType();
    TypeSize AllocSize = DL.getTypeAllocSize(AllocTy);
    if (AllocSize.isScalable())
      return false;
    uint64_t ElemSize = AllocSize.getFixedValue();
    if (ElemSize == 0)
      return false;
    uint64_t UOff = static_cast<uint64_t>(ByteOffset);
    if (const auto *ArrSize = dyn_cast<ConstantInt>(AI->getArraySize())) {
      uint64_t Count = ArrSize->getZExtValue();
      if (Count == 0 || UOff / ElemSize >= Count)
        return false;
    }
    uint64_t ElemOff = UOff % ElemSize;
    if (auto *ST = dyn_cast<StructType>(AllocTy)) {
      return isPointerInStruct(ST, static_cast<int64_t>(ElemOff));
    } else if (auto *AT = dyn_cast<ArrayType>(AllocTy)) {
      return isPointerInArray(AT, static_cast<int64_t>(ElemOff));
    } else if (AllocTy->isPointerTy()) {
      return ElemOff == 0;
    }
    return false;
  }

  bool isPointerByFixedObject(int Object) {
    for (int FI : ArgPtrs.FIs) {
      if (FI == Object)
        return true;
    }
    return false;
  }
};
} // namespace

void CJStackPointerInserter::getAnalysisUsage(AnalysisUsage &AU) const {
  AU.addRequiredID(UnreachableMachineBlockElimID);
  MachineFunctionPass::getAnalysisUsage(AU);
}

// Only standard safepoint polls (ID 3 inline CJ_MCC_HandleSafepoint or ID 4
// outlined CJ_Safepoint_Stub) emit SM.recordCJStackMap(..., /*RecordAllRef=*/true)
// in X86MCInstLower/AArch64AsmPrinter and unwind through FrameType::SAFEPOINT
// (RecordStubAllRegister). Non-standard calls carrying "gc-safepoint" with
// other IDs fall through to RecordAllRefInReg=false (CSRegMap only), so keep
// them under the callee-saved filter to stay strictly aligned with StackMaps.
static bool isFullRegSaveSafepoint(MachineInstr &MI) {
  StatepointOpers SO(&MI);
  uint64_t ID = SO.getID();
  return ID == Cangjie::CJStatepointID::Safepoint ||
         ID == Cangjie::CJStatepointID::SafepointStub;
}

static bool isPreservedByStatepoint(const MachineInstr &MI, unsigned Reg) {
  for (const MachineOperand &MO : MI.operands()) {
    if (MO.isRegMask() && MO.clobbersPhysReg(Reg))
      return false;
  }
  return true;
}

static bool isTrackableSPReg(unsigned Reg, const MachineFunction &MF,
                             const TargetRegisterInfo *TRI) {
  int DwarfRegNum = TRI->getDwarfRegNum(Reg, false);
  if (DwarfRegNum < 0)
    return false;
  const Triple &TT = MF.getTarget().getTargetTriple();
  if (TT.isX86()) {
    // x86_64 GPRs are DWARF 0..15; exclude RBP (6) and RSP (7), which are not
    // recorded as value slots in the safepoint stub save area.
    return DwarfRegNum <= 15 && DwarfRegNum != 6 && DwarfRegNum != 7;
  }
  if (TT.isAArch64()) {
    // AArch64 safepoint stub saves X0..X28 (DWARF 0..28), excluding FP/LR/SP.
    return DwarfRegNum <= 28;
  }
  return false;
}

bool CJStackPointerInserter::needRewriteCall(MachineInstr &MI) {
  return isStatepointOpcode(MI.getOpcode());
}

void CJStackPointerInserter::filterGCPointer(
    MachineInstr &MI, StatepointOpers &SO, SmallSetVector<unsigned, 16> &Regs,
    SmallSetVector<SlotInfo, 16> &Slots) {
  unsigned GCPtrNumIdx = SO.getNumGCPtrIdx();
  unsigned GCPtrNum = MI.getOperand(GCPtrNumIdx).getImm();
  if (GCPtrNum == 0) {
    return;
  }

  unsigned GCPtrIdx = (unsigned)SO.getFirstGCPtrIdx();
  assert((int)GCPtrIdx != -1);
  while (GCPtrNum--) {
    MachineOperand &MO = MI.getOperand(GCPtrIdx);
    if (MO.isReg() && MO.getReg() != 0) {
      if (Regs.contains(MO.getReg())) {
        Regs.remove(MO.getReg());
      }
    } else if (MO.isImm() && MO.getImm() == StackMaps::IndirectMemRefOp) {
      // A constant GC pointer (e.g. the sentinel produced for relocate of an
      // undef pointer) lives in neither a register nor a stack slot, so there
      // is nothing to track here; any such entry simply falls through.
      int FI = MI.getOperand(GCPtrIdx + 2).getIndex();   // 2: FI index
      int Offset = MI.getOperand(GCPtrIdx + 3).getImm(); // 3: Offset
      SlotInfo StackPair = std::make_pair(FI, Offset);
      if (Slots.contains(StackPair)) {
        Slots.remove(StackPair);
      }
    }

    GCPtrIdx = StackMaps::getNextMetaArgIdx(&MI, GCPtrIdx);
  }
}

void CJStackPointerInserter::recordArgStackPtrs(
    SmallSetVector<unsigned, 16> &Regs, SmallSetVector<SlotInfo, 16> &Slots,
    FuncArgPointers &ArgPtrs) {
  if (!ArgPtrs.Regs.empty()) {
    Regs.insert(ArgPtrs.Regs.begin(), ArgPtrs.Regs.end());
  }

  if (!ArgPtrs.FIs.empty()) {
    for (int FI : ArgPtrs.FIs) {
      Slots.insert(std::make_pair(FI, 0));
    }
  }
}

bool CJStackPointerInserter::rewriteStatepoint(MachineFunction &MF,
                                               MachineInstr &MI,
                                               CJStackLives &StackLives,
                                               FuncArgPointers &AllArgPtrs) {
  SmallSetVector<unsigned, 16> SPRegs;
  SmallSetVector<SlotInfo, 16> SPSlots;
  const TargetRegisterInfo *TRI = MF.getSubtarget().getRegisterInfo();

  StatepointOpers SO(&MI);
  if (SO.isCJStackCheck()) {
    recordArgStackPtrs(SPRegs, SPSlots, AllArgPtrs);
    if (SPRegs.empty() && SPSlots.empty()) {
      return false; // not need rewrite
    }
  } else {
    if (StackLives.empty()) { // not need rewrite
      return false;
    }

    const bool FullRegSave = isFullRegSaveSafepoint(MI);
    for (unsigned Reg : StackLives.Regs) {
      if (!isTrackableSPReg(Reg, MF, TRI) || !isPreservedByStatepoint(MI, Reg))
        continue;
      if (FullRegSave || TRI->isCalleeSavedPhysReg(Reg, MF)) {
        SPRegs.insert(Reg);
      }
    }
    SPSlots.insert(StackLives.Slots.begin(), StackLives.Slots.end());
  }

  // Filter the GC pointer.
  filterGCPointer(MI, SO, SPRegs, SPSlots);
  int Num = SPRegs.size() + SPSlots.size();
  if (Num == 0) {
    return false;
  }

  unsigned NumIdx = SO.getNumStackPtrsIdx();
  assert(MI.getOperand(NumIdx).getImm() == 0 &&
         "The num of stack pointers should be 0!");
  MachineFrameInfo &MFI = MF.getFrameInfo();
  // An under-aligned object (e.g. an align-4 alloca holding a pointer at byte
  // zero) could otherwise be placed on a 4-byte frame offset.
  for (const SlotInfo &S : SPSlots) {
    assert(canAlignStackPtrSlot(MFI, S.first, S.second) &&
           "Unencodable stack pointer slot reached the statepoint!");
    if (!MFI.isFixedObjectIndex(S.first) &&
        MFI.getObjectAlign(S.first) < Align(8))
      MFI.setObjectAlignment(S.first, Align(8));
  }
  MachineInstrBuilder MIB = BuildMI(MF, MI.getDebugLoc(), MI.getDesc());

  // Inherit previous memory operands.
  MIB.cloneMemRefs(MI);
  for (unsigned i = 0; i < MI.getNumOperands(); ++i) {
    MachineOperand &MO = MI.getOperand(i);
    if (i == NumIdx) {
      MIB.addImm(Num);
      for (unsigned j = 0; j < SPRegs.size(); ++j) {
        MIB.addReg(SPRegs[j]);
      }
      for (unsigned j = 0; j < SPSlots.size(); ++j) {
        MIB.addImm(StackMaps::IndirectMemRefOp);
        MIB.addImm(MFI.getObjectSize(SPSlots[j].first));
        MIB.addFrameIndex(SPSlots[j].first);
        MIB.addImm(SPSlots[j].second);
      }
      continue;
    }

    if (!MO.isFI()) {
      // Index of Def operand this Use it tied to.
      // Since Defs are coming before Uses, if Use is tied, then
      // index of Def must be smaller that index of that Use.
      // Also, Defs preserve their position in new MI.
      unsigned TiedTo = i;
      if (MO.isReg() && MO.isTied())
        TiedTo = MI.findTiedOperandIdx(i);
      MIB.add(MO);
      if (TiedTo < i)
        MIB->tieOperands(TiedTo, MIB->getNumOperands() - 1);
    } else {
      MIB.add(MO);
    }
  }
  // STATEPOINT_TAIL_CALL is a terminator (isTerminator/isReturn) and is the
  // last instruction in its block, so MI.getNextNode() is null. Insert the
  // rewritten MI before MI; MI itself is erased later, leaving the rewritten
  // MI in MI's original position. For a regular STATEPOINT (non-terminator)
  // we preserve the original "insert after MI" behavior.
  MachineBasicBlock::iterator InsertPt;
  if (MI.isTerminator())
    InsertPt = MI.getIterator();
  else
    InsertPt = MI.getNextNode();
  MI.getParent()->insert(InsertPt, MIB);
  return true;
}

// Registers overwritten by the inline stack check or by the call to the growth
// stub. See X86AsmPrinter::emitCJStackCheck and
// AArch64AsmPrinter::emitCJStackCheck. X16 and X17 may also be used by a linker
// veneer for the call.
static SmallVector<MCPhysReg, 4>
getStackCheckClobbers(const MachineFunction &MF) {
  const bool IsAArch64 = MF.getTarget().getTargetTriple().isAArch64();
  const auto *TRI = MF.getSubtarget().getRegisterInfo();
  SmallVector<MCPhysReg, 4> Clobbers;
  for (unsigned Reg = 1, E = TRI->getNumRegs(); Reg != E; ++Reg) {
    StringRef Name = TRI->getName(Reg);
    if (IsAArch64 ? Name == "X9" || Name == "X16" || Name == "X17" ||
                        Name == "LR"
                  : Name == "RAX")
      Clobbers.push_back(Reg);
  }
  return Clobbers;
}

// SelectionDAG may split the IR entry block while expanding a select and
// schedule the stack check in a successor. Restore it to the entry before
// attaching incoming argument locations, so frame lowering finds the check
// and annotates it with the stack size.
static void placeStackCheck(MachineFunction &MF, MachineInstr &MI,
                            const FuncArgPointers &ArgPtrs) {
  MachineBasicBlock &Entry = MF.front();
  Entry.splice(Entry.begin(), MI.getParent(), MI.getIterator());

  // Even unused pointer arguments are read by the entry stack map.
  for (MCPhysReg Reg : ArgPtrs.Regs)
    Entry.addLiveIn(Reg);
  Entry.sortUniqueLiveIns();

  // Unlike a normal call, the stack-growth stub preserves incoming arguments.
  // Their copies now follow the check, so keep the live-ins across its mask,
  // except for the registers overwritten by the check itself.
  const auto *TRI = MF.getSubtarget().getRegisterInfo();
  const SmallVector<MCPhysReg, 4> Clobbers = getStackCheckClobbers(MF);
  for (MachineOperand &MO : MI.operands()) {
    if (!MO.isRegMask())
      continue;
    uint32_t *Mask = MF.allocateRegMask();
    unsigned Words = MachineOperand::getRegMaskSize(TRI->getNumRegs());
    std::copy_n(MO.getRegMask(), Words, Mask);
    for (const auto &LI : Entry.liveins())
      for (MCPhysReg Reg : TRI->subregs_inclusive(LI.PhysReg))
        Mask[Reg / 32] |= 1u << (Reg % 32);
    for (MCPhysReg Clobber : Clobbers)
      for (MCRegAliasIterator AI(Clobber, TRI, /*IncludeSelf=*/true);
           AI.isValid(); ++AI)
        Mask[(*AI).id() / 32] &= ~(1u << ((*AI).id() % 32));
    MO.setRegMask(Mask);
  }

  // Lowering must not read a clobbered live-in in the body: the check always
  // ends up ahead of it in the prologue.
  for (MCPhysReg Clobber : Clobbers) {
    if (none_of(Entry.liveins(), [&](const auto &LI) {
          return TRI->regsOverlap(LI.PhysReg, Clobber);
        }))
      continue;
    for (const MachineInstr &I :
         make_range(std::next(MI.getIterator()), Entry.instr_end())) {
      if (I.readsRegister(Clobber, TRI))
        report_fatal_error(Twine("Cangjie stack check clobbers live-in ") +
                           TRI->getName(Clobber) + " in " + MF.getName());
      if (I.modifiesRegister(Clobber, TRI))
        break;
    }
  }
}

bool CJStackPointerInserter::runOnMachineFunction(MachineFunction &MF) {
  bool Changed = false;
  if (!MF.getFunction().hasCangjieGC())
    return Changed;

  // Only the native 64-bit backends have the register and FI conventions
  // modeled below. In particular Wasm may still have virtual registers here.
  const Triple &TT = MF.getTarget().getTargetTriple();
  if ((!TT.isAArch64() && TT.getArch() != Triple::x86_64) ||
      MF.getDataLayout().getPointerSize() != 8) {
    Changed = MF.getCJFuncMetaFlags() != 0;
    MF.setCJFuncMetaFlags(0);
    return Changed;
  }

  // Gather all the MBBs that statepoints need to rewritten, remembering how
  // many statepoints each block holds so that the liveness computation below
  // does not have to scan the blocks again just to count them.
  SetVector<MachineInstr *> Statepoints;
  DenseMap<MachineBasicBlock *, size_t> StatepointsPerMBB;
  for (MachineBasicBlock &MBB : MF) {
    for (MachineInstr &I : MBB) {
      if (needRewriteCall(I)) {
        Statepoints.insert(&I);
        ++StatepointsPerMBB[&MBB];
      }
    }
  }

  // This variable may not be empty and needs to be cleaned.
  SmallVector<MachineInstr *, 64> RemoveMI;
  FuncArgPointers AllArgPtrs, OutArgPtrs;
  bool Precise = parseFuncArgPointers(MF, AllArgPtrs, OutArgPtrs);

  // Records the stack live variable set of each statepoint.
  StatepointLives LiveData;
  StackPointerAnalysis SPA(MF, Statepoints, LiveData, OutArgPtrs, Precise);
  SPA.computeStackPointerMap();

  if (!Statepoints.empty()) {
    StackLives Live(MF, OutArgPtrs);
    Live.computeStackLiveness();
    // The liveness of all the statepoints is computed up front, in a single
    // backwards walk per basic block, so that the rewrites below cannot affect
    // the analysis of the statepoints that are still to be rewritten.
    Live.analyzeAllStatepointLiveness(Statepoints, LiveData, StatepointsPerMBB);
  }
  // Never hand StackMaps a slot it cannot encode; the runtime falls back to
  // scanning the raw frame when the map is not precise.
  const MachineFrameInfo &MFI = MF.getFrameInfo();
  for (auto &Entry : LiveData)
    Entry.second.Slots.remove_if([&](const SlotInfo &S) {
      if (canAlignStackPtrSlot(MFI, S.first, S.second))
        return false;
      Precise = false;
      return true;
    });
  const bool HasOutArgPtrs = !OutArgPtrs.Regs.empty() || !OutArgPtrs.FIs.empty();
  bool HasLivePointers = false;
  for (auto *MI : Statepoints) {
    StatepointOpers SO(MI);
    if (SO.isCJStackCheck()) {
      placeStackCheck(MF, *MI, AllArgPtrs);
      Changed = true;
    }
    if (rewriteStatepoint(MF, *MI, LiveData[MI], AllArgPtrs)) {
      RemoveMI.push_back(MI);
      // A stack check can have entries solely for GC base arguments.
      HasLivePointers |= !SO.isCJStackCheck() || HasOutArgPtrs;
    } else if (!HasLivePointers) {
      // record_mut base/derived pairs can live solely in the GC map.
      HasLivePointers = MI->getOperand(SO.getNumGCPtrIdx()).getImm() != 0;
    }
  }

  if (RemoveMI.size()) {
    for (auto MI : RemoveMI) {
      MI->eraseFromParent();
    }
    Changed = true;
  }

  uint32_t Flags = 0;
  if (Precise && (Statepoints.empty() || EnableStackGrow)) {
    Flags = CJFuncFlagPreciseStackPtrMap;
    if (HasLivePointers && HasOutArgPtrs)
      Flags |= CJFuncFlagMayHoldStackOutPtr;
  }
  Changed |= Flags != MF.getCJFuncMetaFlags();
  MF.setCJFuncMetaFlags(Flags);
  return Changed;
}
