;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; REQUIRES: regkeys
; RUN: igc_opt --opaque-pointers -ocl -simd-mode 16 -platformPtl -igc-emit-visa -regkey DumpVISAASMToConsole < %s | FileCheck %s
; RUN: igc_opt --opaque-pointers -ocl -simd-mode 16 -platformPtl -igc-emit-visa -regkey DumpVISAASMToConsole -regkey Add3SkipMask=0 < %s | FileCheck %s --check-prefix=GREEDY

; Folding the invariant expressions into their loop users would lose BFN,
; ADD3 and IMAD respectively, and make two sources live across the backedge.
; CHECK: bfn.{{.*}} packed(
; CHECK: add3 (M1, 16) sum(
; CHECK: mad (M1, 16) diff(
; CHECK-LABEL: _loop:
; CHECK: add (M1, 16) r1({{.*}} packed(
; CHECK: add (M1, 16) r2({{.*}} sum(
; CHECK: add (M1, 16) r3({{.*}} diff(
; Neither shift can fold into the plain sum. Keep the profitable ADD3.
; CHECK: add3 (M1, 16) r4(
; An immediate does not need a register across the loop, even with a foldable AND.
; CHECK: add3 (M1, 16) r5(
; GREEDY-LABEL: _loop:
; GREEDY: add3 (M1, 16) r1(
; GREEDY: add3 (M1, 16) r2(
; GREEDY: add3 (M1, 16) r3(
; GREEDY: add3 (M1, 16) r4(

define spir_kernel void @compute16(ptr addrspace(1) %ptr, i32 %_A, <8 x i32> %r0, <8 x i32> %payloadHeader, <3 x i32> %enqueuedLocalSize, i16 %localIdX, i16 %localIdY, i16 %localIdZ, i32 %bufferOffset) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %id = zext i16 %lane to i32
  %a = xor i32 %id, 1001
  %b = xor i32 %id, 1002
  %c = xor i32 %id, 1003
  %x = shl i32 %id, 2
  %lo = and i32 %x, 28
  %y = shl i32 %id, 9
  %hi = and i32 %y, 12288
  %packed = or i32 %lo, %hi
  %pair = add i32 %a, %b
  %shifted = shl i32 %c, 3
  %sum = add i32 %pair, %shifted
  %product = mul i32 %a, %b
  %other = shl i32 %c, 5
  %diff = sub i32 %product, %other
  %left = shl i32 %a, 3
  %right = shl i32 %b, 4
  %plain = add i32 %left, %right
  %masked = and i32 %a, 63
  %offset = or i32 %masked, 256
  br label %loop

loop:
  %iv = phi i32 [ 0, %entry ], [ %next, %loop ]
  %r1 = add i32 %iv, %packed
  %r2 = add i32 %iv, %sum
  %r3 = add i32 %iv, %diff
  %r4 = add i32 %iv, %plain
  %r5 = add i32 %iv, %offset
  %p = getelementptr i32, ptr addrspace(1) %ptr, i32 %iv
  store volatile i32 %r1, ptr addrspace(1) %p, align 4
  store volatile i32 %r2, ptr addrspace(1) %p, align 4
  store volatile i32 %r3, ptr addrspace(1) %p, align 4
  store volatile i32 %r4, ptr addrspace(1) %p, align 4
  store volatile i32 %r5, ptr addrspace(1) %p, align 4
  %next = add i32 %iv, 1
  %more = icmp ult i32 %next, %_A
  br i1 %more, label %loop, label %exit

exit:
  ret void
}

declare i16 @llvm.genx.GenISA.simdLaneId()

!IGCMetadata = !{!0}
!igc.functions = !{!311}

!0 = !{!"ModuleMD", !67}
!67 = !{!"FuncMD", !68, !69}
!68 = !{!"FuncMDMap[0]", ptr @compute16}
!69 = !{!"FuncMDValue[0]", !101, !149, !326}
!101 = !{!"resAllocMD", !105}
!105 = !{!"argAllocMDList", !106, !110, !111, !114, !115, !116}
!106 = !{!"argAllocMDListVec[0]", !107, !108, !109}
!107 = !{!"type", i32 0}
!108 = !{!"extensionType", i32 -1}
!109 = !{!"indexType", i32 -1}
!110 = !{!"argAllocMDListVec[1]", !107, !108, !109}
!111 = !{!"argAllocMDListVec[2]", !112, !108, !113}
!112 = !{!"type", i32 1}
!113 = !{!"indexType", i32 0}
!114 = !{!"argAllocMDListVec[3]", !107, !108, !109}
!115 = !{!"argAllocMDListVec[4]", !107, !108, !109}
!116 = !{!"argAllocMDListVec[5]", !107, !108, !109}
!149 = !{!"m_OpenCLArgTypeQualifiers", !150, !151, !152}
!150 = !{!"m_OpenCLArgTypeQualifiersVec[0]", !""}
!151 = !{!"m_OpenCLArgTypeQualifiersVec[1]", !""}
!152 = !{!"m_OpenCLArgTypeQualifiersVec[2]", !""}
!311 = !{ptr @compute16, !312}
!312 = !{!313}
!313 = !{!"function_type", i32 0}
!319 = !{!"argId", i32 0}
!320 = !{!"implicitArgInfoListVec[0]", !319}
!321 = !{!"argId", i32 1}
!322 = !{!"implicitArgInfoListVec[1]", !321}
!323 = !{!"argId", i32 15}
!324 = !{!"explicitArgNum", i32 2}
!325 = !{!"implicitArgInfoListVec[2]", !323, !324}
!326 = !{!"implicitArgInfoList", !320, !322, !325}
