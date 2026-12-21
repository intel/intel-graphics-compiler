/*========================== begin_copyright_notice ============================

Copyright (C) 2024 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/
#pragma once

#include "Compiler/IGCPassSupport.h"
#include "DebugInfo/VISAIDebugEmitter.hpp"
#include "DebugInfo/VISAModule.hpp"
#include "Probe/Assertion.h"
#include "ShaderCodeGen.hpp"
#include "common/LLVMWarningsPush.hpp"
#include "llvm/Config/llvm-config.h"
#include "llvm/ADT/PostOrderIterator.h"
#include "llvm/IR/DIBuilder.h"
#include "common/LLVMWarningsPop.hpp"
#include <fstream>

using namespace IGC;

namespace IGC {

class IGCVectorizerCommon {

public:
  typedef llvm::SmallPtrSet<Instruction *, 8> ValueSet;
  typedef llvm::SmallVector<Instruction *, 8> VecArr;
  typedef llvm::SmallVector<Constant *, 8> VecConst;
  typedef llvm::SmallVector<Value *, 8> VecVal;
  typedef llvm::SmallVector<VecArr, 8> VectorSliceChain;
  typedef llvm::function_ref<bool(Use &U)> ReplaceCondition;

  struct Slice {
    unsigned int OpNum;
    VecArr Vector;
    unsigned ParentIndex;
  };

  typedef llvm::SmallVector<Slice, 32> VecOfSlices;
  typedef llvm::SmallVector<VecOfSlices, 3> Tree;
  typedef std::unordered_map<Instruction *, VecArr *> InstructionToSliceMap;

  bool checkDependencyAndTryToEliminate(VecArr &Slice, unsigned WindowSize);
  unsigned checkSIMD(llvm::Function &F, IGC::ModuleMetaData *modMD);
  void initializeLogFile(Function &F, const string &Name);
  void writeLog();

  Instruction *getMaxPoint(VecArr &Slice);
  Instruction *getMinPoint(VecArr &Slice);
  Instruction *createSplat(Value *Scalar, unsigned Width, Instruction *InsertPoint);
  unsigned getPositionInsideBB(llvm::Instruction *Inst);
  void collectPositionInsideBB(llvm::Instruction *Inst);

  bool basicCheck(VecArr &Slice);

  // contains information about instruction position inside BB
  // with relation to other instructions
  std::unordered_map<Value *, unsigned> PositionMap;

  // logging
  std::unique_ptr<std::ofstream> OutputLogFile;
  std::string LogStr;
  llvm::raw_string_ostream OutputLogStream = raw_string_ostream(LogStr);

  CodeGenContext *CGCtx = nullptr;
  WIAnalysis *WI = nullptr;
  Module *M = nullptr;
  unsigned SIMDSize = 0;
};

class IGCVectorizer : public llvm::FunctionPass, IGCVectorizerCommon {

private:
  // when we vectorize, we build a new vector chain,
  // this map contains associations between scalar and vector
  // basically every element inside scalarSlice should point to the same
  // vectorized element which contains all of them
  std::unordered_map<Value *, Value *> ScalarToVector;

  // all vector instructions that were produced for chain will be stored
  // in this array, used for clean up if we bail
  VecArr CreatedVectorInstructions;

  // vector extracts that replaced a uniform scalar, WIAnalysis doesn't know them
  std::unordered_set<Value *> UniformExtracts;

  bool AllowedPlatform = true;

  unsigned int PreferredVectorSize = 0;

  bool isSafeToVectorize(llvm::Instruction *I);
  bool isSafeToVectorizeSIMD16(llvm::Instruction *I);
  bool isSafeToVectorizeSIMD32(llvm::Instruction *I);
  bool isSplat(VecArr &Slice);

  bool checkSlice(VecArr &Slice, InsertElementInst *Final);

  // processes the seeds, drops multi-use and degenerate seeds from ToProcess
  void processSeed(VecArr &ToProcess);
  bool processChain(InsertElementInst *FinalInsert, VecOfSlices &SlChain);
  void clusterInsertElement(InsertElementInst *Insert, VecArr &SliceOfInserts);
  void collectInstructionToProcess(VecArr &ToProcess, Function &F);
  void buildTree(VecArr &V, VecOfSlices &Chain);
  void printSlice(Slice *S);
  void printSlices(VecOfSlices &Chain);

  Instruction *getInsertPointForVector(VecArr &Arr, VecArr &Slice);
  Instruction *getInsertPointForCreatedInstruction(VecVal &Arr, VecArr &Slice);

  bool checkIsSameOrder(const VecVal &Slice, InsertElementInst *Vectorized);
  bool checkVectorMatchesSlice(const VecVal &Slice, Value *Vectorized);
  bool checkPHI(Instruction *Compare, VecArr &Slice);
  bool handleStub(VecArr &Slice);
  bool handlePHI(VecArr &Slice);
  bool checkInsertElement(Instruction *First, VecArr &Slice);
  bool handleInsertElement(VecArr &Slice);
  bool checkNaiveSwizzle(VecArr &Slice);
  bool checkExtractElement(VecArr &Slice);
  bool isThinSliceFromWideSource(VecArr &Slice);
  bool handleExtractElement(VecArr &Slice);
  bool handleCastInstruction(VecArr &Slice);
  bool handleSelectInstruction(VecArr &Slice);
  bool handleBinaryInstruction(VecArr &Slice);
  bool handleCMPInstruction(VecArr &Slice);
  bool handleIntrinsic(VecArr &Slice);
  bool handleGenIntrinsic(VecArr &Slice);
  bool createJointReduction(VecArr &Slice);
  bool handleWaveAll(VecArr &Slice);
  bool isUniformSource(Value *V);
  bool isFunctionSupported(llvm::Function &F);
  bool isWaveInterleaveShapeSupported(VecArr &Slice);
  bool handleWaveInterleave(VecArr &Slice);
  bool isWaveClusteredShapeSupported(VecArr &Slice);
  bool handleWaveClustered(VecArr &Slice);
  bool handleWaveBroadcast(VecArr &Slice);
  bool checkBinaryOperator(VecArr &Slice);
  bool checkPrevVectorization(VecArr &Slice, Value *&PrevVectorization);
  bool collectOperandsForVectorization(unsigned OperNumToStart, unsigned OperNumToStop, Instruction *First,
                                       VecArr &Slice, VecVal &Operands);
  bool handleIntrinsicInstruction(VecArr &Slice);

  Instruction *createVirtualNode(VecArr &WorkSet);
  void formVirtualNodesWhenPossible(VecArr &ToProcess, Function &F);
  bool estimateVirtualSeedProfitability(VecArr &SeedSlice);
  void checkPatternsForVirtualSeedCreation(VecArr &WorkSet, VecArr &ToProcess);
  void processVirtualSeed(VecArr &VirtualSeeds);

  Value *checkOperandsToBeVectorized(Instruction *First, unsigned int OperNum, VecArr &Slice);
  Value *vectorizeSlice(VecArr &Slice, unsigned int OperNum);

  bool compareOperands(Value *A, Value *B);
  InsertElementInst *createVector(VecArr &Slice, Instruction *InsertPoint, bool Register = true);
  void replaceSliceInstructionsWithExtract(VecArr &Slice, Instruction *CreatedInst, bool Register = true,
                                           ReplaceCondition = nullptr);
  void remapSliceToVector(VecArr &Slice, Value *Vectorized, Value *PrevVectorization = nullptr);

public:
  llvm::StringRef getPassName() const override { return "IGCVectorizer"; }
  virtual ~IGCVectorizer() { ScalarToVector.clear(); }
  IGCVectorizer(const IGCVectorizer &) = delete;
  IGCVectorizer &operator=(const IGCVectorizer &) = delete;
  virtual bool runOnFunction(llvm::Function &F) override;
  virtual void getAnalysisUsage(llvm::AnalysisUsage &AU) const override {
    AU.addRequired<CodeGenContextWrapper>();
    AU.addRequired<MetaDataUtilsWrapper>();
    AU.addRequired<WIAnalysis>();
  }
  IGCVectorizer();
  IGCVectorizer(const std::string &FileName);
  static char ID;
};

class IGCVectorCoalescer : public llvm::FunctionPass, IGCVectorizerCommon {

  void addUnique(std::vector<Instruction *> &Unique, Instruction *I);
  void processMap(std::unordered_map<unsigned int, std::vector<Instruction *>> &MapOfInstructions);
  void mergeHorizontalSlice(VecArr &Slice);
  void mergeHorizontalSliceIntrinsic(VecArr &Slice);
  void mergeHorizontalSliceBinary(VecArr &Slice);
  void ShuffleIn(VecArr &Slice, unsigned StartIndex, unsigned EndIndex, VecVal &Operands);
  void ShuffleOut(VecArr &Slice, Instruction *WideInstruction);

public:
  llvm::StringRef getPassName() const override { return "IGCVectorCoalescer"; }
  IGCVectorCoalescer(const IGCVectorCoalescer &) = delete;
  IGCVectorCoalescer &operator=(const IGCVectorCoalescer &) = delete;
  virtual bool runOnFunction(llvm::Function &F) override;
  virtual void getAnalysisUsage(llvm::AnalysisUsage &AU) const override {
    AU.addRequired<CodeGenContextWrapper>();
    AU.addRequired<MetaDataUtilsWrapper>();
    AU.addRequired<WIAnalysis>();
  }
  IGCVectorCoalescer();
  IGCVectorCoalescer(const std::string &FileName);
  static char ID;
};

class IGCVectCombine : public llvm::FunctionPass, IGCVectorizerCommon {

  bool getJointBroadcastLanes(llvm::Value *V, llvm::Value *&Src, llvm::Value *&HelperLane, unsigned &FirstLane,
                              unsigned &NumLanes);
  bool matchJointBroadcastConcat(llvm::ShuffleVectorInst *Shuffle);
  bool canMatchVectorMad();
  bool matchUniformMulDistribution(llvm::BinaryOperator *Mul);

public:
  llvm::StringRef getPassName() const override { return "IGCVectCombine"; }
  IGCVectCombine(const IGCVectCombine &) = delete;
  IGCVectCombine &operator=(const IGCVectCombine &) = delete;
  virtual bool runOnFunction(llvm::Function &F) override;
  virtual void getAnalysisUsage(llvm::AnalysisUsage &AU) const override {
    AU.addRequired<CodeGenContextWrapper>();
    AU.addRequired<MetaDataUtilsWrapper>();
    AU.addRequired<WIAnalysis>();
  }
  IGCVectCombine();
  static char ID;
};

}; // namespace IGC
