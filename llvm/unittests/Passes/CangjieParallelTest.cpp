//===- CangjieParallelTest.cpp - Concurrent Cangjie code generation --------===//
//
// Part of the LLVM Project, under the Apache License v2.0 with LLVM Exceptions.
// See https://llvm.org/LICENSE.txt for license information.
// SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
//
//===----------------------------------------------------------------------===//

#include "llvm/ADT/STLArrayExtras.h"
#include "llvm/AsmParser/Parser.h"
#include "llvm/IR/LegacyPassManager.h"
#include "llvm/IR/Verifier.h"
#include "llvm/InitializePasses.h"
#include "llvm/MC/TargetRegistry.h"
#include "llvm/Passes/PassBuilder.h"
#include "llvm/Support/CommandLine.h"
#include "llvm/Support/SourceMgr.h"
#include "llvm/Support/TargetSelect.h"
#include "llvm/Target/TargetMachine.h"
#include "llvm/Transforms/IPO/PassManagerBuilder.h"
#include "gtest/gtest.h"
#include <atomic>
#include <thread>

using namespace llvm;

namespace {

// Exercise SROA, safepoint placement, and a root live across both invoke edges.
constexpr StringLiteral IR = R"(
  declare void @llvm.cj.memset(ptr, i8, i64, i1)
  declare void @callee() gc "cangjie"
  declare i32 @personality(...)

  define ptr addrspace(1) @test(ptr addrspace(1) %root, i32 %count)
      gc "cangjie" personality ptr @personality {
  entry:
    %record = alloca { i64, ptr addrspace(1) }
    call void @llvm.cj.memset(ptr %record, i8 0, i64 16, i1 false)
    %field = getelementptr { i64, ptr addrspace(1) }, ptr %record, i32 0, i32 1
    store ptr addrspace(1) %root, ptr %field
    br label %loop
  loop:
    %i = phi i32 [0, %entry], [%next, %loop]
    %next = add i32 %i, 1
    store volatile i32 %next, ptr %record
    %done = icmp eq i32 %next, %count
    br i1 %done, label %call, label %loop
  call:
    %live = load ptr addrspace(1), ptr %field
    invoke void @callee() to label %normal unwind label %unwind
  normal:
    ret ptr addrspace(1) %live
  unwind:
    %lp = landingpad token cleanup
    %derived = getelementptr i8, ptr addrspace(1) %live, i64 8
    ret ptr addrspace(1) %derived
  }
)";

struct Config {
  const char *Triple;
  CodeGenOpt::Level Level;
};

void compile(const Config &C, SmallVectorImpl<char> &Object) {
  LLVMContext Context;
  SMDiagnostic Diagnostic;
  auto M = parseAssemblyString(IR, Diagnostic, Context);
  ASSERT_TRUE(M) << Diagnostic.getMessage().str();
  M->setTargetTriple(C.Triple);
  std::string Error;
  auto *T = TargetRegistry::lookupTarget(C.Triple, Error);
  ASSERT_TRUE(T) << Error;
  std::unique_ptr<TargetMachine> TM(T->createTargetMachine(
      C.Triple, "generic", "", TargetOptions(), Reloc::PIC_, None, C.Level));
  ASSERT_TRUE(TM);
  M->setDataLayout(TM->createDataLayout());

  LoopAnalysisManager LAM;
  FunctionAnalysisManager FAM;
  CGSCCAnalysisManager CGAM;
  ModuleAnalysisManager MAM;
  PassBuilder PB(TM.get());
  PB.registerModuleAnalyses(MAM);
  PB.registerCGSCCAnalyses(CGAM);
  PB.registerFunctionAnalyses(FAM);
  PB.registerLoopAnalyses(LAM);
  PB.crossRegisterProxies(LAM, FAM, CGAM, MAM);
  ModulePassManager Opt;
  auto Pipeline = C.Level == CodeGenOpt::None ? "default<O0>" : "default<O2>";
  if (auto Err = PB.parsePassPipeline(Opt, Pipeline))
    FAIL() << toString(std::move(Err));
  Opt.run(*M, MAM);
  ASSERT_FALSE(verifyModule(*M, &errs()));
  ASSERT_TRUE(M->getFunction("llvm.cj.gc.statepoint"));

  raw_svector_ostream OS(Object);
  legacy::PassManager CodeGen;
  ASSERT_FALSE(TM->addPassesToEmitFile(CodeGen, OS, nullptr, CGFT_ObjectFile));
  CodeGen.run(*M);
  ASSERT_TRUE(OS.str().startswith("\x7f" "ELF"));
}

