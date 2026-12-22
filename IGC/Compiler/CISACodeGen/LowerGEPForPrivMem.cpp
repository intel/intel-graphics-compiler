/*========================== begin_copyright_notice ============================

Copyright (C) 2017-2025 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#include "PointersSettings.h"
#include "Compiler/CodeGenContextWrapper.hpp"
#include "Compiler/MetaDataUtilsWrapper.h"
#include "Compiler/CISACodeGen/RegisterPressureEstimate.hpp"
#include "common/LLVMUtils.h"
#include "Compiler/CISACodeGen/LowerGEPForPrivMem.hpp"
#include "Compiler/CISACodeGen/SoAAcrossFNUtil.hpp"
#include "Compiler/CodeGenPublic.h"
#include "GenISAIntrinsics/GenIntrinsicInst.h"
#include "Compiler/IGCPassSupport.h"
#include "Compiler/CISACodeGen/ShaderCodeGen.hpp"
#include "common/LLVMWarningsPush.hpp"
#include "llvm/IR/GetElementPtrTypeIterator.h"
#include <llvm/Analysis/ValueTracking.h>
#include <llvm/IR/Function.h>
#include <llvm/ADT/SetVector.h>
#include <llvm/ADT/SmallVector.h>
#include <llvm/Support/KnownBits.h>
#include <llvm/Support/SaveAndRestore.h>
#include <llvm/Transforms/Utils/Local.h>
#include "common/LLVMWarningsPop.hpp"
#include "llvmWrapper/IR/DerivedTypes.h"
#include "llvmWrapper/IR/IRBuilder.h"
#include <llvmWrapper/Support/MathExtras.h>
#include <llvmWrapper/ADT/Optional.h>
#include "Probe/Assertion.h"

#include <algorithm>
#include <optional>
#include <tuple>

#define MAX_ALLOCA_PROMOTE_GRF_NUM 48
#define MAX_PRESSURE_GRF_NUM 90

using namespace llvm;
using namespace IGC;
using namespace IGC::IGCMD;

namespace IGC {
/// @brief  LowerGEPForPrivMem pass is used for lowering the allocas identified while visiting the alloca instructions
///         and then inserting insert/extract elements instead of load stores. This allows us
///         to store the data in registers instead of propagating it to scratch space.
class LowerGEPForPrivMem : public llvm::FunctionPass, public llvm::InstVisitor<LowerGEPForPrivMem> {
public:
  LowerGEPForPrivMem();

  ~LowerGEPForPrivMem() {}

  virtual StringRef getPassName() const override { return IGCOpts::LowerGEPForPrivMemPass; }

  virtual void getAnalysisUsage(llvm::AnalysisUsage &AU) const override {
    AU.addRequired<RegisterPressureEstimate>();
    AU.addRequired<MetaDataUtilsWrapper>();
    AU.addRequired<CodeGenContextWrapper>();
    AU.addRequired<DominatorTreeWrapperPass>();
    AU.setPreservesCFG();
  }

  virtual bool runOnFunction(llvm::Function &F) override;

  void visitAllocaInst(llvm::AllocaInst &I);

  unsigned int extractConstAllocaSize(llvm::AllocaInst *pAlloca);

  static bool IsVariableSizeAlloca(llvm::AllocaInst &pAlloca);

private:
  llvm::AllocaInst *createVectorForAlloca(llvm::AllocaInst *pAlloca, llvm::Type *pBaseType);
  void handleAllocaInst(llvm::AllocaInst *pAlloca);

  StatusPrivArr2Reg CheckIfAllocaPromotable(llvm::AllocaInst *pAlloca);
  bool IsNativeType(Type *type);
  static bool IsZeroCostAlloca(llvm::AllocaInst *pAlloca);

  void MarkNotPromtedAllocas(llvm::AllocaInst &I, IGC::StatusPrivArr2Reg status);

public:
  static char ID;

  struct PromotedLiverange {
    unsigned int lowId;
    unsigned int highId;
    unsigned int varSize;
    RegisterPressureEstimate::LiveRange *LR;
  };

private:
  const llvm::DataLayout *m_pDL = nullptr;
  CodeGenContext *m_ctx = nullptr;
  DominatorTree *m_DT = nullptr;
  std::vector<llvm::AllocaInst *> m_allocasToPrivMem;
  RegisterPressureEstimate *m_pRegisterPressureEstimate = nullptr;
  llvm::Function *m_pFunc = nullptr;
  MetaDataUtils *pMdUtils = nullptr;

  /// Keep track of each BB affected by promoting MemtoReg and the current pressure at that block
  llvm::DenseMap<llvm::BasicBlock *, unsigned> m_pBBPressure;

  std::vector<PromotedLiverange> m_promotedLiveranges;

  /// Only promote allocas for which IsZeroCostAlloca holds. Set per function
  /// when the pass is disabled for that function (e.g. by the retry manager).
  bool IsRestricted = false;
};

FunctionPass *createPromotePrivateArrayToReg() { return new LowerGEPForPrivMem(); }
} // namespace IGC

// Register pass to igc-opt
#define PASS_FLAG "igc-priv-mem-to-reg"
#define PASS_DESCRIPTION "Lower GEP of Private Memory to Register Pass"
#define PASS_CFG_ONLY false
#define PASS_ANALYSIS false
IGC_INITIALIZE_PASS_BEGIN(LowerGEPForPrivMem, PASS_FLAG, PASS_DESCRIPTION, PASS_CFG_ONLY, PASS_ANALYSIS)
IGC_INITIALIZE_PASS_DEPENDENCY(RegisterPressureEstimate)
IGC_INITIALIZE_PASS_DEPENDENCY(MetaDataUtilsWrapper)
IGC_INITIALIZE_PASS_DEPENDENCY(CodeGenContextWrapper)
IGC_INITIALIZE_PASS_END(LowerGEPForPrivMem, PASS_FLAG, PASS_DESCRIPTION, PASS_CFG_ONLY, PASS_ANALYSIS)

char LowerGEPForPrivMem::ID = 0;

LowerGEPForPrivMem::LowerGEPForPrivMem() : FunctionPass(ID), m_pFunc(nullptr) {
  initializeLowerGEPForPrivMemPass(*PassRegistry::getPassRegistry());
}

llvm::AllocaInst *LowerGEPForPrivMem::createVectorForAlloca(llvm::AllocaInst *pAlloca, llvm::Type *pBaseType) {
  IGC_ASSERT(pAlloca != nullptr);
  IGCLLVM::IRBuilder<> IRB(pAlloca);
  AllocaInst *pAllocaValue = nullptr;
  if (IsVariableSizeAlloca(*pAlloca)) {
    pAllocaValue = IRB.CreateAlloca(pBaseType, pAlloca->getArraySize());

  } else {
    IGC_ASSERT(nullptr != m_pDL);
    const unsigned int denominator = int_cast<unsigned int>(m_pDL->getTypeAllocSize(pBaseType));
    IGC_ASSERT(0 < denominator);
    const unsigned int totalSize = extractConstAllocaSize(pAlloca) / denominator;
    pAllocaValue = IRB.CreateAlloca(IGCLLVM::FixedVectorType::get(pBaseType, totalSize));
  }

  return pAllocaValue;
}

bool LowerGEPForPrivMem::runOnFunction(llvm::Function &F) {
  m_pFunc = &F;
  CodeGenContextWrapper *pCtxWrapper = &getAnalysis<CodeGenContextWrapper>();
  IGC_ASSERT(nullptr != pCtxWrapper);
  m_ctx = pCtxWrapper->getCodeGenContext();
  m_DT = &getAnalysis<DominatorTreeWrapperPass>().getDomTree();

  IsRestricted = false;
  if (isOptDisabledForFunction(m_ctx->getModuleMetaData(), getPassName(), &F)) {
    if (IGC_IS_FLAG_ENABLED(DisablePrivMemZeroCostPromotion))
      return false;
    IsRestricted = true;
  }

  pMdUtils = getAnalysis<MetaDataUtilsWrapper>().getMetaDataUtils();
  IGC_ASSERT(nullptr != pMdUtils);
  if (pMdUtils->findFunctionsInfoItem(&F) == pMdUtils->end_FunctionsInfo()) {
    return false;
  }
  IGC_ASSERT(nullptr != F.getParent());
  m_pDL = &F.getParent()->getDataLayout();
  m_pRegisterPressureEstimate = &getAnalysis<RegisterPressureEstimate>();
  IGC_ASSERT(nullptr != m_pRegisterPressureEstimate);
  // Zero-cost promotion does not consult the pressure estimate.
  if (!IsRestricted) {
    // if no live range info
    if (!m_pRegisterPressureEstimate->isAvailable()) {
      return false;
    }
    m_pRegisterPressureEstimate->buildRPMapPerInstruction();
  }

  m_allocasToPrivMem.clear();
  m_promotedLiveranges.clear();

  visit(F);

  std::vector<llvm::AllocaInst *> &allocaToHande = m_allocasToPrivMem;
  for (auto pAlloca : allocaToHande) {
    handleAllocaInst(pAlloca);
  }

  // Last remove alloca instructions
  for (auto pInst : allocaToHande) {
    if (pInst->use_empty()) {
      pInst->eraseFromParent();
    }
  }

  // IR changed only if we had alloca instruction to optimize
  return !allocaToHande.empty();
}

void TransposeHelper::EraseDeadCode() {
  for (auto pInst = m_toBeRemovedGEP.rbegin(); pInst != m_toBeRemovedGEP.rend(); ++pInst) {
    Instruction *I = *pInst;
    if (!I->use_empty()) {
      // A surviving user (typically a PHI node left after an incomplete hoist)
      // means the GEP could not be fully eliminated.  Skip it rather than
      // crashing; the alloca stays in AoS which is safe.
      continue;
    }
    I->eraseFromParent();
  }
}

bool LowerGEPForPrivMem::IsVariableSizeAlloca(llvm::AllocaInst &pAlloca) {
  IGC_ASSERT(nullptr != pAlloca.getArraySize());
  if (isa<ConstantInt>(pAlloca.getArraySize()))
    return false;
  return true;
}

unsigned int LowerGEPForPrivMem::extractConstAllocaSize(llvm::AllocaInst *pAlloca) {
  IGC_ASSERT(nullptr != m_pDL);
  IGC_ASSERT(nullptr != pAlloca);
  IGC_ASSERT(nullptr != pAlloca->getArraySize());
  IGC_ASSERT(nullptr != pAlloca->getAllocatedType());
  unsigned int arraySize = int_cast<unsigned int>(cast<ConstantInt>(pAlloca->getArraySize())->getZExtValue());
  unsigned int totalArrayStructureSize =
      int_cast<unsigned int>(m_pDL->getTypeAllocSize(pAlloca->getAllocatedType()) * arraySize);

  return totalArrayStructureSize;
}

static void GetAllocaLiverange(Instruction *I, unsigned int &liverangeStart, unsigned int &liverangeEnd,
                               RegisterPressureEstimate *rpe,
                               SmallVector<LowerGEPForPrivMem::PromotedLiverange, 16> &GEPliveranges) {
  IGC_ASSERT(nullptr != I);

  for (auto use_it = I->user_begin(), use_e = I->user_end(); use_it != use_e; ++use_it) {
    if (isa<GetElementPtrInst, BitCastInst>(*use_it)) {
      // collect liveranges for GEP operations related to alloca
      Instruction *Inst = cast<Instruction>(*use_it);
      LowerGEPForPrivMem::PromotedLiverange GEPliverange;
      GEPliverange.LR = rpe->getLiveRangeOrNull(Inst);
      GEPliverange.lowId = GEPliverange.highId = rpe->getAssignedNumberForInst(Inst);
      GetAllocaLiverange(Inst, GEPliverange.lowId, GEPliverange.highId, rpe, GEPliveranges);
      GEPliverange.varSize = rpe->getRegisterWeightForInstruction(Inst);

      if (GEPliverange.LR)
        GEPliveranges.push_back(GEPliverange);

      liverangeStart = std::min(liverangeStart, GEPliverange.lowId);
      liverangeEnd = std::max(liverangeEnd, GEPliverange.highId);
    } else if (isa<LoadInst, StoreInst, IntrinsicInst>(*use_it)) {
      unsigned int idx = rpe->getAssignedNumberForInst(cast<Instruction>(*use_it));
      liverangeStart = std::min(liverangeStart, idx);
      liverangeEnd = std::max(liverangeEnd, idx);
    }
  }
}

bool LowerGEPForPrivMem::IsNativeType(Type *type) {
  if (type->isDoubleTy() && m_ctx->platform.hasNoFP64Inst()) {
    return false;
  }

  if (type->isIntegerTy(8) && (IGC_IS_FLAG_ENABLED(ForcePromoteI8) ||
                               (IGC_IS_FLAG_ENABLED(EnablePromoteI8) && !m_ctx->platform.supportByteALUOperation()))) {
    // Byte indirect: not supported for Vx1 and VxH on PVC.
    // As GRF from promoted privMem may use indirect accesses, disable it
    // to prevent Vx1 and VxH accesses.
    return false;
  }

  if (type->isStructTy())
    return false;

  return true;
}

// Arrays larger than this would build a wide temporary vector.
static constexpr unsigned MaxZeroCostAllocaElements = 8;
// Limit on how far before a load its initializing stores may be, so that the
// stored values do not stay live much longer than they did as store operands.
static constexpr unsigned MaxZeroCostScanDistance = 64;

// Returns the GEP if V is "gep [N x T], [N x T]* AI, 0, idx".
static GetElementPtrInst *getZeroCostElementGEP(Value *V, AllocaInst *AI) {
  auto *GEP = dyn_cast<GetElementPtrInst>(V);
  if (!GEP || GEP->getPointerOperand() != AI || GEP->getNumIndices() != 2 ||
      GEP->getSourceElementType() != AI->getAllocatedType())
    return nullptr;
  auto *Zero = dyn_cast<ConstantInt>(GEP->getOperand(1));
  if (!Zero || !Zero->isZero())
    return nullptr;
  return GEP;
}

// A small, non-escaping scalar array is zero cost to promote if every load from
// it is preceded in its own basic block by constant-index stores to all of its
// elements, e.g. an array filled from a constant buffer and then read with a
// dynamic index. The stored values are live at the load anyway, so the
// promoted vector does not extend any live range across blocks.
bool LowerGEPForPrivMem::IsZeroCostAlloca(AllocaInst *pAlloca) {
  auto *AT = dyn_cast<ArrayType>(pAlloca->getAllocatedType());
  if (!AT || pAlloca->isArrayAllocation())
    return false;
  Type *EltTy = AT->getElementType();
  uint64_t NumElts = AT->getNumElements();
  if (!(EltTy->isIntegerTy() || EltTy->isFloatingPointTy()) || NumElts < 2 || NumElts > MaxZeroCostAllocaElements)
    return false;

  SmallVector<LoadInst *, 4> Loads;
  for (User *U : pAlloca->users()) {
    GetElementPtrInst *GEP = getZeroCostElementGEP(U, pAlloca);
    if (!GEP)
      return false;
    for (User *GU : GEP->users()) {
      if (auto *LI = dyn_cast<LoadInst>(GU)) {
        if (!LI->isSimple() || LI->getType() != EltTy)
          return false;
        Loads.push_back(LI);
      } else if (auto *SI = dyn_cast<StoreInst>(GU)) {
        if (!SI->isSimple() || SI->getPointerOperand() != GEP || SI->getValueOperand()->getType() != EltTy)
          return false;
        // A dynamic-index store becomes an indirect write after promotion.
        if (!isa<ConstantInt>(GEP->getOperand(2)))
          return false;
      } else {
        return false;
      }
    }
  }

  for (LoadInst *LI : Loads) {
    // Scan backwards until stores to all elements are found. Dynamic-index
    // stores were rejected above, so !CI below is only a guard; an
    // out-of-range constant index still fails.
    SmallVector<bool, MaxZeroCostAllocaElements> Covered(NumElts, false);
    unsigned NumCovered = 0;
    unsigned Distance = 0;
    for (Instruction *I = LI->getPrevNode(); I && NumCovered < NumElts; I = I->getPrevNode()) {
      if (++Distance > MaxZeroCostScanDistance)
        return false;
      auto *SI = dyn_cast<StoreInst>(I);
      if (!SI)
        continue;
      GetElementPtrInst *GEP = getZeroCostElementGEP(SI->getPointerOperand(), pAlloca);
      if (!GEP)
        continue;
      auto *CI = dyn_cast<ConstantInt>(GEP->getOperand(2));
      if (!CI || CI->getValue().uge(NumElts))
        return false;
      if (!Covered[CI->getZExtValue()]) {
        Covered[CI->getZExtValue()] = true;
        ++NumCovered;
      }
    }
    if (NumCovered < NumElts)
      return false;
  }
  return true;
}

StatusPrivArr2Reg LowerGEPForPrivMem::CheckIfAllocaPromotable(llvm::AllocaInst *pAlloca) {
  // vla is not promotable
  IGC_ASSERT(pAlloca != nullptr);
  if (IsVariableSizeAlloca(*pAlloca))
    return StatusPrivArr2Reg::IsDynamicAlloca;

  bool isUniformAlloca = pAlloca->getMetadata("uniform") != nullptr;
  bool useAssumeUniform = pAlloca->getMetadata("UseAssumeUniform") != nullptr;
  unsigned int allocaSize = extractConstAllocaSize(pAlloca);
  unsigned int allowedAllocaSizeInBytes = MAX_ALLOCA_PROMOTE_GRF_NUM * 4;
  SIMDMode simdMode = SIMDMode::UNKNOWN;
  if ((m_ctx->type == ShaderType::VERTEX_SHADER) || (m_ctx->type == ShaderType::HULL_SHADER) ||
      (m_ctx->type == ShaderType::DOMAIN_SHADER) || (m_ctx->type == ShaderType::GEOMETRY_SHADER)) {
    simdMode = m_ctx->GetSIMDMode();
  } else {
    simdMode = m_ctx->platform.getMinDispatchMode();
  }

  unsigned int SIMDSize = numLanes(simdMode);

  // consider GRF width in alloca register promotion limit
  allowedAllocaSizeInBytes = allowedAllocaSizeInBytes * m_ctx->platform.getGRFSize() / 32;

  // scale alloc size based on the number of GRFs we have
  float grfRatio = m_ctx->getNumGRFPerThread(true, m_pFunc) / 128.0f;
  allowedAllocaSizeInBytes = (uint32_t)(allowedAllocaSizeInBytes * grfRatio);

    if (m_ctx->type == ShaderType::OPENCL_SHADER) {
      int subGroupSize = IGC::getSIMDSize(m_ctx->getModuleMetaData(), m_pFunc);
      if (subGroupSize != 0) {
        SIMDSize = std::max((uint32_t)subGroupSize, SIMDSize);
      }

      allowedAllocaSizeInBytes = (allowedAllocaSizeInBytes * 8) / SIMDSize;
    }
  SOALayoutChecker checker(*pAlloca, m_ctx->type == ShaderType::OPENCL_SHADER, DefaultLowerGEPStrategy);
  SOALayoutInfo SOAInfo = checker.getOrGatherInfo();
  if (!SOAInfo.canUseSOALayout) {
    return StatusPrivArr2Reg::CannotUseSOALayout;
  }
  if (!IsNativeType(SOAInfo.baseType)) {
    return StatusPrivArr2Reg::IsNotNativeType;
  }
  // Promotion adds no register pressure when the stored values are already live
  // at every load, so the size and pressure limits below do not apply. The
  // promoted vector is still recorded below, so that later allocas in the
  // function account for it.
  const bool IsZeroCost = IGC_IS_FLAG_DISABLED(DisablePrivMemZeroCostPromotion) && IsZeroCostAlloca(pAlloca);
  if (IsRestricted) {
    // The pressure estimate is not built in restricted mode, and only
    // zero-cost allocas are promoted, so there is nothing to record.
    return IsZeroCost ? StatusPrivArr2Reg::OK : StatusPrivArr2Reg::NotZeroCost;
  }

  if (isUniformAlloca) {
    // Heuristic: for uniform alloca we divide the size by SIMDSize to adjust the pressure
    // as they will be allocated as uniform array
    allocaSize = iSTD::Round(allocaSize, SIMDSize) / SIMDSize;
  }

  if (useAssumeUniform || allocaSize <= IGC_GET_FLAG_VALUE(ByPassAllocaSizeHeuristic)) {
    return StatusPrivArr2Reg::OK;
  }

  // if alloca size exceeds alloc size threshold, return false
  if (!IsZeroCost && allocaSize > allowedAllocaSizeInBytes) {
    return StatusPrivArr2Reg::OutOfAllocSizeLimit;
  }

  // Multiple indirect byte access could be harmful for performance
  if (SOAInfo.baseType->getScalarType()->isIntegerTy(8) && !isUniformAlloca &&
      m_ctx->platform.isCoreChildOf(IGFX_XE_HPG_CORE)) {
    // Limit promotable alloca size with byte indirect access by 4 GRF vector size
    if (allocaSize * SIMDSize / m_ctx->platform.getGRFSize() > 4)
      return StatusPrivArr2Reg::IsNotNativeType;
  }

  // get all the basic blocks that contain the uses of the alloca
  // then estimate how much changing this alloca to register adds to the pressure at that block.
  unsigned int lowestAssignedNumber = 0xFFFFFFFF;
  unsigned int highestAssignedNumber = 0;
  SmallVector<PromotedLiverange, 16> GEPliveranges;

  GetAllocaLiverange(pAlloca, lowestAssignedNumber, highestAssignedNumber, m_pRegisterPressureEstimate, GEPliveranges);

  uint32_t maxGRFPressure = (uint32_t)(grfRatio * MAX_PRESSURE_GRF_NUM * 4);

  unsigned int pressure = 0;
  for (unsigned int i = lowestAssignedNumber; i <= highestAssignedNumber; i++) {
    // subtract impact from GEP operations related to alloca from the register pressure
    // since after promotion alloca to register these GEPs will be eliminated
    unsigned int GEPImpact = 0;
    for (const auto &GEPinst : GEPliveranges) {
      if (GEPinst.LR->contains(i))
        GEPImpact += GEPinst.varSize;
    }

    unsigned RPinst = m_pRegisterPressureEstimate->getRegisterPressureForInstructionFromRPMap(i);
    pressure = std::max(pressure, RPinst - GEPImpact);
  }

  for (const auto &it : m_promotedLiveranges) {
    // check interval intersection
    if ((it.lowId < lowestAssignedNumber && it.highId > lowestAssignedNumber) ||
        (it.lowId > lowestAssignedNumber && it.lowId < highestAssignedNumber)) {
      pressure += it.varSize;
    }
  }

  if (!IsZeroCost && allocaSize + pressure > maxGRFPressure) {
    return StatusPrivArr2Reg::OutOfMaxGRFPressure;
  }
  PromotedLiverange liverange;
  liverange.lowId = lowestAssignedNumber;
  liverange.highId = highestAssignedNumber;
  liverange.varSize = allocaSize;
  liverange.LR = nullptr;
  m_promotedLiveranges.push_back(liverange);
  return StatusPrivArr2Reg::OK;
}

SOALayoutChecker::SOALayoutChecker(AllocaInst &allocaToCheck, bool isOCL,
                                   IGC::MismatchDetectionStrategy mismatchDetectionStrategy,
                                   const SupportedSoAFnArgs *SoAFnArgs)
    : allocaRef(allocaToCheck) {
  MismatchDetectionStrategy = mismatchDetectionStrategy;
  SupportedFnArgs = SoAFnArgs;
  auto F = allocaToCheck.getParent()->getParent();
  pDL = &F->getParent()->getDataLayout();
  newAlgoControl = IGC_GET_FLAG_VALUE(EnablePrivMemNewSOATranspose);
  if (IGC_IS_FLAG_ENABLED(NewSOATransposeForOpenCL) && !isOCL) {
    newAlgoControl = 0;
  }
}

// Return true if the alloca has any non supported access
bool SOALayoutChecker::hasUnsupportedAccess(bool IsNewAlgo) const {
  llvm::SmallPtrSet<llvm::Value *, 32> Seen;
  llvm::SmallVector<llvm::Value *, 32> Worklist;

  auto hasCallInstSupportedAccess = [&](llvm::CallInst *CI, llvm::Value *V) {
    llvm::SmallVector<llvm::Argument *, 4> CalleeArgs;
    if (!getSupportedCalleeArgs(*CI, V, CalleeArgs))
      return false;
    // Passed arguments need to be aligned to the start of a SoA chunk. The callee receives the offset as an unsigned
    // chunk address, so it must not be negative either: each GEP on the chain either keeps the pointer within the
    // alloca (inbounds) or does not move it back.
    auto IsNonNegativeStep = [&](const llvm::GetElementPtrInst &GEP) {
      return GEP.isInBounds() || hasNonNegativeIndices(GEP);
    };
    if (!CalleeArgs.empty() &&
        (!isAlignedChain(V, SOAPartitionBytes) || !SoAAcrossFNUtil::stripToSoARoot(V, IsNonNegativeStep)))
      return false;
    Worklist.append(CalleeArgs.begin(), CalleeArgs.end());
    return true;
  };

  auto getStoreLoadInfo = [](llvm::Value *U, llvm::Value *V) -> std::tuple<llvm::Type *, llvm::Value *, bool> {
    if (auto *PLI = llvm::dyn_cast<llvm::PredicatedLoadIntrinsic>(U)) {
      return {PLI->getType(), PLI->getPointerOperand(), false};
    } else if (auto *LI = llvm::dyn_cast<llvm::LoadInst>(U)) {
      return {LI->getType(), LI->getPointerOperand(), false};
    } else if (auto *SI = llvm::dyn_cast<llvm::StoreInst>(U)) {
      if (SI->getPointerOperand() == V) {
        return {SI->getValueOperand()->getType(), V, true};
      }
    }
    return {nullptr, nullptr, false};
  };

  auto hasUnsupportedLoadStoreAccess = [&](llvm::Value *U, llvm::Value *V) -> std::optional<bool> {
    auto [AccTy, Ptr, IsStore] = getStoreLoadInfo(U, V);
    if (!AccTy)
      return std::nullopt;
    uint64_t AccBytes = pDL->getTypeStoreSize(AccTy);
    if (IsNewAlgo) {
      // New SoA algorithm - TransposePrivMem
      // Accesses smaller than the partition size must be a power of two due to intra chunk offset calculations.
      if (AccBytes < SOAPartitionBytes && !isPowerOf2_32((uint32_t)AccBytes))
        return true;
      // Access needs to be aligned to its size or the partition size. Smaller accesses due to chunk offset
      // calculation and larger due to splitting in partition sized chunks.
      if (!isAlignedChain(Ptr, (AccBytes < SOAPartitionBytes) ? AccBytes : SOAPartitionBytes))
        return true;
      // Accesses greater than partition size are not supported unless EnableAggressiveSOAPromotion is on and
      // TransposePrivMem can split them into whole partitions - refer to getSoAMultiChunkVecTy.
      if (AccBytes > SOAPartitionBytes && (IGC_IS_FLAG_DISABLED(EnableAggressiveSOAPromotion) ||
                                           !getSoAMultiChunkVecTy(AccTy, SOAPartitionBytes, *pDL)))
        return true;
    } else if (MismatchDetectionStrategy == DefaultLowerGEPStrategy) {
      // DefaultLowerGEPStrategy uses its own transpose helper - TransposeHelperPromote
      auto LaneSize = pDL->getTypeAllocSize(pInfo->baseType->getScalarType());
      if (!isAlignedChain(Ptr, LaneSize, true))
        return true;
      // To avoid 0 extending and overwriting of unintended data, require access to be multiple of lane size.
      if (IsStore && AccBytes % LaneSize != 0)
        return true;
    } else {
      // Legacy SoA algorithm - TransposeHelperPrivateMem
      auto LaneSize = pDL->getTypeAllocSize(pInfo->baseType);
      if (!isAlignedChain(Ptr, LaneSize))
        return true;
      // Vector access are emitted as single load/store instructions, so they must fit within a lane.
      if (pInfo->baseType->isVectorTy() && AccBytes > LaneSize)
        return true;
    }
    return false;
  };

  Worklist.push_back(&allocaRef);
  while (!Worklist.empty()) {
    llvm::Value *V = Worklist.pop_back_val();
    if (!Seen.insert(V).second) {
      continue;
    }
    for (llvm::User *U : V->users()) {
      if (auto *II = llvm::dyn_cast<llvm::IntrinsicInst>(U)) {
        llvm::Intrinsic::ID IID = II->getIntrinsicID();
        if (IID == llvm::Intrinsic::lifetime_start || IID == llvm::Intrinsic::lifetime_end || isDebugInst(II))
          continue;
      }

      // For GEPs rooted at the function argument, ensure that all indices are non-negative unless the whole alloca has
      // been passed.
      if (auto *GEP = llvm::dyn_cast<llvm::GetElementPtrInst>(U); GEP && IsNewAlgo && !hasNonNegativeIndices(*GEP))
        if (auto *Arg = llvm::dyn_cast_or_null<llvm::Argument>(SoAAcrossFNUtil::stripToSoARoot(GEP)))
          if (const SoAArgInfo *Info = getArgInfo(Arg); Info && Info->mayHaveNonZeroOffset())
            return true;

      if (llvm::isa<llvm::GetElementPtrInst, llvm::BitCastInst, llvm::AddrSpaceCastInst, llvm::PHINode,
                    llvm::SelectInst>(U)) {
        Worklist.push_back(U);
        continue;
      }

      auto UnsupportedAccess = hasUnsupportedLoadStoreAccess(U, V);
      if (UnsupportedAccess.has_value()) {
        if (UnsupportedAccess.value()) {
          return true;
        }
        continue;
      }

      if (auto *CI = llvm::dyn_cast<llvm::CallInst>(U)) {
        if (!hasCallInstSupportedAccess(CI, V))
          return true;
      } else if (llvm::isa<llvm::CallBase>(U)) {
        return true;
      }
    }
  }
  return false;
}

SOALayoutInfo SOALayoutChecker::getOrGatherInfo() {
  if (pInfo)
    return *pInfo;
  pInfo = std::make_unique<SOALayoutInfo>(false, nullptr, false, 4);

  // Do not allow SOA layout for vla which will be stored on the stack.
  // We don't support SOA layout for privates on stack at all so this is just to make
  // the implementation simpler.
  if (LowerGEPForPrivMem::IsVariableSizeAlloca(allocaRef))
    return *pInfo;

  llvm::Type *pType = allocaRef.getAllocatedType();

  // A scalable vector has no fixed size, so the size queries below
  // would be invalid on it.
  IGC_ASSERT_MESSAGE(pType->isSized(), "alloca of an unsized type");
  if (isa<ScalableVectorType>(pType)) {
    return *pInfo;
  }

  // Unfold type wrappers
  while (pType->isStructTy() && pType->getStructNumElements() == 1) {
    pType = pType->getStructElementType(0);
  }
  // Allow multi-field struct types when the new-algo is enabled: they are SoA-promoted field by
  // field, with the byte offset of each access split into SOAPartitionBytes chunks.
  const bool IsStructForNewAlgo =
      pType->isStructTy() && newAlgoControl >= 1 && IGC_IS_FLAG_ENABLED(EnableAggressiveSOAPromotion);
  if ((!pType->isArrayTy() && !pType->isVectorTy() && !IsStructForNewAlgo) || allocaRef.isArrayAllocation())
    return *pInfo;

  // Enable transpose for array of struct
  pInfo->baseType = GetBaseType(pType, newAlgoControl > 0 ? true : false);
  if (!pInfo->baseType)
    return *pInfo;

  if (useNewAlgo(pInfo->baseType)) {
    SOAPartitionBytes = selectPartitionSize(pInfo->baseType);

    StructType *STy = dyn_cast<StructType>(pInfo->baseType);
    if (STy != nullptr) {
      if (!isPowerOf2_32(SOAPartitionBytes) || !checkStruct(STy)) {
        if (newAlgoControl < 3)
          return *pInfo;

        // newAlgoControl = 3
        // check if partition size can be the entire struct
        uint32_t sz = (uint32_t)pDL->getTypeStoreSize(STy);
        if (sz > 16 || !isPowerOf2_32(sz)) {
          return *pInfo;
        }
        SOAPartitionBytes = std::max(4u, sz);
      }
    }

    bool HasUnsupportedAccess = hasUnsupportedAccess(true);

    uint64_t AllocatedBytes = pDL->getTypeAllocSize(allocaRef.getAllocatedType());
    bool PartialTailChunk = (AllocatedBytes % SOAPartitionBytes) != 0;

    if (isPowerOf2_32(SOAPartitionBytes) && !HasUnsupportedAccess && !PartialTailChunk) {
      pInfo->useNewAlgoTranspose = true;
      MixedWidthScalarSOA = canUseMixedWidthScalarSOA();
      pInfo->canUseSOALayout = checkUsers(allocaRef);
      pInfo->SOAPartitionBytes = SOAPartitionBytes;
      return *pInfo;
    }
    if (IGC_IS_FLAG_DISABLED(EnableSOAFallbackToOldAlgorithm)) {
      return *pInfo;
    }
    // Fallback to the legacy scalar/vector path.
  }
  // only handle case with a simple base type
  if (!(pInfo->baseType->getScalarType()->isFloatingPointTy() || pInfo->baseType->getScalarType()->isIntegerTy()))
    return *pInfo;

  // Now that we've confirmed our alloca to be a valid candidate, assume that
  // all memory instructions are vector unless proven otherwise.
  pInfo->allUsesAreVector = true;
  // Start the traversal: each specified visitor function will delegate its
  // checked instruction to the same method if need be.
  pInfo->canUseSOALayout = checkUsers(allocaRef);
  if (!isVectorSOA) {
    pInfo->baseType = pInfo->baseType->getScalarType();
  }

  if (pInfo->canUseSOALayout && hasUnsupportedAccess(false))
    pInfo->canUseSOALayout = false;

  return *pInfo;
}

uint32_t SOALayoutChecker::selectPartitionSize(Type *Ty) {
  uint32_t size = 4;
  if (StructType *StTy = dyn_cast<StructType>(Ty)) {
    int nElts = (int)StTy->getNumElements();
    for (int ix = 0; ix < nElts; ++ix) {
      Type *eTy = StTy->getElementType(ix);
      uint32_t sz = selectPartitionSize(eTy);
      size = std::max(sz, size);
    }
    return size;
  }
  if (Ty->isArrayTy()) {
    // Don't split vector
    uint32_t sz = selectPartitionSize(Ty->getArrayElementType());
    size = std::max(sz, size);
    return size;
  }

  uint32_t sz = (uint32_t)pDL->getTypeStoreSize(Ty);
  size = std::max(sz, size);
  return size;
}

bool SOALayoutChecker::checkStruct(StructType *StTy) {
  if (!StTy->isSized())
    return false;

  uint32_t StTyBytes = (uint32_t)pDL->getTypeStoreSize(StTy);

  if (StTyBytes == 0)
    return false;

  // Larger struct shall be multiple of partition size
  if (StTyBytes > SOAPartitionBytes && (StTyBytes % SOAPartitionBytes) != 0)
    return false;
  // Partition shall be multiple of smaller struct size
  if (StTyBytes < SOAPartitionBytes && (SOAPartitionBytes % StTyBytes) != 0)
    return false;

  const StructLayout *SL = pDL->getStructLayout(StTy);
  int32_t nElts = (int)StTy->getNumElements();
  for (int ix = 0; ix < nElts; ++ix) {
    Type *ty = StTy->getElementType(ix);
    uint32_t eTyBytes = (uint32_t)pDL->getTypeStoreSize(ty);
    IGC_ASSERT(SOAPartitionBytes >= eTyBytes || ty->isAggregateType());
    uint32_t ByteOffset = (uint32_t)SL->getElementOffset(ix);

    // Nested struct fields (e.g. float3 = {float,float,float}) are checked recursively
    // rather than rejected for having a non-power-of-2 total size.  Array fields are
    // accepted if their total size is partition-aligned.  In both cases the field's byte
    // offset must itself be partition-aligned.  The actual access patterns (byte-level
    // GEPs, dynamic indices, etc.) are validated downstream by checkUsers / MismatchDetected.
    // Scalar and vector fields fall through to the power-of-2 and newAlgoControl==1 guards below.
    if (newAlgoControl >= 1 && IGC_IS_FLAG_ENABLED(EnableAggressiveSOAPromotion)) {
      if (ByteOffset % SOAPartitionBytes != 0) {
        return false;
      }
      if (ty->isStructTy()) {
        if (!checkStruct(cast<StructType>(ty))) {
          return false;
        }
        continue;
      }
      if (ty->isArrayTy()) {
        // Array: allow if size is a multiple of partition size.
        if (eTyBytes % SOAPartitionBytes != 0) {
          return false;
        }
        continue;
      }
      // Scalar / vector field: must be power-of-2 and partition-aligned (existing check).
    }

    if (!isPowerOf2_32(eTyBytes))
      return false;

    if (newAlgoControl == 1) {
      // only handle struct with members being same-sized scalars
      if (SOAPartitionBytes != eTyBytes || !ty->isSingleValueType() || ty->isVectorTy()) {
        return false;
      }
    }

    uint32_t chunkOff = (ByteOffset % SOAPartitionBytes);
    // check alignment
    if (MinAlign(eTyBytes, chunkOff) < eTyBytes) {
      return false;
    }
  }
  return true;
}

bool SOALayoutChecker::isProfitable() const {
  if (IGC_IS_FLAG_DISABLED(EnableAggressiveSOAPromotion) ||
      IGC_IS_FLAG_DISABLED(EnableAggressiveSOAProfitabilityCheck)) {
    return true;
  }
  return !hasUnprofitableAllocaAccess();
}

// Return true if the constant index accesses of the alloca, or of any callee arg it is passed to, cover the whole
// alloca or contain a long run of consecutive elements of one array. The accesses through a callee arg are placed at
// the offsets the alloca is passed to it at.
bool SOALayoutChecker::hasUnprofitableAllocaAccess() const {
  std::optional<SmallVector<ByteRange, 8>> ArrayRanges;
  auto GetArrayRanges = [&]() -> llvm::ArrayRef<ByteRange> {
    if (!ArrayRanges) {
      ArrayRanges.emplace();
      collectArrayRanges(*pDL, allocaRef.getAllocatedType(), 0, SOAPartitionBytes,
                         IGC_GET_FLAG_VALUE(SOASequentialRunThreshold), *ArrayRanges);
    }
    return *ArrayRanges;
  };
  if (isUnprofitableSoAAccessPattern(collectAllConstArrayIndices(&allocaRef, SOAPartitionBytes, {0}), GetArrayRanges))
    return true;

  if (!SupportedFnArgs)
    return false;

  for (const auto &[F, ArgInfos] : *SupportedFnArgs) {
    for (const SoAArgInfo &Info : ArgInfos) {
      const SoATracedAlloca *Traced = Info.find(&allocaRef);
      if (!Traced)
        continue;
      SmallVector<uint64_t> Indices =
          collectAllConstArrayIndices(F->getArg(Info.ArgIndex), SOAPartitionBytes, Traced->ConstOffsets);
      if (isUnprofitableSoAAccessPattern(Indices, GetArrayRanges))
        return true;
    }
  }
  return false;
}

// Simple heuristic that collects the elements touched by loads and stores reached from V through casts and GEPs
// with a constant offset. GEPs are handled by their constant byte offset, so both typed (gep i32, ptr %p, i64 1)
// and byte (gep i8, ptr %p, i64 4) forms are supported. V can point at each of VOffsets bytes into the alloca, so every
// access is recorded at each of them.
SmallVector<uint64_t> SOALayoutChecker::collectAllConstArrayIndices(Value *V, uint64_t ElemSize,
                                                                    ArrayRef<int64_t> VOffsets) const {
  if (ElemSize == 0)
    return {};
  // An access of a scalar array lowered byte-precisely may start inside an element; it touches every element its
  // bytes overlap.
  const bool CountPartialElements = useMixedWidthScalarSOA();
  SmallVector<uint64_t> Indices;
  // Pointers derived from V, with their constant byte offset from V.
  SmallVector<std::pair<Value *, int64_t>, 8> WorkList;
  WorkList.push_back({V, 0});
  while (!WorkList.empty()) {
    auto [Ptr, PtrOffset] = WorkList.pop_back_val();
    for (auto *U : Ptr->users()) {
      Type *AccessType = nullptr;
      if (auto *GEP = dyn_cast<GetElementPtrInst>(U)) {
        APInt Offset(pDL->getIndexTypeSizeInBits(GEP->getType()), 0);
        // Accesses through a GEP with a non-constant offset are ignored.
        if (GEP->accumulateConstantOffset(*pDL, Offset))
          WorkList.push_back({GEP, PtrOffset + Offset.getSExtValue()});
      } else if (auto *LI = dyn_cast<LoadInst>(U); LI && LI->getPointerOperand() == Ptr) {
        AccessType = LI->getType();
      } else if (auto *SI = dyn_cast<StoreInst>(U); SI && SI->getPointerOperand() == Ptr) {
        AccessType = SI->getValueOperand()->getType();
      } else if (auto *PLI = dyn_cast<PredicatedLoadIntrinsic>(U); PLI && PLI->getPointerOperand() == Ptr) {
        AccessType = PLI->getType();
      } else if (auto *PSI = dyn_cast<PredicatedStoreIntrinsic>(U); PSI && PSI->getPointerOperand() == Ptr) {
        AccessType = PSI->getValueOperand()->getType();
      } else if (auto *II = dyn_cast<IntrinsicInst>(U);
                 II && (II->getIntrinsicID() == llvm::Intrinsic::lifetime_start ||
                        II->getIntrinsicID() == llvm::Intrinsic::lifetime_end)) {
        continue;
      } else if (isa<AddrSpaceCastInst, BitCastInst>(U)) {
        WorkList.push_back({U, PtrOffset});
      } else if (isa<CallInst>(U)) {
        // The accesses in a supported callee are checked separately, through the callee arg.
        continue;
      } else {
        // Conservatively return empty if we encounter an unsupported user.
        return {};
      }

      if (AccessType == nullptr)
        continue;
      uint64_t AccessSize = pDL->getTypeStoreSize(AccessType);
      for (int64_t VOffset : VOffsets) {
        int64_t AccessOffset = VOffset + PtrOffset;
        if (AccessOffset < 0 || (!CountPartialElements && AccessOffset % (int64_t)ElemSize != 0))
          return {};
        for (uint64_t I = AccessOffset / ElemSize, E = divideCeil(AccessOffset + AccessSize, ElemSize); I < E; ++I)
          Indices.push_back(I);
      }
    }
  }
  llvm::sort(Indices);
  Indices.erase(std::unique(Indices.begin(), Indices.end()), Indices.end());
  return Indices;
}

// Append the byte ranges [Start, End) of the outermost arrays (or vectors) of non-struct elements in Ty, placed at
// Offset, to Ranges in increasing order. Arrays of structs are descended into, so the fields of their elements are
// handled like the fields of a struct. Byte arrays are skipped: they are typically untyped storage for an object
// (e.g. char storage[N] holding a struct), so a run of accesses in them is a run of fields, not of array elements.
// Collect only ranges >= the SOASequentialRunThreshold.
void SOALayoutChecker::collectArrayRanges(const DataLayout &DL, Type *Ty, uint64_t Offset, uint64_t SOAPartitionBytes,
                                          uint64_t RunThreshold, SmallVectorImpl<ByteRange> &Ranges) {
  if (auto *STy = dyn_cast<StructType>(Ty)) {
    const StructLayout *SL = DL.getStructLayout(STy);
    for (unsigned I = 0, E = STy->getNumElements(); I < E; ++I)
      collectArrayRanges(DL, STy->getElementType(I), Offset + SL->getElementOffset(I), SOAPartitionBytes, RunThreshold,
                         Ranges);
    return;
  }
  if (!isa<ArrayType, VectorType>(Ty))
    return;
  uint64_t Size = DL.getTypeAllocSize(Ty);
  if (Size == 0)
    return;
  Type *InnerTy = Ty;
  while (InnerTy->isArrayTy())
    InnerTy = InnerTy->getArrayElementType();
  if (InnerTy->isIntegerTy(8))
    return;
  if (!InnerTy->isStructTy()) {
    // Count the chunks starting in [Offset, Offset + Size), the same way getLargestArrayRun does.
    if (divideCeil(Offset + Size, SOAPartitionBytes) - divideCeil(Offset, SOAPartitionBytes) >= RunThreshold)
      Ranges.push_back({Offset, Offset + Size});
    return;
  }
  auto *ATy = cast<ArrayType>(Ty);
  uint64_t EltSize = DL.getTypeAllocSize(ATy->getElementType());
  for (uint64_t I = 0, E = ATy->getNumElements(); I < E; ++I)
    collectArrayRanges(DL, ATy->getElementType(), Offset + I * EltSize, SOAPartitionBytes, RunThreshold, Ranges);
}

// Return the length of the longest run of consecutive chunks in sorted, unique Indices that lie in the same array of
// the alloca. ArrayRanges are the sorted byte ranges of the arrays of the alloca. Struct fields are typically accessed
// individually, so a run of them, unlike a run within an array, does not indicate vectorizable copies of the alloca
// and does not count.
uint64_t SOALayoutChecker::getLargestArrayRun(ArrayRef<uint64_t> Indices, ArrayRef<ByteRange> ArrayRanges) const {
  uint64_t LargestRun = 0;
  uint64_t CurrentRun = 0;
  // Both Indices and ArrayRanges are sorted, so walk them together. R is the first range that does not end before
  // the current chunk.
  size_t R = 0;
  size_t PrevRange = ArrayRanges.size();
  for (size_t I = 0; I < Indices.size(); ++I) {
    uint64_t Offset = Indices[I] * SOAPartitionBytes;
    while (R < ArrayRanges.size() && ArrayRanges[R].second <= Offset)
      ++R;
    if (R == ArrayRanges.size() || Offset < ArrayRanges[R].first) {
      CurrentRun = 0;
      PrevRange = ArrayRanges.size();
      continue;
    }
    if (I > 0 && PrevRange == R && Indices[I] == Indices[I - 1] + 1)
      ++CurrentRun;
    else
      CurrentRun = 1;
    PrevRange = R;
    LargestRun = std::max(LargestRun, CurrentRun);
  }
  return LargestRun;
}

bool SOALayoutChecker::isUnprofitableSoAAccessPattern(ArrayRef<uint64_t> Indices,
                                                      function_ref<ArrayRef<ByteRange>()> GetArrayRanges) const {
  if (Indices.empty())
    return false;
  // The new algorithm transposes the alloca in SOAPartitionBytes chunks, so the indices are chunk indices.
  // Indices are sorted and unique, so they cover the whole alloca iff there are NumChunks of them and the largest
  // one is in range.
  uint64_t NumChunks = pDL->getTypeAllocSize(allocaRef.getAllocatedType()) / SOAPartitionBytes;
  if (Indices.size() == NumChunks && Indices.back() < NumChunks)
    return true;
  // Too few indices to form a long enough run, so skip building the array ranges.
  const uint64_t RunThreshold = IGC_GET_FLAG_VALUE(SOASequentialRunThreshold);
  if (Indices.size() < RunThreshold)
    return false;
  return getLargestArrayRun(Indices, GetArrayRanges()) >= RunThreshold;
}

bool SOALayoutChecker::useAggressiveStructSOA() const {
  return IGC_IS_FLAG_ENABLED(EnableAggressiveSOAPromotion) && pInfo && pInfo->baseType &&
         pInfo->baseType->isStructTy() && useNewAlgo(pInfo->baseType);
}

// Called once hasUnsupportedAccess(true) has accepted every access: each access within a chunk is a power of 2 aligned
// to its size, and each larger one is partition-aligned. TransposePrivMem splits the byte offset of an access into a
// chunk number and an intra-chunk offset, so neither the GEP types nor the access width need to match the element
// type. This holds for the accesses through the callee args the alloca is passed to as well: hasUnsupportedAccess and
// visitCallInst check them with the same rules, and resolvePromotedArguments lowers them with TransposePrivMem.
bool SOALayoutChecker::canUseMixedWidthScalarSOA() const {
  if (IGC_IS_FLAG_DISABLED(EnableSOAMixedWidthAccess) || IGC_IS_FLAG_DISABLED(EnableAggressiveSOAPromotion))
    return false;
  return MismatchDetectionStrategy != DefaultLowerGEPStrategy && pInfo && pInfo->useNewAlgoTranspose &&
         pInfo->baseType && !pInfo->baseType->isStructTy();
}

bool SOALayoutChecker::isTransposableAccessType(Type *Ty) const {
  if (Ty->isAggregateType() || Ty->getScalarType()->isPointerTy())
    return false;
  uint64_t Bytes = pDL->getTypeStoreSize(Ty);
  if (Bytes <= SOAPartitionBytes)
    return Bytes > 0 && isPowerOf2_64(Bytes);
  return getSoAMultiChunkVecTy(Ty, SOAPartitionBytes, *pDL) != nullptr;
}

// An SoA-transposed access must cover whole chunks of SOAPartitionBytes, in one of the shapes that
// TransposePrivMem's load/store handlers know how to split:
//   1. exactly one chunk (e.g. float/i32 for a 4-byte partition, or <2 x i16>) - single-chunk path;
//   2. a fixed vector of chunk-wide elements (LLVM's memcpy lowering of float3 sub-fields, e.g.
//      <3 x i32>) - multi-chunk path, split element by element;
//   3. a scalar spanning several chunks (LLVM's 64-bit memcpy lowering, e.g. i64 = 2x4B) - multi-chunk
//      path, recast to <N x iChunk> and split.
// Pointers and aggregates are excluded: TransposePrivMem's <N x iChunk> recast cannot express them.
bool SOALayoutChecker::isChunkSpanningType(Type *Ty) const {
  Type *EltTy = Ty->getScalarType();
  if (Ty->isAggregateType() || EltTy->isPointerTy() || EltTy->isAggregateType())
    return false;

  uint64_t Bytes = pDL->getTypeStoreSize(Ty);
  if (Bytes == SOAPartitionBytes)
    return true;
  auto *WorkTy = getSoAMultiChunkVecTy(Ty, SOAPartitionBytes, *pDL);
  return WorkTy && (WorkTy == Ty || !Ty->isVectorTy());
}

IGCLLVM::FixedVectorType *IGC::getSoAMultiChunkVecTy(Type *Ty, uint64_t ChunkBytes, const DataLayout &DL) {
  if (ChunkBytes == 0 || Ty->isAggregateType() || Ty->getScalarType()->isPointerTy())
    return nullptr;
  uint64_t Bytes = DL.getTypeStoreSize(Ty);
  if (Bytes <= ChunkBytes || (Bytes % ChunkBytes) != 0)
    return nullptr;
  auto *VTy = dyn_cast<IGCLLVM::FixedVectorType>(Ty);
  if (VTy && DL.getTypeStoreSize(VTy->getElementType()) == ChunkBytes)
    return VTy;
  return IGCLLVM::FixedVectorType::get(Type::getIntNTy(Ty->getContext(), (unsigned)ChunkBytes * 8),
                                       (unsigned)(Bytes / ChunkBytes));
}

bool SOALayoutChecker::hasNonNegativeIndices(const llvm::GetElementPtrInst &GEP) const {
  for (auto GTI = gep_type_begin(GEP), GTE = gep_type_end(GEP); GTI != GTE; ++GTI)
    if (!GTI.getStructTypeOrNull() && !computeKnownBits(GTI.getOperand(), *pDL).isNonNegative())
      return false;
  return true;
}

bool SOALayoutChecker::isSoARoot(const llvm::Value *Ptr) const {
  if (Ptr == &allocaRef)
    return true;
  if (auto *A = llvm::dyn_cast<llvm::Argument>(Ptr); A && isSupportedArg(A))
    return true;
  return false;
}

// Return true if a dynamic GEP index contributing Idx * Stride bytes provably leaves the running
// byte offset a multiple of given alignment. Only the trailing zeros of Idx are known, and they
// add to those of the stride, so the product is aligned when the two together cover
// log2(TargetAlignment).
bool SOALayoutChecker::isAlignedDynamicOffset(Value *Idx, uint64_t Stride, uint64_t TargetAlignment) const {
  if (Stride == 0 || !isPowerOf2_32(TargetAlignment))
    return false;

  KnownBits KB = computeKnownBits(Idx, *pDL);
  return KB.countMinTrailingZeros() + IGCLLVM::countr_zero(Stride) >= Log2_32(TargetAlignment);
}

bool SOALayoutChecker::isAlignedChain(Value *Ptr, uint64_t TargetAlignment, bool CheckAllLinks) const {
  int64_t ConstBytes = 0;
  auto AddGEPOffset = [&](const GetElementPtrInst &GEP) {
    for (auto GTI = gep_type_begin(GEP), GTE = gep_type_end(GEP); GTI != GTE; ++GTI) {
      Value *Idx = GTI.getOperand();
      if (StructType *STy = GTI.getStructTypeOrNull()) {
        ConstBytes += pDL->getStructLayout(STy)->getElementOffset(cast<ConstantInt>(Idx)->getZExtValue());
        continue;
      }
      uint64_t Stride = pDL->getTypeAllocSize(GTI.getIndexedType());
      if (auto *CI = dyn_cast<ConstantInt>(Idx)) {
        ConstBytes += CI->getSExtValue() * (int64_t)Stride;
        continue;
      }
      // A dynamic index contributes an unknown multiple of its stride, so it keeps the
      // offset partition-aligned when the stride itself is. If it is not,
      // the alignment can still be provable from the index value.
      if ((Stride % TargetAlignment) != 0 && !isAlignedDynamicOffset(Idx, Stride, TargetAlignment))
        return false;
    }
    return !CheckAllLinks || ConstBytes % (int64_t)TargetAlignment == 0;
  };
  // A real merge (a PHI with several incoming values, or a select) has one offset per incoming pointer, and a pointer
  // of unknown origin (e.g. an unsupported function argument) has an unknown one: neither can be assumed aligned.
  const Value *Root = SoAAcrossFNUtil::stripToSoARoot(Ptr, AddGEPOffset);
  if (!Root || !isSoARoot(Root))
    return false;
  return (ConstBytes % (int64_t)TargetAlignment) == 0;
}

// On the heterogeneous-struct path an i8-typed GEP contributes a raw byte offset to the linearOffset
// TransposePrivMem::handleGEPInstNew carries down the chain, which getChunkNum/getChunkOff then split as
//   chunk = linearOffset >> log2(SOAPartitionBytes)
//   intra = linearOffset &  (SOAPartitionBytes - 1)
// Return true when the offset is provably a multiple of SOAPartitionBytes, so intra collapses to 0 and
// the chunk addressing stays exact.
bool SOALayoutChecker::isSupportedByteGEP(GetElementPtrInst *GEP) const {
  if (GEP->getNumOperands() != 2 || !useAggressiveStructSOA() || !isPowerOf2_32(SOAPartitionBytes))
    return false;

  // A constant offset folds straight into linearOffset. LLVM's memcpy lowering of a struct emits such a
  // GEP for each chunk-sized piece, e.g. `gep i8, ptr %sd, 16`.
  if (auto *CI = dyn_cast<ConstantInt>(GEP->getOperand(1)))
    return (CI->getSExtValue() % SOAPartitionBytes) == 0;

  // A dynamic offset (e.g. a field index scaled by the field size) can only be proven aligned from the
  // value itself. The constant-typed-GEP base it is chained onto contributes an offset getOrGatherInfo
  // already keeps partition-aligned, so proving the dynamic addend aligned is enough.
  return isAlignedDynamicOffset(GEP->getOperand(1), /*Stride=*/1, /*TargetAlignment=*/SOAPartitionBytes);
}

