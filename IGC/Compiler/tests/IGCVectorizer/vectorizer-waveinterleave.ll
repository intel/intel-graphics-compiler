;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; REQUIRES: regkeys
; RUN: igc_opt -S --opaque-pointers --igc-vectorizer --dce --platformbmg --regkey=VectorizerAllowWAVEINTERLEAVE=1 < %s 2>&1 | FileCheck %s
; RUN: igc_opt -S --opaque-pointers --igc-vectorizer --dce --platformbmg --regkey=VectorizerAllowWAVEINTERLEAVE=1 --regkey=VectorizerAllowWAVEINTERLEAVEJoint=0 < %s 2>&1 | FileCheck %s --check-prefix=STUB
; RUN: igc_opt -S --opaque-pointers --igc-vectorizer --dce --platformbmg --regkey=VectorizerAllowWAVEINTERLEAVE=0 < %s 2>&1 | FileCheck %s --check-prefix=OFF

; CHECK-LABEL: define spir_kernel void @supported_v8_s4(
; CHECK:       [[MUL:%.*]] = fmul <8 x float>
; CHECK:       [[WI:%.*]] = call <8 x float> @llvm.genx.GenISA.WaveInterleave.v8f32(<8 x float> [[MUL]], i8 0, i32 4, i32 0)
; CHECK-NOT:   call float @llvm.genx.GenISA.WaveInterleave.f32
; CHECK:       fadd <8 x float> [[WI]],
; CHECK:       ret void

; CHECK-LABEL: define spir_kernel void @stub_v4_s4(
; CHECK:       [[MUL:%.*]] = fmul <4 x float>
; CHECK-NOT:   WaveInterleave.v4f32
; CHECK-COUNT-4: call float @llvm.genx.GenISA.WaveInterleave.f32(float %vector_extract{{[0-9]*}}, i8 0, i32 4, i32 0)
; CHECK:       fadd <4 x float>
; CHECK:       ret void

; CHECK-LABEL: define spir_kernel void @stub_v8_s16(
; CHECK:       [[MUL:%.*]] = fmul <8 x float>
; CHECK-NOT:   WaveInterleave.v8f32
; CHECK-COUNT-8: call float @llvm.genx.GenISA.WaveInterleave.f32(float %vector_extract{{[0-9]*}}, i8 0, i32 16, i32 0)
; CHECK:       fadd <8 x float>
; CHECK:       ret void

; CHECK-LABEL: define spir_kernel void @stub_uniform_src(
; CHECK:       [[MUL:%.*]] = fmul <8 x float>
; CHECK-NOT:   WaveInterleave.v8f32
; CHECK-COUNT-8: call float @llvm.genx.GenISA.WaveInterleave.f32(float %vector_extract{{[0-9]*}}, i8 0, i32 4, i32 0)
; CHECK:       fadd <8 x float>
; CHECK:       ret void

; STUB-NOT:     WaveInterleave.v
; STUB-LABEL:   define spir_kernel void @supported_v8_s4(
; STUB:         fmul <8 x float>
; STUB-COUNT-8: call float @llvm.genx.GenISA.WaveInterleave.f32(float %vector_extract{{[0-9]*}}, i8 0, i32 4, i32 0)
; STUB:         fadd <8 x float>
; STUB-NOT:     WaveInterleave.v

; OFF-NOT:      WaveInterleave.v
; OFF-NOT:      fmul <
; OFF-LABEL:    define spir_kernel void @supported_v8_s4(
; OFF-COUNT-8:  call float @llvm.genx.GenISA.WaveInterleave.f32(float %m{{[0-9]}}, i8 0, i32 4, i32 0)
; OFF-NOT:      WaveInterleave.v
; OFF-NOT:      fmul <

target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "spir64-unknown-unknown"

;==== supported_v8_s4: igc_opt --igc-vectorizer --dce --regkey=VectorizerAllowWAVEINTERLEAVE=1
; define spir_kernel void @supported_v8_s4(ptr addrspace(1) %in, ptr addrspace(1) %out) #0 {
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
;   %vectorized_joint_reduction = call <8 x float> @llvm.genx.GenISA.WaveInterleave.v8f32(<8 x float> %vectorized_binary, i8 0, i32 4, i32 0)
;   %vectorized_binary23 = fadd <8 x float> %vectorized_joint_reduction, %vector7
;   %dst.ptr = getelementptr <8 x float>, ptr addrspace(1) %out, i64 %lane.ext
;   store <8 x float> %vectorized_binary23, ptr addrspace(1) %dst.ptr, align 4
;   ret void
; }
;
;==== supported_v8_s4: full vISA (DumpVISAASMToConsole, BMG SIMD16)
; .version 4.2
;
; .kernel "supported_v8_s4"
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
; .decl interleaveSrc v_type=G type=f num_elts=128 align=wordx32
; .decl V0035 v_type=G type=uw num_elts=1 align=word
; .decl even_temp v_type=G type=f num_elts=32 align=wordx32
; .decl even_temp_0v v_type=G type=ud num_elts=32 align=wordx32 alias=<even_temp, 0>
; .decl interleaveSrc_0v v_type=G type=ud num_elts=128 align=wordx32 alias=<interleaveSrc, 0>
; .decl vectorized_joint_reduction_0v v_type=G type=ud num_elts=128 align=wordx32 alias=<vectorized_joint_reduction, 0>
; .decl vectorized_binary23 v_type=G type=f num_elts=128 align=wordx32
; .decl dst_ptr v_type=G type=uq num_elts=16 align=wordx32
; .decl V0036 v_type=G type=uq num_elts=16 align=wordx32
; .decl V0037 v_type=G type=uq num_elts=16 align=wordx32
; .decl V0038 v_type=G type=uq num_elts=16 align=wordx32
; .decl P1 v_type=P num_elts=16
; .decl P2 v_type=P num_elts=16
; .decl P3 v_type=P num_elts=16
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
;     (P1) sel (M1_NM, 16) interleaveSrc(0,0)<1> vectorized_binary(0,0)<1;1,0> 0x0:f /// $18
;     (P1) sel (M1_NM, 16) interleaveSrc(1,0)<1> vectorized_binary(1,0)<1;1,0> 0x0:f /// $19
;     (P1) sel (M1_NM, 16) interleaveSrc(2,0)<1> vectorized_binary(2,0)<1;1,0> 0x0:f /// $20
;     (P1) sel (M1_NM, 16) interleaveSrc(3,0)<1> vectorized_binary(3,0)<1;1,0> 0x0:f /// $21
;     (P1) sel (M1_NM, 16) interleaveSrc(4,0)<1> vectorized_binary(4,0)<1;1,0> 0x0:f /// $22
;     (P1) sel (M1_NM, 16) interleaveSrc(5,0)<1> vectorized_binary(5,0)<1;1,0> 0x0:f /// $23
;     (P1) sel (M1_NM, 16) interleaveSrc(6,0)<1> vectorized_binary(6,0)<1;1,0> 0x0:f /// $24
;     (P1) sel (M1_NM, 16) interleaveSrc(7,0)<1> vectorized_binary(7,0)<1;1,0> 0x0:f /// $25
;     setp (M1_NM, 16) P2 0xff:ud                                                  /// $26
;     (P2) sel (M1_NM, 16) even_temp_0v(0,0)<1> interleaveSrc_0v(0,8)<1;1,0> interleaveSrc_0v(2,0)<1;1,0> /// $27
;     (P2) sel (M1_NM, 16) even_temp_0v(1,0)<1> interleaveSrc_0v(1,8)<1;1,0> interleaveSrc_0v(3,0)<1;1,0> /// $28
;     (!P2) sel (M1_NM, 16) interleaveSrc_0v(0,0)<1> interleaveSrc_0v(1,8)<1;1,0> interleaveSrc_0v(0,0)<1;1,0> /// $29
;     (!P2) sel (M1_NM, 16) interleaveSrc_0v(1,0)<1> interleaveSrc_0v(2,8)<1;1,0> interleaveSrc_0v(1,0)<1;1,0> /// $30
;     add (M1_NM, 32) interleaveSrc(0,0)<1> interleaveSrc(0,0)<1;1,0> even_temp(0,0)<1;1,0> /// $31
;     (P2) sel (M1_NM, 16) even_temp_0v(0,0)<1> interleaveSrc_0v(4,8)<1;1,0> interleaveSrc_0v(6,0)<1;1,0> /// $32
;     (P2) sel (M1_NM, 16) even_temp_0v(1,0)<1> interleaveSrc_0v(5,8)<1;1,0> interleaveSrc_0v(7,0)<1;1,0> /// $33
;     (!P2) sel (M1_NM, 16) interleaveSrc_0v(4,0)<1> interleaveSrc_0v(5,8)<1;1,0> interleaveSrc_0v(4,0)<1;1,0> /// $34
;     (!P2) sel (M1_NM, 16) interleaveSrc_0v(5,0)<1> interleaveSrc_0v(6,8)<1;1,0> interleaveSrc_0v(5,0)<1;1,0> /// $35
;     add (M1_NM, 32) interleaveSrc(2,0)<1> interleaveSrc(4,0)<1;1,0> even_temp(0,0)<1;1,0> /// $36
;     setp (M1_NM, 16) P3 0xf0f:ud                                                 /// $37
;     (P3) sel (M1_NM, 16) interleaveSrc_0v(4,0)<1> interleaveSrc_0v(0,4)<1;1,0> interleaveSrc_0v(2,0)<1;1,0> /// $38
;     (P3) sel (M1_NM, 16) interleaveSrc_0v(5,0)<1> interleaveSrc_0v(1,4)<1;1,0> interleaveSrc_0v(3,0)<1;1,0> /// $39
;     (!P3) sel (M1_NM, 16) interleaveSrc_0v(0,0)<1> interleaveSrc_0v(1,12)<1;1,0> interleaveSrc_0v(0,0)<1;1,0> /// $40
;     (!P3) sel (M1_NM, 16) interleaveSrc_0v(1,0)<1> interleaveSrc_0v(2,12)<1;1,0> interleaveSrc_0v(1,0)<1;1,0> /// $41
;     add (M1_NM, 32) interleaveSrc(0,0)<1> interleaveSrc(0,0)<1;1,0> interleaveSrc(4,0)<1;1,0> /// $42
;     mov (M1, 16) vectorized_joint_reduction_0v(0,0)<1> interleaveSrc_0v(0,0)<0;4,1> /// $43
;     mov (M1, 16) vectorized_joint_reduction_0v(1,0)<1> interleaveSrc_0v(1,0)<0;4,1> /// $44
;     mov (M1, 16) vectorized_joint_reduction_0v(2,0)<1> interleaveSrc_0v(0,8)<0;4,1> /// $45
;     mov (M1, 16) vectorized_joint_reduction_0v(3,0)<1> interleaveSrc_0v(1,8)<0;4,1> /// $46
;     mov (M1, 16) vectorized_joint_reduction_0v(4,0)<1> interleaveSrc_0v(0,4)<0;4,1> /// $47
;     mov (M1, 16) vectorized_joint_reduction_0v(5,0)<1> interleaveSrc_0v(1,4)<0;4,1> /// $48
;     mov (M1, 16) vectorized_joint_reduction_0v(6,0)<1> interleaveSrc_0v(0,12)<0;4,1> /// $49
;     mov (M1, 16) vectorized_joint_reduction_0v(7,0)<1> interleaveSrc_0v(1,12)<0;4,1> /// $50
;     add (M1, 16) vectorized_binary23(0,0)<1> vectorized_joint_reduction(0,0)<1;1,0> vec(0,0)<1;1,0> /// $51
;     add (M1, 16) vectorized_binary23(1,0)<1> vectorized_joint_reduction(1,0)<1;1,0> vec(1,0)<1;1,0> /// $52
;     add (M1, 16) vectorized_binary23(2,0)<1> vectorized_joint_reduction(2,0)<1;1,0> vec(2,0)<1;1,0> /// $53
;     add (M1, 16) vectorized_binary23(3,0)<1> vectorized_joint_reduction(3,0)<1;1,0> vec(3,0)<1;1,0> /// $54
;     add (M1, 16) vectorized_binary23(4,0)<1> vectorized_joint_reduction(4,0)<1;1,0> vec(4,0)<1;1,0> /// $55
;     add (M1, 16) vectorized_binary23(5,0)<1> vectorized_joint_reduction(5,0)<1;1,0> vec(5,0)<1;1,0> /// $56
;     add (M1, 16) vectorized_binary23(6,0)<1> vectorized_joint_reduction(6,0)<1;1,0> vec(6,0)<1;1,0> /// $57
;     add (M1, 16) vectorized_binary23(7,0)<1> vectorized_joint_reduction(7,0)<1;1,0> vec(7,0)<1;1,0> /// $58
;     shl (M1, 16) V0037(0,0)<1> lane_ext(0,0)<1;1,0> 0x5:ud                       /// $59
;     add (M1, 16) V0038(0,0)<1> out(0,0)<0;1,0> V0037(0,0)<1;1,0>                 /// $60
;     mov (M1, 16) dst_ptr(0,0)<1> V0038(0,0)<1;1,0>                               /// $61
;     lsc_store.ugm (M1, 16)  flat[dst_ptr]:a64  vectorized_binary23:d32x8         /// $62
;     ret (M1, 1)                                                                  /// $63
;
; //Platform: XE2
; //Build option: "-enableUnsafeCP_DF -wideMulMadOpsEn -enableCoalesceScalarMoves -supportLSCImmScale 0 -samplerHeaderWA -enablePreemptionR0Only -noStitchExternFunc -emitCrossThreadOffR0Reloc -abortOnSpill 4 -enableBundleCR 3 -freqBasedSpillCost 8 -freqBasedSpillCostFunc 1 -boundsChecking -nopresched -nodpsendreorder -PVCSendWARWA -dumpcommonisa -isaasmToConsole -printHexFloatInAsm -noverifyCISA -enableHalfLSC -partialInt64 -activeThreadsOnlyBarrier -GRFBumpUpNumber 2 "
;==== end of supported_v8_s4 dumps

define spir_kernel void @supported_v8_s4(ptr addrspace(1) %in, ptr addrspace(1) %out) #0 {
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
  %wi0 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %m0, i8 0, i32 4, i32 0)
  %m1 = fmul float %e1, %e1
  %wi1 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %m1, i8 0, i32 4, i32 0)
  %m2 = fmul float %e2, %e2
  %wi2 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %m2, i8 0, i32 4, i32 0)
  %m3 = fmul float %e3, %e3
  %wi3 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %m3, i8 0, i32 4, i32 0)
  %m4 = fmul float %e4, %e4
  %wi4 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %m4, i8 0, i32 4, i32 0)
  %m5 = fmul float %e5, %e5
  %wi5 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %m5, i8 0, i32 4, i32 0)
  %m6 = fmul float %e6, %e6
  %wi6 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %m6, i8 0, i32 4, i32 0)
  %m7 = fmul float %e7, %e7
  %wi7 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %m7, i8 0, i32 4, i32 0)
  %add0 = fadd float %wi0, %e0
  %add1 = fadd float %wi1, %e1
  %add2 = fadd float %wi2, %e2
  %add3 = fadd float %wi3, %e3
  %add4 = fadd float %wi4, %e4
  %add5 = fadd float %wi5, %e5
  %add6 = fadd float %wi6, %e6
  %add7 = fadd float %wi7, %e7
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

