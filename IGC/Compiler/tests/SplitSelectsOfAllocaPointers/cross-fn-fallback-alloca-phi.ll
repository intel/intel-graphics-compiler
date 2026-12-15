;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
; REQUIRES: regkeys, llvm-16-plus
;
; Check that a PHI merging a pointer into a promoted argument with a local fallback alloca is turned into a select on
; the incoming edge and split: loads, stores and calls through it go to each pointer, and the compare against the
; fallback alloca becomes the edge flag. A PHI with other users is kept.
;
; RUN: igc_opt --opaque-pointers --ocl --platformpvc --igc-split-selects-of-alloca-pointers \
; RUN:   --regkey EnableSelectOfAllocaPtrSplit=1 --regkey DisablePredicatedLoadForAllocaPtrSelectSplit=1 \
; RUN:   --regkey EnableSOAAcrossCalls=1 -S %s | FileCheck %s
; RUN: igc_opt --opaque-pointers --ocl --platformPtl --igc-split-selects-of-alloca-pointers \
; RUN:   --regkey EnableSelectOfAllocaPtrSplit=1 --regkey DisablePredicatedLoadForAllocaPtrSelectSplit=0 \
; RUN:   --regkey EnableSOAAcrossCalls=1 -S %s | FileCheck %s --check-prefix=PRED

