;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================


; REQUIRES: regkeys
; UNSUPPORTED: system-windows
; On BMG a fixed SIMD16 width gives the first-compile remat no pressure budget, so it is kept only if it lowers the
; pressure.
; @reduces: the store addresses are live from entry to exit, cloning them next to the stores lowers the pressure.
; @no_reduction: the pressure peak is at the vector math, before the addresses are computed, so the remat is rolled
; back.

; RUN: igc_opt -platformbmg --opaque-pointers %s -S -o - -igc-clone-address-arithmetic -remat-widest-simd --regkey=RematChainLimit=3 --regkey=RematFlowThreshold=1 --regkey=RematRPELimit=1 --regkey=ForceOCLSIMDWidth=16 -remat-first-compile --dce | FileCheck %s
; RUN: igc_opt -platformbmg --opaque-pointers %s -S -o /dev/null -igc-clone-address-arithmetic -remat-widest-simd --regkey=RematChainLimit=3 --regkey=RematFlowThreshold=1 --regkey=RematRPELimit=1 --regkey=ForceOCLSIMDWidth=16 -remat-first-compile --regkey=RematLog=1 --regkey=RematLogToErr=1 2>&1 | FileCheck %s --check-prefix=LOG

; CHECK-LABEL: define spir_kernel void @reduces(
; CHECK: store <4 x double> {{.*}}, ptr addrspace(1) %cloned_{{.*}}
; CHECK-LABEL: define spir_kernel void @no_reduction(
; CHECK-NOT: !remat
; CHECK: ret void

; LOG: Pressure budget: 0 MaxPressure: {{[0-9]+}} -> {{[0-9]+}}
; LOG-NOT: rolling back
; LOG: Pressure budget: 0 MaxPressure: {{[0-9]+}} -> {{[0-9]+}}
; LOG-NEXT: No pressure reduction, rolling back
define spir_kernel void @reduces(ptr addrspace(1) %base, i64 %offset, i64 %I) {
  %baseArith = ptrtoint ptr addrspace(1) %base to i64
  %offsetI = mul nsw i64 %I, 1288
  %baseOff = add i64 %baseArith, %offset
  %basePtr = add i64 %baseOff, %offsetI
  %s1_1 = add i64 %basePtr, 8
  %s2_1 = inttoptr i64 %s1_1 to ptr addrspace(1)
  %s1_2 = add i64 %basePtr, 16
  %s2_2 = inttoptr i64 %s1_2 to ptr addrspace(1)
  %s1_3 = add i64 %basePtr, 24
  %s2_3 = inttoptr i64 %s1_3 to ptr addrspace(1)
  %s1_4 = add i64 %basePtr, 32
  %s2_4 = inttoptr i64 %s1_4 to ptr addrspace(1)
  %s1_5 = add i64 %basePtr, 40
  %s2_5 = inttoptr i64 %s1_5 to ptr addrspace(1)
  %s1_6 = add i64 %basePtr, 48
  %s2_6 = inttoptr i64 %s1_6 to ptr addrspace(1)
  %s1_7 = add i64 %basePtr, 56
  %s2_7 = inttoptr i64 %s1_7 to ptr addrspace(1)
  %s1_8 = add i64 %basePtr, 64
  %s2_8 = inttoptr i64 %s1_8 to ptr addrspace(1)
  %v = load <4 x double>, ptr addrspace(1) %base, align 8
  %w = fmul <4 x double> %v, %v
  %x = fadd <4 x double> %w, %v
  store <4 x double> %x, ptr addrspace(1) %s2_1, align 8
  store <4 x double> %x, ptr addrspace(1) %s2_2, align 8
  store <4 x double> %x, ptr addrspace(1) %s2_3, align 8
  store <4 x double> %x, ptr addrspace(1) %s2_4, align 8
  store <4 x double> %x, ptr addrspace(1) %s2_5, align 8
  store <4 x double> %x, ptr addrspace(1) %s2_6, align 8
  store <4 x double> %x, ptr addrspace(1) %s2_7, align 8
  store <4 x double> %x, ptr addrspace(1) %s2_8, align 8
  ret void
}

define spir_kernel void @no_reduction(ptr addrspace(1) %base, i64 %offset, i64 %I) {
entry:
  %v = load <16 x double>, ptr addrspace(1) %base, align 8
  %w = fmul <16 x double> %v, %v
  %x = fadd <16 x double> %w, %v
  %y = fmul <16 x double> %x, %w
  %e = extractelement <16 x double> %y, i64 3
  %baseArith = ptrtoint ptr addrspace(1) %base to i64
  %offsetI = mul nsw i64 %I, 1288
  %baseOff = add i64 %baseArith, %offset
  %basePtr = add i64 %baseOff, %offsetI
  %s1_1 = add i64 %basePtr, 8
  %s2_1 = inttoptr i64 %s1_1 to ptr addrspace(1)
  %s1_2 = add i64 %basePtr, 16
  %s2_2 = inttoptr i64 %s1_2 to ptr addrspace(1)
  store double %e, ptr addrspace(1) %s2_1, align 8
  store double %e, ptr addrspace(1) %s2_2, align 8
  ret void
}