;==== stub_v4_s4: igc_opt --igc-vectorizer --dce --regkey=VectorizerAllowWAVEINTERLEAVE=1
; define spir_kernel void @stub_v4_s4(ptr addrspace(1) %in, ptr addrspace(1) %out) #0 {
; entry:
;   %lane = call i16 @llvm.genx.GenISA.simdLaneId()
;   %lane.ext = zext i16 %lane to i64
;   %src.ptr = getelementptr <4 x float>, ptr addrspace(1) %in, i64 %lane.ext
;   %vec = load <4 x float>, ptr addrspace(1) %src.ptr, align 4
;   %e0 = extractelement <4 x float> %vec, i64 0
;   %e1 = extractelement <4 x float> %vec, i64 1
;   %e2 = extractelement <4 x float> %vec, i64 2
;   %e3 = extractelement <4 x float> %vec, i64 3
;   %vector = insertelement <4 x float> undef, float %e0, i32 0
;   %vector1 = insertelement <4 x float> %vector, float %e1, i32 1
;   %vector2 = insertelement <4 x float> %vector1, float %e2, i32 2
;   %vector3 = insertelement <4 x float> %vector2, float %e3, i32 3
;   %vectorized_binary = fmul <4 x float> %vector3, %vector3
;   %vector_extract = extractelement <4 x float> %vectorized_binary, i32 0
;   %vector_extract4 = extractelement <4 x float> %vectorized_binary, i32 1
;   %vector_extract5 = extractelement <4 x float> %vectorized_binary, i32 2
;   %vector_extract6 = extractelement <4 x float> %vectorized_binary, i32 3
;   %wi0 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %vector_extract, i8 0, i32 4, i32 0)
;   %wi1 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %vector_extract4, i8 0, i32 4, i32 0)
;   %wi2 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %vector_extract5, i8 0, i32 4, i32 0)
;   %wi3 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %vector_extract6, i8 0, i32 4, i32 0)
;   %vector7 = insertelement <4 x float> undef, float %wi0, i32 0
;   %vector8 = insertelement <4 x float> %vector7, float %wi1, i32 1
;   %vector9 = insertelement <4 x float> %vector8, float %wi2, i32 2
;   %vector10 = insertelement <4 x float> %vector9, float %wi3, i32 3
;   %vectorized_binary11 = fadd <4 x float> %vector10, %vector3
;   %dst.ptr = getelementptr <4 x float>, ptr addrspace(1) %out, i64 %lane.ext
;   store <4 x float> %vectorized_binary11, ptr addrspace(1) %dst.ptr, align 4
;   ret void
; }
;
;==== stub_v4_s4: full vISA (DumpVISAASMToConsole, BMG SIMD16)
; .version 4.2
;
; .kernel "stub_v4_s4"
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
; .decl vec v_type=G type=f num_elts=64 align=wordx32
; .decl lane v_type=G type=w num_elts=16 align=wordx32
; .decl lane_ext v_type=G type=q num_elts=16 align=wordx32
; .decl lane_0v v_type=G type=uw num_elts=16 align=wordx32 alias=<lane, 0>
; .decl src_ptr v_type=G type=uq num_elts=16 align=wordx32
; .decl V0032 v_type=G type=uq num_elts=16 align=wordx32
; .decl V0033 v_type=G type=uq num_elts=16 align=wordx32
; .decl V0034 v_type=G type=uq num_elts=16 align=wordx32
; .decl vectorized_binary v_type=G type=f num_elts=64 align=wordx32
; .decl wi0 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_vectorized_binary v_type=G type=f num_elts=16 align=wordx32
; .decl reduceDst_SIMD8 v_type=G type=f num_elts=8 align=dword
; .decl reduceDst_SIMD4 v_type=G type=f num_elts=4 align=dword
; .decl wi1 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_vectorized_binary_0v v_type=G type=f num_elts=16 align=wordx32
; .decl reduceDst_SIMD8_0v v_type=G type=f num_elts=8 align=dword
; .decl reduceDst_SIMD4_0v v_type=G type=f num_elts=4 align=dword
; .decl wi2 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_vectorized_binary_1v v_type=G type=f num_elts=16 align=wordx32
; .decl reduceDst_SIMD8_1v v_type=G type=f num_elts=8 align=dword
; .decl reduceDst_SIMD4_1v v_type=G type=f num_elts=4 align=dword
; .decl wi3 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_vectorized_binary_2v v_type=G type=f num_elts=16 align=wordx32
; .decl reduceDst_SIMD8_2v v_type=G type=f num_elts=8 align=dword
; .decl reduceDst_SIMD4_2v v_type=G type=f num_elts=4 align=dword
; .decl vector7 v_type=G type=f num_elts=64 align=wordx32
; .decl vectorized_binary11 v_type=G type=f num_elts=64 align=wordx32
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
;     lsc_load.ugm (M1, 16)  vec:d32x4  flat[src_ptr]:a64                          /// $7
;     mul (M1, 16) vectorized_binary(0,0)<1> vec(0,0)<1;1,0> vec(0,0)<1;1,0>       /// $8
;     mul (M1, 16) vectorized_binary(1,0)<1> vec(1,0)<1;1,0> vec(1,0)<1;1,0>       /// $9
;     mul (M1, 16) vectorized_binary(2,0)<1> vec(2,0)<1;1,0> vec(2,0)<1;1,0>       /// $10
;     mul (M1, 16) vectorized_binary(3,0)<1> vec(3,0)<1;1,0> vec(3,0)<1;1,0>       /// $11
;     mov (M1_NM, 16) reduceSrc_vectorized_binary(0,0)<1> 0x0:f                    /// $12
;     mov (M1, 16) reduceSrc_vectorized_binary(0,0)<1> vectorized_binary(0,0)<1;1,0> /// $13
;     add (M1_NM, 8) reduceDst_SIMD8(0,0)<1> reduceSrc_vectorized_binary(0,0)<1;1,0> reduceSrc_vectorized_binary(0,8)<1;1,0> /// $14
;     add (M1_NM, 4) reduceDst_SIMD4(0,0)<1> reduceDst_SIMD8(0,0)<1;1,0> reduceDst_SIMD8(0,4)<1;1,0> /// $15
;     mov (M1, 16) wi0(0,0)<1> reduceDst_SIMD4(0,0)<0;4,1>                         /// $16
;     mov (M1_NM, 16) reduceSrc_vectorized_binary_0v(0,0)<1> 0x0:f                 /// $17
;     mov (M1, 16) reduceSrc_vectorized_binary_0v(0,0)<1> vectorized_binary(1,0)<1;1,0> /// $18
;     add (M1_NM, 8) reduceDst_SIMD8_0v(0,0)<1> reduceSrc_vectorized_binary_0v(0,0)<1;1,0> reduceSrc_vectorized_binary_0v(0,8)<1;1,0> /// $19
;     add (M1_NM, 4) reduceDst_SIMD4_0v(0,0)<1> reduceDst_SIMD8_0v(0,0)<1;1,0> reduceDst_SIMD8_0v(0,4)<1;1,0> /// $20
;     mov (M1, 16) wi1(0,0)<1> reduceDst_SIMD4_0v(0,0)<0;4,1>                      /// $21
;     mov (M1_NM, 16) reduceSrc_vectorized_binary_1v(0,0)<1> 0x0:f                 /// $22
;     mov (M1, 16) reduceSrc_vectorized_binary_1v(0,0)<1> vectorized_binary(2,0)<1;1,0> /// $23
;     add (M1_NM, 8) reduceDst_SIMD8_1v(0,0)<1> reduceSrc_vectorized_binary_1v(0,0)<1;1,0> reduceSrc_vectorized_binary_1v(0,8)<1;1,0> /// $24
;     add (M1_NM, 4) reduceDst_SIMD4_1v(0,0)<1> reduceDst_SIMD8_1v(0,0)<1;1,0> reduceDst_SIMD8_1v(0,4)<1;1,0> /// $25
;     mov (M1, 16) wi2(0,0)<1> reduceDst_SIMD4_1v(0,0)<0;4,1>                      /// $26
;     mov (M1_NM, 16) reduceSrc_vectorized_binary_2v(0,0)<1> 0x0:f                 /// $27
;     mov (M1, 16) reduceSrc_vectorized_binary_2v(0,0)<1> vectorized_binary(3,0)<1;1,0> /// $28
;     add (M1_NM, 8) reduceDst_SIMD8_2v(0,0)<1> reduceSrc_vectorized_binary_2v(0,0)<1;1,0> reduceSrc_vectorized_binary_2v(0,8)<1;1,0> /// $29
;     add (M1_NM, 4) reduceDst_SIMD4_2v(0,0)<1> reduceDst_SIMD8_2v(0,0)<1;1,0> reduceDst_SIMD8_2v(0,4)<1;1,0> /// $30
;     mov (M1, 16) wi3(0,0)<1> reduceDst_SIMD4_2v(0,0)<0;4,1>                      /// $31
;     mov (M1, 16) vector7(0,0)<1> wi0(0,0)<1;1,0>                                 /// $32
;     mov (M1, 16) vector7(1,0)<1> wi1(0,0)<1;1,0>                                 /// $33
;     mov (M1, 16) vector7(2,0)<1> wi2(0,0)<1;1,0>                                 /// $34
;     mov (M1, 16) vector7(3,0)<1> wi3(0,0)<1;1,0>                                 /// $35
;     add (M1, 16) vectorized_binary11(0,0)<1> vector7(0,0)<1;1,0> vec(0,0)<1;1,0> /// $36
;     add (M1, 16) vectorized_binary11(1,0)<1> vector7(1,0)<1;1,0> vec(1,0)<1;1,0> /// $37
;     add (M1, 16) vectorized_binary11(2,0)<1> vector7(2,0)<1;1,0> vec(2,0)<1;1,0> /// $38
;     add (M1, 16) vectorized_binary11(3,0)<1> vector7(3,0)<1;1,0> vec(3,0)<1;1,0> /// $39
;     shl (M1, 16) V0036(0,0)<1> lane_ext(0,0)<1;1,0> 0x4:ud                       /// $40
;     add (M1, 16) V0037(0,0)<1> out(0,0)<0;1,0> V0036(0,0)<1;1,0>                 /// $41
;     mov (M1, 16) dst_ptr(0,0)<1> V0037(0,0)<1;1,0>                               /// $42
;     lsc_store.ugm (M1, 16)  flat[dst_ptr]:a64  vectorized_binary11:d32x4         /// $43
;     ret (M1, 1)                                                                  /// $44
;
; //Platform: XE2
; //Build option: "-enableUnsafeCP_DF -wideMulMadOpsEn -enableCoalesceScalarMoves -supportLSCImmScale 0 -samplerHeaderWA -enablePreemptionR0Only -noStitchExternFunc -emitCrossThreadOffR0Reloc -abortOnSpill 4 -enableBundleCR 3 -freqBasedSpillCost 8 -freqBasedSpillCostFunc 1 -boundsChecking -nopresched -nodpsendreorder -PVCSendWARWA -dumpcommonisa -isaasmToConsole -printHexFloatInAsm -noverifyCISA -enableHalfLSC -partialInt64 -activeThreadsOnlyBarrier -GRFBumpUpNumber 2 "
;==== end of stub_v4_s4 dumps

