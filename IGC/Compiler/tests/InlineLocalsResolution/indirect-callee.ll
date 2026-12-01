;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
; RUN: igc_opt --opaque-pointers -igc-resolve-inline-locals -igc-serialize-metadata -S < %s 2>&1 | FileCheck %s
; Locals of an indirect callee keep one offset in every kernel; see also ocloc_tests/slm-indirect-callee.ll
; and indirect-callee-mem-pool.ll.

@KernelOnly = internal addrspace(3) global i32 undef, align 4
@CalleeA = internal addrspace(3) global i32 undef, align 4
@CalleeB = internal addrspace(3) global i32 undef, align 4
@Unrelated = internal addrspace(3) global i32 undef, align 4

; Indirect callee locals lead the layout, before @KernelOnly, which comes first in module order.
define spir_kernel void @calls_indirectly(ptr %fp) {
  %kernelonly = load i32, ptr addrspace(3) @KernelOnly, align 4
  call spir_func void %fp()
  ret void
}
; CHECK:      !{!"FuncMDMap[{{[0-9]+}}]", ptr @calls_indirectly}
; CHECK-NEXT: !{!"FuncMDValue[{{[0-9]+}}]", [[CALLS:![0-9]+]],
; CHECK-NEXT: [[CALLS]] = !{!"localOffsets", [[A:![0-9]+]], [[B:![0-9]+]], [[K:![0-9]+]]}
; CHECK-NEXT: [[A]] = !{!"localOffsetsVec[0]", [[OFF0:![0-9]+]], [[VAR_A:![0-9]+]]}
; CHECK-NEXT: [[OFF0]] = !{!"m_Offset", i32 0}
; CHECK-NEXT: [[VAR_A]] = !{!"m_Var", ptr addrspace(3) @CalleeA}
; CHECK-NEXT: [[B]] = !{!"localOffsetsVec[1]", [[OFF4:![0-9]+]], [[VAR_B:![0-9]+]]}
; CHECK-NEXT: [[OFF4]] = !{!"m_Offset", i32 4}
; CHECK-NEXT: [[VAR_B]] = !{!"m_Var", ptr addrspace(3) @CalleeB}
; CHECK-NEXT: [[K]] = !{!"localOffsetsVec[2]", [[OFF8:![0-9]+]], [[VAR_K:![0-9]+]]}
; CHECK-NEXT: [[OFF8]] = !{!"m_Offset", i32 8}
; CHECK-NEXT: [[VAR_K]] = !{!"m_Var", ptr addrspace(3) @KernelOnly}

; A kernel using one indirect callee local reserves them all, so @CalleeB keeps offset 4.
define spir_kernel void @uses_callee_local() {
  %calleeb = load i32, ptr addrspace(3) @CalleeB, align 4
  ret void
}
; CHECK:      !{!"FuncMDMap[{{[0-9]+}}]", ptr @uses_callee_local}
; CHECK-NEXT: !{!"FuncMDValue[{{[0-9]+}}]", [[USES:![0-9]+]],
; CHECK-NEXT: [[USES]] = !{!"localOffsets", [[A]], [[B]]}

; This kernel reaches no indirect callee, so @Unrelated takes offset 0.
define spir_kernel void @unrelated() {
  %unrelated = load i32, ptr addrspace(3) @Unrelated, align 4
  ret void
}
; CHECK:      !{!"FuncMDMap[{{[0-9]+}}]", ptr @unrelated}
; CHECK-NEXT: !{!"FuncMDValue[{{[0-9]+}}]", [[UNRELATED:![0-9]+]],
; CHECK-NEXT: [[UNRELATED]] = !{!"localOffsets", [[U:![0-9]+]]}
; CHECK-NEXT: [[U]] = !{!"localOffsetsVec[0]", [[OFF0]], [[VAR_U:![0-9]+]]}
; CHECK-NEXT: [[VAR_U]] = !{!"m_Var", ptr addrspace(3) @Unrelated}

; The indirect call is in a helper: the kernel still reserves every indirect callee local.
define spir_kernel void @calls_through_helper(ptr %fp) {
  call spir_func void @helper(ptr %fp)
  ret void
}
; CHECK:      !{!"FuncMDMap[{{[0-9]+}}]", ptr @calls_through_helper}
; CHECK-NEXT: !{!"FuncMDValue[{{[0-9]+}}]", [[USES]],

define spir_func void @helper(ptr %fp) {
  call spir_func void %fp()
  ret void
}

define spir_func void @callee() #0 {
  %calleea = load i32, ptr addrspace(3) @CalleeA, align 4
  %calleeb = load i32, ptr addrspace(3) @CalleeB, align 4
  ret void
}

attributes #0 = { "referenced-indirectly" }

!igc.functions = !{!0, !3, !4, !5}

!0 = !{ptr @calls_indirectly, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
!3 = !{ptr @uses_callee_local, !1}
!4 = !{ptr @unrelated, !1}
!5 = !{ptr @calls_through_helper, !1}
