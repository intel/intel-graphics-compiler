;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
;
; Test that the budget of result bytes per lane does not split a loop of two sends, however wide the loads are. Two
; 32-byte loads return 64 bytes per lane, more than a budget of 40 bytes, and they are still fused into one loop, as they
; were before the budget. A third load would need 96 bytes, so it gets a loop of its own. A larger budget gives the loop
; of three.
;
; FIXME: make this test work without shader type
; REQUIRES: regkeys, shader-types
; UNSUPPORTED: llvm-17-plus

; RUN: igc_opt --typed-pointers -platformbmg -LSC-Cache-Hints -igc-emit-visa -simd-mode 16 -inputrt -regkey DumpVISAASMToConsole,MaxFuseResourceLoopSize=3,MaxFuseResourceLoopResultBytes=40 -S %s 2>&1 | FileCheck %s --check-prefix=BUDGET
; RUN: igc_opt --typed-pointers -platformbmg -LSC-Cache-Hints -igc-emit-visa -simd-mode 16 -inputrt -regkey DumpVISAASMToConsole,MaxFuseResourceLoopSize=3,MaxFuseResourceLoopResultBytes=96 -S %s 2>&1 | FileCheck %s --check-prefix=WIDE

@ThreadGroupSize_X = constant i32 64
@ThreadGroupSize_Y = constant i32 1
@ThreadGroupSize_Z = constant i32 1

define spir_kernel void @test_pair_budget(i32 %src1, i32 %val, <8 x float> addrspace(1)* %dst) {
entry:
; COM: budget of 40 bytes: two loads in the first loop although they exceed it, the third in the next
; BUDGET-LABEL: _main_0:
; BUDGET: _test_pair_budget_001__opt_resource_loop:
; BUDGET: lsc_load{{.*}} a:d32x8
; BUDGET-NEXT: lsc_load{{.*}} b:d32x8
; BUDGET-NEXT: goto {{.*}} _test_pair_budget_001__opt_resource_loop
; BUDGET: _test_pair_budget_002__opt_resource_loop:
; BUDGET: lsc_load{{.*}} c:d32x8
; BUDGET-NEXT: goto {{.*}} _test_pair_budget_002__opt_resource_loop

; COM: budget of 96 bytes: one loop of three
; WIDE-LABEL: _main_0:
; WIDE: _test_pair_budget_001__opt_resource_loop:
; WIDE: lsc_load{{.*}} a:d32x8
; WIDE-NEXT: lsc_load{{.*}} b:d32x8
; WIDE-NEXT: lsc_load{{.*}} c:d32x8
; WIDE-NEXT: goto {{.*}} _test_pair_budget_001__opt_resource_loop
; WIDE-NOT: _test_pair_budget_002__opt_resource_loop
  %svn = call i16 @llvm.genx.GenISA.DCL.SystemValue.i16(i32 17)
  %nonuniform = zext i16 %svn to i32
  %res = inttoptr i32 %nonuniform to <8 x float> addrspace(2621440)*
  %off1 = add i32 %nonuniform, 32
  %off2 = add i32 %nonuniform, 64
  %a = call <8 x float> @llvm.genx.GenISA.ldrawvector.indexed.v8f32.p2621440v8f32(<8 x float> addrspace(2621440)* %res, i32 %nonuniform, i32 32, i1 false)
  %b = call <8 x float> @llvm.genx.GenISA.ldrawvector.indexed.v8f32.p2621440v8f32(<8 x float> addrspace(2621440)* %res, i32 %off1, i32 32, i1 false)
  %c = call <8 x float> @llvm.genx.GenISA.ldrawvector.indexed.v8f32.p2621440v8f32(<8 x float> addrspace(2621440)* %res, i32 %off2, i32 32, i1 false)
  %ab = fadd <8 x float> %a, %b
  %s = fadd <8 x float> %ab, %c
  store <8 x float> %s, <8 x float> addrspace(1)* %dst, align 16
  ret void
}

declare <8 x float> @llvm.genx.GenISA.ldrawvector.indexed.v8f32.p2621440v8f32(<8 x float> addrspace(2621440)*, i32, i32, i1) #4
declare i16 @llvm.genx.GenISA.DCL.SystemValue.i16(i32) #1

attributes #1 = { nounwind readnone }
attributes #4 = { argmemonly nounwind readonly }

!IGCMetadata = !{!0}
!igc.functions = !{!21}

!0 = !{!"ModuleMD", !1}
!1 = !{!"FuncMD", !2, !3}
!2 = !{!"FuncMDMap[0]", void (i32, i32, <8 x float> addrspace(1)*)* @test_pair_budget}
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
!21 = !{void (i32, i32, <8 x float> addrspace(1)*)* @test_pair_budget, !22}
!22 = !{!23}
!23 = !{!"function_type", i32 0}

