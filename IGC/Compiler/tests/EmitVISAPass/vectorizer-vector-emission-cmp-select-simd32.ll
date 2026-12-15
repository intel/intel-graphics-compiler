;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; REQUIRES: regkeys, llvm-16-plus

; RUN: igc_opt -S --opaque-pointers -dce -platformbmg -igc-emit-visa --regkey=DumpVISAASMToConsole=1 -simd-mode 32 < %s | FileCheck %s
; RUN: igc_opt -S --opaque-pointers -dce -platformpvc -igc-emit-visa --regkey=DumpVISAASMToConsole=1 -simd-mode 32 < %s | FileCheck %s
; RUN: igc_opt -S --opaque-pointers -dce -platformPtl -igc-emit-visa --regkey=DumpVISAASMToConsole=1 -simd-mode 32 < %s | FileCheck %s

; CHECK-LABEL: .kernel "select_lane_cond"
; CHECK: (P1) sel (M1, 32) s(0,0)<1> v(0,0)<1;1,0> b0(0,0)<1;1,0>
; CHECK: (P1) sel (M1, 32) s(2,0)<1> v(2,0)<1;1,0> b0(2,0)<1;1,0>
; CHECK: (P1) sel (M1, 32) s(4,0)<1> v(4,0)<1;1,0> b0(4,0)<1;1,0>
; CHECK: (P1) sel (M1, 32) s(6,0)<1> v(6,0)<1;1,0> b0(6,0)<1;1,0>
; CHECK: add (M1, 32) w(0,0)<1> s(0,0)<1;1,0> a0(0,0)<1;1,0>
; CHECK: add (M1, 32) w(2,0)<1> s(2,0)<1;1,0> a0(2,0)<1;1,0>
; CHECK: add (M1, 32) w(4,0)<1> s(4,0)<1;1,0> a0(4,0)<1;1,0>
; CHECK: add (M1, 32) w(6,0)<1> s(6,0)<1;1,0> a0(6,0)<1;1,0>
; CHECK: lsc_store.ugm (M1, 32)  flat[p]:a64  w.384:d32

; CHECK-LABEL: .kernel "uniform_cmp_select"
; CHECK: cmp.lt (M1_NM, 4) P1 ua0(0,0)<1;1,0> ub0(0,0)<1;1,0>
; CHECK: (P1) sel (M1_NM, 4) s(0,0)<1> ub0(0,0)<1;1,0> ua0(0,0)<1;1,0>
; CHECK: mad (M1, 32) w(0,0)<1> ua0(0,0)<0;1,0> s(0,0)<0;1,0> a0(0,0)<1;1,0>
; CHECK: mad (M1, 32) w(2,0)<1> ua0(0,1)<0;1,0> s(0,1)<0;1,0> a0(2,0)<1;1,0>
; CHECK: mad (M1, 32) w(4,0)<1> ua0(0,2)<0;1,0> s(0,2)<0;1,0> a0(4,0)<1;1,0>
; CHECK: mad (M1, 32) w(6,0)<1> ua0(0,3)<0;1,0> s(0,3)<0;1,0> a0(6,0)<1;1,0>
; CHECK: lsc_store.ugm (M1, 32)  flat[p]:a64  w.384:d32

; CHECK-LABEL: .kernel "uniform_cmp_extract_select"
; CHECK: cmp.lt (M1_NM, 4) P1 ua0(0,0)<1;1,0> ub0(0,0)<1;1,0>
; CHECK: mov (M1_NM, 1) [[BITS:V[0-9]+]](0,0)<1> P1
; CHECK: and (M1_NM, 1) [[BITS]](0,0)<1> [[BITS]](0,0)<0;1,0> 0x4:ud
; CHECK: cmp.ne (M1_NM, 32) P2 [[BITS]](0,0)<0;1,0> 0x0:ud
; CHECK: (P2) sel (M1, 32) s(0,0)<1> v(0,0)<1;1,0> b0(0,0)<1;1,0>
; CHECK: (P2) sel (M1, 32) s(2,0)<1> v(2,0)<1;1,0> b0(2,0)<1;1,0>
; CHECK: (P2) sel (M1, 32) s(4,0)<1> v(4,0)<1;1,0> b0(4,0)<1;1,0>
; CHECK: (P2) sel (M1, 32) s(6,0)<1> v(6,0)<1;1,0> b0(6,0)<1;1,0>
; CHECK: add (M1, 32) w(0,0)<1> s(0,0)<1;1,0> a0(0,0)<1;1,0>
; CHECK: add (M1, 32) w(2,0)<1> s(2,0)<1;1,0> a0(2,0)<1;1,0>
; CHECK: add (M1, 32) w(4,0)<1> s(4,0)<1;1,0> a0(4,0)<1;1,0>
; CHECK: add (M1, 32) w(6,0)<1> s(6,0)<1;1,0> a0(6,0)<1;1,0>
; CHECK: lsc_store.ugm (M1, 32)  flat[p]:a64  w.384:d32

; CHECK-LABEL: .kernel "uniform_cmp_select_32"
; CHECK: cmp.lt (M1_NM, 32) P1 x32(0,0)<1;1,0> y32(0,0)<1;1,0>
; CHECK: (P1) sel (M1_NM, 32) s(0,0)<1> y32(0,0)<1;1,0> x32(0,0)<1;1,0>
; CHECK: add (M1_NM, 32) z(0,0)<1> s(0,0)<1;1,0> y32(0,0)<1;1,0>
; CHECK: mov (M1, 32) zBroadcast(0,0)<1> z(1,15)<0;1,0>
; CHECK: lsc_store.ugm (M1, 32)  flat[p]:a64  zBroadcast:d32

