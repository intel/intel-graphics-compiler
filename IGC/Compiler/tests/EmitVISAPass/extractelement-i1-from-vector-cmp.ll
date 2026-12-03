;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; REQUIRES: regkeys, llvm-16-plus
; RUN: igc_opt -S --opaque-pointers -platformbmg -igc-emit-visa --regkey=DumpVISAASMToConsole=1 -simd-mode 16 %s -o /dev/null | FileCheck %s

; CHECK-LABEL: .kernel "extract_const"
; CHECK: cmp.lt (M1_NM, 4) [[VEC:P[0-9]+]] vx(0,0)<1;1,0> vy(0,0)<1;1,0>
; CHECK: mov (M1_NM, 1) [[B0:V[0-9]+]](0,0)<1> [[VEC]]
; CHECK-NEXT: and (M1_NM, 1) [[B0]](0,0)<1> [[B0]](0,0)<0;1,0> 0x1:ud
; CHECK-NEXT: cmp.ne (M1_NM, 16) [[P0:P[0-9]+]] [[B0]](0,0)<0;1,0> 0x0:ud
; CHECK-NEXT: mov (M1_NM, 1) [[B1:V[0-9]+]](0,0)<1> [[VEC]]
; CHECK-NEXT: and (M1_NM, 1) [[B1]](0,0)<1> [[B1]](0,0)<0;1,0> 0x2:ud
; CHECK-NEXT: cmp.ne (M1_NM, 16) [[P1:P[0-9]+]] [[B1]](0,0)<0;1,0> 0x0:ud
; CHECK-NEXT: mov (M1_NM, 1) [[B2:V[0-9]+]](0,0)<1> [[VEC]]
; CHECK-NEXT: and (M1_NM, 1) [[B2]](0,0)<1> [[B2]](0,0)<0;1,0> 0x4:ud
; CHECK-NEXT: cmp.ne (M1_NM, 16) [[P2:P[0-9]+]] [[B2]](0,0)<0;1,0> 0x0:ud
; CHECK-NEXT: mov (M1_NM, 1) [[B3:V[0-9]+]](0,0)<1> [[VEC]]
; CHECK-NEXT: and (M1_NM, 1) [[B3]](0,0)<1> [[B3]](0,0)<0;1,0> 0x8:ud
; CHECK-NEXT: cmp.ne (M1_NM, 16) [[P3:P[0-9]+]] [[B3]](0,0)<0;1,0> 0x0:ud
; CHECK: ([[VEC]]) sel (M1_NM, 4) vs(0,0)<1> vx(0,0)<1;1,0> vz(0,0)<1;1,0>
; CHECK: ([[P1]]) sel (M1_NM, 1) i0(0,0)<1> {{vx\(0,0\)|x0\(0,0\)}}<0;1,0> {{vz\(0,0\)|z0\(0,0\)}}<0;1,0>
; CHECK: ([[P0]]) sel (M1_NM, 1) i0(0,1)<1> {{vx\(0,1\)|x1\(0,0\)}}<0;1,0> {{vz\(0,1\)|z1\(0,0\)}}<0;1,0>
; CHECK: ([[P3]]) sel (M1_NM, 1) i0(0,2)<1> {{vx\(0,2\)|x2\(0,0\)}}<0;1,0> {{vz\(0,2\)|z2\(0,0\)}}<0;1,0>
; CHECK: ([[P2]]) sel (M1_NM, 1) i0(0,3)<1> {{vx\(0,3\)|x3\(0,0\)}}<0;1,0> {{vz\(0,3\)|z3\(0,0\)}}<0;1,0>

; CHECK-LABEL: .kernel "extract_divergent_phi"
; CHECK: cmp.lt (M1_NM, 4) [[VEC:P[0-9]+]] vx(0,0)<1;1,0> vy(0,0)<1;1,0>
; CHECK: _extract_divergent_phi_{{[0-9]+}}_t:
; CHECK-NEXT: mov (M1_NM, 1) [[BT:V[0-9]+]](0,0)<1> [[VEC]]
; CHECK-NEXT: and (M1_NM, 1) [[BT]](0,0)<1> [[BT]](0,0)<0;1,0> 0x2:ud
; CHECK-NEXT: cmp.ne (M1, 16) [[PHI:P[0-9]+]] [[BT]](0,0)<0;1,0> 0x0:ud
; CHECK: _extract_divergent_phi_{{[0-9]+}}_f:
; CHECK-NEXT: mov (M1_NM, 1) [[BF:V[0-9]+]](0,0)<1> [[VEC]]
; CHECK-NEXT: and (M1_NM, 1) [[BF]](0,0)<1> [[BF]](0,0)<0;1,0> 0x4:ud
; CHECK-NEXT: cmp.ne (M1, 16) [[PHI]] [[BF]](0,0)<0;1,0> 0x0:ud
; CHECK: _extract_divergent_phi_{{[0-9]+}}_j:
; CHECK: ([[PHI]]) sel (M1, 16) s(0,0)<1> {{vx\(0,0\)|x0\(0,0\)}}<0;1,0> {{vz\(0,0\)|z0\(0,0\)}}<0;1,0>

; CHECK-LABEL: .kernel "extract_loop_carried"
; CHECK: _extract_loop_carried_{{[0-9]+}}_loop:
; CHECK: cmp.lt (M1_NM, 4) [[VEC:P[0-9]+]] vx(0,0)<1;1,0> vy(0,0)<1;1,0>
; CHECK: mov (M1_NM, 1) [[B:V[0-9]+]](0,0)<1> [[VEC]]
; CHECK-NEXT: and (M1_NM, 1) [[B]](0,0)<1> [[B]](0,0)<0;1,0> 0x8:ud
; CHECK-NEXT: cmp.ne (M1, 16) [[C3:P[0-9]+]] [[B]](0,0)<0;1,0> 0x0:ud
; CHECK: ([[PC:P[0-9]+]]) sel (M1, 16) s(0,0)<1> {{vx\(0,1\)|x1\(0,0\)}}<0;1,0> 0x3f800000:f
; CHECK: or (M1, 16) [[PC]] [[C3]] {{P[0-9]+}}
; CHECK-NEXT: ({{P[0-9]+}}) goto (M1, 1) _extract_loop_carried_{{[0-9]+}}_loop

