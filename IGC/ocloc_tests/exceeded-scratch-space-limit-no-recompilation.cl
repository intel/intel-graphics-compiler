/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

// A kernel that exceeds the scratch space limit in its first compilation must
// fail the build instead of being left out of the binary. Dropping the SIMD
// size would need a recompilation, which doesn't happen with -cl-opt-disable
// nor with FP64 emulation.

// REQUIRES: regkeys
// RUN: %if bmg-supported %{ not ocloc compile -file %s -device bmg -options "-cl-opt-disable -igc_opts 'MaxPerThreadScratchSpaceOverride=64'" 2>&1 | FileCheck %s %}
// RUN: %if dg2-supported %{ not ocloc compile -file %s -device dg2 -options "-cl-fp64-gen-emu -igc_opts 'MaxPerThreadScratchSpaceOverride=64'" -internal_options "-cl-ext=-all,+cl_khr_fp64" 2>&1 | FileCheck %s %}

// CHECK: error: in kernel 'test': total scratch space exceeds HW supported limit: {{[0-9]+}} bytes (max permitted PTSS 64 bytes)

#pragma OPENCL EXTENSION cl_khr_fp64 : enable

void store_sum(global double *out, double a, double b) { out[get_global_id(0)] = a + b; }

kernel void test(global double *out, double a, double b) { store_sum(out, a, b); }
