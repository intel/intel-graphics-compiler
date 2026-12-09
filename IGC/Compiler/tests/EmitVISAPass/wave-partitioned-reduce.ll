;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
; REQUIRES: regkeys, shader-types
; RUN: igc_opt -platformbmg -igc-emit-visa %s -inputcs -simd-mode 16 -regkey DumpVISAASMToConsole | FileCheck %s --check-prefixes=CHECK,SINGLE,READ16,RAW
; RUN: igc_opt -platformPtl -igc-emit-visa %s -inputcs -simd-mode 32 -regkey DumpVISAASMToConsole | FileCheck %s --check-prefixes=CHECK,SINGLE,READ16,SPLIT32,WIDE,BOUNDED
; RUN: igc_opt -platformNvl -igc-emit-visa %s -inputcs -simd-mode 32 -regkey DumpVISAASMToConsole | FileCheck %s --check-prefixes=CHECK,SINGLE,WIDE,BOUNDED,READ32
; RUN: igc_opt -platformNvl -igc-emit-visa %s -inputcs -simd-mode 32 -regkey DumpVISAASMToConsole,UseVISAVarNames=1 | FileCheck %s --check-prefixes=CHECK,SINGLE,WIDE,BOUNDED,READ32
; RUN: igc_opt -platformbmg -igc-emit-visa %s -inputcs -simd-mode 32 -regkey DumpVISAASMToConsole | FileCheck %s --check-prefixes=CHECK,SINGLE,READ16,RAW,SPLIT32,WIDE,WIDERAW
; RUN: igc_opt -platformdg2 -igc-emit-visa %s -inputcs -simd-mode 32 -regkey DumpVISAASMToConsole | FileCheck %s --check-prefixes=CHECK,DUAL,RAW,WIDE,WIDERAW

