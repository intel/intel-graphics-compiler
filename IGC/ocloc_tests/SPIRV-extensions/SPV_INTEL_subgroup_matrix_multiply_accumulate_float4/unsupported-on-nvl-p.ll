;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; NVL-P has no native FP4 DPAS.

; REQUIRES: llvm-spirv, regkeys, nvl-p-supported, llvm-16-plus

; RUN: llvm-as %OPAQUE_PTR_FLAG% %s -o %t.bc
; RUN: llvm-spirv %OPAQUE_PTR_FLAG% %t.bc --spirv-ext=+SPV_INTEL_subgroup_matrix_multiply_accumulate,+SPV_INTEL_subgroup_matrix_multiply_accumulate_float4 -o %t.spv
; RUN: not ocloc compile -spirv_input -file %t.spv -device nvl-p 2>&1 | FileCheck %s --check-prefix=CHECK-EXT
; RUN: not ocloc compile -spirv_input -file %t.spv -device nvl-p -options " -igc_opts 'ValidateSPIRVExtensionSupport=0'" 2>&1 | FileCheck %s --check-prefix=CHECK-DPAS

; CHECK-EXT: uses extension 'SPV_INTEL_subgroup_matrix_multiply_accumulate_float4' which were disabled
; CHECK-DPAS: FP4 Dpas instruction is not supported on this device!

target triple = "spir64-unknown-unknown"

declare spir_func float @_Z45__spirv_SubgroupMatrixMultiplyAccumulateINTELisDv8_ifi(i32, i16 signext, <8 x i32>, float, i32)

define spir_kernel void @test(ptr addrspace(1) %res, i16 %a, <8 x i32> %b, float %c) !intel_reqd_sub_group_size !0 {
  ; 786432 = MatrixAPackedFloat4E2M1INTEL | MatrixBPackedFloat4E2M1INTEL
  %d = call spir_func float @_Z45__spirv_SubgroupMatrixMultiplyAccumulateINTELisDv8_ifi(i32 64, i16 %a, <8 x i32> %b, float %c, i32 786432)
  store float %d, ptr addrspace(1) %res
  ret void
}

!0 = !{i32 16}
