#include "AArch64AsmPrinter.h"
#include "MCTargetDesc/AArch64MCAsmInfo.h"
#include "AArch64.h"
#include "AArch64InstrInfo.h"
#include "AArch64Subtarget.h"
#include "MCTargetDesc/AArch64AddressingModes.h"
#include "llvm/CodeGen/CangjieRuntimeLayout.h"
#include "llvm/CodeGen/CangjieTLABLayout.h"
#include "llvm/CodeGen/CJMetadata.h"
#include "llvm/CodeGen/TargetOpcodes.h"
#include "llvm/MC/MCInstBuilder.h"
#include "llvm/MC/MCContext.h"
#include "llvm/IR/Statepoint.h"
#include "llvm/IR/Module.h"
#include "llvm/Support/CommandLine.h"
using namespace llvm;
namespace llvm { extern cl::opt<bool> EnableStackGrow; extern cl::opt<bool> EnableSafepointOutline; }

MCOperand AArch64AsmPrinter::setGAAndLower(const MachineOperand &MOSym,
                                           const GlobalValue *GV,
                                           unsigned Flag) const {
  MachineOperand MOAddr(MOSym);
  MCOperand Result;
  MOAddr.ChangeToGA(GV, 0);
  if (Flag != AArch64II::MO_NO_FLAG)
    MOAddr.setTargetFlags(Flag);
  MCInstLowering.lowerOperand(MOAddr, Result);
  return Result;
}

static unsigned calculateFrameSize(const MachineFunction *MF,
                                   const MachineInstr &MI) {
  const TargetFrameLowering *TFI = MF->getSubtarget().getFrameLowering();
  const MachineFrameInfo &MFI = MF->getFrameInfo();
  bool IsFunclet = MI.getParent()->isEHFuncletEntry();
  unsigned FrameSize = 0;
  if (IsFunclet) {
    // This is the size of the pushed CSRs.
    unsigned CSSize =
        MF->getInfo<AArch64FunctionInfo>()->getCalleeSavedStackSize();
    // This is the amount of stack a funclet needs to allocate.
    FrameSize = alignTo(CSSize + MF->getFrameInfo().getMaxCallFrameSize(),
                        TFI->getStackAlign());
  } else {
    FrameSize = MFI.getStackSize();
  }
  return FrameSize;
}

// Note: emit specific inst should update inst size info in
// AArch64InstrInfo::getInstSizeInBytes for AArch64 at the same time
//  add sp, sp, #AddSize
void AArch64AsmPrinter::emitAddSP(unsigned AddSize) {
  using namespace AArch64;
  MCInst AddSPMid;
  MCInst AddSPSmall;
  // 4096: the max imm for aarch64, if the size exceeds this value, we need to
  // use the add instruction with shift to do so.
  unsigned LargeNum = AddSize / (4096 * 4096);
  if (LargeNum > 0) {
    // AArch64 ADD/SUB immediate only encodes lsl #0 or lsl #12.
    // LargeNum is in [1, 255], so (LargeNum << 8) fits in MOVZ's 16-bit
    // immediate with shift 16: (LargeNum << 8) << 16 == LargeNum << 24.
    // X9 is dead here (clobbered by emitGetCJTLSData before the check).
    EmitToStreamer(*OutStreamer,
                   MCInstBuilder(MOVZXi).addReg(X9).addImm(LargeNum << 8).addImm(16));
    EmitToStreamer(*OutStreamer,
                   MCInstBuilder(ADDXrx64).addReg(SP).addReg(SP).addReg(X9).addImm(
                       AArch64_AM::getArithExtendImm(AArch64_AM::UXTX, 0)));
  }
  unsigned MidNum = AddSize % (4096 * 4096) / 4096;
  if (MidNum > 0) {
    // 12: 2 ^ 12 = 4096
    AddSPMid =
        MCInstBuilder(ADDXri).addReg(SP).addReg(SP).addImm(MidNum).addImm(
            AArch64_AM::getShifterImm(AArch64_AM::LSL, 12));
  }
  unsigned SmallNum = AddSize % 4096;
  if (SmallNum > 0) {
    AddSPSmall =
        MCInstBuilder(ADDXri).addReg(SP).addReg(SP).addImm(SmallNum).addImm(0);
  }

  if (MidNum > 0) {
    EmitToStreamer(*OutStreamer, AddSPMid);
  }
  if (SmallNum > 0) {
    EmitToStreamer(*OutStreamer, AddSPSmall);
  }
}

// Note: emit specific inst should update inst size info in
// AArch64InstrInfo::getInstSizeInBytes for AArch64 at the same time
//  sub sp, sp, #Size
void AArch64AsmPrinter::emitSubSP(unsigned Size) {
  using namespace AArch64;
  unsigned RevertSize = Size;

  MCInst SubSPMid;
  MCInst SubSPSmall;
  // 4096: the max imm for aarch64, if the size exceeds this value, we need to
  // use the sub instruction with shift to do so.
  unsigned LargeNum = RevertSize / (4096 * 4096);
  if (LargeNum > 0) {
    // AArch64 ADD/SUB immediate only encodes lsl #0 or lsl #12.
    // LargeNum is in [1, 255], so (LargeNum << 8) << 16 == LargeNum << 24.
    // X9 is dead here (clobbered before CJ_MCC_StackGrowStub).
    EmitToStreamer(*OutStreamer,
                   MCInstBuilder(MOVZXi).addReg(X9).addImm(LargeNum << 8).addImm(16));
    EmitToStreamer(*OutStreamer,
                   MCInstBuilder(SUBXrx64).addReg(SP).addReg(SP).addReg(X9).addImm(
                       AArch64_AM::getArithExtendImm(AArch64_AM::UXTX, 0)));
  }
  unsigned MidNum = RevertSize % (4096 * 4096) / 4096;
  if (MidNum > 0) {
    // 12: 2 ^ 12 = 4096
    SubSPMid =
        MCInstBuilder(SUBXri).addReg(SP).addReg(SP).addImm(MidNum).addImm(
            AArch64_AM::getShifterImm(AArch64_AM::LSL, 12));
  }
  unsigned SmallNum = RevertSize % 4096;
  if (SmallNum > 0) {
    SubSPSmall =
        MCInstBuilder(SUBXri).addReg(SP).addReg(SP).addImm(SmallNum).addImm(0);
  }
  if (MidNum > 0) {
    EmitToStreamer(*OutStreamer, SubSPMid);
  }
  if (SmallNum > 0) {
    EmitToStreamer(*OutStreamer, SubSPSmall);
  }
}