;==== select_lane_cond: igc_opt -S --opaque-pointers -dce
; define spir_kernel void @select_lane_cond(ptr addrspace(1) %out) {
; entry:
;   %lid = call i16 @llvm.genx.GenISA.simdLaneId()
;   %x = uitofp i16 %lid to float
;   %y = fadd float %x, 1.000000e+00
;   %a0 = insertelement <4 x float> undef, float %x, i32 0
;   %a1 = insertelement <4 x float> %a0, float %y, i32 1
;   %a2 = insertelement <4 x float> %a1, float %x, i32 2
;   %a = insertelement <4 x float> %a2, float %y, i32 3
;   %b0 = insertelement <4 x float> undef, float %y, i32 0
;   %b1 = insertelement <4 x float> %b0, float %x, i32 1
;   %b2 = insertelement <4 x float> %b1, float %y, i32 2
;   %b = insertelement <4 x float> %b2, float %x, i32 3
;   %c = icmp ult i16 %lid, 7
;   %v = fmul <4 x float> %a, %b
;   %s = select i1 %c, <4 x float> %v, <4 x float> %b
;   %w = fadd <4 x float> %s, %a
;   %e = extractelement <4 x float> %w, i32 3
;   %idx = zext i16 %lid to i64
;   %p = getelementptr float, ptr addrspace(1) %out, i64 %idx
;   store float %e, ptr addrspace(1) %p, align 4
;   ret void
; }
;
;==== select_lane_cond: full vISA (DumpVISAASMToConsole, BMG SIMD32)
; .version 4.2
;
; .kernel "select_lane_cond"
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
; .decl out v_type=G type=uq num_elts=1 align=qword
; .decl lid v_type=G type=w num_elts=32 align=wordx32
; .decl x v_type=G type=f num_elts=32 align=wordx32
; .decl lid_0v v_type=G type=uw num_elts=32 align=wordx32 alias=<lid, 0>
; .decl y v_type=G type=f num_elts=32 align=wordx32
; .decl a0 v_type=G type=f num_elts=128 align=wordx32
; .decl b0 v_type=G type=f num_elts=128 align=wordx32
; .decl v v_type=G type=f num_elts=128 align=wordx32
; .decl s v_type=G type=f num_elts=128 align=wordx32
; .decl w v_type=G type=f num_elts=128 align=wordx32
; .decl idx v_type=G type=q num_elts=32 align=wordx32
; .decl p v_type=G type=uq num_elts=32 align=wordx32
; .decl V0032 v_type=G type=uq num_elts=32 align=wordx32
; .decl V0033 v_type=G type=uq num_elts=32 align=wordx32
; .decl V0034 v_type=G type=uq num_elts=32 align=wordx32
; .decl P1 v_type=P num_elts=32
; .decl S0 v_type=S num_elts=1 v_name=S000
; .decl T6 v_type=T num_elts=1 v_name=T006
; .input out offset=0 size=8
; .kernel_attr Target="3d"
; .kernel_attr SimdSize=32
;
; .function "_main_0"
; _main_0:
;     mov (M1_NM, 8) lid(0,0)<1> 0x76543210:v                                      /// $1
;     add (M1_NM, 8) lid(0,8)<1> lid(0,0)<1;1,0> 0x8:w                             /// $2
;     add (M1_NM, 16) lid(0,16)<1> lid(0,0)<1;1,0> 0x10:w                          /// $3
;     mov (M1, 32) x(0,0)<1> lid_0v(0,0)<1;1,0>                                    /// $4
;     add (M1, 32) y(0,0)<1> x(0,0)<1;1,0> 0x3f800000:f                            /// $5
;     mov (M1, 32) a0(0,0)<1> x(0,0)<1;1,0>                                        /// $6
;     mov (M1, 32) a0(2,0)<1> y(0,0)<1;1,0>                                        /// $7
;     mov (M1, 32) a0(4,0)<1> x(0,0)<1;1,0>                                        /// $8
;     mov (M1, 32) a0(6,0)<1> y(0,0)<1;1,0>                                        /// $9
;     mov (M1, 32) b0(0,0)<1> y(0,0)<1;1,0>                                        /// $10
;     mov (M1, 32) b0(2,0)<1> x(0,0)<1;1,0>                                        /// $11
;     mov (M1, 32) b0(4,0)<1> y(0,0)<1;1,0>                                        /// $12
;     mov (M1, 32) b0(6,0)<1> x(0,0)<1;1,0>                                        /// $13
;     cmp.lt (M1, 32) P1 lid_0v(0,0)<1;1,0> 0x7:uw                                 /// $14
;     mul (M1, 32) v(0,0)<1> a0(0,0)<1;1,0> b0(0,0)<1;1,0>                         /// $15
;     mul (M1, 32) v(2,0)<1> a0(2,0)<1;1,0> b0(2,0)<1;1,0>                         /// $16
;     mul (M1, 32) v(4,0)<1> a0(4,0)<1;1,0> b0(4,0)<1;1,0>                         /// $17
;     mul (M1, 32) v(6,0)<1> a0(6,0)<1;1,0> b0(6,0)<1;1,0>                         /// $18
;     (P1) sel (M1, 32) s(0,0)<1> v(0,0)<1;1,0> b0(0,0)<1;1,0>                     /// $19
;     (P1) sel (M1, 32) s(2,0)<1> v(2,0)<1;1,0> b0(2,0)<1;1,0>                     /// $20
;     (P1) sel (M1, 32) s(4,0)<1> v(4,0)<1;1,0> b0(4,0)<1;1,0>                     /// $21
;     (P1) sel (M1, 32) s(6,0)<1> v(6,0)<1;1,0> b0(6,0)<1;1,0>                     /// $22
;     add (M1, 32) w(0,0)<1> s(0,0)<1;1,0> a0(0,0)<1;1,0>                          /// $23
;     add (M1, 32) w(2,0)<1> s(2,0)<1;1,0> a0(2,0)<1;1,0>                          /// $24
;     add (M1, 32) w(4,0)<1> s(4,0)<1;1,0> a0(4,0)<1;1,0>                          /// $25
;     add (M1, 32) w(6,0)<1> s(6,0)<1;1,0> a0(6,0)<1;1,0>                          /// $26
;     mov (M1, 32) idx(0,0)<1> lid_0v(0,0)<1;1,0>                                  /// $27
;     shl (M1, 32) V0033(0,0)<1> idx(0,0)<1;1,0> 0x2:ud                            /// $28
;     add (M1, 32) V0034(0,0)<1> out(0,0)<0;1,0> V0033(0,0)<1;1,0>                 /// $29
;     mov (M1, 32) p(0,0)<1> V0034(0,0)<1;1,0>                                     /// $30
;     lsc_store.ugm (M1, 32)  flat[p]:a64  w.384:d32                               /// $31
;     ret (M1, 1)                                                                  /// $32
;
; //Platform: XE2
; //Build option: "-enableUnsafeCP_DF -wideMulMadOpsEn -enableCoalesceScalarMoves -supportLSCImmScale 0 -samplerHeaderWA -enablePreemptionR0Only -noStitchExternFunc -emitCrossThreadOffR0Reloc -abortOnSpill 4 -enableBundleCR 3 -freqBasedSpillCost 8 -freqBasedSpillCostFunc 1 -boundsChecking -nopresched -nodpsendreorder -PVCSendWARWA -dumpcommonisa -isaasmToConsole -printHexFloatInAsm -noverifyCISA -enableHalfLSC -partialInt64 -activeThreadsOnlyBarrier -GRFBumpUpNumber 2 "
;==== end of select_lane_cond dumps

