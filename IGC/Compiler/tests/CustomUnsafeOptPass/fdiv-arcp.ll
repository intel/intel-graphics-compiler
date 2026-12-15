;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
;
; RUN: igc_opt -igc-custom-unsafe-opt-pass -S < %s | FileCheck %s

; fdiv a, b => fmul a, (1 / b) needs arcp and reassoc, not the full fast-math set.

define float @arcp_no_afn(float %a, float %b) {
; CHECK-LABEL: define float @arcp_no_afn(
; CHECK: [[INV:%.*]] = fdiv reassoc nsz arcp contract float 1.000000e+00, %b
; CHECK: [[MUL:%.*]] = fmul reassoc nsz arcp contract float %a, [[INV]]
; CHECK: ret float [[MUL]]
  %r = fdiv reassoc nsz arcp contract float %a, %b
  ret float %r
}

define half @arcp_reassoc_half(half %a, half %b) {
; CHECK-LABEL: define half @arcp_reassoc_half(
; CHECK: [[INV:%.*]] = fdiv reassoc arcp half {{(0xH3C00|1\.000000e\+00)}}, %b
; CHECK: [[MUL:%.*]] = fmul reassoc arcp half %a, [[INV]]
; CHECK: ret half [[MUL]]
  %r = fdiv reassoc arcp half %a, %b
  ret half %r
}

define float @const_divisor(float %a) {
; CHECK-LABEL: define float @const_divisor(
; CHECK: [[INV:%.*]] = fdiv reassoc arcp float 1.000000e+00, 3.000000e+00
; CHECK: [[MUL:%.*]] = fmul reassoc arcp float %a, [[INV]]
; CHECK: ret float [[MUL]]
  %r = fdiv reassoc arcp float %a, 3.000000e+00
  ret float %r
}

; Without reassoc the fdiv is kept.
define float @arcp_no_reassoc(float %a, float %b) {
; CHECK-LABEL: define float @arcp_no_reassoc(
; CHECK: [[R:%.*]] = fdiv ninf nsz arcp contract afn float %a, %b
; CHECK-NOT: fmul
; CHECK: ret float [[R]]
  %r = fdiv ninf nsz arcp contract afn float %a, %b
  ret float %r
}

define float @no_arcp(float %a, float %b) {
; CHECK-LABEL: define float @no_arcp(
; CHECK: [[R:%.*]] = fdiv reassoc nsz contract float %a, %b
; CHECK: ret float [[R]]
  %r = fdiv reassoc nsz contract float %a, %b
  ret float %r
}

define float @arcp_one_over(float %b) {
; CHECK-LABEL: define float @arcp_one_over(
; CHECK: [[R:%.*]] = fdiv arcp float 1.000000e+00, %b
; CHECK-NOT: fmul
; CHECK: ret float [[R]]
  %r = fdiv arcp float 1.000000e+00, %b
  ret float %r
}

define double @arcp_double(double %a, double %b) {
; CHECK-LABEL: define double @arcp_double(
; CHECK: [[R:%.*]] = fdiv arcp double %a, %b
; CHECK-NOT: fmul
; CHECK: ret double [[R]]
  %r = fdiv arcp double %a, %b
  ret double %r
}

; b * (a / b) is left for the FDiv/FMul cancellation, which folds it to a.
define float @mul_by_divisor(float %a, float %b) {
; CHECK-LABEL: define float @mul_by_divisor(
; CHECK: fdiv reassoc arcp float %a, %b
; CHECK-NOT: fmul
; CHECK: ret float %a
  %q = fdiv reassoc arcp float %a, %b
  %r = fmul float %b, %q
  ret float %r
}

; A fast fmul by the divisor is not cancelled, so the fdiv is still folded.
define float @fast_mul_by_divisor(float %a, float %b) {
; CHECK-LABEL: define float @fast_mul_by_divisor(
; CHECK: [[INV:%.*]] = fdiv reassoc arcp float 1.000000e+00, %b
; CHECK: fmul reassoc arcp float %a, [[INV]]
  %q = fdiv reassoc arcp float %a, %b
  %r = fmul fast float %b, %q
  ret float %r
}
