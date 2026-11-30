;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; RUN: %opt_typed_ptrs %use_old_pass_manager% -GenXPatternMatch -march=genx64 -mcpu=XeHPC -mtriple=spir64-unknown-unknown -S < %s | FileCheck %s --check-prefixes=CHECK,CHECK-TYPED-PTRS
; RUN: %opt_opaque_ptrs %use_old_pass_manager% -GenXPatternMatch -march=genx64 -mcpu=XeHPC -mtriple=spir64-unknown-unknown -S < %s | FileCheck %s --check-prefixes=CHECK,CHECK-OPAQUE-PTRS

; Regression test for Add3Matcher::isProfitable crashing on non-ConstantInt
; Constant operands (ConstantExpr, poison/undef, vector splats of poison/undef
; or ConstantExpr) when calling Constant::getUniqueInteger().

@slm_buf = external addrspace(3) global i8

; Scalar ConstantExpr (e.g. ptrtoint from SLM lowering) must not crash and
; must not be folded into add3 as a 16-bit immediate.
define i32 @test_add3_ptrtoint_const_expr(i32 %a, i32 %b) {
; CHECK-LABEL: define i32 @test_add3_ptrtoint_const_expr(
; CHECK-NOT: @llvm.genx.add3
; CHECK-TYPED-PTRS: %s1 = add i32 ptrtoint (i8 addrspace(3)* @slm_buf to i32), %a
; CHECK-OPAQUE-PTRS: %s1 = add i32 ptrtoint (ptr addrspace(3) @slm_buf to i32), %a
; CHECK-NEXT: %s2 = add i32 %s1, %b
; CHECK-NEXT: ret i32 %s2
  %s1 = add i32 ptrtoint (i8 addrspace(3)* @slm_buf to i32), %a
  %s2 = add i32 %s1, %b
  ret i32 %s2
}

; Scalar poison/undef operands must not crash Add3Matcher::isProfitable.
define i32 @test_add3_scalar_poison(i32 %a, i32 %b) {
; CHECK-LABEL: define i32 @test_add3_scalar_poison(
; CHECK-NOT: @llvm.genx.add3
; CHECK: ret i32
  %s1 = add i32 %a, poison
  %s2 = add i32 %s1, %b
  ret i32 %s2
}

define i32 @test_add3_scalar_undef(i32 %a, i32 %b) {
; CHECK-LABEL: define i32 @test_add3_scalar_undef(
; CHECK-NOT: @llvm.genx.add3
; CHECK: ret i32
  %s1 = add i32 %a, undef
  %s2 = add i32 %s1, %b
  ret i32 %s2
}

; Vector splat of poison/ConstantExpr (where getSplatValue() returns non-null
; non-ConstantInt) must not crash Add3Matcher::isProfitable.
define <8 x i32> @test_add3_vec_poison(<8 x i32> %a, <8 x i32> %b) {
; CHECK-LABEL: define <8 x i32> @test_add3_vec_poison(
; CHECK-NOT: @llvm.genx.add3
; CHECK: ret <8 x i32>
  %s1 = add <8 x i32> %a, poison
  %s2 = add <8 x i32> %s1, %b
  ret <8 x i32> %s2
}

define <4 x i32> @test_add3_vec_const_expr(<4 x i32> %a, <4 x i32> %b) {
; CHECK-LABEL: define <4 x i32> @test_add3_vec_const_expr(
; CHECK-NOT: @llvm.genx.add3
; CHECK: ret <4 x i32>
  %s1 = add <4 x i32> %a, <i32 ptrtoint (i8 addrspace(3)* @slm_buf to i32), i32 ptrtoint (i8 addrspace(3)* @slm_buf to i32), i32 ptrtoint (i8 addrspace(3)* @slm_buf to i32), i32 ptrtoint (i8 addrspace(3)* @slm_buf to i32)>
  %s2 = add <4 x i32> %s1, %b
  ret <4 x i32> %s2
}

; Control: valid 16-bit ConstantInt immediate still matches llvm.genx.add3.
define i32 @test_add3_valid_constint(i32 %a, i32 %b) {
; CHECK-LABEL: define i32 @test_add3_valid_constint(
; CHECK: call i32 @llvm.genx.add3.i32.i32(i32 %a, i32 %b, i32 42)
  %s1 = add i32 %a, 42
  %s2 = add i32 %s1, %b
  ret i32 %s2
}

; Control: valid 16-bit vector splat ConstantInt still matches llvm.genx.add3.
define <8 x i32> @test_add3_valid_vec_splat(<8 x i32> %a, <8 x i32> %b) {
; CHECK-LABEL: define <8 x i32> @test_add3_valid_vec_splat(
; CHECK: call <8 x i32> @llvm.genx.add3.v8i32.v8i32(<8 x i32> %a, <8 x i32> %b, <8 x i32>
  %s1 = add <8 x i32> %a, <i32 42, i32 42, i32 42, i32 42, i32 42, i32 42, i32 42, i32 42>
  %s2 = add <8 x i32> %s1, %b
  ret <8 x i32> %s2
}

; Control: ConstantInt >= 16-bit range is still rejected.
define i32 @test_add3_large_constint(i32 %a, i32 %b) {
; CHECK-LABEL: define i32 @test_add3_large_constint(
; CHECK-NOT: @llvm.genx.add3
; CHECK: %s1 = add i32 %a, 70000
; CHECK-NEXT: %s2 = add i32 %s1, %b
; CHECK-NEXT: ret i32 %s2
  %s1 = add i32 %a, 70000
  %s2 = add i32 %s1, %b
  ret i32 %s2
}
