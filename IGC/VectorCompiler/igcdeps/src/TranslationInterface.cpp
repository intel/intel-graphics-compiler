/*========================== begin_copyright_notice ============================

Copyright (C) 2020-2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#include "vc/igcdeps/TranslationInterface.h"

#include "vc/igcdeps/ShaderDump.h"
#include "vc/igcdeps/ShaderOverride.h"
#include "vc/igcdeps/cmc.h"

#include "vc/BiF/Wrapper.h"
#include "vc/Driver/Driver.h"
#include "vc/Support/Status.h"

#include <llvm/ADT/ArrayRef.h>
#include <llvm/ADT/StringRef.h>
#include <llvm/Support/CommandLine.h>
#include <llvm/Support/Error.h>
#include <llvm/Support/MemoryBuffer.h>
#include <llvm/Support/Process.h>
#include <llvm/Support/raw_ostream.h>

#include <llvmWrapper/ADT/Optional.h>
#include <llvmWrapper/ADT/ScopeExit.h>

#include <AdaptorOCL/OCL/BuiltinResource.h>
#include <AdaptorOCL/OCL/LoadBuffer.h>
#include <AdaptorOCL/OCL/TB/igc_tb.h>
#include <common/igc_regkeys.hpp>
#include <iStdLib/utility.h>
#include <inc/common/secure_mem.h>

#include <algorithm>
#include <memory>
#include <system_error>

#include <cstring>

namespace {
struct VcPayloadInfo {
  bool IsValid = false;
  size_t IRSize = 0;
  llvm::StringRef VCApiOpts;
  llvm::StringRef VCInternalOpts;
};

class BuildDiag {
public:
  explicit BuildDiag(llvm::raw_ostream &Log) : Out(Log) {}
  void addWarning(llvm::StringRef Str) { Out << "warning: " << Str << "\n"; }

private:
  llvm::raw_ostream &Out;
};
} // namespace

static VcPayloadInfo tryExtractPayload(const char *Input, size_t InputSize) {
  // Payload format:
  // |-vc-payload|api opts|internal opts|i64(IR size)|i64(Payload
  // size)|-vc-payload| NOTE: <api/internal opts> are c-strings.
  //
  // Should be in sync with:
  //    Source/IGC/AdaptorOCL/ocl_igc_interface/impl/fcl_ocl_translation_ctx_impl.cpp

  // Check for availability of "-vc-payload" marker at the end.
  static constexpr char PayloadMarker[] = "-vc-payload";
  const size_t PayloadMarkerSize = sizeof(PayloadMarker) - 1;
  // Make sure that we also have a room for 2 i64 size items.
  if (InputSize < (PayloadMarkerSize + 2 * sizeof(uint64_t)))
    return {};
  const char *const InputEnd = Input + InputSize;
  if (std::memcmp(InputEnd - PayloadMarkerSize, PayloadMarker,
                  PayloadMarkerSize) != 0)
    return {};

  // Read IR and Payload sizes. We already ensured that we have the room.
  uint64_t IrSize;
  uint64_t PayloadSize;
  const char *IrSizeBuff = InputEnd - PayloadMarkerSize - 2 * sizeof(uint64_t);
  const char *PayloadSizeBuff =
      InputEnd - PayloadMarkerSize - 1 * sizeof(uint64_t);
  memcpy_s(&IrSize, sizeof(IrSize), IrSizeBuff, sizeof(IrSize));
  memcpy_s(&PayloadSize, sizeof(PayloadSize), PayloadSizeBuff,
           sizeof(PayloadSize));
  if (InputSize != (PayloadSize + IrSize))
    return {};

  // Search for the start of payload, it should start with "-vc-codegen" marker.
  const char *const IREnd = InputEnd - PayloadSize;
  if (std::memcmp(IREnd, PayloadMarker, PayloadMarkerSize) != 0)
    return {};

  // Make sure that we have a zero-terminated c-string (vc-options are encoded
  // as such).
  auto ApiOptsStart = IREnd + PayloadMarkerSize;
  auto ApiOptsEnd = std::find(ApiOptsStart, InputEnd, 0);
  if (ApiOptsEnd == InputEnd)
    return {};
  auto IntOptStart = ApiOptsEnd + 1;
  auto IntOptEnd = std::find(IntOptStart, InputEnd, 0);
  // Consistency check, see the Payload format.
  if ((IntOptEnd + 1) != IrSizeBuff)
    return {};

  VcPayloadInfo Result;
  Result.VCApiOpts = llvm::StringRef(ApiOptsStart);
  Result.VCInternalOpts = llvm::StringRef(IntOptStart);
  Result.IRSize = IrSize;
  Result.IsValid = true;

  return Result;
}

template <enum vc::bif::RawKind Kind>
std::unique_ptr<llvm::MemoryBuffer>
getVCModuleBufferForArch(llvm::StringRef CPUStr = "") {
  return llvm::MemoryBuffer::getMemBuffer(
      vc::bif::getRawDataForArch<Kind>(CPUStr), "",
      false /* RequiresNullTerminator */);
}

