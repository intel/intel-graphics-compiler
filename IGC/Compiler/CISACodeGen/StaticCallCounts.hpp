/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/
#ifndef _CISA_STATICCALLCOUNTS_HPP_
#define _CISA_STATICCALLCOUNTS_HPP_

#include "common/LLVMWarningsPush.hpp"
#include "llvm/ADT/DenseMap.h"
#include "llvm/Support/ScaledNumber.h"
#include "common/LLVMWarningsPop.hpp"

namespace llvm {
class BasicBlock;
class BlockFrequencyInfo;
class Function;
class Module;
} // namespace llvm

namespace IGC {

using RelativeBlockFrequencies = llvm::DenseMap<const llvm::BasicBlock *, llvm::ScaledNumber<uint64_t>>;

void collectRelativeBlockFrequencies(llvm::Function &F, const llvm::BlockFrequencyInfo &BFI,
                                     RelativeBlockFrequencies &BlockFreqs);
llvm::DenseMap<llvm::Function *, llvm::ScaledNumber<uint64_t>>
computeStaticFunctionFrequencies(llvm::Module &M, const RelativeBlockFrequencies &BlockFreqs);

} // namespace IGC

#endif // _CISA_STATICCALLCOUNTS_HPP_
