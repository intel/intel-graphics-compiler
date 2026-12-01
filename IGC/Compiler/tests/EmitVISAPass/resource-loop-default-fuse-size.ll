;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
;
; Test the default MaxFuseResourceLoopSize. A run of three adjacent sends on the same non-uniform resource is emitted as
; one resource loop with the default regkeys. Capping the size at 2 splits the same run into a loop of two and a loop of
; one, so reverting the default makes this test fail.
;
; FIXME: make this test work without shader type
; REQUIRES: regkeys, shader-types
; UNSUPPORTED: llvm-17-plus

; RUN: igc_opt --typed-pointers -platformbmg -LSC-Cache-Hints -igc-emit-visa -simd-mode 16 -inputrt -regkey DumpVISAASMToConsole -S %s 2>&1 | FileCheck %s --check-prefix=DEFAULT
; RUN: igc_opt --typed-pointers -platformbmg -LSC-Cache-Hints -igc-emit-visa -simd-mode 16 -inputrt -regkey DumpVISAASMToConsole,MaxFuseResourceLoopSize=2 -S %s 2>&1 | FileCheck %s --check-prefix=CAP2

@ThreadGroupSize_X = constant i32 64
@ThreadGroupSize_Y = constant i32 1
@ThreadGroupSize_Z = constant i32 1

define spir_kernel void @test_default_fuse_size(i32 %src1, i32 %val, i32 addrspace(1)* %dst) {
entry:
; COM: default: the three loads sit in one resource loop
; DEFAULT-LABEL: _main_0:
; DEFAULT: _test_default_fuse_size_001__opt_resource_loop:
; DEFAULT: lsc_load{{.*}} a:d32
; DEFAULT: lsc_load{{.*}} b:d32
; DEFAULT: lsc_load{{.*}} c:d32
; DEFAULT-NEXT: goto {{.*}} _test_default_fuse_size_001__opt_resource_loop
; DEFAULT-NOT: _test_default_fuse_size_002__opt_resource_loop

; COM: cap of 2: a loop of two loads, then a loop of one
; CAP2-LABEL: _main_0:
; CAP2: _test_default_fuse_size_001__opt_resource_loop:
; CAP2: lsc_load{{.*}} a:d32
; CAP2: lsc_load{{.*}} b:d32
; CAP2-NEXT: goto {{.*}} _test_default_fuse_size_001__opt_resource_loop
; CAP2: _test_default_fuse_size_002__opt_resource_loop:
; CAP2: lsc_load{{.*}} c:d32
; CAP2-NEXT: goto {{.*}} _test_default_fuse_size_002__opt_resource_loop
  %svn = call i16 @llvm.genx.GenISA.DCL.SystemValue.i16(i32 17)
  %nonuniform = zext i16 %svn to i32
  %res = inttoptr i32 %nonuniform to <4 x float> addrspace(2621440)*
  %off1 = add i32 %nonuniform, 4
  %off2 = add i32 %nonuniform, 8
  %a = call i32 @llvm.genx.GenISA.ldraw.indexed.i32.p2621440v4f32(<4 x float> addrspace(2621440)* %res, i32 %nonuniform, i32 4, i1 false)
  %b = call i32 @llvm.genx.GenISA.ldraw.indexed.i32.p2621440v4f32(<4 x float> addrspace(2621440)* %res, i32 %off1, i32 4, i1 false)
  %c = call i32 @llvm.genx.GenISA.ldraw.indexed.i32.p2621440v4f32(<4 x float> addrspace(2621440)* %res, i32 %off2, i32 4, i1 false)
  %ab = add i32 %a, %b
  %s = add i32 %ab, %c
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
!2 = !{!"FuncMDMap[0]", void (i32, i32, i32 addrspace(1)*)* @test_default_fuse_size}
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
!21 = !{void (i32, i32, i32 addrspace(1)*)* @test_default_fuse_size, !22}
!22 = !{!23}
!23 = !{!"function_type", i32 0}

