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
; RUN: igc_opt -platformbmg -igc-emit-visa %s -inputcs -simd-mode 16 -regkey DumpVISAASMToConsole | FileCheck %s --check-prefixes=CHECK,SIMD16 --enable-var-scope
; RUN: igc_opt -platformdg2 -igc-emit-visa %s -inputcs -simd-mode 32 -regkey DumpVISAASMToConsole | FileCheck %s --check-prefixes=CHECK,SIMD32 --enable-var-scope
;
; Exercise facts available during pattern matching without an IR folding pass.
; Full partitions use native scans/reductions. Low 16 known-one bits suffice
; only for SIMD16. Sparse ballots need just the level joining lanes 0 and 4;
; singleton ballots need no peer reads. Assumptions must dominate the use.
; SCEV retains correlations in loop induction and shuffle-index expressions.
; Unknown ballots and indices retain their indirect reads. Lane-dependent
; masks exercise interleaved, clustered and singleton partitions. A partial
; runtime mask can remove members but cannot add peers in excluded blocks.

target datalayout = "e-p:32:32:32-p1:64:64:64-p2:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:32:32-f32:32:32-f64:32:32-v64:32:32-v128:32:32-a0:0:32-n8:16:32-S32"
target triple = "dxil-ms-dx"

@ThreadGroupSize_X = constant i32 32
@ThreadGroupSize_Y = constant i32 1
@ThreadGroupSize_Z = constant i32 1


; CHECK-LABEL: .kernel "full_reduce"
; CHECK-NOT: partitionPeer
; CHECK: add (M1_NM, 4) [[FOUR:.*]](0,0)<1> [[EIGHT:.*]](0,4)<1;1,0> [[EIGHT]](0,0)<1;1,0>
; CHECK-NEXT: add (M1_NM, 2) [[TWO:.*]](0,0)<1> [[FOUR]](0,2)<1;1,0> [[FOUR]](0,0)<1;1,0>
; CHECK-NEXT: add (M1_NM, 1) [[TOTAL:.*]](0,0)<1> [[TWO]](0,0)<0;1,0> [[TWO]](0,1)<0;1,0>
; CHECK-NEXT: mov (M1, 16) [[RESULT:.*]](0,0)<1> [[TOTAL]](0,0)<0;1,0>
; SIMD32-NEXT: mov (M5, 16) [[RESULT_HI:.*]](0,0)<1> [[TOTAL]](0,0)<0;1,0>
; CHECK-NOT: addr_add
define void @full_reduce(i32 %input, i32 %destination) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %lane32 = zext i16 %lane to i32
  %value = add i32 %lane32, 1
  %result = call i32 @llvm.genx.GenISA.WavePartitioned.i32(i32 %value, i8 0, i32 -1, i8 0, i32 0)
  %dst = inttoptr i32 %destination to <4 x float> addrspace(2490369)*
  %offset = shl i32 %lane32, 2
  call void @llvm.genx.GenISA.storeraw.indexed.p2490369v4f32.i32(<4 x float> addrspace(2490369)* %dst, i32 %offset, i32 %result, i32 4, i1 false)
  ret void
}

; CHECK-LABEL: .kernel "assumed_inclusive"
; CHECK-NOT: partitionPeer
; CHECK: mov (M1_NM, 16) [[PREFIX:.*]](0,0)<1> 0x0:d
; CHECK-NEXT: mov (M1, 16) [[PREFIX]](0,0)<1> [[VALUE:.*]](0,0)<1;1,0>
; SIMD32-NEXT: mov (M5_NM, 16) [[PREFIX_HI:.*]](0,0)<1> 0x0:d
; SIMD32-NEXT: mov (M5, 16) [[PREFIX_HI]](0,0)<1> [[VALUE_HI:.*]](0,0)<1;1,0>
; CHECK-NEXT: add ({{M1_NM|M5_NM}}, 8) [[PREFIX]](0,1)<2> [[PREFIX]](0,0)<2;1,0> [[PREFIX]](0,1)<2;1,0>
; CHECK: mov (M1, 16) [[RESULT:.*]](0,0)<1> [[PREFIX]](0,0)<1;1,0>
; SIMD32-NEXT: mov (M5, 16) [[RESULT_HI:.*]](0,0)<1> [[PREFIX_HI]](0,0)<1;1,0>
; CHECK-NOT: addr_add
define void @assumed_inclusive(i32 %input, i32 %destination) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %lane32 = zext i16 %lane to i32
  %value = add i32 %lane32, 1
  %buffer = inttoptr i32 %destination to <4 x float> addrspace(2490369)*
  %load.offset = shl i32 %lane32, 2
  %dynamic = call i32 @llvm.genx.GenISA.ldraw.indexed.i32.p2490369v4f32(<4 x float> addrspace(2490369)* %buffer, i32 %load.offset, i32 4, i1 false)
  %full = icmp eq i32 %dynamic, -1
  call void @llvm.assume(i1 %full)
  %result = call i32 @llvm.genx.GenISA.WavePartitioned.i32(i32 %value, i8 0, i32 %dynamic, i8 1, i32 0)
  %dst = inttoptr i32 %destination to <4 x float> addrspace(2490369)*
  %offset = shl i32 %lane32, 2
  call void @llvm.genx.GenISA.storeraw.indexed.p2490369v4f32.i32(<4 x float> addrspace(2490369)* %dst, i32 %offset, i32 %result, i32 4, i1 false)
  ret void
}

; CHECK-LABEL: .kernel "low_ones_exclusive"
; SIMD16-NOT: partitionPeer
; SIMD16: mov (M1_NM, 1) [[PREFIX:.*]](0,0)<1> 0x0:d
; SIMD16-NEXT: mov (M1_NM, 8) [[PREFIX]](0,1)<1> [[SRC:.*]](0,0)<1;1,0>
; SIMD16: mov (M1, 16) [[RESULT:.*]](0,0)<1> [[PREFIX]](0,0)<1;1,0>
; SIMD16-NOT: addr_add
; Levels 1, 2, 4 and the final exclusive shift retain M1/SIMD16.
; Level 8 trims to M3/M7; level 16 updates only M5.
; SIMD32-COUNT-4: addr_add (M1, 16)
; SIMD32: mov (M5, 16) [[PEER:.*]](0,0)<1> r[[[ADDR:A[0-9]+]](0),0]<1,0>:d
; SIMD32: ([[HAS_PEER:P[0-9]+]]) sel (M5, 16) [[RESULT:.*]](0,0)<1> [[PEER]](0,0)<1;1,0> 0x0:d
; SIMD32-NOT: addr_add
define void @low_ones_exclusive(i32 %input, i32 %destination) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %lane32 = zext i16 %lane to i32
  %value = add i32 %lane32, 1
  %buffer = inttoptr i32 %destination to <4 x float> addrspace(2490369)*
  %load.offset = shl i32 %lane32, 2
  %dynamic = call i32 @llvm.genx.GenISA.ldraw.indexed.i32.p2490369v4f32(<4 x float> addrspace(2490369)* %buffer, i32 %load.offset, i32 4, i1 false)
  %mask = or i32 %dynamic, 65535
  %result = call i32 @llvm.genx.GenISA.WavePartitioned.i32(i32 %value, i8 0, i32 %mask, i8 2, i32 0)
  %dst = inttoptr i32 %destination to <4 x float> addrspace(2490369)*
  %offset = shl i32 %lane32, 2
  call void @llvm.genx.GenISA.storeraw.indexed.p2490369v4f32.i32(<4 x float> addrspace(2490369)* %dst, i32 %offset, i32 %result, i32 4, i1 false)
  ret void
}

; CHECK-LABEL: .kernel "sparse_reduce"
; CHECK-NOT: addr_add
; CHECK: xor (M1, 8) [[BLOCK0:.*]](0,0)<1> [[LANE:.*]](0,0)<1;1,0> 0x4:ud
; CHECK: addr_add (M1, 8) [[ADDR0:A[0-9]+]](0)<1> &[[SNAP0:.*]] [[OFFSET0:.*]](0,0)<1;1,0>
; CHECK-NEXT: mov (M1, 8) [[PEER0:.*]](0,0)<1> r[[[ADDR0]](0),0]<1,0>:d
; CHECK-NEXT: add (M1, 8) [[SUM0:.*]](0,0)<1> [[PEER0]](0,0)<1;1,0> [[ACC0:.*]](0,0)<1;1,0>
; CHECK-NEXT: ([[HAS_PEER0:P[0-9]+]]) sel (M1, 8) [[ACC0]](0,0)<1> [[SUM0]](0,0)<1;1,0> [[ACC0]](0,0)<1;1,0>
; CHECK-NOT: addr_add
define void @sparse_reduce(i32 %input, i32 %destination) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %lane32 = zext i16 %lane to i32
  %value = add i32 %lane32, 1
  %buffer = inttoptr i32 %destination to <4 x float> addrspace(2490369)*
  %load.offset = shl i32 %lane32, 2
  %dynamic = call i32 @llvm.genx.GenISA.ldraw.indexed.i32.p2490369v4f32(<4 x float> addrspace(2490369)* %buffer, i32 %load.offset, i32 4, i1 false)
  %mask = and i32 %dynamic, 17
  %bit = shl i32 1, %lane32
  %member = and i32 %bit, %mask
  %active = icmp ne i32 %member, 0
  br i1 %active, label %partitioned, label %exit
