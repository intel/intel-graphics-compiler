;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; REQUIRES: llvm-16-plus, regkeys
; RUN: igc_opt -S --opaque-pointers -platformbmg --igc-vectorizer -dce %s | FileCheck %s
; RUN: igc_opt -S --opaque-pointers -platformbmg --igc-vectorizer -dce -igc-emit-visa --regkey=DumpVISAASMToConsole=1 -simd-mode 16 %s -o /dev/null | FileCheck %s --check-prefix=VISA

; CHECK-LABEL: @permuted_cmp_reuse
; CHECK: [[CMP:%.*]] = fcmp olt <8 x float> %vx, %vy
; CHECK-DAG: [[E0:%.*]] = extractelement <8 x i1> [[CMP]], i32 0
; CHECK-DAG: [[E1:%.*]] = extractelement <8 x i1> [[CMP]], i32 1
; CHECK-DAG: [[E2:%.*]] = extractelement <8 x i1> [[CMP]], i32 2
; CHECK-DAG: [[E3:%.*]] = extractelement <8 x i1> [[CMP]], i32 3
; CHECK-DAG: [[E4:%.*]] = extractelement <8 x i1> [[CMP]], i32 4
; CHECK-DAG: [[E5:%.*]] = extractelement <8 x i1> [[CMP]], i32 5
; CHECK-DAG: [[E6:%.*]] = extractelement <8 x i1> [[CMP]], i32 6
; CHECK-DAG: [[E7:%.*]] = extractelement <8 x i1> [[CMP]], i32 7
; CHECK: [[SEL:%.*]] = select <8 x i1> [[CMP]], <8 x float> %vx, <8 x float> %vz
; CHECK: %s0 = select i1 [[E1]], float %x0, float %z0
; CHECK-NEXT: %s1 = select i1 [[E0]], float %x1, float %z1
; CHECK-NEXT: %s2 = select i1 [[E3]], float %x2, float %z2
; CHECK-NEXT: %s3 = select i1 [[E2]], float %x3, float %z3
; CHECK-NEXT: %s4 = select i1 [[E5]], float %x4, float %z4
; CHECK-NEXT: %s5 = select i1 [[E4]], float %x5, float %z5
; CHECK-NEXT: %s6 = select i1 [[E7]], float %x6, float %z6
; CHECK-NEXT: %s7 = select i1 [[E6]], float %x7, float %z7
; CHECK-NOT: select <8 x i1>
; CHECK: [[VEC:%.*]] = insertelement <8 x float> {{.*}}, float %s7, i32 7
; CHECK-NEXT: [[ADD:%.*]] = fadd <8 x float> [[VEC]], %vy
; CHECK-NEXT: store <8 x float> [[SEL]], ptr addrspace(1) %out, align 32
; CHECK-NEXT: store <8 x float> [[ADD]], ptr addrspace(1) %out2, align 32
; CHECK-NEXT: ret void

