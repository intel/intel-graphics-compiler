;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================


; REQUIRES: regkeys
; RUN: igc_opt -S --opaque-pointers --igc-vectorizer --dce --platformbmg --regkey=VectorizerAllowWAVECLUSTERED=1 < %s 2>&1 | FileCheck %s

; CHECK-LABEL: define spir_kernel void @unmasked_region(
; CHECK-LABEL: then:
; CHECK-NOT:   WaveClustered
; CHECK:       call void @llvm.genx.GenISA.UnmaskedRegionBegin()
; CHECK:       WaveClustered
; CHECK:       call void @llvm.genx.GenISA.UnmaskedRegionEnd()
; CHECK-NOT:   WaveClustered
; CHECK-LABEL: join:

target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "spir64-unknown-unknown"

;==== unmasked_region: igc_opt igc_opt --igc-vectorizer --dce --regkey=VectorizerAllowWAVECLUSTERED=1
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
;   %wc0 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m0, i8 9, i32 4, i32 0)
;   %wc1 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m1, i8 9, i32 4, i32 0)
;   %wc2 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m2, i8 9, i32 4, i32 0)
;   %wc3 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m3, i8 9, i32 4, i32 0)
;   %wc4 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m4, i8 9, i32 4, i32 0)
;   %wc5 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m5, i8 9, i32 4, i32 0)
;   %wc6 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m6, i8 9, i32 4, i32 0)
;   %wc7 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m7, i8 9, i32 4, i32 0)
;   call void @llvm.genx.GenISA.UnmaskedRegionEnd()
;   %add0 = fadd float %wc0, %e0
;   %add1 = fadd float %wc1, %e1
;   %add2 = fadd float %wc2, %e2
;   %add3 = fadd float %wc3, %e3
;   %add4 = fadd float %wc4, %e4
;   %add5 = fadd float %wc5, %e5
;   %add6 = fadd float %wc6, %e6
;   %add7 = fadd float %wc7, %e7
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
; .decl wc0 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_m0 v_type=G type=f num_elts=16 align=wordx32
; .decl rearrangeSrc_reduceSrc_m0 v_type=G type=f num_elts=8 align=dword
; .decl rearrangeSrc_reduceSrc_m0_0v v_type=G type=f num_elts=8 align=dword
; .decl reduceSrc_m0_0v v_type=G type=ud num_elts=16 align=wordx32 alias=<reduceSrc_m0, 0>
; .decl rearrangeSrc_reduceSrc_m0_1v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_m0, 0>
; .decl rearrangeSrc_reduceSrc_m0_2v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_m0_0v, 0>
; .decl rearrangeSrc_reduceSrc_m0_3v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_m0_4v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_m0_5v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_m0_3v, 0>
; .decl rearrangeSrc_reduceSrc_m0_6v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_m0_4v, 0>
; .decl wc0_0v v_type=G type=f num_elts=16 align=wordx32
; .decl wc0_1v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc0_0v, 0>
; .decl wc0_2v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc0, 0>
; .decl wc1 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_m1 v_type=G type=f num_elts=16 align=wordx32
; .decl rearrangeSrc_reduceSrc_m1 v_type=G type=f num_elts=8 align=dword
; .decl rearrangeSrc_reduceSrc_m1_0v v_type=G type=f num_elts=8 align=dword
; .decl reduceSrc_m1_0v v_type=G type=ud num_elts=16 align=wordx32 alias=<reduceSrc_m1, 0>
; .decl rearrangeSrc_reduceSrc_m1_1v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_m1, 0>
; .decl rearrangeSrc_reduceSrc_m1_2v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_m1_0v, 0>
; .decl rearrangeSrc_reduceSrc_m1_3v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_m1_4v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_m1_5v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_m1_3v, 0>
; .decl rearrangeSrc_reduceSrc_m1_6v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_m1_4v, 0>
; .decl wc1_0v v_type=G type=f num_elts=16 align=wordx32
; .decl wc1_1v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc1_0v, 0>
; .decl wc1_2v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc1, 0>
; .decl wc2 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_m2 v_type=G type=f num_elts=16 align=wordx32
; .decl rearrangeSrc_reduceSrc_m2 v_type=G type=f num_elts=8 align=dword
; .decl rearrangeSrc_reduceSrc_m2_0v v_type=G type=f num_elts=8 align=dword
; .decl reduceSrc_m2_0v v_type=G type=ud num_elts=16 align=wordx32 alias=<reduceSrc_m2, 0>
; .decl rearrangeSrc_reduceSrc_m2_1v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_m2, 0>
; .decl rearrangeSrc_reduceSrc_m2_2v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_m2_0v, 0>
; .decl rearrangeSrc_reduceSrc_m2_3v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_m2_4v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_m2_5v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_m2_3v, 0>
; .decl rearrangeSrc_reduceSrc_m2_6v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_m2_4v, 0>
; .decl wc2_0v v_type=G type=f num_elts=16 align=wordx32
; .decl wc2_1v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc2_0v, 0>
; .decl wc2_2v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc2, 0>
; .decl wc3 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_m3 v_type=G type=f num_elts=16 align=wordx32
; .decl rearrangeSrc_reduceSrc_m3 v_type=G type=f num_elts=8 align=dword
; .decl rearrangeSrc_reduceSrc_m3_0v v_type=G type=f num_elts=8 align=dword
; .decl reduceSrc_m3_0v v_type=G type=ud num_elts=16 align=wordx32 alias=<reduceSrc_m3, 0>
; .decl rearrangeSrc_reduceSrc_m3_1v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_m3, 0>
; .decl rearrangeSrc_reduceSrc_m3_2v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_m3_0v, 0>
; .decl rearrangeSrc_reduceSrc_m3_3v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_m3_4v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_m3_5v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_m3_3v, 0>
; .decl rearrangeSrc_reduceSrc_m3_6v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_m3_4v, 0>
; .decl wc3_0v v_type=G type=f num_elts=16 align=wordx32
; .decl wc3_1v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc3_0v, 0>
; .decl wc3_2v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc3, 0>
; .decl wc4 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_m4 v_type=G type=f num_elts=16 align=wordx32
; .decl rearrangeSrc_reduceSrc_m4 v_type=G type=f num_elts=8 align=dword
; .decl rearrangeSrc_reduceSrc_m4_0v v_type=G type=f num_elts=8 align=dword
; .decl reduceSrc_m4_0v v_type=G type=ud num_elts=16 align=wordx32 alias=<reduceSrc_m4, 0>
; .decl rearrangeSrc_reduceSrc_m4_1v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_m4, 0>
; .decl rearrangeSrc_reduceSrc_m4_2v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_m4_0v, 0>
; .decl rearrangeSrc_reduceSrc_m4_3v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_m4_4v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_m4_5v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_m4_3v, 0>
; .decl rearrangeSrc_reduceSrc_m4_6v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_m4_4v, 0>
; .decl wc4_0v v_type=G type=f num_elts=16 align=wordx32
; .decl wc4_1v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc4_0v, 0>
; .decl wc4_2v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc4, 0>
; .decl wc5 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_m5 v_type=G type=f num_elts=16 align=wordx32
; .decl rearrangeSrc_reduceSrc_m5 v_type=G type=f num_elts=8 align=dword
; .decl rearrangeSrc_reduceSrc_m5_0v v_type=G type=f num_elts=8 align=dword
; .decl reduceSrc_m5_0v v_type=G type=ud num_elts=16 align=wordx32 alias=<reduceSrc_m5, 0>
; .decl rearrangeSrc_reduceSrc_m5_1v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_m5, 0>
; .decl rearrangeSrc_reduceSrc_m5_2v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_m5_0v, 0>
; .decl rearrangeSrc_reduceSrc_m5_3v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_m5_4v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_m5_5v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_m5_3v, 0>
; .decl rearrangeSrc_reduceSrc_m5_6v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_m5_4v, 0>
; .decl wc5_0v v_type=G type=f num_elts=16 align=wordx32
; .decl wc5_1v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc5_0v, 0>
; .decl wc5_2v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc5, 0>
; .decl wc6 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_m6 v_type=G type=f num_elts=16 align=wordx32
; .decl rearrangeSrc_reduceSrc_m6 v_type=G type=f num_elts=8 align=dword
; .decl rearrangeSrc_reduceSrc_m6_0v v_type=G type=f num_elts=8 align=dword
; .decl reduceSrc_m6_0v v_type=G type=ud num_elts=16 align=wordx32 alias=<reduceSrc_m6, 0>
; .decl rearrangeSrc_reduceSrc_m6_1v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_m6, 0>
; .decl rearrangeSrc_reduceSrc_m6_2v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_m6_0v, 0>
; .decl rearrangeSrc_reduceSrc_m6_3v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_m6_4v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_m6_5v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_m6_3v, 0>
; .decl rearrangeSrc_reduceSrc_m6_6v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_m6_4v, 0>
; .decl wc6_0v v_type=G type=f num_elts=16 align=wordx32
; .decl wc6_1v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc6_0v, 0>
; .decl wc6_2v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc6, 0>
; .decl wc7 v_type=G type=f num_elts=16 align=wordx32
; .decl reduceSrc_m7 v_type=G type=f num_elts=16 align=wordx32
; .decl rearrangeSrc_reduceSrc_m7 v_type=G type=f num_elts=8 align=dword
; .decl rearrangeSrc_reduceSrc_m7_0v v_type=G type=f num_elts=8 align=dword
; .decl reduceSrc_m7_0v v_type=G type=ud num_elts=16 align=wordx32 alias=<reduceSrc_m7, 0>
; .decl rearrangeSrc_reduceSrc_m7_1v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_m7, 0>
; .decl rearrangeSrc_reduceSrc_m7_2v v_type=G type=ud num_elts=8 align=dword alias=<rearrangeSrc_reduceSrc_m7_0v, 0>
; .decl rearrangeSrc_reduceSrc_m7_3v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_m7_4v v_type=G type=f num_elts=4 align=dword
; .decl rearrangeSrc_reduceSrc_m7_5v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_m7_3v, 0>
; .decl rearrangeSrc_reduceSrc_m7_6v v_type=G type=ud num_elts=4 align=dword alias=<rearrangeSrc_reduceSrc_m7_4v, 0>
; .decl wc7_0v v_type=G type=f num_elts=16 align=wordx32
; .decl wc7_1v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc7_0v, 0>
; .decl wc7_2v v_type=G type=ud num_elts=16 align=wordx32 alias=<wc7, 0>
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
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_m0_1v(0,0)<1> reduceSrc_m0_0v(0,0)<2;1,0> /// $30
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_m0_2v(0,0)<1> reduceSrc_m0_0v(0,1)<2;1,0> /// $31
;     add (M1_NM, 8) reduceSrc_m0(0,0)<1> rearrangeSrc_reduceSrc_m0(0,0)<1;1,0> rearrangeSrc_reduceSrc_m0_0v(0,0)<1;1,0> /// $32
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_m0_5v(0,0)<1> reduceSrc_m0_0v(0,0)<2;1,0> /// $33
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_m0_6v(0,0)<1> reduceSrc_m0_0v(0,1)<2;1,0> /// $34
;     add (M1_NM, 4) wc0_0v(0,0)<1> rearrangeSrc_reduceSrc_m0_3v(0,0)<1;1,0> rearrangeSrc_reduceSrc_m0_4v(0,0)<1;1,0> /// $35
;     mov (M1_NM, 16) wc0_2v(0,0)<1> wc0_1v(0,0)<1;4,0>                            /// $36
;     mov (M1_NM, 16) reduceSrc_m1(0,0)<1> 0x0:f                                   /// $37
;     mov (M1_NM, 16) reduceSrc_m1(0,0)<1> m1(0,0)<1;1,0>                          /// $38
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_m1_1v(0,0)<1> reduceSrc_m1_0v(0,0)<2;1,0> /// $39
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_m1_2v(0,0)<1> reduceSrc_m1_0v(0,1)<2;1,0> /// $40
;     add (M1_NM, 8) reduceSrc_m1(0,0)<1> rearrangeSrc_reduceSrc_m1(0,0)<1;1,0> rearrangeSrc_reduceSrc_m1_0v(0,0)<1;1,0> /// $41
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_m1_5v(0,0)<1> reduceSrc_m1_0v(0,0)<2;1,0> /// $42
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_m1_6v(0,0)<1> reduceSrc_m1_0v(0,1)<2;1,0> /// $43
;     add (M1_NM, 4) wc1_0v(0,0)<1> rearrangeSrc_reduceSrc_m1_3v(0,0)<1;1,0> rearrangeSrc_reduceSrc_m1_4v(0,0)<1;1,0> /// $44
;     mov (M1_NM, 16) wc1_2v(0,0)<1> wc1_1v(0,0)<1;4,0>                            /// $45
;     mov (M1_NM, 16) reduceSrc_m2(0,0)<1> 0x0:f                                   /// $46
;     mov (M1_NM, 16) reduceSrc_m2(0,0)<1> m2(0,0)<1;1,0>                          /// $47
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_m2_1v(0,0)<1> reduceSrc_m2_0v(0,0)<2;1,0> /// $48
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_m2_2v(0,0)<1> reduceSrc_m2_0v(0,1)<2;1,0> /// $49
;     add (M1_NM, 8) reduceSrc_m2(0,0)<1> rearrangeSrc_reduceSrc_m2(0,0)<1;1,0> rearrangeSrc_reduceSrc_m2_0v(0,0)<1;1,0> /// $50
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_m2_5v(0,0)<1> reduceSrc_m2_0v(0,0)<2;1,0> /// $51
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_m2_6v(0,0)<1> reduceSrc_m2_0v(0,1)<2;1,0> /// $52
;     add (M1_NM, 4) wc2_0v(0,0)<1> rearrangeSrc_reduceSrc_m2_3v(0,0)<1;1,0> rearrangeSrc_reduceSrc_m2_4v(0,0)<1;1,0> /// $53
;     mov (M1_NM, 16) wc2_2v(0,0)<1> wc2_1v(0,0)<1;4,0>                            /// $54
;     mov (M1_NM, 16) reduceSrc_m3(0,0)<1> 0x0:f                                   /// $55
;     mov (M1_NM, 16) reduceSrc_m3(0,0)<1> m3(0,0)<1;1,0>                          /// $56
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_m3_1v(0,0)<1> reduceSrc_m3_0v(0,0)<2;1,0> /// $57
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_m3_2v(0,0)<1> reduceSrc_m3_0v(0,1)<2;1,0> /// $58
;     add (M1_NM, 8) reduceSrc_m3(0,0)<1> rearrangeSrc_reduceSrc_m3(0,0)<1;1,0> rearrangeSrc_reduceSrc_m3_0v(0,0)<1;1,0> /// $59
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_m3_5v(0,0)<1> reduceSrc_m3_0v(0,0)<2;1,0> /// $60
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_m3_6v(0,0)<1> reduceSrc_m3_0v(0,1)<2;1,0> /// $61
;     add (M1_NM, 4) wc3_0v(0,0)<1> rearrangeSrc_reduceSrc_m3_3v(0,0)<1;1,0> rearrangeSrc_reduceSrc_m3_4v(0,0)<1;1,0> /// $62
;     mov (M1_NM, 16) wc3_2v(0,0)<1> wc3_1v(0,0)<1;4,0>                            /// $63
;     mov (M1_NM, 16) reduceSrc_m4(0,0)<1> 0x0:f                                   /// $64
;     mov (M1_NM, 16) reduceSrc_m4(0,0)<1> m4(0,0)<1;1,0>                          /// $65
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_m4_1v(0,0)<1> reduceSrc_m4_0v(0,0)<2;1,0> /// $66
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_m4_2v(0,0)<1> reduceSrc_m4_0v(0,1)<2;1,0> /// $67
;     add (M1_NM, 8) reduceSrc_m4(0,0)<1> rearrangeSrc_reduceSrc_m4(0,0)<1;1,0> rearrangeSrc_reduceSrc_m4_0v(0,0)<1;1,0> /// $68
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_m4_5v(0,0)<1> reduceSrc_m4_0v(0,0)<2;1,0> /// $69
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_m4_6v(0,0)<1> reduceSrc_m4_0v(0,1)<2;1,0> /// $70
;     add (M1_NM, 4) wc4_0v(0,0)<1> rearrangeSrc_reduceSrc_m4_3v(0,0)<1;1,0> rearrangeSrc_reduceSrc_m4_4v(0,0)<1;1,0> /// $71
;     mov (M1_NM, 16) wc4_2v(0,0)<1> wc4_1v(0,0)<1;4,0>                            /// $72
;     mov (M1_NM, 16) reduceSrc_m5(0,0)<1> 0x0:f                                   /// $73
;     mov (M1_NM, 16) reduceSrc_m5(0,0)<1> m5(0,0)<1;1,0>                          /// $74
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_m5_1v(0,0)<1> reduceSrc_m5_0v(0,0)<2;1,0> /// $75
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_m5_2v(0,0)<1> reduceSrc_m5_0v(0,1)<2;1,0> /// $76
;     add (M1_NM, 8) reduceSrc_m5(0,0)<1> rearrangeSrc_reduceSrc_m5(0,0)<1;1,0> rearrangeSrc_reduceSrc_m5_0v(0,0)<1;1,0> /// $77
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_m5_5v(0,0)<1> reduceSrc_m5_0v(0,0)<2;1,0> /// $78
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_m5_6v(0,0)<1> reduceSrc_m5_0v(0,1)<2;1,0> /// $79
;     add (M1_NM, 4) wc5_0v(0,0)<1> rearrangeSrc_reduceSrc_m5_3v(0,0)<1;1,0> rearrangeSrc_reduceSrc_m5_4v(0,0)<1;1,0> /// $80
;     mov (M1_NM, 16) wc5_2v(0,0)<1> wc5_1v(0,0)<1;4,0>                            /// $81
;     mov (M1_NM, 16) reduceSrc_m6(0,0)<1> 0x0:f                                   /// $82
;     mov (M1_NM, 16) reduceSrc_m6(0,0)<1> m6(0,0)<1;1,0>                          /// $83
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_m6_1v(0,0)<1> reduceSrc_m6_0v(0,0)<2;1,0> /// $84
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_m6_2v(0,0)<1> reduceSrc_m6_0v(0,1)<2;1,0> /// $85
;     add (M1_NM, 8) reduceSrc_m6(0,0)<1> rearrangeSrc_reduceSrc_m6(0,0)<1;1,0> rearrangeSrc_reduceSrc_m6_0v(0,0)<1;1,0> /// $86
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_m6_5v(0,0)<1> reduceSrc_m6_0v(0,0)<2;1,0> /// $87
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_m6_6v(0,0)<1> reduceSrc_m6_0v(0,1)<2;1,0> /// $88
;     add (M1_NM, 4) wc6_0v(0,0)<1> rearrangeSrc_reduceSrc_m6_3v(0,0)<1;1,0> rearrangeSrc_reduceSrc_m6_4v(0,0)<1;1,0> /// $89
;     mov (M1_NM, 16) wc6_2v(0,0)<1> wc6_1v(0,0)<1;4,0>                            /// $90
;     mov (M1_NM, 16) reduceSrc_m7(0,0)<1> 0x0:f                                   /// $91
;     mov (M1_NM, 16) reduceSrc_m7(0,0)<1> m7(0,0)<1;1,0>                          /// $92
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_m7_1v(0,0)<1> reduceSrc_m7_0v(0,0)<2;1,0> /// $93
;     mov (M1_NM, 8) rearrangeSrc_reduceSrc_m7_2v(0,0)<1> reduceSrc_m7_0v(0,1)<2;1,0> /// $94
;     add (M1_NM, 8) reduceSrc_m7(0,0)<1> rearrangeSrc_reduceSrc_m7(0,0)<1;1,0> rearrangeSrc_reduceSrc_m7_0v(0,0)<1;1,0> /// $95
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_m7_5v(0,0)<1> reduceSrc_m7_0v(0,0)<2;1,0> /// $96
;     mov (M1_NM, 4) rearrangeSrc_reduceSrc_m7_6v(0,0)<1> reduceSrc_m7_0v(0,1)<2;1,0> /// $97
;     add (M1_NM, 4) wc7_0v(0,0)<1> rearrangeSrc_reduceSrc_m7_3v(0,0)<1;1,0> rearrangeSrc_reduceSrc_m7_4v(0,0)<1;1,0> /// $98
;     mov (M1_NM, 16) wc7_2v(0,0)<1> wc7_1v(0,0)<1;4,0>                            /// $99
;     add (M1, 16) add0(0,0)<1> wc0(0,0)<1;1,0> e0(0,0)<1;1,0>                     /// $100
;     add (M1, 16) add1(0,0)<1> wc1(0,0)<1;1,0> e1(0,0)<1;1,0>                     /// $101
;     add (M1, 16) add2(0,0)<1> wc2(0,0)<1;1,0> e2(0,0)<1;1,0>                     /// $102
;     add (M1, 16) add3_(0,0)<1> wc3(0,0)<1;1,0> e3(0,0)<1;1,0>                    /// $103
;     add (M1, 16) add4(0,0)<1> wc4(0,0)<1;1,0> e4(0,0)<1;1,0>                     /// $104
;     add (M1, 16) add5(0,0)<1> wc5(0,0)<1;1,0> e5(0,0)<1;1,0>                     /// $105
;     add (M1, 16) add6(0,0)<1> wc6(0,0)<1;1,0> e6(0,0)<1;1,0>                     /// $106
;     add (M1, 16) add7(0,0)<1> wc7(0,0)<1;1,0> e7(0,0)<1;1,0>                     /// $107
;     mov (M1, 16) vec(0,0)<1> add0(0,0)<1;1,0>                                    /// $108
;     mov (M1, 16) vec(1,0)<1> add1(0,0)<1;1,0>                                    /// $109
;     mov (M1, 16) vec(2,0)<1> add2(0,0)<1;1,0>                                    /// $110
;     mov (M1, 16) vec(3,0)<1> add3_(0,0)<1;1,0>                                   /// $111
;     mov (M1, 16) vec(4,0)<1> add4(0,0)<1;1,0>                                    /// $112
;     mov (M1, 16) vec(5,0)<1> add5(0,0)<1;1,0>                                    /// $113
;     mov (M1, 16) vec(6,0)<1> add6(0,0)<1;1,0>                                    /// $114
;     mov (M1, 16) vec(7,0)<1> add7(0,0)<1;1,0>                                    /// $115
;
; _unmasked_region_002_join:
;     shl (M1, 16) V0036(0,0)<1> lane_ext(0,0)<1;1,0> 0x5:ud                       /// $117
;     add (M1, 16) V0037(0,0)<1> out(0,0)<0;1,0> V0036(0,0)<1;1,0>                 /// $118
;     mov (M1, 16) dst_ptr(0,0)<1> V0037(0,0)<1;1,0>                               /// $119
;     lsc_store.ugm (M1, 16)  flat[dst_ptr]:a64  vec:d32x8                         /// $120
;     ret (M1, 1)                                                                  /// $121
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
  %wc0 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m0, i8 9, i32 4, i32 0)
  %wc1 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m1, i8 9, i32 4, i32 0)
  %wc2 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m2, i8 9, i32 4, i32 0)
  %wc3 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m3, i8 9, i32 4, i32 0)
  %wc4 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m4, i8 9, i32 4, i32 0)
  %wc5 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m5, i8 9, i32 4, i32 0)
  %wc6 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m6, i8 9, i32 4, i32 0)
  %wc7 = call float @llvm.genx.GenISA.WaveClustered.f32(float %m7, i8 9, i32 4, i32 0)
  call void @llvm.genx.GenISA.UnmaskedRegionEnd()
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
  br label %join

join:
  %res = phi <8 x float> [ %ins7, %then ], [ %vec, %entry ]
  %dst.ptr = getelementptr <8 x float>, ptr addrspace(1) %out, i64 %lane.ext
  store <8 x float> %res, ptr addrspace(1) %dst.ptr, align 4
  ret void
}

declare i16 @llvm.genx.GenISA.simdLaneId() #1

declare float @llvm.genx.GenISA.WaveClustered.f32(float, i8, i32, i32) #2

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
