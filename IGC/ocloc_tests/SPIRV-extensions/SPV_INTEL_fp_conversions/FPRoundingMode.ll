;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; REQUIRES: llvm-spirv, cri-supported
; RUN: split-file %s %t
; RUN: llvm-as %t/valid.ll -o %t/valid.bc
; RUN: llvm-spirv %t/valid.bc -o %t/valid.spv --spirv-ext=+SPV_KHR_bfloat16,+SPV_EXT_float8,+SPV_EXT_ocp_microscaling_types,+SPV_INTEL_float4,+SPV_INTEL_int4,+SPV_INTEL_fp_conversions
; RUN: llvm-as %t/int4-default.ll -o %t/int4-default.bc
; RUN: llvm-spirv %t/int4-default.bc -o %t/int4-default.spv --spirv-ext=+SPV_INTEL_int4
; RUN: llvm-as %t/errors.ll -o %t/errors.bc
; RUN: llvm-spirv %t/errors.bc -o %t/errors.spv --spirv-ext=+SPV_KHR_bfloat16,+SPV_EXT_float8,+SPV_EXT_ocp_microscaling_types,+SPV_INTEL_float4,+SPV_INTEL_int4
; RUN: ocloc compile -spirv_input -file %t/valid.spv -device cri -options "-igc_opts 'DumpVISAASMToConsole=1,ForceOCLSIMDWidth=16'" 2>&1 | FileCheck %s --check-prefix=VALID --implicit-check-not='warning:' --implicit-check-not='error:' --implicit-check-not='%cr0(0,0)<1> %cr0(0,0)<0;1,0> 0x{{[123]}}0:ud'
; RUN: ocloc compile -spirv_input -file %t/int4-default.spv -device cri 2>&1 | FileCheck %s --check-prefix=INT4-DEFAULT
; RUN: not ocloc compile -spirv_input -file %t/errors.spv -device cri 2>&1 | FileCheck %s --check-prefix=ERRORS --implicit-check-not='undefined reference'

; SPV_INTEL_fp_conversions, Client API Environment: RTE is the only supported rounding mode for conversions to
; FP8, FP4 and 4-bit integers. Default (no decoration) compiles silently as RTE except for OpConvertFToS
; to 4-bit integer (which warns), explicit RTE compiles silently, exact conversions accept any rounding mode,
; and non-RTE modes on RTE-only conversions are rejected.

; VALID-LABEL: .kernel "FP16ToE4M3_RTE"
; VALID: .decl {{[A-z0-9_]+}} v_type=G type=hf8
; VALID-LABEL: .kernel "FP16ToE2M1_RTE"
; VALID: dnscl.hftoe2m1.mode0.rne
; VALID-LABEL: .kernel "FP16ToInt4_RTE"
; VALID: dnscl.hftoint4.mode0.rne
; VALID: Build succeeded.

; INT4-DEFAULT: warning: in kernel 'FP16ToInt4': Conversion to a 4-bit integer has no FPRoundingMode decoration; using RTE (round to nearest even). The default may change on future platforms; decorate the conversion with FPRoundingMode RTE to keep this behavior.
; INT4-DEFAULT: Build succeeded.

; ERRORS-DAG: error: in kernel 'FP16ToE4M3_RTZ': FPRoundingMode RTZ is not supported for conversions to Float8E4M3EXT on this platform; only RTE is supported.
; ERRORS-DAG: error: in kernel 'ClampBF16ToE5M2_RTP': FPRoundingMode RTP is not supported for conversions to Float8E5M2EXT on this platform; only RTE is supported.
; ERRORS-DAG: error: in kernel 'FP16ToE2M1EXT_RTN': FPRoundingMode RTN is not supported for conversions to Float4E2M1EXT on this platform; only RTE is supported.
; ERRORS-DAG: error: in kernel 'BF16ToE2M1INTEL_RTZ': FPRoundingMode RTZ is not supported for conversions to Float4E2M1EXT on this platform; only RTE is supported.
; ERRORS-DAG: error: in kernel 'FP16ToInt4_RTN': FPRoundingMode RTN is not supported for conversions to a 4-bit integer on this platform; only RTE is supported.
; ERRORS: Build failed

