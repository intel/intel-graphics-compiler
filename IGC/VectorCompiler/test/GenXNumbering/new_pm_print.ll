;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; RUN: %opt_new_pm_opaque -passes='FunctionGroupLegalization,GenXGroupBaling,print<GenXNumbering>' \
; RUN: -march=genx64 -mcpu=Xe2 -mtriple=spir64-unknown-unknown -disable-output < %s 2>&1 | FileCheck %s

; GenXNumbering uses the baling results, which only a GenXGroupBaling pass makes.
; RUN: %not_opt_new_pm_opaque -passes='print<GenXNumbering>' \
; RUN: -march=genx64 -mcpu=Xe2 -mtriple=spir64-unknown-unknown -disable-output < %s 2>&1 \
; RUN: | FileCheck %s --check-prefix=NO-BALING
; RUN: %not_opt_new_pm_opaque -passes='print<GenXGroupBaling>' \
; RUN: -march=genx64 -mcpu=Xe2 -mtriple=spir64-unknown-unknown -disable-output < %s 2>&1 \
; RUN: | FileCheck %s --check-prefix=NO-BALING

; The numbering refers to the baling results, so it goes away with them.
; RUN: %not_opt_new_pm_opaque -passes='FunctionGroupLegalization,GenXGroupBaling,require<GenXNumbering>,invalidate<GenXGroupBaling>,print<GenXNumbering>' \
; RUN: -march=genx64 -mcpu=Xe2 -mtriple=spir64-unknown-unknown -disable-output < %s 2>&1 \
; RUN: | FileCheck %s --check-prefix=NO-BALING

; Running GenXNumbering as a pass computes it once.
; RUN: %opt_new_pm_opaque -passes='FunctionGroupLegalization,GenXGroupBaling,GenXNumbering,print<GenXNumbering>' \
; RUN: -debug-pass-manager -march=genx64 -mcpu=Xe2 -mtriple=spir64-unknown-unknown -disable-output < %s 2>&1 \
; RUN: | FileCheck %s --check-prefix=ONCE

; An empty GenXGroupBaling result survives the invalidation of other analyses.
; RUN: %opt_new_pm_opaque -passes='require<GenXGroupBaling>,invalidate<GenXNumbering>' \
; RUN: -march=genx64 -mcpu=Xe2 -mtriple=spir64-unknown-unknown -disable-output < %s

; Baling erases the dead phi in @kernel, so the function analyses go away.
; RUN: %opt_new_pm_opaque -passes='FunctionGroupLegalization,function(require<domtree>),GenXGroupBaling,function(require<domtree>)' \
; RUN: -debug-pass-manager -march=genx64 -mcpu=Xe2 -mtriple=spir64-unknown-unknown -disable-output < %s 2>&1 \
; RUN: | FileCheck %s --check-prefix=DEAD-PHI

; DEAD-PHI: Running analysis: DominatorTreeAnalysis on kernel
; DEAD-PHI: Running pass: {{.*}}FunctionGroupRunPass<{{.*}}GenXGroupBaling>
; DEAD-PHI: Running analysis: DominatorTreeAnalysis on kernel

; The numbering is cached until GenXGroupBaling runs again.
; RUN: %opt_new_pm_opaque -passes='FunctionGroupLegalization,GenXGroupBaling,require<GenXNumbering>,print<GenXNumbering>,GenXGroupBaling,print<GenXNumbering>' \
; RUN: -debug-pass-manager -march=genx64 -mcpu=Xe2 -mtriple=spir64-unknown-unknown -disable-output < %s 2>&1 \
; RUN: | FileCheck %s --check-prefix=CACHE

; CHECK: GenXNumbering for FunctionGroup kernel
; CHECK-NEXT: kernel:
; CHECK-EMPTY:
; CHECK-NEXT: 1 entry:
; CHECK-NEXT: 6 br i1 %c, label %then, label %end
; CHECK-EMPTY:
; CHECK-NEXT: 7 then:
; CHECK-NEXT: 13 %y = call spir_func <8 x i32> @sub(<8 x i32> %x)
; CHECK-NEXT: 16 br label %end
; CHECK-EMPTY:
; CHECK-NEXT: 17 end:
; CHECK-NEXT: 18 ret void
; CHECK-NEXT: sub:
; CHECK-EMPTY:
; CHECK-NEXT: 20 :
; CHECK-NEXT: 22 %r = add <8 x i32> %a, %a
; CHECK-NEXT: 24 ret <8 x i32> %r

; NO-BALING: GenX instruction baling analysis for a function group must run as a pass before it is used

; CACHE: Running pass: RequireAnalysisPass<{{.*}}FunctionGroupWrapperAnalysis<{{.*}}GenXNumbering>
; CACHE-NEXT: Running analysis: {{.*}}FunctionGroupWrapperAnalysis<{{.*}}GenXNumbering>
; CACHE-NEXT: Running pass: {{.*}}FunctionGroupPrinterPass<{{.*}}GenXNumbering>
; CACHE-NOT: Running analysis: {{.*}}GenXNumbering>
; CACHE: Running pass: {{.*}}FunctionGroupRunPass<{{.*}}GenXGroupBaling>
; CACHE: Invalidating analysis: {{.*}}FunctionGroupWrapperAnalysis<{{.*}}GenXNumbering>
; CACHE: Running pass: {{.*}}FunctionGroupPrinterPass<{{.*}}GenXNumbering>
; CACHE-NEXT: Running analysis: {{.*}}FunctionGroupWrapperAnalysis<{{.*}}GenXNumbering>

; ONCE: Running pass: {{.*}}FunctionGroupRunPass<{{.*}}GenXNumbering>
; ONCE-NEXT: Running analysis: {{.*}}FunctionGroupWrapperAnalysis<{{.*}}GenXNumbering>
; ONCE-NOT: Running analysis: {{.*}}GenXNumbering>

define internal spir_func <8 x i32> @sub(<8 x i32> %a) {
  %r = add <8 x i32> %a, %a
  ret <8 x i32> %r
}

define dllexport spir_kernel void @kernel(<8 x i32> %x, i1 %c, i64 %privBase) #0 {
entry:
  br i1 %c, label %then, label %end

then:
  %y = call spir_func <8 x i32> @sub(<8 x i32> %x)
  br label %end

end:
  %p = phi <8 x i32> [ %x, %entry ], [ %y, %then ]
  ret void
}

attributes #0 = { "CMGenxMain" }
