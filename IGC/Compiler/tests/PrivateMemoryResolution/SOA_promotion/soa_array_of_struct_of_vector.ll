;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2024 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; REQUIRES: regkeys
;
; OpenCL private memory uses the scratch surface (SOA layout) only on Xe-HPC and later.
; RUN: igc_opt --platformbmg --ocl --igc-private-mem-resolution --regkey EnablePrivMemNewSOATranspose=1  -S %s | FileCheck %s
;

target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "spir64-unknown-unknown"

%struct = type { <4 x float> }

; Function Attrs: nofree nosync nounwind
define spir_kernel void @test(i32 addrspace(1)* nocapture writeonly %d, <8 x i32> %r0, <8 x i32> %payloadHeader, <3 x i32> %enqueuedLocalSize, i16 %localIdX, i16 %localIdY, i16 %localIdZ, i8* nocapture readnone %privateBase) {
entry:
; CHECK:    [[SIMDSIZE:%.*]] = call i32 @llvm.genx.GenISA.simdSize()
  %arr = alloca [16 x %struct], align 4
  br label %b0

b0:
; CHECK: [[A0:%.*]] = mul i32 [[SIMDSIZE]], 16
; CHECK-NOT: mul i32 4, [[A0]]
; CHECK: mul i32 1, [[A0]]
  %gep0 = getelementptr inbounds [16 x %struct], [16 x %struct]* %arr, i64 0, i64 1
  %gep1 = getelementptr inbounds %struct, %struct* %gep0, i64 0, i32 0
  br label %b1

b1:
  %l = load <4 x float>, <4 x float>* %gep1
  br label %b2

b2:
  store <4 x float> %l, <4 x float>* %gep1
  br label %exit

exit:
  ret void
}

!IGCMetadata = !{!0}
!igc.functions = !{!6}

!0 = !{!"ModuleMD", !1, !3}
!1 = !{!"compOpt", !2}
!2 = !{!"UseScratchSpacePrivateMemory", i1 true}
!3 = !{!"FuncMD", !4, !5}
!4 = !{!"FuncMDMap[1]", void (i32 addrspace(1)*, <8 x i32>, <8 x i32>, <3 x i32>, i16, i16, i16, i8*)* @test}
!5 = !{!"FuncMDValue[1]", !2, !432}
!6 = !{void (i32 addrspace(1)*, <8 x i32>, <8 x i32>, <3 x i32>, i16, i16, i16, i8*)* @test, !408}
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
