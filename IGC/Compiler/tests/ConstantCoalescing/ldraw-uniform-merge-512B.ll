;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; Verify that with ConstantCoalescingMaxLoadSize=512, uniform loads merge into
; one LSC load of up to 512 bytes of QWORDs on a platform with 64-byte GRFs: an
; LSC load reads up to 64 elements into at most 8 GRFs. So DWORDs stop at 256
; bytes, QWORDs stop at 256 bytes on DG2 with its 32-byte GRFs, and a sub-DWORD
; load keeps the limit of 32 elements of the extract mask.

; REQUIRES: llvm-14-plus, regkeys
; RUN: igc_opt --opaque-pointers -ocl -platformPtl %s -S -o - -regkey ConstantCoalescingMaxLoadSize=512 -igc-constant-coalescing -dce | FileCheck %s --check-prefixes=CHECK,M512
; RUN: igc_opt --opaque-pointers -ocl -platformPtl %s -S -o - -regkey ConstantCoalescingMaxLoadSize=256 -igc-constant-coalescing -dce | FileCheck %s --check-prefixes=CHECK,SPLIT
; RUN: igc_opt --opaque-pointers -ocl -platformdg2 %s -S -o - -regkey ConstantCoalescingMaxLoadSize=512 -igc-constant-coalescing -dce | FileCheck %s --check-prefixes=CHECK,SPLIT
; RUN: igc_opt --opaque-pointers -ocl -platformxehpsdv %s -S -o - -regkey ConstantCoalescingMaxLoadSize=512 -igc-constant-coalescing -dce | FileCheck %s --check-prefixes=CHECK,SPLIT

target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"

; Each function loads the first and the last vector of a byte range.

