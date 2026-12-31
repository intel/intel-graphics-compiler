/*========================== begin_copyright_notice ============================

Copyright (C) 2017-2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

/*========================== begin_copyright_notice ============================

This file is distributed under the University of Illinois Open Source License.
See LICENSE.TXT for details.

============================= end_copyright_notice ===========================*/

/*========================== CustomSafeOptPass.cpp ==========================

This file contains IGC custom optimizations that are arithmetically safe.
The passes are
    CustomSafeOptPass
    GenSpecificPattern
    IGCConstProp
    IGCIndirectICBPropagaion
    CustomLoopInfo
    VectorBitCastOpt
    GenStrengthReduction
    FlattenSmallSwitch
    SplitIndirectEEtoSel

CustomSafeOptPass does peephole optimizations
For example, reduce the alloca size so there is a chance to promote indexed temp.

GenSpecificPattern reverts llvm changes back to what is needed.
For example, llvm changes AND to OR, and GenSpecificPattern changes it back to
allow more optimizations

IGCConstProp was originated from llvm copy-prop code with one addition for
shader-constant replacement. So llvm copyright is added above.

IGCIndirectICBPropagation reads the immediate constant buffer from meta data and
use them as immediates instead of using send messages to read from buffer.

CustomLoopInfo returns true if there is any sampleL in a loop for the driver.

VectorBitCastOpt preprocesses vector bitcasts to be after extractelement
instructions.

GenStrengthReduction performs a fdiv optimization.

FlattenSmallSwitch flatten the if/else or switch structure and use cmp+sel
instead if the structure is small.

SplitIndirectEEtoSel splits extractelements with very small vec to a series of
cmp+sel to avoid expensive VxH mov.

=============================================================================*/

#include "Compiler/CustomSafeOptPass.hpp"
#include "Compiler/CodeGenPublicEnums.h"
#include "Compiler/CISACodeGen/helper.h"
#include "Compiler/CISACodeGen/WIAnalysis.hpp"
#include "Compiler/IGCPassSupport.h"
#include "GenISAIntrinsics/GenIntrinsics.h"
#include "GenISAIntrinsics/GenIntrinsicInst.h"
#include "DebugInfo/DbgVariableTypes.hpp"
#include "common/IGCConstantFolder.h"
#include "common/debug/DebugMacros.hpp"
#include "common/LLVMWarningsPush.hpp"
#include <llvm/ADT/SmallVector.h>
#include <llvm/ADT/Statistic.h>
#include <llvm/ADT/SetVector.h>
#include <llvm/Analysis/ConstantFolding.h>
#include <llvm/Analysis/InstructionSimplify.h>
#include <llvm/Analysis/LoopInfo.h>
#include <llvm/BinaryFormat/Dwarf.h>
#include <llvm/IR/Constants.h>
#include "llvm/IR/DebugInfo.h"
#include <llvm/IR/Function.h>
#include <llvm/IR/Instructions.h>
#include <llvm/IR/Intrinsics.h>
#include <llvm/IR/InstIterator.h>
#include <llvm/IR/ValueHandle.h>

#if LLVM_VERSION_MAJOR >= 22
#include "llvm/IR/PatternMatch.h"
#endif

#include <llvm/Transforms/Utils/Local.h>
#include <llvm/Transforms/Utils/BasicBlockUtils.h>
#include <llvm/Transforms/Utils/ValueMapper.h>
#include <llvm/Analysis/ValueTracking.h>
#include <llvm/Support/KnownBits.h>
#include <llvm/Analysis/VectorUtils.h>
#include <llvm/Support/CommandLine.h>
#include "common/LLVMWarningsPop.hpp"
#include "llvmWrapper/IR/IntrinsicInst.h"
#include "llvmWrapper/IR/Intrinsics.h"
#include "llvmWrapper/IR/Instructions.h"
#include "llvmWrapper/IR/InstVisitor.h"
#include "llvmWrapper/IR/DIBuilder.h"
#include "llvmWrapper/IR/DebugInfo.h"
#include "llvmWrapper/Transforms/Utils/Local.h"
#include "llvmWrapper/IR/DerivedTypes.h"
#include "llvmWrapper/IR/IRBuilder.h"
#include <llvmWrapper/IR/CmpPredicate.h>
#include "llvmWrapper/Analysis/TargetLibraryInfo.h"
#include "llvmWrapper/IR/Constants.h"
#include "common/secure_mem.h"
#include "Probe/Assertion.h"

using namespace llvm;
using namespace IGC;
using namespace GenISAIntrinsic;

// Register pass to igc-opt
#define PASS_FLAG1 "igc-custom-safe-opt"
#define PASS_DESCRIPTION1 "Custom Pass Optimization"
#define PASS_CFG_ONLY1 false
#define PASS_ANALYSIS1 false
IGC_INITIALIZE_PASS_BEGIN(CustomSafeOptPass, PASS_FLAG1, PASS_DESCRIPTION1, PASS_CFG_ONLY1, PASS_ANALYSIS1)
IGC_INITIALIZE_PASS_DEPENDENCY(DominatorTreeWrapperPass)
IGC_INITIALIZE_PASS_END(CustomSafeOptPass, PASS_FLAG1, PASS_DESCRIPTION1, PASS_CFG_ONLY1, PASS_ANALYSIS1)

char CustomSafeOptPass::ID = 0;

CustomSafeOptPass::CustomSafeOptPass() : FunctionPass(ID) {
  initializeCustomSafeOptPassPass(*PassRegistry::getPassRegistry());
}

#define DEBUG_TYPE "CustomSafeOptPass"

STATISTIC(Stat_DiscardRemoved, "Number of insts removed in Discard Opt");

bool CustomSafeOptPass::runOnFunction(Function &F) {
  pContext = getAnalysis<CodeGenContextWrapper>().getCodeGenContext();
  m_modMD = getAnalysis<MetaDataUtilsWrapper>().getModuleMetaData();
  DT = &getAnalysis<DominatorTreeWrapperPass>().getDomTree();
  psHasSideEffect = getAnalysis<CodeGenContextWrapper>().getCodeGenContext()->m_instrTypes.psHasSideEffect;
  visit(F);
  return true;
}

void CustomSafeOptPass::visitInstruction(Instruction &I) {
  // nothing
}

//  Searches the following pattern
//      %1 = icmp eq i32 %cmpop1, %cmpop2
//      %2 = xor i1 %1, true
//      ...
//      %3 = select i1 %1, i8 0, i8 1
//
//  And changes it to:
//      %1 = icmp ne i32 %cmpop1, %cmpop2
//      ...
//      %3 = select i1 %1, i8 1, i8 0
//
//  and
//
//  Searches the following pattern
//      %1 = icmp ule i32 %cmpop1, %cmpop2
//      %2 = xor i1 %1, true
//      br i1 %1, label %3, label %4
//
//  And changes it to:
//      %1 = icmp ugt i32 %cmpop1, %cmpop2
//      br i1 %1, label %4, label %3
//
//  This optimization combines statements regardless of the predicate.
//  It will also work if the icmp instruction does not have users, except for the xor, select or branch instruction.
void CustomSafeOptPass::visitXor(Instruction &XorInstr) {
  using namespace llvm::PatternMatch;

  IGCLLVM::CmpInstPredicate Pred(CmpInst::Predicate::FCMP_FALSE);
  auto XorPattern = m_c_Xor(m_ICmp(Pred, m_Value(), m_Value()), m_SpecificInt(1));
  if (!match(&XorInstr, XorPattern)) {
    return;
  }

  Value *XorOp0 = XorInstr.getOperand(0);
  Value *XorOp1 = XorInstr.getOperand(1);
  auto ICmpInstr = cast<Instruction>(isa<ICmpInst>(XorOp0) ? XorOp0 : XorOp1);

  llvm::SmallVector<Instruction *, 4> UsersList;

  for (const auto &U : ICmpInstr->uses()) {
    auto user = U.getUser();
    if (isa<IGCLLVM::CondBrInst>(user)) {
      UsersList.push_back(cast<Instruction>(user));
    } else if (SelectInst *S = dyn_cast<SelectInst>(user)) {
      constexpr uint32_t condIdx = 0;
      uint32_t idx = U.getOperandNo();
      if (condIdx == idx) {
        UsersList.push_back(cast<Instruction>(S));
      } else {
        return;
      }
    } else if (user != &XorInstr) {
      return;
    }
  }

  IRBuilder<> builder(ICmpInstr);
  auto NegatedCmpPred = cast<ICmpInst>(ICmpInstr)->getInversePredicate();
  // CreateICmp constant-folds to a ConstantInt when both operands are constants.
  Value *NewCmp = builder.CreateICmp(NegatedCmpPred, ICmpInstr->getOperand(0), ICmpInstr->getOperand(1));

  for (auto I : UsersList) {
    if (SelectInst *S = dyn_cast<SelectInst>(I)) {
      S->swapProfMetadata();
      Value *TrueVal = S->getTrueValue();
      Value *FalseVal = S->getFalseValue();
      S->setTrueValue(FalseVal);
      S->setFalseValue(TrueVal);
    } else {
      IGC_ASSERT(isa<IGCLLVM::CondBrInst>(I));
      llvm::cast<IGCLLVM::CondBrInst>(I)->swapSuccessors();
    }
  }

  // The xor's location carries over only if a new instruction was actually created.
  const DebugLoc &DL = XorInstr.getDebugLoc();
  if (Instruction *NewCmpInst = dyn_cast<Instruction>(NewCmp)) {
    NewCmpInst->setDebugLoc(DL);
  }

  // DIExpression in debug variable instructions must be extended with additional DWARF opcodes:
  // DW_OP_constu 1, DW_OP_xor, DW_OP_stack_value
  SmallVector<IGC::DbgVarInstEntry *, 1> DbgValues;
  IGC::findDbgValues(DbgValues, ICmpInstr);
  for (auto DV : DbgValues) {
    DIExpression *OldExpr = DV->getExpression();
    DIExpression *NewExpr =
        DIExpression::append(OldExpr, {dwarf::DW_OP_constu, 1, dwarf::DW_OP_xor, dwarf::DW_OP_stack_value});
    IGCLLVM::setExpression(DV, NewExpr);
  }

  XorInstr.replaceAllUsesWith(NewCmp);
  ICmpInstr->replaceAllUsesWith(NewCmp);
  XorInstr.eraseFromParent();
  ICmpInstr->eraseFromParent();
}

//  Searches for following pattern:
//    %cmp = icmp slt i32 %x, %y
//    %cond.not = xor i1 %cond, true
//    %and.cond = and i1 %cmp, %cond.not
//    br i1 %or.cond, label %bb1, label %bb2
//
//  And changes it to:
//    %0 = icmp sge i32 %x, %y
//    %1 = or i1 %cond, %0
//    br i1 %1, label %bb2, label %bb1
void CustomSafeOptPass::visitAnd(BinaryOperator &I) {
  using namespace llvm::PatternMatch;

  // searching another pattern for And instruction
  if (lower64bto32b(I)) {
    return;
  }

  if (!I.hasOneUse() || !isa<IGCLLVM::CondBrInst>(*I.user_begin()) || !I.getType()->isIntegerTy(1)) {
    return;
  }

  Value *XorArgValue = nullptr;
  IGCLLVM::CmpInstPredicate Pred(CmpInst::Predicate::FCMP_FALSE);
  auto AndPattern = m_c_And(m_c_Xor(m_Value(XorArgValue), m_SpecificInt(1)), m_ICmp(Pred, m_Value(), m_Value()));
  if (!match(&I, AndPattern))
    return;

  IRBuilder<> builder(&I);
  auto CompareInst = cast<ICmpInst>(isa<ICmpInst>(I.getOperand(0)) ? I.getOperand(0) : I.getOperand(1));
  auto NegatedCompareInst =
      builder.CreateICmp(CompareInst->getInversePredicate(), CompareInst->getOperand(0), CompareInst->getOperand(1));
  auto OrInst = builder.CreateOr(XorArgValue, NegatedCompareInst);

  auto *BrInst = cast<IGCLLVM::CondBrInst>(*I.user_begin());
  BrInst->setCondition(OrInst);
  BrInst->swapSuccessors();

  // The and's location carries over only if a new instruction was actually created.
  const DebugLoc &DL = I.getDebugLoc();
  if (Instruction *NewOrInst = dyn_cast<Instruction>(OrInst)) {
    NewOrInst->setDebugLoc(DL);
  }

  // after optimization DIExpression in debug variable instructions can be extended with additional DWARF opcodes:
  // DW_OP_constu 1, DW_OP_xor, DW_OP_stack_value
  // Required whether or not OrInst folded to a constant.
  auto *Val = static_cast<Value *>(&I);
  SmallVector<IGC::DbgVarInstEntry *, 1> DbgValues;
  IGC::findDbgValues(DbgValues, Val);
  for (auto DV : DbgValues) {
    DIExpression *OldExpr = DV->getExpression();
    DIExpression *NewExpr =
        DIExpression::append(OldExpr, {dwarf::DW_OP_constu, 1, dwarf::DW_OP_xor, dwarf::DW_OP_stack_value});
    IGCLLVM::setExpression(DV, NewExpr);
  }
  I.replaceAllUsesWith(OrInst);
  I.eraseFromParent();
}

// Pattern match packing of two i32 elements from a vector into a single i64.
// This optimization converts:
//   %20 = load <N x i32>, <N x i32> addrspace(2)* %19, align 4  (N can be 2, 4, 6, or 8)
//   %21 = extractelement <N x i32> %20, i64 0
//   %22 = extractelement <N x i32> %20, i64 1
//   %23 = zext i32 %21 to i64
//   %24 = zext i32 %22 to i64
//   %25 = shl nuw i64 %24, 32
//   %ans = or i64 %25, %23
// Into:
//   %20 = bitcast <N x i32> %load to <N/2 x i64>
//   %ans = extractelement <N/2 x i64> %20, i64 0
//
// Supports vectors up to <8 x i32> packing into <4 x i64>.
// Valid element pairs: (0,1), (2,3), (4,5), (6,7) mapping to i64 indices 0, 1, 2, 3.
bool CustomSafeOptPass::packVecI32ToVecI64(BinaryOperator &OrInst) {
  using namespace llvm::PatternMatch;

  // Check if this is an i64 OR operation
  if (!OrInst.getType()->isIntegerTy(64))
    return false;

  // Match the pattern:
  // or (shl (zext (extractelement %vec, IdxHi)), 32), (zext (extractelement %vec, IdxLo))
  Value *VecLo = nullptr;
  Value *VecHi = nullptr;
  uint64_t IdxLoVal = 0;
  uint64_t IdxHiVal = 0;

  auto ExtractLoPattern = m_ExtractElt(m_Value(VecLo), m_ConstantInt(IdxLoVal));
  auto ExtractHiPattern = m_ExtractElt(m_Value(VecHi), m_ConstantInt(IdxHiVal));
  auto ZExtLoPattern = m_ZExt(ExtractLoPattern);
  auto ZExtHiPattern = m_ZExt(ExtractHiPattern);
  auto ShlPattern = m_Shl(ZExtHiPattern, m_SpecificInt(32));
  auto FullPattern = m_c_Or(ShlPattern, ZExtLoPattern);

  if (!match(&OrInst, FullPattern))
    return false;

  // Both extracts must be from the same vector
  if (VecLo != VecHi)
    return false;

  // The source must be a vector of i32 elements
  auto *VecTy = dyn_cast<IGCLLVM::FixedVectorType>(VecLo->getType());
  if (!VecTy || !VecTy->getElementType()->isIntegerTy(32))
    return false;

  unsigned NumElements = VecTy->getNumElements();
  // Support vectors with 2, 4, 6, or 8 i32 elements (must be even for i64 packing)
  if (NumElements < 2 || NumElements > 8 || (NumElements % 2) != 0)
    return false;

  // Check for valid element pairs: (0,1), (2,3), (4,5), (6,7)
  // IdxLo must be even, IdxHi must be IdxLo + 1
  if ((IdxLoVal % 2) != 0 || IdxHiVal != IdxLoVal + 1)
    return false;

  // Ensure indices are within bounds
  if (IdxHiVal >= NumElements)
    return false;

  // The result index in the packed i64 vector
  uint64_t ResultIdx = IdxLoVal / 2;

  // Create the optimized code
  IRBuilder<> Builder(&OrInst);

  // Bitcast the <N x i32> vector to <N/2 x i64>
  Type *NewVecTy = IGCLLVM::FixedVectorType::get(Builder.getInt64Ty(), NumElements / 2);
  Value *BitCasted = Builder.CreateBitCast(VecLo, NewVecTy);

  // Extract the appropriate i64 element
  Value *Result = Builder.CreateExtractElement(BitCasted, Builder.getInt64(ResultIdx));

  // Replace the or instruction
  OrInst.replaceAllUsesWith(Result);
  return true;
}

// Fold WaveAll intrinsics with constant operands where the result is
// statically known regardless of wave size:
//   WaveAll(C, MIN/MAX/AND/OR) -> C   (idempotent ops)
//   WaveAll(C, FMIN/FMAX)      -> C
//   WaveAll(0, SUM/FSUM/XOR)   -> 0   (identity element as input)
//   WaveAll(0, PROD/FPROD)     -> 0   (absorbing element)
//   WaveAll(1, PROD/FPROD)     -> 1   (identity element as input)
void CustomSafeOptPass::visitWaveAllConstant(llvm::CallInst *I) {
  Value *src = I->getOperand(0);

  // Source must be a constant (int or float).
  Constant *constSrc = dyn_cast<Constant>(src);
  if (!constSrc)
    return;

  // Vectors from joint-reduction are not handled here.
  if (src->getType()->isVectorTy())
    return;

  ConstantInt *opVal = dyn_cast<ConstantInt>(I->getOperand(1));
  if (!opVal)
    return;

  WaveOps op = static_cast<WaveOps>(opVal->getZExtValue());
  Value *replacement = nullptr;

  if (ConstantInt *CI = dyn_cast<ConstantInt>(constSrc)) {
    switch (op) {
    case WaveOps::UMIN:
    case WaveOps::UMAX:
    case WaveOps::IMIN:
    case WaveOps::IMAX:
    case WaveOps::AND:
    case WaveOps::OR:
      replacement = CI;
      break;
    case WaveOps::SUM:
    case WaveOps::XOR:
      if (CI->isZero())
        replacement = CI;
      break;
    case WaveOps::PROD:
      if (CI->isZero() || CI->isOne())
        replacement = CI;
      break;
    default:
      break;
    }
  } else if (ConstantFP *CF = dyn_cast<ConstantFP>(constSrc)) {
    switch (op) {
    case WaveOps::FMIN:
    case WaveOps::FMAX:
      replacement = CF;
      break;
    case WaveOps::FSUM:
      if (CF->isZero())
        replacement = CF;
      break;
    case WaveOps::FPROD:
      if (CF->isExactlyValue(0.0) || CF->isExactlyValue(1.0))
        replacement = CF;
      break;
    default:
      break;
    }
  }

  if (replacement) {
    I->replaceAllUsesWith(replacement);
    I->eraseFromParent();
  }
}
// Replace sub_group shuffle with index = sub_group_id ^ xor_value,
// where xor_value is a compile-time constant to intrinsic,
// which will produce sequence of movs instead of using indirect access
// This pattern comes from permute_group_by_xor, but can
// also be written manually as
//   uint32_t other_id = sg.get_local_id() ^ XOR_VALUE;
//   r = select_from_group(sg, x, other_id);
void CustomSafeOptPass::visitShuffleIndex(llvm::CallInst *I) {
  using namespace llvm::PatternMatch;

  // Check if the first operand is a constant, if so, we can replace the intrinsic with the constant value
  // as this will be the same regardless of index.
  if (isa<ConstantInt>(I->getOperand(0)) || isa<ConstantFP>(I->getOperand(0))) {
    Constant *C = cast<Constant>(I->getOperand(0));
    I->replaceAllUsesWith(C);
    I->eraseFromParent();
    return;
  }

  /*
  Pattern match
  %simdLaneId16 = call i16 @llvm.genx.GenISA.simdLaneId()
  ...[optional1] = %simdLaneId16
  %xor = xor i16 %[optional1], 1
  ...[optional2] = %xor
  %simdShuffle = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %x, i32 %[optional2], i32 0)

  Optional can be any combinations of :
    * %and = and i16 %856, 63
    * %zext = zext i16 %857 to i32
  We ignore any combinations of those, as they don't change the final calculated value,
  and different permutations were observed.
  */

  ConstantInt *enableHelperLanes = dyn_cast<ConstantInt>(I->getOperand(2));
  if (!enableHelperLanes || enableHelperLanes->getZExtValue() != 0) {
    return;
  }

  auto getInstructionIgnoringAndZext = [](Value *V, unsigned Opcode) -> Instruction * {
    while (auto *VI = dyn_cast<Instruction>(V)) {
      if (VI->getOpcode() == Opcode) {
        return VI;
      } else if (auto *ZI = dyn_cast<ZExtInst>(VI)) {
        // Check if zext is from i16 to i32
        if (ZI->getSrcTy()->isIntegerTy(16) && ZI->getDestTy()->isIntegerTy(32)) {
          V = ZI->getOperand(0); // Skip over zext
        } else {
          return nullptr; // Not the zext we are looking for
        }
      } else if (VI->getOpcode() == Instruction::And) {
        ConstantInt *andValueConstant = dyn_cast<ConstantInt>(VI->getOperand(1));
        // We handle "redundant values", so those which bits enable all of
        // 32 lanes, so 31, 63 (spotted in nature), 127, 255 etc.
        if (!andValueConstant || ((andValueConstant->getZExtValue() & 31) != 31)) {
          return nullptr;
        }
        V = VI->getOperand(0); // Skip over and
      } else {
        return nullptr; // Not a zext, and, or the specified opcode
      }
    }
    return nullptr; // unreachable
  };

  Instruction *xorInst = getInstructionIgnoringAndZext(I->getOperand(1), Instruction::Xor);
  if (!xorInst)
    return;

  auto xorOperand = xorInst->getOperand(0);
  auto xorValueConstant = dyn_cast<ConstantInt>(xorInst->getOperand(1));
  if (!xorValueConstant)
    return;

  uint64_t xorValue = xorValueConstant->getZExtValue();
  if (xorValue >= 32)
    return;

  // Where SIMD32 is emitted as two SIMD16 instances (see CShader::InitEncoder),
  // simdShuffleXor is emitted per instance and can't move data between them.
  const bool hasSingleInstanceSimd32 =
      pContext->platform.isCoreChildOf(IGFX_XE_HPC_CORE) && pContext->platform.hasLSC();
  if (xorValue >= 16 && !hasSingleInstanceSimd32)
    return;

  auto simdLaneCandidate = getInstructionIgnoringAndZext(xorOperand, Instruction::Call);

  if (!simdLaneCandidate)
    return;

  CallInst *CI = cast<CallInst>(simdLaneCandidate);
  Function *simdIdF = CI->getCalledFunction();
  if (!simdIdF || GenISAIntrinsic::getIntrinsicID(simdIdF) != GenISAIntrinsic::GenISA_simdLaneId)
    return;

  // since we didn't return earlier, pattern is found

  auto insertShuffleXor = [](IRBuilder<> &builder, Value *value, uint32_t xorValue) {
    Function *simdShuffleXorFunc = GenISAIntrinsic::getDeclaration(
        builder.GetInsertBlock()->getParent()->getParent(), GenISAIntrinsic::GenISA_simdShuffleXor, value->getType());

    return builder.CreateCall(simdShuffleXorFunc, {value, builder.getInt32(xorValue)}, "simdShuffleXor");
  };

  Value *value = I->getOperand(0);
  IRBuilder<> builder(I);
  Value *result = insertShuffleXor(builder, value, static_cast<uint32_t>(xorValue));
  I->replaceAllUsesWith(result);
  I->eraseFromParent();
}

// here we merge dot-product (no acc) and add (as acc) into one dp4a
// there must be:
// %id213- = call i32 @llvm.genx.GenISA.dp4a.ss.i32(i32 0, i32 %305, i32 %345)
// %id214- = add i32 %id113-, %id213- <--- case 1: acc is on the 1st operand
// or
// %id214- = add i32 %id213-, %id113- <--- case 2: acc is on the 2nd operand
// after optimizing:
// %id213- = call i32 @llvm.genx.GenISA.dp4a.ss.i32(i32 %id113-, i32 %305, i32 %345)
void CustomSafeOptPass::mergeDotAddToDp4a(llvm::CallInst *I) {
  if (IGC_IS_FLAG_ENABLED(DisableDotAddToDp4aMerge))
    return;

  auto isPreviousDp4aInstr = [](GenIntrinsicInst *dp4aInstr, Value *opdVal) {
    // It's the dp4a intrinsic, such as the %id213- above.
    // If so, then the other operand is the acc.
    if (CallInst *valInst = dyn_cast<CallInst>(opdVal)) {
      if (GenIntrinsicInst *valInstr = dyn_cast<GenIntrinsicInst>(valInst)) {
        return (valInstr == dp4aInstr) ? true : false;
      }
    }

    return false;
  };

  // found %id213- = call i32 @llvm.genx.GenISA.dp4a.ss.i32(i32 0, i32 %305, i32 %345)
  GenIntrinsicInst *instr = cast<GenIntrinsicInst>(I);

  if (ConstantInt *CI = dyn_cast<ConstantInt>(instr->getOperand(0))) {
    // make sure operand(0) value is (i32 0)
    if (CI->isZero()) {
      // check the followed instruction
      if (Instruction *nextInst = dyn_cast<Instruction>(I)->getNextNode()) {
        // make sure it's add op
        if (nextInst->getOpcode() == Instruction::Add) {
          // the acc value
          Value *accVal = nullptr;

          // If the operand(0) is the previous dp4a, then operand(1) is acc.
          // else vice versa.
          if (isPreviousDp4aInstr(instr, nextInst->getOperand(0))) {
            accVal = nextInst->getOperand(1);
          } else if (isPreviousDp4aInstr(instr, nextInst->getOperand(1))) {
            accVal = nextInst->getOperand(0);
          }

          // if a valid acc is found
          if (accVal && instr->hasOneUse()) {
            auto *user = *instr->users().begin();
            // replace i32 0 with %id113-
            instr->setOperand(0, accVal);
            // The dot can't overflow with a zero acc, so sat was a no-op. The add wraps, so clear it.
            instr->setOperand(3, ConstantInt::getFalse(instr->getContext()));
            user->replaceAllUsesWith(instr);
            // %id213- = call i32 @llvm.genx.GenISA.dp4a.ss.i32(i32 %id113-, i32 %305, i32 %345)
          }
        }
      }
    }
  }
}

// Reform prefetch instructions to maximize width and minimize the number of blocks. This function assumes that
// it operates on the correct form of the intrinsic (width X array_length matches the requirements).
void CustomSafeOptPass::visitLSC2DBlockPrefetch(CallInst *I) {
  const size_t widthInd = 7;
  const size_t numBlocksInd = 9;

  ConstantInt *constWidth = dyn_cast<ConstantInt>(I->getArgOperand(widthInd));
  ConstantInt *constNumBlocks = dyn_cast<ConstantInt>(I->getArgOperand(numBlocksInd));

  if (!constWidth || !constNumBlocks) {
    return;
  }

  uint64_t width = constWidth->getZExtValue();
  uint64_t numBlocks = constNumBlocks->getZExtValue();

  if (numBlocks == 1) {
    return;
  }

  I->setArgOperand(widthInd, ConstantInt::get(Type::getInt32Ty(I->getContext()), width * numBlocks));
  I->setArgOperand(numBlocksInd, ConstantInt::get(Type::getInt32Ty(I->getContext()), 1));
}

// Check if Lower 64b to 32b transformation is applicable for binary operator
// i.e. trunc(a op b) == trunc(a) op trunc(b)
static bool isTruncInvariant(unsigned Opcode) {
  switch (Opcode) {
  case Instruction::Add:
  case Instruction::Sub:
  case Instruction::Mul:
  case Instruction::And:
  case Instruction::Or:
  case Instruction::Xor:
    return true;
  default:
    return false;
  }
}

// Check and convert atomic_iadd with immediate 1/-1 to atomic_inc/dec
void CustomSafeOptPass::visitIntAtomicIAddToIncOrDec(CallInst *I) {

  if (m_modMD->compOpt.DisableConvertingAtomicIAddToIncDec)
    return;

  if ((pContext->type == ShaderType::OPENCL_SHADER) && (pContext->platform.GetProductFamily() == IGFX_ARROWLAKE))
    return;

  GenIntrinsicInst *instr = cast<GenIntrinsicInst>(I);
  GenISAIntrinsic::ID id = instr->getIntrinsicID();

  // clang-format off
// In AtomicTyped, convert EATOMIC_IADD(0) to EATOMIC_INC(2) and EATOMIC_DEC(3) when value of 1 is used as increment or -1 as decrement
// From:
// %7 = call i32 @llvm.genx.GenISA.intatomictyped.i32.p2490368__Buffer_Typed_DIM_Resource(%__Buffer_Typed_DIM_Resource addrspace(2490368)* %u01, i32 %ThreadID_X, i32 undef, i32 undef, i32 1, i32 0)
// %8 = call i32 @llvm.genx.GenISA.intatomictyped.i32.p2490368__Buffer_Typed_DIM_Resource(%__Buffer_Typed_DIM_Resource addrspace(2490368)* %u01, i32 %ThreadID_X, i32 undef, i32 undef, i32 -1, i32 0)
// To:
// %7 = call i32 @llvm.genx.GenISA.intatomictyped.i32.p2490368__Buffer_Typed_DIM_Resource(%__Buffer_Typed_DIM_Resource addrspace(2490368)* %u01, i32 %ThreadID_X, i32 undef, i32 undef, i32 poison, i32 2)
// %8 = call i32 @llvm.genx.GenISA.intatomictyped.i32.p2490368__Buffer_Typed_DIM_Resource(%__Buffer_Typed_DIM_Resource addrspace(2490368)* %u01, i32 %ThreadID_X, i32 undef, i32 undef, i32 poison, i32 3)
  // clang-format on
  if (id == GenISAIntrinsic::GenISA_intatomictyped
  ) {
    // MS variant has sample_index at operand 4, shifting src0/atomic_op by +1
    unsigned srcIdx = 4;
    unsigned opIdx = 5;
    // for immediate 1 or -1
    if (auto *constInt1 = llvm::dyn_cast<llvm::ConstantInt>(instr->getOperand(srcIdx))) {
      // for atomic_iadd
      if (auto *constInt2 = llvm::dyn_cast<llvm::ConstantInt>(instr->getOperand(opIdx))) {
        if (AtomicOp::EATOMIC_IADD == constInt2->getZExtValue()) {
          if (constInt1->getSExtValue() == 1) {
            instr->setOperand(opIdx,
                              llvm::ConstantInt::get(instr->getOperand(opIdx)->getType(), AtomicOp::EATOMIC_INC));
            instr->setOperand(srcIdx, PoisonValue::get(constInt1->getType()));
          } else if (constInt1->getSExtValue() == -1) {
            instr->setOperand(opIdx,
                              llvm::ConstantInt::get(instr->getOperand(opIdx)->getType(), AtomicOp::EATOMIC_DEC));
            instr->setOperand(srcIdx, PoisonValue::get(constInt1->getType()));
          }
        }
      }
    }
    return;
  }

  // clang-format off
// In AtomicRaw or AtomicRawA64, convert EATOMIC_IADD(0) to EATOMIC_INC(2) and EATOMIC_DEC(3) when value of 1 is used as increment or -1 as decrement
// From:
// %10 = call i32 @llvm.genx.GenISA.intatomicraw.i32.p2490369v4f32(<4 x float> addrspace(2490369)* %u0, i32 %9, i32 1, i32 0)
// %11 = call i32 @llvm.genx.GenISA.intatomicraw.i32.p2490369v4f32(<4 x float> addrspace(2490369)* %u0, i32 %9, i32 -1, i32 0)
// or
// %13 = call i32 @llvm.genx.GenISA.intatomicrawA64.i32.p3i32.p3i32(i32 addrspace(3)* %12, i32 addrspace(3)* %12, i32 1, i32 0)
// %14 = call i32 @llvm.genx.GenISA.intatomicrawA64.i32.p3i32.p3i32(i32 addrspace(3)* %12, i32 addrspace(3)* %12, i32 -1, i32 0)
// To:
// %10 = call i32 @llvm.genx.GenISA.intatomicraw.i32.p2490369v4f32(<4 x float> addrspace(2490369)* %u0, i32 %9, i32 poison, i32 2)
// %11 = call i32 @llvm.genx.GenISA.intatomicraw.i32.p2490369v4f32(<4 x float> addrspace(2490369)* %u0, i32 %9, i32 poison, i32 3)
// or
// %13 = call i32 @llvm.genx.GenISA.intatomicrawA64.i32.p3i32.p3i32(i32 addrspace(3)* %12, i32 addrspace(3)* %12, i32 poison, i32 2)
// %14 = call i32 @llvm.genx.GenISA.intatomicrawA64.i32.p3i32.p3i32(i32 addrspace(3)* %12, i32 addrspace(3)* %12, i32 poison, i32 3)
  // clang-format on
  if (id == GenISAIntrinsic::GenISA_intatomicraw || id == GenISAIntrinsic::GenISA_intatomicrawA64) {
    // for immediate 1 or -1
    if (auto *constInt1 = llvm::dyn_cast<llvm::ConstantInt>(instr->getOperand(2))) {
      // for atomic_iadd
      if (auto *constInt2 = llvm::dyn_cast<llvm::ConstantInt>(instr->getOperand(3))) {
        if (AtomicOp::EATOMIC_IADD == constInt2->getZExtValue()) {
          if (constInt1->getSExtValue() == 1) {
            instr->setOperand(3, llvm::ConstantInt::get(instr->getOperand(3)->getType(), AtomicOp::EATOMIC_INC));
            instr->setOperand(2, PoisonValue::get(constInt1->getType()));
          } else if (constInt1->getSExtValue() == -1) {
            instr->setOperand(3, llvm::ConstantInt::get(instr->getOperand(3)->getType(), AtomicOp::EATOMIC_DEC));
            instr->setOperand(2, PoisonValue::get(constInt1->getType()));
          }
        }
      }
    }
    return;
  }
}

//  Searches for following pattern:
//    %mul = mul i64 %conv, %conv2
//    %conv3 = and i64 %mul, 0xFFFFFFFF
//
//  And changes it to:
//    %conv3 = trunc i64 %conv to i32
//    %conv4 = trunc i64 %conv2 to i32
//    %mul = mul i32 %conv3, %conv4
//    %conv5 = zext i32 %mul to i64
bool CustomSafeOptPass::lower64bto32b(BinaryOperator &AndInst) {
  using namespace llvm::PatternMatch;

  auto &AndUse = AndInst.getOperandUse(0);
  auto AndPattern = m_c_And(m_c_BinOp(m_Value(), m_Value()), m_SpecificInt(0xFFFFFFFF));

  if (!match(&AndInst, AndPattern) || !AndInst.getType()->isIntegerTy(64) || !AndUse->hasOneUse()) {
    return false;
  }

  auto BinOp = dyn_cast<BinaryOperator>(AndUse);
  if (!BinOp || !isTruncInvariant(BinOp->getOpcode()))
    return false;

  SmallVector<BinaryOperator *, 8> OpsToDelete;
  auto NewBinInst = analyzeTreeForTrunc64bto32b(AndUse, OpsToDelete);
  IRBuilder<> Builder(&AndInst);

  auto Zext = Builder.CreateZExt(NewBinInst, Builder.getInt64Ty());

  AndInst.replaceAllUsesWith(Zext);
  AndInst.eraseFromParent();

  for (BinaryOperator *BinOp : OpsToDelete) {
    BinOp->eraseFromParent();
  }
  return true;
}

Value *CustomSafeOptPass::analyzeTreeForTrunc64bto32b(const Use &OperandUse,
                                                      SmallVector<BinaryOperator *, 8> &OpsToDelete) {
  Value *Operand = OperandUse.get();
  BinaryOperator *BinInst = dyn_cast<BinaryOperator>(Operand);
  if (BinInst && Operand->hasOneUse() && isTruncInvariant(BinInst->getOpcode())) {
    OpsToDelete.push_back(BinInst);

    Value *NewBinArgValue1 = analyzeTreeForTrunc64bto32b(BinInst->getOperandUse(0), OpsToDelete);
    Value *NewBinArgValue2 = analyzeTreeForTrunc64bto32b(BinInst->getOperandUse(1), OpsToDelete);

    IRBuilder<> Builder(BinInst);
    return Builder.CreateBinOp(BinInst->getOpcode(), NewBinArgValue1, NewBinArgValue2);
  }

  // add trunc for Inst
  IRBuilder<> Builder(cast<Instruction>(OperandUse.getUser()));
  return Builder.CreateTrunc(Operand, Builder.getInt32Ty());
}

/*
Optimizing from
% 377 = call i32 @llvm.genx.GenISA.simdSize()
% .rhs.trunc = trunc i32 % 377 to i8
% .lhs.trunc = trunc i32 % 26 to i8
% 383 = udiv i8 % .lhs.trunc, % .rhs.trunc
to
% 377 = call i32 @llvm.genx.GenISA.simdSize()
% .rhs.trunc = trunc i32 % 377 to i8
% .lhs.trunc = trunc i32 % 26 to i8
% a = shr i8 % rhs.trunc, 4
% b = shr i8 % .lhs.trunc, 3
% 382 = shr i8 % b, % a
or
% 377 = call i32 @llvm.genx.GenISA.simdSize()
% 383 = udiv i32 %382, %377
to
% 377 = call i32 @llvm.genx.GenISA.simdSize()
% a = shr i32 %377, 4
% b = shr i32 %382, 3
% 382 = shr i32 % b, % a
*/
void CustomSafeOptPass::visitUDiv(BinaryOperator &I) {
  bool isPatternfound = false;

  if (TruncInst *trunc = dyn_cast<TruncInst>(I.getOperand(1))) {
    if (CallInst *Inst = dyn_cast<CallInst>(trunc->getOperand(0))) {
      if (GenIntrinsicInst *SimdInst = dyn_cast<GenIntrinsicInst>(Inst))
        if (SimdInst->getIntrinsicID() == GenISAIntrinsic::GenISA_simdSize)
          isPatternfound = true;
    }
  } else {
    if (CallInst *Inst = dyn_cast<CallInst>(I.getOperand(1))) {
      if (GenIntrinsicInst *SimdInst = dyn_cast<GenIntrinsicInst>(Inst))
        if (SimdInst->getIntrinsicID() == GenISAIntrinsic::GenISA_simdSize)
          isPatternfound = true;
    }
  }
  if (isPatternfound) {
    IRBuilder<> builder(&I);
    Value *Shift1 = builder.CreateLShr(I.getOperand(1), ConstantInt::get(I.getOperand(1)->getType(), 4));
    Value *Shift2 = builder.CreateLShr(I.getOperand(0), ConstantInt::get(I.getOperand(0)->getType(), 3));
    Value *Shift3 = builder.CreateLShr(Shift2, Shift1);
    I.replaceAllUsesWith(Shift3);
    I.eraseFromParent();
    return;
  }

  // ConstantData don't have users, nothing to do.
  if (isa<ConstantData>(I.getOperand(0)))
    return;

  // Can try hoisting UDiv to common ancestor to speculatively execute if enabled
  SmallVector<Instruction *> ToReplace;
  for (auto u : I.getOperand(0)->users()) {
    if (auto *userInst = dyn_cast<Instruction>(u)) {
      if (userInst->getOpcode() == Instruction::UDiv) {
        if (userInst != &I && userInst->isIdenticalTo(&I)) {
          // May not necessarily converge to 1 udiv instance immediately, but InstVisitor should guarantee that we visit
          // the udiv instance that ultimately dominates any previously CSE'ed instances, thus doing multiple
          // replacements and eventually converging
          if (!DT->dominates(&I, userInst)) {
            if (IGC_IS_FLAG_DISABLED(ForceHoistUDivURem) ||
                !isKnownNonZero(I.getOperand(1), I.getModule()->getDataLayout()))
              continue;
            // Force hoist I to a common ancestor basic block, even if it may result in speculatively executing the udiv
            // as a result of following a CFG path that reaches neither of the original blocks containing udiv.
            auto *insertBlock = DT->findNearestCommonDominator(I.getParent(), userInst->getParent());
            IGCLLVM::moveBefore(&I, insertBlock->getTerminator());
          }
          ToReplace.push_back(userInst);
        }
      }
    }
  }

  for (auto inst : ToReplace) {
    inst->replaceAllUsesWith(&I);
  }
}

void CustomSafeOptPass::visitURem(BinaryOperator &I) {
  if (isa<ConstantData>(I.getOperand(0)))
    return;

  // Can try hoisting URem to common ancestor to speculatively execute if enabled
  DenseSet<BasicBlock *> ExistingUDivAvailable;
  SmallVector<Instruction *> MatchingURems;
  SmallVector<Instruction *> ToReplace;
  for (auto u : I.getOperand(0)->users()) {
    if (auto *userInst = dyn_cast<Instruction>(u)) {
      if (userInst->getOpcode() == Instruction::UDiv) {
        if (userInst->getOperand(0) == I.getOperand(0) && userInst->getOperand(1) == I.getOperand(1))
          ExistingUDivAvailable.insert(userInst->getParent());
      }
      if (userInst->getOpcode() == Instruction::URem) {

        if (userInst != &I && userInst->isIdenticalTo(&I)) {
          MatchingURems.push_back(userInst);
        }
      }
    }
  }

  for (auto urem : MatchingURems) {
    // May not necessarily converge to 1 udiv instance immediately, but InstVisitor should guarantee that we visit
    // the udiv instance that ultimately dominates any previously CSE'ed instances, thus doing multiple
    // replacements and eventually converging
    if (!DT->dominates(&I, urem)) {
      if (IGC_IS_FLAG_DISABLED(ForceHoistUDivURem) || !isKnownNonZero(I.getOperand(1), I.getModule()->getDataLayout()))
        continue;
      // Force hoist I to a common ancestor basic block, even if it may result in speculatively executing the udiv
      // as a result of following a CFG path that reaches neither of the original blocks containing udiv.
      auto *insertBlock = DT->findNearestCommonDominator(I.getParent(), urem->getParent());

      // Don't hoist to a block without a matching udiv
      if (!ExistingUDivAvailable.contains(insertBlock))
        continue;
      IGCLLVM::moveBefore(&I, insertBlock->getTerminator());
    }
    ToReplace.push_back(urem);
  }

  for (auto inst : ToReplace) {
    inst->replaceAllUsesWith(&I);
  }
}

void CustomSafeOptPass::visitAllocaInst(AllocaInst &I) {
  // reduce the alloca size so there is a chance to promote indexed temp.

  // ex:                                                                  to:
  // dcl_indexable_temp x1[356], 4                                        dcl_indexable_temp x1[2], 4
  // mov x[1][354].xyzw, l(1f, 0f, -1f, 0f)                               mov x[1][0].xyzw, l(1f, 0f, -1f, 0f)
  // mov x[1][355].xyzw, l(1f, 1f, 0f, -1f)                               mov x[1][1].xyzw, l(1f, 1f, 0f, -1f)
  // mov r[1].xy, x[1][r[1].x + 354].xyxx                                 mov r[1].xy, x[1][r[1].x].xyxx

  // in llvm:                                                             to:
  // %outarray_x1 = alloca[356 x float], align 4                          %31 = alloca[2 x float]
  // %outarray_y2 = alloca[356 x float], align 4                          %32 = alloca[2 x float]
  // %27 = getelementptr[356 x float] * %outarray_x1, i32 0, i32 352      %35 = getelementptr[2 x float] * %31, i32 0,
  // i32 0 store float 0.000000e+00, float* %27, align 4                        store float 0.000000e+00, float* %35,
  // align 4 %28 = getelementptr[356 x float] * %outarray_y2, i32 0, i32 352      %36 = getelementptr[2 x float] * %32,
  // i32 0, i32 0 store float 0.000000e+00, float* %28, align 4                        store float 0.000000e+00, float*
  // %36, align 4 %43 = add nsw i32 %selRes_s, 354 %44 = getelementptr[356 x float] * %outarray_x1, i32 0, i32 %43 %51 =
  // getelementptr[2 x float] * %31, i32 0, i32 %selRes_s %45 = load float* %44, align 4 %52 = load float* %51, align 4

  llvm::Type *pType = I.getAllocatedType();
  if (!pType->isArrayTy() || static_cast<ADDRESS_SPACE>(I.getType()->getAddressSpace()) != ADDRESS_SPACE_PRIVATE) {
    return;
  }

  if (!(pType->getArrayElementType()->isFloatingPointTy() || pType->getArrayElementType()->isIntegerTy() ||
        pType->getArrayElementType()->isPointerTy())) {
    return;
  }

  int index_lb = int_cast<int>(pType->getArrayNumElements());
  int index_ub = 0;

  // Find all uses of this alloca
  for (auto it = I.user_begin(), e = I.user_end(); it != e; ++it) {
    if (GetElementPtrInst *pGEP = llvm::dyn_cast<GetElementPtrInst>(*it)) {
      ConstantInt *C0 = dyn_cast<ConstantInt>(pGEP->getOperand(1));
      if (!C0 || !C0->isZero() || pGEP->getNumOperands() != 3) {
        return;
      }
      for (auto use_it = pGEP->user_begin(), use_e = pGEP->user_end(); use_it != use_e; ++use_it) {
        if (llvm::dyn_cast<llvm::LoadInst>(*use_it)) {
        } else if (llvm::StoreInst *pStore = llvm::dyn_cast<llvm::StoreInst>(*use_it)) {
          llvm::Value *pValueOp = pStore->getValueOperand();
          if (pValueOp == *it) {
            // GEP instruction is the stored value of the StoreInst (not supported case)
            return;
          }
          if (dyn_cast<ConstantInt>(pGEP->getOperand(2)) && pGEP->getOperand(2)->getType()->isIntegerTy(32)) {
            int currentIndex = int_cast<int>(dyn_cast<ConstantInt>(pGEP->getOperand(2))->getZExtValue());
            index_lb = (currentIndex < index_lb) ? currentIndex : index_lb;
            index_ub = (currentIndex > index_ub) ? currentIndex : index_ub;

          } else {
            return;
          }
        } else {
          // This is some other instruction. Right now we don't want to handle these
          return;
        }
      }
    } else {
      if (!IsBitCastForLifetimeMark(dyn_cast<Value>(*it))) {
        return;
      }
    }
  }

  unsigned int newSize = index_ub + 1 - index_lb;
  if (newSize >= pType->getArrayNumElements() || newSize == 0)
    return;
  // found a case to optimize
  IGCLLVM::IRBuilder<> IRB(&I);
  llvm::ArrayType *allocaArraySize = llvm::ArrayType::get(pType->getArrayElementType(), newSize);
  llvm::AllocaInst *newAlloca = IRB.CreateAlloca(allocaArraySize, nullptr);
  llvm::Value *gepArg1 = nullptr;

  llvm::Function *userFunc = I.getParent()->getParent();
  llvm::Module &M = *userFunc->getParent();
  IGCLLVM::DIBuilder DIB(M);

  // A debug line info is moved so the alloca has corresponding dbg.declare call
  // with DIExpression DW_OP_LLVM_fragment specifying fragment.
  auto Dbgs = IGCLLVM::findDbgDeclareUses(&I);
  unsigned typeSize = (unsigned)pType->getArrayElementType()->getPrimitiveSizeInBits();
  if (!Dbgs.empty()) {
    const DebugLoc DL = I.getDebugLoc();
    for (auto DDI : Dbgs) {
      DILocalVariable *Var = DDI->getVariable();
      DIExpression *OldExpr = DDI->getExpression();
      auto *NewExpr = OldExpr;
      if (auto E = DIExpression::createFragmentExpression(OldExpr, (unsigned)index_lb * typeSize,
                                                          (unsigned)newSize * typeSize)) {
        NewExpr = *E;
        if (Instruction *NewAllocaInst = dyn_cast<Instruction>(newAlloca)) {
          if (Var)
            DIB.insertDeclare(newAlloca, Var, NewExpr, DL, NewAllocaInst);
        }
      }
    }
  }

  for (auto it = I.user_begin(), e = I.user_end(); it != e; ++it) {
    if (GetElementPtrInst *pGEP = llvm::dyn_cast<GetElementPtrInst>(*it)) {
      if (dyn_cast<ConstantInt>(pGEP->getOperand(2))) {
        // pGEP->getOperand(2) is constant. Reduce the constant value directly
        int newIndex = int_cast<int>(dyn_cast<ConstantInt>(pGEP->getOperand(2))->getZExtValue()) - index_lb;
        gepArg1 = IRB.getInt32(newIndex);
      } else {
        // pGEP->getOperand(2) is not constant. create a sub instruction to reduce it
        gepArg1 = BinaryOperator::CreateSub(pGEP->getOperand(2), IRB.getInt32(index_lb), "reducedIndex",
                                            IGCLLVM::insertPosition(pGEP));
      }
      llvm::Value *gepArg[] = {pGEP->getOperand(1), gepArg1};
      Type *BaseTy = newAlloca->getAllocatedType();
      llvm::Value *pGEPnew = GetElementPtrInst::Create(BaseTy, newAlloca, gepArg, "", IGCLLVM::insertPosition(pGEP));

      pGEP->replaceAllUsesWith(pGEPnew);
    }
  }
}

void CustomSafeOptPass::visitGetElementPtrInst(GetElementPtrInst &GEP) {
  // Fold a pointer load through a "no-op" GEP.
  //
  // Typed pointers:
  //   %p = getelementptr %T, %T addrspace(N)* %base, i64 0, i32 0
  //   %v = load %T addrspace(N)*, %T addrspace(N)** %p
  // into:
  //   %base.cast = bitcast %T addrspace(N)* %base to %T addrspace(N)**
  //   %v = load %T addrspace(N)*, %T addrspace(N)** %base.cast
  //
  // Opaque pointers:
  //   %p = getelementptr %T, ptr addrspace(N) %base, i64 0, i32 0
  //   %v = load ptr addrspace(N), ptr addrspace(N) %p
  // into:
  //   %v = load ptr addrspace(N), ptr addrspace(N) %base
  //
  // A GEP with all-zero indices does not change the address. For typed pointers
  // the base pointer must be cast to the load's expected pointer-operand type.

  if (!GEP.hasAllZeroIndices() || !GEP.hasOneUse()) {
    return;
  }
  if (!GEP.getResultElementType()->isPointerTy()) {
    return;
  }

  User *pUser = GEP.user_back();
  if (LoadInst *pLoad = dyn_cast<LoadInst>(pUser)) {
    if (pLoad->isVolatile() || pLoad->isAtomic()) {
      return;
    }
    if (!pLoad->getType()->isPointerTy()) {
      return;
    }

    Value *NewPtr = GEP.getPointerOperand();
    Type *OldPtrTy = pLoad->getPointerOperand()->getType();
    if (NewPtr->getType() != OldPtrTy) {
      auto *OldPtrTyPTy = dyn_cast<PointerType>(OldPtrTy);
      auto *NewPtrTyPTy = dyn_cast<PointerType>(NewPtr->getType());
      if (!OldPtrTyPTy || !NewPtrTyPTy || (OldPtrTyPTy->getAddressSpace() != NewPtrTyPTy->getAddressSpace())) {
        return;
      }

      IRBuilder<> Builder(pLoad);
      NewPtr = Builder.CreateBitOrPointerCast(NewPtr, OldPtrTy);
    }

    pLoad->setOperand(0, NewPtr);
    GEP.eraseFromParent();
    return;
  }
}

void CustomSafeOptPass::visitLoadInst(LoadInst &load) {
  // Optimize indirect access to private arrays. Handle cases where
  // array index is a select between two immediate constant values.
  // After the optimization there is fair chance the alloca will be
  // promoted to registers.
  //
  // E.g. change the following:
  // %PrivareArray = alloca[4 x <3 x float>], align 16
  // %IndirectIndex = select i1 %SomeCondition, i32 1, i32 2
  // %IndirectAccessPtr= getelementptr[4 x <3 x float>], [4 x <3 x float>] * %PrivareArray, i32 0, i32 %IndirectIndex
  // %LoadedValue = load <3 x float>, <3 x float>* %IndirectAccess, align 16

  // %PrivareArray = alloca[4 x <3 x float>], align 16
  // %DirectAccessPtr1 = getelementptr[4 x <3 x float>], [4 x <3 x float>] * %PrivareArray, i32 0, i32 1
  // %DirectAccessPtr2 = getelementptr[4 x <3 x float>], [4 x <3 x float>] * %PrivareArray, i32 0, i32 2
  // %LoadedValue1 = load <3 x float>, <3 x float>* %DirectAccessPtr1, align 16
  // %LoadedValue2 = load <3 x float>, <3 x float>* %DirectAccessPtr2, align 16
  // %LoadedValue = select i1 %SomeCondition, <3 x float> %LoadedValue1, <3 x float> %LoadedValue2

  Value *ptr = load.getPointerOperand();
  if (ptr->getType()->getPointerAddressSpace() != 0) {
    // only private arrays are handled
    return;
  }
  if (GetElementPtrInst *gep = dyn_cast<GetElementPtrInst>(ptr)) {
    bool found = false;
    uint selIdx = 0;
    // Check if this gep is a good candidate for optimization.
    // The instruction has to have exactly one non-constant index value.
    // The index value has to be a select instruction with immediate
    // constant values.
    for (uint i = 0; i < gep->getNumIndices(); ++i) {
      Value *gepIdx = gep->getOperand(i + 1);
      if (!isa<ConstantInt>(gepIdx)) {
        SelectInst *sel = dyn_cast<SelectInst>(gepIdx);
        if (!found && sel && isa<ConstantInt>(sel->getOperand(1)) && isa<ConstantInt>(sel->getOperand(2))) {
          found = true;
          selIdx = i;
        } else {
          found = false; // optimize cases with only a single non-constant index.
          break;
        }
      }
    }
    if (found) {
      SelectInst *sel = cast<SelectInst>(gep->getOperand(selIdx + 1));
      SmallVector<Value *, 8> indices;
      indices.append(gep->idx_begin(), gep->idx_end());
      indices[selIdx] = sel->getOperand(1);
      Type *BaseTy = gep->getSourceElementType();
      GetElementPtrInst *gep1 = GetElementPtrInst::Create(BaseTy, gep->getPointerOperand(), indices, gep->getName(),
                                                          IGCLLVM::insertPosition(gep));
      gep1->setDebugLoc(gep->getDebugLoc());
      indices[selIdx] = sel->getOperand(2);
      GetElementPtrInst *gep2 = GetElementPtrInst::Create(BaseTy, gep->getPointerOperand(), indices, gep->getName(),
                                                          IGCLLVM::insertPosition(gep));
      gep2->setDebugLoc(gep->getDebugLoc());
      LoadInst *load1 = cast<LoadInst>(load.clone());
      IGCLLVM::insertBefore(load1, &load);
      load1->setOperand(0, gep1);
      LoadInst *load2 = cast<LoadInst>(load.clone());
      IGCLLVM::insertBefore(load2, &load);
      load2->setOperand(0, gep2);
      SelectInst *result =
          SelectInst::Create(sel->getCondition(), load1, load2, load.getName(), IGCLLVM::insertPosition(&load));
      result->setDebugLoc(load.getDebugLoc());
      load.replaceAllUsesWith(result);
      load.eraseFromParent();
      if (gep->use_empty()) {
        gep->eraseFromParent();
      }
      if (sel->use_empty()) {
        sel->eraseFromParent();
      }
    }
  }
}

void CustomSafeOptPass::visitCallInst(CallInst &C) {
  // discard optimizations
  if (llvm::GenIntrinsicInst *inst = llvm::dyn_cast<GenIntrinsicInst>(&C)) {
    GenISAIntrinsic::ID id = inst->getIntrinsicID();
    // try to prune the destination size
    switch (id) {

    case GenISAIntrinsic::GenISA_bfi: {
      visitBfi(inst);
      break;
    }

    case GenISAIntrinsic::GenISA_bfn: {
      visitBfn(inst);
      break;
    }

    case GenISAIntrinsic::GenISA_f32tof16_rtz: {
      visitf32tof16(inst);
      break;
    }

    case GenISAIntrinsic::GenISA_sampleBptr: {
      visitSampleBptr(llvm::cast<llvm::SampleIntrinsic>(inst));
      break;
    }

    case GenISAIntrinsic::GenISA_umulH: {
      visitMulH(inst, false);
      break;
    }

    case GenISAIntrinsic::GenISA_imulH: {
      visitMulH(inst, true);
      break;
    }

    case GenISAIntrinsic::GenISA_ldptr: {
      visitLdptr(llvm::cast<llvm::SamplerLoadIntrinsic>(inst));
      break;
    }

    case GenISAIntrinsic::GenISA_ldrawvector_indexed: {
      visitLdRawVec(inst);
      break;
    }

    case GenISAIntrinsic::GenISA_WaveShuffleIndex: {
      visitShuffleIndex(inst);
      break;
    }

    case GenISAIntrinsic::GenISA_WaveAll: {
      visitWaveAllConstant(inst);
      break;
    }


    case GenISAIntrinsic::GenISA_dp4a_ss:
    case GenISAIntrinsic::GenISA_dp4a_uu: {
      mergeDotAddToDp4a(&C);
      break;
    }

    case GenISAIntrinsic::GenISA_LSC2DBlockPrefetch: {
      visitLSC2DBlockPrefetch(inst);
      break;
    }

    case GenISAIntrinsic::GenISA_intatomictyped:
    case GenISAIntrinsic::GenISA_intatomicraw:
    case GenISAIntrinsic::GenISA_intatomicrawA64: {
      visitIntAtomicIAddToIncOrDec(inst);
      break;
    }

    default:
      break;
    }
  }
}

void CustomSafeOptPass::visitSelectInst(SelectInst &I) {
  // select i1 %x, 1, %y ->  or i1 %x, %y
  // select i1 %x, %y, 0 -> and i1 %x, %y

  using namespace llvm::PatternMatch;
  llvm::IRBuilder<> Builder(&I);

  if (I.getType()->isIntegerTy(1) && match(&I, m_Select(m_Value(), m_SpecificInt(1), m_Value()))) {
    auto NewVal = Builder.CreateOr(I.getOperand(0), I.getOperand(2));
    Instruction *OrInst = dyn_cast<Instruction>(NewVal);
    if (OrInst) {
      OrInst->setDebugLoc(I.getDebugLoc());
    }
    I.replaceAllUsesWith(NewVal);
  }

  if (I.getType()->isIntegerTy(1) && match(&I, m_Select(m_Value(), m_Value(), m_SpecificInt(0)))) {
    auto NewVal = Builder.CreateAnd(I.getOperand(0), I.getOperand(1));
    Instruction *AndInst = dyn_cast<Instruction>(NewVal);
    if (AndInst) {
      AndInst->setDebugLoc(I.getDebugLoc());
    }
    I.replaceAllUsesWith(NewVal);
  }
}


//
// pattern match packing of two half float from f32tof16:
//
// % 43 = call float @llvm.genx.GenISA.f32tof16.rtz(float %res_s55.i)
// % 44 = call float @llvm.genx.GenISA.f32tof16.rtz(float %res_s59.i)
// % 47 = bitcast float %44 to i32
// % 49 = bitcast float %43 to i32
// %addres_s68.i = shl i32 % 47, 16
// % mulres_s69.i = add i32 %addres_s68.i, % 49
// % 51 = bitcast i32 %mulres_s69.i to float
// into
// %43 = call half @llvm.genx.GenISA_ftof_rtz(float %res_s55.i)
// %44 = call half @llvm.genx.GenISA_ftof_rtz(float %res_s59.i)
// %45 = insertelement <2 x half>undef, %43, 0
// %46 = insertelement <2 x half>%45, %44, 1
// %51 = bitcast <2 x half> %46 to float
//
// or if the f32tof16 are from fpext half:
//
// % src0_s = fpext half %res_s to float
// % src0_s2 = fpext half %res_s1 to float
// % 2 = call fast float @llvm.genx.GenISA.f32tof16.rtz(float %src0_s)
// % 3 = call fast float @llvm.genx.GenISA.f32tof16.rtz(float %src0_s2)
// % 4 = bitcast float %2 to i32
// % 5 = bitcast float %3 to i32
// % addres_s = shl i32 % 4, 16
// % mulres_s = add i32 %addres_s, % 5
// % 6 = bitcast i32 %mulres_s to float
// into
// % 2 = insertelement <2 x half> undef, half %res_s1, i32 0, !dbg !113
// % 3 = insertelement <2 x half> % 2, half %res_s, i32 1, !dbg !113
// % 4 = bitcast <2 x half> % 3 to float, !dbg !113

void CustomSafeOptPass::visitf32tof16(llvm::CallInst *inst) {
  if (!inst->hasOneUse()) {
    return;
  }

  BitCastInst *bitcast = dyn_cast<BitCastInst>(*(inst->user_begin()));
  if (!bitcast || !bitcast->hasOneUse() || !bitcast->getType()->isIntegerTy(32)) {
    return;
  }
  Instruction *addInst = dyn_cast<BinaryOperator>(*(bitcast->user_begin()));
  if (!addInst || addInst->getOpcode() != Instruction::Add || !addInst->hasOneUse()) {
    return;
  }
  Instruction *lastValue = addInst;

  if (BitCastInst *finalBitCast = dyn_cast<BitCastInst>(*(addInst->user_begin()))) {
    lastValue = finalBitCast;
  }

  // check the other half
  Value *otherOpnd = addInst->getOperand(0) == bitcast ? addInst->getOperand(1) : addInst->getOperand(0);
  Instruction *shiftOrMul = dyn_cast<BinaryOperator>(otherOpnd);

  if (!shiftOrMul || (shiftOrMul->getOpcode() != Instruction::Shl && shiftOrMul->getOpcode() != Instruction::Mul)) {
    return;
  }
  bool isShift = shiftOrMul->getOpcode() == Instruction::Shl;
  ConstantInt *constVal = dyn_cast<ConstantInt>(shiftOrMul->getOperand(1));
  if (!constVal || !constVal->equalsInt(isShift ? 16 : 65536)) {
    return;
  }
  BitCastInst *bitcast2 = dyn_cast<BitCastInst>(shiftOrMul->getOperand(0));
  if (!bitcast2) {
    return;
  }
  llvm::GenIntrinsicInst *valueHi = dyn_cast<GenIntrinsicInst>(bitcast2->getOperand(0));
  if (!valueHi || valueHi->getIntrinsicID() != GenISA_f32tof16_rtz) {
    return;
  }

  Value *loVal = nullptr;
  Value *hiVal = nullptr;

  FPExtInst *extInstLo = dyn_cast<FPExtInst>(inst->getOperand(0));
  FPExtInst *extInstHi = dyn_cast<FPExtInst>(valueHi->getOperand(0));

  IRBuilder<> builder(lastValue);
  Type *funcType[] = {Type::getHalfTy(builder.getContext()), Type::getFloatTy(builder.getContext())};
  Type *halfx2 = IGCLLVM::FixedVectorType::get(Type::getHalfTy(builder.getContext()), 2);

  if (extInstLo && extInstHi && extInstLo->getOperand(0)->getType()->isHalfTy() &&
      extInstHi->getOperand(0)->getType()->isHalfTy()) {
    loVal = extInstLo->getOperand(0);
    hiVal = extInstHi->getOperand(0);
  } else {
    Function *f32tof16_rtz = GenISAIntrinsic::getDeclaration(inst->getParent()->getParent()->getParent(),
                                                             GenISAIntrinsic::GenISA_ftof_rtz, funcType);
    loVal = builder.CreateCall(f32tof16_rtz, inst->getArgOperand(0));
    hiVal = builder.CreateCall(f32tof16_rtz, valueHi->getArgOperand(0));
  }
  Value *vector = builder.CreateInsertElement(UndefValue::get(halfx2), loVal, builder.getInt32(0));
  vector = builder.CreateInsertElement(vector, hiVal, builder.getInt32(1));
  vector = builder.CreateBitCast(vector, lastValue->getType());
  lastValue->replaceAllUsesWith(vector);
  lastValue->eraseFromParent();
}

void CustomSafeOptPass::visitBfi(llvm::CallInst *inst) {
  IGC_ASSERT(inst->getType()->isIntegerTy(32));
  ConstantInt *widthV = dyn_cast<ConstantInt>(inst->getOperand(0));
  ConstantInt *offsetV = dyn_cast<ConstantInt>(inst->getOperand(1));
  if (widthV && offsetV) {
    ConstantInt *baseV = dyn_cast<ConstantInt>(inst->getOperand(3));
    // transformation is beneficial if src3 is constant or if the offset is zero
    if (baseV || offsetV->isZero()) {
      unsigned int width = static_cast<unsigned int>(widthV->getZExtValue());
      unsigned int offset = static_cast<unsigned int>(offsetV->getZExtValue());
      unsigned int bitMask = ((1 << width) - 1) << offset;
      IRBuilder<> builder(inst);
      // dst = ((src2 << offset) & bitmask) | (src3 & ~bitmask)
      Value *firstTerm = nullptr;
      Value *dst = nullptr;
      if (offset != 0) {
        firstTerm = builder.CreateShl(inst->getOperand(2), offsetV);
      } else {
        firstTerm = inst->getOperand(2);
      }
      firstTerm = builder.CreateAnd(firstTerm, builder.getInt32(bitMask));

      if (baseV && baseV->isZero()) {
        dst = firstTerm;
      } else {
        auto *secondTerm = builder.CreateAnd(inst->getOperand(3), builder.getInt32(~bitMask));
        dst = builder.CreateOr(firstTerm, secondTerm);
      }

      inst->replaceAllUsesWith(dst);
      inst->eraseFromParent();
    }
  } else if (widthV && IGCLLVM::Constant::isNullValue(widthV)) {
    inst->replaceAllUsesWith(inst->getOperand(3));
    inst->eraseFromParent();
  }
}

void CustomSafeOptPass::visitBfn(llvm::CallInst *inst) {
  ConstantInt *op0 = dyn_cast<ConstantInt>(inst->getOperand(0));
  ConstantInt *op1 = dyn_cast<ConstantInt>(inst->getOperand(1));
  ConstantInt *op2 = dyn_cast<ConstantInt>(inst->getOperand(2));
  ConstantInt *booleanFuncCtrl = dyn_cast<ConstantInt>(inst->getOperand(3));

  if (!op0 || !op1 || !op2 || !booleanFuncCtrl)
    return;

  // Precalculate value.
  uint64_t src0 = op0->getZExtValue();
  uint64_t src1 = op1->getZExtValue();
  uint64_t src2 = op2->getZExtValue();
  uint64_t result = 0;

  switch (booleanFuncCtrl->getZExtValue()) {
  case 0xD8:
    result = (src0 & src1) | (~src0 & src2);
    break;
  default:
    return;
  }

  inst->replaceAllUsesWith(ConstantInt::get(inst->getType(), result, false));
  inst->eraseFromParent();
}

void CustomSafeOptPass::visitMulH(CallInst *inst, bool isSigned) {
  ConstantInt *src0 = dyn_cast<ConstantInt>(inst->getOperand(0));
  ConstantInt *src1 = dyn_cast<ConstantInt>(inst->getOperand(1));
  if (src0 && src1) {
    unsigned nbits = inst->getType()->getIntegerBitWidth();
    IGC_ASSERT(nbits < 64);

    if (isSigned) {
      int64_t si0 = src0->getSExtValue();
      int64_t si1 = src1->getSExtValue();
      int64_t r = ((si0 * si1) >> nbits);
      inst->replaceAllUsesWith(ConstantInt::get(inst->getType(), r, true));
    } else {
      uint64_t ui0 = src0->getZExtValue();
      uint64_t ui1 = src1->getZExtValue();
      uint64_t r = ((ui0 * ui1) >> nbits);
      inst->replaceAllUsesWith(ConstantInt::get(inst->getType(), r));
    }
    inst->eraseFromParent();
  }
}

// if phi is used in a FPTrunc and the sources all come from fpext we can skip the conversions
void CustomSafeOptPass::visitFPTruncInst(FPTruncInst &I) {
  if (PHINode *phi = dyn_cast<PHINode>(I.getOperand(0))) {
    bool foundPattern = true;
    unsigned int numSrc = phi->getNumIncomingValues();
    SmallVector<Value *, 6> newSources(numSrc);
    for (unsigned int i = 0; i < numSrc; i++) {
      FPExtInst *source = dyn_cast<FPExtInst>(phi->getIncomingValue(i));
      if (source && source->getOperand(0)->getType() == I.getType()) {
        newSources[i] = source->getOperand(0);
      } else {
        foundPattern = false;
        break;
      }
    }
    if (foundPattern) {
      PHINode *newPhi = PHINode::Create(I.getType(), numSrc, "", IGCLLVM::insertPosition(phi));
      for (unsigned int i = 0; i < numSrc; i++) {
        newPhi->addIncoming(newSources[i], phi->getIncomingBlock(i));
      }
      // Debug info location must be preserved in a new phi instruction
      const DebugLoc &DL = I.getDebugLoc();
      if (Instruction *newPhiInst = dyn_cast<Instruction>(newPhi))
        newPhiInst->setDebugLoc(DL);
      I.replaceAllUsesWith(newPhi);
      I.eraseFromParent();
      // if phi has other uses we add a fpext to avoid having two phi
      if (!phi->use_empty()) {
        IRBuilder<> builder(&(*phi->getParent()->getFirstInsertionPt()));
        Value *extV = builder.CreateFPExt(newPhi, phi->getType());
        phi->replaceAllUsesWith(extV);
      }
    }
  }
}

void CustomSafeOptPass::visitFPToUIInst(llvm::FPToUIInst &FPUII) {
  if (llvm::IntrinsicInst *intrinsicInst = llvm::dyn_cast<llvm::IntrinsicInst>(FPUII.getOperand(0))) {
    if (intrinsicInst->getIntrinsicID() == Intrinsic::floor) {
      FPUII.setOperand(0, intrinsicInst->getOperand(0));
      if (intrinsicInst->use_empty()) {
        intrinsicInst->eraseFromParent();
      }
    }
  }
}

/// This remove simplify bitcast across phi and select instruction
/// LLVM doesn't catch those case and it is common in DX10+ as the input language is not typed
/// TODO: support cases where some sources are constant
void CustomSafeOptPass::visitBitCast(BitCastInst &BC) {
  if (SelectInst *sel = dyn_cast<SelectInst>(BC.getOperand(0))) {
    BitCastInst *trueVal = dyn_cast<BitCastInst>(sel->getTrueValue());
    BitCastInst *falseVal = dyn_cast<BitCastInst>(sel->getFalseValue());
    if (trueVal && falseVal) {
      Value *trueValOrignalType = trueVal->getOperand(0);
      Value *falseValOrignalType = falseVal->getOperand(0);
      if (trueValOrignalType->getType() == BC.getType() && falseValOrignalType->getType() == BC.getType()) {
        Value *cond = sel->getCondition();
        Value *newVal =
            SelectInst::Create(cond, trueValOrignalType, falseValOrignalType, "", IGCLLVM::insertPosition(sel));

        const DebugLoc &DL = BC.getDebugLoc();
        if (Instruction *newValInst = dyn_cast<Instruction>(newVal))
          newValInst->setDebugLoc(DL);

        BC.replaceAllUsesWith(newVal);
        BC.eraseFromParent();
      }
    }
  } else if (PHINode *phi = dyn_cast<PHINode>(BC.getOperand(0))) {
    if (phi->hasOneUse()) {
      bool foundPattern = true;
      unsigned int numSrc = phi->getNumIncomingValues();
      SmallVector<Value *, 6> newSources(numSrc);
      for (unsigned int i = 0; i < numSrc; i++) {
        BitCastInst *source = dyn_cast<BitCastInst>(phi->getIncomingValue(i));
        if (source && source->getOperand(0)->getType() == BC.getType()) {
          newSources[i] = source->getOperand(0);
        } else if (Constant *C = dyn_cast<Constant>(phi->getIncomingValue(i))) {
          newSources[i] = ConstantExpr::getCast(Instruction::BitCast, C, BC.getType());
        } else {
          foundPattern = false;
          break;
        }
      }
      if (foundPattern) {
        PHINode *newPhi = PHINode::Create(BC.getType(), numSrc, "", IGCLLVM::insertPosition(phi));
        for (unsigned int i = 0; i < numSrc; i++) {
          newPhi->addIncoming(newSources[i], phi->getIncomingBlock(i));
        }
        const DebugLoc &DL = BC.getDebugLoc();
        // Debug info location must be preserved on a resulting select and phi
        if (Instruction *newPhiInst = dyn_cast<Instruction>(newPhi))
          newPhiInst->setDebugLoc(DL);
        BC.replaceAllUsesWith(newPhi);
        BC.eraseFromParent();
      }
    }
  }
}

/*
Search for DP4A pattern, e.g.:

%14 = load i32, i32 addrspace(1)* %13, align 4 <---- c variable (accumulator)
// Instructions to be matched:
%conv.i.i4 = sext i8 %scalar35 to i32
%conv.i7.i = sext i8 %scalar39 to i32
%mul.i = mul nsw i32 %conv.i.i4, %conv.i7.i
%conv.i6.i = sext i8 %scalar36 to i32
%conv.i5.i = sext i8 %scalar40 to i32
%mul4.i = mul nsw i32 %conv.i6.i, %conv.i5.i
%add.i = add nsw i32 %mul.i, %mul4.i
%conv.i4.i = sext i8 %scalar37 to i32
%conv.i3.i = sext i8 %scalar41 to i32
%mul7.i = mul nsw i32 %conv.i4.i, %conv.i3.i
%add8.i = add nsw i32 %add.i, %mul7.i
%conv.i2.i = sext i8 %scalar38 to i32
%conv.i1.i = sext i8 %scalar42 to i32
%mul11.i = mul nsw i32 %conv.i2.i, %conv.i1.i
%add12.i = add nsw i32 %add8.i, %mul11.i
%add13.i = add nsw i32 %14, %add12.i
// end matched instructions
store i32 %add13.i, i32 addrspace(1)* %18, align 4

=>

%14 = load i32, i32 addrspace(1)* %13, align 4
%15 = insertelement <4 x i8> undef, i8 %scalar35, i64 0
%16 = insertelement <4 x i8> undef, i8 %scalar39, i64 0
%17 = insertelement <4 x i8> %15, i8 %scalar36, i64 1
%18 = insertelement <4 x i8> %16, i8 %scalar40, i64 1
%19 = insertelement <4 x i8> %17, i8 %scalar37, i64 2
%20 = insertelement <4 x i8> %18, i8 %scalar41, i64 2
%21 = insertelement <4 x i8> %19, i8 %scalar38, i64 3
%22 = insertelement <4 x i8> %20, i8 %scalar42, i64 3
%23 = bitcast <4 x i8> %21 to i32
%24 = bitcast <4 x i8> %22 to i32
%25 = call i32 @llvm.genx.GenISA.dp4a.ss.i32(i32 %14, i32 %23, i32 %24)
...
store i32 %25, i32 addrspace(1)* %29, align 4
*/
void CustomSafeOptPass::matchDp4a(BinaryOperator &I) {
  using namespace llvm::PatternMatch;

  // Skip adds left without uses by an earlier dp4a match.
  if (I.getOpcode() != Instruction::Add || I.use_empty())
    return;
  CodeGenContext *Ctx = getAnalysis<CodeGenContextWrapper>().getCodeGenContext();
  if (!Ctx->platform.hasHWDp4AddSupport())
    return;

  static constexpr int NUM_DP4A_COMPONENTS = 4;

  // Holds sext/zext instructions.
  std::array<Instruction *, NUM_DP4A_COMPONENTS> ExtA{}, ExtB{};
  // Holds i8 values that were multiplied.
  std::array<Value *, NUM_DP4A_COMPONENTS> ArrA{}, ArrB{};
  // Holds the accumulator.
  Value *AccVal = nullptr;
  IRBuilder<> Builder(&I);

  // Enum to check if given branch is signed or unsigned, e.g.
  // comes from SExt or ZExt value.
  enum class OriginSignedness { originSigned, originUnsigned, originUnknown };

  // Note: the returned pattern from this lambda doesn't use m_ZExtOrSExt pattern on purpose -
  // There is no way to bind to both instruction and it's arguments, so we bind to instruction and
  // check the opcode later.
  auto getMulPat = [&](int i) { return m_c_Mul(m_Instruction(ExtA[i]), m_Instruction(ExtB[i])); };
  auto getAdd4Pat = [&](const auto &pat0, const auto &pat1, const auto &pat2, const auto &pat3) {
    return m_c_Add(m_c_Add(m_c_Add(pat0, pat1), pat2), pat3);
  };
  auto getAdd5Pat = [&](const auto &pat0, const auto &pat1, const auto &pat2, const auto &pat3, const auto &pat4) {
    return m_c_Add(getAdd4Pat(pat0, pat1, pat2, pat3), pat4);
  };
  auto PatternAccAtBeginning = getAdd5Pat(m_Value(AccVal), getMulPat(0), getMulPat(1), getMulPat(2), getMulPat(3));
  auto PatternAccAtEnd = getAdd5Pat(getMulPat(0), getMulPat(1), getMulPat(2), getMulPat(3), m_Value(AccVal));
  auto PatternNoAcc = getAdd4Pat(getMulPat(0), getMulPat(1), getMulPat(2), getMulPat(3));
  auto PatternTreeNoAcc = m_c_Add(m_c_Add(getMulPat(0), getMulPat(1)), m_c_Add(getMulPat(2), getMulPat(3)));

  Instruction *Root = &I;
  if (!match(&I, PatternAccAtEnd) && !match(&I, PatternAccAtBeginning)) {
    if (!match(&I, PatternNoAcc) && !match(&I, PatternTreeNoAcc))
      return;
    AccVal = Builder.getInt32(0);
    // Fold a single add user into the dp4a as the accumulator.
    Value *UserAcc = nullptr;
    if (I.hasOneUse() && match(I.user_back(), m_c_Add(m_Specific(&I), m_Value(UserAcc)))) {
      AccVal = UserAcc;
      Root = cast<Instruction>(I.user_back());
    }
  }

  // Check if values in A and B all have the same extension type (sext/zext)
  // and that they come from i8 type. A and B extension types can be
  // different.
  auto checkIfValuesComeFromCharType = [](auto &range, OriginSignedness &retSign) {
    IGC_ASSERT_MESSAGE((range.begin() != range.end()), "Cannot check empty collection.");

    auto shr24Pat = m_Shr(m_Value(), m_SpecificInt(24));
    auto and255Pat = m_And(m_Value(), m_SpecificInt(255));

    IGC_ASSERT_MESSAGE(range.size() == NUM_DP4A_COMPONENTS, "Range too big in dp4a pattern match!");
    std::array<OriginSignedness, NUM_DP4A_COMPONENTS> signs;
    int counter = 0;
    for (auto I : range) {
      if (!I->getType()->isIntegerTy(32)) {
        return false;
      }

      switch (I->getOpcode()) {
      case Instruction::SExt:
      case Instruction::ZExt:
        if (!I->getOperand(0)->getType()->isIntegerTy(8)) {
          return false;
        }
        signs[counter] =
            (I->getOpcode() == Instruction::SExt) ? OriginSignedness::originSigned : OriginSignedness::originUnsigned;
        break;
      case Instruction::AShr:
      case Instruction::LShr:
        if (!match(I, shr24Pat)) {
          return false;
        }
        signs[counter] =
            (I->getOpcode() == Instruction::AShr) ? OriginSignedness::originSigned : OriginSignedness::originUnsigned;
        break;
      case Instruction::And:
        if (!match(I, and255Pat)) {
          return false;
        }
        signs[counter] = OriginSignedness::originUnsigned;
        break;
      default:
        return false;
      }

      counter++;
    }

    // check if all have the same sign.
    retSign = signs[0];
    return std::all_of(signs.begin(), signs.end(), [&signs](OriginSignedness v) { return v == signs[0]; });
  };

  OriginSignedness ABranch = OriginSignedness::originUnknown, BBranch = OriginSignedness::originUnknown;
  bool canMatch = AccVal->getType()->isIntegerTy(32) && checkIfValuesComeFromCharType(ExtA, ABranch) &&
                  checkIfValuesComeFromCharType(ExtB, BBranch);
  if (!canMatch)
    return;

  GenISAIntrinsic::ID IntrinsicID{};

  static_assert(ExtA.size() == ArrA.size() && ExtB.size() == ArrB.size() && ExtA.size() == NUM_DP4A_COMPONENTS,
                "array sizes must match!");

  auto getInt8Origin = [&](Instruction *I) {
    if (I->getOpcode() == Instruction::SExt || I->getOpcode() == Instruction::ZExt) {
      return I->getOperand(0);
    }
    Builder.SetInsertPoint(I->getNextNode());
    return Builder.CreateTrunc(I, Builder.getInt8Ty());
  };

  std::transform(ExtA.begin(), ExtA.end(), ArrA.begin(), getInt8Origin);
  std::transform(ExtB.begin(), ExtB.end(), ArrB.begin(), getInt8Origin);

  switch (ABranch) {
  case OriginSignedness::originSigned:
    IntrinsicID =
        (BBranch == OriginSignedness::originSigned) ? GenISAIntrinsic::GenISA_dp4a_ss : GenISAIntrinsic::GenISA_dp4a_su;
    break;
  case OriginSignedness::originUnsigned:
    IntrinsicID =
        (BBranch == OriginSignedness::originSigned) ? GenISAIntrinsic::GenISA_dp4a_us : GenISAIntrinsic::GenISA_dp4a_uu;
    break;
  default:
    IGC_ASSERT(0);
  }

  // Additional optimisation: check if the values come from an ExtractElement instruction.
  // If this is the case, reorder the elements in the array to match the ExtractElement pattern.
  // This way we avoid potential shufflevector instructions which cause additional mov instructions in final asm.
  // Note: indices in ExtractElement do not have to be in range [0-3], they can be greater. We just want to have them
  // ordered ascending.
  auto extractElementOrderOpt = [&](const std::array<Value *, NUM_DP4A_COMPONENTS> &Arr) {
    bool CanOptOrder = true;
    std::array<int, NUM_DP4A_COMPONENTS> OptOrder{0, 1, 2, 3};
    llvm::SmallPtrSet<Value *, NUM_DP4A_COMPONENTS> OriginValues;
    std::map<int64_t, int> IndexMap;
    for (int i = 0; i < NUM_DP4A_COMPONENTS; ++i) {
      ConstantInt *IndexVal = nullptr;
      Value *OriginVal = nullptr;
      auto P = m_ExtractElt(m_Value(OriginVal), m_ConstantInt(IndexVal));
      if (!match(Arr[i], P)) {
        CanOptOrder = false;
        break;
      }
      OriginValues.insert(OriginVal);
      IndexMap.insert({IndexVal->getSExtValue(), i});
    }

    if (CanOptOrder && OriginValues.size() == 1 && IndexMap.size() == NUM_DP4A_COMPONENTS) {
      int i = 0;
      for (auto &El : IndexMap) {
        OptOrder[i++] = El.second;
      }
    }
    return OptOrder;
  };

  std::array<int, NUM_DP4A_COMPONENTS> OrderA = extractElementOrderOpt(ArrA);
  std::array<int, NUM_DP4A_COMPONENTS> OrderB = extractElementOrderOpt(ArrB);
  if (OrderA == OrderB) {
    const auto OriginalA = ArrA;
    const auto OriginalB = ArrB;
    for (int i = 0; i < NUM_DP4A_COMPONENTS; ++i) {
      ArrA[i] = OriginalA[OrderA[i]];
      ArrB[i] = OriginalB[OrderB[i]];
    }
  }

  Builder.SetInsertPoint(Root);

  Value *VectorA = UndefValue::get(IGCLLVM::FixedVectorType::get(Builder.getInt8Ty(), NUM_DP4A_COMPONENTS));
  Value *VectorB = UndefValue::get(IGCLLVM::FixedVectorType::get(Builder.getInt8Ty(), NUM_DP4A_COMPONENTS));
  for (int i = 0; i < NUM_DP4A_COMPONENTS; ++i) {
    VectorA = Builder.CreateInsertElement(VectorA, ArrA[i], i);
    VectorB = Builder.CreateInsertElement(VectorB, ArrB[i], i);
  }
  Value *ValA = Builder.CreateBitCast(VectorA, Builder.getInt32Ty());
  Value *ValB = Builder.CreateBitCast(VectorB, Builder.getInt32Ty());
  Value *ValSat = Builder.getInt1(false);

  Function *Dp4aFun = GenISAIntrinsic::getDeclaration(I.getModule(), IntrinsicID, Builder.getInt32Ty());
  Value *Res = Builder.CreateCall(Dp4aFun, {AccVal, ValA, ValB, ValSat});
  Root->replaceAllUsesWith(Res);
}

void CustomSafeOptPass::hoistDp3(BinaryOperator &I) {
  if (I.getOpcode() != Instruction::BinaryOps::FAdd) {
    return;
  }

  using namespace PatternMatch;

  Value *X1 = nullptr;
  Value *Y1 = nullptr;
  Value *Z1 = nullptr;
  Value *X2 = nullptr;
  Value *Y2 = nullptr;
  Value *Z2 = nullptr;

  // dp3
  bool isdp3 =
      match(cast<Instruction>(&I), m_FAdd(m_FMul(m_Value(Z1), m_Value(Z2)),
                                          m_FAdd(m_FMul(m_Value(X1), m_Value(X2)), m_FMul(m_Value(Y1), m_Value(Y2)))));

  // need to try matching for when fadd and fmul are switched
  if (!isdp3) {
    isdp3 =
        match(cast<Instruction>(&I), m_FAdd(m_FAdd(m_FMul(m_Value(X1), m_Value(X2)), m_FMul(m_Value(Y1), m_Value(Y2))),
                                            m_FMul(m_Value(Z1), m_Value(Z2))));
  }

  if (isdp3) {
    // quick check to verify that all source instructions exist in the same basic block.
    // that way we don't need to iterate through the basic block if we don't need to.
    BasicBlock *currentBB = I.getParent();
    unsigned numSourcesAreInst = 0;
    if (auto I = dyn_cast<Instruction>(X1)) {
      if (I->getParent() == currentBB)
        numSourcesAreInst++;
      else
        return;
    }
    if (auto I = dyn_cast<Instruction>(X2)) {
      if (I->getParent() == currentBB)
        numSourcesAreInst++;
      else
        return;
    }
    if (auto I = dyn_cast<Instruction>(Y1)) {
      if (I->getParent() == currentBB)
        numSourcesAreInst++;
      else
        return;
    }
    if (auto I = dyn_cast<Instruction>(Y2)) {
      if (I->getParent() == currentBB)
        numSourcesAreInst++;
      else
        return;
    }
    if (auto I = dyn_cast<Instruction>(Z1)) {
      if (I->getParent() == currentBB)
        numSourcesAreInst++;
      else
        return;
    }
    if (auto I = dyn_cast<Instruction>(Z2)) {
      if (I->getParent() == currentBB)
        numSourcesAreInst++;
      else
        return;
    }

    // find the last source as it appears in the shader.
    // needed for hoist location
    Value *lastSource = nullptr;
    unsigned char i = 0;
    for (BasicBlock::iterator inst = I.getParent()->begin(); inst != I.getParent()->end(); inst++) {
      // break if we found the last source
      // no need to iterate rest of BB
      if (i == numSourcesAreInst)
        break;
      if (&(*inst) == X1) {
        lastSource = X1;
        i++;
      } else if (&(*inst) == Y1) {
        lastSource = Y1;
        i++;
      } else if (&(*inst) == Z1) {
        lastSource = Z1;
        i++;
      } else if (&(*inst) == X2) {
        lastSource = X2;
        i++;
      } else if (&(*inst) == Y2) {
        lastSource = Y2;
        i++;
      } else if (&(*inst) == Z2) {
        lastSource = Z2;
        i++;
      }
    }

    // Obtain each instruction of dp3
    Instruction *fmul_x = nullptr;
    Instruction *fmul_y = nullptr;
    Instruction *fadd_xy = nullptr;
    Instruction *fmul_z = nullptr;

    Instruction *t1 = cast<Instruction>(I.getOperand(0));
    Instruction *t2 = cast<Instruction>(I.getOperand(1));

    if (t1->getOperand(0) == Z1 || t1->getOperand(0) == Z2) {
      fmul_z = t1;
      fadd_xy = t2;
    } else {
      fmul_z = t2;
      fadd_xy = t1;
    }

    t1 = cast<Instruction>(fadd_xy->getOperand(0));
    t2 = cast<Instruction>(fadd_xy->getOperand(1));

    if (t1->getOperand(0) == X1 || t1->getOperand(0) == X2) {
      fmul_x = t1;
      fmul_y = t2;
    } else {
      fmul_x = t2;
      fmul_y = t1;
    }

    fmul_x->moveAfter(cast<Instruction>(lastSource));
    fmul_y->moveAfter(fmul_x);
    fadd_xy->moveAfter(fmul_y);
    fmul_z->moveAfter(fadd_xy);
    I.moveAfter(fmul_z);
  }
}

bool CustomSafeOptPass::isEmulatedAdd(BinaryOperator &I) {
  if (I.getOpcode() == Instruction::Or) {
    if (BinaryOperator *OrOp0 = dyn_cast<BinaryOperator>(I.getOperand(0))) {
      if (OrOp0->getOpcode() == Instruction::Shl) {
        // Check the SHl. If we have a constant Shift Left val then we can check
        // it to see if it is emulating an add.
        if (ConstantInt *pConstShiftLeft = dyn_cast<ConstantInt>(OrOp0->getOperand(1))) {
          if (ConstantInt *pConstOrVal = dyn_cast<ConstantInt>(I.getOperand(1))) {
            unsigned shift = pConstShiftLeft->getZExtValue();
            IGC_ASSERT(shift < pConstShiftLeft->getType()->getScalarSizeInBits());
            uint64_t or_val = pConstOrVal->getZExtValue();
            uint64_t shl_mask = ((uint64_t)-1) << shift;
            if ((or_val & shl_mask) == 0) {
              return true;
            }
          }
        }
      } else if (OrOp0->getOpcode() == Instruction::Mul) {
        // Check to see if the Or is emulating and add.
        // If we have a constant Mul and a constant Or. The Mul constant needs to be divisible by the rounded up 2^n of
        // Or value.
        if (ConstantInt *pConstMul = dyn_cast<ConstantInt>(OrOp0->getOperand(1))) {
          if (ConstantInt *pConstOrVal = dyn_cast<ConstantInt>(I.getOperand(1))) {
            if (pConstOrVal->isNegative() == false) {
              QWORD const_or_val = pConstOrVal->getZExtValue();
              QWORD nextPowerOfTwo = iSTD::RoundPower2(const_or_val + 1);
              if (nextPowerOfTwo && (pConstMul->getZExtValue() % nextPowerOfTwo == 0)) {
                return true;
              }
            }
          }
        }
      }
    }
  }
  return false;
}

// Attempt to create new float instruction if both operands are from FPTruncInst instructions.
// Example with fadd:
//  %Temp-31.prec.i = fptrunc float %34 to half
//  %Temp-30.prec.i = fptrunc float %33 to half
//  %41 = fadd fast half %Temp-31.prec.i, %Temp-30.prec.i
//  %Temp-32.i = fpext half %41 to float
//
//  This fadd is used as a float, and doesn't need the operands to be cased to half.
//  We can remove the extra casts in this case.
//  This becomes:
//  %41 = fadd fast float %34, %33
// Can also do matches with fadd/fmul that will later become an mad instruction.
// mad example:
//  %.prec70.i = fptrunc float %273 to half
//  %.prec78.i = fptrunc float %276 to half
//  %279 = fmul fast half %233, %.prec70.i
//  %282 = fadd fast half %279, %.prec78.i
//  %.prec84.i = fpext half %282 to float
// This becomes:
//  %279 = fpext half %233 to float
//  %280 = fmul fast float %273, %279
//  %281 = fadd fast float %280, %276
void CustomSafeOptPass::removeHftoFCast(Instruction &I) {
  if (!I.getType()->isFloatingPointTy())
    return;

  // Check if the only user is a FPExtInst
  if (!I.hasOneUse())
    return;

  // Check if this instruction is used in a single FPExtInst
  FPExtInst *castInst = NULL;
  User *U = *I.user_begin();
  if (FPExtInst *inst = dyn_cast<FPExtInst>(U)) {
    if (inst->getType()->isFloatTy()) {
      castInst = inst;
    }
  }
  if (!castInst)
    return;

  // Check for fmad pattern
  if (I.getOpcode() == Instruction::FAdd) {
    Value *src0 = nullptr, *src1 = nullptr, *src2 = nullptr;

    // CodeGenPatternMatch::MatchMad matches the first fmul.
    Instruction *fmulInst = nullptr;
    for (uint i = 0; i < 2; i++) {
      fmulInst = dyn_cast<Instruction>(I.getOperand(i));
      if (fmulInst && fmulInst->getOpcode() == Instruction::FMul) {
        src0 = fmulInst->getOperand(0);
        src1 = fmulInst->getOperand(1);
        src2 = I.getOperand(1 - i);
        break;
      } else {
        // Prevent other non-fmul instructions from getting used
        fmulInst = nullptr;
      }
    }
    if (fmulInst) {
      // Used to get the new float operands for the new instructions
      auto getFloatValue = [](Value *operand, Instruction *I, Type *type) {
        if (FPTruncInst *inst = dyn_cast<FPTruncInst>(operand)) {
          // Use the float input of the FPTrunc
          if (inst->getOperand(0)->getType()->isFloatTy()) {
            return inst->getOperand(0);
          } else {
            return (Value *)NULL;
          }
        } else if (Instruction *inst = dyn_cast<Instruction>(operand)) {
          // Cast the result of this operand to a float
          return dyn_cast<Value>(new FPExtInst(inst, type, "", IGCLLVM::insertPosition(I)));
        }
        return (Value *)NULL;
      };

      int convertCount = 0;
      if (dyn_cast<FPTruncInst>(src0))
        convertCount++;
      if (dyn_cast<FPTruncInst>(src1))
        convertCount++;
      if (dyn_cast<FPTruncInst>(src2))
        convertCount++;
      if (convertCount >= 2) {
        // Conversion for the hf values
        auto floatTy = castInst->getType();
        src0 = getFloatValue(src0, fmulInst, floatTy);
        src1 = getFloatValue(src1, fmulInst, floatTy);
        src2 = getFloatValue(src2, &I, floatTy);

        if (!src0 || !src1 || !src2)
          return;

        // Create new float fmul and fadd instructions
        Value *newFmul = BinaryOperator::Create(Instruction::FMul, src0, src1, "", IGCLLVM::insertPosition(&I));
        Value *newFadd = BinaryOperator::Create(Instruction::FAdd, newFmul, src2, "", IGCLLVM::insertPosition(&I));

        // Copy fast math flags
        Instruction *fmulInst = dyn_cast<Instruction>(newFmul);
        Instruction *faddInst = dyn_cast<Instruction>(newFadd);
        fmulInst->copyFastMathFlags(fmulInst);
        faddInst->copyFastMathFlags(&I);
        faddInst->setDebugLoc(castInst->getDebugLoc());

        castInst->replaceAllUsesWith(faddInst);
        return;
      }
    }
  }

  // Check if operands come from a Float to HF Cast
  Value *S1 = NULL, *S2 = NULL;
  if (FPTruncInst *inst = dyn_cast<FPTruncInst>(I.getOperand(0))) {
    if (!inst->getType()->isHalfTy())
      return;
    S1 = inst->getOperand(0);
  }
  if (FPTruncInst *inst = dyn_cast<FPTruncInst>(I.getOperand(1))) {
    if (!inst->getType()->isHalfTy())
      return;
    S2 = inst->getOperand(0);
  }
  if (!S1 || !S2) {
    return;
  }

  Value *newInst = NULL;
  if (BinaryOperator *bo = dyn_cast<BinaryOperator>(&I)) {
    newInst = BinaryOperator::Create(bo->getOpcode(), S1, S2, "", IGCLLVM::insertPosition(&I));
    Instruction *inst = dyn_cast<Instruction>(newInst);
    inst->copyFastMathFlags(&I);
    inst->setDebugLoc(castInst->getDebugLoc());
    castInst->replaceAllUsesWith(inst);
  }
}

void CustomSafeOptPass::visitBinaryOperator(BinaryOperator &I) {
  matchDp4a(I);

  CodeGenContext *pContext = getAnalysis<CodeGenContextWrapper>().getCodeGenContext();

  // move immediate value in consecutive integer adds to the last added value.
  // this can allow more chance of doing CSE and memopt.
  //    a = b + 8
  //    d = a + c
  //        to
  //    a = b + c
  //    d = a + 8

  // Before WA if() as it's validated behavior.
  if (I.getType()->isIntegerTy() && I.getOpcode() == Instruction::Or) {
    unsigned int bitWidth = cast<IntegerType>(I.getType())->getBitWidth();
    switch (bitWidth) {
    case 16:
      matchReverse<unsigned short>(I);
      break;
    case 32:
      matchReverse<unsigned int>(I);
      break;
    case 64:
      matchReverse<unsigned long long>(I);
      break;
    }

    packVecI32ToVecI64(I);
  }

  if (I.getType()->isIntegerTy()) {
    if ((I.getOpcode() == Instruction::Add || isEmulatedAdd(I)) && I.hasOneUse()) {
      ConstantInt *src0imm = dyn_cast<ConstantInt>(I.getOperand(0));
      ConstantInt *src1imm = dyn_cast<ConstantInt>(I.getOperand(1));
      if (src0imm || src1imm) {
        llvm::Instruction *nextInst = llvm::dyn_cast<llvm::Instruction>(*(I.user_begin()));
        if (nextInst && nextInst->getOpcode() == Instruction::Add) {
          bool INSW = isa<OverflowingBinaryOperator>(I) && I.hasNoSignedWrap();
          bool IBothFlags = INSW && I.hasNoUnsignedWrap();
          bool NextBothFlags = nextInst->hasNoSignedWrap() && nextInst->hasNoUnsignedWrap();
          bool PreserveNSW = IBothFlags && NextBothFlags;
          // MemOpt needs nsw on both adds to prove sign-extended GEP indices adjacent:
          // sext((x - 1) + w) and sext(x + w) are provably adjacent, sext((x + w) - 1) and sext(x + w) are not.
          auto IsSExtGEPIndex = [](User *U) {
            return isa<SExtInst>(U) && llvm::any_of(U->users(), [](User *UU) { return isa<GetElementPtrInst>(UU); });
          };
          bool KeepNSWForGEPIndex =
              INSW && nextInst->hasNoSignedWrap() && !PreserveNSW && llvm::any_of(nextInst->users(), IsSExtGEPIndex);
          ConstantInt *secondSrc0imm = dyn_cast<ConstantInt>(nextInst->getOperand(0));
          ConstantInt *secondSrc1imm = dyn_cast<ConstantInt>(nextInst->getOperand(1));
          // found 2 add instructions to swap srcs
          if (!KeepNSWForGEPIndex && !secondSrc0imm && !secondSrc1imm &&
              nextInst->getOperand(0) != nextInst->getOperand(1)) {
            for (int i = 0; i < 2; i++) {
              if (nextInst->getOperand(i) == &I) {
                Value *newAdd =
                    BinaryOperator::CreateAdd(src0imm ? I.getOperand(1) : I.getOperand(0), nextInst->getOperand(1 - i),
                                              "", IGCLLVM::insertPosition(nextInst));

                // NUW survives if both adds carry it; NSW only when paired with NUW on both.
                bool IsNUW =
                    isa<OverflowingBinaryOperator>(I) && I.hasNoUnsignedWrap() && nextInst->hasNoUnsignedWrap();
                cast<BinaryOperator>(newAdd)->setHasNoUnsignedWrap(IsNUW);
                cast<BinaryOperator>(newAdd)->setHasNoSignedWrap(PreserveNSW);
                nextInst->setHasNoUnsignedWrap(IsNUW);
                nextInst->setHasNoSignedWrap(PreserveNSW);

                nextInst->setOperand(0, newAdd);
                nextInst->setOperand(1, I.getOperand(src0imm ? 0 : 1));
                break;
              }
            }
          }
        }
      }
    }
  } else if (I.getType()->isFloatingPointTy()) {
    removeHftoFCast(I);
  }

  if (IGC_IS_FLAG_ENABLED(ForceHoistDp3) ||
      (!pContext->m_retryManager->IsFirstTry() && IGC_IS_FLAG_ENABLED(EnableHoistDp3))) {
    hoistDp3(I);
  }
}

void CustomSafeOptPass::visitTruncInst(TruncInst &I) {
  /*
  From:
  %334 = zext i16 %orig to i32
  %335 = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %334, i32 %333, i32 0)
  %336 = trunc i32 %335 to i16
  To:
  %335 = call i16 @llvm.genx.GenISA.WaveShuffleIndex.i16(i16 %orig, i32 %333, i32 0)
  */
  // Note: temporarily disable this (visitTruncInst) opt if we can capture EmitMovi scenarios.
  // It will be removed in future and for Int16 types we will just zext them back to int32.
  if (shouldEmitMoreMoviCases(getAnalysis<CodeGenContextWrapper>().getCodeGenContext()))
    return;

  if (I.getSrcTy()->isIntegerTy(32) && I.getDestTy()->isIntegerTy(16)) {
    // We know all variants of shuffle from zext are safe to demote. (unlike WaveAll which might not be)
    if (auto *genIntr = dyn_cast<GenIntrinsicInst>(I.getOperand(0));
        genIntr && isSubGroupShuffleVariant(genIntr) && genIntr->hasOneUse()) {
      if (auto *ZI = dyn_cast<ZExtInst>(genIntr->getOperand(0));
          ZI && ZI->getSrcTy()->isIntegerTy(16) && ZI->getDestTy()->isIntegerTy(32)) {
        // Insert at shuffle's position to preserve lane-activity semantics
        // (wave ops are sensitive to which BB they execute in).
        IRBuilder<> builder(genIntr);

        llvm::SmallVector<Value *> newArgs(genIntr->args().begin(), genIntr->args().end());

        // Override first arg (same position for all enabled intrinsics here) with lower type
        newArgs[0] = ZI->getOperand(0);

        // We do it this way, so that module will get proper func declaration of demoted type
        Function *demotedFuncDeclaration =
            GenISAIntrinsic::getDeclaration(I.getModule(), genIntr->getIntrinsicID(), builder.getInt16Ty());
        Value *replacementCall = builder.CreateCall(demotedFuncDeclaration, newArgs);

        I.replaceAllUsesWith(replacementCall);
        I.eraseFromParent();
        genIntr->eraseFromParent();
      }
    }
  }
}

void IGC::CustomSafeOptPass::visitLdptr(llvm::SamplerLoadIntrinsic *inst) {
  if (!IGC_IS_FLAG_ENABLED(UseHDCTypedReadForAllTextures) && !IGC_IS_FLAG_ENABLED(UseHDCTypedReadForAllTypedBuffers)) {
    return;
  }

  // Sampler feedback (GenISA_evaluateSampler) supports GenISA_ldptr and not GenISA_typedread
  llvm::Value *pairedTexture = inst->getPairedTextureValue();
  if (pairedTexture != nullptr && !isa<UndefValue>(pairedTexture)) {
    return;
  }
  // change
  // % 10 = call fast <4 x float> @llvm.genx.GenISA.ldptr.v4f32.p196608v4f32(i32 %_s1.i, i32 %_s14.i, i32 0, i32 0, <4 x
  // float> addrspace(196608)* null, i32 0, i32 0, i32 0), !dbg !123 to % 10 = call fast <4 x float>
  // @llvm.genx.GenISA.typedread.p196608v4f32(<4 x float> addrspace(196608)* null, i32 %_s1.i, i32 %_s14.i, i32 0, i32
  // 0), !dbg !123 when the index comes directly from threadid

  Constant *src1 = dyn_cast<Constant>(inst->getOperand(1));
  Constant *src2 = dyn_cast<Constant>(inst->getOperand(2));
  Constant *src3 = dyn_cast<Constant>(inst->getOperand(3));

  // src2 and src3 has to be zero
  if (!src2 || !src3 || !IGCLLVM::Constant::isNullValue(src2) || !IGCLLVM::Constant::isNullValue(src3)) {
    return;
  }

  // if only doing the opt on buffers, make sure src1 is zero too
  if (!IGC_IS_FLAG_ENABLED(UseHDCTypedReadForAllTextures) && IGC_IS_FLAG_ENABLED(UseHDCTypedReadForAllTypedBuffers)) {
    if (!src1 || !IGCLLVM::Constant::isNullValue(src1))
      return;
  }

  // do the transformation
  llvm::IRBuilder<> builder(inst);
  Module *M = inst->getParent()->getParent()->getParent();

  Function *pLdIntrinsic =
      llvm::GenISAIntrinsic::getDeclaration(M, GenISAIntrinsic::GenISA_typedread, inst->getOperand(4)->getType());

  SmallVector<Value *, 5> ld_FunctionArgList(5);
  ld_FunctionArgList[0] = inst->getTextureValue();
  ld_FunctionArgList[1] = builder.CreateAdd(inst->getOperand(0), inst->getOperand(inst->getTextureIndex() + 1));
  ld_FunctionArgList[2] = builder.CreateAdd(inst->getOperand(1), inst->getOperand(inst->getTextureIndex() + 2));
  ld_FunctionArgList[3] = builder.CreateAdd(inst->getOperand(3), inst->getOperand(inst->getTextureIndex() + 3));
  ld_FunctionArgList[4] = inst->getOperand(2); // lod=zero

  llvm::CallInst *pNewCallInst = builder.CreateCall(pLdIntrinsic, ld_FunctionArgList);

  // as typedread returns float4 by default, bitcast it
  // to int4 if necessary
  // FIXME: is it better to make typedRead return ty a anyvector?
  if (inst->getType() != pNewCallInst->getType()) {
    IGC_ASSERT_MESSAGE(inst->getType()->isVectorTy(), "expect int4 here");
    IGC_ASSERT_MESSAGE(cast<IGCLLVM::FixedVectorType>(inst->getType())->getElementType()->isIntegerTy(32),
                       "expect int4 here");
    IGC_ASSERT_MESSAGE(cast<IGCLLVM::FixedVectorType>(inst->getType())->getNumElements() == 4, "expect int4 here");
    auto bitCastInst = builder.CreateBitCast(pNewCallInst, inst->getType());
    inst->replaceAllUsesWith(bitCastInst);
  } else {
    inst->replaceAllUsesWith(pNewCallInst);
  }
}

void IGC::CustomSafeOptPass::visitLdRawVec(llvm::CallInst *inst) {
  // Try to optimize and remove vector ld raw and change to scalar ld raw

  //%a = call <4 x float> @llvm.genx.GenISA.ldrawvector.indexed.v4f32.p1441792f32(
  //.....float addrspace(1441792) * %243, i32 %offset, i32 4, i1 false), !dbg !216
  //%b = extractelement <4 x float> % 245, i32 0, !dbg !216

  // into

  //%new_offset = add i32 %offset, 0, !dbg !216
  //%b = call float @llvm.genx.GenISA.ldraw.indexed.f32.p1441792f32.i32.i32.i1(
  //.....float addrspace(1441792) * %251, i32 %new_offset, i32 4, i1 false)

  if (inst->hasOneUse()) {
    if (auto EE = dyn_cast<ExtractElementInst>(inst->user_back())) {
      if (auto constIndex = dyn_cast<ConstantInt>(EE->getIndexOperand())) {
        if (EE->getType()->getScalarSizeInBits() < 32 && !constIndex->isZero()) {
          // Do not want to generate any unaligned ldraw instructions
          return;
        }
        llvm::IRBuilder<> builder(inst);

        llvm::SmallVector<llvm::Type *, 2> ovldtypes{
            EE->getType(), // float type
            inst->getOperand(0)->getType(),
        };

        // For new_offset we need to take into acount the index of the Extract
        // and convert it to bytes and add it to the existing offset
        const llvm::DataLayout &dataLayout = inst->getModule()->getDataLayout();
        const uint32_t numBytesPerElement = int_cast<uint32_t>(dataLayout.getTypeAllocSize(EE->getType()));
        auto new_offset = constIndex->getZExtValue() * numBytesPerElement;

        llvm::SmallVector<llvm::Value *, 4> new_args{
            inst->getOperand(0), builder.CreateAdd(inst->getOperand(1), builder.getInt32((unsigned)new_offset)),
            inst->getOperand(2), inst->getOperand(3)};

        Function *pLdraw_indexed_intrinsic =
            llvm::GenISAIntrinsic::getDeclaration(inst->getModule(), GenISAIntrinsic::GenISA_ldraw_indexed, ovldtypes);

        llvm::Value *ldraw_indexed = builder.CreateCall(pLdraw_indexed_intrinsic, new_args, "");
        EE->replaceAllUsesWith(ldraw_indexed);
      }
    } else if (auto SV = dyn_cast<ShuffleVectorInst>(inst->user_back())) {
      // %4 = call i32 @llvm.genx.GenISA.RuntimeValue.i32(i32 0)
      // %u0 = inttoptr i32 %4 to <4 x float> addrspace(2490368)*
      // %16 = shl i32 %13, 1
      // %17 = call <4 x i16> @llvm.genx.GenISA.ldrawvector.indexed.v4i16.p2490368v4f32(<4 x float> addrspace(2490368)*
      // %u0, i32 % 16, i32 2, i1 false) %18 = shufflevector <4 x i16> %17, <4 x i16> undef, <1 x i32> zeroinitializer
      // ====>
      // %15 = shl i32 %12, 1
      // %16 = call <1 x i16> @llvm.genx.GenISA.ldraw.indexed.v1i16.p2490368v4f32(<4 x float> addrspace(2490368) * %u0,
      // i32 % 15, i32 2, i1 false)

      if (SV->getOperand(0) == inst && SV->getShuffleMask().size() == 1 && SV->getShuffleMask().front() == 0) {
        llvm::IRBuilder<> builder(inst);

        llvm::SmallVector<llvm::Type *, 2> ovldtypes{
            SV->getType(),
            inst->getOperand(0)->getType(),
        };

        llvm::SmallVector<llvm::Value *, 4> new_args{inst->getOperand(0), inst->getOperand(1), inst->getOperand(2),
                                                     inst->getOperand(3)};

        Function *pLdraw_indexed_intrinsic =
            llvm::GenISAIntrinsic::getDeclaration(inst->getModule(), GenISAIntrinsic::GenISA_ldraw_indexed, ovldtypes);

        llvm::Value *ldraw_indexed = builder.CreateCall(pLdraw_indexed_intrinsic, new_args, "");

        SV->replaceAllUsesWith(ldraw_indexed);
      }
    }
  }
}

void IGC::CustomSafeOptPass::visitSampleBptr(llvm::SampleIntrinsic *sampleInst) {
  // sampleB with bias_value==0 -> sample
  llvm::ConstantFP *constBias = llvm::dyn_cast<llvm::ConstantFP>(sampleInst->getOperand(0));
  if (constBias && constBias->isZero()) {
    // Copy args skipping bias operand:
    llvm::SmallVector<llvm::Value *, 10> args;
    for (unsigned int i = 1; i < IGCLLVM::getNumArgOperands(sampleInst); i++) {
      args.push_back(sampleInst->getArgOperand(i));
    }

    // Copy overloaded types unchanged:
    llvm::SmallVector<llvm::Type *, 4> overloadedTys;
    overloadedTys.push_back(sampleInst->getCalledFunction()->getReturnType());
    overloadedTys.push_back(sampleInst->getOperand(0)->getType());
    overloadedTys.push_back(sampleInst->getPairedTextureValue()->getType());
    overloadedTys.push_back(sampleInst->getTextureValue()->getType());
    overloadedTys.push_back(sampleInst->getSamplerValue()->getType());

    llvm::Function *sampleIntr = llvm::GenISAIntrinsic::getDeclaration(
        sampleInst->getParent()->getParent()->getParent(), GenISAIntrinsic::GenISA_sampleptr, overloadedTys);

    llvm::Instruction *newSample = llvm::CallInst::Create(sampleIntr, args, "", IGCLLVM::insertPosition(sampleInst));
    newSample->setDebugLoc(sampleInst->getDebugLoc());
    sampleInst->replaceAllUsesWith(newSample);
  }
}

std::optional<bool> CustomSafeOptPass::getSignIfIdentityMatrix(ExtractElementInst &I) {
  auto ExtractType = cast<IGCLLVM::FixedVectorType>(I.getVectorOperandType());
  auto ExtractTypeVecSize = (uint32_t)ExtractType->getNumElements();

  if (!(ExtractTypeVecSize == 20 || ExtractTypeVecSize == 16))
    return std::nullopt;

  Constant *C = dyn_cast<Constant>(I.getVectorOperand());
  if (C == nullptr)
    return std::nullopt;

  bool PositiveSign = true;
  // IsIdentity = true if the extractelement is like this:
  // %189 = extractelement <20 x float>
  //    <float 1.000000e+00, float 0.000000e+00, float 0.000000e+00, float 0.000000e+00,
  //     float 0.000000e+00, float 1.000000e+00, float 0.000000e+00, float 0.000000e+00,
  //     float 0.000000e+00, float 0.000000e+00, float 1.000000e+00, float 0.000000e+00,
  //     float 0.000000e+00, float 0.000000e+00, float 0.000000e+00, float 1.000000e+00,
  //     float 0.000000e+00, float 0.000000e+00, float 0.000000e+00, float 0.000000e+00>, i32 %188

  for (unsigned int i = 0; i < ExtractTypeVecSize; i++) {
    if (i % 5 == 0) {
      ConstantFP *FpC = dyn_cast<ConstantFP>(C->getAggregateElement(i));
      ConstantInt *IntC = dyn_cast<ConstantInt>(C->getAggregateElement(i));
      bool IsPlusMinusOne = false;
      IsPlusMinusOne |= FpC && (FpC->isExactlyValue(1.f) || FpC->isExactlyValue(-1.f));
      IsPlusMinusOne |= IntC && (IntC->isOne() || IntC->isMinusOne());

      if (!IsPlusMinusOne)
        return std::nullopt;
      // we are assuming that the identity matrix does not have mixed values ones
      PositiveSign = !((FpC && FpC->isNegative()) || (IntC && IntC->isNegative()));
    } else if (!IGCLLVM::Constant::isNullValue(C->getAggregateElement(i)))
      return std::nullopt;
  }

  return std::optional<bool>(PositiveSign);
}

void CustomSafeOptPass::dp4WithIdentityMatrix(ExtractElementInst &I) {
  /*
  convert dp4 with identity matrix icb ( ex: "dp4 r[6].x, cb[2][8].xyzw, icb[ r[4].w].xyzw") from
      %189 = shl nuw nsw i32 %188, 2, !dbg !326
      %190 = extractelement <20 x float> <float 1.000000e+00, float 0.000000e+00, float 0.000000e+00, float
  0.000000e+00, float 0.000000e+00, float 1.000000e+00, float 0.000000e+00, float 0.000000e+00, float 0.000000e+00,
  float 0.000000e+00, float 1.000000e+00, float 0.000000e+00, float 0.000000e+00, float 0.000000e+00, float
  0.000000e+00, float 1.000000e+00, float 0.000000e+00, float 0.000000e+00, float 0.000000e+00, float 0.000000e+00>, i32
  %189, !dbg !326 %191 = or i32 %189, 1, !dbg !326 %192 = extractelement <20 x float> <float 1.000000e+00, float
  0.000000e+00, float 0.000000e+00, float 0.000000e+00, float 0.000000e+00, float 1.000000e+00, float 0.000000e+00,
  float 0.000000e+00, float 0.000000e+00, float 0.000000e+00, float 1.000000e+00, float 0.000000e+00, float
  0.000000e+00, float 0.000000e+00, float 0.000000e+00, float 1.000000e+00, float 0.000000e+00, float 0.000000e+00,
  float 0.000000e+00, float 0.000000e+00>, i32 %191, !dbg !326 %193 = or i32 %189, 2, !dbg !326 %194 = extractelement
  <20 x float> <float 1.000000e+00, float 0.000000e+00, float 0.000000e+00, float 0.000000e+00, float 0.000000e+00,
  float 1.000000e+00, float 0.000000e+00, float 0.000000e+00, float 0.000000e+00, float 0.000000e+00,
  float 1.000000e+00, float 0.000000e+00, float 0.000000e+00, float 0.000000e+00, float 0.000000e+00,
  float 1.000000e+00, float 0.000000e+00, float 0.000000e+00, float 0.000000e+00, float 0.000000e+00>, i32 %193, !dbg
  !326 %195 = or i32 %189, 3, !dbg !326 %196 = extractelement <20 x float> <float 1.000000e+00, float 0.000000e+00,
  float 0.000000e+00, float 0.000000e+00, float 0.000000e+00, float 1.000000e+00, float 0.000000e+00, float
  0.000000e+00, float 0.000000e+00, float 0.000000e+00, float 1.000000e+00, float 0.000000e+00, float 0.000000e+00,
  float 0.000000e+00, float 0.000000e+00, float 1.000000e+00, float 0.000000e+00, float 0.000000e+00, float
  0.000000e+00, float 0.000000e+00>, i32 %195, !dbg !326 %s01_s.chan0141 = fmul fast float %181, %190, !dbg !326 %197 =
  fmul fast float %182, %192, !dbg !326 %198 = fadd fast float %197, %s01_s.chan0141, !dbg !326 %199 = fmul fast float
  %183, %194, !dbg !326 %200 = fadd fast float %199, %198, !dbg !326 %201 = fmul fast float %184, %196, !dbg !326 %202 =
  fadd fast float %201, %200, !dbg !326 to %533 = icmp eq i32 %532, 0, !dbg !434 %534 = icmp eq i32 %532, 1, !dbg !434
      %535 = icmp eq i32 %532, 2, !dbg !434
      %536 = icmp eq i32 %532, 3, !dbg !434
      %537 = select i1 %533, float %525, float 0.000000e+00, !dbg !434
      %538 = select i1 %534, float %526, float %537, !dbg !434
      %539 = select i1 %535, float %527, float %538, !dbg !434
      %540 = select i1 %536, float %528, float %539, !dbg !434
  */

  // check %190 = extractelement <20 x float> <float 1.000000e+00, float 0.000000e+00, float 0.000000e+00, float
  // 0.000000e+00 ...
  auto IsPositive = getSignIfIdentityMatrix(I);
  if (!I.hasOneUse() || !IsPositive.has_value())
    return;

  Instruction *offset[4] = {nullptr, nullptr, nullptr, nullptr};
  ExtractElementInst *eeInst[4] = {&I, nullptr, nullptr, nullptr};

  // check %189 = shl nuw nsw i32 %188, 2, !dbg !326
  // put it in offset[0]
  offset[0] = dyn_cast<BinaryOperator>(I.getOperand(1));
  if (!offset[0] || offset[0]->getOpcode() != Instruction::Shl || !offset[0]->hasNoUnsignedWrap() ||
      offset[0]->getOperand(1) != ConstantInt::get(offset[0]->getOperand(1)->getType(), 2)) {
    return;
  }

  // check %191 = or i32 %189, 1, !dbg !326
  //       %193 = or i32 % 189, 2, !dbg !326
  //       %195 = or i32 % 189, 3, !dbg !326
  // put them in offset[1], offset[2], offset[3]
  for (auto iter = offset[0]->user_begin(); iter != offset[0]->user_end(); iter++) {
    // skip checking for the %190 = extractelement <20 x float> <float 1.000000e+00, ....
    if (*iter == &I)
      continue;

    if (BinaryOperator *orInst = dyn_cast<BinaryOperator>(*iter)) {
      if (orInst->getOpcode() == BinaryOperator::Or && orInst->hasOneUse()) {
        if (ConstantInt *orSrc1 = dyn_cast<ConstantInt>(orInst->getOperand(1))) {
          if (orSrc1->getZExtValue() < 4) {
            offset[orSrc1->getZExtValue()] = orInst;
          }
        }
      }
    }
  }

  for (int i = 0; i < 4; i++) {
    if (offset[i] == nullptr)
      return;
  }

  // check %192 = extractelement <20 x float> ...
  //       %194 = extractelement <20 x float> ...
  //       %196 = extractelement <20 x float> ...
  // put them in eeInst[i]
  for (int i = 1; i < 4; i++) {
    eeInst[i] = dyn_cast<ExtractElementInst>(*offset[i]->user_begin());
    if (!eeInst[i] || !getSignIfIdentityMatrix(*eeInst[i]).has_value()) {
      return;
    }
  }

  // check dp4 and put them in mulI[] and addI[]
  Instruction *mulI[4] = {nullptr, nullptr, nullptr, nullptr};
  auto isCorrectMulInst = [](Instruction *I) {
    return I->getOpcode() == Instruction::Mul || (I->getOpcode() == Instruction::FMul && I->isFast());
  };

  for (int i = 0; i < 4; i++) {
    mulI[i] = dyn_cast<Instruction>(*eeInst[i]->user_begin());
    if (mulI[i] == nullptr || !mulI[i]->hasOneUse() || !isCorrectMulInst(mulI[i])) {
      return;
    }
  }

  int inputInSrcIndex = 0;
  if (mulI[0]->getOperand(0) == eeInst[0])
    inputInSrcIndex = 1;

  // the 1st and 2nd mul are the srcs for add
  if (*mulI[0]->user_begin() != *mulI[1]->user_begin()) {
    return;
  }
  Instruction *addI[3] = {nullptr, nullptr, nullptr};
  addI[0] = dyn_cast<Instruction>(*mulI[0]->user_begin());
  addI[1] = dyn_cast<Instruction>(*mulI[2]->user_begin());
  addI[2] = dyn_cast<Instruction>(*mulI[3]->user_begin());

  auto isAddInst = [](Instruction *I) {
    return (I->getOpcode() == Instruction::Add || I->getOpcode() == Instruction::FAdd);
  };

  if (addI[0] == nullptr || addI[1] == nullptr || addI[2] == nullptr || !isAddInst(addI[0]) || !isAddInst(addI[1]) ||
      !isAddInst(addI[2]) || !addI[0]->hasOneUse() || !addI[1]->hasOneUse() ||
      *addI[0]->user_begin() != *mulI[2]->user_begin() || *addI[1]->user_begin() != *mulI[3]->user_begin()) {
    return;
  }

  // start the conversion
  IRBuilder<> builder(addI[2]);

  Value *cond0 = builder.CreateICmp(ICmpInst::ICMP_EQ, offset[0]->getOperand(0),
                                    ConstantInt::get(offset[0]->getOperand(0)->getType(), 0));
  Value *cond1 = builder.CreateICmp(ICmpInst::ICMP_EQ, offset[0]->getOperand(0),
                                    ConstantInt::get(offset[0]->getOperand(0)->getType(), 1));
  Value *cond2 = builder.CreateICmp(ICmpInst::ICMP_EQ, offset[0]->getOperand(0),
                                    ConstantInt::get(offset[0]->getOperand(0)->getType(), 2));
  Value *cond3 = builder.CreateICmp(ICmpInst::ICMP_EQ, offset[0]->getOperand(0),
                                    ConstantInt::get(offset[0]->getOperand(0)->getType(), 3));

  Value *zero = Constant::getNullValue(I.getType());
  Value *sel0 = builder.CreateSelect(cond0, mulI[0]->getOperand(inputInSrcIndex), zero);
  Value *sel1 = builder.CreateSelect(cond1, mulI[1]->getOperand(inputInSrcIndex), sel0);
  Value *sel2 = builder.CreateSelect(cond2, mulI[2]->getOperand(inputInSrcIndex), sel1);
  Value *sel3 = builder.CreateSelect(cond3, mulI[3]->getOperand(inputInSrcIndex), sel2);

  if (I.getType()->isFloatingPointTy()) {
    cast<Instruction>(sel0)->copyFastMathFlags(mulI[3]);
    cast<Instruction>(sel1)->copyFastMathFlags(mulI[3]);
    cast<Instruction>(sel2)->copyFastMathFlags(mulI[3]);
    cast<Instruction>(sel3)->copyFastMathFlags(mulI[3]);
  }

  if (IsPositive.value()) {
    addI[2]->replaceAllUsesWith(sel3);
    return;
  }

  if (I.getType()->isFloatingPointTy())
    addI[2]->replaceAllUsesWith(builder.CreateFNeg(sel3));
  else
    addI[2]->replaceAllUsesWith(builder.CreateNeg(sel3));
}

// Check if a new vector is constructed, and if so, replace operand in first insert to undef. This optimization is
// similar to LLVM instcombine pass (InstCombinerImpl::SimplifyDemandedVectorElts). LLVM optimization is limited to
// short vectors, where IGC must support larger vectors (16, 32 elements).
void CustomSafeOptPass::visitInsertElementInst(llvm::InsertElementInst &I) {
  using namespace llvm::PatternMatch;

  auto *VType = dyn_cast<IGCLLVM::FixedVectorType>(I.getType());
  if (!VType)
    return;

  auto VWidth = VType->getNumElements();
  auto ElSize = VType->getElementType()->getPrimitiveSizeInBits();

  // Optimize only vectors typical for DPAS src.
  bool ValidVector = iSTD::IsPowerOfTwo(VWidth) &&
                     ((ElSize == 8 && VWidth <= 32) || (ElSize == 16 && VWidth <= 16) || (ElSize == 32 && VWidth <= 8));
  if (!ValidVector)
    return;

  // Pattern is matched bottom-up, starting from last IE in chain. Instructions are visited top-down, exit early if this
  // is not the last IE in chain.
  if (I.hasOneUse() && isa<InsertElementInst>(I.use_begin()->getUser()))
    return;

  Instruction *CurrentInst = &I, *NextInst = nullptr;
  uint64_t Index = 0;
  APInt VisitedMask(APInt::getZero(VWidth));

  while (true) {

    if (!match(CurrentInst, m_InsertElt(m_Instruction(NextInst), m_Value(), m_ConstantInt(Index))) || Index >= VWidth)
      return;

    VisitedMask.setBit(Index);

    if (NextInst->hasOneUse() && NextInst->getOpcode() == Instruction::InsertElement) {
      CurrentInst = NextInst;
    } else {
      if (VisitedMask.isAllOnes()) {
        // All elements are inserted, so input vector is fully overwritten.
        CurrentInst->setOperand(0, PoisonValue::get(VType));
      }
      return;
    }
  }
}

void CustomSafeOptPass::visitExtractElementInst(ExtractElementInst &I) {
  // convert:
  // %1 = lshr i32 %0, 16,
  // %2 = bitcast i32 %1 to <2 x half>
  // %3 = extractelement <2 x half> %2, i32 0
  // to ->
  // %2 = bitcast i32 %0 to <2 x half>
  // %3 = extractelement <2 x half> %2, i32 1
  BitCastInst *bitCast = dyn_cast<BitCastInst>(I.getVectorOperand());
  ConstantInt *cstIndex = dyn_cast<ConstantInt>(I.getIndexOperand());
  if (bitCast && cstIndex) {
    // skip intermediate bitcast
    while (isa<BitCastInst>(bitCast->getOperand(0))) {
      bitCast = cast<BitCastInst>(bitCast->getOperand(0));
    }
    if (BinaryOperator *binOp = dyn_cast<BinaryOperator>(bitCast->getOperand(0))) {
      unsigned int bitShift = 0;
      bool rightShift = false;
      if (binOp->getOpcode() == Instruction::LShr) {
        if (ConstantInt *cstShift = dyn_cast<ConstantInt>(binOp->getOperand(1))) {
          bitShift = (unsigned int)cstShift->getZExtValue();
          rightShift = true;
        }
      } else if (binOp->getOpcode() == Instruction::Shl) {
        if (ConstantInt *cstShift = dyn_cast<ConstantInt>(binOp->getOperand(1))) {
          bitShift = (unsigned int)cstShift->getZExtValue();
        }
      }
      if (bitShift != 0) {
        Type *vecType = I.getVectorOperand()->getType();
        unsigned int eltSize = (unsigned int)cast<VectorType>(vecType)->getElementType()->getPrimitiveSizeInBits();
        if (bitShift % eltSize == 0) {
          int elOffset = (int)(bitShift / eltSize);
          elOffset = rightShift ? elOffset : -elOffset;
          unsigned int newIndex = (unsigned int)((int)cstIndex->getZExtValue() + elOffset);
          if (newIndex < cast<IGCLLVM::FixedVectorType>(vecType)->getNumElements()) {
            IRBuilder<> builder(&I);
            Value *newBitCast = builder.CreateBitCast(binOp->getOperand(0), vecType);
            Value *newScalar = builder.CreateExtractElement(newBitCast, newIndex);
            I.replaceAllUsesWith(newScalar);
            I.eraseFromParent();
            return;
          }
        }
      }
    }
  }

  dp4WithIdentityMatrix(I);
}

////////////////////////////////////////////////////////////////////////////////
IGC_INITIALIZE_PASS_BEGIN(TrivialUnnecessaryTGMFenceElimination, "TrivialUnnecessaryTGMFenceElimination",
                          "TrivialUnnecessaryTGMFenceElimination", false, false)
IGC_INITIALIZE_PASS_END(TrivialUnnecessaryTGMFenceElimination, "TrivialUnnecessaryTGMFenceElimination",
                        "TrivialUnnecessaryTGMFenceElimination", false, false)

char TrivialUnnecessaryTGMFenceElimination::ID = 0;

TrivialUnnecessaryTGMFenceElimination::TrivialUnnecessaryTGMFenceElimination() : FunctionPass(ID) {
  initializeTrivialUnnecessaryTGMFenceEliminationPass(*PassRegistry::getPassRegistry());
}

static inline bool IsTypedReadOperation(const Instruction *pInst) {
  const GenIntrinsicInst *pIntr = dyn_cast<GenIntrinsicInst>(pInst);

  if (pIntr && (pIntr->isGenIntrinsic(GenISAIntrinsic::GenISA_typedread) ||
                pIntr->isGenIntrinsic(GenISAIntrinsic::GenISA_typedreadMS))) {
    return true;
  }
  return false;
}

static inline bool IsTypedWriteOperation(const Instruction *pInst) {
  const GenIntrinsicInst *pIntr = dyn_cast<GenIntrinsicInst>(pInst);

  if (pIntr && (pIntr->isGenIntrinsic(GenISAIntrinsic::GenISA_typedwrite) ||
                pIntr->isGenIntrinsic(GenISAIntrinsic::GenISA_typedwriteMS))) {
    return true;
  }
  return false;
}

static inline bool IsLscTGMFenceOperation(const Instruction *pInst) {
  const GenIntrinsicInst *pIntr = dyn_cast<GenIntrinsicInst>(pInst);
  if (pIntr && pIntr->isGenIntrinsic(GenISAIntrinsic::GenISA_LSCFence)) {
    LSC_SFID lscMem = getImmValueEnum<LSC_SFID>(pInst->getOperand(0));
    if (lscMem == LSC_TGM)
      return true;
  }
  return false;
}
// Looks for TGM writes and removes the Fence instruction if there is no TGM read
bool TrivialUnnecessaryTGMFenceElimination::runOnFunction(Function &F) {
  bool change = false;
  bool foundTypedWrite = false;
  std::vector<Instruction *> removeFence;

  for (llvm::BasicBlock &bb : F) {
    for (llvm::Instruction &inst : bb) {
      if (IsTypedWriteOperation(&inst)) {
        foundTypedWrite = true;
      } else if (foundTypedWrite && IsLscTGMFenceOperation(&inst)) {
        removeFence.push_back(&inst);
        foundTypedWrite = false;
      } else if (IsTypedReadOperation(&inst)) {
        removeFence.clear();
        // Since the Basic Blocks may not be in order, skip removing
        // TGM Fences if there's even one typed read in a function
        return change;
      }
    }
  }
  for (Instruction *Inst : removeFence) {
    if (Inst->use_empty()) {
      Inst->eraseFromParent();
      change = true;
    }
  }
  return change;
}

////////////////////////////////////////////////////////////////////////////////
// Register pass to igc-opt
#define PASS_FLAG2 "igc-gen-specific-pattern"
#define PASS_DESCRIPTION2 "LastPatternMatch Pass"
#define PASS_CFG_ONLY2 false
#define PASS_ANALYSIS2 false
IGC_INITIALIZE_PASS_BEGIN(GenSpecificPattern, PASS_FLAG2, PASS_DESCRIPTION2, PASS_CFG_ONLY2, PASS_ANALYSIS2)
IGC_INITIALIZE_PASS_END(GenSpecificPattern, PASS_FLAG2, PASS_DESCRIPTION2, PASS_CFG_ONLY2, PASS_ANALYSIS2)

char GenSpecificPattern::ID = 0;

// m_Add is able to match add and equivalent sub instructions.
// This predicate is useful for patterns where only add should be matched:
bool isActualAddInstr(const Instruction *inst) { return inst && inst->getOpcode() == Instruction::Add; }

GenSpecificPattern::GenSpecificPattern() : FunctionPass(ID) {
  initializeGenSpecificPatternPass(*PassRegistry::getPassRegistry());
}

bool GenSpecificPattern::runOnFunction(Function &F) {
  // TODO: Consider a worklist-based backwards iteration instead for this
  // pass.
  // In its current form, we struggle with replacing any of the visited
  // instruction's users, which limits the depth of an instruction chain
  // that we may want to rebuild.
  visit(F);
  return true;
}

// Lower SDiv to better code sequence if possible
void GenSpecificPattern::visitSDiv(llvm::BinaryOperator &I) {
  if (ConstantInt *divisor = dyn_cast<ConstantInt>(I.getOperand(1))) {
    // signed division of power of 2 can be transformed to asr
    // For negative values we need to make sure we round correctly
    int log2Div = divisor->getValue().exactLogBase2();
    if (log2Div > 0) {
      unsigned int intWidth = divisor->getBitWidth();
      IRBuilder<> builder(&I);
      Value *signedBitOnly = I.getOperand(0);
      if (log2Div == intWidth - 1) {
        // Divisor is INT_MIN: result is 1 if dividend == INT_MIN else 0.
        Value *isMin = builder.CreateICmpEQ(signedBitOnly, divisor);
        Value *newValue = builder.CreateZExt(isMin, signedBitOnly->getType());
        I.replaceAllUsesWith(newValue);
        I.eraseFromParent();
        return;
      }
      if (log2Div > 1) {
        signedBitOnly = builder.CreateAShr(signedBitOnly, builder.getIntN(intWidth, intWidth - 1));
      }
      Value *offset = builder.CreateLShr(signedBitOnly, builder.getIntN(intWidth, intWidth - log2Div));
      Value *offsetedValue = builder.CreateAdd(I.getOperand(0), offset);
      Value *newValue = builder.CreateAShr(offsetedValue, builder.getIntN(intWidth, log2Div));
      I.replaceAllUsesWith(newValue);
      I.eraseFromParent();
    }
  }
}

// Replace: 'mul i64 %x, 2^n'
// with:    'shl i64 %x, n'
// We can handle -2^n multiplier similarly by negating the shl
void GenSpecificPattern::visitMul(llvm::BinaryOperator &I) {
  Value *ValOp = nullptr;
  const APInt *ConstOp = nullptr;
  using namespace llvm::PatternMatch;
  if (!match(&I, m_c_Mul(m_Value(ValOp), m_APInt(ConstOp))))
    return;

  // Skip the optimization for mul(x, {1; -1}) - in most cases, such
  // instances are generated within i64 emulation sequences, and the emitter
  // is geared toward such patterns.
  if (ConstOp->isOne() || ConstOp->isAllOnes())
    return;

  const bool HasNUW = I.hasNoUnsignedWrap();
  const bool HasNSW = I.hasNoSignedWrap();
  IGCLLVM::IRBuilder<> builder(&I);
  // 2^n case
  if (ConstOp->isPowerOf2()) {
    // Multiplies by sign bit (INT_MIN) overflows the shift, so we cant copy the NSW flag
    Value *Shl = builder.CreateShl(ValOp, (uint64_t)ConstOp->exactLogBase2(), "",
                                   /*bool NUW=*/HasNUW, /*bool NSW=*/HasNSW && !ConstOp->isNegative());
    I.replaceAllUsesWith(Shl);
    I.eraseFromParent();
    return;
  }

  // -2^n case - legality checks
  if (!ConstOp->isNegatedPowerOf2())
    return;
  // Keep the multiply when it carries unsigned overflow information.
  if (HasNUW)
    return;

  // A defined product can be INT_MIN, so both the shift and its negation may wrap.
  Value *Shl = builder.CreateShl(ValOp, ConstOp->abs().exactLogBase2());
  Value *Neg = builder.CreateNeg(Shl);
  I.replaceAllUsesWith(Neg);
  I.eraseFromParent();

  // Go a little further and make sure to merge the shift result's negation
  // with any subsequent adds:
  //   '%shift = shl i64 %x, n'
  //   '%res' = sub %var, %shift
  // preventing the additional negation in between the shift and `var`
  // addition.
  //
  // TODO: Consider also folding sdiv/srem uses with a constant operand by
  // negating said operand and using the 'shl' result directly. No reason to
  // consider 'mul's though - in case of matching overflow flags, we'd expect
  // these to be constant-folded with the original 'mul' earlier in the
  // pipeline.
  //
  // TODO: Consider re-using an LLVM routine of some sort for this
  // optimization. That said, on LLVM 14, llvm::SimplifyBinOp() and
  // higher-level IRBuilder<InstSimplifyFolder>::CreateAdd()/CreateBinOp()
  // replacements fail to work out of the box.
  // Alternatively, move this logic to add/sub visitors once the whole
  // GenSpecificPattern iteration logic allows for deferred instructions.
  for (User *UI : Neg->users()) {
    Value *Addend = nullptr;
    if (!match(UI, m_c_Add(m_Specific(Neg), m_Value(Addend))))
      continue;
    // Propagate the 'shl' <- 'sub' results instead. No way to erase the
    // original adds within this pass just yet, as we'd invalidate the
    // ongoing InstVisitor iteration, however subsequent DCE instances will
    // handle the orphaned instructions anyway.
    auto *AddI = cast<Instruction>(UI);

    builder.SetInsertPoint(AddI);
    // Adding -Shl and subtracting Shl have different overflow conditions.
    Value *Sub = builder.CreateSub(Addend, Shl);
    AddI->replaceAllUsesWith(Sub);
  }
}

/*
Optimizes bit reversing pattern:

%and = shl i32 %0, 1
%shl = and i32 %and, 0xAAAAAAAA
%and2 = lshr i32 %0, 1
%shr = and i32 %and2, 0x55555555
%or = or i32 %shl, %shr
%and3 = shl i32 %or, 2
%shl4 = and i32 %and3, 0xCCCCCCCC
%and5 = lshr i32 %or, 2
%shr6 = and i32 %and5, 0x33333333
%or7 = or i32 %shl4, %shr6
%and8 = shl i32 %or7, 4
%shl9 = and i32 %and8, 0xF0F0F0F0
%and10 = lshr i32 %or7, 4
%shr11 = and i32 %and10, 0x0F0F0F0F
%or12 = or i32 %shl9, %shr11
%and13 = shl i32 %or12, 8
%shl14 = and i32 %and13, 0xFF00FF00
%and15 = lshr i32 %or12, 8
%shr16 = and i32 %and15, 0x00FF00FF
%or17 = or i32 %shl14, %shr16
%shl19 = shl i32 %or17, 16
%shr21 = lshr i32 %or17, 16
%or22 = or i32 %shl19, %shr21

into:

%or22 = call i32 @llvm.genx.GenISA.bfrev.i32(i32 %0)

And similarly for patterns reversing 16 and 64 bit type values.
*/
template <typename MaskType> void CustomSafeOptPass::matchReverse(BinaryOperator &I) {
  using namespace llvm::PatternMatch;
  IGC_ASSERT(I.getType()->isIntegerTy());
  Value *nextOrShl = nullptr, *nextOrShr = nullptr;
  uint64_t currentShiftShl = 0, currentShiftShr = 0;
  uint64_t currentMaskShl = 0, currentMaskShr = 0;
  auto patternBfrevFirst = m_Or(m_Shl(m_Value(nextOrShl), m_ConstantInt(currentShiftShl)),
                                m_LShr(m_Value(nextOrShr), m_ConstantInt(currentShiftShr)));

  auto patternBfrev =
      m_Or(m_And(m_Shl(m_Value(nextOrShl), m_ConstantInt(currentShiftShl)), m_ConstantInt(currentMaskShl)),
           m_And(m_LShr(m_Value(nextOrShr), m_ConstantInt(currentShiftShr)), m_ConstantInt(currentMaskShr)));

  unsigned int bitWidth = std::numeric_limits<MaskType>::digits;
  IGC_ASSERT(bitWidth == 16 || bitWidth == 32 || bitWidth == 64);

  unsigned int currentShift = bitWidth / 2;
  // First mask is a value with all upper half bits present.
  MaskType mask = std::numeric_limits<MaskType>::max() << currentShift;

  bool isBfrevMatchFound = false;
  nextOrShl = &I;
  if (match(nextOrShl, patternBfrevFirst) && nextOrShl == nextOrShr && currentShiftShl == currentShift &&
      currentShiftShr == currentShift) {
    // NextOrShl is assigned to next one by match().
    currentShift /= 2;
    // Constructing next mask to match.
    mask ^= mask >> currentShift;
  }

  while (currentShift > 0) {
    if (match(nextOrShl, patternBfrev) && nextOrShl == nextOrShr && currentShiftShl == currentShift &&
        currentShiftShr == currentShift && currentMaskShl == mask && currentMaskShr == (MaskType)~mask) {
      // NextOrShl is assigned to next one by match().
      if (currentShift == 1) {
        isBfrevMatchFound = true;
        break;
      }

      currentShift /= 2;
      // Constructing next mask to match.
      mask ^= mask >> currentShift;
    } else {
      break;
    }
  }

  if (isBfrevMatchFound) {
    llvm::IRBuilder<> builder(&I);
    Function *bfrevFunc = GenISAIntrinsic::getDeclaration(I.getParent()->getParent()->getParent(),
                                                          GenISAIntrinsic::GenISA_bfrev, builder.getInt32Ty());
    if (bitWidth == 16) {
      Value *zext = builder.CreateZExt(nextOrShl, builder.getInt32Ty());
      Value *bfrev = builder.CreateCall(bfrevFunc, zext);
      Value *lshr = builder.CreateLShr(bfrev, 16);
      Value *trunc = builder.CreateTrunc(lshr, I.getType());
      I.replaceAllUsesWith(trunc);
    } else if (bitWidth == 32) {
      Value *bfrev = builder.CreateCall(bfrevFunc, nextOrShl);
      I.replaceAllUsesWith(bfrev);
    } else { // bitWidth == 64
      Value *int32Source = builder.CreateBitCast(nextOrShl, IGCLLVM::FixedVectorType::get(builder.getInt32Ty(), 2));
      Value *extractElement0 = builder.CreateExtractElement(int32Source, builder.getInt32(0));
      Value *extractElement1 = builder.CreateExtractElement(int32Source, builder.getInt32(1));
      Value *bfrevLow = builder.CreateCall(bfrevFunc, extractElement0);
      Value *bfrevHigh = builder.CreateCall(bfrevFunc, extractElement1);
      Value *bfrev64Result = llvm::UndefValue::get(int32Source->getType());
      bfrev64Result = builder.CreateInsertElement(bfrev64Result, bfrevHigh, builder.getInt32(0));
      bfrev64Result = builder.CreateInsertElement(bfrev64Result, bfrevLow, builder.getInt32(1));
      Value *bfrevBitcast = builder.CreateBitCast(bfrev64Result, I.getType());
      I.replaceAllUsesWith(bfrevBitcast);
    }
  }
}

/* Transforms pattern1 or pattern2 to a bitcast,extract,insert,insert,bitcast

    From:
        %5 = zext i32 %a to i64 <--- optional
        %6 = shl i64 %5, 32
        or
        %6 = and i64 %5, 0xFFFFFFFF00000000
    To:
        %BC = bitcast i64 %5 to <2 x i32> <---- not needed when %5 is zext
        %6 = extractelement <2 x i32> %BC, i32 0/1 <---- not needed when %5 is zext
        %7 = insertelement <2 x i32> %vec, i32 0, i32 0
        %8 = insertelement <2 x i32> %vec, %6, i32 1
        %9 = bitcast <2 x i32> %8 to i64
 */
void GenSpecificPattern::createBitcastExtractInsertPattern(BinaryOperator &I, Value *OpLow, Value *OpHi,
                                                           unsigned extractNum1, unsigned extractNum2) {
  if (IGC_IS_FLAG_DISABLED(EnableBitcastExtractInsertPattern)) {
    return;
  }

  llvm::IRBuilder<> builder(&I);
  auto vec2 = IGCLLVM::FixedVectorType::get(builder.getInt32Ty(), 2);
  Value *vec = UndefValue::get(vec2);
  Value *elemLow = nullptr;
  Value *elemHi = nullptr;

  auto zeroextorNot = [&](Value *Op, unsigned num) {
    Value *elem = nullptr;
    if (auto ZextInst = dyn_cast<ZExtInst>(Op)) {
      if (ZextInst->getDestTy() == builder.getInt64Ty() && ZextInst->getSrcTy() == builder.getInt32Ty()) {
        elem = ZextInst->getOperand(0);
      }
    } else if (auto IEIInst = dyn_cast<InsertElementInst>(Op)) {
      auto opType = IEIInst->getType();
      if (opType->isVectorTy() && cast<VectorType>(opType)->getElementType()->isIntegerTy(32) &&
          cast<IGCLLVM::FixedVectorType>(opType)->getNumElements() == 2) {
        elem = IEIInst->getOperand(1);
      }
    } else {
      Value *BC = builder.CreateBitCast(Op, vec2);
      elem = builder.CreateExtractElement(BC, builder.getInt32(num));
    }
    return elem;
  };

  elemLow = (OpLow == nullptr) ? builder.getInt32(0) : zeroextorNot(OpLow, extractNum1);
  elemHi = (OpHi == nullptr) ? builder.getInt32(0) : zeroextorNot(OpHi, extractNum2);

  if (elemHi == nullptr || elemLow == nullptr)
    return;

  vec = builder.CreateInsertElement(vec, elemLow, builder.getInt32(0));
  vec = builder.CreateInsertElement(vec, elemHi, builder.getInt32(1));
  vec = builder.CreateBitCast(vec, builder.getInt64Ty());
  I.replaceAllUsesWith(vec);
  I.eraseFromParent();
}

void GenSpecificPattern::createAddcIntrinsicPattern(Instruction &ZEI, Value *val1, Value *val2, Value *val3,
                                                    Instruction &addInst) {
  IRBuilder<> Builder(&addInst);

  SmallVector<Value *, 2> packed_res_params;
  packed_res_params.push_back(val1);
  packed_res_params.push_back(val2);
  Type *types[] = {IGCLLVM::FixedVectorType::get(val3->getType(), 2), val3->getType()};
  Function *addcIntrinsic =
      llvm::GenISAIntrinsic::getDeclaration(ZEI.getModule(), GenISAIntrinsic::GenISA_uaddc, types);
  Value *newVal = Builder.CreateCall(addcIntrinsic, packed_res_params);
  CallInst *packed_res_call = cast<CallInst>(newVal);

  Value *result = Builder.CreateExtractElement(packed_res_call, Builder.getInt32(0));
  Value *carryFlag = Builder.CreateExtractElement(packed_res_call, Builder.getInt32(1));

  ZEI.replaceAllUsesWith(carryFlag);
  addInst.replaceAllUsesWith(result);
}

// Matches lane Lane of i64 %src narrowed to T's type, with lanes as wide as Bits:
//   trunc(lshr/ashr(%src, Bits * Lane)) to iBits, trunc(%src) to iBits for lane 0,
//   or trunc(lshr/ashr(%src, 64 - Bits)) to a wider type for the top lane (IsSigned for ashr).
static bool matchI64LaneExtract(TruncInst &T, unsigned Bits, Value *&Src, unsigned &Lane, bool &IsSigned) {
  using namespace llvm::PatternMatch;
  unsigned DstBits = T.getType()->getScalarSizeInBits();
  if (T.getType()->isVectorTy() || !T.getSrcTy()->isIntegerTy(64) || DstBits < Bits)
    return false;
  Value *X = nullptr;
  uint64_t Shift = 0;
  IsSigned = match(T.getOperand(0), m_AShr(m_Value(X), m_ConstantInt(Shift)));
  if (IsSigned || match(T.getOperand(0), m_LShr(m_Value(X), m_ConstantInt(Shift)))) {
    // A result wider than a lane is a single lane only at the top, where the shift fills the rest with sign/zero.
    if (Shift % Bits != 0 || Shift >= 64 || (DstBits > Bits && Shift != 64 - Bits))
      return false;
    Src = X;
    Lane = (unsigned)(Shift / Bits);
  } else {
    // An unshifted trunc to a wider type also keeps bits of lane 1.
    if (DstBits != Bits)
      return false;
    Src = T.getOperand(0);
    Lane = 0;
  }
  // Constant sources are left to constant folding.
  return !isa<Constant>(Src);
}

// True if Src has a lane extract other than a plain low-lane trunc.
static bool hasShiftedI64LaneExtract(Value *Src, unsigned Bits, Type *VecTy) {
  for (User *U : Src->users()) {
    // An existing vector view means other lanes were already rewritten.
    if (isa<BitCastInst>(U) && U->getType() == VecTy)
      return true;
    if (!isa<LShrOperator>(U) && !isa<AShrOperator>(U))
      continue;
    for (User *ShrUser : U->users()) {
      Value *LaneSrc = nullptr;
      unsigned Lane = 0;
      bool IsSigned = false;
      auto *T = dyn_cast<TruncInst>(ShrUser);
      if (T && matchI64LaneExtract(*T, Bits, LaneSrc, Lane, IsSigned) && LaneSrc == Src)
        return true;
    }
  }
  return false;
}

// True if Src is already split into Bits-wide lanes by something other than Exclude.
static bool hasNarrowI64LaneExtract(Value *Src, unsigned Bits, Type *VecTy, TruncInst *Exclude) {
  auto isNarrow = [&](User *U) {
    Value *LaneSrc = nullptr;
    unsigned Lane = 0;
    bool IsSigned = false;
    auto *T = dyn_cast<TruncInst>(U);
    // Only the top lane can be widened, so a widened extract here reads the same lane as Exclude.
    return T && T != Exclude && T->getType()->getScalarSizeInBits() == Bits &&
           matchI64LaneExtract(*T, Bits, LaneSrc, Lane, IsSigned) && LaneSrc == Src;
  };
  for (User *U : Src->users()) {
    if ((isa<BitCastInst>(U) && U->getType() == VecTy) || isNarrow(U))
      return true;
    if ((isa<LShrOperator>(U) || isa<AShrOperator>(U)) && llvm::any_of(U->users(), isNarrow))
      return true;
  }
  return false;
}

// True if every use of Src is a lane extract, so nothing needs Src as an i64.
static bool onlyI64LaneExtractUsers(Value *Src, unsigned Bits) {
  auto isLaneExtract = [&](User *U) {
    Value *LaneSrc = nullptr;
    unsigned Lane = 0;
    bool IsSigned = false;
    auto *T = dyn_cast<TruncInst>(U);
    return T && matchI64LaneExtract(*T, Bits, LaneSrc, Lane, IsSigned) && LaneSrc == Src;
  };
  for (User *U : Src->users()) {
    if (isLaneExtract(U))
      continue;
    if ((!isa<LShrOperator>(U) && !isa<AShrOperator>(U)) || !llvm::all_of(U->users(), isLaneExtract))
      return false;
  }
  return true;
}

// A lone low-lane trunc is already a single move, and a lone widened top lane is cheap via the <2 x i32>
// pattern in visitTruncInst; rewrite them only next to other lane extracts (narrow ones for the top lane).
static bool isI64LaneExtractProfitable(TruncInst &I, Value *Src, unsigned Bits, unsigned Lane, Type *VecTy) {
  if (I.getType()->getScalarSizeInBits() > Bits)
    return hasNarrowI64LaneExtract(Src, Bits, VecTy, &I);
  return Lane != 0 || hasShiftedI64LaneExtract(Src, Bits, VecTy);
}

// Returns Src as VecTy. A simple load used only for its lanes becomes a vector load: it is emitted as a
// dword-layout message (d32x2) instead of d64, so even byte lanes get a legal region stride.
static Value *getI64LaneVector(Value *Src, unsigned Bits, Type *VecTy, Instruction &InsertPt) {
  auto *LI = dyn_cast<LoadInst>(Src);
  // Volatile/atomic loads must keep their access type.
  if (!LI || !LI->isSimple() || !onlyI64LaneExtractUsers(LI, Bits))
    return IRBuilder<>(&InsertPt).CreateBitCast(Src, VecTy);
  IRBuilder<> LB(LI);
  Value *Ptr =
      LB.CreateBitCast(LI->getPointerOperand(), IGCLLVM::PointerType::get(VecTy, LI->getPointerAddressSpace()));
  LoadInst *NewLI = IGC::cloneLoad(LI, VecTy, Ptr);
  NewLI->takeName(LI);
  // !range describes the i64 value and is invalid on a vector load.
  NewLI->setMetadata(LLVMContext::MD_range, nullptr);
  // Remaining lane extracts of LI find the vector load through this bitcast.
  LI->replaceAllUsesWith(LB.CreateBitCast(NewLI, LI->getType()));
  LI->eraseFromParent();
  return NewLI;
}

/*
Read i16 words of i64 by regioning instead of 64-bit shifts:
from
    %s = lshr i64 %a, 32
    %w = trunc i64 %s to i16
to
    %v = bitcast i64 %a to <4 x i16>
    %w = extractelement <4 x i16> %v, i32 2
An i64 load used only for its lanes is turned into a vector load.
i8 lanes and sign/zero-extended top lanes (trunc(ashr i64 %a, 48) to i32) are handled the same way.
*/
static bool extractI64Lane(TruncInst &I) {
  for (unsigned Bits : {16u, 8u}) {
    Value *Src = nullptr;
    unsigned Lane = 0;
    bool IsSigned = false;
    if (!matchI64LaneExtract(I, Bits, Src, Lane, IsSigned))
      continue;
    auto *VecTy = IGCLLVM::FixedVectorType::get(IntegerType::get(I.getContext(), Bits), 64 / Bits);
    // Src may already be a bitcast of the vector, e.g. after a load rewrite or packI64Lanes.
    auto *SrcBC = dyn_cast<BitCastInst>(Src);
    Value *Vec = (SrcBC && SrcBC->getSrcTy() == VecTy) ? SrcBC->getOperand(0) : nullptr;
    if (!Vec) {
      // A trunc that matches one lane size never matches the other, so there is nothing left to try.
      if (!isI64LaneExtractProfitable(I, Src, Bits, Lane, VecTy))
        return false;
      Vec = getI64LaneVector(Src, Bits, VecTy, I);
    }
    IRBuilder<> builder(&I);
    Value *Res = builder.CreateExtractElement(Vec, builder.getInt32(Lane));
    // Same-width casts fold away; only a widened top lane gets a real sext/zext.
    Res = IsSigned ? builder.CreateSExt(Res, I.getType()) : builder.CreateZExt(Res, I.getType());
    I.replaceAllUsesWith(Res);
    I.eraseFromParent();
    return true;
  }
  return false;
}

// Collects Lanes[k] (each Bits wide) from an i64 built as or/add of disjoint lanes:
// zext(w0) | (zext(w1) << Bits) | ..., where a wider w must be zero above Bits unless the shift drops those bits.
static bool collectI64Lanes(Value *V, unsigned Bits, unsigned Depth, const DataLayout &DL,
                            SmallVectorImpl<Value *> &Lanes) {
  using namespace llvm::PatternMatch;
  auto *BO = dyn_cast<BinaryOperator>(V);
  if (BO && (BO->getOpcode() == Instruction::Or || BO->getOpcode() == Instruction::Add)) {
    // A full tree has Lanes.size() - 1 inner nodes; inner nodes must die with the root.
    if (Depth >= Lanes.size() - 1 || (Depth > 0 && !BO->hasOneUse()))
      return false;
    return collectI64Lanes(BO->getOperand(0), Bits, Depth + 1, DL, Lanes) &&
           collectI64Lanes(BO->getOperand(1), Bits, Depth + 1, DL, Lanes);
  }
  Value *W = nullptr;
  uint64_t Shift = 0;
  Constant *Lo = nullptr;
  if (match(V, m_BitCast(m_InsertElt(m_Constant(Lo), m_Value(W), m_SpecificInt(1)))) && W->getType()->isIntegerTy(32) &&
      Lo->getType()->isVectorTy() && Lo->getAggregateElement(0u) && Lo->getAggregateElement(0u)->isNullValue()) {
    // visitShl already turned shl(zext(i32 w), 32) into this.
    Shift = 32;
  } else if (!match(V, m_Shl(m_ZExt(m_Value(W)), m_ConstantInt(Shift)))) {
    Shift = 0;
    if (!match(V, m_ZExt(m_Value(W))))
      return false;
  }
  unsigned WBits = W->getType()->getScalarSizeInBits();
  // Each lane is written once, so lanes are disjoint and an add tree cannot carry: it equals the or tree.
  if (W->getType()->isVectorTy() || WBits < Bits || Shift % Bits != 0 || Shift >= 64 || Lanes[Shift / Bits])
    return false;
  // Bits of W above the lane would land in the next lane; only at the top lane are they shifted out.
  if (WBits > Bits && Shift != 64 - Bits && !MaskedValueIsZero(W, APInt::getBitsSetFrom(WBits, Bits), DL))
    return false;
  // The trunc to the lane type makes a low-bits mask redundant.
  Value *X = nullptr;
  const APInt *Mask = nullptr;
  if (match(W, m_And(m_Value(X), m_APInt(Mask))) && Mask->trunc(Bits).isMaxValue())
    W = X;
  Lanes[Shift / Bits] = W;
  return true;
}

/*
Pack i16 (or i8) lanes into i64 with narrow moves instead of 64-bit zext/shl/or (or add):
from
    %z0 = zext i16 %w0 to i64
    %z1 = zext i16 %w1 to i64
    %s1 = shl i64 %z1, 16
    ... (%w2 << 32, %w3 << 48)
    %r  = or i64 (or i64 %z0, %s1), (or i64 %s2, %s3)
to
    %v  = insertelement <4 x i16> ..., i16 %w0..%w3, i32 0..3
    %r  = bitcast <4 x i16> %v to i64
*/
static bool packI64Lanes(BinaryOperator &I) {
  using namespace llvm::PatternMatch;
  if (!I.getType()->isIntegerTy(64))
    return false;
  // Only the root of a tree is packed; an inner node is part of its parent's tree.
  if (I.hasOneUse() && match(I.user_back(), m_CombineOr(m_Or(m_Value(), m_Value()), m_Add(m_Value(), m_Value()))))
    return false;
  // Leaf widths decide which lane size can match; words go first as they need fewer inserts.
  for (unsigned Bits : {16u, 8u}) {
    SmallVector<Value *, 8> Lanes(64 / Bits, nullptr);
    if (!collectI64Lanes(&I, Bits, 0, I.getModule()->getDataLayout(), Lanes) ||
        !llvm::all_of(Lanes, [](Value *L) { return L != nullptr; }))
      continue;
    IRBuilder<> builder(&I);
    Type *LaneTy = builder.getIntNTy(Bits);
    Value *Vec = PoisonValue::get(IGCLLVM::FixedVectorType::get(LaneTy, Lanes.size()));
    // A lane value may be wider than the lane; collectI64Lanes proved only its low Bits matter.
    for (unsigned i = 0; i < Lanes.size(); ++i)
      Vec = builder.CreateInsertElement(Vec, builder.CreateTrunc(Lanes[i], LaneTy), builder.getInt32(i));
    I.replaceAllUsesWith(builder.CreateBitCast(Vec, I.getType()));
    I.eraseFromParent();
    return true;
  }
  return false;
}

void GenSpecificPattern::visitAdd(BinaryOperator &I) {
  if (IGC_IS_FLAG_ENABLED(EnableI64SubLanePattern) && packI64Lanes(I))
    return;

  /*
  from
      %23 = add i32 %22, 3
      %24 = add i32 %23, 16
  to
      %24 = add i32 %22, 19
  */

  llvm::IRBuilder<> builder(&I);
  for (int ImmSrcId1 = 0; ImmSrcId1 < 2; ImmSrcId1++) {
    ConstantInt *IConstant = dyn_cast<ConstantInt>(I.getOperand(ImmSrcId1));
    if (IConstant) {
      llvm::Instruction *AddInst = llvm::dyn_cast<llvm::Instruction>(I.getOperand(1 - ImmSrcId1));
      if (AddInst && AddInst->getOpcode() == Instruction::Add) {
        for (int ImmSrcId2 = 0; ImmSrcId2 < 2; ImmSrcId2++) {
          ConstantInt *AddConstant = dyn_cast<ConstantInt>(AddInst->getOperand(ImmSrcId2));
          if (AddConstant) {
            bool SignedOverflow;
            llvm::APInt CombineAddValue = AddConstant->getValue().sadd_ov(IConstant->getValue(), SignedOverflow);
            I.andIRFlags(AddInst);
            if (SignedOverflow)
              I.setHasNoSignedWrap(false);
            I.setOperand(0, AddInst->getOperand(1 - ImmSrcId2));
            I.setOperand(1, ConstantInt::get(I.getType(), CombineAddValue));
          }
        }
      }
    }
  }
}

void GenSpecificPattern::visitAnd(BinaryOperator &I) {
  /*  This `and` is basically fabs() done on high part of int representation.
      For float instructions minus operand can end as SrcMod, but since we cast it
      from double to int it will end as additional mov, and we can ignore this m_FNeg
      anyway.

      From :
          %sub = fsub double -0.000000e+00, %res.039
          %25 = bitcast double %sub to i64
          %26 = bitcast i64 %25 to <2 x i32> // or directly double to <2xi32>
          %27 = extractelement <2 x i32> %26, i32 1
          %and31.i = and i32 %27, 2147483647

      To:
          %25 = bitcast double %res.039 to <2 x i32>
          %27 = extractelement <2 x i32> %26, i32 1
          %and31.i = and i32 %27, 2147483647

      Or on Int64 without extract:
      From:
          %sub = fsub double -0.000000e+00, %res.039
          %astype.i112.i.i = bitcast double %sub to i64
          %and107.i.i = and i64 %astype.i112.i.i, 9223372032559808512 // 0x7FFFFFFF00000000
      To:
          %bit_cast = bitcast double %res.039 to i64
          %and107.i.i = and i64 %bit_cast, 9223372032559808512 // 0x7FFFFFFF00000000

  */

  /*  Get src of either 2 bitcast chain: double -> i64, i64 -> 2xi32
      or from single direct: double -> 2xi32
  */

  auto getValidBitcastSrc = [](Instruction *op) -> llvm::Value * {
    if (!(isa<BitCastInst>(op)))
      return nullptr;

    BitCastInst *opBC = cast<BitCastInst>(op);

    auto opType = opBC->getType();
    if (!(opType->isVectorTy() && cast<VectorType>(opType)->getElementType()->isIntegerTy(32) &&
          cast<IGCLLVM::FixedVectorType>(opType)->getNumElements() == 2))
      return nullptr;

    if (opBC->getSrcTy()->isDoubleTy())
      return opBC->getOperand(0); // double -> 2xi32

    BitCastInst *bitCastSrc = dyn_cast<BitCastInst>(opBC->getOperand(0));

    if (bitCastSrc && bitCastSrc->getDestTy()->isIntegerTy(64) && bitCastSrc->getSrcTy()->isDoubleTy())
      return bitCastSrc->getOperand(0); // double -> i64, i64 -> 2xi32

    return nullptr;
  };

  llvm::IRBuilder<> builder(&I);
  using namespace llvm::PatternMatch;
  Value *src_of_FNeg = nullptr;
  Instruction *inst = nullptr;

  auto fabs_on_int_pattern1 = m_And(m_ExtractElt(m_Instruction(inst), m_SpecificInt(1)), m_SpecificInt(0x7FFFFFFF));
  auto fabs_on_int_pattern2 = m_And(m_Instruction(inst), m_SpecificInt(0x7FFFFFFF00000000));
  auto fneg_pattern = m_FNeg(m_Value(src_of_FNeg));

  /*
  From:
      %5 = zext i32 %a to i64 <--- optional
      %6 = and i64 %5, 0xFFFFFFFF00000000 (-4294967296)
  To:
      %BC = bitcast i64 %5 to <2 x i32> <---- not needed when %5 is zext
      %6 = extractelement <2 x i32> %BC, i32 1 <---- not needed when %5 is zext
      %7 = insertelement <2 x i32> %vec, i32 0, i32 0
      %8 = insertelement <2 x i32> %vec, %6, i32 1
      %9 = bitcast <2 x i32> %8 to i64
  */

  auto pattern1 = m_And(m_Instruction(inst), m_SpecificInt(0xFFFFFFFF00000000));

  if (match(&I, fabs_on_int_pattern1)) {
    Value *src = getValidBitcastSrc(inst);
    if (src && match(src, fneg_pattern) && src_of_FNeg && src_of_FNeg->getType()->isDoubleTy()) {
      VectorType *vec2 = IGCLLVM::FixedVectorType::get(builder.getInt32Ty(), 2);
      Value *BC = builder.CreateBitCast(src_of_FNeg, vec2);
      Value *EE = builder.CreateExtractElement(BC, builder.getInt32(1));
      Value *AI = builder.CreateAnd(EE, builder.getInt32(0x7FFFFFFF));
      I.replaceAllUsesWith(AI);
      I.eraseFromParent();
    }
  } else if (match(&I, fabs_on_int_pattern2)) {
    BitCastInst *bitcast = dyn_cast<BitCastInst>(inst);
    bool bitcastValid = bitcast && bitcast->getDestTy()->isIntegerTy(64) && bitcast->getSrcTy()->isDoubleTy();

    if (bitcastValid && match(bitcast->getOperand(0), fneg_pattern) && src_of_FNeg->getType()->isDoubleTy()) {
      Value *BC = builder.CreateBitCast(src_of_FNeg, I.getType());
      Value *AI = builder.CreateAnd(BC, builder.getInt64(0x7FFFFFFF00000000));
      I.replaceAllUsesWith(AI);
      I.eraseFromParent();
    }
  } else if (match(&I, pattern1) && I.getType()->isIntegerTy(64)) {
    createBitcastExtractInsertPattern(I, nullptr, I.getOperand(0), 0, 1);
  } else {

    Instruction *AndSrc = nullptr;
    ConstantInt *CI = nullptr;

    /*
    From:
      %28 = and i32 %24, 255
      %29 = lshr i32 %24, 8
      %30 = and i32 %29, 255
      %31 = lshr i32 %24, 16
      %32 = and i32 %31, 255
    To:
      %temp = bitcast i32 %24 to <4 x i8>
      %ee1 = extractelement <4 x i8> %temp, i32 0
      %ee2 = extractelement <4 x i8> %temp, i32 1
      %ee3 = extractelement <4 x i8> %temp, i32 2
      %28 = zext i8 %ee1 to i32
      %30 = zext i8 %ee2 to i32
      %32 = zext i8 %ee3 to i32
    */
    auto pattern_And_0xFF = m_And(m_Instruction(AndSrc), m_SpecificInt(0xFF));

    if (match(&I, pattern_And_0xFF) && I.getType()->isIntegerTy(32) && AndSrc && AndSrc->getType()->isIntegerTy(32)) {
      Instruction *LhsSrc = nullptr;
      auto LShr_Pattern = m_LShr(m_Instruction(LhsSrc), m_ConstantInt(CI));
      bool LShrMatch = match(AndSrc, LShr_Pattern) && LhsSrc && LhsSrc->getType()->isIntegerTy(32) && CI &&
                       (CI->getZExtValue() % 8 == 0);

      // in case there's no shr, it will be 0
      uint32_t newIndex = 0;

      if (LShrMatch) // extract inner
      {
        AndSrc = LhsSrc;
        newIndex = (uint32_t)CI->getZExtValue() / 8;
        VectorType *vec4 = VectorType::get(builder.getInt8Ty(), 4, false);
        Value *BC = builder.CreateBitCast(AndSrc, vec4);
        Value *EE = builder.CreateExtractElement(BC, builder.getInt32(newIndex));
        Value *Zext = builder.CreateZExt(EE, builder.getInt32Ty());
        I.replaceAllUsesWith(Zext);
        I.eraseFromParent();
      }
    }
  }
}

void GenSpecificPattern::visitAShr(BinaryOperator &I) {
  /*
      From:
      %129 = i32...
      %Temp = shl i32 %129, 16
      %132 = ashr exact i32 %Temp, 16
      %133 = ashr i32 %129, 16
      To:
      %129 = i32...
      %temp = bitcast i32 %129 to <2 x i16>
      %ee1 = extractelement <2 x i16> %temp, i32 0
      %ee2 = extractelement <2 x i16> %temp, i32 1
      %132 = sext i8 %ee1 to i32
      %133 = sext i8 %ee2 to i32
      Which will end up as regioning instead of 2 isntr.
  */

  llvm::IRBuilder<> builder(&I);
  using namespace llvm::PatternMatch;

  Instruction *AShrSrc = nullptr;
  auto pattern_1 = m_AShr(m_Instruction(AShrSrc), m_SpecificInt(16));

  if (match(&I, pattern_1) && I.getType()->isIntegerTy(32) && AShrSrc && AShrSrc->getType()->isIntegerTy(32)) {
    Instruction *ShlSrc = nullptr;

    auto Shl_Pattern = m_Shl(m_Instruction(ShlSrc), m_SpecificInt(16));
    bool submatch = match(AShrSrc, Shl_Pattern) && ShlSrc && ShlSrc->getType()->isIntegerTy(32);

    // in case there's no shr, we take upper half
    uint32_t newIndex = 1;

    // if there was Shl, we take lower half
    if (submatch) {
      AShrSrc = ShlSrc;
      newIndex = 0;
    }
    VectorType *vec2 = VectorType::get(builder.getInt16Ty(), 2, false);
    Value *BC = builder.CreateBitCast(AShrSrc, vec2);
    Value *EE = builder.CreateExtractElement(BC, builder.getInt32(newIndex));
    Value *Sext = builder.CreateSExt(EE, builder.getInt32Ty());
    I.replaceAllUsesWith(Sext);
    I.eraseFromParent();
  }
}

void GenSpecificPattern::visitShl(BinaryOperator &I) {
  /*
    From:
        %5 = zext i32 %a to i64 <--- optional
        %6 = shl i64 %5, 32

    To:
        %BC = bitcast i64 %5 to <2 x i32> <---- not needed when %5 is zext
        %6 = extractelement <2 x i32> %BC, i32 0 <---- not needed when %5 is zext
        %7 = insertelement <2 x i32> %vec, i32 0, i32 0
        %8 = insertelement <2 x i32> %vec, %6, i32 1
        %9 = bitcast <2 x i32> %8 to i64
  */

  using namespace llvm::PatternMatch;
  Instruction *inst = nullptr;

  auto pattern1 = m_Shl(m_Instruction(inst), m_SpecificInt(32));

  if (match(&I, pattern1) && I.getType()->isIntegerTy(64)) {
    createBitcastExtractInsertPattern(I, nullptr, I.getOperand(0), 0, 0);
    return;
  }

  // From:
  //   %r1 = shl %x, C1
  //   %r2 = and %r1, MASK      (MASK is constant, single-use AND)
  //   %r3 = shl %r2, C2        (current instruction)
  // To:
  //   %new = shl %x, C1+C2
  //   %r3  = and %new, MASK << C2
  //
  // Merges two adjacent shifts separated by a constant mask.
  // Conservatively requires C1+C2 < bitwidth to make sure to avoid poison.
  {
    Value *X = nullptr;
    uint64_t C1 = 0, C2 = 0;
    const APInt *MaskAP = nullptr;
    auto ShlAndShlPat =
        m_Shl(m_OneUse(m_And(m_Shl(m_Value(X), m_ConstantInt(C1)), m_APInt(MaskAP))), m_ConstantInt(C2));
    if (match(&I, ShlAndShlPat)) {
      unsigned BitWidth = I.getType()->getIntegerBitWidth();
      if (C1 + C2 < BitWidth) {
        IRBuilder<> builder(&I);
        Value *NewShl = builder.CreateShl(X, C1 + C2);
        Value *NewAnd = builder.CreateAnd(NewShl, MaskAP->shl(C2));
        I.replaceAllUsesWith(NewAnd);
        I.eraseFromParent();
      }
    }
  }
}

void GenSpecificPattern::visitOr(BinaryOperator &I) {
  llvm::IRBuilder<> builder(&I);
  using namespace llvm::PatternMatch;

  if (IGC_IS_FLAG_ENABLED(EnableI64SubLanePattern) && packI64Lanes(I))
    return;

  /*
  llvm changes ADD to OR when possible, and this optimization changes it back and allow 2 ADDs to merge.
  This can avoid scattered read for constant buffer when the index is calculated by shl + or + add.

  ex:
  from
  %22 = shl i32 %14, 2
  %23 = or i32 %22, 3
  %24 = add i32 %23, 16
  to
  %22 = shl i32 %14, 2
  %23 = add i32 %22, 19
  */
  Value *AndOp1 = nullptr, *EltOp1 = nullptr;
  auto pattern1 = m_Or(m_And(m_Value(AndOp1), m_SpecificInt(0xFFFFFFFF)), m_Shl(m_Value(EltOp1), m_SpecificInt(32)));
  Value *AndOp2 = nullptr, *EltOp2 = nullptr, *VecOp = nullptr;
  auto pattern2 = m_Or(m_And(m_Value(AndOp2), m_SpecificInt(0xFFFFFFFF)),
                       m_BitCast(m_InsertElt(m_Value(VecOp), m_Value(EltOp2), m_SpecificInt(1))));
  if (match(&I, pattern1) && AndOp1 && AndOp1->getType()->isIntegerTy(64)) {
    createBitcastExtractInsertPattern(I, AndOp1, EltOp1, 0, 0);
  } else if (match(&I, pattern2) && AndOp2 && AndOp2->getType()->isIntegerTy(64)) {
    ConstantVector *cVec = dyn_cast<ConstantVector>(VecOp);
    if (cVec) {
      IGCLLVM::FixedVectorType *vector_type = dyn_cast<IGCLLVM::FixedVectorType>(VecOp->getType());
      if (vector_type && isa<ConstantInt>(cVec->getOperand(0)) && cast<ConstantInt>(cVec->getOperand(0))->isZero() &&
          vector_type->getElementType()->isIntegerTy(32) && vector_type->getNumElements() == 2) {
        auto InsertOp = cast<BitCastInst>(I.getOperand(1))->getOperand(0);
        createBitcastExtractInsertPattern(I, AndOp2, InsertOp, 0, 0);
      }
    }
  } else {
    /*
    from
        % 22 = shl i32 % 14, 2
        % 23 = or i32 % 22, 3
    to
        % 22 = shl i32 % 14, 2
        % 23 = add i32 % 22, 3
    */
    ConstantInt *OrConstant = dyn_cast<ConstantInt>(I.getOperand(1));
    if (OrConstant) {
      llvm::Instruction *ShlInst = llvm::dyn_cast<llvm::Instruction>(I.getOperand(0));
      if (ShlInst && ShlInst->getOpcode() == Instruction::Shl) {
        ConstantInt *ShlConstant = dyn_cast<ConstantInt>(ShlInst->getOperand(1));
        if (ShlConstant) {
          // if the constant bit width is larger than 64, we cannot store ShlIntValue and OrIntValue rawdata as
          // uint64_t. will need a fix then
          IGC_ASSERT(ShlConstant->getBitWidth() <= 64);
          IGC_ASSERT(OrConstant->getBitWidth() <= 64);

          uint64_t ShlIntValue = *(ShlConstant->getValue()).getRawData();
          uint64_t OrIntValue = *(OrConstant->getValue()).getRawData();

          // Check that OrIntValue is less than 2^ShlIntValue
          if (OrIntValue < (1ull << ShlIntValue)) {
            Value *newAdd = builder.CreateAdd(I.getOperand(0), I.getOperand(1));
            I.replaceAllUsesWith(newAdd);
          }
        }
      }
    }
  }
}

void GenSpecificPattern::visitCmpInst(CmpInst &I) {
  using namespace llvm::PatternMatch;
  IGCLLVM::CmpInstPredicate Pred(CmpInst::Predicate::BAD_ICMP_PREDICATE);
  Value *Val1 = nullptr;
  uint64_t const_int1 = 0, const_int2 = 0;
  auto cmp_pattern = m_Cmp(Pred, m_And(m_Value(Val1), m_ConstantInt(const_int1)), m_ConstantInt(const_int2));

  if (match(&I, cmp_pattern) && (const_int1 << 32) == 0 && (const_int2 << 32) == 0 &&
      Val1->getType()->isIntegerTy(64)) {
    llvm::IRBuilder<> builder(&I);
    VectorType *vec2 = IGCLLVM::FixedVectorType::get(builder.getInt32Ty(), 2);
    Value *BC = builder.CreateBitCast(Val1, vec2);
    Value *EE = builder.CreateExtractElement(BC, builder.getInt32(1));
    Value *AI = builder.CreateAnd(EE, builder.getInt32(const_int1 >> 32));
    Value *new_Val = builder.CreateICmp(Pred, AI, builder.getInt32(const_int2 >> 32));
    I.replaceAllUsesWith(new_Val);
    I.eraseFromParent();
  } else {
    CodeGenContext *pCtx = getAnalysis<CodeGenContextWrapper>().getCodeGenContext();
    if (pCtx->getCompilerOption().NoNaNs) {
      if (I.getPredicate() == CmpInst::FCMP_ORD) {
        I.replaceAllUsesWith(ConstantInt::getTrue(I.getType()));
      }
    }
  }
}

void GenSpecificPattern::visitSelectInst(SelectInst &I) {
  /*
  from
      %res = select i1 %cond, i1 true, i1 %cmp
  to
      %res = or i1 %cond, %cmp

             or

  from
      %2 = select i1 %0, i1 %1, i1 false
  to
      %2 = and i1 %0, %1

             or

  from
      %res_s42 = icmp eq i32 %src1_s41, 0
      %src1_s81 = select i1 %res_s42, i32 15, i32 0
  to
      %res_s42 = icmp eq i32 %src1_s41, 0
      %17 = sext i1 %res_s42 to i32
      %18 = and i32 15, %17

             or

  from
      %res_s73 = fcmp oge float %res_s61, %42
      %res_s187 = select i1 %res_s73, float 1.000000e+00, float 0.000000e+00
  to
      %res_s73 = fcmp oge float %res_s61, %42
      %46 = sext i1 %res_s73 to i32
      %47 = and i32 %46, 1065353216
      %48 = bitcast i32 %47 to float
  */

  IGC_ASSERT(I.getOpcode() == Instruction::Select);

  llvm::IRBuilder<> builder(&I);
  bool skipOpt = false;

  ConstantInt *C1 = dyn_cast<ConstantInt>(I.getOperand(1));
  if (C1 && C1->isOne()) {
    if (I.getType()->isIntegerTy(1)) {
      Value *newValueOr = builder.CreateOr(I.getOperand(0), I.getOperand(2));
      I.replaceAllUsesWith(newValueOr);
    }
  }

  ConstantInt *Cint = dyn_cast<ConstantInt>(I.getOperand(2));
  if (Cint && Cint->isZero()) {
    if (I.getType()->isIntegerTy(1)) {
      Value *newValueAnd = builder.CreateAnd(I.getOperand(0), I.getOperand(1));
      I.replaceAllUsesWith(newValueAnd);
    } else {
      llvm::Instruction *cmpInst = llvm::dyn_cast<llvm::Instruction>(I.getOperand(0));
      if (cmpInst && cmpInst->getOpcode() == Instruction::ICmp && I.getOperand(1) != cmpInst->getOperand(0)) {
        // disable the cases for csel or where we can optimize the instructions to such as add.ge.* later in vISA
        ConstantInt *C = dyn_cast<ConstantInt>(cmpInst->getOperand(1));
        if (C && C->isZero()) {
          skipOpt = true;
        }

        if (!skipOpt) {
          // temporary disable the case where cmp is used in multiple sel, and not all of them have src2=0
          // we should remove this if we can allow both flag and grf dst for the cmp to be used.
          for (auto selI = cmpInst->user_begin(), E = cmpInst->user_end(); selI != E; ++selI) {
            if (llvm::SelectInst *selInst = llvm::dyn_cast<llvm::SelectInst>(*selI)) {
              ConstantInt *C = dyn_cast<ConstantInt>(selInst->getOperand(2));
              if (!(C && C->isZero())) {
                skipOpt = true;
                break;
              }
            }
          }
        }

        if (!skipOpt) {
          llvm::IRBuilder<> builder(&I);
          Value *newValueSext = builder.CreateSExtOrBitCast(I.getOperand(0), I.getType());
          Value *newValueAnd = builder.CreateAnd(I.getOperand(1), newValueSext);
          I.replaceAllUsesWith(newValueAnd);
        }
      }
    }
  } else {
    ConstantFP *Cfp = dyn_cast<ConstantFP>(I.getOperand(2));
    if (Cfp && Cfp->isZero()) {
      llvm::Instruction *cmpInst = llvm::dyn_cast<llvm::Instruction>(I.getOperand(0));
      if (cmpInst && cmpInst->getOpcode() == Instruction::FCmp && I.getOperand(1) != cmpInst->getOperand(0)) {
        // disable the cases for csel or where we can optimize the instructions to such as add.ge.* later in vISA
        ConstantFP *C = dyn_cast<ConstantFP>(cmpInst->getOperand(1));
        if (C && C->isZero()) {
          skipOpt = true;
        }

        if (!skipOpt) {
          for (auto selI = cmpInst->user_begin(), E = cmpInst->user_end(); selI != E; ++selI) {
            if (llvm::SelectInst *selInst = llvm::dyn_cast<llvm::SelectInst>(*selI)) {
              // temporary disable the case where cmp is used in multiple sel, and not all of them have src2=0
              // we should remove this if we can allow both flag and grf dst for the cmp to be used.
              ConstantFP *C2 = dyn_cast<ConstantFP>(selInst->getOperand(2));
              if (!(C2 && C2->isZero())) {
                skipOpt = true;
                break;
              }

              // if it is cmp-sel(1.0 / 0.0)-mul, we could better patten match it later in codeGen.
              ConstantFP *C1 = dyn_cast<ConstantFP>(selInst->getOperand(1));
              if (C1 && C2 && selInst->hasOneUse()) {
                if ((C2->isZero() && C1->isExactlyValue(1.f)) || (C1->isZero() && C2->isExactlyValue(1.f))) {
                  Instruction *mulInst = dyn_cast<Instruction>(*selInst->user_begin());
                  if (mulInst && mulInst->getOpcode() == Instruction::FMul) {
                    skipOpt = true;
                    break;
                  }
                }
              }
            }
          }
        }

        if (!skipOpt) {
          ConstantFP *C1 = dyn_cast<ConstantFP>(I.getOperand(1));
          if (C1) {
            if (C1->getType()->isHalfTy()) {
              Value *newValueSext = builder.CreateSExtOrBitCast(I.getOperand(0), Type::getInt16Ty(I.getContext()));
              Value *newConstant = ConstantInt::get(I.getContext(), C1->getValueAPF().bitcastToAPInt());
              Value *newValueAnd = builder.CreateAnd(newValueSext, newConstant);
              Value *newValueCastFP = builder.CreateZExtOrBitCast(newValueAnd, Type::getHalfTy(I.getContext()));
              I.replaceAllUsesWith(newValueCastFP);
            } else if (C1->getType()->isFloatTy()) {
              Value *newValueSext = builder.CreateSExtOrBitCast(I.getOperand(0), Type::getInt32Ty(I.getContext()));
              Value *newConstant = ConstantInt::get(I.getContext(), C1->getValueAPF().bitcastToAPInt());
              Value *newValueAnd = builder.CreateAnd(newValueSext, newConstant);
              Value *newValueCastFP = builder.CreateZExtOrBitCast(newValueAnd, Type::getFloatTy(I.getContext()));
              I.replaceAllUsesWith(newValueCastFP);
            }
          } else {
            if (I.getOperand(1)->getType()->isHalfTy()) {
              Value *newValueSext = builder.CreateSExtOrBitCast(I.getOperand(0), Type::getInt16Ty(I.getContext()));
              Value *newValueBitcast = builder.CreateZExtOrBitCast(I.getOperand(1), Type::getInt16Ty(I.getContext()));
              Value *newValueAnd = builder.CreateAnd(newValueSext, newValueBitcast);
              Value *newValueCastFP = builder.CreateZExtOrBitCast(newValueAnd, Type::getHalfTy(I.getContext()));
              I.replaceAllUsesWith(newValueCastFP);
            } else if (I.getOperand(1)->getType()->isFloatTy()) {
              Value *newValueSext = builder.CreateSExtOrBitCast(I.getOperand(0), Type::getInt32Ty(I.getContext()));
              Value *newValueBitcast = builder.CreateZExtOrBitCast(I.getOperand(1), Type::getInt32Ty(I.getContext()));
              Value *newValueAnd = builder.CreateAnd(newValueSext, newValueBitcast);
              Value *newValueCastFP = builder.CreateZExtOrBitCast(newValueAnd, Type::getFloatTy(I.getContext()));
              I.replaceAllUsesWith(newValueCastFP);
            }
          }
        }
      }
    }
  }

  /*
  from
      %230 = sdiv i32 %214, %scale
      %276 = trunc i32 %230 to i8
      %277 = icmp slt i32 %230, 255
      %278 = select i1 %277, i8 %276, i8 -1
  to
      %230 = sdiv i32 %214, %scale
      %277 = icmp slt i32 %230, 255
      %278 = select i1 %277, i32 %230, i32 255
      %279 = trunc i32 %278 to i8

      This tranform allows for min/max instructions to be
      picked up in the IsMinOrMax instruction in PatternMatchPass.cpp
  */
  if (auto *compInst = dyn_cast<ICmpInst>(I.getOperand(0))) {
    auto selOp1 = I.getOperand(1);
    auto selOp2 = I.getOperand(2);
    auto cmpOp0 = compInst->getOperand(0);
    auto cmpOp1 = compInst->getOperand(1);
    auto trunc1 = dyn_cast<TruncInst>(selOp1);
    auto trunc2 = dyn_cast<TruncInst>(selOp2);
    auto icmpType = compInst->getOperand(0)->getType();

    if (selOp1->getType()->isIntegerTy() && icmpType->isIntegerTy() &&
        selOp1->getType()->getIntegerBitWidth() < icmpType->getIntegerBitWidth()) {
      Value *newSelOp1 = NULL;
      Value *newSelOp2 = NULL;
      if (trunc1 && (trunc1->getOperand(0) == cmpOp0 || trunc1->getOperand(0) == cmpOp1)) {
        newSelOp1 = (trunc1->getOperand(0) == cmpOp0) ? cmpOp0 : cmpOp1;
      }

      if (trunc2 && (trunc2->getOperand(0) == cmpOp0 || trunc2->getOperand(0) == cmpOp1)) {
        newSelOp2 = (trunc2->getOperand(0) == cmpOp0) ? cmpOp0 : cmpOp1;
      }

      if (isa<llvm::ConstantInt>(selOp1) && isa<llvm::ConstantInt>(cmpOp0) &&
          (cast<llvm::ConstantInt>(selOp1)->getZExtValue() == cast<llvm::ConstantInt>(cmpOp0)->getZExtValue())) {
        IGC_ASSERT(newSelOp1 == NULL);
        newSelOp1 = cmpOp0;
      }

      if (isa<llvm::ConstantInt>(selOp1) && isa<llvm::ConstantInt>(cmpOp1) &&
          (cast<llvm::ConstantInt>(selOp1)->getZExtValue() == cast<llvm::ConstantInt>(cmpOp1)->getZExtValue())) {
        IGC_ASSERT(newSelOp1 == NULL);
        newSelOp1 = cmpOp1;
      }

      if (isa<llvm::ConstantInt>(selOp2) && isa<llvm::ConstantInt>(cmpOp0) &&
          (cast<llvm::ConstantInt>(selOp2)->getZExtValue() == cast<llvm::ConstantInt>(cmpOp0)->getZExtValue())) {
        IGC_ASSERT(newSelOp2 == NULL);
        newSelOp2 = cmpOp0;
      }

      if (isa<llvm::ConstantInt>(selOp2) && isa<llvm::ConstantInt>(cmpOp1) &&
          (cast<llvm::ConstantInt>(selOp2)->getZExtValue() == cast<llvm::ConstantInt>(cmpOp1)->getZExtValue())) {
        IGC_ASSERT(newSelOp2 == NULL);
        newSelOp2 = cmpOp1;
      }

      if (newSelOp1 && newSelOp2) {
        auto newSelInst = builder.CreateSelect(I.getCondition(), newSelOp1, newSelOp2);
        auto newTruncInst = builder.CreateTruncOrBitCast(newSelInst, selOp1->getType());
        I.replaceAllUsesWith(newTruncInst);
        I.eraseFromParent();
      }
    }
  }
}

void GenSpecificPattern::visitCastInst(CastInst &I) {
  Instruction *srcVal = nullptr;
  // Intrinsic::trunc call is handled by 'rndz' hardware instruction which
  // does not support double precision floating point type
  if (I.getType()->isDoubleTy()) {
    return;
  }
  if (isa<SIToFPInst>(&I)) {
    srcVal = dyn_cast<FPToSIInst>(I.getOperand(0));
  }
  if (srcVal && srcVal->getOperand(0)->getType() == I.getType()) {
    if ((srcVal = dyn_cast<Instruction>(srcVal->getOperand(0)))) {
      // need fast math to know that we can ignore Nan
      if (isa<FPMathOperator>(srcVal) && srcVal->isFast()) {
        IRBuilder<> builder(&I);
        Function *func =
            IGCLLVM::getOrInsertDeclaration(I.getParent()->getParent()->getParent(), Intrinsic::trunc, I.getType());
        Value *newVal = builder.CreateCall(func, srcVal);
        I.replaceAllUsesWith(newVal);
        I.eraseFromParent();
      }
    }
  }
}

/*
from:
    %HighBits.Vec = insertelement <2 x i32> <i32 0, i32 undef>, i32 %HighBits.32, i32 1
    %HighBits.64 = bitcast <2 x i32> %HighBits.Vec to i64
    %LowBits.64 = zext i32 %LowBits.32 to i64
    %LowPlusHighBits = or i64 %HighBits.64, %LowBits.64
    %19 = bitcast i64 %LowPlusHighBits to double
to:
    %17 = insertelement <2 x i32> undef, i32 %LowBits.32, i32 0
    %18 = insertelement <2 x i32> %17, i32 %HighBits.32, i32 1
    %19 = bitcast <2 x i32> %18 to double
*/

void GenSpecificPattern::visitBitCastInst(BitCastInst &I) {
#if LLVM_VERSION_MAJOR >= 16
  // --- New: Reconstruct decomposed half extraction (LLVM 16+) ---
  // Pattern: (bitcast (trunc (lshr %val, 16)) to half) => extractelement (bitcast %val to <2 x half>), 1
  // Pattern: (bitcast (trunc %val) to half)            => extractelement (bitcast %val to <2 x half>), 0
  if (IGC_IS_FLAG_ENABLED(EnableMatchDecomposedHalfExtract) && I.getType()->isHalfTy()) {
    if (auto *Trunc = dyn_cast<TruncInst>(I.getOperand(0))) {
      if (Trunc->getType()->isIntegerTy(16)) {
        Value *Src = Trunc->getOperand(0);
        if (Src->getType()->isIntegerTy(32)) {
          unsigned Index = 0;
          Value *BaseSrc = Src;

          // If the source is an lshr, only match shift by exactly 16.
          // Any other shift amount is not our target pattern - bail out.
          if (auto *Shr = dyn_cast<BinaryOperator>(Src)) {
            if (Shr->getOpcode() == Instruction::LShr) {
              auto *Amt = dyn_cast<ConstantInt>(Shr->getOperand(1));
              if (!Amt || Amt->getZExtValue() != 16)
                return; // Not the decomposed half-extraction pattern

              BaseSrc = Shr->getOperand(0);
              Index = 1;
            }
          }

          IRBuilder<> Builder(&I);
          auto *VecTy = IGCLLVM::FixedVectorType::get(Builder.getHalfTy(), 2);
          Value *VecBC = Builder.CreateBitCast(BaseSrc, VecTy);
          Value *Extract = Builder.CreateExtractElement(VecBC, Builder.getInt32(Index));
          I.replaceAllUsesWith(Extract);

          Value *DeadTrunc = I.getOperand(0);
          I.eraseFromParent();

          if (auto *DT = dyn_cast<Instruction>(DeadTrunc))
            RecursivelyDeleteTriviallyDeadInstructions(DT);

          return;
        }
      }
    }
  }
#endif
  if (I.getType()->isDoubleTy() && I.getOperand(0)->getType()->isIntegerTy(64)) {
    BinaryOperator *binOperator = nullptr;
    if ((binOperator = dyn_cast<BinaryOperator>(I.getOperand(0))) && binOperator->getOpcode() == Instruction::Or) {
      if (isa<BitCastInst>(binOperator->getOperand(0)) && isa<ZExtInst>(binOperator->getOperand(1))) {
        BitCastInst *bitCastInst = cast<BitCastInst>(binOperator->getOperand(0));
        ZExtInst *zExtInst = cast<ZExtInst>(binOperator->getOperand(1));

        if (zExtInst->getOperand(0)->getType()->isIntegerTy(32) && isa<InsertElementInst>(bitCastInst->getOperand(0)) &&
            bitCastInst->getOperand(0)->getType()->isVectorTy() &&
            cast<IGCLLVM::FixedVectorType>(bitCastInst->getOperand(0)->getType())->getElementType()->isIntegerTy(32) &&
            cast<IGCLLVM::FixedVectorType>(bitCastInst->getOperand(0)->getType())->getNumElements() == 2) {
          InsertElementInst *insertElementInst = cast<InsertElementInst>(bitCastInst->getOperand(0));

          auto *BaseVec = dyn_cast<Constant>(insertElementInst->getOperand(0));
          Constant *LowElt = BaseVec ? BaseVec->getAggregateElement((unsigned int)0) : nullptr;
          auto *Index = dyn_cast<ConstantInt>(insertElementInst->getOperand(2));

          if (LowElt && IGCLLVM::Constant::isNullValue(LowElt) && Index && Index->getZExtValue() == 1) {
            IRBuilder<> builder(&I);
            Value *vectorValue = UndefValue::get(bitCastInst->getOperand(0)->getType());
            vectorValue = builder.CreateInsertElement(vectorValue, zExtInst->getOperand(0), builder.getInt32(0));
            vectorValue =
                builder.CreateInsertElement(vectorValue, insertElementInst->getOperand(1), builder.getInt32(1));
            Value *newBitCast = builder.CreateBitCast(vectorValue, builder.getDoubleTy());
            I.replaceAllUsesWith(newBitCast);
            I.eraseFromParent();
          }
        }
      }
    }
  }
}

/*
    Matches a pattern where pointer to load instruction is fetched by other load instruction.
    On targets that do not support 64 bit operations, Emu64OpsPass will insert pair_to_ptr intrinsic
    between the loads and InstructionCombining will not optimize this case.

    This function changes following pattern:
    %3 = load <2 x i32>, <2 x i32> addrspace(1)* %2, align 64
    %4 = extractelement <2 x i32> %3, i32 0
    %5 = extractelement <2 x i32> %3, i32 1
    %6 = call %union._XReq addrspace(1)* addrspace(1)* addrspace(1)* addrspace(1)* addrspace(1)* addrspace(1)*
   addrspace(1)* addrspace(1)* @llvm.genx.GenISA.pair.to.ptr.p1p1p1p1p1p1p1p1union._XReq(i32 %4, i32 %5) %7 = bitcast
   %union._XReq addrspace(1)* addrspace(1)* addrspace(1)* addrspace(1)* addrspace(1)* addrspace(1)* addrspace(1)*
   addrspace(1)* %6 to i64 addrspace(1)* %8 = bitcast i64 addrspace(1)* %7 to <2 x i32> addrspace(1)* %9 = load <2 x
   i32>, <2 x i32> addrspace(1)* %8, align 64

    to:
    %3 = bitcast <2 x i32> addrspace(1)* %2 to <2 x i32> addrspace(1)* addrspace(1)*
    %4 = load <2 x i32> addrspace(1)*, <2 x i32> addrspace(1)* addrspace(1)* %3, align 64
    ... dead code
    %11 = load <2 x i32>, <2 x i32> addrspace(1)* %4, align 64
*/
void GenSpecificPattern::visitLoadInst(LoadInst &LI) {
  Value *PO = LI.getPointerOperand();
  std::vector<Value *> OneUseValues = {PO};
  while (isa<BitCastInst>(PO)) {
    PO = cast<BitCastInst>(PO)->getOperand(0);
    OneUseValues.push_back(PO);
  }

  bool IsPairToPtrInst = (isa<GenIntrinsicInst>(PO) &&
                          cast<GenIntrinsicInst>(PO)->getIntrinsicID() == GenISAIntrinsic::GenISA_pair_to_ptr);

  if (!IsPairToPtrInst)
    return;

  // check if this pointer comes from a load.
  auto CallInst = cast<GenIntrinsicInst>(PO);
  auto Op0 = dyn_cast<ExtractElementInst>(CallInst->getArgOperand(0));
  auto Op1 = dyn_cast<ExtractElementInst>(CallInst->getArgOperand(1));
  bool PointerComesFromALoad =
      (Op0 && Op1 && isa<ConstantInt>(Op0->getIndexOperand()) && isa<ConstantInt>(Op1->getIndexOperand()) &&
       cast<ConstantInt>(Op0->getIndexOperand())->getZExtValue() == 0 &&
       cast<ConstantInt>(Op1->getIndexOperand())->getZExtValue() == 1 && isa<LoadInst>(Op0->getVectorOperand()) &&
       isa<LoadInst>(Op1->getVectorOperand()) && Op0->getVectorOperand() == Op1->getVectorOperand());

  if (!PointerComesFromALoad)
    return;

  OneUseValues.insert(OneUseValues.end(), {Op0, Op1});

  if (!std::all_of(OneUseValues.begin(), OneUseValues.end(), [](auto v) { return v->hasOneUse(); }))
    return;

  auto VectorLoadInst = cast<LoadInst>(Op0->getVectorOperand());
  if (!VectorLoadInst->hasNUses(2))
    return;

  auto PointerOperand = VectorLoadInst->getPointerOperand();
  PointerType *newLoadPointerType =
      IGCLLVM::PointerType::get(LI.getPointerOperand()->getType(), PointerOperand->getType()->getPointerAddressSpace());
  IRBuilder<> builder(VectorLoadInst);
  auto CastedPointer = builder.CreateBitCast(PointerOperand, newLoadPointerType);
  auto NewLoadInst = IGC::cloneLoad(VectorLoadInst, LI.getPointerOperand()->getType(), CastedPointer);

  LI.setOperand(0, NewLoadInst);
}

void GenSpecificPattern::visitZExtInst(ZExtInst &ZEI) {
  CmpInst *Cmp = dyn_cast<CmpInst>(ZEI.getOperand(0));
  if (!Cmp)
    return;

  using namespace llvm::PatternMatch;
  IGCLLVM::CmpInstPredicate pred(CmpInst::Predicate::FCMP_FALSE);
  Instruction *I1 = nullptr;
  Instruction *I2 = nullptr;
  Instruction *I3 = nullptr;
  ConstantInt *C1 = nullptr, *C2 = nullptr;

  /*
   * from
   *   %add = add i32 %0, 1
   *   %cmp = icmp eq i32 %0, -1
   *   %conv = zext i1 %cmp to i32
   * to
   *   %call = call <2 x i32> @llvm.genx.GenISA.uaddc.v2i32.i32(i32 %0, i32 1)
   *   %zext.0 = extractelement <2 x i32> %call, i32 0     --> result
   *   %zext.1 = extractelement <2 x i32> %call, i32 1     --> carry
   */
  auto addcPattern1 = m_Cmp(pred, m_Instruction(I1), m_ConstantInt(C2));
  auto addcPattern2 = m_Add(m_Instruction(I2), m_ConstantInt(C1));

  /*
   * from
   *   %add.1 = add i32 %1, %conv
   *   %cmp.1 = icmp ult i32 %add.1, %1
   *   %conv.1 = zext i1 %cmp.1 to i32
   * to
   *   %call.1 = call <2 x i32> @llvm.genx.GenISA.uaddc.v2i32.i32(i32 %1, i32 %zext.1)
   *   %zext.2 = extractelement <2 x i32> %call.1, i32 0     --> result
   *   %zext.3 = extractelement <2 x i32> %call.1, i32 1     --> carry
   */
  auto addcPattern3 = m_Cmp(pred, m_Add(m_Instruction(I1), m_Instruction(I2)), m_Instruction(I3));

  if (match(Cmp, addcPattern1) && pred == CmpInst::Predicate::ICMP_EQ && C2->isMinusOne()) {
    IGC_ASSERT(I1);
    for (auto U : I1->users()) {
      Instruction *inst = dyn_cast<Instruction>(U);
      if (isActualAddInstr(inst) && match(inst, addcPattern2) && C1->isOne() && I1 == I2 &&
          ZEI.getType() == I2->getType() && I2->getType()->isIntegerTy(32) && inst->getParent() == ZEI.getParent() &&
          inst->comesBefore(&ZEI)) {
        createAddcIntrinsicPattern(ZEI, I1, C1, I2, *inst);
        return;
      }
    }
  } else if (match(Cmp, addcPattern3) && pred == CmpInst::Predicate::ICMP_ULT && (I1 == I3 || I2 == I3) &&
             ZEI.getType() == I3->getType() && I3->getType()->isIntegerTy(32)) {
    Instruction *inst = dyn_cast<Instruction>(Cmp->getOperand(0));
    if (isActualAddInstr(inst)) {
      createAddcIntrinsicPattern(ZEI, I1, I2, I3, *inst);
      return;
    }
  }

  IRBuilder<> Builder(&ZEI);

  Value *S = Builder.CreateSExt(Cmp, ZEI.getType());
  IGC_ASSERT(S);
  Value *N = Builder.CreateNeg(S);
  IGC_ASSERT(N);
  ZEI.replaceAllUsesWith(N);
  ZEI.eraseFromParent();
}

void GenSpecificPattern::visitIntToPtr(llvm::IntToPtrInst &I) {
  if (ZExtInst *zext = dyn_cast<ZExtInst>(I.getOperand(0))) {
    IRBuilder<> builder(&I);
    Value *newV = builder.CreateIntToPtr(zext->getOperand(0), I.getType());
    I.replaceAllUsesWith(newV);
    I.eraseFromParent();
    return;
  }
  narrowIntToPtrSource(I);
}

// EarlyCSE merges the base truncations so CodeLoopSinking can group the addresses.
void GenSpecificPattern::narrowIntToPtrSource(IntToPtrInst &I) {
  auto *BO = dyn_cast<BinaryOperator>(I.getOperand(0));
  if (!BO || !BO->hasOneUse() || !BO->getType()->isIntegerTy(64))
    return;
  CodeGenContext *Ctx = getAnalysis<CodeGenContextWrapper>().getCodeGenContext();
  // Codegen keeps only the low 32 bits of a 32-bit pointer, so the high source bits don't matter.
  if (Ctx->getRegisterPointerSizeInBits(I.getAddressSpace()) != 32)
    return;
  // The low 32 bits of these results depend only on the low 32 bits of the operands.
  switch (BO->getOpcode()) {
  case Instruction::Add:
  case Instruction::Sub:
  case Instruction::Mul:
  case Instruction::And:
  case Instruction::Or:
  case Instruction::Xor:
    break;
  case Instruction::Shl:
    // An i32 shl by 32 or more is poison, while the i64 result's low 32 bits are zero.
    if (computeKnownBits(BO->getOperand(1), I.getModule()->getDataLayout()).getMaxValue().uge(32))
      return;
    break;
  default:
    return;
  }

  IRBuilder<> Builder(&I);
  Builder.SetCurrentDebugLocation(BO->getDebugLoc());
  Value *LHS = Builder.CreateTrunc(BO->getOperand(0), Builder.getInt32Ty());
  Value *RHS = Builder.CreateTrunc(BO->getOperand(1), Builder.getInt32Ty());
  // Poison-generating flags of the i64 operation may not hold on the narrowed operands.
  Value *Narrowed = Builder.CreateBinOp(BO->getOpcode(), LHS, RHS);
  Narrowed->takeName(BO);
  I.setOperand(0, Narrowed);
  BO->eraseFromParent();
}

void GenSpecificPattern::visitPtrToIntInst(llvm::PtrToIntInst &I) {
  auto &DL = I.getModule()->getDataLayout();

  // With opaque pointers, we might see patterns like this coming from earlier IGC or LLVM passes:
  //   %i2p = inttoptr i64 %x to ptr addrspace(4)
  //   %asc = addrspacecast ptr addrspace(4) %i2p to ptr addrspace(1)
  //   %p2i = ptrtoint ptr addrspace(1) %asc to i64
  // When address spaces and pointer sizes match (e.g. in opaque pointers mode), ptrtoint(addrspacecast(inttoptr(x)))
  // can be simplified to just x, removing redundant instructions.

  Value *PtrOp = I.getOperand(0);

  // Look through addrspacecast.
  Value *CastOp = PtrOp;
  if (AddrSpaceCastInst *ASC = dyn_cast<AddrSpaceCastInst>(PtrOp)) {
    CastOp = ASC->getOperand(0);
  }

  // Check for inttoptr.
  if (IntToPtrInst *I2P = dyn_cast<IntToPtrInst>(CastOp)) {
    Value *IntOp = I2P->getOperand(0);

    unsigned SrcAS = I2P->getType()->getPointerAddressSpace();
    unsigned DstAS = cast<PointerType>(PtrOp->getType())->getPointerAddressSpace();

    // Don't fold if generic address space (AS 4) is used in the addrspacecast. Otherwise, we might modify pointer bits
    // due to tagging.
    if (SrcAS == ADDRESS_SPACE_GENERIC || DstAS == ADDRESS_SPACE_GENERIC) {
      return;
    }

    // Verify pointer sizes are compatible.
    unsigned SrcPtrSize = DL.getPointerSizeInBits(SrcAS);
    unsigned DstPtrSize = DL.getPointerSizeInBits(DstAS);
    unsigned IntOpSize = IntOp->getType()->getIntegerBitWidth();
    unsigned ResultSize = I.getType()->getIntegerBitWidth();

    // If all sizes match, we can directly use the original integer.
    if (SrcPtrSize == DstPtrSize && IntOpSize == ResultSize && IntOpSize == SrcPtrSize) {
      I.replaceAllUsesWith(IntOp);
      I.eraseFromParent();
      return;
    }
  }
}

void GenSpecificPattern::visitTruncInst(llvm::TruncInst &I) {
  auto &DL = I.getModule()->getDataLayout();
  Value *Src = nullptr;
  Value *LHS = nullptr;
  Value *RHS = nullptr;

  if (IGC_IS_FLAG_ENABLED(EnableI64SubLanePattern) && extractI64Lane(I))
    return;

  /*
  from
  %22 = lshr i64 %a, 52
  %23 = trunc i64  %22 to i32
  ==>
  %22 = extractelement <2 x i32> %a, 1
  %23 = lshr i32 %22, 20 //52-32
  */

  using namespace llvm::PatternMatch;
  ConstantInt *CI = nullptr;
  if (match(&I, m_Trunc(m_LShr(m_Value(LHS), m_ConstantInt(CI)))) && I.getType()->isIntegerTy(32) &&
      LHS->getType()->isIntegerTy(64) && CI->getZExtValue() >= 32) {
    auto new_shift_size = (unsigned)CI->getZExtValue() - 32;
    llvm::IRBuilder<> builder(&I);
    VectorType *vec2 = IGCLLVM::FixedVectorType::get(builder.getInt32Ty(), 2);
    Value *new_Val = builder.CreateBitCast(LHS, vec2);
    new_Val = builder.CreateExtractElement(new_Val, builder.getInt32(1));
    if (new_shift_size > 0) {
      new_Val = builder.CreateLShr(new_Val, builder.getInt32(new_shift_size));
    }
    I.replaceAllUsesWith(new_Val);
    I.eraseFromParent();
    return;
  }

  /*
  %i2p = inttoptr i32 %src to ptr addrspace(1)
  %p2i = ptrtoint ptr addrspace(1) %i2p to i64
  %res = trunc i64 %p2i to i32
  ==>
  %res = %src
  */
  if (match(&I, m_Trunc(m_PtrToInt(m_IntToPtr(m_Value(Src)))))) {
    if (I.getType()->isVectorTy())
      return;
    // Ensure types match
    if (Src->getType() != I.getType())
      return;
    auto *P2I = dyn_cast<PtrToIntInst>(I.getOperand(0));
    if (!P2I)
      return;
    auto *I2P = dyn_cast<IntToPtrInst>(P2I->getOperand(0));
    if (!I2P)
      return;
    if (DL.getPointerSizeInBits(I2P->getType()->getPointerAddressSpace()) < I2P->getSrcTy()->getIntegerBitWidth())
      return;
    if (DL.getPointerSizeInBits(P2I->getSrcTy()->getPointerAddressSpace()) != P2I->getType()->getIntegerBitWidth())
      return;
    I.replaceAllUsesWith(Src);
    I.eraseFromParent();
    return;
  }

  /*
  %i2p = inttoptr i32 %src to ptr addrspace(1)
  %p2i = ptrtoint ptr addrspace(1) %i2p to i64
  %add = add i64 %p2i, C
  %res = trunc i64 %add to i32
  ==>
  %res = add i32 %src, C
  */
  if (match(&I, m_Trunc(m_Add(m_PtrToInt(m_IntToPtr(m_Value(Src))), m_Value(RHS))))) {
    if (I.getType()->isVectorTy())
      return;
    // Ensure types match
    if (Src->getType() != I.getType())
      return;
    auto *Add = dyn_cast<Instruction>(I.getOperand(0));
    if (!Add || Add->getOpcode() != Instruction::Add)
      return;
    auto *P2I = dyn_cast<PtrToIntInst>(Add->getOperand(0));
    if (!P2I)
      return;
    auto *I2P = dyn_cast<IntToPtrInst>(P2I->getOperand(0));
    if (!I2P)
      return;
    if (DL.getPointerSizeInBits(I2P->getType()->getPointerAddressSpace()) < I2P->getSrcTy()->getIntegerBitWidth())
      return;
    if (DL.getPointerSizeInBits(P2I->getSrcTy()->getPointerAddressSpace()) != P2I->getType()->getIntegerBitWidth())
      return;
    IRBuilder<> IRB(&I);
    RHS = IRB.CreateTrunc(RHS, I.getType());
    auto *Res = IRB.CreateAdd(Src, RHS);
    I.replaceAllUsesWith(Res);
    I.eraseFromParent();
    return;
  }

  /*
  %s1 = sext i32 %a to i64
  %s2 = sext i32 %b to i64
  %add = add i64 %s1, %s2
  %res = trunc i64 %add to i32
  ==>
  %res = add i32 %a, %b
  */
  if (match(&I, m_Trunc(m_Add(m_SExt(m_Value(LHS)), m_SExt(m_Value(RHS)))))) {
    if (I.getType() != LHS->getType())
      return;
    if (LHS->getType() != RHS->getType())
      return;
    IRBuilder<> IRB(&I);
    auto *Res = IRB.CreateAdd(LHS, RHS);
    I.replaceAllUsesWith(Res);
    I.eraseFromParent();
    return;
  }
}

void GenSpecificPattern::visitFNeg(llvm::UnaryOperator &I) {
  // from
  // %neg = fneg double %1
  // to
  // %neg = fsub double -0.000000e+00, %1
  // vISA have parser which looks for such operation pattern "0 - x"
  // and adds source modifier for this region/value.

  IRBuilder<> builder(&I);
  Value *fsub = nullptr;

  if (IGCLLVM::isBFloatTy(I.getType())) {
    CodeGenContext *Ctx = getAnalysis<CodeGenContextWrapper>().getCodeGenContext();
    if (!Ctx->platform.supportsPureBF())
      return;
  }

  if (!I.getType()->isVectorTy()) {
    fsub = builder.CreateFSub(ConstantFP::get(I.getType(), 0.0f), I.getOperand(0));
  } else {
    uint32_t vectorSize = cast<IGCLLVM::FixedVectorType>(I.getType())->getNumElements();
    fsub = llvm::UndefValue::get(I.getType());

    for (uint32_t i = 0; i < vectorSize; ++i) {
      Value *extract = builder.CreateExtractElement(I.getOperand(0), i);
      Value *extract_fsub = builder.CreateFSub(ConstantFP::get(extract->getType(), 0.0f), extract);
      fsub = builder.CreateInsertElement(fsub, extract_fsub, i);
    }
  }

  I.replaceAllUsesWith(fsub);
}

static cl::opt<bool> overrideEnableSimplifyGEP("override-enable-simplify-gep", cl::init(false), cl::Hidden,
                                               cl::desc("Override enableSimplifyGEP passed on init"));

// Register pass to igc-opt
#define PASS_FLAG3 "igc-const-prop"
#define PASS_DESCRIPTION3 "Custom Const-prop Pass"
#define PASS_CFG_ONLY3 false
#define PASS_ANALYSIS3 false
IGC_INITIALIZE_PASS_BEGIN(IGCConstProp, PASS_FLAG3, PASS_DESCRIPTION3, PASS_CFG_ONLY3, PASS_ANALYSIS3)
IGC_INITIALIZE_PASS_DEPENDENCY(TargetLibraryInfoWrapperPass)
IGC_INITIALIZE_PASS_END(IGCConstProp, PASS_FLAG3, PASS_DESCRIPTION3, PASS_CFG_ONLY3, PASS_ANALYSIS3)

char IGCConstProp::ID = 0;

IGCConstProp::IGCConstProp(bool enableSimplifyGEP)
    : FunctionPass(ID), m_enableSimplifyGEP(enableSimplifyGEP), m_TD(nullptr), m_TLI(nullptr) {
  initializeIGCConstPropPass(*PassRegistry::getPassRegistry());
}

static Constant *GetConstantValue(Type *type, char *rawData) {
  unsigned int size_in_bytes = (unsigned int)type->getPrimitiveSizeInBits() / 8;
  uint64_t returnConstant = 0;
  memcpy_s(&returnConstant, size_in_bytes, rawData, size_in_bytes);
  if (type->isIntegerTy()) {
    return ConstantInt::get(type, returnConstant);
  } else if (type->isFloatingPointTy()) {
    return ConstantFP::get(
        type->getContext(),
        APFloat(type->getFltSemantics(), APInt((unsigned int)type->getPrimitiveSizeInBits(), returnConstant)));
  }
  return nullptr;
}


Constant *IGCConstProp::replaceShaderConstant(Instruction *inst) {
  CodeGenContext *ctx = getAnalysis<CodeGenContextWrapper>().getCodeGenContext();
  ModuleMetaData *modMD = ctx->getModuleMetaData();
  ConstantAddress cl;
  unsigned int &bufIdOrGRFOffset = cl.bufId;
  unsigned int &eltId = cl.eltId;
  unsigned int &size_in_bytes = cl.size;
  bool directBuf = false;
  bool statelessBuf = false;
  bool bindlessBuf = false;
  bool rootconstantBuf = false;
  unsigned int tableOffset = 0;
  if (getConstantAddress(*inst, cl, ctx, directBuf, statelessBuf, bindlessBuf, rootconstantBuf, tableOffset)) {
    if (size_in_bytes) {
      if (modMD->immConstant.data.size() &&
          ((statelessBuf && (bufIdOrGRFOffset == modMD->pushInfo.inlineConstantBufferGRFOffset)) ||
           (directBuf && (bufIdOrGRFOffset == modMD->pushInfo.inlineConstantBufferSlot)))) {
        char *offset = &(modMD->immConstant.data[0]);
        if (eltId >= modMD->immConstant.data.size()) {
          // OOB access to immediate constant buffer should return 0
          return Constant::getNullValue(inst->getType());
        }
        char *pEltValue = nullptr; // Pointer to element value
        if (inst->getType()->isVectorTy()) {
          Type *srcEltTy = cast<VectorType>(inst->getType())->getElementType();
          uint32_t srcNElts = (uint32_t)cast<IGCLLVM::FixedVectorType>(inst->getType())->getNumElements();
          uint32_t eltSize_in_bytes = (unsigned int)srcEltTy->getPrimitiveSizeInBits() / 8;
          IRBuilder<> builder(inst);
          Value *vectorValue = UndefValue::get(inst->getType());
          for (uint i = 0; i < srcNElts; i++) {
            pEltValue = offset + eltId + (i * eltSize_in_bytes);
            vectorValue =
                builder.CreateInsertElement(vectorValue, GetConstantValue(srcEltTy, pEltValue), builder.getInt32(i));
          }
          return dyn_cast<Constant>(vectorValue);
        } else {
          pEltValue = offset + eltId;
          return GetConstantValue(inst->getType(), pEltValue);
        }
      }
    }
  }
  return nullptr;
}

Constant *IGCConstProp::ConstantFoldCallInstruction(CallInst *inst) {
  IGCConstantFolder constantFolder;
  Constant *C = nullptr;
  if (inst) {
    // IGCConstantFolder casts to ConstantInt/ConstantFP, so skip other constants (e.g. ConstantExpr).
    auto getFoldableOperand = [inst](unsigned idx) -> Constant * {
      Value *V = inst->getOperand(idx);
      return isa<ConstantInt, ConstantFP, UndefValue>(V) ? cast<Constant>(V) : nullptr;
    };
    Constant *C0 = getFoldableOperand(0);
    EOPCODE igcop = GetOpCode(inst);

    switch (igcop) {
    case llvm_gradientXfine: {
      if (C0) {
        C = constantFolder.CreateGradientXFine(C0);
      }
    } break;
    case llvm_gradientYfine: {
      if (C0) {
        C = constantFolder.CreateGradientYFine(C0);
      }
    } break;
    case llvm_gradientX: {
      if (C0) {
        C = constantFolder.CreateGradientX(C0);
      }
    } break;
    case llvm_gradientY: {
      if (C0) {
        C = constantFolder.CreateGradientY(C0);
      }
    } break;
    case llvm_rsq: {
      if (C0) {
        C = constantFolder.CreateRsq(C0);
      }
    } break;
    case llvm_roundne: {
      if (C0) {
        C = constantFolder.CreateRoundNE(C0);
      }
    } break;
    case llvm_fsat: {
      if (C0) {
        C = constantFolder.CreateFSat(C0);
      }
    } break;
    case llvm_fptrunc_rte: {
      if (C0) {
        C = constantFolder.CreateFPTrunc(C0, inst->getType(), llvm::APFloatBase::rmNearestTiesToEven);
      }
    } break;
    case llvm_fptrunc_rtz: {
      if (C0) {
        C = constantFolder.CreateFPTrunc(C0, inst->getType(), llvm::APFloatBase::rmTowardZero);
      }
    } break;
    case llvm_fptrunc_rtp: {
      if (C0) {
        C = constantFolder.CreateFPTrunc(C0, inst->getType(), llvm::APFloatBase::rmTowardPositive);
      }
    } break;
    case llvm_fptrunc_rtn: {
      if (C0) {
        C = constantFolder.CreateFPTrunc(C0, inst->getType(), llvm::APFloatBase::rmTowardNegative);
      }
    } break;
    case llvm_f32tof16_rtz: {
      if (C0) {
        C = constantFolder.CreateFPTrunc(C0, Type::getHalfTy(inst->getContext()), llvm::APFloatBase::rmTowardZero);
        if (!C)
          break;
        C = constantFolder.CreateBitCast(C, Type::getInt16Ty(inst->getContext()));
        C = constantFolder.CreateZExtOrBitCast(C, Type::getInt32Ty(inst->getContext()));
        C = constantFolder.CreateBitCast(C, inst->getType());
      }
    } break;
    case llvm_fadd_rtz: {
      Constant *C1 = getFoldableOperand(1);
      if (C0 && C1) {
        C = constantFolder.CreateFAdd(C0, C1, llvm::APFloatBase::rmTowardZero);
      }
    } break;
    case llvm_fmul_rtz: {
      Constant *C1 = getFoldableOperand(1);
      if (C0 && C1) {
        C = constantFolder.CreateFMul(C0, C1, llvm::APFloatBase::rmTowardZero);
      }
    } break;
    case llvm_ubfe: {
      Constant *C1 = getFoldableOperand(1);
      Constant *C2 = getFoldableOperand(2);
      if (C0 && IGCLLVM::Constant::isNullValue(C0)) {
        C = llvm::ConstantInt::get(inst->getType(), 0);
      } else if (C0 && C1 && C2) {
        C = constantFolder.CreateUbfe(C0, C1, C2);
      }
    } break;
    case llvm_ibfe: {
      Constant *C1 = getFoldableOperand(1);
      Constant *C2 = getFoldableOperand(2);
      if (C0 && IGCLLVM::Constant::isNullValue(C0)) {
        C = llvm::ConstantInt::get(inst->getType(), 0);
      } else if (C0 && C1 && C2) {
        C = constantFolder.CreateIbfe(C0, C1, C2);
      }
    } break;
    case llvm_canonicalize: {
      // If the instruction should be emitted anyway, then remove the condition.
      // Please, be aware of the fact that clients can understand the term canonical FP value in other way.
      if (C0) {
        CompOptions &compOpt = getAnalysis<CodeGenContextWrapper>().getCodeGenContext()->getModuleMetaData()->compOpt;
        bool flushVal = ::IGC::isDenormFlushed(compOpt.FloatDenormMode16) && inst->getType()->isHalfTy();
        flushVal = flushVal || (::IGC::isDenormFlushed(compOpt.FloatDenormMode32) && inst->getType()->isFloatTy());
        flushVal = flushVal || (::IGC::isDenormFlushed(compOpt.FloatDenormMode64) && inst->getType()->isDoubleTy());
        C = constantFolder.CreateCanonicalize(C0, flushVal);
      }
    } break;
    case llvm_fbh: {
      if (C0) {
        C = constantFolder.CreateFirstBitHi(C0);
      }
    } break;
    case llvm_fbh_shi: {
      if (C0) {
        C = constantFolder.CreateFirstBitShi(C0);
      }
    } break;
    case llvm_fbl: {
      if (C0) {
        C = constantFolder.CreateFirstBitLo(C0);
      }
    } break;
    case llvm_bfrev: {
      if (C0) {
        C = constantFolder.CreateBfrev(C0);
      }
    } break;
    case llvm_bfi: {
      Constant *C1 = getFoldableOperand(1);
      Constant *C2 = getFoldableOperand(2);
      Constant *C3 = getFoldableOperand(3);
      if (C0 && IGCLLVM::Constant::isNullValue(C0) && C3) {
        C = C3;
      } else if (C0 && C1 && C2 && C3) {
        C = constantFolder.CreateBfi(C0, C1, C2, C3);
      }
    } break;
    default:
      break;
    }
  }
  return C;
}

// constant fold the following code for any index:
//
// %95 = extractelement <4 x i16> <i16 3, i16 16, i16 21, i16 39>, i32 %94
// %96 = icmp eq i16 %95, 0
//
Constant *IGCConstProp::ConstantFoldCmpInst(CmpInst *CI) {
  // Only handle scalar result.
  if (CI->getType()->isVectorTy())
    return nullptr;

  Value *LHS = CI->getOperand(0);
  Value *RHS = CI->getOperand(1);
  if (!isa<Constant>(RHS) && CI->isCommutative())
    std::swap(LHS, RHS);
  if (!isa<ConstantInt>(RHS) && !isa<ConstantFP>(RHS))
    return nullptr;

  auto EEI = dyn_cast<ExtractElementInst>(LHS);
  if (EEI && isa<Constant>(EEI->getVectorOperand())) {
    bool AllTrue = true, AllFalse = true;
    auto VecOpnd = cast<Constant>(EEI->getVectorOperand());
    unsigned N = (unsigned)cast<IGCLLVM::FixedVectorType>(VecOpnd->getType())->getNumElements();
    for (unsigned i = 0; i < N; ++i) {
      Constant *const Opnd = VecOpnd->getAggregateElement(i);
      IGC_ASSERT_MESSAGE(nullptr != Opnd, "null entry");

      if (isa<UndefValue>(Opnd))
        continue;
      Constant *Result = ConstantFoldCompareInstOperands(CI->getPredicate(), Opnd, cast<Constant>(RHS),
                                                         CI->getFunction()->getParent()->getDataLayout());
      if (!Result)
        return nullptr;
      if (!Result->isAllOnesValue())
        AllTrue = false;
      if (!Result->isNullValue())
        AllFalse = false;
    }

    if (AllTrue) {
      return ConstantInt::getTrue(CI->getType());
    } else if (AllFalse) {
      return ConstantInt::getFalse(CI->getType());
    }
  }

  return nullptr;
}

// constant fold the following code for any index:
//
// %93 = insertelement  <4 x float> <float 1.0, float 1.0, float 1.0, float 1.0>, float %v7.w_, i32 0
// %95 = extractelement <4 x float> %93, i32 1
//
// constant fold the selection of the same value in a vector component, e.g.:
// %Temp - 119.i.i.v.v = select i1 %Temp - 118.i.i, <2 x i32> <i32 0, i32 17>, <2 x i32> <i32 4, i32 17>
// %scalar9 = extractelement <2 x i32> %Temp - 119.i.i.v.v, i32 1
//
Constant *IGCConstProp::ConstantFoldExtractElement(ExtractElementInst *EEI) {

  Constant *EltIdx = dyn_cast<Constant>(EEI->getIndexOperand());
  if (EltIdx) {
    if (isa<InsertElementInst>(EEI->getVectorOperand())) {
      // try to find the constant from a chain of InsertElement
      if (auto *Idx = dyn_cast<ConstantInt>(EltIdx)) {
        unsigned NumElts = cast<IGCLLVM::FixedVectorType>(EEI->getVectorOperandType())->getNumElements();
        // Before LLVM 19, findScalarElement returns undef, not poison, for an out-of-range index.
        if (Idx->getValue().uge(NumElts))
          return PoisonValue::get(EEI->getType());
        unsigned Lane = (unsigned)Idx->getZExtValue();
        if (auto *EltVal = dyn_cast_or_null<Constant>(findScalarElement(EEI->getVectorOperand(), Lane)))
          return EltVal;
      }
    } else if (SelectInst *sel = dyn_cast<SelectInst>(EEI->getVectorOperand())) {
      Value *vec0 = sel->getOperand(1);
      Value *vec1 = sel->getOperand(2);

      IGC_ASSERT(vec0->getType() == vec1->getType());

      if (isa<ConstantDataVector>(vec0) && isa<ConstantDataVector>(vec1)) {
        ConstantDataVector *cvec0 = cast<ConstantDataVector>(vec0);
        ConstantDataVector *cvec1 = cast<ConstantDataVector>(vec1);
        Constant *cval0 = cvec0->getAggregateElement(EltIdx);
        Constant *cval1 = cvec1->getAggregateElement(EltIdx);

        if (cval0 == cval1) {
          return cval0;
        }
      }
    }
  }
  return nullptr;
}

//  simplifyAdd() push any constants to the top of a sequence of Add instructions,
//  which makes CSE/GVN to do a better job.  For example,
//      (((A + 8) + B) + C) + 15
//  will become
//      ((A + B) + C) + 23
//  Note that the order of non-constant values remain unchanged throughout this
//  transformation.
//  (This was added to remove redundant loads. If the
//  the future LLVM does better job on this (reassociation), we should use LLVM's
//  instead.)
bool IGCConstProp::simplifyAdd(BinaryOperator *BO) {
  // Only handle Add
  if (BO->getOpcode() != Instruction::Add) {
    return false;
  }

  Value *LHS = BO->getOperand(0);
  Value *RHS = BO->getOperand(1);
  bool changed = false;
  if (BinaryOperator *LBO = dyn_cast<BinaryOperator>(LHS)) {
    if (simplifyAdd(LBO)) {
      changed = true;
    }
  }
  if (BinaryOperator *RBO = dyn_cast<BinaryOperator>(RHS)) {
    if (simplifyAdd(RBO)) {
      changed = true;
    }
  }

  // Refresh LHS and RHS
  LHS = BO->getOperand(0);
  RHS = BO->getOperand(1);
  BinaryOperator *LHSbo = dyn_cast<BinaryOperator>(LHS);
  BinaryOperator *RHSbo = dyn_cast<BinaryOperator>(RHS);
  bool isLHSAdd = LHSbo && LHSbo->getOpcode() == Instruction::Add;
  bool isRHSAdd = RHSbo && RHSbo->getOpcode() == Instruction::Add;
  IRBuilder<> Builder(BO);
  if (isLHSAdd && isRHSAdd) {
    Value *A = LHSbo->getOperand(0);
    Value *B = LHSbo->getOperand(1);
    Value *C = RHSbo->getOperand(0);
    Value *D = RHSbo->getOperand(1);

    ConstantInt *C0 = dyn_cast<ConstantInt>(B);
    ConstantInt *C1 = dyn_cast<ConstantInt>(D);

    if (C0 || C1) {
      Value *R = nullptr;
      if (C0 && C1) {
        Value *newC = ConstantFoldBinaryOpOperands(Instruction::Add, C0, C1, *m_TD);
        R = Builder.CreateAdd(A, C);
        R = Builder.CreateAdd(R, newC);
      } else if (C0) {
        R = Builder.CreateAdd(A, RHS);
        R = Builder.CreateAdd(R, B);
      } else { // C1 is not nullptr
        R = Builder.CreateAdd(LHS, C);
        R = Builder.CreateAdd(R, D);
      }
      BO->replaceAllUsesWith(R);
      return true;
    }
  } else if (isLHSAdd) {
    Value *A = LHSbo->getOperand(0);
    Value *B = LHSbo->getOperand(1);
    Value *C = RHS;

    ConstantInt *C0 = dyn_cast<ConstantInt>(B);
    ConstantInt *C1 = dyn_cast<ConstantInt>(C);

    if (C0 && C1) {
      Value *newC = ConstantFoldBinaryOpOperands(Instruction::Add, C0, C1, *m_TD);
      Value *R = Builder.CreateAdd(A, newC);
      BO->replaceAllUsesWith(R);
      return true;
    }
    if (C0) {
      Value *R = Builder.CreateAdd(A, C);
      R = Builder.CreateAdd(R, B);
      BO->replaceAllUsesWith(R);
      return true;
    }
  } else if (isRHSAdd) {
    Value *A = LHS;
    Value *B = RHSbo->getOperand(0);
    Value *C = RHSbo->getOperand(1);

    ConstantInt *C0 = dyn_cast<ConstantInt>(A);
    ConstantInt *C1 = dyn_cast<ConstantInt>(C);

    if (C0 && C1) {
      Value *newC = ConstantFoldBinaryOpOperands(Instruction::Add, C0, C1, *m_TD);
      Value *R = Builder.CreateAdd(B, newC);
      BO->replaceAllUsesWith(R);
      return true;
    }
    if (C0) {
      Value *R = Builder.CreateAdd(RHS, A);
      BO->replaceAllUsesWith(R);
      return true;
    }
    if (C1) {
      Value *R = Builder.CreateAdd(A, B);
      R = Builder.CreateAdd(R, C);
      BO->replaceAllUsesWith(R);
      return true;
    }
  } else {
    if (ConstantInt *CLHS = dyn_cast<ConstantInt>(LHS)) {
      if (ConstantInt *CRHS = dyn_cast<ConstantInt>(RHS)) {
        Value *newC = ConstantFoldBinaryOpOperands(Instruction::Add, CLHS, CRHS, *m_TD);
        BO->replaceAllUsesWith(newC);
        return true;
      }

      // Constant is kept as RHS
      Value *R = Builder.CreateAdd(RHS, LHS);
      BO->replaceAllUsesWith(R);
      return true;
    }
  }
  return changed;
}

bool IGCConstProp::simplifyGEP(GetElementPtrInst *GEP) {
  bool changed = false;
  for (int i = 0; i < (int)GEP->getNumIndices(); ++i) {
    Value *Index = GEP->getOperand(i + 1);
    BinaryOperator *BO = dyn_cast<BinaryOperator>(Index);
    if (!BO || BO->getOpcode() != Instruction::Add) {
      continue;
    }
    if (simplifyAdd(BO)) {
      changed = true;
    }
  }
  return changed;
}

/**
 * the following code is essentially a copy of llvm copy-prop code with one little
 * addition for shader-constant replacement.
 *
 * we don't have to do this if llvm version uses a virtual function in place of calling
 * ConstantFoldInstruction.
 */
bool IGCConstProp::runOnFunction(Function &F) {
  module = F.getParent();
  // Initialize the worklist to all of the instructions ready to process...
  llvm::SetVector<Instruction *> WorkList;
  bool Changed = false;
  bool NotClosed;
  do // Fold constants until closure
  {
    NotClosed = false;
    for (inst_iterator i = inst_begin(F), e = inst_end(F); i != e; ++i) {
      WorkList.insert(&*i);
    }
    m_TD = &F.getParent()->getDataLayout();
    m_TLI = &getAnalysis<TargetLibraryInfoWrapperPass>().getTLI();
    while (!WorkList.empty()) {
      Instruction *I = WorkList.pop_back_val(); // Get an element from the worklist...
      if (I->use_empty())                       // Don't muck with dead instructions...
      {
        continue;
      }
      Constant *C = nullptr;
      C = ConstantFoldInstruction(I, *m_TD, m_TLI);

      if (!C && isa<CallInst>(I)) {
        C = ConstantFoldCallInstruction(cast<CallInst>(I));
      }

      // replace shader-constant load with the known value
      if (!C && isa<LoadInst>(I)) {
        C = replaceShaderConstant(cast<LoadInst>(I));
      }
      if (!C && isa<CmpInst>(I)) {
        C = ConstantFoldCmpInst(cast<CmpInst>(I));
      }
      if (!C && isa<ExtractElementInst>(I)) {
        C = ConstantFoldExtractElement(cast<ExtractElementInst>(I));
      }

      if (C) {
        // Add all of the users of this instruction to the worklist, they might
        // be constant propagatable now...
        for (auto UI = I->user_begin(), UE = I->user_end(); UI != UE; ++UI) {
          WorkList.insert(cast<Instruction>(*UI));
        }

        // Replace all of the uses of a variable with uses of the constant.
        I->replaceAllUsesWith(C);

        // Remove the dead instruction.
        I->eraseFromParent();

        // We made a change to the function...
        Changed = NotClosed = true;

        // I is erased, continue to the next one.
        continue;
      }

      if (GetElementPtrInst *GEP = dyn_cast<GetElementPtrInst>(I)) {
        if ((m_enableSimplifyGEP || overrideEnableSimplifyGEP) && simplifyGEP(GEP)) {
          Changed = NotClosed = true;
        }
      }
    }
  } while (NotClosed);
  return Changed;
}

static bool isICBOffseted(llvm::LoadInst *inst, uint offset, uint &offsetIntoMergedBuffer) {
  Value *ptrVal = inst->getPointerOperand();
  std::vector<Value *> srcInstList;
  IGC::TracePointerSource(ptrVal, false, true, true, srcInstList);
  if (srcInstList.size()) {
    CallInst *inst = dyn_cast<CallInst>(srcInstList.back());
    GenIntrinsicInst *genIntr = inst ? dyn_cast<GenIntrinsicInst>(inst) : nullptr;
    if (!genIntr || (genIntr->getIntrinsicID() != GenISAIntrinsic::GenISA_RuntimeValue))
      return false;

    // ICB may contain multiple ICBs merged into one
    // find getelementptr after GenISA_RuntimeValue to find offset to needed ICB in merged ICB
    if (srcInstList.size() >= 2) {
      GetElementPtrInst *gep = dyn_cast<GetElementPtrInst>(srcInstList[srcInstList.size() - 2]);

      if (gep && gep->getNumOperands() == 2 && gep->getOperand(0) == genIntr &&
          genIntr->getType() ==
              IGCLLVM::PointerType::get(Type::getInt8Ty(inst->getContext()), ADDRESS_SPACE_CONSTANT)) {
        llvm::ConstantInt *ci = dyn_cast<llvm::ConstantInt>(gep->getOperand(1));

        if (ci)
          offsetIntoMergedBuffer = (uint)ci->getZExtValue();
      }
    }

    llvm::ConstantInt *ci = dyn_cast<llvm::ConstantInt>(inst->getOperand(0));
    return ci && (uint)ci->getZExtValue() == offset;
  }

  return false;
}

namespace {

class ClampICBOOBAccess : public FunctionPass {
public:
  static char ID;
  ClampICBOOBAccess() : FunctionPass(ID) { initializeClampICBOOBAccessPass(*PassRegistry::getPassRegistry()); }
  virtual llvm::StringRef getPassName() const { return "Clamp ICB OOB Access"; }
  virtual bool runOnFunction(Function &F);
  virtual void getAnalysisUsage(llvm::AnalysisUsage &AU) const {
    AU.setPreservesCFG();
    AU.addRequired<CodeGenContextWrapper>();
  }
};

} // namespace

char ClampICBOOBAccess::ID = 0;
FunctionPass *IGC::createClampICBOOBAccess() { return new ClampICBOOBAccess(); }

IGC_INITIALIZE_PASS_BEGIN(ClampICBOOBAccess, "ClampICBOOBAccess", "ClampICBOOBAccess", false, false)
IGC_INITIALIZE_PASS_END(ClampICBOOBAccess, "ClampICBOOBAccess", "ClampICBOOBAccess", false, false)

bool ClampICBOOBAccess::runOnFunction(Function &F) {
  CodeGenContext *ctx = getAnalysis<CodeGenContextWrapper>().getCodeGenContext();
  ModuleMetaData *modMD = ctx->getModuleMetaData();
  IGCLLVM::IRBuilder<> m_builder(*F.getParent());
  bool changed = false;

  for (auto &BB : F) {
    for (auto BI = BB.begin(), BE = BB.end(); BI != BE;) {
      if (llvm::LoadInst *inst = llvm::dyn_cast<llvm::LoadInst>(&(*BI++))) {
        unsigned offsetIntoMergedBuffer = 0;

        if (isICBOffseted(inst, modMD->pushInfo.inlineConstantBufferOffset, offsetIntoMergedBuffer)) {
          Value *ptrVal = inst->getPointerOperand();

          if (GetElementPtrInst *gep = dyn_cast<GetElementPtrInst>(ptrVal)) {
            if (gep->getNumOperands() != 3) {
              continue;
            }

            Type *eleType = gep->getSourceElementType();
            if (!eleType->isArrayTy() ||
                !(eleType->getArrayElementType()->isFloatTy() || eleType->getArrayElementType()->isIntegerTy(32))) {
              continue;
            }

            // Want to compare index into ICB to ensure index doesn't go past the size of the ICB
            // If it does clamp to some index where a zero is stored
            m_builder.SetInsertPoint(gep);
            uint64_t arrSize = gep->getSourceElementType()->getArrayNumElements();
            Value *eltIdx = gep->getOperand(2);
            Value *isOOB =
                m_builder.CreateICmp(ICmpInst::ICMP_UGE, eltIdx, llvm::ConstantInt::get(eltIdx->getType(), arrSize));
            unsigned zeroIndex = modMD->immConstant.zeroIdxs[offsetIntoMergedBuffer];
            Value *eltIdxClampped =
                m_builder.CreateSelect(isOOB, llvm::ConstantInt::get(eltIdx->getType(), zeroIndex), eltIdx);

            gep->replaceUsesOfWith(eltIdx, eltIdxClampped);

            changed = true;
          }
        }
      }
    }
  }

  return changed;
}

namespace {

struct CompressionResult {
  // Storage configuration
  uint32_t uniqueDwords;              // Number of unique dword values found
  uint32_t bitsPerIndex;              // Bits needed per index (1, 2, 4)
  std::vector<uint32_t> uniqueValues; // The actual unique dword values
};

class IGCIndirectICBPropagaion : public FunctionPass {
public:
  static char ID;
  static constexpr unsigned ELT_SIZE = sizeof(uint32_t);
  uint32_t getMaxImmConstantSizePushed(const CPlatform &platform) const;
  std::optional<uint32_t> getMaxStorageWhenStoringUniqueValues(const std::vector<char> &data,
                                                               CompressionResult &compressionResult);
  void replaceExtractElementsWithCompressedFetches(std::vector<ExtractElementInst *> &largeExtractElements,
                                                   llvm::IRBuilder<> &builder, const std::vector<char> &fullData,
                                                   const CompressionResult &compressionResult);

  IGCIndirectICBPropagaion() : FunctionPass(ID) {
    initializeIGCIndirectICBPropagaionPass(*PassRegistry::getPassRegistry());
  }
  virtual llvm::StringRef getPassName() const { return "Indirect ICB Propagation"; }
  virtual bool runOnFunction(Function &F);
  virtual void getAnalysisUsage(llvm::AnalysisUsage &AU) const {
    AU.setPreservesCFG();
    AU.addRequired<CodeGenContextWrapper>();
  }
};

} // namespace

char IGCIndirectICBPropagaion::ID = 0;
FunctionPass *IGC::createIGCIndirectICBPropagaionPass() { return new IGCIndirectICBPropagaion(); }

/// Gets the maximum immediate constant size that can be pushed for the current target.
/// @return Maximum size in bytes for immediate constants based on target configuration
uint32_t IGCIndirectICBPropagaion::getMaxImmConstantSizePushed([[maybe_unused]] const CPlatform &platform) const {
  return IGC_GET_FLAG_VALUE(MaxImmConstantSizePushed);
}

std::optional<uint32_t>
IGCIndirectICBPropagaion::getMaxStorageWhenStoringUniqueValues(const std::vector<char> &data,
                                                               CompressionResult &compressionResult) {
  if (data.empty() || (data.size() % ELT_SIZE != 0)) {
    return std::nullopt;
  }

  const uint32_t numValues = data.size() / ELT_SIZE;
  if (numValues == 0) {
    return std::nullopt;
  }

  // Extract unique 32-bit values
  std::set<uint32_t> uniqueValues;
  for (uint32_t i = 0; i < numValues; ++i) {
    uint32_t value;
    std::memcpy(&value, &data[i * ELT_SIZE], ELT_SIZE);
    uniqueValues.insert(value);
  }
  uint32_t numUniqueValues = uniqueValues.size();
  if (numUniqueValues == 0) {
    return std::nullopt;
  }
  unsigned bitsPerIndex = 0;
  // Only consider 1, 2, or 4 bits per index to avoid
  // division etc when unpacking indices.
  if (numUniqueValues <= 2) {
    bitsPerIndex = 1;
  } else if (numUniqueValues <= 4) {
    bitsPerIndex = 2;
  } else if (numUniqueValues <= 16) {
    bitsPerIndex = 4;
  } else
    return std::nullopt; // Conservatively decide promotion benefits aren't attractive

  // Preserve calculated information
  compressionResult.uniqueDwords = numUniqueValues;
  compressionResult.bitsPerIndex = bitsPerIndex;
  compressionResult.uniqueValues.assign(uniqueValues.begin(), uniqueValues.end());

  // Calculate storage needed for unique values + indices
  uint32_t storageForUniqueValues = numUniqueValues * ELT_SIZE;
  uint32_t totalBitsForIndices = numValues * bitsPerIndex;
  uint32_t storageForIndices = divideCeil(totalBitsForIndices, 8); // Round up to nearest byte
  uint32_t totalStorage = storageForUniqueValues + storageForIndices;
  return totalStorage;
}

void IGCIndirectICBPropagaion::replaceExtractElementsWithCompressedFetches(
    std::vector<ExtractElementInst *> &largeExtractElements, llvm::IRBuilder<> &builder,
    const std::vector<char> &fullData, const CompressionResult &compressionResult) {
  if (largeExtractElements.empty()) {
    return;
  }

  // 1. Create the unique values table as a constant vector
  auto firstElt = largeExtractElements[0];

  Type *valueType = firstElt->getType();
  std::vector<Constant *> uniqueValueConstants;
  for (uint32_t val : compressionResult.uniqueValues) {
    if (valueType->isFloatTy()) {
      float floatVal;
      std::memcpy(&floatVal, &val, sizeof(float));
      uniqueValueConstants.push_back(ConstantFP::get(valueType, floatVal));
    } else {
      uniqueValueConstants.push_back(ConstantInt::get(valueType, val));
    }
  }
  Constant *uniqueValuesTable = ConstantVector::get(uniqueValueConstants);

  // 2. Create the packed index table
  unsigned bitsPerIndex = compressionResult.bitsPerIndex;
  const uint32_t numValues = fullData.size() / ELT_SIZE;
  std::vector<uint32_t> packedIndices;
  uint32_t currentDWord = 0;
  int bitsUsed = 0;

  // Finding index for each value
  std::map<uint32_t, uint32_t> valueToIndexMap;
  for (uint32_t i = 0; i < compressionResult.uniqueValues.size(); ++i) {
    valueToIndexMap[compressionResult.uniqueValues[i]] = i;
  }

  // Pack indices into dwords
  for (uint32_t i = 0; i < numValues; ++i) {
    uint32_t value;
    std::memcpy(&value, &fullData[i * ELT_SIZE], ELT_SIZE);
    uint32_t index = valueToIndexMap[value];

    currentDWord |= (index << bitsUsed);
    bitsUsed += bitsPerIndex;

    if (bitsUsed >= 32) {
      // Should not happen as we only use 1, 2, or 4 bits per index
      IGC_ASSERT_MESSAGE(bitsUsed == 32, "Packed index exceeded 32 bits: invalid bitsPerIndex value");

      packedIndices.push_back(currentDWord);
      bitsUsed = 0;
      currentDWord = 0;
    }
  }
  if (bitsUsed > 0) {
    // Add the last partially filled dword
    packedIndices.push_back(currentDWord);
  }
  Constant *packedIndicesTable = ConstantDataVector::get(builder.getContext(), packedIndices);

  // 3. Process each extract element instruction
  unsigned indicesPerDWord = 32 / bitsPerIndex;
  bool useSingleDWord = (packedIndices.size() == 1);

  for (ExtractElementInst *elt : largeExtractElements) {
    builder.SetInsertPoint(elt);
    Value *originalIndex = elt->getIndexOperand();
    Type *originalIndexType = originalIndex->getType();

    Value *finalIndex;
    // The following invariants are guaranteed by getMaxStorageWhenStoringUniqueValues,
    // which only sets bitsPerIndex to 1, 2, or 4. Thus, bitsPerIndex and indicesPerDWord
    // are always powers of two here.
    IGC_ASSERT_MESSAGE(iSTD::IsPowerOfTwo(bitsPerIndex), "bitsPerIndex must be power-of-two!");
    IGC_ASSERT_MESSAGE(iSTD::IsPowerOfTwo(indicesPerDWord), "indicesPerDWord must be power-of-two!");

    Value *packedDWord = nullptr;
    Value *positionInDWord = nullptr;
    if (useSingleDWord) {
      // Extract from the single dword
      packedDWord = builder.CreateExtractElement(packedIndicesTable, builder.getInt32(0));
      positionInDWord = originalIndex;
    } else {
      // Find the dword and position within it
      // dword = originalIndex / indicesPerDword (power-of-2)
      unsigned dwordIndexShift = Log2_32(indicesPerDWord);
      Value *dwordIndex =
          builder.CreateLShr(originalIndex, builder.getIntN(originalIndexType->getIntegerBitWidth(), dwordIndexShift));
      packedDWord = builder.CreateExtractElement(packedIndicesTable, dwordIndex);

      // Find position in dword by doing originalIndex % indicesPerDword
      positionInDWord = builder.CreateAnd(
          originalIndex, builder.getIntN(originalIndexType->getIntegerBitWidth(), indicesPerDWord - 1));
    }
    Value *positionInDWord32 = positionInDWord;
    if (positionInDWord->getType()->isIntegerTy(64)) {
      positionInDWord32 = builder.CreateTrunc(positionInDWord, builder.getInt32Ty());
    }
    // ShiftAmount = positionInDWord * bitsPerIndex
    unsigned bitsPerIndexShift = Log2_32(bitsPerIndex);
    Value *shiftAmount = builder.CreateShl(positionInDWord32, builder.getInt32(bitsPerIndexShift));
    Value *shiftedValue = builder.CreateLShr(packedDWord, shiftAmount);
    uint32_t mask = BITMASK(bitsPerIndex);
    finalIndex = builder.CreateAnd(shiftedValue, builder.getInt32(mask));

    // Use this to fetch from unique values table
    Value *newValue = builder.CreateExtractElement(uniqueValuesTable, finalIndex);
    elt->replaceAllUsesWith(newValue);
    elt->eraseFromParent();
  }
}

bool IGCIndirectICBPropagaion::runOnFunction(Function &F) {
  CodeGenContext *ctx = getAnalysis<CodeGenContextWrapper>().getCodeGenContext();
  ModuleMetaData *modMD = ctx->getModuleMetaData();
  auto maxImmConstantSizePushedLimit = getMaxImmConstantSizePushed(ctx->platform);
  auto storageNeeded = modMD->immConstant.data.size();
  std::vector<ExtractElementInst *> largeExtractElements;
  bool enableCompression = false;
  CompressionResult compressionResult = {};

  unsigned compressionThreshold = IGC_GET_FLAG_VALUE(MinCompressionThreshold);

  if (ctx->platform.supportsVRT() && ((int)compressionThreshold < 100) && modMD->immConstant.sizes.size() == 1) {
    std::optional<uint32_t> optionalCompressedSize =
        getMaxStorageWhenStoringUniqueValues(modMD->immConstant.data, compressionResult);
    if (optionalCompressedSize.has_value() && optionalCompressedSize.value() > 0 &&
        static_cast<size_t>(optionalCompressedSize.value()) < storageNeeded) {
      auto compressionEfficiency =
          static_cast<double>(modMD->immConstant.data.size() - optionalCompressedSize.value()) * 100.0 /
          modMD->immConstant.data.size();
      if (compressionEfficiency > compressionThreshold) {
        storageNeeded = static_cast<size_t>(optionalCompressedSize.value());
        enableCompression = true;
      }
    }
  }

  if (modMD->immConstant.data.size() && storageNeeded <= maxImmConstantSizePushedLimit) {
    IGCLLVM::IRBuilder<> m_builder(*F.getParent());

    for (auto &BB : F) {
      for (auto BI = BB.begin(), BE = BB.end(); BI != BE;) {
        if (llvm::LoadInst *inst = llvm::dyn_cast<llvm::LoadInst>(&(*BI++))) {
          unsigned as = inst->getPointerAddressSpace();
          bool directBuf = false;
          unsigned bufId = 0;
          unsigned offsetIntoMergedBuffer = 0;
          BufferType bufType = IGC::DecodeAS4GFXResource(as, directBuf, bufId);
          bool bICBNoOffset =
              (IGC::INVALID_CONSTANT_BUFFER_INVALID_ADDR == modMD->pushInfo.inlineConstantBufferOffset &&
               bufType == CONSTANT_BUFFER && directBuf && bufId == modMD->pushInfo.inlineConstantBufferSlot);
          bool bICBOffseted =
              (IGC::INVALID_CONSTANT_BUFFER_INVALID_ADDR != modMD->pushInfo.inlineConstantBufferOffset &&
               ADDRESS_SPACE_CONSTANT == as &&
               isICBOffseted(inst, modMD->pushInfo.inlineConstantBufferOffset, offsetIntoMergedBuffer));
          if (bICBNoOffset || bICBOffseted) {
            Value *ptrVal = inst->getPointerOperand();
            Value *eltPtr = nullptr;
            Value *eltIdx = nullptr;
            if (IntToPtrInst *i2p = dyn_cast<IntToPtrInst>(ptrVal)) {
              eltPtr = i2p->getOperand(0);
            } else if (GetElementPtrInst *gep = dyn_cast<GetElementPtrInst>(ptrVal)) {
              if (gep->getNumOperands() != 3) {
                continue;
              }

              Type *eleType = gep->getSourceElementType();
              if (!eleType->isArrayTy() ||
                  !(eleType->getArrayElementType()->isFloatTy() || eleType->getArrayElementType()->isIntegerTy(32))) {
                continue;
              }

              eltIdx = gep->getOperand(2);
            } else {
              continue;
            }

            m_builder.SetInsertPoint(inst);

            unsigned int size_in_bytes = (unsigned int)inst->getType()->getPrimitiveSizeInBits() / 8;
            if (size_in_bytes) {
              uint maxImmConstantSizePushed = !modMD->immConstant.sizes.empty()
                                                  ? modMD->immConstant.sizes[offsetIntoMergedBuffer]
                                                  : modMD->immConstant.data.size();
              char *offset = &(modMD->immConstant.data[0]) + offsetIntoMergedBuffer;
              Value *ICBbuffer = UndefValue::get(
                  IGCLLVM::FixedVectorType::get(inst->getType(), maxImmConstantSizePushed / size_in_bytes));
              Value *ICBvalue = nullptr;
              if (inst->getType()->isFloatTy()) {
                float returnConstant = 0;
                for (unsigned int i = 0; i < maxImmConstantSizePushed; i += size_in_bytes) {
                  memcpy_s(&returnConstant, size_in_bytes, offset + i, size_in_bytes);
                  Value *fp = ConstantFP::get(inst->getType(), returnConstant);
                  ICBbuffer = m_builder.CreateInsertElement(ICBbuffer, fp, m_builder.getInt32(i / size_in_bytes));
                }

                if (eltPtr) {
                  eltIdx = m_builder.CreateLShr(eltPtr, m_builder.getInt32(2));
                }
                ICBvalue = m_builder.CreateExtractElement(ICBbuffer, eltIdx);
                inst->replaceAllUsesWith(ICBvalue);
              } else if (inst->getType()->isIntegerTy(32)) {
                int returnConstant = 0;
                for (unsigned int i = 0; i < maxImmConstantSizePushed; i += size_in_bytes) {
                  memcpy_s(&returnConstant, size_in_bytes, offset + i, size_in_bytes);
                  Value *fp = ConstantInt::get(inst->getType(), returnConstant);
                  ICBbuffer = m_builder.CreateInsertElement(ICBbuffer, fp, m_builder.getInt32(i / size_in_bytes));
                }
                if (eltPtr) {
                  eltIdx = m_builder.CreateLShr(eltPtr, m_builder.getInt32(2));
                }
                ICBvalue = m_builder.CreateExtractElement(ICBbuffer, eltIdx);
                inst->replaceAllUsesWith(ICBvalue);
              }
              IGC_ASSERT(ICBvalue);
              if (enableCompression) {
                if (auto *EEI = dyn_cast<ExtractElementInst>(ICBvalue)) {
                  largeExtractElements.push_back(EEI);
                }
              }
            }
          }
        }
      }
    }
    if (enableCompression) {
      replaceExtractElementsWithCompressedFetches(largeExtractElements, m_builder, modMD->immConstant.data,
                                                  compressionResult);
    }
  }
  return false;
}

IGC_INITIALIZE_PASS_BEGIN(IGCIndirectICBPropagaion, "IGCIndirectICBPropagaion", "IGCIndirectICBPropagaion", false,
                          false)
IGC_INITIALIZE_PASS_END(IGCIndirectICBPropagaion, "IGCIndirectICBPropagaion", "IGCIndirectICBPropagaion", false, false)

namespace {
class NanHandling : public FunctionPass, public IGCLLVM::InstVisitor<NanHandling> {
public:
  static char ID;
  NanHandling() : FunctionPass(ID) { initializeNanHandlingPass(*PassRegistry::getPassRegistry()); }

  void getAnalysisUsage(llvm::AnalysisUsage &AU) const {
    AU.setPreservesCFG();
    AU.addRequired<LoopInfoWrapperPass>();
  }

  virtual llvm::StringRef getPassName() const { return "NAN handling"; }
  virtual bool runOnFunction(llvm::Function &F);
  void visitCondBrInst(IGCLLVM::CondBrInst &I);
  void loopNanCases(Function &F);

private:
  int longestPathInstCount(llvm::BasicBlock *BB, int &depth);
  void swapBranch(llvm::Instruction *inst, IGCLLVM::CondBrInst &BI);
  SmallVector<IGCLLVM::CondBrInst *, 10> visitedInst;
};
} // namespace

char NanHandling::ID = 0;
FunctionPass *IGC::createNanHandlingPass() { return new NanHandling(); }

bool NanHandling::runOnFunction(Function &F) {
  loopNanCases(F);
  visit(F);
  return true;
}

void NanHandling::loopNanCases(Function &F) {
  // take care of loop cases
  visitedInst.clear();
  llvm::LoopInfo *LI = &getAnalysis<LoopInfoWrapperPass>().getLoopInfo();
  if (LI && !LI->empty()) {
    FastMathFlags FMF;
    FMF.clear();
    for (Loop *loop : *LI) {
      IGCLLVM::CondBrInst *br = dyn_cast<IGCLLVM::CondBrInst>(loop->getLoopLatch()->getTerminator());
      BasicBlock *header = loop->getHeader();
      if (br && header) {
        visitedInst.push_back(br);
        if (FCmpInst *brCmpInst = dyn_cast<FCmpInst>(br->getCondition())) {
          FPMathOperator *FPO = dyn_cast<FPMathOperator>(brCmpInst);
          if (!FPO || !FPO->isFast()) {
            continue;
          }
          if (br->getSuccessor(1) == header) {
            swapBranch(brCmpInst, *br);
          }
        } else if (BinaryOperator *andOrInst = dyn_cast<BinaryOperator>(br->getCondition())) {
          if (andOrInst->getOpcode() != BinaryOperator::And && andOrInst->getOpcode() != BinaryOperator::Or) {
            continue;
          }
          FCmpInst *brCmpInst0 = dyn_cast<FCmpInst>(andOrInst->getOperand(0));
          FCmpInst *brCmpInst1 = dyn_cast<FCmpInst>(andOrInst->getOperand(1));
          if (!brCmpInst0 || !brCmpInst1) {
            continue;
          }
          if (br->getSuccessor(1) == header) {
            brCmpInst0->copyFastMathFlags(FMF);
            brCmpInst1->copyFastMathFlags(FMF);
          }
        }
      }
    }
  }
}

int NanHandling::longestPathInstCount(llvm::BasicBlock *BB, int &depth) {
#define MAX_SEARCH_DEPTH 10

  depth++;
  if (!BB || depth > MAX_SEARCH_DEPTH)
    return 0;

  int sumSuccInstCount = 0;
  for (succ_iterator SI = succ_begin(BB), E = succ_end(BB); SI != E; ++SI) {
    sumSuccInstCount += longestPathInstCount(*SI, depth);
  }
  return (int)(BB->size()) + sumSuccInstCount;
}

void NanHandling::swapBranch(llvm::Instruction *inst, IGCLLVM::CondBrInst &BI) {
  if (FCmpInst *brCondition = dyn_cast<FCmpInst>(inst)) {
    if (inst->hasOneUse()) {
      brCondition->setPredicate(FCmpInst::getInversePredicate(brCondition->getPredicate()));
      BI.swapSuccessors();
    }
  } else {
    // inst not expected
    IGC_ASSERT(0);
  }
}

void NanHandling::visitCondBrInst(IGCLLVM::CondBrInst &I) {
  // if this branch is part of a loop, it is taken care of already in loopNanCases
  if (std::find(visitedInst.begin(), visitedInst.end(), &I) != visitedInst.end())
    return;

  FCmpInst *brCmpInst = dyn_cast<FCmpInst>(I.getCondition());
  FCmpInst *src0 = nullptr;
  FCmpInst *src1 = nullptr;

  // if the branching is based on a cmp instruction
  if (brCmpInst) {
    FPMathOperator *FPO = dyn_cast<FPMathOperator>(brCmpInst);
    if (!FPO || !FPO->isFast())
      return;

    if (!brCmpInst->hasOneUse())
      return;
  }
  // if the branching is based on a and/or from multiple conditions.
  else if (BinaryOperator *andOrInst = dyn_cast<BinaryOperator>(I.getCondition())) {
    if (andOrInst->getOpcode() != BinaryOperator::And && andOrInst->getOpcode() != BinaryOperator::Or)
      return;

    src0 = dyn_cast<FCmpInst>(andOrInst->getOperand(0));
    src1 = dyn_cast<FCmpInst>(andOrInst->getOperand(1));

    if (!src0 || !src1)
      return;
  } else {
    return;
  }

  // Calculate the maximum instruction count when going down one branch.
  // Make the false case (including NaN) goes to the shorter path.
  int depth = 0;
  int trueBranchSize = longestPathInstCount(I.getSuccessor(0), depth);
  depth = 0;
  int falseBranchSize = longestPathInstCount(I.getSuccessor(1), depth);

  if (falseBranchSize - trueBranchSize > (int)(IGC_GET_FLAG_VALUE(SetBranchSwapThreshold))) {
    if (brCmpInst) {
      // swap the condition and the successor blocks
      swapBranch(brCmpInst, I);
    } else {
      FastMathFlags FMF;
      FMF.clear();
      src0->copyFastMathFlags(FMF);
      src1->copyFastMathFlags(FMF);
    }
    return;
  }
}
IGC_INITIALIZE_PASS_BEGIN(NanHandling, "NanHandling", "NanHandling", false, false)
IGC_INITIALIZE_PASS_END(NanHandling, "NanHandling", "NanHandling", false, false)

namespace IGC {

class VectorBitCastOpt : public FunctionPass {
public:
  static char ID;

  VectorBitCastOpt() : FunctionPass(ID) { initializeVectorBitCastOptPass(*PassRegistry::getPassRegistry()); };
  ~VectorBitCastOpt() {}

  virtual llvm::StringRef getPassName() const override { return "VectorBitCastOptPass"; }

  virtual void getAnalysisUsage(llvm::AnalysisUsage &AU) const override { AU.setPreservesCFG(); }

  virtual bool runOnFunction(llvm::Function &F) override;

private:
  // Transform (extractelement (bitcast %vector) ...) to
  // (bitcast (extractelement %vector) ...) in order to help coalescing
  // in DeSSA and enable memory operations simplification
  // in VectorPreProcess.
  bool optimizeVectorBitCast(Function &F) const;
};

bool VectorBitCastOpt::runOnFunction(Function &F) {
  bool Changed = optimizeVectorBitCast(F);
  return Changed;
}

bool VectorBitCastOpt::optimizeVectorBitCast(Function &F) const {
  IGCLLVM::IRBuilder<> Builder(*F.getParent());

  bool Changed = false;
  for (auto &BB : F) {
    for (auto BI = BB.begin(), BE = BB.end(); BI != BE; /*EMPTY*/) {
      BitCastInst *BC = dyn_cast<BitCastInst>(&*BI++);
      if (!BC)
        continue;
      // Skip non-element-wise bitcast.
      IGCLLVM::FixedVectorType *DstVTy = dyn_cast<IGCLLVM::FixedVectorType>(BC->getType());
      IGCLLVM::FixedVectorType *SrcVTy = dyn_cast<IGCLLVM::FixedVectorType>(BC->getOperand(0)->getType());
      if (!DstVTy || !SrcVTy || DstVTy->getNumElements() != SrcVTy->getNumElements())
        continue;
      // Skip if it's not used only all extractelement.
      bool ExactOnly = true;
      for (auto User : BC->users()) {
        if (isa<ExtractElementInst>(User))
          continue;
        ExactOnly = false;
        break;
      }
      if (!ExactOnly)
        continue;
      // Autobots, transform and roll out!
      Value *Src = BC->getOperand(0);
      Type *DstEltTy = DstVTy->getElementType();
      for (auto UI = BC->user_begin(), UE = BC->user_end(); UI != UE;
           /*EMPTY*/) {
        auto EEI = cast<ExtractElementInst>(*UI++);
        Builder.SetInsertPoint(EEI);
        auto NewVal = Builder.CreateExtractElement(Src, EEI->getIndexOperand());
        NewVal = Builder.CreateBitCast(NewVal, DstEltTy);
        EEI->replaceAllUsesWith(NewVal);
        EEI->eraseFromParent();
      }
      BI = BC->eraseFromParent();
      Changed = true;
    }
  }

  return Changed;
}

char VectorBitCastOpt::ID = 0;
FunctionPass *createVectorBitCastOptPass() { return new VectorBitCastOpt(); }

} // namespace IGC

#define VECTOR_BITCAST_OPT_PASS_FLAG "igc-vector-bitcast-opt"
#define VECTOR_BITCAST_OPT_PASS_DESCRIPTION "Preprocess vector bitcasts to be after extractelement instructions."
#define VECTOR_BITCAST_OPT_PASS_CFG_ONLY true
#define VECTOR_BITCAST_OPT_PASS_ANALYSIS false
IGC_INITIALIZE_PASS_BEGIN(VectorBitCastOpt, VECTOR_BITCAST_OPT_PASS_FLAG, VECTOR_BITCAST_OPT_PASS_DESCRIPTION,
                          VECTOR_BITCAST_OPT_PASS_CFG_ONLY, VECTOR_BITCAST_OPT_PASS_ANALYSIS)
IGC_INITIALIZE_PASS_END(VectorBitCastOpt, VECTOR_BITCAST_OPT_PASS_FLAG, VECTOR_BITCAST_OPT_PASS_DESCRIPTION,
                        VECTOR_BITCAST_OPT_PASS_CFG_ONLY, VECTOR_BITCAST_OPT_PASS_ANALYSIS)

namespace {

class GenStrengthReduction : public FunctionPass {
public:
  static char ID;
  GenStrengthReduction() : FunctionPass(ID) { initializeGenStrengthReductionPass(*PassRegistry::getPassRegistry()); }
  virtual llvm::StringRef getPassName() const { return "Gen strength reduction"; }
  virtual bool runOnFunction(Function &F);

private:
  bool processInst(Instruction *Inst);
};

} // namespace

char GenStrengthReduction::ID = 0;
FunctionPass *IGC::createGenStrengthReductionPass() { return new GenStrengthReduction(); }

bool GenStrengthReduction::runOnFunction(Function &F) {
  bool Changed = false;
  for (auto &BB : F) {
    for (auto BI = BB.begin(), BE = BB.end(); BI != BE;) {
      Instruction *Inst = &(*BI++);
      if (isInstructionTriviallyDead(Inst)) {
        Inst->eraseFromParent();
        Changed = true;
        continue;
      }
      Changed |= processInst(Inst);
    }
  }
  return Changed;
}

// Check if this is a fdiv that allows reciprocal, and its divident is not known
// to be 1.0.
static bool isCandidateFDiv(Instruction *Inst) {
  // Floating point scalars and vectors; IGCVectorizer may already have vectorized the fdivs.
  if (!Inst->getType()->isFPOrFPVectorTy() || Inst->use_empty())
    return false;

  auto Op = dyn_cast<FPMathOperator>(Inst);
  if (Op && Op->getOpcode() == Instruction::FDiv && Op->hasAllowReciprocal())
    return !PatternMatch::match(Op->getOperand(0), PatternMatch::m_FPOne());
  return false;
}

bool GenStrengthReduction::processInst(Instruction *Inst) {

  unsigned opc = Inst->getOpcode();
  auto Op = dyn_cast<FPMathOperator>(Inst);
  if (opc == Instruction::Select) {
    Value *oprd1 = Inst->getOperand(1);
    Value *oprd2 = Inst->getOperand(2);
    ConstantFP *CF1 = dyn_cast<ConstantFP>(oprd1);
    ConstantFP *CF2 = dyn_cast<ConstantFP>(oprd2);
    if (oprd1 == oprd2 || (CF1 && CF2 && CF1->isExactlyValue(CF2->getValueAPF()))) {
      Inst->replaceAllUsesWith(oprd1);
      Inst->eraseFromParent();
      return true;
    }
  }
  if (Op && Op->hasNoNaNs() && Op->hasNoInfs() && Op->hasNoSignedZeros()) {
    switch (opc) {
    case Instruction::FDiv: {
      Value *Oprd0 = Inst->getOperand(0);
      if (ConstantFP *CF = dyn_cast<ConstantFP>(Oprd0)) {
        if (CF->isZero()) {
          Inst->replaceAllUsesWith(Oprd0);
          Inst->eraseFromParent();
          return true;
        }
      }
      break;
    }
    case Instruction::FMul: {
      for (int i = 0; i < 2; ++i) {
        ConstantFP *CF = dyn_cast<ConstantFP>(Inst->getOperand(i));
        if (CF && CF->isZero()) {
          Inst->replaceAllUsesWith(CF);
          Inst->eraseFromParent();
          return true;
        }
      }
      break;
    }
    case Instruction::FAdd: {
      for (int i = 0; i < 2; ++i) {
        ConstantFP *CF = dyn_cast<ConstantFP>(Inst->getOperand(i));
        if (CF && CF->isZero()) {
          Value *otherOprd = Inst->getOperand(1 - i);
          Inst->replaceAllUsesWith(otherOprd);
          Inst->eraseFromParent();
          return true;
        }
      }
      break;
    }
    }
  }

  // fdiv -> inv + mul. On gen, fdiv seems always slower
  // than inv + mul. Do it if fdiv's fastMathFlag allows it.
  //
  // Rewrite
  // %1 = fdiv arcp float %x, %z
  // into
  // %1 = fdiv arcp float 1.0, %z
  // %2 = fmul arcp float %x, %1
  if (isCandidateFDiv(Inst)) {
    Value *Src1 = Inst->getOperand(1);
    if (isa<Constant>(Src1)) {
      // should not happen (but do see "fdiv  x / 0.0f"). Skip.
      return false;
    }

    Value *Src0 = ConstantFP::get(Inst->getType(), 1.0);
    Instruction *Inv = nullptr;

    // Check if there is any other (x / Src1). If so, commonize 1/Src1.
    for (auto UI = Src1->user_begin(), UE = Src1->user_end(); UI != UE; ++UI) {
      Value *Val = *UI;
      Instruction *I = dyn_cast<Instruction>(Val);
      if (I && I != Inst && I->getOpcode() == Instruction::FDiv && I->getOperand(1) == Src1 && isCandidateFDiv(I)) {
        // special case
        if (PatternMatch::match(I->getOperand(0), PatternMatch::m_AnyZeroFP())) {
          // Skip this one.
          continue;
        }

        // Found another 1/Src1. Insert Inv right after the def of Src1
        // or in the entry BB if Src1 is an argument.
        if (!Inv) {
          Instruction *insertBefore = dyn_cast<Instruction>(Src1);
          if (insertBefore) {
            if (isa<PHINode>(insertBefore)) {
              BasicBlock *BB = insertBefore->getParent();
              insertBefore = &(*BB->getFirstInsertionPt());
            } else {
              // Src1 is an instruction
              BasicBlock::iterator iter(insertBefore);
              ++iter;
              insertBefore = &(*iter);
            }
          } else {
            // Src1 is an argument and insert at the begin of entry BB
            BasicBlock &entryBB = Inst->getParent()->getParent()->getEntryBlock();
            insertBefore = &(*entryBB.getFirstInsertionPt());
          }
          Inv = BinaryOperator::CreateFDiv(Src0, Src1, "", IGCLLVM::insertPosition(insertBefore));
          Inv->setFastMathFlags(Inst->getFastMathFlags());
          Inv->setDebugLoc(Inst->getDebugLoc());
        }
        Inv->andIRFlags(I);

        Instruction *Mul = BinaryOperator::CreateFMul(I->getOperand(0), Inv, "", IGCLLVM::insertPosition(I));
        Mul->setFastMathFlags(I->getFastMathFlags());
        Mul->setDebugLoc(I->getDebugLoc());
        I->replaceAllUsesWith(Mul);
        // Don't erase it as doing so would invalidate iterator in this func's caller
        // Instead, erase it in the caller.
        // I->eraseFromParent();
      }
    }

    if (!Inv) {
      if (Inst->getType()->getScalarType()->isDoubleTy())
        return false;

      // Only a single use of 1 / Src1. Create Inv right before the use.
      Inv = BinaryOperator::CreateFDiv(Src0, Src1, "", IGCLLVM::insertPosition(Inst));
      Inv->setFastMathFlags(Inst->getFastMathFlags());
      Inv->setDebugLoc(Inst->getDebugLoc());
    }

    bool bUseFSub = false;
    if (ConstantFP *CF = dyn_cast<ConstantFP>(Inst->getOperand(0))) {
      // Rewrite
      // %1 = fdiv float -1.0, %x
      // into
      // %1 = fdiv float 1.0, %x
      // %2 = fsub float 0, %1
      if (CF->isExactlyValue(-1))
        bUseFSub = true;
    }

    Instruction *NewInst = nullptr;
    if (bUseFSub) {
      NewInst = BinaryOperator::CreateFSub(ConstantFP::get(Inst->getType(), 0), Inv, "", IGCLLVM::insertPosition(Inst));
    } else {
      NewInst = BinaryOperator::CreateFMul(Inst->getOperand(0), Inv, "", IGCLLVM::insertPosition(Inst));
    }
    NewInst->setFastMathFlags(Inst->getFastMathFlags());
    NewInst->setDebugLoc(Inst->getDebugLoc());
    Inst->replaceAllUsesWith(NewInst);
    Inst->eraseFromParent();
    return true;
  }

  return false;
}

IGC_INITIALIZE_PASS_BEGIN(GenStrengthReduction, "GenStrengthReduction", "GenStrengthReduction", false, false)
IGC_INITIALIZE_PASS_END(GenStrengthReduction, "GenStrengthReduction", "GenStrengthReduction", false, false)

/*========================== FlattenSmallSwitch ==============================

This class flattens small switch. For example,

before optimization:
    then153:
    switch i32 %115, label %else229 [
    i32 1, label %then214
    i32 2, label %then222
    i32 3, label %then222 ; duplicate blocks are fine
    ]

    then214:                                          ; preds = %then153
    %150 = fdiv float 1.000000e+00, %res_s208
    %151 = fmul float %147, %150
    br label %ifcont237

    then222:                                          ; preds = %then153
    %152 = fsub float 1.000000e+00, %141
    br label %ifcont237

    else229:                                          ; preds = %then153
    %res_s230 = icmp eq i32 %115, 3
    %. = select i1 %res_s230, float 1.000000e+00, float 0.000000e+00
    br label %ifcont237

    ifcont237:                                        ; preds = %else229, %then222, %then214
    %"r[9][0].x.0" = phi float [ %151, %then214 ], [ %152, %then222 ], [ %., %else229 ]

after optimization:
    %res_s230 = icmp eq i32 %115, 3
    %. = select i1 %res_s230, float 1.000000e+00, float 0.000000e+00
    %150 = fdiv float 1.000000e+00, %res_s208
    %151 = fmul float %147, %150
    %152 = icmp eq i32 %115, 1
    %153 = select i1 %152, float %151, float %.
    %154 = fsub float 1.000000e+00, %141
    %155 = icmp eq i32 %115, 2
    %156 = select i1 %155, float %154, float %153

=============================================================================*/
namespace {
class FlattenSmallSwitch : public FunctionPass {
public:
  static char ID;
  FlattenSmallSwitch() : FunctionPass(ID) { initializeFlattenSmallSwitchPass(*PassRegistry::getPassRegistry()); }
  virtual llvm::StringRef getPassName() const { return "Flatten Small Switch"; }
  virtual bool runOnFunction(Function &F);
  bool processSwitchInst(SwitchInst *SI);
};
} // namespace

char FlattenSmallSwitch::ID = 0;
FunctionPass *IGC::createFlattenSmallSwitchPass() { return new FlattenSmallSwitch(); }

bool FlattenSmallSwitch::processSwitchInst(SwitchInst *SI) {
  const unsigned maxSwitchCases = 3; // only apply to switch with 3 cases or less
  const unsigned maxCaseInsts = 3;   // only apply optimization when each case has 3 instructions or less.

  if (SI->getNumCases() > maxSwitchCases || SI->getNumCases() == 0) {
    return false;
  }

  // Dest will be the block that the control flow from the switch merges to.
  // Currently, there are two options:
  // 1. The Dest block is the default block from the switch
  // 2. The Dest block is jumped to by all of the switch cases (and the default)
  BasicBlock *Dest = nullptr;
  {
    const auto *CaseSucc = SI->case_begin()->getCaseSuccessor();
    auto *BI = dyn_cast<IGCLLVM::UncondBrInst>(CaseSucc->getTerminator());

    if (BI == nullptr)
      return false;

    // We know the first case jumps to this block.  Now let's
    // see below whether all the cases jump to this same block.
    Dest = BI->getSuccessor(0);
  }

  // Does BB unconditionally branch to MergeBlock?
  auto branchPattern = [](const BasicBlock *BB, const BasicBlock *MergeBlock) {
    auto *br = dyn_cast<IGCLLVM::UncondBrInst>(BB->getTerminator());

    if (br == nullptr)
      return false;

    if (br->getSuccessor(0) != MergeBlock)
      return false;

    if (!BB->getUniquePredecessor())
      return false;

    return true;
  };

  // We can speculatively execute a basic block if it
  // is small, unconditionally branches to Dest, and doesn't
  // have high latency or unsafe to speculate instructions.
  auto canSpeculateBlock = [&](const BasicBlock *BB) {
    if (BB->size() > maxCaseInsts)
      return false;

    if (!branchPattern(BB, Dest))
      return false;

    for (auto &I : *BB) {
      auto *inst = &I;

      if (isa<IGCLLVM::UncondBrInst>(inst))
        continue;

      // if there is any high-latency instruction in the switch,
      // don't flatten it
      if (isSampleInstruction(inst) || isGather4Instruction(inst) || isInfoInstruction(inst) || isLdInstruction(inst) ||
          // If the instruction can't be speculated (e.g., phi node),
          // punt.
          !isSafeToSpeculativelyExecute(inst)) {
        return false;
      }
    }

    return true;
  };

  // Are all Phi incomming blocks from SI switch?
  auto checkPhiPredecessorBlocks = [](const SwitchInst *SI, const PHINode *Phi, bool DefaultMergeBlock) {
    for (auto *BB : Phi->blocks()) {
      if (BB == SI->getDefaultDest())
        continue;
      if (std::any_of(SI->case_begin(), SI->case_end(), [BB](auto &Case) { return Case.getCaseSuccessor() == BB; }))
        continue;
      return false;
    }
    return true;
  };

  for (auto &I : SI->cases()) {
    BasicBlock *CaseDest = I.getCaseSuccessor();

    if (!canSpeculateBlock(CaseDest))
      return false;
  }

  // Is the default case of the switch the block
  // where all other cases meet?
  BasicBlock *Default = SI->getDefaultDest();
  const bool DefaultMergeBlock = (Dest == Default);

  // If we merge to the default block, there is no block
  // we jump to beforehand so there is nothing to
  // speculate.
  if (!DefaultMergeBlock && !canSpeculateBlock(Default))
    return false;

  // Get all PHI nodes that needs to be replaced
  SmallVector<PHINode *, 4> PhiNodes;
  for (auto &I : *Dest) {
    auto *Phi = dyn_cast<PHINode>(&I);

    if (!Phi)
      break;

    if (!checkPhiPredecessorBlocks(SI, Phi, DefaultMergeBlock))
      return false;

    PhiNodes.push_back(Phi);
  }

  if (PhiNodes.empty())
    return false;

  Value *Val = SI->getCondition(); // The value we are switching on...
  IRBuilder<> builder(SI);

  // Move all instructions except the last (i.e., the branch)
  // from BB to the InsertPoint.
  auto splice = [](BasicBlock *BB, Instruction *InsertPoint) {
    for (auto II = BB->begin(), IE = BB->end(); II != IE; /* empty */) {
      auto *I = &*II++;
      if (I->isTerminator())
        return;

      IGCLLVM::moveBefore(I, InsertPoint);
    }
  };

  // move default block out
  if (!DefaultMergeBlock)
    splice(Default, SI);

  // move case blocks out
  for (auto &I : SI->cases()) {
    BasicBlock *CaseDest = I.getCaseSuccessor();
    splice(CaseDest, SI);
  }

  // replaces PHI with select
  for (auto *Phi : PhiNodes) {
    Value *vTemp = Phi->getIncomingValueForBlock(DefaultMergeBlock ? SI->getParent() : Default);

    for (auto &I : SI->cases()) {
      BasicBlock *CaseDest = I.getCaseSuccessor();
      ConstantInt *CaseValue = I.getCaseValue();

      Value *selTrueValue = Phi->getIncomingValueForBlock(CaseDest);
      builder.SetInsertPoint(SI);
      Value *cmp = builder.CreateICmp(CmpInst::Predicate::ICMP_EQ, Val, CaseValue);
      builder.SetCurrentDebugLocation(Phi->getDebugLoc());
      Value *sel = builder.CreateSelect(cmp, selTrueValue, vTemp);
      vTemp = sel;
    }

    Phi->replaceAllUsesWith(vTemp);
    Phi->eraseFromParent();
  }

  // connect the original block and the phi node block with a pass through branch
  builder.CreateBr(Dest);

  SmallPtrSet<BasicBlock *, 4> Succs;

  // Remove the switch.
  BasicBlock *SelectBB = SI->getParent();
  for (unsigned i = 0, e = SI->getNumSuccessors(); i < e; ++i) {
    BasicBlock *Succ = SI->getSuccessor(i);
    if (Succ == Dest) {
      continue;
    }

    if (Succs.insert(Succ).second)
      Succ->removePredecessor(SelectBB);
  }
  SI->eraseFromParent();

  return true;
}

bool FlattenSmallSwitch::runOnFunction(Function &F) {
  bool Changed = false;
  for (Function::iterator I = F.begin(), E = F.end(); I != E;) {
    BasicBlock *Cur = &*I++; // Advance over block so we don't traverse new blocks
    if (SwitchInst *SI = dyn_cast<SwitchInst>(Cur->getTerminator())) {
      Changed |= processSwitchInst(SI);
    }
  }
  return Changed;
}

IGC_INITIALIZE_PASS_BEGIN(FCmpPaternMatch, "FCmpPaternMatch", "FCmpPaternMatch", false, false)
IGC_INITIALIZE_PASS_END(FCmpPaternMatch, "FCmpPaternMatch", "FCmpPaternMatch", false, false)

char FCmpPaternMatch::ID = 0;

FCmpPaternMatch::FCmpPaternMatch() : FunctionPass(ID) {
  initializeFCmpPaternMatchPass(*PassRegistry::getPassRegistry());
}

bool FCmpPaternMatch::runOnFunction(Function &F) {
  bool change = true;
  visit(F);
  return change;
}

static void replaceConditionUses(ICmpInst *Cmp, Value *NewCond, bool Invert) {
  SmallVector<Instruction *, 4> CondUsers;
  for (Use &U : Cmp->uses()) {
    if (U.getOperandNo() != 0)
      continue;
    auto *UserInst = cast<Instruction>(U.getUser());
    if (isa<IGCLLVM::CondBrInst>(UserInst) || isa<SelectInst>(UserInst))
      CondUsers.push_back(UserInst);
  }

  for (Instruction *Inst : CondUsers) {
    if (Invert) {
      if (auto *Br = dyn_cast<IGCLLVM::CondBrInst>(Inst)) {
        Br->swapSuccessors();
      } else {
        auto *Sel = cast<SelectInst>(Inst);
        Value *TrueVal = Sel->getTrueValue();
        Sel->setTrueValue(Sel->getFalseValue());
        Sel->setFalseValue(TrueVal);
        Sel->swapProfMetadata();
      }
    }
    Inst->setOperand(0, NewCond);
  }
}

void FCmpPaternMatch::visitSelectInst(SelectInst &I) {
  /*
  from
  %7 = fcmp olt float %5, %6
  %8 = select i1 %7, float 1.000000e+00, float 0.000000e+00
  %9 = bitcast float %8 to i32
  %10 = icmp eq i32 %9, 0
  %.01 = select i1 %10, float %4, float %11
  br i1 %10, label %endif, label %then
  to
  %7 = fcmp olt float %5, %6
  %.01 = select i1 %7, float %11, float %4
  br i1 %7, label %then, label %endif
  */
  auto *FCmp = dyn_cast<FCmpInst>(I.getCondition());
  auto *TrueC = dyn_cast<ConstantFP>(I.getTrueValue());
  auto *FalseC = dyn_cast<ConstantFP>(I.getFalseValue());
  if (!FCmp || !TrueC || !FalseC)
    return;

  bool BitsNonZeroIsNotFCmp;
  if (TrueC->getValueAPF().isFiniteNonZero() && FalseC->getValueAPF().isPosZero())
    BitsNonZeroIsNotFCmp = false;
  else if (TrueC->getValueAPF().isPosZero() && FalseC->getValueAPF().isFiniteNonZero())
    BitsNonZeroIsNotFCmp = true;
  else
    return;

  for (User *SelUser : I.users()) {
    auto *BitCast = dyn_cast<BitCastInst>(SelUser);
    if (!BitCast)
      continue;

    for (User *BitCastUser : BitCast->users()) {
      auto *ICmp = dyn_cast<ICmpInst>(BitCastUser);
      if (!ICmp || !ICmp->isEquality())
        continue;
      auto *ICmpC = dyn_cast<ConstantInt>(ICmp->getOperand(1));
      if (!ICmpC || !ICmpC->isZero())
        continue;

      bool Invert = BitsNonZeroIsNotFCmp != (ICmp->getPredicate() == CmpInst::ICMP_EQ);
      replaceConditionUses(ICmp, FCmp, Invert);
    }
  }
}

// Fold nested select chains using the condition known for each incoming value of an outer select. Example:
//
//   %inner = select i1 %A, i32 %x, i32 %dead
//   %middle = select i1 %B, i32 %y, i32 %inner
//   %outer = select i1 %A, i32 %middle, i32 %z
//
// While processing %outer's true value, %A is known true. Therefore %inner's condition is implied true,
// so %inner can be replaced with %x.

static cl::opt<unsigned>
    FoldImpliedSelectCondMaxDepth("igc-fold-implied-select-cond-max-depth", cl::init(8), cl::Hidden,
                                  cl::desc("Maximum select-chain depth visited by FoldImpliedSelectCond"));

using OrphanList = SmallVectorImpl<WeakTrackingVH>;

static void recordPossibleOrphan(Value *Old, OrphanList &Orphans) {
  if (auto *I = dyn_cast<Instruction>(Old))
    Orphans.push_back(I);
}

static bool setSelectIncomingValues(SelectInst *SI, Value *NewTrue, Value *NewFalse, OrphanList &Orphans) {
  bool Changed = false;
  if (NewTrue != SI->getTrueValue()) {
    recordPossibleOrphan(SI->getTrueValue(), Orphans);
    SI->setTrueValue(NewTrue);
    Changed = true;
  }
  if (NewFalse != SI->getFalseValue()) {
    recordPossibleOrphan(SI->getFalseValue(), Orphans);
    SI->setFalseValue(NewFalse);
    Changed = true;
  }
  return Changed;
}

static void enqueueSelectAndUsers(SelectInst *SI, SetVector<SelectInst *> &Worklist) {
  Worklist.insert(SI);
  for (User *U : SI->users()) {
    if (auto *UserSI = dyn_cast<SelectInst>(U))
      Worklist.insert(UserSI);
  }
}

// Returns V simplified using the known value of Cond.
static Value *simplifySelectUnderCondition(Value *V, Value *Cond, bool CondIsTrue, const DataLayout &DL, unsigned Depth,
                                           bool CanModifyPath, bool &Changed, SetVector<SelectInst *> &Worklist,
                                           OrphanList &Orphans) {
  if (Depth >= FoldImpliedSelectCondMaxDepth)
    return V;

  // Only selects with a scalar condition.
  auto *SI = dyn_cast<SelectInst>(V);
  if (!SI || !SI->getCondition()->getType()->isIntegerTy(1))
    return V;

  // In-place changes are safe only while the path remains single-use.
  bool CanModifySelect = CanModifyPath && SI->hasOneUse();
  // Check whether the outer assumption proves this select's condition.
  if (auto Implied = isImpliedCondition(Cond, SI->getCondition(), DL, CondIsTrue)) {
    // The outer assumption proves this condition, so bypass the select and
    // continue simplifying the selected incoming value.
    Value *IncomingValue = *Implied ? SI->getTrueValue() : SI->getFalseValue();
    return simplifySelectUnderCondition(IncomingValue, Cond, CondIsTrue, DL, Depth + 1, CanModifySelect, Changed,
                                        Worklist, Orphans);
  }

  // Do not descend through a shared select with an unknown condition: simplifying
  // anything below it in place could affect another user. Cloning such a path is
  // intentionally outside the scope of this pass.
  if (!CanModifySelect)
    return V;

  // The condition is unknown, but both single-use nested select chains may still simplify.
  Value *NewTrue = simplifySelectUnderCondition(SI->getTrueValue(), Cond, CondIsTrue, DL, Depth + 1, CanModifySelect,
                                                Changed, Worklist, Orphans);
  Value *NewFalse = simplifySelectUnderCondition(SI->getFalseValue(), Cond, CondIsTrue, DL, Depth + 1, CanModifySelect,
                                                 Changed, Worklist, Orphans);
  // Don't make both incoming values identical: select c, x, x. The caller reports the change when it
  // replaces its operand with the returned value.
  if (NewTrue == NewFalse)
    return NewTrue;

  if (setSelectIncomingValues(SI, NewTrue, NewFalse, Orphans)) {
    IGCLLVM::replaceDbgUsesWithUndef(SI);
    Changed = true;
    enqueueSelectAndUsers(SI, Worklist);
  }
  return SI;
}

#define FOLD_IMPLIED_SELECT_COND_PASS_FLAG "igc-fold-implied-select-cond"
#define FOLD_IMPLIED_SELECT_COND_PASS_DESCRIPTION "Fold nested selects using an implied outer condition"
IGC_INITIALIZE_PASS_BEGIN(FoldImpliedSelectCond, FOLD_IMPLIED_SELECT_COND_PASS_FLAG,
                          FOLD_IMPLIED_SELECT_COND_PASS_DESCRIPTION, false, false)
IGC_INITIALIZE_PASS_END(FoldImpliedSelectCond, FOLD_IMPLIED_SELECT_COND_PASS_FLAG,
                        FOLD_IMPLIED_SELECT_COND_PASS_DESCRIPTION, false, false)

char FoldImpliedSelectCond::ID = 0;

FoldImpliedSelectCond::FoldImpliedSelectCond() : FunctionPass(ID) {
  initializeFoldImpliedSelectCondPass(*PassRegistry::getPassRegistry());
}

FunctionPass *IGC::createFoldImpliedSelectCondPass() { return new FoldImpliedSelectCond(); }

bool FoldImpliedSelectCond::runOnFunction(Function &F) {
  bool Changed = false;
  const DataLayout &DL = F.getParent()->getDataLayout();

  SetVector<SelectInst *> Worklist;
  for (Instruction &I : instructions(F)) {
    if (auto *SI = dyn_cast<SelectInst>(&I); SI && SI->getCondition()->getType()->isIntegerTy(1))
      Worklist.insert(SI);
  }

  // Instructions a rewrite may have left unused. Run dead-instruction cleanup between worklist items.
  SmallVector<WeakTrackingVH, 8> Orphans;
  // Deleting an instruction that is still queued would dangle the pointer, so drop it first.
  auto DropFromWorklist = [&Worklist](Value *Dead) {
    if (auto *DeadSI = dyn_cast<SelectInst>(Dead))
      Worklist.remove(DeadSI);
  };

  while (!Worklist.empty()) {
    SelectInst *SI = Worklist.pop_back_val();
    Value *Cond = SI->getCondition();
    Value *NewTrue =
        simplifySelectUnderCondition(SI->getTrueValue(), Cond, true, DL, 0, true, Changed, Worklist, Orphans);
    Value *NewFalse =
        simplifySelectUnderCondition(SI->getFalseValue(), Cond, false, DL, 0, true, Changed, Worklist, Orphans);

    // If the select becomes `select c, x, x`, skip it and use x directly.
    if (NewTrue == NewFalse) {
      // Queue the users while there are still users to see: the RAUW below empties the use list.
      // SI itself is queued too, but dead-instruction cleanup deletes it and drops it before the next pop.
      enqueueSelectAndUsers(SI, Worklist);
      bool HadUses = !SI->use_empty() || SI->isUsedByMetadata();
      SI->replaceAllUsesWith(NewTrue);
      Changed |= HadUses;
      Orphans.push_back(SI);
    } else if (setSelectIncomingValues(SI, NewTrue, NewFalse, Orphans)) {
      Changed = true;
      enqueueSelectAndUsers(SI, Worklist);
    }

    if (!Orphans.empty()) {
      Changed |= RecursivelyDeleteTriviallyDeadInstructionsPermissive(Orphans, nullptr, nullptr, DropFromWorklist);
      Orphans.clear();
    }
  }

  return Changed;
}

IGC_INITIALIZE_PASS_BEGIN(FlattenSmallSwitch, "flattenSmallSwitch", "flattenSmallSwitch", false, false)
IGC_INITIALIZE_PASS_END(FlattenSmallSwitch, "flattenSmallSwitch", "flattenSmallSwitch", false, false)

/*======================== SplitIndirectEEtoSel =============================

This class changes extract element for small vectors to series of cmp+sel to avoid VxH mov.
before:
  %268 = mul nuw i32 %res.i2.i, 3
  %269 = extractelement <12 x float> %234, i32 %268
  %270 = add i32 %268, 1
  %271 = extractelement <12 x float> %234, i32 %270
  %272 = add i32 %268, 2
  %273 = extractelement <12 x float> %234, i32 %272
  %274 = extractelement <12 x float> %198, i32 %268
  %275 = extractelement <12 x float> %198, i32 %270
  %276 = extractelement <12 x float> %198, i32 %272

after:
  %250 = icmp eq i32 %res.i2.i, i16 1
  %251 = select i1 %250, float %206, float %200
  %252 = select i1 %250, float %208, float %202
  %253 = select i1 %250, float %210, float %204
  %254 = select i1 %250, float %48, float %32
  %255 = select i1 %250, float %49, float %33
  %256 = select i1 %250, float %50, float %34
  %257 = icmp eq i32 %res.i2.i, i16 2
  %258 = select i1 %257, float %214, float %251
  %259 = select i1 %257, float %215, float %252
  %260 = select i1 %257, float %216, float %253
  %261 = select i1 %257, float %64, float %254
  %262 = select i1 %257, float %65, float %255
  %263 = select i1 %257, float %66, float %256

  It is a bit similar to SimplifyConstant::isCmpSelProfitable for OCL, but not restricted to api.
  And to GenSimplification::visitExtractElement() but not restricted to vec of 2, and later.
  TODO: for known vectors check how many unique items there are.
===========================================================================*/
namespace {
class SplitIndirectEEtoSel : public FunctionPass, public llvm::InstVisitor<SplitIndirectEEtoSel> {
public:
  static char ID;
  SplitIndirectEEtoSel() : FunctionPass(ID) { initializeSplitIndirectEEtoSelPass(*PassRegistry::getPassRegistry()); }
  virtual llvm::StringRef getPassName() const { return "Split Indirect EE to ICmp Plus Sel"; }
  virtual bool runOnFunction(Function &F);
  void visitExtractElementInst(llvm::ExtractElementInst &I);

private:
  bool isProfitableToSplit(uint64_t num, int64_t mul, int64_t add);
  bool didSomething;
};
} // namespace

char SplitIndirectEEtoSel::ID = 0;
FunctionPass *IGC::createSplitIndirectEEtoSelPass() { return new SplitIndirectEEtoSel(); }

bool SplitIndirectEEtoSel::runOnFunction(Function &F) {
  didSomething = false;
  visit(F);
  return didSomething;
}

bool SplitIndirectEEtoSel::isProfitableToSplit(uint64_t num, int64_t mul, int64_t add) {
  /* Assumption:
     Pass is profitable when: (X * cmp + Y * sel) < (ExecSize * mov VxH).
  */

  const int64_t assumedVXHCost = IGC_GET_FLAG_VALUE(SplitIndirectEEtoSelThreshold);
  int64_t possibleCost = 0;

  /* for: extractelement <4 x float> , %index
     cost is (4 - 1)  * (icmp + sel) = 6;
  */
  possibleCost = ((int64_t)num - 1) * 2;
  if (possibleCost < assumedVXHCost)
    return true;

  /* for: extractelement <12 x float> , (mul %real_index, 3)
     cost is ((12/3) - 1) * (icmp + sel) = 6;
  */

  if (mul > 0) // not tested negative options
  {
    int64_t differentOptions = 1 + ((int64_t)num - 1) / mul; // ceil(num/mul)
    possibleCost = (differentOptions - 1) * 2;

    if (possibleCost < assumedVXHCost)
      return true;
  }

  return false;
}

void SplitIndirectEEtoSel::visitExtractElementInst(llvm::ExtractElementInst &I) {
  using namespace llvm::PatternMatch;

  IGCLLVM::FixedVectorType *vecTy = cast<IGCLLVM::FixedVectorType>(I.getVectorOperandType());
  uint64_t num = vecTy->getNumElements();
  Type *eleType = vecTy->getElementType();

  Value *vec = I.getVectorOperand();
  Value *index = I.getIndexOperand();

  // ignore constant index
  if (dyn_cast<ConstantInt>(index)) {
    return;
  }

  // ignore others for now (did not yet evaluate perf. impact)
  if (!(eleType->isIntegerTy(32) || eleType->isFloatTy())) {
    return;
  }

  // used to calculate offsets
  int64_t add = 0;
  int64_t mul = 1;

  /* strip mul/add from index calculation and remember it for later:
     %268 = mul nuw i32 %res.i2.i, 3
     %270 = add i32 %268, 1
     %271 = extractelement <12 x float> %234, i32 %270
  */
  Value *Val1 = nullptr;
  Value *Val2 = nullptr;
  ConstantInt *ci_add = nullptr;
  ConstantInt *ci_mul = nullptr;

  auto pat_add = m_Add(m_Value(Val2), m_ConstantInt(ci_add));
  auto pat_mul = m_Mul(m_Value(Val1), m_ConstantInt(ci_mul));
  // Some code shows `shl+or` instead of mul+add.
  auto pat_or = m_Or(m_Value(Val2), m_ConstantInt(ci_add));
  auto pat_shl = m_Shl(m_Value(Val1), m_ConstantInt(ci_mul));

  // false if index is an `or` inst with operands that share active bits.
  // `or` insts with overlapping active bits are not equivalent to `add` insts
  // and don't qualify for this optimization.
  bool opsAreDisjoint = true;

  bool PatternMatched = false;

  if (match(index, pat_mul) || (match(index, pat_add) && match(Val2, pat_mul))) {
    PatternMatched = true;
    mul = ci_mul ? ci_mul->getSExtValue() : 1;
  } else if (match(index, pat_shl) || (match(index, pat_or) && match(Val2, pat_shl))) {
    PatternMatched = true;
    mul = ci_mul ? (1LL << ci_mul->getSExtValue()) : 1LL;
    opsAreDisjoint = !Val2 || (ci_add && mul > 0 && ci_add->getValue().getActiveBits() <= Log2_64((uint64_t)mul));
  }
  auto hasNoOverflow = [](Value *value) {
    if (OverflowingBinaryOperator *OBO = dyn_cast<OverflowingBinaryOperator>(value))
      return OBO->hasPoisonGeneratingFlags();
    return true;
  };

  // If pattern matched check that corresponding index calculation has nsw or nuw
  if (PatternMatched) {
    // Transformation could still be profitable,
    // but index and it's multiplier shouldn't be modified.
    // A zero multiplier leaves nothing to divide by when matching elements.
    if (mul == 0 || !hasNoOverflow(index) || (Val2 && !hasNoOverflow(Val2)) || !opsAreDisjoint) {
      mul = 1;
    } else {
      add = ci_add ? ci_add->getSExtValue() : 0;
      index = Val1;
    }
  }

  if (!isProfitableToSplit(num, mul, add))
    return;

  Value *vTemp = llvm::UndefValue::get(eleType);
  IRBuilder<> builder(I.getNextNode());

  // returns true if we can skip this icmp, such as:
  // icmp eq (add (mul %index, 3), 2), 1
  // icmp eq (mul %index, 3), 1
  auto canSafelySkipThis = [&](int64_t add, int64_t mul, int64_t &newIndex) {
    if (mul) {
      newIndex -= add;
      if ((newIndex % mul) != 0)
        return true;
      newIndex = newIndex / mul;
    }
    return false;
  };

  // Generate combinations
  for (uint64_t elemIndex = 0; elemIndex < num; elemIndex++) {
    int64_t cmpIndex = elemIndex;

    if (canSafelySkipThis(add, mul, cmpIndex))
      continue;

    // Those 2 might be different, when cmp will get altered by it's operands, but EE index stays the same
    ConstantInt *cmpIndexCI = llvm::ConstantInt::getSigned(cast<IntegerType>(index->getType()), cmpIndex);
    ConstantInt *eeiIndexCI = llvm::ConstantInt::get(builder.getInt32Ty(), (uint64_t)elemIndex);

    Value *cmp = builder.CreateICmp(CmpInst::Predicate::ICMP_EQ, index, cmpIndexCI);
    Value *subcaseEE = builder.CreateExtractElement(vec, eeiIndexCI);
    Value *sel = builder.CreateSelect(cmp, subcaseEE, vTemp);
    vTemp = sel;
    didSomething = true;
  }

  // In theory there's no situation where we don't do something up to this point.
  if (didSomething) {
    I.replaceAllUsesWith(vTemp);
  }
}

IGC_INITIALIZE_PASS_BEGIN(SplitIndirectEEtoSel, "SplitIndirectEEtoSel", "SplitIndirectEEtoSel", false, false)
IGC_INITIALIZE_PASS_END(SplitIndirectEEtoSel, "SplitIndirectEEtoSel", "SplitIndirectEEtoSel", false, false)

/*======================== ExpandNonUniformInsertElement =============================
// Transforms:
//   %r = insertelement <N x T> %vec, T %val, iM %dyn_idx
//
// Into:
//   %ext.0   = extractelement <N x T> %vec, iM 0
//   ...
//   %ext.N-1 = extractelement <N x T> %vec, iM N-1
//
//   %cmp.0   = icmp eq iM %dyn_idx, 0
//   ...
//   %cmp.N-1 = icmp eq iM %dyn_idx, N-1
//
//   %sel.0   = select i1 %cmp.0,   T %val, T %ext.0
//   ...
//   %sel.N-1 = select i1 %cmp.N-1, T %val, T %ext.N-1
//
//   %ins.0   = insertelement <N x T> undef,   T %sel.0,   iM 0
//   %ins.1   = insertelement <N x T> %ins.0,  T %sel.1,   iM 1
//   ...
//   %r       = insertelement <N x T> %ins.N-2,T %sel.N-1, iM N-1
===========================================================================*/
namespace {
class ExpandNonUniformInsertElement : public FunctionPass {
public:
  static char ID;
  ExpandNonUniformInsertElement() : FunctionPass(ID) {
    initializeExpandNonUniformInsertElementPass(*PassRegistry::getPassRegistry());
  }
  llvm::StringRef getPassName() const override { return "ExpandNonUniformInsertElement"; }
  bool runOnFunction(Function &F) override;
  virtual void getAnalysisUsage(llvm::AnalysisUsage &AU) const override { AU.addRequired<WIAnalysis>(); }

private:
  bool binOpExpansion(InsertElementInst *IE);
  bool expandNonUniformInsertElement(InsertElementInst *IE);
};
} // namespace

char ExpandNonUniformInsertElement::ID = 0;
FunctionPass *IGC::createExpandNonUniformInsertElementPass() { return new ExpandNonUniformInsertElement(); }

bool ExpandNonUniformInsertElement::runOnFunction(Function &F) {
  const unsigned MAX_N = IGC_GET_FLAG_VALUE(ExpandNonUniformInsertElementThreshold);

  bool Changed = false;
  SmallVector<InsertElementInst *, 16> Worklist;
  WIAnalysis &WI = getAnalysis<WIAnalysis>();
  for (BasicBlock &BB : F) {
    for (Instruction &I : BB) {
      if (auto *IE = dyn_cast<InsertElementInst>(&I)) {
        auto *VecTy = dyn_cast<FixedVectorType>(IE->getType());
        if (!VecTy || VecTy->getNumElements() > MAX_N)
          continue;
        if (isa<ConstantInt>(IE->getOperand(2)) || WI.isUniform(IE->getOperand(2)))
          continue;

        Worklist.push_back(IE);
      }
    }
  }

  for (InsertElementInst *IE : Worklist) {
    bool edited = binOpExpansion(IE);
    if (!edited)
      edited = expandNonUniformInsertElement(IE);
    Changed |= edited;
  }

  return Changed;
}

static Constant *getIdentity(Instruction::BinaryOps Op, Type *Ty) {
  if (Ty->isHalfTy() || Ty->isBFloatTy() || Ty->isFloatTy() || Ty->isDoubleTy()) {
    switch (Op) {
    case Instruction::FAdd:
    case Instruction::FSub:
      return ConstantFP::get(Ty, 0.0f);
    case Instruction::FMul:
      return ConstantFP::get(Ty, 1.0f);
    default:
      return nullptr;
    }
  } else if (Ty->isIntegerTy()) {
    switch (Op) {
    case Instruction::Or:
    case Instruction::Sub:
    case Instruction::Add:
    case Instruction::Xor:
    case Instruction::LShr:
    case Instruction::AShr:
    case Instruction::Shl:
      return ConstantInt::get(Ty, 0);
    case Instruction::And:
      return ConstantInt::getAllOnesValue(Ty);
    case Instruction::Mul:
      return ConstantInt::get(Ty, 1);
    default:
      return nullptr;
    }
  }
  return nullptr;
}

// Transforms:
//   %e  = extractelement <N x T> %vec, i32 %idx
//   %r  = binop T %val, %e
//   %v2 = insertelement <N x T> %vec, T %r, i32 %idx
//
// Into (for each lane i = 0..N-1):
//   %ei   = extractelement <N x T> %vec,  i32 i
//   %cmpi = icmp eq i32 %idx, i
//   %seli = select i1 %cmpi, T %val, T <identity>   ; identity: OR/ADD/XOR-> 0, AND-> -1, MUL-> 1
//   %opi  = binop T %ei, %seli                       ; op order matches original
//   %vi   = insertelement <N x T> %v_{i-1}, T %opi, i32 i
bool ExpandNonUniformInsertElement::binOpExpansion(InsertElementInst *IE) {
  auto *Bo = dyn_cast<BinaryOperator>(IE->getOperand(1));
  if (!Bo || !Bo->hasOneUse())
    return false;

  auto *VTy = dyn_cast<FixedVectorType>(IE->getOperand(0)->getType());
  Value *Vec = IE->getOperand(0), *Idx = IE->getOperand(2);
  Constant *Id = getIdentity(Bo->getOpcode(), VTy->getElementType());
  if (!Id)
    return false;

  Value *Other = nullptr;
  ExtractElementInst *Ext = nullptr;
  for (int eeIdx = 0; eeIdx < 2; eeIdx++) {
    auto *E = dyn_cast<ExtractElementInst>(Bo->getOperand(eeIdx));
    if (E && E->hasOneUse() && E->getVectorOperand() == Vec && E->getIndexOperand() == Idx) {
      // Noncommutative ops like "fsub %extract, %val" are fine to replace %val with 0, but with "fsub %val, %extract"
      // we can't replace %val with a constant (no left identity, would need to be 2 * %extract in this example)
      if (!Bo->isCommutative() && eeIdx == 1)
        return false;

      Ext = E;
      Other = Bo->getOperand(1 - eeIdx);
      break;
    }
  }
  if (!Ext)
    return false;

  IRBuilder<> B(IE);
  Value *Cur = Vec;
  for (unsigned i = 0; i < VTy->getNumElements(); i++) {
    auto *Ci = ConstantInt::get(Idx->getType(), i);
    Value *Ei = B.CreateExtractElement(Vec, Ci);
    Value *Cmpi = B.CreateICmpEQ(Idx, Ci);
    Value *Seli = B.CreateSelect(Cmpi, Other, Id);
    Value *Opi = B.CreateBinOp(Bo->getOpcode(), Ei, Seli);
    if (isa<FPMathOperator>(Opi)) {
      cast<Instruction>(Opi)->setFastMathFlags(Bo->getFastMathFlags());
    }
    Cur = B.CreateInsertElement(Cur, Opi, Ci);
  }
  IE->replaceAllUsesWith(Cur);
  IE->eraseFromParent();
  Bo->eraseFromParent();
  Ext->eraseFromParent();

  return true;
}

bool ExpandNonUniformInsertElement::expandNonUniformInsertElement(InsertElementInst *IE) {
  Value *IdxOp = IE->getOperand(2);
  auto *VecTy = dyn_cast<FixedVectorType>(IE->getType());
  const unsigned N = VecTy->getNumElements();

  IRBuilder<> B(IE);
  Value *Vec = IE->getOperand(0);
  Value *Val = IE->getOperand(1);

  Value *Chain = Vec;
  for (unsigned i = 0; i < N; ++i) {
    auto *ConstI = ConstantInt::get(IdxOp->getType(), i);
    Value *OldElem = B.CreateExtractElement(Vec, ConstI);
    Value *Cmp = B.CreateICmpEQ(IdxOp, ConstI);
    Value *Sel = B.CreateSelect(Cmp, Val, OldElem);
    Chain = B.CreateInsertElement(Chain, Sel, ConstI);
  }

  IE->replaceAllUsesWith(Chain);
  IE->eraseFromParent();
  return true;
}

IGC_INITIALIZE_PASS_BEGIN(ExpandNonUniformInsertElement, "ExpandNonUniformInsertElement",
                          "ExpandNonUniformInsertElement", false, false)
IGC_INITIALIZE_PASS_END(ExpandNonUniformInsertElement, "ExpandNonUniformInsertElement", "ExpandNonUniformInsertElement",
                        false, false)

namespace {
class ClampNegativeMipLODBiasToZero : public FunctionPass {
public:
  static char ID;
  ClampNegativeMipLODBiasToZero() : FunctionPass(ID) {
    initializeClampNegativeMipLODBiasToZeroPass(*PassRegistry::getPassRegistry());
  }
  llvm::StringRef getPassName() const override { return "ClampNegativeMipLODBiasToZero"; }
  bool runOnFunction(Function &F) override;

private:
  bool processSampleInst(llvm::CallInst *CI);
  int getBiasOperandIndex(llvm::GenISAIntrinsic::ID InstId) const;
};
} // namespace

char ClampNegativeMipLODBiasToZero::ID = 0;
FunctionPass *IGC::createClampNegativeMipLODBiasToZeroPass() { return new ClampNegativeMipLODBiasToZero(); }

// Maps the GenISA sample intrinsic IDs that take a mip/LOD bias operand
// to the index of that operand. Unsupported instructions return -1
int ClampNegativeMipLODBiasToZero::getBiasOperandIndex(GenISAIntrinsic::ID InstId) const {
  switch (InstId) {
  case GenISAIntrinsic::GenISA_sampleBptr:
    return 0;
  case GenISAIntrinsic::GenISA_sampleBCptr:
    return 1;
  default:
    return -1;
  }
}

bool ClampNegativeMipLODBiasToZero::processSampleInst(CallInst *CI) {
  GenIntrinsicInst *GII = dyn_cast<GenIntrinsicInst>(CI);
  if (!GII)
    return false;

  GenISAIntrinsic::ID InstId = GII->getIntrinsicID();
  int BiasIdx = getBiasOperandIndex(InstId);
  if (BiasIdx < 0)
    return false;

  Value *Bias = CI->getArgOperand(BiasIdx);
  Constant *Zero = ConstantFP::get(Bias->getType(), 0.0);

  // If the bias is a negative constant, replace with 0. Otherwise no change is needed
  if (auto *CFP = dyn_cast<ConstantFP>(Bias)) {
    if (!CFP->isNegative())
      return false;

    CI->setArgOperand(BiasIdx, Zero);
    return true;
  }

  IRBuilder<> Builder(CI);

  Function *MaxnumFn = IGCLLVM::getOrInsertDeclaration(CI->getModule(), Intrinsic::maxnum, Bias->getType());
  Value *ClampedBias = Builder.CreateCall(MaxnumFn, {Bias, Zero});

  CI->setArgOperand(BiasIdx, ClampedBias);

  return true;
}

bool ClampNegativeMipLODBiasToZero::runOnFunction(Function &F) {
  bool Changed = false;

  SmallVector<CallInst *, 16> SampleInsts;
  for (auto &I : instructions(F)) {
    if (auto *CI = dyn_cast<CallInst>(&I)) {
      if (isa<GenIntrinsicInst>(CI))
        SampleInsts.push_back(CI);
    }
  }

  for (CallInst *CI : SampleInsts) {
    Changed |= processSampleInst(CI);
  }

  return Changed;
}

IGC_INITIALIZE_PASS_BEGIN(ClampNegativeMipLODBiasToZero, "ClampNegativeMipLODBiasToZero",
                          "ClampNegativeMipLODBiasToZero", false, false)
IGC_INITIALIZE_PASS_END(ClampNegativeMipLODBiasToZero, "ClampNegativeMipLODBiasToZero", "ClampNegativeMipLODBiasToZero",
                        false, false)

////////////////////////////////////////////////////////////////////////
// LogicalAndToBranch trying to find logical AND like below:
//    res = simpleCond0 && complexCond1
// and convert it to:
//    if simpleCond0
//        res = complexCond1
//    else
//        res = false
namespace {
class LogicalAndToBranch : public FunctionPass {
public:
  static char ID;
  const int NUM_INST_THRESHOLD = 32;
  LogicalAndToBranch();

  StringRef getPassName() const override { return "LogicalAndToBranch"; }

  bool runOnFunction(Function &F) override;

protected:
  SmallPtrSet<Instruction *, 8> m_sched;

  // schedule instruction up before insertPos
  bool scheduleUp(BasicBlock *bb, Value *V, Instruction *&insertPos);

  // check if it's safe to convert instructions between cond0 & cond1,
  // moveInsts are the values referened out of (cond0, cond1), we need to
  // move them before cond0
  bool isSafeToConvert(Instruction *cond0, Instruction *cond1, smallvector<Instruction *, 8> &moveInsts);

  void convertAndToBranch(Instruction *opAnd, Instruction *cond0, Instruction *cond1, BasicBlock *&newBB);
};
} // namespace

IGC_INITIALIZE_PASS_BEGIN(LogicalAndToBranch, "logicalAndToBranch", "logicalAndToBranch", false, false)
IGC_INITIALIZE_PASS_END(LogicalAndToBranch, "logicalAndToBranch", "logicalAndToBranch", false, false)

char LogicalAndToBranch::ID = 0;
FunctionPass *IGC::createLogicalAndToBranchPass() { return new LogicalAndToBranch(); }

LogicalAndToBranch::LogicalAndToBranch() : FunctionPass(ID) {
  initializeLogicalAndToBranchPass(*PassRegistry::getPassRegistry());
}

bool LogicalAndToBranch::scheduleUp(BasicBlock *bb, Value *V, Instruction *&insertPos) {
  Instruction *inst = dyn_cast<Instruction>(V);
  if (!inst)
    return false;

  if (inst->getParent() != bb || isa<PHINode>(inst))
    return false;

  if (m_sched.count(inst)) {
    if (insertPos && !isInstPrecede(inst, insertPos))
      insertPos = inst;
    return false;
  }

  bool changed = false;

  for (auto OI = inst->op_begin(), OE = inst->op_end(); OI != OE; ++OI) {
    changed |= scheduleUp(bb, OI->get(), insertPos);
  }
  m_sched.insert(inst);

  if (insertPos && isInstPrecede(inst, insertPos))
    return changed;

  if (insertPos) {
    inst->removeFromParent();
    IGCLLVM::insertBefore(inst, insertPos);
  }

  return true;
}

// split original basic block from:
//   original BB:
//     %cond0 =
//     ...
//     %cond1 =
//     %andRes = and i1 %cond0, %cond1
//     ...
// to:
//    original BB:
//      %cond0 =
//      if %cond0, if.then, if.else
//
//    if.then:
//      ...
//      %cond1 =
//      br if.end
//
//    if.else:
//      br if.end
//
//    if.end:
//       %andRes = phi [%cond1, if.then], [false, if.else]
//       ...
void LogicalAndToBranch::convertAndToBranch(Instruction *opAnd, Instruction *cond0, Instruction *cond1,
                                            BasicBlock *&newBB) {

  BasicBlock *bb = opAnd->getParent();
  BasicBlock *bbThen, *bbElse, *bbEnd;

  Instruction *splitBefore = IGCLLVM::getNextNonDebugInstruction(cond0);
  bbThen = bb->splitBasicBlock(splitBefore->getIterator(), "if.then");
  bbElse = bbThen->splitBasicBlock(opAnd, "if.else");
  bbEnd = bbElse->splitBasicBlock(opAnd, "if.end");

  bb->getTerminator()->eraseFromParent();
  IGCLLVM::CondBrInst *condBr = IGCLLVM::CondBrInst::Create(cond0, bbThen, bbElse, bb);
  condBr->setDebugLoc(splitBefore->getDebugLoc());

  bbThen->getTerminator()->eraseFromParent();
  IGCLLVM::UncondBrInst *uncondBr = IGCLLVM::UncondBrInst::Create(bbEnd, bbThen);
  uncondBr->setDebugLoc(opAnd->getDebugLoc());

  PHINode *phi = PHINode::Create(opAnd->getType(), 2, "", IGCLLVM::insertPosition(opAnd));
  phi->addIncoming(cond1, bbThen);
  phi->addIncoming(ConstantInt::getFalse(opAnd->getType()), bbElse);
  phi->setDebugLoc(opAnd->getDebugLoc());

  opAnd->replaceAllUsesWith(phi);
  opAnd->eraseFromParent();

  newBB = bbEnd;
}

bool LogicalAndToBranch::isSafeToConvert(Instruction *cond0, Instruction *cond1,
                                         smallvector<Instruction *, 8> &moveInsts) {
  BasicBlock::iterator is0(cond0);
  BasicBlock::iterator is1(cond1);

  bool isSafe = true;
  SmallPtrSet<Value *, 32> iset;

  iset.insert(cond1);
  for (auto i = ++is0; i != is1; ++i) {
    if (i->mayHaveSideEffects()) {
      isSafe = false;
      break;
    }
    iset.insert(&(*i));
  }

  if (!isSafe) {
    return false;
  }

  is0 = cond0->getIterator();
  // check if the values in between are used elsewhere
  for (auto i = ++is0; i != is1; ++i) {
    Instruction *inst = &*i;
    for (auto ui : inst->users()) {
      if (iset.count(ui) == 0) {
        moveInsts.push_back(inst);
        break;
      }
    }
  }
  return isSafe;
}

bool LogicalAndToBranch::runOnFunction(Function &F) {
  bool changed = false;
  if (IGC_IS_FLAG_DISABLED(EnableLogicalAndToBranch)) {
    return changed;
  }

  for (auto BI = F.begin(), BE = F.end(); BI != BE;) {
    // advance iterator before handling current BB
    BasicBlock *bb = &*BI++;

    for (auto II = bb->begin(), IE = bb->end(); II != IE;) {
      Instruction *inst = &(*II++);

      // search for "and i1"
      if (inst->getOpcode() == BinaryOperator::And && inst->getType()->isIntegerTy(1)) {
        Instruction *s0 = dyn_cast<Instruction>(inst->getOperand(0));
        Instruction *s1 = dyn_cast<Instruction>(inst->getOperand(1));
        if (s0 && s1 && !isa<PHINode>(s0) && !isa<PHINode>(s1) && s0->hasOneUse() && s1->hasOneUse() &&
            s0->getParent() == bb && s1->getParent() == bb) {
          if (isInstPrecede(s1, s0)) {
            std::swap(s0, s1);
          }
          BasicBlock::iterator is0(s0);
          BasicBlock::iterator is1(s1);
          auto distance = std::count_if(is0, is1, [](const auto &i) { return !isDbgIntrinsic(&i); });

          if (distance < NUM_INST_THRESHOLD) {
            continue;
          }

          smallvector<Instruction *, 8> moveInsts;
          if (isSafeToConvert(s0, inst, moveInsts)) {
            // if values defined between s0 & inst(branch) are referenced
            // outside of (s0, inst), they need to be moved before
            // s0 to keep SSA form.
            for (auto inst : moveInsts)
              scheduleUp(bb, inst, s0);
            m_sched.clear();

            // IE need to be updated since original BB is splited
            convertAndToBranch(inst, s0, s1, bb);
            IE = bb->end();
            changed = true;
          }
        }
      }
    }
  }

  return changed;
}

// clean PHINode does the following:
//   given the following:
//     a = phi (x, b0), (x, b1)
//   this pass will replace 'a' with 'x', and as result, phi is removed.
//
// Special note:
//   LCSSA PHINode has a single incoming value. Make sure it is not removed
//   as WIA uses lcssa phi as a seperator between a uniform value inside loop
//   and non-uniform value outside a loop.  For example:
//      B0:
//             i = 0;
//      Loop:
//             i_0 = phi (0, B0)  (t, Bn)
//             .... <use i_0>
//             if (divergent cond)
//      Bi:
//                goto out;
//      Bn:
//             t = i_0 + 1;
//             if (t < N) goto Loop;
//             goto output;
//      out:
//             i_1 = phi (i_0, Bi)    <-- lcssa phi node
//      ....
//      output:
//   Here, i_0 is uniform within the loop,  but it is not outside loop as each WI will
//   exit with different i, thus i_1 is non-uniform. (Note that removing lcssa might be
//   bad in performance, but it should not cause any functional issue.)
//
// This is needed to avoid generating the following code for which vISA cannot generate
// the correct code:
//   i = 0;             // i is uniform
//   Loop:
//         x = i + 1      // x is uniform
//     B0  if (divergent-condition)
//            <code1>
//     B1  else
//            z = array[i]
//     B2  endif
//         i = phi (x, B0), (x, B1)
//         ......
//     if (i < n) goto Loop
//
// Generated code (visa) (phi becomes mov in its incoming BBs).
//
//   i = 0;             // i is uniform
//   Loop:
//         (W) x = i + 1      // x is uniform, NoMask
//     B0  if (divergent-condition)
//            <code1>
//         (W) i = x         // noMask
//     B1  else
//            z = array[i]
//         (W) i = x         // noMask
//     B2  endif
//         ......
//         if (i < n) goto Loop
//
// In the 1st iteration, 'z' should be array[0].  Assume 'if' is divergent, thus both B0 and B1
// blocks will be executed. As result, the value of 'i' after B0 will be x, which is 1. And 'z'
// will take array[1], which is wrong (correct one is array[0]).
//
// This case happens if phi is uniform, which means all phis' incoming values are identical
// and uniform (current hehavior of WIAnalysis). Note that the identical values means this phi
// is no longer needed.  Once such a phi is removed,  we will never generate code like one shown
// above and thus, no wrong code will be generated from visa.
//
// This pass will be invoked at place close to the Emit pass, where WIAnalysis will be invoked,
// so that IR between this pass and WIAnalysis stays the same, at least no new PHINodes like this
// will be generated.
//
namespace {
class CleanPHINode : public FunctionPass {
public:
  static char ID;
  CleanPHINode();

  StringRef getPassName() const override { return "CleanPhINode"; }

  bool runOnFunction(Function &F) override;
};
} // namespace

#undef PASS_FLAG
#undef PASS_DESCRIPTION
#undef PASS_CFG_ONLY
#undef PASS_ANALYSIS
#define PASS_FLAG "igc-cleanphinode"
#define PASS_DESCRIPTION "Clean up PHINode"
#define PASS_CFG_ONLY false
#define PASS_ANALYSIS false
IGC_INITIALIZE_PASS_BEGIN(CleanPHINode, PASS_FLAG, PASS_DESCRIPTION, PASS_CFG_ONLY, PASS_ANALYSIS)
IGC_INITIALIZE_PASS_END(CleanPHINode, PASS_FLAG, PASS_DESCRIPTION, PASS_CFG_ONLY, PASS_ANALYSIS)

char CleanPHINode::ID = 0;
FunctionPass *IGC::createCleanPHINodePass() { return new CleanPHINode(); }

CleanPHINode::CleanPHINode() : FunctionPass(ID) { initializeCleanPHINodePass(*PassRegistry::getPassRegistry()); }

bool CleanPHINode::runOnFunction(Function &F) {
  bool changed = false;
  for (BasicBlock &BB : F) {
    auto II = BB.begin();
    auto IE = BB.end();
    while (II != IE) {
      auto currII = II;
      ++II;
      PHINode *PHI = dyn_cast<PHINode>(currII);
      if (PHI == nullptr) {
        // proceed to the next BB
        break;
      }
      if (PHI->getNumIncomingValues() == 1) {
        // Keep LCSSA PHI as uniform analysis needs it.
        continue;
      }

      if (PHI->getNumIncomingValues() > 0) // sanity
      {
        Value *sameVal = PHI->getIncomingValue(0);
        bool isAllSame = true;
        for (unsigned i = 1, sz = PHI->getNumIncomingValues(); i < sz; ++i) {
          if (sameVal != PHI->getIncomingValue(i)) {
            isAllSame = false;
            break;
          }
        }
        if (isAllSame) {
          PHI->replaceAllUsesWith(sameVal);
          PHI->eraseFromParent();
          changed = true;
        }
      }
    }
  }
  return changed;
}

namespace {
class InsertBranchOpt : public FunctionPass {
public:
  static char ID;
  InsertBranchOpt();

  StringRef getPassName() const override { return "InsertBranchOpt"; }

  bool runOnFunction(Function &F) override;
  void atomicSplitOpt(Function &F, int mode);
  void ThreeWayLoadSpiltOpt(Function &F);
  void findOptCases(SelectInst *I);
  bool HasSrcFromEE(Instruction *I, uint selNum, Instruction *&loadInst);
  virtual void getAnalysisUsage(llvm::AnalysisUsage &AU) const override {
    AU.addRequired<CodeGenContextWrapper>();
    AU.addRequired<DominatorTreeWrapperPass>();
    AU.addRequired<PostDominatorTreeWrapperPass>();
  }

private:
  struct loadGroup {
    CmpInst *cmpInst0, *cmpInst1;
    SelectInst *selInst[2][4];
    Instruction *toMovInst0[4], *toMovInst1[4], *toMovInst2[4];
    PHINode *newPhi[3][4];
    GenIntrinsicInst *dclInst0, *dclInst1;
    uint num;
  };

  std::vector<loadGroup> SplitGroup;
  CodeGenContext *pContext = nullptr;
  void CreateBranchBlock(Function &F, Value *cmpI, loadGroup &lg, Instruction *inst[], int groupID);
};
} // namespace

namespace {
class MergeMemFromBranchOpt : public FunctionPass, public llvm::InstVisitor<MergeMemFromBranchOpt> {
public:
  static char ID;
  MergeMemFromBranchOpt();

  StringRef getPassName() const override { return "MergeMemFromBranchOpt"; }

  bool runOnFunction(Function &F) override;

  void visitCallInst(llvm::CallInst &C);
  void visitTypedWrite(llvm::CallInst *inst);

private:
  bool changed = false;
};
} // namespace

#undef PASS_FLAG
#undef PASS_DESCRIPTION
#undef PASS_CFG_ONLY
#undef PASS_ANALYSIS
#define PASS_FLAG "igc-MergeMemFromBranchOpt"
#define PASS_DESCRIPTION "Merge Mem from Branch Opt"
#define PASS_CFG_ONLY false
#define PASS_ANALYSIS false
IGC_INITIALIZE_PASS_BEGIN(MergeMemFromBranchOpt, PASS_FLAG, PASS_DESCRIPTION, PASS_CFG_ONLY, PASS_ANALYSIS)
IGC_INITIALIZE_PASS_END(MergeMemFromBranchOpt, PASS_FLAG, PASS_DESCRIPTION, PASS_CFG_ONLY, PASS_ANALYSIS)

/*
This optimization merge the UAV writes from if/else branch to the common successor to avoid partial writes
ex: Change
    Label-1337.i:                                     ; preds = %Label-1339.i, %Label-1780.i
      <skip instructions>
      %494 = inttoptr i32 %0 to %__2D_DIM_Resource addrspace(2490368)*
      call void @llvm.genx.GenISA.typedwrite.p2490368__2D_DIM_Resource(%__2D_DIM_Resource addrspace(2490368)* %494, i32
%17, i32 %18, i32 0, i32 0, float %491, float %492, float %493, float %Temp-2360.i163) br label %Output Label-1313.i: ;
preds = %Label-1577.i %495 = inttoptr i32 %0 to %__2D_DIM_Resource addrspace(2490368)* call void
@llvm.genx.GenISA.typedwrite.p2490368__2D_DIM_Resource(%__2D_DIM_Resource addrspace(2490368)* %495, i32 %17, i32 %18,
i32 0, i32 0, float %scalar39, float %scalar40, float %scalar41, float %scalar42) br label %Output Output: ; preds =
%Label-1313.i, %Label-1337.i ret void to Output:                                           ; preds = %Label-1313.i,
%Label-1337.i %494 = phi float [ %scalar39, %Label-1313.i ], [ %491, %Label-1337.i ] %495 = phi float [ %scalar40,
%Label-1313.i ], [ %492, %Label-1337.i ] %496 = phi float [ %scalar41, %Label-1313.i ], [ %493, %Label-1337.i ] %497 =
phi float [ %scalar42, %Label-1313.i ], [ %Temp-2360.i163, %Label-1337.i ] %498 = inttoptr i32 %0 to %__2D_DIM_Resource
addrspace(2490368)* call void @llvm.genx.GenISA.typedwrite.p2490368__2D_DIM_Resource(%__2D_DIM_Resource
addrspace(2490368)* %498, i32 %17, i32 %18, i32 0, i32 0, float %494, float %495, float %496, float %497) ret void
    }
*/

char MergeMemFromBranchOpt::ID = 0;
FunctionPass *IGC::createMergeMemFromBranchOptPass() { return new MergeMemFromBranchOpt(); }

MergeMemFromBranchOpt::MergeMemFromBranchOpt() : FunctionPass(ID), changed(false) {
  initializeMergeMemFromBranchOptPass(*PassRegistry::getPassRegistry());
}

void MergeMemFromBranchOpt::visitTypedWrite(llvm::CallInst *inst) {
  std::vector<CallInst *> callSet;
  // last instruction in the BB
  if (isa<IGCLLVM::CondBrInst, IGCLLVM::UncondBrInst>(inst->getNextNode())) {
    BasicBlock *BB = inst->getParent();
    // the basicblock with inst has single successor BB
    if (BasicBlock *succBB = BB->getSingleSuccessor()) {
      callSet.push_back(inst);
      // find the other BB with the same successor
      for (auto *BB2 : predecessors(succBB)) {
        if (BB2 != BB && BB2->getSingleSuccessor()) {
          Instruction *br = BB2->getTerminator();
          if (br && br->getPrevNode()) {
            if (llvm::GenIntrinsicInst *giInst = llvm::dyn_cast<GenIntrinsicInst>(br->getPrevNode())) {
              if (giInst->getIntrinsicID() == GenISAIntrinsic::GenISA_typedwrite ||
                  giInst->getIntrinsicID() == GenISAIntrinsic::GenISA_typedwriteMS) {
                IntToPtrInst *itp0 = dyn_cast<IntToPtrInst>(inst->getOperand(0));
                IntToPtrInst *itp1 = dyn_cast<IntToPtrInst>(giInst->getOperand(0));

                if (itp0 && itp1 &&
                    (itp0->getType()->getPointerAddressSpace() == itp1->getType()->getPointerAddressSpace()) &&
                    (itp0->getOperand(0) == itp1->getOperand(0)) && (giInst->getOperand(1) == inst->getOperand(1)) &&
                    (giInst->getOperand(2) == inst->getOperand(2)) && (giInst->getOperand(3) == inst->getOperand(3)) &&
                    (giInst->getOperand(4) == inst->getOperand(4))) {
                  callSet.push_back(giInst);
                }
              }
            }
          }
        }
      }

      if (callSet.size() < 2)
        return;

      // If succBB has predecessors that don't have a matching typedwrite,
      // create an intermediate block so we only merge the typedwrite paths.
      BasicBlock *mergeBB = succBB;
      if (!succBB->hasNPredecessors(callSet.size())) {
        mergeBB = BasicBlock::Create(succBB->getContext(), VALUE_NAME(succBB->getName() + ".mergemem"),
                                     succBB->getParent(), succBB);
        IGCLLVM::UncondBrInst::Create(succBB, mergeBB);

        // Collect the set of blocks being redirected.
        SmallPtrSet<BasicBlock *, 4> redirectedBlocks;
        for (auto *CI : callSet)
          redirectedBlocks.insert(CI->getParent());

        // Update PHI nodes in succBB: for each PHI, create a
        // corresponding PHI in mergeBB for the redirected predecessors,
        // then replace their entries with a single entry from mergeBB.
        for (auto &I : *succBB) {
          auto *PN = dyn_cast<PHINode>(&I);
          if (!PN)
            break;

          PHINode *newPN = PHINode::Create(PN->getType(), callSet.size(), VALUE_NAME(PN->getName() + ".mm"),
                                           IGCLLVM::insertPosition(&mergeBB->front()));

          for (auto *CI : callSet) {
            BasicBlock *pred = CI->getParent();
            newPN->addIncoming(PN->getIncomingValueForBlock(pred), pred);
          }

          // Remove the redirected entries from the original PHI and
          // add a single entry from mergeBB.
          for (auto *pred : redirectedBlocks)
            PN->removeIncomingValue(pred, /*DeletePHIIfEmpty=*/false);
          PN->addIncoming(newPN, mergeBB);
        }

        // Redirect the typedwrite predecessors to the new merge block.
        for (auto *CI : callSet) {
          auto *br = CI->getParent()->getTerminator();
          br->replaceUsesOfWith(succBB, mergeBB);
        }
      }

      // start the conversion
      changed = 1;

      // create phi nodes for the data used by typedwrite
      PHINode *p8 = PHINode::Create(inst->getOperand(8)->getType(), callSet.size(), "",
                                    IGCLLVM::insertPosition(&(mergeBB->front())));
      PHINode *p7 = PHINode::Create(inst->getOperand(7)->getType(), callSet.size(), "",
                                    IGCLLVM::insertPosition(&(mergeBB->front())));
      PHINode *p6 = PHINode::Create(inst->getOperand(6)->getType(), callSet.size(), "",
                                    IGCLLVM::insertPosition(&(mergeBB->front())));
      PHINode *p5 = PHINode::Create(inst->getOperand(5)->getType(), callSet.size(), "",
                                    IGCLLVM::insertPosition(&(mergeBB->front())));
      PHINode *itp = PHINode::Create(inst->getOperand(0)->getType(), callSet.size(), "",
                                     IGCLLVM::insertPosition(&(mergeBB->front())));
      for (unsigned int i = 0; i < callSet.size(); i++) {
        itp->addIncoming(callSet[i]->getOperand(0), callSet[i]->getParent());
        p5->addIncoming(callSet[i]->getOperand(5), callSet[i]->getParent());
        p6->addIncoming(callSet[i]->getOperand(6), callSet[i]->getParent());
        p7->addIncoming(callSet[i]->getOperand(7), callSet[i]->getParent());
        p8->addIncoming(callSet[i]->getOperand(8), callSet[i]->getParent());
      }

      // move the first typedwrite instruction into mergeBB
      inst->removeFromParent();
      IGCLLVM::insertBefore(inst, &*mergeBB->getFirstInsertionPt());

      // set the inst srcs to results from phi nodes above
      inst->setOperand(0, itp);
      inst->setOperand(5, p5);
      inst->setOperand(6, p6);
      inst->setOperand(7, p7);
      inst->setOperand(8, p8);

      // erase the other typedwrite instructions
      for (unsigned int i = 1; i < callSet.size(); i++) {
        callSet[i]->eraseFromParent();
      }
    }
  }
}

void MergeMemFromBranchOpt::visitCallInst(CallInst &C) {
  if (llvm::GenIntrinsicInst *inst = llvm::dyn_cast<GenIntrinsicInst>(&C)) {
    if (inst->getIntrinsicID() == GenISAIntrinsic::GenISA_typedwrite ||
        inst->getIntrinsicID() == GenISAIntrinsic::GenISA_typedwriteMS) {
      visitTypedWrite(inst);
    }
  }
}

bool MergeMemFromBranchOpt::runOnFunction(Function &F) {
  visit(F);
  return changed;
}

namespace {
class SinkLoadOpt : public FunctionPass, public llvm::InstVisitor<SinkLoadOpt> {
public:
  static char ID;
  SinkLoadOpt();

  bool runOnFunction(Function &F) override;

  virtual StringRef getPassName() const override { return IGCOpts::SinkLoadOptPass; }

  virtual void getAnalysisUsage(llvm::AnalysisUsage &AU) const override {
    AU.setPreservesCFG();
    AU.addRequired<CodeGenContextWrapper>();
  }

  bool sinkLoadInstruction(Function &F);

private:
  bool changed = false;
};
} // namespace

#undef PASS_FLAG
#undef PASS_DESCRIPTION
#undef PASS_CFG_ONLY
#undef PASS_ANALYSIS
#define PASS_FLAG "igc-SinkLoadOpt"
#define PASS_DESCRIPTION "load sinking Opt"
#define PASS_CFG_ONLY false
#define PASS_ANALYSIS false
IGC_INITIALIZE_PASS_BEGIN(SinkLoadOpt, PASS_FLAG, PASS_DESCRIPTION, PASS_CFG_ONLY, PASS_ANALYSIS)
IGC_INITIALIZE_PASS_END(SinkLoadOpt, PASS_FLAG, PASS_DESCRIPTION, PASS_CFG_ONLY, PASS_ANALYSIS)

char SinkLoadOpt::ID = 0;
FunctionPass *IGC::createSinkLoadOptPass() { return new SinkLoadOpt(); }

SinkLoadOpt::SinkLoadOpt() : FunctionPass(ID), changed(false) {
  initializeSinkLoadOptPass(*PassRegistry::getPassRegistry());
}

bool SinkLoadOpt::sinkLoadInstruction(Function &F) {
  std::vector<std::pair<Instruction *, Instruction *>> moveInst;
  for (auto &BB : F) {
    for (auto BI = BB.begin(), BE = BB.end(); BI != BE; ++BI) {
      GenIntrinsicInst *CI = dyn_cast<GenIntrinsicInst>(BI);
      if (CI && (CI->getIntrinsicID() == GenISAIntrinsic::GenISA_ldraw_indexed ||
                 CI->getIntrinsicID() == GenISAIntrinsic::GenISA_ldrawvector_indexed)) {
        uint32_t Addrspace = CI->getArgOperand(0)->getType()->getPointerAddressSpace();
        BufferType BufTy = GetBufferType(Addrspace);
        BufferAccessType Access = getDefaultAccessType(BufTy);
        if (Access == BufferAccessType::ACCESS_READ) {
          if (CI->hasOneUse()) {
            // if the load only has one use, move it to right before the use.
            Instruction *useInst = dyn_cast<Instruction>(*(CI->user_begin()));
            if (useInst && !isa<PHINode>(useInst) && CI->getNextNode() != useInst) {
              moveInst.push_back(std::pair(cast<Instruction>(CI), useInst));
            }
          } else {
            // if all the use are extractelement, and they are all in the same BB.
            // move the load and extractelement into the beginning of this BB.
            std::vector<ExtractElementInst *> ee;
            std::vector<Instruction *> eeUser;
            bool stop = 0;
            BasicBlock *useBlock = CI->getParent();
            for (auto *iter : CI->users()) {
              if (ExtractElementInst *eeTemp = dyn_cast<ExtractElementInst>(iter)) {
                for (auto *eeUseIter : eeTemp->users()) {
                  Instruction *eeUseInst = dyn_cast<Instruction>(eeUseIter);
                  if (!eeUseInst || eeUseInst->getParent() != useBlock || isa<PHINode>(eeUseIter)) {
                    stop = 1;
                    break;
                  }
                  eeUser.push_back(eeUseInst);
                }
                if (!stop) {
                  ee.push_back(eeTemp);
                }
              } else {
                stop = 1;
                break;
              }
            }
            if (stop || ee.size() == 0)
              continue;

            // find the first used to move the load/ee down
            Instruction *currentInst = CI->getNextNode();
            Instruction *insertLocation = nullptr;
            while (currentInst && !currentInst->isTerminator() && currentInst->getParent() == useBlock) {
              for (unsigned int i = 0; i < eeUser.size(); i++) {
                if (currentInst == eeUser[i]) {
                  insertLocation = currentInst;
                  break;
                }
              }
              if (insertLocation)
                break;
              currentInst = currentInst->getNextNode();
            }

            if (!insertLocation)
              continue;

            // store the instructions to be moved
            for (unsigned int i = 0; i < ee.size(); i++) {
              moveInst.push_back(std::pair(cast<Instruction>(ee[i]), insertLocation));
            }
            moveInst.push_back(std::pair(cast<Instruction>(CI), insertLocation));
          }
        }
      }
    }
  }

  if (moveInst.size()) {
    for (auto &mi : reverse(moveInst)) {
      IGCLLVM::moveBefore(mi.first, mi.second);
    }
    return true;
  }
  return false;
}

bool SinkLoadOpt::runOnFunction(Function &F) {
  auto ctx = getAnalysis<CodeGenContextWrapper>().getCodeGenContext();
  if (isOptDisabledForFunction(ctx->getModuleMetaData(), getPassName(), &F))
    return false;

  bool changed = sinkLoadInstruction(F);

  return changed;
}

#undef PASS_FLAG
#undef PASS_DESCRIPTION
#undef PASS_CFG_ONLY
#undef PASS_ANALYSIS
#define PASS_FLAG "igc-InsertBranchOpt"
#define PASS_DESCRIPTION "Insert Branch Opt"
#define PASS_CFG_ONLY false
#define PASS_ANALYSIS false
IGC_INITIALIZE_PASS_BEGIN(InsertBranchOpt, PASS_FLAG, PASS_DESCRIPTION, PASS_CFG_ONLY, PASS_ANALYSIS)
IGC_INITIALIZE_PASS_END(InsertBranchOpt, PASS_FLAG, PASS_DESCRIPTION, PASS_CFG_ONLY, PASS_ANALYSIS)

char InsertBranchOpt::ID = 0;
FunctionPass *IGC::createInsertBranchOptPass() { return new InsertBranchOpt(); }

InsertBranchOpt::InsertBranchOpt() : FunctionPass(ID) {
  initializeInsertBranchOptPass(*PassRegistry::getPassRegistry());
}

bool InsertBranchOpt::HasSrcFromEE(Instruction *I, uint selNum, Instruction *&loadInst) {
  std::vector<Instruction *> traceBackInst;
  int itemID = 0;
  uint maxSearchQueueSize = 10;
  traceBackInst.push_back(I);
  while (itemID != traceBackInst.size()) {
    Instruction *tbInst = traceBackInst[itemID];
    if (ExtractElementInst *eetemp = dyn_cast<ExtractElementInst>(tbInst)) {
      Instruction *load = dyn_cast<Instruction>(eetemp->getOperand(0));
      if (BitCastInst *BCinst = dyn_cast<BitCastInst>(load)) {
        load = dyn_cast<Instruction>(BCinst->getOperand(0));
      }
      // load in the same BB as the extractElement
      if (load->getParent() == I->getParent() && !load->hasNUsesOrMore(1 + selNum) && eetemp->hasOneUse()) {
        loadInst = load;
        return true;
      }
    } else {
      for (uint srci = 0; srci < tbInst->getNumOperands(); srci++) {
        Instruction *temp = dyn_cast<Instruction>(tbInst->getOperand(srci));
        if (temp && traceBackInst.size() < maxSearchQueueSize && temp->getParent() == I->getParent()) {
          traceBackInst.push_back(temp);
        }
      }
    }
    itemID++;
  }
  return false;
}

void InsertBranchOpt::findOptCases(SelectInst *I) {
  loadGroup lg;
  memset(&lg, 0, sizeof(loadGroup));
  lg.selInst[1][0] = dyn_cast<SelectInst>(I);
  if (lg.selInst[1][0]) {
    // only start when this is the first select in the sequence
    // skip over bitcast
    Instruction *tempNode = lg.selInst[1][0]->getPrevNode();
    if (!tempNode)
      return;

    if (dyn_cast<BitCastInst>(tempNode))
      tempNode = tempNode->getPrevNode();

    if (dyn_cast<SelectInst>(tempNode))
      return;

    // selInst[0][0] src 1 needs to come from another select inst
    lg.selInst[0][0] = dyn_cast<SelectInst>(lg.selInst[1][0]->getOperand(1));
    if (!lg.selInst[0][0])
      return;

    // record the select condition
    lg.cmpInst0 = dyn_cast<CmpInst>(lg.selInst[0][0]->getOperand(0));
    lg.cmpInst1 = dyn_cast<CmpInst>(lg.selInst[1][0]->getOperand(0));

    if (!lg.cmpInst0 || !lg.cmpInst1)
      return;

    // cmpInst comes from inputVec and constant
    lg.dclInst0 = dyn_cast<GenIntrinsicInst>(lg.cmpInst0->getOperand(0));
    lg.dclInst1 = dyn_cast<GenIntrinsicInst>(lg.cmpInst1->getOperand(0));
    if (!lg.dclInst0 || !lg.dclInst1)
      return;

    if (lg.dclInst0->getIntrinsicID() != GenISAIntrinsic::GenISA_DCL_inputVec ||
        lg.dclInst1->getIntrinsicID() != GenISAIntrinsic::GenISA_DCL_inputVec ||
        !dyn_cast<Constant>(lg.cmpInst0->getOperand(1)) || !dyn_cast<Constant>(lg.cmpInst1->getOperand(1)))
      return;

    // find the other select instructions in the sequence with the same select condition
    uint numSel = 1;
    for (int i = 1; i < 4; i++) {
      // selInst[1][*] src 1 need to come from another select inst
      // selInst[1][*] needs to have the same cmp (sel condition)
      // selInst[0][*] needs to have the same cmp (sel condition)
      tempNode = dyn_cast<BitCastInst>(lg.selInst[1][i - 1]->getNextNode());
      if (tempNode) {
        // skip over bitcast and find the next instruction
        lg.selInst[1][i] = dyn_cast<SelectInst>(tempNode->getNextNode());
      } else {
        lg.selInst[1][i] = dyn_cast<SelectInst>(lg.selInst[1][i - 1]->getNextNode());
      }

      if (!lg.selInst[1][i] || lg.selInst[1][i]->getOperand(0) != lg.cmpInst1)
        break;

      lg.selInst[0][i] = dyn_cast<SelectInst>(lg.selInst[1][i]->getOperand(1));
      if (!lg.selInst[0][i] || lg.selInst[0][i]->getOperand(0) != lg.cmpInst0)
        break;

      numSel++;
    }

    // only apply opt on 3 or 4 channel cases
    if (numSel != 3 && numSel != 4)
      return;

    for (uint i = 0; i < numSel; i++) {
      Instruction *temp0 = dyn_cast<Instruction>(lg.selInst[0][i]->getOperand(1));
      Instruction *temp1 = dyn_cast<Instruction>(lg.selInst[0][i]->getOperand(2));
      Instruction *temp2 = dyn_cast<Instruction>(lg.selInst[1][i]->getOperand(2));
      Instruction *load0 = nullptr;
      Instruction *load1 = nullptr;
      Instruction *load2 = nullptr;
      if (temp0 && temp1 && temp2 && HasSrcFromEE(temp0, numSel, load0) && HasSrcFromEE(temp1, numSel, load1) &&
          HasSrcFromEE(temp2, numSel, load2)) {
        // three loads can't be the same. We won't be able to break each group into branches if the loads are the same
        if (load0 != load1 && load0 != load2 && load1 != load2) {
          lg.toMovInst0[i] = temp0;
          lg.toMovInst1[i] = temp1;
          lg.toMovInst2[i] = temp2;
        } else
          return;
      } else
        return;
    }

    lg.num = numSel;
    SplitGroup.push_back(lg);
  }
}

void InsertBranchOpt::CreateBranchBlock(Function &F, Value *cmpI, loadGroup &lg, Instruction *inst[], int groupID) {
  Instruction *termatorInst = SplitBlockAndInsertIfThen(cmpI, inst[0], false);

  for (uint i = 0; i < lg.num; i++) {
    IGCLLVM::moveBefore(inst[i], termatorInst);
  }

  Value *zeroF = ConstantFP::get(Type::getFloatTy(F.getContext()), 0.);
  Value *zeroI = ConstantInt::get(Type::getInt32Ty(F.getContext()), 0);

  // set up the new phi nodes
  for (int i = (int)lg.num - 1; i >= 0; i--) {
    lg.newPhi[groupID][i] =
        PHINode::Create(inst[i]->getType(), 2, "", IGCLLVM::insertPosition(&(termatorInst->getSuccessor(0)->front())));
  }

  for (uint i = 0; i < lg.num; i++) {
    inst[i]->replaceUsesOutsideBlock(lg.newPhi[groupID][i], inst[i]->getParent());
    lg.newPhi[groupID][i]->addIncoming(inst[i], inst[i]->getParent());
    if (groupID == 0)
      lg.newPhi[groupID][i]->addIncoming(inst[i]->getType()->isFloatingPointTy() ? zeroF : zeroI,
                                         termatorInst->getParent()->getSinglePredecessor());
    else
      lg.newPhi[groupID][i]->addIncoming(lg.newPhi[groupID - 1][i], termatorInst->getParent()->getSinglePredecessor());
  }

  // replace select with the phi node
  if (groupID > 0) {
    for (uint i = 0; i < lg.num; i++) {
      lg.selInst[groupID - 1][i]->replaceAllUsesWith(lg.newPhi[groupID][i]);
    }
  }
}

void InsertBranchOpt::ThreeWayLoadSpiltOpt(Function &F) {
  // For a pattern with 3 sample / load and only use one of them based on some
  // condition, change it to use branches to only do the one sample / load that matters.

  // For example:
  // load1
  // load2
  // load3
  // temp1 = select cond1, load1, load2
  // temp2 = select cond2, temp1, load3
  //      to
  // if(cond1)
  //      load1
  // if(!cond1 && cond2)
  //      load2
  // if(!cond1 && !cond2)
  //      load3

  // find the cases to optimize and store info in SplitGroup
  for (auto BI = F.begin(), BE = F.end(); BI != BE; BI++) {
    for (auto II = BI->begin(); II != BI->end(); II++) {
      if (SelectInst *inst = dyn_cast<SelectInst>(II)) {
        findOptCases(inst);
      }
    }
  }

  // start making changes to the shader
  // add branching for the load/sample instructions
  std::vector<CmpInst *> movedCmpInst;
  for (std::vector<loadGroup>::iterator iter = SplitGroup.begin(); iter != SplitGroup.end(); iter++) {
    loadGroup lg = *iter;
    // move the cmp insts to the before the sequence
    // if there are multiple sets to optimization and share the same cmp inst, only move the 1st set since
    // it will be before all the other sets already
    bool cmpInst0Moved = false;
    bool cmpInst1Moved = false;
    for (auto mi = movedCmpInst.begin(); mi != movedCmpInst.end(); mi++) {
      if (*mi == lg.cmpInst0) {
        cmpInst0Moved = true;
      } else if (*mi == lg.cmpInst1) {
        cmpInst1Moved = true;
      }
    }

    if (!cmpInst0Moved) {
      lg.cmpInst0->moveAfter(lg.dclInst0);
      movedCmpInst.push_back(lg.cmpInst0);
    }
    if (!cmpInst1Moved) {
      lg.cmpInst1->moveAfter(lg.dclInst1);
      movedCmpInst.push_back(lg.cmpInst1);
    }

    // create branch for cmp0
    CreateBranchBlock(F, lg.cmpInst0, lg, lg.toMovInst0, 0);

    // create branch for !cmp0 && cmp1
    IRBuilder<> builder(dyn_cast<Instruction>(lg.toMovInst1[0]));
    Value *notCmp0 = builder.CreateNot(lg.cmpInst0);
    Value *notCmp0_Cmp1 = builder.CreateAnd(notCmp0, lg.cmpInst1);
    CreateBranchBlock(F, notCmp0_Cmp1, lg, lg.toMovInst1, 1);

    // create branch for !cmp0 && !cmp1
    builder.SetInsertPoint(lg.toMovInst2[0]);
    Value *notCmp1 = builder.CreateNot(lg.cmpInst1);
    Value *notCmp0_notCmp1 = builder.CreateAnd(notCmp0, notCmp1);
    CreateBranchBlock(F, notCmp0_notCmp1, lg, lg.toMovInst2, 2);
  }
}

void InsertBranchOpt::atomicSplitOpt(Function &F, int mode) {
  enum Mode {
    Disable = 0x0,            // Disabled IGC\EnableAtomicBranch = 0x0
    ZeroAdd = BIT(0),         // Enabled IGC\EnableAtomicBranch = 0x1
    UMax = BIT(1),            // Enabled IGC\EnableAtomicBranch = 0x2
    UMin = BIT(2),            // Enabled IGC\EnableAtomicBranch = 0x4
    UntypedSmplLoad = BIT(3), // Enabled IGC\EnableAtomicBranch = 0x8
    StatelessAtomic = BIT(4), // Enabled IGC\EnableAtomicBranch = 0x10
    Atomic64bit = BIT(5),     // Enabled IGC\EnableAtomicBranch = 0x20
    OrZero = BIT(6),          // Enabled IGC\EnableAtomicBranch = 0x40
    AndFF = BIT(7),           // Enabled IGC\EnableAtomicBranch = 0x80
    CheckOr = BIT(8),         // Enabled IGC\EnableAtomicBranch = 0x100
    CheckAnd = BIT(9),        // Enabled IGC\EnableAtomicBranch = 0x200
    SignMin = BIT(10),        // Enabled IGC\EnableAtomicBranch = 0x400
    SignMax = BIT(11)         // Enabled IGC\EnableAtomicBranch = 0x800
  };

  // Allow several modes to be applied
  const bool zeroAddMode = ((mode & ZeroAdd) == ZeroAdd);
  const bool umaxMode = ((mode & UMax) == UMax);
  const bool uminMode = ((mode & UMin) == UMin);
  const bool untypedSmplLoadMode = ((mode & UntypedSmplLoad) == UntypedSmplLoad);
  const bool statelessMode = ((mode & StatelessAtomic) == StatelessAtomic);
  const bool atomic64bitMode = ((mode & Atomic64bit) == Atomic64bit);
  const bool orZeroMode = ((mode & OrZero) == OrZero);
  const bool andFFMode = ((mode & AndFF) == AndFF);
  const bool checkOrMode = ((mode & CheckOr) == CheckOr);
  const bool checkAndMode = ((mode & CheckAnd) == CheckAnd);
  const bool signMinMode = ((mode & SignMin) == SignMin);
  const bool signMaxMode = ((mode & SignMax) == SignMax);

  auto createReadFromAtomic = [=](IRBuilder<> &builder, Instruction *inst, bool isTyped) {
    Constant *zero = ConstantInt::get(inst->getType(), 0);
    Instruction *NewInst = nullptr;

    if (isTyped) {
      Function *pLdIntrinsic = llvm::GenISAIntrinsic::getDeclaration(
          inst->getModule(), GenISAIntrinsic::GenISA_typedread, inst->getOperand(0)->getType());

      SmallVector<Value *, 5> ld_FunctionArgList(5);
      ld_FunctionArgList[0] = inst->getOperand(0);
      ld_FunctionArgList[1] = inst->getOperand(1);
      ld_FunctionArgList[2] = inst->getOperand(2);
      ld_FunctionArgList[3] = inst->getOperand(3);
      ld_FunctionArgList[4] = zero;
      NewInst = builder.CreateCall(pLdIntrinsic, ld_FunctionArgList);
    }
    // Stateless atomic
    else if ((cast<GenIntrinsicInst>(inst))->getIntrinsicID() == GenISAIntrinsic::GenISA_intatomicrawA64) {
      NewInst = builder.CreateLoad(inst->getType(), inst->getOperand(0));
      return NewInst;
    } else {
      std::vector<Type *> types;
      std::vector<Value *> ld_FunctionArgList;
      Function *pLdIntrinsic;
      Value *resourcePtr = inst->getOperand(0);

      // Generate send.smpl ld_lz instruction
      if (untypedSmplLoadMode) {
        types.push_back(IGCLLVM::FixedVectorType::get(builder.getFloatTy(), 4));
        types.push_back(resourcePtr->getType()); // Paired resource
        types.push_back(resourcePtr->getType()); // Resource

        pLdIntrinsic = GenISAIntrinsic::getDeclaration(inst->getModule(), GenISAIntrinsic::GenISA_ldptr, types);

        ld_FunctionArgList.push_back(inst->getOperand(1)); // coordinates x
        ld_FunctionArgList.push_back(zero);                // coordinates y
        ld_FunctionArgList.push_back(zero);                // coordinates z
        ld_FunctionArgList.push_back(zero);                // lod
        ld_FunctionArgList.push_back(llvm::UndefValue::get(resourcePtr->getType()));
        ld_FunctionArgList.push_back(resourcePtr); // src buffer
        ld_FunctionArgList.push_back(zero);        // immediate offset u
        ld_FunctionArgList.push_back(zero);        // immediate offset v
        ld_FunctionArgList.push_back(zero);        // immediate offset w
      }
      // Generate load.ugm instruction
      else {
        alignment_t alignment = (alignment_t)(inst->getType()->getScalarSizeInBits() / 8);

        Type *eltTy =
            inst->getType()->isIntegerTy(64) ? cast<Type>(builder.getInt64Ty()) : cast<Type>(builder.getFloatTy());
        types.push_back(IGCLLVM::FixedVectorType::get(eltTy, 4));
        types.push_back(resourcePtr->getType());
        pLdIntrinsic =
            GenISAIntrinsic::getDeclaration(inst->getModule(), GenISAIntrinsic::GenISA_ldrawvector_indexed, types);

        ld_FunctionArgList.push_back(resourcePtr);
        ld_FunctionArgList.push_back(inst->getOperand(1));
        ld_FunctionArgList.push_back(builder.getInt32((uint32_t)alignment)); // alignment
        ld_FunctionArgList.push_back(builder.getInt1(true));                 // volatile
      }

      NewInst = builder.CreateCall(pLdIntrinsic, ld_FunctionArgList);
    }

    Instruction *ExtractE = cast<Instruction>(builder.CreateExtractElement(NewInst, (uint64_t)0));
    Instruction *castI = cast<Instruction>(builder.CreateBitCast(ExtractE, inst->getType()));
    return castI;
  };

  auto splitBBAndName = [](Instruction *condInst, Instruction *inst, Instruction **ThenTerm, Instruction **ElseTerm,
                           BasicBlock *&MergeBlock) {
    if (ElseTerm) {
      SplitBlockAndInsertIfThenElse(condInst, inst, ThenTerm, ElseTerm);
      BasicBlock *ElseBlock = (*ElseTerm)->getParent();
      ElseBlock->setName("atomic.if.false");
    } else {
      (*ThenTerm) = SplitBlockAndInsertIfThen(condInst, inst, false);
    }
    BasicBlock *ThenBlock = (*ThenTerm)->getParent();
    MergeBlock = inst->getParent();

    ThenBlock->setName("atomic.if.true");
    MergeBlock->setName("atomic.if.end");
  };

  std::vector<std::pair<GenIntrinsicInst *, IGC::AtomicOp>> atomicSplit;
  for (auto BI = F.begin(), BE = F.end(); BI != BE; BI++) {
    for (auto II = BI->begin(); II != BI->end(); II++) {
      if (GenIntrinsicInst *inst = dyn_cast<GenIntrinsicInst>(II)) {
        Instruction *src = nullptr;
        ConstantInt *op = nullptr;
        if (inst->getIntrinsicID() == GenISAIntrinsic::GenISA_intatomictyped) {
          src = dyn_cast<Instruction>(inst->getOperand(4));
          op = dyn_cast<ConstantInt>(inst->getOperand(5));
        } else if (inst->getIntrinsicID() == GenISAIntrinsic::GenISA_intatomicraw ||
                   (statelessMode && inst->getIntrinsicID() == GenISAIntrinsic::GenISA_intatomicrawA64 &&
                    (inst->getOperand(0) == inst->getOperand(1)))) {
          src = dyn_cast<Instruction>(inst->getOperand(2));
          op = dyn_cast<ConstantInt>(inst->getOperand(3));
        }
        if (!src || !op)
          continue;

        // 64-bit atomics are only handled when the dedicated mode is enabled.
        if (inst->getType()->getScalarSizeInBits() == 64 && !atomic64bitMode)
          continue;

        // Normalize the 64-bit atomic op-codes to their 32-bit counterparts.
        // The identity elements and predicates used by this optimization are the
        // same for the 32- and 64-bit variants, so we can reuse the same logic.
        auto normalizeAtomicOp = [](AtomicOp atomicOp) {
          switch (atomicOp) {
          case AtomicOp::EATOMIC_IADD64:
            return AtomicOp::EATOMIC_IADD;
          case AtomicOp::EATOMIC_SUB64:
            return AtomicOp::EATOMIC_SUB;
          case AtomicOp::EATOMIC_UMAX64:
            return AtomicOp::EATOMIC_UMAX;
          case AtomicOp::EATOMIC_UMIN64:
            return AtomicOp::EATOMIC_UMIN;
          case AtomicOp::EATOMIC_OR64:
            return AtomicOp::EATOMIC_OR;
          case AtomicOp::EATOMIC_AND64:
            return AtomicOp::EATOMIC_AND;
          case AtomicOp::EATOMIC_IMIN64:
            return AtomicOp::EATOMIC_IMIN;
          case AtomicOp::EATOMIC_IMAX64:
            return AtomicOp::EATOMIC_IMAX;
          default:
            return atomicOp;
          }
        };

        AtomicOp atomicOp = normalizeAtomicOp(static_cast<AtomicOp>(op->getZExtValue()));

        if ((zeroAddMode && (atomicOp == AtomicOp::EATOMIC_IADD || atomicOp == AtomicOp::EATOMIC_SUB ||
                             atomicOp == AtomicOp::EATOMIC_UMAX)) ||
            (umaxMode && (atomicOp == AtomicOp::EATOMIC_UMAX)) || (uminMode && (atomicOp == AtomicOp::EATOMIC_UMIN)) ||
            ((orZeroMode || checkOrMode) && (atomicOp == AtomicOp::EATOMIC_OR)) ||
            ((andFFMode || checkAndMode) && (atomicOp == AtomicOp::EATOMIC_AND)) ||
            (signMinMode && atomicOp == AtomicOp::EATOMIC_IMIN) ||
            (signMaxMode && atomicOp == AtomicOp::EATOMIC_IMAX)) {
          atomicSplit.push_back(std::make_pair(inst, atomicOp));
        }
      }
    }
  }

  for (auto &[inst, op] : atomicSplit) {
    bool isTyped = false;
    int srcID = 2;
    if (cast<GenIntrinsicInst>(inst)->getIntrinsicID() == GenISAIntrinsic::GenISA_intatomictyped) {
      isTyped = true;
      srcID = 4;
    }

    IRBuilder<> builder(inst);
    Instruction *src = cast<Instruction>(inst->getOperand(srcID));
    Instruction *readI = nullptr;
    Instruction *ThenTerm = nullptr;
    Instruction *ElseTerm = nullptr;
    BasicBlock *MergeBlock = nullptr;

    bool isModified = false;

    if ((zeroAddMode && (op == AtomicOp::EATOMIC_IADD || op == AtomicOp::EATOMIC_SUB)) ||
        (!umaxMode && (op == AtomicOp::EATOMIC_UMAX)) || (!checkOrMode && orZeroMode && (op == AtomicOp::EATOMIC_OR)) ||
        (!checkAndMode && andFFMode && (op == AtomicOp::EATOMIC_AND))) {
      // Create an if-then-else structure.
      // if (src != identity)  identity = 0 for add/sub/umax/or, all-ones for and
      //    use the original atomic inst
      // else
      //    use typedread or load (the atomic is a no-op)
      Value *identity = ConstantInt::getSigned(src->getType(), (op == AtomicOp::EATOMIC_AND) ? -1 : 0);
      Instruction *condInst = cast<Instruction>(builder.CreateICmp(ICmpInst::ICMP_NE, src, identity));
      splitBBAndName(condInst, inst, &ThenTerm, &ElseTerm, MergeBlock);
      IGCLLVM::moveBefore(inst, ThenTerm);

      builder.SetInsertPoint(ElseTerm);
      readI = createReadFromAtomic(builder, inst, isTyped);

      isModified = true;
    } else if ((umaxMode && (op == AtomicOp::EATOMIC_UMAX)) || (uminMode && (op == AtomicOp::EATOMIC_UMIN)) ||
               (checkOrMode && (op == AtomicOp::EATOMIC_OR)) || (checkAndMode && (op == AtomicOp::EATOMIC_AND)) ||
               (signMinMode && op == AtomicOp::EATOMIC_IMIN) || (signMaxMode && op == AtomicOp::EATOMIC_IMAX)) {
      // Create an if-then structure.
      // x = typedread or load
      // if (the atomic would change memory)
      //    use the original atomic inst
      readI = createReadFromAtomic(builder, inst, isTyped);
      Instruction *condInst = nullptr;
      switch (op) {
      case AtomicOp::EATOMIC_UMAX:
        condInst = cast<Instruction>(builder.CreateICmp(ICmpInst::ICMP_UGT, src, readI));
        break;
      case AtomicOp::EATOMIC_UMIN:
        condInst = cast<Instruction>(builder.CreateICmp(ICmpInst::ICMP_ULT, src, readI));
        break;
      case AtomicOp::EATOMIC_IMIN:
        condInst = cast<Instruction>(builder.CreateICmp(ICmpInst::ICMP_SLT, src, readI));
        break;
      case AtomicOp::EATOMIC_IMAX:
        condInst = cast<Instruction>(builder.CreateICmp(ICmpInst::ICMP_SGT, src, readI));
        break;
      case AtomicOp::EATOMIC_OR: {
        // if ((x | src) != x), i.e. the OR would set new bits
        Value *newVal = builder.CreateOr(readI, src);
        condInst = cast<Instruction>(builder.CreateICmp(ICmpInst::ICMP_NE, newVal, readI));
        break;
      }
      case AtomicOp::EATOMIC_AND: {
        // AND: if ((x & src) != x), i.e. the AND would clear bits
        Value *newVal = builder.CreateAnd(readI, src);
        condInst = cast<Instruction>(builder.CreateICmp(ICmpInst::ICMP_NE, newVal, readI));
        break;
      }
      default:
        IGC_ASSERT_UNREACHABLE();
      }

      splitBBAndName(condInst, inst, &ThenTerm, nullptr, MergeBlock);
      IGCLLVM::moveBefore(inst, ThenTerm);

      isModified = true;
    }

    if (isModified && inst->getNumUses()) {
      PHINode *newPhi = PHINode::Create(inst->getType(), 2, "", IGCLLVM::insertPosition(&MergeBlock->front()));
      inst->replaceUsesOutsideBlock(newPhi, inst->getParent());
      newPhi->addIncoming(inst, inst->getParent());
      newPhi->addIncoming(readI, readI->getParent());
    }
  }
}

// Returns true if the instruction is safe to rematerialize.
//
// An instruction is considered rematerializable if it:
//   - Is not a PHI, Alloca, Store, terminator, EH pad, or debug/pseudo
//   instruction
//   - Is not a Load (loads may have side effects or depend on memory state)
//   - Is a Call only if it has no side effects and does not read from memory
//   - Does not write to memory
// This function is used to determine if an instruction can be safely cloned
// and re-inserted elsewhere without changing program semantics.
static bool isRematerializable(const Instruction *I) {
  if (isa<PHINode, AllocaInst, StoreInst>(I) || I->isTerminator() || I->isEHPad() || IGCLLVM::isDebugOrPseudoInst(*I))
    return false;

  if (isa<LoadInst>(I)) {
    return false;
  }

  if (const CallInst *CI = dyn_cast<CallInst>(I)) {
    if (CI->mayHaveSideEffects() || CI->mayReadFromMemory())
      return false;
    return true;
  }

  if (I->mayWriteToMemory())
    return false;

  return true;
}

// Returns true if the value V is rematerializable at the start of fromBB.
//
// This function checks if V (which may be a constant, argument, or instruction)
// can be recomputed at the start of fromBB. It performs an iterative DFS over
// the operand chain, ensuring that all instructions in the chain are either
// available (dominate fromBB) or are themselves rematerializable. Constants
// and function arguments are always considered rematerializable.
bool isRematerializable(Value *V, const Instruction *dest, const DominatorTree &DT) {
  // Use a stack for iterative DFS
  SmallVector<Value *, 8> stack;
  SmallPtrSet<Value *, 16> visited;
  stack.push_back(V);

  while (!stack.empty()) {
    Value *cur = stack.pop_back_val();
    if (visited.insert(cur).second == false)
      continue;

    // Constants and function arguments are always rematerializable
    if (isa<Constant, Argument>(cur))
      continue;

    if (auto *I = dyn_cast<Instruction>(cur)) {
      // If it dominates fromBB, it's available
      if (DT.dominates(I, dest))
        continue;
      // Must not have side effects or read/write memory
      if (!isRematerializable(I))
        return false;
      // Push all operands to the stack for further checking
      for (unsigned op = 0; op < I->getNumOperands(); ++op) {
        Value *opV = I->getOperand(op);
        if (!visited.contains(opV))
          stack.push_back(opV);
      }
      continue;
    }
    // Not a constant, argument, or instruction: not rematerializable
    return false;
  }
  return true;
}

/// Checks if a PHI node has all but one incoming value as zero, and returns
/// the non-zero value and its incoming block. Returns false if the pattern
/// does not match.
static bool getUniqueNonZeroPhiValue(PHINode *phi, Value *&nonZeroVal, BasicBlock *&nonZeroBB) {
  nonZeroVal = nullptr;
  for (unsigned j = 0; j < phi->getNumIncomingValues(); ++j) {
    Value *v = phi->getIncomingValue(j);
    ConstantFP *fp = dyn_cast<ConstantFP>(v);
    if (!fp || !fp->isZero()) {
      if (nonZeroVal != nullptr) {
        return false;
      }
      nonZeroVal = v;
      if (nonZeroBB != nullptr && nonZeroBB != phi->getIncomingBlock(j)) {
        return false;
      }
      nonZeroBB = phi->getIncomingBlock(j);
    }
  }
  return nonZeroVal;
}

// Rematerializes a chain of instructions rooted at rootInst before
// insertBefore.
//
// This function iteratively clones and inserts all instructions in the chain
// that do not dominate insertBefore, ensuring that all operands are available
// or rematerialized as needed. The rematerialization is performed in
// topological order (from leaves to root). If any instruction in the chain is
// not rematerializable, returns nullptr. Otherwise, returns the rematerialized
// value corresponding to rootInst in the target block.
static Value *rematerializeChainIterative(Value *rootVal, Instruction *insertBefore, const DominatorTree &DT) {
  Instruction *rootInst = dyn_cast<Instruction>(rootVal);
  if (rootInst == nullptr) {
    return rootVal;
  }
  std::unordered_map<Value *, Value *> rematMap;
  std::vector<Instruction *> worklist;
  std::vector<Instruction *> topoOrder;

  // 1. Collect all instructions in the chain that need to be rematerialized.
  worklist.push_back(rootInst);
  while (!worklist.empty()) {
    Instruction *inst = worklist.back();
    worklist.pop_back();

    if (rematMap.count(inst))
      continue;

    // If not rematerializable, bail out.
    if (!isRematerializable(inst))
      return nullptr;

    // If dominates, no need to rematerialize.
    if (DT.dominates(inst, insertBefore)) {
      rematMap[inst] = inst;
      continue;
    }

    topoOrder.push_back(inst);

    for (unsigned i = 0; i < inst->getNumOperands(); ++i) {
      if (Instruction *opInst = dyn_cast<Instruction>(inst->getOperand(i))) {
        worklist.push_back(opInst);
      }
    }
  }

  // 2. Rematerialize in topological order (from operands to root).
  std::reverse(topoOrder.begin(), topoOrder.end());
  for (Instruction *inst : topoOrder) {
    SmallVector<Value *, 4> newOps;
    for (unsigned i = 0; i < inst->getNumOperands(); ++i) {
      Value *op = inst->getOperand(i);
      auto it = rematMap.find(op);
      if (it != rematMap.end()) {
        newOps.push_back(it->second);
      } else {
        newOps.push_back(op);
      }
    }
    Instruction *newInst = inst->clone();
    for (unsigned i = 0; i < newOps.size(); ++i)
      newInst->setOperand(i, newOps[i]);
    IGCLLVM::insertBefore(newInst, insertBefore);
    rematMap[inst] = newInst;
  }

  return rematMap[rootInst];
}

/// Performs the zero-store check and transformation for typedwrite intrinsics.
/// This optimization looks for a specific pattern where a typedwrite is
/// guarded by a PHI node that is zero on all but one path, and rematerializes
/// the computation in the unique non-zero block.
/// The zero-store is a case when the store instruction doesn't change
/// the values in the resource.
void typedWriteZeroStoreCheck(Function &F, DominatorTree &DT, PostDominatorTree &PDT) {
  for (auto &BB : F) {
    for (auto &I : llvm::make_early_inc_range(BB)) {
      // Obtain typedWrite
      if (GenIntrinsicInst *tyWrite = dyn_cast<GenIntrinsicInst>(&I)) {

        if (tyWrite->getIntrinsicID() == GenISAIntrinsic::GenISA_typedwrite ||
            tyWrite->getIntrinsicID() == GenISAIntrinsic::GenISA_typedwriteMS) {
          constexpr uint32_t numArgs = 4;
          uint32_t numActiveChannels = numArgs;
          constexpr int paramCnt = 5;
          Instruction *faddInst[numArgs], *fmulInst[numArgs];
          ExtractElementInst *eeInst[numArgs]{};
          Value *incomingNonZeroValues[numArgs]{};
          GenIntrinsicInst *tyR = nullptr;
          bool checksAreGreen = true;

          // Many chances for the conditions to not be met, and so there are
          // early outs in place
          for (uint32_t i = 0; i < numActiveChannels; i++) {
            // Check if typedwrite values come from fadd
            faddInst[i] = dyn_cast<Instruction>(tyWrite->getOperand(i + paramCnt));
            if (!faddInst[i] || faddInst[i]->getOpcode() != Instruction::FAdd ||
                faddInst[i]->getUniqueUndroppableUser() == nullptr) {
              checksAreGreen = false;
              break;
            }

            // Check if fAdd has a value from an fmul
            fmulInst[i] = dyn_cast<Instruction>(faddInst[i]->getOperand(0));
            if (!fmulInst[i] || fmulInst[i]->getOpcode() != Instruction::FMul || fmulInst[i]->getNumUses() > 1) {
              checksAreGreen = false;
              break;
            }

            // Confirm whether fadd is using a value from an extract elem inst
            eeInst[i] = dyn_cast<ExtractElementInst>(faddInst[i]->getOperand(1));
            if (!eeInst[i]) {
              checksAreGreen = false;
              break;
            }

            // Check extractelement index
            if (!isa<ConstantInt>(eeInst[i]->getIndexOperand()) ||
                cast<ConstantInt>(eeInst[i]->getIndexOperand())->getZExtValue() != i) {
              checksAreGreen = false;
              break;
            }

            // Check if extract elem comes from a typedRead
            GenIntrinsicInst *tyRead = dyn_cast<GenIntrinsicInst>(eeInst[i]->getOperand(0));
            if (!tyRead || (tyR != nullptr && tyR != tyRead) || tyRead->getNumUses() > numArgs ||
                (tyWrite->getIntrinsicID() == GenISAIntrinsic::GenISA_typedwrite &&
                 tyRead->getIntrinsicID() != GenISAIntrinsic::GenISA_typedread) ||
                (tyWrite->getIntrinsicID() == GenISAIntrinsic::GenISA_typedwriteMS &&
                 tyRead->getIntrinsicID() != GenISAIntrinsic::GenISA_typedreadMS)) {
              checksAreGreen = false;
              break;
            }
            tyR = tyRead;
            numActiveChannels = tyRead->getNumUses();
          }

          for (uint32_t i = numActiveChannels; i < numArgs && checksAreGreen; i++) {
            bool found = false;
            Value *channelVal = tyWrite->getOperand(i + paramCnt);
            for (uint32_t j = 0; j < numActiveChannels && !found; j++) {
              found = channelVal == faddInst[j];
            }
            checksAreGreen = found;
          }

          // if all checks are green, can set up tyW and tyr
          if (!checksAreGreen) {
            continue;
          }

          // Check phi node to find target block and if phi node can have 0
          BasicBlock *fromBB = nullptr;
          bool breakOut = false;

          for (uint32_t i = 0; i < numActiveChannels && !breakOut; i++) {
            Instruction *fmul = fmulInst[i];
            if (PHINode *p = dyn_cast<PHINode>(fmul->getOperand(1))) {
              breakOut = !getUniqueNonZeroPhiValue(p, incomingNonZeroValues[i], fromBB);
            } else {
              breakOut = true;
              break;
            }
          }

          Instruction *tyW = cast<GenIntrinsicInst>(tyWrite);

          for (int i = 0; i < paramCnt && !breakOut; i++) {
            breakOut = tyR->getOperand(i) != tyW->getOperand(i) ||
                       !isRematerializable(tyR->getOperand(i), fromBB->getTerminator(), DT);
          }

          breakOut = breakOut || fromBB == nullptr || !PDT.dominates(tyWrite->getParent(), fromBB);

          // Check that all instructions in the non-phi fmul operand is rematerializable.
          breakOut = breakOut || std::any_of(fmulInst, fmulInst + numActiveChannels, [&](Instruction *fmul) {
                       return !isRematerializable(fmul->getOperand(0), fromBB->getTerminator(), DT);
                     });

          if (breakOut) {
            continue;
          }

          llvm::Value *rematerializedVals[paramCnt]{};
          for (int i = 0; i < paramCnt; i++) {
            rematerializedVals[i] = rematerializeChainIterative(tyR->getOperand(i), fromBB->getTerminator(), DT);
            IGC_ASSERT(rematerializedVals[i]);
          }

          tyR->removeFromParent();
          IGCLLVM::insertBefore(tyR, fromBB->getTerminator());

          // How to check for redundant inst?
          for (uint32_t i = 0; i < numActiveChannels; i++) {
            eeInst[i]->removeFromParent();
            IGCLLVM::insertBefore(eeInst[i], fromBB->getTerminator());
          }

          // ensure that the fmul instructions are given the values that the
          // phi nodes had

          for (uint32_t i = 0; i < numActiveChannels; i++) {
            Instruction *fmulOp = fmulInst[i];
            Instruction *faddOp = faddInst[i];
            fmulOp->removeFromParent();
            IGCLLVM::insertBefore(fmulOp, fromBB->getTerminator());
            // Fix FMul operands: rematerialize non-PHI, replace PHI with
            // non-zero value
            for (unsigned op = 0; op < fmulOp->getNumOperands(); ++op) {
              Value *origOp = fmulOp->getOperand(op);
              if (isa<PHINode>(origOp)) {
                fmulOp->setOperand(op, incomingNonZeroValues[i]);
              } else if (Instruction *instOp = dyn_cast<Instruction>(origOp)) {
                Value *remat = rematerializeChainIterative(instOp, fmulOp, DT);
                IGC_ASSERT(remat);
                fmulOp->setOperand(op, remat);
              } else {
                fmulOp->setOperand(op, origOp);
              }
            }
            faddOp->removeFromParent();
            IGCLLVM::insertBefore(faddOp, fromBB->getTerminator());
          }

          tyW->removeFromParent();
          IGCLLVM::insertBefore(tyW, fromBB->getTerminator());

          for (uint32_t i = 0; i < paramCnt; i++) {
            tyR->setOperand(i, rematerializedVals[i]);
            tyW->setOperand(i, rematerializedVals[i]);
          }
        }
      }
    }
  }
}

bool InsertBranchOpt::runOnFunction(Function &F) {
  pContext = getAnalysis<CodeGenContextWrapper>().getCodeGenContext();
  int mode = IGC_IS_FLAG_ENABLED(EnableAtomicBranch) ? IGC_GET_FLAG_VALUE(EnableAtomicBranch)
                                                     : pContext->getModuleMetaData()->csInfo.atomicBranch;
  if (mode) {
    atomicSplitOpt(F, mode);
  }

  if (IGC_IS_FLAG_ENABLED(EnableThreeWayLoadSpiltOpt) || pContext->getModuleMetaData()->enableThreeWayLoadSpiltOpt) {
    ThreeWayLoadSpiltOpt(F);
  }

  if (IGC_IS_FLAG_DISABLED(DisableTypedWriteZeroStoreCheck)) {
    typedWriteZeroStoreCheck(F, getAnalysis<DominatorTreeWrapperPass>().getDomTree(),
                             getAnalysis<PostDominatorTreeWrapperPass>().getPostDomTree());
  }

  return false;
}

// Canonicalize y*(x+1) => y*x+y. This will emit mad on supported platforms.
// This pass is dedicated to run after instcombine, which transforms x*y+y => y*(x+1).
namespace {
class CanonicalizeMulAdd : public FunctionPass {
public:
  static char ID;
  CanonicalizeMulAdd();

  StringRef getPassName() const override { return "CanonicalizeMulAdd"; }

  virtual void getAnalysisUsage(llvm::AnalysisUsage &AU) const override {
    AU.setPreservesCFG();
    AU.addRequired<CodeGenContextWrapper>();
  }

  bool runOnFunction(Function &F) override;

private:
  bool isSupported(Instruction &I);
  bool visit(BasicBlock &BB);
  bool visitOneMad(Instruction &I);
  bool visitTwoMads(Instruction &I);
  bool visitRotate(Instruction &I);

  CodeGenContext *ctx = nullptr;
};
} // namespace

IGC_INITIALIZE_PASS_BEGIN(CanonicalizeMulAdd, "igc-canonicalize-mul-add", "Canonicalize MulAdd", false, false)
IGC_INITIALIZE_PASS_END(CanonicalizeMulAdd, "igc-canonicalize-mul-add", "Canonicalize MulAdd", false, false)

char CanonicalizeMulAdd::ID = 0;
FunctionPass *IGC::createCanonicalizeMulAddPass() { return new CanonicalizeMulAdd(); }

CanonicalizeMulAdd::CanonicalizeMulAdd() : FunctionPass(ID) {
  initializeCanonicalizeMulAddPass(*PassRegistry::getPassRegistry());
}

bool CanonicalizeMulAdd::runOnFunction(Function &F) {
  ctx = getAnalysis<CodeGenContextWrapper>().getCodeGenContext();
  bool Changed = false;
  for (auto &BB : llvm::reverse(F))
    Changed |= visit(BB);
  return Changed;
}

bool CanonicalizeMulAdd::isSupported(Instruction &I) {

  if (I.getOpcode() != Instruction::Mul)
    return false;

  if (ctx->platform.isCoreChildOf(IGFX_XE3P_CORE) && I.getType()->isIntegerTy(32))
    return true;

  return I.getType()->isIntegerTy(8) || I.getType()->isIntegerTy(16);
}

bool CanonicalizeMulAdd::visit(BasicBlock &BB) {

  llvm::SmallVector<Instruction *, 8> Replaced;

  for (auto II = BB.rbegin(), IE = BB.rend(); II != IE; ++II) {

    if (!isSupported(*II))
      continue;

    if (visitTwoMads(*II) || visitOneMad(*II) || visitRotate(*II))
      Replaced.push_back(&*II);
  }

  for (auto *I : Replaced)
    RecursivelyDeleteTriviallyDeadInstructions(I);

  return !Replaced.empty();
}

// x * (y + 1) => x*y + x
// x * (y - 1) => x*y - x
bool CanonicalizeMulAdd::visitOneMad(Instruction &I) {
  using namespace llvm::PatternMatch;

  Value *X = nullptr, *Y = nullptr;
  ConstantInt *CI = nullptr;

  // sub1, sub2, since order of operands matters for sub
  bool IsAdd = match(&I, m_c_Mul(m_Value(X), m_c_Add(m_Value(Y), m_ConstantInt(CI))));
  bool IsSub1 = IsAdd ? false : match(&I, m_c_Mul(m_Value(X), m_Sub(m_Value(Y), m_ConstantInt(CI))));
  bool IsSub2 = IsAdd || IsSub1 ? false : match(&I, m_c_Mul(m_Value(X), m_Sub(m_One(), m_Value(Y))));

  if (!IsAdd && !IsSub1 && !IsSub2)
    return false;

  if (!IsSub2 && !CI->isOne() && !CI->isMinusOne())
    return false;

  auto Opcode = (IsAdd && CI->isMinusOne() || IsSub1 && CI->isOne() || IsSub2) ? Instruction::Sub : Instruction::Add;

  llvm::IRBuilder<> Builder(&I);

  auto *Op1 = Builder.CreateMul(X, Y);
  auto *Op2 = X;

  if (IsSub2)
    std::swap(Op1, Op2);

  I.replaceAllUsesWith(Builder.CreateBinOp(Opcode, Op1, Op2));
  return true;
}

// Check for pattern of two consecutive mads.
// Example:
//   x * ((y + 1) * (z + 1))
// Output:
//   mad1 = x*y + x
//   mad2 = mad1*z + mad1
// Constant can be either 1 or -1
bool CanonicalizeMulAdd::visitTwoMads(Instruction &I) {
  using namespace llvm::PatternMatch;

  Value *Mul = nullptr, *LHS = nullptr, *RHS = nullptr;
  ConstantInt *LHSConst = nullptr, *RHSConst = nullptr;

  if (!match(&I, m_c_Mul(m_Value(Mul), m_Mul(m_c_Add(m_Value(LHS), m_ConstantInt(LHSConst)),
                                             m_c_Add(m_Value(RHS), m_ConstantInt(RHSConst))))))
    return false;

  if (!LHSConst->isOne() && !LHSConst->isMinusOne())
    return false;

  if (!RHSConst->isOne() && !RHSConst->isMinusOne())
    return false;

  // For consistency with instcombine, first do side not equal to Mul.
  if (match(Mul, m_Specific(LHS))) {
    std::swap(LHS, RHS);
    std::swap(LHSConst, RHSConst);
  }

  auto Op1 = LHSConst->isOne() ? Instruction::Add : Instruction::Sub;
  auto Op2 = RHSConst->isOne() ? Instruction::Add : Instruction::Sub;

  llvm::IRBuilder<> Builder(&I);
  auto *Mad1 = Builder.CreateBinOp(Op1, Builder.CreateMul(Mul, LHS), Mul);
  auto *Mad2 = Builder.CreateBinOp(Op2, Builder.CreateMul(Mad1, RHS), Mad1);

  I.replaceAllUsesWith(Mad2);
  return true;
}

// Pattern: x * (y + z)
// If y=x*z, then it is better to rotate instructions to: y*x + y
// This allows to emit more mads if y=x*z is also optimized later.
bool CanonicalizeMulAdd::visitRotate(Instruction &I) {
  using namespace llvm::PatternMatch;

  Value *Mul = nullptr, *LHS = nullptr, *RHS = nullptr;

  bool IsAdd = match(&I, m_c_Mul(m_Value(Mul), m_c_Add(m_Value(LHS), m_Value(RHS))));
  bool IsSub = IsAdd ? false : match(&I, m_c_Mul(m_Value(Mul), m_Sub(m_Value(LHS), m_Value(RHS))));

  if (!IsAdd && !IsSub)
    return false;

  bool UseLHS = match(LHS, m_c_Mul(m_Specific(Mul), m_Specific(RHS)));
  bool UseRHS = UseLHS ? false : match(RHS, m_c_Mul(m_Specific(Mul), m_Specific(LHS)));

  if (!UseLHS && !UseRHS)
    return false;

  llvm::IRBuilder<> Builder(&I);

  auto *Op1 = Builder.CreateMul(UseLHS ? LHS : RHS, Mul);
  auto *Op2 = UseLHS ? LHS : RHS;

  // since order of operands matters for sub
  if (IsSub && UseRHS)
    std::swap(Op1, Op2);

  I.replaceAllUsesWith(Builder.CreateBinOp(IsAdd ? Instruction::Add : Instruction::Sub, Op1, Op2));
  return true;
}
