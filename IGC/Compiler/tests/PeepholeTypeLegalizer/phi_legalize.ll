;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2025 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; RUN: igc_opt --opaque-pointers -igc-int-type-legalizer -S < %s | FileCheck %s

; Test checks phi types legalization

target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32-p2490368:32:32:32"

define void @test_2xi256(i1 %flag) {
; CHECK-LABEL: define void @test_2xi256
; CHECK: = phi <16 x i32> [ zeroinitializer, %bb1 ], [ zeroinitializer, %bb2 ]
bb:
  br i1 %flag, label %bb1, label %bb2

bb1:                                              ; preds = %bb
  br label %bb3

bb2:                                              ; preds = %bb
  br label %bb3

bb3:                                              ; preds = %bb2, %bb1
  %tmp = phi <2 x i256> [ zeroinitializer, %bb1 ], [ zeroinitializer, %bb2 ]
  br label %bb4

bb4:                                              ; preds = %bb3
  ret void
}

define void @test_2xi80(i1 %flag) {
; CHECK-LABEL: define void @test_2xi80
; CHECK: = phi <5 x i32> [ zeroinitializer, %bb1 ], [ zeroinitializer, %bb2 ]
bb:
  br i1 %flag, label %bb1, label %bb2

bb1:                                              ; preds = %bb
  br label %bb3

bb2:                                              ; preds = %bb
  br label %bb3

bb3:                                              ; preds = %bb2, %bb1
  %tmp = phi <2 x i80> [ zeroinitializer, %bb1 ], [ zeroinitializer, %bb2 ]
  br label %bb4

bb4:                                              ; preds = %bb3
  ret void
}

; Two cases of a switch go to the phi's block: one value for both entries.
define i32 @test_i24_switch(i32 %sel, i24 %a, i24 %b) {
; CHECK-LABEL: define i32 @test_i24_switch
; CHECK: [[A:%.*]] = zext i24 %a to i32
; CHECK: = phi i32 [ [[A]], %bb ], [ [[A]], %bb ], [ {{%.*}}, %bb1 ]
bb:
  switch i32 %sel, label %bb1 [
    i32 0, label %bb2
    i32 1, label %bb2
  ]

bb1:
  br label %bb2

bb2:
  %tmp = phi i24 [ %a, %bb ], [ %a, %bb ], [ %b, %bb1 ]
  %res = zext i24 %tmp to i32
  ret i32 %res
}

define void @test_2xi80_switch(i32 %sel, <2 x i80> %a, ptr %p) {
; CHECK-LABEL: define void @test_2xi80_switch
; CHECK: [[A:%.*]] = bitcast <2 x i80> %a to <5 x i32>
; CHECK: = phi <5 x i32> [ [[A]], %bb ], [ [[A]], %bb ], [ zeroinitializer, %bb1 ]
bb:
  switch i32 %sel, label %bb1 [
    i32 0, label %bb2
    i32 1, label %bb2
  ]

bb1:
  br label %bb2

bb2:
  %tmp = phi <2 x i80> [ %a, %bb ], [ %a, %bb ], [ zeroinitializer, %bb1 ]
  store <2 x i80> %tmp, ptr %p
  ret void
}

!igc.functions = !{}
