/*========================== begin_copyright_notice ============================

Copyright (C) 2022 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#include "Compiler/CISACodeGen/RematAddressArithmetic.h"
#include "Compiler/IGCPassSupport.h"
#include "Probe/Assertion.h"

#include "common/LLVMWarningsPush.hpp"
#include "llvm/Analysis/PostDominators.h"
#include "llvm/Analysis/LoopInfo.h"
#include "llvm/ADT/BreadthFirstIterator.h"
#include "llvm/ADT/DenseMap.h"
#include "llvm/ADT/STLExtras.h"
#include "llvm/Support/CommandLine.h"
#include "llvm/Transforms/Utils/Local.h"
#include "common/LLVMWarningsPop.hpp"
#include "llvmWrapper/IR/Instructions.h"
#include "Compiler/CISACodeGen/Platform.hpp"
#include "Compiler/CISACodeGen/IGCLivenessAnalysis.h"
#include "Compiler/CISACodeGen/PatternMatchPass.hpp"
#include "GenISAIntrinsics/GenIntrinsicInst.h"
#include <fstream>
#include <functional>

using namespace llvm;
using namespace IGC;

static cl::opt<bool> FirstCompileOpt("remat-first-compile", cl::init(false), cl::Hidden,
                                     cl::desc("Run the default-constructed pass in first-compile mode: roll "
                                              "back rematerialization that does not reach the pressure budget"));

static cl::opt<bool> WidestSIMD("remat-widest-simd", cl::init(false), cl::Hidden,
                                cl::desc("Estimate register pressure in the default-constructed pass at the "
                                         "widest allowed SIMD instead of the best-guess SIMD"));

namespace IGC {
enum REMAT_OPTIONS : uint8_t {
#define REMAT_FLAG(Name, Val, Description) Name = Val,
#include "igc_regkeys_enums_defs.h"
  REMAT_MASK
#undef REMAT_FLAG
#undef REMAT_MASK
      REMAT_ALL = 255
};
} // namespace IGC

static Value *getPrivateMemoryValue(Function &F);

namespace {

// A reversible IR edit. Edits are recorded as they are made, and the transaction is then either committed or rolled
// back. Instructions are never deleted before the commit: removed ones are only detached from their block together
// with the instruction that followed them, which lets a rollback put them back where they were.
class IRTransaction {
public:
  IRTransaction() = default;
  IRTransaction(const IRTransaction &) = delete;
  IRTransaction &operator=(const IRTransaction &) = delete;
  ~IRTransaction() { IGC_ASSERT_MESSAGE(isClosed(), "transaction was neither committed nor rolled back"); }

  // Makes U use New and remembers the old value.
  void replaceUse(Use &U, Value *New) {
    RewrittenUses.push_back({&U, U.get()});
    U.set(New);
  }

  // Registers an instruction inserted by the transaction. A rollback erases it.
  void created(Instruction *I) { Created.push_back(I); }

  // Called for every instruction the transaction deletes, just before it is deleted.
  std::function<void(Instruction *)> OnDelete;

  // Registers an instruction whose uses were all replaced. detachDead() removes it when it is really dead.
  void replaced(Instruction *I) { Replaced.push_back(I); }

  // Removes I from its block without deleting it.
  void detach(Instruction *I) {
    Detached.push_back({I, I->getNextNode()});
    I->removeFromParent();
  }

  // Detaches the replaced instructions that have no users left, and the operands only they kept alive. This is
  // the IR that is left once dead code is removed, which is what an analysis run before the commit has to see.
  void detachDead() {
    llvm::SmallSetVector<Instruction *, 16> Dead;
    llvm::SmallVector<Instruction *, 16> Worklist(Replaced.begin(), Replaced.end());
    while (!Worklist.empty()) {
      Instruction *I = Worklist.pop_back_val();
      if (Dead.count(I) || !llvm::wouldInstructionBeTriviallyDead(I))
        continue;
      if (!llvm::all_of(I->users(), [&](User *U) { return Dead.count(cast<Instruction>(U)); }))
        continue;
      Dead.insert(I);
      for (Value *Op : I->operands())
        if (auto *OpI = dyn_cast<Instruction>(Op))
          Worklist.push_back(OpI);
    }
    for (Instruction *I : Dead)
      detach(I);
    Replaced.clear();
  }

  // Keeps the edit: the detached instructions are deleted.
  // The detached instructions can use each other, so every reference is dropped before the first one is deleted.
  void commit() {
    for (auto &D : Detached) {
      if (OnDelete)
        OnDelete(D.I);
      D.I->dropAllReferences();
    }
    for (auto &D : Detached)
      D.I->deleteValue();
    clear();
  }

  // Restores the IR: uses point to their old values, detached instructions return to their place, and the inserted
  // instructions are erased. Clones in a chain use each other, so as in commit() every reference is dropped before
  // the first one is erased.
  void rollback() {
    for (auto &[U, V] : llvm::reverse(RewrittenUses))
      U->set(V);
    // Reverse order of detaching, so the recorded successor is always in a block again.
    for (auto &D : llvm::reverse(Detached))
      IGCLLVM::insertBefore(D.I, D.Next);
    for (Instruction *I : Created) {
      if (OnDelete)
        OnDelete(I);
      I->dropAllReferences();
    }
    for (Instruction *I : Created)
      I->eraseFromParent();
    clear();
  }

private:
  struct DetachedInst {
    Instruction *I;
    Instruction *Next;
  };

  bool isClosed() const { return RewrittenUses.empty() && Created.empty() && Replaced.empty() && Detached.empty(); }
  void clear() {
    RewrittenUses.clear();
    Created.clear();
    Replaced.clear();
    Detached.clear();
  }

  SmallVector<std::pair<Use *, Value *>, 64> RewrittenUses;
  SmallVector<Instruction *, 64> Created;
  SmallVector<Instruction *, 16> Replaced;
  SmallVector<DetachedInst, 64> Detached;
};

class RematAddressArithmetic : public FunctionPass {

public:
  static char ID;

  RematAddressArithmetic() : FunctionPass(ID) {
    initializeRematAddressArithmeticPass(*PassRegistry::getPassRegistry());
  }

  virtual void getAnalysisUsage(llvm::AnalysisUsage &AU) const override {
    AU.setPreservesCFG();
    AU.addRequired<PostDominatorTreeWrapperPass>();
  }

  bool runOnFunction(Function &) override;

private:
  bool rematerializePrivateMemoryAddressCalculation(Function &F);
  bool rematerializePhiMemoryAddressCalculation(Function &F);
  bool rematerialize(Instruction *I, SmallVectorImpl<Value *> &Chain);
};

class CloneAddressArithmetic : public FunctionPass {
public:
  static char ID;
  WIAnalysis *WI = nullptr;

  ~CloneAddressArithmetic() { Uses.clear(); }
  // REMAT_ARGS and REMAT_COMPARISONS each carry an extra gate, applied in the
  // delegated-to constructor so every constructor and every route observes it.
  static IGC::REMAT_OPTIONS applyCategoryGates(IGC::REMAT_OPTIONS options) {
    if (IGC_IS_FLAG_DISABLED(RematDataAllowCMP))
      options = static_cast<IGC::REMAT_OPTIONS>(options & ~REMAT_COMPARISONS);

    if (IGC_IS_FLAG_DISABLED(RematCollectCallArgs))
      options = static_cast<IGC::REMAT_OPTIONS>(options & ~REMAT_ARGS);

    return options;
  }

  CloneAddressArithmetic()
      : CloneAddressArithmetic(REMAT_ALL, IGC_GET_FLAG_VALUE(RematChainLimit), IGC_GET_FLAG_VALUE(RematFlowThreshold),
                               IGC_GET_FLAG_VALUE(RematRPELimit),
                               WidestSIMD ? widestAllowedSIMDSize : bestGuessSIMDSize, FirstCompileOpt) {}

  CloneAddressArithmetic(unsigned ChainLimit, unsigned FlowThresholdPercent, unsigned RPELimitPercent,
                         RematSIMDSizeFn GetSIMDSize = bestGuessSIMDSize, bool FirstCompile = false)
      : CloneAddressArithmetic(REMAT_ALL, ChainLimit, FlowThresholdPercent, RPELimitPercent, GetSIMDSize,
                               FirstCompile) {}

  CloneAddressArithmetic(IGC::REMAT_OPTIONS options, unsigned ChainLimit, unsigned FlowThresholdPercent,
                         unsigned RPELimitPercent, RematSIMDSizeFn GetSIMDSize = bestGuessSIMDSize,
                         bool FirstCompile = false)
      : FunctionPass(ID), m_rematFlags(applyCategoryGates(options)), m_chainLimit(ChainLimit),
        m_flowThresholdPercent(FlowThresholdPercent), m_rpeLimitPercent(RPELimitPercent), m_getSIMDSize(GetSIMDSize),
        m_firstCompile(FirstCompile) {

    initializeCloneAddressArithmeticPass(*PassRegistry::getPassRegistry());
  }

  CloneAddressArithmetic(const CloneAddressArithmetic &) = delete;            // Delete copy-constructor
  CloneAddressArithmetic &operator=(const CloneAddressArithmetic &) = delete; // Delete assignment operator

  virtual void getAnalysisUsage(llvm::AnalysisUsage &AU) const override {
    AU.setPreservesCFG();
    AU.addRequired<IGCLivenessAnalysis>();
    AU.addRequired<CodeGenContextWrapper>();
    AU.addRequired<WIAnalysis>();
    // Used to weight pressure area by estimated execution frequency, so a
    // cold-path improvement cannot hide a hot-loop penalty.
    AU.addRequired<llvm::LoopInfoWrapperPass>();
  }

  // The quantities a rewrite is judged on. Pressure is in registers.
  struct PressureMetrics {
    unsigned int Peak = 0;
    // Pressure summed across instruction positions: distinguishes a brief
    // spike from pressure sustained across a long region.
    uint64_t Area = 0;
    uint64_t WeightedArea = 0;
    // Only the part of the pressure that exceeds the register budget, which is
    // the only part that can actually produce spill.
    uint64_t AboveBudget = 0;
    uint64_t WeightedAboveBudget = 0;
  };

  using RematChain = llvm::SmallVector<llvm::Instruction *, 16>;
  using RematSet = llvm::SmallSetVector<llvm::Instruction *, 16>;
  using RematPair = std::pair<RematSet, RematSet>;
  using SliceToRematTargetVector = llvm::SmallVector<RematPair, 16>;

  bool runOnFunction(Function &) override;

  std::unordered_map<llvm::Value *, unsigned int> Uses;
  std::unordered_map<llvm::Instruction *, unsigned int> FlowMap;
  SliceToRematTargetVector Vector;
  RematSet MinCut;

  std::unique_ptr<std::ofstream> OutputLogFile;
  std::string LogStr;
  llvm::raw_string_ostream OutputLogStream = raw_string_ostream(LogStr);

  CodeGenContext *CGCtx = nullptr;
  IGCLivenessAnalysisRunner *RPE = nullptr;
  GenXFunctionGroupAnalysis *FGA = nullptr;

  unsigned int SIMD = 0;
  unsigned int MaxPressure = 0;
  llvm::Function *Func = nullptr;
  llvm::LoopInfo *LI = nullptr;

  // Register budget a rewrite is measured against, in registers.
  unsigned int TrialBudget = 0;

  // Set when RematRPELimit is 0: apply every legal rewrite without measuring.
  // Used by the lit tests, which need the rewrites to be observable in small
  // functions that are nowhere near the register budget.
  bool ForceRemat = false;
  // Clones created by the rewrite currently under trial, in creation order.
  llvm::SmallVector<llvm::Instruction *, 32> RematClones;

  // Drops V's WIAnalysis entry before V is deleted. This pass preserves the CFG and
  // WIAnalysis is a CFG-only analysis, so the analysis outlives the pass, and its map is
  // keyed by address: a deleted clone's entry would be reported for whatever value a
  // later pass allocates in the same place.
  void forgetUniformity(llvm::Value *V) {
    if (WI)
      WI->Runner.incRemoveDepend(V);
  }
  // Pressure of each block of the function as it currently stands, so that a
  // trial re-measures only the blocks it changed. Empty until measureAllBlocks()
  // fills it; cleared whenever liveness is recomputed from scratch.
  llvm::DenseMap<llvm::BasicBlock *, PressureMetrics> BlockMetrics;

private:
  IGC::REMAT_OPTIONS m_rematFlags = REMAT_NONE;
  unsigned m_chainLimit = 0;
  unsigned m_flowThresholdPercent = 0;
  unsigned m_rpeLimitPercent = 0;
  RematSIMDSizeFn m_getSIMDSize = bestGuessSIMDSize;
  bool m_firstCompile = false;
  bool greedyRemat(Function &F);
  bool singleFlowRemat(Function &F);
  bool rematerialize(RematSet &ToProcess, unsigned int FlowThreshold, IRTransaction &Tx, bool OwnedChainsOnly);
  bool isRegPressureLow(Function &F);
  bool skipChain(RematChain &Chain, Instruction *Root);

  RematChain collectRematChain(llvm::Instruction *I, unsigned int NumOfUsesLimit, const RematSet *OwnedSeeds);

  unsigned int getFlowThreshold(RematSet &ToProcess, Function &F);

  void countUses(Function &);
  void speculateWholeChain(RematSet &ToProcess, unsigned int UsesLimit, bool OwnedChainsOnly);
  void collectInstToProcess(RematSet &ToProcess, Function &F);
  void addToSystem(CloneAddressArithmetic::RematSet &Set, llvm::Instruction *I);
  void computeFlow(RematSet &ToProcess);
  void computeFlow(llvm::Instruction *I);
  llvm::Instruction *cloneWithDependency(llvm::Instruction *I);
  void rematWholeChain(llvm::Instruction *I, RematChain &Chain);
  unsigned int measurePressure(Function &F);
  unsigned int pressureBudget(Function &F);
  unsigned int simd16DropPressure(Function &F, unsigned int Budget);
  bool prefersSIMD16OnVRT(Function &F);
  unsigned int retryPressureBudget(Function &F);
  bool isOwnedByFlow(Instruction *Op, const RematSet &Seeds);
  void commitIfBudgetReached(Function &F, IRTransaction &Remat, unsigned int Budget, unsigned int SIMD16Pressure);
  void rematerializeWithinBudget(Function &F, RematSet &ToProcess, unsigned int FlowThreshold, bool OwnedChainsOnly);
  void estimateProfit(RematSet &ToProcess);
  void initializeLogFile(Function &F);
  void writeLog();

  PressureMetrics measureBlock(llvm::BasicBlock *BB);
  PressureMetrics measureAllBlocks();
  PressureMetrics sumBlockMetrics();
  void updateLiveness(llvm::Value *V, IGC::BBSet &OutChanged);
  void forgetLiveness(llvm::Value *V);
  bool isImprovement(const PressureMetrics &Before, const PressureMetrics &After);
  uint64_t blockWeight(llvm::BasicBlock *BB);
};
} // end namespace

FunctionPass *IGC::createCloneAddressArithmeticPass(unsigned ChainLimit, unsigned FlowThresholdPercent,
                                                    unsigned RPELimitPercent, RematSIMDSizeFn GetSIMDSize,
                                                    bool FirstCompile) {
  return new CloneAddressArithmetic(ChainLimit, FlowThresholdPercent, RPELimitPercent, GetSIMDSize, FirstCompile);
}
FunctionPass *IGC::createCloneAddressArithmeticPassWithFlags(IGC::REMAT_OPTIONS options, unsigned ChainLimit,
                                                             unsigned FlowThresholdPercent, unsigned RPELimitPercent,
                                                             RematSIMDSizeFn GetSIMDSize, bool FirstCompile) {
  return new CloneAddressArithmetic(options, ChainLimit, FlowThresholdPercent, RPELimitPercent, GetSIMDSize,
                                    FirstCompile);
}

char CloneAddressArithmetic::ID = 0;

#define PASS_FLAG_2 "igc-clone-address-arithmetic"
#define PASS_DESC_2 "Clone Address Arithmetic"
#define PASS_CFG_ONLY_2 false
#define PASS_ANALYSIS_2 false
namespace IGC {
IGC_INITIALIZE_PASS_BEGIN(CloneAddressArithmetic, PASS_FLAG_2, PASS_DESC_2, PASS_CFG_ONLY_2, PASS_ANALYSIS_2)
IGC_INITIALIZE_PASS_DEPENDENCY(IGCLivenessAnalysis)
IGC_INITIALIZE_PASS_DEPENDENCY(WIAnalysis)
IGC_INITIALIZE_PASS_DEPENDENCY(CodeGenContextWrapper)
IGC_INITIALIZE_PASS_DEPENDENCY(LoopInfoWrapperPass)
IGC_INITIALIZE_PASS_END(CloneAddressArithmetic, PASS_FLAG_2, PASS_DESC_2, PASS_CFG_ONLY_2, PASS_ANALYSIS_2)
} // namespace IGC

#define DEBUG IGC_IS_FLAG_ENABLED(RematLog)
#if 1
#define PRINT_LOG(Str)                                                                                                 \
  if (IGC_IS_FLAG_ENABLED(RematLog))                                                                                   \
    OutputLogStream << Str;
#define PRINT_LOG_NL(Str)                                                                                              \
  if (IGC_IS_FLAG_ENABLED(RematLog))                                                                                   \
    OutputLogStream << Str << "\n";
#define PRINT_INST(I)                                                                                                  \
  if (IGC_IS_FLAG_ENABLED(RematLog)) {                                                                                 \
    I->print(OutputLogStream, false);                                                                                  \
  }
#define PRINT_INST_NL(I)                                                                                               \
  if (IGC_IS_FLAG_ENABLED(RematLog)) {                                                                                 \
    I->print(OutputLogStream, false);                                                                                  \
    OutputLogStream << "\n";                                                                                           \
  }
#define PRINT_DS(Str, DS)                                                                                              \
  if (IGC_IS_FLAG_ENABLED(RematLog)) {                                                                                 \
    for (auto DS_EL : DS) {                                                                                            \
      PRINT_LOG(Str);                                                                                                  \
      PRINT_INST_NL(DS_EL);                                                                                            \
    }                                                                                                                  \
  }
#else
#define PRINT_LOG(Str)                                                                                                 \
  if (IGC_IS_FLAG_ENABLED(RematLog))                                                                                   \
    llvm::errs() << Str;
#define PRINT_LOG_NL(Str)                                                                                              \
  if (IGC_IS_FLAG_ENABLED(RematLog))                                                                                   \
    llvm::errs() << Str << "\n";
#define PRINT_INST(I)                                                                                                  \
  if (IGC_IS_FLAG_ENABLED(RematLog)) {                                                                                 \
    I->print(llvm::errs(), false);                                                                                     \
  }
#define PRINT_INST_NL(I)                                                                                               \
  if (IGC_IS_FLAG_ENABLED(RematLog)) {                                                                                 \
    I->print(llvm::errs(), false);                                                                                     \
    llvm::errs() << "\n";                                                                                              \
  }
#endif

static bool isSafelyRematerializable(Use &Use) {

  auto LI = llvm::isa<LoadInst>(Use.getUser());
  auto SI = llvm::isa<StoreInst>(Use.getUser());
  auto BI = llvm::isa<BitCastInst>(Use.getUser());
  auto SelI = llvm::isa<SelectInst>(Use.getUser());
  auto BO = llvm::isa<BinaryOperator>(Use.getUser());
  auto CI = IGC_IS_FLAG_ENABLED(RematAddrSpaceCastToUse) ? llvm::isa<AddrSpaceCastInst>(Use.getUser()) : false;
  // TODO: move to whitelist option
  // sometimes it helps to rematerialize arguments for llvm.debug functions in general it's not safe.
  // this is not airtight, use only for testing purposes, if performance gains are significant it should be
  // investigated. visa can exhibit strange behavior sometimes
  auto CLI = IGC_IS_FLAG_ENABLED(RematCallsOperand) ? llvm::isa<CallInst>(Use.getUser()) : false;

  bool Result = LI || SI || BI || CI || CLI || SelI || BO;
  return Result;
}

// A uniform buffer base feeding two or more raw reads, at any offsets, is not
// cloned. ConstantCoalescing (which runs later) matches raw reads by the
// identity of their resource operand, so a cloned base would stop those reads
// being merged into one memory message.
static bool feedsSharedResourceReads(Value *V, WIAnalysis *WI) {

  if (!WI->isUniform(V))
    return false;

  unsigned Reads = 0;

  for (auto *U : V->users()) {
    auto *Read = llvm::dyn_cast<LdRawIntrinsic>(U);

    // Only the resource operand matters. The same value appearing as the offset
    // is an ordinary address computation and is free to be rebuilt.
    if (!Read || Read->getResourceValue() != V)
      continue;

    if (++Reads > 1)
      return true;
  }

  return false;
}

static bool isAddressArithmetic(Instruction *I) {
  // Identity-bearing operations must never be duplicated. A second alloca is a
  // second distinct allocation, and a second freeze may select a different
  // value for the same poison input, so cloning either changes the meaning of
  // the program. Both are UnaryInstructions and would otherwise be accepted by
  // the UnaryInstruction case below.
  if (isa<AllocaInst>(I) || isa<FreezeInst>(I))
    return false;

  bool Result = isa<GetElementPtrInst, InsertElementInst, InsertValueInst, BinaryOperator, AddrSpaceCastInst,
                    SelectInst, CastInst>(I) ||
                (isa<UnaryInstruction>(I) && !isa<LoadInst>(I)) ||
                (IGC_GET_FLAG_VALUE(RematAllowLoads) && isa<LoadInst>(I)) ||
                (IGC_GET_FLAG_VALUE(RematAllowOneUseLoad) && isa<LoadInst>(I) && I->hasOneUse()) ||
                (IGC_GET_FLAG_VALUE(RematAllowExtractElement) && isa<ExtractElementInst>(I));

  return Result;
}

static bool hasKnownPrimitiveSize(Type *Ty) { return Ty->isIntOrIntVectorTy() || Ty->isFPOrFPVectorTy(); }

// A size-expanding unary cast (e.g. i16->i32 zext/sext, i16->float sitofp,
// float->double fpext): cloning keeps the narrow source value live and produces
// the wider value right next to the use.
static bool isWideningCast(Instruction *I) {
  auto *CI = dyn_cast<CastInst>(I);
  if (!CI)
    return false;
  Type *SrcTy = CI->getSrcTy();
  Type *DstTy = CI->getDestTy();
  return hasKnownPrimitiveSize(SrcTy) && hasKnownPrimitiveSize(DstTy) &&
         DstTy->getPrimitiveSizeInBits() > SrcTy->getPrimitiveSizeInBits();
}

// A binary operator with at least one constant operand: cloning only keeps its
// non-constant operand(s) live. If no other chain uses I, cloning it will not increase live-value pressure.
static bool isBinOpWithConstant(Instruction *I) {
  auto *BO = dyn_cast<BinaryOperator>(I);
  return BO && (isa<Constant>(BO->getOperand(0)) || isa<Constant>(BO->getOperand(1)));
}

// Whether V is live at Site, given that the chain's own uses do not count.
// Live-out of Site's block, or used again later in it by something outside
// the chain. A PHI site is charged: its operand is read on the incoming edge,
// which a same-block position does not describe.
static bool isLiveAtRebuildSite(llvm::Value *V, llvm::Instruction *Site,
                                const llvm::SmallPtrSetImpl<Instruction *> &ChainMembers, llvm::Instruction *Root,
                                IGC::DFSet &Out) {
  if (llvm::isa<llvm::PHINode>(Site))
    return false;
  llvm::BasicBlock *BB = Site->getParent();
  auto It = Out.find(BB);
  if (It != Out.end() && It->second.count(V))
    return true;
  for (auto *U : V->users()) {
    auto *UI = llvm::dyn_cast<Instruction>(U);
    if (!UI || UI == Root || ChainMembers.count(UI) || UI->getParent() != BB)
      continue;
    if (Site->comesBefore(UI))
      return true;
  }
  return false;
}

// Collect the inputs that reconstruction would newly keep live. An operand is
// not charged when another consumer keeps it live at every rebuild site (each
// use of the chain's root); a consumer before a rebuild site does not, since
// rebuilding there extends the operand's range. Values that hold no register
// of their own are skipped: constants, SIMD-constant expressions, and storage
// aliases (bitcast / addrspacecast), whose source is charged instead.
static void addReconstructionInputs(llvm::Instruction *Inst, const llvm::SmallPtrSetImpl<Instruction *> &ChainMembers,
                                    llvm::Instruction *Target, IGC::DFSet &Out, CloneAddressArithmetic::RematSet &Set) {
  for (auto &Op : Inst->operands()) {
    llvm::Value *V = Op.get();

    // Constants, basic-block labels and callee names hold no register.
    if (!(llvm::isa<llvm::Instruction>(V) || llvm::isa<llvm::Argument>(V)))
      continue;
    if (llvm::isa<llvm::PHINode>(V))
      continue;

    // The backend folds these into SIMD constants, so they occupy no register
    // and need no reconstruction instructions either.
    if (IGC::isSIMDConstantExpression(V))
      continue;

    // Reconstructed by this chain, so not an input to it.
    auto *OpI = llvm::dyn_cast<Instruction>(V);
    if (OpI && ChainMembers.count(OpI))
      continue;

    // Is anyone outside the chain going to keep this live anyway?
    bool LiveRegardless = false;
    for (auto *U : V->users()) {
      auto *UI = llvm::dyn_cast<Instruction>(U);
      if (!UI) {
        LiveRegardless = true;
        break;
      }
      if (UI == Target || ChainMembers.count(UI))
        continue;
      LiveRegardless = true;
      break;
    }
    // A consumer outside the chain exists; it only spares the charge if it
    // keeps V live at every rebuild site.
    if (LiveRegardless)
      for (auto *Site : Target->users()) {
        auto *SiteI = llvm::dyn_cast<Instruction>(Site);
        if (!SiteI || !isLiveAtRebuildSite(V, SiteI, ChainMembers, Target, Out)) {
          LiveRegardless = false;
          break;
        }
      }
    if (LiveRegardless)
      continue;

    // Peel storage aliases - these share the register of their source.
    llvm::Value *Underlying = V;
    while (llvm::isa<llvm::BitCastInst>(Underlying) || llvm::isa<llvm::AddrSpaceCastInst>(Underlying))
      Underlying = llvm::cast<llvm::Instruction>(Underlying)->getOperand(0);

    if (!(llvm::isa<llvm::Instruction>(Underlying) || llvm::isa<llvm::Argument>(Underlying)))
      continue;

    // An Argument has to be charged like any other input. Being defined at
    // function entry does not make it live throughout - its range ends at its
    // last use, and reconstruction at a later point extends it.
    //
    // RematSet is typed Instruction * but is only read back as Value *.
    Set.insert(static_cast<llvm::Instruction *>(Underlying));
  }
}

bool setCompare(CloneAddressArithmetic::RematSet &A, CloneAddressArithmetic::RematSet &B) {

  if (B.empty() || A.empty())
    return false;
  bool IsSame = true;
  for (auto *Elem : A)
    IsSame &= (bool)B.count(Elem);
  return IsSame && B.size() == A.size();
}

bool isSubset(CloneAddressArithmetic::RematSet &A, CloneAddressArithmetic::RematSet &B) {

  bool IsSame = true;
  for (auto *Elem : A)
    IsSame &= (bool)B.count(Elem);
  // #TODO: process supersets and subsets
  return IsSame;
}

void CloneAddressArithmetic::computeFlow(llvm::Instruction *I) {

  std::queue<llvm::Instruction *> BFSQ;
  BFSQ.push(I);
  unsigned int NumOfUses = Uses[I];

  std::unordered_set<llvm::Instruction *> Explored;

  while (!BFSQ.empty()) {

    llvm::Instruction *CurrI = BFSQ.front();
    BFSQ.pop();
    for (unsigned int i = 0; i < CurrI->getNumOperands(); ++i) {

      Instruction *Op = llvm::dyn_cast<Instruction>(CurrI->getOperand(i));
      if (!Op)
        continue;

      bool NotPHI = !llvm::isa<llvm::PHINode>(Op);
      bool NotConstant = !llvm::isa<llvm::Constant>(Op);
      bool NotUniform = IGC_IS_FLAG_ENABLED(RematRespectUniformity) ? !WI->isUniform(Op) : true;
      bool AddressArithmetic = isAddressArithmetic(Op);
      bool NotExplored = !Explored.count(Op);

      bool Skip = !(NotConstant && NotPHI && AddressArithmetic && NotUniform && NotExplored);
      if (Skip)
        continue;

      FlowMap[Op] = FlowMap[Op] + NumOfUses;
      Explored.insert(Op);
      BFSQ.push(Op);
    }
  }
}

// With OwnedSeeds, an operand with several register operands is only cloned if isOwnedByFlow.
CloneAddressArithmetic::RematChain CloneAddressArithmetic::collectRematChain(llvm::Instruction *I,
                                                                             unsigned int NumOfUsesLimit,
                                                                             const RematSet *OwnedSeeds) {

  RematChain RematVector;
  std::queue<llvm::Instruction *> BFSQ;

  BFSQ.push(I);

  PRINT_LOG("Collect chain for: ");
  PRINT_INST(I);
  PRINT_LOG_NL("");

  bool IsCmp = llvm::isa<CmpInst>(I);
  bool UseOnlyAlwaysProfitable = IsCmp;
  // A constant binop is only profitable if no other seed's chain flows through it.
  auto IsAlwaysProfitableToRemat = [this, I](Instruction *Op) {
    return isWideningCast(Op) || (isBinOpWithConstant(Op) && FlowMap[Op] == Uses[I]);
  };

  llvm::SmallVector<unsigned int, 4> StateVector;
  std::unordered_set<llvm::Instruction *> Explored;

  // we are traversing ssa-chain for address arithmetic
  while (!BFSQ.empty()) {

    llvm::Instruction *CurrI = BFSQ.front();
    BFSQ.pop();

    for (unsigned int i = 0; i < CurrI->getNumOperands(); ++i) {

      Instruction *Op = llvm::dyn_cast<Instruction>(CurrI->getOperand(i));
      if (!Op)
        continue;

      PRINT_LOG("Candidate: [" << FlowMap[Op] << "] ");
      PRINT_INST(Op);

      bool NotPHI = !llvm::isa<llvm::PHINode>(Op);
      bool NotConstant = !llvm::isa<llvm::Constant>(Op);
      bool SameBB = IGC_IS_FLAG_ENABLED(RematSameBBScope) ? Op->getParent() == I->getParent() : true;
      bool NotUniform = IGC_IS_FLAG_ENABLED(RematRespectUniformity) ? !WI->isUniform(Op) : true;
      bool AddressArithmetic = isAddressArithmetic(Op);
      bool NotTooManyUses = FlowMap[Op] <= NumOfUsesLimit;
      bool NotExplored = !Explored.count(Op);
      bool AlwaysProfitable = IsAlwaysProfitableToRemat(Op);
      bool Eligible = SameBB && NotConstant && NotPHI && (NotTooManyUses || AlwaysProfitable) && AddressArithmetic &&
                      NotUniform && NotExplored;
      bool MultipleVariableOps = llvm::count_if(Op->operands(), [](Use &U) { return !isa<Constant>(U.get()); }) > 1;
      bool NotOwned = Eligible && OwnedSeeds && MultipleVariableOps && !isOwnedByFlow(Op, *OwnedSeeds);

      PRINT_LOG("\t\t " << "BB:" << SameBB << "Uses:" << NotTooManyUses << "Ar:" << AddressArithmetic
                        << "Un:" << NotUniform << "Prof:" << AlwaysProfitable << "NotOwn:" << NotOwned);
      bool Skip = !Eligible || NotOwned;
      if (UseOnlyAlwaysProfitable)
        Skip = !(AlwaysProfitable && NotExplored);
      if (Skip) {
        PRINT_LOG_NL("\t\t --> Rejected");
        continue;
      }

      BFSQ.push(Op);
      Explored.insert(Op);
      RematVector.push_back(Op);

      PRINT_LOG_NL("\t\t --> Accepted");
    }
  }

  return RematVector;
}

void CloneAddressArithmetic::addToSystem(RematSet &Set, llvm::Instruction *I) {

  PRINT_LOG_NL("\n");
  PRINT_LOG_NL("Size: " << Vector.size());
  PRINT_LOG("Inst: ");
  PRINT_INST(I);
  PRINT_LOG_NL("");

  for (auto originEl : Set) {
    PRINT_LOG("Set: ");
    PRINT_INST(originEl);
    PRINT_LOG_NL("");
  }

  bool Same = false;
  for (auto &Pair : Vector) {

    auto &ExistingSet = Pair.first;
    auto &ExistingRematVector = Pair.second;

    Same = setCompare(Set, ExistingSet);
    if (Same) {
      PRINT_LOG("found set: ");
      PRINT_INST(I);
      PRINT_LOG_NL("");
      ExistingRematVector.insert(I);
      break;
    }
  }

  if (!Same) {
    llvm::SmallSetVector<llvm::Instruction *, 16> NewSet;
    NewSet.insert(I);
    Vector.push_back(RematPair(Set, NewSet));
  }

  PRINT_LOG_NL("");
}

// Clones I and gives the clone the WIAnalysis dependency of I, if one was computed.
Instruction *CloneAddressArithmetic::cloneWithDependency(Instruction *I) {
  Instruction *Clone = I->clone();
  if (WI->Runner.hasDependency(I))
    WI->incUpdateDepend(Clone, WI->whichDepend(I));
  return Clone;
}

// Order a collected chain so every instruction appears after all of the chain
// members it depends on. Reversing the breadth-first collection is not enough
// for a DAG: a clone could be created before the clone of its operand and end
// up referring to the original computation.
static CloneAddressArithmetic::RematChain orderChainByDependency(const CloneAddressArithmetic::RematChain &Chain) {

  llvm::SmallPtrSet<Instruction *, 16> Members(Chain.begin(), Chain.end());
  llvm::SmallPtrSet<Instruction *, 16> Placed;
  CloneAddressArithmetic::RematChain Ordered;
  Ordered.reserve(Chain.size());

  // Iterative post-order DFS over operand edges restricted to chain members.
  // PHIs are never collected into a chain, so this graph is acyclic.
  for (Instruction *Root : Chain) {
    if (Placed.count(Root))
      continue;

    llvm::SmallVector<std::pair<Instruction *, unsigned int>, 16> Stack;
    Stack.push_back({Root, 0});

    while (!Stack.empty()) {
      Instruction *Curr = Stack.back().first;
      unsigned int OpIdx = Stack.back().second;

      if (Placed.count(Curr)) {
        Stack.pop_back();
        continue;
      }

      if (OpIdx < Curr->getNumOperands()) {
        Stack.back().second = OpIdx + 1;
        auto *Op = llvm::dyn_cast<Instruction>(Curr->getOperand(OpIdx));
        if (Op && Members.count(Op) && !Placed.count(Op))
          Stack.push_back({Op, 0});
        continue;
      }

      Placed.insert(Curr);
      Ordered.push_back(Curr);
      Stack.pop_back();
    }
  }

  return Ordered;
}

void CloneAddressArithmetic::rematWholeChain(llvm::Instruction *I, RematChain &Chain) {

  std::unordered_map<Instruction *, Instruction *> OldToNew;

  // Dependencies before their users - see orderChainByDependency.
  RematChain Ordered = orderChainByDependency(Chain);

  for (auto El : Ordered) {

    auto Clone = cloneWithDependency(El);
    OldToNew[El] = Clone;
    for (unsigned int i = 0; i < Clone->getNumOperands(); ++i) {

      auto OldOp = llvm::dyn_cast<Instruction>(Clone->getOperand(i));

      if (OldToNew.count(OldOp))
        Clone->setOperand(i, OldToNew[OldOp]);
    }

    MDNode *Node = MDNode::get(I->getContext(), MDString::get(I->getContext(), "remat"));
    Clone->setMetadata("remat", Node);
    Clone->setName("remat");
    IGCLLVM::insertBefore(Clone, I);

    // Not registered with the transaction yet: a trial that is measured and
    // rejected erases these clones itself, so only a kept trial's clones are
    // handed to it (see keepTrial in rematerialize).
    RematClones.push_back(Clone);
  }

  for (unsigned int i = 0; i < I->getNumOperands(); ++i) {
    auto OldOp = dyn_cast<Instruction>(I->getOperand(i));
    if (OldToNew.count(OldOp))
      I->setOperand(i, OldToNew[OldOp]);
  }

  OldToNew.clear();
}

bool CloneAddressArithmetic::skipChain(RematChain &Chain, Instruction *Root) {

  // this is a base flow
  // instructions that have equal flow to origin instruction
  // aren't result in copies, they just moved down
  unsigned int RootFlow = Uses[Root];
  unsigned int InstructionToCopy = 0;

  for (auto &El : Chain)
    if (RootFlow != FlowMap[El])
      InstructionToCopy++;

  bool Result = InstructionToCopy >= m_chainLimit;

  PRINT_LOG_NL("RootFlow: " << RootFlow << "  Limit: " << m_chainLimit << "  Steps: " << InstructionToCopy);
  return Result;
}

uint64_t CloneAddressArithmetic::blockWeight(llvm::BasicBlock *BB) {
  // Loop depth is the proxy available here for execution frequency. Cap it so
  // a deeply nested block cannot run away with the accumulators.
  unsigned int Depth = LI ? LI->getLoopDepth(BB) : 0;
  const unsigned int MaxWeightedDepth = 8;
  return uint64_t(1) << std::min(Depth, MaxWeightedDepth);
}

CloneAddressArithmetic::PressureMetrics CloneAddressArithmetic::measureBlock(llvm::BasicBlock *BB) {

  PressureMetrics M;

  InsideBlockPressureMap PressureMap;
  RPE->collectPressureForBB(*BB, PressureMap, SIMD, &WI->Runner);

  const uint64_t Weight = blockWeight(BB);

  for (const auto &Entry : PressureMap) {
    // Skip the sample at an instruction the rewrite left dead; the DCE that
    // follows this pass removes it. Its operands are still counted as live up
    // to that point.
    auto *I = llvm::dyn_cast<llvm::Instruction>(Entry.first);
    if (I && llvm::isInstructionTriviallyDead(I, nullptr))
      continue;

    unsigned int Regs = RPE->bytesToRegisters(static_cast<unsigned int>(Entry.second));

    M.Peak = std::max(M.Peak, Regs);
    M.Area += Regs;
    M.WeightedArea += uint64_t(Regs) * Weight;
    if (Regs > TrialBudget) {
      M.AboveBudget += uint64_t(Regs - TrialBudget);
      M.WeightedAboveBudget += uint64_t(Regs - TrialBudget) * Weight;
    }
  }

  return M;
}

CloneAddressArithmetic::PressureMetrics CloneAddressArithmetic::measureAllBlocks() {
  BlockMetrics.clear();
  for (auto &BB : *Func)
    BlockMetrics[&BB] = measureBlock(&BB);
  return sumBlockMetrics();
}

// Every quantity is a sum over instruction positions except the peak, which is
// a maximum, so the function's figures are recombined from the per-block ones.
CloneAddressArithmetic::PressureMetrics CloneAddressArithmetic::sumBlockMetrics() {
  PressureMetrics M;
  for (const auto &Entry : BlockMetrics) {
    const PressureMetrics &B = Entry.second;
    M.Peak = std::max(M.Peak, B.Peak);
    M.Area += B.Area;
    M.WeightedArea += B.WeightedArea;
    M.AboveBudget += B.AboveBudget;
    M.WeightedAboveBudget += B.WeightedAboveBudget;
  }
  return M;
}

// Removes V from every block's In and Out set.
void CloneAddressArithmetic::forgetLiveness(llvm::Value *V) {
  auto &In = RPE->getInSet();
  auto &Out = RPE->getOutSet();
  for (auto &BB : *Func) {
    auto InIt = In.find(&BB);
    if (InIt != In.end())
      InIt->second.erase(V);
    auto OutIt = Out.find(&BB);
    if (OutIt != Out.end())
      OutIt->second.erase(V);
  }
}

// Recomputes the liveness of V alone and records the blocks whose Out set
// gained or lost it. Liveness is a per-value bit-vector problem, so solving it
// for V on its own reaches the same result a full rerun would for V and leaves
// every other value unchanged. A trial touches only a few values, so this
// avoids rerunning the analysis over the whole function per trial.
void CloneAddressArithmetic::updateLiveness(llvm::Value *V, IGC::BBSet &OutChanged) {
  auto &In = RPE->getInSet();
  auto &Out = RPE->getOutSet();

  IGC::BBSet WasLiveOut;
  for (auto &BB : *Func)
    if (Out[&BB].count(V))
      WasLiveOut.insert(&BB);

  forgetLiveness(V);

  auto *DefInst = llvm::dyn_cast<llvm::Instruction>(V);
  llvm::BasicBlock *DefBB = DefInst ? DefInst->getParent() : nullptr;

  llvm::SmallVector<llvm::BasicBlock *, 16> Worklist;
  auto markLiveIn = [&](llvm::BasicBlock *BB) {
    if (In[BB].insert(V).second)
      Worklist.push_back(BB);
  };
  auto markLiveOut = [&](llvm::BasicBlock *BB) {
    Out[BB].insert(V);
    if (BB != DefBB)
      markLiveIn(BB);
  };

  for (auto *U : V->users()) {
    auto *UserInst = llvm::dyn_cast<llvm::Instruction>(U);
    // Detached by the transaction: dead, and outside every block.
    if (!UserInst || !UserInst->getParent())
      continue;
    if (auto *Phi = llvm::dyn_cast<llvm::PHINode>(UserInst)) {
      for (unsigned int i = 0; i < Phi->getNumIncomingValues(); ++i)
        if (Phi->getIncomingValue(i) == V)
          markLiveOut(Phi->getIncomingBlock(i));
      continue;
    }
    // The analysis ignores these as users; see addNonLocalOperandsToSet.
    if (IGCLLVM::isDebugOrPseudoInst(*UserInst) || UserInst->isLifetimeStartOrEnd())
      continue;
    // An argument has no defining block, so every use of it is non-local.
    if (UserInst->getParent() != DefBB)
      markLiveIn(UserInst->getParent());
  }

  while (!Worklist.empty()) {
    llvm::BasicBlock *BB = Worklist.pop_back_val();
    for (auto *Pred : llvm::predecessors(BB))
      markLiveOut(Pred);
  }

  for (auto &BB : *Func)
    if (Out[&BB].count(V) != WasLiveOut.count(&BB))
      OutChanged.insert(&BB);
}

bool CloneAddressArithmetic::isImprovement(const PressureMetrics &Before, const PressureMetrics &After) {

  // Profitability measurement disabled - see ForceRemat.
  if (ForceRemat)
    return true;

  // Peak pressure must not rise.
  if (After.Peak > Before.Peak)
    return false;

  // Pressure above the budget must not rise anywhere. Only the unweighted form
  // is checked here: the objective below already requires the weighted form to
  // fall, but a rewrite can help a hot block while hurting a cold one.
  if (After.AboveBudget > Before.AboveBudget)
    return false;

  // Weighted pressure above the budget must fall. When it is exactly flat,
  // which is common since it sits in a few positions, keep the rewrite only if
  // it strictly reduces total area without raising weighted area: the clone
  // has paid for itself, and nothing above the budget got worse.
  if (After.WeightedAboveBudget == Before.WeightedAboveBudget)
    return After.Area < Before.Area && After.WeightedArea <= Before.WeightedArea;

  return After.WeightedAboveBudget < Before.WeightedAboveBudget;
}

// Orders uses last-first in layout order. The original stays live until its
// last remaining use, so only a suffix of the uses can shorten its range.
// Blocks are ordered by BlockOrder and instructions within a block by
// comesBefore; users that are not instructions sort last.
static void sortUsesLastFirst(const llvm::DenseMap<const llvm::BasicBlock *, unsigned> &BlockOrder,
                              llvm::SmallVectorImpl<llvm::Use *> &Uses) {

  auto BlockIndex = [&BlockOrder](const llvm::BasicBlock *BB) -> unsigned {
    auto It = BlockOrder.find(BB);
    IGC_ASSERT_MESSAGE(It != BlockOrder.end(), "use in a block not present when rematerialize started");
    return It == BlockOrder.end() ? 0 : It->second;
  };

  // True when A's user comes later in layout order than B's.
  auto Later = [&BlockIndex](llvm::Use *A, llvm::Use *B) {
    auto *IA = llvm::dyn_cast<llvm::Instruction>(A->getUser());
    auto *IB = llvm::dyn_cast<llvm::Instruction>(B->getUser());
    if (!IA || !IB)
      return IA && !IB;
    if (IA == IB)
      return false;
    if (IA->getParent() != IB->getParent())
      return BlockIndex(IA->getParent()) > BlockIndex(IB->getParent());
    return IB->comesBefore(IA);
  };

  std::stable_sort(Uses.begin(), Uses.end(), Later);
}

bool CloneAddressArithmetic::rematerialize(RematSet &ToProcess, unsigned int FlowThreshold, IRTransaction &Tx,
                                           bool OwnedChainsOnly) {

  bool Changed = false;

  // Work from a snapshot. Accepting a rewrite can detach the original and
  // anything that became transitively dead with it, and those can be other
  // entries that are still queued here; they are skipped below.
  llvm::SmallVector<Instruction *, 32> WorkList(ToProcess.begin(), ToProcess.end());
  BlockMetrics.clear();

  // Layout order of the blocks, for sortUsesLastFirst. Rewrites only insert and
  // erase instructions, so it stays valid for the whole call.
  llvm::DenseMap<const llvm::BasicBlock *, unsigned> BlockOrder;
  unsigned NextBlock = 0;
  for (auto &BB : *Func)
    BlockOrder[&BB] = NextBlock++;

  for (auto El : WorkList) {

    // Detached by the transaction as dead after an earlier root (see below).
    if (!El->getParent())
      continue;

    PRINT_LOG("rematerialize: ");
    PRINT_INST_NL(El);

    Value *V = El;
    llvm::SmallVector<llvm::Use *, 8> VectorOfUses;
    // collect all uses of particular addrArith inst
    bool ShouldBeRemated = true;
    for (auto &U : V->uses()) {
      // A use in an instruction the transaction detached as dead is gone.
      auto *UserInst = llvm::dyn_cast<Instruction>(U.getUser());
      if (UserInst && !UserInst->getParent())
        continue;
      ShouldBeRemated &= isSafelyRematerializable(U);
      VectorOfUses.push_back(&U);
    }

    if (!ShouldBeRemated)
      continue;
    PRINT_LOG_NL(" ---> all uses accepted ");

    RematChain Chain = collectRematChain(El, FlowThreshold, OwnedChainsOnly ? &ToProcess : nullptr);
    if (skipChain(Chain, El))
      continue;

    // Each use site is rewritten and judged on its own, last use first, so a
    // use next to the definition cannot cancel the saving of a distant one.
    sortUsesLastFirst(BlockOrder, VectorOfUses);

    // Baseline for the next trial: a kept trial becomes it, a rejected one
    // restores the IR, so each use site is measured once. The first compile
    // measures the stage as a whole instead, in commitIfBudgetReached.
    const bool MeasureEachTrial = !ForceRemat && !m_firstCompile;
    PressureMetrics Current;
    if (MeasureEachTrial)
      Current = BlockMetrics.empty() ? measureAllBlocks() : sumBlockMetrics();

    bool KeptAny = false;

    for (auto Use : VectorOfUses) {

      // take use of addrArith instruction, clone instruction,
      // insert clone right before the use, swap use to clone, remat
      auto User = Use->getUser();
      auto UserInst = llvm::dyn_cast<Instruction>(User);

      // Under a transaction a replaced original stays in place, dead, until the
      // commit, and still uses its operands. Rewriting a use inside dead code
      // shortens nothing.
      if (!UserInst || llvm::isInstructionTriviallyDead(UserInst))
        continue;

      PRINT_LOG("remat: ");
      PRINT_INST(User);
      PRINT_LOG(" --> ");

      // ---- apply speculatively; keep enough state to undo it exactly ----
      RematClones.clear();
      llvm::Value *Original = Use->get();

      auto Clone = cloneWithDependency(El);
      MDNode *Node = MDNode::get(El->getContext(), MDString::get(El->getContext(), "remat"));
      Clone->setMetadata("remat", Node);
      Clone->setName("cloned_" + El->getName());
      IGCLLVM::insertBefore(Clone, UserInst);
      RematClones.push_back(Clone);
      *Use = Clone;

      PRINT_INST_NL(Clone);
      rematWholeChain(Clone, Chain);

      // A kept trial is registered with the caller's transaction, so a stage
      // rollback can undo it. Rejected trials erase their own clones below and
      // never reach the transaction.
      auto keepTrial = [&]() {
        for (auto *C : RematClones)
          Tx.created(C);
        *Use = Original;
        Tx.replaceUse(*Use, Clone);
        RematClones.clear();
        KeptAny = true;
      };

      if (!MeasureEachTrial) {
        keepTrial();
        continue;
      }

      // Update liveness only for the values whose uses changed (the original, the
      // clones' operands, the clones), over their whole live ranges, then
      // re-measure every block whose Out set changed plus the edited blocks.
      llvm::SmallVector<llvm::Value *, 16> Touched;
      llvm::SmallPtrSet<llvm::Value *, 16> Clones(RematClones.begin(), RematClones.end());
      Touched.push_back(El);
      for (auto *C : RematClones)
        for (auto &Op : C->operands())
          if ((llvm::isa<llvm::Instruction>(Op) || llvm::isa<llvm::Argument>(Op)) && !Clones.count(Op) &&
              !llvm::is_contained(Touched, Op.get()))
            Touched.push_back(Op);

      IGC::BBSet ChangedBlocks;
      for (auto *V : Touched)
        updateLiveness(V, ChangedBlocks);
      for (auto *C : RematClones)
        updateLiveness(C, ChangedBlocks);
      ChangedBlocks.insert(UserInst->getParent());
      ChangedBlocks.insert(El->getParent());

      llvm::SmallVector<std::pair<llvm::BasicBlock *, PressureMetrics>, 8> Saved;
      for (auto *BB : ChangedBlocks) {
        Saved.push_back({BB, BlockMetrics[BB]});
        BlockMetrics[BB] = measureBlock(BB);
      }
      PressureMetrics Trial = sumBlockMetrics();

      if (!isImprovement(Current, Trial)) {
        PRINT_LOG_NL("rejected: peak " << Current.Peak << "->" << Trial.Peak << " area " << Current.Area << "->"
                                       << Trial.Area << " wArea " << Current.WeightedArea << "->" << Trial.WeightedArea
                                       << " aboveBudget " << Current.AboveBudget << "->" << Trial.AboveBudget
                                       << " wAboveBudget " << Current.WeightedAboveBudget << "->"
                                       << Trial.WeightedAboveBudget);

        // Restore the use first, so no clone is referenced any more, then drop
        // the clones' own operands before erasing - the chain clones reference
        // each other, so nothing may be erased while still in use.
        *Use = Original;

        // The liveness sets must not keep a pointer to an erased clone, or a
        // later allocation at the same address would inherit its membership.
        for (auto *C : RematClones) {
          forgetLiveness(C);
          forgetUniformity(C);
          C->dropAllReferences();
        }
        for (auto It = RematClones.rbegin(); It != RematClones.rend(); ++It)
          (*It)->eraseFromParent();
        RematClones.clear();

        // The IR is back to what it was, so recomputing the same values restores
        // their liveness exactly, and the saved block figures are valid again.
        IGC::BBSet Restored;
        for (auto *V : Touched)
          updateLiveness(V, Restored);
        for (auto &Entry : Saved)
          BlockMetrics[Entry.first] = Entry.second;
        continue;
      }

      PRINT_LOG_NL("kept: area " << Current.Area << "->" << Trial.Area << " aboveBudget " << Current.AboveBudget << "->"
                                 << Trial.AboveBudget << " wAboveBudget " << Current.WeightedAboveBudget << "->"
                                 << Trial.WeightedAboveBudget);

      Current = Trial;
      keepTrial();
    }

    if (!KeptAny)
      continue;

    Changed = true;

    // Nothing is deleted before the commit, so a stage rollback can restore it;
    // the dead original is handed to the transaction instead.
    Tx.replaced(El);
    if (!MeasureEachTrial)
      continue;

    // The next root is measured against the IR without the dead original and
    // the operands only it kept alive, as if they were deleted. Detaching keeps
    // them restorable; detached roots still queued are skipped above.
    Tx.detachDead();

    // Whole function: detaching can remove instructions from any block, and no
    // liveness set may keep pointing at one. The block figures are rebuilt when
    // the next root is measured.
    RPE->rerunLivenessAnalysis(*Func);
    BlockMetrics.clear();

    PRINT_LOG_NL("");
  }
  return Changed;
}

void CloneAddressArithmetic::estimateProfit(RematSet &ToProcess) {

  const DataLayout &DL = Func->getParent()->getDataLayout();

  PRINT_LOG_NL("FINAL: ");
  PRINT_LOG_NL("SIZE: " << Vector.size());

  auto Comp = [](const RematPair &A, const RematPair &B) { return A.second.size() > B.second.size(); };
  std::stable_sort(Vector.begin(), Vector.end(), Comp);

  for (const auto &el : Vector) {

    auto &OriginSet = el.first;
    auto &ValueSet = el.second;

    unsigned int SetSize = ValueSet.size();
    unsigned int OriginSetSize = OriginSet.size();
    unsigned int OriginRegSize = RPE->bytesToRegisters(RPE->estimateSizeInBytes(OriginSet, *Func, SIMD, &WI->Runner));
    PRINT_DS("Origin node: ", OriginSet);

    unsigned int ValueRegSize = RPE->bytesToRegisters(RPE->estimateSizeInBytes(ValueSet, *Func, SIMD, &WI->Runner));
    for (auto vecEl : ValueSet) {
      unsigned int RegSize = RPE->bytesToRegisters(RPE->computeSizeInBytes(vecEl, SIMD, &WI->Runner, DL));
      PRINT_LOG("uses: " << Uses[vecEl] << " size: " << RegSize);
      PRINT_INST_NL(vecEl);
    }
    PRINT_LOG_NL("ValueSetSize: " << SetSize << " ValueSet Reg_Size: " << ValueRegSize);
    PRINT_LOG_NL("OriginSetSize: " << OriginSetSize << " OriginSet Reg_Size: " << OriginRegSize);

    // if origin values (values that are going to be used to recompute) weigh more
    // than what we're rematting we should not
    // check cloneAddressArithmetic-not-profitable.ll test for reference
    if (ValueRegSize < OriginRegSize) {
      PRINT_LOG_NL("Not profitable");
      for (auto vecEl : ValueSet)
        if (ToProcess.count(vecEl))
          ToProcess.remove(vecEl);
    }
    PRINT_LOG_NL("------");
  }

  return;
}

// Pressure a stage has to stay within to be kept, 0 when no such target applies to the function.
// On XE2 an OpenCL kernel whose SIMD32 pressure is above the GRF budget is dropped to SIMD16 before codegen, so
// rematerialization helps if it brings the pressure back under that budget, or if it lets the SIMD16 kernel fit its
// GRF number (see commitIfBudgetReached). On platforms with VRT a kernel above the largest GRF mode cannot get more
// registers, so it only helps if it brings the pressure under that mode.
unsigned int CloneAddressArithmetic::pressureBudget(Function &F) {
  if (!m_firstCompile)
    return IGC_IS_FLAG_ENABLED(RematRetryRollback) ? retryPressureBudget(F) : 0;
  if (SIMD == numLanes(SIMDMode::SIMD32) && !IGC::hasFixedSIMDSize(CGCtx, &F, FGA)) {
    unsigned int Budget = IGC::getXe2SIMD16DropBudget(CGCtx, &F);
    if (Budget && MaxPressure > Budget)
      return Budget;
  }
  auto VRTTable = CGCtx->platform.getVRTTable(/*SelectableOnly=*/true);
  if (!VRTTable.empty() && (int)MaxPressure > VRTTable.back().first)
    return VRTTable.back().first;
  return 0;
}

