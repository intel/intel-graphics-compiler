; RUN: %opt_new_pm_opaque -passes='FunctionGroupLegalization,GenXGroupBaling,GenXLiveness,GenXLiveRanges,print<GenXLiveness>,invalidate<GenXLiveness>' \
; RUN: -march=genx64 -mcpu=Xe2 -mtriple=spir64-unknown-unknown -disable-output < %s 2>&1 | FileCheck %s

; CHECK: input; :{{.*}}[[WEAK:\[w[0-9]+,[0-9]+\)]]
; CHECK: across_second; :{{.*}}[[WEAK]]

define internal spir_func void @leaf() {
  ret void
}

define internal spir_func void @first() {
  call spir_func void @second()
  call spir_func void @leaf()
  ret void
}

define internal spir_func void @second() {
  call spir_func void @first()
  ret void
}

define dllexport spir_kernel void @kernel(i32 %input, ptr %out) #0 {
  call spir_func void @first()
  %across_second = add i32 %input, 1
  call spir_func void @second()
  %result = add i32 %across_second, 1
  store volatile i32 %result, ptr %out
  ret void
}

attributes #0 = { "CMGenxMain" }
