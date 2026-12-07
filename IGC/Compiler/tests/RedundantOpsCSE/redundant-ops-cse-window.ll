;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

target datalayout = "e-p:32:32:32-p1:64:64:64-p2:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:32:32-f32:32:32-f64:32:32-v64:32:32-v128:32:32-a0:0:32-n8:16:32-S32"
target triple = "dxil-ms-dx"

; REQUIRES: regkeys

; Distance window edges: a duplicate exactly MaxDist instructions away is
; merged, one further away is not, and a match is still found after the
; window has slid past an earlier identical instruction.
; RUN: igc_opt --opaque-pointers -platformPtl -redundant-ops-cse -regkey EnableRedundantOpsCSE=1 -regkey EnableRedundantOpsCrossBBCSE=1 -regkey RedundantOpsIntraBBMaxDist=3 -regkey RedundantOpsCrossBBMaxDist=3 -S %s | FileCheck %s

; Intra-BB: %a2 is exactly 3 instructions after %a1, so it is merged.
define i64 @intra_at_max_dist(i64 %x) {
; CHECK-LABEL: define i64 @intra_at_max_dist
; CHECK:         %a1 = add i64 %x, 1
; CHECK-NEXT:    %f1 = mul i64 %x, 2
; CHECK-NEXT:    %f2 = mul i64 %x, 3
; CHECK-NEXT:    %s = add i64 %f1, %f2
; CHECK-NEXT:    %r = add i64 %s, %a1
; CHECK-NEXT:    ret i64 %r
entry:
  %a1 = add i64 %x, 1
  %f1 = mul i64 %x, 2
  %f2 = mul i64 %x, 3
  %a2 = add i64 %x, 1
  %s = add i64 %f1, %f2
  %r = add i64 %s, %a2
  ret i64 %r
}

; Intra-BB: %a2 is 4 instructions after %a1, so it stays.
define i64 @intra_past_max_dist(i64 %x) {
; CHECK-LABEL: define i64 @intra_past_max_dist
; CHECK:         %a1 = add i64 %x, 1
; CHECK:         %a2 = add i64 %x, 1
; CHECK:         %r = add i64 %s, %a2
entry:
  %a1 = add i64 %x, 1
  %f1 = mul i64 %x, 2
  %f2 = mul i64 %x, 3
  %f3 = mul i64 %x, 4
  %a2 = add i64 %x, 1
  %s = add i64 %f1, %f2
  %t = add i64 %s, %f3
  %u = add i64 %t, %a1
  %r = add i64 %s, %a2
  %v = add i64 %u, %r
  ret i64 %v
}

; Intra-BB: %a1 has left the window when %a3 is visited, but %a2 has not,
; so %a3 is merged into %a2.
define i64 @intra_window_slides(i64 %x) {
; CHECK-LABEL: define i64 @intra_window_slides
; CHECK:         %a1 = add i64 %x, 1
; CHECK:         %a2 = add i64 %x, 1
; CHECK-NOT:     %a3 = add i64 %x, 1
; CHECK:         %r = add i64 %a2, %f4
entry:
  %a1 = add i64 %x, 1
  %f1 = mul i64 %x, 2
  %f2 = mul i64 %x, 3
  %f3 = mul i64 %x, 4
  %a2 = add i64 %x, 1
  %f4 = mul i64 %x, 5
  %a3 = add i64 %x, 1
  %r = add i64 %a3, %f4
  %s = add i64 %a1, %a2
  %t = add i64 %s, %f1
  %u = add i64 %t, %f2
  %v = add i64 %u, %f3
  %w = add i64 %v, %r
  ret i64 %w
}

; Cross-BB: %c2 is exactly 3 instructions after %c1 in RPO, so it is merged.
define i64 @cross_at_max_dist(i64 %x) {
; CHECK-LABEL: define i64 @cross_at_max_dist
; CHECK:       entry:
; CHECK-NEXT:    %c1 = add i64 %x, 7
; CHECK:       next:
; CHECK-NEXT:    %f = mul i64 %x, 9
; CHECK-NEXT:    %r = add i64 %f, %c1
entry:
  %c1 = add i64 %x, 7
  br label %next

next:
  %f = mul i64 %x, 9
  %c2 = add i64 %x, 7
  %r = add i64 %f, %c2
  ret i64 %r
}

; Cross-BB: %c2 is 4 instructions after %c1 in RPO, so it stays.
define i64 @cross_past_max_dist(i64 %x) {
; CHECK-LABEL: define i64 @cross_past_max_dist
; CHECK:       next:
; CHECK:         %c2 = add i64 %x, 7
; CHECK-NEXT:    %r = add i64 %g, %c2
entry:
  %c1 = add i64 %x, 7
  %f = mul i64 %x, 9
  br label %next

next:
  %g = mul i64 %x, 11
  %c2 = add i64 %x, 7
  %r = add i64 %g, %c2
  %s = add i64 %r, %c1
  %t = add i64 %s, %f
  ret i64 %t
}
