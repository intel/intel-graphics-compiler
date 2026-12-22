;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
; REQUIRES: regkeys
;
; RUN: igc_opt -platformbmg -opaque-pointers -igc-emit-visa -regkey DumpVISAASMToConsole < %s | FileCheck %s
;
; bfloat immediates are emitted as :f. The bf16 bits must be widened as is,
; without quieting a signaling NaN or changing its payload.

define spir_kernel void @test_snan(i32 %x, bfloat %b, ptr %out) {
; CHECK-LABEL: .kernel "test_snan"
; CHECK: sel {{.*}} 0x7f810000:f
; CHECK: sel {{.*}} 0xff810000:f
; CHECK: ret
  %c = icmp eq i32 %x, 0
  %s0 = select i1 %c, bfloat %b, bfloat 0xR7F81
  store volatile bfloat %s0, ptr %out
  %s1 = select i1 %c, bfloat %b, bfloat 0xRFF81
  store volatile bfloat %s1, ptr %out
  ret void
}

!IGCMetadata = !{!0}
!igc.functions = !{!10}

!0 = !{!"ModuleMD", !1}
!1 = !{!"FuncMD", !2, !3}
!2 = !{!"FuncMDMap[0]", ptr @test_snan}
!3 = !{!"FuncMDValue[0]", !4}
!4 = !{!"resAllocMD", !5}
!5 = !{!"argAllocMDList", !6}
!6 = !{!"argAllocMDListVec[0]", !7, !8, !9}
!7 = !{!"type", i32 0}
!8 = !{!"extensionType", i32 -1}
!9 = !{!"indexType", i32 -1}
!10 = !{ptr @test_snan, !11}
!11 = !{!12}
!12 = !{!"function_type", i32 0}
