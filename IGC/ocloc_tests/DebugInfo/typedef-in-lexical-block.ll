;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; A local typedef can be scoped to a DILexicalBlock (a "using" inside an if-block). The typedef DIE
; must be a child of that block's DW_TAG_lexical_block DIE:
; - ref_t is scoped to the inner block and used by variable "a" of the inner block.
; - other_t is scoped to a block without instructions, so there is no DIE for that block. It is
;   used by variable "b" of the outer block and is emitted in the closest enclosing block with a DIE.

; UNSUPPORTED: sys32
; REQUIRES: dg2-supported, llvm-16-plus, regkeys, oneapi-readelf

; RUN: llvm-as %OPAQUE_PTR_FLAG% %s -o %t
; RUN: ocloc compile -llvm_input -file %t -device dg2 -options "-g -cl-opt-disable -igc_opts 'EnableOpaquePointersBackend=1, ElfDumpEnable=1, DumpUseShorterName=0, DebugDumpNamePrefix=%t_'"
; RUN: oneapi-readelf --debug-dump=info %t_OCL_simd32_typedef_in_lexical_block.elf | FileCheck %s

; CHECK:      DW_AT_name{{.*}}: typedef_in_lexical_block
; CHECK:      <2>{{.*}}DW_TAG_lexical_block
; CHECK:      <3><[[OTHER_T:[0-9a-f]+]]>{{.*}}DW_TAG_typedef
; CHECK:      DW_AT_name{{.*}}: other_t
; CHECK:      <3>{{.*}}DW_TAG_variable
; CHECK-NEXT: DW_AT_name{{.*}}: b
; CHECK:      DW_AT_type{{.*}}: <0x[[OTHER_T]]>
; CHECK:      <3>{{.*}}DW_TAG_lexical_block
; CHECK:      <4><[[REF_T:[0-9a-f]+]]>{{.*}}DW_TAG_typedef
; CHECK:      DW_AT_name{{.*}}: ref_t
; CHECK:      <4>{{.*}}DW_TAG_variable
; CHECK-NEXT: DW_AT_name{{.*}}: a
; CHECK:      DW_AT_type{{.*}}: <0x[[REF_T]]>

target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024"
target triple = "spir64-unknown-unknown"

define spir_kernel void @typedef_in_lexical_block(ptr addrspace(1) %out, i32 %n) !dbg !10 {
entry:
  %a = alloca i64, align 8
  %b = alloca i32, align 4
  %cmp = icmp sgt i32 %n, 0, !dbg !20
  br i1 %cmp, label %then, label %exit, !dbg !20

then:
  call void @llvm.dbg.declare(metadata ptr %a, metadata !16, metadata !DIExpression()), !dbg !21
  store i64 1, ptr %a, align 8, !dbg !21
  %va = load i64, ptr %a, align 8, !dbg !21
  store volatile i64 %va, ptr addrspace(1) %out, align 8, !dbg !21
  call void @llvm.dbg.declare(metadata ptr %b, metadata !18, metadata !DIExpression()), !dbg !22
  store i32 2, ptr %b, align 4, !dbg !22
  %vb = load i32, ptr %b, align 4, !dbg !22
  %ext = sext i32 %vb to i64, !dbg !22
  %out1 = getelementptr inbounds i64, ptr addrspace(1) %out, i64 1, !dbg !22
  store volatile i64 %ext, ptr addrspace(1) %out1, align 8, !dbg !22
  br label %exit, !dbg !22

exit:
  ret void, !dbg !23
}

declare void @llvm.dbg.declare(metadata, metadata, metadata)

!llvm.module.flags = !{!0}
!llvm.dbg.cu = !{!1}

!0 = !{i32 2, !"Debug Info Version", i32 3}
!1 = distinct !DICompileUnit(language: DW_LANG_C_plus_plus_14, file: !2, producer: "test", isOptimized: false, emissionKind: FullDebug, enums: !3)
!2 = !DIFile(filename: "test.cpp", directory: "/tmp")
!3 = !{}
!5 = distinct !DISubroutineType(types: !3)
!10 = distinct !DISubprogram(name: "typedef_in_lexical_block", scope: null, file: !2, line: 1, type: !5, scopeLine: 1, flags: DIFlagPrototyped, spFlags: DISPFlagDefinition, unit: !1, retainedNodes: !11)
!11 = !{!16, !18}
!12 = distinct !DILexicalBlock(scope: !10, file: !2, line: 3, column: 3)
!13 = distinct !DILexicalBlock(scope: !12, file: !2, line: 3, column: 15)
!14 = distinct !DILexicalBlock(scope: !12, file: !2, line: 7, column: 5)
!15 = !DIDerivedType(tag: DW_TAG_typedef, name: "ref_t", scope: !13, file: !2, line: 4, baseType: !19)
!16 = !DILocalVariable(name: "a", scope: !13, file: !2, line: 5, type: !15)
!17 = !DIDerivedType(tag: DW_TAG_typedef, name: "other_t", scope: !14, file: !2, line: 8, baseType: !24)
!18 = !DILocalVariable(name: "b", scope: !12, file: !2, line: 9, type: !17)
!19 = !DIBasicType(name: "unsigned long long", size: 64, encoding: DW_ATE_unsigned)
!20 = !DILocation(line: 3, column: 7, scope: !12)
!21 = !DILocation(line: 5, column: 7, scope: !13)
!22 = !DILocation(line: 9, column: 7, scope: !12)
!23 = !DILocation(line: 11, column: 1, scope: !10)
!24 = !DIBasicType(name: "int", size: 32, encoding: DW_ATE_signed)
