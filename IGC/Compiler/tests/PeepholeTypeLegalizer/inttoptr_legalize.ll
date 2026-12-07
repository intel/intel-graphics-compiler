;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; RUN: igc_opt --opaque-pointers -igc-int-type-legalizer -S < %s | FileCheck %s

; A buffer offset computed by an i4 bitreverse (lowered to GenISA.bfrev) feeds
; inttoptr to a stateful address space directly as i4.

target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32-p131072:32:32:32-p131073:32:32:32-p131074:32:32:32-p131075:32:32:32"

define spir_kernel void @test(<8 x i32> %r0, i16 %localIdX) {
; CHECK-LABEL: @test(
; CHECK:         [[MASK:%.*]] = and i8 {{.*}}, 15
; CHECK-NEXT:    [[OFF:%.*]] = zext i8 [[MASK]] to i32
; CHECK-NEXT:    [[PTR:%.*]] = inttoptr i32 [[OFF]] to ptr addrspace(131074)
; CHECK-NEXT:    load float, ptr addrspace(131074) [[PTR]], align 4
  %grp = extractelement <8 x i32> %r0, i32 1
  %lid = zext i16 %localIdX to i32
  %gid = add i32 %grp, %lid
  %trunc = trunc i32 %gid to i4
  %ext = zext i4 %trunc to i32
  %rev = call i32 @llvm.genx.GenISA.bfrev.i32(i32 %ext)
  %rev4 = lshr i32 %rev, 28
  %idx = trunc i32 %rev4 to i4
  %mask = and i4 %idx, -4
  %ptr = inttoptr i4 %mask to ptr addrspace(131074)
  %val = load float, ptr addrspace(131074) %ptr, align 4
  call void @use(float %val)
  ret void
}

declare i32 @llvm.genx.GenISA.bfrev.i32(i32)
declare void @use(float)
