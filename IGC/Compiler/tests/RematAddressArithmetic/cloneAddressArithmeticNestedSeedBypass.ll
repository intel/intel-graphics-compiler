;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
; REQUIRES: regkeys
; RUN: igc_opt --opaque-pointers %s -S -igc-clone-address-arithmetic --regkey=RematFlowThreshold=1 \
; RUN:   --regkey=RematRPELimit=0 --dce | FileCheck %s --implicit-check-not="add i32 %idx, 16"

; %val2 also reaches %off through %z, bypassing %val. Both chains must reuse %off.
define spir_kernel void @nested_seed_bypass(ptr addrspace(1) %p, ptr addrspace(1) %q, i32 %n, <8 x i32> %r0) {
; CHECK-LABEL: @nested_seed_bypass(
; CHECK: %off = add i32 %idx, 16
; CHECK: [[Z:%remat[0-9]*]] = zext i32 %off to i64
; CHECK: add i64 [[Z]], 8
; CHECK: store i64
; CHECK: zext i32 %off to i64
; CHECK: store i64
entry:
  %tid = extractelement <8 x i32> %r0, i64 1
  %idx = mul i32 %tid, %n
  %off = add i32 %idx, 16
  %z = zext i32 %off to i64
  br label %use

use:
  %val = add i64 %z, 8
  %val2 = add i64 %val, %z
  store i64 %val, ptr addrspace(1) %p, align 8
  store i64 %val2, ptr addrspace(1) %q, align 8
  ret void
}

!igc.functions = !{}
