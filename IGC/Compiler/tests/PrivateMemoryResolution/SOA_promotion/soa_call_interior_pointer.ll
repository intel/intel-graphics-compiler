;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; REQUIRES: regkeys
;
; RUN: igc_opt --opaque-pointers --ocl --igc-private-mem-resolution --platformpvc \
; RUN:   --regkey EnablePrivMemNewSOATranspose=2 --regkey EnableSOAAcrossCalls=1 --regkey EnableSOAUniformArgs=0 -S %s | FileCheck %s

; Check that calls to function when alloca is passed with offset do not prevent SoA promotion of the alloca.

; A pointer into the middle of a SoA-promoted alloca is passed to a callee. Its offset (32 bytes, chunk 8) is a
; multiple of the 4-byte chunk, so the caller passes the address of chunk 8 of the lane, and the callee addresses the
; bytes at offset Y from its argument as chunk Y / 4 after it. The chunk math is unsigned, so the callee may only
; address bytes at or after its argument: a GEP from it whose index is not provably non-negative keeps the alloca out
; of SoA (%c, and %e whose pointer is forwarded to such a callee), as does a pointer whose offset is not at the start of
; a chunk (%b). An argument only receiving the start of an alloca (%f) has its bounds, so its GEPs need no such proof.

; CHECK-LABEL: define spir_kernel void @kernel(
; CHECK:       [[SIMD:%.*]] = call i32 @llvm.genx.GenISA.simdSize()
; CHECK:       [[BASE:%.*]] = add nuw nsw i64 %privBaseInt,
; CHECK:       [[CHUNK8:%.*]] = mul i32 [[SIMD]], 32
; CHECK:       [[CHUNK8X:%.*]] = zext i32 [[CHUNK8]] to i64
; CHECK:       [[MIDINT:%.*]] = add nuw nsw i64 [[BASE]], [[CHUNK8X]]
; CHECK:       [[MID:%.*]] = inttoptr i64 [[MIDINT]] to ptr
; CHECK:       call void @callee(ptr [[MID]], i32 %i, ptr addrspace(1) %d)
; CHECK:       [[ODD:%.*]] = getelementptr inbounds i8, ptr {{%.*}}, i32 2
; CHECK:       call void @callee_odd(ptr [[ODD]], ptr addrspace(1) %d)
; CHECK:       [[NEG:%.*]] = getelementptr inbounds [64 x float], ptr {{%.*}}, i32 0, i32 8
; CHECK:       call void @callee_neg(ptr [[NEG]], ptr addrspace(1) %d)
; CHECK:       [[FWD:%.*]] = getelementptr inbounds [64 x float], ptr {{%.*}}, i32 0, i32 8
; CHECK:       call void @fwd(ptr [[FWD]], ptr addrspace(1) %d)
; CHECK-NOT:   getelementptr
; CHECK:       call void @callee_start(ptr {{%.*}}, i32 %i, ptr addrspace(1) %d)

; CHECK-LABEL: define internal void @callee(
; CHECK:       [[CSIMD:%.*]] = call i32 @llvm.genx.GenISA.simdSize()
; CHECK:       [[CBASE:%.*]] = ptrtoint ptr %p to i64
; CHECK:       [[OFF:%.*]] = mul nsw i32 %im, 4
; CHECK:       [[CH:%.*]] = lshr i32 [[OFF]], 2
; CHECK:       [[CHB:%.*]] = mul i32 [[CH]], 4
; CHECK:       [[CHO:%.*]] = mul i32 [[CSIMD]], [[CHB]]
; CHECK:       [[CHOX:%.*]] = zext i32 [[CHO]] to i64
; CHECK:       add nuw nsw i64 [[CBASE]], [[CHOX]]
; CHECK:       store float 1.000000e+00
; CHECK:       [[ABOVE:%.*]] = mul i32 [[CSIMD]], 8
; CHECK:       [[ABOVEX:%.*]] = zext i32 [[ABOVE]] to i64
; CHECK:       add nuw nsw i64 [[CBASE]], [[ABOVEX]]
; CHECK:       load float
; CHECK-LABEL: define internal void @callee_odd(
; CHECK-NOT:   ptrtoint
; CHECK:       store i16 1, ptr %p, align 2

; CHECK-LABEL: define internal void @callee_neg(
; CHECK-NOT:   ptrtoint
; CHECK:       getelementptr inbounds float, ptr %p, i32 -2

; CHECK-LABEL: define internal void @fwd(
; CHECK:       call void @fwd_neg(ptr %p, ptr addrspace(1) %d)

; CHECK-LABEL: define internal void @fwd_neg(
; CHECK-NOT:   ptrtoint
; CHECK:       getelementptr inbounds float, ptr %p, i32 -2

; CHECK-LABEL: define internal void @callee_start(
; CHECK:       [[SSIMD:%.*]] = call i32 @llvm.genx.GenISA.simdSize()
; CHECK:       [[SBASE:%.*]] = ptrtoint ptr %p to i64
; CHECK:       [[SOFF:%.*]] = mul nsw i32 %i, 4
; CHECK:       lshr i32 [[SOFF]], 2
; CHECK:       store float 1.000000e+00
define spir_kernel void @kernel(ptr addrspace(1) %d, <8 x i32> %r0, <8 x i32> %payloadHeader, <3 x i32> %enqueuedLocalSize, i16 %localIdX, i16 %localIdY, i16 %localIdZ, ptr %privateBase) {
  %a = alloca [64 x float], align 4
  %b = alloca [64 x float], align 4
  %c = alloca [64 x float], align 4
  %e = alloca [64 x float], align 4
  %f = alloca [64 x float], align 4
  %i = extractelement <8 x i32> %payloadHeader, i64 0
  %mid = getelementptr inbounds [64 x float], ptr %a, i32 0, i32 8
  call void @callee(ptr %mid, i32 %i, ptr addrspace(1) %d)
  %odd = getelementptr inbounds i8, ptr %b, i32 2
  call void @callee_odd(ptr %odd, ptr addrspace(1) %d)
  %negmid = getelementptr inbounds [64 x float], ptr %c, i32 0, i32 8
  call void @callee_neg(ptr %negmid, ptr addrspace(1) %d)
  %fwdmid = getelementptr inbounds [64 x float], ptr %e, i32 0, i32 8
  call void @fwd(ptr %fwdmid, ptr addrspace(1) %d)
  call void @callee_start(ptr %f, i32 %i, ptr addrspace(1) %d)
  ret void
}

define internal void @callee(ptr %p, i32 %i, ptr addrspace(1) %d) {
  %im = and i32 %i, 15
  %e = getelementptr inbounds float, ptr %p, i32 %im
  store float 1.0, ptr %e, align 4
  %above = getelementptr inbounds float, ptr %p, i32 2
  %v = load float, ptr %above, align 4
  store float %v, ptr addrspace(1) %d, align 4
  ret void
}

define internal void @callee_odd(ptr %p, ptr addrspace(1) %d) {
  store i16 1, ptr %p, align 2
  ret void
}

define internal void @callee_neg(ptr %p, ptr addrspace(1) %d) {
  %below = getelementptr inbounds float, ptr %p, i32 -2
  %v = load float, ptr %below, align 4
  store float %v, ptr addrspace(1) %d, align 4
  ret void
}
define internal void @fwd(ptr %p, ptr addrspace(1) %d) {
  call void @fwd_neg(ptr %p, ptr addrspace(1) %d)
  ret void
}

define internal void @fwd_neg(ptr %p, ptr addrspace(1) %d) {
  %below = getelementptr inbounds float, ptr %p, i32 -2
  %v = load float, ptr %below, align 4
  store float %v, ptr addrspace(1) %d, align 4
  ret void
}

define internal void @callee_start(ptr %p, i32 %i, ptr addrspace(1) %d) {
  %e = getelementptr inbounds float, ptr %p, i32 %i
  store float 1.0, ptr %e, align 4
  ret void
}

!IGCMetadata = !{!0}
!igc.functions = !{!500, !520, !521, !522, !523, !524, !525}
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
!520 = !{ptr @callee, !450}
!521 = !{ptr @callee_odd, !450}
!522 = !{ptr @callee_neg, !450}
!523 = !{ptr @fwd, !450}
!524 = !{ptr @fwd_neg, !450}
!525 = !{ptr @callee_start, !450}
