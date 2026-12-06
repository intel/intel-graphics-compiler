;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
; REQUIRES: regkeys
; RUN: igc_opt --opaque-pointers %s -S -igc-clone-address-arithmetic --regkey=RematFlowThreshold=1 \
; RUN:   --regkey=RematRPELimit=0 --regkey=RematRespectUniformity=1 --dce | FileCheck %s

; The uniform %o carries no remat flow, so it cannot be shown to belong to one icmp chain
; and is not cloned next to each icmp.

define spir_kernel void @test(ptr addrspace(1) %p, i32 %n, i32 %a, i32 %b, i32 %c) {
; CHECK-LABEL: @test
; CHECK: %o = add i32 %n, 1
; CHECK-NOT: = add i32 %n, 1
; CHECK: ret void
entry:
  %o = add i32 %n, 1
  br label %use

use:
  %c0 = icmp slt i32 %o, %a
  %c1 = icmp slt i32 %o, %b
  %c2 = icmp slt i32 %o, %c
  %a0 = and i1 %c0, %c1
  %a1 = and i1 %a0, %c2
  br i1 %a1, label %then, label %exit

then:
  store i32 %n, ptr addrspace(1) %p, align 4
  br label %exit

exit:
  ret void
}

!igc.functions = !{!0}
!0 = !{ptr @test, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
