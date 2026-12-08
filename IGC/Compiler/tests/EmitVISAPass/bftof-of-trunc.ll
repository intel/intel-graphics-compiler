;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; REQUIRES: regkeys
;
; RUN: igc_opt --opaque-pointers -platformCri -simd-mode 32 -igc-emit-visa -regkey DumpVISAASMToConsole,AddVISADumpDeclarationsToEnd=1 %s | FileCheck %s
; ------------------------------------------------
; EmitVISAPass
; ------------------------------------------------

; Test checks that bf16 -> float conversion of the low (or high) word of a dword
; is emitted as a single mov reading the dword source as bf with <2;1,0> region.

; Low word: trunc i32 -> i16 is folded into the bf source region.
; CHECK-LABEL: .kernel "test_low"
; CHECK:         lsc_load.ugm (M1, 32)  [[SRC:[A-Za-z0-9_]+]]:d32
; CHECK-NEXT:    mov (M1, 32) [[DST:[A-Za-z0-9_]+]](0,0)<1> [[SRC_BF:[A-Za-z0-9_]+]](0,0)<2;1,0>
; CHECK:         lsc_store.ugm (M1, 32) {{.*}} [[DST]]:d32
; CHECK-DAG:   // .decl [[SRC]] v_type=G type=d num_elts=32
; CHECK-DAG:   // .decl [[DST]] v_type=G type=f num_elts=32
; CHECK-DAG:   // .decl [[SRC_BF]] v_type=G type=bf num_elts=64 {{.*}} alias=<[[SRC]], 0>

define spir_kernel void @test_low(ptr addrspace(1) %src, ptr addrspace(1) %dst, i32 %u, ptr addrspace(1) %dst16) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %offset = zext i16 %lane to i64
  %address = getelementptr i32, ptr addrspace(1) %src, i64 %offset
  %value = load i32, ptr addrspace(1) %address, align 4
  %truncated = trunc i32 %value to i16
  %converted = call float @llvm.genx.GenISA.bftof.f32.i16(i16 %truncated)
  %out = getelementptr float, ptr addrspace(1) %dst, i64 %offset
  store float %converted, ptr addrspace(1) %out, align 4
  ret void
}

; High word: lshr 16 + trunc is folded into word offset 1 of the bf source region.
; CHECK-LABEL: .kernel "test_high"
; CHECK:         lsc_load.ugm (M1, 32)  [[SRC:[A-Za-z0-9_]+]]:d32
; CHECK-NEXT:    mov (M1, 32) [[DST:[A-Za-z0-9_]+]](0,0)<1> [[SRC_BF:[A-Za-z0-9_]+]](0,1)<2;1,0>
; CHECK-NOT:     shr
; CHECK:         lsc_store.ugm (M1, 32) {{.*}} [[DST]]:d32
; CHECK-DAG:   // .decl [[SRC]] v_type=G type=d num_elts=32
; CHECK-DAG:   // .decl [[DST]] v_type=G type=f num_elts=32
; CHECK-DAG:   // .decl [[SRC_BF]] v_type=G type=bf num_elts=64 {{.*}} alias=<[[SRC]], 0>

define spir_kernel void @test_high(ptr addrspace(1) %src, ptr addrspace(1) %dst, i32 %u, ptr addrspace(1) %dst16) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %offset = zext i16 %lane to i64
  %address = getelementptr i32, ptr addrspace(1) %src, i64 %offset
  %value = load i32, ptr addrspace(1) %address, align 4
  %shifted = lshr i32 %value, 16
  %truncated = trunc i32 %shifted to i16
  %converted = call float @llvm.genx.GenISA.bftof.f32.i16(i16 %truncated)
  %out = getelementptr float, ptr addrspace(1) %dst, i64 %offset
  store float %converted, ptr addrspace(1) %out, align 4
  ret void
}

; High word via ashr 16: trunc keeps the same 16 bits as for lshr.
; CHECK-LABEL: .kernel "test_high_ashr"
; CHECK:         lsc_load.ugm (M1, 32)  [[SRC:[A-Za-z0-9_]+]]:d32
; CHECK-NEXT:    mov (M1, 32) [[DST:[A-Za-z0-9_]+]](0,0)<1> [[SRC_BF:[A-Za-z0-9_]+]](0,1)<2;1,0>
; CHECK-NOT:     asr
; CHECK:         lsc_store.ugm (M1, 32) {{.*}} [[DST]]:d32
; CHECK-DAG:   // .decl [[SRC]] v_type=G type=d num_elts=32
; CHECK-DAG:   // .decl [[SRC_BF]] v_type=G type=bf num_elts=64 {{.*}} alias=<[[SRC]], 0>