// Note: emit specific inst should update inst size info in
// AArch64InstrInfo::getInstSizeInBytes for AArch64 at the same time
//   ldr x9, [x28, #ProtectAddr]
//   subs xzr, sp, x9              # stack.check
//   b.hi Lstack.check.end
//   ...                           # stack.overflow handle
// .Lstack.check.end:
void AArch64AsmPrinter::emitCJStackCheck(const MachineInstr &MI) {
  using namespace AArch64;
  MCContext &Ctx = MF->getContext();
  MCSymbol *EndSym = Ctx.createTempSymbol("stack.check.end");

  // ldr x9, [x28, #ProtectAddr]
  emitGetCJTLSData(getProtectAddrOffsetInCJTLS());
  MCInst Cmp = MCInstBuilder(SUBSXrx).addReg(XZR).addReg(SP).addReg(X9).addImm(
      AArch64_AM::getArithExtendImm(AArch64_AM::UXTX, 0));
  EmitToStreamer(*OutStreamer, Cmp);

  auto BrExpr = MCSymbolRefExpr::create(EndSym, Ctx);
  MCInst BrInst = MCInstBuilder(Bcc).addImm(AArch64CC::HI).addExpr(BrExpr);
  EmitToStreamer(*OutStreamer, BrInst);
  emitStackOverflowCall(MI);
  OutStreamer->emitLabel(EndSym);
}

void AArch64AsmPrinter::emitCangjieRuntimeCall(MCSymbol *Sym, bool IsTailCall) {
  using namespace AArch64;
  if (TM.getCodeModel() == CodeModel::Large &&
      getSubtargetInfo().getTargetTriple().isOSBinFormatMachO()) {
    EmitToStreamer(
        *OutStreamer,
        MCInstBuilder(ADRP).addReg(X16).addExpr(MCSymbolRefExpr::create(
            Sym, AArch64::S_MACHO_GOTPAGE, OutContext)));
    EmitToStreamer(*OutStreamer,
                   MCInstBuilder(LDRXui).addReg(X16).addReg(X16).addExpr(
                       MCSymbolRefExpr::create(Sym, AArch64::S_MACHO_GOTPAGEOFF,
                                               OutContext)));
    EmitToStreamer(*OutStreamer,
                   MCInstBuilder(IsTailCall ? BR : BLR).addReg(X16));
  } else {
    EmitToStreamer(*OutStreamer,
                   MCInstBuilder(IsTailCall ? B : BL).addExpr(
                       MCSymbolRefExpr::create(Sym, OutContext)));
  }
}

// Note: emit specific inst should update inst size info in
// AArch64InstrInfo::getInstSizeInBytes for AArch64 at the same time
// >>>>>>>>>>>>>>>>>>>>>>> disable stackgrow
//  add sp, sp, #AddSize
//  mov x0, #LeftSize
//  bl CJ_MCC_ThrowStackOverflowError
// =======================
//  add sp, sp, #AddSize
//  mov x9, #LeftSize
//  bl CJ_MCC_StackGrowStub
// Ltemp
//  sub sp, sp, #AddSize
// <<<<<<<<<<<<<<<<<<<<<<< enable stackgrow
int AArch64AsmPrinter::emitStackOverflowCall(const MachineInstr &MI) {
  using namespace AArch64;
  unsigned FrameSize = calculateFrameSize(MF, MI);
  unsigned AddSize = MI.peekCJStackSize();
  emitAddSP(AddSize);

  MCContext &Ctx = MF->getContext();
  unsigned LeftSize = FrameSize - AddSize;
  if (!EnableStackGrow) { // stack overflow
    MCInst Mov = MCInstBuilder(MOVZXi).addReg(X0).addImm(LeftSize).addImm(0);
    MCSymbol *Sym = nullptr;
    if (MF->getTarget().getTargetTriple().isOSBinFormatMachO()) {
      Sym = Ctx.getOrCreateSymbol("_CJ_MCC_ThrowStackOverflowError");
    } else {
      Sym = Ctx.getOrCreateSymbol("CJ_MCC_ThrowStackOverflowError");
    }
    EmitToStreamer(*OutStreamer, Mov);
    emitCangjieRuntimeCall(Sym);
    SM.recordCJEmptyStackMap(MI);
    return 3; // 3: instruction nums.
  } else {    // stack grow
    MCInst MovX9 = MCInstBuilder(MOVZXi).addReg(X9).addImm(LeftSize).addImm(0);
    MCSymbol *Sym = nullptr;
    if (MF->getTarget().getTargetTriple().isOSBinFormatMachO()) {
      Sym = Ctx.getOrCreateSymbol("_CJ_MCC_StackGrowStub");
    } else {
      Sym = Ctx.getOrCreateSymbol("CJ_MCC_StackGrowStub");
    }
    EmitToStreamer(*OutStreamer, MovX9);
    emitCangjieRuntimeCall(Sym);
    SM.recordCJStackMap(MI, true);

    // revert sp
    emitSubSP(AddSize);
    return 6; // 6: instruction nums.
  }
}

// ldr x9, [x28, #tlsOffset]
void AArch64AsmPrinter::emitGetCJTLSData(int64_t Offset) {
  MCInst Ldr;
  Ldr.setOpcode(AArch64::LDRXui);
  Ldr.addOperand(MCOperand::createReg(AArch64::X9));
  Ldr.addOperand(MCOperand::createReg(AArch64::X28));
  // 8: each imm represents 8 In MCInst.
  Ldr.addOperand(MCOperand::createImm(Offset / 8));
  Ldr.addOperand(MCOperand::createImm(0));
  EmitToStreamer(*OutStreamer, Ldr);
}


