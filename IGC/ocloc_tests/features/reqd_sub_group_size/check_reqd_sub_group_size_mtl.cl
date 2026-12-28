/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

// REQUIRES: mtl-supported
// RUN: ocloc compile -file %s -options "-cl-opt-disable -igc_opts 'DumpVISAASMToConsole=1'" -device mtl | FileCheck --check-prefix CHECK-VISA %s
// RUN: ocloc compile -file %s -options "-cl-opt-disable -igc_opts 'DumpZEInfoToConsole=1'" -device mtl | FileCheck %s

// As on DG2, EU fusion is disabled for a SIMD32 kernel with nested stack calls.

// CHECK-VISA: .kernel_attr SimdSize=32

// CHECK: name: test_nested
// CHECK: execution_env:
// CHECK: has_stack_calls: true
// CHECK: require_disable_eufusion: true
// CHECK: simd_size: 32
// CHECK: warning: in kernel 'test_nested': EU fusion is disabled, it does not work on the current platform if SIMD32 mode specified by intel_reqd_sub_group_size(32)

__attribute__((noinline)) int inner(int n) { return n * 3; }

__attribute__((noinline)) int outer(int n) { return inner(n) + 1; }

__attribute__((intel_reqd_sub_group_size(32)))
kernel void test_nested(global int *out, int n) {
  if (get_local_id(0) == 50)
    out[0] = outer(n);
}
