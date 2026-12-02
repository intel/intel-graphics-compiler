/*========================== begin_copyright_notice ============================

Copyright (C) 2017-2025 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#pragma once

#include "AdaptorCommon/ImplicitArgs.hpp"
#include "Compiler/MetaDataUtilsWrapper.h"
#include "Compiler/CISACodeGen/GenCodeGenModule.h"

#include "common/LLVMWarningsPush.hpp"
#include <llvm/Pass.h>
#include <llvm/IR/InstVisitor.h>
#include <llvm/IR/PassManager.h>
#include "common/LLVMWarningsPop.hpp"
#include "llvmWrapper/IR/PassManager.h"

namespace IGC {
class WIFuncsAnalysis;

/// @brief  WIFuncResolution pass used for resolving OpenCL WI (work item) functions.
///         This pass depends on the WIFuncAnalysis and AddImplicitArgs passes running before it

// Shared implementation. Holds the logic and is used by both the legacy and the
// new-pass-manager wrappers below; it is not itself an llvm::Pass.
class WIFuncResolution : public llvm::InstVisitor<WIFuncResolution> {
public:
  /// @brief  Constructor
  WIFuncResolution() {}

  /// @brief  Destructor
  ~WIFuncResolution() {}

  /// @brief  Provides name of pass
  static llvm::StringRef getPassName() { return "WIFuncResolution"; }

  /// @brief  Main entry point.
  ///         Finds all OpenCL WI (Work item) function calls and resolve them into an llvm sequence
  /// @param  F The destination function.
  bool runOnFunction(llvm::Function &F, IGCMD::MetaDataUtils *pMdUtils, IGC::CodeGenContext *pCtx);

  /// @brief  Call instructions visitor.
  ///         Checks for OpenCL WI functions and resolves them into appropriate sequence of code
  /// @param  CI The call instruction.
  void visitCallInst(llvm::CallInst &CI);

  /// @brief  Call getlocalID function in module
  /// @param  pInsertBefore - insert getlocalID after the given instruction.
  static llvm::CallInst *CallGetLocalID(llvm::Instruction *pInsertBefore);

private:
  /// @brief  Resolves get_local_id(dim).
  ///         Adds the appropriate sequence of code before the given call instruction
  /// @param  CI The call instruction.
  /// @param  argType The type of the appropriate implicit arg.
  /// @return A value representing the local id
  llvm::Value *getLocalId(llvm::CallInst &CI, ImplicitArg::ArgType argType);

  /// @brief  Resolves get_group_id(dim).
  ///         Adds the appropriate sequence of code before the given call instruction
  /// @param  CI The call instruction.
  /// @return A value representing the group id
  llvm::Value *getGroupId(llvm::CallInst &CI);
  /// @brief  Resolves get_local_thread_id(dim).
  ///         Adds the appropriate sequence of code before the given call instruction
  /// @param  CI The call instruction.
  /// @return A value representing the local thread id
  llvm::Value *getLocalThreadId(llvm::CallInst &CI);

  /// @brief  Resolves get_global_size(dim).
  ///         Adds the appropriate sequence of code before the given call instruction
  /// @param  CI The call instruction.
  /// @return A value representing the global size
  llvm::Value *getGlobalSize(llvm::CallInst &CI);

  /// @brief  Resolves get_local_size(dim).
  ///         Adds the appropriate sequence of code before the given call instruction
  /// @param  CI The call instruction.
  /// @return A value representing the local size
  llvm::Value *getLocalSize(llvm::CallInst &CI);

  /// @brief  Resolves get_enqueued_local_size(dim).
  ///         Adds the appropriate sequence of code before the given call instruction
  /// @param  CI The call instruction.
  /// @return A value representing the enqueued local size
  llvm::Value *getEnqueuedLocalSize(llvm::CallInst &CI);

  /// @brief  Resolves get_global_offset(dim).
  ///         Adds the appropriate sequence of code before the given call instruction
  /// @param  CI The call instruction.
  /// @return A value representing the global offset
  llvm::Value *getGlobalOffset(llvm::CallInst &CI);

  /// @brief  Resolves get_work_dim().
  ///         Adds the appropriate sequence of code before the given call instruction
  /// @param  CI The call instruction.
  /// @return A value representing the work dimension
  llvm::Value *getWorkDim(llvm::CallInst &CI);

  /// @brief  Resolves get_num_groups(dim).
  ///         Adds the appropriate sequence of code before the given call instruction
  /// @param  CI The call instruction.
  /// @return A value representing the number of work groups
  llvm::Value *getNumGroups(llvm::CallInst &CI);

  /// @brief  Resolves get_stage_in_grid_origin().
  ///         Adds the appropriate sequence of code before the given call instruction
  /// @param  CI The call instruction.
  /// @return A value representing the stage in grid origin
  llvm::Value *getStageInGridOrigin(llvm::CallInst &CI);

  /// @brief  Resolves get_stage_in_grid_size().
  ///         Adds the appropriate sequence of code before the given call instruction
  /// @param  CI The call instruction.
  /// @return A value representing the stage in grid size
  llvm::Value *getStageInGridSize(llvm::CallInst &CI);

  /// @brief  Resolves get_sync_buffer().
  ///         Adds the appropriate sequence of code before the given call instruction
  /// @param  CI The call instruction.
  /// @return A value representing the sync buffer
  llvm::Value *getSyncBufferPtr(llvm::CallInst &CI);
  llvm::Value *getProgrammaticCounterArg(llvm::CallInst &CI, ImplicitArg::ArgType argType);

  /// @brief  Resolves get_assert_buffer().
  ///         Adds the appropriate sequence of code before the given call instruction
  /// @param  CI The call instruction.
  /// @return A value representing the assert buffer
  llvm::Value *getAssertBufferPtr(llvm::CallInst &CI);

  /// @brief  Resolves get_region_group_size().
  /// @param  CI The call instruction.
  /// @return A value representing the region group size
  llvm::Value *getRegionGroupSize(llvm::CallInst &CI);

  /// @brief  Resolves get_region_group_wg_count().
  /// @param  CI The call instruction.
  /// @return A value representing the region group wg count
  llvm::Value *getRegionGroupWGCount(llvm::CallInst &CI);

  /// @brief  Resolves get_region_group_barrier_buffer().
  /// @param  CI The call instruction.
  /// @return A value representing the region group barrier buffer
  llvm::Value *getRegionGroupBarrierBufferPtr(llvm::CallInst &CI);

  /// @brief  The implicit arguments of the current function
  ImplicitArgs m_implicitArgs;

  /// @brief  Emit intrinsics to store implicit buffer
  ///         pointer and local id pointer.
  /// @param  Function to add intrinsics to. This has to be
  ///         an entry level, ie kernel function.
  void storeImplicitBufferPtrs(llvm::Function &F);

private:
  /// @brief  Indicates if the pass changed the processed function
  bool m_changed = false;
  IGCMD::MetaDataUtils *m_pMdUtils = nullptr;
  /// @brief  Compilation context, cached at runOnFunction() entry.
  IGC::CodeGenContext *m_ctx = nullptr;
};

// Legacy Pass Manager wrapper.
class WIFuncResolutionLPM : public llvm::FunctionPass {
public:
  static char ID;

  WIFuncResolutionLPM();
  ~WIFuncResolutionLPM() {}

  virtual llvm::StringRef getPassName() const override { return WIFuncResolution::getPassName(); }

  void getAnalysisUsage(llvm::AnalysisUsage &AU) const override {
    AU.addRequired<MetaDataUtilsWrapper>();
    AU.addRequired<CodeGenContextWrapper>();
  }

  virtual bool runOnFunction(llvm::Function &F) override {
    return m_impl.runOnFunction(F, getAnalysis<MetaDataUtilsWrapper>().getMetaDataUtils(),
                                getAnalysis<CodeGenContextWrapper>().getCodeGenContext());
  }

private:
  WIFuncResolution m_impl;
};

#if LLVM_VERSION_MAJOR >= 16
// New Pass Manager wrapper. Modeled as a module pass that loops over the defined
// functions (the seeded context analyses are module-level; IGC passes never use
// skipFunction). name() returns the legacy pass argument so PrintBefore/PrintAfter
// matches under the new pass manager.
class WIFuncResolutionNPM : public IGCLLVM::RequiredPassInfoMixin<WIFuncResolutionNPM> {
public:
  llvm::PreservedAnalyses run(llvm::Module &M, llvm::ModuleAnalysisManager &AM);
  static llvm::StringRef name() { return "igc-wi-func-resolution"; }
};
#endif // LLVM_VERSION_MAJOR >= 16

} // namespace IGC

namespace IGC {
class LowerImplicitArgIntrinsics : public llvm::FunctionPass, public llvm::InstVisitor<LowerImplicitArgIntrinsics> {
public:
  static char ID;

  LowerImplicitArgIntrinsics();

  ~LowerImplicitArgIntrinsics() {}

  virtual llvm::StringRef getPassName() const override { return "LowerImplicitArgIntrinsics"; }

  void getAnalysisUsage(llvm::AnalysisUsage &AU) const override {
    AU.addRequired<MetaDataUtilsWrapper>();
    AU.addRequired<CodeGenContextWrapper>();
  }

  virtual bool runOnFunction(llvm::Function &F) override;

  void visitCallInst(llvm::CallInst &CI);

private:
  GenXFunctionGroupAnalysis *m_FGA = nullptr;
  IGC::CodeGenContext *m_ctx = nullptr;
  std::map<llvm::GenISAIntrinsic::ID, llvm::Instruction *> usedIntrinsicsMap;
  llvm::Value *BuildLoadInst(llvm::CallInst &CI, unsigned int Offset, llvm::Type *DataType);
  // i1: the implicit args buffer declares (struct_size) a size that covers the programmatic counter fields.
  llvm::Value *hasProgrammaticCounterFields(llvm::CallInst &CI, llvm::IRBuilder<> &Builder);
  llvm::Value *getIntrinsicCall(llvm::Function *F, llvm::GenISAIntrinsic::ID IntrinsicID, llvm::Type *DataType);
};
} // namespace IGC