void AArch64AsmPrinter::extendStackAndInsertFFIInfoForJmp(
    const MCOperand &SymOriAddr, const MCOperand &SymOriAddrLo12,
    unsigned CallFrameSize) {
  MCInst Adrp;
  Adrp.setOpcode(AArch64::ADRP);
  Adrp.addOperand(MCOperand::createReg(AArch64::X9));
  Adrp.addOperand(SymOriAddr);
  EmitToStreamer(*OutStreamer, Adrp);
  MCInst Add;

  Add.setOpcode(AArch64::ADDXri);
  Add.addOperand(MCOperand::createReg(AArch64::X9));
  Add.addOperand(MCOperand::createReg(AArch64::X9));
  Add.addOperand(SymOriAddrLo12);
  Add.addOperand(MCOperand::createImm(AArch64_AM::getShiftValue(0)));
  EmitToStreamer(*OutStreamer, Add);

  MCInst Ldr;
  Ldr.setOpcode(AArch64::LDRXui);
  Ldr.addOperand(MCOperand::createReg(AArch64::X9));
  Ldr.addOperand(MCOperand::createReg(AArch64::X9));
  Ldr.addOperand(MCOperand::createImm(0));
  EmitToStreamer(*OutStreamer, Ldr);

  MCInst Mov;
  Mov.setOpcode(AArch64::MOVZXi);
  Mov.addOperand(MCOperand::createReg(AArch64::X10));
  Mov.addOperand(MCOperand::createImm(CallFrameSize & 0xffff));
  Mov.addOperand(MCOperand::createImm(0));
  EmitToStreamer(*OutStreamer, Mov);
  if (unsigned Hi = (CallFrameSize >> 16) & 0xffff) {
    MCInst Movk;
    Movk.setOpcode(AArch64::MOVKXi);
    Movk.addOperand(MCOperand::createReg(AArch64::X10));
    Movk.addOperand(MCOperand::createReg(AArch64::X10));
    Movk.addOperand(MCOperand::createImm(Hi));
    Movk.addOperand(MCOperand::createImm(16));
    EmitToStreamer(*OutStreamer, Movk);
  }

  MCInst Stp;
  Stp.setOpcode(AArch64::STPXpre);
  Stp.addOperand(MCOperand::createReg(AArch64::SP));
  Stp.addOperand(MCOperand::createReg(AArch64::X9));
  Stp.addOperand(MCOperand::createReg(AArch64::X10));
  Stp.addOperand(MCOperand::createReg(AArch64::SP));
  Stp.addOperand(MCOperand::createImm(-2));
  EmitToStreamer(*OutStreamer, Stp);
}

// The stubs copy this many bytes of stack arguments. It is materialized with
// MOVZ and MOVK, so it must fit in 32 bits.
static unsigned getCallFrameSizeForCJFFI(const Function &Callee) {
  const MDNode *Metadata = Callee.getMetadata("CallFrameSizeForCJFFI");
  const auto *Size =
      Metadata && Metadata->getNumOperands() > 0
          ? mdconst::dyn_extract_or_null<ConstantInt>(Metadata->getOperand(0))
          : nullptr;
  if (!Size)
    report_fatal_error("FFI Func must have CallFrameSizeForCJFFI meta!");
  if (Size->getValue().ugt(UINT32_MAX))
    report_fatal_error("CallFrameSizeForCJFFI is too large");
  return Size->getZExtValue();
}

// Note: emit specific inst should update inst size info in
// AArch64InstrInfo::getInstSizeInBytes for AArch64 at the same time
void AArch64AsmPrinter::emitCangjieCallStubInstImpl(const MachineInstr *MI,
                                                    const Function *F,
                                                    const MachineOperand &MOSym,
                                                    unsigned Opcode) {
  auto *AddrGV = F->getParent()->getGlobalVariable(
      MOSym.getGlobal()->getName().str() + ".CJStubGV", true);
  MCOperand SymOriAddr = setGAAndLower(MOSym, AddrGV, AArch64II::MO_PAGE);
  MCOperand SymOriAddrLo12 =
      setGAAndLower(MOSym, AddrGV, AArch64II::MO_PAGEOFF | AArch64II::MO_NC);

  const auto *OriCalled = dyn_cast<Function>(MOSym.getGlobal());
  // push callee-addr and CallFrameSize to stack. This operation extends
  // the sp of the caller by 16 bytes and will be fixed in MCC_XXXStub
  unsigned CallFrameSize = getCallFrameSizeForCJFFI(*OriCalled);
  // MCC_XXXStub expect the end of caller stack is like:
  // |  callee-addr                        |
  // |  param-stack-size (16 bytes align)  |
  extendStackAndInsertFFIInfoForJmp(SymOriAddr, SymOriAddrLo12, CallFrameSize);
  assert((Opcode == AArch64::TCRETURNdi || Opcode == AArch64::BL) &&
         "Opcode should be BL or TCRETURNdi for Cangjie Call Stub");
  emitCangjieRuntimeCall(getSymbol(F), Opcode == AArch64::TCRETURNdi);
  // LowerSTATEPOINT records the map for statepoint stub calls.
  if (!isStatepointOpcode(MI->getOpcode()) && Opcode != AArch64::TCRETURNdi)
    SM.recordCJEmptyStackMap(*MI);
  return;
}

// The allocation fast paths load the TLAB top and end with one ldp.
static_assert(CangjieTLABLayout::EndOffset ==
                      CangjieTLABLayout::TopOffset + 8 &&
                  CangjieTLABLayout::TopOffset % 8 == 0 &&
                  CangjieTLABLayout::TopOffset / 8 < 64,
              "TLAB top and end must be loadable with one ldp");

