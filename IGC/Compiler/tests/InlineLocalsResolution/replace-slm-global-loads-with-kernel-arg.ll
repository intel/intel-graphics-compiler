;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
;
; REQUIRES: llvm-16-plus
; RUN: split-file %s %t
;
; RUN: igc_opt --opaque-pointers --enable-debugify -igc-resolve-inline-locals -igc-serialize-metadata -S < %t/basic.ll 2>&1 | FileCheck %t/basic.ll --check-prefix=BASIC
; RUN: igc_opt --opaque-pointers -igc-resolve-inline-locals -S < %t/two-kernels.ll 2>&1 | FileCheck %t/two-kernels.ll
; RUN: igc_opt --opaque-pointers -igc-resolve-inline-locals -igc-serialize-metadata -S < %t/helper.ll 2>&1 | FileCheck %t/helper.ll
; RUN: igc_opt --opaque-pointers -igc-resolve-inline-locals -S < %t/kernels-and-helper.ll 2>&1 | FileCheck %t/kernels-and-helper.ll
; RUN: igc_opt --opaque-pointers -igc-resolve-inline-locals -S < %t/not-simple.ll 2>&1 | FileCheck %t/not-simple.ll
; RUN: igc_opt --opaque-pointers -igc-resolve-inline-locals -S < %t/escape.ll 2>&1 | FileCheck %t/escape.ll
; RUN: igc_opt --opaque-pointers -igc-resolve-inline-locals -S < %t/not-arg.ll 2>&1 | FileCheck %t/not-arg.ll
; RUN: igc_opt --opaque-pointers -igc-resolve-inline-locals -S < %t/indirect-call.ll 2>&1 | FileCheck %t/indirect-call.ll
; RUN: igc_opt --opaque-pointers -igc-resolve-inline-locals -S < %t/external-call.ll 2>&1 | FileCheck %t/external-call.ll
; RUN: igc_opt --opaque-pointers -igc-resolve-inline-locals -S < %t/load-before-store.ll 2>&1 | FileCheck %t/load-before-store.ll
; RUN: igc_opt --opaque-pointers -igc-resolve-inline-locals -S < %t/kernel-scope-local-ptr.ll 2>&1 | FileCheck %t/kernel-scope-local-ptr.ll
; RUN: igc_opt --opaque-pointers -igc-resolve-inline-locals -S < %t/kernel-scope-local-ptr-cond-store.ll 2>&1 | FileCheck %t/kernel-scope-local-ptr-cond-store.ll
; RUN: igc_opt --opaque-pointers -igc-resolve-inline-locals -S < %t/two-globals.ll 2>&1 | FileCheck %t/two-globals.ll
; RUN: igc_opt --opaque-pointers -igc-resolve-inline-locals -S < %t/non-pointer-global.ll 2>&1 | FileCheck %t/non-pointer-global.ll
; RUN: igc_opt --opaque-pointers -igc-resolve-inline-locals -S < %t/called-kernel.ll 2>&1 | FileCheck %t/called-kernel.ll
; ------------------------------------------------
; InlineLocalsResolution: replace loads of an SLM global that only holds a kernel
; argument of SLM pointer type (ptr addrspace(3)) with that argument, so the global
; can be removed.
; ------------------------------------------------

;--- basic.ll
; Basic case: the kernel stores its SLM pointer argument into the global in the
; entry block and loads it back later. The load is replaced with the argument,
; the global and the store are removed, and the argument does not get the high
; bits tag.

