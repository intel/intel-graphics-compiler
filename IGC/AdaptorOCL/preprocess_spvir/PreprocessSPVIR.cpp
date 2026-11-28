/*========================== begin_copyright_notice ============================

Copyright (C) 2021-2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#include "PreprocessSPVIR.h"
#include "Compiler/IGCPassSupport.h"

#include "common/LLVMWarningsPush.hpp"
#include <llvm/ADT/SmallPtrSet.h>
#include <llvm/ADT/SmallVector.h>
#include <llvm/IR/Module.h>
#include <llvm/IR/Function.h>
#include <llvm/IR/Instructions.h>
#include <llvm/IR/IntrinsicInst.h>
#include <llvm/Demangle/Demangle.h>
#include <llvm/IR/Mangler.h>
#include <llvm/Support/Regex.h>
#include <llvm/IR/InstIterator.h>
#include "common/LLVMWarningsPop.hpp"
#include "llvmWrapper/ADT/StringRef.h"
#include "llvmWrapper/IR/DerivedTypes.h"
#include "llvmWrapper/IR/Instructions.h"
#include "common/BuiltinTypes.h"

#include <regex>
#include <unordered_set>

using namespace llvm;
using namespace IGC;

// Register pass to igc-opt
#define PASS_FLAG "igc-preprocess-spvir"
#define PASS_DESCRIPTION "Adjust SPV-IR produced by Khronos SPIRV-LLVM Translator to be consumable by IGC BiFModule"
#define PASS_CFG_ONLY false
#define PASS_ANALYSIS false
IGC_INITIALIZE_PASS_BEGIN(PreprocessSPVIRLPM, PASS_FLAG, PASS_DESCRIPTION, PASS_CFG_ONLY, PASS_ANALYSIS)
IGC_INITIALIZE_PASS_END(PreprocessSPVIRLPM, PASS_FLAG, PASS_DESCRIPTION, PASS_CFG_ONLY, PASS_ANALYSIS)

char PreprocessSPVIRLPM::ID = 0;

PreprocessSPVIRLPM::PreprocessSPVIRLPM() : ModulePass(ID) {
  initializePreprocessSPVIRLPMPass(*PassRegistry::getPassRegistry());
}

void PreprocessSPVIR::createCallAndReplace(CallInst &oldCallInst, StringRef newFuncName, std::vector<Value *> &args) {
  Function *F = oldCallInst.getCalledFunction();
  IGC_ASSERT(F);

  std::vector<Type *> argTypes;
  for (auto arg : args)
    argTypes.push_back(arg->getType());

  FunctionType *FT = FunctionType::get(oldCallInst.getType(), argTypes, false);
  auto *newFunction = cast<Function>(m_Module->getOrInsertFunction(newFuncName, FT, F->getAttributes()));
  newFunction->setCallingConv(F->getCallingConv());
  CallInst *newCall = IGCLLVM::createCallInst(newFunction, args, "", &oldCallInst);
  newCall->setCallingConv(oldCallInst.getCallingConv());
  newCall->setAttributes(oldCallInst.getAttributes());
  oldCallInst.replaceAllUsesWith(newCall);
}

static bool isSPVIR(StringRef funcName) {
  bool is_regular_pattern = Regex("_Z[0-9]+__spirv_[A-Z].*").match(funcName);
  bool is_eis_pattern = Regex("_Z[0-9]+__spirv_ocl_[a-z].*").match(funcName);

  return is_regular_pattern || is_eis_pattern;
}

bool PreprocessSPVIR::hasArrayArg(llvm::Function &F) {
  for (auto &Arg : F.args()) {
    if (Arg.getType()->isArrayTy())
      return true;
  }
  return false;
}

void PreprocessSPVIR::processBuiltinsWithArrayArguments(llvm::Function &F) {
  if (F.user_empty())
    return;

  IGC_ASSERT(F.hasName());
  StringRef origName = F.getName();

  // add postfix to original function name, since new function with original
  // name and different arguments types is going to be created
  F.setName(origName + ".old");

  std::unordered_set<CallInst *> callInstsToErase;
  for (auto *user : F.users()) {
    if (auto *CI = dyn_cast<CallInst>(user)) {
      std::vector<Value *> newArgs;
      for (auto &arg : CI->args()) {
        auto *T = arg->getType();
        if (!T->isArrayTy()) {
          // leave non-array arguments unchanged
          newArgs.push_back(arg);
          continue;
        }

        auto FBegin = CI->getFunction()->begin()->getFirstInsertionPt();
        auto *Alloca = IGCLLVM::createAllocaInst(T, 0, /*ArraySize=*/nullptr, "", &(*FBegin));
        IGCLLVM::createStoreInst(arg, Alloca, false, CI);
        auto *Zero = ConstantInt::getNullValue(Type::getInt32Ty(T->getContext()));
        Value *Index[] = {Zero, Zero};
        auto *GEP = IGCLLVM::createGEPInBounds(T, Alloca, Index, "", CI);
        newArgs.push_back(GEP);
      }

      createCallAndReplace(*CI, origName, newArgs);
      callInstsToErase.insert(CI);
    }
  }

  for (auto *CI : callInstsToErase)
    CI->eraseFromParent();

  F.eraseFromParent();
  m_changed = true;
}

