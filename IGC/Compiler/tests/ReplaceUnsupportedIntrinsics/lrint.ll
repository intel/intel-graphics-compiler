;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2023-2024 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; RUN: igc_opt --opaque-pointers -igc-replace-unsupported-intrinsics -verify -S %s -o %t
; RUN: FileCheck %s < %t
; RUN: igc_opt --opaque-pointers -igc-replace-unsupported-intrinsics -igc-const-prop -instcombine -S %s | FileCheck %s --check-prefix=VALUE

; CHECK-LABEL: define i32 @test_lrint(float %arg)
define i32 @test_lrint(float %arg) {
; CHECK:  [[RNE_LRINT:%[a-zA-Z0-9.]+]] = call float @llvm.genx.GenISA.ROUNDNE(float %arg)
; CHECK-NEXT:  [[R_LRINT:%[a-zA-Z0-9.]+]] = fptosi float [[RNE_LRINT]] to i32
; CHECK-NEXT:  ret i32 [[R_LRINT]]
  %1 = call i32 @llvm.lrint.i32.f32(float %arg)
  ret i32 %1
}

; CHECK-LABEL: define i64 @test_llrint(double %arg)
define i64 @test_llrint(double %arg) {
; CHECK:  [[T_LLRINT:%[a-zA-Z0-9.]+]] = call double @llvm.trunc.f64(double %arg)
; CHECK-NEXT:  [[D_LLRINT:%[a-zA-Z0-9.]+]] = fsub double %arg, [[T_LLRINT]]
; CHECK-NEXT:  [[F_LLRINT:%[a-zA-Z0-9.]+]] = call double @llvm.fabs.f64(double [[D_LLRINT]])
; CHECK-NEXT:  [[N_LLRINT:%[a-zA-Z0-9.]+]] = fptosi double [[T_LLRINT]] to i64
; CHECK-NEXT:  [[ODD_LLRINT:%[a-zA-Z0-9.]+]] = trunc i64 [[N_LLRINT]] to i1
; CHECK-NEXT:  [[TIE_LLRINT:%[a-zA-Z0-9.]+]] = fcmp oeq double [[F_LLRINT]], 5.000000e-01
; CHECK-NEXT:  [[TIEODD_LLRINT:%[a-zA-Z0-9.]+]] = and i1 [[TIE_LLRINT]], [[ODD_LLRINT]]
; CHECK-NEXT:  [[GT_LLRINT:%[a-zA-Z0-9.]+]] = fcmp ogt double [[F_LLRINT]], 5.000000e-01
; CHECK-NEXT:  [[AWAY_LLRINT:%[a-zA-Z0-9.]+]] = or i1 [[GT_LLRINT]], [[TIEODD_LLRINT]]
; CHECK-NEXT:  [[NEG_LLRINT:%[a-zA-Z0-9.]+]] = fcmp olt double %arg, 0.000000e+00
; CHECK-NEXT:  [[STEP_LLRINT:%[a-zA-Z0-9.]+]] = select i1 [[NEG_LLRINT]], i64 -1, i64 1
; CHECK-NEXT:  [[N1_LLRINT:%[a-zA-Z0-9.]+]] = add i64 [[N_LLRINT]], [[STEP_LLRINT]]
; CHECK-NEXT:  [[R_LLRINT:%[a-zA-Z0-9.]+]] = select i1 [[AWAY_LLRINT]], i64 [[N1_LLRINT]], i64 [[N_LLRINT]]
; CHECK-NEXT:  ret i64 [[R_LLRINT]]
  %1 = call i64 @llvm.llrint.i64.f64(double %arg)
  ret i64 %1
}


; Ties round to even, as llvm.rint does in the default rounding mode. igc-const-prop folds the GenISA_ROUNDNE
; of the float lowering.
define i32 @test_lrint_float_two_and_half() {
; VALUE-LABEL: @test_lrint_float_two_and_half
; VALUE:  ret i32 2
  %1 = call i32 @llvm.lrint.i32.f32(float 2.500000e+00)
  ret i32 %1
}

define i32 @test_lrint_float_three_and_half() {
; VALUE-LABEL: @test_lrint_float_three_and_half
; VALUE:  ret i32 4
  %1 = call i32 @llvm.lrint.i32.f32(float 3.500000e+00)
  ret i32 %1
}

define i32 @test_lrint_float_neg_two_and_half() {
; VALUE-LABEL: @test_lrint_float_neg_two_and_half
; VALUE:  ret i32 -2
  %1 = call i32 @llvm.lrint.i32.f32(float -2.500000e+00)
  ret i32 %1
}

define i32 @test_lrint_float_just_above_one_and_half() {
; VALUE-LABEL: @test_lrint_float_just_above_one_and_half
; VALUE:  ret i32 2
  %1 = call i32 @llvm.lrint.i32.f32(float 0x3FF8001000000000)
  ret i32 %1
}

define i32 @test_lrint_float_one_point_four() {
; VALUE-LABEL: @test_lrint_float_one_point_four
; VALUE:  ret i32 1
  %1 = call i32 @llvm.lrint.i32.f32(float 0x3FF6666660000000)
  ret i32 %1
}

define i32 @test_lrint_float_neg_one_point_six() {
; VALUE-LABEL: @test_lrint_float_neg_one_point_six
; VALUE:  ret i32 -2
  %1 = call i32 @llvm.lrint.i32.f32(float 0xBFF99999A0000000)
  ret i32 %1
}

define i32 @test_lrint_two_and_half() {
; VALUE-LABEL: @test_lrint_two_and_half
; VALUE:  ret i32 2
  %1 = call i32 @llvm.lrint.i32.f64(double 2.500000e+00)
  ret i32 %1
}

define i32 @test_lrint_three_and_half() {
; VALUE-LABEL: @test_lrint_three_and_half
; VALUE:  ret i32 4
  %1 = call i32 @llvm.lrint.i32.f64(double 3.500000e+00)
  ret i32 %1
}

define i32 @test_lrint_neg_two_and_half() {
; VALUE-LABEL: @test_lrint_neg_two_and_half
; VALUE:  ret i32 -2
  %1 = call i32 @llvm.lrint.i32.f64(double -2.500000e+00)
  ret i32 %1
}

define i32 @test_lrint_just_above_one_and_half() {
; VALUE-LABEL: @test_lrint_just_above_one_and_half
; VALUE:  ret i32 2
  %1 = call i32 @llvm.lrint.i32.f64(double 0x3FF8001000000000)
  ret i32 %1
}

define i32 @test_lrint_one_point_four() {
; VALUE-LABEL: @test_lrint_one_point_four
; VALUE:  ret i32 1
  %1 = call i32 @llvm.lrint.i32.f64(double 0x3FF6666666666666)
  ret i32 %1
}

define i32 @test_lrint_neg_one_point_six() {
; VALUE-LABEL: @test_lrint_neg_one_point_six
; VALUE:  ret i32 -2
  %1 = call i32 @llvm.lrint.i32.f64(double 0xBFF999999999999A)
  ret i32 %1
}

define i64 @test_llrint_double_three_and_half() {
; VALUE-LABEL: @test_llrint_double_three_and_half
; VALUE:  ret i64 4
  %1 = call i64 @llvm.llrint.i64.f64(double 3.500000e+00)
  ret i64 %1
}

declare i32 @llvm.lrint.i32.f32(float)
declare i32 @llvm.lrint.i32.f64(double)
declare i64 @llvm.llrint.i64.f64(double)
