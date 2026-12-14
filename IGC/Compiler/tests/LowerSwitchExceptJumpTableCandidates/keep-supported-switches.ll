;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
; RUN: igc_opt --opaque-pointers -igc-lower-switch-except-jump-table-candidates -S %s | FileCheck %s

; Check that switches that can become jump tables are kept: on 8, 16 or 32-bit
; values, with at least 4 ranges of cases with their own destination, which
; take at least 10% of the table. The other switches are lowered.

; CHECK-LABEL: @keep_i8(
; CHECK:       switch i8 %x
define i32 @keep_i8(i8 %x) {
entry:
  switch i8 %x, label %exit [
    i8 0, label %a
    i8 1, label %b
    i8 2, label %a
    i8 3, label %b
    i8 4, label %a
    i8 5, label %b
    i8 6, label %a
    i8 7, label %b
  ]

a:
  br label %exit

b:
  br label %exit

exit:
  %r = phi i32 [ 0, %entry ], [ 1, %a ], [ 2, %b ]
  ret i32 %r
}

; CHECK-LABEL: @keep_i16(
; CHECK:       switch i16 %x
define i32 @keep_i16(i16 %x) {
entry:
  switch i16 %x, label %exit [
    i16 0, label %a
    i16 1, label %b
    i16 2, label %a
    i16 3, label %b
    i16 4, label %a
    i16 5, label %b
    i16 6, label %a
    i16 7, label %b
  ]

a:
  br label %exit

b:
  br label %exit

exit:
  %r = phi i32 [ 0, %entry ], [ 1, %a ], [ 2, %b ]
  ret i32 %r
}

; CHECK-LABEL: @keep_i32(
; CHECK:       switch i32 %x
define i32 @keep_i32(i32 %x) {
entry:
  switch i32 %x, label %exit [
    i32 0, label %a
    i32 1, label %b
    i32 2, label %a
    i32 3, label %b
    i32 4, label %a
    i32 5, label %b
    i32 6, label %a
    i32 7, label %b
  ]

a:
  br label %exit

b:
  br label %exit

exit:
  %r = phi i32 [ 0, %entry ], [ 1, %a ], [ 2, %b ]
  ret i32 %r
}

; CHECK-LABEL: @lower_i64(
; CHECK-NOT:   switch
; CHECK:       icmp
; CHECK-NOT:   switch
define i32 @lower_i64(i64 %x) {
entry:
  switch i64 %x, label %exit [
    i64 0, label %a
    i64 1, label %b
    i64 2, label %a
    i64 3, label %b
    i64 4, label %a
    i64 5, label %b
    i64 6, label %a
    i64 7, label %b
  ]

a:
  br label %exit

b:
  br label %exit

exit:
  %r = phi i32 [ 0, %entry ], [ 1, %a ], [ 2, %b ]
  ret i32 %r
}

; CHECK-LABEL: @lower_i24(
; CHECK-NOT:   switch
; CHECK:       icmp
; CHECK-NOT:   switch
define i32 @lower_i24(i24 %x) {
entry:
  switch i24 %x, label %exit [
    i24 0, label %a
    i24 1, label %b
    i24 2, label %a
    i24 3, label %b
    i24 4, label %a
    i24 5, label %b
    i24 6, label %a
    i24 7, label %b
  ]

a:
  br label %exit

b:
  br label %exit

exit:
  %r = phi i32 [ 0, %entry ], [ 1, %a ], [ 2, %b ]
  ret i32 %r
}

; Cases 0 and 1 go to the same block: 3 ranges.
; CHECK-LABEL: @lower_3_ranges(
; CHECK-NOT:   switch
; CHECK:       icmp
; CHECK-NOT:   switch
define i32 @lower_3_ranges(i32 %x) {
entry:
  switch i32 %x, label %exit [
    i32 0, label %a
    i32 1, label %a
    i32 2, label %b
    i32 3, label %a
  ]

a:
  br label %exit

b:
  br label %exit

exit:
  %r = phi i32 [ 0, %entry ], [ 1, %a ], [ 2, %b ]
  ret i32 %r
}

; 6 ranges in a table of 61 entries.
; CHECK-LABEL: @lower_61_entries(
; CHECK-NOT:   switch
; CHECK:       icmp
; CHECK-NOT:   switch
define i32 @lower_61_entries(i32 %x) {
entry:
  switch i32 %x, label %exit [
    i32 0, label %a
    i32 1, label %b
    i32 2, label %a
    i32 3, label %b
    i32 4, label %a
    i32 60, label %b
  ]

a:
  br label %exit

b:
  br label %exit

exit:
  %r = phi i32 [ 0, %entry ], [ 1, %a ], [ 2, %b ]
  ret i32 %r
}
