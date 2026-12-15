/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#include "Compiler/CISACodeGen/SplitSelectsOfAllocaPointers.hpp"
#include "Compiler/CISACodeGen/SoAAcrossFNUtil.hpp"

#include "common/LLVMWarningsPush.hpp"
#include <llvm/ADT/DenseMap.h>
#include <llvm/ADT/DenseSet.h>
#include <llvm/ADT/STLExtras.h>
#include <llvm/ADT/SmallVector.h>
#include <llvm/Analysis/Loads.h>
#include <llvm/IR/CFG.h>
#include <llvm/IR/Constants.h>
#include <llvm/IR/DataLayout.h>
#include <llvm/IR/Dominators.h>
#include <llvm/IR/Function.h>
#include <llvm/IR/IRBuilder.h>
#include <llvm/IR/InstIterator.h>
#include <llvm/IR/InstrTypes.h>
#include <llvm/IR/Instructions.h>
#include <llvm/IR/Module.h>
#include <llvm/Transforms/Utils/BasicBlockUtils.h>
#include <llvm/Transforms/Utils/Local.h>
#include "common/LLVMWarningsPop.hpp"

#include <optional>
#include <tuple>

#include "Compiler/CodeGenPublic.h"
#include "Compiler/IGCPassSupport.h"
#include "Compiler/MetaDataUtilsWrapper.h"
#include "Compiler/CISACodeGen/GenCodeGenModule.h"
#include "Compiler/ModuleAllocaAnalysis.hpp"
#include "common/igc_regkeys.hpp"
#include "llvmWrapper/Analysis/Loads.h"
#include "llvmWrapper/Analysis/ValueTracking.h"
#include "llvmWrapper/IR/Instructions.h"

#include "Probe/Assertion.h"

using namespace llvm;

