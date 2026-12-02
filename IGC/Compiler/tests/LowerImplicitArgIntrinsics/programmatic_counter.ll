;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; RUN: igc_opt --opaque-pointers %s -S -o - --igc-lower-implicit-arg-intrinsic --platformdg2 | FileCheck %s

; The programmatic counter address and value used by a stack called function (a function called through a pointer
; can call the programmatic wait) are loaded from the implicit arg buffer filled by the runtime.
; offsetof(implicit_args, programmatic_counter_address) is 144, programmatic_counter_value is 152.

define spir_kernel void @test(ptr addrspace(1) %out, <8 x i32> %r0, <8 x i32> %payloadHeader, <3 x i32> %enqueuedLocalSize, i16 %localIdX, i16 %localIdY, i16 %localIdZ, ptr %privateBase, i32 %bufferOffset) #0 {
entry:
  %call = call spir_func i64 @wait_fn()
  store i64 %call, ptr addrspace(1) %out, align 8
  ret void
}

define spir_func i64 @wait_fn() #1 {
entry:
; CHECK-LABEL: @wait_fn(
; CHECK-NOT: GenISA.getProgrammaticCounter
; The fields are used only when the declared struct_size (first byte) is at least 160 (152 + 8).
; CHECK: load <1 x i64>, ptr addrspace(5) inttoptr (i64 144 to ptr addrspace(5))
; CHECK: [[SIZE:%.*]] = and i32 %{{.*}}, 255
; CHECK: [[OK:%.*]] = icmp uge i32 [[SIZE]], 160
; CHECK: [[A:%.*]] = select i1 [[OK]], i64 %{{.*}}, i64 0
; CHECK: inttoptr i64 [[A]] to ptr addrspace(1)
; CHECK: load <1 x i64>, ptr addrspace(5) inttoptr (i64 152 to ptr addrspace(5))
; CHECK: and i32 %{{.*}}, 255
; CHECK: icmp uge i32 %{{.*}}, 160
; CHECK: select i1 %{{.*}}, i64 %{{.*}}, i64 0
; CHECK-NOT: GenISA.getProgrammaticCounter
; CHECK: ret i64
  %addr = call ptr addrspace(1) @llvm.genx.GenISA.getProgrammaticCounterAddress.p1()
  %val = call i64 @llvm.genx.GenISA.getProgrammaticCounterValue.i64()
  %a = ptrtoint ptr addrspace(1) %addr to i64
  %r = add i64 %a, %val
  ret i64 %r
}

declare ptr addrspace(1) @llvm.genx.GenISA.getProgrammaticCounterAddress.p1() #2
declare i64 @llvm.genx.GenISA.getProgrammaticCounterValue.i64() #2

attributes #0 = { convergent noinline nounwind optnone }
attributes #1 = { convergent noinline nounwind optnone "visaStackCall" }
attributes #2 = { nounwind }

!igc.functions = !{!0, !4}

!0 = !{ptr @wait_fn, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 2}
!4 = !{ptr @test, !5}
!5 = !{!6}
!6 = !{!"function_type", i32 0}
!35 = !{!"FuncMDMap[0]", ptr @test}
!36 = !{!"FuncMDValue[0]", !34}
!34 = !{!"implicitArgInfoList"}
!37 = !{!"FuncMD", !35, !36}
!38 = !{!"ModuleMD", !37}
!IGCMetadata = !{!38}
