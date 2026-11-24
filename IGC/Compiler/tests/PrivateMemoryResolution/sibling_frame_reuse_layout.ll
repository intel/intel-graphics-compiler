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
; Call graph (per-lane alloca bytes, alignment):
;
;   @test_kernel (1 B, align 1) -> @mid (4 B, align 4), @big (100 B, align 1), @leaf
;   @mid                        -> @leaf (16 B, align 16)
;
; With sibling frame reuse each function starts at or above the end of each
; of its direct callers:
;   @test_kernel [0, 1)
;   @mid         [4, 8)     start 1, aligned to 4
;   @big         [1, 101)   sibling of @mid, reuses the bytes after the kernel
;   @leaf        [16, 32)   start max(1, 8) = 8, aligned to 16; the direct
;                           kernel -> leaf edge must not place it below @mid
; Per-lane total: 101 aligned to 16 = 112.
; @mid also contains inline asm, which does not prevent the reuse.

target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "spir64-unknown-unknown"

; CHECK-LABEL: define spir_kernel void @test_kernel(
; CHECK:       [[KSIMD:%[0-9A-Za-z._]+]] = call i32 @llvm.genx.GenISA.simdSize()
; REUSE:       mul i32 [[KSIMD]], 112
; LINEAR:      mul i32 [[KSIMD]], 128
; CHECK:       mul i32 [[KSIMD]], 0
define spir_kernel void @test_kernel(i8 addrspace(1)* %out, i32 %idx, i8* %privateBase) #0 {
entry:
  %k_buf = alloca i8, align 1
  store volatile i8 1, i8* %k_buf, align 1
  call spir_func void @mid(i32 %idx, i8* %privateBase)
  call spir_func void @big(i32 %idx, i8* %privateBase)
  call spir_func void @leaf(i32 %idx, i8* %privateBase)
  %k_val = load volatile i8, i8* %k_buf, align 1
  store i8 %k_val, i8 addrspace(1)* %out, align 1
  ret void
}

; CHECK-LABEL: define internal spir_func void @big(
; CHECK:       [[BSIMD:%[0-9A-Za-z._]+]] = call i32 @llvm.genx.GenISA.simdSize()
; REUSE:       mul i32 [[BSIMD]], 112
; REUSE:       mul i32 [[BSIMD]], 1
define internal spir_func void @big(i32 %idx, i8* %privateBase) #1 {
entry:
  %b_buf = alloca [100 x i8], align 1
  %b_gep = getelementptr inbounds [100 x i8], [100 x i8]* %b_buf, i64 0, i32 %idx
  store volatile i8 3, i8* %b_gep, align 1
  ret void
}

; CHECK-LABEL: define internal spir_func void @mid(
; CHECK:       [[MSIMD:%[0-9A-Za-z._]+]] = call i32 @llvm.genx.GenISA.simdSize()
; REUSE:       mul i32 [[MSIMD]], 112
; REUSE:       mul i32 [[MSIMD]], 4
; CHECK:       call void asm sideeffect
define internal spir_func void @mid(i32 %idx, i8* %privateBase) #1 {
entry:
  %m_buf = alloca i32, align 4
  store volatile i32 2, i32* %m_buf, align 4
  call void asm sideeffect "", ""()
  call spir_func void @leaf(i32 %idx, i8* %privateBase)
  %m_val = load volatile i32, i32* %m_buf, align 4
  ret void
}

; CHECK-LABEL: define internal spir_func void @leaf(
; CHECK:       [[LSIMD:%[0-9A-Za-z._]+]] = call i32 @llvm.genx.GenISA.simdSize()
; REUSE:       mul i32 [[LSIMD]], 112
; REUSE:       mul i32 [[LSIMD]], 16
define internal spir_func void @leaf(i32 %idx, i8* %privateBase) #1 {
entry:
  %l_buf = alloca <4 x i32>, align 16
  store volatile <4 x i32> zeroinitializer, <4 x i32>* %l_buf, align 16
  ret void
}

attributes #0 = { convergent noinline nounwind }
attributes #1 = { convergent noinline nounwind }

!igc.functions = !{!0, !3, !5, !7}
!IGCMetadata = !{!9}

!0 = !{void (i8 addrspace(1)*, i32, i8*)* @test_kernel, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
!3 = !{void (i32, i8*)* @mid, !4}
!4 = !{!6}
!6 = !{!"function_type", i32 2}
!5 = !{void (i32, i8*)* @big, !4}
!7 = !{void (i32, i8*)* @leaf, !4}

!9 = !{!"ModuleMD", !10, !20}
!10 = !{!"compOpt", !11}
!11 = !{!"UseScratchSpacePrivateMemory", i1 false}
!12 = !{!"argId", i32 13}
!13 = !{!"implicitArgInfoListVec[0]", !12}
!14 = !{!"implicitArgInfoList", !13}
!16 = !{!"FuncMDMap[0]", void (i8 addrspace(1)*, i32, i8*)* @test_kernel}
!17 = !{!"FuncMDValue[0]", !14}
!18 = !{!"FuncMDMap[1]", void (i32, i8*)* @mid}
!19 = !{!"FuncMDValue[1]", !14}
!21 = !{!"FuncMDMap[2]", void (i32, i8*)* @big}
!22 = !{!"FuncMDValue[2]", !14}
!23 = !{!"FuncMDMap[3]", void (i32, i8*)* @leaf}
!24 = !{!"FuncMDValue[3]", !14}
!20 = !{!"FuncMD", !16, !17, !18, !19, !21, !22, !23, !24}

; CHECK: !"PrivateMemoryPerFG"
; CHECK: !"PrivateMemoryPerFGMap[0]", {{.*}}@test_kernel
; REUSE-NEXT: !"PrivateMemoryPerFGValue[0]", i32 112
; LINEAR-NEXT: !"PrivateMemoryPerFGValue[0]", i32 128
