;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
; Test static function and block frequencies computed by EstimateFunctionSize
; for static profile-guided trimming.
;
; REQUIRES: regkeys
; RUN: igc_opt --opaque-pointers --EstimateFunctionSize --regkey StaticProfileGuidedTrimming=1 \
; RUN:   --regkey SubroutineThreshold=1 --regkey KernelTotalSizeThreshold=1 \
; RUN:   --regkey PrintStaticProfileGuidedKernelSizeReduction=0x1 -disable-output 2>&1 < %s | FileCheck %s
; RUN: igc_opt --opaque-pointers --EstimateFunctionSize --regkey StaticProfileGuidedTrimming=1 \
; RUN:   --regkey SubroutineThreshold=1 --regkey KernelTotalSizeThreshold=1 --regkey BlockFrequencySampling=0 \
; RUN:   --regkey PrintStaticProfileGuidedKernelSizeReduction=0x1 -disable-output 2>&1 < %s | FileCheck %s --check-prefix=FUNC-ONLY

; Counts start at 10, except for alwaysinline (15), external noinline/cold (5)
; and direct-only internal functions (0). Each call adds its block's frequency.
; The 3:1 branch splits 10 into 7.5 and 2.5; the 3:5 exit:backedge loop runs 8/3 times
; per entry. BFI's integer rounding of that differs across LLVM versions
; (26.67 vs 26.25), so only the integer part is checked.

; CHECK:      Static analysis start
; CHECK-NEXT: Function frequency of kernel: 10.0
; CHECK-NEXT: Block frequency of entry: 10.0
; CHECK-NEXT: Block frequency of hot: 7.5
; CHECK-NEXT: Block frequency of cold: 2.5
; CHECK-NEXT: Block frequency of exit: 10.0
; CHECK-NEXT: Block frequency of dead: 0.0
; CHECK-NEXT: Function frequency of callee_hot: 7.5
; CHECK-NEXT: Block frequency of entry: 7.5
; CHECK-NEXT: Function frequency of callee_cold: 2.5
; CHECK-NEXT: Block frequency of entry: 2.5
; CHECK-NEXT: Function frequency of callee_dead: 0.0
; CHECK-NEXT: Block frequency of entry: 0.0
; CHECK-NEXT: Function frequency of looping: 10.0
; CHECK-NEXT: Block frequency of entry: 10.0
; CHECK-NEXT: Block frequency of loop: {{26\.[0-9]+}}
; CHECK-NEXT: Block frequency of end: 10.0
; CHECK-NEXT: Function frequency of in_loop: {{26\.[0-9]+}}
; CHECK-NEXT: Block frequency of entry: {{26\.[0-9]+}}
; CHECK-NEXT: Function frequency of always: 25.0
; CHECK-NEXT: Block frequency of entry: 25.0
; CHECK-NEXT: Function frequency of noinl: 15.0
; CHECK-NEXT: Block frequency of entry: 15.0
; CHECK-NEXT: Function frequency of coldf: 15.0
; CHECK-NEXT: Block frequency of entry: 15.0
; CHECK-NEXT: Function frequency of addr_taken: 10.0
; CHECK-NEXT: Block frequency of entry: 10.0
; CHECK-NEXT: Function frequency of external: 10.0
; CHECK-NEXT: Block frequency of entry: 10.0

; With BlockFrequencySampling=0 only function frequencies are sampled.
; FUNC-ONLY:      Static analysis start
; FUNC-ONLY-NEXT: Function frequency of kernel: 10.0
; FUNC-ONLY-NEXT: Function frequency of callee_hot: 7.5
; FUNC-ONLY-NEXT: Function frequency of callee_cold: 2.5
; FUNC-ONLY-NEXT: Function frequency of callee_dead: 0.0
; FUNC-ONLY-NEXT: Function frequency of looping: 10.0
; FUNC-ONLY-NEXT: Function frequency of in_loop: {{26\.[0-9]+}}
; FUNC-ONLY-NEXT: Function frequency of always: 25.0
; FUNC-ONLY-NEXT: Function frequency of noinl: 15.0
; FUNC-ONLY-NEXT: Function frequency of coldf: 15.0
; FUNC-ONLY-NEXT: Function frequency of addr_taken: 10.0
; FUNC-ONLY-NEXT: Function frequency of external: 10.0
; FUNC-ONLY-NOT:  Block frequency of

define spir_kernel void @kernel(i1 %c, ptr %p) {
entry:
  store ptr @addr_taken, ptr %p
  br i1 %c, label %hot, label %cold, !prof !0

hot:
  call void @callee_hot()
  br label %exit

cold:
  call void @callee_cold()
  br label %exit

exit:
  call void @looping()
  call void @always()
  call spir_func void @noinl()
  call spir_func void @coldf()
  ret void

dead:
  call void @callee_dead()
  br label %exit
}

define internal void @callee_hot() {
entry:
  ret void
}

define internal void @callee_cold() {
entry:
  ret void
}

define internal void @callee_dead() {
entry:
  ret void
}

define internal void @looping() {
entry:
  br label %loop

loop:
  call void @in_loop()
  %done = load volatile i1, ptr null
  br i1 %done, label %end, label %loop, !prof !1

end:
  ret void
}

define internal void @in_loop() {
entry:
  ret void
}

define internal void @always() alwaysinline {
entry:
  ret void
}

define spir_func void @noinl() noinline {
entry:
  ret void
}

define spir_func void @coldf() cold {
entry:
  ret void
}

define internal void @addr_taken() {
entry:
  ret void
}

define spir_func void @external() {
entry:
  ret void
}

!0 = !{!"branch_weights", i32 3, i32 1}
!1 = !{!"branch_weights", i32 3, i32 5}
