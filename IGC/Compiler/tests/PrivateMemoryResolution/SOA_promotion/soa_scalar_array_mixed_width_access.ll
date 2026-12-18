;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; REQUIRES: regkeys
;
; A scalar array alloca stays SoA-promotable when it is accessed with types
; narrower or wider than its element type, e.g. byte stores into an int array
; written as ((uchar *)buf)[p ^ 3] = c. TransposePrivMem splits the byte offset
; of each access into a chunk number and an offset within the chunk, so an
; access only has to stay within one chunk, aligned to its own size, or cover
; whole chunks.
;
; RUN: igc_opt --opaque-pointers --ocl --platformPtl --igc-private-mem-resolution \
; RUN:   -S %s | FileCheck %s
; RUN: igc_opt --opaque-pointers --ocl --platformPtl --igc-private-mem-resolution \
; RUN:   --regkey EnableSOAMixedWidthAccess=0 -S %s | FileCheck %s --check-prefix=OFF

target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "spir64-unknown-unknown"

; Byte store at a dynamic byte offset, and a dword load at a whole element.
; The per-lane stride is one 4-byte chunk, not the 1024-byte array. The byte
; offset is split into chunk and intra-chunk offset.
;
; CHECK-LABEL: define spir_kernel void @byte_store_dynamic(
; CHECK:       [[SIMD:%.*]] = call i32 @llvm.genx.GenISA.simdSize()
; CHECK:       mul i32 %{{.*}}, 4
; CHECK-NOT:   mul i32 %{{.*}}, 1024
; CHECK:       [[BYTES:%.*]] = mul nsw i32 %{{.*}}, 1
; CHECK:       [[CHUNK:%.*]] = lshr i32 [[BYTES]], 2
; CHECK:       [[CHUNKB:%.*]] = mul i32 [[CHUNK]], 4
; CHECK:       mul i32 [[SIMD]], [[CHUNKB]]
; CHECK:       [[INTRA:%.*]] = and i32 [[BYTES]], 3
; CHECK:       [[BP:%.*]] = getelementptr i8, ptr %{{.*}}, i32 [[INTRA]]
; CHECK:       store i8 7, ptr [[BP]], align 1
; CHECK:       load i32, ptr %{{.*}}, align 4
; CHECK:       ret void
;
; OFF-LABEL:   define spir_kernel void @byte_store_dynamic(
; OFF:         mul i32 %{{.*}}, 1024
; OFF-NOT:     lshr
; OFF:         ret void
define spir_kernel void @byte_store_dynamic(ptr addrspace(1) %d, i32 %p, <8 x i32> %r0, <8 x i32> %payloadHeader, ptr %privateBase) {
entry:
  %buf = alloca [256 x i32], align 4
  %x = xor i32 %p, 3
  %xi = zext i32 %x to i64
  %b = getelementptr inbounds i8, ptr %buf, i64 %xi
  store i8 7, ptr %b, align 1
  %j = shl i32 %p, 4
  %ji = zext i32 %j to i64
  %e = getelementptr inbounds [4 x i8], ptr %buf, i64 %ji
  %e4 = getelementptr inbounds i8, ptr %e, i64 4
  %v = load i32, ptr %e4, align 4
  store i32 %v, ptr addrspace(1) %d, align 4
  ret void
}

; Halfword store through a halfword-typed GEP, aligned to its size.
;
; CHECK-LABEL: define spir_kernel void @short_store(
; CHECK:       mul i32 %{{.*}}, 4
; CHECK-NOT:   mul i32 %{{.*}}, 256
; CHECK:       [[BYTES:%.*]] = mul nsw i32 %{{.*}}, 2
; CHECK:       [[INTRA:%.*]] = and i32 [[BYTES]], 3
; CHECK:       [[HIDX:%.*]] = lshr i32 [[INTRA]], 1
; CHECK:       [[HP:%.*]] = getelementptr i16, ptr %{{.*}}, i32 [[HIDX]]
; CHECK:       store i16 5, ptr [[HP]], align 2
; CHECK:       ret void
;
; OFF-LABEL:   define spir_kernel void @short_store(
; OFF:         mul i32 %{{.*}}, 256
; OFF:         ret void
define spir_kernel void @short_store(ptr addrspace(1) %d, i32 %p, <8 x i32> %r0, <8 x i32> %payloadHeader, ptr %privateBase) {
entry:
  %buf = alloca [64 x i32], align 4
  %pi = zext i32 %p to i64
  %h = getelementptr inbounds i16, ptr %buf, i64 %pi
  store i16 5, ptr %h, align 2
  %e = getelementptr inbounds i32, ptr %buf, i64 %pi
  %v = load i32, ptr %e, align 4
  store i32 %v, ptr addrspace(1) %d, align 4
  ret void
}

; Dword load out of a byte array, at a provably dword-aligned offset.
;
; CHECK-LABEL: define spir_kernel void @dword_load_from_byte_array(
; CHECK:       mul i32 %{{.*}}, 4
; CHECK-NOT:   mul i32 %{{.*}}, 256
; CHECK:       store i8 7, ptr %{{.*}}, align 1
; CHECK:       [[BYTES:%.*]] = mul nsw i32 %{{.*}}, 1
; CHECK:       lshr i32 [[BYTES]], 2
; CHECK:       [[WP:%.*]] = getelementptr i32, ptr %{{.*}}, i32 0
; CHECK:       load i32, ptr [[WP]], align 4
; CHECK:       ret void
;
; OFF-LABEL:   define spir_kernel void @dword_load_from_byte_array(
; OFF:         mul i32 %{{.*}}, 256
; OFF:         ret void
define spir_kernel void @dword_load_from_byte_array(ptr addrspace(1) %d, i32 %p, <8 x i32> %r0, <8 x i32> %payloadHeader, ptr %privateBase) {
entry:
  %buf = alloca [256 x i8], align 4
  %pi = zext i32 %p to i64
  %b = getelementptr inbounds i8, ptr %buf, i64 %pi
  store i8 7, ptr %b, align 1
  %j = shl i32 %p, 2
  %ji = zext i32 %j to i64
  %w = getelementptr inbounds i8, ptr %buf, i64 %ji
  %v = load i32, ptr %w, align 4
  store i32 %v, ptr addrspace(1) %d, align 4
  ret void
}

; Negative: a dword load at a dynamic byte offset that is not provably
; dword-aligned could straddle two chunks.
;
; CHECK-LABEL: define spir_kernel void @dword_load_unaligned_negative(
; CHECK:       mul i32 %{{.*}}, 256
; CHECK-NOT:   lshr
; CHECK:       ret void
define spir_kernel void @dword_load_unaligned_negative(ptr addrspace(1) %d, i32 %p, <8 x i32> %r0, <8 x i32> %payloadHeader, ptr %privateBase) {
entry:
  %buf = alloca [64 x i32], align 4
  %pi = zext i32 %p to i64
  %b = getelementptr inbounds i8, ptr %buf, i64 %pi
  store i8 7, ptr %b, align 1
  %v = load i32, ptr %b, align 1
  store i32 %v, ptr addrspace(1) %d, align 4
  ret void
}

; Negative: a halfword store at an odd byte offset is not aligned to its size.
;
; CHECK-LABEL: define spir_kernel void @short_store_odd_negative(
; CHECK:       mul i32 %{{.*}}, 256
; CHECK-NOT:   lshr
; CHECK:       ret void
define spir_kernel void @short_store_odd_negative(ptr addrspace(1) %d, i32 %p, <8 x i32> %r0, <8 x i32> %payloadHeader, ptr %privateBase) {
entry:
  %buf = alloca [64 x i32], align 4
  %j = shl i32 %p, 2
  %o = add i32 %j, 1
  %oi = zext i32 %o to i64
  %h = getelementptr inbounds i8, ptr %buf, i64 %oi
  store i16 5, ptr %h, align 1
  %e = getelementptr inbounds i32, ptr %buf, i64 0
  %v = load i32, ptr %e, align 4
  store i32 %v, ptr addrspace(1) %d, align 4
  ret void
}

; A <8 x i8> store into a byte array covers two whole chunks. It is recast to
; <2 x i32> and stored one chunk at a time, as without mixed-width accesses.
;
; CHECK-LABEL: define spir_kernel void @byte_vector_store(
; CHECK:       mul i32 %{{.*}}, 4
; CHECK-NOT:   mul i32 %{{.*}}, 256
; CHECK:       [[W:%.*]] = bitcast <8 x i8> %v to <2 x i32>
; CHECK:       [[W0:%.*]] = extractelement <2 x i32> [[W]], i32 0
; CHECK:       store i32 [[W0]], ptr %{{.*}}, align 4
; CHECK:       [[W1:%.*]] = extractelement <2 x i32> [[W]], i32 1
; CHECK:       store i32 [[W1]], ptr %{{.*}}, align 4
; CHECK:       ret void
;
; OFF-LABEL:   define spir_kernel void @byte_vector_store(
; OFF:         mul i32 %{{.*}}, 4
; OFF:         bitcast <8 x i8> %v to <2 x i32>
; OFF:         ret void
define spir_kernel void @byte_vector_store(ptr addrspace(1) %d, i32 %p, <8 x i8> %v, <8 x i32> %r0, <8 x i32> %payloadHeader, ptr %privateBase) {
entry:
  %buf = alloca [256 x i8], align 8
  %x = and i32 %p, 31
  %j = shl i32 %x, 3
  %ji = zext i32 %j to i64
  %e = getelementptr inbounds [256 x i8], ptr %buf, i64 0, i64 %ji
  store <8 x i8> %v, ptr %e, align 8
  %b = load i8, ptr %e, align 1
  store i8 %b, ptr addrspace(1) %d, align 1
  ret void
}

; Negative: constant stores to elements 0-3 form a run that makes SoA
; unprofitable. The byte store at offset 1 lies within element 0, so it does
; not hide the run from the profitability check.
;
; CHECK-LABEL: define spir_kernel void @const_byte_in_run_unprofitable(
; CHECK:       mul i32 %{{.*}}, 256
; CHECK-NOT:   lshr
; CHECK:       ret void
define spir_kernel void @const_byte_in_run_unprofitable(ptr addrspace(1) %d, i32 %p, <8 x i32> %r0, <8 x i32> %payloadHeader, ptr %privateBase) {
entry:
  %buf = alloca [64 x i32], align 4
  store i32 %p, ptr %buf, align 4
  %e1 = getelementptr inbounds i32, ptr %buf, i64 1
  store i32 %p, ptr %e1, align 4
  %e2 = getelementptr inbounds i32, ptr %buf, i64 2
  store i32 %p, ptr %e2, align 4
  %e3 = getelementptr inbounds i32, ptr %buf, i64 3
  store i32 %p, ptr %e3, align 4
  %b = getelementptr inbounds i8, ptr %buf, i64 1
  store i8 7, ptr %b, align 1
  %x = and i32 %p, 3
  %e = getelementptr inbounds i32, ptr %buf, i32 %x
  %v = load i32, ptr %e, align 4
  store i32 %v, ptr addrspace(1) %d, align 4
  ret void
}

; Offsets of GEPs without inbounds may wrap and cancel out later in the chain,
; so their narrowed offset arithmetic wraps too. The inbounds GEP keeps nsw.
;
; CHECK-LABEL: define spir_kernel void @non_inbounds_offsets_wrap(
; CHECK:       mul i32 %{{.*}}, 4
; CHECK:       [[BASE:%.*]] = mul nsw i32 %x, 4
; CHECK:       [[A:%.*]] = trunc i64 %a to i32
; CHECK:       [[FAR:%.*]] = mul i32 [[A]], 2
; CHECK:       [[FARB:%.*]] = add i32 [[FAR]], [[BASE]]
; CHECK:       [[BK:%.*]] = trunc i64 %back to i32
; CHECK:       [[NEAR:%.*]] = mul i32 [[BK]], 1
; CHECK:       add i32 [[NEAR]], [[FARB]]
; CHECK:       store i16 7, ptr %{{.*}}, align 2
; CHECK:       ret void
;
; OFF-LABEL:   define spir_kernel void @non_inbounds_offsets_wrap(
; OFF:         mul i32 %{{.*}}, 256
; OFF:         ret void
define spir_kernel void @non_inbounds_offsets_wrap(ptr addrspace(1) %d, i32 %p, i64 %a, i64 %b, <8 x i32> %r0, <8 x i32> %payloadHeader, ptr %privateBase) {
entry:
  %buf = alloca [64 x i32], align 4
  %x = and i32 %p, 31
  %base = getelementptr inbounds i32, ptr %buf, i32 %x
  store i32 0, ptr %base, align 4
  %far = getelementptr i16, ptr %base, i64 %a
  %back = and i64 %b, -2
  %near = getelementptr i8, ptr %far, i64 %back
  store i16 7, ptr %near, align 2
  %v = load i32, ptr %base, align 4
  store i32 %v, ptr addrspace(1) %d, align 4
  ret void
}

; Negative: the stride of an index into <4 x i24> elements depends on the LLVM
; version (allocation size or packed size), so the GEP cannot be lowered to a
; byte offset.
;
; CHECK-LABEL: define spir_kernel void @padded_vector_gep_negative(
; CHECK:       mul i32 %{{.*}}, 256
; CHECK-NOT:   lshr
; CHECK:       getelementptr inbounds <4 x i24>, ptr %{{.*}}, i64 0, i32 %e
; CHECK:       ret void
define spir_kernel void @padded_vector_gep_negative(ptr addrspace(1) %d, i32 %p, i32 %q, <8 x i32> %r0, <8 x i32> %payloadHeader, ptr %privateBase) {
entry:
  %buf = alloca [64 x i32], align 4
  %x = and i32 %p, 31
  %base = getelementptr inbounds i32, ptr %buf, i32 %x
  %second = getelementptr inbounds i32, ptr %base, i64 1
  store i32 0, ptr %base, align 4
  store i32 0, ptr %second, align 4
  %e = and i32 %p, 1
  %ve = getelementptr inbounds <4 x i24>, ptr %base, i64 0, i32 %e
  store i8 7, ptr %ve, align 1
  %y = and i32 %q, 3
  %b = getelementptr inbounds i8, ptr %base, i32 %y
  %v = load i8, ptr %b, align 1
  store i8 %v, ptr addrspace(1) %d, align 1
  ret void
}

; A GEP without indices is a no-op and does not block promotion.
;
; CHECK-LABEL: define spir_kernel void @zero_index_gep(
; CHECK:       mul i32 %{{.*}}, 4
; CHECK-NOT:   mul i32 %{{.*}}, 256
; CHECK:       store i32 7, ptr %{{.*}}, align 4
; CHECK:       ret void
;
; OFF-LABEL:   define spir_kernel void @zero_index_gep(
; OFF:         mul i32 %{{.*}}, 4
; OFF:         ret void
define spir_kernel void @zero_index_gep(ptr addrspace(1) %d, i32 %p, <8 x i32> %r0, <8 x i32> %payloadHeader, ptr %privateBase) {
entry:
  %buf = alloca [64 x i32], align 4
  %x = and i32 %p, 31
  %xi = zext i32 %x to i64
  %same = getelementptr i32, ptr %buf
  %e = getelementptr inbounds i32, ptr %same, i64 %xi
  store i32 7, ptr %e, align 4
  %v = load i32, ptr %e, align 4
  store i32 %v, ptr addrspace(1) %d, align 4
  ret void
}

; A byte store through an addrspacecast to the generic address space is lowered
; like a private one, through a private pointer into the SoA buffer.
;
; CHECK-LABEL: define spir_kernel void @generic_as_byte_store(
; CHECK:       mul i32 %{{.*}}, 4
; CHECK-NOT:   mul i32 %{{.*}}, 256
; CHECK:       [[BYTES:%.*]] = mul nsw i32 %{{.*}}, 1
; CHECK:       lshr i32 [[BYTES]], 2
; CHECK:       [[INTRA:%.*]] = and i32 [[BYTES]], 3
; CHECK:       [[BP:%.*]] = getelementptr i8, ptr %{{.*}}, i32 [[INTRA]]
; CHECK:       store i8 7, ptr [[BP]], align 1
; CHECK-NOT:   addrspace(4)
; CHECK:       ret void
;
; OFF-LABEL:   define spir_kernel void @generic_as_byte_store(
; OFF:         mul i32 %{{.*}}, 256
; OFF:         ret void
define spir_kernel void @generic_as_byte_store(ptr addrspace(1) %d, i32 %p, <8 x i32> %r0, <8 x i32> %payloadHeader, ptr %privateBase) {
entry:
  %buf = alloca [64 x i32], align 4
  %g = addrspacecast ptr %buf to ptr addrspace(4)
  %x = and i32 %p, 255
  %xi = zext i32 %x to i64
  %b = getelementptr inbounds i8, ptr addrspace(4) %g, i64 %xi
  store i8 7, ptr addrspace(4) %b, align 1
  %v = load i32, ptr %buf, align 4
  store i32 %v, ptr addrspace(1) %d, align 4
  ret void
}

!IGCMetadata = !{!0}
!igc.functions = !{!26, !27, !28, !29, !30, !31, !32, !33, !34, !35, !36}

!0 = !{!"ModuleMD", !1, !3}
!1 = !{!"compOpt", !2}
!2 = !{!"UseScratchSpacePrivateMemory", i1 true}
!3 = !{!"FuncMD", !4, !5, !6, !7, !8, !9, !10, !11, !12, !13, !14, !15, !16, !17, !18, !19, !20, !21, !22, !23, !24, !25}
!4 = !{!"FuncMDMap[0]", ptr @byte_store_dynamic}
!5 = !{!"FuncMDValue[0]", !2}
!6 = !{!"FuncMDMap[1]", ptr @short_store}
!7 = !{!"FuncMDValue[1]", !2}
!8 = !{!"FuncMDMap[2]", ptr @dword_load_from_byte_array}
!9 = !{!"FuncMDValue[2]", !2}
!10 = !{!"FuncMDMap[3]", ptr @dword_load_unaligned_negative}
!11 = !{!"FuncMDValue[3]", !2}
!12 = !{!"FuncMDMap[4]", ptr @short_store_odd_negative}
!13 = !{!"FuncMDValue[4]", !2}
!14 = !{!"FuncMDMap[5]", ptr @byte_vector_store}
!15 = !{!"FuncMDValue[5]", !2}
!16 = !{!"FuncMDMap[6]", ptr @const_byte_in_run_unprofitable}
!17 = !{!"FuncMDValue[6]", !2}
!18 = !{!"FuncMDMap[7]", ptr @non_inbounds_offsets_wrap}
!19 = !{!"FuncMDValue[7]", !2}
!20 = !{!"FuncMDMap[8]", ptr @padded_vector_gep_negative}
!21 = !{!"FuncMDValue[8]", !2}
!22 = !{!"FuncMDMap[9]", ptr @zero_index_gep}
!23 = !{!"FuncMDValue[9]", !2}
!24 = !{!"FuncMDMap[10]", ptr @generic_as_byte_store}
!25 = !{!"FuncMDValue[10]", !2}
!26 = !{ptr @byte_store_dynamic, !408}
!27 = !{ptr @short_store, !408}
!28 = !{ptr @dword_load_from_byte_array, !408}
!29 = !{ptr @dword_load_unaligned_negative, !408}
!30 = !{ptr @short_store_odd_negative, !408}
!31 = !{ptr @byte_vector_store, !408}
!32 = !{ptr @const_byte_in_run_unprofitable, !408}
!33 = !{ptr @non_inbounds_offsets_wrap, !408}
!34 = !{ptr @padded_vector_gep_negative, !408}
!35 = !{ptr @zero_index_gep, !408}
!36 = !{ptr @generic_as_byte_store, !408}
!408 = !{!409, !410}
!409 = !{!"function_type", i32 0}
!410 = !{!"implicit_arg_desc", !411, !412, !417}
!411 = !{i32 0}
!412 = !{i32 1}
!417 = !{i32 13}
