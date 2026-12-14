/*========================== begin_copyright_notice ============================

Copyright (C) 2022-2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#include "PromoteSubByte.h"
#include "Compiler/IGCPassSupport.h"
#include "GenISAIntrinsics/GenIntrinsicInst.h"
#include "BiFManager/BiFManagerHandler.hpp"
#include "llvmWrapper/IR/DerivedTypes.h"
#include "llvmWrapper/IR/Instructions.h"
#include "llvmWrapper/IR/Type.h"
#include "llvmWrapper/Support/Alignment.h"
#include "llvmWrapper/Transforms/Utils/Cloning.h"

#include "common/LLVMWarningsPush.hpp"
#include <llvm/IR/Module.h>
#include <llvm/IR/Function.h>
#include <llvm/IR/InlineAsm.h>
#include "llvm/IR/InstIterator.h"
#include <llvm/IR/Instructions.h>
#include <llvm/Demangle/Demangle.h>
#include <llvm/IR/Mangler.h>
#include <llvm/Support/Regex.h>
#include "common/LLVMWarningsPop.hpp"

using namespace llvm;
using namespace IGC;

static void swapNames(Value *value1, Value *value2) {
  if (value1->getType()->isVoidTy() || value2->getType()->isVoidTy() || (!value1->hasName() && !value2->hasName())) {
    return;
  }

  auto name1 = value1->getName().str();
  auto name2 = value2->getName().str();
  value1->setName(name2);
  value2->setName(name1);
}

static bool isIntegerTy(Value *value, int bitWidth) {
  if (auto vectorType = dyn_cast<VectorType>(value->getType())) {
    return vectorType->getElementType()->isIntegerTy(bitWidth);
  }
  return value->getType()->isIntegerTy(bitWidth);
}

static Type *createDemotedType(Type *type) {
  Type *newType = type;
  if (type->isIntegerTy(8)) {
    newType = Type::getInt1Ty(type->getContext());
  } else if (auto vectorType = dyn_cast<VectorType>(type)) {
    newType = VectorType::get(createDemotedType(vectorType->getElementType()), vectorType->getElementCount());
  }
  return newType;
}

// Register pass to igc-opt
#define PASS_FLAG "igc-promote-sub-byte"
#define PASS_DESCRIPTION "Promote sub byte types"
#define PASS_CFG_ONLY false
#define PASS_ANALYSIS false
IGC_INITIALIZE_PASS_BEGIN(PromoteSubByteLPM, PASS_FLAG, PASS_DESCRIPTION, PASS_CFG_ONLY, PASS_ANALYSIS)
IGC_INITIALIZE_PASS_END(PromoteSubByteLPM, PASS_FLAG, PASS_DESCRIPTION, PASS_CFG_ONLY, PASS_ANALYSIS)

char PromoteSubByteLPM::ID = 0;

PromoteSubByteLPM::PromoteSubByteLPM() : ModulePass(ID) {
  initializePromoteSubByteLPMPass(*PassRegistry::getPassRegistry());
}

bool PromoteSubByte::run(Module &module) {
  changed = false;
  M = &module;

  // Build a reverse-use map for ConstantData values of promotable types once
  // per module. ConstantData does not maintain a use-list in LLVM 22+, so we
  // cannot call users() on them later.
  constantDataUsers.clear();
  ZeroExtendedPacks.clear();
  for (auto &F : module)
    for (auto &I : llvm::instructions(F))
      for (auto &Op : I.operands())
        if (isa<ConstantData>(Op) && typeNeedsPromotion(Op->getType()))
          constantDataUsers[Op].push_back(&I);

  // Promote functions
  for (auto &function : module.functions()) {
    changed |= getOrCreatePromotedValue(&function) != &function;
  }

  // Promote global variables
  for (auto &globalVariable : module.globals()) {
    changed |= getOrCreatePromotedValue(&globalVariable) != &globalVariable;
  }

  // Promoting an instruction can recursively promote instructions further down in its block
  // (through PHI nodes) and insert their replacements there. Visit only the instructions that
  // existed before promotion: visiting a replacement would promote it again and make cleanUp()
  // erase it while it still has users.
  SmallVector<Instruction *, 128> originalInstructions;
  for (auto &F : module)
    for (auto &I : llvm::instructions(F))
      originalInstructions.push_back(&I);
  for (auto *I : originalInstructions)
    visit(*I);

  while (!promotionQueue.empty()) {
    auto value = promotionQueue.front();
    promotionQueue.pop();
    if (!wasPromoted(value)) {
      if (auto inst = dyn_cast<Instruction>(value)) {
        if (wasPromoted(inst->getFunction())) {
          continue;
        }
      }
      getOrCreatePromotedValue(value);
    }
  }

  cleanUp(module);

  return changed;
}

// Unlike i1, every i4 value is rewritten, even one that is never loaded, stored
// or passed to a call, e.g. trunc i8 -> insertelement <2 x i4> -> bitcast to i8.
void PromoteSubByte::visitInstruction(Instruction &Inst) {
  auto IsInt4 = [](Value *V) { return isIntegerTy(V, 4); };
  if (!IsInt4(&Inst) && llvm::none_of(Inst.operands(), IsInt4))
    return;
  IGC_ASSERT_MESSAGE((!isa<UIToFPInst, SIToFPInst, FPToUIInst, FPToSIInst>(&Inst)),
                     "SPIR-V translator emits conversions between i4 and fp as __builtin_spirv_* calls");
  if (!wasPromoted(Inst.getFunction()))
    changed |= getOrCreatePromotedValue(&Inst) != &Inst;
}

Value *PromoteSubByte::convertI8ToI1(Value *value, Instruction *insertBefore) {
  IRBuilder<> builder(insertBefore);
  return convertI8ToI1(value, builder);
}

Value *PromoteSubByte::convertI1ToI8(Value *value, Instruction *insertBefore) {
  IRBuilder<> builder(insertBefore);
  return convertI1ToI8(value, builder);
}

Value *PromoteSubByte::convertI1ToI8(Value *value, IRBuilder<> &builder) {
  if (!isIntegerTy(value, 1)) {
    return value;
  }

  auto trunc = dyn_cast<TruncInst>(value);
  if (trunc && isIntegerTy(trunc->getOperand(0), 8)) {
    return trunc->getOperand(0);
  }

  auto zext = builder.CreateZExt(value, getOrCreatePromotedType(value->getType()));
  if (isa<Instruction>(zext) && isa<Instruction>(value)) {
    cast<Instruction>(zext)->setDebugLoc(cast<Instruction>(value)->getDebugLoc());
  }
  return zext;
}

Value *PromoteSubByte::convertI8ToI1(Value *value, IRBuilder<> &builder) {
  if (!isIntegerTy(value, 8)) {
    return value;
  }

  auto zext = dyn_cast<ZExtInst>(value);
  if (zext && isIntegerTy(zext->getOperand(0), 1)) {
    return zext->getOperand(0);
  }

  auto trunc = builder.CreateTrunc(value, createDemotedType(value->getType()));
  if (isa<Instruction>(trunc) && isa<Instruction>(value)) {
    cast<Instruction>(trunc)->setDebugLoc(cast<Instruction>(value)->getDebugLoc());
  }
  return trunc;
}

Value *PromoteSubByte::castAggregate(Value *value, Type *desiredType, IRBuilder<> &builder) {

  if (auto *srcST = dyn_cast<StructType>(value->getType())) {
    auto *dstST = cast<StructType>(desiredType);

    IGC_ASSERT(srcST->getNumElements() == dstST->getNumElements());

    Value *Accum = PoisonValue::get(dstST);

    for (unsigned i = 0; i < srcST->getNumElements(); i++) {
      auto *dstElType = dstST->getElementType(i);
      auto *srcElType = srcST->getElementType(i);

      Value *ExtVal = builder.CreateExtractValue(value, i);
      Value *ExtValOrCast = (srcElType == dstElType) ? ExtVal : castTo(ExtVal, dstElType, builder);
      Accum = builder.CreateInsertValue(Accum, ExtValOrCast, i);
    }
    return Accum;
  }

  if (auto *srcAT = dyn_cast<ArrayType>(value->getType())) {
    auto *dstAT = cast<ArrayType>(desiredType);

    IGC_ASSERT(srcAT->getNumElements() == dstAT->getNumElements());

    auto *dstElType = dstAT->getElementType();
    auto *srcElType = srcAT->getElementType();
    Value *Accum = PoisonValue::get(dstAT);

    for (unsigned i = 0; i < srcAT->getNumElements(); i++) {
      Value *ExtVal = builder.CreateExtractValue(value, i);
      Value *ExtValOrCast = (srcElType == dstElType) ? ExtVal : castTo(ExtVal, dstElType, builder);
      Accum = builder.CreateInsertValue(Accum, ExtValOrCast, i);
    }

    return Accum;
  }

  return nullptr;
}

Value *PromoteSubByte::castTo(Value *value, Type *desiredType, Instruction *insertBefore) {
  IRBuilder<> builder(insertBefore);
  return castTo(value, desiredType, builder);
}
Value *PromoteSubByte::castTo(Value *value, Type *desiredType, IRBuilder<> &builder) {

  if (value->getType() == desiredType) {
    return value;
  }

  if (desiredType->isAggregateType())
    return castAggregate(value, desiredType, builder);

  if (isIntegerTy(value, 8) && desiredType == createDemotedType(value->getType())) {
    return convertI8ToI1(value, builder);
  } else if (isIntegerTy(value, 1) && desiredType == getOrCreatePromotedType(value->getType())) {
    return convertI1ToI8(value, builder);
  } else if (value->getType()->isIntegerTy() && desiredType->isIntegerTy()) {
    return builder.CreateZExtOrTrunc(value, desiredType);
  } else if (!CastInst::isBitCastable(value->getType(), desiredType)) {
    // When an i4 vector has an odd number of elements, its packed type is wider
    // than the original (<3 x i4> -> <2 x i8>), so it cannot be bitcast.
    // Convert through one byte per element instead.
    if (value->getType()->isIntOrIntVectorTy(4) && desiredType == getOrCreatePromotedType(value->getType())) {
      return packInt4Vector(builder.CreateZExt(value, ReplaceScalarTypeWithI8(value->getType())), builder);
    } else if (desiredType->isIntOrIntVectorTy(4) && value->getType() == getOrCreatePromotedType(desiredType)) {
      Type *UnpackedTy = ReplaceScalarTypeWithI8(desiredType);
      Function *UnpackFunc =
          GenISAIntrinsic::getDeclaration(M, GenISAIntrinsic::GenISA_Int4VectorUnpack, {UnpackedTy, value->getType()});
      return builder.CreateTrunc(builder.CreateCall(UnpackFunc, {value, builder.getInt8(0)}), desiredType);
    }
  }

  return builder.CreateBitCast(value, desiredType);
}

void PromoteSubByte::cleanUp(Module &module) {
  SmallVector<Value *, 8> deadValues;
  for (auto &it : promotedValuesCache) {
    // Workaround. If there's a ConstantExpr cast of a function/globalVariable
    // and the function/globalVariable has been promoted (so the cast has beed promoted too)
    // and the function/globalVariable is processed in this loop before the cast
    // then the unpromoted cast will be broken during processing the function/globalVariable
    // by replaceAllUsesWith in erase function. When the loop reaches the cast
    // it.first is broken and crash will occur.
    if (isa<ConstantExpr>(it.second)) {
      continue;
    }

    if (auto function = dyn_cast<Function>(it.first)) {
      swapNames(function, it.second);
      deadValues.push_back(it.first);
    } else if (auto globalVariable = dyn_cast<GlobalVariable>(it.first)) {
      swapNames(globalVariable, it.second);
      deadValues.push_back(it.first);
    } else if (isa<Instruction>(it.first)) {
      deadValues.push_back(it.first);
    }
  }

  for (auto &v : deadValues) {
    // Replace all v uses with poison. It allows us not to worry about
    // the order in which we delete unpromoted values.
    v->replaceAllUsesWith(PoisonValue::get(v->getType()));

    if (auto *GV = dyn_cast<GlobalValue>(v)) {
      // Functions and Global Variables inherit from GlobalValue
      // So both of them will be handled by this branch
      GV->eraseFromParent();
    } else if (auto *I = dyn_cast<Instruction>(v)) {
      I->eraseFromParent();
    }
  }

  SmallVector<Instruction *, 8> deadInstructions;
  for (auto &function : module) {
    for (auto &basicBlock : function) {
      for (auto it = basicBlock.rbegin(); it != basicBlock.rend(); ++it) {
        Instruction *instruction = &*it;

        bool isDeadInstCandidate = isa<TruncInst, ZExtInst>(instruction);
        if (GenIntrinsicInst *GII = dyn_cast<GenIntrinsicInst>(instruction)) {
          GenISAIntrinsic::ID IID = GII->getIntrinsicID();
          isDeadInstCandidate |=
              (IID == GenISAIntrinsic::GenISA_Int4VectorPack || IID == GenISAIntrinsic::GenISA_Int4VectorUnpack);
        }

        if (isDeadInstCandidate && instruction->hasNUses(0)) {
          deadInstructions.push_back(instruction);
        }
      }
    }
  }

  for (auto &instruction : deadInstructions) {
    // Replace all instruction uses with poison. It allows us not to worry about
    // the order in which we delete unpromoted values.
    instruction->replaceAllUsesWith(PoisonValue::get(instruction->getType()));
    instruction->eraseFromParent();
  }
}

//------------------------------------------------------------------------------
//
// Checking if type needs promotion
//
//------------------------------------------------------------------------------
bool PromoteSubByte::typeNeedsPromotion(Type *type, DenseSet<Type *> &visitedTypes) {
  if (!type || visitedTypes.count(type)) {
    return false;
  }

  visitedTypes.insert(type);

  if (type->isIntegerTy(1) || type->isIntegerTy(4)) {
    return true;
  } else if (auto vectorType = dyn_cast<VectorType>(type)) {
    return typeNeedsPromotion(vectorType->getElementType(), visitedTypes);
  } else if (auto pointerType = dyn_cast<PointerType>(type)) {
    return IGCLLVM::isPointerTy(pointerType) ? false
                                             : typeNeedsPromotion(IGCLLVM::getNonOpaquePtrEltTy(type),
                                                                  visitedTypes); // Legacy code: getNonOpaquePtrEltTy
  } else if (auto arrayType = dyn_cast<ArrayType>(type)) {
    return typeNeedsPromotion(arrayType->getElementType(), visitedTypes);
  } else if (auto structType = dyn_cast<StructType>(type)) {
    return std::any_of(
        structType->element_begin(), structType->element_end(),
        [this, &visitedTypes](const auto &element) { return typeNeedsPromotion(element, visitedTypes); });
  } else if (auto functionType = dyn_cast<FunctionType>(type)) {
    if (typeNeedsPromotion(functionType->getReturnType(), visitedTypes)) {
      return true;
    }
    return std::any_of(
        functionType->param_begin(), functionType->param_end(),
        [this, &visitedTypes](const auto &element) { return typeNeedsPromotion(element, visitedTypes); });
  }

  return false;
}

//------------------------------------------------------------------------------
//
// Promoting types
//
//------------------------------------------------------------------------------
Type *PromoteSubByte::getOrCreatePromotedType(Type *type) {
  if (promotedTypesCache.count(type)) {
    return promotedTypesCache[type];
  }

  Type *newType = type;
  if (type->isIntegerTy(1) || type->isIntegerTy(4)) {
    newType = Type::getInt8Ty(type->getContext());
  } else if (auto fixedVectorType = dyn_cast<IGCLLVM::FixedVectorType>(type)) {
    unsigned numElts = fixedVectorType->getNumElements();
    if (fixedVectorType->getElementType()->isIntegerTy(4))
      numElts = (numElts + 1) / 2; // Odd number of elements gets rounded up

    Type *promotedElemType = getOrCreatePromotedType(fixedVectorType->getElementType());
    newType = IGCLLVM::FixedVectorType::get(promotedElemType, numElts);
  } else if (auto pointerType = dyn_cast<PointerType>(type)) {
// This guard is needed as PointerType::get llvm::type based overload would cause build failures on LLVM 22 switch
// as support for this overload is dropped, this line should not be reachable for opaque pointer based compilation
// as IGCLLVM::isPointerTy(pointerType) is always true so it's not needed to handle PointerType::get for newer LLVM
#if LLVM_VERSION_MAJOR < 17
    newType =
        IGCLLVM::isPointerTy(pointerType)
            ? pointerType
            : IGCLLVM::PointerType::get(
                  getOrCreatePromotedType(IGCLLVM::getNonOpaquePtrEltTy(type)), // Legacy code: getNonOpaquePtrEltTy
                  pointerType->getAddressSpace());
#else
    newType = pointerType;
#endif
  } else if (auto arrayType = dyn_cast<ArrayType>(type)) {
    newType = ArrayType::get(getOrCreatePromotedType(arrayType->getElementType()), arrayType->getNumElements());
  } else if (auto structType = dyn_cast<StructType>(type)) {
    // Check if promotion is needed because otherwise new structures
    // will be created even if promotion is not needed. The other data
    // types do not have this problem.
    if (typeNeedsPromotion(structType) && structType->isLiteral()) {
      // Literal structs (e.g. the {iN, i1} result of *.with.overflow intrinsics)
      // cannot be named or recursive, so promote the elements directly.
      SmallVector<Type *, 8> elements;
      for (const auto &element : structType->elements()) {
        elements.push_back(getOrCreatePromotedType(element));
      }
      newType = StructType::get(type->getContext(), elements, structType->isPacked());
    } else if (typeNeedsPromotion(structType)) {
      // Create an opaque type to handle recursive types
      const auto &name = structType->hasName() ? structType->getName().str() : "";
      structType->setName(name + ".unpromoted");

      auto newStructType = StructType::create(type->getContext(), name);
      promotedTypesCache[type] = newStructType;

      // Promote and update struct elements
      SmallVector<Type *, 8> elements;
      for (const auto &element : structType->elements()) {
        elements.push_back(getOrCreatePromotedType(element));
      }
      newStructType->setBody(elements, structType->isPacked());

      newType = newStructType;
    }
  } else if (auto functionType = dyn_cast<FunctionType>(type)) {
    auto returnType = getOrCreatePromotedType(functionType->getReturnType());
    SmallVector<Type *, 8> arguments;
    for (auto &type : functionType->params()) {
      arguments.push_back(getOrCreatePromotedType(type));
    }
    newType = FunctionType::get(returnType, arguments, functionType->isVarArg());
  }

  if (newType != type) {
    promotedTypesCache[type] = newType;
  }
  return newType;
}

//------------------------------------------------------------------------------
//
// Promoting values
//
//------------------------------------------------------------------------------
bool PromoteSubByte::wasPromoted(llvm::Value *value) { return promotedValuesCache.count(value); }

Value *PromoteSubByte::getOrCreatePromotedValue(Value *value) {
  if (wasPromoted(value)) {
    return promotedValuesCache[value];
  }

  Value *newValue = value;
  if (auto function = dyn_cast<Function>(value)) {
    newValue = promoteFunction(function);
  } else if (auto globalVariable = dyn_cast<GlobalVariable>(value)) {
    newValue = promoteGlobalVariable(globalVariable);
  } else if (auto constant = dyn_cast<Constant>(value)) {
    newValue = promoteConstant(constant);
  } else if (auto addrSpaceCast = dyn_cast<AddrSpaceCastInst>(value)) {
    newValue = promoteAddrSpaceCast(addrSpaceCast);
  } else if (auto alloca = dyn_cast<AllocaInst>(value)) {
    newValue = promoteAlloca(alloca);
  } else if (auto bitcast = dyn_cast<BitCastInst>(value)) {
    newValue = promoteBitCast(bitcast);
  } else if (auto call = dyn_cast<CallInst>(value)) {
    newValue = promoteCall(call);
  } else if (auto extractValue = dyn_cast<ExtractValueInst>(value)) {
    newValue = promoteExtractValue(extractValue);
  } else if (auto getElementPtr = dyn_cast<GetElementPtrInst>(value)) {
    newValue = promoteGetElementPtr(getElementPtr);
  } else if (auto icmp = dyn_cast<ICmpInst>(value)) {
    newValue = promoteICmp(icmp);
  } else if (auto inlineAsm = dyn_cast<InlineAsm>(value)) {
    newValue = promoteInlineAsm(inlineAsm);
  } else if (auto insertValue = dyn_cast<InsertValueInst>(value)) {
    newValue = promoteInsertValue(insertValue);
  } else if (auto load = dyn_cast<LoadInst>(value)) {
    newValue = promoteLoad(load);
  } else if (auto phi = dyn_cast<PHINode>(value)) {
    newValue = promotePHI(phi);
  } else if (auto select = dyn_cast<SelectInst>(value)) {
    newValue = promoteSelect(select);
  } else if (auto store = dyn_cast<StoreInst>(value)) {
    newValue = promoteStore(store);
  } else if (auto inttoptr = dyn_cast<IntToPtrInst>(value)) {
    newValue = promoteIntToPtr(inttoptr);
  } else if (auto extractElement = dyn_cast<ExtractElementInst>(value)) {
    newValue = promoteExtractElement(extractElement);
  } else if (auto insertElement = dyn_cast<InsertElementInst>(value)) {
    newValue = promoteInsertElement(insertElement);
  } else if (auto shuffleVector = dyn_cast<ShuffleVectorInst>(value)) {
    newValue = promoteShuffleVector(shuffleVector);
  } else if (auto trunc = dyn_cast<TruncInst>(value)) {
    newValue = promoteTrunc(trunc);
  } else if (auto zext = dyn_cast<ZExtInst>(value)) {
    newValue = promoteZExt(zext);
  } else if (auto sext = dyn_cast<SExtInst>(value)) {
    newValue = promoteSExt(sext);
  } else if (auto instruction = dyn_cast<Instruction>(value)) {
    newValue = promoteGenericInstruction(instruction);
  }

  if (newValue != value) {
    promotedValuesCache[value] = newValue;

    bool promotionChangedType = false;
    auto oldGV = dyn_cast<GlobalValue>(value);
    auto newGV = dyn_cast<GlobalValue>(newValue);

    if (oldGV && newGV) {
      promotionChangedType = oldGV->getValueType() != newGV->getValueType();
    }

    bool typesMatch = (value->getType() == newValue->getType());

    if (!promotionChangedType && typesMatch) {
      value->replaceAllUsesWith(newValue);
    } else {
      // For ConstantData, use the pre-built reverse-use map since ConstantData
      // does not maintain a use-list in LLVM 22+.
      auto usersIt = constantDataUsers.find(value);
      if (isa<ConstantData>(value)) {
        if (usersIt != constantDataUsers.end())
          for (auto *I : usersIt->second)
            if (!wasPromoted(I))
              promotionQueue.push(I);
      } else {
        for (const auto &user : value->users()) {
          if (!wasPromoted(user)) {
            promotionQueue.push(user);
          }
        }
      }
    }
  }
  return newValue;
}

// Some values keep their sub-byte type SPIR-V builtins, BiF, intrinsics still return i1.
// An operand of a promoted instruction must be converted to the promoted type explicitly.
Value *PromoteSubByte::promoteOperand(Value *value, IRBuilder<> &builder) {
  return castTo(getOrCreatePromotedValue(value), getOrCreatePromotedType(value->getType()), builder);
}

// Fallback for instructions without a dedicated promote* handler. It only
// rewrites the operands that have already been promoted back to the types the
// instruction expects, and widens the instruction itself when it produces an i1.
Value *PromoteSubByte::promoteGenericInstruction(Instruction *instruction) {
  for (auto &operand : instruction->operands()) {
    if (wasPromoted(operand)) {
      auto promoted = getOrCreatePromotedValue(operand);
      if (auto zext = dyn_cast<ZExtInst>(promoted)) {
        instruction->replaceUsesOfWith(operand, zext->getOperand(0));
      } else {
        auto insertBefore = instruction;
        if (auto operandInst = dyn_cast<Instruction>(operand)) {
          insertBefore = operandInst->getNextNode();
          while (isa_and_nonnull<PHINode>(insertBefore)) {
            insertBefore = insertBefore->getNextNode();
          }
          if (!insertBefore) {
            insertBefore = operandInst->getParent()->getTerminator();
          }
        }
        auto trunc = convertI8ToI1(promoted, insertBefore);
        if (isa<Instruction>(trunc) && isa<Instruction>(promoted)) {
          cast<Instruction>(trunc)->setDebugLoc(cast<Instruction>(promoted)->getDebugLoc());
        }
        instruction->replaceUsesOfWith(operand, trunc);
      }
    }
  }

  if (isIntegerTy(instruction, 1)) {
    auto clone = instruction->clone();
    IGCLLVM::insertBefore(clone, instruction);
    instruction->replaceAllUsesWith(clone);
    return convertI1ToI8(clone, instruction);
  }

  return instruction;
}

template <typename T> void PromoteSubByte::setPromotedAttributes(T *newCallOrFunc, const AttributeList &attributeList) {
  auto getPromoted = [this, &newCallOrFunc](llvm::Attribute attr) {
    if (attr.isTypeAttribute()) {
      return attr.getWithNewType(newCallOrFunc->getContext(), getOrCreatePromotedType(attr.getValueAsType()));
    } else {
      return attr;
    }
  };

  // set function attributes
  for (const auto &attr : attributeList.getFnAttrs()) {
    newCallOrFunc->addFnAttr(getPromoted(attr));
  }

  for (const auto &attr : attributeList.getRetAttrs()) {
    newCallOrFunc->addRetAttr(getPromoted(attr));
  }

  // set params' attributes
  for (size_t i = 0; i < newCallOrFunc->arg_size(); i++) {
    if (!attributeList.hasParamAttrs(i)) {
      continue;
    }

    for (const auto &attr : attributeList.getParamAttrs(i)) {
      newCallOrFunc->addParamAttr(i, getPromoted(attr));
    }
  }
}

static bool isSPVIR(StringRef funcName) {
  bool is_regular_pattern = Regex("_Z[0-9]+__spirv_[A-Z].*").match(funcName);
  bool is_eis_pattern = Regex("_Z[0-9]+__spirv_ocl_[a-z].*").match(funcName);

  return is_regular_pattern || is_eis_pattern;
}

Function *PromoteSubByte::promoteFunction(Function *function) {
  if (!function || function->isIntrinsic() || isSPVIR(function->getName()) ||
      !typeNeedsPromotion(function->getFunctionType())) {
    return function;
  }

#if !defined(WDDM_ANDROID_IGC)
  if (BiFManager::BiFManagerHandler::IsBiF(function) || IGCLLVM::starts_with(function->getName(), "__builtin_IB_") ||
      function->getName() == "intel_sub_group_ballot" ||
      function->getName().contains("intel_is_device_barrier_valid")) {
    return function;
  }
#endif

  auto newFunction = Function::Create(cast<FunctionType>(getOrCreatePromotedType(function->getFunctionType())),
                                      function->getLinkage(), function->getName() + ".promoted", function->getParent());

  // Move the new function next to the old function to preserve original function order.
  auto &functionList = function->getParent()->getFunctionList();
  functionList.splice(function->getIterator(), functionList, newFunction->getIterator());

  newFunction->setCallingConv(function->getCallingConv());

  AttributeList attributeList = function->getAttributes();
  setPromotedAttributes(newFunction, attributeList);

  // Clone and fix function body
  if (!function->isDeclaration()) {
    // Clone body
    SmallVector<ReturnInst *, 8> returns;
    ValueToValueMapTy argsMap;
    auto functionArgIt = function->arg_begin();
    auto newFunctionArgIt = newFunction->arg_begin();
    while (functionArgIt != function->arg_end()) {
      newFunctionArgIt->setName(functionArgIt->getName());
      argsMap[&*functionArgIt++] = newFunctionArgIt++;
    }

    // Create a copy of the promoted attributes list so that
    // we can reset it after CloneFunctionInto
    AttributeList newAttributeList = newFunction->getAttributes();

    IGCLLVM::CloneFunctionInto(newFunction, function, argsMap, IGCLLVM::CloneFunctionChangeType::GlobalChanges,
                               returns);

    // CloneFunctionInto set the potentially unpromoted attrs again.
    newFunction->setAttributes(newAttributeList);

    // Fix body
    for (auto &arg : function->args()) {
      if (!typeNeedsPromotion(arg.getType()) || arg.hasNUses(0)) {
        continue;
      }

      auto newArg = argsMap[&arg];

      SmallVector<Instruction *, 8> userInstructions;
      for (auto user : newArg->users()) {
        if (auto instruction = dyn_cast<Instruction>(user)) {
          userInstructions.push_back(instruction);
        }
      }

      auto cast = castTo(newArg, arg.getType(), IGCLLVM::getFirstNonPHI(&newFunction->getEntryBlock()));

      for (auto &instruction : userInstructions) {
        instruction->replaceUsesOfWith(newArg, cast);
      }
    }

    // Fix ret statements
    if (function->getReturnType() != newFunction->getReturnType()) {
      for (auto &basicBlock : *newFunction) {
        auto terminator = basicBlock.getTerminator();
        if (auto ret = dyn_cast<ReturnInst>(terminator)) {
          auto cast = castTo(ret->getReturnValue(), newFunction->getReturnType(), ret);
          IRBuilder<> builder(ret);
          auto newRet = builder.CreateRet(cast);
          if (auto inst = dyn_cast<Instruction>(cast)) {
            newRet->setDebugLoc(inst->getDebugLoc());
          }
          ret->replaceAllUsesWith(newRet);
          ret->eraseFromParent();
        }
      }
    }
  }

  return newFunction;
}

GlobalVariable *PromoteSubByte::promoteGlobalVariable(GlobalVariable *globalVariable) {
  if (!globalVariable || !typeNeedsPromotion(globalVariable->getValueType())) {
    return globalVariable;
  }

  auto newGlobalVariable = new GlobalVariable(
      *globalVariable->getParent(), getOrCreatePromotedType(globalVariable->getValueType()),
      globalVariable->isConstant(), globalVariable->getLinkage(), promoteConstant(globalVariable->getInitializer()),
      globalVariable->getName() + ".promoted", globalVariable, GlobalValue::ThreadLocalMode::NotThreadLocal,
      globalVariable->getType()->getPointerAddressSpace());

  // Clone metadatas
  SmallVector<std::pair<unsigned, MDNode *>, 8> metadatas;
  globalVariable->getAllMetadata(metadatas);
  for (const auto &metadata : metadatas) {
    newGlobalVariable->addMetadata(metadata.first, *metadata.second);
  }
  return newGlobalVariable;
}

Constant *PromoteSubByte::promoteConstant(Constant *constant) {
  if (!constant) {
    return nullptr;
  }

  if (isa<PoisonValue>(constant)) {
    return PoisonValue::get(getOrCreatePromotedType(constant->getType()));
  } else if (isa<UndefValue>(constant)) {
    return UndefValue::get(getOrCreatePromotedType(constant->getType()));
  } else if (isa<ConstantAggregateZero>(constant)) {
    return ConstantAggregateZero::get(getOrCreatePromotedType(constant->getType()));
  } else if (auto constantInteger = dyn_cast<ConstantInt>(constant)) {
    if (!typeNeedsPromotion(constantInteger->getType())) {
      return constant;
    }

    return ConstantInt::get(Type::getInt8Ty(constant->getContext()), constantInteger->getZExtValue());
  } else if (auto constantPointerNull = dyn_cast<ConstantPointerNull>(constant)) {
    if (IGCLLVM::isPointerTy(constantPointerNull->getType())) {
      return constant;
    }
// This guard is needed as PointerType::get llvm::type based overload would cause build failures on LLVM 22 switch
// as support for this overload is dropped, this line should not be reachable for opaque pointer based compilation
// which is the only one possible after LLVM 17
#if LLVM_VERSION_MAJOR < 17
    if (!typeNeedsPromotion(
            IGCLLVM::getNonOpaquePtrEltTy(constantPointerNull->getType()))) // Legacy code: getNonOpaquePtrEltTy
    {
      return constant;
    }

    auto newPointerElementType = getOrCreatePromotedType(
        IGCLLVM::getNonOpaquePtrEltTy(constantPointerNull->getType())); // Legacy code: getNonOpaquePtrEltTy
    return ConstantPointerNull::get(
        IGCLLVM::PointerType::get(newPointerElementType, constantPointerNull->getType()->getAddressSpace()));
#endif
  } else if (auto constantVector = dyn_cast<ConstantVector>(constant)) {
    if (!typeNeedsPromotion(constantVector->getType())) {
      return constant;
    }

    if (constantVector->getType()->getElementType()->isIntegerTy(4)) {
      return packConstantInt4Vector(constantVector);
    } else {
      SmallVector<Constant *, 8> values;
      for (unsigned i = 0; i < constantVector->getType()->getNumElements(); ++i) {
        values.push_back(promoteConstant(constantVector->getAggregateElement(i)));
      }
      return ConstantVector::get(values);
    }
  } else if (auto constantArray = dyn_cast<ConstantArray>(constant)) {
    if (!typeNeedsPromotion(constantArray->getType())) {
      return constant;
    }

    SmallVector<Constant *, 8> values;
    for (unsigned i = 0; i < constantArray->getType()->getNumElements(); ++i) {
      values.push_back(promoteConstant(constantArray->getAggregateElement(i)));
    }

    auto newType = getOrCreatePromotedType(constantArray->getType());
    return ConstantArray::get(cast<ArrayType>(newType), values);
  } else if (auto constantStruct = dyn_cast<ConstantStruct>(constant)) {
    SmallVector<Constant *, 8> values;
    for (unsigned i = 0; i < constantStruct->getType()->getNumElements(); ++i) {
      values.push_back(promoteConstant(constantStruct->getAggregateElement(i)));
    }

    auto newType = getOrCreatePromotedType(constantStruct->getType());
    return ConstantStruct::get(cast<StructType>(newType), values);
  } else if (auto constantExpr = dyn_cast<ConstantExpr>(constant)) {
    if (constantExpr->isCast() && isa<GlobalValue>(constantExpr->getOperand(0))) {
      return ConstantExpr::getCast(constantExpr->getOpcode(),
                                   cast<Constant>(getOrCreatePromotedValue(constantExpr->getOperand(0))),
                                   constantExpr->getType());
    }
    return constantExpr;
  } else if (auto constantFunction = dyn_cast<Function>(constant)) {
    return cast<Constant>(getOrCreatePromotedValue(constantFunction));
  }

  return constant;
}

AddrSpaceCastInst *PromoteSubByte::promoteAddrSpaceCast(AddrSpaceCastInst *addrSpaceCast) {
  if (!addrSpaceCast ||
      (!wasPromotedAnyOf(addrSpaceCast->operands()) && !typeNeedsPromotion(addrSpaceCast->getDestTy()))) {
    return addrSpaceCast;
  }

  auto newAddrSpaceCast =
      IGCLLVM::createAddrSpaceCastInst(getOrCreatePromotedValue(addrSpaceCast->getOperand(0)),
                                       getOrCreatePromotedType(addrSpaceCast->getDestTy()), "", addrSpaceCast);
  newAddrSpaceCast->setDebugLoc(addrSpaceCast->getDebugLoc());
  return newAddrSpaceCast;
}

AllocaInst *PromoteSubByte::promoteAlloca(AllocaInst *alloca) {
  if (!alloca || !typeNeedsPromotion(alloca->getAllocatedType())) {
    return alloca;
  }

  auto newAlloca = IGCLLVM::createAllocaInst(
      getOrCreatePromotedType(alloca->getAllocatedType()), alloca->getType()->getAddressSpace(),
      alloca->isArrayAllocation() ? alloca->getArraySize() : nullptr, "", alloca);
  newAlloca->setAlignment(IGCLLVM::getAlign(*alloca));
  newAlloca->setDebugLoc(alloca->getDebugLoc());
  return newAlloca;
}

Value *PromoteSubByte::promoteBitCast(BitCastInst *bitcast) {
  if (!bitcast || (!wasPromotedAnyOf(bitcast->operands()) && !typeNeedsPromotion(bitcast->getDestTy()))) {
    return bitcast;
  }

  auto newType = getOrCreatePromotedType(bitcast->getDestTy());

  if (bitcast->getSrcTy() == newType) {
    // For opaque pointers bitcasts, the types will be identical (both `ptr`).
    // In that case, we don't need the bitcast, but we can't just return the raw operand either.
    if (IGCLLVM::isOpaquePointerTy(newType))
      return getOrCreatePromotedValue(bitcast->getOperand(0));
    return bitcast->getOperand(0);
  }

  auto promotionChangesWidth = [this](Type *type) {
    return type->getPrimitiveSizeInBits() != getOrCreatePromotedType(type)->getPrimitiveSizeInBits();
  };
  // A bitcast reinterprets bits, so it must see the original layout, not the widened one.
  if (promotionChangesWidth(bitcast->getSrcTy()) || promotionChangesWidth(bitcast->getDestTy())) {
    IRBuilder<> builder(bitcast);
    builder.SetCurrentDebugLocation(bitcast->getDebugLoc());
    auto operand = castTo(getOrCreatePromotedValue(bitcast->getOperand(0)), bitcast->getSrcTy(), builder);
    return castTo(builder.CreateBitCast(operand, bitcast->getDestTy()), newType, builder);
  }

  auto newBitcast = IGCLLVM::createBitCastInst(getOrCreatePromotedValue(bitcast->getOperand(0)),
                                               getOrCreatePromotedType(bitcast->getDestTy()), "", bitcast);
  newBitcast->setDebugLoc(bitcast->getDebugLoc());
  return newBitcast;
}

CallInst *PromoteSubByte::promoteIndirectCallOrInlineAsm(CallInst *call) {
  IGC_ASSERT(call->isIndirectCall() || call->isInlineAsm());
  auto operand = call->getCalledOperand();
  auto functionType = call->getFunctionType();

  if (!wasPromotedAnyOf(call->args()) && !typeNeedsPromotion(functionType)) {
    return call;
  }

  SmallVector<Value *, 8> newCallArguments;
  for (auto &arg : call->args()) {
    newCallArguments.push_back(convertI1ToI8(getOrCreatePromotedValue(arg), call));
  }

  auto newCall = IGCLLVM::createCallInst(llvm::cast<llvm::FunctionType>(getOrCreatePromotedType(functionType)),
                                         getOrCreatePromotedValue(operand), newCallArguments, "", call);
  newCall->setCallingConv(call->getCallingConv());
  setPromotedAttributes(newCall, call->getAttributes());
  newCall->setDebugLoc(call->getDebugLoc());
  return newCall;
}

CallInst *PromoteSubByte::promoteCall(CallInst *call) {
  if (!call) {
    return nullptr;
  }

  if (call->isIndirectCall() || call->isInlineAsm()) {
    return promoteIndirectCallOrInlineAsm(call);
  }

  auto function = call->getCalledFunction();
  auto functionType = call->getFunctionType();

  if (!function || (!wasPromotedAnyOf(call->args()) && !typeNeedsPromotion(functionType))) {
    return call;
  }

  SmallVector<Value *, 8> newCallArguments;
  auto newFunction = function;

  // If the function wasn't promoted and therefore the signature is not changed
  // then we must convert promoted operands to the original types.
  if (!wasPromoted(function)) {
    if (!wasPromotedAnyOf(call->args())) {
      return call;
    }

    for (auto &arg : call->args()) {
      Value *newArg = arg;
      if (wasPromoted(newArg)) {
        newArg = getOrCreatePromotedValue(newArg);
        if (isIntegerTy(arg, 1) && !isIntegerTy(newArg, 1)) {
          newArg = convertI8ToI1(newArg, call);
        }
      }

      newCallArguments.push_back(newArg);
    }
  } else {
    if (wasPromoted(newFunction) || typeNeedsPromotion(functionType)) {
      newFunction = cast<Function>(getOrCreatePromotedValue(function));
    }

    for (auto &arg : call->args()) {
      newCallArguments.push_back(convertI1ToI8(getOrCreatePromotedValue(arg), call));
    }
  }

  auto newCall = IGCLLVM::createCallInst(newFunction->getFunctionType(), newFunction, newCallArguments, "", call);
  newCall->setCallingConv(call->getCallingConv());
  setPromotedAttributes(newCall, call->getAttributes());
  newCall->setDebugLoc(call->getDebugLoc());
  newCall->setMetadata("spirv.Decorations", call->getMetadata("spirv.Decorations"));
  return newCall;
}

ExtractValueInst *PromoteSubByte::promoteExtractValue(ExtractValueInst *extractValue) {
  if (!extractValue) {
    return nullptr;
  }

  auto aggregateOp = extractValue->getAggregateOperand();
  if (!wasPromotedAnyOf(extractValue->operands()) && !typeNeedsPromotion(aggregateOp->getType())) {
    return extractValue;
  }

  auto newExtractValue = IGCLLVM::createExtractValueInst(getOrCreatePromotedValue(aggregateOp),
                                                         extractValue->getIndices(), "", extractValue);
  newExtractValue->setDebugLoc(extractValue->getDebugLoc());
  return newExtractValue;
}

GetElementPtrInst *PromoteSubByte::promoteGetElementPtr(GetElementPtrInst *getElementPtr) {
  if (!getElementPtr ||
      (!wasPromotedAnyOf(getElementPtr->operands()) && !typeNeedsPromotion(getElementPtr->getResultElementType()))) {
    return getElementPtr;
  }

  auto promotedOperand = getOrCreatePromotedValue(getElementPtr->getPointerOperand());
  auto promotedType = getOrCreatePromotedType(getElementPtr->getSourceElementType());
  auto indices = SmallVector<Value *, 8>(getElementPtr->idx_begin(), getElementPtr->idx_end());

  auto newGetElementPtr = IGCLLVM::createGEPInst(promotedType, promotedOperand, indices, "", getElementPtr);
  newGetElementPtr->setDebugLoc(getElementPtr->getDebugLoc());
  newGetElementPtr->setIsInBounds(getElementPtr->isInBounds());
  return newGetElementPtr;
}

Value *PromoteSubByte::promoteICmp(ICmpInst *icmp) {
  if (!icmp) {
    return nullptr;
  }

  auto op0 = icmp->getOperand(0);
  auto op1 = icmp->getOperand(1);

  auto promotedOp0 = convertI1ToI8(getOrCreatePromotedValue(op0), icmp);
  auto promotedOp1 = convertI1ToI8(getOrCreatePromotedValue(op1), icmp);

  auto newICmp = IGCLLVM::createICmpInst(icmp, icmp->getPredicate(), promotedOp0, promotedOp1, "");
  newICmp->setDebugLoc(icmp->getDebugLoc());
  return convertI1ToI8(newICmp, icmp);
}

InlineAsm *PromoteSubByte::promoteInlineAsm(InlineAsm *inlineAsm) {
  if (!inlineAsm || !typeNeedsPromotion(inlineAsm->getFunctionType())) {
    return inlineAsm;
  }

  return InlineAsm::get(cast<FunctionType>(getOrCreatePromotedType(inlineAsm->getFunctionType())),
                        inlineAsm->getAsmString(), inlineAsm->getConstraintString(), inlineAsm->hasSideEffects(),
                        inlineAsm->isAlignStack(), inlineAsm->getDialect());
}

InsertValueInst *PromoteSubByte::promoteInsertValue(InsertValueInst *insertValue) {
  if (!insertValue) {
    return nullptr;
  }

  auto aggregateOp = insertValue->getAggregateOperand();
  auto insertedValueOp = insertValue->getInsertedValueOperand();
  if (!wasPromotedAnyOf(insertValue->operands()) && !typeNeedsPromotion(aggregateOp->getType()) &&
      !typeNeedsPromotion(insertedValueOp->getType())) {
    return insertValue;
  }

  IRBuilder<> builder(insertValue);
  builder.SetCurrentDebugLocation(insertValue->getDebugLoc());

  auto newAggregateOp = typeNeedsPromotion(aggregateOp->getType()) ? promoteOperand(aggregateOp, builder) : aggregateOp;
  auto newInsertedValueOp =
      typeNeedsPromotion(insertedValueOp->getType()) ? promoteOperand(insertedValueOp, builder) : insertedValueOp;

  auto newInsertValue =
      IGCLLVM::createInsertValueInst(newAggregateOp, newInsertedValueOp, insertValue->getIndices(), "", insertValue);
  newInsertValue->setDebugLoc(insertValue->getDebugLoc());
  return newInsertValue;
}

LoadInst *PromoteSubByte::promoteLoad(LoadInst *load) {
  if (!load) {
    return nullptr;
  }

  if (!wasPromotedAnyOf(load->operands()) && !typeNeedsPromotion(load->getType())) {
    return load;
  }

  auto src = load->getOperand(0);
  auto newSrc = getOrCreatePromotedValue(src);
  auto newType = getOrCreatePromotedType(load->getType());
  auto newLoad = IGCLLVM::createLoadInst(newType, newSrc, "", load);
  newLoad->setAlignment(IGCLLVM::getAlign(*load));
  newLoad->setDebugLoc(load->getDebugLoc());
  return newLoad;
}

llvm::PHINode *PromoteSubByte::promotePHI(llvm::PHINode *phi) {
  if (!phi || visitedPHINodes.count(phi) ||
      (!wasPromotedAnyOf(phi->operands()) && !typeNeedsPromotion(phi->getType()))) {
    return phi;
  }

  visitedPHINodes.insert(phi);

  auto newPhi = IGCLLVM::createPHINode(getOrCreatePromotedType(phi->getType()), phi->getNumIncomingValues(), "", phi);

  for (unsigned i = 0; i < phi->getNumIncomingValues(); ++i) {
    auto newIncomingValue = phi->getIncomingValue(i);
    if (wasPromoted(newIncomingValue) || typeNeedsPromotion(newIncomingValue->getType())) {
      newIncomingValue = getOrCreatePromotedValue(newIncomingValue);
      if (isIntegerTy(newIncomingValue, 1)) {
        newIncomingValue = convertI1ToI8(newIncomingValue, phi->getIncomingBlock(i)->getTerminator());
      }
    }

    newPhi->addIncoming(newIncomingValue, phi->getIncomingBlock(i));
  }
  newPhi->setDebugLoc(phi->getDebugLoc());
  return newPhi;
}

Value *PromoteSubByte::promoteSelect(SelectInst *select) {
  if (!select || (!wasPromotedAnyOf(select->operands()) && !typeNeedsPromotion(select->getType()))) {
    return select;
  }

  if (select->getType()->isIntOrIntVectorTy(1) || !typeNeedsPromotion(select->getType())) {
    return promoteGenericInstruction(select);
  }

  IRBuilder<> builder(select);
  builder.SetCurrentDebugLocation(select->getDebugLoc());

  // The condition keeps its original i1 type.
  Value *condition = convertI8ToI1(getOrCreatePromotedValue(select->getCondition()), builder);

  Value *trueValue = nullptr;
  Value *falseValue = nullptr;
  bool wasUnpacked = false;

  if (condition->getType()->isVectorTy()) {
    // A vector condition selects per element, so i4 has to be unpacked.
    trueValue = promoteAndUnpackInt4Vector(select->getTrueValue(), builder);
    falseValue = promoteAndUnpackInt4Vector(select->getFalseValue(), builder);
    wasUnpacked = select->getType()->isIntOrIntVectorTy(4);
  } else {
    trueValue = promoteOperand(select->getTrueValue(), builder);
    falseValue = promoteOperand(select->getFalseValue(), builder);
  }

  Value *newSelect = builder.CreateSelect(condition, trueValue, falseValue);

  if (wasUnpacked) {
    newSelect = packInt4Vector(newSelect, builder, /*ZeroExtended=*/true);
  }

  if (auto newSelectInstruction = dyn_cast<Instruction>(newSelect)) {
    newSelectInstruction->takeName(select);
  }
  return newSelect;
}

