;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; RUN: igc_opt --opaque-pointers %s -S -o - -igc-promote-constant-structs | FileCheck %s

; A store after a load in a loop block reaches the load through the back edge.

%complex_128bit = type { double, double }
%struct.cplx = type { float, float }

; Accumulator: load, update, store back (OpenMP reduction private at -O0).
define spir_kernel void @self_loop(ptr addrspace(1) %out, i32 %n) {
entry:
  %red = alloca %complex_128bit, align 8
  %re = getelementptr inbounds %complex_128bit, ptr %red, i32 0, i32 0
  %im = getelementptr inbounds %complex_128bit, ptr %red, i32 0, i32 1
  store double 0.000000e+00, ptr %re, align 8
  store double 0.000000e+00, ptr %im, align 8
  br label %loop

loop:
  %i = phi i32 [ 0, %entry ], [ %i.next, %loop ]
  %re.val = load double, ptr %re, align 8
  %im.val = load double, ptr %im, align 8
  %add = fadd double %re.val, 1.000000e+00
  store double %add, ptr %re, align 8
  %i.next = add nuw nsw i32 %i, 1
  %cmp = icmp slt i32 %i.next, %n
  br i1 %cmp, label %loop, label %exit

exit:
  %re.final = load double, ptr %re, align 8
  store double %re.final, ptr addrspace(1) %out, align 8
  %out.im = getelementptr inbounds double, ptr addrspace(1) %out, i64 1
  store double %im.val, ptr addrspace(1) %out.im, align 8
  ret void
}

; No cycle: the later store can't reach the load, which is promoted.
define spir_kernel void @no_loop(ptr addrspace(1) %out) {
entry:
  %c = alloca %struct.cplx, align 4
  %re = getelementptr inbounds %struct.cplx, ptr %c, i32 0, i32 0
  store float 2.000000e+00, ptr %re, align 4
  br label %bb

bb:
  %val = load float, ptr %re, align 4
  store float 3.000000e+00, ptr %re, align 4
  store float %val, ptr addrspace(1) %out, align 4
  ret void
}

; A store before the load hides the one after it; the load is promoted.
define spir_kernel void @store_before_load_in_loop(ptr addrspace(1) %out, i32 %n) {
entry:
  %c = alloca %struct.cplx, align 4
  %re = getelementptr inbounds %struct.cplx, ptr %c, i32 0, i32 0
  br label %loop

loop:
  %i = phi i32 [ 0, %entry ], [ %i.next, %loop ]
  %acc = phi float [ 0.000000e+00, %entry ], [ %sum, %loop ]
  store float 5.000000e+00, ptr %re, align 4
  %val = load float, ptr %re, align 4
  %sum = fadd float %acc, %val
  store float %sum, ptr %re, align 4
  %i.next = add nuw nsw i32 %i, 1
  %cmp = icmp slt i32 %i.next, %n
  br i1 %cmp, label %loop, label %exit

exit:
  store float %sum, ptr addrspace(1) %out, align 4
  ret void
}

; Loads only, no write in the loop: both are promoted.
define spir_kernel void @loads_only_in_loop(ptr addrspace(1) %out, i32 %n) {
entry:
  %c = alloca %struct.cplx, align 4
  %re = getelementptr inbounds %struct.cplx, ptr %c, i32 0, i32 0
  store float 2.000000e+00, ptr %re, align 4
  br label %loop

loop:
  %i = phi i32 [ 0, %entry ], [ %i.next, %loop ]
  %acc = phi float [ 0.000000e+00, %entry ], [ %sum2, %loop ]
  %a = load float, ptr %re, align 4
  %sum1 = fadd float %acc, %a
  %b = load float, ptr %re, align 4
  %sum2 = fadd float %sum1, %b
  %i.next = add nuw nsw i32 %i, 1
  %cmp = icmp slt i32 %i.next, %n
  br i1 %cmp, label %loop, label %exit

exit:
  store float %sum2, ptr addrspace(1) %out, align 4
  ret void
}

; The later load must not hide the store between the loads.
define spir_kernel void @store_between_loads_in_loop(ptr addrspace(1) %out, i32 %n) {
entry:
  %c = alloca %struct.cplx, align 4
  %re = getelementptr inbounds %struct.cplx, ptr %c, i32 0, i32 0
  store float 0.000000e+00, ptr %re, align 4
  br label %loop

loop:
  %i = phi i32 [ 0, %entry ], [ %i.next, %loop ]
  %a = load float, ptr %re, align 4
  %inc = fadd float %a, 1.000000e+00
  store float %inc, ptr %re, align 4
  %b = load float, ptr %re, align 4
  %i.next = add nuw nsw i32 %i, 1
  %cmp = icmp slt i32 %i.next, %n
  br i1 %cmp, label %loop, label %exit

exit:
  store float %b, ptr addrspace(1) %out, align 4
  ret void
}

; CHECK-LABEL: define spir_kernel void @self_loop
; CHECK:       loop:
; CHECK:         %re.val = load double, ptr %re, align 8
; CHECK-NOT:     load double, ptr %im
; CHECK:         %add = fadd double %re.val, 1.000000e+00
; CHECK:         store double %add, ptr %re, align 8
; CHECK:       exit:
; CHECK:         %re.final = load double, ptr %re, align 8
; CHECK:         store double %re.final, ptr addrspace(1) %out, align 8
; CHECK:         store double 0.000000e+00, ptr addrspace(1) %out.im, align 8

; CHECK-LABEL: define spir_kernel void @no_loop
; CHECK:       bb:
; CHECK-NOT:     load float
; CHECK:         store float 3.000000e+00, ptr %re, align 4
; CHECK:         store float 2.000000e+00, ptr addrspace(1) %out, align 4

; CHECK-LABEL: define spir_kernel void @store_before_load_in_loop
; CHECK:       loop:
; CHECK:         store float 5.000000e+00, ptr %re, align 4
; CHECK-NOT:     load float
; CHECK:         %sum = fadd float %acc, 5.000000e+00
; CHECK:         store float %sum, ptr %re, align 4

; CHECK-LABEL: define spir_kernel void @loads_only_in_loop
; CHECK:       loop:
; CHECK-NOT:     load float
; CHECK:         %sum1 = fadd float %acc, 2.000000e+00
; CHECK:         %sum2 = fadd float %sum1, 2.000000e+00

; CHECK-LABEL: define spir_kernel void @store_between_loads_in_loop
; CHECK:       loop:
; CHECK:         %a = load float, ptr %re, align 4
; CHECK:         %inc = fadd float %a, 1.000000e+00
; CHECK:         store float %inc, ptr %re, align 4
; CHECK:         %b = load float, ptr %re, align 4
