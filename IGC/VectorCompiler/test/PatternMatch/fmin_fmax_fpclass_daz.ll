;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; LLVM 23 replaced the "denormal-fp-math" string attribute with denormal_fpenv.
; REQUIRES: llvm_22_or_greater
; UNSUPPORTED: llvm_23_or_greater
; RUN: %opt %use_old_pass_manager% -GenXPatternMatch -march=genx64 -mcpu=XeHPC -mtriple=spir64-unknown-unknown -S < %s | FileCheck %s
; RUN: %opt_new_pm_opaque -passes=GenXPatternMatch -march=genx64 -mcpu=XeHPC -mtriple=spir64-unknown-unknown -S < %s | FileCheck %s

; A negative denormal %x is treated as -0.0.
; CHECK-LABEL: @max_nofpclass_daz
; CHECK-NOT: @llvm.maxnum
; CHECK: select
define float @max_nofpclass_daz(float nofpclass(nan zero) %x, float %y) #0 {
  %c = fcmp ogt float %y, %x
  %s = select i1 %c, float %y, float %x
  ret float %s
}

attributes #0 = { "denormal-fp-math"="preserve-sign,preserve-sign" }
