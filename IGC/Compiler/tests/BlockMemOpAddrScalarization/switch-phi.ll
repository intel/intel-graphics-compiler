;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
; RUN: igc_opt --opaque-pointers -block-memop-addr-scalar -S %s | FileCheck %s

; Check that all entries of a phi get the broadcast when two cases of a switch
; go to the phi's block.

declare <4 x i32> @llvm.genx.GenISA.simdBlockRead.v4i32.p1(ptr addrspace(1))
declare i32 @get.value()

define spir_kernel void @kernel1(i32 %sel, ptr addrspace(1) %base, ptr addrspace(1) %out) {
entry:
  %id = call i32 @get.value()
; CHECK:      [[BRD:%.*]] = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32.i32.i32(i32 %id, i32 0, i32 0)
  switch i32 %sel, label %other [
    i32 0, label %merge
    i32 1, label %merge
  ]

other:
  br label %merge

merge:
  %idx = phi i32 [ %id, %entry ], [ %id, %entry ], [ 0, %other ]
; CHECK:      %idx = phi i32 [ [[BRD]], %entry ], [ [[BRD]], %entry ], [ 0, %other ]
  %ptr = getelementptr i32, ptr addrspace(1) %base, i32 %idx
  %v = call <4 x i32> @llvm.genx.GenISA.simdBlockRead.v4i32.p1(ptr addrspace(1) %ptr)
  store <4 x i32> %v, ptr addrspace(1) %out, align 16
  ret void
}

!igc.functions = !{!0}
!0 = !{ptr @kernel1, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
