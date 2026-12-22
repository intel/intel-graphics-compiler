;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; REQUIRES: regkeys, llvm-16-plus
;
; RUN: igc_opt --opaque-pointers --ocl --igc-private-mem-resolution --platformpvc \
; RUN:   --regkey EnablePrivMemNewSOATranspose=1 --regkey EnableSOAAcrossCalls=1 --regkey EnableSOAUniformArgs=0 \
; RUN:   --regkey EnableAggressiveSOAPromotion=1 --regkey EnableAggressiveSOAProfitabilityCheck=1 --regkey SOASequentialRunThreshold=4 \
; RUN:   -S %s | FileCheck %s
; RUN: igc_opt --opaque-pointers --ocl --igc-private-mem-resolution --platformpvc \
; RUN:   --regkey EnablePrivMemNewSOATranspose=1 --regkey EnableSOAAcrossCalls=1 --regkey EnableSOAUniformArgs=1 \
; RUN:   --regkey EnableAggressiveSOAPromotion=1 --regkey EnableAggressiveSOAProfitabilityCheck=1 --regkey SOASequentialRunThreshold=4 \
; RUN:   -S %s | FileCheck %s --check-prefixes=CHECK,UNIFORM

; Check that the profitability check keeps SoA promotion for struct and dynamically indexed array allocas
; while it keeps an array accessed with runs of constant indices in AoS layout. Only runs of constant
; indices within one array count, consecutive struct fields are not a vectorizable run. Modelled after
; workloads:
; - %sd: the kernel writes the leading float3/i32 fields one by one, the leading fields of sd->closure[0]
;   (fields of a struct in an array of structs) and one closure at a dynamic index, and @svm_node reads
;   sd->N and sd->I. None of these is a run within an array, so %sd stays SoA-promoted.
; - %stack: indexed dynamically in the kernel and in @svm_node, so it stays SoA-promoted.
; - %w: the kernel writes w[0..3] and @transform reads w[0..7], a run of constant indices, so it stays in
;   AoS layout.

