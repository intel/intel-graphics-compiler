;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; UNSUPPORTED: release
; REQUIRES: regkeys, llvm-16-plus, dg2-supported
; RUN: llvm-as %OPAQUE_PTR_FLAG% %s -o %t.bc
; RUN: ocloc compile -llvm_input -file %t.bc -device dg2 -output_no_suffix -output %t.bin -options "-igc_opts 'EnableOCLNewPassManager=1,EnableOpaquePointersBackend=1,ShaderPassDisable=igc-spv-predicatedio-resolution:1;igc-spv-subgroup-bitcast-shuffle-resolution'" > %t.log 2>&1
; RUN: ocloc compile -llvm_input -file %t.bc -device dg2 -output_no_suffix -output %t.bin -options "-igc_opts 'EnableOCLNewPassManager=1,EnableOpaquePointersBackend=1,ShaderPassDisable=SpvPredicatedIOResolution:1;igc-spv-subgroup-bitcast-shuffle-resolution'" >> %t.log 2>&1
; RUN: FileCheck %s < %t.log

; Both spellings must skip the same occurrence, at the same position. The
; following pass must also keep its number regardless of which spelling matched.
; CHECK:      [[#PASS:]] igc-spv-predicatedio-resolution 1 SpecificPassOccurrence
; CHECK-NEXT: [[#FOLLOWING:]] igc-spv-subgroup-bitcast-shuffle-resolution 1 PassName
; CHECK:      [[#PASS]] SpvPredicatedIOResolution 1 SpecificPassOccurrence
; CHECK-NEXT: [[#FOLLOWING]] igc-spv-subgroup-bitcast-shuffle-resolution 1 PassName

target triple = "spir64-unknown-unknown"

define spir_kernel void @test() {
  ret void
}
