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
; RUN: igc_opt -platformdg2 -igc-emit-visa %s -inputcs -simd-mode 32 -regkey DumpVISAASMToConsole | FileCheck %s --check-prefixes=CHECK,DUAL --enable-var-scope
; RUN: igc_opt -platformbmg -igc-emit-visa %s -inputcs -simd-mode 32 -regkey DumpVISAASMToConsole | FileCheck %s --check-prefixes=CHECK,NATIVE --enable-var-scope
;
; All lanes outside the chosen pair are singleton partitions. Only the pair
; combines, so its location tests trimming the beginning/end of an instance
; and finding contributing blocks after the first tree block. ActiveCount
; leaves peer presence dynamic even though partition membership is known.
; The cross-half scan must keep the lower source half despite updating only
; the upper half; the exclusive pass must also write identity to singletons.
;
; Shared pseudocode for the functions below:
;   active(lane) = lane < activeCount
;   partition(lane) = pair if lane belongs to pair, otherwise {lane}
;   members(lane) = partition(lane) intersect active lanes
;   value(lane) = lane + 1 for i32, lane + 0xffffffff for i64
; Only active lanes execute the operation and store its result. Arithmetic
; uses the result type's width; the i64 sum/multiply cases exercise high bits.

target datalayout = "e-p:32:32:32-p1:64:64:64-p2:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:32:32-f32:32:32-f64:32:32-v64:32:32-v128:32:32-a0:0:32-n8:16:32-S32"
target triple = "dxil-ms-dx"

@ThreadGroupSize_X = constant i32 32
@ThreadGroupSize_Y = constant i32 1
@ThreadGroupSize_Z = constant i32 1

; ============================================================================
; trim_low_reduce
; --- Shader pseudocode and expected values -----------------------------------
; For each active lane, start with result[lane] = lane + 1.
; If activeCount > 4:
;   result[0] = result[4] = value[0] + value[4] = 1 + 5 = 6
; Otherwise active lane 0 keeps 1. All other active lanes are singletons.
; --- Destination trimming ----------------------------------------------------
; lanes:   |  0..7  |  8..15 | 16..23 | 24..31 |
; updates: |  keep  |  trim  |  trim  |  trim  |
; Only lanes 0 and 4 can combine, at blockSize = 4. Emit SIMD8/M1 for
; destinations 0..7; every other destination has no other partition member.
; Padding lanes 1..3 and 5..7 keep their accumulators through hasPeer = false.
; The diagram trims destinations only. All source accumulators remain available.
; --- Checks ------------------------------------------------------------------
; CHECK-LABEL: .kernel "trim_low_reduce"
; --- Source state: initialize full accumulators -------------------------------
; CHECK: and (M1, [[FULL:16|32]]) [[PARTITION_LOW:.*]](0,0)<1> [[BALLOT:.*]](0,0)<1;1,0> [[EXEC:.*]](0,0)<0;1,0>
; CHECK-NEXT: mov (M1, [[FULL]]) [[ACC:.*]](0,0)<1> [[INPUT:.*]](0,0)<1;1,0>
; DUAL: and (M5, 16) [[PARTITION_HI:.*]](0,0)<1> [[BALLOT_HI:.*]](0,0)<1;1,0> [[EXEC]](0,0)<0;1,0>
; DUAL-NEXT: mov (M5, 16) [[ACC_HI:.*]](0,0)<1> [[INPUT_HI:.*]](0,0)<1;1,0>
; --- Phase 1: select peers for retained destinations --------------------------
; CHECK: xor (M1, 8) [[BLOCK:.*]]([[ROW:.*]],[[COL:.*]])<1> [[LANE:.*]]([[ROW]],[[COL]])<1;1,0> 0x4:ud
; CHECK-NEXT: and (M1, 8) [[BLOCK]]([[ROW]],[[COL]])<1> [[BLOCK]]([[ROW]],[[COL]])<1;1,0> 0xfffffffc:ud
; CHECK-NEXT: shl (M1, 8) [[PEERS:.*]]([[ROW]],[[COL]])<1> 0xf:ud [[BLOCK]]([[ROW]],[[COL]])<1;1,0>
; CHECK-NEXT: and (M1, 8) [[PEERS]]([[ROW]],[[COL]])<1> [[PARTITION:.*]]([[ROW]],[[COL]])<1;1,0> [[PEERS]]([[ROW]],[[COL]])<1;1,0>
; CHECK-NEXT: cmp.ne (M1, 8) [[HAS_PEER:P[0-9]+]] [[PEERS]]([[ROW]],[[COL]])<1;1,0> 0x0:ud
; CHECK-NEXT: fbl (M1, 8) [[INDEX:.*]]([[ROW]],[[COL]])<1> [[PEERS]]([[ROW]],[[COL]])<1;1,0>
; CHECK-NEXT: ([[HAS_PEER]]) sel (M1, 8) [[INDEX]]([[ROW]],[[COL]])<1> [[INDEX]]([[ROW]],[[COL]])<1;1,0> [[LANE]]([[ROW]],[[COL]])<1;1,0>
; --- Phase 2: capture sources and gather peers --------------------------------
; DUAL-NEXT: mov (M1, 16) [[SNAPSHOT:.*]](0,0)<1> [[ACC]](0,0)<1;1,0>
; DUAL-NEXT: mov (M5, 16) [[SNAPSHOT]](2,0)<1> [[ACC_HI]](0,0)<1;1,0>
; CHECK-NEXT: and (M1_NM, 8) [[OFFSET:.*]](0,0)<1> [[INDEX_BITS:.*]]({{[0-9]+,[0-9]+}})<2;1,0> 0x1f:uw
; CHECK-NEXT: shl (M1_NM, 8) [[OFFSET]](0,0)<1> [[OFFSET]](0,0)<1;1,0> 0x2:uw
; DUAL-NEXT: addr_add (M1, 8) [[ADDR:A[0-9]+]](0)<1> &[[SNAPSHOT]] [[OFFSET]](0,0)<1;1,0>
; NATIVE-NEXT: addr_add (M1, 8) [[ADDR:A[0-9]+]](0)<1> &[[ACC]] [[OFFSET]](0,0)<1;1,0>
; CHECK-NEXT: mov (M1, 8) [[PEER:.*]]([[ROW]],[[COL]])<1> r[[[ADDR]](0),0]<1,0>:d
; --- Phase 3: combine into retained destinations ------------------------------
; CHECK-NEXT: add (M1, 8) [[COMBINED:.*]]([[ROW]],[[COL]])<1> [[PEER]]([[ROW]],[[COL]])<1;1,0> [[UPDATED:.*]]([[ROW]],[[COL]])<1;1,0>
; CHECK-NEXT: ([[HAS_PEER]]) sel (M1, 8) [[UPDATED]]([[ROW]],[[COL]])<1> [[COMBINED]]([[ROW]],[[COL]])<1;1,0> [[UPDATED]]([[ROW]],[[COL]])<1;1,0>
; CHECK-NOT: addr_add
; --- Publish results, including unchanged singleton lanes --------------------
; CHECK-NEXT: mov (M1, [[FULL]]) [[RESULT:.*]](0,0)<1> [[ACC]](0,0)<1;1,0>
; DUAL-NEXT: mov (M5, 16) [[RESULT_HI:.*]](0,0)<1> [[ACC_HI]](0,0)<1;1,0>
; CHECK-NOT: addr_add
; --- LLVM input --------------------------------------------------------------
define void @trim_low_reduce(i32 %activeCount, i32 %destination) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %lane32 = zext i16 %lane to i32
  %group = and i32 %lane32, -5
  %member = icmp eq i32 %group, 0
  %singleton = shl i32 1, %lane32
  %mask = select i1 %member, i32 17, i32 %singleton
  %active = icmp ult i32 %lane32, %activeCount
  br i1 %active, label %partitioned, label %exit

