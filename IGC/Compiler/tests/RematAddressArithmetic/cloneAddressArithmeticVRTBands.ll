;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; REQUIRES: regkeys, llvm-14-plus
; UNSUPPORTED: system-windows


; Each run asserts the band decision from the remat log (see below).

; Xe3 / PTL, default 5% proximity
; RUN: igc_opt --opaque-pointers %s -S -o %t.p5.ll -igc-clone-address-arithmetic \
; RUN:   --regkey=RematChainLimit=10 --regkey=RematSingleFlowRematEnabled=0 --regkey=RematFlowThreshold=100 \
; RUN:   --regkey=RematRetryRollback=0 --regkey=RematRPELimit=5 --regkey=RematVRTProximityPercent=5 --platformPtl \
; RUN:   --regkey=RematLog=1 --regkey=RematLogToErr=1 2>&1 | FileCheck %s --check-prefix=P5

; Xe3 / PTL, tighter 2% proximity
; RUN: igc_opt --opaque-pointers %s -S -o %t.p2.ll -igc-clone-address-arithmetic \
; RUN:   --regkey=RematChainLimit=10 --regkey=RematSingleFlowRematEnabled=0 --regkey=RematFlowThreshold=100 \
; RUN:   --regkey=RematRetryRollback=0 --regkey=RematRPELimit=5 --regkey=RematVRTProximityPercent=2 --platformPtl \
; RUN:   --regkey=RematLog=1 --regkey=RematLogToErr=1 2>&1 | FileCheck %s --check-prefix=P2

; Non-VRT platform
; RUN: igc_opt --opaque-pointers %s -S -o %t.fb.ll -igc-clone-address-arithmetic \
; RUN:   --regkey=RematChainLimit=10 --regkey=RematSingleFlowRematEnabled=0 --regkey=RematFlowThreshold=100 \
; RUN:   --regkey=RematRetryRollback=0 --regkey=RematRPELimit=5 --platformlnl \
; RUN:   --regkey=RematLog=1 --regkey=RematLogToErr=1 2>&1 | FileCheck %s --check-prefix=FALLBACK

; Xe3P platform (CRI), with and without efficient 64-bit addressing
; RUN: igc_opt --opaque-pointers %s -S -o %t.cri.ll -igc-clone-address-arithmetic \
; RUN:   --regkey=RematChainLimit=10 --regkey=RematSingleFlowRematEnabled=0 --regkey=RematFlowThreshold=100 \
; RUN:   --regkey=RematRetryRollback=0 --regkey=RematRPELimit=5 --regkey=RematVRTProximityPercent=5 --regkey=EnableEfficient64b=1 --platformCri \
; RUN:   --regkey=RematLog=1 --regkey=RematLogToErr=1 2>&1 | FileCheck %s --check-prefix=P5CRI
; RUN: igc_opt --opaque-pointers %s -S -o %t.cri-no-e64b.ll -igc-clone-address-arithmetic \
; RUN:   --regkey=RematChainLimit=10 --regkey=RematSingleFlowRematEnabled=0 --regkey=RematFlowThreshold=100 \
; RUN:   --regkey=RematRetryRollback=0 --regkey=RematRPELimit=5 --regkey=RematVRTProximityPercent=5 --regkey=EnableEfficient64b=0 --platformCri \
; RUN:   --regkey=RematLog=1 --regkey=RematLogToErr=1 2>&1 | FileCheck %s --check-prefix=P5CRI-NO-EFFICIENT-64B

; Max register pressure of the four kernels, as reported by the register
; estimator: @small = 8, @fight = 164, @far = 188, @spill = 268 GRF.
;
; These expectations check shouldRematForVRT's band decision from the remat log.
; No rewrite in these kernels is profitable, so !remat in the IR would not
; distinguish the cases.
;
; The lines appear in module order, so the four checks per prefix are @small,
; @fight, @far, @spill. Where the band walk does not set TargetBudget (@small)
; it reports its default, the GRF size.

