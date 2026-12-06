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
; RUN: igc_opt --opaque-pointers --regkey DisableCodeScheduling=0 --regkey EnableCodeSchedulingIfNoSpills=1 \
; RUN:   --regkey PrintToConsole=1 --regkey DumpCodeScheduling=1 --regkey CodeSchedulingRPThreshold=-512 \
; RUN:   --regkey ForceOCLSIMDWidth=16 --regkey CodeSchedulingForceRPOnly=1 --igc-code-scheduling -disable-output %s 2>&1 \
; RUN:   | FileCheck %s
;
; %a is wider than PrioritizeLoadsThatUnlockDPASesHighRP_MaxLoadSize and is the
; other operand of both DPAS. No narrow read unlocks a DPAS. After %b0, %a
; unlocks %d0 and releases %b0, so it goes before %b1.
;
; CHECK-LABEL: Function wide_read_unlocks_dpas
; CHECK: Greedy RP attempt
; CHECK: RP:{{.*}} %b0 = call
; CHECK-NEXT: RP:{{.*}} %a = call
; CHECK-NEXT: RP:{{.*}} %d0 = call
; CHECK-NEXT: RP:{{.*}} %b1 = call

define spir_kernel void @wide_read_unlocks_dpas(ptr addrspace(1) %A, ptr addrspace(1) %dst) {
entry:
  %base = ptrtoint ptr addrspace(1) %A to i64
  br label %next
next:
  %b0 = call <8 x i32> @llvm.genx.GenISA.LSC2DBlockRead.v8i32(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 64, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %b1 = call <8 x i32> @llvm.genx.GenISA.LSC2DBlockRead.v8i32(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 80, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %a = call <64 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v64i16(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 0, i32 16, i32 16, i32 32, i32 2, i1 false, i1 false, i32 4)
  %d0 = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v64i16.v8i32(<8 x float> zeroinitializer, <64 x i16> %a, <8 x i32> %b0, i32 1, i32 1, i32 1, i32 1, i1 false)
  %d1 = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v64i16.v8i32(<8 x float> %d0, <64 x i16> %a, <8 x i32> %b1, i32 1, i32 1, i32 1, i32 1, i1 false)
  store <8 x float> %d1, ptr addrspace(1) %dst, align 32
  ret void
}

; %b feeds the DPAS of both wide reads. After %b, %a0 unlocks %d0, but %b
; stays live for %d1, so %a0 does not go first. After %c, %a1 unlocks %d2 and
; releases %c.
;
; CHECK-LABEL: Function wide_read_shared_narrow_read
; CHECK: Greedy RP attempt
; CHECK: RP:{{.*}} %b = call
; CHECK-NEXT: RP:{{.*}} %c = call
; CHECK-NEXT: RP:{{.*}} %a1 = call

define spir_kernel void @wide_read_shared_narrow_read(ptr addrspace(1) %A, ptr addrspace(1) %dst) {
entry:
  %base = ptrtoint ptr addrspace(1) %A to i64
  br label %next
next:
  %b = call <8 x i32> @llvm.genx.GenISA.LSC2DBlockRead.v8i32(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 64, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %c = call <8 x i32> @llvm.genx.GenISA.LSC2DBlockRead.v8i32(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 80, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %a0 = call <64 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v64i16(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 0, i32 16, i32 16, i32 32, i32 2, i1 false, i1 false, i32 4)
  %a1 = call <64 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v64i16(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 32, i32 16, i32 16, i32 32, i32 2, i1 false, i1 false, i32 4)
  %d0 = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v64i16.v8i32(<8 x float> zeroinitializer, <64 x i16> %a0, <8 x i32> %b, i32 1, i32 1, i32 1, i32 1, i1 false)
  %d1 = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v64i16.v8i32(<8 x float> zeroinitializer, <64 x i16> %a1, <8 x i32> %b, i32 1, i32 1, i32 1, i32 1, i1 false)
  %d2 = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v64i16.v8i32(<8 x float> zeroinitializer, <64 x i16> %a1, <8 x i32> %c, i32 1, i32 1, i32 1, i32 1, i1 false)
  %s0 = fadd <8 x float> %d0, %d1
  %s = fadd <8 x float> %s0, %d2
  store <8 x float> %s, ptr addrspace(1) %dst, align 32
  ret void
}

declare <8 x i32> @llvm.genx.GenISA.LSC2DBlockRead.v8i32(i64, i32, i32, i32, i32, i32, i32, i32, i32, i32, i1, i1, i32)
declare <64 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v64i16(i64, i32, i32, i32, i32, i32, i32, i32, i32, i32, i1, i1, i32)
declare <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v64i16.v8i32(<8 x float>, <64 x i16>, <8 x i32>, i32, i32, i32, i32, i1)
