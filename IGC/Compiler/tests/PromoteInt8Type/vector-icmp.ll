;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
;
; RUN: igc_opt --igc-promoteint8type -S < %s 2>&1 | FileCheck %s
; ------------------------------------------------
; PromoteInt8Type : vector icmp
; ------------------------------------------------

; A vector i8 compare is widened element by element, not to a single i16.

define <8 x i1> @test_vector_icmp_eq(<8 x i8> %src) {
; CHECK-LABEL: @test_vector_icmp_eq(
; CHECK:    [[B2S:%.*]] = zext <8 x i8> %src to <8 x i16>
; CHECK:    [[CMP:%.*]] = icmp eq <8 x i16> [[B2S]], zeroinitializer
; CHECK:    ret <8 x i1> [[CMP]]
;
  %cmp = icmp eq <8 x i8> %src, zeroinitializer
  ret <8 x i1> %cmp
}

define <4 x i1> @test_vector_icmp_slt(<4 x i8> %src1, <4 x i8> %src2) {
; CHECK-LABEL: @test_vector_icmp_slt(
; CHECK:    [[B2S:%.*]] = sext <4 x i8> %src1 to <4 x i16>
; CHECK:    [[B2S1:%.*]] = sext <4 x i8> %src2 to <4 x i16>
; CHECK:    [[CMP:%.*]] = icmp slt <4 x i16> [[B2S]], [[B2S1]]
; CHECK:    ret <4 x i1> [[CMP]]
;
  %cmp = icmp slt <4 x i8> %src1, %src2
  ret <4 x i1> %cmp
}
