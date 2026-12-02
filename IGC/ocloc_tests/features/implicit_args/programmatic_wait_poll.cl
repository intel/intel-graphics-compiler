/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

// The programmatic wait (__spirv_ProgrammaticWaitINTEL in Source/IGC/BiFModule/Implementation/barrier.cl) has to
// re-read the counter on every iteration of its poll loop. A load that is modelled as a pure read gets hoisted out of
// the loop by the optimizer, and the wait then reads the counter once and does not wait for the preceding kernel.
// The counter is 64 bit on Xe3p and later (CRI) and 32 bit on the other platforms (BMG).
//
// Only the emitted shape of the loop is checked. That the wait blocks until the preceding kernel has completed is
// runtime behaviour an offline compile cannot show.

// REQUIRES: regkeys

// RUN: %if cri-supported %{ ocloc compile -file %s -device cri -options "-igc_opts 'PrintToConsole=1 PrintAfter=Layout,DumpVISAASMToConsole=1'" 2>&1 | FileCheck %s --check-prefixes=CHECK-IR-CRI,CHECK-ISA-CRI %}
// RUN: %if bmg-supported %{ ocloc compile -file %s -device bmg -options "-igc_opts 'PrintToConsole=1 PrintAfter=Layout,DumpVISAASMToConsole=1'" 2>&1 | FileCheck %s --check-prefixes=CHECK-IR-BMG,CHECK-ISA-BMG %}

// The poll is a load with side effects (LSCLoadWithSideEffects), which is never hoisted, CSEd or dropped. The operands
// are the data size (3 = D32, 4 = D64), the vector size 1 and the cache control 2 (LSC_LDCC_L1UC_L3C).
// On CRI the poll also reads the counter bypassing L2 (cache control 19, LSC_LDCC_L1UC_L2UC_L3C) every 1024th spin:
// continuous L2 cached polling can starve the write back of the producer's fence (HSD 21046571601, GSD-13836).
// The loop is peeled once, so the sequence is: first poll, periodic L2 bypass, poll in the loop.
// CHECK-IR-CRI-LABEL: define spir_kernel void @consumer
// CHECK-IR-CRI:       call i64 @llvm.genx.GenISA.LSCLoadWithSideEffects.i64.p1({{.*}}, i32 0, i32 4, i32 1, i32 2)
// CHECK-IR-CRI:       call i64 @llvm.genx.GenISA.LSCLoadWithSideEffects.i64.p1({{.*}}, i32 0, i32 4, i32 1, i32 19)
// CHECK-IR-CRI:       call i64 @llvm.genx.GenISA.LSCLoadWithSideEffects.i64.p1({{.*}}, i32 0, i32 4, i32 1, i32 2)
// CHECK-IR-BMG-LABEL: define spir_kernel void @consumer
// CHECK-IR-BMG:       call i32 @llvm.genx.GenISA.LSCLoadWithSideEffects.i32.p1({{.*}}, i32 0, i32 3, i32 1, i32 2)

// In vISA the counter load has to be inside the loop. On CRI that is the poll load that follows the periodic L2
// bypass load: a load hoisted out of the loop would leave only the bypass load in it. On the other platforms the first
// branch after the poll load is the back edge of the poll loop, so there must be no label between the load and that
// branch; a load hoisted out of the loop is followed by the label of the (then empty) loop body before the branch. The
// checks do not depend on the names or the numbers of the blocks, which differ between platforms and builds. The fence
// and the barrier that release the work-group follow the loop.
// CHECK-ISA-CRI-LABEL: .kernel "consumer"
// The dump can hold more than one compilation of the kernel (for example another SIMD size), so the NOT checks keep the
// sequence inside one kernel.
// CHECK-ISA-CRI:       lsc_load.ugm.uc.ca.uc {{.*}}:d64
// CHECK-ISA-CRI-NOT:   {{^}}.kernel "
// CHECK-ISA-CRI:       lsc_load.ugm.uc.uc.ca {{.*}}:d64
// CHECK-ISA-CRI-NOT:   {{^}}.kernel "
// CHECK-ISA-CRI:       lsc_load.ugm.uc.ca.uc {{.*}}:d64
// CHECK-ISA-CRI-NOT:   {{^}}.kernel "
// CHECK-ISA-CRI:       goto
// CHECK-ISA-CRI:       lsc_fence.ugm.evict.gpu
// CHECK-ISA-CRI-NEXT:  barrier
// CHECK-ISA-BMG-LABEL: .kernel "consumer"
// CHECK-ISA-BMG:       lsc_load.ugm.uc.ca {{.*}}:d32
// CHECK-ISA-BMG-NOT:   {{^}}_consumer_{{[_a-zA-Z0-9]*}}:
// CHECK-ISA-BMG:       goto
// CHECK-ISA-BMG:       lsc_fence.ugm.invalidate.gpu
// CHECK-ISA-BMG-NEXT:  barrier

void __attribute__((overloadable)) __spirv_ProgrammaticWaitINTEL();

kernel void consumer(global const uint *data, global uint *out) {
  __spirv_ProgrammaticWaitINTEL();
  out[get_global_id(0)] = data[get_global_id(0)];
}
