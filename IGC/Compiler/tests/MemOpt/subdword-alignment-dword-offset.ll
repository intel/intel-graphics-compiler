;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; REQUIRES: regkeys
; RUN: igc_opt --opaque-pointers -platformbmg --igc-memopt --regkey=EnableSubDWordMergeAlignmentCheck=0 -S %s | FileCheck %s --check-prefixes=CHECK,DISABLED
; RUN: igc_opt --opaque-pointers -platformbmg --igc-memopt --regkey=EnableSubDWordMergeAlignmentCheck=1 -S %s | FileCheck %s --check-prefixes=CHECK,ENABLED

; Sub-DWORD merges that are not profitable by message count are still done when
; the first (lowest address) load or store is a uniform base plus an offset that
; is a multiple of 4.

target datalayout = "e-p:64:64:64-i16:16:16-i32:32:32-n8:16:32"
target triple = "spir64-unknown-unknown"

%struct.q8 = type { <2 x half>, [32 x i8] }   ; 36 bytes
%struct.hdr = type { i32, i16, i16 }          ; 8 bytes
%struct.odd = type { i16, i16, i16 }          ; 6 bytes

; Offset 4 * lane from a uniform base: merge.
; CHECK-LABEL: define i16 @words2_dword_offset(
; CHECK: load <2 x i16>, ptr addrspace(1) %src, align 2
; CHECK-NOT: load i16
; CHECK: ret i16
define i16 @words2_dword_offset(ptr addrspace(1) %base) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %index = zext i16 %lane to i64
  %src = getelementptr i32, ptr addrspace(1) %base, i64 %index
  %next = getelementptr i16, ptr addrspace(1) %src, i64 1
  %a = load i16, ptr addrspace(1) %src, align 2
  %b = load i16, ptr addrspace(1) %next, align 2
  %sum = add i16 %a, %b
  ret i16 %sum
}

; 4 x i16 (8 bytes, 2 messages) at offset 8 * lane: merge.
; CHECK-LABEL: define i16 @words4_dword_offset(
; CHECK: load <4 x i16>, ptr addrspace(1) %src, align 2
; CHECK-NOT: load i16
; CHECK: ret i16
define i16 @words4_dword_offset(ptr addrspace(1) %base) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %index = zext i16 %lane to i64
  %offset = shl i64 %index, 2
  %src = getelementptr i16, ptr addrspace(1) %base, i64 %offset
  %p1 = getelementptr i16, ptr addrspace(1) %src, i64 1
  %p2 = getelementptr i16, ptr addrspace(1) %src, i64 2
  %p3 = getelementptr i16, ptr addrspace(1) %src, i64 3
  %a = load i16, ptr addrspace(1) %src, align 2
  %b = load i16, ptr addrspace(1) %p1, align 2
  %c = load i16, ptr addrspace(1) %p2, align 2
  %d = load i16, ptr addrspace(1) %p3, align 2
  %ab = add i16 %a, %b
  %cd = add i16 %c, %d
  %s = add i16 %ab, %cd
  ret i16 %s
}

; Offset 2 * lane: lanes mix aligned and misaligned addresses, block.
; CHECK-LABEL: define i16 @words2_word_offset(
; DISABLED: load <2 x i16>, ptr addrspace(1) %src, align 2
; ENABLED-NOT: load <2 x i16>
; ENABLED: load i16, ptr addrspace(1) %src, align 2
; ENABLED: load i16, ptr addrspace(1) %next, align 2
; CHECK: ret i16
define i16 @words2_word_offset(ptr addrspace(1) %base) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %index = zext i16 %lane to i64
  %src = getelementptr i16, ptr addrspace(1) %base, i64 %index
  %next = getelementptr i16, ptr addrspace(1) %src, i64 1
  %a = load i16, ptr addrspace(1) %src, align 2
  %b = load i16, ptr addrspace(1) %next, align 2
  %sum = add i16 %a, %b
  ret i16 %sum
}

; Offset 4 * lane + 2: the first load is at a non-DWORD offset, block.
; CHECK-LABEL: define i16 @words2_dword_plus_2(
; DISABLED: load <2 x i16>, ptr addrspace(1) %src, align 2
; ENABLED-NOT: load <2 x i16>
; ENABLED: load i16, ptr addrspace(1) %src, align 2
; ENABLED: load i16, ptr addrspace(1) %next, align 2
; CHECK: ret i16
define i16 @words2_dword_plus_2(ptr addrspace(1) %base) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %index = zext i16 %lane to i64
  %row = getelementptr i32, ptr addrspace(1) %base, i64 %index
  %src = getelementptr i8, ptr addrspace(1) %row, i64 2
  %next = getelementptr i16, ptr addrspace(1) %src, i64 1
  %a = load i16, ptr addrspace(1) %src, align 2
  %b = load i16, ptr addrspace(1) %next, align 2
  %sum = add i16 %a, %b
  ret i16 %sum
}

