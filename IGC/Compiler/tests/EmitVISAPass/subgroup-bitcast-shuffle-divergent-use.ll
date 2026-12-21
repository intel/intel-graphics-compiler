;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
; REQUIRES: regkeys
; RUN: igc_opt %s --opaque-pointers -platformCri -igc-emit-visa -simd-mode 32 \
; RUN:         -regkey DumpVISAASMToConsole,AddVISADumpDeclarationsToEnd=1 \
; RUN: | FileCheck %s

; A SubgroupBitcastShuffle result read in a divergent block, also through a
; cast, is not aliased onto its operand but copied with NoMask at the shuffle.

; CHECK-LABEL: .kernel "divergent_use"
; CHECK:       lsc_load.ugm (M1, 32) [[V:[A-Za-z0-9_]+]]:d32x2
; CHECK-NEXT:  mov (M1_NM, 32) [[W:[A-Za-z0-9_]+]](0,0)<1> [[VQ:[A-Za-z0-9_]+]](0,0)<1;1,0>
; CHECK:       goto
; CHECK:       lsc_store.ugm (M1, 32) {{.+}} [[W]]:d64
; CHECK-DAG:   // .decl [[W]] v_type=G type=q num_elts=32 align=wordx32{{$}}
; CHECK-DAG:   // .decl [[VQ]] v_type=G type=q num_elts=32 align=wordx32 alias=<[[V]], 0>
define spir_kernel void @divergent_use(ptr addrspace(1) %in, ptr addrspace(1) %out, <8 x i32> %r0, <8 x i32> %payloadHeader, i16 %localIdX) {
entry:
  %id = zext i16 %localIdX to i64
  %in.addr = getelementptr <2 x i32>, ptr addrspace(1) %in, i64 %id
  %out.addr = getelementptr i64, ptr addrspace(1) %out, i64 %id
  %v = load <2 x i32>, ptr addrspace(1) %in.addr, align 8
  %w = call i64 @llvm.genx.GenISA.SubgroupBitcastShuffle.i64.v2i32(<2 x i32> %v)
  %cc = icmp ult i16 %localIdX, 7
  br i1 %cc, label %then, label %exit

then:
  store i64 %w, ptr addrspace(1) %out.addr, align 8
  br label %exit

exit:
  ret void
}

; CHECK-LABEL: .kernel "divergent_use_of_cast"
; CHECK:       lsc_load.ugm (M1, 32) [[V:[A-Za-z0-9_]+]]:d32x2
; CHECK-NEXT:  mov (M1_NM, 32) [[W:[A-Za-z0-9_]+]](0,0)<1> [[VQ:[A-Za-z0-9_]+]](0,0)<1;1,0>
; CHECK:       goto
; CHECK:       lsc_store.ugm (M1, 32) {{.+}} [[D:[A-Za-z0-9_]+]]:d64
; CHECK-DAG:   // .decl [[D]] v_type=G type=df num_elts=32 align=wordx32 alias=<[[W]], 0>
; CHECK-DAG:   // .decl [[VQ]] v_type=G type=q num_elts=32 align=wordx32 alias=<[[V]], 0>
define spir_kernel void @divergent_use_of_cast(ptr addrspace(1) %in, ptr addrspace(1) %out, <8 x i32> %r0, <8 x i32> %payloadHeader, i16 %localIdX) {
entry:
  %id = zext i16 %localIdX to i64
  %in.addr = getelementptr <2 x i32>, ptr addrspace(1) %in, i64 %id
  %out.addr = getelementptr double, ptr addrspace(1) %out, i64 %id
  %v = load <2 x i32>, ptr addrspace(1) %in.addr, align 8
  %w = call i64 @llvm.genx.GenISA.SubgroupBitcastShuffle.i64.v2i32(<2 x i32> %v)
  %d = bitcast i64 %w to double
  %cc = icmp ult i16 %localIdX, 7
  br i1 %cc, label %then, label %exit

then:
  store double %d, ptr addrspace(1) %out.addr, align 8
  br label %exit

exit:
  ret void
}

