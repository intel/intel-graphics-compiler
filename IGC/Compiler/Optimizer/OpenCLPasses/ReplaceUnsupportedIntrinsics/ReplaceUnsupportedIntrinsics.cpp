/*========================== begin_copyright_notice ============================

Copyright (C) 2017-2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#include "Compiler/Optimizer/OpenCLPasses/ReplaceUnsupportedIntrinsics/ReplaceUnsupportedIntrinsics.hpp"
#include "Compiler/CodeGenContextWrapper.hpp"
#include "Compiler/CodeGenPublic.h"
#include "Compiler/IGCPassSupport.h"
#include "GenISAIntrinsics/GenIntrinsics.h"
#include "common/igc_regkeys.hpp"

#include "common/LLVMWarningsPush.hpp"
#include "llvm/IR/DerivedTypes.h"
#include "llvm/IR/Module.h"
#include "llvm/IR/Function.h"
#include "llvm/IR/Instructions.h"
#include "llvm/IR/Intrinsics.h"
#include "llvm/IR/IntrinsicInst.h"
#include <llvm/ADT/APFloat.h>
#include <llvm/ADT/APInt.h>
#include <llvm/ADT/FloatingPointMode.h>
#include <llvm/IR/Constant.h>
#include <llvm/IR/Constants.h>
#include <llvm/IR/InstVisitor.h>
#include <llvm/Support/MathExtras.h>
#include "common/LLVMWarningsPop.hpp"
#include "llvmWrapper/IR/DerivedTypes.h"
#include "llvmWrapper/IR/Intrinsics.h"
#include "llvmWrapper/IR/Instructions.h"
#include "llvmWrapper/IR/IRBuilder.h"
#include "llvmWrapper/Support/Alignment.h"
#include "llvmWrapper/Support/TypeSize.h"

#include <llvm/IR/PatternMatch.h>
#include <map>
#include "Probe/Assertion.h"

using namespace llvm;
using namespace IGC;
using IGCLLVM::getAlign;

namespace {
/// ReplaceIntrinsics pass lowers calls to unsupported intrinsics functions.
// Two llvm instrinsics are replaced llvm.memcpy and llvm.memset. Both appear in SPIR spec.
class ReplaceUnsupportedIntrinsics : public llvm::FunctionPass, public llvm::InstVisitor<ReplaceUnsupportedIntrinsics> {
public:
  typedef void (ReplaceUnsupportedIntrinsics::*MemFuncPtr_t)(IntrinsicInst *);
  static char ID;

  ReplaceUnsupportedIntrinsics();

  ~ReplaceUnsupportedIntrinsics() {}

  virtual llvm::StringRef getPassName() const override { return "ReplaceUnsupportedIntrinsics"; }

  virtual bool runOnFunction(llvm::Function &F) override;

  virtual void getAnalysisUsage(llvm::AnalysisUsage &AU) const override { AU.addRequired<CodeGenContextWrapper>(); }

  void visitIntrinsicInst(llvm::IntrinsicInst &I);

private:
  CodeGenContext *m_Ctx = nullptr;
  std::vector<llvm::IntrinsicInst *> m_instsToReplace;

  /// Helper
  ///
  // if the value comes from a bitcast, return the source, otherwise return itself
  Value *SkipBitCast(Value *v) {
    if (BitCastInst *bc = dyn_cast<BitCastInst>(v)) {
      // Don't skip if this is a pointer cast and the addrspace changed
      if (v->getType()->isPointerTy() && bc->getOperand(0)->getType()->isPointerTy() &&
          v->getType()->getPointerAddressSpace() != bc->getOperand(0)->getType()->getPointerAddressSpace()) {
        return v;
      }
      v = bc->getOperand(0);
    }
    return v;
  }

  // Get the largest of power-of-2 value that is <= C AND that can divide C.
  uint32_t getLargestPowerOfTwo(uint32_t C) {
    // If C == 0 (shouldn't happen), return a big one.
    return (C == 0) ? 4096 : (C & (~C + 1));
  }

  MemCpyInst *MemMoveToMemCpy(MemMoveInst *MM);
  Instruction *insertReverseLoop(BasicBlock *Loc, BasicBlock *Post, Value *Length, StringRef BBName);
  Instruction *insertLoop(Instruction *Loc, Value *Length, StringRef BBName);
  Value *replicateScalar(Value *ScalarVal, Type *Ty, Instruction *InsertBefore);
  void generalGroupI8Stream(LLVMContext &C, uint32_t NumI8, alignment_t Align, uint32_t &NumI32, Type **Vecs,
                            uint32_t &L, uint32_t BaseTypeSize);
  // support function for replaceCountTheLeadingZeros
  Value *evaluateCtlzUpto32bit(IGCLLVM::IRBuilder<> *Builder, Value *inVal, Type *singleElementType,
                               Value *canBePoison);
  Value *evaluateCtlz64bit(IGCLLVM::IRBuilder<> *Builder, Value *inVal, Type *singleElementType, Value *canBePoison);

  /// replace member function
  void replaceMemcpy(IntrinsicInst *I);
  void replaceMemset(IntrinsicInst *I);
  void replaceMemMove(IntrinsicInst *I);
  void replaceExpect(IntrinsicInst *I);
  void replaceFunnelShift(IntrinsicInst *I);
  void replaceLRound(IntrinsicInst *I);
  void replaceLRint(IntrinsicInst *I);
  void replaceCountTheLeadingZeros(IntrinsicInst *I);
  void replaceCountTheTrailingZeros(IntrinsicInst *I);
  void replaceCountPopulation(IntrinsicInst *I);
  void replaceMinMax(IntrinsicInst *I);
  void replaceI1MinMax(IntrinsicInst *I);
  void replaceI64MinMax(IntrinsicInst *I);
  void replaceHalvesDivsSqrts(IntrinsicInst *I);
  void replaceVectorReduce(IntrinsicInst *I);
#if LLVM_VERSION_MAJOR >= 17
  void replaceLdexp(IntrinsicInst *I);
#endif
#if LLVM_VERSION_MAJOR >= 22
  void replaceCmp(IntrinsicInst *I);
#endif
#if LLVM_VERSION_MAJOR >= 15
  void replaceIsFpClass(IntrinsicInst *I);
#endif

  static const std::map<Intrinsic::ID, MemFuncPtr_t> m_intrinsicToFunc;
};
} // namespace

// Register pass to igc-opt
#define PASS_FLAG "igc-replace-unsupported-intrinsics"
#define PASS_DESCRIPTION "Replace calls to instrinsics which are not supported by the codegen"
#define PASS_CFG_ONLY false
#define PASS_ANALYSIS false
IGC_INITIALIZE_PASS_BEGIN(ReplaceUnsupportedIntrinsics, PASS_FLAG, PASS_DESCRIPTION, PASS_CFG_ONLY, PASS_ANALYSIS)
IGC_INITIALIZE_PASS_DEPENDENCY(CodeGenContextWrapper)
IGC_INITIALIZE_PASS_END(ReplaceUnsupportedIntrinsics, PASS_FLAG, PASS_DESCRIPTION, PASS_CFG_ONLY, PASS_ANALYSIS)

char ReplaceUnsupportedIntrinsics::ID = 0;

const std::map<Intrinsic::ID, ReplaceUnsupportedIntrinsics::MemFuncPtr_t>
    ReplaceUnsupportedIntrinsics::m_intrinsicToFunc = {
        // clang-format off
    { Intrinsic::fshl,                          &ReplaceUnsupportedIntrinsics::replaceFunnelShift },
    { Intrinsic::fshr,                          &ReplaceUnsupportedIntrinsics::replaceFunnelShift },
    { Intrinsic::memcpy,                        &ReplaceUnsupportedIntrinsics::replaceMemcpy },
    { Intrinsic::memset,                        &ReplaceUnsupportedIntrinsics::replaceMemset },
    { Intrinsic::memmove,                       &ReplaceUnsupportedIntrinsics::replaceMemMove },
    { Intrinsic::expect,                        &ReplaceUnsupportedIntrinsics::replaceExpect },
    { Intrinsic::lround,                        &ReplaceUnsupportedIntrinsics::replaceLRound },
    { Intrinsic::llround,                       &ReplaceUnsupportedIntrinsics::replaceLRound },
    { Intrinsic::lrint,                         &ReplaceUnsupportedIntrinsics::replaceLRint },
    { Intrinsic::llrint,                        &ReplaceUnsupportedIntrinsics::replaceLRint },
    { Intrinsic::ctlz,                          &ReplaceUnsupportedIntrinsics::replaceCountTheLeadingZeros },
    { Intrinsic::cttz,                          &ReplaceUnsupportedIntrinsics::replaceCountTheTrailingZeros },
    { Intrinsic::ctpop,                         &ReplaceUnsupportedIntrinsics::replaceCountPopulation },
    { Intrinsic::smax,                          &ReplaceUnsupportedIntrinsics::replaceMinMax },
    { Intrinsic::smin,                          &ReplaceUnsupportedIntrinsics::replaceMinMax },
    { Intrinsic::umax,                          &ReplaceUnsupportedIntrinsics::replaceMinMax },
    { Intrinsic::umin,                          &ReplaceUnsupportedIntrinsics::replaceMinMax },
    { Intrinsic::experimental_constrained_fdiv, &ReplaceUnsupportedIntrinsics::replaceHalvesDivsSqrts},
    { Intrinsic::experimental_constrained_sqrt, &ReplaceUnsupportedIntrinsics::replaceHalvesDivsSqrts},
#if LLVM_VERSION_MAJOR >= 15
    { Intrinsic::is_fpclass,                    &ReplaceUnsupportedIntrinsics::replaceIsFpClass },
#endif
    { Intrinsic::vector_reduce_and,             &ReplaceUnsupportedIntrinsics::replaceVectorReduce },
    { Intrinsic::vector_reduce_or,              &ReplaceUnsupportedIntrinsics::replaceVectorReduce },
    { Intrinsic::vector_reduce_xor,             &ReplaceUnsupportedIntrinsics::replaceVectorReduce },
    { Intrinsic::vector_reduce_add,             &ReplaceUnsupportedIntrinsics::replaceVectorReduce },
    { Intrinsic::vector_reduce_mul,             &ReplaceUnsupportedIntrinsics::replaceVectorReduce },
    { Intrinsic::vector_reduce_smax,            &ReplaceUnsupportedIntrinsics::replaceVectorReduce },
    { Intrinsic::vector_reduce_smin,            &ReplaceUnsupportedIntrinsics::replaceVectorReduce },
    { Intrinsic::vector_reduce_umax,            &ReplaceUnsupportedIntrinsics::replaceVectorReduce },
    { Intrinsic::vector_reduce_umin,            &ReplaceUnsupportedIntrinsics::replaceVectorReduce },
    { Intrinsic::vector_reduce_fadd,            &ReplaceUnsupportedIntrinsics::replaceVectorReduce },
    { Intrinsic::vector_reduce_fmul,            &ReplaceUnsupportedIntrinsics::replaceVectorReduce },
    { Intrinsic::vector_reduce_fmax,            &ReplaceUnsupportedIntrinsics::replaceVectorReduce },
    { Intrinsic::vector_reduce_fmin,            &ReplaceUnsupportedIntrinsics::replaceVectorReduce },
#if LLVM_VERSION_MAJOR >= 17
    { Intrinsic::ldexp,                         &ReplaceUnsupportedIntrinsics::replaceLdexp },
#endif
#if LLVM_VERSION_MAJOR >= 22
    { Intrinsic::scmp,                          &ReplaceUnsupportedIntrinsics::replaceCmp },
    { Intrinsic::ucmp,                          &ReplaceUnsupportedIntrinsics::replaceCmp },
#endif
        // clang-format on
};

ReplaceUnsupportedIntrinsics::ReplaceUnsupportedIntrinsics() : FunctionPass(ID) {
  initializeReplaceUnsupportedIntrinsicsPass(*PassRegistry::getPassRegistry());
}

MemCpyInst *ReplaceUnsupportedIntrinsics::MemMoveToMemCpy(MemMoveInst *MM) {
  SmallVector<Value *, 5> args;
  for (unsigned i = 0; i < IGCLLVM::getNumArgOperands(MM); i++)
    args.push_back(MM->getArgOperand(i));

  auto *Dst = MM->getRawDest();
  auto *Src = MM->getRawSource();
  auto *Size = MM->getLength();

  Type *Tys[] = {Dst->getType(), Src->getType(), Size->getType()};
  auto *M = MM->getParent()->getParent()->getParent();
  auto TheFn = IGCLLVM::getOrInsertDeclaration(M, Intrinsic::memcpy, Tys);

  auto *MC = cast<MemCpyInst>(MemCpyInst::Create(TheFn, args));
  MC->setDestAlignment(MM->getDestAlign());
  MC->setSourceAlignment(MM->getSourceAlign());
  return MC;
}

// insertReverseLoop - Insert an empty loop at the end of BB 'Loc'.
// The loop's induction variable iterates from 'Length'-1 to 0.
// The return value is the value of the induction variable in the loop's body.
Instruction *ReplaceUnsupportedIntrinsics::insertReverseLoop(BasicBlock *Loc, BasicBlock *Post, Value *Length,
                                                             StringRef BBName) {
  DebugLoc DL = Loc->getTerminator()->getDebugLoc();
  Function *F = Loc->getParent();
  LLVMContext &C = F->getContext();
  IntegerType *LengthType = cast<IntegerType>(Length->getType());
  // Create an alloca for storing the loop's induction variable
  Value *pIV = new AllocaInst(LengthType, 0, "pIV", IGCLLVM::insertPosition(&(*F->getEntryBlock().begin())));
  // Split the BB at the location of the call
  BasicBlock *Pre = Loc;
  // Create a new BB for the loop Body
  BasicBlock *Body = BasicBlock::Create(C, Twine(BBName) + ".body", F, Post);
  ConstantInt *Zero = ConstantInt::get(LengthType, 0);
  ConstantInt *One = ConstantInt::get(LengthType, 1);
  {
    // Remove the unconditional 'br' instruction which will be replaced by a conditional 'br'
    Pre->getTerminator()->eraseFromParent();
    IGCLLVM::IRBuilder<> B(Pre);
    B.SetCurrentDebugLocation(DL);
    // Init the IV
    auto *Init = B.CreateSub(Length, One);
    B.CreateStore(Init, pIV);
    Value *IsContinue = B.CreateICmpSGE(Init, Zero);
    B.CreateCondBr(IsContinue, Body, Post);
  }
  // The induction variable's value
  Instruction *IV;
  {
    // Loop body's Basic Block
    IGCLLVM::IRBuilder<> B(Body);
    B.SetCurrentDebugLocation(DL);
    IV = B.CreateLoad(cast<llvm::AllocaInst>(pIV)->getAllocatedType(), pIV, "IV");
    // User of function will add more instructions at this point ...
    // Decrement the IV and check for end of loop
    Value *Dec = B.CreateSub(IV, One);
    B.CreateStore(Dec, pIV);
    Value *IsContinue = B.CreateICmpSGE(Dec, Zero);
    B.CreateCondBr(IsContinue, Body, Post);
  }
  return IV;
}

// insertLoop - Insert an empty loop before instruction 'Loc'.
// The loop's induction variable iterates from 0 to 'Length'-1.
// The return value is the value of the induction variable in the loop's body.
Instruction *ReplaceUnsupportedIntrinsics::insertLoop(Instruction *Loc, Value *Length, StringRef BBName) {
  DebugLoc DL = Loc->getDebugLoc();
  Function *F = Loc->getParent()->getParent();
  LLVMContext &C = F->getContext();
  IntegerType *LengthType = cast<IntegerType>(Length->getType());
  // Create an alloca for storing the loop's induction variable
  Value *pIV = new AllocaInst(LengthType, 0, "pIV", IGCLLVM::insertPosition(&(*F->getEntryBlock().begin())));
  // Split the BB at the location of the call
  BasicBlock *Pre = Loc->getParent();
  BasicBlock *Post = Pre->splitBasicBlock(BasicBlock::iterator(Loc), Twine(BBName) + ".post");
  // Create a new BB for the loop Body
  BasicBlock *Body = BasicBlock::Create(C, Twine(BBName) + ".body", F, Post);
  {
    // Remove the unconditional 'br' instruction which will be replaced by a conditional 'br'
    Pre->getTerminator()->eraseFromParent();
    IGCLLVM::IRBuilder<> B(Pre);
    B.SetCurrentDebugLocation(DL);
    ConstantInt *Zero = ConstantInt::get(LengthType, 0);
    // Init the IV
    B.CreateStore(Zero, pIV);
    Value *IsContinue = B.CreateICmpULT(Zero, Length);
    B.CreateCondBr(IsContinue, Body, Post);
  }
  // The induction variable's value
  Instruction *IV;
  {
    // Loop body's Basic Block
    IGCLLVM::IRBuilder<> B(Body);
    B.SetCurrentDebugLocation(DL);
    IV = B.CreateLoad(cast<llvm::AllocaInst>(pIV)->getAllocatedType(), pIV, "IV");
    // User of function will add more instructions at this point ...
    // Increment the IV and check for end of loop
    Value *Inc = B.CreateAdd(IV, ConstantInt::get(LengthType, 1));
    B.CreateStore(Inc, pIV);
    Value *IsContinue = B.CreateICmpULT(Inc, Length);
    B.CreateCondBr(IsContinue, Body, Post);
  }
  return IV;
}

Value *ReplaceUnsupportedIntrinsics::replicateScalar(Value *ScalarVal, Type *Ty, Instruction *InsertBefore) {
  IGCLLVM::FixedVectorType *VTy = dyn_cast<IGCLLVM::FixedVectorType>(Ty);
  Type *ETy = VTy ? VTy->getElementType() : Ty;
  uint32_t sBits = (unsigned int)ScalarVal->getType()->getPrimitiveSizeInBits();
  uint32_t nBits = (unsigned int)ETy->getPrimitiveSizeInBits();
  IGC_ASSERT(sBits);
  IGC_ASSERT_MESSAGE((nBits % sBits) == 0, "Type mismatch in replicateScalar!");
  IGC_ASSERT_MESSAGE(nBits <= 64, "Type mismatch in replicateScalar!");
  uint32_t ratio = nBits / sBits;

  IGCLLVM::IRBuilder<> Builder(InsertBefore);
  Value *NewVal;
  if (ratio > 1) {
    if (ConstantInt *CI = dyn_cast<ConstantInt>(ScalarVal)) {
      uint64_t s = CI->getZExtValue();
      uint64_t n = s;
      for (unsigned i = 1; i < ratio; ++i) {
        n = (n << sBits) | s;
      }
      NewVal = ConstantInt::get(ETy, n);
    } else {
      Value *nScalarVal = Builder.CreateZExt(ScalarVal, ETy);
      NewVal = nScalarVal;
      for (unsigned i = 1; i < ratio; ++i) {
        NewVal = Builder.CreateShl(NewVal, sBits);
        NewVal = Builder.CreateAdd(NewVal, nScalarVal);
      }
    }
  } else {
    NewVal = ScalarVal;
  }

  Value *Res;
  if (VTy) {
    Res = UndefValue::get(VTy);
    Type *TyI32 = Type::getInt32Ty(ScalarVal->getContext());
    for (unsigned i = 0; i < VTy->getNumElements(); ++i) {
      Value *Idx = ConstantInt::get(TyI32, i);
      Res = Builder.CreateInsertElement(Res, NewVal, Idx);
    }
  } else {
    Res = NewVal;
  }
  return Res;
}

// A help functions to generate vector load or stores for efficient
// memory operations.
// However, if size of base type is to kept the generated vectors will be different
// <8xi32>  for size of the base type = 32
// <16xi16> for size of the base type = 16
//
// generalGroupI8Stream() groups a stream of i8 into a stream of <8xi32> or <16xi16> as
// much as possible. Then for the remaining i8's ( < 32), group them
// into vectors of element type i32(i16) and/or i8. This results in at most
// the following 5 vectors and/or scalars:
//    <4xi32>, <3xi32> or <2xi32>, i32, <2xi8>, i8 or
//    <8xi16>, <4xi16>, <2xi16>, i16, i8
// Note that we will not generate <3xi8> (see also the code for details).
// For example, given 127 i8's, we can
// have:
//   <8xi32>, <8xi32>, <8xi32>, <4xi32>, <3xi32>, <2xi8>, i8
//
// The grouping result are kept in Vecs, L (actual length of Vecs),
// and NumI32 (the number of <8xi32>, ie. the number of Vecs[0]. For all
// the other vectors/scalars, ie Vecs[1 : L-1], the number is always 1).
// For the above case, they are:
//    Vecs[0] = <8xi32>
//    Vecs[1] = <4xi32>
//    Vecs[2] = <3xi32>
//    Vecs[3] = <2xi8>
//    Vecs[4] = i8
//    L = 5;
//    NumI32 = 3;
//
// We may generate <3xi32>, but not <3xi8> as <3xi32> can be loaded
// or stored by a single send instruction, where <3xi8> cannot (even
// <3xi8> can be splitted later in VectorProcessing, but it's better
// not generate <3xi8> vector in the first place).
//
// The same example with given 127 i8's but with keeping size of base
// type of initial vector as 16 we can have:
//   <16xi16>, <16xi16>, <16xi16>, <8xi16>, <4xi16>, <2xi16>, i16, i8
//
// The grouping result are kept in Vecs, L (actual length of Vecs),
// and NumI32 (the number of <16xi16>, ie. the number of Vecs[0]. For all
// the other vectors/scalars, ie Vecs[1 : L-1], the number is always 1).
// For the above case, they are:
//    Vecs[0] = <16xi16>
//    Vecs[1] = <8xi16>
//    Vecs[2] = <4xi16>
//    Vecs[3] = <2xi16>
//    Vecs[4] = i16
//    Vecs[5] = i8
//    L = 6;
//    NumI32 = 3;
//
// Note that Vecs[] should be allocated by callers with enough space
// to hold all vectors (6 should be enough; 1 for <8xi32>(<16xi16>),
// 5 for the others).
// We want from <4x<2xhalf>> [with size of the base type 16(half)]
// generate <8xi16> not <4xi32>
// Default BaseTypeSize=32 means that we don't concern about keeping
// size of the base type
void ReplaceUnsupportedIntrinsics::generalGroupI8Stream(LLVMContext &C, uint32_t NumI8, alignment_t Align,
                                                        uint32_t &VectorsNum, Type **Vecs, uint32_t &L,
                                                        uint32_t BaseTypeSize = 32) {
  VectorsNum = NumI8 / 32; // size of <8xi32> = 32. count of <8xi32> or <16xi16>
  uint32_t RemI8 = NumI8 % 32;
  uint32_t BaseTypeSizeInBytes = BaseTypeSize / 8;
  uint32_t CntI = RemI8 / BaseTypeSizeInBytes;  // the number of i32(0..7) or i16(0..15)
  uint32_t CntI8 = RemI8 % BaseTypeSizeInBytes; // remaining number of i8(0-3) - for base_type_size = 32 or
                                                //                     i8(0-1) - for base_type_size = 16

  // To process all cases (3 for i32 and 4 for i16: it depends of how much CntI do we have)
  uint32_t Power = 256 / BaseTypeSize; // i32: (256 / 32) = 0b1000 = 8
                                       // i16: (256 / 16) = 0b10000 = 16

  Type *BaseType = Type::getIntNTy(C, BaseTypeSize);
  Type *TyI8 = Type::getInt8Ty(C);

  uint32_t n = 0;
  Vecs[n++] = IGCLLVM::FixedVectorType::get(BaseType, Power);

  while ((Power >>= 1) > 1) {
    if (CntI >= Power) {
      Vecs[n++] = IGCLLVM::FixedVectorType::get(BaseType, Power);
      CntI -= Power;
    }
    if (CntI == 3 && BaseTypeSize == 32 &&
        Align >= 4) // special case for <8xi32> not to generate <3xi8> but to generate <3xi32>
    {
      Vecs[n++] = IGCLLVM::FixedVectorType::get(BaseType, 3);
      CntI = 0;
      break;
    }
  }
  if (CntI >= 1) {
    Vecs[n++] = BaseType;
    CntI -= Power; // Assume that pow should be 1 to generate i32(i16) and not <1xi32>(<1xi16>)
  }
  IGC_ASSERT_MESSAGE(CntI == 0, "Did not handle all types of base_type");

  Power = BaseTypeSize / 4; // i32: 32 / 8 = 4
                            // i16: 16 / 8 = 2
  while ((Power >>= 1) > 1) {
    if (CntI8 >= Power) {
      Vecs[n++] = IGCLLVM::FixedVectorType::get(TyI8, Power);
      CntI8 -= Power;
    }
  }
  if (CntI8 >= 1) {
    Vecs[n++] = TyI8;
    CntI8 -= Power; // Assume that pow should be 1 to generate i8 not <1xi8>
  }
  IGC_ASSERT_MESSAGE(CntI8 == 0, "Did not handle all types of I8");

  L = n;
}

void ReplaceUnsupportedIntrinsics::replaceMemcpy(IntrinsicInst *I) {
  // The idea is to convert
  //
  //   memcpy (i8* Dst, i8* Src, len)
  //
  // into a vector load and store for cases where "len" is
  // constant. If "len" isn't constant,  just use i8 copy as
  // this should not happen with OCL code (all memcpy is
  // generated by the compiler for cases such as structure
  // assignment, etc.)
  //
  // If len is constant, it will be transferred to
  //
  //   lenv8 = len / 32 (<8xi32>);
  //   len_rem = len % 32;
  //
  //   // main loop
  //   dstV8 = bitcast Dst, <8xi32>*
  //   srcV8 = bitcast Src, <8xi32>*
  //   for(i=0; i < lenv8; ++i)
  //     dstV8[i] = srcV8[i];
  //
  //   // epilog, process remaining elements
  //   for(i=0; i < len_rem; ++i)
  //     Dst[lenv8*32 + i] = Src[lenv8*32 + i];
  //
  //   Note that the above epilog loop is optimized away with
  //   as much as possible <nxi32> and <mxi8> loads and stores
  //   or if we want to keep size of the base type
  //   (for 16bit there will be <nxi16> and <mxi8>)
  //
  // Selecting 8 as vector length or 16 in case of i16 is due to
  // that A64 messages can load eight i32 or sixteen i16 per SIMD channel.
  // A32 will have 2 loads/stores for each vector, which is still efficient.
  // Unaligned vector will be handled correctly and effciently later
  // in vector load and store emit.
  MemCpyInst *MC = cast<MemCpyInst>(I);
  Value *Dst = MC->getRawDest();
  Value *Src = MC->getRawSource();
  Value *LPCount = MC->getLength();
  alignment_t Align = MC->getDestAlign().valueOrOne().value();
  alignment_t SrcAlign = MC->getSourceAlign().valueOrOne().value();
  const bool IsVolatile = MC->isVolatile();
  const uint32_t SrcAS = MC->getSourceAddressSpace();
  const uint32_t DstAS = MC->getDestAddressSpace();

  LLVMContext &C = MC->getContext();
  Type *TySrcPtrI8 = IGCLLVM::getInt8PtrTy(C, SrcAS);
  Type *TyDstPtrI8 = IGCLLVM::getInt8PtrTy(C, DstAS);

  IGCLLVM::IRBuilder<> Builder(MC);

  // BaseSize == 32 if we want to handle algorithm in general way
  // or different value if want to keep size of base type to further optimizations
  PointerType *ptrTy = cast<PointerType>(Dst->stripPointerCasts()->getType());
  uint32_t BaseSize = 0;
  Type *RawDstType = IGCLLVM::isPointerTy(ptrTy)
                         ? Builder.getInt8Ty()
                         : IGCLLVM::getNonOpaquePtrEltTy(ptrTy); // Legacy code: getNonOpaquePtrEltTy
  if (Type *BaseType = GetBaseType(RawDstType))
    BaseSize = BaseType->getScalarSizeInBits();

  if (BaseSize != 16)
    // size 32 is equal to size of i32, so general algorithm will be applied
    BaseSize = 32;

  ConstantInt *CI = dyn_cast<ConstantInt>(LPCount);
  if (CI) {
    uint32_t Count = (uint32_t)CI->getZExtValue();

    Type *VecTys[8];
    uint32_t Len, NewCount;
    generalGroupI8Stream(C, Count, Align, NewCount, VecTys, Len, BaseSize);

    Value *NewSrc, *NewDst, *vDst, *vSrc;
    uint32_t BOfst = 0; // Byte offset

    // First, insert main loop before MC.
    // Note that if NewCount is small, we may directly generate ld/st
    // without generating the loop.
    if (NewCount > 0) {
      vSrc = Builder.CreateBitCast(SkipBitCast(Src), IGCLLVM::PointerType::get(VecTys[0], SrcAS), "memcpy_vsrc");
      vDst = Builder.CreateBitCast(SkipBitCast(Dst), IGCLLVM::PointerType::get(VecTys[0], DstAS), "memcpy_vdst");

      // getPrimitiveSizeInBits() should be enough, no need to
      // use DataLayout to get target-dependent size.
      uint32_t SZ = (unsigned int)(VecTys[0]->getPrimitiveSizeInBits() / 8);

      // To set alignment correctly
      alignment_t adjust_align = getLargestPowerOfTwo(SZ);
      Align = adjust_align < Align ? adjust_align : Align;
      SrcAlign = adjust_align < SrcAlign ? adjust_align : SrcAlign;

      // If NewCount is less than the threshold, don't generate loop.
      if (NewCount < IGC_GET_FLAG_VALUE(MemCpyLoweringUnrollThreshold)) {
        for (unsigned i = 0; i < NewCount; ++i) {
          Value *tSrc = Builder.CreateConstGEP1_32(VecTys[0], vSrc, i);
          Value *tDst = Builder.CreateConstGEP1_32(VecTys[0], vDst, i);
          LoadInst *L = Builder.CreateAlignedLoad(VecTys[0], tSrc, getAlign(SrcAlign), IsVolatile);
          (void)Builder.CreateAlignedStore(L, tDst, getAlign(Align), IsVolatile);
        }
      } else {
        Value *NewLPCount = ConstantInt::get(LPCount->getType(), NewCount);
        Instruction *IV = insertLoop(MC, NewLPCount, "memcpy");
        {
          IGCLLVM::IRBuilder<> B(&(*++BasicBlock::iterator(IV)));
          Value *tSrc = B.CreateGEP(VecTys[0], vSrc, IV);
          Value *tDst = B.CreateGEP(VecTys[0], vDst, IV);
          LoadInst *L = B.CreateAlignedLoad(VecTys[0], tSrc, getAlign(SrcAlign), IsVolatile);
          (void)B.CreateAlignedStore(L, tDst, getAlign(Align), IsVolatile);
        }
      }

      BOfst = NewCount * SZ;
    }

    // Second, generate epilog code before MC.
    // Note that as MC has been moved to a different BB by
    //   inserting the main loop! Reset it to MC.
    Builder.SetInsertPoint(MC);
    if (Len > 1) {
      Src = Builder.CreateBitCast(SkipBitCast(Src), TySrcPtrI8, "memcpy_src");
      Dst = Builder.CreateBitCast(SkipBitCast(Dst), TyDstPtrI8, "memcpy_dst");
    }
    for (unsigned i = 1; i < Len; ++i) {
      uint32_t SZ = (unsigned int)VecTys[i]->getPrimitiveSizeInBits() / 8;
      alignment_t adjust_align = getLargestPowerOfTwo(SZ);
      Align = adjust_align < Align ? adjust_align : Align;
      SrcAlign = adjust_align < SrcAlign ? adjust_align : SrcAlign;
      NewSrc = BOfst > 0 ? Builder.CreateConstGEP1_32(Builder.getInt8Ty(), Src, BOfst) : Src;
      NewDst = BOfst > 0 ? Builder.CreateConstGEP1_32(Builder.getInt8Ty(), Dst, BOfst) : Dst;
      vSrc = Builder.CreateBitCast(SkipBitCast(NewSrc), IGCLLVM::PointerType::get(VecTys[i], SrcAS), "memcpy_rem");
      vDst = Builder.CreateBitCast(SkipBitCast(NewDst), IGCLLVM::PointerType::get(VecTys[i], DstAS), "memcpy_rem");
      LoadInst *L = Builder.CreateAlignedLoad(VecTys[i], vSrc, getAlign(SrcAlign), IsVolatile);
      (void)Builder.CreateAlignedStore(L, vDst, getAlign(Align), IsVolatile);
      BOfst += SZ;
    }
  } else {
    Src = Builder.CreateBitCast(SkipBitCast(Src), TySrcPtrI8, "memcpy_src");
    Dst = Builder.CreateBitCast(SkipBitCast(Dst), TyDstPtrI8, "memcpy_dst");
    // Fall back to i8 copy
    Instruction *IV = insertLoop(MC, LPCount, "memcpy");
    {
      IGCLLVM::IRBuilder<> B(&(*++BasicBlock::iterator(IV)));
      Value *tSrc = B.CreateGEP(Builder.getInt8Ty(), Src, IV);
      Value *tDst = B.CreateGEP(Builder.getInt8Ty(), Dst, IV);
      LoadInst *L = B.CreateAlignedLoad(Builder.getInt8Ty(), tSrc, getAlign(1), IsVolatile);
      (void)B.CreateAlignedStore(L, tDst, getAlign(1), IsVolatile);
    }
  }
  MC->eraseFromParent();
}

void ReplaceUnsupportedIntrinsics::replaceMemMove(IntrinsicInst *I) {
  MemMoveInst *MM = cast<MemMoveInst>(I);
  Value *Dst = MM->getRawDest();
  Value *Src = MM->getRawSource();
  Value *LPCount = MM->getLength();
  const alignment_t Align = MM->getDestAlign().valueOrOne().value();
  const alignment_t SrcAlign = MM->getSourceAlign().valueOrOne().value();
  const bool IsVolatile = MM->isVolatile();
  const uint32_t SrcAS = MM->getSourceAddressSpace();
  const uint32_t DstAS = MM->getDestAddressSpace();

  // If non-generic address spaces mismatch, they can't alias
  // and we can do a memcpy.

  if (SrcAS < ADDRESS_SPACE_NUM_ADDRESSES && DstAS < ADDRESS_SPACE_NUM_ADDRESSES && SrcAS != ADDRESS_SPACE_GENERIC &&
      DstAS != ADDRESS_SPACE_GENERIC && SrcAS != DstAS) {
    auto *MemCpy = MemMoveToMemCpy(MM);
    IGCLLVM::insertBefore(MemCpy, MM);
    replaceMemcpy(MemCpy);
    MM->eraseFromParent();
    return;
  }

  LLVMContext &C = MM->getContext();
  Type *TySrcPtrI8 = IGCLLVM::getInt8PtrTy(C, SrcAS);
  Type *TyDstPtrI8 = IGCLLVM::getInt8PtrTy(C, DstAS);

  auto *F = MM->getParent()->getParent();

  IGCLLVM::IRBuilder<> B(MM);

  auto *i8Src = B.CreateBitCast(SkipBitCast(Src), TySrcPtrI8, "memcpy_src");
  auto *i8Dst = B.CreateBitCast(SkipBitCast(Dst), TyDstPtrI8, "memcpy_dst");

  // Setup control flow to do:
  // if (Src < Dst)
  //   reverse copy data
  // else
  //   normal copy (such as memcpy())

  // Src < Dst
  Value *pCmp = nullptr;
  {
    auto *cmpCastSrc = (DstAS == ADDRESS_SPACE_GENERIC) ? B.CreateAddrSpaceCast(i8Src, TyDstPtrI8) : i8Src;
    auto *cmpCastDst = (SrcAS == ADDRESS_SPACE_GENERIC) ? B.CreateAddrSpaceCast(i8Dst, TySrcPtrI8) : i8Dst;

    pCmp = B.CreateICmpULT(cmpCastSrc, cmpCastDst);
  }

  auto *Pre = MM->getParent();
  auto *Post = Pre->splitBasicBlock(MM, "memmove.post");

  Pre->getTerminator()->eraseFromParent();

  auto *BBTrue = BasicBlock::Create(C, "memmove.true", F, Post);
  auto *BBFalse = BasicBlock::Create(C, "memmove.false", F, Post);

  B.SetInsertPoint(Pre);
  B.CreateCondBr(pCmp, BBTrue, BBFalse);

  B.SetInsertPoint(BBTrue);
  B.CreateBr(Post);
  B.SetInsertPoint(BBFalse);
  B.CreateBr(Post);

  auto *CI = dyn_cast<ConstantInt>(LPCount);
  if (CI) {
    uint32_t Count = (uint32_t)CI->getZExtValue();

    // noop
    if (Count == 0) {
      MM->eraseFromParent();
      return;
    }

    Type *VecTys[8];
    uint32_t Len, NewCount;
    generalGroupI8Stream(C, Count, Align, NewCount, VecTys, Len);

    // for true block (Src < Dst), do a reverse copy.
    {
      B.SetInsertPoint(BBTrue->getTerminator());

      // calculate byte offsets so we can walk backwards through them
      SmallVector<uint, 8> byteOffsets{0};

      {
        uint32_t SZ = (unsigned int)(VecTys[0]->getPrimitiveSizeInBits() / 8);
        uint32_t BOfst = NewCount * SZ;

        for (unsigned i = 1; i < Len; i++) {
          byteOffsets.push_back(BOfst);
          uint32_t SZ = (unsigned int)(VecTys[i]->getPrimitiveSizeInBits() / 8);
          BOfst += SZ;
        }
      }

      // emit the smaller than <8 x i32> stores
      for (unsigned i = Len - 1; i >= 1; i--) {
        uint offset = byteOffsets[i];
        alignment_t newAlign = MinAlign(Align, offset);
        alignment_t newSrcAlign = MinAlign(SrcAlign, offset);
        auto *tSrc = B.CreateConstGEP1_32(B.getInt8Ty(), i8Src, offset);
        auto *tDst = B.CreateConstGEP1_32(B.getInt8Ty(), i8Dst, offset);

        auto *vSrc = B.CreateBitCast(SkipBitCast(tSrc), IGCLLVM::PointerType::get(VecTys[i], SrcAS), "memcpy_rem");
        auto *vDst = B.CreateBitCast(SkipBitCast(tDst), IGCLLVM::PointerType::get(VecTys[i], DstAS), "memcpy_rem");
        LoadInst *L = B.CreateAlignedLoad(VecTys[i], vSrc, getAlign(newSrcAlign), IsVolatile);
        (void)B.CreateAlignedStore(L, vDst, getAlign(newAlign), IsVolatile);
      }

      // now emit the <8 x i32> stores
      auto *vSrc = B.CreateBitCast(SkipBitCast(Src), IGCLLVM::PointerType::get(VecTys[0], SrcAS), "memcpy_vsrc");
      auto *vDst = B.CreateBitCast(SkipBitCast(Dst), IGCLLVM::PointerType::get(VecTys[0], DstAS), "memcpy_vdst");
      // If NewCount is less than the threshold, don't generate loop.
      uint32_t SZ = (unsigned int)(VecTys[0]->getPrimitiveSizeInBits() / 8);
      alignment_t newAlign = MinAlign(Align, SZ);
      alignment_t newSrcAlign = MinAlign(SrcAlign, SZ);
      if (NewCount < IGC_GET_FLAG_VALUE(MemCpyLoweringUnrollThreshold)) {
        for (unsigned i = 0; i < NewCount; i++) {
          unsigned idx = NewCount - 1 - i;
          auto *tSrc = B.CreateConstGEP1_32(VecTys[0], vSrc, idx);
          auto *tDst = B.CreateConstGEP1_32(VecTys[0], vDst, idx);
          LoadInst *L = B.CreateAlignedLoad(VecTys[0], tSrc, getAlign(newSrcAlign), IsVolatile);
          (void)B.CreateAlignedStore(L, tDst, getAlign(newAlign), IsVolatile);
        }
      } else {
        auto *NewLPCount = ConstantInt::get(LPCount->getType(), NewCount);
        Instruction *IV = insertReverseLoop(BBTrue, Post, NewLPCount, "memmmove");
        {
          IGCLLVM::IRBuilder<> B(&(*++BasicBlock::iterator(IV)));
          Value *tSrc = B.CreateGEP(VecTys[0], vSrc, IV);
          Value *tDst = B.CreateGEP(VecTys[0], vDst, IV);
          LoadInst *L = B.CreateAlignedLoad(VecTys[0], tSrc, getAlign(newSrcAlign), IsVolatile);
          (void)B.CreateAlignedStore(L, tDst, getAlign(newAlign), IsVolatile);
        }
      }
    }

    // for false block (Src >= Dst), just a plain memcpy.
    {
      auto *MemCpy = MemMoveToMemCpy(MM);
      IGCLLVM::insertBefore(MemCpy, BBFalse->getTerminator());
      replaceMemcpy(MemCpy);
    }
  } else {
    // (Src < Dst)
    {
      B.SetInsertPoint(BBTrue->getTerminator());
      // Fall back to i8 copy
      Instruction *IV = insertReverseLoop(BBTrue, Post, LPCount, "memmove");
      {
        IGCLLVM::IRBuilder<> B(&(*++BasicBlock::iterator(IV)));
        Value *tSrc = B.CreateGEP(B.getInt8Ty(), i8Src, IV);
        Value *tDst = B.CreateGEP(B.getInt8Ty(), i8Dst, IV);
        LoadInst *L = B.CreateAlignedLoad(B.getInt8Ty(), tSrc, getAlign(1), IsVolatile);
        (void)B.CreateAlignedStore(L, tDst, getAlign(1), IsVolatile);
      }
    }

    // for false block (Src >= Dst), just a plain memcpy.
    {
      auto *MemCpy = MemMoveToMemCpy(MM);
      IGCLLVM::insertBefore(MemCpy, BBFalse->getTerminator());
      replaceMemcpy(MemCpy);
    }
  }

  MM->eraseFromParent();
}

void ReplaceUnsupportedIntrinsics::replaceMemset(IntrinsicInst *I) {
  // Same idea as replaceMemcpy (see comment of replaceMemcpy).
  MemSetInst *MS = cast<MemSetInst>(I);
  Value *Dst = MS->getRawDest();
  Value *Src = MS->getValue();
  Value *LPCount = MS->getLength();
  uint32_t Align = MS->getDestAlign().valueOrOne().value();
  const bool IsVolatile = MS->isVolatile();
  const uint32_t AS = MS->getDestAddressSpace();

  LLVMContext &C = MS->getContext();
  Type *TyPtrI8 = IGCLLVM::getInt8PtrTy(C, AS);

  IGCLLVM::IRBuilder<> Builder(MS);

  // BaseSize == 32 if we want to handle algorithm in general way
  // or different value if want to keep size of base type to further optimizations
  uint32_t BaseSize = 0;
  PointerType *ptrTy = cast<PointerType>(Dst->stripPointerCasts()->getType());

  // For typed pointers we can get a type from more complex type
  // like e.g. struct by using GetBaseType(), but for opaque pointers
  // we also need to be able to deduce this type, so we can get this
  // from investigating instructions and then using GetBaseType().
  Type *RawDstType = Builder.getInt8Ty();
  if (IGCLLVM::isPointerTy(ptrTy)) {
    if (auto *alloca = dyn_cast<AllocaInst>(Dst))
      RawDstType = alloca->getAllocatedType();
    else if (auto *gep = dyn_cast<GetElementPtrInst>(Dst))
      RawDstType = gep->getResultElementType();
    else if (auto *gv = dyn_cast<GlobalVariable>(Dst))
      RawDstType = gv->getValueType();
  } else {
    RawDstType = IGCLLVM::getNonOpaquePtrEltTy(ptrTy);
  }

  if (Type *BaseType = GetBaseType(RawDstType))
    BaseSize = BaseType->getScalarSizeInBits();

  if (BaseSize != 16)
    // size 32 is equal to size of i32, so general algorithm will be applied
    BaseSize = 32;

  ConstantInt *CI = dyn_cast<ConstantInt>(LPCount);
  if (CI) {
    uint32_t Count = (uint32_t)CI->getZExtValue();

    Type *VecTys[8];
    uint32_t Len, NewCount;
    generalGroupI8Stream(C, Count, Align, NewCount, VecTys, Len, BaseSize);

    Value *NewDst, *vDst, *vSrc;
    uint32_t BOfst = 0; // Byte offset

    // First, insert main loop before MC.
    if (NewCount > 0) {
      PointerType *PTy = IGCLLVM::PointerType::get(VecTys[0], AS);
      vSrc = replicateScalar(Src, VecTys[0], MS);
      vDst = Builder.CreateBitCast(SkipBitCast(Dst), PTy, "memset_vdst");

      // getPrimitiveSizeInBits() should be enough, no need to
      // use DataLayout to get target-dependent size.
      uint32_t SZ = (unsigned int)(VecTys[0]->getPrimitiveSizeInBits() / 8);

      // To set alignment correctly
      uint32_t adjust_align = getLargestPowerOfTwo(SZ);
      Align = adjust_align < Align ? adjust_align : Align;

      // If NewCount is less than the threshold, don't generate loop.
      if (NewCount < IGC_GET_FLAG_VALUE(MemCpyLoweringUnrollThreshold)) {
        for (unsigned i = 0; i < NewCount; ++i) {
          Value *tDst = Builder.CreateConstGEP1_32(VecTys[0], vDst, i);
          (void)Builder.CreateAlignedStore(vSrc, tDst, getAlign(Align), IsVolatile);
        }
      } else {
        Value *NewLPCount = ConstantInt::get(LPCount->getType(), NewCount);
        Instruction *IV = insertLoop(MS, NewLPCount, "memset");
        {
          IGCLLVM::IRBuilder<> B(&(*++BasicBlock::iterator(IV)));
          Value *tDst = B.CreateGEP(VecTys[0], vDst, IV);
          (void)B.CreateAlignedStore(vSrc, tDst, getAlign(Align), IsVolatile);
        }
      }

      // Set offset for the remaining elements
      BOfst = NewCount * SZ;
    }

    // Second, generate epilog code before MS.
    // Note that as MC has been moved to a different BB by
    //   inserting the main loop! Reset it to MS.
    Builder.SetInsertPoint(MS);
    if (Len > 1) {
      Dst = Builder.CreateBitCast(SkipBitCast(Dst), TyPtrI8, "memset_dst");
    }
    for (unsigned i = 1; i < Len; ++i) {
      uint32_t SZ = (unsigned int)VecTys[i]->getPrimitiveSizeInBits() / 8;
      uint32_t adjust_align = getLargestPowerOfTwo(SZ);
      Align = adjust_align < Align ? adjust_align : Align;
      PointerType *PTy = IGCLLVM::PointerType::get(VecTys[i], AS);
      NewDst = BOfst > 0 ? Builder.CreateConstGEP1_32(Builder.getInt8Ty(), Dst, BOfst) : Dst;
      vSrc = replicateScalar(Src, VecTys[i], MS);
      vDst = Builder.CreateBitCast(SkipBitCast(NewDst), PTy, "memset_rem");
      (void)Builder.CreateAlignedStore(vSrc, vDst, getAlign(Align), IsVolatile);
      BOfst += SZ;
    }
  } else {
    Dst = Builder.CreateBitCast(SkipBitCast(Dst), TyPtrI8, "memset_dst");
    // Fall back to i8 copy
    Instruction *IV = insertLoop(MS, LPCount, "memset");
    {
      IGCLLVM::IRBuilder<> B(&(*++BasicBlock::iterator(IV)));
      Value *tDst = B.CreateGEP(Builder.getInt8Ty(), Dst, IV);
      (void)B.CreateAlignedStore(Src, tDst, getAlign(Align), IsVolatile);
    }
  }
  MS->eraseFromParent();
}

void ReplaceUnsupportedIntrinsics::replaceExpect(IntrinsicInst *MS) {
  MS->replaceAllUsesWith(MS->getOperand(0));
  MS->eraseFromParent();
}

/*
  Replaces llvm.fshl.* and llvm.fshr.* funnel shift intrinsics.
  E.g. for fshl we would produce a following sequence:
  %r = call i8 @llvm.fshl.i8(i8 %a, i8 %b, i8 %c) =>
  %modRes = and i8 %c, 7         // (urem i8 %c, 8 ) get the modulo of shift value
  %subRes = sub i8 8, %modRes    // subtract from the type's number of bits
  %shlRes = shl i8 %a, %modRes   // shift the bits according to instruction spec
  %shrRes = lshr i8 %b, %subRes
  %r = or i8 %shlRes, %shrRes    // compose the final result
*/
void ReplaceUnsupportedIntrinsics::replaceFunnelShift(IntrinsicInst *I) {
  IGC_ASSERT(I->getIntrinsicID() == Intrinsic::fshl || I->getIntrinsicID() == Intrinsic::fshr);
  IGCLLVM::IRBuilder<> Builder(I);
  unsigned sizeInBits = I->getArgOperand(0)->getType()->getScalarSizeInBits();

  // Don't replace rotate
  if (I->getArgOperand(0) == I->getArgOperand(1) && !I->getType()->isVectorTy() &&
      m_Ctx->platform.supportRotateInstruction()) {
    if (m_Ctx->platform.supportQWRotateInstructions() && sizeInBits == 64) {
      return;
    }
    if (sizeInBits == 16 || sizeInBits == 32) {
      return;
    }
  }

  IGC_ASSERT(isPowerOf2_32(sizeInBits));
  Value *numBits = Builder.getIntN(sizeInBits, sizeInBits);
  Value *mask = Builder.getIntN(sizeInBits, sizeInBits - 1);
  if (auto IVT = dyn_cast<IGCLLVM::FixedVectorType>(I->getType())) {
    numBits =
        ConstantVector::getSplat(IGCLLVM::getElementCount((uint32_t)IVT->getNumElements()), cast<Constant>(numBits));
    mask = ConstantVector::getSplat(IGCLLVM::getElementCount((uint32_t)IVT->getNumElements()), cast<Constant>(mask));
  }
  auto shiftModulo = Builder.CreateAnd(I->getArgOperand(2), mask);
  Value *isZeroShift = Builder.CreateICmpEQ(shiftModulo, Constant::getNullValue(shiftModulo->getType()));
  auto negativeShift = Builder.CreateSub(numBits, shiftModulo);
  if (I->getIntrinsicID() == Intrinsic::fshr) {
    std::swap(shiftModulo, negativeShift);
  }
  auto upperShifted = Builder.CreateShl(I->getArgOperand(0), shiftModulo);
  auto lowerShifted = Builder.CreateLShr(I->getArgOperand(1), negativeShift);
  Value *shiftedResult = Builder.CreateOr(upperShifted, lowerShifted);

  bool isFshl = (I->getIntrinsicID() == Intrinsic::fshl);
  Value *zeroShiftResult = isFshl ? I->getArgOperand(0) : I->getArgOperand(1);
  Value *result = Builder.CreateSelect(isZeroShift, zeroShiftResult, shiftedResult);

  I->replaceAllUsesWith(result);
  I->eraseFromParent();
}

