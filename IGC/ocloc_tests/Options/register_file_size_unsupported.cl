/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

// -ze-exp-register-file-size above the default 128 must be one of the platform's
// GRF sizes. Any other size used to crash ocloc; it is now rejected with an error.

// REQUIRES: ptl-supported

// RUN: not ocloc compile -file %s -device ptl -options "-ze-exp-register-file-size 512" 2>&1 | FileCheck %s --check-prefix=CHECK512
// RUN: not ocloc compile -file %s -device ptl -options "-ze-exp-register-file-size 200" 2>&1 | FileCheck %s --check-prefix=CHECK200
// RUN: ocloc compile -file %s -device ptl -options "-ze-exp-register-file-size 256" 2>&1 | FileCheck %s --check-prefix=CHECK-OK
// RUN: ocloc compile -file %s -device ptl -options "-ze-exp-register-file-size 100" 2>&1 | FileCheck %s --check-prefix=CHECK-OK

// CHECK512: error: exp-register-file-size 512 is not supported on this platform
// CHECK512: Build failed

// CHECK200: error: exp-register-file-size 200 is not supported on this platform
// CHECK200: Build failed

// CHECK-OK: Build succeeded

kernel void k(global float *p) { p[get_global_id(0)] += 1.0f; }
