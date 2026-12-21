/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

// clang-format off
// REQUIRES: regkeys, bmg-supported
// RUN: ocloc compile -file %s -device bmg -out_dir %t -options "-igc_opts 'VectorizerAllowWAVECLUSTERED=1,PrintToConsole=1,PrintAfter=IGCVectorizer'" 2>&1 | FileCheck %s
// clang-format on

// CHECK-NOT:     WaveClustered.v
// CHECK-COUNT-8: call float @llvm.genx.GenISA.WaveClustered.f32(float %{{.*}}, i8 9, i32 16, i32 0)
// CHECK-NOT:     WaveClustered.v
// CHECK:         Build succeeded.

__attribute__((intel_reqd_sub_group_size(16))) kernel void test(global float8 *in, global float8 *out) {
  size_t i = get_global_id(0);
  float8 v = in[i];
  float r[8] = {v.s0, v.s1, v.s2, v.s3, v.s4, v.s5, v.s6, v.s7};
  for (int k = 0; k < 8; ++k)
    r[k] = sub_group_clustered_reduce_add(r[k] * r[k], 16);
  out[i] = (float8)(r[0], r[1], r[2], r[3], r[4], r[5], r[6], r[7]);
}