template <enum vc::bif::RawKind Kind>
std::unique_ptr<llvm::MemoryBuffer> getVCModuleBuffer() {
  return llvm::MemoryBuffer::getMemBuffer(vc::bif::getRawData<Kind>(), "",
                                          false /* RequiresNullTerminator */);
}

std::string getPlatformNameByProductId(const PLATFORM &Platform) {
  auto Product = Platform.eProductFamily;
  auto DeviceId = Platform.usDeviceID;

  switch (Product) {
  case IGFX_TIGERLAKE_LP:
  case IGFX_ROCKETLAKE:
  case IGFX_ALDERLAKE_S:
  case IGFX_ALDERLAKE_P:
  case IGFX_ALDERLAKE_N:
  case IGFX_DG1:
    return "XeLP";
  case IGFX_DG2:
    return "XeHPG";
  case IGFX_PVC:
    if (GFX_IS_VG_CONFIG(DeviceId))
      return "XeHPCVG";
    return "XeHPC";
  case IGFX_METEORLAKE:
    return "XeLPG";
  case IGFX_ARROWLAKE:
    if (GFX_IS_ARL_S(DeviceId))
      return "XeLPG";
    return "XeLPGPlus";
  case IGFX_BMG:
  case IGFX_LUNARLAKE:
    return "Xe2";
  case IGFX_PTL:
  case IGFX_NVL_XE3G:
    return "Xe3";
  case IGFX_CRI:
    return "Xe3P";
  case IGFX_NVL:
    return "Xe3PLPG";
  default:
    llvm::errs() << "Unsupported platform, Product:" << Product
                 << " DeviceId: " << DeviceId << "\n";
    IGC_ASSERT_EXIT_MESSAGE(0, "Unsupported Platform");
    return "Invalid";
  }
}

std::string getPlatformNameByGmdId(const PLATFORM &Platform) {
  unsigned GmdArch = GFX_GET_GMD_ARCH_VERSION_RENDER(Platform);
  unsigned GmdRelease = GFX_GET_GMD_RELEASE_VERSION_RENDER(Platform);

  auto reportUnsupported = [&]() -> std::string {
    llvm::errs() << "Unsupported platform, GMD Arch:" << GmdArch
                 << " Release: " << GmdRelease
                 << " Revision: " << GFX_GET_GMD_REV_ID_RENDER(Platform)
                 << "\n";
    IGC_ASSERT_EXIT_MESSAGE(0, "Unsupported GMD ID");
    return "Invalid";
  };

  switch (GmdArch) {
  case 12:
    switch (GmdRelease) {
    case 0:  // TGL
    case 1:  // RKL
    case 2:  // ADL-S
    case 3:  // ADL-P
    case 4:  // ADL-N
    case 10: // DG1
      return "XeLP";
    case 55: // DG2-G10
    case 56: // DG2-G11
    case 57: // DG2-G12
      return "XeHPG";
    case 60: // PVC
      return "XeHPC";
    case 61: // PVC-VG
      return "XeHPCVG";
    case 70: // MTL-U
    case 71: // MTL-H
      return "XeLPG";
    case 74: // ARL-H
      return "XeLPGPlus";
    default:
      return reportUnsupported();
    }
  case 20: // XE2
    return "Xe2";
  case 30: // XE3
    return "Xe3";
  case 35:
    switch (GmdRelease) {
    case 10: // NVL-P
      return "Xe3PLPG";
    case 11: // CRI
      return "Xe3P";
    default:
      return reportUnsupported();
    }
  default:
    return reportUnsupported();
  }
}

