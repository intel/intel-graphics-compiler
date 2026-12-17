; Legacy SPIR 1.2 encodes an inline sampler as i32 even though the mangled
; name says ocl_sampler. With opaque pointers the call can survive linking
; with the wrong signature. The literal is a filtering mode, not a handle.
;
; Both binding modes must go through the normal sampler initializer.
; RUN: igc_opt --opaque-pointers --platformbmg -igc-builtin-import -verify -S %s | FileCheck %s
; RUN: sed 's/!"UseBindlessImage", i1 true/!"UseBindlessImage", i1 false/' %s | \
; RUN:   igc_opt --opaque-pointers --platformbmg -igc-builtin-import -verify -S | FileCheck %s
;
; In bindless mode the runtime needs an inline sampler descriptor for each
; distinct literal. Without it the sampler message used the literal itself.
; RUN: igc_opt --opaque-pointers --platformbmg -igc-builtin-import \
; RUN:   -igc-process-func-attributes -always-inline -instcombine -simplifycfg \
; RUN:   -prepare-inline-sampler-for-bindless -igc-serialize-metadata -verify -S %s | \
; RUN:   FileCheck %s --check-prefix=BINDLESS

target triple = "spir64-unknown-unknown"

declare spir_func <4 x i32> @_Z12read_imageui11ocl_image2d11ocl_samplerDv2_i(ptr addrspace(1), i32, <2 x i32>)
declare spir_func <4 x float> @_Z11read_imagef11ocl_image2d11ocl_samplerDv2_f(ptr addrspace(1), i32, <2 x float>)

; CHECK-LABEL: define spir_kernel void @sample(
define spir_kernel void @sample(ptr addrspace(1) %raw, ptr addrspace(1) %image, ptr addrspace(1) %out) {
  ; CLK_ADDRESS_CLAMP_TO_EDGE | CLK_FILTER_NEAREST
  ; CHECK: [[NEAREST:%[^ ]+]] = call spir_func ptr addrspace(2) @__translate_sampler_initializer(i32 18)
  ; CHECK: call spir_func <4 x i32> @_Z12read_imageui{{.*}}(ptr addrspace(1) %raw, ptr addrspace(2) [[NEAREST]],
  %integer = call spir_func <4 x i32> @_Z12read_imageui11ocl_image2d11ocl_samplerDv2_i(
      ptr addrspace(1) %raw, i32 18, <2 x i32> zeroinitializer)

  ; CLK_ADDRESS_CLAMP_TO_EDGE | CLK_FILTER_LINEAR
  ; CHECK: [[LINEAR:%[^ ]+]] = call spir_func ptr addrspace(2) @__translate_sampler_initializer(i32 34)
  ; CHECK: call spir_func <4 x float> @_Z11read_imagef{{.*}}(ptr addrspace(1) %image, ptr addrspace(2) [[LINEAR]],
  %pixel = call spir_func <4 x float> @_Z11read_imagef11ocl_image2d11ocl_samplerDv2_f(
      ptr addrspace(1) %image, i32 34, <2 x float> zeroinitializer)
  %converted = uitofp <4 x i32> %integer to <4 x float>
  %sum = fadd <4 x float> %converted, %pixel
  store <4 x float> %sum, ptr addrspace(1) %out
  ret void
}

; BINDLESS-DAG: !{!"inlineSamplersMDVec[0]",
; BINDLESS-DAG: !{!"inlineSamplersMDVec[1]",
; BINDLESS-DAG: !{!"m_Value", i32 18}
; BINDLESS-DAG: !{!"m_Value", i32 34}

!igc.functions = !{!0}
!IGCMetadata = !{!3}
!0 = !{ptr @sample, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
!3 = !{!"ModuleMD", !4}
!4 = !{!"UseBindlessImage", i1 true}
