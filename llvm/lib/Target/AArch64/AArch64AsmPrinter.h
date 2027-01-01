//===-- AArch64AsmPrinter.h - AArch64 assembly printer ----------*- C++ -*-===//
//
// Part of the LLVM Project, under the Apache License v2.0 with LLVM Exceptions.
// See https://llvm.org/LICENSE.txt for license information.
// SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
//
//===----------------------------------------------------------------------===//

#ifndef LLVM_LIB_TARGET_AARCH64_AARCH64ASMPRINTER_H
#define LLVM_LIB_TARGET_AARCH64_AARCH64ASMPRINTER_H

#include "AArch64.h"
#include "llvm/CodeGen/CJMetadata.h"
#include "AArch64MCInstLower.h"
#include "AArch64MachineFunctionInfo.h"
#include "AArch64RegisterInfo.h"
#include "AArch64Subtarget.h"
#include "AArch64TargetObjectFile.h"
#include "MCTargetDesc/AArch64AddressingModes.h"
#include "MCTargetDesc/AArch64InstPrinter.h"
#include "MCTargetDesc/AArch64MCAsmInfo.h"
#include "MCTargetDesc/AArch64MCTargetDesc.h"
#include "MCTargetDesc/AArch64TargetStreamer.h"
#include "TargetInfo/AArch64TargetInfo.h"
#include "Utils/AArch64BaseInfo.h"
#include "llvm/ADT/DenseMap.h"
#include "llvm/ADT/ScopeExit.h"
#include "llvm/ADT/SmallString.h"
#include "llvm/ADT/SmallVector.h"
#include "llvm/ADT/Statistic.h"
#include "llvm/ADT/StringRef.h"
#include "llvm/ADT/Twine.h"
#include "llvm/BinaryFormat/COFF.h"
#include "llvm/BinaryFormat/ELF.h"
#include "llvm/BinaryFormat/MachO.h"
#include "llvm/CodeGen/AsmPrinter.h"
#include "llvm/CodeGen/FaultMaps.h"
#include "llvm/CodeGen/MachineBasicBlock.h"
#include "llvm/CodeGen/MachineFunction.h"
#include "llvm/CodeGen/MachineInstr.h"
#include "llvm/CodeGen/MachineJumpTableInfo.h"
#include "llvm/CodeGen/MachineModuleInfoImpls.h"
#include "llvm/CodeGen/MachineOperand.h"
#include "llvm/CodeGen/StackMaps.h"
#include "llvm/CodeGen/TargetRegisterInfo.h"
#include "llvm/IR/DataLayout.h"
#include "llvm/IR/DebugInfoMetadata.h"
#include "llvm/IR/Mangler.h"
#include "llvm/IR/Statepoint.h"
#include "llvm/IR/Module.h"
#include "llvm/MC/MCAsmInfo.h"
#include "llvm/MC/MCContext.h"
#include "llvm/MC/MCExpr.h"
#include "llvm/MC/MCInst.h"
#include "llvm/MC/MCInstBuilder.h"
#include "llvm/MC/MCSectionELF.h"
#include "llvm/MC/MCSectionMachO.h"
#include "llvm/MC/MCStreamer.h"
#include "llvm/MC/MCSymbol.h"
#include "llvm/MC/MCValue.h"
#include "llvm/MC/TargetRegistry.h"
#include "llvm/Support/Casting.h"
#include "llvm/Support/CommandLine.h"
#include "llvm/Support/Compiler.h"
#include "llvm/Support/ErrorHandling.h"
#include "llvm/Support/raw_ostream.h"
#include "llvm/Target/TargetMachine.h"
#include "llvm/TargetParser/Triple.h"
#include "llvm/Transforms/Instrumentation/HWAddressSanitizer.h"
#include <cassert>
#include <cstdint>
#include <map>
#include <memory>
#include <tuple>
#include <vector>