namespace {

// Walk from Cur back to SI, collecting the GEP/bitcast/addrspacecast chain between them.
void collectAddressChain(const SelectInst *SI, Value *Cur, SmallVectorImpl<Instruction *> &Chain) {
  while (Cur != SI) {
    IGC_ASSERT_MESSAGE((isa<GetElementPtrInst, BitCastInst, AddrSpaceCastInst>(Cur)),
                       "select pointer chain must consist of GEP/bitcast/addrspacecast only");
    auto *I = cast<Instruction>(Cur);
    Chain.push_back(I);
    Cur = I->getOperand(0);
  }
  std::reverse(Chain.begin(), Chain.end());
}

// Transform: %v = load (chain(SI))  ==> %va = load chain(A); %vb = load chain(B); %v = select c, va, vb
void splitLoadOfSelectPtr(LoadInst *LI, SelectInst *SI, bool UsePredicatedLoads, const DataLayout &DL,
                          const DenseSet<const Value *> &ExtraRoots) {
  SmallVector<Instruction *, 4> Chain;
  collectAddressChain(SI, LI->getPointerOperand(), Chain);
  IRBuilder<> B(LI);
  B.SetCurrentDebugLocation(LI->getDebugLoc());
  Value *Cond = SI->getCondition();
  Value *PtrTrue = IGC::SoAAcrossFNUtil::replayAddressChain(B, SI->getTrueValue(), Chain, DL, ExtraRoots);
  Value *PtrFalse = IGC::SoAAcrossFNUtil::replayAddressChain(B, SI->getFalseValue(), Chain, DL, ExtraRoots);
  Value *VTrue = nullptr;
  Value *VFalse = nullptr;
  if (UsePredicatedLoads) {
    Value *NotCond = B.CreateNot(Cond);
    VTrue = IGC::SoAAcrossFNUtil::createPredicatedLoad(B, LI, PtrTrue, Cond);
    VFalse = IGC::SoAAcrossFNUtil::createPredicatedLoad(B, LI, PtrFalse, NotCond);
  } else {
    auto *LTrue = cast<LoadInst>(LI->clone());
    LTrue->setOperand(LI->getPointerOperandIndex(), PtrTrue);
    B.Insert(LTrue);
    auto *LFalse = cast<LoadInst>(LI->clone());
    LFalse->setOperand(LI->getPointerOperandIndex(), PtrFalse);
    B.Insert(LFalse);
    VTrue = LTrue;
    VFalse = LFalse;
  }
  Value *V = B.CreateSelect(Cond, VTrue, VFalse);
  LI->replaceAllUsesWith(V);
  Value *Ptr = LI->getPointerOperand();
  LI->eraseFromParent();
  RecursivelyDeleteTriviallyDeadInstructions(Ptr);
}

// Transform: store v, chain(SI)  ==> if (cond) store v, chain(A); else store v, chain(B);
void splitStoreOfSelectPtr(StoreInst *StI, SelectInst *SI, const DataLayout &DL,
                           const DenseSet<const Value *> &ExtraRoots) {
  SmallVector<Instruction *, 4> Chain;
  collectAddressChain(SI, StI->getPointerOperand(), Chain);
  Instruction *ThenTerm = nullptr;
  Instruction *ElseTerm = nullptr;
  SplitBlockAndInsertIfThenElse(SI->getCondition(), StI, &ThenTerm, &ElseTerm);
  {
    IRBuilder<> B(ThenTerm);
    B.SetCurrentDebugLocation(StI->getDebugLoc());
    Value *PtrTrue = IGC::SoAAcrossFNUtil::replayAddressChain(B, SI->getTrueValue(), Chain, DL, ExtraRoots);
    auto *STrue = cast<StoreInst>(StI->clone());
    STrue->setOperand(StI->getPointerOperandIndex(), PtrTrue);
    B.Insert(STrue);
  }
  {
    IRBuilder<> B(ElseTerm);
    B.SetCurrentDebugLocation(StI->getDebugLoc());
    Value *PtrFalse = IGC::SoAAcrossFNUtil::replayAddressChain(B, SI->getFalseValue(), Chain, DL, ExtraRoots);
    auto *SFalse = cast<StoreInst>(StI->clone());
    SFalse->setOperand(StI->getPointerOperandIndex(), PtrFalse);
    B.Insert(SFalse);
  }
  Value *Ptr = StI->getPointerOperand();
  StI->eraseFromParent();
  RecursivelyDeleteTriviallyDeadInstructions(Ptr);
}

// Transform: %r = call f(chain(SI))  ==> if (cond) %ra = call f(chain(A)); else %rb = call f(chain(B)); phi ra, rb
void splitCallOfSelectPtr(CallInst *CI, Value *PtrArg, SelectInst *SI, Value *Cond, const DataLayout &DL,
                          const DenseSet<const Value *> &ExtraRoots) {
  SmallVector<Instruction *, 4> Chain;
  collectAddressChain(SI, PtrArg, Chain);
  Instruction *ThenTerm = nullptr;
  Instruction *ElseTerm = nullptr;
  SplitBlockAndInsertIfThenElse(Cond, CI, &ThenTerm, &ElseTerm);
  auto CloneCall = [&](Instruction *InsertPt, Value *Incoming) {
    IRBuilder<> B(InsertPt);
    B.SetCurrentDebugLocation(CI->getDebugLoc());
    // The replayed chain may drop casts to the generic address space, but the callee still takes the original type.
    Value *NewPtr = B.CreatePointerBitCastOrAddrSpaceCast(
        IGC::SoAAcrossFNUtil::replayAddressChain(B, Incoming, Chain, DL, ExtraRoots), PtrArg->getType());
    auto *NewCI = cast<CallInst>(CI->clone());
    for (Use &U : NewCI->args()) {
      if (U.get() == PtrArg)
        U.set(NewPtr);
    }
    B.Insert(NewCI);
    return NewCI;
  };
  CallInst *CTrue = CloneCall(ThenTerm, SI->getTrueValue());
  CallInst *CFalse = CloneCall(ElseTerm, SI->getFalseValue());
  if (!CI->getType()->isVoidTy()) {
    IRBuilder<> B(CI);
    PHINode *PN = B.CreatePHI(CI->getType(), 2);
    PN->addIncoming(CTrue, CTrue->getParent());
    PN->addIncoming(CFalse, CFalse->getParent());
    CI->replaceAllUsesWith(PN);
  }
  CI->eraseFromParent();
  RecursivelyDeleteTriviallyDeadInstructions(PtrArg);
}

// Check if running F can execute a convergent operation.
bool mayReachConvergentOp(const Function &F, DenseMap<const Function *, bool> &Cache) {
  auto [It, Inserted] = Cache.try_emplace(&F, true);
  if (!Inserted)
    return It->second;
  bool Result = false;
  for (const Instruction &I : instructions(F)) {
    const auto *CB = dyn_cast<CallBase>(&I);
    if (!CB)
      continue;
    const Function *Callee = CB->getCalledFunction();
    // Check callees with body, as Clang marks every OpenCL call convergent. Otherwise, rely on the call's convergent
    // attribute.
    const bool HasBody = Callee && Callee->hasExactDefinition();
    if (CB->cannotDuplicate() || (!Callee && !CB->isInlineAsm()) ||
        (HasBody ? mayReachConvergentOp(*Callee, Cache) : CB->isConvergent())) {
      Result = true;
      break;
    }
  }
  // The recursive calls may have inserted entries and invalidated It.
  Cache[&F] = Result;
  return Result;
}

// Check if CI can be cloned into the two blocks branched to on the select condition. The condition may be divergent,
// requiring that the callee must not run convergent operations.
bool canCloneCallIntoBranches(const CallInst &CI, DenseMap<const Function *, bool> &ConvergentCache) {
  const Function *Callee = CI.getCalledFunction();
  if (!Callee || Callee->isIntrinsic() || CI.isMustTailCall() || CI.cannotDuplicate() || CI.hasOperandBundles())
    return false;
  if (!Callee->hasExactDefinition())
    return !CI.isConvergent();
  return !mayReachConvergentOp(*Callee, ConvergentCache);
}

// Check if CI takes, besides PtrArg, a pointer derived from a select or from a PHI merging several pointers. Each such
// merge would clone the call again, so a call taking pointers from n merges would end up as 2^n copies.
bool takesOtherPointerMerge(const CallInst &CI, const Value *PtrArg) {
  return llvm::any_of(CI.args(), [&](const Use &Arg) {
    if (Arg.get() == PtrArg || !Arg->getType()->isPointerTy())
      return false;
    const Value *Root = IGC::SoAAcrossFNUtil::stripToSoARoot(Arg.get());
    return isa<SelectInst, PHINode>(Root);
  });
}

// Walk from SI through GEP/bitcast/addrspacecast users, collecting the leaf
// load/store consumers and the calls taking a pointer derived from SI. Returns
// false if any non-supported user is encountered (e.g. another SELECT, a PHI,
// a call that cannot be cloned), in which case the SI is not safe to split.
bool collectSelectLeafConsumers(Instruction *SI, SmallVectorImpl<Instruction *> &Loads,
                                SmallVectorImpl<Instruction *> &Stores,
                                SmallVectorImpl<std::pair<CallInst *, Value *>> &Calls,
                                DenseMap<const Function *, bool> &ConvergentCache) {
  SmallVector<Instruction *, 8> Stack;
  Stack.push_back(SI);
  while (!Stack.empty()) {
    Instruction *Cur = Stack.pop_back_val();
    for (User *U : Cur->users()) {
      if (auto *LI = dyn_cast<LoadInst>(U)) {
        if (!LI->isSimple()) {
          return false;
        }
        Loads.push_back(LI);
      } else if (auto *St = dyn_cast<StoreInst>(U)) {
        // Only a store *through* the merged pointer can be split. If the value
        // being stored is the merged pointer too, cloning the store would leave
        // the select live in the clones' value operand, so bail out.
        if (St->getPointerOperand() != Cur || St->getValueOperand() == Cur || !St->isSimple()) {
          return false;
        }
        Stores.push_back(St);
      } else if (isa<GetElementPtrInst, BitCastInst, AddrSpaceCastInst>(U) &&
                 cast<Instruction>(U)->getOperand(0) == Cur) {
        Stack.push_back(cast<Instruction>(U));
      } else if (auto *CI = dyn_cast<CallInst>(U)) {
        // A cloned call can only take one distinct pointer derived from SI.
        auto It = llvm::find_if(Calls, [CI](const std::pair<CallInst *, Value *> &C) { return C.first == CI; });
        if (It == Calls.end()) {
          if (!canCloneCallIntoBranches(*CI, ConvergentCache) || takesOtherPointerMerge(*CI, Cur))
            return false;
          Calls.push_back({CI, Cur});
        } else if (It->second != Cur) {
          return false;
        }
      } else {
        return false;
      }
    }
  }
  return true;
}

// Check if the duplicated loads need predication. Merge is the select (or PHI considered for conversion) and TrueV,
// FalseV its operands. Returns false if the load cannot be split (predication required but unavailable).
bool canSplitLoadOfSelectPtr(LoadInst *LI, const Value *Merge, Value *TrueV, Value *FalseV,
                             bool UseScratchSpacePrivateMemory, bool CanUsePredicatedLoads, bool &NeedPredicatedLoads) {
  const DataLayout &DL = LI->getModule()->getDataLayout();
  // Without a GEP between SI and LI, the select operands address the same memory as the split loads would, so whether
  // they can be loaded unconditionally can be checked on them.
  const bool SameAddress = LI->getPointerOperand()->stripPointerCasts() == Merge;
  auto IsSafeToLoad = [&](Value *Ptr) {
    return isa<AllocaInst>(IGCLLVM::getUnderlyingObject(Ptr, DL)) ||
           (SameAddress &&
            IGCLLVM::isSafeToLoadUnconditionally(Ptr, LI->getType(), LI->getAlign(), DL, /*ScanFrom=*/nullptr));
  };
  NeedPredicatedLoads = !UseScratchSpacePrivateMemory || !IsSafeToLoad(TrueV) || !IsSafeToLoad(FalseV);
  if (NeedPredicatedLoads && IGC_IS_FLAG_ENABLED(DisablePredicatedLoadForAllocaPtrSelectSplit)) {
    NeedPredicatedLoads = false;
  }
  if (NeedPredicatedLoads && !CanUsePredicatedLoads) {
    return false;
  }
  return true;
}

// Check that every load in Loads can be split, recording whether each one needs predication.
bool canSplitLoads(ArrayRef<Instruction *> Loads, const Value *Merge, Value *TrueV, Value *FalseV,
                   bool UseScratchSpacePrivateMemory, bool CanUsePredicatedLoads,
                   SmallVectorImpl<bool> &LoadNeedsPredication) {
  for (Instruction *LI : Loads) {
    bool NeedPredicatedLoads = false;
    if (!canSplitLoadOfSelectPtr(cast<LoadInst>(LI), Merge, TrueV, FalseV, UseScratchSpacePrivateMemory,
                                 CanUsePredicatedLoads, NeedPredicatedLoads))
      return false;
    LoadNeedsPredication.push_back(NeedPredicatedLoads);
  }
  return true;
}

// Return a value equal to V that can be used in Merge. V must be available at the end of FromBB, a predecessor of
// Merge. Values available in Merge are used as they are. Otherwise V must be a GEP or cast and its pointer operand is
// rebuilt the same way, recursively. Integer operands that are not available come through a PHI taking the operand from
// FromBB and zero from the other predecessor, as the address is not used on that edge. When InsertPt is null, nothing
// is created and only if V can be rebuilt is checked.
//   FromBB: %slot = getelementptr [4 x float], ptr %sd, i64 %idx
//   Merge:  %idx.remat = phi i64 [ %idx, %FromBB ], [ 0, %Other ]
//           %slot.remat = getelementptr [4 x float], ptr %sd, i64 %idx.remat
Value *rematerializeInMerge(Value *V, BasicBlock *Merge, BasicBlock *FromBB, Instruction *InsertPt,
                            const DominatorTree &DT, DenseMap<Value *, PHINode *> &RematPhis) {
  auto IsAvailable = [&](Value *Op) {
    auto *OpI = dyn_cast<Instruction>(Op);
    return !OpI || DT.properlyDominates(OpI->getParent(), Merge);
  };
  if (IsAvailable(V))
    return V;
  auto *I = cast<Instruction>(V);
  if (!isa<GetElementPtrInst, BitCastInst, AddrSpaceCastInst>(I) || I->getParent() == Merge)
    return nullptr;
  Value *Base = rematerializeInMerge(I->getOperand(0), Merge, FromBB, InsertPt, DT, RematPhis);
  if (!Base)
    return nullptr;
  for (Value *Op : llvm::drop_begin(I->operands())) {
    if (!IsAvailable(Op) && !Op->getType()->isIntegerTy())
      return nullptr;
  }
  if (!InsertPt)
    return V;

  Instruction *Clone = I->clone();
  Clone->setOperand(0, Base);
  for (Use &Op : llvm::drop_begin(Clone->operands())) {
    if (IsAvailable(Op.get()))
      continue;
    PHINode *&PN = RematPhis[Op.get()];
    if (!PN) {
      IRBuilder<> B(&Merge->front());
      PN = B.CreatePHI(Op->getType(), 2, Op->getName() + ".remat");
      for (BasicBlock *Pred : predecessors(Merge))
        PN->addIncoming(Pred == FromBB ? Op.get() : Constant::getNullValue(Op->getType()), Pred);
    }
    Op.set(PN);
  }
  IGCLLVM::insertBefore(Clone, InsertPt);
  return Clone;
}

// Check if every entry into PN's block dereferences PN.
bool isDereferencedOnEntry(PHINode *PN, const DataLayout &DL) {
  for (Instruction &I : *PN->getParent()) {
    if (isa<PHINode>(I))
      continue;
    auto *LI = dyn_cast<LoadInst>(&I);
    auto *St = dyn_cast<StoreInst>(&I);
    // An access of zero bytes may be one past the end.
    if (((LI && LI->isSimple()) || (St && St->isSimple())) && !DL.getTypeStoreSize(getLoadStoreType(&I)).isZero()) {
      Value *Ptr = getLoadStorePointerOperand(&I);
      APInt Off(DL.getIndexTypeSizeInBits(Ptr->getType()), 0);
      if (Ptr->stripAndAccumulateConstantOffsets(DL, Off, /*AllowNonInbounds=*/false) == PN && !Off.isNegative())
        return true;
    }
    if (!isGuaranteedToTransferExecutionToSuccessor(&I))
      return false;
  }
  return false;
}

// Convert a PHI merging a pointer into a root (an alloca or a promoted argument) with a local fallback alloca into a
// select, so the select can then be split:
//   %p = phi ptr [ %slot, %bb1 ], [ %fallback, %bb2 ]
// becomes
//   %p.isfallback = phi i1 [ false, %bb1 ], [ true, %bb2 ]
//   %p = select i1 %p.isfallback, ptr %fallback, ptr %slot
// The %slot address is rebuilt in the merge block if it is not available there. Equality compares of %p against
// %fallback are replaced by %p.isfallback when %p is dereferenced on every entry into the merge block, other compares
// keep the PHI. The PHI is converted only when one of the two roots is worth promoting and the resulting select can be
// split.
bool convertAllocaPhisToSelects(Function &F, const DataLayout &DL, const DenseSet<const Value *> &ExtraRoots,
                                bool UseScratchSpacePrivateMemory, bool CanUsePredicatedLoads,
                                DenseMap<const Function *, bool> &ConvergentCache) {
  // Built on the first candidate, most functions have none.
  std::optional<DominatorTree> DT;
  DenseMap<Value *, PHINode *> RematPhis;
  auto IsWorthwhile = [&](Value *Root) {
    auto *AI = dyn_cast<AllocaInst>(Root);
    return ExtraRoots.contains(Root) || (AI && IGC::SoAAcrossFNUtil::isWorthwhileForAlloca(AI, DL));
  };
  // A PHI, the index of its fallback alloca incoming value, and whether compares against the fallback alloca can be
  // folded.
  SmallVector<std::tuple<PHINode *, unsigned, bool>, 4> Candidates;
  for (BasicBlock &BB : F) {
    if (pred_size(&BB) != 2)
      continue;
    for (PHINode &PN : BB.phis()) {
      if (!PN.getType()->isPointerTy() || PN.getNumIncomingValues() != 2 ||
          PN.getIncomingBlock(0) == PN.getIncomingBlock(1))
        continue;
      for (unsigned K = 0; K < 2; ++K) {
        auto *AI = dyn_cast<AllocaInst>(PN.getIncomingValue(K));
        Value *Other = PN.getIncomingValue(1 - K);
        if (!AI || !AI->isStaticAlloca())
          continue;
        // The other pointer must be rooted at another alloca or a promoted argument through inbounds GEPs.
        Value *Root =
            IGC::SoAAcrossFNUtil::stripToSoARoot(Other, [](const GetElementPtrInst &GEP) { return GEP.isInBounds(); });
        if (!Root || Root == AI || !(isa<AllocaInst>(Root) || ExtraRoots.contains(Root)) ||
            !(IsWorthwhile(Root) || IsWorthwhile(AI)))
          continue;
        if (!DT)
          DT.emplace(F);
        if (!rematerializeInMerge(Other, &BB, PN.getIncomingBlock(1 - K), nullptr, *DT, RematPhis))
          continue;
        // A zero-sized fallback alloca may have the same address as a pointer inside another object.
        auto FallbackSize = AI->getAllocationSizeInBits(DL);
        bool CanFoldCompares = FallbackSize && !FallbackSize->isZero() && isDereferencedOnEntry(&PN, DL);
        Candidates.push_back({&PN, K, CanFoldCompares});
        break;
      }
    }
  }

  bool Changed = false;
  SmallVector<Instruction *, 8> Loads;
  SmallVector<bool, 8> LoadNeedsPredication;
  SmallVector<Instruction *, 4> Stores;
  SmallVector<std::pair<CallInst *, Value *>, 4> Calls;
  for (auto [PN, K, CanFoldCompares] : Candidates) {
    auto *AI = cast<AllocaInst>(PN->getIncomingValue(K));
    auto *Other = PN->getIncomingValue(1 - K);
    BasicBlock *Merge = PN->getParent();
    BasicBlock *AllocaBB = PN->getIncomingBlock(K);
    BasicBlock *OtherBB = PN->getIncomingBlock(1 - K);
    IRBuilder<> PhiB(PN);
    PHINode *IsAlloca = PhiB.CreatePHI(PhiB.getInt1Ty(), 2, PN->getName() + ".isfallback");
    IsAlloca->addIncoming(PhiB.getTrue(), AllocaBB);
    IsAlloca->addIncoming(PhiB.getFalse(), OtherBB);

    // Compares are only folded when PN is dereferenced on every entry into Merge, which rules out that one ptr points
    // one past its end, making it equal to the other if they are adjacent. A remaining compare keeps the PHI from being
    // converted.
    for (User *U : llvm::make_early_inc_range(PN->users())) {
      auto *Cmp = dyn_cast<ICmpInst>(U);
      if (!CanFoldCompares || !Cmp || !Cmp->isEquality() || !llvm::is_contained(Cmp->operands(), AI))
        continue;
      IRBuilder<> B(Cmp);
      Value *Res = Cmp->getPredicate() == ICmpInst::ICMP_EQ ? static_cast<Value *>(IsAlloca) : B.CreateNot(IsAlloca);
      Cmp->replaceAllUsesWith(Res);
      Cmp->eraseFromParent();
      Changed = true;
    }

    Loads.clear();
    LoadNeedsPredication.clear();
    Stores.clear();
    Calls.clear();
    if (!collectSelectLeafConsumers(PN, Loads, Stores, Calls, ConvergentCache) ||
        (Loads.empty() && Stores.empty() && Calls.empty()) ||
        !canSplitLoads(Loads, PN, AI, Other, UseScratchSpacePrivateMemory, CanUsePredicatedLoads,
                       LoadNeedsPredication)) {
      if (IsAlloca->use_empty())
        IsAlloca->eraseFromParent();
      continue;
    }
    // Computed only now: the first instruction of Merge may have been one of the folded compares.
    Instruction *InsertPt = &*Merge->getFirstInsertionPt();
    RematPhis.clear();
    Value *RemOther = rematerializeInMerge(Other, Merge, OtherBB, InsertPt, *DT, RematPhis);
    IRBuilder<> SelB(InsertPt);
    SelB.SetCurrentDebugLocation(PN->getDebugLoc());
    Value *Sel = SelB.CreateSelect(IsAlloca, AI, RemOther);
    PN->replaceAllUsesWith(Sel);
    Sel->takeName(PN);
    PN->eraseFromParent();
    Changed = true;
  }
  return Changed;
}

bool splitSelectsOfRootedPointers(Function &F, bool UseScratchSpacePrivateMemory, bool CanUsePredicatedLoads,
                                  const DenseSet<const Value *> &ExtraRoots,
                                  DenseMap<const Function *, bool> &ConvergentCache) {
  SmallVector<SelectInst *, 16> WorkList;
  const DataLayout &DL = F.getParent()->getDataLayout();
  bool Changed = convertAllocaPhisToSelects(F, DL, ExtraRoots, UseScratchSpacePrivateMemory, CanUsePredicatedLoads,
                                            ConvergentCache);
  for (Instruction &I : instructions(F)) {
    auto *SI = dyn_cast<SelectInst>(&I);
    if (!SI || !SI->getType()->isPointerTy()) {
      continue;
    }
    auto IsRoot = [&](Value *V) {
      Value *Obj = IGCLLVM::getUnderlyingObject(V, DL);
      return isa<AllocaInst>(Obj) || ExtraRoots.contains(Obj);
    };
    if (IsRoot(SI->getTrueValue()) || IsRoot(SI->getFalseValue())) {
      WorkList.push_back(SI);
    }
  }
  SmallVector<Instruction *, 8> Loads;
  SmallVector<bool, 8> LoadNeedsPredication;
  SmallVector<Instruction *, 4> Stores;
  SmallVector<std::pair<CallInst *, Value *>, 4> Calls;
  for (SelectInst *SI : WorkList) {
    Loads.clear();
    Stores.clear();
    Calls.clear();
    LoadNeedsPredication.clear();
    if (!collectSelectLeafConsumers(SI, Loads, Stores, Calls, ConvergentCache)) {
      continue;
    }
    if (Loads.empty() && Stores.empty() && Calls.empty()) {
      continue;
    }

    if (!canSplitLoads(Loads, SI, SI->getTrueValue(), SI->getFalseValue(), UseScratchSpacePrivateMemory,
                       CanUsePredicatedLoads, LoadNeedsPredication)) {
      continue;
    }

    // Read before the load and store splits, which erase SI when it has no users left. Unlike the select, a branch on a
    // poison condition is undefined behavior, and the original call could run with a poison pointer.
    Value *CallCond = SI->getCondition();
    if (!Calls.empty() && !isGuaranteedNotToBeUndefOrPoison(CallCond)) {
      IRBuilder<> B(SI->getNextNode());
      CallCond = B.CreateFreeze(CallCond, CallCond->getName() + ".fr");
    }
    for (auto [LI, NeedPredicatedLoads] : llvm::zip(Loads, LoadNeedsPredication)) {
      splitLoadOfSelectPtr(cast<LoadInst>(LI), SI, NeedPredicatedLoads, DL, ExtraRoots);
    }
    for (Instruction *St : Stores) {
      splitStoreOfSelectPtr(cast<StoreInst>(St), SI, DL, ExtraRoots);
    }
    for (auto [CI, PtrArg] : Calls) {
      splitCallOfSelectPtr(CI, PtrArg, SI, CallCond, DL, ExtraRoots);
    }
    Changed = true;
  }
  return Changed;
}
} // anonymous namespace