// A retry stage must not raise the pressure past the GRF count the kernel gets, or past the end of its current
// VRT thread band, unless the pressure is already beyond it.
unsigned int CloneAddressArithmetic::retryPressureBudget(Function &F) {
  unsigned int GRFBudget = CGCtx->getNumGRFPerThread(true, &F);
  if (CGCtx->isAutoGRFSelectionEnabled(&F) && CGCtx->getNumGRFPerThread(false, &F) == 0) {
    auto Modes = CGCtx->getAutoGRFVRTTable();
    if (!Modes.empty())
      GRFBudget = findVRTBand(Modes, MaxPressure)->first;
  }
  return std::max(MaxPressure, GRFBudget);
}

// True if Op stays dead after its clone, i.e. all users are seeds or carry flow of the stage. Clones of earlier
// chains are outside the flow, as they keep Op live.
bool CloneAddressArithmetic::isOwnedByFlow(Instruction *Op, const RematSet &Seeds) {
  return llvm::all_of(Op->users(), [&](User *U) {
    auto *UI = dyn_cast<Instruction>(U);
    if (!UI || Seeds.count(UI) || isa<DbgInfoIntrinsic>(UI))
      return true;
    auto It = FlowMap.find(UI);
    return It != FlowMap.end() && It->second != 0;
  });
}

