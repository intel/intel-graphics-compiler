;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; REQUIRES: regkeys, llvm-16-plus
; RUN: igc_opt -S --opaque-pointers -platformbmg --igc-vectorizer -dce %s | FileCheck %s --check-prefix=VEC
; RUN: igc_opt -S --opaque-pointers -platformbmg --igc-vectorizer -dce -igc-legalization -preserve-nan -dce -igc-emit-visa --regkey=DumpVISAASMToConsole=1 -simd-mode 16 %s -o /dev/null | FileCheck %s --check-prefix=VISA

; VEC-LABEL: @permuted_cmp_ult
; VEC-NOT: fcmp {{.*}} <8 x float>
; VEC: fcmp ult float %x0, %y0
; VEC-NOT: fcmp {{.*}} <8 x float>
; VEC-LABEL: @permuted_cmp_uno
; VEC-NOT: fcmp {{.*}} <8 x float>
; VEC: fcmp uno float %x0, %y0
; VEC-NOT: fcmp {{.*}} <8 x float>

; VISA-LABEL: .kernel "permuted_cmp_ult"
; VISA: cmp.ge (M1_NM, 16) [[C0:P[0-9]+]] {{vx\(0,0\)|x0\(0,0\)}}<0;1,0> {{vy\(0,0\)|y0\(0,0\)}}<0;1,0>
; VISA: cmp.ge (M1_NM, 16) [[C1:P[0-9]+]] {{vx\(0,1\)|x1\(0,0\)}}<0;1,0> {{vy\(0,1\)|y1\(0,0\)}}<0;1,0>
; VISA: cmp.ge (M1_NM, 16) [[C2:P[0-9]+]] {{vx\(0,2\)|x2\(0,0\)}}<0;1,0> {{vy\(0,2\)|y2\(0,0\)}}<0;1,0>
; VISA: cmp.ge (M1_NM, 16) [[C3:P[0-9]+]] {{vx\(0,3\)|x3\(0,0\)}}<0;1,0> {{vy\(0,3\)|y3\(0,0\)}}<0;1,0>
; VISA: cmp.ge (M1_NM, 16) [[C4:P[0-9]+]] {{vx\(0,4\)|x4\(0,0\)}}<0;1,0> {{vy\(0,4\)|y4\(0,0\)}}<0;1,0>
; VISA: cmp.ge (M1_NM, 16) [[C5:P[0-9]+]] {{vx\(0,5\)|x5\(0,0\)}}<0;1,0> {{vy\(0,5\)|y5\(0,0\)}}<0;1,0>
; VISA: cmp.ge (M1_NM, 16) [[C6:P[0-9]+]] {{vx\(0,6\)|x6\(0,0\)}}<0;1,0> {{vy\(0,6\)|y6\(0,0\)}}<0;1,0>
; VISA: cmp.ge (M1_NM, 16) [[C7:P[0-9]+]] {{vx\(0,7\)|x7\(0,0\)}}<0;1,0> {{vy\(0,7\)|y7\(0,0\)}}<0;1,0>
; VISA: ([[C1]]) sel (M1_NM, 1) s0(0,0)<1> {{vz\(0,0\)|z0\(0,0\)}}<0;1,0> {{vx\(0,0\)|x0\(0,0\)}}<0;1,0>
; VISA: ([[C0]]) sel (M1_NM, 1) s1(0,0)<1> {{vz\(0,1\)|z1\(0,0\)}}<0;1,0> {{vx\(0,1\)|x1\(0,0\)}}<0;1,0>
; VISA: ([[C3]]) sel (M1_NM, 1) s2(0,0)<1> {{vz\(0,2\)|z2\(0,0\)}}<0;1,0> {{vx\(0,2\)|x2\(0,0\)}}<0;1,0>
; VISA: ([[C2]]) sel (M1_NM, 1) s3(0,0)<1> {{vz\(0,3\)|z3\(0,0\)}}<0;1,0> {{vx\(0,3\)|x3\(0,0\)}}<0;1,0>
; VISA: ([[C5]]) sel (M1_NM, 1) s4(0,0)<1> {{vz\(0,4\)|z4\(0,0\)}}<0;1,0> {{vx\(0,4\)|x4\(0,0\)}}<0;1,0>
; VISA: ([[C4]]) sel (M1_NM, 1) s5(0,0)<1> {{vz\(0,5\)|z5\(0,0\)}}<0;1,0> {{vx\(0,5\)|x5\(0,0\)}}<0;1,0>
; VISA: ([[C7]]) sel (M1_NM, 1) s6(0,0)<1> {{vz\(0,6\)|z6\(0,0\)}}<0;1,0> {{vx\(0,6\)|x6\(0,0\)}}<0;1,0>
; VISA: ([[C6]]) sel (M1_NM, 1) s7(0,0)<1> {{vz\(0,7\)|z7\(0,0\)}}<0;1,0> {{vx\(0,7\)|x7\(0,0\)}}<0;1,0>
; VISA-LABEL: .kernel "permuted_cmp_uno"
; VISA: cmp.ne (M1_NM, 16) [[Y0:P[0-9]+]] {{vy\(0,0\)|y0\(0,0\)}}<0;1,0> {{vy\(0,0\)|y0\(0,0\)}}<0;1,0>
; VISA-NEXT: cmp.ne (M1_NM, 16) [[U0:P[0-9]+]] {{vx\(0,0\)|x0\(0,0\)}}<0;1,0> {{vx\(0,0\)|x0\(0,0\)}}<0;1,0>
; VISA-NEXT: or (M1_NM, 16) [[U0]] [[U0]] [[Y0]]
; VISA: cmp.ne (M1_NM, 16) [[Y1:P[0-9]+]] {{vy\(0,1\)|y1\(0,0\)}}<0;1,0> {{vy\(0,1\)|y1\(0,0\)}}<0;1,0>
; VISA-NEXT: cmp.ne (M1_NM, 16) [[U1:P[0-9]+]] {{vx\(0,1\)|x1\(0,0\)}}<0;1,0> {{vx\(0,1\)|x1\(0,0\)}}<0;1,0>
; VISA-NEXT: or (M1_NM, 16) [[U1]] [[U1]] [[Y1]]
; VISA: cmp.ne (M1_NM, 16) [[Y2:P[0-9]+]] {{vy\(0,2\)|y2\(0,0\)}}<0;1,0> {{vy\(0,2\)|y2\(0,0\)}}<0;1,0>
; VISA-NEXT: cmp.ne (M1_NM, 16) [[U2:P[0-9]+]] {{vx\(0,2\)|x2\(0,0\)}}<0;1,0> {{vx\(0,2\)|x2\(0,0\)}}<0;1,0>
; VISA-NEXT: or (M1_NM, 16) [[U2]] [[U2]] [[Y2]]
; VISA: cmp.ne (M1_NM, 16) [[Y3:P[0-9]+]] {{vy\(0,3\)|y3\(0,0\)}}<0;1,0> {{vy\(0,3\)|y3\(0,0\)}}<0;1,0>
; VISA-NEXT: cmp.ne (M1_NM, 16) [[U3:P[0-9]+]] {{vx\(0,3\)|x3\(0,0\)}}<0;1,0> {{vx\(0,3\)|x3\(0,0\)}}<0;1,0>
; VISA-NEXT: or (M1_NM, 16) [[U3]] [[U3]] [[Y3]]
; VISA: cmp.ne (M1_NM, 16) [[Y4:P[0-9]+]] {{vy\(0,4\)|y4\(0,0\)}}<0;1,0> {{vy\(0,4\)|y4\(0,0\)}}<0;1,0>
; VISA-NEXT: cmp.ne (M1_NM, 16) [[U4:P[0-9]+]] {{vx\(0,4\)|x4\(0,0\)}}<0;1,0> {{vx\(0,4\)|x4\(0,0\)}}<0;1,0>
; VISA-NEXT: or (M1_NM, 16) [[U4]] [[U4]] [[Y4]]
; VISA: cmp.ne (M1_NM, 16) [[Y5:P[0-9]+]] {{vy\(0,5\)|y5\(0,0\)}}<0;1,0> {{vy\(0,5\)|y5\(0,0\)}}<0;1,0>
; VISA-NEXT: cmp.ne (M1_NM, 16) [[U5:P[0-9]+]] {{vx\(0,5\)|x5\(0,0\)}}<0;1,0> {{vx\(0,5\)|x5\(0,0\)}}<0;1,0>
; VISA-NEXT: or (M1_NM, 16) [[U5]] [[U5]] [[Y5]]
; VISA: cmp.ne (M1_NM, 16) [[Y6:P[0-9]+]] {{vy\(0,6\)|y6\(0,0\)}}<0;1,0> {{vy\(0,6\)|y6\(0,0\)}}<0;1,0>
; VISA-NEXT: cmp.ne (M1_NM, 16) [[U6:P[0-9]+]] {{vx\(0,6\)|x6\(0,0\)}}<0;1,0> {{vx\(0,6\)|x6\(0,0\)}}<0;1,0>
; VISA-NEXT: or (M1_NM, 16) [[U6]] [[U6]] [[Y6]]
; VISA: cmp.ne (M1_NM, 16) [[Y7:P[0-9]+]] {{vy\(0,7\)|y7\(0,0\)}}<0;1,0> {{vy\(0,7\)|y7\(0,0\)}}<0;1,0>
; VISA-NEXT: cmp.ne (M1_NM, 16) [[U7:P[0-9]+]] {{vx\(0,7\)|x7\(0,0\)}}<0;1,0> {{vx\(0,7\)|x7\(0,0\)}}<0;1,0>
; VISA-NEXT: or (M1_NM, 16) [[U7]] [[U7]] [[Y7]]
; VISA: ([[U1]]) sel (M1_NM, 1) s0(0,0)<1> {{vx\(0,0\)|x0\(0,0\)}}<0;1,0> {{vz\(0,0\)|z0\(0,0\)}}<0;1,0>
; VISA: ([[U0]]) sel (M1_NM, 1) s1(0,0)<1> {{vx\(0,1\)|x1\(0,0\)}}<0;1,0> {{vz\(0,1\)|z1\(0,0\)}}<0;1,0>
; VISA: ([[U3]]) sel (M1_NM, 1) s2(0,0)<1> {{vx\(0,2\)|x2\(0,0\)}}<0;1,0> {{vz\(0,2\)|z2\(0,0\)}}<0;1,0>
; VISA: ([[U2]]) sel (M1_NM, 1) s3(0,0)<1> {{vx\(0,3\)|x3\(0,0\)}}<0;1,0> {{vz\(0,3\)|z3\(0,0\)}}<0;1,0>
; VISA: ([[U5]]) sel (M1_NM, 1) s4(0,0)<1> {{vx\(0,4\)|x4\(0,0\)}}<0;1,0> {{vz\(0,4\)|z4\(0,0\)}}<0;1,0>
; VISA: ([[U4]]) sel (M1_NM, 1) s5(0,0)<1> {{vx\(0,5\)|x5\(0,0\)}}<0;1,0> {{vz\(0,5\)|z5\(0,0\)}}<0;1,0>
; VISA: ([[U7]]) sel (M1_NM, 1) s6(0,0)<1> {{vx\(0,6\)|x6\(0,0\)}}<0;1,0> {{vz\(0,6\)|z6\(0,0\)}}<0;1,0>
; VISA: ([[U6]]) sel (M1_NM, 1) s7(0,0)<1> {{vx\(0,7\)|x7\(0,0\)}}<0;1,0> {{vz\(0,7\)|z7\(0,0\)}}<0;1,0>

