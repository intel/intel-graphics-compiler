/*========================== begin_copyright_notice ============================

Copyright (C) 2022 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#include "GenerateFrequencyData.hpp"
#include "Compiler/CISACodeGen/StaticCallCounts.hpp"
#include "Compiler/IGCPassSupport.h"
#include "common/igc_regkeys.hpp"

#include <llvm/IR/Module.h>
#include <llvm/IR/Function.h>
#include <llvm/IR/Instructions.h>
#include <llvm/IR/InstVisitor.h>

#include <llvm/Analysis/BlockFrequencyInfo.h>
#include <llvm/Analysis/BranchProbabilityInfo.h>
#include <llvm/Analysis/LoopInfo.h>

#include <llvm/Support/ScaledNumber.h>
#include <string>

using namespace llvm;
using Scaled64 = ScaledNumber<uint64_t>;

class GenerateFrequencyData : public ModulePass {
  typedef enum {
    PGSS_IGC_DUMP_BLK = 0x1,
    PGSS_IGC_DUMP_FUNC = 0x2,
  } PGSS_DUMP_t;

public:
  static char ID;

  GenerateFrequencyData() : ModulePass(ID), M(nullptr) {
    IGC::initializeGenerateFrequencyDataPass(*PassRegistry::getPassRegistry());
  }

  bool runOnModule(Module &) override;
  void runStaticAnalysis();

  void getAnalysisUsage(AnalysisUsage &AU) const override {
    AU.setPreservesCFG();
    AU.addRequired<LoopInfoWrapperPass>();
    AU.addRequired<BranchProbabilityInfoWrapperPass>();
    AU.addRequired<BlockFrequencyInfoWrapperPass>();
  }

  void setModule(Module *m) { M = m; };

private:
  Module *M;
};

char GenerateFrequencyData::ID = 0;

#define PASS_FLAG "igc-generate-frequency-data"
#define PASS_DESC "Generate frequency data"
#define PASS_CFG_ONLY false
#define PASS_ANALYSIS false

namespace IGC {
IGC_INITIALIZE_PASS_BEGIN(GenerateFrequencyData, PASS_FLAG, PASS_DESC, PASS_CFG_ONLY, PASS_ANALYSIS)
IGC_INITIALIZE_PASS_DEPENDENCY(LoopInfoWrapperPass)
IGC_INITIALIZE_PASS_DEPENDENCY(BranchProbabilityInfoWrapperPass)
IGC_INITIALIZE_PASS_DEPENDENCY(BlockFrequencyInfoWrapperPass)
IGC_INITIALIZE_PASS_END(GenerateFrequencyData, PASS_FLAG, PASS_DESC, PASS_CFG_ONLY, PASS_ANALYSIS)
} // namespace IGC

llvm::ModulePass *IGC::createGenerateFrequencyDataPass() { return new GenerateFrequencyData(); }

bool GenerateFrequencyData::runOnModule(Module &M) {
  setModule(&M);
  runStaticAnalysis();
  return false;
}

void GenerateFrequencyData::runStaticAnalysis() {
  IGC::RelativeBlockFrequencies BlockFreqs;
  for (Function &F : *M)
    if (!F.empty())
      IGC::collectRelativeBlockFrequencies(F, getAnalysis<BlockFrequencyInfoWrapperPass>(F).getBFI(), BlockFreqs);
  auto Counts = IGC::computeStaticFunctionFrequencies(*M, BlockFreqs);
  if ((IGC_GET_FLAG_VALUE(PrintStaticProfileGuidedSpillCostAnalysis) & PGSS_IGC_DUMP_FUNC) != 0)
    for (Function &F : *M)
      if (!F.empty())
        dbgs() << F.getName().str() << " Freq: " << Counts[&F].toString() << "\n";

  LLVMContext &C = M->getContext();
  for (auto &F : M->getFunctionList()) {
    if (F.empty())
      continue;
    auto &FuncFreq = Counts[&F];

    if ((IGC_GET_FLAG_VALUE(PrintStaticProfileGuidedSpillCostAnalysis) & PGSS_IGC_DUMP_BLK) != 0)
      dbgs() << "Function frequency of " << F.getName().str() << ": " << FuncFreq.toString() << "\n";

    for (auto &B : F) {
      Scaled64 BBCount = BlockFreqs[&B] * FuncFreq;
      if ((IGC_GET_FLAG_VALUE(PrintStaticProfileGuidedSpillCostAnalysis) & PGSS_IGC_DUMP_BLK) != 0)
        dbgs() << "Block frequency of " << B.getName().str() << " " << &B << ": " << BBCount.toString() << "\n";

      Instruction *last_inst = B.getTerminator();
      if (last_inst) {
        // llvm::dbgs() << "Digits: " <<  BBCount.getDigits() << "\n";
        // llvm::dbgs() << "Scale: " << BBCount.getScale() << "\n";
        MDNode *m_node = MDNode::get(C, MDString::get(C, std::to_string(BBCount.getDigits())));
        last_inst->setMetadata("stats.blockFrequency.digits", m_node);
        m_node = MDNode::get(C, MDString::get(C, std::to_string(BBCount.getScale())));
        last_inst->setMetadata("stats.blockFrequency.scale", m_node);
      }
    }
  }
  return;
}
