;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; RUN: igc_opt --typed-pointers -igc-branch-to-select -S < %s 2>&1 | FileCheck %s
; RUN: igc_opt --opaque-pointers -igc-branch-to-select -S < %s 2>&1 | FileCheck %s

; With the speculation regkeys at their defaults (off), only the earlier behavior remains: a <=16-bit multiply is
; speculated, while a 32-bit multiply by a constant and an SLM load keep their branch.

define i16 @test_default_speculates_i16_mul(i1 %c, i16 %a, i16 %b) {
; CHECK-LABEL: define i16 @test_default_speculates_i16_mul(
; CHECK-NOT:     br i1
; CHECK:         select i1 %c
entry:
  br i1 %c, label %arm, label %merge

arm:                                              ; preds = %entry
  %v = mul i16 %a, %b
  br label %merge

merge:                                            ; preds = %entry, %arm
  %r = phi i16 [ %v, %arm ], [ %a, %entry ]
  ret i16 %r
}

define i32 @test_default_keeps_i32_mul_const(i1 %c, i32 %a) {
; CHECK-LABEL: define i32 @test_default_keeps_i32_mul_const(
; CHECK:         br i1 %c
; CHECK:         mul i32 %a, 9
; CHECK-NOT:     select
entry:
  br i1 %c, label %arm, label %merge

arm:                                              ; preds = %entry
  %v = mul i32 %a, 9
  br label %merge

merge:                                            ; preds = %entry, %arm
  %r = phi i32 [ %v, %arm ], [ %a, %entry ]
  ret i32 %r
}

define i32 @test_default_keeps_slm_loads(i1 %c, i32 addrspace(3)* %p, i32 addrspace(3)* %q) {
; CHECK-LABEL: define i32 @test_default_keeps_slm_loads(
; CHECK:         br i1 %c
; CHECK:         load i32
; CHECK:         load i32
; CHECK-NOT:     select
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
