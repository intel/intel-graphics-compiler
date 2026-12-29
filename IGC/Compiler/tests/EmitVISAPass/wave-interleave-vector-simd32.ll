;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
; REQUIRES: regkeys

; Check VISAASM code: packed fold layers of the vector WaveInterleave
; RUN: igc_opt %s --opaque-pointers -igc-emit-visa -platformCri -simd-mode 32 -regkey DumpVISAASMToConsole | FileCheck %s --check-prefix=VISAASM

; Check ASM code: the fold layers lower to native float adds on CRI, the
; result is broadcast before it is stored, and the sel layers need no
; realignment movs
; RUN: igc_opt %s --opaque-pointers -igc-emit-visa -platformCri -simd-mode 32 -regkey DumpASMToConsole > %t.asm
; RUN: FileCheck %s --check-prefix=ASM < %t.asm
; RUN: FileCheck %s --check-prefix=ASM-REALIGN < %t.asm

; 8-wide WaveInterleave as produced by IGCVectorizer (joint reduction of eight
; scalar WaveInterleave calls with op 9, step 4, helper lane mode 0) emitted in
; SIMD32 on CRI. The <8 x float> source spans 8 rows x 32 lanes (2 GRFs per
; row). Pairs of rows X|Y are packed and folded 32 -> 16 -> 8 -> 4 lanes per
; element, leaving all 8 elements in one 32-lane row.

; VISAASM-LABEL: .kernel "test_interleave_v8"
; The loaded vector is copied into a work register, the fold layers then run
; in place on it. The sel layers move data through a UD alias of the work
; register, the even halves go to the first fold freed by the previous layer.
; VISAASM-DAG:   .decl [[SRC:v]] v_type=G type=f num_elts=256
; VISAASM-DAG:   .decl [[WORK:interleaveSrc]] v_type=G type=f num_elts=256
; VISAASM-DAG:   .decl [[SRCUD:[A-Za-z0-9_]+]] v_type=G type=ud num_elts=256 align=wordx32 alias=<[[WORK]], 0>
; VISAASM-DAG:   .decl [[DSTUD:[A-Za-z0-9_]+]] v_type=G type=ud num_elts=256 align=wordx32 alias=<[[DST:vectorized_joint_reduction]], 0>
; VISAASM:       lsc_load.ugm {{.*}} [[SRC]]:d32x4
; VISAASM:       lsc_load.ugm {{.*}} [[SRC]].512:d32x4

; Prefill (10 instructions): the execution mask goes to a flag, then every
; row is copied with one sel, active lanes take the source and inactive lanes
; the identity (-0.0) so they don't contribute to the fold.
; VISAASM:       setp (M1_NM, 32) [[EM:P[0-9]+]] 0x0:ud
; VISAASM-NEXT:  cmp.eq (M1, 32) [[EM]]
; VISAASM-NEXT:  ([[EM]]) sel (M1_NM, 32) [[WORK]](0,0)<1> [[SRC]](0,0)<1;1,0> 0x80000000:f
; VISAASM-NEXT:  ([[EM]]) sel (M1_NM, 32) [[WORK]](2,0)<1> [[SRC]](2,0)<1;1,0> 0x80000000:f
; VISAASM-NEXT:  ([[EM]]) sel (M1_NM, 32) [[WORK]](4,0)<1> [[SRC]](4,0)<1;1,0> 0x80000000:f
; VISAASM-NEXT:  ([[EM]]) sel (M1_NM, 32) [[WORK]](6,0)<1> [[SRC]](6,0)<1;1,0> 0x80000000:f
; VISAASM-NEXT:  ([[EM]]) sel (M1_NM, 32) [[WORK]](8,0)<1> [[SRC]](8,0)<1;1,0> 0x80000000:f
; VISAASM-NEXT:  ([[EM]]) sel (M1_NM, 32) [[WORK]](10,0)<1> [[SRC]](10,0)<1;1,0> 0x80000000:f
; VISAASM-NEXT:  ([[EM]]) sel (M1_NM, 32) [[WORK]](12,0)<1> [[SRC]](12,0)<1;1,0> 0x80000000:f
; VISAASM-NEXT:  ([[EM]]) sel (M1_NM, 32) [[WORK]](14,0)<1> [[SRC]](14,0)<1;1,0> 0x80000000:f

; Layer 0 (32 -> 16): the left half of row i is X_left + X_right, the right
; half is Y_left + Y_right, two GRF-aligned SIMD16 adds per pair.
; VISAASM:       add (M1_NM, 16) [[WORK]](0,0)<1> [[WORK]](0,0)<1;1,0> [[WORK]](1,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](1,0)<1> [[WORK]](2,0)<1;1,0> [[WORK]](3,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](2,0)<1> [[WORK]](4,0)<1;1,0> [[WORK]](5,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](3,0)<1> [[WORK]](6,0)<1;1,0> [[WORK]](7,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](4,0)<1> [[WORK]](8,0)<1;1,0> [[WORK]](9,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](5,0)<1> [[WORK]](10,0)<1;1,0> [[WORK]](11,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](6,0)<1> [[WORK]](12,0)<1;1,0> [[WORK]](13,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](7,0)<1> [[WORK]](14,0)<1;1,0> [[WORK]](15,0)<1;1,0>

; Layer 1 (16 -> 8), P = 8: even 8-blocks take X[k+P], odd 8-blocks take
; Y[k-P], which starts at X + 32 - P = (1,8). The odd-block sels use the
; inverted predicate so the shifted operand stays in src0.
; VISAASM:       setp (M1_NM, {{16|32}}) [[P8:P[0-9]+]] 0xff:ud
; VISAASM-NEXT:  ([[P8]]) sel (M1_NM, 16) [[SRCUD]](8,0)<1> [[SRCUD]](0,8)<1;1,0> [[SRCUD]](2,0)<1;1,0>
; VISAASM-NEXT:  ([[P8]]) sel (M1_NM, 16) [[SRCUD]](9,0)<1> [[SRCUD]](1,8)<1;1,0> [[SRCUD]](3,0)<1;1,0>
; VISAASM-NEXT:  (![[P8]]) sel (M1_NM, 16) [[SRCUD]](0,0)<1> [[SRCUD]](1,8)<1;1,0> [[SRCUD]](0,0)<1;1,0>
; VISAASM-NEXT:  (![[P8]]) sel (M1_NM, 16) [[SRCUD]](1,0)<1> [[SRCUD]](2,8)<1;1,0> [[SRCUD]](1,0)<1;1,0>
; VISAASM-NEXT:  add (M1{{(_NM)?}}, 32) [[WORK]](0,0)<1> [[WORK]](0,0)<1;1,0> [[WORK]](8,0)<1;1,0>
; VISAASM-NEXT:  ([[P8]]) sel (M1_NM, 16) [[SRCUD]](8,0)<1> [[SRCUD]](4,8)<1;1,0> [[SRCUD]](6,0)<1;1,0>
; VISAASM-NEXT:  ([[P8]]) sel (M1_NM, 16) [[SRCUD]](9,0)<1> [[SRCUD]](5,8)<1;1,0> [[SRCUD]](7,0)<1;1,0>
; VISAASM-NEXT:  (![[P8]]) sel (M1_NM, 16) [[SRCUD]](4,0)<1> [[SRCUD]](5,8)<1;1,0> [[SRCUD]](4,0)<1;1,0>
; VISAASM-NEXT:  (![[P8]]) sel (M1_NM, 16) [[SRCUD]](5,0)<1> [[SRCUD]](6,8)<1;1,0> [[SRCUD]](5,0)<1;1,0>
; VISAASM-NEXT:  add (M1{{(_NM)?}}, 32) [[WORK]](2,0)<1> [[WORK]](4,0)<1;1,0> [[WORK]](8,0)<1;1,0>

