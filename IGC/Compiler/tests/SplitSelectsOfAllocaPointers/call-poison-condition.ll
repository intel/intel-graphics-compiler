;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
; REQUIRES: regkeys, llvm-16-plus
;
; Check that a call split on a select condition that may be poison branches on the frozen condition.
; A branch on poison is undefined behavior, and the original call could run with a poison pointer.
;
; RUN: igc_opt --opaque-pointers --ocl --platformpvc --igc-split-selects-of-alloca-pointers \
; RUN:   --regkey EnableSelectOfAllocaPtrSplit=1 --regkey DisablePredicatedLoadForAllocaPtrSelectSplit=1 \
; RUN:   -verify -S %s | FileCheck %s

; CHECK-LABEL: define spir_kernel void @maybe_poison_condition(
; CHECK:         [[FR:%.*]] = freeze i1 %c
; CHECK:         br i1 [[FR]],
; CHECK:         call void @write_output(ptr %left, ptr addrspace(1) %out)
; CHECK:         call void @write_output(ptr %right, ptr addrspace(1) %out)
; CHECK:         ret void

; CHECK-LABEL: define spir_kernel void @noundef_condition(
; CHECK-NOT:     freeze
; CHECK:         br i1 %c,
; CHECK:         call void @write_output(ptr %left, ptr addrspace(1) %out)
; CHECK:         call void @write_output(ptr %right, ptr addrspace(1) %out)
; CHECK:         ret void

; CHECK-LABEL: define spir_kernel void @poison_condition(
; CHECK:         [[FR:%.*]] = freeze i1 poison
; CHECK:         br i1 [[FR]],
; CHECK:         call void @write_output(ptr %left, ptr addrspace(1) %out)
; CHECK:         call void @write_output(ptr %right, ptr addrspace(1) %out)
; CHECK:         ret void

define spir_kernel void @maybe_poison_condition(i1 %c, ptr addrspace(1) %out) {
  %left = alloca [128 x float], align 4
  %right = alloca [128 x float], align 4
  %p = select i1 %c, ptr %left, ptr %right
  call void @write_output(ptr %p, ptr addrspace(1) %out)
  ret void
}

define spir_kernel void @noundef_condition(i1 noundef %c, ptr addrspace(1) %out) {
  %left = alloca [128 x float], align 4
  %right = alloca [128 x float], align 4
  %p = select i1 %c, ptr %left, ptr %right
  call void @write_output(ptr %p, ptr addrspace(1) %out)
  ret void
}

define spir_kernel void @poison_condition(ptr addrspace(1) %out) {
  %left = alloca [128 x float], align 4
  %right = alloca [128 x float], align 4
  %p = select i1 poison, ptr %left, ptr %right
  call void @write_output(ptr %p, ptr addrspace(1) %out)
  ret void
}

define internal void @write_output(ptr %unused, ptr addrspace(1) %out) {
  store i32 1, ptr addrspace(1) %out, align 4
  ret void
}

!igc.functions = !{!0, !1, !2, !3}
!0 = !{ptr @maybe_poison_condition, !4}
!1 = !{ptr @noundef_condition, !4}
!2 = !{ptr @poison_condition, !4}
!3 = !{ptr @write_output, !6}
!4 = !{!5}
!5 = !{!"function_type", i32 0}
!6 = !{!7}
!7 = !{!"function_type", i32 1}
