;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; REQUIRES: llvm-16-plus
; RUN: igc_opt --opaque-pointers -S -platformbmg --basic-aa -igc-memopt %s | FileCheck %s

target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "spir64-unknown-unknown"

; Hoist the merge value of %b above %a and merge.
; CHECK-LABEL: @hoist(
; CHECK: %def = add i32 %x, 42
; CHECK: PredicatedLoad.v2i32
; CHECK-NOT: PredicatedLoad.i32
; CHECK: ret void
define void @hoist(ptr addrspace(1) %src, ptr addrspace(1) %dst, i32 %x, i1 %pred) {
  %p1 = getelementptr inbounds i32, ptr addrspace(1) %src, i64 1
  %a = call i32 @llvm.genx.GenISA.PredicatedLoad.i32.p1.i32(ptr addrspace(1) %src, i64 4, i1 %pred, i32 13)
  %def = add i32 %x, 42
  %b = call i32 @llvm.genx.GenISA.PredicatedLoad.i32.p1.i32(ptr addrspace(1) %p1, i64 4, i1 %pred, i32 %def)
  %s = add i32 %a, %b
  store i32 %s, ptr addrspace(1) %dst, align 4
  ret void
}

; Don't merge if the merge value of %b depends on %a and can't be hoisted.
; CHECK-LABEL: @no_hoist(
; CHECK-NOT: PredicatedLoad.v2i32
; CHECK: %a = call i32 @llvm.genx.GenISA.PredicatedLoad.i32
; CHECK-NOT: PredicatedLoad.v2i32
; CHECK: %b = call i32 @llvm.genx.GenISA.PredicatedLoad.i32
; CHECK-NOT: PredicatedLoad.v2i32
; CHECK: ret void
define void @no_hoist(ptr addrspace(1) %src, ptr addrspace(1) %dst, i1 %pred) {
  %p1 = getelementptr inbounds i32, ptr addrspace(1) %src, i64 1
  %a = call i32 @llvm.genx.GenISA.PredicatedLoad.i32.p1.i32(ptr addrspace(1) %src, i64 4, i1 %pred, i32 13)
  %def = add i32 %a, 42
  %b = call i32 @llvm.genx.GenISA.PredicatedLoad.i32.p1.i32(ptr addrspace(1) %p1, i64 4, i1 %pred, i32 %def)
  %s = add i32 %a, %b
  store i32 %s, ptr addrspace(1) %dst, align 4
  ret void
}

; Don't hoist a merge value that reads memory, it could cross a store.
; CHECK-LABEL: @no_hoist_load(
; CHECK-NOT: PredicatedLoad.v2i32
; CHECK: %a = call i32 @llvm.genx.GenISA.PredicatedLoad.i32
; CHECK-NEXT: store i32 1, ptr %priv
; CHECK-NEXT: %m = load i32, ptr %priv
; CHECK-NEXT: %b = call i32 @llvm.genx.GenISA.PredicatedLoad.i32
; CHECK-NOT: PredicatedLoad.v2i32
; CHECK: ret void
define void @no_hoist_load(ptr addrspace(1) %src, ptr addrspace(1) %dst, i1 %pred) {
  %priv = alloca i32, align 4
  store i32 0, ptr %priv, align 4
  %p1 = getelementptr inbounds i32, ptr addrspace(1) %src, i64 1
  %a = call i32 @llvm.genx.GenISA.PredicatedLoad.i32.p1.i32(ptr addrspace(1) %src, i64 4, i1 %pred, i32 13)
  store i32 1, ptr %priv, align 4
  %m = load i32, ptr %priv, align 4
  %b = call i32 @llvm.genx.GenISA.PredicatedLoad.i32.p1.i32(ptr addrspace(1) %p1, i64 4, i1 %pred, i32 %m)
  %s = add i32 %a, %b
  store i32 %s, ptr addrspace(1) %dst, align 4
  ret void
}

declare i32 @llvm.genx.GenISA.PredicatedLoad.i32.p1.i32(ptr addrspace(1), i64, i1, i32)

!igc.functions = !{!0, !3, !4}
!0 = !{ptr @hoist, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
!3 = !{ptr @no_hoist, !1}
!4 = !{ptr @no_hoist_load, !1}
