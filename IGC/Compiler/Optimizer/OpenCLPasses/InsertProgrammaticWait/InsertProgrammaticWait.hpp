/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#pragma once

#include "common/LLVMWarningsPush.hpp"
#include <llvm/Pass.h>
#include <llvm/IR/PassManager.h>
#include "common/LLVMWarningsPop.hpp"

namespace IGC {
// Inserts a call to the programmatic wait (__spirv_ProgrammaticWaitINTEL) at the start of every kernel that does not
// call it, neither directly nor through a direct callee, so that any kernel can be launched as a dependent launch
// without changes in its code. The pass runs before the built-ins are imported: the later passes add the counter
// address and value implicit arguments and the zebin tokens for the kernel, as they do for a kernel that calls the
// wait itself.
//
// Shared implementation. Holds the logic and is used by both the legacy and the new-pass-manager wrappers below; it is
// not itself an llvm::Pass.
class InsertProgrammaticWait {
public:
  InsertProgrammaticWait() {}
  ~InsertProgrammaticWait() {}

  static llvm::StringRef getPassName() { return "InsertProgrammaticWait"; }

  // Name of the wait as it is mangled by the OpenCL frontend: void __spirv_ProgrammaticWaitINTEL().
  static constexpr const char *WAIT_FUNCTION_NAME = "_Z29__spirv_ProgrammaticWaitINTELv";

  bool run(llvm::Module &M);
};

// Legacy Pass Manager wrapper.
class InsertProgrammaticWaitLPM : public llvm::ModulePass {
public:
  // Pass identification, replacement for typeid
  static char ID;

  InsertProgrammaticWaitLPM();
  ~InsertProgrammaticWaitLPM() {}

  llvm::StringRef getPassName() const override { return InsertProgrammaticWait::getPassName(); }

  void getAnalysisUsage(llvm::AnalysisUsage &AU) const override { AU.setPreservesCFG(); }

  bool runOnModule(llvm::Module &M) override { return InsertProgrammaticWait().run(M); }
};

#if LLVM_VERSION_MAJOR >= 16
// New Pass Manager wrapper. name() returns the legacy pass argument so that
// PrintBefore/PrintAfter=<pass argument> matches under the new pass manager.
class InsertProgrammaticWaitNPM : public llvm::PassInfoMixin<InsertProgrammaticWaitNPM> {
public:
  llvm::PreservedAnalyses run(llvm::Module &M, llvm::ModuleAnalysisManager &AM);
  static llvm::StringRef name() { return "igc-insert-programmatic-wait"; }
  static bool isRequired() { return true; }
};
#endif // LLVM_VERSION_MAJOR >= 16

} // namespace IGC
