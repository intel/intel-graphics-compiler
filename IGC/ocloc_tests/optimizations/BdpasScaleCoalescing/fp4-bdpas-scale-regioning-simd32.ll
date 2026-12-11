;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; REQUIRES: cri-supported, regkeys, llvm-16-plus
; RUN: llvm-as %s -o %t.bc
; RUN: ocloc compile -llvm_input -file %t.bc -device cri -output_no_suffix -output %t.bin -options "-igc_opts 'EnableOpaquePointersBackend=1,EnableFP4Dpas=1,EnableBdpasScaleCoalescing=1,DumpVISAASMToConsole=1'" 2>&1 | FileCheck %s --check-prefix=CHECK-ASM

; Packed scale regions have a SIMD16 layout. A sub-group size 32 kernel with
; complete two-A by two-B FP4 rectangles keeps the ordinary lowering: every
; BDPAS reads its own GRF-aligned copy of both scales at offset 0, the i16 scale
; loads are not paired, and no byte-swizzle moves are emitted.

; CHECK-ASM: .kernel "simd32_scale_regioning"
; CHECK-ASM-NOT: .64:d16u32
; CHECK-ASM-NOT: mov (M1_NM, 32) {{.*}}<4;1,0>
; CHECK-ASM-COUNT-8: bdpas.e2m1.e2m1.8.8 (M1, 16) {{[^ ]+}} {{[^ ]+}} {{[^ ]+}} {{[^ ]+}} {{[A-Za-z0-9_]+}}(0,0) {{[A-Za-z0-9_]+}}(0,0)
; CHECK-ASM-NOT: bdpas.e2m1
; CHECK-ASM: Build succeeded.

target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v512:512:512-v1024:1024:1024"
target triple = "spir64-unknown-unknown"