// Return true if the byte offsets this GEP can contribute keep the chunk split in TransposePrivMem's
// load/store handlers correct.
//
// A dynamic index decides which chunk is addressed, so the type it strides over must be a multiple of
// SOAPartitionBytes; otherwise consecutive index values would land at different intra-chunk offsets
// and getChunkNum/getChunkOff would address the wrong bytes. Constant indices and struct field indices
// instead fold into an exact offset that getChunkOff splits into a chunk number plus an intra-chunk
// byte offset, which is precisely how sub-chunk fields (e.g. the i8 members of a 4-byte struct) are
// addressed. Such a constant only has to be partition-aligned when the access below spans whole chunks
// and would therefore straddle a chunk boundary -- RequireAlignedConstant asks for that.
bool SOALayoutChecker::hasPartitionAlignedGEPOffset(GetElementPtrInst *GEP, bool RequireAlignedConstant) const {
  // A byte-typed GEP strides by one, so a dynamic index can only be proven partition-aligned from the
  // index value itself, which is what isSupportedByteGEP does.
  if (GEP->getSourceElementType()->isIntegerTy(8)) {
    return isSupportedByteGEP(GEP);
  }
  int64_t ConstBytes = 0;
  gep_type_iterator GTI = gep_type_begin(GEP);
  for (auto OI = GEP->op_begin() + 1, E = GEP->op_end(); OI != E; ++OI, ++GTI) {
    if (StructType *StTy = GTI.getStructTypeOrNull()) {
      // Struct field indices are required by LLVM to be constant integers.
      unsigned Field = (unsigned)cast<ConstantInt>(*OI)->getZExtValue();
      ConstBytes += (int64_t)pDL->getStructLayout(StTy)->getElementOffset(Field);
      continue;
    }
    int64_t Stride = (int64_t)pDL->getTypeAllocSize(GTI.getIndexedType());
    if (auto *CI = dyn_cast<ConstantInt>(*OI)) {
      ConstBytes += CI->getSExtValue() * Stride;
      continue;
    }
    if ((Stride % (int64_t)SOAPartitionBytes) != 0) {
      return false;
    }
  }
  return !RequireAlignedConstant || (ConstBytes % (int64_t)SOAPartitionBytes) == 0;
}