// Note: emit specific inst should update inst size info in
// AArch64InstrInfo::getInstSizeInBytes for AArch64 at the same time
//   ldr  x2, [x28, #AllocBufferOffset]        // get Alloc Buffer
//   ldp  x3, x4, [x2]         // x3 = allocPtr, x4 = limit
//   adds x5, x3, x1        // x5 = allocPtr + size
//   b.hs .LNewObjSlowPath   // unsigned addition overflow
//   cmp  x5, x4               // allocPtr + size > limit ?
//   b.hi .LNewObjSlowPath
//   str  x0, [x3]             // allocPtr->KlassInfo = Klass
//   str  x5, [x2]             // AllocBuffer.tlab.top = allocPtr + size
//   mov  x0, x3               // ret/arg = allocPtr
//   b    .LNewObjFin
// .LNewObjSlowPath
//   bl   MCC_NewObjectStub
// .LNewObjFin
void AArch64AsmPrinter::emitMccNewObjectForCopyGC(
    const ParamForEmitNewObj &Param) {
  using namespace AArch64;

  MCSymbol *LFast = OutContext.createTempSymbol("NewObjFastPath", true);
  MCSymbol *LSlow = OutContext.createTempSymbol("NewObjSlowPath", true);
  const MCSymbolRefExpr *SlowExpr = MCSymbolRefExpr::create(LSlow, OutContext);

  // 8: each imm represents 8 In MCInst.
  MCInst GetAllocBuffer = MCInstBuilder(LDRXui).addReg(X2).addReg(X28).addImm(
      getAllocBufferOffsetInCJTLS() / 8);
  MCInst GetAllocPtrAndLimit =
      MCInstBuilder(LDPXi).addReg(X3).addReg(X4).addReg(X2)
          .addImm(CangjieTLABLayout::TopOffset / 8);
  MCInst CalNewAllocPtr =
      MCInstBuilder(ADDSXrs).addReg(X5).addReg(X3).addReg(X1).addImm(0);
  MCInst BranchOnCarry =
      MCInstBuilder(Bcc).addImm(AArch64CC::HS).addExpr(SlowExpr);
  MCInst CmpNewAllocPtrWithLimit =
      MCInstBuilder(SUBSXrs).addReg(XZR).addReg(X5).addReg(X4).addImm(0);
  MCInst BranchAboveLimit =
      MCInstBuilder(Bcc).addImm(AArch64CC::HI).addExpr(SlowExpr);
  MCInst SetKlass = MCInstBuilder(STRXui).addReg(X0).addReg(X3)
      .addImm(CangjieRuntimeLayout::ObjectStateWordOffset / 8);
  MCInst StoreNewAllocPtr =
      MCInstBuilder(STRXui).addReg(X5).addReg(X2)
          .addImm(CangjieTLABLayout::TopOffset / 8);
  MCInst CopyAllocPtrToX0 =
      MCInstBuilder(ORRXrs).addReg(X0).addReg(XZR).addReg(X3).addImm(0);
  MCInst BranchToFin = MCInstBuilder(B).addExpr(Param.FinExpr);
  OutStreamer->emitLabel(LFast);
  EmitToStreamer(*OutStreamer, GetAllocBuffer);
  EmitToStreamer(*OutStreamer, GetAllocPtrAndLimit);
  EmitToStreamer(*OutStreamer, CalNewAllocPtr);
  EmitToStreamer(*OutStreamer, BranchOnCarry);
  EmitToStreamer(*OutStreamer, CmpNewAllocPtrWithLimit);
  EmitToStreamer(*OutStreamer, BranchAboveLimit);
  EmitToStreamer(*OutStreamer, SetKlass);
  EmitToStreamer(*OutStreamer, StoreNewAllocPtr);
  EmitToStreamer(*OutStreamer, CopyAllocPtrToX0);
  EmitToStreamer(*OutStreamer, BranchToFin);
  OutStreamer->emitLabel(LSlow);
  EmitToStreamer(*OutStreamer, Param.CallNewObjSlowPath);
  OutStreamer->emitLabel(Param.LFin);
}

void AArch64AsmPrinter::emitMccNewObjectFastPath(const MachineInstr *MI,
                                                 const MachineOperand &MOSym,
                                                 unsigned Opcode) {
  if (Opcode == AArch64::TCRETURNdi) {
    MCOperand Dest;
    MCInstLowering.lowerOperand(MOSym, Dest);
    MCInst TmpInst;
    TmpInst.setOpcode(AArch64::B);
    TmpInst.addOperand(Dest);
    EmitToStreamer(*OutStreamer, TmpInst);
    return;
  }

  MCSymbol *LFinish = OutContext.createTempSymbol("NewObjFin", true);
  const MCSymbolRefExpr *FinExpr = MCSymbolRefExpr::create(LFinish, OutContext);
  MCOperand CallSlowPath;
  MCInstLowering.lowerOperand(MOSym, CallSlowPath);
  MCInst CallNewObjSlowPath = MCInstBuilder(Opcode).addOperand(CallSlowPath);
  ParamForEmitNewObj Param(LFinish, FinExpr, CallNewObjSlowPath);
  emitMccNewObjectForCopyGC(Param);
  // LowerSTATEPOINT records the map for statepoint allocations.
  if (!isStatepointOpcode(MI->getOpcode()))
    SM.recordCJEmptyStackMap(*MI);
}

void AArch64AsmPrinter::emitCJThrowException(const MachineInstr *MI,
                                             const MachineOperand &MOSym,
                                             unsigned Opcode) {
  emitCangjieRuntimeCall(getSymbol(MOSym.getGlobal()));
  if (!isStatepointOpcode(MI->getOpcode()))
    SM.recordCJEmptyStackMap(*MI);
}

// The array allocation fast path stores stateword and length with one stp.
static_assert(CangjieRuntimeLayout::ArrayLengthOffset ==
                      CangjieRuntimeLayout::ObjectStateWordOffset + 8 &&
                  CangjieRuntimeLayout::ObjectStateWordOffset % 8 == 0 &&
                  CangjieRuntimeLayout::ObjectStateWordOffset / 8 < 64,
              "Array stateword and length must be storable with one stp");