; Layer 2 (8 -> 4), P = 4: Y[k-P] starts at X + 32 - P = (1,12).
; VISAASM:       setp (M1_NM, {{16|32}}) [[P4:P[0-9]+]] 0xf0f:ud
; VISAASM-NEXT:  ([[P4]]) sel (M1_NM, 16) [[SRCUD]](4,0)<1> [[SRCUD]](0,4)<1;1,0> [[SRCUD]](2,0)<1;1,0>
; VISAASM-NEXT:  ([[P4]]) sel (M1_NM, 16) [[SRCUD]](5,0)<1> [[SRCUD]](1,4)<1;1,0> [[SRCUD]](3,0)<1;1,0>
; VISAASM-NEXT:  (![[P4]]) sel (M1_NM, 16) [[SRCUD]](0,0)<1> [[SRCUD]](1,12)<1;1,0> [[SRCUD]](0,0)<1;1,0>
; VISAASM-NEXT:  (![[P4]]) sel (M1_NM, 16) [[SRCUD]](1,0)<1> [[SRCUD]](2,12)<1;1,0> [[SRCUD]](1,0)<1;1,0>
; VISAASM-NEXT:  add (M1{{(_NM)?}}, 32) [[WORK]](0,0)<1> [[WORK]](0,0)<1;1,0> [[WORK]](4,0)<1;1,0>

; Broadcast: the fold layers interleave the packets of each pair, so element e
; sits in packet bitrev(e), i.e. lanes 4*bitrev(e)..+3 of the packed row:
; e = 0..7 -> packet 0, 4, 2, 6, 1, 5, 3, 7. Each lane l of result row e gets
; packet[l % 4].
; VISAASM:       mov (M1, 32) [[DSTUD]](0,0)<1> [[SRCUD]](0,0)<0;4,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](2,0)<1> [[SRCUD]](1,0)<0;4,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](4,0)<1> [[SRCUD]](0,8)<0;4,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](6,0)<1> [[SRCUD]](1,8)<0;4,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](8,0)<1> [[SRCUD]](0,4)<0;4,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](10,0)<1> [[SRCUD]](1,4)<0;4,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](12,0)<1> [[SRCUD]](0,12)<0;4,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](14,0)<1> [[SRCUD]](1,12)<0;4,1>
; VISAASM-NEXT:  lsc_store.ugm (M1, 32) flat[{{.*}}]:a64 [[DST]]:d32x4
; VISAASM:       lsc_store.ugm (M1, 32) flat[{{.*}}]:a64 [[DST]].512:d32x4

; The eleven fold adds (8 SIMD16 + 2 + 1 SIMD32) are native float adds; the
; scheduler interleaves layers 0 and 1. The broadcast reads the last fold and
; the stores read the broadcast, so all three groups are ordered by data
; dependence.
; ASM-LABEL: //.kernel test_interleave_v8
; ASM:       //.platform XE3P_CRI
; ASM-COUNT-11: add ({{16|32}}|M0) r{{[0-9]+}}.0<1>:f r{{[0-9]+}}.0<1;1,0>:f r{{[0-9]+}}.0<1;1,0>:f
; ASM-NOT:   add {{.*}}:f
; ASM-COUNT-8: mov (32|M0) r{{[0-9]+}}.0<1>:ud r{{[0-9]+}}.{{[0-9]+}}<0;4,1>:ud
; ASM-NOT:   add {{.*}}:f
; ASM:       store.ugm.d32x4
; ASM:       store.ugm.d32x4
; ASM:       send.gtwy {{.*}}EOT

; The UD sels read their unaligned src0 natively, so no unpredicated raw mov
; copies a source to a GRF boundary first.
; ASM-REALIGN-LABEL: //.kernel test_interleave_v8
; ASM-REALIGN-NOT:   (W) mov (16|M0) r{{[0-9]+}}.0<1>:ud r{{[0-9]+}}.{{[1-9][0-9]*}}<1;1,0>:ud
; ASM-REALIGN:       send.gtwy {{.*}}EOT

; Other vector WaveInterleave shapes supported in SIMD32 (N * step >= 32).
; Pairs of 32 lane rows are folded until packets are step wide, which leaves
; N * step / 32 rows. Element e is broadcast from row e >> L, packet
; bitrev_L(e), with L = log2(32 / step). Per layer the first fold is checked
; in full, the rest by their add.

; 2 elements, step 16: elements x step = 32
; VISAASM-LABEL: .kernel "test_shape_v2_s16"
; VISAASM-DAG:   .decl [[SRC:v]] v_type=G type=f num_elts=64
; VISAASM-DAG:   .decl [[WORK:interleaveSrc]] v_type=G type=f num_elts=64
; VISAASM-DAG:   .decl [[WORKUD:[A-Za-z0-9_]+]] v_type=G type=ud num_elts=64 align=wordx32 alias=<[[WORK]], 0>
; VISAASM-DAG:   .decl [[DSTUD:[A-Za-z0-9_]+]] v_type=G type=ud num_elts=64 align=wordx32 alias=<r, 0>
; VISAASM:       cmp.eq (M1, 32) [[EM:P[0-9]+]]
; VISAASM-NEXT:  ([[EM]]) sel (M1_NM, 32) [[WORK]](0,0)<1> [[SRC]](0,0)<1;1,0> 0x80000000:f
; VISAASM-NEXT:  ([[EM]]) sel (M1_NM, 32) [[WORK]](2,0)<1> [[SRC]](2,0)<1;1,0> 0x80000000:f
; packet 32 -> 16: 2 rows of 32 lanes -> 1
; VISAASM:       add (M1_NM, 16) [[WORK]](0,0)<1> [[WORK]](0,0)<1;1,0> [[WORK]](1,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](1,0)<1> [[WORK]](2,0)<1;1,0> [[WORK]](3,0)<1;1,0>
; broadcast from 1 row(s) of 32 lanes
; VISAASM:       mov (M1, 32) [[DSTUD]](0,0)<1> [[WORKUD]](0,0)<0;16,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](2,0)<1> [[WORKUD]](1,0)<0;16,1>
; VISAASM-NEXT:  lsc_store.ugm (M1, 32)  flat[{{.*}}]:a64  r:d32x2