; Known bits through zext/and/shl: offset is ((lane << 2) & 4) << 2, i.e. 0 or 16, merge.
; CHECK-LABEL: define i16 @words2_known_bits(
; CHECK: load <2 x i16>, ptr addrspace(1) %src, align 2
; CHECK-NOT: load i16
; CHECK: ret i16
define i16 @words2_known_bits(ptr addrspace(1) %base) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %l4 = shl i16 %lane, 2
  %bit = and i16 %l4, 4
  %ext = zext i16 %bit to i64
  %offset = shl i64 %ext, 2
  %src = getelementptr i8, ptr addrspace(1) %base, i64 %offset
  %next = getelementptr i8, ptr addrspace(1) %src, i64 2
  %a = load i16, ptr addrspace(1) %src, align 2
  %b = load i16, ptr addrspace(1) %next, align 2
  %sum = add i16 %a, %b
  ret i16 %sum
}

; Array of 36-byte structs, field 0: offset 36 * lane, merge.
; CHECK-LABEL: define half @halves_struct_stride36(
; CHECK: load <2 x half>, ptr addrspace(1) %src, align 2
; CHECK-NOT: load half
; CHECK: ret half
define half @halves_struct_stride36(ptr addrspace(1) %base) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %index = zext i16 %lane to i64
  %src = getelementptr %struct.q8, ptr addrspace(1) %base, i64 %index
  %next = getelementptr half, ptr addrspace(1) %src, i64 1
  %a = load half, ptr addrspace(1) %src, align 2
  %b = load half, ptr addrspace(1) %next, align 2
  %sum = fadd half %a, %b
  ret half %sum
}

; Struct field at offset 4 in an 8-byte struct: offset 8 * lane + 4, merge.
; CHECK-LABEL: define i16 @words2_struct_field4(
; CHECK: load <2 x i16>, ptr addrspace(1) %src, align 2
; CHECK-NOT: load i16
; CHECK: ret i16
define i16 @words2_struct_field4(ptr addrspace(1) %base) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %index = zext i16 %lane to i64
  %src = getelementptr %struct.hdr, ptr addrspace(1) %base, i64 %index, i32 1
  %next = getelementptr %struct.hdr, ptr addrspace(1) %base, i64 %index, i32 2
  %a = load i16, ptr addrspace(1) %src, align 2
  %b = load i16, ptr addrspace(1) %next, align 2
  %sum = add i16 %a, %b
  ret i16 %sum
}

; Struct field at offset 2 in a 6-byte struct: offset 6 * lane + 2, block.
; CHECK-LABEL: define i16 @words2_struct_field2(
; DISABLED: load <2 x i16>, ptr addrspace(1) %src, align 2
; ENABLED-NOT: load <2 x i16>
; ENABLED: load i16, ptr addrspace(1) %src, align 2
; ENABLED: load i16, ptr addrspace(1) %next, align 2
; CHECK: ret i16
define i16 @words2_struct_field2(ptr addrspace(1) %base) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %index = zext i16 %lane to i64
  %src = getelementptr %struct.odd, ptr addrspace(1) %base, i64 %index, i32 1
  %next = getelementptr %struct.odd, ptr addrspace(1) %base, i64 %index, i32 2
  %a = load i16, ptr addrspace(1) %src, align 2
  %b = load i16, ptr addrspace(1) %next, align 2
  %sum = add i16 %a, %b
  ret i16 %sum
}

; The base is not uniform (one pointer per lane), so the base alignment can
; differ between lanes, block.
; CHECK-LABEL: define i16 @words2_nonuniform_base(
; DISABLED: load <2 x i16>, ptr addrspace(1) %src, align 2
; ENABLED-NOT: load <2 x i16>
; ENABLED: load i16, ptr addrspace(1) %src, align 2
; ENABLED: load i16, ptr addrspace(1) %next, align 2
; CHECK: ret i16
define i16 @words2_nonuniform_base(ptr addrspace(1) %ptrs) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %index = zext i16 %lane to i64
  %slot = getelementptr ptr addrspace(1), ptr addrspace(1) %ptrs, i64 %index
  %src = load ptr addrspace(1), ptr addrspace(1) %slot, align 8
  %next = getelementptr i16, ptr addrspace(1) %src, i64 1
  %a = load i16, ptr addrspace(1) %src, align 2
  %b = load i16, ptr addrspace(1) %next, align 2
  %sum = add i16 %a, %b
  ret i16 %sum
}

