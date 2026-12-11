;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; REQUIRES: cri-supported, regkeys, llvm-16-plus
; RUN: llvm-as %s -o %t.bc
; RUN: ocloc compile -llvm_input -file %t.bc -device cri -output_no_suffix -output %t.bin -options "-igc_opts 'EnableOpaquePointersBackend=1,EnableFP4Dpas=1,DumpVISAASMToConsole=1'" 2>&1 | FileCheck %s --check-prefix=CHECK-ASM

; The packed regions are elements 1 to 4 of 2D block-read payloads. They alias
; the payloads at byte offset 16, which is not GRF-aligned, so the scales are
; copied into strided temporaries. The copies must read the payload rows 1 and
; 3 (bytes 16 and 48 of the payload), and the temporaries must be GRF-aligned.

; CHECK-ASM: .kernel "fp4_bdpas_scale_regioning_unaligned_payload"
; CHECK-ASM-DAG: .decl [[B_SCALE:[A-Za-z0-9_]+]] v_type=G type=ub num_elts=48 align=wordx32
; CHECK-ASM-DAG: .decl [[A_SCALE:[A-Za-z0-9_]+]] v_type=G type=ub num_elts=40 align=wordx32
; CHECK-ASM: mov (M1_NM, 16) [[B_SCALE]](0,0)<1> [[B_SRC:[A-Za-z0-9_]+]](0,16)<1;1,0>
; CHECK-ASM: mov (M1_NM, 16) [[B_SCALE]](0,32)<1> [[B_SRC]](0,48)<1;1,0>
; CHECK-ASM: mov (M1_NM, 8) [[A_SCALE]](0,0)<1> [[A_SRC:[A-Za-z0-9_]+]](0,16)<1;1,0>
; CHECK-ASM: mov (M1_NM, 8) [[A_SCALE]](0,32)<1> [[A_SRC]](0,48)<1;1,0>
; CHECK-ASM: bdpas.e2m1.e2m1.8.8 {{.*}} [[B_SCALE]](0,0) [[A_SCALE]](0,0)

target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v512:512:512-v1024:1024:1024"
target triple = "spir64-unknown-unknown"

define spir_kernel void @fp4_bdpas_scale_regioning_unaligned_payload(
    ptr addrspace(1) nocapture readonly %a_ptr,
    ptr addrspace(1) nocapture readonly %b_ptr,
    i64 %scale_a_addr,
    i64 %scale_b_addr,
    ptr addrspace(1) nocapture %out) #0 !kernel_arg_addr_space !0 !kernel_arg_access_qual !1 !kernel_arg_type !2 !kernel_arg_type_qual !3 !kernel_arg_base_type !2 !intel_reqd_sub_group_size !4 {
entry:
  %a = load <8 x i16>, ptr addrspace(1) %a_ptr, align 16
  %b = load <8 x i32>, ptr addrspace(1) %b_ptr, align 32
  %pa = call <32 x i8> @llvm.genx.GenISA.LSC2DBlockRead.v32i8(i64 %scale_a_addr, i32 63, i32 63, i32 63, i32 0, i32 0, i32 8, i32 16, i32 32, i32 1, i1 false, i1 false, i32 0)
  %pb = call <16 x i8> @llvm.genx.GenISA.LSC2DBlockRead.v16i8(i64 %scale_b_addr, i32 63, i32 63, i32 63, i32 0, i32 0, i32 8, i32 16, i32 16, i32 1, i1 false, i1 false, i32 0)
  %scale_a = shufflevector <32 x i8> %pa, <32 x i8> poison, <4 x i32> <i32 1, i32 2, i32 3, i32 4>
  %scale_b = shufflevector <16 x i8> %pb, <16 x i8> poison, <4 x i32> <i32 1, i32 2, i32 3, i32 4>
  %result = call <8 x float> @llvm.genx.GenISA.sub.group.bdpas.packed.v8f32.v8f32.v8i16.v8i32.v4i8.v4i8(
      <8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> %b,
      <4 x i8> %scale_a, <4 x i8> %scale_b, i32 13, i32 13,
      i32 0, i32 0)
  store <8 x float> %result, ptr addrspace(1) %out, align 32
  ret void
}

declare <32 x i8> @llvm.genx.GenISA.LSC2DBlockRead.v32i8(i64, i32, i32, i32, i32, i32, i32, i32, i32, i32, i1, i1, i32)
declare <16 x i8> @llvm.genx.GenISA.LSC2DBlockRead.v16i8(i64, i32, i32, i32, i32, i32, i32, i32, i32, i32, i1, i1, i32)
declare <8 x float> @llvm.genx.GenISA.sub.group.bdpas.packed.v8f32.v8f32.v8i16.v8i32.v4i8.v4i8(
    <8 x float>, <8 x i16>, <8 x i32>, <4 x i8>, <4 x i8>, i32, i32,
    i32, i32)

attributes #0 = { nounwind }

!0 = !{i32 1, i32 1, i32 0, i32 0, i32 1}
!1 = !{!"none", !"none", !"none", !"none", !"none"}
!2 = !{!"short8*", !"int8*", !"long", !"long", !"float8*"}
!3 = !{!"", !"", !"", !"", !""}
!4 = !{i32 16}
