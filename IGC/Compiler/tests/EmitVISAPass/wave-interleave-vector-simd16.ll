;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
; REQUIRES: regkeys

; Check VISAASM code: vector WaveInterleave shapes supported in SIMD16
; RUN: igc_opt %s --opaque-pointers -igc-emit-visa -platformCri -simd-mode 16 -regkey DumpVISAASMToConsole | FileCheck %s --check-prefix=VISAASM

; Check ASM code of the 8 element, step 4 shape
; RUN: igc_opt %s --opaque-pointers -igc-emit-visa -platformCri -simd-mode 16 -regkey DumpASMToConsole > %t.asm
; RUN: FileCheck %s --check-prefix=ASM < %t.asm
; RUN: FileCheck %s --check-prefix=ASM-REALIGN < %t.asm

; Vector WaveInterleave (op 9, helper lane mode 0) of N floats in SIMD16 on
; CRI, for every shape with N * step >= 32. Two adjacent 16 lane rows form one
; 32 lane fold row, so the fold starts at packet 16 (SIMD32 without layer 0).
; Pairs of fold rows are folded until packets are step wide, which leaves
; N * step / 32 fold rows. Element e is broadcast from fold row e >> L,
; packet bitrev_L(e), with L = log2(32 / step).
;
; Per layer the first fold is checked in full, the rest by their add.

; ASM of <8 x float>, step 4: the three fold adds (2 + 1) are native SIMD32
; float adds over two GRF aligned SIMD16 rows. The broadcast reads the last
; fold and the store reads the broadcast, so the groups are ordered by data
; dependence.
; ASM-LABEL: //.kernel test_shape_v8_s4
; ASM:       //.platform XE3P_CRI
; ASM-COUNT-3: add (32|M0) r{{[0-9]+}}.0<1>:f r{{[0-9]+}}.0<1;1,0>:f r{{[0-9]+}}.0<1;1,0>:f
; ASM-NOT:   add {{.*}}:f
; ASM-COUNT-8: mov (16|M0) r{{[0-9]+}}.0<1>:ud r{{[0-9]+}}.{{[0-9]+}}<0;4,1>:ud
; ASM-NOT:   add {{.*}}:f
; ASM:       store.ugm.d32x8
; ASM:       send.gtwy {{.*}}EOT
; ASM-LABEL: //.kernel test_shape_v8_s8

; The UD sels read their unaligned src0 natively, so no unpredicated raw mov
; copies a source to a GRF boundary first.
; ASM-REALIGN-LABEL: //.kernel test_shape_v8_s4
; ASM-REALIGN-NOT:   (W) mov ({{8|16}}|M0) r{{[0-9]+}}.0<1>:ud r{{[0-9]+}}.{{[1-9][0-9]*}}<1;1,0>:ud
; ASM-REALIGN:       send.gtwy {{.*}}EOT

; 4 elements, step 8: elements x step = 32
; VISAASM-LABEL: .kernel "test_shape_v4_s8"
; VISAASM-DAG:   .decl [[SRC:v]] v_type=G type=f num_elts=64
; VISAASM-DAG:   .decl [[WORK:interleaveSrc]] v_type=G type=f num_elts=64
; VISAASM-DAG:   .decl [[WORKUD:[A-Za-z0-9_]+]] v_type=G type=ud num_elts=64 align=wordx32 alias=<[[WORK]], 0>
; VISAASM-DAG:   .decl [[DSTUD:[A-Za-z0-9_]+]] v_type=G type=ud num_elts=64 align=wordx32 alias=<r, 0>
; VISAASM:       cmp.eq (M1, 16) [[EM:P[0-9]+]]
; VISAASM-NEXT:  ([[EM]]) sel (M1_NM, 16) [[WORK]](0,0)<1> [[SRC]](0,0)<1;1,0> 0x80000000:f
; VISAASM-COUNT-2: ([[EM]]) sel (M1_NM, 16) [[WORK]]
; VISAASM-NEXT:  ([[EM]]) sel (M1_NM, 16) [[WORK]](3,0)<1> [[SRC]](3,0)<1;1,0> 0x80000000:f
; packet 16 -> 8: 2 rows of 32 lanes -> 1
; VISAASM:       setp (M1_NM, 16) [[PK:P[0-9]+]] 0xff:ud
; VISAASM-NEXT:  ([[PK]]) sel (M1_NM, 16) {{even_temp[A-Za-z0-9_]*}}(0,0)<1> [[WORKUD]](0,8)<1;1,0> [[WORKUD]](2,0)<1;1,0>
; VISAASM-NEXT:  ([[PK]]) sel (M1_NM, 16) {{even_temp[A-Za-z0-9_]*}}(1,0)<1> [[WORKUD]](1,8)<1;1,0> [[WORKUD]](3,0)<1;1,0>
; VISAASM-NEXT:  (![[PK]]) sel (M1_NM, 16) [[WORKUD]](0,0)<1> [[WORKUD]](1,8)<1;1,0> [[WORKUD]](0,0)<1;1,0>
; VISAASM-NEXT:  (![[PK]]) sel (M1_NM, 16) [[WORKUD]](1,0)<1> [[WORKUD]](2,8)<1;1,0> [[WORKUD]](1,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 32) [[WORK]](0,0)<1> [[WORK]](0,0)<1;1,0> {{even_temp[A-Za-z0-9_]*}}(0,0)<1;1,0>
; broadcast from 1 row(s) of 32 lanes
; VISAASM:       mov (M1, 16) [[DSTUD]](0,0)<1> [[WORKUD]](0,0)<0;8,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](1,0)<1> [[WORKUD]](1,0)<0;8,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](2,0)<1> [[WORKUD]](0,8)<0;8,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](3,0)<1> [[WORKUD]](1,8)<0;8,1>
; VISAASM-NEXT:  lsc_store.ugm (M1, 16)  flat[{{.*}}]:a64  r:d32x4

