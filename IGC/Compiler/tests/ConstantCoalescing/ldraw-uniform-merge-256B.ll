;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; Verify that with ConstantCoalescingMaxLoadSize=256, uniform loads merge into
; one LSC load of up to 256 bytes: 64 DWORDs or 32 QWORDs. Without LSC (XeHP), an
; OWORD block load reads up to 128 bytes. A value other than 128, 256 or 512
; means 128.

; REQUIRES: llvm-14-plus, regkeys
; RUN: igc_opt --opaque-pointers -ocl -platformPtl %s -S -o - -regkey ConstantCoalescingMaxLoadSize=256 -igc-constant-coalescing -dce | FileCheck %s --check-prefixes=CHECK,M256
; RUN: igc_opt --opaque-pointers -ocl -platformdg2 %s -S -o - -regkey ConstantCoalescingMaxLoadSize=256 -igc-constant-coalescing -dce | FileCheck %s --check-prefixes=CHECK,M256
; RUN: igc_opt --opaque-pointers -ocl -platformPtl %s -S -o - -igc-constant-coalescing -dce | FileCheck %s --check-prefixes=CHECK,M128
; RUN: igc_opt --opaque-pointers -ocl -platformPtl %s -S -o - -regkey ConstantCoalescingMaxLoadSize=384 -igc-constant-coalescing -dce | FileCheck %s --check-prefixes=CHECK,M128
; RUN: igc_opt --opaque-pointers -ocl -platformxehpsdv %s -S -o - -regkey ConstantCoalescingMaxLoadSize=256 -igc-constant-coalescing -dce | FileCheck %s --check-prefixes=CHECK,M128

target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"

; Each function loads the first and the last vector of a byte range.

