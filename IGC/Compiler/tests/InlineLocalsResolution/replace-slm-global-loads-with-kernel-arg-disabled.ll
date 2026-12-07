;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
;
; REQUIRES: llvm-16-plus, regkeys
; RUN: igc_opt --opaque-pointers --regkey=EnableReplaceSLMGlobalLoadsWithKernelArg=0 -igc-resolve-inline-locals -igc-serialize-metadata -S < %s 2>&1 | FileCheck %s
; ------------------------------------------------
; InlineLocalsResolution: with EnableReplaceSLMGlobalLoadsWithKernelArg=0, loads
; of an SLM global that only holds a kernel SLM pointer argument are kept, so the
; global and its store stay.
; ------------------------------------------------

; CHECK: @GV = {{.*}}addrspace(3) global ptr addrspace(3)
; CHECK-LABEL: define spir_kernel void @k(
; CHECK: store ptr addrspace(3) @k-ExtSLM, ptr addrspace(3) @GV
; CHECK: [[P:%.*]] = load ptr addrspace(3), ptr addrspace(3) @GV
; CHECK: load i32, ptr addrspace(3) [[P]]
; CHECK: !{!"validLocalHighBitsUsed", i1 true}

@GV = linkonce_odr addrspace(3) global ptr addrspace(3) poison

define spir_kernel void @k(ptr addrspace(1) %out, ptr addrspace(3) noalias %buf) {
entry:
  store ptr addrspace(3) %buf, ptr addrspace(3) @GV, align 8
  %p = load ptr addrspace(3), ptr addrspace(3) @GV, align 8
  %v = load i32, ptr addrspace(3) %p, align 4
  store i32 %v, ptr addrspace(1) %out, align 4
  ret void
}

!igc.functions = !{!0}
!0 = !{ptr @k, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
