;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
;
; RUN: igc_opt --opaque-pointers -igc-gen-ir-lowering -S < %s | FileCheck %s
;
; ptrtoint of an SLM variable folds to its offset, truncated or extended to the result width.

@test.lv = internal addrspace(3) global i32 poison

define spir_kernel void @test(ptr addrspace(1) %out8, ptr addrspace(1) %out16, ptr addrspace(1) %out32, ptr addrspace(1) %out64) {
; CHECK-LABEL: @test(
; CHECK-NOT:     ptrtoint
; CHECK:         store i8 32, ptr addrspace(1) %out8
; CHECK:         store i16 288, ptr addrspace(1) %out16
; CHECK:         store i32 268435744, ptr addrspace(1) %out32
; CHECK:         store i64 268435744, ptr addrspace(1) %out64
  %p8 = ptrtoint ptr addrspace(3) @test.lv to i8
  store i8 %p8, ptr addrspace(1) %out8
  %p16 = ptrtoint ptr addrspace(3) @test.lv to i16
  store i16 %p16, ptr addrspace(1) %out16
  %p32 = ptrtoint ptr addrspace(3) @test.lv to i32
  store i32 %p32, ptr addrspace(1) %out32
  %p64 = ptrtoint ptr addrspace(3) @test.lv to i64
  store i64 %p64, ptr addrspace(1) %out64
  ret void
}

!igc.functions = !{!0}
!IGCMetadata = !{!2}

!0 = !{ptr @test, !1}
!1 = !{}
!2 = !{!"ModuleMD", !3}
!3 = !{!"FuncMD", !4, !5}
!4 = !{!"FuncMDMap[0]", ptr @test}
!5 = !{!"FuncMDValue[0]", !6}
!6 = !{!"localOffsets", !7}
!7 = !{!"localOffsetsVec[0]", !8, !9}
!8 = !{!"m_Offset", i32 268435744}
!9 = !{!"m_Var", ptr addrspace(3) @test.lv}
