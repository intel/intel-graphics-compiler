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
; RUN:   --regkey EnablePrivMemNewSOATranspose=1 --regkey EnableAggressiveSOAPromotion=1 --regkey EnableAggressiveSOAProfitabilityCheck=1 \
; RUN:   --regkey SOASequentialRunThreshold=4 -S %s | FileCheck %s --check-prefixes=CHECK,AOS
; RUN: igc_opt --opaque-pointers --ocl --igc-private-mem-resolution --platformpvc \
; RUN:   --regkey EnablePrivMemNewSOATranspose=1 --regkey EnableAggressiveSOAPromotion=1 --regkey EnableAggressiveSOAProfitabilityCheck=1 \
; RUN:   --regkey SOASequentialRunThreshold=9 -S %s | FileCheck %s --check-prefixes=CHECK,SOA

; Check that a struct alloca whose constant index accesses contain a run of at least
; SOASequentialRunThreshold consecutive elements within its array field is not SoA-promoted, even
; when it is also accessed with a dynamic index. In AoS layout the constant runs are vectorized, while
; SoA layout turns each of them into a separate per-lane access. Modelled after the workload:
; elements 0..7 are zero-initialized, one element is written at a dynamic index and elements 0..3
; are copied out.

; The per-lane stride is the whole 260-byte struct in AoS layout and one 4-byte chunk in SoA layout.
; CHECK-LABEL: define spir_kernel void @markov(
; CHECK:       [[LANE:%.*]] = zext i16 {{%.*}} to i32
; AOS:         mul i32 [[LANE]], 260
; SOA:         mul i32 [[LANE]], 4
; CHECK:       ret void
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "spir64-unknown-unknown"

%struct.pw = type { [64 x i32], i32 }

define spir_kernel void @markov(ptr addrspace(1) %d, <8 x i32> %r0, <8 x i32> %payloadHeader, <3 x i32> %enqueuedLocalSize, i16 %localIdX, i16 %localIdY, i16 %localIdZ, ptr %privateBase) {
  %pw = alloca %struct.pw, align 4
  %i = extractelement <8 x i32> %payloadHeader, i64 0
  %idx = zext i32 %i to i64
  call void @llvm.lifetime.start.p0(i64 260, ptr %pw)
  store i32 0, ptr %pw, align 4
  %z1 = getelementptr inbounds i32, ptr %pw, i64 1
  store i32 0, ptr %z1, align 4
  %z2 = getelementptr inbounds i32, ptr %pw, i64 2
  store i32 0, ptr %z2, align 4
  %z3 = getelementptr inbounds i32, ptr %pw, i64 3
  store i32 0, ptr %z3, align 4
  %z4 = getelementptr inbounds i32, ptr %pw, i64 4
  store i32 0, ptr %z4, align 4
  %z5 = getelementptr inbounds i32, ptr %pw, i64 5
  store i32 0, ptr %z5, align 4
  %z6 = getelementptr inbounds i32, ptr %pw, i64 6
  store i32 0, ptr %z6, align 4
  %z7 = getelementptr inbounds i32, ptr %pw, i64 7
  store i32 0, ptr %z7, align 4
  %dyn = getelementptr inbounds i32, ptr %pw, i64 %idx
  store i32 %i, ptr %dyn, align 4
  %v0 = load i32, ptr %pw, align 4
  store i32 %v0, ptr addrspace(1) %d, align 4
  %l1 = getelementptr inbounds i32, ptr %pw, i64 1
  %v1 = load i32, ptr %l1, align 4
  %o1 = getelementptr inbounds i32, ptr addrspace(1) %d, i64 1
  store i32 %v1, ptr addrspace(1) %o1, align 4
  %l2 = getelementptr inbounds i32, ptr %pw, i64 2
  %v2 = load i32, ptr %l2, align 4
  %o2 = getelementptr inbounds i32, ptr addrspace(1) %d, i64 2
  store i32 %v2, ptr addrspace(1) %o2, align 4
  %l3 = getelementptr inbounds i32, ptr %pw, i64 3
  %v3 = load i32, ptr %l3, align 4
  %o3 = getelementptr inbounds i32, ptr addrspace(1) %d, i64 3
  store i32 %v3, ptr addrspace(1) %o3, align 4
  call void @llvm.lifetime.end.p0(i64 260, ptr %pw)
  ret void
}

declare void @llvm.lifetime.start.p0(i64 immarg, ptr nocapture)
declare void @llvm.lifetime.end.p0(i64 immarg, ptr nocapture)

!IGCMetadata = !{!0}
!igc.functions = !{!500}
!0 = !{!"ModuleMD", !1, !3}
!1 = !{!"compOpt", !2}
!2 = !{!"UseScratchSpacePrivateMemory", i1 false}
!3 = !{!"FuncMD", !10, !11}
!10 = !{!"FuncMDMap[0]", ptr @markov}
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
!500 = !{ptr @markov, !408}
