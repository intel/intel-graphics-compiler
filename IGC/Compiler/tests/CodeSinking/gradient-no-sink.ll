;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; REQUIRES: regkeys, shader-types
; RUN: igc_opt --opaque-pointers -inputcs -igc-code-sinking --regkey CodeSinkingMinSize=0 -S %s | FileCheck %s --check-prefixes=CHECK,CS
; RUN: igc_opt --opaque-pointers -inputps -igc-code-sinking --regkey CodeSinkingMinSize=0 -S %s | FileCheck %s --check-prefixes=CHECK,PS

; Gradients read their operand from the other lanes of the 2x2 quad. In a compute
; shader, sunk below a thread-divergent branch, they read neighbours that never
; computed the operand, so they stay put. A pixel shader computes gradient operands
; for the whole quad (NoMask), so there they still sink. Below a uniform branch all
; lanes or none arrive, so they sink in both. A math intrinsic still sinks below a
; divergent branch.

declare float @llvm.genx.GenISA.GradientX.f32(float)
declare float @llvm.genx.GenISA.GradientY.f32(float)
declare float @llvm.genx.GenISA.GradientXfine.f32(float)
declare float @llvm.genx.GenISA.GradientYfine.f32(float)
declare float @llvm.sqrt.f32(float)
declare i16 @llvm.genx.GenISA.simdLaneId()

; CHECK-LABEL: @gradients_stay_divergent(
; CHECK:       entry:
; CS:            [[M:%.*]] = fmul float %x, 3.000000e+00
; CS:            call float @llvm.genx.GenISA.GradientX.f32(float [[M]])
; CS:            call float @llvm.genx.GenISA.GradientY.f32(float [[M]])
; CS:            call float @llvm.genx.GenISA.GradientXfine.f32(float [[M]])
; CS:            call float @llvm.genx.GenISA.GradientYfine.f32(float [[M]])
; PS-NOT:        @llvm.genx.GenISA.Gradient
; CHECK:         br i1 %c, label %then, label %end
; CHECK:       then:
; CS-NOT:        @llvm.genx.GenISA.Gradient
; PS-DAG:        call float @llvm.genx.GenISA.GradientX.f32(
; PS-DAG:        call float @llvm.genx.GenISA.GradientY.f32(
; PS-DAG:        call float @llvm.genx.GenISA.GradientXfine.f32(
; PS-DAG:        call float @llvm.genx.GenISA.GradientYfine.f32(
; CHECK:         br label %end
define void @gradients_stay_divergent(float %x, ptr addrspace(1) %out) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %c = icmp eq i16 %lane, 3
  %m = fmul float %x, 3.0
  %gx = call float @llvm.genx.GenISA.GradientX.f32(float %m)
  %gy = call float @llvm.genx.GenISA.GradientY.f32(float %m)
  %gxf = call float @llvm.genx.GenISA.GradientXfine.f32(float %m)
  %gyf = call float @llvm.genx.GenISA.GradientYfine.f32(float %m)
  br i1 %c, label %then, label %end

then:
  %s0 = fadd float %gx, %gy
  %s1 = fadd float %s0, %gxf
  %s2 = fadd float %s1, %gyf
  store float %s2, ptr addrspace(1) %out
  br label %end

end:
  ret void
}

; CHECK-LABEL: @gradients_sink_uniform(
; CHECK:       entry:
; CHECK-NOT:     @llvm.genx.GenISA.Gradient
; CHECK:         br i1 %c, label %then, label %end
; CHECK:       then:
; CHECK-DAG:     call float @llvm.genx.GenISA.GradientX.f32(
; CHECK-DAG:     call float @llvm.genx.GenISA.GradientY.f32(
; CHECK-DAG:     call float @llvm.genx.GenISA.GradientXfine.f32(
; CHECK-DAG:     call float @llvm.genx.GenISA.GradientYfine.f32(
; CHECK:         br label %end
define void @gradients_sink_uniform(float %x, i1 %c, ptr addrspace(1) %out) {
entry:
  %m = fmul float %x, 3.0
  %gx = call float @llvm.genx.GenISA.GradientX.f32(float %m)
  %gy = call float @llvm.genx.GenISA.GradientY.f32(float %m)
  %gxf = call float @llvm.genx.GenISA.GradientXfine.f32(float %m)
  %gyf = call float @llvm.genx.GenISA.GradientYfine.f32(float %m)
  br i1 %c, label %then, label %end

then:
  %s0 = fadd float %gx, %gy
  %s1 = fadd float %s0, %gxf
  %s2 = fadd float %s1, %gyf
  store float %s2, ptr addrspace(1) %out
  br label %end

end:
  ret void
}

; CHECK-LABEL: @math_still_sinks(
; CHECK:       entry:
; CHECK-NOT:     @llvm.sqrt.f32
; CHECK:         br i1 %c, label %then, label %end
; CHECK:       then:
; CHECK-NEXT:    call float @llvm.sqrt.f32(float %x)
define void @math_still_sinks(float %x, ptr addrspace(1) %out) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %c = icmp eq i16 %lane, 3
  %q = call float @llvm.sqrt.f32(float %x)
  br i1 %c, label %then, label %end

then:
  %a = fadd float %q, 1.0
  store float %a, ptr addrspace(1) %out
  br label %end

end:
  ret void
}

!igc.functions = !{!0, !3, !4}
!0 = !{ptr @gradients_stay_divergent, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
!3 = !{ptr @gradients_sink_uniform, !1}
!4 = !{ptr @math_still_sinks, !1}
