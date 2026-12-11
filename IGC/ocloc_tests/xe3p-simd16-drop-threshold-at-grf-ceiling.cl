/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

// This test checks that the EarlySIMD16DropForXE3Threshold fallback of the SIMD16 drop compares
// the register pressure at SIMD32 when the auto GRF selection of SIMD32 stops at the threshold.
// The 3x3 blur kernels have an estimated pressure of about 150 GRFs at SIMD16 and 290 at SIMD32,
// and compile at SIMD32 without spills. The weighted inputs of an output row (p0-p8, q0-q8) are
// separate statements, which the frontend does not contract into a mad, and are all computed
// before their sum. The estimate then follows the source order and not the expansion of the mad
// builtin.
// With the default 256 GRF ceiling all kernels drop to SIMD16.
// With a 512 GRF ceiling foo stays SIMD32, as the fallback then compares the SIMD16 pressure.
// bar still drops, as its reqd_work_group_size caps SIMD32 at 256 GRFs. baz stays SIMD32, as it
// requests automatic GRF selection itself, which reqd_work_group_size does not cap.
// baz is defined first, as kernels with an annotation come first in the output.
// With SIMD16 disabled all kernels stay SIMD32.
// bar named in -ze-opt-large-grf-kernel stays SIMD32, as its GRF number is then fixed.
// AllowSIMD16DropForXE2Plus, EarlySIMD16DropForXE3Threshold and ForceVRTGRFCeiling are unavailable
// in Release builds.
// UNSUPPORTED: system-windows, release
// REQUIRES: regkeys, nvl-p-supported

// RUN: ocloc compile -file %s -device nvl-p -options "-igc_opts 'AllowSIMD16DropForXE2Plus=1, EarlySIMD16DropForXE3Threshold=256, DumpZEInfoToConsole=1'" 2>&1 | FileCheck %s --check-prefix=CHECK-CEILING256
// RUN: ocloc compile -file %s -device nvl-p -options "-igc_opts 'AllowSIMD16DropForXE2Plus=1, EarlySIMD16DropForXE3Threshold=256, ForceVRTGRFCeiling=512, DumpZEInfoToConsole=1'" 2>&1 | FileCheck %s --check-prefix=CHECK-CEILING512
// RUN: ocloc compile -file %s -device nvl-p -options "-igc_opts 'AllowSIMD16DropForXE2Plus=1, EarlySIMD16DropForXE3Threshold=256, EnableOCLSIMD16=0, DumpZEInfoToConsole=1'" 2>&1 | FileCheck %s --check-prefix=CHECK-NOSIMD16
// RUN: ocloc compile -file %s -device nvl-p -options "-ze-opt-large-grf-kernel bar -igc_opts 'AllowSIMD16DropForXE2Plus=1, EarlySIMD16DropForXE3Threshold=256, DumpZEInfoToConsole=1'" 2>&1 | FileCheck %s --check-prefix=CHECK-LARGEGRF

// CHECK-CEILING256-LABEL: - name: baz
// CHECK-CEILING256: simd_size: 16
// CHECK-CEILING256-LABEL: - name: foo
// CHECK-CEILING256: simd_size: 16
// CHECK-CEILING256-LABEL: - name: bar
// CHECK-CEILING256: simd_size: 16

// CHECK-CEILING512-LABEL: - name: baz
// CHECK-CEILING512: simd_size: 32
// CHECK-CEILING512-LABEL: - name: foo
// CHECK-CEILING512: simd_size: 32
// CHECK-CEILING512-LABEL: - name: bar
// CHECK-CEILING512: simd_size: 16

// CHECK-NOSIMD16-LABEL: - name: baz
// CHECK-NOSIMD16: simd_size: 32
// CHECK-NOSIMD16-LABEL: - name: foo
// CHECK-NOSIMD16: simd_size: 32
// CHECK-NOSIMD16-LABEL: - name: bar
// CHECK-NOSIMD16: simd_size: 32