// Rounds x to the nearest integer of type dstType, with ties to even or away from zero. Code generation has no
// llvm.round or llvm.rint, so x is truncated and the integer moved one step away from zero when the dropped
// fraction requires it. A result that does not fit in dstType is unspecified: poison from fptosi, or a wrapped add.
static Value *createFPToSIRounded(IGCLLVM::IRBuilder<> &Builder, Value *x, Type *dstType, bool tiesToEven,
                                  const Twine &name) {
  Value *truncated = Builder.CreateUnaryIntrinsic(Intrinsic::trunc, x);
  Value *fraction = Builder.CreateUnaryIntrinsic(Intrinsic::fabs, Builder.CreateFSub(x, truncated));
  Value *intPart = Builder.CreateFPToSI(truncated, dstType);
  Value *half = ConstantFP::get(x->getType(), 0.5);
  Value *awayFromZero = nullptr;
  if (tiesToEven) {
    Value *isOdd = Builder.CreateTrunc(intPart, Builder.getInt1Ty());
    Value *isTie = Builder.CreateFCmpOEQ(fraction, half);
    Value *isOddTie = Builder.CreateAnd(isTie, isOdd);
    Value *isAboveHalf = Builder.CreateFCmpOGT(fraction, half);
    awayFromZero = Builder.CreateOr(isAboveHalf, isOddTie);
  } else {
    awayFromZero = Builder.CreateFCmpOGE(fraction, half);
  }
  Value *isNegative = Builder.CreateFCmpOLT(x, ConstantFP::get(x->getType(), 0.0));
  Value *step = Builder.CreateSelect(isNegative, ConstantInt::getSigned(dstType, -1), ConstantInt::get(dstType, 1));
  return Builder.CreateSelect(awayFromZero, Builder.CreateAdd(intPart, step), intPart, name);
}

