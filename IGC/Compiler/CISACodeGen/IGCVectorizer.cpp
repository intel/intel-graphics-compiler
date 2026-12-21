/*========================== begin_copyright_notice ============================

Copyright (C) 2024 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#include "IGCVectorizer.h"
#include "Compiler/CISACodeGen/helper.h"
#include "llvmWrapper/IR/DerivedTypes.h"
#if LLVM_VERSION_MAJOR >= 22
#include <queue>
#endif
#include <algorithm>
#include "llvmWrapper/IR/Instructions.h"
#include "llvmWrapper/IR/Intrinsics.h"
#include "llvmWrapper/Transforms/Utils/Local.h"
#include "common/LLVMWarningsPush.hpp"
#include <llvm/Support/Regex.h>
#include <llvm/Transforms/Utils/Local.h>
#include "common/LLVMWarningsPop.hpp"
//
// IGCVectorizer pass currently looks for insert elements instructions
// that are going inside LSC2DBlockWrite & sub_group_dpas
// intrinsics and vectorizes phi nodes and eliminates
// unnecessary insert/extract element operations
//
// BEFORE:
// %phi_a = phi %extr_a
// %phi_b = phi %extr_b
// %dpas_vec = insert element %phi_a
// %dpas_vec = insert element %phi_b
// %dpas_res = dpas (%dpas_vec ...)
// %extr_a = extract element %dpas_res
// %extr_b = extrat elelment %dpas_res
// end of BB
//
// %a = phi %extr_a
// %b = phi %extr_b
// %vec = insert element %a
// %vec = insert element %b
// lsc_block_write (%vec ...)
// end of BB
//
// AFTER:
// %phi_vec  = phi 2xfloat %dpas_res
// %dpas_res = dpas (%phi_vec ...)
// end of BB
//
// %phi_vec_2 = phi 2xfloat %dpas_res
// lsc_block_write (%phi_vec_2 ...)
// end of BB
//
// we vectorize PHI & scatter/gather pairs to eliminate scalar path between
// inherently vector intrinsics
//
// the backbone of the optimization is a vector_slice_tree (VectorSliceChain):
// each slice is a vector with index matching position of a scalar value
// inside the final vector:
// using strict ordering we can check that data inside final vector matches
// the data of the original vector element
//
//  example 4 elements for compactness:
//  [ 0       1       2        3     ]
//  [ tmp104  tmp105  tmp106  tmp107 ]
//  [ tmp90   tmp91   tmp92   tmp93  ]
//  [ tmp114  tmp115  tmp116  tmp117 ]
//
// Slice:
// -->   %tmp104 = insertelement <8 x float> zeroinitializer, float %tmp90, i64 0
// -->   %tmp105 = insertelement <8 x float> %tmp104, float %tmp91, i64 1
// -->   %tmp106 = insertelement <8 x float> %tmp105, float %tmp92, i64 2
// -->   %tmp107 = insertelement <8 x float> %tmp106, float %tmp93, i64 3
// Slice:
// -->   %tmp90 = phi float [ 0.000000e+00, %bb60 ], [ %tmp114, %bb88 ]
// -->   %tmp91 = phi float [ 0.000000e+00, %bb60 ], [ %tmp115, %bb88 ]
// -->   %tmp92 = phi float [ 0.000000e+00, %bb60 ], [ %tmp116, %bb88 ]
// -->   %tmp93 = phi float [ 0.000000e+00, %bb60 ], [ %tmp117, %bb88 ]
// Slice:
// -->   %tmp114 = extractelement <8 x float> %tmp113, i64 0
// -->   %tmp115 = extractelement <8 x float> %tmp113, i64 1
// -->   %tmp116 = extractelement <8 x float> %tmp113, i64 2
// -->   %tmp117 = extractelement <8 x float> %tmp113, i64 3
//
// to better make sense what is happening please
// to check the logs: IGC_DumpToCustomDir=Dump IGC_VectorizerLog=1

char IGCVectorizer::ID = 0;

#define PASS_FLAG2 "igc-vectorizer"
#define PASS_DESCRIPTION2 "Vectorizes scalar path around igc vector intrinsics like dpas"
#define PASS_CFG_ONLY2 false
#define PASS_ANALYSIS2 false
IGC_INITIALIZE_PASS_BEGIN(IGCVectorizer, PASS_FLAG2, PASS_DESCRIPTION2, PASS_CFG_ONLY2, PASS_ANALYSIS2)
IGC_INITIALIZE_PASS_DEPENDENCY(CodeGenContextWrapper)
IGC_INITIALIZE_PASS_END(IGCVectorizer, PASS_FLAG2, PASS_DESCRIPTION2, PASS_CFG_ONLY2, PASS_ANALYSIS2)

#define DEBUG IGC_IS_FLAG_ENABLED(VectorizerLog)
#define PRINT_LOG(Str)                                                                                                 \
  if (DEBUG) {                                                                                                         \
    OutputLogStream << Str;                                                                                            \
    writeLog();                                                                                                        \
  }
#define PRINT_LOG_NL(Str)                                                                                              \
  if (DEBUG) {                                                                                                         \
    OutputLogStream << Str << "\n";                                                                                    \
    writeLog();                                                                                                        \
  }
#define PRINT_INST(I)                                                                                                  \
  if (DEBUG) {                                                                                                         \
    if (I) {                                                                                                           \
      I->print(OutputLogStream, false);                                                                                \
    } else {                                                                                                           \
      PRINT_LOG("NULL");                                                                                               \
    }                                                                                                                  \
  }
#define PRINT_INST_NL(I)                                                                                               \
  if (DEBUG) {                                                                                                         \
    if (I) {                                                                                                           \
      I->print(OutputLogStream, false);                                                                                \
    } else {                                                                                                           \
      PRINT_LOG("NULL");                                                                                               \
    }                                                                                                                  \
    OutputLogStream << "\n";                                                                                           \
  }
#define PRINT_LOG_INST_NL(Str, I)                                                                                      \
  PRINT_LOG(Str);                                                                                                      \
  PRINT_INST_NL(I);
#define PRINT_DECL_NL(I)                                                                                               \
  if (DEBUG) {                                                                                                         \
    if (I) {                                                                                                           \
      I->print(OutputLogStream);                                                                                       \
    } else {                                                                                                           \
      PRINT_LOG("NULL");                                                                                               \
    }                                                                                                                  \
    OutputLogStream << "\n";                                                                                           \
  }
#define PRINT_DS(Str, DS)                                                                                              \
  if (DEBUG) {                                                                                                         \
    for (auto DS_EL : DS) {                                                                                            \
      PRINT_LOG(Str);                                                                                                  \
      PRINT_INST_NL(DS_EL);                                                                                            \
    }                                                                                                                  \
  }

IGCVectorizer::IGCVectorizer() : FunctionPass(ID) { initializeIGCVectorizerPass(*PassRegistry::getPassRegistry()); };

void IGCVectorizerCommon::writeLog() {

  if (IGC_IS_FLAG_ENABLED(VectorizerLog) && IGC_IS_FLAG_DISABLED(VectorizerLogToErr) && OutputLogFile->is_open())
    *OutputLogFile << OutputLogStream.str();

  if (IGC_IS_FLAG_ENABLED(VectorizerLog) && IGC_IS_FLAG_ENABLED(VectorizerLogToErr))
    llvm::errs() << OutputLogStream.str();

  OutputLogStream.str().clear();
}

void IGCVectorizerCommon::initializeLogFile(Function &F, const string &FileName) {
  if (!IGC_IS_FLAG_ENABLED(VectorizerLog))
    return;

  string FName = F.getName().str();

  if (FName.size() > 128)
    FName.resize(128);

  std::stringstream ss;
  ss << FName << "_" << FileName;
  auto Name = Debug::DumpName(IGC::Debug::GetShaderOutputName())
                  .Hash(CGCtx->hash)
                  .Type(CGCtx->type)
                  .Retry(CGCtx->m_retryManager->GetRetryId())
                  .Pass(ss.str().c_str())
                  .Extension("ll");

  OutputLogFile = std::make_unique<std::ofstream>(Name.str());
}

static unsigned int getConstantValueAsInt(Value *I) {
  ConstantInt *Value = dyn_cast<ConstantInt>(I);
  if (!Value)
    return -1;
  unsigned int Result = Value->getSExtValue();
  return Result;
}

static unsigned int getVectorSize(Value *I) {
  IGCLLVM::FixedVectorType *VecType = llvm::dyn_cast<IGCLLVM::FixedVectorType>(I->getType());
  IGC_ASSERT_MESSAGE(VecType, "IGCVectorizer: Trying to get vector size from value that is not VecType");
  unsigned int NumElements = VecType->getNumElements();
  return NumElements;
}

bool isFloatTyped(Instruction *I) {

  const auto *fixedVecType = llvm::dyn_cast<llvm::FixedVectorType>(I->getType());
  if (fixedVecType) {
    if (fixedVecType->getElementType()->isFloatTy())
      return true;
  }

  return I->getType()->isFloatTy();
}

// due to our emitter, currently we only process float fdiv's
bool isFDivSafe(Instruction *I) {
  if (!IGC_GET_FLAG_VALUE(VectorizerAllowFDIV))
    return false;
  auto *Binary = llvm::dyn_cast<BinaryOperator>(I);
  if (!Binary)
    return false;

  auto OpCode = Binary->getOpcode();
  if (!(OpCode == Instruction::FDiv && isFloatTyped(I)))
    return false;

  return true;
}

bool isBinarySafe(Instruction *I) {

  bool Result = false;
  auto *Binary = llvm::dyn_cast<BinaryOperator>(I);
  if (!Binary)
    return Result;

  auto OpCode = Binary->getOpcode();
  Result |= (OpCode == Instruction::FMul && IGC_GET_FLAG_VALUE(VectorizerAllowFMUL));
  Result |= (OpCode == Instruction::FAdd && IGC_GET_FLAG_VALUE(VectorizerAllowFADD));
  Result |= (OpCode == Instruction::FSub && IGC_GET_FLAG_VALUE(VectorizerAllowFSUB));
  Result |= (OpCode == Instruction::Mul && IGC_GET_FLAG_VALUE(VectorizerAllowMUL));
  Result |= (OpCode == Instruction::Add && IGC_GET_FLAG_VALUE(VectorizerAllowADD));
  Result |= (OpCode == Instruction::Sub && IGC_GET_FLAG_VALUE(VectorizerAllowSUB));
  Result |= isFDivSafe(I);
  return Result;
}

bool isPHISafe(Instruction *I) {
  auto *PHI = llvm::dyn_cast<PHINode>(I);
  if (PHI && PHI->getNumIncomingValues() == 2)
    return true;
  return false;
}

bool isAllowedType(Instruction *I) {
  return isFloatTyped(I) || (IGC_GET_FLAG_VALUE(VectorizerAllowI32) && I->getType()->isIntegerTy(32));
}

bool isIntrinsicSafe(Instruction *I) {
  bool Result = false;
  IntrinsicInst *IntrinsicI = llvm::dyn_cast<IntrinsicInst>(I);
  if (!IntrinsicI)
    return Result;

  if (!isFloatTyped(IntrinsicI))
    return Result;

  auto IntrinsicID = IntrinsicI->getIntrinsicID();
  Result |= (IntrinsicID == llvm::Intrinsic::exp2 && IGC_GET_FLAG_VALUE(VectorizerAllowEXP2));
  Result |= (IntrinsicID == llvm::Intrinsic::maxnum && IGC_GET_FLAG_VALUE(VectorizerAllowMAXNUM));
  return Result;
}

bool isGenIntrinsicSafe(Instruction *I) {
  auto *IntrinsicI = llvm::dyn_cast<GenIntrinsicInst>(I);
  if (!IntrinsicI)
    return false;

  auto GenIntrinsicID = IntrinsicI->getIntrinsicID();
  bool Result = (GenIntrinsicID == llvm::GenISAIntrinsic::GenISA_WaveAll) && IGC_GET_FLAG_VALUE(VectorizerAllowWAVEALL);
  Result |= (GenIntrinsicID == llvm::GenISAIntrinsic::GenISA_WaveInterleave) &&
            IGC_GET_FLAG_VALUE(VectorizerAllowWAVEINTERLEAVE);
  Result |= (GenIntrinsicID == llvm::GenISAIntrinsic::GenISA_WaveClustered) &&
            IGC_GET_FLAG_VALUE(VectorizerAllowWAVECLUSTERED);
  Result |= (GenIntrinsicID == llvm::GenISAIntrinsic::GenISA_WaveBroadcast) &&
            IGC_GET_FLAG_VALUE(VectorizerAllowWAVEBROADCAST);
  Result |= (GenIntrinsicID == llvm::GenISAIntrinsic::GenISA_WaveShuffleIndex) &&
            IGC_GET_FLAG_VALUE(VectorizerAllowWAVEBROADCAST);
  return Result;
}

bool isAllowedStub(Instruction *I) {
  bool Result = false;
  Result |= isGenIntrinsicSafe(I);
  return Result;
}

bool IGCVectorizer::isSafeToVectorizeSIMD32(Instruction *I) {
  if (!IGC_IS_FLAG_ENABLED(VectorizerAllowSIMD32)) {
    bool IsExtract = llvm::isa<ExtractElementInst>(I);
    bool IsInsert = llvm::isa<InsertElementInst>(I) && llvm::isa<ConstantInt>(I->getOperand(2));
    return isPHISafe(I) || IsExtract || IsInsert;
  }
  if (isAllowedStub(I) || llvm::isa<BitCastInst>(I))
    return false;
  return isSafeToVectorizeSIMD16(I);
}

bool IGCVectorizer::isSafeToVectorizeSIMD16(Instruction *I) {

  bool IsExtract = llvm::isa<ExtractElementInst>(I);
  // only insert elements with a constant index are supported, a variable
  // index has no constant lane to map into the generated vector
  bool IsInsert = llvm::isa<InsertElementInst>(I) && llvm::isa<ConstantInt>(I->getOperand(2));
  bool IsFpTrunc = llvm::isa<FPTruncInst>(I) && IGC_GET_FLAG_VALUE(VectorizerAllowFPTRUNC);
  bool IsCmp = llvm::isa<CmpInst>(I) && IGC_GET_FLAG_VALUE(VectorizerAllowCMP);
  bool IsSelect = llvm::isa<SelectInst>(I) && IGC_GET_FLAG_VALUE(VectorizerAllowSelect);
  // bitcast but not vector typed
  bool IsBitcast = llvm::isa<BitCastInst>(I) && !I->getType()->isVectorTy() &&
                   !I->getOperand(0)->getType()->isVectorTy() && IGC_GET_FLAG_VALUE(VectorizerAllowBITCAST);

  // the only typed instructions we add to slices => Insert elements
  bool IsVectorTyped = I->getType()->isVectorTy();
  bool IsAllowedType = isAllowedType(I);

  bool Result = isPHISafe(I) || IsExtract || IsSelect || isBinarySafe(I) || isIntrinsicSafe(I) || isAllowedStub(I);

  // all allowed instructions that are float typed and not vectors
  Result = (Result && IsAllowedType && !IsVectorTyped);
  // always allowed
  Result |= IsFpTrunc;

  Result |= IsBitcast;
  // allways allowed
  Result |= IsCmp;
  // only Float insert elements are allowed
  Result |= IsInsert;
  return Result;
}

bool IGCVectorizer::isSafeToVectorize(Instruction *I) {

  if (SIMDSize == 16)
    return isSafeToVectorizeSIMD16(I);
  else if (SIMDSize == 32)
    return isSafeToVectorizeSIMD32(I);
  else
    IGC_ASSERT_EXIT_MESSAGE(0, "not supported simd");
  return false;
}

bool IGCVectorizer::handleStub(VecArr &Slice) {
  PRINT_LOG("stub vectorization: ");
  PRINT_INST_NL(Slice.front());
  if (isAllowedStub(Slice.front()))
    return true;
  return false;
}

bool IGCVectorizer::handlePHI(VecArr &Slice) {
  PHINode *ScalarPhi = static_cast<PHINode *>(Slice[0]);

  if (!checkPHI(ScalarPhi, Slice))
    return false;

  Value *PrevVectorization = nullptr;
  if (checkPrevVectorization(Slice, PrevVectorization))
    return true;

  VecVal Operands;
  for (auto &BB : ScalarPhi->blocks()) {

    std::vector<Constant *> Elements;
    VecArr ForVector;
    bool IsConstOperand = true;
    bool IsInstOperand = true;
    bool IsVectorized = true;
    for (auto &El : Slice) {

      PHINode *Phi = static_cast<PHINode *>(El);
      Value *Val = Phi->getIncomingValueForBlock(BB);
      Value *ValCmp = ScalarPhi->getIncomingValueForBlock(BB);

      PRINT_INST(Val);
      PRINT_LOG("  &  ");
      PRINT_INST_NL(ValCmp);

      Constant *Const = llvm::dyn_cast<Constant>(Val);
      Constant *ConstCmp = llvm::dyn_cast<Constant>(ValCmp);
      IsConstOperand &= Const && ConstCmp;
      if (IsConstOperand) {
        Elements.push_back(Const);
      }

      Instruction *Inst = llvm::dyn_cast<Instruction>(Val);
      Instruction *InstCmp = llvm::dyn_cast<Instruction>(ValCmp);
      IsInstOperand &= Inst && InstCmp;
      if (IsInstOperand) {
        ForVector.push_back(Inst);
        IsVectorized &= ScalarToVector.count(Inst) && ScalarToVector.count(InstCmp) &&
                        (ScalarToVector[Inst] == ScalarToVector[InstCmp]);
      } else {
        IsVectorized = false;
      }
    }

    if (IsVectorized) {
      VecVal IncomingValues(ForVector.begin(), ForVector.end());
      IsVectorized = checkVectorMatchesSlice(IncomingValues, ScalarToVector[ScalarPhi->getIncomingValueForBlock(BB)]);
    }

    if (IsConstOperand) {
      PRINT_LOG_NL("ConstOperand");
      auto ConstVec = ConstantVector::get(Elements);
      Operands.push_back(ConstVec);
    } else if (IsVectorized) {
      PRINT_LOG_NL("Vectorized: ");
      auto Vectorized = ScalarToVector[ScalarPhi->getIncomingValueForBlock(BB)];
      PRINT_INST_NL(Vectorized);
      Operands.push_back(Vectorized);
    } else if (IsInstOperand) {
      PRINT_LOG_NL("Created Vector: ");
      VecArr EmptySet;
      Instruction *InsertPoint = getInsertPointForVector(ForVector, EmptySet);
      if (!InsertPoint)
        return false;
      auto CreatedVec = createVector(ForVector, InsertPoint);
      PRINT_INST_NL(CreatedVec);
      Operands.push_back(CreatedVec);
    } else {
      PRINT_LOG_NL("Couldn't create operand array");
      return false;
    }
  }

  llvm::VectorType *PhiVectorType = llvm::FixedVectorType::get(ScalarPhi->getType(), Slice.size());
  PHINode *Phi = PHINode::Create(PhiVectorType, 2);
  Phi->setName("vectorized_phi");

  for (unsigned int i = 0; i < Operands.size(); ++i) {
    auto BB = ScalarPhi->getIncomingBlock(i);
    Phi->addIncoming(Operands[i], BB);
  }

  IGCLLVM::insertBefore(Phi, ScalarPhi);
  Phi->setDebugLoc(ScalarPhi->getDebugLoc());
  CreatedVectorInstructions.push_back(Phi);

  PRINT_LOG("PHI created: ");
  PRINT_INST_NL(Phi);

  replaceSliceInstructionsWithExtract(Slice, Phi);

  remapSliceToVector(Slice, Phi, PrevVectorization);

  return true;
}

bool IGCVectorizer::handleInsertElement(VecArr &Slice) {
  Instruction *First = Slice.front();
  Instruction *Final = Slice.back();
  if (!checkInsertElement(First, Slice))
    return false;

  Value *Compare = ScalarToVector[First->getOperand(1)];
  Final->replaceAllUsesWith(Compare);

  PRINT_LOG_NL("InsertElement substituted with vectorized instruction");
  PRINT_LOG_NL("");
  return true;
}

// Arr --> instructions that needs to be inserted into the vector
// InsertPoint must be AFTER the last one
// Slice is a consumer of Arr's so vector must be ready by the FIRST ONE
Instruction *IGCVectorizer::getInsertPointForVector(VecArr &Arr, VecArr &Slice) {

  Instruction *Cmp = Arr.front();
  bool SameBB = true;
  bool OneUse = true;
  for (auto &El : Arr) {
    SameBB &= El->getParent() == Cmp->getParent();
    OneUse &= El->hasOneUse();
  }

  if (!SameBB && !OneUse)
    return nullptr;
  bool NotHandled = Slice.empty() || llvm::isa<PHINode>(Slice.front());
  Instruction *InsertPoint = nullptr;
  // if it has one use, it must be our slice
  if (!SameBB && OneUse) {
    if (NotHandled)
      return nullptr;
    InsertPoint = getMinPoint(Slice);
  } else {
    InsertPoint = IGCLLVM::getNextNonDebugInstruction(getMaxPoint(Arr));
  }

  // if insert point is PHI, shift it to the first nonPHI to be safe
  if (llvm::isa<llvm::PHINode>(InsertPoint))
    InsertPoint = IGCLLVM::getFirstNonPHI(InsertPoint->getParent());
  return InsertPoint;
}

Instruction *IGCVectorizer::getInsertPointForCreatedInstruction(VecVal &Operands, VecArr &Slice) {

  VecArr InstOperands;
  for (auto &El : Operands) {
    auto Inst = llvm::dyn_cast<Instruction>(El);
    if (!Inst)
      continue;
    if (Inst->getParent() == Slice.front()->getParent())
      InstOperands.push_back(Inst);
    PRINT_LOG("insertPointCandidate: ");
    PRINT_INST_NL(Inst);
  }

  Instruction *InsertPoint = IGCLLVM::getFirstNonPHI(Slice.front()->getParent());
  if (InstOperands.size() != 0) {
    InsertPoint = IGCLLVM::getNextNonDebugInstruction(getMaxPoint(InstOperands));
    // if insert point is PHI, shift it to the first nonPHI to be safe
    if (llvm::isa<llvm::PHINode>(InsertPoint))
      InsertPoint = IGCLLVM::getFirstNonPHI(InsertPoint->getParent());
  }

  return InsertPoint;
}

// getPositionInsideBB() renumbers the whole basic block on every call, which is
// quadratic for large blocks. When the slice lives in a single block, use the
// instruction order LLVM maintains (and invalidates on moves) instead.
static bool isInSingleBB(IGCVectorizerCommon::VecArr &Slice) {
  BasicBlock *BB = Slice.front()->getParent();
  return llvm::all_of(Slice, [BB](Instruction *I) { return I->getParent() == BB; });
}

Instruction *IGCVectorizerCommon::getMaxPoint(VecArr &Slice) {
  // The log prints each element's position, so keep the numbering path for it.
  if (!DEBUG && isInSingleBB(Slice)) {
    Instruction *MaxPoint = Slice.front();
    for (auto &El : Slice) {
      if (MaxPoint->comesBefore(El))
        MaxPoint = El;
    }
    return MaxPoint;
  }

  unsigned MaxPos = 0;
  Instruction *MaxPoint = Slice.front();
  for (auto &El : Slice) {
    unsigned NewPos = getPositionInsideBB(El);
    PRINT_LOG("pos: " << NewPos << " ");
    PRINT_INST_NL(El);
    if (NewPos > MaxPos) {
      MaxPos = NewPos;
      MaxPoint = El;
    }
  }
  return MaxPoint;
}

Instruction *IGCVectorizerCommon::getMinPoint(VecArr &Slice) {
  if (isInSingleBB(Slice)) {
    Instruction *MinPoint = Slice.front();
    for (auto &El : Slice) {
      if (El->comesBefore(MinPoint))
        MinPoint = El;
    }
    return MinPoint;
  }

  unsigned MinPos = UINT32_MAX;
  Instruction *MinPoint = Slice.front();
  for (auto &El : Slice) {
    unsigned NewPos = getPositionInsideBB(El);
    if (NewPos < MinPos) {
      MinPos = NewPos;
      MinPoint = El;
    }
  }
  return MinPoint;
}

InsertElementInst *IGCVectorizer::createVector(VecArr &Slice, Instruction *InsertPoint, bool Register) {
  InsertElementInst *CreatedInsert = nullptr;
  llvm::Type *elementType = Slice[0]->getType();
  if (elementType->isVectorTy())
    return nullptr;

  llvm::VectorType *vectorType = llvm::FixedVectorType::get(elementType, Slice.size());
  llvm::Value *UndefVector = llvm::UndefValue::get(vectorType);

  for (size_t i = 0; i < Slice.size(); i++) {
    llvm::Value *index = llvm::ConstantInt::get(llvm::Type::getInt32Ty(M->getContext()), i);
    // we start insert element with under value
    if (CreatedInsert)
      CreatedInsert = InsertElementInst::Create(CreatedInsert, Slice[i], index);
    else
      CreatedInsert = InsertElementInst::Create(UndefVector, Slice[i], index);
    CreatedInsert->setName("vector");
    CreatedInsert->setDebugLoc(Slice[i]->getDebugLoc());
    IGCLLVM::insertBefore(CreatedInsert, InsertPoint);
    CreatedVectorInstructions.push_back(CreatedInsert);
  }

  if (!Register)
    return CreatedInsert;

  for (auto &El : Slice)
    ScalarToVector[El] = CreatedInsert;
  return CreatedInsert;
}

Instruction *IGCVectorizerCommon::createSplat(Value *Scalar, unsigned Width, Instruction *InsertPoint) {
  llvm::Type *VectorType = llvm::FixedVectorType::get(Scalar->getType(), Width);
  llvm::Type *OverloadedType[] = {VectorType, Scalar->getType()};
  auto *Decl = GenISAIntrinsic::getDeclaration(M, GenISAIntrinsic::GenISA_Splat, OverloadedType);
  auto *CreatedInst = llvm::CallInst::Create(Decl, {Scalar});
  CreatedInst->setName("vector_splat");
  CreatedInst->setDebugLoc(InsertPoint->getDebugLoc());
  IGCLLVM::insertBefore(CreatedInst, InsertPoint);
  return CreatedInst;
}

void IGCVectorizer::replaceSliceInstructionsWithExtract(VecArr &Slice, Instruction *CreatedInst, bool Register,
                                                        ReplaceCondition RepCond) {
  PRINT_LOG_INST_NL("Extracted from: ", CreatedInst);

  Instruction *InsertPoint = (llvm::isa<PHINode>(CreatedInst)) ? IGCLLVM::getFirstNonPHI(CreatedInst->getParent())
                                                               : IGCLLVM::getNextNonDebugInstruction(CreatedInst);

  for (size_t i = 0; i < Slice.size(); i++) {

    llvm::Value *index = llvm::ConstantInt::get(llvm::Type::getInt32Ty(M->getContext()), i);

    auto CreatedExtract = ExtractElementInst::Create(CreatedInst, index);

    CreatedExtract->setName("vector_extract");
    CreatedExtract->setDebugLoc(Slice[i]->getDebugLoc());
    IGCLLVM::insertBefore(CreatedExtract, InsertPoint);
    CreatedVectorInstructions.push_back(CreatedExtract);

    PRINT_INST_NL(CreatedExtract);

    if (WI->isUniform(Slice[i]) || UniformExtracts.count(Slice[i]))
      UniformExtracts.insert(CreatedExtract);

    if (RepCond)
      Slice[i]->replaceUsesWithIf(CreatedExtract, RepCond);
    else
      Slice[i]->replaceAllUsesWith(CreatedExtract);

    // we don't register if we create a virtual node
    if (Register)
      ScalarToVector[CreatedExtract] = CreatedInst;
  }
}

void IGCVectorizer::remapSliceToVector(VecArr &Slice, Value *Vectorized, Value *PrevVectorization) {
  for (auto &el : Slice) {
    if (ScalarToVector.count(el)) {
      PRINT_LOG_NL("Vectorized version already present");
      PRINT_INST(el);
      PRINT_LOG(" --> ");
      PRINT_INST_NL(ScalarToVector[el]);
    }
    ScalarToVector[el] = Vectorized;
  }

  if (PrevVectorization) {
    PRINT_LOG_NL("Replaced with proper vector version");
    PrevVectorization->replaceAllUsesWith(Vectorized);
  }
}

bool IGCVectorizer::handleBinaryInstruction(VecArr &Slice) {

  Value *PrevVectorization = nullptr;
  Instruction *First = Slice.front();
  if (checkPrevVectorization(Slice, PrevVectorization))
    return true;

  VecVal Operands;
  if (!collectOperandsForVectorization(0, First->getNumOperands(), First, Slice, Operands))
    return false;

  PRINT_DS("Operands: ", Operands);
  Instruction *InsertPoint = getInsertPointForCreatedInstruction(Operands, Slice);

  auto BinaryOpcode = llvm::cast<BinaryOperator>(First)->getOpcode();

  auto *CreatedInst = BinaryOperator::CreateWithCopiedFlags(BinaryOpcode, Operands[0], Operands[1], First);
  // use the most restrictive version
  for (auto *I : Slice)
    CreatedInst->andIRFlags(I);
  CreatedInst->setName("vectorized_binary");
  CreatedInst->setDebugLoc(First->getDebugLoc());
  IGCLLVM::insertBefore(CreatedInst, InsertPoint);
  CreatedVectorInstructions.push_back(CreatedInst);

  PRINT_LOG("Binary instruction created: ");
  PRINT_INST_NL(CreatedInst);

  replaceSliceInstructionsWithExtract(Slice, CreatedInst);

  remapSliceToVector(Slice, CreatedInst, PrevVectorization);

  return true;
}

bool IGCVectorizer::handleSelectInstruction(VecArr &Slice) {

  bool IsSliceUniform = true;
  for (auto El : Slice)
    IsSliceUniform &= WI->isUniform(El);

  if (!IsSliceUniform) {
    PRINT_LOG_NL("Select is stub vectorized, not uniform");
    return true;
  }

  if (!IGC_GET_FLAG_VALUE(VectorizerAllowUniformSelect))
    return true;

  Value *PrevVectorization = nullptr;
  Instruction *First = Slice.front();
  if (checkPrevVectorization(Slice, PrevVectorization))
    return true;

  auto Cmp = Slice.front()->getOperand(0);
  bool SamePredicate = true;
  for (auto &El : Slice) {
    Value *Val = El->getOperand(0);
    PRINT_INST(El);
    PRINT_LOG(" --> ");
    PRINT_INST_NL(Val);
    SamePredicate &= Val == Cmp;
  }

  VecVal Operands;
  if (!collectOperandsForVectorization(0, First->getNumOperands(), First, Slice, Operands))
    return false;

  if (SamePredicate) {
    PRINT_LOG("Same Predicate! \n");
    if (IGC_IS_FLAG_ENABLED(VectorizerAllowSamePredSelect)) {
      // our emitter can't properly process arbitrary masks
      // represented by vector of booleans
      // it starts emitting "insert elements into <8 x i1>
      // and fails, it must either have result from CMP instructions
      // directly, or has single scalar predicate of the same type
      // fixed constant masks are not supported right now
      // so we can't give as a predicate something of the form:
      //
      // CAN'T PROCESS THIS:
      // %pred_vector0 = insertelemtnt %cmp0, 0
      // %pred_vector1 = insertelemtnt %cmp1, 1
      // %pred_vector2 = insertelemtnt %cmp2, 2
      // ...
      // %pred_vector7 = insertelemtnt %cmp7, 7
      // select <8 x i1> %pred_vector7, <8 x float> ...
      //
      // but if the pattern is as follows
      // %pred_vector0 = insertelemtnt %cmp0, 0
      // %pred_vector1 = insertelemtnt %cmp0, 1
      // ....
      // %pred_vector7 = insertelemtnt %cmp0, 7
      //
      // it's possible to substitute with
      // select i1 %cmp0, <8 x float> ....
      //
      // it will work, still don't want to enable this by default
      // increases test surface.
      // for example another example check: vectorizer-select-one-bool.ll
      Operands[0] = Cmp;
    } else
      return false;
  }

  bool IsScalar = !Operands[0]->getType()->isVectorTy();
  CmpInst *VecCmp = llvm::dyn_cast<CmpInst>(Operands[0]);
  // we support select vectorization only if we use same predicate (allowed under flag)
  // or predicate was previously vectorized and is now vector cmp instruction
  bool Vectorize = VecCmp || (IsScalar && IGC_IS_FLAG_ENABLED(VectorizerAllowSamePredSelect));
  if (!Vectorize) {
    PRINT_LOG_NL("predicate is not generated by vector cmp or scalar instruction");
    return true;
  }

  PRINT_DS("Operands: ", Operands);
  Instruction *InsertPoint = getInsertPointForCreatedInstruction(Operands, Slice);

  auto *CreatedInst = SelectInst::Create(Operands[0], Operands[1], Operands[2]);

  CreatedInst->setName("vectorized_select");
  MDNode *Node = MDNode::get(CreatedInst->getContext(), MDString::get(CreatedInst->getContext(), "vectorized"));
  CreatedInst->setMetadata("vectorized", Node);

  CreatedInst->setDebugLoc(First->getDebugLoc());
  IGCLLVM::insertBefore(CreatedInst, InsertPoint);
  CreatedVectorInstructions.push_back(CreatedInst);

  PRINT_LOG("Select instruction created: ");
  PRINT_INST_NL(CreatedInst);

  replaceSliceInstructionsWithExtract(Slice, CreatedInst);

  remapSliceToVector(Slice, CreatedInst, PrevVectorization);

  return true;
}

bool IGCVectorizer::checkPrevVectorization(VecArr &Slice, Value *&OutPrevVectorization) {

  Instruction *First = Slice.front();
  if (!ScalarToVector.count(First))
    return false;

  auto Vectorized = ScalarToVector[First];
  if (llvm::isa<InsertElementInst>(Vectorized) && checkVectorMatchesSlice({Slice.begin(), Slice.end()}, Vectorized)) {
    PRINT_LOG_NL("Was sourced by other vector instruction, but wasn't vectorized");
    OutPrevVectorization = Vectorized;
  } else if (llvm::isa<InsertElementInst>(Vectorized)) {
    PRINT_LOG_NL("Was sourced as part of wider vector, vectorize do not remap");
  } else {
    PRINT_LOG_INST_NL("Vectorized version: ", Vectorized);
    PRINT_LOG_NL("Already was vectorized by other slice");
    return true;
  }
  return false;
}

bool IGCVectorizer::collectOperandsForVectorization(unsigned OperNumToStart, unsigned OperNumToStop, Instruction *First,
                                                    VecArr &Slice, VecVal &Operands) {

  for (unsigned int OperNum = OperNumToStart; OperNum < OperNumToStop; ++OperNum) {
    Value *Vectorized = checkOperandsToBeVectorized(First, OperNum, Slice);
    if (Vectorized)
      Operands.push_back(Vectorized);
    else {
      Value *VectorizedOperand = vectorizeSlice(Slice, OperNum);
      if (!VectorizedOperand) {
        PRINT_LOG_NL("Couldn't vectorize Slice");
        return false;
      }
      Operands.push_back(VectorizedOperand);
    }
  }
  return true;
}

bool IGCVectorizer::handleCMPInstruction(VecArr &Slice) {

  bool IsSliceUniform = true;
  for (auto El : Slice) {
    IsSliceUniform &= WI->isUniform(El);
    // we must process users as well
    // because we do not support
    // bit flag extraction from predicates
    for (auto User : El->users()) {
      bool UserIsUniform = WI->isUniform(User);
      if (!UserIsUniform) {
        PRINT_LOG("User is not uniform: ");
        PRINT_INST_NL(User);
      }
      IsSliceUniform &= UserIsUniform;
    }
  }

  if (!IsSliceUniform) {
    PRINT_LOG_NL("Select is stub vectorized, not uniform");
    return true;
  }

  if (Slice.size() > SIMDSize) {
    PRINT_LOG_NL("Select is stub vectorized, predicate is wider than supported, stub vectorized");
    return true;
  }

  if (!IGC_GET_FLAG_VALUE(VectorizerAllowUniformCMP))
    return true;

  Instruction *First = Slice.front();
  CmpInst *FC = llvm::cast<CmpInst>(First);

  // FCMP_ONE, FCMP_ORD and unordered compares other than FCMP_UNE are broken
  // down later in the pipeline and products of transformation are not supported
  // in vector form
  auto Pred = FC->getPredicate();
  if (Pred == CmpInst::FCMP_ONE || Pred == CmpInst::FCMP_ORD ||
      (CmpInst::isUnordered(Pred) && Pred != CmpInst::FCMP_UNE)) {
    PRINT_LOG_NL("FCMP ONE, ORD and unordered predicates are not supported by vector emitter");
    return true;
  }

  // PromoteInt8Type widens i8 compares later, and a vector of them would need a vector zext.
  if (FC->getOperand(0)->getType()->isIntegerTy(8)) {
    PRINT_LOG_NL("i8 compares are not supported by vector emitter");
    return true;
  }

  // vector cmp produces a predicate, individual bits of which can't be addressed,
  // so emitter can't split it into power of 2 chunks like other instructions
  if (!isPowerOf2_32(Slice.size())) {
    PRINT_LOG_NL("non power of 2 compares are not supported by vector emitter");
    return true;
  }

  Value *PrevVectorization = nullptr;
  if (checkPrevVectorization(Slice, PrevVectorization))
    return true;

  VecVal Operands;
  if (!collectOperandsForVectorization(0, First->getNumOperands(), First, Slice, Operands))
    return false;

  PRINT_DS("Operands: ", Operands);
  Instruction *InsertPoint = getInsertPointForCreatedInstruction(Operands, Slice);

  auto CmpPredicate = llvm::cast<CmpInst>(First)->getPredicate();
  auto CmpOpcode = llvm::cast<CmpInst>(First)->getOpcode();

  auto *CreatedInst = CmpInst::Create(CmpOpcode, CmpPredicate, Operands[0], Operands[1]);

  CreatedInst->setName("vectorized_cmp");
  CreatedInst->setDebugLoc(First->getDebugLoc());
  IGCLLVM::insertBefore(CreatedInst, InsertPoint);
  CreatedVectorInstructions.push_back(CreatedInst);

  PRINT_LOG("Binary instruction created: ");
  PRINT_INST_NL(CreatedInst);

  replaceSliceInstructionsWithExtract(Slice, CreatedInst);

  remapSliceToVector(Slice, CreatedInst, PrevVectorization);

  return true;
}

bool IGCVectorizer::handleCastInstruction(VecArr &Slice) {

  Instruction *First = Slice.front();

  if (ScalarToVector.count(First)) {
    PRINT_LOG_NL("Cast was vectorized before by other slice");
    return true;
  }

  unsigned int OperNum = 0;
  Value *Vectorized = checkOperandsToBeVectorized(First, OperNum, Slice);
  if (!Vectorized)
    Vectorized = vectorizeSlice(Slice, OperNum);
  if (!Vectorized) {
    PRINT_LOG_NL("Couldn't vectorizer slice");
    return false;
  }

  VecVal Operands;
  Operands.push_back(Vectorized);
  auto InsertPoint = getInsertPointForCreatedInstruction(Operands, Slice);
  if (InsertPoint->getParent() == First->getParent()) {
    VecArr Slice = {First, InsertPoint};
    // place as close to consumer as possible
    // to minimize regpressure
    InsertPoint = getMaxPoint(Slice);
  }

  auto VectorSize = getVectorSize((Instruction *)Vectorized);
  auto Type = IGCLLVM::FixedVectorType::get(First->getType(), VectorSize);
  auto CastOpcode = llvm::cast<CastInst>(First)->getOpcode();

  CastInst *CreatedCast = CastInst::Create(CastOpcode, Vectorized, Type);
  CreatedCast->setName("vectorized_cast");

  CreatedCast->setDebugLoc(First->getDebugLoc());
  IGCLLVM::insertBefore(CreatedCast, InsertPoint);
  CreatedVectorInstructions.push_back(CreatedCast);

  PRINT_LOG("Cast instruction created: ");
  PRINT_INST_NL(CreatedCast);

  replaceSliceInstructionsWithExtract(Slice, CreatedCast);
  remapSliceToVector(Slice, CreatedCast);

  return true;
}

// we can emit waveshuffle as jointwavebroadcast ONLY if lane index is a constant
// it's indirectly checked at getConsantValueAsInt
bool IGCVectorizer::handleWaveBroadcast(VecArr &Slice) {

  if (!isGenIntrinsicSafe(Slice.front()))
    return false;

  Value *PrevVectorization = nullptr;
  if (checkPrevVectorization(Slice, PrevVectorization))
    return true;

  auto First = llvm::cast<GenIntrinsicInst>(Slice.front());

  auto FirstSrc = First->getOperand(0);
  auto FirstLane = First->getOperand(1);
  auto FirstHelperLane = First->getOperand(2);

  // SanityCheck: if SRC of wavebroadcast or shuffleindex is uniform,
  // we got the incorrect IR, something is horribly wrong, just bail
  if (WI->isUniform(FirstSrc))
    return false;

  unsigned int ExpectedLane = getConstantValueAsInt(FirstLane);
  for (unsigned int i = 0; i < Slice.size(); ++i) {

    // with constant lanes WaveShuffleIndex is equivalent to WaveBroadcast
    auto Intrinsic = llvm::dyn_cast<GenIntrinsicInst>(Slice[i]);
    if (!Intrinsic || (Intrinsic->getIntrinsicID() != GenISAIntrinsic::GenISA_WaveBroadcast &&
                       Intrinsic->getIntrinsicID() != GenISAIntrinsic::GenISA_WaveShuffleIndex))
      return false;

    if (FirstSrc != Intrinsic->getOperand(0)) {
      PRINT_LOG_NL("Source operand differ between wavebroadcasts inside the slice");
      return false;
    }

    unsigned int HelperLane = getConstantValueAsInt(Intrinsic->getOperand(2));
    if (HelperLane != 0) {
      PRINT_LOG_NL("Helper lane is not naive, we expect 0 across all slice");
      return false;
    }

    unsigned int Index = getConstantValueAsInt(Intrinsic->getOperand(1));
    if (Index >= SIMDSize) {
      PRINT_LOG_NL("Index is OOB for simd line, probably intrinsic is invalid, do not vectorize");
      return false;
    }

    if (Index != ExpectedLane) {
      PRINT_LOG_NL("Can't simply eliminate wave broadcast, do nothing, not ascending access");
      return false;
    }
    ExpectedLane++;
  }

  VecVal Operands;
  Operands.push_back(FirstSrc);
  if (!collectOperandsForVectorization(1, 2, First, Slice, Operands))
    return false;
  Operands.push_back(FirstHelperLane);

  Instruction *InsertPoint = getInsertPointForCreatedInstruction(Operands, Slice);
  llvm::VectorType *VectorType = llvm::FixedVectorType::get(First->getType(), Slice.size());
  auto IntrinsicID = GenISAIntrinsic::GenISA_JointWaveBroadcast;
  llvm::Type *OverloadedType[] = {VectorType, FirstSrc->getType(), Operands[1]->getType()};
  auto *Decl = GenISAIntrinsic::getDeclaration(M, IntrinsicID, OverloadedType);
  PRINT_DECL_NL(Decl);
  auto *CreatedInst = llvm::CallInst::Create(Decl, Operands);

  CreatedInst->setName("vectorized_joint_wavebroadcast");
  CreatedInst->setDebugLoc(First->getDebugLoc());
  IGCLLVM::insertBefore(CreatedInst, InsertPoint);
  CreatedVectorInstructions.push_back(CreatedInst);

  PRINT_LOG("Intrinsic instruction created: ");
  PRINT_INST_NL(CreatedInst);

  // added again with fix inside wi_analysis
  replaceSliceInstructionsWithExtract(Slice, CreatedInst);
  remapSliceToVector(Slice, CreatedInst, PrevVectorization);

  return true;
}

bool IGCVectorizer::handleWaveAll(VecArr &Slice) {

  if (!isGenIntrinsicSafe(Slice.front()))
    return false;

  // if we do not issue waveall joints, we vectorize them as stubs
  if (!IGC_GET_FLAG_VALUE(VectorizerAllowWAVEALLJoint))
    return true;

  // if the platform is unsupported we vectorize as stubs
  if (!AllowedPlatform) {
    PRINT_LOG_NL("Unsupported platform");
    return true;
  }

  return createJointReduction(Slice);
}

bool IGCVectorizer::isUniformSource(Value *V) { return WI->isUniform(V) || UniformExtracts.count(V); }

// mirrors the gates of EmitPass::emitVectorWaveInterleave
bool IGCVectorizer::isWaveInterleaveShapeSupported(VecArr &Slice) {
  auto *First = llvm::cast<GenIntrinsicInst>(Slice.front());
  unsigned NumElts = Slice.size();
  unsigned Step = getConstantValueAsInt(First->getOperand(2));

  if (!isPowerOf2_32(NumElts)) {
    PRINT_LOG_NL("Wave interleave: vector size is not a power of 2");
    return false;
  }

  if (!isPowerOf2_32(Step) || Step < 2 || Step > SIMDSize / 2) {
    PRINT_LOG_NL("Wave interleave: unsupported step " << Step);
    return false;
  }

  if (NumElts * Step < 32) {
    PRINT_LOG_NL("Wave interleave: unsupported shape, elements x step < 32");
    return false;
  }

  if (First->getType()->getScalarSizeInBits() != 32) {
    PRINT_LOG_NL("Wave interleave: only 4 byte elements");
    return false;
  }

  for (auto El : Slice) {
    if (isUniformSource(El->getOperand(0))) {
      PRINT_LOG_NL("Wave interleave: uniform source");
      return false;
    }
  }
  return true;
}

bool IGCVectorizer::handleWaveInterleave(VecArr &Slice) {

  if (!isGenIntrinsicSafe(Slice.front()))
    return false;

  // if we do not issue waveinterleave joints, we vectorize them as stubs
  if (!IGC_GET_FLAG_VALUE(VectorizerAllowWAVEINTERLEAVEJoint))
    return true;

  // if the platform is unsupported we vectorize as stubs
  if (!AllowedPlatform) {
    PRINT_LOG_NL("Unsupported platform");
    return true;
  }

  // shapes the emitter can't produce are vectorized as stubs
  if (!isWaveInterleaveShapeSupported(Slice))
    return true;

  return createJointReduction(Slice);
}

// mirrors the gates of EmitPass::emitVectorWaveClustered
bool IGCVectorizer::isWaveClusteredShapeSupported(VecArr &Slice) {
  auto *First = llvm::cast<GenIntrinsicInst>(Slice.front());
  unsigned NumElts = Slice.size();
  unsigned ClusterSize = getConstantValueAsInt(First->getOperand(2));
  unsigned HelperLaneMode = getConstantValueAsInt(First->getOperand(3));

  if (!isPowerOf2_32(NumElts)) {
    PRINT_LOG_NL("Wave clustered: vector size is not a power of 2");
    return false;
  }

  if (!isPowerOf2_32(ClusterSize) || ClusterSize < 2 || ClusterSize > SIMDSize / 2) {
    PRINT_LOG_NL("Wave clustered: unsupported cluster size " << ClusterSize);
    return false;
  }

  if (NumElts * SIMDSize < 32) {
    PRINT_LOG_NL("Wave clustered: unsupported shape, elements x simd size < 32");
    return false;
  }

  if (First->getType()->getScalarSizeInBits() != 32) {
    PRINT_LOG_NL("Wave clustered: only 4 byte elements");
    return false;
  }

  // all lanes reduction is not supported by vector emission
  if (HelperLaneMode == 3) {
    PRINT_LOG_NL("Wave clustered: unsupported helper lane mode");
    return false;
  }

  for (auto El : Slice) {
    if (isUniformSource(El->getOperand(0))) {
      PRINT_LOG_NL("Wave clustered: uniform source");
      return false;
    }
  }
  return true;
}

bool IGCVectorizer::handleWaveClustered(VecArr &Slice) {

  if (!isGenIntrinsicSafe(Slice.front()))
    return false;

  // if we do not issue waveclustered joints, we vectorize them as stubs
  if (!IGC_GET_FLAG_VALUE(VectorizerAllowWAVECLUSTEREDJoint))
    return true;

  // if the platform is unsupported we vectorize as stubs
  if (!AllowedPlatform) {
    PRINT_LOG_NL("Unsupported platform");
    return true;
  }

  // shapes the emitter can't produce are vectorized as stubs
  if (!isWaveClusteredShapeSupported(Slice))
    return true;

  return createJointReduction(Slice);
}

bool IGCVectorizer::createJointReduction(VecArr &Slice) {

  auto *First = llvm::dyn_cast<GenIntrinsicInst>(Slice.front());
  if (!First)
    return false;

  for (auto El : Slice) {
    auto *ElWave = llvm::dyn_cast<GenIntrinsicInst>(El);
    if (!ElWave)
      return false;
    bool SameType = First->getOperand(1) == ElWave->getOperand(1);
    if (!SameType) {
      PRINT_LOG_NL("Reductions are not same type");
      return false;
    }
    bool SamePredicate = First->getOperand(2) == ElWave->getOperand(2);
    if (!SamePredicate) {
      PRINT_LOG_NL("Reductions are not same predicate/step");
      return false;
    }
    bool SameHelperLane = First->getOperand(3) == ElWave->getOperand(3);
    if (!SameHelperLane) {
      PRINT_LOG_NL("Reductions are not using same helper lane mode");
      return false;
    }
  }

  PRINT_DS("reduction: ", Slice);

  Value *PrevVectorization = nullptr;
  if (checkPrevVectorization(Slice, PrevVectorization))
    return true;

  VecVal Operands;
  if (!collectOperandsForVectorization(0, 1, First, Slice, Operands))
    return false;

  // scalar operands
  Operands.push_back(First->getOperand(1));
  Operands.push_back(First->getOperand(2));
  Operands.push_back(First->getOperand(3));

  PRINT_DS("Operands: ", Operands);
  Instruction *InsertPoint = getInsertPointForCreatedInstruction(Operands, Slice);

  llvm::VectorType *VectorType = llvm::FixedVectorType::get(First->getType(), Slice.size());

  auto IntrinsicID = llvm::cast<GenIntrinsicInst>(First)->getIntrinsicID();
  auto *Decl = GenISAIntrinsic::getDeclaration(M, IntrinsicID, {VectorType});
  PRINT_DECL_NL(Decl);
  auto *CreatedInst = llvm::CallInst::Create(Decl, Operands);

  CreatedInst->setName("vectorized_joint_reduction");
  CreatedInst->setDebugLoc(First->getDebugLoc());
  IGCLLVM::insertBefore(CreatedInst, InsertPoint);
  CreatedVectorInstructions.push_back(CreatedInst);

  PRINT_LOG("Intrinsic instruction created: ");
  PRINT_INST_NL(CreatedInst);

  replaceSliceInstructionsWithExtract(Slice, CreatedInst);
  remapSliceToVector(Slice, CreatedInst, PrevVectorization);

  for (auto El : Slice)
    El->eraseFromParent();

  return true;
}

bool IGCVectorizer::handleIntrinsic(VecArr &Slice) {

  Value *PrevVectorization = nullptr;
  Instruction *First = Slice.front();

  if (checkPrevVectorization(Slice, PrevVectorization))
    return true;

  VecVal Operands;
  if (!collectOperandsForVectorization(0, First->getNumOperands() - 1, First, Slice, Operands))
    return false;

  PRINT_DS("Operands: ", Operands);
  Instruction *InsertPoint = getInsertPointForCreatedInstruction(Operands, Slice);

  llvm::VectorType *VectorType = llvm::FixedVectorType::get(First->getType(), Slice.size());

  auto IntrinsicID = llvm::cast<IntrinsicInst>(First)->getIntrinsicID();
  auto *Decl = IGCLLVM::getOrInsertDeclaration(M, IntrinsicID, {VectorType});
  PRINT_DECL_NL(Decl);

  auto *CreatedInst = llvm::CallInst::Create(Decl, Operands);
  CreatedInst->setName("vectorized_intrinsic");
  CreatedInst->setDebugLoc(First->getDebugLoc());
  IGCLLVM::insertBefore(CreatedInst, InsertPoint);
  CreatedVectorInstructions.push_back(CreatedInst);

  PRINT_LOG("Intrinsic instruction created: ");
  PRINT_INST_NL(CreatedInst);

  replaceSliceInstructionsWithExtract(Slice, CreatedInst);

  remapSliceToVector(Slice, CreatedInst, PrevVectorization);

  return true;
}

// this basicaly seeds the chain
bool IGCVectorizer::handleExtractElement(VecArr &Slice) {
  Instruction *First = Slice.front();
  if (!checkExtractElement(Slice))
    return false;

  if (!IGC_GET_FLAG_VALUE(VectorizerAllowNonNaiveSwizzle) && !checkNaiveSwizzle(Slice))
    return false;

  Value *PrevVectorization = nullptr;
  if (checkPrevVectorization(Slice, PrevVectorization) && checkNaiveSwizzle(Slice))
    return true;

  // another chain built vector-interface for exactly this non-naive extract slice, reuse
  if (PrevVectorization)
    return true;

  unsigned int Base = getConstantValueAsInt(First->getOperand(1));
  bool VecSizeEqualSlice = getVectorSize(First->getOperand(0)) == Slice.size();
  bool CanSimplySubstitute = checkNaiveSwizzle(Slice) && Base == 0 && VecSizeEqualSlice;

  if (CanSimplySubstitute) {
    PRINT_LOG_NL("Simply substitute vec operand");
    Value *Source = First->getOperand(0);
    for (auto &el : Slice)
      ScalarToVector[el] = Source;
    return true;
  }

  VecArr EmptySet;
  Instruction *InsertPoint = getInsertPointForVector(Slice, EmptySet);
  if (!InsertPoint) {
    PRINT_LOG_NL("Couldn't find insert point");
    return false;
  }
  if (isThinSliceFromWideSource(Slice))
    return false;
  auto ExtractInterface = createVector(Slice, InsertPoint);
  PRINT_LOG_INST_NL("extract interface is used: ", ExtractInterface);
  return true;
}

bool IGCVectorizer::handleGenIntrinsic(VecArr &Slice) {

  auto Opcode = llvm::cast<GenIntrinsicInst>(Slice.front())->getIntrinsicID();
  switch (Opcode) {
  case llvm::GenISAIntrinsic::GenISA_WaveBroadcast:
  case llvm::GenISAIntrinsic::GenISA_WaveShuffleIndex:
    if (!handleWaveBroadcast(Slice))
      return false;
    break;
  case llvm::GenISAIntrinsic::GenISA_WaveInterleave:
    if (!handleWaveInterleave(Slice))
      return false;
    break;
  case llvm::GenISAIntrinsic::GenISA_WaveClustered:
    if (!handleWaveClustered(Slice))
      return false;
    break;
  case llvm::GenISAIntrinsic::GenISA_WaveAll:
    if (!handleWaveAll(Slice))
      return false;
    break;
  default:
    IGC_ASSERT_UNREACHABLE();
  }
  return true;
}

bool IGCVectorizer::processChain(InsertElementInst *FinalInsert, VecOfSlices &SlChain) {
  std::reverse(SlChain.begin(), SlChain.end());

  for (auto &SliceSt : SlChain) {
    PRINT_LOG_NL("");
    PRINT_LOG_NL("Process slice: ");
    VecArr &Slice = SliceSt.Vector;
    PRINT_DS("Slice: ", Slice);

    // this contains common checks for any slice
    if (!checkSlice(Slice, FinalInsert))
      return false;

    Instruction *First = Slice[0];
    if (llvm::isa<PHINode>(First)) {
      if (!handlePHI(Slice))
        return false;
    } else if (llvm::isa<CastInst>(First)) {
      if (!handleCastInstruction(Slice))
        return false;
    } else if (llvm::isa<BinaryOperator>(First)) {
      if (!handleBinaryInstruction(Slice))
        return false;
    } else if (llvm::isa<CmpInst>(First)) {
      if (!handleCMPInstruction(Slice))
        return false;
    } else if (llvm::isa<SelectInst>(First)) {
      if (!handleSelectInstruction(Slice))
        return false;
    } else if (llvm::isa<GenIntrinsicInst>(First)) {
      if (!handleGenIntrinsic(Slice))
        return false;
    } else if (llvm::isa<IntrinsicInst>(First)) {
      if (!handleIntrinsic(Slice))
        return false;
    } else if (llvm::isa<ExtractElementInst>(First)) {
      if (!handleExtractElement(Slice))
        return false;
    } else if (llvm::isa<InsertElementInst>(First)) {
      if (!handleInsertElement(Slice))
        return false;
    } else if (isAllowedStub(First)) {
      if (!handleStub(Slice))
        return false;
    } else {
      IGC_ASSERT("we should not be here");
    }
  }
  return true;
}

void IGCVectorizer::clusterInsertElement(InsertElementInst *Insert, VecArr &SliceOfInserts) {
  Instruction *Head = Insert;

  while (true) {
    SliceOfInserts.push_back(Head);
    Head = llvm::dyn_cast<InsertElementInst>(Head->getOperand(0));
    if (!Head)
      break;
  }

  // purely convenience feature want first insert to be at 0 index in array
  std::reverse(SliceOfInserts.begin(), SliceOfInserts.end());

  PRINT_LOG("fin: ");
  PRINT_INST_NL(Insert);
  PRINT_DS("vec: ", SliceOfInserts);
  PRINT_LOG_NL("--------------------------");

  for (unsigned int i = 0; i < SliceOfInserts.size(); ++i) {
    auto *InsertionIndex = SliceOfInserts[i]->getOperand(2);
    unsigned int Index = getConstantValueAsInt(InsertionIndex);
    // elements are stored so index of the array
    // corresponds with the way how final data should be laid out
    if (Index != i) {
      PRINT_LOG_NL("Not supported index swizzle");
      SliceOfInserts.clear();
    }
  }
}

void IGCVectorizer::printSlice(Slice *S) {

  PRINT_LOG_NL("Slice: [ " << S << " ]");
  PRINT_LOG_NL("OpNum: " << S->OpNum);
  PRINT_LOG_NL("ParentIndex: " << S->ParentIndex);
  PRINT_DS("Slice: ", S->Vector);
}

void IGCVectorizer::buildTree(VecArr &V, VecOfSlices &Chain) {

  std::unordered_set<llvm::Instruction *> Explored;
  std::queue<unsigned> BFSQ;

  Chain.push_back({0, V, (unsigned)-1});
  // we never delete from chain, so we can just track indexes of each slice
  // 0 --> root index; rest calculated as backIndex = size() - 1
  BFSQ.push(0);

  while (!BFSQ.empty()) {
    unsigned ParentIndex = BFSQ.front();
    BFSQ.pop();

    auto CurSliceVector = Chain[ParentIndex].Vector;
    auto First = CurSliceVector.front();

    PRINT_LOG_NL("");
    PRINT_LOG("Start: ");
    PRINT_INST_NL(First);
    for (unsigned int OpNum = 0; OpNum < First->getNumOperands(); ++OpNum) {

      PRINT_LOG("Operand [" << OpNum << "]:  ");
      Instruction *Cmp = llvm::dyn_cast<Instruction>(First->getOperand(OpNum));
      bool Vectorizable = true;
      if (!Cmp) {
        Vectorizable = false;
        PRINT_LOG_NL("Not an instruction");
        continue;
      }
      PRINT_LOG("First: ");
      PRINT_INST_NL(Cmp);
      if (!isSafeToVectorize(Cmp)) {
        PRINT_LOG_NL(" Not safe to vectorize ");
        Vectorizable = false;
        continue;
      }

      VecArr LocalVector;

      for (auto &El : CurSliceVector) {
        auto Operand = llvm::dyn_cast<Instruction>(El->getOperand(OpNum));
        if (!Operand) {
          Vectorizable = false;
          break;
        }

        bool IsExplored = Explored.count(Operand);
        if (IsExplored) {
          Vectorizable = false;
          break;
        }
        Explored.insert(Operand);
        LocalVector.push_back(Operand);
      }

      if (!Vectorizable)
        continue;
      Vectorizable &= basicCheck(LocalVector);

      PRINT_DS("   check: ", LocalVector);
      if (Vectorizable) {
        PRINT_LOG_NL("Pushed");
        Chain.push_back({OpNum, std::move(LocalVector), ParentIndex});
        BFSQ.push(Chain.size() - 1);
      }
    }
  }
}

bool IGCVectorizer::checkPHI(Instruction *Compare, VecArr &Slice) {
  PHINode *ComparePHI = static_cast<PHINode *>(Slice[0]);
  if (ComparePHI->getNumIncomingValues() != 2) {
    PRINT_LOG_NL("Only 2-way phi supported");
    return false;
  }
  BasicBlock *CmpBB = Compare->getParent();
  for (auto Phi : Slice) {
    if (CmpBB != Phi->getParent()) {
      PRINT_LOG_NL(" Only phi's from the same BB are supported");
      return false;
    }
  }
  return true;
}

bool IGCVectorizer::isSplat(VecArr &Slice) {
  if (!IGC_GET_FLAG_VALUE(VectorizerAllowSPLAT))
    return false;

  if (!WI->isUniform(Slice.front()))
    return false;

  for (auto &El : Slice)
    if (El != Slice.front())
      return false;
  bool IsAllowedType = isAllowedType(Slice.front());
  return IsAllowedType;
}

Value *IGCVectorizer::vectorizeSlice(VecArr &Slice, unsigned int OperNum) {

  VecArr NotVectorizedInstruction;
  VecConst ConstNotVectorized;
  Value *NewVector = nullptr;

  for (auto &El : Slice) {
    Value *Val = El->getOperand(OperNum);
    PRINT_INST(El);
    PRINT_LOG(" --> ");
    PRINT_INST_NL(Val);
    auto Inst = llvm::dyn_cast<Instruction>(Val);
    if (Inst) {
      NotVectorizedInstruction.push_back(Inst);
      continue;
    }
    auto Const = llvm::dyn_cast<Constant>(Val);
    if (Const) {
      ConstNotVectorized.push_back(Const);
      continue;
    }
  }

  if (ConstNotVectorized.size() == Slice.size()) {
    NewVector = ConstantVector::get(ConstNotVectorized);
    PRINT_LOG("New vector created: ");
    PRINT_INST_NL(NewVector);
  }

  if (NotVectorizedInstruction.size() == Slice.size()) {

    if (isSplat(NotVectorizedInstruction)) {
      Instruction *InsertPoint = getInsertPointForVector(NotVectorizedInstruction, Slice);
      if (!InsertPoint) {
        PRINT_LOG_NL("Couldn't find insert point");
        return nullptr;
      }
      NewVector = createSplat(NotVectorizedInstruction.front(), Slice.size(), InsertPoint);
      CreatedVectorInstructions.push_back(cast<Instruction>(NewVector));
      PRINT_LOG("Splat created: ");
      PRINT_INST_NL(NewVector);
      return NewVector;
    }

    Instruction *InsertPoint = getInsertPointForVector(NotVectorizedInstruction, Slice);
    if (!InsertPoint) {
      PRINT_LOG_NL("Couldn't find insert point");
      return nullptr;
    }
    NewVector = createVector(NotVectorizedInstruction, InsertPoint);
    PRINT_LOG("New vector created: ");
    PRINT_INST_NL(NewVector);
  }
  return NewVector;
}

bool IGCVectorizer::checkIsSameOrder(const VecVal &Slice, InsertElementInst *Vectorized) {

  VecVal Vector;
  while (true) {
    Vector.push_back(Vectorized->getOperand(1));
    Vectorized = llvm::dyn_cast<InsertElementInst>(Vectorized->getOperand(0));
    if (!Vectorized)
      break;
  }

  std::reverse(Vector.begin(), Vector.end());

  if (Vector.size() != Slice.size())
    return false;
  for (unsigned i = 0; i < Vector.size(); ++i) {
    if (Vector[i] != Slice[i]) {
      PRINT_INST(Vector[i]);
      PRINT_LOG(" not same order ");
      PRINT_INST_NL(Slice[i]);
      return false;
    }
  }

  return true;
}

/// An already created vector is reusable as a whole operand only if it holds
/// exactly this slice, in this order. A wider vector makes the operand type
/// disagree with the type derived from Slice.size().
bool IGCVectorizer::checkVectorMatchesSlice(const VecVal &Slice, Value *Vectorized) {

  if (auto *InsElInst = llvm::dyn_cast<InsertElementInst>(Vectorized))
    return checkIsSameOrder(Slice, InsElInst);

  auto *VecType = llvm::dyn_cast<IGCLLVM::FixedVectorType>(Vectorized->getType());
  if (!VecType || VecType->getNumElements() != Slice.size()) {
    PRINT_INST(Vectorized);
    PRINT_LOG_NL(" --> width doesn't match the slice");
    return false;
  }

  VecArr Extracts;
  for (auto El : Slice)
    if (auto *Extract = llvm::dyn_cast<ExtractElementInst>(El))
      Extracts.push_back(Extract);
  if (Extracts.size() == Slice.size())
    return checkNaiveSwizzle(Extracts);

  return true;
}

Value *IGCVectorizer::checkOperandsToBeVectorized(Instruction *First, unsigned int OperNum, VecArr &Slice) {

  if (!ScalarToVector.count(First->getOperand(OperNum)))
    return nullptr;

  Value *Compare = ScalarToVector[First->getOperand(OperNum)];
  if (!Compare) {
    PRINT_LOG_NL(" Operand num: " << OperNum << " is not vectorized");
    return nullptr;
  }

  VecVal SliceOfOperands;
  for (auto &El : Slice) {
    Value *Val = El->getOperand(OperNum);
    SliceOfOperands.push_back(Val);
  }

  if (!llvm::isa<InsertElementInst>(Compare)) {
    for (auto &Val : SliceOfOperands) {
      if (!ScalarToVector.count(Val)) {
        PRINT_INST(Val);
        PRINT_LOG_NL(" --> wasn't vectorized at all ");
        return nullptr;
      }
      Value *ValCompare = ScalarToVector[Val];
      if (ValCompare != Compare) {
        PRINT_LOG("Compare: ");
        PRINT_INST_NL(Compare);
        PRINT_LOG("ValCompare: ");
        PRINT_INST_NL(ValCompare);
        PRINT_LOG_NL("Operands in slice do not converge");
        return nullptr;
      }
    }
  }

  if (checkVectorMatchesSlice(SliceOfOperands, Compare))
    return Compare;

  PRINT_LOG(" OperandNum: " << OperNum << " is not the same order as already vectorized: ");
  PRINT_INST_NL(Compare);
  return nullptr;
}

bool IGCVectorizer::checkInsertElement(Instruction *First, VecArr &Slice) {
  for (unsigned int i = 0; i < Slice.size(); ++i) {
    auto *InsertionIndex = Slice[i]->getOperand(2);
    unsigned int Index = getConstantValueAsInt(InsertionIndex);
    // elements are stored so index of the array
    // corresponds with the way how final data should be laid out
    if (Index != i) {
      PRINT_LOG_NL("Not supported index swizzle");
      return false;
    }
  }

  // we check that all the scalar elements in the slice are
  // already present inside generated vector element
  if (!ScalarToVector.count(First->getOperand(1))) {
    PRINT_LOG_NL("some elements weren't even vectorized");
    return false;
  }
  if (!checkOperandsToBeVectorized(First, 1, Slice))
    return false;
  return true;
}

bool IGCVectorizer::checkNaiveSwizzle(VecArr &Slice) {

  Value *CompareSource = Slice[0]->getOperand(0);
  if (!llvm::isa<ConstantInt>(Slice[0]->getOperand(1))) {
    PRINT_LOG_NL("Not supported index swizzle");
    return false;
  }
  unsigned int Base = getConstantValueAsInt(Slice[0]->getOperand(1));

  for (unsigned int i = 0; i < Slice.size(); ++i) {
    if (CompareSource != Slice[i]->getOperand(0)) {
      PRINT_LOG_NL("Source operand differ between extract elements");
      return false;
    }
    unsigned int Index = getConstantValueAsInt(Slice[i]->getOperand(1));
    if (Index != Base + i) {
      PRINT_LOG_NL("Not supported index swizzle");
      return false;
    }
  }
  return true;
}

// on SIMD16 repacking less than 4 lanes out of a wide (8+) source
// costs more movs than the vectorized chain saves
// with current alias analysis
bool IGCVectorizer::isThinSliceFromWideSource(VecArr &Slice) {
  unsigned int ExtractSourceVecSize = getVectorSize(Slice.front()->getOperand(0));
  if (Slice.size() < 4 && SIMDSize == 16 && ExtractSourceVecSize >= 8) {
    PRINT_LOG_NL("thin slice repacking from wide source is mostly unprofitable, bail");
    return true;
  }
  return false;
}

bool IGCVectorizer::checkExtractElement(VecArr &Slice) {
  Value *CompareSource = Slice[0]->getOperand(0);

  if (!llvm::isa<Instruction>(CompareSource)) {
    PRINT_LOG_NL("Source is not an instruction");
    return false;
  }

  return true;
}

unsigned IGCVectorizerCommon::getPositionInsideBB(Instruction *Inst) {
  collectPositionInsideBB(Inst);
  return PositionMap[Inst];
}

void IGCVectorizerCommon::collectPositionInsideBB(Instruction *Inst) {
  unsigned Counter = 0;
  for (auto &I : *Inst->getParent()) {
    PositionMap[&I] = Counter++;
  }
}

bool IGCVectorizerCommon::checkDependencyAndTryToEliminate(VecArr &Slice, unsigned WindowSize) {
  // this set will contain all results our slice produces
  // need to check that they are completely independent
  // from each other, meaning that results from one part of the slice
  // are not used as operand in another part
  // %17 = fmul fast float %a0, %1
  // %18 = fmul fast float %17, %2
  // like in this case
  std::unordered_set<Value *> Poisoned;
  std::unordered_set<Value *> SliceSet;

  bool IsInsertEl = llvm::isa<InsertElementInst>(Slice.front());
  // #TODO: put a pin on that
  // insert element is OKAY, it's interdependent by design
  if (IsInsertEl)
    return false;

  // SLICE is always located in the same BB
  Instruction *MinPoint = getMinPoint(Slice);
  Instruction *MaxPoint = getMaxPoint(Slice);
  if (MinPoint->getParent() != MaxPoint->getParent()) {
    PRINT_LOG_NL("Not the same BB");
    return true;
  }
  PRINT_LOG("Min:");
  PRINT_INST_NL(MinPoint);
  PRINT_LOG("Max:");
  PRINT_INST_NL(MaxPoint);
  VecArr SliceScope;

  Instruction *SearchPoint = MinPoint;
  SliceScope.push_back(SearchPoint);
  while (SearchPoint != MaxPoint) {
    SearchPoint = IGCLLVM::getNextNonDebugInstruction(SearchPoint);
    SliceScope.push_back(SearchPoint);
  }

  PRINT_INST_NL(MinPoint);
  PRINT_INST_NL(MaxPoint);

  if (SliceScope.size() > WindowSize) {
    PRINT_LOG_NL("Slice scope is too big -> bail");
    return true;
  }

  for (auto El : Slice) {
    Poisoned.insert(El);
    SliceSet.insert(El);
  }

  std::unordered_set<Value *> SliceDeps;
  VecArr FixedOrder;

  for (auto El : SliceScope) {
    PRINT_LOG("Slice Scope: ");
    PRINT_INST(El);
    auto *GenIntrinsic = llvm::dyn_cast<GenIntrinsicInst>(El);
    bool WhiteListed =
        isa<WaveAllIntrinsic>(El) || (GenIntrinsic && isGenIntrinsicSafe(GenIntrinsic) &&
                                      (GenIntrinsic->isGenIntrinsic(GenISAIntrinsic::GenISA_WaveInterleave) ||
                                       GenIntrinsic->isGenIntrinsic(GenISAIntrinsic::GenISA_WaveClustered)));
    if (El->mayReadOrWriteMemory() && !WhiteListed) {
      PRINT_LOG(" <-- fixed order ");
      FixedOrder.push_back(El);
    }
    PRINT_LOG_NL("");
  }

  // this is a small implementation of a wavefront algorithm
  // that searches through operands and detects dependency
  // on slice values
  for (auto El : SliceScope) {
    // we check all operands inside the slice scope
    // and check that they are not interdependent on results
    for (Value *Operand : El->operands()) {
      // if this data point is dependent on slice value
      // it's poisoned
      if (!Poisoned.count(Operand))
        continue;
      Poisoned.insert(El);
      break;
    }
  }

  // same thing, but backwards to find WHAT SLICE VALUES depend on
  for (auto It = SliceScope.rbegin(); It != SliceScope.rend(); ++It) {
    if (!SliceSet.count(*It) && !SliceDeps.count(*It))
      continue;
    for (Value *Operand : (*It)->operands())
      SliceDeps.insert(Operand);
  }

  for (auto El : Slice) {
    for (Value *Operand : El->operands()) {
      if (!Poisoned.count(Operand))
        continue;
      PRINT_INST(Operand);
      PRINT_LOG(" --- ");
      PRINT_INST(El);
      PRINT_LOG_NL("  <-- operands inside the slice depend on slice results");
      return true;
    }
  }

  // we want to have single flip bit stream
  // [after after after before before] --> legal
  // we can't have multiple flip
  // [after after before after after before] --> illegal
  bool Flipped = false;
  std::unordered_set<Value *> GoesAfter = {Poisoned.begin(), Poisoned.end()};
  for (auto El : FixedOrder) {
    if (Poisoned.count(El)) {
      PRINT_LOG("Flipped: ");
      PRINT_INST_NL(El);
      Flipped = true;
    }
    if (SliceDeps.count(El) && Flipped) {
      PRINT_LOG("Trying to flip again: ");
      PRINT_INST_NL(El);
      return true;
    }
    if (Flipped)
      GoesAfter.insert(El);
  }

  // closure loop, to keep ordering of the instructions that depend on
  // fixed order instructions right
  for (auto El : SliceScope)
    for (auto const &Op : El->operands())
      if (GoesAfter.count(Op))
        GoesAfter.insert(El);

  Instruction *AfterInsertPoint = IGCLLVM::getNextNonDebugInstruction(MaxPoint);
  // scheduling part
  // everything that DEPENDS on slice-value goes after
  // when fixed order instructions go after, everything that depends on them
  // has to go after too, otherwise it would be placed before its definition
  for (auto El : SliceScope) {
    if (SliceSet.count(El))
      continue;
    else if (GoesAfter.count(El)) {
      PRINT_LOG("After maxpoint: ");
      PRINT_INST_NL(El);
      IGCLLVM::moveBefore(El, AfterInsertPoint);
    } else {
      PRINT_LOG("Before minpoint: ");
      PRINT_INST_NL(El);
      IGCLLVM::moveBefore(El, MinPoint);
    }
  }

  return false;
}

bool IGCVectorizerCommon::basicCheck(VecArr &Slice) {

  Instruction *Compare = Slice[0];
  auto *CompareCall = llvm::dyn_cast<llvm::CallBase>(Compare);
  auto *Callee = CompareCall ? CompareCall->getCalledFunction() : nullptr;
  // indirect function is nullptr --> we do not support them
  if (CompareCall && !Callee) {
    PRINT_LOG_NL("Indirect call in the slice");
    return false;
  }
  for (unsigned int i = 1; i < Slice.size(); ++i) {

    if (!Compare->isSameOperationAs(Slice[i])) {
      PRINT_LOG_NL("Not all operations in the slice are identical");
      return false;
    }
    // isSameOperation doesn't check that the callee is the same,
    // but it guarantees that both are calls
    if (Callee && Callee != llvm::cast<llvm::CallBase>(Slice[i])->getCalledFunction()) {
      PRINT_LOG_NL("Different callees in the slice");
      return false;
    }
    if (Compare->getParent() != Slice[i]->getParent()) {
      PRINT_LOG_NL("Not all operations in the slice are located in the same BB");
      return false;
    }
  }

  return true;
}

bool IGCVectorizer::checkSlice(VecArr &Slice, InsertElementInst *Final) {
  if (Slice.size() != getVectorSize(Final)) {
    PRINT_LOG_NL("vector size isn't equal to the width of the vector tree");
    return false;
  }

  Instruction *Compare = Slice[0];
  if (!isSafeToVectorize(Compare)) {
    PRINT_LOG("instruction in a chain is not supported: ");
    PRINT_INST_NL(Compare);
    return false;
  }

  if (!basicCheck(Slice))
    return false;

  unsigned DependencyWindowCoefficient = IGC_GET_FLAG_VALUE(VectorizerDepWindowMultiplier);
  // limit the window of potential rescheduling
  // best case when all slice instrucitons are
  // consecutive
  unsigned WindowSize = Slice.size() * DependencyWindowCoefficient;
  if (checkDependencyAndTryToEliminate(Slice, WindowSize))
    return false;
  return true;
}

Instruction *IGCVectorizer::createVirtualNode(VecArr &WorkSet) {

  PRINT_DS("workset: ", WorkSet);
  writeLog();
  unsigned DependencyWindowCoefficient = IGC_GET_FLAG_VALUE(VectorizerDepWindowMultiplier);
  // limit the window of potential rescheduling
  // best case when all slice instrucitons are
  // consecutive
  unsigned WindowSize = WorkSet.size() * DependencyWindowCoefficient * 15;
  if (checkDependencyAndTryToEliminate(WorkSet, WindowSize)) {
    WorkSet.clear();
    return nullptr;
  }

  VecArr EmptySet;
  Instruction *InsertPoint = getInsertPointForVector(WorkSet, EmptySet);
  if (!InsertPoint) {
    PRINT_LOG_NL("Couldn't find insert point");
    WorkSet.clear();
    return nullptr;
  }
  auto Slice = createVector(WorkSet, InsertPoint, false);

  auto RepCondVirtualNodeFormation = [](Use &U) {
    if (llvm::isa<InsertElementInst>(U.getUser()))
      return false;
    return true;
  };

  replaceSliceInstructionsWithExtract(WorkSet, Slice, false, RepCondVirtualNodeFormation);
  return Slice;
}

bool IGCVectorizer::estimateVirtualSeedProfitability(VecArr &SeedSlice) {

  // idea is simple, we speculate and check that
  // we can connect virtual seed to something that
  // already produces vector instruction to ensure
  // that data swizzle is correct and GOOD

  if (!basicCheck(SeedSlice))
    return false;

  VecOfSlices Chain;
  buildTree(SeedSlice, Chain);
  std::reverse(Chain.begin(), Chain.end());
  printSlices(Chain);

  auto ExtractElementSlice = Chain.front().Vector;
  if (!llvm::isa<ExtractElementInst>(ExtractElementSlice.front()))
    return false;

  if (!checkExtractElement(ExtractElementSlice))
    return false;

  if (!checkNaiveSwizzle(ExtractElementSlice))
    return false;

  if (isThinSliceFromWideSource(ExtractElementSlice))
    return false;

  PRINT_LOG_NL("Naive swizzle, good!");
  return true;
}

void IGCVectorizer::checkPatternsForVirtualSeedCreation(VecArr &WorkSet, VecArr &ToProcess) {

  if (WorkSet.empty())
    return;

  PRINT_LOG_NL("Adjacent check: ");
  for (unsigned int i = 0; (i + PreferredVectorSize) <= WorkSet.size(); i += PreferredVectorSize) {

    // TODO is it ugly? yes, does it work? yes
    VecArr VirtualSlice(WorkSet.begin() + i, WorkSet.begin() + i + PreferredVectorSize);
    if (estimateVirtualSeedProfitability(VirtualSlice)) {
      auto VirtualNode = createVirtualNode(VirtualSlice);
      if (!VirtualNode)
        continue;
      PRINT_LOG_NL("Adjacent (SoA) virtual seed is formed");
      ToProcess.push_back(VirtualNode);
    }
  }
}

void IGCVectorizer::formVirtualNodesWhenPossible(VecArr &ToProcess, Function &F) {

  VecArr WorkSet;
  for (BasicBlock &BB : F) {
    for (auto &I : BB) {

      GenIntrinsicInst *GenI = llvm::dyn_cast<GenIntrinsicInst>(&I);
      if (!GenI)
        continue;
      if (GenI->getIntrinsicID() != GenISAIntrinsic::GenISA_PredicatedStore)
        continue;

      // intrinsic_definition.yml for reference
      unsigned int StoredValueIndex = 1;
      auto V = llvm::dyn_cast<Instruction>(GenI->getOperand(StoredValueIndex));

      PRINT_LOG("virtual: ");
      PRINT_INST(GenI);
      PRINT_LOG(" --> ");
      PRINT_INST_NL(V);
      writeLog();
      if (!V)
        continue;
      if (V->getType()->isVectorTy())
        continue;
      WorkSet.push_back(V);
    }
  }

  checkPatternsForVirtualSeedCreation(WorkSet, ToProcess);
}

void IGCVectorizer::processVirtualSeed(VecArr &VirtualSeeds) {

  VecOfSlices SliceChain;
  VecArr SliceOfInserts;
  SliceChain.reserve(256);

  for (auto &El : VirtualSeeds) {

    SliceChain.clear();
    SliceOfInserts.clear();

    auto FinalInsert = llvm::cast<InsertElementInst>(El);
    clusterInsertElement(FinalInsert, SliceOfInserts);
    buildTree(SliceOfInserts, SliceChain);
    printSlices(SliceChain);

    processChain(FinalInsert, SliceChain);
    writeLog();
  }
}

void IGCVectorizer::collectInstructionToProcess(VecArr &ToProcess, Function &F) {
  for (BasicBlock &BB : F) {
    for (auto &I : BB) {

      if (IGC_IS_FLAG_ENABLED(VectorizerInsertElAsSeed)) {
        auto *InsertEl = llvm::dyn_cast<InsertElementInst>(&I);
        if (!InsertEl)
          continue;
        auto *InsertionIndex = InsertEl->getOperand(2);
        unsigned int Index = getConstantValueAsInt(InsertionIndex);
        if ((static_cast<uint64_t>(Index) + 1) == getVectorSize(InsertEl))
          ToProcess.push_back(InsertEl);
      }
    }
  }
}

unsigned IGCVectorizerCommon::checkSIMD(llvm::Function &F, IGC::ModuleMetaData *modMD) {
  return IGC::getSIMDSize(modMD, &F);
}

static bool matchesNameFilter(const llvm::Function &F) {
  const char *Filter = IGC_GET_REGKEYSTRING(VectorizerNameFilter);
  if (!Filter || *Filter == '\0')
    return true;
  llvm::Regex NameRegex(Filter);
  std::string RegexErr;
  if (!NameRegex.isValid(RegexErr))
    return false;
  return NameRegex.match(F.getName());
}

void IGCVectorizer::printSlices(VecOfSlices &Chain) {

  if (!DEBUG)
    return;
  PRINT_LOG_NL("====");
  PRINT_LOG_NL("Print slices");
  for (auto &Slice : Chain) {
    printSlice(&Slice);
    writeLog();
  }
}

void IGCVectorizer::processSeed(VecArr &ToProcess) {

  VecOfSlices SliceChain;
  SliceChain.reserve(256);
  // multi-use and degenerate seeds are dropped from ToProcess,
  // so they don't vote for PreferredVectorSize
  VecArr Accepted;
  for (unsigned int Ind = 0; Ind < ToProcess.size(); ++Ind) {

    unsigned int Index = IGC_GET_FLAG_VALUE(VectorizerList);
    PRINT_LOG_NL(" Index: " << Index << " Ind: " << Ind);
    if (Index != Ind && Index != -1)
      continue;

    auto &El = ToProcess[Ind];
    auto FinalInsert = llvm::cast<InsertElementInst>(El);
    PRINT_LOG("Candidate: ");
    PRINT_INST_NL(El);
    writeLog();

    if (!FinalInsert->hasOneUse()) {
      PRINT_LOG_NL("Final insert has more than one use -> rejected");
      continue;
    }
    VecArr SliceOfInserts;
    clusterInsertElement(FinalInsert, SliceOfInserts);

    if (getVectorSize(FinalInsert) == 1) {
      PRINT_LOG_NL("degenerate insert of the type <1 x float> -> rejected");
      continue;
    }

    // degenerate and more than one use inserts are
    // not allowed to vote for PreferredVectorSize
    Accepted.push_back(FinalInsert);

    if (SliceOfInserts.size() != getVectorSize(FinalInsert)) {
      PRINT_LOG_NL("partial insert -> rejected");
      continue;
    }
    writeLog();

    SliceChain.clear();
    buildTree(SliceOfInserts, SliceChain);
    printSlices(SliceChain);
    processChain(FinalInsert, SliceChain);
    PRINT_LOG("\n\n");
  }
  ToProcess = std::move(Accepted);
}

bool IGCVectorizer::isFunctionSupported(llvm::Function &F) {

  // unmasked regions and updateDiscardMask require specific support
  // from insert point selection mechanism
  for (auto &BB : F)
    for (auto &Inst : BB) {
      auto GenIsaIntr = llvm::dyn_cast<GenIntrinsicInst>(&Inst);
      if (GenIsaIntr && GenIsaIntr->isGenIntrinsic(GenISAIntrinsic::GenISA_UnmaskedRegionBegin)) {
        PRINT_LOG_NL("We do not support functions with UnmaskedRegions");
        return false;
      }
      if (GenIsaIntr && GenIsaIntr->isGenIntrinsic(GenISAIntrinsic::GenISA_UpdateDiscardMask)) {
        PRINT_LOG_NL("We do not support functions with discard mask updates");
        return false;
      }
    }
  return true;
}

bool IGCVectorizer::runOnFunction(llvm::Function &F) {

  if (!matchesNameFilter(F))
    return false;

  M = F.getParent();
  CGCtx = getAnalysis<CodeGenContextWrapper>().getCodeGenContext();
  initializeLogFile(F, "vectorizer");

  if (CGCtx->platform.getGRFSize() != 64) {
    PRINT_LOG_NL("Unsupported register width");
    return false;
  }

  if (!isFunctionSupported(F))
    return false;

  AllowedPlatform = CGCtx->platform.isCoreXE2() || CGCtx->platform.isPVC() || CGCtx->platform.isCoreXE3();
  SIMDSize = checkSIMD(F, getAnalysis<MetaDataUtilsWrapper>().getModuleMetaData());
  // we have DPAS and simd8 for DG2 platforms
  bool SupportedSIMD = SIMDSize == 16 || SIMDSize == 32;
  if (!SupportedSIMD) {
    PRINT_LOG_NL("Unsupported SIMD: " << SIMDSize << " exit");
    return false;
  }

  PRINT_LOG_NL(" SIMD Size: " << SIMDSize);
  PRINT_LOG_NL("vectorizer: fadd, fdiv, fptrunc, select, cmp, intrinsics, genintrinsics, simd32");

  WI = &getAnalysis<WIAnalysis>();

  VecArr ToProcess;
  // we collect operands that seem promising for vectorization
  collectInstructionToProcess(ToProcess, F);
  PRINT_DS("Seed: ", ToProcess);
  PRINT_LOG_NL("\n\n");
  writeLog();

  if (ToProcess.empty())
    return false;
  processSeed(ToProcess);
  writeLog();

  // we need Preferred Vector Size to form Virtual Seeds
  std::unordered_map<unsigned int, unsigned int> VectorWidthMap;
  for (auto &El : ToProcess)
    VectorWidthMap[getVectorSize(El)] += 1;

  // pick the most popular width, on a tie the wider one wins, so the result
  // doesn't depend on the map iteration order
  PreferredVectorSize = 1;
  unsigned int Popularity = 0;
  for (auto &El : VectorWidthMap) {
    bool TieBreaker = (Popularity == El.second) && (PreferredVectorSize < El.first);
    if (Popularity < El.second || TieBreaker) {
      PreferredVectorSize = El.first;
      Popularity = El.second;
    }
  }

  // if the most popular width is 1 this is a degenerate pattern
  // and we don't attempt virtual seed formation
  if (IGC_IS_FLAG_ENABLED(VectorizerEnableVirtualSeeds) && PreferredVectorSize && PreferredVectorSize != 1) {
    PRINT_LOG_NL("Preferred Vec Size: " << PreferredVectorSize);

    VecArr VirtualSeeds;
    // we form virtual seeds for scalar input instructions
    // that seem promising
    formVirtualNodesWhenPossible(VirtualSeeds, F);
    if (!VirtualSeeds.empty())
      processVirtualSeed(VirtualSeeds);
    writeLog();
  }

  bool HasChanged = !CreatedVectorInstructions.empty();
  CreatedVectorInstructions.clear();
  UniformExtracts.clear();
  return HasChanged;
}

char IGCVectorCoalescer::ID = 0;

#define PASS_FLAG3 "igc-vector-coalescer"
#define PASS_DESCRIPTION3 "Vectorizes scalar path around igc vector intrinsics like dpas"
#define PASS_CFG_ONLY3 false
#define PASS_ANALYSIS3 false
IGC_INITIALIZE_PASS_BEGIN(IGCVectorCoalescer, PASS_FLAG3, PASS_DESCRIPTION3, PASS_CFG_ONLY3, PASS_ANALYSIS3)
IGC_INITIALIZE_PASS_DEPENDENCY(CodeGenContextWrapper)
IGC_INITIALIZE_PASS_END(IGCVectorCoalescer, PASS_FLAG3, PASS_DESCRIPTION3, PASS_CFG_ONLY3, PASS_ANALYSIS3)

IGCVectorCoalescer::IGCVectorCoalescer() : FunctionPass(ID) {
  initializeIGCVectorCoalescerPass(*PassRegistry::getPassRegistry());
};

static Value *getSubvectorSource(Value *Op, int &Start) {
  if (!llvm::isa<IGCLLVM::FixedVectorType>(Op->getType()))
    return nullptr;
  unsigned int N = getVectorSize(Op);

  if (auto *Shuffle = llvm::dyn_cast<ShuffleVectorInst>(Op)) {
    if (!Shuffle->isExtractSubvectorMask(Start))
      return nullptr;
    // the mask may select from either operand, Start is relative to that one
    int NumSrc = getVectorSize(Shuffle->getOperand(0));
    ArrayRef<int> Mask = Shuffle->getShuffleMask();
    int FirstLane = *llvm::find_if(Mask, [](int M) { return M >= 0; });
    return Shuffle->getOperand(FirstLane < NumSrc ? 0 : 1);
  }

  Value *Src = nullptr;
  for (unsigned int Lane = N; Lane-- > 0;) {
    auto *Insert = llvm::dyn_cast<InsertElementInst>(Op);
    auto *Extract = Insert ? llvm::dyn_cast<ExtractElementInst>(Insert->getOperand(1)) : nullptr;
    auto *InsertIndex = Insert ? llvm::dyn_cast<ConstantInt>(Insert->getOperand(2)) : nullptr;
    auto *ExtractIndex = Extract ? llvm::dyn_cast<ConstantInt>(Extract->getIndexOperand()) : nullptr;
    // indices may be wider than 64 bits or out of range (poison),
    // getLimitedValue() saturates instead of asserting
    if (!InsertIndex || !ExtractIndex || InsertIndex->getLimitedValue() != Lane ||
        ExtractIndex->getLimitedValue() >= getVectorSize(Extract->getVectorOperand()))
      return nullptr;
    int LaneStart = (int)ExtractIndex->getLimitedValue() - (int)Lane;
    if (LaneStart < 0 || (Src && (Src != Extract->getVectorOperand() || LaneStart != Start)))
      return nullptr;
    Src = Extract->getVectorOperand();
    Start = LaneStart;
    Op = Insert->getOperand(0);
  }

  if (!llvm::isa<UndefValue>(Op) || Start + N > getVectorSize(Src))
    return nullptr;
  return Src;
}

// true if First and Second are adjacent lanes of the same vector, in this order
static bool isContiguousPair(Value *First, Value *Second) {
  int Start = 0, SecondStart = 0;
  Value *Src = getSubvectorSource(First, Start);
  return Src && Src == getSubvectorSource(Second, SecondStart) && SecondStart == Start + (int)getVectorSize(First);
}

static unsigned int countContiguousOperands(Instruction *First, Instruction *Second, unsigned int NumOperands) {
  unsigned int Score = 0;
  for (unsigned int OpNum = 0; OpNum < NumOperands; ++OpNum)
    Score += isContiguousPair(First->getOperand(OpNum), Second->getOperand(OpNum));
  return Score;
}

void IGCVectorCoalescer::mergeHorizontalSlice(VecArr &Slice) {

  Instruction *First = Slice.front();
  unsigned int VectorSize = getVectorSize(Slice.front()) * Slice.size();

  // currently our emission will produce naive results
  // when vector size exceeds the SIMDSize, so we dont want that
  if (VectorSize > SIMDSize)
    return;

  // both orders of the halves are correct, pick the one where more operands
  // are taken from one vector as is, keep program order otherwise
  unsigned int NumOperands =
      llvm::isa<CallInst>(First) ? llvm::cast<CallInst>(First)->arg_size() : First->getNumOperands();
  if (Slice.size() == 2 && countContiguousOperands(Slice[1], Slice[0], NumOperands) >
                               countContiguousOperands(Slice[0], Slice[1], NumOperands)) {
    PRINT_LOG_NL("ROTATE!");
    std::swap(Slice[0], Slice[1]);
    First = Slice.front();
  }

  PRINT_DS("to be merged: ", Slice);
  if (llvm::isa<GenIntrinsicInst>(First)) {
    PRINT_LOG_NL("Gen Intrinsics are not supported");
  } else if (isIntrinsicSafe(First)) {
    mergeHorizontalSliceIntrinsic(Slice);
  } else if (isBinarySafe(First)) {
    mergeHorizontalSliceBinary(Slice);
  }
}

void IGCVectorCoalescer::ShuffleIn(VecArr &Slice, unsigned StartIndex, unsigned EndIndex, VecVal &Operands) {

  for (unsigned int OperNum = StartIndex; OperNum < EndIndex; OperNum++) {

    VecVal OperandsToCoalesce;
    for (auto &El : Slice) {
      OperandsToCoalesce.push_back(El->getOperand(OperNum));
    }

    auto *Splat = llvm::dyn_cast<GenIntrinsicInst>(OperandsToCoalesce[0]);
    auto *OtherSplat = llvm::dyn_cast<GenIntrinsicInst>(OperandsToCoalesce[1]);
    bool SameSplat = Splat && OtherSplat && Splat->isGenIntrinsic(GenISAIntrinsic::GenISA_Splat) &&
                     OtherSplat->isGenIntrinsic(GenISAIntrinsic::GenISA_Splat) &&
                     Splat->getOperand(0) == OtherSplat->getOperand(0);
    if (SameSplat) {
      unsigned Width = getVectorSize(Splat) + getVectorSize(OtherSplat);
      auto *WideSplat = createSplat(Splat->getOperand(0), Width, getMinPoint(Slice));
      PRINT_INST_NL(WideSplat);
      Operands.push_back(WideSplat);
      continue;
    }

    Value *Seed = OperandsToCoalesce[0];
    for (unsigned index = 1; index < OperandsToCoalesce.size(); ++index) {

      llvm::SmallVector<int, 16> Mask;
      unsigned int SeedSize = getVectorSize(Seed);
      unsigned int VectorSize = SeedSize + getVectorSize(OperandsToCoalesce[index]);

      // in case of splat the right mask is <0,0,,, 0>
      bool IsSeedSplat =
          isa<GenIntrinsicInst>(Seed) && cast<GenIntrinsicInst>(Seed)->isGenIntrinsic(GenISAIntrinsic::GenISA_Splat);
      bool IsOtherSplat =
          isa<GenIntrinsicInst>(OperandsToCoalesce[index]) &&
          cast<GenIntrinsicInst>(OperandsToCoalesce[index])->isGenIntrinsic(GenISAIntrinsic::GenISA_Splat);
      for (unsigned i = 0; i < VectorSize; ++i) {
        if (i < SeedSize)
          Mask.push_back(IsSeedSplat ? 0 : i);
        else
          Mask.push_back(IsOtherSplat ? SeedSize : i);
      }

      auto ShuffleVector = new llvm::ShuffleVectorInst(Seed, OperandsToCoalesce[index], Mask, "coalesced_input");
      IGCLLVM::insertBefore(ShuffleVector, getMinPoint(Slice));
      Seed = ShuffleVector;
      PRINT_INST_NL(ShuffleVector);
    }
    Operands.push_back(Seed);
  }
}

void IGCVectorCoalescer::ShuffleOut(VecArr &Slice, Instruction *WideInstruction) {

  unsigned int VectorSize = getVectorSize(Slice.front());
  unsigned int WideVectorSize = getVectorSize(WideInstruction);
  unsigned int StartIndex = 0;
  // each output goes right after the previous one, ahead of any debug records
  // that refer to the replaced values
  Instruction *InsertPoint = WideInstruction;

  for (auto &El : Slice) {

    llvm::SmallVector<int, 16> Mask;
    // for first one we want to have 0, 1, 2, 3
    // for second one 4, 5, 6, 7
    // that's how shufflevector extracts partials from wider vectors
    // if they are [A, A, A, A, B, B, B, B]
    for (unsigned i = StartIndex; i < StartIndex + VectorSize; ++i)
      Mask.push_back(i);
    StartIndex = VectorSize;

    auto ElementType = llvm::dyn_cast<FixedVectorType>(WideInstruction->getType())->getElementType();
    llvm::VectorType *VectorType = llvm::FixedVectorType::get(ElementType, WideVectorSize);
    llvm::Value *UndefVector = llvm::UndefValue::get(VectorType);

    PRINT_INST_NL(UndefVector);

    auto ShuffleVector = new llvm::ShuffleVectorInst(WideInstruction, UndefVector, Mask, "coalesced_output");
    ShuffleVector->insertAfter(InsertPoint);
    InsertPoint = ShuffleVector;
    PRINT_INST_NL(ShuffleVector);
    El->replaceAllUsesWith(ShuffleVector);
  }
}

void IGCVectorCoalescer::mergeHorizontalSliceIntrinsic(VecArr &Slice) {

  VecVal Operands;
  unsigned int VectorSize = getVectorSize(Slice.front()) * Slice.size();
  IGCLLVM::FixedVectorType *VecType = llvm::dyn_cast<IGCLLVM::FixedVectorType>(Slice.front()->getType());
  llvm::VectorType *vectorType = llvm::FixedVectorType::get(VecType->getElementType(), VectorSize);

  ShuffleIn(Slice, 0, Slice.front()->getNumOperands() - 1, Operands);
  auto IntrinsicID = llvm::cast<IntrinsicInst>(Slice.front())->getIntrinsicID();
  auto *Decl = IGCLLVM::getOrInsertDeclaration(M, IntrinsicID, {vectorType});
  auto *CreatedInst = llvm::CallInst::Create(Decl, Operands);

  CreatedInst->setName("coalesced_intrinsic");
  CreatedInst->setDebugLoc(Slice.front()->getDebugLoc());
  CreatedInst->insertAfter(getMinPoint(Slice));
  PRINT_INST_NL(CreatedInst);

  ShuffleOut(Slice, CreatedInst);
}

void IGCVectorCoalescer::mergeHorizontalSliceBinary(VecArr &Slice) {

  VecVal Operands;
  ShuffleIn(Slice, 0, Slice.front()->getNumOperands(), Operands);

  auto BinaryOpcode = llvm::cast<BinaryOperator>(Slice.front())->getOpcode();
  auto *CreatedInst = BinaryOperator::CreateWithCopiedFlags(BinaryOpcode, Operands[0], Operands[1], Slice.front());
  // use the most restrictive version
  for (auto *I : Slice)
    CreatedInst->andIRFlags(I);

  CreatedInst->setName("coalesced_binary");
  CreatedInst->setDebugLoc(Slice.front()->getDebugLoc());
  CreatedInst->insertAfter(getMinPoint(Slice));
  PRINT_INST_NL(CreatedInst);

  ShuffleOut(Slice, CreatedInst);
}

static bool isIdenticalOrCommuted(Instruction *U, Instruction *I) {
  if (U->isIdenticalToWhenDefined(I))
    return true;
  bool CommutativelyIdentical = llvm::isa<BinaryOperator>(I) && I->isCommutative() && U->isSameOperationAs(I) &&
                                U->getOperand(0) == I->getOperand(1) && U->getOperand(1) == I->getOperand(0);
  return CommutativelyIdentical;
}

// coalescer can prevent later passes in our compiler to do it's job
// most of them are still scalar only
// pairing identical instructions will prevent cse and instcombine
// from cleaning them up later, so we clean up
void IGCVectorCoalescer::addUnique(std::vector<Instruction *> &Unique, Instruction *I) {
  for (Instruction *U : Unique) {
    if (!isIdenticalOrCommuted(U, I))
      continue;
    PRINT_LOG_INST_NL("identical: ", I);
    // the survivor serves both, keep only the flags and metadata both allow
    U->andIRFlags(I);
    llvm::combineMetadataForCSE(U, I, /*DoesKMove=*/false);
    I->replaceAllUsesWith(U);
    return;
  }
  Unique.push_back(I);
}

