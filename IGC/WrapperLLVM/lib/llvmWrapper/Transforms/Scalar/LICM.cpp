/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#include "common/LLVMWarningsPush.hpp"

#include "llvm/Analysis/AliasAnalysis.h"
#include "llvm/Analysis/AssumptionCache.h"
#include "llvm/Analysis/CGSCCPassManager.h"
#include "llvm/Analysis/LazyBlockFrequencyInfo.h"
#include "llvm/Analysis/LoopPass.h"
#include "llvm/Analysis/MemorySSA.h"
#include "llvm/Analysis/ScalarEvolution.h"
#include "llvm/Analysis/TargetLibraryInfo.h"
#include "llvm/Analysis/TargetTransformInfo.h"
#include "llvm/IR/PassInstrumentation.h"
#include "llvm/IR/PassManager.h"
#include "llvm/Pass.h"
#include "llvm/Passes/PassBuilder.h"
#include "llvm/Transforms/Scalar.h"
#include "llvm/Transforms/Scalar/LICM.h"
#include "llvm/Transforms/Scalar/LoopPassManager.h"

#include "common/LLVMWarningsPop.hpp"

#include "llvmWrapper/Analysis/LPMAABridge.h"
#include "llvmWrapper/Analysis/TargetLibraryInfo.h"
#include "llvmWrapper/IR/PassInstrumentation.h"
#include "llvmWrapper/Transforms/Scalar/LICM.h"
#include "llvmWrapper/Transforms/InitializePasses.h"
#include "Compiler/IGCPassSupport.h"

#include "Compiler/IGCPassSupport.h"

using namespace llvm;

