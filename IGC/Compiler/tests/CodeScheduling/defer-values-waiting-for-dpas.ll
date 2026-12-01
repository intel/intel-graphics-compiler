;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
;
; REQUIRES: regkeys
;
; RUN: igc_opt --opaque-pointers -platformCri --regkey ForceOCLSIMDWidth=16 --regkey DisableCodeScheduling=0 \
; RUN:   --regkey EnableCodeSchedulingIfNoSpills=1 --regkey CodeSchedulingRPThreshold=-512 \
; RUN:   --regkey CodeSchedulingForceRPOnly=1 --regkey CodeSchedulingGreedyRPHigherRPCommit=1 \
; RUN:   --igc-code-scheduling --verify -S %s | FileCheck %s
;
; Choosing by register pressure defers an instruction while every use of its
; result waits for an unscheduled DPAS: the mask compare and select go after the
; 2D block reads and the DPAS that the mask is added to.

; CHECK-LABEL: @mask_waits_for_dpas(
; CHECK:       %a = call <8 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v8i16
; CHECK:       %b = call <8 x i32> @llvm.genx.GenISA.LSC2DBlockRead.v8i32
; CHECK:       %d = call <8 x float> @llvm.genx.GenISA.sub.group.dpas
; CHECK:       %lid = call i16 @llvm.genx.GenISA.simdLaneId()
; CHECK:       %m = select i1 %c
; CHECK:       %r = fadd float %x, %m

define spir_kernel void @mask_waits_for_dpas(ptr addrspace(1) %A, ptr addrspace(1) %dst, i32 %row) {
entry:
  %base = ptrtoint ptr addrspace(1) %A to i64
  br label %body

body:
  %a = call <8 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v8i16(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 0, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %b = call <8 x i32> @llvm.genx.GenISA.LSC2DBlockRead.v8i32(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 64, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %d = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> %b, i32 11, i32 11, i32 8, i32 8, i1 false)
  %lid = call i16 @llvm.genx.GenISA.simdLaneId()
  %col = zext i16 %lid to i32
  %c = icmp slt i32 %row, %col
  %m = select i1 %c, float -1.000000e+06, float 0.000000e+00
  %x = extractelement <8 x float> %d, i32 0
  %r = fadd float %x, %m
  store float %r, ptr addrspace(1) %dst, align 4
  br label %exit

exit:
  ret void
}

; The mask is stored without a DPAS result, so it is not deferred.

; CHECK-LABEL: @mask_without_dpas(
; CHECK:       %lid = call i16 @llvm.genx.GenISA.simdLaneId()
; CHECK:       %m = select i1 %c
; CHECK:       %a = call <8 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v8i16

define spir_kernel void @mask_without_dpas(ptr addrspace(1) %A, ptr addrspace(1) %dst, ptr addrspace(1) %dst2, i32 %row) {
entry:
  %base = ptrtoint ptr addrspace(1) %A to i64
  br label %body

body:
  %a = call <8 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v8i16(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 0, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %b = call <8 x i32> @llvm.genx.GenISA.LSC2DBlockRead.v8i32(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 64, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %d = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> %b, i32 11, i32 11, i32 8, i32 8, i1 false)
  %lid = call i16 @llvm.genx.GenISA.simdLaneId()
  %col = zext i16 %lid to i32
  %c = icmp slt i32 %row, %col
  %m = select i1 %c, float -1.000000e+06, float 0.000000e+00
  store float %m, ptr addrspace(1) %dst2, align 4
  %x = extractelement <8 x float> %d, i32 0
  store float %x, ptr addrspace(1) %dst, align 4
  br label %exit

exit:
  ret void
}

; The products release the first DPAS result together, so they are not
; deferred, although their sums wait for the second DPAS.

; CHECK-LABEL: @elements_of_dpas_result(
; CHECK:       %d1 = call <8 x float> @llvm.genx.GenISA.sub.group.dpas
; CHECK:       %s0 = fmul float %e0
; CHECK:       %a2 = call <8 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v8i16
; CHECK:       %d2 = call <8 x float> @llvm.genx.GenISA.sub.group.dpas

define spir_kernel void @elements_of_dpas_result(ptr addrspace(1) %A, ptr addrspace(1) %dst) {
entry:
  %base = ptrtoint ptr addrspace(1) %A to i64
  br label %body

body:
  %a = call <8 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v8i16(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 0, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %b = call <8 x i32> @llvm.genx.GenISA.LSC2DBlockRead.v8i32(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 64, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %d1 = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> %b, i32 11, i32 11, i32 8, i32 8, i1 false)
  %a2 = call <8 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v8i16(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 8, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %c = call <8 x i32> @llvm.genx.GenISA.LSC2DBlockRead.v8i32(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 128, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %d2 = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float> zeroinitializer, <8 x i16> %a2, <8 x i32> %c, i32 11, i32 11, i32 8, i32 8, i1 false)
  %e0 = extractelement <8 x float> %d1, i32 0
  %e1 = extractelement <8 x float> %d1, i32 1
  %e2 = extractelement <8 x float> %d1, i32 2
  %e3 = extractelement <8 x float> %d1, i32 3
  %e4 = extractelement <8 x float> %d1, i32 4
  %e5 = extractelement <8 x float> %d1, i32 5
  %e6 = extractelement <8 x float> %d1, i32 6
  %e7 = extractelement <8 x float> %d1, i32 7
  %s0 = fmul float %e0, 2.000000e+00
  %s1 = fmul float %e1, 2.000000e+00
  %s2 = fmul float %e2, 2.000000e+00
  %s3 = fmul float %e3, 2.000000e+00
  %s4 = fmul float %e4, 2.000000e+00
  %s5 = fmul float %e5, 2.000000e+00
  %s6 = fmul float %e6, 2.000000e+00
  %s7 = fmul float %e7, 2.000000e+00
  %x = extractelement <8 x float> %d2, i32 0
  %t0 = fadd float %x, %s0
  %t1 = fadd float %t0, %s1
  %t2 = fadd float %t1, %s2
  %t3 = fadd float %t2, %s3
  %t4 = fadd float %t3, %s4
  %t5 = fadd float %t4, %s5
  %t6 = fadd float %t5, %s6
  %t7 = fadd float %t6, %s7
  store float %t7, ptr addrspace(1) %dst, align 4
  br label %exit

exit:
  ret void
}

; The mask waits only for %d1, so it goes right after %d1, before the 2D block
; reads of %d2.

; CHECK-LABEL: @mask_after_its_dpas(
; CHECK:       %d1 = call <8 x float> @llvm.genx.GenISA.sub.group.dpas
; CHECK:       %m = select i1 %c
; CHECK:       %a2 = call <8 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v8i16
; CHECK:       %d2 = call <8 x float> @llvm.genx.GenISA.sub.group.dpas

define spir_kernel void @mask_after_its_dpas(ptr addrspace(1) %A, ptr addrspace(1) %dst, ptr addrspace(1) %dst2, i32 %row) {
entry:
  %base = ptrtoint ptr addrspace(1) %A to i64
  br label %body

body:
  %a = call <8 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v8i16(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 0, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %b = call <8 x i32> @llvm.genx.GenISA.LSC2DBlockRead.v8i32(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 64, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %d1 = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> %b, i32 11, i32 11, i32 8, i32 8, i1 false)
  %a2 = call <8 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v8i16(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 8, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %b2 = call <8 x i32> @llvm.genx.GenISA.LSC2DBlockRead.v8i32(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 128, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %d2 = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float> zeroinitializer, <8 x i16> %a2, <8 x i32> %b2, i32 11, i32 11, i32 8, i32 8, i1 false)
  %lid = call i16 @llvm.genx.GenISA.simdLaneId()
  %col = zext i16 %lid to i32
  %c = icmp slt i32 %row, %col
  %m = select i1 %c, float -1.000000e+06, float 0.000000e+00
  %x = extractelement <8 x float> %d1, i32 0
  %r = fadd float %x, %m
  store float %r, ptr addrspace(1) %dst, align 4
  store <8 x float> %d2, ptr addrspace(1) %dst2, align 4
  br label %exit

exit:
  ret void
}

; A PHI also carries the mask to the next iteration, so the mask is not deferred.

; CHECK-LABEL: @mask_carried_by_phi(
; CHECK:       %m = select i1 %c
; CHECK:       %a = call <8 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v8i16

define spir_kernel void @mask_carried_by_phi(ptr addrspace(1) %A, ptr addrspace(1) %dst, i32 %row, i32 %n) {
entry:
  %base = ptrtoint ptr addrspace(1) %A to i64
  br label %loop

loop:
  %i = phi i32 [ 0, %entry ], [ %i.next, %loop ]
  %prev = phi float [ 0.000000e+00, %entry ], [ %m, %loop ]
  %a = call <8 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v8i16(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 0, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %b = call <8 x i32> @llvm.genx.GenISA.LSC2DBlockRead.v8i32(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 64, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %d = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> %b, i32 11, i32 11, i32 8, i32 8, i1 false)
  %lid = call i16 @llvm.genx.GenISA.simdLaneId()
  %col = zext i16 %lid to i32
  %c = icmp slt i32 %row, %col
  %m = select i1 %c, float -1.000000e+06, float %prev
  %x = extractelement <8 x float> %d, i32 0
  %r = fadd float %x, %m
  store float %r, ptr addrspace(1) %dst, align 4
  %i.next = add i32 %i, 1
  %cond = icmp slt i32 %i.next, %n
  br i1 %cond, label %loop, label %exit

exit:
  ret void
}

; A DPAS is never deferred, although every use of %d1 needs %d1, an
; unscheduled DPAS.

; CHECK-LABEL: @dpas_with_non_dpas_use(
; CHECK:       %d1 = call <8 x i16> @llvm.genx.GenISA.sub.group.dpas
; CHECK:       %d2 = call <8 x float> @llvm.genx.GenISA.sub.group.dpas

define spir_kernel void @dpas_with_non_dpas_use(ptr addrspace(1) %A, ptr addrspace(1) %dst, ptr addrspace(1) %dst2) {
entry:
  %base = ptrtoint ptr addrspace(1) %A to i64
  br label %body

body:
  %a = call <8 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v8i16(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 0, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %b = call <8 x i32> @llvm.genx.GenISA.LSC2DBlockRead.v8i32(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 64, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %d1 = call <8 x i16> @llvm.genx.GenISA.sub.group.dpas.v8i16.v8i16.v8i16.v8i32(<8 x i16> zeroinitializer, <8 x i16> %a, <8 x i32> %b, i32 11, i32 11, i32 8, i32 8, i1 false)
  %d2 = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> %b, i32 11, i32 11, i32 8, i32 8, i1 false)
  %d3 = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float> %d2, <8 x i16> %a, <8 x i32> %b, i32 11, i32 11, i32 8, i32 8, i1 false)
  %x1 = add <8 x i16> %d1, <i16 2, i16 2, i16 2, i16 2, i16 2, i16 2, i16 2, i16 2>
  store <8 x i16> %x1, ptr addrspace(1) %dst, align 4
  store <8 x float> %d3, ptr addrspace(1) %dst2, align 4
  br label %exit

exit:
  ret void
}

; %h is the last use of the wider %w, so it frees registers and is not
; deferred, although its use waits for the DPAS.

; CHECK-LABEL: @freeing_instruction_not_deferred(
; CHECK:       %h = trunc i64 %w to i16
; CHECK:       %a = call <8 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v8i16

define spir_kernel void @freeing_instruction_not_deferred(ptr addrspace(1) %A, ptr addrspace(1) %dst, ptr addrspace(1) %dst2) {
entry:
  %base = ptrtoint ptr addrspace(1) %A to i64
  br label %body

body:
  %lid = call i16 @llvm.genx.GenISA.simdLaneId()
  %w = zext i16 %lid to i64
  store i64 %w, ptr addrspace(1) %dst2, align 8
  %a = call <8 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v8i16(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 0, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %b = call <8 x i32> @llvm.genx.GenISA.LSC2DBlockRead.v8i32(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 64, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %d = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> %b, i32 11, i32 11, i32 8, i32 8, i1 false)
  %h = trunc i64 %w to i16
  %f = uitofp i16 %h to float
  %x = extractelement <8 x float> %d, i32 0
  %r = fadd float %x, %f
  store float %r, ptr addrspace(1) %dst, align 4
  br label %exit

exit:
  ret void
}

declare <8 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v8i16(i64, i32, i32, i32, i32, i32, i32, i32, i32, i32, i1, i1, i32)
declare <8 x i32> @llvm.genx.GenISA.LSC2DBlockRead.v8i32(i64, i32, i32, i32, i32, i32, i32, i32, i32, i32, i1, i1, i32)
declare <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float>, <8 x i16>, <8 x i32>, i32, i32, i32, i32, i1)
declare <8 x i16> @llvm.genx.GenISA.sub.group.dpas.v8i16.v8i16.v8i16.v8i32(<8 x i16>, <8 x i16>, <8 x i32>, i32, i32, i32, i32, i1)
declare i16 @llvm.genx.GenISA.simdLaneId()