; 512 bytes of QWORDs.
; CHECK-LABEL: define void @d64_512(
; M512:      [[CHUNK:%.*]] = call <64 x double> @llvm.genx.GenISA.ldrawvector.indexed.v64f64.p2555904(ptr addrspace(2555904) %buf, i32 %bufBase, i32 8, i1 false)
; M512-NOT:  ldrawvector
; M512:      %hi = extractelement <64 x double> [[CHUNK]], i32 63
; SPLIT:     call <2 x double> @llvm.genx.GenISA.ldrawvector.indexed.v2f64.p2555904(ptr addrspace(2555904) %buf, i32 %bufBase, i32 8, i1 false)
; SPLIT:     [[HI:%.*]] = call <2 x double> @llvm.genx.GenISA.ldrawvector.indexed.v2f64.p2555904
; SPLIT-NOT: ldrawvector
; SPLIT:     %hi = extractelement <2 x double> [[HI]], i64 1
define void @d64_512(ptr addrspace(2555904) %buf, i32 %bufBase, ptr addrspace(1) %out) {
  %lo.v = call <2 x double> @llvm.genx.GenISA.ldrawvector.indexed.v2f64.p2555904(ptr addrspace(2555904) %buf, i32 %bufBase, i32 8, i1 false)
  %lo = extractelement <2 x double> %lo.v, i64 1
  %hi.addr = add i32 %bufBase, 496
  %hi.v = call <2 x double> @llvm.genx.GenISA.ldrawvector.indexed.v2f64.p2555904(ptr addrspace(2555904) %buf, i32 %hi.addr, i32 8, i1 false)
  %hi = extractelement <2 x double> %hi.v, i64 1
  %sum = fadd double %lo, %hi
  store double %sum, ptr addrspace(1) %out, align 8
  ret void
}

; 512 bytes of DWORDs: 128 DWORDs.
; CHECK-LABEL: define void @d32_512(
; CHECK:     call <4 x float> @llvm.genx.GenISA.ldrawvector.indexed.v4f32.p2555904(ptr addrspace(2555904) %buf, i32 %bufBase, i32 4, i1 false)
; CHECK:     [[HI:%.*]] = call <4 x float> @llvm.genx.GenISA.ldrawvector.indexed.v4f32.p2555904
; CHECK-NOT: ldrawvector
; CHECK:     %hi = extractelement <4 x float> [[HI]], i64 3
define void @d32_512(ptr addrspace(2555904) %buf, i32 %bufBase, ptr addrspace(1) %out) {
  %lo.v = call <4 x float> @llvm.genx.GenISA.ldrawvector.indexed.v4f32.p2555904(ptr addrspace(2555904) %buf, i32 %bufBase, i32 4, i1 false)
  %lo = extractelement <4 x float> %lo.v, i64 3
  %hi.addr = add i32 %bufBase, 496
  %hi.v = call <4 x float> @llvm.genx.GenISA.ldrawvector.indexed.v4f32.p2555904(ptr addrspace(2555904) %buf, i32 %hi.addr, i32 4, i1 false)
  %hi = extractelement <4 x float> %hi.v, i64 3
  %sum = fadd float %lo, %hi
  store float %sum, ptr addrspace(1) %out, align 4
  ret void
}

; 64 bytes of halfs: 32 halfs.
; CHECK-LABEL: define void @f16_64(
; CHECK:     [[CHUNK:%.*]] = call <32 x half> @llvm.genx.GenISA.ldrawvector.indexed.v32f16.p2555904(ptr addrspace(2555904) %buf, i32 %bufBase, i32 4, i1 false)
; CHECK-NOT: ldrawvector
; CHECK:     %hi = extractelement <32 x half> [[CHUNK]], i32 31
define void @f16_64(ptr addrspace(2555904) %buf, i32 %bufBase, ptr addrspace(1) %out) {
  %lo.v = call <4 x half> @llvm.genx.GenISA.ldrawvector.indexed.v4f16.p2555904(ptr addrspace(2555904) %buf, i32 %bufBase, i32 4, i1 false)
  %lo = extractelement <4 x half> %lo.v, i64 3
  %hi.addr = add i32 %bufBase, 56
  %hi.v = call <4 x half> @llvm.genx.GenISA.ldrawvector.indexed.v4f16.p2555904(ptr addrspace(2555904) %buf, i32 %hi.addr, i32 4, i1 false)
  %hi = extractelement <4 x half> %hi.v, i64 3
  %sum = fadd half %lo, %hi
  store half %sum, ptr addrspace(1) %out, align 4
  ret void
}

; 128 bytes of halfs: 64 halfs.
; CHECK-LABEL: define void @f16_128(
; CHECK:     call <4 x half> @llvm.genx.GenISA.ldrawvector.indexed.v4f16.p2555904(ptr addrspace(2555904) %buf, i32 %bufBase, i32 4, i1 false)
; CHECK:     [[HI:%.*]] = call <4 x half> @llvm.genx.GenISA.ldrawvector.indexed.v4f16.p2555904
; CHECK-NOT: ldrawvector
; CHECK:     %hi = extractelement <4 x half> [[HI]], i64 3
define void @f16_128(ptr addrspace(2555904) %buf, i32 %bufBase, ptr addrspace(1) %out) {
  %lo.v = call <4 x half> @llvm.genx.GenISA.ldrawvector.indexed.v4f16.p2555904(ptr addrspace(2555904) %buf, i32 %bufBase, i32 4, i1 false)
  %lo = extractelement <4 x half> %lo.v, i64 3
  %hi.addr = add i32 %bufBase, 120
  %hi.v = call <4 x half> @llvm.genx.GenISA.ldrawvector.indexed.v4f16.p2555904(ptr addrspace(2555904) %buf, i32 %hi.addr, i32 4, i1 false)
  %hi = extractelement <4 x half> %hi.v, i64 3
  %sum = fadd half %lo, %hi
  store half %sum, ptr addrspace(1) %out, align 4
  ret void
}

declare <2 x double> @llvm.genx.GenISA.ldrawvector.indexed.v2f64.p2555904(ptr addrspace(2555904), i32, i32, i1)
declare <4 x float> @llvm.genx.GenISA.ldrawvector.indexed.v4f32.p2555904(ptr addrspace(2555904), i32, i32, i1)
declare <4 x half> @llvm.genx.GenISA.ldrawvector.indexed.v4f16.p2555904(ptr addrspace(2555904), i32, i32, i1)

!igc.functions = !{!10, !11, !12, !13}
!10 = !{ptr @d64_512, !1}
!11 = !{ptr @d32_512, !1}
!12 = !{ptr @f16_64, !1}
!13 = !{ptr @f16_128, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