StoreInst *PromoteSubByte::promoteStore(StoreInst *store) {
  if (!store) {
    return nullptr;
  }

  auto src = store->getOperand(0);
  auto dst = store->getOperand(1);

  if (!wasPromotedAnyOf(store->operands()) && !typeNeedsPromotion(src->getType()) &&
      !typeNeedsPromotion(dst->getType())) {
    return store;
  }

  auto promotedSrc = convertI1ToI8(getOrCreatePromotedValue(src), store);
  auto promotedDst = convertI1ToI8(getOrCreatePromotedValue(dst), store);

  auto newStore = IGCLLVM::createStoreInst(promotedSrc, promotedDst, store->isVolatile(), store);
  newStore->setAlignment(IGCLLVM::getAlign(*store));
  newStore->setDebugLoc(store->getDebugLoc());
  return newStore;
}

IntToPtrInst *PromoteSubByte::promoteIntToPtr(IntToPtrInst *inttoptr) {
  if (!inttoptr || (!wasPromotedAnyOf(inttoptr->operands()) && !typeNeedsPromotion(inttoptr->getDestTy()))) {
    return inttoptr;
  }

  auto newIntToPtr = IGCLLVM::createIntToPtrInst(getOrCreatePromotedValue(inttoptr->getOperand(0)),
                                                 getOrCreatePromotedType(inttoptr->getDestTy()), "", inttoptr);
  newIntToPtr->setDebugLoc(inttoptr->getDebugLoc());
  return newIntToPtr;
}

