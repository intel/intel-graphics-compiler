/*========================== begin_copyright_notice ============================

Copyright (C) 2024-2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

// NOTE: NO INCLUDE GUARD DESIRED!

// FunctionGroup analyses. Each NAME is also usable as a pass that computes the
// analysis (rerunning it if it changes the IR) built by CREATE_PASS, and as
// require<NAME>, invalidate<NAME> and print<NAME>.
#ifndef FUNCTION_GROUP_ANALYSIS
#define FUNCTION_GROUP_ANALYSIS(NAME, IMPL, CREATE_PASS)
#endif

FUNCTION_GROUP_ANALYSIS("groupdomtree", DominatorTreeGroupWrapperPass,
                        FunctionGroupRunPass<DominatorTreeGroupWrapperPass>())
FUNCTION_GROUP_ANALYSIS("grouploopinfo", LoopInfoGroupWrapperPass,
                        FunctionGroupRunPass<LoopInfoGroupWrapperPass>())
FUNCTION_GROUP_ANALYSIS(
    "GenXGroupBaling", GenXGroupBaling,
    createFunctionGroupRunPass<GenXGroupBaling>(BalingKind::BK_Legalization,
                                                &GetGTM()->getGenXSubtarget()))
FUNCTION_GROUP_ANALYSIS("GenXNumbering", GenXNumbering,
                        FunctionGroupRunPass<GenXNumbering>())
FUNCTION_GROUP_ANALYSIS("GenXGroupLiveElements", GenXGroupLiveElements,
                        FunctionGroupRunPass<GenXGroupLiveElements>())
FUNCTION_GROUP_ANALYSIS("GenXLiveness", GenXLiveness,
                        FunctionGroupRunPass<GenXLiveness>())
FUNCTION_GROUP_ANALYSIS("GenXLiveRanges", GenXLiveRanges,
                        FunctionGroupRunPass<GenXLiveRanges>())

#undef FUNCTION_GROUP_ANALYSIS

#ifndef MODULE_PASS
#define MODULE_PASS(NAME, CREATE_PASS)
#endif

MODULE_PASS("FunctionGroupLegalization", FunctionGroupLegalizationPass())
MODULE_PASS("GenXGroupBaling<analysis>",
            createFunctionGroupRunPass<GenXGroupBaling>(
                BalingKind::BK_Analysis, &GetGTM()->getGenXSubtarget()))
MODULE_PASS("CMABI", CMABIPass())
MODULE_PASS("CMImpParam", CMImpParamPass())
MODULE_PASS(
    "CMKernelArgOffset",
    CMKernelArgOffsetPass(GetGTM()->getGenXSubtarget().getGRFByteSize(),
                          GetGTM()->getGenXSubtarget().hasEfficient64b(),
                          BC->useBindlessImages()))
MODULE_PASS("GenXPacketize", GenXPacketizePass())
MODULE_PASS("GenXBIFFlagCtrlResolution", GenXBIFFlagCtrlResolutionPass())
MODULE_PASS(
    "GenXBTIAssignment",
    GenXBTIAssignmentPass(BC->getResult(),
                          GetGTM()->getGenXSubtarget().hasEfficient64b()))

MODULE_PASS("GenXImportOCLBiF", GenXImportOCLBiFPass())
MODULE_PASS("GenXLegalizeGVLoadUses", GenXLegalizeGVLoadUsesPass())
MODULE_PASS("GenXLinkageCorruptor", GenXLinkageCorruptorPass(BC->getResult()))
MODULE_PASS("GenXPrintfLegalization", GenXPrintfLegalizationPass())
MODULE_PASS("GenXPrintfPhiClonning", GenXPrintfPhiClonningPass())
MODULE_PASS("GenXPrintfResolution", GenXPrintfResolutionPass(GetTM()))
MODULE_PASS("GenXTrampolineInsertion",
            GenXTrampolineInsertionPass(BC->getResult()))
MODULE_PASS("GenXTranslateSPIRVBuiltins",
            GenXTranslateSPIRVBuiltinsPass(BC->getResult()))
MODULE_PASS("GenXCloneIndirectFunctions",
            GenXCloneIndirectFunctionsPass(BC->getResult()))
MODULE_PASS("GenXVerify", GenXVerifyPass())
MODULE_PASS("GenXDetectPointerArg", GenXDetectPointerArgPass())
MODULE_PASS("GenXEmulate", GenXEmulatePass(GetTM(), *BC))
MODULE_PASS("GenXInitBiFConstants", GenXInitBiFConstantsPass(GetTM(), *BC))
MODULE_PASS("GenXPropagateSurfaceState",
            GenXPropagateSurfaceStatePass(GetTM(), *BC))
MODULE_PASS("GenXBiFPrepare", GenXBiFPreparePass(GetTM(), *BC))
MODULE_PASS("GenXGlobalValueLowering", GenXGlobalValueLoweringPass(*BC))
MODULE_PASS("GenXStructSplitter", GenXStructSplitterPass(*BC))
MODULE_PASS("GenXBuiltinFunctions",
            GenXBuiltinFunctionsPass(GetTM(), *BC,
                                     BuiltinFunctionKind::PostLegalization))
MODULE_PASS("GenXBuiltinFunctions<pre-legalization>",
            GenXBuiltinFunctionsPass(GetTM(), *BC,
                                     BuiltinFunctionKind::PreLegalization))
MODULE_PASS("GenXPromoteStatefulToBindless",
            GenXPromoteStatefulToBindlessPass(GetTM(), *BC))
MODULE_PASS("GenXStackUsage", GenXStackUsagePass(*BC))
MODULE_PASS("GenXSLMResolution", GenXSLMResolutionPass(GetTM(), *BC))

#undef MODULE_PASS

#ifndef FUNCTION_PASS
#define FUNCTION_PASS(NAME, CREATE_PASS)
#endif

FUNCTION_PASS("GenXSimplify", GenXSimplifyPass())
FUNCTION_PASS("GenXStatePointerFence", GenXStatePointerFencePass())
FUNCTION_PASS("CMLowerVLoadVStore", CMLowerVLoadVStorePass())
FUNCTION_PASS("GenXTypeLegalization", GenXTypeLegalizationPass())
FUNCTION_PASS("GenXTranslateIntrinsics", GenXTranslateIntrinsicsPass())
FUNCTION_PASS("GenXLowerAggrCopies", GenXLowerAggrCopiesPass())
FUNCTION_PASS("GenXRegionCollapsing", GenXRegionCollapsingPass(GetTM()))
FUNCTION_PASS("GenXAggregatePseudoLowering", GenXAggregatePseudoLoweringPass())
FUNCTION_PASS("GenXCFSimplification", GenXCFSimplificationPass())
FUNCTION_PASS("GenXDebugLegalization", GenXDebugLegalizationPass())
FUNCTION_PASS("GenXInlineAsmLowering", GenXInlineAsmLoweringPass())
FUNCTION_PASS("GenXRawSendRipper", GenXRawSendRipperPass())
FUNCTION_PASS("GenXUnfreeze", GenXUnfreezePass())
FUNCTION_PASS("GenXExtractVectorizer", GenXExtractVectorizerPass())
FUNCTION_PASS("GenXGEPLowering", GenXGEPLoweringPass())
FUNCTION_PASS("GenXLCECalculation", GenXLCECalculationPass())
FUNCTION_PASS("GenXPostLegalization", GenXPostLegalizationPass(GetTM(), *BC))
FUNCTION_PASS("GenXPatternMatch",
              GenXPatternMatchPass(GetTM(), *BC,
                                   PatternMatchKind::PreLegalization))
FUNCTION_PASS("GenXPatternMatch<post-legalization>",
              GenXPatternMatchPass(GetTM(), *BC,
                                   PatternMatchKind::PostLegalization))
FUNCTION_PASS("GenXFloatControl", GenXFloatControlPass(GetTM(), *BC))
FUNCTION_PASS("GenXPromotePredicate", GenXPromotePredicatePass(GetTM(), *BC))
FUNCTION_PASS("GenXPromoteArray", GenXPromoteArrayPass(*BC))
FUNCTION_PASS("GenXVectorCombiner", GenXVectorCombinerPass(*BC))
FUNCTION_PASS("GenXBFloatLowering", GenXBFloatLoweringPass(GetTM(), *BC))
FUNCTION_PASS("GenXLegacyToLscTranslator",
              GenXLegacyToLscTranslatorPass(GetTM(), *BC))
FUNCTION_PASS("GenXLoadStoreLegalization",
              GenXLoadStoreLegalizationPass(GetTM(), *BC))
FUNCTION_PASS("GenXLoadStoreLowering", GenXLoadStoreLoweringPass(GetTM(), *BC))
FUNCTION_PASS("GenXLowering", GenXLoweringPass(GetTM(), *BC))
FUNCTION_PASS("GenXLowerJmpTableSwitch",
              GenXLowerJmpTableSwitchPass(GetTM(), *BC))
FUNCTION_PASS("GenXLscAddrCalcFolding",
              GenXLscAddrCalcFoldingPass(GetTM(), *BC))
FUNCTION_PASS("GenXPrologEpilogInsertion",
              GenXPrologEpilogInsertionPass(GetTM(), *BC))

#undef FUNCTION_PASS
