;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
; REQUIRES: regkeys

; Scalar baseline for wave-interleave-vector-simd32.ll: eight scalar
; WaveInterleave calls (op 9, step 4, helper lane mode 0) on the elements of a
; loaded <8 x float>, emitted in SIMD32 on CRI. Each call is lowered on its
; own by emitReductionInterleave.

; RUN: igc_opt %s --opaque-pointers -igc-emit-visa -platformCri -simd-mode 32 -regkey DumpVISAASMToConsole | FileCheck %s --check-prefix=VISAASM
; RUN: igc_opt %s --opaque-pointers -igc-emit-visa -platformCri -simd-mode 32 -regkey DumpASMToConsole | FileCheck %s --check-prefix=ASM

; Every element is folded down to 4 lanes (reduceDst_SIMD4) and broadcast back to all 32 lanes.
; VISAASM-LABEL: .kernel "test_interleave_x8"
; VISAASM-COUNT-8: mov (M1, 32) {{[A-Za-z0-9_]+}}({{[0-9]+}},0)<1> {{reduceDst_SIMD4[A-Za-z0-9_]*}}(0,0)<0;4,1>
; VISAASM:       lsc_store.ugm

; ASM-LABEL: //.kernel test_interleave_x8
; ASM:       //.platform XE3P_CRI
; ASM-COUNT-8: mov (32|M0) r{{[0-9]+}}.0<1>:ud r{{[0-9]+}}.0<0;4,1>:ud
; ASM:       store.ugm
; ASM:       send.gtwy {{.*}}EOT

define spir_kernel void @test_interleave_x8(ptr addrspace(1) %p) {
entry:
  %lid = call i16 @llvm.genx.GenISA.simdLaneId()
  %lid64 = zext i16 %lid to i64
  %in = getelementptr <8 x float>, ptr addrspace(1) %p, i64 %lid64
  %v = load <8 x float>, ptr addrspace(1) %in, align 32
  %e0 = extractelement <8 x float> %v, i32 0
  %w0 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %e0, i8 9, i32 4, i32 0)
  %e1 = extractelement <8 x float> %v, i32 1
  %w1 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %e1, i8 9, i32 4, i32 0)
  %e2 = extractelement <8 x float> %v, i32 2
  %w2 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %e2, i8 9, i32 4, i32 0)
  %e3 = extractelement <8 x float> %v, i32 3
  %w3 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %e3, i8 9, i32 4, i32 0)
  %e4 = extractelement <8 x float> %v, i32 4
  %w4 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %e4, i8 9, i32 4, i32 0)
  %e5 = extractelement <8 x float> %v, i32 5
  %w5 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %e5, i8 9, i32 4, i32 0)
  %e6 = extractelement <8 x float> %v, i32 6
  %w6 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %e6, i8 9, i32 4, i32 0)
  %e7 = extractelement <8 x float> %v, i32 7
  %w7 = call float @llvm.genx.GenISA.WaveInterleave.f32(float %e7, i8 9, i32 4, i32 0)
  %res0 = insertelement <8 x float> undef, float %w0, i32 0
  %res1 = insertelement <8 x float> %res0, float %w1, i32 1
  %res2 = insertelement <8 x float> %res1, float %w2, i32 2
  %res3 = insertelement <8 x float> %res2, float %w3, i32 3
  %res4 = insertelement <8 x float> %res3, float %w4, i32 4
  %res5 = insertelement <8 x float> %res4, float %w5, i32 5
  %res6 = insertelement <8 x float> %res5, float %w6, i32 6
  %res7 = insertelement <8 x float> %res6, float %w7, i32 7
  store <8 x float> %res7, ptr addrspace(1) %in, align 32
  ret void
}

declare i16 @llvm.genx.GenISA.simdLaneId()
declare float @llvm.genx.GenISA.WaveInterleave.f32(float, i8, i32, i32)

!igc.functions = !{!0}
!0 = !{ptr @test_interleave_x8, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
!IGCMetadata = !{!3}
!3 = !{!"ModuleMD", !4}
!4 = !{!"FuncMD", !7, !8}
!5 = !{!"argAllocMDList", !6}
!6 = !{!"argAllocMDListVec[0]", !10}
!7 = !{!"FuncMDMap[0]", ptr @test_interleave_x8}
!8 = !{!"FuncMDValue[0]", !9}
!9 = !{!"resAllocMD", !5}
!10 = !{!"type", i32 0}
