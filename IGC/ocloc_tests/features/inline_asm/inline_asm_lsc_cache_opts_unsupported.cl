/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

// UNSUPPORTED: sys32
// REQUIRES: ptl-supported, cri-supported
// RUN: not ocloc compile -file %s -device ptl -options "-DST=.wb.uc" 2>&1 | FileCheck %s --check-prefix=STORE
// RUN: ocloc compile -file %s -device ptl -options "-DST=.wb.wb"
// RUN: not ocloc compile -file %s -device cri -options "-DLD=.ri.ca" 2>&1 | FileCheck %s --check-prefix=LOAD
// RUN: ocloc compile -file %s -device cri -options "-DLD=.ri.ri.ri"
// RUN: ocloc compile -file %s -device cri -options "-DLD=.uc.ca"

// Cache controls in inline vISA that the target cannot encode: L1 write-back
// with L3 uncached is not a store option before Xe3P, and on Xe3P a two-level
// .ri.ca is widened to .ri.ca.uc, while L1 read-invalidate is only encodable
// as .ri.ri.ri. vISA used to abort the compiler on both.

// STORE: error: parsing vISA inline assembly failed:
// STORE: unsupported caching options
// LOAD: error: parsing vISA inline assembly failed:
// LOAD: invalid cache-control options for load

#define STR(x) #x
#define XSTR(x) STR(x)

__attribute__((intel_reqd_sub_group_size(16))) kernel void test(global uint *in, global uint *out) {
#ifdef ST
  uint value = get_global_id(0);
  ulong addr = (ulong)out;
  __asm__ volatile("lsc_store.ugm" XSTR(ST) " (M1, 16) flat[%0]:a64 %1:d32" : : "rw"(addr), "rw"(value));
#else
  uint value;
  ulong addr = (ulong)in;
  __asm__ volatile("lsc_load.ugm" XSTR(LD) " (M1, 1) %0:d32x16t flat[%1]:a64" : "=rw"(value) : "rw.u"(addr));
  out[get_global_id(0)] = value;
#endif
}
