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

; CHECK: .decl vectorized_fmul v_type=G type=f num_elts=128 align=wordx32
; CHECK: .decl vectorized_fadd v_type=G type=f num_elts=128 align=wordx32
; CHECK: .decl vectorized_fsub v_type=G type=f num_elts=128 align=wordx32
; CHECK: .decl vectorized_fdiv v_type=G type=f num_elts=128 align=wordx32
; CHECK: .decl vectorized_inv v_type=G type=f num_elts=128 align=wordx32
; CHECK: .decl vectorized_max v_type=G type=f num_elts=128 align=wordx32
; CHECK: .decl vectorized_exp v_type=G type=f num_elts=128 align=wordx32
; CHECK: .decl vectorized_mad v_type=G type=f num_elts=128 align=wordx32
; CHECK: .kernel_attr SimdSize=32
; CHECK: mul (M1, 32) vectorized_fmul(0,0)<1> a0(0,0)<1;1,0> b0(0,0)<1;1,0>
; CHECK: mul (M1, 32) vectorized_fmul(2,0)<1> a0(2,0)<1;1,0> b0(2,0)<1;1,0>
; CHECK: mul (M1, 32) vectorized_fmul(4,0)<1> a0(4,0)<1;1,0> b0(4,0)<1;1,0>
; CHECK: mul (M1, 32) vectorized_fmul(6,0)<1> a0(6,0)<1;1,0> b0(6,0)<1;1,0>
; CHECK: add (M1, 32) vectorized_fadd(0,0)<1> a0(0,0)<1;1,0> b0(0,0)<1;1,0>
; CHECK: add (M1, 32) vectorized_fadd(2,0)<1> a0(2,0)<1;1,0> b0(2,0)<1;1,0>
; CHECK: add (M1, 32) vectorized_fadd(4,0)<1> a0(4,0)<1;1,0> b0(4,0)<1;1,0>
; CHECK: add (M1, 32) vectorized_fadd(6,0)<1> a0(6,0)<1;1,0> b0(6,0)<1;1,0>
; CHECK: add (M1, 32) vectorized_fsub(0,0)<1> vectorized_fadd(0,0)<1;1,0> (-)a0(0,0)<1;1,0>
; CHECK: add (M1, 32) vectorized_fsub(2,0)<1> vectorized_fadd(2,0)<1;1,0> (-)a0(2,0)<1;1,0>
; CHECK: add (M1, 32) vectorized_fsub(4,0)<1> vectorized_fadd(4,0)<1;1,0> (-)a0(4,0)<1;1,0>
; CHECK: add (M1, 32) vectorized_fsub(6,0)<1> vectorized_fadd(6,0)<1;1,0> (-)a0(6,0)<1;1,0>
; CHECK: div (M1, 32) vectorized_fdiv(0,0)<1> vectorized_fsub(0,0)<1;1,0> b0(0,0)<1;1,0>
; CHECK: div (M1, 32) vectorized_fdiv(2,0)<1> vectorized_fsub(2,0)<1;1,0> b0(2,0)<1;1,0>
; CHECK: div (M1, 32) vectorized_fdiv(4,0)<1> vectorized_fsub(4,0)<1;1,0> b0(4,0)<1;1,0>
; CHECK: div (M1, 32) vectorized_fdiv(6,0)<1> vectorized_fsub(6,0)<1;1,0> b0(6,0)<1;1,0>
; CHECK: inv (M1, 32) vectorized_inv(0,0)<1> vectorized_fdiv(0,0)<1;1,0>
; CHECK: inv (M1, 32) vectorized_inv(2,0)<1> vectorized_fdiv(2,0)<1;1,0>
; CHECK: inv (M1, 32) vectorized_inv(4,0)<1> vectorized_fdiv(4,0)<1;1,0>
; CHECK: inv (M1, 32) vectorized_inv(6,0)<1> vectorized_fdiv(6,0)<1;1,0>
; CHECK: max (M1, 32) vectorized_max(0,0)<1> vectorized_inv(0,0)<1;1,0> vectorized_fmul(0,0)<1;1,0>
; CHECK: max (M1, 32) vectorized_max(2,0)<1> vectorized_inv(2,0)<1;1,0> vectorized_fmul(2,0)<1;1,0>
; CHECK: max (M1, 32) vectorized_max(4,0)<1> vectorized_inv(4,0)<1;1,0> vectorized_fmul(4,0)<1;1,0>
; CHECK: max (M1, 32) vectorized_max(6,0)<1> vectorized_inv(6,0)<1;1,0> vectorized_fmul(6,0)<1;1,0>
; CHECK: exp (M1, 32) vectorized_exp(0,0)<1> vectorized_max(0,0)<1;1,0>
; CHECK: exp (M1, 32) vectorized_exp(2,0)<1> vectorized_max(2,0)<1;1,0>
; CHECK: exp (M1, 32) vectorized_exp(4,0)<1> vectorized_max(4,0)<1;1,0>
; CHECK: exp (M1, 32) vectorized_exp(6,0)<1> vectorized_max(6,0)<1;1,0>
; CHECK: mad (M1, 32) vectorized_mad(0,0)<1> a0(0,0)<1;1,0> vectorized_exp(0,0)<1;1,0> b0(0,0)<1;1,0>
; CHECK: mad (M1, 32) vectorized_mad(2,0)<1> a0(2,0)<1;1,0> vectorized_exp(2,0)<1;1,0> b0(2,0)<1;1,0>
; CHECK: mad (M1, 32) vectorized_mad(4,0)<1> a0(4,0)<1;1,0> vectorized_exp(4,0)<1;1,0> b0(4,0)<1;1,0>
; CHECK: mad (M1, 32) vectorized_mad(6,0)<1> a0(6,0)<1;1,0> vectorized_exp(6,0)<1;1,0> b0(6,0)<1;1,0>
; CHECK: lsc_store.ugm (M1, 32)  flat[p]:a64  vectorized_mad.384:d32