;--- valid.ll
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024"
target triple = "spir64-unknown-unknown"

declare spir_func i8 @_Z36__builtin_spirv_ConvertFP16ToE4M3EXTDh(half)
declare spir_func i8 @_Z43__builtin_spirv_ClampConvertBF16ToE5M2INTELDF16b(bfloat)
declare spir_func i4 @_Z36__builtin_spirv_ConvertFP16ToE2M1EXTDh(half)
declare spir_func i4 @_Z38__builtin_spirv_ConvertFP16ToInt4INTELDh(half)
declare spir_func i4 @_Z43__builtin_spirv_ClampConvertFP16ToInt4INTELDh(half)
declare spir_func half @_Z38__builtin_spirv_ConvertInt4ToFP16INTELi(i4)

define spir_kernel void @FP16ToE4M3_RTE(half addrspace(1)* %in, i8 addrspace(1)* %out) {
  %x = load half, half addrspace(1)* %in, align 2
  %c = call spir_func i8 @_Z36__builtin_spirv_ConvertFP16ToE4M3EXTDh(half %x), !spirv.Decorations !0
  store i8 %c, i8 addrspace(1)* %out, align 1
  ret void
}

define spir_kernel void @ClampBF16ToE5M2_RTE(bfloat addrspace(1)* %in, i8 addrspace(1)* %out) {
  %x = load bfloat, bfloat addrspace(1)* %in, align 2
  %c = call spir_func i8 @_Z43__builtin_spirv_ClampConvertBF16ToE5M2INTELDF16b(bfloat %x), !spirv.Decorations !0
  store i8 %c, i8 addrspace(1)* %out, align 1
  ret void
}

define spir_kernel void @FP16ToE2M1_RTE(half addrspace(1)* %in, i8 addrspace(1)* %out) {
  %x = load half, half addrspace(1)* %in, align 2
  %c = call spir_func i4 @_Z36__builtin_spirv_ConvertFP16ToE2M1EXTDh(half %x), !spirv.Decorations !0
  %z = sext i4 %c to i8
  store i8 %z, i8 addrspace(1)* %out, align 1
  ret void
}

define spir_kernel void @FP16ToInt4_RTE(half addrspace(1)* %in, i8 addrspace(1)* %out) {
  %x = load half, half addrspace(1)* %in, align 2
  %c = call spir_func i4 @_Z38__builtin_spirv_ConvertFP16ToInt4INTELDh(half %x), !spirv.Decorations !0
  %z = sext i4 %c to i8
  store i8 %z, i8 addrspace(1)* %out, align 1
  ret void
}

define spir_kernel void @ClampFP16ToInt4(half addrspace(1)* %in, i8 addrspace(1)* %out) {
  %x = load half, half addrspace(1)* %in, align 2
  %c = call spir_func i4 @_Z43__builtin_spirv_ClampConvertFP16ToInt4INTELDh(half %x)
  %z = sext i4 %c to i8
  store i8 %z, i8 addrspace(1)* %out, align 1
  ret void
}

define spir_kernel void @Int4ToFP16_RTZ(i8 addrspace(1)* %in, half addrspace(1)* %out) {
  %l = load i8, i8 addrspace(1)* %in, align 1
  %x = trunc i8 %l to i4
  %c = call spir_func half @_Z38__builtin_spirv_ConvertInt4ToFP16INTELi(i4 %x), !spirv.Decorations !10
  store half %c, half addrspace(1)* %out, align 2
  ret void
}

!0 = !{!1}
!1 = !{i32 39, i32 0}
!10 = !{!11}
!11 = !{i32 39, i32 1}