namespace IGC {
class SplitSelectsOfAllocaPointers : public ModulePass {
public:
  static char ID;

  SplitSelectsOfAllocaPointers();

  StringRef getPassName() const override { return "SplitSelectsOfAllocaPointers"; }

  void getAnalysisUsage(AnalysisUsage &AU) const override {
    // Splitting of store and call consumers inserts an if/then/else, so the CFG is not preserved.
    AU.addRequired<CodeGenContextWrapper>();
    AU.addRequired<ModuleAllocaAnalysis>();
    AU.addRequired<MetaDataUtilsWrapper>();
  }

  bool runOnModule(Module &M) override;
};

ModulePass *createSplitSelectsOfAllocaPointers() { return new SplitSelectsOfAllocaPointers(); }
} // namespace IGC

using namespace IGC;

// Register pass to igc-opt
#define PASS_FLAG "igc-split-selects-of-alloca-pointers"
#define PASS_DESCRIPTION "Split SELECTs of alloca pointers into per-operand loads/stores"
#define PASS_CFG_ONLY false
#define PASS_ANALYSIS false
IGC_INITIALIZE_PASS_BEGIN(SplitSelectsOfAllocaPointers, PASS_FLAG, PASS_DESCRIPTION, PASS_CFG_ONLY, PASS_ANALYSIS)
IGC_INITIALIZE_PASS_DEPENDENCY(CodeGenContextWrapper)
IGC_INITIALIZE_PASS_DEPENDENCY(ModuleAllocaAnalysis)
IGC_INITIALIZE_PASS_DEPENDENCY(MetaDataUtilsWrapper)
IGC_INITIALIZE_PASS_END(SplitSelectsOfAllocaPointers, PASS_FLAG, PASS_DESCRIPTION, PASS_CFG_ONLY, PASS_ANALYSIS)