; Xe3 table (ModeTableXe3): {32,10} {64,10} {96,10} {128,8} {160,6} {192,5} {256,4}
;   8   -> 32 band, every lower band has the same 10 threads    -> no remat
;   164 -> 192 band (5 threads), nearest lower band with more
;          threads is 160 (6 threads), 160 + 5% = 168 >= 164    -> remat
;   188 -> 192 band, 168 < 188                                  -> no remat
;   268 -> above the top budget (256), spills regardless        -> remat
; P5: VRT remat decision: SIMD: {{[0-9]+}} MaxPressure: 8 ProximityPercent: 5 TargetBudget: 128 ShouldRemat: 0
; P5: VRT remat decision: SIMD: {{[0-9]+}} MaxPressure: 164 ProximityPercent: 5 TargetBudget: 160 ShouldRemat: 1
; P5: VRT remat decision: SIMD: {{[0-9]+}} MaxPressure: 188 ProximityPercent: 5 TargetBudget: 160 ShouldRemat: 0
; P5: VRT remat decision: SIMD: {{[0-9]+}} MaxPressure: 268 ProximityPercent: 5 TargetBudget: 256 ShouldRemat: 1

; Same Xe3 table as P5, but the tighter 2% proximity puts the 160 band
; threshold at 163, just below @fight's 164, so @fight no longer remats.
; P2: VRT remat decision: SIMD: {{[0-9]+}} MaxPressure: 8 {{.*}} ShouldRemat: 0
; P2: VRT remat decision: SIMD: {{[0-9]+}} MaxPressure: 164 {{.*}} ShouldRemat: 0
; P2: VRT remat decision: SIMD: {{[0-9]+}} MaxPressure: 188 {{.*}} ShouldRemat: 0
; P2: VRT remat decision: SIMD: {{[0-9]+}} MaxPressure: 268 {{.*}} ShouldRemat: 1

; Xe3P table (ModeTableXe3P): {32,8} {64,8} {96,8} {128,8} {160,8} {192,8} {256,4} {512,4}
; Budgets 32..192 all yield 8 threads, so no kernel at or below 192 can gain a
; thread by rematting; 268 lands in the 512 band, whose nearest lower band with
; a different thread count is 192 (192 + 5% = 201 < 268). Nothing remats here.
; P5CRI: VRT remat decision: SIMD: {{[0-9]+}} MaxPressure: 8 {{.*}} ShouldRemat: 0
; P5CRI: VRT remat decision: SIMD: {{[0-9]+}} MaxPressure: 164 {{.*}} ShouldRemat: 0
; P5CRI: VRT remat decision: SIMD: {{[0-9]+}} MaxPressure: 188 {{.*}} ShouldRemat: 0
; P5CRI: VRT remat decision: SIMD: {{[0-9]+}} MaxPressure: 268 {{.*}} ShouldRemat: 0

; vISA cannot select the 512-GRF mode without efficient 64-bit addressing, so the
; top budget is 256 and @spill (268) is above it: it spills regardless and remats.
; P5CRI-NO-EFFICIENT-64B: VRT remat decision: SIMD: {{[0-9]+}} MaxPressure: 8 {{.*}} ShouldRemat: 0
; P5CRI-NO-EFFICIENT-64B: VRT remat decision: SIMD: {{[0-9]+}} MaxPressure: 164 {{.*}} ShouldRemat: 0
; P5CRI-NO-EFFICIENT-64B: VRT remat decision: SIMD: {{[0-9]+}} MaxPressure: 188 {{.*}} ShouldRemat: 0
; P5CRI-NO-EFFICIENT-64B: VRT remat decision: SIMD: {{[0-9]+}} MaxPressure: 268 ProximityPercent: 5 TargetBudget: 256 ShouldRemat: 1

; Non-VRT platform: the VRT path is skipped entirely, so no band decision is
; logged at all and the plain RematRPELimit cutoff is reported instead. Every
; kernel here clears that cutoff. The two log lines are mutually exclusive per
; function, so four cutoff lines is itself the proof the VRT path was not taken.
; FALLBACK: MaxPressure: 8 PressureLimit: {{[0-9]+}}
; FALLBACK: MaxPressure: 164 PressureLimit: {{[0-9]+}}
; FALLBACK: MaxPressure: 188 PressureLimit: {{[0-9]+}}
; FALLBACK: MaxPressure: 268 PressureLimit: {{[0-9]+}}

define spir_kernel void @small(ptr addrspace(1) %base, i64 %offset, i64 %I, i64 %J) {
  %baseArith = ptrtoint ptr addrspace(1) %base to i64
  %basePtr = mul nuw nsw i64 %offset, 207368
  %offsetI = mul nsw i64 %I, 1288
  %offsetJ = shl nsw i64 %J, 3
  %a0_1 = add i64 %baseArith, 100780849
  %a1_1 = add i64 %a0_1, %basePtr
  %a2_1 = add i64 %a1_1, %offsetI
  %a3_1 = add i64 %a2_1, %offsetJ
  %a4_1 = inttoptr i64 %a3_1 to ptr addrspace(1)
  %r_1 = load double, ptr addrspace(1) %a4_1, align 8
  %rr = fmul double %r_1, 2.0
  store double %rr, ptr addrspace(1) %a4_1
  ret void
}

