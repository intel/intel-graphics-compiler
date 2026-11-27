;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; RUN: igc_opt --opaque-pointers -S -platformbmg --inputocl -igc-memopt %s | FileCheck %s
; RUN: igc_opt --opaque-pointers -S -platformdg2 --inputocl -igc-memopt %s | FileCheck %s

; mergeload_gep_canon_off.ll checks merges that need the sext and zext index proofs.

; At i = 255 the second load reads p[0]. The two output stores are always adjacent.
; CHECK-LABEL: @zext_wrap_load(
; CHECK: load i32, ptr addrspace(1) %p0
; CHECK: load i32, ptr addrspace(1) %p1
; CHECK: store <2 x i32> {{.*}}, ptr addrspace(1) %out
define spir_kernel void @zext_wrap_load(ptr addrspace(1) %p, ptr addrspace(1) %out, i8 %i) {
entry:
  %i0 = zext i8 %i to i64
  %p0 = getelementptr inbounds i32, ptr addrspace(1) %p, i64 %i0
  %a = load i32, ptr addrspace(1) %p0, align 4
  %j = add i8 %i, 1
  %i1 = zext i8 %j to i64
  %p1 = getelementptr inbounds i32, ptr addrspace(1) %p, i64 %i1
  %b = load i32, ptr addrspace(1) %p1, align 4
  store i32 %a, ptr addrspace(1) %out, align 4
  %out1 = getelementptr inbounds i32, ptr addrspace(1) %out, i64 1
  store i32 %b, ptr addrspace(1) %out1, align 4
  ret void
}

; Both indices are odd, but 255 + 2 wraps to 1. Nonzero is insufficient for a step of two.
; CHECK-LABEL: @zext_wrap_by_two(
; CHECK: load <2 x i32>, ptr addrspace(1) %p0
; CHECK: load <2 x i32>, ptr addrspace(1) %p1
define spir_func <2 x i32> @zext_wrap_by_two(ptr addrspace(1) %p, i8 %i) {
  %odd = or i8 %i, 1
  %i0 = zext i8 %odd to i64
  %p0 = getelementptr inbounds i32, ptr addrspace(1) %p, i64 %i0
  %a = load <2 x i32>, ptr addrspace(1) %p0, align 4
  %j = add i8 %odd, 2
  %i1 = zext i8 %j to i64
  %p1 = getelementptr inbounds i32, ptr addrspace(1) %p, i64 %i1
  %b = load <2 x i32>, ptr addrspace(1) %p1, align 4
  %s = add <2 x i32> %a, %b
  ret <2 x i32> %s
}

; At i = 127 the second load reads p[-128].
; CHECK-LABEL: @sext_wrap_load(
; CHECK: load i32, ptr addrspace(1) %p0
; CHECK: load i32, ptr addrspace(1) %p1
define spir_func i32 @sext_wrap_load(ptr addrspace(1) %p, i8 %i) {
  %i0 = sext i8 %i to i64
  %p0 = getelementptr inbounds i32, ptr addrspace(1) %p, i64 %i0
  %a = load i32, ptr addrspace(1) %p0, align 4
  %j = add i8 %i, 1
  %i1 = sext i8 %j to i64
  %p1 = getelementptr inbounds i32, ptr addrspace(1) %p, i64 %i1
  %b = load i32, ptr addrspace(1) %p1, align 4
  %s = add i32 %a, %b
  ret i32 %s
}

; GEP sign-extends an i16 index. At -32768 the decrement wraps to 32767.
; CHECK-LABEL: @implicit_wrap_store(
; CHECK: store i32 1, ptr addrspace(1) %p0
; CHECK: store i32 2, ptr addrspace(1) %p1
define spir_kernel void @implicit_wrap_store(ptr addrspace(1) %p, i16 %i) {
  %p0 = getelementptr inbounds i32, ptr addrspace(1) %p, i16 %i
  store i32 1, ptr addrspace(1) %p0, align 4
  %j = add i16 %i, -1
  %p1 = getelementptr inbounds i32, ptr addrspace(1) %p, i16 %j
  store i32 2, ptr addrspace(1) %p1, align 4
  ret void
}

; inttoptr zero-extends after the i32 add. At -4 the addresses are 0xfffffffc and 0.
; CHECK-LABEL: @inttoptr_wrap_load(
; CHECK: load i32, ptr addrspace(1) %p0
; CHECK: load i32, ptr addrspace(1) %p1
define spir_func i32 @inttoptr_wrap_load(i32 %x) {
  %p0 = inttoptr i32 %x to ptr addrspace(1)
  %a = load i32, ptr addrspace(1) %p0, align 4
  %next = add i32 %x, 4
  %p1 = inttoptr i32 %next to ptr addrspace(1)
  %b = load i32, ptr addrspace(1) %p1, align 4
  %sum = add i32 %a, %b
  ret i32 %sum
}

; 0x7ffffffc and 0x80000000 stay four bytes apart after zero-extension.
; CHECK-LABEL: @inttoptr_adjacent_constants(
; CHECK: load <2 x i32>, ptr addrspace(1) %p0
define spir_func i32 @inttoptr_adjacent_constants() {
  %p0 = inttoptr i32 2147483644 to ptr addrspace(1)
  %a = load i32, ptr addrspace(1) %p0, align 4
  %p1 = inttoptr i32 -2147483648 to ptr addrspace(1)
  %b = load i32, ptr addrspace(1) %p1, align 4
  %sum = add i32 %a, %b
  ret i32 %sum
}

!igc.functions = !{!0, !3, !4, !5, !6, !7}
!0 = !{ptr @zext_wrap_load, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
!3 = !{ptr @zext_wrap_by_two, !1}
!4 = !{ptr @sext_wrap_load, !1}
!5 = !{ptr @implicit_wrap_store, !1}
!6 = !{ptr @inttoptr_wrap_load, !1}
!7 = !{ptr @inttoptr_adjacent_constants, !1}
