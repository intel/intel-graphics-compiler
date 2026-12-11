;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; REQUIRES: regkeys, llvm-16-plus
; RUN: igc_opt --opaque-pointers --regkey EnableFP4Dpas=1 --regkey EnableBdpasScaleCoalescing=1 --igc-bdpas-scale-coalescing -platformCri -S < %s | FileCheck %s

; A branch on a thread-uniform or work-group-uniform value disables no lane of
; the HW thread, so a complete rectangle under it is coalesced as in
; straight-line code. A lane-dependent branch inside it still blocks the
; rewrite. %r0 is thread-uniform and %payloadHeader is work-group-uniform.

; A K loop under a guard on the work-group id held in r0.
; CHECK-LABEL: define spir_kernel void @thread_uniform_guard(
; CHECK: loop:
; CHECK: call <4 x i8> @llvm.genx.GenISA.byte.swizzle(i16 %a0.raw, i16 %a1.raw, <4 x i32> <i32 0, i32 2, i32 1, i32 3>)
; CHECK: call <4 x i8> @llvm.genx.GenISA.byte.swizzle(i16 %b0.raw, i16 %b1.raw, <4 x i32> <i32 0, i32 2, i32 1, i32 3>)
; CHECK: call <8 x float> @llvm.genx.GenISA.sub.group.bdpas.packed{{.*}}v4i8.v4i8{{.*}}i32 0, i32 0)
; CHECK: call <8 x float> @llvm.genx.GenISA.sub.group.bdpas.packed{{.*}}v4i8.v4i8{{.*}}i32 0, i32 16)
; CHECK: call <8 x float> @llvm.genx.GenISA.sub.group.bdpas.packed{{.*}}v4i8.v4i8{{.*}}i32 16, i32 0)
; CHECK: call <8 x float> @llvm.genx.GenISA.sub.group.bdpas.packed{{.*}}v4i8.v4i8{{.*}}i32 16, i32 16)
; CHECK-NOT: @llvm.genx.GenISA.sub.group.bdpas.v8f32
; CHECK: ret void
define spir_kernel void @thread_uniform_guard(<8 x i16> %a, <8 x i32> %b,
    ptr addrspace(1) %a0.ptr, ptr addrspace(1) %a1.ptr,
    ptr addrspace(1) %b0.ptr, ptr addrspace(1) %b1.ptr, i32 %n,
    <8 x i32> %r0, <8 x i32> %payloadHeader) !intel_reqd_sub_group_size !6 {
entry:
  %lane16 = call i16 @llvm.genx.GenISA.simdLaneId()
  %lane = zext i16 %lane16 to i64
  %a0.lane = getelementptr i16, ptr addrspace(1) %a0.ptr, i64 %lane
  %a1.lane = getelementptr i16, ptr addrspace(1) %a1.ptr, i64 %lane
  %b0.lane = getelementptr i16, ptr addrspace(1) %b0.ptr, i64 %lane
  %b1.lane = getelementptr i16, ptr addrspace(1) %b1.ptr, i64 %lane
  %group = extractelement <8 x i32> %r0, i32 1
  %guard = icmp ult i32 %group, 32
  br i1 %guard, label %loop, label %exit

loop:
  %k = phi i32 [ 0, %entry ], [ %k.next, %loop ]
  %a0.raw = load i16, ptr addrspace(1) %a0.lane, align 2
  %a1.raw = load i16, ptr addrspace(1) %a1.lane, align 2
  %b0.raw = load i16, ptr addrspace(1) %b0.lane, align 2
  %b1.raw = load i16, ptr addrspace(1) %b1.lane, align 2
  %a0 = bitcast i16 %a0.raw to <2 x i8>
  %a1 = bitcast i16 %a1.raw to <2 x i8>
  %b0 = bitcast i16 %b0.raw to <2 x i8>
  %b1 = bitcast i16 %b1.raw to <2 x i8>
  call <8 x float> @llvm.genx.GenISA.sub.group.bdpas.v8f32.v8f32.v8i16.v8i32.v2i8.v2i8(
      <8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> %b,
      <2 x i8> %a0, <2 x i8> %b0, i32 13, i32 13
  )
  call <8 x float> @llvm.genx.GenISA.sub.group.bdpas.v8f32.v8f32.v8i16.v8i32.v2i8.v2i8(
      <8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> %b,
      <2 x i8> %a0, <2 x i8> %b1, i32 13, i32 13
  )
  call <8 x float> @llvm.genx.GenISA.sub.group.bdpas.v8f32.v8f32.v8i16.v8i32.v2i8.v2i8(
      <8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> %b,
      <2 x i8> %a1, <2 x i8> %b0, i32 13, i32 13
  )
  call <8 x float> @llvm.genx.GenISA.sub.group.bdpas.v8f32.v8f32.v8i16.v8i32.v2i8.v2i8(
      <8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> %b,
      <2 x i8> %a1, <2 x i8> %b1, i32 13, i32 13
  )
  %k.next = add i32 %k, 1
  %more = icmp ult i32 %k.next, %n
  br i1 %more, label %loop, label %exit

exit:
  ret void
}