define spir_kernel void @select_lane_cond(ptr addrspace(1) %out) {
entry:
  %lid = call i16 @llvm.genx.GenISA.simdLaneId()
  %x = uitofp i16 %lid to float
  %y = fadd float %x, 1.000000e+00
  %a0 = insertelement <4 x float> undef, float %x, i32 0
  %a1 = insertelement <4 x float> %a0, float %y, i32 1
  %a2 = insertelement <4 x float> %a1, float %x, i32 2
  %a = insertelement <4 x float> %a2, float %y, i32 3
  %b0 = insertelement <4 x float> undef, float %y, i32 0
  %b1 = insertelement <4 x float> %b0, float %x, i32 1
  %b2 = insertelement <4 x float> %b1, float %y, i32 2
  %b = insertelement <4 x float> %b2, float %x, i32 3
  %c = icmp ult i16 %lid, 7
  %v = fmul <4 x float> %a, %b
  %s = select i1 %c, <4 x float> %v, <4 x float> %b
  %w = fadd <4 x float> %s, %a
  %e = extractelement <4 x float> %w, i32 3
  %idx = zext i16 %lid to i64
  %p = getelementptr float, ptr addrspace(1) %out, i64 %idx
  store float %e, ptr addrspace(1) %p, align 4
  ret void
}

