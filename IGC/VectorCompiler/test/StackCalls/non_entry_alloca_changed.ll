;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; Lowering an alloca outside the entry block is a change that must be reported,
; and the subroutine must restore SP, which the lowering moves.

; RUN: %opt_new_pm_opaque -passes=GenXPrologEpilogInsertion \
; RUN: -mattr=+ocl_runtime -march=genx64 -mcpu=XeLPG -S < %s | FileCheck %s
; RUN: %opt_new_pm_opaque -passes='require<scalar-evolution>,GenXPrologEpilogInsertion' \
; RUN: -debug-pass-manager -mattr=+ocl_runtime -march=genx64 -mcpu=XeLPG \
; RUN: -disable-output < %s 2>&1 | FileCheck %s --check-prefix=INVALIDATE

; INVALIDATE: Running pass: GenXPrologEpilogInsertionPass on test
; INVALIDATE: Invalidating analysis: ScalarEvolutionAnalysis on test

; CHECK-LABEL: @test
; CHECK: entry:
; CHECK: [[SP:%[^ ]+]] = call i64 @llvm.genx.rdregioni.i64.v1i64.i16
; CHECK: bb:
; CHECK-NOT: alloca
; CHECK: inttoptr
; CHECK: end:
; CHECK-NEXT: [[RESTORED:%[^ ]+]] = call i64 @llvm.genx.wrregioni.i64.i64.i16.i1(i64 undef, i64 [[SP]],
; CHECK-NEXT: call i64 @llvm.genx.write.predef.reg.i64.i64(i32 10, i64 [[RESTORED]])
; CHECK-NEXT: ret void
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
