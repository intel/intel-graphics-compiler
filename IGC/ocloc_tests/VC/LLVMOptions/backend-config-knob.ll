;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
;
; REQUIRES: regkeys, pvc-supported

; A backend knob passed through -llvm-options reaches the pass via the
; per-compile GenXBackendConfig, with the same meaning the LLVM command-line
; parser gives it.

; RUN: llvm-as %OPAQUE_PTR_FLAG% %s -o %t.bc

; Default: the fmul+fadd pair is matched into mad.
; RUN: ocloc -device pvc -llvm_input -options "-vc-codegen -igc_opts 'EnableOpaquePointersBackend=1, ShaderDumpEnable=1, DumpToCustomDir=%t.default'" -output_no_suffix -file %t.bc
; RUN: cat %t.default/*.visaasm | FileCheck %s --check-prefix=MAD

; The knob disables the mad matcher.
; RUN: ocloc -device pvc -llvm_input -options "-vc-codegen -igc_opts 'EnableOpaquePointersBackend=1, ShaderDumpEnable=1, DumpToCustomDir=%t.knob'" -internal_options "-llvm-options '-enable-mad=false'" -output_no_suffix -file %t.bc
; RUN: cat %t.knob/*.visaasm | FileCheck %s --check-prefix=NOMAD

; The knob given in a response file.
; RUN: echo "-enable-mad=false" > %t.rsp
; RUN: ocloc -device pvc -llvm_input -options "-vc-codegen -igc_opts 'EnableOpaquePointersBackend=1, ShaderDumpEnable=1, DumpToCustomDir=%t.rsp.d'" -internal_options "-llvm-options '@%t.rsp'" -output_no_suffix -file %t.bc
; RUN: cat %t.rsp.d/*.visaasm | FileCheck %s --check-prefix=NOMAD

; Here "-enable-mad=false" is the value of -filter-print-funcs, not a knob.
; RUN: ocloc -device pvc -llvm_input -options "-vc-codegen -igc_opts 'EnableOpaquePointersBackend=1, ShaderDumpEnable=1, DumpToCustomDir=%t.value'" -internal_options "-llvm-options '-filter-print-funcs -enable-mad=false'" -output_no_suffix -file %t.bc
; RUN: cat %t.value/*.visaasm | FileCheck %s --check-prefix=MAD

; MAD: mad (M1, 8)
; NOMAD-NOT: mad (
; NOMAD: mul (M1, 8)
; NOMAD-NOT: mad (

define dllexport spir_kernel void @kernel(ptr addrspace(1) "VCArgumentIOKind"="0" %pa, ptr addrspace(1) "VCArgumentIOKind"="0" %pb, ptr addrspace(1) "VCArgumentIOKind"="0" %pc) #0 {
  %a = load <8 x float>, ptr addrspace(1) %pa
  %b = load <8 x float>, ptr addrspace(1) %pb
  %c = load <8 x float>, ptr addrspace(1) %pc
  %m = fmul <8 x float> %a, %b
  %r = fadd <8 x float> %m, %c
  store <8 x float> %r, ptr addrspace(1) %pa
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
