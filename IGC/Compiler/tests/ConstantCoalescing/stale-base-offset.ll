;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; RUN: igc_opt --opaque-pointers --igc-constant-coalescing -S %s | FileCheck %s

; The dominator tree is entry -> {A1 -> B2, C}, so A1 does not dominate C.
; A1 creates the base `add %x, %y`. B2 then caches %uw, which is defined in
; entry, above it. When the walk reaches C, the base from A1 must be removed
; even though %uw, the last entry, dominates C. Otherwise the merged load in C
; uses the base from A1, which does not dominate it.

; CHECK-LABEL: define void @stale_base(
; CHECK:       {{^}}A1:
; CHECK:         add i64 %x, %y
; CHECK:       {{^}}C:
; CHECK:         [[XY:%.*]] = add i64 %x, %y
; CHECK:         [[OFF:%.*]] = add i64 [[XY]], 20
; CHECK:         [[ADDR:%.*]] = add i64 %base, [[OFF]]
; CHECK:         [[PTR:%.*]] = inttoptr i64 [[ADDR]] to ptr addrspace(2)
; CHECK:         load <8 x float>, ptr addrspace(2) [[PTR]]

define void @stale_base(ptr addrspace(2) %rd, i64 %x, i64 %y, i64 %u, i64 %w, i1 %c) {
entry:
  %base = ptrtoint ptr addrspace(2) %rd to i64
  %uw = add i64 %u, %w
  br i1 %c, label %A1, label %C

A1:
  %y1 = add i64 %y, 4
  %i1 = add i64 %x, %y1
  %p1 = add i64 %base, %i1
  %q1 = inttoptr i64 %p1 to ptr addrspace(2)
  %v1 = load <4 x float>, ptr addrspace(2) %q1, align 4
  %x1 = extractelement <4 x float> %v1, i32 0
  call void @use(float %x1)
  br label %B2

B2:
  %p2 = add i64 %base, %uw
  %q2 = inttoptr i64 %p2 to ptr addrspace(2)
  %v2 = load <4 x float>, ptr addrspace(2) %q2, align 4
  %x2 = extractelement <4 x float> %v2, i32 0
  call void @use(float %x2)
  br label %C

C:
  %y3 = add i64 %y, 32
  %i3 = add i64 %x, %y3
  %p3 = add i64 %base, %i3
  %q3 = inttoptr i64 %p3 to ptr addrspace(2)
  %v3 = load <4 x float>, ptr addrspace(2) %q3, align 4
  %x3 = extractelement <4 x float> %v3, i32 0
  call void @use(float %x3)
  %y4 = add i64 %y, 48
  %i4 = add i64 %x, %y4
  %p4 = add i64 %base, %i4
  %q4 = inttoptr i64 %p4 to ptr addrspace(2)
  %v4 = load <4 x float>, ptr addrspace(2) %q4, align 4
  %x4 = extractelement <4 x float> %v4, i32 0
  call void @use(float %x4)
  ret void
}

declare void @use(float)

!igc.functions = !{!0}

!0 = !{ptr @stale_base, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
