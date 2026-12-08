/*========================== begin_copyright_notice ============================

Copyright (C) 2017-2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

/*
FIXME? ::
1. We do not consider illegal vector lenghts of legal ints
2. we are not legalizing all the ALU instructions
3. !! When legalizing, there need to be a check on generated vector length. eg: non-power of 2 lengths not allowed
except 3. what is max allowed?
4. StoreInst : Need to consider illegal type being stored directly without being cast back to a legal.
*/

#define DEBUG_TYPE "type-legalizer"
#include "PeepholeTypeLegalizer.hpp"
#include "common/LLVMWarningsPush.hpp"
#include "llvm/IR/NoFolder.h"
#include "common/LLVMWarningsPop.hpp"
#include "llvmWrapper/IR/DerivedTypes.h"
#include "Compiler/IGCPassSupport.h"
#include "Probe/Assertion.h"
#include "GenISAIntrinsics/GenIntrinsics.h"
#include "common/igc_regkeys.hpp"
#include "Compiler/CodeGenContextWrapper.hpp"
#include "Compiler/CodeGenPublic.h"
#include "CISACodeGen/PrepareLoadsStoresUtils.h"
#include "llvmWrapper/IR/Instructions.h"

using namespace llvm;
using namespace IGC::Legalizer;

char PeepholeTypeLegalizer::ID = 0;
#define PASS_FLAG "igc-int-type-legalizer"
#define PASS_DESC "IGC Int Type Legalizer"
#define PASS_CFG_ONLY false
#define PASS_ANALYSIS false
IGC_INITIALIZE_PASS_BEGIN(PeepholeTypeLegalizer, PASS_FLAG, PASS_DESC, PASS_CFG_ONLY, PASS_ANALYSIS)
IGC_INITIALIZE_PASS_DEPENDENCY(CodeGenContextWrapper)
IGC_INITIALIZE_PASS_END(PeepholeTypeLegalizer, PASS_FLAG, PASS_DESC, PASS_CFG_ONLY, PASS_ANALYSIS)

PeepholeTypeLegalizer::PeepholeTypeLegalizer()
    : FunctionPass(ID), TheModule(nullptr), TheFunction(nullptr), NonBitcastInstructionsLegalized(false),
      CastInst_ZExtWithIntermediateIllegalsEliminated(false), CastInst_TruncWithIntermediateIllegalsEliminated(false),
      Bitcast_BitcastWithIntermediateIllegalsEliminated(false), Changed(false), DL(nullptr), m_builder(nullptr) {
  initializePeepholeTypeLegalizerPass(*PassRegistry::getPassRegistry());
}

void PeepholeTypeLegalizer::getAnalysisUsage(AnalysisUsage &AU) const {
  AU.setPreservesCFG();
  AU.addRequired<IGC::CodeGenContextWrapper>();
}

FunctionPass *createPeepholeTypeLegalizerPass() { return new PeepholeTypeLegalizer(); }

bool PeepholeTypeLegalizer::runOnFunction(Function &F) {
  DL = &F.getParent()->getDataLayout();
  IGC_ASSERT_MESSAGE(DL->isLittleEndian(), "ONLY SUPPORT LITTLE ENDIANNESS!");

  auto *ctx = getAnalysis<IGC::CodeGenContextWrapper>().getCodeGenContext();

  MustLegalizeScratch =
      (IGC_IS_FLAG_ENABLED(EnableScratchMessageD64WA) || ctx->platform.WaDisableD64ScratchMessage()) &&
      ctx->getModuleMetaData()->compOpt.UseScratchSpacePrivateMemory;

  NonBitcastInstructionsLegalized = false;
  CastInst_ZExtWithIntermediateIllegalsEliminated = false;
  CastInst_TruncWithIntermediateIllegalsEliminated = false;
  Bitcast_BitcastWithIntermediateIllegalsEliminated = false;

  IGCLLVM::IRBuilder<> builder(F.getContext());
  m_builder = &builder;

  Changed = false;
  visit(F);
  NonBitcastInstructionsLegalized = true;
  visit(F);
  CastInst_ZExtWithIntermediateIllegalsEliminated = true;
  visit(F);
  CastInst_TruncWithIntermediateIllegalsEliminated = true;
  visit(F);
  Bitcast_BitcastWithIntermediateIllegalsEliminated = true;
  return Changed;
}

void promoteInt(unsigned srcWidth, unsigned &quotient, unsigned &promoteToInt, unsigned MAX_LEGAL_INT) {
  for (unsigned i = 8; i <= MAX_LEGAL_INT; i *= 2) {
    quotient = i / srcWidth;
    if (quotient) {
      quotient = 1;
      promoteToInt = i;
      break;
    }
  }
  if (!quotient) {
    quotient = srcWidth / MAX_LEGAL_INT;
    if (srcWidth % MAX_LEGAL_INT != 0)
      quotient++;
    promoteToInt = MAX_LEGAL_INT; // FIXME? : Are all vector lengths legal?
  }
}

void PeepholeTypeLegalizer::visitInstruction(Instruction &I) {

  if (I.getNumOperands() == 0)
    return;

  if (!I.getOperand(0)->getType()->isIntOrIntVectorTy() && !isa<ExtractElementInst>(&I))
    return; // Legalization for int types only or for extractelements

  m_builder->SetInsertPoint(&I);

  // Depending on the phase of legalization pass, call appropriate function
  if (!NonBitcastInstructionsLegalized) { // LEGALIZE ALUs first
    if (isa<PHINode>(&I)) {
      legalizePhiInstruction(I); // phi nodes and all incoming values
    } else if (isa<UnaryInstruction>(&I)) {
      legalizeUnaryInstruction(I); // pointercast &/or load
    } else if (isa<ICmpInst, BinaryOperator, SelectInst>(&I)) {
      legalizeBinaryOperator(I); // Bitwise and Arithmetic Operations
    } else if (isa<ExtractElementInst>(&I)) {
      legalizeExtractElement(I);
    } else if (auto *II = dyn_cast<IntrinsicInst>(&I)) {
      legalizeIntrinsic(*II);
    }
  } else if (!CastInst_ZExtWithIntermediateIllegalsEliminated) { // Eliminate intermediate ILLEGAL operands in
                                                                 // bitcast-zext or trunc-zext pairs
    if (isa<ZExtInst>(&I))
      cleanupZExtInst(I);
  } else if (!CastInst_TruncWithIntermediateIllegalsEliminated) { // Eliminate intermediate ILLEGAL operands in
                                                                  // bitcast-zext or trunc-zext pairs
    if (isa<TruncInst>(&I))
      cleanupTruncInst(I);
  } else if (!Bitcast_BitcastWithIntermediateIllegalsEliminated) { // Eliminate redundant bitcast-bitcast pairs and
                                                                   // eliminate intermediate ILLEGAL operands in
                                                                   // bitcast-bitcast pairs with src == dest OR src !=
                                                                   // dest
    if (isa<BitCastInst>(&I))
      cleanupBitCastInst(I);
    else if (isa<TruncInst>(&I))
      cleanupBitCastTruncInst(I);
  }
}

void PeepholeTypeLegalizer::visitLoadInst(LoadInst &LI) {
  if (!MustLegalizeScratch || LI.getPointerAddressSpace() != ADDRESS_SPACE_PRIVATE)
    return;

  IGCIRBuilder<NoFolder> IRB(&LI);

  if (auto [NewVal, _] = expand64BitLoad(IRB, *DL, &LI); NewVal) {
    Changed = true;
    NewVal->takeName(&LI);
    LI.replaceAllUsesWith(NewVal);
    LI.eraseFromParent();
  }
}

void PeepholeTypeLegalizer::visitStoreInst(StoreInst &SI) {
  if (!MustLegalizeScratch || SI.getPointerAddressSpace() != ADDRESS_SPACE_PRIVATE)
    return;

  IGCIRBuilder<NoFolder> IRB(&SI);

  if (expand64BitStore(IRB, *DL, &SI)) {
    Changed = true;
    SI.eraseFromParent();
  }
}

/*
  %24 = bitcast <3 x i16> %23 to i48
  br label %BB1
BB2:
  %val48 = phi i48 [ %24, %BB1], [ 0, %BB2]
  %val64 = zext i48 %val to i64
---->
  %24 = bitcast <3 x i16> %23 to i48
  %25 = zext i48 %24 to i64
  %26 = bitcast i64 %25 to <2 x i32>
  br label %BB1
BB2:
  %27 = phi <2 x i32> [ %26, %BB1 ], [ zeroinitializer, %BB2]
  %28 = bitcast <2 x i32> %27 to i64
  %29 = trunc i64 %28 to i48
  %val64 = zext i48 %29 to i64
*/
void PeepholeTypeLegalizer::legalizePhiInstruction(Instruction &I) {
  IGC_ASSERT(isa<PHINode>(&I));

  unsigned srcWidth = I.getType()->getScalarSizeInBits();
  if (!I.getType()->isIntOrIntVectorTy() || isLegalInteger(srcWidth) || srcWidth == 1) // nothing to legalize
    return;

  unsigned numElements =
      I.getType()->isVectorTy() ? (unsigned)cast<IGCLLVM::FixedVectorType>(I.getType())->getNumElements() : 1;
  unsigned quotient = 0, promoteToInt = 0;
  promoteInt(srcWidth * numElements, quotient, promoteToInt, DL->getLargestLegalIntTypeSizeInBits());

  PHINode *oldPhi = cast<PHINode>(&I);
  Value *result = nullptr;

  if (quotient > 1) {
    Type *newVecType = IGCLLVM::FixedVectorType::get(Type::getIntNTy(I.getContext(), promoteToInt), quotient);
    Type *newLargeIntType = Type::getIntNTy(I.getContext(), promoteToInt * quotient);
    Type *newOrigIntType = Type::getIntNTy(I.getContext(), srcWidth * numElements);

    PHINode *newPhi = m_builder->CreatePHI(newVecType, oldPhi->getNumIncomingValues());
    for (unsigned i = 0; i < oldPhi->getNumIncomingValues(); i++) {
      Value *incomingValue = oldPhi->getIncomingValue(i);
      BasicBlock *IncomingBlock = oldPhi->getIncomingBlock(i);
      // A block may branch here more than once, e.g. a switch with several
      // cases going here; its entries must have the same value.
      int Index = newPhi->getBasicBlockIndex(IncomingBlock);
      if (Index >= 0) {
        newPhi->addIncoming(newPhi->getIncomingValue(Index), IncomingBlock);
        continue;
      }

      m_builder->SetInsertPoint(IncomingBlock->getTerminator());
      Value *newOrigValue = m_builder->CreateBitCast(incomingValue, newOrigIntType);
      Value *newLargeIntValue = m_builder->CreateZExt(newOrigValue, newLargeIntType);
      Value *newVecValue = m_builder->CreateBitCast(newLargeIntValue, newVecType);
      newPhi->addIncoming(newVecValue, IncomingBlock);
    }
    // Cast back to original type
    m_builder->SetInsertPoint(IGCLLVM::getFirstNonPHI(newPhi->getParent()));
    Value *NewLargeIntPhi = m_builder->CreateBitCast(newPhi, newLargeIntType);
    Value *NewOrigIntPhi = m_builder->CreateTrunc(NewLargeIntPhi, newOrigIntType);
    result = m_builder->CreateBitCast(NewOrigIntPhi, oldPhi->getType());
  } else {
    // quotient == 1 (integer promotion)
    Type *newType = Type::getIntNTy(I.getContext(), promoteToInt);
    PHINode *newPhi = m_builder->CreatePHI(newType, oldPhi->getNumIncomingValues());
    for (unsigned i = 0; i < oldPhi->getNumIncomingValues(); i++) {
      Value *incomingValue = oldPhi->getIncomingValue(i);
      BasicBlock *IncomingBlock = oldPhi->getIncomingBlock(i);
      int Index = newPhi->getBasicBlockIndex(IncomingBlock);
      if (Index >= 0) {
        newPhi->addIncoming(newPhi->getIncomingValue(Index), IncomingBlock);
        continue;
      }
      m_builder->SetInsertPoint(IncomingBlock->getTerminator());
      Value *newValue = m_builder->CreateZExt(incomingValue, newType);
      newPhi->addIncoming(newValue, IncomingBlock);
    }
    // Cast back to original type
    m_builder->SetInsertPoint(IGCLLVM::getFirstNonPHI(newPhi->getParent()));
    result = m_builder->CreateTrunc(newPhi, oldPhi->getType());
  }
  oldPhi->replaceAllUsesWith(result);
  oldPhi->eraseFromParent();
}

