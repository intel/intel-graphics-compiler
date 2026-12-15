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

; CHECK-LABEL: .kernel "fptrunc_non_uniform"
; CHECK: .decl h v_type=G type=hf num_elts=128 align=wordx32
; CHECK: mov (M1, 32) h(0,0)<1> v(0,0)<1;1,0>
; CHECK: mov (M1, 32) h(1,0)<1> v(2,0)<1;1,0>
; CHECK: mov (M1, 32) h(2,0)<1> v(4,0)<1;1,0>
; CHECK: mov (M1, 32) h(3,0)<1> v(6,0)<1;1,0>
; CHECK: mov (M1, 32) e(0,0)<1> h(3,0)<1;1,0>
; CHECK: lsc_store.ugm (M1, 32)  flat[p]:a64  e:d32

; CHECK-LABEL: .kernel "fptrunc_uniform"
; CHECK: .decl h v_type=G type=hf num_elts=4 align=word
; CHECK: mov (M1_NM, 1) h(0,0)<1> v(0,0)<0;1,0>
; CHECK: mov (M1_NM, 1) h(0,1)<1> v(0,1)<0;1,0>
; CHECK: mov (M1_NM, 1) h(0,2)<1> v(0,2)<0;1,0>
; CHECK: mov (M1_NM, 1) h(0,3)<1> v(0,3)<0;1,0>
; CHECK: mov (M1_NM, 1) e(0,0)<1> h(0,3)<0;1,0>
; CHECK: lsc_store.ugm (M1, 32)  flat[p]:a64  eBroadcast:d32

; CHECK-LABEL: .kernel "shl_non_uniform"
; CHECK: shl (M1, 32) s(0,0)<1> i0(0,0)<1;1,0> [[SHAMT:V[0-9]+]](0,0)<0;1,0>
; CHECK: shl (M1, 32) s(2,0)<1> i0(2,0)<1;1,0> [[SHAMT]](0,1)<0;1,0>
; CHECK: shl (M1, 32) s(4,0)<1> i0(4,0)<1;1,0> [[SHAMT]](0,2)<0;1,0>
; CHECK: shl (M1, 32) s(6,0)<1> i0(6,0)<1;1,0> [[SHAMT]](0,3)<0;1,0>
; CHECK: add (M1, 32) t(0,0)<1> s(0,0)<1;1,0> i0(0,0)<1;1,0>
; CHECK: add (M1, 32) t(2,0)<1> s(2,0)<1;1,0> i0(2,0)<1;1,0>
; CHECK: add (M1, 32) t(4,0)<1> s(4,0)<1;1,0> i0(4,0)<1;1,0>
; CHECK: add (M1, 32) t(6,0)<1> s(6,0)<1;1,0> i0(6,0)<1;1,0>
; CHECK: mov (M1, 32) t3(0,0)<1> t(6,0)<1;1,0>
; CHECK: lsc_store.ugm (M1, 32)  flat[p]:a64  t3_0v:d32

