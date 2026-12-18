/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#include "Compiler/CISACodeGen/SwitchJumpTable.hpp"
#include "AdaptorCommon/ImplicitArgs.hpp"
#include "Compiler/CISACodeGen/WIAnalysis.hpp"
#include "Compiler/CISACodeGen/helper.h"
#include "Compiler/CodeGenPublic.h"
#include "Compiler/IGCPassSupport.h"
#include "Compiler/MetaDataUtilsWrapper.h"
#include "GenISAIntrinsics/GenIntrinsicInst.h"
#include "common/igc_regkeys.hpp"

#include "common/LLVMWarningsPush.hpp"
#include <llvm/ADT/DenseMap.h>
#include <llvm/ADT/SetVector.h>
#include <llvm/Analysis/PostDominators.h>
#include <llvm/Analysis/ValueTracking.h>
#include <llvm/IR/Dominators.h>
#include <llvm/IR/InstIterator.h>
#include <llvm/IR/Instructions.h>
#include <llvm/IR/IntrinsicInst.h>
#include <llvm/IR/ValueHandle.h>
#include <llvm/Passes/PassBuilder.h>
#include <llvm/Transforms/Utils/BasicBlockUtils.h>
#include <llvm/Transforms/Utils/LowerSwitch.h>
#include "common/LLVMWarningsPop.hpp"
#include "llvmWrapper/IR/DerivedTypes.h"
#include "llvmWrapper/IR/Instructions.h"

using namespace llvm;
using namespace IGC;

std::optional<IGC::SwitchJumpTable> IGC::getSwitchJumpTable(const SwitchInst &SI) {
  unsigned BitWidth = SI.getCondition()->getType()->getIntegerBitWidth();
  if (SI.getNumCases() == 0 || (BitWidth != 8 && BitWidth != 16 && BitWidth != 32))
    return std::nullopt;

  APInt Low = SI.case_begin()->getCaseValue()->getValue().zextOrTrunc(32), High = Low;
  for (auto &Case : SI.cases()) {
    APInt Value = Case.getCaseValue()->getValue().zextOrTrunc(32);
    Low = APIntOps::smin(Low, Value);
    High = APIntOps::smax(High, Value);
  }
  uint64_t NumEntries = (High - Low).getZExtValue() + 1;
  if (NumEntries > SwitchJumpTable::MaxNumEntries)
    return std::nullopt;
  return SwitchJumpTable{Low, unsigned(NumEntries)};
}

bool IGC::shouldPropagateSwitches(const CodeGenContext &Ctx) {
  return IGC_IS_FLAG_ENABLED(EnablePropagateSwitches) && Ctx.type == ShaderType::OPENCL_SHADER &&
         !Ctx.getModuleMetaData()->compOpt.OptDisable && Ctx.platform.supportsSwitchJump();
}