// Pressure of the function as it is now.
unsigned int CloneAddressArithmetic::measurePressure(Function &F) {
  RPE->rerunLivenessAnalysis(F);
  return RPE->getMaxRegCountForFunction(F, SIMD, &WI->Runner);
}

// On XE2 a kernel that stays over the SIMD16 drop budget is compiled at SIMD16. Returns the SIMD16 pressure of the
// function as it is now when that applies to a first-compile stage with the given budget, otherwise 0.
unsigned int CloneAddressArithmetic::simd16DropPressure(Function &F, unsigned int Budget) {
  if (!m_firstCompile || !Budget || SIMD != numLanes(SIMDMode::SIMD32) ||
      Budget != IGC::getXe2SIMD16DropBudget(CGCtx, &F))
    return 0;
  return RPE->getMaxRegCountForFunction(F, numLanes(SIMDMode::SIMD16), &WI->Runner);
}

// The XE3 VRT SIMD16 drop picks SIMD16 when SIMD16 pressure is low, even if SIMD32 would fit. A fixed SIMD32 width
// is never dropped. Checked on the current IR, for a stage that estimates pressure at SIMD32.
bool CloneAddressArithmetic::prefersSIMD16OnVRT(Function &F) {
  if (SIMD != numLanes(SIMDMode::SIMD32) || !CGCtx->supportsVRT() || IGC_IS_FLAG_DISABLED(AllowSIMD16DropForXE2Plus) ||
      !CGCtx->isAutoGRFSelectionEnabled(&F) || CGCtx->getNumGRFPerThread(false, &F) != 0 ||
      IGC::hasFixedSIMDSize(CGCtx, &F, FGA))
    return false;
  unsigned int Simd16Pressure = RPE->getMaxRegCountForFunction(F, numLanes(SIMDMode::SIMD16), &WI->Runner);
  unsigned int Simd32Pressure = RPE->getMaxRegCountForFunction(F, SIMD, &WI->Runner);
  PRINT_LOG_NL("SIMD16 pressure: " << Simd16Pressure << " SIMD32 pressure: " << Simd32Pressure);
  return IGC::prefersSIMD16OnXE3VRT(CGCtx, &F, Simd16Pressure, Simd32Pressure);
}