partitioned:
  %value = add i32 %lane32, 1
  %result = call i32 @llvm.genx.GenISA.WavePartitioned.i32(i32 %value, i8 0, i32 %mask, i8 0, i32 0)
  %dst = inttoptr i32 %destination to <4 x float> addrspace(2490369)*
  %offset = shl i32 %lane32, 2
  call void @llvm.genx.GenISA.storeraw.indexed.p2490369v4f32.i32(<4 x float> addrspace(2490369)* %dst, i32 %offset, i32 %result, i32 4, i1 false)
  br label %exit

exit:
  ret void
}

; ============================================================================
; trim_middle_reduce
; --- Shader pseudocode and expected values -----------------------------------
; For each active lane, start with result[lane] = lane + 1.
; If activeCount > 12:
;   result[8] = result[12] = value[8] + value[12] = 9 + 13 = 22
; Otherwise active lane 8 keeps 9. All other active lanes are singletons.
; --- Destination trimming ----------------------------------------------------
; lanes:   |  0..7  |  8..15 | 16..23 | 24..31 |
; updates: |  trim  |  keep  |  trim  |  trim  |
; Only lanes 8 and 12 can combine, at blockSize = 4. Emit SIMD8/M3 for
; destinations 8..15, trimming both ends. The first tree block has no work;
; inspecting only it would miss this level's contribution in the next block.
; The diagram trims destinations only. All source accumulators remain available.
; --- Checks ------------------------------------------------------------------
; CHECK-LABEL: .kernel "trim_middle_reduce"
; --- Source state: initialize full accumulators -------------------------------
; CHECK: and (M1, [[FULL:16|32]]) [[PARTITION_LOW:.*]](0,0)<1> [[BALLOT:.*]](0,0)<1;1,0> [[EXEC:.*]](0,0)<0;1,0>
; CHECK-NEXT: mov (M1, [[FULL]]) [[ACC:.*]](0,0)<1> [[INPUT:.*]](0,0)<1;1,0>
; DUAL: and (M5, 16) [[PARTITION_HI:.*]](0,0)<1> [[BALLOT_HI:.*]](0,0)<1;1,0> [[EXEC]](0,0)<0;1,0>
; DUAL-NEXT: mov (M5, 16) [[ACC_HI:.*]](0,0)<1> [[INPUT_HI:.*]](0,0)<1;1,0>
; --- Phase 1: select peers for retained destinations --------------------------
; CHECK: xor (M3, 8) [[BLOCK:.*]]([[ROW:.*]],[[COL:.*]])<1> [[LANE:.*]]([[ROW]],[[COL]])<1;1,0> 0x4:ud
; CHECK-NEXT: and (M3, 8) [[BLOCK]]([[ROW]],[[COL]])<1> [[BLOCK]]([[ROW]],[[COL]])<1;1,0> 0xfffffffc:ud
; CHECK-NEXT: shl (M3, 8) [[PEERS:.*]]([[ROW]],[[COL]])<1> 0xf:ud [[BLOCK]]([[ROW]],[[COL]])<1;1,0>
; CHECK-NEXT: and (M3, 8) [[PEERS]]([[ROW]],[[COL]])<1> [[PARTITION:.*]]([[ROW]],[[COL]])<1;1,0> [[PEERS]]([[ROW]],[[COL]])<1;1,0>
; CHECK-NEXT: cmp.ne (M3, 8) [[HAS_PEER:P[0-9]+]] [[PEERS]]([[ROW]],[[COL]])<1;1,0> 0x0:ud
; CHECK-NEXT: fbl (M3, 8) [[INDEX:.*]]([[ROW]],[[COL]])<1> [[PEERS]]([[ROW]],[[COL]])<1;1,0>
; CHECK-NEXT: ([[HAS_PEER]]) sel (M3, 8) [[INDEX]]([[ROW]],[[COL]])<1> [[INDEX]]([[ROW]],[[COL]])<1;1,0> [[LANE]]([[ROW]],[[COL]])<1;1,0>
; --- Phase 2: capture sources and gather peers --------------------------------
; DUAL-NEXT: mov (M1, 16) [[SNAPSHOT:.*]](0,0)<1> [[ACC]](0,0)<1;1,0>
; DUAL-NEXT: mov (M5, 16) [[SNAPSHOT]](2,0)<1> [[ACC_HI]](0,0)<1;1,0>
; CHECK-NEXT: and (M3_NM, 8) [[OFFSET:.*]](0,0)<1> [[INDEX_BITS:.*]]({{[0-9]+,[0-9]+}})<2;1,0> 0x1f:uw
; CHECK-NEXT: shl (M3_NM, 8) [[OFFSET]](0,0)<1> [[OFFSET]](0,0)<1;1,0> 0x2:uw
; DUAL-NEXT: addr_add (M3, 8) [[ADDR:A[0-9]+]](0)<1> &[[SNAPSHOT]] [[OFFSET]](0,0)<1;1,0>
; NATIVE-NEXT: addr_add (M3, 8) [[ADDR:A[0-9]+]](0)<1> &[[ACC]] [[OFFSET]](0,0)<1;1,0>
; CHECK-NEXT: mov (M3, 8) [[PEER:.*]]([[ROW]],[[COL]])<1> r[[[ADDR]](0),0]<1,0>:d
; --- Phase 3: combine into retained destinations ------------------------------
; CHECK-NEXT: add (M3, 8) [[COMBINED:.*]]([[ROW]],[[COL]])<1> [[PEER]]([[ROW]],[[COL]])<1;1,0> [[UPDATED:.*]]([[ROW]],[[COL]])<1;1,0>
; CHECK-NEXT: ([[HAS_PEER]]) sel (M3, 8) [[UPDATED]]([[ROW]],[[COL]])<1> [[COMBINED]]([[ROW]],[[COL]])<1;1,0> [[UPDATED]]([[ROW]],[[COL]])<1;1,0>
; CHECK-NOT: addr_add
; --- Publish results, including unchanged singleton lanes --------------------
; CHECK-NEXT: mov (M1, [[FULL]]) [[RESULT:.*]](0,0)<1> [[ACC]](0,0)<1;1,0>
; DUAL-NEXT: mov (M5, 16) [[RESULT_HI:.*]](0,0)<1> [[ACC_HI]](0,0)<1;1,0>
; CHECK-NOT: addr_add
; --- LLVM input --------------------------------------------------------------
define void @trim_middle_reduce(i32 %activeCount, i32 %destination) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %lane32 = zext i16 %lane to i32
  %group = and i32 %lane32, -5
  %member = icmp eq i32 %group, 8
  %singleton = shl i32 1, %lane32
  %mask = select i1 %member, i32 4352, i32 %singleton
  %active = icmp ult i32 %lane32, %activeCount
  br i1 %active, label %partitioned, label %exit