; 8 elements, step 4: elements x step = 32
; VISAASM-LABEL: .kernel "test_shape_v8_s4"
; VISAASM-DAG:   .decl [[SRC:v]] v_type=G type=f num_elts=128
; VISAASM-DAG:   .decl [[WORK:interleaveSrc]] v_type=G type=f num_elts=128
; VISAASM-DAG:   .decl [[WORKUD:[A-Za-z0-9_]+]] v_type=G type=ud num_elts=128 align=wordx32 alias=<[[WORK]], 0>
; VISAASM-DAG:   .decl [[DSTUD:[A-Za-z0-9_]+]] v_type=G type=ud num_elts=128 align=wordx32 alias=<r, 0>
; VISAASM:       cmp.eq (M1, 16) [[EM:P[0-9]+]]
; VISAASM-NEXT:  ([[EM]]) sel (M1_NM, 16) [[WORK]](0,0)<1> [[SRC]](0,0)<1;1,0> 0x80000000:f
; VISAASM-COUNT-6: ([[EM]]) sel (M1_NM, 16) [[WORK]]
; VISAASM-NEXT:  ([[EM]]) sel (M1_NM, 16) [[WORK]](7,0)<1> [[SRC]](7,0)<1;1,0> 0x80000000:f
; packet 16 -> 8: 4 rows of 32 lanes -> 2
; VISAASM:       setp (M1_NM, 16) [[PK:P[0-9]+]] 0xff:ud
; VISAASM-NEXT:  ([[PK]]) sel (M1_NM, 16) {{even_temp[A-Za-z0-9_]*}}(0,0)<1> [[WORKUD]](0,8)<1;1,0> [[WORKUD]](2,0)<1;1,0>
; VISAASM-NEXT:  ([[PK]]) sel (M1_NM, 16) {{even_temp[A-Za-z0-9_]*}}(1,0)<1> [[WORKUD]](1,8)<1;1,0> [[WORKUD]](3,0)<1;1,0>
; VISAASM-NEXT:  (![[PK]]) sel (M1_NM, 16) [[WORKUD]](0,0)<1> [[WORKUD]](1,8)<1;1,0> [[WORKUD]](0,0)<1;1,0>
; VISAASM-NEXT:  (![[PK]]) sel (M1_NM, 16) [[WORKUD]](1,0)<1> [[WORKUD]](2,8)<1;1,0> [[WORKUD]](1,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 32) [[WORK]](0,0)<1> [[WORK]](0,0)<1;1,0> {{even_temp[A-Za-z0-9_]*}}(0,0)<1;1,0>
; VISAASM:       add (M1_NM, 32) [[WORK]](2,0)<1> [[WORK]](4,0)<1;1,0> {{even_temp[A-Za-z0-9_]*}}(0,0)<1;1,0>
; packet 8 -> 4: 2 rows of 32 lanes -> 1
; VISAASM:       setp (M1_NM, 16) [[PK:P[0-9]+]] 0xf0f:ud
; VISAASM-NEXT:  ([[PK]]) sel (M1_NM, 16) [[WORKUD]](4,0)<1> [[WORKUD]](0,4)<1;1,0> [[WORKUD]](2,0)<1;1,0>
; VISAASM-NEXT:  ([[PK]]) sel (M1_NM, 16) [[WORKUD]](5,0)<1> [[WORKUD]](1,4)<1;1,0> [[WORKUD]](3,0)<1;1,0>
; VISAASM-NEXT:  (![[PK]]) sel (M1_NM, 16) [[WORKUD]](0,0)<1> [[WORKUD]](1,12)<1;1,0> [[WORKUD]](0,0)<1;1,0>
; VISAASM-NEXT:  (![[PK]]) sel (M1_NM, 16) [[WORKUD]](1,0)<1> [[WORKUD]](2,12)<1;1,0> [[WORKUD]](1,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 32) [[WORK]](0,0)<1> [[WORK]](0,0)<1;1,0> [[WORK]](4,0)<1;1,0>
; broadcast from 1 row(s) of 32 lanes
; VISAASM:       mov (M1, 16) [[DSTUD]](0,0)<1> [[WORKUD]](0,0)<0;4,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](1,0)<1> [[WORKUD]](1,0)<0;4,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](2,0)<1> [[WORKUD]](0,8)<0;4,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](3,0)<1> [[WORKUD]](1,8)<0;4,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](4,0)<1> [[WORKUD]](0,4)<0;4,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](5,0)<1> [[WORKUD]](1,4)<0;4,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](6,0)<1> [[WORKUD]](0,12)<0;4,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](7,0)<1> [[WORKUD]](1,12)<0;4,1>
; VISAASM-NEXT:  lsc_store.ugm (M1, 16)  flat[{{.*}}]:a64  r:d32x8