Value *PromoteSubByte::promoteExtractElement(ExtractElementInst *extractElement) {
  if (!extractElement ||
      (!wasPromotedAnyOf(extractElement->operands()) && !typeNeedsPromotion(extractElement->getType()))) {
    return extractElement;
  }

  IRBuilder<> builder(extractElement);
  builder.SetCurrentDebugLocation(extractElement->getDebugLoc());

  Value *inputVector = promoteAndUnpackInt4Vector(extractElement->getVectorOperand(), builder);
  Value *extractIndex = getOrCreatePromotedValue(extractElement->getIndexOperand());
  return builder.CreateExtractElement(inputVector, extractIndex);
}

Value *PromoteSubByte::promoteInsertElement(InsertElementInst *insertElement) {
  if (!insertElement ||
      (!wasPromotedAnyOf(insertElement->operands()) && !typeNeedsPromotion(insertElement->getType()))) {
    return insertElement;
  }

  IRBuilder<> builder(insertElement);
  builder.SetCurrentDebugLocation(insertElement->getDebugLoc());

  Value *inputVector = promoteAndUnpackInt4Vector(insertElement->getOperand(0), builder);
  Value *newElement = promoteOperand(insertElement->getOperand(1), builder);
  Value *insertIndex = getOrCreatePromotedValue(insertElement->getOperand(2));

  Value *outputVector = builder.CreateInsertElement(inputVector, newElement, insertIndex);

  // Only a constant element is known to have the high 4 bits zero.
  if (insertElement->getType()->getElementType()->isIntegerTy(4))
    outputVector = packInt4Vector(outputVector, builder, /*ZeroExtended=*/isa<Constant>(newElement));

  return outputVector;
}

