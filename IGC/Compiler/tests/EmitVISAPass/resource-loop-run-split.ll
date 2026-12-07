;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
;
; Test that ResourceLoopDecodeSink splits a run of exactly one send more than MaxFuseResourceLoopSize into a loop
; of one send less than the maximum and a loop of two. Four sends of the same resource with a loop size of 3 would be
; a loop of three and a loop of one send, which is as many loops as two loops of two sends but keeps more results live.
; A run of three is not split, and the loop size 4 takes a run of four whole.
;
; FIXME: make this test work without shader type
; REQUIRES: regkeys, shader-types
; UNSUPPORTED: llvm-17-plus

; RUN: igc_opt --typed-pointers -platformbmg -LSC-Cache-Hints -simd-mode 16 -inputrt -regkey DumpVISAASMToConsole,MaxFuseResourceLoopSize=3 --resource-loop-decode-sink -igc-emit-visa -S %s 2>&1 | FileCheck %s --check-prefix=SPLIT
; RUN: igc_opt --typed-pointers -platformbmg -LSC-Cache-Hints -simd-mode 16 -inputrt -regkey DumpVISAASMToConsole,MaxFuseResourceLoopSize=4 --resource-loop-decode-sink -igc-emit-visa -S %s 2>&1 | FileCheck %s --check-prefix=WHOLE

@ThreadGroupSize_X = constant i32 64
@ThreadGroupSize_Y = constant i32 1
@ThreadGroupSize_Z = constant i32 1

define spir_kernel void @test_run_split(i32 %src1, i32 %val, i32 addrspace(1)* %dst) {
entry:
; COM: loop size 3: two loops of two loads, not a loop of three and a loop of one
; SPLIT-LABEL: _main_0:
; SPLIT: _test_run_split_001__opt_resource_loop:
; SPLIT: lsc_load{{.*}} a:d32
; SPLIT-NEXT: lsc_load{{.*}} b:d32
; SPLIT-NEXT: goto {{.*}} _test_run_split_001__opt_resource_loop
; SPLIT: _test_run_split_002__opt_resource_loop:
; SPLIT: lsc_load{{.*}} c:d32
; SPLIT-NEXT: lsc_load{{.*}} d:d32
; SPLIT-NEXT: goto {{.*}} _test_run_split_002__opt_resource_loop
; SPLIT-NOT: _test_run_split_003__opt_resource_loop

; COM: loop size 4: one loop of four loads
; WHOLE-LABEL: _main_0:
; WHOLE: _test_run_split_001__opt_resource_loop:
; WHOLE: lsc_load{{.*}} a:d32
; WHOLE-NEXT: lsc_load{{.*}} b:d32
; WHOLE-NEXT: lsc_load{{.*}} c:d32
; WHOLE-NEXT: lsc_load{{.*}} d:d32
; WHOLE-NEXT: goto {{.*}} _test_run_split_001__opt_resource_loop
; WHOLE-NOT: _test_run_split_002__opt_resource_loop
  %svn = call i16 @llvm.genx.GenISA.DCL.SystemValue.i16(i32 17)
  %nonuniform = zext i16 %svn to i32
  %res = inttoptr i32 %nonuniform to <4 x float> addrspace(2621440)*
  %off1 = add i32 %nonuniform, 4
  %off2 = add i32 %nonuniform, 8
  %off3 = add i32 %nonuniform, 12
  %a = call i32 @llvm.genx.GenISA.ldraw.indexed.i32.p2621440v4f32(<4 x float> addrspace(2621440)* %res, i32 %nonuniform, i32 4, i1 false)
  %a.dec = and i32 %a, 65535
  %b = call i32 @llvm.genx.GenISA.ldraw.indexed.i32.p2621440v4f32(<4 x float> addrspace(2621440)* %res, i32 %off1, i32 4, i1 false)
  %c = call i32 @llvm.genx.GenISA.ldraw.indexed.i32.p2621440v4f32(<4 x float> addrspace(2621440)* %res, i32 %off2, i32 4, i1 false)
  %c.dec = and i32 %c, 65535
  %d = call i32 @llvm.genx.GenISA.ldraw.indexed.i32.p2621440v4f32(<4 x float> addrspace(2621440)* %res, i32 %off3, i32 4, i1 false)
  %ab = add i32 %a.dec, %b
  %cd = add i32 %c.dec, %d
  %s = add i32 %ab, %cd
  store i32 %s, i32 addrspace(1)* %dst, align 4
  ret void
}

declare i32 @llvm.genx.GenISA.ldraw.indexed.i32.p2621440v4f32(<4 x float> addrspace(2621440)*, i32, i32, i1) #4
declare i16 @llvm.genx.GenISA.DCL.SystemValue.i16(i32) #1

attributes #1 = { nounwind readnone }
attributes #4 = { argmemonly nounwind readonly }

!IGCMetadata = !{!0}
!igc.functions = !{!21}

!0 = !{!"ModuleMD", !1}
!1 = !{!"FuncMD", !2, !3}
!2 = !{!"FuncMDMap[0]", void (i32, i32, i32 addrspace(1)*)* @test_run_split}
!3 = !{!"FuncMDValue[0]", !4, !17}
!4 = !{!"resAllocMD", !5}
!5 = !{!"argAllocMDList", !6, !10, !11, !14, !15, !16}
!6 = !{!"argAllocMDListVec[0]", !7, !8, !9}
!7 = !{!"type", i32 0}
!8 = !{!"extensionType", i32 -1}
!9 = !{!"indexType", i32 -1}
!10 = !{!"argAllocMDListVec[1]", !7, !8, !9}
!11 = !{!"argAllocMDListVec[2]", !12, !8, !13}
!12 = !{!"type", i32 1}
!13 = !{!"indexType", i32 0}
!14 = !{!"argAllocMDListVec[3]", !7, !8, !9}
!15 = !{!"argAllocMDListVec[4]", !7, !8, !9}
!16 = !{!"argAllocMDListVec[5]", !7, !8, !9}
!17 = !{!"m_OpenCLArgTypeQualifiers", !18, !19, !20}
!18 = !{!"m_OpenCLArgTypeQualifiersVec[0]", !""}
!19 = !{!"m_OpenCLArgTypeQualifiersVec[1]", !""}
!20 = !{!"m_OpenCLArgTypeQualifiersVec[2]", !""}
!21 = !{void (i32, i32, i32 addrspace(1)*)* @test_run_split, !22}
!22 = !{!23}
!23 = !{!"function_type", i32 0}

