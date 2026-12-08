;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
; Test static function frequency propagation in GenerateFrequencyData.
;
; REQUIRES: regkeys
; RUN: igc_opt --opaque-pointers --regkey PrintStaticProfileGuidedSpillCostAnalysis=0x2 -igc-generate-frequency-data -disable-output 2>&1 < %s | FileCheck %s --match-full-lines

; Each call site contributes its caller's full count, independent of branch heuristics.
; CHECK: kernel Freq: 10.0
; CHECK: foo Freq: 20.0
; CHECK: bar Freq: 10.0
; Both internal SCC edges use the counts before the update: rec_a = 10, rec_b = 0.
; CHECK: rec_a Freq: 10.0
; CHECK: rec_b Freq: 10.0
; leaf receives 20 from foo, 10 from bar and the updated 10 from rec_b.
; CHECK: leaf Freq: 40.0

define spir_kernel void @kernel() {
entry:
  call void @foo()
  call void @foo()
  call void @bar()
  call void @rec_a()
  ret void
}

define internal void @foo() {
entry:
  call void @leaf()
  ret void
}

define internal void @bar() {
entry:
  call void @leaf()
  ret void
}

define internal void @rec_a() {
entry:
  call void @rec_b()
  ret void
}

define internal void @rec_b() {
entry:
  call void @rec_a()
  call void @leaf()
  ret void
}

define internal void @leaf() {
entry:
  ret void
}
