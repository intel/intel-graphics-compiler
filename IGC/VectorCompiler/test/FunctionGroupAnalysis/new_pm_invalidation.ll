;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; Under the new pass manager, the cached groups are recomputed after a pass
; that deletes a grouped function or may change the call graph.

; RUN: %opt_new_pm_opaque -passes='require<FunctionGroupAnalysis>,globaldce,print<FunctionGroupAnalysis>' \
; RUN: -march=genx64 -mcpu=Xe2 -disable-output < %s 2>&1 | FileCheck %s --check-prefix=DELETE
; RUN: %opt_new_pm_opaque -passes='require<FunctionGroupAnalysis>,function(instcombine),require<FunctionGroupAnalysis>' \
; RUN: -debug-pass-manager -march=genx64 -mcpu=Xe2 -disable-output < %s 2>&1 | FileCheck %s --check-prefix=FUNCTION-PASS

; The FunctionGroup analyses go away with the groups.
; RUN: %opt_new_pm_opaque -passes='require<grouploopinfo>,invalidate<FunctionGroupAnalysis>' \
; RUN: -debug-pass-manager -march=genx64 -mcpu=Xe2 -disable-output < %s 2>&1 | FileCheck %s --check-prefix=CASCADE

; RUN: %opt_new_pm_opaque -passes='print<groupdomtree>,print<grouploopinfo>' \
; RUN: -march=genx64 -mcpu=Xe2 -disable-output < %s 2>&1 | FileCheck %s --check-prefix=PRINT

; DELETE: Number of Groups = 1
; DELETE: Number of SubGroups = 0

; FUNCTION-PASS: Running analysis: {{.*}}FunctionGroupAnalysisPass
; FUNCTION-PASS: Running pass: InstCombinePass
; FUNCTION-PASS: Invalidating analysis: {{.*}}FunctionGroupAnalysisPass
; FUNCTION-PASS: Running analysis: {{.*}}FunctionGroupAnalysisPass

; CASCADE: Running pass: InvalidateAnalysisPass<{{.*}}FunctionGroupAnalysisPass>
; CASCADE-DAG: Invalidating analysis: {{.*}}FunctionGroupAnalysisPass
; CASCADE-DAG: Invalidating analysis: {{.*}}FunctionGroupWrapperAnalysis<{{.*}}DominatorTreeGroupWrapperPass>
; CASCADE-DAG: Invalidating analysis: {{.*}}FunctionGroupWrapperAnalysis<{{.*}}LoopInfoGroupWrapperPass>

; PRINT: Dump of <DominatorTreeGroupWrapperPassWrapper> for FunctionGroup: K --start
; PRINT-NEXT: Function: K
; PRINT: Dump of <DominatorTreeGroupWrapperPassWrapper> for FunctionGroup: unused_stackcall --start
; PRINT-NEXT: Function: unused_stackcall
; PRINT: Dump of <LoopInfoGroupWrapperPassWrapper> for FunctionGroup: K --start
; PRINT-NEXT: Function: K
; PRINT: Dump of <LoopInfoGroupWrapperPassWrapper> for FunctionGroup: unused_stackcall --start
; PRINT-NEXT: Function: unused_stackcall

target datalayout = "e-p:64:64-i64:64-n8:16:32:64"
target triple = "spir64-unknown-unknown"

define internal spir_func void @unused_stackcall(i32 %0) #0 {
  ret void
}

define dllexport spir_kernel void @K(i32 %0, i32 %1) #1 {
  %add = add i32 %0, 0
  ret void
}

attributes #0 = { noinline nounwind "CMStackCall" }
attributes #1 = { noinline nounwind "CMGenxMain" }