; Aim: validate the emitted vISA dataflow for partitioned reduce sum.
; The entry block assigns alternating lanes to two noncontiguous partitions.
; Only lane IDs below activeCount enter the operation; the other lanes branch
; directly to exit. The ballot still contains those inactive lanes, which must
; be removed before choosing any shuffle source. Results are stored per lane.
;
; For activeCount = 7, the even partition contains values 1, 3, 5, 7:
;   lane:          0   2   4   6
;   reduction:    16  16  16  16
;   inclusive:     1   4   9  16
;   exclusive:     0   1   4   9
;
; Check every remaining doubling level (2, 4, 8, and 16 for SIMD32), following the
; peer mask into its lane index, byte offset, indirect register read, sum, and
; guarded accumulator update. NEXT checks keep each level straight-line.
; BMG/PTL SIMD32 split the indirect read; NVL uses 32 address registers.
; PTL/NVL index sanitization must feed that read, not an unrelated temporary.
; Dual SIMD16 must snapshot both halves before either accumulator is updated. This test checks instruction
; dataflow; it does not execute the shader to check its numerical output.
;
; Algorithm (all values are per lane):
;   partition = supplied_ballot & active_lane_mask
;   accumulator = input
;   for block_size = 1, 2, 4, 8 [, 16]:
;     peer_mask = partition & lanes_in_peer_block
;     peer_lane = selected_member(peer_mask), or own_lane if empty
;     peer_value = shuffle(accumulator, peer_lane)
;     accumulator = has_peer ? peer_value + accumulator : accumulator
;   store accumulator (exclusive scan first selects the preceding member).
; The sections below expand one iteration at a time; captures link producers
; to consumers even when vISA uses numbered variable names.
;
; --- Control flow: inactive lanes bypass the entire tree and store. ---
; CHECK: and (M1, [[WIDTH:16|32]]) [[PARITY:.*]](0,0)<1> [[LANE:.*]](0,0)<1;1,0> 0x1:d
; CHECK-NEXT: cmp.eq (M1, [[WIDTH]]) [[EVEN:P[0-9]+]] [[PARITY]](0,0)<1;1,0> 0x0:d
; CHECK-NEXT: ([[EVEN]]) sel (M1, [[WIDTH]]) [[BALLOT:.*]](0,0)<1> 0x55555555:d 0xaaaaaaaa:d
; CHECK: cmp.lt (M1, [[WIDTH]]) [[ACTIVE:P[0-9]+]] [[LANE_UNSIGNED:.*]](0,0)<1;1,0> [[ACTIVE_COUNT:.*]](0,0)<0;1,0>
; DUAL-NEXT: cmp.lt (M5, 16) [[ACTIVE]] {{.*}} [[ACTIVE_COUNT]](0,0)<0;1,0>
; CHECK-NEXT: (![[ACTIVE]]) goto (M1, {{16|32}}) _CSMain_002_exit
; CHECK-LABEL: _CSMain_001_partitioned:
; CHECK-NEXT: add (M1, [[WIDTH]]) [[VALUE:.*]](0,0)<1> [[LANE]](0,0)<1;1,0> 0x1:w
; DUAL-NEXT: add (M5, 16) [[VALUE_HI:.*]](0,0)<1> [[LANE_HI:.*]](0,0)<1;1,0> 0x1:w
;
; --- Initialization: intersect the partition ballot with the live mask. ---
; Algorithm: partition = ballot & execution_mask; accumulator = lane + 1.
; CHECK: setp (M1_NM, {{16|32}}) [[EXEC_FLAG:P[0-9]+]] 0x0:ud
; CHECK-NEXT: cmp.eq (M1, {{16|32}}) [[EXEC_FLAG]]
; CHECK-NEXT: mov (M1_NM, 1) [[EXEC:.*]](0,0)<1> [[EXEC_FLAG]]
; CHECK: and (M1, [[WIDTH]]) [[PARTITION:.*]](0,0)<1> [[BALLOT]](0,0)<1;1,0> [[EXEC]](0,0)<0;1,0>
; CHECK-NEXT: mov (M1, [[WIDTH]]) [[ACC:.*]](0,0)<1> [[VALUE]](0,0)<1;1,0>
; DUAL: add (M5_NM, 16) [[LANE_UW_HI:.*]](0,0)<1> [[LANE_UW_HI]](0,0)<1;1,0> 0x10:w
; DUAL: and (M5, 16) [[PARTITION_HI:.*]](0,0)<1> [[BALLOT_HI:.*]](0,0)<1;1,0> [[EXEC]](0,0)<0;1,0>
; DUAL-NEXT: mov (M5, 16) [[ACC_HI:.*]](0,0)<1> [[VALUE_HI]](0,0)<1;1,0>
;
; Adjacent lanes have different parity, so level 1 has no peers.
;
; --- Level 2: merge 2-lane blocks into 4-lane blocks. ---
; Algorithm: start = (lane ^ 2) & ~1
;            peers = partition & (0x3 << start)
;            peer = first_set_bit(peers); update iff peers != 0.
; Select the FIRST participating member of the opposite block.
; An empty peer block keeps the accumulator and uses a safe own-lane index.
; CHECK-NEXT: xor (M1, [[WIDTH]]) [[BLOCK_START:.*]](0,0)<1> [[TREE_LANE:.*]](0,0)<1;1,0> 0x2:ud
; CHECK-NEXT: and (M1, [[WIDTH]]) [[BLOCK_START]](0,0)<1> [[BLOCK_START]](0,0)<1;1,0> 0xfffffffe:ud
; CHECK-NEXT: shl (M1, [[WIDTH]]) [[PEER_MASK:.*]](0,0)<1> 0x3:ud [[BLOCK_START]](0,0)<1;1,0>
; CHECK-NEXT: and (M1, [[WIDTH]]) [[PEER_MASK]](0,0)<1> [[PARTITION]](0,0)<1;1,0> [[PEER_MASK]](0,0)<1;1,0>
; CHECK-NEXT: cmp.ne (M1, [[WIDTH]]) [[HAS_PEER:P[0-9]+]] [[PEER_MASK]](0,0)<1;1,0> 0x0:ud
; CHECK-NEXT: fbl (M1, [[WIDTH]]) [[PEER_INDEX:.*]](0,0)<1> [[PEER_MASK]](0,0)<1;1,0>
; CHECK-NEXT: ([[HAS_PEER]]) sel (M1, [[WIDTH]]) [[PEER_INDEX]](0,0)<1> [[PEER_INDEX]](0,0)<1;1,0> [[TREE_LANE]](0,0)<1;1,0>
; DUAL-NEXT: xor (M5, 16) [[BLOCK_START_HI:.*]](0,0)<1> [[TREE_LANE_HI:.*]](0,0)<1;1,0> 0x2:ud
; DUAL-NEXT: and (M5, 16) [[BLOCK_START_HI]](0,0)<1> [[BLOCK_START_HI]](0,0)<1;1,0> 0xfffffffe:ud
; DUAL-NEXT: shl (M5, 16) [[PEER_MASK_HI:.*]](0,0)<1> 0x3:ud [[BLOCK_START_HI]](0,0)<1;1,0>
; DUAL-NEXT: and (M5, 16) [[PEER_MASK_HI]](0,0)<1> [[PARTITION_HI]](0,0)<1;1,0> [[PEER_MASK_HI]](0,0)<1;1,0>
; DUAL-NEXT: cmp.ne (M5, 16) [[HAS_PEER]] [[PEER_MASK_HI]](0,0)<1;1,0> 0x0:ud
; DUAL-NEXT: fbl (M5, 16) [[PEER_INDEX_HI:.*]](0,0)<1> [[PEER_MASK_HI]](0,0)<1;1,0>
; DUAL-NEXT: ([[HAS_PEER]]) sel (M5, 16) [[PEER_INDEX_HI]](0,0)<1> [[PEER_INDEX_HI]](0,0)<1;1,0> [[TREE_LANE_HI]](0,0)<1;1,0>
; Read the previous level before writing the next accumulator.
; BOUNDED-NEXT: and (M1, 32) [[BOUNDED2:.*]](0,0)<1> [[PEER_INDEX]](0,0)<1;1,0> 0x1f:uw
; BOUNDED-NEXT: shl (M1, [[WIDTH]]) [[OFFSET2:.*]](0,0)<1> [[BOUNDED_UW2:.*]](0,0)<16;8,2> 0x2:uw
; RAW-NEXT: shl (M1, [[WIDTH]]) [[OFFSET2:.*]](0,0)<1> [[INDEX_UW:.*]](0,0)<16;8,2> 0x2:uw
; READ16-NEXT: addr_add (M1, 16) [[ADDR2:A[0-9]+]](0)<1> &[[ACC]] [[OFFSET2]](0,0)<1;1,0>
; READ16-NEXT: mov (M1, 16) [[PEER_VALUE:.*]](0,0)<1> r[[[ADDR2]](0),0]<1,0>:d
; READ32-NEXT: addr_add (M1, 32) [[ADDR2:A[0-9]+]](0)<1> &[[ACC]] [[OFFSET2]](0,0)<1;1,0>
; READ32-NEXT: mov (M1, 32) [[PEER_VALUE:.*]](0,0)<1> r[[[ADDR2]](0),0]<1,0>:d
; SPLIT32-NEXT: addr_add (M5, 16) [[ADDR2]](0)<1> &[[ACC]] [[OFFSET2]](0,16)<1;1,0>
; SPLIT32-NEXT: mov (M5, 16) [[PEER_VALUE]](1,0)<1> r[[[ADDR2]](0),0]<1,0>:d
; DUAL-NEXT: mov (M1, 16) [[SNAPSHOT2:.*]](0,0)<1> [[ACC]](0,0)<1;1,0>
; DUAL-NEXT: mov (M5, 16) [[SNAPSHOT2]](2,0)<1> [[ACC_HI]](0,0)<1;1,0>
; DUAL-NEXT: shl (M5, 16) [[OFFSET_HI2:.*]](0,0)<1> [[INDEX_HI_UW:.*]](0,0)<16;8,2> 0x2:uw
; DUAL-NEXT: addr_add (M1, 16) [[ADDR2:A[0-9]+]](0)<1> &[[SNAPSHOT2]] [[OFFSET2]](0,0)<1;1,0>
; DUAL-NEXT: mov (M1, 16) [[PEER_VALUE:.*]](0,0)<1> r[[[ADDR2]](0),0]<1,0>:d
; DUAL-NEXT: addr_add (M5, 16) [[ADDR2]](0)<1> &[[SNAPSHOT2]] [[OFFSET_HI2]](0,0)<1;1,0>
; DUAL-NEXT: mov (M5, 16) [[PEER_VALUE_HI:.*]](0,0)<1> r[[[ADDR2]](0),0]<1,0>:d
; CHECK-NEXT: add (M1, [[WIDTH]]) [[COMBINED:.*]](0,0)<1> [[PEER_VALUE]](0,0)<1;1,0> [[ACC]](0,0)<1;1,0>
; CHECK-NEXT: ([[HAS_PEER]]) sel (M1, [[WIDTH]]) [[ACC]](0,0)<1> [[COMBINED]](0,0)<1;1,0> [[ACC]](0,0)<1;1,0>
; DUAL-NEXT: add (M5, 16) [[COMBINED_HI:.*]](0,0)<1> [[PEER_VALUE_HI]](0,0)<1;1,0> [[ACC_HI]](0,0)<1;1,0>
; DUAL-NEXT: ([[HAS_PEER]]) sel (M5, 16) [[ACC_HI]](0,0)<1> [[COMBINED_HI]](0,0)<1;1,0> [[ACC_HI]](0,0)<1;1,0>
;
; --- Level 4: merge 4-lane blocks into 8-lane blocks. ---
; Algorithm: start = (lane ^ 4) & ~3
;            peers = partition & (0xf << start)
;            peer = first_set_bit(peers); update iff peers != 0.
; Select the FIRST participating member of the opposite block.
; An empty peer block keeps the accumulator and uses a safe own-lane index.
; CHECK-NEXT: xor (M1, [[WIDTH]]) [[BLOCK_START]](0,0)<1> [[TREE_LANE]](0,0)<1;1,0> 0x4:ud
; CHECK-NEXT: and (M1, [[WIDTH]]) [[BLOCK_START]](0,0)<1> [[BLOCK_START]](0,0)<1;1,0> 0xfffffffc:ud
; CHECK-NEXT: shl (M1, [[WIDTH]]) [[PEER_MASK]](0,0)<1> 0xf:ud [[BLOCK_START]](0,0)<1;1,0>
; CHECK-NEXT: and (M1, [[WIDTH]]) [[PEER_MASK]](0,0)<1> [[PARTITION]](0,0)<1;1,0> [[PEER_MASK]](0,0)<1;1,0>
; CHECK-NEXT: cmp.ne (M1, [[WIDTH]]) [[HAS_PEER]] [[PEER_MASK]](0,0)<1;1,0> 0x0:ud
; CHECK-NEXT: fbl (M1, [[WIDTH]]) [[PEER_INDEX]](0,0)<1> [[PEER_MASK]](0,0)<1;1,0>
; CHECK-NEXT: ([[HAS_PEER]]) sel (M1, [[WIDTH]]) [[PEER_INDEX]](0,0)<1> [[PEER_INDEX]](0,0)<1;1,0> [[TREE_LANE]](0,0)<1;1,0>
; DUAL-NEXT: xor (M5, 16) [[BLOCK_START_HI]](0,0)<1> [[TREE_LANE_HI]](0,0)<1;1,0> 0x4:ud
; DUAL-NEXT: and (M5, 16) [[BLOCK_START_HI]](0,0)<1> [[BLOCK_START_HI]](0,0)<1;1,0> 0xfffffffc:ud
; DUAL-NEXT: shl (M5, 16) [[PEER_MASK_HI]](0,0)<1> 0xf:ud [[BLOCK_START_HI]](0,0)<1;1,0>
; DUAL-NEXT: and (M5, 16) [[PEER_MASK_HI]](0,0)<1> [[PARTITION_HI]](0,0)<1;1,0> [[PEER_MASK_HI]](0,0)<1;1,0>
; DUAL-NEXT: cmp.ne (M5, 16) [[HAS_PEER]] [[PEER_MASK_HI]](0,0)<1;1,0> 0x0:ud
; DUAL-NEXT: fbl (M5, 16) [[PEER_INDEX_HI]](0,0)<1> [[PEER_MASK_HI]](0,0)<1;1,0>
; DUAL-NEXT: ([[HAS_PEER]]) sel (M5, 16) [[PEER_INDEX_HI]](0,0)<1> [[PEER_INDEX_HI]](0,0)<1;1,0> [[TREE_LANE_HI]](0,0)<1;1,0>
; Read the previous level before writing the next accumulator.
; BOUNDED-NEXT: and (M1, 32) [[BOUNDED4:.*]](0,0)<1> [[PEER_INDEX]](0,0)<1;1,0> 0x1f:uw
; BOUNDED-NEXT: shl (M1, [[WIDTH]]) [[OFFSET4:.*]](0,0)<1> [[BOUNDED_UW4:.*]](0,0)<16;8,2> 0x2:uw
; RAW-NEXT: shl (M1, [[WIDTH]]) [[OFFSET4:.*]](0,0)<1> [[INDEX_UW]](0,0)<16;8,2> 0x2:uw
; READ16-NEXT: addr_add (M1, 16) [[ADDR4:A[0-9]+]](0)<1> &[[ACC]] [[OFFSET4]](0,0)<1;1,0>
; READ16-NEXT: mov (M1, 16) [[PEER_VALUE]](0,0)<1> r[[[ADDR4]](0),0]<1,0>:d
; READ32-NEXT: addr_add (M1, 32) [[ADDR4:A[0-9]+]](0)<1> &[[ACC]] [[OFFSET4]](0,0)<1;1,0>
; READ32-NEXT: mov (M1, 32) [[PEER_VALUE]](0,0)<1> r[[[ADDR4]](0),0]<1,0>:d
; SPLIT32-NEXT: addr_add (M5, 16) [[ADDR4]](0)<1> &[[ACC]] [[OFFSET4]](0,16)<1;1,0>
; SPLIT32-NEXT: mov (M5, 16) [[PEER_VALUE]](1,0)<1> r[[[ADDR4]](0),0]<1,0>:d
; DUAL-NEXT: mov (M1, 16) [[SNAPSHOT4:.*]](0,0)<1> [[ACC]](0,0)<1;1,0>
; DUAL-NEXT: mov (M5, 16) [[SNAPSHOT4]](2,0)<1> [[ACC_HI]](0,0)<1;1,0>
; DUAL-NEXT: shl (M5, 16) [[OFFSET_HI4:.*]](0,0)<1> [[INDEX_HI_UW]](0,0)<16;8,2> 0x2:uw
; DUAL-NEXT: addr_add (M1, 16) [[ADDR4:A[0-9]+]](0)<1> &[[SNAPSHOT4]] [[OFFSET4]](0,0)<1;1,0>
; DUAL-NEXT: mov (M1, 16) [[PEER_VALUE]](0,0)<1> r[[[ADDR4]](0),0]<1,0>:d
; DUAL-NEXT: addr_add (M5, 16) [[ADDR4]](0)<1> &[[SNAPSHOT4]] [[OFFSET_HI4]](0,0)<1;1,0>
; DUAL-NEXT: mov (M5, 16) [[PEER_VALUE_HI]](0,0)<1> r[[[ADDR4]](0),0]<1,0>:d
; CHECK-NEXT: add (M1, [[WIDTH]]) [[COMBINED]](0,0)<1> [[PEER_VALUE]](0,0)<1;1,0> [[ACC]](0,0)<1;1,0>
; CHECK-NEXT: ([[HAS_PEER]]) sel (M1, [[WIDTH]]) [[ACC]](0,0)<1> [[COMBINED]](0,0)<1;1,0> [[ACC]](0,0)<1;1,0>
; DUAL-NEXT: add (M5, 16) [[COMBINED_HI]](0,0)<1> [[PEER_VALUE_HI]](0,0)<1;1,0> [[ACC_HI]](0,0)<1;1,0>
; DUAL-NEXT: ([[HAS_PEER]]) sel (M5, 16) [[ACC_HI]](0,0)<1> [[COMBINED_HI]](0,0)<1;1,0> [[ACC_HI]](0,0)<1;1,0>
;
; --- Level 8: merge 8-lane blocks into 16-lane blocks. ---
; Algorithm: start = (lane ^ 8) & ~7
;            peers = partition & (0xff << start)
;            peer = first_set_bit(peers); update iff peers != 0.
; Select the FIRST participating member of the opposite block.
; An empty peer block keeps the accumulator and uses a safe own-lane index.
; CHECK-NEXT: xor (M1, [[WIDTH]]) [[BLOCK_START]](0,0)<1> [[TREE_LANE]](0,0)<1;1,0> 0x8:ud
; CHECK-NEXT: and (M1, [[WIDTH]]) [[BLOCK_START]](0,0)<1> [[BLOCK_START]](0,0)<1;1,0> 0xfffffff8:ud
; CHECK-NEXT: shl (M1, [[WIDTH]]) [[PEER_MASK]](0,0)<1> 0xff:ud [[BLOCK_START]](0,0)<1;1,0>
; CHECK-NEXT: and (M1, [[WIDTH]]) [[PEER_MASK]](0,0)<1> [[PARTITION]](0,0)<1;1,0> [[PEER_MASK]](0,0)<1;1,0>
; CHECK-NEXT: cmp.ne (M1, [[WIDTH]]) [[HAS_PEER]] [[PEER_MASK]](0,0)<1;1,0> 0x0:ud
; CHECK-NEXT: fbl (M1, [[WIDTH]]) [[PEER_INDEX]](0,0)<1> [[PEER_MASK]](0,0)<1;1,0>
; CHECK-NEXT: ([[HAS_PEER]]) sel (M1, [[WIDTH]]) [[PEER_INDEX]](0,0)<1> [[PEER_INDEX]](0,0)<1;1,0> [[TREE_LANE]](0,0)<1;1,0>
; DUAL-NEXT: xor (M5, 16) [[BLOCK_START_HI]](0,0)<1> [[TREE_LANE_HI]](0,0)<1;1,0> 0x8:ud
; DUAL-NEXT: and (M5, 16) [[BLOCK_START_HI]](0,0)<1> [[BLOCK_START_HI]](0,0)<1;1,0> 0xfffffff8:ud
; DUAL-NEXT: shl (M5, 16) [[PEER_MASK_HI]](0,0)<1> 0xff:ud [[BLOCK_START_HI]](0,0)<1;1,0>
; DUAL-NEXT: and (M5, 16) [[PEER_MASK_HI]](0,0)<1> [[PARTITION_HI]](0,0)<1;1,0> [[PEER_MASK_HI]](0,0)<1;1,0>
; DUAL-NEXT: cmp.ne (M5, 16) [[HAS_PEER]] [[PEER_MASK_HI]](0,0)<1;1,0> 0x0:ud
; DUAL-NEXT: fbl (M5, 16) [[PEER_INDEX_HI]](0,0)<1> [[PEER_MASK_HI]](0,0)<1;1,0>
; DUAL-NEXT: ([[HAS_PEER]]) sel (M5, 16) [[PEER_INDEX_HI]](0,0)<1> [[PEER_INDEX_HI]](0,0)<1;1,0> [[TREE_LANE_HI]](0,0)<1;1,0>
; Read the previous level before writing the next accumulator.
; BOUNDED-NEXT: and (M1, 32) [[BOUNDED8:.*]](0,0)<1> [[PEER_INDEX]](0,0)<1;1,0> 0x1f:uw
; BOUNDED-NEXT: shl (M1, [[WIDTH]]) [[OFFSET8:.*]](0,0)<1> [[BOUNDED_UW8:.*]](0,0)<16;8,2> 0x2:uw
; RAW-NEXT: shl (M1, [[WIDTH]]) [[OFFSET8:.*]](0,0)<1> [[INDEX_UW]](0,0)<16;8,2> 0x2:uw
; READ16-NEXT: addr_add (M1, 16) [[ADDR8:A[0-9]+]](0)<1> &[[ACC]] [[OFFSET8]](0,0)<1;1,0>
; READ16-NEXT: mov (M1, 16) [[PEER_VALUE]](0,0)<1> r[[[ADDR8]](0),0]<1,0>:d
; READ32-NEXT: addr_add (M1, 32) [[ADDR8:A[0-9]+]](0)<1> &[[ACC]] [[OFFSET8]](0,0)<1;1,0>
; READ32-NEXT: mov (M1, 32) [[PEER_VALUE]](0,0)<1> r[[[ADDR8]](0),0]<1,0>:d
; SPLIT32-NEXT: addr_add (M5, 16) [[ADDR8]](0)<1> &[[ACC]] [[OFFSET8]](0,16)<1;1,0>
; SPLIT32-NEXT: mov (M5, 16) [[PEER_VALUE]](1,0)<1> r[[[ADDR8]](0),0]<1,0>:d
; DUAL-NEXT: mov (M1, 16) [[SNAPSHOT8:.*]](0,0)<1> [[ACC]](0,0)<1;1,0>
; DUAL-NEXT: mov (M5, 16) [[SNAPSHOT8]](2,0)<1> [[ACC_HI]](0,0)<1;1,0>
; DUAL-NEXT: shl (M5, 16) [[OFFSET_HI8:.*]](0,0)<1> [[INDEX_HI_UW]](0,0)<16;8,2> 0x2:uw
; DUAL-NEXT: addr_add (M1, 16) [[ADDR8:A[0-9]+]](0)<1> &[[SNAPSHOT8]] [[OFFSET8]](0,0)<1;1,0>
; DUAL-NEXT: mov (M1, 16) [[PEER_VALUE]](0,0)<1> r[[[ADDR8]](0),0]<1,0>:d
; DUAL-NEXT: addr_add (M5, 16) [[ADDR8]](0)<1> &[[SNAPSHOT8]] [[OFFSET_HI8]](0,0)<1;1,0>
; DUAL-NEXT: mov (M5, 16) [[PEER_VALUE_HI]](0,0)<1> r[[[ADDR8]](0),0]<1,0>:d
; CHECK-NEXT: add (M1, [[WIDTH]]) [[COMBINED]](0,0)<1> [[PEER_VALUE]](0,0)<1;1,0> [[ACC]](0,0)<1;1,0>
; CHECK-NEXT: ([[HAS_PEER]]) sel (M1, [[WIDTH]]) [[ACC]](0,0)<1> [[COMBINED]](0,0)<1;1,0> [[ACC]](0,0)<1;1,0>
; DUAL-NEXT: add (M5, 16) [[COMBINED_HI]](0,0)<1> [[PEER_VALUE_HI]](0,0)<1;1,0> [[ACC_HI]](0,0)<1;1,0>
; DUAL-NEXT: ([[HAS_PEER]]) sel (M5, 16) [[ACC_HI]](0,0)<1> [[COMBINED_HI]](0,0)<1;1,0> [[ACC_HI]](0,0)<1;1,0>
;
; --- Level 16: merge 16-lane blocks into 32-lane blocks. ---
; Algorithm: start = (lane ^ 16) & ~15
;            peers = partition & (0xffff << start)
;            peer = first_set_bit(peers); update iff peers != 0.
; Select the FIRST participating member of the opposite block.
; An empty peer block keeps the accumulator and uses a safe own-lane index.
; WIDE-NEXT: xor (M1, [[WIDTH]]) [[BLOCK_START]](0,0)<1> [[TREE_LANE]](0,0)<1;1,0> 0x10:ud
; WIDE-NEXT: and (M1, [[WIDTH]]) [[BLOCK_START]](0,0)<1> [[BLOCK_START]](0,0)<1;1,0> 0xfffffff0:ud
; WIDE-NEXT: shl (M1, [[WIDTH]]) [[PEER_MASK]](0,0)<1> 0xffff:ud [[BLOCK_START]](0,0)<1;1,0>
; WIDE-NEXT: and (M1, [[WIDTH]]) [[PEER_MASK]](0,0)<1> [[PARTITION]](0,0)<1;1,0> [[PEER_MASK]](0,0)<1;1,0>
; WIDE-NEXT: cmp.ne (M1, [[WIDTH]]) [[HAS_PEER]] [[PEER_MASK]](0,0)<1;1,0> 0x0:ud
; WIDE-NEXT: fbl (M1, [[WIDTH]]) [[PEER_INDEX]](0,0)<1> [[PEER_MASK]](0,0)<1;1,0>
; WIDE-NEXT: ([[HAS_PEER]]) sel (M1, [[WIDTH]]) [[PEER_INDEX]](0,0)<1> [[PEER_INDEX]](0,0)<1;1,0> [[TREE_LANE]](0,0)<1;1,0>
; DUAL-NEXT: xor (M5, 16) [[BLOCK_START_HI]](0,0)<1> [[TREE_LANE_HI]](0,0)<1;1,0> 0x10:ud
; DUAL-NEXT: and (M5, 16) [[BLOCK_START_HI]](0,0)<1> [[BLOCK_START_HI]](0,0)<1;1,0> 0xfffffff0:ud
; DUAL-NEXT: shl (M5, 16) [[PEER_MASK_HI]](0,0)<1> 0xffff:ud [[BLOCK_START_HI]](0,0)<1;1,0>
; DUAL-NEXT: and (M5, 16) [[PEER_MASK_HI]](0,0)<1> [[PARTITION_HI]](0,0)<1;1,0> [[PEER_MASK_HI]](0,0)<1;1,0>
; DUAL-NEXT: cmp.ne (M5, 16) [[HAS_PEER]] [[PEER_MASK_HI]](0,0)<1;1,0> 0x0:ud
; DUAL-NEXT: fbl (M5, 16) [[PEER_INDEX_HI]](0,0)<1> [[PEER_MASK_HI]](0,0)<1;1,0>
; DUAL-NEXT: ([[HAS_PEER]]) sel (M5, 16) [[PEER_INDEX_HI]](0,0)<1> [[PEER_INDEX_HI]](0,0)<1;1,0> [[TREE_LANE_HI]](0,0)<1;1,0>
; Read the previous level before writing the next accumulator.
; BOUNDED-NEXT: and (M1, 32) [[BOUNDED16:.*]](0,0)<1> [[PEER_INDEX]](0,0)<1;1,0> 0x1f:uw
; BOUNDED-NEXT: shl (M1, [[WIDTH]]) [[OFFSET16:.*]](0,0)<1> [[BOUNDED_UW16:.*]](0,0)<16;8,2> 0x2:uw
; WIDERAW-NEXT: shl (M1, [[WIDTH]]) [[OFFSET16:.*]](0,0)<1> [[INDEX_UW]](0,0)<16;8,2> 0x2:uw
; SPLIT32-NEXT: addr_add (M1, 16) [[ADDR16:A[0-9]+]](0)<1> &[[ACC]] [[OFFSET16]](0,0)<1;1,0>
; SPLIT32-NEXT: mov (M1, 16) [[PEER_VALUE]](0,0)<1> r[[[ADDR16]](0),0]<1,0>:d
; READ32-NEXT: addr_add (M1, 32) [[ADDR16:A[0-9]+]](0)<1> &[[ACC]] [[OFFSET16]](0,0)<1;1,0>
; READ32-NEXT: mov (M1, 32) [[PEER_VALUE]](0,0)<1> r[[[ADDR16]](0),0]<1,0>:d
; SPLIT32-NEXT: addr_add (M5, 16) [[ADDR16]](0)<1> &[[ACC]] [[OFFSET16]](0,16)<1;1,0>
; SPLIT32-NEXT: mov (M5, 16) [[PEER_VALUE]](1,0)<1> r[[[ADDR16]](0),0]<1,0>:d
; DUAL-NEXT: mov (M1, 16) [[SNAPSHOT16:.*]](0,0)<1> [[ACC]](0,0)<1;1,0>
; DUAL-NEXT: mov (M5, 16) [[SNAPSHOT16]](2,0)<1> [[ACC_HI]](0,0)<1;1,0>
; DUAL-NEXT: shl (M5, 16) [[OFFSET_HI16:.*]](0,0)<1> [[INDEX_HI_UW]](0,0)<16;8,2> 0x2:uw
; DUAL-NEXT: addr_add (M1, 16) [[ADDR16:A[0-9]+]](0)<1> &[[SNAPSHOT16]] [[OFFSET16]](0,0)<1;1,0>
; DUAL-NEXT: mov (M1, 16) [[PEER_VALUE]](0,0)<1> r[[[ADDR16]](0),0]<1,0>:d
; DUAL-NEXT: addr_add (M5, 16) [[ADDR16]](0)<1> &[[SNAPSHOT16]] [[OFFSET_HI16]](0,0)<1;1,0>
; DUAL-NEXT: mov (M5, 16) [[PEER_VALUE_HI]](0,0)<1> r[[[ADDR16]](0),0]<1,0>:d
; WIDE-NEXT: add (M1, [[WIDTH]]) [[COMBINED]](0,0)<1> [[PEER_VALUE]](0,0)<1;1,0> [[ACC]](0,0)<1;1,0>
; WIDE-NEXT: ([[HAS_PEER]]) sel (M1, [[WIDTH]]) [[ACC]](0,0)<1> [[COMBINED]](0,0)<1;1,0> [[ACC]](0,0)<1;1,0>
; DUAL-NEXT: add (M5, 16) [[COMBINED_HI]](0,0)<1> [[PEER_VALUE_HI]](0,0)<1;1,0> [[ACC_HI]](0,0)<1;1,0>
; DUAL-NEXT: ([[HAS_PEER]]) sel (M5, 16) [[ACC_HI]](0,0)<1> [[COMBINED_HI]](0,0)<1;1,0> [[ACC_HI]](0,0)<1;1,0>
;
; --- Result: publish the final accumulator after all tree levels. ---
; CHECK-NEXT: mov (M1, [[WIDTH]]) [[RESULT:.*]](0,0)<1> [[ACC]](0,0)<1;1,0>
; DUAL-NEXT: mov (M5, 16) [[RESULT_HI:.*]](0,0)<1> [[ACC_HI]](0,0)<1;1,0>
; CHECK: mov (M1, [[WIDTH]]) [[STORED:.*]](0,0)<1> [[RESULT]](0,0)<1;1,0>
; SINGLE: lsc_store.ugm (M1, [[WIDTH]]) {{.*}} [[STORED]]:d32
; DUAL: scatter_scaled.4 (M1, 16) %bss 0x0:ud [[STORE_OFFSET:.*]].0 [[STORED]].0
; DUAL: mov (M5, 16) [[STORED_HI:.*]](0,0)<1> [[RESULT_HI]](0,0)<1;1,0>
; DUAL: scatter_scaled.4 (M5, 16) %bss 0x0:ud [[STORE_OFFSET_HI:.*]].0 [[STORED_HI]].0
; CHECK-LABEL: _CSMain_002_exit:
; CHECK-NEXT: ret (M1, 1)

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
  %result = call i32 @llvm.genx.GenISA.WavePartitioned.i32(i32 %value, i8 0, i32 %ballot, i8 0, i32 0)
  %dst = inttoptr i32 %destination to <4 x float> addrspace(2490369)*
  %offset = shl i32 %lane32, 2
  %stored = insertelement <1 x i32> undef, i32 %result, i32 0
  call void @llvm.genx.GenISA.storerawvector.indexed.p2490369v4f32.v1i32(<4 x float> addrspace(2490369)* %dst, i32 %offset, <1 x i32> %stored, i32 4, i1 false)
  br label %exit

exit:
  ret void
}

declare i16 @llvm.genx.GenISA.simdLaneId() #1
declare i32 @llvm.genx.GenISA.WavePartitioned.i32(i32, i8, i32, i8, i32) #2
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
