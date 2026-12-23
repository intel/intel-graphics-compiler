;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
;
; RUN: igc_opt --opaque-pointers --platformpvc -igc-resolve-inline-locals -igc-serialize-metadata -S < %s 2>&1 | FileCheck %s
;
; A pool allocated per subgroup, as the work-group reduce and scan built-ins request it, holds one element for each
; hardware thread of a dual subslice, because each subgroup of a work-group runs on one of them. igc_opt describes a
; GPU with 128 threads in one dual subslice, so 4-byte elements take 512 bytes, not 4096 for every work-item of a
; 1024-item work-group.

; CHECK: @GenSLM.LocalMemPoolOnGetMemPoolPtr = {{.*}}global [512 x i8]

define spir_kernel void @reduce(ptr addrspace(1) %out) {
  %pool = call spir_func ptr addrspace(3) @__builtin_IB_AllocLocalMemPool(i1 true, i32 0, i32 4)
  %value = load i32, ptr addrspace(3) %pool, align 4
  store i32 %value, ptr addrspace(1) %out, align 4
  ret void
}

declare spir_func ptr addrspace(3) @__builtin_IB_AllocLocalMemPool(i1, i32, i32)

; CHECK: !{!"localSize", i32 512}

!igc.functions = !{!0}

!0 = !{ptr @reduce, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
