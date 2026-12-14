/*========================== begin_copyright_notice ============================

Copyright (C) 2017-2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#include "Compiler/Optimizer/OpenCLPasses/Atomics/ResolveOCLAtomics.hpp"
#include "Optimizer/OCLBIUtils.h"
#include "Compiler/IGCPassSupport.h"
#include "common/LLVMWarningsPush.hpp"
#include <llvm/IR/Module.h>
#include <llvm/IR/Instructions.h>
#include <llvm/IR/Constants.h>
#include "common/LLVMWarningsPop.hpp"
#include "llvmWrapper/IR/DerivedTypes.h"
#include "GenISAIntrinsics/GenIntrinsics.h"
#include "Probe/Assertion.h"

using namespace llvm;
using namespace IGC;

// Register pass to igc-opt
#define PASS_FLAG "igc-resolve-atomics"
#define PASS_DESCRIPTION "Resolve atomic built-ins"
#define PASS_CFG_ONLY false
#define PASS_ANALYSIS false
IGC_INITIALIZE_PASS_BEGIN(ResolveOCLAtomicsLPM, PASS_FLAG, PASS_DESCRIPTION, PASS_CFG_ONLY, PASS_ANALYSIS)
IGC_INITIALIZE_PASS_DEPENDENCY(CodeGenContextWrapper)
IGC_INITIALIZE_PASS_END(ResolveOCLAtomicsLPM, PASS_FLAG, PASS_DESCRIPTION, PASS_CFG_ONLY, PASS_ANALYSIS)

char ResolveOCLAtomicsLPM::ID = 0;

const llvm::StringRef BUILTIN_GET_LOCAL_LOCK = "__builtin_IB_get_local_lock";
const llvm::StringRef BUILTIN_GET_GLOBAL_LOCK = "__builtin_IB_get_global_lock";

ResolveOCLAtomicsLPM::ResolveOCLAtomicsLPM() : ModulePass(ID) {
  initializeResolveOCLAtomicsLPMPass(*PassRegistry::getPassRegistry());
}

void ResolveOCLAtomics::initResolveOCLAtomics() { initOCLAtomicsMap(); }

void ResolveOCLAtomics::initOCLAtomicsMap() {
#define DEF_OCL_IGC_ATOMIC(name, op, buf_type) m_AtomicDescMap[StringRef(name)] = OCLAtomicAttrs{op, buf_type};
#include "OCLAtomicsDef.hpp"
#undef DEF_OCL_IGC_ATOMIC
}

bool ResolveOCLAtomics::run(Module &M, CodeGenContext *pCtx) {
  initResolveOCLAtomics();
  m_CGCtx = pCtx;
  m_pModule = static_cast<IGCLLVM::Module *>(&M);
  m_Int32Ty = Type::getInt32Ty(m_pModule->getContext());

  llvm::IGCIRBuilder<> builder(M);
  m_builder = &builder;

  m_changed = false;

  // Visit all call instructions in the function F.
  visit(M);

  // Initialize m_localLock with its init value in all related kernels
  initilizeLocalLock();

  return m_changed;
}

#if LLVM_VERSION_MAJOR >= 16
PreservedAnalyses ResolveOCLAtomicsNPM::run(Module &M, ModuleAnalysisManager &AM) {
  bool changed = ResolveOCLAtomics().run(M, AM.getResult<CodeGenContextAnalysis>(M).Ctx);
  return changed ? PreservedAnalyses::none() : PreservedAnalyses::all();
}
#endif // LLVM_VERSION_MAJOR >= 16

void ResolveOCLAtomics::visitCallInst(CallInst &callInst) {
  if (!callInst.getCalledFunction()) {
    return;
  }

  StringRef funcName = callInst.getCalledFunction()->getName();

  if (funcName == BUILTIN_GET_LOCAL_LOCK) {
    processGetLocalLock(callInst);
  } else if (funcName == BUILTIN_GET_GLOBAL_LOCK) {
    processGetGlobalLock(callInst);
  }

  if (IGCLLVM::starts_with(funcName, "__builtin_IB_atomic")) {
    IGC_ASSERT_MESSAGE(m_AtomicDescMap.count(funcName), "Unexpected IGC atomic function name.");
    const OCLAtomicAttrs &attrs = m_AtomicDescMap[funcName];
    processOCLAtomic(callInst, attrs.op, attrs.bufType);
    m_changed = true;
  }
}

void ResolveOCLAtomics::processOCLAtomic(CallInst &callInst, AtomicOp op, BufferType bufType) {
  const DebugLoc &DL = callInst.getDebugLoc();

  Value *src1 = nullptr;
  // Generate a call to GenISA_dwordatomic intrinsic.
  GenISAIntrinsic::ID genIsaIntrinID;

  const bool noSources = (IGCLLVM::getNumArgOperands(&callInst) == 1);
  // For atomics w/o sources (atomic_inc and atomic_dec), src0 should be absent.
  // However, we cannot pass nullptr as argument, so we set src0 = "0" and it
  // will be ignored in EmitPass::emitAtomicRaw.
  Value *src0 = noSources ? ConstantInt::get(callInst.getType(), 0) : callInst.getOperand(1);

  const bool floatArgs = !noSources && src0->getType()->isFloatingPointTy();

  Value *dstBuffer = callInst.getOperand(0);
  PointerType *PtrTy = dyn_cast<PointerType>(dstBuffer->getType());
  const bool is64bit = PtrTy && isA64Ptr(PtrTy, m_CGCtx) && bufType != SLM;

  // The atomic emulation pattern is used later in AtomicOptPass.
  // If you change the pattern, you need to make the appropriate changes to AtomicOptPass.

  // Cmpxchg intrinsic has 2 sources.
  if (op == EATOMIC_CMPXCHG || op == EATOMIC_CMPXCHG64 || op == EATOMIC_FCMPWR) {
    src1 = callInst.getOperand(2);
    // For 64-bit pointers, we have to use the A64 versions of GenISA atomic intrinsics.
    if (is64bit) {
      genIsaIntrinID =
          floatArgs ? GenISAIntrinsic::GenISA_fcmpxchgatomicrawA64 : GenISAIntrinsic::GenISA_icmpxchgatomicrawA64;
    } else {
      genIsaIntrinID =
          floatArgs ? GenISAIntrinsic::GenISA_fcmpxchgatomicraw : GenISAIntrinsic::GenISA_icmpxchgatomicraw;
    }
  } else {
    // All other atomic intrinsics has 1 source, and we pass
    // the operation as the last argument.
    src1 = ConstantInt::get(m_Int32Ty, op);
    if (is64bit) {
      genIsaIntrinID = floatArgs ? GenISAIntrinsic::GenISA_floatatomicrawA64 : GenISAIntrinsic::GenISA_intatomicrawA64;
    } else {
      genIsaIntrinID = floatArgs ? GenISAIntrinsic::GenISA_floatatomicraw : GenISAIntrinsic::GenISA_intatomicraw;
    }
  }

  Value *dst = callInst.getOperand(0);

  // We will use 64-bit dst only for 64-bit global pointers.
  if (!is64bit) {
    bool createDstCast = true;
    if (CastInst *castInst = dyn_cast<CastInst>(dst)) {
      Type *srcType = castInst->getSrcTy();
      // If dst is a "int32 -> ptr" conversion, we can use its src instead
      // of creating reverse conversion.
      if (srcType->isIntegerTy(32)) {
        dst = castInst->getOperand(0);
        createDstCast = false;
      }
    }
    if (createDstCast) {
      Instruction *pCast =
          CastInst::CreatePointerCast(dst, m_Int32Ty, "PtrDstToInt", IGCLLVM::insertPosition(&callInst));
      pCast->setDebugLoc(DL);
      dst = pCast;
    }
  }

  SmallVector<Value *, 8> args;

  // Prepare the arguments and create a call.
  args.push_back(dstBuffer);
  args.push_back(dst);
  args.push_back(src0);
  args.push_back(src1);

  SmallVector<Type *, 4> intrinArgTypes{callInst.getType(), dstBuffer->getType(), dst->getType()};

  Function *isaIntrin = GenISAIntrinsic::getDeclaration(m_pModule, genIsaIntrinID, intrinArgTypes);
  CallInst *isaIntrinCall = CallInst::Create(isaIntrin, args, callInst.getName(), IGCLLVM::insertPosition(&callInst));
  isaIntrinCall->setDebugLoc(DL);

  // Replace the __builtin_IB_atomic call with a call to created GenISA intrinsic.
  callInst.replaceAllUsesWith(isaIntrinCall);
  callInst.eraseFromParent();
}

CallInst *ResolveOCLAtomics::genGetBufferPtr(CallInst &callInst, BufferType bufType) {
  ConstantInt *bufIndexVal = ConstantInt::get(m_Int32Ty, 0);
  ConstantInt *bufTypeVal = ConstantInt::get(m_Int32Ty, bufType);

  unsigned int addressSpace;
  if (bufType == SLM) {
    addressSpace = ADDRESS_SPACE_LOCAL;
  } else {
    addressSpace = ADDRESS_SPACE_GLOBAL;
  }
  Type *ptrType = IGCLLVM::PointerType::get(m_Int32Ty, addressSpace);
  Function *getBufferPtr = GenISAIntrinsic::getDeclaration(m_pModule, GenISAIntrinsic::GenISA_GetBufferPtr, ptrType);

  // Generate a call to GenISA.GetBufferPtr intrinsic:
  //   %base_ptr = call float* @llvm.GenISA.GetBufferPtr(i32 %bufIdx, i32 %type)
  llvm::SmallVector<Value *, 2> getBufferPtrArgs;
  getBufferPtrArgs.push_back(bufIndexVal);
  getBufferPtrArgs.push_back(bufTypeVal);

  return CallInst::Create(getBufferPtr, getBufferPtrArgs, callInst.getName(), IGCLLVM::insertPosition(&callInst));
}

// i64 local atomics use a spinlock for emulation.
// This spinlock needs to be inserted at llvm-ir level, as OpenCL doesn't allow
// local variables in program scope.
void ResolveOCLAtomics::processGetLocalLock(CallInst &callInst) {
  IGC_ASSERT(callInst.getCalledFunction()->getName() == BUILTIN_GET_LOCAL_LOCK);
  if (m_localLock == nullptr) {
    auto *LockArrayTy = ArrayType::get(m_Int32Ty, NumLocalLocks);
    m_localLock = new GlobalVariable(*m_pModule, LockArrayTy, false, GlobalVariable::ExternalLinkage,
                                     ConstantAggregateZero::get(LockArrayTy), "spinlock", nullptr,
                                     GlobalValue::NotThreadLocal, ADDRESS_SPACE_LOCAL);
  }

  m_builder->SetInsertPoint(&callInst);
  Value *LockPtr = m_builder->CreatePointerCast(createLocalLockPtr(0), callInst.getType());
  callInst.replaceAllUsesWith(LockPtr);
  callInst.eraseFromParent();
  m_changed = true;
}

// Inserted as an instruction, not folded into a constant expression: InlineLocalsResolution only
// considers instruction users of an SLM global when it assigns the global an offset in a kernel.
Value *ResolveOCLAtomics::createLocalLockPtr(unsigned LockIndex) {
  Value *Indices[] = {m_builder->getInt32(0), m_builder->getInt32(LockIndex)};
  return m_builder->Insert(GetElementPtrInst::CreateInBounds(m_localLock->getValueType(), m_localLock, Indices));
}

void ResolveOCLAtomics::processGetGlobalLock(CallInst &callInst) {
  IGC_ASSERT(callInst.getCalledFunction()->getName() == BUILTIN_GET_GLOBAL_LOCK);
  if (m_globalLock == nullptr) {
    auto &C = m_pModule->getContext();

    m_globalLock = new GlobalVariable(*m_pModule, Type::getInt32Ty(C), false, GlobalVariable::ExternalLinkage,
                                      ConstantInt::get(Type::getInt32Ty(C), 0), "spinlock", nullptr,
                                      GlobalValue::NotThreadLocal, ADDRESS_SPACE_GLOBAL);
  }

  callInst.replaceAllUsesWith(m_globalLock);
  callInst.eraseFromParent();
  m_changed = true;
}

void ResolveOCLAtomics::findLockUsers(Value *V) {
  for (User *U : V->users()) {
    if (Instruction *Inst = dyn_cast<Instruction>(U)) {
      if (Function *F = Inst->getFunction()) {
        if (F->getCallingConv() == CallingConv::SPIR_KERNEL) {
          m_localLockUsers.insert(F);
        } else {
          findLockUsers(F);
        }
      }
    }
  }
}

// This function generates code responsible for local lock variable initialization, at the beginning
// of the kernel function passed as a parameter
// entry:
//     %0 = call i32 @__builtin_IB_get_local_id_x()
//     %1 = call i32 @__builtin_IB_get_local_id_y()
//     %2 = call i32 @__builtin_IB_get_local_id_z()
//     %3 = or i32 %0, %1
//     %4 = or i32 %3, %2
//     %5 = icmp eq i32 %4, 0
//     br i1 %5, label %init_spinlock_var.start, label %init_spinlock_var.end
//
// init_spinlock_var.start:                          ; preds = %entry
//     %6 = getelementptr inbounds [16 x i32], [16 x i32] addrspace(3)* @spinlock, i32 0, i32 0
//     store i32 0, i32 addrspace(3)* %6
//     ... (the same for each of NumLocalLocks locks)
// br label %init_spinlock_var.end
//
// init_spinlock_var.end:                            ; preds = %init_spinlock_var.start, %entry
//     call void @llvm.genx.GenISA.memoryfence(i1 true, i1 false, i1 false, i1 false, i1 false, i1 false, i1 true, i1
//     false, i32 0) call void @llvm.genx.GenISA.threadgroupbarrier()
void ResolveOCLAtomics::generateLockInitilization(Function *F) {
  IGC_ASSERT_MESSAGE(m_localLock, "Local lock is not created!");
  IGC_ASSERT_MESSAGE(F->getCallingConv() == CallingConv::SPIR_KERNEL,
                     "SLM should be initialized only on the beginning of kernel function!");

  auto &C = m_pModule->getContext();

  BasicBlock *entryBB = &F->getEntryBlock();
  IGCLLVM::setInsertPoint(*m_builder, entryBB, entryBB->getFirstInsertionPt());

  // generate calls to __builtin_IB_get_local_id_x/y/z to
  // execute SLM initialization only by first (0,0,0) work item in the work group
  llvm::FunctionType *FTy = llvm::FunctionType::get(m_Int32Ty, false);
  Function *getLocalIdX = cast<Function>(m_pModule->getOrInsertFunction("__builtin_IB_get_local_id_x", FTy));
  Function *getLocalIdY = cast<Function>(m_pModule->getOrInsertFunction("__builtin_IB_get_local_id_y", FTy));
  Function *getLocalIdZ = cast<Function>(m_pModule->getOrInsertFunction("__builtin_IB_get_local_id_z", FTy));
  Instruction *getLocalIdXCall = m_builder->CreateCall(getLocalIdX);
  Instruction *getLocalIdYCall = m_builder->CreateCall(getLocalIdY);
  Instruction *getLocalIdZCall = m_builder->CreateCall(getLocalIdZ);
  Value *getLocalId = m_builder->CreateOr(m_builder->CreateOr(getLocalIdXCall, getLocalIdYCall), getLocalIdZCall);
  Value *isFirstWI = m_builder->CreateICmpEQ(getLocalId, ConstantInt::get(m_Int32Ty, 0));

  BasicBlock *initSpinLockEndBB = entryBB->splitBasicBlock(m_builder->GetInsertPoint(), "init_spinlock_var.end");
  BasicBlock *initSpinLockStartBB = BasicBlock::Create(C, "init_spinlock_var.start", F, initSpinLockEndBB);

  // replace unconditional branch instruction (created while basic block splitting) with:
  // br i1 %5, label %init_spinlock_var.start, label %init_spinlock_var.end
  entryBB->back().eraseFromParent();
  m_builder->SetInsertPoint(entryBB);
  m_builder->CreateCondBr(isFirstWI, initSpinLockStartBB, initSpinLockEndBB);

  // store init value into all local locks, only one work item in the work group executes it
  m_builder->SetInsertPoint(initSpinLockStartBB);
  for (unsigned Idx = 0; Idx < NumLocalLocks; ++Idx)
    m_builder->CreateStore(m_builder->getInt32(0), createLocalLockPtr(Idx));
  m_builder->CreateBr(initSpinLockEndBB);

  // insert call void @llvm.genx.GenISA.memoryfence(i1 true, i1 false, i1 false, i1 false, i1 false, i1 false, i1 true,
  // i1 false, i32 0)
  //        call void @llvm.genx.GenISA.threadgroupbarrier()
  // to guarantee synchronization in accessing spin lock variable
  Value *trueValue = m_builder->getTrue();
  Value *falseValue = m_builder->getFalse();
  Value *groupScopeValue = m_builder->getInt32(LSC_SCOPE_GROUP);
  Value *localMemFenceArgs[] = {trueValue,  falseValue, falseValue, falseValue,     falseValue,
                                falseValue, trueValue,  falseValue, groupScopeValue};
  IGCLLVM::setInsertPoint(*m_builder, initSpinLockEndBB, initSpinLockEndBB->getFirstInsertionPt());
  Function *localMemFence = GenISAIntrinsic::getDeclaration(m_pModule, GenISAIntrinsic::GenISA_memoryfence);
  m_builder->CreateCall(localMemFence, localMemFenceArgs, "");
  Function *threadGroupBarrier = GenISAIntrinsic::getDeclaration(m_pModule, GenISAIntrinsic::GenISA_threadgroupbarrier);
  m_builder->CreateCall(threadGroupBarrier);
  m_changed = true;
}

void ResolveOCLAtomics::initilizeLocalLock() {
  if (m_localLock) {
    findLockUsers(m_localLock);
    for (auto K : m_localLockUsers)
      generateLockInitilization(K);
  }
}

llvm::Instruction *ResolveOCLAtomics::CallAtomicSingleLane(AtomicOp AtomicType, llvm::Value *ptr, llvm::Value *data,
                                                           llvm::Instruction *pInsertBefore) {
  IGCLLVM::IRBuilder<> builder(pInsertBefore);
  llvm::Module *pM = pInsertBefore->getModule();

  CallMemoryFenceWorkgroup(pInsertBefore);

  Value *dst = ptr;

  const bool noSources = data == nullptr;
  // For atomics w/o sources (atomic_inc and atomic_dec), src0 should be absent.
  // However, we cannot pass nullptr as argument, so we set src0 = "0" and it
  // will be ignored in EmitPass::emitAtomicRaw.
  Value *src0 = noSources ? ConstantInt::get(builder.getInt32Ty(), 0) : data;

  bool createDstCast = true;
  if (CastInst *castInst = dyn_cast<CastInst>(dst)) {
    Type *srcType = castInst->getSrcTy();
    // If dst is a "int32 -> ptr" conversion, we can use its src instead
    // of creating reverse conversion.
    if (srcType->isIntegerTy(32)) {
      dst = castInst->getOperand(0);
      createDstCast = false;
    }
  }
  if (createDstCast) {
    Instruction *pCast =
        CastInst::CreatePointerCast(dst, builder.getInt32Ty(), "PtrDstToInt", IGCLLVM::insertPosition(pInsertBefore));
    dst = pCast;
  }

  llvm::Value *src1 = ConstantInt::get(builder.getInt32Ty(), AtomicType);

  SmallVector<Type *, 4> intrinArgTypes{builder.getInt32Ty(), ptr->getType(), dst->getType()};

  GenIntrinsicInst::Create(
      GenISAIntrinsic::getDeclaration(pM, GenISAIntrinsic::GenISA_intatomicrawsinglelane, intrinArgTypes),
      {ptr, dst, src0, src1}, "", IGCLLVM::insertPosition(pInsertBefore));

  llvm::Instruction *postFence = CallMemoryFenceWorkgroup(pInsertBefore);

  return postFence;
}