// TODO: Consider a worklist-based implementation instead.
bool SOALayoutChecker::checkUsers(Value &I) {
  if (IGC_IS_FLAG_ENABLED(DisableSOAPromotion)) {
    return false;
  }

  // The walk needs no cycle guard: the only visitors that recurse back into
  // checkUsers() are bitcast, addrspacecast, GEP and PHI, and visitPHINode()
  // rejects every PHI with more than one incoming value.
  llvm::SaveAndRestore<Value *> RestoreParentOnExit(ParentLevelVal, &I);
  for (Value::user_iterator userIt = I.user_begin(), userE = I.user_end(); userIt != userE; ++userIt) {
    auto &userInst = *cast<Instruction>(*userIt);
    ParentLevelVal = &I;
    if (!visit(userInst)) {
      return false;
    }
  }
  return true;
}

bool SOALayoutChecker::visitBitCastInst(BitCastInst &BI) {
  if (BI.use_empty() || IsBitCastForLifetimeMark(&BI)) {
    return true;
  }
  // no sense in comparing pointer base types on opaque pointers, just check users
  if (AreOpaquePointersEnabled(BI.getContext())) {
    return checkUsers(BI);
  }
  // FIXME: remove this once we only support opaque pointers
  Type *baseT = GetBaseType(IGCLLVM::getNonOpaquePtrEltTy(BI.getType()), true);
  Type *sourceType = GetBaseType(IGCLLVM::getNonOpaquePtrEltTy(BI.getOperand(0)->getType()), true);
  if (baseT->isStructTy() || sourceType->isStructTy()) {
    StructType *bSTy = dyn_cast<StructType>(baseT);
    StructType *sSTy = dyn_cast<StructType>(sourceType);
    IGC_ASSERT(bSTy || sSTy);
    if (bSTy && sSTy && (bSTy == sSTy || bSTy->isLayoutIdentical(sSTy))) {
      return checkUsers(BI);
    }
    // Idiom: bitcast T* → struct* (or vice versa) where the
    // struct pointer is immediately addrspacecast to generic AS for routing.
    // All users must be addrspacecasts; the effective access is still
    // element-granular, so SoA scratch promotion can proceed.
    // NOT safe for GRF promotion (DefaultLowerGEPStrategy): HandleAllocaSources
    // cannot transform addrspacecast/SELECT user chains.
    if (MismatchDetectionStrategy != DefaultLowerGEPStrategy) {
      if (llvm::all_of(BI.users(), [](User *U) { return isa<AddrSpaceCastInst>(U); }))
        return checkUsers(BI);
    }
    // For flat struct promotion (pInfo->baseType = leaf scalar), accept bitcasts
    // from struct* to a non-struct type whose scalar element size matches the leaf
    // scalar. This handles LLVM's memcpy-lowering pattern, e.g.:
    //   bitcast complex* → <4 x i32>*  (copies the first 16 bytes of a 24-byte struct)
    if (IGC_IS_FLAG_ENABLED(EnableAggressiveSOAPromotion) && pInfo && pInfo->baseType) {
      if (sSTy && !bSTy) {
        // Accept struct* → i8* (byte-pointer for address arithmetic in LLVM's memcpy lowering).
        // The downstream gep i8*, N and bitcast i8* → T* will be validated recursively.
        if (baseT->isIntegerTy(8)) {
          return checkUsers(BI);
        }
        if (!pInfo->baseType->isStructTy()) {
          // Flat-struct promotion: accept struct* → T* when T's scalar size matches leaf.
          uint64_t LeafBits = pInfo->baseType->getScalarSizeInBits();
          uint64_t CastElemBits = baseT->getScalarSizeInBits();
          if (LeafBits > 0 && CastElemBits > 0 && CastElemBits == LeafBits) {
            return checkUsers(BI);
          }
        } else if (useNewAlgo(pInfo->baseType)) {
          // Heterogeneous-struct promotion: accept struct* → T* when an access of type T covers whole
          // SoA chunks, e.g. bitcast float3* → <3 x i32>* (12 B = 3×4 B chunks, LLVM's memcpy lowering
          // of float3 sub-fields), bitcast {float,float}* → i64* (8 B = 2×4 B chunks, LLVM's 64-bit
          // memcpy pattern) or bitcast MyStruct* → float* for a leading float field (one chunk).
          return isChunkSpanningType(baseT) ? checkUsers(BI) : false;
        }
      }

      if (bSTy && !sSTy) {
        // Accept i8* → [N x ComplexStruct]* (or ComplexStruct*) for
        // heterogeneous-struct promotion.  This arises from accessing a sub-array
        // field (e.g., sd->closure[]) via i8* pointer arithmetic computed from
        // the parent struct's alloca.
        if (pInfo->baseType->isStructTy() && sourceType->isIntegerTy(8) && useNewAlgo(pInfo->baseType)) {
          return checkUsers(BI);
        }
        // Accept scalar* → struct* when the alloca's baseType is the same scalar.
        // This arises from LLVM select-merging patterns where a scalar array element
        // (e.g., float* from [255 x float]) is bitcast to a struct pointer so that
        // both branches of a select use the same GEP chain.
        if (!pInfo->baseType->isStructTy() && sourceType == pInfo->baseType) {
          return checkUsers(BI);
        }
      }
    }
    return false;
  }

  if (baseT->getScalarSizeInBits() != 0 && baseT->getScalarSizeInBits() == sourceType->getScalarSizeInBits()) {
    const bool sameSize = ((uint32_t)baseT->getPrimitiveSizeInBits() == (uint32_t)sourceType->getPrimitiveSizeInBits());
    isVectorSOA &= sameSize;
    if (newAlgoControl > 1 && baseT->isVectorTy() && !sameSize) {
      return false;
    }
    return checkUsers(BI);
  } else if (baseT->getScalarSizeInBits() != 0 && !baseT->isAggregateType() && !sourceType->isAggregateType() &&
             pDL->getTypeStoreSizeInBits(baseT) == pDL->getTypeStoreSizeInBits(sourceType)) {
    // Total store sizes match — this is a reinterpretation (e.g., <2 x half> vs i32).
    // Mirror the newAlgoControl > 1 vector guard from the scalar-match branch.
    if (newAlgoControl > 1 && baseT->isVectorTy()) {
      return false;
    }
    isVectorSOA = false;
    return checkUsers(BI);
  }

  // SYCL/OpenCL generic-pointer idiom:
  //   (a) bitcast T* → i8*  (private ptr → byte ptr)
  //   (b) bitcast i8* → T*  (byte ptr → element ptr, inverse of the above)
  // Both appear when DPC++ converts private pointers to generic (addrspace 4) and back,
  // or as lifetime marker targets (lifetime.start/end use i8*).
  // Delegate to checkUsers — individual visitors reject unsafe byte-granular accesses
  // (visitLoadInst/visitStoreInst call MismatchDetected which guards element-size checks).
  if (baseT->isIntegerTy(8)) {
    // Case (a): T* → i8* — walk through; checkUsers rejects any non-benign user.
    return checkUsers(BI);
  }
  if (sourceType->isIntegerTy(8)) {
    // Case (b): i8* → T* — the tail of the generic-pointer round-trip.
    return checkUsers(BI);
  }

  // For flat struct promotion (pInfo->baseType = leaf scalar), also accept bitcasts
  // whose destination element size matches the leaf scalar, regardless of the source
  // type.  This handles LLVM's memcpy-lowering remainder pattern:
  //   i8* → <2 x i32>*  (last 8 bytes of a 24-byte struct, after gep i8*, 16)
  if (IGC_IS_FLAG_ENABLED(EnableAggressiveSOAPromotion) && pInfo && pInfo->baseType && !pInfo->baseType->isStructTy()) {
    uint64_t LeafBits = pInfo->baseType->getScalarSizeInBits();
    uint64_t CastElemBits = baseT->getScalarSizeInBits();
    if (LeafBits > 0 && CastElemBits > 0 && CastElemBits == LeafBits) {
      return checkUsers(BI);
    }
  }
  // For heterogeneous-struct promotion (pInfo->baseType = struct, useNewAlgo active),
  // accept T* → U* where U is a non-aggregate, non-pointer primitive whose store
  // size is either:
  //   ≤ SOAPartitionBytes (sub-chunk/single-chunk, e.g. i8*→float*), or
  //   a positive multiple of SOAPartitionBytes (multi-chunk scalar, e.g. float*→i64*).
  // The multi-chunk scalar case arises when LLVM expands memcpy of two consecutive
  // 4B fields as a single 8B i64 load/store.  TransposePrivMem's multi-chunk path
  // handles it by splitting into individual chunk-sized accesses via <N x i32> recast.
  if (useAggressiveStructSOA()) {
    uint64_t CastStoreBytes = pDL->getTypeStoreSize(baseT);
    bool IsSubChunk =
        CastStoreBytes > 0 && CastStoreBytes <= SOAPartitionBytes && isPowerOf2_32((uint32_t)CastStoreBytes);
    bool IsMultiChunkScalar =
        CastStoreBytes > SOAPartitionBytes && (CastStoreBytes % SOAPartitionBytes) == 0 && !baseT->isVectorTy();
    if ((IsSubChunk || IsMultiChunkScalar) && !baseT->isStructTy() && !baseT->isPointerTy()) {
      return checkUsers(BI);
    }
  }
  return false;
}

