//===- CangjieX86MCInstLower.cpp - Cangjie X86 MC lowering ------------===//
#include "X86AsmPrinter.h"
#include "X86MachineFunctionInfo.h"
#include "X86RegisterInfo.h"
#include "X86Subtarget.h"
#include "X86InstrBuilder.h"
#include "MCTargetDesc/X86BaseInfo.h"
#include "MCTargetDesc/X86MCAsmInfo.h"
#include "llvm/CodeGen/CangjieRuntimeLayout.h"
#include "llvm/CodeGen/CangjieTLABLayout.h"
#include "llvm/CodeGen/MachineFrameInfo.h"
#include "llvm/CodeGen/MachineFunction.h"
#include "llvm/CodeGen/StackMaps.h"
#include "llvm/IR/Function.h"
#include "llvm/IR/Statepoint.h"
#include "llvm/MC/MCInstBuilder.h"
#include "llvm/MC/MCContext.h"
#include "llvm/MC/MCAsmInfo.h"
#include "llvm/Target/TargetMachine.h"
#include "llvm/IR/Module.h"
#include "llvm/MC/MCStreamer.h"
#include "llvm/Support/CommandLine.h"
using namespace llvm;
namespace llvm { extern cl::opt<bool> EnableSafepointOutline; }

void X86AsmPrinter::emitGetCJTLSData(int64_t Offset) {
  MCInst LoadFieldInst;
  LoadFieldInst.setOpcode(X86::MOV64rm);
  LoadFieldInst.addOperand(MCOperand::createReg(X86::RAX));
  LoadFieldInst.addOperand(MCOperand::createReg(X86::R15));
  LoadFieldInst.addOperand(MCOperand::createImm(1));
  LoadFieldInst.addOperand(MCOperand::createReg(0));
  LoadFieldInst.addOperand(MCOperand::createImm(Offset));
  LoadFieldInst.addOperand(MCOperand::createReg(0));
  OutStreamer->emitInstruction(LoadFieldInst, getSubtargetInfo());
}

void X86AsmPrinter::emitStackCmp(const MachineInstr &MI) {
  // The MSB（Most Significant Bit）is used to mark
  // whether the stack needs to be recovered.
  // Default is 0, and that means stack need to be recovered.
  // 1 means stack do not need to be recovered.
  if ((MI.peekCJStackSize() >> 31) & 1) {
    // 0x7fffffff: Make MSB to be 0 to get the real size.
    unsigned AddSize = MI.peekCJStackSize() & 0x7fffffff;
    MCInst AddInst;
    AddInst.setOpcode(X86::ADD64ri32);
    AddInst.addOperand(MCOperand::createReg(X86::RAX));
    AddInst.addOperand(MCOperand::createReg(X86::RAX));
    AddInst.addOperand(MCOperand::createImm(AddSize));
    AddInst.addOperand(MCOperand::createImm(0));
    OutStreamer->emitInstruction(AddInst, getSubtargetInfo());
  }
  MCInst CmpInst;
  CmpInst.setOpcode(X86::CMP64rr);
  CmpInst.addOperand(MCOperand::createReg(X86::RSP));
  CmpInst.addOperand(MCOperand::createReg(X86::RAX));
  OutStreamer->emitInstruction(CmpInst, getSubtargetInfo());
}