// Note: emit specific inst should update inst size info in
// AArch64InstrInfo::getInstSizeInBytes for AArch64 at the same time
//   ldr  x4, [x28, #AllocBufferOffset]  // get Alloc Buffer
//   ldp  x5, x6, [x4]         // x5 = allocPtr, x6 = limit
//   adds x7, x5, x2           // x7 = allocPtr + size
//   b.hs .LNewArraySlowPath   // unsigned addition overflow
//   cmp  x7, x6               // allocPtr + size > limit ?
//   b.hi .LNewArraySlowPath
//   stp  x0, x1, [x5]         // allocPtr->KlassInfo = Klass; Length = ArrayLength
//   str  x7, [x4]             // AllocBuffer.tlab.top = allocPtr + size
//   mov  x0, x5               // ret/arg = allocPtr
//   b    .LNewArrayFin
// .LNewArraySlowPath
//   bl   MCC_NewArray
// .LNewArrayFin
void AArch64AsmPrinter::emitCJNewArrayFastPath(const MachineInstr &MI,
                                               const MachineOperand &MOSym) {
  if (!isStatepointOpcode(MI.getOpcode())) {
    report_fatal_error("New Obj Must be in Statepoint");
  }
  using namespace AArch64;

  MCSymbol *LFast = OutContext.createTempSymbol("NewArrayFastPath", true);
  MCSymbol *LSlow = OutContext.createTempSymbol("NewArraySlowPath", true);
  const MCSymbolRefExpr *SlowExpr = MCSymbolRefExpr::create(LSlow, OutContext);

  // 8: each imm represents 8 In MCInst.
  MCInst GetAllocBuffer = MCInstBuilder(LDRXui).addReg(X4).addReg(X28).addImm(
      getAllocBufferOffsetInCJTLS() / 8);
  MCInst GetAllocPtrAndLimit =
      MCInstBuilder(LDPXi).addReg(X5).addReg(X6).addReg(X4)
          .addImm(CangjieTLABLayout::TopOffset / 8);
  MCInst CalNewAllocPtr =
      MCInstBuilder(ADDSXrs).addReg(X7).addReg(X5).addReg(X2).addImm(0);
  MCInst BranchOnCarry =
      MCInstBuilder(Bcc).addImm(AArch64CC::HS).addExpr(SlowExpr);
  MCInst CmpNewAllocPtrWithLimit =
      MCInstBuilder(SUBSXrs).addReg(XZR).addReg(X7).addReg(X6).addImm(0);
  MCInst BranchAboveLimit =
      MCInstBuilder(Bcc).addImm(AArch64CC::HI).addExpr(SlowExpr);
  MCInst SetKlassAndLength =
      MCInstBuilder(STPXi)
          .addReg(X0)
          .addReg(X1)
          .addReg(X5)
          .addImm(CangjieRuntimeLayout::ObjectStateWordOffset / 8);
  MCInst StoreNewAllocPtr =
      MCInstBuilder(STRXui).addReg(X7).addReg(X4)
          .addImm(CangjieTLABLayout::TopOffset / 8);
  MCInst CopyAllocPtrToX0 =
      MCInstBuilder(ORRXrs).addReg(X0).addReg(XZR).addReg(X5).addImm(0);
  MCSymbol *LFinish = OutContext.createTempSymbol("NewArrayFin", true);
  const MCSymbolRefExpr *FinExpr = MCSymbolRefExpr::create(LFinish, OutContext);
  MCInst BranchToFin = MCInstBuilder(B).addExpr(FinExpr);
  MCOperand CallSlowPathMCOp;
  MCInstLowering.lowerOperand(MOSym, CallSlowPathMCOp);
  unsigned SlowCallOpcode = MOSym.isReg() ? BLR : BL;
  MCInst CallNewArraySlowPath =
      MCInstBuilder(SlowCallOpcode).addOperand(CallSlowPathMCOp);
  OutStreamer->emitLabel(LFast);
  EmitToStreamer(*OutStreamer, GetAllocBuffer);
  EmitToStreamer(*OutStreamer, GetAllocPtrAndLimit);
  EmitToStreamer(*OutStreamer, CalNewAllocPtr);
  EmitToStreamer(*OutStreamer, BranchOnCarry);
  EmitToStreamer(*OutStreamer, CmpNewAllocPtrWithLimit);
  EmitToStreamer(*OutStreamer, BranchAboveLimit);
  EmitToStreamer(*OutStreamer, SetKlassAndLength);
  EmitToStreamer(*OutStreamer, StoreNewAllocPtr);
  EmitToStreamer(*OutStreamer, CopyAllocPtrToX0);
  EmitToStreamer(*OutStreamer, BranchToFin);
  OutStreamer->emitLabel(LSlow);
  EmitToStreamer(*OutStreamer, CallNewArraySlowPath);
  OutStreamer->emitLabel(LFinish);
  SM.recordCJStackMap(MI);
}

void AArch64AsmPrinter::emitGetCJThreadId() {
  int64_t cjthreadIdOffset = CangjieRuntimeLayout::ThreadIdAArch64Offset;
  // 8: each imm represents 8 In MCInst.
  int64_t OffsetDivisor = 8;
  auto &Ctx = OutStreamer->getContext();
  MCSymbol *MILabel = Ctx.createTempSymbol("cjthread_id_end", true);
  const MCSymbolRefExpr *MILabelExpr = MCSymbolRefExpr::create(MILabel, OutContext);
  // ldr x9, [x28, #16]
  emitGetCJTLSData(getCJThreadOffsetInCJTLS());
  // cbz x9, .L_cjthread_id_end
  MCInst CbzInst;
  CbzInst.setOpcode(AArch64::CBZX);
  CbzInst.addOperand(MCOperand::createReg(AArch64::X9));
  CbzInst.addOperand(MCOperand::createExpr(MILabelExpr));
  OutStreamer->emitInstruction(CbzInst, getSubtargetInfo());
  // ldr x9, [x9, #456]
  MCInst LoadCJThreadInst;
  LoadCJThreadInst.setOpcode(AArch64::LDRXui);
  LoadCJThreadInst.addOperand(MCOperand::createReg(AArch64::X9));
  LoadCJThreadInst.addOperand(MCOperand::createReg(AArch64::X9));
  LoadCJThreadInst.addOperand(MCOperand::createImm(cjthreadIdOffset / OffsetDivisor));
  LoadCJThreadInst.addOperand(MCOperand::createImm(0));
  EmitToStreamer(*OutStreamer, LoadCJThreadInst);
  // .L_cjthread_id_end
  OutStreamer->emitLabel(MILabel);
  return;
}

