;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2025 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
;
; RUN: igc_opt --opaque-pointers --igc-lsc-funcs-translation -platformmtl -S < %s 2>&1 | FileCheck %s
; ------------------------------------------------
; LSCFuncsResolution
; ------------------------------------------------

; Test checks that system-scope LSC fences are kept on integrated parts; codegen lowers the scope.

define spir_kernel void @test_lsc(ptr %base) {
; CHECK:        call void @llvm.genx.GenISA.LSCFence(i32 0, i32 6, i32 1)
; CHECK-NOT:    call spir_func void @__builtin_IB_lsc_fence_global
;
  call spir_func void @__builtin_IB_lsc_fence_global_untyped(i32 6, i32 1)
  ret void
}

declare void @__builtin_IB_lsc_fence_global_untyped(i32, i32)

!igc.functions = !{!0}

!0 = !{ptr @test_lsc, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