define spir_kernel void @simd32_scale_regioning(
    ptr addrspace(1) %a.ptr, ptr addrspace(1) %b.ptr,
    ptr addrspace(1) %i16a0.ptr, ptr addrspace(1) %i16a1.ptr,
    ptr addrspace(1) %i16b0.ptr, ptr addrspace(1) %i16b1.ptr,
    ptr addrspace(1) %i8a00.ptr, ptr addrspace(1) %i8a01.ptr,
    ptr addrspace(1) %i8a10.ptr, ptr addrspace(1) %i8a11.ptr,
    ptr addrspace(1) %i8b00.ptr, ptr addrspace(1) %i8b01.ptr,
    ptr addrspace(1) %i8b10.ptr, ptr addrspace(1) %i8b11.ptr,
    ptr addrspace(1) %out) !intel_reqd_sub_group_size !4 {
entry:
  %lane16 = call i16 @llvm.genx.GenISA.simdLaneId()
  %lane = zext i16 %lane16 to i64

  %a.lane = getelementptr <4 x i16>, ptr addrspace(1) %a.ptr, i64 %lane
  %b.lane = getelementptr <4 x i32>, ptr addrspace(1) %b.ptr, i64 %lane
  %a = load <4 x i16>, ptr addrspace(1) %a.lane, align 8
  %b = load <4 x i32>, ptr addrspace(1) %b.lane, align 16

  %i16a0.lane = getelementptr i16, ptr addrspace(1) %i16a0.ptr, i64 %lane
  %i16a1.lane = getelementptr i16, ptr addrspace(1) %i16a1.ptr, i64 %lane
  %i16b0.lane = getelementptr i16, ptr addrspace(1) %i16b0.ptr, i64 %lane
  %i16b1.lane = getelementptr i16, ptr addrspace(1) %i16b1.ptr, i64 %lane
  %i16a0.raw = load i16, ptr addrspace(1) %i16a0.lane, align 2
  %i16a1.raw = load i16, ptr addrspace(1) %i16a1.lane, align 2
  %i16b0.raw = load i16, ptr addrspace(1) %i16b0.lane, align 2
  %i16b1.raw = load i16, ptr addrspace(1) %i16b1.lane, align 2
  %i16a0 = bitcast i16 %i16a0.raw to <2 x i8>
  %i16a1 = bitcast i16 %i16a1.raw to <2 x i8>
  %i16b0 = bitcast i16 %i16b0.raw to <2 x i8>
  %i16b1 = bitcast i16 %i16b1.raw to <2 x i8>

  %i8a00.lane = getelementptr i8, ptr addrspace(1) %i8a00.ptr, i64 %lane
  %i8a01.lane = getelementptr i8, ptr addrspace(1) %i8a01.ptr, i64 %lane
  %i8a10.lane = getelementptr i8, ptr addrspace(1) %i8a10.ptr, i64 %lane
  %i8a11.lane = getelementptr i8, ptr addrspace(1) %i8a11.ptr, i64 %lane
  %i8b00.lane = getelementptr i8, ptr addrspace(1) %i8b00.ptr, i64 %lane
  %i8b01.lane = getelementptr i8, ptr addrspace(1) %i8b01.ptr, i64 %lane
  %i8b10.lane = getelementptr i8, ptr addrspace(1) %i8b10.ptr, i64 %lane
  %i8b11.lane = getelementptr i8, ptr addrspace(1) %i8b11.ptr, i64 %lane
  %i8a00 = load i8, ptr addrspace(1) %i8a00.lane, align 1
  %i8a01 = load i8, ptr addrspace(1) %i8a01.lane, align 1
  %i8a10 = load i8, ptr addrspace(1) %i8a10.lane, align 1
  %i8a11 = load i8, ptr addrspace(1) %i8a11.lane, align 1
  %i8b00 = load i8, ptr addrspace(1) %i8b00.lane, align 1
  %i8b01 = load i8, ptr addrspace(1) %i8b01.lane, align 1
  %i8b10 = load i8, ptr addrspace(1) %i8b10.lane, align 1
  %i8b11 = load i8, ptr addrspace(1) %i8b11.lane, align 1
  %i8a0.0 = insertelement <2 x i8> poison, i8 %i8a00, i32 0
  %i8a0 = insertelement <2 x i8> %i8a0.0, i8 %i8a01, i32 1
  %i8a1.0 = insertelement <2 x i8> poison, i8 %i8a10, i32 0
  %i8a1 = insertelement <2 x i8> %i8a1.0, i8 %i8a11, i32 1
  %i8b0.0 = insertelement <2 x i8> poison, i8 %i8b00, i32 0
  %i8b0 = insertelement <2 x i8> %i8b0.0, i8 %i8b01, i32 1
  %i8b1.0 = insertelement <2 x i8> poison, i8 %i8b10, i32 0
  %i8b1 = insertelement <2 x i8> %i8b1.0, i8 %i8b11, i32 1

  %r00.1 = call <4 x float> @llvm.genx.GenISA.sub.group.bdpas.v4f32.v4f32.v4i16.v4i32.v2i8.v2i8(
      <4 x float> zeroinitializer, <4 x i16> %a, <4 x i32> %b,
      <2 x i8> %i16a0, <2 x i8> %i16b0, i32 13, i32 13
  )
  %r01.1 = call <4 x float> @llvm.genx.GenISA.sub.group.bdpas.v4f32.v4f32.v4i16.v4i32.v2i8.v2i8(
      <4 x float> zeroinitializer, <4 x i16> %a, <4 x i32> %b,
      <2 x i8> %i16a0, <2 x i8> %i16b1, i32 13, i32 13
  )
  %r10.1 = call <4 x float> @llvm.genx.GenISA.sub.group.bdpas.v4f32.v4f32.v4i16.v4i32.v2i8.v2i8(
      <4 x float> zeroinitializer, <4 x i16> %a, <4 x i32> %b,
      <2 x i8> %i16a1, <2 x i8> %i16b0, i32 13, i32 13
  )
  %r11.1 = call <4 x float> @llvm.genx.GenISA.sub.group.bdpas.v4f32.v4f32.v4i16.v4i32.v2i8.v2i8(
      <4 x float> zeroinitializer, <4 x i16> %a, <4 x i32> %b,
      <2 x i8> %i16a1, <2 x i8> %i16b1, i32 13, i32 13
  )
  %r00 = call <4 x float> @llvm.genx.GenISA.sub.group.bdpas.v4f32.v4f32.v4i16.v4i32.v2i8.v2i8(
      <4 x float> %r00.1, <4 x i16> %a, <4 x i32> %b,
      <2 x i8> %i8a0, <2 x i8> %i8b0, i32 13, i32 13
  )
  %r01 = call <4 x float> @llvm.genx.GenISA.sub.group.bdpas.v4f32.v4f32.v4i16.v4i32.v2i8.v2i8(
      <4 x float> %r01.1, <4 x i16> %a, <4 x i32> %b,
      <2 x i8> %i8a0, <2 x i8> %i8b1, i32 13, i32 13
  )
  %r10 = call <4 x float> @llvm.genx.GenISA.sub.group.bdpas.v4f32.v4f32.v4i16.v4i32.v2i8.v2i8(
      <4 x float> %r10.1, <4 x i16> %a, <4 x i32> %b,
      <2 x i8> %i8a1, <2 x i8> %i8b0, i32 13, i32 13
  )
  %r11 = call <4 x float> @llvm.genx.GenISA.sub.group.bdpas.v4f32.v4f32.v4i16.v4i32.v2i8.v2i8(
      <4 x float> %r11.1, <4 x i16> %a, <4 x i32> %b,
      <2 x i8> %i8a1, <2 x i8> %i8b1, i32 13, i32 13
  )

  %out1 = getelementptr <4 x float>, ptr addrspace(1) %out, i64 1
  %out2 = getelementptr <4 x float>, ptr addrspace(1) %out, i64 2
  %out3 = getelementptr <4 x float>, ptr addrspace(1) %out, i64 3
  store <4 x float> %r00, ptr addrspace(1) %out, align 16
  store <4 x float> %r01, ptr addrspace(1) %out1, align 16
  store <4 x float> %r10, ptr addrspace(1) %out2, align 16
  store <4 x float> %r11, ptr addrspace(1) %out3, align 16
  ret void
}

declare <4 x float> @llvm.genx.GenISA.sub.group.bdpas.v4f32.v4f32.v4i16.v4i32.v2i8.v2i8(
    <4 x float>, <4 x i16>, <4 x i32>, <2 x i8>, <2 x i8>, i32, i32
)
declare i16 @llvm.genx.GenISA.simdLaneId()

!igc.functions = !{!0}
!0 = !{ptr @simd32_scale_regioning, !1}
!1 = !{!2, !3}
!2 = !{!"function_type", i32 0}
!3 = !{!"sub_group_size", i32 32}
!4 = !{i32 32}
