;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; Replacing a null block scale of bdpas with undef is a change, even if the
; accumulator is not null, so cached analyses must be invalidated.

; RUN: %opt_new_pm_opaque -passes='require<scalar-evolution>,GenXPatternMatch' -debug-pass-manager \
; RUN: -march=genx64 -mcpu=Xe3P -mtriple=spir64-unknown-unknown -S < %s 2>&1 | FileCheck %s

; CHECK: Running pass: GenXPatternMatchPass on test
; CHECK: Invalidating analysis: ScalarEvolutionAnalysis on test
; CHECK: call <128 x float> @llvm.genx.bdpas.v128f32.v128f32.v128i32.v64i32.v16i8.v8i8(<128 x float> %acc, <128 x i32> %b, <64 x i32> %a, <16 x i8> undef, <8 x i8> %ascale, i32 9, i32 9, i32 8, i32 8)

declare <128 x float> @llvm.genx.bdpas.v128f32.v128f32.v128i32.v64i32.v16i8.v8i8(<128 x float>, <128 x i32>, <64 x i32>, <16 x i8>, <8 x i8>, i32, i32, i32, i32)

define <128 x float> @test(<128 x float> %acc, <128 x i32> %b, <64 x i32> %a, <8 x i8> %ascale) {
  %res = call <128 x float> @llvm.genx.bdpas.v128f32.v128f32.v128i32.v64i32.v16i8.v8i8(<128 x float> %acc, <128 x i32> %b, <64 x i32> %a, <16 x i8> <i8 127, i8 127, i8 127, i8 127, i8 127, i8 127, i8 127, i8 127, i8 127, i8 127, i8 127, i8 127, i8 127, i8 127, i8 127, i8 127>, <8 x i8> %ascale, i32 9, i32 9, i32 8, i32 8)
  ret <128 x float> %res
}
