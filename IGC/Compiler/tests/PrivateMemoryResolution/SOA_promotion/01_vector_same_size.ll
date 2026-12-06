;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2023 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
; REQUIRES: regkeys
; OpenCL private memory uses the scratch surface (SOA layout) only on Xe-HPC and later.
; RUN: %if llvm-16-plus %{ igc_opt --platformbmg --opaque-pointers --regkey EnableSOAPromotionDisablingHeuristic=1 --regkey EnablePrivMemNewSOATranspose=0 --igc-private-mem-resolution -S < %s 2>&1 | FileCheck %s --check-prefixes=CHECK,CHECK-OPAQUE %}
; RUN: %if !llvm-17-plus %{ igc_opt --platformbmg --typed-pointers --regkey EnableSOAPromotionDisablingHeuristic=1 --regkey EnablePrivMemNewSOATranspose=0 --igc-private-mem-resolution -S < %s 2>&1 | FileCheck %s --check-prefixes=CHECK,CHECK-TYPED %}

; The stored vector has the same baseType and number of elements as alloca type
; Apply SOA, but preserve the vector store (vectorSOA)
define spir_kernel void @test_pmem(i32 addrspace(1)* %dst, i32 addrspace(1)* %src, <8 x i32> %r0, <8 x i32> %payloadHeader, i8* %privateBase, i32 %bufferOffset, i32 %bufferOffset1) #0 {
; CHECK-LABEL: @test_pmem(
; CHECK-NEXT:  entry:
; CHECK-NEXT:    [[SIMDLANEID16:%.*]] = call i16 @llvm.genx.GenISA.simdLaneId()
; CHECK-NEXT:    [[SIMDLANEID:%.*]] = zext i16 [[SIMDLANEID16]] to i32
; CHECK-NEXT:    [[SIMDSIZE:%.*]] = call i32 @llvm.genx.GenISA.simdSize()
; The scratch surface offset of the thread is added by HW, so the private base is 0.
; CHECK-NEXT:    [[OUT_SECTIONBUFFEROFFSET:%.*]] = mul i32 [[SIMDSIZE]], 0
; CHECK-NEXT:    [[OUT_SIMDBUFFEROFFSET:%.*]] = add i32 0, [[OUT_SECTIONBUFFEROFFSET]]
; CHECK-NEXT:    [[PERLANEOFFSET:%.*]] = mul i32 [[SIMDLANEID]], 16
; CHECK-NEXT:    [[OUT_TOTALOFFSET:%.*]] = add i32 [[OUT_SIMDBUFFEROFFSET]], [[PERLANEOFFSET]]
; CHECK-NEXT:    [[OUT_THREADOFFSET:%.*]] = add {{.*}} i32 0, [[OUT_TOTALOFFSET]]
; CHECK-TYPED-NEXT:    [[OUT_PRIVATEBUFFERPTR:%.*]] = inttoptr i32 [[OUT_THREADOFFSET]] to [7 x <4 x i32>]*
; CHECK-OPAQUE-NEXT:    [[OUT_PRIVATEBUFFERPTR:%.*]] = inttoptr i32 [[OUT_THREADOFFSET]] to ptr{{$}}
; CHECK-NEXT:    [[TMP0:%.*]] = mul i32 [[SIMDSIZE]], 16
; CHECK-NEXT:    [[TMP1:%.*]] = mul i32 0, [[TMP0]]
; CHECK-NEXT:    [[TMP2:%.*]] = add i32 [[OUT_THREADOFFSET]], [[TMP1]]
; CHECK-TYPED-NEXT:    [[TMP3:%.*]] = inttoptr i32 [[TMP2]] to <4 x i32>*
; CHECK-OPAQUE-NEXT:    [[TMP3:%.*]] = inttoptr i32 [[TMP2]] to ptr{{$}}
; CHECK-TYPED-NEXT:    store <4 x i32> zeroinitializer, <4 x i32>* [[TMP3]], align 16
; CHECK-OPAQUE-NEXT:    store <4 x i32> zeroinitializer, ptr [[TMP3]], align 16
; CHECK-NEXT:    ret void
;
entry:
  %out = alloca [7 x <4 x i32>], align 32
  %memset_vdst = bitcast [7 x <4 x i32>]* %out to <4 x i32>*
  store <4 x i32> zeroinitializer, <4 x i32>* %memset_vdst, align 32
  ret void
}

attributes #0 = { convergent noinline nounwind optnone "less-precise-fpmad"="true" }

!IGCMetadata = !{!3}
!igc.functions = !{!17}

!3 = !{!"ModuleMD", !4, !7, !13, !10}
!4 = !{!"compOpt", !5, !6}
!5 = !{!"OptDisable", i1 false}
!6 = !{!"UseScratchSpacePrivateMemory", i1 true}
!7 = !{!"FuncMD", !11, !12}
!10 = !{!"privateMemoryPerWI", i32 0}
!11 = !{!"FuncMDMap[0]", void (i32 addrspace(1)*, i32 addrspace(1)*, <8 x i32>, <8 x i32>, i8*, i32, i32)* @test_pmem}
!12 = !{!"FuncMDValue[0]", !10, !40}
!13 = !{!"MinNOSPushConstantSize", i32 0}
!17 = !{void (i32 addrspace(1)*, i32 addrspace(1)*, <8 x i32>, <8 x i32>, i8*, i32, i32)* @test_pmem, !18}
!18 = !{!19}
!19 = !{!"function_type", i32 0}
!28 = !{!"argId", i32 0}
!29 = !{!"implicitArgInfoListVec[0]", !28}
!30 = !{!"argId", i32 1}
!31 = !{!"implicitArgInfoListVec[1]", !30}
!32 = !{!"argId", i32 13}
!33 = !{!"implicitArgInfoListVec[2]", !32}
!34 = !{!"argId", i32 15}
!35 = !{!"explicitArgNum", i32 0}
!36 = !{!"implicitArgInfoListVec[3]", !34, !35}
!37 = !{!"argId", i32 15}
!38 = !{!"explicitArgNum", i32 1}
!39 = !{!"implicitArgInfoListVec[4]", !37, !38}
!40 = !{!"implicitArgInfoList", !29, !31, !33, !36, !39}
