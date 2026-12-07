/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

// The promoted array (8192 bytes at SIMD32) fills the 128-GRF default of CRI;
// auto GRF selection must grow the GRF file. From NEO simple_kernel_6.

// REQUIRES: regkeys, cri-supported
// RUN: ocloc compile -file %s -device cri -options "-igc_opts 'VISAOptions=-asmToConsole'" \
// RUN: | FileCheck %s --check-prefix=CHECK-ASM

// CHECK-ASM: .kernel promoted_private_array
// CHECK-ASM: //.thread_config numGRF={{(1[3-9][0-9]|[2-9][0-9][0-9])}}
// CHECK-ASM: //.full_options "{{.*}}-autoGRFSelection{{.*}}"
// CHECK-ASM-NOT: spill
// CHECK-ASM: Build succeeded.

#define ARRAY_SIZE 32

__kernel void promoted_private_array(__global uint *dst, __constant uint2 *src, uint scalar, uint maxIterations,
                                     uint maxIterations2) {
  uint2 array[ARRAY_SIZE];
  uint2 sum = (uint2)(0, 0);
  size_t gid = get_global_id(0);
  size_t lid = get_local_id(0);

  uint multi = 1;
  if (lid == 1024) {
    multi = 4;
  }

  for (int i = 0; i < maxIterations; ++i) {
    array[i] = src[i] + (uint2)(i * multi, i * multi + scalar);
  }

  for (int i = 0; i < maxIterations2; ++i) {
    sum.x = array[i].x + sum.x;
    sum.y = array[i].y + sum.y;
  }

  vstore2(sum, gid, dst);
}
