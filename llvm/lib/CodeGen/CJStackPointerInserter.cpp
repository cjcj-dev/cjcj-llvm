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
#include "llvm/CodeGen/MachineDominators.h"
#include "llvm/CodeGen/MachineFrameInfo.h"
#include "llvm/CodeGen/MachineInstr.h"
#include "llvm/CodeGen/MachineInstrBuilder.h"
#include "llvm/CodeGen/MachineRegisterInfo.h"
#include "llvm/CodeGen/Passes.h"
#include "llvm/CodeGen/TargetInstrInfo.h"
#include "llvm/CodeGen/TargetOpcodes.h"
#include "llvm/IR/Instructions.h"
#include "llvm/IR/Statepoint.h"
#include "llvm/MC/MCAsmInfo.h"
#include "llvm/Support/Debug.h"
#include "llvm/Support/ErrorHandling.h"
#include "llvm/Support/raw_ostream.h"
#include "llvm/Target/TargetMachine.h"
#include <queue>

using namespace llvm;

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

// Return true if is x86, and return false if is aarch64.
// Otherwise an error is reported.
bool isX86Triple(MachineFunction &MF) {
  if (MF.getTarget().getTargetTriple().isX86()) {
    return true;
  } else if (MF.getTarget().getTargetTriple().isAArch64()) {
    return false;
  } else {
    report_fatal_error("Unsupported target type!");
  }
}