; 8 elements, step 8: elements x step = 64
; VISAASM-LABEL: .kernel "test_shape_v8_s8"
; VISAASM-DAG:   .decl [[SRC:v]] v_type=G type=f num_elts=128
; VISAASM-DAG:   .decl [[WORK:interleaveSrc]] v_type=G type=f num_elts=128
; VISAASM-DAG:   .decl [[WORKUD:[A-Za-z0-9_]+]] v_type=G type=ud num_elts=128 align=wordx32 alias=<[[WORK]], 0>
; VISAASM-DAG:   .decl [[DSTUD:[A-Za-z0-9_]+]] v_type=G type=ud num_elts=128 align=wordx32 alias=<r, 0>
; VISAASM:       cmp.eq (M1, 16) [[EM:P[0-9]+]]
; VISAASM-NEXT:  ([[EM]]) sel (M1_NM, 16) [[WORK]](0,0)<1> [[SRC]](0,0)<1;1,0> 0x80000000:f
; VISAASM-COUNT-6: ([[EM]]) sel (M1_NM, 16) [[WORK]]
; VISAASM-NEXT:  ([[EM]]) sel (M1_NM, 16) [[WORK]](7,0)<1> [[SRC]](7,0)<1;1,0> 0x80000000:f
; packet 16 -> 8: 4 rows of 32 lanes -> 2
; VISAASM:       setp (M1_NM, 16) [[PK:P[0-9]+]] 0xff:ud
; VISAASM-NEXT:  ([[PK]]) sel (M1_NM, 16) {{even_temp[A-Za-z0-9_]*}}(0,0)<1> [[WORKUD]](0,8)<1;1,0> [[WORKUD]](2,0)<1;1,0>
; VISAASM-NEXT:  ([[PK]]) sel (M1_NM, 16) {{even_temp[A-Za-z0-9_]*}}(1,0)<1> [[WORKUD]](1,8)<1;1,0> [[WORKUD]](3,0)<1;1,0>
; VISAASM-NEXT:  (![[PK]]) sel (M1_NM, 16) [[WORKUD]](0,0)<1> [[WORKUD]](1,8)<1;1,0> [[WORKUD]](0,0)<1;1,0>
; VISAASM-NEXT:  (![[PK]]) sel (M1_NM, 16) [[WORKUD]](1,0)<1> [[WORKUD]](2,8)<1;1,0> [[WORKUD]](1,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 32) [[WORK]](0,0)<1> [[WORK]](0,0)<1;1,0> {{even_temp[A-Za-z0-9_]*}}(0,0)<1;1,0>
; VISAASM:       add (M1_NM, 32) [[WORK]](2,0)<1> [[WORK]](4,0)<1;1,0> {{even_temp[A-Za-z0-9_]*}}(0,0)<1;1,0>
; broadcast from 2 row(s) of 32 lanes
; VISAASM:       mov (M1, 16) [[DSTUD]](0,0)<1> [[WORKUD]](0,0)<0;8,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](1,0)<1> [[WORKUD]](1,0)<0;8,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](2,0)<1> [[WORKUD]](0,8)<0;8,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](3,0)<1> [[WORKUD]](1,8)<0;8,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](4,0)<1> [[WORKUD]](2,0)<0;8,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](5,0)<1> [[WORKUD]](3,0)<0;8,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](6,0)<1> [[WORKUD]](2,8)<0;8,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](7,0)<1> [[WORKUD]](3,8)<0;8,1>
; VISAASM-NEXT:  lsc_store.ugm (M1, 16)  flat[{{.*}}]:a64  r:d32x8

