;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================


; REQUIRES: regkeys

; Test that emit fence evicts L1 on an acquire wider than the work-group when the default L1 store
; policy is write-back or unknown, and only invalidates at work-group scope.

; RUN: igc_opt --opaque-pointers %s -platformbmg -simd-mode 16 -igc-emit-visa -regkey DumpVISAASMToConsole=1 | FileCheck %s
; RUN: sed -e 's/"StoreCacheDefault", i32 7/"StoreCacheDefault", i32 -1/' %s | igc_opt --opaque-pointers -platformbmg -simd-mode 16 -igc-emit-visa -regkey DumpVISAASMToConsole=1 | FileCheck %s

; CHECK-LABEL: .kernel "acquire"
; CHECK:       lsc_fence.ugm.evict.gpu
define spir_kernel void @acquire() {
  call void @llvm.genx.GenISA.memoryfence(i1 true, i1 true, i1 false, i1 false, i1 false, i1 true, i1 true, i1 false, i32 3)
  ret void
}

; CHECK-LABEL: .kernel "acquire_group_scope"
; CHECK:       lsc_fence.ugm.invalidate.group
define spir_kernel void @acquire_group_scope() {
  call void @llvm.genx.GenISA.memoryfence(i1 true, i1 false, i1 false, i1 false, i1 false, i1 true, i1 true, i1 false, i32 0)
  ret void
}

declare void @llvm.genx.GenISA.memoryfence(i1, i1, i1, i1, i1, i1, i1, i1, i32)

!igc.functions = !{!0, !1}
!IGCMetadata = !{!7}

!0 = !{ptr @acquire, !6}
!1 = !{ptr @acquire_group_scope, !6}
!6 = !{!{!"function_type", i32 0}}

!7 = !{!"ModuleMD", !8}
!8 = !{!"compOpt", !9}
!9 = !{!"StoreCacheDefault", i32 7}  ; store - LSC_L1IAR_WB_L3C_WB (7) - L1 write-back, L3 write-back
