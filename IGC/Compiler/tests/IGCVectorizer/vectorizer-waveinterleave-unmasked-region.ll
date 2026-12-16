;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================


; REQUIRES: regkeys
; RUN: igc_opt -S --opaque-pointers --igc-vectorizer --dce --platformbmg --regkey=VectorizerAllowWAVEINTERLEAVE=1 < %s 2>&1 | FileCheck %s

; CHECK-LABEL: define spir_kernel void @unmasked_region(
; CHECK-LABEL: then:
; CHECK-NOT:   WaveInterleave
; CHECK:       call void @llvm.genx.GenISA.UnmaskedRegionBegin()
; CHECK:       WaveInterleave
; CHECK:       call void @llvm.genx.GenISA.UnmaskedRegionEnd()
; CHECK-NOT:   WaveInterleave
; CHECK-LABEL: join:

target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "spir64-unknown-unknown"

;==== unmasked_region: igc_opt --igc-vectorizer --dce --regkey=VectorizerAllowWAVEINTERLEAVE=1
; define spir_kernel void @unmasked_region(ptr addrspace(1) %in, ptr addrspace(1) %out) #0 {
; entry:
;   %lane = call i16 @llvm.genx.GenISA.simdLaneId()
;   %lane.ext = zext i16 %lane to i64
;   %lane32 = zext i16 %lane to i32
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
;   %m0 = fmul float %e0, %e0
;   %m1 = fmul float %e1, %e1
;   %m2 = fmul float %e2, %e2
;   %m3 = fmul float %e3, %e3
;   %m4 = fmul float %e4, %e4
;   %m5 = fmul float %e5, %e5
;   %m6 = fmul float %e6, %e6
;   %m7 = fmul float %e7, %e7
;   %cond = icmp ult i32 %lane32, 5
;   br i1 %cond, label %then, label %join
;
; then:                                             ; preds = %entry
;   call void @llvm.genx.GenISA.UnmaskedRegionBegin()
;   %wi0 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %m0, i8 9, i32 4, i32 0)
;   %wi1 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %m1, i8 9, i32 4, i32 0)
;   %wi2 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %m2, i8 9, i32 4, i32 0)
;   %wi3 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %m3, i8 9, i32 4, i32 0)
;   %wi4 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %m4, i8 9, i32 4, i32 0)
;   %wi5 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %m5, i8 9, i32 4, i32 0)
;   %wi6 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %m6, i8 9, i32 4, i32 0)
;   %wi7 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %m7, i8 9, i32 4, i32 0)
;   call void @llvm.genx.GenISA.UnmaskedRegionEnd()
;   %add0 = fadd float %wi0, %e0
;   %add1 = fadd float %wi1, %e1
;   %add2 = fadd float %wi2, %e2
;   %add3 = fadd float %wi3, %e3
;   %add4 = fadd float %wi4, %e4
;   %add5 = fadd float %wi5, %e5
;   %add6 = fadd float %wi6, %e6
;   %add7 = fadd float %wi7, %e7
;   %ins0 = insertelement <8 x float> undef, float %add0, i64 0
;   %ins1 = insertelement <8 x float> %ins0, float %add1, i64 1
;   %ins2 = insertelement <8 x float> %ins1, float %add2, i64 2
;   %ins3 = insertelement <8 x float> %ins2, float %add3, i64 3
;   %ins4 = insertelement <8 x float> %ins3, float %add4, i64 4
;   %ins5 = insertelement <8 x float> %ins4, float %add5, i64 5
;   %ins6 = insertelement <8 x float> %ins5, float %add6, i64 6
;   %ins7 = insertelement <8 x float> %ins6, float %add7, i64 7
;   br label %join
;
; join:                                             ; preds = %then, %entry
;   %res = phi <8 x float> [ %ins7, %then ], [ %vec, %entry ]
;   %dst.ptr = getelementptr <8 x float>, ptr addrspace(1) %out, i64 %lane.ext
;   store <8 x float> %res, ptr addrspace(1) %dst.ptr, align 4
;   ret void
; }
;
;==== unmasked_region: full vISA (DumpVISAASMToConsole, BMG SIMD16)
; .version 4.2
;
; .kernel "unmasked_region"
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
; .decl lane v_type=G type=w num_elts=16 align=wordx32
; .decl lane_ext v_type=G type=q num_elts=16 align=wordx32
; .decl lane_0v v_type=G type=uw num_elts=16 align=wordx32 alias=<lane, 0>
; .decl lane32 v_type=G type=d num_elts=16 align=wordx32
; .decl src_ptr v_type=G type=uq num_elts=16 align=wordx32
; .decl V0032 v_type=G type=uq num_elts=16 align=wordx32
; .decl V0033 v_type=G type=uq num_elts=16 align=wordx32
; .decl V0034 v_type=G type=uq num_elts=16 align=wordx32
; .decl vec v_type=G type=f num_elts=128 align=wordx32
; .decl e0 v_type=G type=f num_elts=16 align=wordx32
; .decl e1 v_type=G type=f num_elts=16 align=wordx32
; .decl e2 v_type=G type=f num_elts=16 align=wordx32
; .decl e3 v_type=G type=f num_elts=16 align=wordx32
; .decl e4 v_type=G type=f num_elts=16 align=wordx32
; .decl e5 v_type=G type=f num_elts=16 align=wordx32
; .decl e6 v_type=G type=f num_elts=16 align=wordx32
; .decl e7 v_type=G type=f num_elts=16 align=wordx32
; .decl m0 v_type=G type=f num_elts=16 align=wordx32
; .decl m1 v_type=G type=f num_elts=16 align=wordx32
; .decl m2 v_type=G type=f num_elts=16 align=wordx32
; .decl m3 v_type=G type=f num_elts=16 align=wordx32
; .decl m4 v_type=G type=f num_elts=16 align=wordx32
; .decl m5 v_type=G type=f num_elts=16 align=wordx32
; .decl m6 v_type=G type=f num_elts=16 align=wordx32
; .decl m7 v_type=G type=f num_elts=16 align=wordx32
; .decl lane32_0v v_type=G type=ud num_elts=16 align=wordx32 alias=<lane32, 0>
; .decl wi0 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_m0 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceDst_SIMD8 v_type=G type=f num_elts=8 align=dword
; .decl reduceDst_SIMD4 v_type=G type=f num_elts=4 align=dword
; .decl wi1 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_m1 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceDst_SIMD8_0v v_type=G type=f num_elts=8 align=dword
; .decl reduceDst_SIMD4_0v v_type=G type=f num_elts=4 align=dword
; .decl wi2 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_m2 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceDst_SIMD8_1v v_type=G type=f num_elts=8 align=dword
; .decl reduceDst_SIMD4_1v v_type=G type=f num_elts=4 align=dword
; .decl wi3 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_m3 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceDst_SIMD8_2v v_type=G type=f num_elts=8 align=dword
; .decl reduceDst_SIMD4_2v v_type=G type=f num_elts=4 align=dword
; .decl wi4 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_m4 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceDst_SIMD8_3v v_type=G type=f num_elts=8 align=dword
; .decl reduceDst_SIMD4_3v v_type=G type=f num_elts=4 align=dword
; .decl wi5 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_m5 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceDst_SIMD8_4v v_type=G type=f num_elts=8 align=dword
; .decl reduceDst_SIMD4_4v v_type=G type=f num_elts=4 align=dword
; .decl wi6 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_m6 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceDst_SIMD8_5v v_type=G type=f num_elts=8 align=dword
; .decl reduceDst_SIMD4_5v v_type=G type=f num_elts=4 align=dword
; .decl wi7 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_m7 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceDst_SIMD8_6v v_type=G type=f num_elts=8 align=dword
; .decl reduceDst_SIMD4_6v v_type=G type=f num_elts=4 align=dword
; .decl add0 v_type=G type=f num_elts=16 align=wordx32
; .decl add1 v_type=G type=f num_elts=16 align=wordx32
; .decl add2 v_type=G type=f num_elts=16 align=wordx32
; .decl add3_ v_type=G type=f num_elts=16 align=wordx32
; .decl add4 v_type=G type=f num_elts=16 align=wordx32
; .decl add5 v_type=G type=f num_elts=16 align=wordx32
; .decl add6 v_type=G type=f num_elts=16 align=wordx32
; .decl add7 v_type=G type=f num_elts=16 align=wordx32
; .decl dst_ptr v_type=G type=uq num_elts=16 align=wordx32
; .decl V0035 v_type=G type=uq num_elts=16 align=wordx32
; .decl V0036 v_type=G type=uq num_elts=16 align=wordx32
; .decl V0037 v_type=G type=uq num_elts=16 align=wordx32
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
;     mov (M1, 16) lane32(0,0)<1> lane_0v(0,0)<1;1,0>                              /// $4
;     shl (M1, 16) V0033(0,0)<1> lane_ext(0,0)<1;1,0> 0x5:ud                       /// $5
;     add (M1, 16) V0034(0,0)<1> in(0,0)<0;1,0> V0033(0,0)<1;1,0>                  /// $6
;     mov (M1, 16) src_ptr(0,0)<1> V0034(0,0)<1;1,0>                               /// $7
;     lsc_load.ugm (M1, 16)  vec:d32x8  flat[src_ptr]:a64                          /// $8
;     mov (M1, 16) e0(0,0)<1> vec(0,0)<1;1,0>                                      /// $9
;     mov (M1, 16) e1(0,0)<1> vec(1,0)<1;1,0>                                      /// $10
;     mov (M1, 16) e2(0,0)<1> vec(2,0)<1;1,0>                                      /// $11
;     mov (M1, 16) e3(0,0)<1> vec(3,0)<1;1,0>                                      /// $12
;     mov (M1, 16) e4(0,0)<1> vec(4,0)<1;1,0>                                      /// $13
;     mov (M1, 16) e5(0,0)<1> vec(5,0)<1;1,0>                                      /// $14
;     mov (M1, 16) e6(0,0)<1> vec(6,0)<1;1,0>                                      /// $15
;     mov (M1, 16) e7(0,0)<1> vec(7,0)<1;1,0>                                      /// $16
;     mul (M1, 16) m0(0,0)<1> e0(0,0)<1;1,0> e0(0,0)<1;1,0>                        /// $17
;     mul (M1, 16) m1(0,0)<1> e1(0,0)<1;1,0> e1(0,0)<1;1,0>                        /// $18
;     mul (M1, 16) m2(0,0)<1> e2(0,0)<1;1,0> e2(0,0)<1;1,0>                        /// $19
;     mul (M1, 16) m3(0,0)<1> e3(0,0)<1;1,0> e3(0,0)<1;1,0>                        /// $20
;     mul (M1, 16) m4(0,0)<1> e4(0,0)<1;1,0> e4(0,0)<1;1,0>                        /// $21
;     mul (M1, 16) m5(0,0)<1> e5(0,0)<1;1,0> e5(0,0)<1;1,0>                        /// $22
;     mul (M1, 16) m6(0,0)<1> e6(0,0)<1;1,0> e6(0,0)<1;1,0>                        /// $23
;     mul (M1, 16) m7(0,0)<1> e7(0,0)<1;1,0> e7(0,0)<1;1,0>                        /// $24
;     cmp.lt (M1, 16) P1 lane32_0v(0,0)<1;1,0> 0x5:ud                              /// $25
;     (!P1) goto (M1, 16) _unmasked_region_002_join                                /// $26
;
; _unmasked_region_001_then:
;     mov (M1_NM, 16) reduceSrc_m0(0,0)<1> 0x0:f                                   /// $28
;     mov (M1_NM, 16) reduceSrc_m0(0,0)<1> m0(0,0)<1;1,0>                          /// $29
;     add (M1_NM, 8) reduceDst_SIMD8(0,0)<1> reduceSrc_m0(0,0)<1;1,0> reduceSrc_m0(0,8)<1;1,0> /// $30
;     add (M1_NM, 4) reduceDst_SIMD4(0,0)<1> reduceDst_SIMD8(0,0)<1;1,0> reduceDst_SIMD8(0,4)<1;1,0> /// $31
;     mov (M1_NM, 16) wi0(0,0)<1> reduceDst_SIMD4(0,0)<0;4,1>                      /// $32
;     mov (M1_NM, 16) reduceSrc_m1(0,0)<1> 0x0:f                                   /// $33
;     mov (M1_NM, 16) reduceSrc_m1(0,0)<1> m1(0,0)<1;1,0>                          /// $34
;     add (M1_NM, 8) reduceDst_SIMD8_0v(0,0)<1> reduceSrc_m1(0,0)<1;1,0> reduceSrc_m1(0,8)<1;1,0> /// $35
;     add (M1_NM, 4) reduceDst_SIMD4_0v(0,0)<1> reduceDst_SIMD8_0v(0,0)<1;1,0> reduceDst_SIMD8_0v(0,4)<1;1,0> /// $36
;     mov (M1_NM, 16) wi1(0,0)<1> reduceDst_SIMD4_0v(0,0)<0;4,1>                   /// $37
;     mov (M1_NM, 16) reduceSrc_m2(0,0)<1> 0x0:f                                   /// $38
;     mov (M1_NM, 16) reduceSrc_m2(0,0)<1> m2(0,0)<1;1,0>                          /// $39
;     add (M1_NM, 8) reduceDst_SIMD8_1v(0,0)<1> reduceSrc_m2(0,0)<1;1,0> reduceSrc_m2(0,8)<1;1,0> /// $40
;     add (M1_NM, 4) reduceDst_SIMD4_1v(0,0)<1> reduceDst_SIMD8_1v(0,0)<1;1,0> reduceDst_SIMD8_1v(0,4)<1;1,0> /// $41
;     mov (M1_NM, 16) wi2(0,0)<1> reduceDst_SIMD4_1v(0,0)<0;4,1>                   /// $42
;     mov (M1_NM, 16) reduceSrc_m3(0,0)<1> 0x0:f                                   /// $43
;     mov (M1_NM, 16) reduceSrc_m3(0,0)<1> m3(0,0)<1;1,0>                          /// $44
;     add (M1_NM, 8) reduceDst_SIMD8_2v(0,0)<1> reduceSrc_m3(0,0)<1;1,0> reduceSrc_m3(0,8)<1;1,0> /// $45
;     add (M1_NM, 4) reduceDst_SIMD4_2v(0,0)<1> reduceDst_SIMD8_2v(0,0)<1;1,0> reduceDst_SIMD8_2v(0,4)<1;1,0> /// $46
;     mov (M1_NM, 16) wi3(0,0)<1> reduceDst_SIMD4_2v(0,0)<0;4,1>                   /// $47
;     mov (M1_NM, 16) reduceSrc_m4(0,0)<1> 0x0:f                                   /// $48
;     mov (M1_NM, 16) reduceSrc_m4(0,0)<1> m4(0,0)<1;1,0>                          /// $49
;     add (M1_NM, 8) reduceDst_SIMD8_3v(0,0)<1> reduceSrc_m4(0,0)<1;1,0> reduceSrc_m4(0,8)<1;1,0> /// $50
;     add (M1_NM, 4) reduceDst_SIMD4_3v(0,0)<1> reduceDst_SIMD8_3v(0,0)<1;1,0> reduceDst_SIMD8_3v(0,4)<1;1,0> /// $51
;     mov (M1_NM, 16) wi4(0,0)<1> reduceDst_SIMD4_3v(0,0)<0;4,1>                   /// $52
;     mov (M1_NM, 16) reduceSrc_m5(0,0)<1> 0x0:f                                   /// $53
;     mov (M1_NM, 16) reduceSrc_m5(0,0)<1> m5(0,0)<1;1,0>                          /// $54
;     add (M1_NM, 8) reduceDst_SIMD8_4v(0,0)<1> reduceSrc_m5(0,0)<1;1,0> reduceSrc_m5(0,8)<1;1,0> /// $55
;     add (M1_NM, 4) reduceDst_SIMD4_4v(0,0)<1> reduceDst_SIMD8_4v(0,0)<1;1,0> reduceDst_SIMD8_4v(0,4)<1;1,0> /// $56
;     mov (M1_NM, 16) wi5(0,0)<1> reduceDst_SIMD4_4v(0,0)<0;4,1>                   /// $57
;     mov (M1_NM, 16) reduceSrc_m6(0,0)<1> 0x0:f                                   /// $58
;     mov (M1_NM, 16) reduceSrc_m6(0,0)<1> m6(0,0)<1;1,0>                          /// $59
;     add (M1_NM, 8) reduceDst_SIMD8_5v(0,0)<1> reduceSrc_m6(0,0)<1;1,0> reduceSrc_m6(0,8)<1;1,0> /// $60
;     add (M1_NM, 4) reduceDst_SIMD4_5v(0,0)<1> reduceDst_SIMD8_5v(0,0)<1;1,0> reduceDst_SIMD8_5v(0,4)<1;1,0> /// $61
;     mov (M1_NM, 16) wi6(0,0)<1> reduceDst_SIMD4_5v(0,0)<0;4,1>                   /// $62
;     mov (M1_NM, 16) reduceSrc_m7(0,0)<1> 0x0:f                                   /// $63
;     mov (M1_NM, 16) reduceSrc_m7(0,0)<1> m7(0,0)<1;1,0>                          /// $64
;     add (M1_NM, 8) reduceDst_SIMD8_6v(0,0)<1> reduceSrc_m7(0,0)<1;1,0> reduceSrc_m7(0,8)<1;1,0> /// $65
;     add (M1_NM, 4) reduceDst_SIMD4_6v(0,0)<1> reduceDst_SIMD8_6v(0,0)<1;1,0> reduceDst_SIMD8_6v(0,4)<1;1,0> /// $66
;     mov (M1_NM, 16) wi7(0,0)<1> reduceDst_SIMD4_6v(0,0)<0;4,1>                   /// $67
;     add (M1, 16) add0(0,0)<1> wi0(0,0)<1;1,0> e0(0,0)<1;1,0>                     /// $68
;     add (M1, 16) add1(0,0)<1> wi1(0,0)<1;1,0> e1(0,0)<1;1,0>                     /// $69
;     add (M1, 16) add2(0,0)<1> wi2(0,0)<1;1,0> e2(0,0)<1;1,0>                     /// $70
;     add (M1, 16) add3_(0,0)<1> wi3(0,0)<1;1,0> e3(0,0)<1;1,0>                    /// $71
;     add (M1, 16) add4(0,0)<1> wi4(0,0)<1;1,0> e4(0,0)<1;1,0>                     /// $72
;     add (M1, 16) add5(0,0)<1> wi5(0,0)<1;1,0> e5(0,0)<1;1,0>                     /// $73
;     add (M1, 16) add6(0,0)<1> wi6(0,0)<1;1,0> e6(0,0)<1;1,0>                     /// $74
;     add (M1, 16) add7(0,0)<1> wi7(0,0)<1;1,0> e7(0,0)<1;1,0>                     /// $75
;     mov (M1, 16) vec(0,0)<1> add0(0,0)<1;1,0>                                    /// $76
;     mov (M1, 16) vec(1,0)<1> add1(0,0)<1;1,0>                                    /// $77
;     mov (M1, 16) vec(2,0)<1> add2(0,0)<1;1,0>                                    /// $78
;     mov (M1, 16) vec(3,0)<1> add3_(0,0)<1;1,0>                                   /// $79
;     mov (M1, 16) vec(4,0)<1> add4(0,0)<1;1,0>                                    /// $80
;     mov (M1, 16) vec(5,0)<1> add5(0,0)<1;1,0>                                    /// $81
;     mov (M1, 16) vec(6,0)<1> add6(0,0)<1;1,0>                                    /// $82
;     mov (M1, 16) vec(7,0)<1> add7(0,0)<1;1,0>                                    /// $83
;
; _unmasked_region_002_join:
;     shl (M1, 16) V0036(0,0)<1> lane_ext(0,0)<1;1,0> 0x5:ud                       /// $85
;     add (M1, 16) V0037(0,0)<1> out(0,0)<0;1,0> V0036(0,0)<1;1,0>                 /// $86
;     mov (M1, 16) dst_ptr(0,0)<1> V0037(0,0)<1;1,0>                               /// $87
;     lsc_store.ugm (M1, 16)  flat[dst_ptr]:a64  vec:d32x8                         /// $88
;     ret (M1, 1)                                                                  /// $89
;
; //Platform: XE2
; //Build option: "-enableUnsafeCP_DF -wideMulMadOpsEn -enableCoalesceScalarMoves -supportLSCImmScale 0 -samplerHeaderWA -enablePreemptionR0Only -noStitchExternFunc -emitCrossThreadOffR0Reloc -abortOnSpill 4 -enableBundleCR 3 -freqBasedSpillCost 8 -freqBasedSpillCostFunc 1 -boundsChecking -nopresched -nodpsendreorder -PVCSendWARWA -dumpcommonisa -isaasmToConsole -printHexFloatInAsm -noverifyCISA -enableHalfLSC -partialInt64 -activeThreadsOnlyBarrier -GRFBumpUpNumber 2 "
;==== end of unmasked_region dumps

