/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#ifndef IGCLLVM_IR_PASSMANAGER_H
#define IGCLLVM_IR_PASSMANAGER_H

#include "IGC/common/LLVMWarningsPush.hpp"
#include "llvm/Config/llvm-config.h"
#include "llvm/IR/PassManager.h"
#include "IGC/common/LLVMWarningsPop.hpp"

namespace IGCLLVM {

#if LLVM_VERSION_MAJOR >= 23
template <typename DerivedT> using OptionalPassInfoMixin = llvm::OptionalPassInfoMixin<DerivedT>;
template <typename DerivedT> using RequiredPassInfoMixin = llvm::RequiredPassInfoMixin<DerivedT>;
#else
template <typename DerivedT> struct OptionalPassInfoMixin : llvm::PassInfoMixin<DerivedT> {
  static bool isRequired() { return false; }
};

template <typename DerivedT> struct RequiredPassInfoMixin : llvm::PassInfoMixin<DerivedT> {
  static bool isRequired() { return true; }
};
#endif

} // namespace IGCLLVM

#endif // IGCLLVM_IR_PASSMANAGER_H
