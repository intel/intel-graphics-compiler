/*========================== begin_copyright_notice ============================

Copyright (C) 2024-2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#include "llvmWrapper/TargetParser/Triple.h"
#include "llvm/CodeGen/CommandFlags.h"
#include "llvm/Passes/PassBuilder.h"
#if LLVM_VERSION_MAJOR >= 22
#include "llvm/Plugins/PassPlugin.h"
#else
#include "llvm/Passes/PassPlugin.h"
#endif
#include "llvm/Target/TargetOptions.h"

#include "vc/GenXCodeGen/GenXCodeGenNewPM.h"
#include "vc/GenXCodeGen/GenXLowerAggrCopies.h"
#include "vc/GenXCodeGen/GenXVerify.h"
#include "vc/GenXOpts/GenXOptsNewPM.h"
#include "vc/Support/BackendConfig.h"

#include "vc/GenXCodeGen/GenXRegionCollapsing.h"
#include "vc/GenXCodeGen/GenXTarget.h"
#include "vc/GenXCodeGen/TargetMachine.h"

#include "GenXTargetMachine.h"

#include "FunctionGroup.h"
#include "GenXBaling.h"
#include "GenXLiveElements.h"
#include "GenXLiveRanges.h"
#include "GenXLiveness.h"
#include "GenXNumbering.h"

#include <memory>

using namespace llvm;

namespace {

static std::unique_ptr<TargetMachine>
GetTargetMachine(Triple TheTriple, const TargetOptions &Options) {
  std::string Error;
  // GenX triples have no LLVM arch, so the target is looked up by name.
  std::string MArch = codegen::getMArch();
  if (MArch.empty())
    MArch = "genx64";
  const Target *TheTarget =
      TargetRegistry::lookupTarget(MArch, TheTriple, Error);
  if (!TheTarget) {
    llvm::errs() << Error << "\n";
    return nullptr;
  }
  // The passes cast the TargetMachine to GenXTargetMachine.
  StringRef TargetName = TheTarget->getName();
  if (TargetName != "genx32" && TargetName != "genx64") {
    llvm::errs() << "NewPMPlugin: '" << TargetName
                 << "' is not a GenX target\n";
    return nullptr;
  }

  return std::unique_ptr<TargetMachine>(TheTarget->createTargetMachine(
#if LLVM_VERSION_MAJOR >= 22
      TheTriple, codegen::getCPUStr(), codegen::getFeaturesStr(),
#else
      TheTriple.getTriple(), codegen::getCPUStr(), codegen::getFeaturesStr(),
#endif
      Options, codegen::getExplicitRelocModel(),
      codegen::getExplicitCodeModel(), IGCLLVM::CodeGenOptLevel::Default));
}

// Passes retain non-owning pointers to the target machine and backend
// config, so the plugin owns both objects.
// Create the target machine only for passes that need it.
TargetMachine *GetTM() {
  static const auto TMOwner = [] {
    auto TheTriple = Triple("genx64-unknown-unknown");
    const TargetOptions Options =
        codegen::InitTargetOptionsFromCodeGenFlags(TheTriple);
    auto TM = GetTargetMachine(std::move(TheTriple), Options);
    if (!TM)
      report_fatal_error("NewPMPlugin: cannot create the GenX target machine",
                         /*gen_crash_diag=*/false);
    return TM;
  }();
  return TMOwner.get();
}

GenXTargetMachine *GetGTM() {
  return static_cast<GenXTargetMachine *>(GetTM());
}

GenXBackendConfig *GetBackendConfig() {
  static GenXBackendConfig BC;
  return &BC;
}