void AArch64AsmPrinter::emitMetadataAddress(const MachineInstr &MI) {
  const Triple &TT = getSubtargetInfo().getTargetTriple();
  MCSymbol *MetadataStart = OutContext.getOrCreateSymbol("__CJMetadataStart");
  MCContext &Ctx = MF->getContext();
  if (TT.isOSLinux()) {
    // adrp    x0, __CJMetadataStart
    // add     x0, x0, :lo12:__CJMetadataStart
    // bl      CJ_MRT_PreInitializePackage
    MachineOperand MOsym(
        MachineOperand::CreateMCSymbol(MetadataStart, AArch64II::MO_PAGE));
    MCOperand SymOriAddr;
    MCInstLowering.lowerOperand(MOsym, SymOriAddr);
    MachineOperand MOsymLo12(MachineOperand::CreateMCSymbol(
        MetadataStart, AArch64II::MO_PAGEOFF | AArch64II::MO_NC));
    MCOperand SymOriAddrLo12;
    MCInstLowering.lowerOperand(MOsymLo12, SymOriAddrLo12);
    MCInst Adrp =
        MCInstBuilder(AArch64::ADRP).addReg(AArch64::X0).addOperand(SymOriAddr);
    EmitToStreamer(*OutStreamer, Adrp);
    MCInst Add = MCInstBuilder(AArch64::ADDXri)
                     .addReg(AArch64::X0)
                     .addReg(AArch64::X0)
                     .addOperand(SymOriAddrLo12)
                     .addImm(0);
    EmitToStreamer(*OutStreamer, Add);
    MCSymbol *FuncSym =
        OutContext.getOrCreateSymbol("CJ_MRT_PreInitializePackage");
    MCInst BLToCall = MCInstBuilder(AArch64::BL)
                          .addExpr(MCSymbolRefExpr::create(FuncSym, Ctx));
    EmitToStreamer(*OutStreamer, BLToCall);
  } else if (TT.isOSBinFormatMachO()) {
    // adrp    x0, __CJMetadataStart@GOTPAGE
    // ldr     x0, [x0, __CJMetadataStart@GOTPAGEOFF]
    // ldr     x0, [x0]
    // bl      CJ_MRT_PreInitializePackage
    MachineOperand MOsym(MachineOperand::CreateMCSymbol(
        MetadataStart, AArch64II::MO_PAGE | AArch64II::MO_GOT));
    MCOperand SymOriAddr;
    MCInstLowering.lowerOperand(MOsym, SymOriAddr);
    MachineOperand MOsymLo12(MachineOperand::CreateMCSymbol(
        MetadataStart,
        AArch64II::MO_PAGEOFF | AArch64II::MO_NC | AArch64II::MO_GOT));
    MCOperand SymOriAddrLo12;
    MCInstLowering.lowerOperand(MOsymLo12, SymOriAddrLo12);

    MCInst Adrp =
        MCInstBuilder(AArch64::ADRP).addReg(AArch64::X0).addOperand(SymOriAddr);
    EmitToStreamer(*OutStreamer, Adrp);
    MCInst Ldr = MCInstBuilder(AArch64::LDRXui)
                     .addReg(AArch64::X0)
                     .addReg(AArch64::X0)
                     .addOperand(SymOriAddrLo12)
                     .addImm(0);
    EmitToStreamer(*OutStreamer, Ldr);
    MCInst Ldr2 = MCInstBuilder(AArch64::LDRXui)
                      .addReg(AArch64::X0)
                      .addReg(AArch64::X0)
                      .addImm(0);
    EmitToStreamer(*OutStreamer, Ldr2);
    MCSymbol *FuncSym =
        OutContext.getOrCreateSymbol("_CJ_MRT_PreInitializePackage");
    emitCangjieRuntimeCall(FuncSym);
  } else if (TT.isOSWindows()) {
    // On Windows, __CJMetadataStart is a pointer global holding the .header VA
    // filled by Section.cpp (matching X86MCInstLower.cpp:3857-3877).
    // adrp    x0, __CJMetadataStart
    // add     x0, x0, :lo12:__CJMetadataStart
    // ldr     x0, [x0]
    // bl      CJ_MRT_PreInitializePackage
    MachineOperand MOsym(
        MachineOperand::CreateMCSymbol(MetadataStart, AArch64II::MO_PAGE));
    MCOperand SymOriAddr;
    MCInstLowering.lowerOperand(MOsym, SymOriAddr);
    MachineOperand MOsymLo12(MachineOperand::CreateMCSymbol(
        MetadataStart, AArch64II::MO_PAGEOFF | AArch64II::MO_NC));
    MCOperand SymOriAddrLo12;
    MCInstLowering.lowerOperand(MOsymLo12, SymOriAddrLo12);
    EmitToStreamer(*OutStreamer, MCInstBuilder(AArch64::ADRP)
                                     .addReg(AArch64::X0)
                                     .addOperand(SymOriAddr));
    EmitToStreamer(*OutStreamer, MCInstBuilder(AArch64::ADDXri)
                                     .addReg(AArch64::X0)
                                     .addReg(AArch64::X0)
                                     .addOperand(SymOriAddrLo12)
                                     .addImm(0));
    EmitToStreamer(*OutStreamer, MCInstBuilder(AArch64::LDRXui)
                                     .addReg(AArch64::X0)
                                     .addReg(AArch64::X0)
                                     .addImm(0));
    MCSymbol *FuncSym =
        OutContext.getOrCreateSymbol("CJ_MRT_PreInitializePackage");
    EmitToStreamer(*OutStreamer,
                   MCInstBuilder(AArch64::BL)
                       .addExpr(MCSymbolRefExpr::create(FuncSym, Ctx)));
  } else {
    return;
  }
  if (!isStatepointOpcode(MI.getOpcode()))
    SM.recordCJEmptyStackMap(MI);
}

