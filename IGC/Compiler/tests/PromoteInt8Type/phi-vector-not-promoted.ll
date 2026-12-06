;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
;
; RUN: %if llvm-16-plus %{ igc_opt --opaque-pointers --igc-promoteint8type -S < %s 2>&1 | FileCheck %s %}
; ------------------------------------------------
; PromoteInt8Type : phi of an i8 vector that is not promoted
; ------------------------------------------------
;
; The loop-carried vector %acc and the insertelement are promoted to <8 x i16>, but %merged, which is also stored, stays
; <8 x i8>. Its incoming values are truncated back to <8 x i8> at the end of their incoming blocks.

define void @test(<8 x i8>* %p, i8* %q, i32 %n) {
; CHECK-LABEL: @test(
; CHECK:       loop:
; CHECK:         [[ACC:%[A-z0-9.]+]] = phi <8 x i16>
; CHECK:         [[FROM_LOOP:%[A-z0-9.]+]] = insertelement <8 x i8> {{.*}}, i64 7
; CHECK-NEXT:    br i1 %inbounds, label %then, label %merge
; CHECK:       then:
; CHECK-NEXT:    [[INS:%[A-z0-9.]+]] = insertelement <8 x i16> [[ACC]], i16 {{.*}}, i32 %i
; CHECK:         [[FROM_THEN:%[A-z0-9.]+]] = insertelement <8 x i8> {{.*}}, i64 7
; CHECK-NEXT:    br label %merge
; CHECK:       merge:
; CHECK-NEXT:    %merged = phi <8 x i8> [ [[FROM_LOOP]], %loop ], [ [[FROM_THEN]], %then ]
; CHECK:       exit:
; CHECK-NEXT:    store <8 x i8> %merged
;
entry:
  br label %loop

loop:
  %acc = phi <8 x i8> [ zeroinitializer, %entry ], [ %merged, %latch ]
  %i = phi i32 [ 0, %entry ], [ %i.next, %latch ]
  %e = extractelement <8 x i8> %acc, i32 %i
  %x = load i8, i8* %q
  %s = add i8 %e, %x
  %inbounds = icmp ult i32 %i, 8
  br i1 %inbounds, label %then, label %merge

then:
  %ins = insertelement <8 x i8> %acc, i8 %s, i32 %i
  br label %merge

merge:
  %merged = phi <8 x i8> [ %acc, %loop ], [ %ins, %then ]
  br label %latch

latch:
  %i.next = add i32 %i, 1
  %cond = icmp ult i32 %i.next, %n
  br i1 %cond, label %loop, label %exit

exit:
  store <8 x i8> %merged, <8 x i8>* %p
  ret void
}
