;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2024 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; RUN: igc_opt -igc-promote-sub-byte -S %s -o %t.ll
; RUN: FileCheck %s --input-file=%t.ll

define spir_func void @vectors() {
entry:
  br label %b0

b0:
  %phival = phi <2 x i1> [zeroinitializer, %entry], [%icmpval, %b1]
  br label %b1

b1:
  %icmpval = icmp eq <2 x i1> <i1 1, i1 1>, <i1 1, i1 1>
  %trigger = icmp eq <2 x i1> <i1 1, i1 1>, %phival
  %cond = extractelement <2 x i1> %icmpval, i32 0
  br i1 %cond, label %exit, label %b0

exit:
  ret void
}

; The phi promotes %icmpval before b1 is reached, so the promoted icmp and zext
; are inserted ahead of the instructions still to be processed.
; CHECK-LABEL:  define spir_func void @vectors()
; CHECK:        phi <2 x i8> [ zeroinitializer, %entry ], [ [[ICMP_ZEXT:%.*]], %b1 ]
; CHECK:        [[ICMP:%.*]] = icmp eq <2 x i8>
; CHECK-NEXT:   [[ICMP_ZEXT]] = zext <2 x i1> [[ICMP]] to <2 x i8>
; CHECK:        [[COND:%.*]] = extractelement <2 x i8> [[ICMP_ZEXT]], i32 0
; CHECK-NEXT:   [[COND_TRUNC:%.*]] = trunc i8 [[COND]] to i1
; CHECK-NEXT:   br i1 [[COND_TRUNC]], label %exit, label %b0