void PeepholeTypeLegalizer::legalizeExtractElement(Instruction &I) {
  IGC_ASSERT(isa<ExtractElementInst>(&I));

  // Handles ExtractElement from illegal vector types

  // sample pattern:
  //%61 = extractelement <2 x i128> %60, i<anysize> 0
  // ->
  //%157 = bitcast <2 x i128> %60 to <8 x i32>
  //%165 = extractelement <8 x i32> %157, i32 0
  //%166 = insertelement <4 x i32> undef, i32 %165, i32 0
  //%167 = extractelement <8 x i32> %157, i32 1
  //%168 = insertelement <4 x i32> %166, i32 %167, i32 1
  //%169 = extractelement <8 x i32> %157, i32 2
  //%170 = insertelement <4 x i32> %168, i32 %169, i32 2
  //%171 = extractelement <8 x i32> %157, i32 3
  //%172 = insertelement <4 x i32> %170, i32 %171, i32 3
  //%173 = bitcast <4 x i32> %172 to i128

  ExtractElementInst *extract = cast<ExtractElementInst>(&I);

  unsigned elementWidth = extract->getType()->getScalarSizeInBits();
  unsigned numElements = (unsigned)cast<IGCLLVM::FixedVectorType>(extract->getOperand(0)->getType())->getNumElements();

  // Extract of a sub-byte integer element (e.g. <32 x i4>): reinterpret the
  // vector as a vector of legal-width integer chunks and pull the element out
  // with a shift and mask. Promotion is unusable here as it would change the
  // total bit width.
  if (extract->getType()->isIntegerTy() && elementWidth > 1 && elementWidth < 8 && !isLegalInteger(elementWidth) &&
      isa<ConstantInt>(extract->getOperand(1))) {
    unsigned totalBits = elementWidth * numElements;
    unsigned chunkWidth = 0;
    for (unsigned w : {32u, 16u, 8u, 64u}) {
      if (totalBits % w == 0 && w % elementWidth == 0) {
        chunkWidth = w;
        break;
      }
    }
    if (chunkWidth) {
      m_builder->SetInsertPoint(&I);
      unsigned numChunks = totalBits / chunkWidth;
      unsigned elemsPerChunk = chunkWidth / elementWidth;
      Type *chunkTy = Type::getIntNTy(I.getContext(), chunkWidth);

      // Look through a feeding bitcast (e.g. <4 x float> -> <32 x i4>) so the
      // illegal vector type is never recreated; reinterpret the original value.
      Value *vecSrc = extract->getOperand(0);
      BitCastInst *srcBC = dyn_cast<BitCastInst>(vecSrc);
      if (srcBC)
        vecSrc = srcBC->getOperand(0);
      Value *legalVec = m_builder->CreateBitCast(vecSrc, IGCLLVM::FixedVectorType::get(chunkTy, numChunks));

      // The requested element lives in chunk (extractIndex / elemsPerChunk) at bit
      // offset (extractIndex % elemsPerChunk) * elementWidth within that chunk.
      unsigned extractIndex = (unsigned)cast<ConstantInt>(extract->getOperand(1))->getZExtValue();
      unsigned chunkIdx = extractIndex / elemsPerChunk;
      unsigned within = extractIndex % elemsPerChunk;
      Value *chunk = m_builder->CreateExtractElement(legalVec, m_builder->getInt32(chunkIdx));
      if (within)
        chunk = m_builder->CreateLShr(chunk, ConstantInt::get(chunkTy, (uint64_t)within * elementWidth));
      Value *masked = m_builder->CreateAnd(chunk, ConstantInt::get(chunkTy, ((uint64_t)1 << elementWidth) - 1));
      Value *result = m_builder->CreateTrunc(masked, extract->getType());

      extract->replaceAllUsesWith(result);
      extract->eraseFromParent();
      // Drop the now-dead source bitcast so the illegal <M x i4> type does not
      // linger into EmitVISAPass.
      if (srcBC && srcBC->use_empty())
        srcBC->eraseFromParent();
      Changed = true;
      return;
    }
  }

  unsigned quotient = 0, promoteToInt = 0;
  if (elementWidth > 0)
    promoteInt(elementWidth, quotient, promoteToInt, DL->getLargestLegalIntTypeSizeInBits());

  if (!isLegalInteger(elementWidth) && elementWidth > 0 && elementWidth == quotient * promoteToInt &&
      extract->getType()->isIntOrIntVectorTy()) {
    m_builder->SetInsertPoint(&I);

    // Bitcast the illegal vector type to legal type
    Type *newVecTy =
        IGCLLVM::FixedVectorType::get(Type::getIntNTy(I.getContext(), promoteToInt), quotient * numElements);
    Value *legalVector = m_builder->CreateBitCast(extract->getOperand(0), newVecTy);

    unsigned extractIndex = (unsigned)cast<ConstantInt>(extract->getOperand(1))->getZExtValue();
    Value *extractedVec =
        UndefValue::get(IGCLLVM::FixedVectorType::get(Type::getIntNTy(I.getContext(), promoteToInt), quotient));

    for (unsigned i = 0; i < quotient; i++) {
      unsigned index = extractIndex * quotient + i;
      IGC_ASSERT(index < quotient * numElements);
      Value *extractedVal = m_builder->CreateExtractElement(legalVector, m_builder->getInt32(index));
      extractedVec = m_builder->CreateInsertElement(extractedVec, extractedVal, m_builder->getInt32(i));
    }

    // Bitcast legal value back to original type. Will be removed in a later pass to cleanup bitcasts
    Value *revBitcast = m_builder->CreateBitCast(extractedVec, extract->getType());
    extract->replaceAllUsesWith(revBitcast);
    extract->eraseFromParent();

    Changed = true;
  } else {
    // We also need to check if the index of the extract element is a legal bitwidth
    auto Index = extract->getOperand(1);
    if (Index->getType()->isIntegerTy()) {
      auto bitwidth = Index->getType()->getIntegerBitWidth();
      if (!isLegalInteger(bitwidth) || bitwidth == 64) {
        m_builder->SetInsertPoint(&I);

        Value *operand1 = NULL;
        if (bitwidth < 16)
          operand1 = m_builder->CreateIntCast(Index, Type::getInt16Ty(I.getContext()), false);
        else
          operand1 = m_builder->CreateIntCast(Index, Type::getInt32Ty(I.getContext()), false);

        Value *New_EI = m_builder->CreateExtractElement(extract->getOperand(0), operand1);
        extract->replaceAllUsesWith(New_EI);
        extract->eraseFromParent();
        Changed = true;
      }
    }
  }
}

void PeepholeTypeLegalizer::legalizeIntrinsic(IntrinsicInst &I) {
  /*
  %1 = call i3 @llvm.ctpop.i3(i3 %0)
  %2 = zext i3 %1 to i32
  -->
  %1 = zext i3 %0 to i8
  %2 = call i8 @llvm.ctpop.i8(i8 %1)
  %3 = trunc i8 %2 to i3
  %4 = zext i3 %3 to i32

  Later, the trunc and zexts instruction are being legalized by CleanupZExtInst()
  */
  Type *Ty = I.getType();
  if (!Ty->isIntegerTy())
    return;

  unsigned SrcWidth = Ty->getIntegerBitWidth();
  if (isLegalInteger(SrcWidth) || SrcWidth == 1) // nothing to legalize
    return;

  unsigned quotient = 0, promoteToInt = 0;
  promoteInt(SrcWidth, quotient, promoteToInt, DL->getLargestLegalIntTypeSizeInBits());
  if (quotient > 1 || promoteToInt == SrcWidth) {
    IGC_ASSERT_MESSAGE(0, "Only promotion to a single legal integer is supported");
    return;
  }

  Type *PromotedTy = Type::getIntNTy(I.getContext(), promoteToInt);
  unsigned ExtBits = promoteToInt - SrcWidth;

  auto zext = [&](Value *V) { return m_builder->CreateZExt(V, PromotedTy); };
  // Sign extension is done with shl/ashr so that only zext of the illegal type
  // is emitted, which cleanupZExtInst knows how to remove.
  auto sext = [&](Value *V) { return m_builder->CreateAShr(m_builder->CreateShl(zext(V), ExtBits), ExtBits); };

  Intrinsic::ID IID = I.getIntrinsicID();
  Value *NewVal = nullptr;
  switch (IID) {
  case Intrinsic::ctpop:
    NewVal = m_builder->CreateUnaryIntrinsic(IID, zext(I.getArgOperand(0)));
    break;
  case Intrinsic::umin:
  case Intrinsic::umax:
    NewVal = m_builder->CreateBinaryIntrinsic(IID, zext(I.getArgOperand(0)), zext(I.getArgOperand(1)));
    break;
  case Intrinsic::smin:
  case Intrinsic::smax:
    NewVal = m_builder->CreateBinaryIntrinsic(IID, sext(I.getArgOperand(0)), sext(I.getArgOperand(1)));
    break;
  default:
    IGC_ASSERT_MESSAGE(0, "Unsupported intrinsic with illegal integer type");
    return;
  }

  Value *NewIllegal = m_builder->CreateTrunc(NewVal, Ty);
  I.replaceAllUsesWith(NewIllegal);
  I.eraseFromParent();
  Changed = true;
}

