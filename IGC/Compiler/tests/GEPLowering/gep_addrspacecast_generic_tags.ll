;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; RUN: igc_opt --opaque-pointers -igc-generic-address-dynamic-resolution -igc-gep-lowering -S < %s | FileCheck %s --check-prefixes=CHECK,DIST
; RUN: igc_opt --opaque-pointers -igc-gep-lowering -S < %s | FileCheck %s --check-prefixes=CHECK,NODIST

declare ptr addrspace(1) @__builtin_IB_to_global(ptr addrspace(4))

; With an explicit to_global cast (DIST), generic-to-global casts clear tags, even of a loaded pointer.
define spir_kernel void @generic_to_global_clears_tag(ptr addrspace(1) %slot, ptr addrspace(4) %gp, i64 %idx) {
; CHECK-LABEL: @generic_to_global_clears_tag
; DIST:     %global = addrspacecast ptr addrspace(4) %generic to ptr addrspace(1)
; DIST:     [[BASE:%.*]] = ptrtoint ptr addrspace(1) %global to i64
; DIST:     [[SCALE:%.*]] = shl i64 %idx, 2
; DIST:     [[ADDR:%.*]] = add i64 [[BASE]], [[SCALE]]
; NODIST:   %tagged = load i64, ptr addrspace(1) %slot
; NODIST-NOT: ptrtoint
; NODIST:   [[SCALE:%.*]] = shl i64 %idx, 2
; NODIST:   [[ADDR:%.*]] = add i64 %tagged, [[SCALE]]
; CHECK:    [[ELEM:%.*]] = inttoptr i64 [[ADDR]] to ptr addrspace(1)
; CHECK:    load i32, ptr addrspace(1) [[ELEM]]
  %explicit = call ptr addrspace(1) @__builtin_IB_to_global(ptr addrspace(4) %gp)
  %tagged = load i64, ptr addrspace(1) %slot
  %generic = inttoptr i64 %tagged to ptr addrspace(4)
  %global = addrspacecast ptr addrspace(4) %generic to ptr addrspace(1)
  %elem = getelementptr inbounds i32, ptr addrspace(1) %global, i64 %idx
  %value = load i32, ptr addrspace(1) %elem
  store i32 %value, ptr addrspace(1) %explicit
  ret void
}

; A private-to-generic cast adds the private tag.
define spir_kernel void @private_to_generic_adds_tag(ptr addrspace(1) %slot, ptr addrspace(1) %out, i64 %idx) {
; CHECK-LABEL: @private_to_generic_adds_tag
; CHECK:    %generic = addrspacecast ptr %private to ptr addrspace(4)
; CHECK:    [[BASE:%.*]] = ptrtoint ptr addrspace(4) %generic to i64
; CHECK:    [[SCALE:%.*]] = shl i64 %idx, 2
; CHECK:    [[ADDR:%.*]] = add i64 [[BASE]], [[SCALE]]
; CHECK:    [[ELEM:%.*]] = inttoptr i64 [[ADDR]] to ptr addrspace(4)
; CHECK:    store ptr addrspace(4) [[ELEM]], ptr addrspace(1) %out
  %untagged = load i64, ptr addrspace(1) %slot
  %private = inttoptr i64 %untagged to ptr
  %generic = addrspacecast ptr %private to ptr addrspace(4)
  %elem = getelementptr inbounds i32, ptr addrspace(4) %generic, i64 %idx
  store ptr addrspace(4) %elem, ptr addrspace(1) %out
  ret void
}

; A global-to-generic cast is a move, so the loaded integer stays the base.
define spir_kernel void @global_to_generic_reuses_base(ptr addrspace(1) %slot, ptr addrspace(1) %out, i64 %idx) {
; CHECK-LABEL: @global_to_generic_reuses_base
; CHECK:    %untagged = load i64, ptr addrspace(1) %slot
; CHECK-NOT: ptrtoint
; CHECK:    [[SCALE:%.*]] = shl i64 %idx, 2
; CHECK:    [[ADDR:%.*]] = add i64 %untagged, [[SCALE]]
; CHECK:    [[ELEM:%.*]] = inttoptr i64 [[ADDR]] to ptr addrspace(4)
; CHECK:    store ptr addrspace(4) [[ELEM]], ptr addrspace(1) %out
  %untagged = load i64, ptr addrspace(1) %slot
  %global = inttoptr i64 %untagged to ptr addrspace(1)
  %generic = addrspacecast ptr addrspace(1) %global to ptr addrspace(4)
  %elem = getelementptr inbounds i32, ptr addrspace(4) %generic, i64 %idx
  store ptr addrspace(4) %elem, ptr addrspace(1) %out
  ret void
}

!igc.functions = !{!0, !3, !4}
!0 = !{ptr @generic_to_global_clears_tag, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
!3 = !{ptr @private_to_generic_adds_tag, !1}
!4 = !{ptr @global_to_generic_reuses_base, !1}
