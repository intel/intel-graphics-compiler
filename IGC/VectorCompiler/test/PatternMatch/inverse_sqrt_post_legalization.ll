;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; Double rsqrt may only be created before legalization.

; RUN: %opt_new_pm_opaque -passes=GenXPatternMatch -march=genx64 -mcpu=Xe2 \
; RUN: -mtriple=spir64-unknown-unknown -S < %s | FileCheck %s --check-prefix=PRE
; RUN: %opt_new_pm_opaque -passes='GenXPatternMatch<post-legalization>' -march=genx64 -mcpu=Xe2 \
; RUN: -mtriple=spir64-unknown-unknown -S < %s | FileCheck %s --check-prefix=POST

define <16 x double> @test_inverse_double(<16 x double> %val) {
; PRE: call <16 x double> @llvm.genx.rsqrt.v16f64(<16 x double> %val)
; POST-NOT: @llvm.genx.rsqrt
; POST: call <16 x double> @llvm.genx.inv.v16f64
  %sqrt = call <16 x double> @llvm.sqrt.v16f64(<16 x double> %val)
  %inv = call <16 x double> @llvm.genx.inv.v16f64(<16 x double> %sqrt)
  ret <16 x double> %inv
}

declare <16 x double> @llvm.sqrt.v16f64(<16 x double>)
declare <16 x double> @llvm.genx.inv.v16f64(<16 x double>)
