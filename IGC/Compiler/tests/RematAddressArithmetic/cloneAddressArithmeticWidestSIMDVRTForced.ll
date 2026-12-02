;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; REQUIRES: regkeys
; UNSUPPORTED: system-windows
; Test that a module-forced SIMD32 width keeps the SIMD32 pressure estimate on PTL, although the
; XE3 VRT SIMD16 drop would prefer SIMD16: estimated pressure is 82 GRFs at SIMD16 and 164 GRFs at
; SIMD32, and the pressure is estimated at SIMD32.

; RUN: igc_opt -platformPtl --opaque-pointers %s -S -o %t.ll -igc-clone-address-arithmetic -remat-widest-simd --regkey=RematChainLimit=3 --regkey=RematFlowThreshold=1 --regkey=AllowSIMD16DropForXE2Plus=1 --regkey=RematLog=1 --regkey=RematLogToErr=1 --dce 2>&1 | FileCheck %s

; Asserted on the SIMD width in the VRT remat decision log: the rewrite here is
; not profitable, so !remat in the IR would not show the width.

; The module-forced width is fixed, so the SIMD16 drop never applies.
; CHECK-NOT: SIMD: 16 MaxPressure:
; CHECK: SIMD: 32 MaxPressure:
; CHECK-NOT: SIMD: 16 MaxPressure:

