/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

// REQUIRES: regkeys, dg2-supported

// RUN: ocloc compile -file %s -device dg2 -options "-igc_opts 'PrintToConsole=1 PrintAfter=BIImport'" 2>&1 | FileCheck %s

// With the BiF compiled per module, the fma that mad calls when MadEnable is
// off must stay an llvm.fma and a select, not become a branch.

// CHECK-LABEL: define {{.*}}<16 x float> @_Z15__spirv_ocl_madDv16_fS_S_(
// CHECK-NOT: br {{.*}}label
// CHECK: call float @llvm.fma.f32(
// CHECK-NOT: br {{.*}}label
// CHECK: select i1
// CHECK-NOT: br {{.*}}label
// CHECK: ret <16 x float>

kernel void k(global float16 *a) {
  size_t i = get_global_id(0);
  a[i] = mad(a[i], a[i + 1], a[i + 2]);
}
