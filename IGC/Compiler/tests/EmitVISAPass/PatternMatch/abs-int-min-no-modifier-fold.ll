;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
; REQUIRES: regkeys

; RUN: igc_opt --opaque-pointers -platformPtl --igc-legalization -igc-emit-visa -regkey DumpVISAASMToConsole -disable-output < %s | FileCheck %s

define spir_kernel void @test_abs_int_min_poison(i32 %x, i32 addrspace(1)* %out) #0 {
; CHECK-LABEL: .kernel "test_abs_int_min_poison"
; CHECK: cmp.lt ({{[^)]*}}) P1 (abs)x({{[0-9,]+}}){{[^ ]*}} 0x0:d
; CHECK-NEXT: (P1) sel ({{[^)]*}}) s({{[0-9,]+}}){{[^ ]*}} 0x607:d (abs)x({{[0-9,]+}})
entry:
  %a = call i32 @llvm.abs.i32(i32 %x, i1 true)
  %c = icmp slt i32 %a, 0
  %s = select i1 %c, i32 1543, i32 %a
  store i32 %s, i32 addrspace(1)* %out, align 4
  ret void
}

define spir_kernel void @test_abs_int_min_wraps(i32 %x, i32 addrspace(1)* %out) #0 {
; CHECK-LABEL: .kernel "test_abs_int_min_wraps"
; CHECK: cmp.lt ({{[^)]*}}) P1 x({{[0-9,]+}}){{[^ ]*}} 0x0:d
; CHECK-NEXT: (P1) sel ({{[^)]*}}) {{[A-Za-z0-9_]*}}({{[0-9,]+}}){{[^ ]*}} (-)x({{[0-9,]+}}){{[^ ]*}} x({{[0-9,]+}})
; CHECK: cmp.lt ({{[^)]*}}) P2
; CHECK-NOT: (abs)
entry:
  %a = call i32 @llvm.abs.i32(i32 %x, i1 false)
  %c = icmp slt i32 %a, 0
  %s = select i1 %c, i32 1543, i32 %a
  store i32 %s, i32 addrspace(1)* %out, align 4
  ret void
}

define spir_kernel void @test_abs_int_min_add_only(i32 %x, i32 %y, i32 addrspace(1)* %out) #0 {
; CHECK-LABEL: .kernel "test_abs_int_min_add_only"
; CHECK: add ({{[^)]*}}) {{[A-Za-z0-9_]*}}({{[0-9,]+}}){{[^ ]*}} (abs)x({{[0-9,]+}}){{[^ ]*}} y({{[0-9,]+}})
; CHECK-NOT: (abs)
entry:
  %a = call i32 @llvm.abs.i32(i32 %x, i1 false)
  %s = add i32 %a, %y
  store i32 %s, i32 addrspace(1)* %out, align 4
  ret void
}

define spir_kernel void @test_abs_int_min_add_and_cmp(i32 %x, i32 %y, i32 addrspace(1)* %out) #0 {
; CHECK-LABEL: .kernel "test_abs_int_min_add_and_cmp"
; CHECK: cmp.lt ({{[^)]*}}) P1 x({{[0-9,]+}}){{[^ ]*}} 0x0:d
; CHECK-NEXT: (P1) sel ({{[^)]*}}) {{[A-Za-z0-9_]*}}({{[0-9,]+}}){{[^ ]*}} (-)x({{[0-9,]+}}){{[^ ]*}} x({{[0-9,]+}})
; CHECK-NOT: (abs)
entry:
  %a = call i32 @llvm.abs.i32(i32 %x, i1 false)
  %c = icmp slt i32 %a, 0
  %t = add i32 %a, %y
  %s = select i1 %c, i32 1543, i32 %t
  store i32 %s, i32 addrspace(1)* %out, align 4
  ret void
}

define spir_kernel void @test_abs_int_min_add_sat(i32 %x, i32 %y, i32 addrspace(1)* %out) #0 {
; CHECK-LABEL: .kernel "test_abs_int_min_add_sat"
; CHECK: cmp.lt ({{[^)]*}}) P1 x({{[0-9,]+}}){{[^ ]*}} 0x0:d
; CHECK-NEXT: (P1) sel ({{[^)]*}}) {{[A-Za-z0-9_]*}}({{[0-9,]+}}){{[^ ]*}} (-)x({{[0-9,]+}}){{[^ ]*}} x({{[0-9,]+}})
; CHECK-NOT: (abs)
entry:
  %a = call i32 @llvm.abs.i32(i32 %x, i1 false)
  %t = add i32 %a, %y
  %s = call i32 @llvm.genx.GenISA.isat.i32(i32 %t)
  store i32 %s, i32 addrspace(1)* %out, align 4
  ret void
}

