/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

//===----------------------------------------------------------------------===//
///
/// New pass manager declarations of GenXCodeGen passes
///
//===----------------------------------------------------------------------===//

#ifndef VC_GENXCODEGEN_GENXCODEGENNEWPM_H
#define VC_GENXCODEGEN_GENXCODEGENNEWPM_H

#include "llvm/IR/PassManager.h"

namespace llvm {
class GenXBackendConfig;
class TargetMachine;
enum class BuiltinFunctionKind;
enum class PatternMatchKind;
} // namespace llvm

namespace vc {
inline llvm::PreservedAnalyses getPreservedAnalyses(bool Changed,
                                                    bool PreservesCFG) {
  if (!Changed)
    return llvm::PreservedAnalyses::all();
  llvm::PreservedAnalyses PA;
  if (PreservesCFG)
    PA.preserveSet<llvm::CFGAnalyses>();
  return PA;
}
} // namespace vc

// Codegen passes must also run on optnone functions, as in the legacy PM.
#define VC_DECLARE_NEWPM_PASS(NAME, IRUNIT)                                    \
  struct NAME##Pass : public llvm::PassInfoMixin<NAME##Pass> {                 \
    llvm::PreservedAnalyses run(llvm::IRUNIT &,                                \
                                llvm::IRUNIT##AnalysisManager &);              \
    static bool isRequired() { return true; }                                  \
  };

// Passes that need only the backend config, not the target.
#define VC_DECLARE_NEWPM_PASS_WITH_BC(NAME, IRUNIT)                            \
  struct NAME##Pass : public llvm::PassInfoMixin<NAME##Pass> {                 \
    const llvm::GenXBackendConfig *BC;                                         \
    explicit NAME##Pass(const llvm::GenXBackendConfig &BC) : BC(&BC) {}        \
    llvm::PreservedAnalyses run(llvm::IRUNIT &,                                \
                                llvm::IRUNIT##AnalysisManager &);              \
    static bool isRequired() { return true; }                                  \
  };

// Passes that need the target machine and the backend config.
#define VC_DECLARE_NEWPM_PASS_WITH_CONFIG(NAME, IRUNIT)                        \
  struct NAME##Pass : public llvm::PassInfoMixin<NAME##Pass> {                 \
    const llvm::TargetMachine *TM;                                             \
    const llvm::GenXBackendConfig *BC;                                         \
    NAME##Pass(const llvm::TargetMachine *TM,                                  \
               const llvm::GenXBackendConfig &BC)                              \
        : TM(TM), BC(&BC) {}                                                   \
    llvm::PreservedAnalyses run(llvm::IRUNIT &,                                \
                                llvm::IRUNIT##AnalysisManager &);              \
    static bool isRequired() { return true; }                                  \
  };

// Passes that run both before and after legalization.
#define VC_DECLARE_NEWPM_PASS_WITH_KIND(NAME, IRUNIT, KIND)                    \
  struct NAME##Pass : public llvm::PassInfoMixin<NAME##Pass> {                 \
    const llvm::TargetMachine *TM;                                             \
    const llvm::GenXBackendConfig *BC;                                         \
    llvm::KIND Kind;                                                           \
    NAME##Pass(const llvm::TargetMachine *TM,                                  \
               const llvm::GenXBackendConfig &BC, llvm::KIND Kind)             \
        : TM(TM), BC(&BC), Kind(Kind) {}                                       \
    llvm::PreservedAnalyses run(llvm::IRUNIT &,                                \
                                llvm::IRUNIT##AnalysisManager &);              \
    static bool isRequired() { return true; }                                  \
  };

VC_DECLARE_NEWPM_PASS(GenXAggregatePseudoLowering, Function)
VC_DECLARE_NEWPM_PASS(GenXCFSimplification, Function)
VC_DECLARE_NEWPM_PASS(GenXDebugLegalization, Function)
VC_DECLARE_NEWPM_PASS(GenXInlineAsmLowering, Function)
VC_DECLARE_NEWPM_PASS(GenXRawSendRipper, Function)
VC_DECLARE_NEWPM_PASS(GenXUnfreeze, Function)
VC_DECLARE_NEWPM_PASS(GenXDetectPointerArg, Module)
VC_DECLARE_NEWPM_PASS(GenXExtractVectorizer, Function)
VC_DECLARE_NEWPM_PASS(GenXGEPLowering, Function)
VC_DECLARE_NEWPM_PASS(GenXLCECalculation, Function)

VC_DECLARE_NEWPM_PASS_WITH_BC(GenXGlobalValueLowering, Module)
VC_DECLARE_NEWPM_PASS_WITH_BC(GenXPromoteArray, Function)
VC_DECLARE_NEWPM_PASS_WITH_BC(GenXStructSplitter, Module)
VC_DECLARE_NEWPM_PASS_WITH_BC(GenXVectorCombiner, Function)
VC_DECLARE_NEWPM_PASS_WITH_BC(GenXStackUsage, Module)

VC_DECLARE_NEWPM_PASS_WITH_CONFIG(GenXFloatControl, Function)
VC_DECLARE_NEWPM_PASS_WITH_CONFIG(GenXPromotePredicate, Function)
VC_DECLARE_NEWPM_PASS_WITH_CONFIG(GenXEmulate, Module)
VC_DECLARE_NEWPM_PASS_WITH_CONFIG(GenXInitBiFConstants, Module)
VC_DECLARE_NEWPM_PASS_WITH_CONFIG(GenXPropagateSurfaceState, Module)
VC_DECLARE_NEWPM_PASS_WITH_CONFIG(GenXBiFPrepare, Module)
VC_DECLARE_NEWPM_PASS_WITH_CONFIG(GenXBFloatLowering, Function)
VC_DECLARE_NEWPM_PASS_WITH_KIND(GenXBuiltinFunctions, Module,
                                BuiltinFunctionKind)
VC_DECLARE_NEWPM_PASS_WITH_CONFIG(GenXLegacyToLscTranslator, Function)
VC_DECLARE_NEWPM_PASS_WITH_CONFIG(GenXLoadStoreLegalization, Function)
VC_DECLARE_NEWPM_PASS_WITH_CONFIG(GenXLoadStoreLowering, Function)
VC_DECLARE_NEWPM_PASS_WITH_CONFIG(GenXLowering, Function)
VC_DECLARE_NEWPM_PASS_WITH_CONFIG(GenXLowerJmpTableSwitch, Function)
VC_DECLARE_NEWPM_PASS_WITH_CONFIG(GenXLscAddrCalcFolding, Function)
VC_DECLARE_NEWPM_PASS_WITH_CONFIG(GenXPrologEpilogInsertion, Function)
VC_DECLARE_NEWPM_PASS_WITH_CONFIG(GenXPromoteStatefulToBindless, Module)
VC_DECLARE_NEWPM_PASS_WITH_CONFIG(GenXPostLegalization, Function)
VC_DECLARE_NEWPM_PASS_WITH_KIND(GenXPatternMatch, Function, PatternMatchKind)
VC_DECLARE_NEWPM_PASS_WITH_CONFIG(GenXSLMResolution, Module)

#undef VC_DECLARE_NEWPM_PASS
#undef VC_DECLARE_NEWPM_PASS_WITH_BC
#undef VC_DECLARE_NEWPM_PASS_WITH_CONFIG
#undef VC_DECLARE_NEWPM_PASS_WITH_KIND

#endif // VC_GENXCODEGEN_GENXCODEGENNEWPM_H
