;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; Test that an inline asm with an empty template still writes its tied output.
; asm("" : "+rw"(x)) becomes "=rw,0": the output must receive the input value
; (a copy), even though there is no assembly text to emit.

; REQUIRES: regkeys

; RUN: igc_opt --opaque-pointers --CheckInstrTypes --igc-update-instrtypes-on-run --neo \
; RUN:         -platformbmg -igc-emit-visa -regkey DumpVISAASMToConsole -simd-mode 16 %s \
; RUN: | FileCheck %s

; CHECK-LABEL: .function
; CHECK:       add {{.*}} [[IN:V[0-9]+]](0,0)<1> {{.*}} 0x1:w
; CHECK:       mov (M1, 16) [[OUT:V[0-9]+]](0,0)<1> [[IN]](0,0)
; CHECK-NOT:   Inlined ASM
; CHECK:       mul (M1, 16) {{.*}} [[OUT]](0,0)<1;1,0> [[IN]](0,0)

define spir_kernel void @test(ptr addrspace(1) align 4 %out, <8 x i32> %r0, <8 x i32> %payloadHeader, i16 %localIdX, i16 %localIdY, i16 %localIdZ) {
entry:
  %lid = zext i16 %localIdX to i32
  %x = add i32 %lid, 1

  ; Empty template, output tied to the input (constraint "0").
  %y = call i32 asm sideeffect "", "=rw,0"(i32 %x)

  ; %x stays live after the asm, so the output cannot share its register.
  %r = mul i32 %y, %x
  %ptr = getelementptr i32, ptr addrspace(1) %out, i32 %lid
  store i32 %r, ptr addrspace(1) %ptr, align 4
  ret void
}

!igc.functions = !{!0}
!IGCMetadata = !{!13}

!0 = !{ptr @test, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
!13 = !{!"ModuleMD", !14}
!14 = !{!"FuncMD", !15, !16}
!15 = !{!"FuncMDMap[0]", ptr @test}
!16 = !{!"FuncMDValue[0]", !90, !100, !226}
!90 = !{!"localOffsets"}
!100 = !{!"resAllocMD", !183, !184, !185, !186}
!183 = !{!"uavsNumType", i32 0}
!184 = !{!"srvsNumType", i32 0}
!185 = !{!"samplersNumType", i32 0}
!186 = !{!"argAllocMDList", !187, !191, !192, !193, !194, !195}
!187 = !{!"argAllocMDListVec[0]", !188, !189, !190}
!188 = !{!"type", i32 0}
!189 = !{!"extensionType", i32 -1}
!190 = !{!"indexType", i32 -1}
!191 = !{!"argAllocMDListVec[1]", !188, !189, !190}
!192 = !{!"argAllocMDListVec[2]", !188, !189, !190}
!193 = !{!"argAllocMDListVec[3]", !188, !189, !190}
!194 = !{!"argAllocMDListVec[4]", !188, !189, !190}
!195 = !{!"argAllocMDListVec[5]", !188, !189, !190}
!226 = !{!"m_OpenCLArgTypeQualifiers", !227}
!227 = !{!"m_OpenCLArgTypeQualifiersVec[0]", !""}