; CHECK-LABEL: .kernel "extract_branch"
; CHECK: cmp.lt (M1_NM, 4) [[VEC:P[0-9]+]] vx(0,0)<1;1,0> vy(0,0)<1;1,0>
; CHECK: mov (M1_NM, 1) [[B:V[0-9]+]](0,0)<1> [[VEC]]
; CHECK-NEXT: and (M1_NM, 1) [[B]](0,0)<1> [[B]](0,0)<0;1,0> 0x4:ud
; CHECK-NEXT: cmp.ne (M1_NM, 16) [[C:P[0-9]+]] [[B]](0,0)<0;1,0> 0x0:ud
; CHECK-NEXT: (![[C]]) goto (M1, 1) _extract_branch_{{[0-9]+}}_e

; CHECK-LABEL: .kernel "extract_zext"
; CHECK: cmp.lt (M1_NM, 4) [[VEC:P[0-9]+]] vx(0,0)<1;1,0> vy(0,0)<1;1,0>
; CHECK: mov (M1_NM, 1) [[B:V[0-9]+]](0,0)<1> [[VEC]]
; CHECK-NEXT: and (M1_NM, 1) [[B]](0,0)<1> [[B]](0,0)<0;1,0> 0x2:ud
; CHECK-NEXT: cmp.ne (M1_NM, 16) [[C:P[0-9]+]] [[B]](0,0)<0;1,0> 0x0:ud
; CHECK: ([[C]]) sel (M1_NM, 1) zx(0,0)<1> 0x1:d 0x0:d

target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "spir64-unknown-unknown"

;==== extract_const: full vISA (DumpVISAASMToConsole, BMG SIMD16)
; .version 4.2
;
; .kernel "extract_const"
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
; .decl z v_type=G type=uq num_elts=1 align=qword
; .decl out v_type=G type=uq num_elts=1 align=qword
; .decl out2 v_type=G type=uq num_elts=1 align=qword
; .decl i0 v_type=G type=f num_elts=4 align=dword
; .decl vx v_type=G type=f num_elts=4 align=wordx32
; .decl x_0v v_type=G type=uq num_elts=1 align=wordx32
; .decl vy v_type=G type=f num_elts=4 align=wordx32
; .decl y_0v v_type=G type=uq num_elts=1 align=wordx32
; .decl vz v_type=G type=f num_elts=4 align=wordx32
; .decl z_0v v_type=G type=uq num_elts=1 align=wordx32
; .decl V0032 v_type=G type=ud num_elts=1 align=dword
; .decl V0033 v_type=G type=ud num_elts=1 align=dword
; .decl V0034 v_type=G type=ud num_elts=1 align=dword
; .decl V0035 v_type=G type=ud num_elts=1 align=dword
; .decl vs v_type=G type=f num_elts=4 align=wordx64
; .decl x0 v_type=G type=f num_elts=1 align=dword
; .decl x1 v_type=G type=f num_elts=1 align=dword
; .decl x2 v_type=G type=f num_elts=1 align=dword
; .decl x3 v_type=G type=f num_elts=1 align=dword
; .decl z0 v_type=G type=f num_elts=1 align=dword
; .decl z1 v_type=G type=f num_elts=1 align=dword
; .decl z2 v_type=G type=f num_elts=1 align=dword
; .decl z3 v_type=G type=f num_elts=1 align=dword
; .decl out_0v v_type=G type=uq num_elts=1 align=wordx32
; .decl out2_0v v_type=G type=uq num_elts=1 align=wordx32
; .decl i0Tmp v_type=G type=f num_elts=4 align=wordx32
; .decl P1 v_type=P num_elts=4
; .decl P2 v_type=P num_elts=16
; .decl P3 v_type=P num_elts=16
; .decl P4 v_type=P num_elts=16
; .decl P5 v_type=P num_elts=16
; .decl S0 v_type=S num_elts=1 v_name=S000
; .decl T6 v_type=T num_elts=1 v_name=T006
; .input x offset=0 size=8
; .input y offset=8 size=8
; .input z offset=16 size=8
; .input out offset=24 size=8
; .input out2 offset=32 size=8
; .kernel_attr Target="3d"
; .kernel_attr SimdSize=16
;
; .function "_main_0"
; _main_0:
;     mov (M1_NM, 1) x_0v(0,0)<1> x(0,0)<0;1,0>                                    /// $1
;     lsc_load.ugm (M1_NM, 1)  vx:d32x4t  flat[x_0v]:a64                           /// $2
;     mov (M1_NM, 1) y_0v(0,0)<1> y(0,0)<0;1,0>                                    /// $3
;     lsc_load.ugm (M1_NM, 1)  vy:d32x4t  flat[y_0v]:a64                           /// $4
;     mov (M1_NM, 1) z_0v(0,0)<1> z(0,0)<0;1,0>                                    /// $5
;     lsc_load.ugm (M1_NM, 1)  vz:d32x4t  flat[z_0v]:a64                           /// $6
;     cmp.lt (M1_NM, 4) P1 vx(0,0)<1;1,0> vy(0,0)<1;1,0>                           /// $7
;     mov (M1_NM, 1) V0032(0,0)<1> P1                                              /// $8
;     and (M1_NM, 1) V0032(0,0)<1> V0032(0,0)<0;1,0> 0x1:ud                        /// $9
;     cmp.ne (M1_NM, 16) P2 V0032(0,0)<0;1,0> 0x0:ud                               /// $10
;     mov (M1_NM, 1) V0033(0,0)<1> P1                                              /// $11
;     and (M1_NM, 1) V0033(0,0)<1> V0033(0,0)<0;1,0> 0x2:ud                        /// $12
;     cmp.ne (M1_NM, 16) P3 V0033(0,0)<0;1,0> 0x0:ud                               /// $13
;     mov (M1_NM, 1) V0034(0,0)<1> P1                                              /// $14
;     and (M1_NM, 1) V0034(0,0)<1> V0034(0,0)<0;1,0> 0x4:ud                        /// $15
;     cmp.ne (M1_NM, 16) P4 V0034(0,0)<0;1,0> 0x0:ud                               /// $16
;     mov (M1_NM, 1) V0035(0,0)<1> P1                                              /// $17
;     and (M1_NM, 1) V0035(0,0)<1> V0035(0,0)<0;1,0> 0x8:ud                        /// $18
;     cmp.ne (M1_NM, 16) P5 V0035(0,0)<0;1,0> 0x0:ud                               /// $19
;     (P1) sel (M1_NM, 4) vs(0,0)<1> vx(0,0)<1;1,0> vz(0,0)<1;1,0>                 /// $20
;     mov (M1_NM, 1) x0(0,0)<1> vx(0,0)<0;1,0>                                     /// $21
;     mov (M1_NM, 1) x1(0,0)<1> vx(0,1)<0;1,0>                                     /// $22
;     mov (M1_NM, 1) x2(0,0)<1> vx(0,2)<0;1,0>                                     /// $23
;     mov (M1_NM, 1) x3(0,0)<1> vx(0,3)<0;1,0>                                     /// $24
;     mov (M1_NM, 1) z0(0,0)<1> vz(0,0)<0;1,0>                                     /// $25
;     mov (M1_NM, 1) z1(0,0)<1> vz(0,1)<0;1,0>                                     /// $26
;     mov (M1_NM, 1) z2(0,0)<1> vz(0,2)<0;1,0>                                     /// $27
;     mov (M1_NM, 1) z3(0,0)<1> vz(0,3)<0;1,0>                                     /// $28
;     (P3) sel (M1_NM, 1) i0(0,0)<1> x0(0,0)<0;1,0> z0(0,0)<0;1,0>                 /// $29
;     (P2) sel (M1_NM, 1) i0(0,1)<1> x1(0,0)<0;1,0> z1(0,0)<0;1,0>                 /// $30
;     (P5) sel (M1_NM, 1) i0(0,2)<1> x2(0,0)<0;1,0> z2(0,0)<0;1,0>                 /// $31
;     (P4) sel (M1_NM, 1) i0(0,3)<1> x3(0,0)<0;1,0> z3(0,0)<0;1,0>                 /// $32
;     mov (M1_NM, 1) out_0v(0,0)<1> out(0,0)<0;1,0>                                /// $33
;     lsc_store.ugm (M1_NM, 1)  flat[out_0v]:a64  vs:d32x4t                        /// $34
;     mov (M1_NM, 1) out2_0v(0,0)<1> out2(0,0)<0;1,0>                              /// $35
;     mov (M1_NM, 4) i0Tmp(0,0)<1> i0(0,0)<1;1,0>                                  /// $36
;     lsc_store.ugm (M1_NM, 1)  flat[out2_0v]:a64  i0Tmp:d32x4t                    /// $37
;     ret (M1, 1)                                                                  /// $38
;
; //Platform: XE2
; //Build option: "-enableUnsafeCP_DF -wideMulMadOpsEn -enableCoalesceScalarMoves -supportLSCImmScale 0 -samplerHeaderWA -enablePreemptionR0Only -noStitchExternFunc -emitCrossThreadOffR0Reloc -abortOnSpill 4 -enableBundleCR 3 -freqBasedSpillCost 8 -freqBasedSpillCostFunc 1 -boundsChecking -nopresched -nodpsendreorder -PVCSendWARWA -dumpcommonisa -isaasmToConsole -printHexFloatInAsm -noverifyCISA -enableHalfLSC -partialInt64 -activeThreadsOnlyBarrier -GRFBumpUpNumber 2 "
;==== end of extract_const dumps