/*
  Replaces llvm.lround.* and llvm.llround.* intrinsics, which round to the nearest integer with ties away from zero.
  %r = call i32 @llvm.lround.i32.f32(float %f)
  =>
  %t = call float @llvm.trunc.f32(float %f)
  %d = fsub float %f, %t
  %frac = call float @llvm.fabs.f32(float %d)
  %n = fptosi float %t to i32
  %away = fcmp oge float %frac, 5.000000e-01
  %neg = fcmp olt float %f, 0.000000e+00
  %step = select i1 %neg, i32 -1, i32 1
  %n1 = add i32 %n, %step
  %r = select i1 %away, i32 %n1, i32 %n
*/
void ReplaceUnsupportedIntrinsics::replaceLRound(IntrinsicInst *I) {
  IGC_ASSERT(I->getIntrinsicID() == Intrinsic::lround || I->getIntrinsicID() == Intrinsic::llround);
  Value *inVal = I->getArgOperand(0);
  Type *dstType = I->getType();
  [[maybe_unused]] Type *srcType = inVal->getType();
  IGC_ASSERT(!(srcType->isVectorTy() || dstType->isVectorTy()));
  IGC_ASSERT(srcType->isFloatTy() || srcType->isDoubleTy());
  IGC_ASSERT(dstType->isIntegerTy());
  IGCLLVM::IRBuilder<> Builder(I);
  Value *conv = createFPToSIRounded(Builder, inVal, dstType, /*tiesToEven=*/false, inVal->getName() + ".lround");
  I->replaceAllUsesWith(conv);
  I->eraseFromParent();
}