define spir_kernel void @stub_v4_s4(ptr addrspace(1) %in, ptr addrspace(1) %out) #0 {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %lane.ext = zext i16 %lane to i64
  %src.ptr = getelementptr <4 x float>, ptr addrspace(1) %in, i64 %lane.ext
  %vec = load <4 x float>, ptr addrspace(1) %src.ptr, align 4
  %e0 = extractelement <4 x float> %vec, i64 0
  %e1 = extractelement <4 x float> %vec, i64 1
  %e2 = extractelement <4 x float> %vec, i64 2
  %e3 = extractelement <4 x float> %vec, i64 3
  %m0 = fmul float %e0, %e0
  %wi0 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %m0, i8 0, i32 4, i32 0)
  %m1 = fmul float %e1, %e1
  %wi1 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %m1, i8 0, i32 4, i32 0)
  %m2 = fmul float %e2, %e2
  %wi2 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %m2, i8 0, i32 4, i32 0)
  %m3 = fmul float %e3, %e3
  %wi3 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %m3, i8 0, i32 4, i32 0)
  %add0 = fadd float %wi0, %e0
  %add1 = fadd float %wi1, %e1
  %add2 = fadd float %wi2, %e2
  %add3 = fadd float %wi3, %e3
  %ins0 = insertelement <4 x float> undef, float %add0, i64 0
  %ins1 = insertelement <4 x float> %ins0, float %add1, i64 1
  %ins2 = insertelement <4 x float> %ins1, float %add2, i64 2
  %ins3 = insertelement <4 x float> %ins2, float %add3, i64 3
  %dst.ptr = getelementptr <4 x float>, ptr addrspace(1) %out, i64 %lane.ext
  store <4 x float> %ins3, ptr addrspace(1) %dst.ptr, align 4
  ret void
}

