;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
; REQUIRES: regkeys
; RUN: igc_opt -igc-hoist-congruent-phi --regkey CodeSinkingMinSize=0 -S < %s | FileCheck %s

; extractvalue instructions that differ only in their indices are not congruent.

define i32 @test(i1 %cond, { i32, i32 } %agg) {
; CHECK-LABEL: @test(
; CHECK:       [[LO:%.*]] = extractvalue { i32, i32 } %agg, 0
; CHECK:       [[HI:%.*]] = extractvalue { i32, i32 } %agg, 1
; CHECK:       exit:
; CHECK-NEXT:    [[R:%.*]] = phi i32 [ [[HI]], %bb1 ], [ [[LO]], %bb2 ]
; CHECK-NEXT:    ret i32 [[R]]
entry:
  %lo = extractvalue { i32, i32 } %agg, 0
  %hi = extractvalue { i32, i32 } %agg, 1
  br i1 %cond, label %bb1, label %bb2

bb1:
  br label %exit

bb2:
  br label %exit

exit:
  %r = phi i32 [ %hi, %bb1 ], [ %lo, %bb2 ]
  ret i32 %r
}

define i32 @test_operands(i1 %cond, { i32, i32 } %agg, i32 %x) {
; CHECK-LABEL: @test_operands(
; CHECK:       bb1:
; CHECK-NEXT:    [[HI:%.*]] = extractvalue { i32, i32 } %agg, 1
; CHECK-NEXT:    [[ADD_HI:%.*]] = add i32 [[HI]], %x
; CHECK:       bb2:
; CHECK-NEXT:    [[LO:%.*]] = extractvalue { i32, i32 } %agg, 0
; CHECK-NEXT:    [[ADD_LO:%.*]] = add i32 [[LO]], %x
; CHECK:       exit:
; CHECK-NEXT:    [[R:%.*]] = phi i32 [ [[ADD_HI]], %bb1 ], [ [[ADD_LO]], %bb2 ]
; CHECK-NEXT:    ret i32 [[R]]
entry:
  br i1 %cond, label %bb1, label %bb2

bb1:
  %hi = extractvalue { i32, i32 } %agg, 1
  %add.hi = add i32 %hi, %x
  br label %exit

bb2:
  %lo = extractvalue { i32, i32 } %agg, 0
  %add.lo = add i32 %lo, %x
  br label %exit

exit:
  %r = phi i32 [ %add.hi, %bb1 ], [ %add.lo, %bb2 ]
  ret i32 %r
}
