;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; A FunctionGroup pass that does not change the IR keeps the function and the
; module analyses.

; RUN: %opt_new_pm_opaque -passes='FunctionGroupLegalization,require<callgraph>,function(require<domtree>),GenXGroupBaling,require<callgraph>,function(require<domtree>)' \
; RUN: -debug-pass-manager -march=genx64 -mcpu=Xe2 -mtriple=spir64-unknown-unknown -disable-output < %s 2>&1 \
; RUN: | FileCheck %s

; CHECK: Running analysis: CallGraphAnalysis
; CHECK: Running analysis: DominatorTreeAnalysis on K
; CHECK: Running pass: {{.*}}FunctionGroupRunPass<{{.*}}GenXGroupBaling>
; CHECK-NOT: Invalidating analysis: CallGraphAnalysis
; CHECK-NOT: Running analysis: CallGraphAnalysis
; CHECK-NOT: Running analysis: DominatorTreeAnalysis on K
; CHECK-NOT: Invalidating analysis: DominatorTreeAnalysis on K

declare void @llvm.genx.oword.st.v8i32(i32, i32, <8 x i32>)

define dllexport spir_kernel void @K(<8 x i32> %x) #0 {
  %y = add <8 x i32> %x, %x
  call void @llvm.genx.oword.st.v8i32(i32 0, i32 0, <8 x i32> %y)
  ret void
}

attributes #0 = { "CMGenxMain" }