; 4 elements, step 8: elements x step = 32
; VISAASM-LABEL: .kernel "test_shape_v4_s8"
; VISAASM-DAG:   .decl [[SRC:v]] v_type=G type=f num_elts=128
; VISAASM-DAG:   .decl [[WORK:interleaveSrc]] v_type=G type=f num_elts=128
; VISAASM-DAG:   .decl [[WORKUD:[A-Za-z0-9_]+]] v_type=G type=ud num_elts=128 align=wordx32 alias=<[[WORK]], 0>
; VISAASM-DAG:   .decl [[DSTUD:[A-Za-z0-9_]+]] v_type=G type=ud num_elts=128 align=wordx32 alias=<r, 0>
; VISAASM:       cmp.eq (M1, 32) [[EM:P[0-9]+]]
; VISAASM-NEXT:  ([[EM]]) sel (M1_NM, 32) [[WORK]](0,0)<1> [[SRC]](0,0)<1;1,0> 0x80000000:f
; VISAASM-COUNT-2: ([[EM]]) sel (M1_NM, 32) [[WORK]]
; VISAASM-NEXT:  ([[EM]]) sel (M1_NM, 32) [[WORK]](6,0)<1> [[SRC]](6,0)<1;1,0> 0x80000000:f
; packet 32 -> 16: 4 rows of 32 lanes -> 2
; VISAASM:       add (M1_NM, 16) [[WORK]](0,0)<1> [[WORK]](0,0)<1;1,0> [[WORK]](1,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](1,0)<1> [[WORK]](2,0)<1;1,0> [[WORK]](3,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](2,0)<1> [[WORK]](4,0)<1;1,0> [[WORK]](5,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](3,0)<1> [[WORK]](6,0)<1;1,0> [[WORK]](7,0)<1;1,0>
; packet 16 -> 8: 2 rows of 32 lanes -> 1
; VISAASM:       setp (M1_NM, 32) [[PK:P[0-9]+]] 0xff:ud
; VISAASM-NEXT:  ([[PK]]) sel (M1_NM, 16) [[WORKUD]](4,0)<1> [[WORKUD]](0,8)<1;1,0> [[WORKUD]](2,0)<1;1,0>
; VISAASM-NEXT:  ([[PK]]) sel (M1_NM, 16) [[WORKUD]](5,0)<1> [[WORKUD]](1,8)<1;1,0> [[WORKUD]](3,0)<1;1,0>
; VISAASM-NEXT:  (![[PK]]) sel (M1_NM, 16) [[WORKUD]](0,0)<1> [[WORKUD]](1,8)<1;1,0> [[WORKUD]](0,0)<1;1,0>
; VISAASM-NEXT:  (![[PK]]) sel (M1_NM, 16) [[WORKUD]](1,0)<1> [[WORKUD]](2,8)<1;1,0> [[WORKUD]](1,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 32) [[WORK]](0,0)<1> [[WORK]](0,0)<1;1,0> [[WORK]](4,0)<1;1,0>
; broadcast from 1 row(s) of 32 lanes
; VISAASM:       mov (M1, 32) [[DSTUD]](0,0)<1> [[WORKUD]](0,0)<0;8,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](2,0)<1> [[WORKUD]](1,0)<0;8,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](4,0)<1> [[WORKUD]](0,8)<0;8,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](6,0)<1> [[WORKUD]](1,8)<0;8,1>
; VISAASM-NEXT:  lsc_store.ugm (M1, 32)  flat[{{.*}}]:a64  r:d32x4

; 4 elements, step 16: elements x step = 64
; VISAASM-LABEL: .kernel "test_shape_v4_s16"
; VISAASM-DAG:   .decl [[SRC:v]] v_type=G type=f num_elts=128
; VISAASM-DAG:   .decl [[WORK:interleaveSrc]] v_type=G type=f num_elts=128
; VISAASM-DAG:   .decl [[WORKUD:[A-Za-z0-9_]+]] v_type=G type=ud num_elts=128 align=wordx32 alias=<[[WORK]], 0>
; VISAASM-DAG:   .decl [[DSTUD:[A-Za-z0-9_]+]] v_type=G type=ud num_elts=128 align=wordx32 alias=<r, 0>
; VISAASM:       cmp.eq (M1, 32) [[EM:P[0-9]+]]
; VISAASM-NEXT:  ([[EM]]) sel (M1_NM, 32) [[WORK]](0,0)<1> [[SRC]](0,0)<1;1,0> 0x80000000:f
; VISAASM-COUNT-2: ([[EM]]) sel (M1_NM, 32) [[WORK]]
; VISAASM-NEXT:  ([[EM]]) sel (M1_NM, 32) [[WORK]](6,0)<1> [[SRC]](6,0)<1;1,0> 0x80000000:f
; packet 32 -> 16: 4 rows of 32 lanes -> 2
; VISAASM:       add (M1_NM, 16) [[WORK]](0,0)<1> [[WORK]](0,0)<1;1,0> [[WORK]](1,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](1,0)<1> [[WORK]](2,0)<1;1,0> [[WORK]](3,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](2,0)<1> [[WORK]](4,0)<1;1,0> [[WORK]](5,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](3,0)<1> [[WORK]](6,0)<1;1,0> [[WORK]](7,0)<1;1,0>
; broadcast from 2 row(s) of 32 lanes
; VISAASM:       mov (M1, 32) [[DSTUD]](0,0)<1> [[WORKUD]](0,0)<0;16,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](2,0)<1> [[WORKUD]](1,0)<0;16,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](4,0)<1> [[WORKUD]](2,0)<0;16,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](6,0)<1> [[WORKUD]](3,0)<0;16,1>
; VISAASM-NEXT:  lsc_store.ugm (M1, 32)  flat[{{.*}}]:a64  r:d32x4

; 8 elements, step 8: elements x step = 64
; VISAASM-LABEL: .kernel "test_shape_v8_s8"
; VISAASM-DAG:   .decl [[SRC:v]] v_type=G type=f num_elts=256
; VISAASM-DAG:   .decl [[WORK:interleaveSrc]] v_type=G type=f num_elts=256
; VISAASM-DAG:   .decl [[WORKUD:[A-Za-z0-9_]+]] v_type=G type=ud num_elts=256 align=wordx32 alias=<[[WORK]], 0>
; VISAASM-DAG:   .decl [[DSTUD:[A-Za-z0-9_]+]] v_type=G type=ud num_elts=256 align=wordx32 alias=<r, 0>
; VISAASM:       cmp.eq (M1, 32) [[EM:P[0-9]+]]
; VISAASM-NEXT:  ([[EM]]) sel (M1_NM, 32) [[WORK]](0,0)<1> [[SRC]](0,0)<1;1,0> 0x80000000:f
; VISAASM-COUNT-6: ([[EM]]) sel (M1_NM, 32) [[WORK]]
; VISAASM-NEXT:  ([[EM]]) sel (M1_NM, 32) [[WORK]](14,0)<1> [[SRC]](14,0)<1;1,0> 0x80000000:f
; packet 32 -> 16: 8 rows of 32 lanes -> 4
; VISAASM:       add (M1_NM, 16) [[WORK]](0,0)<1> [[WORK]](0,0)<1;1,0> [[WORK]](1,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](1,0)<1> [[WORK]](2,0)<1;1,0> [[WORK]](3,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](2,0)<1> [[WORK]](4,0)<1;1,0> [[WORK]](5,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](3,0)<1> [[WORK]](6,0)<1;1,0> [[WORK]](7,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](4,0)<1> [[WORK]](8,0)<1;1,0> [[WORK]](9,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](5,0)<1> [[WORK]](10,0)<1;1,0> [[WORK]](11,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](6,0)<1> [[WORK]](12,0)<1;1,0> [[WORK]](13,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](7,0)<1> [[WORK]](14,0)<1;1,0> [[WORK]](15,0)<1;1,0>
; packet 16 -> 8: 4 rows of 32 lanes -> 2
; VISAASM:       setp (M1_NM, 32) [[PK:P[0-9]+]] 0xff:ud
; VISAASM-NEXT:  ([[PK]]) sel (M1_NM, 16) [[WORKUD]](8,0)<1> [[WORKUD]](0,8)<1;1,0> [[WORKUD]](2,0)<1;1,0>
; VISAASM-NEXT:  ([[PK]]) sel (M1_NM, 16) [[WORKUD]](9,0)<1> [[WORKUD]](1,8)<1;1,0> [[WORKUD]](3,0)<1;1,0>
; VISAASM-NEXT:  (![[PK]]) sel (M1_NM, 16) [[WORKUD]](0,0)<1> [[WORKUD]](1,8)<1;1,0> [[WORKUD]](0,0)<1;1,0>
; VISAASM-NEXT:  (![[PK]]) sel (M1_NM, 16) [[WORKUD]](1,0)<1> [[WORKUD]](2,8)<1;1,0> [[WORKUD]](1,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 32) [[WORK]](0,0)<1> [[WORK]](0,0)<1;1,0> [[WORK]](8,0)<1;1,0>
; VISAASM:       add (M1_NM, 32) [[WORK]](2,0)<1> [[WORK]](4,0)<1;1,0> [[WORK]](8,0)<1;1,0>
; broadcast from 2 row(s) of 32 lanes
; VISAASM:       mov (M1, 32) [[DSTUD]](0,0)<1> [[WORKUD]](0,0)<0;8,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](2,0)<1> [[WORKUD]](1,0)<0;8,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](4,0)<1> [[WORKUD]](0,8)<0;8,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](6,0)<1> [[WORKUD]](1,8)<0;8,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](8,0)<1> [[WORKUD]](2,0)<0;8,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](10,0)<1> [[WORKUD]](3,0)<0;8,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](12,0)<1> [[WORKUD]](2,8)<0;8,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](14,0)<1> [[WORKUD]](3,8)<0;8,1>
; VISAASM-NEXT:  lsc_store.ugm (M1, 32)  flat[{{.*}}]:a64  r:d32x4

