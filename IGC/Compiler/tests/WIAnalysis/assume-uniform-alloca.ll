;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; REQUIRES: regkeys
; RUN: igc_opt --opaque-pointers -annotate_uniform_allocas -print-wia-check --regkey=PrintToConsole=1 -S -o %t < %s 2>&1 \
; RUN:   | FileCheck %s --check-prefixes=CHECK,BEFORE
; RUN: igc_opt --opaque-pointers -igc-wi-analysis -print-wia-check --regkey=PrintToConsole=1 -disable-output < %t 2>&1 \
; RUN:   | FileCheck %s --check-prefixes=CHECK,AFTER

; WIAnalysis cannot track either alloca through the call to observe. Only %assumed
; has an explicit uniformity assumption, which must survive removal of the intrinsic.
; The !uniform on %previously_uniform records an earlier analysis result.
define spir_kernel void @test() {
; CHECK-LABEL: define spir_kernel void @test()
; CHECK: uniform_thread %assumed = alloca i32
; AFTER-SAME: !UseAssumeUniform
; CHECK: random %previously_uniform = alloca i32
; BEFORE: call void @llvm.genx.GenISA.assume.uniform.p0(
; AFTER-NOT: call void @llvm.genx.GenISA.assume.uniform.p0(
; CHECK: ret void
  %assumed = alloca i32
  %previously_uniform = alloca i32, !uniform !0
  store i32 7, ptr %assumed
  store i32 7, ptr %previously_uniform
  call void @llvm.genx.GenISA.assume.uniform.p0(ptr %assumed)
  call void @observe(ptr %assumed, ptr %previously_uniform)
  ret void
}

declare void @llvm.genx.GenISA.assume.uniform.p0(ptr)
declare void @observe(ptr nocapture, ptr nocapture) readonly

!igc.functions = !{!1}
!0 = !{i1 true}
!1 = !{ptr @test, !2}
!2 = !{!3}
!3 = !{!"function_type", i32 0}
