;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
; REQUIRES: regkeys
; RUN: igc_opt -S --opaque-pointers --igc-vectorizer --dce --platformbmg --regkey=VectorizerAllowWAVECLUSTERED=1 < %s 2>&1 | FileCheck %s
; RUN: igc_opt -S --opaque-pointers --igc-vectorizer --dce --platformbmg --regkey=VectorizerAllowWAVECLUSTERED=1 --regkey=VectorizerAllowWAVECLUSTEREDJoint=0 < %s 2>&1 | FileCheck %s --check-prefix=STUB
; RUN: igc_opt -S --opaque-pointers --igc-vectorizer --dce --platformbmg --regkey=VectorizerAllowWAVECLUSTERED=0 < %s 2>&1 | FileCheck %s --check-prefix=OFF

; CHECK-LABEL: define spir_kernel void @supported_v8_c4(
; CHECK:       [[MUL:%.*]] = fmul <8 x float>
; CHECK:       [[WC:%.*]] = call <8 x float> @llvm.genx.GenISA.WaveClustered.v8f32(<8 x float> [[MUL]], i8 9, i32 4, i32 0)
; CHECK-NOT:   call float @llvm.genx.GenISA.WaveClustered.f32
; CHECK:       fadd <8 x float> [[WC]],
; CHECK:       ret void

; CHECK-LABEL: define spir_kernel void @supported_v8_c8(
; CHECK:       [[MUL:%.*]] = fmul <8 x float>
; CHECK:       [[WC:%.*]] = call <8 x float> @llvm.genx.GenISA.WaveClustered.v8f32(<8 x float> [[MUL]], i8 9, i32 8, i32 0)
; CHECK-NOT:   call float @llvm.genx.GenISA.WaveClustered.f32
; CHECK:       fadd <8 x float> [[WC]],
; CHECK:       ret void

; CHECK-LABEL: define spir_kernel void @stub_v3_c4(
; CHECK:       [[MUL:%.*]] = fmul <3 x float>
; CHECK-NOT:   WaveClustered.v3f32
; CHECK-COUNT-3: call float @llvm.genx.GenISA.WaveClustered.f32(float %vector_extract{{[0-9]*}}, i8 9, i32 4, i32 0)
; CHECK:       fadd <3 x float>
; CHECK:       ret void

; CHECK-LABEL: define spir_kernel void @stub_v8_c16(
; CHECK:       [[MUL:%.*]] = fmul <8 x float>
; CHECK-NOT:   WaveClustered.v8f32
; CHECK-COUNT-8: call float @llvm.genx.GenISA.WaveClustered.f32(float %vector_extract{{[0-9]*}}, i8 9, i32 16, i32 0)
; CHECK:       fadd <8 x float>
; CHECK:       ret void

; CHECK-LABEL: define spir_kernel void @stub_uniform_src(
; CHECK:       [[MUL:%.*]] = fmul <8 x float>
; CHECK-NOT:   WaveClustered.v8f32
; CHECK-COUNT-8: call float @llvm.genx.GenISA.WaveClustered.f32(float %vector_extract{{[0-9]*}}, i8 9, i32 4, i32 0)
; CHECK:       fadd <8 x float>
; CHECK:       ret void

; CHECK-LABEL: define spir_kernel void @stub_helper_all_lanes(
; CHECK:       [[MUL:%.*]] = fmul <8 x float>
; CHECK-NOT:   WaveClustered.v8f32
; CHECK-COUNT-8: call float @llvm.genx.GenISA.WaveClustered.f32(float %vector_extract{{[0-9]*}}, i8 9, i32 4, i32 3)
; CHECK:       fadd <8 x float>
; CHECK:       ret void

; STUB-NOT:     WaveClustered.v
; STUB-LABEL:   define spir_kernel void @supported_v8_c4(
; STUB:         fmul <8 x float>
; STUB-COUNT-8: call float @llvm.genx.GenISA.WaveClustered.f32(float %vector_extract{{[0-9]*}}, i8 9, i32 4, i32 0)
; STUB:         fadd <8 x float>
; STUB-NOT:     WaveClustered.v

; OFF-NOT:      WaveClustered.v
; OFF-NOT:      fmul <
; OFF-LABEL:    define spir_kernel void @supported_v8_c4(
; OFF-COUNT-8:  call float @llvm.genx.GenISA.WaveClustered.f32(float %m{{[0-9]}}, i8 9, i32 4, i32 0)
; OFF-NOT:      WaveClustered.v
; OFF-NOT:      fmul <

target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "spir64-unknown-unknown"

;==== supported_v8_c4: igc_opt igc_opt --igc-vectorizer --dce --regkey=VectorizerAllowWAVECLUSTERED=1
; define spir_kernel void @supported_v8_c4(ptr addrspace(1) %in, ptr addrspace(1) %out) #0 {
; entry:
;   %lane = call i16 @llvm.genx.GenISA.simdLaneId()
;   %lane.ext = zext i16 %lane to i64
;   %src.ptr = getelementptr <8 x float>, ptr addrspace(1) %in, i64 %lane.ext
;   %vec = load <8 x float>, ptr addrspace(1) %src.ptr, align 4
;   %e0 = extractelement <8 x float> %vec, i64 0
;   %e1 = extractelement <8 x float> %vec, i64 1
;   %e2 = extractelement <8 x float> %vec, i64 2
;   %e3 = extractelement <8 x float> %vec, i64 3
;   %e4 = extractelement <8 x float> %vec, i64 4
;   %e5 = extractelement <8 x float> %vec, i64 5
;   %e6 = extractelement <8 x float> %vec, i64 6
;   %e7 = extractelement <8 x float> %vec, i64 7
;   %vector = insertelement <8 x float> undef, float %e0, i32 0
;   %vector1 = insertelement <8 x float> %vector, float %e1, i32 1
;   %vector2 = insertelement <8 x float> %vector1, float %e2, i32 2
;   %vector3 = insertelement <8 x float> %vector2, float %e3, i32 3
;   %vector4 = insertelement <8 x float> %vector3, float %e4, i32 4
;   %vector5 = insertelement <8 x float> %vector4, float %e5, i32 5
;   %vector6 = insertelement <8 x float> %vector5, float %e6, i32 6
;   %vector7 = insertelement <8 x float> %vector6, float %e7, i32 7
;   %vectorized_binary = fmul <8 x float> %vector7, %vector7
;   %vectorized_joint_reduction = call <8 x float> @llvm.genx.GenISA.WaveClustered.v8f32(<8 x float> %vectorized_binary, i8 9, i32 4, i32 0)
;   %vectorized_binary23 = fadd <8 x float> %vectorized_joint_reduction, %vector7
;   %dst.ptr = getelementptr <8 x float>, ptr addrspace(1) %out, i64 %lane.ext
;   store <8 x float> %vectorized_binary23, ptr addrspace(1) %dst.ptr, align 4
;   ret void
; }
;
;==== supported_v8_c4: full vISA (DumpVISAASMToConsole, BMG SIMD16)
; .version 4.2
;
; .kernel "supported_v8_c4"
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
; .decl in v_type=G type=uq num_elts=1 align=qword
; .decl out v_type=G type=uq num_elts=1 align=qword
; .decl vec v_type=G type=f num_elts=128 align=wordx32
; .decl lane v_type=G type=w num_elts=16 align=wordx32
; .decl lane_ext v_type=G type=q num_elts=16 align=wordx32
; .decl lane_0v v_type=G type=uw num_elts=16 align=wordx32 alias=<lane, 0>
; .decl src_ptr v_type=G type=uq num_elts=16 align=wordx32
; .decl V0032 v_type=G type=uq num_elts=16 align=wordx32
; .decl V0033 v_type=G type=uq num_elts=16 align=wordx32
; .decl V0034 v_type=G type=uq num_elts=16 align=wordx32
; .decl vectorized_binary v_type=G type=f num_elts=128 align=wordx32
; .decl vectorized_joint_reduction v_type=G type=f num_elts=128 align=wordx32
; .decl clusteredSrc v_type=G type=f num_elts=128 align=wordx32
; .decl V0035 v_type=G type=uw num_elts=1 align=word
; .decl clusteredSrc_0v v_type=G type=ud num_elts=128 align=wordx32 alias=<clusteredSrc, 0>
; .decl vectorized_joint_reduction_0v v_type=G type=ud num_elts=128 align=wordx32 alias=<vectorized_joint_reduction, 0>
; .decl vectorized_binary23 v_type=G type=f num_elts=128 align=wordx32
; .decl dst_ptr v_type=G type=uq num_elts=16 align=wordx32
; .decl V0036 v_type=G type=uq num_elts=16 align=wordx32
; .decl V0037 v_type=G type=uq num_elts=16 align=wordx32
; .decl V0038 v_type=G type=uq num_elts=16 align=wordx32
; .decl P1 v_type=P num_elts=16
; .decl S0 v_type=S num_elts=1 v_name=S000
; .decl T6 v_type=T num_elts=1 v_name=T006
; .input in offset=0 size=8
; .input out offset=8 size=8
; .kernel_attr Target="3d"
; .kernel_attr SimdSize=16
;
; .function "_main_0"
; _main_0:
;     mov (M1_NM, 8) lane(0,0)<1> 0x76543210:v                                     /// $1
;     add (M1_NM, 8) lane(0,8)<1> lane(0,0)<1;1,0> 0x8:w                           /// $2
;     mov (M1, 16) lane_ext(0,0)<1> lane_0v(0,0)<1;1,0>                            /// $3
;     shl (M1, 16) V0033(0,0)<1> lane_ext(0,0)<1;1,0> 0x5:ud                       /// $4
;     add (M1, 16) V0034(0,0)<1> in(0,0)<0;1,0> V0033(0,0)<1;1,0>                  /// $5
;     mov (M1, 16) src_ptr(0,0)<1> V0034(0,0)<1;1,0>                               /// $6
;     lsc_load.ugm (M1, 16)  vec:d32x8  flat[src_ptr]:a64                          /// $7
;     mul (M1, 16) vectorized_binary(0,0)<1> vec(0,0)<1;1,0> vec(0,0)<1;1,0>       /// $8
;     mul (M1, 16) vectorized_binary(1,0)<1> vec(1,0)<1;1,0> vec(1,0)<1;1,0>       /// $9
;     mul (M1, 16) vectorized_binary(2,0)<1> vec(2,0)<1;1,0> vec(2,0)<1;1,0>       /// $10
;     mul (M1, 16) vectorized_binary(3,0)<1> vec(3,0)<1;1,0> vec(3,0)<1;1,0>       /// $11
;     mul (M1, 16) vectorized_binary(4,0)<1> vec(4,0)<1;1,0> vec(4,0)<1;1,0>       /// $12
;     mul (M1, 16) vectorized_binary(5,0)<1> vec(5,0)<1;1,0> vec(5,0)<1;1,0>       /// $13
;     mul (M1, 16) vectorized_binary(6,0)<1> vec(6,0)<1;1,0> vec(6,0)<1;1,0>       /// $14
;     mul (M1, 16) vectorized_binary(7,0)<1> vec(7,0)<1;1,0> vec(7,0)<1;1,0>       /// $15
;     setp (M1_NM, 16) P1 0x0:ud                                                   /// $16
;     cmp.eq (M1, 16) P1 V0035(0,0)<0;1,0> V0035(0,0)<0;1,0>                       /// $17
;     (P1) sel (M1_NM, 16) clusteredSrc(0,0)<1> vectorized_binary(0,0)<1;1,0> 0x0:f /// $18
;     (P1) sel (M1_NM, 16) clusteredSrc(1,0)<1> vectorized_binary(1,0)<1;1,0> 0x0:f /// $19
;     (P1) sel (M1_NM, 16) clusteredSrc(2,0)<1> vectorized_binary(2,0)<1;1,0> 0x0:f /// $20
;     (P1) sel (M1_NM, 16) clusteredSrc(3,0)<1> vectorized_binary(3,0)<1;1,0> 0x0:f /// $21
;     (P1) sel (M1_NM, 16) clusteredSrc(4,0)<1> vectorized_binary(4,0)<1;1,0> 0x0:f /// $22
;     (P1) sel (M1_NM, 16) clusteredSrc(5,0)<1> vectorized_binary(5,0)<1;1,0> 0x0:f /// $23
;     (P1) sel (M1_NM, 16) clusteredSrc(6,0)<1> vectorized_binary(6,0)<1;1,0> 0x0:f /// $24
;     (P1) sel (M1_NM, 16) clusteredSrc(7,0)<1> vectorized_binary(7,0)<1;1,0> 0x0:f /// $25
;     add (M1_NM, 16) clusteredSrc(0,0)<2> clusteredSrc(0,1)<2;1,0> clusteredSrc(0,0)<2;1,0> /// $26
;     add (M1_NM, 16) clusteredSrc(2,0)<2> clusteredSrc(2,1)<2;1,0> clusteredSrc(2,0)<2;1,0> /// $27
;     add (M1_NM, 16) clusteredSrc(4,0)<2> clusteredSrc(4,1)<2;1,0> clusteredSrc(4,0)<2;1,0> /// $28
;     add (M1_NM, 16) clusteredSrc(6,0)<2> clusteredSrc(6,1)<2;1,0> clusteredSrc(6,0)<2;1,0> /// $29
;     add (M1_NM, 8) clusteredSrc(0,0)<4> clusteredSrc(0,2)<4;1,0> clusteredSrc(0,0)<4;1,0> /// $30
;     add (M1_NM, 8) clusteredSrc(2,0)<4> clusteredSrc(2,2)<4;1,0> clusteredSrc(2,0)<4;1,0> /// $31
;     add (M1_NM, 8) clusteredSrc(4,0)<4> clusteredSrc(4,2)<4;1,0> clusteredSrc(4,0)<4;1,0> /// $32
;     add (M1_NM, 8) clusteredSrc(6,0)<4> clusteredSrc(6,2)<4;1,0> clusteredSrc(6,0)<4;1,0> /// $33
;     mov (M1, 16) vectorized_joint_reduction_0v(0,0)<1> clusteredSrc_0v(0,0)<4;4,0> /// $34
;     mov (M1, 16) vectorized_joint_reduction_0v(1,0)<1> clusteredSrc_0v(1,0)<4;4,0> /// $35
;     mov (M1, 16) vectorized_joint_reduction_0v(2,0)<1> clusteredSrc_0v(2,0)<4;4,0> /// $36
;     mov (M1, 16) vectorized_joint_reduction_0v(3,0)<1> clusteredSrc_0v(3,0)<4;4,0> /// $37
;     mov (M1, 16) vectorized_joint_reduction_0v(4,0)<1> clusteredSrc_0v(4,0)<4;4,0> /// $38
;     mov (M1, 16) vectorized_joint_reduction_0v(5,0)<1> clusteredSrc_0v(5,0)<4;4,0> /// $39
;     mov (M1, 16) vectorized_joint_reduction_0v(6,0)<1> clusteredSrc_0v(6,0)<4;4,0> /// $40
;     mov (M1, 16) vectorized_joint_reduction_0v(7,0)<1> clusteredSrc_0v(7,0)<4;4,0> /// $41
;     add (M1, 16) vectorized_binary23(0,0)<1> vectorized_joint_reduction(0,0)<1;1,0> vec(0,0)<1;1,0> /// $42
;     add (M1, 16) vectorized_binary23(1,0)<1> vectorized_joint_reduction(1,0)<1;1,0> vec(1,0)<1;1,0> /// $43
;     add (M1, 16) vectorized_binary23(2,0)<1> vectorized_joint_reduction(2,0)<1;1,0> vec(2,0)<1;1,0> /// $44
;     add (M1, 16) vectorized_binary23(3,0)<1> vectorized_joint_reduction(3,0)<1;1,0> vec(3,0)<1;1,0> /// $45
;     add (M1, 16) vectorized_binary23(4,0)<1> vectorized_joint_reduction(4,0)<1;1,0> vec(4,0)<1;1,0> /// $46
;     add (M1, 16) vectorized_binary23(5,0)<1> vectorized_joint_reduction(5,0)<1;1,0> vec(5,0)<1;1,0> /// $47
;     add (M1, 16) vectorized_binary23(6,0)<1> vectorized_joint_reduction(6,0)<1;1,0> vec(6,0)<1;1,0> /// $48
;     add (M1, 16) vectorized_binary23(7,0)<1> vectorized_joint_reduction(7,0)<1;1,0> vec(7,0)<1;1,0> /// $49
;     shl (M1, 16) V0037(0,0)<1> lane_ext(0,0)<1;1,0> 0x5:ud                       /// $50
;     add (M1, 16) V0038(0,0)<1> out(0,0)<0;1,0> V0037(0,0)<1;1,0>                 /// $51
;     mov (M1, 16) dst_ptr(0,0)<1> V0038(0,0)<1;1,0>                               /// $52
;     lsc_store.ugm (M1, 16)  flat[dst_ptr]:a64  vectorized_binary23:d32x8         /// $53
;     ret (M1, 1)                                                                  /// $54
;
; //Platform: XE2
; //Build option: "-enableUnsafeCP_DF -wideMulMadOpsEn -enableCoalesceScalarMoves -supportLSCImmScale 0 -samplerHeaderWA -enablePreemptionR0Only -noStitchExternFunc -emitCrossThreadOffR0Reloc -abortOnSpill 4 -enableBundleCR 3 -freqBasedSpillCost 8 -freqBasedSpillCostFunc 1 -boundsChecking -nopresched -nodpsendreorder -PVCSendWARWA -dumpcommonisa -isaasmToConsole -printHexFloatInAsm -noverifyCISA -enableHalfLSC -partialInt64 -activeThreadsOnlyBarrier -GRFBumpUpNumber 2 "
;==== end of supported_v8_c4 dumps

define spir_kernel void @supported_v8_c4(ptr addrspace(1) %in, ptr addrspace(1) %out) #0 {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %lane.ext = zext i16 %lane to i64
  %src.ptr = getelementptr <8 x float>, ptr addrspace(1) %in, i64 %lane.ext
  %vec = load <8 x float>, ptr addrspace(1) %src.ptr, align 4
  %e0 = extractelement <8 x float> %vec, i64 0
  %e1 = extractelement <8 x float> %vec, i64 1
  %e2 = extractelement <8 x float> %vec, i64 2
  %e3 = extractelement <8 x float> %vec, i64 3
  %e4 = extractelement <8 x float> %vec, i64 4
  %e5 = extractelement <8 x float> %vec, i64 5
  %e6 = extractelement <8 x float> %vec, i64 6
  %e7 = extractelement <8 x float> %vec, i64 7
  %m0 = fmul float %e0, %e0
  %wc0 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m0, i8 9, i32 4, i32 0)
  %m1 = fmul float %e1, %e1
  %wc1 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m1, i8 9, i32 4, i32 0)
  %m2 = fmul float %e2, %e2
  %wc2 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m2, i8 9, i32 4, i32 0)
  %m3 = fmul float %e3, %e3
  %wc3 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m3, i8 9, i32 4, i32 0)
  %m4 = fmul float %e4, %e4
  %wc4 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m4, i8 9, i32 4, i32 0)
  %m5 = fmul float %e5, %e5
  %wc5 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m5, i8 9, i32 4, i32 0)
  %m6 = fmul float %e6, %e6
  %wc6 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m6, i8 9, i32 4, i32 0)
  %m7 = fmul float %e7, %e7
  %wc7 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m7, i8 9, i32 4, i32 0)
  %add0 = fadd float %wc0, %e0
  %add1 = fadd float %wc1, %e1
  %add2 = fadd float %wc2, %e2
  %add3 = fadd float %wc3, %e3
  %add4 = fadd float %wc4, %e4
  %add5 = fadd float %wc5, %e5
  %add6 = fadd float %wc6, %e6
  %add7 = fadd float %wc7, %e7
  %ins0 = insertelement <8 x float> undef, float %add0, i64 0
  %ins1 = insertelement <8 x float> %ins0, float %add1, i64 1
  %ins2 = insertelement <8 x float> %ins1, float %add2, i64 2
  %ins3 = insertelement <8 x float> %ins2, float %add3, i64 3
  %ins4 = insertelement <8 x float> %ins3, float %add4, i64 4
  %ins5 = insertelement <8 x float> %ins4, float %add5, i64 5
  %ins6 = insertelement <8 x float> %ins5, float %add6, i64 6
  %ins7 = insertelement <8 x float> %ins6, float %add7, i64 7
  %dst.ptr = getelementptr <8 x float>, ptr addrspace(1) %out, i64 %lane.ext
  store <8 x float> %ins7, ptr addrspace(1) %dst.ptr, align 4
  ret void
}