; VISA-LABEL: .kernel "permuted_cmp_reuse"
; VISA: cmp.lt (M1_NM, 8) [[VEC:P[0-9]+]] vx(0,0)<1;1,0> vy(0,0)<1;1,0>
; VISA-NEXT: mov (M1_NM, 1) [[B0:V[0-9]+]](0,0)<1> [[VEC]]
; VISA-NEXT: and (M1_NM, 1) [[B0]](0,0)<1> [[B0]](0,0)<0;1,0> 0x1:ud
; VISA-NEXT: cmp.ne (M1_NM, 16) [[E0:P[0-9]+]] [[B0]](0,0)<0;1,0> 0x0:ud
; VISA-NEXT: mov (M1_NM, 1) [[B1:V[0-9]+]](0,0)<1> [[VEC]]
; VISA-NEXT: and (M1_NM, 1) [[B1]](0,0)<1> [[B1]](0,0)<0;1,0> 0x2:ud
; VISA-NEXT: cmp.ne (M1_NM, 16) [[E1:P[0-9]+]] [[B1]](0,0)<0;1,0> 0x0:ud
; VISA-NEXT: mov (M1_NM, 1) [[B2:V[0-9]+]](0,0)<1> [[VEC]]
; VISA-NEXT: and (M1_NM, 1) [[B2]](0,0)<1> [[B2]](0,0)<0;1,0> 0x4:ud
; VISA-NEXT: cmp.ne (M1_NM, 16) [[E2:P[0-9]+]] [[B2]](0,0)<0;1,0> 0x0:ud
; VISA-NEXT: mov (M1_NM, 1) [[B3:V[0-9]+]](0,0)<1> [[VEC]]
; VISA-NEXT: and (M1_NM, 1) [[B3]](0,0)<1> [[B3]](0,0)<0;1,0> 0x8:ud
; VISA-NEXT: cmp.ne (M1_NM, 16) [[E3:P[0-9]+]] [[B3]](0,0)<0;1,0> 0x0:ud
; VISA-NEXT: mov (M1_NM, 1) [[B4:V[0-9]+]](0,0)<1> [[VEC]]
; VISA-NEXT: and (M1_NM, 1) [[B4]](0,0)<1> [[B4]](0,0)<0;1,0> 0x10:ud
; VISA-NEXT: cmp.ne (M1_NM, 16) [[E4:P[0-9]+]] [[B4]](0,0)<0;1,0> 0x0:ud
; VISA-NEXT: mov (M1_NM, 1) [[B5:V[0-9]+]](0,0)<1> [[VEC]]
; VISA-NEXT: and (M1_NM, 1) [[B5]](0,0)<1> [[B5]](0,0)<0;1,0> 0x20:ud
; VISA-NEXT: cmp.ne (M1_NM, 16) [[E5:P[0-9]+]] [[B5]](0,0)<0;1,0> 0x0:ud
; VISA-NEXT: mov (M1_NM, 1) [[B6:V[0-9]+]](0,0)<1> [[VEC]]
; VISA-NEXT: and (M1_NM, 1) [[B6]](0,0)<1> [[B6]](0,0)<0;1,0> 0x40:ud
; VISA-NEXT: cmp.ne (M1_NM, 16) [[E6:P[0-9]+]] [[B6]](0,0)<0;1,0> 0x0:ud
; VISA-NEXT: mov (M1_NM, 1) [[B7:V[0-9]+]](0,0)<1> [[VEC]]
; VISA-NEXT: and (M1_NM, 1) [[B7]](0,0)<1> [[B7]](0,0)<0;1,0> 0x80:ud
; VISA-NEXT: cmp.ne (M1_NM, 16) [[E7:P[0-9]+]] [[B7]](0,0)<0;1,0> 0x0:ud
; VISA: ([[VEC]]) sel (M1_NM, 8) vectorized_select(0,0)<1> vx(0,0)<1;1,0> vz(0,0)<1;1,0>
; VISA: ([[E1]]) sel (M1_NM, 1) s0(0,0)<1> {{vx\(0,0\)|x0\(0,0\)}}<0;1,0> {{vz\(0,0\)|z0\(0,0\)}}<0;1,0>
; VISA: ([[E0]]) sel (M1_NM, 1) s1(0,0)<1> {{vx\(0,1\)|x1\(0,0\)}}<0;1,0> {{vz\(0,1\)|z1\(0,0\)}}<0;1,0>
; VISA: ([[E3]]) sel (M1_NM, 1) s2(0,0)<1> {{vx\(0,2\)|x2\(0,0\)}}<0;1,0> {{vz\(0,2\)|z2\(0,0\)}}<0;1,0>
; VISA: ([[E2]]) sel (M1_NM, 1) s3(0,0)<1> {{vx\(0,3\)|x3\(0,0\)}}<0;1,0> {{vz\(0,3\)|z3\(0,0\)}}<0;1,0>
; VISA: ([[E5]]) sel (M1_NM, 1) s4(0,0)<1> {{vx\(0,4\)|x4\(0,0\)}}<0;1,0> {{vz\(0,4\)|z4\(0,0\)}}<0;1,0>
; VISA: ([[E4]]) sel (M1_NM, 1) s5(0,0)<1> {{vx\(0,5\)|x5\(0,0\)}}<0;1,0> {{vz\(0,5\)|z5\(0,0\)}}<0;1,0>
; VISA: ([[E7]]) sel (M1_NM, 1) s6(0,0)<1> {{vx\(0,6\)|x6\(0,0\)}}<0;1,0> {{vz\(0,6\)|z6\(0,0\)}}<0;1,0>
; VISA: ([[E6]]) sel (M1_NM, 1) s7(0,0)<1> {{vx\(0,7\)|x7\(0,0\)}}<0;1,0> {{vz\(0,7\)|z7\(0,0\)}}<0;1,0>

