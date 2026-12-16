;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; Non-inlined builtins are only used after legalization.

; RUN: %opt_new_pm_opaque -passes=GenXBuiltinFunctions -march=genx64 -mtriple=spir64-unknown-unknown \
; RUN: -mcpu=Xe2 -S < %s | FileCheck %s --check-prefix=POST
; RUN: %opt_new_pm_opaque -passes='GenXBuiltinFunctions<pre-legalization>' -march=genx64 -mtriple=spir64-unknown-unknown \
; RUN: -mcpu=Xe2 -S < %s | FileCheck %s --check-prefix=PRE

define dllexport spir_kernel void @test_kernel(<2 x i64> %l, <2 x i64> %r, ptr addrspace(1) %out) {
; POST: = call <2 x i64> @__vc_builtin_udiv_v2i64
; PRE: = udiv <2 x i64> %l, %r
  %udiv = udiv <2 x i64> %l, %r
  store <2 x i64> %udiv, ptr addrspace(1) %out
  ret void
}

define <2 x i64> @__vc_builtin_udiv_v2i64(<2 x i64>, <2 x i64>) #0 {
  ret <2 x i64> zeroinitializer
}

attributes #0 = { "VC.Builtin" }
