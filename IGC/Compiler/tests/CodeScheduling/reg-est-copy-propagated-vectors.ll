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
; RUN:   --regkey ForceOCLSIMDWidth=16 --igc-code-scheduling -disable-output %s 2>&1 \
; RUN:   | FileCheck %s -D#V=256
; RUN: igc_opt --opaque-pointers -platformbmg --regkey DisableCodeScheduling=0 --regkey EnableCodeSchedulingIfNoSpills=1 \
; RUN:   --regkey PrintToConsole=1 --regkey DumpCodeScheduling=1 --regkey CodeSchedulingRPThreshold=-512 \
; RUN:   --regkey ForceOCLSIMDWidth=16 --regkey ScalarAliasBBSizeThreshold=10 --igc-code-scheduling -disable-output %s 2>&1 \
; RUN:   | FileCheck %s --check-prefix=LARGE -D#V=256
;
; The register pressure estimate counts no bytes for a value that gets no GRF,
; and keeps the operands of that value live until its users are placed. V is
; the size of a non-uniform <4 x float> at SIMD16. The DPAS in each function
; only makes the block a candidate for scheduling.
;
; A vector built from computed scalars and read only element by element gets
; no GRF when other instructions read the scalars too: EmitVISA copies each
; scalar into the vector, and the vISA copy propagation makes the readers use
; the scalars and deletes the copies. Unless a function tests the readers of the
; scalars, an intrinsic (maxnum, smax) reads them as well, so only the condition
; under test decides.