;==== fptrunc_non_uniform: igc_opt -S --opaque-pointers -dce
; define spir_kernel void @fptrunc_non_uniform(ptr addrspace(1) %out) {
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
;   %v = fmul <4 x float> %a, %b
;   %h = fptrunc <4 x float> %v to <4 x half>
;   %h3 = extractelement <4 x half> %h, i32 3
;   %e = fpext half %h3 to float
;   %idx = zext i16 %lid to i64
;   %p = getelementptr float, ptr addrspace(1) %out, i64 %idx
;   store float %e, ptr addrspace(1) %p, align 4
;   ret void
; }
;
;==== fptrunc_non_uniform: full vISA (DumpVISAASMToConsole, BMG SIMD32)
; .version 4.2
;
; .kernel "fptrunc_non_uniform"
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
; .decl h v_type=G type=hf num_elts=128 align=wordx32
; .decl e v_type=G type=f num_elts=32 align=wordx32
; .decl idx v_type=G type=q num_elts=32 align=wordx32
; .decl p v_type=G type=uq num_elts=32 align=wordx32
; .decl V0032 v_type=G type=uq num_elts=32 align=wordx32
; .decl V0033 v_type=G type=uq num_elts=32 align=wordx32
; .decl V0034 v_type=G type=uq num_elts=32 align=wordx32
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
;     mul (M1, 32) v(0,0)<1> a0(0,0)<1;1,0> b0(0,0)<1;1,0>                         /// $14
;     mul (M1, 32) v(2,0)<1> a0(2,0)<1;1,0> b0(2,0)<1;1,0>                         /// $15
;     mul (M1, 32) v(4,0)<1> a0(4,0)<1;1,0> b0(4,0)<1;1,0>                         /// $16
;     mul (M1, 32) v(6,0)<1> a0(6,0)<1;1,0> b0(6,0)<1;1,0>                         /// $17
;     mov (M1, 32) h(0,0)<1> v(0,0)<1;1,0>                                         /// $18
;     mov (M1, 32) h(1,0)<1> v(2,0)<1;1,0>                                         /// $19
;     mov (M1, 32) h(2,0)<1> v(4,0)<1;1,0>                                         /// $20
;     mov (M1, 32) h(3,0)<1> v(6,0)<1;1,0>                                         /// $21
;     mov (M1, 32) e(0,0)<1> h(3,0)<1;1,0>                                         /// $22
;     mov (M1, 32) idx(0,0)<1> lid_0v(0,0)<1;1,0>                                  /// $23
;     shl (M1, 32) V0033(0,0)<1> idx(0,0)<1;1,0> 0x2:ud                            /// $24
;     add (M1, 32) V0034(0,0)<1> out(0,0)<0;1,0> V0033(0,0)<1;1,0>                 /// $25
;     mov (M1, 32) p(0,0)<1> V0034(0,0)<1;1,0>                                     /// $26
;     lsc_store.ugm (M1, 32)  flat[p]:a64  e:d32                                   /// $27
;     ret (M1, 1)                                                                  /// $28
;
; //Platform: XE2
; //Build option: "-enableUnsafeCP_DF -wideMulMadOpsEn -enableCoalesceScalarMoves -supportLSCImmScale 0 -samplerHeaderWA -enablePreemptionR0Only -noStitchExternFunc -emitCrossThreadOffR0Reloc -abortOnSpill 4 -enableBundleCR 3 -freqBasedSpillCost 8 -freqBasedSpillCostFunc 1 -boundsChecking -nopresched -nodpsendreorder -PVCSendWARWA -dumpcommonisa -isaasmToConsole -printHexFloatInAsm -noverifyCISA -enableHalfLSC -partialInt64 -activeThreadsOnlyBarrier -GRFBumpUpNumber 2 "
;==== end of fptrunc_non_uniform dumps

define spir_kernel void @fptrunc_non_uniform(ptr addrspace(1) %out) {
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
  %v = fmul <4 x float> %a, %b
  %h = fptrunc <4 x float> %v to <4 x half>
  %h3 = extractelement <4 x half> %h, i32 3
  %e = fpext half %h3 to float
  %idx = zext i16 %lid to i64
  %p = getelementptr float, ptr addrspace(1) %out, i64 %idx
  store float %e, ptr addrspace(1) %p, align 4
  ret void
}