; 16 elements, step 2: elements x step = 32
; VISAASM-LABEL: .kernel "test_shape_v16_s2"
; VISAASM-DAG:   .decl [[SRC:v]] v_type=G type=f num_elts=256
; VISAASM-DAG:   .decl [[WORK:interleaveSrc]] v_type=G type=f num_elts=256
; VISAASM-DAG:   .decl [[WORKUD:[A-Za-z0-9_]+]] v_type=G type=ud num_elts=256 align=wordx32 alias=<[[WORK]], 0>
; VISAASM-DAG:   .decl [[DSTUD:[A-Za-z0-9_]+]] v_type=G type=ud num_elts=256 align=wordx32 alias=<r, 0>
; VISAASM:       cmp.eq (M1, 16) [[EM:P[0-9]+]]
; VISAASM-NEXT:  ([[EM]]) sel (M1_NM, 16) [[WORK]](0,0)<1> [[SRC]](0,0)<1;1,0> 0x80000000:f
; VISAASM-COUNT-14: ([[EM]]) sel (M1_NM, 16) [[WORK]]
; VISAASM-NEXT:  ([[EM]]) sel (M1_NM, 16) [[WORK]](15,0)<1> [[SRC]](15,0)<1;1,0> 0x80000000:f
; packet 16 -> 8: 8 rows of 32 lanes -> 4
; VISAASM:       setp (M1_NM, 16) [[PK:P[0-9]+]] 0xff:ud
; VISAASM-NEXT:  ([[PK]]) sel (M1_NM, 16) {{even_temp[A-Za-z0-9_]*}}(0,0)<1> [[WORKUD]](0,8)<1;1,0> [[WORKUD]](2,0)<1;1,0>
; VISAASM-NEXT:  ([[PK]]) sel (M1_NM, 16) {{even_temp[A-Za-z0-9_]*}}(1,0)<1> [[WORKUD]](1,8)<1;1,0> [[WORKUD]](3,0)<1;1,0>
; VISAASM-NEXT:  (![[PK]]) sel (M1_NM, 16) [[WORKUD]](0,0)<1> [[WORKUD]](1,8)<1;1,0> [[WORKUD]](0,0)<1;1,0>
; VISAASM-NEXT:  (![[PK]]) sel (M1_NM, 16) [[WORKUD]](1,0)<1> [[WORKUD]](2,8)<1;1,0> [[WORKUD]](1,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 32) [[WORK]](0,0)<1> [[WORK]](0,0)<1;1,0> {{even_temp[A-Za-z0-9_]*}}(0,0)<1;1,0>
; VISAASM:       add (M1_NM, 32) [[WORK]](2,0)<1> [[WORK]](4,0)<1;1,0> {{even_temp[A-Za-z0-9_]*}}(0,0)<1;1,0>
; VISAASM:       add (M1_NM, 32) [[WORK]](4,0)<1> [[WORK]](8,0)<1;1,0> {{even_temp[A-Za-z0-9_]*}}(0,0)<1;1,0>
; VISAASM:       add (M1_NM, 32) [[WORK]](6,0)<1> [[WORK]](12,0)<1;1,0> {{even_temp[A-Za-z0-9_]*}}(0,0)<1;1,0>
; packet 8 -> 4: 4 rows of 32 lanes -> 2
; VISAASM:       setp (M1_NM, 16) [[PK:P[0-9]+]] 0xf0f:ud
; VISAASM-NEXT:  ([[PK]]) sel (M1_NM, 16) [[WORKUD]](8,0)<1> [[WORKUD]](0,4)<1;1,0> [[WORKUD]](2,0)<1;1,0>
; VISAASM-NEXT:  ([[PK]]) sel (M1_NM, 16) [[WORKUD]](9,0)<1> [[WORKUD]](1,4)<1;1,0> [[WORKUD]](3,0)<1;1,0>
; VISAASM-NEXT:  (![[PK]]) sel (M1_NM, 16) [[WORKUD]](0,0)<1> [[WORKUD]](1,12)<1;1,0> [[WORKUD]](0,0)<1;1,0>
; VISAASM-NEXT:  (![[PK]]) sel (M1_NM, 16) [[WORKUD]](1,0)<1> [[WORKUD]](2,12)<1;1,0> [[WORKUD]](1,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 32) [[WORK]](0,0)<1> [[WORK]](0,0)<1;1,0> [[WORK]](8,0)<1;1,0>
; VISAASM:       add (M1_NM, 32) [[WORK]](2,0)<1> [[WORK]](4,0)<1;1,0> [[WORK]](8,0)<1;1,0>
; packet 4 -> 2: 2 rows of 32 lanes -> 1
; VISAASM:       setp (M1_NM, 16) [[PK:P[0-9]+]] 0x3333:ud
; VISAASM-NEXT:  ([[PK]]) sel (M1_NM, 16) [[WORKUD]](4,0)<1> [[WORKUD]](0,2)<1;1,0> [[WORKUD]](2,0)<1;1,0>
; VISAASM-NEXT:  ([[PK]]) sel (M1_NM, 16) [[WORKUD]](5,0)<1> [[WORKUD]](1,2)<1;1,0> [[WORKUD]](3,0)<1;1,0>
; VISAASM-NEXT:  (![[PK]]) sel (M1_NM, 16) [[WORKUD]](0,0)<1> [[WORKUD]](1,14)<1;1,0> [[WORKUD]](0,0)<1;1,0>
; VISAASM-NEXT:  (![[PK]]) sel (M1_NM, 16) [[WORKUD]](1,0)<1> [[WORKUD]](2,14)<1;1,0> [[WORKUD]](1,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 32) [[WORK]](0,0)<1> [[WORK]](0,0)<1;1,0> [[WORK]](4,0)<1;1,0>
; broadcast from 1 row(s) of 32 lanes
; VISAASM:       mov (M1, 16) [[DSTUD]](0,0)<1> [[WORKUD]](0,0)<0;2,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](1,0)<1> [[WORKUD]](1,0)<0;2,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](2,0)<1> [[WORKUD]](0,8)<0;2,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](3,0)<1> [[WORKUD]](1,8)<0;2,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](4,0)<1> [[WORKUD]](0,4)<0;2,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](5,0)<1> [[WORKUD]](1,4)<0;2,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](6,0)<1> [[WORKUD]](0,12)<0;2,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](7,0)<1> [[WORKUD]](1,12)<0;2,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](8,0)<1> [[WORKUD]](0,2)<0;2,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](9,0)<1> [[WORKUD]](1,2)<0;2,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](10,0)<1> [[WORKUD]](0,10)<0;2,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](11,0)<1> [[WORKUD]](1,10)<0;2,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](12,0)<1> [[WORKUD]](0,6)<0;2,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](13,0)<1> [[WORKUD]](1,6)<0;2,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](14,0)<1> [[WORKUD]](0,14)<0;2,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](15,0)<1> [[WORKUD]](1,14)<0;2,1>
; VISAASM-NEXT:  lsc_store.ugm (M1, 16)  flat[{{.*}}]:a64  r:d32x8

