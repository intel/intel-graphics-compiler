;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; RUN: igc_opt --opaque-pointers -always-inline --igc-constant-coalescing -dce -S %s | FileCheck %s

; An array of vec4 in constant memory is addressed with a scaled index:
;   add (shl (sext (add %i, C)), 4), (ptrtoint %buf)
; The constant is split out of the scaled index, so loads of nearby elements
; share a base and are merged.

; @record reads elements 23, 24 and 25 of one record.
; CHECK-LABEL:   define void @record(
; CHECK-COUNT-1: load <{{[0-9]+}} x float>
; CHECK-NOT:     load <{{[0-9]+}} x float>

; @unrolled reads element 23 of two consecutive 4-element records, as an
; unrolled loop does: the index of the second record is `or %i, 1` with %i even.
; CHECK-LABEL:   define void @unrolled(
; CHECK-COUNT-1: load <{{[0-9]+}} x float>
; CHECK-NOT:     load <{{[0-9]+}} x float>

; @negative reads elements -1 and -2. Their offsets are negative, so each load
; keeps its own base instead of getting a wrong one.
; CHECK-LABEL:   define void @negative(
; CHECK:         [[S0:%.*]] = sext i32 [[A0:%.*]] to i64
; CHECK:         shl nsw i64 [[S0]], 4
; CHECK:         load <4 x float>
; CHECK:         [[S1:%.*]] = sext i32 [[A1:%.*]] to i64
; CHECK:         shl nsw i64 [[S1]], 4
; CHECK:         load <4 x float>
; CHECK-NOT:     load <{{[0-9]+}} x float>

; @stale_base: the dominator tree is entry -> {A1 -> B2, C}. A1 creates the base
; `shl (sext %i), 4` and B2 caches %oj from entry above it. C reads element 3
; before element 2, so the merged chunk starts below its first load and its
; address is formed from the base. C does not use the base from A1, which does
; not dominate it, but creates its own.
; CHECK-LABEL:   define void @stale_base(
; CHECK:         {{^}}C:
; CHECK:         [[SI:%.*]] = sext i32 %i to i64
; CHECK:         [[SHL:%.*]] = shl i64 [[SI]], 4
; CHECK:         add i64 [[SHL]],
; CHECK:         load <{{[0-9]+}} x float>
; CHECK-NOT:     load <{{[0-9]+}} x float>

; @unextended reads elements 23 and 24 with a 64-bit index, so the scaled index
; is `shl (add %i, C), 4` with no extension in between.
; CHECK-LABEL:   define void @unextended(
; CHECK-COUNT-1: load <{{[0-9]+}} x float>
; CHECK-NOT:     load <{{[0-9]+}} x float>

define void @record(ptr addrspace(2) %buf, i32 %i) {
  %base = ptrtoint ptr addrspace(2) %buf to i64
  %i4 = shl i32 %i, 2
  %e0 = call float @elt(i64 %base, i32 %i4, i32 23)
  %e1 = call float @elt(i64 %base, i32 %i4, i32 24)
  %e2 = call float @elt(i64 %base, i32 %i4, i32 25)
  call void @use(float %e0)
  call void @use(float %e1)
  call void @use(float %e2)
  ret void
}

define void @unrolled(ptr addrspace(2) %buf, i32 %n) {
  %base = ptrtoint ptr addrspace(2) %buf to i64
  %i = shl i32 %n, 1
  %i4 = shl i32 %i, 2
  %e0 = call float @elt(i64 %base, i32 %i4, i32 23)
  %i.1 = or i32 %i, 1
  %i4.1 = shl i32 %i.1, 2
  %e1 = call float @elt(i64 %base, i32 %i4.1, i32 23)
  call void @use(float %e0)
  call void @use(float %e1)
  ret void
}

define void @negative(ptr addrspace(2) %buf, i32 %i) {
  %base = ptrtoint ptr addrspace(2) %buf to i64
  %e0 = call float @elt(i64 %base, i32 %i, i32 -1)
  %e1 = call float @elt(i64 %base, i32 %i, i32 -2)
  call void @use(float %e0)
  call void @use(float %e1)
  ret void
}

define void @stale_base(ptr addrspace(2) %buf, i32 %i, i32 %j, i1 %c) {
entry:
  %base = ptrtoint ptr addrspace(2) %buf to i64
  %sj = sext i32 %j to i64
  %oj = shl i64 %sj, 4
  br i1 %c, label %A1, label %C

A1:
  %e1 = call float @elt(i64 %base, i32 %i, i32 1)
  call void @use(float %e1)
  br label %B2

B2:
  %p2 = add i64 %oj, %base
  %q2 = inttoptr i64 %p2 to ptr addrspace(2)
  %v2 = load <4 x float>, ptr addrspace(2) %q2, align 4
  %x2 = extractelement <4 x float> %v2, i32 0
  call void @use(float %x2)
  br label %C

C:
  %e3 = call float @elt(i64 %base, i32 %i, i32 3)
  %e2 = call float @elt(i64 %base, i32 %i, i32 2)
  call void @use(float %e2)
  call void @use(float %e3)
  ret void
}

define void @unextended(ptr addrspace(2) %buf, i64 %i) {
  %base = ptrtoint ptr addrspace(2) %buf to i64
  %a0 = add i64 %i, 23
  %o0 = shl i64 %a0, 4
  %p0 = add i64 %o0, %base
  %q0 = inttoptr i64 %p0 to ptr addrspace(2)
  %v0 = load <4 x float>, ptr addrspace(2) %q0, align 4
  %x0 = extractelement <4 x float> %v0, i32 0
  %a1 = add i64 %i, 24
  %o1 = shl i64 %a1, 4
  %p1 = add i64 %o1, %base
  %q1 = inttoptr i64 %p1 to ptr addrspace(2)
  %v1 = load <4 x float>, ptr addrspace(2) %q1, align 4
  %x1 = extractelement <4 x float> %v1, i32 0
  call void @use(float %x0)
  call void @use(float %x1)
  ret void
}

; Reads element %idx + %c of the vec4 array at %base, addressed as a lowered GEP is.
define internal float @elt(i64 %base, i32 %idx, i32 %c) alwaysinline {
  %a = add i32 %idx, %c
  %s = sext i32 %a to i64
  %o = shl nsw i64 %s, 4
  %p = add i64 %o, %base
  %ptr = inttoptr i64 %p to ptr addrspace(2)
  %v = load <4 x float>, ptr addrspace(2) %ptr, align 4
  %x = extractelement <4 x float> %v, i32 0
  %w = extractelement <4 x float> %v, i32 3
  %r = fadd float %x, %w
  ret float %r
}

declare void @use(float)

!igc.functions = !{!3, !6, !7, !8, !9}

!3 = !{ptr @record, !4}
!4 = !{!5}
!5 = !{!"function_type", i32 0}
!6 = !{ptr @unrolled, !4}
!7 = !{ptr @negative, !4}
!8 = !{ptr @stale_base, !4}
!9 = !{ptr @unextended, !4}
