;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; Groups with unnamed heads get their own results.

; RUN: %opt_new_pm_opaque -passes='FunctionGroupLegalization,GenXGroupBaling,print<GenXNumbering>' \
; RUN: -march=genx64 -mcpu=Xe2 -mtriple=spir64-unknown-unknown -disable-output < %s 2>&1 | FileCheck %s

; CHECK: Dump of <GenX numbering> for FunctionGroup:  --start
; CHECK: %r = add <8 x i32> %a, %a
; CHECK: Dump of <GenX numbering> for FunctionGroup:  --start
; CHECK: %r = mul <8 x i32> %a, %a
; CHECK: Dump of <GenX numbering> for FunctionGroup: K --start

target datalayout = "e-p:64:64-i64:64-n8:16:32:64"
target triple = "spir64-unknown-unknown"

define internal spir_func <8 x i32> @0(<8 x i32> %a) #0 {
  %r = add <8 x i32> %a, %a
  ret <8 x i32> %r
}

define internal spir_func <8 x i32> @1(<8 x i32> %a) #0 {
  %r = mul <8 x i32> %a, %a
  ret <8 x i32> %r
}

define dllexport spir_kernel void @K(<8 x i32> %x) #1 {
  %y = call spir_func <8 x i32> @0(<8 x i32> %x)
  %z = call spir_func <8 x i32> @1(<8 x i32> %y)
  ret void
}

attributes #0 = { noinline "CMStackCall" }
attributes #1 = { "CMGenxMain" }