; CHECK-LABEL: define spir_kernel void @workgroup_uniform_guard(
; CHECK: then:
; CHECK: call <4 x i8> @llvm.genx.GenISA.byte.swizzle(i16 %a0.raw, i16 %a1.raw, <4 x i32> <i32 0, i32 2, i32 1, i32 3>)
; CHECK: call <4 x i8> @llvm.genx.GenISA.byte.swizzle(i16 %b0.raw, i16 %b1.raw, <4 x i32> <i32 0, i32 2, i32 1, i32 3>)
; CHECK: call <8 x float> @llvm.genx.GenISA.sub.group.bdpas.packed{{.*}}v4i8.v4i8{{.*}}i32 0, i32 0)
; CHECK: call <8 x float> @llvm.genx.GenISA.sub.group.bdpas.packed{{.*}}v4i8.v4i8{{.*}}i32 0, i32 16)
; CHECK: call <8 x float> @llvm.genx.GenISA.sub.group.bdpas.packed{{.*}}v4i8.v4i8{{.*}}i32 16, i32 0)
; CHECK: call <8 x float> @llvm.genx.GenISA.sub.group.bdpas.packed{{.*}}v4i8.v4i8{{.*}}i32 16, i32 16)
; CHECK-NOT: @llvm.genx.GenISA.sub.group.bdpas.v8f32
; CHECK: ret void
define spir_kernel void @workgroup_uniform_guard(<8 x i16> %a, <8 x i32> %b,
    ptr addrspace(1) %a0.ptr, ptr addrspace(1) %a1.ptr,
    ptr addrspace(1) %b0.ptr, ptr addrspace(1) %b1.ptr, i32 %n,
    <8 x i32> %r0, <8 x i32> %payloadHeader) !intel_reqd_sub_group_size !6 {
entry:
  %lane16 = call i16 @llvm.genx.GenISA.simdLaneId()
  %lane = zext i16 %lane16 to i64
  %a0.lane = getelementptr i16, ptr addrspace(1) %a0.ptr, i64 %lane
  %a1.lane = getelementptr i16, ptr addrspace(1) %a1.ptr, i64 %lane
  %b0.lane = getelementptr i16, ptr addrspace(1) %b0.ptr, i64 %lane
  %b1.lane = getelementptr i16, ptr addrspace(1) %b1.ptr, i64 %lane
  %offset = extractelement <8 x i32> %payloadHeader, i32 0
  %guard = icmp ult i32 %offset, 32
  br i1 %guard, label %then, label %exit

then:
  %a0.raw = load i16, ptr addrspace(1) %a0.lane, align 2
  %a1.raw = load i16, ptr addrspace(1) %a1.lane, align 2
  %b0.raw = load i16, ptr addrspace(1) %b0.lane, align 2
  %b1.raw = load i16, ptr addrspace(1) %b1.lane, align 2
  %a0 = bitcast i16 %a0.raw to <2 x i8>
  %a1 = bitcast i16 %a1.raw to <2 x i8>
  %b0 = bitcast i16 %b0.raw to <2 x i8>
  %b1 = bitcast i16 %b1.raw to <2 x i8>
  call <8 x float> @llvm.genx.GenISA.sub.group.bdpas.v8f32.v8f32.v8i16.v8i32.v2i8.v2i8(
      <8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> %b,
      <2 x i8> %a0, <2 x i8> %b0, i32 13, i32 13
  )
  call <8 x float> @llvm.genx.GenISA.sub.group.bdpas.v8f32.v8f32.v8i16.v8i32.v2i8.v2i8(
      <8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> %b,
      <2 x i8> %a0, <2 x i8> %b1, i32 13, i32 13
  )
  call <8 x float> @llvm.genx.GenISA.sub.group.bdpas.v8f32.v8f32.v8i16.v8i32.v2i8.v2i8(
      <8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> %b,
      <2 x i8> %a1, <2 x i8> %b0, i32 13, i32 13
  )
  call <8 x float> @llvm.genx.GenISA.sub.group.bdpas.v8f32.v8f32.v8i16.v8i32.v2i8.v2i8(
      <8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> %b,
      <2 x i8> %a1, <2 x i8> %b1, i32 13, i32 13
  )
  br label %exit

exit:
  ret void
}

