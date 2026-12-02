;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; RUN: igc_opt --opaque-pointers -igc-wi-func-resolution -S %s -o %t.ll
; RUN: FileCheck %s --input-file=%t.ll

; The built-ins are replaced with the implicit args passed by the runtime.

declare ptr addrspace(1) @__builtin_IB_get_programmatic_counter_address()
declare i64 @__builtin_IB_get_programmatic_counter_value()

define i32 @foo(i32 %dim, ptr addrspace(1) %programmaticCounterAddress, i64 %programmaticCounterValue) nounwind {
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
!6 = !{!"argId", i32 55}
!7 = !{!"implicitArgInfoListVec[0]", !6}
!8 = !{!"argId", i32 56}
!9 = !{!"implicitArgInfoListVec[1]", !8}
!10 = !{!"implicitArgInfoList", !7, !9}
!11 = !{!"FuncMDMap[0]", ptr @foo}
!12 = !{!"FuncMDValue[0]", !10}
!13 = !{!"FuncMD", !11, !12}
!14 = !{!"ModuleMD", !13}
!IGCMetadata = !{!14}

; CHECK-LABEL: define i32 @foo(
; CHECK:         [[ISNULL:%.*]] = icmp eq ptr addrspace(1) %programmaticCounterAddress, null
; CHECK:         select i1 [[ISNULL]], i64 0, i64 %programmaticCounterValue
; CHECK-NOT:     call {{.*}} @__builtin_IB_get_programmatic_counter
