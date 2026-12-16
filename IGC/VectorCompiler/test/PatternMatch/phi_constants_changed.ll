;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; Loading a phi constant is a change, so cached analyses must be invalidated.

; RUN: %opt_new_pm_opaque -passes='require<scalar-evolution>,GenXPatternMatch' -debug-pass-manager \
; RUN: -march=genx64 -mcpu=Xe2 -mtriple=spir64-unknown-unknown -S < %s 2>&1 | FileCheck %s

; CHECK: Running pass: GenXPatternMatchPass on test
; CHECK: Invalidating analysis: ScalarEvolutionAnalysis on test
; CHECK: phi <16 x i32> [ %{{[^ ]+}}, %entry ], [ %x, %other ]

define <16 x i32> @test(i1 %c, <16 x i32> %x) {
entry:
  br i1 %c, label %end, label %other

other:
  br label %end

end:
  %p = phi <16 x i32> [ <i32 0, i32 1, i32 2, i32 3, i32 4, i32 5, i32 6, i32 7, i32 8, i32 9, i32 10, i32 11, i32 12, i32 13, i32 14, i32 15>, %entry ], [ %x, %other ]
  ret <16 x i32> %p
}
