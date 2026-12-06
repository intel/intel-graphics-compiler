;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2024 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
;
; RUN: %if llvm-16-plus %{ igc_opt --opaque-pointers -enable-debugify -igc-lower-implicit-arg-intrinsic -S 2>&1 < %s | FileCheck --check-prefixes=CHECK,CHECK-OPAQUE %s %}
; RUN: %if !llvm-17-plus %{ igc_opt --typed-pointers -enable-debugify -igc-lower-implicit-arg-intrinsic -S 2>&1 < %s | FileCheck --check-prefixes=CHECK,CHECK-TYPED %s %}
; ------------------------------------------------
; LowerImplicitArgIntrinsics
; ------------------------------------------------

; Debug-info related check
; CHECK-NOT: WARNING
; CHECK: CheckModuleDebugify: PASS

define spir_func void @test(i32 addrspace(1)* %dst, <8 x i32> %r0, <8 x i32> %payloadHeader, i16 %localIdX, i16 %localIdY, i16 %localIdZ, i8* %privateBase, i32 %bufferOffset) #0 {
; CHECK:  entry:
; CHECK:    [[SIMD:%.*]] = call i32 @llvm.genx.GenISA.simdSize.i32()
; CHECK:    [[LANE:%.*]] = call i16 @llvm.genx.GenISA.simdLaneId.i16()
; CHECK-TYPED:    [[DST_ADDR:%.*]] = alloca i32 addrspace(1)*
; CHECK-OPAQUE:    [[DST_ADDR:%.*]] = alloca ptr addrspace(1)
; CHECK:    [[X:%.*]] = alloca i32
; CHECK:    [[Y:%.*]] = alloca i32
; CHECK:    [[Z:%.*]] = alloca i32
; CHECK-TYPED:    store i32 addrspace(1)* [[DST:%.*]], i32 addrspace(1)** [[DST_ADDR]]
; CHECK-OPAQUE:    store ptr addrspace(1) [[DST:%.*]], ptr [[DST_ADDR]]
;
; Local ID X: table pointer from implicit args (offset 72), per-thread block of
; max(simd, 16) * 6 bytes, X component at offset 0.
; CHECK:    [[CMP_X:%.*]] = icmp sgt i32 [[SIMD]], 16
; CHECK:    [[GRF_X:%.*]] = select i1 [[CMP_X]], i32 [[SIMD]], i32 16
; CHECK-TYPED:    [[TBL_X:%.*]] = load <1 x i64>, <1 x i64> addrspace(5)* inttoptr (i64 72 to <1 x i64> addrspace(5)*), align 8
; CHECK-OPAQUE:    [[TBL_X:%.*]] = load <1 x i64>, ptr addrspace(5) inttoptr (i64 72 to ptr addrspace(5)), align 8
; CHECK:    [[BASE_X:%.*]] = bitcast <1 x i64> [[TBL_X]] to i64
; CHECK:    [[R0_X:%.*]] = extractelement <8 x i32> %r0, i32 2
; CHECK:    [[TID_X:%.*]] = and i32 [[R0_X]], 255
; CHECK:    [[TSZ_X:%.*]] = mul i32 [[GRF_X]], 6
; CHECK:    [[TOFF_X:%.*]] = mul i32 [[TSZ_X]], [[TID_X]]
; CHECK:    [[TOFF64_X:%.*]] = zext i32 [[TOFF_X]] to i64
; CHECK:    [[TBASE_X:%.*]] = add i64 [[TOFF64_X]], [[BASE_X]]
; CHECK:    [[COFF_X:%.*]] = mul i32 [[GRF_X]], 0
; CHECK:    [[LOFF_X:%.*]] = mul i16 [[LANE]], 2
; CHECK:    [[LOFF64_X:%.*]] = zext i16 [[LOFF_X]] to i64
; CHECK:    [[COFF64_X:%.*]] = zext i32 [[COFF_X]] to i64
; CHECK:    [[OFF_X:%.*]] = add i64 [[COFF64_X]], [[LOFF64_X]]
; CHECK:    [[ADDR_X:%.*]] = add i64 [[OFF_X]], [[TBASE_X]]
; CHECK-TYPED:    [[PTR_X:%.*]] = inttoptr i64 [[ADDR_X]] to i16 addrspace(1)*
; CHECK-OPAQUE:    [[PTR_X:%.*]] = inttoptr i64 [[ADDR_X]] to ptr addrspace(1)
; CHECK-TYPED:    [[LID_X:%.*]] = load i16, i16 addrspace(1)* [[PTR_X]]
; CHECK-OPAQUE:    [[LID_X:%.*]] = load i16, ptr addrspace(1) [[PTR_X]]
; CHECK:    [[EXT1:%.*]] = zext i16 [[LID_X]] to i32
; CHECK-TYPED:    store i32 [[EXT1]], i32* [[X]]
; CHECK-OPAQUE:    store i32 [[EXT1]], ptr [[X]]
;
; Local ID Y: same table, Y component at offset max(simd, 16) * 2.
; CHECK:    [[CMP_Y:%.*]] = icmp sgt i32 [[SIMD]], 16
; CHECK:    [[GRF_Y:%.*]] = select i1 [[CMP_Y]], i32 [[SIMD]], i32 16
; CHECK-TYPED:    [[TBL_Y:%.*]] = load <1 x i64>, <1 x i64> addrspace(5)* inttoptr (i64 72 to <1 x i64> addrspace(5)*), align 8
; CHECK-OPAQUE:    [[TBL_Y:%.*]] = load <1 x i64>, ptr addrspace(5) inttoptr (i64 72 to ptr addrspace(5)), align 8
; CHECK:    [[BASE_Y:%.*]] = bitcast <1 x i64> [[TBL_Y]] to i64
; CHECK:    [[R0_Y:%.*]] = extractelement <8 x i32> %r0, i32 2
; CHECK:    [[TID_Y:%.*]] = and i32 [[R0_Y]], 255
; CHECK:    [[TSZ_Y:%.*]] = mul i32 [[GRF_Y]], 6
; CHECK:    [[TOFF_Y:%.*]] = mul i32 [[TSZ_Y]], [[TID_Y]]
; CHECK:    [[TOFF64_Y:%.*]] = zext i32 [[TOFF_Y]] to i64
; CHECK:    [[TBASE_Y:%.*]] = add i64 [[TOFF64_Y]], [[BASE_Y]]
; CHECK:    [[COFF_Y:%.*]] = mul i32 [[GRF_Y]], 2
; CHECK:    [[LOFF_Y:%.*]] = mul i16 [[LANE]], 2
; CHECK:    [[LOFF64_Y:%.*]] = zext i16 [[LOFF_Y]] to i64
; CHECK:    [[COFF64_Y:%.*]] = zext i32 [[COFF_Y]] to i64
; CHECK:    [[OFF_Y:%.*]] = add i64 [[COFF64_Y]], [[LOFF64_Y]]
; CHECK:    [[ADDR_Y:%.*]] = add i64 [[OFF_Y]], [[TBASE_Y]]
; CHECK-TYPED:    [[PTR_Y:%.*]] = inttoptr i64 [[ADDR_Y]] to i16 addrspace(1)*
; CHECK-OPAQUE:    [[PTR_Y:%.*]] = inttoptr i64 [[ADDR_Y]] to ptr addrspace(1)
; CHECK-TYPED:    [[LID_Y:%.*]] = load i16, i16 addrspace(1)* [[PTR_Y]]
; CHECK-OPAQUE:    [[LID_Y:%.*]] = load i16, ptr addrspace(1) [[PTR_Y]]
; CHECK:    [[EXT2:%.*]] = zext i16 [[LID_Y]] to i32
; CHECK-TYPED:    store i32 [[EXT2]], i32* [[Y]]
; CHECK-OPAQUE:    store i32 [[EXT2]], ptr [[Y]]
;
; Local ID Z: same table, Z component at offset max(simd, 16) * 4.
; CHECK:    [[CMP_Z:%.*]] = icmp sgt i32 [[SIMD]], 16
; CHECK:    [[GRF_Z:%.*]] = select i1 [[CMP_Z]], i32 [[SIMD]], i32 16
; CHECK-TYPED:    [[TBL_Z:%.*]] = load <1 x i64>, <1 x i64> addrspace(5)* inttoptr (i64 72 to <1 x i64> addrspace(5)*), align 8
; CHECK-OPAQUE:    [[TBL_Z:%.*]] = load <1 x i64>, ptr addrspace(5) inttoptr (i64 72 to ptr addrspace(5)), align 8
; CHECK:    [[BASE_Z:%.*]] = bitcast <1 x i64> [[TBL_Z]] to i64
; CHECK:    [[R0_Z:%.*]] = extractelement <8 x i32> %r0, i32 2
; CHECK:    [[TID_Z:%.*]] = and i32 [[R0_Z]], 255
; CHECK:    [[TSZ_Z:%.*]] = mul i32 [[GRF_Z]], 6
; CHECK:    [[TOFF_Z:%.*]] = mul i32 [[TSZ_Z]], [[TID_Z]]
; CHECK:    [[TOFF64_Z:%.*]] = zext i32 [[TOFF_Z]] to i64
; CHECK:    [[TBASE_Z:%.*]] = add i64 [[TOFF64_Z]], [[BASE_Z]]
; CHECK:    [[COFF_Z:%.*]] = mul i32 [[GRF_Z]], 4
; CHECK:    [[LOFF_Z:%.*]] = mul i16 [[LANE]], 2
; CHECK:    [[LOFF64_Z:%.*]] = zext i16 [[LOFF_Z]] to i64
; CHECK:    [[COFF64_Z:%.*]] = zext i32 [[COFF_Z]] to i64
; CHECK:    [[OFF_Z:%.*]] = add i64 [[COFF64_Z]], [[LOFF64_Z]]
; CHECK:    [[ADDR_Z:%.*]] = add i64 [[OFF_Z]], [[TBASE_Z]]
; CHECK-TYPED:    [[PTR_Z:%.*]] = inttoptr i64 [[ADDR_Z]] to i16 addrspace(1)*
; CHECK-OPAQUE:    [[PTR_Z:%.*]] = inttoptr i64 [[ADDR_Z]] to ptr addrspace(1)
; CHECK-TYPED:    [[LID_Z:%.*]] = load i16, i16 addrspace(1)* [[PTR_Z]]
; CHECK-OPAQUE:    [[LID_Z:%.*]] = load i16, ptr addrspace(1) [[PTR_Z]]
; CHECK:    [[EXT3:%.*]] = zext i16 [[LID_Z]] to i32
; CHECK-TYPED:    store i32 [[EXT3]], i32* [[Z]]
; CHECK-OPAQUE:    store i32 [[EXT3]], ptr [[Z]]
; CHECK-TYPED:    [[TMP24:%.*]] = load i32, i32* [[X]]
; CHECK-OPAQUE:    [[TMP24:%.*]] = load i32, ptr [[X]]
; CHECK-TYPED:    [[TMP25:%.*]] = load i32, i32* [[Y]]
; CHECK-OPAQUE:    [[TMP25:%.*]] = load i32, ptr [[Y]]
; CHECK:    [[ADD:%.*]] = add nsw i32 [[TMP24]], [[TMP25]]
; CHECK-TYPED:    [[TMP26:%.*]] = load i32, i32* [[Z]]
; CHECK-OPAQUE:    [[TMP26:%.*]] = load i32, ptr [[Z]]
; CHECK:    [[ADD5:%.*]] = add nsw i32 [[ADD]], [[TMP26]]
; CHECK-TYPED:    [[TMP27:%.*]] = load i32 addrspace(1)*, i32 addrspace(1)** [[DST_ADDR]]
; CHECK-OPAQUE:    [[TMP27:%.*]] = load ptr addrspace(1), ptr [[DST_ADDR]]
; CHECK-TYPED:    [[ARRAYIDX:%.*]] = getelementptr inbounds i32, i32 addrspace(1)* [[TMP27]], i64 0
; CHECK-OPAQUE:    [[ARRAYIDX:%.*]] = getelementptr inbounds i32, ptr addrspace(1) [[TMP27]], i64 0
; CHECK-TYPED:    store i32 [[ADD5]], i32 addrspace(1)* [[ARRAYIDX]]
; CHECK-OPAQUE:    store i32 [[ADD5]], ptr addrspace(1) [[ARRAYIDX]]
;
entry:
  %dst.addr = alloca i32 addrspace(1)*, align 8
  %x = alloca i32, align 4
  %y = alloca i32, align 4
  %z = alloca i32, align 4
  store i32 addrspace(1)* %dst, i32 addrspace(1)** %dst.addr, align 8
  %call.i = call i16 @llvm.genx.GenISA.getLocalID.X()
  %ext1 = zext i16 %call.i to i32
  store i32 %ext1, i32* %x, align 4
  %call1.i = call i16 @llvm.genx.GenISA.getLocalID.Y()
  %ext2 = zext i16 %call1.i to i32
  store i32 %ext2, i32* %y, align 4
  %call2.i = call i16 @llvm.genx.GenISA.getLocalID.Z()
  %ext3 = zext i16 %call2.i to i32
  store i32 %ext3, i32* %z, align 4
  %0 = load i32, i32* %x, align 4
  %1 = load i32, i32* %y, align 4
  %add = add nsw i32 %0, %1
  %2 = load i32, i32* %z, align 4
  %add5 = add nsw i32 %add, %2
  %3 = load i32 addrspace(1)*, i32 addrspace(1)** %dst.addr, align 8
  %arrayidx = getelementptr inbounds i32, i32 addrspace(1)* %3, i64 0
  store i32 %add5, i32 addrspace(1)* %arrayidx, align 4
  ret void
}

declare i16 @llvm.genx.GenISA.getLocalID.X()
declare i16 @llvm.genx.GenISA.getLocalID.Y()
declare i16 @llvm.genx.GenISA.getLocalID.Z()

attributes #0 = { convergent noinline nounwind optnone "visaStackCall" }

!igc.functions = !{!3}

!3 = !{void (i32 addrspace(1)*, <8 x i32>, <8 x i32>, i16, i16, i16, i8*, i32)* @test, !4}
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
!31 = !{!"FuncMDMap[0]", void (i32 addrspace(1)*, <8 x i32>, <8 x i32>, i16, i16, i16, i8*, i32)* @test}
!32 = !{!"FuncMDValue[0]", !30}
!33 = !{!"FuncMD", !31, !32}
!34 = !{!"ModuleMD", !33}
!IGCMetadata = !{!34}
