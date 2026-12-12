//===- CangjieParallelTest.cpp - Concurrent Cangjie code generation --------===//
//
// Part of the LLVM Project, under the Apache License v2.0 with LLVM Exceptions.
// See https://llvm.org/LICENSE.txt for license information.
// SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
//
//===----------------------------------------------------------------------===//

#include "llvm/ADT/STLArrayExtras.h"
#include "llvm/ADT/STLFunctionalExtras.h"
#include "llvm/AsmParser/Parser.h"
#include "llvm/IR/InstIterator.h"
#include "llvm/IR/IntrinsicInst.h"
#include "llvm/IR/LegacyPassManager.h"
#include "llvm/IR/PatternMatch.h"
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
#include <string>
#include <thread>

using namespace llvm;
using namespace llvm::PatternMatch;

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

std::string runPipeline(Module &M, StringRef Pipeline,
                        TargetMachine *TM = nullptr) {
  LoopAnalysisManager LAM;
  FunctionAnalysisManager FAM;
  CGSCCAnalysisManager CGAM;
  ModuleAnalysisManager MAM;
  PassBuilder PB(TM);
  PB.registerModuleAnalyses(MAM);
  PB.registerCGSCCAnalyses(CGAM);
  PB.registerFunctionAnalyses(FAM);
  PB.registerLoopAnalyses(LAM);
  PB.crossRegisterProxies(LAM, FAM, CGAM, MAM);
  ModulePassManager Opt;
  if (auto Err = PB.parsePassPipeline(Opt, Pipeline))
    return toString(std::move(Err));
  Opt.run(M, MAM);
  std::string Error;
  raw_string_ostream OS(Error);
  if (verifyModule(M, &OS))
    return Error;
  return {};
}

std::string compile(const Config &C, SmallVectorImpl<char> &Object) {
  LLVMContext Context;
  SMDiagnostic Diagnostic;
  auto M = parseAssemblyString(IR, Diagnostic, Context);
  if (!M)
    return Diagnostic.getMessage().str();
  M->setTargetTriple(C.Triple);
  std::string Error;
  auto *T = TargetRegistry::lookupTarget(C.Triple, Error);
  if (!T)
    return Error;
  std::unique_ptr<TargetMachine> TM(T->createTargetMachine(
      C.Triple, "generic", "", TargetOptions(), Reloc::PIC_, None, C.Level));
  if (!TM)
    return "Could not create target machine";
  M->setDataLayout(TM->createDataLayout());

  auto Pipeline = C.Level == CodeGenOpt::None ? "default<O0>" : "default<O2>";
  Error = runPipeline(*M, Pipeline, TM.get());
  if (!Error.empty())
    return Error;
  if (!M->getFunction("llvm.cj.gc.statepoint"))
    return "Missing llvm.cj.gc.statepoint";

  raw_svector_ostream OS(Object);
  legacy::PassManager CodeGen;
  if (TM->addPassesToEmitFile(CodeGen, OS, nullptr, CGFT_ObjectFile))
    return "Target cannot emit object files";
  CodeGen.run(*M);
  if (!OS.str().startswith("\x7f" "ELF"))
    return "Expected an ELF object";
  return {};
}

