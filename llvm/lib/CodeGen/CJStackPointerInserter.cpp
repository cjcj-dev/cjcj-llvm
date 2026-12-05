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
#include "llvm/IR/Instructions.h"
#include "llvm/IR/Statepoint.h"
#include "llvm/MC/MCAsmInfo.h"
#include "llvm/Support/Debug.h"
#include "llvm/Support/ErrorHandling.h"
#include "llvm/Support/raw_ostream.h"
#include "llvm/Target/TargetMachine.h"
#include <limits>
#include <queue>

using namespace llvm;

namespace llvm {
extern cl::opt<bool> EnableStackGrow;
}

char CJStackPointerInserter::ID = 0;
char &llvm::CJStackPointerInserterID = CJStackPointerInserter::ID;
INITIALIZE_PASS_BEGIN(CJStackPointerInserter, "cangjie-stack-pointer-inserter",
                      "Cangjie Stack Pointers Inserter", false, false)
INITIALIZE_PASS_DEPENDENCY(UnreachableMachineBlockElim)
INITIALIZE_PASS_END(CJStackPointerInserter, "cangjie-stack-pointer-inserter",
                    "Cangjie Stack Pointers Inserter", false, false)

namespace {

// Output log information and terminate the program.
void Check(bool Condition, const Twine &Message) {
  if (!Condition) {
    dbgs() << "CJStackPointerInserter-Check: " << Message << "\n";
    report_fatal_error("Broken function found, compilation aborted!");
  }
}

// Incoming stack arguments are identified by their ABI byte offset. Other
// fixed objects (or an unused argument) can break allocation-order numbering.
Optional<int> findPointerArgFI(const MachineFrameInfo &MFI, int64_t Offset) {
  Optional<int> Result;
  for (int FI = MFI.getObjectIndexBegin(); FI < 0; ++FI) {
    if (MFI.isDeadObjectIndex(FI))
      continue;
    int64_t Start = MFI.getObjectOffset(FI), Size = MFI.getObjectSize(FI);
    if (Start >= Offset + 8 || Start + Size <= Offset)
      continue;
    if (Result || Start != Offset || Size != 8 || MFI.isSpillSlotObjectIndex(FI))
      return None;
    Result = FI;
  }
  return Result;
}

bool parseFuncArgPointers(MachineFunction &MF, FuncArgPointers &Data) {
  const Function &F = MF.getFunction();
  const DataLayout &DL = MF.getDataLayout();
  const Triple &TT = MF.getTarget().getTargetTriple();
  const auto *TRI = MF.getSubtarget().getRegisterInfo();
  // Only model conventional 64-bit CJ entry points.
  if ((!TT.isAArch64() && TT.getArch() != Triple::x86_64) ||
      DL.getPointerSize() != 8 || F.isVarArg() ||
      (F.getCallingConv() != CallingConv::C &&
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
                            F.getContext()))
      return false;
  }
  const auto Regs = TRI->getArgRegs(MF);
  const bool Win64 = TT.isX86() && TT.isOSWindows();
  const bool DarwinPCS = TT.isAArch64() && TT.isOSDarwin();
  unsigned GPR = 0, FPR = 0;
  int64_t StackOffset = Win64 ? 32 : 0;
  // Trailing scalar/vector values cannot change any pointer's location.
  ArrayRef<Argument> Args(F.arg_begin(), F.arg_size());
  while (!Args.empty() && !Args.back().getType()->isPtrOrPtrVectorTy() &&
         !Args.back().getType()->isAggregateType())
    Args = Args.drop_back();
  bool Precise = true;
  for (const Argument &Arg : Args) {
    Type *Ty = Arg.getType();
    if (!Ty->isSized() || Arg.hasPassPointeeByValueCopyAttr() || Arg.hasByRefAttr() ||
        Arg.hasNestAttr() || Arg.hasSwiftSelfAttr() || Arg.hasSwiftErrorAttr() ||
        Arg.hasAttribute(Attribute::SwiftAsync) || Arg.hasInRegAttr())
      return false;
    TypeSize Size = DL.getTypeAllocSize(Ty);
    if (Size.isScalable())
      return false;
    if (!Size.getFixedSize())
      continue;
    if (Ty->isPointerTy() && Size.getFixedSize() != 8)
      return false;
    if (Arg.hasStructRetAttr() && TT.isAArch64()) {
      Data.Regs.push_back(TRI->getX8Register());
      continue;
    }

    const bool FP = Ty->isHalfTy() || Ty->isFloatTy() || Ty->isDoubleTy();
    if (!FP && !Ty->isPointerTy() && !Ty->isIntegerTy(128) &&
        !(Ty->isIntegerTy() && Ty->getIntegerBitWidth() <= 64)) {
      // Aggregate classification and exotic legalized types may consume
      // multiple register banks. Never guess a following pointer's location.
      return false;
    }
    unsigned Slots = divideCeil(DL.getTypeSizeInBits(Ty).getFixedSize(), 64);
    uint64_t Bytes = DarwinPCS ? Size.getFixedSize() : 8;
    if (Slots == 2 && TT.isAArch64() && !DarwinPCS)
      GPR = alignTo(GPR, 2);
    if (FP && !Win64) {
      if (FPR++ < 8)
        continue;
    } else if (GPR + Slots <= Regs.size()) {
      if (Ty->isPointerTy())
        Data.Regs.push_back(Regs[GPR]);
      GPR += Slots;
      continue;
    } else if (Slots == 2) {
      // X86 assigns the legalized halves separately. AArch64 puts both
      // halves on a 16-byte boundary when the pair cannot fit in registers.
      Bytes = TT.isX86() ? 8 * (Slots - (Regs.size() - GPR)) : 16;
      GPR = Regs.size();
    }

    StackOffset = alignTo(StackOffset, TT.isX86() ? 8 : Bytes);
    if (Ty->isPointerTy()) {
      if (auto FI = findPointerArgFI(MF.getFrameInfo(), StackOffset))
        Data.FIs.push_back(*FI);
      else
        Precise = false;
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

  unsigned getCorrectedStackSlotBytes(const TargetInstrInfo *TII,
                                      const MachineInstr &MI,
                                      unsigned ReportedBytes) const {
    if (Target.isAArch64()) {
      // AArch64InstrInfo swaps Q (16B) and D (8B) widths in isStoreToStackSlot
      // and isLoadFromStackSlot; normalize to true architectural widths here.
      StringRef OpcName = TII->getName(MI.getOpcode());
      if (OpcName == "STRQui" || OpcName == "LDRQui")
        return 16;
      if (OpcName == "STRDui" || OpcName == "LDRDui")
        return 8;
    }
    return ReportedBytes;
  }

  static bool isKnownNonPointerX86Load(StringRef OpcName) {
    return OpcName.startswith("MOV8rm") || OpcName.startswith("MOV16rm") ||
           OpcName.startswith("MOV32rm") || OpcName.startswith("MOVZX") ||
           OpcName.startswith("MOVSX") || OpcName.startswith("MOVSSrm") ||
           OpcName.startswith("MOVAPSrm") || OpcName.startswith("MOVUPSrm") ||
           OpcName.startswith("MOVAPDrm") || OpcName.startswith("MOVUPDrm") ||
           OpcName.startswith("MOVDQArm") || OpcName.startswith("MOVDQUrm");
  }

  static bool isKnownNonPointerAArch64Load(StringRef OpcName) {
    return OpcName == "LDPWi" || OpcName == "LDNPWi" || OpcName == "LDPQi" ||
           OpcName == "LDNPQi" || OpcName == "LDPDi" || OpcName == "LDNPDi" ||
           OpcName == "LDPSi" || OpcName == "LDNPSi" || OpcName == "LDRWui" ||
           OpcName == "LDRHui" || OpcName == "LDRBui" || OpcName == "LDRQui" ||
           OpcName == "LDRSui" || OpcName == "LDRDui" || OpcName == "LDURWi" ||
           OpcName == "LDURHi" || OpcName == "LDURBi" || OpcName == "LDURQi" ||
           OpcName == "LDURSi" || OpcName == "LDURDi";
  }

  // Decode 8-byte stack-slot loads uniformly for both forward SP propagation
  // and backward liveness: covers zero-offset loads (isLoadFromStackSlot),
  // non-zero offset MOV64rm / CMOV64rm / LDRXui / LDURXi, AArch64 pair loads
  // LDPXi / LDNPXi (both lanes), and records any unrecognized FI load in
  // UnknownLoadFIs so backward liveness conservatively preserves active slots.
  void decodeStackLoads(const TargetInstrInfo *TII, const MachineInstr &MI,
                        SmallVectorImpl<StackSlotAccess> &Loads,
                        SmallVectorImpl<int> &UnknownLoadFIs,
                        bool IncludeFoldedMemOps = true) const {
    if (!MI.mayLoad() || MI.isDebugOrPseudoInstr() ||
        isStatepointOpcode(MI.getOpcode()))
      return;

    int FI = 0;
    unsigned MemBytes = 0;
    if (TII->isLoadFromStackSlot(MI, FI, MemBytes)) {
      if (getCorrectedStackSlotBytes(TII, MI, MemBytes) == 8) {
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
        if (IncludeFoldedMemOps && OpcName == "CMOV64rm" &&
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
        if (isKnownNonPointerX86Load(OpcName)) {
          bool MatchedConst = false;
          for (unsigned Idx = 0; Idx + 4 < MI.getNumOperands(); ++Idx) {
            if (MI.getOperand(Idx).isFI() &&
                MI.getOperand(Idx).getIndex() == LoadFI &&
                MI.getOperand(Idx + 1).isImm() &&
                MI.getOperand(Idx + 1).getImm() == 1 &&
                MI.getOperand(Idx + 2).isReg() &&
                MI.getOperand(Idx + 2).getReg() == 0 &&
                MI.getOperand(Idx + 3).isImm() &&
                MI.getOperand(Idx + 4).isReg() &&
                MI.getOperand(Idx + 4).getReg() == 0) {
              MatchedConst = true;
              break;
            }
          }
          if (MatchedConst)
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
        if (isKnownNonPointerAArch64Load(OpcName))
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
    unsigned MemBytes = 0;
    if (TII->isStoreToStackSlot(MI, FI, MemBytes)) {
      if (getCorrectedStackSlotBytes(TII, MI, MemBytes) == 8) {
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

    // Calculate the livein register of each BB.
    computeLiveinRegs();

    // Seed the stack pointer for each individual block
    for (MachineBasicBlock &MBB : MF) {
      if (MBB.isEntryBlock()) {
        // Initialize seeds as input parameters.
        initialSPData(Ins[&MBB]);
        Outs[&MBB] = Ins[&MBB];
      } else {
        Ins[&MBB].clear();
        Outs[&MBB].clear();
      }

      transferSPData(MBB, Outs[&MBB]);
      if (!Outs[&MBB].empty()) {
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
      const auto OldSize = Tmp.size();
      for (auto *Pred : MBB->predecessors()) {
        Tmp.set_union(Outs[Pred]);
      }

      // assert: OldLiveIn is a subset of NewLiveIn
      if (Tmp.size() == OldSize) {
        // If the sets are the same size, then we didn't actually add anything
        // when unioning our successors SPSet.  Thus, the SPSet of this block
        // hasn't changed.
        continue;
      }

      // Remember the input before transfer modifies it. Duplicate worklist
      // entries need no replay until a predecessor contributes a new pointer.
      Ins[MBB] = Tmp;
      transferSPData(*MBB, Tmp);
      // assert: OldLiveOut is a subset of NewLiveOut
      if (Outs[MBB].size() != Tmp.size()) {
        Outs[MBB] = Tmp;
        for (auto *Succ : MBB->successors()) {
          Enqueue(Succ);
        }
      }
    }
  }

  void transferSPData(MachineBasicBlock &MBB, SetVector<SPType *> &Tmp) {
    updateLiveInRegs(MBB, Tmp);

    for (MachineInstr &MI : MBB) {
      if (MI.isDebugOrPseudoInstr())
        continue;

      if (Statepoints.contains(&MI)) {
        StatepointOpers SI(&MI);
        if (SI.isCJStackCheck())
          continue;

        updateSPDataInStatepoint(&MI, Tmp);
        removeDeadReg(MI, Tmp);
        continue;
      }

      int FI = 0;
      unsigned MemBytes = 0;
      SmallSet<Register, 2> ProducedSPRegs;
      if (MI.mayLoad() && !MI.isCall() &&
          (!ArgPtrs.Regs.empty() || !ArgPtrs.FIs.empty()))
        collectIndirectLoad(MI, Tmp, ProducedSPRegs);
      if (TII->isStoreToStackSlot(MI, FI, MemBytes)) {
        MemBytes = getCorrectedStackSlotBytes(TII, MI, MemBytes);
        int StoreByteOff = getStoreStackOffset(MI);
        eraseOverlappingSlots(FI, StoreByteOff, MemBytes, Tmp);
        if (MemBytes == 8 && Tmp.contains(getSPData(getStoreReg(MI)))) {
          Tmp.insert(getSPData(FI, StoreByteOff, false));
        }
      } else if (MI.mayStore()) {
        handleGeneralStackStore(MI, Tmp);
      } else if (MI.mayLoad()) {
        isConditionalSelectSP(MI, Tmp, ProducedSPRegs);
        SmallVector<StackSlotAccess, 2> Loads;
        SmallVector<int, 2> UnknownLoadFIs;
        decodeStackLoads(TII, MI, Loads, UnknownLoadFIs,
                         /*IncludeFoldedMemOps=*/false);
        for (const StackSlotAccess &L : Loads) {
          if (!L.IsDead && L.Reg != 0 &&
              Tmp.contains(getSPData(L.FI, L.ByteOffset, false))) {
            ProducedSPRegs.insert(L.Reg);
          }
        }
      } else if (propagatesPointerArithmetic(MI, Tmp)) {
        if (!MI.getOperand(0).isDead())
          ProducedSPRegs.insert(MI.getOperand(0).getReg());
      } else if (Optional<DestSourcePair> Copy = TII->isCopyInstr(MI)) {
        // $r12 = COPY renamable $rbx (and MOV64rr / AArch64 ORRXrs alias)
        const MachineOperand &DstMO = *Copy->Destination;
        const MachineOperand &SrcMO = *Copy->Source;
        if (DstMO.isReg() && !DstMO.isDead() && isTrackedReg(SrcMO, Tmp))
          ProducedSPRegs.insert(DstMO.getReg());
      } else {
        isConditionalSelectSP(MI, Tmp, ProducedSPRegs);
      }

      for (Register Reg : ProducedSPRegs)
        Tmp.insert(getSPData(Reg));
      removeDeadReg(MI, Tmp, ProducedSPRegs);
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
    return MO.isReg() && MO.isUse() && !MO.isUndef() && MO.getReg() &&
           Tmp.contains(getSPData(MO.getReg()));
  }

  bool propagatesPointerArithmetic(const MachineInstr &MI,
                                   const SetVector<SPType *> &Tmp) {
    StringRef Op = TII->getName(MI.getOpcode());
    if (Op != "LEA64r" && Op != "ADD64ri8" && Op != "ADD64ri32" &&
        Op != "ADD64rr" && Op != "SUB64ri8" && Op != "SUB64ri32" &&
        Op != "ADDXri" && Op != "ADDXrr" && Op != "ADDXrs" &&
        Op != "SUBXri" && Op != "SUBXrr" && Op != "SUBXrs" && Op != "ORRXri")
      return false;
    const MachineOperand &Base = MI.getOperand(1);
    return Base.isFI() || isTrackedReg(Base, Tmp) ||
           isTrackedReg(MI.getOperand(Op == "LEA64r" ? 3 : 2), Tmp);
  }

  void collectIndirectLoad(const MachineInstr &MI, const SetVector<SPType *> &Tmp,
                           SmallSet<Register, 2> &Produced) {
    if (any_of(MI.operands(), [](const MachineOperand &MO) { return MO.isFI(); }))
      return;
    Optional<ExtAddrMode> Addr = TII->getAddrModeFromMemoryOp(MI, TRI);
    if (!Addr) {
      // An undecoded address may use a tracked register. Guessing which
      // input is the base could put an unrelated integer into the map.
      if (any_of(MI.explicit_uses(),
                 [&](const MachineOperand &MO) { return isTrackedReg(MO, Tmp); }))
        Precise = false;
      return;
    }
    if (!(Addr->BaseReg && Tmp.contains(getSPData(Addr->BaseReg))) &&
        !(Addr->ScaledReg && Tmp.contains(getSPData(Addr->ScaledReg))))
      return;
    // An absent MMO is common after RA. Plain pointer-width loads have an
    // unambiguous width even then. For unknown forms use the raw scan.
    StringRef Op = TII->getName(MI.getOpcode());
    bool Word = Op == "MOV64rm" || Op == "CMOV64rm" || Op == "LDRXui" ||
                Op == "LDURXi";
    if (MI.hasOneMemOperand()) {
      LLT MemTy = (*MI.memoperands_begin())->getMemoryType();
      if (MemTy.isVector() && MemTy.isScalable()) {
        Precise = false;
        return;
      }
      uint64_t Bytes = (*MI.memoperands_begin())->getSize();
      if (Bytes < 8)
        return;
      Word = Bytes == 8;
    }
    if (!Word || MI.getNumExplicitDefs() != 1 ||
        !TRI->getPointerRegClass(MF)->contains(MI.getOperand(0).getReg())) {
      Precise = false;
      return;
    }
    if (!MI.getOperand(0).isDead())
      Produced.insert(MI.getOperand(0).getReg());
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

  bool isConditionalSelectSP(MachineInstr &MI, SetVector<SPType *> &Tmp,
                             SmallSet<Register, 2> &OutRegs) {
    if (MI.getNumOperands() < 3 || !MI.getOperand(0).isReg())
      return false;
    StringRef OpcName = TII->getName(MI.getOpcode());
    if (Target.isX86()) {
      if (OpcName == "CMOV64rr") {
        // $dst = CMOV64rr $src1(tied-def 0), $src2, $cond, implicit $eflags
        if (!MI.getOperand(1).isReg() || !MI.getOperand(2).isReg())
          return false;
        Register Src1 = MI.getOperand(1).getReg();
        Register Src2 = MI.getOperand(2).getReg();
        bool Src1IsSP = !MI.getOperand(1).isUndef() && Src1 != 0 &&
                        Tmp.contains(getSPData(Src1));
        bool Src2IsSP = !MI.getOperand(2).isUndef() && Src2 != 0 &&
                        Tmp.contains(getSPData(Src2));
        if (Src1IsSP || Src2IsSP) {
          if (!MI.getOperand(0).isDead())
            OutRegs.insert(MI.getOperand(0).getReg());
          return true;
        }
        return true; // Handled as conditional select (neither input is SP)
      } else if (OpcName == "CMOV64rm" && MI.getNumOperands() >= 7) {
        // $dst = CMOV64rm $src1(tied-def 0), base, scale, idx, disp, seg, cond
        bool Src1IsSP = MI.getOperand(1).isReg() &&
                        !MI.getOperand(1).isUndef() &&
                        MI.getOperand(1).getReg() != 0 &&
                        Tmp.contains(getSPData(MI.getOperand(1).getReg()));
        bool MemIsSP = false;
        if (MI.getOperand(2).isFI() && MI.getOperand(3).isImm() &&
            MI.getOperand(3).getImm() == 1 && MI.getOperand(4).isReg() &&
            MI.getOperand(4).getReg() == 0 && MI.getOperand(5).isImm() &&
            MI.getOperand(6).isReg() && MI.getOperand(6).getReg() == 0) {
          int FI = MI.getOperand(2).getIndex();
          int Disp = MI.getOperand(5).getImm();
          MemIsSP = Tmp.contains(getSPData(FI, Disp, false));
        }
        if (Src1IsSP || MemIsSP) {
          if (!MI.getOperand(0).isDead())
            OutRegs.insert(MI.getOperand(0).getReg());
        }
        return true; // Handled as conditional select (do not fall through to mayLoad)
      }
    } else if (Target.isAArch64()) {
      if (OpcName == "CSELXr") {
        // $dst = CSELXr $src1, $src2, $cond, implicit $nzcv
        if (!MI.getOperand(1).isReg() || !MI.getOperand(2).isReg())
          return false;
        Register Src1 = MI.getOperand(1).getReg();
        Register Src2 = MI.getOperand(2).getReg();
        bool Src1IsSP = !MI.getOperand(1).isUndef() && Src1 != 0 &&
                        Tmp.contains(getSPData(Src1));
        bool Src2IsSP = !MI.getOperand(2).isUndef() && Src2 != 0 &&
                        Tmp.contains(getSPData(Src2));
        if (Src1IsSP || Src2IsSP) {
          if (!MI.getOperand(0).isDead())
            OutRegs.insert(MI.getOperand(0).getReg());
        }
        return true;
      }
    }
    return false;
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

  void eraseOverlappingSlots(int FI, int StoreByteOff, unsigned MemBytes,
                             SetVector<SPType *> &Tmp) {
    Tmp.remove_if([&](SPType *SP) {
      auto *SlotSP = dyn_cast<SlotSPType>(SP);
      if (!SlotSP)
        return false;
      SlotInfo SI = SlotSP->getSlot();
      if (SI.first != FI)
        return false;
      int SlotByteOff = SI.second;
      return SlotByteOff < StoreByteOff + static_cast<int>(MemBytes) &&
             StoreByteOff < SlotByteOff + 8;
    });
  }

  void eraseAllSlotsInFI(int FI, SetVector<SPType *> &Tmp) {
    Tmp.remove_if([&](SPType *SP) {
      auto *SlotSP = dyn_cast<SlotSPType>(SP);
      return SlotSP && SlotSP->getSlot().first == FI;
    });
  }

  static unsigned inferX86StoreWidth(StringRef OpcName) {
    if (OpcName.startswith("MOV8m") || OpcName.startswith("SET"))
      return 1;
    if (OpcName.startswith("MOV16m"))
      return 2;
    if (OpcName.startswith("MOV32m") || OpcName.startswith("MOVSSmr") ||
        OpcName.startswith("VMOVSS"))
      return 4;
    if (OpcName.startswith("MOV64m") || OpcName.startswith("MOVSDmr") ||
        OpcName.startswith("VMOVSD"))
      return 8;
    if (OpcName.startswith("MOVAPSmr") || OpcName.startswith("MOVUPSmr") ||
        OpcName.startswith("MOVAPDmr") || OpcName.startswith("MOVUPDmr") ||
        OpcName.startswith("MOVDQAmr") || OpcName.startswith("MOVDQUmr"))
      return 16;
    return 0;
  }

  // Handle any store instruction not already matched by isStoreToStackSlot
  // (e.g. non-zero displacement [FI+4], immediate stores, AArch64 pair stores
  // STPXi/STPWi, unscaled stores, or indexed stores touching a frame index).
  void handleGeneralStackStore(MachineInstr &MI, SetVector<SPType *> &Tmp) {
    SmallVector<int, 2> StoreFIs;
    auto AddFI = [&](int FI) {
      if (!llvm::is_contained(StoreFIs, FI))
        StoreFIs.push_back(FI);
    };
    for (const MachineOperand &MO : MI.operands()) {
      if (MO.isFI())
        AddFI(MO.getIndex());
    }
    for (const MachineMemOperand *MMO : MI.memoperands()) {
      if (!MMO->isStore())
        continue;
      if (const auto *FPSV =
              dyn_cast_or_null<FixedStackPseudoSourceValue>(
                  MMO->getPseudoValue())) {
        AddFI(FPSV->getFrameIndex());
      }
    }
    if (StoreFIs.empty())
      return;

    StringRef OpcName = TII->getName(MI.getOpcode());
    const MachineFrameInfo &MFI = MF.getFrameInfo();
    auto ClearUnknownScalarSpillOnly = [&](int StoreFI) {
      // Only clear an entire FI when offset/width cannot be statically decoded
      // AND StoreFI is a single scalar spill slot (<= 8B). Multi-field struct /
      // aliased objects must not be blind-cleared across untouched pointer
      // fields.
      if (MFI.isSpillSlotObjectIndex(StoreFI) &&
          MFI.getObjectSize(StoreFI) <= 8)
        eraseAllSlotsInFI(StoreFI, Tmp);
    };
    for (int StoreFI : StoreFIs) {
      // 1. Target-exact operand decoding for direct FI + constant offset stores.
      bool HasDynamicIndex = false;
      if (Target.isX86()) {
        bool MatchedAddr = false;
        for (unsigned Idx = 0; Idx + 4 < MI.getNumOperands(); ++Idx) {
          if (MI.getOperand(Idx).isFI() &&
              MI.getOperand(Idx).getIndex() == StoreFI &&
              MI.getOperand(Idx + 1).isImm() &&
              MI.getOperand(Idx + 2).isReg() &&
              MI.getOperand(Idx + 3).isImm() &&
              MI.getOperand(Idx + 4).isReg()) {
            if (MI.getOperand(Idx + 1).getImm() == 1 &&
                MI.getOperand(Idx + 2).getReg() == 0 &&
                MI.getOperand(Idx + 4).getReg() == 0) {
              MatchedAddr = true;
              int Disp = MI.getOperand(Idx + 3).getImm();
              // Non-zero displacement 8-byte SP store (e.g. struct alloca field).
              if (OpcName == "MOV64mr" && Idx + 5 < MI.getNumOperands() &&
                  MI.getOperand(Idx + 5).isReg() &&
                  !MI.getOperand(Idx + 5).isUndef() &&
                  Tmp.contains(getSPData(MI.getOperand(Idx + 5).getReg()))) {
                eraseOverlappingSlots(StoreFI, Disp, 8, Tmp);
                Tmp.insert(getSPData(StoreFI, Disp, false));
                break;
              }
              unsigned StoreBytes = 0;
              if (MI.hasOneMemOperand()) {
                const MachineMemOperand *MMO = *MI.memoperands_begin();
                uint64_t Size = MMO->getSize();
                if (MMO->isStore() && Size > 0 && Size <= 64)
                  StoreBytes = static_cast<unsigned>(Size);
              }
              if (StoreBytes == 0)
                StoreBytes = inferX86StoreWidth(OpcName);
              if (StoreBytes > 0)
                eraseOverlappingSlots(StoreFI, Disp, StoreBytes, Tmp);
              else
                ClearUnknownScalarSpillOnly(StoreFI);
            } else {
              HasDynamicIndex = true;
            }
            break;
          }
        }
        if (MatchedAddr)
          continue;
        if (HasDynamicIndex) {
          ClearUnknownScalarSpillOnly(StoreFI);
          continue;
        }
      } else if (Target.isAArch64()) {
        // Pair stores: STPXi/STPWi/STPDi/STPSi/STPQi/STNP* ($Rt1, $Rt2, FI, Imm)
        if (MI.getNumOperands() >= 4 && MI.getOperand(2).isFI() &&
            MI.getOperand(2).getIndex() == StoreFI && MI.getOperand(3).isImm()) {
          int Imm = MI.getOperand(3).getImm();
          unsigned Scale = 0, StoreBytes = 0;
          if (OpcName == "STPXi" || OpcName == "STNPXi" ||
              OpcName == "STPDi" || OpcName == "STNPDi") {
            Scale = 8;
            StoreBytes = 16;
          } else if (OpcName == "STPWi" || OpcName == "STNPWi" ||
                     OpcName == "STPSi" || OpcName == "STNPSi") {
            Scale = 4;
            StoreBytes = 8;
          } else if (OpcName == "STPQi" || OpcName == "STNPQi") {
            Scale = 16;
            StoreBytes = 32;
          }
          if (StoreBytes > 0) {
            int BaseByteOff = Imm * static_cast<int>(Scale);
            eraseOverlappingSlots(StoreFI, BaseByteOff, StoreBytes, Tmp);
            if (OpcName == "STPXi" || OpcName == "STNPXi") {
              if (MI.getOperand(0).isReg() && !MI.getOperand(0).isUndef() &&
                  Tmp.contains(getSPData(MI.getOperand(0).getReg()))) {
                Tmp.insert(getSPData(StoreFI, BaseByteOff, false));
              }
              if (MI.getOperand(1).isReg() && !MI.getOperand(1).isUndef() &&
                  Tmp.contains(getSPData(MI.getOperand(1).getReg()))) {
                Tmp.insert(getSPData(StoreFI, BaseByteOff + 8, false));
              }
            }
            continue;
          }
        }
        // Single scaled/unscaled stores: STR*ui / STUR*i ($Rt, FI, Imm)
        if (MI.getNumOperands() >= 3 && MI.getOperand(1).isFI() &&
            MI.getOperand(1).getIndex() == StoreFI && MI.getOperand(2).isImm()) {
          int Imm = MI.getOperand(2).getImm();
          unsigned Scale = 0, StoreBytes = 0;
          if (OpcName == "STRXui" || OpcName == "STRDui") {
            Scale = 8;
            StoreBytes = 8;
          } else if (OpcName == "STRWui" || OpcName == "STRSui") {
            Scale = 4;
            StoreBytes = 4;
          } else if (OpcName == "STRQui") {
            Scale = 16;
            StoreBytes = 16;
          } else if (OpcName == "STRHui") {
            Scale = 2;
            StoreBytes = 2;
          } else if (OpcName == "STRBui") {
            Scale = 1;
            StoreBytes = 1;
          } else if (OpcName == "STURXi" || OpcName == "STURDi") {
            Scale = 1;
            StoreBytes = 8;
          } else if (OpcName == "STURWi" || OpcName == "STURSi") {
            Scale = 1;
            StoreBytes = 4;
          } else if (OpcName == "STURQi") {
            Scale = 1;
            StoreBytes = 16;
          } else if (OpcName == "STURHi") {
            Scale = 1;
            StoreBytes = 2;
          } else if (OpcName == "STURBi") {
            Scale = 1;
            StoreBytes = 1;
          }
          if (StoreBytes > 0) {
            int ByteOff = Imm * static_cast<int>(Scale);
            eraseOverlappingSlots(StoreFI, ByteOff, StoreBytes, Tmp);
            if ((OpcName == "STRXui" || OpcName == "STURXi") &&
                MI.getOperand(0).isReg() && !MI.getOperand(0).isUndef() &&
                Tmp.contains(getSPData(MI.getOperand(0).getReg()))) {
              Tmp.insert(getSPData(StoreFI, ByteOff, false));
            }
            continue;
          }
        }
        if (OpcName.contains("roX") || OpcName.contains("roW")) {
          ClearUnknownScalarSpillOnly(StoreFI);
          continue;
        }
      }

      // 2. Fallback to MachineMemOperand FixedStack offset/size when exact.
      bool HandledByMMO = false;
      if (MI.hasOneMemOperand()) {
        const MachineMemOperand *MMO = *MI.memoperands_begin();
        uint64_t Size = MMO->getSize();
        if (MMO->isStore() && Size > 0 && Size <= 64) {
          const auto *FPSV = dyn_cast_or_null<FixedStackPseudoSourceValue>(
              MMO->getPseudoValue());
          if (FPSV && FPSV->getFrameIndex() == StoreFI) {
            eraseOverlappingSlots(StoreFI, static_cast<int>(MMO->getOffset()),
                                  static_cast<unsigned>(Size), Tmp);
            HandledByMMO = true;
          }
        }
      }
      // 3. Conservative fallback only for single scalar spill slots (<= 8B).
      if (!HandledByMMO)
        ClearUnknownScalarSpillOnly(StoreFI);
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
        assert((MFI.isStatepointSpillSlotObjectIndex(FI) ||
                MFI.isNonGCRootStackObjectIndex(FI)) &&
               "Unknown stack type");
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
      decodeStackLoads(TII, MI, Loads, UnknownLoadFIs);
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
        assert((MFI.isStatepointSpillSlotObjectIndex(FI) ||
                MFI.isNonGCRootStackObjectIndex(FI)) &&
               "Unknown stack type");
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
        assert((MFI.isStatepointSpillSlotObjectIndex(FI) ||
                MFI.isNonGCRootStackObjectIndex(FI)) &&
               "Unknown stack type");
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
      uint64_t ElementSize = ElemTS.getFixedSize();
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
    uint64_t ElemSize = AllocSize.getFixedSize();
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
  AU.addRequired<MachineDominatorTree>();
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
                                               FuncArgPointers &ArgPtrs) {
  SmallSetVector<unsigned, 16> SPRegs;
  SmallSetVector<SlotInfo, 16> SPSlots;
  const TargetRegisterInfo *TRI = MF.getSubtarget().getRegisterInfo();

  StatepointOpers SO(&MI);
  if (SO.isCJStackCheck()) {
    recordArgStackPtrs(SPRegs, SPSlots, ArgPtrs);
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

bool CJStackPointerInserter::runOnMachineFunction(MachineFunction &MF) {
  bool Changed = false;
  if (!MF.getFunction().hasCangjieGC())
    return Changed;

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

  if (Statepoints.empty()) {
    Changed = MF.getCJFuncMetaFlags() != CJFuncFlagPreciseStackPtrMap;
    MF.setCJFuncMetaFlags(CJFuncFlagPreciseStackPtrMap);
    return Changed;
  }

  // This variable may not be empty and needs to be cleaned.
  SmallVector<MachineInstr *, 64> RemoveMI;
  FuncArgPointers ArgPtrs;
  bool Precise = parseFuncArgPointers(MF, ArgPtrs);

  // Records the stack live variable set of each statepoint.
  StatepointLives LiveData;
  StackPointerAnalysis SPA(MF, Statepoints, LiveData, ArgPtrs, Precise);
  SPA.computeStackPointerMap();

  StackLives Live(MF, ArgPtrs);
  Live.computeStackLiveness();
  // The liveness of all the statepoints is computed up front, in a single
  // backwards walk per basic block, so that the rewrites below cannot affect
  // the analysis of the statepoints that are still to be rewritten.
  Live.analyzeAllStatepointLiveness(Statepoints, LiveData, StatepointsPerMBB);
  bool HasLivePointers = false;
  for (auto *MI : Statepoints) {
    if (rewriteStatepoint(MF, *MI, LiveData[MI], ArgPtrs)) {
      RemoveMI.push_back(MI);
      HasLivePointers = true;
    } else if (!HasLivePointers) {
      // record_mut base/derived pairs can live solely in the GC map.
      StatepointOpers SO(MI);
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
  if (Precise && EnableStackGrow) {
    Flags = CJFuncFlagPreciseStackPtrMap;
    if (HasLivePointers && (!ArgPtrs.Regs.empty() || !ArgPtrs.FIs.empty()))
      Flags |= CJFuncFlagMayHoldStackOutPtr;
  }
  Changed |= Flags != MF.getCJFuncMetaFlags();
  MF.setCJFuncMetaFlags(Flags);
  return Changed;
}