std::string getPlatformName(const PLATFORM &Platform) {
  auto GmdId = Platform.sRenderBlockID;

  if (GmdId.Value != 0) {
    // If GdmId is defined, use it to get the platform name.
    return getPlatformNameByGmdId(Platform);
  }

  // if GdmId is not defined, fallback to product id scheme
  return getPlatformNameByProductId(Platform);
}

static void adjustPlatform(const IGC::CPlatform &IGCPlatform,
                           vc::CompileOptions &Opts) {
  auto &PlatformInfo = IGCPlatform.getPlatformInfo();

  Opts.CPUStr = getPlatformName(PlatformInfo);
  Opts.RevId = GFX_GET_GMD_REV_ID_RENDER(PlatformInfo);
  Opts.HasL1ReadOnlyCache = IGCPlatform.hasL1ReadOnlyCache();
  Opts.HasLocalMemFenceSupress = IGCPlatform.localMemFenceSupress();
  Opts.HasMultiTile = IGCPlatform.hasMultiTile();
  Opts.HasL3CacheCoherentCrossTiles = IGCPlatform.L3CacheCoherentCrossTiles();
  Opts.HasL3FlushOnGPUScopeInvalidate =
      IGCPlatform.hasL3FlushOnGPUScopeInvalidate();
  Opts.HasHalfSIMDLSC = IGCPlatform.hasHalfSIMDLSC();
  Opts.WATable = &IGCPlatform.getWATable();

  if (IGCPlatform.hasEfficient64bEnabled()) {
    if (!Opts.FeaturesString.empty())
      Opts.FeaturesString.append(",");
    Opts.FeaturesString.append("+efficient_64b_enabled");
  }
}

static void adjustFileType(TC::TB_DATA_FORMAT DataFormat,
                           vc::CompileOptions &Opts) {
  switch (DataFormat) {
  case TC::TB_DATA_FORMAT::TB_DATA_FORMAT_LLVM_TEXT:
    Opts.FType = vc::FileType::LLVM_TEXT;
    return;
  case TC::TB_DATA_FORMAT::TB_DATA_FORMAT_LLVM_BINARY:
    Opts.FType = vc::FileType::LLVM_BINARY;
    return;
  case TC::TB_DATA_FORMAT::TB_DATA_FORMAT_SPIR_V:
    Opts.FType = vc::FileType::SPIRV;
    return;
  default:
    llvm_unreachable("Data format is not supported yet");
  }
}

static void adjustOptLevel(vc::CompileOptions &Opts) {
  if (IGC_IS_FLAG_ENABLED(VCOptimizeNone))
    Opts.IROptLevel = vc::OptimizerLevel::None;
}

static void adjustStackCalls(vc::CompileOptions &Opts, BuildDiag &Diag) {
  int FCtrlFlag = IGC_GET_FLAG_VALUE(FunctionControl);
  switch (FCtrlFlag) {
  default:
    Opts.FCtrl = FunctionControl::Default;
    break;
  case FLAG_FCALL_FORCE_INLINE:
    Diag.addWarning("VC does not support always inline");
    break;
  case FLAG_FCALL_FORCE_SUBROUTINE:
    Diag.addWarning("VC does not support always subroutine");
    break;
  case FLAG_FCALL_FORCE_STACKCALL:
    Opts.FCtrl = FunctionControl::StackCall;
    break;
  case FLAG_FCALL_FORCE_INDIRECTCALL:
    Diag.addWarning("VC does not support always indirect calls");
    break;
  }
}

