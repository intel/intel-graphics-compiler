/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

// Check that the wait loop in __global_barrier_atomic()
// (Source/IGC/BiFModule/Implementation/barrier.cl) polls the sync variable with an
// L1-uncached load, with no atomic read-modify-write and no L1-invalidating fence inside
// the loop, and that the barrier's other atomics are left alone.
//
// Only the emitted shape of the poll is checked. What that shape protects - arrivals not
// being starved by the poll, and L1 not being flushed on every spin - is many-workgroup
// runtime behaviour an offline compile cannot show.

// REQUIRES: regkeys

// Only PlatformType >= IGFX_NVL takes the atomic implementation (global_barrier() in
// barrier.cl); DG2 stays on __global_barrier_nonatomic() and is the negative control.
// RUN: %if cri-supported %{ ocloc compile -file %s -device cri -options "-cl-std=CL3.0 -igc_opts 'PrintToConsole=1 PrintAfter=Layout'" -internal_options "-cl-ext=-all,+cl_intel_concurrent_dispatch" 2>&1 | FileCheck %s --check-prefix=CHECK-ATOMIC %}
// RUN: %if dg2-supported %{ ocloc compile -file %s -device dg2 -options "-cl-std=CL3.0 -igc_opts 'PrintToConsole=1 PrintAfter=Layout'" -internal_options "-cl-ext=-all,+cl_intel_concurrent_dispatch" 2>&1 | FileCheck %s --check-prefix=CHECK-NONATOMIC %}
//
// Additional vISA check, as the IR checks above cannot show the poll is a loop.
// RUN: %if cri-supported %{ ocloc compile -file %s -device cri -options "-cl-std=CL3.0 -igc_opts 'DumpVISAASMToConsole=1'" -internal_options "-cl-ext=-all,+cl_intel_concurrent_dispatch" | FileCheck %s --check-prefix=CHECK-ISA %}

// CHECK-ATOMIC-LABEL: define spir_kernel void @test
//
// The arrive side stays atomic. The trailing immediate of GenISA.intatomicraw is the
// IGC::AtomicOp (Source/IGC/Compiler/CodeGenPublicEnums.h): 1 = SUB, 2 = INC, 8 = AND,
// 9 = OR. These guard against over-applying the fix to the barrier's other atomics.
// CHECK-ATOMIC:       call i32 @llvm.genx.GenISA.intatomicraw{{.*}}, i32 0, i32 9)
// CHECK-ATOMIC:       call i32 @llvm.genx.GenISA.intatomicraw{{.*}}, i32 0, i32 2)
// CHECK-ATOMIC:       call i32 @llvm.genx.GenISA.intatomicraw{{.*}}, i32 %{{[0-9]+}}, i32 1)
//
// Check that the poll uses LSCLoadWithSideEffects and compares the result with zero.
// Reject atomic RMWs and an acquire-only fence between the arrival and the poll.
// That fence has L1 invalidate=true and evict=false; the surrounding AcquireRelease
// fences also set evict=true and are not excluded.
// Load operands 3/1 encode D32V1. Cache control 2 (LSC_LDCC_L1UC_L3C) bypasses L1; on Xe3P
// every 1024th spin also polls with 19 (LSC_LDCC_L1UC_L2UC_L3C) to bypass L2.
// _se_ prevents hoisting; vISA checks below verify the loads stay in the loop.
// CHECK-ATOMIC-NOT:   GenISA.intatomicraw
// CHECK-ATOMIC-NOT:   call void @llvm.genx.GenISA.memoryfence(i1 true, i1 true, i1 false, i1 false, i1 false, i1 true, i1 true, i1 false, i32 3)
// CHECK-ATOMIC:       %[[POLL1:[0-9]+]] = call i32 @llvm.genx.GenISA.LSCLoadWithSideEffects.{{[^(]*}}({{.*}}addrspace(1){{.*}}, i32 0, i32 3, i32 1, i32 2)
// CHECK-ATOMIC-NEXT:  icmp eq i32 %[[POLL1]], 0
// CHECK-ATOMIC-NOT:   GenISA.intatomicraw
// CHECK-ATOMIC:       %[[POLL2:[0-9]+]] = call i32 @llvm.genx.GenISA.LSCLoadWithSideEffects.{{[^(]*}}({{.*}}addrspace(1){{.*}}, i32 0, i32 3, i32 1, i32 19)
// CHECK-ATOMIC-NEXT:  icmp eq i32 %[[POLL2]], 0
// CHECK-ATOMIC-NOT:   GenISA.intatomicraw
// CHECK-ATOMIC:       %[[POLL3:[0-9]+]] = call i32 @llvm.genx.GenISA.LSCLoadWithSideEffects.{{[^(]*}}({{.*}}addrspace(1){{.*}}, i32 0, i32 3, i32 1, i32 2)
// CHECK-ATOMIC-NEXT:  icmp eq i32 %[[POLL3]], 0
//
// The offset selector flip after the wait stays atomic as well: AND 0 then OR 1.
// CHECK-ATOMIC:       call i32 @llvm.genx.GenISA.intatomicraw{{.*}}, i32 0, i32 8)
// CHECK-ATOMIC:       call i32 @llvm.genx.GenISA.intatomicraw{{.*}}, i32 1, i32 9)

// Same poll in vISA, anchored at lsc_atomic_isub: plain lsc_loads (no atomics or fences),
// L2-cached (.uc.ca.uc) every spin and L2-bypass (.uc.uc.ca) every 1024th spin.
// CHECK-ISA-LABEL: .kernel "test"
// CHECK-ISA:       lsc_atomic_isub.ugm
// CHECK-ISA-NOT:   lsc_fence
// CHECK-ISA:       lsc_load.ugm.uc.ca.uc {{.*}}
// CHECK-ISA:       mov {{.*}} 0x1:d
// CHECK-ISA:       {{^}}[[POLL:[_a-zA-Z0-9]+]]:
// CHECK-ISA-NEXT:    and {{.*}} 0x3ff:d
// CHECK-ISA-NOT:     lsc_fence
// CHECK-ISA:         lsc_load.ugm.uc.uc.ca {{.*}}
// CHECK-ISA-NOT:     lsc_fence
// CHECK-ISA:         lsc_load.ugm.uc.ca.uc {{.*}}
// CHECK-ISA-NOT:     lsc_fence
// CHECK-ISA:         add {{.*}} 0x1:w
// CHECK-ISA-NEXT:    goto {{.*}}[[POLL]]

// __global_barrier_nonatomic() uses no atomics at all - arrival is a flag-byte store and
// the wait a flag load - so pinning it keeps a change to the atomic implementation from
// reaching older platforms. The positive checks keep the CHECK-NOTs from passing
// vacuously on an empty kernel (extension not enabled, or the valid check folded away).
// CHECK-NONATOMIC-LABEL: define spir_kernel void @test
// CHECK-NONATOMIC-NOT:   GenISA.intatomicraw
// CHECK-NONATOMIC:       store volatile i8 1, {{.*}}addrspace(1)
// CHECK-NONATOMIC-NOT:   GenISA.intatomicraw
// CHECK-NONATOMIC:       load volatile i8, {{.*}}addrspace(1)
// CHECK-NONATOMIC-NOT:   GenISA.intatomicraw

kernel void test() {
  if (intel_is_device_barrier_valid()) {
    intel_device_barrier(CLK_GLOBAL_MEM_FENCE, memory_scope_device);
  }
}
