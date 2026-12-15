;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================


; REQUIRES: llvm-16-plus

; RUN: igc_opt --opaque-pointers -igc-branch-to-select -S < %s 2>&1 | FileCheck %s --check-prefixes=CHECK,%if llvm-22-plus %{CHECK-DBG-RECORDS%} %else %{CHECK-DBG-INTRINSIC%}

; %latch is peeled off the loop header %outer, so %t goes stale on %latch's path.
; Debug locations reading %t become poison; the one reading %tt is kept.
define i32 @test_pad_phi_dbg_users(i32 %lane, i32 %n) !dbg !6 {
; CHECK-LABEL: define i32 @test_pad_phi_dbg_users(
; CHECK:       outer:
; CHECK-NEXT:    %t = phi i32 [ 0, %entry ]{{$}}
; CHECK-DBG-INTRINSIC-NEXT: call void @llvm.dbg.value(metadata i32 poison, metadata ![[PADVAR:[0-9]+]],
; CHECK-DBG-RECORDS-NEXT:   #dbg_value(i32 poison, ![[PADVAR:[0-9]+]],
; CHECK:       inner:
; CHECK:         %tt = phi i32
; CHECK-DBG-INTRINSIC-NEXT: call void @llvm.dbg.value(metadata i32 %tt, metadata ![[TTVAR:[0-9]+]],
; CHECK-DBG-RECORDS-NEXT:   #dbg_value(i32 %tt, ![[TTVAR:[0-9]+]],
; CHECK:       latch:
; CHECK-NOT:     br i1
; CHECK:       exit:
; CHECK-DBG-INTRINSIC-NEXT: call void @llvm.dbg.value(metadata i32 poison, metadata ![[EXITVAR:[0-9]+]],
; CHECK-DBG-RECORDS-NEXT:   #dbg_value(i32 poison, ![[EXITVAR:[0-9]+]],
; CHECK-DAG:   ![[PADVAR]] = !DILocalVariable(name: "t_in_pad"
; CHECK-DAG:   ![[EXITVAR]] = !DILocalVariable(name: "t_after_loop"
; CHECK-DAG:   ![[TTVAR]] = !DILocalVariable(name: "tt"
entry:
  br label %outer

outer:
  %t = phi i32 [ 0, %entry ], [ %tt.next, %latch ]
  call void @llvm.dbg.value(metadata i32 %t, metadata !9, metadata !DIExpression()), !dbg !11
  br label %inner

inner:
  %tt = phi i32 [ %t, %outer ], [ %tt.next, %latch ]
  call void @llvm.dbg.value(metadata i32 %tt, metadata !13, metadata !DIExpression()), !dbg !11
  %tt.next = add i32 %tt, 1
  %done = icmp sge i32 %tt.next, %n
  br i1 %done, label %exit, label %latch

latch:
  %x = xor i32 %tt.next, %lane
  %lo = and i32 %x, 3
  %c = icmp eq i32 %lo, 0
  br i1 %c, label %outer, label %inner

exit:
  call void @llvm.dbg.value(metadata i32 %t, metadata !10, metadata !DIExpression()), !dbg !11
  ret i32 %tt.next
}

declare void @llvm.dbg.value(metadata, metadata, metadata)

!llvm.dbg.cu = !{!0}
!llvm.module.flags = !{!3, !4}

!0 = distinct !DICompileUnit(language: DW_LANG_C99, file: !1, producer: "test", isOptimized: true, runtimeVersion: 0, emissionKind: FullDebug)
!1 = !DIFile(filename: "t.c", directory: "/")
!3 = !{i32 2, !"Dwarf Version", i32 4}
!4 = !{i32 2, !"Debug Info Version", i32 3}
!6 = distinct !DISubprogram(name: "test_pad_phi_dbg_users", scope: !1, file: !1, line: 1, type: !7, scopeLine: 1, spFlags: DISPFlagDefinition | DISPFlagOptimized, unit: !0)
!7 = !DISubroutineType(types: !8)
!8 = !{null}
!9 = !DILocalVariable(name: "t_in_pad", scope: !6, file: !1, line: 2, type: !12)
!10 = !DILocalVariable(name: "t_after_loop", scope: !6, file: !1, line: 3, type: !12)
!11 = !DILocation(line: 2, column: 1, scope: !6)
!12 = !DIBasicType(name: "int", size: 32, encoding: DW_ATE_signed)
!13 = !DILocalVariable(name: "tt", scope: !6, file: !1, line: 4, type: !12)
