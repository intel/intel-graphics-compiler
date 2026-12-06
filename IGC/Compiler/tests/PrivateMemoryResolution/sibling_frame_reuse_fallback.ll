;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; REQUIRES: regkeys
;
; RUN: %if llvm-16-plus %{ igc_opt --opaque-pointers --ocl --platformpvc --GenXCodeGenModule --regkey DisableSOAPromotion=1,StackOverflowDetection=1,EnablePrivMemSiblingFrameReuse=1 --igc-private-mem-resolution --igc-serialize-metadata -S < %s 2>&1 | FileCheck %s %}
; RUN: %if !llvm-17-plus %{ igc_opt --typed-pointers --ocl --platformpvc --GenXCodeGenModule --regkey DisableSOAPromotion=1,StackOverflowDetection=1,EnablePrivMemSiblingFrameReuse=1 --igc-private-mem-resolution --igc-serialize-metadata -S < %s 2>&1 | FileCheck %s %}
; RUN: %if debug && llvm-16-plus %{ igc_opt --opaque-pointers --ocl --platformpvc --GenXCodeGenModule --regkey DisableSOAPromotion=1,StackOverflowDetection=1,EnablePrivMemSiblingFrameReuse=1 --igc-private-mem-resolution -debug-only=igc-module-alloca-analysis -disable-output < %s 2>&1 | FileCheck %s --check-prefix=DEBUG %}
;
; DEBUG: Sibling frame reuse disabled for sub-group stack_fn: __stackoverflow_detection has no direct caller in its sub-group
; DEBUG-NOT: Sibling frame reuse disabled

; Functions are printed with the last kernel's function group first.
; CHECK-LABEL: define spir_kernel void @kernel_indirect(
; CHECK-LABEL: define internal spir_func void @sub_f(
; CHECK:       [[FSIMD:%[0-9A-Za-z._]+]] = call i32 @llvm.genx.GenISA.simdSize()
; CHECK:       mul i32 [[FSIMD]], 16
; CHECK-LABEL: define internal spir_func void @sub_e(
; CHECK:       [[ESIMD:%[0-9A-Za-z._]+]] = call i32 @llvm.genx.GenISA.simdSize()
; CHECK:       mul i32 [[ESIMD]], 16
; CHECK-LABEL: define spir_func i32 @stack_fn(
; CHECK:       [[SSIMD:%[0-9A-Za-z._]+]] = call i32 @llvm.genx.GenISA.simdSize()
; CHECK:       mul i32 [[SSIMD]], 0
; CHECK-LABEL: define spir_func void @__stackoverflow_detection(
; CHECK:       [[DSIMD:%[0-9A-Za-z._]+]] = call i32 @llvm.genx.GenISA.simdSize()
; CHECK:       mul i32 [[DSIMD]], 16

target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "spir64-unknown-unknown"

; Kernel 1: with StackOverflowDetection, a clone of @__stackoverflow_detection
; is added as a subroutine to the sub-group of every stack-call function, but
; its calls there are only emitted later, in EmitVISAPass (the kernel keeps the
; dummy call inserted by StackOverflowDetectionPass until after this pass). Without a caller in the IR the call
; DAG cannot place it, so the sub-group of @stack_fn must keep the linear
; layout instead of putting @__stackoverflow_detection at offset 0, on top of
; the allocas of @stack_fn.
define spir_kernel void @kernel_sod(i32 addrspace(1)* %out, i32 %idx, <8 x i32> %r0, i8* %privateBase) #0 {
entry:
  call spir_func void @__stackoverflow_detection()
  %r = call spir_func i32 @stack_fn(i32 %idx)
  store i32 %r, i32 addrspace(1)* %out, align 4
  ret void
}

define spir_func i32 @stack_fn(i32 %idx) #2 {
entry:
  %s_buf = alloca [4 x i32], align 16
  %s_gep = getelementptr inbounds [4 x i32], [4 x i32]* %s_buf, i64 0, i32 %idx
  store volatile i32 4, i32* %s_gep, align 4
  %s_val = load volatile i32, i32* %s_gep, align 4
  ret i32 %s_val
}

define spir_func void @__stackoverflow_detection() #1 {
entry:
  %sod_buf = alloca [4 x i32], align 16
  %sod_gep = getelementptr inbounds [4 x i32], [4 x i32]* %sod_buf, i64 0, i32 0
  store volatile i32 5, i32* %sod_gep, align 4
  ret void
}

; Kernel 2: @sub_e makes an indirect call. The callee pushes its own frame
; above this one, so the siblings @sub_e and @sub_f still share [16, 64).
define spir_kernel void @kernel_indirect(i32 addrspace(1)* %out, void ()* %fp, i32 %idx, i8* %privateBase) #0 {
entry:
  %k_buf = alloca [4 x i32], align 16
  %k_gep = getelementptr inbounds [4 x i32], [4 x i32]* %k_buf, i64 0, i32 %idx
  store volatile i32 1, i32* %k_gep, align 4
  call spir_func void @sub_e(void ()* %fp, i32 %idx)
  call spir_func void @sub_f(i32 %idx)
  ret void
}

define internal spir_func void @sub_f(i32 %idx) #1 {
entry:
  %f_buf = alloca [12 x i32], align 16
  %f_gep = getelementptr inbounds [12 x i32], [12 x i32]* %f_buf, i64 0, i32 %idx
  store volatile i32 3, i32* %f_gep, align 4
  ret void
}

define internal spir_func void @sub_e(void ()* %fp, i32 %idx) #1 {
entry:
  %e_buf = alloca [8 x i32], align 16
  %e_gep = getelementptr inbounds [8 x i32], [8 x i32]* %e_buf, i64 0, i32 %idx
  store volatile i32 2, i32* %e_gep, align 4
  call spir_func void %fp()
  ret void
}

attributes #0 = { convergent noinline nounwind }
attributes #1 = { convergent noinline nounwind }
attributes #2 = { convergent noinline nounwind "visaStackCall" }

!igc.functions = !{!0, !1, !3, !5, !7, !8}
!IGCMetadata = !{!9}

!0 = !{void (i32 addrspace(1)*, i32, <8 x i32>, i8*)* @kernel_sod, !2}
!1 = !{void (i32 addrspace(1)*, void ()*, i32, i8*)* @kernel_indirect, !2}
!2 = !{!12}
!12 = !{!"function_type", i32 0}
!3 = !{i32 (i32)* @stack_fn, !4}
!4 = !{!6}
!6 = !{!"function_type", i32 2}
!5 = !{void ()* @__stackoverflow_detection, !4}
!7 = !{void (void ()*, i32)* @sub_e, !4}
!8 = !{void (i32)* @sub_f, !4}

!9 = !{!"ModuleMD", !10}
!10 = !{!"compOpt", !11}
!11 = !{!"UseScratchSpacePrivateMemory", i1 false}

; CHECK: !"PrivateMemoryPerFGMap[{{[0-9]+}}]", {{.*}}@kernel_indirect
; CHECK-NEXT: !"PrivateMemoryPerFGValue[{{[0-9]+}}]", i32 4176
