/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#ifndef IGCLLVM_IR_PASSINSTRUMENTATION_H
#define IGCLLVM_IR_PASSINSTRUMENTATION_H

#include "IGC/common/LLVMWarningsPush.hpp"
#include "llvm/Config/llvm-config.h"
#if LLVM_VERSION_MAJOR >= 24
#include "llvm/IR/IRUnitRef.h"
#include "llvm/Support/Casting.h"
#elif LLVM_VERSION_MAJOR >= 16
#include "llvm/ADT/Any.h"
#endif
#include "IGC/common/LLVMWarningsPop.hpp"

namespace IGCLLVM {

#if LLVM_VERSION_MAJOR >= 24
using PassIRUnitRef = llvm::IRUnitRef;

template <typename IRUnitT> inline const IRUnitT *getPassIRUnit(PassIRUnitRef IR) {
  return llvm::dyn_cast<IRUnitT>(IR);
}
#elif LLVM_VERSION_MAJOR >= 16
using PassIRUnitRef = const llvm::Any &;

template <typename IRUnitT> inline const IRUnitT *getPassIRUnit(PassIRUnitRef IR) {
  const auto *Ptr = llvm::any_cast<const IRUnitT *>(&IR);
  return Ptr ? *Ptr : nullptr;
}
#endif

} // namespace IGCLLVM

#endif // IGCLLVM_IR_PASSINSTRUMENTATION_H