define spir_kernel void @unmasked_region(ptr addrspace(1) %in, ptr addrspace(1) %out) #0 {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %lane.ext = zext i16 %lane to i64
  %lane32 = zext i16 %lane to i32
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
  %m1 = fmul float %e1, %e1
  %m2 = fmul float %e2, %e2
  %m3 = fmul float %e3, %e3
  %m4 = fmul float %e4, %e4
  %m5 = fmul float %e5, %e5
  %m6 = fmul float %e6, %e6
  %m7 = fmul float %e7, %e7
  %cond = icmp ult i32 %lane32, 5
  br i1 %cond, label %then, label %join

then:
  call void @llvm.genx.GenISA.UnmaskedRegionBegin()
  %wi0 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %m0, i8 9, i32 4, i32 0)
  %wi1 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %m1, i8 9, i32 4, i32 0)
  %wi2 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %m2, i8 9, i32 4, i32 0)
  %wi3 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %m3, i8 9, i32 4, i32 0)
  %wi4 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %m4, i8 9, i32 4, i32 0)
  %wi5 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %m5, i8 9, i32 4, i32 0)
  %wi6 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %m6, i8 9, i32 4, i32 0)
  %wi7 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %m7, i8 9, i32 4, i32 0)
  call void @llvm.genx.GenISA.UnmaskedRegionEnd()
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
  br label %join

