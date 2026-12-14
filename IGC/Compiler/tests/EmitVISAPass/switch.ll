;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
; REQUIRES: regkeys
; RUN: igc_opt --opaque-pointers -platformbmg -simd-mode 16 -igc-emit-visa %s -regkey DumpVISAASMToConsole \
; RUN:   | FileCheck %s
; RUN: igc_opt --opaque-pointers -platformdg2 -simd-mode 32 -igc-emit-visa %s -regkey DumpVISAASMToConsole \
; RUN:   | FileCheck %s --check-prefix=FUSED

; Check that a uniform switch jumps through a table: the index is clamped so
; that the last entry is the default, and the entries go through one
; trampoline per destination, except for the next block. Other switches
; compare the cases in turn and jump to the default last.

; The phi move into c, which two cases reach, is emitted once.
; CHECK-LABEL: .kernel "test"
; CHECK:       mov (M1_NM, 1) {{.*}} 0x1e:d
; CHECK-NEXT:  add (M1_NM, 1) [[IDX:[A-Za-z0-9_]+]](0,0)<1> {{.*}} 0xfffffffb:d
; CHECK-NEXT:  min (M1_NM, 1) [[IDX]](0,0)<1> [[IDX]](0,0)<0;1,0> 0x6:ud
; CHECK-NEXT:  switchjmp (M1, 1) [[IDX]](0,0)<0;1,0> ([[A:_test_[0-9]+_a]], [[TB:[A-Za-z0-9_]+]], [[A]], [[TDEF:[A-Za-z0-9_]+]], [[TC:[A-Za-z0-9_]+]], [[TC]], [[TDEF]])
; CHECK:       [[TDEF]]:
; CHECK-NEXT:  goto (M1, 1) _test_{{[0-9]+}}_def
; CHECK:       [[TB]]:
; CHECK-NEXT:  goto (M1, 1) _test_{{[0-9]+}}_b
; CHECK:       [[TC]]:
; CHECK-NEXT:  goto (M1, 1) _test_{{[0-9]+}}_exit
; CHECK:       [[A]]:

; An i8 condition is zero-extended, so 127 and -128 (128) are next to each other.
; CHECK-LABEL: .kernel "test_i8"
; CHECK:       .decl [[N:[A-Za-z0-9_]+]] v_type=G type=ub num_elts=1 alias=<n, 0>
; CHECK:       add (M1_NM, 1) [[IDX8:[A-Za-z0-9_]+]](0,0)<1> [[N]](0,0)<0;1,0> 0xffffff81:d
; CHECK-NEXT:  min (M1_NM, 1) [[IDX8]](0,0)<1> [[IDX8]](0,0)<0;1,0> 0x2:ud
; CHECK-NEXT:  switchjmp (M1, 1) [[IDX8]](0,0)<0;1,0>

