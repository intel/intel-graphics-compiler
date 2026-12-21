;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
; REQUIRES: regkeys, llvm-16-plus
; RUN: igc_opt -S --opaque-pointers --platformbmg --igc-vectorizer --verify --regkey=VectorizerAllowWAVECLUSTERED=1 --regkey=VectorizerAllowWAVECLUSTEREDJoint=1 < %s | FileCheck %s
; RUN: igc_opt -S --opaque-pointers --platformbmg --igc-vectorizer --verify --regkey=VectorizerAllowWAVECLUSTERED=1 --regkey=VectorizerAllowWAVECLUSTEREDJoint=0 < %s | FileCheck %s

; CHECK-LABEL: define void @two_masks(
; CHECK-NOT:   vectorized
; CHECK:       %before = call float @llvm.genx.GenISA.WaveClustered.f32(float %p,
; CHECK-NEXT:  %updated = call i1 @llvm.genx.GenISA.UpdateDiscardMask(
; CHECK-NEXT:  %after = call float @llvm.genx.GenISA.WaveClustered.f32(float %q,
; CHECK-NOT:   vectorized
; CHECK-LABEL: define void @hoist_past_discard(
; CHECK-NOT:   vectorized
; CHECK-LABEL: bb:
; CHECK-NEXT:  %updated = call i1 @llvm.genx.GenISA.UpdateDiscardMask(
; CHECK-NEXT:  %a = call float @llvm.genx.GenISA.WaveClustered.f32(float %p,
; CHECK-NEXT:  %b = call float @llvm.genx.GenISA.WaveClustered.f32(float %q,
; CHECK-NOT:   vectorized

declare i1 @llvm.genx.GenISA.InitDiscardMask()
declare i1 @llvm.genx.GenISA.UpdateDiscardMask(i1, i1)
declare float @llvm.genx.GenISA.WaveClustered.f32(float, i8, i32, i32) convergent
declare i16 @llvm.genx.GenISA.simdLaneId()

define void @two_masks(ptr addrspace(1) %base) {
  %mask = call i1 @llvm.genx.GenISA.InitDiscardMask()
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %drop = icmp eq i16 %lane, 1
  %ptr = getelementptr <2 x float>, ptr addrspace(1) %base, i16 %lane
  %vec = load <2 x float>, ptr addrspace(1) %ptr, align 8
  %lo = extractelement <2 x float> %vec, i32 0
  %hi = extractelement <2 x float> %vec, i32 1
  %p = fmul float %lo, %lo
  %q = fmul float %hi, %hi
  %before = call float @llvm.genx.GenISA.WaveClustered.f32(float %p, i8 9, i32 4, i32 2)
  %updated = call i1 @llvm.genx.GenISA.UpdateDiscardMask(i1 %mask, i1 %drop)
  %after = call float @llvm.genx.GenISA.WaveClustered.f32(float %q, i8 9, i32 4, i32 2)
  %r0 = insertelement <2 x float> poison, float %before, i32 0
  %r1 = insertelement <2 x float> %r0, float %after, i32 1
  store <2 x float> %r1, ptr addrspace(1) %ptr, align 8
  ret void
}

define void @hoist_past_discard(ptr addrspace(1) %base) {
entry:
  %mask = call i1 @llvm.genx.GenISA.InitDiscardMask()
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %drop = icmp eq i16 %lane, 1
  %ptr = getelementptr <2 x float>, ptr addrspace(1) %base, i16 %lane
  %vec = load <2 x float>, ptr addrspace(1) %ptr, align 8
  %lo = extractelement <2 x float> %vec, i32 0
  %hi = extractelement <2 x float> %vec, i32 1
  %p = fmul float %lo, %lo
  %q = fmul float %hi, %hi
  br label %bb

bb:
  %updated = call i1 @llvm.genx.GenISA.UpdateDiscardMask(i1 %mask, i1 %drop)
  %a = call float @llvm.genx.GenISA.WaveClustered.f32(float %p, i8 9, i32 4, i32 2)
  %b = call float @llvm.genx.GenISA.WaveClustered.f32(float %q, i8 9, i32 4, i32 2)
  %r0 = insertelement <2 x float> poison, float %a, i32 0
  %r1 = insertelement <2 x float> %r0, float %b, i32 1
  store <2 x float> %r1, ptr addrspace(1) %ptr, align 8
  ret void
}

!igc.functions = !{!0, !8}
!0 = !{ptr @two_masks, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
!3 = !{!"requiredSubGroupSize", i32 16}
!4 = !{!"FuncMDMap[0]", ptr @two_masks}
!5 = !{!"FuncMDValue[0]", !3}
!6 = !{!"FuncMD", !4, !5, !9, !10}
!7 = !{!"ModuleMD", !6}
!8 = !{ptr @hoist_past_discard, !1}
!9 = !{!"FuncMDMap[1]", ptr @hoist_past_discard}
!10 = !{!"FuncMDValue[1]", !3}
!IGCMetadata = !{!7}