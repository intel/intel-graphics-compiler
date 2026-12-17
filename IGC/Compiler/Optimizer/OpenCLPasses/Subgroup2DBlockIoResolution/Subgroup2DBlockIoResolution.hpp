/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#pragma once

#include <cstdint>

#include "common/LLVMWarningsPush.hpp"
#include <llvm/ADT/SmallVector.h>
#include <llvm/IR/Instructions.h>
#include <llvm/IR/Type.h>
#include <llvm/Pass.h>
#include <llvm/IR/PassManager.h>
#include <llvm/IR/InstVisitor.h>
#include "common/LLVMWarningsPop.hpp"
#include "llvmWrapper/IR/PassManager.h"

#include "Compiler/CodeGenContextWrapper.hpp"
#include "Compiler/CISACodeGen/helper.h"
#include "Compiler/MetaDataUtilsWrapper.h"
#include "AdaptorOCL/Utils/CacheControlsHelper.h"

#include <memory>
#include <sstream>

namespace IGC {
// Shared implementation. Holds the core logic and is used by both the legacy
// and the new-pass-manager wrappers below; it is not itself an llvm::Pass.
class Subgroup2DBlockIoResolution final : public llvm::InstVisitor<Subgroup2DBlockIoResolution> {
public:
  Subgroup2DBlockIoResolution() = default;
  ~Subgroup2DBlockIoResolution() = default;

  static llvm::StringRef getPassName() { return "Subgroup2DBlockIoResolution"; }

  bool run(llvm::Module &M, CodeGenContext *pCtx, IGCMD::MetaDataUtils *pMdUtils);
  void visitCallInst(llvm::CallInst &CI);

private:
  struct BlockDescription {
    uint32_t ElemBitwidth = 0;
    // in elements
    uint32_t Width = 0;
    uint32_t Height = 0;
    uint32_t NumBlocksV = 0;
  };

  struct MemoryDesc {
    llvm::Value *GlobalMem = nullptr;
    llvm::Value *Width = nullptr;
    llvm::Value *Height = nullptr;
    llvm::Value *Pitch = nullptr;
    llvm::Value *Coord = nullptr;
    llvm::Value *PrivateMem = nullptr;
  };

  enum class Op { Read, ReadTransform, ReadTranspose, Prefetch, Write, Invalid };

  struct Constraints {
    uint32_t ElemBitwidth, MinHeight, MaxHeight, MinWidth, MaxWidth, MinBlocksV, MaxBlocksV, MinElements, MaxElements;
  };

  void visit2DBlockCallInst(llvm::CallInst &CI, const llvm::SmallVector<llvm::StringRef, 3> &Matches, bool IsSPIRV);

  static Op parseOperation(llvm::StringRef OpStr);
  static MemoryDesc extractMemoryDescription(llvm::CallInst &CI, Op OpType, bool IsSPIRV);
  BlockDescription extractBlockDescription(llvm::CallInst &CI);
  static BlockDescription parseBlockDescription(llvm::StringRef Description);
  bool isConstantInt(llvm::Value *Val, llvm::StringRef ValName);
  void emitAdditionalConstraintsError(llvm::CallInst &CI, const BlockDescription &Desc, bool WillReadMoreThanLoaded,
                                      bool Other);
  static bool validateHWConstraints(const BlockDescription &Desc, const llvm::ArrayRef<Constraints> ConstraintsArray);
  bool validateBlockDescription(llvm::CallInst &CI, const Op OpType, const BlockDescription &Desc);
  bool validateBlockDescriptionForRead(llvm::CallInst &CI, const BlockDescription &Desc);
  bool validateBlockDescriptionForReadTransform(llvm::CallInst &CI, const BlockDescription &Desc);
  bool validateBlockDescriptionForReadTranspose(llvm::CallInst &CI, const BlockDescription &Desc);
  bool validateBlockDescriptionForPrefetch(llvm::CallInst &CI, const BlockDescription &Desc);
  bool validateBlockDescriptionForWrite(llvm::CallInst &CI, const BlockDescription &Desc);
  template <typename CCT>
  CacheControlFromMDNodes resolveCacheControlDecorations(llvm::CallInst &CI, llvm::Value *PointerValue, Op OpType);
  llvm::SmallVector<llvm::Value *, 14> getArgs(llvm::CallInst &CI, const MemoryDesc &MemDesc,
                                               const BlockDescription &BlockDesc, Op OpType,
                                               CacheControlFromMDNodes CacheControls);
  llvm::Type *getOverloadedType(llvm::CallInst &CI, Op OpType, const BlockDescription &BlockDesc);
  llvm::Type *getOverloadedTypeCommon(llvm::CallInst &CI, const BlockDescription &BlockDesc);
  llvm::Type *getOverloadedTypeForTransform(llvm::CallInst &CI, const BlockDescription &BlockDesc);
  static llvm::GenISAIntrinsic::ID getIntrinsic(Op OpType);
  void mergeBlocks(Op OpType, BlockDescription &BlockDesc);

  // Variadic template function to emit warnings with formatted message
  template <typename... Args> void emitWarning(const llvm::Value &Context, Args &&...Parts) {
    std::ostringstream Ss;
    (Ss << ... << std::forward<Args>(Parts));
    m_Ctx->EmitWarning(Ss.str().c_str(), &Context);
  }

  template <typename... Args> void emitError(const llvm::Value &Context, Args &&...Parts) {
    std::ostringstream Ss;
    (Ss << ... << std::forward<Args>(Parts));
    m_Ctx->EmitError(Ss.str().c_str(), &Context);
  }

  bool m_Changed = false;
  uint32_t m_SimdSize = 0;
  uint32_t m_GRFSize = 0;
  IGC::CodeGenContext *m_Ctx = nullptr;
  std::unique_ptr<KernelSIMDSizeResolver> m_simdResolver;
  llvm::DenseSet<llvm::Function *> m_BuiltinsToRemove;
};

// Legacy Pass Manager wrapper.
class Subgroup2DBlockIoResolutionLPM final : public llvm::ModulePass {
public:
  static char ID;

  Subgroup2DBlockIoResolutionLPM();
  ~Subgroup2DBlockIoResolutionLPM() = default;

  llvm::StringRef getPassName() const override { return Subgroup2DBlockIoResolution::getPassName(); }

  void getAnalysisUsage(llvm::AnalysisUsage &AU) const override {
    AU.setPreservesCFG();
    AU.addRequired<MetaDataUtilsWrapper>();
    AU.addRequired<CodeGenContextWrapper>();
  }

  bool runOnModule(llvm::Module &M) override {
    return Subgroup2DBlockIoResolution().run(M, getAnalysis<CodeGenContextWrapper>().getCodeGenContext(),
                                             getAnalysis<MetaDataUtilsWrapper>().getMetaDataUtils());
  }
};

#if LLVM_VERSION_MAJOR >= 16
// New Pass Manager wrapper.
class Subgroup2DBlockIoResolutionNPM : public IGCLLVM::RequiredPassInfoMixin<Subgroup2DBlockIoResolutionNPM> {
public:
  llvm::PreservedAnalyses run(llvm::Module &M, llvm::ModuleAnalysisManager &AM);
  static llvm::StringRef name() { return "igc-subgroup-2dblockio-resolution"; }
};
#endif // LLVM_VERSION_MAJOR >= 16
} // namespace IGC
