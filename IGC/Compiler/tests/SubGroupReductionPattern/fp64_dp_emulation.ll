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
; RUN: igc_opt -platformpvc -debugify -igc-subgroup-reduction-pattern -check-debugify -S < %s 2>&1 | FileCheck %s --check-prefixes=CHECK,CHECK-NATIVE
; RUN: igc_opt -platformpvc --regkey ForceDPEmulation=1 -debugify -igc-subgroup-reduction-pattern -check-debugify -S < %s 2>&1 | FileCheck %s --check-prefixes=CHECK,CHECK-EMU
; RUN: igc_opt -platformdg2 -debugify -igc-subgroup-reduction-pattern -check-debugify -S < %s 2>&1 | FileCheck %s --check-prefixes=CHECK,CHECK-EMU

; Test that double shuffle + op patterns are replaced with Wave* intrinsics only when FP64 is
; native. With FP64 emulation (forced, or on a platform without FP64 instructions), double
; arithmetic is emulated after this pass, and the emulation does not handle Wave* intrinsics,
; so the pattern has to stay as is. Patterns of other types are still replaced.

; Debug-info related check
; CHECK: CheckModuleDebugify: PASS

define double @wave_clustered_fadd_f64() {
entry:
; CHECK-LABEL: entry:
;
; CHECK-NATIVE:  %0 = call double @get_f64()
; CHECK-NATIVE:  [[RESULT:%.*]] = call double @llvm.genx.GenISA.WaveClustered.f64(double %0, i8 9, i32 2, i32 0)
; CHECK-NATIVE:  ret double [[RESULT]]
;
; CHECK-EMU-NOT: @llvm.genx.GenISA.WaveClustered
; CHECK-EMU:     %simdShuffle = call double @llvm.genx.GenISA.WaveShuffleIndex.f64(double %0, i32 %zext1, i32 0)
; CHECK-EMU:     %1 = fadd double %0, %simdShuffle
; CHECK-EMU:     ret double %1
  %simdLaneId = call i16 @llvm.genx.GenISA.simdLaneId()
  %0 = call double @get_f64()
  %xor1 = xor i16 %simdLaneId, 1
  %zext1 = zext i16 %xor1 to i32
  %simdShuffle = call double @llvm.genx.GenISA.WaveShuffleIndex.f64(double %0, i32 %zext1, i32 0)
  %1 = fadd double %0, %simdShuffle
  ret double %1
}

define double @wave_all_fmul_f64() {
entry:
; CHECK-LABEL: entry:
;
; CHECK-NATIVE:  %0 = call double @get_f64()
; CHECK-NATIVE:  [[RESULT:%.*]] = call double @llvm.genx.GenISA.WaveAll.f64(double %0, i8 10, i1 true, i32 0)
; CHECK-NATIVE:  ret double [[RESULT]]
;
; CHECK-EMU-NOT: @llvm.genx.GenISA.WaveAll
; CHECK-EMU:     %simdShuffleXor16 = call double @llvm.genx.GenISA.simdShuffleXor.f64(double %0, i32 16)
; CHECK-EMU:     %1 = fmul double %0, %simdShuffleXor16
; CHECK-EMU:     %simdShuffleXor8 = call double @llvm.genx.GenISA.simdShuffleXor.f64(double %1, i32 8)
; CHECK-EMU:     %2 = fmul double %1, %simdShuffleXor8
; CHECK-EMU:     %simdShuffleXor4 = call double @llvm.genx.GenISA.simdShuffleXor.f64(double %2, i32 4)
; CHECK-EMU:     %3 = fmul double %2, %simdShuffleXor4
; CHECK-EMU:     %simdShuffleXor2 = call double @llvm.genx.GenISA.simdShuffleXor.f64(double %3, i32 2)
; CHECK-EMU:     %4 = fmul double %3, %simdShuffleXor2
; CHECK-EMU:     %simdShuffleXor1 = call double @llvm.genx.GenISA.simdShuffleXor.f64(double %4, i32 1)
; CHECK-EMU:     %5 = fmul double %4, %simdShuffleXor1
; CHECK-EMU:     ret double %5
  %0 = call double @get_f64()
  %simdShuffleXor16 = call double @llvm.genx.GenISA.simdShuffleXor.f64(double %0, i32 16)
  %1 = fmul double %0, %simdShuffleXor16
  %simdShuffleXor8 = call double @llvm.genx.GenISA.simdShuffleXor.f64(double %1, i32 8)
  %2 = fmul double %1, %simdShuffleXor8
  %simdShuffleXor4 = call double @llvm.genx.GenISA.simdShuffleXor.f64(double %2, i32 4)
  %3 = fmul double %2, %simdShuffleXor4
  %simdShuffleXor2 = call double @llvm.genx.GenISA.simdShuffleXor.f64(double %3, i32 2)
  %4 = fmul double %3, %simdShuffleXor2
  %simdShuffleXor1 = call double @llvm.genx.GenISA.simdShuffleXor.f64(double %4, i32 1)
  %5 = fmul double %4, %simdShuffleXor1
  ret double %5
}