;==== stub_v8_s16: igc_opt --igc-vectorizer --dce --regkey=VectorizerAllowWAVEINTERLEAVE=1
; define spir_kernel void @stub_v8_s16(ptr addrspace(1) %in, ptr addrspace(1) %out) #0 {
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
;   %wi0 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %vector_extract, i8 0, i32 16, i32 0)
;   %wi1 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %vector_extract8, i8 0, i32 16, i32 0)
;   %wi2 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %vector_extract9, i8 0, i32 16, i32 0)
;   %wi3 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %vector_extract10, i8 0, i32 16, i32 0)
;   %wi4 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %vector_extract11, i8 0, i32 16, i32 0)
;   %wi5 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %vector_extract12, i8 0, i32 16, i32 0)
;   %wi6 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %vector_extract13, i8 0, i32 16, i32 0)
;   %wi7 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %vector_extract14, i8 0, i32 16, i32 0)
;   %vector15 = insertelement <8 x float> undef, float %wi0, i32 0
;   %vector16 = insertelement <8 x float> %vector15, float %wi1, i32 1
;   %vector17 = insertelement <8 x float> %vector16, float %wi2, i32 2
;   %vector18 = insertelement <8 x float> %vector17, float %wi3, i32 3
;   %vector19 = insertelement <8 x float> %vector18, float %wi4, i32 4
;   %vector20 = insertelement <8 x float> %vector19, float %wi5, i32 5
;   %vector21 = insertelement <8 x float> %vector20, float %wi6, i32 6
;   %vector22 = insertelement <8 x float> %vector21, float %wi7, i32 7
;   %vectorized_binary23 = fadd <8 x float> %vector22, %vector7
;   %dst.ptr = getelementptr <8 x float>, ptr addrspace(1) %out, i64 %lane.ext
;   store <8 x float> %vectorized_binary23, ptr addrspace(1) %dst.ptr, align 4
;   ret void
; }
;
;==== stub_v8_s16: full vISA (DumpVISAASMToConsole, BMG SIMD16)
; .version 4.2
;
; .kernel "stub_v8_s16"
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
; .decl wi0 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_vectorized_binary v_type=G type=f num_elts=16 align=wordx32
; .decl wi1 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_vectorized_binary_0v v_type=G type=f num_elts=16 align=wordx32
; .decl wi2 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_vectorized_binary_1v v_type=G type=f num_elts=16 align=wordx32
; .decl wi3 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_vectorized_binary_2v v_type=G type=f num_elts=16 align=wordx32
; .decl wi4 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_vectorized_binary_3v v_type=G type=f num_elts=16 align=wordx32
; .decl wi5 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_vectorized_binary_4v v_type=G type=f num_elts=16 align=wordx32
; .decl wi6 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_vectorized_binary_5v v_type=G type=f num_elts=16 align=wordx32
; .decl wi7 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_vectorized_binary_6v v_type=G type=f num_elts=16 align=wordx32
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
;     mov (M1, 16) wi0(0,0)<1> reduceSrc_vectorized_binary(0,0)<0;16,1>            /// $18
;     mov (M1_NM, 16) reduceSrc_vectorized_binary_0v(0,0)<1> 0x0:f                 /// $19
;     mov (M1, 16) reduceSrc_vectorized_binary_0v(0,0)<1> vectorized_binary(1,0)<1;1,0> /// $20
;     mov (M1, 16) wi1(0,0)<1> reduceSrc_vectorized_binary_0v(0,0)<0;16,1>         /// $21
;     mov (M1_NM, 16) reduceSrc_vectorized_binary_1v(0,0)<1> 0x0:f                 /// $22
;     mov (M1, 16) reduceSrc_vectorized_binary_1v(0,0)<1> vectorized_binary(2,0)<1;1,0> /// $23
;     mov (M1, 16) wi2(0,0)<1> reduceSrc_vectorized_binary_1v(0,0)<0;16,1>         /// $24
;     mov (M1_NM, 16) reduceSrc_vectorized_binary_2v(0,0)<1> 0x0:f                 /// $25
;     mov (M1, 16) reduceSrc_vectorized_binary_2v(0,0)<1> vectorized_binary(3,0)<1;1,0> /// $26
;     mov (M1, 16) wi3(0,0)<1> reduceSrc_vectorized_binary_2v(0,0)<0;16,1>         /// $27
;     mov (M1_NM, 16) reduceSrc_vectorized_binary_3v(0,0)<1> 0x0:f                 /// $28
;     mov (M1, 16) reduceSrc_vectorized_binary_3v(0,0)<1> vectorized_binary(4,0)<1;1,0> /// $29
;     mov (M1, 16) wi4(0,0)<1> reduceSrc_vectorized_binary_3v(0,0)<0;16,1>         /// $30
;     mov (M1_NM, 16) reduceSrc_vectorized_binary_4v(0,0)<1> 0x0:f                 /// $31
;     mov (M1, 16) reduceSrc_vectorized_binary_4v(0,0)<1> vectorized_binary(5,0)<1;1,0> /// $32
;     mov (M1, 16) wi5(0,0)<1> reduceSrc_vectorized_binary_4v(0,0)<0;16,1>         /// $33
;     mov (M1_NM, 16) reduceSrc_vectorized_binary_5v(0,0)<1> 0x0:f                 /// $34
;     mov (M1, 16) reduceSrc_vectorized_binary_5v(0,0)<1> vectorized_binary(6,0)<1;1,0> /// $35
;     mov (M1, 16) wi6(0,0)<1> reduceSrc_vectorized_binary_5v(0,0)<0;16,1>         /// $36
;     mov (M1_NM, 16) reduceSrc_vectorized_binary_6v(0,0)<1> 0x0:f                 /// $37
;     mov (M1, 16) reduceSrc_vectorized_binary_6v(0,0)<1> vectorized_binary(7,0)<1;1,0> /// $38
;     mov (M1, 16) wi7(0,0)<1> reduceSrc_vectorized_binary_6v(0,0)<0;16,1>         /// $39
;     mov (M1, 16) vector15(0,0)<1> wi0(0,0)<1;1,0>                                /// $40
;     mov (M1, 16) vector15(1,0)<1> wi1(0,0)<1;1,0>                                /// $41
;     mov (M1, 16) vector15(2,0)<1> wi2(0,0)<1;1,0>                                /// $42
;     mov (M1, 16) vector15(3,0)<1> wi3(0,0)<1;1,0>                                /// $43
;     mov (M1, 16) vector15(4,0)<1> wi4(0,0)<1;1,0>                                /// $44
;     mov (M1, 16) vector15(5,0)<1> wi5(0,0)<1;1,0>                                /// $45
;     mov (M1, 16) vector15(6,0)<1> wi6(0,0)<1;1,0>                                /// $46
;     mov (M1, 16) vector15(7,0)<1> wi7(0,0)<1;1,0>                                /// $47
;     add (M1, 16) vectorized_binary23(0,0)<1> vector15(0,0)<1;1,0> vec(0,0)<1;1,0> /// $48
;     add (M1, 16) vectorized_binary23(1,0)<1> vector15(1,0)<1;1,0> vec(1,0)<1;1,0> /// $49
;     add (M1, 16) vectorized_binary23(2,0)<1> vector15(2,0)<1;1,0> vec(2,0)<1;1,0> /// $50
;     add (M1, 16) vectorized_binary23(3,0)<1> vector15(3,0)<1;1,0> vec(3,0)<1;1,0> /// $51
;     add (M1, 16) vectorized_binary23(4,0)<1> vector15(4,0)<1;1,0> vec(4,0)<1;1,0> /// $52
;     add (M1, 16) vectorized_binary23(5,0)<1> vector15(5,0)<1;1,0> vec(5,0)<1;1,0> /// $53
;     add (M1, 16) vectorized_binary23(6,0)<1> vector15(6,0)<1;1,0> vec(6,0)<1;1,0> /// $54
;     add (M1, 16) vectorized_binary23(7,0)<1> vector15(7,0)<1;1,0> vec(7,0)<1;1,0> /// $55
;     shl (M1, 16) V0036(0,0)<1> lane_ext(0,0)<1;1,0> 0x5:ud                       /// $56
;     add (M1, 16) V0037(0,0)<1> out(0,0)<0;1,0> V0036(0,0)<1;1,0>                 /// $57
;     mov (M1, 16) dst_ptr(0,0)<1> V0037(0,0)<1;1,0>                               /// $58
;     lsc_store.ugm (M1, 16)  flat[dst_ptr]:a64  vectorized_binary23:d32x8         /// $59
;     ret (M1, 1)                                                                  /// $60
;
; //Platform: XE2
; //Build option: "-enableUnsafeCP_DF -wideMulMadOpsEn -enableCoalesceScalarMoves -supportLSCImmScale 0 -samplerHeaderWA -enablePreemptionR0Only -noStitchExternFunc -emitCrossThreadOffR0Reloc -abortOnSpill 4 -enableBundleCR 3 -freqBasedSpillCost 8 -freqBasedSpillCostFunc 1 -boundsChecking -nopresched -nodpsendreorder -PVCSendWARWA -dumpcommonisa -isaasmToConsole -printHexFloatInAsm -noverifyCISA -enableHalfLSC -partialInt64 -activeThreadsOnlyBarrier -GRFBumpUpNumber 2 "
;==== end of stub_v8_s16 dumps

