/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

// Lightweight declarations shared by generated descriptors and definitions.
// Include a family description for identities, or its definition for operand metadata.

#pragma once
#include "GenIntrinsicEnum.h"
#include <string_view>

namespace llvm {
template <GenISAIntrinsic::ID ID> struct IntrinsicDescriptor;

template <GenISAIntrinsic::ID ID> class GenIntrinsicInstView;

template <GenISAIntrinsic::ID ID> class GenIntrinsicFunctionView;

template <GenISAIntrinsic::ID ID, typename... Bindings> class BoundIntrinsicArguments;
} // namespace llvm

namespace IGC {
inline constexpr std::string_view scIntrinsicPrefix = "llvm.genx.GenISA.";
template <llvm::GenISAIntrinsic::ID ID> struct IntrinsicDescription;
template <llvm::GenISAIntrinsic::ID ID> struct IntrinsicDefinition;
template <llvm::GenISAIntrinsic::Family Family> struct IntrinsicFamilyDescription;
} // namespace IGC
