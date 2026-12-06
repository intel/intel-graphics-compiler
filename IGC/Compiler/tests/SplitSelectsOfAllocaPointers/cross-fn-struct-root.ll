;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
; REQUIRES: regkeys, llvm-16-plus
;
; Verify that a SELECT in a callee is split when one side is derived from a large struct alloca passed to the callee
; and the heterogeneous-struct SoA path (EnableAggressiveSOAPromotion) is on.
;
; RUN: igc_opt --opaque-pointers --ocl --platformpvc --igc-split-selects-of-alloca-pointers \
; RUN:   --regkey EnableSelectOfAllocaPtrSplit=1 --regkey DisablePredicatedLoadForAllocaPtrSelectSplit=1 \
; RUN:   --regkey EnableSOAAcrossCalls=1 --regkey EnableAggressiveSOAPromotion=1 \
; RUN:   --regkey PHIOfAllocaPtrSplitMinSize=64 -S %s | FileCheck %s
; RUN: igc_opt --opaque-pointers --ocl --platformpvc --igc-split-selects-of-alloca-pointers \
; RUN:   --regkey EnableSelectOfAllocaPtrSplit=1 --regkey DisablePredicatedLoadForAllocaPtrSelectSplit=1 \
; RUN:   --regkey EnableSOAAcrossCalls=1 --regkey EnableAggressiveSOAPromotion=0 \
; RUN:   --regkey PHIOfAllocaPtrSplitMinSize=64 -S %s | FileCheck %s --check-prefix=NOSPLIT

%SD = type { [4 x float], i32, [16 x float] }
%Small = type { float, i32 }

; The struct side is loaded from its private address (the replayed address is kept in the alloca's address space).
; CHECK-LABEL: define internal float @callee(
; CHECK: [[SV:%.*]] = load float, ptr %e, align 4
; CHECK: [[GV:%.*]] = load float, ptr addrspace(4) %gn, align 4
; CHECK: select i1 %c, float [[SV]], float [[GV]]
; CHECK-NOT: select i1 %c, ptr

; A struct alloca below PHIOfAllocaPtrSplitMinSize is not a root.
; CHECK-LABEL: define internal float @callee_small(
; CHECK: select i1 %c, ptr addrspace(4)

; NOSPLIT-LABEL: define internal float @callee(
; NOSPLIT: select i1 %c, ptr addrspace(4)
; NOSPLIT-LABEL: define internal float @callee_small(
; NOSPLIT: select i1 %c, ptr addrspace(4)

define spir_kernel void @kernel(ptr addrspace(1) %d, i32 %i, i1 %c) {
  %sd = alloca %SD, align 4
  %small = alloca %Small, align 4
  %v = call float @callee(ptr %sd, ptr addrspace(1) %d, i32 %i, i1 %c)
  store float %v, ptr addrspace(1) %d, align 4
  %w = call float @callee_small(ptr %small, ptr addrspace(1) %d, i1 %c)
  store float %w, ptr addrspace(1) %d, align 4
  ret void
}

define internal float @callee(ptr %sd, ptr addrspace(1) %node, i32 %i, i1 %c) {
  %e = getelementptr inbounds %SD, ptr %sd, i64 0, i32 2, i32 %i
  %ge = addrspacecast ptr %e to ptr addrspace(4)
  %gn = addrspacecast ptr addrspace(1) %node to ptr addrspace(4)
  %p = select i1 %c, ptr addrspace(4) %ge, ptr addrspace(4) %gn
  %v = load float, ptr addrspace(4) %p, align 4
  ret float %v
}

define internal float @callee_small(ptr %small, ptr addrspace(1) %node, i1 %c) {
  %ge = addrspacecast ptr %small to ptr addrspace(4)
  %gn = addrspacecast ptr addrspace(1) %node to ptr addrspace(4)
  %p = select i1 %c, ptr addrspace(4) %ge, ptr addrspace(4) %gn
  %v = load float, ptr addrspace(4) %p, align 4
  ret float %v
}

!IGCMetadata = !{!6}
!igc.functions = !{!0, !2, !9}
!0 = !{ptr @kernel, !1}
!1 = !{!4}
!2 = !{ptr @callee, !3}
!3 = !{!5}
!4 = !{!"function_type", i32 0}
!5 = !{!"function_type", i32 1}
!6 = !{!"ModuleMD", !7}
!7 = !{!"compOpt", !8}
!8 = !{!"UseScratchSpacePrivateMemory", i1 false}
!9 = !{ptr @callee_small, !3}
