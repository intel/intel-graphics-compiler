;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
; RUN: igc_opt --opaque-pointers --igc-error-check -S < %s 2>&1 | FileCheck %s
; ------------------------------------------------
; ErrorCheck
; ------------------------------------------------

; A queue_t kernel argument is rejected: device-side enqueue is not supported.
; CHECK: error: in kernel 'test_queue': Kernel arguments of type queue_t are not supported.

; A kernel without one passes.
; CHECK-NOT: error: in kernel 'test_no_queue'

%opencl.queue_t = type opaque

define spir_kernel void @test_queue(%opencl.queue_t* %q, i32 addrspace(1)* %a) {
entry:
  ret void
}

define spir_kernel void @test_no_queue(i32 addrspace(1)* %a) {
entry:
  ret void
}

!igc.functions = !{!0, !3}
!IGCMetadata = !{!4}

!0 = !{void (%opencl.queue_t*, i32 addrspace(1)*)* @test_queue, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
!3 = !{void (i32 addrspace(1)*)* @test_no_queue, !1}
!4 = !{!"ModuleMD", !5}
!5 = !{!"FuncMD", !6, !7, !13, !14}
!6 = distinct !{!"FuncMDMap[0]", void (%opencl.queue_t*, i32 addrspace(1)*)* @test_queue}
!7 = !{!"FuncMDValue[0]", !8, !9, !10}
!8 = !{!"funcArgs"}
!9 = !{!"functionType", !"KernelFunction"}
!10 = !{!"m_OpenCLArgBaseTypes", !11, !12}
!11 = !{!"m_OpenCLArgBaseTypesVec[0]", !"queue_t"}
!12 = !{!"m_OpenCLArgBaseTypesVec[1]", !"int*"}
!13 = distinct !{!"FuncMDMap[1]", void (i32 addrspace(1)*)* @test_no_queue}
!14 = !{!"FuncMDValue[1]", !8, !9, !15}
!15 = !{!"m_OpenCLArgBaseTypes", !16}
!16 = !{!"m_OpenCLArgBaseTypesVec[0]", !"int*"}