define spir_kernel void @stub_v8_s16(ptr addrspace(1) %in, ptr addrspace(1) %out) #0 {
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
  %wi0 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %m0, i8 0, i32 16, i32 0)
  %m1 = fmul float %e1, %e1
  %wi1 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %m1, i8 0, i32 16, i32 0)
  %m2 = fmul float %e2, %e2
  %wi2 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %m2, i8 0, i32 16, i32 0)
  %m3 = fmul float %e3, %e3
  %wi3 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %m3, i8 0, i32 16, i32 0)
  %m4 = fmul float %e4, %e4
  %wi4 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %m4, i8 0, i32 16, i32 0)
  %m5 = fmul float %e5, %e5
  %wi5 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %m5, i8 0, i32 16, i32 0)
  %m6 = fmul float %e6, %e6
  %wi6 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %m6, i8 0, i32 16, i32 0)
  %m7 = fmul float %e7, %e7
  %wi7 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %m7, i8 0, i32 16, i32 0)
  %add0 = fadd float %wi0, %e0
  %add1 = fadd float %wi1, %e1
  %add2 = fadd float %wi2, %e2
  %add3 = fadd float %wi3, %e3
  %add4 = fadd float %wi4, %e4
  %add5 = fadd float %wi5, %e5
  %add6 = fadd float %wi6, %e6
  %add7 = fadd float %wi7, %e7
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

