/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

// REQUIRES: regkeys, mtl-supported
// The ON checks expect a 64-bit private pointer.
// UNSUPPORTED: sys32
// RUN: ocloc compile -file %s -device mtl -options "-cl-std=CL2.0 -igc_opts 'DumpVISAASMToConsole=1,\
// RUN:   EnablePrivMemNewSOATranspose=2,EnableSOAAcrossCalls=1,EnableSOAUniformArgs=1'" | FileCheck %s --check-prefix=ON
// RUN: ocloc compile -file %s -device mtl -options "-cl-std=CL2.0 -igc_opts 'DumpVISAASMToConsole=1,\
// RUN:   EnablePrivMemNewSOATranspose=2,EnableSOAAcrossCalls=1,EnableSOAUniformArgs=0'" | FileCheck %s --check-prefix=OFF

// A SoA-promoted private array is passed to a subroutine called under divergent control flow.
// With EnableSOAUniformArgs, the pointer argument is a uniform variable shared by the caller and
// the callee: the caller writes it with scalar no-mask moves of a value it proves uniform, and the
// callee reads it with a scalar region; no first-active-lane copy (fbl) is needed. Without it, the
// argument holds one pointer per lane. Block labels are not checked: the names they are built from are
// not kept in every build.

// ON: .decl [[P:[A-Za-z0-9_]+]] v_type=G type=uq num_elts=1 align=hword
// ON: .decl [[P0:[A-Za-z0-9_]+]] v_type=G type=ud num_elts=2 align=hword alias=<[[P]], 0>
// ON: .decl [[P1:[A-Za-z0-9_]+]] v_type=G type=d num_elts=2 align=hword alias=<[[P]], 0>
// ON-NOT: fbl
// ON: mov (M1_NM, 2) [[P0]](0,0)<1>
// ON-NOT: fbl
// ON: call (M1, {{[0-9]+}}) callee
// ON-LABEL: .function "callee
// ON: [[P1]](0,0)<0;1,0>

// OFF-NOT: type=uq num_elts=1 align=hword
// OFF-NOT: mov (M1_NM, 2)
// OFF: call (M1, {{[0-9]+}}) callee

__attribute__((noinline)) float callee(float *p, int k) {
  float v = p[5] + p[k & 63];
  p[k & 63] = v;
  return v;
}

__kernel void test(__global float *out, int n) {
  float a[64];
  int gid = get_global_id(0);
  for (int i = 0; i < 64; ++i)
    a[(i * 7 + n) & 63] = out[i + gid];
  float r = 0.0f;
  if (gid & 1)
    r = callee(a, gid);
  out[gid] = r + a[gid & 63];
}
