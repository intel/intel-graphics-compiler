/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

// REQUIRES: regkeys, bmg-supported, llvm-16-plus

// RUN: ocloc compile -file %s -device bmg \
// RUN: -options "-igc_opts 'PrintToConsole=1 PrintBefore=igc-scalarize'" \
// RUN: -out_dir /dev/null 2>&1 | FileCheck %s

// Check rhadd(ulong) with ULONG_MAX inputs; the calls fold to constant stores.

// CHECK-LABEL: define spir_kernel void @test(
// CHECK: store i64 -1, ptr addrspace(1) %out,
// CHECK: store i64 -1,
// CHECK: store i64 -9223372036854775808,

kernel void test(global ulong *out) {
  out[0] = rhadd(ULONG_MAX, ULONG_MAX);     // ULONG_MAX
  out[1] = rhadd(ULONG_MAX - 1, ULONG_MAX); // ULONG_MAX
  out[2] = rhadd(ULONG_MAX, 0UL);           // 0x8000000000000000
}
