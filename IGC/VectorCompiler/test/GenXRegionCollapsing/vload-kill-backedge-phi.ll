;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; RUN: %opt_typed_ptrs %use_old_pass_manager% -GenXRegionCollapsing \
; RUN:     -march=genx64 -mcpu=XeHPG -mtriple=spir64 -S < %s | FileCheck %s
; RUN: %opt_opaque_ptrs %use_old_pass_manager% -GenXRegionCollapsing \
; RUN:     -march=genx64 -mcpu=XeHPG -mtriple=spir64 -S < %s | FileCheck %s

; RUN: %opt_new_pm_typed -passes=GenXRegionCollapsing \
; RUN:     -march=genx64 -mcpu=XeHPG -mtriple=spir64 -S < %s | FileCheck %s
; RUN: %opt_new_pm_opaque -passes=GenXRegionCollapsing \
; RUN:     -march=genx64 -mcpu=XeHPG -mtriple=spir64 -S < %s | FileCheck %s

; The rdregion is used by a back-edge phi placed before the vload in the same
; block, so the vload kill check must follow the loop instead of scanning
; forward from the vload to the phi.

target datalayout = "e-p:64:64-i64:64-n8:16:32:64"
target triple = "genx64-unknown-unknown"

@G = global <16 x float> zeroinitializer, align 64 #0

declare <16 x float> @llvm.genx.vload.v16f32.p0v16f32(<16 x float>*)
declare void @llvm.genx.vstore.v16f32.p0v16f32(<16 x float>, <16 x float>*)
declare <16 x float> @llvm.genx.rdregionf.v16f32.v16f32.i16(<16 x float>, i32, i32, i32, i16, i32)

; CHECK-LABEL: @no_kill
; CHECK: %phi = phi <16 x float> [ zeroinitializer, %entry ], [ %ld, %loop ]
define void @no_kill(i1 %c) {
entry:
  br label %loop

loop:
  %phi = phi <16 x float> [ zeroinitializer, %entry ], [ %rd, %loop ]
  %ld = call <16 x float> @llvm.genx.vload.v16f32.p0v16f32(<16 x float>* @G)
  %rd = call <16 x float> @llvm.genx.rdregionf.v16f32.v16f32.i16(<16 x float> %ld, i32 0, i32 16, i32 1, i16 0, i32 undef)
  br i1 %c, label %loop, label %exit

exit:
  call void @llvm.genx.vstore.v16f32.p0v16f32(<16 x float> %phi, <16 x float>* @G)
  ret void
}

; CHECK-LABEL: @kill_on_backedge
; CHECK: %phi = phi <16 x float> [ zeroinitializer, %entry ], [ %rd, %loop ]
define void @kill_on_backedge(i1 %c, <16 x float> %v) {
entry:
  br label %loop

loop:
  %phi = phi <16 x float> [ zeroinitializer, %entry ], [ %rd, %loop ]
  %ld = call <16 x float> @llvm.genx.vload.v16f32.p0v16f32(<16 x float>* @G)
  %rd = call <16 x float> @llvm.genx.rdregionf.v16f32.v16f32.i16(<16 x float> %ld, i32 0, i32 16, i32 1, i16 0, i32 undef)
  call void @llvm.genx.vstore.v16f32.p0v16f32(<16 x float> %v, <16 x float>* @G)
  br i1 %c, label %loop, label %exit

exit:
  call void @llvm.genx.vstore.v16f32.p0v16f32(<16 x float> %phi, <16 x float>* @G)
  ret void
}

; The back-edge goes through a separate block (e.g. after break-crit-edges).
; CHECK-LABEL: @kill_on_split_backedge
; CHECK: %phi = phi <16 x float> [ zeroinitializer, %entry ], [ %rd, %latch ]
define void @kill_on_split_backedge(i1 %c, <16 x float> %v) {
entry:
  br label %loop

loop:
  %phi = phi <16 x float> [ zeroinitializer, %entry ], [ %rd, %latch ]
  %ld = call <16 x float> @llvm.genx.vload.v16f32.p0v16f32(<16 x float>* @G)
  %rd = call <16 x float> @llvm.genx.rdregionf.v16f32.v16f32.i16(<16 x float> %ld, i32 0, i32 16, i32 1, i16 0, i32 undef)
  call void @llvm.genx.vstore.v16f32.p0v16f32(<16 x float> %v, <16 x float>* @G)
  br i1 %c, label %latch, label %exit

latch:
  br label %loop

exit:
  call void @llvm.genx.vstore.v16f32.p0v16f32(<16 x float> %phi, <16 x float>* @G)
  ret void
}

; The vstore is in another block of the loop.
; CHECK-LABEL: @kill_in_latch
; CHECK: %phi = phi <16 x float> [ zeroinitializer, %entry ], [ %rd, %latch ]
define void @kill_in_latch(i1 %c, <16 x float> %v) {
entry:
  br label %loop

loop:
  %phi = phi <16 x float> [ zeroinitializer, %entry ], [ %rd, %latch ]
  %ld = call <16 x float> @llvm.genx.vload.v16f32.p0v16f32(<16 x float>* @G)
  %rd = call <16 x float> @llvm.genx.rdregionf.v16f32.v16f32.i16(<16 x float> %ld, i32 0, i32 16, i32 1, i16 0, i32 undef)
  br label %latch

latch:
  call void @llvm.genx.vstore.v16f32.p0v16f32(<16 x float> %v, <16 x float>* @G)
  br i1 %c, label %loop, label %exit

exit:
  call void @llvm.genx.vstore.v16f32.p0v16f32(<16 x float> %phi, <16 x float>* @G)
  ret void
}

; A vstore before the loop is not on the path from the vload to the phi.
; CHECK-LABEL: @no_kill_store_before_loop
; CHECK: %phi = phi <16 x float> [ zeroinitializer, %entry ], [ %ld, %loop ]
define void @no_kill_store_before_loop(i1 %c, <16 x float> %v) {
entry:
  call void @llvm.genx.vstore.v16f32.p0v16f32(<16 x float> %v, <16 x float>* @G)
  br label %loop

loop:
  %phi = phi <16 x float> [ zeroinitializer, %entry ], [ %rd, %loop ]
  %ld = call <16 x float> @llvm.genx.vload.v16f32.p0v16f32(<16 x float>* @G)
  %rd = call <16 x float> @llvm.genx.rdregionf.v16f32.v16f32.i16(<16 x float> %ld, i32 0, i32 16, i32 1, i16 0, i32 undef)
  br i1 %c, label %loop, label %exit

exit:
  call void @llvm.genx.vstore.v16f32.p0v16f32(<16 x float> %phi, <16 x float>* @G)
  ret void
}

attributes #0 = { "VCByteOffset"="1024" "VCGlobalVariable" "VCVolatile" "genx_byte_offset"="1024" "genx_volatile" }
