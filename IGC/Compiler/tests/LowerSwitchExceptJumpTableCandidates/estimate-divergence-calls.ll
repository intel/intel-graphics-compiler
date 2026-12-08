;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
; RUN: igc_opt --opaque-pointers -igc-lower-switch-except-jump-table-candidates -S %s | FileCheck %s

; Check that a divergent value passed to a function makes its argument
; divergent, and the private memory that the function may write, and that the
; arguments of a subroutine are divergent.

; CHECK-LABEL: define {{.*}} @kernel(
; CHECK:       switch i32 %u, label
; CHECK-NOT:   switch
define spir_kernel void @kernel(i32 %x, i16 %localIdX) {
entry:
  %id = zext i16 %localIdX to i32
  call spir_func void @callee(i32 %x, i32 %id)
  call spir_func void @subroutine(i32 %x)
  %uniform = alloca i32, align 4
  %divergent = alloca i32, align 4
  call spir_func void @write(ptr %uniform, i32 %x)
  call spir_func void @write(ptr %divergent, i32 %id)
  %u = load i32, ptr %uniform, align 4
  switch i32 %u, label %next [
    i32 0, label %a
    i32 1, label %b
    i32 2, label %a
    i32 3, label %b
    i32 4, label %a
    i32 5, label %b
  ]
a:
  br label %next
b:
  br label %next
next:
  %d = load i32, ptr %divergent, align 4
  switch i32 %d, label %exit [
    i32 0, label %c
    i32 1, label %e
    i32 2, label %c
    i32 3, label %e
    i32 4, label %c
    i32 5, label %e
  ]
c:
  br label %exit
e:
  br label %exit
exit:
  ret void
}

; CHECK-LABEL: define {{.*}} @callee(
; CHECK:       switch i32 %u, label
; CHECK-NOT:   switch
define internal spir_func void @callee(i32 %u, i32 %d) {
entry:
  switch i32 %u, label %next [
    i32 0, label %a
    i32 1, label %b
    i32 2, label %a
    i32 3, label %b
    i32 4, label %a
    i32 5, label %b
  ]
a:
  br label %next
b:
  br label %next
next:
  switch i32 %d, label %exit [
    i32 0, label %c
    i32 1, label %e
    i32 2, label %c
    i32 3, label %e
    i32 4, label %c
    i32 5, label %e
  ]
c:
  br label %exit
e:
  br label %exit
exit:
  ret void
}

; CHECK-LABEL: define {{.*}} @subroutine(
; CHECK-NOT:   switch
define internal spir_func void @subroutine(i32 %u) #0 {
entry:
  switch i32 %u, label %exit [
    i32 0, label %a
    i32 1, label %b
    i32 2, label %a
    i32 3, label %b
    i32 4, label %a
    i32 5, label %b
  ]
a:
  br label %exit
b:
  br label %exit
exit:
  ret void
}

define internal spir_func void @write(ptr %p, i32 %v) {
  store i32 %v, ptr %p, align 4
  ret void
}

attributes #0 = { noinline }

!IGCMetadata = !{!0}
!igc.functions = !{!8}

!0 = !{!"ModuleMD", !1}
!1 = !{!"FuncMD", !2, !3}
!2 = !{!"FuncMDMap[0]", ptr @kernel}
!3 = !{!"FuncMDValue[0]", !4}
!4 = !{!"implicitArgInfoList", !5}
!5 = !{!"implicitArgInfoListVec[0]", !6}
!6 = !{!"argId", i32 8}
!7 = !{!"function_type", i32 0}
!8 = !{ptr @kernel, !9}
!9 = !{!7}
