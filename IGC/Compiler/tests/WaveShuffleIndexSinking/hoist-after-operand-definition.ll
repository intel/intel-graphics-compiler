;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
; RUN: igc_opt -igc-wave-shuffle-index-sinking -S < %s | FileCheck %s
; ------------------------------------------------
; WaveShuffleIndexSinking
;
; Instructions hoisted out of divergent blocks are moved to the common dominator.
; When their operands are defined in that block, each one must be placed right
; after those definitions, not at the first insertion point.

define void @test_hoisted(i32 %a, i1 %cond) {
; CHECK-LABEL: @test_hoisted(
; CHECK-LABEL: entry:
; CHECK-NEXT:    %s = mul i32 %a, 7
; CHECK-NEXT:    [[H:%.*]] = mul i32 %s, 3
; CHECK-NEXT:    br i1 %cond, label %bb.true, label %bb.false
entry:
  %s = mul i32 %a, 7
  br i1 %cond, label %bb.true, label %bb.false

; CHECK-LABEL: bb.true:
; CHECK-NEXT:    [[WS0:%.*]] = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 [[H]], i32 0, i32 0)
; CHECK-NEXT:    call void @use(i32 [[WS0]])
bb.true:
  %ws0 = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %s, i32 0, i32 0)
  %m0 = mul i32 %ws0, 3
  call void @use(i32 %m0)
  br label %exit

; CHECK-LABEL: bb.false:
; CHECK-NEXT:    [[WS1:%.*]] = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 [[H]], i32 1, i32 0)
; CHECK-NEXT:    call void @use(i32 [[WS1]])
bb.false:
  %ws1 = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %s, i32 1, i32 0)
  %m1 = mul i32 %ws1, 3
  call void @use(i32 %m1)
  br label %exit

exit:
  ret void
}

; The anchor operand %t is defined after the shuffle source %s.
define void @test_anchor(i32 %a, i32 %b, i1 %cond) {
; CHECK-LABEL: @test_anchor(
; CHECK-LABEL: entry:
; CHECK-NEXT:    %s = mul i32 %a, 7
; CHECK-NEXT:    [[H:%.*]] = shl i32 %s, 2
; CHECK-NEXT:    %t = add i32 %b, 1
; CHECK-NEXT:    [[HT:%.*]] = shl i32 %t, 2
; CHECK-NEXT:    br i1 %cond, label %bb.true, label %bb.false
entry:
  %s = mul i32 %a, 7
  %t = add i32 %b, 1
  br i1 %cond, label %bb.true, label %bb.false

; CHECK-LABEL: bb.true:
; CHECK-NEXT:    [[WS0:%.*]] = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 [[H]], i32 0, i32 0)
; CHECK-NEXT:    [[ADD0:%.*]] = add i32 [[WS0]], [[HT]]
; CHECK-NEXT:    call void @use(i32 [[ADD0]])
bb.true:
  %ws0 = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %s, i32 0, i32 0)
  %add0 = add i32 %ws0, %t
  %shl0 = shl i32 %add0, 2
  call void @use(i32 %shl0)
  br label %exit

; CHECK-LABEL: bb.false:
; CHECK-NEXT:    [[WS1:%.*]] = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 [[H]], i32 1, i32 0)
; CHECK-NEXT:    [[ADD1:%.*]] = add i32 [[WS1]], [[HT]]
; CHECK-NEXT:    call void @use(i32 [[ADD1]])
bb.false:
  %ws1 = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %s, i32 1, i32 0)
  %add1 = add i32 %ws1, %t
  %shl1 = shl i32 %add1, 2
  call void @use(i32 %shl1)
  br label %exit

exit:
  ret void
}

; %bb.a is laid out first, so its shuffles lead the groups and the hoisted muls are
; queued for %dom, which already holds a user of each of them (%x1, %y1).
define void @test_user_in_target_block(i32 %a, i32 %b) {
entry:
  br label %dom

; CHECK-LABEL: bb.a:
; CHECK-NEXT:    [[X0:%.*]] = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 [[HS:%.*]], i32 0, i32 0)
; CHECK-NEXT:    call void @use(i32 [[X0]])
; CHECK-NEXT:    [[Y0:%.*]] = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 [[HT:%.*]], i32 0, i32 0)
; CHECK-NEXT:    call void @use(i32 [[Y0]])
bb.a:
  %x0 = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %s, i32 0, i32 0)
  %m0 = mul i32 %x0, 3
  call void @use(i32 %m0)
  %y0 = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %t, i32 0, i32 0)
  %n0 = mul i32 %y0, 3
  call void @use(i32 %n0)
  br label %exit

; CHECK-LABEL: dom:
; CHECK-NEXT:    %s = mul i32 %a, 7
; CHECK-NEXT:    [[HS]] = mul i32 %s, 3
; CHECK-NEXT:    [[X1:%.*]] = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 [[HS]], i32 1, i32 0)
; CHECK-NEXT:    call void @use(i32 [[X1]])
; CHECK-NEXT:    %t = add i32 %b, 1
; CHECK-NEXT:    [[HT]] = mul i32 %t, 3
; CHECK-NEXT:    [[Y1:%.*]] = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 [[HT]], i32 1, i32 0)
; CHECK-NEXT:    call void @use(i32 [[Y1]])
; CHECK-NEXT:    br label %bb.a
dom:
  %s = mul i32 %a, 7
  %x1 = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %s, i32 1, i32 0)
  %m1 = mul i32 %x1, 3
  call void @use(i32 %m1)
  %t = add i32 %b, 1
  %y1 = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %t, i32 1, i32 0)
  %n1 = mul i32 %y1, 3
  call void @use(i32 %n1)
  br label %bb.a

exit:
  ret void
}

declare void @use(i32)
declare i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32, i32, i32)
