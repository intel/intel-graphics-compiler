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
; RUN:   --regkey EnablePrivMemNewSOATranspose=2 --regkey EnableSOAAcrossCalls=1 --regkey EnableAggressiveSOAPromotion=1 \
; RUN:   -S %s | FileCheck %s

; Check that we don't promote allocas whose pointers are passed to a callee when the pointer can be at a negative offset from the start of the alloca:
; - %neg: the kernel passes 4 floats before %neg, @neg_callee accesses its argument + 4 floats.
; - %dyn: the kernel passes %dyn + (%k - 4) floats, %k in [0, 4), @dyn_callee accesses its argument + 4 floats.
; - %fwd: the kernel passes the start of %fwd, @fwd_callee passes its argument - 4 floats on to @fwd_f, which accesses
;   its argument + 4 floats.

; CHECK-LABEL: define spir_kernel void @kernel(
; CHECK-NOT:   %privBaseInt
; CHECK:       [[NEG:%.*]] = getelementptr float, ptr {{%.*}}, i32 -4
; CHECK:       call void @neg_callee(ptr [[NEG]], ptr addrspace(1) %d)
; CHECK:       [[DYN:%.*]] = getelementptr float, ptr {{%.*}}, i32 %km4
; CHECK:       call void @dyn_callee(ptr [[DYN]], ptr addrspace(1) %d)
; CHECK:       call void @fwd_callee(ptr {{%.*}}, ptr addrspace(1) %d)
; CHECK-NOT:   %privBaseInt
; CHECK:       ret void

; CHECK-LABEL: define internal void @fwd_callee(
; CHECK:       [[FWD:%.*]] = getelementptr float, ptr %p, i32 -4
; CHECK:       call void @fwd_f(ptr [[FWD]])

define spir_kernel void @kernel(ptr addrspace(1) %d, <8 x i32> %r0, <8 x i32> %payloadHeader, <3 x i32> %enqueuedLocalSize, i16 %localIdX, i16 %localIdY, i16 %localIdZ, ptr %privateBase) {
  %neg = alloca [64 x float], align 4
  %dyn = alloca [64 x float], align 4
  %fwd = alloca [64 x float], align 4
  %i = extractelement <8 x i32> %payloadHeader, i64 0
  %below = getelementptr float, ptr %neg, i32 -4
  call void @neg_callee(ptr %below, ptr addrspace(1) %d)
  %k = and i32 %i, 3
  %km4 = sub i32 %k, 4
  %b = getelementptr float, ptr %dyn, i32 %km4
  call void @dyn_callee(ptr %b, ptr addrspace(1) %d)
  call void @fwd_callee(ptr %fwd, ptr addrspace(1) %d)
  %ni = getelementptr inbounds [64 x float], ptr %neg, i32 0, i32 %i
  %nv = load float, ptr %ni, align 4
  store float %nv, ptr addrspace(1) %d, align 4
  %di = getelementptr inbounds [64 x float], ptr %dyn, i32 0, i32 %i
  %dv = load float, ptr %di, align 4
  store float %dv, ptr addrspace(1) %d, align 4
  %fi = getelementptr inbounds [64 x float], ptr %fwd, i32 0, i32 %i
  %fv = load float, ptr %fi, align 4
  store float %fv, ptr addrspace(1) %d, align 4
  ret void
}

define internal void @neg_callee(ptr %p, ptr addrspace(1) %d) {
  %e = getelementptr float, ptr %p, i32 4
  store float 1.0, ptr %e, align 4
  ret void
}

define internal void @dyn_callee(ptr %p, ptr addrspace(1) %d) {
  %e = getelementptr float, ptr %p, i32 4
  %v = load float, ptr %e, align 4
  store float %v, ptr addrspace(1) %d, align 4
  ret void
}

define internal void @fwd_callee(ptr %p, ptr addrspace(1) %d) {
  %q = getelementptr float, ptr %p, i32 -4
  call void @fwd_f(ptr %q)
  ret void
}

define internal void @fwd_f(ptr %q) {
  %e = getelementptr float, ptr %q, i32 4
  store float 1.0, ptr %e, align 4
  ret void
}

!IGCMetadata = !{!0}
!igc.functions = !{!500, !520, !521, !522, !523}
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
!520 = !{ptr @neg_callee, !450}
!521 = !{ptr @dyn_callee, !450}
!522 = !{ptr @fwd_callee, !450}
!523 = !{ptr @fwd_f, !450}
