;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; Lowering an alloca outside the entry block is a change that must be reported.

; RUN: %opt_new_pm_opaque -passes=GenXPrologEpilogInsertion \
; RUN: -mattr=+ocl_runtime -march=genx64 -mcpu=XeLPG -S < %s | FileCheck %s
; RUN: %opt_new_pm_opaque -passes='require<scalar-evolution>,GenXPrologEpilogInsertion' \
; RUN: -debug-pass-manager -mattr=+ocl_runtime -march=genx64 -mcpu=XeLPG \
; RUN: -disable-output < %s 2>&1 | FileCheck %s --check-prefix=INVALIDATE

; INVALIDATE: Running pass: GenXPrologEpilogInsertionPass on test
; INVALIDATE: Invalidating analysis: ScalarEvolutionAnalysis on test

; CHECK-LABEL: @test
; CHECK-NOT: alloca
; CHECK: inttoptr
define internal spir_func void @test(i1 %c, i32 %v) {
entry:
  br i1 %c, label %bb, label %end

bb:
  %a = alloca i32, align 4
  store i32 %v, ptr %a, align 4
  br label %end

end:
  ret void
}