void PreprocessSPVIR::processBuiltinsWithArrayArguments() {
  for (auto &F : make_early_inc_range(m_Module->functions())) {
    if (F.hasName() && F.isDeclaration()) {
      StringRef Name = F.getName();
      if (hasArrayArg(F) && isSPVIR(Name)) {
        if (Name.contains("BuildNDRange")) {
          processBuiltinsWithArrayArguments(F);
        }
      }
    }
  }
}

// Khronos SPV-IR represents printf function as a non-variadic one. Since
// IGC supports clang-consistent representation of printf (which is unmangled,
// variadic function), all printf calls must get replaced.
//
// Replace functions like:
//  i32 @_Z18__spirv_ocl_printfPU3AS2c(i8 addrspace(2)*)
//  i32 @_Z18__spirv_ocl_printfPU3AS2ci(i8 addrspace(2)*, i32)
// With:
//  i32 @printf(i8 addrspace(2)*, ...)
//
void PreprocessSPVIR::rewriteAsVariadicPrintf(llvm::CallInst &CI) {
  FunctionType *FT = nullptr;
#if LLVM_VERSION_MAJOR >= 18
  FT = FunctionType::get(CI.getType(), IGCLLVM::PointerType::get(m_Module->getContext(), 2), true);
#else
  FT = FunctionType::get(CI.getType(), IGCLLVM::getInt8PtrTy(m_Module->getContext(), 2), true);
#endif
  Function *newPrintf = cast<Function>(m_Module->getOrInsertFunction("printf", FT));
  CI.setCalledFunction(newPrintf);

  m_changed = true;
}

static bool isHelperCallResultWithoutNoUndef(const Value *Operand) {
  const auto *Producer = dyn_cast<CallBase>(Operand);
  const Function *Callee = Producer ? Producer->getCalledFunction() : nullptr;
  if (!Callee || Callee->isIntrinsic() || Producer->hasRetAttr(llvm::Attribute::NoUndef))
    return false;

  static const Regex SpirvBuiltin("^(_Z[0-9]+)?__spirv_");
  return !SpirvBuiltin.match(Callee->getName());
}

static bool pointsToWriteOnlyPrivateAlloca(const Value *Pointer) {
  const auto *Slot = dyn_cast<AllocaInst>(Pointer->stripPointerCasts());
  if (!Slot || Slot->getAddressSpace() != 0)
    return false;

  SmallVector<const Value *, 8> Pending{Slot};
  while (!Pending.empty()) {
    const Value *Alias = Pending.pop_back_val();
    for (const User *Use : Alias->users()) {
      if (isa<BitCastInst>(Use)) {
        Pending.push_back(Use);
      } else if (const auto *Store = dyn_cast<StoreInst>(Use)) {
        if (!Store->isSimple() || Store->getPointerOperand() != Alias || Store->getValueOperand() == Alias)
          return false;
      } else if (const auto *Intrinsic = dyn_cast<IntrinsicInst>(Use)) {
        if (!Intrinsic->isLifetimeStartOrEnd())
          return false;
      } else {
        return false;
      }
    }
  }
  return true;
}