;==== uniform_cmp_select: igc_opt -S --opaque-pointers -dce
; define spir_kernel void @uniform_cmp_select(ptr addrspace(1) %out, float %u0, float %u1, float %u2, float %u3) {
; entry:
;   %lid = call i16 @llvm.genx.GenISA.simdLaneId()
;   %x = uitofp i16 %lid to float
;   %y = fadd float %x, 1.000000e+00
;   %a0 = insertelement <4 x float> undef, float %x, i32 0
;   %a1 = insertelement <4 x float> %a0, float %y, i32 1
;   %a2 = insertelement <4 x float> %a1, float %x, i32 2
;   %a = insertelement <4 x float> %a2, float %y, i32 3
;   %ua0 = insertelement <4 x float> undef, float %u0, i32 0
;   %ua1 = insertelement <4 x float> %ua0, float %u1, i32 1
;   %ua2 = insertelement <4 x float> %ua1, float %u2, i32 2
;   %ua = insertelement <4 x float> %ua2, float %u3, i32 3
;   %ub0 = insertelement <4 x float> undef, float %u3, i32 0
;   %ub1 = insertelement <4 x float> %ub0, float %u2, i32 1
;   %ub2 = insertelement <4 x float> %ub1, float %u1, i32 2
;   %ub = insertelement <4 x float> %ub2, float %u0, i32 3
;   %c = fcmp olt <4 x float> %ua, %ub
;   %s = select <4 x i1> %c, <4 x float> %ub, <4 x float> %ua
;   %u = fmul <4 x float> %s, %ua
;   %w = fadd <4 x float> %u, %a
;   %e = extractelement <4 x float> %w, i32 3
;   %idx = zext i16 %lid to i64
;   %p = getelementptr float, ptr addrspace(1) %out, i64 %idx
;   store float %e, ptr addrspace(1) %p, align 4
;   ret void
; }
;
;==== uniform_cmp_select: full vISA (DumpVISAASMToConsole, BMG SIMD32)
; .version 4.2
;
; .kernel "uniform_cmp_select"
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
; .decl out v_type=G type=uq num_elts=1 align=qword
; .decl u0 v_type=G type=f num_elts=1 align=dword
; .decl u1 v_type=G type=f num_elts=1 align=dword
; .decl u2 v_type=G type=f num_elts=1 align=dword
; .decl u3 v_type=G type=f num_elts=1 align=dword
; .decl lid v_type=G type=w num_elts=32 align=wordx32
; .decl x v_type=G type=f num_elts=32 align=wordx32
; .decl lid_0v v_type=G type=uw num_elts=32 align=wordx32 alias=<lid, 0>
; .decl y v_type=G type=f num_elts=32 align=wordx32
; .decl a0 v_type=G type=f num_elts=128 align=wordx32
; .decl ua0 v_type=G type=f num_elts=4 align=dword
; .decl ub0 v_type=G type=f num_elts=4 align=dword
; .decl s v_type=G type=f num_elts=4 align=dword
; .decl w v_type=G type=f num_elts=128 align=wordx32
; .decl idx v_type=G type=q num_elts=32 align=wordx32
; .decl p v_type=G type=uq num_elts=32 align=wordx32
; .decl V0032 v_type=G type=uq num_elts=32 align=wordx32
; .decl V0033 v_type=G type=uq num_elts=32 align=wordx32
; .decl V0034 v_type=G type=uq num_elts=32 align=wordx32
; .decl P1 v_type=P num_elts=4
; .decl S0 v_type=S num_elts=1 v_name=S000
; .decl T6 v_type=T num_elts=1 v_name=T006
; .input out offset=0 size=8
; .input u0 offset=8 size=4
; .input u1 offset=12 size=4
; .input u2 offset=16 size=4
; .input u3 offset=20 size=4
; .kernel_attr Target="3d"
; .kernel_attr SimdSize=32
;
; .function "_main_0"
; _main_0:
;     mov (M1_NM, 8) lid(0,0)<1> 0x76543210:v                                      /// $1
;     add (M1_NM, 8) lid(0,8)<1> lid(0,0)<1;1,0> 0x8:w                             /// $2
;     add (M1_NM, 16) lid(0,16)<1> lid(0,0)<1;1,0> 0x10:w                          /// $3
;     mov (M1, 32) x(0,0)<1> lid_0v(0,0)<1;1,0>                                    /// $4
;     add (M1, 32) y(0,0)<1> x(0,0)<1;1,0> 0x3f800000:f                            /// $5
;     mov (M1, 32) a0(0,0)<1> x(0,0)<1;1,0>                                        /// $6
;     mov (M1, 32) a0(2,0)<1> y(0,0)<1;1,0>                                        /// $7
;     mov (M1, 32) a0(4,0)<1> x(0,0)<1;1,0>                                        /// $8
;     mov (M1, 32) a0(6,0)<1> y(0,0)<1;1,0>                                        /// $9
;     mov (M1_NM, 1) ua0(0,0)<1> u0(0,0)<0;1,0>                                    /// $10
;     mov (M1_NM, 1) ua0(0,1)<1> u1(0,0)<0;1,0>                                    /// $11
;     mov (M1_NM, 1) ua0(0,2)<1> u2(0,0)<0;1,0>                                    /// $12
;     mov (M1_NM, 1) ua0(0,3)<1> u3(0,0)<0;1,0>                                    /// $13
;     mov (M1_NM, 1) ub0(0,0)<1> u3(0,0)<0;1,0>                                    /// $14
;     mov (M1_NM, 1) ub0(0,1)<1> u2(0,0)<0;1,0>                                    /// $15
;     mov (M1_NM, 1) ub0(0,2)<1> u1(0,0)<0;1,0>                                    /// $16
;     mov (M1_NM, 1) ub0(0,3)<1> u0(0,0)<0;1,0>                                    /// $17
;     cmp.lt (M1_NM, 4) P1 ua0(0,0)<1;1,0> ub0(0,0)<1;1,0>                         /// $18
;     (P1) sel (M1_NM, 4) s(0,0)<1> ub0(0,0)<1;1,0> ua0(0,0)<1;1,0>                /// $19
;     mad (M1, 32) w(0,0)<1> ua0(0,0)<0;1,0> s(0,0)<0;1,0> a0(0,0)<1;1,0>          /// $20
;     mad (M1, 32) w(2,0)<1> ua0(0,1)<0;1,0> s(0,1)<0;1,0> a0(2,0)<1;1,0>          /// $21
;     mad (M1, 32) w(4,0)<1> ua0(0,2)<0;1,0> s(0,2)<0;1,0> a0(4,0)<1;1,0>          /// $22
;     mad (M1, 32) w(6,0)<1> ua0(0,3)<0;1,0> s(0,3)<0;1,0> a0(6,0)<1;1,0>          /// $23
;     mov (M1, 32) idx(0,0)<1> lid_0v(0,0)<1;1,0>                                  /// $24
;     shl (M1, 32) V0033(0,0)<1> idx(0,0)<1;1,0> 0x2:ud                            /// $25
;     add (M1, 32) V0034(0,0)<1> out(0,0)<0;1,0> V0033(0,0)<1;1,0>                 /// $26
;     mov (M1, 32) p(0,0)<1> V0034(0,0)<1;1,0>                                     /// $27
;     lsc_store.ugm (M1, 32)  flat[p]:a64  w.384:d32                               /// $28
;     ret (M1, 1)                                                                  /// $29
;
; //Platform: XE2
; //Build option: "-enableUnsafeCP_DF -wideMulMadOpsEn -enableCoalesceScalarMoves -supportLSCImmScale 0 -samplerHeaderWA -enablePreemptionR0Only -noStitchExternFunc -emitCrossThreadOffR0Reloc -abortOnSpill 4 -enableBundleCR 3 -freqBasedSpillCost 8 -freqBasedSpillCostFunc 1 -boundsChecking -nopresched -nodpsendreorder -PVCSendWARWA -dumpcommonisa -isaasmToConsole -printHexFloatInAsm -noverifyCISA -enableHalfLSC -partialInt64 -activeThreadsOnlyBarrier -GRFBumpUpNumber 2 "
;==== end of uniform_cmp_select dumps

