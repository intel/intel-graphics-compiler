;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
; REQUIRES: regkeys
; RUN: igc_opt --opaque-pointers --regkey PrintToConsole --CheckInstrTypes --enable-instrtypes-print -S < %s 2>&1 | FileCheck %s
; ------------------------------------------------
; CheckInstrTypes sets SInstrTypes::hasInlineAsmNamedBarrier for a named barrier in inline vISA,
; so that allowATOB() keeps the active-threads-only bit off the work-group barrier.
; ------------------------------------------------

; CHECK: hasInlineAsm: 1
; CHECK: hasInlineAsmNamedBarrier: 1

define spir_kernel void @nbarrier_asm(i8 %id, i8 %n) {
  call void asm sideeffect "nbarrier.signal $0(0,0)<0;1,0> $1(0,0)<0;1,0>\0A", "rw,rw,~{memory}"(i8 %id, i8 %n)
  call void asm sideeffect "nbarrier.wait $0(0,0)<0;1,0>\0A", "rw,~{memory}"(i8 %id)
  ret void
}

!IGCMetadata = !{!0}
!igc.functions = !{!1}

!0 = !{!"ModuleMD"}
!1 = !{ptr @nbarrier_asm, !2}
!2 = !{!3}
!3 = !{!"function_type", i32 0}