void IGCVectorCoalescer::processMap(std::unordered_map<unsigned int, std::vector<Instruction *>> &MapOfInstructions) {

  for (auto &El : MapOfInstructions) {

    auto &Vector = El.second;
    // nothing to unify
    if (Vector.size() < 2)
      continue;

    PRINT_DS("uniform instructions: ", Vector);
    VecArr HorizontalSlice;
    for (unsigned i = 0; i < Vector.size() - 1; ++i) {

      unsigned VectorSize = getVectorSize(Vector[i + 0]) * 2;
      // currently our emisison will produce naive results
      // when vector size exceeds the SIMDSize, so we dont want that
      if (VectorSize > SIMDSize) {
        PRINT_INST_NL(Vector[i + 0]);
        PRINT_INST_NL(Vector[i + 1]);
        PRINT_LOG_NL("do not merge, vector size exceeds SIMD");
        continue;
      }

      VecArr Slice = {Vector[i + 0], Vector[i + 1]};
      unsigned WindowSize = IGC_GET_FLAG_VALUE(CoalescerDepWindowSize);
      if (basicCheck(Slice) && !checkDependencyAndTryToEliminate(Slice, WindowSize)) {
        // if we can merge 2 vectors, we merge them immediately
        // more complicated unifying algorithm is easy, but currently unnecessary
        mergeHorizontalSlice(Slice);
        HorizontalSlice.clear();
        // move to next
        ++i;
      } else {
        PRINT_LOG_NL("skip");
        continue;
      }
    }
  }
}

