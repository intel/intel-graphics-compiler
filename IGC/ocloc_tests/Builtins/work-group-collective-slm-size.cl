/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

// REQUIRES: regkeys

// Work-group reductions and scans combine one partial result per subgroup in SLM. Each subgroup of a work-group runs
// on one hardware thread of a dual subslice, which has 64 threads on PVC and BMG, so the SLM holds 64 elements, not
// one for each work-item of a 1024-item work-group.
// RUN: %if pvc-supported %{ ocloc compile -file %s -device pvc -options "-cl-std=CL2.0 -igc_opts 'DumpZEInfoToConsole=1'" 2>&1 | FileCheck %s %}
// RUN: %if bmg-supported %{ ocloc compile -file %s -device bmg -options "-cl-std=CL2.0 -igc_opts 'DumpZEInfoToConsole=1'" 2>&1 | FileCheck %s %}

// CHECK-LABEL: - name: reduce_int
// CHECK: slm_size: 256
// CHECK-LABEL: - name: reduce_long
// CHECK: slm_size: 512
// CHECK-LABEL: - name: scan_float
// CHECK: slm_size: 256

kernel void reduce_int(global int *out) { out[get_group_id(0)] = work_group_reduce_add((int)get_local_id(0)); }

kernel void reduce_long(global long *out) { out[get_group_id(0)] = work_group_reduce_max((long)get_local_id(0)); }

kernel void scan_float(global float *out) {
  out[get_global_id(0)] = work_group_scan_exclusive_min((float)get_local_id(0));
}
