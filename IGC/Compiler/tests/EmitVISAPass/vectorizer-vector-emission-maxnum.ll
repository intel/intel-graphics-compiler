; UNSUPPORTED: system-windows
; REQUIRES: regkeys

; RUN: igc_opt -S -dce -platformmtl -igc-emit-visa --regkey=DumpVISAASMToConsole=1 -simd-mode 16 < %s | FileCheck %s --check-prefixes=CHECK,GRF32
; RUN: igc_opt -S -dce -platformpvc -igc-emit-visa --regkey=DumpVISAASMToConsole=1 -simd-mode 16 < %s | FileCheck %s --check-prefixes=CHECK,GRF64
; RUN: igc_opt -S -dce -platformbmg -igc-emit-visa --regkey=DumpVISAASMToConsole=1 -simd-mode 16 < %s | FileCheck %s --check-prefixes=CHECK,GRF64
; RUN: igc_opt -S -dce -platformPtl -igc-emit-visa --regkey=DumpVISAASMToConsole=1 -simd-mode 16 < %s | FileCheck %s --check-prefixes=CHECK,GRF64

; CHECK: .decl vector331 v_type=G type=f num_elts=128
; CHECK: .decl vectorized_cast v_type=G type=hf num_elts=128

; GRF64: exp (M1, 16) vectorized_intrinsic(0,0)<1> vector331(0,0)<1;1,0>
; GRF64: exp (M1, 16) vectorized_intrinsic(1,0)<1> vector331(1,0)<1;1,0>
; GRF64: exp (M1, 16) vectorized_intrinsic(2,0)<1> vector331(2,0)<1;1,0>
; GRF64: exp (M1, 16) vectorized_intrinsic(3,0)<1> vector331(3,0)<1;1,0>
; GRF64: exp (M1, 16) vectorized_intrinsic(4,0)<1> vector331(4,0)<1;1,0>
; GRF64: exp (M1, 16) vectorized_intrinsic(5,0)<1> vector331(5,0)<1;1,0>
; GRF64: exp (M1, 16) vectorized_intrinsic(6,0)<1> vector331(6,0)<1;1,0>
; GRF64: exp (M1, 16) vectorized_intrinsic(7,0)<1> vector331(7,0)<1;1,0>
; GRF64:  max (M1, 16) vectorized_intrinsic2(0,0)<1> vectorized_intrinsic(0,0)<1;1,0> vector331(0,0)<1;1,0>
; GRF64:  max (M1, 16) vectorized_intrinsic2(1,0)<1> vectorized_intrinsic(1,0)<1;1,0> vector331(1,0)<1;1,0>
; GRF64:  max (M1, 16) vectorized_intrinsic2(2,0)<1> vectorized_intrinsic(2,0)<1;1,0> vector331(2,0)<1;1,0>
; GRF64:  max (M1, 16) vectorized_intrinsic2(3,0)<1> vectorized_intrinsic(3,0)<1;1,0> vector331(3,0)<1;1,0>
; GRF64:  max (M1, 16) vectorized_intrinsic2(4,0)<1> vectorized_intrinsic(4,0)<1;1,0> vector331(4,0)<1;1,0>
; GRF64:  max (M1, 16) vectorized_intrinsic2(5,0)<1> vectorized_intrinsic(5,0)<1;1,0> vector331(5,0)<1;1,0>
; GRF64:  max (M1, 16) vectorized_intrinsic2(6,0)<1> vectorized_intrinsic(6,0)<1;1,0> vector331(6,0)<1;1,0>
; GRF64:  max (M1, 16) vectorized_intrinsic2(7,0)<1> vectorized_intrinsic(7,0)<1;1,0> vector331(7,0)<1;1,0>

; GRF32: exp (M1, 16) vectorized_intrinsic(0,0)<1> vector331(0,0)<1;1,0>
; GRF32: exp (M1, 16) vectorized_intrinsic(2,0)<1> vector331(2,0)<1;1,0>
; GRF32: exp (M1, 16) vectorized_intrinsic(4,0)<1> vector331(4,0)<1;1,0>
; GRF32: exp (M1, 16) vectorized_intrinsic(6,0)<1> vector331(6,0)<1;1,0>
; GRF32: exp (M1, 16) vectorized_intrinsic(8,0)<1> vector331(8,0)<1;1,0>
; GRF32: exp (M1, 16) vectorized_intrinsic(10,0)<1> vector331(10,0)<1;1,0>
; GRF32: exp (M1, 16) vectorized_intrinsic(12,0)<1> vector331(12,0)<1;1,0>
; GRF32: exp (M1, 16) vectorized_intrinsic(14,0)<1> vector331(14,0)<1;1,0>
; GRF32:  max (M1, 16) vectorized_intrinsic2(0,0)<1> vectorized_intrinsic(0,0)<1;1,0> vector331(0,0)<1;1,0>
; GRF32:  max (M1, 16) vectorized_intrinsic2(2,0)<1> vectorized_intrinsic(2,0)<1;1,0> vector331(2,0)<1;1,0>
; GRF32:  max (M1, 16) vectorized_intrinsic2(4,0)<1> vectorized_intrinsic(4,0)<1;1,0> vector331(4,0)<1;1,0>
; GRF32:  max (M1, 16) vectorized_intrinsic2(6,0)<1> vectorized_intrinsic(6,0)<1;1,0> vector331(6,0)<1;1,0>
; GRF32:  max (M1, 16) vectorized_intrinsic2(8,0)<1> vectorized_intrinsic(8,0)<1;1,0> vector331(8,0)<1;1,0>
; GRF32:  max (M1, 16) vectorized_intrinsic2(10,0)<1> vectorized_intrinsic(10,0)<1;1,0> vector331(10,0)<1;1,0>
; GRF32:  max (M1, 16) vectorized_intrinsic2(12,0)<1> vectorized_intrinsic(12,0)<1;1,0> vector331(12,0)<1;1,0>
; GRF32:  max (M1, 16) vectorized_intrinsic2(14,0)<1> vectorized_intrinsic(14,0)<1;1,0> vector331(14,0)<1;1,0>