;==== vector_alu_simd32: igc_opt -S --opaque-pointers -dce
; define spir_kernel void @vector_alu_simd32(ptr addrspace(1) %out) {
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
;   %vectorized_fmul = fmul <4 x float> %a, %b
;   %vectorized_fadd = fadd <4 x float> %a, %b
;   %vectorized_fsub = fsub <4 x float> %vectorized_fadd, %a
;   %vectorized_fdiv = fdiv <4 x float> %vectorized_fsub, %b
;   %vectorized_inv = fdiv <4 x float> splat (float 1.000000e+00), %vectorized_fdiv
;   %vectorized_max = call <4 x float> @llvm.maxnum.v4f32(<4 x float> %vectorized_inv, <4 x float> %vectorized_fmul)
;   %vectorized_exp = call <4 x float> @llvm.exp2.v4f32(<4 x float> %vectorized_max)
;   %vectorized_mad_mul = fmul <4 x float> %vectorized_exp, %a
;   %vectorized_mad = fadd <4 x float> %vectorized_mad_mul, %b
;   %e = extractelement <4 x float> %vectorized_mad, i32 3
;   %idx = zext i16 %lid to i64
;   %p = getelementptr float, ptr addrspace(1) %out, i64 %idx
;   store float %e, ptr addrspace(1) %p, align 4
;   ret void
; }
;
;==== vector_alu_simd32: full vISA (DumpVISAASMToConsole, BMG SIMD32)
; .version 4.2
;
; .kernel "vector_alu_simd32"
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
; .decl vectorized_fmul v_type=G type=f num_elts=128 align=wordx32
; .decl vectorized_fadd v_type=G type=f num_elts=128 align=wordx32
; .decl vectorized_fsub v_type=G type=f num_elts=128 align=wordx32
; .decl vectorized_fdiv v_type=G type=f num_elts=128 align=wordx32
; .decl vectorized_inv v_type=G type=f num_elts=128 align=wordx32
; .decl V0032 v_type=G type=f num_elts=4 align=wordx32
; .decl vectorized_max v_type=G type=f num_elts=128 align=wordx32
; .decl vectorized_exp v_type=G type=f num_elts=128 align=wordx32
; .decl vectorized_mad v_type=G type=f num_elts=128 align=wordx32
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
;     mul (M1, 32) vectorized_fmul(0,0)<1> a0(0,0)<1;1,0> b0(0,0)<1;1,0>           /// $14
;     mul (M1, 32) vectorized_fmul(2,0)<1> a0(2,0)<1;1,0> b0(2,0)<1;1,0>           /// $15
;     mul (M1, 32) vectorized_fmul(4,0)<1> a0(4,0)<1;1,0> b0(4,0)<1;1,0>           /// $16
;     mul (M1, 32) vectorized_fmul(6,0)<1> a0(6,0)<1;1,0> b0(6,0)<1;1,0>           /// $17
;     add (M1, 32) vectorized_fadd(0,0)<1> a0(0,0)<1;1,0> b0(0,0)<1;1,0>           /// $18
;     add (M1, 32) vectorized_fadd(2,0)<1> a0(2,0)<1;1,0> b0(2,0)<1;1,0>           /// $19
;     add (M1, 32) vectorized_fadd(4,0)<1> a0(4,0)<1;1,0> b0(4,0)<1;1,0>           /// $20
;     add (M1, 32) vectorized_fadd(6,0)<1> a0(6,0)<1;1,0> b0(6,0)<1;1,0>           /// $21
;     add (M1, 32) vectorized_fsub(0,0)<1> vectorized_fadd(0,0)<1;1,0> (-)a0(0,0)<1;1,0> /// $22
;     add (M1, 32) vectorized_fsub(2,0)<1> vectorized_fadd(2,0)<1;1,0> (-)a0(2,0)<1;1,0> /// $23
;     add (M1, 32) vectorized_fsub(4,0)<1> vectorized_fadd(4,0)<1;1,0> (-)a0(4,0)<1;1,0> /// $24
;     add (M1, 32) vectorized_fsub(6,0)<1> vectorized_fadd(6,0)<1;1,0> (-)a0(6,0)<1;1,0> /// $25
;     div (M1, 32) vectorized_fdiv(0,0)<1> vectorized_fsub(0,0)<1;1,0> b0(0,0)<1;1,0> /// $26
;     div (M1, 32) vectorized_fdiv(2,0)<1> vectorized_fsub(2,0)<1;1,0> b0(2,0)<1;1,0> /// $27
;     div (M1, 32) vectorized_fdiv(4,0)<1> vectorized_fsub(4,0)<1;1,0> b0(4,0)<1;1,0> /// $28
;     div (M1, 32) vectorized_fdiv(6,0)<1> vectorized_fsub(6,0)<1;1,0> b0(6,0)<1;1,0> /// $29
;     mov (M1_NM, 4) V0032(0,0)<1> 0x3f800000:f                                    /// $30
;     inv (M1, 32) vectorized_inv(0,0)<1> vectorized_fdiv(0,0)<1;1,0>              /// $31
;     inv (M1, 32) vectorized_inv(2,0)<1> vectorized_fdiv(2,0)<1;1,0>              /// $32
;     inv (M1, 32) vectorized_inv(4,0)<1> vectorized_fdiv(4,0)<1;1,0>              /// $33
;     inv (M1, 32) vectorized_inv(6,0)<1> vectorized_fdiv(6,0)<1;1,0>              /// $34
;     max (M1, 32) vectorized_max(0,0)<1> vectorized_inv(0,0)<1;1,0> vectorized_fmul(0,0)<1;1,0> /// $35
;     max (M1, 32) vectorized_max(2,0)<1> vectorized_inv(2,0)<1;1,0> vectorized_fmul(2,0)<1;1,0> /// $36
;     max (M1, 32) vectorized_max(4,0)<1> vectorized_inv(4,0)<1;1,0> vectorized_fmul(4,0)<1;1,0> /// $37
;     max (M1, 32) vectorized_max(6,0)<1> vectorized_inv(6,0)<1;1,0> vectorized_fmul(6,0)<1;1,0> /// $38
;     exp (M1, 32) vectorized_exp(0,0)<1> vectorized_max(0,0)<1;1,0>               /// $39
;     exp (M1, 32) vectorized_exp(2,0)<1> vectorized_max(2,0)<1;1,0>               /// $40
;     exp (M1, 32) vectorized_exp(4,0)<1> vectorized_max(4,0)<1;1,0>               /// $41
;     exp (M1, 32) vectorized_exp(6,0)<1> vectorized_max(6,0)<1;1,0>               /// $42
;     mad (M1, 32) vectorized_mad(0,0)<1> a0(0,0)<1;1,0> vectorized_exp(0,0)<1;1,0> b0(0,0)<1;1,0> /// $43
;     mad (M1, 32) vectorized_mad(2,0)<1> a0(2,0)<1;1,0> vectorized_exp(2,0)<1;1,0> b0(2,0)<1;1,0> /// $44
;     mad (M1, 32) vectorized_mad(4,0)<1> a0(4,0)<1;1,0> vectorized_exp(4,0)<1;1,0> b0(4,0)<1;1,0> /// $45
;     mad (M1, 32) vectorized_mad(6,0)<1> a0(6,0)<1;1,0> vectorized_exp(6,0)<1;1,0> b0(6,0)<1;1,0> /// $46
;     mov (M1, 32) idx(0,0)<1> lid_0v(0,0)<1;1,0>                                  /// $47
;     shl (M1, 32) V0034(0,0)<1> idx(0,0)<1;1,0> 0x2:ud                            /// $48
;     add (M1, 32) V0035(0,0)<1> out(0,0)<0;1,0> V0034(0,0)<1;1,0>                 /// $49
;     mov (M1, 32) p(0,0)<1> V0035(0,0)<1;1,0>                                     /// $50
;     lsc_store.ugm (M1, 32)  flat[p]:a64  vectorized_mad.384:d32                  /// $51
;     ret (M1, 1)                                                                  /// $52
;
; //Platform: XE2
; //Build option: "-enableUnsafeCP_DF -wideMulMadOpsEn -enableCoalesceScalarMoves -supportLSCImmScale 0 -samplerHeaderWA -enablePreemptionR0Only -noStitchExternFunc -emitCrossThreadOffR0Reloc -abortOnSpill 4 -enableBundleCR 3 -freqBasedSpillCost 8 -freqBasedSpillCostFunc 1 -boundsChecking -nopresched -nodpsendreorder -PVCSendWARWA -dumpcommonisa -isaasmToConsole -printHexFloatInAsm -noverifyCISA -enableHalfLSC -partialInt64 -activeThreadsOnlyBarrier -GRFBumpUpNumber 2 "
;==== end of vector_alu_simd32 dumps