;==== fptrunc_uniform: igc_opt -S --opaque-pointers -dce
; define spir_kernel void @fptrunc_uniform(ptr addrspace(1) %out, float %u0, float %u1, float %u2, float %u3) {
; entry:
;   %lid = call i16 @llvm.genx.GenISA.simdLaneId()
;   %ua0 = insertelement <4 x float> undef, float %u0, i32 0
;   %ua1 = insertelement <4 x float> %ua0, float %u1, i32 1
;   %ua2 = insertelement <4 x float> %ua1, float %u2, i32 2
;   %ua = insertelement <4 x float> %ua2, float %u3, i32 3
;   %ub0 = insertelement <4 x float> undef, float %u3, i32 0
;   %ub1 = insertelement <4 x float> %ub0, float %u2, i32 1
;   %ub2 = insertelement <4 x float> %ub1, float %u1, i32 2
;   %ub = insertelement <4 x float> %ub2, float %u0, i32 3
;   %v = fmul <4 x float> %ua, %ub
;   %h = fptrunc <4 x float> %v to <4 x half>
;   %h3 = extractelement <4 x half> %h, i32 3
;   %e = fpext half %h3 to float
;   %idx = zext i16 %lid to i64
;   %p = getelementptr float, ptr addrspace(1) %out, i64 %idx
;   store float %e, ptr addrspace(1) %p, align 4
;   ret void
; }
;
;==== fptrunc_uniform: full vISA (DumpVISAASMToConsole, BMG SIMD32)
; .version 4.2
;
; .kernel "fptrunc_uniform"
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
; .decl ua0 v_type=G type=f num_elts=4 align=dword
; .decl ub0 v_type=G type=f num_elts=4 align=dword
; .decl v v_type=G type=f num_elts=4 align=dword
; .decl h v_type=G type=hf num_elts=4 align=word
; .decl e v_type=G type=f num_elts=1 align=dword
; .decl idx v_type=G type=q num_elts=32 align=wordx32
; .decl lid_0v v_type=G type=uw num_elts=32 align=wordx32 alias=<lid, 0>
; .decl p v_type=G type=uq num_elts=32 align=wordx32
; .decl V0032 v_type=G type=uq num_elts=32 align=wordx32
; .decl V0033 v_type=G type=uq num_elts=32 align=wordx32
; .decl V0034 v_type=G type=uq num_elts=32 align=wordx32
; .decl eBroadcast v_type=G type=f num_elts=32 align=wordx32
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
;     mov (M1_NM, 1) ua0(0,0)<1> u0(0,0)<0;1,0>                                    /// $4
;     mov (M1_NM, 1) ua0(0,1)<1> u1(0,0)<0;1,0>                                    /// $5
;     mov (M1_NM, 1) ua0(0,2)<1> u2(0,0)<0;1,0>                                    /// $6
;     mov (M1_NM, 1) ua0(0,3)<1> u3(0,0)<0;1,0>                                    /// $7
;     mov (M1_NM, 1) ub0(0,0)<1> u3(0,0)<0;1,0>                                    /// $8
;     mov (M1_NM, 1) ub0(0,1)<1> u2(0,0)<0;1,0>                                    /// $9
;     mov (M1_NM, 1) ub0(0,2)<1> u1(0,0)<0;1,0>                                    /// $10
;     mov (M1_NM, 1) ub0(0,3)<1> u0(0,0)<0;1,0>                                    /// $11
;     mul (M1_NM, 4) v(0,0)<1> ua0(0,0)<1;1,0> ub0(0,0)<1;1,0>                     /// $12
;     mov (M1_NM, 1) h(0,0)<1> v(0,0)<0;1,0>                                       /// $13
;     mov (M1_NM, 1) h(0,1)<1> v(0,1)<0;1,0>                                       /// $14
;     mov (M1_NM, 1) h(0,2)<1> v(0,2)<0;1,0>                                       /// $15
;     mov (M1_NM, 1) h(0,3)<1> v(0,3)<0;1,0>                                       /// $16
;     mov (M1_NM, 1) e(0,0)<1> h(0,3)<0;1,0>                                       /// $17
;     mov (M1, 32) idx(0,0)<1> lid_0v(0,0)<1;1,0>                                  /// $18
;     shl (M1, 32) V0033(0,0)<1> idx(0,0)<1;1,0> 0x2:ud                            /// $19
;     add (M1, 32) V0034(0,0)<1> out(0,0)<0;1,0> V0033(0,0)<1;1,0>                 /// $20
;     mov (M1, 32) p(0,0)<1> V0034(0,0)<1;1,0>                                     /// $21
;     mov (M1, 32) eBroadcast(0,0)<1> e(0,0)<0;1,0>                                /// $22
;     lsc_store.ugm (M1, 32)  flat[p]:a64  eBroadcast:d32                          /// $23
;     ret (M1, 1)                                                                  /// $24
;
; //Platform: XE2
; //Build option: "-enableUnsafeCP_DF -wideMulMadOpsEn -enableCoalesceScalarMoves -supportLSCImmScale 0 -samplerHeaderWA -enablePreemptionR0Only -noStitchExternFunc -emitCrossThreadOffR0Reloc -abortOnSpill 4 -enableBundleCR 3 -freqBasedSpillCost 8 -freqBasedSpillCostFunc 1 -boundsChecking -nopresched -nodpsendreorder -PVCSendWARWA -dumpcommonisa -isaasmToConsole -printHexFloatInAsm -noverifyCISA -enableHalfLSC -partialInt64 -activeThreadsOnlyBarrier -GRFBumpUpNumber 2 "
;==== end of fptrunc_uniform dumps

