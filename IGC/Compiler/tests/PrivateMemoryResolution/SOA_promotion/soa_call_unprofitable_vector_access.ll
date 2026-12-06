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
; RUN:   -S %s | FileCheck %s --check-prefixes=CHECK,RUN4
; RUN: igc_opt --opaque-pointers --ocl --igc-private-mem-resolution --platformpvc \
; RUN:   --regkey EnablePrivMemNewSOATranspose=2 --regkey EnableSOAAcrossCalls=1 \
; RUN:   --regkey EnableAggressiveSOAPromotion=1 --regkey EnableAggressiveSOAProfitabilityCheck=1 --regkey SOASequentialRunThreshold=5 \
; RUN:   -S %s | FileCheck %s --check-prefixes=CHECK,RUN5

; Check that the profitability check of cross function SoA promotion counts every element touched by a
; load or store. A <4 x i32> access covers the whole [4 x i32] array, exactly like four scalar accesses,
; so neither callee argument is SoA-promoted. The access may also be reached through a chain of GEPs: the
; <4 x i32> store in @vec_gep at byte offset 8 + 2 * 4 covers elements 4..7 of [8 x i32], a run of 4.

; CHECK-LABEL: define internal void @vec(
; CHECK-NOT:   GenISA.simdSize
; CHECK:       ret void

; CHECK-LABEL: define internal void @scalar(
; CHECK-NOT:   GenISA.simdSize
; CHECK:       ret void

; CHECK-LABEL: define internal void @vec_gep(
; RUN4-NOT:    GenISA.simdSize
; RUN5:        call i32 @llvm.genx.GenISA.simdSize()
; CHECK:       ret void

define spir_kernel void @kernel(ptr addrspace(1) %d, <8 x i32> %r0, <8 x i32> %payloadHeader, <3 x i32> %enqueuedLocalSize, i16 %localIdX, i16 %localIdY, i16 %localIdZ, ptr %privateBase) {
  %a = alloca [4 x i32], align 4
  %b = alloca [4 x i32], align 4
  %c = alloca [8 x i32], align 4
  call void @vec(ptr %a)
  call void @scalar(ptr %b)
  call void @vec_gep(ptr %c)
  ret void
}

define internal void @vec(ptr %q) {
  %v = load <4 x i32>, ptr %q, align 4
  %s = add <4 x i32> %v, <i32 1, i32 1, i32 1, i32 1>
  store <4 x i32> %s, ptr %q, align 4
  ret void
}

define internal void @scalar(ptr %q) {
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

define internal void @vec_gep(ptr %q) {
  %row = getelementptr inbounds i8, ptr %q, i64 8
  %g = getelementptr inbounds i32, ptr %row, i64 2
  store <4 x i32> <i32 1, i32 1, i32 1, i32 1>, ptr %g, align 4
  ret void
}

!IGCMetadata = !{!0}
!igc.functions = !{!500, !520, !521, !522}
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
!520 = !{ptr @vec, !450}
!521 = !{ptr @scalar, !450}
!522 = !{ptr @vec_gep, !450}