void X86AsmPrinter::emitCJStackCheck(const MachineInstr &MI) {
  MCContext &Ctx = MF->getContext();
  // stack.check start
  if ((MI.peekCJStackSize() >> 31) & 1) {
    emitGetCJTLSData(getProtectAddrOffsetInCJTLS());
    emitStackCmp(MI);
  } else {
    // Compare RSP directly against the TLS protect address in memory without
    // clobbering RAX (matching emitCJReturnPoll).
    MCInst CmpInst = MCInstBuilder(X86::CMP64rm)
                         .addReg(X86::RSP)
                         .addReg(X86::R15)
                         .addImm(1)
                         .addReg(0)
                         .addImm(getProtectAddrOffsetInCJTLS())
                         .addReg(0);
    OutStreamer->emitInstruction(CmpInst, getSubtargetInfo());
  }

  MCSymbol *StackOverflowSym = Ctx.createTempSymbol("stack.overflow");
  MCInst JmpInst;
  JmpInst.setOpcode(X86::JCC_1);
  JmpInst.addOperand(MCOperand::createExpr(MCSymbolRefExpr::create(
      StackOverflowSym, Ctx)));
  JmpInst.addOperand(MCOperand::createImm(X86::COND_BE));
  OutStreamer->emitInstruction(JmpInst, getSubtargetInfo());
  MCSymbol *StackCheckEndSym = Ctx.createTempSymbol("stack.check.end");
  OutStreamer->emitLabel(StackCheckEndSym);
  StackCheckMap[&MI] = std::make_pair(StackOverflowSym, StackCheckEndSym);
}

int X86AsmPrinter::emitSOFECall(const MachineInstr &MI) {
  MCContext &Ctx = MF->getContext();
  auto SC = StackCheckMap[&MI];
  MCSymbol *StackOverflowSym = SC.first;
  OutStreamer->emitLabel(StackOverflowSym);

  unsigned AddSize = MI.peekCJStackSize();
  const Triple &TT = getSubtargetInfo().getTargetTriple();
  if (TT.isOSWindows()) {
    // The MSB（Most Significant Bit）is used to mark
    // whether the stack needs to be recovered.
    // Default is 0, and that means stack need to be recovered.
    // 1 means stack do not need to be recovered.
    if ((AddSize >> 31) & 1) {
      X86MachineFunctionInfo *X86FI = MF->getInfo<X86MachineFunctionInfo>();
      const int64_t CalleeSaveSize = X86FI->getCalleeSavedFrameSize();
      unsigned TailCallArgReserveSize = -X86FI->getTCReturnAddrDelta();
      AddSize = CalleeSaveSize + TailCallArgReserveSize;
    }
  } else {
    // As for stack growth, leave the callee saves intact. With no start-PC
    // push, both the original SP and the call-site SP are 16-byte aligned.
    unsigned Saved =
        MF->getInfo<X86MachineFunctionInfo>()->getCalleeSavedFrameSize();
    assert(AddSize >= Saved && "frame smaller than callee saves");
    AddSize = alignDown(AddSize - Saved, 16u);
  }

  if (AddSize > 0) {
    MCInst Add;
    Add.setOpcode(X86::ADD64ri32);
    Add.addOperand(MCOperand::createReg(X86::RSP));
    Add.addOperand(MCOperand::createReg(X86::RSP));
    Add.addOperand(MCOperand::createImm(AddSize));
    Add.addOperand(MCOperand::createImm(0));
    OutStreamer->emitInstruction(Add, getSubtargetInfo());
  }

  if (!MF->getTarget().getMCAsmInfo().usesWindowsCFI() &&
      MF->needsFrameMoves()) {
    // Include the return address in the part of the frame still on the stack.
    const auto *TRI = MF->getSubtarget().getRegisterInfo();
    OutStreamer->emitCFIDefCfa(TRI->getDwarfRegNum(X86::RSP, true),
                               MF->getFrameInfo().getStackSize() + 8 - AddSize);
  }

  MCInst CallInst;
  CallInst.setOpcode(X86::CALL64pcrel32);
  MCSymbol *Sym;
  if (MF->getTarget().getTargetTriple().isOSBinFormatMachO()) {
    Sym = Ctx.getOrCreateSymbol("_CJ_MCC_ThrowStackOverflowError");
  } else {
    Sym = Ctx.getOrCreateSymbol("CJ_MCC_ThrowStackOverflowError");
  }
  CallInst.addOperand(MCOperand::createExpr(
      MCSymbolRefExpr::create(Sym, Ctx)));
  OutStreamer->emitInstruction(CallInst, getSubtargetInfo());
  SM.recordCJEmptyStackMap(MI);
  // Keep the noreturn call's return address and stackmap PC strictly inside
  // [FunctionBegin, FunctionEnd) for Win64 SEH and stackmap PC lookup.
  OutStreamer->emitInstruction(MCInstBuilder(X86::INT3), getSubtargetInfo());
  // 3: instruction nums.
  return 3;
}

