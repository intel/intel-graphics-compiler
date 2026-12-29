/*========================== begin_copyright_notice ============================

Copyright (C) 2020-2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

//
// Definition of backend configuration options and immutable wrapper pass.
//
// This pass should be used to query all options that can affect backend
// behavior. Pass will always be available at least with default options.
// Default values are set using LLVM command line options that can be
// overridden, for example, in plugin mode.
//
// Online mode wrapper will provide its custom values for all options that
// should not be defaulted.
//
// Proposed usage in passes: just use "getAnalysis<GenXBackendConfig>()" and
// query all needed information.
//
//===----------------------------------------------------------------------===//

#ifndef VC_SUPPORT_BACKEND_CONFIG_H
#define VC_SUPPORT_BACKEND_CONFIG_H

#include "vc/Support/ShaderDump.h"
#include "vc/Support/ShaderOverride.h"

#include "Probe/Assertion.h"

#include "inc/common/sku_wa.h"

#include <llvm/Pass.h>
#include <llvm/PassRegistry.h>
#include <llvm/ADT/StringSet.h>
#include <llvm/Support/MemoryBuffer.h>
#if LLVM_VERSION_MAJOR >= 16
#include <llvm/IR/PassManager.h>
#endif

#include <limits>
#include <memory>
#include <optional>
#include <string>
#include <vector>

enum class FunctionControl { Default, StackCall };

namespace vc {
enum class BinaryKind { Default, CM, ZE };
} // namespace vc

namespace llvm {

void initializeGenXBackendConfigPass(PassRegistry &PR);

// Plain structure to be filled by users who want to create backend
// configuration. Some values are default-initialized from cl options.
struct GenXBackendOptions {
  // EmitDebuggable Kernels (allocate SIP Surface)
  bool DebuggabilityEmitDebuggableKernels = true;
  // Legacy path requires kernel to reserve BTI=0
  bool DebuggabilityForLegacyPath = false;
  // Emit breakpoints at the start of each kernel
  bool DebuggabilityEmitBreakpoints = false;
  // Enable emission of DWARF debug information
  bool DebuggabilityEmitDWARF = true;
  // Generate Debug Info in a format compatible with zebin
  bool DebuggabilityZeBinCompatibleDWARF = false;
  // Enable strict debug info validation
  bool DebuggabilityValidateDWARF = false;

  // Special mode of operation for BiF precompilation. It is expected that this
  // mode is set only by specialized tools and should not be touched during
  // standard compilation flow.
  bool BiFCompilation = false;

  // Enable/disable regalloc dump.
  bool DumpRegAlloc = false;
  // Maximum available memory for stack (in bytes).
  unsigned StackSurfaceMaxSize = 8 * 1024;

  // Non-owning pointer to abstract shader dumper for debug dumps.
  vc::ShaderDumper *Dumper = nullptr;
  // Non-owning pointer to ShaderOverride interface
  vc::ShaderOverrider *ShaderOverrider = nullptr;

  // Flag to turn off StructSpliter pass
  bool DisableStructSplitting = false;

  // Flag to disable EU fusion
  bool DisableEUFusion = false;

  // Whether to enable finalizer dumps.
  bool EnableAsmDumps = false;
  bool EnableIsaDumps = false;
  // Whether to enable dumps of kernel debug information
  bool EnableDebugInfoDumps = false;
  std::string DebugInfoDumpsNameOverride;
  // Add instruction offsets as comments in the final assembly
  bool EnableInstOffsetDumps = false;

  bool ForceArrayPromotion = false;

  // Localize live ranges to reduce accumulator usage
  bool LocalizeLRsForAccUsage = false;

  // Disable LR coalescing
  bool DisableLiveRangesCoalescing = false;

  // Disable extra coalescing
  bool DisableExtraCoalescing = false;

  // Disable non-overlapping region transformation (the case with undef
  // value in two-address operand)
  bool DisableNonOverlappingRegionOpt = false;

  // Disable induction variable simplification
  bool DisableIndvarsOpt = false;

  FunctionControl FCtrl = FunctionControl::Default;

  // Non-owning pointer to workaround table.
  const WA_TABLE *WATable = nullptr;

  // This option disables SendWAR WA PVC only
  bool DisableSendWARWA = false;

  // Number of general-purpose registers available for a kernel thread, 0 is to
  // use default value.
  unsigned GRFSize = 0;

  // Use compiler heuristics to determine number of GRF.
  bool AutoLargeGRF = false;

  // Use bindless mode for buffers.
  bool UseBindlessBuffers = false;

  // Use bindless mode for images.
  bool UseBindlessImages = false;

  // Output binary format
  vc::BinaryKind Binary = vc::BinaryKind::ZE;

  // Add vISA asm as sections in ZeBin
  bool EmitZebinVisaSections = false;

  // max private stateless memory size per thread
  unsigned StatelessPrivateMemSize = 8192;

  // Disable critical messages from CisaBuilder
  bool DisableFinalizerMsg = false;

  // Historically stack calls linkage is changed to internal in CMABI. This
  // option allows saving the original linkage type for such functions. This is
  // required for linking (e.g. invoke_simd).
  bool SaveStackCallLinkage = false;

  // Treat "image2d_t" as non-media 2d images.
  bool UsePlain2DImages = false;

  // Enable/disable flushing L3 cache for globals.
  bool L3FlushForGlobal = false;

  // Allow the use of `GPU` fence scope on single-tile GPUs.
  bool GPUFenceScopeOnSingleTileGPUs = false;

  // Enable preemption (to be switched on by default)
  bool EnablePreemption = false;

  // Temporary solution. When is set, code is generated under the assumption all
  // calls are direct. Extern call are still extern in LLVM IR.
  bool DirectCallsOnly = false;

  // Loop unroll threshold. Value 0 means to keep default threshold.
  unsigned LoopUnrollThreshold = 0;

  // Ignore unrolling threshold on loops with #pragma unroll.
  bool IgnoreLoopUnrollThresholdOnPragma = false;

  // Subgroup size used for cross-module calls/returns
  unsigned InteropSubgroupSize = 16;

  // Run auxiliary checker/fixup for GV access clobbering cases.
  bool CheckGVClobbering =
#ifdef NDEBUG
      false
#else
      true
#endif
      ;

  // Compile until vISA stage only.
  bool EmitVisaOnly = false;

  // Enable efficient 64-bit addressing mode for Xe3P platform
  bool EnableEfficient64b = false;

  bool EnableHashMovs = false;
  bool EnableHashMovsAtPrologue = false;
  uint64_t AsmHash = 0;

  bool EnableCostModel = false;

  unsigned DepressurizerGRFThreshold = 2560;
  unsigned DepressurizerFlagGRFTolerance = 3840;

  // Report LSC stores with non default L1 cache controls.
  bool ReportLSCStoresWithNonDefaultL1CacheControls = false;

  //===--------------------------------------------------------------------===//
  // Tuning/debug knobs previously exposed as scattered process-global
  // cl::opt<> variables (one per pass file). Moved here so that
  // applyLLVMOptions() can populate them from a per-compile options string
  // without touching any global mutable state.
  //===--------------------------------------------------------------------===//

  // GenXAddressCommoning.cpp
  bool ConvertAfterWholeRegion = true;
  // GenXArgIndirection.cpp
  unsigned LimitGenXArgIndirection = std::numeric_limits<unsigned>::max();
  // GenXBaling.cpp: all knobs stay local; they are read in the GenXBaling
  // helper class, which has no Pass context to query GenXBackendConfig.
  // GenXBFloatLowering.cpp
  bool EnableGenXBFloatLowering = true;
  // GenXCisaBuilder.cpp
  std::vector<std::string> FinalizerOpts;
  std::string AsmNameOpt;
  bool ReverseKernels = false;
  bool PrintFinalizerOptions = false;
  bool SkipNoWiden = false;
  bool DisableNoMaskWA = false;
  bool OptDisableVisaLOC = false;
  // GenXCoalescing.cpp
  unsigned GenXShowCoalesceFailThreshold = std::numeric_limits<unsigned>::max();
  bool GenXCoalescingLessCopies = true;
  // GenXDebugInfo.cpp
  bool DbgOptValidationEnable = false;
  bool DbgOptZeBinCompatible = false;
  std::string DbgOptVisaTransformInfoPath;
  // GenXDepressurizer.cpp
  unsigned LimitGenXDepressurizer = std::numeric_limits<unsigned>::max();
  // GenXEmulate.cpp: stays local (the 11 knobs are only read deep inside the
  // nested Emu64Expander/LightEmu64Expander helper classes, which would
  // need constructor threading across many call sites to reach BC).
  // GenXGlobalUniform.cpp: stays local - GenXOCLRuntimeInfo requests this
  // analysis on the fly, and that pass manager would create its own config.
  // GenXGVClobberChecker.cpp: stays local - these flags gate conditional
  // AU.addRequired<...>() calls inside getAnalysisUsage(), which runs before
  // any other Pass's analysis result (including GenXBackendConfig) can be
  // queried.
  // GenXLoadStoreLowering.cpp
  bool EnableLdStLowering = true;
  // GenXLowerAggrCopies.cpp: stays local - the new-PM run() entry point
  // constructs the legacy pass object directly (no PassManager/
  // AnalysisResolver), so getAnalysis<GenXBackendConfig>() is unsafe there.
  // GenXLowering.cpp
  bool EnableGenXByteWidening = true;
  // GenXLowerJmpTableSwitch.cpp
  bool NoJumpTables = false;
  // GenXPatternMatch.cpp
  bool EnableMadMatcher = true;
  bool EnableMinMaxMatcher = true;
  bool EnableAdd3Matcher = true;
  bool EnableBfnMatcher = true;
  // GenXPredRegionLowering.cpp
  bool EnablePredRegionLowering = true;
  // GenXPrologEpilogInsertion.cpp: unset means use the pass's built-in default.
  std::optional<unsigned> ArgRegSizeInGRFs;
  std::optional<unsigned> RetRegSizeInGRFs;
  // GenXPromoteArray.cpp: unset means use the pass's built-in default.
  std::optional<std::size_t> PromoteArraySingleAllocaLimit;
  std::optional<std::size_t> PromoteArrayTotalAllocaLimit;
  // GenXPromotePredicate.cpp: stays local (read inside the free-standing
  // PredicateWeb helper class, no Pass context reachable).
  // GenXSimdCFRegion.cpp
  bool SimdCFRMLoopMask = false;
  bool SimdCFSkipSearchPreds = false;
  // GenXStackUsage.cpp
  bool PerformStackAnalysis = true;
  // GenXStructSplitter.cpp
  bool PerformStructSplitting = true;
  // GenXSubtarget.cpp: stays local (read only from the constructor, before
  // any Pass/analysis context exists).
  // GenXTargetMachine.cpp
  std::string FGDumpsPrefix;
  bool SkipOCLRuntimeInfo = false;
  bool EmitVLoadStore = true;
  bool PeelLoopsDpasNullAcc = true;
  unsigned PeelLoopDpasNullAccMaxBlocks = 16;
  unsigned PeelLoopDpasNullAccMaxInstr = 192;
  unsigned PeelLoopDpasNullAccMin = 4;
  // GenXVectorCombiner.cpp
  bool EnableGenXVectorCombiner = true;
  // GenXVectorDecomposer.cpp: stays local (no Pass context at read sites).
  // GenXVisaRegAlloc.cpp
  unsigned LimitGenXExtraCoalescing = std::numeric_limits<unsigned>::max();
  unsigned ArithChainLengthThreshold = 4;
  // GenXOpts/CMAnalysis/InstructionSimplifyGenX.cpp and CMABI.cpp stay local
  // (free functions/templates with no Pass context at their read sites).
  // GenXOpts/CMTrans/CMImpParam.cpp and CMKernelArgOffset.cpp stay local:
  // they read their cl::opts in pass constructors. CMImpParam reads them only
  // in the constructor used by opt pipeline text parsing; CMKernelArgOffset
  // ORs cmkernelargoffset-efficient64b into its Subtarget-derived argument
  // whenever the pass is constructed.
  // GenXOpts/CMTrans/GenXBTIAssignment.cpp
  bool BTIAssignmentEfficient64b = false;
  bool EnforceBTIZeroReservation = false;
  // GenXOpts/CMTrans/GenXCloneIndirectFunctions.cpp
  bool EnableCloneIndirectFunctions = true;
  // GenXOpts/CMTrans/GenXTrampolineInsertion.cpp
  bool EnableTrampolineInsertion = false;
  // InternalIntrinsics.cpp, Support/PassManager.cpp, and KernelInfo.cpp stay
  // local (free functions with no Pass context at their read sites).

  // Calling enforceLLVMOptions queries the state of LLVM options and
  // updates BackendOptions accordingly.
  // Note: current implementation allows backend options to be configured by
  // both driver and LLVM command line. LLVM options take presedence over
  // driver-derived values.
  void enforceLLVMOptions();

  // Applies only the tuning/debug knobs above that were set on the command
  // line; for tools that configure the other options themselves (vcb).
  void enforceTuningLLVMOptions();

  // Populate all of the tuning/debug knobs above (and the legacy ones
  // handled by enforceLLVMOptions) from a per-compile "LLVM-style" options
  // string, without touching any process-global state.
  void applyLLVMOptions(llvm::StringRef Args);

  struct InitFromLLVMOpts {};

  GenXBackendOptions() = default;
  GenXBackendOptions(InitFromLLVMOpts) { enforceLLVMOptions(); }
};

enum BiFKind { VCPrintf, VCBuiltins, VCSPIRVBuiltins, Size };

class GenXBackendData {
  // The owner of OpenCL generic BiF module.
  // For now it is only required for llvm-lit/debugging,
  // in libigc mode this field always holds nullptr.
  std::array<std::unique_ptr<MemoryBuffer>, BiFKind::Size> BiFModuleOwner;

public:
  std::array<MemoryBufferRef, BiFKind::Size> BiFModule;
  llvm::ArrayRef<const char *> VISALTOStrings;
  llvm::StringSet<> DirectCallFunctions;

  struct InitFromLLMVOpts {};

  GenXBackendData() {}
  GenXBackendData(InitFromLLMVOpts);

private:
  // ModuleBuffer cannot be nullptr.
  void setOwningBiFModule(BiFKind Kind,
                          std::unique_ptr<MemoryBuffer> ModuleBuffer);
  // Weak contract variant. Does nothing for nullptr.
  void setOwningBiFModuleIf(BiFKind Kind,
                            std::unique_ptr<MemoryBuffer> ModuleBuffer);
};

struct GenXBackendConfigResult {
protected:
  GenXBackendOptions Options;
  GenXBackendData Data;

  GenXBackendConfigResult(GenXBackendOptions &&OptionsIn,
                          GenXBackendData &&DataIn)
      : Options(std::move(OptionsIn)), Data(std::move(DataIn)) {};

  GenXBackendConfigResult()
      : Options{GenXBackendOptions::InitFromLLVMOpts{}},
        Data{GenXBackendData::InitFromLLMVOpts{}} {};

public:
#if LLVM_VERSION_MAJOR >= 16
  bool invalidate(Module &, const PreservedAnalyses &,
                  ModuleAnalysisManager::Invalidator &) {
    return false;
  }
#endif

  // Return whether regalloc results should be printed.
  bool enableRegAllocDump() const { return Options.DumpRegAlloc; }

  // Return whether BiF compilation mode is enabled.
  bool isBiFCompilation() const { return Options.BiFCompilation; }

  // Return maximum available space in bytes for stack purposes.
  unsigned getStackSurfaceMaxSize() const {
    return Options.StackSurfaceMaxSize;
  }

  MemoryBufferRef getBiFModule(BiFKind Kind) const {
    return Data.BiFModule[Kind];
  }

  llvm::ArrayRef<const char *> getVISALTOStrings() const {
    return Data.VISALTOStrings;
  }

  llvm::StringSet<> getDirectCallFunctionsSet() const {
    return Data.DirectCallFunctions;
  }

  bool emitBreakpointAtKernelEntry() const {
    return Options.DebuggabilityEmitBreakpoints;
  }
  bool emitDebuggableKernels() const {
    return Options.DebuggabilityEmitDebuggableKernels;
  }
  bool emitDebuggableKernelsForLegacyPath() const {
    return Options.DebuggabilityForLegacyPath && emitDebuggableKernels();
  }
  bool emitDWARFDebugInfo() const { return Options.DebuggabilityEmitDWARF; }
  bool emitDWARFDebugInfoForZeBin() const {
    return Options.DebuggabilityZeBinCompatibleDWARF && emitDWARFDebugInfo();
  }
  bool enableDebugInfoValidation() const {
    return Options.DebuggabilityValidateDWARF;
  }

  // Return whether shader dumper is installed.
  bool hasShaderDumper() const { return Options.Dumper; }

  // Get reference to currently installed dumper.
  // Precondition: hasShaderDumper() == true.
  vc::ShaderDumper &getShaderDumper() const {
    IGC_ASSERT_MESSAGE(hasShaderDumper(),
                       "Attempt to query not installed dumper");
    return *Options.Dumper;
  }
  // Return whether shader overrider is installed.
  bool hasShaderOverrider() const { return Options.ShaderOverrider; }
  // Get reference to currently installed overrider.
  // Precondition: hasShaderOverrider() == true.
  vc::ShaderOverrider &getShaderOverrider() const {
    IGC_ASSERT_MESSAGE(hasShaderOverrider(),
                       "Attempt to query not installed overrider");
    return *Options.ShaderOverrider;
  }

  bool asmDumpsEnabled() const { return Options.EnableAsmDumps; }
  bool isaDumpsEnabled() const { return Options.EnableIsaDumps; }
  bool dbgInfoDumpsEnabled() const { return Options.EnableDebugInfoDumps; }
  const std::string &dbgInfoDumpsNameOverride() const {
    return Options.DebugInfoDumpsNameOverride;
  }

  bool emitInstOffsets() const { return Options.EnableInstOffsetDumps; }

  bool isArrayPromotionForced() const { return Options.ForceArrayPromotion; }

  bool localizeLiveRangesForAccUsage() const {
    return Options.LocalizeLRsForAccUsage;
  }

  bool disableLiveRangesCoalescing() const {
    return Options.DisableLiveRangesCoalescing;
  }

  bool disableExtraCoalescing() const { return Options.DisableExtraCoalescing; }

  bool disableNonOverlappingRegionOpt() const {
    return Options.DisableNonOverlappingRegionOpt;
  }

  bool disableIndvarsOpt() const { return Options.DisableIndvarsOpt; }

  unsigned getStatelessPrivateMemSize() const {
    return Options.StatelessPrivateMemSize;
  }

  bool isDisableFinalizerMsg() const { return Options.DisableFinalizerMsg; }

  bool isDisableEUFusion() const { return Options.DisableEUFusion; }

  FunctionControl getFCtrl() const { return Options.FCtrl; }

  unsigned getGRFSize() const { return Options.GRFSize; }

  bool isAutoLargeGRFMode() const { return Options.AutoLargeGRF; }

  // Return pointer to WA_TABLE. Can be null.
  const WA_TABLE *getWATable() const { return Options.WATable; }

  bool doStructSplitting() const { return !Options.DisableStructSplitting; }

  bool useBindlessBuffers() const { return Options.UseBindlessBuffers; }

  bool useBindlessImages() const { return Options.UseBindlessImages; }

  bool emitZebinVisaSections() const { return Options.EmitZebinVisaSections; }

  bool saveStackCallLinkage() const { return Options.SaveStackCallLinkage; }

  bool usePlain2DImages() const { return Options.UsePlain2DImages; }

  bool enablePreemption() const { return Options.EnablePreemption; }

  bool directCallsOnly(llvm::StringRef FunctionName = "") const {
    return Options.DirectCallsOnly ||
           Data.DirectCallFunctions.count(FunctionName);
  }

  bool emitVisaOnly() const { return Options.EmitVisaOnly; }

  unsigned getLoopUnrollThreshold() const {
    return Options.LoopUnrollThreshold;
  }

  bool ignoreLoopUnrollThresholdOnPragma() const {
    return Options.IgnoreLoopUnrollThresholdOnPragma;
  }

  unsigned getInteropSubgroupSize() const {
    return Options.InteropSubgroupSize;
  }

  bool checkGVClobbering() const { return Options.CheckGVClobbering; }

  bool isHashMovsEnabled() const { return Options.EnableHashMovs; }
  bool isHashMovsAtPrologueEnabled() const {
    return Options.EnableHashMovsAtPrologue;
  }

  uint64_t getAsmHash() const { return Options.AsmHash; }

  bool isSendWARWADisabled() const { return Options.DisableSendWARWA; }

  bool isCostModelEnabled() const { return Options.EnableCostModel; }

  vc::BinaryKind getBinaryFormat() const { return Options.Binary; }

  unsigned getDepressurizerGRFThreshold() const {
    return Options.DepressurizerGRFThreshold;
  }
  unsigned getDepressurizerFlagGRFTolerance() const {
    return Options.DepressurizerFlagGRFTolerance;
  }

  bool reportLSCStoresWithNonDefaultL1CacheControls() const {
    return Options.ReportLSCStoresWithNonDefaultL1CacheControls;
  }

  //===------------------------------------------------------------------===//
  // Getters for the tuning/debug knobs migrated off global cl::opt<>
  // variables.
  //===------------------------------------------------------------------===//
  bool convertAfterWholeRegion() const {
    return Options.ConvertAfterWholeRegion;
  }
  unsigned getLimitGenXArgIndirection() const {
    return Options.LimitGenXArgIndirection;
  }
  bool enableGenXBFloatLowering() const {
    return Options.EnableGenXBFloatLowering;
  }
  const std::vector<std::string> &getFinalizerOpts() const {
    return Options.FinalizerOpts;
  }
  const std::string &getAsmNameOpt() const { return Options.AsmNameOpt; }
  bool reverseKernels() const { return Options.ReverseKernels; }
  bool printFinalizerOptions() const { return Options.PrintFinalizerOptions; }
  bool skipNoWiden() const { return Options.SkipNoWiden; }
  bool disableNoMaskWA() const { return Options.DisableNoMaskWA; }
  bool optDisableVisaLOC() const { return Options.OptDisableVisaLOC; }
  unsigned getGenXShowCoalesceFailThreshold() const {
    return Options.GenXShowCoalesceFailThreshold;
  }
  bool genXCoalescingLessCopies() const {
    return Options.GenXCoalescingLessCopies;
  }
  bool dbgOptValidationEnable() const { return Options.DbgOptValidationEnable; }
  bool dbgOptZeBinCompatible() const { return Options.DbgOptZeBinCompatible; }
  const std::string &getDbgOptVisaTransformInfoPath() const {
    return Options.DbgOptVisaTransformInfoPath;
  }
  unsigned getLimitGenXDepressurizer() const {
    return Options.LimitGenXDepressurizer;
  }
  bool enableLdStLowering() const { return Options.EnableLdStLowering; }
  bool enableGenXByteWidening() const { return Options.EnableGenXByteWidening; }
  bool noJumpTables() const { return Options.NoJumpTables; }
  bool enableMadMatcher() const { return Options.EnableMadMatcher; }
  bool enableMinMaxMatcher() const { return Options.EnableMinMaxMatcher; }
  bool enableAdd3Matcher() const { return Options.EnableAdd3Matcher; }
  bool enableBfnMatcher() const { return Options.EnableBfnMatcher; }
  bool enablePredRegionLowering() const {
    return Options.EnablePredRegionLowering;
  }
  std::optional<unsigned> getArgRegSizeInGRFs() const {
    return Options.ArgRegSizeInGRFs;
  }
  std::optional<unsigned> getRetRegSizeInGRFs() const {
    return Options.RetRegSizeInGRFs;
  }
  std::optional<std::size_t> getPromoteArraySingleAllocaLimit() const {
    return Options.PromoteArraySingleAllocaLimit;
  }
  std::optional<std::size_t> getPromoteArrayTotalAllocaLimit() const {
    return Options.PromoteArrayTotalAllocaLimit;
  }
  bool simdCFRMLoopMask() const { return Options.SimdCFRMLoopMask; }
  bool simdCFSkipSearchPreds() const { return Options.SimdCFSkipSearchPreds; }
  bool performStackAnalysis() const { return Options.PerformStackAnalysis; }
  bool performStructSplitting() const { return Options.PerformStructSplitting; }
  const std::string &getFGDumpsPrefix() const { return Options.FGDumpsPrefix; }
  bool skipOCLRuntimeInfo() const { return Options.SkipOCLRuntimeInfo; }
  bool emitVLoadStore() const { return Options.EmitVLoadStore; }
  bool peelLoopsDpasNullAcc() const { return Options.PeelLoopsDpasNullAcc; }
  unsigned getPeelLoopDpasNullAccMaxBlocks() const {
    return Options.PeelLoopDpasNullAccMaxBlocks;
  }
  unsigned getPeelLoopDpasNullAccMaxInstr() const {
    return Options.PeelLoopDpasNullAccMaxInstr;
  }
  unsigned getPeelLoopDpasNullAccMin() const {
    return Options.PeelLoopDpasNullAccMin;
  }
  bool enableGenXVectorCombiner() const {
    return Options.EnableGenXVectorCombiner;
  }
  unsigned getLimitGenXExtraCoalescing() const {
    return Options.LimitGenXExtraCoalescing;
  }
  unsigned getArithChainLengthThreshold() const {
    return Options.ArithChainLengthThreshold;
  }
  bool btiAssignmentEfficient64b() const {
    return Options.BTIAssignmentEfficient64b;
  }
  bool enforceBTIZeroReservation() const {
    return Options.EnforceBTIZeroReservation;
  }
  bool enableCloneIndirectFunctions() const {
    return Options.EnableCloneIndirectFunctions;
  }
  bool enableTrampolineInsertion() const {
    return Options.EnableTrampolineInsertion;
  }
};

class GenXBackendConfig : public ImmutablePass, public GenXBackendConfigResult {
public:
  static char ID;

public:
  GenXBackendConfig();
  explicit GenXBackendConfig(GenXBackendOptions &&OptionsIn,
                             GenXBackendData &&DataIn);

  GenXBackendConfigResult &getResult() { return *this; };
};
} // namespace llvm

#if LLVM_VERSION_MAJOR >= 16

struct GenXBackendConfigPass
    : public llvm::AnalysisInfoMixin<GenXBackendConfigPass> {
  using Result = llvm::GenXBackendConfigResult;
  Result run(llvm::Module &M, llvm::ModuleAnalysisManager &AM);
  static llvm::AnalysisKey Key;
};
#endif

#endif