bool IGCVectorCoalescer::runOnFunction(llvm::Function &F) {

  SIMDSize = checkSIMD(F, getAnalysis<MetaDataUtilsWrapper>().getModuleMetaData());
  if (SIMDSize != 16)
    return false;

  CGCtx = getAnalysis<CodeGenContextWrapper>().getCodeGenContext();
  initializeLogFile(F, "coalescer");

  PRINT_LOG_NL("Coalescer 0.1");
  WI = &getAnalysis<WIAnalysis>();

  M = F.getParent();

  std::unordered_map<unsigned int, std::vector<Instruction *>> MapOfIntrinsics;
  std::unordered_map<unsigned int, std::vector<Instruction *>> MapOfBinary;

  for (auto &BB : F) {
    for (auto &Inst : BB) {

      bool isVector = Inst.getType()->isVectorTy();
      if (!isVector)
        continue;

      // uniformity check is hash table lookup with some logic
      if (!WI->isUniform(&Inst))
        continue;

      PRINT_INST_NL((&Inst));
      // we want only llvm intrinsics right now
      if (isIntrinsicSafe(&Inst)) {
        unsigned int IntrinsicID = cast<IntrinsicInst>(&Inst)->getIntrinsicID();
        addUnique(MapOfIntrinsics[IntrinsicID], &Inst);
      } else if (IGC_GET_FLAG_VALUE(CoalescerAllowBinary) && isBinarySafe(&Inst)) {
        unsigned int BinaryId = cast<BinaryOperator>(&Inst)->getOpcode();
        addUnique(MapOfBinary[BinaryId], &Inst);
      }
    }
    processMap(MapOfIntrinsics);
    processMap(MapOfBinary);
    MapOfIntrinsics.clear();
    MapOfBinary.clear();
  }
  return true;
}