partitioned:
  %value = add i32 %lane32, 1
  %result = call i32 @llvm.genx.GenISA.WavePartitioned.i32(i32 %value, i8 0, i32 %mask, i8 0, i32 0)
  %dst = inttoptr i32 %destination to <4 x float> addrspace(2490369)*
  %offset = shl i32 %lane32, 2
  call void @llvm.genx.GenISA.storeraw.indexed.p2490369v4f32.i32(<4 x float> addrspace(2490369)* %dst, i32 %offset, i32 %result, i32 4, i1 false)
  br label %exit

exit:
  ret void
}

; ============================================================================
; trim_last_inclusive
; --- Shader pseudocode and expected values -----------------------------------
; For each active lane, start with result[lane] = lane + 1.
; If activeCount > 28:
;   result[28] = value[24] + value[28] = 25 + 29 = 54
; Active lane 24 keeps 25; all other active lanes keep their singleton value.
; --- Destination trimming ----------------------------------------------------
; lanes:   |  0..7  |  8..15 | 16..23 | 24..31 |
; updates: |  trim  |  trim  |  trim  |  keep  |
; Only lane 28 receives a prefix, at blockSize = 4. Emit SIMD8/M7 for
; destinations 24..31. Trim all earlier destination groups. Lane 24 supplies
; its unchanged value; hasPeer prevents updating it in the retained group.
; The diagram trims destinations only. All source accumulators remain available.
; --- Checks ------------------------------------------------------------------
; CHECK-LABEL: .kernel "trim_last_inclusive"
; --- Source state: initialize full accumulators -------------------------------
; CHECK: and (M1, [[FULL:16|32]]) [[PARTITION_LOW:.*]](0,0)<1> [[BALLOT:.*]](0,0)<1;1,0> [[EXEC:.*]](0,0)<0;1,0>
; CHECK-NEXT: mov (M1, [[FULL]]) [[ACC:.*]](0,0)<1> [[INPUT:.*]](0,0)<1;1,0>
; DUAL: and (M5, 16) [[PARTITION_HI:.*]](0,0)<1> [[BALLOT_HI:.*]](0,0)<1;1,0> [[EXEC]](0,0)<0;1,0>
; DUAL-NEXT: mov (M5, 16) [[ACC_HI:.*]](0,0)<1> [[INPUT_HI:.*]](0,0)<1;1,0>
; --- Phase 1: select peers for retained destinations --------------------------
; CHECK: and (M7, 8) [[BLOCK:.*]]([[ROW:.*]],[[COL:.*]])<1> [[LANE:.*]]([[ROW]],[[COL]])<1;1,0> 0xfffffff8:ud
; CHECK-NEXT: and (M7, 8) [[UPPER:.*]]([[ROW]],[[COL]])<1> [[LANE]]([[ROW]],[[COL]])<1;1,0> 0x4:ud
; CHECK-NEXT: cmp.ne (M7, 8) [[IS_UPPER:P[0-9]+]] [[UPPER]]([[ROW]],[[COL]])<1;1,0> 0x0:ud
; CHECK-NEXT: shl (M7, 8) [[PEERS:.*]]([[ROW]],[[COL]])<1> 0xf:ud [[BLOCK]]([[ROW]],[[COL]])<1;1,0>
; CHECK-NEXT: and (M7, 8) [[PEERS]]([[ROW]],[[COL]])<1> [[PARTITION:.*]]([[ROW]],[[COL]])<1;1,0> [[PEERS]]([[ROW]],[[COL]])<1;1,0>
; CHECK-NEXT: cmp.ne (M7, 8) [[HAS_PEER:P[0-9]+]] [[PEERS]]([[ROW]],[[COL]])<1;1,0> 0x0:ud
; CHECK-NEXT: and (M7, 8) [[HAS_PEER]] [[HAS_PEER]] [[IS_UPPER]]
; CHECK-NEXT: fbh (M7, 8) [[INDEX:.*]]([[ROW]],[[COL]])<1> [[PEERS]]([[ROW]],[[COL]])<1;1,0>
; CHECK-NEXT: add (M7, 8) [[INDEX]]([[ROW]],[[COL]])<1> 0x1f:ud (-)[[INDEX]]([[ROW]],[[COL]])<1;1,0>
; CHECK-NEXT: ([[HAS_PEER]]) sel (M7, 8) [[INDEX]]([[ROW]],[[COL]])<1> [[INDEX]]([[ROW]],[[COL]])<1;1,0> [[LANE]]([[ROW]],[[COL]])<1;1,0>
; --- Phase 2: capture sources and gather peers --------------------------------
; DUAL-NEXT: mov (M1, 16) [[SNAPSHOT:.*]](0,0)<1> [[ACC]](0,0)<1;1,0>
; DUAL-NEXT: mov (M5, 16) [[SNAPSHOT]](2,0)<1> [[ACC_HI]](0,0)<1;1,0>
; CHECK-NEXT: and (M7_NM, 8) [[OFFSET:.*]](0,0)<1> [[INDEX_BITS:.*]]({{[0-9]+,[0-9]+}})<2;1,0> 0x1f:uw
; CHECK-NEXT: shl (M7_NM, 8) [[OFFSET]](0,0)<1> [[OFFSET]](0,0)<1;1,0> 0x2:uw
; DUAL-NEXT: addr_add (M7, 8) [[ADDR:A[0-9]+]](0)<1> &[[SNAPSHOT]] [[OFFSET]](0,0)<1;1,0>
; NATIVE-NEXT: addr_add (M7, 8) [[ADDR:A[0-9]+]](0)<1> &[[ACC]] [[OFFSET]](0,0)<1;1,0>
; CHECK-NEXT: mov (M7, 8) [[PEER:.*]]([[ROW]],[[COL]])<1> r[[[ADDR]](0),0]<1,0>:d
; --- Phase 3: combine into retained destinations ------------------------------
; CHECK-NEXT: add (M7, 8) [[COMBINED:.*]]([[ROW]],[[COL]])<1> [[PEER]]([[ROW]],[[COL]])<1;1,0> [[UPDATED:.*]]([[ROW]],[[COL]])<1;1,0>
; CHECK-NEXT: ([[HAS_PEER]]) sel (M7, 8) [[UPDATED]]([[ROW]],[[COL]])<1> [[COMBINED]]([[ROW]],[[COL]])<1;1,0> [[UPDATED]]([[ROW]],[[COL]])<1;1,0>
; CHECK-NOT: addr_add
; --- Publish results, including unchanged singleton lanes --------------------
; CHECK-NEXT: mov (M1, [[FULL]]) [[RESULT:.*]](0,0)<1> [[ACC]](0,0)<1;1,0>
; DUAL-NEXT: mov (M5, 16) [[RESULT_HI:.*]](0,0)<1> [[ACC_HI]](0,0)<1;1,0>
; CHECK-NOT: addr_add
; --- LLVM input --------------------------------------------------------------
define void @trim_last_inclusive(i32 %activeCount, i32 %destination) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %lane32 = zext i16 %lane to i32
  %group = and i32 %lane32, -5
  %member = icmp eq i32 %group, 24
  %singleton = shl i32 1, %lane32
  %mask = select i1 %member, i32 285212672, i32 %singleton
  %active = icmp ult i32 %lane32, %activeCount
  br i1 %active, label %partitioned, label %exit

