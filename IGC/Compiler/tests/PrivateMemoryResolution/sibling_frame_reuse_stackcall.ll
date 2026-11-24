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
; Function group with a stack call: allocas are resolved to FP-relative
; StackAlloca offsets within the frame pushed by the sub-group head.
;
;   @test_kernel (16 B) -> subroutines @sub_a (32 B), @sub_b (48 B)
;   @sub_a              -> stack call @stack_fn (16 B, own sub-group)
;
; Kernel sub-group frame:
;   reuse:  kernel [0, 16), sub_a [16, 48), sub_b [16, 64) -> 64 B
;   linear: kernel [0, 16), sub_b [16, 64), sub_a [64, 96) -> 96 B
;
; PrivateMemoryPerFG is the deepest stack: the kernel frame (+16 B old FP),
; plus, through the subroutine @sub_a, the stack call to @stack_fn: 32 B of
; argument and return value, its 16 B frame and 16 B old FP. Subroutines do
; not push frames, so @sub_a adds no frame or argument bytes of its own:
;   reuse:  64 + 16 + 32 + 16 + 16 = 144
;   linear: 96 + 16 + 32 + 16 + 16 = 176

target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "spir64-unknown-unknown"

; CHECK-LABEL: define spir_kernel void @test_kernel(
; CHECK:       [[KSIMD:%[0-9A-Za-z._]+]] = call i32 @llvm.genx.GenISA.simdSize()
; CHECK:       mul i32 [[KSIMD]], 0
; CHECK:       call {{.*}} @llvm.genx.GenISA.StackAlloca(
define spir_kernel void @test_kernel(i32 addrspace(1)* %out, i32 %idx, <8 x i32> %r0, i8* %privateBase) #0 {
entry:
  %k_buf = alloca [4 x i32], align 16
  %k_gep = getelementptr inbounds [4 x i32], [4 x i32]* %k_buf, i64 0, i32 %idx
  store volatile i32 1, i32* %k_gep, align 4
  %a = call spir_func i32 @sub_a(i32 %idx)
  %b = call spir_func i32 @sub_b(i32 %idx)
  %k_val = load volatile i32, i32* %k_gep, align 4
  %s0 = add i32 %a, %b
  %s1 = add i32 %s0, %k_val
  store i32 %s1, i32 addrspace(1)* %out, align 4
  ret void
}

; CHECK-LABEL: define internal spir_func i32 @sub_b(
; CHECK:       [[BSIMD:%[0-9A-Za-z._]+]] = call i32 @llvm.genx.GenISA.simdSize()
; CHECK:       mul i32 [[BSIMD]], 16
; CHECK:       call {{.*}} @llvm.genx.GenISA.StackAlloca(
define internal spir_func i32 @sub_b(i32 %idx) #1 {
entry:
  %b_buf = alloca [12 x i32], align 16
  %b_gep = getelementptr inbounds [12 x i32], [12 x i32]* %b_buf, i64 0, i32 %idx
  store volatile i32 3, i32* %b_gep, align 4
  %b_val = load volatile i32, i32* %b_gep, align 4
  ret i32 %b_val
}

; CHECK-LABEL: define internal spir_func i32 @sub_a(
; CHECK:       [[ASIMD:%[0-9A-Za-z._]+]] = call i32 @llvm.genx.GenISA.simdSize()
; REUSE:       mul i32 [[ASIMD]], 16
; LINEAR:      mul i32 [[ASIMD]], 64
; CHECK:       call {{.*}} @llvm.genx.GenISA.StackAlloca(
define internal spir_func i32 @sub_a(i32 %idx) #1 {
entry:
  %a_buf = alloca [8 x i32], align 16
  %a_gep = getelementptr inbounds [8 x i32], [8 x i32]* %a_buf, i64 0, i32 %idx
  store volatile i32 2, i32* %a_gep, align 4
  %s = call spir_func i32 @stack_fn(i32 %idx)
  %a_val = load volatile i32, i32* %a_gep, align 4
  %r = add i32 %a_val, %s
  ret i32 %r
}

; CHECK-LABEL: define spir_func i32 @stack_fn(
; CHECK:       [[SSIMD:%[0-9A-Za-z._]+]] = call i32 @llvm.genx.GenISA.simdSize()
; CHECK:       mul i32 [[SSIMD]], 0
; CHECK:       call {{.*}} @llvm.genx.GenISA.StackAlloca(
define spir_func i32 @stack_fn(i32 %idx) #2 {
entry:
  %s_buf = alloca [4 x i32], align 16
  %s_gep = getelementptr inbounds [4 x i32], [4 x i32]* %s_buf, i64 0, i32 %idx
  store volatile i32 4, i32* %s_gep, align 4
  %s_val = load volatile i32, i32* %s_gep, align 4
  ret i32 %s_val
}

attributes #0 = { convergent noinline nounwind }
attributes #1 = { convergent noinline nounwind }
attributes #2 = { convergent noinline nounwind "visaStackCall" }

!igc.functions = !{!0, !3, !5, !7}
!IGCMetadata = !{!9}

!0 = !{void (i32 addrspace(1)*, i32, <8 x i32>, i8*)* @test_kernel, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
!3 = !{i32 (i32)* @sub_a, !4}
!4 = !{!6}
!6 = !{!"function_type", i32 2}
!5 = !{i32 (i32)* @sub_b, !4}
!7 = !{i32 (i32)* @stack_fn, !4}

!9 = !{!"ModuleMD", !10}
!10 = !{!"compOpt", !11}
!11 = !{!"UseScratchSpacePrivateMemory", i1 false}

; CHECK: !"PrivateMemoryPerFG"
; CHECK: !"PrivateMemoryPerFGMap[0]", {{.*}}@test_kernel
; REUSE-NEXT: !"PrivateMemoryPerFGValue[0]", i32 144
; LINEAR-NEXT: !"PrivateMemoryPerFGValue[0]", i32 176
