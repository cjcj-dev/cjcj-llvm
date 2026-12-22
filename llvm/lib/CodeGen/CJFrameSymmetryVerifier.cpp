//===- CJFrameSymmetryVerifier.cpp - Check Cangjie frame symmetry ---------===//
//
// Copyright (c) Huawei Technologies Co., Ltd. 2026. All rights reserved.
// This source file is part of the Cangjie project, licensed under Apache-2.0
// with Runtime Library Exception.
//
// See https://cangjie-lang.cn/pages/LICENSE for license information.
//
//===----------------------------------------------------------------------===//
//
// The Cangjie runtime walks managed frames with the frame record and the stack
// maps, so a prologue and an epilogue that disagree corrupt the stack in ways
// that only show up much later. This pass runs on the final MIR of managed
// x86-64 and AArch64 functions and checks that
//
//   * the prologue allocates exactly MachineFrameInfo::getStackSize() bytes,
//   * SP is back at its entry value at every return,
//   * every callee-saved register the prologue saves is restored on every path
//     to a return, from the slot it was saved to, and nothing else is restored,
//   * no start-PC or method-descriptor slot is stored next to the frame record,
//   * the Win64 frame pointer offset used by the stack maps matches the frame.
//
// SP and FP are tracked as offsets from SP at function entry. Whatever cannot
// be modelled (dynamic allocas, realignment, callee-popped arguments, ...)
// makes a value unknown, and unknown values are never reported.
//
//===----------------------------------------------------------------------===//

#include "llvm/ADT/BitVector.h"
#include "llvm/ADT/DenseMap.h"
#include "llvm/ADT/STLExtras.h"
#include "llvm/ADT/STLFunctionalExtras.h"
#include "llvm/ADT/SmallVector.h"
#include "llvm/ADT/StringSwitch.h"
#include "llvm/CodeGen/MachineFrameInfo.h"
#include "llvm/CodeGen/MachineFunction.h"
#include "llvm/CodeGen/MachineFunctionPass.h"
#include "llvm/CodeGen/Passes.h"
#include "llvm/CodeGen/TargetFrameLowering.h"
#include "llvm/CodeGen/TargetInstrInfo.h"
#include "llvm/CodeGen/TargetLowering.h"
#include "llvm/CodeGen/TargetRegisterInfo.h"
#include "llvm/CodeGen/TargetSubtargetInfo.h"
#include "llvm/IR/InstIterator.h"
#include "llvm/IR/InstrTypes.h"
#include "llvm/InitializePasses.h"
#include "llvm/Support/ErrorHandling.h"
#include "llvm/Support/raw_ostream.h"
#include "llvm/Target/TargetMachine.h"
#include <optional>

using namespace llvm;

#define DEBUG_TYPE "cj-frame-symmetry-verifier"

namespace {

using Offset = std::optional<int64_t>;

struct FrameState {
  Offset SP; // Offset from SP at function entry.
  Offset FP; // Same, once the frame pointer is established.
  // Both vectors are indexed like FrameVerifier::Tracked.
  SmallVector<Offset, 0> SavedSlots;
  BitVector Restored;

  bool operator==(const FrameState &O) const {
    return SP == O.SP && FP == O.FP && SavedSlots == O.SavedSlots &&
           Restored == O.Restored;
  }
  void merge(const FrameState &O) {
    if (SP != O.SP)
      SP = std::nullopt;
    if (FP != O.FP)
      FP = std::nullopt;
    for (unsigned I = 0, E = SavedSlots.size(); I != E; ++I)
      if (SavedSlots[I] != O.SavedSlots[I])
        SavedSlots[I] = std::nullopt;
    Restored &= O.Restored;
  }
};

// Materialized allocation sizes are only tracked within one block.
struct BlockState : FrameState {
  explicit BlockState(const FrameState &In) : FrameState(In) {}
  std::optional<std::pair<Register, int64_t>> LastConstant;
};

class FrameVerifier {
public:
  explicit FrameVerifier(const MachineFunction &MF)
      : MF(MF), MFI(MF.getFrameInfo()), TII(*MF.getSubtarget().getInstrInfo()),
        TRI(*MF.getSubtarget().getRegisterInfo()),
        TFI(*MF.getSubtarget().getFrameLowering()),
        TT(MF.getTarget().getTargetTriple()), IsX86(TT.isX86()),
        HasFP(TFI.hasFP(MF)) {
    SPReg = MF.getSubtarget()
                .getTargetLowering()
                ->getStackPointerRegisterToSaveRestore();
    if (HasFP)
      FPReg = TRI.getFrameRegister(MF);
  }