; 16 elements, step 4: elements x step = 64
; VISAASM-LABEL: .kernel "test_shape_v16_s4"
; VISAASM-DAG:   .decl [[SRC:v]] v_type=G type=f num_elts=256
; VISAASM-DAG:   .decl [[WORK:interleaveSrc]] v_type=G type=f num_elts=256
; VISAASM-DAG:   .decl [[WORKUD:[A-Za-z0-9_]+]] v_type=G type=ud num_elts=256 align=wordx32 alias=<[[WORK]], 0>
; VISAASM-DAG:   .decl [[DSTUD:[A-Za-z0-9_]+]] v_type=G type=ud num_elts=256 align=wordx32 alias=<r, 0>
; VISAASM:       cmp.eq (M1, 16) [[EM:P[0-9]+]]
; VISAASM-NEXT:  ([[EM]]) sel (M1_NM, 16) [[WORK]](0,0)<1> [[SRC]](0,0)<1;1,0> 0x80000000:f
; VISAASM-COUNT-14: ([[EM]]) sel (M1_NM, 16) [[WORK]]
; VISAASM-NEXT:  ([[EM]]) sel (M1_NM, 16) [[WORK]](15,0)<1> [[SRC]](15,0)<1;1,0> 0x80000000:f
; packet 16 -> 8: 8 rows of 32 lanes -> 4
; VISAASM:       setp (M1_NM, 16) [[PK:P[0-9]+]] 0xff:ud
; VISAASM-NEXT:  ([[PK]]) sel (M1_NM, 16) {{even_temp[A-Za-z0-9_]*}}(0,0)<1> [[WORKUD]](0,8)<1;1,0> [[WORKUD]](2,0)<1;1,0>
; VISAASM-NEXT:  ([[PK]]) sel (M1_NM, 16) {{even_temp[A-Za-z0-9_]*}}(1,0)<1> [[WORKUD]](1,8)<1;1,0> [[WORKUD]](3,0)<1;1,0>
; VISAASM-NEXT:  (![[PK]]) sel (M1_NM, 16) [[WORKUD]](0,0)<1> [[WORKUD]](1,8)<1;1,0> [[WORKUD]](0,0)<1;1,0>
; VISAASM-NEXT:  (![[PK]]) sel (M1_NM, 16) [[WORKUD]](1,0)<1> [[WORKUD]](2,8)<1;1,0> [[WORKUD]](1,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 32) [[WORK]](0,0)<1> [[WORK]](0,0)<1;1,0> {{even_temp[A-Za-z0-9_]*}}(0,0)<1;1,0>
; VISAASM:       add (M1_NM, 32) [[WORK]](2,0)<1> [[WORK]](4,0)<1;1,0> {{even_temp[A-Za-z0-9_]*}}(0,0)<1;1,0>
; VISAASM:       add (M1_NM, 32) [[WORK]](4,0)<1> [[WORK]](8,0)<1;1,0> {{even_temp[A-Za-z0-9_]*}}(0,0)<1;1,0>
; VISAASM:       add (M1_NM, 32) [[WORK]](6,0)<1> [[WORK]](12,0)<1;1,0> {{even_temp[A-Za-z0-9_]*}}(0,0)<1;1,0>
; packet 8 -> 4: 4 rows of 32 lanes -> 2
; VISAASM:       setp (M1_NM, 16) [[PK:P[0-9]+]] 0xf0f:ud
; VISAASM-NEXT:  ([[PK]]) sel (M1_NM, 16) [[WORKUD]](8,0)<1> [[WORKUD]](0,4)<1;1,0> [[WORKUD]](2,0)<1;1,0>
; VISAASM-NEXT:  ([[PK]]) sel (M1_NM, 16) [[WORKUD]](9,0)<1> [[WORKUD]](1,4)<1;1,0> [[WORKUD]](3,0)<1;1,0>
; VISAASM-NEXT:  (![[PK]]) sel (M1_NM, 16) [[WORKUD]](0,0)<1> [[WORKUD]](1,12)<1;1,0> [[WORKUD]](0,0)<1;1,0>
; VISAASM-NEXT:  (![[PK]]) sel (M1_NM, 16) [[WORKUD]](1,0)<1> [[WORKUD]](2,12)<1;1,0> [[WORKUD]](1,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 32) [[WORK]](0,0)<1> [[WORK]](0,0)<1;1,0> [[WORK]](8,0)<1;1,0>
; VISAASM:       add (M1_NM, 32) [[WORK]](2,0)<1> [[WORK]](4,0)<1;1,0> [[WORK]](8,0)<1;1,0>
; broadcast from 2 row(s) of 32 lanes
; VISAASM:       mov (M1, 16) [[DSTUD]](0,0)<1> [[WORKUD]](0,0)<0;4,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](1,0)<1> [[WORKUD]](1,0)<0;4,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](2,0)<1> [[WORKUD]](0,8)<0;4,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](3,0)<1> [[WORKUD]](1,8)<0;4,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](4,0)<1> [[WORKUD]](0,4)<0;4,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](5,0)<1> [[WORKUD]](1,4)<0;4,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](6,0)<1> [[WORKUD]](0,12)<0;4,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](7,0)<1> [[WORKUD]](1,12)<0;4,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](8,0)<1> [[WORKUD]](2,0)<0;4,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](9,0)<1> [[WORKUD]](3,0)<0;4,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](10,0)<1> [[WORKUD]](2,8)<0;4,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](11,0)<1> [[WORKUD]](3,8)<0;4,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](12,0)<1> [[WORKUD]](2,4)<0;4,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](13,0)<1> [[WORKUD]](3,4)<0;4,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](14,0)<1> [[WORKUD]](2,12)<0;4,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](15,0)<1> [[WORKUD]](3,12)<0;4,1>
; VISAASM-NEXT:  lsc_store.ugm (M1, 16)  flat[{{.*}}]:a64  r:d32x8