; Pattern matching folds the fneg into the fadd, so the read is in the divergent
; block although the fneg is not.
; CHECK-LABEL: .kernel "divergent_use_through_folded_fneg"
; CHECK:       lsc_load.ugm (M1, 32) [[V:[A-Za-z0-9_]+]]:d32x2
; CHECK-NEXT:  mov (M1_NM, 32) [[W:[A-Za-z0-9_]+]](0,0)<1> [[VQ:[A-Za-z0-9_]+]](0,0)<1;1,0>
; CHECK:       goto
; CHECK:       add (M1, 32) {{.+}} (-)[[D:[A-Za-z0-9_]+]](0,0)<1;1,0>
; CHECK-DAG:   // .decl [[D]] v_type=G type=df num_elts=32 align=wordx32 alias=<[[W]], 0>
define spir_kernel void @divergent_use_through_folded_fneg(ptr addrspace(1) %in, ptr addrspace(1) %out, <8 x i32> %r0, <8 x i32> %payloadHeader, i16 %localIdX) {
entry:
  %id = zext i16 %localIdX to i64
  %in.addr = getelementptr <2 x i32>, ptr addrspace(1) %in, i64 %id
  %out.addr = getelementptr double, ptr addrspace(1) %out, i64 %id
  %v = load <2 x i32>, ptr addrspace(1) %in.addr, align 8
  %w = call i64 @llvm.genx.GenISA.SubgroupBitcastShuffle.i64.v2i32(<2 x i32> %v)
  %d = bitcast i64 %w to double
  %neg = fneg double %d
  %cc = icmp ult i16 %localIdX, 7
  br i1 %cc, label %then, label %exit

then:
  %sum = fadd double %neg, 1.0
  store double %sum, ptr addrspace(1) %out.addr, align 8
  br label %exit

exit:
  ret void
}

; The result is live around the backedge of a loop with a lane-dependent exit,
; so it has no kill, but lanes that leave the loop are done with it.
; CHECK-LABEL: .kernel "divergent_loop_use"
; CHECK:       lsc_load.ugm (M1, 32) [[V:[A-Za-z0-9_]+]]:d32x2
; CHECK-NEXT:  mov (M1_NM, 32) [[W:[A-Za-z0-9_]+]](0,0)<1> [[VQ:[A-Za-z0-9_]+]](0,0)<1;1,0>
; CHECK:       goto
; CHECK:       lsc_store.ugm (M1, 32) {{.+}} [[W]]:d64
define spir_kernel void @divergent_loop_use(ptr addrspace(1) %in, ptr addrspace(1) %out, <8 x i32> %r0, <8 x i32> %payloadHeader, i16 %localIdX) {
entry:
  %id = zext i16 %localIdX to i64
  %id32 = zext i16 %localIdX to i32
  %in.addr = getelementptr <2 x i32>, ptr addrspace(1) %in, i64 %id
  %out.addr = getelementptr i64, ptr addrspace(1) %out, i64 %id
  %v = load <2 x i32>, ptr addrspace(1) %in.addr, align 8
  %w = call i64 @llvm.genx.GenISA.SubgroupBitcastShuffle.i64.v2i32(<2 x i32> %v)
  br label %loop

loop:
  %i = phi i32 [ 0, %entry ], [ %i.next, %body ]
  %i.next = add i32 %i, 1
  %done = icmp ugt i32 %i.next, %id32
  br i1 %done, label %exit, label %body

body:
  store i64 %w, ptr addrspace(1) %out.addr, align 8
  br label %loop

exit:
  ret void
}

; A read in the block of the shuffle needs no copy.
; CHECK-LABEL: .kernel "same_block_use"
; CHECK:       lsc_load.ugm (M1, 32) [[V:[A-Za-z0-9_]+]]:d32x2
; CHECK-NEXT:  lsc_store.ugm (M1, 32) {{.+}} [[VQ:[A-Za-z0-9_]+]]:d64
; CHECK-DAG:   // .decl [[VQ]] v_type=G type=q num_elts=32 align=wordx32 alias=<[[V]], 0>
define spir_kernel void @same_block_use(ptr addrspace(1) %in, ptr addrspace(1) %out, <8 x i32> %r0, <8 x i32> %payloadHeader, i16 %localIdX) {
entry:
  %id = zext i16 %localIdX to i64
  %in.addr = getelementptr <2 x i32>, ptr addrspace(1) %in, i64 %id
  %out.addr = getelementptr i64, ptr addrspace(1) %out, i64 %id
  %v = load <2 x i32>, ptr addrspace(1) %in.addr, align 8
  %w = call i64 @llvm.genx.GenISA.SubgroupBitcastShuffle.i64.v2i32(<2 x i32> %v)
  store i64 %w, ptr addrspace(1) %out.addr, align 8
  ret void
}

