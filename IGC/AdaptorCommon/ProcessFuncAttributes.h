/*========================== begin_copyright_notice ============================

Copyright (C) 2017-2021 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#pragma once

#include "common/LLVMWarningsPush.hpp"
#include <llvm/IR/PassManager.h>
#include "common/LLVMWarningsPop.hpp"
#include "llvmWrapper/IR/PassManager.h"

namespace llvm {
class ModulePass;
}

llvm::ModulePass *createProcessFuncAttributesPass();

llvm::ModulePass *createProcessBuiltinMetaDataPass();

llvm::ModulePass *createInsertDummyKernelForSymbolTablePass();

llvm::ModulePass *createCleanupIndirectlyReferencedFunctionsPass();

#if LLVM_VERSION_MAJOR >= 16
// New Pass Manager wrappers. name() returns the legacy pass argument so that
// PrintBefore/PrintAfter=<pass argument> matches under the new pass manager.
class ProcessFuncAttributesNPM : public IGCLLVM::RequiredPassInfoMixin<ProcessFuncAttributesNPM> {
public:
  llvm::PreservedAnalyses run(llvm::Module &M, llvm::ModuleAnalysisManager &AM);
  static llvm::StringRef name() { return "igc-process-func-attributes"; }
};

class ProcessBuiltinMetaDataNPM : public IGCLLVM::RequiredPassInfoMixin<ProcessBuiltinMetaDataNPM> {
public:
  llvm::PreservedAnalyses run(llvm::Module &M, llvm::ModuleAnalysisManager &AM);
  static llvm::StringRef name() { return "igc-process-builtin-metaData"; }
};

class InsertDummyKernelForSymbolTableNPM : public IGCLLVM::RequiredPassInfoMixin<InsertDummyKernelForSymbolTableNPM> {
public:
  llvm::PreservedAnalyses run(llvm::Module &M, llvm::ModuleAnalysisManager &AM);
  static llvm::StringRef name() { return "igc-insert-dummy-kernel-for-symbol-table"; }
};

class CleanupIndirectlyReferencedFunctionsNPM
    : public IGCLLVM::RequiredPassInfoMixin<CleanupIndirectlyReferencedFunctionsNPM> {
public:
  llvm::PreservedAnalyses run(llvm::Module &M, llvm::ModuleAnalysisManager &AM);
  static llvm::StringRef name() { return "igc-cleanup-indirectly-referenced-functions"; }
};
#endif // LLVM_VERSION_MAJOR >= 16
