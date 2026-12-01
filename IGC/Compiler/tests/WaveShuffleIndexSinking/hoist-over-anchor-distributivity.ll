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
; A non-commutative instruction may only be hoisted over an anchor when it
; distributes over it: a shift by a constant over and/or/xor, or a shl by a
; constant over add/sub. Everything else must stay below the anchor.
; Hoisting over an anchor drops nsw/nuw/exact from the moved copies and the
; anchor.
; ------------------------------------------------

; ((x * b) << 2) != ((x << 2) * (b << 2))
define void @shl_over_mul(i32 %a, i32 %b) {
; CHECK-LABEL: @shl_over_mul(
; CHECK-NOT:     shl
; CHECK:         [[WS0:%.*]] = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %a, i32 0, i32 0)
; CHECK-NEXT:    [[ANCHOR0:%.*]] = mul i32 [[WS0]], %b
; CHECK-NEXT:    [[R0:%.*]] = shl i32 [[ANCHOR0]], 2
; CHECK-NEXT:    call void @use(i32 [[R0]])
; CHECK:         [[WS1:%.*]] = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %a, i32 1, i32 0)
; CHECK-NEXT:    [[ANCHOR1:%.*]] = mul i32 [[WS1]], %b
; CHECK-NEXT:    [[R1:%.*]] = shl i32 [[ANCHOR1]], 2
; CHECK-NEXT:    call void @use(i32 [[R1]])
  %ws0 = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %a, i32 0, i32 0)
  %anchor0 = mul i32 %ws0, %b
  %r0 = shl i32 %anchor0, 2
  call void @use(i32 %r0)
  %ws1 = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %a, i32 1, i32 0)
  %anchor1 = mul i32 %ws1, %b
  %r1 = shl i32 %anchor1, 2
  call void @use(i32 %r1)
  ret void
}

; ((x + b) >> 2) != ((x >> 2) + (b >> 2))
define void @lshr_over_add(i32 %a, i32 %b) {
; CHECK-LABEL: @lshr_over_add(
; CHECK-NOT:     lshr
; CHECK:         [[WS0:%.*]] = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %a, i32 0, i32 0)
; CHECK-NEXT:    [[ANCHOR0:%.*]] = add i32 [[WS0]], %b
; CHECK-NEXT:    [[R0:%.*]] = lshr i32 [[ANCHOR0]], 2
; CHECK-NEXT:    call void @use(i32 [[R0]])
; CHECK:         [[WS1:%.*]] = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %a, i32 1, i32 0)
; CHECK-NEXT:    [[ANCHOR1:%.*]] = add i32 [[WS1]], %b
; CHECK-NEXT:    [[R1:%.*]] = lshr i32 [[ANCHOR1]], 2
; CHECK-NEXT:    call void @use(i32 [[R1]])
  %ws0 = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %a, i32 0, i32 0)
  %anchor0 = add i32 %ws0, %b
  %r0 = lshr i32 %anchor0, 2
  call void @use(i32 %r0)
  %ws1 = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %a, i32 1, i32 0)
  %anchor1 = add i32 %ws1, %b
  %r1 = lshr i32 %anchor1, 2
  call void @use(i32 %r1)
  ret void
}

; ((x ^ b) - 3) != ((x - 3) ^ (b - 3))
define void @sub_over_xor(i32 %a, i32 %b) {
; CHECK-LABEL: @sub_over_xor(
; CHECK-NOT:     sub
; CHECK:         [[WS0:%.*]] = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %a, i32 0, i32 0)
; CHECK-NEXT:    [[ANCHOR0:%.*]] = xor i32 [[WS0]], %b
; CHECK-NEXT:    [[R0:%.*]] = sub i32 [[ANCHOR0]], 3
; CHECK-NEXT:    call void @use(i32 [[R0]])
; CHECK:         [[WS1:%.*]] = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %a, i32 1, i32 0)
; CHECK-NEXT:    [[ANCHOR1:%.*]] = xor i32 [[WS1]], %b
; CHECK-NEXT:    [[R1:%.*]] = sub i32 [[ANCHOR1]], 3
; CHECK-NEXT:    call void @use(i32 [[R1]])
  %ws0 = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %a, i32 0, i32 0)
  %anchor0 = xor i32 %ws0, %b
  %r0 = sub i32 %anchor0, 3
  call void @use(i32 %r0)
  %ws1 = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %a, i32 1, i32 0)
  %anchor1 = xor i32 %ws1, %b
  %r1 = sub i32 %anchor1, 3
  call void @use(i32 %r1)
  ret void
}

