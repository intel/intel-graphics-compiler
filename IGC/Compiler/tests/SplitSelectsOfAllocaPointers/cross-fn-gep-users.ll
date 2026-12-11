;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; REQUIRES: regkeys, llvm-16-plus
;
; Check that a SELECT of alloca pointers whose loads and stores go through GEPs is split, with the GEPs replayed on
; each operand. In @callee the select operands are function arguments rooted at the caller's allocas, so the split
; loads are predicated (PTL) unless DisablePredicatedLoadForAllocaPtrSelectSplit forces regular loads (PVC).
; In @local_allocas the select operands are allocas of different sizes and the GEP after the select has a variable
; index; only the stateless run (EnableOCLScratchPrivateMemory=0) checks its loads, which must be predicated.
;
; RUN: igc_opt --opaque-pointers --ocl --platformpvc --igc-split-selects-of-alloca-pointers \
; RUN:   --regkey EnableSelectOfAllocaPtrSplit=1 --regkey DisablePredicatedLoadForAllocaPtrSelectSplit=1 \
; RUN:   --regkey EnableSOAAcrossCalls=1 -S %s | FileCheck %s --implicit-check-not="select i1 %c, ptr"
; RUN: igc_opt --opaque-pointers --ocl --platformPtl --igc-split-selects-of-alloca-pointers \
; RUN:   --regkey EnableSelectOfAllocaPtrSplit=1 --regkey DisablePredicatedLoadForAllocaPtrSelectSplit=0 \
; RUN:   --regkey EnableSOAAcrossCalls=1 -S %s | FileCheck %s --check-prefix=PRED --implicit-check-not="select i1 %c, ptr"
; RUN: igc_opt --opaque-pointers --ocl --platformPtl --igc-split-selects-of-alloca-pointers \
; RUN:   --regkey EnableSelectOfAllocaPtrSplit=1 --regkey DisablePredicatedLoadForAllocaPtrSelectSplit=0 \
; RUN:   --regkey EnableOCLScratchPrivateMemory=0 --regkey EnableSOAAcrossCalls=1 -S %s \
; RUN:   | FileCheck %s --check-prefix=STATELESS --implicit-check-not="select i1 %c, ptr"