char IGCVectCombine::ID = 0;

#define PASS_FLAG4 "igc-vect-combine"
#define PASS_DESCRIPTION4 "Combines vector instructions produced by the vectorizer"
#define PASS_CFG_ONLY4 false
#define PASS_ANALYSIS4 false
IGC_INITIALIZE_PASS_BEGIN(IGCVectCombine, PASS_FLAG4, PASS_DESCRIPTION4, PASS_CFG_ONLY4, PASS_ANALYSIS4)
IGC_INITIALIZE_PASS_DEPENDENCY(CodeGenContextWrapper)
IGC_INITIALIZE_PASS_END(IGCVectCombine, PASS_FLAG4, PASS_DESCRIPTION4, PASS_CFG_ONLY4, PASS_ANALYSIS4)

IGCVectCombine::IGCVectCombine() : FunctionPass(ID) { initializeIGCVectCombinePass(*PassRegistry::getPassRegistry()); };

// recognizes a joint wave broadcast that covers a consecutive ascending
// range of lanes, this is the only form the emitter can turn into an alias
// returns the source register, the helper lane and the covered lane range
bool IGCVectCombine::getJointBroadcastLanes(Value *V, Value *&Src, Value *&HelperLane, unsigned &FirstLane,
                                            unsigned &NumLanes) {

  auto *Broadcast = llvm::dyn_cast<JointWaveBroadcastIntrinsic>(V);
  if (!Broadcast)
    return false;

  auto *Lanes = llvm::dyn_cast<ConstantDataVector>(Broadcast->getLane());
  if (!Lanes)
    return false;

  auto *LaneElementType = llvm::dyn_cast<IntegerType>(Lanes->getType()->getElementType());
  if (!LaneElementType || LaneElementType->getBitWidth() != 32)
    return false;

  NumLanes = Lanes->getNumElements();
  FirstLane = getConstantValueAsInt(Lanes->getElementAsConstant(0));

  // a valid joint wave broadcast can't have negative lane indices anyway,
  // but they are read sign extended and a negative first lane would wrap the
  // consecutive check below and the merged bounds check, reject it up front
  if (FirstLane >= SIMDSize)
    return false;

  for (unsigned i = 1; i < NumLanes; ++i)
    if (getConstantValueAsInt(Lanes->getElementAsConstant(i)) != FirstLane + i)
      return false;

  Src = Broadcast->getSrc();
  HelperLane = Broadcast->getHelperLane();
  return true;
}

