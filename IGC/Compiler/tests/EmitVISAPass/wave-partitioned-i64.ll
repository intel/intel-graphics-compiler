;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
;
;
; REQUIRES: regkeys, shader-types
; RUN: igc_opt -platformdg2 -igc-emit-visa %s -inputcs -simd-mode 32 -regkey DumpVISAASMToConsole | FileCheck %s
;
; The exclusive i64 scan crosses SIMD16 halves and carries from low to high
; dwords. Both source halves must be captured before the tree level updates.
;
; CHECK: .kernel "CSMain"
; CHECK: .decl [[ACC:partitionValue.*]] v_type=G type=q num_elts=16 align=hword
; CHECK-NEXT: .decl [[ACC_HI:partitionValue.*]] v_type=G type=q num_elts=16 align=hword
; CHECK: .decl [[ACC_DW:.*]] v_type=G type=ud num_elts=32 align=hword alias=<[[ACC]], 0>
; CHECK-NEXT: .decl [[ACC_HI_DW:.*]] v_type=G type=ud num_elts=32 align=hword alias=<[[ACC_HI]], 0>
; CHECK: .decl [[SNAPSHOT:ShuffleTmp.*]] v_type=G type=q num_elts=32 align=hword
; CHECK-NEXT: .decl [[SNAPSHOT_DW:.*]] v_type=G type=ud num_elts=64 align=hword alias=<[[SNAPSHOT]], 0>
;
; Both dwords of both halves are captured before either accumulator changes.
; CHECK: shl (M1, 16) [[OFFSET:.*]](0,0)<1> [[INDEX:.*]](0,0)<16;8,2> 0x3:uw
; CHECK-NEXT: mov (M1, 16) [[SNAPSHOT_DW]](0,0)<2> [[ACC_DW]](0,0)<2;1,0>
; CHECK-NEXT: mov (M1, 16) [[SNAPSHOT_DW]](0,1)<2> [[ACC_DW]](0,1)<2;1,0>
; CHECK-NEXT: mov (M5, 16) [[SNAPSHOT_DW]](4,0)<2> [[ACC_HI_DW]](0,0)<2;1,0>
; CHECK-NEXT: mov (M5, 16) [[SNAPSHOT_DW]](4,1)<2> [[ACC_HI_DW]](0,1)<2;1,0>
; CHECK-NEXT: shl (M5, 16) [[OFFSET_HI:.*]](0,0)<1> [[INDEX_HI:.*]](0,0)<16;8,2> 0x3:uw
; CHECK-NEXT: addr_add (M1, 16) [[ADDR:A[0-9]+]](0)<1> &[[SNAPSHOT]] [[OFFSET]](0,0)<1;1,0>
; CHECK-NEXT: mov (M1, 16) [[PEER:.*]](0,0)<1> r[[[ADDR]](0),0]<1,0>:q
; CHECK-NEXT: addr_add (M5, 16) [[ADDR]](0)<1> &[[SNAPSHOT]] [[OFFSET_HI]](0,0)<1;1,0>
; CHECK-NEXT: mov (M5, 16) [[PEER_HI:.*]](0,0)<1> r[[[ADDR]](0),0]<1,0>:q
;
; Each 8-lane group adds its carry to the high dword, including SIMD16's
; second half. Checking the carry dependency catches accidental 32-bit adds.
; CHECK: addc (M1_NM, 8) [[LOW:.*]](0,0)<1> [[CARRY:.*]](0,0)<1> [[L0:.*]](0,0)<1;1,0> [[L1:.*]](0,0)<1;1,0>
; CHECK-NEXT: add3 (M1_NM, 8) [[HIGH:.*]](0,0)<1> [[CARRY]](0,0)<1;1,0> [[H0:.*]](0,0)<1;1,0> [[H1:.*]](0,0)<1;1,0>
; CHECK-NEXT: addc (M3_NM, 8) [[LOW]](1,0)<1> [[CARRY8:.*]](0,0)<1> [[L0]](1,0)<1;1,0> [[L1]](1,0)<1;1,0>
; CHECK-NEXT: add3 (M3_NM, 8) [[HIGH]](1,0)<1> [[CARRY8]](0,0)<1;1,0> [[H0]](1,0)<1;1,0> [[H1]](1,0)<1;1,0>
; CHECK: ([[HAS_PEER:P[0-9]+]]) sel (M1, 16) [[ACC]](0,0)<1> [[COMBINED:.*]](0,0)<1;1,0> [[ACC]](0,0)<1;1,0>
; CHECK: addc (M5_NM, 8) [[LOW_HI:.*]](0,0)<1> [[CARRY16:.*]](0,0)<1> [[L0_HI:.*]](0,0)<1;1,0> [[L1_HI:.*]](0,0)<1;1,0>
; CHECK-NEXT: add3 (M5_NM, 8) [[HIGH_HI:.*]](0,0)<1> [[CARRY16]](0,0)<1;1,0> [[H0_HI:.*]](0,0)<1;1,0> [[H1_HI:.*]](0,0)<1;1,0>
; CHECK-NEXT: addc (M7_NM, 8) [[LOW_HI]](1,0)<1> [[CARRY24:.*]](0,0)<1> [[L0_HI]](1,0)<1;1,0> [[L1_HI]](1,0)<1;1,0>
; CHECK-NEXT: add3 (M7_NM, 8) [[HIGH_HI]](1,0)<1> [[CARRY24]](0,0)<1;1,0> [[H0_HI]](1,0)<1;1,0> [[H1_HI]](1,0)<1;1,0>
; CHECK: ([[HAS_PEER]]) sel (M5, 16) [[ACC_HI]](0,0)<1> [[COMBINED_HI:.*]](0,0)<1;1,0> [[ACC_HI]](0,0)<1;1,0>
;
; Exclusive scan shifts the final 64-bit prefixes, supplying zero for the
; first member of each partition, and writes both halves of the result.
; CHECK: shl (M1, 16) [[LOWER:.*]](0,0)<1> 0x1:ud [[LANE:.*]](0,0)<1;1,0>
; CHECK-NEXT: add (M1, 16) [[LOWER]](0,0)<1> [[LOWER]](0,0)<1;1,0> 0xffffffff:ud
; CHECK: addr_add (M1, 16) [[LAST_ADDR:A[0-9]+]](0)<1> &[[LAST_SNAPSHOT:.*]] [[LAST_OFFSET:.*]](0,0)<1;1,0>
; CHECK-NEXT: mov (M1, 16) [[PEER]](0,0)<1> r[[[LAST_ADDR]](0),0]<1,0>:q
; CHECK-NEXT: addr_add (M5, 16) [[LAST_ADDR]](0)<1> &[[LAST_SNAPSHOT]] [[LAST_OFFSET_HI:.*]](0,0)<1;1,0>
; CHECK-NEXT: mov (M5, 16) [[PEER_HI]](0,0)<1> r[[[LAST_ADDR]](0),0]<1,0>:q
; CHECK-NEXT: ([[HAS_PEER]]) sel (M1, 16) [[RESULT:.*]](0,0)<1> [[PEER]](0,0)<1;1,0> 0x0:q
; CHECK-NEXT: ([[HAS_PEER]]) sel (M5, 16) [[RESULT_HI:.*]](0,0)<1> [[PEER_HI]](0,0)<1;1,0> 0x0:q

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
  %wide = zext i32 %lane32 to i64
  %value = add i64 %wide, 4294967295
  %result = call i64 @llvm.genx.GenISA.WavePartitioned.i64(i64 %value, i8 0, i32 %ballot, i8 2, i32 0)
  %dst = inttoptr i32 %destination to <4 x float> addrspace(2490369)*
  %offset = shl i32 %lane32, 3
  %stored = insertelement <1 x i64> undef, i64 %result, i32 0
  call void @llvm.genx.GenISA.storerawvector.indexed.p2490369v4f32.v1i64(<4 x float> addrspace(2490369)* %dst, i32 %offset, <1 x i64> %stored, i32 4, i1 false)
  br label %exit

exit:
  ret void
}

declare i16 @llvm.genx.GenISA.simdLaneId() #1
declare i64 @llvm.genx.GenISA.WavePartitioned.i64(i64, i8, i32, i8, i32) #2
declare void @llvm.genx.GenISA.storerawvector.indexed.p2490369v4f32.v1i64(<4 x float> addrspace(2490369)*, i32, <1 x i64>, i32, i1) #3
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