target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "spir64-unknown-unknown"

;==== permuted_cmp_reuse: igc_opt --igc-vectorizer -dce
; define spir_kernel void @permuted_cmp_reuse(ptr addrspace(1) align 32 %x, ptr addrspace(1) align 32 %y, ptr addrspace(1) align 32 %out, ptr addrspace(1) align 32 %z, ptr addrspace(1) align 32 %out2) {
; entry:
;   %vx = load <8 x float>, ptr addrspace(1) %x, align 32
;   %vy = load <8 x float>, ptr addrspace(1) %y, align 32
;   %vectorized_cmp = fcmp olt <8 x float> %vx, %vy
;   %vector_extract = extractelement <8 x i1> %vectorized_cmp, i32 0
;   %vector_extract1 = extractelement <8 x i1> %vectorized_cmp, i32 1
;   %vector_extract2 = extractelement <8 x i1> %vectorized_cmp, i32 2
;   %vector_extract3 = extractelement <8 x i1> %vectorized_cmp, i32 3
;   %vector_extract4 = extractelement <8 x i1> %vectorized_cmp, i32 4
;   %vector_extract5 = extractelement <8 x i1> %vectorized_cmp, i32 5
;   %vector_extract6 = extractelement <8 x i1> %vectorized_cmp, i32 6
;   %vector_extract7 = extractelement <8 x i1> %vectorized_cmp, i32 7
;   %vz = load <8 x float>, ptr addrspace(1) %z, align 32
;   %vectorized_select = select <8 x i1> %vectorized_cmp, <8 x float> %vx, <8 x float> %vz, !vectorized !18
;   %x0 = extractelement <8 x float> %vx, i64 0
;   %x1 = extractelement <8 x float> %vx, i64 1
;   %x2 = extractelement <8 x float> %vx, i64 2
;   %x3 = extractelement <8 x float> %vx, i64 3
;   %x4 = extractelement <8 x float> %vx, i64 4
;   %x5 = extractelement <8 x float> %vx, i64 5
;   %x6 = extractelement <8 x float> %vx, i64 6
;   %x7 = extractelement <8 x float> %vx, i64 7
;   %z0 = extractelement <8 x float> %vz, i64 0
;   %z1 = extractelement <8 x float> %vz, i64 1
;   %z2 = extractelement <8 x float> %vz, i64 2
;   %z3 = extractelement <8 x float> %vz, i64 3
;   %z4 = extractelement <8 x float> %vz, i64 4
;   %z5 = extractelement <8 x float> %vz, i64 5
;   %z6 = extractelement <8 x float> %vz, i64 6
;   %z7 = extractelement <8 x float> %vz, i64 7
;   %s0 = select i1 %vector_extract1, float %x0, float %z0
;   %s1 = select i1 %vector_extract, float %x1, float %z1
;   %s2 = select i1 %vector_extract3, float %x2, float %z2
;   %s3 = select i1 %vector_extract2, float %x3, float %z3
;   %s4 = select i1 %vector_extract5, float %x4, float %z4
;   %s5 = select i1 %vector_extract4, float %x5, float %z5
;   %s6 = select i1 %vector_extract7, float %x6, float %z6
;   %s7 = select i1 %vector_extract6, float %x7, float %z7
;   %vector23 = insertelement <8 x float> undef, float %s0, i32 0
;   %vector24 = insertelement <8 x float> %vector23, float %s1, i32 1
;   %vector25 = insertelement <8 x float> %vector24, float %s2, i32 2
;   %vector26 = insertelement <8 x float> %vector25, float %s3, i32 3
;   %vector27 = insertelement <8 x float> %vector26, float %s4, i32 4
;   %vector28 = insertelement <8 x float> %vector27, float %s5, i32 5
;   %vector29 = insertelement <8 x float> %vector28, float %s6, i32 6
;   %vector30 = insertelement <8 x float> %vector29, float %s7, i32 7
;   %vectorized_binary = fadd <8 x float> %vector30, %vy
;   store <8 x float> %vectorized_select, ptr addrspace(1) %out, align 32
;   store <8 x float> %vectorized_binary, ptr addrspace(1) %out2, align 32
;   ret void
; }
;
;==== permuted_cmp_reuse: full vISA (DumpVISAASMToConsole, BMG SIMD16)
; .version 4.2
;
; .kernel "permuted_cmp_reuse"
;
; /// VISA Predefined Variables
; // .decl V0 v_type=G v_name=%null
; // .decl V1 v_type=G v_name=%thread_x
; // .decl V2 v_type=G v_name=%thread_y
; // .decl V3 v_type=G v_name=%group_id_x
; // .decl V4 v_type=G v_name=%group_id_y
; // .decl V5 v_type=G v_name=%group_id_z
; // .decl V6 v_type=G v_name=%tsc
; // .decl V7 v_type=G v_name=%r0
; // .decl V8 v_type=G v_name=%arg
; // .decl V9 v_type=G v_name=%retval
; // .decl V10 v_type=G v_name=%sp
; // .decl V11 v_type=G v_name=%fp
; // .decl V12 v_type=G v_name=%hw_id
; // .decl V13 v_type=G v_name=%sr0
; // .decl V14 v_type=G v_name=%cr0
; // .decl V15 v_type=G v_name=%ce0
; // .decl V16 v_type=G v_name=%dbg0
; // .decl V17 v_type=G v_name=%color
; // .decl V18 v_type=G v_name=%impl_arg_buf_ptr
; // .decl V19 v_type=G v_name=%local_id_buf_ptr
; // .decl V20 v_type=G v_name=%msg0
; // .decl V21 v_type=G v_name=%scratchloc
; // .decl V22 v_type=G v_name=%global_timer
; // .decl T0 v_type=T v_name=%slm
; // .decl T1 v_type=T v_name=T1
; // .decl T2 v_type=T v_name=T2
; // .decl T3 v_type=T v_name=TSS
; // .decl T4 v_type=T v_name=%bss
; // .decl T5 v_type=T v_name=%scratch
;
; .decl R0 v_type=G type=d num_elts=16 align=wordx32
; .decl R0_0v v_type=G type=d num_elts=16 align=wordx32 alias=<%r0, 0>
; .decl x v_type=G type=uq num_elts=1 align=qword
; .decl y v_type=G type=uq num_elts=1 align=qword
; .decl out v_type=G type=uq num_elts=1 align=qword
; .decl z v_type=G type=uq num_elts=1 align=qword
; .decl out2 v_type=G type=uq num_elts=1 align=qword
; .decl vx v_type=G type=f num_elts=8 align=wordx32
; .decl x_0v v_type=G type=uq num_elts=1 align=wordx32
; .decl vy v_type=G type=f num_elts=8 align=wordx32
; .decl y_0v v_type=G type=uq num_elts=1 align=wordx32
; .decl V0032 v_type=G type=ud num_elts=1 align=dword
; .decl V0033 v_type=G type=ud num_elts=1 align=dword
; .decl V0034 v_type=G type=ud num_elts=1 align=dword
; .decl V0035 v_type=G type=ud num_elts=1 align=dword
; .decl V0036 v_type=G type=ud num_elts=1 align=dword
; .decl V0037 v_type=G type=ud num_elts=1 align=dword
; .decl V0038 v_type=G type=ud num_elts=1 align=dword
; .decl V0039 v_type=G type=ud num_elts=1 align=dword
; .decl vz v_type=G type=f num_elts=8 align=wordx32
; .decl z_0v v_type=G type=uq num_elts=1 align=wordx32
; .decl vectorized_select v_type=G type=f num_elts=8 align=wordx64
; .decl x0 v_type=G type=f num_elts=1 align=dword
; .decl x1 v_type=G type=f num_elts=1 align=dword
; .decl x2 v_type=G type=f num_elts=1 align=dword
; .decl x3 v_type=G type=f num_elts=1 align=dword
; .decl x4 v_type=G type=f num_elts=1 align=dword
; .decl x5 v_type=G type=f num_elts=1 align=dword
; .decl x6 v_type=G type=f num_elts=1 align=dword
; .decl x7 v_type=G type=f num_elts=1 align=dword
; .decl z0 v_type=G type=f num_elts=1 align=dword
; .decl z1 v_type=G type=f num_elts=1 align=dword
; .decl z2 v_type=G type=f num_elts=1 align=dword
; .decl z3 v_type=G type=f num_elts=1 align=dword
; .decl z4 v_type=G type=f num_elts=1 align=dword
; .decl z5 v_type=G type=f num_elts=1 align=dword
; .decl z6 v_type=G type=f num_elts=1 align=dword
; .decl z7 v_type=G type=f num_elts=1 align=dword
; .decl s0 v_type=G type=f num_elts=1 align=dword
; .decl s1 v_type=G type=f num_elts=1 align=dword
; .decl s2 v_type=G type=f num_elts=1 align=dword
; .decl s3 v_type=G type=f num_elts=1 align=dword
; .decl s4 v_type=G type=f num_elts=1 align=dword
; .decl s5 v_type=G type=f num_elts=1 align=dword
; .decl s6 v_type=G type=f num_elts=1 align=dword
; .decl s7 v_type=G type=f num_elts=1 align=dword
; .decl vector23 v_type=G type=f num_elts=8 align=dword
; .decl vectorized_binary v_type=G type=f num_elts=8 align=wordx64
; .decl out_0v v_type=G type=uq num_elts=1 align=wordx32
; .decl out2_0v v_type=G type=uq num_elts=1 align=wordx32
; .decl P1 v_type=P num_elts=8
; .decl P2 v_type=P num_elts=16
; .decl P3 v_type=P num_elts=16
; .decl P4 v_type=P num_elts=16
; .decl P5 v_type=P num_elts=16
; .decl P6 v_type=P num_elts=16
; .decl P7 v_type=P num_elts=16
; .decl P8 v_type=P num_elts=16
; .decl P9 v_type=P num_elts=16
; .decl S0 v_type=S num_elts=1 v_name=S000
; .decl T6 v_type=T num_elts=1 v_name=T006
; .input x offset=0 size=8
; .input y offset=8 size=8
; .input out offset=16 size=8
; .input z offset=24 size=8
; .input out2 offset=32 size=8
; .kernel_attr Target="3d"
; .kernel_attr SimdSize=16
;
; .function "_main_0"
; _main_0:
;     mov (M1_NM, 1) x_0v(0,0)<1> x(0,0)<0;1,0>                                    /// $1
;     lsc_load.ugm (M1_NM, 1)  vx:d32x8t  flat[x_0v]:a64                           /// $2
;     mov (M1_NM, 1) y_0v(0,0)<1> y(0,0)<0;1,0>                                    /// $3
;     lsc_load.ugm (M1_NM, 1)  vy:d32x8t  flat[y_0v]:a64                           /// $4
;     cmp.lt (M1_NM, 8) P1 vx(0,0)<1;1,0> vy(0,0)<1;1,0>                           /// $5
;     mov (M1_NM, 1) V0032(0,0)<1> P1                                              /// $6
;     and (M1_NM, 1) V0032(0,0)<1> V0032(0,0)<0;1,0> 0x1:ud                        /// $7
;     cmp.ne (M1_NM, 16) P2 V0032(0,0)<0;1,0> 0x0:ud                               /// $8
;     mov (M1_NM, 1) V0033(0,0)<1> P1                                              /// $9
;     and (M1_NM, 1) V0033(0,0)<1> V0033(0,0)<0;1,0> 0x2:ud                        /// $10
;     cmp.ne (M1_NM, 16) P3 V0033(0,0)<0;1,0> 0x0:ud                               /// $11
;     mov (M1_NM, 1) V0034(0,0)<1> P1                                              /// $12
;     and (M1_NM, 1) V0034(0,0)<1> V0034(0,0)<0;1,0> 0x4:ud                        /// $13
;     cmp.ne (M1_NM, 16) P4 V0034(0,0)<0;1,0> 0x0:ud                               /// $14
;     mov (M1_NM, 1) V0035(0,0)<1> P1                                              /// $15
;     and (M1_NM, 1) V0035(0,0)<1> V0035(0,0)<0;1,0> 0x8:ud                        /// $16
;     cmp.ne (M1_NM, 16) P5 V0035(0,0)<0;1,0> 0x0:ud                               /// $17
;     mov (M1_NM, 1) V0036(0,0)<1> P1                                              /// $18
;     and (M1_NM, 1) V0036(0,0)<1> V0036(0,0)<0;1,0> 0x10:ud                       /// $19
;     cmp.ne (M1_NM, 16) P6 V0036(0,0)<0;1,0> 0x0:ud                               /// $20
;     mov (M1_NM, 1) V0037(0,0)<1> P1                                              /// $21
;     and (M1_NM, 1) V0037(0,0)<1> V0037(0,0)<0;1,0> 0x20:ud                       /// $22
;     cmp.ne (M1_NM, 16) P7 V0037(0,0)<0;1,0> 0x0:ud                               /// $23
;     mov (M1_NM, 1) V0038(0,0)<1> P1                                              /// $24
;     and (M1_NM, 1) V0038(0,0)<1> V0038(0,0)<0;1,0> 0x40:ud                       /// $25
;     cmp.ne (M1_NM, 16) P8 V0038(0,0)<0;1,0> 0x0:ud                               /// $26
;     mov (M1_NM, 1) V0039(0,0)<1> P1                                              /// $27
;     and (M1_NM, 1) V0039(0,0)<1> V0039(0,0)<0;1,0> 0x80:ud                       /// $28
;     cmp.ne (M1_NM, 16) P9 V0039(0,0)<0;1,0> 0x0:ud                               /// $29
;     mov (M1_NM, 1) z_0v(0,0)<1> z(0,0)<0;1,0>                                    /// $30
;     lsc_load.ugm (M1_NM, 1)  vz:d32x8t  flat[z_0v]:a64                           /// $31
;     (P1) sel (M1_NM, 8) vectorized_select(0,0)<1> vx(0,0)<1;1,0> vz(0,0)<1;1,0>  /// $32
;     mov (M1_NM, 1) x0(0,0)<1> vx(0,0)<0;1,0>                                     /// $33
;     mov (M1_NM, 1) x1(0,0)<1> vx(0,1)<0;1,0>                                     /// $34
;     mov (M1_NM, 1) x2(0,0)<1> vx(0,2)<0;1,0>                                     /// $35
;     mov (M1_NM, 1) x3(0,0)<1> vx(0,3)<0;1,0>                                     /// $36
;     mov (M1_NM, 1) x4(0,0)<1> vx(0,4)<0;1,0>                                     /// $37
;     mov (M1_NM, 1) x5(0,0)<1> vx(0,5)<0;1,0>                                     /// $38
;     mov (M1_NM, 1) x6(0,0)<1> vx(0,6)<0;1,0>                                     /// $39
;     mov (M1_NM, 1) x7(0,0)<1> vx(0,7)<0;1,0>                                     /// $40
;     mov (M1_NM, 1) z0(0,0)<1> vz(0,0)<0;1,0>                                     /// $41
;     mov (M1_NM, 1) z1(0,0)<1> vz(0,1)<0;1,0>                                     /// $42
;     mov (M1_NM, 1) z2(0,0)<1> vz(0,2)<0;1,0>                                     /// $43
;     mov (M1_NM, 1) z3(0,0)<1> vz(0,3)<0;1,0>                                     /// $44
;     mov (M1_NM, 1) z4(0,0)<1> vz(0,4)<0;1,0>                                     /// $45
;     mov (M1_NM, 1) z5(0,0)<1> vz(0,5)<0;1,0>                                     /// $46
;     mov (M1_NM, 1) z6(0,0)<1> vz(0,6)<0;1,0>                                     /// $47
;     mov (M1_NM, 1) z7(0,0)<1> vz(0,7)<0;1,0>                                     /// $48
;     (P3) sel (M1_NM, 1) s0(0,0)<1> x0(0,0)<0;1,0> z0(0,0)<0;1,0>                 /// $49
;     (P2) sel (M1_NM, 1) s1(0,0)<1> x1(0,0)<0;1,0> z1(0,0)<0;1,0>                 /// $50
;     (P5) sel (M1_NM, 1) s2(0,0)<1> x2(0,0)<0;1,0> z2(0,0)<0;1,0>                 /// $51
;     (P4) sel (M1_NM, 1) s3(0,0)<1> x3(0,0)<0;1,0> z3(0,0)<0;1,0>                 /// $52
;     (P7) sel (M1_NM, 1) s4(0,0)<1> x4(0,0)<0;1,0> z4(0,0)<0;1,0>                 /// $53
;     (P6) sel (M1_NM, 1) s5(0,0)<1> x5(0,0)<0;1,0> z5(0,0)<0;1,0>                 /// $54
;     (P9) sel (M1_NM, 1) s6(0,0)<1> x6(0,0)<0;1,0> z6(0,0)<0;1,0>                 /// $55
;     (P8) sel (M1_NM, 1) s7(0,0)<1> x7(0,0)<0;1,0> z7(0,0)<0;1,0>                 /// $56
;     mov (M1_NM, 1) vector23(0,0)<1> s0(0,0)<0;1,0>                               /// $57
;     mov (M1_NM, 1) vector23(0,1)<1> s1(0,0)<0;1,0>                               /// $58
;     mov (M1_NM, 1) vector23(0,2)<1> s2(0,0)<0;1,0>                               /// $59
;     mov (M1_NM, 1) vector23(0,3)<1> s3(0,0)<0;1,0>                               /// $60
;     mov (M1_NM, 1) vector23(0,4)<1> s4(0,0)<0;1,0>                               /// $61
;     mov (M1_NM, 1) vector23(0,5)<1> s5(0,0)<0;1,0>                               /// $62
;     mov (M1_NM, 1) vector23(0,6)<1> s6(0,0)<0;1,0>                               /// $63
;     mov (M1_NM, 1) vector23(0,7)<1> s7(0,0)<0;1,0>                               /// $64
;     add (M1_NM, 8) vectorized_binary(0,0)<1> vector23(0,0)<1;1,0> vy(0,0)<1;1,0> /// $65
;     mov (M1_NM, 1) out_0v(0,0)<1> out(0,0)<0;1,0>                                /// $66
;     lsc_store.ugm (M1_NM, 1)  flat[out_0v]:a64  vectorized_select:d32x8t         /// $67
;     mov (M1_NM, 1) out2_0v(0,0)<1> out2(0,0)<0;1,0>                              /// $68
;     lsc_store.ugm (M1_NM, 1)  flat[out2_0v]:a64  vectorized_binary:d32x8t        /// $69
;     ret (M1, 1)                                                                  /// $70
;
; //Platform: XE2
; //Build option: "-enableUnsafeCP_DF -wideMulMadOpsEn -enableCoalesceScalarMoves -supportLSCImmScale 0 -samplerHeaderWA -enablePreemptionR0Only -noStitchExternFunc -emitCrossThreadOffR0Reloc -abortOnSpill 4 -enableBundleCR 3 -freqBasedSpillCost 8 -freqBasedSpillCostFunc 1 -boundsChecking -nopresched -nodpsendreorder -PVCSendWARWA -dumpcommonisa -isaasmToConsole -printHexFloatInAsm -noverifyCISA -enableHalfLSC -partialInt64 -activeThreadsOnlyBarrier -GRFBumpUpNumber 2 "
;==== end of permuted_cmp_reuse dumps

