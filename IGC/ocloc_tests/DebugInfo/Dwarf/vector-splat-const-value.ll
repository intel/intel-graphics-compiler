;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; LLVM 23 represents <2 x double> zeroinitializer as a ConstantFP splat. A 16-byte COMPLEX*16 with a single
; location must get a 16-byte DW_AT_const_value, not a single 8-byte element.

; UNSUPPORTED: sys32

; REQUIRES: regkeys, oneapi-readelf, dg2-supported, llvm-23-plus

; RUN: llvm-as %OPAQUE_PTR_FLAG% %s -o %t
; RUN: ocloc compile -llvm_input -file %t -device dg2 -options "-g -igc_opts 'EnableOpaquePointersBackend=1, ElfDumpEnable=1, DumpUseShorterName=0, DebugDumpNamePrefix=%t_'"
; RUN: oneapi-readelf --debug-dump=info %t_OCL_simd32_foo.elf | FileCheck %s

; CHECK: DW_AT_name{{.*}}counter
; CHECK: DW_AT_const_value : 16 byte block: 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0

define spir_kernel void @foo(ptr addrspace(1) %in, ptr addrspace(1) %out) !dbg !3 {
entry:
  call void @llvm.dbg.value(metadata <2 x double> zeroinitializer, metadata !5, metadata !DIExpression()), !dbg !7
  %a = load i64, ptr addrspace(1) %in, align 8, !dbg !7
  %b = mul i64 %a, %a, !dbg !7
  store i64 %b, ptr addrspace(1) %out, align 8, !dbg !7
  ret void
}

declare void @llvm.dbg.value(metadata, metadata, metadata)

!llvm.module.flags = !{!0}
!llvm.dbg.cu = !{!1}

!0 = !{i32 2, !"Debug Info Version", i32 3}
!1 = distinct !DICompileUnit(language: DW_LANG_Fortran90, file: !2, emissionKind: FullDebug)
!2 = !DIFile(filename: "t.f90", directory: "")
!3 = distinct !DISubprogram(name: "foo", scope: !2, file: !2, line: 1, type: !4, spFlags: DISPFlagDefinition, unit: !1)
!4 = !DISubroutineType(types: !{})
!5 = !DILocalVariable(name: "counter", scope: !3, file: !2, line: 3, type: !6)
!6 = !DIBasicType(name: "COMPLEX*16", size: 128, encoding: DW_ATE_complex_float)
!7 = !DILocation(line: 3, scope: !3)