Value *PromoteSubByte::promoteShuffleVector(ShuffleVectorInst *shuffleVector) {
  if (!shuffleVector ||
      (!wasPromotedAnyOf(shuffleVector->operands()) && !typeNeedsPromotion(shuffleVector->getType()))) {
    return shuffleVector;
  }

  IRBuilder<> builder(shuffleVector);
  builder.SetCurrentDebugLocation(shuffleVector->getDebugLoc());

  Value *promotedArg0 = promoteAndUnpackInt4Vector(shuffleVector->getOperand(0), builder);
  Value *promotedArg1 = promoteAndUnpackInt4Vector(shuffleVector->getOperand(1), builder);
  Value *mask = IGCLLVM::getShuffleMaskForBitcode(shuffleVector);

  auto *result = builder.CreateShuffleVector(promotedArg0, promotedArg1, mask);

  if (shuffleVector->getType()->getElementType()->isIntegerTy(4))
    result = packInt4Vector(result, builder, /*ZeroExtended=*/true);

  return result;
}

Value *PromoteSubByte::promoteTrunc(TruncInst *trunc) {
  if (!trunc || (!wasPromotedAnyOf(trunc->operands()) && !typeNeedsPromotion(trunc->getType()) &&
                 !typeNeedsPromotion(trunc->getOperand(0)->getType()))) {
    return trunc;
  }

  IRBuilder<> builder(trunc);
  Value *src = trunc->getOperand(0);

  // Handle trunc to i1
  if (trunc->getType()->isIntOrIntVectorTy(1)) {
    Value *promoted = promoteAndUnpackInt4Vector(src, builder);
    if (promoted->getType() == getOrCreatePromotedType(trunc->getType())) {
      // In case of trunc i8 to i1 OR trunc i4 to i1, we use the promoted i8 type directly
      return promoted;
    } else {
      // Generate trunc to i1
      return builder.CreateTrunc(promoted, trunc->getType());
    }
  }

  // Handle trunc to i4
  // If trunc comes from a type larger than i8, we need to first truncate to i8
  Type *srcI8Ty = ReplaceScalarTypeWithI8(src->getType());
  Value *srcI8 = (src->getType() != srcI8Ty ? builder.CreateTrunc(src, srcI8Ty) : src);

  // If the source is scalar or a vector of size 1, no need to pack
  auto *srcVecTy = dyn_cast<IGCLLVM::FixedVectorType>(src->getType());
  if (!srcVecTy || srcVecTy->getNumElements() == 1)
    return srcI8;

  // i8 to "i4" vector packing
  return packInt4Vector(srcI8, builder);
}

