;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
;
; RUN: igc_opt --opaque-pointers -FCmpPaternMatch -S < %s | FileCheck %s
; ------------------------------------------------
; FCmpPaternMatch
; ------------------------------------------------

; +0.0 has all bits zero, so bits == 0 is !%c and the select uses %c with swapped values.
define i32 @pos_zero(float %a, float %b, i32 %x, i32 %y) {
; CHECK-LABEL: @pos_zero(
; CHECK: select i1 %c, i32 %y, i32 %x
  %c = fcmp olt float %a, %b
  %s = select i1 %c, float 1.0, float 0.0
  %bits = bitcast float %s to i32
  %z = icmp eq i32 %bits, 0
  %r = select i1 %z, i32 %x, i32 %y
  ret i32 %r
}

; -0.0 is 0x80000000, so bits == 0 is false for both values. The select must keep the compare.
define i32 @neg_zero_false_value(float %a, float %b, i32 %x, i32 %y) {
; CHECK-LABEL: @neg_zero_false_value(
; CHECK: select i1 %z, i32 %x, i32 %y
  %c = fcmp olt float %a, %b
  %s = select i1 %c, float 1.0, float -0.0
  %bits = bitcast float %s to i32
  %z = icmp eq i32 %bits, 0
  %r = select i1 %z, i32 %x, i32 %y
  ret i32 %r
}

; -0.0 as the true value. The select must keep the compare.
define i32 @neg_zero_true_value(float %a, float %b, i32 %x, i32 %y) {
; CHECK-LABEL: @neg_zero_true_value(
; CHECK: select i1 %z, i32 %x, i32 %y
  %c = fcmp olt float %a, %b
  %s = select i1 %c, float -0.0, float 1.0
  %bits = bitcast float %s to i32
  %z = icmp eq i32 %bits, 0
  %r = select i1 %z, i32 %x, i32 %y
  ret i32 %r
}

; The icmp is a value operand of an i1 select, not its condition. The select's
; condition must not be replaced.
define i32 @icmp_ne_as_select_value(float %a, i1 %p, i32 %x) {
; CHECK-LABEL: @icmp_ne_as_select_value(
; CHECK: %ne = icmp ne i32 %bits, 0
; CHECK: select i1 %p, i1 %ne, i1 %gt
  %c = fcmp olt float %a, 8.0
  %s = select i1 %c, float 1.0, float 0.0
  %bits = bitcast float %s to i32
  %ne = icmp ne i32 %bits, 0
  %gt = icmp sgt i32 %x, 5
  %r = select i1 %p, i1 %ne, i1 %gt
  %z = zext i1 %r to i32
  ret i32 %z
}

; Same with icmp eq: neither the condition nor the order of the select values
; may change.
define i32 @icmp_eq_as_select_value(float %a, i1 %p, i32 %x) {
; CHECK-LABEL: @icmp_eq_as_select_value(
; CHECK: %eq = icmp eq i32 %bits, 0
; CHECK: select i1 %p, i1 %eq, i1 %gt
  %c = fcmp olt float %a, 8.0
  %s = select i1 %c, float 1.0, float 0.0
  %bits = bitcast float %s to i32
  %eq = icmp eq i32 %bits, 0
  %gt = icmp sgt i32 %x, 5
  %r = select i1 %p, i1 %eq, i1 %gt
  %z = zext i1 %r to i32
  ret i32 %z
}

; The icmp is both the condition and the true value. Only the condition use may
; be rewritten.
define i1 @icmp_as_select_cond_and_value(float %a, i1 %q) {
; CHECK-LABEL: @icmp_as_select_cond_and_value(
; CHECK: select i1 %c, i1 %ne, i1 %q
  %c = fcmp olt float %a, 8.0
  %s = select i1 %c, float 1.0, float 0.0
  %bits = bitcast float %s to i32
  %ne = icmp ne i32 %bits, 0
  %r = select i1 %ne, i1 %ne, i1 %q
  ret i1 %r
}

; Conditional branch on the icmp is still rewritten.
define i32 @icmp_eq_branch(float %a, i32 %x, i32 %y) {
; CHECK-LABEL: @icmp_eq_branch(
; CHECK: br i1 %c, label %f, label %t
entry:
  %c = fcmp olt float %a, 8.0
  %s = select i1 %c, float 1.0, float 0.0
  %bits = bitcast float %s to i32
  %z = icmp eq i32 %bits, 0
  br i1 %z, label %t, label %f
t:
  ret i32 %x
f:
  ret i32 %y
}