; ((x & b) / 3) != ((x / 3) & (b / 3))
define void @udiv_over_and(i32 %a, i32 %b) {
; CHECK-LABEL: @udiv_over_and(
; CHECK-NOT:     udiv
; CHECK:         [[WS0:%.*]] = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %a, i32 0, i32 0)
; CHECK-NEXT:    [[ANCHOR0:%.*]] = and i32 [[WS0]], %b
; CHECK-NEXT:    [[R0:%.*]] = udiv i32 [[ANCHOR0]], 3
; CHECK-NEXT:    call void @use(i32 [[R0]])
; CHECK:         [[WS1:%.*]] = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %a, i32 1, i32 0)
; CHECK-NEXT:    [[ANCHOR1:%.*]] = and i32 [[WS1]], %b
; CHECK-NEXT:    [[R1:%.*]] = udiv i32 [[ANCHOR1]], 3
; CHECK-NEXT:    call void @use(i32 [[R1]])
  %ws0 = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %a, i32 0, i32 0)
  %anchor0 = and i32 %ws0, %b
  %r0 = udiv i32 %anchor0, 3
  call void @use(i32 %r0)
  %ws1 = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %a, i32 1, i32 0)
  %anchor1 = and i32 %ws1, %b
  %r1 = udiv i32 %anchor1, 3
  call void @use(i32 %r1)
  ret void
}

; (1 << (x & b)) != ((1 << x) & (1 << b))
define void @shl_amount_over_and(i32 %a, i32 %b) {
; CHECK-LABEL: @shl_amount_over_and(
; CHECK-NOT:     shl
; CHECK:         [[WS0:%.*]] = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %a, i32 0, i32 0)
; CHECK-NEXT:    [[ANCHOR0:%.*]] = and i32 [[WS0]], %b
; CHECK-NEXT:    [[R0:%.*]] = shl i32 1, [[ANCHOR0]]
; CHECK-NEXT:    call void @use(i32 [[R0]])
; CHECK:         [[WS1:%.*]] = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %a, i32 1, i32 0)
; CHECK-NEXT:    [[ANCHOR1:%.*]] = and i32 [[WS1]], %b
; CHECK-NEXT:    [[R1:%.*]] = shl i32 1, [[ANCHOR1]]
; CHECK-NEXT:    call void @use(i32 [[R1]])
  %ws0 = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %a, i32 0, i32 0)
  %anchor0 = and i32 %ws0, %b
  %r0 = shl i32 1, %anchor0
  call void @use(i32 %r0)
  %ws1 = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %a, i32 1, i32 0)
  %anchor1 = and i32 %ws1, %b
  %r1 = shl i32 1, %anchor1
  call void @use(i32 %r1)
  ret void
}

; ((x & b) >> 2) == ((x >> 2) & (b >> 2))
define void @lshr_over_and(i32 %a, i32 %b) {
; CHECK-LABEL: @lshr_over_and(
; CHECK:         [[HOISTED:%.*]] = lshr i32 %a, 2
; CHECK-NEXT:    [[WS0:%.*]] = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 [[HOISTED]], i32 0, i32 0)
; CHECK-NEXT:    [[ANCHOR_HOISTED:%.*]] = lshr i32 %b, 2
; CHECK-NEXT:    [[ANCHOR0:%.*]] = and i32 [[WS0]], [[ANCHOR_HOISTED]]
; CHECK-NEXT:    call void @use(i32 [[ANCHOR0]])
; CHECK-NEXT:    [[WS1:%.*]] = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 [[HOISTED]], i32 1, i32 0)
; CHECK-NEXT:    [[ANCHOR1:%.*]] = and i32 [[WS1]], [[ANCHOR_HOISTED]]
; CHECK-NEXT:    call void @use(i32 [[ANCHOR1]])
  %ws0 = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %a, i32 0, i32 0)
  %anchor0 = and i32 %ws0, %b
  %r0 = lshr i32 %anchor0, 2
  call void @use(i32 %r0)
  %ws1 = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %a, i32 1, i32 0)
  %anchor1 = and i32 %ws1, %b
  %r1 = lshr i32 %anchor1, 2
  call void @use(i32 %r1)
  ret void
}

; ((b - x) << 3) == ((b << 3) - (x << 3))
define void @shl_over_sub(i32 %a, i32 %b) {
; CHECK-LABEL: @shl_over_sub(
; CHECK:         [[HOISTED:%.*]] = shl i32 %a, 3
; CHECK-NEXT:    [[WS0:%.*]] = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 [[HOISTED]], i32 0, i32 0)
; CHECK-NEXT:    [[ANCHOR_HOISTED:%.*]] = shl i32 %b, 3
; CHECK-NEXT:    [[ANCHOR0:%.*]] = sub i32 [[ANCHOR_HOISTED]], [[WS0]]
; CHECK-NEXT:    call void @use(i32 [[ANCHOR0]])
; CHECK-NEXT:    [[WS1:%.*]] = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 [[HOISTED]], i32 1, i32 0)
; CHECK-NEXT:    [[ANCHOR1:%.*]] = sub i32 [[ANCHOR_HOISTED]], [[WS1]]
; CHECK-NEXT:    call void @use(i32 [[ANCHOR1]])
  %ws0 = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %a, i32 0, i32 0)
  %anchor0 = sub i32 %b, %ws0
  %r0 = shl i32 %anchor0, 3
  call void @use(i32 %r0)
  %ws1 = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %a, i32 1, i32 0)
  %anchor1 = sub i32 %b, %ws1
  %r1 = shl i32 %anchor1, 3
  call void @use(i32 %r1)
  ret void
}

