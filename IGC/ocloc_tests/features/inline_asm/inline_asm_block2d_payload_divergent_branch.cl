/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

// REQUIRES: regkeys, pvc-supported
// RUN: ocloc compile -file %s -options "-igc_opts 'DumpVISAASMToConsole=1'" -device pvc | FileCheck %s

// The address payload is built once, at uniform control flow, and passed to inline asm as "rw.u".
// Its block Y comes from a branch on get_local_id(0) that WIAnalysis cannot prove uniform. Jump
// threading must not copy the payload copy and update into the arms of that branch: the payload phi
// it would leave is not uniform, and the build failed with "Constraints for inline assembly cannot
// be validated".

// CHECK-LABEL: .kernel "store_rows"
// CHECK: lsc_store_block2d.ugm (M1, 1) flat[{{[^ ]+}} + (0,0)] {{[^ ]+}}:d16.16x1nn

int *__builtin_IB_subgroup_createBlock2DAddressPayload(long base, int width_minus_one, int height_minus_one,
                                                       int pitch_minus_one, int blockX, int blockY, int blockWidth,
                                                       int blockHeight, int numBlocks);
int *__builtin_IB_subgroup_copyBlock2DAddressPayload(int *AP);
void __builtin_IB_subgroup_setBlock2DAddressPayloadBlockY(int *addrPayload, int blockY);

__attribute__((intel_reqd_sub_group_size(16))) kernel void store_rows(global short *out, global int *flag, int n,
                                                                      int d) {
  int lid = get_local_id(0);
  int *base = __builtin_IB_subgroup_createBlock2DAddressPayload((long)out, 63, 31, 63, 0, 0, 16, 1, 1);
  int y = (lid >> 4) < n ? (lid >> 4) * 8 / d : -1;
  int *p = __builtin_IB_subgroup_copyBlock2DAddressPayload(base);
  __builtin_IB_subgroup_setBlock2DAddressPayloadBlockY(p, y);
  if (y < 0)
    *flag = 1;
  short v = lid;
  __asm__ volatile("lsc_store_block2d.ugm (M1, 1) flat[%1+(0,0)] %0:d16.16x1nn" ::"rw"(v), "rw.u"(p));
}