int X86AsmPrinter::emitStackGrow(const MachineInstr &MI) {
  MCContext &Ctx = MF->getContext();
  auto SC = StackCheckMap[&MI];
  MCSymbol *StackOverflowSym = SC.first;
  MCSymbol *StackCheckEndSym = SC.second;
  OutStreamer->emitLabel(StackOverflowSym);

  // Before invoking the StackGrow function, you need to restore the SP
  // to ensure that the SP does not exceed the threshold.
  X86MachineFunctionInfo *X86FI = MF->getInfo<X86MachineFunctionInfo>();
  const int64_t CalleeSaveSize = X86FI->getCalleeSavedFrameSize();

  unsigned NumBytes = MI.peekCJStackSize();
  bool IsWindowsAndNoRecoverd =
      getSubtargetInfo().getTargetTriple().isOSWindows() &&
      ((NumBytes >> 31) & 0x1);
  if (IsWindowsAndNoRecoverd) {
    // The MSB(Most Significant Bit)is used to mark
    // whether the stack needs to be recovered.
    // Default is 0, and that means stack need to be recovered.
    // 1 means stack do not need to be recovered.
    NumBytes = NumBytes & 0x7fffffff;
  } else {
    assert(NumBytes >= CalleeSaveSize &&
           "frame size is less than callee saved size");
    NumBytes = NumBytes - CalleeSaveSize;
  }

  // FrameSize: Total stack size of the current function.
  int64_t FrameSize = MF->getFrameInfo().getStackSize() + 8; // 8: ra slot
  // Current Allocated Stack Size.
  int64_t AllocaSize = FrameSize - NumBytes;
  bool NeedAlign = false;
  if (AllocaSize % 16) {
    AllocaSize += 8; // 8: sp address align(16)
    NeedAlign = true;
  }

  // Stack size to unwind around the call. This is -8 when nothing below the
  // callee saves can be released and SP still has to be aligned down.
  const int64_t UnwindSize = FrameSize - AllocaSize;
  if (!IsWindowsAndNoRecoverd) {
    if (UnwindSize != 0) {
      MCInst Add;
      Add.setOpcode(X86::ADD64ri32);
      Add.addOperand(MCOperand::createReg(X86::RSP));
      Add.addOperand(MCOperand::createReg(X86::RSP));
      Add.addOperand(MCOperand::createImm(UnwindSize));
      Add.addOperand(MCOperand::createImm(0));
      OutStreamer->emitInstruction(Add, getSubtargetInfo());
    }
  } else {
    if (NeedAlign) {
      MCInst PushInst; // Use push to align sp to 16 bytes.
      PushInst.setOpcode(X86::PUSH64i32);
      PushInst.addOperand(MCOperand::createImm(AllocaSize));
      OutStreamer->emitInstruction(PushInst, getSubtargetInfo());
    }
  }

  MCInst StoreAllocaSize;
  StoreAllocaSize.setOpcode(X86::MOV64ri);
  StoreAllocaSize.addOperand(MCOperand::createReg(X86::RAX));
  StoreAllocaSize.addOperand(MCOperand::createImm(AllocaSize));
  OutStreamer->emitInstruction(StoreAllocaSize, getSubtargetInfo());

  MCInst CallInst;
  CallInst.setOpcode(X86::CALL64pcrel32);
  MCSymbol *Sym = Ctx.getOrCreateSymbol(
      MF->getTarget().getTargetTriple().isOSBinFormatMachO()
          ? "_CJ_MCC_StackGrowStub" : "CJ_MCC_StackGrowStub");
  CallInst.addOperand(MCOperand::createExpr(
      MCSymbolRefExpr::create(Sym, Ctx)));
  OutStreamer->emitInstruction(CallInst, getSubtargetInfo());
  SM.recordCJStackMap(MI, true);

  // Restore the SP status after stack expansion.
  if (!IsWindowsAndNoRecoverd) {
    if (UnwindSize != 0) {
      MCInst Sub;
      Sub.setOpcode(X86::SUB64ri32);
      Sub.addOperand(MCOperand::createReg(X86::RSP));
      Sub.addOperand(MCOperand::createReg(X86::RSP));
      Sub.addOperand(MCOperand::createImm(UnwindSize));
      Sub.addOperand(MCOperand::createImm(0));
      OutStreamer->emitInstruction(Sub, getSubtargetInfo());
    }
  } else {
    if (NeedAlign) {
      MCInst PopInst; // Use pop to restore sp.
      PopInst.setOpcode(X86::POP64r);
      PopInst.addOperand(MCOperand::createReg(X86::RAX));
      OutStreamer->emitInstruction(PopInst, getSubtargetInfo());
    }
  }
  const MCSymbolRefExpr *StackCheckEndExpr =
      MCSymbolRefExpr::create(StackCheckEndSym, Ctx);
  MCInst JccInst;
  JccInst.setOpcode(X86::JMP_1);
  JccInst.addOperand(MCOperand::createExpr(StackCheckEndExpr));
  OutStreamer->emitInstruction(JccInst, getSubtargetInfo());

  // 5: instruction nums.
  return 5;
}

