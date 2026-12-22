;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; REQUIRES: regkeys, llvm-16-plus
;
; Check that a SoA-promoted alloca is passed to the callee as the uniform start of the SoA buffer (no lane offset),
; the callee rebuilds the lane's own base for per-lane accesses. Pointers into the buffer (by the kernel, and forwarded by
; a callee) are built from the uniform start as well, so the final callee adds the lane offset once.
;
; RUN: igc_opt --opaque-pointers --ocl --igc-private-mem-resolution --platformmtl \
; RUN:   --regkey EnablePrivMemNewSOATranspose=2 --regkey EnableSOAAcrossCalls=1 \
; RUN:   --regkey EnableSOAUniformArgs=1 -S %s | FileCheck %s
; RUN: igc_opt --opaque-pointers --ocl --igc-private-mem-resolution --platformbmg \
; RUN:   --regkey EnablePrivMemNewSOATranspose=2 --regkey EnableSOAAcrossCalls=1 \
; RUN:   --regkey EnableSOAUniformArgs=1 -S %s | FileCheck %s --check-prefix=SCRATCH
; RUN: igc_opt --opaque-pointers --ocl --platformmtl \
; RUN:   --regkey EnablePrivMemNewSOATranspose=2 --regkey EnableSOAAcrossCalls=1 \
; RUN:   --regkey EnableSOAUniformArgs=1 --regkey PrintToConsole=1 \
; RUN:   --igc-private-mem-resolution --igc-wi-analysis -print-wia-check -S -o /dev/null %s 2>&1 \
; RUN:   | FileCheck %s --check-prefix=WIA
; RUN: igc_opt --opaque-pointers --ocl --platformmtl \
; RUN:   --regkey EnablePrivMemNewSOATranspose=2 --regkey EnableSOAAcrossCalls=1 \
; RUN:   --regkey EnableSOAUniformArgs=0 --regkey PrintToConsole=1 \
; RUN:   --igc-private-mem-resolution --igc-wi-analysis -print-wia-check -S -o /dev/null %s 2>&1 \
; RUN:   | FileCheck %s --check-prefix=WIA-OFF