; Predicated loads at offset 4 * lane: merge.
; CHECK-LABEL: define i16 @predicated_dword_offset(
; CHECK-NOT: call i16 @llvm.genx.GenISA.PredicatedLoad
; CHECK: call <2 x i16> @llvm.genx.GenISA.PredicatedLoad.v2i16.p1.v2i16(ptr addrspace(1) %src, i64 2, i1 %pred, <2 x i16> zeroinitializer)
; CHECK-NOT: PredicatedLoad
; CHECK: ret i16
define i16 @predicated_dword_offset(ptr addrspace(1) %base, i1 %pred) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %index = zext i16 %lane to i64
  %src = getelementptr i32, ptr addrspace(1) %base, i64 %index
  %next = getelementptr i16, ptr addrspace(1) %src, i64 1
  %a = call i16 @llvm.genx.GenISA.PredicatedLoad.i16.p1.i16(ptr addrspace(1) %src, i64 2, i1 %pred, i16 0)
  %b = call i16 @llvm.genx.GenISA.PredicatedLoad.i16.p1.i16(ptr addrspace(1) %next, i64 2, i1 %pred, i16 0)
  %sum = add i16 %a, %b
  ret i16 %sum
}

; Stores: offset 4 * lane, merge.
; CHECK-LABEL: define void @store_words2_dword_offset(
; CHECK: store <2 x i16> {{.*}}, ptr addrspace(1) %dst, align 2
; CHECK-NOT: store i16
; CHECK: ret void
define void @store_words2_dword_offset(ptr addrspace(1) %base, i16 %a, i16 %b) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %index = zext i16 %lane to i64
  %dst = getelementptr i32, ptr addrspace(1) %base, i64 %index
  %next = getelementptr i16, ptr addrspace(1) %dst, i64 1
  store i16 %a, ptr addrspace(1) %dst, align 2
  store i16 %b, ptr addrspace(1) %next, align 2
  ret void
}

; Stores: offset 2 * lane, still block.
; CHECK-LABEL: define void @store_words2_word_offset(
; DISABLED: store <2 x i16> {{.*}}, ptr addrspace(1) %dst, align 2
; ENABLED-NOT: store <2 x i16>
; ENABLED: store i16 %a, ptr addrspace(1) %dst, align 2
; ENABLED: store i16 %b, ptr addrspace(1) %next, align 2
; CHECK: ret void
define void @store_words2_word_offset(ptr addrspace(1) %base, i16 %a, i16 %b) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %index = zext i16 %lane to i64
  %dst = getelementptr i16, ptr addrspace(1) %base, i64 %index
  %next = getelementptr i16, ptr addrspace(1) %dst, i64 1
  store i16 %a, ptr addrspace(1) %dst, align 2
  store i16 %b, ptr addrspace(1) %next, align 2
  ret void
}

declare i16 @llvm.genx.GenISA.simdLaneId()

declare i16 @llvm.genx.GenISA.PredicatedLoad.i16.p1.i16(ptr addrspace(1), i64, i1, i16) #0
attributes #0 = { nounwind readonly }

!igc.functions = !{!0, !1, !4, !5, !6, !7, !8, !9, !10, !11, !12, !13}
!0 = !{ptr @words2_dword_offset, !2}
!1 = !{ptr @words4_dword_offset, !2}
!4 = !{ptr @words2_word_offset, !2}
!5 = !{ptr @words2_dword_plus_2, !2}
!6 = !{ptr @words2_known_bits, !2}
!7 = !{ptr @halves_struct_stride36, !2}
!8 = !{ptr @words2_struct_field4, !2}
!9 = !{ptr @words2_struct_field2, !2}
!10 = !{ptr @words2_nonuniform_base, !2}
!11 = !{ptr @predicated_dword_offset, !2}
!12 = !{ptr @store_words2_dword_offset, !2}
!13 = !{ptr @store_words2_word_offset, !2}
!2 = !{!3}
!3 = !{!"function_type", i32 0}