define spir_kernel void @_attn_fwd(half addrspace(1)* %0, half addrspace(1)* %1, half addrspace(1)* %2, float %3, i8 addrspace(1)* %4, float addrspace(1)* %5, <8 x i32> %r0, <8 x i32> %payloadHeader, i8* %privateBase, i32 %bufferOffset, i32 %bufferOffset1, i32 %bufferOffset2, i32 %bufferOffset3, i32 %bufferOffset4) {
  br label %._crit_edge

._crit_edge:                                      ; preds = %._crit_edge, %6
  %7 = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float> zeroinitializer, <8 x i16> zeroinitializer, <8 x i32> zeroinitializer, i32 0, i32 0, i32 0, i32 0, i1 false)
  %8 = extractelement <8 x float> %7, i64 0
  %vector331 = insertelement <8 x float> zeroinitializer, float %8, i32 0
  %vectorized_intrinsic = call <8 x float> @llvm.exp2.v8f32(<8 x float> %vector331)
  %vectorized_intrinsic2 = call <8 x float> @llvm.maxnum.v8f32(<8 x float> %vectorized_intrinsic, <8 x float> %vector331)
  %vectorized_cast = fptrunc <8 x float> %vectorized_intrinsic2 to <8 x half>
  %9 = bitcast <8 x half> %vectorized_cast to <8 x i16>
  %10 = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float> zeroinitializer, <8 x i16> %9, <8 x i32> zeroinitializer, i32 0, i32 0, i32 0, i32 0, i1 false)
  %el = extractelement <8 x float> %10, i32 0
  store float %el, float addrspace(1)* %5
  br label %._crit_edge
}

declare <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float>, <8 x i16>, <8 x i32>, i32, i32, i32, i32, i1)

; Function Attrs: nocallback nofree nosync nounwind readnone speculatable willreturn
declare <8 x float> @llvm.exp2.v8f32(<8 x float>) #1

; Function Attrs: nocallback nofree nosync nounwind readnone speculatable willreturn
declare <8 x float> @llvm.maxnum.v8f32(<8 x float>, <8 x float>) #1

; uselistorder directives
uselistorder <8 x float> (<8 x float>, <8 x i16>, <8 x i32>, i32, i32, i32, i32, i1)* @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32, { 1, 0 }


attributes #0 = { nofree nosync nounwind readnone speculatable willreturn }
!igc.functions = !{!0}
!IGCMetadata = !{!4}

!0 = distinct !{void (half addrspace(1)*, half addrspace(1)*, half addrspace(1)*, float, i8 addrspace(1)*, float addrspace(1)*, <8 x i32>, <8 x i32>, i8*, i32, i32, i32, i32, i32)* @_attn_fwd, !1}
!1 = distinct !{!2}
!2 = distinct !{!"function_type", i32 0}
!4 = distinct !{!"ModuleMD", !5}
!5 = distinct !{!"FuncMD", !6, !7}
!6 = distinct !{!"FuncMDMap[0]", void (half addrspace(1)*, half addrspace(1)*, half addrspace(1)*, float, i8 addrspace(1)*, float addrspace(1)*, <8 x i32>, <8 x i32>, i8*, i32, i32, i32, i32, i32)* @_attn_fwd}
!7 = distinct !{!"FuncMDValue[0]", !8, !27}
!8 = distinct !{!"resAllocMD", !9}
!9 = distinct !{!"argAllocMDList", !10, !11, !12, !13, !14, !15, !16, !17, !18, !19, !20, !21, !22, !23}
!10 = !{!"argAllocMDListVec[0]", !24, !25, !26}
!11 = !{!"argAllocMDListVec[1]", !24, !25, !26}
!12 = !{!"argAllocMDListVec[2]", !24, !25, !26}
!13 = !{!"argAllocMDListVec[3]", !24, !25, !26}
!14 = !{!"argAllocMDListVec[4]", !24, !25, !26}
!15 = !{!"argAllocMDListVec[5]", !24, !25, !26}
!16 = !{!"argAllocMDListVec[6]", !24, !25, !26}
!17 = !{!"argAllocMDListVec[7]", !24, !25, !26}
!18 = !{!"argAllocMDListVec[8]", !24, !25, !26}
!19 = !{!"argAllocMDListVec[9]", !24, !25, !26}
!20 = !{!"argAllocMDListVec[10]", !24, !25, !26}
!21 = !{!"argAllocMDListVec[11]", !24, !25, !26}
!22 = !{!"argAllocMDListVec[12]", !24, !25, !26}
!23 = !{!"argAllocMDListVec[13]", !24, !25, !26}
!24 = !{!"type", i32 0}
!25 = !{!"extensionType", i32 -1}
!26 = !{!"indexType", i32 -1}
!27 = distinct !{!"requiredSubGroupSize", i32 16}