// Parse the pointer variable in the input parameter of the function.
void parseFuncArgPointers(MachineFunction &MF, FuncArgPointers &Data) {
  Function &F = MF.getFunction();
  if (F.arg_empty())
    return;

  const TargetRegisterInfo *TRI = MF.getSubtarget().getRegisterInfo();
  const bool IsWindows = MF.getTarget().getMCAsmInfo()->usesWindowsCFI();
  const std::vector<MCPhysReg> RegList = TRI->getArgRegs(MF);
  const unsigned MaxRegNum = RegList.size();
  unsigned RegIdx = 0;   // the index of RegList
  unsigned FIIdx = 1;    // the Frame index number
  unsigned FPNum = 0;    // floating point number
  unsigned MaxFPArg = 8; // xmm0-xmm7 in x86 and v0-v7 in aarch64
  if (IsWindows) {
    MaxFPArg = 4; // xmm0-xmm3 in windows
  }

  // Record the index of the parameter and exclude floating-point types.
  for (unsigned i = 0; i < F.arg_size(); ++i) {
    Argument *Arg = F.getArg(i);
    if (Arg->hasStructRetAttr()) {
      Check(i == 0, "The sret arg position is not 0.");
      if (isX86Triple(MF)) {
        MCRegister MCReg(RegList[RegIdx]);
        Data.Regs.push_back(MCReg);
        ++RegIdx;
        if (IsWindows) {
          // Windows registers are used based on parameter locations, that is,
          // location 0:rcx/xmm0, 1:rdx/xmm1, 2:r8/xmm2, 3:r9/xmm3
          ++FPNum;
        }
      } else { // AArch64
        MCRegister X8Reg(TRI->getX8Register());
        Data.Regs.push_back(X8Reg);
      }
      continue;
    }

    Type *ArgTy = Arg->getType();
    if (ArgTy->isVectorTy()) {
      auto *VTy = llvm::dyn_cast<llvm::FixedVectorType>(ArgTy);
      uint64_t NumElements = VTy->getNumElements();
      uint64_t ElementBitSize = VTy->getElementType()->getPrimitiveSizeInBits();
      if ((NumElements * ElementBitSize) <= 128) {
        ++FPNum;
        if (FPNum > MaxFPArg) {
          ++FIIdx; // push to stack when more than max float registers.
        } else {
          if (IsWindows) {
            Check(RegIdx < MaxRegNum, "Register Idx caculate error in windows");
            ++RegIdx;
          }
        }
        continue;
      }
    }

    if (ArgTy->isHalfTy() || ArgTy->isFloatTy() || ArgTy->isDoubleTy()) {
      ++FPNum;
      if (FPNum > MaxFPArg) {
        ++FIIdx; // push to stack when more than max float registers.
      } else {
        if (IsWindows) {
          Check(RegIdx < MaxRegNum, "Register Idx caculate error in windows");
          ++RegIdx;
        }
      }
      continue;
    }

    if (ArgTy->isPointerTy()) {
      if (RegIdx < MaxRegNum) {
        MCRegister MCReg(RegList[RegIdx]);
        Data.Regs.push_back(MCReg);
      } else {
        Data.FIs.push_back(-FIIdx);
      }
    }

    // Parameters beyond the register range are stored in stack frames.
    if (RegIdx < MaxRegNum) {
      ++RegIdx;
      if (IsWindows) {
        Check(FPNum < MaxFPArg, "Float Register Idx caculate error in windows");
        ++FPNum;
      }
    } else {
      ++FIIdx;
    }
  }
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
  const Triple &Target;

  StackOperand(const Triple &Target) : Target(Target) {}

  // Returns the number of bytes offset from the loaded stack address.
  int getLoadStackOffset(MachineInstr &MI) {
    if (Target.isX86()) {
      // x86: $r0 = MOV64rm %stack, 1, $noreg, 8, $noreg
      return MI.getOperand(4).getImm();
    } else if (Target.isAArch64()) {
      // aarch64: $x0 = LDRXui %stack, 1
      return MI.getOperand(2).getImm();
    }
    Check(false, "Incorrect target type");
    return -1;
  }

  // Returns the number of bytes offset from the stored stack address.
  int getStoreStackOffset(MachineInstr &MI) {
    if (Target.isX86()) {
      // x86: MOV64mr %stack, 1, $noreg, 24, $noreg, $rbx
      return MI.getOperand(3).getImm();
    } else if (Target.isAArch64()) {
      // aarch64: STRXui $x20, %stack, 3
      return MI.getOperand(2).getImm();
    }
    Check(false, "Incorrect target type");
    return -1;
  }

  // The destination register is operand 0 for both x86 and aarch64.
  Register getLoadReg(MachineInstr &MI) { return MI.getOperand(0).getReg(); }

  Register getStoreReg(MachineInstr &MI) {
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
};

/// Use data flow analysis to calculate the stack-pointer set on statepoint.
class StackPointerAnalysis : public StackOperand {
public:
  StackPointerAnalysis(MachineFunction &MF,
                       SetVector<MachineInstr *> &Statepoints,
                       StatepointLives &Data, FuncArgPointers &ArgPtrs)
      : StackOperand(MF.getTarget().getTargetTriple()), MF(MF),
        TII(MF.getSubtarget().getInstrInfo()),
        TRI(MF.getSubtarget().getRegisterInfo()), Statepoints(Statepoints),
        Data(Data), ArgPtrs(ArgPtrs) {}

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
      Register ProducedSPReg;
      if (TII->isStoreToStackSlot(MI, FI, MemBytes)) {
        int Imm = getStoreStackOffset(MI);
        int StoreByteOff = Target.isX86() ? Imm : Imm * 8;
        if (MemBytes == 8 && Tmp.contains(getSPData(getStoreReg(MI)))) {
          Tmp.insert(getSPData(FI, Imm, false));
        } else {
          eraseOverlappingSlots(FI, StoreByteOff, MemBytes, Tmp);
        }
      } else if (Target.isX86() && MI.mayStore() && !MI.mayLoad() &&
                 MI.getNumOperands() >= 6 && MI.getOperand(0).isFI() &&
                 MI.getOperand(1).isImm() && MI.getOperand(2).isReg() &&
                 MI.getOperand(2).getReg() == 0 && MI.getOperand(3).isImm() &&
                 MI.getOperand(4).isReg() && MI.getOperand(4).getReg() == 0 &&
                 MI.getOperand(5).isImm()) {
        // Immediate store directly to a stack slot (e.g. MOV64mi32/MOV32mi)
        // overwrites any previously tracked stack pointer in that slot.
        int StoreFI = MI.getOperand(0).getIndex();
        int StoreByteOff = MI.getOperand(3).getImm();
        unsigned StoreBytes = 8;
        if (MI.hasOneMemOperand()) {
          uint64_t Size = (*MI.memoperands_begin())->getSize();
          if (Size > 0 && Size <= 64)
            StoreBytes = static_cast<unsigned>(Size);
        }
        eraseOverlappingSlots(StoreFI, StoreByteOff, StoreBytes, Tmp);
      } else if (TII->isLoadFromStackSlot(MI, FI, MemBytes) && MemBytes == 8) {
        int Imm = getLoadStackOffset(MI);
        if (Tmp.contains(getSPData(FI, Imm, false))) {
          Register DstReg = getLoadReg(MI);
          if (!MI.getOperand(0).isDead()) {
            ProducedSPReg = DstReg;
            Tmp.insert(getSPData(ProducedSPReg));
          }
        }
      } else if (TII->isLEA64r(MI) || TII->isADDXri(MI) || TII->isADDXrr(MI) ||
                 TII->isORRXri(MI)) {
        MachineOperand &RegMO = MI.getOperand(0);
        MachineOperand &SrcMO = MI.getOperand(1);
        if (SrcMO.isFI()) {
          if (!RegMO.isDead()) {
            ProducedSPReg = RegMO.getReg();
            Tmp.insert(getSPData(ProducedSPReg));
          }
        } else {
          assert(SrcMO.isReg() && "Incorrect MI operand!");
          if (SrcMO.getReg() != 0 && Tmp.contains(getSPData(SrcMO.getReg()))) {
            if (!RegMO.isDead()) {
              ProducedSPReg = RegMO.getReg();
              Tmp.insert(getSPData(ProducedSPReg));
            }
          }
        }
      } else if (MI.isCopy()) {
        // $r12 = COPY renamable $rbx
        MachineOperand &DstMO = MI.getOperand(0);
        Register SrcReg = MI.getOperand(1).getReg();
        if (SrcReg != 0 && Tmp.contains(getSPData(SrcReg))) {
          if (!DstMO.isDead()) {
            ProducedSPReg = DstMO.getReg();
            Tmp.insert(getSPData(ProducedSPReg));
          }
        }
      }

      removeDeadReg(MI, Tmp, ProducedSPReg);
    }
  }

