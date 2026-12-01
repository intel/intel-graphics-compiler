;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; LLVM 23 represents <2 x double> zeroinitializer as a ConstantFP splat. A 16-byte COMPLEX*16 must get a
; 16-byte DW_OP_implicit_value, not a single 8-byte element, which gdb reports as an error value.

; UNSUPPORTED: sys32

; REQUIRES: regkeys, oneapi-readelf, dg2-supported, llvm-23-plus

; RUN: llvm-as %OPAQUE_PTR_FLAG% %s -o %t
; RUN: ocloc compile -llvm_input -file %t -device dg2 -options "-g -igc_opts 'EnableOpaquePointersBackend=1, ElfDumpEnable=1, DumpUseShorterName=0, DebugDumpNamePrefix=%t_'"
; RUN: oneapi-readelf --debug-dump %t_OCL_simd32_foo.elf | FileCheck %s

; CHECK: DW_OP_implicit_value 16 byte block: 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0

define spir_kernel void @foo(ptr addrspace(1) %in, ptr addrspace(1) %out) #0 !dbg !5 {
entry:
  call void @llvm.dbg.value(metadata <2 x double> zeroinitializer, metadata !9, metadata !DIExpression()), !dbg !14
  %a = load i64, ptr addrspace(1) %in, align 8, !dbg !15
  %b = mul i64 %a, %a, !dbg !15
  store i64 %b, ptr addrspace(1) %out, align 8, !dbg !15
  call void @llvm.dbg.value(metadata <2 x double> undef, metadata !9, metadata !DIExpression()), !dbg !14
  ret void
}

declare void @llvm.dbg.value(metadata, metadata, metadata) #1

attributes #1 = { nounwind readnone }

!llvm.module.flags = !{!0, !1}
!llvm.dbg.cu = !{!2}

!0 = !{i32 2, !"Debug Info Version", i32 3}
!1 = !{i32 2, !"Dwarf Version", i32 4}
!2 = distinct !DICompileUnit(language: DW_LANG_Fortran90, file: !3, producer: "Fortran Compiler", isOptimized: false, runtimeVersion: 0, emissionKind: FullDebug, enums: !4, globals: !4)
!3 = !DIFile(filename: "complex_test.f90", directory: "/tmp")
!4 = !{}
!5 = distinct !DISubprogram(name: "foo", scope: !3, file: !3, line: 1, type: !6, isLocal: false, isDefinition: true, scopeLine: 1, isOptimized: false, unit: !2, retainedNodes: !8)
!6 = !DISubroutineType(types: !7)
!7 = !{null}
!8 = !{!9}
!9 = !DILocalVariable(name: "counter", scope: !13, file: !3, line: 3, type: !12)
!12 = !DIBasicType(name: "COMPLEX*16", size: 128, encoding: DW_ATE_complex_float)
!13 = distinct !DILexicalBlock(scope: !5, file: !3, line: 2, column: 1)
!14 = !DILocation(line: 3, column: 3, scope: !13)
!15 = !DILocation(line: 4, column: 4, scope: !13)