TEST(CangjieParallel, MixedTargetsAndOptLevels) {
  InitializeAllTargets();
  InitializeAllTargetMCs();
  InitializeAllAsmPrinters();
  auto &Registry = *PassRegistry::getPassRegistry();
  initializeCodeGen(Registry);
  initializeIPO(Registry);

  const Config Cases[] = {{"x86_64-unknown-linux-gnu", CodeGenOpt::None},
                          {"aarch64-unknown-linux-gnu", CodeGenOpt::Default},
                          {"aarch64-unknown-linux-gnu", CodeGenOpt::None},
                          {"x86_64-unknown-linux-gnu", CodeGenOpt::Default}};
  const char *Args[] = {"test", "-cangjie-pipeline", "-global-isel=false",
                        "-cj-safepoint-outline=false",
                        "-max-registers-for-gc-values=4",
                        "-use-registers-for-gc-values-in-landing-pad",
                        "-fixup-allow-gcptr-in-csr"};
  cl::ResetAllOptionOccurrences();
  ASSERT_TRUE(cl::ParseCommandLineOptions(4, Args));
  SmallVector<char, 0> Reference[array_lengthof(Cases)];
  for (unsigned I = 0; I < array_lengthof(Cases); ++I)
    if (Cases[I].Level == CodeGenOpt::None)
      ASSERT_NO_FATAL_FAILURE(compile(Cases[I], Reference[I]));

  // O0 must still spill when optimized workers are allowed to use registers.
  cl::ResetAllOptionOccurrences();
  ASSERT_TRUE(cl::ParseCommandLineOptions(array_lengthof(Args), Args));
  for (unsigned I = 0; I < array_lengthof(Cases); ++I)
    if (Cases[I].Level != CodeGenOpt::None)
      ASSERT_NO_FATAL_FAILURE(compile(Cases[I], Reference[I]));

  // Constructing the legacy O2 pipeline must also leave the registry alone.
  legacy::PassManager Legacy;
  PassManagerBuilder Builder;
  Builder.OptLevel = 2;
  Builder.populateModulePassManager(Legacy);

  constexpr unsigned Workers = 8;
  std::atomic<unsigned> Ready{0};
  std::thread Threads[Workers];
  for (unsigned Worker = 0; Worker < Workers; ++Worker) {
    Threads[Worker] = std::thread([&, Worker] {
      ++Ready;
      while (Ready != Workers)
        std::this_thread::yield();
      for (unsigned J = 0; J < 4 * array_lengthof(Cases); ++J) {
        unsigned I = (Worker + J) % array_lengthof(Cases);
        SmallVector<char, 0> Object;
        compile(Cases[I], Object);
        EXPECT_TRUE(Object == Reference[I]) << "worker " << Worker
                                            << ", case " << I;
      }
    });
  }
  for (auto &Thread : Threads)
    Thread.join();

  auto &Options = cl::getRegisteredOptions();
  EXPECT_EQ(0, static_cast<cl::opt<int> *>(Options.lookup("max-recursion-inline"))
                   ->getValue());
  EXPECT_EQ(64u, static_cast<cl::opt<unsigned> *>(
                     Options.lookup("irce-loop-size-cutoff"))->getValue());
  EXPECT_FALSE(static_cast<cl::opt<bool> *>(
                   Options.lookup("no-x86-call-frame-opt"))->getValue());
}

} // namespace