void PeepholeTypeLegalizer::legalizeBinaryOperator(Instruction &I) {
  /*
  sample pattern:

  %1 bitcast <5 x i16>, i80
  ALU1( %1 i80)
  ALU2( ALU1 i80)
  ...
  -->
  %1 bitcast <5 x i16>, i80
  %2 zext %1 i80, i128
  %3 bitcast %2 i128, <2 x i64>
  %4 extract element %3 <2 x i64>, 0
  %5 ALU1.0 (%4 i64)
  %6 insert element %5 ALU1.0, <2 x i64>
  %7 bitcast %6 <2 x i64>, i128
  %8 trunc %7 i128, i80
  ALU2 (%8 i80)
  ...
  */
  Value *Src1 = nullptr;
  Value *Src2 = nullptr;

  // For Select instruction we need to act on operands 1 and 2
  if (isa<SelectInst>(&I)) {
    Src1 = I.getOperand(1);
    Src2 = I.getOperand(2);
  } else {
    Src1 = I.getOperand(0);
    Src2 = I.getOperand(1);
  }

  unsigned quotient = 0, promoteToInt = 0, Src1width = 0;

  if (!Src1->getType()->isIntOrIntVectorTy())
    return; // Legalization for int types only

  Src1width = Src1->getType()->getScalarSizeInBits();

  if (Src1width == 1 && isa<BinaryOperator>(&I)) {
    Value *NewVal = nullptr;
    switch (I.getOpcode()) {
    case Instruction::Add:
    case Instruction::Sub:
      NewVal = m_builder->CreateXor(Src1, Src2);
      break;
    case Instruction::Mul:
      NewVal = m_builder->CreateAnd(Src1, Src2);
      break;
    default:
      break;
    }
    if (NewVal) {
      I.replaceAllUsesWith(NewVal);
      I.eraseFromParent();
      Changed = true;
      return;
    }
  }

  if (isLegalInteger(Src1width) || Src1width == 1) // nothing to legalize
    return;

  promoteInt(Src1width, quotient, promoteToInt, DL->getLargestLegalIntTypeSizeInBits());

  if (promoteToInt == Src1width) {
    return; // nothing to do
  }

  Value *NewLargeSrc1 = m_builder->CreateZExt(Src1, Type::getIntNTy(I.getContext(), promoteToInt * quotient));
  Value *NewLargeSrc2 = m_builder->CreateZExt(Src2, Type::getIntNTy(I.getContext(), promoteToInt * quotient));

  if (quotient > 1) {
    Value *NewLargeSrc1VecForm = m_builder->CreateBitCast(
        NewLargeSrc1, IGCLLVM::FixedVectorType::get(llvm::Type::getIntNTy(I.getContext(), promoteToInt), quotient));
    Value *NewLargeSrc2VecForm = m_builder->CreateBitCast(
        NewLargeSrc2, IGCLLVM::FixedVectorType::get(llvm::Type::getIntNTy(I.getContext(), promoteToInt), quotient));
    Value *NewLargeResVecForm =
        UndefValue::get(IGCLLVM::FixedVectorType::get(llvm::Type::getIntNTy(I.getContext(), promoteToInt), quotient));

    Type *ChunkTy = llvm::Type::getIntNTy(I.getContext(), promoteToInt);

    // extractelement of a bitcast constant leaves a constant expression still
    // carrying the illegal type, so slice constants by hand.
    auto getChunk = [&](Value *Wide, Value *VecForm, unsigned Idx) -> Value * {
      if (auto *CI = dyn_cast<ConstantInt>(Wide))
        return ConstantInt::get(ChunkTy, CI->getValue().extractBits(promoteToInt, Idx * promoteToInt));
      return m_builder->CreateExtractElement(VecForm, Idx);
    };

    if (auto *Cmp = dyn_cast<ICmpInst>(&I)) {
      Value *CmpWide1 = NewLargeSrc1, *CmpWide2 = NewLargeSrc2;
      Value *CmpSrc1VecForm = NewLargeSrc1VecForm, *CmpSrc2VecForm = NewLargeSrc2VecForm;
      if (Cmp->isSigned() && Src1width < promoteToInt * quotient) {
        // NewLargeSrc1/2 are zext, so the sign bit is not in the top chunk.
        Type *WideTy = Type::getIntNTy(I.getContext(), promoteToInt * quotient);
        Type *VecTy = IGCLLVM::FixedVectorType::get(ChunkTy, quotient);
        CmpWide1 = m_builder->CreateSExt(Src1, WideTy);
        CmpWide2 = m_builder->CreateSExt(Src2, WideTy);
        CmpSrc1VecForm = m_builder->CreateBitCast(CmpWide1, VecTy);
        CmpSrc2VecForm = m_builder->CreateBitCast(CmpWide2, VecTy);
      }

      CmpInst::Predicate Pred = Cmp->getPredicate();
      Value *Res = nullptr;
      if (Pred == CmpInst::ICMP_EQ || Pred == CmpInst::ICMP_NE) {
        for (unsigned Idx = 0; Idx < quotient; Idx++) {
          Value *C = m_builder->CreateICmp(Pred, getChunk(CmpWide1, CmpSrc1VecForm, Idx),
                                           getChunk(CmpWide2, CmpSrc2VecForm, Idx));
          Res = !Res ? C : Pred == CmpInst::ICMP_EQ ? m_builder->CreateAnd(Res, C) : m_builder->CreateOr(Res, C);
        }
      } else {
        // Lexicographic compare. Chunks above the first use the strict predicate
        // so an equal chunk falls through to the one below; only the top chunk
        // is signed.
        bool IsLess = Pred == CmpInst::ICMP_ULT || Pred == CmpInst::ICMP_ULE || Pred == CmpInst::ICMP_SLT ||
                      Pred == CmpInst::ICMP_SLE;
        CmpInst::Predicate UStrict = IsLess ? CmpInst::ICMP_ULT : CmpInst::ICMP_UGT;
        CmpInst::Predicate TopStrict = Cmp->isSigned() ? (IsLess ? CmpInst::ICMP_SLT : CmpInst::ICMP_SGT) : UStrict;

        Res = m_builder->CreateICmp(ICmpInst::getUnsignedPredicate(Pred), getChunk(CmpWide1, CmpSrc1VecForm, 0),
                                    getChunk(CmpWide2, CmpSrc2VecForm, 0));
        for (unsigned Idx = 1; Idx < quotient; Idx++) {
          Value *A = getChunk(CmpWide1, CmpSrc1VecForm, Idx);
          Value *B = getChunk(CmpWide2, CmpSrc2VecForm, Idx);
          Value *Hi = m_builder->CreateICmp(Idx + 1 == quotient ? TopStrict : UStrict, A, B);
          Res = m_builder->CreateOr(Hi, m_builder->CreateAnd(m_builder->CreateICmpEQ(A, B), Res));
        }
      }

      I.replaceAllUsesWith(Res);
      I.eraseFromParent();
      Changed = true;
      return;
    }

    SmallVector<Value *, 4> MulResult;
    Value *AddCarry = nullptr;

    bool instSupported = true;
    for (unsigned Idx = 0; Idx < quotient; Idx++) {
      Value *NewInst = NULL;
      switch (I.getOpcode()) {
      case Instruction::And:
        NewInst = m_builder->CreateAnd(getChunk(NewLargeSrc1, NewLargeSrc1VecForm, Idx),
                                       getChunk(NewLargeSrc2, NewLargeSrc2VecForm, Idx));
        break;
      case Instruction::Or:
        NewInst = m_builder->CreateOr(getChunk(NewLargeSrc1, NewLargeSrc1VecForm, Idx),
                                      getChunk(NewLargeSrc2, NewLargeSrc2VecForm, Idx));
        break;
      case Instruction::Xor:
        NewInst = m_builder->CreateXor(getChunk(NewLargeSrc1, NewLargeSrc1VecForm, Idx),
                                       getChunk(NewLargeSrc2, NewLargeSrc2VecForm, Idx));
        break;
      case Instruction::LShr: {
        if (auto val = dyn_cast<ConstantInt>(Src2)) {
          int64_t ShiftAmt = val->getSExtValue();
          IGC_ASSERT(ShiftAmt >= 0 && ShiftAmt < (int64_t)Src1width);
          uint64_t EltIdx = ShiftAmt / promoteToInt + Idx;
          uint64_t NewShiftAmt = ShiftAmt % promoteToInt;

          auto getElt = [&](Value *Vec, uint64_t i) -> Value * {
            // if EltIdx is OOB of vector, return 0
            if (i < cast<IGCLLVM::FixedVectorType>(Vec->getType())->getNumElements())
              return m_builder->CreateExtractElement(Vec, i);
            else
              return ConstantInt::get(IntegerType::get(I.getContext(), promoteToInt), 0, false);
          };

          if (NewShiftAmt == 0) {
            // Simple case: we can just extract parts
            NewInst = getElt(NewLargeSrc1VecForm, EltIdx);
          } else {
            auto lshr = [&](Value *Op0, uint64_t ShiftAmt) -> Value * {
              if (auto *C = dyn_cast<Constant>(Op0); C && C->isNullValue())
                return C;
              return m_builder->CreateLShr(Op0, ShiftAmt);
            };
            auto shl = [&](Value *Op0, uint64_t ShiftAmt) -> Value * {
              if (auto *C = dyn_cast<Constant>(Op0); C && C->isNullValue())
                return C;
              return m_builder->CreateShl(Op0, ShiftAmt);
            };
            // V[Idx] = (V[EltIdx] >> NewShiftAmt) | (V[EltIdx + 1] << (promoteToInt - NewShiftAmt))
            Value *Carry = shl(getElt(NewLargeSrc1VecForm, EltIdx + 1), promoteToInt - NewShiftAmt);
            NewInst = m_builder->CreateOr(lshr(getElt(NewLargeSrc1VecForm, EltIdx), NewShiftAmt), Carry);
          }
        } else {
          instSupported = false;
          IGC_ASSERT_MESSAGE(0, "Shift by amount is not a constant.");
        }
        break;
      }
      case Instruction::Shl: {
        if (auto val = dyn_cast<ConstantInt>(Src2)) {
          int64_t ShiftAmt = val->getSExtValue();
          IGC_ASSERT(ShiftAmt >= 0 && ShiftAmt < (int64_t)Src1width);
          int64_t EltShift = ShiftAmt / promoteToInt;
          uint64_t NewShiftAmt = ShiftAmt % promoteToInt;
          // The element at position Idx of the result is built from the source
          // element shifted up by EltShift whole elements.
          int64_t SrcIdx = (int64_t)Idx - EltShift;

          auto getElt = [&](Value *Vec, int64_t i) -> Value * {
            // if the source index is out of bounds (shifted in from below or
            // above the vector), the contribution is 0
            if (i >= 0 && i < (int64_t)cast<IGCLLVM::FixedVectorType>(Vec->getType())->getNumElements())
              return m_builder->CreateExtractElement(Vec, (uint64_t)i);
            else
              return ConstantInt::get(IntegerType::get(I.getContext(), promoteToInt), 0, false);
          };

          if (NewShiftAmt == 0) {
            // Simple case: we can just move whole elements up
            NewInst = getElt(NewLargeSrc1VecForm, SrcIdx);
          } else {
            auto lshr = [&](Value *Op0, uint64_t ShiftAmt) -> Value * {
              if (auto *C = dyn_cast<Constant>(Op0); C && C->isNullValue())
                return C;
              return m_builder->CreateLShr(Op0, ShiftAmt);
            };
            auto shl = [&](Value *Op0, uint64_t ShiftAmt) -> Value * {
              if (auto *C = dyn_cast<Constant>(Op0); C && C->isNullValue())
                return C;
              return m_builder->CreateShl(Op0, ShiftAmt);
            };
            // V[Idx] = (V[SrcIdx] << NewShiftAmt) | (V[SrcIdx - 1] >> (promoteToInt - NewShiftAmt))
            Value *Carry = lshr(getElt(NewLargeSrc1VecForm, SrcIdx - 1), promoteToInt - NewShiftAmt);
            NewInst = m_builder->CreateOr(shl(getElt(NewLargeSrc1VecForm, SrcIdx), NewShiftAmt), Carry);
          }
        } else {
          instSupported = false;
          IGC_ASSERT_MESSAGE(0, "Shift by amount is not a constant.");
        }
        break;
      }
      case Instruction::Mul: {
        auto computeMulResult = [&]() -> SmallVector<Value *, 4> {
          Function *MulHFunc = llvm::GenISAIntrinsic::getDeclaration(
              m_builder->GetInsertBlock()->getParent()->getParent(), llvm::GenISAIntrinsic::GenISA_umulH, ChunkTy);
          Value *Zero = ConstantInt::get(ChunkTy, 0);

          // Split value into chunks
          SmallVector<Value *, 4> A(quotient), B(quotient);
          for (unsigned i = 0; i < quotient; ++i) {
            A[i] = getChunk(NewLargeSrc1, NewLargeSrc1VecForm, i);
            B[i] = getChunk(NewLargeSrc2, NewLargeSrc2VecForm, i);
          }

          // Result vector
          SmallVector<Value *, 4> R(quotient, Zero);

          // Accumulate `V` into chunk `Pos`, propagating the unsigned carry up to the
          // most-significant kept chunk (any carry out of that chunk is discarded).
          auto addWithCarry = [&](unsigned Pos, Value *V) {
            for (unsigned k = Pos; k < quotient; ++k) {
              if (auto *C = dyn_cast<Constant>(R[k]); C && C->isNullValue()) {
                // Adding a single value into an empty chunk cannot carry.
                R[k] = V;
                return;
              }
              Value *Old = R[k];
              R[k] = m_builder->CreateAdd(Old, V);
              if (k + 1 >= quotient)
                return; // no kept chunk left to receive the carry
              V = m_builder->CreateZExt(m_builder->CreateICmpULT(R[k], Old), ChunkTy);
            }
          };

          for (unsigned i = 0; i < quotient; ++i) {
            for (unsigned j = 0; i + j < quotient; ++j) {
              unsigned Pos = i + j;
              addWithCarry(Pos, m_builder->CreateMul(A[i], B[j]));
              if (Pos + 1 < quotient)
                addWithCarry(Pos + 1, m_builder->CreateCall(MulHFunc, {A[i], B[j]}));
            }
          }
          if (Src1width < promoteToInt * quotient) {
            unsigned ValidBits = Src1width - promoteToInt * (quotient - 1);
            R[quotient - 1] = m_builder->CreateAnd(R[quotient - 1], (uint64_t(1) << ValidBits) - 1);
          }

          return R;
        };

        if (MulResult.empty())
          MulResult = computeMulResult();
        NewInst = MulResult[Idx];
        break;
      }
      case Instruction::Add: {
        Value *A = getChunk(NewLargeSrc1, NewLargeSrc1VecForm, Idx);
        Value *B = getChunk(NewLargeSrc2, NewLargeSrc2VecForm, Idx);
        Value *Sum = m_builder->CreateAdd(A, B);
        Value *CarryOut = m_builder->CreateICmpULT(Sum, A);
        if (AddCarry) {
          Value *SumIn = Sum;
          Sum = m_builder->CreateAdd(SumIn, AddCarry);
          CarryOut = m_builder->CreateOr(CarryOut, m_builder->CreateICmpULT(Sum, SumIn));
        }
        AddCarry = m_builder->CreateZExt(CarryOut, ChunkTy);
        NewInst = Sum;
        break;
      }
      case Instruction::Select:
        instSupported = false;
        IGC_ASSERT_MESSAGE(0, "Select Instruction seen with 'large' illegal int type. Legalization support missing.");
        break;
      default:
        printf("Binary Instruction seen with illegal int type. Legalization support missing. Inst opcode:%d",
               I.getOpcode());
        IGC_ASSERT_MESSAGE(0, "Binary Instruction seen with illegal int type. Legalization support missing.");
        break;
      }
      if (instSupported)
        NewLargeResVecForm = m_builder->CreateInsertElement(NewLargeResVecForm, NewInst, Idx);
      else
        break;
    }
    if (instSupported) {
      // Re-bitcast vector into Large illegal type which is to be in turn trunc'ed to original illegal type
      NewLargeSrc1 = m_builder->CreateBitCast(NewLargeResVecForm, NewLargeSrc1->getType());
      Value *NewIllegal = m_builder->CreateTrunc(NewLargeSrc1, Src1->getType());

      I.replaceAllUsesWith(NewIllegal);
      I.eraseFromParent();
    }
  } else {
    Value *NewLargeRes = NULL;
    Value *NewIllegal = NULL;
    switch (I.getOpcode()) {
    case Instruction::And:
      NewLargeRes = m_builder->CreateAnd(NewLargeSrc1, NewLargeSrc2);
      break;
    case Instruction::Or:
      NewLargeRes = m_builder->CreateOr(NewLargeSrc1, NewLargeSrc2);
      break;
    case Instruction::Xor:
      NewLargeRes = m_builder->CreateXor(NewLargeSrc1, NewLargeSrc2);
      break;
    case Instruction::Add:
      NewLargeRes = m_builder->CreateAdd(NewLargeSrc1, NewLargeSrc2);
      break;
    case Instruction::Sub:
      NewLargeRes = m_builder->CreateSub(NewLargeSrc1, NewLargeSrc2);
      break;
    case Instruction::ICmp: {
      CmpInst *cmpInst = cast<ICmpInst>(&I);
      if (cmpInst->isSigned()) {
        // Must use sext [note that NewLargeSrc1/2 are zext]
        int shiftAmt = promoteToInt - Src1width;
        IGC_ASSERT_MESSAGE(shiftAmt > 0, "Should not happen, something wrong!");
        Value *V1 = m_builder->CreateShl(NewLargeSrc1, shiftAmt);
        Value *PromotedSrc1 = m_builder->CreateAShr(V1, shiftAmt);
        Value *V2 = m_builder->CreateShl(NewLargeSrc2, shiftAmt);
        Value *PromotedSrc2 = m_builder->CreateAShr(V2, shiftAmt);
        NewLargeRes = m_builder->CreateICmp(cmpInst->getPredicate(), PromotedSrc1, PromotedSrc2);
      } else {
        NewLargeRes = m_builder->CreateICmp(cmpInst->getPredicate(), NewLargeSrc1, NewLargeSrc2);
      }
      NewIllegal = NewLargeRes;
      break;
    }
    case Instruction::Select: {
      SelectInst *selectInst = cast<SelectInst>(&I);
      NewLargeRes = m_builder->CreateSelect(selectInst->getCondition(), NewLargeSrc1, NewLargeSrc2);
      break;
    }
    case Instruction::LShr:
      NewLargeRes = m_builder->CreateLShr(NewLargeSrc1, NewLargeSrc2);
      break;
    case Instruction::AShr: {
      NewLargeRes = m_builder->CreateAShr(NewLargeSrc1, NewLargeSrc2);
      break;
    }
    case Instruction::Shl: {
      NewLargeRes = m_builder->CreateShl(NewLargeSrc1, NewLargeSrc2);
      break;
    }
    case Instruction::Mul: {
      Value *Mul = m_builder->CreateMul(NewLargeSrc1, NewLargeSrc2);
      uint64_t mask = (1ULL << Src1width) - 1;
      NewLargeRes = m_builder->CreateAnd(Mul, mask);
      break;
    }
    default:
      printf("Binary Instruction seen with illegal int type. Legalization support missing. Inst opcode:%d",
             I.getOpcode());
      IGC_ASSERT_MESSAGE(0, "Binary Instruction seen with illegal int type. Legalization support missing.");
      break;
    }

    if (!NewIllegal)
      NewIllegal = m_builder->CreateTrunc(NewLargeRes, Src1->getType());

    I.replaceAllUsesWith(NewIllegal);
    I.eraseFromParent();
  }
  Changed = true;
}

