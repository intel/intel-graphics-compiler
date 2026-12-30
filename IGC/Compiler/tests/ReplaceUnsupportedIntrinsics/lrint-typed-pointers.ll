;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2023 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; RUN: igc_opt -igc-replace-unsupported-intrinsics -verify -S %s -o %t
; RUN: FileCheck %s < %t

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

declare i32 @llvm.lrint.i32.f32(float)
declare i64 @llvm.llrint.i64.f64(double)
