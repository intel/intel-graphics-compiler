;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2021 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; RUN: %if llvm-16-plus %{ igc_opt --opaque-pointers %s -S -o - -igc-promote-constant-structs | FileCheck --check-prefixes=CHECK,CHECK-OPAQUE %s %}
; RUN: %if !llvm-17-plus %{ igc_opt --typed-pointers %s -S -o - -igc-promote-constant-structs | FileCheck --check-prefixes=CHECK,CHECK-TYPED %s %}


%struct.S = type { i64, i64, i64 }

; Function Attrs: convergent nounwind
define void @f0(i32 %src1) {
  %s1 = alloca %struct.S, align 8
  %s2 = alloca %struct.S, align 8
  %s1e0 = getelementptr inbounds %struct.S, %struct.S* %s1, i64 0, i32 0
  store i64 0, i64* %s1e0, align 8
  %s1e2 = getelementptr inbounds %struct.S, %struct.S* %s1, i64 0, i32 2
  store i64 0, i64* %s1e2, align 8
  %s1e1 = getelementptr inbounds %struct.S, %struct.S* %s1, i64 0, i32 1
  store i64 0, i64* %s1e1, align 8
  %1 = icmp eq i32 %src1, 0
  br i1 %1, label %bb1, label %bb2

bb1: ; preds = %0
  store i64 1, i64* %s1e1, align 8
  br label %bb2

bb2: ; preds = %0
  %2 = load i64, i64* %s1e2, align 8
  %3 = load i64, i64* %s1e2, align 8
  %4 = load i64, i64* %s1e1, align 8
  br label %bb3

bb3: ; preds = %bb2, %bb3
  %5 = phi i64 [ 4, %bb2 ], [ %7, %bb3 ]
  %6 = load i64, i64* %s1e2, align 8
  %7 = sub i64 %5, 1
  store i64 %7, i64* %s1e2, align 8
  %8 = load i64, i64* %s1e2, align 8
  %9 = icmp eq i64 %7, 0
  br i1 %9, label %bb3, label %bb4

bb4:
  %10 = bitcast %struct.S* %s1 to i8*
  %11 = bitcast %struct.S* %s2 to i8*
  call void @llvm.memcpy.p0i8.p0i8.i64(i8* %10, i8* %11, i64 8, i1 false)
  %12 = load i64, i64* %s1e0, align 8
  %13 = icmp eq i64 %12, 0
  ret void
}

; Function Attrs: nounwind
declare void @llvm.memcpy.p0i8.p0i8.i64(i8 * nocapture, i8 * nocapture, i64, i1) #0

attributes #0 = { nounwind }

 ; CHECK-LABEL: define void @f0
 ; CHECK:  %s1 = alloca %struct.S, align 8
 ; CHECK:  %s2 = alloca %struct.S, align 8
 ; CHECK-TYPED:  %s1e0 = getelementptr inbounds %struct.S, %struct.S* %s1, i64 0, i32 0
 ; CHECK-OPAQUE:  %s1e0 = getelementptr inbounds %struct.S, ptr %s1, i64 0, i32 0
 ; CHECK-TYPED:  store i64 0, i64* %s1e0, align 8
 ; CHECK-OPAQUE:  store i64 0, ptr %s1e0, align 8
 ; CHECK-TYPED:  %s1e2 = getelementptr inbounds %struct.S, %struct.S* %s1, i64 0, i32 2
 ; CHECK-OPAQUE:  %s1e2 = getelementptr inbounds %struct.S, ptr %s1, i64 0, i32 2
 ; CHECK-TYPED:  store i64 0, i64* %s1e2, align 8
 ; CHECK-OPAQUE:  store i64 0, ptr %s1e2, align 8
 ; CHECK-TYPED:  %s1e1 = getelementptr inbounds %struct.S, %struct.S* %s1, i64 0, i32 1
 ; CHECK-OPAQUE:  %s1e1 = getelementptr inbounds %struct.S, ptr %s1, i64 0, i32 1
 ; CHECK-TYPED:  store i64 0, i64* %s1e1, align 8
 ; CHECK-OPAQUE:  store i64 0, ptr %s1e1, align 8
 ; CHECK:  %1 = icmp eq i32 %src1, 0
 ; CHECK:  br i1 %1, label %bb1, label %bb2

 ; CHECK-TYPED:  store i64 1, i64* %s1e1, align 8
 ; CHECK-OPAQUE:  store i64 1, ptr %s1e1, align 8
 ; CHECK:  br label %bb2

 ; CHECK-TYPED:  %2 = load i64, i64* %s1e1, align 8
 ; CHECK-OPAQUE:  %2 = load i64, ptr %s1e1, align 8
 ; CHECK:  br label %bb3

 ; The first load in bb3 is loop-carried, so it is not promoted.
 ; CHECK:  %3 = phi i64 [ 4, %bb2 ], [ %5, %bb3 ]
 ; CHECK-TYPED:  %4 = load i64, i64* %s1e2, align 8
 ; CHECK-OPAQUE:  %4 = load i64, ptr %s1e2, align 8
 ; CHECK:  %5 = sub i64 %3, 1
 ; CHECK-TYPED:  store i64 %5, i64* %s1e2, align 8
 ; CHECK-OPAQUE:  store i64 %5, ptr %s1e2, align 8
 ; CHECK-TYPED:  %6 = load i64, i64* %s1e2, align 8
 ; CHECK-OPAQUE:  %6 = load i64, ptr %s1e2, align 8
 ; CHECK:  %7 = icmp eq i64 %5, 0
 ; CHECK:  br i1 %7, label %bb3, label %bb4

 ; CHECK-TYPED:  %8 = bitcast %struct.S* %s1 to i8*
 ; CHECK-OPAQUE:  %8 = bitcast ptr %s1 to ptr{{$}}
 ; CHECK-TYPED:  %9 = bitcast %struct.S* %s2 to i8*
 ; CHECK-OPAQUE:  %9 = bitcast ptr %s2 to ptr{{$}}
 ; CHECK-TYPED:  call void @llvm.memcpy.p0i8.p0i8.i64(i8* %8, i8* %9, i64 8, i1 false)
 ; CHECK-OPAQUE:  call void @llvm.memcpy.p0.p0.i64(ptr %8, ptr %9, i64 8, i1 false)
 ; CHECK-TYPED:  %10 = load i64, i64* %s1e0, align 8
 ; CHECK-OPAQUE:  %10 = load i64, ptr %s1e0, align 8
 ; CHECK:  %11 = icmp eq i64 %10, 0
 ; CHECK:  ret void
