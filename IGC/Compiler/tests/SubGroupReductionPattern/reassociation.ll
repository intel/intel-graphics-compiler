; SPDX-License-Identifier: MIT
; RUN: igc_opt -igc-subgroup-reduction-pattern -S < %s | FileCheck %s

; CHECK-LABEL: define float @strict(
; CHECK-NOT: @llvm.genx.GenISA.Wave
; CHECK: %s8 = call float @llvm.genx.GenISA.simdShuffleXor.f32(float %x, i32 8)
; CHECK-NEXT: %a = fadd float %x, %s8
; CHECK-NEXT: %s4 = call float @llvm.genx.GenISA.simdShuffleXor.f32(float %a, i32 4)
; CHECK-NEXT: %b = fadd float %a, %s4
; CHECK-NEXT: %s2 = call float @llvm.genx.GenISA.simdShuffleXor.f32(float %b, i32 2)
; CHECK-NEXT: %c = fadd float %b, %s2
; CHECK-NEXT: %s1 = call float @llvm.genx.GenISA.simdShuffleXor.f32(float %c, i32 1)
; CHECK-NEXT: %d = fadd float %c, %s1
; CHECK-NEXT: ret float %d
define float @strict(float %x) {
  %s8 = call float @llvm.genx.GenISA.simdShuffleXor.f32(float %x, i32 8)
  %a = fadd float %x, %s8
  %s4 = call float @llvm.genx.GenISA.simdShuffleXor.f32(float %a, i32 4)
  %b = fadd float %a, %s4
  %s2 = call float @llvm.genx.GenISA.simdShuffleXor.f32(float %b, i32 2)
  %c = fadd float %b, %s2
  %s1 = call float @llvm.genx.GenISA.simdShuffleXor.f32(float %c, i32 1)
  %d = fadd float %c, %s1
  ret float %d
}

; A fast neighbor cannot authorize reassociation of this multiply.
; CHECK-LABEL: define float @mixed(
; CHECK: %b = fmul contract float %a, %s1
; CHECK-NEXT: ret float %b
define float @mixed(float %x) {
  %s2 = call float @llvm.genx.GenISA.simdShuffleXor.f32(float %x, i32 2)
  %a = fmul fast float %x, %s2
  %s1 = call float @llvm.genx.GenISA.simdShuffleXor.f32(float %a, i32 1)
  %b = fmul contract float %a, %s1
  ret float %b
}

declare float @llvm.genx.GenISA.simdShuffleXor.f32(float, i32)

!igc.functions = !{!0, !1}
!0 = !{float (float)* @strict, !2}
!1 = !{float (float)* @mixed, !2}
!2 = !{!3}
!3 = !{!"function_type", i32 0}
!4 = !{!"requiredSubGroupSize", i32 32}
!5 = !{!"FuncMDMap[0]", float (float)* @strict}
!6 = !{!"FuncMDValue[0]", !4}
!7 = !{!"FuncMDMap[1]", float (float)* @mixed}
!8 = !{!"FuncMDValue[1]", !4}
!9 = !{!"FuncMD", !5, !6, !7, !8}
!10 = !{!"ModuleMD", !9}
!IGCMetadata = !{!10}