exit:
  ret void
partitioned:
  %result = call i32 @llvm.genx.GenISA.WavePartitioned.i32(i32 %value, i8 0, i32 %mask, i8 0, i32 0)
  %dst = inttoptr i32 %destination to <4 x float> addrspace(2490369)*
  %offset = shl i32 %lane32, 2
  call void @llvm.genx.GenISA.storeraw.indexed.p2490369v4f32.i32(<4 x float> addrspace(2490369)* %dst, i32 %offset, i32 %result, i32 4, i1 false)
  ret void
}

; CHECK-LABEL: .kernel "sparse_inclusive"
; CHECK-NOT: addr_add
; CHECK: and (M1, 8) [[UPPER0:.*]](0,0)<1> [[LANE:.*]](0,0)<1;1,0> 0x4:ud
; CHECK: addr_add (M1, 8) [[ADDR0:A[0-9]+]](0)<1> &[[SNAP0:.*]] [[OFFSET0:.*]](0,0)<1;1,0>
; CHECK-NEXT: mov (M1, 8) [[PEER0:.*]](0,0)<1> r[[[ADDR0]](0),0]<1,0>:d
; CHECK-NEXT: add (M1, 8) [[SUM0:.*]](0,0)<1> [[PEER0]](0,0)<1;1,0> [[ACC0:.*]](0,0)<1;1,0>
; CHECK-NEXT: ([[HAS_PEER0:P[0-9]+]]) sel (M1, 8) [[ACC0]](0,0)<1> [[SUM0]](0,0)<1;1,0> [[ACC0]](0,0)<1;1,0>
; CHECK-NOT: addr_add
define void @sparse_inclusive(i32 %input, i32 %destination) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %lane32 = zext i16 %lane to i32
  %value = add i32 %lane32, 1
  %buffer = inttoptr i32 %destination to <4 x float> addrspace(2490369)*
  %load.offset = shl i32 %lane32, 2
  %dynamic = call i32 @llvm.genx.GenISA.ldraw.indexed.i32.p2490369v4f32(<4 x float> addrspace(2490369)* %buffer, i32 %load.offset, i32 4, i1 false)
  %mask = and i32 %dynamic, 17
  %bit = shl i32 1, %lane32
  %member = and i32 %bit, %mask
  %active = icmp ne i32 %member, 0
  br i1 %active, label %partitioned, label %exit
exit:
  ret void
partitioned:
  %result = call i32 @llvm.genx.GenISA.WavePartitioned.i32(i32 %value, i8 0, i32 %mask, i8 1, i32 0)
  %dst = inttoptr i32 %destination to <4 x float> addrspace(2490369)*
  %offset = shl i32 %lane32, 2
  call void @llvm.genx.GenISA.storeraw.indexed.p2490369v4f32.i32(<4 x float> addrspace(2490369)* %dst, i32 %offset, i32 %result, i32 4, i1 false)
  ret void
}

; CHECK-LABEL: .kernel "sparse_exclusive"
; CHECK-NOT: addr_add
; CHECK: and (M1, 8) [[UPPER0:.*]](0,0)<1> [[LANE:.*]](0,0)<1;1,0> 0x4:ud
; CHECK: addr_add (M1, 8) [[ADDR0:A[0-9]+]](0)<1> &[[SNAP0:.*]] [[OFFSET0:.*]](0,0)<1;1,0>
; CHECK-NEXT: mov (M1, 8) [[PEER0:.*]](0,0)<1> r[[[ADDR0]](0),0]<1,0>:d
; CHECK-NEXT: add (M1, 8) [[SUM0:.*]](0,0)<1> [[PEER0]](0,0)<1;1,0> [[ACC0:.*]](0,0)<1;1,0>
; CHECK-NEXT: ([[HAS_PEER0:P[0-9]+]]) sel (M1, 8) [[ACC0]](0,0)<1> [[SUM0]](0,0)<1;1,0> [[ACC0]](0,0)<1;1,0>
; CHECK: addr_add (M1, 8) [[LAST_ADDR:A[0-9]+]](0)<1> &[[LAST_SNAP:.*]] [[LAST_OFFSET:.*]](0,0)<1;1,0>
; CHECK-NEXT: mov (M1, 8) [[LAST_PEER:.*]](0,0)<1> r[[[LAST_ADDR]](0),0]<1,0>:d
; CHECK-NEXT: ([[HAS_LAST:P[0-9]+]]) sel (M1, 8) [[RESULT:.*]](0,0)<1> [[LAST_PEER]](0,0)<1;1,0> 0x0:d
; CHECK-NOT: addr_add
define void @sparse_exclusive(i32 %input, i32 %destination) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %lane32 = zext i16 %lane to i32
  %value = add i32 %lane32, 1
  %buffer = inttoptr i32 %destination to <4 x float> addrspace(2490369)*
  %load.offset = shl i32 %lane32, 2
  %dynamic = call i32 @llvm.genx.GenISA.ldraw.indexed.i32.p2490369v4f32(<4 x float> addrspace(2490369)* %buffer, i32 %load.offset, i32 4, i1 false)
  %mask = and i32 %dynamic, 17
  %bit = shl i32 1, %lane32
  %member = and i32 %bit, %mask
  %active = icmp ne i32 %member, 0
  br i1 %active, label %partitioned, label %exit
exit:
  ret void
partitioned:
  %result = call i32 @llvm.genx.GenISA.WavePartitioned.i32(i32 %value, i8 0, i32 %mask, i8 2, i32 0)
  %dst = inttoptr i32 %destination to <4 x float> addrspace(2490369)*
  %offset = shl i32 %lane32, 2
  call void @llvm.genx.GenISA.storeraw.indexed.p2490369v4f32.i32(<4 x float> addrspace(2490369)* %dst, i32 %offset, i32 %result, i32 4, i1 false)
  ret void
}

; CHECK-LABEL: .kernel "singleton_reduce"
; CHECK-NOT: partitionPeer
; CHECK: add (M1, 16) [[VALUE:.*]](0,0)<1> [[LANE:.*]](0,0)<1;1,0> 0x1:w
; SIMD32: add (M5, 16) [[VALUE_HI:.*]](0,0)<1> [[LANE_HI:.*]](0,0)<1;1,0> 0x1:w
; CHECK: mov (M1, 16) [[RESULT:.*]](0,0)<1> [[VALUE]](0,0)<1;1,0>
; SIMD32-NEXT: mov (M5, 16) [[RESULT_HI:.*]](0,0)<1> [[VALUE_HI]](0,0)<1;1,0>
; CHECK-NOT: addr_add
define void @singleton_reduce(i32 %input, i32 %destination) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %lane32 = zext i16 %lane to i32
  %value = add i32 %lane32, 1
  %active = icmp eq i32 %lane32, 4
  br i1 %active, label %partitioned, label %exit
exit:
  ret void
partitioned:
  %result = call i32 @llvm.genx.GenISA.WavePartitioned.i32(i32 %value, i8 0, i32 16, i8 0, i32 0)
  %dst = inttoptr i32 %destination to <4 x float> addrspace(2490369)*
  %offset = shl i32 %lane32, 2
  call void @llvm.genx.GenISA.storeraw.indexed.p2490369v4f32.i32(<4 x float> addrspace(2490369)* %dst, i32 %offset, i32 %result, i32 4, i1 false)
  ret void
}

; CHECK-LABEL: .kernel "singleton_inclusive"
; CHECK-NOT: partitionPeer
; CHECK: add (M1, 16) [[VALUE:.*]](0,0)<1> [[LANE:.*]](0,0)<1;1,0> 0x1:w
; SIMD32: add (M5, 16) [[VALUE_HI:.*]](0,0)<1> [[LANE_HI:.*]](0,0)<1;1,0> 0x1:w
; CHECK: mov (M1, 16) [[RESULT:.*]](0,0)<1> [[VALUE]](0,0)<1;1,0>
; SIMD32-NEXT: mov (M5, 16) [[RESULT_HI:.*]](0,0)<1> [[VALUE_HI]](0,0)<1;1,0>
; CHECK-NOT: addr_add
define void @singleton_inclusive(i32 %input, i32 %destination) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %lane32 = zext i16 %lane to i32
  %value = add i32 %lane32, 1
  %active = icmp eq i32 %lane32, 4
  br i1 %active, label %partitioned, label %exit
exit:
  ret void
partitioned:
  %result = call i32 @llvm.genx.GenISA.WavePartitioned.i32(i32 %value, i8 0, i32 16, i8 1, i32 0)
  %dst = inttoptr i32 %destination to <4 x float> addrspace(2490369)*
  %offset = shl i32 %lane32, 2
  call void @llvm.genx.GenISA.storeraw.indexed.p2490369v4f32.i32(<4 x float> addrspace(2490369)* %dst, i32 %offset, i32 %result, i32 4, i1 false)
  ret void
}

