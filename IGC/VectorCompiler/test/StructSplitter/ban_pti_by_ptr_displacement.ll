;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2021-2025 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; RUN: %opt_typed_ptrs %use_old_pass_manager% -GenXStructSplitter -vc-struct-splitting=1 -march=genx64 -mcpu=XeLPG -S < %s | FileCheck %s --check-prefixes=CHECK,CHECK-TYPED-PTRS
; RUN: %opt_new_pm_typed -passes=GenXStructSplitter -vc-struct-splitting=1 -march=genx64 -mcpu=XeLPG -S < %s | FileCheck %s --check-prefixes=CHECK,CHECK-TYPED-PTRS
; RUN: %opt_opaque_ptrs %use_old_pass_manager% -GenXStructSplitter -vc-struct-splitting=1 -march=genx64 -mcpu=XeLPG -S < %s | FileCheck %s --check-prefixes=CHECK,CHECK-OPAQUE-PTRS
; RUN: %opt_new_pm_opaque -passes=GenXStructSplitter -vc-struct-splitting=1 -march=genx64 -mcpu=XeLPG -S < %s | FileCheck %s --check-prefixes=CHECK,CHECK-OPAQUE-PTRS
; RUN: %opt_new_pm_opaque -passes='function(require<scalar-evolution>),GenXStructSplitter' -debug-pass-manager -vc-struct-splitting=1 -march=genx64 -mcpu=XeLPG -disable-output < %s 2>&1 | FileCheck %s --check-prefix=INVALIDATE

; A failed split still changes the IR, so the analyses must be invalidated.
; INVALIDATE: Running pass: GenXStructSplitterPass
; INVALIDATE: Invalidating analysis: InnerAnalysisManagerProxy{{.*}} on [module]

; CHECK-LABEL: main
; CHECK:       %[[A:[^ ]+]] = alloca %A, align 4
; CHECK-TYPED-PTRS-NEXT:  %[[PTRA:[^ ]+]] = ptrtoint %A* %[[A]] to i64
; CHECK-OPAQUE-PTRS-NEXT:  %[[PTRA:[^ ]+]] = ptrtoint ptr %[[A]] to i64
; CHECK-NEXT:  %[[ADD:[^ ]+]] = add i64 8, %[[PTRA]]

%A = type {i32, i32, float}

; Function Attrs: noinline norecurse nounwind optnone uwtable
define dllexport spir_kernel void @main() #1 {
entry:
  %a = alloca %A, align 4
  %ptrA = ptrtoint %A* %a to i64
  %add = add i64 8, %ptrA       ; prohibited as %add points to float

  ret void
}
