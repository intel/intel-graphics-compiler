;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
;
; RUN: igc_opt --opaque-pointers -igc-legalization -S < %s | FileCheck %s

; The emitter cannot insert into a <N x i1>, so the compare takes shuffled operands,
; which the same pass then lowers to extracts and inserts.
define <4 x i32> @shuffle_of_icmp(<8 x i32> %lhs, <8 x i32> %rhs, <4 x i32> %true_value, <4 x i32> %false_value) {
; CHECK-LABEL: define <4 x i32> @shuffle_of_icmp(
; CHECK-NEXT:    [[L4:%.*]] = extractelement <8 x i32> %lhs, i32 4
; CHECK-NEXT:    [[L_HI0:%.*]] = insertelement <4 x i32> undef, i32 [[L4]], i32 0
; CHECK-NEXT:    [[L5:%.*]] = extractelement <8 x i32> %lhs, i32 5
; CHECK-NEXT:    [[L_HI1:%.*]] = insertelement <4 x i32> [[L_HI0]], i32 [[L5]], i32 1
; CHECK-NEXT:    [[L6:%.*]] = extractelement <8 x i32> %lhs, i32 6
; CHECK-NEXT:    [[L_HI2:%.*]] = insertelement <4 x i32> [[L_HI1]], i32 [[L6]], i32 2
; CHECK-NEXT:    [[L7:%.*]] = extractelement <8 x i32> %lhs, i32 7
; CHECK-NEXT:    [[L_HI:%.*]] = insertelement <4 x i32> [[L_HI2]], i32 [[L7]], i32 3
; CHECK-NEXT:    [[R4:%.*]] = extractelement <8 x i32> %rhs, i32 4
; CHECK-NEXT:    [[R_HI0:%.*]] = insertelement <4 x i32> undef, i32 [[R4]], i32 0
; CHECK-NEXT:    [[R5:%.*]] = extractelement <8 x i32> %rhs, i32 5
; CHECK-NEXT:    [[R_HI1:%.*]] = insertelement <4 x i32> [[R_HI0]], i32 [[R5]], i32 1
; CHECK-NEXT:    [[R6:%.*]] = extractelement <8 x i32> %rhs, i32 6
; CHECK-NEXT:    [[R_HI2:%.*]] = insertelement <4 x i32> [[R_HI1]], i32 [[R6]], i32 2
; CHECK-NEXT:    [[R7:%.*]] = extractelement <8 x i32> %rhs, i32 7
; CHECK-NEXT:    [[R_HI:%.*]] = insertelement <4 x i32> [[R_HI2]], i32 [[R7]], i32 3
; CHECK-NEXT:    [[CMP:%.*]] = icmp slt <4 x i32> [[L_HI]], [[R_HI]]
; CHECK-NEXT:    [[SEL:%.*]] = select <4 x i1> [[CMP]], <4 x i32> %true_value, <4 x i32> %false_value
; CHECK-NEXT:    ret <4 x i32> [[SEL]]
  %cmp = icmp slt <8 x i32> %lhs, %rhs
  %shuffled_cmp = shufflevector <8 x i1> %cmp, <8 x i1> poison, <4 x i32> <i32 4, i32 5, i32 6, i32 7>
  %sel = select <4 x i1> %shuffled_cmp, <4 x i32> %true_value, <4 x i32> %false_value, !vectorized !2
  ret <4 x i32> %sel
}

; Each shuffle of a shared compare gets its own compare, and the wide compare goes with its last user.
define <4 x i32> @shuffles_of_shared_icmp(<8 x i32> %lhs, <8 x i32> %rhs, <4 x i32> %true_value, <4 x i32> %false_value) {
; CHECK-LABEL: define <4 x i32> @shuffles_of_shared_icmp(
; CHECK-NOT:     icmp slt <8 x i32>
; CHECK:         [[CMP_LO:%.*]] = icmp slt <4 x i32>
; CHECK:         [[CMP_HI:%.*]] = icmp slt <4 x i32>
; CHECK:         select <4 x i1> [[CMP_LO]]
; CHECK:         select <4 x i1> [[CMP_HI]]
  %cmp = icmp slt <8 x i32> %lhs, %rhs
  %lo_cmp = shufflevector <8 x i1> %cmp, <8 x i1> poison, <4 x i32> <i32 0, i32 1, i32 2, i32 3>
  %hi_cmp = shufflevector <8 x i1> %cmp, <8 x i1> poison, <4 x i32> <i32 4, i32 5, i32 6, i32 7>
  %lo_sel = select <4 x i1> %lo_cmp, <4 x i32> %true_value, <4 x i32> %false_value, !vectorized !2
  %hi_sel = select <4 x i1> %hi_cmp, <4 x i32> %true_value, <4 x i32> %false_value, !vectorized !2
  %sum = add <4 x i32> %lo_sel, %hi_sel
  ret <4 x i32> %sum
}

; An fcmp keeps its fast-math flags.
define <4 x i32> @shuffle_of_fcmp(<8 x float> %lhs, <8 x float> %rhs, <4 x i32> %true_value, <4 x i32> %false_value) {
; CHECK-LABEL: define <4 x i32> @shuffle_of_fcmp(
; CHECK:         [[CMP:%.*]] = fcmp nnan olt <4 x float>
; CHECK-NEXT:    [[SEL:%.*]] = select <4 x i1> [[CMP]], <4 x i32> %true_value, <4 x i32> %false_value
; CHECK-NEXT:    ret <4 x i32> [[SEL]]
  %cmp = fcmp nnan olt <8 x float> %lhs, %rhs
  %shuffled_cmp = shufflevector <8 x i1> %cmp, <8 x i1> poison, <4 x i32> <i32 4, i32 5, i32 6, i32 7>
  %sel = select <4 x i1> %shuffled_cmp, <4 x i32> %true_value, <4 x i32> %false_value, !vectorized !2
  ret <4 x i32> %sel
}

!igc.functions = !{!0, !4, !3}

!0 = !{ptr @shuffle_of_icmp, !1}
!4 = !{ptr @shuffles_of_shared_icmp, !1}
!3 = !{ptr @shuffle_of_fcmp, !1}
!1 = !{}
!2 = !{!"vectorized"}