; CHECK-LABEL: define internal float @callee(
; CHECK:       [[E:%.*]] = getelementptr inbounds float, ptr %stack, i32 %i
; CHECK:       [[X0:%.*]] = load float, ptr %sd, align 4
; CHECK:       [[X1:%.*]] = load float, ptr [[E]], align 4
; CHECK:       [[X:%.*]] = select i1 %c, float [[X0]], float [[X1]]
; CHECK:       [[Y0P:%.*]] = getelementptr inbounds i8, ptr %sd, i64 4
; CHECK:       [[Y1P:%.*]] = getelementptr inbounds i8, ptr [[E]], i64 4
; CHECK:       [[Y0:%.*]] = load float, ptr [[Y0P]], align 4
; CHECK:       [[Y1:%.*]] = load float, ptr [[Y1P]], align 4
; CHECK:       select i1 %c, float [[Y0]], float [[Y1]]
; CHECK:       br i1 %c
; CHECK:       [[Z0P:%.*]] = getelementptr inbounds i8, ptr %sd, i64 8
; CHECK:       store float [[X]], ptr [[Z0P]], align 4
; CHECK:       [[Z1P:%.*]] = getelementptr inbounds i8, ptr [[E]], i64 8
; CHECK:       store float [[X]], ptr [[Z1P]], align 4

; PRED-LABEL: define internal float @callee(
; PRED:       [[E:%.*]] = getelementptr inbounds float, ptr %stack, i32 %i
; PRED:       [[NOTC0:%.*]] = xor i1 %c, true
; PRED:       [[X0:%.*]] = call float @llvm.genx.GenISA.PredicatedLoad.f32.p0.f32(ptr %sd, i64 4, i1 %c, float poison)
; PRED:       [[X1:%.*]] = call float @llvm.genx.GenISA.PredicatedLoad.f32.p0.f32(ptr [[E]], i64 4, i1 [[NOTC0]], float poison)
; PRED:       [[X:%.*]] = select i1 %c, float [[X0]], float [[X1]]
; PRED:       [[Y0P:%.*]] = getelementptr inbounds i8, ptr %sd, i64 4
; PRED:       [[Y1P:%.*]] = getelementptr inbounds i8, ptr [[E]], i64 4
; PRED:       [[NOTC1:%.*]] = xor i1 %c, true
; PRED:       [[Y0:%.*]] = call float @llvm.genx.GenISA.PredicatedLoad.f32.p0.f32(ptr [[Y0P]], i64 4, i1 %c, float poison)
; PRED:       [[Y1:%.*]] = call float @llvm.genx.GenISA.PredicatedLoad.f32.p0.f32(ptr [[Y1P]], i64 4, i1 [[NOTC1]], float poison)
; PRED:       select i1 %c, float [[Y0]], float [[Y1]]
; PRED:       br i1 %c
; PRED:       [[Z0P:%.*]] = getelementptr inbounds i8, ptr %sd, i64 8
; PRED:       store float [[X]], ptr [[Z0P]], align 4
; PRED:       [[Z1P:%.*]] = getelementptr inbounds i8, ptr [[E]], i64 8
; PRED:       store float [[X]], ptr [[Z1P]], align 4

; STATELESS-LABEL: define spir_kernel void @local_allocas(
; STATELESS:       [[A:%.*]] = getelementptr {{.*}}float, ptr %a, i32 %i
; STATELESS:       [[B:%.*]] = getelementptr {{.*}}float, ptr %b, i32 %i
; STATELESS:       [[NOTC:%.*]] = xor i1 %c, true
; STATELESS:       [[VA:%.*]] = call float @llvm.genx.GenISA.PredicatedLoad.f32.p0.f32(ptr [[A]], i64 4, i1 %c, float poison)
; STATELESS:       [[VB:%.*]] = call float @llvm.genx.GenISA.PredicatedLoad.f32.p0.f32(ptr [[B]], i64 4, i1 [[NOTC]], float poison)
; STATELESS:       select i1 %c, float [[VA]], float [[VB]]

define spir_kernel void @kernel(ptr addrspace(1) %d, i32 %i, i1 %c) {
  %sd = alloca [16 x float], align 4
  %stack = alloca [64 x float], align 4
  %v = call float @callee(ptr %sd, ptr %stack, i32 %i, i1 %c)
  store float %v, ptr addrspace(1) %d, align 4
  ret void
}

define internal float @callee(ptr %sd, ptr %stack, i32 %i, i1 %c) {
  %e = getelementptr inbounds float, ptr %stack, i32 %i
  %p = select i1 %c, ptr %sd, ptr %e
  %x = load float, ptr %p, align 4
  %yp = getelementptr inbounds i8, ptr %p, i64 4
  %y = load float, ptr %yp, align 4
  %zp = getelementptr inbounds i8, ptr %p, i64 8
  store float %x, ptr %zp, align 4
  %v = fadd float %x, %y
  ret float %v
}

define spir_kernel void @local_allocas(ptr addrspace(1) %out, i32 %i, i1 %c) {
  %a = alloca [16 x float], align 4
  %b = alloca [64 x float], align 4
  %p = select i1 %c, ptr %a, ptr %b
  %e = getelementptr inbounds float, ptr %p, i32 %i
  %v = load float, ptr %e, align 4
  store float %v, ptr addrspace(1) %out, align 4
  ret void
}

!IGCMetadata = !{!6}
!igc.functions = !{!0, !2, !9}
!0 = !{ptr @kernel, !1}
!1 = !{!4}
!2 = !{ptr @callee, !3}
!3 = !{!5}
!4 = !{!"function_type", i32 0}
!5 = !{!"function_type", i32 1}
!6 = !{!"ModuleMD", !7}
!7 = !{!"compOpt", !8}
!8 = !{!"UseScratchSpacePrivateMemory", i1 false}
!9 = !{ptr @local_allocas, !1}
