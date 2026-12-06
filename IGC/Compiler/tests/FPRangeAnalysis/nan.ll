;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
; RUN: igc_opt --opaque-pointers -print-fp-range-analysis -disable-output < %s 2>&1 | FileCheck %s
; ------------------------------------------------
;
; NaN and infinity tracking through fma and select (IGC-18580). The bounds cover numeric values only, so a select
; that turns a NaN input into a number has to include that number.
;
; ------------------------------------------------

declare float @llvm.fma.f32(float, float, float)
declare float @llvm.fabs.f32(float)
declare float @llvm.sqrt.f32(float)
declare float @llvm.minnum.f32(float, float)
declare float @llvm.maxnum.f32(float, float)

; An infinite literal is Full yet not NaN. fma([0, 2^32], +Inf, 1) may be NaN, from 0 * Inf.
; CHECK-LABEL: FPRange results for function: fma_inf
; CHECK:       %c: [0, 4.2949673E+9]
; CHECK-NEXT:  %f: full (may be NaN)
; CHECK-NEXT:  %a: [0, +Inf] (may be NaN)
define void @fma_inf(i32 %n) {
  %c = uitofp i32 %n to float
  %f = call float @llvm.fma.f32(float %c, float 0x7FF0000000000000, float 1.000000e+00)
  %a = call float @llvm.fabs.f32(float %f)
  ret void
}

; Multiplying a non-zero range by +Inf is not NaN.
; CHECK-LABEL: FPRange results for function: mul_inf_nonzero
; CHECK:       %f: full
; CHECK-NOT:   (may be NaN)
define void @mul_inf_nonzero(i8 %n) {
  %i = or i8 %n, 1
  %c = uitofp i8 %i to float
  %f = fmul float %c, 0x7FF0000000000000
  ret void
}

; With ninf, only the result is clamped, not the product: the upper bound is FLT_MAX, not FLT_MAX - FLT_MAX = 0.
; CHECK-LABEL: FPRange results for function: fma_ninf
; CHECK:       %f: [-3.{{[0-9]+}}E+38, 3.{{[0-9]+}}E+38]
define void @fma_ninf(i32 %n) {
  %c = uitofp i32 %n to float
  %f = call ninf float @llvm.fma.f32(float %c, float 0x4630000000000000, float 0xC7EFFFFFE0000000)
  ret void
}

; v may be NaN, but the ordered compare then picks 4, so s is [4, +Inf] and never NaN.
; CHECK-LABEL: FPRange results for function: select_max_ordered
; CHECK:       %v: [10, +Inf] (may be NaN)
; CHECK-NEXT:  %s: [4, +Inf]{{$}}
; CHECK-NEXT:  %nf: [0, 255]
; CHECK-NEXT:  %b: [100, 355]
; CHECK-NEXT:  %m: [4, 355]{{$}}
define void @select_max_ordered(float %x, i8 %n) {
  %sq = call float @llvm.sqrt.f32(float %x)
  %v = fadd float %sq, 1.000000e+01
  %c = fcmp ogt float %v, 4.000000e+00
  %s = select i1 %c, float %v, float 4.000000e+00
  %nf = uitofp i8 %n to float
  %b = fadd float %nf, 1.000000e+02
  %m = call float @llvm.minnum.f32(float %s, float %b)
  ret void
}

; An unordered compare picks v when it is NaN: s keeps v's bounds and may be NaN.
; CHECK-LABEL: FPRange results for function: select_max_unordered
; CHECK:       %s: [10, +Inf] (may be NaN)
define void @select_max_unordered(float %x) {
  %sq = call float @llvm.sqrt.f32(float %x)
  %v = fadd float %sq, 1.000000e+01
  %c = fcmp ugt float %v, 4.000000e+00
  %s = select i1 %c, float %v, float 4.000000e+00
  ret void
}

; A NaN literal is not a bound, and !(x <= NaN) always picks x.
; CHECK-LABEL: FPRange results for function: select_nan_literal
; CHECK:       %s: full{{$}}
; CHECK-NEXT:  %m: [-Inf, 5]{{$}}
define void @select_nan_literal(i32 %n) {
  %x = uitofp i32 %n to float
  %c = fcmp ugt float %x, 0x7FF8000000000000
  %s = select i1 %c, float %x, float 0x7FF8000000000000
  %m = call float @llvm.minnum.f32(float %s, float 5.000000e+00)
  ret void
}

; select(v ord 0, v, 0) and select(v uno 0, 0, v) are never NaN.
; CHECK-LABEL: FPRange results for function: select_sanitize
; CHECK:       %v: [0, +Inf] (may be NaN)
; CHECK-NEXT:  %s1: [0, +Inf]{{$}}
; CHECK-NEXT:  %s2: [0, +Inf]{{$}}
; CHECK-NEXT:  %s3: [0, +Inf] (may be NaN)
define void @select_sanitize(float %x, float %y) {
  %v = call float @llvm.sqrt.f32(float %x)
  %c1 = fcmp ord float %v, 0.000000e+00
  %s1 = select i1 %c1, float %v, float 0.000000e+00
  %c2 = fcmp uno float %v, 0.000000e+00
  %s2 = select i1 %c2, float 0.000000e+00, float %v
  %c3 = fcmp ord float %y, 0.000000e+00
  %s3 = select i1 %c3, float %v, float 0.000000e+00
  ret void
}

; fdiv is lowered to x * inv(y). For |y| beyond 1 / smallest normal inv(y) flushes to 0, so -Inf / y gives
; -Inf * 0 = NaN, not +Inf. %y is clamped to [-FLT_MAX, -2^127].
; CHECK-LABEL: FPRange results for function: fdiv_inf_by_huge
; CHECK:       %y: [-3.{{[0-9]+}}E+38, -1.{{[0-9]+}}E+38]
; CHECK-NEXT:  %q: full (may be NaN)
define void @fdiv_inf_by_huge(float %a) {
  %lo = call float @llvm.maxnum.f32(float %a, float 0xC7EFFFFFE0000000)
  %y = call float @llvm.minnum.f32(float %lo, float 0xC7E0000000000000)
  %q = fdiv float 0xFFF0000000000000, %y
  ret void
}

; With a finite numerator the flushed reciprocal only adds 0.
; CHECK-LABEL: FPRange results for function: fdiv_finite_by_huge
; CHECK:       %q: [0, {{.*}}]{{$}}
define void @fdiv_finite_by_huge(float %a) {
  %lo = call float @llvm.maxnum.f32(float %a, float 0xC7EFFFFFE0000000)
  %y = call float @llvm.minnum.f32(float %lo, float 0xC7E0000000000000)
  %q = fdiv float -1.000000e+00, %y
  ret void
}
