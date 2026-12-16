;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; REQUIRES: llvm_22_or_greater
; RUN: %opt %use_old_pass_manager% -GenXPatternMatch -march=genx64 -mcpu=XeHPC -mtriple=spir64-unknown-unknown -S < %s | FileCheck %s
; RUN: %opt_new_pm_opaque -passes=GenXPatternMatch -march=genx64 -mcpu=XeHPC -mtriple=spir64-unknown-unknown -S < %s | FileCheck %s

; On a tie ogt yields +0.0, which maxnum also yields as -0.0 < +0.0.
; CHECK-LABEL: @relu
; CHECK: call float @llvm.maxnum.f32(float %x, float 0.000000e+00)
define float @relu(float %x) {
  %c = fcmp ogt float %x, 0.000000e+00
  %s = select i1 %c, float %x, float 0.000000e+00
  ret float %s
}

; select yields %x = -0.0 for %x = -0.0, maxnum yields +0.0.
; CHECK-LABEL: @relu_oge
; CHECK-NOT: @llvm.maxnum
; CHECK: select
define float @relu_oge(float %x) {
  %c = fcmp oge float %x, 0.000000e+00
  %s = select i1 %c, float %x, float 0.000000e+00
  ret float %s
}

; CHECK-LABEL: @min_neg_zero
; CHECK: call float @llvm.minnum.f32(float %x, float -0.000000e+00)
define float @min_neg_zero(float %x) {
  %c = fcmp olt float %x, -0.000000e+00
  %s = select i1 %c, float %x, float -0.000000e+00
  ret float %s
}

; sitofp is never NaN or -0.0.
; CHECK-LABEL: @max_sitofp
; CHECK: call float @llvm.maxnum.f32(float %x, float %y)
define float @max_sitofp(float %x, i32 %i) {
  %y = sitofp i32 %i to float
  %c = fcmp ogt float %x, %y
  %s = select i1 %c, float %x, float %y
  ret float %s
}

; select yields %y = +0.0 for %x = -0.0, minnum yields -0.0.
; CHECK-LABEL: @min_sitofp
; CHECK-NOT: @llvm.minnum
; CHECK: select
define float @min_sitofp(float %x, i32 %i) {
  %y = sitofp i32 %i to float
  %c = fcmp olt float %x, %y
  %s = select i1 %c, float %x, float %y
  ret float %s
}

; CHECK-LABEL: @max_nofpclass
; CHECK: call float @llvm.maxnum.f32(float %y, float %x)
define float @max_nofpclass(float nofpclass(nan zero) %x, float %y) {
  %c = fcmp ogt float %y, %x
  %s = select i1 %c, float %y, float %x
  ret float %s
}

; -0.0 in the select doesn't match +0.0 in the compare.
; CHECK-LABEL: @max_signed_zero_const_mismatch
; CHECK-NOT: @llvm.maxnum
; CHECK: select
define <2 x float> @max_signed_zero_const_mismatch(<2 x float> %x) {
  %c = fcmp ogt <2 x float> %x, <float 0.000000e+00, float 1.000000e+00>
  %s = select <2 x i1> %c, <2 x float> %x, <2 x float> <float -0.000000e+00, float 1.000000e+00>
  ret <2 x float> %s
}

; CHECK-LABEL: @max_signed_zero_const_match
; CHECK: call <2 x float> @llvm.maxnum.v2f32
define <2 x float> @max_signed_zero_const_match(<2 x float> %x) {
  %c = fcmp ogt <2 x float> %x, <float 0.000000e+00, float 1.000000e+00>
  %s = select <2 x i1> %c, <2 x float> %x, <2 x float> <float 0.000000e+00, float 1.000000e+00>
  ret <2 x float> %s
}

; CHECK-LABEL: @max_nan_false_operand
; CHECK-NOT: @llvm.maxnum
; CHECK: select
define float @max_nan_false_operand(float nofpclass(zero) %x, float %y) {
  %c = fcmp ogt float %y, %x
  %s = select i1 %c, float %y, float %x
  ret float %s
}

; CHECK-LABEL: @max_nofpclass_mix
; CHECK: [[MAX:%[^ ]+]] = call <4 x double> @llvm.maxnum.v4f64(<4 x double> %lhs, <4 x double> %rhs)
; CHECK: bitcast <4 x double> [[MAX]] to <4 x i64>
define <4 x i64> @max_nofpclass_mix(<4 x double> %lhs, <4 x double> nofpclass(nan nzero) %rhs) {
  %clhs = bitcast <4 x double> %lhs to <4 x i64>
  %crhs = bitcast <4 x double> %rhs to <4 x i64>
  %cmp = fcmp ogt <4 x double> %lhs, %rhs
  %sel = select <4 x i1> %cmp, <4 x i64> %clhs, <4 x i64> %crhs
  ret <4 x i64> %sel
}
