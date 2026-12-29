;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; RUN: %opt_new_pm_opaque -passes='FunctionGroupLegalization,GenXGroupBaling,print<GenXGroupBaling>' \
; RUN: -march=genx64 -mcpu=Xe2 -mtriple=spir64-unknown-unknown -disable-output < %s 2>&1 | FileCheck %s
; RUN: %opt_new_pm_opaque -passes='FunctionGroupLegalization,GenXGroupBaling<analysis>,print<GenXGroupBaling>' \
; RUN: -march=genx64 -mcpu=Xe2 -mtriple=spir64-unknown-unknown -disable-output < %s 2>&1 | FileCheck %s
; RUN: %opt_new_pm_opaque -passes='FunctionGroupLegalization,GenXGroupBaling<analysis>,print<GenXNumbering>' \
; RUN: -march=genx64 -mcpu=Xe2 -mtriple=spir64-unknown-unknown -disable-output < %s 2>&1 | FileCheck %s --check-prefix=NUMBERING

; CHECK: Dump of <GenX instruction baling analysis for a function group> for FunctionGroup: K --start
; CHECK-NEXT: GenXBaling dump start
; CHECK-NEXT: bales in function: K:
; CHECK-NEXT: %r = call <8 x i32> @llvm.genx.rdregioni{{.*}}: rdregion
; CHECK-NEXT: %a = add <8 x i32> %r, {{.*}}: maininst 0
; CHECK-NEXT: GenXBaling dump end
; CHECK-NEXT: Dump of <GenX instruction baling analysis for a function group> for FunctionGroup: K --end

; NUMBERING: Dump of <GenX numbering> for FunctionGroup: K --start
; NUMBERING-NEXT: GenXNumbering for FunctionGroup K
; NUMBERING-EMPTY:
; NUMBERING-NEXT: 1 :
; NUMBERING-NEXT: 4 %r = call <8 x i32> @llvm.genx.rdregioni
; NUMBERING-NEXT: 6 %a = add <8 x i32> %r,
; NUMBERING-NEXT: 8 call void @llvm.genx.oword.st.v8i32
; NUMBERING-NEXT: 9 ret void

declare <8 x i32> @llvm.genx.rdregioni.v8i32.v16i32.i16(<16 x i32>, i32, i32, i32, i16, i32)
declare void @llvm.genx.oword.st.v8i32(i32, i32, <8 x i32>)

define dllexport spir_kernel void @K(<16 x i32> %x) #0 {
  %r = call <8 x i32> @llvm.genx.rdregioni.v8i32.v16i32.i16(<16 x i32> %x, i32 8, i32 8, i32 1, i16 32, i32 undef)
  %a = add <8 x i32> %r, <i32 1, i32 1, i32 1, i32 1, i32 1, i32 1, i32 1, i32 1>
  call void @llvm.genx.oword.st.v8i32(i32 0, i32 0, <8 x i32> %a)
  ret void
}

attributes #0 = { "CMGenxMain" }