define spir_kernel void @extract_const(ptr addrspace(1) align 16 %x, ptr addrspace(1) align 16 %y, ptr addrspace(1) align 16 %z, ptr addrspace(1) align 16 %out, ptr addrspace(1) align 16 %out2) {
entry:
  %vx = load <4 x float>, ptr addrspace(1) %x, align 16
  %vy = load <4 x float>, ptr addrspace(1) %y, align 16
  %vz = load <4 x float>, ptr addrspace(1) %z, align 16
  %vc = fcmp olt <4 x float> %vx, %vy
  %c0 = extractelement <4 x i1> %vc, i32 0
  %c1 = extractelement <4 x i1> %vc, i32 1
  %c2 = extractelement <4 x i1> %vc, i32 2
  %c3 = extractelement <4 x i1> %vc, i32 3
  %vs = select <4 x i1> %vc, <4 x float> %vx, <4 x float> %vz
  %x0 = extractelement <4 x float> %vx, i32 0
  %x1 = extractelement <4 x float> %vx, i32 1
  %x2 = extractelement <4 x float> %vx, i32 2
  %x3 = extractelement <4 x float> %vx, i32 3
  %z0 = extractelement <4 x float> %vz, i32 0
  %z1 = extractelement <4 x float> %vz, i32 1
  %z2 = extractelement <4 x float> %vz, i32 2
  %z3 = extractelement <4 x float> %vz, i32 3
  %s0 = select i1 %c1, float %x0, float %z0
  %s1 = select i1 %c0, float %x1, float %z1
  %s2 = select i1 %c3, float %x2, float %z2
  %s3 = select i1 %c2, float %x3, float %z3
  %i0 = insertelement <4 x float> undef, float %s0, i32 0
  %i1 = insertelement <4 x float> %i0, float %s1, i32 1
  %i2 = insertelement <4 x float> %i1, float %s2, i32 2
  %i3 = insertelement <4 x float> %i2, float %s3, i32 3
  store <4 x float> %vs, ptr addrspace(1) %out, align 16
  store <4 x float> %i3, ptr addrspace(1) %out2, align 16
  ret void
}