define spir_kernel void @test_high_ashr(ptr addrspace(1) %src, ptr addrspace(1) %dst, i32 %u, ptr addrspace(1) %dst16) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %offset = zext i16 %lane to i64
  %address = getelementptr i32, ptr addrspace(1) %src, i64 %offset
  %value = load i32, ptr addrspace(1) %address, align 4
  %shifted = ashr i32 %value, 16
  %truncated = trunc i32 %shifted to i16
  %converted = call float @llvm.genx.GenISA.bftof.f32.i16(i16 %truncated)
  %out = getelementptr float, ptr addrspace(1) %dst, i64 %offset
  store float %converted, ptr addrspace(1) %out, align 4
  ret void
}

; Uniform source: scalar region.
; CHECK-LABEL: .kernel "test_uniform"
; CHECK-NOT:     mov
; CHECK:         mov (M1_NM, 1) [[DST:[A-Za-z0-9_]+]](0,0)<1> [[SRC_BF:[A-Za-z0-9_]+]](0,0)<0;1,0>
; CHECK-NEXT:    mov (M1_NM, 1) [[ADDR:[A-Za-z0-9_]+]](0,0)<1> dst(0,0)<0;1,0>
; CHECK-NEXT:    lsc_store.ugm (M1_NM, 1)  flat[[[ADDR]]]:a64  [[DST]]:d32t
; CHECK-DAG:   // .decl [[DST]] v_type=G type=f num_elts=1
; CHECK-DAG:   // .decl [[SRC_BF]] v_type=G type=bf num_elts=2 {{.*}} alias=<u, 0>

define spir_kernel void @test_uniform(ptr addrspace(1) %src, ptr addrspace(1) %dst, i32 %u, ptr addrspace(1) %dst16) {
entry:
  %truncated = trunc i32 %u to i16
  %converted = call float @llvm.genx.GenISA.bftof.f32.i16(i16 %truncated)
  store float %converted, ptr addrspace(1) %dst, align 4
  ret void
}

; Uniform source, high word: scalar region at word sub-register 1.
; CHECK-LABEL: .kernel "test_uniform_high"
; CHECK-NOT:     {{shr|mov}}
; CHECK:         mov (M1_NM, 1) [[DST:[A-Za-z0-9_]+]](0,0)<1> [[SRC_BF:[A-Za-z0-9_]+]](0,1)<0;1,0>
; CHECK-NEXT:    mov (M1_NM, 1) [[ADDR:[A-Za-z0-9_]+]](0,0)<1> dst(0,0)<0;1,0>
; CHECK-NEXT:    lsc_store.ugm (M1_NM, 1)  flat[[[ADDR]]]:a64  [[DST]]:d32t
; CHECK-DAG:   // .decl [[DST]] v_type=G type=f num_elts=1
; CHECK-DAG:   // .decl [[SRC_BF]] v_type=G type=bf num_elts=2 {{.*}} alias=<u, 0>

define spir_kernel void @test_uniform_high(ptr addrspace(1) %src, ptr addrspace(1) %dst, i32 %u, ptr addrspace(1) %dst16) {
entry:
  %shifted = lshr i32 %u, 16
  %truncated = trunc i32 %shifted to i16
  %converted = call float @llvm.genx.GenISA.bftof.f32.i16(i16 %truncated)
  store float %converted, ptr addrspace(1) %dst, align 4
  ret void
}

; trunc has another user: not matched, since the trunc is emitted anyway and
; folding would only keep the dword source alive longer. bftof reads the trunc.
; CHECK-LABEL: .kernel "test_multi_use"
; CHECK:         lsc_load.ugm (M1, 32)  [[SRC:[A-Za-z0-9_]+]]:d32
; CHECK-NEXT:    mov (M1, 32) [[TRUNC:[A-Za-z0-9_]+]](0,0)<1> [[SRC]](0,0)<1;1,0>
; CHECK-NEXT:    mov (M1, 32) [[DST:[A-Za-z0-9_]+]](0,0)<1> [[TRUNC_BF:[A-Za-z0-9_]+]](0,0)<1;1,0>
; CHECK:         lsc_store.ugm (M1, 32) {{.*}} [[DST]]:d32
; CHECK:         lsc_store.ugm (M1, 32) {{.*}}:d16u32
; CHECK-DAG:   // .decl [[TRUNC]] v_type=G type=w num_elts=32
; CHECK-DAG:   // .decl [[DST]] v_type=G type=f num_elts=32
; CHECK-DAG:   // .decl [[TRUNC_BF]] v_type=G type=bf num_elts=32 {{.*}} alias=<[[TRUNC]], 0>

