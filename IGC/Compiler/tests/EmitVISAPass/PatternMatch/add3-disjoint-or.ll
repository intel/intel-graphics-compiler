;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; REQUIRES: regkeys
; RUN: igc_opt --opaque-pointers -ocl -simd-mode 16 -platformPtl -igc-emit-visa -regkey DumpVISAASMToConsole < %s | FileCheck %s
; RUN: igc_opt --opaque-pointers -ocl -simd-mode 16 -platformPtl -igc-emit-visa -regkey DumpVISAASMToConsole -regkey Add3SkipMask=3 < %s | FileCheck %s --check-prefix=NOPEERS
; RUN: igc_opt --opaque-pointers -ocl -simd-mode 16 -platformPtl -igc-emit-visa -regkey DumpVISAASMToConsole -regkey EnableBfn=0 < %s | FileCheck %s --check-prefix=NOBFN

; A single-use OR of non-overlapping bits can feed ADD3 on either side.
; A mask that admits bit 3 or an unbounded low operand cannot.
; CHECK: add3 (M1, 16) r1(
; CHECK: add3 (M1, 16) r2({{.*}} (-)hi({{.*}} (-)lo(
; CHECK: add (M1, 16) r3(
; CHECK: add (M1, 16) r4(
; Folding the shared sum into r6 would force its single-use OR to be emitted.
; CHECK: add3 (M1, 16) r5(
; CHECK: add (M1, 16) r6({{.*}} r5(
; Both users can fold the OR, even in different blocks.
; CHECK: add3 (M1, 16) r7(
; CHECK: add3 (M1, 16) r8(
; A single-use AND could fold into the OR through BFN. Counting the other ADD3
; user lets both consumers fold the OR away. Disabling peer counting keeps BFN.
; CHECK: add3 (M1, 16) r9(
; CHECK: add3 (M1, 16) r10(
; NOPEERS: bfn.{{.*}} same(
; NOPEERS: add (M1, 16) r9({{.*}} same(
; NOPEERS: add (M1, 16) {{.*}} (-)same(
; The single IR use of base feeds a load and a store of the offset. The load
; folds the immediate, so the offset calculation can reuse the emitted OR.
; CHECK: or (M1, 16) base(
; CHECK: add (M1, 16) offset({{.*}} base(
; CHECK: lsc_load.slm {{.*}}flat[base+0x10]
; A non-arithmetic user still needs the OR. Preserve the single-use AND inside BFN.
; CHECK: bfn.{{.*}} kept(
; CHECK: add (M1, 16) {{.*}} kept(
; Preserve BFN when folding would extend both inputs into separate blocks.
; CHECK: bfn.{{.*}} packed(
; CHECK: add (M1, 16) r14({{.*}} packed(
; CHECK: add3 (M1, 16) r15(
; CHECK: add (M1, 16) r16({{.*}} packed(
; CHECK: add3 (M1, 16) r17(
; Preserve all four saturated byte writes when the packed value feeds an add.
; CHECK-COUNT-4: max.sat (M1, 16) bytes_
; CHECK: add (M1, 16) {{.*}} bytes(
; An OR of a partial pack and a shift still folds into ADD3.
; CHECK: add3 (M1, 16) r19(
; When both operands can fold, keep the AND inside BFN in either order.
; CHECK: bfn.{{.*}} (M1, 16)
; CHECK-NEXT: add3 (M1, 16)
; CHECK: bfn.{{.*}} (M1, 16)
; CHECK-NEXT: add3 (M1, 16)
; Without BFN both folds cost the same, so keep the first candidate.
; NOBFN: shl (M1, 16) hi16(
; NOBFN-NEXT: and (M1, 16)
; NOBFN-NEXT: add (M1, 16)
; NOBFN-NEXT: add3 (M1, 16)
; NOBFN: and (M1, 16) y32(
; NOBFN-NEXT: or (M1, 16)
; NOBFN-NEXT: add3 (M1, 16)

define spir_kernel void @compute16(ptr addrspace(1) %ptr, i32 %_A, <8 x i32> %r0, <8 x i32> %payloadHeader, <3 x i32> %enqueuedLocalSize, i16 %localIdX, i16 %localIdY, i16 %localIdZ, i32 %bufferOffset) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %lane32 = zext i16 %lane to i32
  %a = xor i32 %lane32, 1001
  %b = xor i32 %lane32, 1002
  %c = xor i32 %lane32, 1003
  %hi = shl i32 %a, 3
  %lo = and i32 %b, 7
  %t1 = or i32 %hi, %lo
  %r1 = add i32 %t1, %c
  %t2 = or i32 %hi, %lo
  %r2 = sub i32 %c, %t2
  %wide = and i32 %b, 15
  %t3 = or i32 %hi, %wide
  %r3 = add i32 %c, %t3
  %t4 = or i32 %hi, %b
  %r4 = add i32 %t4, %c
  %q0 = getelementptr i32, ptr addrspace(1) %ptr, i32 0
  store i32 %r1, ptr addrspace(1) %q0, align 4
  %q1 = getelementptr i32, ptr addrspace(1) %ptr, i32 1
  store i32 %r2, ptr addrspace(1) %q1, align 4
  %q2 = getelementptr i32, ptr addrspace(1) %ptr, i32 2
  store i32 %r3, ptr addrspace(1) %q2, align 4
  %q3 = getelementptr i32, ptr addrspace(1) %ptr, i32 3
  store i32 %r4, ptr addrspace(1) %q3, align 4
  %nested = or i32 %hi, %lo
  %r5 = add i32 %nested, %c
  %r6 = add i32 %r5, 15
  %q4 = getelementptr i32, ptr addrspace(1) %ptr, i32 4
  store i32 %r6, ptr addrspace(1) %q4, align 4
  %q5 = getelementptr i32, ptr addrspace(1) %ptr, i32 5
  store i32 %r5, ptr addrspace(1) %q5, align 4
  %shared = or i32 %hi, %lo
  br label %first

first:
  %r7 = add i32 %shared, %c
  %q6 = getelementptr i32, ptr addrspace(1) %ptr, i32 6
  store i32 %r7, ptr addrspace(1) %q6, align 4
  br label %second

second:
  %r8 = add i32 %c, %shared
  %q7 = getelementptr i32, ptr addrspace(1) %ptr, i32 7
  store i32 %r8, ptr addrspace(1) %q7, align 4
  %sameLo = and i32 %b, 3
  %same = or i32 %hi, %sameLo
  %r9 = add i32 %same, %c
  %r10 = sub i32 %c, %same
  %q8 = getelementptr i32, ptr addrspace(1) %ptr, i32 8
  store i32 %r9, ptr addrspace(1) %q8, align 4
  %q9 = getelementptr i32, ptr addrspace(1) %ptr, i32 9
  store i32 %r10, ptr addrspace(1) %q9, align 4
  %base = or i32 %hi, %lo
  %offset = add i32 %base, 16
  %addr = inttoptr i32 %offset to ptr addrspace(3)
  %val = load i32, ptr addrspace(3) %addr, align 4
  %q10 = getelementptr i32, ptr addrspace(1) %ptr, i32 10
  store i32 %offset, ptr addrspace(1) %q10, align 4
  %q11 = getelementptr i32, ptr addrspace(1) %ptr, i32 11
  store i32 %val, ptr addrspace(1) %q11, align 4
  %keepLo = and i32 %b, 5
  %kept = or i32 %hi, %keepLo
  %q12 = getelementptr i32, ptr addrspace(1) %ptr, i32 12
  store i32 %kept, ptr addrspace(1) %q12, align 4
  %r13 = add i32 %kept, %c
  %q13 = getelementptr i32, ptr addrspace(1) %ptr, i32 13
  store i32 %r13, ptr addrspace(1) %q13, align 4
  %packedHi = shl i32 %a, 4
  %packedLo = and i32 %b, 15
  %packed = or i32 %packedHi, %packedLo
  ; The shared high operand is already live, so keep counting peer folds.
  %otherLo = and i32 %b, 6
  %otherPacked = or i32 %hi, %otherLo
  br label %third

third:
  %r14 = add i32 %packed, %c
  %r15 = add i32 %otherPacked, %c
  %q14 = getelementptr i32, ptr addrspace(1) %ptr, i32 14
  store i32 %r14, ptr addrspace(1) %q14, align 4
  %q15 = getelementptr i32, ptr addrspace(1) %ptr, i32 15
  store i32 %r15, ptr addrspace(1) %q15, align 4
  br label %fourth

fourth:
  %r16 = add i32 %c, %packed
  %r17 = add i32 %c, %otherPacked
  %q16 = getelementptr i32, ptr addrspace(1) %ptr, i32 16
  store i32 %r16, ptr addrspace(1) %q16, align 4
  %q17 = getelementptr i32, ptr addrspace(1) %ptr, i32 17
  store i32 %r17, ptr addrspace(1) %q17, align 4
  %cmp0 = icmp sgt i32 %a, 0
  %m0 = select i1 %cmp0, i32 %a, i32 0
  %cmpb0 = icmp slt i32 %m0, 127
  %x0 = select i1 %cmpb0, i32 %m0, i32 127
  %cmp1 = icmp sgt i32 %b, 0
  %m1 = select i1 %cmp1, i32 %b, i32 0
  %cmpb1 = icmp slt i32 %m1, 127
  %x1 = select i1 %cmpb1, i32 %m1, i32 127
  %cmp2 = icmp sgt i32 %c, 0
  %m2 = select i1 %cmp2, i32 %c, i32 0
  %cmpb2 = icmp slt i32 %m2, 127
  %x2 = select i1 %cmpb2, i32 %m2, i32 127
  %cmp3 = icmp sgt i32 %lane32, 0
  %m3 = select i1 %cmp3, i32 %lane32, i32 0
  %cmpb3 = icmp slt i32 %m3, 127
  %x3 = select i1 %cmpb3, i32 %m3, i32 127
  %y1 = shl i32 %x1, 8
  %y2 = shl i32 %x2, 16
  %y3 = shl i32 %x3, 24
  %xy = or i32 %x0, %y1
  %xyz = or i32 %xy, %y2
  %bytes = or i32 %xyz, %y3
  %r18 = add i32 %bytes, %a
  %q18 = getelementptr i32, ptr addrspace(1) %ptr, i32 18
  store i32 %r18, ptr addrspace(1) %q18, align 4
  %lowByte = and i32 %a, 255
  %midByte = shl i32 %lo, 8
  %partial = or i32 %lowByte, %midByte
  %topByte = shl i32 %b, 24
  %bits = or i32 %partial, %topByte
  %r19 = add i32 %bits, %c
  %q19 = getelementptr i32, ptr addrspace(1) %ptr, i32 19
  store i32 %r19, ptr addrspace(1) %q19, align 4
  %y16 = lshr i16 %lane, 1
  %a16 = xor i16 %lane, 17
  %b16 = xor i16 %lane, 23
  %hi16 = shl i16 %lane, 3
  %lo16 = and i16 %y16, 7
  %packed16 = or i16 %hi16, %lo16
  %sum16 = add i16 %a16, %b16
  %r20 = add i16 %packed16, %sum16
  %q20 = getelementptr i32, ptr addrspace(1) %ptr, i32 20
  store i16 %r20, ptr addrspace(1) %q20, align 2
  %y32 = lshr i32 %lane32, 1
  %lo32 = and i32 %y32, 7
  %packed32 = or i32 %hi, %lo32
  %sum32 = add i32 %a, %b
  %r21 = add i32 %sum32, %packed32
  %q21 = getelementptr i32, ptr addrspace(1) %ptr, i32 21
  store i32 %r21, ptr addrspace(1) %q21, align 4

  ; The later store needs coord, but both inputs are already available.
  ; CHECK: or (M1, 16) coord(
  ; CHECK: add3 (M1, 16) r22({{.*}} hi({{.*}} lo(
  %coord = or i32 %hi, %lo
  %r22 = add i32 %coord, %c
  %q22 = getelementptr i32, ptr addrspace(1) %ptr, i32 22
  store i32 %r22, ptr addrspace(1) %q22, align 4
  %q23 = getelementptr i32, ptr addrspace(1) %ptr, i32 23
  store i32 %coord, ptr addrspace(1) %q23, align 4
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