join:
  %res = phi <8 x float> [ %ins7, %then ], [ %vec, %entry ]
  %dst.ptr = getelementptr <8 x float>, ptr addrspace(1) %out, i64 %lane.ext
  store <8 x float> %res, ptr addrspace(1) %dst.ptr, align 4
  ret void
}

declare i16 @llvm.genx.GenISA.simdLaneId() #1

declare float @llvm.genx.GenISA.WaveInterleave.f32(float, i8, i32, i32) #2

declare void @llvm.genx.GenISA.UnmaskedRegionBegin() #3

declare void @llvm.genx.GenISA.UnmaskedRegionEnd() #3

attributes #0 = { convergent nounwind }
attributes #1 = { nounwind readnone }
attributes #2 = { convergent inaccessiblememonly nounwind }
attributes #3 = { nounwind }
!igc.functions = !{!0}
!0 = !{ptr @unmasked_region, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
!3 = !{!"requiredSubGroupSize", i32 16}
!4 = !{!"FuncMDMap[0]", ptr @unmasked_region}
!5 = !{!"FuncMDValue[0]", !3, !6}
!6 = !{!"resAllocMD", !7}
!7 = !{!"argAllocMDList", !8, !8}
!8 = !{!"argAllocMDListVec[0]", !9, !10, !11}
!9 = !{!"type", i32 0}
!10 = !{!"extensionType", i32 -1}
!11 = !{!"indexType", i32 -1}
!12 = !{!"FuncMD", !4, !5}
!13 = !{!"ModuleMD", !12}
!IGCMetadata = !{!13}
