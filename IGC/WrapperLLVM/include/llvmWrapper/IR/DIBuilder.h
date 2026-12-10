/*========================== begin_copyright_notice ============================

Copyright (C) 2018-2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#ifndef IGCLLVM_IR_DIBUILDER_H
#define IGCLLVM_IR_DIBUILDER_H

#include "IGC/common/LLVMWarningsPush.hpp"
#include "llvm/Config/llvm-config.h"
#include "llvm/IR/DIBuilder.h"
#include "llvm/IR/DebugInfoMetadata.h"
#include "IGC/common/LLVMWarningsPop.hpp"

namespace IGCLLVM {
#if LLVM_VERSION_MAJOR >= 24
using DbgInstPtr = llvm::DbgRecord *;
#elif LLVM_VERSION_MAJOR >= 19
using DbgInstPtr = llvm::DbgInstPtr;
#else
using DbgInstPtr = llvm::Instruction *;
#endif

class DIBuilder : public llvm::DIBuilder {
public:
  DIBuilder(llvm::Module &M, bool AllowUnresolved = true, llvm::DICompileUnit *CU = nullptr)
      : llvm::DIBuilder(M, AllowUnresolved, CU) {}

  inline llvm::DIDerivedType *createInheritance(llvm::DIType *Ty, llvm::DIType *BaseTy, uint64_t BaseOffset,
                                                llvm::DINode::DIFlags Flags) {
    return llvm::DIBuilder::createInheritance(Ty, BaseTy, BaseOffset, 0, Flags);
  }
  inline DbgInstPtr insertDbgValue(llvm::Value *V, uint64_t Offset, llvm::DILocalVariable *VarInfo,
                                   llvm::DIExpression *Expr, const llvm::DILocation *DL,
                                   llvm::BasicBlock *InsertAtEnd) {
#if LLVM_VERSION_MAJOR >= 24
    return llvm::DIBuilder::insertDbgValue(V, VarInfo, Expr, DL, InsertAtEnd);
#else
    return llvm::DIBuilder::insertDbgValueIntrinsic(V, VarInfo, Expr, DL, InsertAtEnd);
#endif
  }
  inline DbgInstPtr insertDbgValue(llvm::Value *V, uint64_t Offset, llvm::DILocalVariable *VarInfo,
                                   llvm::DIExpression *Expr, const llvm::DILocation *DL,
                                   llvm::Instruction *InsertBefore) {
    return insertDbgValue(V, VarInfo, Expr, DL, InsertBefore);
  }
  inline DbgInstPtr insertDbgValue(llvm::Value *V, llvm::DILocalVariable *VarInfo, llvm::DIExpression *Expr,
                                   const llvm::DILocation *DL, llvm::Instruction *InsertBefore) {
#if LLVM_VERSION_MAJOR >= 24
    return llvm::DIBuilder::insertDbgValue(V, VarInfo, Expr, DL, InsertBefore->getIterator());
#elif LLVM_VERSION_MAJOR >= 22
    return llvm::DIBuilder::insertDbgValueIntrinsic(V, VarInfo, Expr, DL, InsertBefore->getIterator());
#else
    return llvm::DIBuilder::insertDbgValueIntrinsic(V, VarInfo, Expr, DL, InsertBefore);
#endif
  }
  inline DbgInstPtr insertDeclare(llvm::Value *Storage, llvm::DILocalVariable *VarInfo, llvm::DIExpression *Expr,
                                  const llvm::DILocation *DL, llvm::Instruction *InsertBefore) {
#if LLVM_VERSION_MAJOR >= 22
    return llvm::DIBuilder::insertDeclare(Storage, VarInfo, Expr, DL, InsertBefore->getIterator());
#else
    return llvm::DIBuilder::insertDeclare(Storage, VarInfo, Expr, DL, InsertBefore);
#endif
  }
  inline llvm::DINamespace *createNameSpace(llvm::DIScope *Scope, llvm::StringRef Name, llvm::DIFile *File,
                                            unsigned LineNo, bool ExportSymbols) {
    return llvm::DIBuilder::createNameSpace(Scope, Name, ExportSymbols);
  }

  // SysRoot Argument only for LLVM <= 10 backwards compatibility
  llvm::DIModule *createModule(llvm::DIScope *Scope, llvm::StringRef Name, llvm::StringRef ConfigurationMacros,
                               llvm::StringRef IncludePath, llvm::StringRef APINotesFile = {},
                               llvm::DIFile *File = nullptr, unsigned LineNo = 0, bool IsDecl = false,
                               llvm::StringRef SysRoot = {}) {
    // Simply proxy the call

    return llvm::DIBuilder::createModule(Scope, Name, ConfigurationMacros, IncludePath, APINotesFile, File, LineNo,
                                         IsDecl);
  }

  inline llvm::DITemplateTypeParameter *createTemplateTypeParameter(llvm::DIScope *Scope, llvm::StringRef Name,
                                                                    llvm::DIType *Ty) {
    return llvm::DIBuilder::createTemplateTypeParameter(Scope, Name, Ty, true);
  }

  inline llvm::DITemplateValueParameter *createTemplateValueParameter(llvm::DIScope *Scope, llvm::StringRef Name,
                                                                      llvm::DIType *Ty, llvm::Constant *Val) {
    return llvm::DIBuilder::createTemplateValueParameter(Scope, Name, Ty, true, Val);
  }
};
} // namespace IGCLLVM

#endif