Value *PromoteSubByte::promoteZExt(ZExtInst *zext) {
  if (!zext || (!wasPromotedAnyOf(zext->operands()) && !typeNeedsPromotion(zext->getType()) &&
                !typeNeedsPromotion(zext->getOperand(0)->getType()))) {
    return zext;
  }

  IRBuilder<> builder(zext);
  Value *src = zext->getOperand(0);

  // Handle zext from i1
  if (src->getType()->isIntOrIntVectorTy(1)) {
    // Promote source to i8 + trunc i8 to i1
    Value *promoted = getOrCreatePromotedValue(src);
    Value *promotedTrunc = builder.CreateTrunc(promoted, zext->getOperand(0)->getType());

    if (zext->getType()->isIntOrIntVectorTy(4)) {
      // Handle zext i1 to i4. zext to i8 + pack i8 to "i4" vector
      Type *zextI8Ty = ReplaceScalarTypeWithI8(zext->getType());
      Value *promotedZExt = builder.CreateZExt(promotedTrunc, zextI8Ty);
      return packInt4Vector(promotedZExt, builder, /*ZeroExtended=*/true);
    } else {
      // Handle zext i1 to other types
      return builder.CreateZExt(promotedTrunc, zext->getType());
    }
  }

  // Handle zext from i4. Unpack "i4" vector to i8 + zext to target type
  Value *promoted = promoteAndUnpackInt4Vector(src, builder);
  return builder.CreateZExt(promoted, zext->getType());
}

