;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
; RUN: igc_opt --opaque-pointers %s -S -o - -igc-stateless-to-stateful-resolution | FileCheck %s

; Check that a load is not hoisted above a phi with an incoming block that ends
; with a switch.

; %entry has three successors: the load must not run on the path to %b.
define spir_kernel void @switch_other_successor(ptr addrspace(1) %p, ptr addrspace(1) %q, i32 %c, ptr addrspace(1) %dst) {
; CHECK-LABEL: @switch_other_successor(
; CHECK-NOT:   hoisted_
; CHECK:       load_bb:
; CHECK-NEXT:    %phi = phi ptr addrspace(1)
; CHECK-NEXT:    %v = load i32, ptr addrspace(1) %phi
;
entry:
  switch i32 %c, label %a [
    i32 0, label %load_bb
    i32 1, label %b
  ]

a:
  br label %load_bb

b:
  ret void

load_bb:
  %phi = phi ptr addrspace(1) [ %p, %entry ], [ %q, %a ]
  %v = load i32, ptr addrspace(1) %phi, align 4
  store i32 %v, ptr addrspace(1) %dst, align 4
  ret void
}

; Two cases of the switch go to the load block.
define spir_kernel void @switch_duplicate_edges(ptr addrspace(1) %p, ptr addrspace(1) %q, i32 %c, ptr addrspace(1) %dst) {
; CHECK-LABEL: @switch_duplicate_edges(
; CHECK-NOT:   hoisted_
; CHECK:       load_bb:
; CHECK-NEXT:    %phi = phi ptr addrspace(1)
; CHECK-NEXT:    %v = load i32, ptr addrspace(1) %phi
;
entry:
  switch i32 %c, label %other [
    i32 0, label %load_bb
    i32 1, label %load_bb
  ]

other:
  br label %load_bb

load_bb:
  %phi = phi ptr addrspace(1) [ %p, %entry ], [ %p, %entry ], [ %q, %other ]
  %v = load i32, ptr addrspace(1) %phi, align 4
  store i32 %v, ptr addrspace(1) %dst, align 4
  ret void
}

!igc.functions = !{!0, !3}
!0 = !{ptr @switch_other_successor, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
!3 = !{ptr @switch_duplicate_edges, !1}
