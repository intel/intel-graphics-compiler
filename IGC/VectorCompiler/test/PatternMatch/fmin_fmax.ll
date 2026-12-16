;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2023 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; RUN: %opt %use_old_pass_manager% -GenXPatternMatch -march=genx64 -mcpu=XeHPC -mtriple=spir64-unknown-unknown -S < %s | FileCheck %s
; RUN: %opt_new_pm_opaque -passes=GenXPatternMatch -march=genx64 -mcpu=XeHPC -mtriple=spir64-unknown-unknown -S < %s | FileCheck %s

; An integer select can't carry nsz, so signed zeros block the fold.
; CHECK-LABEL: @test_fmax_mix
define <4 x i64> @test_fmax_mix(<4 x double> %lhs, <4 x double> %rhs) {
  ; CHECK-NOT: @llvm.maxnum
  ; CHECK: select
  %clhs = bitcast <4 x double> %lhs to <4 x i64>
  %crhs = bitcast <4 x double> %rhs to <4 x i64>
  %cmp = fcmp nnan nsz ogt <4 x double> %lhs, %rhs
  %sel = select <4 x i1> %cmp, <4 x i64> %clhs, <4 x i64> %crhs
  ret <4 x i64> %sel
}

; CHECK-LABEL: @test_fmin_mix
define <4 x i64> @test_fmin_mix(<4 x double> %lhs, <4 x double> %rhs) {
  ; CHECK-NOT: @llvm.minnum
  ; CHECK: select
  %clhs = bitcast <4 x double> %lhs to <4 x i64>
  %crhs = bitcast <4 x double> %rhs to <4 x i64>
  %cmp = fcmp nnan nsz olt <4 x double> %lhs, %rhs
  %sel = select <4 x i1> %cmp, <4 x i64> %clhs, <4 x i64> %crhs
  ret <4 x i64> %sel
}

; CHECK-LABEL: @test_fmax_select_fmf
; CHECK: call float @llvm.maxnum.f32(float %x, float %y)
define float @test_fmax_select_fmf(float %x, float %y) {
  %c = fcmp oge float %x, %y
  %s = select nnan nsz i1 %c, float %x, float %y
  ret float %s
}

; CHECK-LABEL: @test_fmax_no_nnan
; CHECK-NOT: @llvm.maxnum
; CHECK: select
define float @test_fmax_no_nnan(float %x, float %y) {
  %c = fcmp oge float %x, %y
  %s = select nsz i1 %c, float %x, float %y
  ret float %s
}

; nsz on fcmp doesn't affect the select result.
; CHECK-LABEL: @test_fmax_no_nsz
; CHECK-NOT: @llvm.maxnum
; CHECK: select
define float @test_fmax_no_nsz(float %x, float %y) {
  %c = fcmp nnan nsz oge float %x, %y
  %s = select i1 %c, float %x, float %y
  ret float %s
}

; CHECK-LABEL: @test_fmax_cmp_nnan_select_nsz
; CHECK: call float @llvm.maxnum.f32(float %x, float %y)
define float @test_fmax_cmp_nnan_select_nsz(float %x, float %y) {
  %c = fcmp nnan oge float %x, %y
  %s = select nsz i1 %c, float %x, float %y
  ret float %s
}

; False operand is a non-NaN constant, so NaN in %x yields the constant either way.
; CHECK-LABEL: @test_fmin_const_false
; CHECK: call float @llvm.minnum.f32(float %x, float 5.000000e-01)
define float @test_fmin_const_false(float %x) {
  %c = fcmp olt float %x, 5.000000e-01
  %s = select i1 %c, float %x, float 5.000000e-01
  ret float %s
}

; CHECK-LABEL: @test_fmin_const_true
; CHECK-NOT: @llvm.minnum
; CHECK: select
define float @test_fmin_const_true(float %x) {
  %c = fcmp oge float %x, 5.000000e-01
  %s = select i1 %c, float 5.000000e-01, float %x
  ret float %s
}
