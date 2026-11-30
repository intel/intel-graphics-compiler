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
; Nested broadcasts in divergent blocks. The first iteration hoists the muls
; out of %bb.true/%bb.false and queues them for a move to %entry. The second
; iteration hoists them again above the outer shuffles and erases them, so the
; queued entries must not be used afterwards.

define void @test(i32 %a, i1 %cond) {
; CHECK-LABEL: entry:
; CHECK-NEXT:    %s = mul i32 %a, 7
; CHECK-NEXT:    [[ADD:%.*]] = add i32 %s, 5
; CHECK-NEXT:    [[MUL:%.*]] = mul i32 [[ADD]], 3
; CHECK-NEXT:    [[WS0:%.*]] = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 [[MUL]], i32 0, i32 0)
; CHECK-NEXT:    [[WS1:%.*]] = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 [[MUL]], i32 1, i32 0)
; CHECK-NEXT:    br i1 %cond, label %bb.true, label %bb.false
entry:
  %s = mul i32 %a, 7
  %ws.s0 = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %s, i32 0, i32 0)
  %a1 = add i32 %ws.s0, 5
  %ws.s1 = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %s, i32 1, i32 0)
  %a2 = add i32 %ws.s1, 5
  br i1 %cond, label %bb.true, label %bb.false

; CHECK-LABEL: bb.true:
; CHECK-NEXT:    [[T0:%.*]] = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 [[WS0]], i32 0, i32 0)
; CHECK-NEXT:    call void @use(i32 [[T0]])
; CHECK-NEXT:    [[T1:%.*]] = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 [[WS1]], i32 0, i32 0)
; CHECK-NEXT:    call void @use(i32 [[T1]])
; CHECK-NEXT:    br label %exit
bb.true:
  %ws.t0 = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %a1, i32 0, i32 0)
  %m.t0 = mul i32 %ws.t0, 3
  call void @use(i32 %m.t0)
  %ws.t1 = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %a2, i32 0, i32 0)
  %m.t1 = mul i32 %ws.t1, 3
  call void @use(i32 %m.t1)
  br label %exit

; CHECK-LABEL: bb.false:
; CHECK-NEXT:    [[F0:%.*]] = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 [[WS0]], i32 1, i32 0)
; CHECK-NEXT:    call void @use(i32 [[F0]])
; CHECK-NEXT:    [[F1:%.*]] = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 [[WS1]], i32 1, i32 0)
; CHECK-NEXT:    call void @use(i32 [[F1]])
; CHECK-NEXT:    br label %exit
bb.false:
  %ws.f0 = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %a1, i32 1, i32 0)
  %m.f0 = mul i32 %ws.f0, 3
  call void @use(i32 %m.f0)
  %ws.f1 = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %a2, i32 1, i32 0)
  %m.f1 = mul i32 %ws.f1, 3
  call void @use(i32 %m.f1)
  br label %exit

exit:
  ret void
}

declare void @use(i32)
declare i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32, i32, i32)
