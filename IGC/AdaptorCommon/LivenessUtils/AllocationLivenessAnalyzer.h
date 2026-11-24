/*========================== begin_copyright_notice ============================

Copyright (C) 2025 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#pragma once

#include "common/LLVMWarningsPush.hpp"
#include <llvm/ADT/DenseMap.h>
#include <llvm/ADT/DenseSet.h>
#include <llvm/ADT/SetVector.h>
#include <llvm/ADT/SmallBitVector.h>
#include <llvm/IR/Instructions.h>
#include "common/LLVMWarningsPop.hpp"

namespace llvm {
class BasicBlock;
class CallInst;
class DominatorTree;
class Instruction;
class LoopInfo;
} // namespace llvm

namespace IGC {
/// Reuse for queries on one function while its control flow and block order are unchanged.
class AllocationLivenessAnalyzer {
  using BBToIndexMapT = llvm::DenseMap<llvm::BasicBlock *, size_t>;

public:
  struct LivenessInstruction {
    const llvm::Instruction *inst = nullptr;
    size_t instIndexInBB = 0;
    size_t parentBBIndex = 0;

    LivenessInstruction() = default;
    LivenessInstruction(const llvm::Instruction *I)
        : inst(I), instIndexInBB(getInstructionIndex(I)), parentBBIndex(getBBIndex(I->getParent())) {}
    LivenessInstruction(const llvm::Instruction *I, const BBToIndexMapT &bbToIndexMap)
        : inst(I), instIndexInBB(getInstructionIndex(I)), parentBBIndex(bbToIndexMap.lookup(I->getParent())) {}
  };

  struct LivenessData {
    LivenessInstruction lifetimeStart = {};
    llvm::SmallVector<LivenessInstruction, 4> lifetimeEndInstructions;

    llvm::SmallBitVector bbIn;
    llvm::SmallBitVector bbOut;

    struct Edge {
      llvm::BasicBlock *from;
      llvm::BasicBlock *to;

      bool operator==(const Edge &other) const { return from == other.from && to == other.to; }
      bool operator!=(const Edge &other) const { return !(other == *this); }
    };

    llvm::SmallVector<Edge> lifetimeEndEdges;

    LivenessData(llvm::Instruction *allocationInstruction, llvm::SetVector<llvm::Instruction *> &&usersOfAllocation,
                 const llvm::LoopInfo &LI, const llvm::DominatorTree &DT, const BBToIndexMapT &bbToIndexMap,
                 llvm::BasicBlock *userDominatorBlock = nullptr,
                 llvm::SetVector<llvm::Instruction *> &&lifetimeLeakingUsers = {}, bool isStoredToMemory = false);

    bool OverlapsWith(const LivenessData &LD) const;
    bool ContainsInstruction(const LivenessInstruction &LI) const;
  };

  using SkipCallPredicate = bool (*)(const llvm::CallInst *);
  AllocationLivenessAnalyzer(const llvm::DominatorTree &DT, const llvm::LoopInfo &LI,
                             SkipCallPredicate skipCallHandling = nullptr)
      : DT(DT), LI(LI), SkipCallHandling(skipCallHandling) {}

  LivenessData ProcessInstruction(llvm::Instruction *I, bool includeOrigin = false);

private:
  static unsigned getInstructionIndex(const llvm::Instruction *I);
  static unsigned getBBIndex(const llvm::BasicBlock *BB);

  const llvm::DominatorTree &DT;
  const llvm::LoopInfo &LI;
  SkipCallPredicate SkipCallHandling;
  BBToIndexMapT BBToIndexMap;
};

namespace Provenance {
bool tryFindPointerOrigin(llvm::Value *ptr, llvm::SmallVectorImpl<llvm::Instruction *> &origins);
}

} // namespace IGC
