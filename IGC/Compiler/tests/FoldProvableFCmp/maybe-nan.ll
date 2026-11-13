;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
; REQUIRES: regkeys
; RUN: igc_opt --opaque-pointers -igc-fold-provable-fcmp -S < %s 2>&1 | FileCheck %s
; RUN: igc_opt --opaque-pointers -regkey EnableFoldProvableFCmpMayBeNaN=0 -igc-fold-provable-fcmp -S < %s 2>&1 \
; RUN:   | FileCheck %s --check-prefix=OFF
; ------------------------------------------------
;
; Compares whose operand may be NaN. A NaN makes an ordered predicate false and an unordered one true, so the bounds
; decide such a compare only when they give that same answer.
;
; %v = sqrt(%x) is a number in [0, +Inf] or NaN throughout.
;
; ------------------------------------------------

declare float @llvm.sqrt.f32(float)

; ===== Ordered: folds only to false =====

; No number in [0, +Inf] is below -1, and NaN is not below anything.
; CHECK-LABEL: define i1 @fold_olt_false(
; CHECK-NOT:     fcmp
; CHECK:         ret i1 false
; OFF-LABEL:   define i1 @fold_olt_false(
; OFF:           fcmp olt
define i1 @fold_olt_false(float %x) {
  %v = call float @llvm.sqrt.f32(float %x)
  %c = fcmp olt float %v, -1.000000e+00
  ret i1 %c
}

; CHECK-LABEL: define i1 @fold_oeq_false(
; CHECK-NOT:     fcmp
; CHECK:         ret i1 false
define i1 @fold_oeq_false(float %x) {
  %v = call float @llvm.sqrt.f32(float %x)
  %c = fcmp oeq float %v, -1.000000e+00
  ret i1 %c
}

; Every number is >= -1, but a NaN %v is not.
; CHECK-LABEL: define i1 @keep_oge_true(
; CHECK:         fcmp oge
define i1 @keep_oge_true(float %x) {
  %v = call float @llvm.sqrt.f32(float %x)
  %c = fcmp oge float %v, -1.000000e+00
  ret i1 %c
}

; Every number differs from -1, but one is false for NaN.
; CHECK-LABEL: define i1 @keep_one_true(
; CHECK:         fcmp one
define i1 @keep_one_true(float %x) {
  %v = call float @llvm.sqrt.f32(float %x)
  %c = fcmp one float %v, -1.000000e+00
  ret i1 %c
}

; ===== Unordered: folds only to true =====

; CHECK-LABEL: define i1 @fold_uge_true(
; CHECK-NOT:     fcmp
; CHECK:         ret i1 true
; OFF-LABEL:   define i1 @fold_uge_true(
; OFF:           fcmp uge
define i1 @fold_uge_true(float %x) {
  %v = call float @llvm.sqrt.f32(float %x)
  %c = fcmp uge float %v, -1.000000e+00
  ret i1 %c
}

; CHECK-LABEL: define i1 @fold_une_true(
; CHECK-NOT:     fcmp
; CHECK:         ret i1 true
define i1 @fold_une_true(float %x) {
  %v = call float @llvm.sqrt.f32(float %x)
  %c = fcmp une float %v, -1.000000e+00
  ret i1 %c
}

; No number is below -1, but ult is true for NaN.
; CHECK-LABEL: define i1 @keep_ult_false(
; CHECK:         fcmp ult
define i1 @keep_ult_false(float %x) {
  %v = call float @llvm.sqrt.f32(float %x)
  %c = fcmp ult float %v, -1.000000e+00
  ret i1 %c
}

; CHECK-LABEL: define i1 @keep_ueq_false(
; CHECK:         fcmp ueq
define i1 @keep_ueq_false(float %x) {
  %v = call float @llvm.sqrt.f32(float %x)
  %c = fcmp ueq float %v, -1.000000e+00
  ret i1 %c
}

; Both operands may be NaN: still false, as no pair of numbers has %v below -1 - %w with %w >= 0.
; CHECK-LABEL: define i1 @fold_olt_false_both_nan(
; CHECK-NOT:     fcmp
; CHECK:         ret i1 false
define i1 @fold_olt_false_both_nan(float %x, float %y) {
  %v = call float @llvm.sqrt.f32(float %x)
  %w = call float @llvm.sqrt.f32(float %y)
  %nw = fsub float -1.000000e+00, %w
  %c = fcmp olt float %v, %nw
  ret i1 %c
}

; ===== ord / uno =====

; CHECK-LABEL: define i1 @fold_ord_numbers(
; CHECK-NOT:     fcmp
; CHECK:         ret i1 true
; OFF-LABEL:   define i1 @fold_ord_numbers(
; OFF:           fcmp ord
define i1 @fold_ord_numbers(i32 %i, i32 %j) {
  %a = uitofp i32 %i to float
  %b = sitofp i32 %j to float
  %c = fcmp ord float %a, %b
  ret i1 %c
}

; CHECK-LABEL: define i1 @fold_uno_numbers(
; CHECK-NOT:     fcmp
; CHECK:         ret i1 false
define i1 @fold_uno_numbers(i32 %i) {
  %a = uitofp i32 %i to float
  %c = fcmp uno float %a, 0.000000e+00
  ret i1 %c
}

; CHECK-LABEL: define i1 @keep_ord_maybe_nan(
; CHECK:         fcmp ord
define i1 @keep_ord_maybe_nan(float %x) {
  %v = call float @llvm.sqrt.f32(float %x)
  %c = fcmp ord float %v, 0.000000e+00
  ret i1 %c
}

; An unbounded number is still a number: ord needs no bounds.
; CHECK-LABEL: define i1 @fold_ord_unbounded(
; CHECK-NOT:     fcmp
; CHECK:         ret i1 true
define i1 @fold_ord_unbounded(float %x) {
  %a = fadd nnan float %x, 1.000000e+00
  %c = fcmp ord float %a, %a
  ret i1 %c
}
