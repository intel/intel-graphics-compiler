/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

// A kernel launched as a dependent launch has to wait for the preceding kernel before it reads its results. The wait is
// the programmatic wait built-in, which the kernel calls itself. This pass is run only when the compilation option
// -ze-opt-insert-programmatic-wait is present: it inserts the call at the start of every kernel that does not call the
// wait, so that the kernel works as a dependent launch without changes in its code.
//
// A kernel that calls the wait itself, or calls a function (also not a kernel) that calls it, is left alone, so that a
// kernel never has more than one wait. Indirect calls are not followed: the kernel then may get a second wait, which is
// harmless (the counter has been reached, the wait returns after the workgroup barrier). Missing the wait would be a
// data race.

#include "Compiler/Optimizer/OpenCLPasses/InsertProgrammaticWait/InsertProgrammaticWait.hpp"
#include "Compiler/IGCPassSupport.h"
#include "Probe/Assertion.h"

#include "llvmWrapper/IR/Instructions.h"

#include "common/LLVMWarningsPush.hpp"
#include <llvm/ADT/SmallPtrSet.h>
#include <llvm/ADT/SmallVector.h>
#include <llvm/IR/Attributes.h>
#include <llvm/IR/BasicBlock.h>
#include <llvm/IR/Function.h>
#include <llvm/IR/IRBuilder.h>
#include <llvm/IR/Instructions.h>
#include <llvm/IR/Module.h>
#include "common/LLVMWarningsPop.hpp"

using namespace llvm;
using namespace IGC;

// Register pass to igc-opt
#define PASS_FLAG "igc-insert-programmatic-wait"
#define PASS_DESCRIPTION "inserts the programmatic wait at the start of kernels that do not call it"
#define PASS_CFG_ONLY false
#define PASS_ANALYSIS false
IGC_INITIALIZE_PASS_BEGIN(InsertProgrammaticWaitLPM, PASS_FLAG, PASS_DESCRIPTION, PASS_CFG_ONLY, PASS_ANALYSIS)
IGC_INITIALIZE_PASS_END(InsertProgrammaticWaitLPM, PASS_FLAG, PASS_DESCRIPTION, PASS_CFG_ONLY, PASS_ANALYSIS)

char InsertProgrammaticWaitLPM::ID = 0;

InsertProgrammaticWaitLPM::InsertProgrammaticWaitLPM() : ModulePass(ID) {
  initializeInsertProgrammaticWaitLPMPass(*PassRegistry::getPassRegistry());
}

// Collects the functions that call the wait: directly, or through a chain of direct calls.
static void collectFunctionsCallingWait(Function &Wait, SmallPtrSetImpl<Function *> &CallsWait) {
  SmallVector<Function *, 16> Worklist;

  auto AddCallers = [&](Function &Callee) {
    for (User *U : Callee.users()) {
      auto *Call = dyn_cast<CallBase>(U);
      // Only a call of the function counts; passing its address as an argument is not a call.
      if (!Call || Call->getCalledFunction() != &Callee)
        continue;
      Function *Caller = Call->getFunction();
      if (CallsWait.insert(Caller).second)
        Worklist.push_back(Caller);
    }
  };

  AddCallers(Wait);
  while (!Worklist.empty())
    AddCallers(*Worklist.pop_back_val());
}

bool InsertProgrammaticWait::run(Module &M) {
  Function *Wait = M.getFunction(WAIT_FUNCTION_NAME);

  SmallPtrSet<Function *, 16> CallsWait;
  if (Wait)
    collectFunctionsCallingWait(*Wait, CallsWait);

  SmallVector<Function *, 8> Kernels;
  for (Function &F : M) {
    if (F.isDeclaration() || F.getCallingConv() != CallingConv::SPIR_KERNEL || CallsWait.count(&F))
      continue;
    Kernels.push_back(&F);
  }

  if (Kernels.empty())
    return false;

  LLVMContext &Ctx = M.getContext();
  if (!Wait) {
    // The user code does not use the wait: declare it as the frontend does; the built-in is imported later.
    auto *FTy = FunctionType::get(Type::getVoidTy(Ctx), false);
    Wait = Function::Create(FTy, GlobalValue::ExternalLinkage, WAIT_FUNCTION_NAME, &M);
    Wait->setCallingConv(CallingConv::SPIR_FUNC);
    // The wait synchronizes the workgroup, so it must not be moved over control flow.
    // IGC::Attribute hides llvm::Attribute here, so the enum is qualified.
    Wait->addFnAttr(llvm::Attribute::Convergent);
    Wait->addFnAttr(llvm::Attribute::NoUnwind);
  }

  for (Function *F : Kernels) {
    // Skip the leading allocas and debug instructions, the wait goes right after them. The entry block ends with a
    // terminator, so there is always an instruction to insert before.
    Instruction *InsertPt = IGCLLVM::getFirstNonPHIOrDbgOrAlloca(&F->getEntryBlock());
    IGC_ASSERT_MESSAGE(InsertPt, "the entry block has no terminator");
    // IRBuilder (not CallInst::Create with an instruction): the insert-before overload is deprecated in newer LLVM.
    // The builder also takes the debug location of the instruction it inserts before.
    IRBuilder<> Builder(InsertPt);
    CallInst *Call = Builder.CreateCall(Wait->getFunctionType(), Wait);
    Call->setCallingConv(Wait->getCallingConv());
    Call->setAttributes(Wait->getAttributes());
  }

  return true;
}

#if LLVM_VERSION_MAJOR >= 16
PreservedAnalyses InsertProgrammaticWaitNPM::run(Module &M, ModuleAnalysisManager &AM) {
  bool Changed = InsertProgrammaticWait().run(M);
  return Changed ? PreservedAnalyses::none() : PreservedAnalyses::all();
}
#endif // LLVM_VERSION_MAJOR >= 16
