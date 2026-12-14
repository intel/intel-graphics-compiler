/*========================== begin_copyright_notice ============================

Copyright (C) 2017-2021 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#include "Compiler/Optimizer/OpenCLPasses/BreakConstantExpr/BreakConstantExpr.hpp"
#include "Compiler/IGCPassSupport.h"
#include "Compiler/CodeGenPublic.h"
#include "common/LLVMWarningsPush.hpp"
#include <llvm/IR/Function.h>
#include <llvm/IR/Instructions.h>
#include <llvm/IR/Constants.h>
#include <llvm/IR/IntrinsicInst.h>
#include <llvm/IR/Metadata.h>
#include <llvm/IR/InstIterator.h>
#include "common/LLVMWarningsPop.hpp"
#include "llvmWrapper/IR/Instructions.h"
#include "DebugInfo/DbgVariableTypes.hpp"

using namespace llvm;
using namespace IGC;

// Register pass to igc-opt
#define PASS_FLAG "igc-break-const-expr"
#define PASS_DESCRIPTION "Break constant expressions into instruction sequences"
#define PASS_CFG_ONLY false
#define PASS_ANALYSIS false
IGC_INITIALIZE_PASS_BEGIN(BreakConstantExprLPM, PASS_FLAG, PASS_DESCRIPTION, PASS_CFG_ONLY, PASS_ANALYSIS)
IGC_INITIALIZE_PASS_END(BreakConstantExprLPM, PASS_FLAG, PASS_DESCRIPTION, PASS_CFG_ONLY, PASS_ANALYSIS)

char BreakConstantExprLPM::ID = 0;

BreakConstantExprLPM::BreakConstantExprLPM() : FunctionPass(ID) {
  initializeBreakConstantExprLPMPass(*PassRegistry::getPassRegistry());
}

bool BreakConstantExpr::hasConstantExpr(ConstantVector *cvec) const {
  const uint32_t VecSize = cvec->getNumOperands();
  for (unsigned elemIdx = 0; elemIdx < VecSize; ++elemIdx) {
    if (isa<ConstantExpr>(cvec->getOperand(elemIdx))) {
      return true;
    }
  }
  return false;
}

bool BreakConstantExpr::hasConstantExpr(ConstantStruct *cstruct) const {
  const uint32_t Size0 = cstruct->getNumOperands();
  for (uint32_t i = 0; i < Size0; ++i) {
    Value *Ci = cstruct->getOperand(i);
    if (ConstantStruct *aCS = dyn_cast<ConstantStruct>(Ci)) {
      // Allow 2-level struct (layout struct by LdStCombine is 2 levels)
      uint32_t Size1 = aCS->getNumOperands();
      for (uint32_t j = 0; j < Size1; ++j) {
        Value *Cij = aCS->getOperand(j);
        if (isa<ConstantExpr>(Cij)) {
          return true;
        }
        if (ConstantVector *CVec = dyn_cast<ConstantVector>(Cij)) {
          if (hasConstantExpr(CVec)) {
            return true;
          }
        }
      }
    } else if (isa<ConstantExpr>(Ci)) {
      return true;
    }
    if (ConstantVector *CVec = dyn_cast<ConstantVector>(Ci)) {
      if (hasConstantExpr(CVec)) {
        return true;
      }
    }
  }
  return false;
}

bool BreakConstantExpr::run(Function &F) {
  bool changed = false;

  // Break a constant expression referenced as the address operand of a
  // dbg.declare. forEachDbgVar covers both llvm.dbg.declare intrinsics
  // (LLVM <22) and DbgVariableRecords (>=22); records are attached to real
  // instructions rather than living in the instruction stream, so a plain
  // dyn_cast<DbgDeclareInst> over the stream would miss them.
  auto breakDbgDeclareAddr = [&](DbgVarInstEntry *E) {
    if (!dbgVarIsDecl(E))
      return;
    ConstantExpr *expr = dyn_cast_or_null<ConstantExpr>(dbgVarGetValue(E));
    if (!expr)
      return;
    Instruction *anchor = dbgVarAnchorInstMutable(E);
    Instruction *newInst = expr->getAsInstruction();
    newInst->setDebugLoc(anchor->getDebugLoc());
    IGCLLVM::insertBefore(newInst, anchor);
    breakNewInstOperands(newInst);
    E->replaceVariableLocationOp(expr, newInst);
    if (expr->use_empty())
      expr->destroyConstant();
    changed = true;
  };

  // Go over all the instructions in the function
  for (inst_iterator it = inst_begin(F), e = inst_end(F); it != e; ++it) {
    Instruction *pInst = &*it;

    // Handle dbg.declare entries attached to (>=22) or being (<22) this
    // instruction. On <22 forEachDbgVar is a no-op for non-debug instructions.
    forEachDbgVar(*pInst, breakDbgDeclareAddr);
#if LLVM_VERSION_MAJOR < 22
    // The debug intrinsic is itself an instruction; skip the generic operand
    // walk (its operands are metadata, not breakable constant expressions).
    if (isa<DbgInfoIntrinsic>(pInst))
      continue;
#endif

    // And all the operands of each instruction
    int numOperands = it->getNumOperands();
    for (int i = 0; i < numOperands; ++i) {
      Value *op = it->getOperand(i);

      // If the operand is a constant expression, recursively break it up.
      if (ConstantExpr *expr = dyn_cast<ConstantExpr>(op)) {
        breakExpressions(expr, i, pInst);
        changed = true;
      } else if (ConstantVector *cvec = dyn_cast<ConstantVector>(op)) {
        changed |= breakExpressionsInVector(cvec, i, pInst);
      } else if (ConstantStruct *CS = dyn_cast<ConstantStruct>(op)) {
        changed |= breakConstantStruct(CS, i, pInst);
      }
    }
  }
  return changed;
}

void BreakConstantExpr::replaceConstantWith(llvm::Constant *exprOrVec, llvm::Instruction *newInst, int operandIndex,
                                            llvm::Instruction *user) {
  if (PHINode *phi = dyn_cast<PHINode>(user)) {
    BasicBlock *IncomingBlock = phi->getIncomingBlock(operandIndex);
    IGCLLVM::insertBefore(newInst, IncomingBlock->getTerminator());
    // A block may branch to the phi more than once, e.g. a switch with several
    // cases going there; all its entries must get the same value.
    phi->setIncomingValueForBlock(IncomingBlock, newInst);
  } else if (dyn_cast<DbgInfoIntrinsic>(user)) {
    IGCLLVM::insertBefore(newInst, user);
    // For debug info intrinsic, the operand is a metadata that
    // contains the constant expression.
    if (isa<DbgDeclareInst>(user)) {
      MetadataAsValue *MAV = MetadataAsValue::get(user->getContext(), ValueAsMetadata::get(newInst));
      user->setOperand(operandIndex, MAV);
    } else {
      user->setOperand(operandIndex, newInst);
    }
  } else {
    IGCLLVM::insertBefore(newInst, user);
    user->replaceUsesOfWith(exprOrVec, newInst);
  }
  if (exprOrVec->use_empty()) {
    exprOrVec->destroyConstant();
  }
}

void BreakConstantExpr::breakExpressions(llvm::ConstantExpr *expr, int operandIndex, llvm::Instruction *user) {
  // Create a new instruction, and insert it at the appropriate point.
  Instruction *newInst = expr->getAsInstruction();
  newInst->setDebugLoc(user->getDebugLoc());

  replaceConstantWith(expr, newInst, operandIndex, user);

  breakNewInstOperands(newInst);
}

// Thew new instruction may itself reference constant expressions.
// So, recursively process all of its arguments.
void BreakConstantExpr::breakNewInstOperands(llvm::Instruction *newInst) {
  int numOperands = newInst->getNumOperands();
  for (int i = 0; i < numOperands; ++i) {
    Value *op = newInst->getOperand(i);
    ConstantExpr *innerExpr = dyn_cast<ConstantExpr>(op);
    if (innerExpr) {
      breakExpressions(innerExpr, i, newInst);
    } else if (ConstantVector *cvec = dyn_cast<ConstantVector>(op)) {
      breakExpressionsInVector(cvec, i, newInst);
    }
  }
}

bool BreakConstantExpr::breakExpressionsInVector(llvm::ConstantVector *cvec, int operandIndex,
                                                 llvm::Instruction *user) {
  if (!hasConstantExpr(cvec))
    return false;

  Value *currVec = UndefValue::get(cvec->getType());
  const unsigned vecSize = cvec->getNumOperands();

  for (unsigned elemIdx = 0; elemIdx < vecSize; ++elemIdx) {
    Value *op = cvec->getOperand(elemIdx);
    Instruction *newInst =
        InsertElementInst::Create(currVec, op, ConstantInt::get(Type::getInt32Ty(user->getContext()), elemIdx));

    if (elemIdx < cvec->getNumOperands() - 1) {
      if (PHINode *phi = dyn_cast<PHINode>(user)) {
        IGCLLVM::insertBefore(newInst, phi->getIncomingBlock(operandIndex)->getTerminator());
      } else {
        IGCLLVM::insertBefore(newInst, user);
      }
    } else {
      // cvec can be destroyed inside!
      replaceConstantWith(cvec, newInst, operandIndex, user);
    }

    if (ConstantExpr *expr = dyn_cast<ConstantExpr>(op)) {
      breakExpressions(expr, 1, newInst);
    }

    currVec = newInst;
  }
  return true;
}

bool BreakConstantExpr::breakConstantStruct(ConstantStruct *cs, int operandIndex, Instruction *user) {
  if (!hasConstantExpr(cs))
    return false;

  // [TODO] Here, localize the changes inside breakConstantStruct to minimize
  //        the impact. It may be worth refactoring breakConstantExpr
  auto insertBefore = [=](Instruction *newInst, Instruction *InsertPos) {
    if (PHINode *phi = dyn_cast<PHINode>(InsertPos)) {
      IGCLLVM::insertBefore(newInst, phi->getIncomingBlock(operandIndex)->getTerminator());
    } else {
      IGCLLVM::insertBefore(newInst, InsertPos);
    }
  };

  auto breakInst = [this](Instruction *I) {
    bool changed = false;
    const int numOperands = (int)I->getNumOperands();
    for (int i = 0; i < numOperands; ++i) {
      Value *op = I->getOperand(i);

      if (ConstantExpr *expr = dyn_cast<ConstantExpr>(op)) {
        breakExpressions(expr, i, I);
        changed = true;
      } else if (ConstantVector *cvec = dyn_cast<ConstantVector>(op)) { // can this happen ?
        changed |= breakExpressionsInVector(cvec, i, I);
      } else if (ConstantStruct *cs = dyn_cast<ConstantStruct>(op)) { // can this happen ?
        changed |= breakConstantStruct(cs, i, I);
      }
    }
    return changed;
  };

  StructType *structType = cs->getType();
  IRBuilder<> B(user);
  Value *newStruct = UndefValue::get(structType);

  // Create a structure from scratch, replace every constant operand by an
  // instruction.
  for (unsigned i = 0; i < cs->getNumOperands(); ++i) {
    Value *Ci = cs->getOperand(i);

    if (ConstantStruct *aCS = dyn_cast<ConstantStruct>(Ci)) {
      // Allow 2-level struct (layout struct by LdStCombine is 2 levels)
      for (unsigned j = 0; j < aCS->getNumOperands(); ++j) {
        Value *Cij = aCS->getOperand(j);
        uint32_t idx[2] = {i, j};

        ConstantVector *CE = dyn_cast<ConstantVector>(Cij);
        if (CE && hasConstantExpr(CE)) {
          Instruction *newInst = InsertValueInst::Create(newStruct, CE, idx);
          newInst->setDebugLoc(user->getDebugLoc());
          insertBefore(newInst, user);

          breakExpressionsInVector(CE, 1, newInst);
          newStruct = newInst;
          continue;
        }

        Value *newCij = Cij;
        if (ConstantExpr *c = dyn_cast<ConstantExpr>(Cij)) {
          Instruction *newInst = c->getAsInstruction();
          newInst->setDebugLoc(user->getDebugLoc());
          newCij = newInst;

          insertBefore(newInst, user);
          (void)breakInst(newInst);
        }
        newStruct = B.CreateInsertValue(newStruct, newCij, idx);
      }
      continue;
    }

    ConstantVector *CE = dyn_cast<ConstantVector>(Ci);
    if (CE && hasConstantExpr(CE)) {
      Instruction *newInst = InsertValueInst::Create(newStruct, CE, i);
      newInst->setDebugLoc(user->getDebugLoc());
      insertBefore(newInst, user);

      breakExpressionsInVector(CE, 1, newInst);
      newStruct = newInst;
      continue;
    }

    Value *newCi = Ci;
    if (ConstantExpr *c = dyn_cast<ConstantExpr>(Ci)) {
      Instruction *newInst = c->getAsInstruction();
      newInst->setDebugLoc(user->getDebugLoc());
      newCi = newInst;

      insertBefore(newInst, user);
      (void)breakInst(newInst);
    }
    newStruct = B.CreateInsertValue(newStruct, newCi, i);
  }

  user->replaceUsesOfWith(cs, newStruct);

  if (cs->use_empty()) {
    cs->destroyConstant();
  }
  return true;
}

#if LLVM_VERSION_MAJOR >= 16
PreservedAnalyses BreakConstantExprNPM::run(Function &F, FunctionAnalysisManager &) {
  bool changed = BreakConstantExpr().run(F);
  return changed ? PreservedAnalyses::none() : PreservedAnalyses::all();
}
#endif // LLVM_VERSION_MAJOR >= 16