; CHECK-LABEL: define spir_kernel void @lane_branch_under_thread_uniform_guard(
; CHECK-NOT: {{bdpas.packed|byte.swizzle}}
; CHECK-COUNT-4: call <8 x float> @llvm.genx.GenISA.sub.group.bdpas.v8f32{{.*}}i32 13, i32 13
; CHECK-NOT: {{bdpas.packed|byte.swizzle}}
; CHECK: ret void
define spir_kernel void @lane_branch_under_thread_uniform_guard(<8 x i16> %a, <8 x i32> %b,
    ptr addrspace(1) %a0.ptr, ptr addrspace(1) %a1.ptr,
    ptr addrspace(1) %b0.ptr, ptr addrspace(1) %b1.ptr, i32 %n,
    <8 x i32> %r0, <8 x i32> %payloadHeader) !intel_reqd_sub_group_size !6 {
entry:
  %lane16 = call i16 @llvm.genx.GenISA.simdLaneId()
  %lane = zext i16 %lane16 to i64
  %a0.lane = getelementptr i16, ptr addrspace(1) %a0.ptr, i64 %lane
  %a1.lane = getelementptr i16, ptr addrspace(1) %a1.ptr, i64 %lane
  %b0.lane = getelementptr i16, ptr addrspace(1) %b0.ptr, i64 %lane
  %b1.lane = getelementptr i16, ptr addrspace(1) %b1.ptr, i64 %lane
  %group = extractelement <8 x i32> %r0, i32 1
  %guard = icmp ult i32 %group, 32
  br i1 %guard, label %guarded, label %exit

guarded:
  %low.lanes = icmp ult i16 %lane16, 8
  br i1 %low.lanes, label %then, label %exit

then:
  %a0.raw = load i16, ptr addrspace(1) %a0.lane, align 2
  %a1.raw = load i16, ptr addrspace(1) %a1.lane, align 2
  %b0.raw = load i16, ptr addrspace(1) %b0.lane, align 2
  %b1.raw = load i16, ptr addrspace(1) %b1.lane, align 2
  %a0 = bitcast i16 %a0.raw to <2 x i8>
  %a1 = bitcast i16 %a1.raw to <2 x i8>
  %b0 = bitcast i16 %b0.raw to <2 x i8>
  %b1 = bitcast i16 %b1.raw to <2 x i8>
  call <8 x float> @llvm.genx.GenISA.sub.group.bdpas.v8f32.v8f32.v8i16.v8i32.v2i8.v2i8(
      <8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> %b,
      <2 x i8> %a0, <2 x i8> %b0, i32 13, i32 13
  )
  call <8 x float> @llvm.genx.GenISA.sub.group.bdpas.v8f32.v8f32.v8i16.v8i32.v2i8.v2i8(
      <8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> %b,
      <2 x i8> %a0, <2 x i8> %b1, i32 13, i32 13
  )
  call <8 x float> @llvm.genx.GenISA.sub.group.bdpas.v8f32.v8f32.v8i16.v8i32.v2i8.v2i8(
      <8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> %b,
      <2 x i8> %a1, <2 x i8> %b0, i32 13, i32 13
  )
  call <8 x float> @llvm.genx.GenISA.sub.group.bdpas.v8f32.v8f32.v8i16.v8i32.v2i8.v2i8(
      <8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> %b,
      <2 x i8> %a1, <2 x i8> %b1, i32 13, i32 13
  )
  br label %exit

exit:
  ret void
}

declare <8 x float> @llvm.genx.GenISA.sub.group.bdpas.v8f32.v8f32.v8i16.v8i32.v2i8.v2i8(
    <8 x float>, <8 x i16>, <8 x i32>,
    <2 x i8>, <2 x i8>, i32, i32
)
declare i16 @llvm.genx.GenISA.simdLaneId()

!igc.functions = !{!0, !3, !4}
!0 = !{ptr @thread_uniform_guard, !1}
!1 = !{!2, !5}
!2 = !{!"function_type", i32 0}
!3 = !{ptr @workgroup_uniform_guard, !1}
!4 = !{ptr @lane_branch_under_thread_uniform_guard, !1}
!5 = !{!"sub_group_size", i32 16}
!6 = !{i32 16}
!7 = !{!"requiredSubGroupSize", i32 16}
!8 = !{!"implicitArgInfoList", !9, !11}
!9 = !{!"implicitArgInfoListVec[0]", !10}
!10 = !{!"argId", i32 0}
!11 = !{!"implicitArgInfoListVec[1]", !12}
!12 = !{!"argId", i32 1}
!13 = !{!"FuncMDMap[0]", ptr @thread_uniform_guard}
!14 = !{!"FuncMDValue[0]", !7, !8}
!15 = !{!"FuncMDMap[1]", ptr @workgroup_uniform_guard}
!16 = !{!"FuncMDValue[1]", !7, !8}
!17 = !{!"FuncMDMap[2]", ptr @lane_branch_under_thread_uniform_guard}
!18 = !{!"FuncMDValue[2]", !7, !8}
!19 = !{!"FuncMD", !13, !14, !15, !16, !17, !18}
!20 = !{!"ModuleMD", !19}
!IGCMetadata = !{!20}