static void adjustDebugStrippingPolicy(vc::CompileOptions &Opts) {
  int DebugStripFlag = IGC_GET_FLAG_VALUE(StripDebugInfo);
  switch (DebugStripFlag) {
  default:
    Opts.StripDebugInfoCtrl = vc::DebugInfoStripControl::None;
    break;
  case FLAG_DEBUG_INFO_STRIP_ALL:
    Opts.StripDebugInfoCtrl = vc::DebugInfoStripControl::All;
    break;
  case FLAG_DEBUG_INFO_STRIP_NONLINE:
    Opts.StripDebugInfoCtrl = vc::DebugInfoStripControl::NonLine;
    break;
  }
}

template <typename T> T deriveDefaultableFlagValue(int Flag) {
  switch (Flag) {
  default:
    return T::Default;
  case DEFAULTABLE_FLAG_ENABLE:
    return T::Enable;
  case DEFAULTABLE_FLAG_DISABLE:
    return T::Disable;
  }
}

static void adjustTransformationsAndOptimizations(vc::CompileOptions &Opts) {
  if (IGC_IS_FLAG_ENABLED(VCLocalizeAccUsage))
    Opts.ForceLiveRangesLocalizationForAccUsage = true;
  if (IGC_IS_FLAG_ENABLED(VCDisableNonOverlappingRegionOpt))
    Opts.ForceDisableNonOverlappingRegionOpt = true;
  if (IGC_IS_FLAG_ENABLED(VCSaveStackCallLinkage))
    Opts.SaveStackCallLinkage = true;
  if (IGC_IS_FLAG_ENABLED(VCDirectCallsOnly))
    Opts.DirectCallsOnly = true;
  if (IGC_IS_FLAG_ENABLED(DisableEuFusion))
    Opts.DisableEUFusion = true;
  if (IGC_IS_FLAG_ENABLED(DebugInfoValidation))
    Opts.ForceDebugInfoValidation = true;
  if (IGC_IS_FLAG_ENABLED(EnableL3FlushForGlobal))
    Opts.HasL3FlushForGlobal = true;
  if (IGC_IS_FLAG_ENABLED(EnableGPUFenceScopeOnSingleTileGPUs))
    Opts.HasGPUFenceScopeOnSingleTileGPUs = true;

  if (unsigned LoopUnrollThreshold = IGC_GET_FLAG_VALUE(VCLoopUnrollThreshold))
    Opts.ForceLoopUnrollThreshold = LoopUnrollThreshold;
  if (IGC_IS_FLAG_ENABLED(VCIgnoreLoopUnrollThresholdOnPragma))
    Opts.IgnoreLoopUnrollThresholdOnPragma = true;

  unsigned SIMDWidth = IGC_GET_FLAG_VALUE(ForceOCLSIMDWidth);
  if (SIMDWidth == 8 || SIMDWidth == 16 || SIMDWidth == 32)
    Opts.InteropSubgroupSize = SIMDWidth;

  Opts.NoOptFinalizerMode =
      deriveDefaultableFlagValue<vc::NoOptFinalizerControl>(
          IGC_GET_FLAG_VALUE(VCNoOptFinalizerControl));

  Opts.DisableLRCoalescingMode =
      deriveDefaultableFlagValue<vc::DisableLRCoalescingControl>(
          IGC_GET_FLAG_VALUE(VCDisableLRCoalescingControl));
  Opts.DisableExtraCoalescingMode =
      deriveDefaultableFlagValue<vc::DisableExtraCoalescingControl>(
          IGC_GET_FLAG_VALUE(VCDisableExtraCoalescing));
  // VC only serves the compute APIs, so it follows the compute pointer mode.
  // Its embedded BiF is selected to match by
  // IGC_OPTION__API_ENABLE_OPAQUE_POINTERS_COMPUTE.
  if (__IGC_OPAQUE_POINTERS_COMPUTE_ENABLED ||
      IGC_IS_FLAG_ENABLED(EnableOpaquePointersBackend))
    Opts.EnableOpaquePointers = true;

  Opts.DepressurizerGRFThreshold =
      IGC_GET_FLAG_VALUE(VCDepressurizerGRFThreshold);
  Opts.DepressurizerFlagGRFTolerance =
      IGC_GET_FLAG_VALUE(VCDepressurizerFlagGRFTolerance);
}

