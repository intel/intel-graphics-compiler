/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

// UNSUPPORTED: sys32
// REQUIRES: ptl-supported
// RUN: ocloc compile -file %s -device ptl -options "-igc_opts 'DumpASMToConsole=1'" 2>&1 | FileCheck %s

// A uniform 64-bit address passed to inline vISA with "rw.u" is declared with
// qword alignment, so register allocation could place it inside a GRF
// (rN.6:q). A send encodes src0 as a GRF number only, so the message then read
// its address from rN.0:q. src0 must start on a GRF boundary, like dst and src1.

// CHECK: add (1|M0) r[[ADDR:[0-9]+]].0<1>:q
// CHECK: send.ugm (1|M0) {{r[0-9]+}} r[[ADDR]] {{.*}}load.ugm.d32x64t.a64

__attribute__((intel_reqd_sub_group_size(16))) kernel void test(global const uint *src, global const int *idx,
                                                                global uint *out) {
  uint lane = get_sub_group_local_id();
  int row = idx[lane];
  __attribute__((opencl_unroll_hint(1))) for (int k = 0; k < 16; ++k) {
    ulong addr = (ulong)(src + intel_sub_group_shuffle(row, k) * 256);
    uint4 v;
    __asm__ volatile("lsc_load.ugm.uc.ca (M1, 1) %0:d32x64t flat[%1]:a64" : "=rw"(v) : "rw.u"(addr));
    out[k * 16 + lane] = v.x;
  }
}