partitioned:
  %value = add i32 %lane32, 1
  %result = call i32 @llvm.genx.GenISA.WavePartitioned.i32(i32 %value, i8 0, i32 %mask, i8 1, i32 0)
  %dst = inttoptr i32 %destination to <4 x float> addrspace(2490369)*
  %offset = shl i32 %lane32, 2
  call void @llvm.genx.GenISA.storeraw.indexed.p2490369v4f32.i32(<4 x float> addrspace(2490369)* %dst, i32 %offset, i32 %result, i32 4, i1 false)
  br label %exit

exit:
  ret void
}

; ============================================================================
; trim_cross_exclusive
; --- Shader pseudocode and expected values -----------------------------------
; For each active lane, initialize result[lane] = 0.
; If activeCount > 20 (so lane 4 is also active):
;   inclusive[20] = value[4] + value[20] = 0x200000016
;   result[20] = inclusive[4] = value[4] = 0x100000003
; Lane 4 and every singleton keep result 0: none has a preceding member.
; --- Destination trimming ----------------------------------------------------
; lanes:   |  0..7  |  8..15 | 16..23 | 24..31 |
; updates: |  trim  |  trim  |  keep  |  trim  |
; Only lane 20 receives a contribution, at blockSize = 16. The final
; exclusive shift also only needs lane 20. Both passes emit SIMD8/M5 for
; destinations 16..23. Lane 4 remains a shuffle SOURCE although its destination
; group is trimmed. Initialize omitted results to zero before narrowed writes.
; The diagram trims destinations only. All source accumulators remain available.
; --- Checks ------------------------------------------------------------------
; CHECK-LABEL: .kernel "trim_cross_exclusive"
; --- Source storage and aliases ----------------------------------------------
; CHECK: .decl [[RESULT:result.*]] v_type=G type=q num_elts={{16|32}} align={{.*}}
; DUAL-NEXT: .decl [[RESULT_HI:result.*]] v_type=G type=q num_elts=16 align=hword
; CHECK: .decl [[ACC:partitionValue.*]] v_type=G type=q num_elts={{16|32}} align={{.*}}
; DUAL-NEXT: .decl [[ACC_HI:partitionValue.*]] v_type=G type=q num_elts=16 align=hword
; DUAL: .decl [[ACC_BITS:.*]] v_type=G type=ud num_elts=32 align=hword alias=<[[ACC]], 0>
; DUAL-NEXT: .decl [[ACC_HI_BITS:.*]] v_type=G type=ud num_elts=32 align=hword alias=<[[ACC_HI]], 0>
; DUAL: .decl [[SNAPSHOT:partitionSnapshot.*]] v_type=G type=q num_elts=32 align=hword
; DUAL-NEXT: .decl [[SNAPSHOT_BITS:.*]] v_type=G type=ud num_elts=64 align=hword alias=<[[SNAPSHOT]], 0>
; DUAL: .decl [[RESULT_BITS:.*]] v_type=G type=ud num_elts=32 align=hword alias=<[[RESULT]], 0>
; DUAL-NEXT: .decl [[RESULT_HI_BITS:.*]] v_type=G type=ud num_elts=32 align=hword alias=<[[RESULT_HI]], 0>
; DUAL-NEXT: .decl [[LAST_SNAPSHOT:.*]] v_type=G type=q num_elts=32 align=hword
; DUAL-NEXT: .decl [[LAST_SNAPSHOT_BITS:.*]] v_type=G type=ud num_elts=64 align=hword alias=<[[LAST_SNAPSHOT]], 0>
; --- Phase 1: select lower-half peers for lane 20 ------------------------------
; CHECK: and (M5, 8) [[BLOCK:.*]]([[ROW:.*]],0)<1> [[LANE:.*]]([[ROW]],0)<1;1,0> 0xffffffe0:ud
; CHECK-NEXT: and (M5, 8) [[UPPER:.*]]([[ROW]],0)<1> [[LANE]]([[ROW]],0)<1;1,0> 0x10:ud
; CHECK-NEXT: cmp.ne (M5, 8) [[IS_UPPER:P[0-9]+]] [[UPPER]]([[ROW]],0)<1;1,0> 0x0:ud
; CHECK-NEXT: shl (M5, 8) [[MASK:.*]]([[ROW]],0)<1> 0xffff:ud [[BLOCK]]([[ROW]],0)<1;1,0>
; CHECK-NEXT: and (M5, 8) [[MASK]]([[ROW]],0)<1> [[PARTITION:.*]]([[ROW]],0)<1;1,0> [[MASK]]([[ROW]],0)<1;1,0>
; CHECK-NEXT: cmp.ne (M5, 8) [[HAS_PEER:P[0-9]+]] [[MASK]]([[ROW]],0)<1;1,0> 0x0:ud
; CHECK-NEXT: and (M5, 8) [[HAS_PEER]] [[HAS_PEER]] [[IS_UPPER]]
; CHECK-NEXT: fbh (M5, 8) [[INDEX:.*]]([[ROW]],0)<1> [[MASK]]([[ROW]],0)<1;1,0>
; CHECK-NEXT: add (M5, 8) [[INDEX]]([[ROW]],0)<1> 0x1f:ud (-)[[INDEX]]([[ROW]],0)<1;1,0>
; CHECK-NEXT: ([[HAS_PEER]]) sel (M5, 8) [[INDEX]]([[ROW]],0)<1> [[INDEX]]([[ROW]],0)<1;1,0> [[LANE]]([[ROW]],0)<1;1,0>
; --- Phase 2: capture both source halves, gather only M5/SIMD8 -----------------
; The unchanged lower half supplies lane 4; both dwords are captured.
; DUAL-NEXT: mov (M1, 16) [[SNAPSHOT_BITS]](0,0)<2> [[ACC_BITS]](0,0)<2;1,0>
; DUAL-NEXT: mov (M1, 16) [[SNAPSHOT_BITS]](0,1)<2> [[ACC_BITS]](0,1)<2;1,0>
; DUAL-NEXT: mov (M5, 16) [[SNAPSHOT_BITS]](4,0)<2> [[ACC_HI_BITS]](0,0)<2;1,0>
; DUAL-NEXT: mov (M5, 16) [[SNAPSHOT_BITS]](4,1)<2> [[ACC_HI_BITS]](0,1)<2;1,0>
; CHECK-NEXT: and (M5_NM, 8) [[OFFSET:.*]](0,0)<1> [[INDEX_BITS:.*]]([[ROW]],0)<2;1,0> 0x1f:uw
; CHECK-NEXT: shl (M5_NM, 8) [[OFFSET]](0,0)<1> [[OFFSET]](0,0)<1;1,0> 0x3:uw
; DUAL-NEXT: addr_add (M5, 8) [[ADDR:A[0-9]+]](0)<1> &[[SNAPSHOT]] [[OFFSET]](0,0)<1;1,0>
; NATIVE-NEXT: addr_add (M5, 8) [[ADDR:A[0-9]+]](0)<1> &[[ACC]] [[OFFSET]](0,0)<1;1,0>
; CHECK-NEXT: mov (M5, 8) [[PEER:.*]]([[VALUE_ROW:.*]],0)<1> r[[[ADDR]](0),0]<1,0>:q
; --- Phase 3: form the inclusive 64-bit prefix --------------------------------
; Carry propagation stays SIMD8 on hardware without native 64-bit addition.
; DUAL: addc (M5_NM, 8) [[LOW:.*]](0,0)<1> [[CARRY:.*]](0,0)<1> [[LOW0:.*]](0,0)<1;1,0> [[LOW1:.*]](0,0)<1;1,0>
; DUAL-NEXT: add3 (M5_NM, 8) [[HIGH:.*]](0,0)<1> [[CARRY]](0,0)<1;1,0> [[HIGH0:.*]](0,0)<1;1,0> [[HIGH1:.*]](0,0)<1;1,0>
; NATIVE-NEXT: add (M5, 8) [[COMBINED:.*]]([[VALUE_ROW]],0)<1> [[PEER]]([[VALUE_ROW]],0)<1;1,0> [[ACC]]([[VALUE_ROW]],0)<1;1,0>
; CHECK: ([[HAS_PEER]]) sel (M5, 8) [[UPDATED:.*]]([[VALUE_ROW]],0)<1> [[COMBINED:.*]]([[VALUE_ROW]],0)<1;1,0> [[UPDATED]]([[VALUE_ROW]],0)<1;1,0>
; --- Exclusive pass: zero omitted destinations, select predecessors -----------
; DUAL-NEXT: mov (M1, 16) [[RESULT_BITS]](0,0)<2> 0x0:ud
; DUAL-NEXT: mov (M1, 16) [[RESULT_BITS]](0,1)<2> 0x0:ud
; DUAL-NEXT: mov (M5, 16) [[RESULT_HI_BITS]](0,0)<2> 0x0:ud
; DUAL-NEXT: mov (M5, 16) [[RESULT_HI_BITS]](0,1)<2> 0x0:ud
; NATIVE-NEXT: mov (M1, 32) [[RESULT]](0,0)<1> 0x0:q
; CHECK-NEXT: shl (M5, 8) [[MASK]]([[ROW]],0)<1> 0x1:ud [[LANE]]([[ROW]],0)<1;1,0>
; CHECK-NEXT: add (M5, 8) [[MASK]]([[ROW]],0)<1> [[MASK]]([[ROW]],0)<1;1,0> 0xffffffff:ud
; CHECK-NEXT: and (M5, 8) [[MASK]]([[ROW]],0)<1> [[PARTITION]]([[ROW]],0)<1;1,0> [[MASK]]([[ROW]],0)<1;1,0>
; CHECK-NEXT: cmp.ne (M5, 8) [[HAS_PEER]] [[MASK]]([[ROW]],0)<1;1,0> 0x0:ud
; CHECK-NEXT: fbh (M5, 8) [[INDEX]]([[ROW]],0)<1> [[MASK]]([[ROW]],0)<1;1,0>
; CHECK-NEXT: add (M5, 8) [[INDEX]]([[ROW]],0)<1> 0x1f:ud (-)[[INDEX]]([[ROW]],0)<1;1,0>
; CHECK-NEXT: ([[HAS_PEER]]) sel (M5, 8) [[INDEX]]([[ROW]],0)<1> [[INDEX]]([[ROW]],0)<1;1,0> [[LANE]]([[ROW]],0)<1;1,0>
; --- Exclusive pass: gather lane 4, write only the retained destination range --
; DUAL-NEXT: mov (M1, 16) [[LAST_SNAPSHOT_BITS]](0,0)<2> [[ACC_BITS]](0,0)<2;1,0>
; DUAL-NEXT: mov (M1, 16) [[LAST_SNAPSHOT_BITS]](0,1)<2> [[ACC_BITS]](0,1)<2;1,0>
; DUAL-NEXT: mov (M5, 16) [[LAST_SNAPSHOT_BITS]](4,0)<2> [[ACC_HI_BITS]](0,0)<2;1,0>
; DUAL-NEXT: mov (M5, 16) [[LAST_SNAPSHOT_BITS]](4,1)<2> [[ACC_HI_BITS]](0,1)<2;1,0>
; CHECK-NEXT: and (M5_NM, 8) [[LAST_OFFSET:.*]](0,0)<1> [[INDEX_BITS]]([[ROW]],0)<2;1,0> 0x1f:uw
; CHECK-NEXT: shl (M5_NM, 8) [[LAST_OFFSET]](0,0)<1> [[LAST_OFFSET]](0,0)<1;1,0> 0x3:uw
; DUAL-NEXT: addr_add (M5, 8) [[LAST_ADDR:A[0-9]+]](0)<1> &[[LAST_SNAPSHOT]] [[LAST_OFFSET]](0,0)<1;1,0>
; NATIVE-NEXT: addr_add (M5, 8) [[LAST_ADDR:A[0-9]+]](0)<1> &[[ACC]] [[LAST_OFFSET]](0,0)<1;1,0>
; CHECK-NEXT: mov (M5, 8) [[PEER]]([[VALUE_ROW]],0)<1> r[[[LAST_ADDR]](0),0]<1,0>:q
; DUAL-NEXT: ([[HAS_PEER]]) sel (M5, 8) [[RESULT_HI]]([[VALUE_ROW]],0)<1> [[PEER]]([[VALUE_ROW]],0)<1;1,0> 0x0:q
; NATIVE-NEXT: ([[HAS_PEER]]) sel (M5, 8) [[RESULT]]([[VALUE_ROW]],0)<1> [[PEER]]([[VALUE_ROW]],0)<1;1,0> 0x0:q
; CHECK-NOT: addr_add
; --- LLVM input --------------------------------------------------------------
define void @trim_cross_exclusive(i32 %activeCount, i32 %destination) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %lane32 = zext i16 %lane to i32
  %group = and i32 %lane32, -17
  %member = icmp eq i32 %group, 4
  %singleton = shl i32 1, %lane32
  %mask = select i1 %member, i32 1048592, i32 %singleton
  %active = icmp ult i32 %lane32, %activeCount
  br i1 %active, label %partitioned, label %exit

