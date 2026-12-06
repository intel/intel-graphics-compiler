;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; REQUIRES: llvm-16-plus
; RUN: igc_opt --opaque-pointers -igc-int-type-legalizer -S < %s | FileCheck %s

; A scalar zext source that is exactly one chunk wide is used as the low chunk
; directly instead of being extracted from.

target datalayout = "e-n8:16:32"

define <4 x i32> @test_zext_i32_to_i128(i32 %x) {
; CHECK-LABEL: @test_zext_i32_to_i128(
; CHECK:    [[V0:%.*]] = insertelement <4 x i32> undef, i32 %x, i32 0
; CHECK:    [[V1:%.*]] = insertelement <4 x i32> [[V0]], i32 0, i32 1
; CHECK:    [[V2:%.*]] = insertelement <4 x i32> [[V1]], i32 0, i32 2
; CHECK:    [[V3:%.*]] = insertelement <4 x i32> [[V2]], i32 0, i32 3
; CHECK:    ret <4 x i32> [[V3]]
  %z = zext i32 %x to i128
  %v = bitcast i128 %z to <4 x i32>
  ret <4 x i32> %v
}

define <4 x i32> @test_zext_i16_to_i128(i16 %x) {
; CHECK-LABEL: @test_zext_i16_to_i128(
; CHECK:    [[V0:%.*]] = insertelement <8 x i16> undef, i16 %x, i32 0
; CHECK:    [[V1:%.*]] = insertelement <8 x i16> [[V0]], i16 0, i32 1
; CHECK:    [[V7:%.*]] = insertelement <8 x i16> {{%.*}}, i16 0, i32 7
; CHECK:    [[BC:%.*]] = bitcast <8 x i16> [[V7]] to <4 x i32>
; CHECK:    ret <4 x i32> [[BC]]
  %z = zext i16 %x to i128
  %v = bitcast i128 %z to <4 x i32>
  ret <4 x i32> %v
}

; mul_hi(ulong, (ulong)uint) shape produced by LLVM's high-half multiply fold.
define i64 @test_mul_hi_zext_i32(i64 %a, i32 %b) {
; CHECK-LABEL: @test_mul_hi_zext_i32(
; CHECK:    [[B0:%.*]] = insertelement <4 x i32> undef, i32 %b, i32 0
; CHECK:    [[B1:%.*]] = insertelement <4 x i32> [[B0]], i32 0, i32 1
; CHECK:    [[B2:%.*]] = insertelement <4 x i32> [[B1]], i32 0, i32 2
; CHECK:    [[B3:%.*]] = insertelement <4 x i32> [[B2]], i32 0, i32 3
; CHECK:    call i32 @llvm.genx.GenISA.umulH.i32(
; CHECK-NOT: i128
; CHECK:    ret i64
  %za = zext i64 %a to i128
  %zb = zext i32 %b to i128
  %m = mul i128 %za, %zb
  %s = lshr i128 %m, 64
  %t = trunc i128 %s to i64
  ret i64 %t
}