;==== supported_v8_c8: igc_opt igc_opt --igc-vectorizer --dce --regkey=VectorizerAllowWAVECLUSTERED=1
; define spir_kernel void @supported_v8_c8(ptr addrspace(1) %in, ptr addrspace(1) %out) #0 {
; entry:
;   %lane = call i16 @llvm.genx.GenISA.simdLaneId()
;   %lane.ext = zext i16 %lane to i64
;   %src.ptr = getelementptr <8 x float>, ptr addrspace(1) %in, i64 %lane.ext
;   %vec = load <8 x float>, ptr addrspace(1) %src.ptr, align 4
;   %e0 = extractelement <8 x float> %vec, i64 0
;   %e1 = extractelement <8 x float> %vec, i64 1
;   %e2 = extractelement <8 x float> %vec, i64 2
;   %e3 = extractelement <8 x float> %vec, i64 3
;   %e4 = extractelement <8 x float> %vec, i64 4
;   %e5 = extractelement <8 x float> %vec, i64 5
;   %e6 = extractelement <8 x float> %vec, i64 6
;   %e7 = extractelement <8 x float> %vec, i64 7
;   %vector = insertelement <8 x float> undef, float %e0, i32 0
;   %vector1 = insertelement <8 x float> %vector, float %e1, i32 1
;   %vector2 = insertelement <8 x float> %vector1, float %e2, i32 2
;   %vector3 = insertelement <8 x float> %vector2, float %e3, i32 3
;   %vector4 = insertelement <8 x float> %vector3, float %e4, i32 4
;   %vector5 = insertelement <8 x float> %vector4, float %e5, i32 5
;   %vector6 = insertelement <8 x float> %vector5, float %e6, i32 6
;   %vector7 = insertelement <8 x float> %vector6, float %e7, i32 7
;   %vectorized_binary = fmul <8 x float> %vector7, %vector7
;   %vectorized_joint_reduction = call <8 x float> @llvm.genx.GenISA.WaveClustered.v8f32(<8 x float> %vectorized_binary, i8 9, i32 8, i32 0)
;   %vectorized_binary23 = fadd <8 x float> %vectorized_joint_reduction, %vector7
;   %dst.ptr = getelementptr <8 x float>, ptr addrspace(1) %out, i64 %lane.ext
;   store <8 x float> %vectorized_binary23, ptr addrspace(1) %dst.ptr, align 4
;   ret void
; }
;
;==== supported_v8_c8: full vISA (DumpVISAASMToConsole, BMG SIMD16)
; .version 4.2
;
; .kernel "supported_v8_c8"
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
; .decl in v_type=G type=uq num_elts=1 align=qword
; .decl out v_type=G type=uq num_elts=1 align=qword
; .decl vec v_type=G type=f num_elts=128 align=wordx32
; .decl lane v_type=G type=w num_elts=16 align=wordx32
; .decl lane_ext v_type=G type=q num_elts=16 align=wordx32
; .decl lane_0v v_type=G type=uw num_elts=16 align=wordx32 alias=<lane, 0>
; .decl src_ptr v_type=G type=uq num_elts=16 align=wordx32
; .decl V0032 v_type=G type=uq num_elts=16 align=wordx32
; .decl V0033 v_type=G type=uq num_elts=16 align=wordx32
; .decl V0034 v_type=G type=uq num_elts=16 align=wordx32
; .decl vectorized_binary v_type=G type=f num_elts=128 align=wordx32
; .decl vectorized_joint_reduction v_type=G type=f num_elts=128 align=wordx32
; .decl clusteredSrc v_type=G type=f num_elts=128 align=wordx32
; .decl V0035 v_type=G type=uw num_elts=1 align=word
; .decl clusteredSrc_0v v_type=G type=ud num_elts=128 align=wordx32 alias=<clusteredSrc, 0>
; .decl vectorized_joint_reduction_0v v_type=G type=ud num_elts=128 align=wordx32 alias=<vectorized_joint_reduction, 0>
; .decl vectorized_binary23 v_type=G type=f num_elts=128 align=wordx32
; .decl dst_ptr v_type=G type=uq num_elts=16 align=wordx32
; .decl V0036 v_type=G type=uq num_elts=16 align=wordx32
; .decl V0037 v_type=G type=uq num_elts=16 align=wordx32
; .decl V0038 v_type=G type=uq num_elts=16 align=wordx32
; .decl P1 v_type=P num_elts=16
; .decl S0 v_type=S num_elts=1 v_name=S000
; .decl T6 v_type=T num_elts=1 v_name=T006
; .input in offset=0 size=8
; .input out offset=8 size=8
; .kernel_attr Target="3d"
; .kernel_attr SimdSize=16
;
; .function "_main_0"
; _main_0:
;     mov (M1_NM, 8) lane(0,0)<1> 0x76543210:v                                     /// $1
;     add (M1_NM, 8) lane(0,8)<1> lane(0,0)<1;1,0> 0x8:w                           /// $2
;     mov (M1, 16) lane_ext(0,0)<1> lane_0v(0,0)<1;1,0>                            /// $3
;     shl (M1, 16) V0033(0,0)<1> lane_ext(0,0)<1;1,0> 0x5:ud                       /// $4
;     add (M1, 16) V0034(0,0)<1> in(0,0)<0;1,0> V0033(0,0)<1;1,0>                  /// $5
;     mov (M1, 16) src_ptr(0,0)<1> V0034(0,0)<1;1,0>                               /// $6
;     lsc_load.ugm (M1, 16)  vec:d32x8  flat[src_ptr]:a64                          /// $7
;     mul (M1, 16) vectorized_binary(0,0)<1> vec(0,0)<1;1,0> vec(0,0)<1;1,0>       /// $8
;     mul (M1, 16) vectorized_binary(1,0)<1> vec(1,0)<1;1,0> vec(1,0)<1;1,0>       /// $9
;     mul (M1, 16) vectorized_binary(2,0)<1> vec(2,0)<1;1,0> vec(2,0)<1;1,0>       /// $10
;     mul (M1, 16) vectorized_binary(3,0)<1> vec(3,0)<1;1,0> vec(3,0)<1;1,0>       /// $11
;     mul (M1, 16) vectorized_binary(4,0)<1> vec(4,0)<1;1,0> vec(4,0)<1;1,0>       /// $12
;     mul (M1, 16) vectorized_binary(5,0)<1> vec(5,0)<1;1,0> vec(5,0)<1;1,0>       /// $13
;     mul (M1, 16) vectorized_binary(6,0)<1> vec(6,0)<1;1,0> vec(6,0)<1;1,0>       /// $14
;     mul (M1, 16) vectorized_binary(7,0)<1> vec(7,0)<1;1,0> vec(7,0)<1;1,0>       /// $15
;     setp (M1_NM, 16) P1 0x0:ud                                                   /// $16
;     cmp.eq (M1, 16) P1 V0035(0,0)<0;1,0> V0035(0,0)<0;1,0>                       /// $17
;     (P1) sel (M1_NM, 16) clusteredSrc(0,0)<1> vectorized_binary(0,0)<1;1,0> 0x0:f /// $18
;     (P1) sel (M1_NM, 16) clusteredSrc(1,0)<1> vectorized_binary(1,0)<1;1,0> 0x0:f /// $19
;     (P1) sel (M1_NM, 16) clusteredSrc(2,0)<1> vectorized_binary(2,0)<1;1,0> 0x0:f /// $20
;     (P1) sel (M1_NM, 16) clusteredSrc(3,0)<1> vectorized_binary(3,0)<1;1,0> 0x0:f /// $21
;     (P1) sel (M1_NM, 16) clusteredSrc(4,0)<1> vectorized_binary(4,0)<1;1,0> 0x0:f /// $22
;     (P1) sel (M1_NM, 16) clusteredSrc(5,0)<1> vectorized_binary(5,0)<1;1,0> 0x0:f /// $23
;     (P1) sel (M1_NM, 16) clusteredSrc(6,0)<1> vectorized_binary(6,0)<1;1,0> 0x0:f /// $24
;     (P1) sel (M1_NM, 16) clusteredSrc(7,0)<1> vectorized_binary(7,0)<1;1,0> 0x0:f /// $25
;     add (M1_NM, 16) clusteredSrc(0,0)<1> clusteredSrc(0,1)<2;1,0> clusteredSrc(0,0)<2;1,0> /// $26
;     add (M1_NM, 16) clusteredSrc(1,0)<1> clusteredSrc(2,1)<2;1,0> clusteredSrc(2,0)<2;1,0> /// $27
;     add (M1_NM, 16) clusteredSrc(2,0)<1> clusteredSrc(4,1)<2;1,0> clusteredSrc(4,0)<2;1,0> /// $28
;     add (M1_NM, 16) clusteredSrc(3,0)<1> clusteredSrc(6,1)<2;1,0> clusteredSrc(6,0)<2;1,0> /// $29
;     add (M1_NM, 16) clusteredSrc(0,0)<1> clusteredSrc(0,1)<2;1,0> clusteredSrc(0,0)<2;1,0> /// $30
;     add (M1_NM, 16) clusteredSrc(1,0)<1> clusteredSrc(2,1)<2;1,0> clusteredSrc(2,0)<2;1,0> /// $31
;     add (M1_NM, 16) clusteredSrc(0,0)<1> clusteredSrc(0,1)<2;1,0> clusteredSrc(0,0)<2;1,0> /// $32
;     mov (M1, 16) vectorized_joint_reduction_0v(0,0)<1> clusteredSrc_0v(0,0)<1;8,0> /// $33
;     mov (M1, 16) vectorized_joint_reduction_0v(1,0)<1> clusteredSrc_0v(0,2)<1;8,0> /// $34
;     mov (M1, 16) vectorized_joint_reduction_0v(2,0)<1> clusteredSrc_0v(0,4)<1;8,0> /// $35
;     mov (M1, 16) vectorized_joint_reduction_0v(3,0)<1> clusteredSrc_0v(0,6)<1;8,0> /// $36
;     mov (M1, 16) vectorized_joint_reduction_0v(4,0)<1> clusteredSrc_0v(0,8)<1;8,0> /// $37
;     mov (M1, 16) vectorized_joint_reduction_0v(5,0)<1> clusteredSrc_0v(0,10)<1;8,0> /// $38
;     mov (M1, 16) vectorized_joint_reduction_0v(6,0)<1> clusteredSrc_0v(0,12)<1;8,0> /// $39
;     mov (M1, 16) vectorized_joint_reduction_0v(7,0)<1> clusteredSrc_0v(0,14)<1;8,0> /// $40
;     add (M1, 16) vectorized_binary23(0,0)<1> vectorized_joint_reduction(0,0)<1;1,0> vec(0,0)<1;1,0> /// $41
;     add (M1, 16) vectorized_binary23(1,0)<1> vectorized_joint_reduction(1,0)<1;1,0> vec(1,0)<1;1,0> /// $42
;     add (M1, 16) vectorized_binary23(2,0)<1> vectorized_joint_reduction(2,0)<1;1,0> vec(2,0)<1;1,0> /// $43
;     add (M1, 16) vectorized_binary23(3,0)<1> vectorized_joint_reduction(3,0)<1;1,0> vec(3,0)<1;1,0> /// $44
;     add (M1, 16) vectorized_binary23(4,0)<1> vectorized_joint_reduction(4,0)<1;1,0> vec(4,0)<1;1,0> /// $45
;     add (M1, 16) vectorized_binary23(5,0)<1> vectorized_joint_reduction(5,0)<1;1,0> vec(5,0)<1;1,0> /// $46
;     add (M1, 16) vectorized_binary23(6,0)<1> vectorized_joint_reduction(6,0)<1;1,0> vec(6,0)<1;1,0> /// $47
;     add (M1, 16) vectorized_binary23(7,0)<1> vectorized_joint_reduction(7,0)<1;1,0> vec(7,0)<1;1,0> /// $48
;     shl (M1, 16) V0037(0,0)<1> lane_ext(0,0)<1;1,0> 0x5:ud                       /// $49
;     add (M1, 16) V0038(0,0)<1> out(0,0)<0;1,0> V0037(0,0)<1;1,0>                 /// $50
;     mov (M1, 16) dst_ptr(0,0)<1> V0038(0,0)<1;1,0>                               /// $51
;     lsc_store.ugm (M1, 16)  flat[dst_ptr]:a64  vectorized_binary23:d32x8         /// $52
;     ret (M1, 1)                                                                  /// $53
;
; //Platform: XE2
; //Build option: "-enableUnsafeCP_DF -wideMulMadOpsEn -enableCoalesceScalarMoves -supportLSCImmScale 0 -samplerHeaderWA -enablePreemptionR0Only -noStitchExternFunc -emitCrossThreadOffR0Reloc -abortOnSpill 4 -enableBundleCR 3 -freqBasedSpillCost 8 -freqBasedSpillCostFunc 1 -boundsChecking -nopresched -nodpsendreorder -PVCSendWARWA -dumpcommonisa -isaasmToConsole -printHexFloatInAsm -noverifyCISA -enableHalfLSC -partialInt64 -activeThreadsOnlyBarrier -GRFBumpUpNumber 2 "
;==== end of supported_v8_c8 dumps

define spir_kernel void @supported_v8_c8(ptr addrspace(1) %in, ptr addrspace(1) %out) #0 {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %lane.ext = zext i16 %lane to i64
  %src.ptr = getelementptr <8 x float>, ptr addrspace(1) %in, i64 %lane.ext
  %vec = load <8 x float>, ptr addrspace(1) %src.ptr, align 4
  %e0 = extractelement <8 x float> %vec, i64 0
  %e1 = extractelement <8 x float> %vec, i64 1
  %e2 = extractelement <8 x float> %vec, i64 2
  %e3 = extractelement <8 x float> %vec, i64 3
  %e4 = extractelement <8 x float> %vec, i64 4
  %e5 = extractelement <8 x float> %vec, i64 5
  %e6 = extractelement <8 x float> %vec, i64 6
  %e7 = extractelement <8 x float> %vec, i64 7
  %m0 = fmul float %e0, %e0
  %wc0 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m0, i8 9, i32 8, i32 0)
  %m1 = fmul float %e1, %e1
  %wc1 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m1, i8 9, i32 8, i32 0)
  %m2 = fmul float %e2, %e2
  %wc2 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m2, i8 9, i32 8, i32 0)
  %m3 = fmul float %e3, %e3
  %wc3 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m3, i8 9, i32 8, i32 0)
  %m4 = fmul float %e4, %e4
  %wc4 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m4, i8 9, i32 8, i32 0)
  %m5 = fmul float %e5, %e5
  %wc5 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m5, i8 9, i32 8, i32 0)
  %m6 = fmul float %e6, %e6
  %wc6 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m6, i8 9, i32 8, i32 0)
  %m7 = fmul float %e7, %e7
  %wc7 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m7, i8 9, i32 8, i32 0)
  %add0 = fadd float %wc0, %e0
  %add1 = fadd float %wc1, %e1
  %add2 = fadd float %wc2, %e2
  %add3 = fadd float %wc3, %e3
  %add4 = fadd float %wc4, %e4
  %add5 = fadd float %wc5, %e5
  %add6 = fadd float %wc6, %e6
  %add7 = fadd float %wc7, %e7
  %ins0 = insertelement <8 x float> undef, float %add0, i64 0
  %ins1 = insertelement <8 x float> %ins0, float %add1, i64 1
  %ins2 = insertelement <8 x float> %ins1, float %add2, i64 2
  %ins3 = insertelement <8 x float> %ins2, float %add3, i64 3
  %ins4 = insertelement <8 x float> %ins3, float %add4, i64 4
  %ins5 = insertelement <8 x float> %ins4, float %add5, i64 5
  %ins6 = insertelement <8 x float> %ins5, float %add6, i64 6
  %ins7 = insertelement <8 x float> %ins6, float %add7, i64 7
  %dst.ptr = getelementptr <8 x float>, ptr addrspace(1) %out, i64 %lane.ext
  store <8 x float> %ins7, ptr addrspace(1) %dst.ptr, align 4
  ret void
}