// The static profit estimate assumes every cloned value is live at the pressure peak and is far too optimistic to
// predict whether a budget is reached, so the pressure of the rematerialized function is measured instead.
// Rematerialization that leaves it over the budget is undone: the clones would only add instructions. The exception
// is the XE2 SIMD16 drop: the kernel then compiles at SIMD16, and the clones are kept when they bring SIMD16 pressure
// (SIMD16Pressure, measured before rematerialization) from over the kernel's SIMD16 GRF number to within it, since
// without them the SIMD16 compile would spill. First-compile rematerialization at SIMD32 that lowers the pressure
// enough for the XE3 VRT SIMD16 drop is undone too: the kernel would not keep SIMD32, and the clones would only shrink
// the SIMD16 register allocation. First-compile rematerialization without a budget that does not lower the pressure
// is undone as well. Otherwise the transaction is committed.
void CloneAddressArithmetic::commitIfBudgetReached(Function &F, IRTransaction &Remat, unsigned int Budget,
                                                   unsigned int SIMD16Pressure) {
  const unsigned int Pressure = measurePressure(F);
  PRINT_LOG_NL("Pressure budget: " << Budget << " MaxPressure: " << MaxPressure << " -> " << Pressure);
  bool OverBudget = Budget && Pressure > Budget;
  const unsigned int SIMD16NumGRF = SIMD16Pressure ? IGC::getXe2SIMD16NumGRF(CGCtx, &F) : 0;
  if (OverBudget && SIMD16Pressure > SIMD16NumGRF) {
    const unsigned int NewSIMD16Pressure = simd16DropPressure(F, Budget);
    PRINT_LOG_NL("SIMD16 GRF number: " << SIMD16NumGRF << " SIMD16 pressure: " << SIMD16Pressure << " -> "
                                       << NewSIMD16Pressure);
    OverBudget = NewSIMD16Pressure > SIMD16NumGRF;
  }
  // Without a budget, first-compile clones only pay off by lowering the pressure.
  const bool NoReduction = m_firstCompile && !Budget && Pressure >= MaxPressure;
  if (OverBudget || NoReduction || (m_firstCompile && prefersSIMD16OnVRT(F))) {
    PRINT_LOG_NL((OverBudget    ? "Budget not reached"
                  : NoReduction ? "No pressure reduction"
                                : "SIMD16 drop after rematerialization")
                 << ", rolling back");
    Remat.rollback();
    RPE->rerunLivenessAnalysis(F);
    return;
  }
  Remat.commit();
}