partitioned:
  %wide = zext i32 %lane32 to i64
  %value = add i64 %wide, 4294967295
  %result = call i64 @llvm.genx.GenISA.WavePartitioned.i64(i64 %value, i8 0, i32 %mask, i8 2, i32 0)
  %dst = inttoptr i32 %destination to <4 x float> addrspace(2490369)*
  %offset = shl i32 %lane32, 3
  %stored = insertelement <1 x i64> undef, i64 %result, i32 0
  call void @llvm.genx.GenISA.storerawvector.indexed.p2490369v4f32.v1i64(<4 x float> addrspace(2490369)* %dst, i32 %offset, <1 x i64> %stored, i32 4, i1 false)
  br label %exit

exit:
  ret void
}

; ============================================================================
; trim_middle_mul
; --- Shader pseudocode and expected values -----------------------------------
; For each active lane, start with result[lane] = 0xffffffff + lane.
; If activeCount > 12:
;   result[8] = result[12] = value[8] * value[12], modulo 2^64
;                         = 0x100000007 * 0x10000000b = 0x120000004d
; Otherwise active lane 8 keeps value[8]; singleton lanes keep their values.
; --- Destination trimming ----------------------------------------------------
; lanes:   |  0..7  |  8..15 | 16..23 | 24..31 |
; updates: |  trim  |  keep  |  trim  |  trim  |
; Only lanes 8 and 12 multiply, at blockSize = 4. Emit SIMD8/M3 for
; destinations 8..15. Emulation uses eight unmasked TEMPORARY lanes (M1_NM);
; the final hasPeer select writes the original active destinations using M3.
; The diagram trims destinations only. All source accumulators remain available.
; --- Checks ------------------------------------------------------------------
; CHECK-LABEL: .kernel "trim_middle_mul"
; --- Phase 1: select peers in lanes 8..15 -------------------------------------
; CHECK: xor (M3, 8) [[BLOCK:.*]]([[ROW:.*]],[[COL:.*]])<1> [[LANE:.*]]([[ROW]],[[COL]])<1;1,0> 0x4:ud
; CHECK: cmp.ne (M3, 8) [[HAS_PEER:P[0-9]+]] [[MASK:.*]]([[ROW]],[[COL]])<1;1,0> 0x0:ud
; CHECK-NEXT: fbl (M3, 8) [[INDEX:.*]]([[ROW]],[[COL]])<1> [[MASK]]([[ROW]],[[COL]])<1;1,0>
; CHECK-NEXT: ([[HAS_PEER]]) sel (M3, 8) [[INDEX]]([[ROW]],[[COL]])<1> [[INDEX]]([[ROW]],[[COL]])<1;1,0> [[LANE]]([[ROW]],[[COL]])<1;1,0>
; --- Phase 2: gather the selected 64-bit values -------------------------------
; CHECK: addr_add (M3, 8) [[ADDR:A[0-9]+]](0)<1> &[[SOURCE:.*]] [[OFFSET:.*]](0,0)<1;1,0>
; CHECK-NEXT: mov (M3, 8) [[PEER:.*]]([[VALUE_ROW:.*]],0)<1> r[[[ADDR]](0),0]<1,0>:q
; --- Phase 3: emulate in temporaries, then update original lanes ---------------
; All emulation arithmetic uses eight private temporary lanes. Only the final
; predicated write targets original lanes 8..15, including with partial activity.
; DUAL: madw (M1_NM, 8) [[PRODUCT:.*]](0,0)<1> [[LOW0:.*]](0,0)<1;1,0> [[LOW1:.*]](0,0)<1;1,0> 0x0:ud
; DUAL-NEXT: mov (M1_NM, 8) [[LOW:.*]](0,0)<1> [[PRODUCT]](0,0)<1;1,0>
; DUAL-NEXT: mov (M1_NM, 8) [[HIGH_BITS:.*]](0,0)<1> [[PRODUCT]](1,0)<1;1,0>
; NATIVE: mul (M1_NM, 8) [[LOW:.*]](0,0)<1> [[LOW0:.*]](0,0)<1;1,0> [[LOW1:.*]](0,0)<1;1,0>
; NATIVE-NEXT: mulh (M1_NM, 8) [[HIGH:.*]](0,0)<1> [[LOW0]](0,0)<1;1,0> [[LOW1]](0,0)<1;1,0>
; CHECK-NEXT: mul (M1_NM, 8) [[CROSS:.*]](0,0)<1> [[LOW0]](0,0)<1;1,0> [[HIGH1:.*]](0,0)<1;1,0>
; CHECK-NEXT: add (M1_NM, 8) [[HIGH:.*]](0,0)<1> [[HIGH]](0,0)<1;1,0> [[CROSS]](0,0)<1;1,0>
; CHECK-NEXT: mul (M1_NM, 8) [[CROSS]](0,0)<1> [[HIGH0:.*]](0,0)<1;1,0> [[LOW1]](0,0)<1;1,0>
; CHECK-NEXT: add (M1_NM, 8) [[HIGH]](0,0)<1> [[HIGH]](0,0)<1;1,0> [[CROSS]](0,0)<1;1,0>
; CHECK-NEXT: mov (M1_NM, 8) [[COMBINED_LOW:.*]]([[VALUE_ROW]],0)<2> [[LOW]](0,0)<1;1,0>
; CHECK-NEXT: mov (M1_NM, 8) [[COMBINED_HIGH:.*]]([[VALUE_ROW]],1)<2> [[HIGH]](0,0)<1;1,0>
; CHECK-NEXT: ([[HAS_PEER]]) sel (M3, 8) [[ACC:.*]]([[VALUE_ROW]],0)<1> [[COMBINED:.*]]([[VALUE_ROW]],0)<1;1,0> [[ACC]]([[VALUE_ROW]],0)<1;1,0>
; CHECK-NOT: addr_add
; --- LLVM input --------------------------------------------------------------
define void @trim_middle_mul(i32 %activeCount, i32 %destination) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %lane32 = zext i16 %lane to i32
  %group = and i32 %lane32, -5
  %member = icmp eq i32 %group, 8
  %singleton = shl i32 1, %lane32
  %mask = select i1 %member, i32 4352, i32 %singleton
  %active = icmp ult i32 %lane32, %activeCount
  br i1 %active, label %partitioned, label %exit

