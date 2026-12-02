/*========================== begin_copyright_notice ============================

Copyright (C) 2018-2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#ifndef IGCLLVM_IR_INSTRUCTIONS_H
#define IGCLLVM_IR_INSTRUCTIONS_H

#include "IGC/common/LLVMWarningsPush.hpp"
#include "llvm/Config/llvm-config.h"
#include "llvm/IR/Attributes.h"
#include "llvm/IR/IntrinsicInst.h"
#include "llvm/IR/Instructions.h"
#include "llvm/IR/User.h"
#include "llvm/Support/Casting.h"
#include "IGC/common/LLVMWarningsPop.hpp"
#include "llvmWrapper/Support/ModRef.h"

#include "Probe/Assertion.h"

#include <optional>

namespace IGCLLVM {

inline llvm::CallInst *createCallInst(llvm::Function *F, llvm::ArrayRef<llvm::Value *> Args, const llvm::Twine &Name,
                                      llvm::Instruction *InsertBefore) {
#if LLVM_VERSION_MAJOR < 18
  return llvm::CallInst::Create(F, Args, Name, InsertBefore);
#else
  IGC_ASSERT(InsertBefore);
  return llvm::CallInst::Create(F, Args, Name, InsertBefore->getIterator());
#endif
}

inline llvm::CallInst *createCallInst(llvm::FunctionType *FTy, llvm::Value *Callee, llvm::ArrayRef<llvm::Value *> Args,
                                      const llvm::Twine &Name, llvm::Instruction *InsertBefore) {
#if LLVM_VERSION_MAJOR < 18
  return llvm::CallInst::Create(FTy, Callee, Args, Name, InsertBefore);
#else
  IGC_ASSERT(InsertBefore);
  return llvm::CallInst::Create(FTy, Callee, Args, Name, InsertBefore->getIterator());
#endif
}

inline llvm::CallInst *createCallInst(llvm::FunctionCallee Callee, llvm::ArrayRef<llvm::Value *> Args,
                                      const llvm::Twine &Name, llvm::Instruction *InsertBefore) {
#if LLVM_VERSION_MAJOR < 18
  return llvm::CallInst::Create(Callee, Args, Name, InsertBefore);
#else
  IGC_ASSERT(InsertBefore);
  return llvm::CallInst::Create(Callee, Args, Name, InsertBefore->getIterator());
#endif
}

inline llvm::ExtractValueInst *createExtractValueInst(llvm::Value *Agg, llvm::ArrayRef<unsigned> Idxs,
                                                      const llvm::Twine &Name, llvm::Instruction *InsertBefore) {
#if LLVM_VERSION_MAJOR < 18
  return llvm::ExtractValueInst::Create(Agg, Idxs, Name, InsertBefore);
#else
  IGC_ASSERT(InsertBefore);
  return llvm::ExtractValueInst::Create(Agg, Idxs, Name, InsertBefore->getIterator());
#endif
}

inline llvm::InsertValueInst *createInsertValueInst(llvm::Value *Agg, llvm::Value *Val, llvm::ArrayRef<unsigned> Idxs,
                                                    const llvm::Twine &Name, llvm::Instruction *InsertBefore) {
#if LLVM_VERSION_MAJOR < 18
  return llvm::InsertValueInst::Create(Agg, Val, Idxs, Name, InsertBefore);
#else
  IGC_ASSERT(InsertBefore);
  return llvm::InsertValueInst::Create(Agg, Val, Idxs, Name, InsertBefore->getIterator());
#endif
}

inline llvm::AllocaInst *createAllocaInst(llvm::Type *Ty, unsigned AddrSpace, llvm::Value *ArraySize,
                                          const llvm::Twine &Name, llvm::Instruction *InsertBefore) {
#if LLVM_VERSION_MAJOR < 18
  return new llvm::AllocaInst(Ty, AddrSpace, ArraySize, Name, InsertBefore);
#else
  IGC_ASSERT(InsertBefore);
  return new llvm::AllocaInst(Ty, AddrSpace, ArraySize, Name, InsertBefore->getIterator());
#endif
}

inline llvm::StoreInst *createStoreInst(llvm::Value *Val, llvm::Value *Ptr, bool isVolatile,
                                        llvm::Instruction *InsertBefore) {
#if LLVM_VERSION_MAJOR < 18
  return new llvm::StoreInst(Val, Ptr, isVolatile, InsertBefore);
#else
  IGC_ASSERT(InsertBefore);
  return new llvm::StoreInst(Val, Ptr, isVolatile, InsertBefore->getIterator());
#endif
}

inline llvm::LoadInst *createLoadInst(llvm::Type *Ty, llvm::Value *Ptr, const llvm::Twine &Name,
                                      llvm::Instruction *InsertBefore) {
#if LLVM_VERSION_MAJOR < 18
  return new llvm::LoadInst(Ty, Ptr, Name, InsertBefore);
#else
  IGC_ASSERT(InsertBefore);
  return new llvm::LoadInst(Ty, Ptr, Name, InsertBefore->getIterator());
#endif
}

inline llvm::GetElementPtrInst *createGEPInBounds(llvm::Type *PointeeType, llvm::Value *Ptr,
                                                  llvm::ArrayRef<llvm::Value *> IdxList, const llvm::Twine &Name,
                                                  llvm::Instruction *InsertBefore) {
#if LLVM_VERSION_MAJOR < 18
  return llvm::GetElementPtrInst::CreateInBounds(PointeeType, Ptr, IdxList, Name, InsertBefore);
#else
  IGC_ASSERT(InsertBefore);
  return llvm::GetElementPtrInst::CreateInBounds(PointeeType, Ptr, IdxList, Name, InsertBefore->getIterator());
#endif
}

inline llvm::GetElementPtrInst *createGEPInst(llvm::Type *PointeeType, llvm::Value *Ptr,
                                              llvm::ArrayRef<llvm::Value *> IdxList, const llvm::Twine &Name,
                                              llvm::Instruction *InsertBefore) {
#if LLVM_VERSION_MAJOR < 18
  return llvm::GetElementPtrInst::Create(PointeeType, Ptr, IdxList, Name, InsertBefore);
#else
  IGC_ASSERT(InsertBefore);
  return llvm::GetElementPtrInst::Create(PointeeType, Ptr, IdxList, Name, InsertBefore->getIterator());
#endif
}

inline void insertBefore(llvm::Instruction *What, llvm::Instruction *Pos) {
#if LLVM_VERSION_MAJOR < 18
  What->insertBefore(Pos);
#else
  IGC_ASSERT(Pos);
  What->insertBefore(Pos->getIterator());
#endif
}

inline auto insertPosition(llvm::Instruction *InsertBefore) {
#if LLVM_VERSION_MAJOR < 18
  return InsertBefore;
#else
  if (!InsertBefore)
    return llvm::BasicBlock::iterator();
  auto It = InsertBefore->getIterator();
  // If inserting at the very start of a block, set the head-bit so the
  // debug-record machinery knows the new instruction belongs before any
  // debug records (required for PHINodes; matches what BB->begin() does).
  if (InsertBefore == &InsertBefore->getParent()->front())
    It.setHeadBit(true);
  return It;
#endif
}

// Returns an insert position at the end of the PHI group (i.e., just before
// the first non-PHI instruction), suitable for appending a new PHINode.
// On LLVM >= 18, carries the head-bit so the debug-record machinery places
// the PHI before any debug records at that position.
inline auto insertPositionAtFirstNonPHI(llvm::BasicBlock *BB) {
#if LLVM_VERSION_MAJOR < 18
  return BB->getFirstNonPHI();
#else
  return BB->getFirstNonPHIIt();
#endif
}

inline llvm::AddrSpaceCastInst *createAddrSpaceCastInst(llvm::Value *S, llvm::Type *DstTy, const llvm::Twine &Name,
                                                        llvm::Instruction *InsertBefore) {
#if LLVM_VERSION_MAJOR < 18
  return new llvm::AddrSpaceCastInst(S, DstTy, Name, InsertBefore);
#else
  IGC_ASSERT(InsertBefore);
  return new llvm::AddrSpaceCastInst(S, DstTy, Name, InsertBefore->getIterator());
#endif
}

inline llvm::BitCastInst *createBitCastInst(llvm::Value *S, llvm::Type *Ty, const llvm::Twine &Name,
                                            llvm::Instruction *InsertBefore) {
#if LLVM_VERSION_MAJOR < 18
  return new llvm::BitCastInst(S, Ty, Name, InsertBefore);
#else
  IGC_ASSERT(InsertBefore);
  return new llvm::BitCastInst(S, Ty, Name, InsertBefore->getIterator());
#endif
}

inline llvm::ICmpInst *createICmpInst(llvm::Instruction *InsertBefore, llvm::CmpInst::Predicate Pred, llvm::Value *LHS,
                                      llvm::Value *RHS, const llvm::Twine &Name) {
#if LLVM_VERSION_MAJOR < 18
  return new llvm::ICmpInst(InsertBefore, Pred, LHS, RHS, Name);
#else
  IGC_ASSERT(InsertBefore);
  return new llvm::ICmpInst(InsertBefore->getIterator(), Pred, LHS, RHS, Name);
#endif
}

inline llvm::PHINode *createPHINode(llvm::Type *Ty, unsigned int NumReservedValue, const llvm::Twine &Name,
                                    llvm::Instruction *InsertBefore) {
#if LLVM_VERSION_MAJOR < 18
  return llvm::PHINode::Create(Ty, NumReservedValue, Name, InsertBefore);
#else
  IGC_ASSERT(InsertBefore);
  return llvm::PHINode::Create(Ty, NumReservedValue, Name, InsertBefore->getIterator());
#endif
}

inline llvm::IntToPtrInst *createIntToPtrInst(llvm::Value *S, llvm::Type *Ty, const llvm::Twine &Name,
                                              llvm::Instruction *InsertBefore) {
#if LLVM_VERSION_MAJOR < 18
  return new llvm::IntToPtrInst(S, Ty, Name, InsertBefore);
#else
  IGC_ASSERT(InsertBefore);
  return new llvm::IntToPtrInst(S, Ty, Name, InsertBefore->getIterator());
#endif
}

inline llvm::Instruction *getFirstNonPHI(llvm::BasicBlock *BB) {
#if LLVM_VERSION_MAJOR < 20
  return BB->getFirstNonPHI();
#else
  auto It = BB->getFirstNonPHIIt();
  return It == BB->end() ? nullptr : &*It;
#endif
}

inline llvm::Instruction *getFirstNonPHIOrDbg(llvm::BasicBlock *BB, bool SkipPseudoOp = true) {
#if LLVM_VERSION_MAJOR < 20
  return BB->getFirstNonPHIOrDbg(SkipPseudoOp);
#else
#if LLVM_VERSION_MAJOR < 24
  auto It = BB->getFirstNonPHIOrDbg(SkipPseudoOp);
#else
  (void)SkipPseudoOp;
  IGC_ASSERT_MESSAGE(SkipPseudoOp, "LLVM 24+ always skips pseudo ops");
  auto It = BB->getFirstNonPHIOrPseudoProbe();
#endif
  return It == BB->end() ? nullptr : &*It;
#endif
}

inline llvm::Instruction *getFirstNonPHIOrDbgOrLifetime(llvm::BasicBlock *BB, bool SkipPseudoOp = true) {
#if LLVM_VERSION_MAJOR < 20
  return BB->getFirstNonPHIOrDbgOrLifetime(SkipPseudoOp);
#else
#if LLVM_VERSION_MAJOR < 24
  auto It = BB->getFirstNonPHIOrDbgOrLifetime(SkipPseudoOp);
#else
  (void)SkipPseudoOp;
  IGC_ASSERT_MESSAGE(SkipPseudoOp, "LLVM 24+ always skips pseudo ops");
  auto It = BB->getFirstNonPHIOrLifetime();
#endif
  return It == BB->end() ? nullptr : &*It;
#endif
}

inline llvm::Value *getCalledValue(llvm::CallInst &CI) { return CI.getCalledOperand(); }

inline llvm::Value *getCalledValue(llvm::CallInst *CI) { return CI->getCalledOperand(); }

inline const llvm::Value *getCalledValue(const llvm::CallInst *CI) { return CI->getCalledOperand(); }

inline unsigned getNumArgOperands(const llvm::CallInst *CI) { return CI->arg_size(); }

inline unsigned getArgOperandNo(llvm::CallInst &CI, const llvm::Use *U) { return CI.getArgOperandNo(U); }

// We repeat the implementation for llvm::Function here - trying to proxy the
// calls through CB.getCalledFunction() would leave indirect calls unhandled.
inline void setMemoryEffects(llvm::CallBase &CB, IGCLLVM::MemoryEffects ME) {
  CB.removeFnAttrs(ME.getOverridenAttrKinds());
  for (const auto &MemAttr : ME.getAsAttributeSet(CB.getContext()))
    CB.addFnAttr(MemAttr);
}

inline void setDoesNotAccessMemory(llvm::CallBase &CB) { setMemoryEffects(CB, IGCLLVM::MemoryEffects::none()); }

inline void setOnlyReadsMemory(llvm::CallBase &CB) { setMemoryEffects(CB, IGCLLVM::MemoryEffects::readOnly()); }

inline void setOnlyWritesMemory(llvm::CallBase &CB) { setMemoryEffects(CB, IGCLLVM::MemoryEffects::writeOnly()); }

inline void setOnlyAccessesArgMemory(llvm::CallBase &CB) { setMemoryEffects(CB, IGCLLVM::MemoryEffects::argMemOnly()); }

inline void setOnlyAccessesInaccessibleMemory(llvm::CallBase &CB) {
  setMemoryEffects(CB, IGCLLVM::MemoryEffects::inaccessibleMemOnly());
}

inline void setOnlyAccessesInaccessibleMemOrArgMem(llvm::CallBase &CB) {
  setMemoryEffects(CB, IGCLLVM::MemoryEffects::inaccessibleOrArgMemOnly());
}

inline llvm::Constant *getShuffleMaskForBitcode(llvm::ShuffleVectorInst *SVI) {
  return llvm::ShuffleVectorInst::convertShuffleMaskForBitcode(SVI->getShuffleMask(), SVI->getType());
}

inline bool isInsertSubvectorMask(llvm::ShuffleVectorInst *SVI, int &NumSubElts, int &Index) {
  return SVI->isInsertSubvectorMask(NumSubElts, Index);
}

inline bool isFreezeInst(llvm::Instruction *I) { return llvm::isa<llvm::FreezeInst>(I); }

inline bool isDebugOrPseudoInst(const llvm::Instruction &I) {
#if LLVM_VERSION_MAJOR >= 24
  return llvm::isa<llvm::PseudoProbeInst>(&I);
#else
  return I.isDebugOrPseudoInst();
#endif
}

// The first instruction of BB that is not a PHI, a debug instruction or (in the entry block) an alloca, nullptr if
// there is none. BasicBlock::getFirstNonPHIOrDbgOrAlloca is not usable across versions: it returns an iterator in
// LLVM 16 (as seen in the Linux build) and it does not exist in LLVM 24. So one implementation is used for every
// version.
inline llvm::Instruction *getFirstNonPHIOrDbgOrAlloca(llvm::BasicBlock *BB) {
  const bool SkipAllocas = BB->isEntryBlock();
  for (llvm::Instruction &I : *BB) {
    if (llvm::isa<llvm::PHINode>(I) || isDebugOrPseudoInst(I) || (SkipAllocas && llvm::isa<llvm::AllocaInst>(I)))
      continue;
    return &I;
  }
  return nullptr;
}

inline bool comesBefore(llvm::Instruction *A, llvm::Instruction *B) { return A->comesBefore(B); }

// On LLVM < 22, debug intrinsics  appear in the
// instruction stream and getNextNonDebugInstruction() skips over them.
// On LLVM >= 22, debug info moved to DbgVariableRecord so
// getNextNode() / getPrevNode() are already non-debug.
inline llvm::Instruction *getNextNonDebugInstruction(llvm::Instruction *I, bool SkipPseudoOp = false) {
#if LLVM_VERSION_MAJOR >= 22
  return I->getNextNode();
#else
  return I->getNextNonDebugInstruction(SkipPseudoOp);
#endif
}

inline const llvm::Instruction *getNextNonDebugInstruction(const llvm::Instruction *I, bool SkipPseudoOp = false) {
#if LLVM_VERSION_MAJOR >= 22
  return I->getNextNode();
#else
  return I->getNextNonDebugInstruction(SkipPseudoOp);
#endif
}

inline llvm::Instruction *getPrevNonDebugInstruction(llvm::Instruction *I, bool SkipPseudoOp = false) {
#if LLVM_VERSION_MAJOR >= 22
  return I->getPrevNode();
#else
  return I->getPrevNonDebugInstruction(SkipPseudoOp);
#endif
}

inline const llvm::Instruction *getPrevNonDebugInstruction(const llvm::Instruction *I, bool SkipPseudoOp = false) {
#if LLVM_VERSION_MAJOR >= 22
  return I->getPrevNode();
#else
  return I->getPrevNonDebugInstruction(SkipPseudoOp);
#endif
}

inline void moveBefore(llvm::Instruction *I, llvm::Instruction *Pos) {
#if LLVM_VERSION_MAJOR < 18
  I->moveBefore(Pos);
#else
  // Use moveBeforePreserving so that attached DbgRecords (debug records in
  // LLVM 18+ replacing llvm.dbg.* intrinsics) travel with the instruction,
  // matching the pre-18 behaviour where debug intrinsics were regular
  // instructions and were naturally carried along.
  IGC_ASSERT(Pos);
  I->moveBeforePreserving(Pos->getIterator());
#endif
}

inline llvm::Type *getGEPIndexedType(llvm::Type *Ty, llvm::SmallVectorImpl<unsigned> &indices) {
  llvm::SmallVector<llvm::Value *, 8> gepIndices;
  gepIndices.reserve(indices.size() + 1);
  auto *int32Ty = llvm::IntegerType::getInt32Ty(Ty->getContext());
  gepIndices.push_back(llvm::ConstantInt::get(int32Ty, 0));
  for (unsigned idx : indices) {
    gepIndices.push_back(llvm::ConstantInt::get(int32Ty, idx));
  }
  return llvm::GetElementPtrInst::getIndexedType(Ty, gepIndices);
}

inline llvm::Type *getGEPIndexedType(llvm::Type *Ty, llvm::ArrayRef<llvm::Value *> indices) {
  return llvm::GetElementPtrInst::getIndexedType(Ty, indices);
}

inline std::optional<llvm::BasicBlock::iterator> getInsertionPointAfterDef(llvm::Instruction *Def) {
#if LLVM_VERSION_MAJOR >= 22
  return Def->getInsertionPointAfterDef();
#elif LLVM_VERSION_MAJOR >= 16
  llvm::Instruction *InsertPt = Def->getInsertionPointAfterDef();
  if (!InsertPt)
    return std::nullopt;
  return InsertPt->getIterator();
#else
  llvm::BasicBlock *InsertBB = Def->getParent();
  llvm::BasicBlock::iterator InsertPt;
  if (llvm::isa<llvm::PHINode>(Def)) {
    InsertPt = InsertBB->getFirstInsertionPt();
  } else if (auto *Invoke = llvm::dyn_cast<llvm::InvokeInst>(Def)) {
    InsertBB = Invoke->getNormalDest();
    InsertPt = InsertBB->getFirstInsertionPt();
  } else if (llvm::isa<llvm::CallBrInst>(Def) || Def->isTerminator()) {
    return std::nullopt;
  } else {
    InsertPt = std::next(Def->getIterator());
  }
  if (InsertPt == InsertBB->end())
    return std::nullopt;
  return InsertPt;
#endif
}

#if LLVM_VERSION_MAJOR >= 23
using CondBrInst = llvm::CondBrInst;
using UncondBrInst = llvm::UncondBrInst;
#else

class CondBrInst : public llvm::BranchInst {
  CondBrInst() = delete;

  // Hide methods.
  using BranchInst::isConditional;
  using BranchInst::isUnconditional;

public:
  static inline CondBrInst *Create(llvm::Value *Cond, llvm::BasicBlock *IfTrue, llvm::BasicBlock *IfFalse,
                                   llvm::Instruction *InsertBefore = nullptr) {
    if (!InsertBefore)
      return llvm::cast<CondBrInst>(llvm::BranchInst::Create(IfTrue, IfFalse, Cond));
    return llvm::cast<CondBrInst>(
        llvm::BranchInst::Create(IfTrue, IfFalse, Cond, IGCLLVM::insertPosition(InsertBefore)));
  }

  static inline CondBrInst *Create(llvm::Value *Cond, llvm::BasicBlock *IfTrue, llvm::BasicBlock *IfFalse,
                                   llvm::BasicBlock *InsertAtEnd) {
    return llvm::cast<CondBrInst>(llvm::BranchInst::Create(IfTrue, IfFalse, Cond, InsertAtEnd));
  }

#if LLVM_VERSION_MAJOR >= 18
  static inline CondBrInst *Create(llvm::Value *Cond, llvm::BasicBlock *IfTrue, llvm::BasicBlock *IfFalse,
                                   llvm::BasicBlock::iterator InsertBefore) {
    return llvm::cast<CondBrInst>(llvm::BranchInst::Create(IfTrue, IfFalse, Cond, InsertBefore));
  }
#endif

  // Methods for support type inquiry through isa, cast, and dyn_cast:
  static bool classof(const llvm::Instruction *I) {
    return I->getOpcode() == llvm::Instruction::Br && llvm::cast<llvm::BranchInst>(I)->isConditional();
  }
  static bool classof(const llvm::Value *V) {
    return llvm::isa<llvm::Instruction>(V) && classof(llvm::cast<llvm::Instruction>(V));
  }
};

class UncondBrInst : public llvm::BranchInst {
  UncondBrInst() = delete;

  // Hide methods.
  using BranchInst::getCondition;
  using BranchInst::isConditional;
  using BranchInst::isUnconditional;
  using BranchInst::setCondition;
  using BranchInst::swapSuccessors;

public:
  static inline UncondBrInst *Create(llvm::BasicBlock *Dest, llvm::Instruction *InsertBefore = nullptr) {
    if (!InsertBefore)
      return llvm::cast<UncondBrInst>(llvm::BranchInst::Create(Dest));
    return llvm::cast<UncondBrInst>(llvm::BranchInst::Create(Dest, IGCLLVM::insertPosition(InsertBefore)));
  }

  static inline UncondBrInst *Create(llvm::BasicBlock *Dest, llvm::BasicBlock *InsertAtEnd) {
    return llvm::cast<UncondBrInst>(llvm::BranchInst::Create(Dest, InsertAtEnd));
  }

#if LLVM_VERSION_MAJOR >= 18
  static inline UncondBrInst *Create(llvm::BasicBlock *Dest, llvm::BasicBlock::iterator InsertBefore) {
    return llvm::cast<UncondBrInst>(llvm::BranchInst::Create(Dest, InsertBefore));
  }
#endif

  // Methods for support type inquiry through isa, cast, and dyn_cast:
  static bool classof(const llvm::Instruction *I) {
    return I->getOpcode() == llvm::Instruction::Br && llvm::cast<llvm::BranchInst>(I)->isUnconditional();
  }
  static bool classof(const llvm::Value *V) {
    return llvm::isa<llvm::Instruction>(V) && classof(llvm::cast<llvm::Instruction>(V));
  }
};
#endif

#if LLVM_VERSION_MAJOR <= 16
constexpr int PoisonMaskElem = llvm::UndefMaskElem;
#else
constexpr int PoisonMaskElem = llvm::PoisonMaskElem;
#endif

inline void dropPoisonGeneratingAnnotations(llvm::Instruction *I) {
#if LLVM_VERSION_MAJOR >= 19
  I->dropPoisonGeneratingAnnotations();
#elif LLVM_VERSION_MAJOR == 18
  I->dropPoisonGeneratingFlagsAndMetadata();
#else
  I->dropPoisonGeneratingFlags();
#endif
}

} // namespace IGCLLVM

#endif
