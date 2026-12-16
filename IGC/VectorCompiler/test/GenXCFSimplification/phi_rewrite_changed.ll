;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; The phi incoming is rewritten even though the block is not subsumed (it has a
; call), so the change must be reported.

; RUN: %opt_new_pm_opaque -passes='require<scalar-evolution>,GenXCFSimplification' -debug-pass-manager \
; RUN: -march=genx64 -mtriple=spir64-unknown-unknown -mcpu=Xe2 -S < %s 2>&1 | FileCheck %s

declare i1 @llvm.genx.any.v16i1(<16 x i1>)
declare void @g()

; CHECK: Running pass: GenXCFSimplificationPass on test
; CHECK: Invalidating analysis: ScalarEvolutionAnalysis on test
; CHECK-LABEL: @test
; CHECK: call void @g()
; CHECK: phi <16 x i1> [ %c, %entry ], [ %c, %bb ]
define <16 x i1> @test(<16 x i1> %c) {
entry:
  %any = call i1 @llvm.genx.any.v16i1(<16 x i1> %c)
  br i1 %any, label %bb, label %end

bb:
  call void @g()
  br label %end

end:
  %phi = phi <16 x i1> [ zeroinitializer, %entry ], [ %c, %bb ]
  ret <16 x i1> %phi
}