static void adjustKernelMetrics(vc::CompileOptions &Opts) {
  if (IGC_IS_FLAG_ENABLED(EnableKernelCostInfo))
    Opts.CollectCostInfo = true;
}

static void adjustDumpOptions(vc::CompileOptions &Opts) {
  if (IGC_IS_FLAG_ENABLED(ShaderDumpEnable)) {
    Opts.DumpIR = true;
    Opts.DumpIsa = true;
    Opts.DumpAsm = true;
    Opts.DumpDebugInfo = true;
  }

  if (IGC_IS_FLAG_ENABLED(PrintInstOffsetInShaderDumpAsm))
    Opts.DumpInstOffset = true;
}

static void adjustHashOptions(vc::CompileOptions &Opts,
                              const ShaderHash &Hash) {
  Opts.EnableHashMovs =
      IGC_IS_FLAG_DISABLED(ForceDisableShaderDebugHashCodeInKernel) &&
      IGC_IS_FLAG_ENABLED(ShaderDebugHashCodeInKernel);
  Opts.EnableHashMovsAtPrologue = IGC_IS_FLAG_ENABLED(EnableHashMovsAtPrologue);
  Opts.AsmHash = Hash.getAsmHash();
}

static void adjustOptions(const IGC::CPlatform &IGCPlatform,
                          TC::TB_DATA_FORMAT DataFormat,
                          vc::CompileOptions &Opts, BuildDiag &Diag,
                          const ShaderHash &Hash) {
  adjustPlatform(IGCPlatform, Opts);
  adjustFileType(DataFormat, Opts);
  adjustOptLevel(Opts);
  adjustDumpOptions(Opts);
  adjustStackCalls(Opts, Diag);
  adjustDebugStrippingPolicy(Opts);
  adjustHashOptions(Opts, Hash);

  adjustTransformationsAndOptimizations(Opts);
  adjustKernelMetrics(Opts);
}

static void setErrorMessage(llvm::StringRef ErrorMessage,
                            TC::STB_TranslateOutputArgs &OutputArgs) {
  OutputArgs.ErrorString = ErrorMessage.str();
}

// Similar to ShaderHashOCL though reinterpretation is hidden inside
// iStdLib so probably it will be safer (to use more specialized things).
static ShaderHash getShaderHash(llvm::ArrayRef<char> Input) {
  ShaderHash Hash;
  Hash.asmHash = iSTD::HashFromBuffer(Input.data(), Input.size());
  return Hash;
}

static void dumpInputData(vc::ShaderDumper &Dumper, llvm::StringRef ApiOptions,
                          llvm::StringRef InternalOptions,
                          llvm::ArrayRef<char> Input, bool IsRaw) {
  if (!IGC_IS_FLAG_ENABLED(ShaderDumpEnable))
    return;

  Dumper.dumpText(ApiOptions, IsRaw ? "options_raw" : "options");
  Dumper.dumpText(InternalOptions,
                  IsRaw ? "internal_options_raw" : "internal_options");
  Dumper.dumpBinary(Input, IsRaw ? "igc_input_raw" : "igc_input", "spv");
}