namespace IGCLLVM {

LICMLegacyPassWrapper::LICMLegacyPassWrapper(unsigned LicmMssaOptCap, unsigned LicmMssaNoAccForPromotionCap,
                                             bool LicmAllowSpeculation)
    : FunctionPass(ID), LicmMssaOptCap(LicmMssaOptCap), LicmMssaNoAccForPromotionCap(LicmMssaNoAccForPromotionCap),
      LicmAllowSpeculation(LicmAllowSpeculation) {
  initializeLICMLegacyPassWrapperPass(*PassRegistry::getPassRegistry());
}
#if LLVM_VERSION_MAJOR >= 16
bool LICMLegacyPassWrapper::runOnFunction(Function &F) {
  if (skipFunction(F))
    return false;

  // Inject IGC's AddressSpaceAAResult into the NPM FAM.
  AAResults ExternalAA(getAnalysis<TargetLibraryInfoWrapperPass>().getTLI());
  addExternalAAResults(*this, F, ExternalAA);

  // Skip non-simplified loops (indirectbr, irreducible CFG).
  // FunctionToLoopPassAdaptor runs verifyLoop() before each pass, but these
  // loops would fail the assertion yet be skipped by LICMPass::run() anyway.
  // Returning false marks them as skipped, suppressing the assertion.
  PassInstrumentationCallbacks PIC;
  PIC.registerShouldRunOptionalPassCallback([](StringRef, PassIRUnitRef IR) -> bool {
    const Loop *L = getPassIRUnit<Loop>(IR);
    return !L || L->isLoopSimplifyForm();
  });

  LoopAnalysisManager LAM;
  FunctionAnalysisManager FAM;
  CGSCCAnalysisManager CGAM;
  ModuleAnalysisManager MAM;
  PassBuilder PB(nullptr, PipelineTuningOptions(), std::nullopt, &PIC);

  registerLPMAAChain(FAM, PB, ExternalAA);

  // Give LICM IGC's TTI from the legacy pass manager; PassBuilder without a TargetMachine would register a generic
  // one. getTTI() recomputes the wrapper's TTI on every call, so moving it out and calling it again leaves the legacy
  // wrapper valid. Registered before registerFunctionAnalyses so this TargetIRAnalysis wins the registration.
  auto &TTIWP = getAnalysis<TargetTransformInfoWrapperPass>();
  auto LpmTTIWPCallback = [&TTIWP](const Function &Fn) {
    TargetTransformInfo TTI = std::move(TTIWP.getTTI(Fn));
    TTIWP.getTTI(Fn);
    return TTI;
  };
  FAM.registerPass([&LpmTTIWPCallback] { return TargetIRAnalysis(LpmTTIWPCallback); });

  PB.registerModuleAnalyses(MAM);
  PB.registerCGSCCAnalyses(CGAM);
  PB.registerFunctionAnalyses(FAM);
  PB.registerLoopAnalyses(LAM);
  PB.crossRegisterProxies(LAM, FAM, CGAM, MAM);

  auto Adaptor = createFunctionToLoopPassAdaptor(
      LICMPass(LicmMssaOptCap, LicmMssaNoAccForPromotionCap, LicmAllowSpeculation), /*UseMemorySSA=*/true);

  PreservedAnalyses PA = Adaptor.run(F, FAM);
  return !PA.areAllPreserved();
}
#else
bool LICMLegacyPassWrapper::runOnFunction(Function &F) {
  // LLVM < 16: Not supported.
  return false;
}
#endif // LLVM_VERSION_MAJOR >= 16

void LICMLegacyPassWrapper::getAnalysisUsage(AnalysisUsage &AU) const {
  // LICM runs on the private FunctionAnalysisManager in runOnFunction, which computes its own analyses (and its
  // adaptor runs LoopSimplify and LCSSA first), so only the legacy analyses runOnFunction reads are required. LICM
  // updates only the private manager's analyses and may change the CFG, e.g. by splitting loop exits, so no legacy
  // analysis is preserved. The legacy LICM pass could declare them preserved because it updated them in place.
  AU.addRequired<TargetLibraryInfoWrapperPass>();
  AU.addRequired<TargetTransformInfoWrapperPass>();
  AU.addUsedIfAvailable<ExternalAAWrapperPass>();
}

char LICMLegacyPassWrapper::ID = 0;
#if LLVM_VERSION_MAJOR >= 16
llvm::Pass *createLegacyWrappedLICMPass() { return new LICMLegacyPassWrapper(); }
llvm::Pass *createLegacyWrappedLICMPass(unsigned LicmMssaOptCap, unsigned LicmMssaNoAccForPromotionCap,
                                        bool LicmAllowSpeculation) {
  return new LICMLegacyPassWrapper(LicmMssaOptCap, LicmMssaNoAccForPromotionCap, LicmAllowSpeculation);
}
#else
llvm::Pass *createLegacyWrappedLICMPass() { return createLICMPass(); }
llvm::Pass *createLegacyWrappedLICMPass(unsigned LicmMssaOptCap, unsigned LicmMssaNoAccForPromotionCap,
                                        bool LicmAllowSpeculation) {
  return createLICMPass(LicmMssaOptCap, LicmMssaNoAccForPromotionCap, LicmAllowSpeculation);
}
#endif
} // namespace IGCLLVM

using namespace IGCLLVM;

#define PASS_FLAG "licm-legacy-wrapped"
#define PASS_DESCRIPTION "Loop Invariant Code Motion LPM Wrapped"
#define PASS_CFG_ONLY false
#define PASS_ANALYSIS false

IGC_INITIALIZE_PASS_BEGIN(LICMLegacyPassWrapper, PASS_FLAG, PASS_DESCRIPTION, PASS_CFG_ONLY, PASS_ANALYSIS)
IGC_INITIALIZE_PASS_DEPENDENCY(TargetLibraryInfoWrapperPass)
IGC_INITIALIZE_PASS_DEPENDENCY(TargetTransformInfoWrapperPass)
IGC_INITIALIZE_PASS_END(LICMLegacyPassWrapper, PASS_FLAG, PASS_DESCRIPTION, PASS_CFG_ONLY, PASS_ANALYSIS)