partitioned:
  %wide = zext i32 %lane32 to i64
  %value = add i64 %wide, 4294967295
  %result = call i64 @llvm.genx.GenISA.WavePartitioned.i64(i64 %value, i8 1, i32 %mask, i8 0, i32 0)
  %dst = inttoptr i32 %destination to <4 x float> addrspace(2490369)*
  %offset = shl i32 %lane32, 3
  %stored = insertelement <1 x i64> undef, i64 %result, i32 0
  call void @llvm.genx.GenISA.storerawvector.indexed.p2490369v4f32.v1i64(<4 x float> addrspace(2490369)* %dst, i32 %offset, <1 x i64> %stored, i32 4, i1 false)
  br label %exit

exit:
  ret void
}

; ============================================================================
; trim_middle_min
; --- Shader pseudocode and expected values -----------------------------------
; For each active lane, start with result[lane] = 0xffffffff + lane.
; If activeCount > 12:
;   result[8] = result[12] = unsigned_min(0x100000007, 0x10000000b)
;                         = 0x100000007
; Otherwise active lane 8 keeps value[8]; singleton lanes keep their values.
; --- Destination trimming ----------------------------------------------------
; lanes:   |  0..7  |  8..15 | 16..23 | 24..31 |
; updates: |  trim  |  keep  |  trim  |  trim  |
; Only lanes 8 and 12 compare, at blockSize = 4. Emit SIMD8/M3 for
; destinations 8..15. The emulation comparisons and predicate users all use
; temporary positions M1_NM; only the final hasPeer select uses M3.
; The diagram trims destinations only. All source accumulators remain available.
; --- Checks ------------------------------------------------------------------
; CHECK-LABEL: .kernel "trim_middle_min"
; This shifted range exercises emulation with predicate temporaries. Their
; definitions and users must use the same mask despite the original M3 range.
; --- Phase 1: select peers in lanes 8..15 -------------------------------------
; CHECK: xor (M3, 8) [[BLOCK:.*]]([[INDEX_ROW:.*]],[[INDEX_COL:.*]])<1> [[LANE:.*]]([[INDEX_ROW]],[[INDEX_COL]])<1;1,0> 0x4:ud
; CHECK: cmp.ne (M3, 8) [[HAS_PEER:P[0-9]+]] [[MASK:.*]]([[INDEX_ROW]],[[INDEX_COL]])<1;1,0> 0x0:ud
; CHECK-NEXT: fbl (M3, 8) [[INDEX:.*]]([[INDEX_ROW]],[[INDEX_COL]])<1> [[MASK]]([[INDEX_ROW]],[[INDEX_COL]])<1;1,0>
; CHECK-NEXT: ([[HAS_PEER]]) sel (M3, 8) [[INDEX]]([[INDEX_ROW]],[[INDEX_COL]])<1> [[INDEX]]([[INDEX_ROW]],[[INDEX_COL]])<1;1,0> [[LANE]]([[INDEX_ROW]],[[INDEX_COL]])<1;1,0>
; --- Phase 2: gather the selected 64-bit values -------------------------------
; CHECK: addr_add (M3, 8) [[ADDR:A[0-9]+]](0)<1> &[[SOURCE:.*]] [[OFFSET:.*]](0,0)<1;1,0>
; CHECK-NEXT: mov (M3, 8) [[PEER:.*]]([[ROW:.*]],0)<1> r[[[ADDR]](0),0]<1,0>:uq
; --- Phase 3: emulate in temporaries, then update original lanes ---------------
; CHECK-NEXT: cmp.gt (M1_NM, 8) [[GREATER:P[0-9]+]] [[PEER_BITS:.*]]([[ROW]],0)<2;1,0> [[ACC_BITS:.*]]([[ROW]],0)<2;1,0>
; CHECK-NEXT: cmp.eq (M1_NM, 8) [[HIGH_CMP:P[0-9]+]] [[PEER_BITS]]([[ROW]],1)<2;1,0> [[ACC_BITS]]([[ROW]],1)<2;1,0>
; CHECK-NEXT: and (M1_NM, 8) [[GREATER]] [[GREATER]] [[HIGH_CMP]]
; CHECK-NEXT: cmp.gt (M1_NM, 8) [[HIGH_CMP]] [[PEER_BITS]]([[ROW]],1)<2;1,0> [[ACC_BITS]]([[ROW]],1)<2;1,0>
; CHECK-NEXT: or (M1_NM, 8) [[GREATER]] [[GREATER]] [[HIGH_CMP]]
; CHECK-NEXT: ([[GREATER]]) sel (M1_NM, 8) [[COMBINED_BITS:.*]]([[ROW]],0)<2> [[ACC_BITS]]([[ROW]],0)<2;1,0> [[PEER_BITS]]([[ROW]],0)<2;1,0>
; CHECK-NEXT: ([[GREATER]]) sel (M1_NM, 8) [[COMBINED_BITS]]([[ROW]],1)<2> [[ACC_BITS]]([[ROW]],1)<2;1,0> [[PEER_BITS]]([[ROW]],1)<2;1,0>
; CHECK-NEXT: ([[HAS_PEER]]) sel (M3, 8) [[ACC:.*]]([[ROW]],0)<1> [[COMBINED:.*]]([[ROW]],0)<1;1,0> [[ACC]]([[ROW]],0)<1;1,0>
; CHECK-NOT: addr_add
; --- LLVM input --------------------------------------------------------------
define void @trim_middle_min(i32 %activeCount, i32 %destination) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %lane32 = zext i16 %lane to i32
  %group = and i32 %lane32, -5
  %member = icmp eq i32 %group, 8
  %singleton = shl i32 1, %lane32
  %mask = select i1 %member, i32 4352, i32 %singleton
  %active = icmp ult i32 %lane32, %activeCount
  br i1 %active, label %partitioned, label %exit