define spir_kernel void @test_select_abs_int_min_wraps(i32 %x, i32 addrspace(1)* %out) #0 {
; CHECK-LABEL: .kernel "test_select_abs_int_min_wraps"
; CHECK: cmp.lt ({{[^)]*}}) P1 x({{[0-9,]+}}){{[^ ]*}} 0x0:d
; CHECK-NEXT: (P1) sel ({{[^)]*}}) a({{[0-9,]+}}){{[^ ]*}} (-)x({{[0-9,]+}}){{[^ ]*}} x({{[0-9,]+}})
; CHECK-NOT: (abs)
entry:
  %n = icmp slt i32 %x, 0
  %neg = sub i32 0, %x
  %a = select i1 %n, i32 %neg, i32 %x
  %c = icmp slt i32 %a, 0
  %s = select i1 %c, i32 1543, i32 %a
  store i32 %s, i32 addrspace(1)* %out, align 4
  ret void
}

define spir_kernel void @test_select_abs_int_min_nsw(i32 %x, i32 addrspace(1)* %out) #0 {
; CHECK-LABEL: .kernel "test_select_abs_int_min_nsw"
; CHECK: cmp.lt ({{[^)]*}}) P1 (abs)x({{[0-9,]+}}){{[^ ]*}} 0x0:d
entry:
  %n = icmp slt i32 %x, 0
  %neg = sub nsw i32 0, %x
  %a = select i1 %n, i32 %neg, i32 %x
  %c = icmp slt i32 %a, 0
  %s = select i1 %c, i32 1543, i32 %a
  store i32 %s, i32 addrspace(1)* %out, align 4
  ret void
}

define spir_kernel void @test_abs_int_min_add3_sat(i32 %x, i32 %y, i32 %z, i32 addrspace(1)* %out) #0 {
; CHECK-LABEL: .kernel "test_abs_int_min_add3_sat"
; CHECK: cmp.lt ({{[^)]*}}) P1 x({{[0-9,]+}}){{[^ ]*}} 0x0:d
; CHECK-NEXT: (P1) sel ({{[^)]*}}) {{[A-Za-z0-9_]*}}({{[0-9,]+}}){{[^ ]*}} (-)x({{[0-9,]+}}){{[^ ]*}} x({{[0-9,]+}})
; CHECK-NOT: (abs)
entry:
  %a = call i32 @llvm.abs.i32(i32 %x, i1 false)
  %t = add i32 %a, %y
  %u = add i32 %t, %z
  %s = call i32 @llvm.genx.GenISA.isat.i32(i32 %u)
  store i32 %s, i32 addrspace(1)* %out, align 4
  ret void
}

define spir_kernel void @test_abs_int_min_sub_only(i32 %x, i32 %y, i32 addrspace(1)* %out) #0 {
; CHECK-LABEL: .kernel "test_abs_int_min_sub_only"
; CHECK: add ({{[^)]*}}) {{[A-Za-z0-9_]*}}({{[0-9,]+}}){{[^ ]*}} (abs)x({{[0-9,]+}}){{[^ ]*}} (-)y({{[0-9,]+}})
entry:
  %a = call i32 @llvm.abs.i32(i32 %x, i1 false)
  %s = sub i32 %a, %y
  store i32 %s, i32 addrspace(1)* %out, align 4
  ret void
}

define spir_kernel void @test_abs_int_min_mul_only(i32 %x, i32 %y, i32 addrspace(1)* %out) #0 {
; CHECK-LABEL: .kernel "test_abs_int_min_mul_only"
; CHECK: mul ({{[^)]*}}) {{[A-Za-z0-9_]*}}({{[0-9,]+}}){{[^ ]*}} (abs)x({{[0-9,]+}}){{[^ ]*}} y({{[0-9,]+}})
entry:
  %a = call i32 @llvm.abs.i32(i32 %x, i1 false)
  %s = mul i32 %a, %y
  store i32 %s, i32 addrspace(1)* %out, align 4
  ret void
}