;--- int4-default.ll
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024"
target triple = "spir64-unknown-unknown"

declare spir_func i4 @_Z38__builtin_spirv_ConvertFP16ToInt4INTELDh(half)

define spir_kernel void @FP16ToInt4(half addrspace(1)* %in, i8 addrspace(1)* %out) {
  %x = load half, half addrspace(1)* %in, align 2
  %c = call spir_func i4 @_Z38__builtin_spirv_ConvertFP16ToInt4INTELDh(half %x)
  %z = sext i4 %c to i8
  store i8 %z, i8 addrspace(1)* %out, align 1
  ret void
}

;--- errors.ll
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024"
target triple = "spir64-unknown-unknown"

declare spir_func i8 @_Z36__builtin_spirv_ConvertFP16ToE4M3EXTDh(half)
declare spir_func i8 @_Z43__builtin_spirv_ClampConvertBF16ToE5M2INTELDF16b(bfloat)
declare spir_func i4 @_Z36__builtin_spirv_ConvertFP16ToE2M1EXTDh(half)
declare spir_func i4 @_Z38__builtin_spirv_ConvertBF16ToE2M1INTELDF16b(bfloat)
declare spir_func i4 @_Z38__builtin_spirv_ConvertFP16ToInt4INTELDh(half)

define spir_kernel void @FP16ToE4M3_RTZ(half addrspace(1)* %in, i8 addrspace(1)* %out) {
  %x = load half, half addrspace(1)* %in, align 2
  %c = call spir_func i8 @_Z36__builtin_spirv_ConvertFP16ToE4M3EXTDh(half %x), !spirv.Decorations !10
  store i8 %c, i8 addrspace(1)* %out, align 1
  ret void
}

define spir_kernel void @ClampBF16ToE5M2_RTP(bfloat addrspace(1)* %in, i8 addrspace(1)* %out) {
  %x = load bfloat, bfloat addrspace(1)* %in, align 2
  %c = call spir_func i8 @_Z43__builtin_spirv_ClampConvertBF16ToE5M2INTELDF16b(bfloat %x), !spirv.Decorations !20
  store i8 %c, i8 addrspace(1)* %out, align 1
  ret void
}

define spir_kernel void @FP16ToE2M1EXT_RTN(half addrspace(1)* %in, i8 addrspace(1)* %out) {
  %x = load half, half addrspace(1)* %in, align 2
  %c = call spir_func i4 @_Z36__builtin_spirv_ConvertFP16ToE2M1EXTDh(half %x), !spirv.Decorations !30
  %z = sext i4 %c to i8
  store i8 %z, i8 addrspace(1)* %out, align 1
  ret void
}

define spir_kernel void @BF16ToE2M1INTEL_RTZ(bfloat addrspace(1)* %in, i8 addrspace(1)* %out) {
  %x = load bfloat, bfloat addrspace(1)* %in, align 2
  %c = call spir_func i4 @_Z38__builtin_spirv_ConvertBF16ToE2M1INTELDF16b(bfloat %x), !spirv.Decorations !10
  %z = sext i4 %c to i8
  store i8 %z, i8 addrspace(1)* %out, align 1
  ret void
}

define spir_kernel void @FP16ToInt4_RTN(half addrspace(1)* %in, i8 addrspace(1)* %out) {
  %x = load half, half addrspace(1)* %in, align 2
  %c = call spir_func i4 @_Z38__builtin_spirv_ConvertFP16ToInt4INTELDh(half %x), !spirv.Decorations !30
  %z = sext i4 %c to i8
  store i8 %z, i8 addrspace(1)* %out, align 1
  ret void
}

!10 = !{!11}
!11 = !{i32 39, i32 1}
!20 = !{!21}
!21 = !{i32 39, i32 2}
!30 = !{!31}
!31 = !{i32 39, i32 3}