/*
  Replaces llvm.lrint.* and llvm.llrint.* intrinsics, which round in the current rounding mode, to nearest even
  by default. For float, rnde rounds and fptosi only converts the integral result:
  %r = call i32 @llvm.lrint.i32.f32(float %f)
  =>
  %f.rne = call float @llvm.genx.GenISA.ROUNDNE(float %f)
  %f.lrint = fptosi float %f.rne to i32
  GenISA_ROUNDNE has no double variant, so for double this is as replaceLRound, but a fraction of exactly 0.5
  moves away from zero only an odd integer part:
  %tie = fcmp oeq double %frac, 5.000000e-01
  %odd = trunc i64 %n to i1
  %away = or (fcmp ogt double %frac, 5.000000e-01), (and %tie, %odd)
*/
void ReplaceUnsupportedIntrinsics::replaceLRint(IntrinsicInst *I) {
  auto IntrID = I->getIntrinsicID();
  IGC_ASSERT(IntrID == Intrinsic::lrint || IntrID == Intrinsic::llrint);
  Value *inVal = I->getArgOperand(0);
  Type *dstType = I->getType();
  Type *srcType = inVal->getType();
  IGC_ASSERT(!(srcType->isVectorTy() || dstType->isVectorTy()));
  IGC_ASSERT(srcType->isFloatTy() || srcType->isDoubleTy());
  IGC_ASSERT(dstType->isIntegerTy());
  IGCLLVM::IRBuilder<> Builder(I);
  const char *suffix = IntrID == Intrinsic::lrint ? ".lrint" : ".llrint";
  Value *FPToInt = nullptr;
  if (srcType->isFloatTy()) {
    Function *RoundNE = GenISAIntrinsic::getDeclaration(I->getModule(), GenISAIntrinsic::GenISA_ROUNDNE);
    Value *rounded = Builder.CreateCall(RoundNE, inVal, inVal->getName() + ".rne");
    FPToInt = Builder.CreateFPToSI(rounded, dstType, inVal->getName() + suffix);
  } else {
    FPToInt = createFPToSIRounded(Builder, inVal, dstType, /*tiesToEven=*/true, inVal->getName() + suffix);
  }
  I->replaceAllUsesWith(FPToInt);
  I->eraseFromParent();
}

