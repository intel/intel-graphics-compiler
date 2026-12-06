;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
;
; REQUIRES: regkeys
; RUN: igc_opt --opaque-pointers --platformbmg -regkey PullKernelArgs=1,OverrideOCLMaxParamSize=8192 --igc-pull-kernel-args -igc-serialize-metadata -S < %s 2>&1 | FileCheck %s --check-prefix=HIGH
; RUN: igc_opt --opaque-pointers --platformbmg -regkey PullKernelArgs=1,OverrideOCLMaxParamSize=8 --igc-pull-kernel-args -igc-serialize-metadata -S < %s 2>&1 | FileCheck %s --check-prefix=LOW

; With pulling, OverrideOCLMaxParamSize can only lower the push budget (2048 bytes by default)

target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "spir64-unknown-unknown"

%struct.Mid = type { [2040 x i8] }

; 8192 is clamped to 2048, so %k (past 2048 B) is pulled
define spir_kernel void @k_big(ptr byval(%struct.Mid) %s, i32 %n, i32 %m, i32 %k, ptr addrspace(1) %out) {
  %b = load i8, ptr %s, align 1
  %bz = zext i8 %b to i32
  %r0 = add i32 %n, %m
  %r1 = add i32 %r0, %k
  %r = add i32 %r1, %bz
  store i32 %r, ptr addrspace(1) %out, align 4
  ret void
}

; HIGH-LABEL: define spir_kernel void @k_big(
; HIGH:     %out_pulled = call ptr addrspace(5) @llvm.genx.GenISA.getKernelArgPtr.p5(i32 4)
; HIGH:     %k_pulled = call ptr addrspace(5) @llvm.genx.GenISA.getKernelArgPtr.p5(i32 3)
; HIGH-NOT: getKernelArgPtr
; HIGH:     %r0 = add i32 %n, %m


; 8 lets only %a and %b be pushed, %c and %out are pulled
define spir_kernel void @k_low(i32 %a, i32 %b, i32 %c, ptr addrspace(1) %out) {
  %r0 = add i32 %a, %b
  %r = add i32 %r0, %c
  store i32 %r, ptr addrspace(1) %out, align 4
  ret void
}

; LOW-LABEL: define spir_kernel void @k_low(
; LOW:     %out_pulled = call ptr addrspace(5) @llvm.genx.GenISA.getKernelArgPtr.p5(i32 3)
; LOW:     %c_pulled = call ptr addrspace(5) @llvm.genx.GenISA.getKernelArgPtr.p5(i32 2)
; LOW-NOT: getKernelArgPtr
; LOW:     %r0 = add i32 %a, %b

!igc.functions = !{!0, !3}
!IGCMetadata = !{!10}

!0 = !{ptr @k_big, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
!3 = !{ptr @k_low, !1}
!10 = !{!"ModuleMD", !11}
!11 = !{!"FuncMD", !12, !13, !14, !15}
!12 = distinct !{!"FuncMDMap[0]", ptr @k_big}
!13 = !{!"FuncMDValue[0]", !20}
!14 = distinct !{!"FuncMDMap[1]", ptr @k_low}
!15 = !{!"FuncMDValue[1]", !20}
!20 = !{!"functionType", !"KernelFunction"}
