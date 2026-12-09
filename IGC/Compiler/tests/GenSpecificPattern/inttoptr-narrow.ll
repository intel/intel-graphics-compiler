;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; RUN: igc_opt --opaque-pointers --igc-gen-specific-pattern -S < %s 2>&1 | FileCheck %s
; RUN: igc_opt --opaque-pointers --igc-gen-specific-pattern --early-cse -S < %s 2>&1 | FileCheck %s --check-prefix=CSE

; SLM pointers are 32-bit: narrowed.
; The i32 add carries no nsw: the result may exceed INT32_MAX.
define float @narrow_slm(i32 %idx) !dbg !3 {
; CHECK-LABEL: @narrow_slm(
; CHECK:    [[BASE32:%.*]] = trunc i64 %base to i32
; CHECK:    %addr = add i32 [[BASE32]], 1, !dbg [[ADDR_LOC:![0-9]+]]
; CHECK:    %ptr = inttoptr i32 %addr to ptr addrspace(3)
; CHECK:    load float, ptr addrspace(3) %ptr
  %base = zext i32 %idx to i64
  %addr = add nsw i64 %base, 1, !dbg !6
  %ptr = inttoptr i64 %addr to ptr addrspace(3), !dbg !7
  %val = load float, ptr addrspace(3) %ptr
  ret float %val
}

; Two addresses off one base end up sharing one i32 base after EarlyCSE.
define float @shared_base(i16 %idx) {
; CSE-LABEL: @shared_base(
; CSE:    [[BASE32:%.*]] = trunc i64 %base to i32
; CSE:    %addr1 = add i32 [[BASE32]], 1
; CSE:    %ptr1 = inttoptr i32 %addr1 to ptr addrspace(3)
; CSE:    load float, ptr addrspace(3) %ptr1
; CSE-NOT: trunc
; CSE:    %addr2 = add i32 [[BASE32]], 2
; CSE:    %ptr2 = inttoptr i32 %addr2 to ptr addrspace(3)
; CSE:    load float, ptr addrspace(3) %ptr2
  %base = zext i16 %idx to i64
  %addr1 = add i64 %base, 1
  %ptr1 = inttoptr i64 %addr1 to ptr addrspace(3)
  %val1 = load float, ptr addrspace(3) %ptr1
  %addr2 = add i64 %base, 2
  %ptr2 = inttoptr i64 %addr2 to ptr addrspace(3)
  %val2 = load float, ptr addrspace(3) %ptr2
  %sum = fadd float %val1, %val2
  ret float %sum
}

; Codegen drops the high 32 bits of %addr anyway: narrowed even when they are unknown.
define float @narrow_unknown_high_bits(i64 %base) {
; CHECK-LABEL: @narrow_unknown_high_bits(
; CHECK:    [[BASE32:%.*]] = trunc i64 %base to i32
; CHECK:    %addr = add i32 [[BASE32]], 1
; CHECK:    inttoptr i32 %addr to ptr addrspace(3)
  %addr = add i64 %base, 1
  %ptr = inttoptr i64 %addr to ptr addrspace(3)
  %val = load float, ptr addrspace(3) %ptr
  ret float %val
}

; Global pointers are 64-bit: kept in i64.
define float @keep_global(i16 %idx) {
; CHECK-LABEL: @keep_global(
; CHECK:    %addr = add i64 %base, 1
; CHECK:    inttoptr i64 %addr to ptr addrspace(1)
  %base = zext i16 %idx to i64
  %addr = add i64 %base, 1
  %ptr = inttoptr i64 %addr to ptr addrspace(1)
  %val = load float, ptr addrspace(1) %ptr
  ret float %val
}

; %addr has a second user that still needs the i64 value: kept in i64.
define i64 @keep_multi_use(i16 %idx) {
; CHECK-LABEL: @keep_multi_use(
; CHECK:    %addr = add i64 %base, 1
; CHECK:    inttoptr i64 %addr to ptr addrspace(3)
  %base = zext i16 %idx to i64
  %addr = add i64 %base, 1
  %ptr = inttoptr i64 %addr to ptr addrspace(3)
  store float 0.0, ptr addrspace(3) %ptr
  ret i64 %addr
}

; A shl by a constant below 32 keeps its low 32 bits in i32; nuw is dropped: narrowed.
define float @narrow_shl_const(i64 %base) {
; CHECK-LABEL: @narrow_shl_const(
; CHECK:    [[BASE32:%.*]] = trunc i64 %base to i32
; CHECK:    %addr = shl i32 [[BASE32]], 4
; CHECK:    inttoptr i32 %addr to ptr addrspace(3)
  %addr = shl nuw i64 %base, 4
  %ptr = inttoptr i64 %addr to ptr addrspace(3)
  %val = load float, ptr addrspace(3) %ptr
  ret float %val
}

; The mask bounds the shift amount below 32: narrowed.
define float @narrow_shl_bounded(i64 %base, i64 %n) {
; CHECK-LABEL: @narrow_shl_bounded(
; CHECK:    [[BASE32:%.*]] = trunc i64 %base to i32
; CHECK:    [[AMT32:%.*]] = trunc i64 %amt to i32
; CHECK:    %addr = shl i32 [[BASE32]], [[AMT32]]
; CHECK:    inttoptr i32 %addr to ptr addrspace(3)
  %amt = and i64 %n, 31
  %addr = shl i64 %base, %amt
  %ptr = inttoptr i64 %addr to ptr addrspace(3)
  %val = load float, ptr addrspace(3) %ptr
  ret float %val
}

; An i32 shl by 32 is poison, while the low 32 bits of %addr are zero: kept in i64.
define float @keep_shl_32(i64 %base) {
; CHECK-LABEL: @keep_shl_32(
; CHECK:    %addr = shl i64 %base, 32
; CHECK:    inttoptr i64 %addr to ptr addrspace(3)
  %addr = shl i64 %base, 32
  %ptr = inttoptr i64 %addr to ptr addrspace(3)
  %val = load float, ptr addrspace(3) %ptr
  ret float %val
}

; %n may be 32 or more: kept in i64.
define float @keep_shl_unbounded(i64 %base, i64 %n) {
; CHECK-LABEL: @keep_shl_unbounded(
; CHECK:    %addr = shl i64 %base, %n
; CHECK:    inttoptr i64 %addr to ptr addrspace(3)
  %addr = shl i64 %base, %n
  %ptr = inttoptr i64 %addr to ptr addrspace(3)
  %val = load float, ptr addrspace(3) %ptr
  ret float %val
}

; lshr is not narrowed: the high bits of %base decide its low bits.
define float @keep_lshr(i64 %base) {
; CHECK-LABEL: @keep_lshr(
; CHECK:    %addr = lshr i64 %base, 32
; CHECK:    inttoptr i64 %addr to ptr addrspace(3)
  %addr = lshr i64 %base, 32
  %ptr = inttoptr i64 %addr to ptr addrspace(3)
  %val = load float, ptr addrspace(3) %ptr
  ret float %val
}

; CHECK: [[ADDR_LOC]] = !DILocation(line: 1,

!llvm.dbg.cu = !{!0}
!llvm.module.flags = !{!2}

!0 = distinct !DICompileUnit(language: DW_LANG_OpenCL, file: !1, emissionKind: FullDebug)
!1 = !DIFile(filename: "a.cl", directory: "/")
!2 = !{i32 2, !"Debug Info Version", i32 3}
!3 = distinct !DISubprogram(name: "narrow_slm", scope: !1, file: !1, type: !4, unit: !0, spFlags: DISPFlagDefinition)
!4 = !DISubroutineType(types: !5)
!5 = !{}
!6 = !DILocation(line: 1, scope: !3)
!7 = !DILocation(line: 2, scope: !3)