; CHECK-LABEL: .kernel "singleton_exclusive"
; CHECK-NOT: partitionPeer
; CHECK: mov (M1, 16) [[RESULT:.*]](0,0)<1> 0x0:d
; SIMD32-NEXT: mov (M5, 16) [[RESULT_HI:.*]](0,0)<1> 0x0:d
; CHECK-NOT: addr_add
define void @singleton_exclusive(i32 %input, i32 %destination) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %lane32 = zext i16 %lane to i32
  %value = add i32 %lane32, 1
  %active = icmp eq i32 %lane32, 4
  br i1 %active, label %partitioned, label %exit
exit:
  ret void
partitioned:
  %result = call i32 @llvm.genx.GenISA.WavePartitioned.i32(i32 %value, i8 0, i32 16, i8 2, i32 0)
  %dst = inttoptr i32 %destination to <4 x float> addrspace(2490369)*
  %offset = shl i32 %lane32, 2
  call void @llvm.genx.GenISA.storeraw.indexed.p2490369v4f32.i32(<4 x float> addrspace(2490369)* %dst, i32 %offset, i32 %result, i32 4, i1 false)
  ret void
}

; CHECK-LABEL: .kernel "scev_full"
; CHECK-NOT: partitionPeer
; CHECK: add (M1_NM, 4) [[FOUR:.*]](0,0)<1> [[EIGHT:.*]](0,4)<1;1,0> [[EIGHT]](0,0)<1;1,0>
; CHECK-NEXT: add (M1_NM, 2) [[TWO:.*]](0,0)<1> [[FOUR]](0,2)<1;1,0> [[FOUR]](0,0)<1;1,0>
; CHECK-NEXT: add (M1_NM, 1) [[TOTAL:.*]](0,0)<1> [[TWO]](0,0)<0;1,0> [[TWO]](0,1)<0;1,0>
; CHECK-NEXT: mov (M1, 16) [[RESULT:.*]](0,0)<1> [[TOTAL]](0,0)<0;1,0>
; SIMD32-NEXT: mov (M5, 16) [[RESULT_HI:.*]](0,0)<1> [[TOTAL]](0,0)<0;1,0>
; CHECK-NOT: addr_add
define void @scev_full(i32 %input, i32 %destination) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %lane32 = zext i16 %lane to i32
  %value = add i32 %lane32, 1
  br label %loop
loop:
  %i = phi i32 [ 0, %entry ], [ %next, %loop ]
  %next = add i32 %i, 1
  %mask = sub i32 %i, %next
  %result = call i32 @llvm.genx.GenISA.WavePartitioned.i32(i32 %value, i8 0, i32 %mask, i8 0, i32 0)
  %again = icmp ult i32 %next, %input
  br i1 %again, label %loop, label %done
done:
  %dst = inttoptr i32 %destination to <4 x float> addrspace(2490369)*
  %offset = shl i32 %lane32, 2
  call void @llvm.genx.GenISA.storeraw.indexed.p2490369v4f32.i32(<4 x float> addrspace(2490369)* %dst, i32 %offset, i32 %result, i32 4, i1 false)
  ret void
}

; CHECK-LABEL: .kernel "unknown_ballot"
; CHECK-NOT: addr_add
; CHECK: xor (M1, 16) [[BLOCK0:.*]](0,0)<1> [[LANE:.*]](0,0)<1;1,0> 0x1:ud
; CHECK: addr_add (M1, 16) [[ADDR0:A[0-9]+]](0)<1> &[[SNAP0:.*]] [[OFFSET0:.*]](0,0)<1;1,0>
; CHECK-NEXT: mov (M1, 16) [[PEER0:.*]](0,0)<1> r[[[ADDR0]](0),0]<1,0>:d
; SIMD32-NEXT: addr_add (M5, 16) [[ADDR0]](0)<1> &[[SNAP0]] [[OFFSET_HI0:.*]](0,0)<1;1,0>
; SIMD32-NEXT: mov (M5, 16) [[PEER_HI0:.*]](0,0)<1> r[[[ADDR0]](0),0]<1,0>:d
; CHECK-NEXT: add (M1, 16) [[SUM0:.*]](0,0)<1> [[PEER0]](0,0)<1;1,0> [[ACC0:.*]](0,0)<1;1,0>
; CHECK-NEXT: ([[HAS_PEER0:P[0-9]+]]) sel (M1, 16) [[ACC0]](0,0)<1> [[SUM0]](0,0)<1;1,0> [[ACC0]](0,0)<1;1,0>
; CHECK-NOT: addr_add
; CHECK: xor (M1, 16) [[BLOCK1:.*]](0,0)<1> [[LANE:.*]](0,0)<1;1,0> 0x2:ud
; CHECK: addr_add (M1, 16) [[ADDR1:A[0-9]+]](0)<1> &[[SNAP1:.*]] [[OFFSET1:.*]](0,0)<1;1,0>
; CHECK-NEXT: mov (M1, 16) [[PEER1:.*]](0,0)<1> r[[[ADDR1]](0),0]<1,0>:d
; SIMD32-NEXT: addr_add (M5, 16) [[ADDR1]](0)<1> &[[SNAP1]] [[OFFSET_HI1:.*]](0,0)<1;1,0>
; SIMD32-NEXT: mov (M5, 16) [[PEER_HI1:.*]](0,0)<1> r[[[ADDR1]](0),0]<1,0>:d
; CHECK-NEXT: add (M1, 16) [[SUM1:.*]](0,0)<1> [[PEER1]](0,0)<1;1,0> [[ACC1:.*]](0,0)<1;1,0>
; CHECK-NEXT: ([[HAS_PEER1:P[0-9]+]]) sel (M1, 16) [[ACC1]](0,0)<1> [[SUM1]](0,0)<1;1,0> [[ACC1]](0,0)<1;1,0>
; CHECK-NOT: addr_add
; CHECK: xor (M1, 16) [[BLOCK2:.*]](0,0)<1> [[LANE:.*]](0,0)<1;1,0> 0x4:ud
; CHECK: addr_add (M1, 16) [[ADDR2:A[0-9]+]](0)<1> &[[SNAP2:.*]] [[OFFSET2:.*]](0,0)<1;1,0>
; CHECK-NEXT: mov (M1, 16) [[PEER2:.*]](0,0)<1> r[[[ADDR2]](0),0]<1,0>:d
; SIMD32-NEXT: addr_add (M5, 16) [[ADDR2]](0)<1> &[[SNAP2]] [[OFFSET_HI2:.*]](0,0)<1;1,0>
; SIMD32-NEXT: mov (M5, 16) [[PEER_HI2:.*]](0,0)<1> r[[[ADDR2]](0),0]<1,0>:d
; CHECK-NEXT: add (M1, 16) [[SUM2:.*]](0,0)<1> [[PEER2]](0,0)<1;1,0> [[ACC2:.*]](0,0)<1;1,0>
; CHECK-NEXT: ([[HAS_PEER2:P[0-9]+]]) sel (M1, 16) [[ACC2]](0,0)<1> [[SUM2]](0,0)<1;1,0> [[ACC2]](0,0)<1;1,0>
; CHECK-NOT: addr_add
; CHECK: xor (M1, 16) [[BLOCK3:.*]](0,0)<1> [[LANE:.*]](0,0)<1;1,0> 0x8:ud
; CHECK: addr_add (M1, 16) [[ADDR3:A[0-9]+]](0)<1> &[[SNAP3:.*]] [[OFFSET3:.*]](0,0)<1;1,0>
; CHECK-NEXT: mov (M1, 16) [[PEER3:.*]](0,0)<1> r[[[ADDR3]](0),0]<1,0>:d
; SIMD32-NEXT: addr_add (M5, 16) [[ADDR3]](0)<1> &[[SNAP3]] [[OFFSET_HI3:.*]](0,0)<1;1,0>
; SIMD32-NEXT: mov (M5, 16) [[PEER_HI3:.*]](0,0)<1> r[[[ADDR3]](0),0]<1,0>:d
; CHECK-NEXT: add (M1, 16) [[SUM3:.*]](0,0)<1> [[PEER3]](0,0)<1;1,0> [[ACC3:.*]](0,0)<1;1,0>
; CHECK-NEXT: ([[HAS_PEER3:P[0-9]+]]) sel (M1, 16) [[ACC3]](0,0)<1> [[SUM3]](0,0)<1;1,0> [[ACC3]](0,0)<1;1,0>
; CHECK-NOT: addr_add
; SIMD32: xor (M1, 16) [[BLOCK4:.*]](0,0)<1> [[LANE:.*]](0,0)<1;1,0> 0x10:ud
; SIMD32: addr_add (M1, 16) [[ADDR4:A[0-9]+]](0)<1> &[[SNAP4:.*]] [[OFFSET4:.*]](0,0)<1;1,0>
; SIMD32-NEXT: mov (M1, 16) [[PEER4:.*]](0,0)<1> r[[[ADDR4]](0),0]<1,0>:d
; SIMD32-NEXT: addr_add (M5, 16) [[ADDR4]](0)<1> &[[SNAP4]] [[OFFSET_HI4:.*]](0,0)<1;1,0>
; SIMD32-NEXT: mov (M5, 16) [[PEER_HI4:.*]](0,0)<1> r[[[ADDR4]](0),0]<1,0>:d
; SIMD32-NEXT: add (M1, 16) [[SUM4:.*]](0,0)<1> [[PEER4]](0,0)<1;1,0> [[ACC4:.*]](0,0)<1;1,0>
; SIMD32-NEXT: ([[HAS_PEER4:P[0-9]+]]) sel (M1, 16) [[ACC4]](0,0)<1> [[SUM4]](0,0)<1;1,0> [[ACC4]](0,0)<1;1,0>
; SIMD32-NOT: addr_add
define void @unknown_ballot(i32 %input, i32 %destination) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %lane32 = zext i16 %lane to i32
  %value = add i32 %lane32, 1
  %buffer = inttoptr i32 %destination to <4 x float> addrspace(2490369)*
  %load.offset = shl i32 %lane32, 2
  %dynamic = call i32 @llvm.genx.GenISA.ldraw.indexed.i32.p2490369v4f32(<4 x float> addrspace(2490369)* %buffer, i32 %load.offset, i32 4, i1 false)
  %result = call i32 @llvm.genx.GenISA.WavePartitioned.i32(i32 %value, i8 0, i32 %dynamic, i8 0, i32 0)
  %dst = inttoptr i32 %destination to <4 x float> addrspace(2490369)*
  %offset = shl i32 %lane32, 2
  call void @llvm.genx.GenISA.storeraw.indexed.p2490369v4f32.i32(<4 x float> addrspace(2490369)* %dst, i32 %offset, i32 %result, i32 4, i1 false)
  ret void
}

