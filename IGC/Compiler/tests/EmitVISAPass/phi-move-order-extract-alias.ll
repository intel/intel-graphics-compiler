;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; REQUIRES: regkeys

; RUN: igc_opt --opaque-pointers -platformdg2 -simd-mode 16 -igc-emit-visa %s -regkey DumpVISAASMToConsole | FileCheck %s

; The latch block must implement the parallel copy
;   (%elt, %vec, %vec.next) = (%vec.elt1, %vec.next, %vec.loaded)
; %vec.elt1 has no register of its own, it is emitted as element 1 of %vec.
; So each register must be read before it is overwritten: elt_init takes
; vec(0,1) before vec is written, and vec takes vec_next_init before
; vec_next_init is written. The vISA names are those of the DeSSA roots:
; %elt shares a register with %elt.init, %vec.next with %vec.next.init.

; CHECK-LABEL: .kernel "entry"
; CHECK-DAG:   .decl vec v_type=G type=f num_elts=2
; CHECK-DAG:   .decl vec_next_init v_type=G type=f num_elts=2
; CHECK-DAG:   .decl elt_init v_type=G type=f num_elts=1
; CHECK:       {{^}}_entry_{{[0-9]+}}_latch:
; CHECK-NEXT:  mov (M1_NM, 1) elt_init(0,0)<1> vec(0,1)<0;1,0>
; CHECK-NEXT:  mov (M1_NM, 2) vec(0,0)<1> vec_next_init(0,0)<1;1,0>
; CHECK-NEXT:  mov (M1_NM, 2) vec_next_init(0,0)<1> vec_loaded(0,0)<1;1,0>
; CHECK-NEXT:  goto

define spir_kernel void @entry(ptr addrspace(1) %out, <2 x float> %vec.init, <2 x float> %vec.next.init, float %elt.init, <2 x float> %vec.loaded, i32 %n, <8 x i32> %r0, <8 x i32> %payloadHeader) {
entry:
  br label %loop

loop:
  %vec.next = phi <2 x float> [ %vec.next.init, %entry ], [ %vec.loaded, %latch ]
  %vec = phi <2 x float> [ %vec.init, %entry ], [ %vec.next, %latch ]
  %elt = phi float [ %elt.init, %entry ], [ %vec.elt1, %latch ]
  %vec.elt1 = extractelement <2 x float> %vec, i32 1
  store float %elt, ptr addrspace(1) %out, align 4
  %cond = icmp ne i32 %n, 0
  br i1 %cond, label %latch, label %exit

latch:
  br label %loop

exit:
  ret void
}

!igc.functions = !{!0}
!0 = !{ptr @entry, !1}
!1 = !{!{!"function_type", i32 0}}

!IGCMetadata = !{!2}
!2 = !{!"ModuleMD", !3}
!3 = !{!"FuncMD", !4, !5}
!4 = !{!"FuncMDMap[0]", ptr @entry}
!5 = !{!"FuncMDValue[0]", !6, !11}
!6 = !{!"resAllocMD", !7}
!7 = !{!"argAllocMDList", !8, !8, !8, !8, !8, !8, !8, !8}
!8 = !{!"argAllocMDListVec[0]", !9, !10, !10}
!9 = !{!"type", i32 0}
!10 = !{!"extensionType", i32 -1}
!11 = !{!"implicitArgInfoList", !12, !13}
!12 = !{!"implicitArgInfoListVec[0]", !{!"argId", i32 0}}
!13 = !{!"implicitArgInfoListVec[1]", !{!"argId", i32 1}}
