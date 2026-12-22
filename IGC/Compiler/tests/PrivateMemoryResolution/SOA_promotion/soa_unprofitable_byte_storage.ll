;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; REQUIRES: regkeys, llvm-16-plus
;
; Check the profitability check for byte storage reinterpreted as a struct.
; Consecutive fields of the object stored in a byte array are not a run of array elements,
; so they do not make the alloca unprofitable.
; - %storage: { [128 x i8] }, the kernel stores floats to bytes 0..28 and @read loads floats from bytes
;   32..44 and one at a dynamic offset. Runs of 8 and 4 chunks of the byte array do not count, so it is
;   SoA-promoted.
; - %arr: [16 x i32], the kernel stores to elements 0..7, a run of array elements, and loads one at a
;   dynamic index, so it stays in AoS layout.
; The per-lane stride is one 4-byte chunk in SoA layout and the whole alloca in AoS layout (64 bytes for
; %arr).
;
; RUN: igc_opt --opaque-pointers --ocl --igc-private-mem-resolution --platformpvc \
; RUN:   --regkey EnablePrivMemNewSOATranspose=2 --regkey EnableSOAAcrossCalls=1 \
; RUN:   --regkey EnableAggressiveSOAPromotion=1 --regkey EnableSOAMixedWidthAccess=1 \
; RUN:   --regkey EnableAggressiveSOAProfitabilityCheck=1 --regkey SOASequentialRunThreshold=4 \
; RUN:   -S %s | FileCheck %s

; CHECK-LABEL: define spir_kernel void @kernel(
; CHECK-NOT:   = alloca
; CHECK:       [[LANE:%.*]] = zext i16 {{%.*}} to i32
; CHECK-DAG:   mul i32 [[LANE]], 4
; CHECK-DAG:   mul i32 [[LANE]], 64
; CHECK-NOT:   mul i32 [[LANE]], 128
; CHECK:       call void @read(ptr {{%.*}}, i32 %i)

; CHECK-LABEL: define internal void @read(
; CHECK:       call i32 @llvm.genx.GenISA.simdSize()
; CHECK:       ret void

%struct.Storage = type { [128 x i8] }

define spir_kernel void @kernel(ptr addrspace(1) %d, <8 x i32> %r0, <8 x i32> %payloadHeader, <3 x i32> %enqueuedLocalSize, i16 %localIdX, i16 %localIdY, i16 %localIdZ, ptr %privateBase) {
  %storage = alloca %struct.Storage, align 16
  %arr = alloca [16 x i32], align 16
  %i = extractelement <8 x i32> %payloadHeader, i64 0
  store float 0.0, ptr %storage, align 4
  %s1 = getelementptr inbounds i8, ptr %storage, i64 4
  store float 1.0, ptr %s1, align 4
  %s2 = getelementptr inbounds i8, ptr %storage, i64 8
  store float 2.0, ptr %s2, align 4
  %s3 = getelementptr inbounds i8, ptr %storage, i64 12
  store float 3.0, ptr %s3, align 4
  %s4 = getelementptr inbounds i8, ptr %storage, i64 16
  store float 4.0, ptr %s4, align 4
  %s5 = getelementptr inbounds i8, ptr %storage, i64 20
  store float 5.0, ptr %s5, align 4
  %s6 = getelementptr inbounds i8, ptr %storage, i64 24
  store float 6.0, ptr %s6, align 4
  %s7 = getelementptr inbounds i8, ptr %storage, i64 28
  store float 7.0, ptr %s7, align 4
  store i32 0, ptr %arr, align 4
  %a1 = getelementptr inbounds [16 x i32], ptr %arr, i64 0, i64 1
  store i32 1, ptr %a1, align 4
  %a2 = getelementptr inbounds [16 x i32], ptr %arr, i64 0, i64 2
  store i32 2, ptr %a2, align 4
  %a3 = getelementptr inbounds [16 x i32], ptr %arr, i64 0, i64 3
  store i32 3, ptr %a3, align 4
  %a4 = getelementptr inbounds [16 x i32], ptr %arr, i64 0, i64 4
  store i32 4, ptr %a4, align 4
  %a5 = getelementptr inbounds [16 x i32], ptr %arr, i64 0, i64 5
  store i32 5, ptr %a5, align 4
  %a6 = getelementptr inbounds [16 x i32], ptr %arr, i64 0, i64 6
  store i32 6, ptr %a6, align 4
  %a7 = getelementptr inbounds [16 x i32], ptr %arr, i64 0, i64 7
  store i32 7, ptr %a7, align 4
  %ad = getelementptr inbounds [16 x i32], ptr %arr, i64 0, i32 %i
  %v = load i32, ptr %ad, align 4
  store i32 %v, ptr addrspace(1) %d, align 4
  call void @read(ptr %storage, i32 %i)
  ret void
}

define internal void @read(ptr %p, i32 %i) {
  %g0 = getelementptr inbounds i8, ptr %p, i64 32
  %x0 = load float, ptr %g0, align 4
  %g1 = getelementptr inbounds i8, ptr %p, i64 36
  %x1 = load float, ptr %g1, align 4
  %g2 = getelementptr inbounds i8, ptr %p, i64 40
  %x2 = load float, ptr %g2, align 4
  %g3 = getelementptr inbounds i8, ptr %p, i64 44
  %x3 = load float, ptr %g3, align 4
  %gd = getelementptr inbounds float, ptr %p, i32 %i
  %xd = load float, ptr %gd, align 4
  %s0 = fadd float %x0, %x1
  %s1 = fadd float %x2, %x3
  %s2 = fadd float %s0, %s1
  %s3 = fadd float %s2, %xd
  store float %s3, ptr %p, align 4
  ret void
}

!IGCMetadata = !{!0}
!igc.functions = !{!6, !7}

!0 = !{!"ModuleMD", !1, !3}
!1 = !{!"compOpt", !2}
!2 = !{!"UseScratchSpacePrivateMemory", i1 false}
!3 = !{!"FuncMD", !4, !5}
!4 = !{!"FuncMDMap[0]", ptr @kernel}
!5 = !{!"FuncMDValue[0]", !20}
!6 = !{ptr @kernel, !408}
!7 = !{ptr @read, !450}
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
