;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
; RUN: igc_opt --opaque-pointers -igc-lower-switch-except-jump-table-candidates -S %s | FileCheck %s

; The i64 switch is lowered. Its cases cover all values of %t, so LowerSwitch
; deletes its default block %dead.

; Check that a kept switch in %dead is deleted too.
; CHECK-LABEL: @kept_switch_in_dead_block(
; CHECK-NOT:   switch
; CHECK-NOT:   dead:
; CHECK:       ret void
define void @kept_switch_in_dead_block(i64 %y, i32 %x) {
entry:
  %t = and i64 %y, 1
  switch i64 %t, label %dead [
    i64 0, label %a
    i64 1, label %b
  ]

a:
  br label %exit

b:
  br label %exit

dead:
  switch i32 %x, label %exit [
    i32 0, label %k0
    i32 1, label %k1
    i32 2, label %k0
    i32 3, label %k1
    i32 4, label %k0
    i32 5, label %k1
    i32 6, label %k0
    i32 7, label %k1
  ]

k0:
  br label %exit

k1:
  br label %exit

exit:
  ret void
}

; Check that a kept switch on a value computed in %dead gets an undef or poison condition.
; CHECK-LABEL: @kept_switch_on_dead_value(
; CHECK-NOT:   dead:
; CHECK:       kept:
; CHECK-NEXT:    switch i32 {{undef|poison}}, label %exit [
; CHECK-NEXT:      i32 0, label %k0
; CHECK-NEXT:      i32 1, label %k1
define void @kept_switch_on_dead_value(i64 %y, i32 %x) {
entry:
  %t = and i64 %y, 1
  switch i64 %t, label %dead [
    i64 0, label %a
    i64 1, label %b
  ]

a:
  br label %exit

b:
  br label %exit

dead:
  %c = add i32 %x, 1
  br label %kept

kept:
  switch i32 %c, label %exit [
    i32 0, label %k0
    i32 1, label %k1
    i32 2, label %k0
    i32 3, label %k1
    i32 4, label %k0
    i32 5, label %k1
    i32 6, label %k0
    i32 7, label %k1
  ]

k0:
  br label %exit

k1:
  br label %exit

exit:
  ret void
}