Value *PromoteSubByte::promoteSExt(SExtInst *sext) {
  if (!sext || (!wasPromotedAnyOf(sext->operands()) && !typeNeedsPromotion(sext->getType()) &&
                !typeNeedsPromotion(sext->getOperand(0)->getType()))) {
    return sext;
  }

  IRBuilder<> builder(sext);
  Value *src = sext->getOperand(0);

  // Handle sext from i1
  if (src->getType()->isIntOrIntVectorTy(1)) {
    // Promote source to i8 + trunc i8 to i1
    Value *promoted = getOrCreatePromotedValue(src);
    Value *promotedTrunc = builder.CreateTrunc(promoted, sext->getOperand(0)->getType());

    if (sext->getType()->isIntOrIntVectorTy(4)) {
      // Handle sext i1 to i4. sext to i8 + pack i8 to "i4" vector
      Type *sextI8Ty = ReplaceScalarTypeWithI8(sext->getType());
      Value *promotedSExt = builder.CreateSExt(promotedTrunc, sextI8Ty);
      return packInt4Vector(promotedSExt, builder);
    } else {
      // Handle sext i1 to other types
      return builder.CreateSExt(promotedTrunc, sext->getType());
    }
  }

  // Handle sext from i4. Unpack "i4" vector to i8 + sext to target type
  Value *promoted = promoteAndUnpackInt4Vector(src, builder, true);
  return builder.CreateSExt(promoted, sext->getType());
}