// Keeps the remat only if the measured pressure is within pressureBudget, or the XE2 SIMD16 drop exception of
// commitIfBudgetReached applies; liveness is up to date afterwards.
// The caller must report a change even after a rollback to invalidate WIAnalysis entries of the erased clones.
void CloneAddressArithmetic::rematerializeWithinBudget(Function &F, RematSet &ToProcess, unsigned int FlowThreshold,
                                                       bool OwnedChainsOnly) {
  const unsigned int Budget = pressureBudget(F);
  const unsigned int SIMD16Pressure = simd16DropPressure(F, Budget);
  IRTransaction Remat;
  Remat.OnDelete = [this](Instruction *I) { forgetUniformity(I); };
  rematerialize(ToProcess, FlowThreshold, Remat, OwnedChainsOnly);
  Remat.detachDead();
  commitIfBudgetReached(F, Remat, Budget, SIMD16Pressure);
}

void CloneAddressArithmetic::speculateWholeChain(RematSet &ToProcess, unsigned int UsesLimit, bool OwnedChainsOnly) {

  PRINT_LOG_NL("speculate, FlowThreshold:" << UsesLimit);
  for (auto I : ToProcess) {

    RematChain Chain = collectRematChain(I, UsesLimit, OwnedChainsOnly ? &ToProcess : nullptr);
    RematSet Set;

    // Charge only what reconstruction would newly keep live, stopping at values
    // another consumer holds live anyway - see addReconstructionInputs.
    llvm::SmallPtrSet<Instruction *, 16> ChainMembers(Chain.begin(), Chain.end());
    auto &Out = RPE->getOutSet();

    addReconstructionInputs(I, ChainMembers, I, Out, Set);
    for (auto &el : Chain) {
      Set.remove(el);
      PRINT_LOG("[" << FlowMap[el] << "] ");
      PRINT_INST_NL(el);
      addReconstructionInputs(el, ChainMembers, I, Out, Set);
    }

    for (auto *el : Set) {
      PRINT_LOG("origin: ");
      PRINT_INST(el);
      PRINT_LOG_NL("");
    }

    addToSystem(Set, I);
  }

  estimateProfit(ToProcess);
  PRINT_LOG_NL("end_speculate");
  return;
}