void AArch64AsmPrinter::emitCJReturnPoll() {
  using namespace AArch64;
  auto *PC = OutContext.createTempSymbol("cj_return_pc");
  OutStreamer->emitLabel(PC);
  SM.recordCJReturnMap(*PC);
  EmitToStreamer(*OutStreamer,
                 MCInstBuilder(LDRXui).addReg(X16).addReg(X28).addImm(
                     getSafepointCheckAddrOffsetInCJTLS() / 8));
  // SP exceeds the poll word when the poll is armed or the frame crosses
  // the stack watermark. Testing the low bit alone misses the watermark.
  EmitToStreamer(
      *OutStreamer,
      MCInstBuilder(SUBSXrx64).addReg(XZR).addReg(SP).addReg(X16).addImm(
          AArch64_AM::getArithExtendImm(AArch64_AM::UXTX, 0)));

  auto *Resume = OutContext.createTempSymbol("cj_return_ok");
  EmitToStreamer(*OutStreamer,
                 MCInstBuilder(Bcc)
                     .addImm(AArch64CC::LS)
                     .addExpr(MCSymbolRefExpr::create(Resume, OutContext)));
  emitCJReturnPollSlowPath(PC);
  OutStreamer->emitLabel(Resume);
}

void AArch64AsmPrinter::emitCJPageAddress(unsigned Reg, MCSymbol *Symbol) {
  using namespace AArch64;
  if (!Symbol)
    Symbol = CurrentFnSym;
  if (!Symbol)
    return;
  MCOperand Page, Offset;
  MCInstLowering.lowerOperand(
      MachineOperand::CreateMCSymbol(Symbol, AArch64II::MO_PAGE), Page);
  MCInstLowering.lowerOperand(
      MachineOperand::CreateMCSymbol(Symbol,
                                     AArch64II::MO_PAGEOFF | AArch64II::MO_NC),
      Offset);
  EmitToStreamer(*OutStreamer, MCInstBuilder(ADRP).addReg(Reg).addOperand(Page));
  EmitToStreamer(*OutStreamer, MCInstBuilder(ADDXri)
      .addReg(Reg).addReg(Reg).addOperand(Offset).addImm(0));
}

void AArch64AsmPrinter::emitCJReturnPollSlowPath(MCSymbol *PC) {
  using namespace AArch64;
  // The handler expects x16 = return-site PC and x17 = startPC. A BL (or a
  // linker PLT veneer) would clobber LR, x16 and x17, so load the handler
  // address from the GOT into caller-saved x9 and tail-branch to it; LR still
  // holds the caller's return address, so the handler returns straight to it.
  // Build the GOT operands directly: a free-standing MachineOperand has no
  // parent instruction, which the generic GOT lowering dereferences.
  auto *Handler = GetExternalSymbolSymbol("CJ_MCC_HandleReturnSafepoint");
  const MCExpr *PageE, *OffE;
  const bool IsMachO =
      getSubtargetInfo().getTargetTriple().isOSBinFormatMachO();
  if (IsMachO) {
    PageE = MCSymbolRefExpr::create(Handler, AArch64::S_MACHO_GOTPAGE, OutContext);
    OffE = MCSymbolRefExpr::create(Handler, AArch64::S_MACHO_GOTPAGEOFF,
                                   OutContext);
  } else {
    PageE = MCSpecifierExpr::create(MCSymbolRefExpr::create(Handler, OutContext),
                                    AArch64::S_GOT | AArch64::S_PAGE,
                                    OutContext);
    OffE = MCSpecifierExpr::create(
        MCSymbolRefExpr::create(Handler, OutContext),
        AArch64::S_GOT | AArch64::S_PAGEOFF | AArch64::S_NC, OutContext);
  }
  EmitToStreamer(*OutStreamer, MCInstBuilder(ADRP).addReg(X9).addExpr(PageE));
  EmitToStreamer(*OutStreamer, MCInstBuilder(LDRXui)
      .addReg(X9).addReg(X9).addExpr(OffE));
  MCSymbol *FunctionBegin = getFunctionBegin();
  if (!FunctionBegin)
    FunctionBegin = CurrentFnSym;
  emitCJPageAddress(X17, FunctionBegin);
  // Use one ADR for the nearby return site to match getInstSizeInBytes.
  EmitToStreamer(*OutStreamer, MCInstBuilder(ADR).addReg(X16).addExpr(
                                   MCSymbolRefExpr::create(PC, OutContext)));
  // The Mach-O return-poll ABI passes the descriptor in x10.
  if (IsMachO && AArch64InstrInfo::getCJReturnPollDescriptorPackage(*MF))
    emitCJPageAddress(X10, getCJMachOMethodDescriptor(*CurrentFnSym));
  EmitToStreamer(*OutStreamer, MCInstBuilder(BR).addReg(X9));
}

void AArch64AsmPrinter::emitCJReturnPollStubs() {
  for (const auto &Poll : CJReturnPolls) {
    OutStreamer->emitLabel(Poll.second);
    emitCJReturnPollSlowPath(Poll.first);
  }
  CJReturnPolls.clear();
}

