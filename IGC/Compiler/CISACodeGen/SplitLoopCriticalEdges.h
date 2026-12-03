/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#pragma once

#include "common/LLVMWarningsPush.hpp"
#include <llvm/Pass.h>
#include "common/LLVMWarningsPop.hpp"

namespace IGC {
/// Splits the back-edge of every loop whose header and latch both exit, so that LoopRotate can rotate the loop, and
/// gives each exiting block its own exit block in loops with a constant exit count whose exiting blocks share one, so
/// that LoopSimplify does not merge their exit tests and lose the trip count.
llvm::FunctionPass *createSplitLoopCriticalEdgesPass();
} // namespace IGC
