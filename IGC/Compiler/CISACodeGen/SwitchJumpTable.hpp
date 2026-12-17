/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#pragma once

#include "common/LLVMWarningsPush.hpp"
#include <llvm/ADT/APInt.h>
#include <llvm/IR/Instructions.h>
#include <llvm/IR/PassManager.h>
#include <llvm/Pass.h>
#include "common/LLVMWarningsPop.hpp"
#include "llvmWrapper/IR/PassManager.h"

#include <optional>

namespace IGC {
class CodeGenContext;

// Jump table of a switch (vISA switchjmp): entry I is for the case value
// Low + I, and the entry after the NumEntries case entries is for the default.
// Like LLVM, which zero-extends a switch condition narrower than 32 bits, the
// cases are read as 32-bit signed values.
struct SwitchJumpTable {
  // switchjmp takes up to 255 labels, one of them is for the default.
  static constexpr unsigned MaxNumEntries = 254;

  llvm::APInt Low;
  unsigned NumEntries;

  unsigned getEntry(const llvm::APInt &CaseValue) const {
    return unsigned((CaseValue.zextOrTrunc(32) - Low).getZExtValue());
  }
};

// Returns the jump table for a switch on an 8, 16 or 32-bit value, or nothing
// when its cases do not fit in a switchjmp.
std::optional<SwitchJumpTable> getSwitchJumpTable(const llvm::SwitchInst &SI);

// Returns whether switches are kept until code generation instead of being
// lowered early, on platforms with jump tables.
bool shouldPropagateSwitches(const CodeGenContext &Ctx);

// Lowers the switches like LowerSwitch, except the jump table candidates: those
// that can become jump tables and, with EstimateIfUniform, are not on a value
// that surely differs between the channels.
llvm::ModulePass *createLowerSwitchExceptJumpTableCandidatesPass(bool EstimateIfUniform = true);

#if LLVM_VERSION_MAJOR >= 16
class LowerSwitchExceptJumpTableCandidatesNPM
    : public IGCLLVM::RequiredPassInfoMixin<LowerSwitchExceptJumpTableCandidatesNPM> {
public:
  llvm::PreservedAnalyses run(llvm::Module &M, llvm::ModuleAnalysisManager &AM);
  static llvm::StringRef name() { return "igc-lower-switch-except-jump-table-candidates"; }
};
#endif // LLVM_VERSION_MAJOR >= 16

// Lowers the switches like LowerSwitch, except those on a uniform value that
// can become jump tables.
llvm::FunctionPass *createLowerSwitchExceptJumpTablesPass();
} // namespace IGC