define spir_kernel void @test_abs_int_min_add_usat(i32 %x, i32 %y, i32 addrspace(1)* %out) #0 {
; CHECK-LABEL: .kernel "test_abs_int_min_add_usat"
; CHECK: cmp.lt ({{[^)]*}}) P1 x({{[0-9,]+}}){{[^ ]*}} 0x0:d
; CHECK-NEXT: (P1) sel ({{[^)]*}}) {{[A-Za-z0-9_]*}}({{[0-9,]+}}){{[^ ]*}} (-)x({{[0-9,]+}}){{[^ ]*}} x({{[0-9,]+}})
; CHECK-NOT: (abs)
entry:
  %a = call i32 @llvm.abs.i32(i32 %x, i1 false)
  %t = add i32 %a, %y
  %s = call i32 @llvm.genx.GenISA.usat.i32(i32 %t)
  store i32 %s, i32 addrspace(1)* %out, align 4
  ret void
}

define spir_kernel void @test_select_abs_sgt_nsw(i32 %x, i32 addrspace(1)* %out) #0 {
; CHECK-LABEL: .kernel "test_select_abs_sgt_nsw"
; CHECK: cmp.lt ({{[^)]*}}) P1 (abs)x({{[0-9,]+}}){{[^ ]*}} 0x0:d
; CHECK-NEXT: (P1) sel ({{[^)]*}}) s({{[0-9,]+}}){{[^ ]*}} 0x607:d (abs)x({{[0-9,]+}})
entry:
  %p = icmp sgt i32 %x, 0
  %neg = sub nsw i32 0, %x
  %a = select i1 %p, i32 %x, i32 %neg
  %c = icmp slt i32 %a, 0
  %s = select i1 %c, i32 1543, i32 %a
  store i32 %s, i32 addrspace(1)* %out, align 4
  ret void
}

define spir_kernel void @test_abs_int_min_avg(i32 %x, i32 %y, i32 addrspace(1)* %out) #0 {
; CHECK-LABEL: .kernel "test_abs_int_min_avg"
; CHECK: cmp.lt ({{[^)]*}}) P1 x({{[0-9,]+}}){{[^ ]*}} 0x0:d
; CHECK-NEXT: (P1) sel ({{[^)]*}}) {{[A-Za-z0-9_]*}}({{[0-9,]+}}){{[^ ]*}} (-)x({{[0-9,]+}}){{[^ ]*}} x({{[0-9,]+}})
; CHECK-NOT: (abs)
entry:
  %a = call i32 @llvm.abs.i32(i32 %x, i1 false)
  %t = add nsw i32 %a, %y
  %u = add nsw i32 %t, 1
  %s = ashr i32 %u, 1
  store i32 %s, i32 addrspace(1)* %out, align 4
  ret void
}

declare i32 @llvm.genx.GenISA.usat.i32(i32)

declare i32 @llvm.genx.GenISA.isat.i32(i32)

declare i32 @llvm.abs.i32(i32, i1) #1

attributes #0 = { convergent nounwind }
attributes #1 = { nocallback nofree nosync nounwind readnone speculatable willreturn }

!igc.functions = !{!0, !16, !20, !21, !30, !40, !41, !50, !70, !73, !76, !79, !95}
!IGCMetadata = !{!3}

