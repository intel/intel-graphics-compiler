;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2023 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; Checks that EmitVISAPass emulates int64 WaveClustered xor (cluster size 4) with 32-bit instructions on DG2.

; REQUIRES: regkeys

; RUN: igc_opt --opaque-pointers -platformdg2 -simd-mode 16 -igc-emit-visa %s -regkey DumpVISAASMToConsole -regkey EnableDebugging| FileCheck %s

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
; CHECK:    mov (M1, 16) [[RX0]](0,0)<2> [[X0:idX.*]](0,0)<2;1,0>
; CHECK:    mov (M1, 16) [[RX0]](0,1)<2> [[X0]](0,1)<2;1,0>
; CHECK:    mov (M1_NM, 4) [[RX1:rearrangeSrc_reduceSrc_idX.*]](0,0)<2> [[RX0]](0,0)<4;1,0>
; CHECK:    mov (M1_NM, 4) [[RX1]](0,1)<2> [[RX0]](0,1)<4;1,0>
; CHECK:    mov (M1_NM, 4) [[RX2:rearrangeSrc_reduceSrc_idX.*]](0,0)<2> [[RX0]](0,2)<4;1,0>
; CHECK:    mov (M1_NM, 4) [[RX2]](0,1)<2> [[RX0]](0,3)<4;1,0>
; CHECK:    mov (M3_NM, 4) [[RX1]](1,0)<2> [[RX0]](2,0)<4;1,0>
; CHECK:    mov (M3_NM, 4) [[RX1]](1,1)<2> [[RX0]](2,1)<4;1,0>
; CHECK:    mov (M3_NM, 4) [[RX2]](1,0)<2> [[RX0]](2,2)<4;1,0>
; CHECK:    mov (M3_NM, 4) [[RX2]](1,1)<2> [[RX0]](2,3)<4;1,0>
; CHECK:    xor (M1_NM, 8) [[RX0]](0,0)<2> [[RX1]](0,0)<2;1,0> [[RX2]](0,0)<2;1,0>
; CHECK:    xor (M1_NM, 8) [[RX0]](0,1)<2> [[RX1]](0,1)<2;1,0> [[RX2]](0,1)<2;1,0>
; CHECK:    mov (M1_NM, 4) [[RX5:rearrangeSrc_reduceSrc_idX.*]](0,0)<2> [[RX0]](0,0)<4;1,0>
; CHECK:    mov (M1_NM, 4) [[RX5]](0,1)<2> [[RX0]](0,1)<4;1,0>
; CHECK:    mov (M1_NM, 4) [[RX6:rearrangeSrc_reduceSrc_idX.*]](0,0)<2> [[RX0]](0,2)<4;1,0>
; CHECK:    mov (M1_NM, 4) [[RX6]](0,1)<2> [[RX0]](0,3)<4;1,0>
; CHECK:    xor (M1_NM, 4) [[RES1:result.*]](0,0)<2> [[RX5]](0,0)<2;1,0> [[RX6]](0,0)<2;1,0>
; CHECK:    xor (M1_NM, 4) [[RES1]](0,1)<2> [[RX5]](0,1)<2;1,0> [[RX6]](0,1)<2;1,0>
; CHECK:    mov (M3, 8) [[RES2:result.*]](2,0)<2> [[RES1]](0,4)<2;4,0>
; CHECK:    mov (M3, 8) [[RES2]](2,1)<2> [[RES1]](0,5)<2;4,0>
; CHECK:    mov (M1, 8) [[RES2]](0,0)<2> [[RES1]](0,0)<2;4,0>
; CHECK:    mov (M1, 8) [[RES2]](0,1)<2> [[RES1]](0,1)<2;4,0>

define i64 @fun() {
  %laneId = call i16 @llvm.genx.GenISA.simdLaneId()
  %idX = zext i16 %laneId to i64
  %result = call i64 @llvm.genx.GenISA.WaveClustered.i64(i64 %idX, i8 7, i32 4, i32 0)
  ret i64 %result
}

; Function Desc: Accumulate all active lanes within consecutive input clusters and broadcast the result to associated output clusters. A k-cluster is a sequence of values from k consecutive (not necessarily active) lanes, such that: clusters are disjoint, size value is of 1 <= 2^p <= maxSubgroupSize, p >= 0.
; Output: the result for n-th input cluster is replicated to n-th output cluster
; Arg 0: value
; Arg 1: IGC::WaveOps
; Arg 2: size - must be a compile time constant and assumed > 1
; Arg 3: helperLaneMode : 0: not used; 1: helper lanes participatein wave ops, 2: helper lanes do not participate in wave ops.
; Function Attrs: convergent inaccessiblememonly nounwind
declare i64 @llvm.genx.GenISA.WaveClustered.i64(i64, i8, i32, i32) #0

; Function Attrs: nounwind readnone
declare i16 @llvm.genx.GenISA.simdLaneId() #3

!igc.functions = !{!1}

!1 = !{i64 ()* @fun, !2}
!2 = !{!3}
!3 = !{!"function_type", i32 0}