; A table whose lowest case is at most 4 starts at 0, without the add.
; CHECK-LABEL: .kernel "test_low"
; CHECK-NOT:   add (M1_NM
; CHECK:       min (M1_NM, 1) [[IDXL:[A-Za-z0-9_]+]](0,0)<1> {{.*}} 0x6:ud
; CHECK-NEXT:  switchjmp (M1, 1) [[IDXL]](0,0)<0;1,0> ([[TDEFL:[A-Za-z0-9_]+]], [[TDEFL]], [[TDEFL]], [[TDEFL]], _test_low_{{[0-9]+}}_a, [[TBL:[A-Za-z0-9_]+]], [[TDEFL]])

; A switch on a non-uniform value compares the cases.
; CHECK-LABEL: .kernel "test_lane"
; CHECK-NOT:   switchjmp
; CHECK:       cmp.eq (M1, 16) [[P0:P[0-9]+]] [[LANE:[A-Za-z0-9_]+]](0,0)<1;1,0> 0x0:w
; CHECK-NEXT:  ([[P0]]) goto (M1, 16) _test_lane_{{[0-9]+}}_a
; CHECK-NEXT:  cmp.eq (M1, 16) [[P1:P[0-9]+]] [[LANE]](0,0)<1;1,0> 0x1:w
; CHECK-NEXT:  ([[P1]]) goto (M1, 16) _test_lane_{{[0-9]+}}_b
; CHECK-NEXT:  goto (M1, 1) _test_lane_{{[0-9]+}}_def
; CHECK-NOT:   switchjmp

; With fused EUs a uniform switch compares the cases too. A SIMD32 shader
; emitted as two SIMD16 halves compares both halves.
; FUSED-NOT:   switchjmp
; FUSED:       cmp.eq (M1, 16) [[P:P[0-9]+]] {{.*}} 0x5:d
; FUSED-NEXT:  cmp.eq (M5, 16) [[P]] {{.*}} 0x5:d
; FUSED-NEXT:  ([[P]]) goto (M1, 32) _test_{{[0-9]+}}_a
; FUSED-NOT:   switchjmp

define spir_kernel void @test(ptr addrspace(1) %out, i32 %t) {
entry:
  switch i32 %t, label %def [
    i32 5, label %a
    i32 6, label %b
    i32 7, label %a
    i32 9, label %c
    i32 10, label %c
  ]

a:
  br label %exit

b:
  br label %exit

c:
  %vc = phi i32 [ 30, %entry ], [ 30, %entry ]
  br label %exit

def:
  br label %exit

exit:
  %v = phi i32 [ 10, %a ], [ 20, %b ], [ %vc, %c ], [ -1, %def ]
  store i32 %v, ptr addrspace(1) %out, align 4
  ret void
}

define spir_kernel void @test_i8(ptr addrspace(1) %out, i8 %n) {
entry:
  switch i8 %n, label %def [
    i8 127, label %a
    i8 -128, label %b
  ]

a:
  br label %exit

b:
  br label %exit

def:
  br label %exit

exit:
  %v = phi i32 [ 10, %a ], [ 20, %b ], [ -1, %def ]
  store i32 %v, ptr addrspace(1) %out, align 4
  ret void
}

define spir_kernel void @test_low(ptr addrspace(1) %out, i32 %t) {
entry:
  switch i32 %t, label %def [
    i32 4, label %a
    i32 5, label %b
  ]

a:
  br label %exit

b:
  br label %exit

def:
  br label %exit

exit:
  %v = phi i32 [ 10, %a ], [ 20, %b ], [ -1, %def ]
  store i32 %v, ptr addrspace(1) %out, align 4
  ret void
}

define spir_kernel void @test_lane(ptr addrspace(1) %out, i32 %t) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  switch i16 %lane, label %def [
    i16 0, label %a
    i16 1, label %b
  ]

a:
  br label %exit

b:
  br label %exit

def:
  br label %exit

exit:
  %v = phi i32 [ 10, %a ], [ 20, %b ], [ -1, %def ]
  store i32 %v, ptr addrspace(1) %out, align 4
  ret void
}

declare i16 @llvm.genx.GenISA.simdLaneId()

!igc.functions = !{!0, !1, !2, !3}
!0 = !{ptr @test, !4}
!1 = !{ptr @test_i8, !4}
!2 = !{ptr @test_low, !4}
!3 = !{ptr @test_lane, !4}
!4 = !{!{!"function_type", i32 0}}

!IGCMetadata = !{!5}
!5 = !{!"ModuleMD", !6}
!6 = !{!"FuncMD", !7, !8, !9, !10, !11, !12, !13, !14}
!7 = !{!"FuncMDMap[0]", ptr @test}
!8 = !{!"FuncMDValue[0]", !15}
!9 = !{!"FuncMDMap[1]", ptr @test_i8}
!10 = !{!"FuncMDValue[1]", !15}
!11 = !{!"FuncMDMap[2]", ptr @test_low}
!12 = !{!"FuncMDValue[2]", !15}
!13 = !{!"FuncMDMap[3]", ptr @test_lane}
!14 = !{!"FuncMDValue[3]", !15}
!15 = !{!"resAllocMD", !16}
!16 = !{!"argAllocMDList", !17, !18}
!17 = !{!"argAllocMDListVec[0]", !{!"type", i32 0}}
!18 = !{!"argAllocMDListVec[1]", !{!"type", i32 0}}