void X86AsmPrinter::emitCJReturnPoll() {
  // HotSpot x86.ad:1963-1978: the caller frame is exposed before this poll.
  auto *PC = OutContext.createTempSymbol("cj_return_pc");
  auto *Slow = OutContext.createTempSymbol("cj_return_slow");
  OutStreamer->emitLabel(PC);
  SM.recordCJReturnMap(*PC);
  EmitAndCountInstruction(MCInstBuilder(X86::CMP64rm)
                             .addReg(X86::RSP).addReg(X86::R15).addImm(1)
                             .addReg(0).addImm(getSafepointCheckAddrOffsetInCJTLS())
                             .addReg(0));
  EmitAndCountInstruction(MCInstBuilder(X86::JCC_4)
                             .addExpr(MCSymbolRefExpr::create(Slow, OutContext))
                             .addImm(X86::COND_A));
  CJReturnPolls.emplace_back(PC, Slow);
}

void X86AsmPrinter::emitCJReturnPollStubs() {
  const Triple &TT = TM.getTargetTriple();
  MCSymbol *MachODescSymbol = nullptr;
  if (!CJReturnPolls.empty() && TT.isOSBinFormatMachO()) {
    Metadata *MD =
        MF->getFunction().getParent()->getModuleFlag("Cangjie_PACKAGE_ID");
    if (isa_and_nonnull<MDString>(MD))
      MachODescSymbol = getCJMachOMethodDescriptor(*CurrentFnSym);
  }
  MCSymbol *FunctionBegin = getFunctionBegin();
  if (!FunctionBegin)
    FunctionBegin = CurrentFnSym;
  for (const auto &Poll : CJReturnPolls) {
    OutStreamer->emitLabel(Poll.second);
    // startPC is the same label used in the function map.
    // r10/r11 are not return registers. GOT jmp does not clobber them.
    EmitAndCountInstruction(MCInstBuilder(X86::LEA64r)
                               .addReg(X86::R10).addReg(X86::RIP).addImm(1)
                               .addReg(0)
                               .addExpr(MCSymbolRefExpr::create(FunctionBegin,
                                                                OutContext))
                               .addReg(0));
    EmitAndCountInstruction(MCInstBuilder(X86::LEA64r)
                               .addReg(X86::R11).addReg(X86::RIP).addImm(1)
                               .addReg(0)
                               .addExpr(MCSymbolRefExpr::create(
                                   Poll.first ? Poll.first : CurrentFnSym,
                                   OutContext))
                               .addReg(0));
    // The Mach-O return-poll ABI passes the descriptor in r9 (SysV x86_64 caller-saved,
    // non-return, saved at -72(%rbp) in HandleReturnSafepointStub.S).
    if (MachODescSymbol) {
      EmitAndCountInstruction(
          MCInstBuilder(X86::LEA64r)
              .addReg(X86::R9)
              .addReg(X86::RIP)
              .addImm(1)
              .addReg(0)
              .addExpr(MCSymbolRefExpr::create(MachODescSymbol, OutContext))
              .addReg(0));
    }
    const bool IsCOFF = TT.isOSBinFormatCOFF();
    // GetExternalSymbolSymbol applies the Mach-O '_' prefix itself.
    auto *Handler =
        GetExternalSymbolSymbol(IsCOFF ? "__imp_CJ_MCC_HandleReturnSafepoint"
                                       : "CJ_MCC_HandleReturnSafepoint");
    // Tail-jump through the handler's GOT slot (the COFF __imp_ symbol is
    // already the import slot), as the LLVM 15 Cangjie fork does.
    EmitAndCountInstruction(
        MCInstBuilder(X86::JMP64m)
            .addReg(X86::RIP).addImm(1).addReg(0)
            .addExpr(MCSymbolRefExpr::create(
                Handler, IsCOFF ? X86::S_None : X86::S_GOTPCREL, OutContext))
            .addReg(0));
  }
  CJReturnPolls.clear();
}