; 16 elements, step 8: elements x step = 128
; VISAASM-LABEL: .kernel "test_shape_v16_s8"
; VISAASM-DAG:   .decl [[SRC:v]] v_type=G type=f num_elts=256
; VISAASM-DAG:   .decl [[WORK:interleaveSrc]] v_type=G type=f num_elts=256
; VISAASM-DAG:   .decl [[WORKUD:[A-Za-z0-9_]+]] v_type=G type=ud num_elts=256 align=wordx32 alias=<[[WORK]], 0>
; VISAASM-DAG:   .decl [[DSTUD:[A-Za-z0-9_]+]] v_type=G type=ud num_elts=256 align=wordx32 alias=<r, 0>
; VISAASM:       cmp.eq (M1, 16) [[EM:P[0-9]+]]
; VISAASM-NEXT:  ([[EM]]) sel (M1_NM, 16) [[WORK]](0,0)<1> [[SRC]](0,0)<1;1,0> 0x80000000:f
; VISAASM-COUNT-14: ([[EM]]) sel (M1_NM, 16) [[WORK]]
; VISAASM-NEXT:  ([[EM]]) sel (M1_NM, 16) [[WORK]](15,0)<1> [[SRC]](15,0)<1;1,0> 0x80000000:f
; packet 16 -> 8: 8 rows of 32 lanes -> 4
; VISAASM:       setp (M1_NM, 16) [[PK:P[0-9]+]] 0xff:ud
; VISAASM-NEXT:  ([[PK]]) sel (M1_NM, 16) {{even_temp[A-Za-z0-9_]*}}(0,0)<1> [[WORKUD]](0,8)<1;1,0> [[WORKUD]](2,0)<1;1,0>
; VISAASM-NEXT:  ([[PK]]) sel (M1_NM, 16) {{even_temp[A-Za-z0-9_]*}}(1,0)<1> [[WORKUD]](1,8)<1;1,0> [[WORKUD]](3,0)<1;1,0>
; VISAASM-NEXT:  (![[PK]]) sel (M1_NM, 16) [[WORKUD]](0,0)<1> [[WORKUD]](1,8)<1;1,0> [[WORKUD]](0,0)<1;1,0>
; VISAASM-NEXT:  (![[PK]]) sel (M1_NM, 16) [[WORKUD]](1,0)<1> [[WORKUD]](2,8)<1;1,0> [[WORKUD]](1,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 32) [[WORK]](0,0)<1> [[WORK]](0,0)<1;1,0> {{even_temp[A-Za-z0-9_]*}}(0,0)<1;1,0>
; VISAASM:       add (M1_NM, 32) [[WORK]](2,0)<1> [[WORK]](4,0)<1;1,0> {{even_temp[A-Za-z0-9_]*}}(0,0)<1;1,0>
; VISAASM:       add (M1_NM, 32) [[WORK]](4,0)<1> [[WORK]](8,0)<1;1,0> {{even_temp[A-Za-z0-9_]*}}(0,0)<1;1,0>
; VISAASM:       add (M1_NM, 32) [[WORK]](6,0)<1> [[WORK]](12,0)<1;1,0> {{even_temp[A-Za-z0-9_]*}}(0,0)<1;1,0>
; broadcast from 4 row(s) of 32 lanes
; VISAASM:       mov (M1, 16) [[DSTUD]](0,0)<1> [[WORKUD]](0,0)<0;8,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](1,0)<1> [[WORKUD]](1,0)<0;8,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](2,0)<1> [[WORKUD]](0,8)<0;8,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](3,0)<1> [[WORKUD]](1,8)<0;8,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](4,0)<1> [[WORKUD]](2,0)<0;8,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](5,0)<1> [[WORKUD]](3,0)<0;8,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](6,0)<1> [[WORKUD]](2,8)<0;8,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](7,0)<1> [[WORKUD]](3,8)<0;8,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](8,0)<1> [[WORKUD]](4,0)<0;8,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](9,0)<1> [[WORKUD]](5,0)<0;8,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](10,0)<1> [[WORKUD]](4,8)<0;8,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](11,0)<1> [[WORKUD]](5,8)<0;8,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](12,0)<1> [[WORKUD]](6,0)<0;8,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](13,0)<1> [[WORKUD]](7,0)<0;8,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](14,0)<1> [[WORKUD]](6,8)<0;8,1>
; VISAASM-NEXT:  mov (M1, 16) [[DSTUD]](15,0)<1> [[WORKUD]](7,8)<0;8,1>
; VISAASM-NEXT:  lsc_store.ugm (M1, 16)  flat[{{.*}}]:a64  r:d32x8

