;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
;
; RUN: igc_opt --opaque-pointers -enable-debugify -igc-insert-programmatic-wait -S < %s 2>&1 | FileCheck %s
; ------------------------------------------------
; InsertProgrammaticWait
; ------------------------------------------------
; The wait is inserted at the start of every kernel that does not call it, neither directly nor through a direct callee.
; A kernel has exactly one wait. Functions that are not kernels never get it.

; Debug-info related check
;
; CHECK-NOT: WARNING
; CHECK: CheckModuleDebugify: PASS

; A function that calls the wait.
define spir_func void @helper(ptr addrspace(1) %p) {
; CHECK-LABEL: @helper(
; CHECK:         call spir_func void @_Z29__spirv_ProgrammaticWaitINTELv()
; CHECK-NOT:     call spir_func void @_Z29__spirv_ProgrammaticWaitINTELv()
; CHECK:         ret void
;
  call spir_func void @_Z29__spirv_ProgrammaticWaitINTELv()
  ret void
}

; A function that calls the wait through the callee.
define spir_func void @middle(ptr addrspace(1) %p) {
; CHECK-LABEL: @middle(
; CHECK-NOT:     call spir_func void @_Z29__spirv_ProgrammaticWaitINTELv()
; CHECK:         call spir_func void @helper(
; CHECK-NOT:     call spir_func void @_Z29__spirv_ProgrammaticWaitINTELv()
; CHECK:         ret void
;
  call spir_func void @helper(ptr addrspace(1) %p)
  ret void
}

; A function that does not call the wait.
define spir_func void @plain_helper(ptr addrspace(1) %p) {
; CHECK-LABEL: @plain_helper(
; CHECK-NOT:     call spir_func void @_Z29__spirv_ProgrammaticWaitINTELv()
; CHECK:         store i32 0
; CHECK:         ret void
;
  store i32 0, ptr addrspace(1) %p
  ret void
}

; No wait in the kernel: it is inserted at the start, after the allocas.
define spir_kernel void @plain(ptr addrspace(1) %out) {
; CHECK-LABEL: @plain(
; CHECK:         alloca i32
; CHECK:         call spir_func void @_Z29__spirv_ProgrammaticWaitINTELv()
; CHECK-NOT:     call spir_func void @_Z29__spirv_ProgrammaticWaitINTELv()
; CHECK:         store i32 1
; CHECK:         ret void
;
  %buf = alloca i32, align 4
  store i32 1, ptr addrspace(1) %out
  ret void
}

; The kernel calls the wait itself: no second wait at the start.
define spir_kernel void @with_wait(ptr addrspace(1) %out) {
; CHECK-LABEL: @with_wait(
; CHECK-NOT:     call spir_func void @_Z29__spirv_ProgrammaticWaitINTELv()
; CHECK:         store i32 1
; CHECK:         call spir_func void @_Z29__spirv_ProgrammaticWaitINTELv()
; CHECK-NOT:     call spir_func void @_Z29__spirv_ProgrammaticWaitINTELv()
; CHECK:         store i32 2
; CHECK:         ret void
;
  store i32 1, ptr addrspace(1) %out
  call spir_func void @_Z29__spirv_ProgrammaticWaitINTELv()
  store i32 2, ptr addrspace(1) %out
  ret void
}

; The wait is in a callee, also not a direct one: no wait in the kernel.
define spir_kernel void @via_callee(ptr addrspace(1) %out) {
; CHECK-LABEL: @via_callee(
; CHECK-NOT:     call spir_func void @_Z29__spirv_ProgrammaticWaitINTELv()
; CHECK:         call spir_func void @middle(
; CHECK-NOT:     call spir_func void @_Z29__spirv_ProgrammaticWaitINTELv()
; CHECK:         ret void
;
  call spir_func void @middle(ptr addrspace(1) %out)
  ret void
}

; The callee does not call the wait: the kernel gets it.
define spir_kernel void @via_plain_callee(ptr addrspace(1) %out) {
; CHECK-LABEL: @via_plain_callee(
; CHECK:         call spir_func void @_Z29__spirv_ProgrammaticWaitINTELv()
; CHECK:         call spir_func void @plain_helper(
; CHECK:         ret void
;
  call spir_func void @plain_helper(ptr addrspace(1) %out)
  ret void
}

; The address of the function that calls the wait is only passed, not called: the kernel does not call the wait.
define spir_kernel void @address_only(ptr addrspace(1) %out) {
; CHECK-LABEL: @address_only(
; CHECK:         call spir_func void @_Z29__spirv_ProgrammaticWaitINTELv()
; CHECK:         store ptr @helper
; CHECK:         ret void
;
  store ptr @helper, ptr addrspace(1) %out
  ret void
}

declare spir_func void @_Z29__spirv_ProgrammaticWaitINTELv()
