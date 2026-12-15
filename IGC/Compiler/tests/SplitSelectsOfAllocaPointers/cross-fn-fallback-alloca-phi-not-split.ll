;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
; REQUIRES: regkeys, llvm-16-plus
;
; Check that a PHI merging a pointer into a root with a local fallback alloca is left as is when its conversion wouldn't
; be profitable or possible.
;
; RUN: igc_opt --opaque-pointers --ocl --platformpvc --igc-split-selects-of-alloca-pointers \
; RUN:   --regkey EnableSelectOfAllocaPtrSplit=1 --regkey DisablePredicatedLoadForAllocaPtrSelectSplit=1 \
; RUN:   --regkey EnableSOAAcrossCalls=1 -S %s | FileCheck %s

; CHECK-LABEL: define internal void @setup_convergent(
; CHECK:       merge:
; CHECK-NEXT:    %p = phi ptr [ %slot, %alloc ], [ %fallback, %use.fallback ]
; CHECK-NEXT:    %v = call float @helper_ballot(ptr %p)
; CHECK-NOT:     isfallback
; CHECK:         ret void

; CHECK-LABEL: define internal void @setup_small(
; CHECK:       merge:
; CHECK-NEXT:    %p = phi ptr [ %slot, %alloc ], [ %fallback, %use.fallback ]
; CHECK-NEXT:    store float 1.000000e+00, ptr %p, align 4
; CHECK-NOT:     isfallback
; CHECK:         ret void

; CHECK-LABEL: define spir_kernel void @one_past_fallback(
; CHECK:       merge:
; CHECK-NEXT:    %selected = phi ptr [ %end, %endptr ], [ %fallback, %local ]
; CHECK-NEXT:    %equal = icmp eq ptr %selected, %fallback
; CHECK-NEXT:    store i1 %equal, ptr addrspace(1) %out, align 1
; CHECK-NOT:     isfallback
; CHECK:         ret void

define spir_kernel void @kernel(ptr addrspace(1) %out, i32 %n, i1 %c) {
  %sd = alloca [128 x float], align 4
  call void @setup_convergent(ptr %sd, i1 %c, i32 %n, ptr addrspace(1) %out)
  call void @setup_small(i1 %c, i32 %n)
  ret void
}

define internal void @setup_convergent(ptr %sd, i1 %c, i32 %n, ptr addrspace(1) %out) {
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
  %v = call float @helper_ballot(ptr %p)
  store float %v, ptr addrspace(1) %out, align 4
  ret void
}

define internal void @setup_small(i1 %c, i32 %n) {
entry:
  %buf = alloca [2 x [4 x float]], align 4
  %fallback = alloca [4 x float], align 4
  br i1 %c, label %use.fallback, label %alloc

alloc:
  %idx = zext i32 %n to i64
  %slot = getelementptr inbounds [4 x float], ptr %buf, i64 %idx
  br label %merge

use.fallback:
  br label %merge

merge:
  %p = phi ptr [ %slot, %alloc ], [ %fallback, %use.fallback ]
  store float 1.000000e+00, ptr %p, align 4
  ret void
}

define spir_kernel void @one_past_fallback(i1 %choose, ptr addrspace(1) %out) {
entry:
  %array = alloca [128 x float], align 4
  %fallback = alloca float, align 4
  br i1 %choose, label %endptr, label %local

endptr:
  %end = getelementptr inbounds [128 x float], ptr %array, i64 1
  br label %merge

local:
  br label %merge

merge:
  %selected = phi ptr [ %end, %endptr ], [ %fallback, %local ]
  %equal = icmp eq ptr %selected, %fallback
  store i1 %equal, ptr addrspace(1) %out, align 1
  ret void
}

define internal float @helper_ballot(ptr %p) {
  %v = load float, ptr %p, align 4
  %b = call i32 @llvm.genx.GenISA.WaveBallot(i1 true, i32 0)
  %bf = uitofp i32 %b to float
  %r = fadd float %v, %bf
  ret float %r
}

declare i32 @llvm.genx.GenISA.WaveBallot(i1, i32) #0

attributes #0 = { convergent }

!IGCMetadata = !{!8}
!igc.functions = !{!0, !2, !4, !5, !6}
!0 = !{ptr @kernel, !1}
!1 = !{!11}
!2 = !{ptr @setup_convergent, !3}
!3 = !{!12}
!4 = !{ptr @setup_small, !3}
!5 = !{ptr @helper_ballot, !3}
!6 = !{ptr @one_past_fallback, !1}
!11 = !{!"function_type", i32 0}
!12 = !{!"function_type", i32 1}
!8 = !{!"ModuleMD", !9}
!9 = !{!"compOpt", !10}
!10 = !{!"UseScratchSpacePrivateMemory", i1 false}
