;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; REQUIRES: regkeys, llvm-16-plus
;
; Check that a callee argument that may receive a pointer with a dynamic (possibly different per lane)
; offset keeps the lane's own address at all of its call sites. An alloca passed only with constant offsets
; still uses the uniform start of its buffer.
;
; RUN: igc_opt --opaque-pointers --ocl --igc-private-mem-resolution --platformmtl \
; RUN:   --regkey EnablePrivMemNewSOATranspose=2 --regkey EnableSOAAcrossCalls=1 \
; RUN:   --regkey EnableSOAUniformArgs=1 -S %s | FileCheck %s
; RUN: igc_opt --opaque-pointers --ocl --platformmtl \
; RUN:   --regkey EnablePrivMemNewSOATranspose=2 --regkey EnableSOAAcrossCalls=1 \
; RUN:   --regkey EnableSOAUniformArgs=1 --regkey PrintToConsole=1 \
; RUN:   --igc-private-mem-resolution --igc-wi-analysis -print-wia-check -S -o /dev/null %s 2>&1 \
; RUN:   | FileCheck %s --check-prefix=WIA

; %b reaches @dyn with a per-lane offset: both calls pass lane addresses (lane stride 4).
; %a reaches @callee unchanged: it is passed as the uniform buffer start.
; CHECK-LABEL: define spir_kernel void @kernel(
; CHECK-NOT: = alloca
; CHECK: [[PT:%.*]] = mul i32 {{%.*}}, {{%.*}}, !perThreadOffset
; CHECK: [[PRIVBASE:%.*]] = ptrtoint ptr %privateBase to i64
; CHECK: [[UNI32:%.*]] = add nuw nsw i32 [[PT]], {{%[^ ]+$}}
; CHECK: [[UNI64:%.*]] = zext i32 [[UNI32]] to i64
; CHECK: [[UBASE:%.*]] = add nuw nsw i64 [[PRIVBASE]], [[UNI64]]
; CHECK: [[UPTR:%.*]] = inttoptr i64 [[UBASE]] to ptr
; CHECK: call void @callee(ptr [[UPTR]])
; CHECK: [[BLANE:%.*]] = mul i32 {{%.*}}, 4
; CHECK: [[BOFF:%.*]] = add i32 {{%.*}}, [[BLANE]]
; CHECK: [[BTOT:%.*]] = add nuw nsw i32 [[PT]], [[BOFF]]
; CHECK: [[BTOT64:%.*]] = zext i32 [[BTOT]] to i64
; CHECK: [[BBASE:%.*]] = add nuw nsw i64 {{%.*}}, [[BTOT64]]
; CHECK: [[BPTR:%.*]] = inttoptr i64 [[BBASE]] to ptr
; CHECK: call void @dyn(ptr [[BPTR]])
; CHECK: [[BDYNINT:%.*]] = add nuw nsw i64 [[BBASE]], {{%.*}}
; CHECK: [[BDYN:%.*]] = inttoptr i64 [[BDYNINT]] to ptr
; CHECK: call void @dyn(ptr [[BDYN]])

; @dyn gets lane addresses: no lane offset is added in the callee.
; CHECK-LABEL: define internal void @dyn(
; CHECK-NOT: simdLaneId
; CHECK: ret void

; WIA-LABEL: define spir_kernel void @kernel(
; WIA: Args:
; WIA-NEXT: uniform_thread ptr %q
; WIA: Args:
; WIA-NEXT: random  ptr %p

define spir_kernel void @kernel(ptr addrspace(1) %d, <8 x i32> %r0, <8 x i32> %payloadHeader, <3 x i32> %enqueuedLocalSize, i16 %localIdX, i16 %localIdY, i16 %localIdZ, ptr %privateBase) {
  %a = alloca [64 x float], align 4
  %b = alloca [64 x float], align 4
  %lid = zext i16 %localIdX to i32
  %j = and i32 %lid, 15
  call void @callee(ptr %a)
  call void @dyn(ptr %b)
  %bj = getelementptr inbounds [64 x float], ptr %b, i32 0, i32 %j
  call void @dyn(ptr %bj)
  ret void
}

define internal void @callee(ptr %q) {
  %g5 = getelementptr inbounds float, ptr %q, i32 5
  %v5 = load float, ptr %g5, align 4
  %v6 = fadd float %v5, 1.0
  store float %v6, ptr %q, align 4
  ret void
}

define internal void @dyn(ptr %p) {
  %g1 = getelementptr inbounds float, ptr %p, i32 1
  %v1 = load float, ptr %g1, align 4
  %v2 = fadd float %v1, 1.0
  store float %v2, ptr %p, align 4
  ret void
}

!IGCMetadata = !{!0}
!igc.functions = !{!500, !520, !530}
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
!530 = !{ptr @dyn, !450}