char IGC::SplitSelectsOfAllocaPointers::ID = 0;

IGC::SplitSelectsOfAllocaPointers::SplitSelectsOfAllocaPointers() : ModulePass(ID) {
  initializeSplitSelectsOfAllocaPointersPass(*PassRegistry::getPassRegistry());
}

bool IGC::SplitSelectsOfAllocaPointers::runOnModule(Module &M) {
  if (!IGC_IS_FLAG_ENABLED(EnableSelectOfAllocaPtrSplit)) {
    return false;
  }

  CodeGenContext *Ctx = getAnalysis<CodeGenContextWrapper>().getCodeGenContext();
  IGC_ASSERT(Ctx != nullptr);

  // When private memory is backed by scratch space, the duplicated loads can be
  // plain speculative loads (OOB reads are hardware-masked). Otherwise they must
  // be predicated so the not-taken operand is never dereferenced -- unless
  // DisablePredicatedLoadForAllocaPtrSelectSplit forces regular loads (for
  // testing).
  const bool UseScratchSpacePrivateMemory = getAnalysis<ModuleAllocaAnalysis>().safeToUseScratchSpace();
  const bool CanUsePredicatedLoads = Ctx->platform.hasLSC() && Ctx->platform.LSCEnabled();

  if (!UseScratchSpacePrivateMemory) {
    if (!CanUsePredicatedLoads && IGC_IS_FLAG_DISABLED(DisablePredicatedLoadForAllocaPtrSelectSplit)) {
      // Private memory in stateless global requires predicated loads, which are
      // unavailable and not explicitly disabled -> do not split.
      return false;
    }
  }

  IGCMD::MetaDataUtils *MdUtils = getAnalysis<MetaDataUtilsWrapper>().getMetaDataUtils();
  DenseSet<const Value *> RootArgs;
  if (IGC_IS_FLAG_ENABLED(EnableSOAAcrossCalls) && IGC_IS_FLAG_DISABLED(DisableSOAPromotion)) {
    SoAAcrossFNUtil::collectRootArgs(M, getAnalysisIfAvailable<GenXFunctionGroupAnalysis>(), MdUtils,
                                     /*VerifyAlloca=*/true, RootArgs);
  }

  bool Changed = false;
  DenseMap<const Function *, bool> ConvergentCache;
  for (Function &F : M) {
    if (F.isDeclaration() || MdUtils->findFunctionsInfoItem(&F) == MdUtils->end_FunctionsInfo()) {
      continue;
    }
    Changed |=
        splitSelectsOfRootedPointers(F, UseScratchSpacePrivateMemory, CanUsePredicatedLoads, RootArgs, ConvergentCache);
  }
  return Changed;
}