/// Is \p GEP a byte-offset ("ptradd") GEP, i.e. `getelementptr i8, ptr %p, i64 <n>`?
/// InstCombine canonicalizes constant-index GEPs into this form, whose source and result
/// element type are always i8 - so it says nothing about the type actually accessed.
static bool isByteOffsetGEP(const GetElementPtrInst &GEP) {
  return GEP.getSourceElementType()->isIntegerTy(8) && GEP.getNumIndices() == 1;
}

/// Does \p GEP address whole elements rather than a byte inside one?
/// handleGEPInst already converts such an offset back to an element index
/// (offset / m_idxUnitBytes), so only the pre-checks rejected these GEPs. The division
/// must be exact: a sub-element offset is a genuine byte access no transpose helper can
/// express, and a non-constant one cannot be proven aligned here.
static bool isElementAlignedByteGEP(const GetElementPtrInst &GEP, uint64_t indexUnitBytes) {
  if (indexUnitBytes == 0 || !isByteOffsetGEP(GEP))
    return false;
  auto *Offset = dyn_cast<ConstantInt>(GEP.getOperand(1));
  if (!Offset || Offset->isNegative())
    return false;
  return (Offset->getZExtValue() % indexUnitBytes) == 0;
}

/// Is \p GEP a byte-array GEP, i.e. `getelementptr [N x i8], ptr %p, i64 %i`?
/// Since LLVM 23, InstCombine canonicalizes single-index GEPs into this form. The index
/// then steps N bytes, whatever type is actually accessed.
static bool isByteArrayGEP(const GetElementPtrInst &GEP) {
  auto *ArrTy = dyn_cast<ArrayType>(GEP.getSourceElementType());
  return ArrTy && ArrTy->getElementType()->isIntegerTy(8) && GEP.getNumIndices() == 1;
}

