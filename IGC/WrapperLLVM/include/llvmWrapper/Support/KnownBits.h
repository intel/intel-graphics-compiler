/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#ifndef IGCLLVM_SUPPORT_KNOWNBITS_H
#define IGCLLVM_SUPPORT_KNOWNBITS_H

#include "IGC/common/LLVMWarningsPush.hpp"
#include "llvm/Config/llvm-config.h"
#include "llvm/Support/KnownBits.h"
#include "IGC/common/LLVMWarningsPop.hpp"

namespace IGCLLVM {
inline llvm::KnownBits commonBits(const llvm::KnownBits &LHS, const llvm::KnownBits &RHS) {
#if LLVM_VERSION_MAJOR >= 17
  return LHS.intersectWith(RHS);
#else
  return llvm::KnownBits::commonBits(LHS, RHS);
#endif
}
} // namespace IGCLLVM

#endif