void ReplaceUnsupportedIntrinsics::replaceMinMax(IntrinsicInst *I) {
  if (I->getType()->isIntegerTy(64))
    replaceI64MinMax(I);

  if (I->getType()->isIntegerTy(1))
    replaceI1MinMax(I);
}

#if LLVM_VERSION_MAJOR >= 15
// Expand to individual tests combined with ORs.
// Returns the result but without replacing the input instruction.
// Based on implementations in llvm/lib/CodeGen/SelectionDAG/TargetLowering.cpp and LLVM-SPIRV-Translator
Value *lowerIsFpClass(IntrinsicInst *Intrinsic) {
  IGC_ASSERT(Intrinsic->getIntrinsicID() == Intrinsic::is_fpclass);

  Value *InputValue = Intrinsic->getArgOperand(0);
  Type *InputType = InputValue->getType();
  Type *ResultType = Intrinsic->getType();

  FPClassTest ClassTest = static_cast<FPClassTest>(cast<ConstantInt>(Intrinsic->getArgOperand(1))->getZExtValue());

  // Handle degenerate cases
  if (ClassTest == 0)
    return llvm::Constant::getNullValue(ResultType);
  if (ClassTest == fcAllFlags)
    return llvm::Constant::getAllOnesValue(ResultType);

  const uint32_t BitWidth = InputType->getScalarSizeInBits();
  Type *IntType = IntegerType::getIntNTy(Intrinsic->getContext(), BitWidth);
  if (InputType->isVectorTy())
    IntType = FixedVectorType::get(IntType, cast<FixedVectorType>(InputType)->getNumElements());

  const llvm::fltSemantics &FloatSemantics = InputType->getScalarType()->getFltSemantics();
  const APInt InfinityBits = APFloat::getInf(FloatSemantics).bitcastToAPInt();
  const APInt MantissaMask = APFloat::getLargest(FloatSemantics).bitcastToAPInt() & ~InfinityBits;
  const APInt SignBitMask = APInt::getSignMask(BitWidth);
  const APInt AbsoluteMask = APInt::getSignedMaxValue(BitWidth);

  Value *InfinityInt = llvm::Constant::getIntegerValue(IntType, InfinityBits);
  Value *InfinityFloat = llvm::ConstantFP::get(InputType, APFloat::getInf(FloatSemantics));
  Value *ZeroInt = ConstantInt::getNullValue(IntType);

  Value *InputAsInt = nullptr;
  Value *AbsoluteFloat = nullptr;
  Value *AbsoluteInt = nullptr;
  Value *IsNegative = nullptr;
  Value *IsPositive = nullptr;

  IGCLLVM::IRBuilder<> Builder(Intrinsic);

  auto GetInputAsInt = [&]() -> Value * {
    if (!InputAsInt)
      InputAsInt = Builder.CreateBitCast(InputValue, IntType);
    return InputAsInt;
  };

  auto GetAbsoluteInt = [&]() -> Value * {
    if (!AbsoluteInt) {
      AbsoluteInt = Builder.CreateAnd(GetInputAsInt(), AbsoluteMask);
    }
    return AbsoluteInt;
  };

  auto GetAbsoluteValue = [&]() -> Value * {
    if (!AbsoluteFloat) {
      AbsoluteFloat = Builder.CreateBitCast(GetAbsoluteInt(), InputType);
    }
    return AbsoluteFloat;
  };

  auto ApplySignTest = [&](Value *Test, bool TestNegative) -> Value * {
    if (!IsNegative) {
      Value *SignBits = Builder.CreateAnd(GetInputAsInt(), SignBitMask);
      IsNegative = Builder.CreateICmpNE(SignBits, ZeroInt);
    }
    if (TestNegative)
      return Builder.CreateAnd(IsNegative, Test);

    if (!IsPositive)
      IsPositive = Builder.CreateNot(IsNegative);
    return Builder.CreateAnd(IsPositive, Test);
  };

  Value *Result = nullptr;
  auto AccumulateResult = [&](Value *Test) { Result = Result ? Builder.CreateOr(Result, Test) : Test; };

  auto HandleSignedTest = [&](Value *Test, FPClassTest NegFlag, FPClassTest PosFlag) {
    bool TestNegative = ClassTest & NegFlag;
    bool TestPositive = ClassTest & PosFlag;

    if (TestNegative && TestPositive) {
      AccumulateResult(Test);
    } else {
      AccumulateResult(ApplySignTest(Test, TestNegative));
    }
  };

  if (ClassTest & fcNan) {
    // isnan(V) ==> abs(V) > int(inf)
    // isquiet(V) ==> abs(V) >= (unsigned(Inf) | quiet_bit)
    bool TestQNaN = ClassTest & fcQNan;
    bool TestSNaN = ClassTest & fcSNan;

    Value *IsNaN = Builder.CreateICmpUGT(GetAbsoluteInt(), InfinityInt);

    if (TestQNaN && TestSNaN) {
      AccumulateResult(IsNaN);
    } else {
      APInt QNaNBit = APInt::getOneBitSet(BitWidth, MantissaMask.getActiveBits() - 1);
      Value *QNaNThreshold = llvm::Constant::getIntegerValue(IntType, InfinityBits | QNaNBit);
      Value *IsQNaN = Builder.CreateICmpUGE(GetAbsoluteInt(), QNaNThreshold);

      if (TestQNaN) {
        AccumulateResult(IsQNaN);
      } else {
        // isSNaN(V) => isnan(V) && !isQNaN(V)
        Value *IsSNaN = Builder.CreateAnd(IsNaN, Builder.CreateNot(IsQNaN));
        AccumulateResult(IsSNaN);
      }
    }
  }

  if (ClassTest & fcInf) {
    Value *IsInfinity = Builder.CreateFCmpOEQ(GetAbsoluteValue(), InfinityFloat);
    HandleSignedTest(IsInfinity, fcNegInf, fcPosInf);
  }

  if (ClassTest & fcNormal) {
    // isnormal(V) ==> (0 < exp < max_exp) ==> (unsigned(exp-1) < (max_exp-1))
    APInt ExponentLSB = InfinityBits & ~(InfinityBits.shl(1));
    APInt ExponentLimit = InfinityBits - ExponentLSB;
    Value *ExponentMinus1 = Builder.CreateSub(GetAbsoluteInt(), ConstantInt::get(IntType, ExponentLSB));
    Value *IsNormal = Builder.CreateICmpULT(ExponentMinus1, ConstantInt::get(IntType, ExponentLimit));
    HandleSignedTest(IsNormal, fcNegNormal, fcPosNormal);
  }

  if (ClassTest & fcSubnormal) {
    // issubnormal(V) ==> unsigned(abs(V) - 1) < (all mantissa bits set)
    Value *AbsMinus1 = Builder.CreateSub(GetAbsoluteInt(), ConstantInt::get(IntType, APInt(BitWidth, 1)));
    Value *IsSubnormal = Builder.CreateICmpULT(AbsMinus1, Constant::getIntegerValue(IntType, MantissaMask));
    HandleSignedTest(IsSubnormal, fcNegSubnormal, fcPosSubnormal);
  }

  if (ClassTest & fcZero) {
    Value *IsZero = Builder.CreateICmpEQ(GetAbsoluteInt(), ZeroInt);
    HandleSignedTest(IsZero, fcNegZero, fcPosZero);
  }

  return Result;
}