/// Does byte-array \p GEP step over whole elements? handleGEPInst then scales its
/// index by N / IndexUnitBytes, so unlike a byte offset the index may be dynamic.
static bool isElementStrideByteArrayGEP(const GetElementPtrInst &GEP, uint64_t IndexUnitBytes) {
  if (IndexUnitBytes == 0 || !isByteArrayGEP(GEP))
    return false;
  uint64_t StrideBytes = GEP.getSourceElementType()->getArrayNumElements();
  return StrideBytes != 0 && (StrideBytes % IndexUnitBytes) == 0;
}

uint64_t SOALayoutChecker::getByteGEPIndexUnit() const {
  if (!pInfo || !pInfo->baseType)
    return 0;
  // Mirror the helper's m_idxUnitBytes: TransposeHelperPromote indexes the promoted
  // vector in lanes of the base scalar, TransposeHelperPrivateMem strides scratch by the
  // whole baseType. Over-estimating only rejects more, which covers both the byte-precise
  // new algo and a baseType that getOrGatherInfo scalarizes after the walk.
  Type *unitTy =
      (MismatchDetectionStrategy == DefaultLowerGEPStrategy) ? pInfo->baseType->getScalarType() : pInfo->baseType;
  return pDL->getTypeAllocSize(unitTy);
}

// Return true if GEP indexes into the elements of a vector whose element type has padding bits, e.g. <4 x i24>. The
// stride of such an index depends on the LLVM version: LLVM 16 uses the allocation size of the element, LLVM 23 the
// packed element size.
static bool indexesPaddedVectorElements(const GetElementPtrInst &GEP, const DataLayout &DL) {
  // The first index steps over the source element type, so only a later one can index into a vector. A GEP may have
  // no indices at all.
  if (GEP.getNumIndices() < 2)
    return false;
  Type *Ty = GEP.getSourceElementType();
  for (auto I = GEP.idx_begin() + 1, E = GEP.idx_end(); I != E; ++I) {
    // Vector elements are not aggregates, so a vector can only be indexed by the last index.
    if (auto *VTy = dyn_cast<VectorType>(Ty))
      return DL.getTypeSizeInBits(VTy->getElementType()) != DL.getTypeAllocSizeInBits(VTy->getElementType());
    Ty = GetElementPtrInst::getTypeAtIndex(Ty, I->get());
    if (!Ty)
      return true;
  }
  return false;
}

bool SOALayoutChecker::visitGetElementPtrInst(GetElementPtrInst &GEP) {
  // handleGEPInstNew steps a vector index by the allocation size of the element, which is the LLVM stride on every
  // version only for elements without padding bits.
  if (pInfo && pInfo->useNewAlgoTranspose && indexesPaddedVectorElements(GEP, *pDL))
    return false;

  // If the GEP indexes through a simple scalar whose store size
  // differs from the alloca's base scalar type, the old algorithm's
  // handleGEPInst cannot compute correct promoted-vector indices.
  //
  // Skip this check for heterogeneous-struct baseType (useNewAlgo struct path):
  // mixed-size i8/per-field GEPs are expected there and handled by the new-algo
  // transpose path; the scalar-size match only applies to the flat scalar path.
  // Skip it as well for a scalar array lowered byte-precisely (useMixedWidthScalarSOA).
  if (pInfo && pInfo->baseType && !useAggressiveStructSOA() && !useMixedWidthScalarSOA()) {
    const uint64_t IndexUnitBytes = getByteGEPIndexUnit();
    // A byte-array GEP whose stride splits an element has no element index, under
    // either strategy.
    if (isByteArrayGEP(GEP) && !isElementStrideByteArrayGEP(GEP, IndexUnitBytes)) {
      return false;
    }
    Type *gepSrcEltTy = GEP.getSourceElementType();
    // The legacy transposes compute the alloca index in units of the innermost scalar type of
    // the GEP, so that type must have the size of an alloca element. The new transpose does
    // not depend on the GEP type.
    if (!pInfo->useNewAlgoTranspose)
      while (gepSrcEltTy->isArrayTy())
        gepSrcEltTy = gepSrcEltTy->getArrayElementType();
    if (!gepSrcEltTy->isAggregateType() && !gepSrcEltTy->isVectorTy()) {
      uint64_t gepBits = pDL->getTypeStoreSizeInBits(gepSrcEltTy);
      uint64_t baseBits = pDL->getTypeStoreSizeInBits(pInfo->baseType->getScalarType());
      // An element-aligned byte offset or an element-stride byte array is element-granular
      // despite the i8 source type; keep walking and let MismatchDetected validate the
      // accesses reached through it.
      if (gepBits != 0 && baseBits != 0 && gepBits != baseBits && !isElementAlignedByteGEP(GEP, IndexUnitBytes) &&
          !isElementStrideByteArrayGEP(GEP, IndexUnitBytes)) {
        return false;
      }
    }
  }

  // Heterogeneous-struct promotion lowers a GEP chain byte-precisely (handleGEPInstNew), so no
  // element-type match is required -- but every offset the chain can produce must stay on a chunk
  // boundary, otherwise the chunk split of the accesses below would address the wrong bytes. Each
  // GEP on the chain is visited exactly once here, so checking one link at a time covers the chain.
  if (useAggressiveStructSOA() && !hasPartitionAlignedGEPOffset(&GEP, /*RequireAlignedConstant=*/false)) {
    return false;
  }

  return checkUsers(GEP);
}

// addrspacecast is an addrspace re-tag of the same address — exactly
// analogous to a same-element-type bitcast for layout purposes — so we walk
// through it transparently to its users.
bool SOALayoutChecker::visitAddrSpaceCastInst(AddrSpaceCastInst &ASC) { return checkUsers(ASC); }

// A PHI that really merges pointers from several control-flow paths cannot be walked through: the
// transpose helper carries one byte offset down the user chain, and a merge would need one offset
// per incoming block merged first. A single-incoming PHI -- typically an LCSSA node left behind by
// loop simplification -- merges nothing: its block has exactly one predecessor, so the incoming
// pointer, and with it the offset derived for it, dominates every user. Walking through such a PHI
// is as safe as walking through a bitcast.
bool SOALayoutChecker::visitPHINode(PHINode &PHI) {
  if (!IGC_IS_FLAG_ENABLED(EnableAggressiveSOAPromotion)) {
    return false;
  }
  if (PHI.getNumIncomingValues() != 1) {
    return false;
  }
  return checkUsers(PHI);
}

bool SOALayoutChecker::visitIntrinsicInst(IntrinsicInst &II) {
  llvm::Intrinsic::ID IID = II.getIntrinsicID();
  return IID == llvm::Intrinsic::lifetime_start || IID == llvm::Intrinsic::lifetime_end;
}

const SoAArgInfo *SOALayoutChecker::getArgInfo(const Argument *Arg) const {
  if (!SupportedFnArgs)
    return nullptr;
  auto *F = Arg->getParent();
  auto It = SupportedFnArgs->find(F);
  if (It == SupportedFnArgs->end())
    return nullptr;
  auto &ArgInfos = It->second;

  auto InfoIt = llvm::find_if(ArgInfos, [&](const SoAArgInfo &Info) { return Info.ArgIndex == Arg->getArgNo(); });
  if (InfoIt == ArgInfos.end())
    return nullptr;

  IGC_ASSERT_MESSAGE(InfoIt->traces(&allocaRef),
                     "SOALayoutChecker reached an arg whose TracedAllocas do not include checked alloca;");
  return &*InfoIt;
}

bool SOALayoutChecker::isSupportedArg(const Argument *Arg) const { return getArgInfo(Arg) != nullptr; }

bool SOALayoutChecker::getSupportedCalleeArgs(const CallInst &CI, const Value *V,
                                              SmallVectorImpl<Argument *> &CalleeArgs) const {
  Function *Callee = CI.getCalledFunction();
  if (!Callee)
    return false;
  for (unsigned ArgNo = 0; ArgNo != CI.arg_size(); ++ArgNo) {
    if (CI.getArgOperand(ArgNo) != V)
      continue;
    if (ArgNo >= Callee->arg_size())
      return false;
    Argument *Arg = Callee->getArg(ArgNo);
    if (!isSupportedArg(Arg))
      return false;
    CalleeArgs.push_back(Arg);
  }
  return true;
}

bool SOALayoutChecker::visitCallInst(CallInst &CI) {
  // GenISA intrinsics have getIntrinsicID()==not_intrinsic, so InstVisitor routes them here, not to
  // visitIntrinsicInst.

  // Only TransposePrivMem supports predicated loads and cross function allocas.
  if (!pInfo->useNewAlgoTranspose) {
    return false;
  }

  // A GenISA_PredicatedLoad can be SoA-promoted like the plain
  // load it replaced: the transpose only rewrites the pointer operand, preserving
  // the predicate so the masked, non-faulting access semantics are kept.
  if (auto *PLI = dyn_cast<PredicatedLoadIntrinsic>(&CI)) {
    if (!PLI->isSimple()) {
      return false;
    }
    const bool isVectorLoad = PLI->getType()->isVectorTy();
    if (isVectorLoad && !(IGC_IS_FLAG_ENABLED(EnableAggressiveSOAPromotion) && isChunkSpanningType(PLI->getType()))) {
      return false;
    }
    isVectorSOA &= isVectorLoad;
    pInfo->allUsesAreVector &= isVectorLoad;
    return !MismatchDetected(*PLI);
  }

  SmallVector<Argument *, 4> CalleeArgs;
  if (!getSupportedCalleeArgs(CI, ParentLevelVal, CalleeArgs) || CalleeArgs.empty())
    return false;
  return llvm::all_of(CalleeArgs, [&](Argument *Arg) { return checkUsers(*Arg); });
}

// SoA changes the physical order of the bytes of the alloca, so a pointer comparison is only kept valid when the
// transpose can rewrite it using the logical byte offsets: both pointers must be derived from the same root (the
// alloca, or the same promoted callee argument) through inbounds GEPs, or the other one is null.
bool SOALayoutChecker::visitICmpInst(ICmpInst &I) {
  if (IGC_IS_FLAG_DISABLED(EnableAggressiveSOAPromotion) || !pInfo->useNewAlgoTranspose) {
    return false;
  }
  Value *Op0 = I.getOperand(0);
  Value *Op1 = I.getOperand(1);
  if (!Op0->getType()->isPointerTy() || !Op1->getType()->isPointerTy()) {
    return false;
  }
  const unsigned Self = Op0 == ParentLevelVal ? 0 : 1;
  IGC_ASSERT(I.getOperand(Self) == ParentLevelVal);
  Value *Other = I.getOperand(1 - Self);
  // With only inbounds GEPs from the root, the offsets lie within the alloca, and GEPs from a promoted argument with
  // offset have non-negative indices: the offsets are non-negative and compare like the pointers.
  auto IsInBounds = [](const GetElementPtrInst &GEP) { return GEP.isInBounds(); };
  const Value *Root = SoAAcrossFNUtil::stripToSoARoot(ParentLevelVal, IsInBounds);
  if (!Root || !isSoARoot(Root)) {
    return false;
  }
  if (isa<ConstantPointerNull>(Other)) {
    return I.isEquality();
  }
  if (SoAAcrossFNUtil::stripToSoARoot(Other, IsInBounds) != Root) {
    return false;
  }
  switch (I.getPredicate()) {
  case CmpInst::ICMP_EQ:
  case CmpInst::ICMP_NE:
  case CmpInst::ICMP_ULT:
  case CmpInst::ICMP_ULE:
  case CmpInst::ICMP_UGT:
  case CmpInst::ICMP_UGE:
    return true;
  default:
    return false;
  }
}

/// Can the user type be treated as a same-footprint reinterpretation of
/// the alloca element?  Returns true only for int/fp scalars or
/// fixed-vectors-of-int/fp whose store size equals \p allocaStoreBits.
static bool isSameSizeReinterpret(Type *UserTy, unsigned allocaStoreBits, const DataLayout &DL) {
  if (UserTy->isAggregateType())
    return false;
  if (UserTy->isPointerTy())
    return false;
  if (UserTy->isVectorTy()) {
    auto *FVTy = dyn_cast<IGCLLVM::FixedVectorType>(UserTy);
    if (!FVTy || FVTy->getElementType()->isPointerTy())
      return false;
  }
  return (unsigned)DL.getTypeStoreSizeInBits(UserTy) == allocaStoreBits;
}

// Also accepts a vector covering several whole lanes of laneStoreBits, which
// loadEltsFromVecAlloca / storeEltsToVecAlloca split across K = size / lane lanes.
static bool isWholeLaneReinterpret(Type *UserTy, unsigned laneStoreBits, const DataLayout &DL) {
  if (isSameSizeReinterpret(UserTy, laneStoreBits, DL))
    return true;

  if (laneStoreBits == 0)
    return false;
  auto *FVTy = dyn_cast<IGCLLVM::FixedVectorType>(UserTy);
  if (!FVTy || FVTy->getElementType()->isPointerTy())
    return false;
  unsigned userStoreBits = (unsigned)DL.getTypeStoreSizeInBits(UserTy);
  return userStoreBits != 0 && (userStoreBits % laneStoreBits) == 0;
}

