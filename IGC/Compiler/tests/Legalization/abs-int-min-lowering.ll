;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
; RUN: igc_opt --opaque-pointers --igc-legalization -S < %s | FileCheck %s

define i32 @abs_cmp_user(i32 %x) {
; CHECK-LABEL: @abs_cmp_user(
; CHECK-NOT: @llvm.abs
; CHECK: [[NEG:%.*]] = icmp slt i32 %x, 0
; CHECK-NEXT: [[SUB:%.*]] = sub i32 0, %x
; CHECK-NEXT: [[SEL:%.*]] = select i1 [[NEG]], i32 [[SUB]], i32 %x
; CHECK: icmp slt i32 [[SEL]], 0
  %a = call i32 @llvm.abs.i32(i32 %x, i1 false)
  %c = icmp slt i32 %a, 0
  %s = select i1 %c, i32 1543, i32 %a
  ret i32 %s
}

define <2 x i32> @abs_vector_cmp_user(<2 x i32> %x) {
; CHECK-LABEL: @abs_vector_cmp_user(
; CHECK-NOT: @llvm.abs
; CHECK: icmp slt <2 x i32> %x, zeroinitializer
; CHECK: sub <2 x i32> zeroinitializer, %x
; CHECK: select <2 x i1> {{.*}}, <2 x i32> {{.*}}, <2 x i32> %x
  %a = call <2 x i32> @llvm.abs.v2i32(<2 x i32> %x, i1 false)
  %c = icmp slt <2 x i32> %a, zeroinitializer
  %s = select <2 x i1> %c, <2 x i32> <i32 1543, i32 1543>, <2 x i32> %a
  ret <2 x i32> %s
}

define i32 @abs_shift_user_through_add(i32 %x, i32 %y) {
; CHECK-LABEL: @abs_shift_user_through_add(
; CHECK-NOT: @llvm.abs
; CHECK: select i1
  %a = call i32 @llvm.abs.i32(i32 %x, i1 false)
  %t = add nsw i32 %a, %y
  %s = ashr i32 %t, 1
  ret i32 %s
}

define i32 @abs_int_min_poison(i32 %x) {
; CHECK-LABEL: @abs_int_min_poison(
; CHECK: call i32 @llvm.abs.i32(i32 %x, i1 true)
  %a = call i32 @llvm.abs.i32(i32 %x, i1 true)
  %c = icmp slt i32 %a, 0
  %s = select i1 %c, i32 1543, i32 %a
  ret i32 %s
}

define i32 @abs_add_user(i32 %x, i32 %y) {
; CHECK-LABEL: @abs_add_user(
; CHECK: call i32 @llvm.abs.i32(i32 %x, i1 false)
  %a = call i32 @llvm.abs.i32(i32 %x, i1 false)
  %s = add i32 %a, %y
  ret i32 %s
}

define i64 @abs_zext_user(i32 %x) {
; CHECK-LABEL: @abs_zext_user(
; CHECK: call i32 @llvm.abs.i32(i32 %x, i1 false)
  %a = call i32 @llvm.abs.i32(i32 %x, i1 false)
  %z = zext i32 %a to i64
  ret i64 %z
}

define i64 @abs_sext_user(i32 %x) {
; CHECK-LABEL: @abs_sext_user(
; CHECK-NOT: @llvm.abs
; CHECK: select i1
  %a = call i32 @llvm.abs.i32(i32 %x, i1 false)
  %z = sext i32 %a to i64
  ret i64 %z
}

define i32 @abs_mul_user(i32 %x, i32 %y) {
; CHECK-LABEL: @abs_mul_user(
; CHECK: call i32 @llvm.abs.i32(i32 %x, i1 false)
  %a = call i32 @llvm.abs.i32(i32 %x, i1 false)
  %s = mul i32 %a, %y
  ret i32 %s
}

declare i32 @llvm.abs.i32(i32, i1)

declare <2 x i32> @llvm.abs.v2i32(<2 x i32>, i1)

!igc.functions = !{!0, !1, !2, !3, !4, !5, !7, !8}
!0 = !{i32 (i32)* @abs_cmp_user, !6}
!1 = !{<2 x i32> (<2 x i32>)* @abs_vector_cmp_user, !6}
!2 = !{i32 (i32, i32)* @abs_shift_user_through_add, !6}
!3 = !{i32 (i32)* @abs_int_min_poison, !6}
!4 = !{i32 (i32, i32)* @abs_add_user, !6}
!5 = !{i32 (i32, i32)* @abs_mul_user, !6}
!7 = !{i64 (i32)* @abs_zext_user, !6}
!8 = !{i64 (i32)* @abs_sext_user, !6}
!6 = !{}