define spir_kernel void @fight(ptr addrspace(1) %base, i64 %offset, i64 %I, i64 %J) {
  %baseArith = ptrtoint ptr addrspace(1) %base to i64
  %basePtr = mul nuw nsw i64 %offset, 207368
  %offsetI = mul nsw i64 %I, 1288
  %offsetJ = shl nsw i64 %J, 3
  %a0_1 = add i64 %baseArith, 100780849
  %a1_1 = add i64 %a0_1, %basePtr
  %a2_1 = add i64 %a1_1, %offsetI
  %a3_1 = add i64 %a2_1, %offsetJ
  %a4_1 = inttoptr i64 %a3_1 to ptr addrspace(1)
  %r_1 = load double, ptr addrspace(1) %a4_1, align 8
  %a0_2 = add i64 %baseArith, 100780850
  %a1_2 = add i64 %a0_2, %basePtr
  %a2_2 = add i64 %a1_2, %offsetI
  %a3_2 = add i64 %a2_2, %offsetJ
  %a4_2 = inttoptr i64 %a3_2 to ptr addrspace(1)
  %r_2 = load <79 x double>, ptr addrspace(1) %a4_2, align 8
  store <79 x double> %r_2, ptr addrspace(1) %a4_2
  store double %r_1, ptr addrspace(1) %a4_1
  ret void
}

define spir_kernel void @far(ptr addrspace(1) %base, i64 %offset, i64 %I, i64 %J) {
  %baseArith = ptrtoint ptr addrspace(1) %base to i64
  %basePtr = mul nuw nsw i64 %offset, 207368
  %offsetI = mul nsw i64 %I, 1288
  %offsetJ = shl nsw i64 %J, 3
  %a0_1 = add i64 %baseArith, 100780849
  %a1_1 = add i64 %a0_1, %basePtr
  %a2_1 = add i64 %a1_1, %offsetI
  %a3_1 = add i64 %a2_1, %offsetJ
  %a4_1 = inttoptr i64 %a3_1 to ptr addrspace(1)
  %r_1 = load double, ptr addrspace(1) %a4_1, align 8
  %a0_2 = add i64 %baseArith, 100780850
  %a1_2 = add i64 %a0_2, %basePtr
  %a2_2 = add i64 %a1_2, %offsetI
  %a3_2 = add i64 %a2_2, %offsetJ
  %a4_2 = inttoptr i64 %a3_2 to ptr addrspace(1)
  %r_2 = load <91 x double>, ptr addrspace(1) %a4_2, align 8
  store <91 x double> %r_2, ptr addrspace(1) %a4_2
  store double %r_1, ptr addrspace(1) %a4_1
  ret void
}

define spir_kernel void @spill(ptr addrspace(1) %base, i64 %offset, i64 %I, i64 %J) {
  %baseArith = ptrtoint ptr addrspace(1) %base to i64
  %basePtr = mul nuw nsw i64 %offset, 207368
  %offsetI = mul nsw i64 %I, 1288
  %offsetJ = shl nsw i64 %J, 3
  %a0_1 = add i64 %baseArith, 100780849
  %a1_1 = add i64 %a0_1, %basePtr
  %a2_1 = add i64 %a1_1, %offsetI
  %a3_1 = add i64 %a2_1, %offsetJ
  %a4_1 = inttoptr i64 %a3_1 to ptr addrspace(1)
  %r_1 = load double, ptr addrspace(1) %a4_1, align 8
  %a0_2 = add i64 %baseArith, 100780850
  %a1_2 = add i64 %a0_2, %basePtr
  %a2_2 = add i64 %a1_2, %offsetI
  %a3_2 = add i64 %a2_2, %offsetJ
  %a4_2 = inttoptr i64 %a3_2 to ptr addrspace(1)
  %r_2 = load <131 x double>, ptr addrspace(1) %a4_2, align 8
  store <131 x double> %r_2, ptr addrspace(1) %a4_2
  store double %r_1, ptr addrspace(1) %a4_1
  ret void
}