// Detect size mismatches between an alloca's element and the corresponding load/store element (directly or via a GEP).
// Return true to disable SOA promotion.
bool IGC::SOALayoutChecker::MismatchDetected(Instruction &I) {
  Type *allocaTy = allocaRef.getAllocatedType();

  auto extractArrayOrVecEleType = [](Type *collectionType) -> Type * {
    Type *result = collectionType;
    while (true) {
      if (auto *arrTy = dyn_cast<ArrayType>(result))
        result = arrTy->getElementType();
      else if (auto *vec = dyn_cast<IGCLLVM::FixedVectorType>(result))
        result = vec->getElementType();
      else
        break;
    }
    return result;
  };

  // Compute allocaEltTy early because we might need it to check for non-promoted type GEPs
  Type *allocaEltTy = extractArrayOrVecEleType(allocaTy);
  while (auto *structTy = dyn_cast<StructType>(allocaEltTy)) {
    if (structTy->getNumElements() != 1)
      break;

    allocaEltTy = extractArrayOrVecEleType(*structTy->element_begin());
  }

  uint64_t allocaEltBitsSize = pDL->getTypeStoreSizeInBits(allocaEltTy);
  IGC_ASSERT(allocaEltBitsSize > 0);
  const uint64_t indexUnitBytes = getByteGEPIndexUnit();
  // A scalar array lowered byte-precisely skips the element-type checks below; only its access type is checked.
  const bool IsMixedWidthScalarSoA = useMixedWidthScalarSOA();

  // Check for byte-level access patterns. This detects memcpy-like patterns where an alloca with multi-byte elements
  // (e.g., [4 x float]) is accessed through i8 GEPs, which the promotion transformation cannot handle correctly.
  if (!IsMixedWidthScalarSoA && !allocaEltTy->isIntegerTy(8) && allocaEltBitsSize > 8) {
    SmallVector<Value *, 16> worklist;
    SmallPtrSet<Value *, 16> visited;

    // Start with the alloca itself
    worklist.push_back(&allocaRef);
    // Also check the accesses in the callees, through the args that receive a pointer to this alloca.
    if (SupportedFnArgs) {
      for (const auto &[F, ArgInfos] : *SupportedFnArgs) {
        for (const SoAArgInfo &Info : ArgInfos) {
          if (Info.traces(&allocaRef))
            worklist.push_back(F->getArg(Info.ArgIndex));
        }
      }
    }

    while (!worklist.empty()) {
      Value *current = worklist.pop_back_val();

      // Skip if already visited
      if (!visited.insert(current).second)
        continue;

      for (User *U : current->users()) {
        if (auto *GEP = dyn_cast<GetElementPtrInst>(U)) {
          // If this GEP uses i8 (byte) indexing into a non-byte alloca element type,
          // this is a memcpy-like pattern that we cannot handle correctly.
          // The transformation would incorrectly treat each byte as a separate
          // element rather than accumulating bytes into complete lanes.
          // Exempt the ptradd form: an exact multiple of the index unit still addresses
          // whole elements, and handleGEPInst converts it back; likewise a byte offset the
          // heterogeneous-struct path can prove lands on a chunk boundary. The type of the
          // access reached through it is validated below.
          if (GEP->getSourceElementType()->isIntegerTy(8) && !isElementAlignedByteGEP(*GEP, indexUnitBytes) &&
              !isSupportedByteGEP(GEP)) {
            pInfo->canUseSOALayout = false;
            return true;
          }
          // Add GEP to worklist to check its users.
          worklist.push_back(GEP);
        } else if (isa<BitCastInst, AddrSpaceCastInst>(U)) {
          // Follow bitcasts and address space casts to find derived pointers.
          worklist.push_back(U);
        }
        // Load/Store/Intrinsics are terminal, don't need to follow them.
      }
    }
  }

  // Skip when we see a non-promoted type GEP with a non-constant (dynamic) byte offset. The legacy (old) algorithm
  // assumes byte offsets map exactly to whole promoted elements (e.g. multiples of the lane size) and cannot safely
  // reconstruct sub‑element (inter-lane or unaligned) accesses. Using it would risk incorrect indexing. A byte-array
  // GEP whose stride covers whole elements is exempt: its dynamic index counts whole elements. So is, on the
  // heterogeneous-struct path, a GEP whose dynamic indices stride over whole SoA chunks: that path lowers the GEP
  // byte-precisely.
  bool IsAggressiveStructSoA = useAggressiveStructSOA();
  for (User *U : allocaRef.users()) {
    if (auto *GEP = dyn_cast<GetElementPtrInst>(U)) {
      auto gepBitsSize = pDL->getTypeStoreSizeInBits(extractArrayOrVecEleType(GEP->getSourceElementType()));
      if (allocaEltBitsSize != gepBitsSize && GEP->getNumOperands() > 1 && !isa<ConstantInt>(GEP->getOperand(1)) &&
          !isElementStrideByteArrayGEP(*GEP, indexUnitBytes) && !IsAggressiveStructSoA && !IsMixedWidthScalarSoA) {
        pInfo->canUseSOALayout = false;
        return true;
      }
    }
  }

  Type *pUserTy = nullptr;
  if (auto *storeInst = dyn_cast<StoreInst>(&I)) {
    pUserTy = storeInst->getValueOperand()->getType();
  } else if (auto *loadInst = dyn_cast<LoadInst>(&I)) {
    pUserTy = loadInst->getType();
  } else if (auto *predLoad = dyn_cast<PredicatedLoadIntrinsic>(&I)) {
    pUserTy = predLoad->getType();
  } else
    return false;

  // Aggregate (struct/array) loads and stores cannot be lowered by any of the promotion
  // paths (loadEltsFromVecAlloca / storeEltsToVecAlloca, and the transpose helpers, all
  // bitcast the value, which is invalid for aggregate types). Reject them explicitly.
  //
  // The size-based checks below do not reliably cover this: getScalarSizeInBits() returns
  // 0 for a struct, so when the parent GEP's result element type is an aggregate too both
  // sides of the pgepTySize != vecTySize comparison are 0 and the whole block is skipped.
  if (pUserTy->isAggregateType()) {
    pInfo->canUseSOALayout = false;
    return true;
  }

  if (IsMixedWidthScalarSoA) {
    if (isTransposableAccessType(pUserTy))
      return false;
    pInfo->canUseSOALayout = false;
    return true;
  }

  uint64_t AllocaSize = 0;
  if (auto *StructTy = dyn_cast<StructType>(allocaEltTy)) {
    // For flat struct promotion (pInfo->baseType = leaf scalar), use the leaf
    // scalar bit-width as the effective element size.  This allows
    // load/store instructions whose element size matches the leaf scalar
    // (e.g. load <4 x i32> through a bitcast of complex*) to pass the size
    // check without comparing against the full struct byte width.
    if (IGC_IS_FLAG_ENABLED(EnableAggressiveSOAPromotion) && pInfo && pInfo->baseType &&
        !pInfo->baseType->isStructTy() && pInfo->baseType->getScalarSizeInBits() > 0) {
      AllocaSize = pInfo->baseType->getScalarSizeInBits();
    } else {
      auto DL = I.getModule()->getDataLayout();
      auto StructLayout = DL.getStructLayout(StructTy);
      AllocaSize = StructLayout->getSizeInBits();
    }
  } else {
    // allocaEltTy has already been stripped of every array/vector layer above, so
    // extractArrayOrVecEleType() would return it unchanged here.
    AllocaSize = allocaEltTy->getScalarSizeInBits();
  }

  auto vecTySize = pUserTy->getScalarSizeInBits();

  auto *pgep = dyn_cast<GetElementPtrInst>(ParentLevelVal);
  // For heterogeneous-struct promotion the parent GEP's element type says nothing about the access:
  // handleGEPInstNew reduces the chain to an exact byte offset (already proven chunk-aligned by
  // visitGetElementPtrInst) and the load/store handlers split the access into SOAPartitionBytes
  // chunks. Any access spanning whole chunks is therefore lowerable, e.g. a `load float` out of
  // `gep [64 x %Closure], ptr %fieldBase, i64 0, i64 %dynIdx` whose element type is a struct.
  if (pgep && useAggressiveStructSOA() && isChunkSpanningType(pUserTy) &&
      hasPartitionAlignedGEPOffset(pgep, /*RequireAlignedConstant=*/true)) {
    return false;
  }

  // A byte-offset or byte-array GEP's result element type is i8 or [N x i8], so it must
  // not be compared against the access type. Its offset is already proven element-aligned;
  // fall through to the access-vs-alloca-element check, which rejects a genuine byte access.
  if (pgep && (isByteOffsetGEP(*pgep) || isElementStrideByteArrayGEP(*pgep, indexUnitBytes)))
    pgep = nullptr;

  // if it's a GEP, we're actually interested in it's element type
  if (pgep) {
    auto pgepTySize = pgep->getResultElementType()->getScalarSizeInBits();
    if (pgepTySize != vecTySize) {
      // Allow reinterpretation when access covers whole GEP elements, but only for the
      // LowerGEP register-promotion path whose lowering (loadEltsFromVecAlloca /
      // storeEltsToVecAlloca) handles cross-type bitcasts.  The legacy
      // TransposeHelperPrivateMem used by PrivateMemoryResolution asserts that
      // scalar lane size == element size, so we must not relax there.
      bool allowed = false;
      if (MismatchDetectionStrategy == DefaultLowerGEPStrategy) {
        unsigned pgepStoreBits = (unsigned)pDL->getTypeStoreSizeInBits(pgep->getResultElementType());
        allowed = isWholeLaneReinterpret(pUserTy, pgepStoreBits, *pDL);
      }
      if (!allowed) {
        pInfo->canUseSOALayout = false;
        return true;
      }
    }

    if (MismatchDetectionStrategy == UseScratchSpacePrivateMemoryOrUseStatelessStrategy) {
      if (pgepTySize != AllocaSize) {
        // Exception: for new-algo struct SOA promotion, a GEP that accesses an
        // individual struct member has pgepTySize == SOAPartitionBytes (< struct size).
        // This is a valid member access — allow it so SOA transposition can proceed.
        const bool IsMemberAccess = IGC_IS_FLAG_ENABLED(EnableAggressiveSOAPromotion) && pInfo && pInfo->baseType &&
                                    pInfo->baseType->isStructTy() && pgepTySize == SOAPartitionBytes * 8;
        if (!IsMemberAccess) {
          pInfo->canUseSOALayout = false;
          return true;
        }
      }
    }
  } else if (vecTySize != AllocaSize) {
    // Allow reinterpretation when total store size matches alloca element size,
    // but only for the LowerGEP register-promotion path (same rationale as the
    // GEP branch above — the legacy PrivateMemoryResolution transpose helper
    // cannot handle cross-type lane reinterpretation).
    bool allowed = false;
    if (MismatchDetectionStrategy == DefaultLowerGEPStrategy) {
      unsigned allocaStoreBits = (unsigned)pDL->getTypeStoreSizeInBits(allocaEltTy);
      allowed = isSameSizeReinterpret(pUserTy, allocaStoreBits, *pDL);
    }
    // For heterogeneous-struct promotion (pInfo->baseType = struct, useNewAlgo active),
    // allow any load/store whose access size is compatible with SoA chunk layout, e.g. a scalar 4B
    // access via i8*→float*/int* (closure[dynamic_idx].field).
    if (!allowed && useAggressiveStructSOA()) {
      allowed = isChunkSpanningType(pUserTy);
    }
    if (!allowed) {
      pInfo->canUseSOALayout = false;
      return true;
    }
  }

  return false;
}

bool SOALayoutChecker::visitLoadInst(LoadInst &LI) {
  bool isVectorLoad = LI.getType()->isVectorTy();
  isVectorSOA &= isVectorLoad;
  pInfo->allUsesAreVector &= isVectorLoad;

  if (MismatchDetected(LI))
    return false;

  return LI.isSimple();
}

bool SOALayoutChecker::visitStoreInst(StoreInst &SI) {
  if (!SI.isSimple())
    return false;
  llvm::Value *pValueOp = SI.getValueOperand();

  // If the value we came from is what gets written instead, the alloca pointer
  // escapes into memory and cannot be promoted.
  if (SI.getPointerOperand() != ParentLevelVal || pValueOp == ParentLevelVal) {
    return false;
  }

  bool isVectorStore = pValueOp->getType()->isVectorTy();
  isVectorSOA &= isVectorStore;
  pInfo->allUsesAreVector &= isVectorStore;

  if (MismatchDetected(SI))
    return false;

  return true;
}

void LowerGEPForPrivMem::MarkNotPromtedAllocas(llvm::AllocaInst &I, IGC::StatusPrivArr2Reg status) {
  const char *reason = nullptr;
  // The reason why the user private variable
  // wasn't promoted to grfs
  switch (status) {
  case StatusPrivArr2Reg::CannotUseSOALayout:
    reason = "CannotUseSOALayout";
    break;
  case StatusPrivArr2Reg::IsDynamicAlloca:
    reason = "IsDynamicAlloca";
    break;
  case StatusPrivArr2Reg::IsNotNativeType:
    reason = "IsNotNativeType";
    break;
  case StatusPrivArr2Reg::OutOfAllocSizeLimit:
    reason = "OutOfAllocSizeLimit";
    break;
  case StatusPrivArr2Reg::OutOfMaxGRFPressure:
    reason = "OutOfMaxGRFPressure";
    break;
  case StatusPrivArr2Reg::NotZeroCost:
    reason = "NotZeroCost";
    break;
  default:
    reason = "NotDefine";
    break;
  }
  MDNode *node = MDNode::get(I.getContext(), MDString::get(I.getContext(), reason));

  UserAddrSpaceMD &userASMD = m_ctx->getUserAddrSpaceMD();
  std::function<void(Instruction *, MDNode *)> markAS_PRIV;
  markAS_PRIV = [&markAS_PRIV, &userASMD](Instruction *instr, MDNode *node) {
    // Avoid instruction which has already md set
    if (!userASMD.Has(instr, LSC_DOC_ADDR_SPACE::PRIVATE)) {
      // Adding this mark because, during compilation the orginal
      // addrspace is changed (for ex. from PRIVATE to GLOBAL) and
      // is not visible on end stages of compilation. This will help
      // to identify - which load/store is related for the private
      // variables of user.

      bool isLoadStore = instr->getOpcode() == Instruction::Store || instr->getOpcode() == Instruction::Load;

      if (isLoadStore) {
        // Add mark for any load/store which will read/write the data from
        // user private variable. This information will be passed
        // to the assembly level.
        userASMD.Set(instr, LSC_DOC_ADDR_SPACE::PRIVATE, node);
      } else {
        // For non-load/store instructions (alloca, GEP, call, PHI, etc.) also
        // carry the reason so the tag survives even if loads/stores are
        // regenerated by later passes (e.g. private-memory-base lowering).
        userASMD.Set(instr, LSC_DOC_ADDR_SPACE::PRIVATE, node);

        bool allowedInst = instr->getOpcode() == Instruction::Alloca || instr->getOpcode() == Instruction::PHI ||
                           instr->getOpcode() == Instruction::GetElementPtr ||
                           instr->getOpcode() == Instruction::PtrToInt || instr->getOpcode() == Instruction::IntToPtr ||
                           instr->isBinaryOp();

        if (allowedInst) {
          for (auto user_i = instr->user_begin(); user_i != instr->user_end(); ++user_i) {
            markAS_PRIV(llvm::dyn_cast<Instruction>(*user_i), node);
          }
        }
      }
    }
  };

  markAS_PRIV(&I, node);
}

void LowerGEPForPrivMem::visitAllocaInst(AllocaInst &I) {
  // Alloca should always be private memory
  IGC_ASSERT(nullptr != I.getType());
  IGC_ASSERT(I.getType()->getAddressSpace() == ADDRESS_SPACE_PRIVATE);

  StatusPrivArr2Reg status = CheckIfAllocaPromotable(&I);
  if (status != StatusPrivArr2Reg::OK) {
    MarkNotPromtedAllocas(I, status);
    return;
  }
  m_allocasToPrivMem.push_back(&I);
}

void TransposeHelper::HandleAllocaSources(Value *v, Value *idx) {
  // A user that uses v more than once (e.g. icmp p, p) is handled once.
  SmallSetVector<Value *, 8> instructions;
  for (Value::user_iterator it = v->user_begin(), e = v->user_end(); it != e; ++it) {
    Value *inst = cast<Value>(*it);
    instructions.insert(inst);
  }

  for (auto instruction : instructions) {
    if (GetElementPtrInst *pGEP = dyn_cast<GetElementPtrInst>(instruction)) {
      handleGEPInst(pGEP, idx);
    } else if (BitCastInst *bitcast = dyn_cast<BitCastInst>(instruction)) {
      m_toBeRemovedGEP.push_back(bitcast);
      HandleAllocaSources(bitcast, idx);
    } else if (AddrSpaceCastInst *asc = dyn_cast<AddrSpaceCastInst>(instruction)) {
      m_toBeRemovedGEP.push_back(asc);
      HandleAllocaSources(asc, idx);
    } else if (StoreInst *pStore = llvm::dyn_cast<StoreInst>(instruction)) {
      handleStoreInst(pStore, idx);
    } else if (LoadInst *pLoad = llvm::dyn_cast<LoadInst>(instruction)) {
      handleLoadInst(pLoad, idx);
    } else if (PredicatedLoadIntrinsic *pPredLoad = dyn_cast<PredicatedLoadIntrinsic>(instruction)) {
      handlePredicatedLoadInst(pPredLoad, idx);
    } else if (ICmpInst *ICmp = dyn_cast<ICmpInst>(instruction)) {
      handleICmpInst(ICmp, v, idx);
    } else if (IntrinsicInst *inst = dyn_cast<IntrinsicInst>(instruction)) {
      handleLifetimeMark(inst);
    } else if (CallInst *Call = dyn_cast<CallInst>(instruction)) {
      handleCallArg(Call, v, idx);
    } else if (PHINode *PPHI = dyn_cast<PHINode>(instruction)) {
      // PHI merges alloca-derived pointers from different control-flow paths.
      // Walk through to the PHI's own users (loads/stores/icmps/etc.). Queue the PHI itself so it
      // disappears with the pointer chain once those users are rewritten; EraseDeadCode skips it if
      // some user survived.
      m_toBeRemovedGEP.push_back(PPHI);
      HandleAllocaSources(PPHI, idx);
    }
  }
}

void TransposeHelper::handlePredicatedLoadInst(PredicatedLoadIntrinsic *, Value *) {
  IGC_ASSERT_MESSAGE(0, "predicated load unsupported by this transpose helper");
}

void TransposeHelper::handleCallArg(CallInst *, Value *, Value *) {
  IGC_ASSERT_MESSAGE(0, "call args unsupported by this transpose helper");
}

void TransposeHelper::handleICmpInst(ICmpInst *, Value *, Value *) {
  IGC_ASSERT_MESSAGE(0, "pointer comparison unsupported by this transpose helper");
}

class TransposeHelperPromote : public TransposeHelper {
public:
  void handleLoadInst(LoadInst *pLoad, Value *pScalarizedIdx);
  void handleStoreInst(StoreInst *pStore, Value *pScalarizedIdx);
  void handleLifetimeMark(IntrinsicInst *inst);
  AllocaInst *pVecAlloca;
  // location of lifetime starts
  llvm::SmallPtrSet<Instruction *, 4> pStartPoints;
  TransposeHelperPromote(AllocaInst *pAI, const DataLayout &DL) : TransposeHelper(DL, false) {
    pVecAlloca = pAI;
    // Determine promoted lane scalar type and record its size in bytes so that
    // GEP indexing through reinterpreted vectors can advance the scalarized
    // index in units of promoted lanes rather than the smaller vector elements.
    llvm::Type *AllocTy = pAI->getAllocatedType();
    llvm::Type *LaneTy = AllocTy->isVectorTy() ? cast<IGCLLVM::FixedVectorType>(AllocTy)->getElementType() : AllocTy;
    m_promotedLaneBytes = (uint32_t)DL.getTypeAllocSize(LaneTy);
    // The scalarized index counts promoted lanes, so that is the unit a byte offset
    // divides by. State it instead of letting handleGEPInst infer it from the byte
    // GEP's pointer operand: that inference only recognizes an alloca, global, load
    // or store base and silently yields 1 behind a preceding GEP, select or phi.
    m_idxUnitBytes = m_promotedLaneBytes;
  }
};