;==== stub_uniform_src: igc_opt --igc-vectorizer --dce --regkey=VectorizerAllowWAVEINTERLEAVE=1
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
;   %wi0 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %vector_extract, i8 0, i32 4, i32 0)
;   %wi1 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %vector_extract8, i8 0, i32 4, i32 0)
;   %wi2 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %vector_extract9, i8 0, i32 4, i32 0)
;   %wi3 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %vector_extract10, i8 0, i32 4, i32 0)
;   %wi4 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %vector_extract11, i8 0, i32 4, i32 0)
;   %wi5 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %vector_extract12, i8 0, i32 4, i32 0)
;   %wi6 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %vector_extract13, i8 0, i32 4, i32 0)
;   %wi7 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %vector_extract14, i8 0, i32 4, i32 0)
;   %vector15 = insertelement <8 x float> undef, float %wi0, i32 0
;   %vector16 = insertelement <8 x float> %vector15, float %wi1, i32 1
;   %vector17 = insertelement <8 x float> %vector16, float %wi2, i32 2
;   %vector18 = insertelement <8 x float> %vector17, float %wi3, i32 3
;   %vector19 = insertelement <8 x float> %vector18, float %wi4, i32 4
;   %vector20 = insertelement <8 x float> %vector19, float %wi5, i32 5
;   %vector21 = insertelement <8 x float> %vector20, float %wi6, i32 6
;   %vector22 = insertelement <8 x float> %vector21, float %wi7, i32 7
;   %vectorized_binary23 = fadd <8 x float> %vector22, %vector7
;   store <8 x float> %vectorized_binary23, ptr addrspace(1) %out, align 4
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
; .decl wi0 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_vectorized_binary v_type=G type=f num_elts=16 align=wordx32
; .decl reduceDst_SIMD8 v_type=G type=f num_elts=8 align=dword
; .decl reduceDst_SIMD4 v_type=G type=f num_elts=4 align=dword
; .decl wi1 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_vectorized_binary_0v v_type=G type=f num_elts=16 align=wordx32
; .decl reduceDst_SIMD8_0v v_type=G type=f num_elts=8 align=dword
; .decl reduceDst_SIMD4_0v v_type=G type=f num_elts=4 align=dword
; .decl wi2 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_vectorized_binary_1v v_type=G type=f num_elts=16 align=wordx32
; .decl reduceDst_SIMD8_1v v_type=G type=f num_elts=8 align=dword
; .decl reduceDst_SIMD4_1v v_type=G type=f num_elts=4 align=dword
; .decl wi3 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_vectorized_binary_2v v_type=G type=f num_elts=16 align=wordx32
; .decl reduceDst_SIMD8_2v v_type=G type=f num_elts=8 align=dword
; .decl reduceDst_SIMD4_2v v_type=G type=f num_elts=4 align=dword
; .decl wi4 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_vectorized_binary_3v v_type=G type=f num_elts=16 align=wordx32
; .decl reduceDst_SIMD8_3v v_type=G type=f num_elts=8 align=dword
; .decl reduceDst_SIMD4_3v v_type=G type=f num_elts=4 align=dword
; .decl wi5 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_vectorized_binary_4v v_type=G type=f num_elts=16 align=wordx32
; .decl reduceDst_SIMD8_4v v_type=G type=f num_elts=8 align=dword
; .decl reduceDst_SIMD4_4v v_type=G type=f num_elts=4 align=dword
; .decl wi6 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_vectorized_binary_5v v_type=G type=f num_elts=16 align=wordx32
; .decl reduceDst_SIMD8_5v v_type=G type=f num_elts=8 align=dword
; .decl reduceDst_SIMD4_5v v_type=G type=f num_elts=4 align=dword
; .decl wi7 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_vectorized_binary_6v v_type=G type=f num_elts=16 align=wordx32
; .decl reduceDst_SIMD8_6v v_type=G type=f num_elts=8 align=dword
; .decl reduceDst_SIMD4_6v v_type=G type=f num_elts=4 align=dword
; .decl vector15 v_type=G type=f num_elts=128 align=wordx32
; .decl vectorized_binary23 v_type=G type=f num_elts=128 align=wordx32
; .decl out_0v v_type=G type=uq num_elts=1 align=wordx32
; .decl outBroadcast v_type=G type=uq num_elts=16 align=wordx32
; .decl outBroadcast_0v v_type=G type=ud num_elts=32 align=wordx32 alias=<outBroadcast, 0>
; .decl out_1v v_type=G type=ud num_elts=2 align=wordx32 alias=<out_0v, 0>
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
;     add (M1_NM, 8) reduceDst_SIMD8(0,0)<1> reduceSrc_vectorized_binary(0,0)<1;1,0> reduceSrc_vectorized_binary(0,8)<1;1,0> /// $6
;     add (M1_NM, 4) reduceDst_SIMD4(0,0)<1> reduceDst_SIMD8(0,0)<1;1,0> reduceDst_SIMD8(0,4)<1;1,0> /// $7
;     mov (M1, 16) wi0(0,0)<1> reduceDst_SIMD4(0,0)<0;4,1>                         /// $8
;     mov (M1_NM, 16) reduceSrc_vectorized_binary_0v(0,0)<1> 0x0:f                 /// $9
;     mov (M1, 16) reduceSrc_vectorized_binary_0v(0,0)<1> vectorized_binary(0,1)<0;1,0> /// $10
;     add (M1_NM, 8) reduceDst_SIMD8_0v(0,0)<1> reduceSrc_vectorized_binary_0v(0,0)<1;1,0> reduceSrc_vectorized_binary_0v(0,8)<1;1,0> /// $11
;     add (M1_NM, 4) reduceDst_SIMD4_0v(0,0)<1> reduceDst_SIMD8_0v(0,0)<1;1,0> reduceDst_SIMD8_0v(0,4)<1;1,0> /// $12
;     mov (M1, 16) wi1(0,0)<1> reduceDst_SIMD4_0v(0,0)<0;4,1>                      /// $13
;     mov (M1_NM, 16) reduceSrc_vectorized_binary_1v(0,0)<1> 0x0:f                 /// $14
;     mov (M1, 16) reduceSrc_vectorized_binary_1v(0,0)<1> vectorized_binary(0,2)<0;1,0> /// $15
;     add (M1_NM, 8) reduceDst_SIMD8_1v(0,0)<1> reduceSrc_vectorized_binary_1v(0,0)<1;1,0> reduceSrc_vectorized_binary_1v(0,8)<1;1,0> /// $16
;     add (M1_NM, 4) reduceDst_SIMD4_1v(0,0)<1> reduceDst_SIMD8_1v(0,0)<1;1,0> reduceDst_SIMD8_1v(0,4)<1;1,0> /// $17
;     mov (M1, 16) wi2(0,0)<1> reduceDst_SIMD4_1v(0,0)<0;4,1>                      /// $18
;     mov (M1_NM, 16) reduceSrc_vectorized_binary_2v(0,0)<1> 0x0:f                 /// $19
;     mov (M1, 16) reduceSrc_vectorized_binary_2v(0,0)<1> vectorized_binary(0,3)<0;1,0> /// $20
;     add (M1_NM, 8) reduceDst_SIMD8_2v(0,0)<1> reduceSrc_vectorized_binary_2v(0,0)<1;1,0> reduceSrc_vectorized_binary_2v(0,8)<1;1,0> /// $21
;     add (M1_NM, 4) reduceDst_SIMD4_2v(0,0)<1> reduceDst_SIMD8_2v(0,0)<1;1,0> reduceDst_SIMD8_2v(0,4)<1;1,0> /// $22
;     mov (M1, 16) wi3(0,0)<1> reduceDst_SIMD4_2v(0,0)<0;4,1>                      /// $23
;     mov (M1_NM, 16) reduceSrc_vectorized_binary_3v(0,0)<1> 0x0:f                 /// $24
;     mov (M1, 16) reduceSrc_vectorized_binary_3v(0,0)<1> vectorized_binary(0,4)<0;1,0> /// $25
;     add (M1_NM, 8) reduceDst_SIMD8_3v(0,0)<1> reduceSrc_vectorized_binary_3v(0,0)<1;1,0> reduceSrc_vectorized_binary_3v(0,8)<1;1,0> /// $26
;     add (M1_NM, 4) reduceDst_SIMD4_3v(0,0)<1> reduceDst_SIMD8_3v(0,0)<1;1,0> reduceDst_SIMD8_3v(0,4)<1;1,0> /// $27
;     mov (M1, 16) wi4(0,0)<1> reduceDst_SIMD4_3v(0,0)<0;4,1>                      /// $28
;     mov (M1_NM, 16) reduceSrc_vectorized_binary_4v(0,0)<1> 0x0:f                 /// $29
;     mov (M1, 16) reduceSrc_vectorized_binary_4v(0,0)<1> vectorized_binary(0,5)<0;1,0> /// $30
;     add (M1_NM, 8) reduceDst_SIMD8_4v(0,0)<1> reduceSrc_vectorized_binary_4v(0,0)<1;1,0> reduceSrc_vectorized_binary_4v(0,8)<1;1,0> /// $31
;     add (M1_NM, 4) reduceDst_SIMD4_4v(0,0)<1> reduceDst_SIMD8_4v(0,0)<1;1,0> reduceDst_SIMD8_4v(0,4)<1;1,0> /// $32
;     mov (M1, 16) wi5(0,0)<1> reduceDst_SIMD4_4v(0,0)<0;4,1>                      /// $33
;     mov (M1_NM, 16) reduceSrc_vectorized_binary_5v(0,0)<1> 0x0:f                 /// $34
;     mov (M1, 16) reduceSrc_vectorized_binary_5v(0,0)<1> vectorized_binary(0,6)<0;1,0> /// $35
;     add (M1_NM, 8) reduceDst_SIMD8_5v(0,0)<1> reduceSrc_vectorized_binary_5v(0,0)<1;1,0> reduceSrc_vectorized_binary_5v(0,8)<1;1,0> /// $36
;     add (M1_NM, 4) reduceDst_SIMD4_5v(0,0)<1> reduceDst_SIMD8_5v(0,0)<1;1,0> reduceDst_SIMD8_5v(0,4)<1;1,0> /// $37
;     mov (M1, 16) wi6(0,0)<1> reduceDst_SIMD4_5v(0,0)<0;4,1>                      /// $38
;     mov (M1_NM, 16) reduceSrc_vectorized_binary_6v(0,0)<1> 0x0:f                 /// $39
;     mov (M1, 16) reduceSrc_vectorized_binary_6v(0,0)<1> vectorized_binary(0,7)<0;1,0> /// $40
;     add (M1_NM, 8) reduceDst_SIMD8_6v(0,0)<1> reduceSrc_vectorized_binary_6v(0,0)<1;1,0> reduceSrc_vectorized_binary_6v(0,8)<1;1,0> /// $41
;     add (M1_NM, 4) reduceDst_SIMD4_6v(0,0)<1> reduceDst_SIMD8_6v(0,0)<1;1,0> reduceDst_SIMD8_6v(0,4)<1;1,0> /// $42
;     mov (M1, 16) wi7(0,0)<1> reduceDst_SIMD4_6v(0,0)<0;4,1>                      /// $43
;     mov (M1, 16) vector15(0,0)<1> wi0(0,0)<1;1,0>                                /// $44
;     mov (M1, 16) vector15(1,0)<1> wi1(0,0)<1;1,0>                                /// $45
;     mov (M1, 16) vector15(2,0)<1> wi2(0,0)<1;1,0>                                /// $46
;     mov (M1, 16) vector15(3,0)<1> wi3(0,0)<1;1,0>                                /// $47
;     mov (M1, 16) vector15(4,0)<1> wi4(0,0)<1;1,0>                                /// $48
;     mov (M1, 16) vector15(5,0)<1> wi5(0,0)<1;1,0>                                /// $49
;     mov (M1, 16) vector15(6,0)<1> wi6(0,0)<1;1,0>                                /// $50
;     mov (M1, 16) vector15(7,0)<1> wi7(0,0)<1;1,0>                                /// $51
;     add (M1, 16) vectorized_binary23(0,0)<1> vector15(0,0)<1;1,0> vec(0,0)<0;1,0> /// $52
;     add (M1, 16) vectorized_binary23(1,0)<1> vector15(1,0)<1;1,0> vec(0,1)<0;1,0> /// $53
;     add (M1, 16) vectorized_binary23(2,0)<1> vector15(2,0)<1;1,0> vec(0,2)<0;1,0> /// $54
;     add (M1, 16) vectorized_binary23(3,0)<1> vector15(3,0)<1;1,0> vec(0,3)<0;1,0> /// $55
;     add (M1, 16) vectorized_binary23(4,0)<1> vector15(4,0)<1;1,0> vec(0,4)<0;1,0> /// $56
;     add (M1, 16) vectorized_binary23(5,0)<1> vector15(5,0)<1;1,0> vec(0,5)<0;1,0> /// $57
;     add (M1, 16) vectorized_binary23(6,0)<1> vector15(6,0)<1;1,0> vec(0,6)<0;1,0> /// $58
;     add (M1, 16) vectorized_binary23(7,0)<1> vector15(7,0)<1;1,0> vec(0,7)<0;1,0> /// $59
;     mov (M1_NM, 1) out_0v(0,0)<1> out(0,0)<0;1,0>                                /// $60
;     mov (M1, 16) outBroadcast_0v(0,0)<2> out_1v(0,0)<0;1,0>                      /// $61
;     mov (M1, 16) outBroadcast_0v(0,1)<2> out_1v(0,1)<0;1,0>                      /// $62
;     lsc_store.ugm (M1, 16)  flat[outBroadcast]:a64  vectorized_binary23:d32x8    /// $63
;     ret (M1, 1)                                                                  /// $64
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
  %wi0 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %m0, i8 0, i32 4, i32 0)
  %m1 = fmul float %e1, %e1
  %wi1 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %m1, i8 0, i32 4, i32 0)
  %m2 = fmul float %e2, %e2
  %wi2 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %m2, i8 0, i32 4, i32 0)
  %m3 = fmul float %e3, %e3
  %wi3 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %m3, i8 0, i32 4, i32 0)
  %m4 = fmul float %e4, %e4
  %wi4 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %m4, i8 0, i32 4, i32 0)
  %m5 = fmul float %e5, %e5
  %wi5 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %m5, i8 0, i32 4, i32 0)
  %m6 = fmul float %e6, %e6
  %wi6 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %m6, i8 0, i32 4, i32 0)
  %m7 = fmul float %e7, %e7
  %wi7 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %m7, i8 0, i32 4, i32 0)
  %add0 = fadd float %wi0, %e0
  %add1 = fadd float %wi1, %e1
  %add2 = fadd float %wi2, %e2
  %add3 = fadd float %wi3, %e3
  %add4 = fadd float %wi4, %e4
  %add5 = fadd float %wi5, %e5
  %add6 = fadd float %wi6, %e6
  %add7 = fadd float %wi7, %e7
  %ins0 = insertelement <8 x float> undef, float %add0, i64 0
  %ins1 = insertelement <8 x float> %ins0, float %add1, i64 1
  %ins2 = insertelement <8 x float> %ins1, float %add2, i64 2
  %ins3 = insertelement <8 x float> %ins2, float %add3, i64 3
  %ins4 = insertelement <8 x float> %ins3, float %add4, i64 4
  %ins5 = insertelement <8 x float> %ins4, float %add5, i64 5
  %ins6 = insertelement <8 x float> %ins5, float %add6, i64 6
  %ins7 = insertelement <8 x float> %ins6, float %add7, i64 7
  store <8 x float> %ins7, ptr addrspace(1) %out, align 4
  ret void
}

