/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

// The programmatic wait can be called from a function that the kernel calls through a function pointer. Such a
// function is a stack call and cannot take the counter address and value as arguments, so it reads them from the
// implicit argument buffer. The compilation has to succeed (it used to end with an access violation in the compiler),
// and the runtime has to be told per function that the wait is called: the functions get require_programmatic_wait in
// their zeinfo, as the functions that use the sync buffer get require_sync_buffer.

// REQUIRES: regkeys

// A kernel that calls a function through a pointer fails an assertion in CEncoder::Copy (called from
// EmitPass::emitAddrSpaceToGenericCast) with 32 bit pointers in debug builds. It does so without any programmatic
// wait: a kernel that only stores through the pointed to function asserts the same way (ocloc -32 on the debug build).
// UNSUPPORTED: sys32

// RUN: %if cri-supported %{ ocloc compile -file %s -device cri -options "-cl-std=CL2.0 -igc_opts 'DumpZEInfoToConsole=1'" -internal_options "-cl-ext=+__cl_clang_function_pointers" | FileCheck %s %}
// RUN: %if bmg-supported %{ ocloc compile -file %s -device bmg -options "-cl-std=CL2.0 -igc_opts 'DumpZEInfoToConsole=1'" -internal_options "-cl-ext=+__cl_clang_function_pointers" | FileCheck %s %}

// CHECK: version: '{{[0-9]+\.[0-9]+}}'
// CHECK-LABEL: kernels:
// CHECK: - name: consumerWaitThroughPointer
// CHECK: has_stack_calls: true
// CHECK: has_indirect_calls: true
// CHECK-LABEL: functions:
// CHECK: - name: waitThenWriteB
// CHECK-NEXT: execution_env:
// CHECK: require_programmatic_wait: true
// CHECK: - name: waitThenWriteA
// CHECK-NEXT: execution_env:
// CHECK: require_programmatic_wait: true

#pragma OPENCL EXTENSION __cl_clang_function_pointers : enable

void __attribute__((overloadable)) __spirv_ProgrammaticWaitINTEL();

void waitThenWriteA(global uint *out) {
  __spirv_ProgrammaticWaitINTEL();
  out[get_global_id(0)] = 1u;
}

void waitThenWriteB(global uint *out) {
  __spirv_ProgrammaticWaitINTEL();
  out[get_global_id(0)] = 2u;
}

kernel void consumerWaitThroughPointer(global uint *out, uint select) {
  void (*waitFn)(global uint *) = select ? waitThenWriteA : waitThenWriteB;
  waitFn(out);
}
