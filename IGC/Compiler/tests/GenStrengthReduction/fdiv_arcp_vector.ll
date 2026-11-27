;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
;
; RUN: igc_opt --opaque-pointers -platformpvc -debugify -GenStrengthReduction -check-debugify -S < %s 2>&1 | FileCheck %s

; GenStrengthReduction handles vector fdivs too, e.g. after IGCVectorizer.

; CHECK-NOT: WARNING
; CHECK: CheckModuleDebugify: PASS

; Vector fdivs by the same divisor share one reciprocal.
define <8 x float> @shared_vector_divisor(<8 x float> %a, <8 x float> %b, <8 x float> %d) {
; CHECK-LABEL: @shared_vector_divisor(
; CHECK: [[INV:%.*]] = fdiv arcp <8 x float> {{.*}}1.000000e+00{{.*}}, %d
; CHECK-NOT: fdiv
; CHECK: fmul arcp <8 x float> %a, [[INV]]
; CHECK: fmul arcp <8 x float> %b, [[INV]]
; CHECK-NOT: fdiv
; CHECK: ret <8 x float>
  %q0 = fdiv arcp <8 x float> %a, %d
  %q1 = fdiv arcp <8 x float> %b, %d
  %r = fadd <8 x float> %q0, %q1
  ret <8 x float> %r
}

define <4 x float> @single_vector_fdiv(<4 x float> %a, <4 x float> %d) {
; CHECK-LABEL: @single_vector_fdiv(
; CHECK: [[INV:%.*]] = fdiv arcp <4 x float> {{.*}}1.000000e+00{{.*}}, %d
; CHECK: [[MUL:%.*]] = fmul arcp <4 x float> %a, [[INV]]
; CHECK: ret <4 x float> [[MUL]]
  %q = fdiv arcp <4 x float> %a, %d
  ret <4 x float> %q
}

; A vector reciprocal is already 1 / x and stays as it is.
define <4 x float> @vector_reciprocal(<4 x float> %d) {
; CHECK-LABEL: @vector_reciprocal(
; CHECK: [[R:%.*]] = fdiv arcp <4 x float> {{.*}}1.000000e+00{{.*}}, %d
; CHECK-NOT: fmul
; CHECK: ret <4 x float> [[R]]
  %q = fdiv arcp <4 x float> <float 1.0, float 1.0, float 1.0, float 1.0>, %d
  ret <4 x float> %q
}

; A single double vector fdiv is not rewritten, like the scalar case.
define <2 x double> @single_double_vector_fdiv(<2 x double> %a, <2 x double> %d) {
; CHECK-LABEL: @single_double_vector_fdiv(
; CHECK: [[R:%.*]] = fdiv arcp <2 x double> %a, %d
; CHECK-NOT: fmul
; CHECK: ret <2 x double> [[R]]
  %q = fdiv arcp <2 x double> %a, %d
  ret <2 x double> %q
}