void runConcurrently(unsigned NumCases,
                     function_ref<std::string(unsigned)> RunCase) {
  constexpr unsigned Workers = 8;
  std::atomic<unsigned> Ready{0};
  std::thread Threads[Workers];
  std::string Errors[Workers];
  for (unsigned Worker = 0; Worker < Workers; ++Worker) {
    Threads[Worker] = std::thread([&, Worker] {
      ++Ready;
      while (Ready != Workers)
        std::this_thread::yield();
      for (unsigned J = 0; J < 4 * NumCases; ++J) {
        unsigned I = (Worker + J) % NumCases;
        std::string Error = RunCase(I);
        if (!Error.empty()) {
          Errors[Worker] = "case " + std::to_string(I) + ": " + Error;
          break;
        }
      }
    });
  }
  for (auto &Thread : Threads)
    Thread.join();
  for (unsigned Worker = 0; Worker < Workers; ++Worker)
    EXPECT_EQ("", Errors[Worker]) << "worker " << Worker;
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
      ASSERT_EQ("", compile(Cases[I], Reference[I])) << "case " << I;

  // O0 must still spill when optimized workers are allowed to use registers.
  cl::ResetAllOptionOccurrences();
  ASSERT_TRUE(cl::ParseCommandLineOptions(array_lengthof(Args), Args));
  for (unsigned I = 0; I < array_lengthof(Cases); ++I)
    if (Cases[I].Level != CodeGenOpt::None)
      ASSERT_EQ("", compile(Cases[I], Reference[I])) << "case " << I;

  // Constructing the legacy O2 pipeline must also leave the registry alone.
  legacy::PassManager Legacy;
  PassManagerBuilder Builder;
  Builder.OptLevel = 2;
  Builder.populateModulePassManager(Legacy);

  runConcurrently(array_lengthof(Cases), [&](unsigned I) -> std::string {
    SmallVector<char, 0> Object;
    std::string Error = compile(Cases[I], Object);
    if (!Error.empty())
      return Error;
    if (Object != Reference[I])
      return "Object differs from serial compilation";
    return {};
  });

  auto &Options = cl::getRegisteredOptions();
  EXPECT_EQ(0, static_cast<cl::opt<int> *>(Options.lookup("max-recursion-inline"))
                   ->getValue());
  EXPECT_EQ(64u, static_cast<cl::opt<unsigned> *>(
                     Options.lookup("irce-loop-size-cutoff"))->getValue());
  EXPECT_FALSE(static_cast<cl::opt<bool> *>(
                   Options.lookup("no-x86-call-frame-opt"))->getValue());
}

TEST(CangjieParallel, SROAGCReferenceLayouts) {
  const char *Args[] = {"test", "-cangjie-pipeline"};
  cl::ResetAllOptionOccurrences();
  ASSERT_TRUE(cl::ParseCommandLineOptions(array_lengthof(Args), Args));

  // Place the record at 4 GiB so aligning the partition preserves high bits.
  // Within the record, [4, 16) must split at 8 only when it contains the GC
  // reference. Otherwise it can use a single 12-byte memset.
  const StringRef Layouts[] = {
      "%Record = type { i64, ptr addrspace(1), i64 }",
      "%Record = type { i64, i64, ptr addrspace(1) }"};
  constexpr StringLiteral Body = R"(
    %Block = type { <268435456 x i8> }
    %GiB = type { %Block, %Block, %Block, %Block }
    %Storage = type { %GiB, %GiB, %GiB, %GiB, %Record }
    declare void @llvm.cj.memset(ptr, i8, i64, i1)
    declare void @llvm.memcpy.p0.p0.i64(ptr, ptr, i64, i1)
    define void @test(ptr %out) gc "cangjie" {
      %base = alloca %Storage, align 8
      %record = getelementptr %Storage, ptr %base, i32 0, i32 4
      call void @llvm.cj.memset(ptr %record, i8 0, i64 16, i1 false)
      store volatile i32 1, ptr %record
      call void @llvm.memcpy.p0.p0.i64(ptr %out, ptr %record, i64 16, i1 false)
      ret void
    }
  )";
  runConcurrently(array_lengthof(Layouts), [&](unsigned I) -> std::string {
    LLVMContext Context;
    SMDiagnostic Diagnostic;
    auto M =
        parseAssemblyString((Layouts[I] + Body).str(), Diagnostic, Context);
    if (!M)
      return Diagnostic.getMessage().str();
    M->setDataLayout("e-p:64:64-i64:64-n32:64");
    std::string Error = runPipeline(*M, "sroa");
    if (!Error.empty())
      return Error;
    bool StoredNull = false;
    bool ClearedTail = false;
    for (Instruction &Inst : instructions(M->getFunction("test"))) {
      if (auto *Store = dyn_cast<StoreInst>(&Inst))
        StoredNull |= isa<ConstantPointerNull>(Store->getValueOperand());
      if (auto *Set = dyn_cast<MemSetInst>(&Inst))
        ClearedTail |= match(Set->getLength(), m_SpecificInt(12));
    }
    if (StoredNull != (I == 0) || ClearedTail != (I == 1))
      return "SROA split the partition incorrectly for the GC layout";
    return {};
  });
}

} // namespace
