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
; EmitVISA declares a 2D block address payload as 8 dwords aligned to a GRF, so
; a payload takes one GRF, 64 bytes on this platform, in SIMD16 and in SIMD32.
; A live-in payload is counted in the initial pressure at the size it is
; released at: block next of payload_live_in has the live-in values of block
; entry of payload_in_block plus the payload, so its initial pressure is 64 bytes
; higher.

; CHECK-LABEL: Function payload_in_block
; CHECK: Initial CurrentPressure: [[#NOPAYLOAD:]]
; CHECK: Original schedule: entry
; CHECK: ({{[0-9]+}}, 64 {{.*}} OG:{{.*}} %p = call ptr @llvm.genx.GenISA.LSC2DBlockCreateAddrPayload
; CHECK: ({{[0-9]+}}, 64 {{.*}} OG:{{.*}} %q = call ptr @llvm.genx.GenISA.LSC2DBlockCopyAddrPayload
; SIMD16: ({{[0-9]+}}, 448 {{.*}} OG:{{.*}} %b = call <8 x i32> @llvm.genx.GenISA.LSC2DBlockReadAddrPayload
; SIMD32: ({{[0-9]+}}, 960 {{.*}} OG:{{.*}} %b = call <8 x i32> @llvm.genx.GenISA.LSC2DBlockReadAddrPayload

define spir_kernel void @payload_in_block(ptr addrspace(1) %dst, i64 %base, <8 x i16> %a) {
entry:
  %p = call ptr @llvm.genx.GenISA.LSC2DBlockCreateAddrPayload.p0(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 0, i32 32, i32 8, i32 1)
  %q = call ptr @llvm.genx.GenISA.LSC2DBlockCopyAddrPayload.p0(ptr %p)
  %b = call <8 x i32> @llvm.genx.GenISA.LSC2DBlockReadAddrPayload.v8i32.p0(ptr %p, i32 0, i32 0, i32 32, i32 8, i32 8, i32 1, i1 false, i1 false, i32 0)
  %c = call <8 x i32> @llvm.genx.GenISA.LSC2DBlockReadAddrPayload.v8i32.p0(ptr %q, i32 0, i32 0, i32 32, i32 8, i32 8, i32 1, i1 false, i1 false, i32 0)
  %d0 = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> %b, i32 11, i32 11, i32 8, i32 8, i1 false)
  %d1 = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float> %d0, <8 x i16> %a, <8 x i32> %c, i32 11, i32 11, i32 8, i32 8, i1 false)
  store <8 x float> %d1, ptr addrspace(1) %dst, align 32
  ret void
}

; CHECK-LABEL: Function payload_live_in
; CHECK: Initial CurrentPressure: [[#NOPAYLOAD+64]]
; CHECK: Original schedule: next
; SIMD16: ({{[0-9]+}}, 448 {{.*}} OG:{{.*}} %b = call <8 x i32> @llvm.genx.GenISA.LSC2DBlockReadAddrPayload
; SIMD32: ({{[0-9]+}}, 960 {{.*}} OG:{{.*}} %b = call <8 x i32> @llvm.genx.GenISA.LSC2DBlockReadAddrPayload

define spir_kernel void @payload_live_in(ptr addrspace(1) %dst, i64 %base, <8 x i16> %a) {
entry:
  %p = call ptr @llvm.genx.GenISA.LSC2DBlockCreateAddrPayload.p0(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 0, i32 32, i32 8, i32 1)
  br label %next

next:
  %b = call <8 x i32> @llvm.genx.GenISA.LSC2DBlockReadAddrPayload.v8i32.p0(ptr %p, i32 0, i32 0, i32 32, i32 8, i32 8, i32 1, i1 false, i1 false, i32 0)
  %d = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> %b, i32 11, i32 11, i32 8, i32 8, i1 false)
  store <8 x float> %d, ptr addrspace(1) %dst, align 32
  store i64 %base, ptr addrspace(1) %dst, align 8
  ret void
}

declare <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float>, <8 x i16>, <8 x i32>, i32, i32, i32, i32, i1)
declare ptr @llvm.genx.GenISA.LSC2DBlockCreateAddrPayload.p0(i64, i32, i32, i32, i32, i32, i32, i32, i32)
declare ptr @llvm.genx.GenISA.LSC2DBlockCopyAddrPayload.p0(ptr)
declare <8 x i32> @llvm.genx.GenISA.LSC2DBlockReadAddrPayload.v8i32.p0(ptr, i32, i32, i32, i32, i32, i32, i1, i1, i32)