void ReplaceUnsupportedIntrinsics::replaceIsFpClass(IntrinsicInst *I) {
  Value *Res = lowerIsFpClass(I);
  I->replaceAllUsesWith(Res);
  I->eraseFromParent();
}
#endif

/*
    Replaces i64 calls to llvm.smax, llvm.smin, llvm.umax, llvm.umin to
    icmp + select instructionc that can be emulated.
*/
void ReplaceUnsupportedIntrinsics::replaceI64MinMax(IntrinsicInst *I) {
  const SmallDenseMap<Intrinsic::ID, CmpInst::Predicate, 4> CmpPredMap{{Intrinsic::smax, CmpInst::Predicate::ICMP_SGT},
                                                                       {Intrinsic::smin, CmpInst::Predicate::ICMP_SLT},
                                                                       {Intrinsic::umax, CmpInst::Predicate::ICMP_UGT},
                                                                       {Intrinsic::umin, CmpInst::Predicate::ICMP_ULT}};

  IGCLLVM::IRBuilder<> Builder(I);

  Value *LHS = I->getArgOperand(0), *RHS = I->getArgOperand(1);
  auto Cmp = cast<Instruction>(Builder.CreateICmp(CmpPredMap.lookup(I->getIntrinsicID()), LHS, RHS));
  I->replaceAllUsesWith(Builder.CreateSelect(Cmp, LHS, RHS));
}

void ReplaceUnsupportedIntrinsics::replaceI1MinMax(IntrinsicInst *I) {
  IGCLLVM::IRBuilder<> Builder(I);

  Value *LHS = I->getArgOperand(0), *RHS = I->getArgOperand(1);

  auto IntrId = I->getIntrinsicID();

  if (IntrId == Intrinsic::smax || IntrId == Intrinsic::umax)
    I->replaceAllUsesWith(Builder.CreateOr(LHS, RHS));
  else // Intrinsic::smin || Intrinsic::umin
    I->replaceAllUsesWith(Builder.CreateAnd(LHS, RHS));
}