; 8 elements, step 16: elements x step = 128
; VISAASM-LABEL: .kernel "test_shape_v8_s16"
; VISAASM-DAG:   .decl [[SRC:v]] v_type=G type=f num_elts=256
; VISAASM-DAG:   .decl [[WORK:interleaveSrc]] v_type=G type=f num_elts=256
; VISAASM-DAG:   .decl [[WORKUD:[A-Za-z0-9_]+]] v_type=G type=ud num_elts=256 align=wordx32 alias=<[[WORK]], 0>
; VISAASM-DAG:   .decl [[DSTUD:[A-Za-z0-9_]+]] v_type=G type=ud num_elts=256 align=wordx32 alias=<r, 0>
; VISAASM:       cmp.eq (M1, 32) [[EM:P[0-9]+]]
; VISAASM-NEXT:  ([[EM]]) sel (M1_NM, 32) [[WORK]](0,0)<1> [[SRC]](0,0)<1;1,0> 0x80000000:f
; VISAASM-COUNT-6: ([[EM]]) sel (M1_NM, 32) [[WORK]]
; VISAASM-NEXT:  ([[EM]]) sel (M1_NM, 32) [[WORK]](14,0)<1> [[SRC]](14,0)<1;1,0> 0x80000000:f
; packet 32 -> 16: 8 rows of 32 lanes -> 4
; VISAASM:       add (M1_NM, 16) [[WORK]](0,0)<1> [[WORK]](0,0)<1;1,0> [[WORK]](1,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](1,0)<1> [[WORK]](2,0)<1;1,0> [[WORK]](3,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](2,0)<1> [[WORK]](4,0)<1;1,0> [[WORK]](5,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](3,0)<1> [[WORK]](6,0)<1;1,0> [[WORK]](7,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](4,0)<1> [[WORK]](8,0)<1;1,0> [[WORK]](9,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](5,0)<1> [[WORK]](10,0)<1;1,0> [[WORK]](11,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](6,0)<1> [[WORK]](12,0)<1;1,0> [[WORK]](13,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](7,0)<1> [[WORK]](14,0)<1;1,0> [[WORK]](15,0)<1;1,0>
; broadcast from 4 row(s) of 32 lanes
; VISAASM:       mov (M1, 32) [[DSTUD]](0,0)<1> [[WORKUD]](0,0)<0;16,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](2,0)<1> [[WORKUD]](1,0)<0;16,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](4,0)<1> [[WORKUD]](2,0)<0;16,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](6,0)<1> [[WORKUD]](3,0)<0;16,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](8,0)<1> [[WORKUD]](4,0)<0;16,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](10,0)<1> [[WORKUD]](5,0)<0;16,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](12,0)<1> [[WORKUD]](6,0)<0;16,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](14,0)<1> [[WORKUD]](7,0)<0;16,1>
; VISAASM-NEXT:  lsc_store.ugm (M1, 32)  flat[{{.*}}]:a64  r:d32x4