define spir_kernel void @uniform_cmp_select(ptr addrspace(1) %out, float %u0, float %u1, float %u2, float %u3) {
entry:
  %lid = call i16 @llvm.genx.GenISA.simdLaneId()
  %x = uitofp i16 %lid to float
  %y = fadd float %x, 1.000000e+00
  %a0 = insertelement <4 x float> undef, float %x, i32 0
  %a1 = insertelement <4 x float> %a0, float %y, i32 1
  %a2 = insertelement <4 x float> %a1, float %x, i32 2
  %a = insertelement <4 x float> %a2, float %y, i32 3
  %b0 = insertelement <4 x float> undef, float %y, i32 0
  %b1 = insertelement <4 x float> %b0, float %x, i32 1
  %b2 = insertelement <4 x float> %b1, float %y, i32 2
  %b = insertelement <4 x float> %b2, float %x, i32 3
  %ua0 = insertelement <4 x float> undef, float %u0, i32 0
  %ua1 = insertelement <4 x float> %ua0, float %u1, i32 1
  %ua2 = insertelement <4 x float> %ua1, float %u2, i32 2
  %ua = insertelement <4 x float> %ua2, float %u3, i32 3
  %ub0 = insertelement <4 x float> undef, float %u3, i32 0
  %ub1 = insertelement <4 x float> %ub0, float %u2, i32 1
  %ub2 = insertelement <4 x float> %ub1, float %u1, i32 2
  %ub = insertelement <4 x float> %ub2, float %u0, i32 3
  %c = fcmp olt <4 x float> %ua, %ub
  %s = select <4 x i1> %c, <4 x float> %ub, <4 x float> %ua
  %u = fmul <4 x float> %s, %ua
  %w = fadd <4 x float> %u, %a
  %e = extractelement <4 x float> %w, i32 3
  %idx = zext i16 %lid to i64
  %p = getelementptr float, ptr addrspace(1) %out, i64 %idx
  store float %e, ptr addrspace(1) %p, align 4
  ret void
}