// CHECK-LARGEGRF-LABEL: - name: baz
// CHECK-LARGEGRF: simd_size: 16
// CHECK-LARGEGRF-LABEL: - name: foo
// CHECK-LARGEGRF: simd_size: 16
// CHECK-LARGEGRF-LABEL: - name: bar
// CHECK-LARGEGRF: grf_count: 256
// CHECK-LARGEGRF: simd_size: 32

// clang-format off
#define K0 0.0625f
#define K1 0.125f
#define K2 0.25f

static void blur3x3(__global const uchar *src, int step, __global uchar *dst) {
  int x = get_global_id(0) * 16;
  int y = get_global_id(1) * 2;
  const __global uchar *s = src + y * step + x;
  uchar16 c0 = vload16(0, s), c1 = vload16(0, s + step);
  uchar16 c2 = vload16(0, s + 2 * step), c3 = vload16(0, s + 3 * step);
  uchar l0 = s[-1], l1 = s[step - 1], l2 = s[2 * step - 1], l3 = s[3 * step - 1];
  uchar r0 = s[16], r1 = s[step + 16], r2 = s[2 * step + 16], r3 = s[3 * step + 16];
  uchar16 a0 = (uchar16)(l0, c0.s0123, c0.s456789ab, c0.scde);
  uchar16 b0 = (uchar16)(c0.s123, c0.s4567, c0.s89abcdef, r0);
  uchar16 a1 = (uchar16)(l1, c1.s0123, c1.s456789ab, c1.scde);
  uchar16 b1 = (uchar16)(c1.s123, c1.s4567, c1.s89abcdef, r1);
  uchar16 a2 = (uchar16)(l2, c2.s0123, c2.s456789ab, c2.scde);
  uchar16 b2 = (uchar16)(c2.s123, c2.s4567, c2.s89abcdef, r2);
  uchar16 a3 = (uchar16)(l3, c3.s0123, c3.s456789ab, c3.scde);
  uchar16 b3 = (uchar16)(c3.s123, c3.s4567, c3.s89abcdef, r3);
  float16 p0 = convert_float16(a0) * K0, p1 = convert_float16(c0) * K1, p2 = convert_float16(b0) * K0;
  float16 p3 = convert_float16(a1) * K1, p4 = convert_float16(c1) * K2, p5 = convert_float16(b1) * K1;
  float16 p6 = convert_float16(a2) * K0, p7 = convert_float16(c2) * K1, p8 = convert_float16(b2) * K0;
  float16 s0 = p0 + p1 + p2 + p3 + p4 + p5 + p6 + p7 + p8;
  float16 q0 = convert_float16(a1) * K0, q1 = convert_float16(c1) * K1, q2 = convert_float16(b1) * K0;
  float16 q3 = convert_float16(a2) * K1, q4 = convert_float16(c2) * K2, q5 = convert_float16(b2) * K1;
  float16 q6 = convert_float16(a3) * K0, q7 = convert_float16(c3) * K1, q8 = convert_float16(b3) * K0;
  float16 s1 = q0 + q1 + q2 + q3 + q4 + q5 + q6 + q7 + q8;
  vstore16(convert_uchar16_sat_rte(s0), 0, dst + y * step + x);
  vstore16(convert_uchar16_sat_rte(s1), 0, dst + (y + 1) * step + x);
}

__attribute__((reqd_work_group_size(768, 1, 1)))
__attribute__((annotate("num-thread-per-eu 0")))
__kernel void baz(__global const uchar *src, int step, __global uchar *dst) { blur3x3(src, step, dst); }

__kernel void foo(__global const uchar *src, int step, __global uchar *dst) { blur3x3(src, step, dst); }

__attribute__((reqd_work_group_size(768, 1, 1)))
__kernel void bar(__global const uchar *src, int step, __global uchar *dst) { blur3x3(src, step, dst); }
// clang-format on
