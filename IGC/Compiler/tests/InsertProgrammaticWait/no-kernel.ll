;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
;
; RUN: igc_opt --opaque-pointers -igc-insert-programmatic-wait -S < %s 2>&1 | FileCheck %s
; ------------------------------------------------
; InsertProgrammaticWait
; ------------------------------------------------
; A module without a kernel is not changed, in particular the wait is not declared.

; CHECK-NOT: ProgrammaticWait

define spir_func void @f(ptr addrspace(1) %out) {
  store i32 2, ptr addrspace(1) %out
  ret void
}
