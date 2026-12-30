; RUN: %opt_new_pm_opaque -passes='FunctionGroupLegalization,GenXGroupBaling,print<GenXNumbering>,GenXLiveness,GenXLiveRanges,print<GenXLiveness>,invalidate<GenXLiveness>' \
; RUN: -march=genx64 -mcpu=Xe2 -mtriple=spir64-unknown-unknown -disable-output < %s 2>&1 | FileCheck %s

; CHECK: 17 call void (i32, ...) @sink
; CHECK: last; :{{.*}}10)

declare void @sink(i32, ...)

define dllexport spir_kernel void @kernel(i32 %last) #0 {
  call void (i32, ...) @sink(i32 0, { i32, i32 } zeroinitializer, i32 %last)
  ret void
}

attributes #0 = { "CMGenxMain" }
