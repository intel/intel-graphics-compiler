;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; REQUIRES: regkeys
;
; RUN: %if llvm-16-plus %{ igc_opt --opaque-pointers --ocl --platformpvc --GenXCodeGenModule --regkey DisableSOAPromotion=1,SupportUniformPrivateMemorySpace=1,EnablePrivMemSiblingFrameReuse=1 --igc-private-mem-resolution --igc-serialize-metadata -S < %s 2>&1 | FileCheck %s --check-prefixes=CHECK,REUSE %}
; RUN: %if !llvm-17-plus %{ igc_opt --typed-pointers --ocl --platformpvc --GenXCodeGenModule --regkey DisableSOAPromotion=1,SupportUniformPrivateMemorySpace=1,EnablePrivMemSiblingFrameReuse=1 --igc-private-mem-resolution --igc-serialize-metadata -S < %s 2>&1 | FileCheck %s --check-prefixes=CHECK,REUSE %}
; RUN: %if llvm-16-plus %{ igc_opt --opaque-pointers --ocl --platformpvc --GenXCodeGenModule --regkey DisableSOAPromotion=1,SupportUniformPrivateMemorySpace=1,EnablePrivMemSiblingFrameReuse=0 --igc-private-mem-resolution --igc-serialize-metadata -S < %s 2>&1 | FileCheck %s --check-prefixes=CHECK,LINEAR %}
; RUN: %if !llvm-17-plus %{ igc_opt --typed-pointers --ocl --platformpvc --GenXCodeGenModule --regkey DisableSOAPromotion=1,SupportUniformPrivateMemorySpace=1,EnablePrivMemSiblingFrameReuse=0 --igc-private-mem-resolution --igc-serialize-metadata -S < %s 2>&1 | FileCheck %s --check-prefixes=CHECK,LINEAR %}
;
; Uniform and non-uniform allocas are laid out in two separate regions and
; the call-DAG reuse is applied to each region independently.
;
;   @test_kernel: uniform i32,       non-uniform i32  -> calls @sub_a, @sub_b
;   @sub_a:       uniform [4 x i32], non-uniform i64
;   @sub_b:       uniform [2 x i32]
;
; Reuse:  uniform     kernel [0, 4), sub_a [4, 20), sub_b [4, 12) -> 20 B
;         non-uniform kernel [0, 4), sub_a [8, 16)                -> 16 B/lane
; Linear: uniform     kernel [0, 4), sub_b [4, 12), sub_a [12, 28) -> 28 B
;         non-uniform kernel [0, 4), sub_a [8, 16)                 -> 16 B/lane
; The non-uniform region starts after the uniform one, aligned to 8.

target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "spir64-unknown-unknown"

; CHECK-LABEL: define spir_kernel void @test_kernel(
; REUSE:       add i32 24,
; LINEAR:      add i32 32,
define spir_kernel void @test_kernel(i32 addrspace(1)* %out, i32 %idx, i8* %privateBase) #0 {
entry:
  %k_uni = alloca i32, align 4, !uniform !100
  %k_var = alloca i32, align 4
  store volatile i32 1, i32* %k_uni, align 4
  store volatile i32 %idx, i32* %k_var, align 4
  call spir_func void @sub_a(i32 %idx, i8* %privateBase)
  call spir_func void @sub_b(i32 %idx, i8* %privateBase)
  %u = load volatile i32, i32* %k_uni, align 4
  %v = load volatile i32, i32* %k_var, align 4
  %s = add i32 %u, %v
  store i32 %s, i32 addrspace(1)* %out, align 4
  ret void
}

; CHECK-LABEL: define internal spir_func void @sub_b(
; CHECK:       add nuw nsw i32 {{%.*}}, 4
define internal spir_func void @sub_b(i32 %idx, i8* %privateBase) #1 {
entry:
  %b_uni = alloca [2 x i32], align 4, !uniform !100
  %b_gep = getelementptr inbounds [2 x i32], [2 x i32]* %b_uni, i64 0, i32 %idx
  store volatile i32 3, i32* %b_gep, align 4
  ret void
}

; CHECK-LABEL: define internal spir_func void @sub_a(
; CHECK:       [[ASIMD:%[0-9A-Za-z._]+]] = call i32 @llvm.genx.GenISA.simdSize()
; REUSE:       add nuw nsw i32 {{%.*}}, 4
; LINEAR:      add nuw nsw i32 {{%.*}}, 12
; CHECK:       [[ASEC:%[0-9A-Za-z._]+]] = mul i32 [[ASIMD]], 8
; REUSE:       add i32 24, [[ASEC]]
; LINEAR:      add i32 32, [[ASEC]]
define internal spir_func void @sub_a(i32 %idx, i8* %privateBase) #1 {
entry:
  %a_uni = alloca [4 x i32], align 4, !uniform !100
  %a_var = alloca i64, align 8
  %a_gep = getelementptr inbounds [4 x i32], [4 x i32]* %a_uni, i64 0, i32 %idx
  store volatile i32 2, i32* %a_gep, align 4
  store volatile i64 2, i64* %a_var, align 8
  ret void
}

attributes #0 = { convergent noinline nounwind }
attributes #1 = { convergent noinline nounwind }

!igc.functions = !{!0, !3, !5}
!IGCMetadata = !{!9}

!0 = !{void (i32 addrspace(1)*, i32, i8*)* @test_kernel, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
!3 = !{void (i32, i8*)* @sub_a, !4}
!4 = !{!6}
!6 = !{!"function_type", i32 2}
!5 = !{void (i32, i8*)* @sub_b, !4}

!9 = !{!"ModuleMD", !10, !20}
!10 = !{!"compOpt", !11}
!11 = !{!"UseScratchSpacePrivateMemory", i1 false}
!12 = !{!"argId", i32 13}
!13 = !{!"implicitArgInfoListVec[0]", !12}
!14 = !{!"implicitArgInfoList", !13}
!16 = !{!"FuncMDMap[0]", void (i32 addrspace(1)*, i32, i8*)* @test_kernel}
!17 = !{!"FuncMDValue[0]", !14}
!18 = !{!"FuncMDMap[1]", void (i32, i8*)* @sub_a}
!19 = !{!"FuncMDValue[1]", !14}
!21 = !{!"FuncMDMap[2]", void (i32, i8*)* @sub_b}
!22 = !{!"FuncMDValue[2]", !14}
!20 = !{!"FuncMD", !16, !17, !18, !19, !21, !22}
!100 = !{}
