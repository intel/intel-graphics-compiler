;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================


; RUN: igc_opt --typed-pointers -igc-branch-to-select -S < %s 2>&1 | FileCheck %s
; RUN: igc_opt --opaque-pointers -igc-branch-to-select -S < %s 2>&1 | FileCheck %s

; Shared pad that is a loop header. Peeling %latch off %outer would route %latch
; straight to %inner, so %t would no longer be updated on that path. %t is also
; read in %exit, so it would return a stale 0. The fold must be refused.
define i32 @test_pad_phi_read_after_loop(i32 %lane, i32 %n) {
; CHECK-LABEL: define i32 @test_pad_phi_read_after_loop(
; CHECK:       outer:
; CHECK-NEXT:    %t = phi i32 [ 0, %entry ], [ %tt.next, %latch ]
; CHECK:       latch:
; CHECK-NOT:     select
; CHECK:         br i1 %c, label %outer, label %inner
; CHECK:       exit:
; CHECK-NEXT:    ret i32 %t{{$}}
entry:
  br label %outer

outer:
  %t = phi i32 [ 0, %entry ], [ %tt.next, %latch ]
  br label %inner

inner:
  %tt = phi i32 [ %t, %outer ], [ %tt.next, %latch ]
  %tt.next = add i32 %tt, 1
  %done = icmp sge i32 %tt.next, %n
  br i1 %done, label %exit, label %latch

latch:
  %x = xor i32 %tt.next, %lane
  %lo = and i32 %x, 3
  %c = icmp eq i32 %lo, 0
  br i1 %c, label %outer, label %inner

exit:
  ret i32 %t
}

; Same loop, but %t is read only by the merge PHI %tt over the pad's edge. Both
; edges from %latch hand %tt the same value, so the peel is correct and still done.
define i32 @test_pad_phi_read_by_merge_only(i32 %lane, i32 %n) {
; CHECK-LABEL: define i32 @test_pad_phi_read_by_merge_only(
; CHECK:       outer:
; CHECK-NEXT:    %t = phi i32 [ 0, %entry ]{{$}}
; CHECK:       inner:
; CHECK-NEXT:    %tt = phi i32 [ %t, %outer ], [ %tt.next, %latch ]
; CHECK:       latch:
; CHECK-NOT:     br i1
; CHECK:         br label %inner
entry:
  br label %outer

outer:
  %t = phi i32 [ 0, %entry ], [ %tt.next, %latch ]
  br label %inner

inner:
  %tt = phi i32 [ %t, %outer ], [ %tt.next, %latch ]
  %tt.next = add i32 %tt, 1
  %done = icmp sge i32 %tt.next, %n
  br i1 %done, label %exit, label %latch

latch:
  %x = xor i32 %tt.next, %lane
  %lo = and i32 %x, 3
  %c = icmp eq i32 %lo, 0
  br i1 %c, label %outer, label %inner

exit:
  ret i32 %tt.next
}

; All readers of %t are merge PHIs, but %last also reads it over %latch's edge,
; which skips the pad after the peel. The fold must be refused.
define i32 @test_pad_phi_read_by_merge_on_other_edge(i32 %lane, i32 %n) {
; CHECK-LABEL: define i32 @test_pad_phi_read_by_merge_on_other_edge(
; CHECK:       outer:
; CHECK-NEXT:    %t = phi i32 [ 0, %entry ], [ %tt.next, %latch ]
; CHECK:       latch:
; CHECK-NOT:     select
; CHECK:         br i1 %c, label %outer, label %inner
entry:
  br label %outer

outer:
  %t = phi i32 [ 0, %entry ], [ %tt.next, %latch ]
  br label %inner

inner:
  %tt = phi i32 [ %t, %outer ], [ %tt.next, %latch ]
  %last = phi i32 [ %t, %outer ], [ %t, %latch ]
  %tt.next = add i32 %tt, 1
  %done = icmp sge i32 %tt.next, %n
  br i1 %done, label %exit, label %latch

latch:
  %x = xor i32 %tt.next, %lane
  %lo = and i32 %x, 3
  %c = icmp eq i32 %lo, 0
  br i1 %c, label %outer, label %inner

exit:
  ret i32 %last
}

; LCSSA form, as loop passes leave it: %t is read after the loop through an exit
; PHI, which is not a merge PHI. The fold must be refused.
define i32 @test_pad_phi_read_by_lcssa_phi(i32 %lane, i32 %n) {
; CHECK-LABEL: define i32 @test_pad_phi_read_by_lcssa_phi(
; CHECK:       outer:
; CHECK-NEXT:    %t = phi i32 [ 0, %entry ], [ %tt.next, %latch ]
; CHECK:       latch:
; CHECK-NOT:     select
; CHECK:         br i1 %c, label %outer, label %inner
entry:
  br label %outer

outer:
  %t = phi i32 [ 0, %entry ], [ %tt.next, %latch ]
  br label %inner

inner:
  %tt = phi i32 [ %t, %outer ], [ %tt.next, %latch ]
  %tt.next = add i32 %tt, 1
  %done = icmp sge i32 %tt.next, %n
  br i1 %done, label %exit, label %latch

latch:
  %x = xor i32 %tt.next, %lane
  %lo = and i32 %x, 3
  %c = icmp eq i32 %lo, 0
  br i1 %c, label %outer, label %inner

exit:
  %t.lcssa = phi i32 [ %t, %inner ]
  ret i32 %t.lcssa
}

; Pad PHIs that swap each trip: %b reads %a, a PHI of the same pad. Peeling would
; stop the swap on %latch's path. The fold must be refused.
define i32 @test_pad_phis_swap(i32 %lane, i32 %n) {
; CHECK-LABEL: define i32 @test_pad_phis_swap(
; CHECK:       outer:
; CHECK-NEXT:    %a = phi i32 [ 0, %entry ], [ %b, %latch ]
; CHECK-NEXT:    %b = phi i32 [ 1, %entry ], [ %a, %latch ]
; CHECK:       latch:
; CHECK-NOT:     select
; CHECK:         br i1 %c, label %outer, label %inner
entry:
  br label %outer

outer:
  %a = phi i32 [ 0, %entry ], [ %b, %latch ]
  %b = phi i32 [ 1, %entry ], [ %a, %latch ]
  br label %inner

inner:
  %tt = phi i32 [ %a, %outer ], [ %tt.next, %latch ]
  %tt.next = add i32 %tt, 1
  %done = icmp sge i32 %tt.next, %n
  br i1 %done, label %exit, label %latch

latch:
  %x = xor i32 %tt.next, %lane
  %lo = and i32 %x, 3
  %c = icmp eq i32 %lo, 0
  br i1 %c, label %outer, label %inner

exit:
  ret i32 %tt.next
}

; Diamond: %latch's false side goes through the private block %f. The peel would add
; a new edge %latch -> %inner and skip the pad, while %t is read in %exit. The fold
; must be refused.
define i32 @test_pad_phi_read_after_loop_diamond(i32 %lane, i32 %n) {
; CHECK-LABEL: define i32 @test_pad_phi_read_after_loop_diamond(
; CHECK:       outer:
; CHECK-NEXT:    %t = phi i32 [ 0, %entry ], [ %tt.next, %latch ]
; CHECK:       latch:
; CHECK-NOT:     select
; CHECK:         br i1 %c, label %outer, label %f
; CHECK:       exit:
; CHECK-NEXT:    ret i32 %t{{$}}
entry:
  br label %outer

outer:
  %t = phi i32 [ 0, %entry ], [ %tt.next, %latch ]
  br label %inner

inner:
  %tt = phi i32 [ %t, %outer ], [ %tt.next, %f ]
  %tt.next = add i32 %tt, 1
  %done = icmp sge i32 %tt.next, %n
  br i1 %done, label %exit, label %latch

latch:
  %x = xor i32 %tt.next, %lane
  %lo = and i32 %x, 3
  %c = icmp eq i32 %lo, 0
  br i1 %c, label %outer, label %f

f:
  br label %inner

exit:
  ret i32 %t
}
