;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
;
; RUN: igc_opt --opaque-pointers -igc-loop-alloca-upperbound -S %s | FileCheck %s
; The loop body is guarded by the original loop condition. Values used after the loop must come
; from the last iteration that ran the body.

declare void @use(i8, i32, i32, i32)

; A body value, the induction variable and an accumulator before and after its update, all used after the loop.
define void @live_outs(ptr %src, i32 %n) {
; CHECK-LABEL: @live_outs(
; CHECK:     [[V_PREV:%.*]] = phi i8 [ poison, %entry ], [ [[V_LAST:%.*]], %body.cont ]
; CHECK-DAG: [[V_LAST]] = phi i8 [ [[V_PREV]], %body ], [ %v, %body.if.cond ]
; CHECK-DAG: [[I_LAST:%.*]] = phi i32 [ {{%.*}}, %body ], [ %i, %body.if.cond ]
; CHECK-DAG: [[SUM_LAST:%.*]] = phi i32 [ {{%.*}}, %body ], [ %sum, %body.if.cond ]
; CHECK-DAG: [[NEXT_LAST:%.*]] = phi i32 [ %sum, %body ], [ %next, %body.if.cond ]
; CHECK:     %last = phi i8 [ [[V_LAST]], %body.cont ]
; CHECK:     %index = phi i32 [ [[I_LAST]], %body.cont ]
; CHECK:     %before = phi i32 [ [[SUM_LAST]], %body.cont ]
; CHECK:     %after = phi i32 [ [[NEXT_LAST]], %body.cont ]
entry:
  %a = alloca [3 x i8]
  br label %body

body:
  %i = phi i32 [ 0, %entry ], [ %inc, %body ]
  %sum = phi i32 [ 0, %entry ], [ %next, %body ]
  %p = getelementptr inbounds [3 x i8], ptr %a, i32 0, i32 %i
  %v = load i8, ptr %src
  store i8 %v, ptr %p
  %v.ext = zext i8 %v to i32
  %next = add i32 %sum, %v.ext
  %inc = add i32 %i, 1
  %c = icmp slt i32 %inc, %n
  br i1 %c, label %body, label %exit

exit:
  %last = phi i8 [ %v, %body ]
  %index = phi i32 [ %i, %body ]
  %before = phi i32 [ %sum, %body ]
  %after = phi i32 [ %next, %body ]
  call void @use(i8 %last, i32 %index, i32 %before, i32 %after)
  ret void
}

; Phis whose backedge value is another phi or a loop-invariant value. Uses of %n outside the loop stay.
define void @phi_chain(ptr %out, i32 %n) {
; CHECK-LABEL: @phi_chain(
; CHECK: store i32 %n, ptr %out
; CHECK: %cur = phi i32 [ 0, %entry ], [ [[CUR_CONT:%.*]], %body.cont ]
; CHECK: %prev = phi i32 [ 1, %entry ], [ [[PREV_CONT:%.*]], %body.cont ]
; CHECK: [[CUR_CONT]] = phi i32 [ %cur, %body ], [ %n, %body.if.cond ]
; CHECK: [[PREV_CONT]] = phi i32 [ %prev, %body ], [ %cur, %body.if.cond ]
entry:
  %a = alloca [3 x i32]
  store i32 %n, ptr %out
  br label %body

body:
  %i = phi i32 [ 0, %entry ], [ %inc, %body ]
  %cur = phi i32 [ 0, %entry ], [ %n, %body ]
  %prev = phi i32 [ 1, %entry ], [ %cur, %body ]
  %p = getelementptr inbounds [3 x i32], ptr %a, i32 0, i32 %i
  store i32 %prev, ptr %p
  %inc = add i32 %i, 1
  %c = icmp slt i32 %inc, %n
  br i1 %c, label %body, label %exit

exit:
  ret void
}

; The body uses the loop condition: the loop is not changed.
define void @cond_used_in_body(i32 %n) {
; CHECK-LABEL: @cond_used_in_body(
; CHECK: br i1 %c, label %body, label %exit
entry:
  %a = alloca [3 x i1]
  br label %body

body:
  %i = phi i32 [ 0, %entry ], [ %inc, %body ]
  %p = getelementptr inbounds [3 x i1], ptr %a, i32 0, i32 %i
  %inc = add i32 %i, 1
  %c = icmp slt i32 %inc, %n
  store i1 %c, ptr %p
  br i1 %c, label %body, label %exit

exit:
  ret void
}

; The loop count is loaded in the body: the loop is not changed.
define void @loop_variant_count(ptr %count) {
; CHECK-LABEL: @loop_variant_count(
; CHECK: br i1 %c, label %body, label %exit
entry:
  %a = alloca [3 x i32]
  br label %body

body:
  %i = phi i32 [ 0, %entry ], [ %inc, %body ]
  %p = getelementptr inbounds [3 x i32], ptr %a, i32 0, i32 %i
  store i32 %i, ptr %p
  %n = load i32, ptr %count
  %inc = add i32 %i, 1
  %c = icmp slt i32 %inc, %n
  br i1 %c, label %body, label %exit

exit:
  ret void
}
