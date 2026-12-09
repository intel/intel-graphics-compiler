;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
;
; RUN: igc_opt -debugify --igc-promoteint8type -check-debugify -S < %s 2>&1 | FileCheck %s
;
; Promote partitioned byte operations while preserving the ballot, mode and
; helper-lane policy. Unsigned min/max must zero-extend values above 127.
; For exclusive signed min/max, the first participating lane receives the
; byte identity (127/-128), not a truncated i16 identity (-1/0).
; CHECK-NOT: WARNING
; CHECK: CheckModuleDebugify: PASS

define i8 @reduce_sum(i8 %value, i32 %ballot) {
; CHECK-LABEL: define i8 @reduce_sum(
; CHECK: [[EXT:%.*]] = sext i8 %value to i16
; CHECK-NEXT: [[WIDE:%.*]] = call i16 @llvm.genx.GenISA.WavePartitioned.i16(i16 [[EXT]], i8 0, i32 %ballot, i8 0, i32 2)
; CHECK-NEXT: [[RESULT:%.*]] = trunc i16 [[WIDE]] to i8
; CHECK: ret i8 [[RESULT]]
  %result = call i8 @llvm.genx.GenISA.WavePartitioned.i8(i8 %value, i8 0, i32 %ballot, i8 0, i32 2)
  ret i8 %result
}

define i8 @inclusive_sum(i8 %value, i32 %ballot) {
; CHECK-LABEL: define i8 @inclusive_sum(
; CHECK: [[EXT:%.*]] = sext i8 %value to i16
; CHECK-NEXT: [[WIDE:%.*]] = call i16 @llvm.genx.GenISA.WavePartitioned.i16(i16 [[EXT]], i8 0, i32 %ballot, i8 1, i32 2)
; CHECK-NEXT: [[RESULT:%.*]] = trunc i16 [[WIDE]] to i8
; CHECK: ret i8 [[RESULT]]
  %result = call i8 @llvm.genx.GenISA.WavePartitioned.i8(i8 %value, i8 0, i32 %ballot, i8 1, i32 2)
  ret i8 %result
}

define i8 @exclusive_sum(i8 %value, i32 %ballot) {
; CHECK-LABEL: define i8 @exclusive_sum(
; CHECK: [[EXT:%.*]] = sext i8 %value to i16
; CHECK-NEXT: [[WIDE:%.*]] = call i16 @llvm.genx.GenISA.WavePartitioned.i16(i16 [[EXT]], i8 0, i32 %ballot, i8 2, i32 2)
; CHECK-NEXT: [[RESULT:%.*]] = trunc i16 [[WIDE]] to i8
; CHECK: ret i8 [[RESULT]]
  %result = call i8 @llvm.genx.GenISA.WavePartitioned.i8(i8 %value, i8 0, i32 %ballot, i8 2, i32 2)
  ret i8 %result
}

define i8 @reduce_umin(i8 %value, i32 %ballot) {
; CHECK-LABEL: define i8 @reduce_umin(
; CHECK: [[EXT:%.*]] = zext i8 %value to i16
; CHECK-NEXT: [[WIDE:%.*]] = call i16 @llvm.genx.GenISA.WavePartitioned.i16(i16 [[EXT]], i8 2, i32 %ballot, i8 0, i32 2)
; CHECK-NEXT: [[RESULT:%.*]] = trunc i16 [[WIDE]] to i8
; CHECK: ret i8 [[RESULT]]
  %result = call i8 @llvm.genx.GenISA.WavePartitioned.i8(i8 %value, i8 2, i32 %ballot, i8 0, i32 2)
  ret i8 %result
}

define i8 @inclusive_umax(i8 %value, i32 %ballot) {
; CHECK-LABEL: define i8 @inclusive_umax(
; CHECK: [[EXT:%.*]] = zext i8 %value to i16
; CHECK-NEXT: [[WIDE:%.*]] = call i16 @llvm.genx.GenISA.WavePartitioned.i16(i16 [[EXT]], i8 3, i32 %ballot, i8 1, i32 2)
; CHECK-NEXT: [[RESULT:%.*]] = trunc i16 [[WIDE]] to i8
; CHECK: ret i8 [[RESULT]]
  %result = call i8 @llvm.genx.GenISA.WavePartitioned.i8(i8 %value, i8 3, i32 %ballot, i8 1, i32 2)
  ret i8 %result
}

define i8 @exclusive_umin(i8 %value, i32 %ballot) {
; CHECK-LABEL: define i8 @exclusive_umin(
; CHECK: [[EXT:%.*]] = zext i8 %value to i16
; CHECK-NEXT: [[WIDE:%.*]] = call i16 @llvm.genx.GenISA.WavePartitioned.i16(i16 [[EXT]], i8 2, i32 %ballot, i8 2, i32 2)
; CHECK-NEXT: [[RESULT:%.*]] = trunc i16 [[WIDE]] to i8
; CHECK: ret i8 [[RESULT]]
  %result = call i8 @llvm.genx.GenISA.WavePartitioned.i8(i8 %value, i8 2, i32 %ballot, i8 2, i32 2)
  ret i8 %result
}

define i8 @exclusive_imax(i8 %value, i32 %ballot) {
; CHECK-LABEL: define i8 @exclusive_imax(
; CHECK: [[EXT:%.*]] = sext i8 %value to i16
; CHECK-NEXT: [[WIDE:%.*]] = call i16 @llvm.genx.GenISA.WavePartitioned.i16(i16 [[EXT]], i8 5, i32 %ballot, i8 2, i32 2)
; CHECK-NEXT: [[EMPTY:%.*]] = icmp eq i16 [[WIDE]], -32768
; CHECK-NEXT: [[FIXED:%.*]] = select i1 [[EMPTY]], i16 -128, i16 [[WIDE]]
; CHECK-NEXT: [[RESULT:%.*]] = trunc i16 [[FIXED]] to i8
; CHECK: ret i8 [[RESULT]]
  %result = call i8 @llvm.genx.GenISA.WavePartitioned.i8(i8 %value, i8 5, i32 %ballot, i8 2, i32 2)
  ret i8 %result
}

define i8 @exclusive_imin(i8 %value, i32 %ballot) {
; CHECK-LABEL: define i8 @exclusive_imin(
; CHECK: [[EXT:%.*]] = sext i8 %value to i16
; CHECK-NEXT: [[WIDE:%.*]] = call i16 @llvm.genx.GenISA.WavePartitioned.i16(i16 [[EXT]], i8 4, i32 %ballot, i8 2, i32 2)
; CHECK-NEXT: [[EMPTY:%.*]] = icmp eq i16 [[WIDE]], 32767
; CHECK-NEXT: [[FIXED:%.*]] = select i1 [[EMPTY]], i16 127, i16 [[WIDE]]
; CHECK-NEXT: [[RESULT:%.*]] = trunc i16 [[FIXED]] to i8
; CHECK: ret i8 [[RESULT]]
  %result = call i8 @llvm.genx.GenISA.WavePartitioned.i8(i8 %value, i8 4, i32 %ballot, i8 2, i32 2)
  ret i8 %result
}

define i8 @inclusive_imax(i8 %value, i32 %ballot) {
; CHECK-LABEL: define i8 @inclusive_imax(
; CHECK: [[EXT:%.*]] = sext i8 %value to i16
; CHECK-NEXT: [[WIDE:%.*]] = call i16 @llvm.genx.GenISA.WavePartitioned.i16(i16 [[EXT]], i8 5, i32 %ballot, i8 1, i32 2)
; CHECK-NEXT: [[RESULT:%.*]] = trunc i16 [[WIDE]] to i8
; CHECK: ret i8 [[RESULT]]
  %result = call i8 @llvm.genx.GenISA.WavePartitioned.i8(i8 %value, i8 5, i32 %ballot, i8 1, i32 2)
  ret i8 %result
}

define i8 @reduce_imin(i8 %value, i32 %ballot) {
; CHECK-LABEL: define i8 @reduce_imin(
; CHECK: [[EXT:%.*]] = sext i8 %value to i16
; CHECK-NEXT: [[WIDE:%.*]] = call i16 @llvm.genx.GenISA.WavePartitioned.i16(i16 [[EXT]], i8 4, i32 %ballot, i8 0, i32 2)
; CHECK-NEXT: [[RESULT:%.*]] = trunc i16 [[WIDE]] to i8
; CHECK: ret i8 [[RESULT]]
  %result = call i8 @llvm.genx.GenISA.WavePartitioned.i8(i8 %value, i8 4, i32 %ballot, i8 0, i32 2)
  ret i8 %result
}

declare i8 @llvm.genx.GenISA.WavePartitioned.i8(i8, i8, i32, i8, i32)
