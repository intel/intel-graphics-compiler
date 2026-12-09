;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
; REQUIRES: regkeys, shader-types
; RUN: igc_opt -platformbmg -igc-emit-visa %s -inputcs -simd-mode 16 -regkey DumpVISAASMToConsole | FileCheck %s --check-prefixes=CHECK,SINGLE,READ16,RAW,TRIM8
; RUN: igc_opt -platformPtl -igc-emit-visa %s -inputcs -simd-mode 32 -regkey DumpVISAASMToConsole | FileCheck %s --check-prefixes=CHECK,SINGLE,READ16,SPLIT32,WIDE,BOUNDED,KEEP32
; RUN: igc_opt -platformNvl -igc-emit-visa %s -inputcs -simd-mode 32 -regkey DumpVISAASMToConsole | FileCheck %s --check-prefixes=CHECK,SINGLE,WIDE,BOUNDED,READ32,KEEP32
; RUN: igc_opt -platformNvl -igc-emit-visa %s -inputcs -simd-mode 32 -regkey DumpVISAASMToConsole,UseVISAVarNames=1 | FileCheck %s --check-prefixes=CHECK,SINGLE,WIDE,BOUNDED,READ32,KEEP32
; RUN: igc_opt -platformbmg -igc-emit-visa %s -inputcs -simd-mode 32 -regkey DumpVISAASMToConsole | FileCheck %s --check-prefixes=CHECK,SINGLE,READ16,RAW,SPLIT32,WIDE,KEEP32
; RUN: igc_opt -platformdg2 -igc-emit-visa %s -inputcs -simd-mode 32 -regkey DumpVISAASMToConsole | FileCheck %s --check-prefixes=CHECK,DUAL,RAW,WIDE,TRIM8