namespace llvm {

class AArch64AsmPrinter : public AsmPrinter {
  AArch64MCInstLower MCInstLowering;
  FaultMaps FM;
  StackMaps SM;
  CJMetadataInfo CMI;
  const AArch64Subtarget *STI;
  bool ShouldEmitWeakSwiftAsyncExtendedFramePointerFlags = false;
  bool PtrauthInitFini = false;
  bool PtrauthInitFiniAddressDisc = false;
#ifndef NDEBUG
  unsigned InstsEmitted;
#endif
  bool EnableImportCallOptimization = false;
  MapVector<MCSection *, std::vector<std::pair<MCSymbol *, MCSymbol *>>>
      SectionToImportedFunctionCalls;
  unsigned PAuthIFuncNextUniqueID = 1;
  std::vector<std::pair<MCSymbol *, MCSymbol *>> CJReturnPolls;
  std::vector<std::tuple<const MachineInstr *, MCSymbol *, MCSymbol *>>
      SafepointStackMap;

  struct ParamForEmitNewObj {
    ParamForEmitNewObj(MCSymbol *LFinish, const MCSymbolRefExpr *FinishExpr,
                       const MCInst &CallSlow)
        : LFin(LFinish), FinExpr(FinishExpr), CallNewObjSlowPath(CallSlow) {}
    MCSymbol *LFin;
    const MCSymbolRefExpr *FinExpr;
    const MCInst &CallNewObjSlowPath;
  };
public:
  static char ID;

  AArch64AsmPrinter(TargetMachine &TM, std::unique_ptr<MCStreamer> Streamer)
      : AsmPrinter(TM, std::move(Streamer), ID),
        MCInstLowering(OutContext, *this), FM(*this), SM(*this), CMI(*this, SM) {
    SM.setAArch64();
  }

  StringRef getPassName() const override { return "AArch64 Assembly Printer"; }

  /// Wrapper for MCInstLowering.lowerOperand() for the
  /// tblgen'erated pseudo lowering.
  bool lowerOperand(const MachineOperand &MO, MCOperand &MCOp) const {
    return MCInstLowering.lowerOperand(MO, MCOp);
  }

  const MCExpr *lowerConstantPtrAuth(const ConstantPtrAuth &CPA) override;

  const MCExpr *lowerBlockAddressConstant(const BlockAddress &BA) override;

  void emitStartOfAsmFile(Module &M) override;
  void emitJumpTableImpl(const MachineJumpTableInfo &MJTI,
                         ArrayRef<unsigned> JumpTableIndices) override;
  std::tuple<const MCSymbol *, uint64_t, const MCSymbol *,
             codeview::JumpTableEntrySize>
  getCodeViewJumpTableInfo(int JTI, const MachineInstr *BranchInstr,
                           const MCSymbol *BranchLabel) const override;

  void emitFunctionEntryLabel() override;

  void emitXXStructor(const DataLayout &DL, const Constant *CV) override;

  void LowerJumpTableDest(MCStreamer &OutStreamer, const MachineInstr &MI);

  void LowerHardenedBRJumpTable(const MachineInstr &MI);

  void LowerMOPS(MCStreamer &OutStreamer, const MachineInstr &MI);

  void LowerSTACKMAP(MCStreamer &OutStreamer, StackMaps &SM,
                     const MachineInstr &MI);
  void LowerPATCHPOINT(MCStreamer &OutStreamer, StackMaps &SM,
                       const MachineInstr &MI);
  void LowerSTATEPOINT(MCStreamer &OutStreamer, StackMaps &SM,
                       const MachineInstr &MI);
  void LowerFAULTING_OP(const MachineInstr &MI);

  void LowerPATCHABLE_FUNCTION_ENTER(const MachineInstr &MI);
  void LowerPATCHABLE_FUNCTION_EXIT(const MachineInstr &MI);
  void LowerPATCHABLE_TAIL_CALL(const MachineInstr &MI);
  void LowerPATCHABLE_EVENT_CALL(const MachineInstr &MI, bool Typed);

  typedef std::tuple<unsigned, bool, uint32_t, bool, uint64_t>
      HwasanMemaccessTuple;
  std::map<HwasanMemaccessTuple, MCSymbol *> HwasanMemaccessSymbols;
  void LowerKCFI_CHECK(const MachineInstr &MI);
  void LowerHWASAN_CHECK_MEMACCESS(const MachineInstr &MI);
  void emitHwasanMemaccessSymbols(Module &M);