define spir_kernel void @permuted_cmp_reuse(ptr addrspace(1) align 32 %x, ptr addrspace(1) align 32 %y, ptr addrspace(1) align 32 %out, ptr addrspace(1) align 32 %z, ptr addrspace(1) align 32 %out2) {
entry:
  %vx = load <8 x float>, ptr addrspace(1) %x, align 32
  %vy = load <8 x float>, ptr addrspace(1) %y, align 32
  %vz = load <8 x float>, ptr addrspace(1) %z, align 32
  %x0 = extractelement <8 x float> %vx, i64 0
  %y0 = extractelement <8 x float> %vy, i64 0
  %z0 = extractelement <8 x float> %vz, i64 0
  %x1 = extractelement <8 x float> %vx, i64 1
  %y1 = extractelement <8 x float> %vy, i64 1
  %z1 = extractelement <8 x float> %vz, i64 1
  %x2 = extractelement <8 x float> %vx, i64 2
  %y2 = extractelement <8 x float> %vy, i64 2
  %z2 = extractelement <8 x float> %vz, i64 2
  %x3 = extractelement <8 x float> %vx, i64 3
  %y3 = extractelement <8 x float> %vy, i64 3
  %z3 = extractelement <8 x float> %vz, i64 3
  %x4 = extractelement <8 x float> %vx, i64 4
  %y4 = extractelement <8 x float> %vy, i64 4
  %z4 = extractelement <8 x float> %vz, i64 4
  %x5 = extractelement <8 x float> %vx, i64 5
  %y5 = extractelement <8 x float> %vy, i64 5
  %z5 = extractelement <8 x float> %vz, i64 5
  %x6 = extractelement <8 x float> %vx, i64 6
  %y6 = extractelement <8 x float> %vy, i64 6
  %z6 = extractelement <8 x float> %vz, i64 6
  %x7 = extractelement <8 x float> %vx, i64 7
  %y7 = extractelement <8 x float> %vy, i64 7
  %z7 = extractelement <8 x float> %vz, i64 7
  %c0 = fcmp olt float %x0, %y0
  %c1 = fcmp olt float %x1, %y1
  %c2 = fcmp olt float %x2, %y2
  %c3 = fcmp olt float %x3, %y3
  %c4 = fcmp olt float %x4, %y4
  %c5 = fcmp olt float %x5, %y5
  %c6 = fcmp olt float %x6, %y6
  %c7 = fcmp olt float %x7, %y7
  %a0 = select i1 %c0, float %x0, float %z0
  %a1 = select i1 %c1, float %x1, float %z1
  %a2 = select i1 %c2, float %x2, float %z2
  %a3 = select i1 %c3, float %x3, float %z3
  %a4 = select i1 %c4, float %x4, float %z4
  %a5 = select i1 %c5, float %x5, float %z5
  %a6 = select i1 %c6, float %x6, float %z6
  %a7 = select i1 %c7, float %x7, float %z7
  %s0 = select i1 %c1, float %x0, float %z0
  %s1 = select i1 %c0, float %x1, float %z1
  %s2 = select i1 %c3, float %x2, float %z2
  %s3 = select i1 %c2, float %x3, float %z3
  %s4 = select i1 %c5, float %x4, float %z4
  %s5 = select i1 %c4, float %x5, float %z5
  %s6 = select i1 %c7, float %x6, float %z6
  %s7 = select i1 %c6, float %x7, float %z7
  %b0 = fadd float %s0, %y0
  %b1 = fadd float %s1, %y1
  %b2 = fadd float %s2, %y2
  %b3 = fadd float %s3, %y3
  %b4 = fadd float %s4, %y4
  %b5 = fadd float %s5, %y5
  %b6 = fadd float %s6, %y6
  %b7 = fadd float %s7, %y7
  %ia0 = insertelement <8 x float> poison, float %a0, i64 0
  %ia1 = insertelement <8 x float> %ia0, float %a1, i64 1
  %ia2 = insertelement <8 x float> %ia1, float %a2, i64 2
  %ia3 = insertelement <8 x float> %ia2, float %a3, i64 3
  %ia4 = insertelement <8 x float> %ia3, float %a4, i64 4
  %ia5 = insertelement <8 x float> %ia4, float %a5, i64 5
  %ia6 = insertelement <8 x float> %ia5, float %a6, i64 6
  %ia7 = insertelement <8 x float> %ia6, float %a7, i64 7
  store <8 x float> %ia7, ptr addrspace(1) %out, align 32
  %ib0 = insertelement <8 x float> poison, float %b0, i64 0
  %ib1 = insertelement <8 x float> %ib0, float %b1, i64 1
  %ib2 = insertelement <8 x float> %ib1, float %b2, i64 2
  %ib3 = insertelement <8 x float> %ib2, float %b3, i64 3
  %ib4 = insertelement <8 x float> %ib3, float %b4, i64 4
  %ib5 = insertelement <8 x float> %ib4, float %b5, i64 5
  %ib6 = insertelement <8 x float> %ib5, float %b6, i64 6
  %ib7 = insertelement <8 x float> %ib6, float %b7, i64 7
  store <8 x float> %ib7, ptr addrspace(1) %out2, align 32
  ret void
}

!igc.functions = !{!0}
!0 = !{ptr @permuted_cmp_reuse, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
!4 = !{!"requiredSubGroupSize", i32 16}
!5 = !{!"FuncMDValue[0]", !4, !9}
!6 = !{!"FuncMDMap[0]", ptr @permuted_cmp_reuse}
!7 = !{!"FuncMD", !6, !5}
!8 = !{!"ModuleMD", !7}
!IGCMetadata = !{!8}
!9 = !{!"resAllocMD", !10}
!10 = !{!"argAllocMDList", !14, !15, !16, !17, !18}
!11 = !{!"type", i32 0}
!12 = !{!"extensionType", i32 -1}
!13 = !{!"indexType", i32 -1}
!14 = !{!"argAllocMDListVec[0]", !11, !12, !13}
!15 = !{!"argAllocMDListVec[1]", !11, !12, !13}
!16 = !{!"argAllocMDListVec[2]", !11, !12, !13}
!17 = !{!"argAllocMDListVec[3]", !11, !12, !13}
!18 = !{!"argAllocMDListVec[4]", !11, !12, !13}
