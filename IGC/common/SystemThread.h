/*========================== begin_copyright_notice ============================

Copyright (C) 2017-2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#pragma once

#ifdef _MSC_VER
#pragma warning(disable : 4005)
#endif

#include "common/LLVMWarningsPush.hpp"
#include <llvm/Support/ScaledNumber.h>
#include <llvm/Bitcode/BitcodeReader.h>
#include <llvm/Bitcode/BitcodeWriter.h>
#include <llvm/IR/LLVMContext.h>
#include <llvm/IR/Module.h>
#include <llvm/IRReader/IRReader.h>
#include <llvm/Support/Format.h>
#include <llvm/Support/MemoryBuffer.h>
#include <llvm/Support/SourceMgr.h>
#include "common/LLVMWarningsPop.hpp"

#include <vector>
#include <memory>
#include <stdint.h>

#include "usc.h"

#include "AdaptorOCL/OCL/LoadBuffer.h"
#include "Compiler/CISACodeGen/Platform.hpp"
#include "common/debug/Debug.hpp"
#include "Probe/Assertion.h"

namespace SIP {
enum SIP_ID {
  GEN10_SIP_DEBUG = 0,
  GEN10_SIP_CSR,
  GEN10_SIP_CSR_DEBUG,

  GEN10_SIP_DEBUG_BINDLESS,

  GEN11_SIP_CSR,
  GEN11_SIP_CSR_DEBUG,
  GEN11_SIP_CSR_DEBUG_BINDLESS,
  GEN11_LKF_SIP_CSR,
  GEN12_LP_CSR,
  GEN12_LP_CSR_DEBUG,
  GEN12_LP_CSR_DEBUG_BINDLESS,
  XE_HP_CSR,
  XE_HP_CSR_DEBUG,
  XE_HP_CSR_DEBUG_BINDLESS,
  XE_HPG_CSR_DEBUG,
  XE_HPG_CSR_DEBUG_BINDLESS,
  XE_HPC_CSR_DEBUG_BINDLESS,
  XE2_CSR_DEBUG_BINDLESS,
  XE2_CSR_DEBUG_BINDLESS_config128,
  XE2_CSR_DEBUG_BINDLESS_config160,
  XE3G_DEBUG_BINDLESS,
  XE3_CSR_DEBUG_BINDLESS_config_1x4,
  XE3_CSR_DEBUG_BINDLESS_config_2x6,
  XE3P_DEBUG_E64,
  XE3P_DEBUG_E64_V3_1,
  XE3P_DEBUG_BINDLESS_LEGACY,
  XE3P_CSR_DEBUG_LEGACY,
  XE3P_CSR_DEBUG_E64,
  XE3P_XPC_CSR_64B,
  XE3PLPG_DEBUG_E64,
  XE3PLPG_DEBUG_E64_config3,
  XE3PLPG_CSR_DEBUG_LEGACY,
  XE3PLPG_CSR_DEBUG_E64,
  GEN_SIP_MAX_INDEX
};

enum WMTP_DATA_SIZE {
  XE2_CSR_DEBUG_BINDLESS_config128_WMTP_DATA_SIZE = 63087744,
  XE2_CSR_DEBUG_BINDLESS_config160_WMTP_DATA_SIZE = 64408704,
  XE3_CSR_DEBUG_BINDLESS_PTL_config_1x4_WMTP_DATA_SIZE = 5213312,
  XE3_CSR_DEBUG_BINDLESS_PTL_config_2x6_WMTP_DATA_SIZE = 15631488,
  XE3P_CSR_DEBUG_BINDLESS_XE3P_WMTP_DATA_SIZE = 130954432,
  XE3PLPG_CSR_DEBUG_BINDLESS_WMTP_DATA_SIZE = 13628608,
};

enum SLM_SIZE_SUPPORTED { SLM_ANY, SLM_128 = 128, SLM_160 = 160 };

class CSystemThread {
public:
  static bool CreateSystemThreadKernel(const IGC::CPlatform &platform, const USC::SYSTEM_THREAD_MODE mode,
                                       USC::SSystemThreadKernelOutput *&pSystemThread, bool bindlessmode = false);

  static void DeleteSystemThreadKernel(USC::SSystemThreadKernelOutput *&pSystemThread);

private:
  CSystemThread(void);
};

class CGenSystemInstructionKernelProgram {
public:
  CGenSystemInstructionKernelProgram *Create(const IGC::CPlatform &platform, const USC::SYSTEM_THREAD_MODE mode,
                                             const bool bindlessMode);

  void Delete(CGenSystemInstructionKernelProgram *&pKernelProgram);

  CGenSystemInstructionKernelProgram(const USC::SYSTEM_THREAD_MODE mode);
  const unsigned int GetProgramSize() const {
    IGC_ASSERT(m_ProgramSize);
    return m_ProgramSize;
  }
  const void *GetLinearAddress() const {
    IGC_ASSERT(m_LinearAddress);
    return m_LinearAddress;
  }
  const unsigned int GetStateSaveHeaderSize() const { return m_StateSaveHeaderSize; }
  const void *GetStateSaveHeaderAddress() const { return m_StateSaveHeaderAddress; }

protected:
  unsigned int m_StateSaveHeaderSize;
  void *m_StateSaveHeaderAddress;
  unsigned int m_ProgramSize;
  void *m_LinearAddress;
  // Owns the SIP binary loaded via the SIPOverrideFilePath dev override so that
  // m_LinearAddress (which points into this buffer) stays valid for the lifetime
  // of this object and is released when the object is destroyed.
  std::unique_ptr<llvm::MemoryBuffer> m_pSIPOverrideBuffer;
};

} // namespace SIP
