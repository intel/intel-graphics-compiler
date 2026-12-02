;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; RUN: igc_opt --opaque-pointers -igc-wi-func-analysis -igc-serialize-metadata -S %s -o %t.ll
; RUN: FileCheck %s --input-file=%t.ll

; The programmatic counter built-ins request both implicit args (address and value).

declare ptr addrspace(1) @__builtin_IB_get_programmatic_counter_address()
declare i64 @__builtin_IB_get_programmatic_counter_value()

define i32 @foo(i32 %dim) nounwind {
  %addr = call ptr addrspace(1) @__builtin_IB_get_programmatic_counter_address()
  %val = call i64 @__builtin_IB_get_programmatic_counter_value()
  %isnull = icmp eq ptr addrspace(1) %addr, null
  %sel = select i1 %isnull, i64 0, i64 %val
  %res = trunc i64 %sel to i32
  ret i32 %res
}

!igc.functions = !{!0}
!0 = !{ptr @foo, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}

; CHECK: !{!"implicitArgInfoList"
; CHECK: !{!"argId", i32 55}
; CHECK: !{!"argId", i32 56}