void X86AsmPrinter::emitCJSafepointInlineCheck(const MachineInstr &MI) {
  // On little-endian x86-64, bit 0 of the 64-bit polling word is bit 0 of its
  // lowest byte. Test it directly in memory (5 bytes, no RAX clobber).
  auto &Ctx = OutStreamer->getContext();
  MCSymbol *MILabel = Ctx.createTempSymbol();
  MCSymbol *MILabel1 = Ctx.createTempSymbol();
  const MCSymbolRefExpr *MILabelExpr =
      MCSymbolRefExpr::create(MILabel, OutContext);
  MCInst CmpInst = MCInstBuilder(X86::TEST8mi)
                       .addReg(X86::R15)
                       .addImm(1)
                       .addReg(0)
                       .addImm(getSafepointCheckAddrOffsetInCJTLS())
                       .addReg(0)
                       .addImm(1);
  OutStreamer->emitInstruction(CmpInst, getSubtargetInfo());
  MCInst JccInst;
  JccInst.setOpcode(X86::JCC_1);
  JccInst.addOperand(MCOperand::createExpr(MILabelExpr));
  JccInst.addOperand(MCOperand::createImm(X86::COND_NE));
  OutStreamer->emitInstruction(JccInst, getSubtargetInfo());

  OutStreamer->emitLabel(MILabel1);
  SafepointStackMap.push_back(std::make_tuple(&MI, MILabel, MILabel1));
}

void X86AsmPrinter::emitCJSafepointHandlerCall(bool IsTailCall) {
  const auto *Slot = MF->getFunction().getParent()->getGlobalVariable(
      "CJ_MCC_HandleSafepoint.CJStubGV", true);
  const MCExpr *Addr = MCSymbolRefExpr::create(getSymbol(Slot), OutContext);
  // CALL64m/JMP64m always read eight bytes. Zero-extend x32 code pointers
  // in the call-clobbered scratch register instead.
  bool X32 = Subtarget->isTarget64BitILP32();
  MCInstBuilder Access(X32 ? X86::MOV32rm
                           : (IsTailCall ? X86::JMP64m : X86::CALL64m));
  if (X32)
    Access.addReg(X86::R11D);
  Access.addReg(X86::RIP).addImm(1).addReg(0).addExpr(Addr).addReg(0);
  EmitToStreamer(*OutStreamer, Access);
  if (X32)
    EmitToStreamer(*OutStreamer,
                   MCInstBuilder(IsTailCall ? X86::JMP64r : X86::CALL64r)
                       .addReg(X86::R11));
}

