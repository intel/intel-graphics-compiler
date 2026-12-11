;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; REQUIRES: cri-supported, debug, regkeys, llvm-16-plus
; RUN: llvm-as %s -o %t.bc
; RUN: not ocloc compile -llvm_input -file %t.bc -device cri -options "-igc_opts 'EnableOpaquePointersBackend=1,EnableFP4Dpas=1'" 2>&1 | FileCheck %s --check-prefix=CHECK-ERR

; The packed FP4 intrinsic requires a SIMD16 physical layout. A SIMD32 request
; must terminate compilation rather than be silently reinterpreted.

; Builds without assert messages print only "internal compiler error".
; CHECK-ERR: {{Packed FP4 BDPAS scale layout is invalid|internal compiler error}}

target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-v16:16:16-v32:32:32-v64:64:64-v128:128:128-v256:256:256-v512:512:512-v1024:1024:1024"
target triple = "spir64-unknown-unknown"

define spir_kernel void @invalid_packed_simd32(ptr addrspace(1) %a_ptr, ptr addrspace(1) %b_ptr, ptr addrspace(1) %sa_ptr, ptr addrspace(1) %sb_ptr, ptr addrspace(1) %out) #0 !intel_reqd_sub_group_size !0 {
  %lane16 = call i16 @llvm.genx.GenISA.simdLaneId()
  %lane = zext i16 %lane16 to i64
  %a = load <4 x i16>, ptr addrspace(1) %a_ptr, align 8
  %b = load <4 x i32>, ptr addrspace(1) %b_ptr, align 16
  %sa.gep = getelementptr <4 x i8>, ptr addrspace(1) %sa_ptr, i64 %lane
  %sb.gep = getelementptr <4 x i8>, ptr addrspace(1) %sb_ptr, i64 %lane
  %sa = load <4 x i8>, ptr addrspace(1) %sa.gep, align 4
  %sb = load <4 x i8>, ptr addrspace(1) %sb.gep, align 4
  %r = call <4 x float> @llvm.genx.GenISA.sub.group.bdpas.packed.v4f32.v4f32.v4i16.v4i32.v4i8.v4i8(
      <4 x float> zeroinitializer, <4 x i16> %a, <4 x i32> %b,
      <4 x i8> %sa, <4 x i8> %sb, i32 13, i32 13,
      i32 0, i32 0)
  store <4 x float> %r, ptr addrspace(1) %out, align 16
  ret void
}

declare i16 @llvm.genx.GenISA.simdLaneId()
declare <4 x float> @llvm.genx.GenISA.sub.group.bdpas.packed.v4f32.v4f32.v4i16.v4i32.v4i8.v4i8(
    <4 x float>, <4 x i16>, <4 x i32>, <4 x i8>, <4 x i8>, i32, i32,
    i32, i32)
attributes #0 = { nounwind }
!0 = !{i32 32}