; 16 elements, step 2: elements x step = 32
; VISAASM-LABEL: .kernel "test_shape_v16_s2"
; VISAASM-DAG:   .decl [[SRC:v]] v_type=G type=f num_elts=512
; VISAASM-DAG:   .decl [[WORK:interleaveSrc]] v_type=G type=f num_elts=512
; VISAASM-DAG:   .decl [[WORKUD:[A-Za-z0-9_]+]] v_type=G type=ud num_elts=512 align=wordx32 alias=<[[WORK]], 0>
; VISAASM-DAG:   .decl [[DSTUD:[A-Za-z0-9_]+]] v_type=G type=ud num_elts=512 align=wordx32 alias=<r, 0>
; VISAASM:       cmp.eq (M1, 32) [[EM:P[0-9]+]]
; VISAASM-NEXT:  ([[EM]]) sel (M1_NM, 32) [[WORK]](0,0)<1> [[SRC]](0,0)<1;1,0> 0x80000000:f
; VISAASM-COUNT-14: ([[EM]]) sel (M1_NM, 32) [[WORK]]
; VISAASM-NEXT:  ([[EM]]) sel (M1_NM, 32) [[WORK]](30,0)<1> [[SRC]](30,0)<1;1,0> 0x80000000:f
; packet 32 -> 16: 16 rows of 32 lanes -> 8
; VISAASM:       add (M1_NM, 16) [[WORK]](0,0)<1> [[WORK]](0,0)<1;1,0> [[WORK]](1,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](1,0)<1> [[WORK]](2,0)<1;1,0> [[WORK]](3,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](2,0)<1> [[WORK]](4,0)<1;1,0> [[WORK]](5,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](3,0)<1> [[WORK]](6,0)<1;1,0> [[WORK]](7,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](4,0)<1> [[WORK]](8,0)<1;1,0> [[WORK]](9,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](5,0)<1> [[WORK]](10,0)<1;1,0> [[WORK]](11,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](6,0)<1> [[WORK]](12,0)<1;1,0> [[WORK]](13,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](7,0)<1> [[WORK]](14,0)<1;1,0> [[WORK]](15,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](8,0)<1> [[WORK]](16,0)<1;1,0> [[WORK]](17,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](9,0)<1> [[WORK]](18,0)<1;1,0> [[WORK]](19,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](10,0)<1> [[WORK]](20,0)<1;1,0> [[WORK]](21,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](11,0)<1> [[WORK]](22,0)<1;1,0> [[WORK]](23,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](12,0)<1> [[WORK]](24,0)<1;1,0> [[WORK]](25,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](13,0)<1> [[WORK]](26,0)<1;1,0> [[WORK]](27,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](14,0)<1> [[WORK]](28,0)<1;1,0> [[WORK]](29,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](15,0)<1> [[WORK]](30,0)<1;1,0> [[WORK]](31,0)<1;1,0>
; packet 16 -> 8: 8 rows of 32 lanes -> 4
; VISAASM:       setp (M1_NM, 32) [[PK:P[0-9]+]] 0xff:ud
; VISAASM-NEXT:  ([[PK]]) sel (M1_NM, 16) [[WORKUD]](16,0)<1> [[WORKUD]](0,8)<1;1,0> [[WORKUD]](2,0)<1;1,0>
; VISAASM-NEXT:  ([[PK]]) sel (M1_NM, 16) [[WORKUD]](17,0)<1> [[WORKUD]](1,8)<1;1,0> [[WORKUD]](3,0)<1;1,0>
; VISAASM-NEXT:  (![[PK]]) sel (M1_NM, 16) [[WORKUD]](0,0)<1> [[WORKUD]](1,8)<1;1,0> [[WORKUD]](0,0)<1;1,0>
; VISAASM-NEXT:  (![[PK]]) sel (M1_NM, 16) [[WORKUD]](1,0)<1> [[WORKUD]](2,8)<1;1,0> [[WORKUD]](1,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 32) [[WORK]](0,0)<1> [[WORK]](0,0)<1;1,0> [[WORK]](16,0)<1;1,0>
; VISAASM:       add (M1_NM, 32) [[WORK]](2,0)<1> [[WORK]](4,0)<1;1,0> [[WORK]](16,0)<1;1,0>
; VISAASM:       add (M1_NM, 32) [[WORK]](4,0)<1> [[WORK]](8,0)<1;1,0> [[WORK]](16,0)<1;1,0>
; VISAASM:       add (M1_NM, 32) [[WORK]](6,0)<1> [[WORK]](12,0)<1;1,0> [[WORK]](16,0)<1;1,0>
; packet 8 -> 4: 4 rows of 32 lanes -> 2
; VISAASM:       setp (M1_NM, 32) [[PK:P[0-9]+]] 0xf0f:ud
; VISAASM-NEXT:  ([[PK]]) sel (M1_NM, 16) [[WORKUD]](8,0)<1> [[WORKUD]](0,4)<1;1,0> [[WORKUD]](2,0)<1;1,0>
; VISAASM-NEXT:  ([[PK]]) sel (M1_NM, 16) [[WORKUD]](9,0)<1> [[WORKUD]](1,4)<1;1,0> [[WORKUD]](3,0)<1;1,0>
; VISAASM-NEXT:  (![[PK]]) sel (M1_NM, 16) [[WORKUD]](0,0)<1> [[WORKUD]](1,12)<1;1,0> [[WORKUD]](0,0)<1;1,0>
; VISAASM-NEXT:  (![[PK]]) sel (M1_NM, 16) [[WORKUD]](1,0)<1> [[WORKUD]](2,12)<1;1,0> [[WORKUD]](1,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 32) [[WORK]](0,0)<1> [[WORK]](0,0)<1;1,0> [[WORK]](8,0)<1;1,0>
; VISAASM:       add (M1_NM, 32) [[WORK]](2,0)<1> [[WORK]](4,0)<1;1,0> [[WORK]](8,0)<1;1,0>
; packet 4 -> 2: 2 rows of 32 lanes -> 1
; VISAASM:       setp (M1_NM, 32) [[PK:P[0-9]+]] 0x3333:ud
; VISAASM-NEXT:  ([[PK]]) sel (M1_NM, 16) [[WORKUD]](4,0)<1> [[WORKUD]](0,2)<1;1,0> [[WORKUD]](2,0)<1;1,0>
; VISAASM-NEXT:  ([[PK]]) sel (M1_NM, 16) [[WORKUD]](5,0)<1> [[WORKUD]](1,2)<1;1,0> [[WORKUD]](3,0)<1;1,0>
; VISAASM-NEXT:  (![[PK]]) sel (M1_NM, 16) [[WORKUD]](0,0)<1> [[WORKUD]](1,14)<1;1,0> [[WORKUD]](0,0)<1;1,0>
; VISAASM-NEXT:  (![[PK]]) sel (M1_NM, 16) [[WORKUD]](1,0)<1> [[WORKUD]](2,14)<1;1,0> [[WORKUD]](1,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 32) [[WORK]](0,0)<1> [[WORK]](0,0)<1;1,0> [[WORK]](4,0)<1;1,0>
; broadcast from 1 row(s) of 32 lanes
; VISAASM:       mov (M1, 32) [[DSTUD]](0,0)<1> [[WORKUD]](0,0)<0;2,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](2,0)<1> [[WORKUD]](1,0)<0;2,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](4,0)<1> [[WORKUD]](0,8)<0;2,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](6,0)<1> [[WORKUD]](1,8)<0;2,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](8,0)<1> [[WORKUD]](0,4)<0;2,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](10,0)<1> [[WORKUD]](1,4)<0;2,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](12,0)<1> [[WORKUD]](0,12)<0;2,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](14,0)<1> [[WORKUD]](1,12)<0;2,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](16,0)<1> [[WORKUD]](0,2)<0;2,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](18,0)<1> [[WORKUD]](1,2)<0;2,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](20,0)<1> [[WORKUD]](0,10)<0;2,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](22,0)<1> [[WORKUD]](1,10)<0;2,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](24,0)<1> [[WORKUD]](0,6)<0;2,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](26,0)<1> [[WORKUD]](1,6)<0;2,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](28,0)<1> [[WORKUD]](0,14)<0;2,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](30,0)<1> [[WORKUD]](1,14)<0;2,1>
; VISAASM-NEXT:  lsc_store.ugm (M1, 32)  flat[{{.*}}]:a64  r:d32x4

