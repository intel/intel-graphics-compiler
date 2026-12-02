;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================


; REQUIRES: regkeys
; RUN: igc_opt --opaque-pointers -ocl -simd-mode 16 -platformbmg -igc-emit-visa -regkey DumpVISAASMToConsole < %s | FileCheck %s
; RUN: igc_opt --opaque-pointers -ocl -simd-mode 16 -platformPtl -igc-emit-visa -regkey DumpVISAASMToConsole < %s | FileCheck %s
; ------------------------------------------------
; EmitVISAPass
; ------------------------------------------------

; Test checks which neg/abs of an i16 value under a zext/sext MatchIMad folds into the modifier of the word read as W.
; The modifier applies to the word widened to 32 bits, while the i16 neg/abs wraps at 16 bits, so only the folds that
; give the same value for every i16 input are taken:
; - za: zext(-y): zext(-1) = 65535 but -(y:w) = -1: not folded, the neg is done at 16 bits and the word read as UW.
; - zb: zext(abs y): folded (|-32768| gives 32768 both ways).
; - zc: zext(-|y|): not folded.
; - sa: sext(-y): differs at y = -32768: not folded.
; - sb: sext(-y) with nsw: folded.
; - sc: sext(abs y): differs at y = -32768: not folded.
; - sd: sext(abs y) with int_min_poison: folded.
; - se: sext(-|y|): folded (-|-32768| gives -32768 both ways).
; - sf: sext(-y), y = x & 0x7fff (sign bit known zero, so y != -32768): folded.
; - sg: sext(abs y), y = x | 1 (bit 0 known one, so y != -32768): folded.
; - zd: zext(-y), y = x & 0x7fff: still not folded (known bits do not help a zext).

; CHECK: mov (M1, 16) zay(0,0)<1> (-)zay(0,0)<1;1,0>
; CHECK: mad (M1, 16) za(0,0)<1> b{{[A-z0-9_]*}}(0,0)<16;8,2> zay_{{[A-z0-9_]*}}(0,0)<1;1,0> c(0,0)<1;1,0>
; CHECK: mad (M1, 16) zb(0,0)<1> b{{[A-z0-9_]*}}(0,0)<16;8,2> (abs)zby(0,0)<1;1,0> c(0,0)<1;1,0>
; CHECK: mov (M1, 16) zcm(0,0)<1> (-abs)zcy(0,0)<1;1,0>
; CHECK: mad (M1, 16) zc(0,0)<1> b{{[A-z0-9_]*}}(0,0)<16;8,2> zcm_{{[A-z0-9_]*}}(0,0)<1;1,0> c(0,0)<1;1,0>
; CHECK: mov (M1, 16) say(0,0)<1> (-)say(0,0)<1;1,0>
; CHECK: mad (M1, 16) sa(0,0)<1> b{{[A-z0-9_]*}}(0,0)<16;8,2> say(0,0)<1;1,0> c(0,0)<1;1,0>
; CHECK: mad (M1, 16) sb(0,0)<1> b{{[A-z0-9_]*}}(0,0)<16;8,2> (-)sby(0,0)<1;1,0> c(0,0)<1;1,0>
; CHECK: mov (M1, 16) scm(0,0)<1> (abs)scy(0,0)<1;1,0>
; CHECK: mad (M1, 16) sc(0,0)<1> b{{[A-z0-9_]*}}(0,0)<16;8,2> scm(0,0)<1;1,0> c(0,0)<1;1,0>
; CHECK: mad (M1, 16) sd(0,0)<1> b{{[A-z0-9_]*}}(0,0)<16;8,2> (abs)sdy(0,0)<1;1,0> c(0,0)<1;1,0>
; CHECK: mad (M1, 16) se(0,0)<1> b{{[A-z0-9_]*}}(0,0)<16;8,2> (-abs)sey(0,0)<1;1,0> c(0,0)<1;1,0>
; CHECK: mad (M1, 16) sf(0,0)<1> b{{[A-z0-9_]*}}(0,0)<16;8,2> (-)sfy(0,0)<1;1,0> c(0,0)<1;1,0>
; CHECK: mad (M1, 16) sg(0,0)<1> b{{[A-z0-9_]*}}(0,0)<16;8,2> (abs)sgy(0,0)<1;1,0> c(0,0)<1;1,0>
; CHECK: mov (M1, 16) zdy(0,0)<1> (-)zdy(0,0)<1;1,0>
; CHECK: mad (M1, 16) zd(0,0)<1> b{{[A-z0-9_]*}}(0,0)<16;8,2> zdy_{{[A-z0-9_]*}}(0,0)<1;1,0> c(0,0)<1;1,0>