void PeepholeTypeLegalizer::legalizeUnaryInstruction(Instruction &I) {
  switch (I.getOpcode()) {
  case Instruction::BitCast: {
    /*
    sample pattern:
    %1 = bitcast i8 addrspace(1)* %7 to i70 addrspace(1)*
    %2 = load i70, i70 addrspace(1)* %1 align 1
    ALU(i70)
    -->
    %1 = bitcast i8 addrspace(1)* %7 to {i64, i8} addrspace(1)*
    %2 = bitcast <9 x i8> addrspace(1)* %1 to i70 addrspace(1)*
    %3 = load i70, i70 addrspace(1)* %2, align 1
    ALU(i70)

    OR

    %1 = bitcast i8 addrspace(1)* %7 to i24 addrspace(1)*
    %2 = load i24, i24 addrspace(1)* %1, align 1
    %3 = zext i24 %2 to i32
    %4 = and i32 undef, -16777216
    %5 = or i32 %4, %3
    -->
    %1 = bitcast i8 addrspace(1)* %7 to i32 addrspace(1)*
    %2 = bitcast i32 addrspace(1)* %1 to i24 addrspace(1)*
    %3 = load i24, i24 addrspace(1)* %2, align 1
    %4 = zext i24 %2 to i32
    %5 = and i32 undef, -16777216
    %6 = or i32 %4, %3

    */

    if (!I.getType()->isVectorTy() && I.getType()->isPointerTy()) {
      if (isLegalInteger(DL->getPointerTypeSizeInBits(I.getType())) || DL->getPointerTypeSizeInBits(I.getType()) == 1)
        return;

      unsigned quotient = 0, promoteToInt = 0, Src1width = DL->getPointerTypeSizeInBits(I.getType());
      promoteInt(Src1width, quotient, promoteToInt, 8); // byte level addressing

      if (quotient > 1) {
        Type *I8xXTy = IGCLLVM::FixedVectorType::get(m_builder->getInt8Ty(), quotient);
        Type *I8xXPtrTy = IGCLLVM::PointerType::get(I8xXTy, I.getType()->getPointerAddressSpace());

        Value *newBitCastToVec = m_builder->CreateBitCast(I.getOperand(0), I8xXPtrTy);
        Value *newBitCastToScalar = m_builder->CreateBitCast(newBitCastToVec, I.getType());

        I.replaceAllUsesWith(newBitCastToScalar);
        I.eraseFromParent();
      } else {
        Value *newUpBitCast =
            m_builder->CreateBitCast(I.getOperand(0), IGCLLVM::getIntNPtrTy(I.getContext(), promoteToInt,
                                                                            I.getType()->getPointerAddressSpace()));
        Value *newDownBitCast = m_builder->CreateBitCast(newUpBitCast, I.getType());

        I.replaceAllUsesWith(newDownBitCast);
        I.eraseFromParent();
      }
      Changed = true;
    }
  } break;
  case Instruction::Load: {
    /* !!! LEGALIZE to i(quotient * promoteToInt) */
    /*
    sample pattern:
    %1 = bitcast i8 addrspace(1)* %7 to i70 addrspace(1)*
    %2 = load i70, i70 addrspace(1)* %1 align 1
    ALU(i70)

    -->
    %1 = bitcast i8 addrspace(1)* %7 to i70 addrspace(1)*
    %2 = bitcast i70 addrspace(1)* to <9 x i8> addrspace(1)*
    %3 = load <9 x i8>, <9 x i8> addrspace(1)*, align 1
    %4 = bitcast <9 x i8> %3 to i72
    %5 = zext i72, i128
    %6 = trunc i128 %5, i70
    ALU(i70)

    OR

    %1 = bitcast i8 addrspace(1)* %7 to i24 addrspace(1)*
    %2 = load i24, i24 addrspace(1)* %1, align 1
    ALU(i24)

    -->
    %1 = bitcast i8 addrspace(1)* %7 to i24 addrspace(1)*
    %2 = bitcast i24 addrspace(1)* %1 to i32 addrspace(1)*
    %3 = load i32, i24 addrspace(1)* %2, align 1
    %4 = trunc %2, i24
    ALU(i24)

    */

    if (isLegalInteger(I.getType()->getScalarSizeInBits()) || I.getType()->getScalarSizeInBits() == 1)
      return; // Nothing to legalize

    unsigned loadQuotient = 0, loadPromoteToInt = 0,
             loadSrcWidth = DL->getPointerTypeSizeInBits(I.getOperand(0)->getType());
    promoteInt(loadSrcWidth, loadQuotient, loadPromoteToInt,
               8); // hard coded to 8 since our hardware is bte addressable.

    if (loadQuotient > 1) {
      IGCLLVM::FixedVectorType *vTy =
          IGCLLVM::FixedVectorType::get(llvm::Type::getIntNTy(I.getContext(), loadPromoteToInt), loadQuotient);
      Value *newBitCast = m_builder->CreatePointerCast(I.getOperand(0), vTy);
      Value *newLoadInst = m_builder->CreateLoad(vTy, newBitCast);
      // mask the extra bits loaded for type legalization
      unsigned maskCnt = (loadPromoteToInt * loadQuotient) - loadSrcWidth;
      unsigned char mask = 0xff;
      for (unsigned i = 0; i < maskCnt; ++i) {
        mask >>= 1;
      }
      Value *maskedHighByte =
          m_builder->CreateAnd(m_builder->CreateExtractElement(newLoadInst, loadQuotient - 1), mask);
      Value *newMaskedLoad = m_builder->CreateInsertElement(newLoadInst, maskedHighByte, loadQuotient - 1);
      Value *newBitCastBackToScalar =
          m_builder->CreateBitCast(newMaskedLoad, Type::getIntNTy(I.getContext(), loadPromoteToInt * loadQuotient));

      // extend new large scalar to a scalar length of legal vector of MAX_LEGAL_INT
      unsigned quotient = 0, promoteToInt = 0, SrcWidth = DL->getPointerTypeSizeInBits(I.getOperand(0)->getType());
      promoteInt(SrcWidth, quotient, promoteToInt, DL->getLargestLegalIntTypeSizeInBits());

      Value *newZextInst =
          m_builder->CreateZExt(newBitCastBackToScalar, Type::getIntNTy(I.getContext(), promoteToInt * quotient));
      Value *newTruncInst = m_builder->CreateTrunc(newZextInst, I.getType());

      I.replaceAllUsesWith(newTruncInst);
      I.eraseFromParent();
    } else {
      IGCLLVM::FixedVectorType *vTy =
          IGCLLVM::FixedVectorType::get(llvm::Type::getIntNTy(I.getContext(), loadPromoteToInt), loadQuotient);
      Value *newBitCast = m_builder->CreatePointerCast(I.getOperand(0), vTy);
      Value *newLoadInst = m_builder->CreateLoad(vTy, newBitCast);
      // mask the extra bits loaded for type legalization
      unsigned maskCnt = (loadPromoteToInt * loadQuotient) - loadSrcWidth;
      unsigned char mask = 0xff;
      for (unsigned i = 0; i < maskCnt; ++i) {
        mask >>= 1;
      }
      newLoadInst = m_builder->CreateAnd(newLoadInst, mask);
      Value *newTruncInst = m_builder->CreateTrunc(newLoadInst, I.getType());

      I.replaceAllUsesWith(newTruncInst);
      I.eraseFromParent();
    }
    Changed = true;
  } break;
  case Instruction::SExt: {
    if (isLegalInteger(I.getType()->getScalarSizeInBits()) || I.getType()->getScalarSizeInBits() == 1)
      return; // Nothing to legalize

    if (I.getOperand(0)->getType()->getIntegerBitWidth() == 1) {
      unsigned quotient = 0, promoteToInt = 0, Src1width = I.getOperand(0)->getType()->getIntegerBitWidth();
      promoteInt(Src1width, quotient, promoteToInt, DL->getLargestLegalIntTypeSizeInBits());

      Value *Src1 = I.getOperand(0);
      Value *newZextInst = m_builder->CreateZExt(Src1, Type::getIntNTy(I.getContext(), promoteToInt * quotient));
      Value *newtruncInst = m_builder->CreateTrunc(newZextInst, I.getType());

      I.replaceAllUsesWith(newtruncInst);
      I.eraseFromParent();

      Changed = true;
    } else {
      IGC_ASSERT_MESSAGE(0,
                         "SExt Instruction seen with illegal int type and BitWidth > 1. Legalization support missing.");
    }
  } break;
  case Instruction::Trunc: {
    // %1 = trunc i192 %0 to i128
    // -->
    // %1 = bitcast i192 %0 to <3 x i64>
    // %2 = extractelement %1, 0
    // %3 = insertelement %undef, %2, 0
    // %4 = extractelement %1, 1
    // %5 = insertelement %3, %4, 1
    // %6 = bitcast <2 x i64> %5 to i128

    unsigned dstSize = I.getType()->getScalarSizeInBits();
    unsigned srcSize = I.getOperand(0)->getType()->getScalarSizeInBits();

    if (isLegalInteger(srcSize) && isLegalInteger(dstSize)) // nothing to legalize
      return;

    // Find the largest common denominator that's also a legal type size
    unsigned promotedInt = 0;
    for (unsigned i = DL->getLargestLegalIntTypeSizeInBits(); i >= 8; i >>= 1) {
      if (dstSize % i == 0 && srcSize % i == 0) {
        promotedInt = i;
        break;
      }
    }

    if (promotedInt == 0) // common denominator not found
    {
      return;
    }

    unsigned numSrcElements = static_cast<unsigned>(I.getOperand(0)->getType()->getPrimitiveSizeInBits() / promotedInt);
    unsigned numDstElements = static_cast<unsigned>(I.getType()->getPrimitiveSizeInBits() / promotedInt);
    Type *srcVecTy = IGCLLVM::FixedVectorType::get(Type::getIntNTy(I.getContext(), promotedInt), numSrcElements);
    Type *dstVecTy = IGCLLVM::FixedVectorType::get(Type::getIntNTy(I.getContext(), promotedInt), numDstElements);

    // Bitcast the illegal src type to a legal vector
    Value *srcVec = m_builder->CreateBitCast(I.getOperand(0), srcVecTy);
    Value *dstVec = UndefValue::get(dstVecTy);
    unsigned numElements =
        I.getType()->isVectorTy() ? (unsigned)cast<IGCLLVM::FixedVectorType>(I.getType())->getNumElements() : 1;

    for (unsigned i = 0; i < numDstElements; i++) {
      Value *v = m_builder->CreateExtractElement(
          srcVec, m_builder->getInt32((i / (numDstElements / numElements)) * (numSrcElements / numElements) +
                                      (i % (numDstElements / numElements))));
      dstVec = m_builder->CreateInsertElement(dstVec, v, m_builder->getInt32(i));
    }
    // Cast back to original dst type
    Value *result = m_builder->CreateBitCast(dstVec, I.getType());
    I.replaceAllUsesWith(result);
    I.eraseFromParent();
    Changed = true;
  } break;
  case Instruction::Store:
    // 1. load byte padded data from pointer
    // 2. mask out the all bits except top padded ones.
    // 3. zext the incoming ILLEGAL to byte padded value
    // 4. OR the zext'ed value and masked load.
    // 5. store the OR'ed value into byte padded size pointer
    IGC_ASSERT_MESSAGE(0, "Store Instruction seen with illegal int type. Legalization support missing.");
    break;
  case Instruction::IntToPtr: {
    Value *Src = I.getOperand(0);
    unsigned SrcWidth = Src->getType()->getScalarSizeInBits();
    if (isLegalInteger(SrcWidth) || SrcWidth == 1)
      break;
    Value *IntPtr = m_builder->CreateZExtOrTrunc(Src, DL->getIntPtrType(I.getType()));
    Value *NewI2P = m_builder->CreateIntToPtr(IntPtr, I.getType());
    I.replaceAllUsesWith(NewI2P);
    I.eraseFromParent();
    Changed = true;
  } break;
  }
}

