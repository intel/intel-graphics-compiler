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
; RUN:   --regkey ForceOCLSIMDWidth=16 --igc-code-scheduling -disable-output %s 2>&1 | FileCheck %s
;
; EmitVISA gives a pointer its register size, which can be smaller than its
; DataLayout size. In this test the DataLayout has 64 bits for every address
; space, and a local memory pointer has 32 bits in a register. In SIMD16, a
; non-uniform local pointer takes 64 bytes and a global one 128 bytes. The load
; that is the last use of a live-in local pointer defines 64 bytes and releases
; 64 bytes.

; CHECK-LABEL: Function pointer_in_block
; CHECK: Original schedule: entry
; CHECK: ({{[0-9]+}}, 64 {{.*}} OG:{{.*}} %lp = getelementptr i8, ptr addrspace(3) %slm, i32 %i
; CHECK: ({{[0-9]+}}, 128 {{.*}} OG:{{.*}} %gp = getelementptr i8, ptr addrspace(1) %dst, i32 %i

define spir_kernel void @pointer_in_block(ptr addrspace(1) %dst, ptr addrspace(3) %slm, <8 x i16> %a, <8 x i32> %b) {
entry:
  %v = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> %b, i32 11, i32 11, i32 8, i32 8, i1 false)
  %e = extractelement <8 x float> %v, i32 0
  %i = bitcast float %e to i32
  %lp = getelementptr i8, ptr addrspace(3) %slm, i32 %i
  %gp = getelementptr i8, ptr addrspace(1) %dst, i32 %i
  %l = load float, ptr addrspace(3) %lp, align 4
  store float %l, ptr addrspace(1) %gp, align 4
  store i32 %i, ptr addrspace(1) %dst, align 4
  ret void
}

; CHECK-LABEL: Function pointer_live_in
; CHECK: Original schedule: next
; CHECK: ({{[0-9]+}}, 0 {{.*}} OG:{{.*}} %l = load float, ptr addrspace(3) %lp

define spir_kernel void @pointer_live_in(ptr addrspace(1) %dst, ptr addrspace(3) %slm, <8 x i16> %a, <8 x i32> %b) {
entry:
  %lid = call i16 @llvm.genx.GenISA.simdLaneId()
  %i = zext i16 %lid to i32
  %lp = getelementptr i8, ptr addrspace(3) %slm, i32 %i
  br label %next

next:
  %l = load float, ptr addrspace(3) %lp, align 4
  %v = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> %b, i32 11, i32 11, i32 8, i32 8, i1 false)
  %e = extractelement <8 x float> %v, i32 0
  %s = fadd float %e, %l
  store float %s, ptr addrspace(1) %dst, align 4
  ret void
}

; A vector of local pointers takes the register size per element: in SIMD16,
; 2 x 32 bits are 128 bytes.

; CHECK-LABEL: Function pointer_vector
; CHECK: Original schedule: entry
; CHECK: ({{[0-9]+}}, 128 {{.*}} OG:{{.*}} %vp = getelementptr i8, ptr addrspace(3) %slm, <2 x i32> %vi

define spir_kernel void @pointer_vector(ptr addrspace(1) %dst, ptr addrspace(3) %slm, <8 x i16> %a, <8 x i32> %b) {
entry:
  %v = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> %b, i32 11, i32 11, i32 8, i32 8, i1 false)
  %e = extractelement <8 x float> %v, i32 0
  %i = bitcast float %e to i32
  %vi0 = insertelement <2 x i32> poison, i32 %i, i32 0
  %vi = insertelement <2 x i32> %vi0, i32 %i, i32 1
  %vp = getelementptr i8, ptr addrspace(3) %slm, <2 x i32> %vi
  %p1 = extractelement <2 x ptr addrspace(3)> %vp, i32 1
  %l = load float, ptr addrspace(3) %p1, align 4
  store float %l, ptr addrspace(1) %dst, align 4
  store <2 x i32> %vi, ptr addrspace(1) %dst, align 8
  ret void
}

declare <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float>, <8 x i16>, <8 x i32>, i32, i32, i32, i32, i1)
declare i16 @llvm.genx.GenISA.simdLaneId()
