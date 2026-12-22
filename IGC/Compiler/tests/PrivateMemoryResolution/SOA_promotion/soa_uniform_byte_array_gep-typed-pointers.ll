;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
;
; UNSUPPORTED: llvm-17-plus
; RUN: igc_opt --typed-pointers --ocl --platformbmg --igc-private-mem-resolution -S %s | FileCheck %s
;
; A uniform alloca falls back to the legacy SoA transpose, whose handleGEPInst counts
; the innermost scalars of the GEP source type. For &P[2 * i + 1] in the form DPC++
; emits, getelementptr [4 x i8], %c, i64 %m, i64 4, that is the byte offset 4 * %m + 4,
; which the legacy helper would scale as a float index. With typed pointers the load
; goes through an i8* -> float* bitcast, so only the GEP itself can reject the layout.

target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "spir64-unknown-unknown"

%marray = type { [17 x float] }

; CHECK-LABEL: @test(
; CHECK:     [[C:%.*]] = bitcast %marray* %{{.*}} to [4 x i8]*
; CHECK:       [[A:%.*]] = getelementptr [4 x i8], [4 x i8]* [[C]], i64 %m
; CHECK:       [[B:%.*]] = getelementptr [4 x i8], [4 x i8]* [[C]], i64 %m, i64 4
; CHECK:       bitcast [4 x i8]* [[A]] to float*
; CHECK:       bitcast i8* [[B]] to float*
; CHECK:       ret void
define spir_kernel void @test(float addrspace(1)* %d, i64 %i, <8 x i32> %r0, <8 x i32> %payloadHeader, i8* %privateBase) {
entry:
  %P = alloca %marray, align 8, !uniform !7
  %c = bitcast %marray* %P to [4 x i8]*
  %m = shl nuw nsw i64 %i, 1
  %a = getelementptr [4 x i8], [4 x i8]* %c, i64 %m
  %b = getelementptr [4 x i8], [4 x i8]* %c, i64 %m, i64 4
  %af = bitcast [4 x i8]* %a to float*
  %bf = bitcast i8* %b to float*
  %la = load float, float* %af, align 8
  %lb = load float, float* %bf, align 4
  %sum = fadd float %la, %lb
  store float %sum, float addrspace(1)* %d, align 4
  ret void
}

!igc.functions = !{!0}
!0 = !{void (float addrspace(1)*, i64, <8 x i32>, <8 x i32>, i8*)* @test, !1}
!1 = !{!2, !3}
!2 = !{!"function_type", i32 0}
!3 = !{!"implicit_arg_desc", !4, !5, !6}
!4 = !{i32 0}
!5 = !{i32 1}
!6 = !{i32 13}
!7 = !{i1 true}