// BEFORE:
// %low  = JointWaveBroadcast(%src, <8 x i32> <i32 0 ... i32 7>,  i32 0)
// %high = JointWaveBroadcast(%src, <8 x i32> <i32 8 ... i32 15>, i32 0)
// %concat = shufflevector <8 x float> %low, <8 x float> %high,
//                         <16 x i32> <i32 0 ... i32 15>
//
// AFTER:
// %concat = JointWaveBroadcast(%src, <16 x i32> <i32 0 ... i32 15>, i32 0)
//
// both halves alias the very same register %src lives in, so stitching them
// back together is just a wider view of %src, the shuffle is pure overhead
//
// JointWaveBroadcast is convergent so new concat must be placed at the same bb
// as parents
bool IGCVectCombine::matchJointBroadcastConcat(ShuffleVectorInst *Shuffle) {

  Value *LowSrc = nullptr;
  Value *LowHelperLane = nullptr;
  unsigned LowFirstLane = 0;
  unsigned LowNumLanes = 0;
  if (!getJointBroadcastLanes(Shuffle->getOperand(0), LowSrc, LowHelperLane, LowFirstLane, LowNumLanes))
    return false;

  Value *HighSrc = nullptr;
  Value *HighHelperLane = nullptr;
  unsigned HighFirstLane = 0;
  unsigned HighNumLanes = 0;
  if (!getJointBroadcastLanes(Shuffle->getOperand(1), HighSrc, HighHelperLane, HighFirstLane, HighNumLanes))
    return false;

  PRINT_LOG("joint wave broadcast concat candidate: ");
  PRINT_INST_NL(Shuffle);

  if (LowSrc != HighSrc) {
    PRINT_LOG_NL("halves broadcast different sources");
    return false;
  }

  if (LowHelperLane != HighHelperLane) {
    PRINT_LOG_NL("halves use different helper lanes");
    return false;
  }

  auto *Low = llvm::cast<Instruction>(Shuffle->getOperand(0));
  auto *High = llvm::cast<Instruction>(Shuffle->getOperand(1));
  if (Low->getParent() != High->getParent()) {
    PRINT_LOG_NL("halves live in different blocks");
    return false;
  }

  // the shuffle has to be a plain concatenation, no permutation, no undefs
  ArrayRef<int> Mask = Shuffle->getShuffleMask();
  unsigned NumLanes = LowNumLanes + HighNumLanes;
  if (Mask.size() != NumLanes) {
    PRINT_LOG_NL("shuffle does not cover both halves");
    return false;
  }

  for (unsigned i = 0; i < NumLanes; ++i) {
    if (Mask[i] != (int)i) {
      PRINT_LOG_NL("shuffle is not a plain concatenation");
      return false;
    }
  }

  // the merged broadcast is emitted as an alias, so it has to stay
  // a consecutive ascending in bounds lane range
  if (LowFirstLane + LowNumLanes != HighFirstLane) {
    PRINT_LOG_NL("halves do not form a consecutive lane range");
    return false;
  }

  if (LowFirstLane + NumLanes > SIMDSize) {
    PRINT_LOG_NL("merged lane range is OOB for simd line");
    return false;
  }

  llvm::SmallVector<uint32_t, 16> MergedLanes;
  for (unsigned i = 0; i < NumLanes; ++i)
    MergedLanes.push_back(LowFirstLane + i);

  Value *MergedLaneVector = ConstantDataVector::get(M->getContext(), MergedLanes);

  VecVal Operands = {LowSrc, MergedLaneVector, LowHelperLane};
  llvm::Type *OverloadedType[] = {Shuffle->getType(), LowSrc->getType(), MergedLaneVector->getType()};
  auto *Decl = GenISAIntrinsic::getDeclaration(M, GenISAIntrinsic::GenISA_JointWaveBroadcast, OverloadedType);
  PRINT_DECL_NL(Decl);

  Instruction *Later = IGCLLVM::comesBefore(Low, High) ? High : Low;

  auto *CreatedInst = llvm::CallInst::Create(Decl, Operands);
  CreatedInst->setName("combined_joint_wavebroadcast");
  CreatedInst->setDebugLoc(Later->getDebugLoc());
  IGCLLVM::insertBefore(CreatedInst, IGCLLVM::getNextNonDebugInstruction(Later));

  PRINT_LOG("merged into: ");
  PRINT_INST_NL(CreatedInst);

  Shuffle->replaceAllUsesWith(CreatedInst);
  Shuffle->eraseFromParent();
  return true;
}

