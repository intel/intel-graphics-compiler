;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
; REQUIRES: regkeys, llvm-16-plus
;
; Check cases where the compares of a PHI merging a pointer into another object with a local fallback alloca are folded into
; the edge flag. The other pointer may point one past the end of its object, which is equal to the fallback alloca when
; the two are adjacent, so the compares are only folded when the PHI is dereferenced on every entry into its block.
;
; RUN: igc_opt --opaque-pointers --ocl --platformpvc --igc-split-selects-of-alloca-pointers \
; RUN:   --regkey EnableSelectOfAllocaPtrSplit=1 --regkey DisablePredicatedLoadForAllocaPtrSelectSplit=1 \
; RUN:   --regkey EnableSOAAcrossCalls=1 -verify -S %s | FileCheck %s

; CHECK-LABEL: define spir_kernel void @local_dereferenced(
; CHECK:       merge:
; CHECK:         [[FLAG:%.*]] = phi i1 [ true, %local ], [ false, %slot ]
; CHECK-NOT:     phi ptr
; CHECK-NOT:     icmp eq ptr
; CHECK:         store i1 [[FLAG]], ptr addrspace(1) %out, align 1
; CHECK:         ret void

; CHECK-LABEL: define spir_kernel void @deref_after_call(
; CHECK:       merge:
; CHECK-NEXT:    %p = phi ptr [ %s, %slot ], [ %fallback, %local ]
; CHECK:         %eq = icmp eq ptr %p, %fallback
; CHECK-NOT:     isfallback
; CHECK:         ret void

; CHECK-LABEL: define spir_kernel void @zero_byte_load(
; CHECK:       merge:
; CHECK-NEXT:    %p = phi ptr [ %s, %slot ], [ %fallback, %local ]
; CHECK:         %eq = icmp eq ptr %p, %fallback
; CHECK-NOT:     isfallback
; CHECK:         ret void

; CHECK-LABEL: define spir_kernel void @zero_sized_fallback(
; CHECK:       merge:
; CHECK-NEXT:    %p = phi ptr [ %s, %slot ], [ %fallback, %local ]
; CHECK:         %eq = icmp eq ptr %p, %fallback
; CHECK-NOT:     isfallback
; CHECK:         ret void

; CHECK-LABEL: define internal void @setup_not_dereferenced(
; CHECK:       merge:
; CHECK-NEXT:    %p = phi ptr [ %s, %slot ], [ %fallback, %local ]
; CHECK-NEXT:    %eq = icmp eq ptr %p, %fallback
; CHECK-NOT:     isfallback
; CHECK:         ret void

define spir_kernel void @local_dereferenced(i1 %c, i64 %i, ptr addrspace(1) %out) {
entry:
  %array = alloca [128 x float], align 4
  %fallback = alloca [4 x float], align 4
  br i1 %c, label %slot, label %local

slot:
  %s = getelementptr inbounds [4 x float], ptr %array, i64 %i
  br label %merge

local:
  br label %merge

merge:
  %p = phi ptr [ %s, %slot ], [ %fallback, %local ]
  store float 1.000000e+00, ptr %p, align 4
  %eq = icmp eq ptr %p, %fallback
  store i1 %eq, ptr addrspace(1) %out, align 1
  ret void
}

define spir_kernel void @deref_after_call(i1 %c, i64 %i, ptr addrspace(1) %out) {
entry:
  %array = alloca [128 x float], align 4
  %fallback = alloca [4 x float], align 4
  br i1 %c, label %slot, label %local

slot:
  %s = getelementptr inbounds [4 x float], ptr %array, i64 %i
  br label %merge

local:
  br label %merge

merge:
  %p = phi ptr [ %s, %slot ], [ %fallback, %local ]
  call void @may_not_return()
  store float 1.000000e+00, ptr %p, align 4
  %eq = icmp eq ptr %p, %fallback
  store i1 %eq, ptr addrspace(1) %out, align 1
  ret void
}

define spir_kernel void @zero_byte_load(i1 %c, i64 %i, ptr addrspace(1) %out) {
entry:
  %array = alloca [128 x float], align 4
  %fallback = alloca [4 x float], align 4
  br i1 %c, label %slot, label %local

slot:
  %s = getelementptr inbounds [4 x float], ptr %array, i64 %i
  br label %merge

local:
  br label %merge

merge:
  %p = phi ptr [ %s, %slot ], [ %fallback, %local ]
  ; Accesses no bytes, so %p may still be one past the end.
  %empty = load {}, ptr %p, align 1
  %eq = icmp eq ptr %p, %fallback
  store i1 %eq, ptr addrspace(1) %out, align 1
  ret void
}

define spir_kernel void @zero_sized_fallback(i1 %c, i64 %i, ptr addrspace(1) %out) {
entry:
  %array = alloca [128 x float], align 4
  ; May have the same address as a pointer inside %array.
  %fallback = alloca [0 x float], align 4
  br i1 %c, label %slot, label %local

slot:
  %s = getelementptr inbounds [4 x float], ptr %array, i64 %i
  br label %merge

local:
  br label %merge

merge:
  %p = phi ptr [ %s, %slot ], [ %fallback, %local ]
  store float 1.000000e+00, ptr %p, align 4
  %eq = icmp eq ptr %p, %fallback
  store i1 %eq, ptr addrspace(1) %out, align 1
  ret void
}

define spir_kernel void @kernel(ptr addrspace(1) %out, i1 %c, i64 %i) {
  %sd = alloca [128 x float], align 4
  call void @setup_not_dereferenced(ptr %sd, i1 %c, i64 %i, ptr addrspace(1) %out)
  ret void
}

define internal void @setup_not_dereferenced(ptr %sd, i1 %c, i64 %i, ptr addrspace(1) %out) {
entry:
  %fallback = alloca [4 x float], align 4
  br i1 %c, label %slot, label %local

slot:
  %s = getelementptr inbounds [4 x float], ptr %sd, i64 %i
  br label %merge

local:
  br label %merge

merge:
  %p = phi ptr [ %s, %slot ], [ %fallback, %local ]
  %eq = icmp eq ptr %p, %fallback
  br i1 %eq, label %done, label %use

use:
  store float 1.000000e+00, ptr %p, align 4
  br label %done

done:
  store i1 %eq, ptr addrspace(1) %out, align 1
  ret void
}

declare void @may_not_return()

!igc.functions = !{!0, !1, !2, !3, !8, !9}
!0 = !{ptr @local_dereferenced, !4}
!1 = !{ptr @deref_after_call, !4}
!2 = !{ptr @kernel, !4}
!3 = !{ptr @setup_not_dereferenced, !6}
!4 = !{!5}
!5 = !{!"function_type", i32 0}
!6 = !{!7}
!7 = !{!"function_type", i32 1}
!8 = !{ptr @zero_byte_load, !4}
!9 = !{ptr @zero_sized_fallback, !4}
