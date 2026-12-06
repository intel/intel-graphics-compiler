/*========================== begin_copyright_notice ============================

Copyright (C) 2017-2021 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#pragma once

#include "inc/common/sku_wa.h"
#include "usc.h"
#include "3d/common/iStdLib/types.h"

/*****************************************************************************\
STRUCT: S3DRender
\*****************************************************************************/
struct S3DRenderUnitCapabilities {
  unsigned int IsBarycentricInterpolationSupported : 1; // BIT(0)
  unsigned int IsInstructionCompactionSupported : 1;    // BIT(1)
  unsigned int : 14;
};

/*****************************************************************************\
STRUCT: S3DDataPort
\*****************************************************************************/
struct S3DDataPortCapabilities {
  unsigned int OwordBlockTypes;
  unsigned int OwordBlockCount[3];
  unsigned int OwordDualBlockTypes;
  unsigned int OwordDualBlockCount[2];
};

/*****************************************************************************\
STRUCT: S3DKernelHardwareCapabilities
\*****************************************************************************/
struct S3DKernelHardwareCapabilities {
  unsigned int SliceCount;
  unsigned int SubSliceCount;
  unsigned int ThreadCount;
  unsigned int EUCount;
  unsigned int EUCountPerSubSlice;
  unsigned int EUThreadsPerEU;
  unsigned int EUCountPerPoolMax;
  unsigned int KernelPointerAlignSize;
  unsigned int CsrSizeInMb;
};

namespace IGC {
/*****************************************************************************\
STRUCT: S3DHardwareCapabilities
\*****************************************************************************/
struct SCompilerHwCaps {
  unsigned int VertexShaderThreads;
  unsigned int VertexShaderThreadsPosh;
  unsigned int HullShaderThreads;
  unsigned int DomainShaderThreads;
  unsigned int GeometryShaderThreads;
  unsigned int PixelShaderThreadsWindowerRange;
  unsigned int MediaShaderThreads;
  unsigned int SharedLocalMemoryBlockSize;

  S3DKernelHardwareCapabilities KernelHwCaps;
};

struct OCLCaps {
  // minimal value for CL_DEVICE_MAX_PARAMETER_SIZE specified by OpenCL spec
  static const unsigned MINIMAL_MAX_PARAMETER_SIZE = 1024;

  // maximum total size (in bytes) of explicit kernel arguments when those over
  // MaxPushedParameterSize are pulled from memory
  static const unsigned MAX_PULLED_PARAMETER_SIZE = 32 * 1024;

  // Push budget: maximum size (in bytes) of explicit kernel arguments loaded to GRFs by the payload
  // prologue; without pulling it is also the maximum total size of explicit kernel arguments.
  uint32_t MaxPushedParameterSize = 2048;
};

class CPlatform;

void SetCompilerCaps(const SUscSkuFeatureTable *pSkuFeatureTable, CPlatform *platform);
void SetCompilerCaps(SKU_FEATURE_TABLE *pSkuFeatureTable, CPlatform *platform);

// Explicit kernel arguments over the push budget can be pulled from memory
bool SupportsPullingKernelArguments(const PLATFORM &platform);
// Max total size of explicit kernel arguments reported to the runtime
uint32_t GetReportedMaxOCLParamSize(const PLATFORM &platform, const OCLCaps &caps);

} // namespace IGC
