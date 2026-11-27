;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; RUN: igc_opt --opaque-pointers -S -platformbmg --inputocl -igc-memopt %s | FileCheck %s

target datalayout = "e-p:64:64-p1:64:64-v96:128"

; Equal prefix indices step over 64 or 128 elements depending on the GEP source type.
; CHECK-LABEL: @different_array_strides(
; CHECK: load i32, ptr addrspace(1) %p0
; CHECK: load i32, ptr addrspace(1) %p1
define spir_kernel void @different_array_strides(ptr addrspace(1) %p, ptr addrspace(1) %out, i8 %a, i8 %b) {
  %i = add i8 %a, %b
  %b1 = add nuw i8 %b, 1
  %j = add nuw i8 %a, %b1
  %ix = zext i8 %i to i64
  %jx = zext i8 %j to i64
  %p0 = getelementptr [64 x i32], ptr addrspace(1) %p, i64 1, i64 %ix
  %p1 = getelementptr [128 x i32], ptr addrspace(1) %p, i64 1, i64 %jx
  %x = load i32, ptr addrspace(1) %p0, align 4
  %y = load i32, ptr addrspace(1) %p1, align 4
  %v = add i32 %x, %y
  store i32 %v, ptr addrspace(1) %out, align 4
  ret void
}

; Each three-element vector occupies four lanes in an array.
; CHECK-LABEL: @padded_vector_stride(
; CHECK: [[WIDE:%.*]] = load <7 x i32>, ptr addrspace(1) %p0
; CHECK: extractelement <7 x i32> [[WIDE]], i32 4
; CHECK: extractelement <7 x i32> [[WIDE]], i32 5
; CHECK: extractelement <7 x i32> [[WIDE]], i32 6
define spir_kernel void @padded_vector_stride(ptr addrspace(1) %p, ptr addrspace(1) %out, i8 %a, i8 %b) {
  %i = add i8 %a, %b
  %b1 = add nuw i8 %b, 1
  %j = add nuw i8 %a, %b1
  %ix = zext i8 %i to i64
  %jx = zext i8 %j to i64
  %p0 = getelementptr <3 x i32>, ptr addrspace(1) %p, i64 %ix
  %p1 = getelementptr <3 x i32>, ptr addrspace(1) %p, i64 %jx
  %x = load <3 x i32>, ptr addrspace(1) %p0, align 4
  %y = load <3 x i32>, ptr addrspace(1) %p1, align 4
  %v = add <3 x i32> %x, %y
  store <3 x i32> %v, ptr addrspace(1) %out, align 4
  ret void
}

; Casting to generic pointers preserves the distinction between local and private memory.
; CHECK-LABEL: @inttoptr_address_spaces(
; CHECK: store <2 x i32> <i32 1, i32 2>, ptr addrspace(4) %local0
; CHECK: store i32 3, ptr addrspace(4) %private
define spir_kernel void @inttoptr_address_spaces(i64 %base, i64 %off) {
  %o1 = add i64 %off, 4
  %o2 = add i64 %off, 8
  %a0 = add i64 %base, %off
  %a1 = add i64 %base, %o1
  %a2 = add i64 %base, %o2
  %l0 = inttoptr i64 %a0 to ptr addrspace(3)
  %l1 = inttoptr i64 %a1 to ptr addrspace(3)
  %p2 = inttoptr i64 %a2 to ptr
  %local0 = addrspacecast ptr addrspace(3) %l0 to ptr addrspace(4)
  %local1 = addrspacecast ptr addrspace(3) %l1 to ptr addrspace(4)
  %private = addrspacecast ptr %p2 to ptr addrspace(4)
  store i32 1, ptr addrspace(4) %local0
  store i32 2, ptr addrspace(4) %local1
  store i32 3, ptr addrspace(4) %private
  ret void
}

; Setting bit zero of an even index advances one element under either extension.
; CHECK-LABEL: @even_odd(
; CHECK: load <2 x i32>, ptr addrspace(1) %p0
; CHECK: store <2 x i32> {{.*}}, ptr addrspace(1) %q0
define spir_kernel void @even_odd(ptr addrspace(1) %src, ptr addrspace(1) %dst, i32 %i) {
  %even = shl i32 %i, 1
  %odd = or i32 %even, 1
  %s0 = sext i32 %even to i64
  %s1 = sext i32 %odd to i64
  %p0 = getelementptr i32, ptr addrspace(1) %src, i64 %s0
  %p1 = getelementptr i32, ptr addrspace(1) %src, i64 %s1
  %a = load i32, ptr addrspace(1) %p0
  %b = load i32, ptr addrspace(1) %p1
  %u0 = zext i32 %even to i64
  %u1 = zext i32 %odd to i64
  %q0 = getelementptr i32, ptr addrspace(1) %dst, i64 %u0
  %q1 = getelementptr i32, ptr addrspace(1) %dst, i64 %u1
  store i32 %a, ptr addrspace(1) %q0
  store i32 %b, ptr addrspace(1) %q1
  ret void
}

; If bit zero was already set, both stores write the same element.
; CHECK-LABEL: @or_may_overlap(
; CHECK: store i32 1, ptr addrspace(1) %p0
; CHECK: store i32 2, ptr addrspace(1) %p1
define spir_kernel void @or_may_overlap(ptr addrspace(1) %p, i32 %i) {
  %j = or i32 %i, 1
  %u0 = zext i32 %i to i64
  %u1 = zext i32 %j to i64
  %p0 = getelementptr i32, ptr addrspace(1) %p, i64 %u0
  %p1 = getelementptr i32, ptr addrspace(1) %p, i64 %u1
  store i32 1, ptr addrspace(1) %p0
  store i32 2, ptr addrspace(1) %p1
  ret void
}

; For i = -2 and k = 0 all signed operations are defined, but zext gives 255 and 0.
; CHECK-LABEL: @zext_signed_terms(
; CHECK: store i32 1, ptr addrspace(1) %p0
; CHECK: store i32 2, ptr addrspace(1) %p1
define spir_kernel void @zext_signed_terms(ptr addrspace(1) %p, i8 %i, i8 %k) {
  %a = add nsw i8 %i, 1
  %b = add nsw i8 %i, 2
  %j0 = sub nsw i8 %a, %k
  %j1 = sub nsw i8 %b, %k
  %u0 = zext i8 %j0 to i64
  %u1 = zext i8 %j1 to i64
  %p0 = getelementptr i32, ptr addrspace(1) %p, i64 %u0
  %p1 = getelementptr i32, ptr addrspace(1) %p, i64 %u1
  store i32 1, ptr addrspace(1) %p0
  store i32 2, ptr addrspace(1) %p1
  ret void
}

!igc.functions = !{!0, !1, !2, !5, !6, !7}
!0 = !{ptr @different_array_strides, !3}
!1 = !{ptr @padded_vector_stride, !3}
!2 = !{ptr @inttoptr_address_spaces, !3}
!3 = !{!4}
!4 = !{!"function_type", i32 0}
!5 = !{ptr @even_odd, !3}
!6 = !{ptr @or_may_overlap, !3}
!7 = !{ptr @zext_signed_terms, !3}
