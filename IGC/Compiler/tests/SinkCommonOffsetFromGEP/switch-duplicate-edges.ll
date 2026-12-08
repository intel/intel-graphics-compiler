;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
; RUN: igc_opt --opaque-pointers -igc-sink-gep-constant -S %s | FileCheck %s

; Check that the phi of the common base has an entry for each edge when two
; cases of a switch go to the same block.

; CHECK-LABEL: @test(
; CHECK:       merge:
; CHECK:         [[BASE:%.*]] = phi ptr [ %base, %entry ], [ %base, %entry ], [ %other, %alternate ]
; CHECK-DAG:     getelementptr i32, ptr [[BASE]], i64 0
; CHECK-DAG:     getelementptr i32, ptr [[BASE]], i64 1

define i32 @test(i32 %selector, ptr %base, ptr %other) {
entry:
  %first = getelementptr i32, ptr %base, i64 0
  %second = getelementptr i32, ptr %base, i64 1
  switch i32 %selector, label %alternate [
    i32 0, label %merge
    i32 1, label %merge
  ]

alternate:
  %third = getelementptr i32, ptr %other, i64 0
  %fourth = getelementptr i32, ptr %other, i64 1
  br label %merge

merge:
  %left = phi ptr [ %first, %entry ], [ %first, %entry ], [ %third, %alternate ]
  %right = phi ptr [ %second, %entry ], [ %second, %entry ], [ %fourth, %alternate ]
  %value1 = load i32, ptr %left
  %value2 = load i32, ptr %right
  %sum = add i32 %value1, %value2
  ret i32 %sum
}
