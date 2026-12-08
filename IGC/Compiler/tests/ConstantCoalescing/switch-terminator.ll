;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
; RUN: igc_opt --opaque-pointers -platformbmg -igc-constant-coalescing -S %s | FileCheck %s

; Check that a switch on an element of a uniform vector load stays at the end
; of its block when the element is moved next to the load.

; CHECK-LABEL: @test(
; CHECK:       %e = extractelement <4 x i32> %v, i32 1
; CHECK:       store i32 %f
; CHECK-NEXT:  switch i32 %e

define spir_kernel void @test(ptr addrspace(1) %in, ptr addrspace(1) %out) {
entry:
  %v = load <4 x i32>, ptr addrspace(1) %in, align 16
  %e = extractelement <4 x i32> %v, i32 1
  %f = extractelement <4 x i32> %v, i32 2
  store i32 %f, ptr addrspace(1) %out, align 4
  switch i32 %e, label %exit [
    i32 0, label %a
    i32 1, label %b
  ]

a:
  store i32 1, ptr addrspace(1) %out, align 4
  br label %exit

b:
  store i32 2, ptr addrspace(1) %out, align 4
  br label %exit

exit:
  ret void
}

!igc.functions = !{!0}
!0 = !{ptr @test, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
