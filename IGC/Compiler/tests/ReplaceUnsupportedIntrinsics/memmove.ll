;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
; REQUIRES: llvm-16-plus
; RUN: igc_opt --opaque-pointers -igc-replace-unsupported-intrinsics -verify -S < %s | FileCheck %s

; Both memmove lowering paths keep the source and destination alignment,
; reduced to what each access offset guarantees.

define void @same_as(ptr addrspace(1) %dst, ptr addrspace(1) %src) {
; CHECK-LABEL: @same_as(
; CHECK:       memmove.true:
; CHECK:         [[L0:%.*]] = load <4 x i32>, ptr addrspace(1) {{.*}}, align 16{{$}}
; CHECK:         store <4 x i32> [[L0]], ptr addrspace(1) {{.*}}, align 16{{$}}
; CHECK:       memmove.false:
; CHECK:         [[L1:%.*]] = load <4 x i32>, ptr addrspace(1) {{.*}}, align 16{{$}}
; CHECK:         store <4 x i32> [[L1]], ptr addrspace(1) {{.*}}, align 16{{$}}
; CHECK:       memmove.post:
  call void @llvm.memmove.p1.p1.i64(ptr addrspace(1) align 16 %dst, ptr addrspace(1) align 16 %src, i64 16, i1 false)
  ret void
}

define void @diff_align(ptr addrspace(1) %dst, ptr addrspace(1) %src) {
; CHECK-LABEL: @diff_align(
; CHECK:       memmove.true:
; CHECK:         [[L0:%.*]] = load <4 x i32>, ptr addrspace(1) {{.*}}, align 4{{$}}
; CHECK:         store <4 x i32> [[L0]], ptr addrspace(1) {{.*}}, align 16{{$}}
; CHECK:       memmove.false:
; CHECK:         [[L1:%.*]] = load <4 x i32>, ptr addrspace(1) {{.*}}, align 4{{$}}
; CHECK:         store <4 x i32> [[L1]], ptr addrspace(1) {{.*}}, align 16{{$}}
; CHECK:       memmove.post:
  call void @llvm.memmove.p1.p1.i64(ptr addrspace(1) align 16 %dst, ptr addrspace(1) align 4 %src, i64 16, i1 false)
  ret void
}

define void @cross_as(ptr addrspace(3) %dst, ptr addrspace(1) %src) {
; CHECK-LABEL: @cross_as(
; CHECK-NOT:     memmove.true
; CHECK:         [[L:%.*]] = load <4 x i32>, ptr addrspace(1) {{.*}}, align 16{{$}}
; CHECK:         store <4 x i32> [[L]], ptr addrspace(3) {{.*}}, align 16{{$}}
  call void @llvm.memmove.p3.p1.i64(ptr addrspace(3) align 16 %dst, ptr addrspace(1) align 16 %src, i64 16, i1 false)
  ret void
}

define void @rem_offset(ptr addrspace(1) %dst, ptr addrspace(1) %src) {
; CHECK-LABEL: @rem_offset(
; CHECK:       memmove.true:
; CHECK-NEXT:    [[SRC16:%.*]] = getelementptr i8, ptr addrspace(1) %src, i32 16
; CHECK-NEXT:    [[DST16:%.*]] = getelementptr i8, ptr addrspace(1) %dst, i32 16
; CHECK-NEXT:    [[L0:%.*]] = load i32, ptr addrspace(1) [[SRC16]], align 16{{$}}
; CHECK-NEXT:    store i32 [[L0]], ptr addrspace(1) [[DST16]], align 16{{$}}
; CHECK-NEXT:    [[SRC0:%.*]] = getelementptr i8, ptr addrspace(1) %src, i32 0
; CHECK-NEXT:    [[DST0:%.*]] = getelementptr i8, ptr addrspace(1) %dst, i32 0
; CHECK-NEXT:    [[L1:%.*]] = load <4 x i32>, ptr addrspace(1) [[SRC0]], align 16{{$}}
; CHECK-NEXT:    store <4 x i32> [[L1]], ptr addrspace(1) [[DST0]], align 16{{$}}
; CHECK:       memmove.false:
; CHECK-NEXT:    [[L2:%.*]] = load <4 x i32>, ptr addrspace(1) %src, align 16{{$}}
; CHECK-NEXT:    store <4 x i32> [[L2]], ptr addrspace(1) %dst, align 16{{$}}
; CHECK-NEXT:    [[SRC16F:%.*]] = getelementptr i8, ptr addrspace(1) %src, i32 16
; CHECK-NEXT:    [[DST16F:%.*]] = getelementptr i8, ptr addrspace(1) %dst, i32 16
; CHECK-NEXT:    [[L3:%.*]] = load i32, ptr addrspace(1) [[SRC16F]], align 4{{$}}
; CHECK-NEXT:    store i32 [[L3]], ptr addrspace(1) [[DST16F]], align 4{{$}}
; CHECK:       memmove.post:
  call void @llvm.memmove.p1.p1.i64(ptr addrspace(1) align 16 %dst, ptr addrspace(1) align 16 %src, i64 20, i1 false)
  ret void
}

; Reverse copy goes from the last 32-byte chunk to the first, forward copy the other way.
define void @full_vec(ptr addrspace(1) %dst, ptr addrspace(1) %src) {
; CHECK-LABEL: @full_vec(
; CHECK:       memmove.true:
; CHECK-NEXT:    [[SRC1:%.*]] = getelementptr <8 x i32>, ptr addrspace(1) %src, i32 1
; CHECK-NEXT:    [[DST1:%.*]] = getelementptr <8 x i32>, ptr addrspace(1) %dst, i32 1
; CHECK-NEXT:    [[L0:%.*]] = load <8 x i32>, ptr addrspace(1) [[SRC1]], align 4{{$}}
; CHECK-NEXT:    store <8 x i32> [[L0]], ptr addrspace(1) [[DST1]], align 32{{$}}
; CHECK-NEXT:    [[SRC0:%.*]] = getelementptr <8 x i32>, ptr addrspace(1) %src, i32 0
; CHECK-NEXT:    [[DST0:%.*]] = getelementptr <8 x i32>, ptr addrspace(1) %dst, i32 0
; CHECK-NEXT:    [[L1:%.*]] = load <8 x i32>, ptr addrspace(1) [[SRC0]], align 4{{$}}
; CHECK-NEXT:    store <8 x i32> [[L1]], ptr addrspace(1) [[DST0]], align 32{{$}}
; CHECK:       memmove.false:
; CHECK-NEXT:    [[SRC0F:%.*]] = getelementptr <8 x i32>, ptr addrspace(1) %src, i32 0
; CHECK-NEXT:    [[DST0F:%.*]] = getelementptr <8 x i32>, ptr addrspace(1) %dst, i32 0
; CHECK-NEXT:    [[L2:%.*]] = load <8 x i32>, ptr addrspace(1) [[SRC0F]], align 4{{$}}
; CHECK-NEXT:    store <8 x i32> [[L2]], ptr addrspace(1) [[DST0F]], align 32{{$}}
; CHECK-NEXT:    [[SRC1F:%.*]] = getelementptr <8 x i32>, ptr addrspace(1) %src, i32 1
; CHECK-NEXT:    [[DST1F:%.*]] = getelementptr <8 x i32>, ptr addrspace(1) %dst, i32 1
; CHECK-NEXT:    [[L3:%.*]] = load <8 x i32>, ptr addrspace(1) [[SRC1F]], align 4{{$}}
; CHECK-NEXT:    store <8 x i32> [[L3]], ptr addrspace(1) [[DST1F]], align 32{{$}}
; CHECK:       memmove.post:
  call void @llvm.memmove.p1.p1.i64(ptr addrspace(1) align 32 %dst, ptr addrspace(1) align 4 %src, i64 64, i1 false)
  ret void
}

define void @loop(ptr addrspace(1) %dst, ptr addrspace(1) %src) {
; CHECK-LABEL: @loop(
; CHECK:       memcpy.body:
; CHECK:         [[L0:%.*]] = load <8 x i32>, ptr addrspace(1) {{.*}}, align 32{{$}}
; CHECK:         store <8 x i32> [[L0]], ptr addrspace(1) {{.*}}, align 4{{$}}
; CHECK:       memmmove.body:
; CHECK:         [[L1:%.*]] = load <8 x i32>, ptr addrspace(1) {{.*}}, align 32{{$}}
; CHECK:         store <8 x i32> [[L1]], ptr addrspace(1) {{.*}}, align 4{{$}}
  call void @llvm.memmove.p1.p1.i64(ptr addrspace(1) align 4 %dst, ptr addrspace(1) align 32 %src, i64 384, i1 false)
  ret void
}

define void @dyn_len(ptr addrspace(1) %dst, ptr addrspace(1) %src, i64 %n) {
; CHECK-LABEL: @dyn_len(
; CHECK:       memcpy.body:
; CHECK:         [[L0:%.*]] = load i8, ptr addrspace(1) {{.*}}, align 1{{$}}
; CHECK:         store i8 [[L0]], ptr addrspace(1) {{.*}}, align 1{{$}}
; CHECK:       memmove.body:
; CHECK:         [[L1:%.*]] = load i8, ptr addrspace(1) {{.*}}, align 1{{$}}
; CHECK:         store i8 [[L1]], ptr addrspace(1) {{.*}}, align 1{{$}}
  call void @llvm.memmove.p1.p1.i64(ptr addrspace(1) align 16 %dst, ptr addrspace(1) align 16 %src, i64 %n, i1 false)
  ret void
}

; Alignment above 32 bits is kept.
define void @huge_align(ptr addrspace(1) %dst, ptr addrspace(1) %src) {
; CHECK-LABEL: @huge_align(
; CHECK:       memmove.true:
; CHECK:         [[L0:%.*]] = load <4 x i32>, ptr addrspace(1) {{.*}}, align 4294967296{{$}}
; CHECK-NEXT:    store <4 x i32> [[L0]], ptr addrspace(1) {{.*}}, align 16{{$}}
; CHECK:       memmove.false:
; CHECK-NEXT:    [[L1:%.*]] = load <4 x i32>, ptr addrspace(1) %src, align 16{{$}}
; CHECK-NEXT:    store <4 x i32> [[L1]], ptr addrspace(1) %dst, align 16{{$}}
; CHECK:       memmove.post:
  call void @llvm.memmove.p1.p1.i64(ptr addrspace(1) align 16 %dst, ptr addrspace(1) align 4294967296 %src, i64 16, i1 false)
  ret void
}

define void @no_align(ptr addrspace(1) %dst, ptr addrspace(1) %src) {
; CHECK-LABEL: @no_align(
; CHECK:       memmove.true:
; CHECK:         [[L0:%.*]] = load <4 x i32>, ptr addrspace(1) {{.*}}, align 1{{$}}
; CHECK:         store <4 x i32> [[L0]], ptr addrspace(1) {{.*}}, align 1{{$}}
; CHECK:       memmove.false:
; CHECK:         [[L1:%.*]] = load <4 x i32>, ptr addrspace(1) {{.*}}, align 1{{$}}
; CHECK:         store <4 x i32> [[L1]], ptr addrspace(1) {{.*}}, align 1{{$}}
; CHECK:       memmove.post:
  call void @llvm.memmove.p1.p1.i64(ptr addrspace(1) %dst, ptr addrspace(1) %src, i64 16, i1 false)
  ret void
}

; <3 x i32> remainder at offset 16.
define void @vec3_rem(ptr addrspace(1) %dst, ptr addrspace(1) %src) {
; CHECK-LABEL: @vec3_rem(
; CHECK:       memmove.true:
; CHECK-NEXT:    [[SRC16:%.*]] = getelementptr i8, ptr addrspace(1) %src, i32 16
; CHECK-NEXT:    [[DST16:%.*]] = getelementptr i8, ptr addrspace(1) %dst, i32 16
; CHECK-NEXT:    [[L0:%.*]] = load <3 x i32>, ptr addrspace(1) [[SRC16]], align 8{{$}}
; CHECK-NEXT:    store <3 x i32> [[L0]], ptr addrspace(1) [[DST16]], align 8{{$}}
; CHECK-NEXT:    [[SRC0:%.*]] = getelementptr i8, ptr addrspace(1) %src, i32 0
; CHECK-NEXT:    [[DST0:%.*]] = getelementptr i8, ptr addrspace(1) %dst, i32 0
; CHECK-NEXT:    [[L1:%.*]] = load <4 x i32>, ptr addrspace(1) [[SRC0]], align 8{{$}}
; CHECK-NEXT:    store <4 x i32> [[L1]], ptr addrspace(1) [[DST0]], align 8{{$}}
; CHECK:       memmove.false:
; CHECK-NEXT:    [[L2:%.*]] = load <4 x i32>, ptr addrspace(1) %src, align 8{{$}}
; CHECK-NEXT:    store <4 x i32> [[L2]], ptr addrspace(1) %dst, align 8{{$}}
; CHECK-NEXT:    [[SRC16F:%.*]] = getelementptr i8, ptr addrspace(1) %src, i32 16
; CHECK-NEXT:    [[DST16F:%.*]] = getelementptr i8, ptr addrspace(1) %dst, i32 16
; CHECK-NEXT:    [[L3:%.*]] = load <3 x i32>, ptr addrspace(1) [[SRC16F]], align 4{{$}}
; CHECK-NEXT:    store <3 x i32> [[L3]], ptr addrspace(1) [[DST16F]], align 4{{$}}
; CHECK:       memmove.post:
  call void @llvm.memmove.p1.p1.i64(ptr addrspace(1) align 8 %dst, ptr addrspace(1) align 8 %src, i64 28, i1 false)
  ret void
}

; i32 at offset 0, <2 x i8> at 4, i8 at 6.
define void @byte_tail(ptr addrspace(1) %dst, ptr addrspace(1) %src) {
; CHECK-LABEL: @byte_tail(
; CHECK:       memmove.true:
; CHECK-NEXT:    [[SRC6:%.*]] = getelementptr i8, ptr addrspace(1) %src, i32 6
; CHECK-NEXT:    [[DST6:%.*]] = getelementptr i8, ptr addrspace(1) %dst, i32 6
; CHECK-NEXT:    [[L0:%.*]] = load i8, ptr addrspace(1) [[SRC6]], align 2{{$}}
; CHECK-NEXT:    store i8 [[L0]], ptr addrspace(1) [[DST6]], align 2{{$}}
; CHECK-NEXT:    [[SRC4:%.*]] = getelementptr i8, ptr addrspace(1) %src, i32 4
; CHECK-NEXT:    [[DST4:%.*]] = getelementptr i8, ptr addrspace(1) %dst, i32 4
; CHECK-NEXT:    [[L1:%.*]] = load <2 x i8>, ptr addrspace(1) [[SRC4]], align 4{{$}}
; CHECK-NEXT:    store <2 x i8> [[L1]], ptr addrspace(1) [[DST4]], align 2{{$}}
; CHECK-NEXT:    [[SRC0:%.*]] = getelementptr i8, ptr addrspace(1) %src, i32 0
; CHECK-NEXT:    [[DST0:%.*]] = getelementptr i8, ptr addrspace(1) %dst, i32 0
; CHECK-NEXT:    [[L2:%.*]] = load i32, ptr addrspace(1) [[SRC0]], align 8{{$}}
; CHECK-NEXT:    store i32 [[L2]], ptr addrspace(1) [[DST0]], align 2{{$}}
; CHECK:       memmove.false:
; CHECK-NEXT:    [[L3:%.*]] = load i32, ptr addrspace(1) %src, align 4{{$}}
; CHECK-NEXT:    store i32 [[L3]], ptr addrspace(1) %dst, align 2{{$}}
; CHECK-NEXT:    [[SRC4F:%.*]] = getelementptr i8, ptr addrspace(1) %src, i32 4
; CHECK-NEXT:    [[DST4F:%.*]] = getelementptr i8, ptr addrspace(1) %dst, i32 4
; CHECK-NEXT:    [[L4:%.*]] = load <2 x i8>, ptr addrspace(1) [[SRC4F]], align 2{{$}}
; CHECK-NEXT:    store <2 x i8> [[L4]], ptr addrspace(1) [[DST4F]], align 2{{$}}
; CHECK-NEXT:    [[SRC6F:%.*]] = getelementptr i8, ptr addrspace(1) %src, i32 6
; CHECK-NEXT:    [[DST6F:%.*]] = getelementptr i8, ptr addrspace(1) %dst, i32 6
; CHECK-NEXT:    [[L5:%.*]] = load i8, ptr addrspace(1) [[SRC6F]], align 1{{$}}
; CHECK-NEXT:    store i8 [[L5]], ptr addrspace(1) [[DST6F]], align 1{{$}}
; CHECK:       memmove.post:
  call void @llvm.memmove.p1.p1.i64(ptr addrspace(1) align 2 %dst, ptr addrspace(1) align 8 %src, i64 7, i1 false)
  ret void
}

define void @generic(ptr addrspace(4) %dst, ptr addrspace(4) %src) {
; CHECK-LABEL: @generic(
; CHECK:         icmp ult ptr addrspace(4) %src, %dst
; CHECK:       memmove.true:
; CHECK:         [[L0:%.*]] = load <4 x i32>, ptr addrspace(4) {{.*}}, align 16{{$}}
; CHECK:         store <4 x i32> [[L0]], ptr addrspace(4) {{.*}}, align 16{{$}}
; CHECK:       memmove.false:
; CHECK:         [[L1:%.*]] = load <4 x i32>, ptr addrspace(4) {{.*}}, align 16{{$}}
; CHECK:         store <4 x i32> [[L1]], ptr addrspace(4) {{.*}}, align 16{{$}}
; CHECK:       memmove.post:
  call void @llvm.memmove.p4.p4.i64(ptr addrspace(4) align 16 %dst, ptr addrspace(4) align 16 %src, i64 16, i1 false)
  ret void
}

define void @volatile(ptr addrspace(1) %dst, ptr addrspace(1) %src) {
; CHECK-LABEL: @volatile(
; CHECK:       memmove.true:
; CHECK:         [[L0:%.*]] = load volatile <4 x i32>, ptr addrspace(1) {{.*}}, align 16{{$}}
; CHECK:         store volatile <4 x i32> [[L0]], ptr addrspace(1) {{.*}}, align 16{{$}}
; CHECK:       memmove.false:
; CHECK:         [[L1:%.*]] = load volatile <4 x i32>, ptr addrspace(1) {{.*}}, align 16{{$}}
; CHECK:         store volatile <4 x i32> [[L1]], ptr addrspace(1) {{.*}}, align 16{{$}}
; CHECK:       memmove.post:
  call void @llvm.memmove.p1.p1.i64(ptr addrspace(1) align 16 %dst, ptr addrspace(1) align 16 %src, i64 16, i1 true)
  ret void
}

declare void @llvm.memmove.p1.p1.i64(ptr addrspace(1), ptr addrspace(1), i64, i1)
declare void @llvm.memmove.p3.p1.i64(ptr addrspace(3), ptr addrspace(1), i64, i1)
declare void @llvm.memmove.p4.p4.i64(ptr addrspace(4), ptr addrspace(4), i64, i1)
