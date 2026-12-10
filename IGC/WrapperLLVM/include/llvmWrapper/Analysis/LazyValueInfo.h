/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#ifndef IGCLLVM_ANALYSIS_LAZYVALUEINFO_H
#define IGCLLVM_ANALYSIS_LAZYVALUEINFO_H

#include "common/LLVMWarningsPush.hpp"
#include <llvm/Analysis/LazyValueInfo.h>
#include <llvm/Config/llvm-config.h>
#include <llvm/IR/Constants.h>
#include <llvm/IR/Instructions.h>
#include <llvm/IR/Module.h>
#include "common/LLVMWarningsPop.hpp"
#include <optional>

namespace llvm {
class TargetLibraryInfo;
}

namespace IGCLLVM {
inline llvm::LazyValueInfo createLazyValueInfo(llvm::Function &F, llvm::AssumptionCache *AC,
                                               llvm::TargetLibraryInfo *TLI) {
#if LLVM_VERSION_MAJOR >= 23
  return llvm::LazyValueInfo(&F, AC);
#elif LLVM_VERSION_MAJOR >= 18
  return llvm::LazyValueInfo(AC, &F.getParent()->getDataLayout());
#else
  return llvm::LazyValueInfo(AC, &F.getParent()->getDataLayout(), TLI);
#endif
}

inline std::optional<bool> getPredicateOnEdge(llvm::LazyValueInfo &LVI, llvm::CmpInst::Predicate Pred, llvm::Value *V,
                                              llvm::Constant *C, llvm::BasicBlock *FromBB, llvm::BasicBlock *ToBB,
                                              llvm::Instruction *CxtI = nullptr) {
  const auto Result = LVI.getPredicateOnEdge(Pred, V, C, FromBB, ToBB, CxtI);
#if LLVM_VERSION_MAJOR >= 19
  if (const auto *Known = llvm::dyn_cast_or_null<llvm::ConstantInt>(Result))
    return !Known->isZero();
#else
  if (Result != llvm::LazyValueInfo::Unknown)
    return Result == llvm::LazyValueInfo::True;
#endif
  return std::nullopt;
}
} // namespace IGCLLVM

#endif