void PeepholeTypeLegalizer::cleanupZExtInst(Instruction &I) {
  unsigned srcSize = I.getOperand(0)->getType()->getScalarSizeInBits();
  if (isLegalInteger(srcSize) || srcSize == 1) // objective is to clean up any intermediate ILLEGAL ints
    return;

  Instruction *prevInst = dyn_cast<Instruction>(I.getOperand(0));
  if (!prevInst)
    return;

  switch (prevInst->getOpcode()) {
  case Instruction::Trunc: {
    // then we only need to mask out the truncated bits
    unsigned quotient = 0, promoteToInt = 0, Src1width = prevInst->getOperand(0)->getType()->getIntegerBitWidth();
    promoteInt(Src1width, quotient, promoteToInt, DL->getLargestLegalIntTypeSizeInBits());

    int activeBits = prevInst->getType()->getIntegerBitWidth(); // or I.getoperand(0)->getType()->getIntegerBitWidth();

    if (promoteToInt * quotient == Src1width) { // As in the example sighted below
      if (quotient > 1) {
        /*
        sample pattern:
        ALU
        ...
        %1.    insertelement %? i64, <2 x i64>, 1
        %2.    bitcast %1 <2 x i64>, i128
        %3.    trunc %2 i128, i80
        %4.    zext %3 i80, i128
        %5.    bitcast %4 i128 , <2 x i64>
        %6.    extractelement %5 i64, <2 x i64>, 0
        ...
        ALU

        {also applies for :
        %2.    bitcast %1 <1 x i64>, i64
        }
        -->
        ALU
        ...
        %1.    insertelement %? i64, <2 x i64>, 1
        %2.    bitcast %1 <2 x i64>, i128
        %3.    bitcast %2, <2 x i64>
        %4.    extractelement %3, 0
        %5.    and %4, mask_0
        %6.    insertelement %5, 0
        %7.    bitcast %6, i128
        %8.    bitcast %7 i128 , <2 x i64>
        %9.    extractelement %5 i64, <2 x i64>, 0
        ...
        ALU
        */
        if ((promoteToInt * quotient) ==
            I.getType()->getScalarSizeInBits()) { // rhis is the case for all trunc-zext pairs generated by first step
                                                  // of this legalization pass
          Value *truncSrcAsVec = m_builder->CreateBitCast(
              prevInst->getOperand(0),
              IGCLLVM::FixedVectorType::get(llvm::Type::getIntNTy(I.getContext(), promoteToInt), quotient));
          Value *vecRes = UndefValue::get(
              IGCLLVM::FixedVectorType::get(llvm::Type::getIntNTy(I.getContext(), promoteToInt), quotient));
          Value *Elmt = nullptr;
          Value *maskedElmt = nullptr;

          for (unsigned Idx = 0; Idx < quotient; ++Idx) {
            Elmt = m_builder->CreateExtractElement(truncSrcAsVec, Idx);
            uint64_t mask = (1ULL << std::min(promoteToInt, activeBits - Idx * promoteToInt)) - 1;
            maskedElmt = m_builder->CreateAnd(Elmt, mask);
            vecRes = m_builder->CreateInsertElement(vecRes, maskedElmt, Idx);
          }
          Value *bitcastBackToScalar = m_builder->CreateBitCast(vecRes, I.getType());

          I.replaceAllUsesWith(bitcastBackToScalar);
          I.eraseFromParent();
          Changed = true;
        }
        /*
        Check if mask can be applied only on first element of vector.

        sample pattern:
        %1.    trunc %ALU1 i64, i7
        %2.    zext %1 i7, i16
        -->
        %1.    bitcast %ALU1 i64, <2 x i32>
        %2.    extractelement %1, 0
        %3.    and %2, mask
        %4.    trunc %3 i32, i16
        */
        else if (promoteToInt >= I.getType()->getScalarSizeInBits()) {
          Value *srcAsVec = m_builder->CreateBitCast(
              prevInst->getOperand(0),
              IGCLLVM::FixedVectorType::get(llvm::Type::getIntNTy(I.getContext(), promoteToInt), quotient));
          Value *elmt = m_builder->CreateExtractElement(srcAsVec, llvm::ConstantInt::get(m_builder->getInt32Ty(), 0));
          uint64_t mask = (1ULL << activeBits) - 1;
          Value *maskedElmt = m_builder->CreateAnd(elmt, mask);
          Value *cleanedUpInst = m_builder->CreateTrunc(maskedElmt, I.getType());

          I.replaceAllUsesWith(cleanedUpInst);
          I.eraseFromParent();
          Changed = true;
        } else {
          // this is a place holder, but DO NOT expect to need an implementation for this case.
          IGC_ASSERT_MESSAGE(0, "Not yet implemented");
        }
      } else {
        /*
        sample pattern:
        ALU1
        ...
        %1.    trunc %ALU1 i64, i37
        %2.    zext %1 i37, i64
        ...
        ALU2 (%2)
        -->
        ALU
        ...
        %1. and i64 %ALU1, mask
        ...
        ALU2 (%1)
        */
        uint64_t mask = (1ULL << activeBits) - 1;
        Value *maskedElmt = m_builder->CreateAnd(prevInst->getOperand(0), mask);
        Value *cleanedUpInst = NULL;
        if (I.getType()->getScalarSizeInBits() < maskedElmt->getType()->getScalarSizeInBits())
          cleanedUpInst = m_builder->CreateTrunc(maskedElmt, I.getType());
        else if (I.getType()->getScalarSizeInBits() > maskedElmt->getType()->getScalarSizeInBits())
          cleanedUpInst = m_builder->CreateZExt(maskedElmt, I.getType());
        else
          cleanedUpInst = maskedElmt;

        I.replaceAllUsesWith(cleanedUpInst);
        I.eraseFromParent();
        Changed = true;
      }
    } else { // (promoteToInt*quotient != Src1width) case
             // No support yet
      IGC_ASSERT_MESSAGE(0, "Not yet implemented");
    }
  } break;
  case Instruction::BitCast: {
    /*
    Does this handle the first bitcast-zext? :: NO

    %1.    bitcast %src <5 x i16>, i80
    %2.    zext %1 i80, i128
    %3.    bitcast %2, <2x i64>
    %4.    extractelement %3, 0
    ...
    ALU (%4)
    -->
    %1.    convert %src <5 x i16>, <2 x i64>
    %2.    bitcast <2 x i64>, i128
    %3.    bitcast %2, <2 x i64>
    ...
    ALU (%7)
    */

    unsigned quotient = 0, promoteToInt = 0, srcWidth = I.getOperand(0)->getType()->getScalarSizeInBits();
    promoteInt(srcWidth, quotient, promoteToInt, DL->getLargestLegalIntTypeSizeInBits());

    if (quotient * promoteToInt != I.getType()->getScalarSizeInBits()) {
      IGC_ASSERT_MESSAGE(0, "Target size of zext is also illegal and needs promotion to a legal int or vec of largest "
                            "legal int. Support for this extra legalization is not implemented yet.");
      return;
    }

    Value *ipVec = prevInst->getOperand(0);
    unsigned ipElmtSize = ipVec->getType()->getScalarSizeInBits();
    unsigned ipVecSize = (unsigned)cast<IGCLLVM::FixedVectorType>(ipVec->getType())->getNumElements();
    unsigned convFactor = promoteToInt / ipElmtSize;

    if (!ipVec->getType()->getScalarType()->isIntegerTy())
      ipVec = m_builder->CreateBitCast(
          ipVec, IGCLLVM::FixedVectorType::get(Type::getIntNTy(I.getContext(), ipElmtSize), ipVecSize));

    Value *vecRes =
        UndefValue::get(IGCLLVM::FixedVectorType::get(llvm::Type::getIntNTy(I.getContext(), promoteToInt), quotient));
    Type *resElmtTy = Type::getIntNTy(I.getContext(), promoteToInt);
    unsigned Idx = 0;

    for (unsigned o = 0; o < quotient; ++o) {
      Value *NewVal = nullptr, *Hi = nullptr;
      unsigned i = 0;

      NewVal = m_builder->CreateZExt(m_builder->CreateExtractElement(ipVec, m_builder->getIntN(promoteToInt, Idx)),
                                     resElmtTy);
      ++Idx;
      if (++i < convFactor) {
        if (Idx < ipVecSize) {
          Hi = m_builder->CreateZExt(m_builder->CreateExtractElement(ipVec, m_builder->getIntN(promoteToInt, Idx)),
                                     resElmtTy);
          NewVal = m_builder->CreateOr(m_builder->CreateShl(Hi, ipElmtSize), NewVal);
          ++Idx;
          vecRes = m_builder->CreateInsertElement(vecRes, NewVal, o);
        } else {
          /*
            %32 is "NewVal" above. Idx==convFactor==3.
            %24 = bitcast <3 x i16> %23 to i48
            %25 = zext i48 %24 to i64
            %26 = bitcast i64 %25 to <2 x i32>
            ---->
            %24 = extractelement <3 x i16> %23, i32 0
            %25 = zext i16 %24 to i32
            %26 = extractelement <3 x i16> %23, i32 1
            %27 = zext i16 %26 to i32
            %28 = shl i32 %27, 16
            %29 = or i32 %28, %25
            %30 = insertelement <2 x i32> undef, i32 %29, i64 0
            %31 = extractelement <3 x i16> %23, i32 2
            %32 = zext i16 %31 to i32
            %33 = insertelement <2 x i32> %30, i32 %32, i64 1
          */
          vecRes = m_builder->CreateInsertElement(vecRes, NewVal, o);
          break;
        }
      }
    }
    Value *bitcastBackToScalar = m_builder->CreateBitCast(vecRes, I.getType());

    I.replaceAllUsesWith(bitcastBackToScalar);
    I.eraseFromParent();
    Changed = true;
  } break;
  case Instruction::ZExt: {
    /*

    %1.    zext %1 i32, i33
    %2.    zext %2 i33, i64
    ...
    ALU
    -->
    %1.    zext %1 i32, i64
    ...
    ALU
    */
    I.setOperand(0, prevInst->getOperand(0));
  } break;
  case Instruction::Load: {
    // Handling the following case
    //%a = load i56, i56 addrspace(3) * %b, align 1
    //%result = zext i56 %a to i64
    //----->
    //%bitcast = i56 addrspace(3) * %b to i64 addrspace(3)*
    //%a = load i64, i64 addrspace(3)* %bitcast, align 1
    //%result = and i64 %a, 7.2057594e+16 [2^56]

    auto Load = cast<LoadInst>(prevInst);
    unsigned zext_size = I.getType()->getScalarSizeInBits();
    auto max_srcSize = APInt::getMaxValue(srcSize).getZExtValue();
    auto ptrTy = IGCLLVM::getIntNPtrTy(I.getContext(), zext_size, Load->getPointerAddressSpace());
    auto ldTy = Type::getIntNTy(I.getContext(), zext_size);

    auto newBitcast = m_builder->CreateBitCast(prevInst->getOperand(0), ptrTy);
    auto newLI = m_builder->CreateAlignedLoad(ldTy, newBitcast, IGCLLVM::getAlign(*Load));
    auto andInst = m_builder->CreateAnd(newLI, max_srcSize);
    I.replaceAllUsesWith(andInst);
    I.eraseFromParent();
    Changed = true;
  } break;
  case Instruction::PtrToInt: {
    // %1 = ptrtoint %ptr to i3
    // %2 = zext i3 %1 to i64
    // ----->
    // %1 = ptrtoint %ptr to i64
    // %2 = and i64 %1, 0x7

    auto PtrToInt = cast<PtrToIntInst>(prevInst);
    auto newPtrToInt = m_builder->CreatePtrToInt(PtrToInt->getOperand(0), I.getType());
    auto andInst = m_builder->CreateAnd(newPtrToInt, APInt::getMaxValue(srcSize).getZExtValue());
    I.replaceAllUsesWith(andInst);
    I.eraseFromParent();
    Changed = true;
    break;
  }
  default:
    IGC_ASSERT_MESSAGE(
        0, "Unhandled source to ZExt Instruction seen with illegal int type. Legalization support missing.");
    break;
  }
  if (prevInst->use_empty()) {
    prevInst->eraseFromParent();
    Changed = true;
  }
}

