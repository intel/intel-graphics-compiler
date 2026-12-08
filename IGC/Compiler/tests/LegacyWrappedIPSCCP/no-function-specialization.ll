;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; REQUIRES: llvm-17-plus
; RUN: igc_opt --opaque-pointers -ipsccp-legacy-wrapped -force-specialization -S < %s | FileCheck %s

; Wrapped IPSCCP must not specialize functions. A clone has no FunctionsInfo
; metadata, so IGC emits no code for it while calls to it remain.

@zero = internal constant double 0.000000e+00

; CHECK-LABEL: define spir_kernel void @kernel(
; CHECK: call spir_func double @work(ptr %x, ptr @zero)
; CHECK: call spir_func double @work(ptr %x, ptr %z)
; CHECK-NOT: define {{.*}} @work.
define spir_kernel void @kernel(ptr %x, ptr %z, ptr %out) {
  %a = call spir_func double @work(ptr %x, ptr @zero)
  %b = call spir_func double @work(ptr %x, ptr %z)
  %sum = fadd double %a, %b
  store double %sum, ptr %out
  ret void
}

define internal spir_func double @work(ptr %x, ptr %z) noinline {
  %xv = load double, ptr %x
  %zv = load double, ptr %z
  %zz = fmul double %zv, %zv
  %c = fcmp oeq double %zz, 0.000000e+00
  br i1 %c, label %fast, label %slow

fast:
  ret double %xv

slow:
  %d = fdiv double %xv, %zz
  %e = fadd double %d, %zv
  ret double %e
}