; CHECK-LABEL: .kernel "nondominating_assume"
; CHECK-NOT: addr_add
; CHECK: xor (M1, 16) [[BLOCK0:.*]](0,0)<1> [[LANE:.*]](0,0)<1;1,0> 0x1:ud
; CHECK: addr_add (M1, 16) [[ADDR0:A[0-9]+]](0)<1> &[[SNAP0:.*]] [[OFFSET0:.*]](0,0)<1;1,0>
; CHECK-NEXT: mov (M1, 16) [[PEER0:.*]](0,0)<1> r[[[ADDR0]](0),0]<1,0>:d
; SIMD32-NEXT: addr_add (M5, 16) [[ADDR0]](0)<1> &[[SNAP0]] [[OFFSET_HI0:.*]](0,0)<1;1,0>
; SIMD32-NEXT: mov (M5, 16) [[PEER_HI0:.*]](0,0)<1> r[[[ADDR0]](0),0]<1,0>:d
; CHECK-NEXT: add (M1, 16) [[SUM0:.*]](0,0)<1> [[PEER0]](0,0)<1;1,0> [[ACC0:.*]](0,0)<1;1,0>
; CHECK-NEXT: ([[HAS_PEER0:P[0-9]+]]) sel (M1, 16) [[ACC0]](0,0)<1> [[SUM0]](0,0)<1;1,0> [[ACC0]](0,0)<1;1,0>
; CHECK-NOT: addr_add
; CHECK: xor (M1, 16) [[BLOCK1:.*]](0,0)<1> [[LANE:.*]](0,0)<1;1,0> 0x2:ud
; CHECK: addr_add (M1, 16) [[ADDR1:A[0-9]+]](0)<1> &[[SNAP1:.*]] [[OFFSET1:.*]](0,0)<1;1,0>
; CHECK-NEXT: mov (M1, 16) [[PEER1:.*]](0,0)<1> r[[[ADDR1]](0),0]<1,0>:d
; SIMD32-NEXT: addr_add (M5, 16) [[ADDR1]](0)<1> &[[SNAP1]] [[OFFSET_HI1:.*]](0,0)<1;1,0>
; SIMD32-NEXT: mov (M5, 16) [[PEER_HI1:.*]](0,0)<1> r[[[ADDR1]](0),0]<1,0>:d
; CHECK-NEXT: add (M1, 16) [[SUM1:.*]](0,0)<1> [[PEER1]](0,0)<1;1,0> [[ACC1:.*]](0,0)<1;1,0>
; CHECK-NEXT: ([[HAS_PEER1:P[0-9]+]]) sel (M1, 16) [[ACC1]](0,0)<1> [[SUM1]](0,0)<1;1,0> [[ACC1]](0,0)<1;1,0>
; CHECK-NOT: addr_add
; CHECK: xor (M1, 16) [[BLOCK2:.*]](0,0)<1> [[LANE:.*]](0,0)<1;1,0> 0x4:ud
; CHECK: addr_add (M1, 16) [[ADDR2:A[0-9]+]](0)<1> &[[SNAP2:.*]] [[OFFSET2:.*]](0,0)<1;1,0>
; CHECK-NEXT: mov (M1, 16) [[PEER2:.*]](0,0)<1> r[[[ADDR2]](0),0]<1,0>:d
; SIMD32-NEXT: addr_add (M5, 16) [[ADDR2]](0)<1> &[[SNAP2]] [[OFFSET_HI2:.*]](0,0)<1;1,0>
; SIMD32-NEXT: mov (M5, 16) [[PEER_HI2:.*]](0,0)<1> r[[[ADDR2]](0),0]<1,0>:d
; CHECK-NEXT: add (M1, 16) [[SUM2:.*]](0,0)<1> [[PEER2]](0,0)<1;1,0> [[ACC2:.*]](0,0)<1;1,0>
; CHECK-NEXT: ([[HAS_PEER2:P[0-9]+]]) sel (M1, 16) [[ACC2]](0,0)<1> [[SUM2]](0,0)<1;1,0> [[ACC2]](0,0)<1;1,0>
; CHECK-NOT: addr_add
; CHECK: xor (M1, 16) [[BLOCK3:.*]](0,0)<1> [[LANE:.*]](0,0)<1;1,0> 0x8:ud
; CHECK: addr_add (M1, 16) [[ADDR3:A[0-9]+]](0)<1> &[[SNAP3:.*]] [[OFFSET3:.*]](0,0)<1;1,0>
; CHECK-NEXT: mov (M1, 16) [[PEER3:.*]](0,0)<1> r[[[ADDR3]](0),0]<1,0>:d
; SIMD32-NEXT: addr_add (M5, 16) [[ADDR3]](0)<1> &[[SNAP3]] [[OFFSET_HI3:.*]](0,0)<1;1,0>
; SIMD32-NEXT: mov (M5, 16) [[PEER_HI3:.*]](0,0)<1> r[[[ADDR3]](0),0]<1,0>:d
; CHECK-NEXT: add (M1, 16) [[SUM3:.*]](0,0)<1> [[PEER3]](0,0)<1;1,0> [[ACC3:.*]](0,0)<1;1,0>
; CHECK-NEXT: ([[HAS_PEER3:P[0-9]+]]) sel (M1, 16) [[ACC3]](0,0)<1> [[SUM3]](0,0)<1;1,0> [[ACC3]](0,0)<1;1,0>
; CHECK-NOT: addr_add
; SIMD32: xor (M1, 16) [[BLOCK4:.*]](0,0)<1> [[LANE:.*]](0,0)<1;1,0> 0x10:ud
; SIMD32: addr_add (M1, 16) [[ADDR4:A[0-9]+]](0)<1> &[[SNAP4:.*]] [[OFFSET4:.*]](0,0)<1;1,0>
; SIMD32-NEXT: mov (M1, 16) [[PEER4:.*]](0,0)<1> r[[[ADDR4]](0),0]<1,0>:d
; SIMD32-NEXT: addr_add (M5, 16) [[ADDR4]](0)<1> &[[SNAP4]] [[OFFSET_HI4:.*]](0,0)<1;1,0>
; SIMD32-NEXT: mov (M5, 16) [[PEER_HI4:.*]](0,0)<1> r[[[ADDR4]](0),0]<1,0>:d
; SIMD32-NEXT: add (M1, 16) [[SUM4:.*]](0,0)<1> [[PEER4]](0,0)<1;1,0> [[ACC4:.*]](0,0)<1;1,0>
; SIMD32-NEXT: ([[HAS_PEER4:P[0-9]+]]) sel (M1, 16) [[ACC4]](0,0)<1> [[SUM4]](0,0)<1;1,0> [[ACC4]](0,0)<1;1,0>
; SIMD32-NOT: addr_add
define void @nondominating_assume(i32 %input, i32 %destination) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %lane32 = zext i16 %lane to i32
  %value = add i32 %lane32, 1
  %buffer = inttoptr i32 %destination to <4 x float> addrspace(2490369)*
  %load.offset = shl i32 %lane32, 2
  %dynamic = call i32 @llvm.genx.GenISA.ldraw.indexed.i32.p2490369v4f32(<4 x float> addrspace(2490369)* %buffer, i32 %load.offset, i32 4, i1 false)
  %choose = icmp ult i32 %lane32, 8
  br i1 %choose, label %assume, label %join