static bool tryAddAuxiliaryOptions(llvm::StringRef AuxOpt,
                                   llvm::StringRef InOpt,
                                   std::string &Storage) {
  if (AuxOpt.empty())
    return false;

  Storage.clear();
  Storage.append(InOpt.data(), InOpt.size())
      .append(" ")
      .append(AuxOpt.data(), AuxOpt.size());
  return true;
}

// Parse initial options dumping all needed data.
// Return structure that describes compilation setup (CompileOptions).
// FIXME: payload decoding requires modification of input data so make
// it reference until the problem with option passing from FE to BE is
// solved in more elegant way.
static llvm::Expected<vc::CompileOptions>
parseOptions(vc::ShaderDumper &Dumper, llvm::StringRef ApiOptions,
             llvm::StringRef InternalOptions, llvm::ArrayRef<char> &Input) {
  auto RawInputDumper = IGCLLVM::make_scope_exit([=, &Dumper]() {
    dumpInputData(Dumper, ApiOptions, InternalOptions, Input, /*IsRaw=*/true);
  });

  std::string ApiOptionsHolder;
  std::string InternalOptionsHolder;
  auto LegacyPayload = tryExtractPayload(Input.data(), Input.size());
  if (LegacyPayload.IsValid) {
    ApiOptionsHolder = "-vc-codegen";
    ApiOptionsHolder.append(" ");
    ApiOptionsHolder.append(LegacyPayload.VCApiOpts.str());
    ApiOptions = ApiOptionsHolder;

    InternalOptionsHolder = InternalOptions.str();
    InternalOptionsHolder.append(" ");
    InternalOptionsHolder.append(LegacyPayload.VCInternalOpts.str());
    InternalOptions = InternalOptionsHolder;

    Input = Input.take_front(static_cast<size_t>(LegacyPayload.IRSize));
  }

  std::string AuxApiOptions;
  std::string AuxInternalOptions;
  if (tryAddAuxiliaryOptions(IGC_GET_REGKEYSTRING(VCApiOptions), ApiOptions,
                             AuxApiOptions))
    ApiOptions = {AuxApiOptions.data(), AuxApiOptions.size()};
  if (tryAddAuxiliaryOptions(IGC_GET_REGKEYSTRING(VCInternalOptions),
                             InternalOptions, AuxInternalOptions))
    InternalOptions = {AuxInternalOptions.data(), AuxInternalOptions.size()};

  auto InputDumper = IGCLLVM::make_scope_exit([=, &Dumper]() {
    dumpInputData(Dumper, ApiOptions, InternalOptions, Input, /*IsRaw=*/false);
  });

  const bool IsStrictParser = IGC_GET_FLAG_VALUE(VCStrictOptionParser);
  auto ExpOptions =
      vc::ParseOptions(ApiOptions, InternalOptions, IsStrictParser);
  if (ExpOptions.errorIsA<vc::NotVCError>()) {
    RawInputDumper.release();
    InputDumper.release();
  }
  if (ExpOptions)
    ExpOptions->ApiOptions = ApiOptions.str();
  return ExpOptions;
}

// Returns whether the modules were successfully obtained.
template <enum vc::bif::RawKind Printf32, enum vc::bif::RawKind Printf64>
bool fillPrintfData(vc::ExternalData &ExtData) {
  ExtData.VCPrintf32BIFModule = getVCModuleBuffer<Printf32>();
  if (!ExtData.VCPrintf32BIFModule)
    return false;
  ExtData.VCPrintf64BIFModule = getVCModuleBuffer<Printf64>();
  return static_cast<bool>(ExtData.VCPrintf64BIFModule);
}