static bool hasOnlyDeadResultUses(const CallInst &Call) {
  SmallVector<const Value *, 8> Pending{&Call};
  SmallPtrSet<const Value *, 8> Visited;
  while (!Pending.empty()) {
    const Value *Result = Pending.pop_back_val();
    if (!Visited.insert(Result).second)
      continue;
    for (const User *Use : Result->users()) {
      if (isa<ShuffleVectorInst, BitCastInst, ExtractElementInst>(Use)) {
        Pending.push_back(Use);
      } else if (const auto *Store = dyn_cast<StoreInst>(Use)) {
        if (Store->getValueOperand() != Result || !Store->isSimple() ||
            !pointsToWriteOnlyPrivateAlloca(Store->getPointerOperand()))
          return false;
      } else {
        return false;
      }
    }
  }
  return true;
}

// A SPIR-V builtin can propagate a poison input to its result without causing
// undefined behavior. Its LLVM implementation may branch on that input instead.
// Branching on poison is undefined behavior even if the caller ignores the result.
//
// Additional optimizations in LLVM 16 exposed this issue. IPSCCP removes a path
// containing live code after the call that LLVM 14 had retained.
// When the builtin result is discarded, freeze arguments produced by helpers
// without a noundef return guarantee so the builtin does not branch on incoming poison.
//
// Replace calls like:
//   %unused = call fast spir_func <3 x float> @_Z21__spirv_ocl_normalizeDv3_f(<3 x float> %arg_without_noundef)
// With:
//   %stable = freeze <3 x float> %arg_without_noundef
//   %unused = call fast spir_func <3 x float> @_Z21__spirv_ocl_normalizeDv3_f(<3 x float> %stable)
//
void PreprocessSPVIR::freezeArgsForUnusedBuiltinResult(CallInst &CI) {
  if (CI.getType()->isVoidTy())
    return;

  SmallVector<Use *, 4> Candidates;
  for (Use &Arg : CI.args()) {
    if (isHelperCallResultWithoutNoUndef(Arg.get()))
      Candidates.push_back(&Arg);
  }
  if (Candidates.empty() || !hasOnlyDeadResultUses(CI))
    return;

  m_Builder->SetInsertPoint(&CI);
  for (Use *Arg : Candidates)
    Arg->set(m_Builder->CreateFreeze(Arg->get()));
  m_changed = true;
}

void PreprocessSPVIR::visitCallInst(CallInst &CI) {
  Function *F = CI.getCalledFunction();
  if (!F)
    return;

  StringRef Name = F->getName();
  if (!isSPVIR(Name))
    return;

  static const Regex OpenCLExtInst("^_Z[0-9]+__spirv_ocl_[a-z]");
  if (Name.contains("printf"))
    rewriteAsVariadicPrintf(CI);
  else if (OpenCLExtInst.match(Name))
    freezeArgsForUnusedBuiltinResult(CI);
}

#if LLVM_VERSION_MAJOR >= 16
static void addNonKernelFuncsArgTypeHints(Module &M) {
  for (Function &F : M) {
    if (F.isDeclaration() || F.getCallingConv() != CallingConv::SPIR_FUNC)
      continue;

    SmallVector<Metadata *, 8> Hints;
    for (Argument &Arg : F.args()) {
      Type *ArgTy = Arg.getType();

      // Hints are needed only for SPIR-V builtin types.
      std::string HintValue = "";
      if (TargetExtType *TET = dyn_cast<TargetExtType>(ArgTy))
        HintValue = TET->getTargetExtName();

      Hints.push_back(MDString::get(M.getContext(), HintValue));
    }

    MDNode *Node = MDNode::get(M.getContext(), Hints);
    F.setMetadata("non_kernel_arg_type_hints", Node);
  }
}
#endif

void PreprocessSPVIR::removePointerAnnotations(Module &M) {
  for (Function &F : M) {
    if (F.isDeclaration())
      continue;

    for (auto &I : llvm::make_early_inc_range(llvm::instructions(F))) {
      auto *CI = llvm::dyn_cast<llvm::CallInst>(&I);
      if (!CI)
        continue;
      auto *Callee = CI->getCalledFunction();
      if (!Callee || !IGCLLVM::starts_with(Callee->getName(), "llvm.ptr.annotation."))
        continue;

      // @llvm.ptr.annotation returns its first operand (the annotated pointer)
      // with annotation metadata attached. Replace all uses of the intrinsic
      // call with the original pointer and remove the call.
      Value *AnnotatedPtr = CI->getArgOperand(0);
      CI->replaceAllUsesWith(AnnotatedPtr);
      CI->eraseFromParent();
      m_changed = true;
    }
  }
}

