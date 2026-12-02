;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; REQUIRES: regkeys
; UNSUPPORTED: system-windows
; Test that the widest SIMD treats stack overflow detection helpers like the OpenCL
; backend does: they do not make a kernel a subroutine kernel, so @main is estimated at
; SIMD32. @with_subroutine calls a real subroutine and stays at SIMD16.
; Estimated pressure is 5 GRFs at SIMD16 and 9 GRFs at SIMD32,
; against a limit of 6 GRFs (5% of 128).

; RUN: igc_opt -platformlnl --opaque-pointers %s -S -o %t.guess.ll -GenXCodeGenModule -igc-clone-address-arithmetic --regkey=RematChainLimit=10 --regkey=RematFlowThreshold=100 --regkey=RematRPELimit=5 --regkey=RematLog=1 --regkey=RematLogToErr=1 --dce 2>&1 | FileCheck %s --check-prefix=GUESS
; RUN: igc_opt -platformlnl --opaque-pointers %s -S -o %t.widest.ll -GenXCodeGenModule -igc-clone-address-arithmetic --regkey=RematChainLimit=10 --regkey=RematFlowThreshold=100 --regkey=RematRPELimit=5 -remat-widest-simd --regkey=RematLog=1 --regkey=RematLogToErr=1 --dce 2>&1 | FileCheck %s --check-prefix=WIDEST

; Asserted on the SIMD width in the remat log: the rewrite here is not
; profitable, so !remat in the IR would not distinguish the two kernels.

; -GenXCodeGenModule reorders functions into groups, so the log does not follow
; the order of this file. Each kernel is identified instead by its width and
; estimated pressure together, which are unique here: 5 GRFs at SIMD16 and
; 9 GRFs at SIMD32. The internal helpers log 0 and are not asserted.

; At the best-guess width nothing is estimated at SIMD32.
; GUESS-NOT: SIMD: 32 MaxPressure:
; GUESS: SIMD: 16 MaxPressure: 5 PressureLimit:
; GUESS-NOT: SIMD: 32 MaxPressure:

; At the widest width the stack overflow detection helper does not make @main a
; subroutine kernel, so it widens to SIMD32, while @with_subroutine calls a real
; subroutine and stays at SIMD16.
; WIDEST-DAG: SIMD: 32 MaxPressure: 9 PressureLimit:
; WIDEST-DAG: SIMD: 16 MaxPressure: 5 PressureLimit:

define spir_kernel void @main(ptr addrspace(1) %base, i64 %offset, i64 %I0, i64 %J0) {
  call spir_func void @__stackoverflow_detection()
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %lane64 = zext i16 %lane to i64
  %I = add i64 %I0, %lane64
  %J = add i64 %J0, %lane64
  %baseArith = ptrtoint ptr addrspace(1) %base to i64
  %basePtr = mul nuw nsw i64 %offset, 207368
  %offsetI = mul nsw i64 %I, 1288
  %offsetJ = shl nsw i64 %J, 3
  %a0 = add i64 %baseArith, 100780848
  %a1 = add i64 %a0, %basePtr
  %a2 = add i64 %a1, %offsetI
  %a3 = add i64 %a2, %offsetJ
  %a4 = inttoptr i64 %a3 to ptr addrspace(1)
  %r0 = load double, ptr addrspace(1) %a4, align 8
  %rr0 = fmul double %r0, 2.0
  store double %rr0, ptr addrspace(1) %a4
  ret void
}

define spir_kernel void @with_subroutine(ptr addrspace(1) %base, i64 %offset, i64 %I0, i64 %J0) {
  call spir_func void @helper()
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %lane64 = zext i16 %lane to i64
  %I = add i64 %I0, %lane64
  %J = add i64 %J0, %lane64
  %baseArith = ptrtoint ptr addrspace(1) %base to i64
  %basePtr = mul nuw nsw i64 %offset, 207368
  %offsetI = mul nsw i64 %I, 1288
  %offsetJ = shl nsw i64 %J, 3
  %a0 = add i64 %baseArith, 100780848
  %a1 = add i64 %a0, %basePtr
  %a2 = add i64 %a1, %offsetI
  %a3 = add i64 %a2, %offsetJ
  %a4 = inttoptr i64 %a3 to ptr addrspace(1)
  %r0 = load double, ptr addrspace(1) %a4, align 8
  %rr0 = fmul double %r0, 2.0
  store double %rr0, ptr addrspace(1) %a4
  ret void
}

define internal spir_func void @helper() #0 {
  ret void
}

define internal spir_func void @__stackoverflow_detection() #0 {
  ret void
}

declare i16 @llvm.genx.GenISA.simdLaneId()

attributes #0 = { noinline }

!igc.functions = !{!0, !3, !6, !7}
!0 = !{ptr @main, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
!3 = !{ptr @__stackoverflow_detection, !4}
!4 = !{!5}
!5 = !{!"function_type", i32 2}
!6 = !{ptr @with_subroutine, !1}
!7 = !{ptr @helper, !4}
