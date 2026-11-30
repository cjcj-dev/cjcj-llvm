#include "llvm/AsmParser/Parser.h"
#include "llvm/CodeGen/Passes.h"
#include "llvm/IR/GlobalVariable.h"
#include "llvm/IR/LLVMContext.h"
#include "llvm/IR/LegacyPassManager.h"
#include "llvm/IR/Module.h"
#include "llvm/Pass.h"
#include "llvm/MC/TargetRegistry.h"
#include "llvm/Support/CodeGen.h"
#include "llvm/Support/SourceMgr.h"
#include "llvm/Support/TargetSelect.h"
#include "llvm/Support/raw_ostream.h"
#include "llvm/Target/TargetMachine.h"
#include "llvm/Target/TargetOptions.h"
#include "gtest/gtest.h"

using namespace llvm;

namespace {

std::unique_ptr<TargetMachine> createX86PicDataSectionsTM() {
  std::string Error;
  Triple TT("x86_64-unknown-linux-gnu");
  const Target *T = TargetRegistry::lookupTarget(TT.str(), Error);
  if (!T)
    return nullptr;
  TargetOptions Opts;
  Opts.DataSections = true;
  Opts.FunctionSections = true;
  return std::unique_ptr<TargetMachine>(T->createTargetMachine(
      TT.str(), "", "", Opts, Reloc::PIC_, None, CodeGenOpt::Default));
}

std::string emitModuleToAsm(TargetMachine &TM, Module &M,
                            bool RunCJBarrierLowering) {
  M.setDataLayout(TM.createDataLayout());
  M.setTargetTriple(TM.getTargetTriple().str());
  SmallString<4096> Buffer;
  raw_svector_ostream OS(Buffer);
  legacy::PassManager PM;
  if (RunCJBarrierLowering)
    PM.add(createCJBarrierLoweringPass(CodeGenOpt::Default));
  bool Failed = TM.addPassesToEmitFile(PM, OS, nullptr, CGFT_AssemblyFile);
  EXPECT_FALSE(Failed);
  PM.run(M);
  return std::string(Buffer.str());
}

TEST(ELFUsedMetadataIsolationTest,
     SameTargetMachineLateBarrierSealAndPlainSecondModule) {
  auto TM = createX86PicDataSectionsTM();
  if (!TM)
    GTEST_SKIP();

  // Module 1: Cangjie read barrier causes CJBarrierLowering (a FunctionPass) to
  // append @__cj.fixed_load_shift_16.abi to @llvm.used after doInitialization.
  {
    LLVMContext Ctx1;
    SMDiagnostic Err;
    const char *IR1 = R"IR(
      declare i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*)
      define i8 addrspace(1)* @read_ref(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot) gc "cangjie" {
      entry:
        %v = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot)
        ret i8 addrspace(1)* %v
      }
    )IR";
    auto M1 = parseAssemblyString(IR1, Err, Ctx1);
    ASSERT_NE(M1, nullptr) << Err.getMessage();
    std::string Asm1 = emitModuleToAsm(*TM, *M1, /*RunCJBarrierLowering=*/true);
    EXPECT_NE(Asm1.find(".section\t.data.rel.ro.__cj.fixed_load_shift_16.abi,\"awR\",@progbits"),
              std::string::npos)
        << Asm1;
    EXPECT_NE(Asm1.find("g_cjFixedLoadShift16"), std::string::npos) << Asm1;
  }

  // Module 2 emitted through the exact same TargetMachine has only a plain
  // internal constant pointer (not in @llvm.used) and must never inherit
  // SHF_GNU_RETAIN ("awR") from Module 1.
  {
    LLVMContext Ctx2;
    SMDiagnostic Err;
    const char *IR2 = R"IR(
      @ext_sym = external global i32
      @m2_plain = internal unnamed_addr constant i32* @ext_sym
      define i32* @use_plain() {
      entry:
        %p = load i32*, i32** @m2_plain
        ret i32* %p
      }
    )IR";
    auto M2 = parseAssemblyString(IR2, Err, Ctx2);
    ASSERT_NE(M2, nullptr) << Err.getMessage();
    std::string Asm2 = emitModuleToAsm(*TM, *M2, /*RunCJBarrierLowering=*/false);
    EXPECT_NE(Asm2.find(".section\t.data.rel.ro.m2_plain,\"aw\",@progbits"),
              std::string::npos)
        << Asm2;
    EXPECT_EQ(Asm2.find("\"awR\""), std::string::npos) << Asm2;
    EXPECT_EQ(Asm2.find("g_cjFixedLoadShift16"), std::string::npos) << Asm2;
  }
}

TEST(ELFUsedMetadataIsolationTest, SameTargetMachineNoStaleUsedOnPointerReuse) {
  auto TM = createX86PicDataSectionsTM();
  if (!TM)
    GTEST_SKIP();

  // Deterministic address-reuse check: emit a module where @anchor is in
  // @llvm.used, then remove @llvm.used while keeping the exact same
  // GlobalVariable* address and re-emit through the same TargetMachine.
  // Without clearing TargetLoweringObjectFileELF::Used per module, the second
  // emission would spuriously retain SHF_GNU_RETAIN ("awR").
  LLVMContext Ctx;
  SMDiagnostic Err;
  const char *IR = R"IR(
    @ext_sym = external global i32
    @anchor = internal unnamed_addr constant i32* @ext_sym
    @llvm.used = appending global [1 x i8*] [i8* bitcast (i32** @anchor to i8*)], section "llvm.metadata"
    define i32* @get_anchor() {
    entry:
      %p = load i32*, i32** @anchor
      ret i32* %p
    }
  )IR";
  auto M = parseAssemblyString(IR, Err, Ctx);
  ASSERT_NE(M, nullptr) << Err.getMessage();

  std::string AsmWithUsed =
      emitModuleToAsm(*TM, *M, /*RunCJBarrierLowering=*/false);
  EXPECT_NE(AsmWithUsed.find(".section\t.data.rel.ro.anchor,\"awR\",@progbits"),
            std::string::npos)
      << AsmWithUsed;

  GlobalVariable *UsedGV = M->getGlobalVariable("llvm.used");
  ASSERT_NE(UsedGV, nullptr);
  UsedGV->eraseFromParent();

  std::string AsmWithoutUsed =
      emitModuleToAsm(*TM, *M, /*RunCJBarrierLowering=*/false);
  EXPECT_NE(AsmWithoutUsed.find(".section\t.data.rel.ro.anchor,\"aw\",@progbits"),
            std::string::npos)
      << AsmWithoutUsed;
  EXPECT_EQ(AsmWithoutUsed.find("\"awR\""), std::string::npos)
      << AsmWithoutUsed;
}

} // namespace