; 16 elements, step 4: elements x step = 64
; VISAASM-LABEL: .kernel "test_shape_v16_s4"
; VISAASM-DAG:   .decl [[SRC:v]] v_type=G type=f num_elts=512
; VISAASM-DAG:   .decl [[WORK:interleaveSrc]] v_type=G type=f num_elts=512
; VISAASM-DAG:   .decl [[WORKUD:[A-Za-z0-9_]+]] v_type=G type=ud num_elts=512 align=wordx32 alias=<[[WORK]], 0>
; VISAASM-DAG:   .decl [[DSTUD:[A-Za-z0-9_]+]] v_type=G type=ud num_elts=512 align=wordx32 alias=<r, 0>
; VISAASM:       cmp.eq (M1, 32) [[EM:P[0-9]+]]
; VISAASM-NEXT:  ([[EM]]) sel (M1_NM, 32) [[WORK]](0,0)<1> [[SRC]](0,0)<1;1,0> 0x80000000:f
; VISAASM-COUNT-14: ([[EM]]) sel (M1_NM, 32) [[WORK]]
; VISAASM-NEXT:  ([[EM]]) sel (M1_NM, 32) [[WORK]](30,0)<1> [[SRC]](30,0)<1;1,0> 0x80000000:f
; packet 32 -> 16: 16 rows of 32 lanes -> 8
; VISAASM:       add (M1_NM, 16) [[WORK]](0,0)<1> [[WORK]](0,0)<1;1,0> [[WORK]](1,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](1,0)<1> [[WORK]](2,0)<1;1,0> [[WORK]](3,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](2,0)<1> [[WORK]](4,0)<1;1,0> [[WORK]](5,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](3,0)<1> [[WORK]](6,0)<1;1,0> [[WORK]](7,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](4,0)<1> [[WORK]](8,0)<1;1,0> [[WORK]](9,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](5,0)<1> [[WORK]](10,0)<1;1,0> [[WORK]](11,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](6,0)<1> [[WORK]](12,0)<1;1,0> [[WORK]](13,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](7,0)<1> [[WORK]](14,0)<1;1,0> [[WORK]](15,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](8,0)<1> [[WORK]](16,0)<1;1,0> [[WORK]](17,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](9,0)<1> [[WORK]](18,0)<1;1,0> [[WORK]](19,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](10,0)<1> [[WORK]](20,0)<1;1,0> [[WORK]](21,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](11,0)<1> [[WORK]](22,0)<1;1,0> [[WORK]](23,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](12,0)<1> [[WORK]](24,0)<1;1,0> [[WORK]](25,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](13,0)<1> [[WORK]](26,0)<1;1,0> [[WORK]](27,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](14,0)<1> [[WORK]](28,0)<1;1,0> [[WORK]](29,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](15,0)<1> [[WORK]](30,0)<1;1,0> [[WORK]](31,0)<1;1,0>
; packet 16 -> 8: 8 rows of 32 lanes -> 4
; VISAASM:       setp (M1_NM, 32) [[PK:P[0-9]+]] 0xff:ud
; VISAASM-NEXT:  ([[PK]]) sel (M1_NM, 16) [[WORKUD]](16,0)<1> [[WORKUD]](0,8)<1;1,0> [[WORKUD]](2,0)<1;1,0>
; VISAASM-NEXT:  ([[PK]]) sel (M1_NM, 16) [[WORKUD]](17,0)<1> [[WORKUD]](1,8)<1;1,0> [[WORKUD]](3,0)<1;1,0>
; VISAASM-NEXT:  (![[PK]]) sel (M1_NM, 16) [[WORKUD]](0,0)<1> [[WORKUD]](1,8)<1;1,0> [[WORKUD]](0,0)<1;1,0>
; VISAASM-NEXT:  (![[PK]]) sel (M1_NM, 16) [[WORKUD]](1,0)<1> [[WORKUD]](2,8)<1;1,0> [[WORKUD]](1,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 32) [[WORK]](0,0)<1> [[WORK]](0,0)<1;1,0> [[WORK]](16,0)<1;1,0>
; VISAASM:       add (M1_NM, 32) [[WORK]](2,0)<1> [[WORK]](4,0)<1;1,0> [[WORK]](16,0)<1;1,0>
; VISAASM:       add (M1_NM, 32) [[WORK]](4,0)<1> [[WORK]](8,0)<1;1,0> [[WORK]](16,0)<1;1,0>
; VISAASM:       add (M1_NM, 32) [[WORK]](6,0)<1> [[WORK]](12,0)<1;1,0> [[WORK]](16,0)<1;1,0>
; packet 8 -> 4: 4 rows of 32 lanes -> 2
; VISAASM:       setp (M1_NM, 32) [[PK:P[0-9]+]] 0xf0f:ud
; VISAASM-NEXT:  ([[PK]]) sel (M1_NM, 16) [[WORKUD]](8,0)<1> [[WORKUD]](0,4)<1;1,0> [[WORKUD]](2,0)<1;1,0>
; VISAASM-NEXT:  ([[PK]]) sel (M1_NM, 16) [[WORKUD]](9,0)<1> [[WORKUD]](1,4)<1;1,0> [[WORKUD]](3,0)<1;1,0>
; VISAASM-NEXT:  (![[PK]]) sel (M1_NM, 16) [[WORKUD]](0,0)<1> [[WORKUD]](1,12)<1;1,0> [[WORKUD]](0,0)<1;1,0>
; VISAASM-NEXT:  (![[PK]]) sel (M1_NM, 16) [[WORKUD]](1,0)<1> [[WORKUD]](2,12)<1;1,0> [[WORKUD]](1,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 32) [[WORK]](0,0)<1> [[WORK]](0,0)<1;1,0> [[WORK]](8,0)<1;1,0>
; VISAASM:       add (M1_NM, 32) [[WORK]](2,0)<1> [[WORK]](4,0)<1;1,0> [[WORK]](8,0)<1;1,0>
; broadcast from 2 row(s) of 32 lanes
; VISAASM:       mov (M1, 32) [[DSTUD]](0,0)<1> [[WORKUD]](0,0)<0;4,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](2,0)<1> [[WORKUD]](1,0)<0;4,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](4,0)<1> [[WORKUD]](0,8)<0;4,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](6,0)<1> [[WORKUD]](1,8)<0;4,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](8,0)<1> [[WORKUD]](0,4)<0;4,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](10,0)<1> [[WORKUD]](1,4)<0;4,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](12,0)<1> [[WORKUD]](0,12)<0;4,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](14,0)<1> [[WORKUD]](1,12)<0;4,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](16,0)<1> [[WORKUD]](2,0)<0;4,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](18,0)<1> [[WORKUD]](3,0)<0;4,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](20,0)<1> [[WORKUD]](2,8)<0;4,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](22,0)<1> [[WORKUD]](3,8)<0;4,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](24,0)<1> [[WORKUD]](2,4)<0;4,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](26,0)<1> [[WORKUD]](3,4)<0;4,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](28,0)<1> [[WORKUD]](2,12)<0;4,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](30,0)<1> [[WORKUD]](3,12)<0;4,1>
; VISAASM-NEXT:  lsc_store.ugm (M1, 32)  flat[{{.*}}]:a64  r:d32x4