declare i16 @llvm.genx.GenISA.simdLaneId() #1

declare float @llvm.genx.GenISA.WaveInterleave.f32(float, i8, i32, i32) #2

attributes #0 = { convergent nounwind }
attributes #1 = { nounwind readnone }
attributes #2 = { convergent inaccessiblememonly nounwind }

!igc.functions = !{!0, !1, !2, !3}
!0 = !{ptr @supported_v8_s4, !4}
!1 = !{ptr @stub_v4_s4, !4}
!2 = !{ptr @stub_v8_s16, !4}
!3 = !{ptr @stub_uniform_src, !4}
!4 = !{!5}
!5 = !{!"function_type", i32 0}
!6 = !{!"requiredSubGroupSize", i32 16}
!7 = !{!"FuncMDMap[0]", ptr @supported_v8_s4}
!8 = !{!"FuncMDValue[0]", !6}
!9 = !{!"FuncMDMap[1]", ptr @stub_v4_s4}
!10 = !{!"FuncMDValue[1]", !6}
!11 = !{!"FuncMDMap[2]", ptr @stub_v8_s16}
!12 = !{!"FuncMDValue[2]", !6}
!13 = !{!"FuncMDMap[3]", ptr @stub_uniform_src}
!14 = !{!"FuncMDValue[3]", !6}
!15 = !{!"FuncMD", !7, !8, !9, !10, !11, !12, !13, !14}
!16 = !{!"ModuleMD", !15}
!IGCMetadata = !{!16}
