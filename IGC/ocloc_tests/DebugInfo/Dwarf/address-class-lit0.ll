;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================


; The address class prefix (DW_OP_constu N, DW_OP_swap, DW_OP_xderef) must be
; removed from DIExpressions before DWARF emission. Its DW_OP_constu 0 can also
; appear as DW_OP_lit0, because LLVM folds it when it salvages debug info.

; UNSUPPORTED: sys32
; REQUIRES: regkeys, oneapi-readelf, dg2-supported, llvm-16-plus

; RUN: llvm-as %OPAQUE_PTR_FLAG% %s -o %t
; RUN: ocloc compile -llvm_input -file %t -device dg2 -options "-g -cl-opt-disable -igc_opts 'EnableOpaquePointersBackend=1, ElfDumpEnable=1, DumpUseShorterName=0, DebugDumpNamePrefix=%t_'"
; RUN: oneapi-readelf --debug-dump=info,loc %t_OCL_simd32_foo.elf | FileCheck %s

; CHECK: DW_AT_name {{.*}}: p_lit0
; CHECK: DW_AT_location {{.*}}: {{.*}} (location list)
; CHECK: DW_AT_name {{.*}}: p_constu
; CHECK: DW_AT_location {{.*}}: {{.*}} (location list)

; CHECK: Contents of the .debug_loc section:
; CHECK-NOT: DW_OP_xderef
; CHECK: ({{.*}}DW_OP_INTEL_regval_bits: 64; DW_OP_stack_value)
; CHECK-NOT: DW_OP_xderef
; CHECK: ({{.*}}DW_OP_INTEL_regval_bits: 64; DW_OP_stack_value)
; CHECK-NOT: DW_OP_xderef

define spir_kernel void @foo(i64 %a, i64 %b, ptr addrspace(1) %out) !dbg !4 {
  call void @llvm.dbg.value(metadata i64 %a, metadata !8, metadata !DIExpression(DW_OP_lit0, DW_OP_swap, DW_OP_xderef)), !dbg !10
  call void @llvm.dbg.value(metadata i64 %b, metadata !9, metadata !DIExpression(DW_OP_constu, 1, DW_OP_swap, DW_OP_xderef)), !dbg !10
  %s = add i64 %a, %b, !dbg !10
  store volatile i64 %s, ptr addrspace(1) %out, align 8, !dbg !10
  ret void, !dbg !10
}

declare void @llvm.dbg.value(metadata, metadata, metadata)

!llvm.module.flags = !{!0}
!llvm.dbg.cu = !{!1}

!0 = !{i32 2, !"Debug Info Version", i32 3}
!1 = distinct !DICompileUnit(language: DW_LANG_OpenCL, file: !2, emissionKind: FullDebug)
!2 = !DIFile(filename: "a.cl", directory: "/")
!3 = !DISubroutineType(types: !{})
!4 = distinct !DISubprogram(name: "foo", file: !2, type: !3, spFlags: DISPFlagDefinition, unit: !1)
!5 = !DIBasicType(name: "int", size: 32, encoding: DW_ATE_signed)
!6 = !DIDerivedType(tag: DW_TAG_pointer_type, baseType: !5, size: 64)
!8 = !DILocalVariable(name: "p_lit0", scope: !4, type: !6)
!9 = !DILocalVariable(name: "p_constu", scope: !4, type: !6)
!10 = !DILocation(line: 1, scope: !4)