void X86AsmPrinter::emitCJSafepointOutlineStub() {
  MCSymbol *Label = OutContext.createTempSymbol();
  MCInst CMP = MCInstBuilder(X86::TEST8mi)
                   .addReg(X86::R15)
                   .addImm(1)
                   .addReg(0)
                   .addImm(getSafepointCheckAddrOffsetInCJTLS())
                   .addReg(0)
                   .addImm(1);
  MCInst JNE = MCInstBuilder(X86::JCC_1)
                   .addExpr(MCSymbolRefExpr::create(Label, OutContext))
                   .addImm(X86::COND_NE);
  MCInst RET = MCInstBuilder(X86::RET64);
  auto &STI = getSubtargetInfo();
  //   testb   $1, SafePollingAddrOffsetInCJTLS(%r15)
  //   jne .Ltmp0
  //   retq
  // .Ltmp0:
  //   jmpq *CJ_MCC_HandleSafepoint.CJStubGV(%rip)
  OutStreamer->emitInstruction(CMP, STI);
  OutStreamer->emitInstruction(JNE, STI);
  OutStreamer->emitInstruction(RET, STI);
  OutStreamer->emitLabel(Label);
  emitCJSafepointHandlerCall(/*IsTailCall=*/true);
}

void X86AsmPrinter::emitGetCJThreadId(const MachineInstr &MI) {
  const Register Dst = MI.getOperand(0).getReg();
  const int64_t IdOffset = getSubtargetInfo().getTargetTriple().isOSWindows()
                               ? CangjieRuntimeLayout::ThreadIdWindowsX86Offset
                               : CangjieRuntimeLayout::ThreadIdX86Offset;
  MCSymbol *Done = OutContext.createTempSymbol("cjthread_id_end", true);
  auto EmitLoad = [&](Register Base, int64_t Offset) {
    EmitAndCountInstruction(MCInstBuilder(X86::MOV64rm)
                                .addReg(Dst)
                                .addReg(Base)
                                .addImm(1)
                                .addReg(0)
                                .addImm(Offset)
                                .addReg(0));
  };
  //   movq  CJThreadOffset(%r15), %dst
  //   testq %dst, %dst
  //   je    .Lcjthread_id_end
  //   movq  IdOffset(%dst), %dst
  // .Lcjthread_id_end:
  EmitLoad(X86::R15, getCJThreadOffsetInCJTLS());
  EmitAndCountInstruction(
      MCInstBuilder(X86::TEST64rr).addReg(Dst).addReg(Dst));
  EmitAndCountInstruction(
      MCInstBuilder(X86::JCC_1)
          .addExpr(MCSymbolRefExpr::create(Done, OutContext))
          .addImm(X86::COND_E));
  EmitLoad(Dst, IdOffset);
  OutStreamer->emitLabel(Done);
}

void X86AsmPrinter::emitGetCJThreadGCData(const MachineInstr &MI) {
  EmitAndCountInstruction(MCInstBuilder(X86::MOV64rm)
                              .addReg(MI.getOperand(0).getReg())
                              .addReg(X86::R15)
                              .addImm(1)
                              .addReg(0)
                              .addImm(getThreadGCDataOffsetInCJTLS())
                              .addReg(0));
}

