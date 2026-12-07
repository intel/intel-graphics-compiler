;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
;
; Test that the budget of result bytes per lane does not hide a run of four sends from ResourceLoopDecodeSink. Three
; 16-byte loads and a 32-byte load would be a loop of three (48 bytes) and a loop of one. The fourth load goes into the
; next loop, so it counts towards the length of the run but not towards the budget of the first loop. The run is split
; into two loops of two: 32 bytes and 48 bytes, both within the default budget of 64.
;
; FIXME: make this test work without shader type
; REQUIRES: regkeys, shader-types
; UNSUPPORTED: llvm-17-plus

; RUN: igc_opt --typed-pointers -platformbmg -LSC-Cache-Hints -simd-mode 16 -inputrt -regkey DumpVISAASMToConsole,MaxFuseResourceLoopSize=3 --resource-loop-decode-sink -igc-emit-visa -S %s 2>&1 | FileCheck %s

@ThreadGroupSize_X = constant i32 64
@ThreadGroupSize_Y = constant i32 1
@ThreadGroupSize_Z = constant i32 1

define spir_kernel void @test_split_budget(i32 %src1, i32 %val, float addrspace(1)* %dst) {
entry:
; CHECK-LABEL: _main_0:
; CHECK: _test_split_budget_001__opt_resource_loop:
; CHECK: lsc_load{{.*}} a:d32x4
; CHECK-NEXT: lsc_load{{.*}} b:d32x4
; CHECK-NEXT: goto {{.*}} _test_split_budget_001__opt_resource_loop
; CHECK: _test_split_budget_002__opt_resource_loop:
; CHECK: lsc_load{{.*}} c:d32x4
; CHECK-NEXT: lsc_load{{.*}} d:d32x8
; CHECK-NEXT: goto {{.*}} _test_split_budget_002__opt_resource_loop
; CHECK-NOT: _test_split_budget_003__opt_resource_loop
  %svn = call i16 @llvm.genx.GenISA.DCL.SystemValue.i16(i32 17)
  %nonuniform = zext i16 %svn to i32
  %res = inttoptr i32 %nonuniform to <4 x float> addrspace(2621440)*
  %off1 = add i32 %nonuniform, 16
  %off2 = add i32 %nonuniform, 32
  %off3 = add i32 %nonuniform, 48
  %a = call <4 x float> @llvm.genx.GenISA.ldrawvector.indexed.v4f32.p2621440v4f32(<4 x float> addrspace(2621440)* %res, i32 %nonuniform, i32 16, i1 false)
  %a.dec = fmul <4 x float> %a, %a
  %b = call <4 x float> @llvm.genx.GenISA.ldrawvector.indexed.v4f32.p2621440v4f32(<4 x float> addrspace(2621440)* %res, i32 %off1, i32 16, i1 false)
  %c = call <4 x float> @llvm.genx.GenISA.ldrawvector.indexed.v4f32.p2621440v4f32(<4 x float> addrspace(2621440)* %res, i32 %off2, i32 16, i1 false)
  %c.dec = fmul <4 x float> %c, %c
  %d = call <8 x float> @llvm.genx.GenISA.ldrawvector.indexed.v8f32.p2621440v4f32(<4 x float> addrspace(2621440)* %res, i32 %off3, i32 32, i1 false)
  %ab = fadd <4 x float> %a.dec, %b
  %cd = fadd <4 x float> %c.dec, %c
  %abcd = fadd <4 x float> %ab, %cd
  %x = extractelement <4 x float> %abcd, i32 0
  %y = extractelement <8 x float> %d, i32 1
  %s = fadd float %x, %y
  store float %s, float addrspace(1)* %dst, align 4
  ret void
}

declare <4 x float> @llvm.genx.GenISA.ldrawvector.indexed.v4f32.p2621440v4f32(<4 x float> addrspace(2621440)*, i32, i32, i1) #4
declare <8 x float> @llvm.genx.GenISA.ldrawvector.indexed.v8f32.p2621440v4f32(<4 x float> addrspace(2621440)*, i32, i32, i1) #4
declare i16 @llvm.genx.GenISA.DCL.SystemValue.i16(i32) #1

attributes #1 = { nounwind readnone }
attributes #4 = { argmemonly nounwind readonly }

!IGCMetadata = !{!0}
!igc.functions = !{!21}

!0 = !{!"ModuleMD", !1}
!1 = !{!"FuncMD", !2, !3}
!2 = !{!"FuncMDMap[0]", void (i32, i32, float addrspace(1)*)* @test_split_budget}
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
!21 = !{void (i32, i32, float addrspace(1)*)* @test_split_budget, !22}
!22 = !{!23}
!23 = !{!"function_type", i32 0}