assume:
  %full = icmp eq i32 %dynamic, -1
  call void @llvm.assume(i1 %full)
  br label %join
join:
  %result = call i32 @llvm.genx.GenISA.WavePartitioned.i32(i32 %value, i8 0, i32 %dynamic, i8 0, i32 0)
  %dst = inttoptr i32 %destination to <4 x float> addrspace(2490369)*
  %offset = shl i32 %lane32, 2
  call void @llvm.genx.GenISA.storeraw.indexed.p2490369v4f32.i32(<4 x float> addrspace(2490369)* %dst, i32 %offset, i32 %result, i32 4, i1 false)
  ret void
}

; CHECK-LABEL: .kernel "assumed_shuffle"
; CHECK-NOT: addr_add
; CHECK: mov (M1_NM, 1) [[RESULT:.*]](0,0)<1> [[SRC:.*]](0,4)<0;1,0>
; CHECK: mov (M1, 16) [[BROADCAST:.*]](0,0)<1> [[RESULT]](0,0)<0;1,0>
; SIMD32: mov (M5, 16) [[BROADCAST_HI:.*]](0,0)<1> [[RESULT]](0,0)<0;1,0>
; CHECK-NOT: addr_add
define void @assumed_shuffle(i32 %input, i32 %destination) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %lane32 = zext i16 %lane to i32
  %value = add i32 %lane32, 1
  %fixed = icmp eq i32 %input, 4
  call void @llvm.assume(i1 %fixed)
  %result = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %value, i32 %input, i32 0)
  %dst = inttoptr i32 %destination to <4 x float> addrspace(2490369)*
  %offset = shl i32 %lane32, 2
  call void @llvm.genx.GenISA.storeraw.indexed.p2490369v4f32.i32(<4 x float> addrspace(2490369)* %dst, i32 %offset, i32 %result, i32 4, i1 false)
  ret void
}

; CHECK-LABEL: .kernel "scev_shuffle"
; CHECK-NOT: addr_add
; CHECK: mov (M1_NM, 1) [[RESULT:.*]](0,0)<1> [[SRC:.*]](0,5)<0;1,0>
; CHECK: mov (M1, 16) [[BROADCAST:.*]](0,0)<1> [[RESULT]](0,0)<0;1,0>
; SIMD32: mov (M5, 16) [[BROADCAST_HI:.*]](0,0)<1> [[RESULT]](0,0)<0;1,0>
; CHECK-NOT: addr_add
define void @scev_shuffle(i32 %input, i32 %destination) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %lane32 = zext i16 %lane to i32
  %value = add i32 %lane32, 1
  %plus = add i32 %input, 5
  %channel = sub i32 %plus, %input
  %result = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %value, i32 %channel, i32 0)
  %dst = inttoptr i32 %destination to <4 x float> addrspace(2490369)*
  %offset = shl i32 %lane32, 2
  call void @llvm.genx.GenISA.storeraw.indexed.p2490369v4f32.i32(<4 x float> addrspace(2490369)* %dst, i32 %offset, i32 %result, i32 4, i1 false)
  ret void
}

; CHECK-LABEL: .kernel "unknown_shuffle"
; CHECK: addr_add (M1_NM, 1) [[ADDR:A[0-9]+]](0)<1> &[[SRC:.*]] [[OFFSET:.*]](0,0)<0;1,0>
; CHECK-NEXT: mov (M1_NM, 1) [[RESULT:.*]](0,0)<1> r[[[ADDR]](0),0]<0;1,0>:d
define void @unknown_shuffle(i32 %input, i32 %destination) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %lane32 = zext i16 %lane to i32
  %value = add i32 %lane32, 1
  %result = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %value, i32 %input, i32 0)
  %dst = inttoptr i32 %destination to <4 x float> addrspace(2490369)*
  %offset = shl i32 %lane32, 2
  call void @llvm.genx.GenISA.storeraw.indexed.p2490369v4f32.i32(<4 x float> addrspace(2490369)* %dst, i32 %offset, i32 %result, i32 4, i1 false)
  ret void
}

; CHECK-LABEL: .kernel "lane_interleaved"
; CHECK-NOT: addr_add
; CHECK: xor (M1, 16) [[BLOCK0:.*]](0,0)<1> [[LANE:.*]](0,0)<1;1,0> 0x4:ud
; CHECK: addr_add (M1, 16) [[ADDR0:A[0-9]+]](0)<1> &[[SNAP0:.*]] [[OFFSET0:.*]](0,0)<1;1,0>
; CHECK-NEXT: mov (M1, 16) [[PEER0:.*]](0,0)<1> r[[[ADDR0]](0),0]<1,0>:d
; SIMD32-NEXT: addr_add (M5, 16) [[ADDR0]](0)<1> &[[SNAP0]] [[OFFSET_HI0:.*]](0,0)<1;1,0>
; SIMD32-NEXT: mov (M5, 16) [[PEER_HI0:.*]](0,0)<1> r[[[ADDR0]](0),0]<1,0>:d
; CHECK-NEXT: add (M1, 16) [[SUM0:.*]](0,0)<1> [[PEER0]](0,0)<1;1,0> [[ACC0:.*]](0,0)<1;1,0>
; CHECK-NEXT: ([[HAS_PEER0:P[0-9]+]]) sel (M1, 16) [[ACC0]](0,0)<1> [[SUM0]](0,0)<1;1,0> [[ACC0]](0,0)<1;1,0>
; CHECK-NOT: addr_add
; CHECK: xor (M1, 16) [[BLOCK1:.*]](0,0)<1> [[LANE:.*]](0,0)<1;1,0> 0x8:ud
; CHECK: addr_add (M1, 16) [[ADDR1:A[0-9]+]](0)<1> &[[SNAP1:.*]] [[OFFSET1:.*]](0,0)<1;1,0>
; CHECK-NEXT: mov (M1, 16) [[PEER1:.*]](0,0)<1> r[[[ADDR1]](0),0]<1,0>:d
; SIMD32-NEXT: addr_add (M5, 16) [[ADDR1]](0)<1> &[[SNAP1]] [[OFFSET_HI1:.*]](0,0)<1;1,0>
; SIMD32-NEXT: mov (M5, 16) [[PEER_HI1:.*]](0,0)<1> r[[[ADDR1]](0),0]<1,0>:d
; CHECK-NEXT: add (M1, 16) [[SUM1:.*]](0,0)<1> [[PEER1]](0,0)<1;1,0> [[ACC1:.*]](0,0)<1;1,0>
; CHECK-NEXT: ([[HAS_PEER1:P[0-9]+]]) sel (M1, 16) [[ACC1]](0,0)<1> [[SUM1]](0,0)<1;1,0> [[ACC1]](0,0)<1;1,0>
; CHECK-NOT: addr_add
; SIMD32: xor (M1, 16) [[BLOCK2:.*]](0,0)<1> [[LANE:.*]](0,0)<1;1,0> 0x10:ud
; SIMD32: addr_add (M1, 16) [[ADDR2:A[0-9]+]](0)<1> &[[SNAP2:.*]] [[OFFSET2:.*]](0,0)<1;1,0>
; SIMD32-NEXT: mov (M1, 16) [[PEER2:.*]](0,0)<1> r[[[ADDR2]](0),0]<1,0>:d
; SIMD32-NEXT: addr_add (M5, 16) [[ADDR2]](0)<1> &[[SNAP2]] [[OFFSET_HI2:.*]](0,0)<1;1,0>
; SIMD32-NEXT: mov (M5, 16) [[PEER_HI2:.*]](0,0)<1> r[[[ADDR2]](0),0]<1,0>:d
; SIMD32-NEXT: add (M1, 16) [[SUM2:.*]](0,0)<1> [[PEER2]](0,0)<1;1,0> [[ACC2:.*]](0,0)<1;1,0>
; SIMD32-NEXT: ([[HAS_PEER2:P[0-9]+]]) sel (M1, 16) [[ACC2]](0,0)<1> [[SUM2]](0,0)<1;1,0> [[ACC2]](0,0)<1;1,0>
; SIMD32-NOT: addr_add
define void @lane_interleaved(i32 %input, i32 %destination) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %lane32 = zext i16 %lane to i32
  %value = add i32 %lane32, 1
  %group = and i32 %lane32, 3
  %mask = shl i32 286331153, %group
  %result = call i32 @llvm.genx.GenISA.WavePartitioned.i32(i32 %value, i8 0, i32 %mask, i8 0, i32 0)
  %dst = inttoptr i32 %destination to <4 x float> addrspace(2490369)*
  %offset = shl i32 %lane32, 2
  call void @llvm.genx.GenISA.storeraw.indexed.p2490369v4f32.i32(<4 x float> addrspace(2490369)* %dst, i32 %offset, i32 %result, i32 4, i1 false)
  ret void
}

