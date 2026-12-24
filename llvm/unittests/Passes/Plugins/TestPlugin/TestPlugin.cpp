//===- unittests/Passes/TestPlugin.cpp --------------------------------===//
//
// Part of the LLVM Project, under the Apache License v2.0 with LLVM Exceptions.
// See https://llvm.org/LICENSE.txt for license information.
// SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
//
//===----------------------------------------------------------------------===//

#include "llvm/Passes/PassBuilder.h"
#include "llvm/Plugins/PassPlugin.h"

#include "../TestPlugin.h"

using namespace llvm;

struct TestModulePass : public OptionalPassInfoMixin<TestModulePass> {
  PreservedAnalyses run(Module &M, ModuleAnalysisManager &MAM) {
    return PreservedAnalyses::all();
  }

  static void registerCallbacks(PassBuilder &PB) {
    PB.registerPipelineParsingCallback(
        [&PB](StringRef Name, ModulePassManager &PM,
              ArrayRef<PassBuilder::PipelineElement> InnerPipeline) {
          if (Name == "plugin-pass") {
            PM.addPass(TestModulePass());
            return true;
          }
          if (Name == "thinlto-summary-plugin") {
            const ModuleSummaryIndex *ImportSummary =
                PB.getThinLTOImportSummary();
            if (!ImportSummary)
              return false;
            PM.addPass(PB.buildThinLTODefaultPipeline(OptimizationLevel::O2,
                                                      ImportSummary));
            return true;
          }
          if (Name == "lto-summary-plugin") {
            ModuleSummaryIndex *ExportSummary = PB.getLTOExportSummary();
            if (!ExportSummary)
              return false;
            PM.addPass(PB.buildLTODefaultPipeline(OptimizationLevel::O2,
                                                  ExportSummary));
            return true;
          }
          return false;
        });
  }
};

extern "C" ::llvm::PassPluginLibraryInfo LLVM_ATTRIBUTE_WEAK
llvmGetPassPluginInfo() {
  return {LLVM_PLUGIN_API_VERSION, TEST_PLUGIN_NAME, TEST_PLUGIN_VERSION,
          TestModulePass::registerCallbacks};
}
