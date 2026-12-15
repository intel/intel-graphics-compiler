;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
; REQUIRES: regkeys, llvm-16-plus
;
; Check that a PHI merging a pointer into a promoted argument with a local fallback alloca is converted and split when
; the compare against the fallback alloca is the first non-PHI instruction of the merge block.
;
; RUN: igc_opt --opaque-pointers --ocl --platformpvc --igc-split-selects-of-alloca-pointers \
; RUN:   --regkey EnableSelectOfAllocaPtrSplit=1 --regkey DisablePredicatedLoadForAllocaPtrSelectSplit=1 \
; RUN:   --regkey EnableSOAAcrossCalls=1 -verify -S %s | FileCheck %s

; CHECK-LABEL: define internal void @setup_eq(
; CHECK:       merge:
; CHECK-DAG:     [[IDX:%.*]] = phi i64 [ 0, %use.fallback ], [ %idx, %alloc ]
; CHECK-DAG:     [[FLAG:%.*]] = phi i1 [ true, %use.fallback ], [ false, %alloc ]
; CHECK:         [[SLOT:%.*]] = getelementptr inbounds [4 x float], ptr %sd, i64 [[IDX]]
; CHECK:         br i1 [[FLAG]]
; CHECK:         store float 1.000000e+00, ptr %fallback, align 4
; CHECK:         store float 1.000000e+00, ptr [[SLOT]], align 4
; CHECK:         [[LD_FB:%.*]] = load float, ptr %fallback, align 4
; CHECK:         [[LD_SLOT:%.*]] = load float, ptr [[SLOT]], align 4
; CHECK:         [[V:%.*]] = select i1 [[FLAG]], float [[LD_FB]], float [[LD_SLOT]]
; CHECK:         select i1 [[FLAG]], float 0.000000e+00, float [[V]]
; CHECK-NOT:     phi ptr
; CHECK-NOT:     icmp {{eq|ne}} ptr
; CHECK:         ret void

; CHECK-LABEL: define internal void @setup_ne(
; CHECK:       merge:
; CHECK-DAG:     [[IDX:%.*]] = phi i64 [ 0, %use.fallback ], [ %idx, %alloc ]
; CHECK-DAG:     [[FLAG:%.*]] = phi i1 [ true, %use.fallback ], [ false, %alloc ]
; CHECK-DAG:     [[SLOT:%.*]] = getelementptr inbounds [4 x float], ptr %sd, i64 [[IDX]]
; CHECK-DAG:     [[NOTFLAG:%.*]] = xor i1 [[FLAG]], true
; CHECK:         br i1 [[FLAG]]
; CHECK:         store float 1.000000e+00, ptr %fallback, align 4
; CHECK:         store float 1.000000e+00, ptr [[SLOT]], align 4
; CHECK:         zext i1 [[NOTFLAG]] to i32
; CHECK-NOT:     phi ptr
; CHECK-NOT:     icmp {{eq|ne}} ptr
; CHECK:         ret void

define spir_kernel void @kernel(ptr addrspace(1) %out, i32 %n, i1 %c) {
  %sd = alloca [128 x float], align 4
  call void @setup_eq(ptr %sd, i1 %c, i32 %n, ptr addrspace(1) %out)
  call void @setup_ne(ptr %sd, i1 %c, i32 %n, ptr addrspace(1) %out)
  ret void
}

define internal void @setup_eq(ptr %sd, i1 %c, i32 %n, ptr addrspace(1) %out) {
entry:
  %fallback = alloca [4 x float], align 4
  br i1 %c, label %use.fallback, label %alloc

alloc:
  %idx = zext i32 %n to i64
  %slot = getelementptr inbounds [4 x float], ptr %sd, i64 %idx
  br label %merge

use.fallback:
  br label %merge

merge:
  %p = phi ptr [ %slot, %alloc ], [ %fallback, %use.fallback ]
  %is.fallback = icmp eq ptr %p, %fallback
  store float 1.000000e+00, ptr %p, align 4
  %v = load float, ptr %p, align 4
  %res = select i1 %is.fallback, float 0.000000e+00, float %v
  store float %res, ptr addrspace(1) %out, align 4
  ret void
}

define internal void @setup_ne(ptr %sd, i1 %c, i32 %n, ptr addrspace(1) %out) {
entry:
  %fallback = alloca [4 x float], align 4
  br i1 %c, label %use.fallback, label %alloc

alloc:
  %idx = zext i32 %n to i64
  %slot = getelementptr inbounds [4 x float], ptr %sd, i64 %idx
  br label %merge

use.fallback:
  br label %merge

merge:
  %p = phi ptr [ %slot, %alloc ], [ %fallback, %use.fallback ]
  %not.fallback = icmp ne ptr %fallback, %p
  store float 1.000000e+00, ptr %p, align 4
  %flag = zext i1 %not.fallback to i32
  store i32 %flag, ptr addrspace(1) %out, align 4
  ret void
}

!IGCMetadata = !{!8}
!igc.functions = !{!0, !2, !4}
!0 = !{ptr @kernel, !1}
!1 = !{!11}
!2 = !{ptr @setup_eq, !3}
!3 = !{!12}
!4 = !{ptr @setup_ne, !3}
!11 = !{!"function_type", i32 0}
!12 = !{!"function_type", i32 1}
!8 = !{!"ModuleMD", !9}
!9 = !{!"compOpt", !10}
!10 = !{!"UseScratchSpacePrivateMemory", i1 false}
