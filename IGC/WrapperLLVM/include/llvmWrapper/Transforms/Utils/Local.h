/*========================== begin_copyright_notice ============================

Copyright (C) 2021 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#ifndef IGCLLVM_TRANSFORMS_UTILS_LOCAL_H
#define IGCLLVM_TRANSFORMS_UTILS_LOCAL_H

#include "common/LLVMWarningsPush.hpp"
#include "llvm/Config/llvm-config.h"
#include "llvm/Transforms/Utils/Local.h"
#if LLVM_VERSION_MAJOR >= 24
#include "llvm/Transforms/Utils/MetadataUtils.h"
#endif
#include "llvm/ADT/SmallVector.h"
#include "llvm/IR/ValueHandle.h"
#if LLVM_VERSION_MAJOR >= 24
#include "llvm/IR/DebugInfo.h"
#include "llvm/IR/DebugProgramInstruction.h"
#endif
#include "common/LLVMWarningsPop.hpp"

namespace IGCLLVM {
/// In LLVM 11 first argument changed type from SmallVectorImpl<Instruction*> to SmallVectorImpl<WeakTrackingVH>
/// For LLVM >= 11: Proxy llvm:: call.
/// For LLVM < 11: Unpack WeakTrackingVH and call normally.
inline void RecursivelyDeleteTriviallyDeadInstructions(llvm::SmallVectorImpl<llvm::WeakTrackingVH> &DeadInsts,
                                                       const llvm::TargetLibraryInfo *TLI = nullptr,
                                                       llvm::MemorySSAUpdater *MSSAU = nullptr) {
  using namespace llvm;

  llvm::RecursivelyDeleteTriviallyDeadInstructions(DeadInsts, TLI, MSSAU);
}

inline bool replaceDbgUsesWithUndef(llvm::Instruction *I) {
#if LLVM_VERSION_MAJOR >= 24
  llvm::SmallVector<llvm::DbgVariableRecord *> DPUsers;
  llvm::findDbgUsers(I, DPUsers);
  for (auto *DVR : DPUsers)
    DVR->setKillLocation();
  return !DPUsers.empty();
#else
  return llvm::replaceDbgUsesWithUndef(I);
#endif
}
} // namespace IGCLLVM
#endif
