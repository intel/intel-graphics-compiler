;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; REQUIRES: llvm-14-plus
; RUN: igc_opt --opaque-pointers -S -igc-manage-barriers-resolution -verify < %s | FileCheck %s

; CHECK: @[[POOL:[0-9]+]] = internal addrspace(3) global [500 x i8] poison
; CHECK-LABEL: define spir_kernel void @k(
; CHECK: bitcast ptr addrspace(3) @[[POOL]] to ptr addrspace(3)
; CHECK-NOT: call {{.*}} @intel_manageable_barrier_
define spir_kernel void @k() {
entry:
  %b = call spir_func ptr addrspace(3) @intel_manageable_barrier_init(i32 8, i32 8)
  call spir_func void @intel_manageable_barrier_arrivedrop(ptr addrspace(3) %b)
  ret void
}

declare spir_func ptr addrspace(3) @intel_manageable_barrier_init(i32, i32)
declare spir_func void @intel_manageable_barrier_arrivedrop(ptr addrspace(3))