;==== stub_v3_c4: igc_opt igc_opt --igc-vectorizer --dce --regkey=VectorizerAllowWAVECLUSTERED=1
; define spir_kernel void @stub_v3_c4(ptr addrspace(1) %in, ptr addrspace(1) %out) #0 {
; entry:
;   %lane = call i16 @llvm.genx.GenISA.simdLaneId()
;   %lane.ext = zext i16 %lane to i64
;   %src.ptr = getelementptr <3 x float>, ptr addrspace(1) %in, i64 %lane.ext
;   %vec = load <3 x float>, ptr addrspace(1) %src.ptr, align 4
;   %e0 = extractelement <3 x float> %vec, i64 0
;   %e1 = extractelement <3 x float> %vec, i64 1
;   %e2 = extractelement <3 x float> %vec, i64 2
;   %vector = insertelement <3 x float> undef, float %e0, i32 0
;   %vector1 = insertelement <3 x float> %vector, float %e1, i32 1
;   %vector2 = insertelement <3 x float> %vector1, float %e2, i32 2
;   %vectorized_binary = fmul <3 x float> %vector2, %vector2
;   %vector_extract = extractelement <3 x float> %vectorized_binary, i32 0
;   %vector_extract3 = extractelement <3 x float> %vectorized_binary, i32 1
;   %vector_extract4 = extractelement <3 x float> %vectorized_binary, i32 2
;   %wc0 = call float @llvm.genx.GenISA.WaveClustered.f32(float %vector_extract, i8 9, i32 4, i32 0)
;   %wc1 = call float @llvm.genx.GenISA.WaveClustered.f32(float %vector_extract3, i8 9, i32 4, i32 0)
;   %wc2 = call float @llvm.genx.GenISA.WaveClustered.f32(float %vector_extract4, i8 9, i32 4, i32 0)
;   %vector5 = insertelement <3 x float> undef, float %wc0, i32 0
;   %vector6 = insertelement <3 x float> %vector5, float %wc1, i32 1
;   %vector7 = insertelement <3 x float> %vector6, float %wc2, i32 2
;   %vectorized_binary8 = fadd <3 x float> %vector7, %vector2
;   %dst.ptr = getelementptr <3 x float>, ptr addrspace(1) %out, i64 %lane.ext
;   store <3 x float> %vectorized_binary8, ptr addrspace(1) %dst.ptr, align 4
;   ret void
; }
;
;==== stub_v3_c4: full vISA (DumpVISAASMToConsole, BMG SIMD16)
; .version 4.2
;
; .kernel "stub_v3_c4"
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
; .decl in v_type=G type=uq num_elts=1 align=qword
; .decl out v_type=G type=uq num_elts=1 align=qword
; .decl vec v_type=G type=f num_elts=48 align=wordx32
; .decl lane v_type=G type=w num_elts=16 align=wordx32
; .decl lane_ext v_type=G type=q num_elts=16 align=wordx32
; .decl lane_0v v_type=G type=uw num_elts=16 align=wordx32 alias=<lane, 0>
; .decl src_ptr v_type=G type=uq num_elts=16 align=wordx32
; .decl V0032 v_type=G type=uq num_elts=16 align=wordx32
; .decl V0033 v_type=G type=uq num_elts=16 align=wordx32
; .decl V0034 v_type=G type=uq num_elts=16 align=wordx32
; .decl vectorized_binary v_type=G type=f num_elts=48 align=wordx32
; .decl wc0 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_vectorized_binary v_type=G type=f num_elts=16 align=wordx32
; .decl rearrangeSrc_reduceSrc_vectorized_binary v_type=G type=f num_elts=8 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_0v v_type=G type=f num_elts=8 align=dword
; .decl reduceSrc_vectorized_binary_0v v_type=G type=ud num_elts=16 align=wordx32 alias=<reduceSrc_vectorized_binary, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_1v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_2v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_0v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_3v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_4v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_5v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_3v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_6v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_4v, 0>
; .decl wc0_0v v_type=G type=f num_elts=16 align=wordx32
; .decl wc0_1v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc0_0v, 0>
; .decl wc0_2v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc0, 0>
; .decl wc1 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_vectorized_binary_1v v_type=G type=f num_elts=16 align=wordx32
; .decl rearrangeSrc_reduceSrc_vectorized_binary_7v v_type=G type=f num_elts=8 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_8v v_type=G type=f num_elts=8 align=dword
; .decl reduceSrc_vectorized_binary_2v v_type=G type=ud num_elts=16 align=wordx32 alias=<reduceSrc_vectorized_binary_1v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_9v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_7v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_10v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_8v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_11v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_12v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_13v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_11v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_14v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_12v, 0>
; .decl wc1_0v v_type=G type=f num_elts=16 align=wordx32
; .decl wc1_1v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc1_0v, 0>
; .decl wc1_2v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc1, 0>
; .decl wc2 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_vectorized_binary_3v v_type=G type=f num_elts=16 align=wordx32
; .decl rearrangeSrc_reduceSrc_vectorized_binary_15v v_type=G type=f num_elts=8 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_16v v_type=G type=f num_elts=8 align=dword
; .decl reduceSrc_vectorized_binary_4v v_type=G type=ud num_elts=16 align=wordx32 alias=<reduceSrc_vectorized_binary_3v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_17v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_15v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_18v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_16v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_19v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_20v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_21v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_19v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_22v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_20v, 0>
; .decl wc2_0v v_type=G type=f num_elts=16 align=wordx32
; .decl wc2_1v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc2_0v, 0>
; .decl wc2_2v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc2, 0>
; .decl vector5 v_type=G type=f num_elts=48 align=wordx32
; .decl vectorized_binary8 v_type=G type=f num_elts=48 align=wordx32
; .decl dst_ptr v_type=G type=uq num_elts=16 align=wordx32
; .decl V0035 v_type=G type=uq num_elts=16 align=wordx32
; .decl V0036 v_type=G type=uq num_elts=16 align=wordx32
; .decl V0037 v_type=G type=uq num_elts=16 align=wordx32
; .decl S0 v_type=S num_elts=1 v_name=S000
; .decl T6 v_type=T num_elts=1 v_name=T006
; .input in offset=0 size=8
; .input out offset=8 size=8
; .kernel_attr Target="3d"
; .kernel_attr SimdSize=16
;
; .function "_main_0"
; _main_0:
;     mov (M1_NM, 8) lane(0,0)<1> 0x76543210:v                                     /// $1
;     add (M1_NM, 8) lane(0,8)<1> lane(0,0)<1;1,0> 0x8:w                           /// $2
;     mov (M1, 16) lane_ext(0,0)<1> lane_0v(0,0)<1;1,0>                            /// $3
;     shl (M1, 16) V0033(0,0)<1> lane_ext(0,0)<1;1,0> 0x4:ud                       /// $4
;     add (M1, 16) V0034(0,0)<1> in(0,0)<0;1,0> V0033(0,0)<1;1,0>                  /// $5
;     mov (M1, 16) src_ptr(0,0)<1> V0034(0,0)<1;1,0>                               /// $6
;     lsc_load.ugm (M1, 16)  vec:d32x3  flat[src_ptr]:a64                          /// $7
;     mul (M1, 16) vectorized_binary(0,0)<1> vec(0,0)<1;1,0> vec(0,0)<1;1,0>       /// $8
;     mul (M1, 16) vectorized_binary(1,0)<1> vec(1,0)<1;1,0> vec(1,0)<1;1,0>       /// $9
;     mul (M1, 16) vectorized_binary(2,0)<1> vec(2,0)<1;1,0> vec(2,0)<1;1,0>       /// $10
;     mov (M1_NM, 16) reduceSrc_vectorized_binary(0,0)<1> 0x0:f                    /// $11
;     mov (M1, 16) reduceSrc_vectorized_binary(0,0)<1> vectorized_binary(0,0)<1;1,0> /// $12
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_vectorized_binary_1v(0,0)<1> reduceSrc_vectorized_binary_0v(0,0)<2;1,0> /// $13
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_vectorized_binary_2v(0,0)<1> reduceSrc_vectorized_binary_0v(0,1)<2;1,0> /// $14
;     add (M1_NM, 8) reduceSrc_vectorized_binary(0,0)<1> rearrangeSrc_reduceSrc_vectorized_binary(0,0)<1;1,0> rearrangeSrc_reduceSrc_vectorized_binary_0v(0,0)<1;1,0> /// $15
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_vectorized_binary_5v(0,0)<1> reduceSrc_vectorized_binary_0v(0,0)<2;1,0> /// $16
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_vectorized_binary_6v(0,0)<1> reduceSrc_vectorized_binary_0v(0,1)<2;1,0> /// $17
;     add (M1_NM, 4) wc0_0v(0,0)<1> rearrangeSrc_reduceSrc_vectorized_binary_3v(0,0)<1;1,0> rearrangeSrc_reduceSrc_vectorized_binary_4v(0,0)<1;1,0> /// $18
;     mov (M1, 16) wc0_2v(0,0)<1> wc0_1v(0,0)<1;4,0>                               /// $19
;     mov (M1_NM, 16) reduceSrc_vectorized_binary_1v(0,0)<1> 0x0:f                 /// $20
;     mov (M1, 16) reduceSrc_vectorized_binary_1v(0,0)<1> vectorized_binary(1,0)<1;1,0> /// $21
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_vectorized_binary_9v(0,0)<1> reduceSrc_vectorized_binary_2v(0,0)<2;1,0> /// $22
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_vectorized_binary_10v(0,0)<1> reduceSrc_vectorized_binary_2v(0,1)<2;1,0> /// $23
;     add (M1_NM, 8) reduceSrc_vectorized_binary_1v(0,0)<1> rearrangeSrc_reduceSrc_vectorized_binary_7v(0,0)<1;1,0> rearrangeSrc_reduceSrc_vectorized_binary_8v(0,0)<1;1,0> /// $24
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_vectorized_binary_13v(0,0)<1> reduceSrc_vectorized_binary_2v(0,0)<2;1,0> /// $25
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_vectorized_binary_14v(0,0)<1> reduceSrc_vectorized_binary_2v(0,1)<2;1,0> /// $26
;     add (M1_NM, 4) wc1_0v(0,0)<1> rearrangeSrc_reduceSrc_vectorized_binary_11v(0,0)<1;1,0> rearrangeSrc_reduceSrc_vectorized_binary_12v(0,0)<1;1,0> /// $27
;     mov (M1, 16) wc1_2v(0,0)<1> wc1_1v(0,0)<1;4,0>                               /// $28
;     mov (M1_NM, 16) reduceSrc_vectorized_binary_3v(0,0)<1> 0x0:f                 /// $29
;     mov (M1, 16) reduceSrc_vectorized_binary_3v(0,0)<1> vectorized_binary(2,0)<1;1,0> /// $30
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_vectorized_binary_17v(0,0)<1> reduceSrc_vectorized_binary_4v(0,0)<2;1,0> /// $31
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_vectorized_binary_18v(0,0)<1> reduceSrc_vectorized_binary_4v(0,1)<2;1,0> /// $32
;     add (M1_NM, 8) reduceSrc_vectorized_binary_3v(0,0)<1> rearrangeSrc_reduceSrc_vectorized_binary_15v(0,0)<1;1,0> rearrangeSrc_reduceSrc_vectorized_binary_16v(0,0)<1;1,0> /// $33
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_vectorized_binary_21v(0,0)<1> reduceSrc_vectorized_binary_4v(0,0)<2;1,0> /// $34
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_vectorized_binary_22v(0,0)<1> reduceSrc_vectorized_binary_4v(0,1)<2;1,0> /// $35
;     add (M1_NM, 4) wc2_0v(0,0)<1> rearrangeSrc_reduceSrc_vectorized_binary_19v(0,0)<1;1,0> rearrangeSrc_reduceSrc_vectorized_binary_20v(0,0)<1;1,0> /// $36
;     mov (M1, 16) wc2_2v(0,0)<1> wc2_1v(0,0)<1;4,0>                               /// $37
;     mov (M1, 16) vector5(0,0)<1> wc0(0,0)<1;1,0>                                 /// $38
;     mov (M1, 16) vector5(1,0)<1> wc1(0,0)<1;1,0>                                 /// $39
;     mov (M1, 16) vector5(2,0)<1> wc2(0,0)<1;1,0>                                 /// $40
;     add (M1, 16) vectorized_binary8(0,0)<1> vector5(0,0)<1;1,0> vec(0,0)<1;1,0>  /// $41
;     add (M1, 16) vectorized_binary8(1,0)<1> vector5(1,0)<1;1,0> vec(1,0)<1;1,0>  /// $42
;     add (M1, 16) vectorized_binary8(2,0)<1> vector5(2,0)<1;1,0> vec(2,0)<1;1,0>  /// $43
;     shl (M1, 16) V0036(0,0)<1> lane_ext(0,0)<1;1,0> 0x4:ud                       /// $44
;     add (M1, 16) V0037(0,0)<1> out(0,0)<0;1,0> V0036(0,0)<1;1,0>                 /// $45
;     mov (M1, 16) dst_ptr(0,0)<1> V0037(0,0)<1;1,0>                               /// $46
;     lsc_store.ugm (M1, 16)  flat[dst_ptr]:a64  vectorized_binary8:d32x3          /// $47
;     ret (M1, 1)                                                                  /// $48
;
; //Platform: XE2
; //Build option: "-enableUnsafeCP_DF -wideMulMadOpsEn -enableCoalesceScalarMoves -supportLSCImmScale 0 -samplerHeaderWA -enablePreemptionR0Only -noStitchExternFunc -emitCrossThreadOffR0Reloc -abortOnSpill 4 -enableBundleCR 3 -freqBasedSpillCost 8 -freqBasedSpillCostFunc 1 -boundsChecking -nopresched -nodpsendreorder -PVCSendWARWA -dumpcommonisa -isaasmToConsole -printHexFloatInAsm -noverifyCISA -enableHalfLSC -partialInt64 -activeThreadsOnlyBarrier -GRFBumpUpNumber 2 "
;==== end of stub_v3_c4 dumps

define spir_kernel void @stub_v3_c4(ptr addrspace(1) %in, ptr addrspace(1) %out) #0 {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %lane.ext = zext i16 %lane to i64
  %src.ptr = getelementptr <3 x float>, ptr addrspace(1) %in, i64 %lane.ext
  %vec = load <3 x float>, ptr addrspace(1) %src.ptr, align 4
  %e0 = extractelement <3 x float> %vec, i64 0
  %e1 = extractelement <3 x float> %vec, i64 1
  %e2 = extractelement <3 x float> %vec, i64 2
  %m0 = fmul float %e0, %e0
  %wc0 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m0, i8 9, i32 4, i32 0)
  %m1 = fmul float %e1, %e1
  %wc1 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m1, i8 9, i32 4, i32 0)
  %m2 = fmul float %e2, %e2
  %wc2 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m2, i8 9, i32 4, i32 0)
  %add0 = fadd float %wc0, %e0
  %add1 = fadd float %wc1, %e1
  %add2 = fadd float %wc2, %e2
  %ins0 = insertelement <3 x float> undef, float %add0, i64 0
  %ins1 = insertelement <3 x float> %ins0, float %add1, i64 1
  %ins2 = insertelement <3 x float> %ins1, float %add2, i64 2
  %dst.ptr = getelementptr <3 x float>, ptr addrspace(1) %out, i64 %lane.ext
  store <3 x float> %ins2, ptr addrspace(1) %dst.ptr, align 4
  ret void
}