;==== uniform_cmp_extract_select: igc_opt -S --opaque-pointers -dce
; define spir_kernel void @uniform_cmp_extract_select(ptr addrspace(1) %out, float %u0, float %u1, float %u2, float %u3) {
; entry:
;   %lid = call i16 @llvm.genx.GenISA.simdLaneId()
;   %x = uitofp i16 %lid to float
;   %y = fadd float %x, 1.000000e+00
;   %a0 = insertelement <4 x float> undef, float %x, i32 0
;   %a1 = insertelement <4 x float> %a0, float %y, i32 1
;   %a2 = insertelement <4 x float> %a1, float %x, i32 2
;   %a = insertelement <4 x float> %a2, float %y, i32 3
;   %b0 = insertelement <4 x float> undef, float %y, i32 0
;   %b1 = insertelement <4 x float> %b0, float %x, i32 1
;   %b2 = insertelement <4 x float> %b1, float %y, i32 2
;   %b = insertelement <4 x float> %b2, float %x, i32 3
;   %ua0 = insertelement <4 x float> undef, float %u0, i32 0
;   %ua1 = insertelement <4 x float> %ua0, float %u1, i32 1
;   %ua2 = insertelement <4 x float> %ua1, float %u2, i32 2
;   %ua = insertelement <4 x float> %ua2, float %u3, i32 3
;   %ub0 = insertelement <4 x float> undef, float %u3, i32 0
;   %ub1 = insertelement <4 x float> %ub0, float %u2, i32 1
;   %ub2 = insertelement <4 x float> %ub1, float %u1, i32 2
;   %ub = insertelement <4 x float> %ub2, float %u0, i32 3
;   %c = fcmp olt <4 x float> %ua, %ub
;   %c2 = extractelement <4 x i1> %c, i32 2
;   %v = fmul <4 x float> %a, %b
;   %s = select i1 %c2, <4 x float> %v, <4 x float> %b
;   %w = fadd <4 x float> %s, %a
;   %e = extractelement <4 x float> %w, i32 3
;   %idx = zext i16 %lid to i64
;   %p = getelementptr float, ptr addrspace(1) %out, i64 %idx
;   store float %e, ptr addrspace(1) %p, align 4
;   ret void
; }
;
;==== uniform_cmp_extract_select: full vISA (DumpVISAASMToConsole, BMG SIMD32)
; .version 4.2
;
; .kernel "uniform_cmp_extract_select"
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
; .decl out v_type=G type=uq num_elts=1 align=qword
; .decl u0 v_type=G type=f num_elts=1 align=dword
; .decl u1 v_type=G type=f num_elts=1 align=dword
; .decl u2 v_type=G type=f num_elts=1 align=dword
; .decl u3 v_type=G type=f num_elts=1 align=dword
; .decl lid v_type=G type=w num_elts=32 align=wordx32
; .decl x v_type=G type=f num_elts=32 align=wordx32
; .decl lid_0v v_type=G type=uw num_elts=32 align=wordx32 alias=<lid, 0>
; .decl y v_type=G type=f num_elts=32 align=wordx32
; .decl a0 v_type=G type=f num_elts=128 align=wordx32
; .decl b0 v_type=G type=f num_elts=128 align=wordx32
; .decl ua0 v_type=G type=f num_elts=4 align=dword
; .decl ub0 v_type=G type=f num_elts=4 align=dword
; .decl V0032 v_type=G type=ud num_elts=1 align=dword
; .decl v v_type=G type=f num_elts=128 align=wordx32
; .decl s v_type=G type=f num_elts=128 align=wordx32
; .decl w v_type=G type=f num_elts=128 align=wordx32
; .decl idx v_type=G type=q num_elts=32 align=wordx32
; .decl p v_type=G type=uq num_elts=32 align=wordx32
; .decl V0033 v_type=G type=uq num_elts=32 align=wordx32
; .decl V0034 v_type=G type=uq num_elts=32 align=wordx32
; .decl V0035 v_type=G type=uq num_elts=32 align=wordx32
; .decl P1 v_type=P num_elts=4
; .decl P2 v_type=P num_elts=32
; .decl S0 v_type=S num_elts=1 v_name=S000
; .decl T6 v_type=T num_elts=1 v_name=T006
; .input out offset=0 size=8
; .input u0 offset=8 size=4
; .input u1 offset=12 size=4
; .input u2 offset=16 size=4
; .input u3 offset=20 size=4
; .kernel_attr Target="3d"
; .kernel_attr SimdSize=32
;
; .function "_main_0"
; _main_0:
;     mov (M1_NM, 8) lid(0,0)<1> 0x76543210:v                                      /// $1
;     add (M1_NM, 8) lid(0,8)<1> lid(0,0)<1;1,0> 0x8:w                             /// $2
;     add (M1_NM, 16) lid(0,16)<1> lid(0,0)<1;1,0> 0x10:w                          /// $3
;     mov (M1, 32) x(0,0)<1> lid_0v(0,0)<1;1,0>                                    /// $4
;     add (M1, 32) y(0,0)<1> x(0,0)<1;1,0> 0x3f800000:f                            /// $5
;     mov (M1, 32) a0(0,0)<1> x(0,0)<1;1,0>                                        /// $6
;     mov (M1, 32) a0(2,0)<1> y(0,0)<1;1,0>                                        /// $7
;     mov (M1, 32) a0(4,0)<1> x(0,0)<1;1,0>                                        /// $8
;     mov (M1, 32) a0(6,0)<1> y(0,0)<1;1,0>                                        /// $9
;     mov (M1, 32) b0(0,0)<1> y(0,0)<1;1,0>                                        /// $10
;     mov (M1, 32) b0(2,0)<1> x(0,0)<1;1,0>                                        /// $11
;     mov (M1, 32) b0(4,0)<1> y(0,0)<1;1,0>                                        /// $12
;     mov (M1, 32) b0(6,0)<1> x(0,0)<1;1,0>                                        /// $13
;     mov (M1_NM, 1) ua0(0,0)<1> u0(0,0)<0;1,0>                                    /// $14
;     mov (M1_NM, 1) ua0(0,1)<1> u1(0,0)<0;1,0>                                    /// $15
;     mov (M1_NM, 1) ua0(0,2)<1> u2(0,0)<0;1,0>                                    /// $16
;     mov (M1_NM, 1) ua0(0,3)<1> u3(0,0)<0;1,0>                                    /// $17
;     mov (M1_NM, 1) ub0(0,0)<1> u3(0,0)<0;1,0>                                    /// $18
;     mov (M1_NM, 1) ub0(0,1)<1> u2(0,0)<0;1,0>                                    /// $19
;     mov (M1_NM, 1) ub0(0,2)<1> u1(0,0)<0;1,0>                                    /// $20
;     mov (M1_NM, 1) ub0(0,3)<1> u0(0,0)<0;1,0>                                    /// $21
;     cmp.lt (M1_NM, 4) P1 ua0(0,0)<1;1,0> ub0(0,0)<1;1,0>                         /// $22
;     mov (M1_NM, 1) V0032(0,0)<1> P1                                              /// $23
;     and (M1_NM, 1) V0032(0,0)<1> V0032(0,0)<0;1,0> 0x4:ud                        /// $24
;     cmp.ne (M1_NM, 32) P2 V0032(0,0)<0;1,0> 0x0:ud                               /// $25
;     mul (M1, 32) v(0,0)<1> a0(0,0)<1;1,0> b0(0,0)<1;1,0>                         /// $26
;     mul (M1, 32) v(2,0)<1> a0(2,0)<1;1,0> b0(2,0)<1;1,0>                         /// $27
;     mul (M1, 32) v(4,0)<1> a0(4,0)<1;1,0> b0(4,0)<1;1,0>                         /// $28
;     mul (M1, 32) v(6,0)<1> a0(6,0)<1;1,0> b0(6,0)<1;1,0>                         /// $29
;     (P2) sel (M1, 32) s(0,0)<1> v(0,0)<1;1,0> b0(0,0)<1;1,0>                     /// $30
;     (P2) sel (M1, 32) s(2,0)<1> v(2,0)<1;1,0> b0(2,0)<1;1,0>                     /// $31
;     (P2) sel (M1, 32) s(4,0)<1> v(4,0)<1;1,0> b0(4,0)<1;1,0>                     /// $32
;     (P2) sel (M1, 32) s(6,0)<1> v(6,0)<1;1,0> b0(6,0)<1;1,0>                     /// $33
;     add (M1, 32) w(0,0)<1> s(0,0)<1;1,0> a0(0,0)<1;1,0>                          /// $34
;     add (M1, 32) w(2,0)<1> s(2,0)<1;1,0> a0(2,0)<1;1,0>                          /// $35
;     add (M1, 32) w(4,0)<1> s(4,0)<1;1,0> a0(4,0)<1;1,0>                          /// $36
;     add (M1, 32) w(6,0)<1> s(6,0)<1;1,0> a0(6,0)<1;1,0>                          /// $37
;     mov (M1, 32) idx(0,0)<1> lid_0v(0,0)<1;1,0>                                  /// $38
;     shl (M1, 32) V0034(0,0)<1> idx(0,0)<1;1,0> 0x2:ud                            /// $39
;     add (M1, 32) V0035(0,0)<1> out(0,0)<0;1,0> V0034(0,0)<1;1,0>                 /// $40
;     mov (M1, 32) p(0,0)<1> V0035(0,0)<1;1,0>                                     /// $41
;     lsc_store.ugm (M1, 32)  flat[p]:a64  w.384:d32                               /// $42
;     ret (M1, 1)                                                                  /// $43
;
; //Platform: XE2
; //Build option: "-enableUnsafeCP_DF -wideMulMadOpsEn -enableCoalesceScalarMoves -supportLSCImmScale 0 -samplerHeaderWA -enablePreemptionR0Only -noStitchExternFunc -emitCrossThreadOffR0Reloc -abortOnSpill 4 -enableBundleCR 3 -freqBasedSpillCost 8 -freqBasedSpillCostFunc 1 -boundsChecking -nopresched -nodpsendreorder -PVCSendWARWA -dumpcommonisa -isaasmToConsole -printHexFloatInAsm -noverifyCISA -enableHalfLSC -partialInt64 -activeThreadsOnlyBarrier -GRFBumpUpNumber 2 "
;==== end of uniform_cmp_extract_select dumps

