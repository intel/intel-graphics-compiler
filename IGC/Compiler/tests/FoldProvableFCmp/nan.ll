;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
; RUN: igc_opt --opaque-pointers -igc-fold-provable-fcmp -S < %s 2>&1 | FileCheck %s
; ------------------------------------------------
;
; NaN and infinity cases where a compare must not fold (IGC-18580), and selects whose own fcmp proves the result is
; not NaN, which may.
;
; ------------------------------------------------

declare float @llvm.fma.f32(float, float, float)
declare float @llvm.fabs.f32(float)
declare float @llvm.sqrt.f32(float)
declare float @llvm.minnum.f32(float, float)

; ===== fma =====

; fma(0, +Inf, 1) is NaN: the +Inf literal is a Full range yet not NaN, and 0 * Inf has to be noticed anyway.
; CHECK-LABEL: define i1 @keep_fma_zero_times_inf(
; CHECK:         fcmp ogt float
define i1 @keep_fma_zero_times_inf(i32 %n) {
  %c = uitofp i32 %n to float
  %f = call float @llvm.fma.f32(float %c, float 0x7FF0000000000000, float 1.000000e+00)
  %a = call float @llvm.fabs.f32(float %f)
  %cmp = fcmp ogt float %a, -5.000000e-01
  ret i1 %cmp
}

; Finite operands still fold: fma([0, 255], 2, 1) is in [1, 511].
; CHECK-LABEL: define i1 @fold_fma_finite(
; CHECK-NOT:     fcmp
; CHECK:         ret i1 true
define i1 @fold_fma_finite(i8 %n) {
  %c = uitofp i8 %n to float
  %f = call float @llvm.fma.f32(float %c, float 2.000000e+00, float 1.000000e+00)
  %cmp = fcmp ogt float %f, 5.000000e-01
  ret i1 %cmp
}

; ninf does not make the exact product finite. For n = 2^28 it is 2^128, and c = -FLT_MAX brings the result back to
; 2^104, which is finite and not below 1. Clamping the product to FLT_MAX would bound the result by 0.
; CHECK-LABEL: define i1 @keep_fma_ninf_product_overflow(
; CHECK:         fcmp olt float
define i1 @keep_fma_ninf_product_overflow(i32 %n) {
  %c = uitofp i32 %n to float
  %f = call ninf float @llvm.fma.f32(float %c, float 0x4630000000000000, float 0xC7EFFFFFE0000000)
  %cmp = fcmp olt float %f, 1.000000e+00
  ret i1 %cmp
}

; ===== select-based min/max =====

; x < 0 gives v = NaN, so s = 4 and m = 4, and the compare with n & 7 = 7 is false.
; CHECK-LABEL: define i1 @keep_select_max_nan_picks_bound(
; CHECK:         fcmp ogt float %m
define i1 @keep_select_max_nan_picks_bound(float %x, i8 %n) {
  %sq = call float @llvm.sqrt.f32(float %x)
  %v = fadd float %sq, 1.000000e+01
  %c = fcmp ogt float %v, 4.000000e+00
  %s = select i1 %c, float %v, float 4.000000e+00
  %nf = uitofp i8 %n to float
  %b = fadd float %nf, 1.000000e+02
  %m = call float @llvm.minnum.f32(float %s, float %b)
  %n7 = and i8 %n, 7
  %n7f = uitofp i8 %n7 to float
  %cmp = fcmp ogt float %m, %n7f
  ret i1 %cmp
}

; !(x <= NaN) is always true, so s = x and m = min(x, 5), which is 0 for n = 0. A NaN literal bounds nothing.
; CHECK-LABEL: define i1 @keep_select_nan_literal(
; CHECK:         fcmp ogt float %m
define i1 @keep_select_nan_literal(i32 %n) {
  %x = uitofp i32 %n to float
  %c = fcmp ugt float %x, 0x7FF8000000000000
  %s = select i1 %c, float %x, float 0x7FF8000000000000
  %m = call float @llvm.minnum.f32(float %s, float 5.000000e+00)
  %cmp = fcmp ogt float %m, 4.000000e+00
  ret i1 %cmp
}

; The same select is never NaN: the ordered compare is false for a NaN v and picks 4. So s >= 4 > 3.
; CHECK-LABEL: define i1 @fold_select_max_ordered(
; CHECK-NOT:     fcmp ogt float %s
; CHECK:         ret i1 true
define i1 @fold_select_max_ordered(float %x) {
  %sq = call float @llvm.sqrt.f32(float %x)
  %v = fadd float %sq, 1.000000e+01
  %c = fcmp ogt float %v, 4.000000e+00
  %s = select i1 %c, float %v, float 4.000000e+00
  %cmp = fcmp ogt float %s, 3.000000e+00
  ret i1 %cmp
}

; An unordered compare is true for a NaN v and picks v, so s may be NaN. (The inner compare itself folds to true:
; ugt is true for NaN and for every number in [10, +Inf]. The select then becomes v.)
; CHECK-LABEL: define i1 @keep_select_max_unordered(
; CHECK:         fcmp ogt float %{{[sv]}}, 3.0
define i1 @keep_select_max_unordered(float %x) {
  %sq = call float @llvm.sqrt.f32(float %x)
  %v = fadd float %sq, 1.000000e+01
  %c = fcmp ugt float %v, 4.000000e+00
  %s = select i1 %c, float %v, float 4.000000e+00
  %cmp = fcmp ogt float %s, 3.000000e+00
  ret i1 %cmp
}

; With the sides swapped, the ordered compare is false for a NaN v and picks v. (It folds to false: no number in
; [10, +Inf] is below 4 either.)
; CHECK-LABEL: define i1 @keep_select_max_swapped(
; CHECK:         fcmp ogt float %{{[sv]}}, 3.0
define i1 @keep_select_max_swapped(float %x) {
  %sq = call float @llvm.sqrt.f32(float %x)
  %v = fadd float %sq, 1.000000e+01
  %c = fcmp ogt float 4.000000e+00, %v
  %s = select i1 %c, float 4.000000e+00, float %v
  %cmp = fcmp ogt float %s, 3.000000e+00
  ret i1 %cmp
}

; ===== select NaN sanitization =====

; select(v ord 0, v, 0) is never NaN, and v = sqrt(...) is non-negative when it is a number.
; CHECK-LABEL: define i1 @fold_select_ord_sanitize(
; CHECK-NOT:     fcmp oge
; CHECK:         ret i1 true
define i1 @fold_select_ord_sanitize(float %x) {
  %v = call float @llvm.sqrt.f32(float %x)
  %c = fcmp ord float %v, 0.000000e+00
  %s = select i1 %c, float %v, float 0.000000e+00
  %cmp = fcmp oge float %s, -1.000000e+00
  ret i1 %cmp
}

; select(v uno 0, 0, v) is the same thing written with an unordered compare.
; CHECK-LABEL: define i1 @fold_select_uno_sanitize(
; CHECK-NOT:     fcmp oge
; CHECK:         ret i1 true
define i1 @fold_select_uno_sanitize(float %x) {
  %v = call float @llvm.sqrt.f32(float %x)
  %c = fcmp uno float %v, 0.000000e+00
  %s = select i1 %c, float 0.000000e+00, float %v
  %cmp = fcmp oge float %s, -1.000000e+00
  ret i1 %cmp
}

; The compare is on a different value than the one selected, so it says nothing about NaN.
; CHECK-LABEL: define i1 @keep_select_ord_other_value(
; CHECK:         fcmp oge float %s
define i1 @keep_select_ord_other_value(float %x, float %y) {
  %v = call float @llvm.sqrt.f32(float %x)
  %c = fcmp ord float %y, 0.000000e+00
  %s = select i1 %c, float %v, float 0.000000e+00
  %cmp = fcmp oge float %s, -1.000000e+00
  ret i1 %cmp
}