define spir_kernel void @compute16(ptr addrspace(1) %ptr, i32 %_A, <8 x i32> %r0, <8 x i32> %payloadHeader, <3 x i32> %enqueuedLocalSize, i16 %localIdX, i16 %localIdY, i16 %localIdZ, i32 %bufferOffset) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %lane32 = zext i16 %lane to i32
  %b = xor i32 %lane32, 1002
  %c = xor i32 %lane32, 1003
  %zay = xor i16 %lane, 1
  %zam = sub i16 0, %zay
  %zax = zext i16 %zam to i32
  %zap = mul i32 %zax, %b
  %za = add i32 %zap, %c
  %zby = xor i16 %lane, 2
  %zbm = call i16 @llvm.abs.i16(i16 %zby, i1 false)
  %zbx = zext i16 %zbm to i32
  %zbp = mul i32 %zbx, %b
  %zb = add i32 %zbp, %c
  %zcy = xor i16 %lane, 3
  %zcabs = call i16 @llvm.abs.i16(i16 %zcy, i1 false)
  %zcm = sub i16 0, %zcabs
  %zcx = zext i16 %zcm to i32
  %zcp = mul i32 %zcx, %b
  %zc = add i32 %zcp, %c
  %say = xor i16 %lane, 4
  %sam = sub i16 0, %say
  %sax = sext i16 %sam to i32
  %sap = mul i32 %sax, %b
  %sa = add i32 %sap, %c
  %sby = xor i16 %lane, 5
  %sbm = sub nsw i16 0, %sby
  %sbx = sext i16 %sbm to i32
  %sbp = mul i32 %sbx, %b
  %sb = add i32 %sbp, %c
  %scy = xor i16 %lane, 6
  %scm = call i16 @llvm.abs.i16(i16 %scy, i1 false)
  %scx = sext i16 %scm to i32
  %scp = mul i32 %scx, %b
  %sc = add i32 %scp, %c
  %sdy = xor i16 %lane, 7
  %sdm = call i16 @llvm.abs.i16(i16 %sdy, i1 true)
  %sdx = sext i16 %sdm to i32
  %sdp = mul i32 %sdx, %b
  %sd = add i32 %sdp, %c
  %sey = xor i16 %lane, 8
  %seabs = call i16 @llvm.abs.i16(i16 %sey, i1 false)
  %sem = sub i16 0, %seabs
  %sex = sext i16 %sem to i32
  %sep = mul i32 %sex, %b
  %se = add i32 %sep, %c
  %sfv = xor i16 %lane, 9
  %sfy = and i16 %sfv, 32767
  %sfm = sub i16 0, %sfy
  %sfx = sext i16 %sfm to i32
  %sfp = mul i32 %sfx, %b
  %sf = add i32 %sfp, %c
  %sgv = xor i16 %lane, 10
  %sgy = or i16 %sgv, 1
  %sgm = call i16 @llvm.abs.i16(i16 %sgy, i1 false)
  %sgx = sext i16 %sgm to i32
  %sgp = mul i32 %sgx, %b
  %sg = add i32 %sgp, %c
  %zdv = xor i16 %lane, 11
  %zdy = and i16 %zdv, 32767
  %zdm = sub i16 0, %zdy
  %zdx = zext i16 %zdm to i32
  %zdp = mul i32 %zdx, %b
  %zd = add i32 %zdp, %c
  %zaq = getelementptr i32, ptr addrspace(1) %ptr, i32 0
  store i32 %za, ptr addrspace(1) %zaq, align 4
  %zbq = getelementptr i32, ptr addrspace(1) %ptr, i32 1
  store i32 %zb, ptr addrspace(1) %zbq, align 4
  %zcq = getelementptr i32, ptr addrspace(1) %ptr, i32 2
  store i32 %zc, ptr addrspace(1) %zcq, align 4
  %saq = getelementptr i32, ptr addrspace(1) %ptr, i32 3
  store i32 %sa, ptr addrspace(1) %saq, align 4
  %sbq = getelementptr i32, ptr addrspace(1) %ptr, i32 4
  store i32 %sb, ptr addrspace(1) %sbq, align 4
  %scq = getelementptr i32, ptr addrspace(1) %ptr, i32 5
  store i32 %sc, ptr addrspace(1) %scq, align 4
  %sdq = getelementptr i32, ptr addrspace(1) %ptr, i32 6
  store i32 %sd, ptr addrspace(1) %sdq, align 4
  %seq = getelementptr i32, ptr addrspace(1) %ptr, i32 7
  store i32 %se, ptr addrspace(1) %seq, align 4
  %sfq = getelementptr i32, ptr addrspace(1) %ptr, i32 8
  store i32 %sf, ptr addrspace(1) %sfq, align 4
  %sgq = getelementptr i32, ptr addrspace(1) %ptr, i32 9
  store i32 %sg, ptr addrspace(1) %sgq, align 4
  %zdq = getelementptr i32, ptr addrspace(1) %ptr, i32 10
  store i32 %zd, ptr addrspace(1) %zdq, align 4
  ret void
}
declare i16 @llvm.genx.GenISA.simdLaneId() nounwind readnone
declare i16 @llvm.abs.i16(i16, i1) nounwind readnone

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
