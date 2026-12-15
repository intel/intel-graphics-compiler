;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; RUN: igc_opt --opaque-pointers -S -platformbmg --inputocl -igc-custom-safe-opt -igc-memopt %s | FileCheck %s

; The lower row of a 3x3 stencil: in[o - 1 + w], in[o + w], in[o + 1 + w].
; CustomSafeOpt must keep nsw on (o + C) + w, so that MemOpt can prove the
; sign-extended indices adjacent and merge the three loads. The loads sit
; behind a branch, as in a kernel with a bounds check, where SCEV alone
; cannot prove the distance.

; CHECK-LABEL: @stencil_lower_row(
; CHECK-NOT: load
; CHECK: load <3 x i32>
; CHECK-NOT: load
; CHECK: ret void
define spir_kernel void @stencil_lower_row(ptr addrspace(1) %in, ptr addrspace(1) %out, i32 %o, i32 %w, i1 %cond) {
entry:
  br i1 %cond, label %body, label %exit
body:
  %om1 = add nsw i32 %o, -1
  %a = add nsw i32 %om1, %w
  %b = add nsw i32 %o, %w
  %op1 = add nsw i32 %o, 1
  %c = add nsw i32 %op1, %w
  %ax = sext i32 %a to i64
  %bx = sext i32 %b to i64
  %cx = sext i32 %c to i64
  %p0 = getelementptr inbounds i32, ptr addrspace(1) %in, i64 %ax
  %p1 = getelementptr inbounds i32, ptr addrspace(1) %in, i64 %bx
  %p2 = getelementptr inbounds i32, ptr addrspace(1) %in, i64 %cx
  %x = load i32, ptr addrspace(1) %p0, align 4
  %y = load i32, ptr addrspace(1) %p1, align 4
  %z = load i32, ptr addrspace(1) %p2, align 4
  %s = add i32 %x, %y
  %t = add i32 %s, %z
  store i32 %t, ptr addrspace(1) %out, align 4
  br label %exit
exit:
  ret void
}

!igc.functions = !{!0}
!0 = !{ptr @stencil_lower_row, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
