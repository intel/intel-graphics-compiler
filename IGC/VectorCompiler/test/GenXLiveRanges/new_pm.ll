;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; RUN: %opt_new_pm_opaque -passes='FunctionGroupLegalization,GenXGroupBaling,GenXLiveness,GenXLiveRanges,print<GenXLiveness>' \
; RUN: -march=genx64 -mcpu=Xe2 -mtriple=spir64-unknown-unknown -disable-output < %s 2>&1 | FileCheck %s

; GenXLiveness holds the live ranges built by later passes, so it is never
; computed on demand.
; RUN: %not_opt_new_pm_opaque -passes='FunctionGroupLegalization,GenXGroupBaling,GenXLiveRanges' \
; RUN: -march=genx64 -mcpu=Xe2 -mtriple=spir64-unknown-unknown -disable-output < %s 2>&1 \
; RUN: | FileCheck %s --check-prefix=NO-LIVENESS
; RUN: %not_opt_new_pm_opaque -passes='print<GenXLiveness>' \
; RUN: -march=genx64 -mcpu=Xe2 -mtriple=spir64-unknown-unknown -disable-output < %s 2>&1 \
; RUN: | FileCheck %s --check-prefix=NO-LIVENESS

; Running GenXLiveness keeps the analyses it does not use, and drops the
; results that use the replaced liveness.
; RUN: %opt_new_pm_opaque -passes='FunctionGroupLegalization,GenXGroupBaling,require<GenXNumbering>,GenXLiveness,GenXLiveRanges,GenXLiveness' \
; RUN: -debug-pass-manager -march=genx64 -mcpu=Xe2 -mtriple=spir64-unknown-unknown -disable-output < %s 2>&1 \
; RUN: | FileCheck %s --check-prefix=INVALIDATE

; RUN: %opt_new_pm_opaque -passes='FunctionGroupLegalization,GenXGroupBaling,GenXLiveness,GenXGroupLiveElements,GenXLiveRanges,GenXGroupBaling,print<GenXLiveness>,GenXLiveRanges,print<GenXLiveness>,invalidate<GenXLiveness>' \
; RUN: -debug-pass-manager -march=genx64 -mcpu=Xe2 -mtriple=spir64-unknown-unknown -disable-output < %s 2>&1 \
; RUN: | FileCheck %s --check-prefixes=REBUILD,CHECK

; REBUILD: Running pass: {{.*}}FunctionGroupRunPass<{{.*}}GenXGroupLiveElements>
; REBUILD: Running pass: {{.*}}FunctionGroupRunPass<{{.*}}GenXLiveRanges>
; REBUILD: Running pass: {{.*}}FunctionGroupRunPass<{{.*}}GenXGroupBaling>
; REBUILD: Invalidating analysis: {{.*}}FunctionGroupWrapperAnalysis<{{.*}}GenXNumbering>
; REBUILD: Dump of <GenX liveness analysis> for FunctionGroup: K --start
; REBUILD: Running pass: {{.*}}FunctionGroupRunPass<{{.*}}GenXLiveRanges>
; REBUILD: Running analysis: {{.*}}FunctionGroupWrapperAnalysis<{{.*}}GenXNumbering>
; CHECK: Dump of <GenX liveness analysis> for FunctionGroup: K --start
; CHECK-NEXT: GenXLiveness for FunctionGroup K

; NO-LIVENESS: GenX liveness analysis must run as a pass before it is used

; INVALIDATE: Running pass: {{.*}}FunctionGroupRunPass<{{.*}}GenXLiveness>
; INVALIDATE-NOT: Invalidating analysis:
; INVALIDATE: Running pass: {{.*}}FunctionGroupRunPass<{{.*}}GenXLiveRanges>
; INVALIDATE-NOT: Invalidating analysis:
; INVALIDATE: Running pass: {{.*}}FunctionGroupRunPass<{{.*}}GenXLiveness>
; INVALIDATE-NOT: Invalidating analysis: {{.*}}GenXNumbering>
; INVALIDATE: Invalidating analysis: {{.*}}FunctionGroupWrapperAnalysis<{{.*}}GenXLiveRanges>
; INVALIDATE-NOT: Invalidating analysis:

declare void @llvm.genx.oword.st.v8i32(i32, i32, <8 x i32>)

define dllexport spir_kernel void @K(<8 x i32> %x) #0 {
  %a = add <8 x i32> %x, %x
  call void @llvm.genx.oword.st.v8i32(i32 0, i32 0, <8 x i32> %a)
  ret void
}

attributes #0 = { "CMGenxMain" }