// TargetBudget reports the register count the kernel would have to reach for the
// decision to pay off, so that individual rewrites can be measured against the
// same target the decision was made on.
static bool shouldRematForVRT(llvm::ArrayRef<VRT::ModeEntry> Table, uint32_t MaxPressure, uint32_t ProximityPercent,
                              unsigned int &TargetBudget) {
  if (Table.empty())
    return false;

  if ((int)MaxPressure > Table.back().first) {
    // Over even the most generous allocation, so it spills whatever happens.
    // Getting back inside that allocation is the target.
    TargetBudget = (unsigned int)Table.back().first;
    return true;
  }

  auto Cur = findVRTBand(Table, MaxPressure);

  // Walk down to the nearest band that grants more threads and check whether it
  // is within reach.
  for (auto It = Cur; It != Table.begin();) {
    --It;
    if (It->second == Cur->second)
      continue;
    int Target = It->first;
    uint32_t Threshold = Target + (uint32_t)Target * ProximityPercent / 100;
    TargetBudget = (unsigned int)Target;
    return MaxPressure <= Threshold;
  }

  return false;
}


SIMDMode IGC::widestComputeSIMDSize(const CodeGenContext *CGCtx, const Function *F, GenXFunctionGroupAnalysis *FGA) {
  SIMDMode Guess = IGC::bestGuessSIMDSize(CGCtx, F, FGA);

  return Guess;
}

