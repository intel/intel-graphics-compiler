/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/
// REQUIRES: cri-supported

// Immediate srnd src1 must be emitted as uw/ub.

// RUN: ocloc compile -file %s -device cri -options "-cl-std=CL3.0 -igc_opts 'DumpVISAASMToConsole=1'" | FileCheck %s

half __attribute__((overloadable)) intel_convert_half_srnd(float source, ushort random);
uchar __attribute__((overloadable)) intel_convert_bfloat8_as_uchar_srnd(half source, uchar random);

// CHECK-LABEL: .kernel "test_f2hf"
// CHECK: srnd (M1_NM, {{[0-9]+}}) {{[A-z0-9_]+}}(0,0)<1> {{[A-z0-9_]+}}(0,0)<1;1,0> 0x9a5b:uw
kernel void test_f2hf(global const float *x, global half *out) {
  size_t i = get_global_id(0);
  out[i] = intel_convert_half_srnd(x[i], (ushort)0x9a5b);
}

// CHECK-LABEL: .kernel "test_f2hf_uniform"
// CHECK: srnd (M1_NM, 1) {{[A-z0-9_]+}}(0,0)<1> {{[A-z0-9_]+}}(0,0)<1;1,0> 0x9a5b:uw
kernel void test_f2hf_uniform(global const float *x, global half *out) {
  out[0] = intel_convert_half_srnd(x[0], (ushort)0x9a5b);
}

// CHECK-LABEL: .kernel "test_hf2bf8"
// CHECK: srnd (M1_NM, {{[0-9]+}}) {{[A-z0-9_]+}}(0,0)<1> {{[A-z0-9_]+}}(0,0)<1;1,0> 0xa5:ub
kernel void test_hf2bf8(global const half *x, global uchar *out) {
  size_t i = get_global_id(0);
  out[i] = intel_convert_bfloat8_as_uchar_srnd(x[i], (uchar)0xa5);
}