define spir_kernel void @fptrunc_uniform(ptr addrspace(1) %out, float %u0, float %u1, float %u2, float %u3) {
entry:
  %lid = call i16 @llvm.genx.GenISA.simdLaneId()
  %ua0 = insertelement <4 x float> undef, float %u0, i32 0
  %ua1 = insertelement <4 x float> %ua0, float %u1, i32 1
  %ua2 = insertelement <4 x float> %ua1, float %u2, i32 2
  %ua = insertelement <4 x float> %ua2, float %u3, i32 3
  %ub0 = insertelement <4 x float> undef, float %u3, i32 0
  %ub1 = insertelement <4 x float> %ub0, float %u2, i32 1
  %ub2 = insertelement <4 x float> %ub1, float %u1, i32 2
  %ub = insertelement <4 x float> %ub2, float %u0, i32 3
  %v = fmul <4 x float> %ua, %ub
  %h = fptrunc <4 x float> %v to <4 x half>
  %h3 = extractelement <4 x half> %h, i32 3
  %e = fpext half %h3 to float
  %idx = zext i16 %lid to i64
  %p = getelementptr float, ptr addrspace(1) %out, i64 %idx
  store float %e, ptr addrspace(1) %p, align 4
  ret void
}

;==== shl_non_uniform: igc_opt -S --opaque-pointers -dce
; define spir_kernel void @shl_non_uniform(ptr addrspace(1) %out) {
; entry:
;   %lid = call i16 @llvm.genx.GenISA.simdLaneId()
;   %li = zext i16 %lid to i32
;   %i0 = insertelement <4 x i32> undef, i32 %li, i32 0
;   %i1 = insertelement <4 x i32> %i0, i32 %li, i32 1
;   %i2 = insertelement <4 x i32> %i1, i32 %li, i32 2
;   %iv = insertelement <4 x i32> %i2, i32 %li, i32 3
;   %s = shl <4 x i32> %iv, <i32 1, i32 2, i32 3, i32 4>
;   %t = add <4 x i32> %s, %iv
;   %t3 = extractelement <4 x i32> %t, i32 3
;   %e = bitcast i32 %t3 to float
;   %idx = zext i16 %lid to i64
;   %p = getelementptr float, ptr addrspace(1) %out, i64 %idx
;   store float %e, ptr addrspace(1) %p, align 4
;   ret void
; }
;
;==== shl_non_uniform: full vISA (DumpVISAASMToConsole, BMG SIMD32)
; .version 4.2
;
; .kernel "shl_non_uniform"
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
; .decl li v_type=G type=d num_elts=32 align=wordx32
; .decl lid_0v v_type=G type=uw num_elts=32 align=wordx32 alias=<lid, 0>
; .decl i0 v_type=G type=d num_elts=128 align=wordx32
; .decl s v_type=G type=d num_elts=128 align=wordx32
; .decl V0032 v_type=G type=d num_elts=4 align=wordx32
; .decl t v_type=G type=d num_elts=128 align=wordx32
; .decl t3 v_type=G type=d num_elts=32 align=wordx32
; .decl t3_0v v_type=G type=f num_elts=32 align=wordx32 alias=<t3, 0>
; .decl idx v_type=G type=q num_elts=32 align=wordx32
; .decl p v_type=G type=uq num_elts=32 align=wordx32
; .decl V0033 v_type=G type=uq num_elts=32 align=wordx32
; .decl V0034 v_type=G type=uq num_elts=32 align=wordx32
; .decl V0035 v_type=G type=uq num_elts=32 align=wordx32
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
;     mov (M1, 32) li(0,0)<1> lid_0v(0,0)<1;1,0>                                   /// $4
;     mov (M1, 32) i0(0,0)<1> li(0,0)<1;1,0>                                       /// $5
;     mov (M1, 32) i0(2,0)<1> li(0,0)<1;1,0>                                       /// $6
;     mov (M1, 32) i0(4,0)<1> li(0,0)<1;1,0>                                       /// $7
;     mov (M1, 32) i0(6,0)<1> li(0,0)<1;1,0>                                       /// $8
;     mov (M1_NM, 1) V0032(0,0)<1> 0x1:d                                           /// $9
;     mov (M1_NM, 1) V0032(0,1)<1> 0x2:d                                           /// $10
;     mov (M1_NM, 1) V0032(0,2)<1> 0x3:d                                           /// $11
;     mov (M1_NM, 1) V0032(0,3)<1> 0x4:d                                           /// $12
;     shl (M1, 32) s(0,0)<1> i0(0,0)<1;1,0> V0032(0,0)<0;1,0>                      /// $13
;     shl (M1, 32) s(2,0)<1> i0(2,0)<1;1,0> V0032(0,1)<0;1,0>                      /// $14
;     shl (M1, 32) s(4,0)<1> i0(4,0)<1;1,0> V0032(0,2)<0;1,0>                      /// $15
;     shl (M1, 32) s(6,0)<1> i0(6,0)<1;1,0> V0032(0,3)<0;1,0>                      /// $16
;     add (M1, 32) t(0,0)<1> s(0,0)<1;1,0> i0(0,0)<1;1,0>                          /// $17
;     add (M1, 32) t(2,0)<1> s(2,0)<1;1,0> i0(2,0)<1;1,0>                          /// $18
;     add (M1, 32) t(4,0)<1> s(4,0)<1;1,0> i0(4,0)<1;1,0>                          /// $19
;     add (M1, 32) t(6,0)<1> s(6,0)<1;1,0> i0(6,0)<1;1,0>                          /// $20
;     mov (M1, 32) t3(0,0)<1> t(6,0)<1;1,0>                                        /// $21
;     mov (M1, 32) idx(0,0)<1> lid_0v(0,0)<1;1,0>                                  /// $22
;     shl (M1, 32) V0034(0,0)<1> idx(0,0)<1;1,0> 0x2:ud                            /// $23
;     add (M1, 32) V0035(0,0)<1> out(0,0)<0;1,0> V0034(0,0)<1;1,0>                 /// $24
;     mov (M1, 32) p(0,0)<1> V0035(0,0)<1;1,0>                                     /// $25
;     lsc_store.ugm (M1, 32)  flat[p]:a64  t3_0v:d32                               /// $26
;     ret (M1, 1)                                                                  /// $27
;
; //Platform: XE2
; //Build option: "-enableUnsafeCP_DF -wideMulMadOpsEn -enableCoalesceScalarMoves -supportLSCImmScale 0 -samplerHeaderWA -enablePreemptionR0Only -noStitchExternFunc -emitCrossThreadOffR0Reloc -abortOnSpill 4 -enableBundleCR 3 -freqBasedSpillCost 8 -freqBasedSpillCostFunc 1 -boundsChecking -nopresched -nodpsendreorder -PVCSendWARWA -dumpcommonisa -isaasmToConsole -printHexFloatInAsm -noverifyCISA -enableHalfLSC -partialInt64 -activeThreadsOnlyBarrier -GRFBumpUpNumber 2 "
;==== end of shl_non_uniform dumps

