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
; The module does not use the wait, so the pass declares it as the frontend does (the built-in is imported later).

; Debug-info related check
;
; CHECK-NOT: WARNING
; CHECK: CheckModuleDebugify: PASS

define spir_kernel void @k(ptr addrspace(1) %out) {
; CHECK-LABEL: @k(
; CHECK:         call spir_func void @_Z29__spirv_ProgrammaticWaitINTELv()
; CHECK:         store i32 1
; CHECK:         ret void
;
  store i32 1, ptr addrspace(1) %out
  ret void
}

; A function that is not a kernel does not get the wait.
define spir_func void @f(ptr addrspace(1) %out) {
; CHECK-LABEL: @f(
; CHECK-NOT:     _Z29__spirv_ProgrammaticWaitINTELv
; CHECK:         store i32 2
; CHECK:         ret void
;
  store i32 2, ptr addrspace(1) %out
  ret void
}

; The wait synchronizes the workgroup, so the declaration is convergent.
; CHECK: declare spir_func void @_Z29__spirv_ProgrammaticWaitINTELv() #[[ATTR:[0-9]+]]
; CHECK: attributes #[[ATTR]] = { {{.*}}convergent{{.*}} }