void AArch64AsmPrinter::emitCJSafepointInlineCheck(const MachineInstr &MI) {
  emitGetCJTLSData(getSafepointCheckAddrOffsetInCJTLS());

  auto &Ctx = OutStreamer->getContext();
  MCSymbol *EndLabel = Ctx.createTempSymbol();
  // EndLabel is 16 bytes ahead (always within TBZ's +-32 KiB range), and TBZ
  // replaces TST + B.EQ with one instruction without modifying NZCV.
  MCInst Branch = MCInstBuilder(AArch64::TBZW)
                      .addReg(AArch64::W9)
                      .addImm(0)
                      .addExpr(MCSymbolRefExpr::create(EndLabel, Ctx));
  EmitToStreamer(*OutStreamer, Branch);
  emitSafepoint(MI);
  OutStreamer->emitLabel(EndLabel);
}

//  adrp  x9, CJ_MCC_HandleSafepoint.CJStubGV
//  ldr x9, [x9, :lo12:CJ_MCC_HandleSafepoint.CJStubGV]
//  blr x9
// jmp  Label1
int AArch64AsmPrinter::emitCJSafepointInlineCall(unsigned Index) {
  auto &Ctx = OutStreamer->getContext();
  auto SS = SafepointStackMap[Index];
  MCSymbol *CurLabel = std::get<1>(SS);
  MCSymbol *BackLabel = std::get<2>(SS);
  OutStreamer->emitLabel(CurLabel);
  emitSafepoint(*std::get<0>(SS));

  auto Expr = MCSymbolRefExpr::create(BackLabel, Ctx);
  MCInst BNoCond = MCInstBuilder(AArch64::B).addExpr(Expr);
  EmitToStreamer(*OutStreamer, BNoCond);
  // 4: instruction nums.
  return 4;
}

//  adrp  x9, CJ_MCC_HandleSafepoint.CJStubGV
//  ldr x9, [x9, :lo12:CJ_MCC_HandleSafepoint.CJStubGV]
//  blr x9
void AArch64AsmPrinter::emitSafepoint(const MachineInstr &MI) {
  using namespace AArch64;

  auto *AddrGV = MF->getFunction().getParent()->getGlobalVariable(
      "CJ_MCC_HandleSafepoint.CJStubGV", true);
  MachineOperand MOSym = MachineOperand::CreateGA(AddrGV, 0);
  MCOperand SymOriAddr = setGAAndLower(MOSym, AddrGV, AArch64II::MO_PAGE);
  MCOperand SymOriAddrLo12 =
      setGAAndLower(MOSym, AddrGV, AArch64II::MO_PAGEOFF | AArch64II::MO_NC);

  MCInst Adrp = MCInstBuilder(ADRP).addReg(X9).addOperand(SymOriAddr);
  EmitToStreamer(*OutStreamer, Adrp);

  MCInst Ldr = MCInstBuilder(LDRXui)
                   .addReg(X9)
                   .addReg(X9)
                   .addOperand(SymOriAddrLo12)
                   .addImm(0);
  EmitToStreamer(*OutStreamer, Ldr);

  MCInst CallReg = MCInstBuilder(BLR).addReg(X9);
  EmitToStreamer(*OutStreamer, CallReg);
  SM.recordCJStackMap(MI, true);
}

void AArch64AsmPrinter::emitCJSafepointOutlineStub() {
  MCInst LDR0 = MCInstBuilder(AArch64::LDRXui)
                    .addReg(AArch64::X9)
                    .addReg(AArch64::X28)
                    .addImm(getSafepointCheckAddrOffsetInCJTLS() / 8);
  MCSymbol *Label = OutContext.createTempSymbol();
  auto &STI = getSubtargetInfo();
  auto &TT = STI.getTargetTriple();
  if (!TT.isOSBinFormatELF() && !TT.isOSBinFormatMachO())
    report_fatal_error("Unsupport target");
  StringRef Name = TT.isOSBinFormatELF() ? "CJ_MCC_HandleSafepoint.CJStubGV"
                                         : "_CJ_MCC_HandleSafepoint.CJStubGV";
  MCSymbol *StubGV = OutContext.getOrCreateSymbol(Name);
  MCOperand SymOriAddr;
  MCInstLowering.lowerOperand(MachineOperand(MachineOperand::CreateMCSymbol(
                                  StubGV, AArch64II::MO_PAGE)),
                              SymOriAddr);
  MCOperand SymOriAddrLo12;
  MCInstLowering.lowerOperand(
      MachineOperand(MachineOperand::CreateMCSymbol(
          StubGV, AArch64II::MO_PAGEOFF | AArch64II::MO_NC)),
      SymOriAddrLo12);
  MCInst ADRP =
      MCInstBuilder(AArch64::ADRP).addReg(AArch64::X9).addOperand(SymOriAddr);
  MCInst TBNZ = MCInstBuilder(AArch64::TBNZW)
                    .addReg(AArch64::W9)
                    .addImm(0)
                    .addExpr(MCSymbolRefExpr::create(Label, OutContext));
  MCInst LDR1 = MCInstBuilder(AArch64::LDRXui)
                    .addReg(AArch64::X9)
                    .addReg(AArch64::X9)
                    .addOperand(SymOriAddrLo12)
                    .addImm(0);
  MCInst BR = MCInstBuilder(AArch64::BR).addReg(AArch64::X9);
  MCInst RET = MCInstBuilder(AArch64::RET).addReg(AArch64::LR);
  //   ldr x9, [x9, SafepollingAddrOffsetInCJTLS]
  //   tbnz    w9, #0, .Ltmp0
  //   ret
  // .Ltmp0:
  //   adrp    x9, CJ_MCC_HandleSafepoint.CJStubGV
  //   ldr x0, [x9, :lo12:CJ_MCC_HandleSafepoint.StubGV]
  //   br  x0
  OutStreamer->emitInstruction(LDR0, STI);
  OutStreamer->emitInstruction(TBNZ, STI);
  OutStreamer->emitInstruction(RET, STI);
  OutStreamer->emitLabel(Label);
  OutStreamer->emitInstruction(ADRP, STI);
  OutStreamer->emitInstruction(LDR1, STI);
  OutStreamer->emitInstruction(BR, STI);
}
