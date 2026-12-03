;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; REQUIRES: regkeys, llvm-16-plus
; RUN: not --crash igc_opt -S --opaque-pointers -platformbmg -igc-emit-visa --regkey=EnableStandardAssert=1 --regkey=EnableAssertProgramTermination=0 --regkey=EnableLogAssertToStderr=1 --regkey=EnableAssertEvaluation=1 -simd-mode 16 %s -o /dev/null 2>&1 | FileCheck %s
; RUN: not --crash igc_opt -S --opaque-pointers -platformbmg -igc-emit-visa --regkey=EnableStandardAssert=1 --regkey=EnableAssertProgramTermination=0 --regkey=EnableLogAssertToStderr=1 --regkey=EnableAssertEvaluation=1 --regkey=EnableInsertElementScalarCoalescing=1 -simd-mode 16 %s -o /dev/null 2>&1 | FileCheck %s

; CHECK: {{error|([Aa]ssertion.*failed)}}

target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "spir64-unknown-unknown"

define spir_kernel void @insert_permuted(ptr addrspace(1) align 16 %x, ptr addrspace(1) align 16 %y, ptr addrspace(1) align 16 %out) {
entry:
  %vx = load <4 x float>, ptr addrspace(1) %x, align 16
  %vy = load <4 x float>, ptr addrspace(1) %y, align 16
  %vc = fcmp olt <4 x float> %vx, %vy
  %vs = select <4 x i1> %vc, <4 x float> %vx, <4 x float> %vy
  store <4 x float> %vs, ptr addrspace(1) %x, align 16
  %c0 = extractelement <4 x i1> %vc, i32 0
  %c1 = extractelement <4 x i1> %vc, i32 1
  %c2 = extractelement <4 x i1> %vc, i32 2
  %c3 = extractelement <4 x i1> %vc, i32 3
  %i0 = insertelement <4 x i1> undef, i1 %c1, i32 0
  %i1 = insertelement <4 x i1> %i0, i1 %c0, i32 1
  %i2 = insertelement <4 x i1> %i1, i1 %c3, i32 2
  %i3 = insertelement <4 x i1> %i2, i1 %c2, i32 3
  %r = select <4 x i1> %i3, <4 x float> %vx, <4 x float> %vy
  store <4 x float> %r, ptr addrspace(1) %out, align 16
  ret void
}

!IGCMetadata = !{!0}
!igc.functions = !{!11}
!0 = !{!"ModuleMD", !1}
!1 = !{!"FuncMD", !2, !3}
!2 = !{!"FuncMDMap[0]", ptr @insert_permuted}
!3 = !{!"FuncMDValue[0]", !4}
!4 = !{!"resAllocMD", !5}
!5 = !{!"argAllocMDList", !9, !10, !14}
!6 = !{!"type", i32 0}
!7 = !{!"extensionType", i32 -1}
!8 = !{!"indexType", i32 -1}
!9 = !{!"argAllocMDListVec[0]", !6, !7, !8}
!10 = !{!"argAllocMDListVec[1]", !6, !7, !8}
!11 = !{ptr @insert_permuted, !12}
!12 = !{!13}
!13 = !{!"function_type", i32 0}
!14 = !{!"argAllocMDListVec[2]", !6, !7, !8}
