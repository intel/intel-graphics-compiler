;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================

; The first compile spills, so the retry runs clone-address-arithmetic.


; REQUIRES: pvc-supported, llvm-17-plus
; RUN: llvm-as %s -o %t.bc
; RUN: ocloc compile -llvm_input -file %t.bc -device pvc -internal_options "-cl-intel-enable-auto-large-GRF-mode" -options "-igc_opts 'PrintToConsole=1, PrintAfter=igc-clone-address-arithmetic'" > %t.out 2>&1
; RUN: FileCheck %s --input-file=%t.out
; RUN: FileCheck %s --input-file=%t.out --check-prefix=SHARED

; CHECK-LABEL: define spir_kernel void @__omp_offloading_801_1a04320__Z7z_solve_l414(
; CHECK: = add i64 {{%.*}}, {{[0-9]+}}, !remat
; CHECK: Build succeeded.

; %78 and %81 are used in many address calculations and should not be cloned
; SHARED-NOT: = add i32 {{%[^,]+}}, 1, !remat

target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024"
target triple = "spir64-unknown-unknown"

; Function Attrs: nounwind
declare spir_func i64 @_Z13get_global_idj(i32) #0

; Function Attrs: nounwind memory(none)
declare spir_func double @_Z15__spirv_ocl_madddd(double, double, double) #1

; Function Attrs: noinline nounwind
define spir_kernel void @__omp_offloading_801_1a04320__Z7z_solve_l414(ptr addrspace(1) %0, ptr addrspace(1) %1, i64 %2, i64 %3, i64 %4, i64 %5, i64 %6, i64 %7) #2 !kernel_arg_addr_space !295 !kernel_arg_access_qual !296 !kernel_arg_type !297 !kernel_arg_type_qual !298 !kernel_arg_base_type !297 !kernel_arg_name !298 !spirv.ParameterDecorations !299 {
  %9 = trunc i64 %7 to i32
  %10 = trunc i64 %4 to i32
  %11 = icmp slt i32 %10, 1
  %12 = icmp slt i32 %9, 1
  %13 = select i1 %11, i1 true, i1 %12
  %14 = icmp sgt i64 %2, %3
  %15 = select i1 %13, i1 true, i1 %14
  br i1 %15, label %470, label %16

16:                                               ; preds = %8
  %17 = call spir_func i64 @_Z13get_global_idj(i32 0) #0
  %18 = call spir_func i64 @_Z13get_global_idj(i32 1) #0
  %19 = icmp slt i64 %3, %18
  br i1 %19, label %470, label %20

20:                                               ; preds = %16
  %21 = icmp sgt i64 %5, %6
  %22 = icmp slt i64 %6, %17
  %23 = select i1 %21, i1 true, i1 %22
  br i1 %23, label %470, label %24

24:                                               ; preds = %20
  %25 = getelementptr inbounds [5 x [5 x [3 x [162 x [161 x [161 x double]]]]]], ptr addrspace(1) %0, i64 0, i64 4, i64 4, i64 2
  %26 = getelementptr inbounds [5 x [5 x [3 x [162 x [161 x [161 x double]]]]]], ptr addrspace(1) %0, i64 0, i64 4, i64 3, i64 2
  %27 = getelementptr inbounds [5 x [5 x [3 x [162 x [161 x [161 x double]]]]]], ptr addrspace(1) %0, i64 0, i64 4, i64 2, i64 2
  %28 = getelementptr inbounds [5 x [5 x [3 x [162 x [161 x [161 x double]]]]]], ptr addrspace(1) %0, i64 0, i64 4, i64 1, i64 2
  %29 = getelementptr inbounds [5 x [5 x [3 x [162 x [161 x [161 x double]]]]]], ptr addrspace(1) %0, i64 0, i64 4, i64 0, i64 2
  %30 = getelementptr inbounds [5 x [5 x [3 x [162 x [161 x [161 x double]]]]]], ptr addrspace(1) %0, i64 0, i64 4, i64 4, i64 1
  %31 = getelementptr inbounds [5 x [5 x [3 x [162 x [161 x [161 x double]]]]]], ptr addrspace(1) %0, i64 0, i64 4, i64 3, i64 1
  %32 = getelementptr inbounds [5 x [5 x [3 x [162 x [161 x [161 x double]]]]]], ptr addrspace(1) %0, i64 0, i64 4, i64 2, i64 1
  %33 = getelementptr inbounds [5 x [5 x [3 x [162 x [161 x [161 x double]]]]]], ptr addrspace(1) %0, i64 0, i64 4, i64 1, i64 1
  %34 = getelementptr inbounds [5 x [5 x [3 x [162 x [161 x [161 x double]]]]]], ptr addrspace(1) %0, i64 0, i64 4, i64 0, i64 1
  %35 = getelementptr inbounds [5 x [5 x [3 x [162 x [161 x [161 x double]]]]]], ptr addrspace(1) %0, i64 0, i64 3, i64 4, i64 2
  %36 = getelementptr inbounds [5 x [5 x [3 x [162 x [161 x [161 x double]]]]]], ptr addrspace(1) %0, i64 0, i64 3, i64 3, i64 2
  %37 = getelementptr inbounds [5 x [5 x [3 x [162 x [161 x [161 x double]]]]]], ptr addrspace(1) %0, i64 0, i64 3, i64 2, i64 2
  %38 = getelementptr inbounds [5 x [5 x [3 x [162 x [161 x [161 x double]]]]]], ptr addrspace(1) %0, i64 0, i64 3, i64 1, i64 2
  %39 = getelementptr inbounds [5 x [5 x [3 x [162 x [161 x [161 x double]]]]]], ptr addrspace(1) %0, i64 0, i64 3, i64 0, i64 2
  %40 = getelementptr inbounds [5 x [5 x [3 x [162 x [161 x [161 x double]]]]]], ptr addrspace(1) %0, i64 0, i64 3, i64 4, i64 1
  %41 = getelementptr inbounds [5 x [5 x [3 x [162 x [161 x [161 x double]]]]]], ptr addrspace(1) %0, i64 0, i64 3, i64 3, i64 1
  %42 = getelementptr inbounds [5 x [5 x [3 x [162 x [161 x [161 x double]]]]]], ptr addrspace(1) %0, i64 0, i64 3, i64 2, i64 1
  %43 = getelementptr inbounds [5 x [5 x [3 x [162 x [161 x [161 x double]]]]]], ptr addrspace(1) %0, i64 0, i64 3, i64 1, i64 1
  %44 = getelementptr inbounds [5 x [5 x [3 x [162 x [161 x [161 x double]]]]]], ptr addrspace(1) %0, i64 0, i64 3, i64 0, i64 1
  %45 = getelementptr inbounds [5 x [5 x [3 x [162 x [161 x [161 x double]]]]]], ptr addrspace(1) %0, i64 0, i64 2, i64 4, i64 2
  %46 = getelementptr inbounds [5 x [5 x [3 x [162 x [161 x [161 x double]]]]]], ptr addrspace(1) %0, i64 0, i64 2, i64 3, i64 2
  %47 = getelementptr inbounds [5 x [5 x [3 x [162 x [161 x [161 x double]]]]]], ptr addrspace(1) %0, i64 0, i64 2, i64 2, i64 2
  %48 = getelementptr inbounds [5 x [5 x [3 x [162 x [161 x [161 x double]]]]]], ptr addrspace(1) %0, i64 0, i64 2, i64 1, i64 2
  %49 = getelementptr inbounds [5 x [5 x [3 x [162 x [161 x [161 x double]]]]]], ptr addrspace(1) %0, i64 0, i64 2, i64 0, i64 2
  %50 = getelementptr inbounds [5 x [5 x [3 x [162 x [161 x [161 x double]]]]]], ptr addrspace(1) %0, i64 0, i64 2, i64 4, i64 1
  %51 = getelementptr inbounds [5 x [5 x [3 x [162 x [161 x [161 x double]]]]]], ptr addrspace(1) %0, i64 0, i64 2, i64 3, i64 1
  %52 = getelementptr inbounds [5 x [5 x [3 x [162 x [161 x [161 x double]]]]]], ptr addrspace(1) %0, i64 0, i64 2, i64 2, i64 1
  %53 = getelementptr inbounds [5 x [5 x [3 x [162 x [161 x [161 x double]]]]]], ptr addrspace(1) %0, i64 0, i64 2, i64 1, i64 1
  %54 = getelementptr inbounds [5 x [5 x [3 x [162 x [161 x [161 x double]]]]]], ptr addrspace(1) %0, i64 0, i64 2, i64 0, i64 1
  %55 = getelementptr inbounds [5 x [5 x [3 x [162 x [161 x [161 x double]]]]]], ptr addrspace(1) %0, i64 0, i64 1, i64 4, i64 2
  %56 = getelementptr inbounds [5 x [5 x [3 x [162 x [161 x [161 x double]]]]]], ptr addrspace(1) %0, i64 0, i64 1, i64 3, i64 2
  %57 = getelementptr inbounds [5 x [5 x [3 x [162 x [161 x [161 x double]]]]]], ptr addrspace(1) %0, i64 0, i64 1, i64 2, i64 2
  %58 = getelementptr inbounds [5 x [5 x [3 x [162 x [161 x [161 x double]]]]]], ptr addrspace(1) %0, i64 0, i64 1, i64 1, i64 2
  %59 = getelementptr inbounds [5 x [5 x [3 x [162 x [161 x [161 x double]]]]]], ptr addrspace(1) %0, i64 0, i64 1, i64 0, i64 2
  %60 = getelementptr inbounds [5 x [5 x [3 x [162 x [161 x [161 x double]]]]]], ptr addrspace(1) %0, i64 0, i64 1, i64 4, i64 1
  %61 = getelementptr inbounds [5 x [5 x [3 x [162 x [161 x [161 x double]]]]]], ptr addrspace(1) %0, i64 0, i64 1, i64 3, i64 1
  %62 = getelementptr inbounds [5 x [5 x [3 x [162 x [161 x [161 x double]]]]]], ptr addrspace(1) %0, i64 0, i64 1, i64 2, i64 1
  %63 = getelementptr inbounds [5 x [5 x [3 x [162 x [161 x [161 x double]]]]]], ptr addrspace(1) %0, i64 0, i64 1, i64 1, i64 1
  %64 = getelementptr inbounds [5 x [5 x [3 x [162 x [161 x [161 x double]]]]]], ptr addrspace(1) %0, i64 0, i64 1, i64 0, i64 1
  %65 = getelementptr inbounds [5 x [5 x [3 x [162 x [161 x [161 x double]]]]]], ptr addrspace(1) %0, i64 0, i64 0, i64 4, i64 2
  %66 = getelementptr inbounds [5 x [5 x [3 x [162 x [161 x [161 x double]]]]]], ptr addrspace(1) %0, i64 0, i64 0, i64 3, i64 2
  %67 = getelementptr inbounds [5 x [5 x [3 x [162 x [161 x [161 x double]]]]]], ptr addrspace(1) %0, i64 0, i64 0, i64 2, i64 2
  %68 = getelementptr inbounds [5 x [5 x [3 x [162 x [161 x [161 x double]]]]]], ptr addrspace(1) %0, i64 0, i64 0, i64 1, i64 2
  %69 = bitcast ptr addrspace(1) %0 to ptr addrspace(1)
  %70 = getelementptr inbounds [3 x [162 x [161 x [161 x double]]]], ptr addrspace(1) %69, i64 0, i64 2
  %71 = getelementptr inbounds [5 x [5 x [3 x [162 x [161 x [161 x double]]]]]], ptr addrspace(1) %0, i64 0, i64 0, i64 4, i64 1
  %72 = getelementptr inbounds [5 x [5 x [3 x [162 x [161 x [161 x double]]]]]], ptr addrspace(1) %0, i64 0, i64 0, i64 3, i64 1
  %73 = getelementptr inbounds [5 x [5 x [3 x [162 x [161 x [161 x double]]]]]], ptr addrspace(1) %0, i64 0, i64 0, i64 2, i64 1
  %74 = getelementptr inbounds [5 x [5 x [3 x [162 x [161 x [161 x double]]]]]], ptr addrspace(1) %0, i64 0, i64 0, i64 1, i64 1
  %75 = bitcast ptr addrspace(1) %0 to ptr addrspace(1)
  %76 = getelementptr inbounds [3 x [162 x [161 x [161 x double]]]], ptr addrspace(1) %75, i64 0, i64 1
  %77 = trunc i64 %18 to i32
  %78 = add i32 %77, 1  ; should not be cloned
  %79 = sext i32 %78 to i64
  %80 = trunc i64 %17 to i32
  %81 = add i32 %80, 1 ; should not be cloned
  %82 = sext i32 %81 to i64
  %83 = bitcast ptr addrspace(1) %76 to ptr addrspace(1)
  %84 = getelementptr inbounds [161 x [161 x double]], ptr addrspace(1) %83, i64 0, i64 %79, i64 %82
  %85 = load double, ptr addrspace(1) %84, align 8
  %86 = fdiv double 1.000000e+00, %85
  %87 = bitcast ptr addrspace(1) %74 to ptr addrspace(1)
  %88 = getelementptr inbounds [161 x [161 x double]], ptr addrspace(1) %87, i64 0, i64 %79, i64 %82
  %89 = load double, ptr addrspace(1) %88, align 8
  %90 = fmul double %89, %86
  store double %90, ptr addrspace(1) %88, align 8
  %91 = bitcast ptr addrspace(1) %73 to ptr addrspace(1)
  %92 = getelementptr inbounds [161 x [161 x double]], ptr addrspace(1) %91, i64 0, i64 %79, i64 %82
  %93 = load double, ptr addrspace(1) %92, align 8
  %94 = fmul double %93, %86
  %95 = bitcast ptr addrspace(1) %72 to ptr addrspace(1)
  %96 = getelementptr inbounds [161 x [161 x double]], ptr addrspace(1) %95, i64 0, i64 %79, i64 %82
  %97 = load double, ptr addrspace(1) %96, align 8
  %98 = fmul double %97, %86
  %99 = bitcast ptr addrspace(1) %71 to ptr addrspace(1)
  %100 = getelementptr inbounds [161 x [161 x double]], ptr addrspace(1) %99, i64 0, i64 %79, i64 %82
  %101 = load double, ptr addrspace(1) %100, align 8
  %102 = fmul double %101, %86
  %103 = bitcast ptr addrspace(1) %70 to ptr addrspace(1)
  %104 = getelementptr inbounds [161 x [161 x double]], ptr addrspace(1) %103, i64 0, i64 %79, i64 %82
  %105 = load double, ptr addrspace(1) %104, align 8
  %106 = fmul double %105, %86
  %107 = bitcast ptr addrspace(1) %68 to ptr addrspace(1)
  %108 = getelementptr inbounds [161 x [161 x double]], ptr addrspace(1) %107, i64 0, i64 %79, i64 %82
  %109 = load double, ptr addrspace(1) %108, align 8
  %110 = fmul double %109, %86
  %111 = bitcast ptr addrspace(1) %67 to ptr addrspace(1)
  %112 = getelementptr inbounds [161 x [161 x double]], ptr addrspace(1) %111, i64 0, i64 %79, i64 %82
  %113 = load double, ptr addrspace(1) %112, align 8
  %114 = fmul double %113, %86
  %115 = bitcast ptr addrspace(1) %66 to ptr addrspace(1)
  %116 = getelementptr inbounds [161 x [161 x double]], ptr addrspace(1) %115, i64 0, i64 %79, i64 %82
  %117 = load double, ptr addrspace(1) %116, align 8
  %118 = fmul double %117, %86
  %119 = bitcast ptr addrspace(1) %65 to ptr addrspace(1)
  %120 = getelementptr inbounds [161 x [161 x double]], ptr addrspace(1) %119, i64 0, i64 %79, i64 %82
  %121 = load double, ptr addrspace(1) %120, align 8
  %122 = fmul double %121, %86
  %123 = getelementptr inbounds [163 x [163 x [5 x double]]], ptr addrspace(1) %1, i64 0, i64 %82, i64 %79
  %124 = bitcast ptr addrspace(1) %123 to ptr addrspace(1)
  %125 = load double, ptr addrspace(1) %124, align 8
  %126 = fmul double %125, %86
  %127 = bitcast ptr addrspace(1) %64 to ptr addrspace(1)
  %128 = getelementptr inbounds [161 x [161 x double]], ptr addrspace(1) %127, i64 0, i64 %79, i64 %82
  %129 = load double, ptr addrspace(1) %128, align 8
  %130 = bitcast ptr addrspace(1) %63 to ptr addrspace(1)
  %131 = getelementptr inbounds [161 x [161 x double]], ptr addrspace(1) %130, i64 0, i64 %79, i64 %82
  %132 = load double, ptr addrspace(1) %131, align 8
  %133 = fneg double %129
  %134 = call spir_func double @_Z15__spirv_ocl_madddd(double %133, double %90, double %132) #0
  store double %134, ptr addrspace(1) %131, align 8
  %135 = bitcast ptr addrspace(1) %62 to ptr addrspace(1)
  %136 = getelementptr inbounds [161 x [161 x double]], ptr addrspace(1) %135, i64 0, i64 %79, i64 %82
  %137 = load double, ptr addrspace(1) %136, align 8
  %138 = call spir_func double @_Z15__spirv_ocl_madddd(double %133, double %94, double %137) #0
  %139 = bitcast ptr addrspace(1) %61 to ptr addrspace(1)
  %140 = getelementptr inbounds [161 x [161 x double]], ptr addrspace(1) %139, i64 0, i64 %79, i64 %82
  %141 = load double, ptr addrspace(1) %140, align 8
  %142 = call spir_func double @_Z15__spirv_ocl_madddd(double %133, double %98, double %141) #0
  %143 = bitcast ptr addrspace(1) %60 to ptr addrspace(1)
  %144 = getelementptr inbounds [161 x [161 x double]], ptr addrspace(1) %143, i64 0, i64 %79, i64 %82
  %145 = load double, ptr addrspace(1) %144, align 8
  %146 = call spir_func double @_Z15__spirv_ocl_madddd(double %133, double %102, double %145) #0
  %147 = bitcast ptr addrspace(1) %59 to ptr addrspace(1)
  %148 = getelementptr inbounds [161 x [161 x double]], ptr addrspace(1) %147, i64 0, i64 %79, i64 %82
  %149 = load double, ptr addrspace(1) %148, align 8
  %150 = call spir_func double @_Z15__spirv_ocl_madddd(double %133, double %106, double %149) #0
  %151 = bitcast ptr addrspace(1) %58 to ptr addrspace(1)
  %152 = getelementptr inbounds [161 x [161 x double]], ptr addrspace(1) %151, i64 0, i64 %79, i64 %82
  %153 = load double, ptr addrspace(1) %152, align 8
  %154 = call spir_func double @_Z15__spirv_ocl_madddd(double %133, double %110, double %153) #0
  %155 = bitcast ptr addrspace(1) %57 to ptr addrspace(1)
  %156 = getelementptr inbounds [161 x [161 x double]], ptr addrspace(1) %155, i64 0, i64 %79, i64 %82
  %157 = load double, ptr addrspace(1) %156, align 8
  %158 = call spir_func double @_Z15__spirv_ocl_madddd(double %133, double %114, double %157) #0
  %159 = bitcast ptr addrspace(1) %56 to ptr addrspace(1)
  %160 = getelementptr inbounds [161 x [161 x double]], ptr addrspace(1) %159, i64 0, i64 %79, i64 %82
  %161 = load double, ptr addrspace(1) %160, align 8
  %162 = call spir_func double @_Z15__spirv_ocl_madddd(double %133, double %118, double %161) #0
  %163 = bitcast ptr addrspace(1) %55 to ptr addrspace(1)
  %164 = getelementptr inbounds [161 x [161 x double]], ptr addrspace(1) %163, i64 0, i64 %79, i64 %82
  %165 = load double, ptr addrspace(1) %164, align 8
  %166 = call spir_func double @_Z15__spirv_ocl_madddd(double %133, double %122, double %165) #0
  %167 = getelementptr inbounds [163 x [163 x [5 x double]]], ptr addrspace(1) %1, i64 0, i64 %82, i64 %79, i64 1
  %168 = load double, ptr addrspace(1) %167, align 8
  %169 = call spir_func double @_Z15__spirv_ocl_madddd(double %133, double %126, double %168) #0
  %170 = bitcast ptr addrspace(1) %54 to ptr addrspace(1)
  %171 = getelementptr inbounds [161 x [161 x double]], ptr addrspace(1) %170, i64 0, i64 %79, i64 %82
  %172 = load double, ptr addrspace(1) %171, align 8
  %173 = bitcast ptr addrspace(1) %53 to ptr addrspace(1)
  %174 = getelementptr inbounds [161 x [161 x double]], ptr addrspace(1) %173, i64 0, i64 %79, i64 %82
  %175 = load double, ptr addrspace(1) %174, align 8
  %176 = fneg double %172
  %177 = call spir_func double @_Z15__spirv_ocl_madddd(double %176, double %90, double %175) #0
  store double %177, ptr addrspace(1) %174, align 8
  %178 = bitcast ptr addrspace(1) %52 to ptr addrspace(1)
  %179 = getelementptr inbounds [161 x [161 x double]], ptr addrspace(1) %178, i64 0, i64 %79, i64 %82
  %180 = load double, ptr addrspace(1) %179, align 8
  %181 = call spir_func double @_Z15__spirv_ocl_madddd(double %176, double %94, double %180) #0
  %182 = bitcast ptr addrspace(1) %51 to ptr addrspace(1)
  %183 = getelementptr inbounds [161 x [161 x double]], ptr addrspace(1) %182, i64 0, i64 %79, i64 %82
  %184 = load double, ptr addrspace(1) %183, align 8
  %185 = call spir_func double @_Z15__spirv_ocl_madddd(double %176, double %98, double %184) #0
  %186 = bitcast ptr addrspace(1) %50 to ptr addrspace(1)
  %187 = getelementptr inbounds [161 x [161 x double]], ptr addrspace(1) %186, i64 0, i64 %79, i64 %82
  %188 = load double, ptr addrspace(1) %187, align 8
  %189 = call spir_func double @_Z15__spirv_ocl_madddd(double %176, double %102, double %188) #0
  %190 = bitcast ptr addrspace(1) %49 to ptr addrspace(1)
  %191 = getelementptr inbounds [161 x [161 x double]], ptr addrspace(1) %190, i64 0, i64 %79, i64 %82
  %192 = load double, ptr addrspace(1) %191, align 8
  %193 = call spir_func double @_Z15__spirv_ocl_madddd(double %176, double %106, double %192) #0
  %194 = bitcast ptr addrspace(1) %48 to ptr addrspace(1)
  %195 = getelementptr inbounds [161 x [161 x double]], ptr addrspace(1) %194, i64 0, i64 %79, i64 %82
  %196 = load double, ptr addrspace(1) %195, align 8
  %197 = call spir_func double @_Z15__spirv_ocl_madddd(double %176, double %110, double %196) #0
  %198 = bitcast ptr addrspace(1) %47 to ptr addrspace(1)
  %199 = getelementptr inbounds [161 x [161 x double]], ptr addrspace(1) %198, i64 0, i64 %79, i64 %82
  %200 = load double, ptr addrspace(1) %199, align 8
  %201 = call spir_func double @_Z15__spirv_ocl_madddd(double %176, double %114, double %200) #0
  %202 = bitcast ptr addrspace(1) %46 to ptr addrspace(1)
  %203 = getelementptr inbounds [161 x [161 x double]], ptr addrspace(1) %202, i64 0, i64 %79, i64 %82
  %204 = load double, ptr addrspace(1) %203, align 8
  %205 = call spir_func double @_Z15__spirv_ocl_madddd(double %176, double %118, double %204) #0
  %206 = bitcast ptr addrspace(1) %45 to ptr addrspace(1)
  %207 = getelementptr inbounds [161 x [161 x double]], ptr addrspace(1) %206, i64 0, i64 %79, i64 %82
  %208 = load double, ptr addrspace(1) %207, align 8
  %209 = call spir_func double @_Z15__spirv_ocl_madddd(double %176, double %122, double %208) #0
  %210 = getelementptr inbounds [163 x [163 x [5 x double]]], ptr addrspace(1) %1, i64 0, i64 %82, i64 %79, i64 2
  %211 = load double, ptr addrspace(1) %210, align 8
  %212 = call spir_func double @_Z15__spirv_ocl_madddd(double %176, double %126, double %211) #0
  %213 = bitcast ptr addrspace(1) %44 to ptr addrspace(1)
  %214 = getelementptr inbounds [161 x [161 x double]], ptr addrspace(1) %213, i64 0, i64 %79, i64 %82
  %215 = load double, ptr addrspace(1) %214, align 8
  %216 = bitcast ptr addrspace(1) %43 to ptr addrspace(1)
  %217 = getelementptr inbounds [161 x [161 x double]], ptr addrspace(1) %216, i64 0, i64 %79, i64 %82
  %218 = load double, ptr addrspace(1) %217, align 8
  %219 = fneg double %215
  %220 = call spir_func double @_Z15__spirv_ocl_madddd(double %219, double %90, double %218) #0
  store double %220, ptr addrspace(1) %217, align 8
  %221 = bitcast ptr addrspace(1) %42 to ptr addrspace(1)
  %222 = getelementptr inbounds [161 x [161 x double]], ptr addrspace(1) %221, i64 0, i64 %79, i64 %82
  %223 = load double, ptr addrspace(1) %222, align 8
  %224 = call spir_func double @_Z15__spirv_ocl_madddd(double %219, double %94, double %223) #0
  %225 = bitcast ptr addrspace(1) %41 to ptr addrspace(1)
  %226 = getelementptr inbounds [161 x [161 x double]], ptr addrspace(1) %225, i64 0, i64 %79, i64 %82
  %227 = load double, ptr addrspace(1) %226, align 8
  %228 = call spir_func double @_Z15__spirv_ocl_madddd(double %219, double %98, double %227) #0
  %229 = bitcast ptr addrspace(1) %40 to ptr addrspace(1)
  %230 = getelementptr inbounds [161 x [161 x double]], ptr addrspace(1) %229, i64 0, i64 %79, i64 %82
  %231 = load double, ptr addrspace(1) %230, align 8
  %232 = call spir_func double @_Z15__spirv_ocl_madddd(double %219, double %102, double %231) #0
  %233 = bitcast ptr addrspace(1) %39 to ptr addrspace(1)
  %234 = getelementptr inbounds [161 x [161 x double]], ptr addrspace(1) %233, i64 0, i64 %79, i64 %82
  %235 = load double, ptr addrspace(1) %234, align 8
  %236 = call spir_func double @_Z15__spirv_ocl_madddd(double %219, double %106, double %235) #0
  %237 = bitcast ptr addrspace(1) %38 to ptr addrspace(1)
  %238 = getelementptr inbounds [161 x [161 x double]], ptr addrspace(1) %237, i64 0, i64 %79, i64 %82
  %239 = load double, ptr addrspace(1) %238, align 8
  %240 = call spir_func double @_Z15__spirv_ocl_madddd(double %219, double %110, double %239) #0
  %241 = bitcast ptr addrspace(1) %37 to ptr addrspace(1)
  %242 = getelementptr inbounds [161 x [161 x double]], ptr addrspace(1) %241, i64 0, i64 %79, i64 %82
  %243 = load double, ptr addrspace(1) %242, align 8
  %244 = call spir_func double @_Z15__spirv_ocl_madddd(double %219, double %114, double %243) #0
  %245 = bitcast ptr addrspace(1) %36 to ptr addrspace(1)
  %246 = getelementptr inbounds [161 x [161 x double]], ptr addrspace(1) %245, i64 0, i64 %79, i64 %82
  %247 = load double, ptr addrspace(1) %246, align 8
  %248 = call spir_func double @_Z15__spirv_ocl_madddd(double %219, double %118, double %247) #0
  %249 = bitcast ptr addrspace(1) %35 to ptr addrspace(1)
  %250 = getelementptr inbounds [161 x [161 x double]], ptr addrspace(1) %249, i64 0, i64 %79, i64 %82
  %251 = load double, ptr addrspace(1) %250, align 8
  %252 = call spir_func double @_Z15__spirv_ocl_madddd(double %219, double %122, double %251) #0
  %253 = getelementptr inbounds [163 x [163 x [5 x double]]], ptr addrspace(1) %1, i64 0, i64 %82, i64 %79, i64 3
  %254 = load double, ptr addrspace(1) %253, align 8
  %255 = call spir_func double @_Z15__spirv_ocl_madddd(double %219, double %126, double %254) #0
  %256 = bitcast ptr addrspace(1) %34 to ptr addrspace(1)
  %257 = getelementptr inbounds [161 x [161 x double]], ptr addrspace(1) %256, i64 0, i64 %79, i64 %82
  %258 = load double, ptr addrspace(1) %257, align 8
  %259 = bitcast ptr addrspace(1) %33 to ptr addrspace(1)
  %260 = getelementptr inbounds [161 x [161 x double]], ptr addrspace(1) %259, i64 0, i64 %79, i64 %82
  %261 = load double, ptr addrspace(1) %260, align 8
  %262 = fneg double %258
  %263 = call spir_func double @_Z15__spirv_ocl_madddd(double %262, double %90, double %261) #0
  store double %263, ptr addrspace(1) %260, align 8
  %264 = bitcast ptr addrspace(1) %32 to ptr addrspace(1)
  %265 = getelementptr inbounds [161 x [161 x double]], ptr addrspace(1) %264, i64 0, i64 %79, i64 %82
  %266 = load double, ptr addrspace(1) %265, align 8
  %267 = call spir_func double @_Z15__spirv_ocl_madddd(double %262, double %94, double %266) #0
  %268 = bitcast ptr addrspace(1) %31 to ptr addrspace(1)
  %269 = getelementptr inbounds [161 x [161 x double]], ptr addrspace(1) %268, i64 0, i64 %79, i64 %82
  %270 = load double, ptr addrspace(1) %269, align 8
  %271 = call spir_func double @_Z15__spirv_ocl_madddd(double %262, double %98, double %270) #0
  %272 = bitcast ptr addrspace(1) %30 to ptr addrspace(1)
  %273 = getelementptr inbounds [161 x [161 x double]], ptr addrspace(1) %272, i64 0, i64 %79, i64 %82
  %274 = load double, ptr addrspace(1) %273, align 8
  %275 = call spir_func double @_Z15__spirv_ocl_madddd(double %262, double %102, double %274) #0
  %276 = bitcast ptr addrspace(1) %29 to ptr addrspace(1)
  %277 = getelementptr inbounds [161 x [161 x double]], ptr addrspace(1) %276, i64 0, i64 %79, i64 %82
  %278 = load double, ptr addrspace(1) %277, align 8
  %279 = call spir_func double @_Z15__spirv_ocl_madddd(double %262, double %106, double %278) #0
  %280 = bitcast ptr addrspace(1) %28 to ptr addrspace(1)
  %281 = getelementptr inbounds [161 x [161 x double]], ptr addrspace(1) %280, i64 0, i64 %79, i64 %82
  %282 = load double, ptr addrspace(1) %281, align 8
  %283 = call spir_func double @_Z15__spirv_ocl_madddd(double %262, double %110, double %282) #0
  %284 = bitcast ptr addrspace(1) %27 to ptr addrspace(1)
  %285 = getelementptr inbounds [161 x [161 x double]], ptr addrspace(1) %284, i64 0, i64 %79, i64 %82
  %286 = load double, ptr addrspace(1) %285, align 8
  %287 = call spir_func double @_Z15__spirv_ocl_madddd(double %262, double %114, double %286) #0
  %288 = bitcast ptr addrspace(1) %26 to ptr addrspace(1)
  %289 = getelementptr inbounds [161 x [161 x double]], ptr addrspace(1) %288, i64 0, i64 %79, i64 %82
  %290 = load double, ptr addrspace(1) %289, align 8
  %291 = call spir_func double @_Z15__spirv_ocl_madddd(double %262, double %118, double %290) #0
  %292 = bitcast ptr addrspace(1) %25 to ptr addrspace(1)
  %293 = getelementptr inbounds [161 x [161 x double]], ptr addrspace(1) %292, i64 0, i64 %79, i64 %82
  %294 = load double, ptr addrspace(1) %293, align 8
  %295 = call spir_func double @_Z15__spirv_ocl_madddd(double %262, double %122, double %294) #0
  %296 = getelementptr inbounds [163 x [163 x [5 x double]]], ptr addrspace(1) %1, i64 0, i64 %82, i64 %79, i64 4
  %297 = load double, ptr addrspace(1) %296, align 8
  %298 = call spir_func double @_Z15__spirv_ocl_madddd(double %262, double %126, double %297) #0
  %299 = fdiv double 1.000000e+00, %134
  %300 = fmul double %138, %299
  store double %300, ptr addrspace(1) %136, align 8
  %301 = fmul double %142, %299
  %302 = fmul double %146, %299
  %303 = fmul double %150, %299
  %304 = fmul double %154, %299
  %305 = fmul double %158, %299
  %306 = fmul double %162, %299
  %307 = fmul double %166, %299
  %308 = fmul double %169, %299
  %309 = fneg double %90
  %310 = call spir_func double @_Z15__spirv_ocl_madddd(double %309, double %300, double %94) #0
  store double %310, ptr addrspace(1) %92, align 8
  %311 = call spir_func double @_Z15__spirv_ocl_madddd(double %309, double %301, double %98) #0
  %312 = call spir_func double @_Z15__spirv_ocl_madddd(double %309, double %302, double %102) #0
  %313 = call spir_func double @_Z15__spirv_ocl_madddd(double %309, double %303, double %106) #0
  %314 = call spir_func double @_Z15__spirv_ocl_madddd(double %309, double %304, double %110) #0
  %315 = call spir_func double @_Z15__spirv_ocl_madddd(double %309, double %305, double %114) #0
  %316 = call spir_func double @_Z15__spirv_ocl_madddd(double %309, double %306, double %118) #0
  %317 = call spir_func double @_Z15__spirv_ocl_madddd(double %309, double %307, double %122) #0
  %318 = call spir_func double @_Z15__spirv_ocl_madddd(double %309, double %308, double %126) #0
  %319 = fneg double %177
  %320 = call spir_func double @_Z15__spirv_ocl_madddd(double %319, double %300, double %181) #0
  store double %320, ptr addrspace(1) %179, align 8
  %321 = call spir_func double @_Z15__spirv_ocl_madddd(double %319, double %301, double %185) #0
  %322 = call spir_func double @_Z15__spirv_ocl_madddd(double %319, double %302, double %189) #0
  %323 = call spir_func double @_Z15__spirv_ocl_madddd(double %319, double %303, double %193) #0
  %324 = call spir_func double @_Z15__spirv_ocl_madddd(double %319, double %304, double %197) #0
  %325 = call spir_func double @_Z15__spirv_ocl_madddd(double %319, double %305, double %201) #0
  %326 = call spir_func double @_Z15__spirv_ocl_madddd(double %319, double %306, double %205) #0
  %327 = call spir_func double @_Z15__spirv_ocl_madddd(double %319, double %307, double %209) #0
  %328 = call spir_func double @_Z15__spirv_ocl_madddd(double %319, double %308, double %212) #0
  %329 = fneg double %220
  %330 = call spir_func double @_Z15__spirv_ocl_madddd(double %329, double %300, double %224) #0
  store double %330, ptr addrspace(1) %222, align 8
  %331 = call spir_func double @_Z15__spirv_ocl_madddd(double %329, double %301, double %228) #0
  %332 = call spir_func double @_Z15__spirv_ocl_madddd(double %329, double %302, double %232) #0
  %333 = call spir_func double @_Z15__spirv_ocl_madddd(double %329, double %303, double %236) #0
  %334 = call spir_func double @_Z15__spirv_ocl_madddd(double %329, double %304, double %240) #0
  %335 = call spir_func double @_Z15__spirv_ocl_madddd(double %329, double %305, double %244) #0
  %336 = call spir_func double @_Z15__spirv_ocl_madddd(double %329, double %306, double %248) #0
  %337 = call spir_func double @_Z15__spirv_ocl_madddd(double %329, double %307, double %252) #0
  %338 = call spir_func double @_Z15__spirv_ocl_madddd(double %329, double %308, double %255) #0
  %339 = fneg double %263
  %340 = call spir_func double @_Z15__spirv_ocl_madddd(double %339, double %300, double %267) #0
  store double %340, ptr addrspace(1) %265, align 8
  %341 = call spir_func double @_Z15__spirv_ocl_madddd(double %339, double %301, double %271) #0
  %342 = call spir_func double @_Z15__spirv_ocl_madddd(double %339, double %302, double %275) #0
  %343 = call spir_func double @_Z15__spirv_ocl_madddd(double %339, double %303, double %279) #0
  %344 = call spir_func double @_Z15__spirv_ocl_madddd(double %339, double %304, double %283) #0
  %345 = call spir_func double @_Z15__spirv_ocl_madddd(double %339, double %305, double %287) #0
  %346 = call spir_func double @_Z15__spirv_ocl_madddd(double %339, double %306, double %291) #0
  %347 = call spir_func double @_Z15__spirv_ocl_madddd(double %339, double %307, double %295) #0
  %348 = call spir_func double @_Z15__spirv_ocl_madddd(double %339, double %308, double %298) #0
  %349 = fdiv double 1.000000e+00, %320
  %350 = fmul double %321, %349
  store double %350, ptr addrspace(1) %183, align 8
  %351 = fmul double %322, %349
  %352 = fmul double %323, %349
  %353 = fmul double %324, %349
  %354 = fmul double %325, %349
  %355 = fmul double %326, %349
  %356 = fmul double %327, %349
  %357 = fmul double %328, %349
  %358 = fneg double %310
  %359 = call spir_func double @_Z15__spirv_ocl_madddd(double %358, double %350, double %311) #0
  store double %359, ptr addrspace(1) %96, align 8
  %360 = call spir_func double @_Z15__spirv_ocl_madddd(double %358, double %351, double %312) #0
  %361 = call spir_func double @_Z15__spirv_ocl_madddd(double %358, double %352, double %313) #0
  %362 = call spir_func double @_Z15__spirv_ocl_madddd(double %358, double %353, double %314) #0
  %363 = call spir_func double @_Z15__spirv_ocl_madddd(double %358, double %354, double %315) #0
  %364 = call spir_func double @_Z15__spirv_ocl_madddd(double %358, double %355, double %316) #0
  %365 = call spir_func double @_Z15__spirv_ocl_madddd(double %358, double %356, double %317) #0
  %366 = call spir_func double @_Z15__spirv_ocl_madddd(double %358, double %357, double %318) #0
  %367 = fneg double %300
  %368 = call spir_func double @_Z15__spirv_ocl_madddd(double %367, double %350, double %301) #0
  store double %368, ptr addrspace(1) %140, align 8
  %369 = call spir_func double @_Z15__spirv_ocl_madddd(double %367, double %351, double %302) #0
  %370 = call spir_func double @_Z15__spirv_ocl_madddd(double %367, double %352, double %303) #0
  %371 = call spir_func double @_Z15__spirv_ocl_madddd(double %367, double %353, double %304) #0
  %372 = call spir_func double @_Z15__spirv_ocl_madddd(double %367, double %354, double %305) #0
  %373 = call spir_func double @_Z15__spirv_ocl_madddd(double %367, double %355, double %306) #0
  %374 = call spir_func double @_Z15__spirv_ocl_madddd(double %367, double %356, double %307) #0
  %375 = call spir_func double @_Z15__spirv_ocl_madddd(double %367, double %357, double %308) #0
  %376 = fneg double %330
  %377 = call spir_func double @_Z15__spirv_ocl_madddd(double %376, double %350, double %331) #0
  store double %377, ptr addrspace(1) %226, align 8
  %378 = call spir_func double @_Z15__spirv_ocl_madddd(double %376, double %351, double %332) #0
  %379 = call spir_func double @_Z15__spirv_ocl_madddd(double %376, double %352, double %333) #0
  %380 = call spir_func double @_Z15__spirv_ocl_madddd(double %376, double %353, double %334) #0
  %381 = call spir_func double @_Z15__spirv_ocl_madddd(double %376, double %354, double %335) #0
  %382 = call spir_func double @_Z15__spirv_ocl_madddd(double %376, double %355, double %336) #0
  %383 = call spir_func double @_Z15__spirv_ocl_madddd(double %376, double %356, double %337) #0
  %384 = call spir_func double @_Z15__spirv_ocl_madddd(double %376, double %357, double %338) #0
  %385 = fneg double %340
  %386 = call spir_func double @_Z15__spirv_ocl_madddd(double %385, double %350, double %341) #0
  store double %386, ptr addrspace(1) %269, align 8
  %387 = call spir_func double @_Z15__spirv_ocl_madddd(double %385, double %351, double %342) #0
  %388 = call spir_func double @_Z15__spirv_ocl_madddd(double %385, double %352, double %343) #0
  %389 = call spir_func double @_Z15__spirv_ocl_madddd(double %385, double %353, double %344) #0
  %390 = call spir_func double @_Z15__spirv_ocl_madddd(double %385, double %354, double %345) #0
  %391 = call spir_func double @_Z15__spirv_ocl_madddd(double %385, double %355, double %346) #0
  %392 = call spir_func double @_Z15__spirv_ocl_madddd(double %385, double %356, double %347) #0
  %393 = call spir_func double @_Z15__spirv_ocl_madddd(double %385, double %357, double %348) #0
  %394 = fdiv double 1.000000e+00, %377
  %395 = fmul double %378, %394
  store double %395, ptr addrspace(1) %230, align 8
  %396 = fmul double %379, %394
  %397 = fmul double %380, %394
  %398 = fmul double %381, %394
  %399 = fmul double %382, %394
  %400 = fmul double %383, %394
  %401 = fmul double %384, %394
  %402 = fneg double %359
  %403 = call spir_func double @_Z15__spirv_ocl_madddd(double %402, double %395, double %360) #0
  store double %403, ptr addrspace(1) %100, align 8
  %404 = call spir_func double @_Z15__spirv_ocl_madddd(double %402, double %396, double %361) #0
  %405 = call spir_func double @_Z15__spirv_ocl_madddd(double %402, double %397, double %362) #0
  %406 = call spir_func double @_Z15__spirv_ocl_madddd(double %402, double %398, double %363) #0
  %407 = call spir_func double @_Z15__spirv_ocl_madddd(double %402, double %399, double %364) #0
  %408 = call spir_func double @_Z15__spirv_ocl_madddd(double %402, double %400, double %365) #0
  %409 = call spir_func double @_Z15__spirv_ocl_madddd(double %402, double %401, double %366) #0
  %410 = fneg double %368
  %411 = call spir_func double @_Z15__spirv_ocl_madddd(double %410, double %395, double %369) #0
  store double %411, ptr addrspace(1) %144, align 8
  %412 = call spir_func double @_Z15__spirv_ocl_madddd(double %410, double %396, double %370) #0
  %413 = call spir_func double @_Z15__spirv_ocl_madddd(double %410, double %397, double %371) #0
  %414 = call spir_func double @_Z15__spirv_ocl_madddd(double %410, double %398, double %372) #0
  %415 = call spir_func double @_Z15__spirv_ocl_madddd(double %410, double %399, double %373) #0
  %416 = call spir_func double @_Z15__spirv_ocl_madddd(double %410, double %400, double %374) #0
  %417 = call spir_func double @_Z15__spirv_ocl_madddd(double %410, double %401, double %375) #0
  %418 = fneg double %350
  %419 = call spir_func double @_Z15__spirv_ocl_madddd(double %418, double %395, double %351) #0
  store double %419, ptr addrspace(1) %187, align 8
  %420 = call spir_func double @_Z15__spirv_ocl_madddd(double %418, double %396, double %352) #0
  %421 = call spir_func double @_Z15__spirv_ocl_madddd(double %418, double %397, double %353) #0
  %422 = call spir_func double @_Z15__spirv_ocl_madddd(double %418, double %398, double %354) #0
  %423 = call spir_func double @_Z15__spirv_ocl_madddd(double %418, double %399, double %355) #0
  %424 = call spir_func double @_Z15__spirv_ocl_madddd(double %418, double %400, double %356) #0
  %425 = call spir_func double @_Z15__spirv_ocl_madddd(double %418, double %401, double %357) #0
  %426 = fneg double %386
  %427 = call spir_func double @_Z15__spirv_ocl_madddd(double %426, double %395, double %387) #0
  store double %427, ptr addrspace(1) %273, align 8
  %428 = call spir_func double @_Z15__spirv_ocl_madddd(double %426, double %396, double %388) #0
  %429 = call spir_func double @_Z15__spirv_ocl_madddd(double %426, double %397, double %389) #0
  %430 = call spir_func double @_Z15__spirv_ocl_madddd(double %426, double %398, double %390) #0
  %431 = call spir_func double @_Z15__spirv_ocl_madddd(double %426, double %399, double %391) #0
  %432 = call spir_func double @_Z15__spirv_ocl_madddd(double %426, double %400, double %392) #0
  %433 = call spir_func double @_Z15__spirv_ocl_madddd(double %426, double %401, double %393) #0
  %434 = fdiv double 1.000000e+00, %427
  %435 = fmul double %428, %434
  store double %435, ptr addrspace(1) %277, align 8
  %436 = fmul double %429, %434
  store double %436, ptr addrspace(1) %281, align 8
  %437 = fmul double %430, %434
  store double %437, ptr addrspace(1) %285, align 8
  %438 = fmul double %431, %434
  store double %438, ptr addrspace(1) %289, align 8
  %439 = fmul double %432, %434
  store double %439, ptr addrspace(1) %293, align 8
  %440 = fmul double %433, %434
  store double %440, ptr addrspace(1) %296, align 8
  %441 = fneg double %403
  %442 = call spir_func double @_Z15__spirv_ocl_madddd(double %441, double %435, double %404) #0
  store double %442, ptr addrspace(1) %104, align 8
  %443 = call spir_func double @_Z15__spirv_ocl_madddd(double %441, double %436, double %405) #0
  store double %443, ptr addrspace(1) %108, align 8
  %444 = call spir_func double @_Z15__spirv_ocl_madddd(double %441, double %437, double %406) #0
  store double %444, ptr addrspace(1) %112, align 8
  %445 = call spir_func double @_Z15__spirv_ocl_madddd(double %441, double %438, double %407) #0
  store double %445, ptr addrspace(1) %116, align 8
  %446 = call spir_func double @_Z15__spirv_ocl_madddd(double %441, double %439, double %408) #0
  store double %446, ptr addrspace(1) %120, align 8
  %447 = call spir_func double @_Z15__spirv_ocl_madddd(double %441, double %440, double %409) #0
  %448 = bitcast ptr addrspace(1) %123 to ptr addrspace(1)
  store double %447, ptr addrspace(1) %448, align 8
  %449 = fneg double %411
  %450 = call spir_func double @_Z15__spirv_ocl_madddd(double %449, double %435, double %412) #0
  store double %450, ptr addrspace(1) %148, align 8
  %451 = call spir_func double @_Z15__spirv_ocl_madddd(double %449, double %436, double %413) #0
  store double %451, ptr addrspace(1) %152, align 8
  %452 = call spir_func double @_Z15__spirv_ocl_madddd(double %449, double %437, double %414) #0
  store double %452, ptr addrspace(1) %156, align 8
  %453 = call spir_func double @_Z15__spirv_ocl_madddd(double %449, double %438, double %415) #0
  store double %453, ptr addrspace(1) %160, align 8
  %454 = call spir_func double @_Z15__spirv_ocl_madddd(double %449, double %439, double %416) #0
  store double %454, ptr addrspace(1) %164, align 8
  %455 = call spir_func double @_Z15__spirv_ocl_madddd(double %449, double %440, double %417) #0
  store double %455, ptr addrspace(1) %167, align 8
  %456 = fneg double %419
  %457 = call spir_func double @_Z15__spirv_ocl_madddd(double %456, double %435, double %420) #0
  store double %457, ptr addrspace(1) %191, align 8
  %458 = call spir_func double @_Z15__spirv_ocl_madddd(double %456, double %436, double %421) #0
  store double %458, ptr addrspace(1) %195, align 8
  %459 = call spir_func double @_Z15__spirv_ocl_madddd(double %456, double %437, double %422) #0
  store double %459, ptr addrspace(1) %199, align 8
  %460 = call spir_func double @_Z15__spirv_ocl_madddd(double %456, double %438, double %423) #0
  store double %460, ptr addrspace(1) %203, align 8
  %461 = call spir_func double @_Z15__spirv_ocl_madddd(double %456, double %439, double %424) #0
  store double %461, ptr addrspace(1) %207, align 8
  %462 = call spir_func double @_Z15__spirv_ocl_madddd(double %456, double %440, double %425) #0
  store double %462, ptr addrspace(1) %210, align 8
  %463 = fneg double %395
  %464 = call spir_func double @_Z15__spirv_ocl_madddd(double %463, double %435, double %396) #0
  store double %464, ptr addrspace(1) %234, align 8
  %465 = call spir_func double @_Z15__spirv_ocl_madddd(double %463, double %436, double %397) #0
  store double %465, ptr addrspace(1) %238, align 8
  %466 = call spir_func double @_Z15__spirv_ocl_madddd(double %463, double %437, double %398) #0
  store double %466, ptr addrspace(1) %242, align 8
  %467 = call spir_func double @_Z15__spirv_ocl_madddd(double %463, double %438, double %399) #0
  store double %467, ptr addrspace(1) %246, align 8
  %468 = call spir_func double @_Z15__spirv_ocl_madddd(double %463, double %439, double %400) #0
  store double %468, ptr addrspace(1) %250, align 8
  %469 = call spir_func double @_Z15__spirv_ocl_madddd(double %463, double %440, double %401) #0
  store double %469, ptr addrspace(1) %253, align 8
  br label %470

470:                                              ; preds = %24, %20, %16, %8
  ret void
}

