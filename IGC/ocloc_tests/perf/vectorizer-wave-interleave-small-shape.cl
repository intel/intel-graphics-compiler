/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

// Four xor 8/4 butterflies become four scalar WaveInterleave calls (step 4).
// With WaveInterleave vectorization on, IGCVectorizer leaves them scalar
// (elements x step = 16 is below the supported 32), and the kernel must still
// compile.

// clang-format off
// REQUIRES: regkeys, bmg-supported
// RUN: ocloc compile -file %s -device bmg -out_dir %t -options "-igc_opts 'VectorizerAllowWAVEINTERLEAVE=1'" 2>&1 | FileCheck %s
// clang-format on

// CHECK-NOT: internal compiler error
// CHECK: Build succeeded.

__attribute__((intel_reqd_sub_group_size(16))) kernel void test(global float4 *in, global float4 *out) {
  size_t i = get_global_id(0);
  float4 v = in[i];
  float a = v.x, b = v.y, c = v.z, d = v.w;
  a += intel_sub_group_shuffle_xor(a, 8);
  b += intel_sub_group_shuffle_xor(b, 8);
  c += intel_sub_group_shuffle_xor(c, 8);
  d += intel_sub_group_shuffle_xor(d, 8);
  a += intel_sub_group_shuffle_xor(a, 4);
  b += intel_sub_group_shuffle_xor(b, 4);
  c += intel_sub_group_shuffle_xor(c, 4);
  d += intel_sub_group_shuffle_xor(d, 4);
  out[i] = (float4)(a, b, c, d);
}
