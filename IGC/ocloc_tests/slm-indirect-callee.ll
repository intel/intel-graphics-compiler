;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; An indirect callee reads an SLM global at the offset the calling kernel gave it, not at 0.
; Two selectable callees keep the call indirect; @Padding puts @Shared at a nonzero offset.
; See also Compiler/tests/InlineLocalsResolution/indirect-callee.ll.

; REQUIRES: llvm-spirv, regkeys, bmg-supported, llvm-16-plus
; RUN: llvm-as %OPAQUE_PTR_FLAG% %s -o %t.bc
; RUN: llvm-spirv %OPAQUE_PTR_FLAG% %t.bc --spirv-ext=+SPV_INTEL_function_pointers -o %t.spv
; RUN: ocloc compile -spirv_input -file %t.spv -device bmg \
; RUN:   -options "-igc_opts 'EnableOpaquePointersBackend=1,DumpVISAASMToConsole=1'" | FileCheck %s

target triple = "spir64-unknown-unknown"

@Padding = internal addrspace(3) global i32 undef, align 4
@Shared = internal addrspace(3) global i32 undef, align 4

define spir_func i32 @read_padding() #0 {
  %v = load i32, ptr addrspace(3) @Padding, align 4
  ret i32 %v
}

define spir_func i32 @read_shared() #0 {
  %v = load i32, ptr addrspace(3) @Shared, align 4
  ret i32 %v
}
; CHECK-LABEL: .function "read_shared_0"
; CHECK:         mov (M1_NM, 1) [[ADDR:[A-Za-z0-9_]+]](0,0)<1> 0x4:ud
; CHECK-NEXT:    lsc_load.slm (M1_NM, 1) {{.*}} flat{{\[}}[[ADDR]]{{\]}}:a32

define spir_kernel void @slm_indirect(ptr addrspace(1) %out, i32 %sel) {
  store i32 0, ptr addrspace(3) @Padding, align 4
  store i32 7, ptr addrspace(3) @Shared, align 4
  %use_padding = icmp eq i32 %sel, 0
  %callee = select i1 %use_padding, ptr @read_padding, ptr @read_shared
  %v = call spir_func i32 %callee()
  store i32 %v, ptr addrspace(1) %out, align 4
  ret void
}
; CHECK-LABEL: .kernel "slm_indirect"
; CHECK:         mov (M1_NM, 1) [[KADDR:[A-Za-z0-9_]+]](0,0)<1> 0x4:ud
; CHECK:         lsc_store.slm (M1_NM, 1) flat{{\[}}[[KADDR]]{{\]}}:a32

attributes #0 = { noinline "referenced-indirectly" }
