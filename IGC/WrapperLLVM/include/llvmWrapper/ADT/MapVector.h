/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#ifndef IGCLLVM_ADT_MAPVECTOR_H
#define IGCLLVM_ADT_MAPVECTOR_H

#include "IGC/common/LLVMWarningsPush.hpp"
#include <llvm/ADT/MapVector.h>
#include <llvm/Config/llvm-config.h>
#include "IGC/common/LLVMWarningsPop.hpp"

namespace IGCLLVM {
// LLVM 20 APIs such as GEPOperator::collectOffset take SmallMapVector;
// their older counterparts require MapVector. Keep the newer container's
// template interface; the fallback does not provide inline storage.
#if LLVM_VERSION_MAJOR >= 20
using llvm::SmallMapVector;
#else
template <typename KeyT, typename ValueT, unsigned N> using SmallMapVector = llvm::MapVector<KeyT, ValueT>;
#endif
} // namespace IGCLLVM

#endif // IGCLLVM_ADT_MAPVECTOR_H
