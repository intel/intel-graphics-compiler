/*========================== begin_copyright_notice ============================

Copyright (C) 2020-2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#include "vc/Support/BackendConfig.h"

#include "IGC/common/StringMacros.hpp"

#include <llvm/ADT/StringMap.h>
#include <llvm/ADT/StringSwitch.h>
#include <llvm/Support/Allocator.h>
#include <llvm/Support/CommandLine.h>
#include <llvm/Support/StringSaver.h>

#include <string>

#define DEBUG_TYPE "GenXBackendConfig"

using namespace llvm;

//===----------------------------------------------------------------------===//
//
// All options that can control backend behavior should be here.
//
//===----------------------------------------------------------------------===//

static cl::opt<bool> GenerateDebugInfoOpt(
    "vc-emit-debug-info", cl::Hidden,
    cl::desc("Generate DWARF debug info for each compiled kernel"));

static cl::opt<bool> EmitDebuggableKernelsOpt(
    "vc-emit-debuggable-kernels", cl::Hidden,
    cl::desc("Emit kernels suitable for interaction with the debugger"));

static cl::opt<bool> DumpRegAllocOpt(
    "genx-dump-regalloc", cl::Hidden,
    cl::desc(
        "Enable dumping of GenX liveness and register allocation to a file."));

static cl::opt<unsigned> StackMemSizeOpt("stack-mem-size",
                                         cl::desc("Available space for stack"));

static cl::opt<bool>
    EnableAsmDumpsOpt("genx-enable-asm-dumps",
                      cl::desc("Enable finalizer assembly dumps"));
static cl::opt<bool>
    EnableDebugInfoDumpOpt("vc-enable-dbginfo-dumps",
                           cl::desc("Enable debug information-related dumps"));
static cl::opt<std::string> DebugInfoDumpsNameOverrideOpt(
    "vc-dbginfo-dumps-name-override",
    cl::desc("Override for 'suffix' part of debug info dump name"));

static cl::opt<std::string>
    VCBuiltinsBiFPath("vc-builtins-bif-path",
                      cl::desc("full name (with path) of a BiF file with "
                               "precompiled builtin functions"),
                      cl::init(""));

static cl::opt<std::string>
    VCSPIRVBuiltinsBiFPath("vc-spirv-builtins-bif-path",
                           cl::desc("full name (with path) of a BiF file with "
                                    "precompiled SPIR-V builtins"),
                           cl::init(""));

static cl::opt<std::string>
    VCPrintfBiFPath("vc-printf-bif-path",
                    cl::desc("full name (with path) of a BiF file with "
                             "precompiled printf implementation"),
                    cl::init(""));

static cl::opt<bool> LocalizeLRsForAccUsageOpt(
    "vc-acc-split", cl::Hidden,
    cl::desc("Localize arithmetic chain to reduce accumulator usages"));

static cl::opt<bool>
    DisableLRCoalescingOpt("vc-disable-coalescing", cl::Hidden,
                           cl::desc("disable coalescing of live ranges"));

static cl::opt<bool>
    DisableExtraCoalescingOpt("vc-disable-extra-coalescing", cl::Hidden,
                              cl::desc("disable extrac coalescing"));

static cl::opt<bool> DisableNonOverlappingRegionOptOpt(
    "vc-disable-non-overlapping-region-opt", cl::Hidden,
    cl::desc("Disable non-overlapping region optimization"));

static cl::opt<bool>
    DisableIndvarsOptOpt("vc-disable-indvars-opt", cl::Hidden,
                         cl::desc("Disable induction variable optimization"));

static cl::opt<unsigned>
    StatelessPrivateMemSizeOpt("dbgonly-enforce-privmem-stateless",
                               cl::desc("Enforce stateless privmem size"));

static cl::opt<FunctionControl> FunctionControlOpt(
    "vc-function-control", cl::desc("Force special calls (see supported enum)"),
    cl::values(clEnumValN(FunctionControl::Default, "default", "Default"),
               clEnumValN(FunctionControl::StackCall, "stackcall",
                          "Stackcall")));

static cl::opt<unsigned> GRFSizeOpt("vc-grf-size", cl::desc("Set GRF size"));

static cl::opt<bool> AutoLargeGRFOpt(
    "vc-auto-large-grf",
    cl::desc("Use compiler heuristics to determine number of GRF"));

static cl::opt<bool> UseBindlessBuffersOpt("vc-use-bindless-buffers",
                                           cl::desc("Use bindless buffers"));

static cl::opt<bool> UseBindlessImagesOpt("vc-use-bindless-images",
                                          cl::desc("Use bindless images"));

static cl::opt<bool> EnablePreemptionOpt("vc-enable-preemption",
                                         cl::desc("Enable preemption"));

static cl::opt<bool> SaveStackCallLinkageOpt(
    "save-stack-call-linkage", cl::Hidden,
    cl::desc("Do not override stack calls linkage as internal"));

static cl::opt<bool> UsePlain2DImagesOpt(
    "vc-use-plain-2d-images", cl::Hidden,
    cl::desc("Treat \"image2d_t\" annotation as non-media image"));

static cl::opt<bool>
    L3FlushForGlobalOpt("vc-flush-l3-for-global", cl::Hidden,
                        cl::desc("Enable flushing L3 cache for globals"));

static cl::opt<bool> GPUFenceScopeOnSingleTileGPUsOpt(
    "vc-gpu-scope-fence-on-single-tile", cl::Hidden,
    cl::desc("Allow the use of \"GPU\" fence scope on single-tile GPUs."));

static cl::opt<bool> DirectCallsOnlyOpt(
    "direct-calls-only", cl::Hidden,
    cl::desc(
        "Generate code under the assumption all unknown calls are direct"));

static cl::opt<unsigned> VCLoopUnrollThreshold(
    "vc-loop-unroll-threshold", cl::Hidden,
    cl::desc("Threshold value for LLVM loop unroll pass"));

static cl::opt<bool> VCIgnoreLoopUnrollThresholdOnPragma(
    "vc-ignore-loop-unroll-threshold-on-pragma", cl::Hidden,
    cl::desc("Ignore threshold value for LLVM loop unroll pass when pragma is "
             "used"));

static cl::opt<unsigned> InteropSubgroupSizeOpt(
    "vc-interop-subgroup-size", cl::Hidden,
    cl::desc("Set subgroup size used for cross-module calls"));

// This checker/fixup pass is only necessary until all the passes
// that break vload semantics by moving its user across vstore are fixed.
static cl::opt<bool>
    CheckGVClobberingOpt("check-gv-clobbering", cl::Hidden,
                         cl::desc("Find, report and fixup clobbered GV load "
                                  "users before coalescing happened."));

static cl::opt<unsigned> DepressurizerGRFThresholdOpt(
    "depressurizer-grf-threshold", cl::Hidden,
    cl::desc("Threshold for GRF pressure reduction"));
static cl::opt<unsigned> DepressurizerFlagGRFToleranceOpt(
    "depressurizer-flag-grf-tolerance", cl::Hidden,
    cl::desc("Threshold for disabling flag pressure reduction"));

//===----------------------------------------------------------------------===//
//
// Tuning/debug knobs consolidated here from individual pass files. Kept as
// cl::opt<> only so single-shot standalone tools
// (cm-opt/vcb/CMCL translator, which parse their own process argv once via
// cl::ParseCommandLineOptions) can still set them. vc::Compile() builds its
// config with applyLLVMOptions() instead. All passes read the resulting value
// via GenXBackendConfig, never these cl::opt objects directly.
//
//===----------------------------------------------------------------------===//
static cl::opt<bool> ConvertAfterWholeRegionOpt(
    "convert-after-whole", cl::init(true), cl::Hidden,
    cl::desc("Convert addrs after whole region conversion attempt"));
static cl::opt<unsigned>
    LimitGenXArgIndirectionOpt("limit-genx-arg-indirection",
                               cl::init(std::numeric_limits<unsigned>::max()),
                               cl::Hidden,
                               cl::desc("Limit GenX argument indirection."));
static cl::opt<bool>
    EnableGenXBFloatLoweringOpt("enable-genx-bfloat-lowering", cl::init(true),
                                cl::Hidden,
                                cl::desc("Enable GenX bfloat lowering."));
static cl::list<std::string>
    FinalizerOptsOpt("finalizer-opts", cl::Hidden, cl::ZeroOrMore,
                     cl::desc("Additional options for finalizer."));
static cl::opt<std::string> AsmNameOptOpt(
    "asm-name", cl::Hidden,
    cl::desc("Output assembly code to this file during compilation."));
static cl::opt<bool>
    ReverseKernelsOpt("reverse-kernels", cl::Hidden,
                      cl::desc("Emit the kernel asm name in reversed order (if "
                               "user asm name presented)."));
static cl::opt<bool> PrintFinalizerOptionsOpt(
    "cg-print-finalizer-args", cl::Hidden,
    cl::desc("Prints options used to invoke finalizer"));
static cl::opt<bool> SkipNoWidenOpt("skip-widen", cl::Hidden,
                                    cl::desc("Do new emit NoWiden hint"));
static cl::opt<bool>
    DisableNoMaskWAOpt("vc-cg-disable-no-mask-wa", cl::Hidden,
                       cl::desc("do not apply noMask WA (fusedEU)"));
static cl::opt<bool>
    OptDisableVisaLOCOpt("vc-cg-disable-visa-loc", cl::Hidden,
                         cl::desc("do not emit LOC and FILE instructions"));
static cl::opt<unsigned> GenXShowCoalesceFailThresholdOpt(
    "genx-show-coalesce-fail-threshold",
    cl::init(std::numeric_limits<unsigned>::max()), cl::Hidden,
    cl::desc("GenX size threshold (bytes) for showing coalesce fails."));
static cl::opt<bool> GenXCoalescingLessCopiesOpt(
    "genx-coalescing-less-copies", cl::init(true), cl::Hidden,
    cl::desc(
        "GenX Coalescing will try to emit less copies on coalescing failures"));
static cl::opt<bool>
    DbgOptValidationEnableOpt("vc-dbginfo-enable-validation", cl::Hidden,
                              cl::desc("same as IGC_DebugInfoValidation"));
static cl::opt<bool>
    DbgOptZeBinCompatibleOpt("vc-experimental-dbg-info-zebin-compatible",
                             cl::Hidden,
                             cl::desc("same as IGC_ZeBinCompatibleDebugging"));
static cl::opt<std::string> DbgOptVisaTransformInfoPathOpt(
    "vc-dump-module-to-visa-transform-info-path", cl::Hidden,
    cl::desc("filename into which MVTI is dumped"));
static cl::opt<unsigned> LimitGenXDepressurizerOpt(
    "limit-genx-depressurizer", cl::init(std::numeric_limits<unsigned>::max()),
    cl::Hidden, cl::desc("Limit GenX depressurizer."));
static cl::opt<bool>
    EnableLdStLoweringOpt("enable-ldst-lowering", cl::init(true), cl::Hidden,
                          cl::desc("Enable Load-Store lowering pass"));
static cl::opt<bool>
    EnableGenXByteWideningOpt("enable-genx-byte-widening", cl::init(true),
                              cl::Hidden,
                              cl::desc("Enable GenX byte widening."));
static cl::opt<bool>
    NoJumpTablesOpt("no-jump-tables", cl::Hidden,
                    cl::desc("Disable switch to jump table lowening"));
static cl::opt<bool> EnableMadMatcherOpt("enable-mad", cl::init(true),
                                         cl::Hidden,
                                         cl::desc("Enable mad matching."));
static cl::opt<bool>
    EnableMinMaxMatcherOpt("enable-minmax", cl::init(true), cl::Hidden,
                           cl::desc("Enable min/max matching."));
static cl::opt<bool> EnableAdd3MatcherOpt(IGC_STRDEBUG("enable-add3"),
                                          cl::init(true), cl::Hidden,
                                          cl::desc("Enable add3 matching."));
static cl::opt<bool> EnableBfnMatcherOpt("enable-bfn", cl::init(true),
                                         cl::Hidden,
                                         cl::desc("Enable bfn matching."));
static cl::opt<bool> EnablePredRegionLoweringOpt(
    "vc-lower-predregion", cl::init(true), cl::Hidden,
    cl::desc("enables GenXPredRegionLowering pass"));
static cl::opt<unsigned> ArgRegSizeInGRFsOpt(
    "vc-arg-reg-size", cl::Hidden,
    cl::desc("Set max ARG size in registers to use for arguments passing"));
static cl::opt<unsigned> RetRegSizeInGRFsOpt(
    "vc-ret-reg-size", cl::Hidden,
    cl::desc("Set max RET size in registers to use for return value passing"));
static cl::opt<std::size_t> PromoteArraySingleAllocaLimitOpt(
    "vc-promote-array-single-alloca-limit", cl::Hidden,
    cl::desc("max size of a sindle promoted alloca in bytes"));
static cl::opt<std::size_t> PromoteArrayTotalAllocaLimitOpt(
    "vc-promote-array-total-alloca-limit", cl::Hidden,
    cl::desc("max total size of promoted allocas in bytes"));
static cl::opt<bool>
    SimdCFRMLoopMaskOpt("simdcf-rm-loop-mask", cl::Hidden,
                        cl::desc("Replace rm-mask for loop-pattern"));
static cl::opt<bool> SimdCFSkipSearchPredsOpt(
    "simdcf-skip-search-preds", cl::Hidden,
    cl::desc("Do not additionally search predicates for apply"));
static cl::opt<bool> PerformStackAnalysisOpt(
    "stack-analysis", cl::init(true), cl::Hidden,
    cl::desc("Perform static stack analysis to generate warning in case of "
             "stack overflow"));
static cl::opt<bool> PerformStructSplittingOpt(
    "vc-struct-splitting", cl::init(true), cl::Hidden,
    cl::desc(
        "Performs splitting complicate-constucted structs to plain structs."));
static cl::opt<std::string>
    FGDumpsPrefixOpt("vc-fg-dump-prefix", cl::Hidden,
                     cl::desc("prefix to use for FG dumps"));
static cl::opt<bool> SkipOCLRuntimeInfoOpt(
    "vc-skip-ocl-runtime-info", cl::Hidden,
    cl::desc("skip GenXOCLRuntimeInfo in addPassesToEmitFile for llc tests"));
static cl::opt<bool> EmitVLoadStoreOpt(
    "genx-emit-vldst", cl::init(true), cl::Hidden,
    cl::desc("Emit load/store intrinsic calls for pass-by-ref arguments"));
static cl::opt<bool> PeelLoopsDpasNullAccOpt(
    "vc-peel-loops-dpas-null-acc", cl::init(true), cl::Hidden,
    cl::desc("Peel first iteration of a loop with dpas instructions, when dpas "
             "accumulator operand is zero-initialized"));
static cl::opt<unsigned> PeelLoopDpasNullAccMaxBlocksOpt(
    "vc-peel-loops-dpas-null-acc-max-blocks", cl::init(16), cl::Hidden,
    cl::desc("Max number of a loop basic blocks to peel, when the loop has "
             "dpas instructions with zero-initialized accumulator operand"));
static cl::opt<unsigned> PeelLoopDpasNullAccMaxInstrOpt(
    "vc-peel-loops-dpas-null-acc-max-instr", cl::init(192), cl::Hidden,
    cl::desc("Max number of a loop instructions to peel, when the loop has "
             "dpas instructions with zero-initialized accumulator operand"));
static cl::opt<unsigned> PeelLoopDpasNullAccMinOpt(
    "vc-peel-loops-dpas-null-acc-min-dpas-instr", cl::init(4), cl::Hidden,
    cl::desc("Minimal number of dpas instructions with zero-initialized "
             "accumulator operand to peel the loop with first iteration"));
static cl::opt<bool>
    EnableGenXVectorCombinerOpt("enable-Vector-Combiner-pass", cl::init(true),
                                cl::Hidden,
                                cl::desc("Enable Vector Combiner pass"));
static cl::opt<unsigned>
    LimitGenXExtraCoalescingOpt("limit-genx-extra-coalescing",
                                cl::init(std::numeric_limits<unsigned>::max()),
                                cl::Hidden,
                                cl::desc("Limit GenX extra coalescing."));
static cl::opt<unsigned> ArithChainLengthThresholdOpt(
    "acc-split-arith-length", cl::init(4), cl::Hidden,
    cl::desc("Arithmetic chain length to localize for accumulator usage"));
static cl::opt<bool> BTIAssignmentEfficient64bOpt(
    "vc-bti-assignment-efficient64b", cl::Hidden,
    cl::desc("Should be used only in llvm opt to enable 64-bit addressing"));
static cl::opt<bool> EnforceBTIZeroReservationOpt(
    "vc-reserve-bti-zero", cl::Hidden,
    cl::desc("do not assign BTI index to zero (for testing purposes)"));
static cl::opt<bool> EnableCloneIndirectFunctionsOpt(
    "vc-enable-clone-indirect-functions", cl::init(true), cl::Hidden,
    cl::desc("Enable/disable GenXCloneIndirectFunctions"));
static cl::opt<bool> EnableTrampolineInsertionOpt(
    "vc-enable-trampoline-insertion", cl::Hidden,
    cl::desc("Enable/disable GenXTrampolineInsertion"));

//===----------------------------------------------------------------------===//
//
// Backend config related stuff.
//
//===----------------------------------------------------------------------===//
char GenXBackendConfig::ID = 0;

template <typename DstT, typename OptT>
static void enforceOptionIfSpecified(DstT &Opt, OptT &OptValue) {
  if (OptValue.getNumOccurrences())
    Opt = OptValue;
}

// Applies the options in the tables below, shared with applyLLVMOptions().
static void enforceTableOptions(GenXBackendOptions &Opts);

void GenXBackendOptions::enforceLLVMOptions() {
  enforceOptionIfSpecified(FCtrl, FunctionControlOpt);
  enforceTableOptions(*this);
  enforceTuningLLVMOptions();
}

//===----------------------------------------------------------------------===//
//
// applyLLVMOptions(): populates a GenXBackendOptions instance directly from a
// per-compile "LLVM-style" options string, without touching any process-wide
// cl::opt<> storage. This is what the vc::Compile() path uses;
// enforceLLVMOptions() above (reading live,
// process-global cl::opt<> values set once via a tool's own main()) remains
// for single-shot standalone tools (cm-opt, vcb, CMCL translator) where a
// single process-wide command line is the natural fit.
//
//===----------------------------------------------------------------------===//

namespace {
template <typename FieldT, typename ValT> struct OptDesc {
  cl::opt<ValT> *Opt;
  FieldT GenXBackendOptions::*Field;
};
using BoolOptDesc = OptDesc<bool, bool>;
using UIntOptDesc = OptDesc<unsigned, unsigned>;
using OptUIntOptDesc = OptDesc<std::optional<unsigned>, unsigned>;
using SizeOptDesc = OptDesc<std::optional<std::size_t>, std::size_t>;
using StrOptDesc = OptDesc<std::string, std::string>;
} // namespace

// Options that GenXBackendOptions had before the pass knobs moved here.
static const BoolOptDesc LegacyBoolOpts[] = {
    {&GenerateDebugInfoOpt, &GenXBackendOptions::DebuggabilityEmitDWARF},
    {&EmitDebuggableKernelsOpt,
     &GenXBackendOptions::DebuggabilityEmitDebuggableKernels},
    {&DumpRegAllocOpt, &GenXBackendOptions::DumpRegAlloc},
    {&EnableAsmDumpsOpt, &GenXBackendOptions::EnableAsmDumps},
    {&EnableDebugInfoDumpOpt, &GenXBackendOptions::EnableDebugInfoDumps},
    {&LocalizeLRsForAccUsageOpt, &GenXBackendOptions::LocalizeLRsForAccUsage},
    {&DisableLRCoalescingOpt, &GenXBackendOptions::DisableLiveRangesCoalescing},
    {&DisableExtraCoalescingOpt, &GenXBackendOptions::DisableExtraCoalescing},
    {&DisableNonOverlappingRegionOptOpt,
     &GenXBackendOptions::DisableNonOverlappingRegionOpt},
    {&DisableIndvarsOptOpt, &GenXBackendOptions::DisableIndvarsOpt},
    {&AutoLargeGRFOpt, &GenXBackendOptions::AutoLargeGRF},
    {&UseBindlessBuffersOpt, &GenXBackendOptions::UseBindlessBuffers},
    {&UseBindlessImagesOpt, &GenXBackendOptions::UseBindlessImages},
    {&EnablePreemptionOpt, &GenXBackendOptions::EnablePreemption},
    {&SaveStackCallLinkageOpt, &GenXBackendOptions::SaveStackCallLinkage},
    {&UsePlain2DImagesOpt, &GenXBackendOptions::UsePlain2DImages},
    {&L3FlushForGlobalOpt, &GenXBackendOptions::L3FlushForGlobal},
    {&GPUFenceScopeOnSingleTileGPUsOpt,
     &GenXBackendOptions::GPUFenceScopeOnSingleTileGPUs},
    {&DirectCallsOnlyOpt, &GenXBackendOptions::DirectCallsOnly},
    {&VCIgnoreLoopUnrollThresholdOnPragma,
     &GenXBackendOptions::IgnoreLoopUnrollThresholdOnPragma},
    {&CheckGVClobberingOpt, &GenXBackendOptions::CheckGVClobbering},
};

// Tuning/debug knobs moved here from the pass files.
static const BoolOptDesc BoolOpts[] = {
    {&ConvertAfterWholeRegionOpt, &GenXBackendOptions::ConvertAfterWholeRegion},
    {&EnableGenXBFloatLoweringOpt,
     &GenXBackendOptions::EnableGenXBFloatLowering},
    {&ReverseKernelsOpt, &GenXBackendOptions::ReverseKernels},
    {&PrintFinalizerOptionsOpt, &GenXBackendOptions::PrintFinalizerOptions},
    {&SkipNoWidenOpt, &GenXBackendOptions::SkipNoWiden},
    {&DisableNoMaskWAOpt, &GenXBackendOptions::DisableNoMaskWA},
    {&OptDisableVisaLOCOpt, &GenXBackendOptions::OptDisableVisaLOC},
    {&GenXCoalescingLessCopiesOpt,
     &GenXBackendOptions::GenXCoalescingLessCopies},
    {&DbgOptValidationEnableOpt, &GenXBackendOptions::DbgOptValidationEnable},
    {&DbgOptZeBinCompatibleOpt, &GenXBackendOptions::DbgOptZeBinCompatible},
    {&EnableLdStLoweringOpt, &GenXBackendOptions::EnableLdStLowering},
    {&EnableGenXByteWideningOpt, &GenXBackendOptions::EnableGenXByteWidening},
    {&NoJumpTablesOpt, &GenXBackendOptions::NoJumpTables},
    {&EnableMadMatcherOpt, &GenXBackendOptions::EnableMadMatcher},
    {&EnableMinMaxMatcherOpt, &GenXBackendOptions::EnableMinMaxMatcher},
    {&EnableAdd3MatcherOpt, &GenXBackendOptions::EnableAdd3Matcher},
    {&EnableBfnMatcherOpt, &GenXBackendOptions::EnableBfnMatcher},
    {&EnablePredRegionLoweringOpt,
     &GenXBackendOptions::EnablePredRegionLowering},
    {&SimdCFRMLoopMaskOpt, &GenXBackendOptions::SimdCFRMLoopMask},
    {&SimdCFSkipSearchPredsOpt, &GenXBackendOptions::SimdCFSkipSearchPreds},
    {&PerformStackAnalysisOpt, &GenXBackendOptions::PerformStackAnalysis},
    {&PerformStructSplittingOpt, &GenXBackendOptions::PerformStructSplitting},
    {&SkipOCLRuntimeInfoOpt, &GenXBackendOptions::SkipOCLRuntimeInfo},
    {&EmitVLoadStoreOpt, &GenXBackendOptions::EmitVLoadStore},
    {&PeelLoopsDpasNullAccOpt, &GenXBackendOptions::PeelLoopsDpasNullAcc},
    {&EnableGenXVectorCombinerOpt,
     &GenXBackendOptions::EnableGenXVectorCombiner},
    {&BTIAssignmentEfficient64bOpt,
     &GenXBackendOptions::BTIAssignmentEfficient64b},
    {&EnforceBTIZeroReservationOpt,
     &GenXBackendOptions::EnforceBTIZeroReservation},
    {&EnableCloneIndirectFunctionsOpt,
     &GenXBackendOptions::EnableCloneIndirectFunctions},
    {&EnableTrampolineInsertionOpt,
     &GenXBackendOptions::EnableTrampolineInsertion},
};

static const UIntOptDesc LegacyUIntOpts[] = {
    {&StackMemSizeOpt, &GenXBackendOptions::StackSurfaceMaxSize},
    {&StatelessPrivateMemSizeOpt, &GenXBackendOptions::StatelessPrivateMemSize},
    {&GRFSizeOpt, &GenXBackendOptions::GRFSize},
    {&VCLoopUnrollThreshold, &GenXBackendOptions::LoopUnrollThreshold},
    {&InteropSubgroupSizeOpt, &GenXBackendOptions::InteropSubgroupSize},
    {&DepressurizerGRFThresholdOpt,
     &GenXBackendOptions::DepressurizerGRFThreshold},
    {&DepressurizerFlagGRFToleranceOpt,
     &GenXBackendOptions::DepressurizerFlagGRFTolerance},
};

static const UIntOptDesc UIntOpts[] = {
    {&LimitGenXArgIndirectionOpt, &GenXBackendOptions::LimitGenXArgIndirection},
    {&GenXShowCoalesceFailThresholdOpt,
     &GenXBackendOptions::GenXShowCoalesceFailThreshold},
    {&LimitGenXDepressurizerOpt, &GenXBackendOptions::LimitGenXDepressurizer},
    {&PeelLoopDpasNullAccMaxBlocksOpt,
     &GenXBackendOptions::PeelLoopDpasNullAccMaxBlocks},
    {&PeelLoopDpasNullAccMaxInstrOpt,
     &GenXBackendOptions::PeelLoopDpasNullAccMaxInstr},
    {&PeelLoopDpasNullAccMinOpt, &GenXBackendOptions::PeelLoopDpasNullAccMin},
    {&LimitGenXExtraCoalescingOpt,
     &GenXBackendOptions::LimitGenXExtraCoalescing},
    {&ArithChainLengthThresholdOpt,
     &GenXBackendOptions::ArithChainLengthThreshold},
};

static const OptUIntOptDesc OptUIntOpts[] = {
    {&ArgRegSizeInGRFsOpt, &GenXBackendOptions::ArgRegSizeInGRFs},
    {&RetRegSizeInGRFsOpt, &GenXBackendOptions::RetRegSizeInGRFs},
};

static const SizeOptDesc SizeOpts[] = {
    {&PromoteArraySingleAllocaLimitOpt,
     &GenXBackendOptions::PromoteArraySingleAllocaLimit},
    {&PromoteArrayTotalAllocaLimitOpt,
     &GenXBackendOptions::PromoteArrayTotalAllocaLimit},
};

static const StrOptDesc LegacyStrOpts[] = {
    {&DebugInfoDumpsNameOverrideOpt,
     &GenXBackendOptions::DebugInfoDumpsNameOverride},
};

static const StrOptDesc StrOpts[] = {
    {&AsmNameOptOpt, &GenXBackendOptions::AsmNameOpt},
    {&DbgOptVisaTransformInfoPathOpt,
     &GenXBackendOptions::DbgOptVisaTransformInfoPath},
    {&FGDumpsPrefixOpt, &GenXBackendOptions::FGDumpsPrefix},
};

// Applies each table option that was set on the process command line. Used by
// enforceLLVMOptions() for standalone tools (cm-opt, vcb, CMCL translator)
// that parse their argv into the cl::opt objects; vc::Compile() uses
// applyLLVMOptions() instead.
template <typename DescT, std::size_t N>
static void enforceOptsFromTable(GenXBackendOptions &Opts,
                                 const DescT (&Table)[N]) {
  for (const auto &Desc : Table)
    if (Desc.Opt->getNumOccurrences())
      Opts.*Desc.Field = Desc.Opt->getValue();
}

static void enforceTableOptions(GenXBackendOptions &Opts) {
  enforceOptsFromTable(Opts, LegacyBoolOpts);
  enforceOptsFromTable(Opts, LegacyUIntOpts);
  enforceOptsFromTable(Opts, LegacyStrOpts);
}

void GenXBackendOptions::enforceTuningLLVMOptions() {
  enforceOptsFromTable(*this, BoolOpts);
  enforceOptsFromTable(*this, UIntOpts);
  enforceOptsFromTable(*this, OptUIntOpts);
  enforceOptsFromTable(*this, SizeOpts);
  enforceOptsFromTable(*this, StrOpts);
  // finalizer-opts is a cl::list<std::string>, handled specially (not via the
  // tables above) both here and in applyLLVMOptions().
  if (FinalizerOptsOpt.getNumOccurrences())
    llvm::append_range(FinalizerOpts, FinalizerOptsOpt);
}

// Same spellings as cl::parser<bool>; std::nullopt for an invalid value.
static std::optional<bool> parseBoolArgValue(StringRef Val) {
  if (Val.empty() || Val == "1" || Val == "true" || Val == "TRUE" ||
      Val == "True")
    return true;
  if (Val == "0" || Val == "false" || Val == "FALSE" || Val == "False")
    return false;
  return std::nullopt;
}

// Splits a single tokenized arg like "-name=value"/"--name=value" into its
// name (dashes stripped) and optional value; returns false if it isn't an
// option-like token at all.
static bool splitOptionToken(StringRef Tok, StringRef &Name, StringRef &Val,
                             bool &HasVal) {
  if (!Tok.consume_front("--") && !Tok.consume_front("-"))
    return false;
  if (Tok.empty())
    return false;
  HasVal = Tok.contains('=');
  std::tie(Name, Val) = Tok.split('=');
  return true;
}

void GenXBackendOptions::applyLLVMOptions(StringRef Args) {
  BumpPtrAllocator Alloc;
  StringSaver Saver{Alloc};
  SmallVector<const char *, 8> Argv;
  cl::TokenizeGNUCommandLine(Args, Saver, Argv);
  // Expand @file response files as cl::ParseCommandLineOptions does: with the
  // same tokenizer, and parsing nothing if the expansion fails.
#ifdef _WIN32
  cl::TokenizerCallback RspTokenizer = cl::TokenizeWindowsCommandLine;
#else
  cl::TokenizerCallback RspTokenizer = cl::TokenizeGNUCommandLine;
#endif
#if LLVM_VERSION_MAJOR >= 16
  // cl::ParseCommandLineOptions has already reported any expansion error.
  if (Error Err =
          cl::ExpansionContext(Alloc, RspTokenizer).expandResponseFiles(Argv)) {
    consumeError(std::move(Err));
    return;
  }
#else
  if (!cl::ExpandResponseFiles(Saver, RspTokenizer, Argv))
    return;
#endif
  const auto &Registered = cl::getRegisteredOptions();

  for (std::size_t I = 0; I < Argv.size(); ++I) {
    StringRef Name, Val;
    bool HasVal = false;
    if (!splitOptionToken(Argv[I], Name, Val, HasVal))
      continue;
    // Like cl::ParseCommandLineOptions, a non-boolean option without "="
    // takes its value from the next token.
    auto TakeValue = [&] {
      if (!HasVal && I + 1 < Argv.size())
        Val = Argv[++I];
    };

    if (Name == "vc-function-control") {
      TakeValue();
      FCtrl = StringSwitch<FunctionControl>(Val)
                  .Case("stackcall", FunctionControl::StackCall)
                  .Default(FunctionControl::Default);
      continue;
    }
    if (Name == "finalizer-opts") {
      TakeValue();
      FinalizerOpts.push_back(Val.str());
      continue;
    }

    auto MatchBool = [&](const auto &Table) {
      for (const auto &Desc : Table) {
        if (Desc.Opt->ArgStr != Name)
          continue;
        if (auto Parsed = parseBoolArgValue(Val))
          this->*Desc.Field = *Parsed;
        return true;
      }
      return false;
    };
    auto MatchInt = [&](const auto &Table, auto Parsed) {
      for (const auto &Desc : Table) {
        if (Desc.Opt->ArgStr != Name)
          continue;
        TakeValue();
        if (!Val.getAsInteger(0, Parsed))
          this->*Desc.Field = Parsed;
        return true;
      }
      return false;
    };
    auto MatchStr = [&](const auto &Table) {
      for (const auto &Desc : Table) {
        if (Desc.Opt->ArgStr != Name)
          continue;
        TakeValue();
        this->*Desc.Field = Val.str();
        return true;
      }
      return false;
    };
    if (MatchBool(LegacyBoolOpts) || MatchBool(BoolOpts) ||
        MatchInt(LegacyUIntOpts, 0u) || MatchInt(UIntOpts, 0u) ||
        MatchInt(OptUIntOpts, 0u) || MatchInt(SizeOpts, std::size_t{0}) ||
        MatchStr(LegacyStrOpts) || MatchStr(StrOpts))
      continue;
    // Like cl::ParseCommandLineOptions, skip the value of any other option
    // that requires one: in "-filter-print-funcs -enable-mad=false" the second
    // token is a value. Other tokens are ignored: vc::Compile() has already
    // passed the same string to cl::ParseCommandLineOptions, which reports
    // invalid options.
    if (cl::Option *Opt = Registered.lookup(Name);
        Opt && Opt->getValueExpectedFlag() == cl::ValueRequired)
      TakeValue();
  }
}

static std::unique_ptr<MemoryBuffer>
readBiFModuleFromFile(const cl::opt<std::string> &File) {
  if (File.getNumOccurrences() == 0)
    return nullptr;
  ErrorOr<std::unique_ptr<MemoryBuffer>> FileOrErr =
      MemoryBuffer::getFileOrSTDIN(File);
  if (!FileOrErr)
    report_fatal_error(llvm::StringRef("opening OpenCL BiF file failed: " +
                                       FileOrErr.getError().message()));
  return std::move(FileOrErr.get());
}

GenXBackendData::GenXBackendData(InitFromLLMVOpts) {
  setOwningBiFModuleIf(BiFKind::VCBuiltins,
                       readBiFModuleFromFile(VCBuiltinsBiFPath));
  setOwningBiFModuleIf(BiFKind::VCSPIRVBuiltins,
                       readBiFModuleFromFile(VCSPIRVBuiltinsBiFPath));
  setOwningBiFModuleIf(BiFKind::VCPrintf,
                       readBiFModuleFromFile(VCPrintfBiFPath));
}

void GenXBackendData::setOwningBiFModule(
    BiFKind Kind, std::unique_ptr<MemoryBuffer> ModuleBuffer) {
  IGC_ASSERT_MESSAGE(ModuleBuffer, "wrong argument");
  IGC_ASSERT(static_cast<size_t>(Kind) < BiFModuleOwner.size());
  BiFModuleOwner[Kind] = std::move(ModuleBuffer);
  BiFModule[Kind] = llvm::MemoryBufferRef{*BiFModuleOwner[Kind]};
}

void GenXBackendData::setOwningBiFModuleIf(
    BiFKind Kind, std::unique_ptr<MemoryBuffer> ModuleBuffer) {
  if (ModuleBuffer)
    setOwningBiFModule(Kind, std::move(ModuleBuffer));
}

GenXBackendConfig::GenXBackendConfig() : ImmutablePass(ID) {
  initializeGenXBackendConfigPass(*PassRegistry::getPassRegistry());
}

GenXBackendConfig::GenXBackendConfig(GenXBackendOptions &&OptionsIn,
                                     GenXBackendData &&DataIn)
    : ImmutablePass(ID),
      GenXBackendConfigResult(std::move(OptionsIn), std::move(DataIn)) {
  initializeGenXBackendConfigPass(*PassRegistry::getPassRegistry());
}

INITIALIZE_PASS(GenXBackendConfig, DEBUG_TYPE, DEBUG_TYPE, false, true)

#if LLVM_VERSION_MAJOR >= 16

AnalysisKey GenXBackendConfigPass::Key;

GenXBackendConfigPass::Result
GenXBackendConfigPass::run(llvm::Module &M,
                           llvm::AnalysisManager<llvm::Module> &AM) {

  GenXBackendConfig BC;
  return std::move(BC.getResult());
}

#endif
