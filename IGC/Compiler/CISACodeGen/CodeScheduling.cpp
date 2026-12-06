/*========================== begin_copyright_notice ============================

Copyright (C) 2025 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#include <fstream>

#include "CISACodeGen/IGCLivenessAnalysis.h"
#include "common/debug/Debug.hpp"
#include "common/debug/Dump.hpp"
// #include "common/Stats.hpp"
#include "common/LLVMUtils.h"
#include "common/LLVMWarningsPush.hpp"
#include "llvm/ADT/BitVector.h"
#include "llvm/Analysis/LoopInfo.h"
#include "llvm/IR/CFG.h"
#include "llvm/IR/Dominators.h"
#include "llvm/IR/IntrinsicInst.h"
#include "llvm/IR/Verifier.h"
#include "common/LLVMWarningsPop.hpp"

// #include "llvm/ADT/PostOrderIterator.h"
#include "Compiler/CISACodeGen/CodeScheduling.hpp"
#include "Compiler/CISACodeGen/ShaderCodeGen.hpp"
#include "Compiler/CISACodeGen/helper.h"
#include "Compiler/CodeGenPublic.h"
#include "Compiler/IGCPassSupport.h"
#include "Probe/Assertion.h"

#include "llvmWrapper/IR/BasicBlock.h"
#include "llvmWrapper/IR/DerivedTypes.h"
#include "llvmWrapper/ADT/ScopeExit.h"
#include "llvmWrapper/IR/Value.h"
#include <llvmWrapper/Analysis/TargetLibraryInfo.h>
#include "llvmWrapper/IR/Instructions.h"

using namespace llvm;
using namespace IGC::Debug;

namespace IGC {

typedef enum VerbosityLevel { None = 0, Low, Medium, High } VerbosityLevel;

// Static functions

static bool is2dBlockRead(Instruction *I) {
  if (GenIntrinsicInst *Intr = dyn_cast<GenIntrinsicInst>(I)) {
    switch (Intr->getIntrinsicID()) {
    case GenISAIntrinsic::GenISA_LSC2DBlockRead:
    case GenISAIntrinsic::GenISA_LSC2DBlockReadAddrPayload:
      return true;
    default:
      break;
    }
  }
  return false;
}

static bool is2dBlockPrefetch(Instruction *I) {
  if (GenIntrinsicInst *Intr = dyn_cast<GenIntrinsicInst>(I)) {
    switch (Intr->getIntrinsicID()) {
    case GenISAIntrinsic::GenISA_LSC2DBlockPrefetch:
    case GenISAIntrinsic::GenISA_LSC2DBlockPrefetchAddrPayload:
      return true;
    default:
      break;
    }
  }
  return false;
}

// CodeGenPatternMatch::MatchBoolOp emits the first compare operand of an and/or
// of i1 inside that instruction when the other operand has one use. Such a use
// reads no flag register of the compare.
static bool isFoldedCompareUse(const Instruction *Cmp, const User *U) {
  auto *BO = dyn_cast<BinaryOperator>(U);
  if (!isa<CmpInst>(Cmp) || !BO || !BO->getType()->isIntegerTy(1) ||
      (BO->getOpcode() != Instruction::And && BO->getOpcode() != Instruction::Or))
    return false;
  for (unsigned i = 0; i < 2; i++)
    if (isa<CmpInst>(BO->getOperand(i)) && BO->getOperand(1 - i)->hasOneUse())
      return BO->getOperand(i) == Cmp;
  return false;
}

// EmitPass emits an i1 value at its own position, and the value holds a flag
// register until its last use that does not fold it. A compare that every user
// folds holds none.
static bool holdsFlagRegister(const Instruction *I) {
  return llvm::any_of(I->users(), [&](const User *U) { return !isFoldedCompareUse(I, U); });
}

// Every DPAS intrinsic that isDPAS accepts takes the accumulator as operand 0.
static constexpr unsigned DPASAccumulatorOperand = 0;

// vISA forwards the result of a dpas.8x8 ({Fwd}) to the next DPAS when that
// DPAS accumulates onto it with the same precisions and the accumulator is
// 32-bit. This checks the part of the rule that the IR decides.
static bool canForwardDPASResult(const Instruction *Def, const Instruction *User) {
  // Operands 3 to 7 of GenISA_sub_group_dpas: src1 precision, src2 precision,
  // systolic depth, repeat count, isDpasw.
  constexpr unsigned FirstControlOperand = 3;
  constexpr unsigned SystolicDepthOperand = 5;
  constexpr unsigned RepeatCountOperand = 6;
  constexpr uint64_t ForwardableSystolicDepth = 8;
  constexpr uint64_t ForwardableRepeatCount = 8;

  auto *DefDPAS = dyn_cast<GenIntrinsicInst>(Def);
  auto *UserDPAS = dyn_cast<GenIntrinsicInst>(User);
  if (!DefDPAS || !UserDPAS || DefDPAS->getIntrinsicID() != GenISAIntrinsic::GenISA_sub_group_dpas ||
      UserDPAS->getIntrinsicID() != GenISAIntrinsic::GenISA_sub_group_dpas || Def->getType() != User->getType())
    return false;
  Type *AccumulatorTy = Def->getType()->getScalarType();
  if (!AccumulatorTy->isFloatTy() && !AccumulatorTy->isIntegerTy(32))
    return false;
  for (unsigned Operand = FirstControlOperand; Operand < DefDPAS->arg_size(); ++Operand)
    if (DefDPAS->getArgOperand(Operand) != UserDPAS->getArgOperand(Operand))
      return false;
  auto *SystolicDepth = dyn_cast<ConstantInt>(DefDPAS->getArgOperand(SystolicDepthOperand));
  auto *RepeatCount = dyn_cast<ConstantInt>(DefDPAS->getArgOperand(RepeatCountOperand));
  return SystolicDepth && RepeatCount && SystolicDepth->getZExtValue() == ForwardableSystolicDepth &&
         RepeatCount->getZExtValue() == ForwardableRepeatCount;
}

struct SchedulingGRFTarget {
  unsigned NumGRF = 0;
  unsigned ThreadsPerEU = 0;
};

static llvm::SmallVector<SchedulingGRFTarget, 4> buildAutoGRFTargets(const CodeGenContext &Ctx) {
  // Static-sharing platforms have two automatic GRF modes and no VRT table.
  if (Ctx.platform.getVRTTable().empty())
    return {{128, 8}, {256, 4}};

  llvm::SmallVector<SchedulingGRFTarget, 4> GRFTargets;
  for (const auto &[NumGRF, ThreadsPerEU] : Ctx.getAutoGRFVRTTable())
    GRFTargets.push_back({static_cast<unsigned>(NumGRF), static_cast<unsigned>(ThreadsPerEU)});
  return GRFTargets;
}

struct RegkeyState {
  const char *Name;
  uint64_t Value;
  bool IsSet;
};

static std::vector<RegkeyState> getSchedulingRegkeyStates() {
#define SCHEDULING_REGKEY_STATE(Name)                                                                                  \
  RegkeyState { #Name, static_cast<uint64_t>(IGC_GET_FLAG_VALUE(Name)), IGC_IS_FLAG_SET(Name) }
  return {SCHEDULING_REGKEY_STATE(DisableCodeScheduling),
          SCHEDULING_REGKEY_STATE(CodeSchedulingOnlyRecompilation),
          SCHEDULING_REGKEY_STATE(EnableCodeSchedulingIfNoSpills),
          SCHEDULING_REGKEY_STATE(CodeSchedulingAutoGRFEager),
          SCHEDULING_REGKEY_STATE(CodeSchedulingForceMWOnly),
          SCHEDULING_REGKEY_STATE(CodeSchedulingForceRPOnly),
          SCHEDULING_REGKEY_STATE(CodeSchedulingAttemptsLimit),
          SCHEDULING_REGKEY_STATE(CodeSchedulingRPMargin),
          SCHEDULING_REGKEY_STATE(CodeSchedulingRPThreshold),
          SCHEDULING_REGKEY_STATE(CodeSchedulingCommitGreedyRP),
          SCHEDULING_REGKEY_STATE(CodeSchedulingGreedyRPHigherRPCommit),
          SCHEDULING_REGKEY_STATE(CodeSchedulingMWOptimizedHigherRPCommit),
          SCHEDULING_REGKEY_STATE(CodeSchedulingAutoVRTAdmissionPercent),
          SCHEDULING_REGKEY_STATE(CodeSchedulingAutoVRTAcceptableRPDecisionPercent),
          SCHEDULING_REGKEY_STATE(CodeSchedulingAutoVRTPromotionRPImprovementPercent),
          SCHEDULING_REGKEY_STATE(CodeSchedulingAutoVRTPromotionMinTargetUtilizationPercent),
          SCHEDULING_REGKEY_STATE(CodeSchedulingDumpLevel),
          SCHEDULING_REGKEY_STATE(CodeSchedulingRenameAll),
          SCHEDULING_REGKEY_STATE(Decompose2DBlockFuncsMode),
          SCHEDULING_REGKEY_STATE(TotalGRFNum)};
#undef SCHEDULING_REGKEY_STATE
}

// Single-quoted YAML scalars need only embedded quotes doubled.
static std::string quoteYAMLString(llvm::StringRef Value) {
  std::string Result = "'";
  for (char C : Value) {
    Result += C;
    if (C == '\'')
      Result += '\'';
  }
  return Result + "'";
}

static void appendYAMLLine(std::string &Out, unsigned Indent, llvm::StringRef Text) {
  Out.append(Indent, ' ');
  Out.append(Text.data(), Text.size());
  Out.push_back('\n');
}

static std::string blockName(const BasicBlock *BB) { return BB->hasName() ? BB->getName().str() : "Unnamed"; }

// Get Value name as string for debug purposes
// Can have side effect of assigning a name to the value if it has no name
// Under a debug flag CodeSchedulingRenameAll
static std::string getName(Value *V) {
  if (!V)
    return "<null>";
  if (V->hasName())
    return "%" + V->getName().str();

  if (V->getType()->isVoidTy()) {
    return "<void>";
  }
  if (IGC_IS_FLAG_ENABLED(CodeSchedulingRenameAll)) {
    // If the value has no name, we can assign a name to it
    // to make debugging easier.
    std::string Name = "x" + std::to_string(V->getValueID());
    V->setName(Name);
    return "%" + Name;
  }
  return "%" + std::to_string(V->getValueID());
}

// Helper functions for debug dumps
#define PrintDumpLevel(Level, Contents)                                                                                \
  if (IGC_IS_FLAG_ENABLED(DumpCodeScheduling) && (Level <= IGC_GET_FLAG_VALUE(CodeSchedulingDumpLevel))) {             \
    *LogStream << Contents;                                                                                            \
  }
#define PrintInstructionDumpLevel(Level, Inst)                                                                         \
  if (IGC_IS_FLAG_ENABLED(DumpCodeScheduling) && (Level <= IGC_GET_FLAG_VALUE(CodeSchedulingDumpLevel))) {             \
    (Inst)->print(*LogStream, false);                                                                                  \
    *LogStream << "\n";                                                                                                \
  }
// default level is low
#define PrintDump(Contents) PrintDumpLevel(VerbosityLevel::Low, Contents)
#define PrintInstructionDump(Inst) PrintInstructionDumpLevel(VerbosityLevel::Low, Inst)

// Register pass to igc-opt
#define PASS_FLAG "igc-code-scheduling"
#define PASS_DESCRIPTION "Code Scheduling"
#define PASS_CFG_ONLY false
#define PASS_ANALYSIS false
IGC_INITIALIZE_PASS_BEGIN(CodeScheduling, PASS_FLAG, PASS_DESCRIPTION, PASS_CFG_ONLY, PASS_ANALYSIS)
IGC_INITIALIZE_PASS_DEPENDENCY(CodeGenContextWrapper)
IGC_INITIALIZE_PASS_DEPENDENCY(VectorShuffleAnalysis)
IGC_INITIALIZE_PASS_DEPENDENCY(RematChainsAnalysis)
IGC_INITIALIZE_PASS_DEPENDENCY(IGCLivenessAnalysis)
IGC_INITIALIZE_PASS_DEPENDENCY(IGCFunctionExternalRegPressureAnalysis)
IGC_INITIALIZE_PASS_END(CodeScheduling, PASS_FLAG, PASS_DESCRIPTION, PASS_CFG_ONLY, PASS_ANALYSIS)

char CodeScheduling::ID = 0;
CodeScheduling::CodeScheduling() : FunctionPass(ID), LogStringStream(Log) {
  if (IGC_IS_FLAG_ENABLED(PrintToConsole)) {
    LogStream = &llvm::outs();
  } else {
    LogStream = &LogStringStream;
  }
  initializeCodeSchedulingPass(*PassRegistry::getPassRegistry());
}

// Helper class to hold configuration options for code scheduling
class SchedulingConfig {
private:
  std::vector<int> OptionValues;
  std::vector<std::string> OptionNames;

public:
#define DECLARE_SCHEDULING_OPTION(option, defaultValue, description) option,

  enum Option {
#include "CodeSchedulingOptionsDef.h"
  };

#undef DECLARE_SCHEDULING_OPTION
#define DECLARE_SCHEDULING_OPTION(option, defaultValue, description)                                                   \
  OptionValues.push_back(defaultValue);                                                                                \
  OptionNames.push_back(#option);

  SchedulingConfig() {
#include "CodeSchedulingOptionsDef.h"

    if (IGC_IS_FLAG_SET(CodeSchedulingConfig)) {
      std::string ConfigString = IGC_GET_REGKEYSTRING(CodeSchedulingConfig);
      updateFromString(ConfigString);
    }
  }

#undef DECLARE_SCHEDULING_OPTION

  int operator[](Option key) { return OptionValues[key]; }

  int get(Option key) { return OptionValues[key]; }

  void set(Option key, int value) { OptionValues[key] = value; }

  std::string toString() {
    std::string Str;
    for (const auto &Option : OptionValues) {
      Str += std::to_string(Option) + ";";
    }
    // return Str without the last ;
    return Str.substr(0, Str.size() - 1);
  }

  // Update the configuration from a string in the format "1;2;3;4",
  // where each number corresponds to the value of an option in the order defined in CodeSchedulingOptionsDef.h.
  // Used with the CodeSchedulingConfig debug IGC flag
  void updateFromString(std::string ConfigString) {
    // ConfigString contains only values
    std::vector<int> Values;
    size_t Pos = 0;
    std::string Token;
    while ((Pos = ConfigString.find(";")) != std::string::npos) {
      Token = ConfigString.substr(0, Pos);
      Values.push_back(std::stoi(Token));
      ConfigString.erase(0, Pos + 1);
    }
    if (!ConfigString.empty()) {
      Values.push_back(std::stoi(ConfigString));
    }
    IGC_ASSERT(Values.size() == OptionValues.size());
    OptionValues = std::move(Values);
  }

  void printOptions(llvm::raw_ostream *LogStream) {
    PrintDump("IGC_CodeSchedulingConfig=\"" << toString() << "\"\n");
    for (size_t i = 0; i < OptionValues.size(); i++) {
      PrintDump("  " << OptionNames[i] << ": " << OptionValues[i] << "\n");
    }
  }
};

// Class to track register pressure within a basic block
// It is stateful, tracking the register pressure as instructions are added using 'update' method
// Object of this class are copyable so the current state can be saved, but they don't have the whole information about
// the order of the instructions added, only the estimated regpressure. Preserving the order of instructions would be a
// responsibility of the user class

class RegisterPressureTracker {
public:
  RegisterPressureTracker(BasicBlock *BB, IGCLivenessAnalysisRunner *RPE, IGCFunctionExternalRegPressureAnalysis *FRPE,
                          VectorShuffleAnalysis *VSA, RematChainsAnalysis *RCA, WIAnalysisRunner *WI,
                          CodeGenContext *CTX, SchedulingConfig *Config, llvm::raw_ostream *LogStream,
                          GenXFunctionGroupAnalysis *FGA)
      : BB(BB), RPE(RPE), FRPE(FRPE), VSA(VSA), RCA(RCA), WI(WI), CTX(CTX), C(Config), LogStream(LogStream), FGA(FGA) {
    F = BB->getParent();
    SIMD = C->get(SchedulingConfig::Option::ForceSIMDSize) > 0 ? C->get(SchedulingConfig::Option::ForceSIMDSize)
                                                               : numLanes(IGC::bestGuessSIMDSize(CTX, F, FGA));
    PrintDump("SIMD: " << SIMD << "\n");
    DL = &(F->getParent()->getDataLayout());

    reset();
  }

  RegisterPressureTracker(const RegisterPressureTracker &RPT) {
    BB = RPT.BB;
    RPE = RPT.RPE;
    FRPE = RPT.FRPE;
    VSA = RPT.VSA;
    RCA = RPT.RCA;
    WI = RPT.WI;
    CTX = RPT.CTX;
    C = RPT.C;
    LogStream = RPT.LogStream;
    FGA = RPT.FGA;

    F = BB->getParent();
    SIMD = RPT.SIMD;
    DL = &(F->getParent()->getDataLayout());

    // copy the state
    BBIn = RPT.BBIn;
    LiveInCasts = RPT.LiveInCasts;
    BBOut = RPT.BBOut;
    LiveOutSources = RPT.LiveOutSources;
    CopyPropagatedVectors = RPT.CopyPropagatedVectors;
    BBCurrent = RPT.BBCurrent;
    CurrentPressure = RPT.CurrentPressure;
    EstimationCache = RPT.EstimationCache;
    RealUsesCache = RPT.RealUsesCache;
    ValueSizeCache = RPT.ValueSizeCache;

    CurrentNumOf2dLoads = RPT.CurrentNumOf2dLoads;
    TotalNumOf2dLoads = RPT.TotalNumOf2dLoads;
    InitialPressureInRegisters = RPT.InitialPressureInRegisters;
    LargeLoadDensityMargin = RPT.LargeLoadDensityMargin;
    ChainStartDPAS = RPT.ChainStartDPAS;
    OpenDPASChains = RPT.OpenDPASChains;

    // deepcopy HangingLiveVarsVec and HangingLiveVars. HangingLiveVars also
    // keeps the values that already died: their entries find the HLV of a
    // vector for the other vectors with the same owner and for the later
    // instructions of the same pattern.
    HangingLiveVarsVec.clear();
    HangingLiveVarsVec.reserve(RPT.HangingLiveVarsVec.size());
    DenseMap<const HangingLiveVarsInfo *, HangingLiveVarsInfo *> CopyOf;
    for (const auto &HangingLiveVar : RPT.HangingLiveVarsVec) {
      HangingLiveVarsVec.push_back(std::make_unique<HangingLiveVarsInfo>(*HangingLiveVar));
      CopyOf[HangingLiveVar.get()] = HangingLiveVarsVec.back().get();
    }
    for (const auto &[V, HangingLiveVar] : RPT.HangingLiveVars) {
      IGC_ASSERT(CopyOf.count(HangingLiveVar));
      HangingLiveVars[V] = CopyOf.lookup(HangingLiveVar);
    }
  }

  RegisterPressureTracker &operator=(const RegisterPressureTracker &) = delete;
  RegisterPressureTracker() = delete;
  ~RegisterPressureTracker() = default;

  int getNumGRF() {
    int NGRF = static_cast<int>(CTX->getNumGRFPerThread(false, F));
    if (NGRF == 0) { // GRF info is not set, using the default value
      if (CTX->isAutoGRFSelectionEnabled(F)) {
        NGRF = C->get(SchedulingConfig::Option::DefaultNumGRFAuto);
      } else {
        NGRF = C->get(SchedulingConfig::Option::DefaultNumGRF);
      }
    }
    return NGRF;
  }

  int32_t getInitialPressureInRegisters() const { return InitialPressureInRegisters; }

  unsigned int computeSizeInBytes(Value *V, unsigned int SIMD, WIAnalysisRunner *WI, const DataLayout &DL) {
    if (CopyPropagatedVectors.contains(V))
      return 0;
    auto It = ValueSizeCache.find({V, SIMD});
    if (It != ValueSizeCache.end()) {
      return It->second;
    }
    unsigned int Size = computeSizeInBytesImpl(V, SIMD, WI, DL);
    ValueSizeCache[{V, SIMD}] = Size;
    return Size;
  }

  unsigned int computeSizeInBytesImpl(Value *V, unsigned int SIMD, WIAnalysisRunner *WI, const DataLayout &DL) {
    auto Type = V->getType();

    bool NoRetVal = Type->isVoidTy();
    if (NoRetVal)
      return 0;

    auto TypeSizeInBits = static_cast<int>(DL.getTypeSizeInBits(Type));
    // EmitVISA gives a pointer its register size, which can be smaller than
    // its DataLayout size, for example 32 bits for local memory.
    if (Type->isPtrOrPtrVectorTy()) {
      TypeSizeInBits = static_cast<int>(CShader::GetScalarTypeSizeInRegisterInBits(Type, *CTX));
      if (auto *VecTy = dyn_cast<IGCLLVM::FixedVectorType>(Type))
        TypeSizeInBits *= static_cast<int>(VecTy->getNumElements());
    }

    bool IsUniform = WI && WI->isUniform(V);
    int Multiplier = IsUniform ? 1 : static_cast<int>(SIMD);
    int SizeInBytes = TypeSizeInBits * Multiplier / 8;

    if (auto *Intr = dyn_cast<GenIntrinsicInst>(V)) {
      switch (Intr->getIntrinsicID()) {
      case GenISAIntrinsic::GenISA_ftobf:
        // EmitVISA aligns every non-uniform variable to a GRF
        // (CShader::GetNewVector), so any value smaller than a GRF takes a
        // whole one. The estimate rounds only this result. Rounding every
        // sub-GRF value would change the estimate of every kernel that has
        // one, so it needs its own performance data.
        if (!IsUniform)
          return static_cast<unsigned int>(alignTo(SizeInBytes, RPE->registerSizeInBytes()));
        break;
      case GenISAIntrinsic::GenISA_LSC2DBlockCreateAddrPayload:
      case GenISAIntrinsic::GenISA_LSC2DBlockCopyAddrPayload:
        // EmitVISA declares an address payload as 8 dwords aligned to a GRF.
        return RPE->registerSizeInBytes();
      default:
        break;
      }
    }
    return SizeInBytes;
  }

  // Set the initial state using RPE and FRPE
  void reset() {
    BBIn = RPE->getInSet()[BB];
    BBOut = RPE->getOutSet()[BB];

    // A live-out no-op value uses the registers of its source, so the source
    // stays live to the end of the block.
    LiveOutSources.clear();
    for (auto *V : BBOut)
      for (Value *X = getNoOpSource(V); X; X = getNoOpSource(X))
        LiveOutSources.insert(X);

    // Before the first getRealUses, which looks through these values.
    CopyPropagatedVectors.clear();
    if (C->get(SchedulingConfig::Option::EstimateCopyPropagatedVectors))
      findCopyPropagatedVectors();

    BBCurrent.clear();
    HangingLiveVars.clear();
    HangingLiveVarsVec.clear();

    // The PHIs are placed first, and getRealOp stops at their incoming values.
    // Both are set before the live-in HLVs, so a value used only by a PHI is no
    // longer live, and reset() finds the same owners as the instructions of BB.
    ValueSet LiveIn = BBIn;
    for (auto &Phi : BB->phis()) {
      BBCurrent.insert(&Phi);
      for (auto &Op : Phi.operands())
        BBIn.insert(Op.get());
    }

    // A no-op cast from another block shares the registers of its source. If
    // the source is counted, the cast and the values of BBIn between them go to
    // LiveInCasts: they are not counted, and getRealOp looks through them, so
    // the uses of the cast release the source, which would never be released
    // otherwise. A PHI incoming cast is in BBIn but not live-in; without the
    // entry, a live-in extract of it would make it a second owner of the
    // registers of its source.
    auto addLiveInCast = [&](Value *V, function_ref<bool(Value *)> IsSource) {
      SmallVector<Value *, 4> Between;
      for (Value *X = getNoOpSource(V); X; X = getNoOpSource(X)) {
        if (IsSource(X)) {
          LiveInCasts.insert(V);
          LiveInCasts.insert(Between.begin(), Between.end());
          return true;
        }
        if (BBIn.count(X))
          Between.push_back(X);
      }
      return false;
    };

    SmallVector<Value *, 32> FromOtherBlocks;
    for (auto *V : BBIn) {
      auto *I = dyn_cast<Instruction>(V);
      if (I && I->getParent() != BB)
        FromOtherBlocks.push_back(V);
    }

    LiveInCasts.clear();
    for (auto *V : FromOtherBlocks)
      addLiveInCast(V, [&](Value *X) { return LiveIn.count(X); });

    // Returns the owner of the vector registers that V uses, or nullptr, and the
    // kind of its HLV in Type. V uses them if V, or the end of its no-op chain,
    // is a no-op subvector, an extract of a shuffled vector or an extract of a
    // vector split into scalars. That member need not be live-in: a live-out
    // no-op value of it keeps the registers live (LiveOutSources). An
    // insertelement of a copy or of a vector of scalars fills registers of its
    // own.
    //
    // getRegisterOwner can return a value of BBIn, an inner owner, because
    // getRealOp stops at it. If the inner owner is such a member too, the
    // registers belong to its own owner, so the search goes on outward, and the
    // inner owners go to InnerOwners. Without this, a live-in subvector of a
    // live-in cast of a subvector would make the cast a second owner.
    auto getVectorOwnerOf = [&](Value *V, HangingLiveVarsType *Type = nullptr,
                                SmallVectorImpl<Value *> *InnerOwners = nullptr) -> Value * {
      Value *Owner = nullptr;
      for (Value *X = V; X;) {
        Value *Member = X;
        while (Value *Source = getNoOpSource(Member))
          Member = Source;
        auto *I = dyn_cast<Instruction>(Member);
        Value *SourceVec = nullptr;
        HangingLiveVarsType MemberType = HANGING_VECTORS;
        if (auto *DV = I ? VSA->getDestVector(I) : nullptr) {
          if (DV->isVectorShuffle() && (DV->isNoOp() || isa<ExtractElementInst>(I))) {
            SourceVec = DV->getSourceVec();
            MemberType = DV->isNoOp() ? HANGING_NOOP_VECTORS : HANGING_VECTORS;
          }
        } else if (auto *V2SP = I ? VSA->getVectorToScalarsPattern(I) : nullptr) {
          SourceVec = V2SP->getSourceVec();
          MemberType = HANGING_VECTOR_TO_SCALARS;
        }
        Value *VecOwner = SourceVec ? getRegisterOwner(SourceVec) : nullptr;
        if (!VecOwner || isa<Constant>(VecOwner))
          break;
        if (Owner && InnerOwners)
          InnerOwners->push_back(Owner);
        Owner = VecOwner;
        if (Type)
          *Type = MemberType;
        X = BBIn.count(Owner) ? Owner : nullptr;
      }
      return Owner;
    };

    // The owners are found after the first pass, because getRealOp looks
    // through LiveInCasts. An owner is counted even if it is not live-in, so a
    // second pass adds its casts from other blocks to LiveInCasts. The end of
    // an owner's no-op chain is an owner too: without it, two casts of one
    // vector would both be owners and count the vector twice.
    ValueSet Owners;
    for (auto *V : LiveIn) {
      if (Value *Owner = getVectorOwnerOf(V)) {
        Owners.insert(Owner);
        while (Value *Source = getNoOpSource(Owner))
          Owner = Source;
        Owners.insert(Owner);
      }
    }
    for (auto *V : FromOtherBlocks) {
      if (!LiveInCasts.count(V))
        addLiveInCast(V, [&](Value *X) { return Owners.count(X); });
    }

    for (auto *V : LiveIn) {
      if (isa<Argument>(V)) {
        BBCurrent.insert(V);
        continue;
      }
      if (LiveInCasts.count(V))
        continue;

      auto *I = dyn_cast<Instruction>(V);
      if (!I)
        continue;

      IGC_ASSERT(!IGCLLVM::isDebugOrPseudoInst(*I));

      // A value that uses vector registers is counted at their owner and hangs
      // in the HLV of the owner, which releases them when its last value dies,
      // even if no instruction of their pattern is in the block.
      //
      // A pattern of the block finds the HLV through an inner owner, which
      // needs no use in BB: getRegisterOwner walks from a live-in no-op
      // subvector to its source vector. A live-in inner owner that is still live
      // joins the HLV in its own iteration. Any other one, a PHI incoming value
      // or a live-in value that is no longer live (used only by a dead no-op
      // cast, for example), gets only the map entry; without it, the pattern
      // would create a second HLV.
      HangingLiveVarsType Type = HANGING_VECTORS;
      SmallVector<Value *, 2> InnerOwners;
      if (Value *Owner = getVectorOwnerOf(I, &Type, &InnerOwners)) {
        BBCurrent.insert(Owner);
        HangingLiveVarsInfo *HLV = getOwnerHLV(Owner, Type);
        addToVectorHLV(HLV, I);
        for (Value *Inner : InnerOwners) {
          if (!LiveIn.count(Inner) || !isStillLive(Inner))
            HangingLiveVars.try_emplace(Inner, HLV);
        }
      } else {
        BBCurrent.insert(I);
      }
    }

    PrintDumpLevel(VerbosityLevel::Medium, "Initial BBIn: " << BBIn.size() << "\n");
    for (auto *V : BBIn) {
      PrintInstructionDumpLevel(VerbosityLevel::Medium, V);
    }

    PrintDumpLevel(VerbosityLevel::Medium, "Initial BBCurrent: " << BBCurrent.size() << "\n");
    for (auto *V : BBCurrent) {
      PrintInstructionDumpLevel(VerbosityLevel::Medium, V);
    }
    for (const auto &HLV : HangingLiveVarsVec) {
      PrintDumpLevel(VerbosityLevel::Medium,
                     "Initial HLV: " << HLV->LiveVars.size() << " live values, vector size " << HLV->Size << "\n");
    }

    PrintDump("\n\n");
    const int ReservedRegisters = C->get(SchedulingConfig::Option::ReservedRegisters);
    const int RegisterSize = static_cast<int>(RPE->registerSizeInBytes());
    // Count the initial values with computeSizeInBytes, the size the block
    // releases them at. IGCLivenessAnalysis sizes some values differently,
    // for example a 2D block payload in SIMD32.
    CurrentPressure = ReservedRegisters * RegisterSize;
    for (Value *V : BBCurrent)
      CurrentPressure += static_cast<int32_t>(computeSizeInBytes(V, SIMD, WI, *DL));
    PrintDump("Initial CurrentPressure: " << CurrentPressure << "\n");
    InitialPressureInRegisters = static_cast<int32_t>(RPE->bytesToRegisters(CurrentPressure));
    PrintDump("Initial CurrentPressure in registers: " << InitialPressureInRegisters << "\n\n");

    CurrentNumOf2dLoads = 0;
    TotalNumOf2dLoads = std::count_if(BB->begin(), BB->end(), [](Instruction &I) { return is2dBlockRead(&I); });

    // Compute load-density-based RA fragmentation margin
    int OverheadPerLoad = C->get(SchedulingConfig::Option::LargeLoadFragOverheadPerLoad);
    int FragDivisor = C->get(SchedulingConfig::Option::LargeLoadFragDivisor);
    LargeLoadDensityMargin =
        (OverheadPerLoad > 0 && FragDivisor > 0) ? (TotalNumOf2dLoads * OverheadPerLoad / FragDivisor) : 0;

    ChainStartDPAS.clear();
    for (auto &I : *BB) {
      if (isDPAS(&I) && isa<Constant>(I.getOperand(DPASAccumulatorOperand)))
        ChainStartDPAS.push_back(&I);
    }
    OpenDPASChains = 0;
  }

  // Returns the static fragmentation adjustment for a large 2D block read,
  // or 0 if the instruction does not qualify.
  int getStaticFragAdjustment(Instruction *I) {
    if (!I || !is2dBlockRead(I) || (getNumGRF() < C->get(SchedulingConfig::Option::FragmentationAdjustmentsMinGRF)))
      return 0;
    if (C->get(SchedulingConfig::Option::IgnoreFragmentationForLastLoad) &&
        (CurrentNumOf2dLoads >= (TotalNumOf2dLoads - 1)))
      return 0;
    auto *VectorType = dyn_cast<IGCLLVM::FixedVectorType>(I->getType());
    if (!VectorType)
      return 0;
    if (static_cast<int>(VectorType->getNumElements()) <
        adjustElementsFromSIMDSize(C->get(SchedulingConfig::Option::LargeLoadSizeForFragmentationAdjustment)))
      return 0;
    return C->get(SchedulingConfig::Option::RPMarginIncreaseForFragmentationAdjustment);
  }

  // Returns the threshold of the initial BB pressure that is the given delta
  // below the number of GRFs. The deltas are tuned for 256 GRF, and the same
  // number of free GRFs means the same with 512 GRF. Fewer than 256 GRF keep
  // the threshold of 256 GRF, so the adjustments do not start to apply to the
  // blocks they never applied to.
  int getInitialPressureThreshold(SchedulingConfig::Option Delta) {
    constexpr int MinNumGRF = 256;
    return std::max(getNumGRF(), MinNumGRF) - C->get(Delta);
  }

  // Returns additional RP margin when initial BB pressure is high,
  // compensating for cross-BB live-range overhead (e.g. in loop bodies).
  int getHighInitialPressureMargin() {
    int Margin = C->get(SchedulingConfig::Option::HighInitialPressureRPMargin);
    if (Margin <= 0)
      return 0;
    int Threshold = getInitialPressureThreshold(SchedulingConfig::Option::HighInitialPressureThresholdDelta);
    if (InitialPressureInRegisters > Threshold)
      return Margin;
    return 0;
  }

  // Returns RA fragmentation margin based on the number of 2D block reads
  // in the BB. Each block read needs contiguous register allocation which
  // causes fragmentation waste invisible to the IR-level RP estimator.
  int getLargeLoadDensityMargin() { return LargeLoadDensityMargin; }

  // Returns the bytes that a 2D block read reserves for the result of the
  // first DPAS while no DPAS chain of the block is open. The first DPAS has a
  // constant accumulator, so it increases the register pressure by its result
  // size (see ChainStartDPAS). Without the reservation, MaxWeight issues reads
  // up to the threshold, and the first DPAS goes over it. Any unplaced DPAS
  // with a constant accumulator can come first, so the smallest result is
  // reserved.
  int32_t getFirstDPASResultReservation(Instruction *I) {
    if (!C->get(SchedulingConfig::Option::ReserveFirstDPASResultForLoads) || OpenDPASChains > 0 || !is2dBlockRead(I) ||
        BBCurrent.contains(I))
      return 0;
    int32_t Reservation = 0;
    for (auto *DPAS : ChainStartDPAS) {
      if (BBCurrent.contains(DPAS))
        continue;
      auto Size = static_cast<int32_t>(computeSizeInBytes(DPAS, SIMD, WI, *DL));
      Reservation = Reservation == 0 ? Size : std::min(Reservation, Size);
    }
    return Reservation;
  }

  bool isRegpressureLow(Instruction *I = nullptr) {
    return compareRPWithThreshold<false>(C->get(SchedulingConfig::Option::LowRPThresholdDelta), I);
  }

  // RP decision scheme (both return: currentPressure > numGRF - adjustment):
  //
  //   isRegpressureHigh (MW -> RP transition):
  //     adjustment = GreedyRPThresholdDelta + CodeSchedulingRPMargin
  //                + highInitialPressureMargin
  //                + [if initialRP >= max(numGRF, 256) - minInitialRPDelta]:
  //                    staticFragAdj + densityMargin
  //
  //   isRegpressureCritical (per-load decisions in RP mode):
  //     adjustment = CodeSchedulingRPMargin + staticFragAdj
  //                + highInitialPressureMargin
  //                + [if applyDensityToCritical OR
  //                      initialRP < max(numGRF, 256) - maxInitialRPDelta]:
  //                    densityMargin
  //
  // The IR-level RP estimate underestimates actual VISA/RA demand because
  // 2D block reads produce large vectors whose shuffle intermediates and
  // contiguous-allocation fragmentation are invisible at IR level
  // The adjustments compensate for this:
  //  - staticFragAdj:    per-load overhead for alignment gaps
  //  - densityMargin:    scales with block-read count (cumulative fragmentation)
  //  - initialPressureM: cross-BB live-range overhead in loop bodies
  //
  // High uses a larger base (GreedyRPThresholdDelta ~20 GRF), but it
  // gates large-load adjustments on initial pressure because on
  // low-initial-RP BBs these margins are too aggressive and cause false MW
  // rejections. Critical uses a tight base (~5 GRF) and always applies
  // staticFragAdj to prevent late-schedule spill overshoots once already in
  // RP mode.
  //
  // For a 2D block read, currentPressure also includes the reservation for the
  // first DPAS result while no DPAS chain is open
  // (getFirstDPASResultReservation).
  bool isRegpressureHigh(Instruction *I = nullptr) {
    int HighRPAdjustment = C->get(SchedulingConfig::Option::GreedyRPThresholdDelta) +
                           static_cast<int>(IGC_GET_FLAG_VALUE(CodeSchedulingRPMargin));

    // Gate large-load adjustments (density margin + static frag) on initial BB pressure
    bool ApplyLargeLoadAdj =
        InitialPressureInRegisters >=
        getInitialPressureThreshold(SchedulingConfig::Option::LargeLoadHighRPAdjustmentsMinInitialRPDelta);

    if (ApplyLargeLoadAdj && C->get(SchedulingConfig::Option::ApplyStaticFragAdjustmentToHighRP)) {
      HighRPAdjustment += getStaticFragAdjustment(I);
    }

    HighRPAdjustment += getHighInitialPressureMargin();
    if (ApplyLargeLoadAdj)
      HighRPAdjustment += getLargeLoadDensityMargin();
    return compareRPWithThreshold<true>(HighRPAdjustment, I);
  }

  bool isRegpressureCritical(Instruction *I = nullptr) {
    int TotalAdjustment = static_cast<int>(IGC_GET_FLAG_VALUE(CodeSchedulingRPMargin)) + getStaticFragAdjustment(I) +
                          getHighInitialPressureMargin();
    bool ApplyDensityToCritical =
        C->get(SchedulingConfig::Option::LargeLoadDensityMarginApplyToCritical) ||
        InitialPressureInRegisters <
            getInitialPressureThreshold(SchedulingConfig::Option::LargeLoadDensityMarginCriticalMaxInitialRPDelta);
    if (ApplyDensityToCritical)
      TotalAdjustment += getLargeLoadDensityMargin();
    return compareRPWithThreshold<true>(TotalAdjustment, I);
  }

  template <bool checkIfHigher> bool compareRPWithThreshold(int Threshold, Instruction *I = nullptr) {
    if constexpr (checkIfHigher) {
      return getCurrentPressure(I) > getNumGRF() - Threshold;
    } else {
      return getCurrentPressure(I) <= getNumGRF() - Threshold;
    }
  }

  int32_t getCurrentPressure(Instruction *I = nullptr) {
    auto CurrentPressureAdjusted = CurrentPressure;
    if (I != nullptr)
      CurrentPressureAdjusted += estimate(I) + getFirstDPASResultReservation(I);
    auto ExternalPressure = static_cast<int32_t>(FRPE->getExternalPressureForFunction(F));
    auto CurrentPressureInRegisters =
        static_cast<int32_t>(RPE->bytesToRegisters(CurrentPressureAdjusted)) + ExternalPressure;
    return CurrentPressureInRegisters;
  }

  int32_t estimate(Instruction *I) { return estimateOrUpdate(I, false); }

  int32_t update(Instruction *I) { return estimateOrUpdate(I, true); }

  llvm::DenseSet<Value *> getRealUses(Value *I) {
    auto It = RealUsesCache.find(I);
    if (It != RealUsesCache.end()) {
      return It->second;
    }

    llvm::DenseSet<Value *> &Uses = RealUsesCache.try_emplace(I).first->second;

    std::function<void(Value *)> collectRealUses = [&](Value *V) {
      for (auto *U : V->users()) {
        if (Instruction *UI = dyn_cast<Instruction>(U)) {
          if (isDbgIntrinsic(UI))
            continue;

          // The users of a no-op value or a copy-propagated vector read its operands.
          if (isNoOpForPressure(UI) || CopyPropagatedVectors.contains(UI)) {
            collectRealUses(UI);
          } else {
            Uses.insert(UI);
          }
        }
      }
    };

    collectRealUses(I);

    return Uses;
  }

  bool inBBCurrent(Value *V) { return BBCurrent.count(V); }

  // An instruction whose result uses the registers of its operand 0: it adds no
  // pressure, never enters BBCurrent, and its uses are uses of the operand.
  // Codegen reads the halves of ptr.to.pair from the pointer, and DeSSA places a
  // SubgroupBitcastShuffle in the registers of an operand of the same dependency
  // (NoopAliasMap). An addrspacecast is not one, because it moves the pointer to
  // new registers, and neither is a ptr.to.pair of a constant, which has no
  // registers (as in isNoOpInst), nor another shuffle, which EmitVISA copies.
  bool isNoOpForPressure(Instruction *I) {
    if (isNoOpInst(I, CTX))
      return true;
    auto *Intr = dyn_cast<GenIntrinsicInst>(I);
    if (!Intr)
      return false;
    Value *Op = Intr->getOperand(0);
    switch (Intr->getIntrinsicID()) {
    case GenISAIntrinsic::GenISA_ptr_to_pair:
      return !isa<Constant>(Op);
    case GenISAIntrinsic::GenISA_SubgroupBitcastShuffle:
      return WI && WI->hasDependency(Intr) && WI->hasDependency(Op) && WI->whichDepend(Intr) == WI->whichDepend(Op);
    default:
      return false;
    }
  }

  Value *getNoOpSource(Value *V) {
    auto *I = dyn_cast<Instruction>(V);
    return I && isNoOpForPressure(I) ? I->getOperand(0) : nullptr;
  }

  // The value whose registers V uses: V itself, or the end of its no-op chain.
  // The walk stops at a value of BBIn, a live-in value that reset() counts or a
  // PHI incoming value, unless the value is in LiveInCasts: those share the
  // registers of a value that reset() counts.
  Value *getRealOp(Value *V) {
    if (BBIn.count(V) && !LiveInCasts.count(V))
      return V;

    Value *Source = getNoOpSource(V);
    return Source ? getRealOp(Source) : V;
  }

  // True if I is the last use of a value of an HLV. The HLV is freed only when
  // its last value dies, so until then estimate(I) counts no release.
  bool releasesHangingValue(Instruction *I) {
    for (Value *V : getReadValues(I)) {
      if (!isa<Instruction>(V) && !isa<Argument>(V))
        continue;
      Value *RealOp = getRealOp(V);
      if (HangingLiveVars.count(RealOp) && operandDies(RealOp, I))
        return true;
    }
    return false;
  }

  // The value whose registers Vec uses, through no-op casts and no-op subvectors.
  Value *getRegisterOwner(Value *Vec, SmallVectorImpl<Instruction *> *Subvectors = nullptr) {
    Value *Owner = getRealOp(Vec);
    while (auto *DT = VSA->getDestVector(Owner)) {
      if (!DT->isNoOp() || DT->getLastIE() != Owner)
        break;
      if (Subvectors)
        Subvectors->push_back(DT->getLastIE());
      Owner = getRealOp(DT->getSourceVec());
    }
    return Owner;
  }

  DenseSet<Instruction *> getHangingS2VInstructions() {
    // return all the vectors that are created of scalars, but not fully populated yet
    DenseSet<Instruction *> HangingInstructions;
    for (const auto &HangingLiveVar : HangingLiveVarsVec) {
      if (HangingLiveVar->Type == HangingLiveVarsType::HANGING_SCALARS_TO_VECTOR) {
        for (auto *V : HangingLiveVar->LiveVars) {
          if (Instruction *I = dyn_cast<Instruction>(V)) {
            HangingInstructions.insert(I);
          }
        }
      }
    }
    return HangingInstructions;
  }

  // Element number heuristics are defined for SIMD16
  // Adjust the value for SIMD32
  int adjustElementsFromSIMDSize(int Value) {
    if (Value == 0)
      return 0;
    if (SIMD == 32)
      return (Value) / 2;
    return Value;
  }

  int32_t getSIMD() const { return SIMD; }
  int32_t bytesToRegisters(int32_t Bytes) const { return static_cast<int32_t>(RPE->bytesToRegisters(Bytes)); }

private:
  // Collects the insertelements of the vectors whose copies vISA copy propagation
  // removes: they count 0 bytes, and their users read the scalars instead
  // (getRealUses, getReadValues).
  void findCopyPropagatedVectors() {
    // CodeScheduling may place an instruction that stops the propagation between
    // the copies and the readers.
    if (llvm::any_of(*BB, [&](Instruction &I) { return stopsCopyPropagation(&I); }))
      return;
    bool ScalarsMayAlias = IGCLLVM::sizeWithoutDebug(BB) <= IGC_GET_FLAG_VALUE(ScalarAliasBBSizeThreshold);
    for (auto &I : *BB) {
      auto *DV = VSA->getDestVector(&I);
      if (DV && !DV->isVectorShuffle() && DV->getFirstIE() == &I && canPropagateAllCopies(DV) &&
          !(ScalarsMayAlias && mayAliasScalarsToVector(DV))) {
        for (auto *IE : DV->getIEs())
          CopyPropagatedVectors.insert(IE);
      }
    }
    PrintDumpLevel(VerbosityLevel::Medium, "Copy-propagated insertelements: " << CopyPropagatedVectors.size() << "\n");
  }

  // True if vISA copy propagation cannot cross I. A call ends the vISA basic
  // block; a rounding mode change (cr0), an IEEE divide or square root (madm
  // macros) and a sub-group barrier (fence_sw) are vISA optimization barriers.
  // Rarer barriers, such as sr0 and tm0 reads, are not modeled.
  bool stopsCopyPropagation(Instruction *I) {
    if (auto *GII = dyn_cast<GenIntrinsicInst>(I)) {
      auto ID = GII->getIntrinsicID();
      if (ID == GenISAIntrinsic::GenISA_IEEE_Divide || ID == GenISAIntrinsic::GenISA_IEEE_Sqrt ||
          ID == GenISAIntrinsic::GenISA_wavebarrier)
        return true;
    } else if (isa<CallInst>(I) && !isa<IntrinsicInst>(I)) {
      return true;
    }
    // Both getters return the default or ROUND_TO_ANY for an instruction without its own rounding mode.
    auto *MMD = CTX->getModuleMetaData();
    auto ChangesRM = [](ERoundingMode RM, unsigned Default) {
      return RM != ERoundingMode::ROUND_TO_ANY && RM != static_cast<ERoundingMode>(Default);
    };
    return ChangesRM(GetRoundingMode_FP(MMD, I), MMD->compOpt.FloatRoundingMode) ||
           ChangesRM(GetRoundingMode_FPCvtInt(MMD, I), MMD->compOpt.FloatCvtIntRoundingMode);
  }

  // S, then the source of each no-op value down to the first value that is not
  // one: the values that share the registers of S.
  SmallVector<Value *, 4> getNoOpChain(Value *S) {
    SmallVector<Value *, 4> Chain{S};
    while (Value *Source = getNoOpSource(Chain.back()))
      Chain.push_back(Source);
    return Chain;
  }

  // True if vISA copy propagation, not def hoisting, takes the copy of scalar S:
  // def hoisting runs first and takes a copy that is the only reader of S. A
  // binary operator, select or no-op reader may reuse the register of S
  // (CShader::GetSymbolFromSource) and change S before the vector is read.
  //
  //   (a) copy_propagated: true                 (b) single_reader: false
  //   %c0 = fadd %x0, 1                         %c0 = fadd %x0, 1
  //    |--> %max01 = maxnum %c0, %c1  reader     `--> %v0 = insertelement %c0  copy
  //    `--> %v0 = insertelement %c0   copy      NumReaders = 1: def hoisting writes
  //   NumReaders = 2                            the fadd into v0 directly
  //
  //   (c) binary_reader, select_reader: false   (d) reader_through_cast: true
  //   %c0 --> maxnum, %v0, fadd %c0, ...        %i0 = fptosi %x0              <- Chain.back()
  //   EmitVISA may compute the fadd into         |--> %c0 = bitcast %i0       Link, not a reader
  //   the register of %c0                        |     `--> %v0 = insertelement %c0  copy
  //                                              `--> %j01 = smax %i0, %i1    reader
  //                                             NumReaders = 2
  bool canPropagateCopy(Value *S) {
    unsigned NumReaders = 0;
    Value *Link = nullptr;
    for (Value *V : getNoOpChain(S)) {
      // users() lists a user once per use, as vISA counts reads.
      for (User *U : V->users()) {
        if (U == Link)
          continue;
        if (isa<BinaryOperator>(U) || isa<SelectInst>(U) || isNoOpForPressure(cast<Instruction>(U)))
          return false;
        ++NumReaders;
      }
      Link = V;
    }
    // One of the readers is the copy.
    return NumReaders > 1;
  }

  // True if vISA copy propagation removes every copy into DV: only element-wise
  // instructions of BB read DV, and canPropagateCopy accepts each scalar. The
  // caller rejects a block where an instruction stops the propagation.
  bool canPropagateAllCopies(DestVector *DV) {
    // A non-uniform 32-bit element fills whole GRFs; narrower ones share GRFs.
    constexpr unsigned WholeGRFElementBits = 32;
    auto *Last = DV->getLastIE();
    auto *VecTy = cast<IGCLLVM::FixedVectorType>(Last->getType());
    if (VecTy->getScalarSizeInBits() != WholeGRFElementBits)
      return false;
    // EmitVISA copies a constant base into the vector, and those copies remain.
    if (!isa<UndefValue>(DV->getFirstIE()->getOperand(0)))
      return false;
    for (Value *S : DV->getSourceScalars()) {
      auto *SI = dyn_cast<Instruction>(S);
      if (!SI || SI->getParent() != BB || (WI && WI->isUniform(SI)))
        return false;
      // A PHI or an extract may share a GRF (DeSSA, VariableReuseAnalysis), keeping its copy.
      Value *Root = getNoOpChain(S).back();
      if (isa<PHINode>(Root) || isa<ExtractElementInst>(Root))
        return false;
      if (!canPropagateCopy(S))
        return false;
    }
    // Without a user, each later insertelement would release the scalars again.
    // The readers are the vector instructions of IGCVectorizer's isBinarySafe and isIntrinsicSafe, and fptrunc.
    // EmitVISA emits them by element, so vISA removes the copies; any other reader keeps the vector counted.
    return !Last->use_empty() && llvm::all_of(Last->users(), [&](User *U) {
      auto *UI = dyn_cast<Instruction>(U);
      if (!UI || UI->getParent() != BB)
        return false;
      switch (UI->getOpcode()) {
      case Instruction::FAdd:
      case Instruction::FSub:
      case Instruction::FMul:
      case Instruction::FDiv:
      case Instruction::Add:
      case Instruction::Sub:
      case Instruction::Mul:
      case Instruction::FPTrunc:
        return true;
      default:
        break;
      }
      auto *Intr = dyn_cast<IntrinsicInst>(UI);
      return Intr && (Intr->getIntrinsicID() == Intrinsic::maxnum || Intr->getIntrinsicID() == Intrinsic::exp2);
    });
  }

  // Conservative check that VariableReuseAnalysis may place the scalars in the
  // vector (getCandidateStateDef/Use): a memory access, call or GenISA intrinsic
  // at any value of a scalar's no-op chain (traceAliasValue).
  bool mayAliasScalarsToVector(DestVector *DV) {
    auto accessesMemoryOrCalls = [](const Value *V) {
      auto *I = dyn_cast<Instruction>(V);
      return I &&
             (I->mayReadOrWriteMemory() || (isa<CallInst>(I) && !isa<IntrinsicInst>(I)) || isa<GenIntrinsicInst>(I));
    };
    auto hasMemoryOrCallUser = [&](const Value *V) { return llvm::any_of(V->users(), accessesMemoryOrCalls); };
    return llvm::any_of(DV->getSourceScalars(), [&](Value *S) {
      auto Chain = getNoOpChain(S);
      return llvm::any_of(Chain, hasMemoryOrCallUser) || accessesMemoryOrCalls(Chain.back());
    });
  }

  // The operands of I and, recursively, of every copy-propagated vector among them.
  SmallVector<Value *, 8> getReadValues(Instruction *I) {
    SmallVector<Value *, 8> Values;
    SmallVector<Instruction *, 8> Readers{I};
    while (!Readers.empty()) {
      Instruction *Reader = Readers.pop_back_val();
      for (Value *V : Reader->operands()) {
        Values.push_back(V);
        auto *VI = dyn_cast<Instruction>(V);
        if (VI && CopyPropagatedVectors.contains(VI))
          Readers.push_back(VI);
      }
    }
    return Values;
  }

  BasicBlock *BB;
  Function *F;
  IGCLivenessAnalysisRunner *RPE;
  IGCFunctionExternalRegPressureAnalysis *FRPE;
  VectorShuffleAnalysis *VSA;
  RematChainsAnalysis *RCA;
  WIAnalysisRunner *WI;
  CodeGenContext *CTX;
  const DataLayout *DL;
  SchedulingConfig *C;
  llvm::raw_ostream *LogStream;
  GenXFunctionGroupAnalysis *FGA;

  int32_t SIMD;
  int32_t CurrentPressure = 0;

  int32_t TotalNumOf2dLoads = 0;
  int32_t CurrentNumOf2dLoads = 0;

  // Initial BB pressure for cross-BB overhead detection
  int32_t InitialPressureInRegisters = 0;
  // Load-density-based RA fragmentation margin
  int32_t LargeLoadDensityMargin = 0;

  // DPAS of the block with a constant accumulator, usually zero. Each one
  // starts a DPAS chain and writes its result to new registers, so placing it
  // increases the register pressure by the result size. A DPAS that
  // accumulates into the result of the previous DPAS of its chain replaces
  // that result and does not increase the register pressure.
  SmallVector<Instruction *, 16> ChainStartDPAS;
  // Number of open DPAS chains: placed DPAS whose result an unplaced DPAS of
  // the block still accumulates into
  int32_t OpenDPASChains = 0;

  ValueSet BBIn;
  ValueSet LiveInCasts;
  ValueSet BBOut;
  ValueSet LiveOutSources;
  // Insertelements of BB that get no registers (findCopyPropagatedVectors)
  ValueSet CopyPropagatedVectors;
  ValueSet BBCurrent;

  llvm::DenseMap<Value *, int32_t> EstimationCache;
  llvm::DenseMap<Value *, DenseSet<Value *>> RealUsesCache;
  llvm::DenseMap<std::pair<Value *, int32_t>, int32_t> ValueSizeCache;

  typedef enum {
    HANGING_SCALARS_TO_VECTOR,
    HANGING_VECTOR_TO_SCALARS,
    HANGING_VECTORS,
    HANGING_NOOP_VECTORS
  } HangingLiveVarsType;

  // POD structure to keep information about hanging values
  struct HangingLiveVarsInfo {
    ValueSet LiveVars;
    uint32_t Size;
    HangingLiveVarsType Type;

    HangingLiveVarsInfo(uint32_t SizeInBytes, HangingLiveVarsType Type) : LiveVars(), Size(SizeInBytes), Type(Type) {};
  };
  std::vector<std::unique_ptr<HangingLiveVarsInfo>> HangingLiveVarsVec;
  DenseMap<Value *, HangingLiveVarsInfo *> HangingLiveVars;

  bool livesOut(Value *V) { return BBOut.count(V) || LiveOutSources.count(V); }

  // Check if the value dies on the instruction CurrentI. Looks through no-op instructions,
  // but doesn't check if the value "hangs". Handling the value that looks dead is in fact "hangs"
  // is the responsibility of the user function.
  bool operandDies(Value *V, Instruction *CurrentI) {
    if (livesOut(V))
      return false;

    // A live-in argument is never released. An argument that is not live-in
    // is counted only as the owner of registers that live-in values use, and
    // it dies as the other owners do.
    if (isa<Argument>(V) && RPE->getInSet()[BB].count(V))
      return false;

    for (auto *U : getRealUses(V)) {
      if (Instruction *UI = dyn_cast<Instruction>(U)) {
        if (UI->getParent() != BB) {
          continue;
        }
        if (IGCLLVM::isDebugOrPseudoInst(*UI))
          continue;

        if (!BBCurrent.count(UI) && UI != CurrentI) {
          // found a use of the value that is not in BBCurrent (that means not "placed" in the BB yet)
          // and it is not the CurrentI instruction. So it is still alive
          return false;
        }
      }
    }

    return true;
  };

  // Check if V is still live in the block: it has a use in the block that is not
  // placed yet (V itself need not be placed), it lives out (livesOut), or it is
  // a live-in argument. A value that is no longer live can't release an HLV.
  bool isStillLive(Value *V) { return !operandDies(V, nullptr); }

  // All vectors with one owner share its HLV, so the registers are released
  // once. A live owner is a value of the HLV too, because its own last use can
  // come after its subvectors die.
  HangingLiveVarsInfo *getOwnerHLV(Value *Owner, HangingLiveVarsType Type) {
    if (HangingLiveVarsInfo *HLV = HangingLiveVars.lookup(Owner))
      return HLV;
    HangingLiveVarsVec.emplace_back(
        std::make_unique<HangingLiveVarsInfo>(computeSizeInBytes(Owner, SIMD, WI, *DL), Type));
    HangingLiveVarsInfo *HLV = HangingLiveVarsVec.back().get();
    HangingLiveVars[Owner] = HLV;
    if (isStillLive(Owner))
      HLV->LiveVars.insert(Owner);
    return HLV;
  }

  // A value that is no longer live would never release the HLV.
  void addToVectorHLV(HangingLiveVarsInfo *HLV, Instruction *LiveVar) {
    if (!isStillLive(LiveVar))
      return;
    auto It = HangingLiveVars.find(LiveVar);
    if (It != HangingLiveVars.end()) {
      IGC_ASSERT(It->second == HLV);
      return;
    }
    HLV->LiveVars.insert(LiveVar);
    HangingLiveVars[LiveVar] = HLV;
  }

  // Check if the real op of a scalar inserted into a vector (case 3) hangs in
  // the HLV of the vector. Only an instruction that dies in the block can
  // release the HLV: a constant has no registers, and a live-in argument or a
  // value that lives out is never released. A value of another vector pattern,
  // or one that already hangs, is released by that pattern or by its own HLV.
  bool isHangingScalar(Value *RealOp) {
    auto *RealI = dyn_cast<Instruction>(RealOp);
    if (!RealI || livesOut(RealI) || !isStillLive(RealI))
      return false;
    if (VSA->getDestVector(RealI) || VSA->getVectorToScalarsPattern(RealI))
      return false;
    return !HangingLiveVars.count(RealI);
  }

  // Main function of the RegisterPressureTracker class
  // It estimates the register pressure in case we add instruction I to the basic block
  // Or updates the state to reflect that we add the instruction I (if Update is true)
  // Returns the estimated or updated register pressure in bytes
  int32_t estimateOrUpdate(Instruction *I, bool Update) {
    if (Update) {
      EstimationCache.clear();
      return estimateOrUpdateImpl(I, Update);
    }
    auto It = EstimationCache.find(I);
    if (It != EstimationCache.end()) {
      return It->second;
    }
    int32_t Result = estimateOrUpdateImpl(I, Update);
    EstimationCache[I] = Result;
    return Result;
  }

  int32_t estimateOrUpdateImpl(Instruction *I, bool Update) {
    if (IGCLLVM::isDebugOrPseudoInst(*I) || I->isLifetimeStartOrEnd() || isNoOpForPressure(I)) {
      // NoOp instructions do not change register pressure
      if (Update)
        PrintDumpLevel(VerbosityLevel::High, "NoOp instruction: " << getName(I) << "\n");
      return 0;
    }

    // Check for remat chain patterns
    if (RCA && !Update) {
      RematChainPattern *RCP = RCA->getRematChainPattern(I);
      if (RCP && (RCP->getFirstInst() == I)) {
        // if it's a remat chain we are going to use the remat target instruction (if it's load or store)
        Instruction *TargetInst = RCP->getRematTargetInst();
        return estimateOrUpdateImpl(TargetInst, false);
      }
    }

    if (Update)
      PrintDumpLevel(
          VerbosityLevel::High,
          getName(I) << (CopyPropagatedVectors.contains(I) ? " (copy-propagated: its users read the scalars)" : ""));

    int32_t ResultSizeInBytes = 0;

    // First check how does the instruction increase the register pressure
    // It takes the register for the output value...
    int RPIncrease = computeSizeInBytes(I, SIMD, WI, *DL);

    if (!Update && isShuffled2dBlockRead(I)) {
      RPIncrease *= 2;
    }

    // ... if is not a special case

    // There are 4 special cases when dealing with InsertElement/ExtractElement instructions:

    auto *DTI = VSA->getDestVector(I);
    auto *V2SP = VSA->getVectorToScalarsPattern(I);

    // An insertelement of a copy-propagated vector is a plain value of size 0.
    if (DTI && CopyPropagatedVectors.contains(I))
      DTI = nullptr;

    if (DTI) {
      if (DTI->isNoOp()) {
        // InsertElement and ExtractElement sequences that result in no operations in the assembly do not
        // increase register pressure
        RPIncrease = 0;
      }

      if (DTI->isVectorShuffle() && !DTI->isNoOp()) {
        // IE and EE instructions perform a transformation
        // The first IE increases the regpressure (we allocate subsequent register space for the subvector)
        // The other instructions don't
        if (DTI->getFirstIE() != I) {
          RPIncrease = 0;
        }
      }
      if (!DTI->isVectorShuffle()) {
        // Composing the vector out of scalars
        // First IE increases the repressure (we allocate subsequent register space for the vector)
        // The other instructions don't
        if (DTI->getFirstIE() != I) {
          RPIncrease = 0;
        }
      }
    } else {
      if (V2SP) { // VectorToScalarsPattern
        // ExtractElement instruction that extracts a scalar from a vector
        // Doesn't increase pressure
        RPIncrease = 0;
      }
    }

    if (Update)
      PrintDumpLevel(VerbosityLevel::High, ": +" << RPIncrease << "   ");

    ResultSizeInBytes += RPIncrease;

    // Function to find the owner of the source vector registers of the vector
    // cases 1, 2 and 4, and the values that keep them live. Every EE and IE of
    // a no-op subvector is one, because a partly built subvector can live out.
    auto getVectorOwner = [&](Value *SourceVec, SmallVectorImpl<Instruction *> &Members) {
      Value *Owner = getRegisterOwner(SourceVec, &Members);
      for (auto *DT : VSA->getDestVectorsForSourceVector(SourceVec)) {
        if (!DT->isNoOp()) {
          Members.push_back(DT->getLastEE());
          continue;
        }
        for (InsertElementInst *IE : DT->getIEs()) {
          if (auto *EE = dyn_cast<ExtractElementInst>(IE->getOperand(1)))
            Members.push_back(EE);
          Members.push_back(IE);
        }
      }
      return Owner;
    };

    // Function to get the HangingLiveVarsInfo for the source vector of the vector cases 1, 2 and 4.
    // Case 3 has no source vector: its HLV holds the inserted scalars and is built in case 3.
    auto createHLVForVector = [&](HangingLiveVarsType Type, Value *SourceVec, bool &NewHLV) {
      // The HLV already exists if reset() created it for live-in values, if
      // another vector with the same owner hangs, or if an earlier instruction
      // of the same pattern created it.
      SmallVector<Instruction *, 8> Members;
      Value *Owner = getVectorOwner(SourceVec, Members);
      NewHLV = !HangingLiveVars.count(Owner);
      HangingLiveVarsInfo *HLV = getOwnerHLV(Owner, Type);
      if (NewHLV && HLV->LiveVars.count(Owner))
        PrintDumpLevel(VerbosityLevel::High, " (adding vector " << getName(Owner) << " to HLV)");
      for (auto *Member : Members)
        addToVectorHLV(HLV, Member);
      return HLV;
    };

    auto printVectorHLV = [&](HangingLiveVarsInfo *HLV, bool NewHLV) {
      PrintDumpLevel(VerbosityLevel::High, (NewHLV ? " (populating HLV with " : " (joining HLV, now ")
                                               << HLV->LiveVars.size() << " values, vector size " << HLV->Size << ")");
    };

    if (Update) {
      // If we place the instruction it's possible that it prolongs the live interval of some instructions
      // So that they will take space in the registers when the associated SSA value dies and is not used anymore

      // We call it "hanging" instructions. Currently 4 patterns are supported:

      // 1. "NoOp" shuffle
      // IE and EE just create smaller vector out of a larger one and the indices are sequential
      // This means that the instruction is a no-op and does not change the register pressure
      // But the source vector is going to die only when all the subvectors die

      if (DTI && DTI->isNoOp()) {
        auto *LastIE = DTI->getLastIE();
        if (!HangingLiveVars.count(LastIE)) {
          bool NewHLV = false;
          auto *HLV = createHLVForVector(HANGING_NOOP_VECTORS, DTI->getSourceVec(), NewHLV);
          printVectorHLV(HLV, NewHLV);
        }
      }

      // 2. Vector shuffle
      // Every First IE of a subvector increases pressure, because there will be MOVs in the asm
      // Last IE of all the transforms kills the whole SourceVector

      // To model that we populate the HangingLiveVars with the last EEs.

      // Then last usage of every subvector kills the corresponding subvector, so they behave as normal values
      else if (DTI && DTI->isVectorShuffle()) {
        auto *LastEE = DTI->getLastEE();
        if (!HangingLiveVars.count(LastEE)) {
          bool NewHLV = false;
          auto *HLV = createHLVForVector(HANGING_VECTORS, DTI->getSourceVec(), NewHLV);
          printVectorHLV(HLV, NewHLV);
        }
      }

      // 3. Vector is creating out of scalars
      // These scalars will have a common live interval, so first IE increases pressure: the vector is created
      // and the scalars are not dead, even the first will live further.

      // The last InsertElement will decrease pressure only if there are no more uses of the initial scalar
      // values. If there are, the values "hang" and register pressure will decrease only when all the scalars are
      // dead.

      // Populating the HangingLiveVars with all the scalars and the size of the vector
      else if (DTI) {
        IGC_ASSERT(isa<InsertElementInst>(I));

        // The first IE is placed before the other IEs of the vector, which use it.
        if (I == DTI->getFirstIE()) {
          HangingLiveVarsVec.emplace_back(std::make_unique<HangingLiveVarsInfo>(0, HANGING_SCALARS_TO_VECTOR));
          auto *HLV = HangingLiveVarsVec.back().get();

          // A scalar dies as its real op, behind no-op casts, so the HLV holds
          // the real ops of the scalars that hang in it.
          for (Value *V : DTI->getSourceScalars()) {
            Value *RealOp = getRealOp(V);
            if (!isHangingScalar(RealOp))
              continue;
            HLV->Size += computeSizeInBytes(RealOp, SIMD, WI, *DL);
            HLV->LiveVars.insert(RealOp);
            HangingLiveVars[RealOp] = HLV;
          }

          Value *FirstRealOp = getRealOp(I->getOperand(1));
          bool FirstScalarDies = HLV->LiveVars.count(FirstRealOp) && operandDies(FirstRealOp, I);
          if (FirstScalarDies) {
            HLV->LiveVars.erase(FirstRealOp);
          }

          if (HLV->LiveVars.empty()) {
            // If there are no live vars, we don't need to keep the HLV. Only the
            // real op of the first scalar can have died by now, so it is the only
            // entry in HangingLiveVars that can point to the HLV.
            if (FirstScalarDies)
              HangingLiveVars.erase(FirstRealOp);
            HangingLiveVarsVec.pop_back();
            PrintDumpLevel(VerbosityLevel::High, " (no live vars, removing HLV as soon as it's created)");
          } else {
            PrintDumpLevel(VerbosityLevel::High, " (populating HLV with "
                                                     << HLV->LiveVars.size() << (FirstScalarDies ? " remaining" : "")
                                                     << " scalars, vector size " << HLV->Size << ")");
          }
        }
      }

      else if (V2SP) {
        // 4. ExtractElement from a vector to scalars
        // The vector is not dead on the last EE, it will die on the last usage of the last EE,
        // or on its own last use if that comes later. As for a vector shuffle, the HLV holds the
        // real op of the vector, because an operand behind a no-op cast dies as its real op.
        [[maybe_unused]] auto *EE = cast<ExtractElementInst>(I);
        if (!HangingLiveVars.count(I)) {
          IGC_ASSERT(V2SP->getSourceVec() == EE->getVectorOperand());
          bool NewHLV = false;
          auto *HLV = createHLVForVector(HANGING_VECTOR_TO_SCALARS, V2SP->getSourceVec(), NewHLV);
          // An EE without uses never hangs, so placing it gets here again after the other EEs were added
          for (ExtractElementInst *V : V2SP->getEEs()) {
            if (V->hasNUndroppableUsesOrMore(1))
              addToVectorHLV(HLV, V);
          }
          printVectorHLV(HLV, NewHLV);
        }
      }
    }

    // Now we check the operands of the instruction
    // and see if they die on this instruction, decreasing the register pressure

    if (Update)
      PrintDumpLevel(VerbosityLevel::High, " | ");

    SmallSet<Value *, 8> SeenRealOps; // "Real" refer to that they are not no-ops.
                                      // We make sure we don't count the same op twice on the same instruction

    // The update erases each dying value from its HLV, so the last of several
    // values that die at I sees itself alone. The estimate erases nothing, so
    // it counts the values of each HLV that die at I instead.
    SmallDenseMap<HangingLiveVarsInfo *, unsigned, 4> DyingHangingVars;

    // The estimate does not add the values of the pattern of I to the HLV of
    // its source vector, as the update does above. If one of them is still
    // live, that HLV does not die at I, whichever operand of I dies.
    bool PatternAddsLiveValue = false;
    HangingLiveVarsInfo *PatternHLV = nullptr;
    if (!Update && ((DTI && DTI->isVectorShuffle()) || V2SP)) {
      SmallVector<Instruction *, 8> Members;
      Value *Owner = getVectorOwner(V2SP ? V2SP->getSourceVec() : DTI->getSourceVec(), Members);
      PatternHLV = HangingLiveVars.lookup(Owner);
      if (V2SP) {
        for (ExtractElementInst *EE : V2SP->getEEs())
          if (EE->hasNUndroppableUsesOrMore(1))
            Members.push_back(EE);
      }
      PatternAddsLiveValue = llvm::any_of(
          Members, [&](Instruction *Member) { return !HangingLiveVars.count(Member) && isStillLive(Member); });
    }

    for (Value *V : getReadValues(I)) {
      Instruction *OpI = dyn_cast<Instruction>(V);

      if (!OpI && !isa<Argument>(V))
        continue;

      if (OpI && (IGCLLVM::isDebugOrPseudoInst(*OpI)))
        continue;

      Value *RealOp = getRealOp(V);

      if (Update)
        PrintDumpLevel(VerbosityLevel::High, getName(V) << " -> " << getName(RealOp));

      if (!SeenRealOps.count(RealOp) && operandDies(RealOp, I)) {
        int RPDecrease = computeSizeInBytes(RealOp, SIMD, WI, *DL);

        if (Update)
          PrintDumpLevel(VerbosityLevel::High, " (X)");

        bool SourceHangs = (DTI && DTI->isVectorShuffle() && getRealOp(DTI->getSourceVec()) == RealOp) ||
                           (V2SP && getRealOp(V2SP->getSourceVec()) == RealOp);
        if (SourceHangs) {
          // This operand is the source vector of the instruction, as its real op
          // It "hangs" - we'll check if it dies later. The estimate needs this
          // check, because the HLV of the vector does not exist before its
          // first instruction is placed.

          if (Update)
            PrintDumpLevel(VerbosityLevel::High, " (source vector hangs)");
          RPDecrease = 0;
        }

        auto *DT = VSA->getDestVector(RealOp);
        if (DT) {
          if (DT->getLastIE() != RealOp) {
            // This op is not the last IE so it can't kill the hanging values

            if (Update)
              PrintDumpLevel(VerbosityLevel::High, " (not last IE, vector doesn't die)");
            RPDecrease = 0;
          }
          if (DT->isNoOp()) {
            // If the operand is part of No-Op vector shuffle
            // it can't neither increase nor decrease the regpressure
            // and can't kill the hanging vector

            if (Update)
              PrintDumpLevel(VerbosityLevel::High, " (no-op)");
            RPDecrease = 0;
          }
        }

        if (!Update && DTI && !DTI->isVectorShuffle() && DTI->getFirstIE() == I && I->getOperand(1) == V) {
          // Creating vector out of scalars. The estimate has no HLV for the
          // scalars yet. In the update, the scalar of the first IE hangs if the
          // HLV takes it and at least one other scalar.
          bool OtherScalarHangs = llvm::any_of(DTI->getSourceScalars(), [&](Value *S) {
            Value *SRealOp = getRealOp(S);
            return SRealOp != RealOp && isHangingScalar(SRealOp);
          });
          if (OtherScalarHangs && isHangingScalar(RealOp))
            RPDecrease = 0;
        }

        // Check if this operand also kills the "hanging" values
        if (HangingLiveVars.count(RealOp) && !(PatternAddsLiveValue && HangingLiveVars.lookup(RealOp) == PatternHLV)) {
          auto HLV = HangingLiveVars[RealOp];
          bool IsLiveVar = HLV->LiveVars.count(RealOp);
          size_t LeftVars = HLV->LiveVars.size() - DyingHangingVars.lookup(HLV);

          // HLV->Size holds all the registers of the hanging values, so only
          // the last of them to die decreases the pressure, whichever it is.
          if (IsLiveVar && LeftVars == 1) // This op is the only live var left
          {
            if (Update)
              PrintDumpLevel(VerbosityLevel::High, " (hanging vector dies)");
            RPDecrease = HLV->Size;
          } else {
            if (Update)
              PrintDumpLevel(VerbosityLevel::High,
                             " (hanging vector, left vars: " << (IsLiveVar ? LeftVars - 1 : LeftVars) << ")");
            RPDecrease = 0; // We don't decrease pressure, because the vector is still alive
          }
          if (Update)
            HLV->LiveVars.erase(RealOp);
          else if (IsLiveVar)
            ++DyingHangingVars[HLV];
        }

        if (Update)
          PrintDumpLevel(VerbosityLevel::High, ": -" << RPDecrease << "   ");

        ResultSizeInBytes -= RPDecrease;
      } else {
        if (Update)
          PrintDumpLevel(VerbosityLevel::High, "   ");
      }

      SeenRealOps.insert(RealOp);
    }

    if (Update) {
      // Updating state if needed

      BBCurrent.insert(I);
      CurrentPressure += ResultSizeInBytes;

      if (is2dBlockRead(I)) {
        CurrentNumOf2dLoads++;
      }

      if (isDPAS(I)) {
        updateOpenDPASChains(I);
      }

      // Print log dump only on Update in order not to output duplicating information
      PrintDumpLevel(VerbosityLevel::High, "\n\n");
    }

    return ResultSizeInBytes;
  }

  // Returns true when an unplaced DPAS of the block accumulates into the result
  // of DPAS, so the chain of DPAS continues after it.
  bool hasUnplacedAccumulatingDPAS(Instruction *DPAS) {
    return llvm::any_of(DPAS->users(), [&](User *U) {
      auto *UI = dyn_cast<Instruction>(U);
      return UI && UI->getParent() == BB && isDPAS(UI) && UI->getOperand(DPASAccumulatorOperand) == DPAS &&
             !BBCurrent.contains(UI);
    });
  }

  // A chain is open while its last placed DPAS has an unplaced DPAS that
  // accumulates into its result. Placing the next DPAS of the chain moves the
  // open end from the accumulator to the placed DPAS, so the count does not
  // change. The first DPAS of a chain opens it, and the last one closes it.
  void updateOpenDPASChains(Instruction *PlacedDPAS) {
    auto *Accumulator = dyn_cast<Instruction>(PlacedDPAS->getOperand(DPASAccumulatorOperand));
    if (Accumulator && Accumulator->getParent() == BB && isDPAS(Accumulator) &&
        !hasUnplacedAccumulatingDPAS(Accumulator)) {
      IGC_ASSERT(OpenDPASChains > 0);
      OpenDPASChains--;
    }
    if (hasUnplacedAccumulatingDPAS(PlacedDPAS))
      OpenDPASChains++;
  }

  bool isShuffled2dBlockRead(Instruction *I) {
    if (!is2dBlockRead(I)) {
      return false;
    }
    auto RealUses = getRealUses(I);
    for (auto *U : RealUses) {
      Instruction *UI = dyn_cast<Instruction>(U);
      if (!UI || (UI->getParent() != BB))
        return false;
      auto *DV = VSA->getDestVector(UI);
      if (!DV)
        return false;
      if (!DV->isVectorShuffle())
        return false;
      if (DV->isNoOp()) {
        // No-op vector shuffle does not increase register pressure
        return false;
      }
    }
    return true;
  }
};

// Main class for the local code scheduling

// Builds a dependency graph (DepGraph) representing instruction dependencies within the basic block.
// Uses a RegisterPressureTracker to estimate and track register usage as instructions are scheduled.
// Can perform multiple scheduling attempts with backtracking to find a schedule that avoids spills.

// Internal classes:
// - InstructionNode: Represents a node in the dependency graph for an instruction.
// - DepEdge: Represents a dependency edge between instructions.
// - DepGraph: Manages the dependency graph construction and traversal.
// - Schedule: Encapsulates a candidate instruction schedule and its state.

class BBScheduler {
  class DepEdge;
  class InstructionNode;
  class DepGraph;
  class Schedule;

public:
  using Option = SchedulingConfig::Option;

  static const int WEIGHT_NOT_SPECIFIED = std::numeric_limits<int>::min();

  typedef llvm::DenseMap<Instruction *, InstructionNode *> InstToNodeMap;
  typedef std::vector<std::unique_ptr<DepEdge>> DepEdgeList;
  typedef std::vector<InstructionNode> InstNodeList;
  typedef std::vector<InstructionNode *> InstNodePtrList;

  enum class ScheduleKind {
    MaxWeightOnly,
    RegisterPressureOnly,
    Mixed,
  };

  enum class CandidateSource {
    None,
    GreedyMW,
    Checkpoint,
    ForcedMW,
    ForcedRP,
  };

  enum class AttemptStrategy {
    GreedyMW,
    GreedyRP,
    GreedyRPCopy,
    Checkpoint,
    ForcedMW,
    ForcedRP,
  };

  enum class AttemptResult {
    Retained,
    Critical,
    Pruned,
  };

  static const char *attemptStrategyName(AttemptStrategy Strategy) {
    switch (Strategy) {
    case AttemptStrategy::GreedyMW:
      return "greedy-mw";
    case AttemptStrategy::GreedyRP:
      return "greedy-rp";
    case AttemptStrategy::GreedyRPCopy:
      return "greedy-rp-copy";
    case AttemptStrategy::Checkpoint:
      return "checkpoint";
    case AttemptStrategy::ForcedMW:
      return "forced-mw";
    case AttemptStrategy::ForcedRP:
      return "forced-rp";
    }
    IGC_ASSERT_UNREACHABLE();
    return "unknown";
  }

  static const char *attemptResultName(AttemptResult Result) {
    switch (Result) {
    case AttemptResult::Retained:
      return "retained";
    case AttemptResult::Critical:
      return "critical";
    case AttemptResult::Pruned:
      return "pruned";
    }
    IGC_ASSERT_UNREACHABLE();
    return "unknown";
  }

  struct CommitResult {
    bool OrderChanged = false;
    unsigned Moved = 0;
  };

  struct OriginalScheduleInfo {
    int32_t InitialPressure = 0;
    int32_t MaxPressure = 0;
    int32_t NumGRF = 0;
    bool CanHaveSpills = false;
    llvm::SmallVector<Instruction *, 32> Order;
  };

  struct ScheduleCandidate {
    bool HasCandidate = false;
    bool OriginalFitsWithNoSpills = false;
    ScheduleKind Kind = ScheduleKind::Mixed;
    int32_t MaxPressure = 0;
    uint64_t MWDecisions = 0;
    uint64_t RPDecisions = 0;
    uint64_t ImmediateOverrideDecisions = 0;
    int32_t GreedyRPMaxPressure = 0;
    uint64_t GreedyRPMWDecisions = 0;
    uint64_t GreedyRPRPDecisions = 0;
    uint64_t GreedyRPImmediateOverrideDecisions = 0;
    CandidateSource Source = CandidateSource::None;
    unsigned Attempts = 0;
    bool AttemptLimitReached = false;
    unsigned AbandonedCheckpoints = 0;
    bool HigherPressureRejected = false;
    bool HasGreedyRPMetrics = false;
    bool GreedyRPOrderSaved = false;
    llvm::SmallVector<Instruction *, 32> Order;
    llvm::SmallVector<Instruction *, 32> GreedyRPOrder;
  };

  BBScheduler(BasicBlock *BB, IGCLivenessAnalysisRunner *RPE, IGCFunctionExternalRegPressureAnalysis *FRPE,
              AAResults *AA, VectorShuffleAnalysis *VSA, RematChainsAnalysis *RCA, CodeGenContext *CTX,
              SchedulingConfig *Config, llvm::raw_ostream *LogStream, GenXFunctionGroupAnalysis *FGA,
              unsigned BlockIndex)
      : BB(BB), RPE(RPE), FRPE(FRPE), AA(AA), VSA(VSA), RCA(RCA), CTX(CTX), C(*Config), LogStream(LogStream), FGA(FGA),
        BlockIndex(BlockIndex) {
    F = BB->getParent();
    WI = &FRPE->getWIAnalysis(F);
  }

  OriginalScheduleInfo analyzeOriginalSchedule(bool DumpDetails = true) {
    OriginalScheduleInfo Info;
    llvm::raw_ostream *TrackerLogStream = DumpDetails ? LogStream : &llvm::nulls();
    RegisterPressureTracker RPT(BB, RPE, FRPE, VSA, RCA, WI, CTX, &C, TrackerLogStream, FGA);
    Info.InitialPressure = RPT.getInitialPressureInRegisters();
    Info.NumGRF = RPT.getNumGRF();

    if (DumpDetails)
      PrintDump("Original schedule: " << blockName(BB) << "\n");

    Info.Order.reserve(BB->size());
    for (auto &I : *BB) {
      Info.Order.push_back(&I);
      std::string InfoString;
      if (isa<PHINode>(&I)) {
        if (DumpDetails)
          InfoString = formatDebugInfo(RPT.getCurrentPressure(), 0, "Phi", getVectorShuffleString(&I, VSA, RCA));
      } else {
        int32_t Estimate = RPT.update(&I);
        if (DumpDetails)
          InfoString = formatDebugInfo(RPT.getCurrentPressure(), Estimate, "OG", getVectorShuffleString(&I, VSA, RCA));
      }

      if (DumpDetails) {
        PrintDump(InfoString);
        PrintInstructionDump(&I);
      }

      Info.MaxPressure = std::max(Info.MaxPressure, RPT.getCurrentPressure());
      if (RPT.isRegpressureCritical())
        Info.CanHaveSpills = true;
    }

    if (DumpDetails)
      PrintDump("Max original regpressure: " << Info.MaxPressure << "\n");
    return Info;
  }

  bool shouldSkipScheduling(const OriginalScheduleInfo &Original, bool ApplyLegacyLowPressureGate) {
    if (!ApplyLegacyLowPressureGate)
      return false;

    if (!Original.CanHaveSpills && IGC_IS_FLAG_DISABLED(EnableCodeSchedulingIfNoSpills)) {
      PrintDump("Original schedule can not have spills, skipping scheduling\n");
      return true;
    }
    int Threshold = Original.NumGRF - static_cast<int>(IGC_GET_FLAG_VALUE(CodeSchedulingRPMargin)) +
                    static_cast<int>(IGC_GET_FLAG_VALUE(CodeSchedulingRPThreshold));
    if (Original.MaxPressure < Threshold) {
      PrintDump("Max original regpressure is below threshold, skipping scheduling\n");
      return true;
    }
    return false;
  }

  ScheduleCandidate buildCandidate(unsigned NumGRF, const OriginalScheduleInfo &Original, bool AutoGRF) {
    // Build one GRF target's result without reordering the block. InitialSchedule
    // is reused across attempts; results retain only instruction orders and metrics.
    //
    // set GRF target; check original order; create/reuse InitialSchedule
    //   |
    //   v
    // forced MW/RP? (RP takes precedence)
    //   +-- yes --> run once without checkpoints
    //   |             +-- AutoGRF and spills estimated --> record metrics; return
    //   |             `-- otherwise --> RetainCandidate; return
    //   `-- no --> GreedyMW with checkpoints
    //                +-- fits with no spills --> RetainCandidate; return
    //                `-- otherwise
    //                      |
    //                      v
    //                obtain GreedyRP (copy MW if equivalent, otherwise build)
    //                      |
    //                      v
    //                explore checkpoints until exhausted or attempt limit reached
    //                  +-- complete and fits with no spills --> RetainCandidate; return
    //                  `-- no success --> record GreedyRP metrics
    //                                      +-- fallback guards pass --> save GreedyRPOrder; return
    //                                      `-- otherwise --> return without an order
    //
    // RetainCandidate records metrics and saves Order unless the fixed-GRF
    // pressure-growth guard rejects it; callers return even after rejection.
    // A fitting GreedyRP enables early pruning of spilling backtracking attempts.
    // Fallback requires CodeSchedulingCommitGreedyRP, an original order that does
    // not fit with no spills, and permitted pressure growth. It may still spill.
    C.set(Option::DefaultNumGRFAuto, static_cast<int>(NumGRF));
    ScheduleCandidate Result;
    Result.OriginalFitsWithNoSpills = !Original.CanHaveSpills;
    if (AutoGRF)
      Result.OriginalFitsWithNoSpills = scheduleFitsWithNoSpills(Original.Order, NumGRF);

    auto RecordCandidateMetrics = [&](Schedule &Candidate) {
      Result.MaxPressure = Candidate.getMaxRegpressure();
      Result.MWDecisions = Candidate.getMWDecisions();
      Result.RPDecisions = Candidate.getRPDecisions();
      Result.ImmediateOverrideDecisions = Candidate.getImmediateOverrideDecisions();
      if (Result.RPDecisions == 0)
        Result.Kind = ScheduleKind::MaxWeightOnly;
      else if (Result.MWDecisions == 0)
        Result.Kind = ScheduleKind::RegisterPressureOnly;
      else
        Result.Kind = ScheduleKind::Mixed;
    };

    auto RetainCandidate = [&](std::unique_ptr<Schedule> Candidate, CandidateSource Source) {
      RecordCandidateMetrics(*Candidate);
      Result.Source = Source;
      bool AllowHigherPressure = IGC_IS_FLAG_ENABLED(CodeSchedulingForceRPOnly)
                                     ? IGC_IS_FLAG_ENABLED(CodeSchedulingGreedyRPHigherRPCommit)
                                     : IGC_IS_FLAG_ENABLED(CodeSchedulingMWOptimizedHigherRPCommit);
      if (!AutoGRF && !AllowHigherPressure && Result.MaxPressure > Original.MaxPressure) {
        Result.HigherPressureRejected = true;
        PrintDump("Candidate has higher pressure than the original, skipping commit\n");
        return;
      }
      Result.HasCandidate = true;
      Result.Order = Candidate->getInstructionOrder();
    };

    // Attempts are numbered per GRF target; the text dump delimits checkpoint attempts with these lines.
    auto RecordAttempt = [&](Schedule &Candidate, AttemptStrategy Strategy, AttemptResult AttemptOutcome) {
      unsigned Id = Result.Attempts++;
      PrintDump("Attempt " << Id << " (" << attemptStrategyName(Strategy)
                           << "): result=" << attemptResultName(AttemptOutcome)
                           << ", complete=" << Candidate.isComplete() << ", maxRP=" << Candidate.getMaxRegpressure()
                           << ", MW=" << Candidate.getMWDecisions() << ", RP=" << Candidate.getRPDecisions()
                           << ", ImO=" << Candidate.getImmediateOverrideDecisions());
      if (unsigned Pairs = Candidate.getDPASForwardPairs()) {
        PrintDump(", fwd=" << Candidate.getAdjacentDPASForwardPairs() << "/" << Pairs);
      }
      PrintDump("\n");
    };

    std::vector<std::unique_ptr<Schedule>> Schedules;
    // Graph construction and chain analysis depend on the block, not its GRF target.
    // Keep one seed; completed candidates retain only their order and metrics.
    if (!InitialSchedule) {
      PrintDump("Building scheduling dependency graph for " << blockName(BB) << "\n");
      InitialSchedule = std::make_unique<Schedule>(BB, RPE, FRPE, VSA, RCA, WI, CTX, &C, LogStream, FGA);
    }

    // Forced strategies do not need checkpoints or other scheduling strategies.
    // Automatic GRF selection still rejects candidates that exceed the GRF target.
    if (IGC_IS_FLAG_ENABLED(CodeSchedulingForceRPOnly) || IGC_IS_FLAG_ENABLED(CodeSchedulingForceMWOnly)) {
      const bool ForceRPOnly = IGC_IS_FLAG_ENABLED(CodeSchedulingForceRPOnly);
      Result.Source = ForceRPOnly ? CandidateSource::ForcedRP : CandidateSource::ForcedMW;
      auto ForcedSchedule = std::make_unique<Schedule>(*InitialSchedule);
      if (ForceRPOnly) {
        PrintDump("Greedy RP attempt\n");
        ForcedSchedule->setGreedyRP(true);
      } else {
        PrintDump("Greedy MW attempt\n");
        ForcedSchedule->setGreedyMW(true);
      }

      while (!ForcedSchedule->isComplete())
        ForcedSchedule->scheduleNextInstruction(false);

      RecordCandidateMetrics(*ForcedSchedule);
      const AttemptResult AttemptOutcome =
          ForcedSchedule->canEverHaveSpills() ? AttemptResult::Critical : AttemptResult::Retained;
      RecordAttempt(*ForcedSchedule, ForceRPOnly ? AttemptStrategy::ForcedRP : AttemptStrategy::ForcedMW,
                    AttemptOutcome);
      if (!AutoGRF || !ForcedSchedule->canEverHaveSpills())
        RetainCandidate(std::move(ForcedSchedule), Result.Source);
      return Result;
    }

    auto GreedyMWSchedule = std::make_unique<Schedule>(*InitialSchedule);
    GreedyMWSchedule->setGreedyMW(true);

    std::vector<std::unique_ptr<Schedule>> NewSchedules;
    PrintDump("Greedy MW attempt\n");
    while (!GreedyMWSchedule->isComplete()) {
      std::unique_ptr<Schedule> Checkpoint = GreedyMWSchedule->scheduleNextInstruction();
      if (Checkpoint)
        NewSchedules.push_back(std::move(Checkpoint));
    }

    if (!GreedyMWSchedule->canEverHaveSpills()) {
      RecordAttempt(*GreedyMWSchedule, AttemptStrategy::GreedyMW, AttemptResult::Retained);
      RetainCandidate(std::move(GreedyMWSchedule), CandidateSource::GreedyMW);
      return Result;
    }
    RecordAttempt(*GreedyMWSchedule, AttemptStrategy::GreedyMW, AttemptResult::Critical);

    for (auto It = NewSchedules.rbegin(); It != NewSchedules.rend(); ++It) {
      It->get()->setGreedyMW(false);
      Schedules.push_back(std::move(*It));
    }

    std::unique_ptr<Schedule> GreedyRPSchedule;
    AttemptStrategy GreedyRPStrategy = AttemptStrategy::GreedyRP;
    if (GreedyMWSchedule->isComplete() && GreedyMWSchedule->isEqualGreedyRP()) {
      PrintDump("Greedy MW schedule is equal to Greedy RP schedule\n");
      GreedyRPSchedule = std::make_unique<Schedule>(*GreedyMWSchedule);
      GreedyRPStrategy = AttemptStrategy::GreedyRPCopy;
    } else {
      PrintDump("Greedy RP attempt\n");
      GreedyRPSchedule = std::make_unique<Schedule>(*InitialSchedule);
      GreedyRPSchedule->setGreedyRP(true);
    }

    while (!GreedyRPSchedule->isComplete())
      GreedyRPSchedule->scheduleNextInstruction(false);

    bool GreedyRPFitsWithNoSpills = !GreedyRPSchedule->canEverHaveSpills();
    RecordAttempt(*GreedyRPSchedule, GreedyRPStrategy,
                  GreedyRPFitsWithNoSpills ? AttemptResult::Retained : AttemptResult::Critical);
    if (!Schedules.empty()) {
      const auto RefLiveIntervals = GreedyMWSchedule->getMaxLiveIntervals();
      for (auto &Candidate : Schedules)
        Candidate->setRefLiveIntervals(RefLiveIntervals);
    }

    uint64_t Attempt = 1;
    while (!Schedules.empty()) {
      Schedule *Candidate = Schedules.back().get();
      PrintDump("Checkpoint attempt " << Result.Attempts << "\n");
      std::vector<std::unique_ptr<Schedule>> Checkpoints;
      bool Pruned = false;
      while (!Candidate->isComplete()) {
        std::unique_ptr<Schedule> Checkpoint = Candidate->scheduleNextInstruction();
        if (Checkpoint)
          Checkpoints.push_back(std::move(Checkpoint));
        if (GreedyRPFitsWithNoSpills && Candidate->canEverHaveSpills()) {
          Pruned = true;
          break;
        }
      }

      if (Candidate->isComplete() && !Candidate->canEverHaveSpills()) {
        RecordAttempt(*Candidate, AttemptStrategy::Checkpoint, AttemptResult::Retained);
        std::unique_ptr<Schedule> Selected = std::move(Schedules.back());
        Schedules.pop_back();
        RetainCandidate(std::move(Selected), CandidateSource::Checkpoint);
        return Result;
      }

      RecordAttempt(*Candidate, AttemptStrategy::Checkpoint, Pruned ? AttemptResult::Pruned : AttemptResult::Critical);

      Schedules.pop_back();
      for (auto It = Checkpoints.rbegin(); It != Checkpoints.rend(); ++It)
        Schedules.push_back(std::move(*It));

      if (Attempt > static_cast<uint64_t>(IGC_GET_FLAG_VALUE(CodeSchedulingAttemptsLimit))) {
        if (!Schedules.empty()) {
          Result.AttemptLimitReached = true;
          Result.AbandonedCheckpoints = static_cast<unsigned>(Schedules.size());
          PrintDump("Attempt limit reached: " << Result.AbandonedCheckpoints << " pending checkpoint(s) abandoned\n");
        }
        break;
      }
      Attempt++;
    }

    Result.HasGreedyRPMetrics = true;
    Result.GreedyRPMaxPressure = GreedyRPSchedule->getMaxRegpressure();
    Result.GreedyRPMWDecisions = GreedyRPSchedule->getMWDecisions();
    Result.GreedyRPRPDecisions = GreedyRPSchedule->getRPDecisions();
    Result.GreedyRPImmediateOverrideDecisions = GreedyRPSchedule->getImmediateOverrideDecisions();
    if (IGC_IS_FLAG_ENABLED(CodeSchedulingCommitGreedyRP) && !Result.OriginalFitsWithNoSpills &&
        (Result.GreedyRPMaxPressure <= Original.MaxPressure ||
         IGC_IS_FLAG_ENABLED(CodeSchedulingGreedyRPHigherRPCommit)))
      Result.GreedyRPOrder = GreedyRPSchedule->getInstructionOrder();
    Result.GreedyRPOrderSaved = !Result.GreedyRPOrder.empty();
    return Result;
  }

  bool scheduleFitsWithNoSpills(llvm::ArrayRef<Instruction *> Order, unsigned NumGRF) {
    const int PreviousNumGRF = C.get(Option::DefaultNumGRFAuto);
    auto RestoreNumGRF = IGCLLVM::make_scope_exit([&] { C.set(Option::DefaultNumGRFAuto, PreviousNumGRF); });
    C.set(Option::DefaultNumGRFAuto, static_cast<int>(NumGRF));
    RegisterPressureTracker RPT(BB, RPE, FRPE, VSA, RCA, WI, CTX, &C, &llvm::nulls(), FGA);
    for (Instruction *I : Order) {
      if (!isa<PHINode>(I))
        RPT.update(I);
      if (RPT.isRegpressureCritical())
        return false;
    }
    return true;
  }

  CommitResult commitOrder(llvm::ArrayRef<Instruction *> Order) {
    CommitResult Result;
    if (IGC_IS_FLAG_ENABLED(DumpCodeScheduling)) {
      auto Original = BB->begin();
      while (isa<PHINode>(*Original))
        ++Original;
      for (Instruction *I : Order) {
        if (I != &*Original)
          ++Result.Moved;
        ++Original;
      }
      Result.OrderChanged = Result.Moved != 0;
      PrintDump("Schedule is " << (Result.OrderChanged ? "changed" : "not changed") << "\n");
    }
    Instruction *InsertPoint = nullptr;
    for (Instruction *I : Order) {
      if (!InsertPoint)
        IGCLLVM::moveBefore(I, &*BB->getFirstInsertionPt());
      else
        I->moveAfter(InsertPoint);
      InsertPoint = I;
    }
    PrintDump("Committed the schedule: block=" << blockName(BB) << ", index=" << BlockIndex
                                               << ", changed=" << Result.OrderChanged << "\n");
    return Result;
  }

private:
  BasicBlock *BB;
  Function *F;
  IGCFunctionExternalRegPressureAnalysis *FRPE;
  IGCLivenessAnalysisRunner *RPE;
  WIAnalysisRunner *WI;
  AAResults *AA;
  VectorShuffleAnalysis *VSA;
  CodeGenContext *CTX;
  RematChainsAnalysis *RCA;
  SchedulingConfig C;
  llvm::raw_ostream *LogStream;
  GenXFunctionGroupAnalysis *FGA;
  unsigned BlockIndex;
  std::unique_ptr<Schedule> InitialSchedule;

  // Helper function to format debug information string
  static std::string formatDebugInfo(int32_t CurrentPressure, int32_t Estimate, const std::string &Type,
                                     const std::string &AddString = "") {
    const int ESTIMATION_NUMBERS_WIDTH = 12;
    const int INFO_WIDTH = 20;
    std::string Info = std::to_string(CurrentPressure) + ", " + std::to_string(Estimate);
    if (Info.size() < ESTIMATION_NUMBERS_WIDTH)
      Info.resize(ESTIMATION_NUMBERS_WIDTH, ' ');
    Info = "(" + Info + ") " + Type + ": ";
    if (Info.size() < INFO_WIDTH)
      Info.resize(INFO_WIDTH, ' ');

    if (!AddString.empty()) {
      Info += AddString;
    }

    return Info;
  }

  // Helper function to get vector shuffle string
  static std::string getVectorShuffleString(Instruction *I, VectorShuffleAnalysis *VSA, RematChainsAnalysis *RCA) {
    auto *DT = VSA->getDestVector(I);
    auto *V2SP = VSA->getVectorToScalarsPattern(I);
    auto *RCP = RCA->getRematChainPattern(I);

    std::string VS_String = "    ";
    if (RCP) {
      VS_String = "REM ";
    } else if (DT && DT->isNoOp()) {
      VS_String = "NOP ";
    } else if (DT && DT->isVectorShuffle()) {
      VS_String = "VS  ";
    } else if (DT && !DT->isVectorShuffle()) {
      VS_String = "SCA ";
    } else if (V2SP) {
      VS_String = "V2S ";
    }

    return VS_String;
  }

  class InstructionNode {
  public:
    InstructionNode(Instruction *I, uint32_t N) : I(I), OriginalPosition(N) {
      MaxWeight = WEIGHT_NOT_SPECIFIED;
      MaxWeightHighRP = WEIGHT_NOT_SPECIFIED;
    }

    InstructionNode(Instruction *I, uint32_t N, int32_t MW, int32_t MWHighRP)
        : I(I), OriginalPosition(N), MaxWeight(MW), MaxWeightHighRP(MWHighRP) {}

    Instruction *I;
    uint32_t OriginalPosition;
    int32_t MaxWeight;
    int32_t MaxWeightHighRP;
    llvm::DenseSet<DepEdge *> Preds;
    llvm::DenseSet<DepEdge *> Succs;
    llvm::SmallSetVector<Instruction *, 8> RealUses;

    void print(llvm::raw_ostream &LogStream) {
      if (IGC_IS_FLAG_ENABLED(DumpCodeScheduling)) {
        const int INFO_WIDTH = 16;
        std::string Info = "#" + std::to_string(OriginalPosition) + ", MW: " + std::to_string(MaxWeight) + " ";
        if (Info.size() < INFO_WIDTH)
          Info.resize(INFO_WIDTH, ' ');
        LogStream << Info;
        I->print(LogStream);
        LogStream << "\n";
      }
    }

    void printSuccessors(llvm::raw_ostream &LogStream) {
      if (IGC_IS_FLAG_ENABLED(DumpCodeScheduling)) {
        if (Succs.size() > 0) {
          LogStream << "Successors: \n";
          for (const auto &Succ : Succs) {
            Succ->print(LogStream);
          }
        }
      }
    }
  };

  class DepEdge {
  public:
    DepEdge(InstructionNode *Src, InstructionNode *Dst, int32_t Weight, bool ForceSubsequent)
        : Src(Src), Dst(Dst), Weight(Weight), WeightHighRP(Weight), ForceSubsequent(ForceSubsequent), Deleted(false) {}

    DepEdge(InstructionNode *Src, InstructionNode *Dst, int32_t Weight, int32_t WeightHighRP, bool ForceSubsequent)
        : Src(Src), Dst(Dst), Weight(Weight), WeightHighRP(WeightHighRP), ForceSubsequent(ForceSubsequent),
          Deleted(false) {}

    InstructionNode *Src;
    InstructionNode *Dst;
    int32_t Weight;
    int32_t WeightHighRP;
    bool ForceSubsequent;
    bool Deleted;

    void print(llvm::raw_ostream &LogStream) {
      if (IGC_IS_FLAG_ENABLED(DumpCodeScheduling)) {
        if (!Deleted) {
          LogStream << "  ";
          Src->print(LogStream);
          LogStream << "  ";
          LogStream << " ->(" << Weight << ")-> ";
          LogStream << "  ";
          Dst->print(LogStream);
          LogStream << "\n";
        }
      }
    }
  };

  // DPAS chain analysis structures for phase-aware scheduling
  struct DPASChainInfo {
    Instruction *Head = nullptr;
    int GroupIdx = -1; // Index into DPASChainGroups, -1 if solo
  };

  struct DPASChainGroup {
    SmallVector<int, 8> ChainIndices; // Indices into DPASChains
    int HeadRPBytes = 0;              // Estimated RP cost to fire all heads (bytes)
    bool AllHeadsScheduled = false;
  };

  // The DepGraph builds in the constructor
  // Then its fields can be used directly
  class DepGraph {
  public:
    InstToNodeMap InstToNode;
    InstNodeList InstNodes;
    DepEdgeList DepEdges;

    // DPAS chain analysis data
    SmallVector<DPASChainInfo, 8> DPASChains;
    SmallVector<DPASChainGroup, 4> DPASChainGroups;
    DenseMap<Instruction *, int> DPASToChainIdx; // Inst → index into DPASChains

    // Instruction of a computation that ends in an extended math instruction
    // -> that math instruction (Stage 4 of the graph build). Null when the
    // block has no extended math or ExtendedMathBatchElements is 0. Shared by
    // the copies of the graph.
    std::shared_ptr<const DenseMap<Instruction *, Instruction *>> ExtendedMathOf;

    Instruction *getExtendedMathOf(Instruction *I) const {
      if (!ExtendedMathOf)
        return nullptr;
      auto It = ExtendedMathOf->find(I);
      return It == ExtendedMathOf->end() ? nullptr : It->second;
    }

    // Mask -> the selects whose conditions it computes. A mask is a compare or
    // an i1 logic instruction of this block whose users are only select
    // conditions, directly or through other masks. Null when the block has no
    // mask or the mask heuristics are off. Shared by the copies of the graph.
    std::shared_ptr<const DenseMap<Instruction *, SmallVector<SelectInst *, 4>>> MaskSelects;

    // First DPAS of a forward pair -> the DPAS that accumulates its result
    // (findDPASForwardPairs). Null when the block has no pair or the pairing
    // is off. Shared by the copies of the graph.
    std::shared_ptr<const DenseMap<Instruction *, Instruction *>> DPASForwardPartner;

    Instruction *getDPASForwardPartner(Instruction *I) const {
      if (!DPASForwardPartner)
        return nullptr;
      auto It = DPASForwardPartner->find(I);
      return It == DPASForwardPartner->end() ? nullptr : It->second;
    }

    // Needed: the DPAS of the block that an instruction depends on, directly or
    // transitively, as bits of Index (Stage 5). Null if the block has no DPAS.
    struct DPASDependencies {
      DenseMap<Instruction *, unsigned> Index;
      DenseMap<Instruction *, BitVector> Needed;
    };
    std::shared_ptr<const DPASDependencies> DPASDeps;

    bool needsUnscheduledDPAS(Instruction *I, const BitVector &Scheduled) const {
      if (!DPASDeps)
        return false;
      auto It = DPASDeps->Needed.find(I);
      return It != DPASDeps->Needed.end() && It->second.test(Scheduled);
    }

    DepGraph() {}

    DepGraph(const DepGraph &) = delete;
    DepGraph &operator=(const DepGraph &) = delete;

    DepGraph(BasicBlock *BB, IGCLivenessAnalysisRunner *RPE, IGCFunctionExternalRegPressureAnalysis *FRPE,
             VectorShuffleAnalysis *VSA, RematChainsAnalysis *RCA, WIAnalysisRunner *WI, CodeGenContext *CTX,
             SchedulingConfig &C, llvm::raw_ostream *LogStream) {
      InstNodes.reserve(BB->size());
      InstToNode.reserve(BB->size());

      // Create InstNodes and InstToNode from BB instructions
      auto N = 0;
      for (auto &I : *BB) {
        if (isa<PHINode>(&I)) {
          continue;
        }

        InstNodes.emplace_back(&I, N++);
        InstToNode[&I] = &InstNodes.back();
      }

      // Precompute DPAS-related info for load ordering improvements
      int MaxDPASPosition = 0;
      DenseMap<Instruction *, int> LoadDPASConsumerCount;

      for (auto &Node : InstNodes) {
        if (isDPAS(Node.I))
          MaxDPASPosition = std::max(MaxDPASPosition, static_cast<int>(Node.OriginalPosition));
      }

      for (auto &Node : InstNodes) {
        if (!is2dBlockRead(Node.I))
          continue;

        DenseSet<Instruction *> DPASConsumers;
        DenseSet<Value *> Visited;
        std::function<void(Value *)> CollectDPASConsumers = [&](Value *V) {
          if (!Visited.insert(V).second)
            return;
          for (auto *U : V->users()) {
            auto *UI = dyn_cast<Instruction>(U);
            if (!UI || UI->getParent() != BB)
              continue;
            if (isDPAS(UI)) {
              DPASConsumers.insert(UI);
            } else {
              auto *DV = VSA->getDestVector(UI);
              if (DV && DV->isVectorShuffle())
                CollectDPASConsumers(DV->getLastIE());
            }
          }
        };
        CollectDPASConsumers(Node.I);
        LoadDPASConsumerCount[Node.I] = static_cast<int>(DPASConsumers.size());
      }

      // Phase-aware scheduling: detect DPAS accumulation chains and group them
      // Step 1: Find chain heads (DPAS with zeroinitializer/undef/non-DPAS first operand)
      for (auto &Node : InstNodes) {
        if (!isDPAS(Node.I))
          continue;

        Value *FirstOp = Node.I->getOperand(DPASAccumulatorOperand);
        auto *FirstOpI = dyn_cast<Instruction>(FirstOp);
        bool IsHead = isa<UndefValue, ConstantAggregateZero>(FirstOp) || !FirstOpI || !isDPAS(FirstOpI) ||
                      FirstOpI->getParent() != BB;

        if (IsHead) {
          int ChainIdx = static_cast<int>(DPASChains.size());
          DPASChains.emplace_back();
          DPASChains.back().Head = Node.I;
          DPASChains.back().GroupIdx = -1;
          DPASToChainIdx[Node.I] = ChainIdx;
        }
      }

      // Step 2: Group chains whose heads share an A or B matrix defined in this
      // block (transitive closure). These are operands 1 and 2 of every DPAS
      // intrinsic. The other operands are the accumulator, the precisions, the
      // systolic depth, the repeat count and the callee, which all heads of one
      // DPAS configuration share. A matrix that lives across the block, such as
      // a loop-invariant one, stays live when the heads are fired together, so
      // it does not link their chains.
      auto SharesMatrix = [BB](Instruction *HeadA, Instruction *HeadB) {
        for (unsigned OpA : {1u, 2u}) {
          auto *Matrix = dyn_cast<Instruction>(HeadA->getOperand(OpA));
          if (!Matrix || Matrix->getParent() != BB)
            continue;
          for (unsigned OpB : {1u, 2u})
            if (HeadB->getOperand(OpB) == Matrix)
              return true;
        }
        return false;
      };
      {
        int NextGroupId = 0;
        for (size_t i = 0; i < DPASChains.size(); i++) {
          for (size_t j = i + 1; j < DPASChains.size(); j++) {
            if (!SharesMatrix(DPASChains[i].Head, DPASChains[j].Head))
              continue;

            int GidI = DPASChains[i].GroupIdx;
            int GidJ = DPASChains[j].GroupIdx;
            if (GidI < 0 && GidJ < 0) {
              int NewGid = NextGroupId++;
              DPASChains[i].GroupIdx = NewGid;
              DPASChains[j].GroupIdx = NewGid;
            } else if (GidI >= 0 && GidJ < 0) {
              DPASChains[j].GroupIdx = GidI;
            } else if (GidJ >= 0 && GidI < 0) {
              DPASChains[i].GroupIdx = GidJ;
            } else if (GidI != GidJ) {
              for (auto &Ch : DPASChains)
                if (Ch.GroupIdx == GidJ)
                  Ch.GroupIdx = GidI;
            }
          }
        }

        // Step 3: Build group structures
        DenseMap<int, int> GroupIdToIdx;
        for (int ci = 0; ci < static_cast<int>(DPASChains.size()); ci++) {
          auto &Chain = DPASChains[ci];
          if (Chain.GroupIdx < 0)
            continue;
          auto It = GroupIdToIdx.find(Chain.GroupIdx);
          if (It == GroupIdToIdx.end()) {
            GroupIdToIdx[Chain.GroupIdx] = static_cast<int>(DPASChainGroups.size());
            DPASChainGroups.emplace_back();
          }
          int GrpIdx = GroupIdToIdx[Chain.GroupIdx];
          DPASChainGroups[GrpIdx].ChainIndices.push_back(ci);
          Chain.GroupIdx = GrpIdx; // Normalize to array index
        }

        // Estimate RP cost to fire all heads in each group
        for (auto &Group : DPASChainGroups) {
          int TotalHeadRP = 0;
          for (int ci : Group.ChainIndices) {
            auto *VT = dyn_cast<IGCLLVM::FixedVectorType>(DPASChains[ci].Head->getType());
            if (VT) {
              int ElemBytes = VT->getElementType()->getPrimitiveSizeInBits() / 8;
              TotalHeadRP += static_cast<int>(VT->getNumElements()) * ElemBytes;
            }
          }
          Group.HeadRPBytes = TotalHeadRP;
        }
      }

      auto addEdge = [&](Instruction *Src, Instruction *Dst, int Weight = WEIGHT_NOT_SPECIFIED,
                         int WeightHighRP = WEIGHT_NOT_SPECIFIED, bool ForceSubsequent = false) {
        IGC_ASSERT(Src && Dst);
        if (Src == Dst) {
          return;
        }
        if (Weight == WEIGHT_NOT_SPECIFIED) {
          Weight = C[Option::DefaultWeight];
        }
        if (WeightHighRP == WEIGHT_NOT_SPECIFIED) {
          WeightHighRP = Weight;
        }
        if (InstToNode.count(Src) && InstToNode.count(Dst)) {
          DepEdges.emplace_back(
              std::make_unique<DepEdge>(InstToNode[Src], InstToNode[Dst], Weight, WeightHighRP, ForceSubsequent));
          InstToNode[Src]->Succs.insert(DepEdges.back().get());
          InstToNode[Dst]->Preds.insert(DepEdges.back().get());
        }
      };

      auto isNoOpSingleElementVectorEE = [&](Instruction *I) -> bool {
        if (auto *EE = dyn_cast<ExtractElementInst>(I)) {
          if (auto *VectorType = dyn_cast<IGCLLVM::FixedVectorType>(EE->getVectorOperand()->getType())) {
            if (VectorType->getNumElements() == 1 && VectorType->getElementType()->isSingleValueType()) {
              return true;
            }
          }
        }
        return false;
      };

      // Maps the 1st, 3rd, ... DPAS of each forwardable accumulation chain of BB
      // to the next DPAS of the chain, which accumulates its result.
      //
      // vISA forms the pairs after register allocation. To pair two DPAS, it
      // must move above the first DPAS every instruction between them that the
      // second DPAS depends on. Register allocation can give such an
      // instruction a source register of the first DPAS, and then the pair is
      // lost. So the scheduler places the second DPAS of a pair directly after
      // the first one.
      auto findDPASForwardPairs = [&]() {
        // Position of each DPAS in its chain. A chain continues only through a
        // DPAS whose result has no other use, so pairs never overlap. Defs
        // precede uses.
        DenseMap<Instruction *, unsigned> ChainPosition;
        DenseMap<Instruction *, Instruction *> Partner;
        for (Instruction &I : *BB) {
          if (!isDPAS(&I))
            continue;
          auto *Accumulator = dyn_cast<Instruction>(I.getOperand(DPASAccumulatorOperand));
          auto It = Accumulator ? ChainPosition.find(Accumulator) : ChainPosition.end();
          bool Continues =
              It != ChainPosition.end() && Accumulator->hasOneUse() && canForwardDPASResult(Accumulator, &I);
          unsigned Position = Continues ? It->second + 1 : 0;
          ChainPosition[&I] = Position;
          if (Position % 2 == 1)
            Partner[Accumulator] = &I;
        }
        return Partner;
      };

      if (C[Option::PairDPASForFwd] && CTX->platform.supportsDpasForward()) {
        auto Pairs = findDPASForwardPairs();
        if (!Pairs.empty())
          DPASForwardPartner = std::make_shared<const DenseMap<Instruction *, Instruction *>>(std::move(Pairs));
      }

      std::vector<Instruction *> UnknownStores;
      std::vector<Instruction *> AllMemoryAccesses;

      // Structures to track non-ssa dependencies of the decomposed loads
      DenseMap<Instruction *, llvm::SmallVector<Instruction *, 32>> Prev2DBlockReadPayloads;
      DenseMap<Instruction *, DenseMap<uint32_t, Instruction *>> Last2DBlockSetAddrPayloadField;

      // Returns the size of the load in bytes for simple cases (vector of
      // single value type)
      // TODO handle more complex cases
      auto getLoadSize = [&](GenIntrinsicInst *Intr) -> uint32_t {
        auto VectorType = dyn_cast<IGCLLVM::FixedVectorType>(Intr->getType());
        if (!VectorType)
          return 0;
        auto ElemType = VectorType->getElementType();
        if (!ElemType->isSingleValueType())
          return 0;
        uint32_t ElemSize = ElemType->getPrimitiveSizeInBits() / 8;
        uint32_t NumElements = VectorType->getNumElements();
        return NumElements * ElemSize;
      };

      auto getSSAEdgeWeight = [&](Instruction *Src, Instruction *Dst, bool HighRP = false) {
        if (IsExtendedMathInstruction(Src)) {
          return C[Option::WeightExtendedMathDstDep];
        }
        if (GenIntrinsicInst *Intr = dyn_cast<GenIntrinsicInst>(Src)) {
          if (isDPAS(Src)) {
            return HighRP ? C[Option::WeightDPASDstDepHighRP] : C[Option::WeightDPASDstDep];
          }
          switch (Intr->getIntrinsicID()) {
          case GenISAIntrinsic::GenISA_LSC2DBlockRead:
          case GenISAIntrinsic::GenISA_LSC2DBlockReadAddrPayload: {
            int AdditionalWeight =
                C[Option::LoadSizeAdditionalWeight] * C[Option::LoadSizeWeightFactor] * getLoadSize(Intr);
            int BaseWeight = (HighRP ? C[Option::Weight2dBlockReadDstDepHighRP] : C[Option::Weight2dBlockReadDstDep]) +
                             AdditionalWeight;

            // Loads feeding earlier DPASes get higher weight.
            // No-op VS chains are already resolved by the caller (Dst is
            // the DPAS, not the shuffle), so this covers both direct and
            // no-op-VS-mediated load -> DPAS edges.
            if (!HighRP && C[Option::WeightLoadDPASPositionBonus] > 0 && Dst && isDPAS(Dst)) {
              auto It = InstToNode.find(Dst);
              if (It != InstToNode.end()) {
                int PositionBonus = std::max(0, MaxDPASPosition - static_cast<int>(It->second->OriginalPosition));
                BaseWeight += PositionBonus * C[Option::WeightLoadDPASPositionBonus];
              }
            }

            // Shared loads (feeding multiple DPASes) get additional weight
            if (C[Option::WeightSharedLoadBonus] > 0) {
              auto It = LoadDPASConsumerCount.find(Src);
              if (It != LoadDPASConsumerCount.end() && It->second > 1)
                BaseWeight += C[Option::WeightSharedLoadBonus];
            }

            return BaseWeight;
          }
          case GenISAIntrinsic::GenISA_WaveAll:
            return HighRP ? C[Option::WeightWaveAllDstDepHighRP] : C[Option::WeightWaveAllDstDep];
          default:
            break;
          }
        }
        if (Src->mayReadFromMemory()) {
          return C[Option::WeightUnknownMemoryReadDstDep];
        }
        return C[Option::DefaultWeight];
      };

      // Stage 1. Creating the dependencies
      for (auto &I : *BB) {
        if (isa<PHINode>(&I)) {
          continue;
        }

        // 1.1. Tracking the SSA dependencies
        for (auto &Op : I.operands()) {
          if (Instruction *OpI = dyn_cast<Instruction>(Op)) {
            auto *Src = OpI;
            auto *Dst = &I;

            int Weight = getSSAEdgeWeight(Src, Dst, false);
            int WeightHighRP = getSSAEdgeWeight(Src, Dst, true);
            bool ForceSubsequent = false;

            // Place Noop instructions right after the source
            // Look through them to find the latency of the real source
            if (isNoOpInst(Src, CTX)) {
              if (Src->getNumOperands() == 1) {
                if (Instruction *SrcOp = dyn_cast<Instruction>(Src->getOperand(0))) {
                  Weight = getSSAEdgeWeight(SrcOp, Dst, false);
                  WeightHighRP = getSSAEdgeWeight(SrcOp, Dst, true);
                }
              }
            }

            DestVector *SrcDV = VSA->getDestVector(Src);
            if (SrcDV && (Src == cast<Instruction>(SrcDV->getLastIE()))) {
              // Edge from the last IE of the vector shuffle to the real user
              if (SrcDV->isNoOp()) {
                // Use weight from the source vec instruction
                Instruction *SourceVecInstruction = dyn_cast<Instruction>(SrcDV->getSourceVec());
                Weight = SourceVecInstruction == nullptr ? 0 : getSSAEdgeWeight(SourceVecInstruction, Dst, false);
                WeightHighRP = SourceVecInstruction == nullptr ? 0 : getSSAEdgeWeight(SourceVecInstruction, Dst, true);
              } else {
                // Use the default weight for the vector shuffle
                Weight = C[Option::WeightUnknownVectorShuffleDstDep];
                WeightHighRP = C[Option::WeightUnknownVectorShuffleDstDep];
              }
            }

            RematChainPattern *RCP = RCA->getRematChainPattern(Src);
            if (RCP) {
              if (RCP->isRematInst(Dst) || (RCP->getRematTargetInst() == Dst)) {
                ForceSubsequent = true;
              }
            }

            // Edge from some instruction TO the no-op or vector shuffle
            // Weight is 0 and it makes sense to place it right after the source

            // Note: for the case of transforming vector shuffle the transforming movs should not always
            // follow the source (which is usually a block load). Proper handling of this case is
            // unsupported, for now we'l always place it right away. The induces register pressure should be
            // tracked by the RegisterPressureTracker correctly.

            DestVector *DstDV = VSA->getDestVector(Dst);
            VectorToScalarsPattern *V2SP = VSA->getVectorToScalarsPattern(Dst);
            if (IGCLLVM::isDebugOrPseudoInst(*Dst) || Dst->isLifetimeStartOrEnd() || isNoOpInst(Dst, CTX) ||
                (DstDV && (DstDV->isNoOp())) || (DstDV && (DstDV->isVectorShuffle()) && !DstDV->isNoOp()) ||
                (DstDV && !DstDV->isVectorShuffle()) || V2SP || isNoOpSingleElementVectorEE(Dst)) {
              Weight = 0;
              WeightHighRP = 0;
              ForceSubsequent = true;
            }

            // The second DPAS of a forward pair follows the first one when the
            // first one is its last operand to be scheduled. The second DPAS
            // replaces the accumulator, so this adds no register pressure.
            if (getDPASForwardPartner(Src) == Dst) {
              ForceSubsequent = true;
            }

            addEdge(OpI, &I, Weight, WeightHighRP, ForceSubsequent);
          }
        }

        // 1.2. Tracking the non-SSA dependencies: decomposed loads, memory dependencies and so on

        // For now it's not needed to track if the memory can alias, we don't use AliasAnalysis
        // We just don't move loads across stores and don't change the order of the stores.

        // The mechanism for that is adding "fake" edges:
        // - from any memory access to the unknown store
        // - from the unknown store to any memory access

        // Unknown stores: some of the instructions, like GenISA_LSC2DBlockSetAddrPayloadField are marked as
        // stores in order to be handled by LLVM passes conservatively, but they are essentially not stores, we
        // know we can move them. We only restrict moving around of the "unknown" stores.

        bool isUnknownStore =
            I.mayWriteToMemory(); // first set the flag then it may be revoked if moving of the store is safe
        bool isPrefetch = false;

        if (GenIntrinsicInst *Intr = dyn_cast<GenIntrinsicInst>(&I)) {
          switch (Intr->getIntrinsicID()) {

          case GenISAIntrinsic::GenISA_LSC2DBlockSetAddrPayloadField: {
            Instruction *Payload = cast<Instruction>(Intr->getOperand(0));
            uint32_t Field = cast<ConstantInt>(Intr->getOperand(1))->getZExtValue();
            Last2DBlockSetAddrPayloadField[Payload][Field] = &I;
            // Every 2DBlockSetAddrPayloadField depends on the previous 2DBlockReads with the same payload
            for (auto &PrevBlockRead : Prev2DBlockReadPayloads[Payload]) {
              addEdge(PrevBlockRead, &I, C[Option::Weight2dBlockReadSrcDep], C[Option::Weight2dBlockReadSrcDep]);
            }
            isUnknownStore = false;
            break;
          }

          case GenISAIntrinsic::GenISA_LSC2DBlockPrefetch:
            isPrefetch = true;
            isUnknownStore = false;
            break;

          case GenISAIntrinsic::GenISA_LSC2DBlockPrefetchAddrPayload:
            isPrefetch = true;
            // -- no break intentionally --
          case GenISAIntrinsic::GenISA_LSC2DBlockReadAddrPayload: {
            Instruction *Payload = cast<Instruction>(Intr->getOperand(0));
            // Every 2dBlockReadPayload depends on all the previous SetAddrPayloadField for every payload
            // field number
            for (auto &Field : Last2DBlockSetAddrPayloadField[Payload]) {
              addEdge(Field.second, &I, C[Option::Weight2dBlockSetPayloadFieldDstDep],
                      C[Option::Weight2dBlockSetPayloadFieldDstDep]);
            }
            Prev2DBlockReadPayloads[Payload].push_back(&I);
            isUnknownStore = false;
            break;
          }

          case GenISAIntrinsic::GenISA_LSC2DBlockRead:
          case GenISAIntrinsic::GenISA_LSC2DBlockCreateAddrPayload: {
            isUnknownStore = false;
            break;
          }

          case GenISAIntrinsic::GenISA_WaveAll:
          case GenISAIntrinsic::GenISA_ftobf:
            isUnknownStore = false;
            break;

          default:
            break;
          }
        }

        if (isDPAS(&I)) {
          isUnknownStore = false;
        }

        if (isUnknownStore || isPrefetch) {
          if (isUnknownStore) {
            PrintDumpLevel(VerbosityLevel::High, "Unknown store:\n");
          } else {
            PrintDumpLevel(VerbosityLevel::High, "Prefetch:\n");
          }
          PrintInstructionDumpLevel(VerbosityLevel::High, &I);

          UnknownStores.push_back(&I);

          // Every unknown store depends on all the memory accesses
          // We also assume the same for the prefetch in order to preserve its place
          for (auto &MemAccess : AllMemoryAccesses) {
            if (isDPAS(MemAccess) && isPrefetch) {
              // Don't add the edge from the DPAS to the prefetch, prefetch benefits from being
              // executed earlier
              continue;
            }
            addEdge(MemAccess, &I, 0, 0);
          }
        }

        Instruction *Terminator = BB->getTerminator();

        // Terminator "depends" on all the instructions - they need to
        // be placed before
        if ((&I != Terminator) && (!isPrefetch)) {
          addEdge(&I, Terminator, C[Option::AddWeightToTerminatorEdge] ? getSSAEdgeWeight(&I, Terminator, false) : 0,
                  C[Option::AddWeightToTerminatorEdge] ? getSSAEdgeWeight(&I, Terminator, true) : 0);
        }

        if (isPrefetch) {
          // Prefetch should be placed before terminator and in advance, so use its weight
          addEdge(&I, Terminator, C[Option::WeightPrefetch], C[Option::WeightPrefetch]);

          // And for now we preserve the position of the prefetch, so let's say it depends on all the known
          // memory accesses
          for (auto &MemAccess : AllMemoryAccesses) {
            addEdge(MemAccess, &I, C[Option::WeightPrefetch], C[Option::WeightPrefetch]);
          }
        }

        if (I.mayReadOrWriteMemory() && !isPrefetch) {
          // Every memory access depends on all the unknown stores
          // Can be further relaxed with checking alias information
          for (auto &UnknownStore : UnknownStores) {
            addEdge(UnknownStore, &I, 0, 0);
          }

          AllMemoryAccesses.push_back(&I);
        }
      }

      PrintDumpLevel(VerbosityLevel::Medium, "Total nodes: " << InstNodes.size() << "\n");
      PrintDumpLevel(VerbosityLevel::Medium, "Total edges: " << DepEdges.size() << "\n");

      // Stage 2. Calculating MaxWeight for every node
      // iterate over the nodes in the backward order
      for (auto &Node : llvm::reverse(InstNodes)) {
        if (Node.Succs.empty()) {
          Node.MaxWeight = 0;
          Node.MaxWeightHighRP = 0;
        } else {
          int32_t MW = 0;
          int32_t MWHighRP = 0;
          for (const auto &Succ : Node.Succs) {
            MW = std::max(MW, Succ->Weight + Succ->Dst->MaxWeight);
            MWHighRP = std::max(MWHighRP, Succ->WeightHighRP + Succ->Dst->MaxWeightHighRP);
          }
          Node.MaxWeight = MW;
          Node.MaxWeightHighRP = MWHighRP;
        }
      }

      // Stage 3. Masks and the selects they compute conditions for. Every user
      // comes after its operands in the block, so the backward order visits
      // the users of a value first.
      if (C[Option::DeferMasksUntilSelectReady] || C[Option::LimitOpenMasks]) {
        auto Masks = std::make_shared<DenseMap<Instruction *, SmallVector<SelectInst *, 4>>>();
        for (auto &Node : llvm::reverse(InstNodes)) {
          Instruction *I = Node.I;
          if (!I->getType()->isIntegerTy(1) || !isa<CmpInst, BinaryOperator, SelectInst>(I))
            continue;
          SmallVector<SelectInst *, 4> Selects;
          bool IsMask = true;
          for (User *U : I->users()) {
            auto *UI = cast<Instruction>(U);
            auto *SI = dyn_cast<SelectInst>(UI);
            if (UI->getParent() != BB) {
              IsMask = false;
            } else if (SI && SI->getCondition() == I && !SI->getType()->isIntegerTy(1)) {
              Selects.push_back(SI);
            } else if (auto It = Masks->find(UI); It != Masks->end()) {
              Selects.append(It->second.begin(), It->second.end());
            } else {
              IsMask = false;
            }
            if (!IsMask)
              break;
          }
          if (!IsMask || Selects.empty())
            continue;
          llvm::sort(Selects);
          Selects.erase(std::unique(Selects.begin(), Selects.end()), Selects.end());
          (*Masks)[I] = std::move(Selects);
        }
        if (!Masks->empty())
          MaskSelects = std::move(Masks);
      }

      // Stage 4. Computations of extended math operands, for
      // ExtendedMathBatchElements. The math pipe issues extended math
      // instructions (exp, log, sqrt, sin, cos, pow, div) at a lower rate than
      // the float and int pipes. When the block computes math(f(g(x))) for
      // several independent x, the instructions of one level have the same
      // MaxWeight, so MaxWeight scheduling places the computations level by
      // level: every g, then every f, then every math instruction. vISA then
      // has no independent instruction to issue between the math
      // instructions, and each of them waits for the math pipe.
      //
      // Maps every instruction of such a computation to its math instruction:
      // the math instruction itself, and each instruction of the block that
      // computes one of its operands, directly or through others of the
      // computation, has no other use, and is a binary, unary or cast
      // operation. Defs precede uses, so a math instruction that feeds another
      // one is already mapped to itself and ends the walk.
      if (C[Option::ExtendedMathBatchElements] > 0) {
        auto MathOf = std::make_shared<DenseMap<Instruction *, Instruction *>>();
        for (auto &Node : InstNodes) {
          if (!IsExtendedMathInstruction(Node.I))
            continue;
          (*MathOf)[Node.I] = Node.I;
          SmallVector<Instruction *, 8> Worklist{Node.I};
          while (!Worklist.empty()) {
            Instruction *UserI = Worklist.pop_back_val();
            for (Value *Op : UserI->operands()) {
              auto *OpI = dyn_cast<Instruction>(Op);
              if (!OpI || OpI->getParent() != BB || !OpI->hasOneUse() || MathOf->count(OpI) ||
                  !isa<BinaryOperator, UnaryOperator, CastInst>(OpI))
                continue;
              (*MathOf)[OpI] = Node.I;
              Worklist.push_back(OpI);
            }
          }
        }
        if (!MathOf->empty())
          ExtendedMathOf = std::move(MathOf);
      }

      // Stage 5. DPAS dependencies. Defs precede uses in the block, so one pass
      // is enough.
      if (C[Option::DeferValuesWaitingForDPASHighRP]) {
        auto Deps = std::make_shared<DPASDependencies>();
        for (auto &Node : InstNodes) {
          if (isDPAS(Node.I)) {
            unsigned Index = Deps->Index.size();
            Deps->Index[Node.I] = Index;
          }
        }
        const unsigned NumDPAS = Deps->Index.size();
        for (auto &Node : InstNodes) {
          BitVector Needed(NumDPAS);
          for (Value *Op : Node.I->operands()) {
            auto *OpI = dyn_cast<Instruction>(Op);
            if (!OpI || OpI->getParent() != BB)
              continue;
            if (auto It = Deps->Needed.find(OpI); It != Deps->Needed.end())
              Needed |= It->second;
            if (auto It = Deps->Index.find(OpI); It != Deps->Index.end())
              Needed.set(It->second);
          }
          if (Needed.any())
            Deps->Needed[Node.I] = std::move(Needed);
        }
        if (NumDPAS > 0)
          DPASDeps = std::move(Deps);
      }

      if (IGC_GET_FLAG_VALUE(CodeSchedulingDumpLevel) >= VerbosityLevel::High) {
        PrintDumpLevel(VerbosityLevel::High, "Dependency graph dump:\n");
        this->print(*LogStream);
      }
    }

    void print(llvm::raw_ostream &LogStream) {
      if (IGC_IS_FLAG_ENABLED(DumpCodeScheduling)) {
        for (auto &Node : InstNodes) {
          Node.print(LogStream);
          Node.printSuccessors(LogStream);
          LogStream << "\n";
        }
      }
    }
  };

  // The Schedule class represents a candidate schedule for the instructions in a basic block.
  // It is copyable.
  // Function "scheduleNextInstruction" selects the next instruction to schedule based on the current state of the
  // schedule. It may return the old Schedule (before adding this instruction) that can be used as a checkpoint for
  // backtracking.

  class Schedule {
    enum class ReadyDecisionKind {
      Immediate,
      ImmediateOverride,
      MaxWeight,
      RegisterPressure,
    };

  public:
    Schedule(BasicBlock *BB, IGCLivenessAnalysisRunner *RPE, IGCFunctionExternalRegPressureAnalysis *FRPE,
             VectorShuffleAnalysis *VSA, RematChainsAnalysis *RCA, WIAnalysisRunner *WI, CodeGenContext *CTX,
             SchedulingConfig *C, llvm::raw_ostream *LogStream, GenXFunctionGroupAnalysis *FGA)
        : BB(BB), C(*C), CTX(CTX), VSA(VSA), RCA(RCA), LogStream(LogStream),
          G(DepGraph(BB, RPE, FRPE, VSA, RCA, WI, CTX, *C, LogStream)),
          RT(RegisterPressureTracker(BB, RPE, FRPE, VSA, RCA, WI, CTX, C, LogStream, FGA)) {
      // init ready list
      for (auto &Node : G.InstNodes) {
        if (Node.Preds.empty()) {
          ReadyList.push_back(&Node);
        }
      }

      if (G.DPASDeps)
        ScheduledDPAS.resize(G.DPASDeps->Index.size());

      if (G.MaskSelects) {
        PrintDump("Masks: " << G.MaskSelects->size() << ", open mask limit: " << getOpenMaskLimit(true)
                            << ", below high register pressure: " << getOpenMaskLimit(false) << "\n");
      }

      IGC_ASSERT(this->VSA->getDestVector(BB->getTerminator()) == nullptr);
    }

    Schedule &operator=(const Schedule &) = delete;
    ~Schedule() = default;

    // Copy constructor for Schedule
    Schedule(const Schedule &S)
        : LogStream(S.LogStream), RT(S.RT), // RT is copyable
          BB(S.BB), C(S.C), CTX(S.CTX), VSA(S.VSA), RCA(S.RCA), Handicapped(S.Handicapped), GreedyRP(S.GreedyRP),
          GreedyMW(S.GreedyMW), RegpressureWasCritical(S.RegpressureWasCritical),
          AllInstructionsScheduledByRP(S.AllInstructionsScheduledByRP), MaxRegpressure(S.MaxRegpressure),
          RefLiveIntervals(S.RefLiveIntervals), ScheduledInstructions(S.ScheduledInstructions),
          ScheduledDPAS(S.ScheduledDPAS), NotWaitingForDPAS(S.NotWaitingForDPAS), ActiveLargeLoad(S.ActiveLargeLoad),
          MWDecisions(S.MWDecisions), RPDecisions(S.RPDecisions),
          ImmediateOverrideDecisions(S.ImmediateOverrideDecisions), OpenMasks(S.OpenMasks),
          StartedExtendedMath(S.StartedExtendedMath), StartedExtendedMathElements(S.StartedExtendedMathElements) {
      G.InstNodes.reserve(S.G.InstNodes.size());
      G.DepEdges.reserve(S.G.DepEdges.size());

      // Deep clone G and remap the nodes
      llvm::DenseMap<const InstructionNode *, InstructionNode *> NodeMap;
      for (auto &Node : S.G.InstNodes) {
        G.InstNodes.emplace_back(Node.I, Node.OriginalPosition, Node.MaxWeight, Node.MaxWeightHighRP);
        G.InstToNode[Node.I] = &G.InstNodes.back();
        NodeMap[&Node] = &G.InstNodes.back();
      }

      for (auto &Edge : S.G.DepEdges) {
        if (Edge->Deleted) {
          continue;
        }
        G.DepEdges.emplace_back(std::make_unique<DepEdge>(NodeMap[Edge->Src], NodeMap[Edge->Dst], Edge->Weight,
                                                          Edge->WeightHighRP, Edge->ForceSubsequent));
        NodeMap[Edge->Src]->Succs.insert(G.DepEdges.back().get());
        NodeMap[Edge->Dst]->Preds.insert(G.DepEdges.back().get());
      }

      for (InstructionNode *Node : S.ReadyList) {
        ReadyList.push_back(NodeMap[Node]);
      }

      for (InstructionNode *Node : S.ImmediateReadyList) {
        ImmediateReadyList.push_back(NodeMap[Node]);
      }

      for (InstructionNode *Node : S.ScheduledList) {
        ScheduledList.push_back(NodeMap[Node]);
      }

      // Copy chain analysis data (references Instruction* which is stable across copies)
      G.DPASChains = S.G.DPASChains;
      G.DPASChainGroups = S.G.DPASChainGroups;
      G.DPASToChainIdx = S.G.DPASToChainIdx;
      G.ExtendedMathOf = S.G.ExtendedMathOf;
      G.MaskSelects = S.G.MaskSelects;
      G.DPASForwardPartner = S.G.DPASForwardPartner;
      G.DPASDeps = S.G.DPASDeps;

      IGC_ASSERT(VSA->getDestVector(BB->getTerminator()) == nullptr);
    }

    // Schedule next instruction and maybe return the previous checkpoint
    std::unique_ptr<Schedule> scheduleNextInstruction(bool SaveCheckpoint = true) {
      std::unique_ptr<Schedule> Checkpoint = nullptr;

      auto ChosenNode = chooseReadyInstruction();

      InstructionNode *Node = std::get<0>(ChosenNode);
      bool CanClone = std::get<1>(ChosenNode);
      ReadyDecisionKind DecisionKind = std::get<2>(ChosenNode);
      if (SaveCheckpoint && CanClone) {
        bool NeedToClone = needToClone(Node, !GreedyMW);
        if (NeedToClone) {
          Checkpoint = std::make_unique<Schedule>(*this);
          Checkpoint->addHandicapped(Node->I, RT.getCurrentPressure());
        }
      }

      switch (DecisionKind) {
      case ReadyDecisionKind::Immediate:
        break;
      case ReadyDecisionKind::ImmediateOverride:
        ImmediateOverrideDecisions++;
        break;
      case ReadyDecisionKind::MaxWeight:
        MWDecisions++;
        AllInstructionsScheduledByRP = false;
        break;
      case ReadyDecisionKind::RegisterPressure:
        RPDecisions++;
        break;
      }

      ImmediateReadyList.erase(std::remove(ImmediateReadyList.begin(), ImmediateReadyList.end(), Node),
                               ImmediateReadyList.end());
      ReadyList.erase(std::remove(ReadyList.begin(), ReadyList.end(), Node), ReadyList.end());
      Handicapped.erase(Node->I);

      ScheduledList.push_back(Node);
      ScheduledInstructions.insert(Node->I);
      if (G.DPASDeps) {
        auto It = G.DPASDeps->Index.find(Node->I);
        if (It != G.DPASDeps->Index.end())
          ScheduledDPAS.set(It->second);
      }
      if (G.MaskSelects)
        updateOpenMasks(Node->I);
      if (G.ExtendedMathOf)
        updateStartedExtendedMath(Node->I);
      RT.update(Node->I);
      MaxRegpressure = std::max(MaxRegpressure, RT.getCurrentPressure());
      if (RT.isRegpressureCritical()) {
        RegpressureWasCritical = true;
      }

      // Track large loads to limit the number of large loads in flight
      if (C[Option::LimitActiveLargeLoads] > 0 && is2dBlockRead(Node->I)) {
        int ThresholdBytes = C[Option::LimitActiveLargeLoads] * 4; // i32 element size in bytes
        if (getLoadSizeInBytes(Node->I) >= ThresholdBytes) {
          ActiveLargeLoad = Node->I;
        }
      }

      std::vector<DepEdge *> ToErase;
      for (const auto &Succ : Node->Succs) {
        Succ->Deleted = true;
        Succ->Dst->Preds.erase(Succ);
        if (Succ->Dst->Preds.empty()) {
          if (Succ->ForceSubsequent) {
            ImmediateReadyList.push_back(Succ->Dst);
          } else {
            ReadyList.push_back(Succ->Dst);
          }
        }
      }

      return Checkpoint;
    }

    bool isComplete() const { return ScheduledList.size() == G.InstNodes.size(); }

    bool canHaveSpills() { return RT.isRegpressureCritical(); }

    bool canEverHaveSpills() { return RegpressureWasCritical; }

    int32_t getMaxRegpressure() { return MaxRegpressure; }

    uint64_t getMWDecisions() const { return MWDecisions; }

    uint64_t getRPDecisions() const { return RPDecisions; }

    uint64_t getImmediateOverrideDecisions() const { return ImmediateOverrideDecisions; }

    unsigned getDPASForwardPairs() const {
      return G.DPASForwardPartner ? static_cast<unsigned>(G.DPASForwardPartner->size()) : 0;
    }

    // The forward pairs whose second DPAS is scheduled directly after the first one.
    unsigned getAdjacentDPASForwardPairs() const {
      unsigned Adjacent = 0;
      for (size_t Idx = 1; Idx < ScheduledList.size(); ++Idx)
        Adjacent += G.getDPASForwardPartner(ScheduledList[Idx - 1]->I) == ScheduledList[Idx]->I;
      return Adjacent;
    }

    llvm::SmallVector<Instruction *, 32> getInstructionOrder() const {
      IGC_ASSERT_MESSAGE(isComplete(), "Cannot export an incomplete schedule");
      llvm::SmallVector<Instruction *, 32> Order;
      Order.reserve(ScheduledList.size());
      for (InstructionNode *Node : ScheduledList)
        Order.push_back(Node->I);
      return Order;
    }

    bool isEqualGreedyRP() { return GreedyRP || AllInstructionsScheduledByRP; }

    void setGreedyRP(bool Greedy) { GreedyRP = Greedy; }

    void setGreedyMW(bool Greedy) { GreedyMW = Greedy; }

    void addHandicapped(Instruction *I, int RP) { Handicapped[I] = RP; }

    void setRefLiveIntervals(const DenseMap<Instruction *, int32_t> &Intervals) { RefLiveIntervals = Intervals; }

    void print() {
      if (IGC_IS_FLAG_ENABLED(DumpCodeScheduling)) {
        for (auto &Node : ScheduledList) {
          Node->print(*LogStream);
          Node->printSuccessors(*LogStream);
        }
      }
    }

    DenseMap<Instruction *, int32_t> getMaxLiveIntervals() {
      DenseMap<Instruction *, int32_t> NewPositions;
      int32_t CurrentPos = 0;
      for (auto &Node : ScheduledList) {
        NewPositions[Node->I] = CurrentPos;

        if (isa<InsertElementInst, ExtractElementInst>(Node->I)) {
          continue;
        }
        if (isNoOpInst(Node->I, CTX)) {
          continue;
        }
        if (isDbgIntrinsic(Node->I)) {
          continue;
        }

        CurrentPos++;
      }

      DenseMap<Instruction *, int32_t> MaxLiveIntervals;
      for (auto &Node : ScheduledList) {
        for (auto *U : RT.getRealUses(Node->I)) {
          Instruction *UI = dyn_cast<Instruction>(U);
          if (!UI) {
            continue;
          }
          if (UI->getParent() != BB) {
            continue;
          }
          InstructionNode *UNode = G.InstToNode[UI];
          if (!UNode) {
            continue;
          }
          int32_t NewLiveInterval = NewPositions[UI] - NewPositions[Node->I];
          MaxLiveIntervals[Node->I] = std::max(MaxLiveIntervals[Node->I], NewLiveInterval);
        }
      }

      return MaxLiveIntervals;
    }

  private:
    llvm::raw_ostream *LogStream;
    DepGraph G;
    RegisterPressureTracker RT;
    BasicBlock *BB;
    SchedulingConfig &C;
    VectorShuffleAnalysis *VSA;
    RematChainsAnalysis *RCA;
    CodeGenContext *CTX;

    InstNodePtrList ScheduledList;
    InstNodePtrList ReadyList;
    InstNodePtrList ImmediateReadyList; // Immediate ready list is a list of ready instruction that should be
                                        // scheduled immediately Not the list of constant values.

    llvm::DenseMap<Instruction *, int>
        Handicapped; // Handicapped instructions that should be scheduled as late as possible

    bool GreedyRP = false;
    bool GreedyMW = false;
    bool RegpressureWasCritical = false;
    bool AllInstructionsScheduledByRP = true;
    int32_t MaxRegpressure = 0;

    DenseMap<Instruction *, int32_t> RefLiveIntervals;

    // Phase-aware scheduling state
    DenseSet<Instruction *> ScheduledInstructions;
    // Bit i is set when the DPAS with G.DPASDeps->Index i is scheduled.
    BitVector ScheduledDPAS;
    // Never cleared: scheduling a DPAS can end a wait but not start one.
    DenseSet<Instruction *> NotWaitingForDPAS;
    Instruction *ActiveLargeLoad = nullptr;
    uint64_t MWDecisions = 0;
    uint64_t RPDecisions = 0;
    uint64_t ImmediateOverrideDecisions = 0;

    // Scheduled masks (G.MaskSelects) with a user that is not scheduled and
    // does not fold them. Each of them holds a flag register.
    DenseSet<Instruction *> OpenMasks;

    // The batch of ExtendedMathBatchElements. StartedExtendedMath holds the
    // math instructions whose computation has started but that are not
    // scheduled yet. StartedExtendedMathElements counts the vector elements of
    // the math results of the computations started since the batch began; a
    // scalar is one element. The batch is full once this cumulative count
    // reaches ExtendedMathBatchElements while any math instruction remains
    // pending.
    SmallVector<Instruction *, 16> StartedExtendedMath;
    int32_t StartedExtendedMathElements = 0;

    // LimitOpenMasks: number of open masks from which the instructions that
    // complete their users come first. 0 is no limit. Every open mask holds a
    // flag register, and vISA overlaps the compare chains of the other masks
    // only on the free ones. Completing a mask early moves its select up,
    // which raises the register pressure, so the tighter LimitOpenMasksAtLowRP
    // applies only while the pressure is not high.
    int getOpenMaskLimit(bool RegpressureHigh) const {
      if (!C[Option::LimitOpenMasks])
        return 0;
      // A SIMD32 mask takes two 16-bit flag registers.
      int MaskFlags = static_cast<int>(CTX->platform.getNumFlagRegisters()) / (RT.getSIMD() == 32 ? 2 : 1);
      int Limit = std::max(1, MaskFlags - C[Option::LimitOpenMasksFreeFlags]);
      if (!RegpressureHigh && C[Option::LimitOpenMasksAtLowRP] > 0)
        Limit = std::min(Limit, C[Option::LimitOpenMasksAtLowRP]);
      return Limit;
    }

    // An instruction of this block that is not placed yet. PHIs are not
    // scheduled.
    bool isUnscheduled(Value *V) {
      auto *I = dyn_cast<Instruction>(V);
      return I && I->getParent() == BB && !isa<PHINode>(I) && !ScheduledInstructions.count(I);
    }

    void updateOpenMasks(Instruction *I) {
      for (Value *Op : I->operands()) {
        auto *OpI = dyn_cast<Instruction>(Op);
        if (OpI && OpenMasks.count(OpI) && llvm::all_of(OpI->users(), [&](User *U) {
              return isFoldedCompareUse(OpI, U) || ScheduledInstructions.count(cast<Instruction>(U));
            }))
          OpenMasks.erase(OpI);
      }
      if (G.MaskSelects->count(I) && holdsFlagRegister(I))
        OpenMasks.insert(I);
    }

    void updateStartedExtendedMath(Instruction *I) {
      Instruction *Math = G.getExtendedMathOf(I);
      if (!Math)
        return;
      auto It = llvm::find(StartedExtendedMath, Math);
      if (Math == I) {
        if (It != StartedExtendedMath.end())
          StartedExtendedMath.erase(It);
        if (StartedExtendedMath.empty()) {
          StartedExtendedMathElements = 0;
        }
      } else if (It == StartedExtendedMath.end()) {
        StartedExtendedMath.push_back(Math);
        auto *VT = dyn_cast<IGCLLVM::FixedVectorType>(Math->getType());
        StartedExtendedMathElements += VT ? static_cast<int32_t>(VT->getNumElements()) : 1;
      }
    }

    // Helper: compute load's register footprint in bytes
    int getLoadSizeInBytes(Instruction *I) const {
      auto *VT = dyn_cast<IGCLLVM::FixedVectorType>(I->getType());
      if (!VT)
        return 0;
      int NumElements = static_cast<int>(VT->getNumElements());
      int ElemBytes = VT->getElementType()->getPrimitiveSizeInBits() / 8;
      int SIMDMultiplier = (RT.getSIMD() == 32) ? 2 : 1;
      return NumElements * ElemBytes * SIMDMultiplier;
    }

    // Returns the chosen instruction and if it's possible to clone the schedule
    std::tuple<InstructionNode *, bool, ReadyDecisionKind> chooseReadyInstruction() {
      auto getLowestRegpressureNodes = [&](InstNodePtrList &Nodes) -> InstNodePtrList & {
        IGC_ASSERT(Nodes.size() > 0);
        if (Nodes.size() == 1) {
          return Nodes;
        }
        // Sort in ascending order using RT->estimate(Node->I) as a key
        std::sort(Nodes.begin(), Nodes.end(),
                  [&](InstructionNode *A, InstructionNode *B) { return RT.estimate(A->I) < RT.estimate(B->I); });
        int32_t LowestRP = RT.estimate(Nodes.front()->I);
        InstNodePtrList LowestRPNodes;
        if (C[Option::AllowLargerRPWindowRPThreshold] > 0 &&
            LowestRP >= static_cast<int32_t>(C[Option::AllowLargerRPWindowRPThreshold])) {
          // If the lowest RP is larger than the threshold, we can allow larger RP window
          LowestRP += static_cast<int32_t>(C[Option::AllowLargerRPWindowSize]);
        }
        for (InstructionNode *Node : Nodes) {
          if (RT.estimate(Node->I) <= LowestRP) {
            LowestRPNodes.push_back(Node);
          } else {
            break;
          }
        }
        Nodes = std::move(LowestRPNodes);
        return Nodes;
      };

      auto getMaxWeightNodes = [&](InstNodePtrList &Nodes, bool UseHighRPWeight = false) -> InstNodePtrList & {
        IGC_ASSERT(Nodes.size() > 0);
        if (Nodes.size() == 1) {
          return Nodes;
        }
        // Sort in descending order of MaxWeight
        std::sort(Nodes.begin(), Nodes.end(), [&](InstructionNode *A, InstructionNode *B) {
          return UseHighRPWeight ? A->MaxWeightHighRP > B->MaxWeightHighRP : A->MaxWeight > B->MaxWeight;
        });
        auto MaxWeight = UseHighRPWeight ? Nodes.front()->MaxWeightHighRP : Nodes.front()->MaxWeight;
        InstNodePtrList MaxWeightNodes;
        for (InstructionNode *Node : Nodes) {
          if (UseHighRPWeight ? Node->MaxWeightHighRP == MaxWeight : Node->MaxWeight == MaxWeight) {
            MaxWeightNodes.push_back(Node);
          } else {
            break;
          }
        }
        Nodes = std::move(MaxWeightNodes);
        return Nodes;
      };

      auto getRealOpThroughVS = [&](Instruction *I) -> Instruction * {
        Instruction *OpI = dyn_cast<Instruction>(RT.getRealOp(I));
        if (!OpI) {
          return nullptr;
        }
        auto *DV = VSA->getDestVector(OpI);
        if (DV && DV->isVectorShuffle()) {
          auto *SourceVec = dyn_cast<Instruction>(DV->getSourceVec());
          if (!SourceVec) {
            return nullptr;
          }
          return dyn_cast<Instruction>(RT.getRealOp(SourceVec));
        }
        return OpI;
      };

      std::function<llvm::DenseSet<Value *>(Instruction *)> getRealUsesThroughVS;
      getRealUsesThroughVS = [&](Instruction *I) -> llvm::DenseSet<Value *> {
        llvm::DenseSet<Value *> Uses;

        std::function<void(Value *)> collectUses = [&](Value *V) {
          for (auto *U : RT.getRealUses(V)) {
            auto *DV = VSA->getDestVector(U);
            if (DV && DV->isVectorShuffle()) {
              collectUses(DV->getLastIE());
            } else {
              Uses.insert(U);
            }
          }
        };

        collectUses(I);
        return Uses;
      };

      // Earliest OriginalPosition among same-BB DPAS consumers of I
      // (looking through vector shuffles). Returns INT_MAX if none.
      auto getEarliestDPASConsumerPos = [&](Instruction *I) -> int {
        int Earliest = INT_MAX;
        for (auto *U : getRealUsesThroughVS(I)) {
          auto *UI = dyn_cast<Instruction>(U);
          if (!UI || UI->getParent() != BB || !isDPAS(UI))
            continue;
          auto *DNode = G.InstToNode[UI];
          if (DNode)
            Earliest = std::min(Earliest, static_cast<int>(DNode->OriginalPosition));
        }
        return Earliest;
      };

      // Count same-BB DPAS consumers of I (looking through vector shuffles).
      auto countDPASConsumers = [&](Instruction *I) -> int {
        int Count = 0;
        for (auto *U : getRealUsesThroughVS(I)) {
          if (auto *UI = dyn_cast<Instruction>(U); UI && UI->getParent() == BB && isDPAS(UI))
            Count++;
        }
        return Count;
      };

      std::function<llvm::DenseSet<Value *>(Instruction *)> getRealUsesThroughRematChains;
      getRealUsesThroughRematChains = [&](Instruction *I) -> llvm::DenseSet<Value *> {
        llvm::DenseSet<Value *> Uses;

        std::function<void(Value *)> collectUses = [&](Value *V) {
          for (auto *U : RT.getRealUses(V)) {
            auto *UI = dyn_cast<Instruction>(U);
            if (!UI || UI->getParent() != BB) {
              continue;
            }
            auto *RematChainPattern = RCA->getRematChainPattern(UI);
            if (RematChainPattern) {
              // If the use is a remat chain, collect the last instruction in the chain
              Uses.insert(RematChainPattern->getRematTargetInst());
            } else {
              Uses.insert(U);
            }
          }
        };

        collectUses(I);
        return Uses;
      };

      // When breaking ties among 2D block reads, prefer loads that feed
      // earlier DPAS instructions (by consumer OriginalPosition), then
      // shared loads (more consumers) over unique loads, then
      // OriginalPosition as the final fallback.  For non-loads and for
      // load-vs-non-load comparison, use OriginalPosition to preserve
      // the original scheduling order.
      auto tiebreakByDPASConsumer = [&](InstNodePtrList &Nodes) -> InstructionNode * {
        InstructionNode *BestLoad = nullptr;
        int BestLoadDPASPos = INT_MAX;
        int BestLoadConsumers = 0;
        InstructionNode *BestNonLoad = nullptr;

        for (InstructionNode *Node : Nodes) {
          if (is2dBlockRead(Node->I)) {
            int EarliestDPAS = getEarliestDPASConsumerPos(Node->I);
            int Consumers = countDPASConsumers(Node->I);

            bool IsBetter = !BestLoad;
            if (!IsBetter) {
              if (EarliestDPAS < BestLoadDPASPos)
                IsBetter = true;
              else if (EarliestDPAS == BestLoadDPASPos && Consumers > BestLoadConsumers)
                IsBetter = true;
              else if (EarliestDPAS == BestLoadDPASPos && Consumers == BestLoadConsumers &&
                       Node->OriginalPosition < BestLoad->OriginalPosition)
                IsBetter = true;
            }

            if (IsBetter) {
              BestLoad = Node;
              BestLoadDPASPos = EarliestDPAS;
              BestLoadConsumers = Consumers;
            }
          } else {
            if (!BestNonLoad || Node->OriginalPosition < BestNonLoad->OriginalPosition)
              BestNonLoad = Node;
          }
        }

        if (BestLoad && BestNonLoad)
          return BestLoad->OriginalPosition <= BestNonLoad->OriginalPosition ? BestLoad : BestNonLoad;
        return BestLoad ? BestLoad : BestNonLoad;
      };

      auto getFirstNode = [&](InstNodePtrList &Nodes) {
        IGC_ASSERT(Nodes.size() > 0);
        if (Nodes.size() == 1) {
          return Nodes.front();
        }

        if (C[Option::TiebreakByDPASConsumerPosition]) {
          bool HasBlockReads = false;
          for (auto *Node : Nodes) {
            if (is2dBlockRead(Node->I)) {
              HasBlockReads = true;
              break;
            }
          }
          if (HasBlockReads)
            return tiebreakByDPASConsumer(Nodes);
        }

        // Default: return the node with the lowest OriginalPosition
        auto FirstNode = Nodes.front();
        for (InstructionNode *Node : Nodes) {
          if (Node->OriginalPosition < FirstNode->OriginalPosition) {
            FirstNode = Node;
          }
        }
        return FirstNode;
      };

      auto getLargeBlockLoadsIfExist = [&](InstNodePtrList &Nodes) -> InstNodePtrList & {
        InstNodePtrList LargeBlockLoads;
        for (InstructionNode *Node : Nodes) {
          if (is2dBlockRead(Node->I)) {
            auto *VectorType = dyn_cast<IGCLLVM::FixedVectorType>(Node->I->getType());
            if (VectorType) {
              if ((C[Option::PrioritizeLargeBlockLoadsInRP] > 0) &&
                  (static_cast<int>(VectorType->getNumElements()) >= C[Option::PrioritizeLargeBlockLoadsInRP])) {
                LargeBlockLoads.push_back(Node);
              }
            }
          }
        }
        if (LargeBlockLoads.size() > 0) {
          Nodes = std::move(LargeBlockLoads);
        }
        return Nodes;
      };

      auto getLoadsThatUnlockDPASes = [&](InstNodePtrList &Nodes, uint MaxLoadSize) -> InstNodePtrList & {
        // We first prioritize the DPASes that don't increase regpressure
        // if there are loads that unlock these DPASes - filter out all ther instructions
        // But if there are no DPASes that don't increase regpressure
        // - we can also consider the ones that do increase

        auto getLoadWidth = [&](Instruction *I) -> uint {
          if (GenIntrinsicInst *Intr = dyn_cast<GenIntrinsicInst>(I)) {
            if (Intr->getIntrinsicID() == GenISAIntrinsic::GenISA_LSC2DBlockRead ||
                Intr->getIntrinsicID() == GenISAIntrinsic::GenISA_LSC2DBlockReadAddrPayload) {
              auto VectorType = dyn_cast<IGCLLVM::FixedVectorType>(Intr->getType());
              if (VectorType) {
                return VectorType->getNumElements();
              }
            }
          }
          return 0;
        };

        // Read unlocks DPAS when every other operand of DPAS is placed.
        auto isUnlockedBy = [&](Instruction *DPAS, Instruction *Read) {
          return llvm::all_of(DPAS->operands(), [&](Use &Op) {
            auto *OpI = dyn_cast<Instruction>(Op.get());
            // An operand from another block is available, also when reset() put
            // the owner of its vector registers in BBCurrent instead of it.
            return !OpI || OpI->getParent() != BB || RT.inBBCurrent(OpI) || getRealOpThroughVS(OpI) == Read;
          });
        };

        // Placing WideRead lets the placed 2D reads of DPAS die only if it
        // unlocks all of their unplaced DPAS users. A read that also feeds a
        // DPAS waiting for another wide read stays live until that read is
        // placed, so placing WideRead early only adds its own registers.
        auto releasesPlacedReads = [&](Instruction *DPAS, Instruction *WideRead) {
          for (auto &Op : DPAS->operands()) {
            auto *OpI = dyn_cast<Instruction>(Op.get());
            if (!OpI || !RT.inBBCurrent(OpI)) {
              continue;
            }
            Instruction *Read = getRealOpThroughVS(OpI);
            if (!Read || Read->getParent() != BB || !is2dBlockRead(Read)) {
              continue;
            }
            for (auto *U : getRealUsesThroughVS(Read)) {
              auto *UI = dyn_cast<Instruction>(U);
              if (UI && UI->getParent() == BB && isDPAS(UI) && !RT.inBBCurrent(UI) && !isUnlockedBy(UI, WideRead)) {
                return false;
              }
            }
          }
          return true;
        };

        InstNodePtrList LoadsThatUnlockDPASes;
        InstNodePtrList LoadsThatUnlockDPASesNoRPIncreasing;
        // Reads wider than MaxLoadSize that unlock a DPAS. They are used only
        // when no read within MaxLoadSize unlocks one. Without them, when a
        // wide read is the last missing operand of every ready DPAS (for
        // example a wide A read whose B reads are narrow), no read unlocks
        // anything, the lowest-pressure choice places all narrow reads first,
        // and they stay live until the wide read is placed.
        InstNodePtrList WideLoadsThatUnlockDPASes;
        InstNodePtrList WideLoadsThatUnlockDPASesNoRPIncreasing;
        const bool UseWideLoads = C[Option::PrioritizeLoadsThatUnlockDPASesHighRP_WideFallback];

        for (InstructionNode *Node : Nodes) {
          if (!is2dBlockRead(Node->I)) {
            continue;
          }
          const bool IsWide = getLoadWidth(Node->I) > MaxLoadSize;
          if (IsWide && !UseWideLoads) {
            continue;
          }
          InstNodePtrList &Unlocking = IsWide ? WideLoadsThatUnlockDPASes : LoadsThatUnlockDPASes;
          InstNodePtrList &UnlockingNoRPIncreasing =
              IsWide ? WideLoadsThatUnlockDPASesNoRPIncreasing : LoadsThatUnlockDPASesNoRPIncreasing;
          for (auto *U : getRealUsesThroughVS(Node->I)) {
            auto *I = dyn_cast<Instruction>(U);
            if (!I) {
              continue;
            }
            if (I->getParent() != BB) {
              continue;
            }

            if (isDPAS(I)) {
              bool FirstOpIsZero = false;

              auto *FirstOp = dyn_cast<Constant>(I->getOperand(DPASAccumulatorOperand));
              if (FirstOp && (isa<UndefValue>(FirstOp) || FirstOp->isNullValue())) {
                FirstOpIsZero = true;
              }

              if (isUnlockedBy(I, Node->I) && (!IsWide || releasesPlacedReads(I, Node->I))) {
                Unlocking.push_back(Node);
                if (!FirstOpIsZero) {
                  UnlockingNoRPIncreasing.push_back(Node);
                }
                break;
              }
            }
          }
        }

        // Among loads that unlock DPASes, prefer those unlocking the
        // earliest DPAS (by OriginalPosition)
        if (C[Option::PreferEarliestDPASInUnlock]) {
          auto FocusOnEarliestDPAS = [&](InstNodePtrList &Loads) {
            if (Loads.size() <= 1)
              return;

            int EarliestDPAS = INT_MAX;
            for (auto *Node : Loads)
              EarliestDPAS = std::min(EarliestDPAS, getEarliestDPASConsumerPos(Node->I));

            if (EarliestDPAS == INT_MAX)
              return;

            InstNodePtrList Focused;
            for (auto *Node : Loads) {
              if (getEarliestDPASConsumerPos(Node->I) == EarliestDPAS)
                Focused.push_back(Node);
            }

            if (!Focused.empty())
              Loads = std::move(Focused);
          };

          FocusOnEarliestDPAS(LoadsThatUnlockDPASes);
          FocusOnEarliestDPAS(LoadsThatUnlockDPASesNoRPIncreasing);
          FocusOnEarliestDPAS(WideLoadsThatUnlockDPASes);
          FocusOnEarliestDPAS(WideLoadsThatUnlockDPASesNoRPIncreasing);
        }

        if (LoadsThatUnlockDPASesNoRPIncreasing.size() > 0) {
          Nodes = std::move(LoadsThatUnlockDPASesNoRPIncreasing);
        } else if (LoadsThatUnlockDPASes.size() > 0) {
          Nodes = std::move(LoadsThatUnlockDPASes);
        } else if (!WideLoadsThatUnlockDPASes.empty()) {
          // The wide read goes before the 2D reads that unlock nothing, but
          // not before the other instructions. A wide read takes many
          // registers, so the lowest-pressure choice still places an
          // instruction that costs less first, for example one that frees
          // the result of a finished DPAS chain.
          InstNodePtrList &WideLoads = WideLoadsThatUnlockDPASesNoRPIncreasing.empty()
                                           ? WideLoadsThatUnlockDPASes
                                           : WideLoadsThatUnlockDPASesNoRPIncreasing;
          InstNodePtrList Filtered;
          for (InstructionNode *Node : Nodes) {
            if (!is2dBlockRead(Node->I) || llvm::is_contained(WideLoads, Node)) {
              Filtered.push_back(Node);
            }
          }
          Nodes = std::move(Filtered);
        }
        return Nodes;
      };

      auto getDPASIfExist = [&](InstNodePtrList &Nodes, bool ForceDPAS = false) -> InstNodePtrList & {
        InstNodePtrList DPASNodes;
        for (InstructionNode *Node : Nodes) {
          if (isDPAS(Node->I)) {
            DPASNodes.push_back(Node);
          }
        }
        if (DPASNodes.size() > 0 || ForceDPAS) { // is ForceDPAS we can also return empty list
          Nodes = std::move(DPASNodes);
        }
        return Nodes;
      };

      auto isLargeLoad = [&](Instruction *I) -> bool {
        if (GenIntrinsicInst *Intr = dyn_cast<GenIntrinsicInst>(I)) {
          if (Intr->getIntrinsicID() == GenISAIntrinsic::GenISA_LSC2DBlockRead ||
              Intr->getIntrinsicID() == GenISAIntrinsic::GenISA_LSC2DBlockReadAddrPayload) {
            auto VectorType = dyn_cast<IGCLLVM::FixedVectorType>(Intr->getType());
            if (VectorType) {
              return static_cast<int>(VectorType->getNumElements()) >=
                     RT.adjustElementsFromSIMDSize(static_cast<int>(C[Option::LargeBlockLoadSize]));
            }
          }
        }
        return false;
      };

      auto filterOutNotReadyRematInstructions = [&](InstNodePtrList &Nodes) -> InstNodePtrList & {
        InstNodePtrList NonFilteredNodes;
        for (InstructionNode *Node : Nodes) {
          auto *RCP = RCA->getRematChainPattern(Node->I);
          if (!RCP || (RCP->getLastInst() == Node->I)) {
            NonFilteredNodes.push_back(Node);
          } else {
            // if the target instruction is not ready, we need to filter out the first remated instruction
            bool IsReady = true;
            Instruction *TargetInst = RCP->getRematTargetInst();
            if (TargetInst->getParent() != BB) {
              NonFilteredNodes.push_back(Node);
              continue;
            }
            InstructionNode *TargetNode = G.InstToNode[TargetInst];
            if (!TargetNode) {
              NonFilteredNodes.push_back(Node);
              continue;
            }
            for (const auto &PN : TargetNode->Preds) {
              IGC_ASSERT(!PN->Deleted);
              if (PN->Src->I == RCP->getLastInst()) {
                continue;
              }
              IsReady = false;
              break;
            }
            if (IsReady) {
              NonFilteredNodes.push_back(Node);
            } else {
              PrintDumpLevel(VerbosityLevel::High, "Filtering out not ready remat instruction: ");
              PrintInstructionDumpLevel(VerbosityLevel::High, Node->I);
            }
          }
        }
        if (NonFilteredNodes.size() > 0) {
          Nodes = std::move(NonFilteredNodes);
        }
        return Nodes;
      };

      auto filterOutNotReadyIcmp = [&](InstNodePtrList &Nodes) -> InstNodePtrList & {
        // Heuristic in order not to put ICMP that is used by a select too early.
        // Schedule it only when the select is ready

        InstNodePtrList NonFilteredNodes;
        for (InstructionNode *Node : Nodes) {
          if (isa<ICmpInst>(Node->I)) {
            bool IsReady = true;
            User *U = IGCLLVM::getUniqueUndroppableUser(Node->I);
            if (!U) {
              NonFilteredNodes.push_back(Node);
              continue;
            }
            SelectInst *SI = dyn_cast<SelectInst>(U);
            if (!SI) {
              NonFilteredNodes.push_back(Node);
              continue;
            }
            if (SI->getParent() != BB) {
              NonFilteredNodes.push_back(Node);
              continue;
            }
            // If the select instruction is not ready, we need to filter out the icmp instruction
            InstructionNode *SelectNode = G.InstToNode[SI];
            if (!SelectNode) {
              NonFilteredNodes.push_back(Node);
              continue;
            }
            for (const auto &PN : SelectNode->Preds) {
              if (PN->Src->I == Node->I) {
                continue;
              }
              if (isa<Constant, PHINode>(PN->Src->I)) {
                continue;
              }
              Instruction *OpI = dyn_cast<Instruction>(PN->Src->I);
              if (!OpI) {
                continue;
              }

              if (!RT.inBBCurrent(OpI)) {
                // if the instruction is in BBCurrent, then it is ready
                IsReady = false;
                break;
              }
            }
            if (IsReady) {
              NonFilteredNodes.push_back(Node);
            }
            // else it's filtered out, until the operand of the select is ready
          } else {
            NonFilteredNodes.push_back(Node);
          }
        }
        if (NonFilteredNodes.size() > 0) {
          Nodes = std::move(NonFilteredNodes);
        }
        return Nodes;
      };

      // A mask is often ready long before the values its selects choose from,
      // for example when it depends only on block inputs, and MaxWeight gives
      // it the weight of the select's users. Computed that early, every mask
      // holds a flag register until its select, and the flag registers spill.
      // Keep a mask off the ready list until one of its selects has its value
      // operands scheduled. filterOutNotReadyIcmp and the remat chains do this
      // only for values with one user; a mask can feed several selects.
      auto deferMasksUntilSelectReady = [&](InstNodePtrList &Nodes) -> InstNodePtrList & {
        auto isSelectValueReady = [&](SelectInst *SI) {
          return !isUnscheduled(SI->getTrueValue()) && !isUnscheduled(SI->getFalseValue());
        };
        InstNodePtrList NonFilteredNodes;
        for (InstructionNode *Node : Nodes) {
          auto It = G.MaskSelects->find(Node->I);
          if (It == G.MaskSelects->end() || llvm::any_of(It->second, isSelectValueReady))
            NonFilteredNodes.push_back(Node);
        }
        if (NonFilteredNodes.size() > 0) {
          Nodes = std::move(NonFilteredNodes);
        }
        return Nodes;
      };

      // MaxWeight computes the masks of a block level by level: the deepest
      // compare of every mask first, then the next level. A mask whose user
      // waits for a sibling holds a flag register meanwhile. When
      // getOpenMaskLimit masks are open, keep the ready instructions that the
      // users of the open masks wait for, so that these masks close before
      // others open.
      auto closeOpenMasks = [&](InstNodePtrList &Nodes) -> InstNodePtrList & {
        // The unscheduled users of the open masks and the instructions they
        // wait for.
        DenseSet<Instruction *> ClosingInsts;
        SmallVector<Instruction *, 32> Worklist;
        auto addClosingInst = [&](Value *V) {
          if (isUnscheduled(V) && ClosingInsts.insert(cast<Instruction>(V)).second)
            Worklist.push_back(cast<Instruction>(V));
        };
        for (Instruction *M : OpenMasks)
          for (User *U : M->users())
            if (!isFoldedCompareUse(M, U))
              addClosingInst(U);
        // A select waits for its condition, i1 logic for its i1 operands, and
        // a compare for all its operands. The values a select chooses from are
        // left out; MaxWeight keeps ordering them.
        while (!Worklist.empty()) {
          Instruction *I = Worklist.pop_back_val();
          if (!I->getType()->isIntegerTy(1) && !isa<SelectInst>(I))
            continue;
          for (Value *Op : I->operands())
            if (Op->getType()->isIntegerTy(1) || isa<CmpInst>(I))
              addClosingInst(Op);
        }
        InstNodePtrList NonFilteredNodes;
        for (InstructionNode *Node : Nodes)
          if (ClosingInsts.count(Node->I))
            NonFilteredNodes.push_back(Node);
        if (NonFilteredNodes.size() > 0) {
          PrintDumpLevel(VerbosityLevel::Medium, "Open masks: " << OpenMasks.size() << ", keeping "
                                                                << NonFilteredNodes.size() << " instructions\n");
          Nodes = std::move(NonFilteredNodes);
        }
        return Nodes;
      };

      // While a full batch of computations of extended math operands is in
      // progress, keep the instructions of the batch while its best ready
      // instruction is within ExtendedMathBatchWindow of the best MaxWeight.
      // With a batch of two computations, the order of four computations
      // becomes
      //   g0 g1 f0 f1 math0 math1 g2 g3 f2 f3 math2 math3
      // instead of g0 g1 g2 g3 f0 f1 f2 f3 math0 math1 math2 math3, so vISA can
      // issue the float instructions of the next batch between the math
      // instructions of the previous one.
      auto keepExtendedMathBatch = [&](InstNodePtrList &Nodes) -> InstNodePtrList & {
        const bool IsExtendedMathBatchFull =
            !StartedExtendedMath.empty() &&
            StartedExtendedMathElements >= RT.adjustElementsFromSIMDSize(C[Option::ExtendedMathBatchElements]);
        if (!IsExtendedMathBatchFull || Nodes.size() <= 1)
          return Nodes;
        int32_t BestWeight = Nodes.front()->MaxWeight;
        int32_t BestBatchWeight = INT32_MIN;
        InstNodePtrList BatchNodes;
        for (InstructionNode *Node : Nodes) {
          BestWeight = std::max(BestWeight, Node->MaxWeight);
          Instruction *Math = G.getExtendedMathOf(Node->I);
          if (!Math || !llvm::is_contained(StartedExtendedMath, Math))
            continue;
          BestBatchWeight = std::max(BestBatchWeight, Node->MaxWeight);
          BatchNodes.push_back(Node);
        }
        if (!BatchNodes.empty() && BestBatchWeight >= BestWeight - C[Option::ExtendedMathBatchWindow]) {
          PrintDumpLevel(VerbosityLevel::Medium, "Extended math batch: " << StartedExtendedMath.size()
                                                                         << " computations, keeping "
                                                                         << BatchNodes.size() << " instructions\n");
          Nodes = std::move(BatchNodes);
        }
        return Nodes;
      };

      // A conversion whose result is only an A or B operand of DPAS
      // instructions gets its MaxWeight from the first of these DPAS. When
      // that DPAS continues a DPAS chain, MaxWeight schedules the conversion
      // just before it, after the DPAS that read the previous operand, and
      // the register allocator can give both operands the same registers. The
      // conversion then waits until the earlier DPAS has read them
      // ({$N.src}), and the post-RA scheduler cannot move it out from between
      // the two DPAS, so it ends the DPAS sequence that vISA issues back to
      // back.
      //
      // When MaxWeight chooses a DPAS, schedule the ready conversions before
      // it, unless that makes the register pressure high: each converted
      // operand is then live while the previous operand is still read. Not as
      // soon as a conversion is ready: that makes the DPAS that read it ready
      // earlier, and their MaxWeight then puts them before instructions that
      // would otherwise run first, such as the ones that compute the next
      // converted operands.
      auto isDPASOperandConversion = [&](Instruction *I) {
        bool IsConversion = isa<FPTruncInst>(I);
        if (auto *Intr = dyn_cast<GenIntrinsicInst>(I))
          IsConversion = Intr->getIntrinsicID() == GenISAIntrinsic::GenISA_ftobf;
        if (!IsConversion)
          return false;
        auto Uses = RT.getRealUses(I);
        return !Uses.empty() && llvm::all_of(Uses, [&](Value *U) {
          auto *UI = dyn_cast<Instruction>(U);
          return UI && UI->getParent() == BB && isDPAS(UI) && RT.getRealOp(UI->getOperand(DPASAccumulatorOperand)) != I;
        });
      };

      auto prioritizeDPASOperandConversions = [&](InstNodePtrList &Nodes) -> InstNodePtrList & {
        int32_t MaxWeight = INT32_MIN;
        for (InstructionNode *Node : Nodes)
          MaxWeight = std::max(MaxWeight, Node->MaxWeight);
        bool ChoosesDPAS =
            llvm::any_of(Nodes, [&](InstructionNode *Node) { return Node->MaxWeight == MaxWeight && isDPAS(Node->I); });
        if (!ChoosesDPAS)
          return Nodes;

        InstNodePtrList Conversions;
        for (InstructionNode *Node : Nodes) {
          if (isDPASOperandConversion(Node->I) && !RT.isRegpressureHigh(Node->I))
            Conversions.push_back(Node);
        }
        if (!Conversions.empty()) {
          PrintDumpLevel(VerbosityLevel::Medium,
                         "DPAS operand conversions: keeping " << Conversions.size() << " instructions\n");
          Nodes = std::move(Conversions);
        }
        return Nodes;
      };

      auto focusLoadsOnOneDPAS = [&](InstNodePtrList &Nodes) -> InstNodePtrList & {
        // Focus loads on one DPAS: choose the DPAS user with the lowest
        // OriginalPosition and filter out loads feeding later DPASes. This
        // avoids scheduling many small loads first while all DPASes wait
        // for a load that comes last. Among loads feeding the same earliest
        // DPAS, shared loads (multiple consumers) are preferred.
        if (Nodes.size() <= 1) {
          return Nodes;
        }

        // Separate loads from non-loads
        InstNodePtrList LoadNodes, NonLoadNodes;
        for (auto *Node : Nodes) {
          if (is2dBlockRead(Node->I))
            LoadNodes.push_back(Node);
          else
            NonLoadNodes.push_back(Node);
        }

        if (LoadNodes.size() <= 1) {
          return Nodes;
        }

        // Find the earliest DPAS consumer position across all load nodes
        int FirstDPASPos = INT_MAX;
        for (InstructionNode *Node : LoadNodes)
          FirstDPASPos = std::min(FirstDPASPos, getEarliestDPASConsumerPos(Node->I));

        if (FirstDPASPos == INT_MAX)
          return Nodes;

        // Keep only loads that feed the earliest DPAS
        InstNodePtrList FocusedLoads;
        for (InstructionNode *Node : LoadNodes) {
          if (getEarliestDPASConsumerPos(Node->I) == FirstDPASPos)
            FocusedLoads.push_back(Node);
        }

        if (FocusedLoads.empty()) {
          return Nodes;
        }

        // Among loads feeding the earliest DPAS, put shared loads
        // (multiple DPAS consumers) before unique loads (single consumer)
        if (FocusedLoads.size() > 1) {
          std::stable_partition(FocusedLoads.begin(), FocusedLoads.end(),
                                [&](InstructionNode *Node) { return countDPASConsumers(Node->I) > 1; });
        }

        // Recombine focused loads + non-loads
        Nodes.clear();
        Nodes.insert(Nodes.end(), FocusedLoads.begin(), FocusedLoads.end());
        Nodes.insert(Nodes.end(), NonLoadNodes.begin(), NonLoadNodes.end());

        return Nodes;
      };

      // Defer the first DPAS of a forward pair while the second DPAS waits for
      // another operand. For x2 = dpas(x1, a2, b2), x1 waits until a2 and b2
      // are scheduled, and then x2 directly follows x1.
      auto deferDPASUntilForwardPartnerReady = [&](InstNodePtrList &Nodes) -> InstNodePtrList & {
        InstNodePtrList NonFilteredNodes;
        for (InstructionNode *Node : Nodes) {
          Instruction *Partner = G.getDPASForwardPartner(Node->I);
          if (Partner &&
              llvm::any_of(G.InstToNode.lookup(Partner)->Preds, [&](const DepEdge *Edge) { return Edge->Src != Node; }))
            continue;
          NonFilteredNodes.push_back(Node);
        }
        if (NonFilteredNodes.size() > 0) {
          Nodes = std::move(NonFilteredNodes);
        }
        return Nodes;
      };

      // Defer loads whose DPAS consumer is far (by OriginalPosition) from
      // the nearest DPAS consumer among all currently-ready loads.
      // This prevents issuing loads for a distant phase when loads for the current phase are also ready.
      auto deferDistantLoads = [&](InstNodePtrList &Nodes) -> InstNodePtrList & {
        if (Nodes.size() <= 1)
          return Nodes;

        int EarliestConsumerPos = INT_MAX;
        for (auto *Node : Nodes) {
          if (is2dBlockRead(Node->I))
            EarliestConsumerPos = std::min(EarliestConsumerPos, getEarliestDPASConsumerPos(Node->I));
        }

        if (EarliestConsumerPos == INT_MAX)
          return Nodes;

        int Threshold = C[Option::DeferDistantLoadsThreshold];
        InstNodePtrList NearNodes;
        for (auto *Node : Nodes) {
          if (!is2dBlockRead(Node->I)) {
            NearNodes.push_back(Node);
            continue;
          }

          int MyEarliestConsumer = getEarliestDPASConsumerPos(Node->I);
          if (MyEarliestConsumer - EarliestConsumerPos <= Threshold)
            NearNodes.push_back(Node);
        }

        if (!NearNodes.empty())
          Nodes = std::move(NearNodes);
        return Nodes;
      };

      // Fire all DPAS chain group heads in a group together. Chains
      // sharing an operand form a group; their heads must be scheduled
      // close together so both chains free the shared operand around the same time
      // and hide latency because they are usually independent except for the shared operand.
      //
      //   K_shared = load(...)          // feeds both chains
      //   chain0_head = dpas(0, K_shared, Q0)   // head of chain 0
      //   chain1_head = dpas(0, K_shared, Q1)   // head of chain 1  <- fire right after
      //   chain0_step1 = dpas(chain0_head, ...)  // both chains interleave
      //   chain1_step1 = dpas(chain1_head, ...)
      //
      // Reactive mode: after scheduling one head, boost remaining group
      // heads. Proactive mode (MW only): fire heads when RP is close to
      // the threshold and scheduling the next load would cross it.
      auto fireChainGroupHeads = [&](InstNodePtrList &Nodes) -> InstNodePtrList & {
        if (G.DPASChainGroups.empty())
          return Nodes;

        // Reactive: if we just scheduled a chain head, boost remaining heads
        if (!ScheduledList.empty()) {
          auto *LastI = ScheduledList.back()->I;
          auto It = G.DPASToChainIdx.find(LastI);
          if (It != G.DPASToChainIdx.end()) {
            auto &LastChain = G.DPASChains[It->second];
            if (LastChain.Head == LastI && LastChain.GroupIdx >= 0) {
              auto &Group = G.DPASChainGroups[LastChain.GroupIdx];
              if (!Group.AllHeadsScheduled) {
                int MaxBoost = C[Option::FireChainGroupHeadsMaxBoostHeads];
                InstNodePtrList GroupHeads;
                bool AllScheduled = true;
                for (int CI : Group.ChainIndices) {
                  auto &Chain = G.DPASChains[CI];
                  if (!ScheduledInstructions.count(Chain.Head)) {
                    AllScheduled = false;
                    if (MaxBoost > 0 && static_cast<int>(GroupHeads.size()) >= MaxBoost)
                      continue;
                    for (auto *Node : Nodes) {
                      if (Node->I == Chain.Head) {
                        GroupHeads.push_back(Node);
                        break;
                      }
                    }
                  }
                }
                Group.AllHeadsScheduled = AllScheduled;
                if (!GroupHeads.empty()) {
                  Nodes = std::move(GroupHeads);
                  return Nodes;
                }
              }
            }
          }
        }

        // Proactive (MW mode): fire heads when RP approaching threshold
        if (!(RT.isRegpressureHigh() || GreedyRP)) {
          for (auto &Group : G.DPASChainGroups) {
            if (Group.AllHeadsScheduled)
              continue;

            int UnfiredHeadRP = 0;
            int UnfiredHeadCount = 0;
            InstNodePtrList ReadyHeads;
            for (int CI : Group.ChainIndices) {
              auto &Chain = G.DPASChains[CI];
              if (!ScheduledInstructions.count(Chain.Head)) {
                UnfiredHeadRP += Group.HeadRPBytes / static_cast<int>(Group.ChainIndices.size());
                UnfiredHeadCount++;
                for (auto *Node : Nodes) {
                  if (Node->I == Chain.Head) {
                    ReadyHeads.push_back(Node);
                    break;
                  }
                }
              }
            }

            if (ReadyHeads.empty() || UnfiredHeadCount == 0)
              continue;

            int CurrentRP = RT.getCurrentPressure();
            int HeadRPInGRF = RT.bytesToRegisters(UnfiredHeadRP);
            int RPThreshold = RT.getNumGRF() - C[Option::GreedyRPThresholdDelta];
            int MinLoadRP = RT.bytesToRegisters(C[Option::FireChainGroupHeadsMinLoadBytes]);

            if (CurrentRP + HeadRPInGRF < RPThreshold && CurrentRP + HeadRPInGRF + MinLoadRP >= RPThreshold) {
              Nodes = std::move(ReadyHeads);
              return Nodes;
            }
          }
        }

        return Nodes;
      };

      // Limit one large load active at a time
      auto limitLargeLoads = [&](InstNodePtrList &Nodes) -> InstNodePtrList & {
        int ThresholdBytes = C[Option::LimitActiveLargeLoads] * 4; // i32 element size in bytes

        if (ActiveLargeLoad) {
          bool ConsumerScheduled = false;
          for (auto *U : getRealUsesThroughVS(ActiveLargeLoad)) {
            auto *I = dyn_cast<Instruction>(U);
            if (I && isDPAS(I) && ScheduledInstructions.count(I)) {
              ConsumerScheduled = true;
              break;
            }
          }

          if (!ConsumerScheduled) {
            InstNodePtrList Filtered;
            for (auto *Node : Nodes) {
              if (is2dBlockRead(Node->I) && Node->I != ActiveLargeLoad &&
                  getLoadSizeInBytes(Node->I) >= ThresholdBytes) {
                continue;
              }
              Filtered.push_back(Node);
            }
            if (!Filtered.empty())
              Nodes = std::move(Filtered);
          } else {
            ActiveLargeLoad = nullptr;
          }
        }
        return Nodes;
      };

      // When both prefetches and data loads are ready, always prefer the
      // data loads regardless of MW comparison. This prevents next-iteration
      // prefetches from displacing current-iteration critical loads.
      auto prioritizeDataLoadsOverPrefetches = [&](InstNodePtrList &Nodes) -> InstNodePtrList & {
        if (Nodes.size() <= 1)
          return Nodes;

        bool HasPrefetch = false;
        bool HasDataLoad = false;
        for (InstructionNode *Node : Nodes) {
          if (is2dBlockPrefetch(Node->I))
            HasPrefetch = true;
          else if (is2dBlockRead(Node->I))
            HasDataLoad = true;
        }

        if (!HasPrefetch || !HasDataLoad)
          return Nodes;

        InstNodePtrList NonPrefetchNodes;
        for (InstructionNode *Node : Nodes) {
          if (!is2dBlockPrefetch(Node->I))
            NonPrefetchNodes.push_back(Node);
        }
        if (!NonPrefetchNodes.empty())
          Nodes = std::move(NonPrefetchNodes);
        return Nodes;
      };

      auto filterOutNotUnblockingExistingVectorInst = [&](InstNodePtrList &Nodes) -> InstNodePtrList & {
        // If some values are currently hanging because of creating a vector instruction out of scalars
        // we prioritize the candidates that unblock the other elements of the vector

        // This helps to resolve the issue when we schedule several IEs to the 0th element of different vectors
        // increasing the regpressure, because the GRF space for the other elements is immediately reserved
        // but the vectors are not fully populated and we can't use them

        DenseSet<Instruction *> HangingElements = RT.getHangingS2VInstructions();
        if (HangingElements.empty()) {
          // If there are no hanging elements, we don't need to filter out anything
          return Nodes;
        }

        InstNodePtrList NonFilteredNodes;
        for (InstructionNode *Node : Nodes) {
          if (HangingElements.count(Node->I) > 0) {
            // If the instruction is already hanging, we don't need to filter it out
            NonFilteredNodes.push_back(Node);
            continue;
          }
          for (Value *V : getRealUsesThroughRematChains(Node->I)) {
            if (Instruction *I = dyn_cast<Instruction>(V)) {
              if (HangingElements.count(I) > 0) {
                NonFilteredNodes.push_back(Node);
                break; // No need to check other uses, we already found a use that unblocks the vector
              }
            }
          }
        }
        if (NonFilteredNodes.size() > 0) {
          Nodes = std::move(NonFilteredNodes);
        }
        return Nodes;
      };

      // Defer an instruction that increases the pressure if every use of its
      // result waits for an unscheduled DPAS. Going first gains nothing in
      // register pressure: the result stays live through these DPAS and their
      // 2D block reads, at the peak pressure of the block. Example: mask
      // compares and selects whose mask is added to a DPAS result. Loads are
      // deferred too: this choice does not weigh latency.
      //
      // Rebuilt for each choice, because scheduling a DPAS ends a wait.
      DenseSet<Instruction *> WaitingForDPAS;
      // False if I can never wait. Otherwise adds to Uses the uses that do not
      // need an unscheduled DPAS; their own uses decide.
      auto collectUsesToCheck = [&](Instruction *I, SmallVectorImpl<Instruction *> &Uses) {
        auto RealUses = RT.getRealUses(I);
        if (RealUses.empty())
          return false;
        for (Value *U : RealUses) {
          auto *UI = dyn_cast<Instruction>(U);
          if (!UI || UI->getParent() != BB || isa<PHINode>(UI) || isDPAS(UI))
            return false;
          if (!G.needsUnscheduledDPAS(UI, ScheduledDPAS))
            Uses.push_back(UI);
        }
        return true;
      };
      auto waitsForDPAS = [&](Instruction *Root) {
        if (NotWaitingForDPAS.count(Root))
          return false;
        if (WaitingForDPAS.count(Root))
          return true;
        // Each stack entry is a use of the one below it, so a use that does not
        // wait means that no entry waits.
        struct Frame {
          Instruction *I = nullptr;
          SmallVector<Instruction *, 8> Uses;
          unsigned Next = 0;
        };
        SmallVector<Frame, 16> Stack;
        auto push = [&](Instruction *I) {
          Stack.emplace_back();
          Stack.back().I = I;
          return collectUsesToCheck(I, Stack.back().Uses);
        };
        auto stopNotWaiting = [&]() {
          for (const Frame &F : Stack)
            NotWaitingForDPAS.insert(F.I);
          return false;
        };
        if (!push(Root))
          return stopNotWaiting();
        while (!Stack.empty()) {
          Frame &F = Stack.back();
          if (F.Next == F.Uses.size()) {
            WaitingForDPAS.insert(F.I);
            Stack.pop_back();
            continue;
          }
          Instruction *U = F.Uses[F.Next];
          if (NotWaitingForDPAS.count(U))
            return stopNotWaiting();
          if (WaitingForDPAS.count(U)) {
            ++F.Next;
            continue;
          }
          if (!push(U))
            return stopNotWaiting();
        }
        return true;
      };

      auto deferValuesWaitingForDPAS = [&](InstNodePtrList &Nodes) -> InstNodePtrList & {
        if (!G.DPASDeps || ScheduledDPAS.all())
          return Nodes;
        InstNodePtrList NonFilteredNodes;
        for (InstructionNode *Node : Nodes) {
          if (isDPAS(Node->I) || RT.estimate(Node->I) <= 0 || RT.releasesHangingValue(Node->I) ||
              !waitsForDPAS(Node->I))
            NonFilteredNodes.push_back(Node);
        }
        if (NonFilteredNodes.size() > 0 && NonFilteredNodes.size() < Nodes.size()) {
          PrintDumpLevel(VerbosityLevel::Medium, "Values waiting for DPAS: deferring "
                                                     << Nodes.size() - NonFilteredNodes.size() << " instructions\n");
          Nodes = std::move(NonFilteredNodes);
        }
        return Nodes;
      };

      auto getMaxNumWaveAll = [&](InstNodePtrList &Nodes) -> InstNodePtrList & {
        // Experimental heuristic: Add only maxnum (llvm.maxnum) and waveall instructions to the list
        // The idea is that maxnum->waveall(max) is a common pattern
        // that usually leads to decreasing the register pressure
        // because all the lanes converge to the same value

        InstNodePtrList NonFilteredNodes;
        for (InstructionNode *Node : Nodes) {
          if (GenIntrinsicInst *Intr = dyn_cast<GenIntrinsicInst>(Node->I)) {
            if (Intr->getIntrinsicID() == GenISAIntrinsic::GenISA_WaveAll) {
              NonFilteredNodes.push_back(Node);
            }
          } else if (IntrinsicInst *Intr = llvm::dyn_cast<IntrinsicInst>(Node->I)) {
            if (Intr->getIntrinsicID() == Intrinsic::maxnum) {
              NonFilteredNodes.push_back(Node);
            }
          }
        }
        if (NonFilteredNodes.size() > 0) {
          Nodes = std::move(NonFilteredNodes);
        }
        return Nodes;
      };

      // ===                                                          ===
      // === Choosing if we have instructions to schedule immediately ===
      // ===                                                          ===

      if (!ImmediateReadyList.empty()) {
        InstructionNode *Node = getFirstNode(ImmediateReadyList);
        bool UsedImmediateOverride = false;

        // The second DPAS of a forward pair goes first, so that no other
        // immediate instruction separates it from the first DPAS
        if (!ScheduledList.empty()) {
          if (Instruction *Partner = G.getDPASForwardPartner(ScheduledList.back()->I)) {
            auto It = llvm::find_if(ImmediateReadyList, [&](InstructionNode *N) { return N->I == Partner; });
            if (It != ImmediateReadyList.end())
              Node = *It;
          }
        }

        auto *DT = VSA->getDestVector(Node->I);

        // PrioritizeDPASOverImmediateVS heuristic: if we have an immediate ready instruction that is a DPAS,
        // prioritize it over the immediate ready vector shuffle
        // The idea is to put the DPAS in between the load and the load shuffle to hide latency
        // because the vector shuffle forces waiting for the load to finish
        if (C[Option::PrioritizeDPASAndOtherOverImmediateVS]) {
          auto isAllowedInstruction = [&](Instruction *I) {
            if (isa<BinaryOperator>(I)) {
              return true;
            }
            if (isNoOpInst(I, CTX)) {
              return true;
            }
            GenIntrinsicInst *Intr = dyn_cast<GenIntrinsicInst>(I);
            if (!Intr) {
              return false;
            }
            switch (Intr->getIntrinsicID()) {
            case GenISAIntrinsic::GenISA_LSC2DBlockPrefetch:
            case GenISAIntrinsic::GenISA_LSC2DBlockPrefetchAddrPayload:
            case GenISAIntrinsic::GenISA_LSC2DBlockSetAddrPayloadField:
              return true;
            default:
              return isDPAS(I);
            }
          };
          auto getAllowedInstructions = [&](InstNodePtrList &Nodes) -> InstNodePtrList & {
            InstNodePtrList AllowedNodes;
            for (InstructionNode *Node : Nodes) {
              if (isAllowedInstruction(Node->I)) {
                AllowedNodes.push_back(Node);
              }
            }
            Nodes = std::move(AllowedNodes);
            return Nodes;
          };

          if (DT && DT->isVectorShuffle() && !DT->isNoOp() && !ReadyList.empty() && !ScheduledList.empty() &&
              (is2dBlockRead(ScheduledList.back()->I) || isAllowedInstruction(ScheduledList.back()->I))) {
            InstructionNode *OriginalImmediateNode = Node;

            // Try to put a DPAS in between the load and the load shuffle
            InstNodePtrList TempReadyList = ReadyList;
            TempReadyList = getAllowedInstructions(TempReadyList);
            if (!TempReadyList.empty()) {
              TempReadyList = getLowestRegpressureNodes(TempReadyList);
              TempReadyList = getMaxWeightNodes(TempReadyList, RT.isRegpressureHigh() || GreedyRP);
              Node = getFirstNode(TempReadyList);
              if (RT.estimate(Node->I) > C[Option::PrioritizeOverImmediateVSMaxRPInBytes]) {
                Node = OriginalImmediateNode;
              }
              if (Node != OriginalImmediateNode) {
                DT = nullptr;
                UsedImmediateOverride = true;
              }
            }
          }
        }

        std::string Info =
            formatDebugInfo(RT.getCurrentPressure(), RT.estimate(Node->I), UsedImmediateOverride ? "ImO" : "Im",
                            getVectorShuffleString(Node->I, VSA, RCA));

        PrintDump(Info);
        Node->print(*LogStream);

        ReadyDecisionKind DecisionKind =
            UsedImmediateOverride ? ReadyDecisionKind::ImmediateOverride : ReadyDecisionKind::Immediate;
        return std::make_tuple(Node, false, DecisionKind);
      } else {
        // If we have no immediate ready instructions, choose the one from the ready list

        InstructionNode *Node = nullptr;

        IGC_ASSERT(ReadyList.size() > 0);

        PrintDumpLevel(VerbosityLevel::Medium, "Choosing from the ready list:\n");
        for (InstructionNode *N : ReadyList) {
          PrintInstructionDumpLevel(VerbosityLevel::Medium, N->I);
        }

        // Filter ReadyList so that only if the instruction is Handicapped
        // It will remain only if the current regpressure is lower that the Handicapped value
        InstNodePtrList FilteredReadyList;
        for (InstructionNode *Node : ReadyList) {
          IGC_ASSERT(Node->I);
          if (Handicapped.count(Node->I) == 0 || RT.getCurrentPressure() < Handicapped[Node->I]) {
            FilteredReadyList.push_back(Node);
          }
        }

        bool CanClone = true;

        // If the filtered list is empty, use the original list
        if (FilteredReadyList.empty()) {
          FilteredReadyList = ReadyList;
          CanClone = false;
        }

        FilteredReadyList = filterOutNotReadyRematInstructions(FilteredReadyList);
        FilteredReadyList = filterOutNotReadyIcmp(FilteredReadyList);
        if (G.MaskSelects && C[Option::DeferMasksUntilSelectReady]) {
          FilteredReadyList = deferMasksUntilSelectReady(FilteredReadyList);
        }
        int OpenMaskLimit = getOpenMaskLimit(RT.isRegpressureHigh());
        if (OpenMaskLimit > 0 && static_cast<int>(OpenMasks.size()) >= OpenMaskLimit) {
          FilteredReadyList = closeOpenMasks(FilteredReadyList);
        }

        IGC_ASSERT(FilteredReadyList.size() > 0);

        bool ChooseByRP = RT.isRegpressureHigh() || GreedyRP;

        InstNodePtrList OrigFilteredReadyList = FilteredReadyList;
        if (!ChooseByRP) {
          // ===                                       ===
          // === Choosing when the regpressure is OK   ===
          // ===                                       ===

          // Choose the Node with the highest MaxWeight, if several, choose the one with the lowest
          // regpressure, if several, choose the one with the least OriginalPosition

          if (G.DPASForwardPartner) {
            FilteredReadyList = deferDPASUntilForwardPartnerReady(FilteredReadyList);
          }
          if (C[Option::DeferDistantLoads]) {
            FilteredReadyList = deferDistantLoads(FilteredReadyList);
          }
          if (C[Option::FireChainGroupHeads]) {
            FilteredReadyList = fireChainGroupHeads(FilteredReadyList);
          }
          if (C[Option::LimitActiveLargeLoads]) {
            FilteredReadyList = limitLargeLoads(FilteredReadyList);
          }
          if (C[Option::PrioritizeDataLoadsOverPrefetches]) {
            FilteredReadyList = prioritizeDataLoadsOverPrefetches(FilteredReadyList);
          }
          if (G.ExtendedMathOf) {
            FilteredReadyList = keepExtendedMathBatch(FilteredReadyList);
          }
          if (C[Option::PrioritizeDPASOperandConversions]) {
            FilteredReadyList = prioritizeDPASOperandConversions(FilteredReadyList);
          }

          FilteredReadyList = getMaxWeightNodes(FilteredReadyList);
          FilteredReadyList = getLowestRegpressureNodes(FilteredReadyList);
          if (C[Option::FocusLoadsOnOneDPAS]) {
            FilteredReadyList = focusLoadsOnOneDPAS(FilteredReadyList);
          }
          Node = getFirstNode(FilteredReadyList);
          bool IsRegpressureCritical = RT.isRegpressureCritical(Node->I);
          CanClone = RT.isRegpressureHigh(Node->I) || isLargeLoad(Node->I);
          ChooseByRP = IsRegpressureCritical;
          FilteredReadyList = OrigFilteredReadyList;
        }

        if (ChooseByRP) {
          // ===                                       ===
          // === Choosing when the regpressure is HIGH ===
          // ===                                       ===

          // Choose the Node with the lowest regpressure estimate, if several, choose the one with the highest
          // MaxWeight, if several, choose the one with the least OriginalPosition
          if (GreedyRP && !RT.isRegpressureHigh() && (C[Option::PrioritizeLargeBlockLoadsInRP] > 0)) {
            // Experimental heuristic: prioritize large block loads
            FilteredReadyList = getLargeBlockLoadsIfExist(FilteredReadyList);
          }

          if (C[Option::PrioritizeMaxnumWaveallHighRP]) {
            FilteredReadyList = getMaxNumWaveAll(FilteredReadyList);
          }
          if (C[Option::PrioritizeDPASHighRP]) {
            // Experimental heuristic: prioritize DPAS and the instructions that make it possible to
            // schedule DPAS earlier
            FilteredReadyList = getDPASIfExist(FilteredReadyList, false);
          }
          if (C[Option::FireChainGroupHeads]) {
            FilteredReadyList = fireChainGroupHeads(FilteredReadyList);
          }
          if (C[Option::PrioritizeLoadsThatUnlockDPASesHighRP]) {
            // Experimental heuristic: prioritize loads that unlock
            // DPASes
            FilteredReadyList = getLoadsThatUnlockDPASes(
                FilteredReadyList,
                RT.adjustElementsFromSIMDSize(C[Option::PrioritizeLoadsThatUnlockDPASesHighRP_MaxLoadSize]));
          }
          if (C[Option::LimitActiveLargeLoads]) {
            FilteredReadyList = limitLargeLoads(FilteredReadyList);
          }
          if (C[Option::PrioritizePopulatingOneVectorHighRP]) {
            FilteredReadyList = filterOutNotUnblockingExistingVectorInst(FilteredReadyList);
          }
          if (C[Option::PrioritizeDataLoadsOverPrefetches]) {
            FilteredReadyList = prioritizeDataLoadsOverPrefetches(FilteredReadyList);
          }
          if (C[Option::DeferValuesWaitingForDPASHighRP]) {
            FilteredReadyList = deferValuesWaitingForDPAS(FilteredReadyList);
          }

          FilteredReadyList = getLowestRegpressureNodes(FilteredReadyList);

          if (C[Option::FocusLoadsOnOneDPAS]) {
            FilteredReadyList = focusLoadsOnOneDPAS(FilteredReadyList);
          }

          // If we have several nodes with the same regpressure, choose the one with the highest MaxWeight
          FilteredReadyList = getMaxWeightNodes(FilteredReadyList, C[Option::UseHighRPWeight] == 1);

          Node = getFirstNode(FilteredReadyList);

          // Don't clone if we are choosing by RP
          CanClone = false;
        }

#ifdef _DEBUG
        IGC_ASSERT(std::find(ReadyList.begin(), ReadyList.end(), Node) != ReadyList.end());
#endif
        IGC_ASSERT(Node != nullptr);

        std::string ChoosingMode = ChooseByRP ? "RP" : "MW";
        ChoosingMode += CanClone ? "*" : "";
        std::string Info = formatDebugInfo(RT.getCurrentPressure(), RT.estimate(Node->I), ChoosingMode,
                                           getVectorShuffleString(Node->I, VSA, RCA));
        PrintDump(Info);
        Node->print(*LogStream);

        ReadyDecisionKind DecisionKind =
            ChooseByRP ? ReadyDecisionKind::RegisterPressure : ReadyDecisionKind::MaxWeight;
        return std::make_tuple(Node, CanClone, DecisionKind);
      }
    }

    bool needToClone(InstructionNode *Node, bool checkMinInterval = true) {
      if (!is2dBlockRead(Node->I)) {
        return false;
      }
      auto Uses = RT.getRealUses(Node->I);
      if (Uses.size() == 0) {
        return false;
      }

      if (checkMinInterval) {
        return RefLiveIntervals[Node->I] > C[Option::MinLiveIntervalForCloning];
      }

      return true;
    }
  };
};

class FunctionScheduler {
  using CandidateInfo = BBScheduler::ScheduleCandidate;

  enum class SelectionKind {
    Original,
    Generated,
    GreedyRPFallback,
  };

  enum class SelectionReason {
    Unknown,
    LowPressure,
    RPWithinThreshold,
    SameOccupancyBetter,
    HigherGRFTargetPromoted,
    HigherTargetNoFit,
    HigherTargetNotBetter,
    HigherTargetPromotionRejected,
    TargetsExhaustedRPAboveThreshold,
    OriginalOrderFitsWithNoSpills,
    LastGRFTargetGreedyRP,
    GreedyRPRejected,
  };

  enum class BlockOutcome {
    CommittedChanged,
    CommittedUnchanged,
    KeptOriginalFits,
    KeptOriginalGreedyRPRejected,
    KeptOriginalEmptyOrder,
    SkippedNoSpillPossible,
    SkippedBelowThreshold,
  };

  struct GRFTargetResult {
    unsigned GRFTargetIndex = 0;
    unsigned RequiredGRFTargetIndex = 0;
    bool HasRequiredGRFTarget = false;
    CandidateInfo ScheduleInfo;
  };

  struct Selection {
    SelectionKind Kind = SelectionKind::Original;
    SelectionReason Reason = SelectionReason::Unknown;
    GRFTargetResult *Result = nullptr;
    unsigned RequiredGRFTargetIndex = 0;
  };

  struct BlockState {
    BasicBlock *BB = nullptr;
    std::unique_ptr<BBScheduler> Scheduler;
    BBScheduler::OriginalScheduleInfo Original;
    unsigned AdmissionGRFTargetIndex = 0;
    unsigned Index = 0;
    unsigned TraversalIndex = 0;
    BBScheduler::CommitResult Commit;
    bool CommitPerformed = false;
    std::vector<std::unique_ptr<GRFTargetResult>> Candidates;
    Selection SelectedSchedule;
  };

  static BlockOutcome classifyOutcome(const BlockState &State) {
    // Mirrors the checks in BBScheduler::shouldSkipScheduling.
    if (State.SelectedSchedule.Reason == SelectionReason::LowPressure)
      return !State.Original.CanHaveSpills && IGC_IS_FLAG_DISABLED(EnableCodeSchedulingIfNoSpills)
                 ? BlockOutcome::SkippedNoSpillPossible
                 : BlockOutcome::SkippedBelowThreshold;
    if (State.CommitPerformed)
      return State.Commit.OrderChanged ? BlockOutcome::CommittedChanged : BlockOutcome::CommittedUnchanged;
    if (State.SelectedSchedule.Reason == SelectionReason::OriginalOrderFitsWithNoSpills)
      return BlockOutcome::KeptOriginalFits;
    if (State.SelectedSchedule.Reason == SelectionReason::GreedyRPRejected)
      return BlockOutcome::KeptOriginalGreedyRPRejected;
    return BlockOutcome::KeptOriginalEmptyOrder;
  }

  static const char *blockOutcomeName(BlockOutcome Outcome) {
    switch (Outcome) {
    case BlockOutcome::CommittedChanged:
      return "committed-changed";
    case BlockOutcome::CommittedUnchanged:
      return "committed-unchanged";
    case BlockOutcome::KeptOriginalFits:
      return "kept-original-fits";
    case BlockOutcome::KeptOriginalGreedyRPRejected:
      return "kept-original-greedy-rp-rejected";
    case BlockOutcome::KeptOriginalEmptyOrder:
      return "kept-original-empty-order";
    case BlockOutcome::SkippedNoSpillPossible:
      return "skipped-no-spill-possible";
    case BlockOutcome::SkippedBelowThreshold:
      return "skipped-below-threshold";
    }
    IGC_ASSERT_UNREACHABLE();
    return "kept-original-empty-order";
  }

  struct FloorIncrease {
    unsigned FromGRF = 0;
    unsigned ToGRF = 0;
    unsigned BlockIndex = 0;
    bool DuringReevaluation = false;
  };

  struct DecisionCounts {
    uint64_t MW = 0;
    uint64_t RP = 0;
    uint64_t ImmediateOverride = 0;

    uint64_t ordinary() const { return MW + RP; }
  };

public:
  FunctionScheduler(Function &F, IGCLivenessAnalysisRunner *RPE, IGCFunctionExternalRegPressureAnalysis *FRPE,
                    AAResults *AA, VectorShuffleAnalysis *VSA, RematChainsAnalysis *RCA, CodeGenContext *CTX,
                    const SchedulingConfig &Config, llvm::ArrayRef<SchedulingGRFTarget> AutoGRFTargets,
                    llvm::raw_ostream *LogStream, GenXFunctionGroupAnalysis *FGA)
      : F(F), RPE(RPE), FRPE(FRPE), AA(AA), VSA(VSA), RCA(RCA), CTX(CTX), Config(Config),
        AutoGRF(!AutoGRFTargets.empty()), GRFTargets(AutoGRFTargets.begin(), AutoGRFTargets.end()),
        LogStream(LogStream), FGA(FGA) {}

  bool schedule() {
    // Automatic budgets delay IR changes until the shared GRF target floor is settled.
    // Fixed/default budgets preserve function-order, per-block commits.
    //
    // collect DPAS blocks
    //   +-- none --> unchanged
    //   +-- fixed/default --> for each block in function order:
    //   |                      analyze -> select -> commit -> release graph
    //   `-- automatic --> analyze during collection; sort by incoming pressure
    //                       |
    //                       v
    //                select from max(admission GRF target, function floor)
    //                       |
    //                required GRF target raises floor?
    //                  +-- yes --> raise floor; re-evaluate processed blocks
    //                  |           (repeat if floor rises again)
    //                  |                         |
    //                  `-- no -------------------+
    //                                            |
    //                                            v
    //                              more blocks? -- yes --> select next block
    //                                           `-- no --> commit retained orders
    // Low-pressure skips are not re-evaluated; other orders change only if
    // shouldReplaceAfterFloorIncrease accepts the replacement.
    collectBlocks();
    if (Blocks.empty())
      return false;

    if (AutoGRF) {
      PrintDump("Auto GRF scheduling: enabled\n");
      PrintDump("Auto GRF admission percent: " << IGC_GET_FLAG_VALUE(CodeSchedulingAutoVRTAdmissionPercent) << "\n");
      PrintDump("Auto GRF acceptable RP-decision percent: "
                << IGC_GET_FLAG_VALUE(CodeSchedulingAutoVRTAcceptableRPDecisionPercent) << "\n");
      PrintDump("Auto GRF targets:");
      for (const SchedulingGRFTarget &GRFTarget : GRFTargets)
        PrintDump(" {" << GRFTarget.NumGRF << " GRF, " << GRFTarget.ThreadsPerEU << " threads}");
      PrintDump("\n");

      PrintDump("Auto GRF block traversal:");
      for (const BlockState &State : Blocks)
        PrintDump(" {" << blockName(State.BB) << ", initialRP=" << State.Original.InitialPressure << "}");
      PrintDump("\n");
    } else {
      PrintDump("Auto GRF scheduling: disabled\n");
      PrintDump("Fixed GRF scheduling: grf=" << getNumGRFPerThreadForDump() << "\n");
    }

    bool Changed = false;
    unsigned GRFTargetFloorIndex = 0;
    for (unsigned BlockIndex = 0; BlockIndex < Blocks.size(); BlockIndex++) {
      BlockState &State = Blocks[BlockIndex];
      if (!AutoGRF) {
        PrintDump("Scheduling basic block " << blockName(State.BB) << "\n");
        analyzeBlock(State);
        if (GRFTargets.empty())
          GRFTargets.push_back({static_cast<unsigned>(State.Original.NumGRF), 0});
      }
      unsigned StartGRFTargetIndex = std::max(State.AdmissionGRFTargetIndex, GRFTargetFloorIndex);
      if (StartGRFTargetIndex > State.AdmissionGRFTargetIndex) {
        PrintDump("Auto GRF skipped GRF targets for " << blockName(State.BB) << ": [0, " << StartGRFTargetIndex
                                                      << ") because of function GRF target floor\n");
      }

      State.SelectedSchedule = selectBlockSchedule(State, StartGRFTargetIndex);
      if (!AutoGRF) {
        PrintDump("Fixed GRF selected: block="
                  << blockName(State.BB) << ", kind=" << selectionKindName(State.SelectedSchedule.Kind)
                  << ", reason=" << selectionReasonName(State.SelectedSchedule.Reason) << "\n");
        Changed |= commitBlock(State);
        // Fixed budgets never revisit blocks; release the graph before the next block.
        State.Scheduler.reset();
        if (IGC_IS_FLAG_DISABLED(DumpCodeScheduling)) {
          State.SelectedSchedule = {};
          State.Candidates.clear();
          State.Original.Order.clear();
        }
        continue;
      }
      printSelection(State, "selected");

      if (State.SelectedSchedule.RequiredGRFTargetIndex > GRFTargetFloorIndex) {
        unsigned PreviousFloor = GRFTargetFloorIndex;
        GRFTargetFloorIndex = State.SelectedSchedule.RequiredGRFTargetIndex;
        FloorIncreases.push_back(
            {GRFTargets[PreviousFloor].NumGRF, GRFTargets[GRFTargetFloorIndex].NumGRF, State.Index, false});
        PrintDump("Auto GRF target floor increased: " << GRFTargets[PreviousFloor].NumGRF << " -> "
                                                      << GRFTargets[GRFTargetFloorIndex].NumGRF << " GRF by "
                                                      << blockName(State.BB) << "\n");
        reevaluateProcessedBlocks(BlockIndex, GRFTargetFloorIndex);
      }
    }

    if (!AutoGRF)
      return Changed;

    int32_t MaxPressure = 0;
    PrintDump("FunctionRPDecisionPercent = [\n");
    for (const BlockState &State : Blocks) {
      DecisionCounts Counts = getDecisionCounts(State.SelectedSchedule);
      uint64_t Ordinary = Counts.ordinary();
      uint64_t Percent = Ordinary == 0 ? 0 : 100 * Counts.RP / Ordinary;
      PrintDump("  {block=" << blockName(State.BB) << ", RPDecisions=" << Counts.RP
                            << ", OrdinaryDecisions=" << Ordinary << ", percent=" << Percent
                            << ", kind=" << selectionKindName(State.SelectedSchedule.Kind) << "}\n");
      MaxPressure = std::max(MaxPressure, getMaxPressure(State));
    }
    PrintDump("]\n");
    PrintDump("Auto GRF final GRF target floor: " << GRFTargets[GRFTargetFloorIndex].NumGRF << " GRF\n");
    PrintDump("Auto GRF retained maximum pressure: " << MaxPressure << "\n");

    FinalGRFTargetFloorIndex = GRFTargetFloorIndex;
    HasFinalGRFTargetFloor = true;
    for (BlockState &State : Blocks) {
      Changed |= commitBlock(State);
      State.Scheduler.reset();
      State.Original.Order.clear();
      for (auto &Candidate : State.Candidates) {
        if (!Candidate)
          continue;
        Candidate->ScheduleInfo.Order.clear();
        Candidate->ScheduleInfo.GreedyRPOrder.clear();
      }
    }
    if (IGC_IS_FLAG_DISABLED(DumpCodeScheduling))
      Blocks.clear();
    return Changed;
  }

  std::string dumpYAML();

private:
  Function &F;
  IGCLivenessAnalysisRunner *RPE;
  IGCFunctionExternalRegPressureAnalysis *FRPE;
  AAResults *AA;
  VectorShuffleAnalysis *VSA;
  RematChainsAnalysis *RCA;
  CodeGenContext *CTX;
  SchedulingConfig Config;
  const bool AutoGRF;
  llvm::SmallVector<SchedulingGRFTarget, 4> GRFTargets;
  llvm::raw_ostream *LogStream;
  GenXFunctionGroupAnalysis *FGA;
  unsigned FinalGRFTargetFloorIndex = 0;
  bool HasFinalGRFTargetFloor = false;
  std::vector<BlockState> Blocks;
  std::vector<FloorIncrease> FloorIncreases;

  void analyzeBlock(BlockState &State) {
    State.Scheduler =
        std::make_unique<BBScheduler>(State.BB, RPE, FRPE, AA, VSA, RCA, CTX, &Config, LogStream, FGA, State.Index);
    State.Original = State.Scheduler->analyzeOriginalSchedule(!AutoGRF);
  }

  bool commitBlock(BlockState &State) {
    llvm::ArrayRef<Instruction *> Order;
    switch (State.SelectedSchedule.Kind) {
    case SelectionKind::Original:
      return false;
    case SelectionKind::Generated:
      Order = State.SelectedSchedule.Result->ScheduleInfo.Order;
      break;
    case SelectionKind::GreedyRPFallback:
      Order = State.SelectedSchedule.Result->ScheduleInfo.GreedyRPOrder;
      break;
    }
    if (Order.empty())
      return false;
    State.CommitPerformed = true;
    State.Commit = State.Scheduler->commitOrder(Order);
    return true;
  }

  unsigned getAdmissionGRFTargetIndex(int32_t MaxOriginalPressure) const {
    uint64_t AdmissionPercent = IGC_GET_FLAG_VALUE(CodeSchedulingAutoVRTAdmissionPercent);
    for (unsigned I = 0; I < GRFTargets.size(); I++) {
      uint64_t AdmissionLimit = static_cast<uint64_t>(GRFTargets[I].NumGRF) * AdmissionPercent / 100;
      if (static_cast<uint64_t>(std::max(MaxOriginalPressure, 0)) <= AdmissionLimit)
        return I;
    }
    return static_cast<unsigned>(GRFTargets.size() - 1);
  }

  void collectBlocks() {
    unsigned Index = 0;
    for (BasicBlock &BB : F) {
      unsigned BlockIndex = Index++;
      if (!llvm::any_of(BB, [](Instruction &I) { return isDPAS(&I); }))
        continue;

      BlockState State;
      State.BB = &BB;
      State.Index = BlockIndex;
      if (AutoGRF) {
        analyzeBlock(State);
        State.AdmissionGRFTargetIndex = getAdmissionGRFTargetIndex(State.Original.MaxPressure);
        PrintDump("Auto GRF original: block=" << blockName(State.BB) << ", initialRP=" << State.Original.InitialPressure
                                              << ", maxRP=" << State.Original.MaxPressure << ", admissionGRFTarget="
                                              << GRFTargets[State.AdmissionGRFTargetIndex].NumGRF << "\n");
      }
      State.Candidates.resize(AutoGRF ? GRFTargets.size() : 1);
      Blocks.push_back(std::move(State));
    }

    if (AutoGRF) {
      std::stable_sort(Blocks.begin(), Blocks.end(), [](const BlockState &A, const BlockState &B) {
        return A.Original.InitialPressure > B.Original.InitialPressure;
      });
    }
    for (unsigned Index = 0; Index < Blocks.size(); ++Index)
      Blocks[Index].TraversalIndex = Index;
  }

  GRFTargetResult &getCandidate(BlockState &State, unsigned GRFTargetIndex) {
    if (State.Candidates[GRFTargetIndex])
      return *State.Candidates[GRFTargetIndex];

    auto Candidate = std::make_unique<GRFTargetResult>();
    Candidate->GRFTargetIndex = GRFTargetIndex;
    if (AutoGRF)
      PrintDump("Scheduling basic block " << blockName(State.BB) << " for automatic GRF target "
                                          << GRFTargets[GRFTargetIndex].NumGRF << " GRF\n");
    Candidate->ScheduleInfo =
        State.Scheduler->buildCandidate(GRFTargets[GRFTargetIndex].NumGRF, State.Original, AutoGRF);

    uint64_t Ordinary = Candidate->ScheduleInfo.MWDecisions + Candidate->ScheduleInfo.RPDecisions;
    uint64_t Percent = Ordinary == 0 ? 0 : 100 * Candidate->ScheduleInfo.RPDecisions / Ordinary;
    const char *Kind = "Mixed";
    if (Candidate->ScheduleInfo.Kind == BBScheduler::ScheduleKind::MaxWeightOnly)
      Kind = "MaxWeightOnly";
    else if (Candidate->ScheduleInfo.Kind == BBScheduler::ScheduleKind::RegisterPressureOnly)
      Kind = "RegisterPressureOnly";
    if (AutoGRF) {
      PrintDump("Auto GRF candidate: block=" << blockName(State.BB)
                                             << ", grfTarget=" << GRFTargets[GRFTargetIndex].NumGRF
                                             << ", fitsWithNoSpills=" << Candidate->ScheduleInfo.HasCandidate);
      if (!Candidate->ScheduleInfo.HasCandidate && IGC_IS_FLAG_DISABLED(CodeSchedulingForceMWOnly) &&
          IGC_IS_FLAG_DISABLED(CodeSchedulingForceRPOnly)) {
        PrintDump(", no fitting schedule found, GreedyRPMaxRP=" << Candidate->ScheduleInfo.GreedyRPMaxPressure << "\n");
      } else {
        PrintDump(", maxRP=" << Candidate->ScheduleInfo.MaxPressure << ", MW=" << Candidate->ScheduleInfo.MWDecisions
                             << ", RP=" << Candidate->ScheduleInfo.RPDecisions
                             << ", ImOverride=" << Candidate->ScheduleInfo.ImmediateOverrideDecisions
                             << ", RP%=" << Percent << ", kind=" << Kind << "\n");
      }
    }

    State.Candidates[GRFTargetIndex] = std::move(Candidate);
    return *State.Candidates[GRFTargetIndex];
  }

  static DecisionCounts getCandidateDecisionCounts(const CandidateInfo &ScheduleInfo) {
    return {ScheduleInfo.MWDecisions, ScheduleInfo.RPDecisions, ScheduleInfo.ImmediateOverrideDecisions};
  }

  static bool isRPDecisionRatioAtMost(const DecisionCounts &Counts, uint64_t ThresholdPercent) {
    uint64_t Ordinary = Counts.ordinary();
    return Ordinary == 0 || 100 * Counts.RP <= ThresholdPercent * Ordinary;
  }

  static bool hasLowerRPDecisionRatio(const DecisionCounts &New, const DecisionCounts &Old) {
    uint64_t NewDenominator = std::max<uint64_t>(New.ordinary(), 1);
    uint64_t OldDenominator = std::max<uint64_t>(Old.ordinary(), 1);
    return New.RP * OldDenominator < Old.RP * NewDenominator;
  }

  static bool hasMinimumRPDecisionImprovement(const DecisionCounts &New, const DecisionCounts &Old,
                                              uint64_t MinimumPercentagePoints) {
    uint64_t NewDenominator = std::max<uint64_t>(New.ordinary(), 1);
    uint64_t OldDenominator = std::max<uint64_t>(Old.ordinary(), 1);
    uint64_t OldScaled = Old.RP * NewDenominator;
    uint64_t NewScaled = New.RP * OldDenominator;
    if (NewScaled >= OldScaled)
      return false;
    return 100 * (OldScaled - NewScaled) >= MinimumPercentagePoints * OldDenominator * NewDenominator;
  }

  bool shouldPromote(const DecisionCounts &NewCounts, int32_t NewMaxPressure, const DecisionCounts &OldCounts,
                     unsigned NewRequiredGRFTargetIndex) const {
    if (!hasMinimumRPDecisionImprovement(NewCounts, OldCounts,
                                         IGC_GET_FLAG_VALUE(CodeSchedulingAutoVRTPromotionRPImprovementPercent)))
      return false;

    uint64_t UtilizationPercent = IGC_GET_FLAG_VALUE(CodeSchedulingAutoVRTPromotionMinTargetUtilizationPercent);
    return 100 * static_cast<uint64_t>(std::max(NewMaxPressure, 0)) >=
           UtilizationPercent * GRFTargets[NewRequiredGRFTargetIndex].NumGRF;
  }

  unsigned findRequiredGRFTargetIndex(BlockState &State, GRFTargetResult &Candidate, unsigned StartGRFTargetIndex) {
    for (unsigned I = StartGRFTargetIndex; I < Candidate.GRFTargetIndex; I++) {
      if (State.Scheduler->scheduleFitsWithNoSpills(Candidate.ScheduleInfo.Order, GRFTargets[I].NumGRF))
        return I;
    }
    return Candidate.GRFTargetIndex;
  }

  Selection selectBlockSchedule(BlockState &State, unsigned StartGRFTargetIndex) {
    // Select an order and its required GRF target without reordering the block.
    // A candidate can require a smaller GRF target than the one used to build it.
    //
    // legacy low-pressure skip applies?
    //   +-- yes --> keep original; determine its GRF target floor in automatic mode
    //   `-- no
    //       |
    //       v
    //   get/build candidate at current GRF target
    //     +-- none --> best exists? -- yes --> return best
    //     |                        `-- no --> next GRF target
    //     `-- candidate
    //           +-- no best yet --> retain candidate
    //           `-- best exists --> lower RP ratio?
    //                                +-- no --> return best
    //                                `-- yes --> same/lower required GRF target,
    //                                            or promotion accepted?
    //                                              +-- no --> return best
    //                                              `-- yes --> retain candidate
    //
    //   retain candidate --> RP% <= acceptance threshold?
    //                          +-- yes --> return best
    //                          `-- no --> next GRF target
    //
    //   GRF targets exhausted --> best, else original fitting with no spills,
    //                         else permitted GreedyRP from the last GRF target, else original.
    // No-spill checks use the pressure estimate. Fixed-GRF overrides can
    // accept candidates that exceed the budget.
    // Fixed-GRF and legacy automatic-GRF paths preserve the low-pressure skip.
    // 512-GRF automatic-GRF platforms schedule low-pressure blocks by default.
    const bool ApplyLegacyLowPressureGate =
        !AutoGRF || (!CTX->platform.supports512GRFPerThread() && IGC_IS_FLAG_DISABLED(CodeSchedulingAutoGRFEager));
    if (State.Scheduler->shouldSkipScheduling(State.Original, ApplyLegacyLowPressureGate)) {
      if (!AutoGRF)
        return {SelectionKind::Original, SelectionReason::LowPressure, nullptr, StartGRFTargetIndex};
      // Retained original orders still constrain the function's GRF target floor.
      unsigned RequiredGRFTargetIndex = StartGRFTargetIndex;
      while (
          RequiredGRFTargetIndex + 1 < GRFTargets.size() &&
          !State.Scheduler->scheduleFitsWithNoSpills(State.Original.Order, GRFTargets[RequiredGRFTargetIndex].NumGRF))
        RequiredGRFTargetIndex++;
      return {SelectionKind::Original, SelectionReason::LowPressure, nullptr, RequiredGRFTargetIndex};
    }

    GRFTargetResult *BestCandidate = nullptr;
    unsigned BestRequiredGRFTargetIndex = StartGRFTargetIndex;
    SelectionReason BestReason = SelectionReason::TargetsExhaustedRPAboveThreshold;
    unsigned LastAttemptedGRFTargetIndex = StartGRFTargetIndex;

    for (unsigned GRFTargetIndex = StartGRFTargetIndex; GRFTargetIndex < GRFTargets.size(); GRFTargetIndex++) {
      GRFTargetResult &Candidate = getCandidate(State, GRFTargetIndex);
      LastAttemptedGRFTargetIndex = GRFTargetIndex;

      if (!Candidate.ScheduleInfo.HasCandidate) {
        if (BestCandidate)
          return {SelectionKind::Generated, SelectionReason::HigherTargetNoFit, BestCandidate,
                  BestRequiredGRFTargetIndex};
        continue;
      }

      unsigned RequiredGRFTargetIndex = findRequiredGRFTargetIndex(State, Candidate, StartGRFTargetIndex);
      Candidate.RequiredGRFTargetIndex = RequiredGRFTargetIndex;
      Candidate.HasRequiredGRFTarget = true;
      DecisionCounts NewCounts = getCandidateDecisionCounts(Candidate.ScheduleInfo);
      if (!BestCandidate) {
        BestCandidate = &Candidate;
        BestRequiredGRFTargetIndex = RequiredGRFTargetIndex;
        BestReason = SelectionReason::TargetsExhaustedRPAboveThreshold;
        if (isRPDecisionRatioAtMost(NewCounts, IGC_GET_FLAG_VALUE(CodeSchedulingAutoVRTAcceptableRPDecisionPercent)))
          return {SelectionKind::Generated, SelectionReason::RPWithinThreshold, BestCandidate,
                  BestRequiredGRFTargetIndex};
        continue;
      }

      DecisionCounts BestCounts = getCandidateDecisionCounts(BestCandidate->ScheduleInfo);
      if (!hasLowerRPDecisionRatio(NewCounts, BestCounts))
        return {SelectionKind::Generated, SelectionReason::HigherTargetNotBetter, BestCandidate,
                BestRequiredGRFTargetIndex};

      if (RequiredGRFTargetIndex <= BestRequiredGRFTargetIndex) {
        BestCandidate = &Candidate;
        BestRequiredGRFTargetIndex = RequiredGRFTargetIndex;
        BestReason = SelectionReason::SameOccupancyBetter;
      } else if (shouldPromote(NewCounts, Candidate.ScheduleInfo.MaxPressure, BestCounts, RequiredGRFTargetIndex)) {
        BestCandidate = &Candidate;
        BestRequiredGRFTargetIndex = RequiredGRFTargetIndex;
        BestReason = SelectionReason::HigherGRFTargetPromoted;
      } else {
        return {SelectionKind::Generated, SelectionReason::HigherTargetPromotionRejected, BestCandidate,
                BestRequiredGRFTargetIndex};
      }

      if (isRPDecisionRatioAtMost(NewCounts, IGC_GET_FLAG_VALUE(CodeSchedulingAutoVRTAcceptableRPDecisionPercent)))
        return {SelectionKind::Generated, BestReason, BestCandidate, BestRequiredGRFTargetIndex};
    }

    if (BestCandidate)
      return {SelectionKind::Generated, BestReason, BestCandidate, BestRequiredGRFTargetIndex};

    for (unsigned GRFTargetIndex = StartGRFTargetIndex; GRFTargetIndex <= LastAttemptedGRFTargetIndex;
         GRFTargetIndex++) {
      GRFTargetResult &Candidate = *State.Candidates[GRFTargetIndex];
      if (Candidate.ScheduleInfo.OriginalFitsWithNoSpills) {
        Candidate.RequiredGRFTargetIndex = GRFTargetIndex;
        Candidate.HasRequiredGRFTarget = true;
        return {SelectionKind::Original, SelectionReason::OriginalOrderFitsWithNoSpills, &Candidate, GRFTargetIndex};
      }
    }

    GRFTargetResult &LastResult = *State.Candidates[LastAttemptedGRFTargetIndex];
    if (!LastResult.ScheduleInfo.GreedyRPOrder.empty()) {
      return {SelectionKind::GreedyRPFallback, SelectionReason::LastGRFTargetGreedyRP, &LastResult,
              LastAttemptedGRFTargetIndex};
    }
    return {SelectionKind::Original, SelectionReason::GreedyRPRejected, &LastResult, LastAttemptedGRFTargetIndex};
  }

  DecisionCounts getDecisionCounts(const Selection &Selected) const {
    if (!Selected.Result || Selected.Kind == SelectionKind::Original)
      return {};
    const CandidateInfo &ScheduleInfo = Selected.Result->ScheduleInfo;
    if (Selected.Kind == SelectionKind::Generated)
      return getCandidateDecisionCounts(ScheduleInfo);
    return {ScheduleInfo.GreedyRPMWDecisions, ScheduleInfo.GreedyRPRPDecisions,
            ScheduleInfo.GreedyRPImmediateOverrideDecisions};
  }

  int32_t getSelectionMaxPressure(const Selection &Selected, const BBScheduler::OriginalScheduleInfo &Original) const {
    if (!Selected.Result || Selected.Kind == SelectionKind::Original)
      return Original.MaxPressure;
    if (Selected.Kind == SelectionKind::Generated)
      return Selected.Result->ScheduleInfo.MaxPressure;
    return Selected.Result->ScheduleInfo.GreedyRPMaxPressure;
  }

  int32_t getMaxPressure(const BlockState &State) const {
    return getSelectionMaxPressure(State.SelectedSchedule, State.Original);
  }

  bool shouldReplaceAfterFloorIncrease(const BlockState &State, const Selection &NewSelection,
                                       unsigned GRFTargetFloorIndex) const {
    const Selection &OldSelection = State.SelectedSchedule;
    if (NewSelection.Kind == OldSelection.Kind && NewSelection.Result == OldSelection.Result)
      return false;

    if (NewSelection.Kind == SelectionKind::Original)
      return OldSelection.Kind == SelectionKind::GreedyRPFallback;
    if (NewSelection.Kind == SelectionKind::GreedyRPFallback)
      return false;

    DecisionCounts NewCounts = getDecisionCounts(NewSelection);
    if (OldSelection.Kind == SelectionKind::Original) {
      if (NewSelection.RequiredGRFTargetIndex > GRFTargetFloorIndex)
        return false;
      return isRPDecisionRatioAtMost(NewCounts, IGC_GET_FLAG_VALUE(CodeSchedulingAutoVRTAcceptableRPDecisionPercent));
    }

    DecisionCounts OldCounts = getDecisionCounts(OldSelection);
    if (!hasLowerRPDecisionRatio(NewCounts, OldCounts))
      return false;
    if (NewSelection.RequiredGRFTargetIndex <= GRFTargetFloorIndex)
      return true;

    return shouldPromote(NewCounts, getSelectionMaxPressure(NewSelection, State.Original), OldCounts,
                         NewSelection.RequiredGRFTargetIndex);
  }

  void reevaluateProcessedBlocks(unsigned LastProcessedBlockIndex, unsigned &GRFTargetFloorIndex) {
    bool FloorIncreased = false;
    do {
      FloorIncreased = false;
      for (unsigned BlockIndex = 0; BlockIndex <= LastProcessedBlockIndex; BlockIndex++) {
        BlockState &State = Blocks[BlockIndex];
        if (State.SelectedSchedule.Reason == SelectionReason::LowPressure ||
            (State.SelectedSchedule.Result && State.SelectedSchedule.Result->GRFTargetIndex >= GRFTargetFloorIndex))
          continue;

        PrintDump("Auto GRF re-evaluating " << blockName(State.BB) << " from GRF target floor "
                                            << GRFTargets[GRFTargetFloorIndex].NumGRF << " GRF\n");
        Selection NewSelection = selectBlockSchedule(State, GRFTargetFloorIndex);
        if (!shouldReplaceAfterFloorIncrease(State, NewSelection, GRFTargetFloorIndex)) {
          printSelection(State, "retained after re-evaluation");
          continue;
        }

        State.SelectedSchedule = NewSelection;
        printSelection(State, "replaced after re-evaluation");
        if (State.SelectedSchedule.RequiredGRFTargetIndex > GRFTargetFloorIndex) {
          unsigned PreviousFloor = GRFTargetFloorIndex;
          GRFTargetFloorIndex = State.SelectedSchedule.RequiredGRFTargetIndex;
          FloorIncreases.push_back(
              {GRFTargets[PreviousFloor].NumGRF, GRFTargets[GRFTargetFloorIndex].NumGRF, State.Index, true});
          PrintDump("Auto GRF target floor increased during re-evaluation: "
                    << GRFTargets[PreviousFloor].NumGRF << " -> " << GRFTargets[GRFTargetFloorIndex].NumGRF
                    << " GRF by " << blockName(State.BB) << "\n");
          FloorIncreased = true;
          break;
        }
      }
    } while (FloorIncreased);
  }

  static const char *selectionReasonName(SelectionReason Reason) {
    switch (Reason) {
    case SelectionReason::Unknown:
      IGC_ASSERT_MESSAGE(false, "Selection reason is not initialized");
      return "unknown";
    case SelectionReason::LowPressure:
      return "low-pressure";
    case SelectionReason::RPWithinThreshold:
      return "rp-within-threshold";
    case SelectionReason::SameOccupancyBetter:
      return "same-occupancy-better";
    case SelectionReason::HigherGRFTargetPromoted:
      return "higher-grf-target-promoted";
    case SelectionReason::HigherTargetNoFit:
      return "higher-target-no-fit";
    case SelectionReason::HigherTargetNotBetter:
      return "higher-target-not-better";
    case SelectionReason::HigherTargetPromotionRejected:
      return "higher-target-promotion-rejected";
    case SelectionReason::TargetsExhaustedRPAboveThreshold:
      return "targets-exhausted-rp-above-threshold";
    case SelectionReason::OriginalOrderFitsWithNoSpills:
      return "original-order-fits-with-no-spills";
    case SelectionReason::LastGRFTargetGreedyRP:
      return "last-grf-target-greedy-rp";
    case SelectionReason::GreedyRPRejected:
      return "greedy-rp-rejected";
    }
    IGC_ASSERT_MESSAGE(false, "Unknown automatic GRF selection reason");
    return "unknown";
  }

  static const char *selectionKindName(SelectionKind Kind) {
    switch (Kind) {
    case SelectionKind::Original:
      return "original";
    case SelectionKind::Generated:
      return "generated";
    case SelectionKind::GreedyRPFallback:
      return "greedy-rp-fallback";
    }
    IGC_ASSERT_UNREACHABLE();
    return "original";
  }

  // The budget the pass schedules against on the fixed-GRF path, including the tracker's default.
  int32_t getNumGRFPerThreadForDump() {
    int32_t NumGRF = static_cast<int32_t>(CTX->getNumGRFPerThread(false, &F));
    if (!AutoGRF && NumGRF == 0)
      NumGRF = Config.get(SchedulingConfig::Option::DefaultNumGRF);
    return NumGRF;
  }

  void printSelection(const BlockState &State, const char *Action) const {
    const Selection &Selected = State.SelectedSchedule;
    PrintDump("Auto GRF " << Action << ": block=" << blockName(State.BB)
                          << ", requiredGRFTarget=" << GRFTargets[Selected.RequiredGRFTargetIndex].NumGRF
                          << ", reason=" << selectionReasonName(Selected.Reason));
    if (Selected.Result && Selected.Kind != SelectionKind::Original)
      PrintDump(", constructionGRFTarget=" << GRFTargets[Selected.Result->GRFTargetIndex].NumGRF);
    PrintDump(", kind=" << selectionKindName(Selected.Kind));
    PrintDump("\n");
  }
};

std::string FunctionScheduler::dumpYAML() {
  std::string Out;
  Out.reserve(32768);
  auto Append = [&](unsigned Indent, const std::string &Text) { appendYAMLLine(Out, Indent, Text); };
  auto Boolean = [](bool Value) { return Value ? "true" : "false"; };
  auto ScheduleKindName = [](BBScheduler::ScheduleKind Kind) {
    switch (Kind) {
    case BBScheduler::ScheduleKind::MaxWeightOnly:
      return "max-weight-only";
    case BBScheduler::ScheduleKind::RegisterPressureOnly:
      return "register-pressure-only";
    case BBScheduler::ScheduleKind::Mixed:
      return "mixed";
    }
    IGC_ASSERT_UNREACHABLE();
    return "mixed";
  };
  auto CandidateSourceName = [](BBScheduler::CandidateSource Source) {
    switch (Source) {
    case BBScheduler::CandidateSource::None:
      return "null";
    case BBScheduler::CandidateSource::GreedyMW:
      return "greedy-mw";
    case BBScheduler::CandidateSource::Checkpoint:
      return "checkpoint";
    case BBScheduler::CandidateSource::ForcedMW:
      return "forced-mw";
    case BBScheduler::CandidateSource::ForcedRP:
      return "forced-rp";
    }
    IGC_ASSERT_UNREACHABLE();
    return "null";
  };

  Append(0, "---");
  Append(0, "function: " + quoteYAMLString(F.getName()));
  Append(0, "grf_policy: {mode: " + std::string(AutoGRF ? "auto" : "fixed") +
                ", num_grf_per_thread: " + std::to_string(getNumGRFPerThreadForDump()) + "}");

  if (AutoGRF || (!Blocks.empty() && !GRFTargets.empty())) {
    Append(0, "targets:");
    for (const SchedulingGRFTarget &Target : GRFTargets) {
      std::string Threads = AutoGRF ? std::to_string(Target.ThreadsPerEU) : "null";
      Append(2, "- {grf: " + std::to_string(Target.NumGRF) + ", threads_per_eu: " + Threads + "}");
    }
  } else {
    Append(0, "targets: []");
  }

  Append(0, "config: {string: " + quoteYAMLString(Config.toString()) + "}");
  Append(0, "blocks_in_function: " + std::to_string(F.size()));

  if (Blocks.empty()) {
    Append(0, "blocks: []");
  } else {
    Append(0, "blocks:");
    for (const BlockState &State : Blocks) {
      // Reordering keeps the instructions of a block, so the counts match the scheduler input.
      unsigned Insts = 0, Phis = 0, Loads2D = 0, Prefetches2D = 0, DPAS = 0;
      for (Instruction &I : *State.BB) {
        if (isa<PHINode>(&I)) {
          ++Phis;
          continue;
        }
        ++Insts;
        Loads2D += is2dBlockRead(&I);
        Prefetches2D += is2dBlockPrefetch(&I);
        DPAS += isDPAS(&I);
      }
      Append(2, "- name: " + (State.BB->hasName() ? quoteYAMLString(State.BB->getName()) : "null"));
      Append(4, "index: " + std::to_string(State.Index));
      Append(4, "traversal: " + std::to_string(State.TraversalIndex));
      Append(4, "input: {insts: " + std::to_string(Insts) + ", phis: " + std::to_string(Phis) +
                    ", loads_2d: " + std::to_string(Loads2D) + ", prefetches_2d: " + std::to_string(Prefetches2D) +
                    ", dpas: " + std::to_string(DPAS) + "}");
      std::string AdmissionGRF = AutoGRF ? std::to_string(GRFTargets[State.AdmissionGRFTargetIndex].NumGRF) : "null";
      Append(4, "original: {initial_pressure_grf: " + std::to_string(State.Original.InitialPressure) +
                    ", max_pressure_grf: " + std::to_string(State.Original.MaxPressure) +
                    ", admission_target_grf: " + AdmissionGRF + "}");

      std::vector<const GRFTargetResult *> Targets;
      for (const auto &Candidate : State.Candidates) {
        if (Candidate)
          Targets.push_back(Candidate.get());
      }
      if (Targets.empty()) {
        Append(4, "targets: []");
      } else {
        Append(4, "targets:");
        for (const GRFTargetResult *Candidate : Targets) {
          const CandidateInfo &ScheduleInfo = Candidate->ScheduleInfo;
          const bool Fits = ScheduleInfo.HasCandidate;
          std::string RequiredGRF =
              Candidate->HasRequiredGRFTarget && Candidate->RequiredGRFTargetIndex < GRFTargets.size()
                  ? std::to_string(GRFTargets[Candidate->RequiredGRFTargetIndex].NumGRF)
                  : "null";
          std::string Flow = "- {grf: " + std::to_string(GRFTargets[Candidate->GRFTargetIndex].NumGRF) +
                             ", fits: " + Boolean(Fits) + ", source: " + CandidateSourceName(ScheduleInfo.Source) +
                             ", attempts: " + std::to_string(ScheduleInfo.Attempts);
          Flow += ", attempt_limit_reached: ";
          Flow += Boolean(ScheduleInfo.AttemptLimitReached);
          Flow += ", abandoned_checkpoints: " + std::to_string(ScheduleInfo.AbandonedCheckpoints);
          Flow += ", max_pressure_grf: ";
          Flow += Fits ? std::to_string(ScheduleInfo.MaxPressure) : "null";
          Flow += ", kind: ";
          Flow += Fits ? ScheduleKindName(ScheduleInfo.Kind) : "null";
          Flow += ", mw: ";
          Flow += Fits ? std::to_string(ScheduleInfo.MWDecisions) : "null";
          Flow += ", rp: ";
          Flow += Fits ? std::to_string(ScheduleInfo.RPDecisions) : "null";
          Flow += ", immediate_override: ";
          Flow += Fits ? std::to_string(ScheduleInfo.ImmediateOverrideDecisions) : "null";
          Flow += ", original_fits: ";
          Flow += Boolean(ScheduleInfo.OriginalFitsWithNoSpills);
          Flow += ", required_grf: " + RequiredGRF + ", higher_pressure_rejected: ";
          Flow += Boolean(ScheduleInfo.HigherPressureRejected);
          Flow += ", greedy_rp: ";
          if (!ScheduleInfo.HasGreedyRPMetrics) {
            Flow += "null";
          } else {
            Flow += "{max_pressure_grf: " + std::to_string(ScheduleInfo.GreedyRPMaxPressure) +
                    ", mw: " + std::to_string(ScheduleInfo.GreedyRPMWDecisions) +
                    ", rp: " + std::to_string(ScheduleInfo.GreedyRPRPDecisions) +
                    ", immediate_override: " + std::to_string(ScheduleInfo.GreedyRPImmediateOverrideDecisions) +
                    ", order_saved: " + Boolean(ScheduleInfo.GreedyRPOrderSaved) + "}";
          }
          Flow += "}";
          Append(6, Flow);
        }
      }

      const Selection &Selected = State.SelectedSchedule;
      std::string ConstructionGRF = Selected.Kind != SelectionKind::Original && Selected.Result
                                        ? std::to_string(GRFTargets[Selected.Result->GRFTargetIndex].NumGRF)
                                        : "null";
      Append(4, "selection: {kind: " + std::string(selectionKindName(Selected.Kind)) +
                    ", reason: " + selectionReasonName(Selected.Reason) + ", construction_grf: " + ConstructionGRF +
                    ", required_grf: " + std::to_string(GRFTargets[Selected.RequiredGRFTargetIndex].NumGRF) + "}");
      Append(4, "commit: {performed: " + std::string(Boolean(State.CommitPerformed)) + ", order_changed: " +
                    Boolean(State.Commit.OrderChanged) + ", moved: " + std::to_string(State.Commit.Moved) + "}");
      Append(4, "outcome: " + std::string(blockOutcomeName(classifyOutcome(State))));
    }
  }

  if (FloorIncreases.empty()) {
    Append(0, "floor_increases: []");
  } else {
    Append(0, "floor_increases:");
    for (const FloorIncrease &Increase : FloorIncreases)
      Append(2, "- {from_grf: " + std::to_string(Increase.FromGRF) + ", to_grf: " + std::to_string(Increase.ToGRF) +
                    ", block_index: " + std::to_string(Increase.BlockIndex) +
                    ", during_reevaluation: " + Boolean(Increase.DuringReevaluation) + "}");
  }

  std::string FinalFloor = HasFinalGRFTargetFloor && FinalGRFTargetFloorIndex < GRFTargets.size()
                               ? std::to_string(GRFTargets[FinalGRFTargetFloorIndex].NumGRF)
                               : "null";
  Append(0, "final_floor_grf: " + FinalFloor);

  return Out;
}

bool CodeScheduling::runOnFunction(Function &F) {
  if (skipFunction(F))
    return false;

  CTX = getAnalysis<CodeGenContextWrapper>().getCodeGenContext();
  if (CTX->type != ShaderType::OPENCL_SHADER)
    return false;

  if (IGC_IS_FLAG_ENABLED(DisableCodeScheduling))
    return false;

  SchedulingConfig Config;

  // Temporary:
  // Disable chain group head firing for legacy decompose (mode=1) unless
  // the user explicitly overrides via CodeSchedulingConfig.  Chain heads
  // help with newdecompose (mode=2) where loads remain as large 2D block
  // reads, but hurt with olddecompose where loads are pre-decomposed and
  // the scheduler's has lower flexibility to rearrange the loads.
  if (!IGC_IS_FLAG_SET(CodeSchedulingConfig) && IGC_GET_FLAG_VALUE(Decompose2DBlockFuncsMode) != 2) {
    Config.set(SchedulingConfig::Option::FireChainGroupHeads, 0);
  }

  if (IGC_IS_FLAG_ENABLED(DumpCodeScheduling)) {
    auto printGlobalSettings = [](llvm::raw_ostream &Settings) {
      for (const RegkeyState &Entry : getSchedulingRegkeyStates())
        Settings << Entry.Name << ": " << Entry.Value << " (" << (Entry.IsSet ? "set" : "default") << ")\n";
      Settings << "CodeSchedulingConfig: \"" << IGC_GET_REGKEYSTRING(CodeSchedulingConfig) << "\" ("
               << (IGC_IS_FLAG_SET(CodeSchedulingConfig) ? "set" : "default") << ")\n";
      Settings << "-----\n";
    };

    Log.clear();

    printGlobalSettings(*LogStream);
    Config.printOptions(LogStream);

    PrintDump("=====================================\n");
    PrintDump("Function " << F.getName() << "\n");
  }

  // Might be needed soon for heuristics

  // DT = &getAnalysis<DominatorTreeWrapperPass>().getDomTree();
  // LI = &getAnalysis<LoopInfoWrapperPass>().getLoopInfo();
  // AA = &getAnalysis<AAResultsWrapperPass>().getAAResults();
  AA = nullptr; // using alias information is not supported yet
  VSA = &getAnalysis<VectorShuffleAnalysis>();
  RCA = &getAnalysis<RematChainsAnalysis>();
  RPE = &getAnalysis<IGCLivenessAnalysis>().getLivenessRunner();
  FRPE = &getAnalysis<IGCFunctionExternalRegPressureAnalysis>();
  WI = &FRPE->getWIAnalysis(&F);
  FGA = getAnalysisIfAvailable<GenXFunctionGroupAnalysis>();

  const bool UseAutoGRFScheduling = CTX->getNumGRFPerThread(false, &F) == 0 && CTX->isAutoGRFSelectionEnabled(&F);
  llvm::SmallVector<SchedulingGRFTarget, 4> GRFTargets;
  if (UseAutoGRFScheduling)
    GRFTargets = buildAutoGRFTargets(*CTX);

  FunctionScheduler Scheduler(F, RPE, FRPE, AA, VSA, RCA, CTX, Config, GRFTargets, LogStream, FGA);
  bool Changed = Scheduler.schedule();

  if (IGC_IS_FLAG_ENABLED(DumpCodeScheduling) && IGC_IS_FLAG_DISABLED(PrintToConsole))
    dumpToFile(Log);

  IGC_ASSERT(false == verifyFunction(F, &dbgs()));

  // Refresh max_reg_pressure metadata
  // CodeScheduling preserves CFG and only reorders within BBs, so the cached
  // In/Out sets in RPE remain valid; we just need to re-walk per-BB pressure.
  if (Changed) {
    unsigned int SIMD = numLanes(IGC::bestGuessSIMDSize(CTX, &F, FGA));
    PressurePair MaxPressurePair = RPE->getMaxPressurePairForFunction(F, SIMD, WI);
    PressurePair ExternalPressure = FRPE->getExternalPressurePairForFunction(&F);
    RPE->publishNormalizedPressurePair(F, MaxPressurePair + ExternalPressure, SIMD);
  }

  if (IGC_IS_FLAG_ENABLED(DumpCodeScheduling)) {
    std::string Yaml = Scheduler.dumpYAML();
    if (IGC_IS_FLAG_ENABLED(PrintToConsole))
      llvm::outs() << Yaml;
    else
      dumpYAMLToFile(Yaml);
  }

  return Changed;
}

void CodeScheduling::dumpToFile(const std::string &Log) {
  auto Name = Debug::DumpName(IGC::Debug::GetShaderOutputName())
                  .Hash(CTX->hash)
                  .Type(CTX->type)
                  .Retry(CTX->m_retryManager->GetRetryId())
                  .Pass("scheduling")
                  .Extension("txt");
  IGC::Debug::DumpLock();
  std::ofstream OutputFile(Name.str(), std::ios_base::app);
  if (OutputFile.is_open()) {
    OutputFile << Log;
  }
  OutputFile.close();
  IGC::Debug::DumpUnlock();
}

void CodeScheduling::dumpYAMLToFile(const std::string &Yaml) {
  auto Name = Debug::DumpName(IGC::Debug::GetShaderOutputName())
                  .Hash(CTX->hash)
                  .Type(CTX->type)
                  .Retry(CTX->m_retryManager->GetRetryId())
                  .Pass("scheduling")
                  .Extension("yaml");
  IGC::Debug::DumpLock();
  const auto OpenMode = FirstYAMLDump ? std::ios_base::out : std::ios_base::app;
  FirstYAMLDump = false;
  std::ofstream OutputFile(Name.str(), OpenMode);
  if (OutputFile.is_open())
    OutputFile << Yaml;
  OutputFile.close();
  IGC::Debug::DumpUnlock();
}

} // namespace IGC