define spir_kernel void @test_shape_v4_s8(ptr addrspace(1) %p) {
entry:
  %lid = call i16 @llvm.genx.GenISA.simdLaneId()
  %lid64 = zext i16 %lid to i64
  %in = getelementptr <4 x float>, ptr addrspace(1) %p, i64 %lid64
  %v = load <4 x float>, ptr addrspace(1) %in, align 4
  %r = call <4 x float> @llvm.genx.GenISA.WaveInterleave.v4f32(<4 x float> %v, i8 9, i32 8, i32 0)
  store <4 x float> %r, ptr addrspace(1) %in, align 4
  ret void
}

define spir_kernel void @test_shape_v8_s4(ptr addrspace(1) %p) {
entry:
  %lid = call i16 @llvm.genx.GenISA.simdLaneId()
  %lid64 = zext i16 %lid to i64
  %in = getelementptr <8 x float>, ptr addrspace(1) %p, i64 %lid64
  %v = load <8 x float>, ptr addrspace(1) %in, align 4
  %r = call <8 x float> @llvm.genx.GenISA.WaveInterleave.v8f32(<8 x float> %v, i8 9, i32 4, i32 0)
  store <8 x float> %r, ptr addrspace(1) %in, align 4
  ret void
}

define spir_kernel void @test_shape_v8_s8(ptr addrspace(1) %p) {
entry:
  %lid = call i16 @llvm.genx.GenISA.simdLaneId()
  %lid64 = zext i16 %lid to i64
  %in = getelementptr <8 x float>, ptr addrspace(1) %p, i64 %lid64
  %v = load <8 x float>, ptr addrspace(1) %in, align 4
  %r = call <8 x float> @llvm.genx.GenISA.WaveInterleave.v8f32(<8 x float> %v, i8 9, i32 8, i32 0)
  store <8 x float> %r, ptr addrspace(1) %in, align 4
  ret void
}

