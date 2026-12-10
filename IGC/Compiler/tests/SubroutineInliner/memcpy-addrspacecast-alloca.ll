;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; Check that a memcpy between addrspacecast allocas keeps its operands after inlining.

; RUN: igc_opt --opaque-pointers -S -SubroutineInliner -verify < %s 2>&1 | FileCheck %s

%Config = type { i64 }

; CHECK-LABEL: define spir_kernel void @k(
; CHECK: [[SRC:%.*]] = alloca %Config, align 8, addrspace(1)
; CHECK: [[COPY:%.*]] = alloca %Config, align 8
; CHECK: [[ASC:%.*]] = addrspacecast ptr [[COPY]] to ptr addrspace(1)
; CHECK: call void @llvm.memcpy.p1.p1.i64(ptr addrspace(1) align 1 [[ASC]], ptr addrspace(1) align 1 [[SRC]], i64 8, i1 false)
; CHECK: load i64, ptr addrspace(1) [[ASC]], align 8
; CHECK-NOT: call i64 @use
define spir_kernel void @k(ptr addrspace(1) %out) {
entry:
  %src = alloca %Config, align 8, addrspace(1)
  %copy = alloca %Config, align 8
  %copy.asc = addrspacecast ptr %copy to ptr addrspace(1)
  call void @llvm.memcpy.p1.p1.i64(ptr addrspace(1) align 1 %copy.asc, ptr addrspace(1) align 1 %src, i64 8, i1 false)
  %v = call i64 @use(ptr addrspace(1) %copy.asc)
  store i64 %v, ptr addrspace(1) %out, align 8
  ret void
}

define internal i64 @use(ptr addrspace(1) %p) alwaysinline {
  %v = load i64, ptr addrspace(1) %p, align 8
  ret i64 %v
}

declare void @llvm.memcpy.p1.p1.i64(ptr addrspace(1), ptr addrspace(1), i64, i1)

!igc.functions = !{!0}
!0 = !{ptr @k, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
