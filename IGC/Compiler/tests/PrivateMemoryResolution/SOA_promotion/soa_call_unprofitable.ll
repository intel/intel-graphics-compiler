;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; REQUIRES: regkeys, llvm-16-plus
;
; RUN: igc_opt --opaque-pointers --ocl --igc-private-mem-resolution --platformpvc \
; RUN:   --regkey EnablePrivMemNewSOATranspose=2 --regkey EnableSOAAcrossCalls=1 \
; RUN:   --regkey EnableAggressiveSOAPromotion=1 --regkey EnableAggressiveSOAProfitabilityCheck=1 --regkey SOASequentialRunThreshold=4 \
; RUN:   -S %s | FileCheck %s --check-prefixes=CHECK,PRUNE
; RUN: igc_opt --opaque-pointers --ocl --igc-private-mem-resolution --platformpvc \
; RUN:   --regkey EnablePrivMemNewSOATranspose=2 --regkey EnableSOAAcrossCalls=1 \
; RUN:   --regkey EnableAggressiveSOAPromotion=1 --regkey EnableAggressiveSOAProfitabilityCheck=1 --regkey SOASequentialRunThreshold=5 \
; RUN:   -S %s | FileCheck %s --check-prefixes=CHECK,RUN5

; Check the profitability check of cross function SoA promotion. A callee argument accessed only with
; constant indices that cover the whole array, or that contain a run of at least
; SOASequentialRunThreshold consecutive elements, is not SoA-promoted (the callee is left
; unchanged), while an argument accessed with a dynamic index is. Element 0 is accessed by a load, store
; or predicated load directly through the argument, and the same element can be reached through several
; GEPs (modelled after the workload).

