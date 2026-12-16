;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; RUN: %opt %use_old_pass_manager% -vc-builtins-bif-path=%VC_BIF_Xe3PLPG% \
; RUN: -GenXBuiltinFunctions -march=genx64 -mtriple=spir64-unknown-unknown \
; RUN: -mcpu=Xe3PLPG -S < %s | FileCheck %s
; RUN: %opt_new_pm_opaque -vc-builtins-bif-path=%VC_BIF_Xe3PLPG% \
; RUN: -passes=GenXBuiltinFunctions -march=genx64 -mtriple=spir64-unknown-unknown \
; RUN: -mcpu=Xe3PLPG -S < %s | FileCheck %s

; Xe3PLPG keeps 32-wide i64 ops after legalization, so the BiF must provide
; 32-wide i64 div/rem routines.

; CHECK: @test_kernel
; CHECK-NEXT: = call <32 x i64> @__vc_builtin_udiv_v32i64(<32 x i64> %l, <32 x i64> %r)
; CHECK-NEXT: = call <32 x i64> @__vc_builtin_sdiv_v32i64(<32 x i64> %l, <32 x i64> %r)
; CHECK-NEXT: = call <32 x i64> @__vc_builtin_urem_v32i64(<32 x i64> %l, <32 x i64> %r)
; CHECK-NEXT: = call <32 x i64> @__vc_builtin_srem_v32i64(<32 x i64> %l, <32 x i64> %r)
; CHECK-NEXT: ret void

define dllexport spir_kernel void @test_kernel(<32 x i64> %l, <32 x i64> %r) {
  %udiv = udiv <32 x i64> %l, %r
  %sdiv = sdiv <32 x i64> %l, %r
  %urem = urem <32 x i64> %l, %r
  %srem = srem <32 x i64> %l, %r
  ret void
}
