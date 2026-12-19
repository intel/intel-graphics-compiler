// SPDX-License-Identifier: MIT
// REQUIRES: regkeys, pvc-supported
// RUN: ocloc compile -file %s -device pvc \
// RUN: -options "-cl-std=CL2.0 -igc_opts 'PrintToConsole=1 PrintBefore=EmitPass'" \
// RUN: -out_dir /dev/null 2>&1 | FileCheck %s

#pragma OPENCL EXTENSION cl_khr_fp16 : enable
#pragma OPENCL EXTENSION cl_khr_fp64 : enable

// Compare raw bits because floating-point equality cannot distinguish the zeros.
// CHECK-LABEL: define {{.*}}spir_kernel void @signed_zero
// CHECK: store i32 1,
kernel void signed_zero(global int *ok) {
  int eh, ef, ed;
  int2 ev;
  half h = frexp((half)-0.0f, &eh);
  float f = frexp(-0.0f, &ef);
  double d = frexp(-0.0, &ed);
  float2 v = frexp((float2)(-0.0f, 0.0f), &ev);
  *ok = as_ushort(h) == 0x8000 && as_uint(f) == 0x80000000u &&
        as_ulong(d) == 0x8000000000000000UL && as_uint(v.x) == 0x80000000u &&
        as_uint(v.y) == 0 && eh == 0 && ef == 0 && ed == 0 && ev.x == 0 && ev.y == 0;
}