; @run4: indices {0, 1, 2, 3} of [8 x i32] -> run of 4, no full coverage.
; CHECK-LABEL: define internal void @run4(
; PRUNE-NOT:   GenISA.simdSize
; RUN5:        call i32 @llvm.genx.GenISA.simdSize()
; CHECK:       ret void

; @switch_dup: indices {0, 1, 2, 3} of [4 x i32], each written in two switch cases -> full coverage.
; CHECK-LABEL: define internal void @switch_dup(
; PRUNE-NOT:   GenISA.simdSize
; RUN5-NOT:    GenISA.simdSize
; CHECK:       ret void

; @pred: element 0 read by a predicated load, elements 1..3 by GEPs -> full coverage.
; CHECK-LABEL: define internal void @pred(
; PRUNE-NOT:   GenISA.simdSize
; RUN5-NOT:    GenISA.simdSize
; CHECK:       ret void

; @dyn: dynamic index -> SoA-promoted in all configurations.
; CHECK-LABEL: define internal void @dyn(
; CHECK:       call i32 @llvm.genx.GenISA.simdSize()
; CHECK:       ret void

; @bytegep: elements 1..3 of [4 x i32] reached through i8 GEPs with byte offsets 4, 8, 12 (the canonical
; form produced by newer LLVM InstCombine) -> full coverage.
; CHECK-LABEL: define internal void @bytegep(
; PRUNE-NOT:   GenISA.simdSize
; RUN5-NOT:    GenISA.simdSize
; CHECK:       ret void

; @bytegep_gap: elements {0, 2, 4, 6} of [8 x i32] through i8 GEPs -> no run, no full coverage.
; CHECK-LABEL: define internal void @bytegep_gap(
; CHECK:       call i32 @llvm.genx.GenISA.simdSize()
; CHECK:       ret void

; @arr_run: the argument points to the array at byte 16 of %h; its elements 0..3 are chunks 4..7 of %h, all in the
; array -> run of 4. (Counted from the argument, they would be chunks 0..3, the four i32 fields: no run.)
; CHECK-LABEL: define internal void @arr_run(
; PRUNE-NOT:   GenISA.simdSize
; RUN5:        call i32 @llvm.genx.GenISA.simdSize()
; CHECK:       ret void

; @dyn_off: the argument points to element %i of %x, a dynamic offset only: its accesses are not counted -> promoted
; CHECK-LABEL: define internal void @dyn_off(
; CHECK:       call i32 @llvm.genx.GenISA.simdSize()
; CHECK:       ret void

define spir_kernel void @kernel(ptr addrspace(1) %d, <8 x i32> %r0, <8 x i32> %payloadHeader, <3 x i32> %enqueuedLocalSize, i16 %localIdX, i16 %localIdY, i16 %localIdZ, ptr %privateBase) {
  %a = alloca [8 x i32], align 4
  %b = alloca [4 x i32], align 4
  %c = alloca [4 x i32], align 4
  %e = alloca [64 x float], align 4
  %f = alloca [4 x i32], align 4
  %g = alloca [8 x i32], align 4
  %h = alloca { i32, i32, i32, i32, [4 x i32] }, align 4
  %x = alloca [16 x i32], align 4
  %i = extractelement <8 x i32> %payloadHeader, i64 0
  %p = icmp eq i32 %i, 0
  call void @run4(ptr %a)
  call void @switch_dup(ptr %b, i32 %i)
  call void @pred(ptr %c, i1 %p)
  call void @dyn(ptr %e, i32 %i)
  call void @bytegep(ptr %f)
  call void @bytegep_gap(ptr %g)
  %harr = getelementptr inbounds { i32, i32, i32, i32, [4 x i32] }, ptr %h, i32 0, i32 4
  call void @arr_run(ptr %harr)
  store i32 %i, ptr %h, align 4
  %xi = getelementptr inbounds [16 x i32], ptr %x, i32 0, i32 %i
  call void @dyn_off(ptr %xi)
  ret void
}

define internal void @run4(ptr %q) {
  %v0 = load i32, ptr %q, align 4
  %g1 = getelementptr inbounds i32, ptr %q, i64 1
  %v1 = load i32, ptr %g1, align 4
  %g2 = getelementptr inbounds i32, ptr %q, i64 2
  %v2 = load i32, ptr %g2, align 4
  %g3 = getelementptr inbounds i32, ptr %q, i64 3
  %v3 = load i32, ptr %g3, align 4
  %s0 = add i32 %v0, %v1
  %s1 = add i32 %v2, %v3
  %s = add i32 %s0, %s1
  store i32 %s, ptr %q, align 4
  ret void
}

define internal void @switch_dup(ptr %q, i32 %sel) {
entry:
  switch i32 %sel, label %exit [
    i32 0, label %case0
    i32 1, label %case1
  ]

case0:
  store i32 0, ptr %q, align 4
  %a1 = getelementptr inbounds i32, ptr %q, i64 1
  store i32 1, ptr %a1, align 4
  %a2 = getelementptr inbounds i32, ptr %q, i64 2
  store i32 2, ptr %a2, align 4
  %a3 = getelementptr inbounds i32, ptr %q, i64 3
  store i32 3, ptr %a3, align 4
  br label %exit

case1:
  store i32 4, ptr %q, align 4
  %b1 = getelementptr inbounds i32, ptr %q, i64 1
  store i32 5, ptr %b1, align 4
  %b2 = getelementptr inbounds i32, ptr %q, i64 2
  store i32 6, ptr %b2, align 4
  %b3 = getelementptr inbounds i32, ptr %q, i64 3
  store i32 7, ptr %b3, align 4
  br label %exit

exit:
  ret void
}

define internal void @pred(ptr %q, i1 %p) {
  %v0 = call i32 @llvm.genx.GenISA.PredicatedLoad.i32.p0.i32(ptr %q, i64 4, i1 %p, i32 0)
  %g1 = getelementptr inbounds i32, ptr %q, i64 1
  %v1 = load i32, ptr %g1, align 4
  %g2 = getelementptr inbounds i32, ptr %q, i64 2
  %v2 = load i32, ptr %g2, align 4
  %g3 = getelementptr inbounds i32, ptr %q, i64 3
  %v3 = load i32, ptr %g3, align 4
  %s0 = add i32 %v0, %v1
  %s1 = add i32 %v2, %v3
  %s = add i32 %s0, %s1
  store i32 %s, ptr %g3, align 4
  ret void
}

define internal void @dyn(ptr %q, i32 %k) {
  %g = getelementptr inbounds float, ptr %q, i32 %k
  %v = load float, ptr %g, align 4
  %s = fadd float %v, 1.0
  store float %s, ptr %g, align 4
  ret void
}

define internal void @bytegep(ptr %q) {
  %v0 = load i32, ptr %q, align 4
  %g1 = getelementptr inbounds i8, ptr %q, i64 4
  %v1 = load i32, ptr %g1, align 4
  %g2 = getelementptr inbounds i8, ptr %q, i64 8
  %v2 = load i32, ptr %g2, align 4
  %g3 = getelementptr inbounds i8, ptr %q, i64 12
  %v3 = load i32, ptr %g3, align 4
  %s0 = add i32 %v0, %v1
  %s1 = add i32 %v2, %v3
  %s = add i32 %s0, %s1
  store i32 %s, ptr %q, align 4
  ret void
}

define internal void @bytegep_gap(ptr %q) {
  %v0 = load i32, ptr %q, align 4
  %g2 = getelementptr inbounds i8, ptr %q, i64 8
  %v2 = load i32, ptr %g2, align 4
  %g4 = getelementptr inbounds i8, ptr %q, i64 16
  %v4 = load i32, ptr %g4, align 4
  %g6 = getelementptr inbounds i8, ptr %q, i64 24
  %v6 = load i32, ptr %g6, align 4
  %s0 = add i32 %v0, %v2
  %s1 = add i32 %v4, %v6
  %s = add i32 %s0, %s1
  store i32 %s, ptr %q, align 4
  ret void
}

define internal void @arr_run(ptr %q) {
  %v0 = load i32, ptr %q, align 4
  %g1 = getelementptr inbounds i32, ptr %q, i64 1
  %v1 = load i32, ptr %g1, align 4
  %g2 = getelementptr inbounds i32, ptr %q, i64 2
  %v2 = load i32, ptr %g2, align 4
  %g3 = getelementptr inbounds i32, ptr %q, i64 3
  %v3 = load i32, ptr %g3, align 4
  %s0 = add i32 %v0, %v1
  %s1 = add i32 %v2, %v3
  %s = add i32 %s0, %s1
  store i32 %s, ptr %q, align 4
  ret void
}

define internal void @dyn_off(ptr %q) {
  %v0 = load i32, ptr %q, align 4
  %g1 = getelementptr inbounds i32, ptr %q, i64 1
  %v1 = load i32, ptr %g1, align 4
  %g2 = getelementptr inbounds i32, ptr %q, i64 2
  %v2 = load i32, ptr %g2, align 4
  %g3 = getelementptr inbounds i32, ptr %q, i64 3
  %v3 = load i32, ptr %g3, align 4
  %s0 = add i32 %v0, %v1
  %s1 = add i32 %v2, %v3
  %s = add i32 %s0, %s1
  store i32 %s, ptr %q, align 4
  ret void
}

declare i32 @llvm.genx.GenISA.PredicatedLoad.i32.p0.i32(ptr, i64, i1, i32)

!IGCMetadata = !{!0}
!igc.functions = !{!500, !520, !521, !522, !523, !524, !525, !526, !527}
!0 = !{!"ModuleMD", !1, !3}
!1 = !{!"compOpt", !2}
!2 = !{!"UseScratchSpacePrivateMemory", i1 false}
!3 = !{!"FuncMD", !10, !11}
!10 = !{!"FuncMDMap[0]", ptr @kernel}
!11 = !{!"FuncMDValue[0]", !20}
!20 = !{!"implicitArgInfoList", !21, !22, !23, !24, !25, !26, !27}
!21 = !{!"implicitArgInfoListVec[0]", !30}
!22 = !{!"implicitArgInfoListVec[1]", !31}
!23 = !{!"implicitArgInfoListVec[2]", !32}
!24 = !{!"implicitArgInfoListVec[3]", !33}
!25 = !{!"implicitArgInfoListVec[4]", !34}
!26 = !{!"implicitArgInfoListVec[5]", !35}
!27 = !{!"implicitArgInfoListVec[6]", !36}
!30 = !{!"argId", i32 0}
!31 = !{!"argId", i32 1}
!32 = !{!"argId", i32 7}
!33 = !{!"argId", i32 8}
!34 = !{!"argId", i32 9}
!35 = !{!"argId", i32 10}
!36 = !{!"argId", i32 13}
!408 = !{!409, !410}
!409 = !{!"function_type", i32 0}
!410 = !{!"implicit_arg_desc", !411, !412, !413, !414, !415, !416, !417}
!411 = !{i32 0}
!412 = !{i32 1}
!413 = !{i32 7}
!414 = !{i32 8}
!415 = !{i32 9}
!416 = !{i32 10}
!417 = !{i32 13}
!450 = !{!451}
!451 = !{!"function_type", i32 1}
!500 = !{ptr @kernel, !408}
!520 = !{ptr @run4, !450}
!521 = !{ptr @switch_dup, !450}
!522 = !{ptr @pred, !450}
!523 = !{ptr @dyn, !450}
!524 = !{ptr @bytegep, !450}
!525 = !{ptr @bytegep_gap, !450}
!526 = !{ptr @arr_run, !450}
!527 = !{ptr @dyn_off, !450}
