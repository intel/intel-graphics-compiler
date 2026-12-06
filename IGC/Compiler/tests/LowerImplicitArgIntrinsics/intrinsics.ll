;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2022 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
;
; RUN: %if llvm-16-plus %{ igc_opt --opaque-pointers -enable-debugify -igc-lower-implicit-arg-intrinsic -S < %s 2>&1 | FileCheck --check-prefixes=CHECK,CHECK-OPAQUE %s %}
; RUN: %if !llvm-17-plus %{ igc_opt --typed-pointers -enable-debugify -igc-lower-implicit-arg-intrinsic -S < %s 2>&1 | FileCheck --check-prefixes=CHECK,CHECK-TYPED %s %}
; ------------------------------------------------
; LowerImplicitArgIntrinsics
; ------------------------------------------------

; Debug-info related check
; CHECK-NOT: WARNING
; CHECK: CheckModuleDebugify: PASS

define spir_func void @test(<3 x i32> addrspace(1)* %dst, <8 x i32> %r0, <8 x i32> %payloadHeader, i16 %localIdX, i16 %localIdY, i16 %localIdZ, i8* %privateBase, i32 %bufferOffset) #0 {
; CHECK-LABEL: @test(
; CHECK:  entry:
; CHECK-TYPED:    [[TMP0:%.*]] = load <3 x i32>, <3 x i32> addrspace(5)* inttoptr (i64 4 to <3 x i32> addrspace(5)*), align 4
; CHECK-OPAQUE:    [[TMP0:%.*]] = load <3 x i32>, ptr addrspace(5) inttoptr (i64 4 to ptr addrspace(5)), align 4
; CHECK-TYPED:    store <3 x i32> [[TMP0]], <3 x i32> addrspace(1)* [[DST:%.*]], align 4
; CHECK-OPAQUE:    store <3 x i32> [[TMP0]], ptr addrspace(1) [[DST:%.*]], align 4

; CHECK-TYPED:    [[TMP1:%.*]] = load <3 x i64>, <3 x i64> addrspace(5)* inttoptr (i64 48 to <3 x i64> addrspace(5)*), align 8
; CHECK-OPAQUE:    [[TMP1:%.*]] = load <3 x i64>, ptr addrspace(5) inttoptr (i64 48 to ptr addrspace(5)), align 8
; CHECK:    [[TMP2:%.*]] = extractelement <3 x i64> [[TMP1]], i64 0
; CHECK:    [[TMP3:%.*]] = trunc i64 [[TMP2]] to i32
; CHECK:    [[TMP4:%.*]] = insertelement <3 x i32> undef, i32 [[TMP3]], i64 0
; CHECK:    [[TMP5:%.*]] = extractelement <3 x i64> [[TMP1]], i64 1
; CHECK:    [[TMP6:%.*]] = trunc i64 [[TMP5]] to i32
; CHECK:    [[TMP7:%.*]] = insertelement <3 x i32> [[TMP4]], i32 [[TMP6]], i64 1
; CHECK:    [[TMP8:%.*]] = extractelement <3 x i64> [[TMP1]], i64 2
; CHECK:    [[TMP9:%.*]] = trunc i64 [[TMP8]] to i32
; CHECK:    [[TMP10:%.*]] = insertelement <3 x i32> [[TMP7]], i32 [[TMP9]], i64 2
; CHECK-TYPED:    store <3 x i32> [[TMP10]], <3 x i32> addrspace(1)* [[DST]], align 4
; CHECK-OPAQUE:    store <3 x i32> [[TMP10]], ptr addrspace(1) [[DST]], align 4

; CHECK-TYPED:    [[TMP11:%.*]] = load <3 x i64>, <3 x i64> addrspace(5)* inttoptr (i64 16 to <3 x i64> addrspace(5)*), align 8
; CHECK-OPAQUE:    [[TMP11:%.*]] = load <3 x i64>, ptr addrspace(5) inttoptr (i64 16 to ptr addrspace(5)), align 8
; CHECK:    [[TMP12:%.*]] = extractelement <3 x i64> [[TMP11]], i64 0
; CHECK:    [[TMP13:%.*]] = trunc i64 [[TMP12]] to i32
; CHECK:    [[TMP14:%.*]] = insertelement <3 x i32> undef, i32 [[TMP13]], i64 0
; CHECK:    [[TMP15:%.*]] = extractelement <3 x i64> [[TMP11]], i64 1
; CHECK:    [[TMP16:%.*]] = trunc i64 [[TMP15]] to i32
; CHECK:    [[TMP17:%.*]] = insertelement <3 x i32> [[TMP14]], i32 [[TMP16]], i64 1
; CHECK:    [[TMP18:%.*]] = extractelement <3 x i64> [[TMP11]], i64 2
; CHECK:    [[TMP19:%.*]] = trunc i64 [[TMP18]] to i32
; CHECK:    [[TMP20:%.*]] = insertelement <3 x i32> [[TMP17]], i32 [[TMP19]], i64 2
; CHECK-TYPED:    store <3 x i32> [[TMP20]], <3 x i32> addrspace(1)* [[DST]], align 4
; CHECK-OPAQUE:    store <3 x i32> [[TMP20]], ptr addrspace(1) [[DST]], align 4

; CHECK-TYPED:    [[TMP21:%.*]] = load <3 x i32>, <3 x i32> addrspace(5)* inttoptr (i64 80 to <3 x i32> addrspace(5)*), align 4
; CHECK-OPAQUE:    [[TMP21:%.*]] = load <3 x i32>, ptr addrspace(5) inttoptr (i64 80 to ptr addrspace(5)), align 4
; CHECK-TYPED:    store <3 x i32> [[TMP21]], <3 x i32> addrspace(1)* [[DST]], align 4
; CHECK-OPAQUE:    store <3 x i32> [[TMP21]], ptr addrspace(1) [[DST]], align 4

; CHECK-TYPED:    [[TMP22:%.*]] = load <1 x i64>, <1 x i64> addrspace(5)* inttoptr (i64 40 to <1 x i64> addrspace(5)*), align 8
; CHECK-OPAQUE:    [[TMP22:%.*]] = load <1 x i64>, ptr addrspace(5) inttoptr (i64 40 to ptr addrspace(5)), align 8
; CHECK:    [[TMP23:%.*]] = bitcast <1 x i64> [[TMP22]] to i64
; CHECK-TYPED:    [[TMP24:%.*]] = inttoptr i64 [[TMP23]] to i32 addrspace(1)*
; CHECK-OPAQUE:    [[TMP24:%.*]] = inttoptr i64 [[TMP23]] to ptr addrspace(1)
; CHECK-TYPED:    [[TMP25:%.*]] = load <1 x i32>, <1 x i32> addrspace(5)* null, align 4
; CHECK-OPAQUE:    [[TMP25:%.*]] = load <1 x i32>, ptr addrspace(5) null, align 4
; CHECK:    [[TMP26:%.*]] = bitcast <1 x i32> [[TMP25]] to i32
; CHECK:    [[TMP27:%.*]] = lshr i32 [[TMP26]], 16
; CHECK:    [[TMP28:%.*]] = and i32 [[TMP27]], 255
; CHECK-TYPED:    store i32 [[TMP28]], i32 addrspace(1)* [[TMP24]], align 4
; CHECK-OPAQUE:    store i32 [[TMP28]], ptr addrspace(1) [[TMP24]], align 4

entry:
  %0 = call <3 x i32> @llvm.genx.GenISA.getLocalSize.v4i32()
  store <3 x i32> %0, <3 x i32> addrspace(1)* %dst, align 4
  %1 = call <3 x i32> @llvm.genx.GenISA.getPayloadHeader.v4i32()
  store <3 x i32> %1, <3 x i32> addrspace(1)* %dst, align 4
  %2 = call <3 x i32> @llvm.genx.GenISA.getGlobalSize.v4i32()
  store <3 x i32> %2, <3 x i32> addrspace(1)* %dst, align 4
  %3 = call <3 x i32> @llvm.genx.GenISA.getNumWorkGroups.v4i32()
  store <3 x i32> %3, <3 x i32> addrspace(1)* %dst, align 4
  %4 = call i32 addrspace(1)* @llvm.genx.GenISA.getPrintfBuffer.p1i32()
  %5 = call i32 @llvm.genx.GenISA.getWorkDim.i32()
  store i32 %5, i32 addrspace(1)* %4, align 4
  ret void
}

