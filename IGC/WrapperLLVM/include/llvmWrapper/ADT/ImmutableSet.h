/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#ifndef IGCLLVM_ADT_IMMUTABLESET_H
#define IGCLLVM_ADT_IMMUTABLESET_H

#include "IGC/common/LLVMWarningsPush.hpp"
#include "llvm/Config/llvm-config.h"
#include "llvm/ADT/ImmutableSet.h"
#include "IGC/common/LLVMWarningsPop.hpp"

namespace IGCLLVM {

#if LLVM_VERSION_MAJOR >= 24
template <typename ValT, bool Canonicalize = true>
using ImmutableSet = llvm::ImmutableSet<ValT, llvm::ImutContainerInfo<ValT>, Canonicalize>;
#else
template <typename ValT, bool Canonicalize = true> using ImmutableSet = llvm::ImmutableSet<ValT>;
#endif

template <typename ValT, bool Canonicalize = true>
inline typename ImmutableSet<ValT, Canonicalize>::Factory makeImmutableSetFactory() {
#if LLVM_VERSION_MAJOR >= 24
  return {};
#else
  return {Canonicalize};
#endif
}

} // namespace IGCLLVM

#endif // IGCLLVM_ADT_IMMUTABLESET_H