void X86AsmPrinter::emitMetadataAddress(const MachineInstr &MI) {
  const Triple &TT = getSubtargetInfo().getTargetTriple();
  MCSymbol *MetadataStart = OutContext.getOrCreateSymbol("__CJMetadataStart");
  MCSymbol *FuncSym = nullptr;
  if (TT.isOSWindows()) {
    // On Windows, __CJMetadataStart is a uintptr_t global holding the .header
    // VA filled by Section.cpp (matching x86_64_windows/Cjstart.S:15-16).
    // leaq  __CJMetadataStart(%rip), %rcx
    EmitAndCountInstruction(
        MCInstBuilder(X86::LEA64r)
            .addReg(X86::RCX)
            .addReg(X86::RIP)
            .addImm(1)
            .addReg(0)
            .addExpr(MCSymbolRefExpr::create(MetadataStart, OutContext))
            .addReg(0));
    // movq  (%rcx), %rcx
    EmitAndCountInstruction(MCInstBuilder(X86::MOV64rm)
                                .addReg(X86::RCX)
                                .addReg(X86::RCX)
                                .addImm(1)
                                .addReg(0)
                                .addImm(0)
                                .addReg(0));
    FuncSym = OutContext.getOrCreateSymbol("CJ_MRT_PreInitializePackage");
  } else if (TT.isOSLinux()) {
    // leaq  __CJMetadataStart(%rip), %rdi
    EmitAndCountInstruction(
        MCInstBuilder(X86::LEA64r)
            .addReg(X86::RDI)
            .addReg(X86::RIP)
            .addImm(1)
            .addReg(0)
            .addExpr(MCSymbolRefExpr::create(MetadataStart, OutContext))
            .addReg(0));
    FuncSym = OutContext.getOrCreateSymbol("CJ_MRT_PreInitializePackage");
  } else if (TT.isOSBinFormatMachO()) {
    // movq  __CJMetadataStart@GOTPCREL(%rip), %rax
    EmitAndCountInstruction(MCInstBuilder(X86::MOV64rm)
                                .addReg(X86::RAX)
                                .addReg(X86::RIP)
                                .addImm(1)
                                .addReg(0)
                                .addExpr(MCSymbolRefExpr::create(
                                    MetadataStart, X86::S_GOTPCREL, OutContext))
                                .addReg(0));
    // movq (%rax), %rdi
    EmitAndCountInstruction(MCInstBuilder(X86::MOV64rm)
                                .addReg(X86::RDI)
                                .addReg(X86::RAX)
                                .addImm(1)
                                .addReg(0)
                                .addImm(0)
                                .addReg(0));
    FuncSym = OutContext.getOrCreateSymbol("_CJ_MRT_PreInitializePackage");
  } else {
    return;
  }
  // callq CJ_MRT_PreInitializePackage
  EmitAndCountInstruction(
      MCInstBuilder(X86::CALL64pcrel32)
          .addExpr(MCSymbolRefExpr::create(FuncSym, OutContext)));
  if (isStatepointOpcode(MI.getOpcode()))
    SM.recordCJStackMap(MI);
  else
    SM.recordCJEmptyStackMap(MI);
  maybeEmitNopAfterCallForWindowsEH(&MI);
}

// Keep the original top and the runtime call arguments intact. Check carry
// before the unsigned end comparison overwrites the flags from the addition.
void X86AsmPrinter::emitCheckedTLABBump(unsigned BufferReg, unsigned TopReg,
                                        unsigned SizeReg, unsigned NewTopReg,
                                        const MCExpr *SlowExpr) {
  EmitAndCountInstruction(MCInstBuilder(X86::MOV64rm)
                              .addReg(BufferReg)
                              .addReg(X86::R15)
                              .addImm(1)
                              .addReg(0)
                              .addImm(getAllocBufferOffsetInCJTLS())
                              .addReg(0));
  EmitAndCountInstruction(MCInstBuilder(X86::MOV64rm)
                              .addReg(TopReg)
                              .addReg(BufferReg)
                              .addImm(1)
                              .addReg(0)
                              .addImm(CangjieTLABLayout::TopOffset)
                              .addReg(0));
  EmitAndCountInstruction(
      MCInstBuilder(X86::MOV64rr).addReg(NewTopReg).addReg(TopReg));
  EmitAndCountInstruction(MCInstBuilder(X86::ADD64rr)
                              .addReg(NewTopReg)
                              .addReg(NewTopReg)
                              .addReg(SizeReg));
  EmitAndCountInstruction(
      MCInstBuilder(X86::JCC_1).addExpr(SlowExpr).addImm(X86::COND_B));
  EmitAndCountInstruction(MCInstBuilder(X86::CMP64rm)
                              .addReg(NewTopReg)
                              .addReg(BufferReg)
                              .addImm(1)
                              .addReg(0)
                              .addImm(CangjieTLABLayout::EndOffset)
                              .addReg(0));
  EmitAndCountInstruction(
      MCInstBuilder(X86::JCC_1).addExpr(SlowExpr).addImm(X86::COND_A));
}

