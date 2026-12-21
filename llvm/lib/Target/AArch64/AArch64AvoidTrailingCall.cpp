//===- AArch64AvoidTrailingCall.cpp - Protect managed trailing calls -------===//
//
// Part of the LLVM Project, under the Apache License v2.0 with LLVM Exceptions.
// See https://llvm.org/LICENSE.txt for license information.
// SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
//
//===----------------------------------------------------------------------===//

#include "AArch64.h"
#include "AArch64InstrInfo.h"
#include "llvm/CodeGen/MachineBasicBlock.h"
#include "llvm/CodeGen/MachineFunctionPass.h"
#include "llvm/CodeGen/MachineInstrBuilder.h"
#include "llvm/IR/Function.h"
#include "llvm/InitializePasses.h"
#include <iterator>

using namespace llvm;

namespace {
class AArch64AvoidTrailingCallPass : public MachineFunctionPass {
public:
  AArch64AvoidTrailingCallPass() : MachineFunctionPass(ID) {}

  bool runOnMachineFunction(MachineFunction &MF) override;

  static char ID;

private:
  StringRef getPassName() const override {
    return "AArch64 avoid trailing CangjieGC call";
  }
};
} // namespace

char AArch64AvoidTrailingCallPass::ID = 0;

FunctionPass *llvm::createAArch64AvoidTrailingCallPass() {
  return new AArch64AvoidTrailingCallPass();
}

INITIALIZE_PASS(AArch64AvoidTrailingCallPass, "aarch64-avoid-trailing-call",
                "AArch64 avoid trailing CangjieGC call", false, false)

bool AArch64AvoidTrailingCallPass::runOnMachineFunction(MachineFunction &MF) {
  if (!MF.getFunction().hasCangjieGC())
    return false;

  const AArch64InstrInfo &TII =
      *static_cast<const AArch64InstrInfo *>(MF.getSubtarget().getInstrInfo());
  bool Changed = false;

  for (MachineBasicBlock &MBB : MF) {
    if (!MBB.succ_empty())
      continue;

    auto Last = MBB.rbegin();
    while (Last != MBB.rend() &&
           (Last->isMetaInstruction() || Last->isDebugInstr() ||
            Last->isKill()))
      ++Last;

    if (Last == MBB.rend() || !Last->isCall() || Last->isReturn())
      continue;

    auto InsertPt = std::next(Last.getReverse());
    BuildMI(MBB, InsertPt, Last->getDebugLoc(), TII.get(AArch64::BRK))
        .addImm(1);
    Changed = true;
  }

  return Changed;
}
