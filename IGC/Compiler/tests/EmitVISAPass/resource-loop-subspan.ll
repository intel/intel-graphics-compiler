;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
;
; Test that a send of a subspan does not join a resource loop that starts with a masked send. The flag of a loop is
; computed with the mask of its first send, but a subspan send is NoMask and predicated with VMASK: it has to run for
; the lanes that VMASK enables and the execution mask does not (helper lanes), so joining a masked loop leaves those
; lanes with stale data. The third load feeds the coordinate of an implicit-derivative sample, which makes it a subspan
; use. The two masked loads fuse; the subspan load starts a loop of its own.
;
; FIXME: make this test work without shader type
; REQUIRES: regkeys, shader-types
; UNSUPPORTED: llvm-17-plus

; RUN: igc_opt --typed-pointers -platformbmg -LSC-Cache-Hints -simd-mode 16 -inputps -regkey DumpVISAASMToConsole,MaxFuseResourceLoopSize=3 --resource-loop-decode-sink -igc-emit-visa -S %s 2>&1 | FileCheck %s

@ThreadGroupSize_X = constant i32 64
@ThreadGroupSize_Y = constant i32 1
@ThreadGroupSize_Z = constant i32 1

define void @test_subspan_loop(i32 %src1, i32 addrspace(1)* %dst) {
entry:
; CHECK-LABEL: _main_0:
; CHECK: _test_subspan_loop_001__opt_resource_loop:
; CHECK: cmp.eq (M1, 16)
; CHECK: lsc_load{{.*}} a:d32
; CHECK-NEXT: lsc_load{{.*}} b:d32
; CHECK-NEXT: goto {{.*}} _test_subspan_loop_001__opt_resource_loop
; CHECK: _test_subspan_loop_002__opt_resource_loop:
; COM: the flag of the subspan loop is NoMask, like the load
; CHECK: cmp.eq (M1_NM, 16)
; CHECK: lsc_load{{.*}} (M1_NM, 16) c:d32
; CHECK-NEXT: goto {{.*}} _test_subspan_loop_002__opt_resource_loop
; CHECK-NOT: _test_subspan_loop_003__opt_resource_loop

  %nonuniform = call i32 @llvm.genx.GenISA.DCL.SystemValue.i32(i32 25)
  %res = inttoptr i32 %nonuniform to <4 x float> addrspace(2621440)*
  %off1 = add i32 %nonuniform, 4
  %off2 = add i32 %nonuniform, 8
  %a = call i32 @llvm.genx.GenISA.ldraw.indexed.i32.p2621440v4f32(<4 x float> addrspace(2621440)* %res, i32 %nonuniform, i32 4, i1 false)
  %b = call i32 @llvm.genx.GenISA.ldraw.indexed.i32.p2621440v4f32(<4 x float> addrspace(2621440)* %res, i32 %off1, i32 4, i1 false)
  %c = call i32 @llvm.genx.GenISA.ldraw.indexed.i32.p2621440v4f32(<4 x float> addrspace(2621440)* %res, i32 %off2, i32 4, i1 false)
  %cf = bitcast i32 %c to float
  %s = call <4 x float> @llvm.genx.GenISA.sampleptr.v4f32(float %cf, float 0.0, float 0.0, float 0.0, float 0.0, i32 addrspace(1)* null, i32 addrspace(1)* null, i32 addrspace(1)* null, i32 0, i32 0, i32 0)
  %s0 = extractelement <4 x float> %s, i32 0
  %ab = add i32 %a, %b
  %abf = bitcast i32 %ab to float
  %r = fadd float %s0, %abf
  %ri = bitcast float %r to i32
  store i32 %ri, i32 addrspace(1)* %dst, align 4
  ret void
}

declare i32 @llvm.genx.GenISA.ldraw.indexed.i32.p2621440v4f32(<4 x float> addrspace(2621440)*, i32, i32, i1) #4
declare <4 x float> @llvm.genx.GenISA.sampleptr.v4f32(float, float, float, float, float, i32 addrspace(1)*, i32 addrspace(1)*, i32 addrspace(1)*, i32, i32, i32) #1
declare i32 @llvm.genx.GenISA.DCL.SystemValue.i32(i32) #1

attributes #1 = { nounwind readnone }
attributes #4 = { argmemonly nounwind readonly }

!IGCMetadata = !{!0}
!igc.functions = !{!21}

!0 = !{!"ModuleMD", !1}
!1 = !{!"FuncMD", !2, !3}
!2 = !{!"FuncMDMap[0]", void (i32, i32 addrspace(1)*)* @test_subspan_loop}
!3 = !{!"FuncMDValue[0]", !4, !17}
!4 = !{!"resAllocMD", !5}
!5 = !{!"argAllocMDList", !6, !10}
!6 = !{!"argAllocMDListVec[0]", !7, !8, !9}
!7 = !{!"type", i32 0}
!8 = !{!"extensionType", i32 -1}
!9 = !{!"indexType", i32 -1}
!10 = !{!"argAllocMDListVec[1]", !12, !8, !13}
!12 = !{!"type", i32 1}
!13 = !{!"indexType", i32 0}
!17 = !{!"m_OpenCLArgTypeQualifiers", !18, !19}
!18 = !{!"m_OpenCLArgTypeQualifiersVec[0]", !""}
!19 = !{!"m_OpenCLArgTypeQualifiersVec[1]", !""}
!21 = !{void (i32, i32 addrspace(1)*)* @test_subspan_loop, !22}
!22 = !{!23}
!23 = !{!"function_type", i32 0}