;==== extract_divergent_phi: full vISA (DumpVISAASMToConsole, BMG SIMD16)
; .version 4.2
;
; .kernel "extract_divergent_phi"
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
; .decl z v_type=G type=uq num_elts=1 align=qword
; .decl out v_type=G type=uq num_elts=1 align=qword
; .decl vx v_type=G type=f num_elts=4 align=wordx32
; .decl x_0v v_type=G type=uq num_elts=1 align=wordx32
; .decl vy v_type=G type=f num_elts=4 align=wordx32
; .decl y_0v v_type=G type=uq num_elts=1 align=wordx32
; .decl vz v_type=G type=f num_elts=4 align=wordx32
; .decl z_0v v_type=G type=uq num_elts=1 align=wordx32
; .decl vs v_type=G type=f num_elts=4 align=wordx64
; .decl z_1v v_type=G type=uq num_elts=1 align=wordx32
; .decl lid v_type=G type=w num_elts=16 align=wordx32
; .decl l v_type=G type=d num_elts=16 align=wordx32
; .decl lid_0v v_type=G type=uw num_elts=16 align=wordx32 alias=<lid, 0>
; .decl l_0v v_type=G type=ud num_elts=16 align=wordx32 alias=<l, 0>
; .decl V0032 v_type=G type=ud num_elts=1 align=dword
; .decl V0033 v_type=G type=ud num_elts=1 align=dword
; .decl x0 v_type=G type=f num_elts=1 align=dword
; .decl z0 v_type=G type=f num_elts=1 align=dword
; .decl s v_type=G type=f num_elts=16 align=wordx32
; .decl po v_type=G type=uq num_elts=16 align=wordx32
; .decl V0034 v_type=G type=uq num_elts=16 align=wordx32
; .decl V0035 v_type=G type=uq num_elts=16 align=wordx32
; .decl V0036 v_type=G type=uq num_elts=16 align=wordx32
; .decl P1 v_type=P num_elts=4
; .decl P2 v_type=P num_elts=16
; .decl P3 v_type=P num_elts=16
; .decl S0 v_type=S num_elts=1 v_name=S000
; .decl T6 v_type=T num_elts=1 v_name=T006
; .input x offset=0 size=8
; .input y offset=8 size=8
; .input z offset=16 size=8
; .input out offset=24 size=8
; .kernel_attr Target="3d"
; .kernel_attr SimdSize=16
;
; .function "_main_0"
; _main_0:
;     mov (M1_NM, 1) x_0v(0,0)<1> x(0,0)<0;1,0>                                    /// $1
;     lsc_load.ugm (M1_NM, 1)  vx:d32x4t  flat[x_0v]:a64                           /// $2
;     mov (M1_NM, 1) y_0v(0,0)<1> y(0,0)<0;1,0>                                    /// $3
;     lsc_load.ugm (M1_NM, 1)  vy:d32x4t  flat[y_0v]:a64                           /// $4
;     mov (M1_NM, 1) z_0v(0,0)<1> z(0,0)<0;1,0>                                    /// $5
;     lsc_load.ugm (M1_NM, 1)  vz:d32x4t  flat[z_0v]:a64                           /// $6
;     cmp.lt (M1_NM, 4) P1 vx(0,0)<1;1,0> vy(0,0)<1;1,0>                           /// $7
;     (P1) sel (M1_NM, 4) vs(0,0)<1> vx(0,0)<1;1,0> vz(0,0)<1;1,0>                 /// $8
;     mov (M1_NM, 1) z_1v(0,0)<1> z(0,0)<0;1,0>                                    /// $9
;     lsc_store.ugm (M1_NM, 1)  flat[z_1v]:a64  vs:d32x4t                          /// $10
;     mov (M1_NM, 8) lid(0,0)<1> 0x76543210:v                                      /// $11
;     add (M1_NM, 8) lid(0,8)<1> lid(0,0)<1;1,0> 0x8:w                             /// $12
;     mov (M1, 16) l(0,0)<1> lid_0v(0,0)<1;1,0>                                    /// $13
;     cmp.lt (M1, 16) P2 l_0v(0,0)<1;1,0> 0x5:ud                                   /// $14
;     (!P2) goto (M1, 16) _extract_divergent_phi_002_f                             /// $15
;
; _extract_divergent_phi_001_t:
;     mov (M1_NM, 1) V0032(0,0)<1> P1                                              /// $17
;     and (M1_NM, 1) V0032(0,0)<1> V0032(0,0)<0;1,0> 0x2:ud                        /// $18
;     cmp.ne (M1, 16) P3 V0032(0,0)<0;1,0> 0x0:ud                                  /// $19
;     goto (M1, 1) _extract_divergent_phi_003_j                                    /// $20
;
; _extract_divergent_phi_002_f:
;     mov (M1_NM, 1) V0033(0,0)<1> P1                                              /// $22
;     and (M1_NM, 1) V0033(0,0)<1> V0033(0,0)<0;1,0> 0x4:ud                        /// $23
;     cmp.ne (M1, 16) P3 V0033(0,0)<0;1,0> 0x0:ud                                  /// $24
;
; _extract_divergent_phi_003_j:
;     mov (M1_NM, 1) x0(0,0)<1> vx(0,0)<0;1,0>                                     /// $26
;     mov (M1_NM, 1) z0(0,0)<1> vz(0,0)<0;1,0>                                     /// $27
;     (P3) sel (M1, 16) s(0,0)<1> x0(0,0)<0;1,0> z0(0,0)<0;1,0>                    /// $28
;     shl (M1, 16) V0035(0,0)<1> l(0,0)<1;1,0> 0x2:ud                              /// $29
;     add (M1, 16) V0036(0,0)<1> out(0,0)<0;1,0> V0035(0,0)<1;1,0>                 /// $30
;     mov (M1, 16) po(0,0)<1> V0036(0,0)<1;1,0>                                    /// $31
;     lsc_store.ugm (M1, 16)  flat[po]:a64  s:d32                                  /// $32
;     ret (M1, 1)                                                                  /// $33
;
; //Platform: XE2
; //Build option: "-enableUnsafeCP_DF -wideMulMadOpsEn -enableCoalesceScalarMoves -supportLSCImmScale 0 -samplerHeaderWA -enablePreemptionR0Only -noStitchExternFunc -emitCrossThreadOffR0Reloc -abortOnSpill 4 -enableBundleCR 3 -freqBasedSpillCost 8 -freqBasedSpillCostFunc 1 -boundsChecking -nopresched -nodpsendreorder -PVCSendWARWA -dumpcommonisa -isaasmToConsole -printHexFloatInAsm -noverifyCISA -enableHalfLSC -partialInt64 -activeThreadsOnlyBarrier -GRFBumpUpNumber 2 "
;==== end of extract_divergent_phi dumps

