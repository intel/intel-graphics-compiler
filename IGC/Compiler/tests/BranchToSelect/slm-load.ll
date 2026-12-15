;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; REQUIRES: regkeys
; RUN: igc_opt --typed-pointers --regkey=BranchToSelectSpeculateSLMLoads=1,BranchToSelectSpeculateMulOnly=1 -igc-branch-to-select -S < %s 2>&1 | FileCheck %s
; RUN: igc_opt --opaque-pointers --regkey=BranchToSelectSpeculateSLMLoads=1,BranchToSelectSpeculateMulOnly=1 -igc-branch-to-select -S < %s 2>&1 | FileCheck %s

; A simple SLM (addrspace 3) load, and a multiply, may be speculated only when the fold
; lets SLM loads batch: the region must put at least two SLM loads in one block.

; Positive: the arm's load and the merge block's load end up in one block, so the arm
; is flattened. The multiply by a constant in the load's address rides along.
define i32 @test_slm_load_batches(i1 %c, i32 %i, i32 addrspace(3)* %p, i32 addrspace(3)* %q) {
; CHECK-LABEL: define i32 @test_slm_load_batches(
; CHECK:         mul i32 %i, 9
; CHECK:         select i1 %c
; CHECK-NOT:     br i1
entry:
  br i1 %c, label %arm, label %merge

arm:                                              ; preds = %entry
  %m = mul i32 %i, 9
  %g = getelementptr i32, i32 addrspace(3)* %p, i32 %m
  %v = load i32, i32 addrspace(3)* %g, align 4
  br label %merge

merge:                                            ; preds = %entry, %arm
  %r = phi i32 [ %v, %arm ], [ 0, %entry ]
  %w = load i32, i32 addrspace(3)* %q, align 4
  %s = add i32 %r, %w
  ret i32 %s
}

; Negative: a lone SLM load gains nothing from being unconditional, so the branch stays.
define i32 @test_lone_slm_load(i1 %c, i32 addrspace(3)* %p) {
; CHECK-LABEL: define i32 @test_lone_slm_load(
; CHECK:         br i1 %c
; CHECK:         load i32
; CHECK:         phi i32
; CHECK-NOT:     select
entry:
  br i1 %c, label %arm, label %merge

arm:                                              ; preds = %entry
  %v = load i32, i32 addrspace(3)* %p, align 4
  br label %merge

merge:                                            ; preds = %entry, %arm
  %r = phi i32 [ %v, %arm ], [ 0, %entry ]
  ret i32 %r
}

; Positive: two SLM loads in the arm itself batch, so the arm is flattened.
define i32 @test_two_slm_loads_in_arm(i1 %c, i32 addrspace(3)* %p, i32 addrspace(3)* %q) {
; CHECK-LABEL: define i32 @test_two_slm_loads_in_arm(
; CHECK:         select i1 %c
; CHECK-NOT:     br i1
entry:
  br i1 %c, label %arm, label %merge

arm:                                              ; preds = %entry
  %a = load i32, i32 addrspace(3)* %p, align 4
  %b = load i32, i32 addrspace(3)* %q, align 4
  %v = add i32 %a, %b
  br label %merge

merge:                                            ; preds = %entry, %arm
  %r = phi i32 [ %v, %arm ], [ 0, %entry ]
  ret i32 %r
}

; Negative: a global-memory load is never speculated, however many there are.
define i32 @test_global_loads_not_speculated(i1 %c, i32 addrspace(1)* %p, i32 addrspace(1)* %q) {
; CHECK-LABEL: define i32 @test_global_loads_not_speculated(
; CHECK:         br i1 %c
; CHECK:         load i32
; CHECK:         load i32
; CHECK:         phi i32
; CHECK-NOT:     select
entry:
  br i1 %c, label %arm, label %merge

arm:                                              ; preds = %entry
  %a = load i32, i32 addrspace(1)* %p, align 4
  %b = load i32, i32 addrspace(1)* %q, align 4
  %v = add i32 %a, %b
  br label %merge

merge:                                            ; preds = %entry, %arm
  %r = phi i32 [ %v, %arm ], [ 0, %entry ]
  ret i32 %r
}

; Positive: the hoisted load plus 11 in the merge block batch 12 loads in one block, the most allowed (MaxBatchedLoads).
define i32 @test_slm_batch_at_limit(i1 %c, i32 addrspace(3)* %p, i32 addrspace(3)* %q) {
; CHECK-LABEL: define i32 @test_slm_batch_at_limit(
; CHECK-NOT:     br i1
; CHECK:         select i1 %c
entry:
  br i1 %c, label %arm, label %merge

arm:                                              ; preds = %entry
  %v = load i32, i32 addrspace(3)* %p, align 4
  br label %merge

merge:                                            ; preds = %entry, %arm
  %r = phi i32 [ %v, %arm ], [ 0, %entry ]
  %g0 = getelementptr i32, i32 addrspace(3)* %q, i32 0
  %w0 = load i32, i32 addrspace(3)* %g0, align 4
  %s0 = add i32 %r, %w0
  %g1 = getelementptr i32, i32 addrspace(3)* %q, i32 1
  %w1 = load i32, i32 addrspace(3)* %g1, align 4
  %s1 = add i32 %s0, %w1
  %g2 = getelementptr i32, i32 addrspace(3)* %q, i32 2
  %w2 = load i32, i32 addrspace(3)* %g2, align 4
  %s2 = add i32 %s1, %w2
  %g3 = getelementptr i32, i32 addrspace(3)* %q, i32 3
  %w3 = load i32, i32 addrspace(3)* %g3, align 4
  %s3 = add i32 %s2, %w3
  %g4 = getelementptr i32, i32 addrspace(3)* %q, i32 4
  %w4 = load i32, i32 addrspace(3)* %g4, align 4
  %s4 = add i32 %s3, %w4
  %g5 = getelementptr i32, i32 addrspace(3)* %q, i32 5
  %w5 = load i32, i32 addrspace(3)* %g5, align 4
  %s5 = add i32 %s4, %w5
  %g6 = getelementptr i32, i32 addrspace(3)* %q, i32 6
  %w6 = load i32, i32 addrspace(3)* %g6, align 4
  %s6 = add i32 %s5, %w6
  %g7 = getelementptr i32, i32 addrspace(3)* %q, i32 7
  %w7 = load i32, i32 addrspace(3)* %g7, align 4
  %s7 = add i32 %s6, %w7
  %g8 = getelementptr i32, i32 addrspace(3)* %q, i32 8
  %w8 = load i32, i32 addrspace(3)* %g8, align 4
  %s8 = add i32 %s7, %w8
  %g9 = getelementptr i32, i32 addrspace(3)* %q, i32 9
  %w9 = load i32, i32 addrspace(3)* %g9, align 4
  %s9 = add i32 %s8, %w9
  %g10 = getelementptr i32, i32 addrspace(3)* %q, i32 10
  %w10 = load i32, i32 addrspace(3)* %g10, align 4
  %s10 = add i32 %s9, %w10
  ret i32 %s10
}

; Negative: the hoisted load plus 12 in the merge block would batch 13 loads in one block, past MaxBatchedLoads, so the
; branch stays.
define i32 @test_slm_batch_over_limit(i1 %c, i32 addrspace(3)* %p, i32 addrspace(3)* %q) {
; CHECK-LABEL: define i32 @test_slm_batch_over_limit(
; CHECK:         br i1 %c
; CHECK:         phi i32
; CHECK-NOT:     select
entry:
  br i1 %c, label %arm, label %merge

arm:                                              ; preds = %entry
  %v = load i32, i32 addrspace(3)* %p, align 4
  br label %merge

merge:                                            ; preds = %entry, %arm
  %r = phi i32 [ %v, %arm ], [ 0, %entry ]
  %g0 = getelementptr i32, i32 addrspace(3)* %q, i32 0
  %w0 = load i32, i32 addrspace(3)* %g0, align 4
  %s0 = add i32 %r, %w0
  %g1 = getelementptr i32, i32 addrspace(3)* %q, i32 1
  %w1 = load i32, i32 addrspace(3)* %g1, align 4
  %s1 = add i32 %s0, %w1
  %g2 = getelementptr i32, i32 addrspace(3)* %q, i32 2
  %w2 = load i32, i32 addrspace(3)* %g2, align 4
  %s2 = add i32 %s1, %w2
  %g3 = getelementptr i32, i32 addrspace(3)* %q, i32 3
  %w3 = load i32, i32 addrspace(3)* %g3, align 4
  %s3 = add i32 %s2, %w3
  %g4 = getelementptr i32, i32 addrspace(3)* %q, i32 4
  %w4 = load i32, i32 addrspace(3)* %g4, align 4
  %s4 = add i32 %s3, %w4
  %g5 = getelementptr i32, i32 addrspace(3)* %q, i32 5
  %w5 = load i32, i32 addrspace(3)* %g5, align 4
  %s5 = add i32 %s4, %w5
  %g6 = getelementptr i32, i32 addrspace(3)* %q, i32 6
  %w6 = load i32, i32 addrspace(3)* %g6, align 4
  %s6 = add i32 %s5, %w6
  %g7 = getelementptr i32, i32 addrspace(3)* %q, i32 7
  %w7 = load i32, i32 addrspace(3)* %g7, align 4
  %s7 = add i32 %s6, %w7
  %g8 = getelementptr i32, i32 addrspace(3)* %q, i32 8
  %w8 = load i32, i32 addrspace(3)* %g8, align 4
  %s8 = add i32 %s7, %w8
  %g9 = getelementptr i32, i32 addrspace(3)* %q, i32 9
  %w9 = load i32, i32 addrspace(3)* %g9, align 4
  %s9 = add i32 %s8, %w9
  %g10 = getelementptr i32, i32 addrspace(3)* %q, i32 10
  %w10 = load i32, i32 addrspace(3)* %g10, align 4
  %s10 = add i32 %s9, %w10
  %g11 = getelementptr i32, i32 addrspace(3)* %q, i32 11
  %w11 = load i32, i32 addrspace(3)* %g11, align 4
  %s11 = add i32 %s10, %w11
  ret i32 %s11
}

; A hoisted load runs on lanes the guard excluded, so its result-asserting metadata and the
; poison flags (nsw, inbounds) on its address computation are dropped.
define i32 @test_hoisted_load_drops_ub_attrs(i1 %c, i32 %i, i32 addrspace(3)* %p, i32 addrspace(3)* %q) {
; CHECK-LABEL: define i32 @test_hoisted_load_drops_ub_attrs(
; CHECK-NOT:     nsw
; CHECK-NOT:     inbounds
; CHECK-NOT:     !range
; CHECK:         select i1 %c
; CHECK-NOT:     br i1
entry:
  br i1 %c, label %arm, label %merge

arm:                                              ; preds = %entry
  %m = mul nsw i32 %i, 9
  %g = getelementptr inbounds i32, i32 addrspace(3)* %p, i32 %m
  %v = load i32, i32 addrspace(3)* %g, align 4, !range !0
  br label %merge

merge:                                            ; preds = %entry, %arm
  %r = phi i32 [ %v, %arm ], [ 0, %entry ]
  %w = load i32, i32 addrspace(3)* %q, align 4
  %s = add i32 %r, %w
  ret i32 %s
}

!0 = !{i32 0, i32 16}

; In one hoisted arm, the load address chain loses inbounds, while a value that only feeds a select keeps nsw.
define i32 @test_hoisted_non_address_keeps_flags(i1 %c, i32 %i, i32 %j, i32 addrspace(3)* %p, i32 addrspace(3)* %q) {
; CHECK-LABEL: define i32 @test_hoisted_non_address_keeps_flags(
; CHECK-NOT:     inbounds
; CHECK:         getelementptr i32, {{.*}} %p, i32 %i
; CHECK:         add nsw i32 %j, 5
; CHECK:         select i1 %c
; CHECK-NOT:     br i1
entry:
  br i1 %c, label %arm, label %merge

arm:                                              ; preds = %entry
  %g = getelementptr inbounds i32, i32 addrspace(3)* %p, i32 %i
  %v = load i32, i32 addrspace(3)* %g, align 4
  %k = add nsw i32 %j, 5
  %t = add i32 %v, %k
  br label %merge

merge:                                            ; preds = %entry, %arm
  %r = phi i32 [ %t, %arm ], [ 0, %entry ]
  %w = load i32, i32 addrspace(3)* %q, align 4
  %s = add i32 %r, %w
  ret i32 %s
}
