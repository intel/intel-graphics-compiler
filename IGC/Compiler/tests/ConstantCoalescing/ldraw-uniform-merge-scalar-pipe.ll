;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; Verify that with EnableScalarPipe, uniform loads merge into one load of up to
; 64 bytes (one GRF), with or without LSC, whatever ConstantCoalescingMaxLoadSize
; says. Without EnableScalarPipe, the same loads merge up to 128 bytes.

; REQUIRES: llvm-14-plus, regkeys
; RUN: igc_opt --opaque-pointers -ocl -platformPtl %s -S -o - -regkey EnableScalarPipe=1 -igc-constant-coalescing -dce | FileCheck %s --check-prefixes=CHECK,SP
; RUN: igc_opt --opaque-pointers -ocl -platformPtl %s -S -o - -regkey EnableScalarPipe=1,ConstantCoalescingMaxLoadSize=512 -igc-constant-coalescing -dce | FileCheck %s --check-prefixes=CHECK,SP
; RUN: igc_opt --opaque-pointers -ocl -platformdg2 %s -S -o - -regkey EnableScalarPipe=1 -igc-constant-coalescing -dce | FileCheck %s --check-prefixes=CHECK,SP
; RUN: igc_opt --opaque-pointers -ocl -platformxehpsdv %s -S -o - -regkey EnableScalarPipe=1 -igc-constant-coalescing -dce | FileCheck %s --check-prefixes=CHECK,SP
; RUN: igc_opt --opaque-pointers -ocl -platformPtl %s -S -o - -igc-constant-coalescing -dce | FileCheck %s --check-prefixes=CHECK,NOSP

target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"

; Each function loads the first and the last vector of a byte range.

; 64 bytes of DWORDs.
; CHECK-LABEL: define void @d32_64(
; CHECK:     [[CHUNK:%.*]] = call <16 x float> @llvm.genx.GenISA.ldrawvector.indexed.v16f32.p2555904(ptr addrspace(2555904) %buf, i32 %bufBase, i32 4, i1 false)
; CHECK-NOT: ldrawvector
; CHECK:     %hi = extractelement <16 x float> [[CHUNK]], i32 15
define void @d32_64(ptr addrspace(2555904) %buf, i32 %bufBase, ptr addrspace(1) %out) {
  %lo.v = call <4 x float> @llvm.genx.GenISA.ldrawvector.indexed.v4f32.p2555904(ptr addrspace(2555904) %buf, i32 %bufBase, i32 4, i1 false)
  %lo = extractelement <4 x float> %lo.v, i64 3
  %hi.addr = add i32 %bufBase, 48
  %hi.v = call <4 x float> @llvm.genx.GenISA.ldrawvector.indexed.v4f32.p2555904(ptr addrspace(2555904) %buf, i32 %hi.addr, i32 4, i1 false)
  %hi = extractelement <4 x float> %hi.v, i64 3
  %sum = fadd float %lo, %hi
  store float %sum, ptr addrspace(1) %out, align 4
  ret void
}

; 64 bytes of QWORDs.
; CHECK-LABEL: define void @d64_64(
; CHECK:     [[CHUNK:%.*]] = call <8 x double> @llvm.genx.GenISA.ldrawvector.indexed.v8f64.p2555904(ptr addrspace(2555904) %buf, i32 %bufBase, i32 8, i1 false)
; CHECK-NOT: ldrawvector
; CHECK:     %hi = extractelement <8 x double> [[CHUNK]], i32 7
define void @d64_64(ptr addrspace(2555904) %buf, i32 %bufBase, ptr addrspace(1) %out) {
  %lo.v = call <2 x double> @llvm.genx.GenISA.ldrawvector.indexed.v2f64.p2555904(ptr addrspace(2555904) %buf, i32 %bufBase, i32 8, i1 false)
  %lo = extractelement <2 x double> %lo.v, i64 1
  %hi.addr = add i32 %bufBase, 48
  %hi.v = call <2 x double> @llvm.genx.GenISA.ldrawvector.indexed.v2f64.p2555904(ptr addrspace(2555904) %buf, i32 %hi.addr, i32 8, i1 false)
  %hi = extractelement <2 x double> %hi.v, i64 1
  %sum = fadd double %lo, %hi
  store double %sum, ptr addrspace(1) %out, align 8
  ret void
}

; 80 bytes of DWORDs: the load is rounded up to 32 DWORDs without EnableScalarPipe.
; CHECK-LABEL: define void @d32_80(
; SP:        call <4 x float> @llvm.genx.GenISA.ldrawvector.indexed.v4f32.p2555904(ptr addrspace(2555904) %buf, i32 %bufBase, i32 4, i1 false)
; SP:        [[HI:%.*]] = call <4 x float> @llvm.genx.GenISA.ldrawvector.indexed.v4f32.p2555904
; SP-NOT:    ldrawvector
; SP:        %hi = extractelement <4 x float> [[HI]], i64 3
; NOSP:      [[CHUNK:%.*]] = call <32 x float> @llvm.genx.GenISA.ldrawvector.indexed.v32f32.p2555904(ptr addrspace(2555904) %buf, i32 %bufBase, i32 4, i1 false)
; NOSP-NOT:  ldrawvector
; NOSP:      %hi = extractelement <32 x float> [[CHUNK]], i32 19
define void @d32_80(ptr addrspace(2555904) %buf, i32 %bufBase, ptr addrspace(1) %out) {
  %lo.v = call <4 x float> @llvm.genx.GenISA.ldrawvector.indexed.v4f32.p2555904(ptr addrspace(2555904) %buf, i32 %bufBase, i32 4, i1 false)
  %lo = extractelement <4 x float> %lo.v, i64 3
  %hi.addr = add i32 %bufBase, 64
  %hi.v = call <4 x float> @llvm.genx.GenISA.ldrawvector.indexed.v4f32.p2555904(ptr addrspace(2555904) %buf, i32 %hi.addr, i32 4, i1 false)
  %hi = extractelement <4 x float> %hi.v, i64 3
  %sum = fadd float %lo, %hi
  store float %sum, ptr addrspace(1) %out, align 4
  ret void
}

declare <4 x float> @llvm.genx.GenISA.ldrawvector.indexed.v4f32.p2555904(ptr addrspace(2555904), i32, i32, i1)
declare <2 x double> @llvm.genx.GenISA.ldrawvector.indexed.v2f64.p2555904(ptr addrspace(2555904), i32, i32, i1)

!igc.functions = !{!10, !11, !12}
!10 = !{ptr @d32_64, !1}
!11 = !{ptr @d64_64, !1}
!12 = !{ptr @d32_80, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