attributes #0 = { nounwind }
attributes #1 = { nounwind memory(none) }
attributes #2 = { noinline nounwind }

!spirv.MemoryModel = !{!0}
!spirv.Source = !{!1}
!opencl.spir.version = !{!2}
!opencl.used.extensions = !{!3}
!opencl.used.optional.core.features = !{!4}
!spirv.Generator = !{!5}
!opencl.compiler.options = !{!6}
!igc.spirv.extensions = !{!7}
!igc.functions = !{}
!IGCMetadata = !{!8}

!0 = !{i32 2, i32 2}
!1 = !{i32 4, i32 200000}
!2 = !{i32 2, i32 0}
!3 = !{}
!4 = !{!"cl_doubles"}
!5 = !{i16 6, i16 14}
!6 = !{!"-cl-std=CL2.0", !"-cl-take-global-address"}
!7 = !{!"SPV_EXT_shader_atomic_float_min_max", !"SPV_INTEL_fp_fast_math_mode", !"SPV_INTEL_memory_access_aliasing", !"SPV_INTEL_optnone"}
!8 = !{!"ModuleMD", !9, !10, !126, !127, !158, !175, !196, !206, !208, !209, !225, !226, !227, !228, !229, !233, !234, !241, !242, !243, !244, !245, !246, !247, !248, !249, !251, !255, !256, !257, !258, !259, !260, !261, !262, !263, !264, !265, !266, !267, !268, !269, !270, !271, !272, !273, !275, !277, !280, !281, !282, !284, !285, !286, !291, !292, !293, !294}
!9 = !{!"isPrecise", i1 false}
!10 = !{!"compOpt", !11, !12, !13, !14, !15, !16, !17, !18, !19, !20, !21, !22, !23, !24, !25, !26, !27, !28, !29, !30, !31, !32, !33, !34, !35, !36, !37, !38, !39, !40, !41, !42, !43, !44, !45, !46, !47, !48, !49, !50, !51, !52, !53, !54, !55, !56, !57, !58, !59, !60, !61, !62, !63, !64, !65, !66, !67, !68, !69, !70, !71, !72, !73, !74, !75, !76, !77, !78, !79, !80, !81, !82, !83, !84, !85, !86, !87, !88, !89, !90, !91, !92, !93, !94, !95, !96, !97, !98, !99, !100, !101, !102, !103, !104, !105, !106, !107, !108, !109, !110, !111, !112, !113, !114, !115, !116, !117, !118, !119, !120, !121, !122, !123, !124, !125}
!11 = !{!"DenormsAreZero", i1 false}
!12 = !{!"BFTFDenormsAreZero", i1 false}
!13 = !{!"CorrectlyRoundedDivSqrt", i1 false}
!14 = !{!"OptDisable", i1 false}
!15 = !{!"MadEnable", i1 false}
!16 = !{!"NoSignedZeros", i1 false}
!17 = !{!"NoNaNs", i1 false}
!18 = !{!"FloatDenormMode16", !"FLOAT_DENORM_RETAIN"}
!19 = !{!"FloatDenormMode32", !"FLOAT_DENORM_RETAIN"}
!20 = !{!"FloatDenormMode64", !"FLOAT_DENORM_RETAIN"}
!21 = !{!"FloatDenormModeBFTF", !"FLOAT_DENORM_FLUSH_TO_ZERO"}
!22 = !{!"FloatRoundingMode", i32 0}
!23 = !{!"FloatCvtIntRoundingMode", i32 3}
!24 = !{!"LoadCacheDefault", i32 -1}
!25 = !{!"StoreCacheDefault", i32 -1}
!26 = !{!"VISAPreSchedRPThreshold", i32 0}
!27 = !{!"VISAPreSchedCtrl", i32 0}
!28 = !{!"SetLoopUnrollThreshold", i32 0}
!29 = !{!"UnsafeMathOptimizations", i1 false}
!30 = !{!"disableCustomUnsafeOpts", i1 false}
!31 = !{!"disableReducePow", i1 false}
!32 = !{!"disableSqrtOpt", i1 false}
!33 = !{!"FiniteMathOnly", i1 false}
!34 = !{!"FastRelaxedMath", i1 false}
!35 = !{!"DashGSpecified", i1 false}
!36 = !{!"FastCompilation", i1 false}
!37 = !{!"UseScratchSpacePrivateMemory", i1 true}
!38 = !{!"RelaxedBuiltins", i1 false}
!39 = !{!"SubgroupIndependentForwardProgressRequired", i1 true}
!40 = !{!"GreaterThan2GBBufferRequired", i1 true}
!41 = !{!"GreaterThan4GBBufferRequired", i1 true}
!42 = !{!"DisableA64WA", i1 false}
!43 = !{!"ForceEnableA64WA", i1 false}
!44 = !{!"PushConstantsEnable", i1 true}
!45 = !{!"HasPositivePointerOffset", i1 false}
!46 = !{!"HasBufferOffsetArg", i1 false}
!47 = !{!"BufferOffsetArgOptional", i1 true}
!48 = !{!"replaceGlobalOffsetsByZero", i1 false}
!49 = !{!"forcePixelShaderSIMDMode", i32 0}
!50 = !{!"forceTotalGRFNum", i32 0}
!51 = !{!"ForceGeomFFShaderSIMDMode", i32 0}
!52 = !{!"pixelShaderDoNotAbortOnSpill", i1 false}
!53 = !{!"UniformWGS", i1 false}
!54 = !{!"disableVertexComponentPacking", i1 false}
!55 = !{!"disablePartialVertexComponentPacking", i1 false}
!56 = !{!"PreferBindlessImages", i1 false}
!57 = !{!"UseBindlessMode", i1 false}
!58 = !{!"UseLegacyBindlessMode", i1 true}
!59 = !{!"disableMathRefactoring", i1 false}
!60 = !{!"atomicBranch", i1 false}
!61 = !{!"spillCompression", i1 false}
!62 = !{!"AllowLICM", i1 true}
!63 = !{!"DisableEarlyOut", i1 false}
!64 = !{!"ForceInt32DivRemEmu", i1 false}
!65 = !{!"ForceInt32DivRemEmuSP", i1 false}
!66 = !{!"DisableIntDivRemIncrementReduction", i1 false}
!67 = !{!"DisableFastestSingleCSSIMD", i1 false}
!68 = !{!"DisableFastestLinearScan", i1 false}
!69 = !{!"UseStatelessforPrivateMemory", i1 false}
!70 = !{!"EnableTakeGlobalAddress", i1 false}
!71 = !{!"IsLibraryCompilation", i1 false}
!72 = !{!"LibraryCompileSIMDSize", i32 0}
!73 = !{!"FastVISACompile", i1 false}
!74 = !{!"MatchSinCosPi", i1 false}
!75 = !{!"ExcludeIRFromZEBinary", i1 false}
!76 = !{!"EmitZeBinVISASections", i1 false}
!77 = !{!"FP64GenEmulationEnabled", i1 false}
!78 = !{!"FP64GenConvEmulationEnabled", i1 false}
!79 = !{!"allowDisableRematforCS", i1 false}
!80 = !{!"DisableIncSpillCostAllAddrTaken", i1 false}
!81 = !{!"DisableCPSOmaskWA", i1 false}
!82 = !{!"DisableFastestGopt", i1 false}
!83 = !{!"WaForceHalfPromotionComputeShader", i1 false}
!84 = !{!"WaForceHalfPromotionPixelVertexShader", i1 false}
!85 = !{!"DisableConstantCoalescing", i1 false}
!86 = !{!"DisableBitcastedLoadNarrowing", i1 false}
!87 = !{!"EnableUndefAlphaOutputAsRed", i1 true}
!88 = !{!"WaEnableALTModeVisaWA", i1 false}
!89 = !{!"WaConvergentGradientsOnGenISA", i1 false}
!90 = !{!"WaDisableDualSIMD8", i1 false}
!91 = !{!"EnableLdStCombineforLoad", i1 false}
!92 = !{!"EnableLdStCombinewithDummyLoad", i1 false}
!93 = !{!"WaZeroInactiveLanesForWaveShuffle", i1 false}
!94 = !{!"ForceUniformBuffer", i1 false}
!95 = !{!"ForceUniformSurfaceSampler", i1 false}
!96 = !{!"EnableIndependentSharedMemoryFenceFunctionality", i1 false}
!97 = !{!"NewSpillCostFunction", i1 false}
!98 = !{!"EnableVRT", i1 true}
!99 = !{!"ForceLargeGRFNum4RQ", i1 false}
!100 = !{!"DisableEUFusion", i1 false}
!101 = !{!"DisableFDivToFMulInvOpt", i1 false}
!102 = !{!"initializePhiSampleSourceWA", i1 false}
!103 = !{!"WaDisableSubspanUseNoMaskForCB", i1 false}
!104 = !{!"DisableLoosenSimd32Occu", i1 false}
!105 = !{!"FastestS1Options", i32 0}
!106 = !{!"DisableFastestForWaveIntrinsicsCS", i1 false}
!107 = !{!"ForceLinearWalkOnLinearUAV", i1 false}
!108 = !{!"LscSamplerRouting", i32 0}
!109 = !{!"UseBarrierControlFlowOptimization", i1 false}
!110 = !{!"EnableDynamicRQManagement", i1 false}
!111 = !{!"WaDisablePayloadCoalescing", i1 false}
!112 = !{!"Quad8InputThreshold", i32 0}
!113 = !{!"UseResourceLoopUnrollNested", i1 false}
!114 = !{!"DisableLoopUnroll", i1 false}
!115 = !{!"ForcePushConstantMode", i32 0}
!116 = !{!"UseInstructionHoistingOptimization", i1 false}
!117 = !{!"DisableResourceLoopDestLifeTimeStart", i1 false}
!118 = !{!"ForceVRTGRFCeiling", i32 0}
!119 = !{!"EnableSamplerBackingByLSC", i32 0}
!120 = !{!"UseLinearScanRA", i1 false}
!121 = !{!"DisableConvertingAtomicIAddToIncDec", i1 false}
!122 = !{!"ZeroInitRegistersBeforeExecution", i1 false}
!123 = !{!"VISASpillAllowed", i32 0}
!124 = !{!"ConstantCoalescingMaxBBDepthDelta", i32 0}
!125 = !{!"ConstantCoalescingDepthCheckMinBytes", i32 0}
!126 = !{!"FuncMD"}
!127 = !{!"pushInfo", !128, !129, !130, !134, !135, !136, !137, !138, !139, !140, !141, !154, !155, !156, !157}
!128 = !{!"pushableAddresses"}
!129 = !{!"bindlessPushInfo"}
!130 = !{!"dynamicBufferInfo", !131, !132, !133}
!131 = !{!"firstIndex", i32 0}
!132 = !{!"numOffsets", i32 0}
!133 = !{!"forceDisabled", i1 false}
!134 = !{!"MaxNumberOfPushedBuffers", i32 0}
!135 = !{!"inlineConstantBufferSlot", i32 -1}
!136 = !{!"inlineConstantBufferOffset", i32 -1}
!137 = !{!"inlineConstantBufferGRFOffset", i32 -1}
!138 = !{!"constants"}
!139 = !{!"inputs"}
!140 = !{!"constantReg"}
!141 = !{!"simplePushInfoArr", !142, !151, !152, !153}
!142 = !{!"simplePushInfoArrVec[0]", !143, !144, !145, !146, !147, !148, !149, !150}
!143 = !{!"cbIdx", i32 0}
!144 = !{!"pushableAddressGrfOffset", i32 -1}
!145 = !{!"pushableOffsetGrfOffset", i32 -1}
!146 = !{!"offset", i32 0}
!147 = !{!"size", i32 0}
!148 = !{!"isStateless", i1 false}
!149 = !{!"isBindless", i1 false}
!150 = !{!"simplePushLoads"}
!151 = !{!"simplePushInfoArrVec[1]", !143, !144, !145, !146, !147, !148, !149, !150}
!152 = !{!"simplePushInfoArrVec[2]", !143, !144, !145, !146, !147, !148, !149, !150}
!153 = !{!"simplePushInfoArrVec[3]", !143, !144, !145, !146, !147, !148, !149, !150}
!154 = !{!"simplePushBufferUsed", i32 0}
!155 = !{!"pushAnalysisWIInfos"}
!156 = !{!"inlineRTGlobalPtrOffset", i32 0}
!157 = !{!"rtSyncSurfPtrOffset", i32 0}
!158 = !{!"psInfo", !159, !160, !161, !162, !163, !164, !165, !166, !167, !168, !169, !170, !171, !172, !173, !174}
!159 = !{!"BlendStateDisabledMask", i8 0}
!160 = !{!"SkipSrc0Alpha", i1 false}
!161 = !{!"DualSourceBlendingDisabled", i1 false}
!162 = !{!"ForceEnableSimd32", i1 false}
!163 = !{!"DisableSimd32WithDiscard", i1 false}
!164 = !{!"outputDepth", i1 false}
!165 = !{!"outputStencil", i1 false}
!166 = !{!"outputMask", i1 false}
!167 = !{!"blendToFillEnabled", i1 false}
!168 = !{!"forceEarlyZ", i1 false}
!169 = !{!"hasVersionedLoop", i1 false}
!170 = !{!"forceSingleSourceRTWAfterDualSourceRTW", i1 false}
!171 = !{!"blendOptimizationMode"}
!172 = !{!"colorOutputMask"}
!173 = !{!"isBlendEnabled"}
!174 = !{!"WaDisableVRS", i1 false}
!175 = !{!"csInfo", !176, !177, !178, !179, !50, !26, !27, !180, !28, !181, !182, !183, !184, !185, !186, !187, !188, !189, !190, !191, !61, !192, !193, !194, !195}
!176 = !{!"maxWorkGroupSize", i32 0}
!177 = !{!"waveSize", i32 0}
!178 = !{!"ComputeShaderSecondCompile"}
!179 = !{!"forcedSIMDSize", i8 0}
!180 = !{!"VISAPreSchedScheduleExtraGRF", i32 0}
!181 = !{!"forceSpillCompression", i1 false}
!182 = !{!"allowLowerSimd", i1 false}
!183 = !{!"disableSimd32Slicing", i1 false}
!184 = !{!"disableSplitOnSpill", i1 false}
!185 = !{!"enableNewSpillCostFunction", i1 false}
!186 = !{!"forceVISAPreSched", i1 false}
!187 = !{!"disableLocalIdOrderOptimizations", i1 false}
!188 = !{!"disableDispatchAlongY", i1 false}
!189 = !{!"neededThreadIdLayout", ptr null}
!190 = !{!"forceTileYWalk", i1 false}
!191 = !{!"atomicBranch", i32 0}
!192 = !{!"disableEarlyOut", i1 false}
!193 = !{!"walkOrderEnabled", i1 false}
!194 = !{!"walkOrderOverride", i32 0}
!195 = !{!"ResForHfPacking"}
!196 = !{!"msInfo", !197, !198, !199, !200, !201, !202, !203, !204, !205}
!197 = !{!"PrimitiveTopology", i32 3}
!198 = !{!"MaxNumOfPrimitives", i32 0}
!199 = !{!"MaxNumOfVertices", i32 0}
!200 = !{!"MaxNumOfPerPrimitiveOutputs", i32 0}
!201 = !{!"MaxNumOfPerVertexOutputs", i32 0}
!202 = !{!"WorkGroupSize", i32 0}
!203 = !{!"WorkGroupMemorySizeInBytes", i32 0}
!204 = !{!"IndexFormat", i32 6}
!205 = !{!"SubgroupSize", i32 0}
!206 = !{!"taskInfo", !207, !202, !203, !205}
!207 = !{!"MaxNumOfOutputs", i32 0}
!208 = !{!"NBarrierCnt", i32 0}
!209 = !{!"rtInfo", !210, !211, !212, !213, !214, !215, !216, !217, !218, !219, !220, !221, !222, !223, !224}
!210 = !{!"RayQueryAllocSizeInBytes", i32 0}
!211 = !{!"NumContinuations", i32 0}
!212 = !{!"RTAsyncStackAddrspace", i32 -1}
!213 = !{!"RTAsyncStackSurfaceStateOffset", ptr null}
!214 = !{!"SWHotZoneAddrspace", i32 -1}
!215 = !{!"SWHotZoneSurfaceStateOffset", ptr null}
!216 = !{!"SWStackAddrspace", i32 -1}
!217 = !{!"SWStackSurfaceStateOffset", ptr null}
!218 = !{!"RTSyncStackAddrspace", i32 -1}
!219 = !{!"RTSyncStackSurfaceStateOffset", ptr null}
!220 = !{!"doSyncDispatchRays", i1 false}
!221 = !{!"MemStyle", !"Xe"}
!222 = !{!"GlobalDataStyle", !"Xe"}
!223 = !{!"uberTileDimensions", ptr null}
!224 = !{!"numSyncRTStacks", i32 0}
!225 = !{!"hasSliceLayoutDependency", i1 false}
!226 = !{!"CurUniqueIndirectIdx", i32 0}
!227 = !{!"inlineDynTextures"}
!228 = !{!"inlineResInfoData"}
!229 = !{!"immConstant", !230, !231, !232}
!230 = !{!"data"}
!231 = !{!"sizes"}
!232 = !{!"zeroIdxs"}
!233 = !{!"stringConstants"}
!234 = !{!"inlineBuffers", !235, !239, !240}
!235 = !{!"inlineBuffersVec[0]", !236, !237, !238}
!236 = !{!"alignment", i32 0}
!237 = !{!"allocSize", i64 0}
!238 = !{!"Buffer"}
!239 = !{!"inlineBuffersVec[1]", !236, !237, !238}
!240 = !{!"inlineBuffersVec[2]", !236, !237, !238}
!241 = !{!"GlobalBufferAddressRelocInfo"}
!242 = !{!"ConstantBufferAddressRelocInfo"}
!243 = !{!"forceLscCacheList"}
!244 = !{!"SrvMap"}
!245 = !{!"RasterizerOrderedByteAddressBuffer"}
!246 = !{!"RasterizerOrderedViews"}
!247 = !{!"MinNOSPushConstantSize", i32 0}
!248 = !{!"inlineProgramScopeOffsets"}
!249 = !{!"shaderData", !250}
!250 = !{!"numReplicas", i32 0}
!251 = !{!"URBInfo", !252, !253, !254}
!252 = !{!"has64BVertexHeaderInput", i1 false}
!253 = !{!"has64BVertexHeaderOutput", i1 false}
!254 = !{!"hasVertexHeader", i1 true}
!255 = !{!"UseBindlessImage", i1 false}
!256 = !{!"HasBindlessImageRead", i1 false}
!257 = !{!"UseBindlessImageWithSamplerTracking", i1 false}
!258 = !{!"enableRangeReduce", i1 false}
!259 = !{!"allowMatchMadOptimizationforPosition", i1 false}
!260 = !{!"disableMatchMadOptimizationForCS", i1 false}
!261 = !{!"disableMemOptforNegativeOffsetLoads", i1 false}
!262 = !{!"enableThreeWayLoadSpiltOpt", i1 false}
!263 = !{!"statefulResourcesNotAliased", i1 false}
!264 = !{!"disableMixMode", i1 false}
!265 = !{!"genericAccessesResolved", i1 false}
!266 = !{!"disableSeparateSpillPvtScratchSpace", i1 false}
!267 = !{!"enableSeparateSpillPvtScratchSpace", i1 false}
!268 = !{!"disableSeparateScratchWA", i1 false}
!269 = !{!"enableRemoveUnusedTGMFence", i1 false}
!270 = !{!"privateMemoryPerWI", i32 0}
!271 = !{!"PrivateMemoryPerFG"}
!272 = !{!"m_OptsToDisable"}
!273 = !{!"capabilities", !274}
!274 = !{!"globalVariableDecorationsINTEL", i1 false}
!275 = !{!"extensions", !276}
!276 = !{!"spvINTELBindlessImages", i1 false}
!277 = !{!"m_ShaderResourceViewMcsMask", !278, !279}
!278 = !{!"m_ShaderResourceViewMcsMaskVec[0]", i64 0}
!279 = !{!"m_ShaderResourceViewMcsMaskVec[1]", i64 0}
!280 = !{!"computedDepthMode", i32 0}
!281 = !{!"isHDCFastClearShader", i1 false}
!282 = !{!"argRegisterReservations", !283}
!283 = !{!"argRegisterReservationsVec[0]", i32 0}
!284 = !{!"SIMD16_SpillThreshold", i8 0}
!285 = !{!"SIMD32_SpillThreshold", i8 0}
!286 = !{!"m_CacheControlOption", !287, !288, !289, !290}
!287 = !{!"LscLoadCacheControlOverride", i8 0}
!288 = !{!"LscStoreCacheControlOverride", i8 0}
!289 = !{!"TgmLoadCacheControlOverride", i8 0}
!290 = !{!"TgmStoreCacheControlOverride", i8 0}
!291 = !{!"ModuleUsesBindless", i1 false}
!292 = !{!"predicationMap"}
!293 = !{!"lifeTimeStartMap"}
!294 = !{!"HitGroups"}
!295 = !{i32 1, i32 1, i32 0, i32 0, i32 0, i32 0, i32 0, i32 0}
!296 = !{!"none", !"none", !"none", !"none", !"none", !"none", !"none", !"none"}
!297 = !{!"array*", !"array*", !"long", !"long", !"long", !"long", !"long", !"long"}
!298 = !{!"", !"", !"", !"", !"", !"", !"", !""}
!299 = !{!3, !3, !3, !3, !3, !3, !3, !3}
