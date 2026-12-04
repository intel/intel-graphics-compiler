/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

// REQUIRES: regkeys, dg2-supported, llvm-16-plus

// RUN: ocloc compile -file %s -device dg2 -options "-cl-std=CL2.0 -igc_opts 'EnableOpaquePointersBackend=1 PrintToConsole=1 PrintAfter=EmitPass'" 2>&1 | FileCheck %s
// RUN: ocloc compile -file %s -device dg2 -options "-cl-std=CL2.0 -igc_opts 'EnableOpaquePointersBackend=1 PrintToConsole=1 PrintAfter=igc-resolve-atomics'" 2>&1 | FileCheck %s --check-prefix=CHECK-LOCK

// DG2 has no 64-bit SLM compare-exchange, so a local 64-bit atomic is emulated with one of
// the local spinlocks, taken with a 32-bit compare-exchange.

// CHECK: @spinlock = addrspace(3) global [16 x i32]
// CHECK-LABEL: define spir_kernel void @test(
// CHECK: call i32 @llvm.genx.GenISA.icmpxchgatomicraw.i32.p3
// CHECK-NOT: icmpxchgatomicraw.i64

// The lock guarding an address is selected by its 8-byte SLM granule:
// &spinlock[(address >> 3) & 15].
// CHECK-LOCK-LABEL: define spir_kernel void @test(
// CHECK-LOCK: init_spinlock_var.end:
// CHECK-LOCK: [[LOCK0:%[^ ]+]] = getelementptr inbounds [16 x i32], ptr addrspace(3) @spinlock, i32 0, i32 0
// CHECK-LOCK: [[ADDR:%[^ ]+]] = ptrtoint ptr addrspace(3) %{{.*}} to i64
// CHECK-LOCK: [[ADDR32:%[^ ]+]] = trunc i64 [[ADDR]] to i32
// CHECK-LOCK: [[GRANULE:%[^ ]+]] = lshr i32 [[ADDR32]], 3
// CHECK-LOCK: [[IDX:%[^ ]+]] = and i32 [[GRANULE]], 15
// CHECK-LOCK: [[IDX64:%[^ ]+]] = zext {{.*}}i32 [[IDX]] to i64
// CHECK-LOCK: getelementptr inbounds {{.*}}, ptr addrspace(3) [[LOCK0]], i64 [[IDX64]]

// With a kernel-scope __local variable the guarded address is a constant. The lock pointers must still be
// instructions (not constant expressions), which InlineLocalsResolution needs to give the locks an SLM offset.
// CHECK-LOCK-LABEL: define spir_kernel void @test_kernel_scope(
// CHECK-LOCK: init_spinlock_var.start:
// CHECK-LOCK-COUNT-16: = getelementptr inbounds [16 x i32], ptr addrspace(3) @spinlock, i32 0, i32 {{[0-9]+}}
// CHECK-LOCK: init_spinlock_var.end:
// CHECK-LOCK: = getelementptr inbounds [16 x i32], ptr addrspace(3) @spinlock, i32 0, i32 0
// CHECK-LOCK: ptrtoint ptr addrspace(3) @test_kernel_scope.x to i32

#pragma OPENCL EXTENSION cl_khr_int64_base_atomics : enable

// Each group of 64 work-items updates its own long, so the lanes don't all share one lock.
kernel void test(__global long *out, __local long *data, long cmp, long val)
{
    size_t lid = get_local_id(0);
    out[get_global_id(0)] = atom_cmpxchg((volatile __local long *)(data + lid / 64), cmp, val);
}

kernel void test_kernel_scope(__global long *out, long cmp, long val)
{
    __local long x;
    out[get_global_id(0)] = atom_cmpxchg((volatile __local long *)&x, cmp, val);
}
