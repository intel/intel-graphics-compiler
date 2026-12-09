;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; RUN: igc_opt --opaque-pointers --igc-constant-coalescing -dce -S %s | FileCheck %s

; @scaled: `shl (sext (add (add %x, C), %j)), 4`.
; CHECK-LABEL: define void @scaled(
; CHECK:         [[IDX:%.*]] = add i32 %x, %j
; CHECK-NEXT:    [[EXT:%.*]] = sext i32 [[IDX]] to i64
; CHECK-NEXT:    [[SHL:%.*]] = shl i64 [[EXT]], 4
; CHECK-NEXT:    [[OFF:%.*]] = add i64 [[SHL]], 100
; CHECK-NEXT:    add i64 %base, [[OFF]]
; CHECK:         load <8 x float>
; CHECK-NOT:     load <

; @unscaled: `sext (add (add %x, C), %j)` as a byte index.
; CHECK-LABEL: define void @unscaled(
; CHECK:         [[IDX:%.*]] = add i32 %x, %j
; CHECK-NEXT:    [[START:%.*]] = add i32 [[IDX]], 4
; CHECK-NEXT:    [[EXT:%.*]] = sext i32 [[START]] to i64
; CHECK-NEXT:    add i64 %base, [[EXT]]
; CHECK:         load <8 x float>
; CHECK-NOT:     load <

; @conflict: `zext (add (sext (add %x, C)), (sext %j))`.
; CHECK-LABEL: define void @conflict(
; CHECK-NOT:     add i16 %x, %j
; CHECK:         zext i32 %a32 to i64
; CHECK:         load <1 x float>
; CHECK:         zext i32 %a16 to i64
; CHECK:         load <1 x float>

define void @scaled(ptr addrspace(2) %buf, i32 %x, i32 %j) {
  %base = ptrtoint ptr addrspace(2) %buf to i64
  %x7 = add i32 %x, 7
  %a7 = add i32 %x7, %j
  %s7 = sext i32 %a7 to i64
  %o7 = shl nsw i64 %s7, 4
  %p7 = add i64 %o7, %base
  %q7 = inttoptr i64 %p7 to ptr addrspace(2)
  %v7 = load <4 x float>, ptr addrspace(2) %q7, align 4
  %e7 = extractelement <4 x float> %v7, i32 0
  %x8 = add i32 %x, 8
  %a8 = add i32 %x8, %j
  %s8 = sext i32 %a8 to i64
  %o8 = shl nsw i64 %s8, 4
  %p8 = add i64 %o8, %base
  %q8 = inttoptr i64 %p8 to ptr addrspace(2)
  %v8 = load <4 x float>, ptr addrspace(2) %q8, align 4
  %e8 = extractelement <4 x float> %v8, i32 0
  call void @use(float %e7)
  call void @use(float %e8)
  ret void
}

define void @unscaled(ptr addrspace(2) %buf, i32 %x, i32 %j) {
  %base = ptrtoint ptr addrspace(2) %buf to i64
  %x32 = add i32 %x, 32
  %a32 = add i32 %x32, %j
  %s32 = sext i32 %a32 to i64
  %p32 = add i64 %base, %s32
  %q32 = inttoptr i64 %p32 to ptr addrspace(2)
  %v32 = load <4 x float>, ptr addrspace(2) %q32, align 4
  %e32 = extractelement <4 x float> %v32, i32 0
  %x16 = add i32 %x, 16
  %a16 = add i32 %x16, %j
  %s16 = sext i32 %a16 to i64
  %p16 = add i64 %base, %s16
  %q16 = inttoptr i64 %p16 to ptr addrspace(2)
  %v16 = load <4 x float>, ptr addrspace(2) %q16, align 4
  %e16 = extractelement <4 x float> %v16, i32 0
  call void @use(float %e32)
  call void @use(float %e16)
  ret void
}

define void @conflict(ptr addrspace(2) %buf, i16 %x, i16 %j) {
  %base = ptrtoint ptr addrspace(2) %buf to i64
  %sj = sext i16 %j to i32
  %x32 = add i16 %x, 32
  %sx32 = sext i16 %x32 to i32
  %a32 = add i32 %sx32, %sj
  %z32 = zext i32 %a32 to i64
  %p32 = add i64 %base, %z32
  %q32 = inttoptr i64 %p32 to ptr addrspace(2)
  %v32 = load <4 x float>, ptr addrspace(2) %q32, align 4
  %e32 = extractelement <4 x float> %v32, i32 0
  %x16 = add i16 %x, 16
  %sx16 = sext i16 %x16 to i32
  %a16 = add i32 %sx16, %sj
  %z16 = zext i32 %a16 to i64
  %p16 = add i64 %base, %z16
  %q16 = inttoptr i64 %p16 to ptr addrspace(2)
  %v16 = load <4 x float>, ptr addrspace(2) %q16, align 4
  %e16 = extractelement <4 x float> %v16, i32 0
  call void @use(float %e32)
  call void @use(float %e16)
  ret void
}

declare void @use(float)

!igc.functions = !{!0, !3, !4}
!0 = !{ptr @scaled, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
!3 = !{ptr @unscaled, !1}
!4 = !{ptr @conflict, !1}