define spir_kernel void @extract_divergent_phi(ptr addrspace(1) align 16 %x, ptr addrspace(1) align 16 %y, ptr addrspace(1) align 16 %z, ptr addrspace(1) align 4 %out) {
entry:
  %vx = load <4 x float>, ptr addrspace(1) %x, align 16
  %vy = load <4 x float>, ptr addrspace(1) %y, align 16
  %vz = load <4 x float>, ptr addrspace(1) %z, align 16
  %vc = fcmp olt <4 x float> %vx, %vy
  %vs = select <4 x i1> %vc, <4 x float> %vx, <4 x float> %vz
  store <4 x float> %vs, ptr addrspace(1) %z, align 16
  %lid = call i16 @llvm.genx.GenISA.simdLaneId()
  %l = zext i16 %lid to i32
  %b = icmp ult i32 %l, 5
  br i1 %b, label %t, label %f

t:
  %c1 = extractelement <4 x i1> %vc, i32 1
  br label %j

f:
  %c2 = extractelement <4 x i1> %vc, i32 2
  br label %j

j:
  %p = phi i1 [ %c1, %t ], [ %c2, %f ]
  %x0 = extractelement <4 x float> %vx, i32 0
  %z0 = extractelement <4 x float> %vz, i32 0
  %s = select i1 %p, float %x0, float %z0
  %po = getelementptr float, ptr addrspace(1) %out, i32 %l
  store float %s, ptr addrspace(1) %po, align 4
  ret void
}

;==== extract_loop_carried: full vISA (DumpVISAASMToConsole, BMG SIMD16)
; .version 4.2
;
; .kernel "extract_loop_carried"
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
; .decl z v_type=G type=uq num_elts=1 align=qword
; .decl out v_type=G type=uq num_elts=1 align=qword
; .decl n v_type=G type=d num_elts=1 align=dword
; .decl vz v_type=G type=f num_elts=4 align=wordx32
; .decl z_0v v_type=G type=uq num_elts=1 align=wordx32
; .decl i v_type=G type=d num_elts=1 align=dword
; .decl acc v_type=G type=f num_elts=16 align=wordx32
; .decl px v_type=G type=uq num_elts=1 align=wordx64
; .decl V0032 v_type=G type=uq num_elts=16 align=wordx32
; .decl V0033 v_type=G type=uq num_elts=16 align=wordx32
; .decl V0034 v_type=G type=uq num_elts=16 align=wordx32
; .decl vx v_type=G type=f num_elts=4 align=wordx32
; .decl vy v_type=G type=f num_elts=4 align=wordx32
; .decl y_0v v_type=G type=uq num_elts=1 align=wordx32
; .decl vs v_type=G type=f num_elts=4 align=wordx64
; .decl V0035 v_type=G type=ud num_elts=1 align=dword
; .decl x1 v_type=G type=f num_elts=1 align=dword
; .decl s v_type=G type=f num_elts=16 align=wordx32
; .decl out_0v v_type=G type=uq num_elts=1 align=wordx32
; .decl outBroadcast v_type=G type=uq num_elts=16 align=wordx32
; .decl outBroadcast_0v v_type=G type=ud num_elts=32 align=wordx32 alias=<outBroadcast, 0>
; .decl out_1v v_type=G type=ud num_elts=2 align=wordx32 alias=<out_0v, 0>
; .decl P1 v_type=P num_elts=16
; .decl P2 v_type=P num_elts=16
; .decl P3 v_type=P num_elts=16
; .decl P4 v_type=P num_elts=4
; .decl P5 v_type=P num_elts=16
; .decl P6 v_type=P num_elts=16
; .decl P7 v_type=P num_elts=16
; .decl S0 v_type=S num_elts=1 v_name=S000
; .decl T6 v_type=T num_elts=1 v_name=T006
; .input x offset=0 size=8
; .input y offset=8 size=8
; .input z offset=16 size=8
; .input out offset=24 size=8
; .input n offset=32 size=4
; .kernel_attr Target="3d"
; .kernel_attr SimdSize=16
;
; .function "_main_0"
; _main_0:
;     mov (M1_NM, 1) z_0v(0,0)<1> z(0,0)<0;1,0>                                    /// $1
;     lsc_load.ugm (M1_NM, 1)  vz:d32x4t  flat[z_0v]:a64                           /// $2
;     setp (M1_NM, 16) P1 0x0:ud                                                   /// $3
;     mov (M1_NM, 1) i(0,0)<1> 0x0:d                                               /// $4
;     mov (M1, 16) acc(0,0)<1> 0x0:f                                               /// $5
;     setp (M1_NM, 16) P3 0x0:ud                                                   /// $6
;     or (M1, 16) P2 P1 P3                                                         /// $7
;
; _extract_loop_carried_001_loop:
;     shl (M1_NM, 1) V0033(0,0)<1> i(0,0)<0;1,0> 0x4:ud                            /// $9
;     add (M1_NM, 1) V0034(0,0)<1> x(0,0)<0;1,0> V0033(0,0)<0;1,0>                 /// $10
;     mov (M1_NM, 1) px(0,0)<1> V0034(0,0)<0;1,0>                                  /// $11
;     lsc_load.ugm (M1_NM, 1)  vx:d32x4t  flat[px]:a64                             /// $12
;     mov (M1_NM, 1) y_0v(0,0)<1> y(0,0)<0;1,0>                                    /// $13
;     lsc_load.ugm (M1_NM, 1)  vy:d32x4t  flat[y_0v]:a64                           /// $14
;     cmp.lt (M1_NM, 4) P4 vx(0,0)<1;1,0> vy(0,0)<1;1,0>                           /// $15
;     (P4) sel (M1_NM, 4) vs(0,0)<1> vx(0,0)<1;1,0> vz(0,0)<1;1,0>                 /// $16
;     lsc_store.ugm (M1_NM, 1)  flat[px]:a64  vs:d32x4t                            /// $17
;     mov (M1_NM, 1) V0035(0,0)<1> P4                                              /// $18
;     and (M1_NM, 1) V0035(0,0)<1> V0035(0,0)<0;1,0> 0x8:ud                        /// $19
;     cmp.ne (M1, 16) P5 V0035(0,0)<0;1,0> 0x0:ud                                  /// $20
;     mov (M1_NM, 1) x1(0,0)<1> vx(0,1)<0;1,0>                                     /// $21
;     (P2) sel (M1, 16) s(0,0)<1> x1(0,0)<0;1,0> 0x3f800000:f                      /// $22
;     add (M1, 16) acc(0,0)<1> acc(0,0)<1;1,0> s(0,0)<1;1,0>                       /// $23
;     add (M1_NM, 1) i(0,0)<1> i(0,0)<0;1,0> 0x1:w                                 /// $24
;     cmp.lt (M1_NM, 16) P6 i(0,0)<0;1,0> n(0,0)<0;1,0>                            /// $25
;     setp (M1_NM, 16) P7 0x0:ud                                                   /// $26
;     or (M1, 16) P2 P5 P7                                                         /// $27
;     (P6) goto (M1, 1) _extract_loop_carried_001_loop                             /// $28
;
; _extract_loop_carried_002_exit:
;     mov (M1_NM, 1) out_0v(0,0)<1> out(0,0)<0;1,0>                                /// $30
;     mov (M1, 16) outBroadcast_0v(0,0)<2> out_1v(0,0)<0;1,0>                      /// $31
;     mov (M1, 16) outBroadcast_0v(0,1)<2> out_1v(0,1)<0;1,0>                      /// $32
;     lsc_store.ugm (M1, 16)  flat[outBroadcast]:a64  acc:d32                      /// $33
;     ret (M1, 1)                                                                  /// $34
;
; //Platform: XE2
; //Build option: "-enableUnsafeCP_DF -wideMulMadOpsEn -enableCoalesceScalarMoves -supportLSCImmScale 0 -samplerHeaderWA -enablePreemptionR0Only -noStitchExternFunc -emitCrossThreadOffR0Reloc -abortOnSpill 4 -enableBundleCR 3 -freqBasedSpillCost 8 -freqBasedSpillCostFunc 1 -boundsChecking -nopresched -nodpsendreorder -PVCSendWARWA -dumpcommonisa -isaasmToConsole -printHexFloatInAsm -noverifyCISA -enableHalfLSC -partialInt64 -activeThreadsOnlyBarrier -GRFBumpUpNumber 2 "
;==== end of extract_loop_carried dumps