; CHECK-LABEL: .kernel "uniform_ballot"
; CHECK-NOT: partitionPeer
; CHECK: add (M1_NM, 4) [[FOUR:.*]](0,0)<1> [[EIGHT:.*]](0,4)<1;1,0> [[EIGHT]](0,0)<1;1,0>
; CHECK-NEXT: add (M1_NM, 2) [[TWO:.*]](0,0)<1> [[FOUR]](0,2)<1;1,0> [[FOUR]](0,0)<1;1,0>
; CHECK-NEXT: add (M1_NM, 1) [[TOTAL:.*]](0,0)<1> [[TWO]](0,0)<0;1,0> [[TWO]](0,1)<0;1,0>
; CHECK-NEXT: mov (M1, 16) [[RESULT:.*]](0,0)<1> [[TOTAL]](0,0)<0;1,0>
; SIMD32-NEXT: mov (M5, 16) [[RESULT_HI:.*]](0,0)<1> [[TOTAL]](0,0)<0;1,0>
; CHECK-NOT: addr_add
define void @uniform_ballot(i32 %input, i32 %destination) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %lane32 = zext i16 %lane to i32
  %value = add i32 %lane32, 1
  %bit = shl i32 1, %lane32
  %member = and i32 %bit, %input
  %active = icmp ne i32 %member, 0
  br i1 %active, label %partitioned, label %exit
exit:
  ret void
partitioned:
  %result = call i32 @llvm.genx.GenISA.WavePartitioned.i32(i32 %value, i8 0, i32 %input, i8 0, i32 0)
  %dst = inttoptr i32 %destination to <4 x float> addrspace(2490369)*
  %offset = shl i32 %lane32, 2
  call void @llvm.genx.GenISA.storeraw.indexed.p2490369v4f32.i32(<4 x float> addrspace(2490369)* %dst, i32 %offset, i32 %result, i32 4, i1 false)
  ret void
}

; CHECK-LABEL: .kernel "divergent_match"
; CHECK: _divergent_match_002_matched:
; CHECK-NOT: addr_add
; CHECK: xor (M1, 16) [[BLOCK0:.*]](0,0)<1> [[LANE:.*]](0,0)<1;1,0> 0x1:ud
; CHECK: addr_add (M1, 16) [[ADDR0:A[0-9]+]](0)<1> &[[SNAP0:.*]] [[OFFSET0:.*]](0,0)<1;1,0>
; CHECK-NEXT: mov (M1, 16) [[PEER0:.*]](0,0)<1> r[[[ADDR0]](0),0]<1,0>:d
; SIMD32-NEXT: addr_add (M5, 16) [[ADDR0]](0)<1> &[[SNAP0]] [[OFFSET_HI0:.*]](0,0)<1;1,0>
; SIMD32-NEXT: mov (M5, 16) [[PEER_HI0:.*]](0,0)<1> r[[[ADDR0]](0),0]<1,0>:d
; CHECK-NEXT: add (M1, 16) [[SUM0:.*]](0,0)<1> [[PEER0]](0,0)<1;1,0> [[ACC0:.*]](0,0)<1;1,0>
; CHECK-NEXT: ([[HAS_PEER0:P[0-9]+]]) sel (M1, 16) [[ACC0]](0,0)<1> [[SUM0]](0,0)<1;1,0> [[ACC0]](0,0)<1;1,0>
; CHECK-NOT: addr_add
; CHECK: xor (M1, 16) [[BLOCK1:.*]](0,0)<1> [[LANE:.*]](0,0)<1;1,0> 0x2:ud
; CHECK: addr_add (M1, 16) [[ADDR1:A[0-9]+]](0)<1> &[[SNAP1:.*]] [[OFFSET1:.*]](0,0)<1;1,0>
; CHECK-NEXT: mov (M1, 16) [[PEER1:.*]](0,0)<1> r[[[ADDR1]](0),0]<1,0>:d
; SIMD32-NEXT: addr_add (M5, 16) [[ADDR1]](0)<1> &[[SNAP1]] [[OFFSET_HI1:.*]](0,0)<1;1,0>
; SIMD32-NEXT: mov (M5, 16) [[PEER_HI1:.*]](0,0)<1> r[[[ADDR1]](0),0]<1,0>:d
; CHECK-NEXT: add (M1, 16) [[SUM1:.*]](0,0)<1> [[PEER1]](0,0)<1;1,0> [[ACC1:.*]](0,0)<1;1,0>
; CHECK-NEXT: ([[HAS_PEER1:P[0-9]+]]) sel (M1, 16) [[ACC1]](0,0)<1> [[SUM1]](0,0)<1;1,0> [[ACC1]](0,0)<1;1,0>
; CHECK-NOT: addr_add
; CHECK: xor (M1, 16) [[BLOCK2:.*]](0,0)<1> [[LANE:.*]](0,0)<1;1,0> 0x4:ud
; CHECK: addr_add (M1, 16) [[ADDR2:A[0-9]+]](0)<1> &[[SNAP2:.*]] [[OFFSET2:.*]](0,0)<1;1,0>
; CHECK-NEXT: mov (M1, 16) [[PEER2:.*]](0,0)<1> r[[[ADDR2]](0),0]<1,0>:d
; SIMD32-NEXT: addr_add (M5, 16) [[ADDR2]](0)<1> &[[SNAP2]] [[OFFSET_HI2:.*]](0,0)<1;1,0>
; SIMD32-NEXT: mov (M5, 16) [[PEER_HI2:.*]](0,0)<1> r[[[ADDR2]](0),0]<1,0>:d
; CHECK-NEXT: add (M1, 16) [[SUM2:.*]](0,0)<1> [[PEER2]](0,0)<1;1,0> [[ACC2:.*]](0,0)<1;1,0>
; CHECK-NEXT: ([[HAS_PEER2:P[0-9]+]]) sel (M1, 16) [[ACC2]](0,0)<1> [[SUM2]](0,0)<1;1,0> [[ACC2]](0,0)<1;1,0>
; CHECK-NOT: addr_add
; CHECK: xor (M1, 16) [[BLOCK3:.*]](0,0)<1> [[LANE:.*]](0,0)<1;1,0> 0x8:ud
; CHECK: addr_add (M1, 16) [[ADDR3:A[0-9]+]](0)<1> &[[SNAP3:.*]] [[OFFSET3:.*]](0,0)<1;1,0>
; CHECK-NEXT: mov (M1, 16) [[PEER3:.*]](0,0)<1> r[[[ADDR3]](0),0]<1,0>:d
; SIMD32-NEXT: addr_add (M5, 16) [[ADDR3]](0)<1> &[[SNAP3]] [[OFFSET_HI3:.*]](0,0)<1;1,0>
; SIMD32-NEXT: mov (M5, 16) [[PEER_HI3:.*]](0,0)<1> r[[[ADDR3]](0),0]<1,0>:d
; CHECK-NEXT: add (M1, 16) [[SUM3:.*]](0,0)<1> [[PEER3]](0,0)<1;1,0> [[ACC3:.*]](0,0)<1;1,0>
; CHECK-NEXT: ([[HAS_PEER3:P[0-9]+]]) sel (M1, 16) [[ACC3]](0,0)<1> [[SUM3]](0,0)<1;1,0> [[ACC3]](0,0)<1;1,0>
; CHECK-NOT: addr_add
; SIMD32: xor (M1, 16) [[BLOCK4:.*]](0,0)<1> [[LANE:.*]](0,0)<1;1,0> 0x10:ud
; SIMD32: addr_add (M1, 16) [[ADDR4:A[0-9]+]](0)<1> &[[SNAP4:.*]] [[OFFSET4:.*]](0,0)<1;1,0>
; SIMD32-NEXT: mov (M1, 16) [[PEER4:.*]](0,0)<1> r[[[ADDR4]](0),0]<1,0>:d
; SIMD32-NEXT: addr_add (M5, 16) [[ADDR4]](0)<1> &[[SNAP4]] [[OFFSET_HI4:.*]](0,0)<1;1,0>
; SIMD32-NEXT: mov (M5, 16) [[PEER_HI4:.*]](0,0)<1> r[[[ADDR4]](0),0]<1,0>:d
; SIMD32-NEXT: add (M1, 16) [[SUM4:.*]](0,0)<1> [[PEER4]](0,0)<1;1,0> [[ACC4:.*]](0,0)<1;1,0>
; SIMD32-NEXT: ([[HAS_PEER4:P[0-9]+]]) sel (M1, 16) [[ACC4]](0,0)<1> [[SUM4]](0,0)<1;1,0> [[ACC4]](0,0)<1;1,0>
; SIMD32-NOT: addr_add
define void @divergent_match(i32 %input, i32 %destination) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %lane32 = zext i16 %lane to i32
  %value = add i32 %lane32, 1
  %key = and i32 %lane32, 3
  br label %match
