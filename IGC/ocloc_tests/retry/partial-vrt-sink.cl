// SPDX-License-Identifier: MIT
// REQUIRES: ptl-supported, regkeys
//
// With 50 float4 accumulators, sinking lowers the loop pressure but leaves
// it above the largest VRT budget. Check the residual spill with retries
// disabled, then check that a retry removes it. Exercise subgroup broadcast
// separately, since indirect operands can also suppress a retry. A spill-free
// retry can still serialize all the weights. Check for nine wide reads in
// the second assembly dump and overlap between successive reads. When
// widening is disabled, retain overlap between the narrow reads.
//
// RUN: ocloc compile -file %s -device ptl -options "-cl-std=CL2.0 -cl-intel-enable-auto-large-GRF-mode \
// RUN:   -igc_opts 'DumpZEInfoToConsole=1,DisableRecompilation=1'" 2>&1 | FileCheck %s --check-prefix=FIRST
// RUN: ocloc compile -file %s -device ptl -options "-cl-std=CL2.0 -cl-intel-enable-auto-large-GRF-mode \
// RUN:   -igc_opts 'DumpASMToConsole=1,DumpZEInfoToConsole=1'" 2>&1 | FileCheck %s --check-prefix=RETRY
// RUN: ocloc compile -file %s -device ptl -options "-cl-std=CL2.0 -DINDIRECT=1 -cl-intel-enable-auto-large-GRF-mode \
// RUN:   -igc_opts 'DumpASMToConsole=1,DumpZEInfoToConsole=1'" 2>&1 | FileCheck %s --check-prefix=RETRY
// RUN: ocloc compile -file %s -device ptl -options "-cl-std=CL2.0 -cl-intel-enable-auto-large-GRF-mode \
// RUN:   -igc_opts 'EnableVector8LoadStore=0,DumpASMToConsole=1,DumpZEInfoToConsole=1'" 2>&1 | FileCheck %s --check-prefix=NARROW
// RUN: ocloc compile -file %s -device ptl -options "-cl-std=CL2.0 -DM=40 -cl-intel-enable-auto-large-GRF-mode \
// RUN:   -igc_opts 'DumpZEInfoToConsole=1'" 2>&1 | FileCheck %s --check-prefix=FIT
//
// FIRST: simd_size: 16
// FIRST: spill_size: {{[1-9][0-9]*}}
// FIRST-NOT: [RetryManager]
// FIRST: Build succeeded.
// RETRY-COUNT-2: //.full_options
// RETRY-COUNT-2: load.ugm.d32x4.a64
// RETRY-NOT: mad (
// RETRY: load.ugm.d32x8.a64
// The first MAD using both even-base responses should read the accumulator from an odd GRF.
// RETRY: mad (16|M0) {{.*}} r{{[0-9]*[02468]}}.0<1;0>:f r{{[0-9]*[02468]}}.0<1;0>:f r{{[0-9]*[13579]}}.0<1>:f
// The third wide send must precede the wait for the second one's result.
// RETRY: send.ugm (16|M0) {{.*}}$[[TOKEN:[0-9]+]]} {{.*}}load.ugm.d32x8.a64
// RETRY-NOT: $[[TOKEN]].dst
// RETRY: load.ugm.d32x8.a64
// RETRY-COUNT-6: load.ugm.d32x8.a64
// RETRY-NOT: load.ugm.d32x8.a64
// RETRY: simd_size: 16
// RETRY-NOT: spill_size:
// RETRY-NOT: type: scratch
// RETRY: [RetryManager] Start recompilation of the kernel
// RETRY: Build succeeded.
// NARROW-COUNT-2: //.full_options
// NARROW-COUNT-2: load.ugm.d32x4.a64
// NARROW-NOT: mad (
// NARROW: load.ugm.d32x4.a64
// NARROW-NOT: mad (
// NARROW: load.ugm.d32x4.a64
// NARROW-NOT: load.ugm.d32x8.a64
// NARROW-NOT: spill_size:
// NARROW: [RetryManager] Start recompilation of the kernel
// NARROW: Build succeeded.
// FIT: simd_size: 16
// FIT-NOT: spill_size:
// FIT-NOT: [RetryManager]
// FIT: Build succeeded.

#ifndef M
#define M 50
#endif
#ifndef L
#define L 18
#endif
#ifndef K
#define K 8
#endif
#ifndef INDIRECT
#define INDIRECT 0
#endif

__attribute__((intel_reqd_sub_group_size(16)))
kernel void ptl_vrt_retry_repro(
    global const float4 *restrict in,
    global const float4 *restrict weights,
    global float4 *restrict out,
    int rounds) {
  uint id = get_global_id(0);
  float4 x = in[id];
#if INDIRECT
  x.x += sub_group_broadcast(x.y, 0);
#endif
  float4 a[M];
  float4 c[K];
#pragma unroll
  for (int j = 0; j < M; ++j)
    a[j] = x * (float)(j + 2) + (float4)(0.1f * (float)j);
#pragma unroll
  for (int j = 0; j < K; ++j)
    c[j] = x * (float)(j + 3) + (float4)(1.0f, 2.0f, 3.0f, 4.0f);

#pragma unroll 1
  for (int i = 0; i < rounds; ++i) {
    float4 v = in[id + (uint)i];
#pragma unroll
    for (int j = 0; j < K; ++j)
      a[j] = fma(a[j], v, c[j]);
#pragma unroll
    for (int j = 0; j < L; ++j) {
      float4 w = weights[id * L + j];
      a[(j + K) % M] = fma(a[(j + K) % M], v, w);
    }
#pragma unroll
    for (int j = K; j < M; ++j)
      a[j] = fma(a[j], v, a[j - 1]);
  }

  float4 acc = (float4)(0.0f);
#pragma unroll
  for (int j = 0; j < M; ++j)
    acc += a[j];
  out[id] = acc;
}
