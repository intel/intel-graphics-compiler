/*========================== begin_copyright_notice ============================

Copyright (C) 2023-2024 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

//
/// GenXInitBiFConstants
/// --------------------
///
/// This pass initializes some special global constants from BiFs with target
/// specific values.
///
//===----------------------------------------------------------------------===//

#include "GenX.h"
#include "GenXSubtarget.h"
#include "GenXTargetMachine.h"
#include "vc/GenXCodeGen/GenXCodeGenNewPM.h"

#include <llvm/CodeGen/TargetPassConfig.h>
#include <llvm/IR/Function.h>
#include <llvm/IR/Module.h>
#include <llvm/Linker/Linker.h>
#include <llvm/Pass.h>

using namespace llvm;

class GenXInitBiFConstants final : public ModulePass {
public:
  static char ID;

  GenXInitBiFConstants(const GenXSubtarget *ST = nullptr)
      : ModulePass(ID), ST(ST) {}

  StringRef getPassName() const override {
    return "GenX initialize BiF constants";
  }

  void getAnalysisUsage(AnalysisUsage &AU) const override;

  bool runOnModule(Module &M) override;

private:
  const GenXSubtarget *ST = nullptr;
  Module *M = nullptr;

  bool initGlobalConstant(StringRef Name, uint32_t Value);
};

char GenXInitBiFConstants::ID = 0;

namespace llvm {
void initializeGenXInitBiFConstantsPass(PassRegistry &);
} // end namespace llvm

INITIALIZE_PASS_BEGIN(GenXInitBiFConstants, "GenXInitBiFConstants",
                      "GenXInitBiFConstants", false, false)
INITIALIZE_PASS_END(GenXInitBiFConstants, "GenXInitBiFConstants",
                    "GenXInitBiFConstants", false, false)

ModulePass *llvm::createGenXInitBiFConstantsPass() {
  initializeGenXInitBiFConstantsPass(*PassRegistry::getPassRegistry());
  return new GenXInitBiFConstants;
}

#if LLVM_VERSION_MAJOR >= 16
PreservedAnalyses GenXInitBiFConstantsPass::run(Module &M,
                                                ModuleAnalysisManager &) {
  GenXInitBiFConstants Impl(
      &static_cast<const GenXTargetMachine *>(TM)->getGenXSubtarget());
  return vc::getPreservedAnalyses(Impl.runOnModule(M), /*PreservesCFG=*/false);
}
#endif // LLVM_VERSION_MAJOR >= 16

void GenXInitBiFConstants::getAnalysisUsage(AnalysisUsage &AU) const {
  AU.addRequired<TargetPassConfig>();
}

bool GenXInitBiFConstants::runOnModule(Module &Mod) {
  M = &Mod;
  if (!ST)
    ST = &getAnalysis<TargetPassConfig>()
              .getTM<GenXTargetMachine>()
              .getGenXSubtarget();

  bool Result = false;

  Result |= initGlobalConstant("__cm_cl_MaxHWThreadIDPerSubDevice",
                               ST->getMaxThreadsNumPerSubDevice());
  Result |=
      initGlobalConstant("__cm_cl_TargetSupportsIEEE", ST->hasIEEEDivSqrt());

  return Result;
}

bool GenXInitBiFConstants::initGlobalConstant(StringRef Name, uint32_t Value) {
  IGC_ASSERT_EXIT(M);

  auto *Global = M->getGlobalVariable(Name);
  if (!Global)
    return false;

  Global->setInitializer(ConstantInt::get(Global->getValueType(), Value));
  Global->setLinkage(GlobalValue::LinkageTypes::PrivateLinkage);
  Global->setConstant(true);

  return true;
}
