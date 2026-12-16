;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; The new-PM plugin must reject a non-GenX target. Depending on the targets
; built into opt, the lookup either fails or finds a non-GenX target.

; RUN: %not_opt_new_pm_opaque -passes=GenXLowering -march=x86-64 \
; RUN: -mcpu=XeLP -mtriple=spir64-unknown-unknown -S < %s 2>&1 | FileCheck %s

; CHECK: NewPMPlugin: cannot create the GenX target machine

define void @test() {
  ret void
}
