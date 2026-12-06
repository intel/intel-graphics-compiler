;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; REQUIRES: regkeys
;
; RUN: %if llvm-16-plus %{ igc_opt --opaque-pointers --ocl --platformpvc --GenXCodeGenModule --regkey DisableSOAPromotion=1,EnablePrivMemSiblingFrameReuse=1 --igc-private-mem-resolution --igc-serialize-metadata -S < %s 2>&1 | FileCheck %s --check-prefixes=CHECK,REUSE %}
; RUN: %if !llvm-17-plus %{ igc_opt --typed-pointers --ocl --platformpvc --GenXCodeGenModule --regkey DisableSOAPromotion=1,EnablePrivMemSiblingFrameReuse=1 --igc-private-mem-resolution --igc-serialize-metadata -S < %s 2>&1 | FileCheck %s --check-prefixes=CHECK,REUSE %}
; RUN: %if llvm-16-plus %{ igc_opt --opaque-pointers --ocl --platformpvc --GenXCodeGenModule --regkey DisableSOAPromotion=1,EnablePrivMemSiblingFrameReuse=0 --igc-private-mem-resolution --igc-serialize-metadata -S < %s 2>&1 | FileCheck %s --check-prefixes=CHECK,LINEAR %}
; RUN: %if !llvm-17-plus %{ igc_opt --typed-pointers --ocl --platformpvc --GenXCodeGenModule --regkey DisableSOAPromotion=1,EnablePrivMemSiblingFrameReuse=0 --igc-private-mem-resolution --igc-serialize-metadata -S < %s 2>&1 | FileCheck %s --check-prefixes=CHECK,LINEAR %}
;
; Verify non-concurrent sibling subroutine callees (@branch_b and @branch_a)
; reuse private frame offsets right after @test_kernel ([16, 64) and [16, 48)),
; while their shared callee @shared_leaf is placed after max(64, 48) = 64
; ([64, 80)), shrinking total per-WI private memory from 112 B to 80 B.

target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "spir64-unknown-unknown"

; CHECK-LABEL: define spir_kernel void @test_kernel(
; CHECK:       [[KSIMD:%[0-9A-Za-z._]+]] = call i32 @llvm.genx.GenISA.simdSize()
; REUSE:       mul i32 [[KSIMD]], 80
; LINEAR:      mul i32 [[KSIMD]], 112
; CHECK:       mul i32 [[KSIMD]], 0
define spir_kernel void @test_kernel(i32 addrspace(1)* %out, i32 %idx, i8* %privateBase) #0 {
entry:
  %k_buf = alloca [4 x i32], align 16
  %k_gep = getelementptr inbounds [4 x i32], [4 x i32]* %k_buf, i64 0, i32 %idx
  store volatile i32 1, i32* %k_gep, align 4
  %a = call spir_func i32 @branch_a(i32 %idx, i8* %privateBase)
  %b = call spir_func i32 @branch_b(i32 %idx, i8* %privateBase)
  %k_val = load volatile i32, i32* %k_gep, align 4
  %sum0 = add i32 %a, %b
  %sum1 = add i32 %sum0, %k_val
  store i32 %sum1, i32 addrspace(1)* %out, align 4
  ret void
}

; CHECK-LABEL: define internal spir_func i32 @branch_b(
; CHECK:       [[BSIMD:%[0-9A-Za-z._]+]] = call i32 @llvm.genx.GenISA.simdSize()
; REUSE:       mul i32 [[BSIMD]], 80
; REUSE:       mul i32 [[BSIMD]], 16
define internal spir_func i32 @branch_b(i32 %idx, i8* %privateBase) #1 {
entry:
  %b_buf = alloca [12 x i32], align 16
  %b_gep = getelementptr inbounds [12 x i32], [12 x i32]* %b_buf, i64 0, i32 %idx
  store volatile i32 3, i32* %b_gep, align 4
  %leaf = call spir_func i32 @shared_leaf(i32 %idx, i8* %privateBase)
  %b_val = load volatile i32, i32* %b_gep, align 4
  %res = add i32 %b_val, %leaf
  ret i32 %res
}