;==== stub_v8_c16: igc_opt igc_opt --igc-vectorizer --dce --regkey=VectorizerAllowWAVECLUSTERED=1
; define spir_kernel void @stub_v8_c16(ptr addrspace(1) %in, ptr addrspace(1) %out) #0 {
; entry:
;   %lane = call i16 @llvm.genx.GenISA.simdLaneId()
;   %lane.ext = zext i16 %lane to i64
;   %src.ptr = getelementptr <8 x float>, ptr addrspace(1) %in, i64 %lane.ext
;   %vec = load <8 x float>, ptr addrspace(1) %src.ptr, align 4
;   %e0 = extractelement <8 x float> %vec, i64 0
;   %e1 = extractelement <8 x float> %vec, i64 1
;   %e2 = extractelement <8 x float> %vec, i64 2
;   %e3 = extractelement <8 x float> %vec, i64 3
;   %e4 = extractelement <8 x float> %vec, i64 4
;   %e5 = extractelement <8 x float> %vec, i64 5
;   %e6 = extractelement <8 x float> %vec, i64 6
;   %e7 = extractelement <8 x float> %vec, i64 7
;   %vector = insertelement <8 x float> undef, float %e0, i32 0
;   %vector1 = insertelement <8 x float> %vector, float %e1, i32 1
;   %vector2 = insertelement <8 x float> %vector1, float %e2, i32 2
;   %vector3 = insertelement <8 x float> %vector2, float %e3, i32 3
;   %vector4 = insertelement <8 x float> %vector3, float %e4, i32 4
;   %vector5 = insertelement <8 x float> %vector4, float %e5, i32 5
;   %vector6 = insertelement <8 x float> %vector5, float %e6, i32 6
;   %vector7 = insertelement <8 x float> %vector6, float %e7, i32 7
;   %vectorized_binary = fmul <8 x float> %vector7, %vector7
;   %vector_extract = extractelement <8 x float> %vectorized_binary, i32 0
;   %vector_extract8 = extractelement <8 x float> %vectorized_binary, i32 1
;   %vector_extract9 = extractelement <8 x float> %vectorized_binary, i32 2
;   %vector_extract10 = extractelement <8 x float> %vectorized_binary, i32 3
;   %vector_extract11 = extractelement <8 x float> %vectorized_binary, i32 4
;   %vector_extract12 = extractelement <8 x float> %vectorized_binary, i32 5
;   %vector_extract13 = extractelement <8 x float> %vectorized_binary, i32 6
;   %vector_extract14 = extractelement <8 x float> %vectorized_binary, i32 7
;   %wc0 = call float @llvm.genx.GenISA.WaveClustered.f32(float %vector_extract, i8 9, i32 16, i32 0)
;   %wc1 = call float @llvm.genx.GenISA.WaveClustered.f32(float %vector_extract8, i8 9, i32 16, i32 0)
;   %wc2 = call float @llvm.genx.GenISA.WaveClustered.f32(float %vector_extract9, i8 9, i32 16, i32 0)
;   %wc3 = call float @llvm.genx.GenISA.WaveClustered.f32(float %vector_extract10, i8 9, i32 16, i32 0)
;   %wc4 = call float @llvm.genx.GenISA.WaveClustered.f32(float %vector_extract11, i8 9, i32 16, i32 0)
;   %wc5 = call float @llvm.genx.GenISA.WaveClustered.f32(float %vector_extract12, i8 9, i32 16, i32 0)
;   %wc6 = call float @llvm.genx.GenISA.WaveClustered.f32(float %vector_extract13, i8 9, i32 16, i32 0)
;   %wc7 = call float @llvm.genx.GenISA.WaveClustered.f32(float %vector_extract14, i8 9, i32 16, i32 0)
;   %vector15 = insertelement <8 x float> undef, float %wc0, i32 0
;   %vector16 = insertelement <8 x float> %vector15, float %wc1, i32 1
;   %vector17 = insertelement <8 x float> %vector16, float %wc2, i32 2
;   %vector18 = insertelement <8 x float> %vector17, float %wc3, i32 3
;   %vector19 = insertelement <8 x float> %vector18, float %wc4, i32 4
;   %vector20 = insertelement <8 x float> %vector19, float %wc5, i32 5
;   %vector21 = insertelement <8 x float> %vector20, float %wc6, i32 6
;   %vector22 = insertelement <8 x float> %vector21, float %wc7, i32 7
;   %vectorized_binary23 = fadd <8 x float> %vector22, %vector7
;   %dst.ptr = getelementptr <8 x float>, ptr addrspace(1) %out, i64 %lane.ext
;   store <8 x float> %vectorized_binary23, ptr addrspace(1) %dst.ptr, align 4
;   ret void
; }
;
;==== stub_v8_c16: full vISA (DumpVISAASMToConsole, BMG SIMD16)
; .version 4.2
;
; .kernel "stub_v8_c16"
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
; .decl in v_type=G type=uq num_elts=1 align=qword
; .decl out v_type=G type=uq num_elts=1 align=qword
; .decl vec v_type=G type=f num_elts=128 align=wordx32
; .decl lane v_type=G type=w num_elts=16 align=wordx32
; .decl lane_ext v_type=G type=q num_elts=16 align=wordx32
; .decl lane_0v v_type=G type=uw num_elts=16 align=wordx32 alias=<lane, 0>
; .decl src_ptr v_type=G type=uq num_elts=16 align=wordx32
; .decl V0032 v_type=G type=uq num_elts=16 align=wordx32
; .decl V0033 v_type=G type=uq num_elts=16 align=wordx32
; .decl V0034 v_type=G type=uq num_elts=16 align=wordx32
; .decl vectorized_binary v_type=G type=f num_elts=128 align=wordx32
; .decl wc0 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_vectorized_binary v_type=G type=f num_elts=16 align=wordx32
; .decl reduceDst_SIMD8 v_type=G type=f num_elts=8 align=dword
; .decl reduceDst_SIMD4 v_type=G type=f num_elts=4 align=dword
; .decl reduceDst_SIMD2 v_type=G type=f num_elts=2 align=dword
; .decl wc1 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_vectorized_binary_0v v_type=G type=f num_elts=16 align=wordx32
; .decl reduceDst_SIMD8_0v v_type=G type=f num_elts=8 align=dword
; .decl reduceDst_SIMD4_0v v_type=G type=f num_elts=4 align=dword
; .decl reduceDst_SIMD2_0v v_type=G type=f num_elts=2 align=dword
; .decl wc2 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_vectorized_binary_1v v_type=G type=f num_elts=16 align=wordx32
; .decl reduceDst_SIMD8_1v v_type=G type=f num_elts=8 align=dword
; .decl reduceDst_SIMD4_1v v_type=G type=f num_elts=4 align=dword
; .decl reduceDst_SIMD2_1v v_type=G type=f num_elts=2 align=dword
; .decl wc3 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_vectorized_binary_2v v_type=G type=f num_elts=16 align=wordx32
; .decl reduceDst_SIMD8_2v v_type=G type=f num_elts=8 align=dword
; .decl reduceDst_SIMD4_2v v_type=G type=f num_elts=4 align=dword
; .decl reduceDst_SIMD2_2v v_type=G type=f num_elts=2 align=dword
; .decl wc4 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_vectorized_binary_3v v_type=G type=f num_elts=16 align=wordx32
; .decl reduceDst_SIMD8_3v v_type=G type=f num_elts=8 align=dword
; .decl reduceDst_SIMD4_3v v_type=G type=f num_elts=4 align=dword
; .decl reduceDst_SIMD2_3v v_type=G type=f num_elts=2 align=dword
; .decl wc5 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_vectorized_binary_4v v_type=G type=f num_elts=16 align=wordx32
; .decl reduceDst_SIMD8_4v v_type=G type=f num_elts=8 align=dword
; .decl reduceDst_SIMD4_4v v_type=G type=f num_elts=4 align=dword
; .decl reduceDst_SIMD2_4v v_type=G type=f num_elts=2 align=dword
; .decl wc6 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_vectorized_binary_5v v_type=G type=f num_elts=16 align=wordx32
; .decl reduceDst_SIMD8_5v v_type=G type=f num_elts=8 align=dword
; .decl reduceDst_SIMD4_5v v_type=G type=f num_elts=4 align=dword
; .decl reduceDst_SIMD2_5v v_type=G type=f num_elts=2 align=dword
; .decl wc7 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_vectorized_binary_6v v_type=G type=f num_elts=16 align=wordx32
; .decl reduceDst_SIMD8_6v v_type=G type=f num_elts=8 align=dword
; .decl reduceDst_SIMD4_6v v_type=G type=f num_elts=4 align=dword
; .decl reduceDst_SIMD2_6v v_type=G type=f num_elts=2 align=dword
; .decl vector15 v_type=G type=f num_elts=128 align=wordx32
; .decl vectorized_binary23 v_type=G type=f num_elts=128 align=wordx32
; .decl dst_ptr v_type=G type=uq num_elts=16 align=wordx32
; .decl V0035 v_type=G type=uq num_elts=16 align=wordx32
; .decl V0036 v_type=G type=uq num_elts=16 align=wordx32
; .decl V0037 v_type=G type=uq num_elts=16 align=wordx32
; .decl S0 v_type=S num_elts=1 v_name=S000
; .decl T6 v_type=T num_elts=1 v_name=T006
; .input in offset=0 size=8
; .input out offset=8 size=8
; .kernel_attr Target="3d"
; .kernel_attr SimdSize=16
;
; .function "_main_0"
; _main_0:
;     mov (M1_NM, 8) lane(0,0)<1> 0x76543210:v                                     /// $1
;     add (M1_NM, 8) lane(0,8)<1> lane(0,0)<1;1,0> 0x8:w                           /// $2
;     mov (M1, 16) lane_ext(0,0)<1> lane_0v(0,0)<1;1,0>                            /// $3
;     shl (M1, 16) V0033(0,0)<1> lane_ext(0,0)<1;1,0> 0x5:ud                       /// $4
;     add (M1, 16) V0034(0,0)<1> in(0,0)<0;1,0> V0033(0,0)<1;1,0>                  /// $5
;     mov (M1, 16) src_ptr(0,0)<1> V0034(0,0)<1;1,0>                               /// $6
;     lsc_load.ugm (M1, 16)  vec:d32x8  flat[src_ptr]:a64                          /// $7
;     mul (M1, 16) vectorized_binary(0,0)<1> vec(0,0)<1;1,0> vec(0,0)<1;1,0>       /// $8
;     mul (M1, 16) vectorized_binary(1,0)<1> vec(1,0)<1;1,0> vec(1,0)<1;1,0>       /// $9
;     mul (M1, 16) vectorized_binary(2,0)<1> vec(2,0)<1;1,0> vec(2,0)<1;1,0>       /// $10
;     mul (M1, 16) vectorized_binary(3,0)<1> vec(3,0)<1;1,0> vec(3,0)<1;1,0>       /// $11
;     mul (M1, 16) vectorized_binary(4,0)<1> vec(4,0)<1;1,0> vec(4,0)<1;1,0>       /// $12
;     mul (M1, 16) vectorized_binary(5,0)<1> vec(5,0)<1;1,0> vec(5,0)<1;1,0>       /// $13
;     mul (M1, 16) vectorized_binary(6,0)<1> vec(6,0)<1;1,0> vec(6,0)<1;1,0>       /// $14
;     mul (M1, 16) vectorized_binary(7,0)<1> vec(7,0)<1;1,0> vec(7,0)<1;1,0>       /// $15
;     mov (M1_NM, 16) reduceSrc_vectorized_binary(0,0)<1> 0x0:f                    /// $16
;     mov (M1, 16) reduceSrc_vectorized_binary(0,0)<1> vectorized_binary(0,0)<1;1,0> /// $17
;     add (M1_NM, 8) reduceDst_SIMD8(0,0)<1> reduceSrc_vectorized_binary(0,0)<1;1,0> reduceSrc_vectorized_binary(0,8)<1;1,0> /// $18
;     add (M1_NM, 4) reduceDst_SIMD4(0,0)<1> reduceDst_SIMD8(0,0)<1;1,0> reduceDst_SIMD8(0,4)<1;1,0> /// $19
;     add (M1_NM, 2) reduceDst_SIMD2(0,0)<1> reduceDst_SIMD4(0,0)<1;1,0> reduceDst_SIMD4(0,2)<1;1,0> /// $20
;     add (M1, 16) wc0(0,0)<1> reduceDst_SIMD2(0,0)<0;1,0> reduceDst_SIMD2(0,1)<0;1,0> /// $21
;     mov (M1_NM, 16) reduceSrc_vectorized_binary_0v(0,0)<1> 0x0:f                 /// $22
;     mov (M1, 16) reduceSrc_vectorized_binary_0v(0,0)<1> vectorized_binary(1,0)<1;1,0> /// $23
;     add (M1_NM, 8) reduceDst_SIMD8_0v(0,0)<1> reduceSrc_vectorized_binary_0v(0,0)<1;1,0> reduceSrc_vectorized_binary_0v(0,8)<1;1,0> /// $24
;     add (M1_NM, 4) reduceDst_SIMD4_0v(0,0)<1> reduceDst_SIMD8_0v(0,0)<1;1,0> reduceDst_SIMD8_0v(0,4)<1;1,0> /// $25
;     add (M1_NM, 2) reduceDst_SIMD2_0v(0,0)<1> reduceDst_SIMD4_0v(0,0)<1;1,0> reduceDst_SIMD4_0v(0,2)<1;1,0> /// $26
;     add (M1, 16) wc1(0,0)<1> reduceDst_SIMD2_0v(0,0)<0;1,0> reduceDst_SIMD2_0v(0,1)<0;1,0> /// $27
;     mov (M1_NM, 16) reduceSrc_vectorized_binary_1v(0,0)<1> 0x0:f                 /// $28
;     mov (M1, 16) reduceSrc_vectorized_binary_1v(0,0)<1> vectorized_binary(2,0)<1;1,0> /// $29
;     add (M1_NM, 8) reduceDst_SIMD8_1v(0,0)<1> reduceSrc_vectorized_binary_1v(0,0)<1;1,0> reduceSrc_vectorized_binary_1v(0,8)<1;1,0> /// $30
;     add (M1_NM, 4) reduceDst_SIMD4_1v(0,0)<1> reduceDst_SIMD8_1v(0,0)<1;1,0> reduceDst_SIMD8_1v(0,4)<1;1,0> /// $31
;     add (M1_NM, 2) reduceDst_SIMD2_1v(0,0)<1> reduceDst_SIMD4_1v(0,0)<1;1,0> reduceDst_SIMD4_1v(0,2)<1;1,0> /// $32
;     add (M1, 16) wc2(0,0)<1> reduceDst_SIMD2_1v(0,0)<0;1,0> reduceDst_SIMD2_1v(0,1)<0;1,0> /// $33
;     mov (M1_NM, 16) reduceSrc_vectorized_binary_2v(0,0)<1> 0x0:f                 /// $34
;     mov (M1, 16) reduceSrc_vectorized_binary_2v(0,0)<1> vectorized_binary(3,0)<1;1,0> /// $35
;     add (M1_NM, 8) reduceDst_SIMD8_2v(0,0)<1> reduceSrc_vectorized_binary_2v(0,0)<1;1,0> reduceSrc_vectorized_binary_2v(0,8)<1;1,0> /// $36
;     add (M1_NM, 4) reduceDst_SIMD4_2v(0,0)<1> reduceDst_SIMD8_2v(0,0)<1;1,0> reduceDst_SIMD8_2v(0,4)<1;1,0> /// $37
;     add (M1_NM, 2) reduceDst_SIMD2_2v(0,0)<1> reduceDst_SIMD4_2v(0,0)<1;1,0> reduceDst_SIMD4_2v(0,2)<1;1,0> /// $38
;     add (M1, 16) wc3(0,0)<1> reduceDst_SIMD2_2v(0,0)<0;1,0> reduceDst_SIMD2_2v(0,1)<0;1,0> /// $39
;     mov (M1_NM, 16) reduceSrc_vectorized_binary_3v(0,0)<1> 0x0:f                 /// $40
;     mov (M1, 16) reduceSrc_vectorized_binary_3v(0,0)<1> vectorized_binary(4,0)<1;1,0> /// $41
;     add (M1_NM, 8) reduceDst_SIMD8_3v(0,0)<1> reduceSrc_vectorized_binary_3v(0,0)<1;1,0> reduceSrc_vectorized_binary_3v(0,8)<1;1,0> /// $42
;     add (M1_NM, 4) reduceDst_SIMD4_3v(0,0)<1> reduceDst_SIMD8_3v(0,0)<1;1,0> reduceDst_SIMD8_3v(0,4)<1;1,0> /// $43
;     add (M1_NM, 2) reduceDst_SIMD2_3v(0,0)<1> reduceDst_SIMD4_3v(0,0)<1;1,0> reduceDst_SIMD4_3v(0,2)<1;1,0> /// $44
;     add (M1, 16) wc4(0,0)<1> reduceDst_SIMD2_3v(0,0)<0;1,0> reduceDst_SIMD2_3v(0,1)<0;1,0> /// $45
;     mov (M1_NM, 16) reduceSrc_vectorized_binary_4v(0,0)<1> 0x0:f                 /// $46
;     mov (M1, 16) reduceSrc_vectorized_binary_4v(0,0)<1> vectorized_binary(5,0)<1;1,0> /// $47
;     add (M1_NM, 8) reduceDst_SIMD8_4v(0,0)<1> reduceSrc_vectorized_binary_4v(0,0)<1;1,0> reduceSrc_vectorized_binary_4v(0,8)<1;1,0> /// $48
;     add (M1_NM, 4) reduceDst_SIMD4_4v(0,0)<1> reduceDst_SIMD8_4v(0,0)<1;1,0> reduceDst_SIMD8_4v(0,4)<1;1,0> /// $49
;     add (M1_NM, 2) reduceDst_SIMD2_4v(0,0)<1> reduceDst_SIMD4_4v(0,0)<1;1,0> reduceDst_SIMD4_4v(0,2)<1;1,0> /// $50
;     add (M1, 16) wc5(0,0)<1> reduceDst_SIMD2_4v(0,0)<0;1,0> reduceDst_SIMD2_4v(0,1)<0;1,0> /// $51
;     mov (M1_NM, 16) reduceSrc_vectorized_binary_5v(0,0)<1> 0x0:f                 /// $52
;     mov (M1, 16) reduceSrc_vectorized_binary_5v(0,0)<1> vectorized_binary(6,0)<1;1,0> /// $53
;     add (M1_NM, 8) reduceDst_SIMD8_5v(0,0)<1> reduceSrc_vectorized_binary_5v(0,0)<1;1,0> reduceSrc_vectorized_binary_5v(0,8)<1;1,0> /// $54
;     add (M1_NM, 4) reduceDst_SIMD4_5v(0,0)<1> reduceDst_SIMD8_5v(0,0)<1;1,0> reduceDst_SIMD8_5v(0,4)<1;1,0> /// $55
;     add (M1_NM, 2) reduceDst_SIMD2_5v(0,0)<1> reduceDst_SIMD4_5v(0,0)<1;1,0> reduceDst_SIMD4_5v(0,2)<1;1,0> /// $56
;     add (M1, 16) wc6(0,0)<1> reduceDst_SIMD2_5v(0,0)<0;1,0> reduceDst_SIMD2_5v(0,1)<0;1,0> /// $57
;     mov (M1_NM, 16) reduceSrc_vectorized_binary_6v(0,0)<1> 0x0:f                 /// $58
;     mov (M1, 16) reduceSrc_vectorized_binary_6v(0,0)<1> vectorized_binary(7,0)<1;1,0> /// $59
;     add (M1_NM, 8) reduceDst_SIMD8_6v(0,0)<1> reduceSrc_vectorized_binary_6v(0,0)<1;1,0> reduceSrc_vectorized_binary_6v(0,8)<1;1,0> /// $60
;     add (M1_NM, 4) reduceDst_SIMD4_6v(0,0)<1> reduceDst_SIMD8_6v(0,0)<1;1,0> reduceDst_SIMD8_6v(0,4)<1;1,0> /// $61
;     add (M1_NM, 2) reduceDst_SIMD2_6v(0,0)<1> reduceDst_SIMD4_6v(0,0)<1;1,0> reduceDst_SIMD4_6v(0,2)<1;1,0> /// $62
;     add (M1, 16) wc7(0,0)<1> reduceDst_SIMD2_6v(0,0)<0;1,0> reduceDst_SIMD2_6v(0,1)<0;1,0> /// $63
;     mov (M1, 16) vector15(0,0)<1> wc0(0,0)<1;1,0>                                /// $64
;     mov (M1, 16) vector15(1,0)<1> wc1(0,0)<1;1,0>                                /// $65
;     mov (M1, 16) vector15(2,0)<1> wc2(0,0)<1;1,0>                                /// $66
;     mov (M1, 16) vector15(3,0)<1> wc3(0,0)<1;1,0>                                /// $67
;     mov (M1, 16) vector15(4,0)<1> wc4(0,0)<1;1,0>                                /// $68
;     mov (M1, 16) vector15(5,0)<1> wc5(0,0)<1;1,0>                                /// $69
;     mov (M1, 16) vector15(6,0)<1> wc6(0,0)<1;1,0>                                /// $70
;     mov (M1, 16) vector15(7,0)<1> wc7(0,0)<1;1,0>                                /// $71
;     add (M1, 16) vectorized_binary23(0,0)<1> vector15(0,0)<1;1,0> vec(0,0)<1;1,0> /// $72
;     add (M1, 16) vectorized_binary23(1,0)<1> vector15(1,0)<1;1,0> vec(1,0)<1;1,0> /// $73
;     add (M1, 16) vectorized_binary23(2,0)<1> vector15(2,0)<1;1,0> vec(2,0)<1;1,0> /// $74
;     add (M1, 16) vectorized_binary23(3,0)<1> vector15(3,0)<1;1,0> vec(3,0)<1;1,0> /// $75
;     add (M1, 16) vectorized_binary23(4,0)<1> vector15(4,0)<1;1,0> vec(4,0)<1;1,0> /// $76
;     add (M1, 16) vectorized_binary23(5,0)<1> vector15(5,0)<1;1,0> vec(5,0)<1;1,0> /// $77
;     add (M1, 16) vectorized_binary23(6,0)<1> vector15(6,0)<1;1,0> vec(6,0)<1;1,0> /// $78
;     add (M1, 16) vectorized_binary23(7,0)<1> vector15(7,0)<1;1,0> vec(7,0)<1;1,0> /// $79
;     shl (M1, 16) V0036(0,0)<1> lane_ext(0,0)<1;1,0> 0x5:ud                       /// $80
;     add (M1, 16) V0037(0,0)<1> out(0,0)<0;1,0> V0036(0,0)<1;1,0>                 /// $81
;     mov (M1, 16) dst_ptr(0,0)<1> V0037(0,0)<1;1,0>                               /// $82
;     lsc_store.ugm (M1, 16)  flat[dst_ptr]:a64  vectorized_binary23:d32x8         /// $83
;     ret (M1, 1)                                                                  /// $84
;
; //Platform: XE2
; //Build option: "-enableUnsafeCP_DF -wideMulMadOpsEn -enableCoalesceScalarMoves -supportLSCImmScale 0 -samplerHeaderWA -enablePreemptionR0Only -noStitchExternFunc -emitCrossThreadOffR0Reloc -abortOnSpill 4 -enableBundleCR 3 -freqBasedSpillCost 8 -freqBasedSpillCostFunc 1 -boundsChecking -nopresched -nodpsendreorder -PVCSendWARWA -dumpcommonisa -isaasmToConsole -printHexFloatInAsm -noverifyCISA -enableHalfLSC -partialInt64 -activeThreadsOnlyBarrier -GRFBumpUpNumber 2 "
;==== end of stub_v8_c16 dumps