; (x + b) << 2 with nsw/nuw: (x << 2) and (b << 2) can wrap where the sum did
; not, and so can their add. The hoisted copies and the anchor drop the flags.
define void @shl_flags_over_add(i32 %a, i32 %b) {
; CHECK-LABEL: @shl_flags_over_add(
; CHECK:         [[HOISTED:%.*]] = shl i32 %a, 2
; CHECK-NEXT:    [[WS0:%.*]] = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 [[HOISTED]], i32 0, i32 0)
; CHECK-NEXT:    [[ANCHOR_HOISTED:%.*]] = shl i32 %b, 2
; CHECK-NEXT:    [[ANCHOR0:%.*]] = add i32 [[WS0]], [[ANCHOR_HOISTED]]
; CHECK-NEXT:    call void @use(i32 [[ANCHOR0]])
; CHECK-NEXT:    [[WS1:%.*]] = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 [[HOISTED]], i32 1, i32 0)
; CHECK-NEXT:    [[ANCHOR1:%.*]] = add i32 [[WS1]], [[ANCHOR_HOISTED]]
; CHECK-NEXT:    call void @use(i32 [[ANCHOR1]])
  %ws0 = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %a, i32 0, i32 0)
  %anchor0 = add nsw i32 %ws0, %b
  %r0 = shl nuw nsw i32 %anchor0, 2
  call void @use(i32 %r0)
  %ws1 = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %a, i32 1, i32 0)
  %anchor1 = add nsw i32 %ws1, %b
  %r1 = shl nuw nsw i32 %anchor1, 2
  call void @use(i32 %r1)
  ret void
}

; (x & b) >> 2 with exact: x >> 2 can shift out set bits that the and cleared.
define void @lshr_exact_over_and(i32 %a, i32 %b) {
; CHECK-LABEL: @lshr_exact_over_and(
; CHECK:         [[HOISTED:%.*]] = lshr i32 %a, 2
; CHECK-NEXT:    [[WS0:%.*]] = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 [[HOISTED]], i32 0, i32 0)
; CHECK-NEXT:    [[ANCHOR_HOISTED:%.*]] = lshr i32 %b, 2
; CHECK-NEXT:    [[ANCHOR0:%.*]] = and i32 [[WS0]], [[ANCHOR_HOISTED]]
; CHECK-NEXT:    call void @use(i32 [[ANCHOR0]])
; CHECK-NEXT:    [[WS1:%.*]] = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 [[HOISTED]], i32 1, i32 0)
; CHECK-NEXT:    [[ANCHOR1:%.*]] = and i32 [[WS1]], [[ANCHOR_HOISTED]]
; CHECK-NEXT:    call void @use(i32 [[ANCHOR1]])
  %ws0 = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %a, i32 0, i32 0)
  %anchor0 = and i32 %ws0, %b
  %r0 = lshr exact i32 %anchor0, 2
  call void @use(i32 %r0)
  %ws1 = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %a, i32 1, i32 0)
  %anchor1 = and i32 %ws1, %b
  %r1 = lshr exact i32 %anchor1, 2
  call void @use(i32 %r1)
  ret void
}

; Without an anchor the hoisted shl computes the same value and keeps its flags.
define void @shl_flags_no_anchor(i32 %a) {
; CHECK-LABEL: @shl_flags_no_anchor(
; CHECK:         [[HOISTED:%.*]] = shl nuw nsw i32 %a, 2
; CHECK-NEXT:    [[WS0:%.*]] = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 [[HOISTED]], i32 0, i32 0)
; CHECK-NEXT:    call void @use(i32 [[WS0]])
; CHECK-NEXT:    [[WS1:%.*]] = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 [[HOISTED]], i32 1, i32 0)
; CHECK-NEXT:    call void @use(i32 [[WS1]])
  %ws0 = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %a, i32 0, i32 0)
  %r0 = shl nuw nsw i32 %ws0, 2
  call void @use(i32 %r0)
  %ws1 = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %a, i32 1, i32 0)
  %r1 = shl nuw nsw i32 %ws1, 2
  call void @use(i32 %r1)
  ret void
}

declare void @use(i32)

; Function Attrs: convergent nounwind readnone
declare i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32, i32, i32) #0

attributes #0 = { convergent nounwind readnone }
