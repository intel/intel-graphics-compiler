;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2023 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; Checks that EmitVISAPass emulates int64 WaveAll xor with 32-bit instructions on DG2.

; REQUIRES: regkeys

; RUN: igc_opt --opaque-pointers -platformdg2 -simd-mode 32 -igc-emit-visa %s -regkey DumpVISAASMToConsole -regkey EnableDebugging| FileCheck %s

target datalayout = "e-p:32:32:32-p1:64:64:64-p2:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f16:16:16-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-a0:0:32-n8:16:32-S32"

@ThreadGroupSize_X = constant i32 2
@ThreadGroupSize_Y = constant i32 2
@ThreadGroupSize_Z = constant i32 2

; COM: The code extracted below are related to the tested wave operation
; CHECK: .kernel "fun"
; CHECK: .function "[[FUNC:[^ ]+]]"
; CHECK: [[FUNC]]:
; CHECK:    mov (M1_NM, 16) [[RX0:reduceSrc_idX.*]](0,0)<2> 0x0:ud
; CHECK:    mov (M1_NM, 16) [[RX0]](0,1)<2> 0x0:ud
; CHECK:    mov (M1, 16) [[RX0]](0,0)<2> [[X1:idX.*]](0,0)<2;1,0>
; CHECK:    mov (M1, 16) [[RX0]](0,1)<2> [[X1]](0,1)<2;1,0>
; CHECK:    mov (M5_NM, 16) [[RX2:reduceSrc_idXSecondHalf.*]](0,0)<2> 0x0:ud
; CHECK:    mov (M5_NM, 16) [[RX2]](0,1)<2> 0x0:ud
; CHECK:    mov (M5, 16) [[RX2]](0,0)<2> [[X2:idX.*]](0,0)<2;1,0>
; CHECK:    mov (M5, 16) [[RX2]](0,1)<2> [[X2]](0,1)<2;1,0>
; CHECK:    xor (M5_NM, 16) [[DST2:reduceDstSecondHalf.*]](0,0)<2> [[RX0]](0,0)<2;1,0> [[RX2]](0,0)<2;1,0>
; CHECK:    xor (M5_NM, 16) [[DST2]](0,1)<2> [[RX0]](0,1)<2;1,0> [[RX2]](0,1)<2;1,0>
; COM: The steps after the first one run on packed dwords with twice the exec size.
; CHECK:    xor (M1_NM, 16) [[R8:reduceDst_SIMD8.*]](0,0)<1> [[DST2]](2,0)<1;1,0> [[DST2]](0,0)<1;1,0>
; CHECK:    xor (M1_NM, 8) [[R4:reduceDst_SIMD4.*]](0,0)<1> [[R8]](1,0)<1;1,0> [[R8]](0,0)<1;1,0>
; CHECK:    xor (M1_NM, 4) [[R2:reduceDst_SIMD2.*]](0,0)<1> [[R4]](0,4)<1;1,0> [[R4]](0,0)<1;1,0>
; CHECK:    xor (M1_NM, 2) [[RES:result.*]](0,0)<1> [[R2]](0,2)<1;1,0> [[R2]](0,0)<1;1,0>

define i64 @fun() {
  %laneId = call i16 @llvm.genx.GenISA.simdLaneId()
  %idX = zext i16 %laneId to i64
  %result = call i64 @llvm.genx.GenISA.WaveAll.i64(i64 %idX, i8 7, i1 true, i32 0)
  ret i64 %result
}

; Function Desc: Accumulate all the active lanes
; Output:
; Arg 0: value
; Arg 1: IGC:WaveOps
; Arg 2: helperLaneMode : 0: not used; 1: helper lanes participatein wave ops, 2: helper lanes do not participate in wave ops.
; Function Attrs: convergent inaccessiblememonly nounwind
declare i64 @llvm.genx.GenISA.WaveAll.i64(i64, i8, i1, i32) #0

; Function Attrs: nounwind readnone
declare i16 @llvm.genx.GenISA.simdLaneId() #3

!igc.functions = !{!1}

!1 = !{i64 ()* @fun, !2}
!2 = !{!3}
!3 = !{!"function_type", i32 0}
