;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; REQUIRES: regkeys, llvm-16-plus
;
; Check that a byte array accessed with wider types (storage reinterpreted as a struct) is SoA-promoted
; with EnableSOAMixedWidthAccess also when it is passed to a callee, and the callee accesses it through
; typed GEPs with float, i32 and sub-chunk i8 accesses.
;
; RUN: igc_opt --opaque-pointers --ocl --igc-private-mem-resolution --platformpvc \
; RUN:   --regkey EnablePrivMemNewSOATranspose=2 --regkey EnableSOAAcrossCalls=1 \
; RUN:   --regkey EnableAggressiveSOAPromotion=1 --regkey EnableSOAMixedWidthAccess=1 -S %s | FileCheck %s
; RUN: igc_opt --opaque-pointers --ocl --igc-private-mem-resolution --platformpvc \
; RUN:   --regkey EnablePrivMemNewSOATranspose=2 --regkey EnableSOAAcrossCalls=1 \
; RUN:   --regkey EnableAggressiveSOAPromotion=1 --regkey EnableSOAMixedWidthAccess=0 -S %s \
; RUN:   | FileCheck %s --check-prefix=OFF

; The lane stride is one 4-byte chunk (SoA), not the 64-byte array (AoS).
; CHECK-LABEL: define spir_kernel void @kernel(
; CHECK-NOT:   = alloca
; CHECK:       [[LANE:%.*]] = zext i16 {{%.*}} to i32
; CHECK:       mul i32 [[LANE]], 4
; CHECK-NOT:   mul i32 [[LANE]], 64
; CHECK:       call void @callee(ptr {{%.*}}, i32 %i)

; The callee strides between chunks by the simd size.
; CHECK-LABEL: define internal void @callee(
; CHECK:       [[CSIMD:%.*]] = call i32 @llvm.genx.GenISA.simdSize()
; CHECK:       [[CBASE:%.*]] = ptrtoint ptr %p to i64
; CHECK:       mul i32 [[CSIMD]],
; CHECK:       load float
; CHECK:       mul i32 [[CSIMD]],
; CHECK:       load i32
; CHECK:       store i8
; CHECK:       ret void

; OFF-LABEL: define spir_kernel void @kernel(
; OFF:         [[LANE:%.*]] = zext i16 {{%.*}} to i32
; OFF:         mul i32 [[LANE]], 64
; OFF-LABEL: define internal void @callee(
; OFF-NOT:     GenISA.simdSize
; OFF:         ret void

%struct.Fields = type { float, float, i32, i32, [12 x i32] }

define spir_kernel void @kernel(ptr addrspace(1) %d, <8 x i32> %r0, <8 x i32> %payloadHeader, <3 x i32> %enqueuedLocalSize, i16 %localIdX, i16 %localIdY, i16 %localIdZ, ptr %privateBase) {
  %a = alloca [64 x i8], align 16
  %i = extractelement <8 x i32> %payloadHeader, i64 0
  %f1 = getelementptr inbounds i8, ptr %a, i64 4
  store float 1.0, ptr %f1, align 4
  %f2 = getelementptr inbounds i8, ptr %a, i64 8
  store i32 7, ptr %f2, align 8
  call void @callee(ptr %a, i32 %i)
  ret void
}

define internal void @callee(ptr %p, i32 %i) {
  %g1 = getelementptr inbounds %struct.Fields, ptr %p, i32 0, i32 1
  %x = load float, ptr %g1, align 4
  %g2 = getelementptr inbounds %struct.Fields, ptr %p, i32 0, i32 4, i32 %i
  %y = load i32, ptr %g2, align 4
  %yf = sitofp i32 %y to float
  %s = fadd float %x, %yf
  store float %s, ptr %p, align 4
  %b = getelementptr inbounds i8, ptr %p, i64 13
  store i8 1, ptr %b, align 1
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
!7 = !{ptr @callee, !450}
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