!0 = !{void (i32, i32 addrspace(1)*)* @test_abs_int_min_poison, !1}
!16 = !{void (i32, i32 addrspace(1)*)* @test_abs_int_min_wraps, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
!3 = !{!"ModuleMD", !4}
!4 = !{!"FuncMD", !5, !6, !17, !18, !22, !23, !24, !25, !31, !32, !33, !34, !35, !36, !51, !52, !71, !72, !74, !75, !77, !78, !80, !81, !96, !97}
!5 = !{!"FuncMDMap[0]", void (i32, i32 addrspace(1)*)* @test_abs_int_min_poison}
!6 = !{!"FuncMDValue[0]", !7}
!17 = !{!"FuncMDMap[1]", void (i32, i32 addrspace(1)*)* @test_abs_int_min_wraps}
!18 = !{!"FuncMDValue[1]", !7}
!20 = !{void (i32, i32, i32 addrspace(1)*)* @test_abs_int_min_add_only, !1}
!21 = !{void (i32, i32, i32 addrspace(1)*)* @test_abs_int_min_add_and_cmp, !1}
!22 = !{!"FuncMDMap[2]", void (i32, i32, i32 addrspace(1)*)* @test_abs_int_min_add_only}
!23 = !{!"FuncMDValue[2]", !26}
!24 = !{!"FuncMDMap[3]", void (i32, i32, i32 addrspace(1)*)* @test_abs_int_min_add_and_cmp}
!25 = !{!"FuncMDValue[3]", !26}
!26 = !{!"resAllocMD", !27}
!27 = !{!"argAllocMDList", !9, !28, !29}
!28 = !{!"argAllocMDListVec[1]", !10, !11, !12}
!29 = !{!"argAllocMDListVec[2]", !14, !11, !15}
!30 = !{void (i32, i32, i32 addrspace(1)*)* @test_abs_int_min_add_sat, !1}
!31 = !{!"FuncMDMap[4]", void (i32, i32, i32 addrspace(1)*)* @test_abs_int_min_add_sat}
!32 = !{!"FuncMDValue[4]", !26}
!40 = !{void (i32, i32 addrspace(1)*)* @test_select_abs_int_min_wraps, !1}
!41 = !{void (i32, i32 addrspace(1)*)* @test_select_abs_int_min_nsw, !1}
!33 = !{!"FuncMDMap[5]", void (i32, i32 addrspace(1)*)* @test_select_abs_int_min_wraps}
!34 = !{!"FuncMDValue[5]", !7}
!35 = !{!"FuncMDMap[6]", void (i32, i32 addrspace(1)*)* @test_select_abs_int_min_nsw}
!36 = !{!"FuncMDValue[6]", !7}
!50 = !{void (i32, i32, i32, i32 addrspace(1)*)* @test_abs_int_min_add3_sat, !1}
!51 = !{!"FuncMDMap[7]", void (i32, i32, i32, i32 addrspace(1)*)* @test_abs_int_min_add3_sat}
!52 = !{!"FuncMDValue[7]", !53}
!53 = !{!"resAllocMD", !54}
!54 = !{!"argAllocMDList", !9, !28, !56, !55}
!56 = !{!"argAllocMDListVec[2]", !10, !11, !12}
!55 = !{!"argAllocMDListVec[3]", !14, !11, !15}
!70 = !{void (i32, i32, i32 addrspace(1)*)* @test_abs_int_min_sub_only, !1}
!71 = !{!"FuncMDMap[8]", void (i32, i32, i32 addrspace(1)*)* @test_abs_int_min_sub_only}
!72 = !{!"FuncMDValue[8]", !26}
!73 = !{void (i32, i32, i32 addrspace(1)*)* @test_abs_int_min_mul_only, !1}
!74 = !{!"FuncMDMap[9]", void (i32, i32, i32 addrspace(1)*)* @test_abs_int_min_mul_only}
!75 = !{!"FuncMDValue[9]", !26}
!76 = !{void (i32, i32, i32 addrspace(1)*)* @test_abs_int_min_add_usat, !1}
!77 = !{!"FuncMDMap[10]", void (i32, i32, i32 addrspace(1)*)* @test_abs_int_min_add_usat}
!78 = !{!"FuncMDValue[10]", !26}
!79 = !{void (i32, i32 addrspace(1)*)* @test_select_abs_sgt_nsw, !1}
!80 = !{!"FuncMDMap[11]", void (i32, i32 addrspace(1)*)* @test_select_abs_sgt_nsw}
!81 = !{!"FuncMDValue[11]", !7}
!95 = !{void (i32, i32, i32 addrspace(1)*)* @test_abs_int_min_avg, !1}
!96 = !{!"FuncMDMap[12]", void (i32, i32, i32 addrspace(1)*)* @test_abs_int_min_avg}
!97 = !{!"FuncMDValue[12]", !26}
!7 = !{!"resAllocMD", !8}
!8 = !{!"argAllocMDList", !9, !13}
!9 = !{!"argAllocMDListVec[0]", !10, !11, !12}
!10 = !{!"type", i32 0}
!11 = !{!"extensionType", i32 -1}
!12 = !{!"indexType", i32 -1}
!13 = !{!"argAllocMDListVec[1]", !14, !11, !15}
!14 = !{!"type", i32 1}
!15 = !{!"indexType", i32 0}
