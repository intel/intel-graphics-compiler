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

; Check that the profitability check of cross function SoA promotion counts the accesses of the alloca in
; its own function when it is also passed to a callee. The kernel accesses a[0..3] (a run of 4) and
; @dyn_callee indexes it dynamically, which is ignored.

; CHECK-LABEL: define internal void @dyn_callee(
; RUN4-NOT:    GenISA.simdSize
; RUN5:        call i32 @llvm.genx.GenISA.simdSize()
; CHECK:       ret void

define spir_kernel void @kernel(ptr addrspace(1) %d, <8 x i32> %r0, <8 x i32> %payloadHeader, <3 x i32> %enqueuedLocalSize, i16 %localIdX, i16 %localIdY, i16 %localIdZ, ptr %privateBase) {
  %a = alloca [8 x i32], align 4
  %i = extractelement <8 x i32> %payloadHeader, i64 0
  store i32 0, ptr %a, align 4
  %a1 = getelementptr inbounds i32, ptr %a, i64 1
  store i32 0, ptr %a1, align 4
  %a2 = getelementptr inbounds i32, ptr %a, i64 2
  store i32 0, ptr %a2, align 4
  %a3 = getelementptr inbounds i32, ptr %a, i64 3
  store i32 0, ptr %a3, align 4
  call void @dyn_callee(ptr %a, i32 %i)
  ret void
}

define internal void @dyn_callee(ptr %q, i32 %k) {
  %g = getelementptr inbounds i32, ptr %q, i32 %k
  store i32 1, ptr %g, align 4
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
!520 = !{ptr @dyn_callee, !450}