; A read through an intrinsic that writes its own variable is not followed, so
; its result feeding a loop phi needs no copy.
; CHECK-LABEL: .kernel "loop_use_through_wave_shuffle"
; CHECK:       lsc_load.ugm (M1, 32) [[V:[A-Za-z0-9_]+]]:d32
; CHECK-NOT:   (M1_NM, 32)
; CHECK:       addr_add
define spir_kernel void @loop_use_through_wave_shuffle(ptr addrspace(1) %in, ptr addrspace(1) %out, <8 x i32> %r0, <8 x i32> %payloadHeader, i16 %localIdX) {
entry:
  %id = zext i16 %localIdX to i64
  %id32 = zext i16 %localIdX to i32
  %in.addr = getelementptr <2 x i16>, ptr addrspace(1) %in, i64 %id
  %out.addr = getelementptr i32, ptr addrspace(1) %out, i64 %id
  br label %loop

loop:
  %i = phi i32 [ 0, %entry ], [ %i.next, %loop ]
  %lane = phi i32 [ %id32, %entry ], [ %s, %loop ]
  %v.i32 = load i32, ptr addrspace(1) %in.addr, align 4
  %v = bitcast i32 %v.i32 to <2 x i16>
  %w = call i32 @llvm.genx.GenISA.SubgroupBitcastShuffle.i32.v2i16(<2 x i16> %v)
  %lane.m = and i32 %lane, 15
  %s = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %w, i32 %lane.m, i32 0)
  %i.next = add i32 %i, 1
  %c = icmp ult i32 %i.next, 64
  br i1 %c, label %loop, label %exit

exit:
  store i32 %s, ptr addrspace(1) %out.addr, align 4
  ret void
}

declare i64 @llvm.genx.GenISA.SubgroupBitcastShuffle.i64.v2i32(<2 x i32>)
declare i32 @llvm.genx.GenISA.SubgroupBitcastShuffle.i32.v2i16(<2 x i16>)
declare i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32, i32, i32)
!igc.functions = !{!0, !1, !2, !4, !5, !6}
!2 = !{ptr @divergent_use_of_cast, !3}
!0 = !{ptr @divergent_use, !3}
!1 = !{ptr @same_block_use, !3}
!3 = !{!{!"function_type", i32 0}}
!4 = !{ptr @loop_use_through_wave_shuffle, !3}
!5 = !{ptr @divergent_use_through_folded_fneg, !3}
!6 = !{ptr @divergent_loop_use, !3}

!IGCMetadata = !{!10}
!10 = !{!"ModuleMD", !11}
!11 = !{!"FuncMD", !12, !13, !20, !21, !22, !23, !25, !26, !27, !28, !29, !30}
!22 = !{!"FuncMDMap[2]", ptr @divergent_use_of_cast}
!23 = !{!"FuncMDValue[2]", !14, !17}
!12 = !{!"FuncMDMap[0]", ptr @divergent_use}
!13 = !{!"FuncMDValue[0]", !14, !17}
!14 = !{!"resAllocMD", !15}
!15 = !{!"argAllocMDList", !16, !16, !16, !16, !16}
!16 = !{!"argAllocMDListVec[0]", !{!"type", i32 0}, !{!"extensionType", i32 -1}, !{!"indexType", i32 -1}}
!17 = !{!"implicitArgInfoList", !18, !19, !24}
!18 = !{!"implicitArgInfoListVec[0]", !{!"argId", i32 0}}
!19 = !{!"implicitArgInfoListVec[1]", !{!"argId", i32 1}}
!24 = !{!"implicitArgInfoListVec[2]", !{!"argId", i32 8}}
!20 = !{!"FuncMDMap[1]", ptr @same_block_use}
!21 = !{!"FuncMDValue[1]", !14, !17}
!25 = !{!"FuncMDMap[3]", ptr @loop_use_through_wave_shuffle}
!26 = !{!"FuncMDValue[3]", !14, !17}
!27 = !{!"FuncMDMap[4]", ptr @divergent_use_through_folded_fneg}
!28 = !{!"FuncMDValue[4]", !14, !17}
!29 = !{!"FuncMDMap[5]", ptr @divergent_loop_use}
!30 = !{!"FuncMDValue[5]", !14, !17}
