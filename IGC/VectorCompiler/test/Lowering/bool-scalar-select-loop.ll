;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; Lowering a scalar-conditioned predicate select splits blocks inside a loop.
; The cached dominator tree must stay valid and loop info must be recomputed.

; RUN: %opt_new_pm_opaque -passes='require<loops>,GenXLowering,verify<loops>' -march=genx64 \
; RUN: -mtriple=spir64-unknown-unknown -mcpu=XeHPG -S < %s | FileCheck %s

; CHECK-LABEL: loop:
; CHECK: br i1 %c, label %select.crit, label %select.false
; CHECK-LABEL: select.true:
; CHECK: %sel = phi <32 x i1> [ %p, %select.crit ], [ %q, %select.false ]
; CHECK: br label %loop.latch

define void @test(i1 %c, <32 x i1> %p, <32 x i1> %q, i32 %n, ptr %out) {
entry:
  br label %loop

loop:
  %i = phi i32 [ 0, %entry ], [ %i.next, %loop.latch ]
  %sel = select i1 %c, <32 x i1> %p, <32 x i1> %q
  br label %loop.latch

loop.latch:
  store <32 x i1> %sel, ptr %out
  %i.next = add i32 %i, 1
  %exit = icmp eq i32 %i.next, %n
  br i1 %exit, label %end, label %loop

end:
  ret void
}