; CHECK-LABEL: define internal void @setup(
; CHECK:       merge:
; CHECK-DAG:     [[IDX:%.*]] = phi i64 [ 0, %use.fallback ], [ %idx, %alloc ]
; CHECK-DAG:     [[FLAG:%.*]] = phi i1 [ true, %use.fallback ], [ false, %alloc ]
; CHECK:         [[CLOSURES:%.*]] = getelementptr inbounds i8, ptr %sd, i64 64
; CHECK:         [[SLOT:%.*]] = getelementptr inbounds [4 x float], ptr [[CLOSURES]], i64 [[IDX]]
; CHECK:         br i1 [[FLAG]], label %[[ST_FB:.*]], label %[[ST_SLOT:.*]]
; CHECK:       [[ST_FB]]:
; CHECK:         [[F1_FB:%.*]] = getelementptr inbounds i8, ptr %fallback, i64 4
; CHECK:         store float 1.000000e+00, ptr [[F1_FB]], align 4
; CHECK:       [[ST_SLOT]]:
; CHECK:         [[F1_SLOT:%.*]] = getelementptr inbounds i8, ptr [[SLOT]], i64 4
; CHECK:         store float 1.000000e+00, ptr [[F1_SLOT]], align 4
; CHECK:         [[LD_FB:%.*]] = load float, ptr {{%.*}}, align 4
; CHECK:         [[LD_SLOT:%.*]] = load float, ptr {{%.*}}, align 4
; CHECK:         [[V:%.*]] = select i1 [[FLAG]], float [[LD_FB]], float [[LD_SLOT]]
; CHECK:         br i1 [[FLAG]], label %[[CALL_FB:.*]], label %[[CALL_SLOT:.*]]
; CHECK:       [[CALL_FB]]:
; CHECK:         [[GP_FB:%.*]] = addrspacecast ptr %fallback to ptr addrspace(4)
; CHECK:         [[R_FB:%.*]] = call float @helper(ptr addrspace(4) [[GP_FB]])
; CHECK:       [[CALL_SLOT]]:
; CHECK:         [[GP_SLOT:%.*]] = addrspacecast ptr [[SLOT]] to ptr addrspace(4)
; CHECK:         [[R_SLOT:%.*]] = call float @helper(ptr addrspace(4) [[GP_SLOT]])
; CHECK:         [[R:%.*]] = phi float [ [[R_FB]], %[[CALL_FB]] ], [ [[R_SLOT]], %[[CALL_SLOT]] ]
; CHECK:         %sum = fadd float [[V]], [[R]]
; CHECK:         %res = select i1 [[FLAG]], float 0.000000e+00, float %sum
; CHECK-NOT:     phi ptr
; CHECK-NOT:     icmp eq ptr
; CHECK:         ret void

; PRED-LABEL: define internal void @setup(
; PRED:         [[FLAG:%.*]] = phi i1 [ true, %use.fallback ], [ false, %alloc ]
; PRED:         [[NOTFLAG:%.*]] = xor i1 [[FLAG]], true
; PRED:         [[LD_FB:%.*]] = call float @llvm.genx.GenISA.PredicatedLoad.f32.p0.f32(ptr {{%.*}}, i64 4, i1 [[FLAG]], float poison)
; PRED:         [[LD_SLOT:%.*]] = call float @llvm.genx.GenISA.PredicatedLoad.f32.p0.f32(ptr {{%.*}}, i64 4, i1 [[NOTFLAG]], float poison)
; PRED:         select i1 [[FLAG]], float [[LD_FB]], float [[LD_SLOT]]

; An ordered compare of the merged pointer cannot be folded or split, so the PHI is kept.
; CHECK-LABEL: define internal void @setup_ordered_cmp(
; CHECK:         %p = phi ptr [ %slot, %alloc ], [ %fallback, %use.fallback ]
; CHECK:         store float 1.000000e+00, ptr %p, align 4
; CHECK:         %lt = icmp ult ptr %p, %fallback

define spir_kernel void @kernel(ptr addrspace(1) %out, i32 %n, i1 %c) {
  %sd = alloca [128 x float], align 4
  call void @setup(ptr %sd, i1 %c, i32 %n, ptr addrspace(1) %out)
  ret void
}

define spir_kernel void @kernel_ordered_cmp(ptr addrspace(1) %out, i32 %n, i1 %c) {
  %sd = alloca [128 x float], align 4
  call void @setup_ordered_cmp(ptr %sd, i1 %c, i32 %n, ptr addrspace(1) %out)
  ret void
}

define internal void @setup(ptr %sd, i1 %c, i32 %n, ptr addrspace(1) %out) {
entry:
  %fallback = alloca [4 x float], align 4
  br i1 %c, label %use.fallback, label %alloc

alloc:
  %closures = getelementptr inbounds i8, ptr %sd, i64 64
  %idx = zext i32 %n to i64
  %slot = getelementptr inbounds [4 x float], ptr %closures, i64 %idx
  store float 0.000000e+00, ptr %slot, align 4
  br label %merge

use.fallback:
  br label %merge

merge:
  %p = phi ptr [ %slot, %alloc ], [ %fallback, %use.fallback ]
  %f1 = getelementptr inbounds i8, ptr %p, i64 4
  store float 1.000000e+00, ptr %f1, align 4
  %v = load float, ptr %f1, align 4
  %gp = addrspacecast ptr %p to ptr addrspace(4)
  %r = call float @helper(ptr addrspace(4) %gp)
  %is.fallback = icmp eq ptr %p, %fallback
  %sum = fadd float %v, %r
  %res = select i1 %is.fallback, float 0.000000e+00, float %sum
  store float %res, ptr addrspace(1) %out, align 4
  ret void
}

define internal void @setup_ordered_cmp(ptr %sd, i1 %c, i32 %n, ptr addrspace(1) %out) {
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
  store float 1.000000e+00, ptr %p, align 4
  %lt = icmp ult ptr %p, %fallback
  %flag = zext i1 %lt to i32
  store i32 %flag, ptr addrspace(1) %out, align 4
  ret void
}

define internal float @helper(ptr addrspace(4) %p) {
  %v = load float, ptr addrspace(4) %p, align 4
  ret float %v
}

!IGCMetadata = !{!8}
!igc.functions = !{!0, !13, !2, !4, !6}
!0 = !{ptr @kernel, !1}
!1 = !{!11}
!2 = !{ptr @setup, !3}
!3 = !{!12}
!4 = !{ptr @setup_ordered_cmp, !5}
!5 = !{!12}
!6 = !{ptr @helper, !7}
!7 = !{!12}
!11 = !{!"function_type", i32 0}
!13 = !{ptr @kernel_ordered_cmp, !1}
!12 = !{!"function_type", i32 1}
!8 = !{!"ModuleMD", !9}
!9 = !{!"compOpt", !10}
!10 = !{!"UseScratchSpacePrivateMemory", i1 false}