; The per-lane stride is one 4-byte chunk in SoA layout and the whole alloca in AoS layout
; (704 bytes for %sd, 1024 for %stack and 64 for %w).
; CHECK-LABEL: define spir_kernel void @kernel(
; CHECK:       [[LANE:%.*]] = zext i16 {{%.*}} to i32
; CHECK-NOT:   mul i32 [[LANE]], {{704|1024}}
; CHECK-DAG:   mul i32 [[LANE]], 4
; CHECK-DAG:   mul i32 [[LANE]], 4
; CHECK-DAG:   mul i32 [[LANE]], 64
; CHECK-NOT:   mul i32 [[LANE]], {{704|1024}}
; CHECK-LABEL: define internal void @svm_node(
; CHECK:       call i32 @llvm.genx.GenISA.simdSize()
; With EnableSOAUniformArgs, @svm_node receives the uniform start of both buffers and rebuilds both lane
; bases at entry, before the accesses through %sd (the first instruction) are rewritten.
; UNIFORM:     [[ULANE:%.*]] = call i16 @llvm.genx.GenISA.simdLaneId()
; UNIFORM:     [[SDINT:%.*]] = ptrtoint ptr %sd to i64
; UNIFORM:     [[SDLANE:%.*]] = mul i64 {{%.*}}, 4
; UNIFORM:     add nuw nsw i64 [[SDINT]], [[SDLANE]]
; UNIFORM:     [[STINT:%.*]] = ptrtoint ptr %stack to i64
; UNIFORM:     [[STLANE:%.*]] = mul i64 {{%.*}}, 4
; UNIFORM:     add nuw nsw i64 [[STINT]], [[STLANE]]
; CHECK-LABEL: define internal i32 @transform(
; CHECK-NOT:   GenISA.simdSize
; CHECK:       ret i32

%struct.float3 = type { float, float, float }
%struct.ShaderClosure = type { %struct.float3, i32, float, %struct.float3, [40 x i8], [8 x i8] }
%struct.ShaderData = type { %struct.float3, %struct.float3, %struct.float3, %struct.float3, i32, i32, [8 x %struct.ShaderClosure] }

define spir_kernel void @kernel(ptr addrspace(1) %d, <8 x i32> %r0, <8 x i32> %payloadHeader, <3 x i32> %enqueuedLocalSize, i16 %localIdX, i16 %localIdY, i16 %localIdZ, ptr %privateBase) {
  %stack = alloca [255 x float], align 64
  %sd = alloca %struct.ShaderData, align 64
  %w = alloca [16 x i32], align 4
  %i = extractelement <8 x i32> %payloadHeader, i64 0
  %idx = zext i32 %i to i64
  ; sd->P, sd->N, sd->Ng, sd->I, sd->flag and sd->type
  store float 0.0, ptr %sd, align 64
  %P.y = getelementptr inbounds i8, ptr %sd, i64 4
  store float 0.0, ptr %P.y, align 4
  %P.z = getelementptr inbounds i8, ptr %sd, i64 8
  store float 0.0, ptr %P.z, align 8
  %N.x = getelementptr inbounds i8, ptr %sd, i64 12
  store float -0.0, ptr %N.x, align 4
  %N.y = getelementptr inbounds i8, ptr %sd, i64 16
  store float -0.0, ptr %N.y, align 16
  %N.z = getelementptr inbounds i8, ptr %sd, i64 20
  store float -0.0, ptr %N.z, align 4
  %Ng.x = getelementptr inbounds i8, ptr %sd, i64 24
  store float -0.0, ptr %Ng.x, align 8
  %Ng.y = getelementptr inbounds i8, ptr %sd, i64 28
  store float -0.0, ptr %Ng.y, align 4
  %Ng.z = getelementptr inbounds i8, ptr %sd, i64 32
  store float -0.0, ptr %Ng.z, align 32
  %I.x = getelementptr inbounds i8, ptr %sd, i64 36
  store float 1.0, ptr %I.x, align 4
  %I.y = getelementptr inbounds i8, ptr %sd, i64 40
  store float 0.0, ptr %I.y, align 8
  %I.z = getelementptr inbounds i8, ptr %sd, i64 44
  store float 0.0, ptr %I.z, align 4
  %flag = getelementptr inbounds i8, ptr %sd, i64 48
  store i32 16, ptr %flag, align 16
  %type = getelementptr inbounds i8, ptr %sd, i64 52
  store i32 0, ptr %type, align 4
  ; sd->closure[0].weight, sd->closure[0].type and sd->closure[0].sample_weight
  %cl0.w.x = getelementptr inbounds i8, ptr %sd, i64 56
  store float 1.0, ptr %cl0.w.x, align 8
  %cl0.w.y = getelementptr inbounds i8, ptr %sd, i64 60
  store float 1.0, ptr %cl0.w.y, align 4
  %cl0.w.z = getelementptr inbounds i8, ptr %sd, i64 64
  store float 1.0, ptr %cl0.w.z, align 64
  %cl0.type = getelementptr inbounds i8, ptr %sd, i64 68
  store i32 3, ptr %cl0.type, align 4
  %cl0.sw = getelementptr inbounds i8, ptr %sd, i64 72
  store float 1.0, ptr %cl0.sw, align 8
  ; sd->closure[i].weight.x
  %closure = getelementptr inbounds i8, ptr %sd, i64 56
  %cl = getelementptr inbounds %struct.ShaderClosure, ptr %closure, i64 %idx
  store float 1.0, ptr %cl, align 4
  call void @svm_node(ptr %sd, ptr %stack, i32 %i)
  ; w[0..3]
  store i32 1, ptr %w, align 4
  %w1 = getelementptr inbounds i8, ptr %w, i64 4
  store i32 2, ptr %w1, align 4
  %w2 = getelementptr inbounds i8, ptr %w, i64 8
  store i32 3, ptr %w2, align 4
  %w3 = getelementptr inbounds i8, ptr %w, i64 12
  store i32 4, ptr %w3, align 4
  %h = call i32 @transform(ptr %w)
  store i32 %h, ptr addrspace(1) %d, align 4
  %out.ptr = getelementptr inbounds float, ptr %stack, i64 %idx
  %out = load float, ptr %out.ptr, align 4
  store float %out, ptr addrspace(1) %d, align 4
  ret void
}

; Reads sd->N and sd->I and uses the stack with dynamic offsets, like the svm_node_* functions.
define internal void @svm_node(ptr %sd, ptr %stack, i32 %k) {
  %N.x = getelementptr inbounds i8, ptr %sd, i64 12
  %nx = load float, ptr %N.x, align 4
  %N.y = getelementptr inbounds i8, ptr %sd, i64 16
  %ny = load float, ptr %N.y, align 16
  %N.z = getelementptr inbounds i8, ptr %sd, i64 20
  %nz = load float, ptr %N.z, align 4
  %I.x = getelementptr inbounds i8, ptr %sd, i64 36
  %ix = load float, ptr %I.x, align 4
  %I.y = getelementptr inbounds i8, ptr %sd, i64 40
  %iy = load float, ptr %I.y, align 8
  %I.z = getelementptr inbounds i8, ptr %sd, i64 44
  %iz = load float, ptr %I.z, align 4
  %d0 = fmul float %nx, %ix
  %d1 = fmul float %ny, %iy
  %d2 = fmul float %nz, %iz
  %s0 = fadd float %d0, %d1
  %dot = fadd float %s0, %d2
  %kk = zext i32 %k to i64
  %in.ptr = getelementptr inbounds float, ptr %stack, i64 %kk
  %in = load float, ptr %in.ptr, align 4
  %r = fmul float %in, %dot
  %k1 = add i32 %k, 1
  %kk1 = zext i32 %k1 to i64
  %out.ptr = getelementptr inbounds float, ptr %stack, i64 %kk1
  store float %r, ptr %out.ptr, align 4
  ret void
}

; Reads w[0..7] with constant indices.
define internal i32 @transform(ptr %w) {
  %v0 = load i32, ptr %w, align 4
  %g1 = getelementptr inbounds i8, ptr %w, i64 4
  %v1 = load i32, ptr %g1, align 4
  %g2 = getelementptr inbounds i8, ptr %w, i64 8
  %v2 = load i32, ptr %g2, align 4
  %g3 = getelementptr inbounds i8, ptr %w, i64 12
  %v3 = load i32, ptr %g3, align 4
  %g4 = getelementptr inbounds i8, ptr %w, i64 16
  %v4 = load i32, ptr %g4, align 4
  %g5 = getelementptr inbounds i8, ptr %w, i64 20
  %v5 = load i32, ptr %g5, align 4
  %g6 = getelementptr inbounds i8, ptr %w, i64 24
  %v6 = load i32, ptr %g6, align 4
  %g7 = getelementptr inbounds i8, ptr %w, i64 28
  %v7 = load i32, ptr %g7, align 4
  %s0 = xor i32 %v0, %v1
  %s1 = xor i32 %v2, %v3
  %s2 = xor i32 %v4, %v5
  %s3 = xor i32 %v6, %v7
  %s4 = add i32 %s0, %s1
  %s5 = add i32 %s2, %s3
  %s = add i32 %s4, %s5
  ret i32 %s
}

!IGCMetadata = !{!0}
!igc.functions = !{!500, !520, !521}
!0 = !{!"ModuleMD", !1, !3}
!1 = !{!"compOpt", !2}
!2 = !{!"UseScratchSpacePrivateMemory", i1 false}
!3 = !{!"FuncMD", !10, !11}
!10 = !{!"FuncMDMap[0]", ptr @kernel}
!11 = !{!"FuncMDValue[0]", !20}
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
!500 = !{ptr @kernel, !408}
!520 = !{ptr @svm_node, !450}
!521 = !{ptr @transform, !450}
