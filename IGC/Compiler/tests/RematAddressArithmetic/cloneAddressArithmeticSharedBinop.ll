;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; REQUIRES: regkeys
; RUN: igc_opt --opaque-pointers %s -S -igc-clone-address-arithmetic --regkey=RematFlowThreshold=1 --regkey=RematRPELimit=0 --dce | FileCheck %s

; A binop with a constant operand is cloned with its root only while no other remat chain
; keeps it alive.

; %i1 feeds both the icmp and the GEP chain, so the icmp chain does not clone it.
define spir_kernel void @cmp_and_gep(ptr addrspace(1) %p, i32 %n, <8 x i32> %r0) {
; CHECK-LABEL: @cmp_and_gep
; CHECK: %i1 = add i32 %i, 1
; CHECK-NOT: add i32 %i, 1
; CHECK: [[CMP:%cloned_[^ ]+]] = icmp slt i32 %i1, %n
; CHECK-NEXT: select i1 [[CMP]], i32 %n, i32 0
; CHECK-NOT: add i32 %i, 1
; CHECK: getelementptr i32, ptr addrspace(1) %p, i32 %i1
entry:
  %tid = extractelement <8 x i32> %r0, i64 1
  %i = mul i32 %tid, %n
  %i1 = add i32 %i, 1
  br label %use

use:
  %c = icmp slt i32 %i1, %n
  %value = select i1 %c, i32 %n, i32 0
  %g = getelementptr i32, ptr addrspace(1) %p, i32 %i1
  store i32 %value, ptr addrspace(1) %g, align 4
  ret void
}

; A binop with a constant operand that feeds several addresses is not cloned past the use limit,
; while the widening cast below it still is.

define spir_kernel void @test(ptr addrspace(1) %p0, ptr addrspace(1) %p1, ptr addrspace(1) %p2, ptr addrspace(1) %p3,
                              i32 %n, i32 %v, <8 x i32> %r0) {
; CHECK-LABEL: @test
; CHECK: %off = add i32 %idx, 16
; CHECK-NOT: = add i32
; CHECK: [[S0:%remat[0-9]*]] = sext i32 %off to i64
; CHECK: getelementptr i32, ptr addrspace(1) %p0, i64 [[S0]]
; CHECK: [[S1:%remat[0-9]*]] = sext i32 %off to i64
; CHECK: getelementptr i32, ptr addrspace(1) %p1, i64 [[S1]]
; CHECK: [[S2:%remat[0-9]*]] = sext i32 %off to i64
; CHECK: getelementptr i32, ptr addrspace(1) %p2, i64 [[S2]]
; CHECK: [[S3:%remat[0-9]*]] = sext i32 %off to i64
; CHECK: getelementptr i32, ptr addrspace(1) %p3, i64 [[S3]]
; CHECK: ret void
entry:
  %tid = extractelement <8 x i32> %r0, i64 1
  %idx = mul i32 %tid, %n
  %off = add i32 %idx, 16
  %sext = sext i32 %off to i64
  %g0 = getelementptr i32, ptr addrspace(1) %p0, i64 %sext
  %g1 = getelementptr i32, ptr addrspace(1) %p1, i64 %sext
  %g2 = getelementptr i32, ptr addrspace(1) %p2, i64 %sext
  %g3 = getelementptr i32, ptr addrspace(1) %p3, i64 %sext
  store i32 %v, ptr addrspace(1) %g0, align 4
  store i32 %v, ptr addrspace(1) %g1, align 4
  store i32 %v, ptr addrspace(1) %g2, align 4
  store i32 %v, ptr addrspace(1) %g3, align 4
  ret void
}

!igc.functions = !{}
