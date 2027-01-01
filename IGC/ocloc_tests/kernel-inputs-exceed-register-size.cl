/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

// REQUIRES: pvc-supported
// RUN: not ocloc compile -file %s -device pvc 2>&1 | FileCheck %s

// Each byte of the struct argument is a separate 4-byte kernel input. Together
// with r0 and the other payload inputs, they need more than the 128 GRFs of
// 64 bytes, while the arguments stay below the 2048-byte limit. Builds with
// assertions used to abort in vISA register allocation, which ran on the
// partially allocated payload after the error had been reported.

// CHECK: error: in kernel 'sum': Kernel inputs exceed total register size!

typedef struct { uchar d[2032]; } args_t;

kernel void sum(global long *out, args_t a) {
  long s = 0;
  for (int i = 0; i < 2032; i++)
    s += a.d[i];
  out[0] = s;
}