define spir_kernel void @test_multi_use(ptr addrspace(1) %src, ptr addrspace(1) %dst, i32 %u, ptr addrspace(1) %dst16) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %offset = zext i16 %lane to i64
  %address = getelementptr i32, ptr addrspace(1) %src, i64 %offset
  %value = load i32, ptr addrspace(1) %address, align 4
  %truncated = trunc i32 %value to i16
  %converted = call float @llvm.genx.GenISA.bftof.f32.i16(i16 %truncated)
  %out = getelementptr float, ptr addrspace(1) %dst, i64 %offset
  store float %converted, ptr addrspace(1) %out, align 4
  %out16 = getelementptr i16, ptr addrspace(1) %dst16, i64 %offset
  store i16 %truncated, ptr addrspace(1) %out16, align 2
  ret void
}

; lshr has another user: the lshr is emitted anyway, so only the trunc is folded
; and bftof reads the low word of the lshr result (the pre-shift value can die).
; CHECK-LABEL: .kernel "test_shr_multi_use"
; CHECK:         lsc_load.ugm (M1, 32)  [[SRC:[A-Za-z0-9_]+]]:d32
; CHECK-NEXT:    shr (M1, 32) [[SHR_UD:[A-Za-z0-9_]+]](0,0)<1> {{[A-Za-z0-9_]+}}(0,0)<1;1,0> 0x10:d
; CHECK-NEXT:    mov (M1, 32) [[DST:[A-Za-z0-9_]+]](0,0)<1> [[SHR_BF:[A-Za-z0-9_]+]](0,0)<2;1,0>
; CHECK:         lsc_store.ugm (M1, 32) {{.*}} [[DST]]:d32
; CHECK:         lsc_store.ugm (M1, 32) {{.*}}:d32
; CHECK-DAG:   // .decl [[SHR_UD]] v_type=G type=ud num_elts=32 {{.*}} alias=<[[SHR:[A-Za-z0-9_]+]], 0>
; CHECK-DAG:   // .decl [[DST]] v_type=G type=f num_elts=32
; CHECK-DAG:   // .decl [[SHR_BF]] v_type=G type=bf num_elts=64 {{.*}} alias=<[[SHR]], 0>

define spir_kernel void @test_shr_multi_use(ptr addrspace(1) %src, ptr addrspace(1) %dst, i32 %u, ptr addrspace(1) %dst16) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %offset = zext i16 %lane to i64
  %address = getelementptr i32, ptr addrspace(1) %src, i64 %offset
  %value = load i32, ptr addrspace(1) %address, align 4
  %shifted = lshr i32 %value, 16
  %truncated = trunc i32 %shifted to i16
  %converted = call float @llvm.genx.GenISA.bftof.f32.i16(i16 %truncated)
  %out = getelementptr float, ptr addrspace(1) %dst, i64 %offset
  store float %converted, ptr addrspace(1) %out, align 4
  %out32 = getelementptr i32, ptr addrspace(1) %dst16, i64 %offset
  store i32 %shifted, ptr addrspace(1) %out32, align 4
  ret void
}

; trunc in a different basic block: not matched, trunc + bftof are emitted.
; CHECK-LABEL: .kernel "test_other_bb"
; CHECK:         lsc_load.ugm (M1, 32)  [[SRC:[A-Za-z0-9_]+]]:d32
; CHECK-NEXT:    mov (M1, 32) [[TRUNC:[A-Za-z0-9_]+]](0,0)<1> [[SRC]](0,0)<1;1,0>
; CHECK:         mov (M1, 32) [[DST:[A-Za-z0-9_]+]](0,0)<1> [[TRUNC_BF:[A-Za-z0-9_]+]](0,0)<1;1,0>
; CHECK:         lsc_store.ugm (M1, 32) {{.*}} [[DST]]:d32
; CHECK-DAG:   // .decl [[TRUNC]] v_type=G type=w num_elts=32
; CHECK-DAG:   // .decl [[TRUNC_BF]] v_type=G type=bf num_elts=32 {{.*}} alias=<[[TRUNC]], 0>

