;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
; REQUIRES: regkeys, llvm-16-plus
;
; Check that a function argument merged with a local alloca no longer blocks SoA promotion across calls.
;
; RUN: igc_opt --opaque-pointers --ocl --platformpvc --igc-split-selects-of-alloca-pointers \
; RUN:   --igc-private-mem-resolution --regkey EnableSelectOfAllocaPtrSplit=1 \
; RUN:   --regkey DisablePredicatedLoadForAllocaPtrSelectSplit=1 --regkey EnablePrivMemNewSOATranspose=2 \
; RUN:   --regkey EnableSOAAcrossCalls=1 --regkey EnableSOAUniformArgs=0 -S %s | FileCheck %s

; The kernel alloca is passed as the lane's SoA chunk address (lane stride 4, not 512).
; CHECK-LABEL: define spir_kernel void @kernel(
; CHECK-NOT:     = alloca
; CHECK:         [[LANE:%.*]] = zext i16 {{%.*}} to i32
; CHECK:         mul i32 [[LANE]], 4
; CHECK-NOT:     mul i32 [[LANE]], 512
; CHECK:         call void @setup(ptr {{%.*}}, i1 %c, i32 %n, ptr addrspace(1) %out)

; CHECK-LABEL: define internal void @setup(
; CHECK-NOT:     = alloca
; CHECK:         [[SIMD:%.*]] = call i32 @llvm.genx.GenISA.simdSize()
; CHECK:         [[BASE:%.*]] = ptrtoint ptr %sd to i64
; CHECK:         [[FBLANE:%.*]] = zext i16 {{%.*}} to i32
; CHECK:       merge:
; CHECK:         %p.isfallback = phi i1 [ true, %use.fallback ], [ false, %alloc ]
; CHECK:         mul i32 [[FBLANE]], 4
; CHECK:         br i1 %p.isfallback,
; CHECK:         call float @helper(ptr addrspace(4)
; CHECK:         mul i32 [[SIMD]],
; CHECK:         add nuw nsw i64 [[BASE]],
; CHECK:         call float @helper(ptr addrspace(4)
; CHECK-NOT:     phi ptr
; CHECK:         ret void

; CHECK-LABEL: define internal float @helper(
; CHECK:         call i32 @llvm.genx.GenISA.simdSize()
; CHECK:         ptrtoint ptr addrspace(4) %p to i64

define spir_kernel void @kernel(ptr addrspace(1) %out, <8 x i32> %r0, <8 x i32> %payloadHeader, <3 x i32> %enqueuedLocalSize, i16 %localIdX, i16 %localIdY, i16 %localIdZ, ptr %privateBase) {
  %sd = alloca [128 x float], align 4
  %n = extractelement <8 x i32> %payloadHeader, i64 0
  %c = icmp ne i32 %n, 0
  call void @setup(ptr %sd, i1 %c, i32 %n, ptr addrspace(1) %out)
  ret void
}

define internal void @setup(ptr %sd, i1 %c, i32 %n, ptr addrspace(1) %out) {
entry:
  %fallback = alloca [64 x float], align 4
  br i1 %c, label %use.fallback, label %alloc

alloc:
  %closures = getelementptr inbounds i8, ptr %sd, i64 64
  %idx = zext i32 %n to i64
  %slot = getelementptr inbounds float, ptr %closures, i64 %idx
  store float 0.000000e+00, ptr %slot, align 4
  br label %merge

use.fallback:
  br label %merge

merge:
  %p = phi ptr [ %slot, %alloc ], [ %fallback, %use.fallback ]
  %f1 = getelementptr inbounds i8, ptr %p, i64 4
  store float 1.000000e+00, ptr %f1, align 4
  %v = load float, ptr %f1, align 4
  %gp = addrspacecast ptr %p to ptr addrspace(4)
  %r = call float @helper(ptr addrspace(4) %gp)
  %is.fallback = icmp eq ptr %p, %fallback
  %sum = fadd float %v, %r
  %res = select i1 %is.fallback, float 0.000000e+00, float %sum
  store float %res, ptr addrspace(1) %out, align 4
  ret void
}

define internal float @helper(ptr addrspace(4) %p) {
  %v = load float, ptr addrspace(4) %p, align 4
  ret float %v
}

!IGCMetadata = !{!0}
!igc.functions = !{!500, !520, !521}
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
!520 = !{ptr @setup, !450}
!521 = !{ptr @helper, !450}