define double @wave_clustered_fmax_f64() {
entry:
; CHECK-LABEL: entry:
;
; CHECK-NATIVE:  %0 = call double @get_f64()
; CHECK-NATIVE:  [[RESULT:%.*]] = call double @llvm.genx.GenISA.WaveClustered.f64(double %0, i8 12, i32 4, i32 0)
; CHECK-NATIVE:  ret double [[RESULT]]
;
; CHECK-EMU-NOT: @llvm.genx.GenISA.WaveClustered
; CHECK-EMU:     %simdShuffleXor2 = call double @llvm.genx.GenISA.simdShuffleXor.f64(double %0, i32 2)
; CHECK-EMU:     %1 = call double @llvm.maxnum.f64(double %0, double %simdShuffleXor2)
; CHECK-EMU:     %simdShuffleXor1 = call double @llvm.genx.GenISA.simdShuffleXor.f64(double %1, i32 1)
; CHECK-EMU:     %2 = call double @llvm.maxnum.f64(double %1, double %simdShuffleXor1)
; CHECK-EMU:     ret double %2
  %0 = call double @get_f64()
  %simdShuffleXor2 = call double @llvm.genx.GenISA.simdShuffleXor.f64(double %0, i32 2)
  %1 = call double @llvm.maxnum.f64(double %0, double %simdShuffleXor2)
  %simdShuffleXor1 = call double @llvm.genx.GenISA.simdShuffleXor.f64(double %1, i32 1)
  %2 = call double @llvm.maxnum.f64(double %1, double %simdShuffleXor1)
  ret double %2
}

define float @wave_clustered_fadd_f32() {
entry:
; CHECK-LABEL: entry:
; CHECK:         %0 = call float @get_f32()
; CHECK:         [[RESULT:%.*]] = call float @llvm.genx.GenISA.WaveClustered.f32(float %0, i8 9, i32 2, i32 0)
; CHECK:         ret float [[RESULT]]
  %0 = call float @get_f32()
  %simdShuffleXor1 = call float @llvm.genx.GenISA.simdShuffleXor.f32(float %0, i32 1)
  %1 = fadd float %0, %simdShuffleXor1
  ret float %1
}

declare double @llvm.genx.GenISA.WaveShuffleIndex.f64(double, i32, i32)
declare double @llvm.genx.GenISA.simdShuffleXor.f64(double, i32)
declare float @llvm.genx.GenISA.simdShuffleXor.f32(float, i32)
declare i16 @llvm.genx.GenISA.simdLaneId()
declare double @llvm.maxnum.f64(double, double)

declare double @get_f64()
declare float @get_f32()

!igc.functions = !{!0, !1, !2, !3}

!0 = !{double ()* @wave_clustered_fadd_f64, !100}
!1 = !{double ()* @wave_all_fmul_f64, !100}
!2 = !{double ()* @wave_clustered_fmax_f64, !100}
!3 = !{float ()* @wave_clustered_fadd_f32, !100}
!100 = !{!101}
!101 = !{!"function_type", i32 0}
!103 = !{!"requiredSubGroupSize", i32 32}
!104 = !{!"requiredSubGroupSize", i32 32}
!105 = !{!"requiredSubGroupSize", i32 32}
!106 = !{!"requiredSubGroupSize", i32 32}
!110 = !{!"FuncMDMap[0]", double ()* @wave_clustered_fadd_f64}
!111 = !{!"FuncMDValue[0]", !103}
!112 = !{!"FuncMDMap[1]", double ()* @wave_all_fmul_f64}
!113 = !{!"FuncMDValue[1]", !104}
!114 = !{!"FuncMDMap[2]", double ()* @wave_clustered_fmax_f64}
!115 = !{!"FuncMDValue[2]", !105}
!116 = !{!"FuncMDMap[3]", float ()* @wave_clustered_fadd_f32}
!117 = !{!"FuncMDValue[3]", !106}
!118 = !{!"FuncMD", !110, !111, !112, !113, !114, !115, !116, !117}
!119 = !{!"ModuleMD", !118}
!IGCMetadata = !{!119}