; Aim: validate the emitted vISA dataflow for partitioned exclusive sum.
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
; Algorithm: start = lane & ~3
;            peers = partition & (0x3 << start)
;            peer = last_set_bit(peers)
;            update iff (lane & 2) != 0 && peers != 0.
; Only the upper block consumes the LAST member of the preceding block.
; An empty lower block keeps the current prefix and uses a safe own-lane index.
; CHECK-NEXT: and (M1, [[WIDTH]]) [[BLOCK_START:.*]](0,0)<1> [[TREE_LANE:.*]](0,0)<1;1,0> 0xfffffffc:ud
; CHECK-NEXT: and (M1, [[WIDTH]]) [[UPPER_BIT:.*]](0,0)<1> [[TREE_LANE]](0,0)<1;1,0> 0x2:ud
; CHECK-NEXT: cmp.ne (M1, [[WIDTH]]) [[UPPER:P[0-9]+]] [[UPPER_BIT]](0,0)<1;1,0> 0x0:ud
; CHECK-NEXT: shl (M1, [[WIDTH]]) [[PEER_MASK:.*]](0,0)<1> 0x3:ud [[BLOCK_START]](0,0)<1;1,0>
; CHECK-NEXT: and (M1, [[WIDTH]]) [[PEER_MASK]](0,0)<1> [[PARTITION]](0,0)<1;1,0> [[PEER_MASK]](0,0)<1;1,0>
; CHECK-NEXT: cmp.ne (M1, [[WIDTH]]) [[HAS_PEER:P[0-9]+]] [[PEER_MASK]](0,0)<1;1,0> 0x0:ud
; CHECK-NEXT: and (M1, [[WIDTH]]) [[HAS_PEER]] [[HAS_PEER]] [[UPPER]]
; CHECK-NEXT: fbh (M1, [[WIDTH]]) [[PEER_INDEX:.*]](0,0)<1> [[PEER_MASK]](0,0)<1;1,0>
; CHECK-NEXT: add (M1, [[WIDTH]]) [[PEER_INDEX]](0,0)<1> 0x1f:ud (-)[[PEER_INDEX]](0,0)<1;1,0>
; CHECK-NEXT: ([[HAS_PEER]]) sel (M1, [[WIDTH]]) [[PEER_INDEX]](0,0)<1> [[PEER_INDEX]](0,0)<1;1,0> [[TREE_LANE]](0,0)<1;1,0>
; DUAL-NEXT: and (M5, 16) [[BLOCK_START_HI:.*]](0,0)<1> [[TREE_LANE_HI:.*]](0,0)<1;1,0> 0xfffffffc:ud
; DUAL-NEXT: and (M5, 16) [[UPPER_BIT_HI:.*]](0,0)<1> [[TREE_LANE_HI]](0,0)<1;1,0> 0x2:ud
; DUAL-NEXT: cmp.ne (M5, 16) [[UPPER]] [[UPPER_BIT_HI]](0,0)<1;1,0> 0x0:ud
; DUAL-NEXT: shl (M5, 16) [[PEER_MASK_HI:.*]](0,0)<1> 0x3:ud [[BLOCK_START_HI]](0,0)<1;1,0>
; DUAL-NEXT: and (M5, 16) [[PEER_MASK_HI]](0,0)<1> [[PARTITION_HI]](0,0)<1;1,0> [[PEER_MASK_HI]](0,0)<1;1,0>
; DUAL-NEXT: cmp.ne (M5, 16) [[HAS_PEER]] [[PEER_MASK_HI]](0,0)<1;1,0> 0x0:ud
; DUAL-NEXT: and (M5, 16) [[HAS_PEER]] [[HAS_PEER]] [[UPPER]]
; DUAL-NEXT: fbh (M5, 16) [[PEER_INDEX_HI:.*]](0,0)<1> [[PEER_MASK_HI]](0,0)<1;1,0>
; DUAL-NEXT: add (M5, 16) [[PEER_INDEX_HI]](0,0)<1> 0x1f:ud (-)[[PEER_INDEX_HI]](0,0)<1;1,0>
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
; Algorithm: start = lane & ~7
;            peers = partition & (0xf << start)
;            peer = last_set_bit(peers)
;            update iff (lane & 4) != 0 && peers != 0.
; Only the upper block consumes the LAST member of the preceding block.
; An empty lower block keeps the current prefix and uses a safe own-lane index.
; CHECK-NEXT: and (M1, [[WIDTH]]) [[BLOCK_START]](0,0)<1> [[TREE_LANE]](0,0)<1;1,0> 0xfffffff8:ud
; CHECK-NEXT: and (M1, [[WIDTH]]) [[UPPER_BIT]](0,0)<1> [[TREE_LANE]](0,0)<1;1,0> 0x4:ud
; CHECK-NEXT: cmp.ne (M1, [[WIDTH]]) [[UPPER]] [[UPPER_BIT]](0,0)<1;1,0> 0x0:ud
; CHECK-NEXT: shl (M1, [[WIDTH]]) [[PEER_MASK]](0,0)<1> 0xf:ud [[BLOCK_START]](0,0)<1;1,0>
; CHECK-NEXT: and (M1, [[WIDTH]]) [[PEER_MASK]](0,0)<1> [[PARTITION]](0,0)<1;1,0> [[PEER_MASK]](0,0)<1;1,0>
; CHECK-NEXT: cmp.ne (M1, [[WIDTH]]) [[HAS_PEER]] [[PEER_MASK]](0,0)<1;1,0> 0x0:ud
; CHECK-NEXT: and (M1, [[WIDTH]]) [[HAS_PEER]] [[HAS_PEER]] [[UPPER]]
; CHECK-NEXT: fbh (M1, [[WIDTH]]) [[PEER_INDEX]](0,0)<1> [[PEER_MASK]](0,0)<1;1,0>
; CHECK-NEXT: add (M1, [[WIDTH]]) [[PEER_INDEX]](0,0)<1> 0x1f:ud (-)[[PEER_INDEX]](0,0)<1;1,0>
; CHECK-NEXT: ([[HAS_PEER]]) sel (M1, [[WIDTH]]) [[PEER_INDEX]](0,0)<1> [[PEER_INDEX]](0,0)<1;1,0> [[TREE_LANE]](0,0)<1;1,0>
; DUAL-NEXT: and (M5, 16) [[BLOCK_START_HI]](0,0)<1> [[TREE_LANE_HI]](0,0)<1;1,0> 0xfffffff8:ud
; DUAL-NEXT: and (M5, 16) [[UPPER_BIT_HI]](0,0)<1> [[TREE_LANE_HI]](0,0)<1;1,0> 0x4:ud
; DUAL-NEXT: cmp.ne (M5, 16) [[UPPER]] [[UPPER_BIT_HI]](0,0)<1;1,0> 0x0:ud
; DUAL-NEXT: shl (M5, 16) [[PEER_MASK_HI]](0,0)<1> 0xf:ud [[BLOCK_START_HI]](0,0)<1;1,0>
; DUAL-NEXT: and (M5, 16) [[PEER_MASK_HI]](0,0)<1> [[PARTITION_HI]](0,0)<1;1,0> [[PEER_MASK_HI]](0,0)<1;1,0>
; DUAL-NEXT: cmp.ne (M5, 16) [[HAS_PEER]] [[PEER_MASK_HI]](0,0)<1;1,0> 0x0:ud
; DUAL-NEXT: and (M5, 16) [[HAS_PEER]] [[HAS_PEER]] [[UPPER]]
; DUAL-NEXT: fbh (M5, 16) [[PEER_INDEX_HI]](0,0)<1> [[PEER_MASK_HI]](0,0)<1;1,0>
; DUAL-NEXT: add (M5, 16) [[PEER_INDEX_HI]](0,0)<1> 0x1f:ud (-)[[PEER_INDEX_HI]](0,0)<1;1,0>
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
; --- Level 8: only the upper eight lanes of each block receive a prefix. ---
; SIMD16 instances trim to SIMD8/M3 and SIMD8/M7. Native SIMD32 retains one
; range covering both upper blocks. TRIM8/KEEP32 require the exact mask and
; width for each RUN; shared checks reuse that pair. Lower lanes remain sources.
; TRIM8-NEXT: and ([[CONTROL8:M3, 8]]) [[BLOCK_START]]([[ROW8:.*]],[[COL8:.*]])<1> [[TREE_LANE]]([[ROW8]],[[COL8]])<1;1,0> 0xfffffff0:ud
; KEEP32-NEXT: and ([[CONTROL8:M1, 32]]) [[BLOCK_START]]([[ROW8:.*]],[[COL8:.*]])<1> [[TREE_LANE]]([[ROW8]],[[COL8]])<1;1,0> 0xfffffff0:ud
; CHECK-NEXT: and ([[CONTROL8]]) [[UPPER_BIT]]([[ROW8]],[[COL8]])<1> [[TREE_LANE]]([[ROW8]],[[COL8]])<1;1,0> 0x8:ud
; CHECK-NEXT: cmp.ne ([[CONTROL8]]) [[UPPER]] [[UPPER_BIT]]([[ROW8]],[[COL8]])<1;1,0> 0x0:ud
; CHECK-NEXT: shl ([[CONTROL8]]) [[PEER_MASK]]([[ROW8]],[[COL8]])<1> 0xff:ud [[BLOCK_START]]([[ROW8]],[[COL8]])<1;1,0>
; CHECK-NEXT: and ([[CONTROL8]]) [[PEER_MASK]]([[ROW8]],[[COL8]])<1> [[PARTITION]]([[ROW8]],[[COL8]])<1;1,0> [[PEER_MASK]]([[ROW8]],[[COL8]])<1;1,0>
; CHECK-NEXT: cmp.ne ([[CONTROL8]]) [[HAS_PEER]] [[PEER_MASK]]([[ROW8]],[[COL8]])<1;1,0> 0x0:ud
; CHECK-NEXT: and ([[CONTROL8]]) [[HAS_PEER]] [[HAS_PEER]] [[UPPER]]
; CHECK-NEXT: fbh ([[CONTROL8]]) [[PEER_INDEX]]([[ROW8]],[[COL8]])<1> [[PEER_MASK]]([[ROW8]],[[COL8]])<1;1,0>
; CHECK-NEXT: add ([[CONTROL8]]) [[PEER_INDEX]]([[ROW8]],[[COL8]])<1> 0x1f:ud (-)[[PEER_INDEX]]([[ROW8]],[[COL8]])<1;1,0>
; CHECK-NEXT: ([[HAS_PEER]]) sel ([[CONTROL8]]) [[PEER_INDEX]]([[ROW8]],[[COL8]])<1> [[PEER_INDEX]]([[ROW8]],[[COL8]])<1;1,0> [[TREE_LANE]]([[ROW8]],[[COL8]])<1;1,0>
; DUAL: ([[HAS_PEER]]) sel (M7, 8) [[PEER_INDEX_HI]](1,0)<1> [[PEER_INDEX_HI]](1,0)<1;1,0> [[TREE_LANE_HI]](1,0)<1;1,0>
; DUAL-NEXT: mov (M1, 16) [[SNAPSHOT8:.*]](0,0)<1> [[ACC]](0,0)<1;1,0>
; DUAL-NEXT: mov (M5, 16) [[SNAPSHOT8]](2,0)<1> [[ACC_HI]](0,0)<1;1,0>
; TRIM8: addr_add ([[GATHER8:M3, 8]]) [[ADDR8:A[0-9]+]](0)<1> &[[SOURCE8:.*]] [[OFFSET8:.*]](0,0)<1;1,0>
; SPLIT32: addr_add ([[GATHER8:M1, 16]]) [[ADDR8:A[0-9]+]](0)<1> &[[SOURCE8:.*]] [[OFFSET8:.*]](0,0)<1;1,0>
; READ32: addr_add ([[GATHER8:M1, 32]]) [[ADDR8:A[0-9]+]](0)<1> &[[SOURCE8:.*]] [[OFFSET8:.*]](0,0)<1;1,0>
; CHECK-NEXT: mov ([[GATHER8]]) [[PEER_VALUE]]([[ROW8]],[[COL8]])<1> r[[[ADDR8]](0),0]<1,0>:d
; SPLIT32-NEXT: addr_add (M5, 16) [[ADDR8]](0)<1> &[[ACC]] [[OFFSET8]](0,16)<1;1,0>
; SPLIT32-NEXT: mov (M5, 16) [[PEER_VALUE]](1,0)<1> r[[[ADDR8]](0),0]<1,0>:d
; DUAL: addr_add (M7, 8) [[ADDR_HI8:A[0-9]+]](0)<1> &[[SNAPSHOT8]] [[OFFSET_HI8:.*]](0,0)<1;1,0>
; DUAL-NEXT: mov (M7, 8) [[PEER_VALUE_HI]](1,0)<1> r[[[ADDR_HI8]](0),0]<1,0>:d
; CHECK-NEXT: add ([[CONTROL8]]) [[COMBINED]]([[ROW8]],[[COL8]])<1> [[PEER_VALUE]]([[ROW8]],[[COL8]])<1;1,0> [[ACC]]([[ROW8]],[[COL8]])<1;1,0>
; CHECK-NEXT: ([[HAS_PEER]]) sel ([[CONTROL8]]) [[ACC]]([[ROW8]],[[COL8]])<1> [[COMBINED]]([[ROW8]],[[COL8]])<1;1,0> [[ACC]]([[ROW8]],[[COL8]])<1;1,0>
; DUAL-NEXT: add (M7, 8) [[COMBINED_HI]](1,0)<1> [[PEER_VALUE_HI]](1,0)<1;1,0> [[ACC_HI]](1,0)<1;1,0>
; DUAL-NEXT: ([[HAS_PEER]]) sel (M7, 8) [[ACC_HI]](1,0)<1> [[COMBINED_HI]](1,0)<1;1,0> [[ACC_HI]](1,0)<1;1,0>
;
; --- Level 16: only lanes 16..31 receive the lower half's prefix. ---
; Every SIMD32 platform emits SIMD16/M5 here, including native SIMD32.
; WIDE-NEXT: and (M5, 16) [[BLOCK16:.*]]([[ROW16:.*]],0)<1> [[LANE16:.*]]([[ROW16]],0)<1;1,0> 0xffffffe0:ud
; WIDE-NEXT: and (M5, 16) [[UPPER16:.*]]([[ROW16]],0)<1> [[LANE16]]([[ROW16]],0)<1;1,0> 0x10:ud
; WIDE-NEXT: cmp.ne (M5, 16) [[UPPER]] [[UPPER16]]([[ROW16]],0)<1;1,0> 0x0:ud
; WIDE-NEXT: shl (M5, 16) [[MASK16:.*]]([[ROW16]],0)<1> 0xffff:ud [[BLOCK16]]([[ROW16]],0)<1;1,0>
; WIDE-NEXT: and (M5, 16) [[MASK16]]([[ROW16]],0)<1> [[PARTITION16:.*]]([[ROW16]],0)<1;1,0> [[MASK16]]([[ROW16]],0)<1;1,0>
; WIDE-NEXT: cmp.ne (M5, 16) [[HAS_PEER]] [[MASK16]]([[ROW16]],0)<1;1,0> 0x0:ud
; WIDE-NEXT: and (M5, 16) [[HAS_PEER]] [[HAS_PEER]] [[UPPER]]
; WIDE-NEXT: fbh (M5, 16) [[INDEX16:.*]]([[ROW16]],0)<1> [[MASK16]]([[ROW16]],0)<1;1,0>
; WIDE-NEXT: add (M5, 16) [[INDEX16]]([[ROW16]],0)<1> 0x1f:ud (-)[[INDEX16]]([[ROW16]],0)<1;1,0>
; WIDE-NEXT: ([[HAS_PEER]]) sel (M5, 16) [[INDEX16]]([[ROW16]],0)<1> [[INDEX16]]([[ROW16]],0)<1;1,0> [[LANE16]]([[ROW16]],0)<1;1,0>
; DUAL-NEXT: mov (M1, 16) [[SNAPSHOT16:.*]](0,0)<1> [[ACC]](0,0)<1;1,0>
; DUAL-NEXT: mov (M5, 16) [[SNAPSHOT16]](2,0)<1> [[ACC_HI]](0,0)<1;1,0>
; WIDE-NEXT: and (M5_NM, 16) [[OFFSET16:.*]](0,0)<1> [[INDEX16_BITS:.*]]([[ROW16]],0)<2;1,0> 0x1f:uw
; WIDE-NEXT: shl (M5_NM, 16) [[OFFSET16]](0,0)<1> [[OFFSET16]](0,0)<1;1,0> 0x2:uw
; WIDE-NEXT: addr_add (M5, 16) [[ADDR16:A[0-9]+]](0)<1> &[[SOURCE16:.*]] [[OFFSET16]](0,0)<1;1,0>
; WIDE-NEXT: mov (M5, 16) [[PEER16:.*]]([[ROW16]],0)<1> r[[[ADDR16]](0),0]<1,0>:d
; WIDE-NEXT: add (M5, 16) [[COMBINED16:.*]]([[ROW16]],0)<1> [[PEER16]]([[ROW16]],0)<1;1,0> [[ACC16:.*]]([[ROW16]],0)<1;1,0>
; WIDE-NEXT: ([[HAS_PEER]]) sel (M5, 16) [[ACC16]]([[ROW16]],0)<1> [[COMBINED16]]([[ROW16]],0)<1;1,0> [[ACC16]]([[ROW16]],0)<1;1,0>
;
; --- Exclusive result: shift along partition members, not adjacent lanes. ---
; Algorithm: predecessors = partition & ((1 << lane) - 1)
;            result = predecessors ? shuffle(prefix, last_set_bit(predecessors)) : 0
; Mask off this lane and all higher lanes, then take the last remaining bit.
; The first member has no predecessor and receives the sum identity, zero.
; CHECK-NEXT: shl (M1, [[WIDTH]]) [[PEER_MASK]](0,0)<1> 0x1:ud [[TREE_LANE]](0,0)<1;1,0>
; CHECK-NEXT: add (M1, [[WIDTH]]) [[PEER_MASK]](0,0)<1> [[PEER_MASK]](0,0)<1;1,0> 0xffffffff:ud
; CHECK-NEXT: and (M1, [[WIDTH]]) [[PEER_MASK]](0,0)<1> [[PARTITION]](0,0)<1;1,0> [[PEER_MASK]](0,0)<1;1,0>
; CHECK-NEXT: cmp.ne (M1, [[WIDTH]]) [[HAS_PEER]] [[PEER_MASK]](0,0)<1;1,0> 0x0:ud
; CHECK-NEXT: fbh (M1, [[WIDTH]]) [[PEER_INDEX]](0,0)<1> [[PEER_MASK]](0,0)<1;1,0>
; CHECK-NEXT: add (M1, [[WIDTH]]) [[PEER_INDEX]](0,0)<1> 0x1f:ud (-)[[PEER_INDEX]](0,0)<1;1,0>
; CHECK-NEXT: ([[HAS_PEER]]) sel (M1, [[WIDTH]]) [[PEER_INDEX]](0,0)<1> [[PEER_INDEX]](0,0)<1;1,0> [[TREE_LANE]](0,0)<1;1,0>
; DUAL-NEXT: shl (M5, 16) [[PEER_MASK_HI]](0,0)<1> 0x1:ud [[TREE_LANE_HI]](0,0)<1;1,0>
; DUAL-NEXT: add (M5, 16) [[PEER_MASK_HI]](0,0)<1> [[PEER_MASK_HI]](0,0)<1;1,0> 0xffffffff:ud
; DUAL-NEXT: and (M5, 16) [[PEER_MASK_HI]](0,0)<1> [[PARTITION_HI]](0,0)<1;1,0> [[PEER_MASK_HI]](0,0)<1;1,0>
; DUAL-NEXT: cmp.ne (M5, 16) [[HAS_PEER]] [[PEER_MASK_HI]](0,0)<1;1,0> 0x0:ud
; DUAL-NEXT: fbh (M5, 16) [[PEER_INDEX_HI]](0,0)<1> [[PEER_MASK_HI]](0,0)<1;1,0>
; DUAL-NEXT: add (M5, 16) [[PEER_INDEX_HI]](0,0)<1> 0x1f:ud (-)[[PEER_INDEX_HI]](0,0)<1;1,0>
; DUAL-NEXT: ([[HAS_PEER]]) sel (M5, 16) [[PEER_INDEX_HI]](0,0)<1> [[PEER_INDEX_HI]](0,0)<1;1,0> [[TREE_LANE_HI]](0,0)<1;1,0>
; Read the previous level before writing the next accumulator.
; BOUNDED-NEXT: and (M1, 32) [[BOUNDEDEXCLUSIVE:.*]](0,0)<1> [[PEER_INDEX]](0,0)<1;1,0> 0x1f:uw
; BOUNDED-NEXT: shl (M1, [[WIDTH]]) [[OFFSETEXCLUSIVE:.*]](0,0)<1> [[BOUNDED_UWEXCLUSIVE:.*]](0,0)<16;8,2> 0x2:uw
; RAW-NEXT: shl (M1, [[WIDTH]]) [[OFFSETEXCLUSIVE:.*]](0,0)<1> [[INDEX_UW]](0,0)<16;8,2> 0x2:uw
; READ16-NEXT: addr_add (M1, 16) [[ADDREXCLUSIVE:A[0-9]+]](0)<1> &[[ACC]] [[OFFSETEXCLUSIVE]](0,0)<1;1,0>
; READ16-NEXT: mov (M1, 16) [[PEER_VALUE]](0,0)<1> r[[[ADDREXCLUSIVE]](0),0]<1,0>:d
; READ32-NEXT: addr_add (M1, 32) [[ADDREXCLUSIVE:A[0-9]+]](0)<1> &[[ACC]] [[OFFSETEXCLUSIVE]](0,0)<1;1,0>
; READ32-NEXT: mov (M1, 32) [[PEER_VALUE]](0,0)<1> r[[[ADDREXCLUSIVE]](0),0]<1,0>:d
; SPLIT32-NEXT: addr_add (M5, 16) [[ADDREXCLUSIVE]](0)<1> &[[ACC]] [[OFFSETEXCLUSIVE]](0,16)<1;1,0>
; SPLIT32-NEXT: mov (M5, 16) [[PEER_VALUE]](1,0)<1> r[[[ADDREXCLUSIVE]](0),0]<1,0>:d
; DUAL-NEXT: mov (M1, 16) [[SNAPSHOTEXCLUSIVE:.*]](0,0)<1> [[ACC]](0,0)<1;1,0>
; DUAL-NEXT: mov (M5, 16) [[SNAPSHOTEXCLUSIVE]](2,0)<1> [[ACC_HI]](0,0)<1;1,0>
; DUAL-NEXT: shl (M5, 16) [[OFFSET_HIEXCLUSIVE:.*]](0,0)<1> [[INDEX_HI_UW]](0,0)<16;8,2> 0x2:uw
; DUAL-NEXT: addr_add (M1, 16) [[ADDREXCLUSIVE:A[0-9]+]](0)<1> &[[SNAPSHOTEXCLUSIVE]] [[OFFSETEXCLUSIVE]](0,0)<1;1,0>
; DUAL-NEXT: mov (M1, 16) [[PEER_VALUE]](0,0)<1> r[[[ADDREXCLUSIVE]](0),0]<1,0>:d
; DUAL-NEXT: addr_add (M5, 16) [[ADDREXCLUSIVE]](0)<1> &[[SNAPSHOTEXCLUSIVE]] [[OFFSET_HIEXCLUSIVE]](0,0)<1;1,0>
; DUAL-NEXT: mov (M5, 16) [[PEER_VALUE_HI]](0,0)<1> r[[[ADDREXCLUSIVE]](0),0]<1,0>:d
; CHECK-NEXT: ([[HAS_PEER]]) sel (M1, [[WIDTH]]) [[RESULT:.*]](0,0)<1> [[PEER_VALUE]](0,0)<1;1,0> 0x0:d
; DUAL-NEXT: ([[HAS_PEER]]) sel (M5, 16) [[RESULT_HI:.*]](0,0)<1> [[PEER_VALUE_HI]](0,0)<1;1,0> 0x0:d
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
  %result = call i32 @llvm.genx.GenISA.WavePartitioned.i32(i32 %value, i8 0, i32 %ballot, i8 2, i32 0)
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
