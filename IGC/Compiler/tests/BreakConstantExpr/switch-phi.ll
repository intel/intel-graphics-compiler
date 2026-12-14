;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
; RUN: igc_opt --opaque-pointers -igc-break-const-expr -S < %s | FileCheck %s

; Check that a constant expression in a phi becomes one instruction per incoming
; block when two cases of a switch go to the phi's block.

@g = addrspace(1) global [4 x i32] zeroinitializer

define spir_kernel void @test_phi(i32 %x, ptr addrspace(1) %out) {
; CHECK-LABEL: @test_phi(
; CHECK:       entry:
; CHECK-NEXT:    [[GEP:%.*]] = getelementptr inbounds i32, ptr addrspace(1) @g, i64 1
; CHECK-NEXT:    switch i32 %x
; CHECK:       merge:
; CHECK-NEXT:    phi ptr addrspace(1) [ [[GEP]], %entry ], [ [[GEP]], %entry ], [ %out, %other ]
;
entry:
  switch i32 %x, label %other [
    i32 0, label %merge
    i32 1, label %merge
  ]

other:
  br label %merge

merge:
  %p = phi ptr addrspace(1) [ getelementptr inbounds (i32, ptr addrspace(1) @g, i64 1), %entry ], [ getelementptr inbounds (i32, ptr addrspace(1) @g, i64 1), %entry ], [ %out, %other ]
  store i32 0, ptr addrspace(1) %p, align 4
  ret void
}

define spir_kernel void @test_phi_vector(i32 %x, ptr addrspace(1) %out) {
; CHECK-LABEL: @test_phi_vector(
; CHECK:       entry:
; CHECK-NEXT:    [[INS0:%.*]] = insertelement <2 x i64> undef, i64 0, i32 0
; CHECK-NEXT:    [[INT:%.*]] = ptrtoint ptr addrspace(1) @g to i64
; CHECK-NEXT:    [[INS1:%.*]] = insertelement <2 x i64> [[INS0]], i64 [[INT]], i32 1
; CHECK-NEXT:    switch i32 %x
; CHECK:       merge:
; CHECK-NEXT:    phi <2 x i64> [ [[INS1]], %entry ], [ [[INS1]], %entry ], [ zeroinitializer, %other ]
;
entry:
  switch i32 %x, label %other [
    i32 0, label %merge
    i32 1, label %merge
  ]

other:
  br label %merge

merge:
  %v = phi <2 x i64> [ <i64 0, i64 ptrtoint (ptr addrspace(1) @g to i64)>, %entry ], [ <i64 0, i64 ptrtoint (ptr addrspace(1) @g to i64)>, %entry ], [ zeroinitializer, %other ]
  store <2 x i64> %v, ptr addrspace(1) %out, align 16
  ret void
}
