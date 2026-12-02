/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

// REQUIRES: regkeys

// With -ze-opt-insert-programmatic-wait every kernel gets the programmatic wait (and so the counter address and value
// as implicit arguments and require_programmatic_wait in its zeinfo), also a kernel that does not call it. Without the
// option only the kernel that calls the wait gets them.
// RUN: %if dg2-supported %{ ocloc compile -file %s -device dg2 -options "-ze-opt-insert-programmatic-wait -igc_opts 'DumpZEInfoToConsole=1'" | FileCheck %s %}
// RUN: %if cri-supported %{ ocloc compile -file %s -device cri -options "-ze-opt-insert-programmatic-wait -igc_opts 'DumpZEInfoToConsole=1'" | FileCheck %s %}
// RUN: %if cri-supported %{ ocloc compile -file %s -device cri -options "-cl-intel-insert-programmatic-wait -igc_opts 'DumpZEInfoToConsole=1'" | FileCheck %s %}
// RUN: %if dg2-supported %{ ocloc compile -file %s -device dg2 -options "-igc_opts 'DumpZEInfoToConsole=1'" | FileCheck %s --check-prefix=CHECK-OFF %}
// RUN: %if cri-supported %{ ocloc compile -file %s -device cri -options "-igc_opts 'DumpZEInfoToConsole=1'" | FileCheck %s --check-prefix=CHECK-OFF %}

// CHECK-LABEL: - name: without_wait
// CHECK: require_programmatic_wait: true
// CHECK: payload_arguments:
// CHECK: - arg_type: programmatic_counter_address
// CHECK: - arg_type: programmatic_counter_value
// CHECK-LABEL: - name: with_wait
// CHECK: require_programmatic_wait: true
// CHECK: - arg_type: programmatic_counter_address
// CHECK: - arg_type: programmatic_counter_value

// CHECK-OFF-LABEL: - name: without_wait
// CHECK-OFF-NOT: require_programmatic_wait
// CHECK-OFF-NOT: programmatic_counter
// CHECK-OFF-LABEL: - name: with_wait
// CHECK-OFF: require_programmatic_wait: true
// CHECK-OFF: - arg_type: programmatic_counter_address
// CHECK-OFF: - arg_type: programmatic_counter_value

void __attribute__((overloadable)) __spirv_ProgrammaticWaitINTEL();

kernel void without_wait(global int *in, global int *out) {
  int gid = get_global_id(0);
  out[gid] = in[gid];
}

kernel void with_wait(global int *in, global int *out) {
  int gid = get_global_id(0);
  __spirv_ProgrammaticWaitINTEL();
  out[gid] = in[gid];
}