; The lane's base (per-thread offset + lane offset) is used for the kernel's own accesses; the
; second sum over the per-thread offset, without the lane term, is what the callee receives.
; CHECK-LABEL: define spir_kernel void @kernel(
; CHECK-NOT: = alloca
; CHECK: [[PT:%.*]] = mul i32 {{%.*}}, {{%.*}}, !perThreadOffset
; CHECK: [[LANEOFF32:%.*]] = mul i32 {{%.*}}, 4
; CHECK: add nuw nsw i32 [[PT]],
; CHECK: [[PRIVBASE:%.*]] = ptrtoint ptr %privateBase to i64
; CHECK: [[UNI32:%.*]] = add nuw nsw i32 [[PT]],
; CHECK: [[UNI64:%.*]] = zext i32 [[UNI32]] to i64
; CHECK: [[UBASE:%.*]] = add nuw nsw i64 [[PRIVBASE]], [[UNI64]]
; CHECK: [[UPTR:%.*]] = inttoptr i64 [[UBASE]] to ptr
; CHECK: call void @callee(ptr [[UPTR]], i32 %i)
; The pointer to chunk 8 is the uniform start + 8 * 4 * simdSize, without a lane term.
; CHECK: [[MIDOFF:%.*]] = mul i32 {{%.*}}, 32
; CHECK: [[MIDOFF64:%.*]] = zext i32 [[MIDOFF]] to i64
; CHECK: [[MIDINT:%.*]] = add nuw nsw i64 [[UBASE]], [[MIDOFF64]]
; CHECK: [[MID:%.*]] = inttoptr i64 [[MIDINT]] to ptr
; CHECK: call void @fwd(ptr [[MID]], i32 %i)

; CHECK-LABEL: define internal void @callee(
; CHECK: [[LANE:%.*]] = call i16 @llvm.genx.GenISA.simdLaneId()
; CHECK: [[BASE:%.*]] = ptrtoint ptr %q to i64
; CHECK: [[LANE64:%.*]] = zext i16 [[LANE]] to i64
; CHECK: [[LANEOFF:%.*]] = mul i64 [[LANE64]], 4
; CHECK: [[LANEBASE:%.*]] = add nuw nsw i64 [[BASE]], [[LANEOFF]]
; CHECK: add nuw nsw i64 [[LANEBASE]],
; CHECK: load float
; CHECK: store float

; The forwarded pointer (chunk 4) is built from the uniform argument, not the lane base.
; CHECK-LABEL: define internal void @fwd(
; CHECK: [[FBASE:%.*]] = ptrtoint ptr %p to i64
; CHECK: [[FOFF:%.*]] = mul i32 {{%.*}}, 16
; CHECK: [[FOFF64:%.*]] = zext i32 [[FOFF]] to i64
; CHECK: [[FQINT:%.*]] = add nuw nsw i64 [[FBASE]], [[FOFF64]]
; CHECK: [[FQ:%.*]] = inttoptr i64 [[FQINT]] to ptr
; CHECK: call void @deep(ptr [[FQ]])

; CHECK-LABEL: define internal void @deep(
; CHECK: [[DLANE:%.*]] = call i16 @llvm.genx.GenISA.simdLaneId()
; CHECK: [[DBASE:%.*]] = ptrtoint ptr %r to i64
; CHECK: [[DLANE64:%.*]] = zext i16 [[DLANE]] to i64
; CHECK: [[DLANEOFF:%.*]] = mul i64 [[DLANE64]], 4
; CHECK: [[DLANEBASE:%.*]] = add nuw nsw i64 [[DBASE]], [[DLANEOFF]]
; CHECK: add nuw nsw i64 [[DLANEBASE]],
; CHECK: load float

; Scratch-space private memory (32-bit private pointers): the first pointer materialized is the
; uniform buffer start (no lane term), and that is what the callee receives.
; SCRATCH-LABEL: define spir_kernel void @kernel(
; SCRATCH: [[LANEOFF:%.*]] = mul i32 {{%.*}}, 4
; SCRATCH: [[UPTR:%.*]] = inttoptr i32 [[UINT:%[^ ]+]] to ptr
; SCRATCH: call void @callee(ptr [[UPTR]], i32 %i)
; SCRATCH: [[SMIDOFF:%.*]] = mul i32 {{%.*}}, 32
; SCRATCH: [[SMIDINT:%.*]] = add nuw nsw i32 [[UINT]], [[SMIDOFF]]
; SCRATCH: [[SMID:%.*]] = inttoptr i32 [[SMIDINT]] to ptr
; SCRATCH: call void @fwd(ptr [[SMID]], i32 %i)

; The kernel's per-thread buffer start passed to the callee is uniform, and so is the callee arg.
; WIA-LABEL: define spir_kernel void @kernel(
; WIA: uniform_thread {{ *}}[[UP:%[^ ]+]] = inttoptr i64
; WIA: call void @callee(ptr [[UP]], i32 %i)
; WIA: Args:
; WIA-NEXT: uniform_thread ptr %q
; WIA-NEXT: random  i32 %k
; WIA: Args:
; WIA-NEXT: uniform_thread ptr %p
; WIA-NEXT: random  i32 %k
; WIA: Args:
; WIA-NEXT: uniform_thread ptr %r

; WIA-OFF: Args:
; WIA-OFF: Args:
; WIA-OFF-NEXT: random  ptr %q

define spir_kernel void @kernel(ptr addrspace(1) %d, <8 x i32> %r0, <8 x i32> %payloadHeader, <3 x i32> %enqueuedLocalSize, i16 %localIdX, i16 %localIdY, i16 %localIdZ, ptr %privateBase) {
  %a = alloca [64 x float], align 4
  %i = extractelement <8 x i32> %payloadHeader, i64 0
  %g3 = getelementptr inbounds float, ptr %a, i32 3
  %v3 = load float, ptr %g3, align 4
  %gi = getelementptr inbounds float, ptr %a, i32 %i
  %vi = load float, ptr %gi, align 4
  %s = fadd float %v3, %vi
  store float %s, ptr %g3, align 4
  call void @callee(ptr %a, i32 %i)
  %mid = getelementptr inbounds float, ptr %a, i32 8
  call void @fwd(ptr %mid, i32 %i)
  ret void
}

define internal void @callee(ptr %q, i32 %k) {
  %g5 = getelementptr inbounds float, ptr %q, i32 5
  %v5 = load float, ptr %g5, align 4
  %gk = getelementptr inbounds float, ptr %q, i32 %k
  %vk = load float, ptr %gk, align 4
  %s = fadd float %v5, %vk
  store float %s, ptr %g5, align 4
  ret void
}

define internal void @fwd(ptr %p, i32 %k) {
  %q = getelementptr inbounds float, ptr %p, i32 4
  call void @deep(ptr %q)
  ret void
}

define internal void @deep(ptr %r) {
  %g1 = getelementptr inbounds float, ptr %r, i32 1
  %v1 = load float, ptr %g1, align 4
  %v2 = fadd float %v1, 1.0
  store float %v2, ptr %r, align 4
  ret void
}

!IGCMetadata = !{!0}
!igc.functions = !{!500, !520, !530, !540}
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
!530 = !{ptr @fwd, !450}
!540 = !{ptr @deep, !450}
