;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================


; REQUIRES: regkeys
; RUN: igc_opt --opaque-pointers %s -S -igc-clone-address-arithmetic --regkey=RematFlowThreshold=50 \
; RUN:   --regkey=RematRPELimit=0 --dce | FileCheck %s

; All eight addresses share a chain of constant-operand binops.
; Cloning that chain into every address would add 24 instructions.
define spir_kernel void @shared_binop_chain(ptr addrspace(1) %p, i32 %n, i32 %v, <8 x i32> %r0) {
; CHECK-LABEL: @shared_binop_chain(
; CHECK: %a = shl i32 %idx, 2
; CHECK-NEXT: %b = add i32 %a, 16
; CHECK-NEXT: %c = or i32 %b, 3
; CHECK-NOT: shl i32
; CHECK-NOT: add i32 %a, 16
; CHECK-NOT: or i32 %b, 3
; CHECK-COUNT-8: = add i32 %c, {{[0-9]+}}
; CHECK: ret void
entry:
  %tid = extractelement <8 x i32> %r0, i64 1
  %idx = mul i32 %tid, %n
  %a = shl i32 %idx, 2
  %b = add i32 %a, 16
  %c = or i32 %b, 3
  %o0 = add i32 %c, 0
  %o1 = add i32 %c, 1
  %o2 = add i32 %c, 2
  %o3 = add i32 %c, 3
  %o4 = add i32 %c, 4
  %o5 = add i32 %c, 5
  %o6 = add i32 %c, 6
  %o7 = add i32 %c, 7
  br label %use

use:
  %g0 = getelementptr i32, ptr addrspace(1) %p, i32 %o0
  store i32 %v, ptr addrspace(1) %g0, align 4
  %g1 = getelementptr i32, ptr addrspace(1) %p, i32 %o1
  store i32 %v, ptr addrspace(1) %g1, align 4
  %g2 = getelementptr i32, ptr addrspace(1) %p, i32 %o2
  store i32 %v, ptr addrspace(1) %g2, align 4
  %g3 = getelementptr i32, ptr addrspace(1) %p, i32 %o3
  store i32 %v, ptr addrspace(1) %g3, align 4
  %g4 = getelementptr i32, ptr addrspace(1) %p, i32 %o4
  store i32 %v, ptr addrspace(1) %g4, align 4
  %g5 = getelementptr i32, ptr addrspace(1) %p, i32 %o5
  store i32 %v, ptr addrspace(1) %g5, align 4
  %g6 = getelementptr i32, ptr addrspace(1) %p, i32 %o6
  store i32 %v, ptr addrspace(1) %g6, align 4
  %g7 = getelementptr i32, ptr addrspace(1) %p, i32 %o7
  store i32 %v, ptr addrspace(1) %g7, align 4
  ret void
}

!igc.functions = !{}