define spir_kernel void @extract_loop_carried(ptr addrspace(1) align 16 %x, ptr addrspace(1) align 16 %y, ptr addrspace(1) align 16 %z, ptr addrspace(1) align 4 %out, i32 %n) {
entry:
  %vz = load <4 x float>, ptr addrspace(1) %z, align 16
  br label %loop

loop:
  %i = phi i32 [ 0, %entry ], [ %in, %loop ]
  %acc = phi float [ 0.0, %entry ], [ %acc2, %loop ]
  %pc = phi i1 [ false, %entry ], [ %c3, %loop ]
  %px = getelementptr <4 x float>, ptr addrspace(1) %x, i32 %i
  %vx = load <4 x float>, ptr addrspace(1) %px, align 16
  %vy = load <4 x float>, ptr addrspace(1) %y, align 16
  %vc = fcmp olt <4 x float> %vx, %vy
  %vs = select <4 x i1> %vc, <4 x float> %vx, <4 x float> %vz
  store <4 x float> %vs, ptr addrspace(1) %px, align 16
  %c3 = extractelement <4 x i1> %vc, i32 3
  %x1 = extractelement <4 x float> %vx, i32 1
  %s = select i1 %pc, float %x1, float 1.0
  %acc2 = fadd float %acc, %s
  %in = add i32 %i, 1
  %e = icmp slt i32 %in, %n
  br i1 %e, label %loop, label %exit

exit:
  store float %acc2, ptr addrspace(1) %out, align 4
  ret void
}

