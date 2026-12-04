/*========================== begin_copyright_notice ============================

Copyright (C) 2022 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#pragma once

#include "common/LLVMWarningsPush.hpp"
#include <llvm/Pass.h>
#include <llvm/IR/InstVisitor.h>
#include <llvm/IR/IRBuilder.h>
#include <llvm/IR/PassManager.h>
#include "common/LLVMWarningsPop.hpp"
#include "llvmWrapper/IR/DerivedTypes.h"

#include <string>
#include <queue>

#define VISIT_FUNCTION_IMPL(InstructionType)                                                                           \
  void visit##InstructionType(llvm::InstructionType &instruction) {                                                    \
    changed |= !wasPromoted(instruction.getFunction()) && getOrCreatePromotedValue(&instruction) != &instruction;      \
  }

namespace IGC {
// Shared implementation. Holds the logic and is used by both the legacy and the
// new-pass-manager wrappers below; it is not itself an llvm::Pass.
class PromoteSubByte : public llvm::InstVisitor<PromoteSubByte> {
public:
  PromoteSubByte() {}
  ~PromoteSubByte() {}

  static llvm::StringRef getPassName() { return "PromoteSubByte"; }

  bool run(llvm::Module &module);

  VISIT_FUNCTION_IMPL(AllocaInst)
  VISIT_FUNCTION_IMPL(CallInst)
  VISIT_FUNCTION_IMPL(GetElementPtrInst)
  VISIT_FUNCTION_IMPL(LoadInst)
  VISIT_FUNCTION_IMPL(StoreInst)
  VISIT_FUNCTION_IMPL(ICmpInst)
  VISIT_FUNCTION_IMPL(SExtInst)
  VISIT_FUNCTION_IMPL(ZExtInst)
  void visitInstruction(llvm::Instruction &Inst);

private:
  bool changed;
  llvm::Module *M = nullptr;

  llvm::Value *convertI1ToI8(llvm::Value *argument, llvm::IRBuilder<> &builder);
  llvm::Value *convertI1ToI8(llvm::Value *argument, llvm::Instruction *insertBefore);
  llvm::Value *convertI8ToI1(llvm::Value *argument, llvm::IRBuilder<> &builder);
  llvm::Value *convertI8ToI1(llvm::Value *argument, llvm::Instruction *insertBefore);
  llvm::Value *castTo(llvm::Value *value, llvm::Type *desiredType, llvm::IRBuilder<> &builder);
  llvm::Value *castTo(llvm::Value *value, llvm::Type *desiredType, llvm::Instruction *insertBefore);
  llvm::Value *castAggregate(llvm::Value *value, llvm::Type *desiredType, llvm::IRBuilder<> &builder);

  void cleanUp(llvm::Module &module);

  // Checking if type needs promotion
  bool typeNeedsPromotion(llvm::Type *type) {
    llvm::DenseSet<llvm::Type *> visitedTypes;
    return typeNeedsPromotion(type, visitedTypes);
  }
  bool typeNeedsPromotion(llvm::Type *type, llvm::DenseSet<llvm::Type *> &visitedTypes);

  // Promoting types
  llvm::DenseMap<llvm::Type *, llvm::Type *> promotedTypesCache;
  llvm::Type *getOrCreatePromotedType(llvm::Type *type);

  // Promoting values
  llvm::DenseMap<llvm::Value *, llvm::Value *> promotedValuesCache;
  std::queue<llvm::Value *> promotionQueue;
  // Reverse-use map for ConstantData values of promotable types, built once
  // per module. ConstantData does not maintain a use-list in LLVM 22+.
  llvm::DenseMap<llvm::Value *, llvm::SmallVector<llvm::Instruction *, 4>> constantDataUsers;
  bool wasPromoted(llvm::Value *value);

  template <typename Range> bool wasPromotedAnyOf(const Range &range) {
    return std::any_of(std::begin(range), std::end(range), [this](const auto &item) { return wasPromoted(item); });
  }

  template <typename T> void setPromotedAttributes(T *callOrFunc, const llvm::AttributeList &attributeList);

  llvm::Value *getOrCreatePromotedValue(llvm::Value *value);
  // Like getOrCreatePromotedValue, but the result always has the promoted type.
  llvm::Value *promoteOperand(llvm::Value *value, llvm::IRBuilder<> &builder);
  llvm::Value *promoteGenericInstruction(llvm::Instruction *instruction);
  llvm::Function *promoteFunction(llvm::Function *function);
  llvm::GlobalVariable *promoteGlobalVariable(llvm::GlobalVariable *globalVariable);
  llvm::Constant *promoteConstant(llvm::Constant *constant);
  llvm::AllocaInst *promoteAlloca(llvm::AllocaInst *alloca);
  llvm::AddrSpaceCastInst *promoteAddrSpaceCast(llvm::AddrSpaceCastInst *addrSpaceCast);
  llvm::Value *promoteBitCast(llvm::BitCastInst *bitcast);
  llvm::CallInst *promoteCall(llvm::CallInst *call);
  llvm::CallInst *promoteIndirectCallOrInlineAsm(llvm::CallInst *call);
  llvm::ExtractValueInst *promoteExtractValue(llvm::ExtractValueInst *extractValue);
  llvm::GetElementPtrInst *promoteGetElementPtr(llvm::GetElementPtrInst *getElementPtr);
  llvm::Value *promoteICmp(llvm::ICmpInst *icmp);
  llvm::InlineAsm *promoteInlineAsm(llvm::InlineAsm *inlineAsm);
  llvm::InsertValueInst *promoteInsertValue(llvm::InsertValueInst *insertValue);
  llvm::LoadInst *promoteLoad(llvm::LoadInst *load);
  llvm::PHINode *promotePHI(llvm::PHINode *phi);
  llvm::Value *promoteSelect(llvm::SelectInst *select);
  llvm::StoreInst *promoteStore(llvm::StoreInst *store);
  llvm::IntToPtrInst *promoteIntToPtr(llvm::IntToPtrInst *inttoptr);
  llvm::Value *promoteExtractElement(llvm::ExtractElementInst *extractElement);
  llvm::Value *promoteInsertElement(llvm::InsertElementInst *insertElement);
  llvm::Value *promoteShuffleVector(llvm::ShuffleVectorInst *shuffleVector);
  llvm::Value *promoteTrunc(llvm::TruncInst *trunc);
  llvm::Value *promoteZExt(llvm::ZExtInst *zext);
  llvm::Value *promoteSExt(llvm::SExtInst *sext);
  llvm::Type *ReplaceScalarTypeWithI8(llvm::Type *type);
  llvm::Value *promoteAndUnpackInt4Vector(llvm::Value *unpromotedInput, llvm::IRBuilder<> &builder,
                                          bool signExtend = false);
  // Set `ZeroExtended` when the high 4 bits of every byte of `input` are zero.
  llvm::Value *packInt4Vector(llvm::Value *input, llvm::IRBuilder<> &builder, bool ZeroExtended = false);
  llvm::Constant *unpackConstantInt4Vector(llvm::Value *input, llvm::Type *outputTy, bool signExtend);
  llvm::Constant *packConstantInt4Vector(llvm::Value *input);

  // Promoting values - helping vars
  llvm::DenseSet<llvm::PHINode *> visitedPHINodes;
  // i4 vectors are stored packed, two values per byte. When a packed vector is
  // unpacked again (e.g. a shufflevector result used by a zext), the pass skips
  // the pack/unpack pair and reuses the bytes the pack was given, one value per
  // byte. Those bytes must then get the high 4 bits cleared, unless they are
  // known to be zero already. This set holds the packs created by this pass
  // whose input bytes are known to be zero extended, so that the mask can be
  // left out for them.
  llvm::DenseSet<llvm::Value *> ZeroExtendedPacks;
};

// Legacy Pass Manager wrapper.
class PromoteSubByteLPM : public llvm::ModulePass {
public:
  static char ID;

  PromoteSubByteLPM();
  ~PromoteSubByteLPM() {}

  llvm::StringRef getPassName() const override { return PromoteSubByte::getPassName(); }

  bool runOnModule(llvm::Module &M) override { return PromoteSubByte().run(M); }
};

#if LLVM_VERSION_MAJOR >= 16
// New Pass Manager wrapper.
class PromoteSubByteNPM : public llvm::PassInfoMixin<PromoteSubByteNPM> {
public:
  llvm::PreservedAnalyses run(llvm::Module &M, llvm::ModuleAnalysisManager &AM);
  static llvm::StringRef name() { return "igc-promote-sub-byte"; }
  static bool isRequired() { return true; }
};
#endif // LLVM_VERSION_MAJOR >= 16
} // namespace IGC
