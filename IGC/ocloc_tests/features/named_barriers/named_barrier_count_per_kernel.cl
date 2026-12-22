/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

// REQUIRES: regkeys, pvc-supported
// RUN: ocloc compile -file %s -device pvc -options "-cl-std=CL2.0 -igc_opts 'DumpVISAASMToConsole=1'" 2>&1 | FileCheck %s

// Each kernel gets the named barrier count it uses, not the total of all kernels in the program.
// Kernels are emitted in reverse order.
// CHECK-LABEL: .kernel "helper_only"
// CHECK: .kernel_attr NBarrierCnt=1{{ *$}}
// CHECK-LABEL: .kernel "helper_and_own"
// CHECK: .kernel_attr NBarrierCnt=2{{ *$}}
// CHECK-LABEL: .kernel "plain"
// CHECK-NOT: NBarrierCnt
// CHECK-LABEL: .kernel "one_nb"
// CHECK: .kernel_attr NBarrierCnt=1{{ *$}}
// CHECK-LABEL: .kernel "two_nb"
// CHECK: .kernel_attr NBarrierCnt=2{{ *$}}

__attribute__((intel_reqd_sub_group_size(16)))
kernel void two_nb(global int *out) {
  local NamedBarrier_t *a = named_barrier_init(1);
  local NamedBarrier_t *b = named_barrier_init(1);
  work_group_named_barrier(a, CLK_LOCAL_MEM_FENCE);
  work_group_named_barrier(b, CLK_LOCAL_MEM_FENCE);
  out[get_global_id(0)] = 1;
}

__attribute__((intel_reqd_sub_group_size(16)))
kernel void one_nb(global int *out) {
  local NamedBarrier_t *a = named_barrier_init(1);
  work_group_named_barrier(a, CLK_LOCAL_MEM_FENCE);
  out[get_global_id(0)] = 2;
}

__attribute__((intel_reqd_sub_group_size(16)))
kernel void plain(global int *out) {
  out[get_global_id(0)] = 3;
}

// Called from two kernels; its ID must not clash with helper_and_own's own barrier.
__attribute__((noinline))
void helper(global int *out) {
  local NamedBarrier_t *a = named_barrier_init(1);
  work_group_named_barrier(a, CLK_LOCAL_MEM_FENCE);
  out[get_global_id(0)] += 4;
}

__attribute__((intel_reqd_sub_group_size(16)))
kernel void helper_and_own(global int *out) {
  local NamedBarrier_t *a = named_barrier_init(1);
  helper(out);
  work_group_named_barrier(a, CLK_LOCAL_MEM_FENCE);
}

__attribute__((intel_reqd_sub_group_size(16)))
kernel void helper_only(global int *out) {
  helper(out);
}
