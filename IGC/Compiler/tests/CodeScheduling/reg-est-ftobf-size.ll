;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; REQUIRES: regkeys
; RUN: igc_opt --opaque-pointers -platformbmg --regkey DisableCodeScheduling=0 --regkey EnableCodeSchedulingIfNoSpills=1 \
; RUN:   --regkey PrintToConsole=1 --regkey DumpCodeScheduling=1 --regkey CodeSchedulingRPThreshold=-512 \
; RUN:   --regkey ForceOCLSIMDWidth=16 --igc-code-scheduling -disable-output %s 2>&1 | FileCheck %s --check-prefixes=CHECK,SIMD16
; RUN: igc_opt --opaque-pointers -platformbmg --regkey DisableCodeScheduling=0 --regkey EnableCodeSchedulingIfNoSpills=1 \
; RUN:   --regkey PrintToConsole=1 --regkey DumpCodeScheduling=1 --regkey CodeSchedulingRPThreshold=-512 \
; RUN:   --regkey ForceOCLSIMDWidth=32 --igc-code-scheduling -disable-output %s 2>&1 | FileCheck %s --check-prefixes=CHECK,SIMD32
;
; EmitVISA aligns a non-uniform bf16 result to a GRF, so the result of
; GenISA_ftobf takes its own size rounded up to whole GRFs: one GRF for a
; scalar, and half the registers of the float input for <8 x i16>.
;
; In SIMD16, a scalar result takes 32 bytes, rounded up to 64, the size of its
; input %e. The vector result takes 256 bytes and its input %v 512. In SIMD32, a
; scalar result takes 64 bytes and its input 128. The vector result takes 512
; bytes and its input 1024.
;
; CHECK-LABEL: Function ftobf_vector_and_scalar
; CHECK: Original schedule: entry
; SIMD16: ({{[0-9]+}}, 0 {{.*}} OG:{{.*}} %sbf = call i16 @llvm.genx.GenISA.ftobf.i16.f32
; SIMD16: ({{[0-9]+}}, -256 {{.*}} OG:{{.*}} %vbf = call <8 x i16> @llvm.genx.GenISA.ftobf.v8i16.v8f32
; SIMD32: ({{[0-9]+}}, -64 {{.*}} OG:{{.*}} %sbf = call i16 @llvm.genx.GenISA.ftobf.i16.f32
; SIMD32: ({{[0-9]+}}, -512 {{.*}} OG:{{.*}} %vbf = call <8 x i16> @llvm.genx.GenISA.ftobf.v8i16.v8f32

define spir_kernel void @ftobf_vector_and_scalar(ptr addrspace(1) %dst, <8 x i16> %a, <8 x i32> %b) {
entry:
  %v = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> %b, i32 11, i32 11, i32 8, i32 8, i1 false)
  %e = extractelement <8 x float> %v, i32 0
  %sbf = call i16 @llvm.genx.GenISA.ftobf.i16.f32(float %e, i32 0)
  %vbf = call <8 x i16> @llvm.genx.GenISA.ftobf.v8i16.v8f32(<8 x float> %v, i32 0)
  store <8 x i16> %vbf, ptr addrspace(1) %dst, align 16
  store i16 %sbf, ptr addrspace(1) %dst, align 2
  ret void
}

declare <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float>, <8 x i16>, <8 x i32>, i32, i32, i32, i32, i1)
declare i16 @llvm.genx.GenISA.ftobf.i16.f32(float, i32)
declare <8 x i16> @llvm.genx.GenISA.ftobf.v8i16.v8f32(<8 x float>, i32)