  void emitSled(const MachineInstr &MI, SledKind Kind);

  // Returns whether Reg may be used to store sensitive temporary values when
  // expanding PtrAuth pseudos. Some OSes may take extra care to protect a
  // small subset of GPRs on context switches - use these registers then.
  //
  // If there are no preferred registers, returns true for any Reg.
  bool isPtrauthRegSafe(Register Reg) const {
    if (STI->isX16X17Safer())
      return Reg == AArch64::X16 || Reg == AArch64::X17;

    return true;
  }

  // Emit the sequence for BRA/BLRA (authenticate + branch/call).
  void emitPtrauthBranch(const MachineInstr *MI);

  void emitPtrauthCheckAuthenticatedValue(Register TestedReg,
                                          Register ScratchReg,
                                          AArch64PACKey::ID Key,
                                          AArch64PAuth::AuthCheckMethod Method,
                                          const MCSymbol *OnFailure = nullptr);

  // Check authenticated LR before tail calling.
  void emitPtrauthTailCallHardening(const MachineInstr *TC);

  struct PtrAuthSchema {
    static PtrAuthSchema CreateImmReg(AArch64PACKey::ID Key, uint64_t IntDisc,
                                      const MachineOperand &AddrDiscOp);
    static PtrAuthSchema CreateRegReg(AArch64PACKey::ID Key, Register AddrDisc,
                                      Register PCDisc);

    AArch64PACKey::ID Key;
    uint64_t IntDisc;
    Register AddrDisc;
    bool AddrDiscIsKilled;
    Register PCDisc;
  };

  // Helper for emitting AUTRELLOADPAC: increment Pointer by Addend and then by
  // a 32-bit signed value loaded from memory. The instructions emitted are
  //
  //     ldrsw Scratch, [Pointer, #Addend]!
  //     add Pointer, Pointer, Scratch
  //
  // for small Addend value, with longer sequences required for wider Addend.
  void emitPtrauthApplyIndirectAddend(Register Pointer, Register Scratch,
                                      int64_t Addend);

  // Emit the sequence for AUT or AUTPAC (or their PC-blending variants).
  // Addend is only used for AUTRELLOADPAC.
  void emitPtrauthAuthResign(Register Pointer, Register Scratch,
                             PtrAuthSchema AuthSchema,
                             std::optional<PtrAuthSchema> SignSchema,
                             std::optional<int64_t> Addend, Value *DS);

  // Emit R_AARCH64_PATCHINST, the deactivation symbol relocation. Returns true
  // if no instruction should be emitted because the deactivation symbol is
  // defined in the current module so this function emitted a NOP instead.
  bool emitDeactivationSymbolRelocation(Value *DS);

  // Emit the sequence for PAC.
  void emitPtrauthSign(const MachineInstr *MI);

  // Emit the sequence to compute the discriminator.
  //
  // The Scratch register passed to this function must be safe, as returned by
  // isPtrauthRegSafe(ScratchReg).
  //
  // The returned register is either ScratchReg, AddrDisc, or XZR. Furthermore,
  // it is guaranteed to be safe (or XZR), with the only exception of
  // passing-through an *unmodified* unsafe AddrDisc register.
  //
  // If the expanded pseudo is allowed to clobber AddrDisc register, setting
  // MayClobberAddrDisc may save one MOV instruction, provided
  // isPtrauthRegSafe(AddrDisc) is true:
  //
  //   mov   x17, x16
  //   movk  x17, #1234, lsl #48
  //   ; x16 is not used anymore
  //
  // can be replaced by
  //
  //   movk  x16, #1234, lsl #48
  Register emitPtrauthDiscriminator(uint64_t Disc, Register AddrDisc,
                                    Register ScratchReg,
                                    bool MayClobberAddrDisc = false);

  // Emit the sequence for LOADauthptrstatic
  void LowerLOADauthptrstatic(const MachineInstr &MI);

  // Emit the sequence for LOADgotPAC/MOVaddrPAC (either GOT adrp-ldr or
  // adrp-add followed by PAC sign)
  void LowerMOVaddrPAC(const MachineInstr &MI);

