;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; REQUIRES: regkeys, llvm-16-plus
;
; RUN: igc_opt --opaque-pointers --ocl --igc-private-mem-resolution --platformPtl \
; RUN:   --regkey EnablePrivMemNewSOATranspose=2 --regkey EnableSOAAcrossCalls=1 \
; RUN:   --regkey EnableAggressiveSOAPromotion=1 --regkey EnableSOAMixedWidthAccess=1 --regkey EnableSOAUniformArgs=0 -S %s | FileCheck %s
; RUN: igc_opt --opaque-pointers --ocl --igc-private-mem-resolution --platformPtl \
; RUN:   --regkey EnablePrivMemNewSOATranspose=2 --regkey EnableSOAAcrossCalls=1 \
; RUN:   --regkey EnableAggressiveSOAPromotion=1 --regkey EnableSOAMixedWidthAccess=0 --regkey EnableSOAUniformArgs=0 -S %s \
; RUN:   | FileCheck %s --check-prefix=OFF

; A byte store at a dynamic byte offset into an int array is lowered byte-precisely with
; EnableSOAMixedWidthAccess also when it is in a callee the alloca is passed to: the callee
; addresses chunk x / 4 strided by the simd size, and byte x % 4 within it. Without
; EnableSOAMixedWidthAccess the element-type rules reject the alloca.

; CHECK-LABEL: define spir_kernel void @kernel(
; CHECK:       [[LANE:%.*]] = zext i16 {{%.*}} to i32
; CHECK:       mul i32 [[LANE]], 4
; CHECK:       call void @callee(ptr %{{.*}}, i32 %i)

; CHECK-LABEL: define internal void @callee(
; CHECK:       [[SIMD:%.*]] = call i32 @llvm.genx.GenISA.simdSize()
; CHECK:       [[BASE:%.*]] = ptrtoint ptr %p to i64
; CHECK:       [[BYTEOFF:%.*]] = mul nsw i32 %x, 1
; CHECK:       [[CHUNK:%.*]] = lshr i32 [[BYTEOFF]], 2
; CHECK:       [[CHUNKBYTES:%.*]] = mul i32 [[CHUNK]], 4
; CHECK:       [[ROW:%.*]] = mul i32 [[SIMD]], [[CHUNKBYTES]]
; CHECK:       [[ROW64:%.*]] = zext i32 [[ROW]] to i64
; CHECK:       [[ADDR:%.*]] = add nuw nsw i64 [[BASE]], [[ROW64]]
; CHECK:       [[INCHUNK:%.*]] = and i32 [[BYTEOFF]], 3
; CHECK:       [[PTR:%.*]] = inttoptr i64 [[ADDR]] to ptr
; CHECK:       [[B:%.*]] = getelementptr i8, ptr [[PTR]], i32 [[INCHUNK]]
; CHECK:       store i8 7, ptr [[B]], align 1

; OFF-LABEL: define spir_kernel void @kernel(
; OFF:         mul i32 %{{.*}}, 256
; OFF:         call void @callee(ptr %{{.*}}, i32 %i)

; OFF-LABEL: define internal void @callee(
; OFF-NOT:     lshr
; OFF:         [[B:%.*]] = getelementptr inbounds i8, ptr %p, i32 %x
; OFF:         store i8 7, ptr [[B]], align 1
define spir_kernel void @kernel(ptr addrspace(1) %d, <8 x i32> %r0, <8 x i32> %payloadHeader, <3 x i32> %enqueuedLocalSize, i16 %localIdX, i16 %localIdY, i16 %localIdZ, ptr %privateBase) {
  %a = alloca [64 x i32], align 4
  %i = extractelement <8 x i32> %payloadHeader, i64 0
  call void @callee(ptr %a, i32 %i)
  ret void
}

define internal void @callee(ptr %p, i32 %i) {
  %x = xor i32 %i, 3
  %b = getelementptr inbounds i8, ptr %p, i32 %x
  store i8 7, ptr %b, align 1
  ret void
}

!IGCMetadata = !{!0}
!igc.functions = !{!6, !7}

!0 = !{!"ModuleMD", !1, !3}
!1 = !{!"compOpt", !2}
!2 = !{!"UseScratchSpacePrivateMemory", i1 false}
!3 = !{!"FuncMD", !4, !5}
!4 = !{!"FuncMDMap[0]", ptr @kernel}
!5 = !{!"FuncMDValue[0]", !20}
!6 = !{ptr @kernel, !408}
!7 = !{ptr @callee, !450}
!20 = !{!"implicitArgInfoList", !21, !22, !23, !24, !25, !26, !27}
!21 = !{!"implicitArgInfoListVec[0]", !30}
!22 = !{!"implicitArgInfoListVec[1]", !31}
!23 = !{!"implicitArgInfoListVec[2]", !32}
!24 = !{!"implicitArgInfoListVec[3]", !33}
!25 = !{!"implicitArgInfoListVec[4]", !34}
!26 = !{!"implicitArgInfoListVec[5]", !35}
!27 = !{!"implicitArgInfoListVec[6]", !36}
!30 = !{!"argId", i32 0}
!31 = !{!"argId", i32 1}
!32 = !{!"argId", i32 7}
!33 = !{!"argId", i32 8}
!34 = !{!"argId", i32 9}
!35 = !{!"argId", i32 10}
!36 = !{!"argId", i32 13}
!408 = !{!409, !410}
!409 = !{!"function_type", i32 0}
!410 = !{!"implicit_arg_desc", !411, !412, !413, !414, !415, !416, !417}
!411 = !{i32 0}
!412 = !{i32 1}
!413 = !{i32 7}
!414 = !{i32 8}
!415 = !{i32 9}
!416 = !{i32 10}
!417 = !{i32 13}
!450 = !{!451}
!451 = !{!"function_type", i32 1}
