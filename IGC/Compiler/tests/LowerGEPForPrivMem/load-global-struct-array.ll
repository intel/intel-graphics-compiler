;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2025 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; RUN: igc_opt --opaque-pointers -igc-priv-mem-to-reg -S < %s 2>&1 | FileCheck %s --check-prefixes=CHECK,FP64
; RUN: igc_opt --opaque-pointers --platformdg2 -igc-priv-mem-to-reg -S < %s 2>&1 | FileCheck %s --check-prefixes=CHECK,NOFP64

; The array is nested in a one-element struct. A <2 x i32> load at the byte
; offset of element 16 covers that whole double lane, so it is not a mismatch:
; the alloca is promoted and the load becomes a bitcast of the lane.
; DG2 has no FP64, so double is not a native type and the alloca is not promoted.

%g = type { [17 x double] }

define void @test() {
; CHECK-LABEL: @test(
; FP64: [[A:%.*]] = alloca <17 x double>, align 256
; FP64: [[V:%.*]] = load <17 x double>, ptr [[A]], align 256
; FP64: [[E:%.*]] = extractelement <17 x double> [[V]], i32 16
; FP64: bitcast double [[E]] to i64
; FP64: bitcast i64 {{%.*}} to <2 x i32>
; NOFP64: alloca %g, align 8
; NOFP64: getelementptr i8, ptr %a, i32 128
; NOFP64: load <2 x i32>, ptr %b, align 8
; CHECK: ret void

  %a = alloca %g, align 8, !uniform !4
  %b = getelementptr i8, ptr %a, i32 128
  %c = load <2 x i32>, ptr %b, align 8
  ret void
}

!igc.functions = !{!0}

!0 = !{ptr @test, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
!4 = !{i1 true}