; BASIC: CheckModuleDebugify: PASS
; BASIC-NOT: @GV =
; BASIC-LABEL: define spir_kernel void @k(
; BASIC-NOT: @GV
; BASIC: load i32, ptr addrspace(3) @k-ExtSLM
; BASIC-NOT: @GV
; BASIC: ret void
; BASIC: !{!"m_Offset", i32 0}
; BASIC: !{!"validLocalHighBitsUsed", i1 false}

@GV = linkonce_odr addrspace(3) global ptr addrspace(3) poison

define spir_kernel void @k(ptr addrspace(1) %out, ptr addrspace(3) noalias %buf) {
entry:
  store ptr addrspace(3) %buf, ptr addrspace(3) @GV, align 8
  %p = load ptr addrspace(3), ptr addrspace(3) @GV, align 8
  %v = load i32, ptr addrspace(3) %p, align 4
  store i32 %v, ptr addrspace(1) %out, align 4
  ret void
}

!igc.functions = !{!0}
!0 = !{ptr @k, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}

;--- two-kernels.ll
; Two kernels share one global. Each stores its own argument and loads in its own
; body: each load gets its own argument and the global is removed.

; CHECK-NOT: @GV =
; CHECK-LABEL: define spir_kernel void @k1(
; CHECK-NOT: @GV
; CHECK: load i32, ptr addrspace(3) @k1-ExtSLM
; CHECK-LABEL: define spir_kernel void @k2(
; CHECK-NOT: @GV
; CHECK: load i32, ptr addrspace(3) @k2-ExtSLM

@GV = linkonce_odr addrspace(3) global ptr addrspace(3) poison

define spir_kernel void @k1(ptr addrspace(1) %out, ptr addrspace(3) noalias %buf) {
entry:
  store ptr addrspace(3) %buf, ptr addrspace(3) @GV, align 8
  %p = load ptr addrspace(3), ptr addrspace(3) @GV, align 8
  %v = load i32, ptr addrspace(3) %p, align 4
  store i32 %v, ptr addrspace(1) %out, align 4
  ret void
}

define spir_kernel void @k2(ptr addrspace(1) %out, ptr addrspace(3) noalias %buf) {
entry:
  store ptr addrspace(3) %buf, ptr addrspace(3) @GV, align 8
  br label %next

next:
  %p = load ptr addrspace(3), ptr addrspace(3) @GV, align 8
  %v = load i32, ptr addrspace(3) %p, align 4
  store i32 %v, ptr addrspace(1) %out, align 4
  ret void
}

!igc.functions = !{!0, !3}
!0 = !{ptr @k1, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
!3 = !{ptr @k2, !1}

;--- helper.ll
; The load is in a non-kernel helper: no change, the global is kept and the
; argument gets the high bits tag.

; CHECK: @GV = {{.*}}addrspace(3) global ptr addrspace(3)
; CHECK-LABEL: define spir_func i32 @helper(
; CHECK: [[P:%.*]] = load ptr addrspace(3), ptr addrspace(3) @GV
; CHECK-LABEL: define spir_kernel void @k(
; CHECK: store ptr addrspace(3) @k-ExtSLM, ptr addrspace(3) @GV
; CHECK: !{!"validLocalHighBitsUsed", i1 true}

@GV = linkonce_odr addrspace(3) global ptr addrspace(3) poison

define spir_func i32 @helper() {
  %p = load ptr addrspace(3), ptr addrspace(3) @GV, align 8
  %v = load i32, ptr addrspace(3) %p, align 4
  ret i32 %v
}

define spir_kernel void @k(ptr addrspace(1) %out, ptr addrspace(3) noalias %buf) {
entry:
  store ptr addrspace(3) %buf, ptr addrspace(3) @GV, align 8
  %v = call spir_func i32 @helper()
  store i32 %v, ptr addrspace(1) %out, align 4
  ret void
}

!igc.functions = !{!0}
!0 = !{ptr @k, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}

;--- kernels-and-helper.ll
; Loads in the kernel are forwarded, the load in the helper is kept, so the
; global and the store stay.

; CHECK: @GV = {{.*}}addrspace(3) global ptr addrspace(3)
; CHECK-LABEL: define spir_func i32 @helper(
; CHECK: load ptr addrspace(3), ptr addrspace(3) @GV
; CHECK-LABEL: define spir_kernel void @k(
; CHECK: store ptr addrspace(3) @k-ExtSLM, ptr addrspace(3) @GV
; CHECK-NOT: load ptr addrspace(3), ptr addrspace(3) @GV
; CHECK: load i32, ptr addrspace(3) @k-ExtSLM
; CHECK: ret void

@GV = linkonce_odr addrspace(3) global ptr addrspace(3) poison

define spir_func i32 @helper() {
  %p = load ptr addrspace(3), ptr addrspace(3) @GV, align 8
  %v = load i32, ptr addrspace(3) %p, align 4
  ret i32 %v
}

define spir_kernel void @k(ptr addrspace(1) %out, ptr addrspace(3) noalias %buf) {
entry:
  store ptr addrspace(3) %buf, ptr addrspace(3) @GV, align 8
  %p = load ptr addrspace(3), ptr addrspace(3) @GV, align 8
  %v = load i32, ptr addrspace(3) %p, align 4
  %h = call spir_func i32 @helper()
  %s = add i32 %v, %h
  store i32 %s, ptr addrspace(1) %out, align 4
  ret void
}

!igc.functions = !{!0}
!0 = !{ptr @k, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}

;--- not-simple.ll
; A volatile load or an atomic store: no change.

; CHECK: @GV1 = {{.*}}addrspace(3) global ptr addrspace(3)
; CHECK: @GV2 = {{.*}}addrspace(3) global ptr addrspace(3)
; CHECK-LABEL: define spir_kernel void @k1(
; CHECK: store ptr addrspace(3) @k1-ExtSLM, ptr addrspace(3) @GV1
; CHECK: load volatile ptr addrspace(3), ptr addrspace(3) @GV1
; CHECK-LABEL: define spir_kernel void @k2(
; CHECK: store atomic ptr addrspace(3) @k2-ExtSLM, ptr addrspace(3) @GV2
; CHECK: load ptr addrspace(3), ptr addrspace(3) @GV2

@GV1 = linkonce_odr addrspace(3) global ptr addrspace(3) poison
@GV2 = linkonce_odr addrspace(3) global ptr addrspace(3) poison

define spir_kernel void @k1(ptr addrspace(1) %out, ptr addrspace(3) noalias %buf) {
entry:
  store ptr addrspace(3) %buf, ptr addrspace(3) @GV1, align 8
  %p = load volatile ptr addrspace(3), ptr addrspace(3) @GV1, align 8
  %v = load i32, ptr addrspace(3) %p, align 4
  store i32 %v, ptr addrspace(1) %out, align 4
  ret void
}

define spir_kernel void @k2(ptr addrspace(1) %out, ptr addrspace(3) noalias %buf) {
entry:
  store atomic ptr addrspace(3) %buf, ptr addrspace(3) @GV2 seq_cst, align 8
  %p = load ptr addrspace(3), ptr addrspace(3) @GV2, align 8
  %v = load i32, ptr addrspace(3) %p, align 4
  store i32 %v, ptr addrspace(1) %out, align 4
  ret void
}

!igc.functions = !{!0, !3}
!0 = !{ptr @k1, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
!3 = !{ptr @k2, !1}

;--- escape.ll
; The address of the global escapes: stored as a value, ptrtoint, passed to a
; call, or used in a constant expression. No change for any of them.

; CHECK-LABEL: define spir_kernel void @k_stored(
; CHECK: load ptr addrspace(3), ptr addrspace(3) @GVa
; CHECK-LABEL: define spir_kernel void @k_ptrtoint(
; CHECK: load ptr addrspace(3), ptr addrspace(3) @GVb
; CHECK-LABEL: define spir_kernel void @k_call(
; CHECK: load ptr addrspace(3), ptr addrspace(3) @GVc
; CHECK-LABEL: define spir_kernel void @k_constexpr(
; CHECK: load ptr addrspace(3), ptr addrspace(3) @GVd

@GVa = linkonce_odr addrspace(3) global ptr addrspace(3) poison
@GVb = linkonce_odr addrspace(3) global ptr addrspace(3) poison
@GVc = linkonce_odr addrspace(3) global ptr addrspace(3) poison
@GVd = linkonce_odr addrspace(3) global ptr addrspace(3) poison

define spir_func void @use(ptr addrspace(3) %p) {
  ret void
}

define spir_kernel void @k_stored(ptr addrspace(1) %out, ptr addrspace(1) %out2, ptr addrspace(3) noalias %buf) {
entry:
  store ptr addrspace(3) %buf, ptr addrspace(3) @GVa, align 8
  store ptr addrspace(3) @GVa, ptr addrspace(1) %out2, align 8
  %p = load ptr addrspace(3), ptr addrspace(3) @GVa, align 8
  %v = load i32, ptr addrspace(3) %p, align 4
  store i32 %v, ptr addrspace(1) %out, align 4
  ret void
}

define spir_kernel void @k_ptrtoint(ptr addrspace(1) %out, ptr addrspace(3) noalias %buf) {
entry:
  store ptr addrspace(3) %buf, ptr addrspace(3) @GVb, align 8
  %i = ptrtoint ptr addrspace(3) @GVb to i32
  %p = load ptr addrspace(3), ptr addrspace(3) @GVb, align 8
  %v = load i32, ptr addrspace(3) %p, align 4
  %s = add i32 %v, %i
  store i32 %s, ptr addrspace(1) %out, align 4
  ret void
}

define spir_kernel void @k_call(ptr addrspace(1) %out, ptr addrspace(3) noalias %buf) {
entry:
  store ptr addrspace(3) %buf, ptr addrspace(3) @GVc, align 8
  call spir_func void @use(ptr addrspace(3) @GVc)
  %p = load ptr addrspace(3), ptr addrspace(3) @GVc, align 8
  %v = load i32, ptr addrspace(3) %p, align 4
  store i32 %v, ptr addrspace(1) %out, align 4
  ret void
}

define spir_kernel void @k_constexpr(ptr addrspace(1) %out, ptr addrspace(3) noalias %buf) {
entry:
  store ptr addrspace(3) %buf, ptr addrspace(3) @GVd, align 8
  %h = load i32, ptr addrspace(3) getelementptr (i8, ptr addrspace(3) @GVd, i32 4), align 4
  %p = load ptr addrspace(3), ptr addrspace(3) @GVd, align 8
  %v = load i32, ptr addrspace(3) %p, align 4
  %s = add i32 %v, %h
  store i32 %s, ptr addrspace(1) %out, align 4
  ret void
}

!igc.functions = !{!0, !3, !4, !5}
!0 = !{ptr @k_stored, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
!3 = !{ptr @k_ptrtoint, !1}
!4 = !{ptr @k_call, !1}
!5 = !{ptr @k_constexpr, !1}

;--- not-arg.ll
; The stored value is not an argument (a loaded value): no change.

; CHECK: @GV = {{.*}}addrspace(3) global ptr addrspace(3)
; CHECK-LABEL: define spir_kernel void @k(
; CHECK: store ptr addrspace(3) [[X:%.*]], ptr addrspace(3) @GV
; CHECK: load ptr addrspace(3), ptr addrspace(3) @GV

@GV = linkonce_odr addrspace(3) global ptr addrspace(3) poison

define spir_kernel void @k(ptr addrspace(1) %out, ptr addrspace(1) %in) {
entry:
  %x = load ptr addrspace(3), ptr addrspace(1) %in, align 8
  store ptr addrspace(3) %x, ptr addrspace(3) @GV, align 8
  %p = load ptr addrspace(3), ptr addrspace(3) @GV, align 8
  %v = load i32, ptr addrspace(3) %p, align 4
  store i32 %v, ptr addrspace(1) %out, align 4
  ret void
}

!igc.functions = !{!0}
!0 = !{ptr @k, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}

;--- indirect-call.ll
; An indirect call does not block the transformation: the callee can reach the
; global only through its address, and the address does not escape here. The
; load is forwarded and the global is removed.

; CHECK-NOT: @GV =
; CHECK-LABEL: define spir_kernel void @k(
; CHECK-NOT: @GV
; CHECK: call spir_func void %fn()
; CHECK: load i32, ptr addrspace(3) @k-ExtSLM
; CHECK-NOT: @GV
; CHECK: ret void

@GV = linkonce_odr addrspace(3) global ptr addrspace(3) poison

define spir_kernel void @k(ptr addrspace(1) %out, ptr addrspace(3) noalias %buf, ptr %fn) {
entry:
  store ptr addrspace(3) %buf, ptr addrspace(3) @GV, align 8
  call spir_func void %fn()
  %p = load ptr addrspace(3), ptr addrspace(3) @GV, align 8
  %v = load i32, ptr addrspace(3) %p, align 4
  store i32 %v, ptr addrspace(1) %out, align 4
  ret void
}

!igc.functions = !{!0}
!0 = !{ptr @k, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}

;--- external-call.ll
; Calls to external functions, IGC builtins and inline asm do not block the
; transformation. Code outside the module cannot access an SLM global by name
; (SLM globals are never exported as symbols). The load is forwarded and the
; global is removed.

; CHECK-NOT: @GV =
; CHECK-LABEL: define spir_kernel void @k(
; CHECK-NOT: @GV
; CHECK: call spir_func void @__builtin_IB_thread_group_barrier()
; CHECK: call spir_func void @external()
; CHECK: call i32 asm
; CHECK: load i32, ptr addrspace(3) @k-ExtSLM
; CHECK-NOT: @GV
; CHECK: ret void

@GV = linkonce_odr addrspace(3) global ptr addrspace(3) poison

declare spir_func void @external()
declare spir_func void @__builtin_IB_thread_group_barrier()

define spir_kernel void @k(ptr addrspace(1) %out, ptr addrspace(3) noalias %buf, i32 %x) {
entry:
  store ptr addrspace(3) %buf, ptr addrspace(3) @GV, align 8
  call spir_func void @__builtin_IB_thread_group_barrier()
  call spir_func void @external()
  %a = call i32 asm "mov (M1, 32) $0(0,0)<1> $1(0,0)<1;1,0>", "=rw,rw"(i32 %x)
  %p = load ptr addrspace(3), ptr addrspace(3) @GV, align 8
  %v = load i32, ptr addrspace(3) %p, align 4
  %s = add i32 %v, %a
  store i32 %s, ptr addrspace(1) %out, align 4
  ret void
}

!igc.functions = !{!0}
!0 = !{ptr @k, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}

;--- load-before-store.ll
; A load before the store in the entry block is not forwarded, the load after the
; store is. The global and the store stay, because one load is left.

; CHECK: @GV = {{.*}}addrspace(3) global ptr addrspace(3)
; CHECK-LABEL: define spir_kernel void @k(
; CHECK: [[P0:%.*]] = load ptr addrspace(3), ptr addrspace(3) @GV
; CHECK: store ptr addrspace(3) @k-ExtSLM, ptr addrspace(3) @GV
; CHECK-NOT: load ptr addrspace(3), ptr addrspace(3) @GV
; CHECK: load i32, ptr addrspace(3) [[P0]]
; CHECK: load i32, ptr addrspace(3) @k-ExtSLM

@GV = linkonce_odr addrspace(3) global ptr addrspace(3) poison

define spir_kernel void @k(ptr addrspace(1) %out, ptr addrspace(3) noalias %buf) {
entry:
  %p0 = load ptr addrspace(3), ptr addrspace(3) @GV, align 8
  store ptr addrspace(3) %buf, ptr addrspace(3) @GV, align 8
  %p1 = load ptr addrspace(3), ptr addrspace(3) @GV, align 8
  %v0 = load i32, ptr addrspace(3) %p0, align 4
  %v1 = load i32, ptr addrspace(3) %p1, align 4
  %s = add i32 %v0, %v1
  store i32 %s, ptr addrspace(1) %out, align 4
  ret void
}

!igc.functions = !{!0}
!0 = !{ptr @k, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}

;--- kernel-scope-local-ptr.ll
; A kernel-scope SLM pointer variable, set at kernel entry and read in a loop.
; The load is in a different block than the store and runs many times, and the
; loaded pointer is used through a GEP (local_ptr[i]). The load is forwarded and
; the global is removed.

; CHECK-NOT: @k.local_ptr =
; CHECK-LABEL: define spir_kernel void @k(
; CHECK-NOT: @k.local_ptr
; CHECK: getelementptr inbounds i32, ptr addrspace(3) @k-ExtSLM
; CHECK-NOT: @k.local_ptr
; CHECK: ret void

@k.local_ptr = internal addrspace(3) global ptr addrspace(3) undef, align 8

define spir_kernel void @k(ptr addrspace(1) %out, ptr addrspace(3) %buf, i32 %n) {
entry:
  store ptr addrspace(3) %buf, ptr addrspace(3) @k.local_ptr, align 8
  br label %loop

loop:
  %i = phi i32 [ 0, %entry ], [ %i.next, %loop ]
  %acc = phi i32 [ 0, %entry ], [ %acc.next, %loop ]
  %h = load ptr addrspace(3), ptr addrspace(3) @k.local_ptr, align 8
  %addr = getelementptr inbounds i32, ptr addrspace(3) %h, i32 %i
  %v = load i32, ptr addrspace(3) %addr, align 4
  %acc.next = add i32 %acc, %v
  %i.next = add i32 %i, 1
  %c = icmp slt i32 %i.next, %n
  br i1 %c, label %loop, label %exit

exit:
  store i32 %acc.next, ptr addrspace(1) %out, align 4
  ret void
}

!igc.functions = !{!0}
!0 = !{ptr @k, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}

;--- kernel-scope-local-ptr-cond-store.ll
; Only one work-item sets the variable, then all work-items read it after a
; barrier ("if (lid == 0) local_ptr = buf; barrier(); ... local_ptr[i]"). The store is
; not in the entry block, so no change.

; CHECK: @k.local_ptr = {{.*}}addrspace(3) global ptr addrspace(3)
; CHECK-LABEL: define spir_kernel void @k(
; CHECK: store ptr addrspace(3) @k-ExtSLM, ptr addrspace(3) @k.local_ptr
; CHECK: load ptr addrspace(3), ptr addrspace(3) @k.local_ptr

@k.local_ptr = internal addrspace(3) global ptr addrspace(3) undef, align 8

declare spir_func i32 @__builtin_IB_get_local_id_x()
declare spir_func void @__builtin_IB_thread_group_barrier()

define spir_kernel void @k(ptr addrspace(1) %out, ptr addrspace(3) %buf) {
entry:
  %lid = call spir_func i32 @__builtin_IB_get_local_id_x()
  %first = icmp eq i32 %lid, 0
  br i1 %first, label %set, label %join

set:
  store ptr addrspace(3) %buf, ptr addrspace(3) @k.local_ptr, align 8
  br label %join

join:
  call spir_func void @__builtin_IB_thread_group_barrier()
  %h = load ptr addrspace(3), ptr addrspace(3) @k.local_ptr, align 8
  %addr = getelementptr inbounds i32, ptr addrspace(3) %h, i32 %lid
  %v = load i32, ptr addrspace(3) %addr, align 4
  store i32 %v, ptr addrspace(1) %out, align 4
  ret void
}

!igc.functions = !{!0}
!0 = !{ptr @k, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}

;--- two-globals.ll
; Two SLM pointer inline locals in one module, one valid and one not (its
; address escapes through ptrtoint). Only the valid one is forwarded and removed.

; CHECK-NOT: @GVok =
; CHECK: @GVbad = {{.*}}addrspace(3) global ptr addrspace(3)
; CHECK-NOT: @GVok =
; CHECK-LABEL: define spir_kernel void @k(
; CHECK-NOT: @GVok
; CHECK: store ptr addrspace(3) @k-ExtSLM, ptr addrspace(3) @GVbad
; CHECK-NOT: @GVok
; CHECK: load ptr addrspace(3), ptr addrspace(3) @GVbad
; CHECK-NOT: @GVok
; CHECK: ret void

@GVok = linkonce_odr addrspace(3) global ptr addrspace(3) poison
@GVbad = linkonce_odr addrspace(3) global ptr addrspace(3) poison

define spir_kernel void @k(ptr addrspace(1) %out, ptr addrspace(3) noalias %buf) {
entry:
  store ptr addrspace(3) %buf, ptr addrspace(3) @GVok, align 8
  store ptr addrspace(3) %buf, ptr addrspace(3) @GVbad, align 8
  %i = ptrtoint ptr addrspace(3) @GVbad to i32
  %p1 = load ptr addrspace(3), ptr addrspace(3) @GVok, align 8
  %p2 = load ptr addrspace(3), ptr addrspace(3) @GVbad, align 8
  %v1 = load i32, ptr addrspace(3) %p1, align 4
  %v2 = load i32, ptr addrspace(3) %p2, align 4
  %s1 = add i32 %v1, %v2
  %s2 = add i32 %s1, %i
  store i32 %s2, ptr addrspace(1) %out, align 4
  ret void
}

!igc.functions = !{!0}
!0 = !{ptr @k, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}

;--- non-pointer-global.ll
; An SLM global of a non-pointer type is not a candidate: no change.

; CHECK: @cnt = {{.*}}addrspace(3) global i32
; CHECK-LABEL: define spir_kernel void @k(
; CHECK: store i32 %n, ptr addrspace(3) @cnt
; CHECK: load i32, ptr addrspace(3) @cnt

@cnt = internal addrspace(3) global i32 undef, align 4

define spir_kernel void @k(ptr addrspace(1) %out, i32 %n) {
entry:
  store i32 %n, ptr addrspace(3) @cnt, align 4
  %v = load i32, ptr addrspace(3) @cnt, align 4
  store i32 %v, ptr addrspace(1) %out, align 4
  ret void
}

!igc.functions = !{!0}
!0 = !{ptr @k, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}

;--- called-kernel.ll
; A kernel that is also called like a normal function: no change, its store
; could run in a callee context.

; CHECK: @GV = {{.*}}addrspace(3) global ptr addrspace(3)
; CHECK-LABEL: define spir_kernel void @k(
; CHECK: store ptr addrspace(3) @k-ExtSLM, ptr addrspace(3) @GV
; CHECK: load ptr addrspace(3), ptr addrspace(3) @GV

@GV = linkonce_odr addrspace(3) global ptr addrspace(3) poison

define spir_kernel void @k(ptr addrspace(1) %out, ptr addrspace(3) noalias %buf) {
entry:
  store ptr addrspace(3) %buf, ptr addrspace(3) @GV, align 8
  %p = load ptr addrspace(3), ptr addrspace(3) @GV, align 8
  %v = load i32, ptr addrspace(3) %p, align 4
  store i32 %v, ptr addrspace(1) %out, align 4
  ret void
}

define spir_kernel void @caller(ptr addrspace(1) %out, ptr addrspace(3) noalias %buf) {
entry:
  call spir_func void @k(ptr addrspace(1) %out, ptr addrspace(3) %buf)
  ret void
}

!igc.functions = !{!0, !3}
!0 = !{ptr @k, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
!3 = !{ptr @caller, !1}
