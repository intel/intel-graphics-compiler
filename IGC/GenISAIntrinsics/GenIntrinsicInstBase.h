
/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

/*========================== begin_copyright_notice ============================

This file is distributed under the University of Illinois Open Source License.
See LICENSE.TXT for details.

============================= end_copyright_notice ===========================*/

#pragma once
#include "GenIntrinsics.h"
#include "common/Types.hpp"
#include "llvm/IR/Constants.h"
#include "llvm/IR/Instructions.h"
#include "llvmWrapper/ADT/StringRef.h"

namespace llvm {
/// IntrinsicInst - A useful wrapper class for inspecting calls to intrinsic
/// functions.  This allows the standard isa/dyncast/cast functionality to
/// work with calls to intrinsic functions.
class GenIntrinsicInst : public CallInst {
  GenIntrinsicInst() = delete;
  GenIntrinsicInst(const GenIntrinsicInst &) = delete;
  void operator=(const GenIntrinsicInst &) = delete;

protected:
  inline uint64_t valueToImm64(Value *cv) const { return cast<ConstantInt>(cv)->getZExtValue(); }
  inline uint32_t valueToImm32(Value *cv) const {
    uint64_t v = valueToImm64(cv);
    return int_cast<uint32_t>(v);
  }

public:
  /// getIntrinsicID - Return the intrinsic ID of this intrinsic.
  ///
  GenISAIntrinsic::ID getIntrinsicID(bool useContextWrapper = true) const {
    return GenISAIntrinsic::getIntrinsicID(getCalledFunction(), useContextWrapper);
  }

  bool isGenIntrinsic(GenISAIntrinsic::ID intrinID) const { return getIntrinsicID() == intrinID; }

  // Methods for support type inquiry through isa, cast, and dyn_cast:
  static inline bool classof(const CallInst *I) {
    if (const Function *CF = I->getCalledFunction()) {
      return (IGCLLVM::starts_with(CF->getName(), GenISAIntrinsic::getGenIntrinsicPrefix()));
    }
    return false;
  }
  static inline bool classof(const Value *V) { return isa<CallInst>(V) && classof(cast<CallInst>(V)); }

  uint64_t getImm64Operand(unsigned idx) const {
    IGC_ASSERT(isa<ConstantInt>(getOperand(idx)));
    return valueToImm64(getOperand(idx));
  }
};

} // namespace llvm
