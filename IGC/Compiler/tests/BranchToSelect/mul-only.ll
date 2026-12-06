;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================


; REQUIRES: regkeys
; RUN: igc_opt --typed-pointers --regkey=BranchToSelectSpeculateMulOnly=1 -igc-branch-to-select -S < %s 2>&1 | FileCheck %s
; RUN: igc_opt --typed-pointers --regkey=BranchToSelectSpeculateMulOnly=1,BranchToSelectMulOnlyMaxFunctionInsts=1 -igc-branch-to-select -S < %s 2>&1 | FileCheck %s --check-prefix=SMALL
; RUN: igc_opt --opaque-pointers --regkey=BranchToSelectSpeculateMulOnly=1 -igc-branch-to-select -S < %s 2>&1 | FileCheck %s
; RUN: igc_opt --opaque-pointers --regkey=BranchToSelectSpeculateMulOnly=1,BranchToSelectMulOnlyMaxFunctionInsts=1 -igc-branch-to-select -S < %s 2>&1 | FileCheck %s --check-prefix=SMALL

; Folds of a region that hoists a 32-bit multiply by a constant but no SLM load. They need
; BranchToSelectSpeculateMulOnly, a DEBUG_ONLY key, hence REQUIRES: regkeys.

; A 32-bit multiply by a constant is one mul (or a mad), so a multiply-only region folds.
define i32 @test_speculate_i32_mul_const(i1 %c, i32 %a) {
; CHECK-LABEL: define i32 @test_speculate_i32_mul_const(
; CHECK-NOT:     br i1
; CHECK:         mul i32 %a, 9
; CHECK:         select i1 %c
entry:
  br i1 %c, label %arm, label %merge

arm:                                              ; preds = %entry
  %v = mul i32 %a, 9
  br label %merge

merge:                                            ; preds = %entry, %arm
  %r = phi i32 [ %v, %arm ], [ %a, %entry ]
  ret i32 %r
}

; A multiply-hoisting fold may add at most two selects; three differing merge PHIs stay a branch.
define i32 @test_no_speculate_mul_too_many_selects(i1 %c, i32 %a, i32 %b, i32 %d) {
; CHECK-LABEL: define i32 @test_no_speculate_mul_too_many_selects(
; CHECK:         br i1 %c
; CHECK:         mul i32 %a, 9
; CHECK-NOT:     select
entry:
  br i1 %c, label %arm, label %merge

arm:                                              ; preds = %entry
  %v = mul i32 %a, 9
  %w = add i32 %v, %b
  %x = add i32 %v, %d
  br label %merge

merge:                                            ; preds = %entry, %arm
  %r1 = phi i32 [ %v, %arm ], [ %a, %entry ]
  %r2 = phi i32 [ %w, %arm ], [ %b, %entry ]
  %r3 = phi i32 [ %x, %arm ], [ %d, %entry ]
  %s = add i32 %r1, %r2
  %u = add i32 %s, %r3
  ret i32 %u
}

; A multiply-only fold is only done in a function of at most BranchToSelectMulOnlyMaxFunctionInsts instructions
; (3000 by default), so it folds. A limit of 1 makes this small function too large, so the branch stays.
define i32 @test_mul_function_size_limit(i1 %c, i32 %a) {
; CHECK-LABEL: define i32 @test_mul_function_size_limit(
; CHECK:         select i1 %c
; SMALL-LABEL: define i32 @test_mul_function_size_limit(
; SMALL:         br i1 %c
; SMALL:         mul i32 %a, 9
; SMALL-NOT:     select
entry:
  br i1 %c, label %arm, label %merge

arm:                                              ; preds = %entry
  %v = mul i32 %a, 9
  br label %merge

merge:                                            ; preds = %entry, %arm
  %r = phi i32 [ %v, %arm ], [ %a, %entry ]
  ret i32 %r
}

; The select limit counts a merge PHI only if its two sides still differ after a shared pad's own PHI is peeled, as
; the fold itself does. Here %r1-%r3 become equal once the pad is peeled, so only %r4 needs a select and the region folds.
define i32 @test_mul_select_cap_peels_shared_pad(i1 %c0, i1 %c1, i32 %a, i32 %b, i32 %d, i32 %e, i32 %x) {
; CHECK-LABEL: define i32 @test_mul_select_cap_peels_shared_pad(
; CHECK:         mul i32 %x, 9
; CHECK:         select i1 %c1, i32 %a
entry:
  br i1 %c0, label %cont, label %pad

cont:                                             ; preds = %entry
  br i1 %c1, label %pad, label %inb

pad:                                              ; preds = %entry, %cont
  %p1 = phi i32 [ %a, %entry ], [ %b, %cont ]
  %p2 = phi i32 [ %a, %entry ], [ %d, %cont ]
  %p3 = phi i32 [ %a, %entry ], [ %e, %cont ]
  br label %merge

inb:                                              ; preds = %cont
  %v = mul i32 %x, 9
  br label %merge

merge:                                            ; preds = %pad, %inb
  %r1 = phi i32 [ %p1, %pad ], [ %b, %inb ]
  %r2 = phi i32 [ %p2, %pad ], [ %d, %inb ]
  %r3 = phi i32 [ %p3, %pad ], [ %e, %inb ]
  %r4 = phi i32 [ %a, %pad ], [ %v, %inb ]
  %s1 = add i32 %r1, %r2
  %s2 = add i32 %s1, %r3
  %s3 = add i32 %s2, %r4
  ret i32 %s3
}
