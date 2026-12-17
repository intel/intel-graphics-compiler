/*========================== begin_copyright_notice ============================

Copyright (C) 2017-2021 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#pragma once

#include "Compiler/CodeGenPublic.h"
#include "Compiler/MetaDataUtilsWrapper.h"

#include "common/LLVMWarningsPush.hpp"

#include <llvm/Pass.h>
#include <llvm/IR/InstVisitor.h>
#include <llvm/IR/PassManager.h>
#include "common/LLVMWarningsPop.hpp"
#include "llvmWrapper/IR/PassManager.h"
#include <llvmWrapper/IR/Module.h>

namespace IGC {
/// @brief  This structure contains information about a Printf argument.
///
struct SPrintfArgDescriptor {
  IGC::SHADER_PRINTF_TYPE argType;
  uint vecSize;
  llvm::Value *value;
  // Format string that does not resolve to a compile-time global: 'value' is the
  // raw i8* and its bytes are emitted inline into the printf buffer at runtime.
  bool inlineFmtString;

  SPrintfArgDescriptor(IGC::SHADER_PRINTF_TYPE _argType, llvm::Value *_value, uint _vecSize = 0,
                       bool _inlineFmtString = false)
      : argType(_argType), vecSize(_vecSize), value(_value), inlineFmtString(_inlineFmtString) {};

  SPrintfArgDescriptor() : argType(IGC::SHADER_PRINTF_INVALID), vecSize(0), value(nullptr), inlineFmtString(false) {};
};

/// @brief  This pass expands all printf calls into a sequence of instructions
///         that writes printf data into the printf output buffer.
///         The format of printf output buffer is shown in OpenCLPrintfResolution.cpp
///         and in the "IGC Printf Implementation" whitepaper.
// Shared implementation. Holds the logic and is used by both the legacy and the
// new-pass-manager wrappers below; it is not itself an llvm::Pass.
class OpenCLPrintfResolution : public llvm::InstVisitor<OpenCLPrintfResolution> {
public:
  OpenCLPrintfResolution() {}
  ~OpenCLPrintfResolution() {}

  static llvm::StringRef getPassName() { return "OpenCLPrintfResolution"; }

  bool doInitialization(llvm::Module &M);

  /// @brief  Pass entry point.
  bool runOnFunction(llvm::Function &F, IGC::CodeGenContext *pCtx, IGC::IGCMD::MetaDataUtils *pMdUtils);

  void visitCallInst(llvm::CallInst &callInst);

private:
  // Construct a name for named metadata node that is used
  // to keep the kernel implicit arguments created for printf.
  std::string getPrintfStringsMDNodeName(llvm::Function &F);

  // Function that takes care of chararcters that are not able to be printed
  // like \n, \r, \t,.......
  std::string getEscapedString(const llvm::ConstantDataSequential *pCDS);

  // If printfArg is string, adds the string into metadata.
  // Returns the string index if the argument is string, and -1 otherwise.
  llvm::Value *processPrintfString(llvm::Value *arg, llvm::Function &F);

  // Replaces a printf call with a sequence of IR instrictions.
  void expandPrintfCall(llvm::CallInst &printfCall, llvm::Function &F);

  // Returns number of format specifiers in a format string.
  unsigned getNumFormatSpecifiers(const llvm::ConstantDataArray *formatString);

  // Collects the format string and value args (up to its specifier count) into
  // m_argDescriptors.
  void preprocessPrintfArgs(llvm::CallInst &printfCall);

  // Classifies, lowers and records a value argument.
  void appendPrintfValueArg(llvm::CallInst &printfCall, llvm::Value *arg);

  // As appendPrintfValueArg for the format string; a dynamic OCL format is kept
  // inline. Returns the globals it resolved to (for the specifier count).
  llvm::SmallVector<llvm::GlobalVariable *, 2> appendPrintfFormatArg(llvm::CallInst &printfCall, llvm::Value *arg);

  // Records the descriptor for an already-lowered value.
  void addArgDescriptor(llvm::Value *value, IGC::SHADER_PRINTF_TYPE argDataType, llvm::Type *originalType,
                        bool inlineFmtString);

  // Format specifier count, or UINT_MAX when not a single constant literal.
  unsigned formatStringSpecifierCount(const llvm::SmallVectorImpl<llvm::GlobalVariable *> &formatGlobals);

  // Converts a printf argument into the value stored in the output buffer,
  // applying the type/HW coercions the buffer requires (pointer -> int, bool -> int,
  // half -> float, double -> float when fp64 is unsupported, string -> pointer
  // or index). May update 'argDataType' to match. 'stringGlobals' are the string
  // globals the operand resolves to (from getPrintfArgDataType); the OCL string
  // model marks them host-only. Returns the stored value.
  llvm::Value *lowerPrintfArgToBufferValue(llvm::CallInst &printfCall, llvm::Value *arg,
                                           IGC::SHADER_PRINTF_TYPE &argDataType,
                                           const llvm::SmallVectorImpl<llvm::GlobalVariable *> &stringGlobals);

  //        llvm::Value* fixupVectorPrintfArg(llvm::CallInst &printfCall, llvm::Value* arg, IGC::SHADER_PRINTF_TYPE
  //        argDataType);

  // Walks a format/%s operand through the value patterns printf accepts (casts,
  // all-zero GEPs, selects, phis, and for OCL also single-store allocas and
  // function-argument -> caller actuals) to its underlying globals. Returns true
  // iff every leaf is a constant string global; when 'globals' is non-null, each
  // such global is appended to it. Single source of the string traversal.
  bool walkStringOperand(llvm::Value *arg, llvm::SmallVectorImpl<llvm::GlobalVariable *> *globals);
  bool walkStringOperandImpl(llvm::Value *arg, llvm::SmallVectorImpl<llvm::GlobalVariable *> *globals,
                             llvm::SmallPtrSetImpl<llvm::Value *> &visited);

  struct BufferReservation {
    llvm::Instruction *offset; // i32 offset of the record, or of the error string index.
    llvm::Value *fits;         // i1, false if the record wasn't reserved.
    llvm::Value *errorFits;    // i1, the error string index can be written at 'offset'.
  };

  // Emit a cmpxchg loop on the i32 counter at 'counterPtr' that reserves 'size'
  // bytes if they fit in 'bufferSize' and moves the counter to the end of the
  // buffer otherwise. Splits the block containing 'insertBefore'.
  BufferReservation emitBufferReservation(llvm::Value *counterPtr, llvm::Value *size, llvm::Value *bufferSize,
                                          llvm::Instruction *insertBefore);

  // Returns the printf output buffer pointer for OCL, where this pass runs before
  // the PRINTF_BUFFER implicit arg is materialized. Emits a GenISA_getPrintfBuffer
  // intrinsic once per function (cached in m_printfBufferPtr); LowerImplicitArgIntrinsics
  // resolves it later.
  llvm::Value *genPrintfBufferPtr(llvm::Function &F);

  // Computes the total size of output buffer space that is necessary
  // to keep the printf arguments.
  unsigned int getTotalDataSize();

  // Returns the size (in bytes) a value argument takes in the printf record,
  // including its type identifier(s).
  unsigned int getArgRecordSize(const SPrintfArgDescriptor &argDesc);

  // Returns the size (in bytes) of printf argument type.
  unsigned int getArgTypeSize(IGC::SHADER_PRINTF_TYPE argType, uint vecSize);

  // Returns the IGC::SHADER_PRINTF_TYPE of a printf argument. When 'stringGlobals'
  // is non-null, the string globals reached while classifying it are appended, so
  // callers get the classification and the globals from a single walk.
  IGC::SHADER_PRINTF_TYPE getPrintfArgDataType(llvm::Value *printfArg,
                                               llvm::SmallVectorImpl<llvm::GlobalVariable *> *stringGlobals = nullptr);

  // Creates Cast instruction that converts writeOffset to a pointer type
  // corresponding to the arg type.
  llvm::Instruction *generateCastToPtr(SPrintfArgDescriptor *argDesc, llvm::Value *writeOffset,
                                       llvm::BasicBlock *bblock);

  struct FormatStringScan {
    llvm::Value *lenWithNull;    // i32 length including the null terminator.
    llvm::Value *numConversions; // i32, counted as getNumFormatSpecifiers() does.
  };

  // Emit a runtime loop over the null-terminated 'strPtr' computing its length
  // and conversion count. Splits the block containing 'insertBefore'.
  FormatStringScan emitFormatStringScan(llvm::Value *strPtr, llvm::Instruction *insertBefore);

  // Emit an inline format-string record ([flag|length : u64][bytes padded to 4])
  // at 'writeOffset' in the printf output buffer and return the advanced offset.
  llvm::Value *emitInlineFormatString(llvm::Value *writeOffset, SPrintfArgDescriptor *argDesc,
                                      llvm::Value *inlineFmtLenWithNull, llvm::Value *inlineFmtAlignedLen,
                                      llvm::BasicBlock *bblockTrue, bool isPrintfBuiltin);

private:
  IGCLLVM::Module *m_module = nullptr;
  llvm::LLVMContext *m_context = nullptr;
  llvm::Value *m_printfBufferPtr = nullptr; // per-function cache; reset in runOnFunction
  unsigned int m_stringIndex{};
  std::map<std::string, unsigned int> m_MapStringStringIndex{};
  llvm::IntegerType *m_ptrSizeIntType = nullptr;
  llvm::IntegerType *m_int32Type = nullptr;
  llvm::DebugLoc m_DL{};
  IGC::CodeGenContext *m_CGContext = nullptr;
  IGC::IGCMD::MetaDataUtils *m_pMdUtils = nullptr;
  bool m_fp64Supported{};

  std::vector<llvm::CallInst *> m_printfCalls;
  std::vector<SPrintfArgDescriptor> m_argDescriptors;
};

// Legacy Pass Manager wrapper.
class OpenCLPrintfResolutionLPM : public llvm::FunctionPass {
public:
  // Pass identification, replacement for typeid
  static char ID;

  OpenCLPrintfResolutionLPM();
  ~OpenCLPrintfResolutionLPM() {}

  virtual llvm::StringRef getPassName() const override { return OpenCLPrintfResolution::getPassName(); }

  void getAnalysisUsage(llvm::AnalysisUsage &AU) const override {
    AU.addRequired<MetaDataUtilsWrapper>();
    AU.addRequired<CodeGenContextWrapper>();
  }

  virtual bool doInitialization(llvm::Module &M) override { return m_impl.doInitialization(M); }

  virtual bool runOnFunction(llvm::Function &F) override {
    return m_impl.runOnFunction(F, getAnalysis<CodeGenContextWrapper>().getCodeGenContext(),
                                getAnalysis<MetaDataUtilsWrapper>().getMetaDataUtils());
  }

private:
  OpenCLPrintfResolution m_impl;
};

#if LLVM_VERSION_MAJOR >= 16
// New Pass Manager wrapper. Modeled as a module pass that does the one-time module setup
// (doInitialization) and then loops over the defined functions; the accumulating string state
// is shared by a single impl instance across the module (the seeded context analyses are
// module-level; IGC passes never use skipFunction). name() returns the legacy pass argument so
// PrintBefore/PrintAfter matches under the new pass manager.
class OpenCLPrintfResolutionNPM : public IGCLLVM::RequiredPassInfoMixin<OpenCLPrintfResolutionNPM> {
public:
  llvm::PreservedAnalyses run(llvm::Module &M, llvm::ModuleAnalysisManager &AM);
  static llvm::StringRef name() { return "igc-opencl-printf-resolution"; }
};
#endif // LLVM_VERSION_MAJOR >= 16

} // namespace IGC
