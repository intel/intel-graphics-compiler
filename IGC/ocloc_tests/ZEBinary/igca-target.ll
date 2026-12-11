;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; UNSUPPORTED: system-windows
; REQUIRES: regkeys, bmg-supported
; RUN: split-file %s %t.dir

; No TargetArchitecture metadata
; RUN: llvm-as %t.dir/no_arch.ll -o %t.no_arch.bc
; RUN: ocloc compile -llvm_input -file %t.no_arch.bc -device bmg -output_no_suffix -output %t_no_arch_out \
; RUN:   -options "-igc_opts 'ShaderDumpEnable=1,DumpToCustomDir=%t_no_arch_dump'"
; RUN: FileCheck %s --input-file %t_no_arch_dump/*.zeinfo --check-prefix=UNKNOWN --implicit-check-not=igca_target

; All specifiers
; RUN: llvm-as %t.dir/compute_render_exact.ll -o %t.compute_render_exact.bc
; RUN: ocloc compile -llvm_input -file %t.compute_render_exact.bc -device bmg -output_no_suffix -output %t_compute_render_exact_out \
; RUN:   -options "-igc_opts 'ShaderDumpEnable=1,DumpToCustomDir=%t_compute_render_exact_dump'"
; RUN: FileCheck %s --input-file %t_compute_render_exact_dump/*.zeinfo --check-prefix=COMPUTE-RENDER-EXACT

; Core level, no specifiers
; RUN: llvm-as %t.dir/core.ll -o %t.core.bc
; RUN: ocloc compile -llvm_input -file %t.core.bc -device bmg -output_no_suffix -output %t_core_out \
; RUN:   -options "-igc_opts 'ShaderDumpEnable=1,DumpToCustomDir=%t_core_dump'"
; RUN: FileCheck %s --input-file %t_core_dump/*.zeinfo --check-prefix=CORE

; Two different targets (e.g. from linked modules)
; RUN: llvm-as %t.dir/conflict.ll -o %t.conflict.bc
; RUN: ocloc compile -llvm_input -file %t.conflict.bc -device bmg -output_no_suffix -output %t_conflict_out \
; RUN:   -options "-igc_opts 'ShaderDumpEnable=1,DumpToCustomDir=%t_conflict_dump'"
; RUN: FileCheck %s --input-file %t_conflict_dump/*.zeinfo --check-prefix=UNKNOWN --implicit-check-not=igca_target

; Linked with a module with the same target
; RUN: llvm-as %t.dir/lib_same.ll -o %t.lib_same.bc
; RUN: ocloc link -file %t.compute_render_exact.bc -file %t.lib_same.bc -out %t.link_same.bc
; RUN: ocloc compile -llvm_input -file %t.link_same.bc -device bmg -output_no_suffix -output %t_link_same_out \
; RUN:   -options "-igc_opts 'ShaderDumpEnable=1,DumpToCustomDir=%t_link_same_dump'"
; RUN: FileCheck %s --input-file %t_link_same_dump/*.zeinfo --check-prefix=COMPUTE-RENDER-EXACT

; Linked with a module without a target
; RUN: llvm-as %t.dir/lib_no_arch.ll -o %t.lib_no_arch.bc
; RUN: ocloc link -file %t.compute_render_exact.bc -file %t.lib_no_arch.bc -out %t.link_no_arch.bc
; RUN: ocloc compile -llvm_input -file %t.link_no_arch.bc -device bmg -output_no_suffix -output %t_link_no_arch_out \
; RUN:   -options "-igc_opts 'ShaderDumpEnable=1,DumpToCustomDir=%t_link_no_arch_dump'"
; RUN: FileCheck %s --input-file %t_link_no_arch_dump/*.zeinfo --check-prefix=UNKNOWN --implicit-check-not=igca_target

; COMPUTE-RENDER-EXACT: igca_target: 20cra{{$}}
; CORE:                 igca_target: '10'{{$}}
; UNKNOWN:              version:

;--- no_arch.ll
define spir_kernel void @test() {
  ret void
}

;--- compute_render_exact.ll
define spir_kernel void @test() {
  ret void
}

!spirv.NonSemantic.IGCA.TargetArchitecture = !{!0}
!0 = !{i32 1, i32 0, i32 20, i32 7}

;--- core.ll
define spir_kernel void @test() {
  ret void
}

!spirv.NonSemantic.IGCA.TargetArchitecture = !{!0}
!0 = !{i32 1, i32 0, i32 10, i32 0}

;--- conflict.ll
define spir_kernel void @test() {
  ret void
}

!spirv.NonSemantic.IGCA.TargetArchitecture = !{!0, !1}
!0 = !{i32 1, i32 0, i32 60, i32 4}
!1 = !{i32 1, i32 0, i32 15, i32 3}

;--- lib_same.ll
define spir_func void @helper() {
  ret void
}

!spirv.NonSemantic.IGCA.TargetArchitecture = !{!0}
!0 = !{i32 1, i32 0, i32 20, i32 7}

;--- lib_no_arch.ll
define spir_func void @helper() {
  ret void
}
