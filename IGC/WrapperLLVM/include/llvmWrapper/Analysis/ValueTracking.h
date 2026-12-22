/*========================== begin_copyright_notice ============================

Copyright (C) 2024 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#ifndef IGCLLVM_ANALYSIS_VALUETRACKING_H
#define IGCLLVM_ANALYSIS_VALUETRACKING_H

#include "IGC/common/LLVMWarningsPush.hpp"
#include "llvm/Config/llvm-config.h"
#include <llvm/Analysis/ValueTracking.h>
#include <llvm/IR/ConstantRange.h>
#include <llvm/IR/InstrTypes.h>
#include <llvm/Support/KnownBits.h>
#include "IGC/common/LLVMWarningsPop.hpp"

namespace IGCLLVM {
inline llvm::Value *getUnderlyingObject(llvm::Value *V, const llvm::DataLayout &DL) {
  (void)DL;
  return llvm::getUnderlyingObject(V);
}

inline llvm::KnownBits computeKnownBits(const llvm::Value *V, const llvm::DataLayout &DL,
                                        llvm::AssumptionCache *AC = nullptr, const llvm::Instruction *CxtI = nullptr) {
#if LLVM_VERSION_MAJOR >= 22
  return llvm::computeKnownBits(V, DL, AC, CxtI);
#else
  return llvm::computeKnownBits(V, DL, 0, AC, CxtI);
#endif
}

inline llvm::KnownBits computeKnownBits(const llvm::Value *V, const llvm::DataLayout &DL, llvm::AssumptionCache *AC,
                                        const llvm::Instruction *CxtI, const llvm::DominatorTree *DT,
                                        bool UseInstrInfo = true) {
#if LLVM_VERSION_MAJOR >= 22
  return llvm::computeKnownBits(V, DL, AC, CxtI, DT, UseInstrInfo);
#elif LLVM_VERSION_MAJOR >= 17
  return llvm::computeKnownBits(V, DL, 0, AC, CxtI, DT, UseInstrInfo);
#else
  return llvm::computeKnownBits(V, DL, 0, AC, CxtI, DT, /*ORE=*/nullptr, UseInstrInfo);
#endif
}

inline bool haveNoCommonBitsSet(const llvm::Value *V1, const llvm::Value *V2, const llvm::DataLayout &DL,
                                llvm::AssumptionCache *AC = nullptr, const llvm::Instruction *CxtI = nullptr,
                                const llvm::DominatorTree *DT = nullptr) {
#if LLVM_VERSION_MAJOR >= 22
  return llvm::haveNoCommonBitsSet(V1, V2, llvm::SimplifyQuery(DL, DT, AC, CxtI));
#else
  return llvm::haveNoCommonBitsSet(V1, V2, DL, AC, CxtI, DT);
#endif
}

inline bool isDisjointOr(const llvm::Instruction *I, const llvm::DataLayout &DL, llvm::AssumptionCache *AC = nullptr,
                         const llvm::DominatorTree *DT = nullptr) {
  if (!I || I->getOpcode() != llvm::Instruction::Or)
    return false;
#if LLVM_VERSION_MAJOR >= 18
  if (llvm::cast<llvm::PossiblyDisjointInst>(I)->isDisjoint())
    return true;
#endif
  return IGCLLVM::haveNoCommonBitsSet(I->getOperand(0), I->getOperand(1), DL, AC, I, DT);
}

inline llvm::ConstantRange computeConstantRange(const llvm::Value *V, bool ForSigned,
                                                [[maybe_unused]] const llvm::DataLayout &DL, bool UseInstrInfo = true,
                                                llvm::AssumptionCache *AC = nullptr,
                                                const llvm::Instruction *CtxI = nullptr,
                                                const llvm::DominatorTree *DT = nullptr, unsigned Depth = 0) {
#if LLVM_VERSION_MAJOR >= 23
  llvm::SimplifyQuery SQ(DL, DT, AC, CtxI, UseInstrInfo);
  return llvm::computeConstantRange(V, ForSigned, SQ, Depth);
#else
  return llvm::computeConstantRange(V, ForSigned, UseInstrInfo, AC, CtxI, DT, Depth);
#endif
}

inline unsigned computeNumSignBits(const llvm::Value *V, const llvm::DataLayout &DL) {
#if LLVM_VERSION_MAJOR >= 24
  return llvm::computeNumSignBits(V, llvm::SimplifyQuery(DL));
#else
  return llvm::ComputeNumSignBits(V, DL);
#endif
}
} // namespace IGCLLVM

#endif