match:
  %active = call i32 @llvm.genx.GenISA.WaveBallot(i1 true, i32 0)
  %first = call i32 @llvm.genx.GenISA.firstbitLo(i32 %active)
  %first.key = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %key, i32 %first, i32 0)
  %equal = icmp eq i32 %key, %first.key
  %members = call i32 @llvm.genx.GenISA.WaveBallot(i1 %equal, i32 0)
  br i1 %equal, label %matched, label %match
matched:
  %result = call i32 @llvm.genx.GenISA.WavePartitioned.i32(i32 %value, i8 0, i32 %members, i8 0, i32 0)
  %dst = inttoptr i32 %destination to <4 x float> addrspace(2490369)*
  %offset = shl i32 %lane32, 2
  call void @llvm.genx.GenISA.storeraw.indexed.p2490369v4f32.i32(<4 x float> addrspace(2490369)* %dst, i32 %offset, i32 %result, i32 4, i1 false)
  ret void
}

; CHECK-LABEL: .kernel "lane_clustered"
; CHECK-NOT: addr_add
; CHECK: and (M1, 16) [[UPPER0:.*]](0,0)<1> [[LANE:.*]](0,0)<1;1,0> 0x1:ud
; CHECK: addr_add (M1, 16) [[ADDR0:A[0-9]+]](0)<1> &[[SNAP0:.*]] [[OFFSET0:.*]](0,0)<1;1,0>
; CHECK-NEXT: mov (M1, 16) [[PEER0:.*]](0,0)<1> r[[[ADDR0]](0),0]<1,0>:d
; SIMD32-NEXT: addr_add (M5, 16) [[ADDR0]](0)<1> &[[SNAP0]] [[OFFSET_HI0:.*]](0,0)<1;1,0>
; SIMD32-NEXT: mov (M5, 16) [[PEER_HI0:.*]](0,0)<1> r[[[ADDR0]](0),0]<1,0>:d
; CHECK-NEXT: add (M1, 16) [[SUM0:.*]](0,0)<1> [[PEER0]](0,0)<1;1,0> [[ACC0:.*]](0,0)<1;1,0>
; CHECK-NEXT: ([[HAS_PEER0:P[0-9]+]]) sel (M1, 16) [[ACC0]](0,0)<1> [[SUM0]](0,0)<1;1,0> [[ACC0]](0,0)<1;1,0>
; CHECK-NOT: addr_add
; CHECK: and (M1, 16) [[UPPER1:.*]](0,0)<1> [[LANE:.*]](0,0)<1;1,0> 0x2:ud
; CHECK: addr_add (M1, 16) [[ADDR1:A[0-9]+]](0)<1> &[[SNAP1:.*]] [[OFFSET1:.*]](0,0)<1;1,0>
; CHECK-NEXT: mov (M1, 16) [[PEER1:.*]](0,0)<1> r[[[ADDR1]](0),0]<1,0>:d
; SIMD32-NEXT: addr_add (M5, 16) [[ADDR1]](0)<1> &[[SNAP1]] [[OFFSET_HI1:.*]](0,0)<1;1,0>
; SIMD32-NEXT: mov (M5, 16) [[PEER_HI1:.*]](0,0)<1> r[[[ADDR1]](0),0]<1,0>:d
; CHECK-NEXT: add (M1, 16) [[SUM1:.*]](0,0)<1> [[PEER1]](0,0)<1;1,0> [[ACC1:.*]](0,0)<1;1,0>
; CHECK-NEXT: ([[HAS_PEER1:P[0-9]+]]) sel (M1, 16) [[ACC1]](0,0)<1> [[SUM1]](0,0)<1;1,0> [[ACC1]](0,0)<1;1,0>
; CHECK-NOT: addr_add
define void @lane_clustered(i32 %input, i32 %destination) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %lane32 = zext i16 %lane to i32
  %value = add i32 %lane32, 1
  %base = and i32 %lane32, -4
  %mask = shl i32 15, %base
  %result = call i32 @llvm.genx.GenISA.WavePartitioned.i32(i32 %value, i8 0, i32 %mask, i8 1, i32 0)
  %dst = inttoptr i32 %destination to <4 x float> addrspace(2490369)*
  %offset = shl i32 %lane32, 2
  call void @llvm.genx.GenISA.storeraw.indexed.p2490369v4f32.i32(<4 x float> addrspace(2490369)* %dst, i32 %offset, i32 %result, i32 4, i1 false)
  ret void
}

; CHECK-LABEL: .kernel "lane_singleton"
; CHECK-NOT: partitionPeer
; CHECK: mov (M1, 16) [[RESULT:.*]](0,0)<1> 0x0:d
; SIMD32-NEXT: mov (M5, 16) [[RESULT_HI:.*]](0,0)<1> 0x0:d
; CHECK-NOT: addr_add
define void @lane_singleton(i32 %input, i32 %destination) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %lane32 = zext i16 %lane to i32
  %value = add i32 %lane32, 1
  %mask = shl i32 1, %lane32
  %result = call i32 @llvm.genx.GenISA.WavePartitioned.i32(i32 %value, i8 0, i32 %mask, i8 2, i32 0)
  %dst = inttoptr i32 %destination to <4 x float> addrspace(2490369)*
  %offset = shl i32 %lane32, 2
  call void @llvm.genx.GenISA.storeraw.indexed.p2490369v4f32.i32(<4 x float> addrspace(2490369)* %dst, i32 %offset, i32 %result, i32 4, i1 false)
  ret void
}

; CHECK-LABEL: .kernel "lane_scev"
; CHECK-NOT: addr_add
; CHECK: xor (M1, 16) [[BLOCK0:.*]](0,0)<1> [[LANE:.*]](0,0)<1;1,0> 0x4:ud
; CHECK: addr_add (M1, 16) [[ADDR0:A[0-9]+]](0)<1> &[[SNAP0:.*]] [[OFFSET0:.*]](0,0)<1;1,0>
; CHECK-NEXT: mov (M1, 16) [[PEER0:.*]](0,0)<1> r[[[ADDR0]](0),0]<1,0>:d
; SIMD32-NEXT: addr_add (M5, 16) [[ADDR0]](0)<1> &[[SNAP0]] [[OFFSET_HI0:.*]](0,0)<1;1,0>
; SIMD32-NEXT: mov (M5, 16) [[PEER_HI0:.*]](0,0)<1> r[[[ADDR0]](0),0]<1,0>:d
; CHECK-NEXT: add (M1, 16) [[SUM0:.*]](0,0)<1> [[PEER0]](0,0)<1;1,0> [[ACC0:.*]](0,0)<1;1,0>
; CHECK-NEXT: ([[HAS_PEER0:P[0-9]+]]) sel (M1, 16) [[ACC0]](0,0)<1> [[SUM0]](0,0)<1;1,0> [[ACC0]](0,0)<1;1,0>
; CHECK-NOT: addr_add
; CHECK: xor (M1, 16) [[BLOCK1:.*]](0,0)<1> [[LANE:.*]](0,0)<1;1,0> 0x8:ud
; CHECK: addr_add (M1, 16) [[ADDR1:A[0-9]+]](0)<1> &[[SNAP1:.*]] [[OFFSET1:.*]](0,0)<1;1,0>
; CHECK-NEXT: mov (M1, 16) [[PEER1:.*]](0,0)<1> r[[[ADDR1]](0),0]<1,0>:d
; SIMD32-NEXT: addr_add (M5, 16) [[ADDR1]](0)<1> &[[SNAP1]] [[OFFSET_HI1:.*]](0,0)<1;1,0>
; SIMD32-NEXT: mov (M5, 16) [[PEER_HI1:.*]](0,0)<1> r[[[ADDR1]](0),0]<1,0>:d
; CHECK-NEXT: add (M1, 16) [[SUM1:.*]](0,0)<1> [[PEER1]](0,0)<1;1,0> [[ACC1:.*]](0,0)<1;1,0>
; CHECK-NEXT: ([[HAS_PEER1:P[0-9]+]]) sel (M1, 16) [[ACC1]](0,0)<1> [[SUM1]](0,0)<1;1,0> [[ACC1]](0,0)<1;1,0>
; CHECK-NOT: addr_add
; SIMD32: xor (M1, 16) [[BLOCK2:.*]](0,0)<1> [[LANE:.*]](0,0)<1;1,0> 0x10:ud
; SIMD32: addr_add (M1, 16) [[ADDR2:A[0-9]+]](0)<1> &[[SNAP2:.*]] [[OFFSET2:.*]](0,0)<1;1,0>
; SIMD32-NEXT: mov (M1, 16) [[PEER2:.*]](0,0)<1> r[[[ADDR2]](0),0]<1,0>:d
; SIMD32-NEXT: addr_add (M5, 16) [[ADDR2]](0)<1> &[[SNAP2]] [[OFFSET_HI2:.*]](0,0)<1;1,0>
; SIMD32-NEXT: mov (M5, 16) [[PEER_HI2:.*]](0,0)<1> r[[[ADDR2]](0),0]<1,0>:d
; SIMD32-NEXT: add (M1, 16) [[SUM2:.*]](0,0)<1> [[PEER2]](0,0)<1;1,0> [[ACC2:.*]](0,0)<1;1,0>
; SIMD32-NEXT: ([[HAS_PEER2:P[0-9]+]]) sel (M1, 16) [[ACC2]](0,0)<1> [[SUM2]](0,0)<1;1,0> [[ACC2]](0,0)<1;1,0>
; SIMD32-NOT: addr_add
define void @lane_scev(i32 %input, i32 %destination) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %lane32 = zext i16 %lane to i32
  %value = add i32 %lane32, 1
  %sum = add i32 %lane32, %input
  %difference = sub i32 %sum, %input
  %group = and i32 %difference, 3
  %mask = shl i32 286331153, %group
  %result = call i32 @llvm.genx.GenISA.WavePartitioned.i32(i32 %value, i8 0, i32 %mask, i8 0, i32 0)
  %dst = inttoptr i32 %destination to <4 x float> addrspace(2490369)*
  %offset = shl i32 %lane32, 2
  call void @llvm.genx.GenISA.storeraw.indexed.p2490369v4f32.i32(<4 x float> addrspace(2490369)* %dst, i32 %offset, i32 %result, i32 4, i1 false)
  ret void
}

