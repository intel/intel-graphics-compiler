/*========================== begin_copyright_notice ============================

Copyright (C) 2017-2025 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#pragma once
#include "common/LLVMWarningsPush.hpp"
#include <llvm/ADT/STLExtras.h>
#include <llvm/ADT/STLFunctionalExtras.h>
#include <llvm/IR/InstVisitor.h>
#include <llvm/IR/Instructions.h>
#include <llvm/Pass.h>
#include "common/LLVMWarningsPop.hpp"
#include "common/igc_regkeys.hpp"
#include "llvmWrapper/IR/DerivedTypes.h"

#include <vector>
#include <memory>
#include <optional>
#include <utility>

namespace llvm {
class PredicatedLoadIntrinsic;
}

namespace IGC {
enum StatusPrivArr2Reg {
  OK,
  IsDynamicAlloca,
  CannotUseSOALayout,
  IsNotNativeType,
  OutOfAllocSizeLimit,
  OutOfMaxGRFPressure,
  NotZeroCost
};

// Return the vector type TransposePrivMem splits an access of type Ty into, one ChunkBytes chunk per element, or
// nullptr if Ty does not span several whole chunks. A vector of chunk-wide elements is split as it is; any other type
// is bitcast to <N x iChunk>.
IGCLLVM::FixedVectorType *getSoAMultiChunkVecTy(llvm::Type *Ty, uint64_t ChunkBytes, const llvm::DataLayout &DL);

enum MismatchDetectionStrategy {
  UseScratchSpacePrivateMemoryOrUseStatelessStrategy, // TransposeHelperPrivateMem/TransposePrivMem algorithm
  OpenCLShaderStrategy,                               // TransposePrivMem algorithm
  DefaultLowerGEPStrategy                             // LowerGEP
};

// Stores info about how an alloca reaches a function argument.
struct SoATracedAlloca {
  llvm::AllocaInst *Alloca = nullptr;
  // Distinct constant byte offsets from the start of Alloca the argument can point at.
  llvm::SmallVector<int64_t, 2> ConstOffsets;
  bool HasDynamicOffset = false;

  void addOffset(std::optional<int64_t> Offset) {
    if (!Offset)
      HasDynamicOffset = true;
    else if (!llvm::is_contained(ConstOffsets, *Offset))
      ConstOffsets.push_back(*Offset);
  }
  bool mayHaveNonZeroOffset() const {
    return HasDynamicOffset || llvm::any_of(ConstOffsets, [](int64_t Offset) { return Offset != 0; });
  }
};

struct SoAArgInfo {
  unsigned int ArgIndex = 0;
  llvm::SmallVector<SoATracedAlloca, 4> TracedAllocas;
  unsigned int PartitionBytes = 0;

  bool mayHaveNonZeroOffset() const {
    return llvm::any_of(TracedAllocas, [](const SoATracedAlloca &TA) { return TA.mayHaveNonZeroOffset(); });
  }

  const SoATracedAlloca *find(const llvm::AllocaInst *AI) const {
    auto It = llvm::find_if(TracedAllocas, [AI](const SoATracedAlloca &TA) { return TA.Alloca == AI; });
    return It == TracedAllocas.end() ? nullptr : &*It;
  }
  bool traces(const llvm::AllocaInst *AI) const { return find(AI) != nullptr; }
};
using SupportedSoAFnArgs = llvm::DenseMap<llvm::Function *, llvm::SmallVector<SoAArgInfo, 8>>;

/// Tries to promote array in private memory to indexable vector
/// Uses register pressure to make sure it won't cause spilling
llvm::FunctionPass *createPromotePrivateArrayToReg();

struct SOALayoutInfo {
  /// Signifies if SOA layout be applied to this variable.
  bool canUseSOALayout;
  /// The base type that all memory instructions in the use graph operate
  /// upon. Can be a compound type as long as no instruction in the chain
  /// reads from/stores into the underlying smaller strides of the
  /// primitive type.
  llvm::Type *baseType;
  /// Signifies if all memory instructions that operate on a
  /// compound-typed variable are vector-typed.
  bool allUsesAreVector;
  // Partition size for new algorithm
  uint32_t SOAPartitionBytes;
  bool useNewAlgoTranspose = false;

  SOALayoutInfo() : canUseSOALayout(false), baseType(nullptr), allUsesAreVector(false), SOAPartitionBytes(4) {}
  SOALayoutInfo(bool canUseSOALayout, llvm::Type *baseType, bool allUsesAreVector, uint32_t Size)
      : canUseSOALayout(canUseSOALayout), baseType(baseType), allUsesAreVector(false), SOAPartitionBytes(Size) {}
  SOALayoutInfo(SOALayoutInfo &) = default;
  ~SOALayoutInfo() = default;
};

/// Conceptually, this class is quite similar to 'llvm::PtrUseVisitor', but
/// looks to ensure that actual boolean values are returned by 'visit()'
/// calls. Through this depth-first traversal of the alloca's use-graph, we
/// aim to determine if "structure of arrays" layout can be applied to the
/// initialized variable.
///
/// TODO: Consider generalizing the traversal logic as a parent interface
/// (e.g. 'InstUseVisitorBase') so that it could be re-used across IGC.
/// Long-term, we could also propose this general use-based visitor to the
/// LLVM community as an extension/replacement for 'PtrUseVisitor'.
///
/// TODO: Given that PrivateMemoryResolution also relies on SOA layout
/// evaluation, it would be better to factor this out into a separate
/// analysis pass.
class SOALayoutChecker : public llvm::InstVisitor<SOALayoutChecker, bool> {
public:
  friend llvm::InstVisitor<SOALayoutChecker, bool>;

  // isOCL is for testing, it will be removed once testing is done.
  SOALayoutChecker(llvm::AllocaInst &allocaToCheck, bool isOCL, MismatchDetectionStrategy mismatchDetectionStrategy,
                   const SupportedSoAFnArgs *SoAFnArgs = nullptr);
  SOALayoutChecker() = delete;
  ~SOALayoutChecker() = default;
  SOALayoutChecker(const SOALayoutChecker &) = delete;
  SOALayoutChecker operator=(const SOALayoutChecker &) = delete;

  SOALayoutInfo getOrGatherInfo();
  bool isProfitable() const;

  // for new algo
  bool useNewAlgo(llvm::Type *baseTy) const {
    if (MismatchDetectionStrategy == DefaultLowerGEPStrategy)
      return false;
    if (allocaRef.getMetadata("uniform") != nullptr)
      return false;
    if (newAlgoControl > 1)
      return true;
    if (newAlgoControl == 1) {
      if (baseTy->isStructTy())
        return true;
      // Scalar float/int arrays (non-vector base type): enable SoA via
      // TransposePrivMem on the stateless OCL private-memory path so that
      // e.g. In some workloads float stack[255] gets element-stride SoA instead of
      // per-lane AoS scratch.  Vector base types (e.g. <4 x float>) are
      // handled by the existing struct/vector legacy path to preserve the
      // partition-level granularity that those tests expect.
      if (IGC_IS_FLAG_ENABLED(EnablePrivMemNewSOAForScalarArrays) && !baseTy->isVectorTy()) {
        llvm::Type *scalarTy = baseTy->getScalarType();
        return scalarTy->isFloatingPointTy() || scalarTy->isIntegerTy();
      }
    }
    return false;
  }

private:
  llvm::AllocaInst &allocaRef;
  const llvm::DataLayout *pDL;
  std::unique_ptr<SOALayoutInfo> pInfo;
  MismatchDetectionStrategy MismatchDetectionStrategy = DefaultLowerGEPStrategy;
  const SupportedSoAFnArgs *SupportedFnArgs;

  // ===== fields for new algo =====
  // todo: combine the new and old together
  //
  // SOAPartitionBytes : the size of chunk used to divide a buffer
  //   into a sequence of chunks. It should be a power-of-2 number
  //   with minimum value being 4. It is selected to be the larger
  //   of 4 and size of any scalar element type.
  uint32_t SOAPartitionBytes = 4;
  // Result of canUseMixedWidthScalarSOA, set by getOrGatherInfo when it selects the new algorithm, before the users
  // are checked. Its inputs do not change afterwards.
  bool MixedWidthScalarSOA = false;
  // newAlgoControl
  //   The old algo : array of DW[xn]
  //   the new algo : array of DW{xn], array of QW[xn],
  //                  array of structs.
  //    0 : disable new algorithm
  //    1 : enable new algo for structs and scalar (float/int) arrays
  //    2 : enable new algorithm for array of simple struct
  //        array of dw[xn], array of qw[xn]
  //        (not splitting vector, intend to replace the old algo)
  //    3 : 2 plus array of more complicated structs.
  int newAlgoControl = 0;
  uint32_t selectPartitionSize(llvm::Type *Ty);
  // Return true if struct can be transposed
  bool checkStruct(llvm::StructType *StTy);
  // Return true if an access of type Ty maps onto whole SoA chunks, i.e. if
  // TransposePrivMem can lower it (see the implementation for the patterns).
  bool isChunkSpanningType(llvm::Type *Ty) const;
  // Return true if the byte offset of an i8-typed GEP provably lands on a whole
  // promoted element / SoA chunk, i.e. if the transpose helpers can lower it.
  bool isSupportedByteGEP(llvm::GetElementPtrInst *GEP) const;
  // Return true if the byte offsets the GEP can contribute keep the accesses below
  // it chunk-addressable. RequireAlignedConstant additionally demands that the
  // GEP's constant part be partition-aligned, needed when the access below spans
  // whole chunks.
  bool hasPartitionAlignedGEPOffset(llvm::GetElementPtrInst *GEP, bool RequireAlignedConstant) const;
  // Return true if the acceptance rules added for aggressive struct SoA promotion apply: the alloca
  // is on the struct path of the new transpose algorithm and EnableAggressiveSOAPromotion is set.
  // Gating those rules individually, rather than useNewAlgo(), leaves the pre-existing
  // array-of-struct support (EnablePrivMemNewSOATranspose on its own) with its original rules.
  bool useAggressiveStructSOA() const;
  // Return true if the accesses of this scalar array alloca may differ in width from its element type. The value is
  // cached by getOrGatherInfo.
  bool useMixedWidthScalarSOA() const { return MixedWidthScalarSOA; }
  // Return true if EnableSOAMixedWidthAccess applies to this alloca: the new transpose algorithm is selected for a
  // scalar array, EnableAggressiveSOAPromotion is set, and the alloca is not passed to a callee.
  bool canUseMixedWidthScalarSOA() const;
  // Return true if TransposePrivMem can lower an access of type Ty: a power-of-2 access within one chunk, or one it
  // can split into whole chunks (getSoAMultiChunkVecTy).
  bool isTransposableAccessType(llvm::Type *Ty) const;

  bool hasUnprofitableAllocaAccess() const;
  // Collect the distinct constant indices of the alloca accessed through V, which can point at each of VOffsets bytes
  // into the alloca. Returns an empty vector on an unsupported user.
  llvm::SmallVector<uint64_t> collectAllConstArrayIndices(llvm::Value *V, uint64_t ElemSize,
                                                          llvm::ArrayRef<int64_t> VOffsets) const;
  // Byte range [Start, End) of an array in the alloca.
  using ByteRange = std::pair<uint64_t, uint64_t>;
  // Append the byte ranges of the arrays of non-struct elements in Ty, placed at Offset, to Ranges in increasing
  // order.
  static void collectArrayRanges(const llvm::DataLayout &DL, llvm::Type *Ty, uint64_t Offset,
                                 uint64_t SOAPartitionBytes, uint64_t RunThreshold,
                                 llvm::SmallVectorImpl<ByteRange> &Ranges);
  // Return the length of the longest run of consecutive chunks in sorted, unique Indices within one of the
  // ArrayRanges.
  uint64_t getLargestArrayRun(llvm::ArrayRef<uint64_t> Indices, llvm::ArrayRef<ByteRange> ArrayRanges) const;
  // Return true if sorted, unique constant chunk Indices of the alloca cover the whole alloca or contain a run of at
  // least SOASequentialRunThreshold consecutive chunks within one of the array ranges.
  bool isUnprofitableSoAAccessPattern(llvm::ArrayRef<uint64_t> Indices,
                                      llvm::function_ref<llvm::ArrayRef<ByteRange>()> GetArrayRanges) const;

  bool hasUnsupportedAccess(bool IsNewAlgo) const;
  // Return true if every byte offset \p Ptr can carry relative to the alloca is provably a
  // multiple of given alignment.
  bool isAlignedChain(llvm::Value *Ptr, uint64_t TargetAlignment, bool CheckAllLinks = false) const;
  // Return true if a dynamic GEP index contributing \p Idx * \p Stride bytes provably keeps
  // the running byte offset a multiple of given alignment.
  bool isAlignedDynamicOffset(llvm::Value *Idx, uint64_t Stride, uint64_t TargetAlignment) const;
  bool hasNonNegativeIndices(const llvm::GetElementPtrInst &GEP) const;
  bool isSoARoot(const llvm::Value *Ptr) const;
  const SoAArgInfo *getArgInfo(const llvm::Argument *Arg) const;
  bool isSupportedArg(const llvm::Argument *Arg) const;
  bool getSupportedCalleeArgs(const llvm::CallInst &CI, const llvm::Value *V,
                              llvm::SmallVectorImpl<llvm::Argument *> &CalleeArgs) const;
  // ===== end of fields for new algo =====

  bool isVectorSOA = true;
  llvm::Value *ParentLevelVal = nullptr;

  /// This method visits the direct users of the value, aborting
  /// traversal if a false value is returned by any of the visits.
  ///
  /// TODO: Consider a worklist-based implementation instead. If achieved, it
  /// would make sense to rename the method into `enqueueUsers', in adherence with
  /// the convention set by llvm::PtrUseVisitor.
  bool checkUsers(llvm::Value &I);

  /// Given the purpose of the analysis, we can only handle memory
  /// instructions. Default to 'false'.
  bool visitInstruction(llvm::Instruction &I) { return false; }

  bool visitBitCastInst(llvm::BitCastInst &);
  bool visitAddrSpaceCastInst(llvm::AddrSpaceCastInst &);
  bool visitPHINode(llvm::PHINode &);
  bool visitGetElementPtrInst(llvm::GetElementPtrInst &);
  bool visitIntrinsicInst(llvm::IntrinsicInst &);
  bool visitCallInst(llvm::CallInst &);
  bool visitICmpInst(llvm::ICmpInst &);
  bool visitLoadInst(llvm::LoadInst &);
  bool MismatchDetected(llvm::Instruction &LI);
  bool visitStoreInst(llvm::StoreInst &);

  /// Divisor handleGEPInst will apply to a byte-offset ("ptradd") GEP's offset.
  /// 0 until a base type has been determined.
  uint64_t getByteGEPIndexUnit() const;
};

class TransposeHelper {
public:
  TransposeHelper(const llvm::DataLayout &DL, bool vectorIndex)
      : m_vectorIndex(vectorIndex), m_DL(DL), m_promotedLaneBytes(0), m_idxUnitBytes(0) {}
  void HandleAllocaSources(llvm::Value *v, llvm::Value *idx);
  void handleGEPInst(llvm::GetElementPtrInst *pGEP, llvm::Value *idx);
  // Temporary, this is to replace HandleGEPInst
  void handleGEPInstNew(llvm::GetElementPtrInst *pGEP, llvm::Value *idx);
  virtual void handleLoadInst(llvm::LoadInst *pLoad, llvm::Value *pScalarizedIdx) = 0;
  virtual void handleStoreInst(llvm::StoreInst *pStore, llvm::Value *pScalarizedIdx) = 0;
  virtual void handleLifetimeMark(llvm::IntrinsicInst *inst) = 0;
  virtual void handlePredicatedLoadInst(llvm::PredicatedLoadIntrinsic *pPredLoad, llvm::Value *pScalarizedIdx);
  virtual void handleICmpInst(llvm::ICmpInst *ICmp, llvm::Value *SourcePointer, llvm::Value *ScalarizedIdx);
  virtual void handleCallArg(llvm::CallInst *Call, llvm::Value *Ptr, llvm::Value *ScalarizedIdx);
  // For select handleGEPinstNew
  virtual bool useNewAlgo() { return false; }
  void EraseDeadCode();

protected:
  const llvm::DataLayout &m_DL;
  std::vector<llvm::Instruction *> m_toBeRemovedGEP;
  // Size in bytes of one promoted lane element (base scalar chosen for the promoted alloca).
  // Used to correctly scale indices when a use reinterprets memory as a vector
  // of smaller element size (e.g. <8 x i32> over double lanes).
  uint32_t m_promotedLaneBytes;
  // Size of one unit of the scalarized index. Sub-classes, which uses
  // different stride for GEP indexing, must set this in their constructor.
  // e.g. TransposeHelperPrivateMem strides by simdSize * sizeof(SOAInfo::baseType)
  uint32_t m_idxUnitBytes;

private:
  bool m_vectorIndex;
  std::pair<unsigned int, llvm::Type *> getArrSizeAndEltType(llvm::Type *T);
  llvm::Type *getFirstNonScalarSourceElementType(const llvm::GetElementPtrInst &GEP);
};
} // namespace IGC
