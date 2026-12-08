/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#include "Compiler/CISACodeGen/StaticCallCounts.hpp"
#include "Probe/Assertion.h"
#include "llvmWrapper/Support/BlockFrequency.h"
#include "common/LLVMWarningsPush.hpp"
#include "llvm/ADT/SCCIterator.h"
#include "llvm/ADT/STLExtras.h"
#include "llvm/ADT/SmallPtrSet.h"
#include "llvm/ADT/SmallVector.h"
#include "llvm/Analysis/BlockFrequencyInfo.h"
#include "llvm/Analysis/CallGraph.h"
#include "llvm/IR/Instructions.h"
#include "llvm/IR/Module.h"
#include "common/LLVMWarningsPop.hpp"
#include <vector>

using namespace llvm;
using Scaled64 = ScaledNumber<uint64_t>;

namespace IGC {

void collectRelativeBlockFrequencies(Function &F, const BlockFrequencyInfo &BFI, RelativeBlockFrequencies &BlockFreqs) {
  Scaled64 EntryFreq(IGCLLVM::getFrequency(BFI.getEntryFreq()), 0);
  IGC_ASSERT(EntryFreq != 0);
  for (BasicBlock &BB : F)
    BlockFreqs[&BB] = Scaled64(BFI.getBlockFreq(&BB).getFrequency(), 0) / EntryFreq;
}

static uint64_t initialCount(const Function &F) {
  constexpr uint64_t DefaultCount = 10, InlineCount = 15, ColdCount = 5;
  if (F.hasFnAttribute(llvm::Attribute::AlwaysInline) || F.hasFnAttribute(llvm::Attribute::InlineHint))
    return InlineCount;
  if (F.hasLocalLinkage() && llvm::all_of(F.users(), [](const User *U) { return isa<CallInst, InvokeInst>(U); }))
    return 0;
  if (F.hasFnAttribute(llvm::Attribute::Cold) || F.hasFnAttribute(llvm::Attribute::NoInline))
    return ColdCount;
  return DefaultCount;
}

DenseMap<Function *, Scaled64> computeStaticFunctionFrequencies(Module &M, const RelativeBlockFrequencies &BlockFreqs) {
  DenseMap<Function *, Scaled64> Counts;
  for (Function &F : M)
    if (!F.isDeclaration())
      Counts[&F] = Scaled64(initialCount(F), 0);

  CallGraph CG(M);
  SmallVector<std::vector<CallGraphNode *>> SCCs;
  for (auto I = scc_begin(&CG); !I.isAtEnd(); ++I)
    SCCs.push_back(*I);

  for (const auto &SCC : llvm::reverse(SCCs)) {
    SmallPtrSet<CallGraphNode *, 8> InSCC(SCC.begin(), SCC.end());
    // Apply recursive contributions together before forwarding counts to other SCCs.
    DenseMap<Function *, Scaled64> InnerCounts;
    for (bool Internal : {true, false}) {
      auto &Dest = Internal ? InnerCounts : Counts;
      for (CallGraphNode *Node : SCC) {
        for (const auto &Edge : *Node) {
          Function *Callee = Edge.second->getFunction();
          if (!Edge.first || !Callee || Callee->isDeclaration() || InSCC.contains(Edge.second) != Internal)
            continue;
          auto *Call = cast<CallBase>(*Edge.first);
          Dest[Callee] += BlockFreqs.lookup(Call->getParent()) * Counts[Call->getCaller()];
        }
      }
      if (Internal)
        for (const auto &Entry : InnerCounts)
          Counts[Entry.first] += Entry.second;
    }
  }
  return Counts;
}

} // namespace IGC
