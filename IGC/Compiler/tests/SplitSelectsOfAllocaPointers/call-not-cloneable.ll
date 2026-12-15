;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
; REQUIRES: regkeys, llvm-16-plus
;
; Check that a SELECT of alloca pointers is not split when it reaches a call that cannot be cloned.
; A call whose callee may run a convergent operation (a barrier or a ballot, also through nested calls),
; a noduplicate call, or a call that also takes the pointer in an operand bundle is skipped.
; Other calls are split, even when marked convergent. A call taking pointers from several selects is not split either,
; as each select would clone it again (2^n copies for n selects), but one taking other plain pointers is.
;
; RUN: igc_opt --opaque-pointers --ocl --platformpvc --igc-split-selects-of-alloca-pointers \
; RUN:   --regkey EnableSelectOfAllocaPtrSplit=1 --regkey DisablePredicatedLoadForAllocaPtrSelectSplit=1 \
; RUN:   -verify -S %s | FileCheck %s

; CHECK-LABEL: define spir_kernel void @kernel(
; CHECK:         %p0 = select i1 %c, ptr %a0, ptr %b0
; CHECK:         %r0 = call float @helper_convergent(ptr addrspace(4) %g0)
; CHECK-NOT:     call float @helper_convergent(
; CHECK:         %p1 = select i1 %c, ptr %a1, ptr %b1
; CHECK:         %r1 = call float @helper_noduplicate(ptr addrspace(4) %g1)
; CHECK-NOT:     call float @helper_noduplicate(
; CHECK:         %p2 = select i1 %c, ptr %a2, ptr %b2
; CHECK:         %r2 = call float @helper(ptr addrspace(4) %g2) [ "igc.test"(ptr addrspace(4) %g2) ]
; CHECK-NOT:     select i1 %c, ptr
; CHECK:         [[G3A:%.*]] = addrspacecast ptr %a3 to ptr addrspace(4)
; CHECK:         call float @helper(ptr addrspace(4) [[G3A]])
; CHECK:         [[G3B:%.*]] = addrspacecast ptr %b3 to ptr addrspace(4)
; CHECK:         call float @helper(ptr addrspace(4) [[G3B]])
; CHECK:         ret void

; CHECK-LABEL: define spir_kernel void @kernel_transitive(
; CHECK-NOT:     select i1 %c, ptr
; CHECK:         [[G4A:%.*]] = addrspacecast ptr %a4 to ptr addrspace(4)
; CHECK:         call float @helper(ptr addrspace(4) [[G4A]]) #{{[0-9]+}}
; CHECK:         [[G4B:%.*]] = addrspacecast ptr %b4 to ptr addrspace(4)
; CHECK:         call float @helper(ptr addrspace(4) [[G4B]]) #{{[0-9]+}}
; CHECK:         %p5 = select i1 %c, ptr %a5, ptr %b5
; CHECK:         %r5 = call float @helper_calls_ballot(ptr addrspace(4) %g5)
; CHECK-NOT:     call float @helper_calls_ballot(
; CHECK:         ret void

; CHECK-LABEL: define spir_kernel void @kernel_nested_convergent(
; CHECK-NOT:     select i1 %c, ptr
; CHECK:         [[G6A:%.*]] = addrspacecast ptr %a6 to ptr addrspace(4)
; CHECK:         call float @outer_convergent(ptr addrspace(4) [[G6A]]) #{{[0-9]+}}
; CHECK:         [[G6B:%.*]] = addrspacecast ptr %b6 to ptr addrspace(4)
; CHECK:         call float @outer_convergent(ptr addrspace(4) [[G6B]]) #{{[0-9]+}}
; CHECK:         %p7 = select i1 %c, ptr %a7, ptr %b7
; CHECK:         %r7 = call float @outer_convergent_ballot(ptr addrspace(4) %g7)
; CHECK-NOT:     call float @outer_convergent_ballot(
; CHECK:         ret void

; CHECK-LABEL: define spir_kernel void @independent_selects(
; CHECK:         %p = select i1 %first, ptr %left, ptr %right
; CHECK:         %q = select i1 %second, ptr %left, ptr %right
; CHECK:         %r = select i1 %third, ptr %left, ptr %right
; CHECK:         call void @consume(ptr %p, ptr %q, ptr %r)
; CHECK-NOT:     call void @consume(
; CHECK:         ret void

; CHECK-LABEL: define spir_kernel void @chained_selects(
; CHECK:         %p = select i1 %first, ptr %left, ptr %right
; CHECK:         %q = select i1 %second, ptr %p, ptr %right
; CHECK:         %r = select i1 %third, ptr %q, ptr %left
; CHECK:         call void @consume(ptr %p, ptr %q, ptr %r)
; CHECK-NOT:     call void @consume(
; CHECK:         ret void

; CHECK-LABEL: define spir_kernel void @one_select_and_plain_pointers(
; CHECK-NOT:     select i1 %first, ptr
; CHECK:         br i1 %first,
; CHECK:         call void @consume(ptr %left, ptr %left, ptr %right)
; CHECK:         call void @consume(ptr %right, ptr %left, ptr %right)
; CHECK-NOT:     call void @consume(
; CHECK:         ret void

; CHECK-LABEL: define spir_kernel void @kernel_weak(
; CHECK:         %p8 = select i1 %c, ptr %a8, ptr %b8
; CHECK:         %r8 = call float @helper_weak(ptr addrspace(4) %g8)
; CHECK-NOT:     call float @helper_weak(
; CHECK:         %p9 = select i1 %c, ptr %a9, ptr %b9
; CHECK:         %r9 = call float @helper_calls_weak(ptr addrspace(4) %g9)
; CHECK-NOT:     call float @helper_calls_weak(
; CHECK:         ret void

define spir_kernel void @kernel(ptr addrspace(1) %d, i1 %c) {
  %a0 = alloca [16 x float], align 4
  %b0 = alloca [64 x float], align 4
  %a1 = alloca [16 x float], align 4
  %b1 = alloca [64 x float], align 4
  %a2 = alloca [16 x float], align 4
  %b2 = alloca [64 x float], align 4
  %a3 = alloca [16 x float], align 4
  %b3 = alloca [64 x float], align 4
  %p0 = select i1 %c, ptr %a0, ptr %b0
  %g0 = addrspacecast ptr %p0 to ptr addrspace(4)
  %r0 = call float @helper_convergent(ptr addrspace(4) %g0) #0
  %p1 = select i1 %c, ptr %a1, ptr %b1
  %g1 = addrspacecast ptr %p1 to ptr addrspace(4)
  %r1 = call float @helper_noduplicate(ptr addrspace(4) %g1) #1
  %p2 = select i1 %c, ptr %a2, ptr %b2
  %g2 = addrspacecast ptr %p2 to ptr addrspace(4)
  %r2 = call float @helper(ptr addrspace(4) %g2) [ "igc.test"(ptr addrspace(4) %g2) ]
  %p3 = select i1 %c, ptr %a3, ptr %b3
  %g3 = addrspacecast ptr %p3 to ptr addrspace(4)
  %r3 = call float @helper(ptr addrspace(4) %g3)
  %s0 = fadd float %r0, %r1
  %s1 = fadd float %s0, %r2
  %s2 = fadd float %s1, %r3
  store float %s2, ptr addrspace(1) %d, align 4
  ret void
}

define spir_kernel void @kernel_transitive(ptr addrspace(1) %d, i1 %c) {
  %a4 = alloca [16 x float], align 4
  %b4 = alloca [64 x float], align 4
  %a5 = alloca [16 x float], align 4
  %b5 = alloca [64 x float], align 4
  %p4 = select i1 %c, ptr %a4, ptr %b4
  %g4 = addrspacecast ptr %p4 to ptr addrspace(4)
  %r4 = call float @helper(ptr addrspace(4) %g4) #0
  %p5 = select i1 %c, ptr %a5, ptr %b5
  %g5 = addrspacecast ptr %p5 to ptr addrspace(4)
  %r5 = call float @helper_calls_ballot(ptr addrspace(4) %g5)
  %s = fadd float %r4, %r5
  store float %s, ptr addrspace(1) %d, align 4
  ret void
}

define spir_kernel void @kernel_nested_convergent(ptr addrspace(1) %d, i1 %c) {
  %a6 = alloca [16 x float], align 4
  %b6 = alloca [64 x float], align 4
  %a7 = alloca [16 x float], align 4
  %b7 = alloca [64 x float], align 4
  %p6 = select i1 %c, ptr %a6, ptr %b6
  %g6 = addrspacecast ptr %p6 to ptr addrspace(4)
  %r6 = call float @outer_convergent(ptr addrspace(4) %g6) #0
  %p7 = select i1 %c, ptr %a7, ptr %b7
  %g7 = addrspacecast ptr %p7 to ptr addrspace(4)
  %r7 = call float @outer_convergent_ballot(ptr addrspace(4) %g7) #0
  %s = fadd float %r6, %r7
  store float %s, ptr addrspace(1) %d, align 4
  ret void
}

define spir_kernel void @independent_selects(i1 noundef %first, i1 noundef %second, i1 noundef %third) {
  %left = alloca [128 x float], align 4
  %right = alloca [128 x float], align 4
  %p = select i1 %first, ptr %left, ptr %right
  %q = select i1 %second, ptr %left, ptr %right
  %r = select i1 %third, ptr %left, ptr %right
  call void @consume(ptr %p, ptr %q, ptr %r)
  ret void
}

define spir_kernel void @chained_selects(i1 noundef %first, i1 noundef %second, i1 noundef %third) {
  %left = alloca [128 x float], align 4
  %right = alloca [128 x float], align 4
  %p = select i1 %first, ptr %left, ptr %right
  %q = select i1 %second, ptr %p, ptr %right
  %r = select i1 %third, ptr %q, ptr %left
  call void @consume(ptr %p, ptr %q, ptr %r)
  ret void
}

define spir_kernel void @one_select_and_plain_pointers(i1 noundef %first) {
  %left = alloca [128 x float], align 4
  %right = alloca [128 x float], align 4
  %p = select i1 %first, ptr %left, ptr %right
  call void @consume(ptr %p, ptr %left, ptr %right)
  ret void
}

declare void @consume(ptr, ptr, ptr)

define spir_kernel void @kernel_weak(ptr addrspace(1) %d, i1 %c) {
  %a8 = alloca [16 x float], align 4
  %b8 = alloca [64 x float], align 4
  %a9 = alloca [16 x float], align 4
  %b9 = alloca [64 x float], align 4
  %p8 = select i1 %c, ptr %a8, ptr %b8
  %g8 = addrspacecast ptr %p8 to ptr addrspace(4)
  %r8 = call float @helper_weak(ptr addrspace(4) %g8) #0
  %p9 = select i1 %c, ptr %a9, ptr %b9
  %g9 = addrspacecast ptr %p9 to ptr addrspace(4)
  %r9 = call float @helper_calls_weak(ptr addrspace(4) %g9) #0
  %s = fadd float %r8, %r9
  store float %s, ptr addrspace(1) %d, align 4
  ret void
}

; A strong definition may replace this body with one running a convergent operation.
define weak float @helper_weak(ptr addrspace(4) %p) #0 {
  %v = load float, ptr addrspace(4) %p, align 4
  ret float %v
}

define internal float @helper_calls_weak(ptr addrspace(4) %p) #0 {
  %v = call float @helper_weak(ptr addrspace(4) %p) #0
  ret float %v
}

define internal float @outer_convergent(ptr addrspace(4) %p) #0 {
  %v = call float @inner_convergent(ptr addrspace(4) %p) #0
  ret float %v
}

define internal float @inner_convergent(ptr addrspace(4) %p) #0 {
  %v = load float, ptr addrspace(4) %p, align 4
  ret float %v
}

define internal float @outer_convergent_ballot(ptr addrspace(4) %p) #0 {
  %v = call float @inner_convergent_ballot(ptr addrspace(4) %p) #0
  ret float %v
}

define internal float @inner_convergent_ballot(ptr addrspace(4) %p) #0 {
  %v = load float, ptr addrspace(4) %p, align 4
  %b = call i32 @llvm.genx.GenISA.WaveBallot(i1 true, i32 0) #0
  %bf = uitofp i32 %b to float
  %r = fadd float %v, %bf
  ret float %r
}

define internal float @helper_calls_ballot(ptr addrspace(4) %p) {
  %v = call float @helper_ballot(ptr addrspace(4) %p)
  ret float %v
}

define internal float @helper_ballot(ptr addrspace(4) %p) {
  %v = load float, ptr addrspace(4) %p, align 4
  %b = call i32 @llvm.genx.GenISA.WaveBallot(i1 true, i32 0)
  %bf = uitofp i32 %b to float
  %r = fadd float %v, %bf
  ret float %r
}

declare i32 @llvm.genx.GenISA.WaveBallot(i1, i32) #0

define internal float @helper_convergent(ptr addrspace(4) %p) #0 {
  %v = load float, ptr addrspace(4) %p, align 4
  call spir_func void @_Z7barrierj(i32 1) #0
  ret float %v
}

define internal float @helper_noduplicate(ptr addrspace(4) %p) #1 {
  %v = load float, ptr addrspace(4) %p, align 4
  ret float %v
}

define internal float @helper(ptr addrspace(4) %p) {
  %v = load float, ptr addrspace(4) %p, align 4
  ret float %v
}

declare spir_func void @_Z7barrierj(i32) #0

attributes #0 = { convergent }
attributes #1 = { noduplicate }

!IGCMetadata = !{!8}
!igc.functions = !{!0, !2, !4, !5, !6, !7, !13, !14, !15, !16, !17, !18, !19, !20, !21, !22, !23, !24}
!0 = !{ptr @kernel, !1}
!1 = !{!11}
!2 = !{ptr @helper_convergent, !3}
!3 = !{!12}
!4 = !{ptr @helper_noduplicate, !3}
!5 = !{ptr @helper, !3}
!6 = !{ptr @kernel_transitive, !1}
!7 = !{ptr @helper_calls_ballot, !3}
!13 = !{ptr @helper_ballot, !3}
!14 = !{ptr @kernel_nested_convergent, !1}
!15 = !{ptr @outer_convergent, !3}
!16 = !{ptr @inner_convergent, !3}
!17 = !{ptr @outer_convergent_ballot, !3}
!18 = !{ptr @inner_convergent_ballot, !3}
!19 = !{ptr @independent_selects, !1}
!20 = !{ptr @chained_selects, !1}
!21 = !{ptr @one_select_and_plain_pointers, !1}
!22 = !{ptr @kernel_weak, !1}
!23 = !{ptr @helper_weak, !3}
!24 = !{ptr @helper_calls_weak, !3}
!11 = !{!"function_type", i32 0}
!12 = !{!"function_type", i32 1}
!8 = !{!"ModuleMD", !9}
!9 = !{!"compOpt", !10}
!10 = !{!"UseScratchSpacePrivateMemory", i1 false}
