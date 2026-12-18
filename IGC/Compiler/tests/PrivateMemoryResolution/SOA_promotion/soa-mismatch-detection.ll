;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2025 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; REQUIRES: regkeys,llvm-16-plus
;
; OpenCL private memory uses the scratch surface (SOA layout) only on Xe-HPC and later.
; RUN: igc_opt --platformbmg --opaque-pointers --ocl --igc-private-mem-resolution --regkey EnablePrivMemNewSOATranspose=1 --regkey EnableOpaquePointersBackend=1 --regkey EnableAggressiveSOAPromotion=0 -S %s | FileCheck %s --check-prefixes=CHECK,NOAGG
; RUN: igc_opt --platformbmg --opaque-pointers --ocl --igc-private-mem-resolution --regkey EnablePrivMemNewSOATranspose=1 --regkey EnableOpaquePointersBackend=1 --regkey EnableAggressiveSOAPromotion=1 --regkey EnableAggressiveSOAProfitabilityCheck=0 -S %s | FileCheck %s --check-prefixes=CHECK,AGG
;
; This test is testing "MismatchDetected" algorithm in LowerGEPForPrivMem.cpp
; The purpose of this test is to validate whether various combinations of allocas/geps/load/stores
; are not mismatched and then failing due to asserts or causing miscalculations at runtime.

target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "spir64-unknown-unknown"

%"struct.ispc::vec_t" = type { i32, i32, i32 }

; Function Attrs: nofree nosync nounwind
define spir_kernel void @test(ptr nocapture writeonly %d, <8 x i32> %r0, <8 x i32> %payloadHeader, <3 x i32> %enqueuedLocalSize, i16 %localIdX, i16 %localIdY, i16 %localIdZ, ptr nocapture readnone %privateBase) {
entry:
; CHECK:    [[SIMDSIZE:%.*]] = call i32 @llvm.genx.GenISA.simdSize()
  %arr = alloca [136 x i8], align 16
  br label %b0

b0:
; This is not valid case since i8 and float have different sizes
; CHECK-NOT: error
  %index = getelementptr inbounds i8, ptr %arr, i64 120
  %load = load <4 x float>, ptr %index, align 8
  br label %exit

exit:
; This is valid case: because i32 and float have 32 bits
; CHECK: insertelement <2 x float> {{.*}}, float {{.*}}, i32 0
; CHECK: insertelement <2 x float> {{.*}}, float {{.*}}, i32 1
  %arr2 = alloca [1024 x i32], align 4
  %l = load <2 x float>, ptr %arr2

; This case is not valid because i32 and i8 have different sizes, unless the
; array is lowered byte-precisely (aggressive promotion): the byte is then read
; at its offset within the element of the lane.
; NOAGG:    %load2 = load i8, ptr {{.*}}
; AGG:      [[ARR3_GEP:%.*]] = getelementptr i8, ptr {{%.*}}, i32 0
; AGG-NEXT: load i8, ptr [[ARR3_GEP]], align 1
  %arr3 = alloca [512 x i32]
  %load2 = load i8, ptr %arr3

; This case tests whether load the size of allocas scalar type isn't marked as possible SOA layout
; CHECK:    [[LOAD:%.*]] = load <2 x i32>, ptr {{.*}}, align 4
  %arr4 = alloca [2 x double], align 8
  %gep4 = getelementptr inbounds [2 x double], ptr %arr4, i64 0, i64 0
  %load3 = load <2 x i32>, ptr %gep4, align 4

; Case Alloca->Store->Gep->Store: This case is not valid due to different sizes

; NOAGG:    store <4 x i32> zeroinitializer, ptr {{.*}}
; NOAGG:    [[OFFSET_GEP:%.*]] = getelementptr i8, ptr {{.*}}, i32 16
; NOAGG:    store i32 0, ptr [[OFFSET_GEP]], align 4

; With aggressive promotion the homogeneous struct array is flattened to
; 24 x i32. The <4 x i32> store is split into elements 0..3 and the i32 store at byte
; offset 16 maps to element 4.
; AGG:      [[ELT4_OFF:%.*]] = mul i32 [[SIMDSIZE]], 16
; AGG-NEXT: [[ELT4_ADDR:%.*]] = add nuw nsw i32 {{%.*}}, [[ELT4_OFF]]
; AGG-NEXT: [[ELT4_PTR:%.*]] = inttoptr i32 [[ELT4_ADDR]] to ptr
; AGG-NEXT: [[ELT4_GEP:%.*]] = getelementptr i32, ptr [[ELT4_PTR]], i32 0
; AGG-NEXT: store i32 0, ptr [[ELT4_GEP]], align 4

  %offset.i.i.i.i = alloca [8 x %"struct.ispc::vec_t"], align 4
  store <4 x i32> zeroinitializer, ptr %offset.i.i.i.i, align 4
  %offset_gep = getelementptr i8, ptr %offset.i.i.i.i, i32 16
  store i32 0, ptr %offset_gep, align 4

  ret void
}

!IGCMetadata = !{!0}
!igc.functions = !{!6}

!0 = !{!"ModuleMD", !1, !3}
!1 = !{!"compOpt", !2}
!2 = !{!"UseScratchSpacePrivateMemory", i1 true}
!3 = !{!"FuncMD", !4, !5}
!4 = !{!"FuncMDMap[1]", ptr @test}
!5 = !{!"FuncMDValue[1]", !2, !432}
!6 = !{ptr @test, !408}
!408 = !{!409}
!409 = !{!"function_type", i32 0}
!418 = !{!"argId", i32 0}
!419 = !{!"implicitArgInfoListVec[0]", !418}
!420 = !{!"argId", i32 1}
!421 = !{!"implicitArgInfoListVec[1]", !420}
!422 = !{!"argId", i32 7}
!423 = !{!"implicitArgInfoListVec[2]", !422}
!424 = !{!"argId", i32 8}
!425 = !{!"implicitArgInfoListVec[3]", !424}
!426 = !{!"argId", i32 9}
!427 = !{!"implicitArgInfoListVec[4]", !426}
!428 = !{!"argId", i32 10}
!429 = !{!"implicitArgInfoListVec[5]", !428}
!430 = !{!"argId", i32 13}
!431 = !{!"implicitArgInfoListVec[6]", !430}
!432 = !{!"implicitArgInfoList", !419, !421, !423, !425, !427, !429, !431}