define spir_kernel void @uniform_cmp_extract_select(ptr addrspace(1) %out, float %u0, float %u1, float %u2, float %u3) {
entry:
  %lid = call i16 @llvm.genx.GenISA.simdLaneId()
  %x = uitofp i16 %lid to float
  %y = fadd float %x, 1.000000e+00
  %a0 = insertelement <4 x float> undef, float %x, i32 0
  %a1 = insertelement <4 x float> %a0, float %y, i32 1
  %a2 = insertelement <4 x float> %a1, float %x, i32 2
  %a = insertelement <4 x float> %a2, float %y, i32 3
  %b0 = insertelement <4 x float> undef, float %y, i32 0
  %b1 = insertelement <4 x float> %b0, float %x, i32 1
  %b2 = insertelement <4 x float> %b1, float %y, i32 2
  %b = insertelement <4 x float> %b2, float %x, i32 3
  %ua0 = insertelement <4 x float> undef, float %u0, i32 0
  %ua1 = insertelement <4 x float> %ua0, float %u1, i32 1
  %ua2 = insertelement <4 x float> %ua1, float %u2, i32 2
  %ua = insertelement <4 x float> %ua2, float %u3, i32 3
  %ub0 = insertelement <4 x float> undef, float %u3, i32 0
  %ub1 = insertelement <4 x float> %ub0, float %u2, i32 1
  %ub2 = insertelement <4 x float> %ub1, float %u1, i32 2
  %ub = insertelement <4 x float> %ub2, float %u0, i32 3
  %c = fcmp olt <4 x float> %ua, %ub
  %c2 = extractelement <4 x i1> %c, i32 2
  %v = fmul <4 x float> %a, %b
  %s = select i1 %c2, <4 x float> %v, <4 x float> %b
  %w = fadd <4 x float> %s, %a
  %e = extractelement <4 x float> %w, i32 3
  %idx = zext i16 %lid to i64
  %p = getelementptr float, ptr addrspace(1) %out, i64 %idx
  store float %e, ptr addrspace(1) %p, align 4
  ret void
}

