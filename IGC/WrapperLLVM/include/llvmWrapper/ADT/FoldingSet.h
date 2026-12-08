/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#ifndef IGCLLVM_ADT_FOLDINGSET_H
#define IGCLLVM_ADT_FOLDINGSET_H

#include "IGC/common/LLVMWarningsPush.hpp"
#include "llvm/ADT/FoldingSet.h"
#include "IGC/common/LLVMWarningsPop.hpp"

namespace IGCLLVM {
template <typename T> T *getOrInsert(llvm::FoldingSet<T> &Set, T *N) {
#if LLVM_VERSION_MAJOR >= 24
  return Set.getOrInsert(N);
#else
  return Set.GetOrInsertNode(N);
#endif
}
} // namespace IGCLLVM

#endif
