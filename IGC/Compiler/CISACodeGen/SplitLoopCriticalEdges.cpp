/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

// Runs before LoopRotate in place of BreakCriticalEdges (EnableSplitLoopCriticalEdges=0 runs BreakCriticalEdges
// instead), and splits only the critical edges of loops that LoopRotate and LoopUnroll depend on. BreakCriticalEdges
// splits every critical edge in the function, and the empty blocks it adds inside loop bodies inflate the loop sizes
// the unroller sees. Two kinds of edges are split:
//
// 1. Back-edges. LoopRotate does not rotate a loop whose latch already exits: it treats the loop as rotated, unless the
// latch was just simplified or a header phi is only used through the header's exit. A loop tested at both the top and
// the bottom (header and latch both exiting) is therefore left with its exit test in the header. Splitting the latch's
// back-edge gives such a loop an unconditional latch, so LoopRotate moves the header's test to the bottom.
//
// 2. Exit edges (EnableSplitSharedLoopExits), of loops whose exiting blocks all branch to one exit block, when one of
// them has a constant exit count. LoopSimplify, which every loop pass adaptor runs first (LICM, IndVarSimplify,
// LoopUnroll), merges the exit tests of such a loop into one test (FoldBranchToCommonDest). SCEV cannot compute the
// exit count of the merged test, so a constant trip count loop with an early exit
// (for (i = 0; i < 20; i++) { ...; if (c) break; }) is no longer fully unrolled. LoopRotate gives every exiting block
// its own exit block when it keeps the rotated loop's guard, but not when it folds the guard, which it does for exactly
// these constant trip counts. The new blocks are outside the loop, so they do not change the loop size seen by the
// unroller.

#include "Compiler/CISACodeGen/SplitLoopCriticalEdges.h"
#include "Compiler/IGCPassSupport.h"
#include "Compiler/InitializePasses.h"
#include "common/igc_regkeys.hpp"
#include "Probe/Assertion.h"

#include "common/LLVMWarningsPush.hpp"
#include <llvm/ADT/STLExtras.h>
#include <llvm/ADT/SmallVector.h>
#include <llvm/Analysis/CFG.h>
#include <llvm/Analysis/LoopInfo.h>
#include <llvm/Analysis/ScalarEvolution.h>
#include <llvm/Analysis/ScalarEvolutionExpressions.h>
#include <llvm/IR/Dominators.h>
#include <llvm/IR/Function.h>
#include <llvm/IR/Instructions.h>
#include <llvm/Pass.h>
#include <llvm/Transforms/Utils/BasicBlockUtils.h>
#include "common/LLVMWarningsPop.hpp"
#include "llvmWrapper/IR/InstrTypes.h"
#include "llvmWrapper/IR/Instructions.h"

#include <utility>

using namespace llvm;
using namespace IGC;

namespace IGC {

class SplitLoopCriticalEdges : public FunctionPass {
public:
  static char ID;

  SplitLoopCriticalEdges() : FunctionPass(ID) {
    initializeSplitLoopCriticalEdgesPass(*PassRegistry::getPassRegistry());
  }

  bool runOnFunction(Function &F) override;

  void getAnalysisUsage(AnalysisUsage &AU) const override {
    AU.addRequired<DominatorTreeWrapperPass>();
    AU.addRequired<LoopInfoWrapperPass>();
    AU.addRequired<ScalarEvolutionWrapperPass>();
    AU.addPreserved<DominatorTreeWrapperPass>();
    AU.addPreserved<LoopInfoWrapperPass>();
  }