void LowerGEPForPrivMem::handleAllocaInst(llvm::AllocaInst *pAlloca) {
  // Extract the Alloca size and the base Type
  Type *pType = pAlloca->getAllocatedType();
  Type *PBaseType = GetBaseType(pType);
  if (!PBaseType) {
    return;
  }
  PBaseType = PBaseType->getScalarType();
  IGC_ASSERT(PBaseType);
  llvm::AllocaInst *pVecAlloca = createVectorForAlloca(pAlloca, PBaseType);
  if (!pVecAlloca) {
    return;
  }

  IRBuilder<> IRB(pVecAlloca);
  Value *idx = IRB.getInt32(0);
  TransposeHelperPromote helper(pVecAlloca, *m_pDL);
  helper.HandleAllocaSources(pAlloca, idx);
  IGC_ASSERT(nullptr != pAlloca);
  // for uniform alloca, we need to insert an initial definition
  // to keep the promoted vector as uniform in the next round of WIAnalysis
  bool isUniformAlloca = pAlloca->getMetadata("uniform") != nullptr;
  if (isUniformAlloca && pAlloca->getAllocatedType()->isArrayTy()) {
    if (helper.pStartPoints.empty())
      helper.pStartPoints.insert(pAlloca);
    for (auto InsertionPoint : helper.pStartPoints) {
      IRBuilder<> IRB1(InsertionPoint);
      auto pVecF = GenISAIntrinsic::getDeclaration(m_pFunc->getParent(), GenISAIntrinsic::GenISA_vectorUniform,
                                                   pVecAlloca->getAllocatedType());
      auto pVecInit = IRB1.CreateCall(pVecF);
      // create a store of pVecInit into pVecAlloca
      IRB1.CreateStore(pVecInit, pVecAlloca);
    }
  }
  helper.EraseDeadCode();
  if (pAlloca->use_empty()) {
    IGC_ASSERT(m_DT);
    replaceAllDbgUsesWith(*pAlloca, *pVecAlloca, *pVecAlloca, *m_DT);
  }
}

std::pair<unsigned int, Type *> TransposeHelper::getArrSizeAndEltType(Type *T) {
  unsigned int arr_sz = 1;
  Type *retTy{};
  if (T->isStructTy()) {
    arr_sz = 1;
    retTy = T->getStructElementType(0);
  } else if (T->isArrayTy()) {
    arr_sz = int_cast<unsigned int>(T->getArrayNumElements());
    retTy = T->getArrayElementType();
  } else if (T->isVectorTy()) {
    // Based on whether we want the index in number of element or number of vector.
    // Vectors can only contain primitives or pointers, so there's no need for additional
    // logic to account for vectors contained in vectors.
    if (m_vectorIndex) {
      arr_sz = 1;
    } else {
      auto *vTy = cast<IGCLLVM::FixedVectorType>(T);
      unsigned int vector_size_in_bytes = int_cast<unsigned int>(m_DL.getTypeAllocSize(T));
      unsigned int elt_size_in_bytes = int_cast<unsigned int>(m_DL.getTypeAllocSize(vTy->getElementType()));
      // If the vector is a reinterpret of the promoted storage (its element size
      // differs from the promoted lane size), advance the scalarized index in
      // units of promoted lanes, not in units of the smaller vector elements.
      if (m_promotedLaneBytes != 0 && m_promotedLaneBytes != elt_size_in_bytes &&
          (vector_size_in_bytes % m_promotedLaneBytes) == 0) {
        arr_sz = vector_size_in_bytes / m_promotedLaneBytes;
      } else {
        arr_sz = vector_size_in_bytes / elt_size_in_bytes;
      }
    }
    retTy = cast<VectorType>(T)->getElementType();
  } else {
    arr_sz = 1;
    retTy = T; // To preserve past behaviour
  }
  return std::make_pair(arr_sz, retTy);
}

Type *TransposeHelper::getFirstNonScalarSourceElementType(const GetElementPtrInst &GEP) {
  Type *currTy = GEP.getSourceElementType();
  if (getArrSizeAndEltType(currTy).first > 1)
    return currTy;

  const Value *base = GEP.getPointerOperand()->stripPointerCasts();

  if (const auto *AI = dyn_cast<AllocaInst>(base))
    return AI->getAllocatedType();
  if (const auto *GV = dyn_cast<GlobalVariable>(base))
    return GV->getValueType();
  if (const auto *LI = dyn_cast<LoadInst>(base))
    return LI->getType();
  if (const auto *SI = dyn_cast<StoreInst>(base))
    return SI->getValueOperand()->getType();

  return currTy;
}

/// True if the GEP steps over a vector that is not a whole number of promoted lanes,
/// e.g. `<2 x i8>` on i32 lanes. getArrSizeAndEltType can't express such a step in lanes.
static bool hasSubLaneVectorStride(const GetElementPtrInst &GEP, const DataLayout &DL, uint32_t LaneBytes) {
  if (LaneBytes == 0)
    return false;
  for (auto GTI = gep_type_begin(GEP), GTE = gep_type_end(GEP); GTI != GTE; ++GTI) {
    auto *VTy = dyn_cast<IGCLLVM::FixedVectorType>(GTI.getIndexedType());
    if (VTy && DL.getTypeAllocSize(VTy) % LaneBytes != 0)
      return true;
  }
  return false;
}

void TransposeHelper::handleGEPInst(llvm::GetElementPtrInst *pGEP, llvm::Value *idx) {
  // TODO: Add support for GEP attributes: nsw, nuw, inbounds. Currently, neigher the old nor the new algorithm handles
  // them.
  if (useNewAlgo()) {
    handleGEPInstNew(pGEP, idx);
    return;
  }

  IGC_ASSERT(nullptr != pGEP);
  IGC_ASSERT(static_cast<ADDRESS_SPACE>(pGEP->getPointerAddressSpace()) == ADDRESS_SPACE_PRIVATE);
  // Add GEP instruction to remove list
  m_toBeRemovedGEP.push_back(pGEP);
  if (pGEP->use_empty()) {
    // GEP has no users, do nothing.
    return;
  }

  IRBuilder<> IRB(pGEP);
  Value *pScalarizedIdx = IRB.getInt32(0);

  // If the GEP is on i8, its index is a byte offset and must be converted to an element index of the underlying base
  // type.
  if (pGEP->getSourceElementType()->isIntegerTy(8)) {
    uint32_t elementBytes = m_idxUnitBytes;
    // if elementBytes is 0, it means that scalarized index counts innermost scalas
    if (elementBytes == 0) {
      Type *elementTy = getFirstNonScalarSourceElementType(*pGEP);
      while (elementTy->isStructTy() || elementTy->isArrayTy() || elementTy->isVectorTy()) {
        elementTy = getArrSizeAndEltType(elementTy).second;
      }
      elementTy = elementTy->getScalarType();
      elementBytes = (uint32_t)m_DL.getTypeAllocSize(elementTy);
    }

    // The 1st operand is the byte offset, convert bytes to element count.
    Value *byteIndex = IRB.CreateSExtOrTrunc(pGEP->getOperand(1), IRB.getInt32Ty());
    if (elementBytes > 1)
      byteIndex = IRB.CreateSDiv(byteIndex, IRB.getInt32(elementBytes));

    pScalarizedIdx = IRB.CreateAdd(pScalarizedIdx, byteIndex);
    pScalarizedIdx = IRB.CreateAdd(pScalarizedIdx, idx);
    HandleAllocaSources(pGEP, pScalarizedIdx);
    return;
  }

  // A byte-array GEP steps N bytes per index. SOALayoutChecker only accepts it when N is
  // a whole number of index units, so scale the index by that number rather than by N.
  if (isByteArrayGEP(*pGEP)) {
    uint64_t StrideBytes = pGEP->getSourceElementType()->getArrayNumElements();
    IGC_ASSERT_MESSAGE(m_idxUnitBytes != 0 && (StrideBytes % m_idxUnitBytes) == 0,
                       "Byte-array GEP stride is not a whole number of index units");
    // GEP indices are signed, so a narrow index like i8 -1 must step back, not forward.
    Value *ElementIndex = IRB.CreateSExtOrTrunc(pGEP->getOperand(1), IRB.getInt32Ty());
    if (StrideBytes != m_idxUnitBytes)
      ElementIndex = IRB.CreateMul(ElementIndex, IRB.getInt32((uint32_t)(StrideBytes / m_idxUnitBytes)));

    pScalarizedIdx = IRB.CreateAdd(pScalarizedIdx, ElementIndex);
    pScalarizedIdx = IRB.CreateAdd(pScalarizedIdx, idx);
    HandleAllocaSources(pGEP, pScalarizedIdx);
    return;
  }

  // If the source element type is a struct, compute the byte offset of each struct field
  // access and convert it to a flat element index via m_promotedLaneBytes.  This handles
  // GEPs produced when promoting a homogeneous struct alloca (e.g. complex = {float3,float3}
  // promoted to <6 x float>).
  //
  // GEP layout for struct allocas:
  //   operand[0]  = base pointer (pGEP->getPointerOperand())
  //   operand[1]  = outer pointer advance (always constant 0 for an alloca)
  //   operand[2+] = struct field indices (must be constant integers per LLVM spec)
  //
  // Example: gep complex*, alloca, 0, 1, 2
  //   skip operand[1] (outer deref = 0)
  //   operand[2]=1 -> field 1 of complex (= float3), offset = 12B
  //   operand[3]=2 -> field 2 of float3  (= float),  offset = 8B
  //   total = 20B -> element 20/4 = 5 in <6 x float> ✓
  //
  // A GEP striding over a sub-lane vector takes this byte path too; SOALayoutChecker has
  // already proven its offset lane-aligned.
  if ((pGEP->getSourceElementType()->isStructTy() || hasSubLaneVectorStride(*pGEP, m_DL, m_promotedLaneBytes)) &&
      m_promotedLaneBytes > 0) {
    if (!pGEP->use_empty()) {
      IRBuilder<> IRB(pGEP);
      IGC_ASSERT_MESSAGE(pGEP->getNumIndices() >= 1, "Struct GEP must have at least one index");

      // Walk the GEP indices, accumulating the offset into the flat promoted vector.
      int64_t ByteOffset = 0;
      Value *DynLaneOffset = nullptr;

      // Add (Op * StrideBytes) to the running offset: constants fold into ByteOffset,
      // dynamic indices are converted to a lane count and accumulated in DynLaneOffset.
      auto AddIndexStride = [&](Value *Op, uint32_t StrideBytes) {
        if (auto *CI = dyn_cast<ConstantInt>(Op)) {
          ByteOffset += CI->getSExtValue() * (int64_t)StrideBytes;
        } else if (StrideBytes % m_promotedLaneBytes == 0) {
          Value *Op32 = IRB.CreateSExtOrTrunc(Op, IRB.getInt32Ty());
          Value *Lanes = IRB.CreateMul(Op32, IRB.getInt32(StrideBytes / m_promotedLaneBytes));
          DynLaneOffset = DynLaneOffset ? IRB.CreateAdd(DynLaneOffset, Lanes) : Lanes;
        } else {
          // Avoid cases where directly dividing stride with lane would yield 0 due to integer truncation.
          Value *Op32 = IRB.CreateSExtOrTrunc(Op, IRB.getInt32Ty());
          Value *Lanes = IRB.CreateMul(Op32, IRB.getInt32(StrideBytes));
          Lanes = IRB.CreateSDiv(Lanes, IRB.getInt32(m_promotedLaneBytes));
          DynLaneOffset = DynLaneOffset ? IRB.CreateAdd(DynLaneOffset, Lanes) : Lanes;
        }
      };

      Type *CurType = pGEP->getSourceElementType();
      // operand[1] is the outer pointer-advance index: it strides by the whole source
      // element type and does not descend into it. It is usually constant zero for a
      // single-object alloca, but can be a non-zero or dynamic value when the pointer is
      // treated as an array of the source element type, e.g.
      //   getelementptr {half}, ptr %alloca, i64 %k
      AddIndexStride(pGEP->getOperand(1), (uint32_t)m_DL.getTypeAllocSize(CurType));

      // Remaining indices descend into the aggregate one level each.
      for (unsigned I = 1, E = pGEP->getNumIndices(); I < E; ++I) {
        Value *Op = pGEP->getOperand(I + 1);
        if (auto *StTy = dyn_cast<StructType>(CurType)) {
          // Struct field indices are required by LLVM to be constant integers.
          unsigned Field = (unsigned)cast<ConstantInt>(Op)->getZExtValue();
          ByteOffset += (uint32_t)m_DL.getStructLayout(StTy)->getElementOffset(Field);
          CurType = StTy->getStructElementType(Field);
        } else if (CurType->isArrayTy() || CurType->isVectorTy()) {
          Type *EltTy =
              CurType->isArrayTy() ? CurType->getArrayElementType() : cast<VectorType>(CurType)->getElementType();
          AddIndexStride(Op, (uint32_t)m_DL.getTypeAllocSize(EltTy));
          CurType = EltTy;
        } else {
          IGC_ASSERT_MESSAGE(false, "Unexpected non-aggregate type while walking struct GEP indices");
          break;
        }
      }
      IGC_ASSERT_MESSAGE(ByteOffset % (int64_t)m_promotedLaneBytes == 0,
                         "GEP byte offset not aligned to promoted lane size");
      Value *ElemIdx = IRB.CreateAdd(idx, IRB.getInt32((uint32_t)(ByteOffset / (int64_t)m_promotedLaneBytes)));
      if (DynLaneOffset) {
        ElemIdx = IRB.CreateAdd(ElemIdx, DynLaneOffset);
      }
      HandleAllocaSources(pGEP, ElemIdx);
    }
    return;
  }

  // Given %p = getelementptr [4 x [3 x <2 x float>]]* %v, i64 0, i64 %1, i64 %2
  // compute the scalarized index with an auxiliary array [4, 3, 2]:
  //
  // Formula: index = (%1 x 3 + %2) x 2
  //
  Type *T = pGEP->getSourceElementType();
  for (unsigned i = 0, e = pGEP->getNumIndices(); i < e; ++i) {
    // If T is VectorType we should be at the last loop iteration. This will break things only if m_vectorIndex == true.
    IGC_ASSERT_MESSAGE(!m_vectorIndex || (!T->isVectorTy() || (i == (e - 1))),
                       "GEPs shouldn't index into vector elements.");
    // https://llvm.org/docs/GetElementPtr.html#can-gep-index-into-vector-elements

    auto GepOpnd = IRB.CreateSExtOrTrunc(pGEP->getOperand(i + 1), IRB.getInt32Ty());

    auto [arr_sz, eltTy] = getArrSizeAndEltType(T);

    pScalarizedIdx = IRB.CreateAdd(pScalarizedIdx, GepOpnd);
    pScalarizedIdx = IRB.CreateMul(pScalarizedIdx, IRB.getInt32(arr_sz));

    T = eltTy;
  }
  while (T->isStructTy() || T->isArrayTy() || T->isVectorTy()) {
    auto [arr_sz, eltTy] = getArrSizeAndEltType(T);

    pScalarizedIdx = IRB.CreateMul(pScalarizedIdx, IRB.getInt32(arr_sz));

    T = eltTy;
  }
  pScalarizedIdx = IRB.CreateAdd(pScalarizedIdx, idx);
  HandleAllocaSources(pGEP, pScalarizedIdx);
}

void TransposeHelper::handleGEPInstNew(llvm::GetElementPtrInst *pGEP, llvm::Value *idx) {
  IGC_ASSERT(nullptr != pGEP);
  // SOALayoutChecker walks through addrspacecasts, so the chain may continue in the generic address space. The
  // load/store handlers address the SoA buffer through a private pointer either way.
  IGC_ASSERT(static_cast<ADDRESS_SPACE>(pGEP->getPointerAddressSpace()) == ADDRESS_SPACE_PRIVATE ||
             static_cast<ADDRESS_SPACE>(pGEP->getPointerAddressSpace()) == ADDRESS_SPACE_GENERIC);
  // Add GEP instruction to remove list
  m_toBeRemovedGEP.push_back(pGEP);
  if (pGEP->use_empty()) {
    // GEP has no users, do nothing.
    return;
  }

  auto isIntZero = [](Value *V) {
    ConstantInt *CI = dyn_cast<ConstantInt>(V);
    return (CI && CI->isZero());
  };

  IRBuilder<> IRB(pGEP);
  // linearOffset : byte offset of int32 (could be negative). An inbounds GEP keeps every intermediate address within
  // the alloca, so its narrowed arithmetic cannot overflow. Without inbounds the offsets may wrap and cancel out later
  // in the chain, so the narrowed arithmetic has to wrap as well.
  const bool NoSignedWrap = pGEP->isInBounds();
  Value *linearOffset = IRB.getInt32(0);
  gep_type_iterator GTI = gep_type_begin(pGEP);
  for (auto OI = pGEP->op_begin() + 1, E = pGEP->op_end(); OI != E; ++OI, ++GTI) {
    Value *ix = *OI;
    Value *OffsetVal;
    if (StructType *StTy = GTI.getStructTypeOrNull()) {
      unsigned Field = int_cast<unsigned>(cast<ConstantInt>(ix)->getZExtValue());
      uint64_t Offset = m_DL.getStructLayout(StTy)->getElementOffset(Field);
      OffsetVal = IRB.getInt32((uint32_t)Offset);
    } else {
      Value *NewIx = IRB.CreateSExtOrTrunc(ix, linearOffset->getType());
      // OffsetVal = NewIx * tyBytes
      if (isIntZero(NewIx)) {
        OffsetVal = NewIx;
      } else {
        Type *Ty = GTI.getIndexedType();
        uint64_t tyBytes = m_DL.getTypeAllocSize(Ty);
        OffsetVal = IRB.CreateMul(NewIx, IRB.getInt32((uint32_t)tyBytes), "", /*HasNUW=*/false, NoSignedWrap);
      }
    }
    // linearOffset += OffsetVal
    if (!isIntZero(OffsetVal)) {
      if (isIntZero(linearOffset))
        linearOffset = OffsetVal;
      else
        linearOffset = IRB.CreateAdd(linearOffset, OffsetVal, "", /*HasNUW=*/false, NoSignedWrap);
    }
  }
  // linearOffset += idx
  if (!isIntZero(idx))
    linearOffset = IRB.CreateAdd(linearOffset, idx);
  HandleAllocaSources(pGEP, linearOffset);
}

