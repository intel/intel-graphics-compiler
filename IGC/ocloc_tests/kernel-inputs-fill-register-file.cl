/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

// REQUIRES: pvc-supported
// RUN: not ocloc compile -file %s -device pvc -options "-cl-intel-128-GRF-per-thread" 2>&1 | FileCheck %s

// Each byte of the struct argument is a separate 4-byte kernel input, so the
// inputs fit in the 128 GRFs of 64 bytes but end in the last one, leaving too
// few registers for the rest of the kernel. Builds with assertions used to
// abort in vISA register allocation instead of failing the build.

// CHECK: error: in kernel 'sum': Failed to compile the kernel in any SIMD size

typedef struct { uchar d[1976]; } args_t;

__attribute__((intel_reqd_sub_group_size(32)))
kernel void sum(global long *out, args_t a) {
  long s = 0;
  for (int i = 0; i < 1976; i++)
    s += a.d[i];
  out[0] = s;
  out[1] = get_local_id(0);
  out[2] = get_local_id(1);
  out[3] = get_local_id(2);
}