static std::optional<vc::ExternalData>
fillExternalData(vc::BinaryKind Binary, llvm::StringRef CPUStr,
                 llvm::ArrayRef<const char *> VISALTOStrings,
                 llvm::ArrayRef<const char *> DirectCallFunctions) {
  vc::ExternalData ExtData;
  switch (Binary) {
  case vc::BinaryKind::CM:
    if (!fillPrintfData<vc::bif::RawKind::PrintfCM32,
                        vc::bif::RawKind::PrintfCM64>(ExtData))
      return {};
    break;
  case vc::BinaryKind::ZE:
    if (!fillPrintfData<vc::bif::RawKind::PrintfZE32,
                        vc::bif::RawKind::PrintfZE64>(ExtData))
      return {};
    break;
  default:
    IGC_ASSERT_EXIT_MESSAGE(0, "Unknown binary format");
  }
  ExtData.VCBuiltinsBIFModule =
      getVCModuleBufferForArch<vc::bif::RawKind::Builtins>(CPUStr);
  if (!ExtData.VCBuiltinsBIFModule)
    return {};
  ExtData.VCSPIRVBuiltinsBIFModule =
      getVCModuleBuffer<vc::bif::RawKind::SPIRVBuiltins>();
  if (!ExtData.VCSPIRVBuiltinsBIFModule)
    return {};

  ExtData.VISALTOStrings = VISALTOStrings;
  ExtData.DirectCallFunctions = DirectCallFunctions;

  return std::move(ExtData);
}

static void dumpPlatform(const vc::CompileOptions &Opts, PLATFORM Platform,
                         vc::ShaderDumper &Dumper) {
#if defined(_DEBUG) || defined(_INTERNAL)
  if (!IGC_IS_FLAG_ENABLED(ShaderDumpEnable))
    return;

  std::ostringstream Os;
  auto Core = Platform.eDisplayCoreFamily;
  auto RenderCore = Platform.eRenderCoreFamily;
  auto Product = Platform.eProductFamily;
  auto RevId = Platform.usRevId;

  Os << "NEO passed: DisplayCore = " << Core << ", RenderCore = " << RenderCore
     << ", Product = " << Product << ", Revision = " << RevId << "\n";
  Os << "IGC translated into: "
     << (Opts.CPUStr.empty() ? "(empty)" : Opts.CPUStr) << ", " << Opts.RevId
     << "\n";

  Dumper.dumpText(Os.str(), "platform.be");
#endif
}