; 16 elements, step 8: elements x step = 128
; VISAASM-LABEL: .kernel "test_shape_v16_s8"
; VISAASM-DAG:   .decl [[SRC:v]] v_type=G type=f num_elts=512
; VISAASM-DAG:   .decl [[WORK:interleaveSrc]] v_type=G type=f num_elts=512
; VISAASM-DAG:   .decl [[WORKUD:[A-Za-z0-9_]+]] v_type=G type=ud num_elts=512 align=wordx32 alias=<[[WORK]], 0>
; VISAASM-DAG:   .decl [[DSTUD:[A-Za-z0-9_]+]] v_type=G type=ud num_elts=512 align=wordx32 alias=<r, 0>
; VISAASM:       cmp.eq (M1, 32) [[EM:P[0-9]+]]
; VISAASM-NEXT:  ([[EM]]) sel (M1_NM, 32) [[WORK]](0,0)<1> [[SRC]](0,0)<1;1,0> 0x80000000:f
; VISAASM-COUNT-14: ([[EM]]) sel (M1_NM, 32) [[WORK]]
; VISAASM-NEXT:  ([[EM]]) sel (M1_NM, 32) [[WORK]](30,0)<1> [[SRC]](30,0)<1;1,0> 0x80000000:f
; packet 32 -> 16: 16 rows of 32 lanes -> 8
; VISAASM:       add (M1_NM, 16) [[WORK]](0,0)<1> [[WORK]](0,0)<1;1,0> [[WORK]](1,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](1,0)<1> [[WORK]](2,0)<1;1,0> [[WORK]](3,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](2,0)<1> [[WORK]](4,0)<1;1,0> [[WORK]](5,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](3,0)<1> [[WORK]](6,0)<1;1,0> [[WORK]](7,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](4,0)<1> [[WORK]](8,0)<1;1,0> [[WORK]](9,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](5,0)<1> [[WORK]](10,0)<1;1,0> [[WORK]](11,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](6,0)<1> [[WORK]](12,0)<1;1,0> [[WORK]](13,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](7,0)<1> [[WORK]](14,0)<1;1,0> [[WORK]](15,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](8,0)<1> [[WORK]](16,0)<1;1,0> [[WORK]](17,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](9,0)<1> [[WORK]](18,0)<1;1,0> [[WORK]](19,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](10,0)<1> [[WORK]](20,0)<1;1,0> [[WORK]](21,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](11,0)<1> [[WORK]](22,0)<1;1,0> [[WORK]](23,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](12,0)<1> [[WORK]](24,0)<1;1,0> [[WORK]](25,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](13,0)<1> [[WORK]](26,0)<1;1,0> [[WORK]](27,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](14,0)<1> [[WORK]](28,0)<1;1,0> [[WORK]](29,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](15,0)<1> [[WORK]](30,0)<1;1,0> [[WORK]](31,0)<1;1,0>
; packet 16 -> 8: 8 rows of 32 lanes -> 4
; VISAASM:       setp (M1_NM, 32) [[PK:P[0-9]+]] 0xff:ud
; VISAASM-NEXT:  ([[PK]]) sel (M1_NM, 16) [[WORKUD]](16,0)<1> [[WORKUD]](0,8)<1;1,0> [[WORKUD]](2,0)<1;1,0>
; VISAASM-NEXT:  ([[PK]]) sel (M1_NM, 16) [[WORKUD]](17,0)<1> [[WORKUD]](1,8)<1;1,0> [[WORKUD]](3,0)<1;1,0>
; VISAASM-NEXT:  (![[PK]]) sel (M1_NM, 16) [[WORKUD]](0,0)<1> [[WORKUD]](1,8)<1;1,0> [[WORKUD]](0,0)<1;1,0>
; VISAASM-NEXT:  (![[PK]]) sel (M1_NM, 16) [[WORKUD]](1,0)<1> [[WORKUD]](2,8)<1;1,0> [[WORKUD]](1,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 32) [[WORK]](0,0)<1> [[WORK]](0,0)<1;1,0> [[WORK]](16,0)<1;1,0>
; VISAASM:       add (M1_NM, 32) [[WORK]](2,0)<1> [[WORK]](4,0)<1;1,0> [[WORK]](16,0)<1;1,0>
; VISAASM:       add (M1_NM, 32) [[WORK]](4,0)<1> [[WORK]](8,0)<1;1,0> [[WORK]](16,0)<1;1,0>
; VISAASM:       add (M1_NM, 32) [[WORK]](6,0)<1> [[WORK]](12,0)<1;1,0> [[WORK]](16,0)<1;1,0>
; broadcast from 4 row(s) of 32 lanes
; VISAASM:       mov (M1, 32) [[DSTUD]](0,0)<1> [[WORKUD]](0,0)<0;8,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](2,0)<1> [[WORKUD]](1,0)<0;8,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](4,0)<1> [[WORKUD]](0,8)<0;8,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](6,0)<1> [[WORKUD]](1,8)<0;8,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](8,0)<1> [[WORKUD]](2,0)<0;8,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](10,0)<1> [[WORKUD]](3,0)<0;8,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](12,0)<1> [[WORKUD]](2,8)<0;8,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](14,0)<1> [[WORKUD]](3,8)<0;8,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](16,0)<1> [[WORKUD]](4,0)<0;8,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](18,0)<1> [[WORKUD]](5,0)<0;8,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](20,0)<1> [[WORKUD]](4,8)<0;8,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](22,0)<1> [[WORKUD]](5,8)<0;8,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](24,0)<1> [[WORKUD]](6,0)<0;8,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](26,0)<1> [[WORKUD]](7,0)<0;8,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](28,0)<1> [[WORKUD]](6,8)<0;8,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](30,0)<1> [[WORKUD]](7,8)<0;8,1>
; VISAASM-NEXT:  lsc_store.ugm (M1, 32)  flat[{{.*}}]:a64  r:d32x4

; 16 elements, step 16: elements x step = 256
; VISAASM-LABEL: .kernel "test_shape_v16_s16"
; VISAASM-DAG:   .decl [[SRC:v]] v_type=G type=f num_elts=512
; VISAASM-DAG:   .decl [[WORK:interleaveSrc]] v_type=G type=f num_elts=512
; VISAASM-DAG:   .decl [[WORKUD:[A-Za-z0-9_]+]] v_type=G type=ud num_elts=512 align=wordx32 alias=<[[WORK]], 0>
; VISAASM-DAG:   .decl [[DSTUD:[A-Za-z0-9_]+]] v_type=G type=ud num_elts=512 align=wordx32 alias=<r, 0>
; VISAASM:       cmp.eq (M1, 32) [[EM:P[0-9]+]]
; VISAASM-NEXT:  ([[EM]]) sel (M1_NM, 32) [[WORK]](0,0)<1> [[SRC]](0,0)<1;1,0> 0x80000000:f
; VISAASM-COUNT-14: ([[EM]]) sel (M1_NM, 32) [[WORK]]
; VISAASM-NEXT:  ([[EM]]) sel (M1_NM, 32) [[WORK]](30,0)<1> [[SRC]](30,0)<1;1,0> 0x80000000:f
; packet 32 -> 16: 16 rows of 32 lanes -> 8
; VISAASM:       add (M1_NM, 16) [[WORK]](0,0)<1> [[WORK]](0,0)<1;1,0> [[WORK]](1,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](1,0)<1> [[WORK]](2,0)<1;1,0> [[WORK]](3,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](2,0)<1> [[WORK]](4,0)<1;1,0> [[WORK]](5,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](3,0)<1> [[WORK]](6,0)<1;1,0> [[WORK]](7,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](4,0)<1> [[WORK]](8,0)<1;1,0> [[WORK]](9,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](5,0)<1> [[WORK]](10,0)<1;1,0> [[WORK]](11,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](6,0)<1> [[WORK]](12,0)<1;1,0> [[WORK]](13,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](7,0)<1> [[WORK]](14,0)<1;1,0> [[WORK]](15,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](8,0)<1> [[WORK]](16,0)<1;1,0> [[WORK]](17,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](9,0)<1> [[WORK]](18,0)<1;1,0> [[WORK]](19,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](10,0)<1> [[WORK]](20,0)<1;1,0> [[WORK]](21,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](11,0)<1> [[WORK]](22,0)<1;1,0> [[WORK]](23,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](12,0)<1> [[WORK]](24,0)<1;1,0> [[WORK]](25,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](13,0)<1> [[WORK]](26,0)<1;1,0> [[WORK]](27,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](14,0)<1> [[WORK]](28,0)<1;1,0> [[WORK]](29,0)<1;1,0>
; VISAASM-NEXT:  add (M1_NM, 16) [[WORK]](15,0)<1> [[WORK]](30,0)<1;1,0> [[WORK]](31,0)<1;1,0>
; broadcast from 8 row(s) of 32 lanes
; VISAASM:       mov (M1, 32) [[DSTUD]](0,0)<1> [[WORKUD]](0,0)<0;16,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](2,0)<1> [[WORKUD]](1,0)<0;16,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](4,0)<1> [[WORKUD]](2,0)<0;16,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](6,0)<1> [[WORKUD]](3,0)<0;16,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](8,0)<1> [[WORKUD]](4,0)<0;16,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](10,0)<1> [[WORKUD]](5,0)<0;16,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](12,0)<1> [[WORKUD]](6,0)<0;16,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](14,0)<1> [[WORKUD]](7,0)<0;16,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](16,0)<1> [[WORKUD]](8,0)<0;16,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](18,0)<1> [[WORKUD]](9,0)<0;16,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](20,0)<1> [[WORKUD]](10,0)<0;16,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](22,0)<1> [[WORKUD]](11,0)<0;16,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](24,0)<1> [[WORKUD]](12,0)<0;16,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](26,0)<1> [[WORKUD]](13,0)<0;16,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](28,0)<1> [[WORKUD]](14,0)<0;16,1>
; VISAASM-NEXT:  mov (M1, 32) [[DSTUD]](30,0)<1> [[WORKUD]](15,0)<0;16,1>
; VISAASM-NEXT:  lsc_store.ugm (M1, 32)  flat[{{.*}}]:a64  r:d32x4