;==== extract_branch: full vISA (DumpVISAASMToConsole, BMG SIMD16)
; .version 4.2
;
; .kernel "extract_branch"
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
; .decl z v_type=G type=uq num_elts=1 align=qword
; .decl out v_type=G type=uq num_elts=1 align=qword
; .decl vx v_type=G type=f num_elts=4 align=wordx32
; .decl x_0v v_type=G type=uq num_elts=1 align=wordx32
; .decl vy v_type=G type=f num_elts=4 align=wordx32
; .decl y_0v v_type=G type=uq num_elts=1 align=wordx32
; .decl vz v_type=G type=f num_elts=4 align=wordx32
; .decl z_0v v_type=G type=uq num_elts=1 align=wordx32
; .decl vs v_type=G type=f num_elts=4 align=wordx64
; .decl z_1v v_type=G type=uq num_elts=1 align=wordx32
; .decl V0032 v_type=G type=ud num_elts=1 align=dword
; .decl out_0v v_type=G type=uq num_elts=1 align=wordx32
; .decl Tmp v_type=G type=f num_elts=1 align=wordx32
; .decl P1 v_type=P num_elts=4
; .decl P2 v_type=P num_elts=16
; .decl S0 v_type=S num_elts=1 v_name=S000
; .decl T6 v_type=T num_elts=1 v_name=T006
; .input x offset=0 size=8
; .input y offset=8 size=8
; .input z offset=16 size=8
; .input out offset=24 size=8
; .kernel_attr Target="3d"
; .kernel_attr SimdSize=16
;
; .function "_main_0"
; _main_0:
;     mov (M1_NM, 1) x_0v(0,0)<1> x(0,0)<0;1,0>                                    /// $1
;     lsc_load.ugm (M1_NM, 1)  vx:d32x4t  flat[x_0v]:a64                           /// $2
;     mov (M1_NM, 1) y_0v(0,0)<1> y(0,0)<0;1,0>                                    /// $3
;     lsc_load.ugm (M1_NM, 1)  vy:d32x4t  flat[y_0v]:a64                           /// $4
;     mov (M1_NM, 1) z_0v(0,0)<1> z(0,0)<0;1,0>                                    /// $5
;     lsc_load.ugm (M1_NM, 1)  vz:d32x4t  flat[z_0v]:a64                           /// $6
;     cmp.lt (M1_NM, 4) P1 vx(0,0)<1;1,0> vy(0,0)<1;1,0>                           /// $7
;     (P1) sel (M1_NM, 4) vs(0,0)<1> vx(0,0)<1;1,0> vz(0,0)<1;1,0>                 /// $8
;     mov (M1_NM, 1) z_1v(0,0)<1> z(0,0)<0;1,0>                                    /// $9
;     lsc_store.ugm (M1_NM, 1)  flat[z_1v]:a64  vs:d32x4t                          /// $10
;     mov (M1_NM, 1) V0032(0,0)<1> P1                                              /// $11
;     and (M1_NM, 1) V0032(0,0)<1> V0032(0,0)<0;1,0> 0x4:ud                        /// $12
;     cmp.ne (M1_NM, 16) P2 V0032(0,0)<0;1,0> 0x0:ud                               /// $13
;     (!P2) goto (M1, 1) _extract_branch_002_e                                     /// $14
;
; _extract_branch_001_t:
;     mov (M1_NM, 1) out_0v(0,0)<1> out(0,0)<0;1,0>                                /// $16
;     mov (M1_NM, 1) Tmp(0,0)<1> 0x3f800000:f                                      /// $17
;     lsc_store.ugm (M1_NM, 1)  flat[out_0v]:a64  Tmp:d32t                         /// $18
;
; _extract_branch_002_e:
;     ret (M1, 1)                                                                  /// $20
;
; //Platform: XE2
; //Build option: "-enableUnsafeCP_DF -wideMulMadOpsEn -enableCoalesceScalarMoves -supportLSCImmScale 0 -samplerHeaderWA -enablePreemptionR0Only -noStitchExternFunc -emitCrossThreadOffR0Reloc -abortOnSpill 4 -enableBundleCR 3 -freqBasedSpillCost 8 -freqBasedSpillCostFunc 1 -boundsChecking -nopresched -nodpsendreorder -PVCSendWARWA -dumpcommonisa -isaasmToConsole -printHexFloatInAsm -noverifyCISA -enableHalfLSC -partialInt64 -activeThreadsOnlyBarrier -GRFBumpUpNumber 2 "
;==== end of extract_branch dumps

define spir_kernel void @extract_branch(ptr addrspace(1) align 16 %x, ptr addrspace(1) align 16 %y, ptr addrspace(1) align 16 %z, ptr addrspace(1) align 4 %out) {
entry:
  %vx = load <4 x float>, ptr addrspace(1) %x, align 16
  %vy = load <4 x float>, ptr addrspace(1) %y, align 16
  %vz = load <4 x float>, ptr addrspace(1) %z, align 16
  %vc = fcmp olt <4 x float> %vx, %vy
  %vs = select <4 x i1> %vc, <4 x float> %vx, <4 x float> %vz
  store <4 x float> %vs, ptr addrspace(1) %z, align 16
  %c2 = extractelement <4 x i1> %vc, i32 2
  br i1 %c2, label %t, label %e

t:
  store float 1.0, ptr addrspace(1) %out, align 4
  br label %e

e:
  ret void
}

;==== extract_zext: full vISA (DumpVISAASMToConsole, BMG SIMD16)
; .version 4.2
;
; .kernel "extract_zext"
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
; .decl z v_type=G type=uq num_elts=1 align=qword
; .decl out v_type=G type=uq num_elts=1 align=qword
; .decl vx v_type=G type=f num_elts=4 align=wordx32
; .decl x_0v v_type=G type=uq num_elts=1 align=wordx32
; .decl vy v_type=G type=f num_elts=4 align=wordx32
; .decl y_0v v_type=G type=uq num_elts=1 align=wordx32
; .decl vz v_type=G type=f num_elts=4 align=wordx32
; .decl z_0v v_type=G type=uq num_elts=1 align=wordx32
; .decl vs v_type=G type=f num_elts=4 align=wordx64
; .decl z_1v v_type=G type=uq num_elts=1 align=wordx32
; .decl V0032 v_type=G type=ud num_elts=1 align=dword
; .decl zx v_type=G type=d num_elts=1 align=wordx64
; .decl out_0v v_type=G type=uq num_elts=1 align=wordx32
; .decl P1 v_type=P num_elts=4
; .decl P2 v_type=P num_elts=16
; .decl S0 v_type=S num_elts=1 v_name=S000
; .decl T6 v_type=T num_elts=1 v_name=T006
; .input x offset=0 size=8
; .input y offset=8 size=8
; .input z offset=16 size=8
; .input out offset=24 size=8
; .kernel_attr Target="3d"
; .kernel_attr SimdSize=16
;
; .function "_main_0"
; _main_0:
;     mov (M1_NM, 1) x_0v(0,0)<1> x(0,0)<0;1,0>                                    /// $1
;     lsc_load.ugm (M1_NM, 1)  vx:d32x4t  flat[x_0v]:a64                           /// $2
;     mov (M1_NM, 1) y_0v(0,0)<1> y(0,0)<0;1,0>                                    /// $3
;     lsc_load.ugm (M1_NM, 1)  vy:d32x4t  flat[y_0v]:a64                           /// $4
;     mov (M1_NM, 1) z_0v(0,0)<1> z(0,0)<0;1,0>                                    /// $5
;     lsc_load.ugm (M1_NM, 1)  vz:d32x4t  flat[z_0v]:a64                           /// $6
;     cmp.lt (M1_NM, 4) P1 vx(0,0)<1;1,0> vy(0,0)<1;1,0>                           /// $7
;     (P1) sel (M1_NM, 4) vs(0,0)<1> vx(0,0)<1;1,0> vz(0,0)<1;1,0>                 /// $8
;     mov (M1_NM, 1) z_1v(0,0)<1> z(0,0)<0;1,0>                                    /// $9
;     lsc_store.ugm (M1_NM, 1)  flat[z_1v]:a64  vs:d32x4t                          /// $10
;     mov (M1_NM, 1) V0032(0,0)<1> P1                                              /// $11
;     and (M1_NM, 1) V0032(0,0)<1> V0032(0,0)<0;1,0> 0x2:ud                        /// $12
;     cmp.ne (M1_NM, 16) P2 V0032(0,0)<0;1,0> 0x0:ud                               /// $13
;     (P2) sel (M1_NM, 1) zx(0,0)<1> 0x1:d 0x0:d                                   /// $14
;     mov (M1_NM, 1) out_0v(0,0)<1> out(0,0)<0;1,0>                                /// $15
;     lsc_store.ugm (M1_NM, 1)  flat[out_0v]:a64  zx:d32t                          /// $16
;     ret (M1, 1)                                                                  /// $17
;
; //Platform: XE2
; //Build option: "-enableUnsafeCP_DF -wideMulMadOpsEn -enableCoalesceScalarMoves -supportLSCImmScale 0 -samplerHeaderWA -enablePreemptionR0Only -noStitchExternFunc -emitCrossThreadOffR0Reloc -abortOnSpill 4 -enableBundleCR 3 -freqBasedSpillCost 8 -freqBasedSpillCostFunc 1 -boundsChecking -nopresched -nodpsendreorder -PVCSendWARWA -dumpcommonisa -isaasmToConsole -printHexFloatInAsm -noverifyCISA -enableHalfLSC -partialInt64 -activeThreadsOnlyBarrier -GRFBumpUpNumber 2 "
;==== end of extract_zext dumps

