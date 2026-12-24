;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
; REQUIRES: regkeys
;
; RUN: igc_opt --opaque-pointers -platformNvl -igc-emit-visa %s -regkey DumpVISAASMToConsole | FileCheck %s
; RUN: igc_opt --opaque-pointers -platformNvl -igc-emit-visa %s -regkey DumpVISAASMToConsole -regkey LscImmOffsMatch=0 | FileCheck %s --check-prefix=NOFOLD
; RUN: igc_opt --opaque-pointers -platformNvl -igc-emit-visa %s -regkey DumpVISAASMToConsole -regkey LscImmOffsMatch=3 | FileCheck %s --check-prefix=FORCE
; ------------------------------------------------
; EmitVISAPass
; ------------------------------------------------

; This test checks that CodeGenPatternMatch::MatchImmOffsetLSC folds the
; immediate of an "or" into the LSC immediate offset when the variable operand
; has no bit of the immediate set. InstCombine produces such an "or" from an
; "add" of disjoint bit fields, for example when a lane-dependent index and a
; constant offset select different bits of an SLM address. The "or" then
; computes the same address as the "add". With LscImmOffsMatch=0 no access
; has an immediate offset.

define spir_kernel void @test(ptr addrspace(1) %out0, ptr addrspace(1) %out1, <8 x i32> %r0, <8 x i32> %payloadHeader, i32 %bufferOffset, i16 %localIdX, i16 %localIdY, i16 %localIdZ) {
entry:
  %0 = zext i16 %localIdX to i32

  ; %1 uses bits 4..6 only, and 128 is bit 7: "%1 | 128" is "%1 + 128".
  %1 = and i32 %0, 112
  %2 = or i32 %1, 128
  %3 = inttoptr i32 %2 to ptr addrspace(3)
; CHECK: lsc_load.slm (M1_NM, 1)  {{V[0-9]+}}:d32t  flat[{{[A-Za-z0-9_]+}}+0x80]:a32
; NOFOLD: lsc_load.slm (M1_NM, 1)  {{V[0-9]+}}:d32t  flat[{{V[0-9]+}}]:a32
  %4 = load i32, ptr addrspace(3) %3, align 4

  ; The same with the immediate as the first operand.
  %5 = or i32 256, %1
  %6 = inttoptr i32 %5 to ptr addrspace(3)
; CHECK: lsc_load.slm (M1_NM, 1)  {{V[0-9]+}}:d32t  flat[{{[A-Za-z0-9_]+}}+0x100]:a32
; NOFOLD: lsc_load.slm (M1_NM, 1)  {{V[0-9]+}}:d32t  flat[{{V[0-9]+}}]:a32
  %7 = load i32, ptr addrspace(3) %6, align 4

  ; %8 can have bit 7 set, so "%8 | 128" is not "%8 + 128" and is not folded.
  %8 = and i32 %0, 240
  %9 = or i32 %8, 128
  %10 = inttoptr i32 %9 to ptr addrspace(3)
; CHECK: lsc_load.slm (M1_NM, 1)  {{V[0-9]+}}:d32t  flat[{{V[0-9]+}}]:a32
; NOFOLD: lsc_load.slm (M1_NM, 1)  {{V[0-9]+}}:d32t  flat[{{V[0-9]+}}]:a32
  %11 = load i32, ptr addrspace(3) %10, align 4

  ; A shift clears the low bits of the variable operand: "%12 | 16" is
  ; "%12 + 16". The store takes the same immediate offset path as the load.
  %12 = shl i32 %1, 3
  %13 = or i32 %12, 16
  %14 = inttoptr i32 %13 to ptr addrspace(3)
; CHECK: lsc_store.slm (M1_NM, 1)  flat[{{[A-Za-z0-9_]+}}+0x10]:a32  {{V[0-9]+}}:d32t
; NOFOLD: lsc_store.slm (M1_NM, 1)  flat[{{V[0-9]+}}]:a32  {{V[0-9]+}}:d32t
  store i32 %4, ptr addrspace(3) %14, align 4

  ; The shift puts the bounding AND at LLVM's depth limit. Querying the
  ; unshifted index proves bits 6 and 7 clear, but bit 5 may be set.
  %bound = and i32 %0, 63
  %x1 = xor i32 %bound, 1
  %x2 = xor i32 %x1, 2
  %x3 = xor i32 %x2, 4
  %x4 = xor i32 %x3, 8
  ; Keep the A32 base visibly nonnegative without clearing bits 6 or 7.
  %index = and i32 %x4, 1023
  %bytes = shl i32 %index, 2
  %addr = or i32 %bytes, 256
  %p = inttoptr i32 %addr to ptr addrspace(3)
; CHECK: lsc_store.slm {{.*}}flat[{{[A-Za-z0-9_]+}}+0x100]:a32
; NOFOLD: lsc_store.slm {{.*}}flat[{{[A-Za-z0-9_]+}}]:a32
  store i32 %4, ptr addrspace(3) %p, align 4

  %commuted = or i32 512, %bytes
  %pc = inttoptr i32 %commuted to ptr addrspace(3)
; CHECK: lsc_store.slm {{.*}}flat[{{[A-Za-z0-9_]+}}+0x200]:a32
; NOFOLD: lsc_store.slm {{.*}}flat[{{[A-Za-z0-9_]+}}]:a32
  store i32 %4, ptr addrspace(3) %pc, align 4

  %overlap = or i32 %bytes, 128
  %po = inttoptr i32 %overlap to ptr addrspace(3)
; CHECK: lsc_store.slm {{.*}}flat[{{[A-Za-z0-9_]+}}]:a32
  store i32 %4, ptr addrspace(3) %po, align 4

  %amount = and i32 %0, 7
  %variable = shl i32 %index, %amount
  %unknown = or i32 %variable, 256
  %pv = inttoptr i32 %unknown to ptr addrspace(3)
; CHECK: lsc_store.slm {{.*}}flat[{{[A-Za-z0-9_]+}}]:a32
  store i32 %4, ptr addrspace(3) %pv, align 1

  ; inttoptr zero-extends an i16 address and an "or" does not carry, so
  ; "%narrow | 0x8000" is "%narrow + 0x8000", not "%narrow - 0x8000".
  %narrow = trunc i32 %1 to i16
  %narrow.or = or i16 %narrow, -32768
  %narrow.ptr = inttoptr i16 %narrow.or to ptr addrspace(3)
; CHECK-NOT: -0x8000
; CHECK: lsc_load.slm (M1_NM, 1)  {{[A-Za-z0-9_]+}}:d32t  flat[{{[A-Za-z0-9_]+}}+0x8000]:a32
; NOFOLD: lsc_load.slm (M1_NM, 1)  {{[A-Za-z0-9_]+}}:d32t  flat[{{[A-Za-z0-9_]+}}]:a32
; FORCE: lsc_load.slm (M1_NM, 1)  {{[A-Za-z0-9_]+}}:d32t  flat[{{[A-Za-z0-9_]+}}+0x8000]:a32
  %narrow.ld = load i32, ptr addrspace(3) %narrow.ptr, align 4

  ; The i16 base may have the sign bit set and would be sign-extended, so it is not folded.
  %wide = shl i16 %localIdX, 4
  %wide.or = or i16 %wide, 4
  %wide.ptr = inttoptr i16 %wide.or to ptr addrspace(3)
; CHECK: lsc_load.slm (M1_NM, 1)  {{[A-Za-z0-9_]+}}:d32t  flat[{{[A-Za-z0-9_]+}}]:a32
; NOFOLD: lsc_load.slm (M1_NM, 1)  {{[A-Za-z0-9_]+}}:d32t  flat[{{[A-Za-z0-9_]+}}]:a32
; FORCE: lsc_load.slm (M1_NM, 1)  {{[A-Za-z0-9_]+}}:d32t  flat[{{[A-Za-z0-9_]+}}]:a32
  %wide.ld = load i32, ptr addrspace(3) %wide.ptr, align 4

  ; A negative i16 immediate can wrap: 16 - 32 is 0xfff0, not -16. These are not folded.
  %neg.add = add i16 %narrow, -32
  %neg.add.ptr = inttoptr i16 %neg.add to ptr addrspace(3)
; CHECK: lsc_load.slm (M1_NM, 1)  {{[A-Za-z0-9_]+}}:d32t  flat[{{[A-Za-z0-9_]+}}]:a32
; FORCE: lsc_load.slm (M1_NM, 1)  {{[A-Za-z0-9_]+}}:d32t  flat[{{[A-Za-z0-9_]+}}]:a32
  %neg.add.ld = load i32, ptr addrspace(3) %neg.add.ptr, align 4
  %neg.sub = sub i16 %narrow, 32
  %neg.sub.ptr = inttoptr i16 %neg.sub to ptr addrspace(3)
; CHECK: lsc_load.slm (M1_NM, 1)  {{[A-Za-z0-9_]+}}:d32t  flat[{{[A-Za-z0-9_]+}}]:a32
; FORCE: lsc_load.slm (M1_NM, 1)  {{[A-Za-z0-9_]+}}:d32t  flat[{{[A-Za-z0-9_]+}}]:a32
  %neg.sub.ld = load i32, ptr addrspace(3) %neg.sub.ptr, align 4

  %15 = add i32 %7, %11
  %sum0 = add i32 %15, %narrow.ld
  %sum1 = add i32 %sum0, %wide.ld
  %sum2 = add i32 %sum1, %neg.add.ld
  %sum = add i32 %sum2, %neg.sub.ld
  store i32 %sum, ptr addrspace(1) %out0
  ret void
}

