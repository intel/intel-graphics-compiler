;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
; REQUIRES: regkeys, llvm-16-plus
; RUN: igc_opt -S --opaque-pointers --platformbmg --igc-vectorizer --dce --instcombine --verify --regkey=VectorizerAllowWAVECLUSTERED=1 --regkey=VectorizerAllowWAVECLUSTEREDJoint=1 < %s > %t.folded.ll
; RUN: igc_opt --opaque-pointers --platformbmg --igc-emit-visa --simd-mode 16 --regkey=DumpVISAASMToConsole < %t.folded.ll | FileCheck %s

; CHECK-LABEL: .kernel "rows"
; CHECK: sel (M1_NM, 16) clusteredSrc(0,0)<1> {{[A-Za-z0-9_]+}}(0,0)<0;1,0> 0x80000000:f
; CHECK: sel (M1_NM, 16) clusteredSrc(1,0)<1> {{[A-Za-z0-9_]+}}(0,1)<0;1,0> 0x80000000:f
; CHECK: sel (M1_NM, 16) clusteredSrc(2,0)<1> {{[A-Za-z0-9_]+}}(0,2)<0;1,0> 0x80000000:f
; CHECK: sel (M1_NM, 16) clusteredSrc(3,0)<1> {{[A-Za-z0-9_]+}}(0,3)<0;1,0> 0x80000000:f
; CHECK: sel (M1_NM, 16) clusteredSrc(4,0)<1> {{[A-Za-z0-9_]+}}(0,4)<0;1,0> 0x80000000:f
; CHECK: sel (M1_NM, 16) clusteredSrc(5,0)<1> {{[A-Za-z0-9_]+}}(0,5)<0;1,0> 0x80000000:f
; CHECK: sel (M1_NM, 16) clusteredSrc(6,0)<1> {{[A-Za-z0-9_]+}}(0,6)<0;1,0> 0x80000000:f
; CHECK: sel (M1_NM, 16) clusteredSrc(7,0)<1> {{[A-Za-z0-9_]+}}(0,7)<0;1,0> 0x80000000:f
; CHECK: ret (M1, 1)

target triple = "spir64-unknown-unknown"
declare i16 @llvm.genx.GenISA.simdLaneId()
declare float @llvm.genx.GenISA.WaveClustered.f32(float, i8, i32, i32) convergent
define spir_kernel void @rows(ptr addrspace(1) %base) {
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %ptr = getelementptr <8 x float>, ptr addrspace(1) %base, i16 %lane
  %vec = load <8 x float>, ptr addrspace(1) %ptr, align 4
  %src0 = extractelement <8 x float> %vec, i32 0
  %src1 = extractelement <8 x float> %vec, i32 1
  %src2 = extractelement <8 x float> %vec, i32 2
  %src3 = extractelement <8 x float> %vec, i32 3
  %src4 = extractelement <8 x float> %vec, i32 4
  %src5 = extractelement <8 x float> %vec, i32 5
  %src6 = extractelement <8 x float> %vec, i32 6
  %src7 = extractelement <8 x float> %vec, i32 7
  %sq0 = fsub fast float %src0, %src0
  %sq1 = fsub fast float %src1, %src1
  %sq2 = fsub fast float %src2, %src2
  %sq3 = fsub fast float %src3, %src3
  %sq4 = fsub fast float %src4, %src4
  %sq5 = fsub fast float %src5, %src5
  %sq6 = fsub fast float %src6, %src6
  %sq7 = fsub fast float %src7, %src7
  %wc0 = call float @llvm.genx.GenISA.WaveClustered.f32(float %sq0, i8 9, i32 4, i32 0)
  %wc1 = call float @llvm.genx.GenISA.WaveClustered.f32(float %sq1, i8 9, i32 4, i32 0)
  %wc2 = call float @llvm.genx.GenISA.WaveClustered.f32(float %sq2, i8 9, i32 4, i32 0)
  %wc3 = call float @llvm.genx.GenISA.WaveClustered.f32(float %sq3, i8 9, i32 4, i32 0)
  %wc4 = call float @llvm.genx.GenISA.WaveClustered.f32(float %sq4, i8 9, i32 4, i32 0)
  %wc5 = call float @llvm.genx.GenISA.WaveClustered.f32(float %sq5, i8 9, i32 4, i32 0)
  %wc6 = call float @llvm.genx.GenISA.WaveClustered.f32(float %sq6, i8 9, i32 4, i32 0)
  %wc7 = call float @llvm.genx.GenISA.WaveClustered.f32(float %sq7, i8 9, i32 4, i32 0)
  %out0 = insertelement <8 x float> poison, float %wc0, i32 0
  %out1 = insertelement <8 x float> %out0, float %wc1, i32 1
  %out2 = insertelement <8 x float> %out1, float %wc2, i32 2
  %out3 = insertelement <8 x float> %out2, float %wc3, i32 3
  %out4 = insertelement <8 x float> %out3, float %wc4, i32 4
  %out5 = insertelement <8 x float> %out4, float %wc5, i32 5
  %out6 = insertelement <8 x float> %out5, float %wc6, i32 6
  %out7 = insertelement <8 x float> %out6, float %wc7, i32 7
  store <8 x float> %out7, ptr addrspace(1) %ptr, align 4
  ret void
}

!igc.functions = !{!0}
!0 = !{ptr @rows, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
!3 = !{!"requiredSubGroupSize", i32 16}
!4 = !{!"FuncMDMap[0]", ptr @rows}
!5 = !{!"FuncMDValue[0]", !3, !8}
!6 = !{!"FuncMD", !4, !5}
!7 = !{!"ModuleMD", !6}
!IGCMetadata = !{!7}
!8 = !{!"resAllocMD", !9}
!9 = !{!"argAllocMDList", !10}
!10 = !{!"argAllocMDListVec[0]", !11, !12, !13}
!11 = !{!"type", i32 0}
!12 = !{!"extensionType", i32 -1}
!13 = !{!"indexType", i32 -1}