void PeepholeTypeLegalizer::cleanupTruncInst(Instruction &I) {
  // Only cleanup if the type is illegal and it is not a dead instruction and that
  // the src is a legal type
  if (!isLegalInteger(I.getType()->getScalarSizeInBits()) && I.hasOneUse() &&
      isLegalInteger(I.getOperand(0)->getType()->getScalarSizeInBits())) {
    // Need to see if it is safe to replace, combine, or wipe out
    Value *new_inst = NULL;
    Instruction *castInst = I.user_back();
    auto Src = I.getOperand(0);
    auto Src_bitsize = Src->getType()->getScalarSizeInBits();
    auto Trunc_bitsize = I.getType()->getScalarSizeInBits();
    auto castInst_bitsize = castInst->getType()->getScalarSizeInBits();
    if (Src_bitsize <= castInst_bitsize) {
      // Example 1:
      //%a = trunc i8 %in to i5
      //%out = sext i5 %a to i32
      //=>
      //%q = zext i8 %in to i32
      //%s = shl i32 %q, 27
      //%out = ashr i32 %s, 27

      // Example 2:
      //%a = trunc i8 %in to i5
      //%out = zext i5 %a to i32
      //=>
      //%q = and i8 %in, 31
      //%out = zext i8 %q to i32

      // Example 3:
      //%a = trunc i32 %in to i4
      //%out = uitofp i4 %a to float
      //=>
      //%q = and i32 %in, 15
      //%out = uitofp i32 %q to float

      if (isa<SExtInst>(castInst)) {
        auto shiftAmt = castInst_bitsize - Trunc_bitsize;
        auto inst1 = m_builder->CreateZExt(Src, castInst->getType());
        auto inst2 = m_builder->CreateShl(inst1, shiftAmt);
        new_inst = m_builder->CreateAShr(inst2, shiftAmt);
      } else if (isa<ZExtInst>(castInst)) {
        auto inst1 = m_builder->CreateAnd(Src, (1 << Trunc_bitsize) - 1);
        new_inst = m_builder->CreateZExt(inst1, castInst->getType());
      } else if (isa<UIToFPInst>(castInst)) {
        auto inst1 = m_builder->CreateAnd(Src, (1 << Trunc_bitsize) - 1);
        new_inst = m_builder->CreateUIToFP(inst1, castInst->getType());
      }
    } else if (Src_bitsize > castInst_bitsize) {
      // Most likely a trunc instruction lets combine these two truncs and try again
      // Example:
      //%261 = trunc i8 %260 to i5
      //%262 = trunc i5 %261 to i3
      //------>
      //%out = trunc i8 %260 to i3
      if (isa<TruncInst>(castInst)) {
        auto new_val = m_builder->CreateTrunc(Src, castInst->getType());
        castInst->replaceAllUsesWith(new_val);
        if (auto *new_trunc = dyn_cast<TruncInst>(new_val))
          cleanupTruncInst(*new_trunc);
        Changed = true;
      }
    }

    if (new_inst != NULL) {
      castInst->replaceAllUsesWith(new_inst);
      Changed = true;
    }
  } else {
    if (TruncInst *prevTrunc = dyn_cast<TruncInst>(I.getOperand(0))) {
      // Example:
      //%1 = trunc i96 %in to i65
      //%out = trunc i65 %1 to i64
      //=>
      //%out = trunc i96 %in to i64
      IGC_ASSERT(prevTrunc->getType()->getScalarSizeInBits() > I.getType()->getScalarSizeInBits());
      auto *newTrunc = cast<TruncInst>(m_builder->CreateTrunc(prevTrunc->getOperand(0), I.getType()));
      I.replaceAllUsesWith(newTrunc);
      Changed = true;
    }
  }

  if (I.use_empty()) {
    Instruction *prevInst = dyn_cast<Instruction>(I.getOperand(0));
    I.eraseFromParent();
    if (prevInst && prevInst->use_empty())
      prevInst->eraseFromParent();
    Changed = true;
  }

  return;
}