#if LLVM_VERSION_MAJOR >= 22
/*
  Replaces calls to llvm.{s,u}cmp, which returns -1/0/1 depending on whether the
  first operand is less than, equal to or greater than the second one when
  both are interpreted as (un)signed integers.

  E.g.:
    %r = call i32 @llvm.scmp.i32.i64(i64 %a, i64 %b)
  =>
    %lt = icmp slt i64 %a, %b
    %gt = icmp sgt i64 %a, %b
    %gt.sel = select i1 %gt, i32 1, i32 0
    %r = select i1 %lt, i32 -1, i32 %gt.sel

    %r = call i32 @llvm.ucmp.i32.i64(i64 %a, i64 %b)
  =>
    %lt = icmp ult i64 %a, %b
    %gt = icmp ugt i64 %a, %b
    %gt.sel = select i1 %gt, i32 1, i32 0
    %r = select i1 %lt, i32 -1, i32 %gt.sel

*/
void ReplaceUnsupportedIntrinsics::replaceCmp(IntrinsicInst *I) {
  const Intrinsic::ID IID = I->getIntrinsicID();
  IGC_ASSERT(IID == Intrinsic::scmp || IID == Intrinsic::ucmp);
  bool IsSigned = IID == Intrinsic::scmp;
  IGCLLVM::IRBuilder<> Builder(I);
  Builder.SetCurrentDebugLocation(I->getDebugLoc());

  Value *LHS = I->getArgOperand(0), *RHS = I->getArgOperand(1);
  IGC_ASSERT_MESSAGE(LHS->getType() == RHS->getType(), "Operands of @llvm.{s,u}cmp must have the same type");
  Type *ResTy = I->getType();
  Value *Res = nullptr;

  // This is needed as emission of vector cmp works only on SIMD16
  // and at this state, we don't know what SIMD Width we will choose
  // see EmitVISAPass.cpp:5658
  if (ResTy->isVectorTy()) {
    auto *VecTy = cast<IGCLLVM::FixedVectorType>(ResTy);
    const unsigned NumElts = (unsigned)VecTy->getNumElements();
    for (unsigned i = 0; i < NumElts; ++i) {
      Value *LHS_i = Builder.CreateExtractElement(LHS, Builder.getInt32(i));
      Value *RHS_i = Builder.CreateExtractElement(RHS, Builder.getInt32(i));
      Value *IsLT = IsSigned ? Builder.CreateICmpSLT(LHS_i, RHS_i) : Builder.CreateICmpULT(LHS_i, RHS_i);
      Value *IsGT = IsSigned ? Builder.CreateICmpSGT(LHS_i, RHS_i) : Builder.CreateICmpUGT(LHS_i, RHS_i);

      Value *GTOrEQ = Builder.CreateSelect(IsGT, llvm::ConstantInt::get(ResTy->getScalarType(), 1),
                                           llvm::ConstantInt::get(ResTy->getScalarType(), 0));
      Value *Res_i = Builder.CreateSelect(IsLT, llvm::ConstantInt::getSigned(ResTy->getScalarType(), -1), GTOrEQ);
      if (!Res)
        Res = PoisonValue::get(ResTy);
      Res = Builder.CreateInsertElement(Res, Res_i, Builder.getInt32(i));
    }
  } else {
    Value *IsLT = IsSigned ? Builder.CreateICmpSLT(LHS, RHS) : Builder.CreateICmpULT(LHS, RHS);
    Value *IsGT = IsSigned ? Builder.CreateICmpSGT(LHS, RHS) : Builder.CreateICmpUGT(LHS, RHS);

    Value *GTOrEQ = Builder.CreateSelect(IsGT, llvm::ConstantInt::get(ResTy, 1), llvm::ConstantInt::get(ResTy, 0));
    Res = Builder.CreateSelect(IsLT, llvm::ConstantInt::getSigned(ResTy, -1), GTOrEQ);
  }

  I->replaceAllUsesWith(Res);
  I->eraseFromParent();
}
#endif
/*
  Replaces half-precision llvm.experimental.constrained.fdiv and
  llvm.experimental.constrained.sqrt intrinsics by promoting operands to float,
  performing the operation with RNE rounding via GenISA intrinsics, and
  converting the result back to half with the requested rounding mode using
  GenISA_ftof_rt{e,z,p,n}.

  E.g. for fdiv:
  %r = call half @llvm.experimental.constrained.fdiv.f16(half %a, half %b,
           metadata !"round.upward", metadata !"fpexcept.strict")
  =>
  %a.ext = fpext half %a to float
  %b.ext = fpext half %b to float
  %div = call float @llvm.genx.GenISA.IEEE.Divide.rm(float %a.ext, float %b.ext, i32 0)
  %r = call half @llvm.genx.GenISA.ftof.rtp.f16.f32(float %div)

  E.g. for sqrt:
  %r = call half @llvm.experimental.constrained.sqrt.f16(half %a,
           metadata !"round.upward", metadata !"fpexcept.strict")
  =>
  %a.ext = fpext half %a to float
  %sqrt = call float @llvm.genx.GenISA.IEEE.Sqrt.rm(float %a.ext, i32 0)
  %r = call half @llvm.genx.GenISA.ftof.rtp.f16.f32(float %sqrt)
*/
void ReplaceUnsupportedIntrinsics::replaceHalvesDivsSqrts(IntrinsicInst *I) {
  auto *CFP = cast<ConstrainedFPIntrinsic>(I);
  Type *OrigTy = I->getType();

  bool IsHalf = OrigTy->getScalarType()->isHalfTy();
  if (!IsHalf)
    return;

  auto OrigRounding = CFP->getRoundingMode();

  Intrinsic::ID IID = I->getIntrinsicID();
  IGC_ASSERT(IID == Intrinsic::experimental_constrained_fdiv || IID == Intrinsic::experimental_constrained_sqrt);

  Type *ComputeScalarTy = Type::getFloatTy(I->getContext());
  Type *ComputeTy = ComputeScalarTy;
  if (auto *VectorTy = dyn_cast<IGCLLVM::FixedVectorType>(OrigTy))
    ComputeTy = IGCLLVM::FixedVectorType::get(ComputeScalarTy, VectorTy->getNumElements());
  Module *M = I->getModule();

  // Map LLVM constrained rounding mode to GenISA ftof intrinsic.
  GenISAIntrinsic::ID FtofID = GenISAIntrinsic::GenISA_ftof_rte; // default RNE
  if (OrigRounding) {
    switch (*OrigRounding) {
    case RoundingMode::NearestTiesToEven:
      FtofID = GenISAIntrinsic::GenISA_ftof_rte;
      break;
    case RoundingMode::TowardZero:
      FtofID = GenISAIntrinsic::GenISA_ftof_rtz;
      break;
    case RoundingMode::TowardPositive:
      FtofID = GenISAIntrinsic::GenISA_ftof_rtp;
      break;
    case RoundingMode::TowardNegative:
      FtofID = GenISAIntrinsic::GenISA_ftof_rtn;
      break;
    default:
      FtofID = GenISAIntrinsic::GenISA_ftof_rte;
      break;
    }
  }

  // RNE rounding mode value for GenISA_IEEE_Divide_rm / GenISA_IEEE_Sqrt_rm.
  Value *RNE =
      ConstantInt::get(Type::getInt32Ty(I->getContext()), static_cast<uint32_t>(ERoundingMode::ROUND_TO_NEAREST_EVEN));

  IGCLLVM::IRBuilder<> Builder(I);
  GenISAIntrinsic::ID ComputeID = IID == Intrinsic::experimental_constrained_fdiv
                                      ? GenISAIntrinsic::GenISA_IEEE_Divide_rm
                                      : GenISAIntrinsic::GenISA_IEEE_Sqrt_rm;
  Function *ComputeFn = GenISAIntrinsic::getDeclaration(M, ComputeID, {ComputeTy});

  Value *ComputeResult = nullptr;
  if (IID == Intrinsic::experimental_constrained_fdiv) {
    Value *LHS = Builder.CreateFPExt(I->getArgOperand(0), ComputeTy, "fdiv.lhs.ext");
    Value *RHS = Builder.CreateFPExt(I->getArgOperand(1), ComputeTy, "fdiv.rhs.ext");
    ComputeResult = Builder.CreateCall(ComputeFn, {LHS, RHS, RNE}, "div_rm");
  } else {
    Value *Op = Builder.CreateFPExt(I->getArgOperand(0), ComputeTy, "fsqrt.op.ext");
    ComputeResult = Builder.CreateCall(ComputeFn, {Op, RNE}, "sqrt_rm");
  }

  Type *OverloadTypes[] = {OrigTy, ComputeTy};
  Function *FtofFn = GenISAIntrinsic::getDeclaration(M, FtofID, OverloadTypes);
  Value *Result = Builder.CreateCall(FtofFn, {ComputeResult}, "ftof_rm");
  cast<Instruction>(Result)->setDebugLoc(I->getDebugLoc());

  I->replaceAllUsesWith(Result);
  I->eraseFromParent();
}

/*
  Replaces llvm.ctlz.* intrinsics (count the leading zeros)
  to llvm.ctlz.i32 because we support llvm.ctlz intrinsic
  only with source type i32.

  E.g.
  %1 = call <2 x i8> @llvm.ctlz.v2i8(<2 x i8> %0, i1 false)
  ret <2 x i8> %1
  =>
  %1 = extractelement <2 x i8> %0, i64 0
  %2 = zext i8 %1 to i32
  %3 = call i32 @llvm.ctlz.i32(i32 %2, i1 false)
  %4 = trunc i32 %3 to i8
  %5 = add nsw i8 %4, -24
  %6 = insertelement <2 x i8> undef, i8 %5, i32 0
  %7 = extractelement <2 x i8> %0, i64 1
  %8 = zext i8 %7 to i32
  %9 = call i32 @llvm.ctlz.i32(i32 %8, i1 false)
  %10 = trunc i32 %9 to i8
  %11 = add nsw i8 %10, -24
  %12 = insertelement <2 x i8> %6, i8 %11, i32 1
  %13 = call <2 x i8> @llvm.ctlz.v2i8(<2 x i8> %0, i1 false)
  ret <2 x i8> %12
*/
void ReplaceUnsupportedIntrinsics::replaceCountTheLeadingZeros(IntrinsicInst *I) {
  IGC_ASSERT(I->getIntrinsicID() == Intrinsic::ctlz);

  Type *oldIntrinsicDstType = I->getType();
  Type *singleElementType = oldIntrinsicDstType;
  uint32_t numOfElements = 1;
  bool isVector = oldIntrinsicDstType->isVectorTy();

  if (isVector) {
    auto oldIntrinsicDstTypeFVT = cast<IGCLLVM::FixedVectorType>(oldIntrinsicDstType);
    numOfElements = (uint32_t)oldIntrinsicDstTypeFVT->getNumElements();
    singleElementType = oldIntrinsicDstTypeFVT->getElementType();
  }

  int singleElementSizeInBits = singleElementType->getScalarSizeInBits();

  IGC_ASSERT_MESSAGE(singleElementSizeInBits == 8 || singleElementSizeInBits == 16 || singleElementSizeInBits == 32 ||
                         singleElementSizeInBits == 64,
                     "Currently for Intrinsic::ctlz we support source bit size: 8,16,32,64");

  // noting to replace, early return
  if (!isVector && singleElementSizeInBits == 32)
    return;

  bool bitSizeLowerThan32 = singleElementSizeInBits < 32;
  bool bitSizeEqual64 = singleElementSizeInBits == 64;

  IGCLLVM::IRBuilder<> Builder(I);

  Value *inputVal = I->getArgOperand(0);
  Value *canBePoison = I->getArgOperand(1);
  Value *outputVal = llvm::UndefValue::get(oldIntrinsicDstType); // Will be overwritten in scalar case.
  Value *retVal = inputVal;

  for (uint32_t i = 0; i < numOfElements; i++) {
    if (isVector)
      retVal = Builder.CreateExtractElement(inputVal, i);

    if (bitSizeLowerThan32)
      retVal = evaluateCtlzUpto32bit(&Builder, retVal, singleElementType, canBePoison);
    else if (bitSizeEqual64)
      retVal = evaluateCtlz64bit(&Builder, retVal, singleElementType, canBePoison);

    if (singleElementSizeInBits == 32)
      retVal = Builder.CreateIntrinsic(Intrinsic::ctlz, {Builder.getInt32Ty()}, {retVal, canBePoison});

    if (isVector)
      outputVal = Builder.CreateInsertElement(outputVal, retVal, Builder.getInt32(i));
    else // for scalar type
      outputVal = retVal;
  }
  I->replaceAllUsesWith(outputVal);
}

Value *ReplaceUnsupportedIntrinsics::evaluateCtlzUpto32bit(IGCLLVM::IRBuilder<> *Builder, Value *inVal,
                                                           Type *singleElementType, Value *canBePoison) {
  int sizeInBits = singleElementType->getScalarSizeInBits();
  Value *retVal = Builder->CreateZExt(inVal, Builder->getInt32Ty());
  retVal = Builder->CreateIntrinsic(Intrinsic::ctlz, {Builder->getInt32Ty()}, {retVal, canBePoison});
  retVal = Builder->CreateTrunc(retVal, singleElementType);
  auto constInt = llvm::ConstantInt::getSigned(Builder->getIntNTy(sizeInBits), sizeInBits - 32);
  retVal = Builder->CreateNSWAdd(retVal, constInt);
  return retVal;
}

Value *ReplaceUnsupportedIntrinsics::evaluateCtlz64bit(IGCLLVM::IRBuilder<> *Builder, Value *inVal,
                                                       Type *singleElementType, Value *canBePoison) {
  Value *lowBits = Builder->CreateTrunc(inVal, Builder->getInt32Ty());
  lowBits = Builder->CreateIntrinsic(Intrinsic::ctlz, {Builder->getInt32Ty()}, {lowBits, canBePoison});

  Value *hiBits = Builder->CreateLShr(inVal, 32);
  hiBits = Builder->CreateTrunc(hiBits, Builder->getInt32Ty());
  hiBits = Builder->CreateIntrinsic(Intrinsic::ctlz, {Builder->getInt32Ty()}, {hiBits, canBePoison});

  auto maxValueIn32BitsPlusOne = Builder->getInt64((uint64_t)(0xffffffff) + 1); // maxValueIn32Bits + 1
  Value *cmp = Builder->CreateICmp(CmpInst::Predicate::ICMP_ULT, inVal, maxValueIn32BitsPlusOne);

  auto constInt = Builder->getInt32(32);
  lowBits = Builder->CreateAdd(lowBits, constInt);

  Value *retVal = Builder->CreateSelect(cmp, lowBits, hiBits);
  retVal = Builder->CreateZExt(retVal, singleElementType);
  return retVal;
}