declare <3 x i32> @llvm.genx.GenISA.getLocalSize.v4i32()

declare <3 x i32> @llvm.genx.GenISA.getPayloadHeader.v4i32()

declare <3 x i32> @llvm.genx.GenISA.getGlobalSize.v4i32()

declare <3 x i32> @llvm.genx.GenISA.getNumWorkGroups.v4i32()

declare i32 @llvm.genx.GenISA.getWorkDim.i32()

declare i32 addrspace(1)* @llvm.genx.GenISA.getPrintfBuffer.p1i32()

attributes #0 = { convergent noinline nounwind optnone "visaStackCall" }
attributes #1 = { nofree nosync nounwind readnone speculatable willreturn }

!igc.functions = !{!3}

!3 = !{void (<3 x i32> addrspace(1)*, <8 x i32>, <8 x i32>, i16, i16, i16, i8*, i32)* @test, !4}
!4 = !{!5}
!5 = !{!"function_type", i32 2}
!15 = !{!"argId", i32 0}
!16 = !{!"implicitArgInfoListVec[0]", !15}
!17 = !{!"argId", i32 1}
!18 = !{!"implicitArgInfoListVec[1]", !17}
!19 = !{!"argId", i32 8}
!20 = !{!"implicitArgInfoListVec[2]", !19}
!21 = !{!"argId", i32 9}
!22 = !{!"implicitArgInfoListVec[3]", !21}
!23 = !{!"argId", i32 10}
!24 = !{!"implicitArgInfoListVec[4]", !23}
!25 = !{!"argId", i32 13}
!26 = !{!"implicitArgInfoListVec[5]", !25}
!27 = !{!"argId", i32 15}
!28 = !{!"explicitArgNum", i32 0}
!29 = !{!"implicitArgInfoListVec[6]", !27, !28}
!30 = !{!"implicitArgInfoList", !16, !18, !20, !22, !24, !26, !29}
!31 = !{!"FuncMDMap[0]", void (<3 x i32> addrspace(1)*, <8 x i32>, <8 x i32>, i16, i16, i16, i8*, i32)* @test}
!32 = !{!"FuncMDValue[0]", !30}
!33 = !{!"FuncMD", !31, !32}
!34 = !{!"ModuleMD", !33}
!IGCMetadata = !{!34}