; 256 bytes of DWORDs.
; CHECK-LABEL: define void @d32_256(
; M256:      [[CHUNK:%.*]] = call <64 x float> @llvm.genx.GenISA.ldrawvector.indexed.v64f32.p2555904(ptr addrspace(2555904) %buf, i32 %bufBase, i32 4, i1 false)
; M256-NOT:  ldrawvector
; M256:      %hi = extractelement <64 x float> [[CHUNK]], i32 63
; M128:      call <4 x float> @llvm.genx.GenISA.ldrawvector.indexed.v4f32.p2555904(ptr addrspace(2555904) %buf, i32 %bufBase, i32 4, i1 false)
; M128:      [[HI:%.*]] = call <4 x float> @llvm.genx.GenISA.ldrawvector.indexed.v4f32.p2555904
; M128-NOT:  ldrawvector
; M128:      %hi = extractelement <4 x float> [[HI]], i64 3
define void @d32_256(ptr addrspace(2555904) %buf, i32 %bufBase, ptr addrspace(1) %out) {
  %lo.v = call <4 x float> @llvm.genx.GenISA.ldrawvector.indexed.v4f32.p2555904(ptr addrspace(2555904) %buf, i32 %bufBase, i32 4, i1 false)
  %lo = extractelement <4 x float> %lo.v, i64 3
  %hi.addr = add i32 %bufBase, 240
  %hi.v = call <4 x float> @llvm.genx.GenISA.ldrawvector.indexed.v4f32.p2555904(ptr addrspace(2555904) %buf, i32 %hi.addr, i32 4, i1 false)
  %hi = extractelement <4 x float> %hi.v, i64 3
  %sum = fadd float %lo, %hi
  store float %sum, ptr addrspace(1) %out, align 4
  ret void
}

; 256 bytes of QWORDs.
; CHECK-LABEL: define void @d64_256(
; M256:      [[CHUNK:%.*]] = call <32 x double> @llvm.genx.GenISA.ldrawvector.indexed.v32f64.p2555904(ptr addrspace(2555904) %buf, i32 %bufBase, i32 8, i1 false)
; M256-NOT:  ldrawvector
; M256:      %hi = extractelement <32 x double> [[CHUNK]], i32 31
; M128:      call <2 x double> @llvm.genx.GenISA.ldrawvector.indexed.v2f64.p2555904(ptr addrspace(2555904) %buf, i32 %bufBase, i32 8, i1 false)
; M128:      [[HI:%.*]] = call <2 x double> @llvm.genx.GenISA.ldrawvector.indexed.v2f64.p2555904
; M128-NOT:  ldrawvector
; M128:      %hi = extractelement <2 x double> [[HI]], i64 1
define void @d64_256(ptr addrspace(2555904) %buf, i32 %bufBase, ptr addrspace(1) %out) {
  %lo.v = call <2 x double> @llvm.genx.GenISA.ldrawvector.indexed.v2f64.p2555904(ptr addrspace(2555904) %buf, i32 %bufBase, i32 8, i1 false)
  %lo = extractelement <2 x double> %lo.v, i64 1
  %hi.addr = add i32 %bufBase, 240
  %hi.v = call <2 x double> @llvm.genx.GenISA.ldrawvector.indexed.v2f64.p2555904(ptr addrspace(2555904) %buf, i32 %hi.addr, i32 8, i1 false)
  %hi = extractelement <2 x double> %hi.v, i64 1
  %sum = fadd double %lo, %hi
  store double %sum, ptr addrspace(1) %out, align 8
  ret void
}

; 144 bytes of DWORDs: the load is rounded up to 64 DWORDs.
; CHECK-LABEL: define void @d32_144(
; M256:      [[CHUNK:%.*]] = call <64 x float> @llvm.genx.GenISA.ldrawvector.indexed.v64f32.p2555904(ptr addrspace(2555904) %buf, i32 %bufBase, i32 4, i1 false)
; M256-NOT:  ldrawvector
; M256:      %hi = extractelement <64 x float> [[CHUNK]], i32 35
; M128:      call <4 x float> @llvm.genx.GenISA.ldrawvector.indexed.v4f32.p2555904(ptr addrspace(2555904) %buf, i32 %bufBase, i32 4, i1 false)
; M128:      [[HI:%.*]] = call <4 x float> @llvm.genx.GenISA.ldrawvector.indexed.v4f32.p2555904
; M128-NOT:  ldrawvector
; M128:      %hi = extractelement <4 x float> [[HI]], i64 3
define void @d32_144(ptr addrspace(2555904) %buf, i32 %bufBase, ptr addrspace(1) %out) {
  %lo.v = call <4 x float> @llvm.genx.GenISA.ldrawvector.indexed.v4f32.p2555904(ptr addrspace(2555904) %buf, i32 %bufBase, i32 4, i1 false)
  %lo = extractelement <4 x float> %lo.v, i64 3
  %hi.addr = add i32 %bufBase, 128
  %hi.v = call <4 x float> @llvm.genx.GenISA.ldrawvector.indexed.v4f32.p2555904(ptr addrspace(2555904) %buf, i32 %hi.addr, i32 4, i1 false)
  %hi = extractelement <4 x float> %hi.v, i64 3
  %sum = fadd float %lo, %hi
  store float %sum, ptr addrspace(1) %out, align 4
  ret void
}

; 272 bytes of DWORDs.
; CHECK-LABEL: define void @d32_272(
; CHECK:     call <4 x float> @llvm.genx.GenISA.ldrawvector.indexed.v4f32.p2555904(ptr addrspace(2555904) %buf, i32 %bufBase, i32 4, i1 false)
; CHECK:     [[HI:%.*]] = call <4 x float> @llvm.genx.GenISA.ldrawvector.indexed.v4f32.p2555904
; CHECK-NOT: ldrawvector
; CHECK:     %hi = extractelement <4 x float> [[HI]], i64 3
define void @d32_272(ptr addrspace(2555904) %buf, i32 %bufBase, ptr addrspace(1) %out) {
  %lo.v = call <4 x float> @llvm.genx.GenISA.ldrawvector.indexed.v4f32.p2555904(ptr addrspace(2555904) %buf, i32 %bufBase, i32 4, i1 false)
  %lo = extractelement <4 x float> %lo.v, i64 3
  %hi.addr = add i32 %bufBase, 256
  %hi.v = call <4 x float> @llvm.genx.GenISA.ldrawvector.indexed.v4f32.p2555904(ptr addrspace(2555904) %buf, i32 %hi.addr, i32 4, i1 false)
  %hi = extractelement <4 x float> %hi.v, i64 3
  %sum = fadd float %lo, %hi
  store float %sum, ptr addrspace(1) %out, align 4
  ret void
}

declare <4 x float> @llvm.genx.GenISA.ldrawvector.indexed.v4f32.p2555904(ptr addrspace(2555904), i32, i32, i1)
declare <2 x double> @llvm.genx.GenISA.ldrawvector.indexed.v2f64.p2555904(ptr addrspace(2555904), i32, i32, i1)

!igc.functions = !{!10, !11, !12, !13}
!10 = !{ptr @d32_256, !1}
!11 = !{ptr @d64_256, !1}
!12 = !{ptr @d32_144, !1}
!13 = !{ptr @d32_272, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
