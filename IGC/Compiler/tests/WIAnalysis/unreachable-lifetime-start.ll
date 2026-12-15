;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; REQUIRES: regkeys
; RUN: igc_opt --opaque-pointers -igc-wi-analysis -print-wia-check --regkey=PrintToConsole=1 -disable-output < %s 2>&1 \
; RUN:   | FileCheck %s

; Some passes (e.g. JumpThreading) may leave unreachable basic blocks,
; which are supposed to be later removed by SimplifyCFG.
; This test ensures that WIAnalysis correctly handles lifetime.start markers in unreachable blocks.

; CHECK-LABEL: define spir_kernel void @test
; CHECK: uniform_thread %a = alloca [4 x float]
; CHECK: ret void
define spir_kernel void @test(ptr addrspace(1) %out) {
entry:
  %a = alloca [4 x float], align 4
  br label %body

body:
  call void @llvm.lifetime.start.p0(i64 16, ptr %a)
  store float 1.000000e+00, ptr %a, align 4
  %v = load float, ptr %a, align 4
  store float %v, ptr addrspace(1) %out, align 4
  call void @llvm.lifetime.end.p0(i64 16, ptr %a)
  ret void

dead.loop:                                        ; preds = %dead.loop
  call void @llvm.lifetime.start.p0(i64 16, ptr %a)
  store float 2.000000e+00, ptr %a, align 4
  call void @llvm.lifetime.end.p0(i64 16, ptr %a)
  br label %dead.loop
}

declare void @llvm.lifetime.start.p0(i64 immarg, ptr nocapture)
declare void @llvm.lifetime.end.p0(i64 immarg, ptr nocapture)

!igc.functions = !{!0}
!0 = !{ptr @test, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