define spir_kernel void @test_other_bb(ptr addrspace(1) %src, ptr addrspace(1) %dst, i32 %u, ptr addrspace(1) %dst16) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %offset = zext i16 %lane to i64
  %address = getelementptr i32, ptr addrspace(1) %src, i64 %offset
  %value = load i32, ptr addrspace(1) %address, align 4
  %truncated = trunc i32 %value to i16
  br label %next

next:
  %converted = call float @llvm.genx.GenISA.bftof.f32.i16(i16 %truncated)
  %out = getelementptr float, ptr addrspace(1) %dst, i64 %offset
  store float %converted, ptr addrspace(1) %out, align 4
  ret void
}

; Source is a SIMD constant expression (evaluated to an immediate): not matched,
; trunc + bftof are emitted.
; CHECK-LABEL: .kernel "test_simd_const_low"
; CHECK:         mov (M1_NM, 1) [[TRUNC:[A-Za-z0-9_]+]](0,0)<1> 0x20:d
; CHECK-NEXT:    mov (M1_NM, 1) [[DST:[A-Za-z0-9_]+]](0,0)<1> [[TRUNC_BF:[A-Za-z0-9_]+]](0,0)<0;1,0>
; CHECK:         lsc_store.ugm (M1_NM, 1) {{.*}} [[DST]]:d32t
; CHECK-DAG:   // .decl [[TRUNC_BF]] v_type=G type=bf num_elts=1 {{.*}} alias=<[[TRUNC]], 0>

define spir_kernel void @test_simd_const_low(ptr addrspace(1) %src, ptr addrspace(1) %dst, i32 %u, ptr addrspace(1) %dst16) {
entry:
  %simdsize = call i32 @llvm.genx.GenISA.simdSize()
  %truncated = trunc i32 %simdsize to i16
  %converted = call float @llvm.genx.GenISA.bftof.f32.i16(i16 %truncated)
  store float %converted, ptr addrspace(1) %dst, align 4
  ret void
}

; lshr source is a SIMD constant expression: the lshr is kept and bftof reads
; its low word directly.
; CHECK-LABEL: .kernel "test_simd_const_high"
; CHECK:         shr (M1_NM, 1) [[SHR_UD:[A-Za-z0-9_]+]](0,0)<1> 0x2000000:ud 0x10:d
; CHECK-NEXT:    mov (M1_NM, 1) [[DST:[A-Za-z0-9_]+]](0,0)<1> [[SHR_BF:[A-Za-z0-9_]+]](0,0)<0;1,0>
; CHECK:         lsc_store.ugm (M1_NM, 1) {{.*}} [[DST]]:d32t
; CHECK:       // .decl [[SHR_UD]] v_type=G type=ud num_elts=1 {{.*}} alias=<[[SHR:[A-Za-z0-9_]+]], 0>
; CHECK:       // .decl [[SHR_BF]] v_type=G type=bf num_elts=2 {{.*}} alias=<[[SHR]], 0>

define spir_kernel void @test_simd_const_high(ptr addrspace(1) %src, ptr addrspace(1) %dst, i32 %u, ptr addrspace(1) %dst16) {
entry:
  %simdsize = call i32 @llvm.genx.GenISA.simdSize()
  %value = shl i32 %simdsize, 20
  %shifted = lshr i32 %value, 16
  %truncated = trunc i32 %shifted to i16
  %converted = call float @llvm.genx.GenISA.bftof.f32.i16(i16 %truncated)
  store float %converted, ptr addrspace(1) %dst, align 4
  ret void
}

; Source is a bitcast of a constant (folded to an immediate by GetSource): not matched.
; CHECK-LABEL: .kernel "test_bitcast_const"
; CHECK:         mov (M1_NM, 1) [[TRUNC:[A-Za-z0-9_]+]](0,0)<1> 0x3f800000:d
; CHECK-NEXT:    mov (M1_NM, 1) [[DST:[A-Za-z0-9_]+]](0,0)<1> [[TRUNC_BF:[A-Za-z0-9_]+]](0,0)<0;1,0>
; CHECK:         lsc_store.ugm (M1_NM, 1) {{.*}} [[DST]]:d32t
; CHECK-DAG:   // .decl [[TRUNC_BF]] v_type=G type=bf num_elts=1 {{.*}} alias=<[[TRUNC]], 0>

