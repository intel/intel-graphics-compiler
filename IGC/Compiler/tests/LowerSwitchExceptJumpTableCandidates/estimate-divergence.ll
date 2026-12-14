;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
; RUN: igc_opt --opaque-pointers -igc-lower-switch-except-jump-table-candidates -S %s | FileCheck %s

; Check that a switch on a value computed from a local ID or a lane ID is
; lowered, through data, private memory and the phi where a branch on such a
; value joins, and that the other switches are kept.

; CHECK-LABEL: define {{.*}} @data(
; CHECK:       switch i32 %x, label
; CHECK-NOT:   switch
define spir_kernel void @data(i32 %x, i16 %localIdX) {
entry:
  switch i32 %x, label %next [
    i32 0, label %a
    i32 1, label %b
    i32 2, label %a
    i32 3, label %b
    i32 4, label %a
    i32 5, label %b
  ]
a:
  br label %next
b:
  br label %next
next:
  %id = zext i16 %localIdX to i32
  switch i32 %id, label %exit [
    i32 0, label %c
    i32 1, label %d
    i32 2, label %c
    i32 3, label %d
    i32 4, label %c
    i32 5, label %d
  ]
c:
  br label %exit
d:
  br label %exit
exit:
  ret void
}

; CHECK-LABEL: define {{.*}} @private_memory(
; CHECK:       switch i32 %u, label
; CHECK-NOT:   switch
define spir_kernel void @private_memory(i32 %x) {
entry:
  %uniform = alloca i32, align 4
  %divergent = alloca i32, align 4
  %copy = alloca i32, align 4
  store i32 %x, ptr %uniform, align 4
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %l = zext i16 %lane to i32
  store i32 %l, ptr %divergent, align 4
  %u = load i32, ptr %uniform, align 4
  switch i32 %u, label %next [
    i32 0, label %a
    i32 1, label %b
    i32 2, label %a
    i32 3, label %b
    i32 4, label %a
    i32 5, label %b
  ]
a:
  br label %next
b:
  br label %next
next:
  call void @llvm.memcpy.p0.p0.i64(ptr %copy, ptr %divergent, i64 4, i1 false)
  %d = load i32, ptr %copy, align 4
  switch i32 %d, label %exit [
    i32 0, label %c
    i32 1, label %e
    i32 2, label %c
    i32 3, label %e
    i32 4, label %c
    i32 5, label %e
  ]
c:
  br label %exit
e:
  br label %exit
exit:
  ret void
}

; CHECK-LABEL: define {{.*}} @join(
; CHECK-NOT:   switch
define spir_kernel void @join() {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %c = icmp eq i16 %lane, 0
  br i1 %c, label %then, label %join
then:
  br label %join
join:
  %v = phi i32 [ 1, %then ], [ 2, %entry ]
  switch i32 %v, label %exit [
    i32 0, label %a
    i32 1, label %b
    i32 2, label %a
    i32 3, label %b
    i32 4, label %a
    i32 5, label %b
  ]
a:
  br label %exit
b:
  br label %exit
exit:
  ret void
}

; A value used after a loop that the channels leave in different iterations is
; not found, so its switch is kept for WIAnalysis to decide.

; CHECK-LABEL: define {{.*}} @loop_exit(
; CHECK:       switch i32 %i, label
define spir_kernel void @loop_exit() {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %l = zext i16 %lane to i32
  br label %loop
loop:
  %i = phi i32 [ 0, %entry ], [ %i.next, %loop ]
  %i.next = add i32 %i, 1
  %done = icmp eq i32 %i, %l
  br i1 %done, label %exit, label %loop
exit:
  switch i32 %i, label %end [
    i32 0, label %a
    i32 1, label %b
    i32 2, label %a
    i32 3, label %b
    i32 4, label %a
    i32 5, label %b
  ]
a:
  br label %end
b:
  br label %end
end:
  ret void
}

; Where a value equals the value of one channel, the switches on it or on a
; value computed from it are kept.

; CHECK-LABEL: define {{.*}} @first_channel(
; CHECK:       switch i32 %x, label
; CHECK:       switch i32 %half, label
define spir_kernel void @first_channel(ptr addrspace(1) %in) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %index = zext i16 %lane to i64
  %address = getelementptr i32, ptr addrspace(1) %in, i64 %index
  %x = load i32, ptr addrspace(1) %address, align 4
  %first = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %x, i32 0, i32 0)
  %eq = icmp eq i32 %x, %first
  br i1 %eq, label %sw, label %exit
sw:
  switch i32 %x, label %derived [
    i32 0, label %a
    i32 1, label %b
    i32 2, label %a
    i32 3, label %b
    i32 4, label %a
    i32 5, label %b
  ]
a:
  br label %derived
b:
  br label %derived
derived:
  %half = lshr i32 %x, 1
  switch i32 %half, label %exit [
    i32 0, label %c
    i32 1, label %d
    i32 2, label %c
    i32 3, label %d
    i32 4, label %c
    i32 5, label %d
  ]
c:
  br label %exit
d:
  br label %exit
exit:
  ret void
}

; A block read gives each channel its own value. A reduction of it has the same
; value in all channels, unless the predicate of the reduction differs.
; CHECK-LABEL: define {{.*}} @reduction(
; CHECK:       switch i32 %sum, label
; CHECK-NOT:   switch
define void @reduction(ptr addrspace(1) %p, i32 %x) {
entry:
  %read = call i32 @llvm.genx.GenISA.simdBlockRead.i32.p1(ptr addrspace(1) %p)
  %sum = call i32 @llvm.genx.GenISA.WaveAll.i32.i8.i32(i32 %read, i8 0, i1 true, i32 0)
  %pred = icmp ne i32 %read, 0
  %part = call i32 @llvm.genx.GenISA.WaveAll.i32.i8.i32(i32 %x, i8 0, i1 %pred, i32 0)
  switch i32 %sum, label %next [
    i32 0, label %a
    i32 1, label %b
    i32 2, label %a
    i32 3, label %b
  ]
a:
  br label %next
b:
  br label %next
next:
  switch i32 %read, label %next2 [
    i32 0, label %c
    i32 1, label %d
    i32 2, label %c
    i32 3, label %d
  ]
c:
  br label %next2
d:
  br label %next2
next2:
  switch i32 %part, label %exit [
    i32 0, label %e
    i32 1, label %f
    i32 2, label %e
    i32 3, label %f
  ]
e:
  br label %exit
f:
  br label %exit
exit:
  ret void
}

declare i16 @llvm.genx.GenISA.simdLaneId()
declare void @llvm.memcpy.p0.p0.i64(ptr, ptr, i64, i1)
declare i32 @llvm.genx.GenISA.simdBlockRead.i32.p1(ptr addrspace(1))
declare i32 @llvm.genx.GenISA.WaveAll.i32.i8.i32(i32, i8, i1, i32)
declare i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32, i32, i32)

!IGCMetadata = !{!0}
!igc.functions = !{!8, !10, !11, !12, !13}

!0 = !{!"ModuleMD", !1}
!1 = !{!"FuncMD", !2, !3}
!2 = !{!"FuncMDMap[0]", ptr @data}
!3 = !{!"FuncMDValue[0]", !4}
!4 = !{!"implicitArgInfoList", !5}
!5 = !{!"implicitArgInfoListVec[0]", !6}
!6 = !{!"argId", i32 8}
!7 = !{!"function_type", i32 0}
!8 = !{ptr @data, !9}
!9 = !{!7}
!10 = !{ptr @private_memory, !9}
!11 = !{ptr @join, !9}
!12 = !{ptr @loop_exit, !9}
!13 = !{ptr @first_channel, !9}