namespace {
// Like LowerSwitch, uses the most popular case destination if the default is unreachable.
BasicBlock *getReachableDefault(const SwitchInst &SI) {
  BasicBlock *Default = SI.getDefaultDest();
  if (!isa<UnreachableInst>(IGCLLVM::getFirstNonPHIOrDbg(Default)))
    return Default;

  SmallDenseMap<BasicBlock *, unsigned, 8> Popularity;
  unsigned MaxPopularity = 0;
  BasicBlock *MostPopular = Default;

  for (auto &Case : SI.cases()) {
    BasicBlock *Dest = SI.getSuccessor(Case.getSuccessorIndex());
    unsigned Count = ++Popularity[Dest];

    if (Count > MaxPopularity) {
      MaxPopularity = Count;
      MostPopular = Dest;
    }
  }
  return MostPopular;
}

// Replaces an unreachable default of SI, which would later become a jump to the
// function exit, with the most popular case destination.
bool replaceUnreachableDefault(SwitchInst &SI) {
  BasicBlock *OldDefault = SI.getDefaultDest();
  BasicBlock *NewDefault = getReachableDefault(SI);
  if (NewDefault == OldDefault)
    return false;

  BasicBlock *BB = SI.getParent();
  OldDefault->removePredecessor(BB);
  SI.setDefaultDest(NewDefault);

  unsigned NumRemoved = 0;
  for (auto It = SI.case_begin(); It != SI.case_end();) {
    if (It->getCaseSuccessor() == NewDefault) {
      It = SI.removeCase(It);
      ++NumRemoved;
    } else {
      ++It;
    }
  }

  // Keep one PHI entry for the new default edge.
  for (unsigned I = 1; I < NumRemoved; ++I)
    NewDefault->removePredecessor(BB, /*KeepOneInputPHIs=*/true);

  // The branch weights no longer match the cases.
  SI.setMetadata(LLVMContext::MD_prof, nullptr);
  return true;
}

// Replaces the unreachable defaults of the switches in F. Only the lowerings
// after the optimizer do it: the optimizer still uses an unreachable default
// (e.g. GVN learns the value in each case) and SimplifyCFG puts it back.
bool replaceUnreachableDefaults(Function &F) {
  bool Changed = false;
  for (BasicBlock &BB : F)
    if (auto *SI = dyn_cast<SwitchInst>(BB.getTerminator()))
      Changed |= replaceUnreachableDefault(*SI);
  return Changed;
}

// Returns whether a switch fits in a jump table that is likely faster than a compare tree.
bool mayBecomeJumpTable(const SwitchInst &SI) {
  std::optional<SwitchJumpTable> Table = getSwitchJumpTable(SI);
  if (!Table)
    return false;

  // The destination of each table entry.
  const BasicBlock *Default = getReachableDefault(SI);
  SmallVector<const BasicBlock *, 64> Entries(Table->NumEntries, Default);
  for (auto &Case : SI.cases())
    Entries[Table->getEntry(Case.getCaseValue()->getValue())] = Case.getCaseSuccessor();

  // Count the ranges: runs of entries with one destination, not the default.
  unsigned NumRanges = 0;
  const BasicBlock *Prev = Default;
  for (const BasicBlock *BB : Entries) {
    if (BB != Default && BB != Prev)
      ++NumRanges;
    Prev = BB;
  }

  return NumRanges >= IGC_GET_FLAG_VALUE(SwitchJumpTableMinCases) &&
         NumRanges * 100 >= Table->NumEntries * IGC_GET_FLAG_VALUE(SwitchJumpTableMinDensity);
}

// Lowers the switches of F for which ShouldKeep returns false and keeps the
// others. LowerSwitch lowers all switches, so the switches to keep are hidden
// from it while it runs.
bool lowerSwitchesExcept(Function &F, function_ref<bool(const SwitchInst &)> ShouldKeep, FunctionAnalysisManager &FAM) {
  SmallVector<SwitchInst *> SwitchesToKeep;
  unsigned NumSwitches = 0;
  for (BasicBlock &BB : F) {
    if (auto *SI = dyn_cast<SwitchInst>(BB.getTerminator())) {
      if (ShouldKeep(*SI))
        SwitchesToKeep.push_back(SI);
      NumSwitches++;
    }
  }

  // Nothing to do if all switches are kept.
  if (SwitchesToKeep.size() == NumSwitches)
    return false;

  Value *Address = PoisonValue::get(IGCLLVM::getInt8PtrTy(F.getContext()));

  // Hide the switches to keep behind an indirectbr to the same successors, which
  // keeps the CFG and the phis. LowerSwitch may delete the block of an
  // indirectbr, so it is held by a WeakVH.
  SmallVector<std::pair<SwitchInst *, WeakVH>> Hidden;
  for (SwitchInst *SI : SwitchesToKeep) {
    IndirectBrInst *Placeholder = IndirectBrInst::Create(Address, SI->getNumSuccessors(), SI->getParent());
    for (unsigned I = 0; I < SI->getNumSuccessors(); ++I) {
      Placeholder->addDestination(SI->getSuccessor(I));
      // Out of its block, the switch must not stay a predecessor.
      SI->setSuccessor(I, nullptr);
    }
    SI->removeFromParent();
    Hidden.push_back({SI, Placeholder});
  }

  // Lower the other switches.
  FAM.invalidate(F, LowerSwitchPass().run(F, FAM));

  // Put the hidden switches back.
  for (auto &[SI, Placeholder] : Hidden) {
    // LowerSwitch deleted the block of the switch.
    if (!Placeholder) {
      SI->deleteValue();
      continue;
    }
    auto *IndirectBr = cast<IndirectBrInst>(Placeholder);
    for (unsigned I = 0; I < SI->getNumSuccessors(); ++I)
      SI->setSuccessor(I, IndirectBr->getDestination(I));
    ReplaceInstWithInst(IndirectBr, SI);
  }
  return true;
}

// In
//   if (x == sub_group_broadcast_first(x))
//     switch (x) { ... }
// the switch is uniform, as PropagateCmpUniformity replaces x there with the
// uniform operand. Collects such edges: from a branch on V == X or V != X into
// the successor where V equals X.
void collectEqualityEdges(const Value &V, SmallVectorImpl<BasicBlockEdge> &Edges) {
  Edges.clear();
  for (const User *U : V.users()) {
    // An icmp eq or ne of V and another value.
    auto *Cmp = dyn_cast<ICmpInst>(U);
    if (!Cmp || !Cmp->isEquality())
      continue;

    for (const User *CmpUser : Cmp->users()) {
      auto *Br = dyn_cast<IGCLLVM::CondBrInst>(CmpUser);
      if (!Br)
        continue;

      // The successor where the operands are equal: the true one for eq, the
      // false one for ne.
      unsigned EqualSucc = Cmp->getPredicate() == ICmpInst::ICMP_EQ ? 0 : 1;
      Edges.emplace_back(Br->getParent(), Br->getSuccessor(EqualSucc));
    }
  }
}

// Lowers the switches of M except those that can become jump tables and are not
// on a value that surely differs between the channels. The kept switches are
// left for WIAnalysis.
bool lowerSwitchesExceptCandidates(Module &M, IGCMD::MetaDataUtils *MDUtils, ModuleMetaData *ModMD,
                                   FunctionAnalysisManager &FAM) {
  auto HasSwitch = [](Function &F) {
    return any_of(F, [](BasicBlock &BB) { return isa<SwitchInst>(BB.getTerminator()); });
  };
  if (none_of(M, HasSwitch))
    return false;

  // The values that surely differ between the channels.
  SetVector<const Value *> DivergentValues;

  // Start from the local IDs, lane IDs, atomics, prefix operations, block reads
  // and subroutine arguments, which WIAnalysis treats as divergent.
  // TODO: Use UniformityAnalysis with the TTI divergence hooks instead, once
  // all supported LLVM versions have them, so that the sources are listed once.
  for (Function &F : M) {
    if (isEntryFunc(MDUtils, &F)) {
      ImplicitArgs IAs(F, MDUtils, ModMD);
      for (auto LocalId : {ImplicitArg::LOCAL_ID_X, ImplicitArg::LOCAL_ID_Y, ImplicitArg::LOCAL_ID_Z})
        if (Argument *Arg = IAs.getImplicitArg(F, LocalId))
          DivergentValues.insert(Arg);
    } else if (F.hasFnAttribute(llvm::Attribute::NoInline) || F.hasFnAttribute("visaStackCall")) {
      for (Argument &Arg : F.args())
        DivergentValues.insert(&Arg);
    }

    for (Instruction &I : instructions(F)) {
      // Atomics, local IDs, lane IDs, prefix operations and block reads give
      // each channel its own value, whatever their operands.
      auto *GII = dyn_cast<GenIntrinsicInst>(&I);
      if (I.isAtomic() || (GII && IsAtomicIntrinsic(GetOpCode(GII)))) {
        DivergentValues.insert(&I);
      } else if (GII) {
        switch (GII->getIntrinsicID()) {
        case GenISAIntrinsic::GenISA_getLocalID_X:
        case GenISAIntrinsic::GenISA_getLocalID_Y:
        case GenISAIntrinsic::GenISA_getLocalID_Z:
        case GenISAIntrinsic::GenISA_simdLaneId:
        case GenISAIntrinsic::GenISA_simdLaneIdReplicate:
        case GenISAIntrinsic::GenISA_WavePrefix:
        case GenISAIntrinsic::GenISA_WaveClusteredPrefix:
        case GenISAIntrinsic::GenISA_QuadPrefix:
        case GenISAIntrinsic::GenISA_simdBlockRead:
        case GenISAIntrinsic::GenISA_simdBlockReadBindless:
        case GenISAIntrinsic::GenISA_simdMediaBlockRead:
        case GenISAIntrinsic::GenISA_LSC2DBlockRead:
        case GenISAIntrinsic::GenISA_LSC2DBlockReadAddrPayload:
          DivergentValues.insert(&I);
          break;
        default:
          break;
        }
      }
    }
  }

  // Add their users, also through private memory, calls and divergent
  // branches. By index, as inserting may reallocate.
  auto MarkAlloca = [&](const Value *Ptr) {
    if (auto *Alloca = dyn_cast<AllocaInst>(getUnderlyingObject(Ptr)))
      DivergentValues.insert(Alloca);
  };
  SmallVector<BasicBlockEdge> EqualityEdges;
  for (unsigned Next = 0; Next < DivergentValues.size(); ++Next) {
    const Value *V = DivergentValues[Next];
    collectEqualityEdges(*V, EqualityEdges);
    for (const Use &U : V->uses()) {
      auto *I = cast<Instruction>(U.getUser());

      // A ballot, a reduction and a read of one channel have the same value in
      // all channels, unless the predicate of the reduction or the channel read
      // differs between the channels.
      if (auto *GII = dyn_cast<GenIntrinsicInst>(I)) {
        switch (GII->getIntrinsicID()) {
        case GenISAIntrinsic::GenISA_WaveBallot:
          continue;
        case GenISAIntrinsic::GenISA_WaveAll:
        case GenISAIntrinsic::GenISA_WaveBroadcast:
        case GenISAIntrinsic::GenISA_WaveShuffleIndex:
          if (U.getOperandNo() == 0)
            continue;
          break;
        default:
          break;
        }
      }

      // Skip a use where V equals the other operand of an icmp, as that operand
      // may be uniform.
      if (!EqualityEdges.empty()) {
        auto &DT = FAM.getResult<DominatorTreeAnalysis>(*I->getFunction());
        if (any_of(EqualityEdges, [&](const BasicBlockEdge &Edge) { return DT.dominates(Edge, U); }))
          continue;
      }

      DivergentValues.insert(I);
      if (auto *Store = dyn_cast<StoreInst>(I)) {
        MarkAlloca(Store->getPointerOperand());
      } else if (auto *MI = dyn_cast<MemIntrinsic>(I)) {
        MarkAlloca(MI->getDest());
      } else if (auto *CB = dyn_cast<CallBase>(I); CB && !isa<IntrinsicInst>(CB)) {
        for (const Value *Arg : CB->args())
          MarkAlloca(Arg);
        // The argument of a direct callee that receives the divergent value. The
        // arguments are the first operands of a call, and the variadic ones have
        // no Argument.
        Function *Callee = CB->getCalledFunction();
        if (Callee && U.getOperandNo() < Callee->arg_size())
          DivergentValues.insert(Callee->getArg(U.getOperandNo()));
      } else if (isa<IGCLLVM::CondBrInst>(I) || isa<SwitchInst>(I)) {
        // Channels that take different successors meet at the immediate
        // post-dominator, unless they leave the function on different paths.
        auto &PDT = FAM.getResult<PostDominatorTreeAnalysis>(*I->getFunction());
        if (BasicBlock *Join = PDT.getNode(I->getParent())->getIDom()->getBlock())
          for (PHINode &Phi : Join->phis())
            if (!Phi.hasConstantValue())
              DivergentValues.insert(&Phi);
      }
    }
  }

  // Lower the switches on a divergent value and those that cannot become jump
  // tables.
  auto MayBeUniformJumpTable = [&](const SwitchInst &SI) {
    return !DivergentValues.count(&SI) && mayBecomeJumpTable(SI);
  };
  bool Changed = false;
  for (Function &F : M)
    Changed |= lowerSwitchesExcept(F, MayBeUniformJumpTable, FAM);
  return Changed;
}

class LowerSwitchExceptJumpTableCandidatesLPM : public ModulePass {
public:
  static char ID;
  LowerSwitchExceptJumpTableCandidatesLPM(bool EstimateIfUniform = true)
      : ModulePass(ID), EstimateIfUniform(EstimateIfUniform) {
    initializeLowerSwitchExceptJumpTableCandidatesLPMPass(*PassRegistry::getPassRegistry());
    PB.registerFunctionAnalyses(FAM);
  }
  StringRef getPassName() const override { return "Lower Switch Except Jump Table Candidates"; }
  void getAnalysisUsage(AnalysisUsage &AU) const override { AU.addRequired<MetaDataUtilsWrapper>(); }
  bool runOnModule(Module &M) override {
    bool Changed = false;
    if (EstimateIfUniform) {
      auto &MDUW = getAnalysis<MetaDataUtilsWrapper>();
      Changed = lowerSwitchesExceptCandidates(M, MDUW.getMetaDataUtils(), MDUW.getModuleMetaData(), FAM);
    } else {
      // The divergent switches were lowered in the first run; the ones found
      // later are left for WIAnalysis.
      for (Function &F : M) {
        Changed |= lowerSwitchesExcept(F, mayBecomeJumpTable, FAM);
        Changed |= replaceUnreachableDefaults(F);
      }
    }
    FAM.clear();
    return Changed;
  }

private:
  bool EstimateIfUniform;
  FunctionAnalysisManager FAM;
  PassBuilder PB;
};

class LowerSwitchExceptJumpTables : public FunctionPass {
public:
  static char ID;
  LowerSwitchExceptJumpTables() : FunctionPass(ID) {
    initializeLowerSwitchExceptJumpTablesPass(*PassRegistry::getPassRegistry());
    PB.registerFunctionAnalyses(FAM);
  }
  StringRef getPassName() const override { return "Lower Switch Except Jump Tables"; }
  void getAnalysisUsage(AnalysisUsage &AU) const override { AU.addRequired<WIAnalysis>(); }
  bool runOnFunction(Function &F) override {
    WIAnalysis &WI = getAnalysis<WIAnalysis>();
    // switchjmp takes one index for all channels, so the value has to be uniform.
    auto BecomesJumpTable = [&](const SwitchInst &SI) {
      return WI.isUniform(SI.getCondition()) && mayBecomeJumpTable(SI);
    };
    bool Changed = lowerSwitchesExcept(F, BecomesJumpTable, FAM);
    Changed |= replaceUnreachableDefaults(F);
    return Changed;
  }

private:
  FunctionAnalysisManager FAM;
  PassBuilder PB;
};

} // namespace