  void run();

private:
  struct TrackedReg {
    MCRegister Reg;
    bool MustRestore;
    bool Saved = false;
  };

  const MachineFunction &MF;
  const MachineFrameInfo &MFI;
  const TargetInstrInfo &TII;
  const TargetRegisterInfo &TRI;
  const TargetFrameLowering &TFI;
  const Triple &TT;
  const bool IsX86;
  const bool HasFP;
  Register SPReg;
  Register FPReg;
  bool OwnCalleePop = false; // This function may pop its stack arguments.
  bool CallsMayPop = false;  // Some callee may pop its stack arguments.
  SmallVector<TrackedReg, 16> Tracked;

  [[noreturn]] void fail(const Twine &Msg) const {
    report_fatal_error("Cangjie frame symmetry verification failed in '" +
                           MF.getName() + "': " + Msg,
                       /*gen_crash_diag=*/false);
  }

  bool mayPopArguments(CallingConv::ID CC) const {
    return MF.getTarget().Options.GuaranteedTailCallOpt ||
           CC == CallingConv::Tail || CC == CallingConv::SwiftTail;
  }

  bool isReg(const MachineOperand &MO, Register R) const {
    return R && MO.isReg() && MO.getReg() == R;
  }

  /// The tracked offset of \p MO if it is SP or FP.
  Offset valueOf(const MachineOperand &MO, const FrameState &S) const {
    if (isReg(MO, SPReg))
      return S.SP;
    if (isReg(MO, FPReg))
      return S.FP;
    return std::nullopt;
  }

