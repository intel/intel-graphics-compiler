;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
;
; REQUIRES: regkeys, shader-types
; RUN: igc_opt -inputcs -half-promotion -S %s -o %t.ll
; RUN: FileCheck %s --check-prefix=IR < %t.ll
; RUN: igc_opt -platformPtl -igc-emit-visa %t.ll -inputcs -simd-mode 32 -regkey DumpVISAASMToConsole | FileCheck %s
; RUN: igc_opt -platformNvl -igc-emit-visa %t.ll -inputcs -simd-mode 32 -regkey DumpVISAASMToConsole,UseVISAVarNames=1 | FileCheck %s
;
; Aim: exercise half promotion through the emitted partitioned reduction tree.
; Only active lanes enter; alternating lanes form noncontiguous partitions.
; Each doubling level shuffles a peer value, adds it to the accumulator, and
; selects the result only when the peer partition intersects that block.
; The arithmetic must use promoted float values for the four remaining SIMD32 levels.
; Named captures work with descriptive and numeric vISA variable names.
;
; IR: call float @llvm.genx.GenISA.WavePartitioned.f32(float {{[^,]+}}, i8 9, i32 %ballot, i8 0, i32 0)
;
; CHECK-LABEL: _CSMain_001_partitioned:
; CHECK: and (M1, 32) [[PARTITION:.*]](0,0)<1> [[BALLOT:.*]](0,0)<1;1,0> [[EXEC:.*]](0,0)<0;1,0>
; CHECK-NEXT: mov (M1, 32) [[ACC:.*]](0,0)<1> [[INPUT:.*]](0,0)<1;1,0>
; Adjacent lanes cannot share a partition. The first emitted level
; combines blocks of 2 lanes.
; CHECK: add (M1, 32) [[SUM:.*]](0,0)<1> [[PEER:.*]](0,0)<1;1,0> [[ACC]](0,0)<1;1,0>
; CHECK-NEXT: ([[HAS_PEER:P[0-9]+]]) sel (M1, 32) [[ACC]](0,0)<1> [[SUM]](0,0)<1;1,0> [[ACC]](0,0)<1;1,0>
; Level 3: combine blocks of 4 lanes.
; CHECK: add (M1, 32) [[SUM]](0,0)<1> [[PEER]](0,0)<1;1,0> [[ACC]](0,0)<1;1,0>
; CHECK-NEXT: ([[HAS_PEER:P[0-9]+]]) sel (M1, 32) [[ACC]](0,0)<1> [[SUM]](0,0)<1;1,0> [[ACC]](0,0)<1;1,0>
; Level 4: combine blocks of 8 lanes.
; CHECK: add (M1, 32) [[SUM]](0,0)<1> [[PEER]](0,0)<1;1,0> [[ACC]](0,0)<1;1,0>
; CHECK-NEXT: ([[HAS_PEER:P[0-9]+]]) sel (M1, 32) [[ACC]](0,0)<1> [[SUM]](0,0)<1;1,0> [[ACC]](0,0)<1;1,0>
; Level 5: combine blocks of 16 lanes.
; CHECK: add (M1, 32) [[SUM]](0,0)<1> [[PEER]](0,0)<1;1,0> [[ACC]](0,0)<1;1,0>
; CHECK-NEXT: ([[HAS_PEER:P[0-9]+]]) sel (M1, 32) [[ACC]](0,0)<1> [[SUM]](0,0)<1;1,0> [[ACC]](0,0)<1;1,0>

target datalayout = "e-p:32:32:32-p1:64:64:64-p2:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:32:32-f32:32:32-f64:32:32-v64:32:32-v128:32:32-a0:0:32-n8:16:32-S32"
target triple = "dxil-ms-dx"

@ThreadGroupSize_X = constant i32 32
@ThreadGroupSize_Y = constant i32 1
@ThreadGroupSize_Z = constant i32 1


define void @CSMain(i32 %activeCount, i32 %destination) #0 {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %lane32 = zext i16 %lane to i32
  %parity = and i32 %lane32, 1
  %even = icmp eq i32 %parity, 0
  %ballot = select i1 %even, i32 1431655765, i32 -1431655766
  %active = icmp ult i32 %lane32, %activeCount
  br i1 %active, label %partitioned, label %exit

partitioned:
  %value = add i32 %lane32, 1
  %narrowValue = uitofp i32 %value to half
  %narrowResult = call half @llvm.genx.GenISA.WavePartitioned.f16(half %narrowValue, i8 9, i32 %ballot, i8 0, i32 0)
  %result = fptosi half %narrowResult to i32
  %dst = inttoptr i32 %destination to <4 x float> addrspace(2490369)*
  %offset = shl i32 %lane32, 2
  %stored = insertelement <1 x i32> undef, i32 %result, i32 0
  call void @llvm.genx.GenISA.storerawvector.indexed.p2490369v4f32.v1i32(<4 x float> addrspace(2490369)* %dst, i32 %offset, <1 x i32> %stored, i32 4, i1 false)
  br label %exit

exit:
  ret void
}

declare i16 @llvm.genx.GenISA.simdLaneId() #1
declare half @llvm.genx.GenISA.WavePartitioned.f16(half, i8, i32, i8, i32) #2
declare void @llvm.genx.GenISA.storerawvector.indexed.p2490369v4f32.v1i32(<4 x float> addrspace(2490369)*, i32, <1 x i32>, i32, i1) #3
attributes #0 = { null_pointer_is_valid }
attributes #1 = { nounwind readnone }
attributes #2 = { convergent inaccessiblememonly nounwind }
attributes #3 = { argmemonly nounwind writeonly }

!igc.functions = !{!0}
!IGCMetadata = !{!3}
!0 = !{void (i32, i32)* @CSMain, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
!3 = !{!"ModuleMD", !4}
!4 = !{!"FuncMD", !5, !6}
!5 = !{!"FuncMDMap[0]", void (i32, i32)* @CSMain}
!6 = !{!"FuncMDValue[0]"}
