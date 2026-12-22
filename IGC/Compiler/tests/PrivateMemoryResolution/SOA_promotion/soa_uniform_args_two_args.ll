;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; REQUIRES: regkeys, llvm-16-plus
;
; Check that a callee with two uniform SoA arguments gets the lane bases of both arguments at entry.
;
; RUN: igc_opt --opaque-pointers --ocl --igc-private-mem-resolution --platformmtl \
; RUN:   --regkey EnablePrivMemNewSOATranspose=2 --regkey EnableSOAAcrossCalls=1 \
; RUN:   --regkey EnableSOAUniformArgs=1 -S %s | FileCheck %s

; CHECK-LABEL: define internal void @mixed(
; CHECK:       call i16 @llvm.genx.GenISA.simdLaneId()
; CHECK:       [[UINT:%.*]] = ptrtoint ptr %u to i64
; CHECK:       [[ULANE:%.*]] = mul i64 {{%.*}}, 4
; CHECK:       [[UBASE:%.*]] = add nuw nsw i64 [[UINT]], [[ULANE]]
; CHECK:       [[VINT:%.*]] = ptrtoint ptr %v to i64
; CHECK:       [[VLANE:%.*]] = mul i64 {{%.*}}, 4
; CHECK:       [[VBASE:%.*]] = add nuw nsw i64 [[VINT]], [[VLANE]]
; CHECK:       add nuw nsw i64 [[UBASE]],
; CHECK:       load float
; CHECK:       add nuw nsw i64 [[VBASE]],
; CHECK:       store float
; CHECK:       ret void

define spir_kernel void @kernel(ptr addrspace(1) %d, <8 x i32> %r0, <8 x i32> %payloadHeader, <3 x i32> %enqueuedLocalSize, i16 %localIdX, i16 %localIdY, i16 %localIdZ, ptr %privateBase) {
  %a = alloca [64 x float], align 4
  %b = alloca [64 x float], align 4
  %lid = zext i16 %localIdX to i32
  %j = and i32 %lid, 15
  call void @mixed(ptr %a, ptr %b)
  %aj = getelementptr inbounds [64 x float], ptr %a, i32 0, i32 %j
  store float 0.0, ptr %aj, align 4
  %bj = getelementptr inbounds [64 x float], ptr %b, i32 0, i32 %j
  store float 0.0, ptr %bj, align 4
  call void @mixed(ptr %a, ptr %b)
  ret void
}

define internal void @mixed(ptr %u, ptr %v) {
  %g1 = getelementptr inbounds float, ptr %u, i32 1
  %x = load float, ptr %g1, align 4
  %h1 = getelementptr inbounds float, ptr %v, i32 1
  store float %x, ptr %h1, align 4
  ret void
}

!IGCMetadata = !{!0}
!igc.functions = !{!500, !520}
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
!520 = !{ptr @mixed, !450}
