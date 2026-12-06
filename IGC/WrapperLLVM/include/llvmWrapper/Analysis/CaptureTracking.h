/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#pragma once

#include "IGC/common/LLVMWarningsPush.hpp"
#include "llvm/Config/llvm-config.h"
// Windows defines PASSTHROUGH as a macro; LLVM uses it as a capture-kind enum.
#pragma push_macro("PASSTHROUGH")
#undef PASSTHROUGH
#include <llvm/Analysis/CaptureTracking.h>
#pragma pop_macro("PASSTHROUGH")
#include "IGC/common/LLVMWarningsPop.hpp"

namespace IGCLLVM {
inline bool PointerMayBeCaptured(const llvm::Value *V, bool ReturnCaptures, unsigned MaxUsesToExplore = 0) {
#if LLVM_VERSION_MAJOR >= 21
  return llvm::PointerMayBeCaptured(V, ReturnCaptures, MaxUsesToExplore);
#else
  // LLVM 21 removed StoreCaptures. Passing its old boolean positionally would
  // silently limit the newer analysis to a single use instead of its default.
  return llvm::PointerMayBeCaptured(V, ReturnCaptures, /*StoreCaptures=*/true, MaxUsesToExplore);
#endif
}
} // namespace IGCLLVM
