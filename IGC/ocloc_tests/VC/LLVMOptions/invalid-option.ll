;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
;
; REQUIRES: regkeys, pvc-supported

; An invalid -llvm-options value fails the build instead of terminating the
; process.

; RUN: llvm-as %OPAQUE_PTR_FLAG% %s -o %t.bc
; RUN: not ocloc -device pvc -llvm_input -options "-vc-codegen -igc_opts 'EnableOpaquePointersBackend=1'" -internal_options "-llvm-options '-no-such-option'" -output_no_suffix -file %t.bc 2>&1 | FileCheck %s

; CHECK: invalid internal option: vc-codegen: Unknown command line argument '-no-such-option'
; CHECK: Build failed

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
