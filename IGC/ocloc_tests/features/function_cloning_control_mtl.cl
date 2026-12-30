/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

// REQUIRES: mtl-supported
// RUN: ocloc compile -file %s -options "-cl-opt-disable -igc_opts 'DumpZEInfoToConsole=1'" -device mtl | FileCheck %s

// With the call WA required on MTL, a stack call shared by several kernels is
// still compiled once as an indirect function, not cloned into each kernel.

// CHECK: name: Intel_Symbol_Table_Void_Program
// CHECK: functions:
// CHECK-NEXT: - name: outer

__attribute__((noinline)) int inner(int n) { return n * 3; }

__attribute__((noinline)) int outer(int n) { return inner(n) + 1; }

kernel void test_a(global int *out) { out[0] = outer(get_global_id(0)); }

kernel void test_b(global int *out) { out[1] = outer(get_global_id(0) + 1); }
