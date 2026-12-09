;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
;
;
; REQUIRES: regkeys
; RUN: igc_opt --opaque-pointers --regkey CodeSinkingLoadSchedulingInstr=1 --regkey LoopSinkMinSave=0 --regkey ForceLoadsLoopSink=1 --regkey ForceLoopSink=1 --regkey CodeLoopSinkingMinSize=1 --basic-aa --igc-code-loop-sinking --verify -S %s | FileCheck %s
;
; WavePartitioned writes inaccessible memory to preserve convergence. It does
; not clobber the input load, which can sink into the loop just as for WaveAll.
; Disable the savings threshold to isolate the aliasing decision.

define void @partitioned(ptr addrspace(3) %input, ptr addrspace(3) noalias %output, i32 %count, i32 %ballot) {
; CHECK-LABEL: define void @partitioned(
; CHECK-NEXT: entry:
; CHECK-NEXT: br label %loop
; CHECK: loop:
; CHECK-NEXT: [[INDEX:%.*]] = phi i32 [ 0, %entry ], [ [[NEXT:%.*]], %loop ]
; CHECK: [[VALUE:%.*]] = load i32, ptr addrspace(3) %input, align 4
; CHECK-NEXT: [[REDUCED:%.*]] = call i32 @llvm.genx.GenISA.WavePartitioned.i32(i32 [[VALUE]], i8 0, i32 %ballot, i8 0, i32 0)
; CHECK-NEXT: [[ADDRESS:%.*]] = getelementptr i32, ptr addrspace(3) %output, i32 [[INDEX]]
; CHECK-NEXT: store i32 [[REDUCED]], ptr addrspace(3) [[ADDRESS]], align 4
entry:
  %value = load i32, ptr addrspace(3) %input, align 4
  br label %loop

loop:
  %index = phi i32 [ 0, %entry ], [ %next, %loop ]
  %reduced = call i32 @llvm.genx.GenISA.WavePartitioned.i32(i32 %value, i8 0, i32 %ballot, i8 0, i32 0)
  %address = getelementptr i32, ptr addrspace(3) %output, i32 %index
  store i32 %reduced, ptr addrspace(3) %address, align 4
  %next = add i32 %index, 1
  %again = icmp ult i32 %next, %count
  br i1 %again, label %loop, label %exit

exit:
  ret void
}

declare i32 @llvm.genx.GenISA.WavePartitioned.i32(i32, i8, i32, i8, i32) #0
attributes #0 = { convergent inaccessiblememonly nounwind }

!igc.functions = !{}
