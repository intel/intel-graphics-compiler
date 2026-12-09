;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
;
; RUN: igc_opt --half-promotion -S < %s | FileCheck %s
;
; Partitioned half operations follow the same f32 promotion as WaveAll and
; WavePrefix. Check reduce and both scans, preserving the dynamic ballot and
; helper-lane mode. The final conversion restores the original half result.

define half @reduce(half %value, i32 %ballot) {
; CHECK-LABEL: define half @reduce(
; CHECK-NEXT: [[EXT:%.*]] = fpext half %value to float
; CHECK-NEXT: [[WIDE:%.*]] = call float @llvm.genx.GenISA.WavePartitioned.f32(float [[EXT]], i8 9, i32 %ballot, i8 0, i32 2)
; CHECK-NEXT: [[RESULT:%.*]] = fptrunc float [[WIDE]] to half
; CHECK-NEXT: ret half [[RESULT]]
  %result = call half @llvm.genx.GenISA.WavePartitioned.f16(half %value, i8 9, i32 %ballot, i8 0, i32 2)
  ret half %result
}

define half @inclusive(half %value, i32 %ballot) {
; CHECK-LABEL: define half @inclusive(
; CHECK-NEXT: [[EXT:%.*]] = fpext half %value to float
; CHECK-NEXT: [[WIDE:%.*]] = call float @llvm.genx.GenISA.WavePartitioned.f32(float [[EXT]], i8 9, i32 %ballot, i8 1, i32 2)
; CHECK-NEXT: [[RESULT:%.*]] = fptrunc float [[WIDE]] to half
; CHECK-NEXT: ret half [[RESULT]]
  %result = call half @llvm.genx.GenISA.WavePartitioned.f16(half %value, i8 9, i32 %ballot, i8 1, i32 2)
  ret half %result
}

define half @exclusive(half %value, i32 %ballot) {
; CHECK-LABEL: define half @exclusive(
; CHECK-NEXT: [[EXT:%.*]] = fpext half %value to float
; CHECK-NEXT: [[WIDE:%.*]] = call float @llvm.genx.GenISA.WavePartitioned.f32(float [[EXT]], i8 9, i32 %ballot, i8 2, i32 2)
; CHECK-NEXT: [[RESULT:%.*]] = fptrunc float [[WIDE]] to half
; CHECK-NEXT: ret half [[RESULT]]
  %result = call half @llvm.genx.GenISA.WavePartitioned.f16(half %value, i8 9, i32 %ballot, i8 2, i32 2)
  ret half %result
}

declare half @llvm.genx.GenISA.WavePartitioned.f16(half, i8, i32, i8, i32)
