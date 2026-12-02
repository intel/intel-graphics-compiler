;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; REQUIRES: regkeys
; RUN: igc_opt %s -S -opaque-pointers --igc-clone-address-arithmetic --regkey=RematLog=1 --regkey=RematLogToErr=1 \
; RUN:   --regkey=RematRPELimit=0 2>&1 | FileCheck %s

; An input of an address chain is not charged to the chain only when another
; consumer keeps it live where the chain is rebuilt, which is at each use of the
; chain's root. A consumer that comes before that point does not.
;
; In @charged the only other user of %a_c is a store before the load that
; consumes %p_c, so rebuilding the chain at the load extends %a_c's live range:
; %a_c is charged. In @free the other user comes after the load, so %a_c is
; live there anyway and is not.

; CHECK-LABEL: Collect chain for: {{.*}}%p_c = inttoptr
; CHECK:       origin: i32 %a_c
; CHECK:       Inst: {{.*}}%p_c = inttoptr

; CHECK-LABEL: Collect chain for: {{.*}}%p_f = inttoptr
; CHECK-NOT:   origin: i32 %a_f
; CHECK:       Inst: {{.*}}%p_f = inttoptr

target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "spir64-unknown-unknown"

define spir_kernel void @charged(ptr addrspace(3) %out_c, i16 %id_c, i32 %a_c) {
  %x_c = zext i16 %id_c to i32
  %shared_c = mul i32 %x_c, %a_c
  store i32 %a_c, ptr addrspace(3) %out_c, align 4
  %addr_c = add i32 %shared_c, 16
  %p_c = inttoptr i32 %addr_c to ptr addrspace(3)
  %v_c = load i32, ptr addrspace(3) %p_c, align 4
  store i32 %v_c, ptr addrspace(3) %out_c, align 4
  ret void
}

define spir_kernel void @free(ptr addrspace(3) %out_f, i16 %id_f, i32 %a_f) {
  %x_f = zext i16 %id_f to i32
  %shared_f = mul i32 %x_f, %a_f
  %addr_f = add i32 %shared_f, 16
  %p_f = inttoptr i32 %addr_f to ptr addrspace(3)
  %v_f = load i32, ptr addrspace(3) %p_f, align 4
  store i32 %v_f, ptr addrspace(3) %out_f, align 4
  store i32 %a_f, ptr addrspace(3) %out_f, align 4
  ret void
}
