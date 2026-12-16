;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; A variable-sized alloca in one function must not affect the next one.

; RUN: %opt_opaque_ptrs %use_old_pass_manager% -GenXPrologEpilogInsertion -mattr=+ocl_runtime \
; RUN: -march=genx64 -mcpu=XeLPG -mtriple=spir64-unknown-unknown -S < %s | FileCheck %s
; RUN: %opt_new_pm_opaque -passes=GenXPrologEpilogInsertion -mattr=+ocl_runtime \
; RUN: -march=genx64 -mcpu=XeLPG -mtriple=spir64-unknown-unknown -S < %s | FileCheck %s

; CHECK-LABEL: @vla
; CHECK: and i64 %{{[^ ]+}}, -16
; CHECK-LABEL: @fixed
; CHECK-NOT: and i64
; CHECK: add i64 %{{[^ ]+}}, 16
; CHECK-NOT: and i64
; CHECK: ret void

define internal spir_func void @vla(i32 %n, i32 %v) {
  %a = alloca i32, i32 %n, align 4
  store i32 %v, ptr %a, align 4
  ret void
}

define internal spir_func void @fixed(i32 %v) {
  %a = alloca i32, align 4
  store i32 %v, ptr %a, align 4
  ret void
}