  void collectSaves();
  void checkLegacySlots() const;
  void checkPrologue(const FrameState &S, bool WholePrologueInEntry) const;
  void checkReturn(const MachineInstr &MI, const FrameState &S) const;
  Offset spillSlot(const MachineInstr &MI, const MachineOperand &MO,
                   const FrameState &S) const;
  void forEachRestore(
      const MachineInstr &MI,
      function_ref<void(const MachineOperand &, unsigned)> Visit) const;
  void checkRestores(const MachineInstr &MI, const FrameState &S) const;
  void transfer(const MachineInstr &MI, BlockState &S) const;
  bool stepX86(const MachineInstr &MI, StringRef Name, BlockState &S) const;
  bool stepAArch64(const MachineInstr &MI, StringRef Name, FrameState &S) const;
};

void FrameVerifier::collectSaves() {
  for (const CalleeSavedInfo &CS : MFI.getCalleeSavedInfo())
    if (!CS.isSpilledToReg())
      Tracked.push_back({CS.getReg(), CS.isRestored()});
  // x86 drops the frame pointer from the callee-saved list and saves it in
  // emitPrologue.
  if (HasFP && none_of(Tracked, [&](const TrackedReg &T) {
        return T.Reg == FPReg.asMCReg();
      }))
    Tracked.push_back({FPReg.asMCReg(), true});

  for (const MachineBasicBlock &MBB : MF)
    for (const MachineInstr &MI : MBB) {
      if (!MI.getFlag(MachineInstr::FrameSetup) || !MI.mayStore())
        continue;
      for (const MachineOperand &MO : MI.explicit_uses()) {
        if (!MO.isReg() || !MO.getReg().isPhysical() || MO.isUndef())
          continue;
        // A standalone MIR test can omit the callee-saved frame objects.
        // Recover the saved registers from the pushes and stores themselves.
        if (isReg(MO, SPReg))
          continue;
        auto It = find_if(Tracked, [&](const TrackedReg &T) {
          return TRI.regsOverlap(MO.getReg(), T.Reg);
        });
        if (It != Tracked.end())
          It->Saved = true;
        else if (MFI.getCalleeSavedInfo().empty() &&
                 TRI.isCalleeSavedPhysReg(MO.getReg().asMCReg(), MF))
          Tracked.push_back({MO.getReg().asMCReg(), true, true});
      }
    }
}

/// The runtime finds the start PC and the method descriptor in __cjfuncmap.
/// Nothing may be stored between the frame record and the callee saves.
void FrameVerifier::checkLegacySlots() const {
  for (const MachineInstr &MI : MF.front()) {
    if (!MI.getFlag(MachineInstr::FrameSetup))
      continue;
    StringRef Name = TII.getName(MI.getOpcode());
    if (IsX86) {
      if (MI.isCall() && MI.getNumExplicitOperands() &&
          MI.getOperand(0).isImm())
        fail("prologue pushes the start PC");
      // RAX is saved around the stack probe and pushed to realign the stack.
      if (Name == "PUSH64r" && !MI.getOperand(0).isUndef() &&
          StringRef(TRI.getName(MI.getOperand(0).getReg())) != "RAX" &&
          none_of(Tracked, [&](const TrackedReg &T) {
            return TRI.regsOverlap(MI.getOperand(0).getReg(), T.Reg);
          }))
        fail("prologue pushes " +
             Twine(TRI.getName(MI.getOperand(0).getReg())) +
             ", which is not a callee-saved register");
      continue;
    }
    if (Name == "ADR")
      fail("prologue materializes the start PC");
    if (MI.mayStore() && HasFP && MI.getNumExplicitOperands() >= 2) {
      const MachineOperand &Imm =
          MI.getOperand(MI.getNumExplicitOperands() - 1);
      const MachineOperand &Base =
          MI.getOperand(MI.getNumExplicitOperands() - 2);
      if (isReg(Base, FPReg) && Imm.isImm() && Imm.getImm() < 0 &&
          none_of(Tracked, [&](const TrackedReg &T) {
            return T.Reg != FPReg.asMCReg() && MI.readsRegister(T.Reg, &TRI);
          }))
        fail("prologue stores a Cangjie slot below the frame record");
    }
  }
}

void FrameVerifier::checkPrologue(const FrameState &S,
                                  bool WholePrologueInEntry) const {
  if (HasFP && S.FP) {
    for (auto [I, T] : enumerate(Tracked)) {
      Offset Slot = S.SavedSlots[I];
      if (T.Reg != FPReg.asMCReg() || !Slot)
        continue;
      int64_t Expected = *Slot - *S.FP;
      if (IsX86 && TT.isOSWindows()) {
        int64_t Recorded = MFI.getWin64FramePointerOffset();
        if (Recorded != Expected)
          fail("Win64 frame pointer offset is " + Twine(Recorded) +
               ", but the frame pointer is saved " + Twine(Expected) +
               " bytes above it");
      } else if (Expected != 0) {
        fail("frame pointer is at offset " + Twine(*S.FP) + ", but saved at " +
             Twine(*Slot));
      }
    }
  }

  if (!S.SP || !WholePrologueInEntry || TRI.hasStackRealignment(MF) ||
      !TFI.hasReservedCallFrame(MF) || OwnCalleePop || CallsMayPop ||
      MF.getFunction().getCallingConv() == CallingConv::X86_INTR)
    return;
  // An AArch64 leaf may leave its locals in the red zone, and Windows places
  // the varargs save area outside of the stack size.
  if (!IsX86 && (TT.isOSWindows() || !(HasFP || MFI.hasCalls())))
    return;
  if (-*S.SP != static_cast<int64_t>(MFI.getStackSize()))
    fail("prologue allocates " + Twine(-*S.SP) +
         " bytes, but the stack size is " + Twine(MFI.getStackSize()));
}

void FrameVerifier::checkReturn(const MachineInstr &MI,
                                const FrameState &S) const {
  auto Block = [&] {
    std::string Name;
    raw_string_ostream(Name) << printMBBReference(*MI.getParent());
    return Name;
  };
  for (unsigned I = 0, E = Tracked.size(); I != E; ++I)
    if (Tracked[I].MustRestore && !S.Restored[I])
      fail("callee-saved register " + Twine(TRI.getName(Tracked[I].Reg)) +
           " is saved but not restored in " + Block());
  // Callee-popped arguments move SP away from its entry value.
  if (OwnCalleePop && (!IsX86 || MI.isCall()))
    return;
  if (S.SP && *S.SP != 0)
    fail("stack pointer is off by " + Twine(*S.SP) +
         " bytes at the return in " + Block());
}

// Paired AArch64 loads and stores encode offsets in register-sized units.
static int64_t pairScale(StringRef Name) {
  return StringSwitch<int64_t>(Name.substr(3, 1))
      .Cases({"X", "D"}, 8)
      .Case("Q", 16)
      .Cases({"W", "S"}, 4)
      .Default(0);
}

// Compute the memory address before applying the instruction's writeback.
Offset FrameVerifier::spillSlot(const MachineInstr &MI,
                                const MachineOperand &MO,
                                const FrameState &S) const {
  StringRef Name = TII.getName(MI.getOpcode());
  if (IsX86 && Name == "PUSH64r" && S.SP)
    return *S.SP - 8;
  if (IsX86 && Name == "POP64r")
    return S.SP;
  if (!IsX86 && (Name.starts_with("STP") || Name.starts_with("LDP"))) {
    int64_t Scale = pairScale(Name);
    unsigned N = MI.getNumExplicitOperands();
    if (!Scale || N < 4 || !MI.getOperand(N - 1).isImm())
      return std::nullopt;
    Offset Base = valueOf(MI.getOperand(N - 2), S);
    if (!Base)
      return std::nullopt;
    int64_t Index = Name.ends_with("post") ? 0 : MI.getOperand(N - 1).getImm();
    return *Base + (Index + (&MO == &MI.getOperand(N - 3))) * Scale;
  }

  const MachineOperand *Base;
  int64_t Disp;
  bool Scalable;
  if (TII.getMemOperandWithOffset(MI, Base, Disp, Scalable, &TRI) &&
      !Scalable && Base != &MO)
    if (Offset Addr = valueOf(*Base, S))
      return *Addr + Disp;
  return std::nullopt;
}

// Use Tracked.size() for a reload with no corresponding save.
void FrameVerifier::forEachRestore(
    const MachineInstr &MI,
    function_ref<void(const MachineOperand &, unsigned)> Visit) const {
  if (!MI.getFlag(MachineInstr::FrameDestroy) || !MI.mayLoad() || MI.isCall() ||
      MI.isReturn())
    return;
  for (const MachineOperand &MO : MI.all_defs()) {
    if (MO.isImplicit() || !MO.getReg().isPhysical() || isReg(MO, SPReg))
      continue;
    bool Known = false;
    for (unsigned I = 0, E = Tracked.size(); I != E; ++I) {
      if (!TRI.regsOverlap(MO.getReg(), Tracked[I].Reg))
        continue;
      Known = true;
      Visit(MO, I);
    }
    if (!Known)
      Visit(MO, Tracked.size());
  }
}

void FrameVerifier::checkRestores(const MachineInstr &MI,
                                  const FrameState &S) const {
  forEachRestore(MI, [&](const MachineOperand &MO, unsigned I) {
    if (I == Tracked.size()) {
      for (const MCPhysReg *CSR = MF.getRegInfo().getCalleeSavedRegs();
           CSR && *CSR; ++CSR)
        if (MCRegister(*CSR) == MO.getReg().asMCReg())
          fail("callee-saved register " + Twine(TRI.getName(MO.getReg())) +
               " is restored but was never saved");
      return;
    }
    Offset Slot = spillSlot(MI, MO, S);
    if (Slot && S.SavedSlots[I] && Slot != S.SavedSlots[I])
      fail("callee-saved register " + Twine(TRI.getName(Tracked[I].Reg)) +
           " is restored from offset " + Twine(*Slot) + ", but saved at " +
           Twine(*S.SavedSlots[I]));
  });
}

/// Returns true if the effect of \p MI on SP and FP has been modelled.
bool FrameVerifier::stepX86(const MachineInstr &MI, StringRef Name,
                            BlockState &S) const {
  auto Adjust = [&](int64_t Delta) {
    if (S.SP)
      *S.SP += Delta;
    return true;
  };
  if (Name.starts_with("PUSH2"))
    return Adjust(-16);
  if (Name.starts_with("PUSH64") || Name.starts_with("PUSHP64") ||
      Name == "PUSHF64") {
    Adjust(-8);
    return true;
  }
  if (Name.starts_with("POP2") || Name.starts_with("POP64") ||
      Name.starts_with("POPP64") || Name == "POPF64") {
    Adjust(Name.starts_with("POP2") ? 16 : 8);
    if (FPReg && MI.modifiesRegister(FPReg, &TRI))
      S.FP = std::nullopt;
    return true;
  }
  if (Name == "LEAVE64") {
    S.SP = S.FP;
    Adjust(8);
    S.FP = std::nullopt;
    return true;
  }

  if (!MI.getNumExplicitOperands())
    return false;
  const MachineOperand &Dst = MI.getOperand(0);
  auto Assign = [&](Offset Value) {
    (isReg(Dst, SPReg) ? S.SP : S.FP) = Value;
    return true;
  };
  if (!isReg(Dst, SPReg) && !isReg(Dst, FPReg))
    return false;
  if (Name == "MOV64rr")
    return Assign(valueOf(MI.getOperand(1), S));
  if (Name == "LEA64r") {
    Offset Base = valueOf(MI.getOperand(1), S);
    if (!Base || MI.getOperand(3).getReg() || !MI.getOperand(4).isImm())
      return Assign(std::nullopt);
    return Assign(*Base + MI.getOperand(4).getImm());
  }
  int64_t Sign = Name.starts_with("ADD64")   ? 1
                 : Name.starts_with("SUB64") ? -1
                                             : 0;
  if (!Sign || MI.getNumExplicitOperands() != 3)
    return false;
  Offset Base = valueOf(MI.getOperand(1), S);
  const MachineOperand &Src = MI.getOperand(2);
  if (!Base)
    return Assign(std::nullopt);
  if (Src.isImm())
    return Assign(*Base + Sign * Src.getImm());
  if (MI.getFlag(MachineInstr::FrameSetup) && Src.isReg() && S.LastConstant &&
      TRI.regsOverlap(Src.getReg(), S.LastConstant->first))
    return Assign(*Base + Sign * S.LastConstant->second);
  return false;
}

/// Returns true if the effect of \p MI on SP and FP has been modelled.
bool FrameVerifier::stepAArch64(const MachineInstr &MI, StringRef Name,
                                FrameState &S) const {
  const unsigned NumOps = MI.getNumExplicitOperands();
  if (NumOps < 4)
    return false;
  const MachineOperand &Dst = MI.getOperand(0);
  if ((Name == "ADDXri" || Name == "SUBXri") &&
      (isReg(Dst, SPReg) || isReg(Dst, FPReg))) {
    Offset Base = valueOf(MI.getOperand(1), S);
    Offset Value;
    if (Base && MI.getOperand(2).isImm()) {
      int64_t Imm = MI.getOperand(2).getImm()
                    << (MI.getOperand(3).getImm() & 0x3f);
      Value = *Base + (Name == "ADDXri" ? Imm : -Imm);
    }
    (isReg(Dst, SPReg) ? S.SP : S.FP) = Value;
    return true;
  }
  // Pre- and post-indexed saves and restores define SP first.
  if (!isReg(Dst, SPReg) || !(Name.ends_with("pre") || Name.ends_with("post")))
    return false;
  int64_t Scale = 1;
  if (Name.starts_with("STP") || Name.starts_with("LDP"))
    Scale = pairScale(Name);
  else if (!Name.starts_with("STR") && !Name.starts_with("LDR"))
    return false;
  const MachineOperand &Imm = MI.getOperand(NumOps - 1);
  if (!Scale || !Imm.isImm())
    return false;
  if (S.SP)
    *S.SP += Imm.getImm() * Scale;
  if (FPReg && MI.modifiesRegister(FPReg, &TRI))
    S.FP = std::nullopt;
  return true;
}

void FrameVerifier::transfer(const MachineInstr &MI, BlockState &S) const {
  if (MI.isMetaInstruction())
    return;
  if (MI.getFlag(MachineInstr::FrameSetup) && MI.mayStore()) {
    for (const MachineOperand &MO : MI.explicit_uses())
      for (auto [I, T] : enumerate(Tracked))
        if (isReg(MO, T.Reg) && !MO.isUndef()) {
          S.SavedSlots[I] = spillSlot(MI, MO, S);
          S.Restored.reset(I);
        }
  }
  forEachRestore(MI, [&](const MachineOperand &, unsigned I) {
    if (I != Tracked.size())
      S.Restored.set(I);
  });
  if (MI.isCall() || MI.getOpcode() == TargetOpcode::STATEPOINT) {
    if (CallsMayPop)
      S.SP = std::nullopt;
    return;
  }
  StringRef Name = TII.getName(MI.getOpcode());
  // The size of a large allocation is materialized in a register.
  if (IsX86 && MI.getFlag(MachineInstr::FrameSetup) && MI.isMoveImmediate() &&
      MI.getOperand(1).isImm()) {
    S.LastConstant = {MI.getOperand(0).getReg(), MI.getOperand(1).getImm()};
    return;
  }
  const bool ModSP = MI.modifiesRegister(SPReg, &TRI);
  const bool ModFP = FPReg && MI.modifiesRegister(FPReg, &TRI);
  if (!ModSP && !ModFP)
    return;
  if (IsX86 ? stepX86(MI, Name, S) : stepAArch64(MI, Name, S))
    return;
  if (ModSP)
    S.SP = std::nullopt;
  if (ModFP)
    S.FP = std::nullopt;
}

void FrameVerifier::run() {
  const Function &F = MF.getFunction();
  OwnCalleePop = mayPopArguments(F.getCallingConv());
  for (const Instruction &I : instructions(F))
    if (const auto *CB = dyn_cast<CallBase>(&I))
      CallsMayPop |= mayPopArguments(CB->getCallingConv());

  collectSaves();

  // Find the end of the prologue.
  const MachineBasicBlock &Entry = MF.front();
  const MachineInstr *PrologueEnd = nullptr;
  bool WholePrologueInEntry = true;
  for (const MachineBasicBlock &MBB : MF)
    for (const MachineInstr &MI : MBB) {
      if (!MI.getFlag(MachineInstr::FrameSetup) || MI.isMetaInstruction())
        continue;
      if (&MBB == &Entry)
        PrologueEnd = &MI;
      else if (MI.modifiesRegister(SPReg, &TRI))
        WholePrologueInEntry = false;
    }

  FrameState EntryState;
  EntryState.SP = 0;
  EntryState.SavedSlots.resize(Tracked.size());
  EntryState.Restored.resize(Tracked.size());
  // An unwinder enters a landing pad with SP of the function body.
  FrameState PadState = EntryState;
  PadState.SP = std::nullopt;

  DenseMap<const MachineBasicBlock *, FrameState> In;
  SmallVector<const MachineBasicBlock *, 16> Worklist;
  auto Propagate = [&](const MachineBasicBlock *MBB, const FrameState &S) {
    auto [It, New] = In.try_emplace(MBB, S);
    if (!New) {
      FrameState Merged = It->second;
      Merged.merge(S);
      if (Merged == It->second)
        return;
      It->second = Merged;
    }
    Worklist.push_back(MBB);
  };

  // Win64 can set up FP without the FrameSetup flag.
  auto PrologueState = [&](BlockState P) {
    if (HasFP && !P.FP)
      for (auto I = std::next(PrologueEnd->getIterator()),
                E = Entry.instr_end();
           I != E && !I->isCall(); ++I)
        if (I->modifiesRegister(FPReg, &TRI)) {
          transfer(*I, P);
          break;
        }
    return P;
  };

  // First converge the reachable block inputs. Once reached, a join can
  // only forget a known offset or clear a restored bit, even on a backedge.
  Propagate(&Entry, EntryState);
  while (!Worklist.empty()) {
    const MachineBasicBlock *MBB = Worklist.pop_back_val();
    BlockState S(In.find(MBB)->second);
    for (const MachineInstr &MI : *MBB) {
      transfer(MI, S);
      // Pad inputs come from the prologue. Keep them unknown if the
      // entry itself has backedges and could be revisited.
      if (&MI == PrologueEnd && Entry.pred_empty()) {
        PadState = PrologueState(S);
        if (!WholePrologueInEntry || !TFI.hasReservedCallFrame(MF) ||
            CallsMayPop)
          PadState.SP = std::nullopt;
      }
    }
    for (const MachineBasicBlock *Succ : MBB->successors())
      Propagate(Succ, Succ->isEHPad() ? PadState : S);
  }

  // Replay from the fixed point. In particular, a probe loop's first trip
  // can give its exit a precise but temporary SP.
  checkLegacySlots();
  for (const TrackedReg &T : Tracked)
    if (!T.Saved)
      fail("callee-saved register " + Twine(TRI.getName(T.Reg)) +
           " is not saved by the prologue");
  for (const MachineBasicBlock &MBB : MF) {
    auto It = In.find(&MBB);
    if (It == In.end())
      continue;
    BlockState S(It->second);
    for (const MachineInstr &MI : MBB) {
      if (MI.isReturn())
        checkReturn(MI, S);
      checkRestores(MI, S);
      transfer(MI, S);
      if (&MI == PrologueEnd)
        checkPrologue(PrologueState(S), WholePrologueInEntry);
    }
  }
}

class CJFrameSymmetryVerifier : public MachineFunctionPass {
public:
  static char ID;
  CJFrameSymmetryVerifier() : MachineFunctionPass(ID) {}

