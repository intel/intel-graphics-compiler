;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
;
; RUN: igc_opt --opaque-pointers -igc-resolve-inline-locals -igc-serialize-metadata -S < %s 2>&1 | FileCheck %s
;
; The runtime aligns each later local argument relative to the end of the
; inline locals, so that end must keep the local arguments' alignment.

@align128.S = internal addrspace(3) global i32 poison, align 4
@align16.S = internal addrspace(3) global i32 poison, align 4
@unused_align256.S = internal addrspace(3) global i32 poison, align 4

; The largest alignment of the local arguments, 128, sets the size, even when
; neither the first nor the last argument has it.
define spir_kernel void @align128(ptr addrspace(3) align 64 %first64, ptr addrspace(3) align 128 %local128, ptr addrspace(3) align 64 %last64) {
; CHECK-LABEL: define spir_kernel void @align128(
; CHECK: [[LAST64_BYTES:%.*]] = bitcast ptr addrspace(3) %last64 to ptr addrspace(3)
; CHECK: getelementptr i8, ptr addrspace(3) [[LAST64_BYTES]], i32 128
  %staticValue = load i32, ptr addrspace(3) @align128.S, align 4
  store i32 %staticValue, ptr addrspace(3) %first64, align 4
  store i32 0, ptr addrspace(3) %local128, align 4
  store i32 0, ptr addrspace(3) %last64, align 4
  ret void
}

; Alignments below 32 keep the 32-byte minimum.
define spir_kernel void @align16(ptr addrspace(3) align 16 %local16a, ptr addrspace(3) align 16 %local16b) {
; CHECK-LABEL: define spir_kernel void @align16(
; CHECK: [[LOCAL16B_BYTES:%.*]] = bitcast ptr addrspace(3) %local16b to ptr addrspace(3)
; CHECK: getelementptr i8, ptr addrspace(3) [[LOCAL16B_BYTES]], i32 32
  %staticValue = load i32, ptr addrspace(3) @align16.S, align 4
  store i32 %staticValue, ptr addrspace(3) %local16a, align 4
  store i32 0, ptr addrspace(3) %local16b, align 4
  ret void
}

; The unused argument is never accessed, so its alignment adds no padding.
define spir_kernel void @unused_align256(ptr addrspace(3) align 256 %unused, ptr addrspace(3) %localA, ptr addrspace(3) %localB) {
; CHECK-LABEL: define spir_kernel void @unused_align256(
; CHECK: [[LOCALB_BYTES:%.*]] = bitcast ptr addrspace(3) %localB to ptr addrspace(3)
; CHECK: getelementptr i8, ptr addrspace(3) [[LOCALB_BYTES]], i32 32
  %staticValue = load i32, ptr addrspace(3) @unused_align256.S, align 4
  store i32 %staticValue, ptr addrspace(3) %localA, align 4
  store i32 0, ptr addrspace(3) %localB, align 4
  ret void
}

!igc.functions = !{!0, !3, !4}

!0 = !{ptr @align128, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
!3 = !{ptr @align16, !1}
!4 = !{ptr @unused_align256, !1}


; CHECK: !{!"FuncMDMap[{{[0-9]+}}]", ptr @align128}
; CHECK: !{!"m_Offset", i32 128}
; CHECK-NEXT: !{!"m_Var", ptr addrspace(3) @align128-ExtSLM}
; CHECK: !{!"localSize", i32 128}
; CHECK: !{!"FuncMDMap[{{[0-9]+}}]", ptr @align16}
; CHECK: [[SIZE32:![0-9]+]] = !{!"localSize", i32 32}
; CHECK: !{!"FuncMDMap[{{[0-9]+}}]", ptr @unused_align256}
; CHECK-NEXT: !{!"FuncMDValue[{{[0-9]+}}]", {{.*}}, [[SIZE32]],
