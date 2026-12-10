;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================


; REQUIRES: regkeys

; Test that emit fence evicts L1 on an acquire wider than the work-group when a store in the kernel
; may leave dirty data in L1. Invalidate keeps dirty lines, which can hold stale bytes.

; RUN: igc_opt --opaque-pointers %s -platformbmg -simd-mode 16 -igc-emit-visa -regkey DumpVISAASMToConsole=1 | FileCheck %s

; CHECK-LABEL: .kernel "acquire"
; CHECK:       lsc_fence.ugm.invalidate.gpu
define spir_kernel void @acquire() {
  store i32 1, ptr addrspace(1) null, align 4
  call void @llvm.genx.GenISA.memoryfence(i1 true, i1 true, i1 false, i1 false, i1 false, i1 true, i1 true, i1 false, i32 3)
  ret void
}

; CHECK-LABEL: .kernel "acquire_store_wb"
; CHECK:       lsc_fence.ugm.evict.gpu
define spir_kernel void @acquire_store_wb() {
  store i32 1, ptr addrspace(1) null, align 4, !lsc.cache.ctrl !100
  call void @llvm.genx.GenISA.memoryfence(i1 true, i1 true, i1 false, i1 false, i1 false, i1 true, i1 true, i1 false, i32 3)
  ret void
}

; CHECK-LABEL: .kernel "acquire_store_wb_group_scope"
; CHECK:       lsc_fence.ugm.invalidate.group
define spir_kernel void @acquire_store_wb_group_scope() {
  store i32 1, ptr addrspace(1) null, align 4, !lsc.cache.ctrl !100
  call void @llvm.genx.GenISA.memoryfence(i1 true, i1 false, i1 false, i1 false, i1 false, i1 true, i1 true, i1 false, i32 0)
  ret void
}

declare void @llvm.genx.GenISA.memoryfence(i1, i1, i1, i1, i1, i1, i1, i1, i32)

!igc.functions = !{!0, !1, !2}
!IGCMetadata = !{!7}

!0 = !{ptr @acquire, !6}
!1 = !{ptr @acquire_store_wb, !6}
!2 = !{ptr @acquire_store_wb_group_scope, !6}
!6 = !{!{!"function_type", i32 0}}

!7 = !{!"ModuleMD", !8}
!8 = !{!"compOpt", !9}
!9 = !{!"StoreCacheDefault", i32 2}  ; store - LSC_L1UC_L3C_WB (2) - L1 uncached, L3 write-back

!100 = !{i32 7} ; LSC_L1IAR_WB_L3C_WB (7) - L1 write-back, L3 write-back