partitioned:
  %wide = zext i32 %lane32 to i64
  %value = add i64 %wide, 4294967295
  %result = call i64 @llvm.genx.GenISA.WavePartitioned.i64(i64 %value, i8 2, i32 %mask, i8 0, i32 0)
  %dst = inttoptr i32 %destination to <4 x float> addrspace(2490369)*
  %offset = shl i32 %lane32, 3
  %stored = insertelement <1 x i64> undef, i64 %result, i32 0
  call void @llvm.genx.GenISA.storerawvector.indexed.p2490369v4f32.v1i64(<4 x float> addrspace(2490369)* %dst, i32 %offset, <1 x i64> %stored, i32 4, i1 false)
  br label %exit

exit:
  ret void
}

declare i16 @llvm.genx.GenISA.simdLaneId() #0
declare i32 @llvm.genx.GenISA.WavePartitioned.i32(i32, i8, i32, i8, i32) #1
declare i64 @llvm.genx.GenISA.WavePartitioned.i64(i64, i8, i32, i8, i32) #1
declare void @llvm.genx.GenISA.storeraw.indexed.p2490369v4f32.i32(<4 x float> addrspace(2490369)*, i32, i32, i32, i1) #2
declare void @llvm.genx.GenISA.storerawvector.indexed.p2490369v4f32.v1i64(<4 x float> addrspace(2490369)*, i32, <1 x i64>, i32, i1) #2
attributes #0 = { nounwind readnone }
attributes #1 = { convergent inaccessiblememonly nounwind }
attributes #2 = { argmemonly nounwind writeonly }

!igc.functions = !{!0, !1, !2, !3, !4, !5}
!0 = !{void (i32, i32)* @trim_low_reduce, !100}
!1 = !{void (i32, i32)* @trim_middle_reduce, !100}
!2 = !{void (i32, i32)* @trim_last_inclusive, !100}
!3 = !{void (i32, i32)* @trim_cross_exclusive, !100}
!4 = !{void (i32, i32)* @trim_middle_mul, !100}
!5 = !{void (i32, i32)* @trim_middle_min, !100}
!100 = !{!101}
!101 = !{!"function_type", i32 0}
