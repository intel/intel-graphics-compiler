;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; REQUIRES: regkeys, llvm-16-plus
; RUN: igc_opt --opaque-pointers --igc-gen-specific-pattern -dce -S < %s | FileCheck %s
; RUN: igc_opt --opaque-pointers --igc-gen-specific-pattern -regkey EnableI64SubLanePattern=0 -dce -S < %s \
; RUN:   | FileCheck %s --check-prefix=OFF
; ------------------------------------------------
; GenSpecificPattern: i16 words of i64 via <4 x i16> bitcasts instead of 64-bit shifts
; ------------------------------------------------

; Element-wise bf16 vec4 add after SROA scalarized the vector to i64.
define void @bf16x4_add(ptr addrspace(1) %a, ptr addrspace(1) %b, ptr addrspace(1) %c) {
; CHECK-LABEL: @bf16x4_add(
; CHECK:         [[VA:%.*]] = load <4 x i16>, ptr addrspace(1) %a, align 8
; CHECK:         [[VB:%.*]] = load <4 x i16>, ptr addrspace(1) %b, align 8
; CHECK-NOT:     lshr
; CHECK:         [[A0:%.*]] = extractelement <4 x i16> [[VA]], i32 0
; CHECK:         [[A1:%.*]] = extractelement <4 x i16> [[VA]], i32 1
; CHECK:         [[A2:%.*]] = extractelement <4 x i16> [[VA]], i32 2
; CHECK:         [[A3:%.*]] = extractelement <4 x i16> [[VA]], i32 3
; CHECK:         [[B0:%.*]] = extractelement <4 x i16> [[VB]], i32 0
; CHECK:         [[B1:%.*]] = extractelement <4 x i16> [[VB]], i32 1
; CHECK:         [[B2:%.*]] = extractelement <4 x i16> [[VB]], i32 2
; CHECK:         [[B3:%.*]] = extractelement <4 x i16> [[VB]], i32 3
; CHECK-NOT:     shl
; CHECK:         [[V0:%.*]] = insertelement <4 x i16> poison, i16 [[R0:%.*]], i32 0
; CHECK:         [[V1:%.*]] = insertelement <4 x i16> [[V0]], i16 [[R1:%.*]], i32 1
; CHECK:         [[V2:%.*]] = insertelement <4 x i16> [[V1]], i16 [[R2:%.*]], i32 2
; CHECK:         [[V3:%.*]] = insertelement <4 x i16> [[V2]], i16 [[R3:%.*]], i32 3
; CHECK:         [[PACK:%.*]] = bitcast <4 x i16> [[V3]] to i64
; CHECK:         store i64 [[PACK]], ptr addrspace(1) %c
;
; OFF-LABEL: @bf16x4_add(
; OFF-COUNT-6: lshr i64
; OFF-COUNT-3: shl {{.*}}i64
; OFF-NOT:     <4 x i16>
  %va = load i64, ptr addrspace(1) %a, align 8
  %vb = load i64, ptr addrspace(1) %b, align 8
  %a0 = trunc i64 %va to i16
  %a1.s = lshr i64 %va, 16
  %a1 = trunc i64 %a1.s to i16
  %a2.s = lshr i64 %va, 32
  %a2 = trunc i64 %a2.s to i16
  %a3.s = lshr i64 %va, 48
  %a3 = trunc i64 %a3.s to i16
  %b0 = trunc i64 %vb to i16
  %b1.s = lshr i64 %vb, 16
  %b1 = trunc i64 %b1.s to i16
  %b2.s = lshr i64 %vb, 32
  %b2 = trunc i64 %b2.s to i16
  %b3.s = lshr i64 %vb, 48
  %b3 = trunc i64 %b3.s to i16
  %fa0 = call float @llvm.genx.GenISA.bftof.f32.i16(i16 %a0)
  %fa1 = call float @llvm.genx.GenISA.bftof.f32.i16(i16 %a1)
  %fa2 = call float @llvm.genx.GenISA.bftof.f32.i16(i16 %a2)
  %fa3 = call float @llvm.genx.GenISA.bftof.f32.i16(i16 %a3)
  %fb0 = call float @llvm.genx.GenISA.bftof.f32.i16(i16 %b0)
  %fb1 = call float @llvm.genx.GenISA.bftof.f32.i16(i16 %b1)
  %fb2 = call float @llvm.genx.GenISA.bftof.f32.i16(i16 %b2)
  %fb3 = call float @llvm.genx.GenISA.bftof.f32.i16(i16 %b3)
  %s0 = fadd float %fa0, %fb0
  %s1 = fadd float %fa1, %fb1
  %s2 = fadd float %fa2, %fb2
  %s3 = fadd float %fa3, %fb3
  %r0 = call i16 @llvm.genx.GenISA.ftobf.i16.f32(float %s0, i32 0)
  %r1 = call i16 @llvm.genx.GenISA.ftobf.i16.f32(float %s1, i32 0)
  %r2 = call i16 @llvm.genx.GenISA.ftobf.i16.f32(float %s2, i32 0)
  %r3 = call i16 @llvm.genx.GenISA.ftobf.i16.f32(float %s3, i32 0)
  %z0 = zext i16 %r0 to i64
  %z1 = zext i16 %r1 to i64
  %z2 = zext i16 %r2 to i64
  %z3 = zext i16 %r3 to i64
  %h1 = shl nuw nsw i64 %z1, 16
  %h2 = shl nuw nsw i64 %z2, 32
  %h3 = shl nuw i64 %z3, 48
  %o01 = or i64 %h1, %z0
  %o012 = or i64 %o01, %h2
  %o = or i64 %o012, %h3
  store i64 %o, ptr addrspace(1) %c, align 8
  ret void
}

; A lone low-word trunc is left alone.
define i16 @low_word_only(i64 %x) {
; CHECK-LABEL: @low_word_only(
; CHECK:         [[T:%.*]] = trunc i64 %x to i16
; CHECK:         ret i16 [[T]]
  %t = trunc i64 %x to i16
  ret i16 %t
}

; Non-load sources are bitcast.
define i32 @words_of_arg(i64 %x) {
; CHECK-LABEL: @words_of_arg(
; CHECK:         [[BC0:%.*]] = bitcast i64 %x to <4 x i16>
; CHECK:         extractelement <4 x i16> [[BC0]], i32 0
; CHECK:         [[BC3:%.*]] = bitcast i64 %x to <4 x i16>
; CHECK:         extractelement <4 x i16> [[BC3]], i32 3
; CHECK-NOT:     lshr
  %w0 = trunc i64 %x to i16
  %s3 = lshr i64 %x, 48
  %w3 = trunc i64 %s3 to i16
  %z0 = zext i16 %w0 to i32
  %z3 = zext i16 %w3 to i32
  %r = add i32 %z0, %z3
  ret i32 %r
}

; The load has a non-word user, so it stays i64.
define i64 @load_with_other_user(ptr addrspace(1) %p) {
; CHECK-LABEL: @load_with_other_user(
; CHECK:         [[LD:%.*]] = load i64, ptr addrspace(1) %p, align 8, !range
; CHECK:         [[BC:%.*]] = bitcast i64 [[LD]] to <4 x i16>
; CHECK:         extractelement <4 x i16> [[BC]], i32 2
  %v = load i64, ptr addrspace(1) %p, align 8, !range !0
  %s = lshr i64 %v, 32
  %w = trunc i64 %s to i16
  %z = zext i16 %w to i64
  %r = add i64 %v, %z
  ret i64 %r
}

; The vector load must not keep the scalar !range.
define i16 @load_drops_range(ptr addrspace(1) %p) {
; CHECK-LABEL: @load_drops_range(
; CHECK:         [[LD:%.*]] = load <4 x i16>, ptr addrspace(1) %p, align 8{{$}}
; CHECK:         extractelement <4 x i16> [[LD]], i32 1
  %v = load i64, ptr addrspace(1) %p, align 8, !range !0
  %s = lshr i64 %v, 16
  %w = trunc i64 %s to i16
  ret i16 %w
}

!0 = !{i64 0, i64 4294967296}

; Sign-extended top word next to other words (InstCombine folds sext(trunc(lshr)) into ashr).
; A lone widened top word is left to the <2 x i32> pattern.
define i32 @extended_top_words(ptr addrspace(1) %p, ptr addrspace(1) %q) {
; CHECK-LABEL: @extended_top_words(
; CHECK:         [[LP:%.*]] = load <4 x i16>, ptr addrspace(1) %p
; CHECK:         [[LQ:%.*]] = load i64, ptr addrspace(1) %q
; CHECK:         extractelement <4 x i16> [[LP]], i32 0
; CHECK:         [[EP:%.*]] = extractelement <4 x i16> [[LP]], i32 3
; CHECK:         sext i16 [[EP]] to i32
; CHECK:         [[BQ:%.*]] = bitcast i64 [[LQ]] to <2 x i32>
; CHECK:         [[HQ:%.*]] = extractelement <2 x i32> [[BQ]], i32 1
; CHECK:         lshr i32 [[HQ]], 16
  %x = load i64, ptr addrspace(1) %p, align 8
  %y = load i64, ptr addrspace(1) %q, align 8
  %x0 = trunc i64 %x to i16
  %zx0 = zext i16 %x0 to i32
  %sx = ashr i64 %x, 48
  %tx = trunc i64 %sx to i32
  %sy = lshr i64 %y, 48
  %ty = trunc i64 %sy to i32
  %r0 = add i32 %tx, %ty
  %r = add i32 %r0, %zx0
  ret i32 %r
}

; uchar8 in i64: byte lanes.
define void @u8x8_inc(ptr addrspace(1) %a, ptr addrspace(1) %c) {
; CHECK-LABEL: @u8x8_inc(
; CHECK:         [[V:%.*]] = load <8 x i8>, ptr addrspace(1) %a, align 8
; CHECK-COUNT-2: extractelement <8 x i8> [[V]]
; CHECK-NOT:     lshr
; CHECK:         insertelement <8 x i8> poison
; CHECK-COUNT-7: insertelement <8 x i8>
; CHECK:         [[P:%.*]] = bitcast <8 x i8> {{.*}} to i64
; CHECK:         store i64 [[P]], ptr addrspace(1) %c
  %x = load i64, ptr addrspace(1) %a, align 8
  %b0 = trunc i64 %x to i8
  %s7 = lshr i64 %x, 56
  %b7 = trunc i64 %s7 to i8
  %r0 = add i8 %b0, 1
  %r7 = add i8 %b7, 1
  %z0 = zext i8 %r0 to i64
  %z7 = zext i8 %r7 to i64
  %h7 = shl nuw i64 %z7, 56
  %z1 = zext i8 %r0 to i64
  %h1 = shl nuw nsw i64 %z1, 8
  %h2 = shl nuw nsw i64 %z1, 16
  %h3 = shl nuw nsw i64 %z1, 24
  %h4 = shl nuw nsw i64 %z1, 32
  %h5 = shl nuw nsw i64 %z1, 40
  %h6 = shl nuw nsw i64 %z1, 48
  %o1 = or i64 %z0, %h1
  %o2 = or i64 %o1, %h2
  %o3 = or i64 %o2, %h3
  %o4 = or i64 %o3, %h4
  %o5 = or i64 %o4, %h5
  %o6 = or i64 %o5, %h6
  %o7 = or i64 %o6, %h7
  store i64 %o7, ptr addrspace(1) %c, align 8
  ret void
}

; Lanes from wider values whose high bits are known zero or shifted out, joined with add.
define i64 @pack_masked_i32_add(i32 %a, i32 %b, i32 %c, i32 %d) {
; CHECK-LABEL: @pack_masked_i32_add(
; CHECK:         [[TA:%.*]] = trunc i32 %a to i16
; CHECK:         [[V0:%.*]] = insertelement <4 x i16> poison, i16 [[TA]], i32 0
; CHECK:         [[TD:%.*]] = trunc i32 %d to i16
; CHECK:         [[V3:%.*]] = insertelement <4 x i16> {{.*}}, i16 [[TD]], i32 3
; CHECK:         [[R:%.*]] = bitcast <4 x i16> [[V3]] to i64
; CHECK:         ret i64 [[R]]
  %ma = and i32 %a, 65535
  %mb = and i32 %b, 65535
  %mc = and i32 %c, 65535
  %za = zext i32 %ma to i64
  %zb = zext i32 %mb to i64
  %zc = zext i32 %mc to i64
  %zd = zext i32 %d to i64
  %hb = shl nuw nsw i64 %zb, 16
  %hc = shl nuw nsw i64 %zc, 32
  %hd = shl i64 %zd, 48
  %o1 = add nuw nsw i64 %hb, %za
  %o2 = or i64 %o1, %hc
  %o3 = or i64 %o2, %hd
  ret i64 %o3
}

; A wider lane value that may have high bits set below the top lane is not a lane.
define i64 @pack_unmasked_i32(i32 %a, i16 %b, i16 %c, i16 %d) {
; CHECK-LABEL: @pack_unmasked_i32(
; CHECK-NOT:     <4 x i16>
; CHECK:         ret i64
  %za = zext i32 %a to i64
  %zb = zext i16 %b to i64
  %zc = zext i16 %c to i64
  %zd = zext i16 %d to i64
  %hb = shl i64 %zb, 16
  %hc = shl i64 %zc, 32
  %hd = shl i64 %zd, 48
  %o1 = or i64 %za, %hb
  %o2 = or i64 %o1, %hc
  %o3 = or i64 %o2, %hd
  ret i64 %o3
}

define i16 @word_extract_i8_shift(i64 %x) {
; CHECK-LABEL: @word_extract_i8_shift(
; CHECK:         lshr i64 %x, 24
; CHECK-NOT:     <4 x i16>
  %s = lshr i64 %x, 24
  %t = trunc i64 %s to i16
  ret i16 %t
}

; The tree must cover all four words.
define i64 @pack_three_words(i16 %w0, i16 %w1, i16 %w3) {
; CHECK-LABEL: @pack_three_words(
; CHECK-NOT:     <4 x i16>
; CHECK:         ret i64
  %z0 = zext i16 %w0 to i64
  %z1 = zext i16 %w1 to i64
  %z3 = zext i16 %w3 to i64
  %h1 = shl i64 %z1, 16
  %h3 = shl i64 %z3, 48
  %o01 = or i64 %z0, %h1
  %o = or i64 %o01, %h3
  ret i64 %o
}

define i64 @pack_overlapping_words(i16 %w0, i16 %w1, i16 %w2, i16 %w3) {
; CHECK-LABEL: @pack_overlapping_words(
; CHECK-NOT:     <4 x i16>
; CHECK:         ret i64
  %z0 = zext i16 %w0 to i64
  %z1 = zext i16 %w1 to i64
  %z2 = zext i16 %w2 to i64
  %z3 = zext i16 %w3 to i64
  %h1 = shl i64 %z1, 16
  %h2 = shl i64 %z2, 16
  %h3 = shl i64 %z3, 48
  %o01 = or i64 %z0, %h1
  %o23 = or i64 %h2, %h3
  %o = or i64 %o01, %o23
  ret i64 %o
}

; An inner or with another use must stay, so the tree is not rewritten.
define i64 @pack_shared_inner_or(i16 %w0, i16 %w1, i16 %w2, i16 %w3, ptr addrspace(1) %p) {
; CHECK-LABEL: @pack_shared_inner_or(
; CHECK-NOT:     <4 x i16>
; CHECK:         ret i64
  %z0 = zext i16 %w0 to i64
  %z1 = zext i16 %w1 to i64
  %z2 = zext i16 %w2 to i64
  %z3 = zext i16 %w3 to i64
  %h1 = shl i64 %z1, 16
  %h2 = shl i64 %z2, 32
  %h3 = shl i64 %z3, 48
  %o01 = or i64 %z0, %h1
  store i64 %o01, ptr addrspace(1) %p, align 8
  %o23 = or i64 %h2, %h3
  %o = or i64 %o01, %o23
  ret i64 %o
}

declare float @llvm.genx.GenISA.bftof.f32.i16(i16)
declare i16 @llvm.genx.GenISA.ftobf.i16.f32(float, i32)
