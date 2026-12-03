;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
;
; REQUIRES: llvm-16-plus, regkeys
; RUN: igc_opt --opaque-pointers -igc-split-loop-critical-edges -S < %s | FileCheck %s
; RUN: igc_opt --opaque-pointers -regkey EnableSplitSharedLoopExits=0 -igc-split-loop-critical-edges -S < %s \
; RUN:   | FileCheck %s --check-prefix=OFF
; The loop passes that follow in OptimizeIR: with the split, the exit tests stay apart and the loop is fully unrolled.
; Without it, LoopSimplify merges the two exit tests into one whose exit count SCEV cannot compute.
; RUN: igc_opt --opaque-pointers -igc-split-loop-critical-edges -loop-rotate-legacy-wrapped -instcombine \
; RUN:   -ind-var-simplify-legacy-wrapped -loop-unroll-legacy-wrapped -unroll-threshold=1000 -S < %s \
; RUN:   | FileCheck %s --check-prefix=UNROLL
; RUN: igc_opt --opaque-pointers -regkey EnableSplitSharedLoopExits=0 -igc-split-loop-critical-edges \
; RUN:   -loop-rotate-legacy-wrapped -instcombine -ind-var-simplify-legacy-wrapped -loop-unroll-legacy-wrapped \
; RUN:   -unroll-threshold=1000 -S < %s | FileCheck %s --check-prefix=NOUNROLL
; ------------------------------------------------
; SplitLoopCriticalEdges: exit edges of loops with a constant exit count and one shared exit block
; ------------------------------------------------

; A Newton iteration: at most 20 steps (constant exit count in the header), and an early exit when it converges.
; Both exiting blocks branch to %exit, so each gets its own exit block.
define float @newton(float %x, float %t) {
; CHECK-LABEL: @newton(
; CHECK:       header:
; CHECK:         br i1 %c0, label %body, label %[[HEXIT:exit.loopexit.split[0-9]*]]
; CHECK:       body:
; CHECK:         br i1 %c1, label %latch, label %[[BEXIT:exit.loopexit.split[0-9]*]]
; CHECK-DAG:   {{^}}[[HEXIT]]:
; CHECK-DAG:   {{^}}[[BEXIT]]:
; CHECK:       {{^}}exit:
; CHECK-NEXT:    %res = phi float
; CHECK-DAG:     %[[HEXIT]] ]
; CHECK-DAG:     %[[BEXIT]] ]
;
; OFF-LABEL: @newton(
; OFF-NOT:     loopexit.split
; OFF:         ret float
;
; All 20 iterations, no merged exit test.
; UNROLL-LABEL: @newton(
; UNROLL-COUNT-20: fmul float
; UNROLL-NOT:    {{fmul float|select i1}}
; UNROLL:        ret float
;
; NOUNROLL-LABEL: @newton(
; NOUNROLL:       body:
; NOUNROLL-COUNT-1: fmul float
; NOUNROLL:         [[OR:%.*]] = select i1 %c1, i1 %c0, i1 false
; NOUNROLL-NEXT:    br i1 [[OR]], label %body, label %exit
entry:
  br label %header

header:
  %i = phi i32 [ 0, %entry ], [ %inc, %latch ]
  %r = phi float [ %x, %entry ], [ %r.next, %latch ]
  %c0 = icmp ult i32 %i, 20
  br i1 %c0, label %body, label %exit

body:
  %d = fmul float %r, %t
  %r.next = fsub float %r, %d
  %inc = add nuw nsw i32 %i, 1
  %ad = call float @llvm.fabs.f32(float %d)
  %c1 = fcmp uge float %ad, 0x3F50000000000000
  br i1 %c1, label %latch, label %exit

latch:
  br label %header

exit:
  %res = phi float [ %r, %header ], [ %r.next, %body ]
  ret float %res
}

; The same loop with a variable bound: no exit count is constant, nothing to split.
define float @variable_bound(float %x, float %t, i32 %n) {
; CHECK-LABEL: @variable_bound(
; UNROLL-LABEL: @variable_bound(
; NOUNROLL-LABEL: @variable_bound(
; CHECK-NOT:   loopexit.split
; CHECK:       ret float
entry:
  br label %header

header:
  %i = phi i32 [ 0, %entry ], [ %inc, %latch ]
  %r = phi float [ %x, %entry ], [ %r.next, %latch ]
  %c0 = icmp ult i32 %i, %n
  br i1 %c0, label %body, label %exit

body:
  %d = fmul float %r, %t
  %r.next = fsub float %r, %d
  %inc = add nuw nsw i32 %i, 1
  %ad = call float @llvm.fabs.f32(float %d)
  %c1 = fcmp uge float %ad, 0x3F50000000000000
  br i1 %c1, label %latch, label %exit

latch:
  br label %header

exit:
  %res = phi float [ %r, %header ], [ %r.next, %body ]
  ret float %res
}

; The exiting blocks already branch to different exit blocks: LoopSimplify does not merge their tests.
define float @distinct_exits(float %x, float %t, ptr %p) {
; CHECK-LABEL: @distinct_exits(
; CHECK-NOT:   loopexit.split
; CHECK:       ret float
entry:
  br label %header

header:
  %i = phi i32 [ 0, %entry ], [ %inc, %latch ]
  %r = phi float [ %x, %entry ], [ %r.next, %latch ]
  %c0 = icmp ult i32 %i, 20
  br i1 %c0, label %body, label %exit

body:
  %d = fmul float %r, %t
  %r.next = fsub float %r, %d
  %ad = call float @llvm.fabs.f32(float %d)
  %c1 = fcmp uge float %ad, 0x3F50000000000000
  br i1 %c1, label %latch, label %converged

latch:
  %inc = add nuw nsw i32 %i, 1
  br label %header

converged:
  store float %r.next, ptr %p, align 4
  br label %exit

exit:
  %res = phi float [ %r, %header ], [ %r.next, %converged ]
  ret float %res
}

; A single exiting block: there is no other exit test to merge with.
define float @single_exiting(float %x, float %t) {
; CHECK-LABEL: @single_exiting(
; CHECK-NOT:   loopexit.split
; CHECK:       ret float
entry:
  br label %header

header:
  %i = phi i32 [ 0, %entry ], [ %inc, %body ]
  %r = phi float [ %x, %entry ], [ %r.next, %body ]
  %c0 = icmp ult i32 %i, 20
  br i1 %c0, label %body, label %exit

body:
  %d = fmul float %r, %t
  %r.next = fsub float %r, %d
  %inc = add nuw nsw i32 %i, 1
  br label %header

exit:
  ret float %r
}

declare float @llvm.fabs.f32(float)