; CHECK-LABEL: define internal spir_func i32 @branch_a(
; CHECK:       [[ASIMD:%[0-9A-Za-z._]+]] = call i32 @llvm.genx.GenISA.simdSize()
; REUSE:       mul i32 [[ASIMD]], 80
; REUSE:       mul i32 [[ASIMD]], 16
define internal spir_func i32 @branch_a(i32 %idx, i8* %privateBase) #1 {
entry:
  %a_buf = alloca [8 x i32], align 16
  %a_gep = getelementptr inbounds [8 x i32], [8 x i32]* %a_buf, i64 0, i32 %idx
  store volatile i32 2, i32* %a_gep, align 4
  %leaf = call spir_func i32 @shared_leaf(i32 %idx, i8* %privateBase)
  %a_val = load volatile i32, i32* %a_gep, align 4
  %res = add i32 %a_val, %leaf
  ret i32 %res
}

; CHECK-LABEL: define internal spir_func i32 @shared_leaf(
; CHECK:       [[LSIMD:%[0-9A-Za-z._]+]] = call i32 @llvm.genx.GenISA.simdSize()
; REUSE:       mul i32 [[LSIMD]], 80
; REUSE:       mul i32 [[LSIMD]], 64
define internal spir_func i32 @shared_leaf(i32 %idx, i8* %privateBase) #1 {
entry:
  %l_buf = alloca [4 x i32], align 16
  %l_gep = getelementptr inbounds [4 x i32], [4 x i32]* %l_buf, i64 0, i32 %idx
  store volatile i32 4, i32* %l_gep, align 4
  %l_val = load volatile i32, i32* %l_gep, align 4
  ret i32 %l_val
}

attributes #0 = { convergent noinline nounwind }
attributes #1 = { convergent noinline nounwind }

!igc.functions = !{!0, !3, !5, !7}
!IGCMetadata = !{!9}

!0 = !{void (i32 addrspace(1)*, i32, i8*)* @test_kernel, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
!3 = !{i32 (i32, i8*)* @branch_a, !4}
!4 = !{!6}
!6 = !{!"function_type", i32 2}
!5 = !{i32 (i32, i8*)* @branch_b, !4}
!7 = !{i32 (i32, i8*)* @shared_leaf, !4}

!9 = !{!"ModuleMD", !10, !20}
!10 = !{!"compOpt", !11}
!11 = !{!"UseScratchSpacePrivateMemory", i1 false}
!12 = !{!"argId", i32 13}
!13 = !{!"implicitArgInfoListVec[0]", !12}
!14 = !{!"implicitArgInfoList", !13}
!16 = !{!"FuncMDMap[0]", void (i32 addrspace(1)*, i32, i8*)* @test_kernel}
!17 = !{!"FuncMDValue[0]", !14}
!18 = !{!"FuncMDMap[1]", i32 (i32, i8*)* @branch_a}
!19 = !{!"FuncMDValue[1]", !14}
!21 = !{!"FuncMDMap[2]", i32 (i32, i8*)* @branch_b}
!22 = !{!"FuncMDValue[2]", !14}
!23 = !{!"FuncMDMap[3]", i32 (i32, i8*)* @shared_leaf}
!24 = !{!"FuncMDValue[3]", !14}
!20 = !{!"FuncMD", !16, !17, !18, !19, !21, !22, !23, !24}

; CHECK: !"PrivateMemoryPerFG"
; CHECK: !"PrivateMemoryPerFGMap[0]", {{.*}}@test_kernel
; REUSE-NEXT: !"PrivateMemoryPerFGValue[0]", i32 80
; LINEAR-NEXT: !"PrivateMemoryPerFGValue[0]", i32 112