static void fixKernelArgBaseTypes(Module &M) {
  LLVMContext &Ctx = M.getContext();

  for (Function &F : M) {
    if (F.isDeclaration())
      continue;

    MDNode *TyMD = F.getMetadata("kernel_arg_type");
    MDNode *BaseMD = F.getMetadata("kernel_arg_base_type");
    if (!TyMD)
      continue;

    if (!BaseMD) {
      // OpenCL base type node missing, copy all.
      F.setMetadata("kernel_arg_base_type", TyMD);
      continue;
    }

    unsigned N = TyMD->getNumOperands();
    if (BaseMD->getNumOperands() != N) {
      // Mismatched sizes.
      continue;
    }

    bool NeedPatch = false;
    SmallVector<Metadata *, 8> NewBase;
    NewBase.reserve(N);

    for (unsigned i = 0; i < N; ++i) {
      auto *TyStr = dyn_cast<MDString>(TyMD->getOperand(i));
      auto *BaseStr = dyn_cast<MDString>(BaseMD->getOperand(i));
      // Keep original if found non‑MDString.
      if (!TyStr || !BaseStr) {
        NewBase.push_back(BaseMD->getOperand(i));
        continue;
      }

      StringRef Ty = TyStr->getString();
      StringRef Base = BaseStr->getString();

      if (IGCLLVM::ends_with(Ty, "_t") && Ty != Base) {
        NeedPatch = true;
        NewBase.push_back(MDString::get(Ctx, Ty));
      } else {
        NewBase.push_back(BaseStr);
      }
    }

    if (NeedPatch) {
      MDNode *Patched = MDNode::get(Ctx, NewBase);
      F.setMetadata("kernel_arg_base_type", Patched);
    }
  }
}

bool PreprocessSPVIR::run(Module &M) {
  m_Module = static_cast<IGCLLVM::Module *>(&M);
  IRBuilder<> builder(M.getContext());
  m_Builder = &builder;

  // Change arguments with array type to pointer type to match signature
  // produced by Clang.
  processBuiltinsWithArrayArguments();

  visit(M);

  // Ensure that every OpenCL builtin type (*_t) listed in !kernel_arg_type is
  // also present in !kernel_arg_base_type at the same position. Some
  // frontends with partial TargetExtTy support emit pointer types in
  // !kernel_arg_base_type (instead of an actual OpenCL builtin type), this is
  // incorrect and inconsistent with the prior behavior.
  fixKernelArgBaseTypes(M);

  // Currently @llvm.ptr.annotation has no use in igc, but it can lead to
  // incorrectly generated code when used, since its not supported and
  // therefore not lowered.
  removePointerAnnotations(M);

#if LLVM_VERSION_MAJOR >= 16
  // Add SPIR-V builtin type hints as metadata to non-kernel functions. Kernel functions already have metadata type
  // hints added by the SPIR-V Reader. Type hints for non-kernel functions are not strictly required, but allow us to
  // apply certain optimizations (e.g. inlining) without doing costly type deduction. Adding type hints is easier before
  // retyping since we can rely on TargetExtTy information.
  addNonKernelFuncsArgTypeHints(M);
#endif

  // Retype function arguments of OpenCL types represented as TargetExtTy to
  // use opaque pointers instead. This is necessary to match function
  // signatures generated by Clang, given that it only has partial TargetExtTy
  // support.
#if LLVM_VERSION_MAJOR >= 16
  retypeOpenCLTargetExtTyAsPointers(&M);
#endif

  return m_changed;
}

#if LLVM_VERSION_MAJOR >= 16
PreservedAnalyses PreprocessSPVIRNPM::run(Module &M, ModuleAnalysisManager &) {
  bool changed = PreprocessSPVIR().run(M);
  return changed ? PreservedAnalyses::none() : PreservedAnalyses::all();
}
#endif // LLVM_VERSION_MAJOR >= 16