  StringRef getPassName() const override { return "SplitLoopCriticalEdges"; }
};

// Returns the exit block shared by all of L's exiting blocks when one of them has a constant exit count, and the
// exit tests could therefore be merged into one whose exit count SCEV cannot compute. Returns null otherwise.
static BasicBlock *getSharedExitOfConstantExitCount(Loop *L, ScalarEvolution &SE,
                                                    SmallVectorImpl<BasicBlock *> &ExitingBlocks) {
  L->getExitingBlocks(ExitingBlocks);
  if (ExitingBlocks.size() < 2)
    return nullptr;
  BasicBlock *Exit = L->getUniqueExitBlock();
  if (!Exit || Exit->isEHPad())
    return nullptr;
  // SplitBlockPredecessors cannot redirect these terminators (LoopSimplify skips them the same way).
  if (any_of(ExitingBlocks, [](BasicBlock *BB) {
        Instruction *Term = BB->getTerminator();
        return isa<IndirectBrInst>(Term) || isa<CallBrInst>(Term);
      }))
    return nullptr;
  if (none_of(ExitingBlocks, [&](BasicBlock *BB) { return isa<SCEVConstant>(SE.getExitCount(L, BB)); }))
    return nullptr;
  return Exit;
}

bool SplitLoopCriticalEdges::runOnFunction(Function &F) {
  if (skipFunction(F))
    return false;

  auto &LI = getAnalysis<LoopInfoWrapperPass>().getLoopInfo();
  auto &DT = getAnalysis<DominatorTreeWrapperPass>().getDomTree();
  auto &SE = getAnalysis<ScalarEvolutionWrapperPass>().getSE();
  const bool SplitSharedExits = IGC_IS_FLAG_ENABLED(EnableSplitSharedLoopExits);

  // Collect first: splitting changes the latch, and the loop list must not change while it is walked.
  SmallVector<std::pair<BasicBlock *, BasicBlock *>, 8> Edges;
  // (exiting block, shared exit block): each exiting block gets its own exit block. (Leaving one exiting block on the
  // shared block would not save a block: LoopSimplify gives it a dedicated exit block anyway.)
  SmallVector<std::pair<BasicBlock *, BasicBlock *>, 8> ExitEdges;
  for (Loop *L : LI.getLoopsInPreorder()) {
    if (SplitSharedExits) {
      SmallVector<BasicBlock *, 4> ExitingBlocks;
      if (BasicBlock *Exit = getSharedExitOfConstantExitCount(L, SE, ExitingBlocks))
        for (BasicBlock *Exiting : ExitingBlocks)
          ExitEdges.push_back({Exiting, Exit});
    }

    BasicBlock *Header = L->getHeader();
    BasicBlock *Latch = L->getLoopLatch();
    // Several back-edges: LoopSimplify, which LoopRotate requires, gives such a loop an unconditional latch, which
    // does not block rotation (LoopCanonicalization above already does the same). A single-block loop is already
    // tested at the bottom.
    if (!Latch || Latch == Header)
      continue;
    IGCLLVM::TerminatorInst *LatchTerm = Latch->getTerminator();
    if (!isa<IGCLLVM::CondBrInst>(LatchTerm))
      continue;
    // A loop whose header does not exit is never rotated, and one whose latch does not exit already gets rotated.
    if (!L->isLoopExiting(Header) || !L->isLoopExiting(Latch))
      continue;
    // Only a critical back-edge needs a new block.
    if (!isCriticalEdge(LatchTerm, Header))
      continue;
    Edges.push_back({Latch, Header});
  }

  for (auto &[Latch, Header] : Edges)
    SplitCriticalEdge(Latch, Header, CriticalEdgeSplittingOptions(&DT, &LI));

  for (auto &[Exiting, Exit] : ExitEdges) {
    // No edge is collected twice: an edge leaving both an inner and an outer loop whose exits are all shared would
    // mean that the inner loop cannot reach the outer loop's latch.
    IGC_ASSERT(is_contained(predecessors(Exit), Exiting));
    SplitBlockPredecessors(Exit, {Exiting}, ".loopexit.split", &DT, &LI, /*MSSAU=*/nullptr, /*PreserveLCSSA=*/true);
  }
  return !Edges.empty() || !ExitEdges.empty();
}

FunctionPass *createSplitLoopCriticalEdgesPass() { return new SplitLoopCriticalEdges(); }

} // namespace IGC

char SplitLoopCriticalEdges::ID = 0;

#define PASS_FLAG "igc-split-loop-critical-edges"
#define PASS_LABEL "Split only the loop critical edges that LoopRotate and LoopUnroll depend on"
#define PASS_CFG_ONLY false
#define PASS_ANALYSIS false
IGC_INITIALIZE_PASS_BEGIN(SplitLoopCriticalEdges, PASS_FLAG, PASS_LABEL, PASS_CFG_ONLY, PASS_ANALYSIS)
IGC_INITIALIZE_PASS_DEPENDENCY(DominatorTreeWrapperPass)
IGC_INITIALIZE_PASS_DEPENDENCY(LoopInfoWrapperPass)
IGC_INITIALIZE_PASS_DEPENDENCY(ScalarEvolutionWrapperPass)
IGC_INITIALIZE_PASS_END(SplitLoopCriticalEdges, PASS_FLAG, PASS_LABEL, PASS_CFG_ONLY, PASS_ANALYSIS)