static llvm::Expected<bool>
translateBuild(const TC::STB_TranslateInputArgs *InputArgs,
               TC::STB_TranslateOutputArgs *OutputArgs,
               TC::TB_DATA_FORMAT InputDataFormatTemp,
               const IGC::CPlatform &IGCPlatform,
               float ProfilingTimerResolution, llvm::raw_ostream &BuildLogOut) {
  llvm::StringRef ApiOptions{InputArgs->pOptions, InputArgs->OptionsSize};
  llvm::StringRef InternalOptions{InputArgs->pInternalOptions,
                                  InputArgs->InternalOptionsSize};
  llvm::ArrayRef<char> Input{InputArgs->pInput, InputArgs->InputSize};

  const auto Hash = getShaderHash(Input);
  auto Dumper = IGC_IS_FLAG_ENABLED(ShaderDumpEnable)
                    ? vc::createVC_IGCFileDumper(Hash)
                    : vc::createDefaultShaderDumper();
  BuildDiag Diag(BuildLogOut);

  // Parse and adjust VC options passed by a user and a runtime.
  auto ExpOptions = parseOptions(*Dumper, ApiOptions, InternalOptions, Input);
  if (!ExpOptions)
    return ExpOptions.takeError();
  vc::CompileOptions &Opts = ExpOptions.get();
  adjustOptions(IGCPlatform, InputDataFormatTemp, Opts, Diag, Hash);

  if (Opts.HasUserLLVMOptions && !Opts.IsAheadOfTime) {
    constexpr const char *Msg =
        "LLVM options set via -llvm-options are process-wide and may affect "
        "other compilations running concurrently in the same process";
    Diag.addWarning(Msg);
#ifdef NDEBUG
    // Debug builds already echo the whole build log to stderr.
    llvm::errs() << "warning: " << Msg << "\n";
#endif // NDEBUG
  }

  dumpPlatform(Opts, IGCPlatform.getPlatformInfo(), *Dumper);

  if (Opts.CPUStr.empty())
    return llvm::make_error<vc::OptionError>("Unknown target platform", false);

  if (IGC_IS_FLAG_ENABLED(ShaderOverride))
    Opts.ShaderOverrider =
        vc::createVC_IGCShaderOverrider(Hash, IGCPlatform.getPlatformInfo());

  Opts.Dumper = std::move(Dumper);

  llvm::ArrayRef<const char *> VISALTOStrings{InputArgs->pVISAAsmToLinkArray,
                                              InputArgs->NumVISAAsmsToLink};
  llvm::ArrayRef<const char *> DirectCallFunctions{
      InputArgs->pDirectCallFunctions, InputArgs->NumDirectCallFunctions};

  auto ExtData = fillExternalData(Opts.Binary, Opts.CPUStr, VISALTOStrings,
                                  DirectCallFunctions);
  if (!ExtData)
    return llvm::make_error<vc::BifLoadingError>();

  llvm::ArrayRef<uint32_t> SpecConstIds{InputArgs->pSpecConstantsIds,
                                        InputArgs->SpecConstantsSize};
  llvm::ArrayRef<uint64_t> SpecConstValues{InputArgs->pSpecConstantsValues,
                                           InputArgs->SpecConstantsSize};

  vc::ExternalData &extDataValue = ExtData.value();

  auto ExpOutput = vc::Compile(Input, Opts, extDataValue, SpecConstIds,
                               SpecConstValues, BuildLogOut);
  if (!ExpOutput)
    return ExpOutput.takeError();
  auto &CompileResult = ExpOutput.get();

  vc::CGen8CMProgram CMProgram{Opts, IGCPlatform.getPlatformInfo(), Input};
  vc::createBinary(CMProgram, CompileResult);

  if (Opts.Binary == vc::BinaryKind::ZE) {
    auto &ProgramBinary = OutputArgs->Output;
    llvm::raw_svector_ostream ProgramBinaryOS{ProgramBinary};
    CMProgram.GetZEBinary(ProgramBinaryOS, CompileResult.PointerSizeInBytes);

    if (CMProgram.HasErrors())
      return CMProgram.GetError();

    if (IGC_IS_FLAG_ENABLED(ShaderDumpEnable))
      Opts.Dumper->dumpBinary(ProgramBinary, "", "progbin");
  } else {
    IGC_ASSERT_EXIT_MESSAGE(0, "Unknown binary format");
  }

  return true;
}

std::error_code vc::translateBuild(const TC::STB_TranslateInputArgs *InputArgs,
                                   TC::STB_TranslateOutputArgs *OutputArgs,
                                   TC::TB_DATA_FORMAT InputDataFormatTemp,
                                   const IGC::CPlatform &IGCPlatform,
                                   float ProfilingTimerResolution) {
  std::string BuildLog;
  llvm::raw_string_ostream BuildLogOut(BuildLog);

  auto R = ::translateBuild(InputArgs, OutputArgs, InputDataFormatTemp,
                            IGCPlatform, ProfilingTimerResolution, BuildLogOut);
  IGC_ASSERT(OutputArgs->ErrorString.empty());

  std::error_code Status;
  if (!R)
    llvm::handleAllErrors(
        R.takeError(), [&Status, &BuildLogOut](const llvm::ErrorInfoBase &EI) {
          Status = EI.convertToErrorCode();
          BuildLogOut << EI.message() << "\n";
        });

  if (!BuildLog.empty()) {
#ifndef NDEBUG
    llvm::errs() << BuildLog;
#endif // NDEBUG
    setErrorMessage(BuildLog, *OutputArgs);
  }

  return Status;
}