target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "spir64-unknown-unknown"

;==== permuted_cmp_ult: igc_opt --igc-vectorizer -dce
; define spir_kernel void @permuted_cmp_ult(ptr addrspace(1) align 32 %x, ptr addrspace(1) align 32 %y, ptr addrspace(1) align 32 %out, ptr addrspace(1) align 32 %z, ptr addrspace(1) align 32 %out2) {
; entry:
;   %vx = load <8 x float>, ptr addrspace(1) %x, align 32
;   %vy = load <8 x float>, ptr addrspace(1) %y, align 32
;   %vz = load <8 x float>, ptr addrspace(1) %z, align 32
;   %x0 = extractelement <8 x float> %vx, i64 0
;   %x1 = extractelement <8 x float> %vx, i64 1
;   %x2 = extractelement <8 x float> %vx, i64 2
;   %x3 = extractelement <8 x float> %vx, i64 3
;   %x4 = extractelement <8 x float> %vx, i64 4
;   %x5 = extractelement <8 x float> %vx, i64 5
;   %x6 = extractelement <8 x float> %vx, i64 6
;   %x7 = extractelement <8 x float> %vx, i64 7
;   %y0 = extractelement <8 x float> %vy, i64 0
;   %y1 = extractelement <8 x float> %vy, i64 1
;   %y2 = extractelement <8 x float> %vy, i64 2
;   %y3 = extractelement <8 x float> %vy, i64 3
;   %y4 = extractelement <8 x float> %vy, i64 4
;   %y5 = extractelement <8 x float> %vy, i64 5
;   %y6 = extractelement <8 x float> %vy, i64 6
;   %y7 = extractelement <8 x float> %vy, i64 7
;   %z0 = extractelement <8 x float> %vz, i64 0
;   %z1 = extractelement <8 x float> %vz, i64 1
;   %z2 = extractelement <8 x float> %vz, i64 2
;   %z3 = extractelement <8 x float> %vz, i64 3
;   %z4 = extractelement <8 x float> %vz, i64 4
;   %z5 = extractelement <8 x float> %vz, i64 5
;   %z6 = extractelement <8 x float> %vz, i64 6
;   %z7 = extractelement <8 x float> %vz, i64 7
;   %c0 = fcmp ult float %x0, %y0
;   %c1 = fcmp ult float %x1, %y1
;   %c2 = fcmp ult float %x2, %y2
;   %c3 = fcmp ult float %x3, %y3
;   %c4 = fcmp ult float %x4, %y4
;   %c5 = fcmp ult float %x5, %y5
;   %c6 = fcmp ult float %x6, %y6
;   %c7 = fcmp ult float %x7, %y7
;   %a0 = select i1 %c0, float %x0, float %z0
;   %a1 = select i1 %c1, float %x1, float %z1
;   %a2 = select i1 %c2, float %x2, float %z2
;   %a3 = select i1 %c3, float %x3, float %z3
;   %a4 = select i1 %c4, float %x4, float %z4
;   %a5 = select i1 %c5, float %x5, float %z5
;   %a6 = select i1 %c6, float %x6, float %z6
;   %a7 = select i1 %c7, float %x7, float %z7
;   %s0 = select i1 %c1, float %x0, float %z0
;   %s1 = select i1 %c0, float %x1, float %z1
;   %s2 = select i1 %c3, float %x2, float %z2
;   %s3 = select i1 %c2, float %x3, float %z3
;   %s4 = select i1 %c5, float %x4, float %z4
;   %s5 = select i1 %c4, float %x5, float %z5
;   %s6 = select i1 %c7, float %x6, float %z6
;   %s7 = select i1 %c6, float %x7, float %z7
;   %vector16 = insertelement <8 x float> undef, float %s0, i32 0
;   %vector17 = insertelement <8 x float> %vector16, float %s1, i32 1
;   %vector18 = insertelement <8 x float> %vector17, float %s2, i32 2
;   %vector19 = insertelement <8 x float> %vector18, float %s3, i32 3
;   %vector20 = insertelement <8 x float> %vector19, float %s4, i32 4
;   %vector21 = insertelement <8 x float> %vector20, float %s5, i32 5
;   %vector22 = insertelement <8 x float> %vector21, float %s6, i32 6
;   %vector23 = insertelement <8 x float> %vector22, float %s7, i32 7
;   %vectorized_binary = fadd <8 x float> %vector23, %vy
;   %ia0 = insertelement <8 x float> poison, float %a0, i64 0
;   %ia1 = insertelement <8 x float> %ia0, float %a1, i64 1
;   %ia2 = insertelement <8 x float> %ia1, float %a2, i64 2
;   %ia3 = insertelement <8 x float> %ia2, float %a3, i64 3
;   %ia4 = insertelement <8 x float> %ia3, float %a4, i64 4
;   %ia5 = insertelement <8 x float> %ia4, float %a5, i64 5
;   %ia6 = insertelement <8 x float> %ia5, float %a6, i64 6
;   %ia7 = insertelement <8 x float> %ia6, float %a7, i64 7
;   store <8 x float> %ia7, ptr addrspace(1) %out, align 32
;   store <8 x float> %vectorized_binary, ptr addrspace(1) %out2, align 32
;   ret void
; }
;
;==== permuted_cmp_ult: full vISA (DumpVISAASMToConsole, BMG SIMD16)
; .version 4.2
;
; .kernel "permuted_cmp_ult"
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
; .decl ia0 v_type=G type=f num_elts=8 align=dword
; .decl vx v_type=G type=f num_elts=8 align=wordx32
; .decl x_0v v_type=G type=uq num_elts=1 align=wordx32
; .decl vy v_type=G type=f num_elts=8 align=wordx32
; .decl y_0v v_type=G type=uq num_elts=1 align=wordx32
; .decl vz v_type=G type=f num_elts=8 align=wordx32
; .decl z_0v v_type=G type=uq num_elts=1 align=wordx32
; .decl y0 v_type=G type=f num_elts=1 align=dword
; .decl y1 v_type=G type=f num_elts=1 align=dword
; .decl y2 v_type=G type=f num_elts=1 align=dword
; .decl y3 v_type=G type=f num_elts=1 align=dword
; .decl y4 v_type=G type=f num_elts=1 align=dword
; .decl y5 v_type=G type=f num_elts=1 align=dword
; .decl y6 v_type=G type=f num_elts=1 align=dword
; .decl y7 v_type=G type=f num_elts=1 align=dword
; .decl s0 v_type=G type=f num_elts=1 align=dword
; .decl s1 v_type=G type=f num_elts=1 align=dword
; .decl s2 v_type=G type=f num_elts=1 align=dword
; .decl s3 v_type=G type=f num_elts=1 align=dword
; .decl s4 v_type=G type=f num_elts=1 align=dword
; .decl s5 v_type=G type=f num_elts=1 align=dword
; .decl s6 v_type=G type=f num_elts=1 align=dword
; .decl s7 v_type=G type=f num_elts=1 align=dword
; .decl vector16 v_type=G type=f num_elts=8 align=dword
; .decl vectorized_binary v_type=G type=f num_elts=8 align=wordx64
; .decl out_0v v_type=G type=uq num_elts=1 align=wordx32
; .decl ia0Tmp v_type=G type=f num_elts=8 align=wordx32
; .decl out2_0v v_type=G type=uq num_elts=1 align=wordx32
; .decl P1 v_type=P num_elts=16
; .decl P2 v_type=P num_elts=16
; .decl P3 v_type=P num_elts=16
; .decl P4 v_type=P num_elts=16
; .decl P5 v_type=P num_elts=16
; .decl P6 v_type=P num_elts=16
; .decl P7 v_type=P num_elts=16
; .decl P8 v_type=P num_elts=16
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
;     mov (M1_NM, 1) z_0v(0,0)<1> z(0,0)<0;1,0>                                    /// $5
;     lsc_load.ugm (M1_NM, 1)  vz:d32x8t  flat[z_0v]:a64                           /// $6
;     mov (M1_NM, 1) y0(0,0)<1> vy(0,0)<0;1,0>                                     /// $7
;     mov (M1_NM, 1) y1(0,0)<1> vy(0,1)<0;1,0>                                     /// $8
;     mov (M1_NM, 1) y2(0,0)<1> vy(0,2)<0;1,0>                                     /// $9
;     mov (M1_NM, 1) y3(0,0)<1> vy(0,3)<0;1,0>                                     /// $10
;     mov (M1_NM, 1) y4(0,0)<1> vy(0,4)<0;1,0>                                     /// $11
;     mov (M1_NM, 1) y5(0,0)<1> vy(0,5)<0;1,0>                                     /// $12
;     mov (M1_NM, 1) y6(0,0)<1> vy(0,6)<0;1,0>                                     /// $13
;     mov (M1_NM, 1) y7(0,0)<1> vy(0,7)<0;1,0>                                     /// $14
;     cmp.ge (M1_NM, 16) P1 vx(0,0)<0;1,0> y0(0,0)<0;1,0>                          /// $15
;     cmp.ge (M1_NM, 16) P2 vx(0,1)<0;1,0> y1(0,0)<0;1,0>                          /// $16
;     cmp.ge (M1_NM, 16) P3 vx(0,2)<0;1,0> y2(0,0)<0;1,0>                          /// $17
;     cmp.ge (M1_NM, 16) P4 vx(0,3)<0;1,0> y3(0,0)<0;1,0>                          /// $18
;     cmp.ge (M1_NM, 16) P5 vx(0,4)<0;1,0> y4(0,0)<0;1,0>                          /// $19
;     cmp.ge (M1_NM, 16) P6 vx(0,5)<0;1,0> y5(0,0)<0;1,0>                          /// $20
;     cmp.ge (M1_NM, 16) P7 vx(0,6)<0;1,0> y6(0,0)<0;1,0>                          /// $21
;     cmp.ge (M1_NM, 16) P8 vx(0,7)<0;1,0> y7(0,0)<0;1,0>                          /// $22
;     (P1) sel (M1_NM, 1) ia0(0,0)<1> vz(0,0)<0;1,0> vx(0,0)<0;1,0>                /// $23
;     (P2) sel (M1_NM, 1) ia0(0,1)<1> vz(0,1)<0;1,0> vx(0,1)<0;1,0>                /// $24
;     (P3) sel (M1_NM, 1) ia0(0,2)<1> vz(0,2)<0;1,0> vx(0,2)<0;1,0>                /// $25
;     (P4) sel (M1_NM, 1) ia0(0,3)<1> vz(0,3)<0;1,0> vx(0,3)<0;1,0>                /// $26
;     (P5) sel (M1_NM, 1) ia0(0,4)<1> vz(0,4)<0;1,0> vx(0,4)<0;1,0>                /// $27
;     (P6) sel (M1_NM, 1) ia0(0,5)<1> vz(0,5)<0;1,0> vx(0,5)<0;1,0>                /// $28
;     (P7) sel (M1_NM, 1) ia0(0,6)<1> vz(0,6)<0;1,0> vx(0,6)<0;1,0>                /// $29
;     (P8) sel (M1_NM, 1) ia0(0,7)<1> vz(0,7)<0;1,0> vx(0,7)<0;1,0>                /// $30
;     (P2) sel (M1_NM, 1) s0(0,0)<1> vz(0,0)<0;1,0> vx(0,0)<0;1,0>                 /// $31
;     (P1) sel (M1_NM, 1) s1(0,0)<1> vz(0,1)<0;1,0> vx(0,1)<0;1,0>                 /// $32
;     (P4) sel (M1_NM, 1) s2(0,0)<1> vz(0,2)<0;1,0> vx(0,2)<0;1,0>                 /// $33
;     (P3) sel (M1_NM, 1) s3(0,0)<1> vz(0,3)<0;1,0> vx(0,3)<0;1,0>                 /// $34
;     (P6) sel (M1_NM, 1) s4(0,0)<1> vz(0,4)<0;1,0> vx(0,4)<0;1,0>                 /// $35
;     (P5) sel (M1_NM, 1) s5(0,0)<1> vz(0,5)<0;1,0> vx(0,5)<0;1,0>                 /// $36
;     (P8) sel (M1_NM, 1) s6(0,0)<1> vz(0,6)<0;1,0> vx(0,6)<0;1,0>                 /// $37
;     (P7) sel (M1_NM, 1) s7(0,0)<1> vz(0,7)<0;1,0> vx(0,7)<0;1,0>                 /// $38
;     mov (M1_NM, 1) vector16(0,0)<1> s0(0,0)<0;1,0>                               /// $39
;     mov (M1_NM, 1) vector16(0,1)<1> s1(0,0)<0;1,0>                               /// $40
;     mov (M1_NM, 1) vector16(0,2)<1> s2(0,0)<0;1,0>                               /// $41
;     mov (M1_NM, 1) vector16(0,3)<1> s3(0,0)<0;1,0>                               /// $42
;     mov (M1_NM, 1) vector16(0,4)<1> s4(0,0)<0;1,0>                               /// $43
;     mov (M1_NM, 1) vector16(0,5)<1> s5(0,0)<0;1,0>                               /// $44
;     mov (M1_NM, 1) vector16(0,6)<1> s6(0,0)<0;1,0>                               /// $45
;     mov (M1_NM, 1) vector16(0,7)<1> s7(0,0)<0;1,0>                               /// $46
;     add (M1_NM, 8) vectorized_binary(0,0)<1> vector16(0,0)<1;1,0> vy(0,0)<1;1,0> /// $47
;     mov (M1_NM, 1) out_0v(0,0)<1> out(0,0)<0;1,0>                                /// $48
;     mov (M1_NM, 8) ia0Tmp(0,0)<1> ia0(0,0)<1;1,0>                                /// $49
;     lsc_store.ugm (M1_NM, 1)  flat[out_0v]:a64  ia0Tmp:d32x8t                    /// $50
;     mov (M1_NM, 1) out2_0v(0,0)<1> out2(0,0)<0;1,0>                              /// $51
;     lsc_store.ugm (M1_NM, 1)  flat[out2_0v]:a64  vectorized_binary:d32x8t        /// $52
;     ret (M1, 1)                                                                  /// $53
;
; //Platform: XE2
; //Build option: "-enableUnsafeCP_DF -wideMulMadOpsEn -enableCoalesceScalarMoves -supportLSCImmScale 0 -samplerHeaderWA -enablePreemptionR0Only -noStitchExternFunc -emitCrossThreadOffR0Reloc -abortOnSpill 4 -enableBundleCR 3 -freqBasedSpillCost 8 -freqBasedSpillCostFunc 1 -boundsChecking -nopresched -nodpsendreorder -PVCSendWARWA -dumpcommonisa -isaasmToConsole -printHexFloatInAsm -noverifyCISA -enableHalfLSC -partialInt64 -activeThreadsOnlyBarrier -GRFBumpUpNumber 2 "
;==== end of permuted_cmp_ult dumps