!IGCMetadata = !{!0}
!igc.functions = !{!22}

!0 = !{!"ModuleMD", !1, !21}
!1 = !{!"FuncMD", !2, !3}
!2 = !{!"FuncMDMap[0]", ptr @test}
!3 = !{!"FuncMDValue[0]", !4, !17, !37}
!4 = !{!"resAllocMD", !5}
!5 = !{!"argAllocMDList", !6, !10, !11, !14, !15, !16}
!6 = !{!"argAllocMDListVec[0]", !7, !8, !9}
!7 = !{!"type", i32 0}
!8 = !{!"extensionType", i32 -1}
!9 = !{!"indexType", i32 -1}
!10 = !{!"argAllocMDListVec[1]", !7, !8, !9}
!11 = !{!"argAllocMDListVec[2]", !12, !8, !13}
!12 = !{!"type", i32 1}
!13 = !{!"indexType", i32 0}
!14 = !{!"argAllocMDListVec[3]", !7, !8, !9}
!15 = !{!"argAllocMDListVec[4]", !7, !8, !9}
!16 = !{!"argAllocMDListVec[5]", !7, !8, !9}
!17 = !{!"m_OpenCLArgTypeQualifiers", !18, !19, !20}
!18 = !{!"m_OpenCLArgTypeQualifiersVec[0]", !""}
!19 = !{!"m_OpenCLArgTypeQualifiersVec[1]", !""}
!20 = !{!"m_OpenCLArgTypeQualifiersVec[2]", !""}
!21 = !{!"isHDCFastClearShader", i1 false}
!22 = !{ptr @test, !23}
!23 = !{!24}
!24 = !{!"function_type", i32 0}
!30 = !{!"argId", i32 0}
!31 = !{!"implicitArgInfoListVec[0]", !30}
!32 = !{!"argId", i32 1}
!33 = !{!"implicitArgInfoListVec[1]", !32}
!34 = !{!"argId", i32 15}
!35 = !{!"explicitArgNum", i32 2}
!36 = !{!"implicitArgInfoListVec[2]", !34, !35}
!37 = !{!"implicitArgInfoList", !31, !33, !36}
