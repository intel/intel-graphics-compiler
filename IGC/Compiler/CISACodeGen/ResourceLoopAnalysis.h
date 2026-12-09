/*========================== begin_copyright_notice ============================

Copyright (C) 2022 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#pragma once
#include "Compiler/CISACodeGen/WIAnalysis.hpp"
#include "Compiler/CISACodeGen/PatternMatchPass.hpp"
#include "Compiler/CISACodeGen/CVariable.hpp"
#include "Compiler/CodeGenContextWrapper.hpp"

#include "common/LLVMWarningsPush.hpp"
#include "llvm/ADT/DenseMap.h"
#include <llvm/IR/Function.h>
#include <llvm/IR/Instructions.h>
#include "llvm/Pass.h"
#include "llvm/Support/raw_ostream.h"
#include "common/LLVMWarningsPop.hpp"

namespace IGC {

// figure out when to start a loop for lane-varying resource access,
// and when to end such loop. So we can wrap around multiple lane-varying
// resource access with single loop to hide latency and save instructions
class ResourceLoopAnalysis : public llvm::FunctionPass {
public:
  enum {
    MarkResourceLoopOutside = 0,
    MarkResourceLoopStart = 1,
    MarkResourceLoopInside = 2,
    MarkResourceLoopEnd = 4,
  };

  static char ID;

  ResourceLoopAnalysis();
  ~ResourceLoopAnalysis() {}

  virtual llvm::StringRef getPassName() const override { return "Resource Loop Analysis"; }

  virtual bool runOnFunction(llvm::Function &F) override;

  virtual void getAnalysisUsage(llvm::AnalysisUsage &AU) const override {
    AU.setPreservesAll();
    AU.addRequired<WIAnalysis>();
    AU.addRequired<CodeGenContextWrapper>();
    AU.addRequired<CodeGenPatternMatch>();
  }

  void SaveStateLoopStart(ResourceDescriptor res, SamplerDescriptor samp, CVariable *f, unsigned l) {
    resource = res;
    sampler = samp;
    flag = f;
    label = l;
  }
  void ClearStateLoopEnd() {
    resource.m_resource = nullptr;
    sampler.m_sampler = nullptr;
    flag = nullptr;
    label = 0;
  }
  ResourceDescriptor &GetResourceLoopResource() { return resource; }
  SamplerDescriptor &GetResourceLoopSampler() { return sampler; }
  unsigned GetResourceLoopLabel() { return label; }
  CVariable *GetResourceLoopFlag() { return flag; }

  unsigned GetResourceLoopMarker(llvm::Instruction *inst) {
    if (LoopMap.find(inst) == LoopMap.end())
      return MarkResourceLoopOutside;
    return LoopMap[inst];
  }
  ///
  void printResourceLoops(llvm::raw_ostream &OS, llvm::Function *F = nullptr) const;

  /// Return the list of merged (MarkResourceLoopInside) instructions
  /// for a given loop-start instruction. Returns nullptr if none.
  const llvm::SmallVector<llvm::Instruction *, 4> *GetMergedInstructions(llvm::Instruction *loopStartInst) const {
    auto it = MergedInstsMap.find(loopStartInst);
    if (it == MergedInstsMap.end())
      return nullptr;
    return &it->second;
  }

private:
  CodeGenContext *CTX = nullptr;
  // analysis result
  llvm::DenseMap<llvm::Instruction *, unsigned> LoopMap;
  llvm::DenseMap<llvm::Instruction *, llvm::SmallVector<llvm::Instruction *, 4>> MergedInstsMap;
  // recording state for loop emission
  ResourceDescriptor resource;
  SamplerDescriptor sampler;
  CVariable *flag = nullptr;
  uint32_t label = 0;
  unsigned MaxResourceLoopSize = 0;
  unsigned MaxALUBetweenMemOps = 0;
  unsigned MinFuseResourceLoopSize = 0;
};

// Metadata ResourceLoopDecodeSink puts on the sends of a run it has prepared for fusion by moving decode code out of
// it. For such a run ResourceLoopAnalysis relaxes FuseResourceLoopMinSize to two sends: that threshold is tuned for
// runs that were not prepared, and a prepared run is already free of the decode code that made small runs
// unprofitable.
constexpr const char *ResourceLoopPreparedRunMD = "igc.resource.loop.prepared";

// Metadata ResourceLoopDecodeSink puts on the last send of a loop when it splits a run of exactly one send more than
// MaxFuseResourceLoopSize into a loop of one send less than the maximum and a loop of two. ResourceLoopAnalysis does
// not add the next send to a loop that ends in such a send. Without the split a run of four would be a loop of three
// and a loop of one: the same number of loops as two loops of two, with more results live at once.
constexpr const char *ResourceLoopRunEndMD = "igc.resource.loop.run.end";

llvm::FunctionPass *createResourceLoopAnalysisPass();

// Moves the dependent "decode" code of a lane-varying send (unpack, convert, scale) below the last send of
// a run of same-resource sends, so that ResourceLoopAnalysis can fuse the run into a single resource loop.
llvm::FunctionPass *createResourceLoopDecodeSinkPass();

// Merges the two arms of an if/else that sample the same non-uniform texture with different samplers into one
// sample in the dominating block, selecting the sampler per lane, so the arms need one resource loop, not two.
llvm::FunctionPass *createResourceLoopSamplerSelectPass();
} // namespace IGC