; CHECK-LABEL: .kernel "lane_partial"
; CHECK-NOT: addr_add
; CHECK: xor (M1, 16) [[BLOCK0:.*]](0,0)<1> [[LANE:.*]](0,0)<1;1,0> 0x4:ud
; CHECK: addr_add (M1, 16) [[ADDR0:A[0-9]+]](0)<1> &[[SNAP0:.*]] [[OFFSET0:.*]](0,0)<1;1,0>
; CHECK-NEXT: mov (M1, 16) [[PEER0:.*]](0,0)<1> r[[[ADDR0]](0),0]<1,0>:d
; SIMD32-NEXT: addr_add (M5, 16) [[ADDR0]](0)<1> &[[SNAP0]] [[OFFSET_HI0:.*]](0,0)<1;1,0>
; SIMD32-NEXT: mov (M5, 16) [[PEER_HI0:.*]](0,0)<1> r[[[ADDR0]](0),0]<1,0>:d
; CHECK-NEXT: add (M1, 16) [[SUM0:.*]](0,0)<1> [[PEER0]](0,0)<1;1,0> [[ACC0:.*]](0,0)<1;1,0>
; CHECK-NEXT: ([[HAS_PEER0:P[0-9]+]]) sel (M1, 16) [[ACC0]](0,0)<1> [[SUM0]](0,0)<1;1,0> [[ACC0]](0,0)<1;1,0>
; CHECK-NOT: addr_add
; CHECK: xor (M1, 16) [[BLOCK1:.*]](0,0)<1> [[LANE:.*]](0,0)<1;1,0> 0x8:ud
; CHECK: addr_add (M1, 16) [[ADDR1:A[0-9]+]](0)<1> &[[SNAP1:.*]] [[OFFSET1:.*]](0,0)<1;1,0>
; CHECK-NEXT: mov (M1, 16) [[PEER1:.*]](0,0)<1> r[[[ADDR1]](0),0]<1,0>:d
; SIMD32-NEXT: addr_add (M5, 16) [[ADDR1]](0)<1> &[[SNAP1]] [[OFFSET_HI1:.*]](0,0)<1;1,0>
; SIMD32-NEXT: mov (M5, 16) [[PEER_HI1:.*]](0,0)<1> r[[[ADDR1]](0),0]<1,0>:d
; CHECK-NEXT: add (M1, 16) [[SUM1:.*]](0,0)<1> [[PEER1]](0,0)<1;1,0> [[ACC1:.*]](0,0)<1;1,0>
; CHECK-NEXT: ([[HAS_PEER1:P[0-9]+]]) sel (M1, 16) [[ACC1]](0,0)<1> [[SUM1]](0,0)<1;1,0> [[ACC1]](0,0)<1;1,0>
; CHECK-NOT: addr_add
; SIMD32: xor (M1, 16) [[BLOCK2:.*]](0,0)<1> [[LANE:.*]](0,0)<1;1,0> 0x10:ud
; SIMD32: addr_add (M1, 16) [[ADDR2:A[0-9]+]](0)<1> &[[SNAP2:.*]] [[OFFSET2:.*]](0,0)<1;1,0>
; SIMD32-NEXT: mov (M1, 16) [[PEER2:.*]](0,0)<1> r[[[ADDR2]](0),0]<1,0>:d
; SIMD32-NEXT: addr_add (M5, 16) [[ADDR2]](0)<1> &[[SNAP2]] [[OFFSET_HI2:.*]](0,0)<1;1,0>
; SIMD32-NEXT: mov (M5, 16) [[PEER_HI2:.*]](0,0)<1> r[[[ADDR2]](0),0]<1,0>:d
; SIMD32-NEXT: add (M1, 16) [[SUM2:.*]](0,0)<1> [[PEER2]](0,0)<1;1,0> [[ACC2:.*]](0,0)<1;1,0>
; SIMD32-NEXT: ([[HAS_PEER2:P[0-9]+]]) sel (M1, 16) [[ACC2]](0,0)<1> [[SUM2]](0,0)<1;1,0> [[ACC2]](0,0)<1;1,0>
; SIMD32-NOT: addr_add
define void @lane_partial(i32 %input, i32 %destination) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %lane32 = zext i16 %lane to i32
  %value = add i32 %lane32, 1
  %group = and i32 %lane32, 3
  %shape = shl i32 286331153, %group
  %mask = and i32 %shape, %input
  %bit = shl i32 1, %lane32
  %member = and i32 %bit, %mask
  %active = icmp ne i32 %member, 0
  br i1 %active, label %partitioned, label %exit
exit:
  ret void
partitioned:
  %result = call i32 @llvm.genx.GenISA.WavePartitioned.i32(i32 %value, i8 0, i32 %mask, i8 0, i32 0)
  %dst = inttoptr i32 %destination to <4 x float> addrspace(2490369)*
  %offset = shl i32 %lane32, 2
  call void @llvm.genx.GenISA.storeraw.indexed.p2490369v4f32.i32(<4 x float> addrspace(2490369)* %dst, i32 %offset, i32 %result, i32 4, i1 false)
  ret void
}

declare i16 @llvm.genx.GenISA.simdLaneId() #0
declare i32 @llvm.genx.GenISA.WavePartitioned.i32(i32, i8, i32, i8, i32) #1
declare i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32, i32, i32) #1
declare void @llvm.assume(i1)
declare i32 @llvm.genx.GenISA.WaveBallot(i1, i32) #1
declare i32 @llvm.genx.GenISA.firstbitLo(i32) #0
declare i32 @llvm.genx.GenISA.ldraw.indexed.i32.p2490369v4f32(<4 x float> addrspace(2490369)*, i32, i32, i1) #3
declare void @llvm.genx.GenISA.storeraw.indexed.p2490369v4f32.i32(<4 x float> addrspace(2490369)*, i32, i32, i32, i1) #2
attributes #0 = { nounwind readnone }
attributes #1 = { convergent inaccessiblememonly nounwind }
attributes #2 = { argmemonly nounwind writeonly }
attributes #3 = { argmemonly nounwind readonly }

!igc.functions = !{!0, !1, !2, !3, !4, !5, !6, !7, !8, !9, !10, !11, !12, !13, !14, !15, !16, !17, !18, !19, !20, !21}
!0 = !{void (i32, i32)* @full_reduce, !100}
!1 = !{void (i32, i32)* @assumed_inclusive, !100}
!2 = !{void (i32, i32)* @low_ones_exclusive, !100}
!3 = !{void (i32, i32)* @sparse_reduce, !100}
!4 = !{void (i32, i32)* @sparse_inclusive, !100}
!5 = !{void (i32, i32)* @sparse_exclusive, !100}
!6 = !{void (i32, i32)* @singleton_reduce, !100}
!7 = !{void (i32, i32)* @singleton_inclusive, !100}
!8 = !{void (i32, i32)* @singleton_exclusive, !100}
!9 = !{void (i32, i32)* @scev_full, !100}
!10 = !{void (i32, i32)* @unknown_ballot, !100}
!11 = !{void (i32, i32)* @nondominating_assume, !100}
!12 = !{void (i32, i32)* @assumed_shuffle, !100}
!13 = !{void (i32, i32)* @scev_shuffle, !100}
!14 = !{void (i32, i32)* @unknown_shuffle, !100}
!15 = !{void (i32, i32)* @lane_interleaved, !100}
!16 = !{void (i32, i32)* @uniform_ballot, !100}
!17 = !{void (i32, i32)* @divergent_match, !100}
!18 = !{void (i32, i32)* @lane_clustered, !100}
!19 = !{void (i32, i32)* @lane_singleton, !100}
!20 = !{void (i32, i32)* @lane_scev, !100}
!21 = !{void (i32, i32)* @lane_partial, !100}
!100 = !{!101}
!101 = !{!"function_type", i32 0}
