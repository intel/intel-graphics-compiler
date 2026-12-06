; REQUIRES: llvm-16-plus
; RUN: igc_opt --opaque-pointers -igc-preprocess-spvir -always-inline -ipsccp-legacy-wrapped -simplifycfg -S < %s | FileCheck %s

; The caller discards normalize(float3)'s result, but the builtin branches on its input.
; Without freeze this becomes br i1 poison following optimizations, so even the store can disappear.
; Freezing the argument makes either branch valid, both must reach the store.
define void @caller(ptr %out) {
; CHECK-LABEL: define void @caller(
; CHECK: store i32 42, ptr %out
; CHECK: ret void
  %input = call <3 x float> @helper()
  %unused = call <3 x float> @_Z21__spirv_ocl_normalizeDv3_f(<3 x float> %input)
  store i32 42, ptr %out
  ret void
}

define internal <3 x float> @helper() alwaysinline {
  ret <3 x float> poison
}

; Model only the input-dependent branch, the normalized value is unused.
define internal <3 x float> @_Z21__spirv_ocl_normalizeDv3_f(<3 x float> %direction) alwaysinline {
  %component = extractelement <3 x float> %direction, i32 0
  %zero = fcmp oeq float %component, 0.0
  br i1 %zero, label %is_zero, label %nonzero
is_zero:
  ret <3 x float> zeroinitializer
nonzero:
  ret <3 x float> %direction
}