define spir_kernel void @stub_v8_c16(ptr addrspace(1) %in, ptr addrspace(1) %out) #0 {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %lane.ext = zext i16 %lane to i64
  %src.ptr = getelementptr <8 x float>, ptr addrspace(1) %in, i64 %lane.ext
  %vec = load <8 x float>, ptr addrspace(1) %src.ptr, align 4
  %e0 = extractelement <8 x float> %vec, i64 0
  %e1 = extractelement <8 x float> %vec, i64 1
  %e2 = extractelement <8 x float> %vec, i64 2
  %e3 = extractelement <8 x float> %vec, i64 3
  %e4 = extractelement <8 x float> %vec, i64 4
  %e5 = extractelement <8 x float> %vec, i64 5
  %e6 = extractelement <8 x float> %vec, i64 6
  %e7 = extractelement <8 x float> %vec, i64 7
  %m0 = fmul float %e0, %e0
  %wc0 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m0, i8 9, i32 16, i32 0)
  %m1 = fmul float %e1, %e1
  %wc1 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m1, i8 9, i32 16, i32 0)
  %m2 = fmul float %e2, %e2
  %wc2 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m2, i8 9, i32 16, i32 0)
  %m3 = fmul float %e3, %e3
  %wc3 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m3, i8 9, i32 16, i32 0)
  %m4 = fmul float %e4, %e4
  %wc4 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m4, i8 9, i32 16, i32 0)
  %m5 = fmul float %e5, %e5
  %wc5 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m5, i8 9, i32 16, i32 0)
  %m6 = fmul float %e6, %e6
  %wc6 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m6, i8 9, i32 16, i32 0)
  %m7 = fmul float %e7, %e7
  %wc7 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m7, i8 9, i32 16, i32 0)
  %add0 = fadd float %wc0, %e0
  %add1 = fadd float %wc1, %e1
  %add2 = fadd float %wc2, %e2
  %add3 = fadd float %wc3, %e3
  %add4 = fadd float %wc4, %e4
  %add5 = fadd float %wc5, %e5
  %add6 = fadd float %wc6, %e6
  %add7 = fadd float %wc7, %e7
  %ins0 = insertelement <8 x float> undef, float %add0, i64 0
  %ins1 = insertelement <8 x float> %ins0, float %add1, i64 1
  %ins2 = insertelement <8 x float> %ins1, float %add2, i64 2
  %ins3 = insertelement <8 x float> %ins2, float %add3, i64 3
  %ins4 = insertelement <8 x float> %ins3, float %add4, i64 4
  %ins5 = insertelement <8 x float> %ins4, float %add5, i64 5
  %ins6 = insertelement <8 x float> %ins5, float %add6, i64 6
  %ins7 = insertelement <8 x float> %ins6, float %add7, i64 7
  %dst.ptr = getelementptr <8 x float>, ptr addrspace(1) %out, i64 %lane.ext
  store <8 x float> %ins7, ptr addrspace(1) %dst.ptr, align 4
  ret void
}

