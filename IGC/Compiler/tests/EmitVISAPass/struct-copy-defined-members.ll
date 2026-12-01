;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; REQUIRES: regkeys
; RUN: igc_opt --opaque-pointers -GenXCodeGenModule -platformbmg -igc-emit-visa %s -simd-mode 16 -regkey DumpVISAASMToConsole=1 | FileCheck %s

; Members copied when the result of insertvalue or select is not coalesced
; with its source. Each old struct is used after the new one is defined to
; keep them in separate variables.

target datalayout = "e-p:32:32:32-p1:64:64:64-p2:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f16:16:16-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-a0:0:32-n8:16:32-S32"

%struct.Trio = type { i32, i32, i32 }

; zeroinitializer base: the zero member 0 is copied.
; CHECK-LABEL: .function "bases_2"
; CHECK:       lifetime.start
; CHECK-NEXT:  mov (M1, 16) [[Z1:StructV_[0-9]+v]](0,0)<1> [[Z0:StructV_[0-9]+v]](0,0)<1;1,0>
; CHECK-NEXT:  mov (M1, 16) [[Z1]](1,0)<1> [[Z0]](1,0)<1;1,0>
; CHECK-NEXT:  mov (M1, 16) [[Z1]](2,0)<1> y_0v(0,0)<1;1,0>

; poison base: only member 1 is copied, member 2 is undef.
; CHECK:       lifetime.start
; CHECK-NEXT:  mov (M1, 16) [[U2:StructV_[0-9]+v]](1,0)<1> [[U1:StructV_[0-9]+v]](1,0)<1;1,0>
; CHECK-NEXT:  mov (M1, 16) [[U2]](0,0)<1> y_0v(0,0)<1;1,0>
; CHECK-NEXT:  mov (M1, 16) u1_e0(0,0)<1> [[U1]](0,0)<1;1,0>

; Constant base with an undef member: only member 0 is copied.
; CHECK:       lifetime.start
; CHECK-NEXT:  mov (M1, 16) [[C1:StructV_[0-9]+v]](0,0)<1> [[C0:StructV_[0-9]+v]](0,0)<1;1,0>
; CHECK-NEXT:  mov (M1, 16) [[C1]](1,0)<1> y_0v(0,0)<1;1,0>
; CHECK-NEXT:  mov (M1, 16) c0_e1(0,0)<1> [[C0]](1,0)<1;1,0>

; Struct arguments: all members are copied.
; CHECK-LABEL: .function "args_1"
; CHECK:       lifetime.start
; CHECK-NEXT:  mov (M1, 16) [[INS:StructV_[0-9]+v]](0,0)<1> t0_0v(0,0)<1;1,0>
; CHECK-NEXT:  mov (M1, 16) [[INS]](1,0)<1> t0_0v(1,0)<1;1,0>
; CHECK-NEXT:  mov (M1, 16) [[INS]](2,0)<1> v(0,0)<1;1,0>
; CHECK:       lifetime.start
; CHECK-NEXT:  ([[P:P[0-9]+]]) mov (M1, 16) [[SEL:StructV_[0-9]+v]](0,0)<1> t0_0v(0,0)<1;1,0>
; CHECK-NEXT:  ([[P]]) mov (M1, 16) [[SEL]](1,0)<1> t0_0v(1,0)<1;1,0>
; CHECK-NEXT:  ([[P]]) mov (M1, 16) [[SEL]](2,0)<1> t0_0v(2,0)<1;1,0>
; CHECK-NEXT:  (![[P]]) mov (M1, 16) [[SEL]](0,0)<1> t1_0v(0,0)<1;1,0>
; CHECK-NEXT:  (![[P]]) mov (M1, 16) [[SEL]](1,0)<1> t1_0v(1,0)<1;1,0>
; CHECK-NEXT:  (![[P]]) mov (M1, 16) [[SEL]](2,0)<1> t1_0v(2,0)<1;1,0>

define internal spir_func i32 @args(%struct.Trio %t0, %struct.Trio %t1, i1 %c, i32 %v) #0 {
entry:
  %ins = insertvalue %struct.Trio %t0, i32 %v, 2
  %sel = select i1 %c, %struct.Trio %t0, %struct.Trio %t1
  %ins.e0 = extractvalue %struct.Trio %ins, 0
  %sel.e0 = extractvalue %struct.Trio %sel, 0
  %r = add i32 %ins.e0, %sel.e0
  ret i32 %r
}

define internal spir_func i32 @bases(i32 %x, i32 %y) #0 {
entry:
  %z0 = insertvalue %struct.Trio zeroinitializer, i32 %x, 1
  %z1 = insertvalue %struct.Trio %z0, i32 %y, 2
  %z0.e0 = extractvalue %struct.Trio %z0, 0
  %z1.e0 = extractvalue %struct.Trio %z1, 0

  %u0 = insertvalue %struct.Trio poison, i32 %x, 0
  %u1 = insertvalue %struct.Trio %u0, i32 %x, 1
  %u2 = insertvalue %struct.Trio %u1, i32 %y, 0
  %u1.e0 = extractvalue %struct.Trio %u1, 0
  %u2.e0 = extractvalue %struct.Trio %u2, 0

  %c0 = insertvalue %struct.Trio { i32 7, i32 undef, i32 undef }, i32 %x, 1
  %c1 = insertvalue %struct.Trio %c0, i32 %y, 1
  %c0.e1 = extractvalue %struct.Trio %c0, 1
  %c1.e0 = extractvalue %struct.Trio %c1, 0

  %s0 = add i32 %z0.e0, %z1.e0
  %s1 = add i32 %u1.e0, %u2.e0
  %s2 = add i32 %c0.e1, %c1.e0
  %s3 = add i32 %s0, %s1
  %s4 = add i32 %s3, %s2
  ret i32 %s4
}

define void @entry(<8 x i32> %r0, i32 %x, i32 %y) {
entry:
  %t0 = insertvalue %struct.Trio zeroinitializer, i32 %x, 0
  %t1 = insertvalue %struct.Trio zeroinitializer, i32 %y, 0
  %c = icmp ne i32 %x, %y
  %a = call spir_func i32 @args(%struct.Trio %t0, %struct.Trio %t1, i1 %c, i32 %x)
  %b = call spir_func i32 @bases(i32 %x, i32 %y)
  ret void
}

attributes #0 = { noinline }

!igc.functions = !{!0, !3, !6}
!0 = !{ptr @entry, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
!3 = !{ptr @args, !4}
!4 = !{!5}
!5 = !{!"function_type", i32 2}
!6 = !{ptr @bases, !4}
