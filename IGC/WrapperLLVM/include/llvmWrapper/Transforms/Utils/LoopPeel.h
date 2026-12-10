/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#ifndef IGCLLVM_TRANSFORMS_UTILS_LOOPPEEL_H
#define IGCLLVM_TRANSFORMS_UTILS_LOOPPEEL_H

#include "common/LLVMWarningsPush.hpp"
#include <llvm/Config/llvm-config.h>
#include <llvm/Transforms/Utils/LoopPeel.h>
#include "common/LLVMWarningsPop.hpp"

namespace IGCLLVM {
// Peel leading iterations; the caller must first establish canPeel(L).
inline bool peelLoop(llvm::Loop *L, unsigned PeelCount, llvm::LoopInfo *LI, llvm::ScalarEvolution *SE,
                     llvm::DominatorTree &DT, llvm::AssumptionCache *AC, bool PreserveLCSSA) {
#if LLVM_VERSION_MAJOR >= 16
  llvm::ValueToValueMapTy VMap;
#if LLVM_VERSION_MAJOR >= 23
  llvm::peelLoop(L, PeelCount, /*PeelLast=*/false, LI, SE, DT, AC, PreserveLCSSA, VMap);
  return true;
#elif LLVM_VERSION_MAJOR >= 21
  return llvm::peelLoop(L, PeelCount, /*PeelLast=*/false, LI, SE, DT, AC, PreserveLCSSA, VMap);
#else
  return llvm::peelLoop(L, PeelCount, LI, SE, DT, AC, PreserveLCSSA, VMap);
#endif
#else
  return llvm::peelLoop(L, PeelCount, LI, SE, DT, AC, PreserveLCSSA);
#endif
}
} // namespace IGCLLVM

#endif
