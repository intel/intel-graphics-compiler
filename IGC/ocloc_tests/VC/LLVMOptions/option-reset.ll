;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
;
; REQUIRES: regkeys, pvc-supported

; Process-global LLVM options from -llvm-options apply only to their own
; compile: a following compile in the same process runs without them.

; RUN: llvm-as %OPAQUE_PTR_FLAG% %s -o %t.bc
; RUN: echo '-device pvc -llvm_input -options "-vc-codegen -igc_opts EnableOpaquePointersBackend=1" -internal_options "-llvm-options -print-after=GenXCisaBuilderPass" -file %t.bc' > %t.opt
; RUN: echo '-device pvc -llvm_input -options "-vc-codegen -igc_opts EnableOpaquePointersBackend=1" -file %t.bc' > %t.plain

; With the option, then without: only the first compile prints.
; RUN: cat %t.opt %t.plain > %t.reset.batch
; RUN: ocloc multi %t.reset.batch 2>&1 | grep -c "IR Dump After GenX CISA construction pass" | FileCheck %s --check-prefix=ONE

; Both with the option: both print.
; RUN: cat %t.opt %t.opt > %t.both.batch
; RUN: ocloc multi %t.both.batch 2>&1 | grep -c "IR Dump After GenX CISA construction pass" | FileCheck %s --check-prefix=TWO

; ONE: {{^}}1{{$}}
; TWO: {{^}}2{{$}}

define dllexport spir_kernel void @kernel(ptr addrspace(1) "VCArgumentIOKind"="0" %p) #0 {
  %a = load <8 x float>, ptr addrspace(1) %p
  %r = fadd <8 x float> %a, %a
  store <8 x float> %r, ptr addrspace(1) %p
  ret void
}

attributes #0 = { nounwind "VCFunction" "VCNamedBarrierCount"="0" "VCSLMSize"="0" }

!spirv.Source = !{!0}
!opencl.spir.version = !{!1}
!opencl.ocl.version = !{!2}
!opencl.used.extensions = !{!3}
!opencl.used.optional.core.features = !{!3}
!spirv.Generator = !{!4}

!0 = !{i32 0, i32 100000}
!1 = !{i32 1, i32 2}
!2 = !{i32 1, i32 0}
!3 = !{}
!4 = !{i16 6, i16 14}
