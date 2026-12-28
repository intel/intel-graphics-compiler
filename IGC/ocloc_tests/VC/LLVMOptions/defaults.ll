;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
;
; REQUIRES: pvc-supported
; UNSUPPORTED: typed-pointers
; RUN: rm -rf %t.dir && mkdir %t.dir
; RUN: llvm-as %OPAQUE_PTR_FLAG% %s -o %t.dir/input.bc
; RUN: cd %t.dir && ocloc -device pvc -llvm_input -options "-vc-codegen" -internal_options "-dump-llvm-ir" -file input.bc
; RUN: FileCheck %s < %t.dir/optimized.ll

; CHECK-LABEL: define {{.*}}@kernel(
; CHECK-NOT: br i1
; CHECK: fadd float
; CHECK: br i1

define dllexport spir_kernel void @kernel(ptr addrspace(1) "VCArgumentIOKind"="0" %p, float %x, i32 %flag) #0 {
entry:
  %sum = fadd float %x, %x
  %cond = icmp eq i32 %flag, 0
  br i1 %cond, label %store, label %exit

store:
  store float %sum, ptr addrspace(1) %p
  br label %exit

exit:
  ret void
}

attributes #0 = { nounwind "VCFunction" "VCNamedBarrierCount"="0" "VCSLMSize"="0" }

!spirv.Source = !{!0}
!0 = !{i32 0, i32 100000}