define spir_kernel void @test_interleave_v8(ptr addrspace(1) %p) {
entry:
  %lid = call i16 @llvm.genx.GenISA.simdLaneId()
  %lid64 = zext i16 %lid to i64
  %in = getelementptr <8 x float>, ptr addrspace(1) %p, i64 %lid64
  %v = load <8 x float>, ptr addrspace(1) %in, align 32
  %vectorized_joint_reduction = call <8 x float> @llvm.genx.GenISA.WaveInterleave.v8f32(<8 x float> %v, i8 9, i32 4, i32 0)
  store <8 x float> %vectorized_joint_reduction, ptr addrspace(1) %in, align 32
  ret void
}

define spir_kernel void @test_shape_v2_s16(ptr addrspace(1) %p) {
entry:
  %lid = call i16 @llvm.genx.GenISA.simdLaneId()
  %lid64 = zext i16 %lid to i64
  %in = getelementptr <2 x float>, ptr addrspace(1) %p, i64 %lid64
  %v = load <2 x float>, ptr addrspace(1) %in, align 4
  %r = call <2 x float> @llvm.genx.GenISA.WaveInterleave.v2f32(<2 x float> %v, i8 9, i32 16, i32 0)
  store <2 x float> %r, ptr addrspace(1) %in, align 4
  ret void
}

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

define spir_kernel void @test_shape_v4_s16(ptr addrspace(1) %p) {
entry:
  %lid = call i16 @llvm.genx.GenISA.simdLaneId()
  %lid64 = zext i16 %lid to i64
  %in = getelementptr <4 x float>, ptr addrspace(1) %p, i64 %lid64
  %v = load <4 x float>, ptr addrspace(1) %in, align 4
  %r = call <4 x float> @llvm.genx.GenISA.WaveInterleave.v4f32(<4 x float> %v, i8 9, i32 16, i32 0)
  store <4 x float> %r, ptr addrspace(1) %in, align 4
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

define spir_kernel void @test_shape_v8_s16(ptr addrspace(1) %p) {
entry:
  %lid = call i16 @llvm.genx.GenISA.simdLaneId()
  %lid64 = zext i16 %lid to i64
  %in = getelementptr <8 x float>, ptr addrspace(1) %p, i64 %lid64
  %v = load <8 x float>, ptr addrspace(1) %in, align 4
  %r = call <8 x float> @llvm.genx.GenISA.WaveInterleave.v8f32(<8 x float> %v, i8 9, i32 16, i32 0)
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

define spir_kernel void @test_shape_v16_s16(ptr addrspace(1) %p) {
entry:
  %lid = call i16 @llvm.genx.GenISA.simdLaneId()
  %lid64 = zext i16 %lid to i64
  %in = getelementptr <16 x float>, ptr addrspace(1) %p, i64 %lid64
  %v = load <16 x float>, ptr addrspace(1) %in, align 4
  %r = call <16 x float> @llvm.genx.GenISA.WaveInterleave.v16f32(<16 x float> %v, i8 9, i32 16, i32 0)
  store <16 x float> %r, ptr addrspace(1) %in, align 4
  ret void
}

declare i16 @llvm.genx.GenISA.simdLaneId()
declare <8 x float> @llvm.genx.GenISA.WaveInterleave.v8f32(<8 x float>, i8, i32, i32)
declare <2 x float> @llvm.genx.GenISA.WaveInterleave.v2f32(<2 x float>, i8, i32, i32)
declare <4 x float> @llvm.genx.GenISA.WaveInterleave.v4f32(<4 x float>, i8, i32, i32)
declare <16 x float> @llvm.genx.GenISA.WaveInterleave.v16f32(<16 x float>, i8, i32, i32)

!igc.functions = !{!0, !3, !4, !5, !6, !7, !8, !9, !10, !11}
!0 = !{ptr @test_interleave_v8, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
!3 = !{ptr @test_shape_v2_s16, !1}
!4 = !{ptr @test_shape_v4_s8, !1}
!5 = !{ptr @test_shape_v4_s16, !1}
!6 = !{ptr @test_shape_v8_s8, !1}
!7 = !{ptr @test_shape_v8_s16, !1}
!8 = !{ptr @test_shape_v16_s2, !1}
!9 = !{ptr @test_shape_v16_s4, !1}
!10 = !{ptr @test_shape_v16_s8, !1}
!11 = !{ptr @test_shape_v16_s16, !1}
!IGCMetadata = !{!12}
!12 = !{!"ModuleMD", !13}
!13 = !{!"FuncMD", !16, !17, !19, !20, !22, !23, !25, !26, !28, !29, !31, !32, !34, !35, !37, !38, !40, !41, !43, !44}
!14 = !{!"argAllocMDList", !15}
!15 = !{!"argAllocMDListVec[0]", !46}
!16 = !{!"FuncMDMap[0]", ptr @test_interleave_v8}
!17 = !{!"FuncMDValue[0]", !18}
!18 = !{!"resAllocMD", !14}
!19 = !{!"FuncMDMap[1]", ptr @test_shape_v2_s16}
!20 = !{!"FuncMDValue[1]", !21}
!21 = !{!"resAllocMD", !14}
!22 = !{!"FuncMDMap[2]", ptr @test_shape_v4_s8}
!23 = !{!"FuncMDValue[2]", !24}
!24 = !{!"resAllocMD", !14}
!25 = !{!"FuncMDMap[3]", ptr @test_shape_v4_s16}
!26 = !{!"FuncMDValue[3]", !27}
!27 = !{!"resAllocMD", !14}
!28 = !{!"FuncMDMap[4]", ptr @test_shape_v8_s8}
!29 = !{!"FuncMDValue[4]", !30}
!30 = !{!"resAllocMD", !14}
!31 = !{!"FuncMDMap[5]", ptr @test_shape_v8_s16}
!32 = !{!"FuncMDValue[5]", !33}
!33 = !{!"resAllocMD", !14}
!34 = !{!"FuncMDMap[6]", ptr @test_shape_v16_s2}
!35 = !{!"FuncMDValue[6]", !36}
!36 = !{!"resAllocMD", !14}
!37 = !{!"FuncMDMap[7]", ptr @test_shape_v16_s4}
!38 = !{!"FuncMDValue[7]", !39}
!39 = !{!"resAllocMD", !14}
!40 = !{!"FuncMDMap[8]", ptr @test_shape_v16_s8}
!41 = !{!"FuncMDValue[8]", !42}
!42 = !{!"resAllocMD", !14}
!43 = !{!"FuncMDMap[9]", ptr @test_shape_v16_s16}
!44 = !{!"FuncMDValue[9]", !45}
!45 = !{!"resAllocMD", !14}
!46 = !{!"type", i32 0}
