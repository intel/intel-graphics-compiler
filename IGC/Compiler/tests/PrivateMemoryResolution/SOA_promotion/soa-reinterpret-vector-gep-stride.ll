;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; RUN: igc_opt --opaque-pointers --platformbmg --igc-private-mem-resolution -S %s | FileCheck %s

; The transposed index counts double lanes, so a GEP over <8 x i32> steps
; 32/8 = 4 lanes, not 8 vector elements.

; CHECK-LABEL: @k8(
; CHECK: [[J:%.*]] = trunc i64 %j to i32
; CHECK: [[J0:%.*]] = add i32 0, [[J]]
; CHECK: mul i32 [[J0]], 4
define spir_kernel void @k8(ptr addrspace(1) %out, i64 %j, i64 %k) {
entry:
  %a = alloca [64 x <2 x double>], align 16
  store double 6.000000e+00, ptr %a, align 8
  %a1 = getelementptr inbounds double, ptr %a, i64 2
  %v = getelementptr inbounds <8 x i32>, ptr %a1, i64 %j
  %p = getelementptr inbounds double, ptr %v, i64 %k
  %x = load double, ptr %p, align 8
  store double %x, ptr addrspace(1) %out, align 8
  ret void
}

!igc.functions = !{!0}
!0 = !{ptr @k8, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
