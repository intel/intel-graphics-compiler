/*========================== begin_copyright_notice ============================

Copyright (C) 2017-2021 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#pragma once

#include "AdaptorCommon/ImplicitArgs.hpp"
#include "Compiler/MetaDataUtilsWrapper.h"
#include "Compiler/CodeGenContextWrapper.hpp"

#include "common/LLVMWarningsPush.hpp"
#include <llvm/Pass.h>
#include <llvm/IR/InstVisitor.h>
#include <llvm/IR/PassManager.h>
#include "common/LLVMWarningsPop.hpp"
#include "llvmWrapper/IR/PassManager.h"

namespace IGC {
class CodeGenContext;
}

namespace IGC {
/// @brief  ImageFuncsAnalysis pass used for analyzing which OpenCL image dimension functions
///         (height, width, depth) are used in the different functions in the module and creating
///         metadata that represents  the implicit image information needded by each function for
///         resolving these function calls

// Shared implementation. Holds the logic and is used by both the legacy and the
// new-pass-manager wrappers below; it is not itself an llvm::Pass.
class ImageFuncsAnalysis : public llvm::InstVisitor<ImageFuncsAnalysis> {
public:
  /// @brief  Constructor
  ImageFuncsAnalysis() {}

  /// @brief  Destructor
  ~ImageFuncsAnalysis() {}

  /// @brief  Provides name of pass
  static llvm::StringRef getPassName() { return "ImageFuncsAnalysis"; }

  /// @brief  Main entry point.
  ///         Runs on all functions defined in the gven module, finds all OpenCL relevant image
  ///         function calls, analyzes them and creates metadata that represents the implicit image
  ///          information needded by each function for resolving these function calls
  /// @param  M The destination module.
  bool run(llvm::Module &M, IGCMD::MetaDataUtils *pMdUtils, IGC::CodeGenContext *pCtx);

  /// @brief  Function entry point.
  ///         Finds all OpenCL relevant image dimension function calls in this function, analyzes them
  ///          and creates metadata that represents the implicit image information needded by this function
  ///         for resolving these function calls
  /// @param  F The destination function.
  bool runOnFunction(llvm::Function &F);

  /// @brief  Call instrucitons visitor.
  ///         Checks for OpenCL image dimension functions and anlyzes it
  /// @param  CI The call instruction.
  void visitCallInst(llvm::CallInst &CI);

  // All image functions needed resolved by implicit arguments
  static const llvm::StringRef GET_IMAGE_HEIGHT;
  static const llvm::StringRef GET_IMAGE_WIDTH;
  static const llvm::StringRef GET_IMAGE_DEPTH;
  static const llvm::StringRef GET_IMAGE_NUM_MIP_LEVELS;
  static const llvm::StringRef GET_IMAGE_CHANNEL_DATA_TYPE;
  static const llvm::StringRef GET_IMAGE_CHANNEL_ORDER;
  static const llvm::StringRef GET_IMAGE1D_ARRAY_SIZE;
  static const llvm::StringRef GET_IMAGE2D_ARRAY_SIZE;
  static const llvm::StringRef GET_IMAGE_NUM_SAMPLES;
  static const llvm::StringRef GET_SAMPLER_ADDRESS_MODE;
  static const llvm::StringRef GET_SAMPLER_NORMALIZED_COORDS;
  static const llvm::StringRef GET_SAMPLER_SNAP_WA_REQUIRED;

private:
  /// @brief Maps each implicit argument type to a set. This set contains
  ///        all function arguments (Value*) that belong to this type.
  ///        For many argument types this set will contain only a single Value*
  ///        (e.g. there is only one payload header), but for others, it will
  ///        contain many values (e.g. there are many IMAGE_WIDTHs, potentially
  ///        one for each image).
  ImplicitArg::ArgMap m_argMap;
  /// @brief  MetaData utils used to generate LLVM metadata
  IGCMD::MetaDataUtils *m_pMDUtils = nullptr;
  /// @brief  Module metadata, cached at run() entry
  ModuleMetaData *m_modMD = nullptr;
  IGC::CodeGenContext *m_pCtx = nullptr;

  /// @brief Indicate whether advanced bindless mode is used.
  ///        If false, implicit image args for information like width, height, etc.
  ///        will be added to m_argMap
  bool m_useAdvancedBindlessMode{};

  // @brief Handling of image/sampler properties query functions varies based on image type.
  //
  //        This distinction arises between standard OpenCL images and bindless images
  //        from the SPV_INTEL_bindless_images extension.
  //
  //        For example: the __builtin_IB_get_snap_wa_reqd function is lowered to an
  //        implicit argument, SAMPLER_SNAP_WA, for standard OpenCL images.
  //        However, for bindless images from the SPV_INTEL_bindless_images extension,
  //        the snap_wa is unsupported. Consequently, it is effectively disabled
  //        by being lowered to a ConstantInt value of 0.
  bool m_useSPVINTELBindlessImages{};

  bool m_useBindlessImageWithSamplerTracking{};
  int m_inlineSamplerIndex = 0;
};

// Legacy Pass Manager wrapper.
class ImageFuncsAnalysisLPM : public llvm::ModulePass {
public:
  static char ID;

  ImageFuncsAnalysisLPM();
  ~ImageFuncsAnalysisLPM() {}

  virtual llvm::StringRef getPassName() const override { return ImageFuncsAnalysis::getPassName(); }

  virtual void getAnalysisUsage(llvm::AnalysisUsage &AU) const override {
    AU.setPreservesCFG();
    AU.addRequired<MetaDataUtilsWrapper>();
    AU.addRequired<CodeGenContextWrapper>();
  }

  virtual bool runOnModule(llvm::Module &M) override {
    return ImageFuncsAnalysis().run(M, getAnalysis<MetaDataUtilsWrapper>().getMetaDataUtils(),
                                    getAnalysis<CodeGenContextWrapper>().getCodeGenContext());
  }
};

#if LLVM_VERSION_MAJOR >= 16
// New Pass Manager wrapper. name() returns the legacy pass argument so that
// PrintBefore/PrintAfter=<pass argument> matches under the new pass manager.
class ImageFuncsAnalysisNPM : public IGCLLVM::RequiredPassInfoMixin<ImageFuncsAnalysisNPM> {
public:
  llvm::PreservedAnalyses run(llvm::Module &M, llvm::ModuleAnalysisManager &AM);
  static llvm::StringRef name() { return "igc-image-func-analysis"; }
};
#endif // LLVM_VERSION_MAJOR >= 16

} // namespace IGC