define spir_kernel void @extract_zext(ptr addrspace(1) align 16 %x, ptr addrspace(1) align 16 %y, ptr addrspace(1) align 16 %z, ptr addrspace(1) align 4 %out) {
entry:
  %vx = load <4 x float>, ptr addrspace(1) %x, align 16
  %vy = load <4 x float>, ptr addrspace(1) %y, align 16
  %vz = load <4 x float>, ptr addrspace(1) %z, align 16
  %vc = fcmp olt <4 x float> %vx, %vy
  %vs = select <4 x i1> %vc, <4 x float> %vx, <4 x float> %vz
  store <4 x float> %vs, ptr addrspace(1) %z, align 16
  %c1 = extractelement <4 x i1> %vc, i32 1
  %zx = zext i1 %c1 to i32
  store i32 %zx, ptr addrspace(1) %out, align 4
  ret void
}

declare i16 @llvm.genx.GenISA.simdLaneId()

!IGCMetadata = !{!53}
!igc.functions = !{!14, !23, !33, !42, !51}
!0 = !{!"type", i32 0}
!1 = !{!"extensionType", i32 -1}
!2 = !{!"indexType", i32 -1}
!3 = !{!"function_type", i32 0}
!4 = !{!3}
!5 = !{!"argAllocMDListVec[0]", !0, !1, !2}
!6 = !{!"argAllocMDListVec[1]", !0, !1, !2}
!7 = !{!"argAllocMDListVec[2]", !0, !1, !2}
!8 = !{!"argAllocMDListVec[3]", !0, !1, !2}
!9 = !{!"argAllocMDListVec[4]", !0, !1, !2}
!10 = !{!"argAllocMDList", !5, !6, !7, !8, !9}
!11 = !{!"resAllocMD", !10}
!12 = !{!"FuncMDMap[0]", ptr @extract_const}
!13 = !{!"FuncMDValue[0]", !11}
!14 = !{ptr @extract_const, !4}
!15 = !{!"argAllocMDListVec[0]", !0, !1, !2}
!16 = !{!"argAllocMDListVec[1]", !0, !1, !2}
!17 = !{!"argAllocMDListVec[2]", !0, !1, !2}
!18 = !{!"argAllocMDListVec[3]", !0, !1, !2}
!19 = !{!"argAllocMDList", !15, !16, !17, !18}
!20 = !{!"resAllocMD", !19}
!21 = !{!"FuncMDMap[1]", ptr @extract_divergent_phi}
!22 = !{!"FuncMDValue[1]", !20}
!23 = !{ptr @extract_divergent_phi, !4}
!24 = !{!"argAllocMDListVec[0]", !0, !1, !2}
!25 = !{!"argAllocMDListVec[1]", !0, !1, !2}
!26 = !{!"argAllocMDListVec[2]", !0, !1, !2}
!27 = !{!"argAllocMDListVec[3]", !0, !1, !2}
!28 = !{!"argAllocMDListVec[4]", !0, !1, !2}
!29 = !{!"argAllocMDList", !24, !25, !26, !27, !28}
!30 = !{!"resAllocMD", !29}
!31 = !{!"FuncMDMap[2]", ptr @extract_loop_carried}
!32 = !{!"FuncMDValue[2]", !30}
!33 = !{ptr @extract_loop_carried, !4}
!34 = !{!"argAllocMDListVec[0]", !0, !1, !2}
!35 = !{!"argAllocMDListVec[1]", !0, !1, !2}
!36 = !{!"argAllocMDListVec[2]", !0, !1, !2}
!37 = !{!"argAllocMDListVec[3]", !0, !1, !2}
!38 = !{!"argAllocMDList", !34, !35, !36, !37}
!39 = !{!"resAllocMD", !38}
!40 = !{!"FuncMDMap[3]", ptr @extract_branch}
!41 = !{!"FuncMDValue[3]", !39}
!42 = !{ptr @extract_branch, !4}
!43 = !{!"argAllocMDListVec[0]", !0, !1, !2}
!44 = !{!"argAllocMDListVec[1]", !0, !1, !2}
!45 = !{!"argAllocMDListVec[2]", !0, !1, !2}
!46 = !{!"argAllocMDListVec[3]", !0, !1, !2}
!47 = !{!"argAllocMDList", !43, !44, !45, !46}
!48 = !{!"resAllocMD", !47}
!49 = !{!"FuncMDMap[4]", ptr @extract_zext}
!50 = !{!"FuncMDValue[4]", !48}
!51 = !{ptr @extract_zext, !4}
!52 = !{!"FuncMD", !12, !13, !21, !22, !31, !32, !40, !41, !49, !50}
!53 = !{!"ModuleMD", !52}