define spir_kernel void @vector_alu_simd32(ptr addrspace(1) %out) {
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
  %vectorized_fmul = fmul <4 x float> %a, %b
  %vectorized_fadd = fadd <4 x float> %a, %b
  %vectorized_fsub = fsub <4 x float> %vectorized_fadd, %a
  %vectorized_fdiv = fdiv <4 x float> %vectorized_fsub, %b
  %vectorized_inv = fdiv <4 x float> <float 1.000000e+00, float 1.000000e+00, float 1.000000e+00, float 1.000000e+00>, %vectorized_fdiv
  %vectorized_max = call <4 x float> @llvm.maxnum.v4f32(<4 x float> %vectorized_inv, <4 x float> %vectorized_fmul)
  %vectorized_exp = call <4 x float> @llvm.exp2.v4f32(<4 x float> %vectorized_max)
  %vectorized_mad_mul = fmul <4 x float> %vectorized_exp, %a
  %vectorized_mad = fadd <4 x float> %vectorized_mad_mul, %b
  %e = extractelement <4 x float> %vectorized_mad, i32 3
  %idx = zext i16 %lid to i64
  %p = getelementptr float, ptr addrspace(1) %out, i64 %idx
  store float %e, ptr addrspace(1) %p, align 4
  ret void
}

declare i16 @llvm.genx.GenISA.simdLaneId()
declare <4 x float> @llvm.maxnum.v4f32(<4 x float>, <4 x float>)
declare <4 x float> @llvm.exp2.v4f32(<4 x float>)

!igc.functions = !{!0}
!0 = !{ptr @vector_alu_simd32, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
!IGCMetadata = !{!3}
!3 = !{!"ModuleMD", !4}
!4 = !{!"FuncMD", !5, !6}
!5 = !{!"FuncMDMap[0]", ptr @vector_alu_simd32}
!6 = !{!"FuncMDValue[0]", !7, !13}
!7 = !{!"resAllocMD", !8}
!8 = !{!"argAllocMDList", !9}
!9 = !{!"argAllocMDListVec[0]", !10, !11, !12}
!10 = !{!"type", i32 0}
!11 = !{!"extensionType", i32 -1}
!12 = !{!"indexType", i32 -1}
!13 = !{!"requiredSubGroupSize", i32 32}
