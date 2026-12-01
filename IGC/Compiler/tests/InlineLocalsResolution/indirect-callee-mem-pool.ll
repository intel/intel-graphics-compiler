;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
; RUN: igc_opt --opaque-pointers -igc-resolve-inline-locals -igc-serialize-metadata -S < %s 2>&1 | FileCheck %s
; The local memory pool of an indirect callee keeps its module-wide size in the calling kernel; see also indirect-callee.ll.

@Other = internal addrspace(3) global i32 undef, align 4
@Shared = internal addrspace(3) global i32 undef, align 4

; This kernel allocates no pool itself, yet @Shared must follow the 4 pool bytes @pool_user uses.
define spir_kernel void @calls_pool_user(ptr %fp) {
  call spir_func void %fp()
  ret void
}
; CHECK:      !{!"FuncMDMap[{{[0-9]+}}]", ptr @calls_pool_user}
; CHECK-NEXT: !{!"FuncMDValue[{{[0-9]+}}]", [[OFFSETS:![0-9]+]],
; CHECK-NEXT: [[OFFSETS]] = !{!"localOffsets", [[O:![0-9]+]], [[P:![0-9]+]], [[S:![0-9]+]]}
; CHECK-NEXT: [[O]] = !{!"localOffsetsVec[0]", [[OFF0:![0-9]+]], [[VAR_O:![0-9]+]]}
; CHECK-NEXT: [[OFF0]] = !{!"m_Offset", i32 0}
; CHECK-NEXT: [[VAR_O]] = !{!"m_Var", ptr addrspace(3) @Other}
; CHECK-NEXT: [[P]] = !{!"localOffsetsVec[1]", [[OFF4:![0-9]+]], [[VAR_P:![0-9]+]]}
; CHECK-NEXT: [[OFF4]] = !{!"m_Offset", i32 4}
; CHECK-NEXT: [[VAR_P]] = !{!"m_Var", ptr addrspace(3) @GenSLM.LocalMemPoolOnGetMemPoolPtr}
; CHECK-NEXT: [[S]] = !{!"localOffsetsVec[2]", [[OFF8:![0-9]+]], [[VAR_S:![0-9]+]]}
; CHECK-NEXT: [[OFF8]] = !{!"m_Offset", i32 8}
; CHECK-NEXT: [[VAR_S]] = !{!"m_Var", ptr addrspace(3) @Shared}

define spir_func void @pool_user() #0 {
  %pool = call spir_func ptr addrspace(3) @__builtin_IB_AllocLocalMemPool(i1 false, i32 1, i32 4)
  %other = load i32, ptr addrspace(3) @Other, align 4
  ret void
}

define spir_func void @shared_user() #0 {
  %shared = load i32, ptr addrspace(3) @Shared, align 4
  ret void
}

declare spir_func ptr addrspace(3) @__builtin_IB_AllocLocalMemPool(i1, i32, i32)

attributes #0 = { "referenced-indirectly" }

!igc.functions = !{!0}

!0 = !{ptr @calls_pool_user, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