char LowerSwitchExceptJumpTableCandidatesLPM::ID = 0;

#define PASS_FLAG "igc-lower-switch-except-jump-table-candidates"
#define PASS_DESCRIPTION "Lower all switches except jump table candidates that may be uniform"
#define PASS_CFG_ONLY false
#define PASS_ANALYSIS false
IGC_INITIALIZE_PASS_BEGIN(LowerSwitchExceptJumpTableCandidatesLPM, PASS_FLAG, PASS_DESCRIPTION, PASS_CFG_ONLY,
                          PASS_ANALYSIS)
IGC_INITIALIZE_PASS_DEPENDENCY(MetaDataUtilsWrapper)
IGC_INITIALIZE_PASS_END(LowerSwitchExceptJumpTableCandidatesLPM, PASS_FLAG, PASS_DESCRIPTION, PASS_CFG_ONLY,
                        PASS_ANALYSIS)
#undef PASS_FLAG
#undef PASS_DESCRIPTION
#undef PASS_CFG_ONLY
#undef PASS_ANALYSIS

char LowerSwitchExceptJumpTables::ID = 0;

#define PASS_FLAG "igc-lower-switch-except-jump-tables"
#define PASS_DESCRIPTION "Lower all switches except uniform jump table candidates"
#define PASS_CFG_ONLY false
#define PASS_ANALYSIS false
IGC_INITIALIZE_PASS_BEGIN(LowerSwitchExceptJumpTables, PASS_FLAG, PASS_DESCRIPTION, PASS_CFG_ONLY, PASS_ANALYSIS)
IGC_INITIALIZE_PASS_DEPENDENCY(WIAnalysis)
IGC_INITIALIZE_PASS_END(LowerSwitchExceptJumpTables, PASS_FLAG, PASS_DESCRIPTION, PASS_CFG_ONLY, PASS_ANALYSIS)
#undef PASS_FLAG
#undef PASS_DESCRIPTION
#undef PASS_CFG_ONLY
#undef PASS_ANALYSIS

ModulePass *IGC::createLowerSwitchExceptJumpTableCandidatesPass(bool EstimateIfUniform) {
  return new LowerSwitchExceptJumpTableCandidatesLPM(EstimateIfUniform);
}

FunctionPass *IGC::createLowerSwitchExceptJumpTablesPass() { return new LowerSwitchExceptJumpTables(); }

#if LLVM_VERSION_MAJOR >= 16
PreservedAnalyses LowerSwitchExceptJumpTableCandidatesNPM::run(Module &M, ModuleAnalysisManager &AM) {
  auto &MD = AM.getResult<MetaDataUtilsAnalysis>(M);
  auto &FAM = AM.getResult<FunctionAnalysisManagerModuleProxy>(M).getManager();
  bool Changed = lowerSwitchesExceptCandidates(M, MD.MdUtils, MD.ModMD, FAM);
  return Changed ? PreservedAnalyses::none() : PreservedAnalyses::all();
}
#endif // LLVM_VERSION_MAJOR >= 16
