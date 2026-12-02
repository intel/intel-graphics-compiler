;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
; REQUIRES: regkeys

; The checker mask of a vector WaveInterleave fold layer must be declared as
; wide as the setp that writes it. In SIMD32 setp takes the dispatch width, so
; a 16 element predicate gets a 32 bit write and clobbers the neighbour flag.
; The dump is reversed so the setp is matched before the predicate .decl.
; RUN: igc_opt %s --opaque-pointers -igc-emit-visa -platformCri -simd-mode 32 -regkey DumpVISAASMToConsole > %t.visaasm
; RUN: tac %t.visaasm | FileCheck %s

; The last setp of the kernel is the fold mask (the execution mask setp is first).
; CHECK: setp (M1_NM, [[W:[0-9]+]]) [[PK:P[0-9]+]] 0x{{[0-9a-f]+}}:ud
; CHECK: .decl [[PK]] v_type=P num_elts=[[W]]{{$}}

define spir_kernel void @test_shape_v4_s8(ptr addrspace(1) %p) {
entry:
  %lid = call i16 @llvm.genx.GenISA.simdLaneId()
  %lid64 = zext i16 %lid to i64
  %in = getelementptr <4 x float>, ptr addrspace(1) %p, i64 %lid64
  %v = load <4 x float>, ptr addrspace(1) %in, align 4
  %r = call <4 x float> @llvm.genx.GenISA.WaveInterleave.v4f32(<4 x float> %v, i8 9, i32 8, i32 0)
  store <4 x float> %r, ptr addrspace(1) %in, align 4
  ret void
}

declare i16 @llvm.genx.GenISA.simdLaneId()
declare <4 x float> @llvm.genx.GenISA.WaveInterleave.v4f32(<4 x float>, i8, i32, i32)

!igc.functions = !{!0}
!0 = !{ptr @test_shape_v4_s8, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
!IGCMetadata = !{!3}
!3 = !{!"ModuleMD", !4}
!4 = !{!"FuncMD", !7, !8}
!5 = !{!"argAllocMDList", !6}
!6 = !{!"argAllocMDListVec[0]", !10}
!7 = !{!"FuncMDMap[0]", ptr @test_shape_v4_s8}
!8 = !{!"FuncMDValue[0]", !9}
!9 = !{!"resAllocMD", !5}
!10 = !{!"type", i32 0}
