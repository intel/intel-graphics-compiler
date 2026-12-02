;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; A buffer base shared by several raw reads must not be rematerialized: the reads
; are identified as hitting the same buffer by the *value* of their resource
; operand (ConstantCoalescing::CompareBufferBase compares it by identity), so
; handing each read its own clone leaves them looking like reads of different
; buffers and the merge into one memory message does not happen.
;
; The decision is asserted out of the remat log rather than from the IR, because
; "no clone appeared" is also what a pass that declined for any other reason
; produces. The log line names the criterion.

; REQUIRES: regkeys
; UNSUPPORTED: system-windows

; RUN: igc_opt --opaque-pointers %s -S -o %t.ll -igc-clone-address-arithmetic \
; RUN:   --regkey=RematChainLimit=10 --regkey=RematSingleFlowRematEnabled=0 \
; RUN:   --regkey=RematFlowThreshold=100 --regkey=RematRPELimit=0 \
; RUN:   --regkey=RematLog=1 --regkey=RematLogToErr=1 2>&1 | FileCheck %s

; @shared reads the same buffer twice at the same offset and @distinct at two
; different offsets. Both are guarded: coalescing merges reads within a message's
; reach of each other, not only identical ones, so a differing offset does not
; make the base safe to clone. @single reads the buffer once, so nothing is shared
; and its base is still collected - that is the control showing the guard is not
; blanket.
;
; Each function names its base differently, so each check can only be
; satisfied by that function's own log line.

; CHECK: skipped: shared by repeated uniform raw reads: {{.*}}%res = inttoptr
; CHECK: skipped: shared by repeated uniform raw reads: {{.*}}%resd = inttoptr
; CHECK: Start to compute flow: {{.*}}%ress = inttoptr

declare <4 x i32> @llvm.genx.GenISA.ldrawvector.indexed.v4i32.p2490368(ptr addrspace(2490368), i32, i32, i1)

define spir_kernel void @shared(ptr addrspace(1) %base, i64 %offset, ptr addrspace(1) %out) {
  %baseArith = ptrtoint ptr addrspace(1) %base to i64
  %a0 = add i64 %baseArith, 100780848
  %a1 = add i64 %a0, %offset
  %res = inttoptr i64 %a1 to ptr addrspace(2490368)

  %r0 = call <4 x i32> @llvm.genx.GenISA.ldrawvector.indexed.v4i32.p2490368(ptr addrspace(2490368) %res, i32 16, i32 4, i1 false)
  %r1 = call <4 x i32> @llvm.genx.GenISA.ldrawvector.indexed.v4i32.p2490368(ptr addrspace(2490368) %res, i32 16, i32 4, i1 false)

  %e0 = extractelement <4 x i32> %r0, i32 0
  %e1 = extractelement <4 x i32> %r1, i32 0
  %sum = add i32 %e0, %e1
  store i32 %sum, ptr addrspace(1) %out, align 4
  ret void
}

define spir_kernel void @distinct(ptr addrspace(1) %base, i64 %offset, ptr addrspace(1) %out) {
  %baseArith = ptrtoint ptr addrspace(1) %base to i64
  %a0 = add i64 %baseArith, 100780848
  %a1 = add i64 %a0, %offset
  %resd = inttoptr i64 %a1 to ptr addrspace(2490368)

  %r0 = call <4 x i32> @llvm.genx.GenISA.ldrawvector.indexed.v4i32.p2490368(ptr addrspace(2490368) %resd, i32 16, i32 4, i1 false)
  %r1 = call <4 x i32> @llvm.genx.GenISA.ldrawvector.indexed.v4i32.p2490368(ptr addrspace(2490368) %resd, i32 32, i32 4, i1 false)

  %e0 = extractelement <4 x i32> %r0, i32 0
  %e1 = extractelement <4 x i32> %r1, i32 0
  %sum = add i32 %e0, %e1
  store i32 %sum, ptr addrspace(1) %out, align 4
  ret void
}

define spir_kernel void @single(ptr addrspace(1) %base, i64 %offset, ptr addrspace(1) %out) {
  %baseArith = ptrtoint ptr addrspace(1) %base to i64
  %a0 = add i64 %baseArith, 100780848
  %a1 = add i64 %a0, %offset
  %ress = inttoptr i64 %a1 to ptr addrspace(2490368)

  %r0 = call <4 x i32> @llvm.genx.GenISA.ldrawvector.indexed.v4i32.p2490368(ptr addrspace(2490368) %ress, i32 16, i32 4, i1 false)

  %e0 = extractelement <4 x i32> %r0, i32 0
  store i32 %e0, ptr addrspace(1) %out, align 4
  ret void
}

; WIAnalysis bails out entirely for a function with no FunctionsInfo entry
; (WIAnalysisRunner::run returns at the findFunctionsInfoItem check), which
; leaves isUniform answering false for everything and the guard unable to fire.
!igc.functions = !{!0, !3, !4}

!0 = !{ptr @shared, !1}
!3 = !{ptr @distinct, !1}
!4 = !{ptr @single, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