bool CloneAddressArithmetic::isRegPressureLow(Function &F) {

  RPE = &getAnalysis<IGCLivenessAnalysis>().getLivenessRunner();
  SIMD = numLanes(m_getSIMDSize(CGCtx, &F, FGA));
  // Rematerializing at SIMD32 would only undo the XE3 VRT SIMD16 drop.
  if (prefersSIMD16OnVRT(F))
    SIMD = numLanes(SIMDMode::SIMD16);
  unsigned int GRFSize = CGCtx->getNumGRFPerThread(true, &F);
  unsigned int PressureLimit = 0.01f * (float)m_rpeLimitPercent * (float)GRFSize;
  MaxPressure = RPE->getMaxRegCountForFunction(F, SIMD, &WI->Runner);

  // A rewrite is measured against the target the gate admitted the function
  // on. Off the VRT path that is one register below the gate's limit (the
  // gate admits at MaxPressure >= PressureLimit, and measureBlock charges only
  // pressure above the budget), less RematRPMargin because the IR-level
  // estimate under-counts what the allocator demands. On VRT it is the band's
  // register count, set below, with no margin.
  unsigned int Margin = IGC_GET_FLAG_VALUE(RematRPMargin);
  TrialBudget = PressureLimit > Margin + 1 ? PressureLimit - 1 - Margin : 0;

  // RematRPELimit=0 means run regardless of pressure: skip the per-rewrite
  // measurement. The VRT band gate below still applies.
  ForceRemat = (PressureLimit == 0);

  auto VRTTable = CGCtx->platform.getVRTTable(/*SelectableOnly=*/true);
  if (!VRTTable.empty()) {
    unsigned int Proximity = IGC_GET_FLAG_VALUE(RematVRTProximityPercent);
    unsigned int TargetBudget = GRFSize;
    bool ShouldRemat = shouldRematForVRT(VRTTable, MaxPressure, Proximity, TargetBudget);

    // On VRT the rewrite is trying to drop the kernel into a band that grants
    // more threads, so the band's register count is what it has to get under -
    // not capacity, which is a whole band or more away.
    TrialBudget = TargetBudget;

    PRINT_LOG_NL("VRT remat decision: SIMD: " << SIMD << " MaxPressure: " << MaxPressure
                                              << " ProximityPercent: " << Proximity << " TargetBudget: " << TargetBudget
                                              << " ShouldRemat: " << ShouldRemat);
    writeLog();
    return !ShouldRemat;
  }

  bool Result = MaxPressure < PressureLimit;
  PRINT_LOG_NL("SIMD: " << SIMD << " MaxPressure: " << MaxPressure << " PressureLimit: " << PressureLimit);
  writeLog();
  return Result;
}

void CloneAddressArithmetic::countUses(Function &F) {
  for (BasicBlock &BB : F) {
    for (auto &I : BB) {
      unsigned int NonDebugUses = 0;
      for (auto U : I.users()) {
        if (!llvm::isa<DbgInfoIntrinsic>(U))
          NonDebugUses += 1;
      }
      Uses[&I] = NonDebugUses;
    }
  }
}

bool isRematInstruction(llvm::Value *V) {

  bool IntToPtr = llvm::isa<IntToPtrInst>(V);
  bool AddrSpCast = llvm::isa<AddrSpaceCastInst>(V);
  // use only bitcasts on pointers as a seed instruction
  bool BitCast = llvm::isa<BitCastInst>(V) && V->getType()->isPointerTy();
  bool GEP = llvm::isa<GetElementPtrInst>(V);

  bool Result = IntToPtr || AddrSpCast || BitCast || GEP;
  return Result;
}

void CloneAddressArithmetic::collectInstToProcess(RematSet &ToProcess, Function &F) {
  for (BasicBlock &BB : F) {
    for (auto &I : BB) {

      bool IsLoad = llvm::isa<LoadInst>(I) && m_rematFlags & REMAT_LOADS;
      bool IsStore = llvm::isa<StoreInst>(I) && m_rematFlags & REMAT_STORES;
      bool IsCall = llvm::isa<CallInst>(I) && m_rematFlags & REMAT_ARGS;
      bool IsCmp = llvm::isa<CmpInst>(I) && m_rematFlags & REMAT_COMPARISONS;
      bool AllowDataFlowRematerialization = m_rematFlags & REMAT_DATAFLOW;

      if (!IsLoad && !IsStore && !IsCall && !IsCmp)
        continue;

      if (IsCmp) {
        ToProcess.insert(static_cast<Instruction *>(&I));
        continue;
      }

      if (IsCall) {
        for (auto &Arg : cast<CallInst>(I).args()) {
          if (!isRematInstruction(Arg))
            continue;

          Instruction *ArgInst = cast<Instruction>(&Arg);

          if (feedsSharedResourceReads(ArgInst, WI)) {
            PRINT_LOG("skipped: shared by repeated uniform raw reads: ");
            PRINT_INST_NL(ArgInst);
            continue;
          }

          ToProcess.insert(ArgInst);
        }

        continue;
      }

      llvm::Value *V =
          IsLoad ? static_cast<LoadInst *>(&I)->getPointerOperand() : static_cast<StoreInst *>(&I)->getPointerOperand();

      if (isRematInstruction(V) && !feedsSharedResourceReads(V, WI))
        ToProcess.insert(static_cast<Instruction *>(V));

      if (AllowDataFlowRematerialization && IsStore) {
        llvm::Instruction *Inst = llvm::dyn_cast<llvm::Instruction>(static_cast<StoreInst *>(&I)->getOperand(0));
        if (Inst && isAddressArithmetic(Inst))
          ToProcess.insert(static_cast<Instruction *>(Inst));
      }
    }
  }
}

void CloneAddressArithmetic::computeFlow(RematSet &ToProcess) {

  for (auto el : ToProcess) {
    PRINT_LOG("Start to compute flow: ");
    PRINT_INST_NL(el);
    computeFlow((Instruction *)el);
  }

  if (DEBUG) {
    for (const auto &el : FlowMap) {
      PRINT_LOG("[" << el.second << "] {" << Uses[el.first] << "}\t");
      PRINT_INST_NL(el.first);
    }
  }
}

unsigned int CloneAddressArithmetic::getFlowThreshold(RematSet &ToProcess, Function &F) {

  unsigned int FlowBudget = 0;
  for (auto el : ToProcess)
    FlowBudget += Uses[el];

  PRINT_LOG_NL("FlowBudget: " << FlowBudget);
  float Coefficient = 0.01f * (float)m_flowThresholdPercent;
  unsigned int Result = (unsigned int)((float)FlowBudget * Coefficient);

  return Result;
}

// this brings instructions that are uniquely used
// by rematerialization target closer to the use
// add %3, %2, %1 (this wont be touched it has more than 1 flow -> it's used in more targets that one)
// add %4, %3, %1 (this instruction will be put closer to the store)
// add %5, %3, %2 (this as well)
// ....
// store %4 -> %ptr0
// ....
// store %5 -> %ptr1
//
// AFTER:
// add %3, %2, %1
// .....
// add %remat4, %3, %1
// store %remat4 -> %ptr0
// ....
// add %remat5, %3, %2
// store %remat5 -> %ptr1
bool CloneAddressArithmetic::singleFlowRemat(Function &F) {

  PRINT_LOG_NL("Single Flow Remat");
  if (isRegPressureLow(F))
    return false;

  countUses(F);

  RematSet ToProcess;
  collectInstToProcess(ToProcess, F);

  if (ToProcess.empty())
    return false;

  computeFlow(ToProcess);
  writeLog();

  const bool OwnedChainsOnly = IGC_IS_FLAG_ENABLED(RematSingleFlowOwnedChains);
  speculateWholeChain(ToProcess, 1, OwnedChainsOnly);
  writeLog();

  rematerializeWithinBudget(F, ToProcess, 1, OwnedChainsOnly);
  writeLog();

  FlowMap.clear();
  Vector.clear();
  return true;
}

bool CloneAddressArithmetic::greedyRemat(Function &F) {

  PRINT_LOG_NL("Greedy Remat");
  if (isRegPressureLow(F))
    return false;

  countUses(F);

  RematSet ToProcess;
  collectInstToProcess(ToProcess, F);

  if (ToProcess.empty())
    return false;

  unsigned int FlowThreshold = getFlowThreshold(ToProcess, F);
  computeFlow(ToProcess);
  writeLog();

  if (DEBUG) {
    speculateWholeChain(ToProcess, FlowThreshold, false);
    writeLog();
  }

  rematerializeWithinBudget(F, ToProcess, FlowThreshold, false);
  writeLog();

  FlowMap.clear();
  Vector.clear();
  return true;
}

void CloneAddressArithmetic::writeLog() {

  if (IGC_IS_FLAG_ENABLED(RematLog) && IGC_IS_FLAG_DISABLED(RematLogToErr) && OutputLogFile->is_open())
    *OutputLogFile << OutputLogStream.str();

  if (IGC_IS_FLAG_ENABLED(RematLog) && IGC_IS_FLAG_ENABLED(RematLogToErr))
    llvm::errs() << OutputLogStream.str();

  OutputLogStream.str().clear();
}