; The insertelements add nothing. The fmul reads the scalars, which the maxnum
; also reads: placing it adds V for the product and releases the scalars and %s.
;
; CHECK-LABEL: Function copy_propagated
; CHECK: Original schedule: entry
; CHECK: ({{[0-9]+}}, 0 {{.*}} OG:{{.*}} %v0 = insertelement <4 x float> poison, float %c0, i32 0
; CHECK: ({{[0-9]+}}, 0 {{.*}} OG:{{.*}} %v3 = insertelement <4 x float> %v2, float %c3, i32 3
; CHECK: ({{[0-9]+}}, -[[#V]] {{.*}} OG:{{.*}} %prod = fmul fast <4 x float> %v3, %s

define spir_kernel void @copy_propagated(ptr addrspace(1) %A, ptr addrspace(1) %dst, float %scale) {
entry:
  %base = ptrtoint ptr addrspace(1) %A to i64
  %a = call <8 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v8i16(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 16, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %dpas = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> zeroinitializer, i32 1, i32 1, i32 1, i32 1, i1 false)
  store <8 x float> %dpas, ptr addrspace(1) %dst, align 32
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %idx = zext i16 %lane to i64
  %p.x0 = getelementptr inbounds float, ptr addrspace(1) %A, i64 %idx
  %x0 = load float, ptr addrspace(1) %p.x0, align 4
  %p.x1 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 64
  %x1 = load float, ptr addrspace(1) %p.x1, align 4
  %p.x2 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 128
  %x2 = load float, ptr addrspace(1) %p.x2, align 4
  %p.x3 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 192
  %x3 = load float, ptr addrspace(1) %p.x3, align 4
  %c0 = fadd fast float %x0, 1.000000e+00
  %c1 = fadd fast float %x1, 1.000000e+00
  %c2 = fadd fast float %x2, 1.000000e+00
  %c3 = fadd fast float %x3, 1.000000e+00
  %max01 = call float @llvm.maxnum.f32(float %c0, float %c1)
  %max23 = call float @llvm.maxnum.f32(float %c2, float %c3)
  %max = call float @llvm.maxnum.f32(float %max01, float %max23)
  %v0 = insertelement <4 x float> poison, float %c0, i32 0
  %v1 = insertelement <4 x float> %v0, float %c1, i32 1
  %v2 = insertelement <4 x float> %v1, float %c2, i32 2
  %v3 = insertelement <4 x float> %v2, float %c3, i32 3
  %s.ins = insertelement <4 x float> poison, float %scale, i32 0
  %s = shufflevector <4 x float> %s.ins, <4 x float> poison, <4 x i32> zeroinitializer
  %m.ins = insertelement <4 x float> poison, float %max, i32 0
  %m = shufflevector <4 x float> %m.ins, <4 x float> poison, <4 x i32> zeroinitializer
  %prod = fmul fast <4 x float> %v3, %s
  %diff = fsub fast <4 x float> %prod, %m
  %p0 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 64
  store <4 x float> %diff, ptr addrspace(1) %p0, align 16
  ret void
}

; The vector has two readers, so the scalars stay live until the later one: the
; fmul adds V for the product, and the fsub releases the scalars and %s.
;
; CHECK-LABEL: Function two_readers
; CHECK: Original schedule: entry
; CHECK: ({{[0-9]+}}, 0 {{.*}} OG:{{.*}} %v3 = insertelement <4 x float> %v2, float %c3, i32 3
; CHECK: ({{[0-9]+}}, [[#V]] {{.*}} OG:{{.*}} %prod = fmul fast <4 x float> %v3, %s
; CHECK: ({{[0-9]+}}, -[[#V]] {{.*}} OG:{{.*}} %d = fsub fast <4 x float> %s, %v3

define spir_kernel void @two_readers(ptr addrspace(1) %A, ptr addrspace(1) %dst, float %scale) {
entry:
  %base = ptrtoint ptr addrspace(1) %A to i64
  %a = call <8 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v8i16(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 16, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %dpas = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> zeroinitializer, i32 1, i32 1, i32 1, i32 1, i1 false)
  store <8 x float> %dpas, ptr addrspace(1) %dst, align 32
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %idx = zext i16 %lane to i64
  %p.x0 = getelementptr inbounds float, ptr addrspace(1) %A, i64 %idx
  %x0 = load float, ptr addrspace(1) %p.x0, align 4
  %p.x1 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 64
  %x1 = load float, ptr addrspace(1) %p.x1, align 4
  %p.x2 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 128
  %x2 = load float, ptr addrspace(1) %p.x2, align 4
  %p.x3 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 192
  %x3 = load float, ptr addrspace(1) %p.x3, align 4
  %c0 = fadd fast float %x0, 1.000000e+00
  %c1 = fadd fast float %x1, 1.000000e+00
  %c2 = fadd fast float %x2, 1.000000e+00
  %c3 = fadd fast float %x3, 1.000000e+00
  %max01 = call float @llvm.maxnum.f32(float %c0, float %c1)
  %max23 = call float @llvm.maxnum.f32(float %c2, float %c3)
  %max = call float @llvm.maxnum.f32(float %max01, float %max23)
  %v0 = insertelement <4 x float> poison, float %c0, i32 0
  %v1 = insertelement <4 x float> %v0, float %c1, i32 1
  %v2 = insertelement <4 x float> %v1, float %c2, i32 2
  %v3 = insertelement <4 x float> %v2, float %c3, i32 3
  %s.ins = insertelement <4 x float> poison, float %scale, i32 0
  %s = shufflevector <4 x float> %s.ins, <4 x float> poison, <4 x i32> zeroinitializer
  %prod = fmul fast <4 x float> %v3, %s
  %p0 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 64
  store <4 x float> %prod, ptr addrspace(1) %p0, align 16
  %p1 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 512
  store float %max, ptr addrspace(1) %p1, align 4
  %d = fsub fast <4 x float> %s, %v3
  %p2 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 1024
  store <4 x float> %d, ptr addrspace(1) %p2, align 16
  ret void
}

; In a small block, VariableReuseAnalysis may place loaded scalars in the
; vector instead of copying them, so the vector keeps its registers: the first
; insertelement adds it, and the last one releases the scalars.
;
; CHECK-LABEL: Function loaded_scalars
; CHECK: Original schedule: entry
; CHECK: ({{[0-9]+}}, [[#V]] {{.*}} OG:{{.*}} %v0 = insertelement <4 x float> poison, float %x0, i32 0
; CHECK: ({{[0-9]+}}, -[[#V]] {{.*}} OG:{{.*}} %v3 = insertelement <4 x float> %v2, float %x3, i32 3
; CHECK: ({{[0-9]+}}, -[[#V]] {{.*}} OG:{{.*}} %prod = fmul fast <4 x float> %v3, %s
;
; In a block above ScalarAliasBBSizeThreshold, the scalars are copied, and the
; vector gets no GRF.
;
; LARGE-LABEL: Function loaded_scalars
; LARGE: Original schedule: entry
; LARGE: ({{[0-9]+}}, 0 {{.*}} OG:{{.*}} %v0 = insertelement <4 x float> poison, float %x0, i32 0

define spir_kernel void @loaded_scalars(ptr addrspace(1) %A, ptr addrspace(1) %dst, float %scale) {
entry:
  %base = ptrtoint ptr addrspace(1) %A to i64
  %a = call <8 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v8i16(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 16, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %dpas = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> zeroinitializer, i32 1, i32 1, i32 1, i32 1, i1 false)
  store <8 x float> %dpas, ptr addrspace(1) %dst, align 32
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %idx = zext i16 %lane to i64
  %p.x0 = getelementptr inbounds float, ptr addrspace(1) %A, i64 %idx
  %x0 = load float, ptr addrspace(1) %p.x0, align 4
  %p.x1 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 64
  %x1 = load float, ptr addrspace(1) %p.x1, align 4
  %p.x2 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 128
  %x2 = load float, ptr addrspace(1) %p.x2, align 4
  %p.x3 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 192
  %x3 = load float, ptr addrspace(1) %p.x3, align 4
  %max01 = call float @llvm.maxnum.f32(float %x0, float %x1)
  %max23 = call float @llvm.maxnum.f32(float %x2, float %x3)
  %max = call float @llvm.maxnum.f32(float %max01, float %max23)
  %v0 = insertelement <4 x float> poison, float %x0, i32 0
  %v1 = insertelement <4 x float> %v0, float %x1, i32 1
  %v2 = insertelement <4 x float> %v1, float %x2, i32 2
  %v3 = insertelement <4 x float> %v2, float %x3, i32 3
  %s.ins = insertelement <4 x float> poison, float %scale, i32 0
  %s = shufflevector <4 x float> %s.ins, <4 x float> poison, <4 x i32> zeroinitializer
  %m.ins = insertelement <4 x float> poison, float %max, i32 0
  %m = shufflevector <4 x float> %m.ins, <4 x float> poison, <4 x i32> zeroinitializer
  %prod = fmul fast <4 x float> %v3, %s
  %diff = fsub fast <4 x float> %prod, %m
  %p0 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 64
  store <4 x float> %diff, ptr addrspace(1) %p0, align 16
  ret void
}

; When its copy into the vector is the only reader of each scalar, the vISA
; def hoisting computes the scalars directly into the vector: the vector is
; counted.
;
; CHECK-LABEL: Function single_reader
; CHECK: Original schedule: entry
; CHECK: ({{[0-9]+}}, [[#V]] {{.*}} OG:{{.*}} %v0 = insertelement <4 x float> poison, float %c0, i32 0
; CHECK: ({{[0-9]+}}, -[[#V]] {{.*}} OG:{{.*}} %v3 = insertelement <4 x float> %v2, float %c3, i32 3

define spir_kernel void @single_reader(ptr addrspace(1) %A, ptr addrspace(1) %dst, <4 x float> %w) {
entry:
  %base = ptrtoint ptr addrspace(1) %A to i64
  %a = call <8 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v8i16(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 16, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %dpas = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> zeroinitializer, i32 1, i32 1, i32 1, i32 1, i1 false)
  store <8 x float> %dpas, ptr addrspace(1) %dst, align 32
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %idx = zext i16 %lane to i64
  %p.x0 = getelementptr inbounds float, ptr addrspace(1) %A, i64 %idx
  %x0 = load float, ptr addrspace(1) %p.x0, align 4
  %p.x1 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 64
  %x1 = load float, ptr addrspace(1) %p.x1, align 4
  %p.x2 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 128
  %x2 = load float, ptr addrspace(1) %p.x2, align 4
  %p.x3 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 192
  %x3 = load float, ptr addrspace(1) %p.x3, align 4
  %c0 = fadd fast float %x0, 1.000000e+00
  %c1 = fadd fast float %x1, 1.000000e+00
  %c2 = fadd fast float %x2, 1.000000e+00
  %c3 = fadd fast float %x3, 1.000000e+00
  %v0 = insertelement <4 x float> poison, float %c0, i32 0
  %v1 = insertelement <4 x float> %v0, float %c1, i32 1
  %v2 = insertelement <4 x float> %v1, float %c2, i32 2
  %v3 = insertelement <4 x float> %v2, float %c3, i32 3
  %sum = fadd fast <4 x float> %v3, %w
  %p0 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 64
  store <4 x float> %sum, ptr addrspace(1) %p0, align 16
  ret void
}

; Besides the maxnum, fadds read the scalars. EmitVISA may compute an fadd
; into the register of a scalar, which then changes before the vector is read,
; so the copies remain: the vector is counted.
;
; CHECK-LABEL: Function binary_reader
; CHECK: Original schedule: entry
; CHECK: ({{[0-9]+}}, [[#V]] {{.*}} OG:{{.*}} %v0 = insertelement <4 x float> poison, float %c0, i32 0

define spir_kernel void @binary_reader(ptr addrspace(1) %A, ptr addrspace(1) %dst, <4 x float> %w) {
entry:
  %base = ptrtoint ptr addrspace(1) %A to i64
  %a = call <8 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v8i16(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 16, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %dpas = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> zeroinitializer, i32 1, i32 1, i32 1, i32 1, i1 false)
  store <8 x float> %dpas, ptr addrspace(1) %dst, align 32
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %idx = zext i16 %lane to i64
  %p.x0 = getelementptr inbounds float, ptr addrspace(1) %A, i64 %idx
  %x0 = load float, ptr addrspace(1) %p.x0, align 4
  %p.x1 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 64
  %x1 = load float, ptr addrspace(1) %p.x1, align 4
  %p.x2 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 128
  %x2 = load float, ptr addrspace(1) %p.x2, align 4
  %p.x3 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 192
  %x3 = load float, ptr addrspace(1) %p.x3, align 4
  %c0 = fadd fast float %x0, 1.000000e+00
  %c1 = fadd fast float %x1, 1.000000e+00
  %c2 = fadd fast float %x2, 1.000000e+00
  %c3 = fadd fast float %x3, 1.000000e+00
  %t0 = fadd fast float %c0, %c1
  %t1 = fadd fast float %c2, %c3
  %t = fadd fast float %t0, %t1
  %max01 = call float @llvm.maxnum.f32(float %c0, float %c1)
  %max23 = call float @llvm.maxnum.f32(float %c2, float %c3)
  %max = call float @llvm.maxnum.f32(float %max01, float %max23)
  %v0 = insertelement <4 x float> poison, float %c0, i32 0
  %v1 = insertelement <4 x float> %v0, float %c1, i32 1
  %v2 = insertelement <4 x float> %v1, float %c2, i32 2
  %v3 = insertelement <4 x float> %v2, float %c3, i32 3
  %sum = fadd fast <4 x float> %v3, %w
  %p0 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 64
  store <4 x float> %sum, ptr addrspace(1) %p0, align 16
  %p1 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 128
  store float %t, ptr addrspace(1) %p1, align 4
  %p2 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 192
  store float %max, ptr addrspace(1) %p2, align 4
  ret void
}

; A vector that is stored needs its registers.
;
; CHECK-LABEL: Function vector_stored
; CHECK: Original schedule: entry
; CHECK: ({{[0-9]+}}, [[#V]] {{.*}} OG:{{.*}} %v0 = insertelement <4 x float> poison, float %c0, i32 0
; CHECK: ({{[0-9]+}}, -[[#V]] {{.*}} OG:{{.*}} %v3 = insertelement <4 x float> %v2, float %c3, i32 3

define spir_kernel void @vector_stored(ptr addrspace(1) %A, ptr addrspace(1) %dst, float %scale) {
entry:
  %base = ptrtoint ptr addrspace(1) %A to i64
  %a = call <8 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v8i16(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 16, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %dpas = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> zeroinitializer, i32 1, i32 1, i32 1, i32 1, i1 false)
  store <8 x float> %dpas, ptr addrspace(1) %dst, align 32
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %idx = zext i16 %lane to i64
  %p.x0 = getelementptr inbounds float, ptr addrspace(1) %A, i64 %idx
  %x0 = load float, ptr addrspace(1) %p.x0, align 4
  %p.x1 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 64
  %x1 = load float, ptr addrspace(1) %p.x1, align 4
  %p.x2 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 128
  %x2 = load float, ptr addrspace(1) %p.x2, align 4
  %p.x3 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 192
  %x3 = load float, ptr addrspace(1) %p.x3, align 4
  %c0 = fadd fast float %x0, 1.000000e+00
  %c1 = fadd fast float %x1, 1.000000e+00
  %c2 = fadd fast float %x2, 1.000000e+00
  %c3 = fadd fast float %x3, 1.000000e+00
  %max01 = call float @llvm.maxnum.f32(float %c0, float %c1)
  %max23 = call float @llvm.maxnum.f32(float %c2, float %c3)
  %max = call float @llvm.maxnum.f32(float %max01, float %max23)
  %v0 = insertelement <4 x float> poison, float %c0, i32 0
  %v1 = insertelement <4 x float> %v0, float %c1, i32 1
  %v2 = insertelement <4 x float> %v1, float %c2, i32 2
  %v3 = insertelement <4 x float> %v2, float %c3, i32 3
  %p0 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 64
  store <4 x float> %v3, ptr addrspace(1) %p0, align 16
  %p1 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 128
  store float %max, ptr addrspace(1) %p1, align 4
  ret void
}

; EmitVISA first copies a constant base vector into the vector, and those
; copies remain: the vector is counted.
;
; CHECK-LABEL: Function zero_base
; CHECK: Original schedule: entry
; CHECK: ({{[0-9]+}}, [[#V]] {{.*}} OG:{{.*}} %v0 = insertelement <4 x float> zeroinitializer, float %c0, i32 0

define spir_kernel void @zero_base(ptr addrspace(1) %A, ptr addrspace(1) %dst, <4 x float> %w) {
entry:
  %base = ptrtoint ptr addrspace(1) %A to i64
  %a = call <8 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v8i16(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 16, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %dpas = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> zeroinitializer, i32 1, i32 1, i32 1, i32 1, i1 false)
  store <8 x float> %dpas, ptr addrspace(1) %dst, align 32
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %idx = zext i16 %lane to i64
  %p.x0 = getelementptr inbounds float, ptr addrspace(1) %A, i64 %idx
  %x0 = load float, ptr addrspace(1) %p.x0, align 4
  %p.x1 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 64
  %x1 = load float, ptr addrspace(1) %p.x1, align 4
  %p.x2 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 128
  %x2 = load float, ptr addrspace(1) %p.x2, align 4
  %p.x3 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 192
  %x3 = load float, ptr addrspace(1) %p.x3, align 4
  %c0 = fadd fast float %x0, 1.000000e+00
  %c1 = fadd fast float %x1, 1.000000e+00
  %c2 = fadd fast float %x2, 1.000000e+00
  %c3 = fadd fast float %x3, 1.000000e+00
  %max01 = call float @llvm.maxnum.f32(float %c0, float %c1)
  %max23 = call float @llvm.maxnum.f32(float %c2, float %c3)
  %max = call float @llvm.maxnum.f32(float %max01, float %max23)
  %v0 = insertelement <4 x float> zeroinitializer, float %c0, i32 0
  %v1 = insertelement <4 x float> %v0, float %c1, i32 1
  %v2 = insertelement <4 x float> %v1, float %c2, i32 2
  %v3 = insertelement <4 x float> %v2, float %c3, i32 3
  %sum = fadd fast <4 x float> %v3, %w
  %p0 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 64
  store <4 x float> %sum, ptr addrspace(1) %p0, align 16
  %p1 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 128
  store float %max, ptr addrspace(1) %p1, align 4
  ret void
}

; EmitVISA does not emit a vector minnum element by element: the vector is
; counted.
;
; CHECK-LABEL: Function minnum_user
; CHECK: Original schedule: entry
; CHECK: ({{[0-9]+}}, [[#V]] {{.*}} OG:{{.*}} %v0 = insertelement <4 x float> poison, float %c0, i32 0

define spir_kernel void @minnum_user(ptr addrspace(1) %A, ptr addrspace(1) %dst, <4 x float> %w) {
entry:
  %base = ptrtoint ptr addrspace(1) %A to i64
  %a = call <8 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v8i16(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 16, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %dpas = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> zeroinitializer, i32 1, i32 1, i32 1, i32 1, i1 false)
  store <8 x float> %dpas, ptr addrspace(1) %dst, align 32
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %idx = zext i16 %lane to i64
  %p.x0 = getelementptr inbounds float, ptr addrspace(1) %A, i64 %idx
  %x0 = load float, ptr addrspace(1) %p.x0, align 4
  %p.x1 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 64
  %x1 = load float, ptr addrspace(1) %p.x1, align 4
  %p.x2 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 128
  %x2 = load float, ptr addrspace(1) %p.x2, align 4
  %p.x3 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 192
  %x3 = load float, ptr addrspace(1) %p.x3, align 4
  %c0 = fadd fast float %x0, 1.000000e+00
  %c1 = fadd fast float %x1, 1.000000e+00
  %c2 = fadd fast float %x2, 1.000000e+00
  %c3 = fadd fast float %x3, 1.000000e+00
  %max01 = call float @llvm.maxnum.f32(float %c0, float %c1)
  %max23 = call float @llvm.maxnum.f32(float %c2, float %c3)
  %max = call float @llvm.maxnum.f32(float %max01, float %max23)
  %v0 = insertelement <4 x float> poison, float %c0, i32 0
  %v1 = insertelement <4 x float> %v0, float %c1, i32 1
  %v2 = insertelement <4 x float> %v1, float %c2, i32 2
  %v3 = insertelement <4 x float> %v2, float %c3, i32 3
  %min = call <4 x float> @llvm.minnum.v4f32(<4 x float> %v3, <4 x float> %w)
  %p0 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 64
  store <4 x float> %min, ptr addrspace(1) %p0, align 16
  %p1 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 128
  store float %max, ptr addrspace(1) %p1, align 4
  ret void
}

; EmitVISA emits a vector maxnum element by element: the vector gets no GRF.
;
; CHECK-LABEL: Function vector_maxnum
; CHECK: Original schedule: entry
; CHECK: ({{[0-9]+}}, 0 {{.*}} OG:{{.*}} %v0 = insertelement <4 x float> poison, float %c0, i32 0
; CHECK: ({{[0-9]+}}, 0 {{.*}} OG:{{.*}} %v3 = insertelement <4 x float> %v2, float %c3, i32 3

define spir_kernel void @vector_maxnum(ptr addrspace(1) %A, ptr addrspace(1) %dst, <4 x float> %w) {
entry:
  %base = ptrtoint ptr addrspace(1) %A to i64
  %a = call <8 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v8i16(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 16, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %dpas = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> zeroinitializer, i32 1, i32 1, i32 1, i32 1, i1 false)
  store <8 x float> %dpas, ptr addrspace(1) %dst, align 32
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %idx = zext i16 %lane to i64
  %p.x0 = getelementptr inbounds float, ptr addrspace(1) %A, i64 %idx
  %x0 = load float, ptr addrspace(1) %p.x0, align 4
  %p.x1 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 64
  %x1 = load float, ptr addrspace(1) %p.x1, align 4
  %p.x2 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 128
  %x2 = load float, ptr addrspace(1) %p.x2, align 4
  %p.x3 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 192
  %x3 = load float, ptr addrspace(1) %p.x3, align 4
  %c0 = fadd fast float %x0, 1.000000e+00
  %c1 = fadd fast float %x1, 1.000000e+00
  %c2 = fadd fast float %x2, 1.000000e+00
  %c3 = fadd fast float %x3, 1.000000e+00
  %max01 = call float @llvm.maxnum.f32(float %c0, float %c1)
  %max23 = call float @llvm.maxnum.f32(float %c2, float %c3)
  %max = call float @llvm.maxnum.f32(float %max01, float %max23)
  %v0 = insertelement <4 x float> poison, float %c0, i32 0
  %v1 = insertelement <4 x float> %v0, float %c1, i32 1
  %v2 = insertelement <4 x float> %v1, float %c2, i32 2
  %v3 = insertelement <4 x float> %v2, float %c3, i32 3
  %vmax = call <4 x float> @llvm.maxnum.v4f32(<4 x float> %v3, <4 x float> %w)
  %p0 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 64
  store <4 x float> %vmax, ptr addrspace(1) %p0, align 16
  %p1 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 128
  store float %max, ptr addrspace(1) %p1, align 4
  ret void
}

; A vector of 16-bit elements is counted: its copies do not move whole GRFs.
;
; CHECK-LABEL: Function half_elements
; CHECK: Original schedule: entry
; CHECK: ({{[0-9]+}}, {{[1-9][0-9]*}} {{.*}} OG:{{.*}} %v0 = insertelement <4 x half> poison, half %h0, i32 0

define spir_kernel void @half_elements(ptr addrspace(1) %A, ptr addrspace(1) %dst, <4 x half> %w) {
entry:
  %base = ptrtoint ptr addrspace(1) %A to i64
  %a = call <8 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v8i16(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 16, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %dpas = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> zeroinitializer, i32 1, i32 1, i32 1, i32 1, i1 false)
  store <8 x float> %dpas, ptr addrspace(1) %dst, align 32
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %idx = zext i16 %lane to i64
  %p.x0 = getelementptr inbounds float, ptr addrspace(1) %A, i64 %idx
  %x0 = load float, ptr addrspace(1) %p.x0, align 4
  %p.x1 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 64
  %x1 = load float, ptr addrspace(1) %p.x1, align 4
  %p.x2 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 128
  %x2 = load float, ptr addrspace(1) %p.x2, align 4
  %p.x3 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 192
  %x3 = load float, ptr addrspace(1) %p.x3, align 4
  %h0 = fptrunc float %x0 to half
  %h1 = fptrunc float %x1 to half
  %h2 = fptrunc float %x2 to half
  %h3 = fptrunc float %x3 to half
  %max01 = call half @llvm.maxnum.f16(half %h0, half %h1)
  %max23 = call half @llvm.maxnum.f16(half %h2, half %h3)
  %max = call half @llvm.maxnum.f16(half %max01, half %max23)
  %v0 = insertelement <4 x half> poison, half %h0, i32 0
  %v1 = insertelement <4 x half> %v0, half %h1, i32 1
  %v2 = insertelement <4 x half> %v1, half %h2, i32 2
  %v3 = insertelement <4 x half> %v2, half %h3, i32 3
  %sum = fadd fast <4 x half> %v3, %w
  %p0 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 64
  store <4 x half> %sum, ptr addrspace(1) %p0, align 8
  %p1 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 128
  store half %max, ptr addrspace(1) %p1, align 2
  ret void
}

; A vector that another block reads is counted.
;
; CHECK-LABEL: Function vector_live_out
; CHECK: Original schedule: entry
; CHECK: ({{[0-9]+}}, [[#V]] {{.*}} OG:{{.*}} %v0 = insertelement <4 x float> poison, float %c0, i32 0

define spir_kernel void @vector_live_out(ptr addrspace(1) %A, ptr addrspace(1) %dst, <4 x float> %w) {
entry:
  %base = ptrtoint ptr addrspace(1) %A to i64
  %a = call <8 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v8i16(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 16, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %dpas = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> zeroinitializer, i32 1, i32 1, i32 1, i32 1, i1 false)
  store <8 x float> %dpas, ptr addrspace(1) %dst, align 32
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %idx = zext i16 %lane to i64
  %p.x0 = getelementptr inbounds float, ptr addrspace(1) %A, i64 %idx
  %x0 = load float, ptr addrspace(1) %p.x0, align 4
  %p.x1 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 64
  %x1 = load float, ptr addrspace(1) %p.x1, align 4
  %p.x2 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 128
  %x2 = load float, ptr addrspace(1) %p.x2, align 4
  %p.x3 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 192
  %x3 = load float, ptr addrspace(1) %p.x3, align 4
  %c0 = fadd fast float %x0, 1.000000e+00
  %c1 = fadd fast float %x1, 1.000000e+00
  %c2 = fadd fast float %x2, 1.000000e+00
  %c3 = fadd fast float %x3, 1.000000e+00
  %max01 = call float @llvm.maxnum.f32(float %c0, float %c1)
  %max23 = call float @llvm.maxnum.f32(float %c2, float %c3)
  %max = call float @llvm.maxnum.f32(float %max01, float %max23)
  %v0 = insertelement <4 x float> poison, float %c0, i32 0
  %v1 = insertelement <4 x float> %v0, float %c1, i32 1
  %v2 = insertelement <4 x float> %v1, float %c2, i32 2
  %v3 = insertelement <4 x float> %v2, float %c3, i32 3
  %p1 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 128
  store float %max, ptr addrspace(1) %p1, align 4
  br label %exit

exit:
  %sum = fadd fast <4 x float> %v3, %w
  %p0 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 64
  store <4 x float> %sum, ptr addrspace(1) %p0, align 16
  ret void
}

; Scalars that are PHIs may share their GRFs with other values (DeSSA), and
; then their copies remain: the vector is counted.
;
; CHECK-LABEL: Function phi_root
; CHECK: Original schedule: loop
; CHECK: ({{[0-9]+}}, [[#V]] {{.*}} OG:{{.*}} %v0 = insertelement <4 x float> poison, float %c0, i32 0

define spir_kernel void @phi_root(ptr addrspace(1) %A, ptr addrspace(1) %dst, <4 x float> %w, float %i0, float %i1, float %i2, float %i3) {
entry:
  br label %loop

loop:
  %c0 = phi float [ %i0, %entry ], [ %n0, %loop ]
  %c1 = phi float [ %i1, %entry ], [ %n1, %loop ]
  %c2 = phi float [ %i2, %entry ], [ %n2, %loop ]
  %c3 = phi float [ %i3, %entry ], [ %n3, %loop ]
  %base = ptrtoint ptr addrspace(1) %A to i64
  %a = call <8 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v8i16(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 16, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %dpas = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> zeroinitializer, i32 1, i32 1, i32 1, i32 1, i1 false)
  store <8 x float> %dpas, ptr addrspace(1) %dst, align 32
  %n0 = call float @llvm.maxnum.f32(float %c0, float 1.000000e+00)
  %n1 = call float @llvm.maxnum.f32(float %c1, float 1.000000e+00)
  %n2 = call float @llvm.maxnum.f32(float %c2, float 1.000000e+00)
  %n3 = call float @llvm.maxnum.f32(float %c3, float 1.000000e+00)
  %v0 = insertelement <4 x float> poison, float %c0, i32 0
  %v1 = insertelement <4 x float> %v0, float %c1, i32 1
  %v2 = insertelement <4 x float> %v1, float %c2, i32 2
  %v3 = insertelement <4 x float> %v2, float %c3, i32 3
  %sum = fadd fast <4 x float> %v3, %w
  %p0 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 64
  store <4 x float> %sum, ptr addrspace(1) %p0, align 16
  %cmp = fcmp olt float %n0, 5.000000e+00
  br i1 %cmp, label %loop, label %exit

exit:
  ret void
}

; The scalars are SubgroupBitcastShuffle results, which DeSSA places in the
; registers of the shuffled values, and smax reads them as well. Above
; ScalarAliasBBSizeThreshold the vector gets no GRF. The shuffle functions have
; kernel metadata: WIAnalysis skips a function without it, and a shuffle
; without dependencies is not a no-op.
;
; LARGE-LABEL: Function shuffle_scalar
; LARGE: Original schedule: entry
; LARGE: ({{[0-9]+}}, 0 {{.*}} OG:{{.*}} %v0 = insertelement <4 x i32> poison, i32 %s0, i32 0

define spir_kernel void @shuffle_scalar(ptr addrspace(1) %A, ptr addrspace(1) %dst, <4 x i32> %w) {
entry:
  %base = ptrtoint ptr addrspace(1) %A to i64
  %a = call <8 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v8i16(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 16, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %dpas = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> zeroinitializer, i32 1, i32 1, i32 1, i32 1, i1 false)
  store <8 x float> %dpas, ptr addrspace(1) %dst, align 32
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %idx = zext i16 %lane to i64
  %p.x0 = getelementptr inbounds <2 x i16>, ptr addrspace(1) %A, i64 %idx
  %x0 = load <2 x i16>, ptr addrspace(1) %p.x0, align 4
  %p.x1 = getelementptr inbounds <2 x i16>, ptr addrspace(1) %p.x0, i64 64
  %x1 = load <2 x i16>, ptr addrspace(1) %p.x1, align 4
  %p.x2 = getelementptr inbounds <2 x i16>, ptr addrspace(1) %p.x0, i64 128
  %x2 = load <2 x i16>, ptr addrspace(1) %p.x2, align 4
  %p.x3 = getelementptr inbounds <2 x i16>, ptr addrspace(1) %p.x0, i64 192
  %x3 = load <2 x i16>, ptr addrspace(1) %p.x3, align 4
  %s0 = call i32 @llvm.genx.GenISA.SubgroupBitcastShuffle.i32.v2i16(<2 x i16> %x0)
  %s1 = call i32 @llvm.genx.GenISA.SubgroupBitcastShuffle.i32.v2i16(<2 x i16> %x1)
  %s2 = call i32 @llvm.genx.GenISA.SubgroupBitcastShuffle.i32.v2i16(<2 x i16> %x2)
  %s3 = call i32 @llvm.genx.GenISA.SubgroupBitcastShuffle.i32.v2i16(<2 x i16> %x3)
  %max01 = call i32 @llvm.smax.i32(i32 %s0, i32 %s1)
  %max23 = call i32 @llvm.smax.i32(i32 %s2, i32 %s3)
  %max = call i32 @llvm.smax.i32(i32 %max01, i32 %max23)
  %v0 = insertelement <4 x i32> poison, i32 %s0, i32 0
  %v1 = insertelement <4 x i32> %v0, i32 %s1, i32 1
  %v2 = insertelement <4 x i32> %v1, i32 %s2, i32 2
  %v3 = insertelement <4 x i32> %v2, i32 %s3, i32 3
  %sum = add <4 x i32> %v3, %w
  %p0 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 64
  store <4 x i32> %sum, ptr addrspace(1) %p0, align 16
  %p1 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 128
  store i32 %max, ptr addrspace(1) %p1, align 4
  ret void
}

; The shuffled values are PHIs: the no-op chain of each scalar reaches them, and
; the vector is counted, as in phi_root.
;
; LARGE-LABEL: Function shuffle_phi_root
; LARGE: Original schedule: loop
; LARGE: ({{[0-9]+}}, [[#V]] {{.*}} OG:{{.*}} %v0 = insertelement <4 x i32> poison, i32 %s0, i32 0

define spir_kernel void @shuffle_phi_root(ptr addrspace(1) %A, ptr addrspace(1) %dst, <4 x i32> %w, <2 x i16> %i0, <2 x i16> %i1, <2 x i16> %i2, <2 x i16> %i3) {
entry:
  br label %loop

loop:
  %h0 = phi <2 x i16> [ %i0, %entry ], [ %x0, %loop ]
  %h1 = phi <2 x i16> [ %i1, %entry ], [ %x1, %loop ]
  %h2 = phi <2 x i16> [ %i2, %entry ], [ %x2, %loop ]
  %h3 = phi <2 x i16> [ %i3, %entry ], [ %x3, %loop ]
  %base = ptrtoint ptr addrspace(1) %A to i64
  %a = call <8 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v8i16(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 16, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %dpas = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> zeroinitializer, i32 1, i32 1, i32 1, i32 1, i1 false)
  store <8 x float> %dpas, ptr addrspace(1) %dst, align 32
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %idx = zext i16 %lane to i64
  %p.x0 = getelementptr inbounds <2 x i16>, ptr addrspace(1) %A, i64 %idx
  %x0 = load <2 x i16>, ptr addrspace(1) %p.x0, align 4
  %p.x1 = getelementptr inbounds <2 x i16>, ptr addrspace(1) %p.x0, i64 64
  %x1 = load <2 x i16>, ptr addrspace(1) %p.x1, align 4
  %p.x2 = getelementptr inbounds <2 x i16>, ptr addrspace(1) %p.x0, i64 128
  %x2 = load <2 x i16>, ptr addrspace(1) %p.x2, align 4
  %p.x3 = getelementptr inbounds <2 x i16>, ptr addrspace(1) %p.x0, i64 192
  %x3 = load <2 x i16>, ptr addrspace(1) %p.x3, align 4
  %s0 = call i32 @llvm.genx.GenISA.SubgroupBitcastShuffle.i32.v2i16(<2 x i16> %h0)
  %s1 = call i32 @llvm.genx.GenISA.SubgroupBitcastShuffle.i32.v2i16(<2 x i16> %h1)
  %s2 = call i32 @llvm.genx.GenISA.SubgroupBitcastShuffle.i32.v2i16(<2 x i16> %h2)
  %s3 = call i32 @llvm.genx.GenISA.SubgroupBitcastShuffle.i32.v2i16(<2 x i16> %h3)
  %max01 = call i32 @llvm.smax.i32(i32 %s0, i32 %s1)
  %max23 = call i32 @llvm.smax.i32(i32 %s2, i32 %s3)
  %max = call i32 @llvm.smax.i32(i32 %max01, i32 %max23)
  %v0 = insertelement <4 x i32> poison, i32 %s0, i32 0
  %v1 = insertelement <4 x i32> %v0, i32 %s1, i32 1
  %v2 = insertelement <4 x i32> %v1, i32 %s2, i32 2
  %v3 = insertelement <4 x i32> %v2, i32 %s3, i32 3
  %sum = add <4 x i32> %v3, %w
  %p0 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 64
  store <4 x i32> %sum, ptr addrspace(1) %p0, align 16
  %cmp = icmp slt i32 %max, 5
  br i1 %cmp, label %loop, label %exit

exit:
  ret void
}

; A SubgroupBitcastShuffle reads each scalar. Like a no-op cast reader, it
; shares the registers of the scalar, so the vector is counted.
;
; LARGE-LABEL: Function shuffle_reader
; LARGE: Original schedule: entry
; LARGE: ({{[0-9]+}}, [[#V]] {{.*}} OG:{{.*}} %v0 = insertelement <4 x i32> poison, i32 %s0, i32 0

define spir_kernel void @shuffle_reader(ptr addrspace(1) %A, ptr addrspace(1) %dst, <4 x i32> %w) {
entry:
  %base = ptrtoint ptr addrspace(1) %A to i64
  %a = call <8 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v8i16(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 16, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %dpas = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> zeroinitializer, i32 1, i32 1, i32 1, i32 1, i1 false)
  store <8 x float> %dpas, ptr addrspace(1) %dst, align 32
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %idx = zext i16 %lane to i64
  %p.x0 = getelementptr inbounds i32, ptr addrspace(1) %A, i64 %idx
  %x0 = load i32, ptr addrspace(1) %p.x0, align 4
  %p.x1 = getelementptr inbounds i32, ptr addrspace(1) %p.x0, i64 64
  %x1 = load i32, ptr addrspace(1) %p.x1, align 4
  %p.x2 = getelementptr inbounds i32, ptr addrspace(1) %p.x0, i64 128
  %x2 = load i32, ptr addrspace(1) %p.x2, align 4
  %p.x3 = getelementptr inbounds i32, ptr addrspace(1) %p.x0, i64 192
  %x3 = load i32, ptr addrspace(1) %p.x3, align 4
  %s0 = add i32 %x0, 7
  %s1 = add i32 %x1, 7
  %s2 = add i32 %x2, 7
  %s3 = add i32 %x3, 7
  %t0 = call <2 x i16> @llvm.genx.GenISA.SubgroupBitcastShuffle.v2i16.i32(i32 %s0)
  %t1 = call <2 x i16> @llvm.genx.GenISA.SubgroupBitcastShuffle.v2i16.i32(i32 %s1)
  %t2 = call <2 x i16> @llvm.genx.GenISA.SubgroupBitcastShuffle.v2i16.i32(i32 %s2)
  %t3 = call <2 x i16> @llvm.genx.GenISA.SubgroupBitcastShuffle.v2i16.i32(i32 %s3)
  %v0 = insertelement <4 x i32> poison, i32 %s0, i32 0
  %v1 = insertelement <4 x i32> %v0, i32 %s1, i32 1
  %v2 = insertelement <4 x i32> %v1, i32 %s2, i32 2
  %v3 = insertelement <4 x i32> %v2, i32 %s3, i32 3
  %sum = add <4 x i32> %v3, %w
  %p0 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 64
  store <4 x i32> %sum, ptr addrspace(1) %p0, align 16
  %q0 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 128
  store <2 x i16> %t0, ptr addrspace(1) %q0, align 4
  %q1 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 192
  store <2 x i16> %t1, ptr addrspace(1) %q1, align 4
  %q2 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 256
  store <2 x i16> %t2, ptr addrspace(1) %q2, align 4
  %q3 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 320
  store <2 x i16> %t3, ptr addrspace(1) %q3, align 4
  ret void
}

; DeSSA places a SubgroupBitcastShuffle in the registers of its operand when
; both have the same dependency. The result is always random, so the shuffle of
; the loaded %x counts no bytes and its uses keep %x live. EmitVISA copies the
; uniform argument %h, so that shuffle counts the 64 bytes of an i32 at SIMD16.
; The kernel metadata makes %h uniform.
;
; CHECK-LABEL: Function shuffle_pressure
; CHECK: Original schedule: entry
; CHECK: ({{[0-9]+}}, 0 {{.*}} OG:{{.*}} %r = call i32 @llvm.genx.GenISA.SubgroupBitcastShuffle.i32.v2i16(<2 x i16> %x)
; CHECK: ({{[0-9]+}}, 64 {{.*}} OG:{{.*}} %u = call i32 @llvm.genx.GenISA.SubgroupBitcastShuffle.i32.v2i16(<2 x i16> %h)

define spir_kernel void @shuffle_pressure(ptr addrspace(1) %A, ptr addrspace(1) %dst, <2 x i16> %h) {
entry:
  %base = ptrtoint ptr addrspace(1) %A to i64
  %a = call <8 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v8i16(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 16, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %dpas = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> zeroinitializer, i32 1, i32 1, i32 1, i32 1, i1 false)
  store <8 x float> %dpas, ptr addrspace(1) %dst, align 32
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %idx = zext i16 %lane to i64
  %p.x = getelementptr inbounds <2 x i16>, ptr addrspace(1) %A, i64 %idx
  %x = load <2 x i16>, ptr addrspace(1) %p.x, align 4
  %r = call i32 @llvm.genx.GenISA.SubgroupBitcastShuffle.i32.v2i16(<2 x i16> %x)
  %u = call i32 @llvm.genx.GenISA.SubgroupBitcastShuffle.i32.v2i16(<2 x i16> %h)
  %p0 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 64
  store i32 %r, ptr addrspace(1) %p0, align 4
  %p1 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 128
  store i32 %u, ptr addrspace(1) %p1, align 4
  %p2 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 192
  store <2 x i16> %x, ptr addrspace(1) %p2, align 4
  %p3 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 256
  store <2 x i16> %h, ptr addrspace(1) %p3, align 4
  ret void
}

; A call ends the vISA basic block, and the vISA copy propagation does not
; cross it. CodeScheduling may place the call between the copies and the
; fadd, so the vector is counted.
;
; CHECK-LABEL: Function block_with_call
; CHECK: Original schedule: entry
; CHECK: ({{[0-9]+}}, [[#V]] {{.*}} OG:{{.*}} %v0 = insertelement <4 x float> poison, float %c0, i32 0

define spir_kernel void @block_with_call(ptr addrspace(1) %A, ptr addrspace(1) %dst, <4 x float> %w) {
entry:
  %base = ptrtoint ptr addrspace(1) %A to i64
  %a = call <8 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v8i16(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 16, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %dpas = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> zeroinitializer, i32 1, i32 1, i32 1, i32 1, i1 false)
  store <8 x float> %dpas, ptr addrspace(1) %dst, align 32
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %idx = zext i16 %lane to i64
  %p.x0 = getelementptr inbounds float, ptr addrspace(1) %A, i64 %idx
  %x0 = load float, ptr addrspace(1) %p.x0, align 4
  %p.x1 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 64
  %x1 = load float, ptr addrspace(1) %p.x1, align 4
  %p.x2 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 128
  %x2 = load float, ptr addrspace(1) %p.x2, align 4
  %p.x3 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 192
  %x3 = load float, ptr addrspace(1) %p.x3, align 4
  %c0 = fadd fast float %x0, 1.000000e+00
  %c1 = fadd fast float %x1, 1.000000e+00
  %c2 = fadd fast float %x2, 1.000000e+00
  %c3 = fadd fast float %x3, 1.000000e+00
  %max01 = call float @llvm.maxnum.f32(float %c0, float %c1)
  %max23 = call float @llvm.maxnum.f32(float %c2, float %c3)
  %max = call float @llvm.maxnum.f32(float %max01, float %max23)
  %v0 = insertelement <4 x float> poison, float %c0, i32 0
  %v1 = insertelement <4 x float> %v0, float %c1, i32 1
  %v2 = insertelement <4 x float> %v1, float %c2, i32 2
  %v3 = insertelement <4 x float> %v2, float %c3, i32 3
  call spir_func void @callee()
  %sum = fadd fast <4 x float> %v3, %w
  %p0 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 64
  store <4 x float> %sum, ptr addrspace(1) %p0, align 16
  %p1 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 128
  store float %max, ptr addrspace(1) %p1, align 4
  ret void
}

; An IEEE divide becomes madm macros, which are vISA optimization barriers: the
; copy propagation does not cross them, so the vector is counted.
;
; CHECK-LABEL: Function ieee_divide
; CHECK: Original schedule: entry
; CHECK: ({{[0-9]+}}, [[#V]] {{.*}} OG:{{.*}} %v0 = insertelement <4 x float> poison, float %c0, i32 0

define spir_kernel void @ieee_divide(ptr addrspace(1) %A, ptr addrspace(1) %dst, float %scale) {
entry:
  %base = ptrtoint ptr addrspace(1) %A to i64
  %a = call <8 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v8i16(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 16, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %dpas = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> zeroinitializer, i32 1, i32 1, i32 1, i32 1, i1 false)
  store <8 x float> %dpas, ptr addrspace(1) %dst, align 32
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %idx = zext i16 %lane to i64
  %p.x0 = getelementptr inbounds float, ptr addrspace(1) %A, i64 %idx
  %x0 = load float, ptr addrspace(1) %p.x0, align 4
  %p.x1 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 64
  %x1 = load float, ptr addrspace(1) %p.x1, align 4
  %p.x2 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 128
  %x2 = load float, ptr addrspace(1) %p.x2, align 4
  %p.x3 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 192
  %x3 = load float, ptr addrspace(1) %p.x3, align 4
  %c0 = fadd fast float %x0, 1.000000e+00
  %c1 = fadd fast float %x1, 1.000000e+00
  %c2 = fadd fast float %x2, 1.000000e+00
  %c3 = fadd fast float %x3, 1.000000e+00
  %max01 = call float @llvm.maxnum.f32(float %c0, float %c1)
  %max23 = call float @llvm.maxnum.f32(float %c2, float %c3)
  %max = call float @llvm.maxnum.f32(float %max01, float %max23)
  %v0 = insertelement <4 x float> poison, float %c0, i32 0
  %v1 = insertelement <4 x float> %v0, float %c1, i32 1
  %v2 = insertelement <4 x float> %v1, float %c2, i32 2
  %v3 = insertelement <4 x float> %v2, float %c3, i32 3
  %s.ins = insertelement <4 x float> poison, float %scale, i32 0
  %s = shufflevector <4 x float> %s.ins, <4 x float> poison, <4 x i32> zeroinitializer
  %m.ins = insertelement <4 x float> poison, float %max, i32 0
  %m = shufflevector <4 x float> %m.ins, <4 x float> poison, <4 x i32> zeroinitializer
  %q = call float @llvm.genx.GenISA.IEEE.Divide.f32(float %scale, float %max)
  %prod = fmul fast <4 x float> %v3, %s
  %diff = fsub fast <4 x float> %prod, %m
  %p0 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 64
  store <4 x float> %diff, ptr addrspace(1) %p0, align 16
  %ps = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 4096
  store float %q, ptr addrspace(1) %ps, align 4
  ret void
}

; A rounding mode other than the default writes cr0, which is a vISA
; optimization barrier as well: the vector is counted.
;
; CHECK-LABEL: Function rtz_conversion
; CHECK: Original schedule: entry
; CHECK: ({{[0-9]+}}, [[#V]] {{.*}} OG:{{.*}} %v0 = insertelement <4 x float> poison, float %c0, i32 0

define spir_kernel void @rtz_conversion(ptr addrspace(1) %A, ptr addrspace(1) %dst, float %scale) {
entry:
  %base = ptrtoint ptr addrspace(1) %A to i64
  %a = call <8 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v8i16(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 16, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %dpas = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> zeroinitializer, i32 1, i32 1, i32 1, i32 1, i1 false)
  store <8 x float> %dpas, ptr addrspace(1) %dst, align 32
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %idx = zext i16 %lane to i64
  %p.x0 = getelementptr inbounds float, ptr addrspace(1) %A, i64 %idx
  %x0 = load float, ptr addrspace(1) %p.x0, align 4
  %p.x1 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 64
  %x1 = load float, ptr addrspace(1) %p.x1, align 4
  %p.x2 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 128
  %x2 = load float, ptr addrspace(1) %p.x2, align 4
  %p.x3 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 192
  %x3 = load float, ptr addrspace(1) %p.x3, align 4
  %c0 = fadd fast float %x0, 1.000000e+00
  %c1 = fadd fast float %x1, 1.000000e+00
  %c2 = fadd fast float %x2, 1.000000e+00
  %c3 = fadd fast float %x3, 1.000000e+00
  %max01 = call float @llvm.maxnum.f32(float %c0, float %c1)
  %max23 = call float @llvm.maxnum.f32(float %c2, float %c3)
  %max = call float @llvm.maxnum.f32(float %max01, float %max23)
  %v0 = insertelement <4 x float> poison, float %c0, i32 0
  %v1 = insertelement <4 x float> %v0, float %c1, i32 1
  %v2 = insertelement <4 x float> %v1, float %c2, i32 2
  %v3 = insertelement <4 x float> %v2, float %c3, i32 3
  %s.ins = insertelement <4 x float> poison, float %scale, i32 0
  %s = shufflevector <4 x float> %s.ins, <4 x float> poison, <4 x i32> zeroinitializer
  %m.ins = insertelement <4 x float> poison, float %max, i32 0
  %m = shufflevector <4 x float> %m.ins, <4 x float> poison, <4 x i32> zeroinitializer
  %q = call float @llvm.genx.GenISA.f32tof16.rtz(float %max)
  %prod = fmul fast <4 x float> %v3, %s
  %diff = fsub fast <4 x float> %prod, %m
  %p0 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 64
  store <4 x float> %diff, ptr addrspace(1) %p0, align 16
  %ps = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 4096
  store float %q, ptr addrspace(1) %ps, align 4
  ret void
}

; A subgroup barrier becomes a software fence, a vISA optimization barrier as
; well: the vector is counted.
;
; CHECK-LABEL: Function wave_barrier
; CHECK: Original schedule: entry
; CHECK: ({{[0-9]+}}, [[#V]] {{.*}} OG:{{.*}} %v0 = insertelement <4 x float> poison, float %c0, i32 0

define spir_kernel void @wave_barrier(ptr addrspace(1) %A, ptr addrspace(1) %dst, float %scale) {
entry:
  %base = ptrtoint ptr addrspace(1) %A to i64
  %a = call <8 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v8i16(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 16, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %dpas = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> zeroinitializer, i32 1, i32 1, i32 1, i32 1, i1 false)
  store <8 x float> %dpas, ptr addrspace(1) %dst, align 32
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %idx = zext i16 %lane to i64
  %p.x0 = getelementptr inbounds float, ptr addrspace(1) %A, i64 %idx
  %x0 = load float, ptr addrspace(1) %p.x0, align 4
  %p.x1 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 64
  %x1 = load float, ptr addrspace(1) %p.x1, align 4
  %p.x2 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 128
  %x2 = load float, ptr addrspace(1) %p.x2, align 4
  %p.x3 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 192
  %x3 = load float, ptr addrspace(1) %p.x3, align 4
  %c0 = fadd fast float %x0, 1.000000e+00
  %c1 = fadd fast float %x1, 1.000000e+00
  %c2 = fadd fast float %x2, 1.000000e+00
  %c3 = fadd fast float %x3, 1.000000e+00
  %max01 = call float @llvm.maxnum.f32(float %c0, float %c1)
  %max23 = call float @llvm.maxnum.f32(float %c2, float %c3)
  %max = call float @llvm.maxnum.f32(float %max01, float %max23)
  %v0 = insertelement <4 x float> poison, float %c0, i32 0
  %v1 = insertelement <4 x float> %v0, float %c1, i32 1
  %v2 = insertelement <4 x float> %v1, float %c2, i32 2
  %v3 = insertelement <4 x float> %v2, float %c3, i32 3
  %s.ins = insertelement <4 x float> poison, float %scale, i32 0
  %s = shufflevector <4 x float> %s.ins, <4 x float> poison, <4 x i32> zeroinitializer
  %m.ins = insertelement <4 x float> poison, float %max, i32 0
  %m = shufflevector <4 x float> %m.ins, <4 x float> poison, <4 x i32> zeroinitializer
  call void @llvm.genx.GenISA.wavebarrier()
  %prod = fmul fast <4 x float> %v3, %s
  %diff = fsub fast <4 x float> %prod, %m
  %p0 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 64
  store <4 x float> %diff, ptr addrspace(1) %p0, align 16
  ret void
}

; Scalars defined in another block are not covered: the vector is counted.
;
; CHECK-LABEL: Function other_block_scalars
; CHECK: Original schedule: body
; CHECK: ({{[0-9]+}}, [[#V]] {{.*}} OG:{{.*}} %v0 = insertelement <4 x float> poison, float %c0, i32 0

define spir_kernel void @other_block_scalars(ptr addrspace(1) %A, ptr addrspace(1) %dst, <4 x float> %w) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %idx = zext i16 %lane to i64
  %p.x0 = getelementptr inbounds float, ptr addrspace(1) %A, i64 %idx
  %x0 = load float, ptr addrspace(1) %p.x0, align 4
  %p.x1 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 64
  %x1 = load float, ptr addrspace(1) %p.x1, align 4
  %p.x2 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 128
  %x2 = load float, ptr addrspace(1) %p.x2, align 4
  %p.x3 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 192
  %x3 = load float, ptr addrspace(1) %p.x3, align 4
  %c0 = fadd fast float %x0, 1.000000e+00
  %c1 = fadd fast float %x1, 1.000000e+00
  %c2 = fadd fast float %x2, 1.000000e+00
  %c3 = fadd fast float %x3, 1.000000e+00
  br label %body

body:
  %base = ptrtoint ptr addrspace(1) %A to i64
  %a = call <8 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v8i16(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 16, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %dpas = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> zeroinitializer, i32 1, i32 1, i32 1, i32 1, i1 false)
  store <8 x float> %dpas, ptr addrspace(1) %dst, align 32
  %max01 = call float @llvm.maxnum.f32(float %c0, float %c1)
  %max23 = call float @llvm.maxnum.f32(float %c2, float %c3)
  %max = call float @llvm.maxnum.f32(float %max01, float %max23)
  %v0 = insertelement <4 x float> poison, float %c0, i32 0
  %v1 = insertelement <4 x float> %v0, float %c1, i32 1
  %v2 = insertelement <4 x float> %v1, float %c2, i32 2
  %v3 = insertelement <4 x float> %v2, float %c3, i32 3
  %sum = fadd fast <4 x float> %v3, %w
  %p0 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 64
  store <4 x float> %sum, ptr addrspace(1) %p0, align 16
  %p1 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 128
  store float %max, ptr addrspace(1) %p1, align 4
  ret void
}

; A constant element is not a scalar of the block: the vector is counted.
;
; CHECK-LABEL: Function constant_scalar
; CHECK: Original schedule: entry
; CHECK: ({{[0-9]+}}, [[#V]] {{.*}} OG:{{.*}} %v0 = insertelement <4 x float> poison, float 2.000000e+00, i32 0

define spir_kernel void @constant_scalar(ptr addrspace(1) %A, ptr addrspace(1) %dst, <4 x float> %w) {
entry:
  %base = ptrtoint ptr addrspace(1) %A to i64
  %a = call <8 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v8i16(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 16, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %dpas = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> zeroinitializer, i32 1, i32 1, i32 1, i32 1, i1 false)
  store <8 x float> %dpas, ptr addrspace(1) %dst, align 32
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %idx = zext i16 %lane to i64
  %p.x1 = getelementptr inbounds float, ptr addrspace(1) %A, i64 %idx
  %x1 = load float, ptr addrspace(1) %p.x1, align 4
  %p.x2 = getelementptr inbounds float, ptr addrspace(1) %p.x1, i64 128
  %x2 = load float, ptr addrspace(1) %p.x2, align 4
  %p.x3 = getelementptr inbounds float, ptr addrspace(1) %p.x1, i64 192
  %x3 = load float, ptr addrspace(1) %p.x3, align 4
  %c1 = fadd fast float %x1, 1.000000e+00
  %c2 = fadd fast float %x2, 1.000000e+00
  %c3 = fadd fast float %x3, 1.000000e+00
  %max12 = call float @llvm.maxnum.f32(float %c1, float %c2)
  %max = call float @llvm.maxnum.f32(float %max12, float %c3)
  %v0 = insertelement <4 x float> poison, float 2.000000e+00, i32 0
  %v1 = insertelement <4 x float> %v0, float %c1, i32 1
  %v2 = insertelement <4 x float> %v1, float %c2, i32 2
  %v3 = insertelement <4 x float> %v2, float %c3, i32 3
  %sum = fadd fast <4 x float> %v3, %w
  %p0 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 64
  store <4 x float> %sum, ptr addrspace(1) %p0, align 16
  %p1 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 128
  store float %max, ptr addrspace(1) %p1, align 4
  ret void
}

; The scalars must be non-uniform: a vector with a uniform scalar is counted.
; The kernel metadata lets WIAnalysis find the uniform kernel argument %scale.
;
; CHECK-LABEL: Function uniform_scalar
; CHECK: Original schedule: entry
; CHECK: ({{[0-9]+}}, [[#V]] {{.*}} OG:{{.*}} %v0 = insertelement <4 x float> poison, float %c0, i32 0

define spir_kernel void @uniform_scalar(ptr addrspace(1) %A, ptr addrspace(1) %dst, <4 x float> %w, float %scale) {
entry:
  %base = ptrtoint ptr addrspace(1) %A to i64
  %a = call <8 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v8i16(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 16, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %dpas = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> zeroinitializer, i32 1, i32 1, i32 1, i32 1, i1 false)
  store <8 x float> %dpas, ptr addrspace(1) %dst, align 32
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %idx = zext i16 %lane to i64
  %p.x0 = getelementptr inbounds float, ptr addrspace(1) %A, i64 %idx
  %x0 = load float, ptr addrspace(1) %p.x0, align 4
  %p.x1 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 64
  %x1 = load float, ptr addrspace(1) %p.x1, align 4
  %p.x2 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 128
  %x2 = load float, ptr addrspace(1) %p.x2, align 4
  %c0 = fadd fast float %x0, 1.000000e+00
  %c1 = fadd fast float %x1, 1.000000e+00
  %c2 = fadd fast float %x2, 1.000000e+00
  %c3 = fadd fast float %scale, 1.000000e+00
  %max01 = call float @llvm.maxnum.f32(float %c0, float %c1)
  %max23 = call float @llvm.maxnum.f32(float %c2, float %c3)
  %max = call float @llvm.maxnum.f32(float %max01, float %max23)
  %v0 = insertelement <4 x float> poison, float %c0, i32 0
  %v1 = insertelement <4 x float> %v0, float %c1, i32 1
  %v2 = insertelement <4 x float> %v1, float %c2, i32 2
  %v3 = insertelement <4 x float> %v2, float %c3, i32 3
  %sum = fadd fast <4 x float> %v3, %w
  %p0 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 64
  store <4 x float> %sum, ptr addrspace(1) %p0, align 16
  %p1 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 128
  store float %max, ptr addrspace(1) %p1, align 4
  ret void
}

; The insertelement chain continues in another block, where the vISA copy
; propagation cannot reach the copies made in this one: the vector is counted.
;
; CHECK-LABEL: Function split_chain
; CHECK: Original schedule: entry
; CHECK: ({{[0-9]+}}, [[#V]] {{.*}} OG:{{.*}} %v0 = insertelement <4 x float> poison, float %c0, i32 0

define spir_kernel void @split_chain(ptr addrspace(1) %A, ptr addrspace(1) %dst, <4 x float> %w) {
entry:
  %base = ptrtoint ptr addrspace(1) %A to i64
  %a = call <8 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v8i16(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 16, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %dpas = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> zeroinitializer, i32 1, i32 1, i32 1, i32 1, i1 false)
  store <8 x float> %dpas, ptr addrspace(1) %dst, align 32
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %idx = zext i16 %lane to i64
  %p.x0 = getelementptr inbounds float, ptr addrspace(1) %A, i64 %idx
  %x0 = load float, ptr addrspace(1) %p.x0, align 4
  %p.x1 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 64
  %x1 = load float, ptr addrspace(1) %p.x1, align 4
  %p.x2 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 128
  %x2 = load float, ptr addrspace(1) %p.x2, align 4
  %p.x3 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 192
  %x3 = load float, ptr addrspace(1) %p.x3, align 4
  %c0 = fadd fast float %x0, 1.000000e+00
  %c1 = fadd fast float %x1, 1.000000e+00
  %c2 = fadd fast float %x2, 1.000000e+00
  %c3 = fadd fast float %x3, 1.000000e+00
  %max01 = call float @llvm.maxnum.f32(float %c0, float %c1)
  %max23 = call float @llvm.maxnum.f32(float %c2, float %c3)
  %max = call float @llvm.maxnum.f32(float %max01, float %max23)
  %p1 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 128
  store float %max, ptr addrspace(1) %p1, align 4
  %v0 = insertelement <4 x float> poison, float %c0, i32 0
  %v1 = insertelement <4 x float> %v0, float %c1, i32 1
  br label %exit

exit:
  %v2 = insertelement <4 x float> %v1, float %c2, i32 2
  %v3 = insertelement <4 x float> %v2, float %c3, i32 3
  %sum = fadd fast <4 x float> %v3, %w
  %p0 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 64
  store <4 x float> %sum, ptr addrspace(1) %p0, align 16
  ret void
}

; Besides the maxnum, a select reads the first scalar. EmitVISA may compute the
; select into the register of the scalar, so the copy remains: the vector is
; counted.
;
; CHECK-LABEL: Function select_reader
; CHECK: Original schedule: entry
; CHECK: ({{[0-9]+}}, [[#V]] {{.*}} OG:{{.*}} %v0 = insertelement <4 x float> poison, float %c0, i32 0

define spir_kernel void @select_reader(ptr addrspace(1) %A, ptr addrspace(1) %dst, <4 x float> %w) {
entry:
  %base = ptrtoint ptr addrspace(1) %A to i64
  %a = call <8 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v8i16(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 16, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %dpas = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> zeroinitializer, i32 1, i32 1, i32 1, i32 1, i1 false)
  store <8 x float> %dpas, ptr addrspace(1) %dst, align 32
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %idx = zext i16 %lane to i64
  %p.x0 = getelementptr inbounds float, ptr addrspace(1) %A, i64 %idx
  %x0 = load float, ptr addrspace(1) %p.x0, align 4
  %p.x1 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 64
  %x1 = load float, ptr addrspace(1) %p.x1, align 4
  %p.x2 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 128
  %x2 = load float, ptr addrspace(1) %p.x2, align 4
  %p.x3 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 192
  %x3 = load float, ptr addrspace(1) %p.x3, align 4
  %c0 = fadd fast float %x0, 1.000000e+00
  %c1 = fadd fast float %x1, 1.000000e+00
  %c2 = fadd fast float %x2, 1.000000e+00
  %c3 = fadd fast float %x3, 1.000000e+00
  %max01 = call float @llvm.maxnum.f32(float %c0, float %c1)
  %max23 = call float @llvm.maxnum.f32(float %c2, float %c3)
  %max = call float @llvm.maxnum.f32(float %max01, float %max23)
  %p1 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 128
  %cmp = fcmp olt float %max, 0.000000e+00
  %sel = select i1 %cmp, float %c0, float 0.000000e+00
  store float %sel, ptr addrspace(1) %p1, align 4
  %v0 = insertelement <4 x float> poison, float %c0, i32 0
  %v1 = insertelement <4 x float> %v0, float %c1, i32 1
  %v2 = insertelement <4 x float> %v1, float %c2, i32 2
  %v3 = insertelement <4 x float> %v2, float %c3, i32 3
  %sum = fadd fast <4 x float> %v3, %w
  %p0 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 64
  store <4 x float> %sum, ptr addrspace(1) %p0, align 16
  ret void
}

; EmitVISA emits a vector fdiv, exp2 and fptrunc element by element: the
; vector gets no GRF.
;
; CHECK-LABEL: Function float_readers
; CHECK: Original schedule: entry
; CHECK: ({{[0-9]+}}, 0 {{.*}} OG:{{.*}} %v0 = insertelement <4 x float> poison, float %c0, i32 0
; CHECK: ({{[0-9]+}}, 0 {{.*}} OG:{{.*}} %v3 = insertelement <4 x float> %v2, float %c3, i32 3

define spir_kernel void @float_readers(ptr addrspace(1) %A, ptr addrspace(1) %dst, float %scale) {
entry:
  %base = ptrtoint ptr addrspace(1) %A to i64
  %a = call <8 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v8i16(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 16, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %dpas = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> zeroinitializer, i32 1, i32 1, i32 1, i32 1, i1 false)
  store <8 x float> %dpas, ptr addrspace(1) %dst, align 32
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %idx = zext i16 %lane to i64
  %p.x0 = getelementptr inbounds float, ptr addrspace(1) %A, i64 %idx
  %x0 = load float, ptr addrspace(1) %p.x0, align 4
  %p.x1 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 64
  %x1 = load float, ptr addrspace(1) %p.x1, align 4
  %p.x2 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 128
  %x2 = load float, ptr addrspace(1) %p.x2, align 4
  %p.x3 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 192
  %x3 = load float, ptr addrspace(1) %p.x3, align 4
  %c0 = fadd fast float %x0, 1.000000e+00
  %c1 = fadd fast float %x1, 1.000000e+00
  %c2 = fadd fast float %x2, 1.000000e+00
  %c3 = fadd fast float %x3, 1.000000e+00
  %max01 = call float @llvm.maxnum.f32(float %c0, float %c1)
  %max23 = call float @llvm.maxnum.f32(float %c2, float %c3)
  %max = call float @llvm.maxnum.f32(float %max01, float %max23)
  %v0 = insertelement <4 x float> poison, float %c0, i32 0
  %v1 = insertelement <4 x float> %v0, float %c1, i32 1
  %v2 = insertelement <4 x float> %v1, float %c2, i32 2
  %v3 = insertelement <4 x float> %v2, float %c3, i32 3
  %m.ins = insertelement <4 x float> poison, float %max, i32 0
  %m = shufflevector <4 x float> %m.ins, <4 x float> poison, <4 x i32> zeroinitializer
  %diff = fdiv fast <4 x float> %v3, %m
  %exp = call <4 x float> @llvm.exp2.v4f32(<4 x float> %v3)
  %half = fptrunc <4 x float> %v3 to <4 x half>
  %p0 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 64
  store <4 x float> %diff, ptr addrspace(1) %p0, align 16
  %p1 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 128
  store <4 x float> %exp, ptr addrspace(1) %p1, align 16
  %p2 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 192
  store <4 x half> %half, ptr addrspace(1) %p2, align 8
  ret void
}

; EmitVISA emits a vector i32 mul, sub and add element by element: the vector
; gets no GRF.
;
; CHECK-LABEL: Function integer_readers
; CHECK: Original schedule: entry
; CHECK: ({{[0-9]+}}, 0 {{.*}} OG:{{.*}} %v0 = insertelement <4 x i32> poison, i32 %c0, i32 0
; CHECK: ({{[0-9]+}}, 0 {{.*}} OG:{{.*}} %v3 = insertelement <4 x i32> %v2, i32 %c3, i32 3

define spir_kernel void @integer_readers(ptr addrspace(1) %A, ptr addrspace(1) %dst, <4 x i32> %w) {
entry:
  %base = ptrtoint ptr addrspace(1) %A to i64
  %a = call <8 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v8i16(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 16, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %dpas = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> zeroinitializer, i32 1, i32 1, i32 1, i32 1, i1 false)
  store <8 x float> %dpas, ptr addrspace(1) %dst, align 32
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %idx = zext i16 %lane to i64
  %p.x0 = getelementptr inbounds i32, ptr addrspace(1) %A, i64 %idx
  %x0 = load i32, ptr addrspace(1) %p.x0, align 4
  %p.x1 = getelementptr inbounds i32, ptr addrspace(1) %p.x0, i64 64
  %x1 = load i32, ptr addrspace(1) %p.x1, align 4
  %p.x2 = getelementptr inbounds i32, ptr addrspace(1) %p.x0, i64 128
  %x2 = load i32, ptr addrspace(1) %p.x2, align 4
  %p.x3 = getelementptr inbounds i32, ptr addrspace(1) %p.x0, i64 192
  %x3 = load i32, ptr addrspace(1) %p.x3, align 4
  %c0 = add i32 %x0, 7
  %c1 = add i32 %x1, 7
  %c2 = add i32 %x2, 7
  %c3 = add i32 %x3, 7
  %max01 = call i32 @llvm.smax.i32(i32 %c0, i32 %c1)
  %max23 = call i32 @llvm.smax.i32(i32 %c2, i32 %c3)
  %max = call i32 @llvm.smax.i32(i32 %max01, i32 %max23)
  %v0 = insertelement <4 x i32> poison, i32 %c0, i32 0
  %v1 = insertelement <4 x i32> %v0, i32 %c1, i32 1
  %v2 = insertelement <4 x i32> %v1, i32 %c2, i32 2
  %v3 = insertelement <4 x i32> %v2, i32 %c3, i32 3
  %prod = mul <4 x i32> %v3, %w
  %diff = sub <4 x i32> %w, %v3
  %sum = add <4 x i32> %v3, %prod
  %p0 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 64
  store <4 x i32> %sum, ptr addrspace(1) %p0, align 16
  %p1 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 128
  store <4 x i32> %diff, ptr addrspace(1) %p1, align 16
  %p2 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 192
  store i32 %max, ptr addrspace(1) %p2, align 4
  ret void
}

; The first scalar comes from a GenISA intrinsic, which the rule treats like a
; loaded scalar: in a small block the vector is counted, above
; ScalarAliasBBSizeThreshold it gets no GRF.
;
; CHECK-LABEL: Function intrinsic_scalar
; CHECK: Original schedule: entry
; CHECK: ({{[0-9]+}}, [[#V]] {{.*}} OG:{{.*}} %v0 = insertelement <4 x float> poison, float %c0, i32 0
;
; LARGE-LABEL: Function intrinsic_scalar
; LARGE: Original schedule: entry
; LARGE: ({{[0-9]+}}, 0 {{.*}} OG:{{.*}} %v0 = insertelement <4 x float> poison, float %c0, i32 0

define spir_kernel void @intrinsic_scalar(ptr addrspace(1) %A, ptr addrspace(1) %dst, float %scale) {
entry:
  %base = ptrtoint ptr addrspace(1) %A to i64
  %a = call <8 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v8i16(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 16, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %dpas = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> zeroinitializer, i32 1, i32 1, i32 1, i32 1, i1 false)
  store <8 x float> %dpas, ptr addrspace(1) %dst, align 32
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %idx = zext i16 %lane to i64
  %p.x0 = getelementptr inbounds float, ptr addrspace(1) %A, i64 %idx
  %x0 = load float, ptr addrspace(1) %p.x0, align 4
  %p.x1 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 64
  %x1 = load float, ptr addrspace(1) %p.x1, align 4
  %p.x2 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 128
  %x2 = load float, ptr addrspace(1) %p.x2, align 4
  %p.x3 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 192
  %x3 = load float, ptr addrspace(1) %p.x3, align 4
  %c0 = call float @llvm.genx.GenISA.WaveShuffleIndex.f32(float %x0, i32 0, i32 0)
  %c1 = fadd fast float %x1, 1.000000e+00
  %c2 = fadd fast float %x2, 1.000000e+00
  %c3 = fadd fast float %x3, 1.000000e+00
  %max01 = call float @llvm.maxnum.f32(float %c0, float %c1)
  %max23 = call float @llvm.maxnum.f32(float %c2, float %c3)
  %max = call float @llvm.maxnum.f32(float %max01, float %max23)
  %v0 = insertelement <4 x float> poison, float %c0, i32 0
  %v1 = insertelement <4 x float> %v0, float %c1, i32 1
  %v2 = insertelement <4 x float> %v1, float %c2, i32 2
  %v3 = insertelement <4 x float> %v2, float %c3, i32 3
  %s.ins = insertelement <4 x float> poison, float %scale, i32 0
  %s = shufflevector <4 x float> %s.ins, <4 x float> poison, <4 x i32> zeroinitializer
  %m.ins = insertelement <4 x float> poison, float %max, i32 0
  %m = shufflevector <4 x float> %m.ins, <4 x float> poison, <4 x i32> zeroinitializer
  %prod = fmul fast <4 x float> %v3, %s
  %diff = fsub fast <4 x float> %m, %prod
  %p0 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 64
  store <4 x float> %diff, ptr addrspace(1) %p0, align 16
  ret void
}

; The scalars are no-op casts of integer values that smax reads as well, so
; the vector gets no GRF.
;
; CHECK-LABEL: Function reader_through_cast
; CHECK: Original schedule: entry
; CHECK: ({{[0-9]+}}, 0 {{.*}} OG:{{.*}} %v0 = insertelement <4 x float> poison, float %c0, i32 0
; CHECK: ({{[0-9]+}}, 0 {{.*}} OG:{{.*}} %v3 = insertelement <4 x float> %v2, float %c3, i32 3

define spir_kernel void @reader_through_cast(ptr addrspace(1) %A, ptr addrspace(1) %dst, <4 x float> %w) {
entry:
  %base = ptrtoint ptr addrspace(1) %A to i64
  %a = call <8 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v8i16(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 16, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %dpas = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> zeroinitializer, i32 1, i32 1, i32 1, i32 1, i1 false)
  store <8 x float> %dpas, ptr addrspace(1) %dst, align 32
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %idx = zext i16 %lane to i64
  %p.x0 = getelementptr inbounds float, ptr addrspace(1) %A, i64 %idx
  %x0 = load float, ptr addrspace(1) %p.x0, align 4
  %p.x1 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 64
  %x1 = load float, ptr addrspace(1) %p.x1, align 4
  %p.x2 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 128
  %x2 = load float, ptr addrspace(1) %p.x2, align 4
  %p.x3 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 192
  %x3 = load float, ptr addrspace(1) %p.x3, align 4
  %i0 = fptosi float %x0 to i32
  %i1 = fptosi float %x1 to i32
  %i2 = fptosi float %x2 to i32
  %i3 = fptosi float %x3 to i32
  %c0 = bitcast i32 %i0 to float
  %c1 = bitcast i32 %i1 to float
  %c2 = bitcast i32 %i2 to float
  %c3 = bitcast i32 %i3 to float
  %v0 = insertelement <4 x float> poison, float %c0, i32 0
  %v1 = insertelement <4 x float> %v0, float %c1, i32 1
  %v2 = insertelement <4 x float> %v1, float %c2, i32 2
  %v3 = insertelement <4 x float> %v2, float %c3, i32 3
  %sum = fadd fast <4 x float> %v3, %w
  %p0 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 64
  store <4 x float> %sum, ptr addrspace(1) %p0, align 16
  %j01 = call i32 @llvm.smax.i32(i32 %i0, i32 %i1)
  %j23 = call i32 @llvm.smax.i32(i32 %i2, i32 %i3)
  %j = call i32 @llvm.smax.i32(i32 %j01, i32 %j23)
  %p1 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 128
  store i32 %j, ptr addrspace(1) %p1, align 4
  ret void
}
; As above, but the first integer value is also stored. In a small block,
; VariableReuseAnalysis looks through the cast and may place the stored value
; in the vector: the vector is counted.
;
; CHECK-LABEL: Function stored_through_cast
; CHECK: Original schedule: entry
; CHECK: ({{[0-9]+}}, [[#V]] {{.*}} OG:{{.*}} %v0 = insertelement <4 x float> poison, float %c0, i32 0

define spir_kernel void @stored_through_cast(ptr addrspace(1) %A, ptr addrspace(1) %dst, <4 x float> %w) {
entry:
  %base = ptrtoint ptr addrspace(1) %A to i64
  %a = call <8 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v8i16(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 16, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %dpas = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> zeroinitializer, i32 1, i32 1, i32 1, i32 1, i1 false)
  store <8 x float> %dpas, ptr addrspace(1) %dst, align 32
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %idx = zext i16 %lane to i64
  %p.x0 = getelementptr inbounds float, ptr addrspace(1) %A, i64 %idx
  %x0 = load float, ptr addrspace(1) %p.x0, align 4
  %p.x1 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 64
  %x1 = load float, ptr addrspace(1) %p.x1, align 4
  %p.x2 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 128
  %x2 = load float, ptr addrspace(1) %p.x2, align 4
  %p.x3 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 192
  %x3 = load float, ptr addrspace(1) %p.x3, align 4
  %i0 = fptosi float %x0 to i32
  %i1 = fptosi float %x1 to i32
  %i2 = fptosi float %x2 to i32
  %i3 = fptosi float %x3 to i32
  %c0 = bitcast i32 %i0 to float
  %c1 = bitcast i32 %i1 to float
  %c2 = bitcast i32 %i2 to float
  %c3 = bitcast i32 %i3 to float
  %v0 = insertelement <4 x float> poison, float %c0, i32 0
  %v1 = insertelement <4 x float> %v0, float %c1, i32 1
  %v2 = insertelement <4 x float> %v1, float %c2, i32 2
  %v3 = insertelement <4 x float> %v2, float %c3, i32 3
  %sum = fadd fast <4 x float> %v3, %w
  %p0 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 64
  store <4 x float> %sum, ptr addrspace(1) %p0, align 16
  %j01 = call i32 @llvm.smax.i32(i32 %i0, i32 %i1)
  %j23 = call i32 @llvm.smax.i32(i32 %i2, i32 %i3)
  %j = call i32 @llvm.smax.i32(i32 %j01, i32 %j23)
  %p1 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 128
  store i32 %j, ptr addrspace(1) %p1, align 4
  store i32 %i0, ptr addrspace(1) %p1, align 4
  ret void
}

; As reader_through_cast, but a no-op cast also reads the first scalar.
; EmitVISA may give the cast the register of the scalar, and a reader of the
; cast may then change it: the vector is counted.
;
; CHECK-LABEL: Function cast_reader
; CHECK: Original schedule: entry
; CHECK: ({{[0-9]+}}, [[#V]] {{.*}} OG:{{.*}} %v0 = insertelement <4 x float> poison, float %c0, i32 0

define spir_kernel void @cast_reader(ptr addrspace(1) %A, ptr addrspace(1) %dst, <4 x float> %w) {
entry:
  %base = ptrtoint ptr addrspace(1) %A to i64
  %a = call <8 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v8i16(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 16, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %dpas = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> zeroinitializer, i32 1, i32 1, i32 1, i32 1, i1 false)
  store <8 x float> %dpas, ptr addrspace(1) %dst, align 32
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %idx = zext i16 %lane to i64
  %p.x0 = getelementptr inbounds float, ptr addrspace(1) %A, i64 %idx
  %x0 = load float, ptr addrspace(1) %p.x0, align 4
  %p.x1 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 64
  %x1 = load float, ptr addrspace(1) %p.x1, align 4
  %p.x2 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 128
  %x2 = load float, ptr addrspace(1) %p.x2, align 4
  %p.x3 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 192
  %x3 = load float, ptr addrspace(1) %p.x3, align 4
  %i0 = fptosi float %x0 to i32
  %i1 = fptosi float %x1 to i32
  %i2 = fptosi float %x2 to i32
  %i3 = fptosi float %x3 to i32
  %c0 = bitcast i32 %i0 to float
  %c1 = bitcast i32 %i1 to float
  %c2 = bitcast i32 %i2 to float
  %c3 = bitcast i32 %i3 to float
  %v0 = insertelement <4 x float> poison, float %c0, i32 0
  %v1 = insertelement <4 x float> %v0, float %c1, i32 1
  %v2 = insertelement <4 x float> %v1, float %c2, i32 2
  %v3 = insertelement <4 x float> %v2, float %c3, i32 3
  %sum = fadd fast <4 x float> %v3, %w
  %p0 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 64
  store <4 x float> %sum, ptr addrspace(1) %p0, align 16
  %j01 = call i32 @llvm.smax.i32(i32 %i0, i32 %i1)
  %j23 = call i32 @llvm.smax.i32(i32 %i2, i32 %i3)
  %j = call i32 @llvm.smax.i32(i32 %j01, i32 %j23)
  %k0 = bitcast float %c0 to i32
  %k = call i32 @llvm.smax.i32(i32 %j, i32 %k0)
  %p1 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 128
  store i32 %k, ptr addrspace(1) %p1, align 4
  ret void
}

; The first scalar is a cast of a cast, and the value in the middle of the
; chain is stored. In a small block, VariableReuseAnalysis may stop its trace
; at that value and place it in the vector: the vector is counted.
;
; CHECK-LABEL: Function stored_in_cast_chain
; CHECK: Original schedule: entry
; CHECK: ({{[0-9]+}}, [[#V]] {{.*}} OG:{{.*}} %v0 = insertelement <4 x float> poison, float %c0, i32 0

define spir_kernel void @stored_in_cast_chain(ptr addrspace(1) %A, ptr addrspace(1) %dst, <4 x float> %w) {
entry:
  %base = ptrtoint ptr addrspace(1) %A to i64
  %a = call <8 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v8i16(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 16, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %dpas = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> zeroinitializer, i32 1, i32 1, i32 1, i32 1, i1 false)
  store <8 x float> %dpas, ptr addrspace(1) %dst, align 32
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %idx = zext i16 %lane to i64
  %p.x0 = getelementptr inbounds float, ptr addrspace(1) %A, i64 %idx
  %x0 = load float, ptr addrspace(1) %p.x0, align 4
  %p.x1 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 64
  %x1 = load float, ptr addrspace(1) %p.x1, align 4
  %p.x2 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 128
  %x2 = load float, ptr addrspace(1) %p.x2, align 4
  %p.x3 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 192
  %x3 = load float, ptr addrspace(1) %p.x3, align 4
  %r0 = fadd fast float %x0, 1.000000e+00
  %c1 = fadd fast float %x1, 1.000000e+00
  %c2 = fadd fast float %x2, 1.000000e+00
  %c3 = fadd fast float %x3, 1.000000e+00
  %max01 = call float @llvm.maxnum.f32(float %r0, float %c1)
  %max23 = call float @llvm.maxnum.f32(float %c2, float %c3)
  %max = call float @llvm.maxnum.f32(float %max01, float %max23)
  %i0 = bitcast float %r0 to i32
  %c0 = bitcast i32 %i0 to float
  %v0 = insertelement <4 x float> poison, float %c0, i32 0
  %v1 = insertelement <4 x float> %v0, float %c1, i32 1
  %v2 = insertelement <4 x float> %v1, float %c2, i32 2
  %v3 = insertelement <4 x float> %v2, float %c3, i32 3
  %sum = fadd fast <4 x float> %v3, %w
  %p0 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 64
  store <4 x float> %sum, ptr addrspace(1) %p0, align 16
  %p1 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 128
  store float %max, ptr addrspace(1) %p1, align 4
  %p2 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 192
  store i32 %i0, ptr addrspace(1) %p2, align 4
  ret void
}

; A vector without users is counted, so its scalars are released once.
;
; CHECK-LABEL: Function vector_without_users
; CHECK: Original schedule: entry
; CHECK: ({{[0-9]+}}, [[#V]] {{.*}} OG:{{.*}} %v0 = insertelement <4 x float> poison, float %c0, i32 0
; CHECK: ({{[0-9]+}}, 0 {{.*}} OG:{{.*}} %v3 = insertelement <4 x float> %v2, float %c3, i32 3

define spir_kernel void @vector_without_users(ptr addrspace(1) %A, ptr addrspace(1) %dst) {
entry:
  %base = ptrtoint ptr addrspace(1) %A to i64
  %a = call <8 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v8i16(i64 %base, i32 127, i32 1023, i32 127, i32 0, i32 16, i32 16, i32 16, i32 8, i32 1, i1 false, i1 false, i32 4)
  %dpas = call <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float> zeroinitializer, <8 x i16> %a, <8 x i32> zeroinitializer, i32 1, i32 1, i32 1, i32 1, i1 false)
  store <8 x float> %dpas, ptr addrspace(1) %dst, align 32
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %idx = zext i16 %lane to i64
  %p.x0 = getelementptr inbounds float, ptr addrspace(1) %A, i64 %idx
  %x0 = load float, ptr addrspace(1) %p.x0, align 4
  %p.x1 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 64
  %x1 = load float, ptr addrspace(1) %p.x1, align 4
  %p.x2 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 128
  %x2 = load float, ptr addrspace(1) %p.x2, align 4
  %p.x3 = getelementptr inbounds float, ptr addrspace(1) %p.x0, i64 192
  %x3 = load float, ptr addrspace(1) %p.x3, align 4
  %c0 = fadd fast float %x0, 1.000000e+00
  %c1 = fadd fast float %x1, 1.000000e+00
  %c2 = fadd fast float %x2, 1.000000e+00
  %c3 = fadd fast float %x3, 1.000000e+00
  %v0 = insertelement <4 x float> poison, float %c0, i32 0
  %v1 = insertelement <4 x float> %v0, float %c1, i32 1
  %v2 = insertelement <4 x float> %v1, float %c2, i32 2
  %v3 = insertelement <4 x float> %v2, float %c3, i32 3
  %p0 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 64
  %t0 = call float @llvm.maxnum.f32(float %c0, float %c1)
  %t1 = call float @llvm.maxnum.f32(float %c2, float %c3)
  %t = call float @llvm.maxnum.f32(float %t0, float %t1)
  store float %t, ptr addrspace(1) %p0, align 4
  ret void
}

declare <8 x i16> @llvm.genx.GenISA.LSC2DBlockRead.v8i16(i64, i32, i32, i32, i32, i32, i32, i32, i32, i32, i1, i1, i32)
declare <8 x float> @llvm.genx.GenISA.sub.group.dpas.v8f32.v8f32.v8i16.v8i32(<8 x float>, <8 x i16>, <8 x i32>, i32, i32, i32, i32, i1)
declare i16 @llvm.genx.GenISA.simdLaneId()
declare float @llvm.maxnum.f32(float, float)
declare <4 x float> @llvm.minnum.v4f32(<4 x float>, <4 x float>)
declare <4 x float> @llvm.maxnum.v4f32(<4 x float>, <4 x float>)
declare <4 x float> @llvm.exp2.v4f32(<4 x float>)
declare half @llvm.maxnum.f16(half, half)
declare i32 @llvm.smax.i32(i32, i32)
declare i32 @llvm.genx.GenISA.SubgroupBitcastShuffle.i32.v2i16(<2 x i16>)
declare <2 x i16> @llvm.genx.GenISA.SubgroupBitcastShuffle.v2i16.i32(i32)
declare spir_func void @callee()
declare float @llvm.genx.GenISA.WaveShuffleIndex.f32(float, i32, i32)
declare float @llvm.genx.GenISA.IEEE.Divide.f32(float, float)
declare float @llvm.genx.GenISA.f32tof16.rtz(float)
declare void @llvm.genx.GenISA.wavebarrier()

!igc.functions = !{!0, !3, !4, !5, !6}
!0 = !{ptr @uniform_scalar, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
!3 = !{ptr @shuffle_pressure, !1}
!4 = !{ptr @shuffle_scalar, !1}
!5 = !{ptr @shuffle_phi_root, !1}
!6 = !{ptr @shuffle_reader, !1}