;==== stub_uniform_src: igc_opt igc_opt --igc-vectorizer --dce --regkey=VectorizerAllowWAVECLUSTERED=1
; define spir_kernel void @stub_uniform_src(ptr addrspace(1) %in, ptr addrspace(1) %out) #0 {
; entry:
;   %vec = load <8 x float>, ptr addrspace(1) %in, align 4
;   %e0 = extractelement <8 x float> %vec, i64 0
;   %e1 = extractelement <8 x float> %vec, i64 1
;   %e2 = extractelement <8 x float> %vec, i64 2
;   %e3 = extractelement <8 x float> %vec, i64 3
;   %e4 = extractelement <8 x float> %vec, i64 4
;   %e5 = extractelement <8 x float> %vec, i64 5
;   %e6 = extractelement <8 x float> %vec, i64 6
;   %e7 = extractelement <8 x float> %vec, i64 7
;   %vector = insertelement <8 x float> undef, float %e0, i32 0
;   %vector1 = insertelement <8 x float> %vector, float %e1, i32 1
;   %vector2 = insertelement <8 x float> %vector1, float %e2, i32 2
;   %vector3 = insertelement <8 x float> %vector2, float %e3, i32 3
;   %vector4 = insertelement <8 x float> %vector3, float %e4, i32 4
;   %vector5 = insertelement <8 x float> %vector4, float %e5, i32 5
;   %vector6 = insertelement <8 x float> %vector5, float %e6, i32 6
;   %vector7 = insertelement <8 x float> %vector6, float %e7, i32 7
;   %vectorized_binary = fmul <8 x float> %vector7, %vector7
;   %vector_extract = extractelement <8 x float> %vectorized_binary, i32 0
;   %vector_extract8 = extractelement <8 x float> %vectorized_binary, i32 1
;   %vector_extract9 = extractelement <8 x float> %vectorized_binary, i32 2
;   %vector_extract10 = extractelement <8 x float> %vectorized_binary, i32 3
;   %vector_extract11 = extractelement <8 x float> %vectorized_binary, i32 4
;   %vector_extract12 = extractelement <8 x float> %vectorized_binary, i32 5
;   %vector_extract13 = extractelement <8 x float> %vectorized_binary, i32 6
;   %vector_extract14 = extractelement <8 x float> %vectorized_binary, i32 7
;   %wc0 = call float @llvm.genx.GenISA.WaveClustered.f32(float %vector_extract, i8 9, i32 4, i32 0)
;   %wc1 = call float @llvm.genx.GenISA.WaveClustered.f32(float %vector_extract8, i8 9, i32 4, i32 0)
;   %wc2 = call float @llvm.genx.GenISA.WaveClustered.f32(float %vector_extract9, i8 9, i32 4, i32 0)
;   %wc3 = call float @llvm.genx.GenISA.WaveClustered.f32(float %vector_extract10, i8 9, i32 4, i32 0)
;   %wc4 = call float @llvm.genx.GenISA.WaveClustered.f32(float %vector_extract11, i8 9, i32 4, i32 0)
;   %wc5 = call float @llvm.genx.GenISA.WaveClustered.f32(float %vector_extract12, i8 9, i32 4, i32 0)
;   %wc6 = call float @llvm.genx.GenISA.WaveClustered.f32(float %vector_extract13, i8 9, i32 4, i32 0)
;   %wc7 = call float @llvm.genx.GenISA.WaveClustered.f32(float %vector_extract14, i8 9, i32 4, i32 0)
;   %vector15 = insertelement <8 x float> undef, float %wc0, i32 0
;   %vector16 = insertelement <8 x float> %vector15, float %wc1, i32 1
;   %vector17 = insertelement <8 x float> %vector16, float %wc2, i32 2
;   %vector18 = insertelement <8 x float> %vector17, float %wc3, i32 3
;   %vector19 = insertelement <8 x float> %vector18, float %wc4, i32 4
;   %vector20 = insertelement <8 x float> %vector19, float %wc5, i32 5
;   %vector21 = insertelement <8 x float> %vector20, float %wc6, i32 6
;   %vector22 = insertelement <8 x float> %vector21, float %wc7, i32 7
;   %vectorized_binary23 = fadd <8 x float> %vector22, %vector7
;   %lane = call i16 @llvm.genx.GenISA.simdLaneId()
;   %lane.ext = zext i16 %lane to i64
;   %dst.ptr = getelementptr <8 x float>, ptr addrspace(1) %out, i64 %lane.ext
;   store <8 x float> %vectorized_binary23, ptr addrspace(1) %dst.ptr, align 4
;   ret void
; }
;
;==== stub_uniform_src: full vISA (DumpVISAASMToConsole, BMG SIMD16)
; .version 4.2
;
; .kernel "stub_uniform_src"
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
; .decl in v_type=G type=uq num_elts=1 align=qword
; .decl out v_type=G type=uq num_elts=1 align=qword
; .decl vec v_type=G type=f num_elts=8 align=wordx32
; .decl in_0v v_type=G type=uq num_elts=1 align=wordx32
; .decl vectorized_binary v_type=G type=f num_elts=8 align=dword
; .decl wc0 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_vectorized_binary v_type=G type=f num_elts=16 align=wordx32
; .decl rearrangeSrc_reduceSrc_vectorized_binary v_type=G type=f num_elts=8 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_0v v_type=G type=f num_elts=8 align=dword
; .decl reduceSrc_vectorized_binary_0v v_type=G type=ud num_elts=16 align=wordx32 alias=<reduceSrc_vectorized_binary, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_1v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_2v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_0v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_3v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_4v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_5v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_3v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_6v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_4v, 0>
; .decl wc0_0v v_type=G type=f num_elts=16 align=wordx32
; .decl wc0_1v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc0_0v, 0>
; .decl wc0_2v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc0, 0>
; .decl wc1 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_vectorized_binary_1v v_type=G type=f num_elts=16 align=wordx32
; .decl rearrangeSrc_reduceSrc_vectorized_binary_7v v_type=G type=f num_elts=8 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_8v v_type=G type=f num_elts=8 align=dword
; .decl reduceSrc_vectorized_binary_2v v_type=G type=ud num_elts=16 align=wordx32 alias=<reduceSrc_vectorized_binary_1v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_9v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_7v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_10v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_8v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_11v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_12v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_13v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_11v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_14v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_12v, 0>
; .decl wc1_0v v_type=G type=f num_elts=16 align=wordx32
; .decl wc1_1v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc1_0v, 0>
; .decl wc1_2v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc1, 0>
; .decl wc2 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_vectorized_binary_3v v_type=G type=f num_elts=16 align=wordx32
; .decl rearrangeSrc_reduceSrc_vectorized_binary_15v v_type=G type=f num_elts=8 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_16v v_type=G type=f num_elts=8 align=dword
; .decl reduceSrc_vectorized_binary_4v v_type=G type=ud num_elts=16 align=wordx32 alias=<reduceSrc_vectorized_binary_3v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_17v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_15v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_18v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_16v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_19v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_20v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_21v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_19v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_22v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_20v, 0>
; .decl wc2_0v v_type=G type=f num_elts=16 align=wordx32
; .decl wc2_1v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc2_0v, 0>
; .decl wc2_2v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc2, 0>
; .decl wc3 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_vectorized_binary_5v v_type=G type=f num_elts=16 align=wordx32
; .decl rearrangeSrc_reduceSrc_vectorized_binary_23v v_type=G type=f num_elts=8 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_24v v_type=G type=f num_elts=8 align=dword
; .decl reduceSrc_vectorized_binary_6v v_type=G type=ud num_elts=16 align=wordx32 alias=<reduceSrc_vectorized_binary_5v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_25v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_23v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_26v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_24v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_27v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_28v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_29v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_27v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_30v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_28v, 0>
; .decl wc3_0v v_type=G type=f num_elts=16 align=wordx32
; .decl wc3_1v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc3_0v, 0>
; .decl wc3_2v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc3, 0>
; .decl wc4 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_vectorized_binary_7v v_type=G type=f num_elts=16 align=wordx32
; .decl rearrangeSrc_reduceSrc_vectorized_binary_31v v_type=G type=f num_elts=8 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_32v v_type=G type=f num_elts=8 align=dword
; .decl reduceSrc_vectorized_binary_8v v_type=G type=ud num_elts=16 align=wordx32 alias=<reduceSrc_vectorized_binary_7v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_33v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_31v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_34v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_32v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_35v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_36v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_37v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_35v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_38v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_36v, 0>
; .decl wc4_0v v_type=G type=f num_elts=16 align=wordx32
; .decl wc4_1v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc4_0v, 0>
; .decl wc4_2v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc4, 0>
; .decl wc5 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_vectorized_binary_9v v_type=G type=f num_elts=16 align=wordx32
; .decl rearrangeSrc_reduceSrc_vectorized_binary_39v v_type=G type=f num_elts=8 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_40v v_type=G type=f num_elts=8 align=dword
; .decl reduceSrc_vectorized_binary_10v v_type=G type=ud num_elts=16 align=wordx32 alias=<reduceSrc_vectorized_binary_9v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_41v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_39v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_42v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_40v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_43v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_44v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_45v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_43v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_46v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_44v, 0>
; .decl wc5_0v v_type=G type=f num_elts=16 align=wordx32
; .decl wc5_1v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc5_0v, 0>
; .decl wc5_2v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc5, 0>
; .decl wc6 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_vectorized_binary_11v v_type=G type=f num_elts=16 align=wordx32
; .decl rearrangeSrc_reduceSrc_vectorized_binary_47v v_type=G type=f num_elts=8 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_48v v_type=G type=f num_elts=8 align=dword
; .decl reduceSrc_vectorized_binary_12v v_type=G type=ud num_elts=16 align=wordx32 alias=<reduceSrc_vectorized_binary_11v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_49v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_47v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_50v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_48v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_51v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_52v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_53v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_51v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_54v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_52v, 0>
; .decl wc6_0v v_type=G type=f num_elts=16 align=wordx32
; .decl wc6_1v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc6_0v, 0>
; .decl wc6_2v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc6, 0>
; .decl wc7 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_vectorized_binary_13v v_type=G type=f num_elts=16 align=wordx32
; .decl rearrangeSrc_reduceSrc_vectorized_binary_55v v_type=G type=f num_elts=8 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_56v v_type=G type=f num_elts=8 align=dword
; .decl reduceSrc_vectorized_binary_14v v_type=G type=ud num_elts=16 align=wordx32 alias=<reduceSrc_vectorized_binary_13v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_57v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_55v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_58v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_56v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_59v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_60v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_61v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_59v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_62v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_60v, 0>
; .decl wc7_0v v_type=G type=f num_elts=16 align=wordx32
; .decl wc7_1v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc7_0v, 0>
; .decl wc7_2v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc7, 0>
; .decl vector15 v_type=G type=f num_elts=128 align=wordx32
; .decl vectorized_binary23 v_type=G type=f num_elts=128 align=wordx32
; .decl lane v_type=G type=w num_elts=16 align=wordx32
; .decl lane_ext v_type=G type=q num_elts=16 align=wordx32
; .decl lane_0v v_type=G type=uw num_elts=16 align=wordx32 alias=<lane, 0>
; .decl dst_ptr v_type=G type=uq num_elts=16 align=wordx32
; .decl V0032 v_type=G type=uq num_elts=16 align=wordx32
; .decl V0033 v_type=G type=uq num_elts=16 align=wordx32
; .decl V0034 v_type=G type=uq num_elts=16 align=wordx32
; .decl S0 v_type=S num_elts=1 v_name=S000
; .decl T6 v_type=T num_elts=1 v_name=T006
; .input in offset=0 size=8
; .input out offset=8 size=8
; .kernel_attr Target="3d"
; .kernel_attr SimdSize=16
;
; .function "_main_0"
; _main_0:
;     mov (M1_NM, 1) in_0v(0,0)<1> in(0,0)<0;1,0>                                  /// $1
;     lsc_load.ugm (M1_NM, 1)  vec:d32x8t  flat[in_0v]:a64                         /// $2
;     mul (M1_NM, 8) vectorized_binary(0,0)<1> vec(0,0)<1;1,0> vec(0,0)<1;1,0>     /// $3
;     mov (M1_NM, 16) reduceSrc_vectorized_binary(0,0)<1> 0x0:f                    /// $4
;     mov (M1, 16) reduceSrc_vectorized_binary(0,0)<1> vectorized_binary(0,0)<0;1,0> /// $5
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_vectorized_binary_1v(0,0)<1> reduceSrc_vectorized_binary_0v(0,0)<2;1,0> /// $6
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_vectorized_binary_2v(0,0)<1> reduceSrc_vectorized_binary_0v(0,1)<2;1,0> /// $7
;     add (M1_NM, 8) reduceSrc_vectorized_binary(0,0)<1> rearrangeSrc_reduceSrc_vectorized_binary(0,0)<1;1,0> rearrangeSrc_reduceSrc_vectorized_binary_0v(0,0)<1;1,0> /// $8
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_vectorized_binary_5v(0,0)<1> reduceSrc_vectorized_binary_0v(0,0)<2;1,0> /// $9
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_vectorized_binary_6v(0,0)<1> reduceSrc_vectorized_binary_0v(0,1)<2;1,0> /// $10
;     add (M1_NM, 4) wc0_0v(0,0)<1> rearrangeSrc_reduceSrc_vectorized_binary_3v(0,0)<1;1,0> rearrangeSrc_reduceSrc_vectorized_binary_4v(0,0)<1;1,0> /// $11
;     mov (M1, 16) wc0_2v(0,0)<1> wc0_1v(0,0)<1;4,0>                               /// $12
;     mov (M1_NM, 16) reduceSrc_vectorized_binary_1v(0,0)<1> 0x0:f                 /// $13
;     mov (M1, 16) reduceSrc_vectorized_binary_1v(0,0)<1> vectorized_binary(0,1)<0;1,0> /// $14
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_vectorized_binary_9v(0,0)<1> reduceSrc_vectorized_binary_2v(0,0)<2;1,0> /// $15
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_vectorized_binary_10v(0,0)<1> reduceSrc_vectorized_binary_2v(0,1)<2;1,0> /// $16
;     add (M1_NM, 8) reduceSrc_vectorized_binary_1v(0,0)<1> rearrangeSrc_reduceSrc_vectorized_binary_7v(0,0)<1;1,0> rearrangeSrc_reduceSrc_vectorized_binary_8v(0,0)<1;1,0> /// $17
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_vectorized_binary_13v(0,0)<1> reduceSrc_vectorized_binary_2v(0,0)<2;1,0> /// $18
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_vectorized_binary_14v(0,0)<1> reduceSrc_vectorized_binary_2v(0,1)<2;1,0> /// $19
;     add (M1_NM, 4) wc1_0v(0,0)<1> rearrangeSrc_reduceSrc_vectorized_binary_11v(0,0)<1;1,0> rearrangeSrc_reduceSrc_vectorized_binary_12v(0,0)<1;1,0> /// $20
;     mov (M1, 16) wc1_2v(0,0)<1> wc1_1v(0,0)<1;4,0>                               /// $21
;     mov (M1_NM, 16) reduceSrc_vectorized_binary_3v(0,0)<1> 0x0:f                 /// $22
;     mov (M1, 16) reduceSrc_vectorized_binary_3v(0,0)<1> vectorized_binary(0,2)<0;1,0> /// $23
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_vectorized_binary_17v(0,0)<1> reduceSrc_vectorized_binary_4v(0,0)<2;1,0> /// $24
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_vectorized_binary_18v(0,0)<1> reduceSrc_vectorized_binary_4v(0,1)<2;1,0> /// $25
;     add (M1_NM, 8) reduceSrc_vectorized_binary_3v(0,0)<1> rearrangeSrc_reduceSrc_vectorized_binary_15v(0,0)<1;1,0> rearrangeSrc_reduceSrc_vectorized_binary_16v(0,0)<1;1,0> /// $26
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_vectorized_binary_21v(0,0)<1> reduceSrc_vectorized_binary_4v(0,0)<2;1,0> /// $27
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_vectorized_binary_22v(0,0)<1> reduceSrc_vectorized_binary_4v(0,1)<2;1,0> /// $28
;     add (M1_NM, 4) wc2_0v(0,0)<1> rearrangeSrc_reduceSrc_vectorized_binary_19v(0,0)<1;1,0> rearrangeSrc_reduceSrc_vectorized_binary_20v(0,0)<1;1,0> /// $29
;     mov (M1, 16) wc2_2v(0,0)<1> wc2_1v(0,0)<1;4,0>                               /// $30
;     mov (M1_NM, 16) reduceSrc_vectorized_binary_5v(0,0)<1> 0x0:f                 /// $31
;     mov (M1, 16) reduceSrc_vectorized_binary_5v(0,0)<1> vectorized_binary(0,3)<0;1,0> /// $32
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_vectorized_binary_25v(0,0)<1> reduceSrc_vectorized_binary_6v(0,0)<2;1,0> /// $33
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_vectorized_binary_26v(0,0)<1> reduceSrc_vectorized_binary_6v(0,1)<2;1,0> /// $34
;     add (M1_NM, 8) reduceSrc_vectorized_binary_5v(0,0)<1> rearrangeSrc_reduceSrc_vectorized_binary_23v(0,0)<1;1,0> rearrangeSrc_reduceSrc_vectorized_binary_24v(0,0)<1;1,0> /// $35
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_vectorized_binary_29v(0,0)<1> reduceSrc_vectorized_binary_6v(0,0)<2;1,0> /// $36
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_vectorized_binary_30v(0,0)<1> reduceSrc_vectorized_binary_6v(0,1)<2;1,0> /// $37
;     add (M1_NM, 4) wc3_0v(0,0)<1> rearrangeSrc_reduceSrc_vectorized_binary_27v(0,0)<1;1,0> rearrangeSrc_reduceSrc_vectorized_binary_28v(0,0)<1;1,0> /// $38
;     mov (M1, 16) wc3_2v(0,0)<1> wc3_1v(0,0)<1;4,0>                               /// $39
;     mov (M1_NM, 16) reduceSrc_vectorized_binary_7v(0,0)<1> 0x0:f                 /// $40
;     mov (M1, 16) reduceSrc_vectorized_binary_7v(0,0)<1> vectorized_binary(0,4)<0;1,0> /// $41
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_vectorized_binary_33v(0,0)<1> reduceSrc_vectorized_binary_8v(0,0)<2;1,0> /// $42
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_vectorized_binary_34v(0,0)<1> reduceSrc_vectorized_binary_8v(0,1)<2;1,0> /// $43
;     add (M1_NM, 8) reduceSrc_vectorized_binary_7v(0,0)<1> rearrangeSrc_reduceSrc_vectorized_binary_31v(0,0)<1;1,0> rearrangeSrc_reduceSrc_vectorized_binary_32v(0,0)<1;1,0> /// $44
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_vectorized_binary_37v(0,0)<1> reduceSrc_vectorized_binary_8v(0,0)<2;1,0> /// $45
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_vectorized_binary_38v(0,0)<1> reduceSrc_vectorized_binary_8v(0,1)<2;1,0> /// $46
;     add (M1_NM, 4) wc4_0v(0,0)<1> rearrangeSrc_reduceSrc_vectorized_binary_35v(0,0)<1;1,0> rearrangeSrc_reduceSrc_vectorized_binary_36v(0,0)<1;1,0> /// $47
;     mov (M1, 16) wc4_2v(0,0)<1> wc4_1v(0,0)<1;4,0>                               /// $48
;     mov (M1_NM, 16) reduceSrc_vectorized_binary_9v(0,0)<1> 0x0:f                 /// $49
;     mov (M1, 16) reduceSrc_vectorized_binary_9v(0,0)<1> vectorized_binary(0,5)<0;1,0> /// $50
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_vectorized_binary_41v(0,0)<1> reduceSrc_vectorized_binary_10v(0,0)<2;1,0> /// $51
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_vectorized_binary_42v(0,0)<1> reduceSrc_vectorized_binary_10v(0,1)<2;1,0> /// $52
;     add (M1_NM, 8) reduceSrc_vectorized_binary_9v(0,0)<1> rearrangeSrc_reduceSrc_vectorized_binary_39v(0,0)<1;1,0> rearrangeSrc_reduceSrc_vectorized_binary_40v(0,0)<1;1,0> /// $53
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_vectorized_binary_45v(0,0)<1> reduceSrc_vectorized_binary_10v(0,0)<2;1,0> /// $54
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_vectorized_binary_46v(0,0)<1> reduceSrc_vectorized_binary_10v(0,1)<2;1,0> /// $55
;     add (M1_NM, 4) wc5_0v(0,0)<1> rearrangeSrc_reduceSrc_vectorized_binary_43v(0,0)<1;1,0> rearrangeSrc_reduceSrc_vectorized_binary_44v(0,0)<1;1,0> /// $56
;     mov (M1, 16) wc5_2v(0,0)<1> wc5_1v(0,0)<1;4,0>                               /// $57
;     mov (M1_NM, 16) reduceSrc_vectorized_binary_11v(0,0)<1> 0x0:f                /// $58
;     mov (M1, 16) reduceSrc_vectorized_binary_11v(0,0)<1> vectorized_binary(0,6)<0;1,0> /// $59
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_vectorized_binary_49v(0,0)<1> reduceSrc_vectorized_binary_12v(0,0)<2;1,0> /// $60
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_vectorized_binary_50v(0,0)<1> reduceSrc_vectorized_binary_12v(0,1)<2;1,0> /// $61
;     add (M1_NM, 8) reduceSrc_vectorized_binary_11v(0,0)<1> rearrangeSrc_reduceSrc_vectorized_binary_47v(0,0)<1;1,0> rearrangeSrc_reduceSrc_vectorized_binary_48v(0,0)<1;1,0> /// $62
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_vectorized_binary_53v(0,0)<1> reduceSrc_vectorized_binary_12v(0,0)<2;1,0> /// $63
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_vectorized_binary_54v(0,0)<1> reduceSrc_vectorized_binary_12v(0,1)<2;1,0> /// $64
;     add (M1_NM, 4) wc6_0v(0,0)<1> rearrangeSrc_reduceSrc_vectorized_binary_51v(0,0)<1;1,0> rearrangeSrc_reduceSrc_vectorized_binary_52v(0,0)<1;1,0> /// $65
;     mov (M1, 16) wc6_2v(0,0)<1> wc6_1v(0,0)<1;4,0>                               /// $66
;     mov (M1_NM, 16) reduceSrc_vectorized_binary_13v(0,0)<1> 0x0:f                /// $67
;     mov (M1, 16) reduceSrc_vectorized_binary_13v(0,0)<1> vectorized_binary(0,7)<0;1,0> /// $68
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_vectorized_binary_57v(0,0)<1> reduceSrc_vectorized_binary_14v(0,0)<2;1,0> /// $69
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_vectorized_binary_58v(0,0)<1> reduceSrc_vectorized_binary_14v(0,1)<2;1,0> /// $70
;     add (M1_NM, 8) reduceSrc_vectorized_binary_13v(0,0)<1> rearrangeSrc_reduceSrc_vectorized_binary_55v(0,0)<1;1,0> rearrangeSrc_reduceSrc_vectorized_binary_56v(0,0)<1;1,0> /// $71
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_vectorized_binary_61v(0,0)<1> reduceSrc_vectorized_binary_14v(0,0)<2;1,0> /// $72
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_vectorized_binary_62v(0,0)<1> reduceSrc_vectorized_binary_14v(0,1)<2;1,0> /// $73
;     add (M1_NM, 4) wc7_0v(0,0)<1> rearrangeSrc_reduceSrc_vectorized_binary_59v(0,0)<1;1,0> rearrangeSrc_reduceSrc_vectorized_binary_60v(0,0)<1;1,0> /// $74
;     mov (M1, 16) wc7_2v(0,0)<1> wc7_1v(0,0)<1;4,0>                               /// $75
;     mov (M1, 16) vector15(0,0)<1> wc0(0,0)<1;1,0>                                /// $76
;     mov (M1, 16) vector15(1,0)<1> wc1(0,0)<1;1,0>                                /// $77
;     mov (M1, 16) vector15(2,0)<1> wc2(0,0)<1;1,0>                                /// $78
;     mov (M1, 16) vector15(3,0)<1> wc3(0,0)<1;1,0>                                /// $79
;     mov (M1, 16) vector15(4,0)<1> wc4(0,0)<1;1,0>                                /// $80
;     mov (M1, 16) vector15(5,0)<1> wc5(0,0)<1;1,0>                                /// $81
;     mov (M1, 16) vector15(6,0)<1> wc6(0,0)<1;1,0>                                /// $82
;     mov (M1, 16) vector15(7,0)<1> wc7(0,0)<1;1,0>                                /// $83
;     add (M1, 16) vectorized_binary23(0,0)<1> vector15(0,0)<1;1,0> vec(0,0)<0;1,0> /// $84
;     add (M1, 16) vectorized_binary23(1,0)<1> vector15(1,0)<1;1,0> vec(0,1)<0;1,0> /// $85
;     add (M1, 16) vectorized_binary23(2,0)<1> vector15(2,0)<1;1,0> vec(0,2)<0;1,0> /// $86
;     add (M1, 16) vectorized_binary23(3,0)<1> vector15(3,0)<1;1,0> vec(0,3)<0;1,0> /// $87
;     add (M1, 16) vectorized_binary23(4,0)<1> vector15(4,0)<1;1,0> vec(0,4)<0;1,0> /// $88
;     add (M1, 16) vectorized_binary23(5,0)<1> vector15(5,0)<1;1,0> vec(0,5)<0;1,0> /// $89
;     add (M1, 16) vectorized_binary23(6,0)<1> vector15(6,0)<1;1,0> vec(0,6)<0;1,0> /// $90
;     add (M1, 16) vectorized_binary23(7,0)<1> vector15(7,0)<1;1,0> vec(0,7)<0;1,0> /// $91
;     mov (M1_NM, 8) lane(0,0)<1> 0x76543210:v                                     /// $92
;     add (M1_NM, 8) lane(0,8)<1> lane(0,0)<1;1,0> 0x8:w                           /// $93
;     mov (M1, 16) lane_ext(0,0)<1> lane_0v(0,0)<1;1,0>                            /// $94
;     shl (M1, 16) V0033(0,0)<1> lane_ext(0,0)<1;1,0> 0x5:ud                       /// $95
;     add (M1, 16) V0034(0,0)<1> out(0,0)<0;1,0> V0033(0,0)<1;1,0>                 /// $96
;     mov (M1, 16) dst_ptr(0,0)<1> V0034(0,0)<1;1,0>                               /// $97
;     lsc_store.ugm (M1, 16)  flat[dst_ptr]:a64  vectorized_binary23:d32x8         /// $98
;     ret (M1, 1)                                                                  /// $99
;
; //Platform: XE2
; //Build option: "-enableUnsafeCP_DF -wideMulMadOpsEn -enableCoalesceScalarMoves -supportLSCImmScale 0 -samplerHeaderWA -enablePreemptionR0Only -noStitchExternFunc -emitCrossThreadOffR0Reloc -abortOnSpill 4 -enableBundleCR 3 -freqBasedSpillCost 8 -freqBasedSpillCostFunc 1 -boundsChecking -nopresched -nodpsendreorder -PVCSendWARWA -dumpcommonisa -isaasmToConsole -printHexFloatInAsm -noverifyCISA -enableHalfLSC -partialInt64 -activeThreadsOnlyBarrier -GRFBumpUpNumber 2 "
;==== end of stub_uniform_src dumps