  // Emit the sequence for LOADgotAUTH (load signed pointer from signed ELF GOT
  // and authenticate it with, if FPAC bit is not set, check+trap sequence after
  // authenticating)
  void LowerLOADgotAUTH(const MachineInstr &MI);

  void emitAddImm(MCRegister Val, int64_t Addend, MCRegister Tmp);
  void emitAddress(MCRegister Reg, const MCExpr *Expr, MCRegister Tmp,
                   bool DSOLocal, const MCSubtargetInfo &STI);

  const MCExpr *emitPAuthRelocationAsIRelative(
      const MCExpr *Target, uint64_t Disc, AArch64PACKey::ID KeyID,
      bool HasAddressDiversity, bool IsDSOLocal, const MCExpr *DSExpr);

  /// tblgen'erated driver function for lowering simple MI->MC
  /// pseudo instructions.
  bool lowerPseudoInstExpansion(const MachineInstr *MI, MCInst &Inst);

  // Emit Build Attributes
  void emitAttributes(unsigned Flags, uint64_t PAuthABIPlatform,
                      uint64_t PAuthABIVersion, AArch64TargetStreamer *TS);

  // Emit expansion of Compare-and-branch pseudo instructions
  void emitCBPseudoExpansion(const MachineInstr *MI);

  void EmitToStreamer(MCStreamer &S, const MCInst &Inst);
  void EmitToStreamer(const MCInst &Inst) {
    EmitToStreamer(*OutStreamer, Inst);
  }

  void emitInstruction(const MachineInstr *MI) override;

  void emitFunctionHeaderComment() override;

  void getAnalysisUsage(AnalysisUsage &AU) const override {
    AsmPrinter::getAnalysisUsage(AU);
    AU.setPreservesAll();
  }

  bool runOnMachineFunction(MachineFunction &MF) override {
    if (auto *PSIW = getAnalysisIfAvailable<ProfileSummaryInfoWrapperPass>())
      PSI = &PSIW->getPSI();
    if (auto *SDPIW =
            getAnalysisIfAvailable<StaticDataProfileInfoWrapperPass>())
      SDPI = &SDPIW->getStaticDataProfileInfo();

    AArch64FI = MF.getInfo<AArch64FunctionInfo>();
    STI = &MF.getSubtarget<AArch64Subtarget>();

    SetupMachineFunction(MF);

    if (STI->isTargetCOFF()) {
      bool Local = MF.getFunction().hasLocalLinkage();
      COFF::SymbolStorageClass Scl =
          Local ? COFF::IMAGE_SYM_CLASS_STATIC : COFF::IMAGE_SYM_CLASS_EXTERNAL;
      int Type =
        COFF::IMAGE_SYM_DTYPE_FUNCTION << COFF::SCT_COMPLEX_TYPE_SHIFT;

      OutStreamer->beginCOFFSymbolDef(CurrentFnSym);
      OutStreamer->emitCOFFSymbolStorageClass(Scl);
      OutStreamer->emitCOFFSymbolType(Type);
      OutStreamer->endCOFFSymbolDef();
    }

    // Emit the rest of the function body.
    emitFunctionBody();

    // Emit the XRay table for this function.
    emitXRayTable();

    // The function end label exists only after the body has been emitted.
    CMI.recordCurrentFunc();

    // We didn't modify anything.
    return false;
  }

  const MCExpr *lowerConstant(const Constant *CV,
                              const Constant *BaseCV = nullptr,
                              uint64_t Offset = 0) override;

private:
  void printOperand(const MachineInstr *MI, unsigned OpNum, raw_ostream &O);
  bool printAsmMRegister(const MachineOperand &MO, char Mode, raw_ostream &O);
  bool printAsmRegInClass(const MachineOperand &MO,
                          const TargetRegisterClass *RC, unsigned AltName,
                          raw_ostream &O);

  bool PrintAsmOperand(const MachineInstr *MI, unsigned OpNum,
                       const char *ExtraCode, raw_ostream &O) override;
  bool PrintAsmMemoryOperand(const MachineInstr *MI, unsigned OpNum,
                             const char *ExtraCode, raw_ostream &O) override;

