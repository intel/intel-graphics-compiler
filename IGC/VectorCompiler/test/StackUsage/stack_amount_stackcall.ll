;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2021-2025 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; RUN: %opt_typed_ptrs %use_old_pass_manager% -GenXStackUsage -march=genx64 -mcpu=XeLPG -mtriple=spir64-unknown-unknown -enable-ldst-lowering=true -mattr=+ocl_runtime -S < %s | FileCheck %s
; RUN: %opt_new_pm_typed -passes=GenXStackUsage -march=genx64 -mcpu=XeLPG -mtriple=spir64-unknown-unknown -enable-ldst-lowering=true -mattr=+ocl_runtime -S < %s | FileCheck %s
; RUN: %opt_opaque_ptrs %use_old_pass_manager% -GenXStackUsage -march=genx64 -mcpu=XeLPG -mtriple=spir64-unknown-unknown -enable-ldst-lowering=true -mattr=+ocl_runtime -S < %s | FileCheck %s
; RUN: %opt_new_pm_opaque -passes=GenXStackUsage -march=genx64 -mcpu=XeLPG -mtriple=spir64-unknown-unknown -enable-ldst-lowering=true -mattr=+ocl_runtime -S < %s | FileCheck %s

; COM: test for work of stack usage with stack calls

target datalayout = "e-p:64:64-i64:64-n8:16:32:64"

%struct._b128 = type { i32, [3 x i32] }

define internal spir_func void @foo() #0 {
  %1 = alloca %struct._b128, align 4
  ret void
}

define dllexport spir_kernel void @main() #1 {
  call spir_func void @foo()
; CHECK-NOT: VC.Stack.Amount
  ret void
}

attributes #0 = { "CMStackCall" }
attributes #1 = { "CMGenxMain" }

!genx.kernel.internal = !{!0}
!0 = !{void ()* @main}
