;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2023 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; Checks that EmitVISAPass handles int64 WaveAll umin on DG2.

; REQUIRES: regkeys

; RUN: igc_opt --opaque-pointers -platformdg2 -simd-mode 32 -igc-emit-visa %s -regkey DumpVISAASMToConsole -regkey EnableDebugging| FileCheck %s

; CHECK: .kernel "fun"

@ThreadGroupSize_X = constant i32 1
@ThreadGroupSize_Y = constant i32 1
@ThreadGroupSize_Z = constant i32 1

define i64 @fun() {
  %laneId = call i16 @llvm.genx.GenISA.simdLaneId()
  %idX = zext i16 %laneId to i64
  %result = call i64 @llvm.genx.GenISA.WaveAll.i64(i64 %idX, i8 2, i1 true, i32 0)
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