define spir_kernel void @stub_uniform_src(ptr addrspace(1) %in, ptr addrspace(1) %out) #0 {
entry:
  %vec = load <8 x float>, ptr addrspace(1) %in, align 4
  %e0 = extractelement <8 x float> %vec, i64 0
  %e1 = extractelement <8 x float> %vec, i64 1
  %e2 = extractelement <8 x float> %vec, i64 2
  %e3 = extractelement <8 x float> %vec, i64 3
  %e4 = extractelement <8 x float> %vec, i64 4
  %e5 = extractelement <8 x float> %vec, i64 5
  %e6 = extractelement <8 x float> %vec, i64 6
  %e7 = extractelement <8 x float> %vec, i64 7
  %m0 = fmul float %e0, %e0
  %wc0 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m0, i8 9, i32 4, i32 0)
  %m1 = fmul float %e1, %e1
  %wc1 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m1, i8 9, i32 4, i32 0)
  %m2 = fmul float %e2, %e2
  %wc2 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m2, i8 9, i32 4, i32 0)
  %m3 = fmul float %e3, %e3
  %wc3 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m3, i8 9, i32 4, i32 0)
  %m4 = fmul float %e4, %e4
  %wc4 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m4, i8 9, i32 4, i32 0)
  %m5 = fmul float %e5, %e5
  %wc5 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m5, i8 9, i32 4, i32 0)
  %m6 = fmul float %e6, %e6
  %wc6 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m6, i8 9, i32 4, i32 0)
  %m7 = fmul float %e7, %e7
  %wc7 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m7, i8 9, i32 4, i32 0)
  %add0 = fadd float %wc0, %e0
  %add1 = fadd float %wc1, %e1
  %add2 = fadd float %wc2, %e2
  %add3 = fadd float %wc3, %e3
  %add4 = fadd float %wc4, %e4
  %add5 = fadd float %wc5, %e5
  %add6 = fadd float %wc6, %e6
  %add7 = fadd float %wc7, %e7
  %ins0 = insertelement <8 x float> undef, float %add0, i64 0
  %ins1 = insertelement <8 x float> %ins0, float %add1, i64 1
  %ins2 = insertelement <8 x float> %ins1, float %add2, i64 2
  %ins3 = insertelement <8 x float> %ins2, float %add3, i64 3
  %ins4 = insertelement <8 x float> %ins3, float %add4, i64 4
  %ins5 = insertelement <8 x float> %ins4, float %add5, i64 5
  %ins6 = insertelement <8 x float> %ins5, float %add6, i64 6
  %ins7 = insertelement <8 x float> %ins6, float %add7, i64 7
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %lane.ext = zext i16 %lane to i64
  %dst.ptr = getelementptr <8 x float>, ptr addrspace(1) %out, i64 %lane.ext
  store <8 x float> %ins7, ptr addrspace(1) %dst.ptr, align 4
  ret void
}

;==== stub_helper_all_lanes: igc_opt igc_opt --igc-vectorizer --dce --regkey=VectorizerAllowWAVECLUSTERED=1
; define spir_kernel void @stub_helper_all_lanes(ptr addrspace(1) %in, ptr addrspace(1) %out) #0 {
; entry:
;   %lane = call i16 @llvm.genx.GenISA.simdLaneId()
;   %lane.ext = zext i16 %lane to i64
;   %src.ptr = getelementptr <8 x float>, ptr addrspace(1) %in, i64 %lane.ext
;   %vec = load <8 x float>, ptr addrspace(1) %src.ptr, align 4
;   %e0 = extractelement <8 x float> %vec, i64 0
;   %e1 = extractelement <8 x float> %vec, i64 1
;   %e2 = extractelement <8 x float> %vec, i64 2
;   %e3 = extractelement <8 x float> %vec, i64 3
;   %e4 = extractelement <8 x float> %vec, i64 4
;   %e5 = extractelement <8 x float> %vec, i64 5
;   %e6 = extractelement <8 x float> %vec, i64 6
;   %e7 = extractelement <8 x float> %vec, i64 7
;   %vector = insertelement <8 x float> undef, float %e0, i32 0
;   %vector1 = insertelement <8 x float> %vector, float %e1, i32 1
;   %vector2 = insertelement <8 x float> %vector1, float %e2, i32 2
;   %vector3 = insertelement <8 x float> %vector2, float %e3, i32 3
;   %vector4 = insertelement <8 x float> %vector3, float %e4, i32 4
;   %vector5 = insertelement <8 x float> %vector4, float %e5, i32 5
;   %vector6 = insertelement <8 x float> %vector5, float %e6, i32 6
;   %vector7 = insertelement <8 x float> %vector6, float %e7, i32 7
;   %vectorized_binary = fmul <8 x float> %vector7, %vector7
;   %vector_extract = extractelement <8 x float> %vectorized_binary, i32 0
;   %vector_extract8 = extractelement <8 x float> %vectorized_binary, i32 1
;   %vector_extract9 = extractelement <8 x float> %vectorized_binary, i32 2
;   %vector_extract10 = extractelement <8 x float> %vectorized_binary, i32 3
;   %vector_extract11 = extractelement <8 x float> %vectorized_binary, i32 4
;   %vector_extract12 = extractelement <8 x float> %vectorized_binary, i32 5
;   %vector_extract13 = extractelement <8 x float> %vectorized_binary, i32 6
;   %vector_extract14 = extractelement <8 x float> %vectorized_binary, i32 7
;   %wc0 = call float @llvm.genx.GenISA.WaveClustered.f32(float %vector_extract, i8 9, i32 4, i32 3)
;   %wc1 = call float @llvm.genx.GenISA.WaveClustered.f32(float %vector_extract8, i8 9, i32 4, i32 3)
;   %wc2 = call float @llvm.genx.GenISA.WaveClustered.f32(float %vector_extract9, i8 9, i32 4, i32 3)
;   %wc3 = call float @llvm.genx.GenISA.WaveClustered.f32(float %vector_extract10, i8 9, i32 4, i32 3)
;   %wc4 = call float @llvm.genx.GenISA.WaveClustered.f32(float %vector_extract11, i8 9, i32 4, i32 3)
;   %wc5 = call float @llvm.genx.GenISA.WaveClustered.f32(float %vector_extract12, i8 9, i32 4, i32 3)
;   %wc6 = call float @llvm.genx.GenISA.WaveClustered.f32(float %vector_extract13, i8 9, i32 4, i32 3)
;   %wc7 = call float @llvm.genx.GenISA.WaveClustered.f32(float %vector_extract14, i8 9, i32 4, i32 3)
;   %vector15 = insertelement <8 x float> undef, float %wc0, i32 0
;   %vector16 = insertelement <8 x float> %vector15, float %wc1, i32 1
;   %vector17 = insertelement <8 x float> %vector16, float %wc2, i32 2
;   %vector18 = insertelement <8 x float> %vector17, float %wc3, i32 3
;   %vector19 = insertelement <8 x float> %vector18, float %wc4, i32 4
;   %vector20 = insertelement <8 x float> %vector19, float %wc5, i32 5
;   %vector21 = insertelement <8 x float> %vector20, float %wc6, i32 6
;   %vector22 = insertelement <8 x float> %vector21, float %wc7, i32 7
;   %vectorized_binary23 = fadd <8 x float> %vector22, %vector7
;   %dst.ptr = getelementptr <8 x float>, ptr addrspace(1) %out, i64 %lane.ext
;   store <8 x float> %vectorized_binary23, ptr addrspace(1) %dst.ptr, align 4
;   ret void
; }
;
;==== stub_helper_all_lanes: full vISA (DumpVISAASMToConsole, BMG SIMD16)
; .version 4.2
;
; .kernel "stub_helper_all_lanes"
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
; .decl in v_type=G type=uq num_elts=1 align=qword
; .decl out v_type=G type=uq num_elts=1 align=qword
; .decl vec v_type=G type=f num_elts=128 align=wordx32
; .decl lane v_type=G type=w num_elts=16 align=wordx32
; .decl lane_ext v_type=G type=q num_elts=16 align=wordx32
; .decl lane_0v v_type=G type=uw num_elts=16 align=wordx32 alias=<lane, 0>
; .decl src_ptr v_type=G type=uq num_elts=16 align=wordx32
; .decl V0032 v_type=G type=uq num_elts=16 align=wordx32
; .decl V0033 v_type=G type=uq num_elts=16 align=wordx32
; .decl V0034 v_type=G type=uq num_elts=16 align=wordx32
; .decl vectorized_binary v_type=G type=f num_elts=128 align=wordx32
; .decl wc0 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_vectorized_binary v_type=G type=f num_elts=16 align=wordx32
; .decl rearrangeSrc_reduceSrc_vectorized_binary v_type=G type=f num_elts=8 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_0v v_type=G type=f num_elts=8 align=dword
; .decl reduceSrc_vectorized_binary_0v v_type=G type=ud num_elts=16 align=wordx32 alias=<reduceSrc_vectorized_binary, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_1v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_2v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_0v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_3v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_4v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_5v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_3v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_6v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_4v, 0>
; .decl wc0_0v v_type=G type=f num_elts=16 align=wordx32
; .decl wc0_1v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc0_0v, 0>
; .decl wc0_2v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc0, 0>
; .decl wc1 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_vectorized_binary_1v v_type=G type=f num_elts=16 align=wordx32
; .decl rearrangeSrc_reduceSrc_vectorized_binary_7v v_type=G type=f num_elts=8 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_8v v_type=G type=f num_elts=8 align=dword
; .decl reduceSrc_vectorized_binary_2v v_type=G type=ud num_elts=16 align=wordx32 alias=<reduceSrc_vectorized_binary_1v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_9v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_7v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_10v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_8v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_11v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_12v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_13v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_11v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_14v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_12v, 0>
; .decl wc1_0v v_type=G type=f num_elts=16 align=wordx32
; .decl wc1_1v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc1_0v, 0>
; .decl wc1_2v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc1, 0>
; .decl wc2 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_vectorized_binary_3v v_type=G type=f num_elts=16 align=wordx32
; .decl rearrangeSrc_reduceSrc_vectorized_binary_15v v_type=G type=f num_elts=8 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_16v v_type=G type=f num_elts=8 align=dword
; .decl reduceSrc_vectorized_binary_4v v_type=G type=ud num_elts=16 align=wordx32 alias=<reduceSrc_vectorized_binary_3v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_17v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_15v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_18v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_16v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_19v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_20v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_21v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_19v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_22v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_20v, 0>
; .decl wc2_0v v_type=G type=f num_elts=16 align=wordx32
; .decl wc2_1v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc2_0v, 0>
; .decl wc2_2v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc2, 0>
; .decl wc3 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_vectorized_binary_5v v_type=G type=f num_elts=16 align=wordx32
; .decl rearrangeSrc_reduceSrc_vectorized_binary_23v v_type=G type=f num_elts=8 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_24v v_type=G type=f num_elts=8 align=dword
; .decl reduceSrc_vectorized_binary_6v v_type=G type=ud num_elts=16 align=wordx32 alias=<reduceSrc_vectorized_binary_5v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_25v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_23v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_26v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_24v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_27v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_28v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_29v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_27v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_30v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_28v, 0>
; .decl wc3_0v v_type=G type=f num_elts=16 align=wordx32
; .decl wc3_1v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc3_0v, 0>
; .decl wc3_2v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc3, 0>
; .decl wc4 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_vectorized_binary_7v v_type=G type=f num_elts=16 align=wordx32
; .decl rearrangeSrc_reduceSrc_vectorized_binary_31v v_type=G type=f num_elts=8 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_32v v_type=G type=f num_elts=8 align=dword
; .decl reduceSrc_vectorized_binary_8v v_type=G type=ud num_elts=16 align=wordx32 alias=<reduceSrc_vectorized_binary_7v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_33v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_31v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_34v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_32v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_35v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_36v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_37v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_35v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_38v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_36v, 0>
; .decl wc4_0v v_type=G type=f num_elts=16 align=wordx32
; .decl wc4_1v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc4_0v, 0>
; .decl wc4_2v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc4, 0>
; .decl wc5 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_vectorized_binary_9v v_type=G type=f num_elts=16 align=wordx32
; .decl rearrangeSrc_reduceSrc_vectorized_binary_39v v_type=G type=f num_elts=8 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_40v v_type=G type=f num_elts=8 align=dword
; .decl reduceSrc_vectorized_binary_10v v_type=G type=ud num_elts=16 align=wordx32 alias=<reduceSrc_vectorized_binary_9v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_41v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_39v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_42v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_40v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_43v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_44v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_45v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_43v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_46v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_44v, 0>
; .decl wc5_0v v_type=G type=f num_elts=16 align=wordx32
; .decl wc5_1v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc5_0v, 0>
; .decl wc5_2v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc5, 0>
; .decl wc6 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_vectorized_binary_11v v_type=G type=f num_elts=16 align=wordx32
; .decl rearrangeSrc_reduceSrc_vectorized_binary_47v v_type=G type=f num_elts=8 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_48v v_type=G type=f num_elts=8 align=dword
; .decl reduceSrc_vectorized_binary_12v v_type=G type=ud num_elts=16 align=wordx32 alias=<reduceSrc_vectorized_binary_11v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_49v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_47v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_50v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_48v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_51v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_52v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_53v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_51v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_54v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_52v, 0>
; .decl wc6_0v v_type=G type=f num_elts=16 align=wordx32
; .decl wc6_1v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc6_0v, 0>
; .decl wc6_2v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc6, 0>
; .decl wc7 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_vectorized_binary_13v v_type=G type=f num_elts=16 align=wordx32
; .decl rearrangeSrc_reduceSrc_vectorized_binary_55v v_type=G type=f num_elts=8 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_56v v_type=G type=f num_elts=8 align=dword
; .decl reduceSrc_vectorized_binary_14v v_type=G type=ud num_elts=16 align=wordx32 alias=<reduceSrc_vectorized_binary_13v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_57v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_55v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_58v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_56v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_59v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_60v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_vectorized_binary_61v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_59v, 0>
; .decl rearrangeSrc_reduceSrc_vectorized_binary_62v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_vectorized_binary_60v, 0>
; .decl wc7_0v v_type=G type=f num_elts=16 align=wordx32
; .decl wc7_1v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc7_0v, 0>
; .decl wc7_2v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc7, 0>
; .decl vector15 v_type=G type=f num_elts=128 align=wordx32
; .decl vectorized_binary23 v_type=G type=f num_elts=128 align=wordx32
; .decl dst_ptr v_type=G type=uq num_elts=16 align=wordx32
; .decl V0035 v_type=G type=uq num_elts=16 align=wordx32
; .decl V0036 v_type=G type=uq num_elts=16 align=wordx32
; .decl V0037 v_type=G type=uq num_elts=16 align=wordx32
; .decl S0 v_type=S num_elts=1 v_name=S000
; .decl T6 v_type=T num_elts=1 v_name=T006
; .input in offset=0 size=8
; .input out offset=8 size=8
; .kernel_attr Target="3d"
; .kernel_attr SimdSize=16
;
; .function "_main_0"
; _main_0:
;     mov (M1_NM, 8) lane(0,0)<1> 0x76543210:v                                     /// $1
;     add (M1_NM, 8) lane(0,8)<1> lane(0,0)<1;1,0> 0x8:w                           /// $2
;     mov (M1, 16) lane_ext(0,0)<1> lane_0v(0,0)<1;1,0>                            /// $3
;     shl (M1, 16) V0033(0,0)<1> lane_ext(0,0)<1;1,0> 0x5:ud                       /// $4
;     add (M1, 16) V0034(0,0)<1> in(0,0)<0;1,0> V0033(0,0)<1;1,0>                  /// $5
;     mov (M1, 16) src_ptr(0,0)<1> V0034(0,0)<1;1,0>                               /// $6
;     lsc_load.ugm (M1, 16)  vec:d32x8  flat[src_ptr]:a64                          /// $7
;     mul (M1, 16) vectorized_binary(0,0)<1> vec(0,0)<1;1,0> vec(0,0)<1;1,0>       /// $8
;     mul (M1, 16) vectorized_binary(1,0)<1> vec(1,0)<1;1,0> vec(1,0)<1;1,0>       /// $9
;     mul (M1, 16) vectorized_binary(2,0)<1> vec(2,0)<1;1,0> vec(2,0)<1;1,0>       /// $10
;     mul (M1, 16) vectorized_binary(3,0)<1> vec(3,0)<1;1,0> vec(3,0)<1;1,0>       /// $11
;     mul (M1, 16) vectorized_binary(4,0)<1> vec(4,0)<1;1,0> vec(4,0)<1;1,0>       /// $12
;     mul (M1, 16) vectorized_binary(5,0)<1> vec(5,0)<1;1,0> vec(5,0)<1;1,0>       /// $13
;     mul (M1, 16) vectorized_binary(6,0)<1> vec(6,0)<1;1,0> vec(6,0)<1;1,0>       /// $14
;     mul (M1, 16) vectorized_binary(7,0)<1> vec(7,0)<1;1,0> vec(7,0)<1;1,0>       /// $15
;     mov (M1_NM, 16) reduceSrc_vectorized_binary(0,0)<1> 0x0:f                    /// $16
;     mov (M1_NM, 16) reduceSrc_vectorized_binary(0,0)<1> vectorized_binary(0,0)<1;1,0> /// $17
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_vectorized_binary_1v(0,0)<1> reduceSrc_vectorized_binary_0v(0,0)<2;1,0> /// $18
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_vectorized_binary_2v(0,0)<1> reduceSrc_vectorized_binary_0v(0,1)<2;1,0> /// $19
;     add (M1_NM, 8) reduceSrc_vectorized_binary(0,0)<1> rearrangeSrc_reduceSrc_vectorized_binary(0,0)<1;1,0> rearrangeSrc_reduceSrc_vectorized_binary_0v(0,0)<1;1,0> /// $20
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_vectorized_binary_5v(0,0)<1> reduceSrc_vectorized_binary_0v(0,0)<2;1,0> /// $21
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_vectorized_binary_6v(0,0)<1> reduceSrc_vectorized_binary_0v(0,1)<2;1,0> /// $22
;     add (M1_NM, 4) wc0_0v(0,0)<1> rearrangeSrc_reduceSrc_vectorized_binary_3v(0,0)<1;1,0> rearrangeSrc_reduceSrc_vectorized_binary_4v(0,0)<1;1,0> /// $23
;     mov (M1_NM, 16) wc0_2v(0,0)<1> wc0_1v(0,0)<1;4,0>                            /// $24
;     mov (M1_NM, 16) reduceSrc_vectorized_binary_1v(0,0)<1> 0x0:f                 /// $25
;     mov (M1_NM, 16) reduceSrc_vectorized_binary_1v(0,0)<1> vectorized_binary(1,0)<1;1,0> /// $26
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_vectorized_binary_9v(0,0)<1> reduceSrc_vectorized_binary_2v(0,0)<2;1,0> /// $27
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_vectorized_binary_10v(0,0)<1> reduceSrc_vectorized_binary_2v(0,1)<2;1,0> /// $28
;     add (M1_NM, 8) reduceSrc_vectorized_binary_1v(0,0)<1> rearrangeSrc_reduceSrc_vectorized_binary_7v(0,0)<1;1,0> rearrangeSrc_reduceSrc_vectorized_binary_8v(0,0)<1;1,0> /// $29
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_vectorized_binary_13v(0,0)<1> reduceSrc_vectorized_binary_2v(0,0)<2;1,0> /// $30
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_vectorized_binary_14v(0,0)<1> reduceSrc_vectorized_binary_2v(0,1)<2;1,0> /// $31
;     add (M1_NM, 4) wc1_0v(0,0)<1> rearrangeSrc_reduceSrc_vectorized_binary_11v(0,0)<1;1,0> rearrangeSrc_reduceSrc_vectorized_binary_12v(0,0)<1;1,0> /// $32
;     mov (M1_NM, 16) wc1_2v(0,0)<1> wc1_1v(0,0)<1;4,0>                            /// $33
;     mov (M1_NM, 16) reduceSrc_vectorized_binary_3v(0,0)<1> 0x0:f                 /// $34
;     mov (M1_NM, 16) reduceSrc_vectorized_binary_3v(0,0)<1> vectorized_binary(2,0)<1;1,0> /// $35
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_vectorized_binary_17v(0,0)<1> reduceSrc_vectorized_binary_4v(0,0)<2;1,0> /// $36
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_vectorized_binary_18v(0,0)<1> reduceSrc_vectorized_binary_4v(0,1)<2;1,0> /// $37
;     add (M1_NM, 8) reduceSrc_vectorized_binary_3v(0,0)<1> rearrangeSrc_reduceSrc_vectorized_binary_15v(0,0)<1;1,0> rearrangeSrc_reduceSrc_vectorized_binary_16v(0,0)<1;1,0> /// $38
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_vectorized_binary_21v(0,0)<1> reduceSrc_vectorized_binary_4v(0,0)<2;1,0> /// $39
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_vectorized_binary_22v(0,0)<1> reduceSrc_vectorized_binary_4v(0,1)<2;1,0> /// $40
;     add (M1_NM, 4) wc2_0v(0,0)<1> rearrangeSrc_reduceSrc_vectorized_binary_19v(0,0)<1;1,0> rearrangeSrc_reduceSrc_vectorized_binary_20v(0,0)<1;1,0> /// $41
;     mov (M1_NM, 16) wc2_2v(0,0)<1> wc2_1v(0,0)<1;4,0>                            /// $42
;     mov (M1_NM, 16) reduceSrc_vectorized_binary_5v(0,0)<1> 0x0:f                 /// $43
;     mov (M1_NM, 16) reduceSrc_vectorized_binary_5v(0,0)<1> vectorized_binary(3,0)<1;1,0> /// $44
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_vectorized_binary_25v(0,0)<1> reduceSrc_vectorized_binary_6v(0,0)<2;1,0> /// $45
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_vectorized_binary_26v(0,0)<1> reduceSrc_vectorized_binary_6v(0,1)<2;1,0> /// $46
;     add (M1_NM, 8) reduceSrc_vectorized_binary_5v(0,0)<1> rearrangeSrc_reduceSrc_vectorized_binary_23v(0,0)<1;1,0> rearrangeSrc_reduceSrc_vectorized_binary_24v(0,0)<1;1,0> /// $47
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_vectorized_binary_29v(0,0)<1> reduceSrc_vectorized_binary_6v(0,0)<2;1,0> /// $48
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_vectorized_binary_30v(0,0)<1> reduceSrc_vectorized_binary_6v(0,1)<2;1,0> /// $49
;     add (M1_NM, 4) wc3_0v(0,0)<1> rearrangeSrc_reduceSrc_vectorized_binary_27v(0,0)<1;1,0> rearrangeSrc_reduceSrc_vectorized_binary_28v(0,0)<1;1,0> /// $50
;     mov (M1_NM, 16) wc3_2v(0,0)<1> wc3_1v(0,0)<1;4,0>                            /// $51
;     mov (M1_NM, 16) reduceSrc_vectorized_binary_7v(0,0)<1> 0x0:f                 /// $52
;     mov (M1_NM, 16) reduceSrc_vectorized_binary_7v(0,0)<1> vectorized_binary(4,0)<1;1,0> /// $53
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_vectorized_binary_33v(0,0)<1> reduceSrc_vectorized_binary_8v(0,0)<2;1,0> /// $54
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_vectorized_binary_34v(0,0)<1> reduceSrc_vectorized_binary_8v(0,1)<2;1,0> /// $55
;     add (M1_NM, 8) reduceSrc_vectorized_binary_7v(0,0)<1> rearrangeSrc_reduceSrc_vectorized_binary_31v(0,0)<1;1,0> rearrangeSrc_reduceSrc_vectorized_binary_32v(0,0)<1;1,0> /// $56
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_vectorized_binary_37v(0,0)<1> reduceSrc_vectorized_binary_8v(0,0)<2;1,0> /// $57
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_vectorized_binary_38v(0,0)<1> reduceSrc_vectorized_binary_8v(0,1)<2;1,0> /// $58
;     add (M1_NM, 4) wc4_0v(0,0)<1> rearrangeSrc_reduceSrc_vectorized_binary_35v(0,0)<1;1,0> rearrangeSrc_reduceSrc_vectorized_binary_36v(0,0)<1;1,0> /// $59
;     mov (M1_NM, 16) wc4_2v(0,0)<1> wc4_1v(0,0)<1;4,0>                            /// $60
;     mov (M1_NM, 16) reduceSrc_vectorized_binary_9v(0,0)<1> 0x0:f                 /// $61
;     mov (M1_NM, 16) reduceSrc_vectorized_binary_9v(0,0)<1> vectorized_binary(5,0)<1;1,0> /// $62
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_vectorized_binary_41v(0,0)<1> reduceSrc_vectorized_binary_10v(0,0)<2;1,0> /// $63
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_vectorized_binary_42v(0,0)<1> reduceSrc_vectorized_binary_10v(0,1)<2;1,0> /// $64
;     add (M1_NM, 8) reduceSrc_vectorized_binary_9v(0,0)<1> rearrangeSrc_reduceSrc_vectorized_binary_39v(0,0)<1;1,0> rearrangeSrc_reduceSrc_vectorized_binary_40v(0,0)<1;1,0> /// $65
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_vectorized_binary_45v(0,0)<1> reduceSrc_vectorized_binary_10v(0,0)<2;1,0> /// $66
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_vectorized_binary_46v(0,0)<1> reduceSrc_vectorized_binary_10v(0,1)<2;1,0> /// $67
;     add (M1_NM, 4) wc5_0v(0,0)<1> rearrangeSrc_reduceSrc_vectorized_binary_43v(0,0)<1;1,0> rearrangeSrc_reduceSrc_vectorized_binary_44v(0,0)<1;1,0> /// $68
;     mov (M1_NM, 16) wc5_2v(0,0)<1> wc5_1v(0,0)<1;4,0>                            /// $69
;     mov (M1_NM, 16) reduceSrc_vectorized_binary_11v(0,0)<1> 0x0:f                /// $70
;     mov (M1_NM, 16) reduceSrc_vectorized_binary_11v(0,0)<1> vectorized_binary(6,0)<1;1,0> /// $71
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_vectorized_binary_49v(0,0)<1> reduceSrc_vectorized_binary_12v(0,0)<2;1,0> /// $72
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_vectorized_binary_50v(0,0)<1> reduceSrc_vectorized_binary_12v(0,1)<2;1,0> /// $73
;     add (M1_NM, 8) reduceSrc_vectorized_binary_11v(0,0)<1> rearrangeSrc_reduceSrc_vectorized_binary_47v(0,0)<1;1,0> rearrangeSrc_reduceSrc_vectorized_binary_48v(0,0)<1;1,0> /// $74
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_vectorized_binary_53v(0,0)<1> reduceSrc_vectorized_binary_12v(0,0)<2;1,0> /// $75
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_vectorized_binary_54v(0,0)<1> reduceSrc_vectorized_binary_12v(0,1)<2;1,0> /// $76
;     add (M1_NM, 4) wc6_0v(0,0)<1> rearrangeSrc_reduceSrc_vectorized_binary_51v(0,0)<1;1,0> rearrangeSrc_reduceSrc_vectorized_binary_52v(0,0)<1;1,0> /// $77
;     mov (M1_NM, 16) wc6_2v(0,0)<1> wc6_1v(0,0)<1;4,0>                            /// $78
;     mov (M1_NM, 16) reduceSrc_vectorized_binary_13v(0,0)<1> 0x0:f                /// $79
;     mov (M1_NM, 16) reduceSrc_vectorized_binary_13v(0,0)<1> vectorized_binary(7,0)<1;1,0> /// $80
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_vectorized_binary_57v(0,0)<1> reduceSrc_vectorized_binary_14v(0,0)<2;1,0> /// $81
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_vectorized_binary_58v(0,0)<1> reduceSrc_vectorized_binary_14v(0,1)<2;1,0> /// $82
;     add (M1_NM, 8) reduceSrc_vectorized_binary_13v(0,0)<1> rearrangeSrc_reduceSrc_vectorized_binary_55v(0,0)<1;1,0> rearrangeSrc_reduceSrc_vectorized_binary_56v(0,0)<1;1,0> /// $83
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_vectorized_binary_61v(0,0)<1> reduceSrc_vectorized_binary_14v(0,0)<2;1,0> /// $84
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_vectorized_binary_62v(0,0)<1> reduceSrc_vectorized_binary_14v(0,1)<2;1,0> /// $85
;     add (M1_NM, 4) wc7_0v(0,0)<1> rearrangeSrc_reduceSrc_vectorized_binary_59v(0,0)<1;1,0> rearrangeSrc_reduceSrc_vectorized_binary_60v(0,0)<1;1,0> /// $86
;     mov (M1_NM, 16) wc7_2v(0,0)<1> wc7_1v(0,0)<1;4,0>                            /// $87
;     mov (M1, 16) vector15(0,0)<1> wc0(0,0)<1;1,0>                                /// $88
;     mov (M1, 16) vector15(1,0)<1> wc1(0,0)<1;1,0>                                /// $89
;     mov (M1, 16) vector15(2,0)<1> wc2(0,0)<1;1,0>                                /// $90
;     mov (M1, 16) vector15(3,0)<1> wc3(0,0)<1;1,0>                                /// $91
;     mov (M1, 16) vector15(4,0)<1> wc4(0,0)<1;1,0>                                /// $92
;     mov (M1, 16) vector15(5,0)<1> wc5(0,0)<1;1,0>                                /// $93
;     mov (M1, 16) vector15(6,0)<1> wc6(0,0)<1;1,0>                                /// $94
;     mov (M1, 16) vector15(7,0)<1> wc7(0,0)<1;1,0>                                /// $95
;     add (M1, 16) vectorized_binary23(0,0)<1> vector15(0,0)<1;1,0> vec(0,0)<1;1,0> /// $96
;     add (M1, 16) vectorized_binary23(1,0)<1> vector15(1,0)<1;1,0> vec(1,0)<1;1,0> /// $97
;     add (M1, 16) vectorized_binary23(2,0)<1> vector15(2,0)<1;1,0> vec(2,0)<1;1,0> /// $98
;     add (M1, 16) vectorized_binary23(3,0)<1> vector15(3,0)<1;1,0> vec(3,0)<1;1,0> /// $99
;     add (M1, 16) vectorized_binary23(4,0)<1> vector15(4,0)<1;1,0> vec(4,0)<1;1,0> /// $100
;     add (M1, 16) vectorized_binary23(5,0)<1> vector15(5,0)<1;1,0> vec(5,0)<1;1,0> /// $101
;     add (M1, 16) vectorized_binary23(6,0)<1> vector15(6,0)<1;1,0> vec(6,0)<1;1,0> /// $102
;     add (M1, 16) vectorized_binary23(7,0)<1> vector15(7,0)<1;1,0> vec(7,0)<1;1,0> /// $103
;     shl (M1, 16) V0036(0,0)<1> lane_ext(0,0)<1;1,0> 0x5:ud                       /// $104
;     add (M1, 16) V0037(0,0)<1> out(0,0)<0;1,0> V0036(0,0)<1;1,0>                 /// $105
;     mov (M1, 16) dst_ptr(0,0)<1> V0037(0,0)<1;1,0>                               /// $106
;     lsc_store.ugm (M1, 16)  flat[dst_ptr]:a64  vectorized_binary23:d32x8         /// $107
;     ret (M1, 1)                                                                  /// $108
;
; //Platform: XE2
; //Build option: "-enableUnsafeCP_DF -wideMulMadOpsEn -enableCoalesceScalarMoves -supportLSCImmScale 0 -samplerHeaderWA -enablePreemptionR0Only -noStitchExternFunc -emitCrossThreadOffR0Reloc -abortOnSpill 4 -enableBundleCR 3 -freqBasedSpillCost 8 -freqBasedSpillCostFunc 1 -boundsChecking -nopresched -nodpsendreorder -PVCSendWARWA -dumpcommonisa -isaasmToConsole -printHexFloatInAsm -noverifyCISA -enableHalfLSC -partialInt64 -activeThreadsOnlyBarrier -GRFBumpUpNumber 2 "
;==== end of stub_helper_all_lanes dumps

