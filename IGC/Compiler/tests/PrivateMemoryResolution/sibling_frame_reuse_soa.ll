;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; REQUIRES: regkeys
;
; RUN: %if llvm-16-plus %{ igc_opt --opaque-pointers --ocl --platformPtl --GenXCodeGenModule --regkey EnablePrivMemNewSOATranspose=1,EnableAggressiveSOAPromotion=1,EnablePrivMemSiblingFrameReuse=1 --igc-private-mem-resolution --igc-serialize-metadata -S < %s 2>&1 | FileCheck %s --check-prefixes=CHECK,REUSE %}
; RUN: %if !llvm-17-plus %{ igc_opt --typed-pointers --ocl --platformPtl --GenXCodeGenModule --regkey EnablePrivMemNewSOATranspose=1,EnableAggressiveSOAPromotion=1,EnablePrivMemSiblingFrameReuse=1 --igc-private-mem-resolution --igc-serialize-metadata -S < %s 2>&1 | FileCheck %s --check-prefixes=CHECK,REUSE %}
; RUN: %if llvm-16-plus %{ igc_opt --opaque-pointers --ocl --platformPtl --GenXCodeGenModule --regkey EnablePrivMemNewSOATranspose=1,EnableAggressiveSOAPromotion=1,EnablePrivMemSiblingFrameReuse=0 --igc-private-mem-resolution --igc-serialize-metadata -S < %s 2>&1 | FileCheck %s --check-prefixes=CHECK,LINEAR %}
; RUN: %if !llvm-17-plus %{ igc_opt --typed-pointers --ocl --platformPtl --GenXCodeGenModule --regkey EnablePrivMemNewSOATranspose=1,EnableAggressiveSOAPromotion=1,EnablePrivMemSiblingFrameReuse=0 --igc-private-mem-resolution --igc-serialize-metadata -S < %s 2>&1 | FileCheck %s --check-prefixes=CHECK,LINEAR %}
;
; SoA-transposed allocas use the same per-lane section offsets as the AoS
; layout (only the in-section interleaving changes), so sibling reuse applies
; to them as well:
;   @test_kernel (16 B) -> @sub_a ([64 x float], 256 B), @sub_b ([32 x float], 128 B)
;   reuse:  kernel [0, 16), sub_a [16, 272), sub_b [16, 144) -> 272 B
;   linear: kernel [0, 16), sub_b [16, 144), sub_a [144, 400) -> 400 B

; CHECK-LABEL: define spir_kernel void @test_kernel(
; CHECK-LABEL: define internal spir_func float @sub_b(
; CHECK:       [[BLANE16:%[0-9A-Za-z._]+]] = call i16 @llvm.genx.GenISA.simdLaneId()
; CHECK:       [[BLANE:%[0-9A-Za-z._]+]] = zext i16 [[BLANE16]] to i32
; CHECK:       [[BSIMD:%[0-9A-Za-z._]+]] = call i32 @llvm.genx.GenISA.simdSize()
; CHECK:       mul i32 [[BSIMD]], 16
; CHECK:       mul i32 [[BLANE]], 4
; CHECK-LABEL: define internal spir_func float @sub_a(
; CHECK:       [[ALANE16:%[0-9A-Za-z._]+]] = call i16 @llvm.genx.GenISA.simdLaneId()
; CHECK:       [[ALANE:%[0-9A-Za-z._]+]] = zext i16 [[ALANE16]] to i32
; CHECK:       [[ASIMD:%[0-9A-Za-z._]+]] = call i32 @llvm.genx.GenISA.simdSize()
; REUSE:       mul i32 [[ASIMD]], 16
; LINEAR:      mul i32 [[ASIMD]], 144
; CHECK:       mul i32 [[ALANE]], 4
; CHECK-NOT:   mul i32 [[ALANE]], 256

target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "spir64-unknown-unknown"

define spir_kernel void @test_kernel(float addrspace(1)* %out, i32 %idx, i8* %privateBase) #0 {
entry:
  %k_buf = alloca [4 x float], align 4
  %k_gep = getelementptr inbounds [4 x float], [4 x float]* %k_buf, i64 0, i32 %idx
  store float 1.0, float* %k_gep, align 4
  %a = call spir_func float @sub_a(i32 %idx)
  %b = call spir_func float @sub_b(i32 %idx)
  %k_val = load float, float* %k_gep, align 4
  %s0 = fadd float %a, %b
  %s1 = fadd float %s0, %k_val
  store float %s1, float addrspace(1)* %out, align 4
  ret void
}

define internal spir_func float @sub_a(i32 %idx) #1 {
entry:
  %a_buf = alloca [64 x float], align 4
  %a_gep = getelementptr inbounds [64 x float], [64 x float]* %a_buf, i64 0, i32 %idx
  store float 2.0, float* %a_gep, align 4
  %a_gep2 = getelementptr inbounds [64 x float], [64 x float]* %a_buf, i64 0, i32 3
  %a_val = load float, float* %a_gep2, align 4
  ret float %a_val
}

define internal spir_func float @sub_b(i32 %idx) #1 {
entry:
  %b_buf = alloca [32 x float], align 4
  %b_gep = getelementptr inbounds [32 x float], [32 x float]* %b_buf, i64 0, i32 %idx
  store float 3.0, float* %b_gep, align 4
  %b_gep2 = getelementptr inbounds [32 x float], [32 x float]* %b_buf, i64 0, i32 5
  %b_val = load float, float* %b_gep2, align 4
  ret float %b_val
}

attributes #0 = { convergent noinline nounwind }
attributes #1 = { convergent noinline nounwind }

!igc.functions = !{!0, !3, !5}
!IGCMetadata = !{!9}

!0 = !{void (float addrspace(1)*, i32, i8*)* @test_kernel, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
!3 = !{float (i32)* @sub_a, !4}
!4 = !{!6}
!6 = !{!"function_type", i32 2}
!5 = !{float (i32)* @sub_b, !4}

!9 = !{!"ModuleMD", !10, !20}
!10 = !{!"compOpt", !11}
!11 = !{!"UseScratchSpacePrivateMemory", i1 false}
!12 = !{!"argId", i32 13}
!13 = !{!"implicitArgInfoListVec[0]", !12}
!14 = !{!"implicitArgInfoList", !13}
!16 = !{!"FuncMDMap[0]", void (float addrspace(1)*, i32, i8*)* @test_kernel}
!17 = !{!"FuncMDValue[0]", !14}
!18 = !{!"FuncMDMap[1]", float (i32)* @sub_a}
!19 = !{!"FuncMDValue[1]", !14}
!21 = !{!"FuncMDMap[2]", float (i32)* @sub_b}
!22 = !{!"FuncMDValue[2]", !14}
!20 = !{!"FuncMD", !16, !17, !18, !19, !21, !22}

; CHECK: !"PrivateMemoryPerFGMap[0]", {{.*}}@test_kernel
; REUSE-NEXT: !"PrivateMemoryPerFGValue[0]", i32 272
; LINEAR-NEXT: !"PrivateMemoryPerFGValue[0]", i32 400
