/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

// The fused call WA sets only bits[31:16] of the dispatch mask, in SIMD8 too.

// REQUIRES: regkeys, tgllp-supported
// RUN: ocloc compile -file %s -device tgllp -options "-cl-opt-disable -DSG=8 -igc_opts 'VISAOptions=-asmToConsole'" 2>&1 | FileCheck %s
// RUN: ocloc compile -file %s -device tgllp -options "-cl-opt-disable -DSG=16 -igc_opts 'VISAOptions=-asmToConsole'" 2>&1 | FileCheck %s

// CHECK: -fusedCallWA 1
// CHECK: (W) or (1|M0) sr0.2<1>:ud sr0.2<0;1,0>:ud 0xFFFF0000:ud

__attribute__((noinline)) int inner(int n) { return n * 3; }

__attribute__((noinline)) int outer(int n) { return inner(n) + 1; }

__attribute__((intel_reqd_sub_group_size(SG))) kernel void test(global int *out, int n) {
  if (get_local_id(0) == 5)
    out[0] = outer(n);
}