private:
  MachineFunction &MF;
  const TargetInstrInfo *TII;
  const TargetRegisterInfo *TRI;
  SetVector<MachineInstr *> &Statepoints;
  StatepointLives &Data;
  FuncArgPointers &ArgPtrs;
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
                            Register PreserveReg = Register()) {
    Tmp.remove_if([&](SPType *SP) {
      auto *RegSP = dyn_cast<RegSPType>(SP);
      if (!RegSP)
        return false;
      Register CurReg = RegSP->getReg();
      if (PreserveReg && CurReg == PreserveReg)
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
      int SlotByteOff = Target.isX86() ? SI.second : SI.second * 8;
      return SlotByteOff < StoreByteOff + static_cast<int>(MemBytes) &&
             StoreByteOff < SlotByteOff + 8;
    });
  }

  void removeDeadReg(MachineInstr &MI, SetVector<SPType *> &Tmp,
                     Register ProducedSPReg = Register()) {
    const bool IsStatepoint = isStatepointOpcode(MI.getOpcode());
    for (unsigned i = 0; i < MI.getNumOperands(); ++i) {
      MachineOperand &MO = MI.getOperand(i);
      if (MO.isRegMask()) {
        Tmp.remove_if([&](SPType *SP) {
          auto *RegSP = dyn_cast<RegSPType>(SP);
          return RegSP && MO.clobbersPhysReg(RegSP->getReg());
        });
        continue;
      }

      if (!MO.isReg() || MO.getReg() == 0)
        continue;

      Register MOReg = MO.getReg();
      assert(Register::isPhysicalRegister(MOReg) &&
             "Cannot be a virtual register in Operand!");
      if (MO.isDef()) {
        // Non-SP definitions overwrite the target register and any overlapping
        // super/sub-register (e.g. $ecx clobbering $rcx). Tied defs on a
        // STATEPOINT relocate an existing register value in place.
        if (IsStatepoint && MO.isTied() && !MO.isDead())
          continue;
        eraseOverlappingRegs(MOReg, Tmp, ProducedSPReg);
      } else if (MO.isKill()) {
        eraseOverlappingRegs(MOReg, Tmp, ProducedSPReg);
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
      int FI;
      unsigned MemBytes;
      if (TII->isStoreToStackSlot(MI, FI, MemBytes) && MemBytes == 8) {
        if (MFI.getObjectAllocation(FI))
          continue;

        if (MFI.isFixedObjectIndex(FI)) {
          if (isPointerByFixedObject(FI)) {
            int Imm = getStoreStackOffset(MI);
            insertLiveSet(KillSet[MBB], FI, Imm);
          }
          continue;
        }

        if (MFI.isSpillSlotObjectIndex(FI)) {
          // The spill is a define point of the stack pointer.
          int Imm = getStoreStackOffset(MI);
          insertLiveSet(KillSet[MBB], FI, Imm);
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
    int FI;
    unsigned MemBytes;

    if (TII->isLoadFromStackSlot(MI, FI, MemBytes) && MemBytes == 8) {
      int Imm = getLoadStackOffset(MI);
      const AllocaInst *AI = MFI.getObjectAllocation(FI);
      if (AI != nullptr) {
        assert(MFI.isAliasedObjectIndex(FI));
        if (isPointerByLocalStack(AI, Imm)) {
          insertLiveSet(LiveTmp, FI, Imm);
        }
        return;
      }
      if (MFI.isFixedObjectIndex(FI)) {
        if (isPointerByFixedObject(FI)) {
          insertLiveSet(LiveTmp, FI, Imm);
        }
        return;
      }
      if (MFI.isSpillSlotObjectIndex(FI)) {
        // The reload is a use point of the stack pointer.
        insertLiveSet(LiveTmp, FI, Imm);
        return;
      }
      assert((MFI.isStatepointSpillSlotObjectIndex(FI) ||
              MFI.isNonGCRootStackObjectIndex(FI)) &&
             "Unknown stack type");
      return;
    }

    if (TII->isStoreToStackSlot(MI, FI, MemBytes) && MemBytes == 8) {
      int Imm = getStoreStackOffset(MI);
      const AllocaInst *AI = MFI.getObjectAllocation(FI);
      if (AI != nullptr) {
        assert(MFI.isAliasedObjectIndex(FI));
        if (isPointerByLocalStack(AI, Imm)) {
          insertLiveSet(LiveTmp, FI, Imm);
        }
        return;
      }
      if (MFI.isFixedObjectIndex(FI)) {
        if (isPointerByFixedObject(FI)) {
          insertLiveSet(LiveTmp, FI, Imm);
        }
        return;
      }
      if (MFI.isSpillSlotObjectIndex(FI)) {
        // The spill is a define point of the stack pointer.
        removeLiveSet(LiveTmp, FI, Imm);
        return;
      }
      assert((MFI.isStatepointSpillSlotObjectIndex(FI) ||
              MFI.isNonGCRootStackObjectIndex(FI)) &&
             "Unknown stack type");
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
    LiveData[&MI].Slots.remove_if(
        [&](SlotInfo V) { return !LiveTmp.contains(V); });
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
    if (ElementType->isPointerTy()) {
      unsigned ArraySize = DL.getPointerSize() * Num;
      Check(ArraySize + CurPos > Imm, "The Imm exceeds the array range.");
      return true;
    } else if (StructType *EST = dyn_cast<StructType>(ElementType)) {
      unsigned StructSize = DL.getStructLayout(EST)->getSizeInBytes();
      unsigned ArraySize = StructSize * Num;
      Check(ArraySize + CurPos > Imm, "The Imm exceeds the array range.");
      int Offset = CurPos;
      while (Offset + StructSize <= Imm) {
        Offset += StructSize;
      }
      return isPointerInStruct(EST, Imm, Offset);
    } else if (ArrayType *EAT = dyn_cast<ArrayType>(ElementType)) {
      unsigned ElementSize = DL.getTypeAllocSize(EAT).getFixedSize();
      unsigned ArraySize = ElementSize * Num;
      Check(ArraySize + CurPos > Imm, "The Imm exceeds the array range.");
      int Offset = CurPos;
      while (Offset + ElementSize <= Imm) {
        Offset += ElementSize;
      }
      return isPointerInArray(EAT, Imm, Offset);
    }
    return false;
  }

  // Calculate the location of the field where the imm is located by greedy.
  bool isPointerInStruct(StructType *ST, const int64_t Imm,
                         int64_t CurPos = 0) {
    const StructLayout *Layout = DL.getStructLayout(ST);
    unsigned StructSize = Layout->getSizeInBytes();
    Check(StructSize + CurPos > Imm, "The Imm exceeds the struct range.");
    unsigned Cur = 0;
    unsigned Next = Cur + 1;
    for (; Cur < ST->getNumElements(); Cur++, Next++) {
      if (Next < ST->getNumElements()) {
        int NextOffset = Layout->getElementOffset(Next) + CurPos;
        if (NextOffset <= Imm) {
          continue;
        }
      }

      int Offset = Layout->getElementOffset(Cur) + CurPos;
      Type *ET = ST->getElementType(Cur);
      if (ET->isPointerTy()) {
        Check(Offset == Imm, "Incorrect offset calculation");
        return true;
      } else if (StructType *EST = dyn_cast<StructType>(ET)) {
        return isPointerInStruct(EST, Imm, Offset);
      } else if (ArrayType *EAT = dyn_cast<ArrayType>(ET)) {
        return isPointerInArray(EAT, Imm, Offset);
      } else {
        return false;
      }
    }
    Check(false, "Incorrect offset calculation");
    return false;
  }

  bool isPointerByLocalStack(const AllocaInst *AI, int Imm) {
    int Offset = Target.isX86() ? Imm : Imm * 8; // 8: pointer size.
    if (auto *ST = dyn_cast<StructType>(AI->getAllocatedType())) {
      return isPointerInStruct(ST, Offset);
    } else if (auto *AT = dyn_cast<ArrayType>(AI->getAllocatedType())) {
      return isPointerInArray(AT, Offset);
    } else if (AI->getAllocatedType()->isPointerTy()) {
      return true;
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

static bool isFullRegSaveSafepoint(MachineInstr &MI) {
  StatepointOpers SO(&MI);
  uint64_t ID = SO.getID();
  if (ID == Cangjie::CJStatepointID::Safepoint ||
      ID == Cangjie::CJStatepointID::SafepointStub)
    return true;
  if (const Function *CalledFunc = SO.getCalledFunction()) {
    return CalledFunc->hasFnAttribute("gc-safepoint") ||
           CalledFunc->isCangjieSafePoint() ||
           CalledFunc->isCangjieSafepointStub();
  }
  return false;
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

  if (Statepoints.empty())
    return Changed;

  // This variable may not be empty and needs to be cleaned.
  SmallVector<MachineInstr *, 64> RemoveMI;
  FuncArgPointers ArgPtrs;
  parseFuncArgPointers(MF, ArgPtrs);

  // Records the stack live variable set of each statepoint.
  StatepointLives LiveData;
  StackPointerAnalysis SPA(MF, Statepoints, LiveData, ArgPtrs);
  SPA.computeStackPointerMap();

  StackLives Live(MF, ArgPtrs);
  Live.computeStackLiveness();
  // The liveness of all the statepoints is computed up front, in a single
  // backwards walk per basic block, so that the rewrites below cannot affect
  // the analysis of the statepoints that are still to be rewritten.
  Live.analyzeAllStatepointLiveness(Statepoints, LiveData, StatepointsPerMBB);
  for (auto *MI : Statepoints) {
    if (rewriteStatepoint(MF, *MI, LiveData[MI], ArgPtrs)) {
      RemoveMI.push_back(MI);
    }
  }

  if (RemoveMI.size()) {
    for (auto MI : RemoveMI) {
      MI->eraseFromParent();
    }
    Changed = true;
  }

  return Changed;
}
