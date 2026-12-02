/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

// REQUIRES: regkeys

// A kernel that calls the programmatic wait (implemented in BiF, barrier.cl) has to request the counter
// address and value as implicit arguments and report require_programmatic_wait in its zeinfo, so that the
// runtime can launch it as a dependent launch. A kernel that doesn't call the wait must not get them.
// RUN: %if dg2-supported %{ ocloc compile -file %s -device dg2 -options "-igc_opts 'DumpZEInfoToConsole=1'" | FileCheck %s %}
// RUN: %if cri-supported %{ ocloc compile -file %s -device cri -options "-igc_opts 'DumpZEInfoToConsole=1'" | FileCheck %s %}

// CHECK: version: '{{[0-9]+\.[0-9]+}}'
// CHECK-LABEL: - name: with_wait
// CHECK: execution_env:
// CHECK: require_programmatic_wait: true
// CHECK: payload_arguments:
// CHECK: - arg_type: programmatic_counter_address
// CHECK-NEXT: offset: {{[0-9]+}}
// CHECK-NEXT: size: {{[0-9]+}}
// CHECK: - arg_type: programmatic_counter_value
// CHECK-NEXT: offset: {{[0-9]+}}
// CHECK-NEXT: size: 8
// CHECK-LABEL: - name: without_wait
// CHECK-NOT: require_programmatic_wait
// CHECK-NOT: programmatic_counter

void __attribute__((overloadable)) __spirv_ProgrammaticWaitINTEL();

kernel void with_wait(global int *in, global int *out) {
  int gid = get_global_id(0);
  __spirv_ProgrammaticWaitINTEL();
  out[gid] = in[gid];
}

kernel void without_wait(global int *in, global int *out) {
  int gid = get_global_id(0);
  out[gid] = in[gid];
}