define spir_kernel void @test_bitcast_const(ptr addrspace(1) %src, ptr addrspace(1) %dst, i32 %u, ptr addrspace(1) %dst16) {
entry:
  %value = bitcast float 1.0 to i32
  %truncated = trunc i32 %value to i16
  %converted = call float @llvm.genx.GenISA.bftof.f32.i16(i16 %truncated)
  store float %converted, ptr addrspace(1) %dst, align 4
  ret void
}

; Scalar bitcast float -> i32 is folded: bftof reads the float source as bf.
; CHECK-LABEL: .kernel "test_bitcast"
; CHECK:         lsc_load.ugm (M1, 32)  [[SRC:[A-Za-z0-9_]+]]:d32
; CHECK-NEXT:    mov (M1, 32) [[DST:[A-Za-z0-9_]+]](0,0)<1> [[SRC_BF:[A-Za-z0-9_]+]](0,1)<2;1,0>
; CHECK:         lsc_store.ugm (M1, 32) {{.*}} [[DST]]:d32
; CHECK-DAG:   // .decl [[SRC]] v_type=G type=f num_elts=32
; CHECK-DAG:   // .decl [[SRC_BF]] v_type=G type=bf num_elts=64 {{.*}} alias=<[[SRC]], 0>

define spir_kernel void @test_bitcast(ptr addrspace(1) %src, ptr addrspace(1) %dst, i32 %u, ptr addrspace(1) %dst16) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %offset = zext i16 %lane to i64
  %address = getelementptr float, ptr addrspace(1) %src, i64 %offset
  %f = load float, ptr addrspace(1) %address, align 4
  %value = bitcast float %f to i32
  %shifted = lshr i32 %value, 16
  %truncated = trunc i32 %shifted to i16
  %converted = call float @llvm.genx.GenISA.bftof.f32.i16(i16 %truncated)
  %out = getelementptr float, ptr addrspace(1) %dst, i64 %offset
  store float %converted, ptr addrspace(1) %out, align 4
  ret void
}

; Source is WaveShuffleIndex with a constant lane (folded into the region by GetSource):
; word offset is 2 * lane (+1 for the high word), region is scalar.
; CHECK-LABEL: .kernel "test_shuffle_low"
; CHECK:         lsc_load.ugm (M1, 32)  [[SRC:[A-Za-z0-9_]+]]:d32
; CHECK-NEXT:    mov (M1_NM, 1) [[DST:[A-Za-z0-9_]+]](0,0)<1> [[SRC_BF:[A-Za-z0-9_]+]](0,6)<0;1,0>
; CHECK:         lsc_store.ugm (M1_NM, 1) {{.*}} [[DST]]:d32t
; CHECK-DAG:   // .decl [[SRC_BF]] v_type=G type=bf num_elts=64 {{.*}} alias=<[[SRC]], 0>

define spir_kernel void @test_shuffle_low(ptr addrspace(1) %src, ptr addrspace(1) %dst, i32 %u, ptr addrspace(1) %dst16) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %offset = zext i16 %lane to i64
  %address = getelementptr i32, ptr addrspace(1) %src, i64 %offset
  %value = load i32, ptr addrspace(1) %address, align 4
  %shuffled = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %value, i32 3, i32 0)
  %truncated = trunc i32 %shuffled to i16
  %converted = call float @llvm.genx.GenISA.bftof.f32.i16(i16 %truncated)
  store float %converted, ptr addrspace(1) %dst, align 4
  ret void
}

; CHECK-LABEL: .kernel "test_shuffle_high"
; CHECK:         lsc_load.ugm (M1, 32)  [[SRC:[A-Za-z0-9_]+]]:d32
; CHECK-NEXT:    mov (M1_NM, 1) [[DST:[A-Za-z0-9_]+]](0,0)<1> [[SRC_BF:[A-Za-z0-9_]+]](0,7)<0;1,0>
; CHECK:         lsc_store.ugm (M1_NM, 1) {{.*}} [[DST]]:d32t
; CHECK-DAG:   // .decl [[SRC_BF]] v_type=G type=bf num_elts=64 {{.*}} alias=<[[SRC]], 0>

define spir_kernel void @test_shuffle_high(ptr addrspace(1) %src, ptr addrspace(1) %dst, i32 %u, ptr addrspace(1) %dst16) {
entry:
  %lane = call i16 @llvm.genx.GenISA.simdLaneId()
  %offset = zext i16 %lane to i64
  %address = getelementptr i32, ptr addrspace(1) %src, i64 %offset
  %value = load i32, ptr addrspace(1) %address, align 4
  %shuffled = call i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32 %value, i32 3, i32 0)
  %shifted = lshr i32 %shuffled, 16
  %truncated = trunc i32 %shifted to i16
  %converted = call float @llvm.genx.GenISA.bftof.f32.i16(i16 %truncated)
  store float %converted, ptr addrspace(1) %dst, align 4
  ret void
}