void registerPluginPasses(PassBuilder &PB) {
  PB.registerAnalysisRegistrationCallback([=](ModuleAnalysisManager &MAM) {
    MAM.registerPass([&] { return CMABIAnalysisPass(); });
    MAM.registerPass([&] { return GenXBackendConfigPass(); });
    MAM.registerPass([&] { return FGTargetMachineAnalysis(GetTM); });
    SmallVector<const FGAnalysisDepOps *, 8> FGAnalyses;
#define FUNCTION_GROUP_ANALYSIS(NAME, IMPL, CREATE_PASS)                       \
  MAM.registerPass([&] { return FunctionGroupWrapperAnalysis<IMPL>(); });      \
  FGAnalyses.push_back(&FunctionGroupWrapperAnalysis<IMPL>::DepOps);
#include "GenXPassRegistry.h"
    MAM.registerPass([&] { return FunctionGroupAnalysisPass(FGAnalyses); });
  });

  auto *BC = GetBackendConfig();

#define ADD_PASS(NAME, CREATE_PASS)                                            \
  if (Name == NAME) {                                                          \
    PM.addPass(CREATE_PASS);                                                   \
    return true;                                                               \
  }

  PB.registerPipelineParsingCallback(
      [=](StringRef Name, CGSCCPassManager &PM,
          ArrayRef<PassBuilder::PipelineElement>) {
#define CGSCC_PASS(NAME, CREATE_PASS) ADD_PASS(NAME, CREATE_PASS)
#include "GenXPassRegistry.h"
#undef CGSCC_PASS
        return false;
      });

  PB.registerPipelineParsingCallback(
      [=](StringRef Name, ModulePassManager &PM,
          ArrayRef<PassBuilder::PipelineElement>) {
        ADD_PASS("require<FunctionGroupAnalysis>",
                 (RequireAnalysisPass<FunctionGroupAnalysisPass, Module>()))
        ADD_PASS("invalidate<FunctionGroupAnalysis>",
                 InvalidateAnalysisPass<FunctionGroupAnalysisPass>())
        ADD_PASS("print<FunctionGroupAnalysis>",
                 FunctionGroupAnalysisPrinterPass(errs()))
#define FUNCTION_GROUP_ANALYSIS(NAME, IMPL, CREATE_PASS)                       \
  ADD_PASS(NAME, CREATE_PASS)                                                  \
  ADD_PASS(                                                                    \
      "require<" NAME ">",                                                     \
      (RequireAnalysisPass<FunctionGroupWrapperAnalysis<IMPL>, Module>()))     \
  ADD_PASS("invalidate<" NAME ">",                                             \
           InvalidateAnalysisPass<FunctionGroupWrapperAnalysis<IMPL>>())       \
  ADD_PASS("print<" NAME ">", FunctionGroupPrinterPass<IMPL>(errs()))
#define MODULE_PASS(NAME, CREATE_PASS) ADD_PASS(NAME, CREATE_PASS)
#include "GenXPassRegistry.h"
#undef MODULE_PASS
        return false;
      });

  PB.registerPipelineParsingCallback(
      [=](StringRef Name, FunctionPassManager &PM,
          ArrayRef<PassBuilder::PipelineElement>) {
#define FUNCTION_PASS(NAME, CREATE_PASS) ADD_PASS(NAME, CREATE_PASS)
#include "GenXPassRegistry.h"
#undef FUNCTION_PASS
        return false;
      });
}
} // namespace

PassPluginLibraryInfo getNewPMPluginInfo() {
  // opt creates its TargetMachine before the pass builder callbacks run.
  LLVMInitializeGenXTarget();
  LLVMInitializeGenXTargetInfo();
  LLVMInitializeGenXTargetMC();
  // FunctionGroup passes query the legacy AnalysisUsage of the GenX passes.
  LLVMInitializeGenXPasses();
  return {LLVM_PLUGIN_API_VERSION, "NewPMPlugin", "v0.1", registerPluginPasses};
}

#ifdef __GNUC__
#define DLL_PUBLIC __attribute__((visibility("default")))
#else
#define DLL_PUBLIC __declspec(dllexport)
#endif

extern "C" {
#if !(defined(_WIN64) || defined(_WIN32))
LLVM_ATTRIBUTE_WEAK DLL_PUBLIC PassPluginLibraryInfo llvmGetPassPluginInfo() {
  return getNewPMPluginInfo();
}
#endif
}
