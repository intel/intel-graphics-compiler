/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#include "common/IGCATarget.h"

#include "common/LLVMWarningsPush.hpp"
#include "llvm/ADT/STLExtras.h"
#include "llvm/ADT/SmallVector.h"
#include "llvm/IR/Constants.h"
#include "llvm/IR/Metadata.h"
#include "llvm/IR/Module.h"
#include "common/LLVMWarningsPop.hpp"

#include <cstdint>
#include <utility>

using namespace llvm;

namespace {
constexpr char TargetArchitectureMDName[] = "spirv.NonSemantic.IGCA.TargetArchitecture";

// Bits of the Specifiers.
constexpr uint32_t SpecExact = 0x1;
constexpr uint32_t SpecRender = 0x2;
constexpr uint32_t SpecCompute = 0x4;

// Operands: Major Version, Minor Version, Architecture, Specifiers.
bool decodeTargetArchitecture(const MDNode *Node, SmallVectorImpl<uint32_t> &Operands) {
  if (Node == nullptr || Node->getNumOperands() != 4)
    return false;
  for (const MDOperand &Op : Node->operands()) {
    auto *Value = mdconst::dyn_extract_or_null<ConstantInt>(Op);
    if (Value == nullptr || Value->getBitWidth() != 32)
      return false;
    Operands.push_back(static_cast<uint32_t>(Value->getZExtValue()));
  }
  return true;
}
} // namespace

std::string IGC::getIGCATarget(const Module &M) {
  const NamedMDNode *TargetArchitectureMD = M.getNamedMetadata(TargetArchitectureMDName);
  if (TargetArchitectureMD == nullptr || TargetArchitectureMD->getNumOperands() == 0)
    return {};

  // Linked modules may each carry an entry; they must all be the same.
  SmallVector<uint32_t, 4> TargetOperands;
  for (const MDNode *Node : TargetArchitectureMD->operands()) {
    SmallVector<uint32_t, 4> Operands;
    if (!decodeTargetArchitecture(Node, Operands))
      return {};
    if (TargetOperands.empty())
      TargetOperands = std::move(Operands);
    else if (Operands != TargetOperands)
      return {};
  }

  [[maybe_unused]] const uint32_t Major = TargetOperands[0];
  [[maybe_unused]] const uint32_t Minor = TargetOperands[1];
  const uint32_t Architecture = TargetOperands[2];
  const uint32_t Specifiers = TargetOperands[3];

  const bool HasUnknownBits = (Specifiers & ~(SpecExact | SpecRender | SpecCompute)) != 0;
  const bool HasExactWithoutFeatureSet =
      (Specifiers & SpecExact) != 0 && (Specifiers & (SpecRender | SpecCompute)) == 0;
  if (Architecture == 0 || HasUnknownBits || HasExactWithoutFeatureSet)
    return {};

  std::string Value = std::to_string(Architecture);
  if (Specifiers & SpecCompute)
    Value += 'c';
  if (Specifiers & SpecRender)
    Value += 'r';
  if (Specifiers & SpecExact)
    Value += 'a';
  return Value;
}

void IGC::dropMismatchedIGCATargets(ArrayRef<std::unique_ptr<Module>> Modules) {
  if (Modules.size() < 2)
    return;
  const std::string Target = getIGCATarget(*Modules.front());
  if (all_of(Modules, [&](const std::unique_ptr<Module> &M) { return getIGCATarget(*M) == Target; }))
    return;
  for (const std::unique_ptr<Module> &M : Modules)
    if (NamedMDNode *TargetArchitectureMD = M->getNamedMetadata(TargetArchitectureMDName))
      M->eraseNamedMetadata(TargetArchitectureMD);
}