  StringRef getPassName() const override {
    return "Cangjie Frame Symmetry Verifier";
  }
  void getAnalysisUsage(AnalysisUsage &AU) const override {
    AU.setPreservesAll();
    MachineFunctionPass::getAnalysisUsage(AU);
  }
  bool runOnMachineFunction(MachineFunction &MF) override {
    verifyCJFrameSymmetry(MF);
    return false;
  }
};

} // end anonymous namespace

char CJFrameSymmetryVerifier::ID = 0;
char &llvm::CJFrameSymmetryVerifierID = CJFrameSymmetryVerifier::ID;

INITIALIZE_PASS(CJFrameSymmetryVerifier, DEBUG_TYPE,
                "Cangjie Frame Symmetry Verifier", false, false)

void llvm::verifyCJFrameSymmetry(const MachineFunction &MF) {
  const Function &F = MF.getFunction();
  const Triple &TT = MF.getTarget().getTargetTriple();
  if (!F.hasCangjieGC() || F.hasFnAttribute(Attribute::Naked) || MF.empty())
    return;
  if (!(TT.isX86_64() && !TT.isX32()) && !TT.isAArch64(64))
    return;
  // Funclets and __builtin_eh_return have their own frame protocols.
  if (MF.hasEHFunclets() || MF.callsEHReturn())
    return;
  FrameVerifier(MF).run();
}