define spir_kernel void @stub_helper_all_lanes(ptr addrspace(1) %in, ptr addrspace(1) %out) #0 {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %lane.ext = zext i16 %lane to i64
  %src.ptr = getelementptr <8 x float>, ptr addrspace(1) %in, i64 %lane.ext
  %vec = load <8 x float>, ptr addrspace(1) %src.ptr, align 4
  %e0 = extractelement <8 x float> %vec, i64 0
  %e1 = extractelement <8 x float> %vec, i64 1
  %e2 = extractelement <8 x float> %vec, i64 2
  %e3 = extractelement <8 x float> %vec, i64 3
  %e4 = extractelement <8 x float> %vec, i64 4
  %e5 = extractelement <8 x float> %vec, i64 5
  %e6 = extractelement <8 x float> %vec, i64 6
  %e7 = extractelement <8 x float> %vec, i64 7
  %m0 = fmul float %e0, %e0
  %wc0 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m0, i8 9, i32 4, i32 3)
  %m1 = fmul float %e1, %e1
  %wc1 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m1, i8 9, i32 4, i32 3)
  %m2 = fmul float %e2, %e2
  %wc2 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m2, i8 9, i32 4, i32 3)
  %m3 = fmul float %e3, %e3
  %wc3 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m3, i8 9, i32 4, i32 3)
  %m4 = fmul float %e4, %e4
  %wc4 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m4, i8 9, i32 4, i32 3)
  %m5 = fmul float %e5, %e5
  %wc5 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m5, i8 9, i32 4, i32 3)
  %m6 = fmul float %e6, %e6
  %wc6 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m6, i8 9, i32 4, i32 3)
  %m7 = fmul float %e7, %e7
  %wc7 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m7, i8 9, i32 4, i32 3)
  %add0 = fadd float %wc0, %e0
  %add1 = fadd float %wc1, %e1
  %add2 = fadd float %wc2, %e2
  %add3 = fadd float %wc3, %e3
  %add4 = fadd float %wc4, %e4
  %add5 = fadd float %wc5, %e5
  %add6 = fadd float %wc6, %e6
  %add7 = fadd float %wc7, %e7
  %ins0 = insertelement <8 x float> undef, float %add0, i64 0
  %ins1 = insertelement <8 x float> %ins0, float %add1, i64 1
  %ins2 = insertelement <8 x float> %ins1, float %add2, i64 2
  %ins3 = insertelement <8 x float> %ins2, float %add3, i64 3
  %ins4 = insertelement <8 x float> %ins3, float %add4, i64 4
  %ins5 = insertelement <8 x float> %ins4, float %add5, i64 5
  %ins6 = insertelement <8 x float> %ins5, float %add6, i64 6
  %ins7 = insertelement <8 x float> %ins6, float %add7, i64 7
  %dst.ptr = getelementptr <8 x float>, ptr addrspace(1) %out, i64 %lane.ext
  store <8 x float> %ins7, ptr addrspace(1) %dst.ptr, align 4
  ret void
}

; Function Attrs: nounwind readnone
declare i16 @llvm.genx.GenISA.simdLaneId() #1

; Function Attrs: convergent inaccessiblememonly nounwind
declare float @llvm.genx.GenISA.WaveClustered.f32(float, i8, i32, i32) #2

attributes #0 = { convergent nounwind }
attributes #1 = { nounwind readnone }
attributes #2 = { convergent inaccessiblememonly nounwind }

!igc.functions = !{!0, !1, !2, !3, !4, !5}
!0 = !{ptr @supported_v8_c4, !6}
!1 = !{ptr @supported_v8_c8, !6}
!2 = !{ptr @stub_v3_c4, !6}
!3 = !{ptr @stub_v8_c16, !6}
!4 = !{ptr @stub_uniform_src, !6}
!5 = !{ptr @stub_helper_all_lanes, !6}
!6 = !{!7}
!7 = !{!"function_type", i32 0}
!8 = !{!"requiredSubGroupSize", i32 16}
!9 = !{!"FuncMDMap[0]", ptr @supported_v8_c4}
!10 = !{!"FuncMDValue[0]", !8}
!11 = !{!"FuncMDMap[1]", ptr @supported_v8_c8}
!12 = !{!"FuncMDValue[1]", !8}
!13 = !{!"FuncMDMap[2]", ptr @stub_v3_c4}
!14 = !{!"FuncMDValue[2]", !8}
!15 = !{!"FuncMDMap[3]", ptr @stub_v8_c16}
!16 = !{!"FuncMDValue[3]", !8}
!17 = !{!"FuncMDMap[4]", ptr @stub_uniform_src}
!18 = !{!"FuncMDValue[4]", !8}
!19 = !{!"FuncMDMap[5]", ptr @stub_helper_all_lanes}
!20 = !{!"FuncMDValue[5]", !8}
!21 = !{!"FuncMD", !9, !10, !11, !12, !13, !14, !15, !16, !17, !18, !19, !20}
!22 = !{!"ModuleMD", !21}
!IGCMetadata = !{!22}