define spir_kernel void @main(ptr addrspace(1) %base, i64 %offset, i64 %I, i64 %J) {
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
  %r_2 = load double, ptr addrspace(1) %a4_2, align 8
  %a0_3 = add i64 %baseArith, 100780851
  %a1_3 = add i64 %a0_3, %basePtr
  %a2_3 = add i64 %a1_3, %offsetI
  %a3_3 = add i64 %a2_3, %offsetJ
  %a4_3 = inttoptr i64 %a3_3 to ptr addrspace(1)
  %r_3 = load double, ptr addrspace(1) %a4_3, align 8
  %a0_4 = add i64 %baseArith, 100780852
  %a1_4 = add i64 %a0_4, %basePtr
  %a2_4 = add i64 %a1_4, %offsetI
  %a3_4 = add i64 %a2_4, %offsetJ
  %a4_4 = inttoptr i64 %a3_4 to ptr addrspace(1)
  %r_4 = load double, ptr addrspace(1) %a4_4, align 8
  %a0_5 = add i64 %baseArith, 100780853
  %a1_5 = add i64 %a0_5, %basePtr
  %a2_5 = add i64 %a1_5, %offsetI
  %a3_5 = add i64 %a2_5, %offsetJ
  %a4_5 = inttoptr i64 %a3_5 to ptr addrspace(1)
  %r_5 = load double, ptr addrspace(1) %a4_5, align 8
  %a0_6 = add i64 %baseArith, 100780854
  %a1_6 = add i64 %a0_6, %basePtr
  %a2_6 = add i64 %a1_6, %offsetI
  %a3_6 = add i64 %a2_6, %offsetJ
  %a4_6 = inttoptr i64 %a3_6 to ptr addrspace(1)
  %r_6 = load double, ptr addrspace(1) %a4_6, align 8
  %a0_7 = add i64 %baseArith, 100780855
  %a1_7 = add i64 %a0_7, %basePtr
  %a2_7 = add i64 %a1_7, %offsetI
  %a3_7 = add i64 %a2_7, %offsetJ
  %a4_7 = inttoptr i64 %a3_7 to ptr addrspace(1)
  %r_7 = load double, ptr addrspace(1) %a4_7, align 8
  %a0_8 = add i64 %baseArith, 100780856
  %a1_8 = add i64 %a0_8, %basePtr
  %a2_8 = add i64 %a1_8, %offsetI
  %a3_8 = add i64 %a2_8, %offsetJ
  %a4_8 = inttoptr i64 %a3_8 to ptr addrspace(1)
  %r_8 = load double, ptr addrspace(1) %a4_8, align 8
  %a0_9 = add i64 %baseArith, 100780857
  %a1_9 = add i64 %a0_9, %basePtr
  %a2_9 = add i64 %a1_9, %offsetI
  %a3_9 = add i64 %a2_9, %offsetJ
  %a4_9 = inttoptr i64 %a3_9 to ptr addrspace(1)
  %r_9 = load double, ptr addrspace(1) %a4_9, align 8
  %a0_10 = add i64 %baseArith, 100780858
  %a1_10 = add i64 %a0_10, %basePtr
  %a2_10 = add i64 %a1_10, %offsetI
  %a3_10 = add i64 %a2_10, %offsetJ
  %a4_10 = inttoptr i64 %a3_10 to ptr addrspace(1)
  %r_10 = load double, ptr addrspace(1) %a4_10, align 8
  %a0_11 = add i64 %baseArith, 100780859
  %a1_11 = add i64 %a0_11, %basePtr
  %a2_11 = add i64 %a1_11, %offsetI
  %a3_11 = add i64 %a2_11, %offsetJ
  %a4_11 = inttoptr i64 %a3_11 to ptr addrspace(1)
  %r_11 = load double, ptr addrspace(1) %a4_11, align 8
  %a0_12 = add i64 %baseArith, 100780860
  %a1_12 = add i64 %a0_12, %basePtr
  %a2_12 = add i64 %a1_12, %offsetI
  %a3_12 = add i64 %a2_12, %offsetJ
  %a4_12 = inttoptr i64 %a3_12 to ptr addrspace(1)
  %r_12 = load double, ptr addrspace(1) %a4_12, align 8
  %a0_13 = add i64 %baseArith, 100780861
  %a1_13 = add i64 %a0_13, %basePtr
  %a2_13 = add i64 %a1_13, %offsetI
  %a3_13 = add i64 %a2_13, %offsetJ
  %a4_13 = inttoptr i64 %a3_13 to ptr addrspace(1)
  %r_13 = load double, ptr addrspace(1) %a4_13, align 8
  %a0_14 = add i64 %baseArith, 100780862
  %a1_14 = add i64 %a0_14, %basePtr
  %a2_14 = add i64 %a1_14, %offsetI
  %a3_14 = add i64 %a2_14, %offsetJ
  %a4_14 = inttoptr i64 %a3_14 to ptr addrspace(1)
  %r_14 = load double, ptr addrspace(1) %a4_14, align 8
  %a0_15 = add i64 %baseArith, 100780863
  %a1_15 = add i64 %a0_15, %basePtr
  %a2_15 = add i64 %a1_15, %offsetI
  %a3_15 = add i64 %a2_15, %offsetJ
  %a4_15 = inttoptr i64 %a3_15 to ptr addrspace(1)
  %r_15 = load double, ptr addrspace(1) %a4_15, align 8
  %a0_16 = add i64 %baseArith, 100780864
  %a1_16 = add i64 %a0_16, %basePtr
  %a2_16 = add i64 %a1_16, %offsetI
  %a3_16 = add i64 %a2_16, %offsetJ
  %a4_16 = inttoptr i64 %a3_16 to ptr addrspace(1)
  %r_16 = load double, ptr addrspace(1) %a4_16, align 8
  %a0_17 = add i64 %baseArith, 100780865
  %a1_17 = add i64 %a0_17, %basePtr
  %a2_17 = add i64 %a1_17, %offsetI
  %a3_17 = add i64 %a2_17, %offsetJ
  %a4_17 = inttoptr i64 %a3_17 to ptr addrspace(1)
  %r_17 = load double, ptr addrspace(1) %a4_17, align 8
  %a0_18 = add i64 %baseArith, 100780866
  %a1_18 = add i64 %a0_18, %basePtr
  %a2_18 = add i64 %a1_18, %offsetI
  %a3_18 = add i64 %a2_18, %offsetJ
  %a4_18 = inttoptr i64 %a3_18 to ptr addrspace(1)
  %r_18 = load double, ptr addrspace(1) %a4_18, align 8
  %a0_19 = add i64 %baseArith, 100780867
  %a1_19 = add i64 %a0_19, %basePtr
  %a2_19 = add i64 %a1_19, %offsetI
  %a3_19 = add i64 %a2_19, %offsetJ
  %a4_19 = inttoptr i64 %a3_19 to ptr addrspace(1)
  %r_19 = load double, ptr addrspace(1) %a4_19, align 8
  %a0_20 = add i64 %baseArith, 100780868
  %a1_20 = add i64 %a0_20, %basePtr
  %a2_20 = add i64 %a1_20, %offsetI
  %a3_20 = add i64 %a2_20, %offsetJ
  %a4_20 = inttoptr i64 %a3_20 to ptr addrspace(1)
  %r_20 = load double, ptr addrspace(1) %a4_20, align 8
  %a0_21 = add i64 %baseArith, 100780869
  %a1_21 = add i64 %a0_21, %basePtr
  %a2_21 = add i64 %a1_21, %offsetI
  %a3_21 = add i64 %a2_21, %offsetJ
  %a4_21 = inttoptr i64 %a3_21 to ptr addrspace(1)
  %r_21 = load double, ptr addrspace(1) %a4_21, align 8
  %a0_22 = add i64 %baseArith, 100780870
  %a1_22 = add i64 %a0_22, %basePtr
  %a2_22 = add i64 %a1_22, %offsetI
  %a3_22 = add i64 %a2_22, %offsetJ
  %a4_22 = inttoptr i64 %a3_22 to ptr addrspace(1)
  %r_22 = load double, ptr addrspace(1) %a4_22, align 8
  %a0_23 = add i64 %baseArith, 100780871
  %a1_23 = add i64 %a0_23, %basePtr
  %a2_23 = add i64 %a1_23, %offsetI
  %a3_23 = add i64 %a2_23, %offsetJ
  %a4_23 = inttoptr i64 %a3_23 to ptr addrspace(1)
  %r_23 = load double, ptr addrspace(1) %a4_23, align 8
  %a0_24 = add i64 %baseArith, 100780872
  %a1_24 = add i64 %a0_24, %basePtr
  %a2_24 = add i64 %a1_24, %offsetI
  %a3_24 = add i64 %a2_24, %offsetJ
  %a4_24 = inttoptr i64 %a3_24 to ptr addrspace(1)
  %r_24 = load double, ptr addrspace(1) %a4_24, align 8
  %a0_25 = add i64 %baseArith, 100780873
  %a1_25 = add i64 %a0_25, %basePtr
  %a2_25 = add i64 %a1_25, %offsetI
  %a3_25 = add i64 %a2_25, %offsetJ
  %a4_25 = inttoptr i64 %a3_25 to ptr addrspace(1)
  %r_25 = load double, ptr addrspace(1) %a4_25, align 8
  %a0_26 = add i64 %baseArith, 100780874
  %a1_26 = add i64 %a0_26, %basePtr
  %a2_26 = add i64 %a1_26, %offsetI
  %a3_26 = add i64 %a2_26, %offsetJ
  %a4_26 = inttoptr i64 %a3_26 to ptr addrspace(1)
  %r_26 = load double, ptr addrspace(1) %a4_26, align 8
  %a0_27 = add i64 %baseArith, 100780875
  %a1_27 = add i64 %a0_27, %basePtr
  %a2_27 = add i64 %a1_27, %offsetI
  %a3_27 = add i64 %a2_27, %offsetJ
  %a4_27 = inttoptr i64 %a3_27 to ptr addrspace(1)
  %r_27 = load double, ptr addrspace(1) %a4_27, align 8
  %a0_28 = add i64 %baseArith, 100780876
  %a1_28 = add i64 %a0_28, %basePtr
  %a2_28 = add i64 %a1_28, %offsetI
  %a3_28 = add i64 %a2_28, %offsetJ
  %a4_28 = inttoptr i64 %a3_28 to ptr addrspace(1)
  %r_28 = load double, ptr addrspace(1) %a4_28, align 8
  %a0_29 = add i64 %baseArith, 100780877
  %a1_29 = add i64 %a0_29, %basePtr
  %a2_29 = add i64 %a1_29, %offsetI
  %a3_29 = add i64 %a2_29, %offsetJ
  %a4_29 = inttoptr i64 %a3_29 to ptr addrspace(1)
  %r_29 = load double, ptr addrspace(1) %a4_29, align 8
  %a0_30 = add i64 %baseArith, 100780878
  %a1_30 = add i64 %a0_30, %basePtr
  %a2_30 = add i64 %a1_30, %offsetI
  %a3_30 = add i64 %a2_30, %offsetJ
  %a4_30 = inttoptr i64 %a3_30 to ptr addrspace(1)
  %r_30 = load double, ptr addrspace(1) %a4_30, align 8
  %a0_31 = add i64 %baseArith, 100780879
  %a1_31 = add i64 %a0_31, %basePtr
  %a2_31 = add i64 %a1_31, %offsetI
  %a3_31 = add i64 %a2_31, %offsetJ
  %a4_31 = inttoptr i64 %a3_31 to ptr addrspace(1)
  %r_31 = load double, ptr addrspace(1) %a4_31, align 8
  %a0_32 = add i64 %baseArith, 100780880
  %a1_32 = add i64 %a0_32, %basePtr
  %a2_32 = add i64 %a1_32, %offsetI
  %a3_32 = add i64 %a2_32, %offsetJ
  %a4_32 = inttoptr i64 %a3_32 to ptr addrspace(1)
  %r_32 = load double, ptr addrspace(1) %a4_32, align 8
  %a0_33 = add i64 %baseArith, 100780881
  %a1_33 = add i64 %a0_33, %basePtr
  %a2_33 = add i64 %a1_33, %offsetI
  %a3_33 = add i64 %a2_33, %offsetJ
  %a4_33 = inttoptr i64 %a3_33 to ptr addrspace(1)
  %r_33 = load double, ptr addrspace(1) %a4_33, align 8
  %a0_34 = add i64 %baseArith, 100780882
  %a1_34 = add i64 %a0_34, %basePtr
  %a2_34 = add i64 %a1_34, %offsetI
  %a3_34 = add i64 %a2_34, %offsetJ
  %a4_34 = inttoptr i64 %a3_34 to ptr addrspace(1)
  %r_34 = load double, ptr addrspace(1) %a4_34, align 8
  %a0_35 = add i64 %baseArith, 100780883
  %a1_35 = add i64 %a0_35, %basePtr
  %a2_35 = add i64 %a1_35, %offsetI
  %a3_35 = add i64 %a2_35, %offsetJ
  %a4_35 = inttoptr i64 %a3_35 to ptr addrspace(1)
  %r_35 = load double, ptr addrspace(1) %a4_35, align 8
  %a0_36 = add i64 %baseArith, 100780884
  %a1_36 = add i64 %a0_36, %basePtr
  %a2_36 = add i64 %a1_36, %offsetI
  %a3_36 = add i64 %a2_36, %offsetJ
  %a4_36 = inttoptr i64 %a3_36 to ptr addrspace(1)
  %r_36 = load double, ptr addrspace(1) %a4_36, align 8
  %a0_37 = add i64 %baseArith, 100780885
  %a1_37 = add i64 %a0_37, %basePtr
  %a2_37 = add i64 %a1_37, %offsetI
  %a3_37 = add i64 %a2_37, %offsetJ
  %a4_37 = inttoptr i64 %a3_37 to ptr addrspace(1)
  %r_37 = load double, ptr addrspace(1) %a4_37, align 8
  %acc0 = fadd double %r_1, %r_2
  %acc1 = fadd double %acc0, %r_3
  %acc2 = fadd double %acc1, %r_4
  %acc3 = fadd double %acc2, %r_5
  %acc4 = fadd double %acc3, %r_6
  %acc5 = fadd double %acc4, %r_7
  %acc6 = fadd double %acc5, %r_8
  %acc7 = fadd double %acc6, %r_9
  %acc8 = fadd double %acc7, %r_10
  %acc9 = fadd double %acc8, %r_11
  %acc10 = fadd double %acc9, %r_12
  %acc11 = fadd double %acc10, %r_13
  %acc12 = fadd double %acc11, %r_14
  %acc13 = fadd double %acc12, %r_15
  %acc14 = fadd double %acc13, %r_16
  %acc15 = fadd double %acc14, %r_17
  %acc16 = fadd double %acc15, %r_18
  %acc17 = fadd double %acc16, %r_19
  %acc18 = fadd double %acc17, %r_20
  %acc19 = fadd double %acc18, %r_21
  %acc20 = fadd double %acc19, %r_22
  %acc21 = fadd double %acc20, %r_23
  %acc22 = fadd double %acc21, %r_24
  %acc23 = fadd double %acc22, %r_25
  %acc24 = fadd double %acc23, %r_26
  %acc25 = fadd double %acc24, %r_27
  %acc26 = fadd double %acc25, %r_28
  %acc27 = fadd double %acc26, %r_29
  %acc28 = fadd double %acc27, %r_30
  %acc29 = fadd double %acc28, %r_31
  %acc30 = fadd double %acc29, %r_32
  %acc31 = fadd double %acc30, %r_33
  %acc32 = fadd double %acc31, %r_34
  %acc33 = fadd double %acc32, %r_35
  %acc34 = fadd double %acc33, %r_36
  %acc35 = fadd double %acc34, %r_37
  store double %acc35, ptr addrspace(1) %a4_1
  ret void
}

!IGCMetadata = !{!0}
!0 = !{!"ModuleMD", !1}
!1 = !{!"csInfo", !2}
!2 = !{!"forcedSIMDSize", i8 32}