  void PrintDebugValueComment(const MachineInstr *MI, raw_ostream &OS);

  void emitFunctionBodyEnd() override;
  void emitGlobalAlias(const Module &M, const GlobalAlias &GA) override;

  MCSymbol *GetCPISymbol(unsigned CPID) const override;
  void emitEndOfAsmFile(Module &M) override;

  AArch64FunctionInfo *AArch64FI = nullptr;

  /// Emit the LOHs contained in AArch64FI.
  void emitLOHs();

  void emitMovXReg(Register Dest, Register Src);
  void emitMOVZ(Register Dest, uint64_t Imm, unsigned Shift);
  void emitMOVK(Register Dest, uint64_t Imm, unsigned Shift);

  void emitAUT(AArch64PACKey::ID Key, Register Pointer, Register Disc);
  void emitPAC(AArch64PACKey::ID Key, Register Pointer, Register Disc);
  void emitBLRA(bool IsCall, AArch64PACKey::ID Key, Register Target,
                Register Disc);

  /// Emit instruction to set float register to zero.
  void emitFMov0(const MachineInstr &MI);
  void emitFMov0AsFMov(const MachineInstr &MI, Register DestReg);

  using MInstToMCSymbol = std::map<const MachineInstr *, MCSymbol *>;

  MInstToMCSymbol LOHInstToLabel;

  bool shouldEmitWeakSwiftAsyncExtendedFramePointerFlags() const override {
    return ShouldEmitWeakSwiftAsyncExtendedFramePointerFlags;
  }

  const MCSubtargetInfo *getIFuncMCSubtargetInfo() const override {
    assert(STI);
    return STI;
  }
  void emitMachOIFuncStubBody(Module &M, const GlobalIFunc &GI,
                              MCSymbol *LazyPointer) override;
  void emitMachOIFuncStubHelperBody(Module &M, const GlobalIFunc &GI,
                                    MCSymbol *LazyPointer) override;

  /// Checks if this instruction is part of a sequence that is eligle for import
  /// call optimization and, if so, records it to be emitted in the import call
  /// section.
  void recordIfImportCall(const MachineInstr *BranchInst);

public:
  // Cangjie hooks (implemented in CangjieAArch64AsmPrinter.cpp).
  void emitMetadataAddress(const MachineInstr &MI) override;
  void emitCangjieCallStubInstImpl(const MachineInstr *, const Function *,
                                   const MachineOperand &, unsigned) override;
  void emitGetCJThreadId(const MachineInstr &MI);
  void emitGetCJThreadGCData(const MachineInstr &MI);
  void emitMccNewObjectFastPath(const MachineInstr *, const MachineOperand &,
                                unsigned) override;
  void emitCJNewArrayFastPath(const MachineInstr &, const MachineOperand &) override;
  void emitCJThrowException(const MachineInstr *, const MachineOperand &,
                            unsigned) override;
  void emitCJSafepointOutlineStub() override;
  void emitCJStackCheck(const MachineInstr &) override;
  int emitCJSafepointInlineCall(unsigned) override;
  void emitGetCJTLSData(int64_t);
  void emitCJReturnPollStubs();
  void emitCJReturnPoll();
  void emitCJReturnPollSlowPath(MCSymbol *);
  void emitCJSafepointInlineCheck(const MachineInstr &);
  void emitSafepoint(const MachineInstr &);
  void emitCJSafepointHandlerLoad();
  void emitAddSP(unsigned);
  void emitSubSP(unsigned);
  void emitStackOverflowCall(const MachineInstr &);
  void emitCangjieRuntimeCall(MCSymbol *, bool = false);
  void extendStackAndInsertFFIInfoForJmp(const MCOperand &, const MCOperand &,
                                         unsigned);
  void emitMccNewObjectForCopyGC(const ParamForEmitNewObj &);
  void emitCJPageAddress(unsigned, MCSymbol *);

  MCOperand setGAAndLower(const MachineOperand &, const GlobalValue *,
                          unsigned = AArch64II::MO_NO_FLAG) const;
};

} // namespace llvm

#endif // LLVM_LIB_TARGET_AARCH64_AARCH64ASMPRINTER_H
