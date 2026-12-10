/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#ifndef IGCLLVM_ANALYSIS_LOADS_H
#define IGCLLVM_ANALYSIS_LOADS_H

#include "IGC/common/LLVMWarningsPush.hpp"
#include "llvm/Config/llvm-config.h"
#include "llvm/Analysis/Loads.h"
#include "IGC/common/LLVMWarningsPop.hpp"

namespace IGCLLVM {

inline bool isSafeToLoadUnconditionally(llvm::Value *V, llvm::Type *Ty, llvm::Align Alignment,
                                        const llvm::DataLayout &DL, llvm::Instruction *ScanFrom) {
#if LLVM_VERSION_MAJOR >= 24
  return llvm::isSafeToLoadUnconditionally(V, Ty, Alignment, llvm::SimplifyQuery(DL, ScanFrom));
#else
  return llvm::isSafeToLoadUnconditionally(V, Ty, Alignment, DL, ScanFrom);
#endif
}

} // namespace IGCLLVM

#endif // IGCLLVM_ANALYSIS_LOADS_H
