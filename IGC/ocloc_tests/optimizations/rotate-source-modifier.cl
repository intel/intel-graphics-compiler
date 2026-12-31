/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

// rol and ror have no source modifiers. A negation of an input must stay an
// instruction of its own, it must not become a modifier of the rotate.

// REQUIRES: regkeys, bmg-supported, dg2-supported

// RUN: ocloc compile -file %s -device bmg -options "-igc_opts 'DumpVISAASMToConsole=1'" 2>&1 | FileCheck %s
// RUN: ocloc compile -file %s -device dg2 -options "-igc_opts 'DumpVISAASMToConsole=1'" 2>&1 | FileCheck %s

// CHECK-LABEL: .kernel "negated_value"
// CHECK-NOT: {{ro[lr]}} {{.*}}(-)
// CHECK: {{ro[lr]}} (M1, 16) V{{[0-9]+}}(0,0)<1> V{{[0-9]+}}(0,0)<1;1,0> 0x7

__attribute__((intel_reqd_sub_group_size(16)))
kernel void negated_value(global const uint *a, global uint *r) {
  size_t i = get_global_id(0);
  r[i] = rotate(0u - a[i], 7u);
}

// CHECK-LABEL: .kernel "negated_amount"
// CHECK-NOT: {{ro[lr]}} {{.*}}(-)
// CHECK: {{ro[lr]}} (M1, 16) V{{[0-9]+}}(0,0)<1> V{{[0-9]+}}(0,0)<1;1,0> V{{[0-9]+}}(0,0)<1;1,0>

__attribute__((intel_reqd_sub_group_size(16)))
kernel void negated_amount(global const uint *a, global const uint *b, global uint *r) {
  size_t i = get_global_id(0);
  r[i] = rotate(a[i], 0u - b[i]);
}