//------------------------------------------------------------------------------
//
// i4 helpers
//
//------------------------------------------------------------------------------
Value *PromoteSubByte::promoteAndUnpackInt4Vector(Value *unpromoted, IRBuilder<> &builder, bool signExtend) {
  if (!typeNeedsPromotion(unpromoted->getType()))
    return unpromoted;

  Value *promoted = promoteOperand(unpromoted, builder);

  // Skip unpacking if it isn't i4 scalar or vector
  if (!unpromoted->getType()->isIntOrIntVectorTy(4))
    return promoted;

  // Coalesce chained pack -> unpack calls
  if (GenIntrinsicInst *GII = dyn_cast<GenIntrinsicInst>(promoted)) {
    if (GII->getIntrinsicID() == GenISAIntrinsic::GenISA_Int4VectorPack) {
      // Skip the pack -> unpack pair and use the pack input directly. Its bytes
      // may have garbage in the high 4 bits (e.g. after a trunc from i32), so
      // do what the unpack would have done to them.
      Value *PackInput = GII->getOperand(0);

      // Sign extend: fill the high 4 bits with bit 3.
      if (signExtend)
        return builder.CreateAShr(builder.CreateShl(PackInput, 4), 4);

      // Zero extend: clear the high 4 bits, unless they are known to be zero.
      return ZeroExtendedPacks.contains(GII) ? PackInput : builder.CreateAnd(PackInput, 0b1111);
    }
  }

  // Figure out output type
  Type *outputTy = builder.getInt8Ty();
  if (auto *unpromotedVTy = dyn_cast<IGCLLVM::FixedVectorType>(unpromoted->getType()))
    outputTy = IGCLLVM::FixedVectorType::get(builder.getInt8Ty(), unpromotedVTy->getNumElements());

  // Special case for undef/poison values
  if (isa<PoisonValue>(promoted))
    return PoisonValue::get(outputTy);
  if (isa<UndefValue>(promoted))
    return UndefValue::get(outputTy);

  // Try to handle constant cases without GenISA calls to keep the llvm IR clean
  if (Constant *unpackedConst = unpackConstantInt4Vector(promoted, outputTy, signExtend))
    return unpackedConst;

  auto GIID = GenISAIntrinsic::GenISA_Int4VectorUnpack;
  Function *packingFunc = GenISAIntrinsic::getDeclaration(M, GIID, {outputTy, promoted->getType()});
  return builder.CreateCall(packingFunc, {promoted, builder.getInt8(signExtend ? 1 : 0)});
}

