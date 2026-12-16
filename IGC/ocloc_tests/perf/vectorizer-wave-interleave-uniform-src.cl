/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

// Eight xor 8/4 butterflies on values loaded from a uniform address become
// eight scalar WaveInterleave calls with uniform sources. With WaveInterleave
// vectorization on, IGCVectorizer leaves them scalar (a uniform source is not
// joined), and the kernel must still compile.

// clang-format off
// REQUIRES: regkeys, bmg-supported
// RUN: ocloc compile -file %s -device bmg -out_dir %t -options "-igc_opts 'VectorizerAllowWAVEINTERLEAVE=1'" 2>&1 | FileCheck %s
// clang-format on

// CHECK-NOT: internal compiler error
// CHECK: Build succeeded.

__attribute__((intel_reqd_sub_group_size(16))) kernel void test(global float8 *in, global float8 *out) {
  float8 v = in[0];
  float r[8] = {v.s0, v.s1, v.s2, v.s3, v.s4, v.s5, v.s6, v.s7};
  for (int k = 0; k < 8; ++k)
    r[k] += intel_sub_group_shuffle_xor(r[k], 8);
  for (int k = 0; k < 8; ++k)
    r[k] += intel_sub_group_shuffle_xor(r[k], 4);
  out[get_global_id(0)] = (float8)(r[0], r[1], r[2], r[3], r[4], r[5], r[6], r[7]);
}