void X86AsmPrinter::emitMccNewObjectForCopyGC(
    MCInst &CallNewObjSlowPath) {
  unsigned AllocBufferReg;
  unsigned AllocPtrReg;
  unsigned TmpReg;
  unsigned ArgReg0;
  unsigned ArgReg1;

  if (!getSubtargetInfo().getTargetTriple().isOSWindows()) {
    AllocBufferReg = X86::RDX;
    AllocPtrReg = X86::RAX;
    TmpReg = X86::R8;
    ArgReg0 = X86::RDI;
    ArgReg1 = X86::RSI;
  } else {
    AllocBufferReg = X86::R9;
    AllocPtrReg = X86::RAX;
    TmpReg = X86::R8;
    ArgReg0 = X86::RCX;
    ArgReg1 = X86::RDX;
  }

  // The fast path is emitted in place of the statepoint call.  A conditional
  // jump directly to CJ_MCC_NewObject would turn the slow path into a tail
  // call, so the runtime would return through the caller's frame instead of
  // continuing after the allocation. Keep an explicit call and a local
  // continuation for the TLAB-overflow case.
  MCSymbol *LSlow = OutContext.createTempSymbol("NewObjectSlowPath", true);
  MCSymbol *LFinish = OutContext.createTempSymbol("NewObjectFinish", true);
  const MCSymbolRefExpr *SlowExpr = MCSymbolRefExpr::create(LSlow, OutContext);
  const MCSymbolRefExpr *FinishExpr = MCSymbolRefExpr::create(LFinish, OutContext);
  MCInst BranchToFinish = MCInstBuilder(X86::JMP_1).addExpr(FinishExpr);
  MCInst CallSlow = MCInstBuilder(X86::CALL64pcrel32)
                       .addOperand(CallNewObjSlowPath.getOperand(0));

  MCInst SetKlass = MCInstBuilder(X86::MOV64mr)
                        .addReg(AllocPtrReg)
                        .addImm(1)
                        .addReg(0)
                        .addImm(CangjieRuntimeLayout::ObjectStateWordOffset)
                        .addReg(0)
                        .addReg(ArgReg0);
  MCInst StoreNewAllocPtr = MCInstBuilder(X86::MOV64mr)
                                .addReg(AllocBufferReg)
                                .addImm(1)
                                .addReg(0)
                                .addImm(CangjieTLABLayout::TopOffset)
                                .addReg(0)
                                .addReg(TmpReg);

  emitCheckedTLABBump(AllocBufferReg, AllocPtrReg, ArgReg1, TmpReg, SlowExpr);
  EmitAndCountInstruction(SetKlass);
  EmitAndCountInstruction(StoreNewAllocPtr);
  EmitAndCountInstruction(BranchToFinish);
  OutStreamer->emitLabel(LSlow);
  EmitAndCountInstruction(CallSlow);
  OutStreamer->emitLabel(LFinish);
}

void X86AsmPrinter::extendStackAndInsertFFIInfoForJmp(MCInst &MovGVToR11,
                                                      unsigned CallFrameSize) {
  EmitAndCountInstruction(MCInstBuilder(X86::MOV64rm)
                              .addReg(X86::R11)
                              .addReg(X86::RSP)
                              .addImm(1)
                              .addReg(0)
                              .addImm(0)
                              .addReg(0));
  EmitAndCountInstruction(MCInstBuilder(X86::SUB64ri8)
                              .addReg(X86::RSP)
                              .addReg(X86::RSP)
                              .addImm(16)
                              .addReg(0));
  EmitAndCountInstruction(MCInstBuilder(X86::MOV64mr)
                              .addReg(X86::RSP)
                              .addImm(1)
                              .addReg(0)
                              .addImm(0)
                              .addReg(0)
                              .addReg(X86::R11));
  EmitAndCountInstruction(MovGVToR11);
  EmitAndCountInstruction(MCInstBuilder(X86::MOV64mr)
                              .addReg(X86::RSP)
                              .addImm(1)
                              .addReg(0)
                              .addImm(16)
                              .addReg(0)
                              .addReg(X86::R11));
  EmitAndCountInstruction(MCInstBuilder(X86::MOV64mi32)
                              .addReg(X86::RSP)
                              .addImm(1)
                              .addReg(0)
                              .addImm(8)
                              .addReg(0)
                              .addImm(CallFrameSize));
  return;
}
