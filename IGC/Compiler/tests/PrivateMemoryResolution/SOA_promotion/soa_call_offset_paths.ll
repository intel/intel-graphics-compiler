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
; RUN:   --regkey EnablePrivMemNewSOATranspose=2 --regkey EnableSOAAcrossCalls=1 --regkey EnableSOAUniformArgs=0 --regkey EnableAggressiveSOAPromotion=1 \
; RUN:   -S %s | FileCheck %s

; Test edge cases of across FN SoA promotion with pointers with offsets of SoA-promoted allocas passed to callees (4-byte chunks):
; - %chain: the kernel passes byte 32 (chunk 8) to @chain_f, which passes its argument + 16 bytes (chunk 4) on to
;   @chain_g. Each call site passes the address of the chunk its pointer is at, relative to its own base.
; - %dyn: a dynamic, chunk-aligned offset (element %j, %j = %i & 15). The call site computes the chunk address from it.
; - %x, %y: @two_allocas receives the start of %x and byte 32 of %y. Both allocas are promoted.
; - %cmp: @cmp_callee compares two pointers derived from its argument, which receives byte 32 of %cmp. The comparison
;   is rewritten to compare their byte offsets from the argument, which are non-negative.

; CHECK-LABEL: define spir_kernel void @kernel(
; CHECK:       [[SIMD:%.*]] = call i32 @llvm.genx.GenISA.simdSize()
;; %chain: chunk 8 of the lane.
; CHECK:       [[CHAIN:%.*]] = add nuw nsw i64 %privBaseInt, {{%.*}}
; CHECK:       [[C8:%.*]] = mul i32 [[SIMD]], 32
; CHECK:       [[C8X:%.*]] = zext i32 [[C8]] to i64
; CHECK:       [[CHAINMIDINT:%.*]] = add nuw nsw i64 [[CHAIN]], [[C8X]]
; CHECK:       [[CHAINMID:%.*]] = inttoptr i64 [[CHAINMIDINT]] to ptr
; CHECK:       call void @chain_f(ptr [[CHAINMID]], ptr addrspace(1) %d)
;; %dyn: chunk %j * 4 / 4 of the lane.
; CHECK:       %j = and i32 %i, 15
; CHECK:       [[DYN:%.*]] = add nuw nsw i64 %privBaseInt{{[0-9]+}}, {{%.*}}
; CHECK:       [[DOFF:%.*]] = mul nsw i32 %j, 4
; CHECK:       [[DCH:%.*]] = lshr i32 [[DOFF]], 2
; CHECK:       [[DCHB:%.*]] = mul i32 [[DCH]], 4
; CHECK:       [[DCHO:%.*]] = mul i32 [[SIMD]], [[DCHB]]
; CHECK:       [[DCHOX:%.*]] = zext i32 [[DCHO]] to i64
; CHECK:       [[DYNMIDINT:%.*]] = add nuw nsw i64 [[DYN]], [[DCHOX]]
; CHECK:       [[DYNMID:%.*]] = inttoptr i64 [[DYNMIDINT]] to ptr
; CHECK:       call void @dyn_callee(ptr [[DYNMID]], ptr addrspace(1) %d)
;; %x: its start; %y: chunk 8.
; CHECK:       [[XINT:%.*]] = add nuw nsw i64 %privBaseInt{{[0-9]+}}, {{%.*}}
; CHECK:       [[X:%.*]] = inttoptr i64 [[XINT]] to ptr
; CHECK:       call void @two_allocas(ptr [[X]], ptr addrspace(1) %d)
; CHECK:       [[Y:%.*]] = add nuw nsw i64 %privBaseInt{{[0-9]+}}, {{%.*}}
; CHECK:       [[Y8:%.*]] = mul i32 [[SIMD]], 32
; CHECK:       [[Y8X:%.*]] = zext i32 [[Y8]] to i64
; CHECK:       [[YMIDINT:%.*]] = add nuw nsw i64 [[Y]], [[Y8X]]
; CHECK:       [[YMID:%.*]] = inttoptr i64 [[YMIDINT]] to ptr
; CHECK:       call void @two_allocas(ptr [[YMID]], ptr addrspace(1) %d)
;; %cmp: chunk 8.
; CHECK:       [[CMP:%.*]] = add nuw nsw i64 %privBaseInt{{[0-9]+}}, {{%.*}}
; CHECK:       [[CMP8:%.*]] = mul i32 [[SIMD]], 32
; CHECK:       [[CMP8X:%.*]] = zext i32 [[CMP8]] to i64
; CHECK:       [[CMPMIDINT:%.*]] = add nuw nsw i64 [[CMP]], [[CMP8X]]
; CHECK:       [[CMPMID:%.*]] = inttoptr i64 [[CMPMIDINT]] to ptr
; CHECK:       call void @cmp_callee(ptr [[CMPMID]], i32 %i, ptr addrspace(1) %d)

;; @chain_f passes chunk 4 after its argument.
; CHECK-LABEL: define internal void @chain_f(
; CHECK:       [[FSIMD:%.*]] = call i32 @llvm.genx.GenISA.simdSize()
; CHECK:       [[FBASE:%.*]] = ptrtoint ptr %p to i64
; CHECK:       [[F4:%.*]] = mul i32 [[FSIMD]], 16
; CHECK:       [[F4X:%.*]] = zext i32 [[F4]] to i64
; CHECK:       [[FQINT:%.*]] = add nuw nsw i64 [[FBASE]], [[F4X]]
; CHECK:       [[FQ:%.*]] = inttoptr i64 [[FQINT]] to ptr
; CHECK:       call void @chain_g(ptr [[FQ]], ptr addrspace(1) %d)

;; @chain_g loads chunk 1 after its argument.
; CHECK-LABEL: define internal void @chain_g(
; CHECK:       [[GSIMD:%.*]] = call i32 @llvm.genx.GenISA.simdSize()
; CHECK:       [[GBASE:%.*]] = ptrtoint ptr %q to i64
; CHECK:       [[G1:%.*]] = mul i32 [[GSIMD]], 4
; CHECK:       [[G1X:%.*]] = zext i32 [[G1]] to i64
; CHECK:       add nuw nsw i64 [[GBASE]], [[G1X]]
; CHECK:       load float

; CHECK-LABEL: define internal void @dyn_callee(
; CHECK:       ptrtoint ptr %p to i64
; CHECK:       load float

;; @two_allocas loads chunk 2 after its argument.
; CHECK-LABEL: define internal void @two_allocas(
; CHECK:       [[TSIMD:%.*]] = call i32 @llvm.genx.GenISA.simdSize()
; CHECK:       [[TBASE:%.*]] = ptrtoint ptr %p to i64
; CHECK:       [[T2:%.*]] = mul i32 [[TSIMD]], 8
; CHECK:       [[T2X:%.*]] = zext i32 [[T2]] to i64
; CHECK:       add nuw nsw i64 [[TBASE]], [[T2X]]
; CHECK:       load float

;; @cmp_callee: %p1 < %p2 becomes 4 < %k * 4, the byte offsets from %p.
; CHECK-LABEL: define internal void @cmp_callee(
; CHECK:       ptrtoint ptr %p to i64
; CHECK:       %k = and i32 %i, 15
; CHECK:       [[KOFF:%.*]] = mul nsw i32 %k, 4
; CHECK:       [[C:%.*]] = icmp ult i32 4, [[KOFF]]
; CHECK-NOT:   icmp ult ptr
; CHECK:       %s = select i1 [[C]], float 1.000000e+00, float 2.000000e+00

define spir_kernel void @kernel(ptr addrspace(1) %d, <8 x i32> %r0, <8 x i32> %payloadHeader, <3 x i32> %enqueuedLocalSize, i16 %localIdX, i16 %localIdY, i16 %localIdZ, ptr %privateBase) {
  %chain = alloca [64 x float], align 4
  %dyn = alloca [64 x float], align 4
  %x = alloca [64 x float], align 4
  %y = alloca [64 x float], align 4
  %cmp = alloca [64 x float], align 4
  %i = extractelement <8 x i32> %payloadHeader, i64 0
  %chainmid = getelementptr inbounds [64 x float], ptr %chain, i32 0, i32 8
  call void @chain_f(ptr %chainmid, ptr addrspace(1) %d)
  %j = and i32 %i, 15
  %dynmid = getelementptr inbounds [64 x float], ptr %dyn, i32 0, i32 %j
  call void @dyn_callee(ptr %dynmid, ptr addrspace(1) %d)
  call void @two_allocas(ptr %x, ptr addrspace(1) %d)
  %ymid = getelementptr inbounds [64 x float], ptr %y, i32 0, i32 8
  call void @two_allocas(ptr %ymid, ptr addrspace(1) %d)
  %cmpmid = getelementptr inbounds [64 x float], ptr %cmp, i32 0, i32 8
  call void @cmp_callee(ptr %cmpmid, i32 %i, ptr addrspace(1) %d)
  ret void
}

define internal void @chain_f(ptr %p, ptr addrspace(1) %d) {
  %q = getelementptr inbounds float, ptr %p, i32 4
  call void @chain_g(ptr %q, ptr addrspace(1) %d)
  ret void
}

define internal void @chain_g(ptr %q, ptr addrspace(1) %d) {
  %r = getelementptr inbounds float, ptr %q, i32 1
  %v = load float, ptr %r, align 4
  store float %v, ptr addrspace(1) %d, align 4
  ret void
}

define internal void @dyn_callee(ptr %p, ptr addrspace(1) %d) {
  %v = load float, ptr %p, align 4
  store float %v, ptr addrspace(1) %d, align 4
  ret void
}

define internal void @two_allocas(ptr %p, ptr addrspace(1) %d) {
  %r = getelementptr inbounds float, ptr %p, i32 2
  %v = load float, ptr %r, align 4
  store float %v, ptr addrspace(1) %d, align 4
  ret void
}

define internal void @cmp_callee(ptr %p, i32 %i, ptr addrspace(1) %d) {
  %k = and i32 %i, 15
  %p1 = getelementptr inbounds float, ptr %p, i32 1
  %p2 = getelementptr inbounds float, ptr %p, i32 %k
  %c = icmp ult ptr %p1, %p2
  %s = select i1 %c, float 1.0, float 2.0
  store float %s, ptr %p2, align 4
  store float %s, ptr addrspace(1) %d, align 4
  ret void
}

!IGCMetadata = !{!0}
!igc.functions = !{!500, !520, !521, !522, !523, !524}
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
!520 = !{ptr @chain_f, !450}
!521 = !{ptr @chain_g, !450}
!522 = !{ptr @dyn_callee, !450}
!523 = !{ptr @two_allocas, !450}
!524 = !{ptr @cmp_callee, !450}
