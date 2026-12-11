/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#pragma once

#include "common/LLVMWarningsPush.hpp"
#include "llvm/ADT/ArrayRef.h"
#include "common/LLVMWarningsPop.hpp"

#include <memory>
#include <string>

namespace llvm {
class Module;
} // namespace llvm

namespace IGC {
// IGCA target from the !spirv.NonSemantic.IGCA.TargetArchitecture metadata.
std::string getIGCATarget(const llvm::Module &M);

// Drops the IGCA target metadata from all modules unless they all have the same IGCA target.
void dropMismatchedIGCATargets(llvm::ArrayRef<std::unique_ptr<llvm::Module>> Modules);
} // namespace IGC