Type *PromoteSubByte::ReplaceScalarTypeWithI8(Type *type) {
  Type *I8Ty = Type::getInt8Ty(M->getContext());
  if (auto *vecTy = dyn_cast<IGCLLVM::FixedVectorType>(type))
    return IGCLLVM::FixedVectorType::get(I8Ty, vecTy->getNumElements());
  else
    return I8Ty;
}

Value *PromoteSubByte::packInt4Vector(Value *input, IRBuilder<> &builder, bool ZeroExtended) {
  // Coalesce chained unpack -> pack calls
  if (GenIntrinsicInst *GII = dyn_cast<GenIntrinsicInst>(input)) {
    if (GII->getIntrinsicID() == GenISAIntrinsic::GenISA_Int4VectorUnpack) {
      return GII->getOperand(0);
    }
  }

  // Try to handle constant cases without GenISA calls to keep the llvm IR clean
  if (Constant *packedConst = packConstantInt4Vector(input))
    return packedConst;

  // Case is not constant. Figure out output type
  Type *outputTy = builder.getInt8Ty();
  if (auto *inputVecTy = dyn_cast<IGCLLVM::FixedVectorType>(input->getType())) {
    unsigned outputNum = (inputVecTy->getNumElements() + 1) / 2; // Odd number of elements gets rounded up
    outputTy = IGCLLVM::FixedVectorType::get(builder.getInt8Ty(), outputNum);
  }

  // Special case for undef/poison values.
  if (isa<PoisonValue>(input))
    return PoisonValue::get(outputTy);
  if (isa<UndefValue>(input))
    return UndefValue::get(outputTy);

  auto GIID = GenISAIntrinsic::GenISA_Int4VectorPack;
  Function *packingFunc = GenISAIntrinsic::getDeclaration(M, GIID, {outputTy, input->getType()});
  auto *Pack = builder.CreateCall(packingFunc, {input});
  if (ZeroExtended)
    ZeroExtendedPacks.insert(Pack);
  return Pack;
}

static SmallVector<uint8_t, 32> extractDataFromConstIntVector(Value *input) {
  SmallVector<uint8_t, 32> result;
  if (auto inputCI = dyn_cast<ConstantInt>(input)) {
    result.push_back(static_cast<uint8_t>(inputCI->getZExtValue()));
  } else if (auto inputCDV = dyn_cast<ConstantDataVector>(input)) {
    unsigned elementCount = inputCDV->getType()->getNumElements();
    for (unsigned i = 0; i < elementCount; ++i) {
      result.push_back(static_cast<uint8_t>(inputCDV->getElementAsInteger(i)));
    }
  } else if (auto inputCV = dyn_cast<ConstantVector>(input)) {
    unsigned elementCount = inputCV->getType()->getNumElements();
    for (unsigned i = 0; i < elementCount; ++i) {
      auto elemCI = dyn_cast<llvm::ConstantInt>(inputCV->getAggregateElement(i));
      if (!elemCI) {
        result.clear();
        break;
      }
      result.push_back(static_cast<uint8_t>(elemCI->getZExtValue()));
    }
  }
  return result;
}

Constant *PromoteSubByte::unpackConstantInt4Vector(Value *input, Type *outputTy, bool signExtend) {
  auto data = extractDataFromConstIntVector(input);
  if (data.empty())
    return nullptr;

  SmallVector<Constant *, 32> values;
  for (unsigned i = 0; i < data.size(); i += 1) {
    uint8_t value0 = data[i] & 0b1111;
    uint8_t value1 = data[i] >> 4;

    if (signExtend) {
      value0 = (int8_t)(value0 << 4) >> 4;
      value1 = (int8_t)(value1 << 4) >> 4;
    }

    values.push_back(ConstantInt::get(Type::getInt8Ty(input->getContext()), value0));
    values.push_back(ConstantInt::get(Type::getInt8Ty(input->getContext()), value1));
  }

  if (auto *outputTyVec = dyn_cast<IGCLLVM::FixedVectorType>(outputTy)) {
    // Output type is vector
    // Recover original size if it was odd
    if (outputTyVec->getNumElements() % 2 != 0)
      values.pop_back();

    return ConstantVector::get(values);
  } else {
    // Output type is scalar
    return values[0];
  }
}

Constant *PromoteSubByte::packConstantInt4Vector(Value *input) {
  auto data = extractDataFromConstIntVector(input);
  if (data.empty())
    return nullptr;

  // Round up to even number of elements
  if (data.size() % 2 != 0)
    data.push_back(0);

  SmallVector<Constant *, 32> values;
  for (unsigned i = 0; i < data.size(); i += 2) {
    uint8_t value = (data[i] & 0b1111) | (data[i + 1] << 4);
    values.push_back(ConstantInt::get(Type::getInt8Ty(input->getContext()), value));
  }

  if (!isa<IGCLLVM::FixedVectorType>(input->getType())) {
    // Return scalar if input type is scalar
    return values[0];
  }

  return ConstantVector::get(values);
}

#if LLVM_VERSION_MAJOR >= 16
PreservedAnalyses PromoteSubByteNPM::run(Module &M, ModuleAnalysisManager &) {
  bool changed = PromoteSubByte().run(M);
  return changed ? PreservedAnalyses::none() : PreservedAnalyses::all();
}
#endif // LLVM_VERSION_MAJOR >= 16