define spir_kernel void @test_shape_v16_s2(ptr addrspace(1) %p) {
entry:
  %lid = call i16 @llvm.genx.GenISA.simdLaneId()
  %lid64 = zext i16 %lid to i64
  %in = getelementptr <16 x float>, ptr addrspace(1) %p, i64 %lid64
  %v = load <16 x float>, ptr addrspace(1) %in, align 4
  %r = call <16 x float> @llvm.genx.GenISA.WaveInterleave.v16f32(<16 x float> %v, i8 9, i32 2, i32 0)
  store <16 x float> %r, ptr addrspace(1) %in, align 4
  ret void
}

define spir_kernel void @test_shape_v16_s4(ptr addrspace(1) %p) {
entry:
  %lid = call i16 @llvm.genx.GenISA.simdLaneId()
  %lid64 = zext i16 %lid to i64
  %in = getelementptr <16 x float>, ptr addrspace(1) %p, i64 %lid64
  %v = load <16 x float>, ptr addrspace(1) %in, align 4
  %r = call <16 x float> @llvm.genx.GenISA.WaveInterleave.v16f32(<16 x float> %v, i8 9, i32 4, i32 0)
  store <16 x float> %r, ptr addrspace(1) %in, align 4
  ret void
}

define spir_kernel void @test_shape_v16_s8(ptr addrspace(1) %p) {
entry:
  %lid = call i16 @llvm.genx.GenISA.simdLaneId()
  %lid64 = zext i16 %lid to i64
  %in = getelementptr <16 x float>, ptr addrspace(1) %p, i64 %lid64
  %v = load <16 x float>, ptr addrspace(1) %in, align 4
  %r = call <16 x float> @llvm.genx.GenISA.WaveInterleave.v16f32(<16 x float> %v, i8 9, i32 8, i32 0)
  store <16 x float> %r, ptr addrspace(1) %in, align 4
  ret void
}

declare i16 @llvm.genx.GenISA.simdLaneId()
declare <4 x float> @llvm.genx.GenISA.WaveInterleave.v4f32(<4 x float>, i8, i32, i32)
declare <8 x float> @llvm.genx.GenISA.WaveInterleave.v8f32(<8 x float>, i8, i32, i32)
declare <16 x float> @llvm.genx.GenISA.WaveInterleave.v16f32(<16 x float>, i8, i32, i32)

!igc.functions = !{!2, !3, !4, !5, !6, !7}
!0 = !{!1}
!1 = !{!"function_type", i32 0}
!2 = !{ptr @test_shape_v4_s8, !0}
!3 = !{ptr @test_shape_v8_s4, !0}
!4 = !{ptr @test_shape_v8_s8, !0}
!5 = !{ptr @test_shape_v16_s2, !0}
!6 = !{ptr @test_shape_v16_s4, !0}
!7 = !{ptr @test_shape_v16_s8, !0}
!IGCMetadata = !{!8}
!8 = !{!"ModuleMD", !9}
!9 = !{!"FuncMD", !12, !13, !15, !16, !18, !19, !21, !22, !24, !25, !27, !28}
!10 = !{!"argAllocMDList", !11}
!11 = !{!"argAllocMDListVec[0]", !30}
!12 = !{!"FuncMDMap[0]", ptr @test_shape_v4_s8}
!13 = !{!"FuncMDValue[0]", !14}
!14 = !{!"resAllocMD", !10}
!15 = !{!"FuncMDMap[1]", ptr @test_shape_v8_s4}
!16 = !{!"FuncMDValue[1]", !17}
!17 = !{!"resAllocMD", !10}
!18 = !{!"FuncMDMap[2]", ptr @test_shape_v8_s8}
!19 = !{!"FuncMDValue[2]", !20}
!20 = !{!"resAllocMD", !10}
!21 = !{!"FuncMDMap[3]", ptr @test_shape_v16_s2}
!22 = !{!"FuncMDValue[3]", !23}
!23 = !{!"resAllocMD", !10}
!24 = !{!"FuncMDMap[4]", ptr @test_shape_v16_s4}
!25 = !{!"FuncMDValue[4]", !26}
!26 = !{!"resAllocMD", !10}
!27 = !{!"FuncMDMap[5]", ptr @test_shape_v16_s8}
!28 = !{!"FuncMDValue[5]", !29}
!29 = !{!"resAllocMD", !10}
!30 = !{!"type", i32 0}
