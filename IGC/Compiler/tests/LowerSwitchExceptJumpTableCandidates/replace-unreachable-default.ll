;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
; RUN: igc_opt --opaque-pointers -igc-lower-switch-except-jump-table-candidates -S %s | FileCheck %s --check-prefixes=CHECK,ESTIMATE
; RUN: igc_opt --opaque-pointers -platformbmg -igc-lower-switch-except-jump-tables -S %s | FileCheck %s --check-prefixes=CHECK,LOWER

; Check that a jump table counts its ranges against the destination of most cases
; when the default is unreachable, and that only the later lowering makes it the
; default: the estimate at unification leaves the unreachable default to the optimizer.

; The estimate keeps the switch as it is. The lowering makes %b the default with
; one phi entry and drops the branch weights.
; CHECK-LABEL:   @keep(
; ESTIMATE:        switch i32 %x, label %unreachable [
; ESTIMATE:            i32 1, label %b
; ESTIMATE:          ], !prof
; LOWER:           switch i32 %x, label %b [
; LOWER-DAG:         i32 0, label %a
; LOWER-DAG:         i32 3, label %c
; LOWER-DAG:         i32 4, label %d
; LOWER-DAG:         i32 5, label %e
; LOWER:           ]{{$}}
; LOWER:           b:
; LOWER-NEXT:        %pb = phi i32 [ 1, %entry ]{{$}}
define spir_kernel void @keep(ptr addrspace(1) %out, i32 %x) {
entry:
  switch i32 %x, label %unreachable [
    i32 0, label %a
    i32 1, label %b
    i32 2, label %b
    i32 3, label %c
    i32 4, label %d
    i32 5, label %e
  ], !prof !0

a:
  store i32 0, ptr addrspace(1) %out
  ret void

b:
  %pb = phi i32 [ 1, %entry ], [ 1, %entry ]
  store i32 %pb, ptr addrspace(1) %out
  ret void

c:
  store i32 3, ptr addrspace(1) %out
  ret void

d:
  store i32 4, ptr addrspace(1) %out
  ret void

e:
  store i32 5, ptr addrspace(1) %out
  ret void

unreachable:
  unreachable
}

; %a becomes the default, which leaves 3 ranges, so the switch is lowered.
; CHECK-LABEL: @lower(
; CHECK-NOT:   switch
; CHECK:       ret void
define spir_kernel void @lower(ptr addrspace(1) %out, i32 %x) {
entry:
  switch i32 %x, label %unreachable [
    i32 0, label %a
    i32 1, label %b
    i32 2, label %c
    i32 3, label %d
  ]

a:
  store i32 0, ptr addrspace(1) %out
  ret void

b:
  store i32 1, ptr addrspace(1) %out
  ret void

c:
  store i32 2, ptr addrspace(1) %out
  ret void

d:
  store i32 3, ptr addrspace(1) %out
  ret void

unreachable:
  unreachable
}

!0 = !{!"branch_weights", i32 0, i32 1, i32 2, i32 3, i32 4, i32 5, i32 6}

!igc.functions = !{!1, !2}
!1 = !{ptr @keep, !3}
!2 = !{ptr @lower, !3}
!3 = !{!{!"function_type", i32 0}}
