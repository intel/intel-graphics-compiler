;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; The loaded vector is used twice by a phi, from two cases of a switch going to
; the same block, and by another extract. Check that all uses are replaced.

; RUN: igc_opt --opaque-pointers %s -S --shrink-array-alloca | FileCheck %s
;

define float @f0(i32 %index, i32 %sel, <4 x float> %data) {
Label-0:
  %alloca = alloca [64 x <4 x float>], align 16
; CHECK:        [[ALLOCA:%[A-z0-9]*]] = alloca [64 x float], align 4
  %addr = getelementptr [64 x <4 x float>], ptr %alloca, i32 0, i32 %index
  %vec = load <4 x float>, ptr %addr
; CHECK:        [[A:%[A-z0-9]*]] = load float, ptr
; CHECK:        [[VEC0:%[A-z0-9]*]] = insertelement <4 x float> undef, float [[A]], i64 2
  %b = extractelement <4 x float> %vec, i64 2
; CHECK-NOT:    extractelement
  switch i32 %sel, label %Label-1 [
    i32 0, label %Label-2
    i32 1, label %Label-2
  ]

Label-1:
  br label %Label-2

Label-2:
  %vec1 = phi <4 x float> [ %vec, %Label-0 ], [ %vec, %Label-0 ], [ %data, %Label-1 ]
; CHECK:        [[PHI:%[A-z0-9]*]] = phi <4 x float> [ [[VEC0]], %Label-0 ], [ [[VEC0]], %Label-0 ], [ %data, %Label-1 ]
  %a = extractelement <4 x float> %vec1, i64 2
; CHECK:        [[RES:%[A-z0-9]*]] = extractelement <4 x float> [[PHI]], i64 2
  %r = fadd float %a, %b
; CHECK:        fadd float [[RES]], [[A]]
  ret float %r
}
