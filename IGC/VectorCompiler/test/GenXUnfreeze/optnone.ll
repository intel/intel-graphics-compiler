;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; Codegen passes must not be skipped on optnone functions.

; RUN: %opt %use_old_pass_manager% -GenXUnfreeze -march=genx64 -mcpu=XeLP -mtriple=spir64-unknown-unknown -S < %s | FileCheck %s
; RUN: %opt_new_pm_opaque -passes=GenXUnfreeze -march=genx64 -mcpu=XeLP -mtriple=spir64-unknown-unknown -S < %s | FileCheck %s
; Target-independent passes need neither -march nor -mcpu.
; RUN: %opt_new_pm_opaque -passes=GenXUnfreeze -mtriple=spir64-unknown-unknown -S < %s | FileCheck %s

; CHECK-LABEL: @test
; CHECK-NOT: freeze
; CHECK: ret i32

define spir_func i32 @test(i32 %arg) #0 {
  %x = freeze i32 %arg
  %y = add i32 %x, %x
  ret i32 %y
}

attributes #0 = { noinline optnone }
