;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; RUN: igc_opt --opaque-pointers -igc-shuffle-simplification -S < %s 2>&1 | FileCheck %s
; ------------------------------------------------
; GenSimplification: a vector phi whose insertelement chain starts from a
; mixed poison/undef constant vector (a ConstantVector, not an UndefValue, as
; produced by LLVM 22) must still be scalarized.
; ------------------------------------------------

; The original vector phi is not erased by the pass (only its extractelement
; users are replaced), so check the uses rather than the absence of the phi.
define void @test_phi_mixed_base(half %a, half %b, i1 %c) {
; CHECK-LABEL: @test_phi_mixed_base(
; CHECK: if.end:
; CHECK-DAG: [[P0:%.*]] = phi half [ %a, %if.then ], [ {{0xH0000|0.000000e\+00}}, %entry ]
; CHECK-DAG: [[P1:%.*]] = phi half [ %b, %if.then ], [ {{0xH0000|0.000000e\+00}}, %entry ]
; CHECK: call void @use.f16(half [[P0]])
; CHECK: call void @use.f16(half [[P1]])
; CHECK: ret void
entry:
  br i1 %c, label %if.then, label %if.end

if.then:
  %v0 = insertelement <4 x half> <half poison, half poison, half undef, half undef>, half %a, i64 0
  %v1 = insertelement <4 x half> %v0, half %b, i64 1
  br label %if.end

if.end:
  %p = phi <4 x half> [ %v1, %if.then ], [ zeroinitializer, %entry ]
  %e0 = extractelement <4 x half> %p, i64 0
  %e1 = extractelement <4 x half> %p, i64 1
  call void @use.f16(half %e0)
  call void @use.f16(half %e1)
  ret void
}

declare void @use.f16(half)

!igc.functions = !{!0}

!0 = !{ptr @test_phi_mixed_base, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