void PeepholeTypeLegalizer::cleanupBitCastInst(Instruction &I) {

  Instruction *prevInst = dyn_cast<Instruction>(I.getOperand(0));
  if (!prevInst)
    return;
  switch (prevInst->getOpcode()) {
  case Instruction::BitCast: {
    /*
    Need to handle:
    1.    bitcast
    2.    bitcast addrspace*

    a.    bitcast iSrc , iILLEGAL
        bitcast iILLEGAL, iSrc
    b.    bitcast iSrc, iILLEGAL
        bitcast iILLEGAL, iLEGAL
    */
    Type *srcType = prevInst->getOperand(0)->getType();
    Type *dstType = I.getType();
    if (srcType == dstType) {
      // then we have a redundant pair of bitcast
      /*
      sample pattern:
      ALU
      ...
      %1.    insertelement %? i64, <2 x i64>, 1
      %2.    bitcast %1 <2 x i64>, i128
      %3. bitcast %2, <2 x i64>
      %4.    extractelement %3, 0
      %5.    and %4, mask_0
      %6.    insertelement %5, 0
      %7.    bitcast %6, i128
      %8.    bitcast %7 i128 , <2 x i64>
      %9.    extractelement %5 i64, <2 x i64>, 0
      ...
      ALU
      -->
      ALU
      ...
      %1.    insertelement %? i64, <2 x i64>, 1
      %2.    extractelement %1, 0
      %3.    and %2, mask_0
      %4.    insertelement %3, 0
      %5.    extractelement %4 i64, <2 x i64>, 0
      ...
      ALU
      */
      I.replaceAllUsesWith(prevInst->getOperand(0));
      I.eraseFromParent();
      Changed = true;
    } else {
      // Handles 1.b Directly bitcasts iSrc to iLegal
      m_builder->SetInsertPoint(&I);
      Value *newBitcast = m_builder->CreateBitCast(prevInst->getOperand(0), I.getType());
      I.replaceAllUsesWith(newBitcast);
      I.eraseFromParent();
      Changed = true;
    }
    // We may be able to remove the first bitcast
    if (prevInst->use_empty()) {
      prevInst->eraseFromParent();
      Changed = true;
    }
    break;
  }
  case Instruction::ZExt: {
    Type *srcType = prevInst->getOperand(0)->getType();
    Type *midType = prevInst->getType();
    Type *dstType = I.getType();
    if (isLegalInteger(srcType->getScalarSizeInBits()) && !isLegalInteger(midType->getScalarSizeInBits()) &&
        isLegalInteger(dstType->getScalarSizeInBits())) {
      m_builder->SetInsertPoint(&I);

      IGC_ASSERT_MESSAGE(midType->getScalarSizeInBits() % 8 == 0, "Unexpected type");
      int interimTypeBitWidth = DL->getLargestLegalIntTypeSizeInBits();
      for (; interimTypeBitWidth >= 8; interimTypeBitWidth /= 2) {
        if (srcType->getScalarSizeInBits() % interimTypeBitWidth == 0 &&
            midType->getScalarSizeInBits() % interimTypeBitWidth == 0)
          break;
      }
      Value *newInVecValue = prevInst->getOperand(0);
      if (srcType->getScalarSizeInBits() != interimTypeBitWidth) {
        Type *newInVecType = IGCLLVM::FixedVectorType::get(
            Type::getIntNTy(I.getContext(), interimTypeBitWidth),
            static_cast<unsigned>(srcType->getPrimitiveSizeInBits() / interimTypeBitWidth));
        newInVecValue = m_builder->CreateBitCast(newInVecValue, newInVecType);
      }
      Value *newExtVec = UndefValue::get(IGCLLVM::FixedVectorType::get(
          Type::getIntNTy(I.getContext(), interimTypeBitWidth),
          static_cast<unsigned>(dstType->getPrimitiveSizeInBits() / interimTypeBitWidth)));
      unsigned numElements =
          srcType->isVectorTy() ? (unsigned)cast<IGCLLVM::FixedVectorType>(srcType)->getNumElements() : 1;
      unsigned newInQuotient = srcType->getScalarSizeInBits() / interimTypeBitWidth;
      unsigned extQuotient =
          static_cast<unsigned>(dstType->getPrimitiveSizeInBits() / numElements / interimTypeBitWidth);
      auto zero = ConstantInt::get(IntegerType::get(I.getContext(), interimTypeBitWidth), 0, false);
      for (unsigned i = 0; i < numElements; i++) {
        for (unsigned k = 0; k < newInQuotient; k++) {
          Value *extractedVal =
              newInVecValue->getType()->isVectorTy()
                  ? m_builder->CreateExtractElement(newInVecValue, m_builder->getInt32(newInQuotient * i + k))
                  : newInVecValue;
          newExtVec = m_builder->CreateInsertElement(newExtVec, extractedVal, m_builder->getInt32(extQuotient * i + k));
        }
        for (unsigned k = newInQuotient; k < extQuotient; k++) {
          newExtVec = m_builder->CreateInsertElement(newExtVec, zero, m_builder->getInt32(extQuotient * i + k));
        }
      }
      if (dstType->getScalarSizeInBits() != newExtVec->getType()->getScalarSizeInBits()) {
        newExtVec = m_builder->CreateBitCast(newExtVec, dstType);
      }
      I.replaceAllUsesWith(newExtVec);
      I.eraseFromParent();
      if (prevInst->use_empty()) {
        prevInst->eraseFromParent();
      }
      Changed = true;
    } else {
      IGC_ASSERT_MESSAGE(isLegalInteger(midType->getScalarSizeInBits()), "Unexpected illegal type width");
    }
    break;
  }
  case Instruction::InsertElement: {
    if (isLegalInteger(I.getOperand(0)->getType()->getScalarSizeInBits()))
      return;

    // Pattern:
    //   %1 = insertelement <8 x i1> undef, i1 %a, i32 0
    //   %2 = insertelement <8 x i1> %1, i1 %b, i32 1
    //   %3 = insertelement <8 x i1> %2, i1 false, i32 2
    //   %4 = insertelement <8 x i1> %3, i1 false, i32 3
    //   %5 = insertelement <8 x i1> %4, i1 false, i32 4
    //   %6 = insertelement <8 x i1> %5, i1 false, i32 5
    //   %7 = insertelement <8 x i1> %6, i1 false, i32 6
    //   %8 = insertelement <8 x i1> %7, i1 false, i32 7
    //   %9 = bitcast <8 x i1> %8 to i8
    //
    // Translate to:
    //   %1 = select i1 %a, i8 1, i8 0
    //   %2 = select i1 %b, i8 2, i8 0
    //   %3 = or i8 %1, %2
    IGC_ASSERT_MESSAGE(I.getOperand(0)->getType()->getScalarSizeInBits() == 1, "Unexpected illegal type width");

    Value *result = nullptr;

    // Collect all insert elements.
    SmallVector<InsertElementInst *, 8> inserts;
    Value *prevValue = prevInst;

    while (!isa<UndefValue>(prevValue)) {
      if (InsertElementInst *insert = dyn_cast<InsertElementInst>(prevValue)) {
        inserts.push_back(insert);
        prevValue = insert->getOperand(0);
      } else {
        if (!lowerBoolVectorToIntBitCast(I))
          IGC_ASSERT_MESSAGE(0, "Unsupported i1 bitcast pattern");
        return;
      }
    }

    // Build initial value from constant elements.
    unsigned initialVal = 0;
    for (auto it = inserts.begin(); it != inserts.end(); ++it) {
      if (ConstantInt *c = dyn_cast<ConstantInt>((*it)->getOperand(1))) {
        if (c->getZExtValue())
          initialVal |= 1 << cast<ConstantInt>((*it)->getOperand(2))->getZExtValue();
      }
    }
    if (initialVal)
      result = ConstantInt::get(I.getType(), initialVal, false);

    // Build final value from non-constant elements.
    for (auto it = inserts.rbegin(); it != inserts.rend(); ++it) {
      if (isa<ConstantInt>((*it)->getOperand(1)))
        continue;

      uint64_t index = cast<ConstantInt>((*it)->getOperand(2))->getZExtValue();
      Value *val = m_builder->CreateSelect((*it)->getOperand(1), ConstantInt::get(I.getType(), 1LL << index, false),
                                           ConstantInt::get(I.getType(), 0, false));

      result = result ? m_builder->CreateOr(result, val) : val;
    }

    if (!result)
      result = ConstantInt::get(I.getType(), 0, false);

    I.replaceAllUsesWith(result);
    I.eraseFromParent();
    for (auto it = inserts.begin(); it != inserts.end(); ++it)
      if ((*it)->use_empty())
        (*it)->eraseFromParent();
    Changed = true;

    break;
  }
  default:
    if (lowerBoolVectorToIntBitCast(I))
      break;
    IGC_ASSERT_MESSAGE(isLegalInteger(I.getOperand(0)->getType()->getScalarSizeInBits()),
                       "Unexpected illegal type width");
    break;
  }
}