declare i16 @llvm.genx.GenISA.simdLaneId()
declare i32 @llvm.genx.GenISA.simdSize()
declare i32 @llvm.genx.GenISA.WaveShuffleIndex.i32(i32, i32, i32)
declare float @llvm.genx.GenISA.bftof.f32.i16(i16)

!igc.functions = !{!0, !1, !2, !3, !4, !7, !8, !50, !51, !52, !53, !54, !55, !56}
!IGCMetadata = !{!10}

!0 = !{ptr @test_low, !5}
!1 = !{ptr @test_high, !5}
!2 = !{ptr @test_uniform, !5}
!3 = !{ptr @test_multi_use, !5}
!4 = !{ptr @test_other_bb, !5}
!5 = !{!6}
!6 = !{!"function_type", i32 0}
!7 = !{ptr @test_simd_const_low, !5}
!8 = !{ptr @test_simd_const_high, !5}
!50 = !{ptr @test_uniform_high, !5}
!51 = !{ptr @test_shr_multi_use, !5}
!52 = !{ptr @test_bitcast_const, !5}
!53 = !{ptr @test_bitcast, !5}
!54 = !{ptr @test_shuffle_low, !5}
!55 = !{ptr @test_shuffle_high, !5}
!56 = !{ptr @test_high_ashr, !5}

!10 = !{!"ModuleMD", !11}
!11 = !{!"FuncMD", !20, !21, !22, !23, !24, !25, !26, !27, !28, !29, !40, !41, !42, !43, !60, !61, !62, !63, !64, !65, !66, !67, !68, !69, !70, !71, !72, !73}
!20 = !{!"FuncMDMap[0]", ptr @test_low}
!21 = !{!"FuncMDValue[0]", !30}
!22 = !{!"FuncMDMap[1]", ptr @test_high}
!23 = !{!"FuncMDValue[1]", !30}
!24 = !{!"FuncMDMap[2]", ptr @test_uniform}
!25 = !{!"FuncMDValue[2]", !30}
!26 = !{!"FuncMDMap[3]", ptr @test_multi_use}
!27 = !{!"FuncMDValue[3]", !30}
!28 = !{!"FuncMDMap[4]", ptr @test_other_bb}
!29 = !{!"FuncMDValue[4]", !30}
!30 = !{!"resAllocMD", !31}
!31 = !{!"argAllocMDList", !32, !36, !37, !38}
!32 = !{!"argAllocMDListVec[0]", !33, !34, !35}
!33 = !{!"type", i32 0}
!34 = !{!"extensionType", i32 -1}
!35 = !{!"indexType", i32 -1}
!36 = !{!"argAllocMDListVec[1]", !33, !34, !35}
!37 = !{!"argAllocMDListVec[2]", !33, !34, !35}
!38 = !{!"argAllocMDListVec[3]", !33, !34, !35}
!40 = !{!"FuncMDMap[5]", ptr @test_simd_const_low}
!41 = !{!"FuncMDValue[5]", !30}
!42 = !{!"FuncMDMap[6]", ptr @test_simd_const_high}
!43 = !{!"FuncMDValue[6]", !30}
!60 = !{!"FuncMDMap[7]", ptr @test_uniform_high}
!61 = !{!"FuncMDValue[7]", !30}
!62 = !{!"FuncMDMap[8]", ptr @test_shr_multi_use}
!63 = !{!"FuncMDValue[8]", !30}
!64 = !{!"FuncMDMap[9]", ptr @test_bitcast_const}
!65 = !{!"FuncMDValue[9]", !30}
!66 = !{!"FuncMDMap[10]", ptr @test_bitcast}
!67 = !{!"FuncMDValue[10]", !30}
!68 = !{!"FuncMDMap[11]", ptr @test_shuffle_low}
!69 = !{!"FuncMDValue[11]", !30}
!70 = !{!"FuncMDMap[12]", ptr @test_shuffle_high}
!71 = !{!"FuncMDValue[12]", !30}
!72 = !{!"FuncMDMap[13]", ptr @test_high_ashr}
!73 = !{!"FuncMDValue[13]", !30}