define spir_kernel void @shl_non_uniform(ptr addrspace(1) %out) {
entry:
  %lid = call i16 @llvm.genx.GenISA.simdLaneId()
  %li = zext i16 %lid to i32
  %i0 = insertelement <4 x i32> undef, i32 %li, i32 0
  %i1 = insertelement <4 x i32> %i0, i32 %li, i32 1
  %i2 = insertelement <4 x i32> %i1, i32 %li, i32 2
  %iv = insertelement <4 x i32> %i2, i32 %li, i32 3
  %s = shl <4 x i32> %iv, <i32 1, i32 2, i32 3, i32 4>
  %t = add <4 x i32> %s, %iv
  %t3 = extractelement <4 x i32> %t, i32 3
  %e = bitcast i32 %t3 to float
  %idx = zext i16 %lid to i64
  %p = getelementptr float, ptr addrspace(1) %out, i64 %idx
  store float %e, ptr addrspace(1) %p, align 4
  ret void
}

declare i16 @llvm.genx.GenISA.simdLaneId()

!igc.functions = !{!100, !101, !102}
!100 = !{ptr @fptrunc_non_uniform, !1}
!101 = !{ptr @fptrunc_uniform, !1}
!102 = !{ptr @shl_non_uniform, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
!IGCMetadata = !{!3}
!3 = !{!"ModuleMD", !4}
!4 = !{!"FuncMD", !200, !201, !202, !203, !204, !205}
!200 = !{!"FuncMDMap[0]", ptr @fptrunc_non_uniform}
!201 = !{!"FuncMDValue[0]", !300, !13}
!300 = !{!"resAllocMD", !310}
!310 = !{!"argAllocMDList", !9}
!202 = !{!"FuncMDMap[1]", ptr @fptrunc_uniform}
!203 = !{!"FuncMDValue[1]", !301, !13}
!301 = !{!"resAllocMD", !311}
!311 = !{!"argAllocMDList", !9, !9, !9, !9, !9}
!204 = !{!"FuncMDMap[2]", ptr @shl_non_uniform}
!205 = !{!"FuncMDValue[2]", !302, !13}
!302 = !{!"resAllocMD", !312}
!312 = !{!"argAllocMDList", !9}
!9 = !{!"argAllocMDListVec[0]", !10, !11, !12}
!10 = !{!"type", i32 0}
!11 = !{!"extensionType", i32 -1}
!12 = !{!"indexType", i32 -1}
!13 = !{!"requiredSubGroupSize", i32 32}
