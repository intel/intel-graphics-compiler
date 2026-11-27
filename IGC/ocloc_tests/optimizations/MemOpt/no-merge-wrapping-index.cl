/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

// MemOpt must not merge q[i] and q[(uchar)(i + 1)]: for i = 255 the second
// load reads q[0], not q[256]. With i &= 127 the index cannot wrap, so the
// loads still merge. The stores to out[2 * gid] and out[2 * gid + 1] merge in
// both kernels.

// REQUIRES: regkeys, bmg-supported

// RUN: ocloc compile -file %s -device bmg -options "-igc_opts 'VISAOptions=-asmToConsole'" 2>&1 | FileCheck %s

// CHECK-LABEL: //.kernel wrap
// CHECK-NOT:     load.ugm.d32x2
// CHECK-COUNT-2: load.ugm.d32.
// CHECK-NOT:     load.ugm.d32x2
// CHECK:         store.ugm.d32x2
kernel void wrap(global const int *p, global int *out, uchar base) {
  size_t gid = get_global_id(0);
  global const int *q = p + 256 * gid;
  uchar i = base + gid;
  int a = q[i];
  int b = q[(uchar)(i + 1)];
  out[2 * gid] = a;
  out[2 * gid + 1] = b;
}

// CHECK-LABEL: //.kernel bounded
// CHECK:         load.ugm.d32x2
// CHECK:         store.ugm.d32x2
kernel void bounded(global const int *p, global int *out, uchar base) {
  size_t gid = get_global_id(0);
  global const int *q = p + 256 * gid;
  uchar i = base + gid;
  i &= 127;
  int a = q[i];
  int b = q[(uchar)(i + 1)];
  out[2 * gid] = a;
  out[2 * gid + 1] = b;
}