bool IGCVectCombine::canMatchVectorMad() {

  if (IGC_IS_FLAG_DISABLED(VectorizerAllowFMADMatching) || IGC_IS_FLAG_ENABLED(DisableMatchMad))
    return false;

  auto *ModMD = CGCtx->getModuleMetaData();
  if (ModMD->isPrecise || ModMD->compOpt.disableMathRefactoring)
    return false;

  if (CGCtx->type == ShaderType::COMPUTE_SHADER && ModMD->disableMatchMadOptimizationForCS)
    return false;

  return true;
}

bool IGCVectCombine::matchUniformMulDistribution(BinaryOperator *Mul) {

  IGC_ASSERT_MESSAGE(llvm::isa<IGCLLVM::FixedVectorType>(Mul->getType()) &&
                         Mul->getType()->getScalarType()->isFloatTy(),
                     "uniform mul distribution expects a float vector fmul");

  auto HasDistributionFlags = [](Instruction *I) {
    return I->hasAllowReassoc() && I->hasNoSignedZeros() && I->hasAllowContract();
  };

  BinaryOperator *Add = nullptr;
  Value *NonUniform = nullptr;
  Value *Uniform = nullptr;
  Value *Factor = nullptr;
  for (unsigned i = 0; i < 2 && !Add; ++i) {
    auto *Candidate = llvm::dyn_cast<BinaryOperator>(Mul->getOperand(i));
    if (!Candidate || !Candidate->hasOneUse())
      continue;

    auto OpCode = Candidate->getOpcode();
    if (OpCode != Instruction::FSub && OpCode != Instruction::FAdd)
      continue;

    Value *Other = Mul->getOperand(1 - i);
    if (!WI->isUniform(Other))
      continue;

    Value *Lhs = Candidate->getOperand(0);
    Value *Rhs = Candidate->getOperand(1);
    if (OpCode == Instruction::FAdd && WI->isUniform(Lhs))
      std::swap(Lhs, Rhs);

    if (WI->isUniform(Lhs) || !WI->isUniform(Rhs))
      continue;

    Add = Candidate;
    NonUniform = Lhs;
    Uniform = Rhs;
    Factor = Other;
  }

  if (!Add)
    return false;

  PRINT_LOG("uniform mul distribution candidate: ");
  PRINT_INST_NL(Mul);

  // #TODO: it might still be profitable if another block is not a loop block
  if (Add->getParent() != Mul->getParent()) {
    PRINT_LOG_NL("candidates for distribution are not in the same BB");
    return false;
  }

  if (!HasDistributionFlags(Add) || !HasDistributionFlags(Mul)) {
    PRINT_LOG_NL("fast math flags do not allow distribution");
    return false;
  }

  // A * C - B is already a mad, distributing it only adds the uniform mul
  auto *PreMul = llvm::dyn_cast<BinaryOperator>(NonUniform);
  if (PreMul && PreMul->getOpcode() == Instruction::FMul) {
    PRINT_LOG_NL("non uniform operand is a product, probably already forms a mad");
    return false;
  }

  // (A - B) * C + D is already a mad
  if (Mul->hasOneUse()) {
    auto *User = llvm::dyn_cast<BinaryOperator>(*Mul->user_begin());
    if (User && (User->getOpcode() == Instruction::FAdd || User->getOpcode() == Instruction::FSub)) {
      PRINT_LOG_NL("product probably already forms a mad with its user, bail");
      return false;
    }
  }

  IGCLLVM::IRBuilder<> Builder(Mul);
  Builder.SetCurrentDebugLocation(Mul->getDebugLoc());

  FastMathFlags FMF = Mul->getFastMathFlags();
  FMF &= Add->getFastMathFlags();
  Builder.setFastMathFlags(FMF);

  Value *UniformMul = Builder.CreateFMul(Uniform, Factor, "uniform_mul");
  Value *DistributedMul = Builder.CreateFMul(NonUniform, Factor, "distributed_mul");
  auto *Distributed = llvm::cast<Instruction>(Add->getOpcode() == Instruction::FSub
                                                  ? Builder.CreateFSub(DistributedMul, UniformMul, "distributed_fsub")
                                                  : Builder.CreateFAdd(DistributedMul, UniformMul, "distributed_fadd"));
  Distributed->setHasAllowReassoc(false);

  PRINT_LOG("distributed into: ");
  PRINT_INST_NL(Distributed);

  Mul->replaceAllUsesWith(Distributed);
  Mul->eraseFromParent();
  Add->eraseFromParent();
  return true;
}