// Load a value scalar/vector <N * DstScalarTy> out of a private alloca that has been promoted to a flat vector <M *
// SrcScalarTy>. This assumes the GEP lowering has already produced a linear lane index pScalarizedIdx into that
// promoted vector.
//
// The implementation supports two scenarios:
// 1. Simple path (SrcBits == DstBits). In this case the destination element width matches the promoted lane width, so
// only need to extract N consecutive lanes and legalize type differences.
// 2. General path (SrcBits != DstBits). In this case, the destination element width differs from the promoted lane
// width. So read K = ceil(N * DstBits / SrcBits) promoted lanes, pack them into a big integer of K*SrcBits bits, trim
// to exactly NeedBits = N * DstBits, then expand to either a scalar or <N * DstScalarType>.
//
// Note, "lane" here means one element of the promoted vecotr <M * SrcScalarTy>.
static Value *loadEltsFromVecAlloca(Type *DstTy, AllocaInst *pVecAlloca, Value *pScalarizedIdx,
                                    IGCLLVM::IRBuilder<> &IRB) {
  IGC_ASSERT(DstTy && pVecAlloca && pScalarizedIdx);
  auto *DstVecTy = dyn_cast<IGCLLVM::FixedVectorType>(DstTy);
  const unsigned N = DstVecTy ? (unsigned)DstVecTy->getNumElements() : 1;
  Type *DstScalarTy = DstTy->getScalarType();

  // Promoted vector type and its scalar element type (destination lanes are of this type).
  auto *PromotedVecTy = cast<IGCLLVM::FixedVectorType>(pVecAlloca->getAllocatedType());
  Type *SrcScalarTy = PromotedVecTy->getElementType();
  const DataLayout &DL = pVecAlloca->getModule()->getDataLayout();

  const uint64_t SrcBits = DL.getTypeStoreSizeInBits(SrcScalarTy);
  const uint64_t DstBits = DL.getTypeStoreSizeInBits(DstScalarTy);
  const uint64_t NeedBits = DstBits * (uint64_t)N;

  IGC_ASSERT_MESSAGE(SrcBits > 0 && DstBits > 0, "Unexpected zero-sized scalar type");

  // Load the entire promoted vector only once, all reads will extract from this value.
  Value *Whole = IRB.CreateLoad(PromotedVecTy, pVecAlloca);

  // Helper for casting a sinlge scalar to an integer with exactly Bits width.
  auto toIntOfWidth = [&](Value *V, uint64_t Bits) -> Value * {
    Type *Ty = V->getType();
    Type *IntTy = IRB.getIntNTy((unsigned)Bits);
    if (Ty->isPointerTy())
      return IRB.CreatePtrToInt(V, IntTy);
    if (Ty->isIntegerTy((unsigned)Bits))
      return V;
    return IRB.CreateBitCast(V, IntTy);
  };

  // Helper for casting an integer back to the requested destination scalar type.
  auto intToDstScalar = [&](Value *VInt) -> Value * {
    if (DstScalarTy->isPointerTy())
      return IRB.CreateIntToPtr(VInt, DstScalarTy);
    if (DstScalarTy->isIntegerTy((unsigned)DstBits))
      return VInt;
    return IRB.CreateBitCast(VInt, DstScalarTy);
  };

  // 1. Fast path
  if (SrcBits == DstBits) {
    if (!DstVecTy) {
      // This is scalar read: extract one lane, legalize type, and return.
      Value *Elem = IRB.CreateExtractElement(Whole, pScalarizedIdx);
      Type *Ty = Elem->getType();
      if (Ty == DstScalarTy)
        return Elem;
      if (Ty->isPointerTy() && DstScalarTy->isIntegerTy((unsigned)DstBits))
        return IRB.CreatePtrToInt(Elem, DstScalarTy);
      if (Ty->isIntegerTy((unsigned)SrcBits) && DstScalarTy->isPointerTy())
        return IRB.CreateIntToPtr(Elem, DstScalarTy);
      return IRB.CreateBitCast(Elem, DstScalarTy);
    }

    // This is vector read: extract N lanes, legalize per lane type, build <N * DstScalarTy>.
    Type *RetVecTy = IGCLLVM::FixedVectorType::get(DstScalarTy, N);
    Value *Result = PoisonValue::get(RetVecTy);
    for (unsigned i = 0; i < N; ++i) {
      Value *Off = ConstantInt::get(pScalarizedIdx->getType(), i);
      Value *Idx = IRB.CreateAdd(pScalarizedIdx, Off);
      Value *Elem = IRB.CreateExtractElement(Whole, Idx);
      if (Elem->getType() != DstScalarTy) {
        if (Elem->getType()->isPointerTy() && DstScalarTy->isIntegerTy((unsigned)DstBits))
          Elem = IRB.CreatePtrToInt(Elem, DstScalarTy);
        else if (Elem->getType()->isIntegerTy((unsigned)SrcBits) && DstScalarTy->isPointerTy())
          Elem = IRB.CreateIntToPtr(Elem, DstScalarTy);
        else
          Elem = IRB.CreateBitCast(Elem, DstScalarTy);
      }
      Result = IRB.CreateInsertElement(Result, Elem, Off);
    }
    return Result;
  }

  // 2. General path
  //
  // Algorithm:
  // 1. Determine how many promoted lanes are needed, K = ceil(NeedBits / SrcBits).
  // 2. Extract those K lanes as integers i{SrcBits} and pack into a <K * iSrcBits>.
  // 3. Bitcast <K * iSrcBits> to a single i{K*SrcBits} integer.
  // 4. Truncate to exactly NeedBits.
  // 5. Expand to the requested result type: For scalars, intToDstScalar(i{DstBits}). For vectors, bitcast to <N *
  // iDstBits>, then per lane inttoptr if pointer elements, otherwise just bitcast to <N * DstScalarTy>.
  const uint64_t K = (NeedBits + SrcBits - 1) / SrcBits; // ceil

  // Build <K * iSrcBits> by extracting K consecutive promoted lanes starting at pScalarizedIdx.
  Type *IntSrcTy = IRB.getIntNTy((unsigned)SrcBits);
  IGCLLVM::FixedVectorType *PackVecIntTy = IGCLLVM::FixedVectorType::get(IntSrcTy, (unsigned)K);
  Value *PackVecInt = PoisonValue::get(PackVecIntTy);

  for (uint64_t i = 0; i < K; ++i) {
    Value *Off = ConstantInt::get(pScalarizedIdx->getType(), (uint64_t)i);
    Value *Idx = IRB.CreateAdd(pScalarizedIdx, Off);
    Value *SrcElem = IRB.CreateExtractElement(Whole, Idx);
    Value *SrcElemInt = toIntOfWidth(SrcElem, SrcBits);
    PackVecInt = IRB.CreateInsertElement(PackVecInt, SrcElemInt, Off);
  }

  // Concatenate the K integers into a single i{K*SrcBits} by bitcasting the vector.
  Type *BigIntTy = IRB.getIntNTy((unsigned)(K * SrcBits));
  Value *BigInt = IRB.CreateBitCast(PackVecInt, BigIntTy);

  // Trim to the requested width.
  Value *NeedInt = (NeedBits == K * SrcBits) ? BigInt : IRB.CreateTrunc(BigInt, IRB.getIntNTy((unsigned)NeedBits));

  // Expand to the user-visible return type.
  if (!DstVecTy) {
    // For scalars, i{DstBits} into DstScalarTy.
    return intToDstScalar(NeedInt);
  }

  // For vectors, bitcast to <N * iDstBits>, then change element type if needed.
  IGCLLVM::FixedVectorType *VecIntTy = IGCLLVM::FixedVectorType::get(IRB.getIntNTy((unsigned)DstBits), N);
  IGC_ASSERT(NeedBits == (uint64_t)DL.getTypeStoreSizeInBits(VecIntTy));
  Value *AsIntVec = IRB.CreateBitCast(NeedInt, VecIntTy);

  if (!DstScalarTy->isPointerTy()) {
    if (DstScalarTy->isIntegerTy((unsigned)DstBits))
      return AsIntVec;
    return IRB.CreateBitCast(AsIntVec, IGCLLVM::FixedVectorType::get(DstScalarTy, N));
  }

  IGCLLVM::FixedVectorType *RetVecTy = IGCLLVM::FixedVectorType::get(DstScalarTy, N);
  Value *Ret = PoisonValue::get(RetVecTy);
  for (unsigned i = 0; i < N; ++i) {
    Value *LaneIdx = ConstantInt::get(IRB.getInt32Ty(), i);
    Value *LaneInt = IRB.CreateExtractElement(AsIntVec, LaneIdx);
    Value *LanePtr = IRB.CreateIntToPtr(LaneInt, DstScalarTy);
    Ret = IRB.CreateInsertElement(Ret, LanePtr, LaneIdx);
  }
  return Ret;
}

void TransposeHelperPromote::handleLoadInst(LoadInst *pLoad, Value *pScalarizedIdx) {
  IGC_ASSERT(nullptr != pLoad);
  IGC_ASSERT(pLoad->isSimple());
  IGCLLVM::IRBuilder<> IRB(pLoad);
  Value *Val = loadEltsFromVecAlloca(pLoad->getType(), pVecAlloca, pScalarizedIdx, IRB);
  pLoad->replaceAllUsesWith(Val);
  pLoad->eraseFromParent();
}

// Store a scalar/vector value into a promoted private alloca that is represented as a flat vector.
//
// The implementation is built on the following assumptions:
// - The promoted destination is a vector <M * SrcScalarTy> where SrcScalarTy is the element type chosen for the
// promoted alloca.
// - The source to store (StoreVal) is either a) a scalar of arbitrary type/width or b) a vector <N * DstScalarTy> of
// arbitrary lane type/width.
// - The GEP lowering has already produced a linear element index pScalarizedIdx into the promoted vector. This
// implementation writes the source bytes begining at that index but can possibly span multiple lanes.
//
// Overview of the algorithm:
// 1. Normalize the source scalar/vector into a single integer of NeedBits (the exact size of the payload to store)
// 2. Split the integer into K parts, where each chunk has the bit-width of a promoted lane (SrcBits).
// 3. Bitcast/convert through inttoptr each chunk back to SrcScalarTy (if needed) and insert the chunks into consecutive
// promoted lanes.
// 4. Store the promoted vector back to the alloca.
static void storeEltsToVecAlloca(Value *StoreVal, AllocaInst *pVecAlloca, Value *pScalarizedIdx,
                                 IGCLLVM::IRBuilder<> &IRB) {
  IGC_ASSERT(StoreVal && pVecAlloca && pScalarizedIdx);

  // Destination (the promoted private is a vector <M * SrcScalarTy>)
  auto *PromotedVecTy = cast<IGCLLVM::FixedVectorType>(pVecAlloca->getAllocatedType());
  Type *SrcScalarTy = PromotedVecTy->getElementType();
  const DataLayout &DL = pVecAlloca->getModule()->getDataLayout();

  // Calculate lane count (N) and lane scalar type from the store source value.
  Type *ValTy = StoreVal->getType();
  const unsigned N = ValTy->isVectorTy() ? (unsigned)cast<IGCLLVM::FixedVectorType>(ValTy)->getNumElements() : 1;
  Type *DstScalarTy = ValTy->isVectorTy() ? cast<VectorType>(ValTy)->getElementType() : ValTy;

  // Calculate sizes of the source promoted lane, destination lane, and the total payload to store.
  const uint64_t SrcBits = DL.getTypeStoreSizeInBits(SrcScalarTy);
  const uint64_t DstBits = DL.getTypeStoreSizeInBits(DstScalarTy);
  const uint64_t NeedBits = DstBits * (uint64_t)N;

  // Convert a lane value of arbitrary-type to an integer of the exact bit width (DstBits).
  auto toIntOfWidth = [&](Value *V, uint64_t Bits) -> Value * {
    Type *IntTy = IRB.getIntNTy((unsigned)Bits);
    Type *Ty = V->getType();
    if (Ty->isPointerTy())
      return IRB.CreatePtrToInt(V, IntTy);
    if (Ty->isIntegerTy((unsigned)Bits))
      return V;
    return IRB.CreateBitCast(V, IntTy); // float-like
  };

  // Convert an integer chunk of SrcBits back to the promoted lane scalar type (SrcScalarTy).
  auto intToSrcScalar = [&](Value *VInt) -> Value * {
    if (SrcScalarTy->isPointerTy())
      return IRB.CreateIntToPtr(VInt, SrcScalarTy);
    if (SrcScalarTy->isIntegerTy((unsigned)SrcBits))
      return VInt;
    return IRB.CreateBitCast(VInt, SrcScalarTy); // float-like
  };

  // Pack the entire store payload into a single integer of NeedBits.
  // If N == 1, just normalize the scalar. If N > 1, create a vector of lane-sized integers and then bitcast it into one
  // bit integer.
  Value *NeedInt = nullptr;
  if (N == 1) {
    NeedInt = toIntOfWidth(StoreVal, DstBits);
  } else {
    Type *LaneIntTy = IRB.getIntNTy((unsigned)DstBits);
    auto *VecIntTy = IGCLLVM::FixedVectorType::get(LaneIntTy, N);
    Value *AsIntVec = PoisonValue::get(VecIntTy);
    for (unsigned i = 0; i < N; ++i) {
      Value *Lane = IRB.CreateExtractElement(StoreVal, IRB.getInt32(i));
      Value *LaneInt = toIntOfWidth(Lane, DstBits);
      AsIntVec = IRB.CreateInsertElement(AsIntVec, LaneInt, IRB.getInt32(i));
    }
    NeedInt = IRB.CreateBitCast(AsIntVec, IRB.getIntNTy((unsigned)NeedBits));
  }

  // Calculate how many promoted lanes (K) are needed to hold NeedBits. BigBits is the total bits occupied by those
  // lanes.
  const uint64_t K = (NeedBits + SrcBits - 1) / SrcBits;
  const uint64_t BigBits = K * SrcBits;

  // If the store payload does not fill the last lane, zero-extend to K * SrcBits.
  if (NeedBits < BigBits)
    NeedInt = IRB.CreateZExt(NeedInt, IRB.getIntNTy((unsigned)BigBits));

  // Bitcast i(BigBits) into <K x iSrcBits> or in other words split into K chunks.
  auto *IntSrcTy = IRB.getIntNTy((unsigned)SrcBits);
  auto *PackVecIntTy = IGCLLVM::FixedVectorType::get(IntSrcTy, (unsigned)K);
  Value *PackVecInt = IRB.CreateBitCast(NeedInt, PackVecIntTy);

  // Load the current promoted vector, overwrite K consecutive lanes atarting at Idx, and then store the updated vector
  // back.
  Value *Whole = IRB.CreateLoad(PromotedVecTy, pVecAlloca);
  for (unsigned i = 0; i < K; ++i) {
    Value *Off = ConstantInt::get(pScalarizedIdx->getType(), i);
    Value *Idx = IRB.CreateAdd(pScalarizedIdx, Off);
    // Store at constant out-of-range lane outside alloca is UB - drop it
    if (auto *CIdx = dyn_cast<ConstantInt>(Idx); CIdx && CIdx->uge(PromotedVecTy->getNumElements()))
      continue;
    Value *LaneInt = IRB.CreateExtractElement(PackVecInt, IRB.getInt32(i));
    Value *LaneVal = intToSrcScalar(LaneInt);
    Whole = IRB.CreateInsertElement(Whole, LaneVal, Idx);
  }
  IRB.CreateStore(Whole, pVecAlloca);
}

void TransposeHelperPromote::handleStoreInst(llvm::StoreInst *pStore, llvm::Value *pScalarizedIdx) {
  IGC_ASSERT(pStore && pStore->isSimple());
  IGCLLVM::IRBuilder<> IRB(pStore);
  storeEltsToVecAlloca(pStore->getValueOperand(), pVecAlloca, pScalarizedIdx, IRB);
  pStore->eraseFromParent();
}

void TransposeHelperPromote::handleLifetimeMark(IntrinsicInst *inst) {
  IGC_ASSERT(nullptr != inst);
  IGC_ASSERT((inst->getIntrinsicID() == llvm::Intrinsic::lifetime_start) ||
             (inst->getIntrinsicID() == llvm::Intrinsic::lifetime_end));
  if (inst->getIntrinsicID() == llvm::Intrinsic::lifetime_start) {
    pStartPoints.insert(inst);
  }
  m_toBeRemovedGEP.push_back(inst);
}
