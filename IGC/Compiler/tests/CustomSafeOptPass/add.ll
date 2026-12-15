;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2024 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
;
; RUN: igc_opt --opaque-pointers -igc-custom-safe-opt -S < %s | FileCheck %s

; CustomSafeOpt will try to move addition with constant, from
; %1 = add i32 %a, 14
; %2 = add i32 %1, %b
; to
; %1 = add i32 %a, %b
; %2 = add i32 %1, 14

define i32 @test_customsafe_add(i32 %a, i32 %b) {
; CHECK-LABEL: @test_customsafe_add(
; CHECK:    [[TMP1:%.*]] = add i32 [[A:%.*]], [[B:%.*]]
; CHECK:    [[TMP2:%.*]] = add i32 [[TMP1]], 14
; CHECK:    ret i32 [[TMP2]]
;
  %1 = add i32 %a, 14
  %2 = add i32 %1, %b
  ret i32 %2
}

; nuw is propagated only if set on both adds

define i32 @test_customsafe_add_nuw(i32 %a, i32 %b) {
; CHECK-LABEL: @test_customsafe_add_nuw(
; CHECK:    [[TMP1:%.*]] = add nuw i32 [[A:%.*]], [[B:%.*]]
; CHECK:    [[TMP2:%.*]] = add nuw i32 [[TMP1]], 14
; CHECK:    ret i32 [[TMP2]]
;
  %1 = add nuw i32 %a, 14
  %2 = add nuw i32 %1, %b
  ret i32 %2
}

define i32 @test_customsafe_add_no_nuw(i32 %a, i32 %b) {
; CHECK-LABEL: @test_customsafe_add_no_nuw(
; CHECK:    [[TMP1:%.*]] = add i32 [[A:%.*]], [[B:%.*]]
; CHECK:    [[TMP2:%.*]] = add i32 [[TMP1]], 14
; CHECK:    ret i32 [[TMP2]]
;
  %1 = add nuw i32 %a, 14
  %2 = add i32 %1, %b
  ret i32 %2
}

; The reassociation also fires when nsw is set asymmetrically on the two adds
; (no sext GEP index user, see the _gep_index tests below). The resulting adds
; are emitted without nsw (the inner i32 const-add becomes dead code).

define i32 @test_customsafe_add_nsw_1(i32 %a, i32 %b) {
; CHECK-LABEL: @test_customsafe_add_nsw_1(
; CHECK:    [[TMP1:%.*]] = add i32 [[A:%.*]], [[B:%.*]]
; CHECK:    [[TMP2:%.*]] = add i32 [[TMP1]], 14
; CHECK:    ret i32 [[TMP2]]
;
  %1 = add nsw i32 %a, 14
  %2 = add i32 %1, %b
  ret i32 %2
}

define i32 @test_customsafe_add_nsw_2(i32 %a, i32 %b) {
; CHECK-LABEL: @test_customsafe_add_nsw_2(
; CHECK:    [[TMP1:%.*]] = add i32 [[A:%.*]], [[B:%.*]]
; CHECK:    [[TMP2:%.*]] = add i32 [[TMP1]], 14
; CHECK:    ret i32 [[TMP2]]
;
  %1 = add i32 %a, 14
  %2 = add nsw i32 %1, %b
  ret i32 %2
}

; nsw and nuw propagate when both flags are set on both adds.

define i32 @test_customsafe_add_nsw_nuw_both(i32 %a, i32 %b) {
; CHECK-LABEL: @test_customsafe_add_nsw_nuw_both(
; CHECK:    [[TMP1:%.*]] = add nuw nsw i32 [[A:%.*]], [[B:%.*]]
; CHECK:    [[TMP2:%.*]] = add nuw nsw i32 [[TMP1]], 14
; CHECK:    ret i32 [[TMP2]]
;
  %1 = add nuw nsw i32 %a, 14
  %2 = add nuw nsw i32 %1, %b
  ret i32 %2
}

; asymmetric flags: reassociation still applies; output adds carry no flags.

define i32 @test_customsafe_add_nsw_nuw_asymmetric(i32 %a, i32 %b) {
; CHECK-LABEL: @test_customsafe_add_nsw_nuw_asymmetric(
; CHECK:    [[TMP1:%.*]] = add i32 [[A:%.*]], [[B:%.*]]
; CHECK:    [[TMP2:%.*]] = add i32 [[TMP1]], 14
; CHECK:    ret i32 [[TMP2]]
;
  %1 = add nuw nsw i32 %a, 14
  %2 = add nsw i32 %1, %b
  ret i32 %2
}

; nsw on a sign-extended GEP index is kept: no reassociation, since the
; result adds could not carry nsw.

define ptr @test_customsafe_add_nsw_gep_index(ptr %p, i32 %a, i32 %b) {
; CHECK-LABEL: @test_customsafe_add_nsw_gep_index(
; CHECK:    [[TMP1:%.*]] = add nsw i32 [[A:%.*]], -1
; CHECK:    [[TMP2:%.*]] = add nsw i32 [[TMP1]], [[B:%.*]]
; CHECK:    [[TMP3:%.*]] = sext i32 [[TMP2]] to i64
; CHECK:    [[TMP4:%.*]] = getelementptr i32, ptr [[P:%.*]], i64 [[TMP3]]
; CHECK:    ret ptr [[TMP4]]
;
  %1 = add nsw i32 %a, -1
  %2 = add nsw i32 %1, %b
  %3 = sext i32 %2 to i64
  %4 = getelementptr i32, ptr %p, i64 %3
  ret ptr %4
}

; Also kept when the sum has other users besides the GEP index.

define i32 @test_customsafe_add_nsw_gep_index_two_users(ptr %p, i32 %a, i32 %b) {
; CHECK-LABEL: @test_customsafe_add_nsw_gep_index_two_users(
; CHECK:    [[TMP1:%.*]] = add nsw i32 [[A:%.*]], -1
; CHECK:    [[TMP2:%.*]] = add nsw i32 [[TMP1]], [[B:%.*]]
; CHECK:    [[TMP3:%.*]] = sext i32 [[TMP2]] to i64
;
  %1 = add nsw i32 %a, -1
  %2 = add nsw i32 %1, %b
  %3 = sext i32 %2 to i64
  %4 = getelementptr i32, ptr %p, i64 %3
  %5 = load i32, ptr %4
  %6 = add i32 %5, %2
  ret i32 %6
}

; A sext that is not a GEP index does not need nsw: reassociation applies.

define i64 @test_customsafe_add_nsw_sext_no_gep(i32 %a, i32 %b) {
; CHECK-LABEL: @test_customsafe_add_nsw_sext_no_gep(
; CHECK:    [[TMP1:%.*]] = add i32 [[A:%.*]], [[B:%.*]]
; CHECK:    [[TMP2:%.*]] = add i32 [[TMP1]], -1
; CHECK:    [[TMP3:%.*]] = sext i32 [[TMP2]] to i64
; CHECK:    ret i64 [[TMP3]]
;
  %1 = add nsw i32 %a, -1
  %2 = add nsw i32 %1, %b
  %3 = sext i32 %2 to i64
  ret i64 %3
}

; nuw on only one add cannot be kept, so nsw for the sign-extended GEP index is kept: no reassociation.

define ptr @test_customsafe_add_nsw_one_nuw_gep_index(ptr %p, i32 %a, i32 %b) {
; CHECK-LABEL: @test_customsafe_add_nsw_one_nuw_gep_index(
; CHECK:    [[TMP1:%.*]] = add nuw nsw i32 [[A:%.*]], -1
; CHECK:    [[TMP2:%.*]] = add nsw i32 [[TMP1]], [[B:%.*]]
; CHECK:    [[TMP3:%.*]] = sext i32 [[TMP2]] to i64
;
  %1 = add nuw nsw i32 %a, -1
  %2 = add nsw i32 %1, %b
  %3 = sext i32 %2 to i64
  %4 = getelementptr i32, ptr %p, i64 %3
  ret ptr %4
}

; A zero-extended GEP index needs nuw, not nsw: reassociation applies and drops nsw.

define ptr @test_customsafe_add_nsw_zext_gep_index(ptr %p, i32 %a, i32 %b) {
; CHECK-LABEL: @test_customsafe_add_nsw_zext_gep_index(
; CHECK:    [[TMP1:%.*]] = add i32 [[A:%.*]], [[B:%.*]]
; CHECK:    [[TMP2:%.*]] = add i32 [[TMP1]], -1
; CHECK:    [[TMP3:%.*]] = zext i32 [[TMP2]] to i64
; CHECK:    [[TMP4:%.*]] = getelementptr i32, ptr [[P:%.*]], i64 [[TMP3]]
; CHECK:    ret ptr [[TMP4]]
;
  %1 = add nsw i32 %a, -1
  %2 = add nsw i32 %1, %b
  %3 = zext i32 %2 to i64
  %4 = getelementptr i32, ptr %p, i64 %3
  ret ptr %4
}

; Without nsw on the outer add there is nothing to keep: reassociation applies.

define ptr @test_customsafe_add_gep_index_no_nsw(ptr %p, i32 %a, i32 %b) {
; CHECK-LABEL: @test_customsafe_add_gep_index_no_nsw(
; CHECK:    [[TMP1:%.*]] = add i32 [[A:%.*]], [[B:%.*]]
; CHECK:    [[TMP2:%.*]] = add i32 [[TMP1]], -1
; CHECK:    [[TMP3:%.*]] = sext i32 [[TMP2]] to i64
;
  %1 = add nsw i32 %a, -1
  %2 = add i32 %1, %b
  %3 = sext i32 %2 to i64
  %4 = getelementptr i32, ptr %p, i64 %3
  ret ptr %4
}

; Without nsw on the inner add the index is not provably adjacent anyway:
; reassociation applies.

define ptr @test_customsafe_add_gep_index_inner_no_nsw(ptr %p, i32 %a, i32 %b) {
; CHECK-LABEL: @test_customsafe_add_gep_index_inner_no_nsw(
; CHECK:    [[TMP1:%.*]] = add i32 [[A:%.*]], [[B:%.*]]
; CHECK:    [[TMP2:%.*]] = add i32 [[TMP1]], -1
; CHECK:    [[TMP3:%.*]] = sext i32 [[TMP2]] to i64
;
  %1 = add i32 %a, -1
  %2 = add nsw i32 %1, %b
  %3 = sext i32 %2 to i64
  %4 = getelementptr i32, ptr %p, i64 %3
  ret ptr %4
}

; nsw and nuw on both adds survive reassociation, also for a GEP index.

define ptr @test_customsafe_add_nsw_nuw_both_gep_index(ptr %p, i32 %a, i32 %b) {
; CHECK-LABEL: @test_customsafe_add_nsw_nuw_both_gep_index(
; CHECK:    [[TMP1:%.*]] = add nuw nsw i32 [[A:%.*]], [[B:%.*]]
; CHECK:    [[TMP2:%.*]] = add nuw nsw i32 [[TMP1]], 14
; CHECK:    [[TMP3:%.*]] = sext i32 [[TMP2]] to i64
;
  %1 = add nuw nsw i32 %a, 14
  %2 = add nuw nsw i32 %1, %b
  %3 = sext i32 %2 to i64
  %4 = getelementptr i32, ptr %p, i64 %3
  ret ptr %4
}
