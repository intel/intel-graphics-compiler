/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#ifndef IGCLLVM_ANALYSIS_LOOPINFO_H
#define IGCLLVM_ANALYSIS_LOOPINFO_H

#include "IGC/common/LLVMWarningsPush.hpp"
#include "llvm/Config/llvm-config.h"
#include "llvm/ADT/SmallVector.h"
#include "llvm/Analysis/LoopInfo.h"
#include "IGC/common/LLVMWarningsPop.hpp"

namespace IGCLLVM {

inline void getExitEdges(const llvm::LoopInfo &LI, const llvm::Loop &L,
                         llvm::SmallVectorImpl<std::pair<llvm::BasicBlock *, llvm::BasicBlock *>> &ExitEdges) {
#if LLVM_VERSION_MAJOR >= 24
  LI.getExitEdges(L, ExitEdges);
#else
  (void)LI;
  L.getExitEdges(ExitEdges);
#endif
}

} // namespace IGCLLVM

#endif // IGCLLVM_ANALYSIS_LOOPINFO_H