define spir_kernel void @permuted_cmp_ult(ptr addrspace(1) align 32 %x, ptr addrspace(1) align 32 %y, ptr addrspace(1) align 32 %out, ptr addrspace(1) align 32 %z, ptr addrspace(1) align 32 %out2) {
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
  %c0 = fcmp ult float %x0, %y0
  %c1 = fcmp ult float %x1, %y1
  %c2 = fcmp ult float %x2, %y2
  %c3 = fcmp ult float %x3, %y3
  %c4 = fcmp ult float %x4, %y4
  %c5 = fcmp ult float %x5, %y5
  %c6 = fcmp ult float %x6, %y6
  %c7 = fcmp ult float %x7, %y7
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

;==== permuted_cmp_uno: igc_opt --igc-vectorizer -dce
; define spir_kernel void @permuted_cmp_uno(ptr addrspace(1) align 32 %x, ptr addrspace(1) align 32 %y, ptr addrspace(1) align 32 %out, ptr addrspace(1) align 32 %z, ptr addrspace(1) align 32 %out2) {
; entry:
;   %vx = load <8 x float>, ptr addrspace(1) %x, align 32
;   %vy = load <8 x float>, ptr addrspace(1) %y, align 32
;   %vz = load <8 x float>, ptr addrspace(1) %z, align 32
;   %x0 = extractelement <8 x float> %vx, i64 0
;   %x1 = extractelement <8 x float> %vx, i64 1
;   %x2 = extractelement <8 x float> %vx, i64 2
;   %x3 = extractelement <8 x float> %vx, i64 3
;   %x4 = extractelement <8 x float> %vx, i64 4
;   %x5 = extractelement <8 x float> %vx, i64 5
;   %x6 = extractelement <8 x float> %vx, i64 6
;   %x7 = extractelement <8 x float> %vx, i64 7
;   %y0 = extractelement <8 x float> %vy, i64 0
;   %y1 = extractelement <8 x float> %vy, i64 1
;   %y2 = extractelement <8 x float> %vy, i64 2
;   %y3 = extractelement <8 x float> %vy, i64 3
;   %y4 = extractelement <8 x float> %vy, i64 4
;   %y5 = extractelement <8 x float> %vy, i64 5
;   %y6 = extractelement <8 x float> %vy, i64 6
;   %y7 = extractelement <8 x float> %vy, i64 7
;   %z0 = extractelement <8 x float> %vz, i64 0
;   %z1 = extractelement <8 x float> %vz, i64 1
;   %z2 = extractelement <8 x float> %vz, i64 2
;   %z3 = extractelement <8 x float> %vz, i64 3
;   %z4 = extractelement <8 x float> %vz, i64 4
;   %z5 = extractelement <8 x float> %vz, i64 5
;   %z6 = extractelement <8 x float> %vz, i64 6
;   %z7 = extractelement <8 x float> %vz, i64 7
;   %c0 = fcmp uno float %x0, %y0
;   %c1 = fcmp uno float %x1, %y1
;   %c2 = fcmp uno float %x2, %y2
;   %c3 = fcmp uno float %x3, %y3
;   %c4 = fcmp uno float %x4, %y4
;   %c5 = fcmp uno float %x5, %y5
;   %c6 = fcmp uno float %x6, %y6
;   %c7 = fcmp uno float %x7, %y7
;   %a0 = select i1 %c0, float %x0, float %z0
;   %a1 = select i1 %c1, float %x1, float %z1
;   %a2 = select i1 %c2, float %x2, float %z2
;   %a3 = select i1 %c3, float %x3, float %z3
;   %a4 = select i1 %c4, float %x4, float %z4
;   %a5 = select i1 %c5, float %x5, float %z5
;   %a6 = select i1 %c6, float %x6, float %z6
;   %a7 = select i1 %c7, float %x7, float %z7
;   %s0 = select i1 %c1, float %x0, float %z0
;   %s1 = select i1 %c0, float %x1, float %z1
;   %s2 = select i1 %c3, float %x2, float %z2
;   %s3 = select i1 %c2, float %x3, float %z3
;   %s4 = select i1 %c5, float %x4, float %z4
;   %s5 = select i1 %c4, float %x5, float %z5
;   %s6 = select i1 %c7, float %x6, float %z6
;   %s7 = select i1 %c6, float %x7, float %z7
;   %vector16 = insertelement <8 x float> undef, float %s0, i32 0
;   %vector17 = insertelement <8 x float> %vector16, float %s1, i32 1
;   %vector18 = insertelement <8 x float> %vector17, float %s2, i32 2
;   %vector19 = insertelement <8 x float> %vector18, float %s3, i32 3
;   %vector20 = insertelement <8 x float> %vector19, float %s4, i32 4
;   %vector21 = insertelement <8 x float> %vector20, float %s5, i32 5
;   %vector22 = insertelement <8 x float> %vector21, float %s6, i32 6
;   %vector23 = insertelement <8 x float> %vector22, float %s7, i32 7
;   %vectorized_binary = fadd <8 x float> %vector23, %vy
;   %ia0 = insertelement <8 x float> poison, float %a0, i64 0
;   %ia1 = insertelement <8 x float> %ia0, float %a1, i64 1
;   %ia2 = insertelement <8 x float> %ia1, float %a2, i64 2
;   %ia3 = insertelement <8 x float> %ia2, float %a3, i64 3
;   %ia4 = insertelement <8 x float> %ia3, float %a4, i64 4
;   %ia5 = insertelement <8 x float> %ia4, float %a5, i64 5
;   %ia6 = insertelement <8 x float> %ia5, float %a6, i64 6
;   %ia7 = insertelement <8 x float> %ia6, float %a7, i64 7
;   store <8 x float> %ia7, ptr addrspace(1) %out, align 32
;   store <8 x float> %vectorized_binary, ptr addrspace(1) %out2, align 32
;   ret void
; }
;
;==== permuted_cmp_uno: full vISA (DumpVISAASMToConsole, BMG SIMD16)
; .version 4.2
;
; .kernel "permuted_cmp_uno"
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
; .decl ia0 v_type=G type=f num_elts=8 align=dword
; .decl vx v_type=G type=f num_elts=8 align=wordx32
; .decl x_0v v_type=G type=uq num_elts=1 align=wordx32
; .decl vy v_type=G type=f num_elts=8 align=wordx32
; .decl y_0v v_type=G type=uq num_elts=1 align=wordx32
; .decl vz v_type=G type=f num_elts=8 align=wordx32
; .decl z_0v v_type=G type=uq num_elts=1 align=wordx32
; .decl y0 v_type=G type=f num_elts=1 align=dword
; .decl y1 v_type=G type=f num_elts=1 align=dword
; .decl y2 v_type=G type=f num_elts=1 align=dword
; .decl y3 v_type=G type=f num_elts=1 align=dword
; .decl y4 v_type=G type=f num_elts=1 align=dword
; .decl y5 v_type=G type=f num_elts=1 align=dword
; .decl y6 v_type=G type=f num_elts=1 align=dword
; .decl y7 v_type=G type=f num_elts=1 align=dword
; .decl s0 v_type=G type=f num_elts=1 align=dword
; .decl s1 v_type=G type=f num_elts=1 align=dword
; .decl s2 v_type=G type=f num_elts=1 align=dword
; .decl s3 v_type=G type=f num_elts=1 align=dword
; .decl s4 v_type=G type=f num_elts=1 align=dword
; .decl s5 v_type=G type=f num_elts=1 align=dword
; .decl s6 v_type=G type=f num_elts=1 align=dword
; .decl s7 v_type=G type=f num_elts=1 align=dword
; .decl vector16 v_type=G type=f num_elts=8 align=dword
; .decl vectorized_binary v_type=G type=f num_elts=8 align=wordx64
; .decl out_0v v_type=G type=uq num_elts=1 align=wordx32
; .decl ia0Tmp v_type=G type=f num_elts=8 align=wordx32
; .decl out2_0v v_type=G type=uq num_elts=1 align=wordx32
; .decl P1 v_type=P num_elts=16
; .decl P2 v_type=P num_elts=16
; .decl P3 v_type=P num_elts=16
; .decl P4 v_type=P num_elts=16
; .decl P5 v_type=P num_elts=16
; .decl P6 v_type=P num_elts=16
; .decl P7 v_type=P num_elts=16
; .decl P8 v_type=P num_elts=16
; .decl P9 v_type=P num_elts=16
; .decl P10 v_type=P num_elts=16
; .decl P11 v_type=P num_elts=16
; .decl P12 v_type=P num_elts=16
; .decl P13 v_type=P num_elts=16
; .decl P14 v_type=P num_elts=16
; .decl P15 v_type=P num_elts=16
; .decl P16 v_type=P num_elts=16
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
;     mov (M1_NM, 1) z_0v(0,0)<1> z(0,0)<0;1,0>                                    /// $5
;     lsc_load.ugm (M1_NM, 1)  vz:d32x8t  flat[z_0v]:a64                           /// $6
;     mov (M1_NM, 1) y0(0,0)<1> vy(0,0)<0;1,0>                                     /// $7
;     mov (M1_NM, 1) y1(0,0)<1> vy(0,1)<0;1,0>                                     /// $8
;     mov (M1_NM, 1) y2(0,0)<1> vy(0,2)<0;1,0>                                     /// $9
;     mov (M1_NM, 1) y3(0,0)<1> vy(0,3)<0;1,0>                                     /// $10
;     mov (M1_NM, 1) y4(0,0)<1> vy(0,4)<0;1,0>                                     /// $11
;     mov (M1_NM, 1) y5(0,0)<1> vy(0,5)<0;1,0>                                     /// $12
;     mov (M1_NM, 1) y6(0,0)<1> vy(0,6)<0;1,0>                                     /// $13
;     mov (M1_NM, 1) y7(0,0)<1> vy(0,7)<0;1,0>                                     /// $14
;     cmp.ne (M1_NM, 16) P1 y0(0,0)<0;1,0> y0(0,0)<0;1,0>                          /// $15
;     cmp.ne (M1_NM, 16) P2 vx(0,0)<0;1,0> vx(0,0)<0;1,0>                          /// $16
;     or (M1_NM, 16) P2 P2 P1                                                      /// $17
;     cmp.ne (M1_NM, 16) P3 y1(0,0)<0;1,0> y1(0,0)<0;1,0>                          /// $18
;     cmp.ne (M1_NM, 16) P4 vx(0,1)<0;1,0> vx(0,1)<0;1,0>                          /// $19
;     or (M1_NM, 16) P4 P4 P3                                                      /// $20
;     cmp.ne (M1_NM, 16) P5 y2(0,0)<0;1,0> y2(0,0)<0;1,0>                          /// $21
;     cmp.ne (M1_NM, 16) P6 vx(0,2)<0;1,0> vx(0,2)<0;1,0>                          /// $22
;     or (M1_NM, 16) P6 P6 P5                                                      /// $23
;     cmp.ne (M1_NM, 16) P7 y3(0,0)<0;1,0> y3(0,0)<0;1,0>                          /// $24
;     cmp.ne (M1_NM, 16) P8 vx(0,3)<0;1,0> vx(0,3)<0;1,0>                          /// $25
;     or (M1_NM, 16) P8 P8 P7                                                      /// $26
;     cmp.ne (M1_NM, 16) P9 y4(0,0)<0;1,0> y4(0,0)<0;1,0>                          /// $27
;     cmp.ne (M1_NM, 16) P10 vx(0,4)<0;1,0> vx(0,4)<0;1,0>                         /// $28
;     or (M1_NM, 16) P10 P10 P9                                                    /// $29
;     cmp.ne (M1_NM, 16) P11 y5(0,0)<0;1,0> y5(0,0)<0;1,0>                         /// $30
;     cmp.ne (M1_NM, 16) P12 vx(0,5)<0;1,0> vx(0,5)<0;1,0>                         /// $31
;     or (M1_NM, 16) P12 P12 P11                                                   /// $32
;     cmp.ne (M1_NM, 16) P13 y6(0,0)<0;1,0> y6(0,0)<0;1,0>                         /// $33
;     cmp.ne (M1_NM, 16) P14 vx(0,6)<0;1,0> vx(0,6)<0;1,0>                         /// $34
;     or (M1_NM, 16) P14 P14 P13                                                   /// $35
;     cmp.ne (M1_NM, 16) P15 y7(0,0)<0;1,0> y7(0,0)<0;1,0>                         /// $36
;     cmp.ne (M1_NM, 16) P16 vx(0,7)<0;1,0> vx(0,7)<0;1,0>                         /// $37
;     or (M1_NM, 16) P16 P16 P15                                                   /// $38
;     (P2) sel (M1_NM, 1) ia0(0,0)<1> vx(0,0)<0;1,0> vz(0,0)<0;1,0>                /// $39
;     (P4) sel (M1_NM, 1) ia0(0,1)<1> vx(0,1)<0;1,0> vz(0,1)<0;1,0>                /// $40
;     (P6) sel (M1_NM, 1) ia0(0,2)<1> vx(0,2)<0;1,0> vz(0,2)<0;1,0>                /// $41
;     (P8) sel (M1_NM, 1) ia0(0,3)<1> vx(0,3)<0;1,0> vz(0,3)<0;1,0>                /// $42
;     (P10) sel (M1_NM, 1) ia0(0,4)<1> vx(0,4)<0;1,0> vz(0,4)<0;1,0>               /// $43
;     (P12) sel (M1_NM, 1) ia0(0,5)<1> vx(0,5)<0;1,0> vz(0,5)<0;1,0>               /// $44
;     (P14) sel (M1_NM, 1) ia0(0,6)<1> vx(0,6)<0;1,0> vz(0,6)<0;1,0>               /// $45
;     (P16) sel (M1_NM, 1) ia0(0,7)<1> vx(0,7)<0;1,0> vz(0,7)<0;1,0>               /// $46
;     (P4) sel (M1_NM, 1) s0(0,0)<1> vx(0,0)<0;1,0> vz(0,0)<0;1,0>                 /// $47
;     (P2) sel (M1_NM, 1) s1(0,0)<1> vx(0,1)<0;1,0> vz(0,1)<0;1,0>                 /// $48
;     (P8) sel (M1_NM, 1) s2(0,0)<1> vx(0,2)<0;1,0> vz(0,2)<0;1,0>                 /// $49
;     (P6) sel (M1_NM, 1) s3(0,0)<1> vx(0,3)<0;1,0> vz(0,3)<0;1,0>                 /// $50
;     (P12) sel (M1_NM, 1) s4(0,0)<1> vx(0,4)<0;1,0> vz(0,4)<0;1,0>                /// $51
;     (P10) sel (M1_NM, 1) s5(0,0)<1> vx(0,5)<0;1,0> vz(0,5)<0;1,0>                /// $52
;     (P16) sel (M1_NM, 1) s6(0,0)<1> vx(0,6)<0;1,0> vz(0,6)<0;1,0>                /// $53
;     (P14) sel (M1_NM, 1) s7(0,0)<1> vx(0,7)<0;1,0> vz(0,7)<0;1,0>                /// $54
;     mov (M1_NM, 1) vector16(0,0)<1> s0(0,0)<0;1,0>                               /// $55
;     mov (M1_NM, 1) vector16(0,1)<1> s1(0,0)<0;1,0>                               /// $56
;     mov (M1_NM, 1) vector16(0,2)<1> s2(0,0)<0;1,0>                               /// $57
;     mov (M1_NM, 1) vector16(0,3)<1> s3(0,0)<0;1,0>                               /// $58
;     mov (M1_NM, 1) vector16(0,4)<1> s4(0,0)<0;1,0>                               /// $59
;     mov (M1_NM, 1) vector16(0,5)<1> s5(0,0)<0;1,0>                               /// $60
;     mov (M1_NM, 1) vector16(0,6)<1> s6(0,0)<0;1,0>                               /// $61
;     mov (M1_NM, 1) vector16(0,7)<1> s7(0,0)<0;1,0>                               /// $62
;     add (M1_NM, 8) vectorized_binary(0,0)<1> vector16(0,0)<1;1,0> vy(0,0)<1;1,0> /// $63
;     mov (M1_NM, 1) out_0v(0,0)<1> out(0,0)<0;1,0>                                /// $64
;     mov (M1_NM, 8) ia0Tmp(0,0)<1> ia0(0,0)<1;1,0>                                /// $65
;     lsc_store.ugm (M1_NM, 1)  flat[out_0v]:a64  ia0Tmp:d32x8t                    /// $66
;     mov (M1_NM, 1) out2_0v(0,0)<1> out2(0,0)<0;1,0>                              /// $67
;     lsc_store.ugm (M1_NM, 1)  flat[out2_0v]:a64  vectorized_binary:d32x8t        /// $68
;     ret (M1, 1)                                                                  /// $69
;
; //Platform: XE2
; //Build option: "-enableUnsafeCP_DF -wideMulMadOpsEn -enableCoalesceScalarMoves -supportLSCImmScale 0 -samplerHeaderWA -enablePreemptionR0Only -noStitchExternFunc -emitCrossThreadOffR0Reloc -abortOnSpill 4 -enableBundleCR 3 -freqBasedSpillCost 8 -freqBasedSpillCostFunc 1 -boundsChecking -nopresched -nodpsendreorder -PVCSendWARWA -dumpcommonisa -isaasmToConsole -printHexFloatInAsm -noverifyCISA -enableHalfLSC -partialInt64 -activeThreadsOnlyBarrier -GRFBumpUpNumber 2 "
;==== end of permuted_cmp_uno dumps

define spir_kernel void @permuted_cmp_uno(ptr addrspace(1) align 32 %x, ptr addrspace(1) align 32 %y, ptr addrspace(1) align 32 %out, ptr addrspace(1) align 32 %z, ptr addrspace(1) align 32 %out2) {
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
  %c0 = fcmp uno float %x0, %y0
  %c1 = fcmp uno float %x1, %y1
  %c2 = fcmp uno float %x2, %y2
  %c3 = fcmp uno float %x3, %y3
  %c4 = fcmp uno float %x4, %y4
  %c5 = fcmp uno float %x5, %y5
  %c6 = fcmp uno float %x6, %y6
  %c7 = fcmp uno float %x7, %y7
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

!IGCMetadata = !{!27}
!igc.functions = !{!15, !25}
!0 = !{!"type", i32 0}
!1 = !{!"extensionType", i32 -1}
!2 = !{!"indexType", i32 -1}
!3 = !{!"requiredSubGroupSize", i32 16}
!4 = !{!"function_type", i32 0}
!5 = !{!4}
!6 = !{!"argAllocMDListVec[0]", !0, !1, !2}
!7 = !{!"argAllocMDListVec[1]", !0, !1, !2}
!8 = !{!"argAllocMDListVec[2]", !0, !1, !2}
!9 = !{!"argAllocMDListVec[3]", !0, !1, !2}
!10 = !{!"argAllocMDListVec[4]", !0, !1, !2}
!11 = !{!"argAllocMDList", !6, !7, !8, !9, !10}
!12 = !{!"resAllocMD", !11}
!13 = !{!"FuncMDMap[0]", ptr @permuted_cmp_ult}
!14 = !{!"FuncMDValue[0]", !3, !12}
!15 = !{ptr @permuted_cmp_ult, !5}
!16 = !{!"argAllocMDListVec[0]", !0, !1, !2}
!17 = !{!"argAllocMDListVec[1]", !0, !1, !2}
!18 = !{!"argAllocMDListVec[2]", !0, !1, !2}
!19 = !{!"argAllocMDListVec[3]", !0, !1, !2}
!20 = !{!"argAllocMDListVec[4]", !0, !1, !2}
!21 = !{!"argAllocMDList", !16, !17, !18, !19, !20}
!22 = !{!"resAllocMD", !21}
!23 = !{!"FuncMDMap[1]", ptr @permuted_cmp_uno}
!24 = !{!"FuncMDValue[1]", !3, !22}
!25 = !{ptr @permuted_cmp_uno, !5}
!26 = !{!"FuncMD", !13, !14, !23, !24}
!27 = !{!"ModuleMD", !26}