void CloneAddressArithmetic::initializeLogFile(Function &F) {

  if (!IGC_IS_FLAG_ENABLED(RematLog))
    return;

  std::stringstream ss;
  ss << F.getName().str() << "_" << "Remat";
  auto Name = Debug::DumpName(IGC::Debug::GetShaderOutputName())
                  .Hash(CGCtx->hash)
                  .Type(CGCtx->type)
                  .Retry(CGCtx->m_retryManager->GetRetryId())
                  .Pass(ss.str().c_str())
                  .Extension("ll");

  OutputLogFile = std::make_unique<std::ofstream>(Name.str());
}

bool CloneAddressArithmetic::runOnFunction(Function &F) {
  if (skipFunction(F))
    return false;

  if (m_rematFlags == REMAT_NONE)
    return false;

  Func = &F;
  CGCtx = getAnalysis<CodeGenContextWrapper>().getCodeGenContext();
  WI = &getAnalysis<WIAnalysis>();
  FGA = getAnalysisIfAvailable<GenXFunctionGroupAnalysis>();
  LI = &getAnalysis<llvm::LoopInfoWrapperPass>().getLoopInfo();

  // All of this is per-function scratch state that lives on the pass object, so
  // anything left behind leaks one function's decisions into the next.
  Uses.clear();
  FlowMap.clear();
  Vector.clear();
  RematClones.clear();

  initializeLogFile(F);

  const auto OriginalRematFlags = m_rematFlags;
  bool Modified = false;

  // The single flow stage only runs on retry.
  m_rematFlags = static_cast<IGC::REMAT_OPTIONS>(m_rematFlags & ~REMAT_COMPARISONS);
  Modified |= !m_firstCompile && IGC_IS_FLAG_ENABLED(RematSingleFlowRematEnabled) && singleFlowRemat(F);

  // we only enable DATA_FLOW for first stage and we allow CMP remat back if it was enabled
  m_rematFlags = OriginalRematFlags;
  m_rematFlags = static_cast<IGC::REMAT_OPTIONS>(m_rematFlags & ~REMAT_DATAFLOW);

  Modified |= greedyRemat(F);

  // The staged masking above is scratch for this function only. Without this
  // the next function would start its first stage with REMAT_DATAFLOW already
  // stripped.
  m_rematFlags = OriginalRematFlags;
  return Modified;
}

FunctionPass *IGC::createRematAddressArithmeticPass() { return new RematAddressArithmetic(); }

char RematAddressArithmetic::ID = 0;

#define PASS_FLAG "igc-remat-address-arithmetic"
#define PASS_DESC "Remat Address Arithmetic"
#define PASS_CFG_ONLY false
#define PASS_ANALYSIS false
namespace IGC {
IGC_INITIALIZE_PASS_BEGIN(RematAddressArithmetic, PASS_FLAG, PASS_DESC, PASS_CFG_ONLY, PASS_ANALYSIS)
IGC_INITIALIZE_PASS_DEPENDENCY(PostDominatorTreeWrapperPass)
IGC_INITIALIZE_PASS_END(RematAddressArithmetic, PASS_FLAG, PASS_DESC, PASS_CFG_ONLY, PASS_ANALYSIS)
} // namespace IGC

bool RematAddressArithmetic::runOnFunction(Function &F) {
  if (skipFunction(F))
    return false;

  bool modified = false;
  modified |= rematerializePhiMemoryAddressCalculation(F);
  modified |= rematerializePrivateMemoryAddressCalculation(F);
  return modified;
}

// Compares if two instructions are of the same kind, have the same return
// type and the same types of operands.
template <typename InstT> static inline bool CompareInst(Value *a, Value *b) {
  if (a == nullptr || b == nullptr || a->getType() != b->getType() || !isa<InstT>(a) || !isa<InstT>(b)) {
    return false;
  }
  if (isa<Instruction>(a)) {
    // For instructions also check opcode and operand types
    InstT *instA = cast<InstT>(a);
    InstT *instB = cast<InstT>(b);
    if (instA->getOpcode() != instB->getOpcode()) {
      return false;
    }
    for (uint i = 0; i < instA->getNumOperands(); ++i) {
      if (instA->getOperand(i)->getType() != instB->getOperand(i)->getType()) {
        return false;
      }
    }
  }
  return true;
}

// Rematerialize address calculations if address is a Phi instruction and all
// incoming values are results of identical address calculations, e.g.:
//
// true-bb:
//   %addrTrue = add i64 %base, 4
//   %ptrTrue  = inttoptr i64 %addrTrue to i64 addrspace(2)*
//   br label %merge-bb
//
// false-bb:
//   %addrFalse = add i64 %base, 4
//   %ptrFalse  = inttoptr i64 %addrFalse to i64 addrspace(2)*
//   br label %merge-bb
//
// merge-bb:
//   %addr = phi i64 addrspace(2)* [ %ptrTrue, %true-bb ], [ %ptrFalse, %false-bb ]
//   %result = load i64, i64 addrspace(2)* %addr, align 4
//
// Such "diamond-like" pattern can be created by GVN.
//
// The goal of the optimization is to potentially make the final memory
// operation uniform. Note that it many cases it would also be possible
// to hoist address calculations to the dominator basic block instead
// of rematerialization but hoisting could increase register pressure.
bool RematAddressArithmetic::rematerializePhiMemoryAddressCalculation(Function &F) {
  bool modified = false;
  auto PDT = &getAnalysis<PostDominatorTreeWrapperPass>().getPostDomTree();
  // Process all basic blocks in postdominator tree breadth first traversal.
  for (auto domIter = bf_begin(PDT->getRootNode()), domEnd = bf_end(PDT->getRootNode()); domIter != domEnd; ++domIter) {
    BasicBlock *BB = domIter->getBlock();
    if (BB == nullptr) {
      continue;
    }
    for (auto II = BB->begin(), IE = BB->end(); II != IE; ++II) {
      PHINode *phi = dyn_cast<PHINode>(&*II);
      if (!phi) {
        // No more Phi nodes in this BB, go to the next BB
        break;
      }
      if (!phi->getType()->isPointerTy() || phi->hasNUses(0)) {
        // Not an address, go to the next Phi
        continue;
      }
      bool doRemat = true;
      // For all incoming values compare the address calculations in
      // predecessors.
      for (uint i = 0; i < phi->getNumIncomingValues(); ++i) {
        // Current implementation only detects the inttoptr + add
        // pattern, e.g.:
        //   %offset = add i64 %2, 168
        //   %ptr = inttoptr i64 %offset to i64 addrspace(2)*
        Value *first = phi->getIncomingValue(0);
        Value *other = phi->getIncomingValue(i);
        if (!CompareInst<IntToPtrInst>(first, other)) {
          doRemat = false;
          break;
        }
        first = cast<IntToPtrInst>(first)->getOperand(0);
        other = cast<IntToPtrInst>(other)->getOperand(0);
        if (!CompareInst<BinaryOperator>(first, other)) {
          doRemat = false;
          break;
        }
        BinaryOperator *firstBinOp = cast<BinaryOperator>(first);
        BinaryOperator *otherBinOp = cast<BinaryOperator>(other);
        if (firstBinOp->getOpcode() != Instruction::Add || firstBinOp->getOperand(0) != otherBinOp->getOperand(0) ||
            firstBinOp->getOperand(1) != otherBinOp->getOperand(1)) {
          doRemat = false;
          break;
        }
      }
      if (doRemat) {
        IntToPtrInst *intToPtr = cast<IntToPtrInst>(phi->getIncomingValue(0));
        BinaryOperator *add = cast<BinaryOperator>(intToPtr->getOperand(0));
        // Clone address computations
        Instruction *newAdd = add->clone();
        Instruction *newIntToPtr = intToPtr->clone();
        newIntToPtr->setOperand(0, newAdd);
        // and insert in after the phi
        Instruction *insertPoint = IGCLLVM::getFirstNonPHIOrDbgOrLifetime(BB);
        IGCLLVM::insertBefore(newAdd, insertPoint);
        IGCLLVM::insertBefore(newIntToPtr, insertPoint);
        phi->replaceAllUsesWith(newIntToPtr);
        modified = true;
      }
    }
  }
  return modified;
}

bool RematAddressArithmetic::rematerializePrivateMemoryAddressCalculation(Function &F) {
  bool changed = false;
  Value *PrivateBase = getPrivateMemoryValue(F);
  if (PrivateBase == nullptr)
    return false;

  DenseMap<Value *, SmallVector<Instruction *, 4>> BaseMap;
  SmallVector<std::pair<Instruction *, IntToPtrInst *>, 32> PointerList;

  SmallVector<std::pair<Value *, Value *>, 16> WorkList;
  WorkList.push_back(std::make_pair(PrivateBase, nullptr));
  while (!WorkList.empty()) {
    auto [V, U] = WorkList.back();
    WorkList.pop_back();

    if (auto Ptr = dyn_cast<IntToPtrInst>(V)) {
      BaseMap[U].push_back(Ptr);
      continue;
    }

    for (User *US : V->users()) {
      // Don't add to chain of uses if it is PHINode
      if (isa<PHINode>(US))
        continue;
      WorkList.push_back(std::make_pair(US, V));
    }
  }

  DenseMap<Value *, SmallVector<Value *, 16>> CommonBaseMap;
  DenseMap<Value *, SmallVector<Value *, 4>> UseChain;
  for (auto &BM : BaseMap) {
    Value *Base = BM.first;
    auto &BaseUsers = BM.second;

    auto BO = dyn_cast<BinaryOperator>(Base);
    if (BO == nullptr)
      continue;

    if (isa<ConstantInt>(BO->getOperand(1))) {
      for (auto U : BaseUsers) {
        if (BO->getParent() != U->getParent()) {
          CommonBaseMap[BO->getOperand(0)].push_back(U);
          UseChain[U].push_back(BO);
        }
      }
    }
  }

  for (auto &CB : CommonBaseMap) {
    if (CB.second.size() < 2)
      continue;

    changed = true;
    for (auto V : CB.second) {
      auto I = dyn_cast<Instruction>(V);
      IGC_ASSERT(I != nullptr);
      rematerialize(I, UseChain[I]);
    }
  }
  return changed;
}

bool RematAddressArithmetic::rematerialize(Instruction *I, SmallVectorImpl<Value *> &Chain) {
  Value *CurV = I;
  for (auto *V : Chain) {
    Instruction *Clone = dyn_cast<Instruction>(V)->clone();
    IGCLLVM::insertBefore(Clone, dyn_cast<Instruction>(CurV));
    for (auto &U : V->uses()) {
      if (CurV == U.getUser())
        U.set(Clone);
    }
    CurV = V;
  }
  return true;
}

static Value *getPrivateMemoryValue(Function &F) {
  Value *PrivateBase = nullptr;
  for (auto AI = F.arg_begin(), AE = F.arg_end(); AI != AE; ++AI) {
    if (!AI->hasName())
      continue;
    auto Name = AI->getName().str();
    if (Name == "privateBase" && !AI->use_empty())
      PrivateBase = &*AI;
  }
  return PrivateBase;
}