;==== uniform_cmp_select_32: igc_opt -S --opaque-pointers -dce
; define spir_kernel void @uniform_cmp_select_32(ptr addrspace(1) %out, <32 x float> %x32, <32 x float> %y32) {
; entry:
;   %lid = call i16 @llvm.genx.GenISA.simdLaneId()
;   %c = fcmp olt <32 x float> %x32, %y32
;   %s = select <32 x i1> %c, <32 x float> %y32, <32 x float> %x32
;   %z = fadd <32 x float> %s, %y32
;   %e = extractelement <32 x float> %z, i32 31
;   %idx = zext i16 %lid to i64
;   %p = getelementptr float, ptr addrspace(1) %out, i64 %idx
;   store float %e, ptr addrspace(1) %p, align 4
;   ret void
; }
;
;==== uniform_cmp_select_32: full vISA (DumpVISAASMToConsole, BMG SIMD32)
; .version 4.2
;
; .kernel "uniform_cmp_select_32"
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
; .decl out v_type=G type=uq num_elts=1 align=qword
; .decl x32 v_type=G type=f num_elts=32 align=dword
; .decl y32 v_type=G type=f num_elts=32 align=dword
; .decl lid v_type=G type=w num_elts=32 align=wordx32
; .decl s v_type=G type=f num_elts=32 align=dword
; .decl z v_type=G type=f num_elts=32 align=dword
; .decl idx v_type=G type=q num_elts=32 align=wordx32
; .decl lid_0v v_type=G type=uw num_elts=32 align=wordx32 alias=<lid, 0>
; .decl p v_type=G type=uq num_elts=32 align=wordx32
; .decl V0032 v_type=G type=uq num_elts=32 align=wordx32
; .decl V0033 v_type=G type=uq num_elts=32 align=wordx32
; .decl V0034 v_type=G type=uq num_elts=32 align=wordx32
; .decl zBroadcast v_type=G type=f num_elts=32 align=wordx32
; .decl P1 v_type=P num_elts=32
; .decl S0 v_type=S num_elts=1 v_name=S000
; .decl T6 v_type=T num_elts=1 v_name=T006
; .input out offset=0 size=8
; .input x32 offset=128 size=128
; .input y32 offset=256 size=128
; .kernel_attr Target="3d"
; .kernel_attr SimdSize=32
;
; .function "_main_0"
; _main_0:
;     mov (M1_NM, 8) lid(0,0)<1> 0x76543210:v                                      /// $1
;     add (M1_NM, 8) lid(0,8)<1> lid(0,0)<1;1,0> 0x8:w                             /// $2
;     add (M1_NM, 16) lid(0,16)<1> lid(0,0)<1;1,0> 0x10:w                          /// $3
;     cmp.lt (M1_NM, 32) P1 x32(0,0)<1;1,0> y32(0,0)<1;1,0>                        /// $4
;     (P1) sel (M1_NM, 32) s(0,0)<1> y32(0,0)<1;1,0> x32(0,0)<1;1,0>               /// $5
;     add (M1_NM, 32) z(0,0)<1> s(0,0)<1;1,0> y32(0,0)<1;1,0>                      /// $6
;     mov (M1, 32) idx(0,0)<1> lid_0v(0,0)<1;1,0>                                  /// $7
;     shl (M1, 32) V0033(0,0)<1> idx(0,0)<1;1,0> 0x2:ud                            /// $8
;     add (M1, 32) V0034(0,0)<1> out(0,0)<0;1,0> V0033(0,0)<1;1,0>                 /// $9
;     mov (M1, 32) p(0,0)<1> V0034(0,0)<1;1,0>                                     /// $10
;     mov (M1, 32) zBroadcast(0,0)<1> z(1,15)<0;1,0>                               /// $11
;     lsc_store.ugm (M1, 32)  flat[p]:a64  zBroadcast:d32                          /// $12
;     ret (M1, 1)                                                                  /// $13
;
; //Platform: XE2
; //Build option: "-enableUnsafeCP_DF -wideMulMadOpsEn -enableCoalesceScalarMoves -supportLSCImmScale 0 -samplerHeaderWA -enablePreemptionR0Only -noStitchExternFunc -emitCrossThreadOffR0Reloc -abortOnSpill 4 -enableBundleCR 3 -freqBasedSpillCost 8 -freqBasedSpillCostFunc 1 -boundsChecking -nopresched -nodpsendreorder -PVCSendWARWA -dumpcommonisa -isaasmToConsole -printHexFloatInAsm -noverifyCISA -enableHalfLSC -partialInt64 -activeThreadsOnlyBarrier -GRFBumpUpNumber 2 "
;==== end of uniform_cmp_select_32 dumps

define spir_kernel void @uniform_cmp_select_32(ptr addrspace(1) %out, <32 x float> %x32, <32 x float> %y32) {
entry:
  %lid = call i16 @llvm.genx.GenISA.simdLaneId()
  %c = fcmp olt <32 x float> %x32, %y32
  %s = select <32 x i1> %c, <32 x float> %y32, <32 x float> %x32
  %z = fadd <32 x float> %s, %y32
  %e = extractelement <32 x float> %z, i32 31
  %idx = zext i16 %lid to i64
  %p = getelementptr float, ptr addrspace(1) %out, i64 %idx
  store float %e, ptr addrspace(1) %p, align 4
  ret void
}

declare i16 @llvm.genx.GenISA.simdLaneId()

!igc.functions = !{!100, !101, !102, !103}
!100 = !{ptr @select_lane_cond, !1}
!101 = !{ptr @uniform_cmp_select, !1}
!102 = !{ptr @uniform_cmp_extract_select, !1}
!103 = !{ptr @uniform_cmp_select_32, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
!IGCMetadata = !{!3}
!3 = !{!"ModuleMD", !4}
!4 = !{!"FuncMD", !200, !201, !202, !203, !204, !205, !206, !207}
!200 = !{!"FuncMDMap[0]", ptr @select_lane_cond}
!201 = !{!"FuncMDValue[0]", !300, !13}
!300 = !{!"resAllocMD", !310}
!310 = !{!"argAllocMDList", !9}
!202 = !{!"FuncMDMap[1]", ptr @uniform_cmp_select}
!203 = !{!"FuncMDValue[1]", !301, !13}
!301 = !{!"resAllocMD", !311}
!311 = !{!"argAllocMDList", !9, !9, !9, !9, !9}
!204 = !{!"FuncMDMap[2]", ptr @uniform_cmp_extract_select}
!205 = !{!"FuncMDValue[2]", !302, !13}
!302 = !{!"resAllocMD", !312}
!312 = !{!"argAllocMDList", !9, !9, !9, !9, !9}
!206 = !{!"FuncMDMap[3]", ptr @uniform_cmp_select_32}
!207 = !{!"FuncMDValue[3]", !303, !13}
!303 = !{!"resAllocMD", !313}
!313 = !{!"argAllocMDList", !9, !9, !9}
!9 = !{!"argAllocMDListVec[0]", !10, !11, !12}
!10 = !{!"type", i32 0}
!11 = !{!"extensionType", i32 -1}
!12 = !{!"indexType", i32 -1}
!13 = !{!"requiredSubGroupSize", i32 32}