bool IGCVectCombine::runOnFunction(llvm::Function &F) {

  SIMDSize = checkSIMD(F, getAnalysis<MetaDataUtilsWrapper>().getModuleMetaData());
  if (SIMDSize != 16)
    return false;

  CGCtx = getAnalysis<CodeGenContextWrapper>().getCodeGenContext();
  initializeLogFile(F, "vectcombine");

  PRINT_LOG_NL("VectCombine 0.1");

  M = F.getParent();
  WI = &getAnalysis<WIAnalysis>();

  VecArr Shuffles;
  VecArr Muls;
  for (auto &BB : F)
    for (auto &Inst : BB)
      if (llvm::isa<ShuffleVectorInst>(&Inst))
        Shuffles.push_back(&Inst);
      else if (Inst.getOpcode() == Instruction::FMul && llvm::isa<IGCLLVM::FixedVectorType>(Inst.getType()) &&
               Inst.getType()->getScalarType()->isFloatTy())
        Muls.push_back(&Inst);

  bool Changed = false;
  for (auto *Shuffle : Shuffles)
    Changed |= matchJointBroadcastConcat(llvm::cast<ShuffleVectorInst>(Shuffle));

  if (canMatchVectorMad())
    for (auto *Mul : Muls)
      Changed |= matchUniformMulDistribution(llvm::cast<BinaryOperator>(Mul));

  writeLog();
  return Changed;
}
