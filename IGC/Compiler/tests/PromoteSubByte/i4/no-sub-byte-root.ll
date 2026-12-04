;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================


; RUN: igc_opt --opaque-pointers -igc-promote-sub-byte -S %s -o %t.ll
; RUN: FileCheck %s --input-file=%t.ll --check-prefixes=CHECK,%if llvm-22-plus %{CHECK-LLVM22%} %else %{CHECK-PRE22%}

;
; Tests for i4 values that are never loaded, stored or passed to a call
;

; CHECK-LABEL: define spir_func void @insertelement_bitcast(ptr %src, ptr %dst)
; CHECK: %x0 = load i8, ptr %src, align 1
; CHECK-NEXT: %x1 = load i8, ptr %p1, align 1
; CHECK-NEXT: %1 = call <2 x i8> @llvm.genx.GenISA.Int4VectorUnpack.v2i8.v1i8(<1 x i8> zeroinitializer, i8 0)
; CHECK-NEXT: %2 = insertelement <2 x i8> %1, i8 %x0, i32 0
; CHECK-PRE22-NEXT: %3 = and <2 x i8> %2, <i8 15, i8 15>
; CHECK-LLVM22-NEXT: %3 = and <2 x i8> %2, splat (i8 15)
; CHECK-NEXT: %4 = insertelement <2 x i8> %3, i8 %x1, i32 1
; CHECK-NEXT: %5 = call <1 x i8> @llvm.genx.GenISA.Int4VectorPack.v1i8.v2i8(<2 x i8> %4)
; CHECK-NEXT: %6 = bitcast <1 x i8> %5 to i8
; CHECK-NEXT: store i8 %6, ptr %dst, align 1
define spir_func void @insertelement_bitcast(ptr %src, ptr %dst) {
  %p1 = getelementptr inbounds i8, ptr %src, i64 1
  %x0 = load i8, ptr %src, align 1
  %x1 = load i8, ptr %p1, align 1
  %n0 = trunc i8 %x0 to i4
  %n1 = trunc i8 %x1 to i4
  %v1 = insertelement <2 x i4> zeroinitializer, i4 %n0, i32 0
  %v2 = insertelement <2 x i4> %v1, i4 %n1, i32 1
  %r = bitcast <2 x i4> %v2 to i8
  store i8 %r, ptr %dst, align 1
  ret void
}

; CHECK-LABEL: define spir_func void @bitcast_roundtrip(ptr %src, ptr %dst)
; CHECK-NEXT: %x = load i32, ptr %src, align 4
; CHECK-NEXT: %1 = bitcast i32 %x to <4 x i8>
; CHECK-NEXT: %2 = call <8 x i8> @llvm.genx.GenISA.Int4VectorUnpack.v8i8.v4i8(<4 x i8> %1, i8 0)
; CHECK-NEXT: %3 = shufflevector <8 x i8> %2, <8 x i8> poison, <8 x i32> <i32 7, i32 6, i32 5, i32 4, i32 3, i32 2, i32 1, i32 0>
; CHECK-NEXT: %4 = call <4 x i8> @llvm.genx.GenISA.Int4VectorPack.v4i8.v8i8(<8 x i8> %3)
; CHECK-NEXT: %5 = bitcast <4 x i8> %4 to i32
; CHECK-NEXT: store i32 %5, ptr %dst, align 4
define spir_func void @bitcast_roundtrip(ptr %src, ptr %dst) {
  %x = load i32, ptr %src, align 4
  %v = bitcast i32 %x to <8 x i4>
  %s = shufflevector <8 x i4> %v, <8 x i4> poison, <8 x i32> <i32 7, i32 6, i32 5, i32 4, i32 3, i32 2, i32 1, i32 0>
  %r = bitcast <8 x i4> %s to i32
  store i32 %r, ptr %dst, align 4
  ret void
}