// Gen HW has no native count-trailing-zeros. Lower llvm.cttz to the vISA
// primitive ISA_FBL (exposed as GenISA_firstbitLo), which returns the
// position of the lowest set bit for non-zero inputs and 0xFFFFFFFF for
// zero. The LLVM LangRef defines llvm.cttz as:
//   declare iN @llvm.cttz.iN(iN <src>, i1 <is_zero_poison>)
// When is_zero_poison == false, llvm.cttz(0) must return the source
// bit-width; firstbitLo's 0xFFFFFFFF result is wrong for that case, so a
// select against the zero input is emitted to substitute the bit-width.
// When is_zero_poison == true, firstbitLo's result on zero is poison
// anyway and the select is omitted. All supported widths (i8/i16/i32/i64)
// are routed through firstbitLo on i32, with i64 split into hi/lo halves.
void ReplaceUnsupportedIntrinsics::replaceCountTheTrailingZeros(IntrinsicInst *I) {
  IGC_ASSERT(I->getIntrinsicID() == Intrinsic::cttz);

  Type *DstType = I->getType();
  Type *ElementType = DstType;
  uint32_t NumElements = 1;
  bool IsVector = DstType->isVectorTy();

  if (IsVector) {
    auto *FVT = cast<IGCLLVM::FixedVectorType>(DstType);
    NumElements = (uint32_t)FVT->getNumElements();
    ElementType = FVT->getElementType();
  }

  int Bits = ElementType->getScalarSizeInBits();
  IGC_ASSERT_MESSAGE(Bits == 8 || Bits == 16 || Bits == 32 || Bits == 64,
                     "Currently for Intrinsic::cttz we support source bit size: 8,16,32,64");

  IGCLLVM::IRBuilder<> Builder(I);
  Module *M = I->getModule();
  Function *FirstbitLo = GenISAIntrinsic::getDeclaration(M, GenISAIntrinsic::GenISA_firstbitLo);

  Value *InputVal = I->getArgOperand(0);
  bool IsZeroPoison = cast<ConstantInt>(I->getArgOperand(1))->isOne();

  Value *OutputVal = llvm::PoisonValue::get(DstType);

  for (uint32_t Idx = 0; Idx < NumElements; ++Idx) {
    Value *X = IsVector ? Builder.CreateExtractElement(InputVal, Idx) : InputVal;
    Value *Result = nullptr;

    if (Bits == 64) {
      // Split i64 into lo/hi i32 halves and combine the per-half results.
      Value *Lo = Builder.CreateTrunc(X, Builder.getInt32Ty());
      Value *Hi = Builder.CreateTrunc(Builder.CreateLShr(X, 32), Builder.getInt32Ty());
      Value *FblLo = Builder.CreateCall(FirstbitLo, {Lo});
      Value *FblHi = Builder.CreateCall(FirstbitLo, {Hi});
      Value *LoIsZero = Builder.CreateICmpEQ(Lo, Builder.getInt32(0));
      Value *FblHiPlus32 = Builder.CreateAdd(FblHi, Builder.getInt32(32));
      Value *Combined = Builder.CreateSelect(LoIsZero, FblHiPlus32, FblLo);
      if (!IsZeroPoison) {
        Value *XIsZero = Builder.CreateICmpEQ(X, Builder.getInt64(0));
        Combined = Builder.CreateSelect(XIsZero, Builder.getInt32(64), Combined);
      }
      Result = Builder.CreateZExt(Combined, Builder.getInt64Ty());
    } else {
      Value *X32 = (Bits == 32) ? X : Builder.CreateZExt(X, Builder.getInt32Ty());
      Value *Fbl = Builder.CreateCall(FirstbitLo, {X32});
      if (!IsZeroPoison) {
        Value *XIsZero = Builder.CreateICmpEQ(X, ConstantInt::get(ElementType, 0));
        Fbl = Builder.CreateSelect(XIsZero, Builder.getInt32(Bits), Fbl);
      }
      Result = (Bits == 32) ? Fbl : Builder.CreateTrunc(Fbl, ElementType);
    }

    if (IsVector)
      OutputVal = Builder.CreateInsertElement(OutputVal, Result, Builder.getInt32(Idx));
    else
      OutputVal = Result;
  }

  I->replaceAllUsesWith(OutputVal);
  I->eraseFromParent();
}

// EmitPass only emits cbit with a destination of at most 32 bits. OpenCL
// popcount(ulong) is split into halves in the BiF, but InstCombine also creates
// llvm.ctpop.i64, e.g. from (x & (x - 1)) == 0, so split those the same way.
void ReplaceUnsupportedIntrinsics::replaceCountPopulation(IntrinsicInst *I) {
  IGC_ASSERT(I->getIntrinsicID() == Intrinsic::ctpop);

  Type *DstType = I->getType();
  IGC_ASSERT(DstType->getScalarSizeInBits() == 64);

  Type *ElementType = DstType->getScalarType();
  uint32_t NumElements = 1;
  bool IsVector = DstType->isVectorTy();
  if (IsVector)
    NumElements = (uint32_t)cast<IGCLLVM::FixedVectorType>(DstType)->getNumElements();

  IGCLLVM::IRBuilder<> Builder(I);
  Value *InputVal = I->getArgOperand(0);
  Value *OutputVal = PoisonValue::get(DstType);

  for (uint32_t Idx = 0; Idx < NumElements; ++Idx) {
    Value *X = IsVector ? Builder.CreateExtractElement(InputVal, Idx) : InputVal;
    Value *Lo = Builder.CreateTrunc(X, Builder.getInt32Ty());
    Value *Hi = Builder.CreateTrunc(Builder.CreateLShr(X, 32), Builder.getInt32Ty());
    Value *PopLo = Builder.CreateUnaryIntrinsic(Intrinsic::ctpop, Lo);
    Value *PopHi = Builder.CreateUnaryIntrinsic(Intrinsic::ctpop, Hi);
    Value *Result = Builder.CreateZExt(Builder.CreateAdd(PopLo, PopHi, "", true, true), ElementType);

    if (IsVector)
      OutputVal = Builder.CreateInsertElement(OutputVal, Result, Builder.getInt32(Idx));
    else
      OutputVal = Result;
  }

  I->replaceAllUsesWith(OutputVal);
  I->eraseFromParent();
}

/*
  Replaces calls to @llvm.vector.reduce.OP with a sequence of extractelement and OP instructions.
  E.g. for vector_reduce_add:
  %1 = call <4 x i32> @llvm.vector.reduce.add.v4i32(<4 x i32> %0)
  =>
  %2 = extractelement <4 x i32> %0, i32 0
  %3 = extractelement <4 x i32> %0, i32 1
  %4 = add i32 %2, %3
  %5 = extractelement <4 x i32> %0, i32 2
  %6 = add i32 %4, %5
  %7 = extractelement <4 x i32> %0, i32 3
  %8 = add i32 %6, %7
*/
void ReplaceUnsupportedIntrinsics::replaceVectorReduce(IntrinsicInst *I) {
  const Intrinsic::ID IID = I->getIntrinsicID();

  // fadd and fmul are the only intrinsics that takes scalar instead of vector as an input
  const bool HasStartValue = (IID == Intrinsic::vector_reduce_fadd || IID == Intrinsic::vector_reduce_fmul);
  Value *Vec = I->getArgOperand(HasStartValue ? 1 : 0);

  auto *VecTy = cast<IGCLLVM::FixedVectorType>(Vec->getType());
  const unsigned NumElts = (unsigned)VecTy->getNumElements();
  IGC_ASSERT_MESSAGE(NumElts > 0, "vector reduce on an empty vector");

  IGCLLVM::IRBuilder<> Builder(I);
  Builder.SetCurrentDebugLocation(I->getDebugLoc());
  // Propagate fast-math flags to new FP instructions
  if (isa<FPMathOperator>(I))
    Builder.setFastMathFlags(I->getFastMathFlags());

  auto Combine = [&](Value *Acc, Value *Elt) -> Value * {
    switch (IID) {
    case Intrinsic::vector_reduce_and:
      return Builder.CreateAnd(Acc, Elt);
    case Intrinsic::vector_reduce_or:
      return Builder.CreateOr(Acc, Elt);
    case Intrinsic::vector_reduce_xor:
      return Builder.CreateXor(Acc, Elt);
    case Intrinsic::vector_reduce_add:
      return Builder.CreateAdd(Acc, Elt);
    case Intrinsic::vector_reduce_mul:
      return Builder.CreateMul(Acc, Elt);
    case Intrinsic::vector_reduce_fadd:
      return Builder.CreateFAdd(Acc, Elt);
    case Intrinsic::vector_reduce_fmul:
      return Builder.CreateFMul(Acc, Elt);
    case Intrinsic::vector_reduce_fmax:
      return Builder.CreateBinaryIntrinsic(Intrinsic::maxnum, Acc, Elt, I);
    case Intrinsic::vector_reduce_fmin:
      return Builder.CreateBinaryIntrinsic(Intrinsic::minnum, Acc, Elt, I);
    case Intrinsic::vector_reduce_smax:
    case Intrinsic::vector_reduce_smin:
    case Intrinsic::vector_reduce_umax:
    case Intrinsic::vector_reduce_umin: {
      CmpInst::Predicate Pred = (IID == Intrinsic::vector_reduce_smax)   ? CmpInst::ICMP_SGT
                                : (IID == Intrinsic::vector_reduce_smin) ? CmpInst::ICMP_SLT
                                : (IID == Intrinsic::vector_reduce_umax) ? CmpInst::ICMP_UGT
                                                                         : CmpInst::ICMP_ULT;
      return Builder.CreateSelect(Builder.CreateICmp(Pred, Acc, Elt), Acc, Elt);
    }
    default:
      IGC_ASSERT_MESSAGE(0, "unexpected vector reduce intrinsic");
      return nullptr;
    }
  };

  Value *Acc = nullptr;
  unsigned StartIdx = 0;
  if (HasStartValue) {
    Acc = I->getArgOperand(0);
  } else {
    Acc = Builder.CreateExtractElement(Vec, Builder.getInt32(0));
    StartIdx = 1;
  }

  for (unsigned Idx = StartIdx; Idx < NumElts; ++Idx) {
    Value *Elt = Builder.CreateExtractElement(Vec, Builder.getInt32(Idx));
    Acc = Combine(Acc, Elt);
  }

  I->replaceAllUsesWith(Acc);
  I->eraseFromParent();
}

/*
Replace calls to @llvm.ldexp.* with @llvm.exp2
As LLVM's InstCombiner tends to replace exp2(n) with ldexp(1.0, n)

Whenever user calls ldexp() from OpenCL Kernel, it gets resolved
by builtin function, so there's no need to support it here.

%1 = call float @llvm.ldexp.f32.i32(float %num, i32 %exp)
--->
%1 = sitofp i32 %exp to float
%2 = call float @llvm.exp2.f32(float %exp)
*/
#if LLVM_VERSION_MAJOR >= 17
void ReplaceUnsupportedIntrinsics::replaceLdexp(IntrinsicInst *I) {
  IGC_ASSERT(I->getIntrinsicID() == Intrinsic::ldexp);
  IGCLLVM::IRBuilder<> Builder(I);

  Value *Num = I->getArgOperand(0);
  Value *Exp = I->getArgOperand(1);
  Type *FpTy = I->getType();
  if (!match(Num, llvm::PatternMatch::m_FPOne())) {
    m_Ctx->EmitError("@llvm.ldexp with num != 1.0f argument is not supported.", I);
    return;
  }

  // It shouldn't be a problem as exp2(double) isn't natively supported and we shouldn't end up with
  // @llvm.exp2 intrinsic at all, hence no transformation to @llvm.ldexp
  IGC_ASSERT(!FpTy->isDoubleTy() && "double precision is not supported for @llvm.ldexp");

  Exp = Builder.CreateSIToFP(Exp, FpTy);
  Instruction *Exp2Instr = Builder.CreateIntrinsicWithoutFolding(Intrinsic::exp2, {FpTy}, {Exp});
  Exp2Instr->copyFastMathFlags(I);
  I->replaceAllUsesWith(Exp2Instr);
  I->eraseFromParent();
}
#endif

void ReplaceUnsupportedIntrinsics::visitIntrinsicInst(IntrinsicInst &I) {
  // Only 64-bit ctpop needs splitting
  if (I.getIntrinsicID() == Intrinsic::ctpop && I.getType()->getScalarSizeInBits() != 64)
    return;
  if (m_intrinsicToFunc.find(I.getIntrinsicID()) != m_intrinsicToFunc.end()) {
    m_instsToReplace.push_back(&I);
  }
}

bool ReplaceUnsupportedIntrinsics::runOnFunction(Function &F) {
  m_Ctx = getAnalysis<CodeGenContextWrapper>().getCodeGenContext();
  m_instsToReplace.clear();
  visit(F);
  for (auto I : m_instsToReplace) {
    (this->*m_intrinsicToFunc.at(I->getIntrinsicID()))(I);
  }
  return !m_instsToReplace.empty();
}

FunctionPass *IGC::createReplaceUnsupportedIntrinsicsPass() { return new ReplaceUnsupportedIntrinsics(); }
