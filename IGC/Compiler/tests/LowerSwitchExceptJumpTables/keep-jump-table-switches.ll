;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
; RUN: igc_opt --opaque-pointers -platformbmg -igc-lower-switch-except-jump-tables -S %s | FileCheck %s

; Check that the switch on a uniform value is kept for a jump table, and the
; switches on a non-uniform value or with cases too far apart for a table are
; lowered.

; CHECK-LABEL: @test(
; CHECK:       switch i32 %x, label %next [
; CHECK-NOT:   switch
; CHECK:       icmp slt i16 %lane, 1
; CHECK-NOT:   switch
; CHECK:       icmp slt i32 %x, 1000
; CHECK-NOT:   switch

define spir_kernel void @test(ptr addrspace(1) %out, i32 %x) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  switch i32 %x, label %next [
    i32 0, label %a
    i32 1, label %b
    i32 2, label %a
    i32 3, label %b
    i32 4, label %a
    i32 5, label %b
    i32 6, label %a
    i32 7, label %b
  ]

a:
  br label %next

b:
  br label %next

next:
  %v = phi i32 [ 0, %entry ], [ 1, %a ], [ 2, %b ]
  switch i16 %lane, label %far [
    i16 0, label %c
    i16 1, label %d
    i16 2, label %c
    i16 3, label %d
    i16 4, label %c
    i16 5, label %d
    i16 6, label %c
    i16 7, label %d
  ]

c:
  br label %far

d:
  br label %far

far:
  %w = phi i32 [ %v, %next ], [ 3, %c ], [ 4, %d ]
  switch i32 %x, label %exit [
    i32 0, label %e
    i32 1000, label %f
  ]

e:
  br label %exit

f:
  br label %exit

exit:
  %u = phi i32 [ %w, %far ], [ 5, %e ], [ 6, %f ]
  store i32 %u, ptr addrspace(1) %out, align 4
  ret void
}

declare i16 @llvm.genx.GenISA.simdLaneId()

!igc.functions = !{!0}
!0 = !{ptr @test, !1}
!1 = !{!{!"function_type", i32 0}}