// Codegen can't emit a bool-vector-to-int bitcast, so pack each lane's bit through a select instead.
bool PeepholeTypeLegalizer::lowerBoolVectorToIntBitCast(Instruction &I) {
  auto *SrcType = dyn_cast<IGCLLVM::FixedVectorType>(I.getOperand(0)->getType());
  auto *DstType = dyn_cast<IntegerType>(I.getType());
  if (!SrcType || !DstType || !SrcType->getElementType()->isIntegerTy(1) || !isLegalInteger(DstType->getBitWidth()))
    return false;

  unsigned NumElements = (unsigned)SrcType->getNumElements();
  SmallVector<Constant *, 64> LaneBits;
  for (unsigned Idx = 0; Idx < NumElements; ++Idx)
    LaneBits.push_back(ConstantInt::get(DstType, APInt::getOneBitSet(DstType->getBitWidth(), Idx)));

  m_builder->SetInsertPoint(&I);
  Value *Bits = m_builder->CreateSelect(I.getOperand(0), ConstantVector::get(LaneBits),
                                        Constant::getNullValue(IGCLLVM::FixedVectorType::get(DstType, NumElements)));
  Value *Result = m_builder->CreateExtractElement(Bits, m_builder->getInt32(0));
  for (unsigned Idx = 1; Idx < NumElements; ++Idx)
    Result = m_builder->CreateOr(Result, m_builder->CreateExtractElement(Bits, m_builder->getInt32(Idx)));

  I.replaceAllUsesWith(Result);
  I.eraseFromParent();
  Changed = true;
  return true;
}

void PeepholeTypeLegalizer::cleanupBitCastTruncInst(Instruction &I) {

  BitCastInst *bitCastInst = dyn_cast<BitCastInst>(I.getOperand(0));
  if (!bitCastInst)
    return;

  if (isLegalInteger(bitCastInst->getOperand(0)->getType()->getScalarSizeInBits()) &&
      !isLegalInteger(bitCastInst->getType()->getScalarSizeInBits()) &&
      isLegalInteger(I.getType()->getScalarSizeInBits())) {
    /*
        Example:
        %2 = bitcast <3 x i32> %0 to <2 x i48>
        %3 = trunc <2 x i48> %2 to <2 x i16>
        =>
        %2 = bitcast <3 x i32> %0 to <6 x i16>
        %3 = extractelement <6 x i16> %2, i32 0
        %4 = insertelement <2 x i16> undef, i16 %3, i32 0
        %5 = extractelement <6 x i16> %2, i32 3
        %6 = insertelement <2 x i16> %4, i16 %5, i32 1
    */

    m_builder->SetInsertPoint(&I);

    Type *srcType = bitCastInst->getOperand(0)->getType();
    Type *midType = bitCastInst->getType();
    Type *dstType = I.getType();

    IGC_ASSERT_MESSAGE(midType->getScalarSizeInBits() % 8 == 0, "Unexpected type");
    int interimTypeBitWidth = DL->getLargestLegalIntTypeSizeInBits();
    for (; interimTypeBitWidth >= 8; interimTypeBitWidth /= 2) {
      if (midType->getScalarSizeInBits() % interimTypeBitWidth == 0 &&
          dstType->getScalarSizeInBits() % interimTypeBitWidth == 0)
        break;
    }
    Value *newInVecValue = bitCastInst->getOperand(0);
    if (srcType->getScalarSizeInBits() != interimTypeBitWidth) {
      Type *newInVecType =
          IGCLLVM::FixedVectorType::get(Type::getIntNTy(I.getContext(), interimTypeBitWidth),
                                        static_cast<unsigned>(midType->getPrimitiveSizeInBits() / interimTypeBitWidth));
      newInVecValue = m_builder->CreateBitCast(newInVecValue, newInVecType);
    }
    Value *newTruncVec = UndefValue::get(
        IGCLLVM::FixedVectorType::get(Type::getIntNTy(I.getContext(), interimTypeBitWidth),
                                      static_cast<unsigned>(dstType->getPrimitiveSizeInBits() / interimTypeBitWidth)));
    unsigned numElements =
        dstType->isVectorTy() ? (unsigned)cast<IGCLLVM::FixedVectorType>(dstType)->getNumElements() : 1;
    unsigned newInQuotient = midType->getScalarSizeInBits() / interimTypeBitWidth;
    unsigned truncQuotient =
        static_cast<unsigned>(dstType->getPrimitiveSizeInBits() / numElements / interimTypeBitWidth);
    for (unsigned i = 0; i < numElements; i++) {
      for (unsigned k = 0; k < truncQuotient; k++) {
        Value *extractedVal =
            m_builder->CreateExtractElement(newInVecValue, m_builder->getInt32(newInQuotient * i + k));
        newTruncVec =
            m_builder->CreateInsertElement(newTruncVec, extractedVal, m_builder->getInt32(truncQuotient * i + k));
      }
    }
    if (dstType->getScalarSizeInBits() != newTruncVec->getType()->getScalarSizeInBits()) {
      newTruncVec = m_builder->CreateBitCast(newTruncVec, dstType);
    }
    I.replaceAllUsesWith(newTruncVec);
    I.eraseFromParent();
    if (bitCastInst->use_empty()) {
      bitCastInst->eraseFromParent();
    }
    Changed = true;
  }
}
