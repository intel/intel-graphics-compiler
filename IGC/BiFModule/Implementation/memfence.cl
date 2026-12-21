/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

// EmitVISAPass support for __builtin_IB_memfence/__builtin_IB_typedmemfence requires some arguments to
// be constants as those are used to prepare a message descriptor, so must be known at compile time.
// To assure that all the arguments are constants for O0 path, there is a special function
// marked with __attribute__((optnone)) which implements seperate call instruction created for each
// arguments configuration.

// MEMFENCE IMPLEMENTATION

// Below choice of some HW scopes is explained.
// 1. CrossDevice --> LSC_FS_SYSTEM_ACQUIRE for fences with an acquire part, else LSC_FS_SYSTEM_RELEASE.
//     Codegen lowers them to what the platform uses.
// 2. Subgroup and Invocation --> LSC_FS_THREAD_GROUP:
//     our HW spec doesn’t have corresponding scope for Invocation or Subgroup, hence mapping to
//     lowest possible scope
// 3. Region is a SW concept. There is no corresponding HW scope now. Mapping to GPU level.
#define CONVERT_SCOPE_SPIRV_TO_VISA(scope, invalidateL1)                                                               \
  ((scope) == CrossDevice ? ((invalidateL1) ? LSC_FS_SYSTEM_ACQUIRE : LSC_FS_SYSTEM_RELEASE)                           \
   : (scope) == Device    ? LSC_FS_GPU                                                                                 \
   : (scope) == Region    ? LSC_FS_GPU                                                                                 \
                          : LSC_FS_THREAD_GROUP)

void OPTNONE __intel_memfence_optnone(bool flushRW, bool isGlobal, bool invalidateL1, bool evictL1) {
#define MEMFENCE_IF(V1, V5, V6, V7)                                                                                    \
  if (flushRW == V1 && isGlobal == V5 && invalidateL1 == V6 && evictL1 == V7) {                                        \
    LSC_FS lsc_scope = (V5 ? LSC_FS_GPU : LSC_FS_THREAD_GROUP);                                                        \
    __builtin_IB_memfence(true, V1, false, false, false, V5, V6, V7, lsc_scope);                                       \
  } else

#define MF_L3(...) MF_L2(__VA_ARGS__, false) MF_L2(__VA_ARGS__, true)
#define MF_L2(...) MF_L1(__VA_ARGS__, false) MF_L1(__VA_ARGS__, true)
#define MF_L1(...) MEMFENCE_IF(__VA_ARGS__, false) MEMFENCE_IF(__VA_ARGS__, true)
  MF_L3(false)
  MF_L3(true) {}

#undef MEMFENCE_IF
#undef MF_L3
#undef MF_L2
#undef MF_L1
}

// __builtin_IB_memfence requires constant arguments, so each combination needs its own call.
// Scopes that map to the same HW scope share a branch to limit code size.
void OPTNONE __intel_memfence_scope_optnone(bool flushRW, bool isGlobal, bool invalidateL1, bool evictL1,
                                            Scope_t scope) {
#define MEMFENCE_IF(V5, SCOPE, V1, V6, V7)                                                                             \
  if (flushRW == V1 && invalidateL1 == V6 && evictL1 == V7) {                                                          \
    __builtin_IB_memfence(true, V1, false, false, false, V5, V6, V7, CONVERT_SCOPE_SPIRV_TO_VISA(SCOPE, V6));          \
  } else

// Generate combinations for all MEMFENCE_IF cases, e.g.:
// true, true, true
// true, true, false etc.
#define MF_L3(...) MF_L2(__VA_ARGS__, false) MF_L2(__VA_ARGS__, true)
#define MF_L2(...) MF_L1(__VA_ARGS__, false) MF_L1(__VA_ARGS__, true)
#define MF_L1(...) MEMFENCE_IF(__VA_ARGS__, false) MEMFENCE_IF(__VA_ARGS__, true)
  if (!isGlobal) {
    MF_L3(false, Workgroup) {}
  } else if (scope == CrossDevice) {
    MF_L3(true, CrossDevice) {}
  } else {
    // Use GPU scope for all remaining global fences (always at least as wide as requested).
    // Unlike __intel_memfence, Workgroup and narrower scopes are not lowered to thread-group at
    // -O0 because page-fault debugging relies on GPU scope. To match __intel_memfence, this
    // branch would be:
    //
    //   } else if (scope == Device || scope == Region) {
    //     MF_L3(true, Device) {}
    //   } else {
    //     MF_L3(true, Workgroup) {}
    //   }
    MF_L3(true, Device) {}
  }

#undef MEMFENCE_IF
#undef MF_L3
#undef MF_L2
#undef MF_L1
}
void __intel_memfence(bool flushRW, bool isGlobal, bool invalidateL1, bool evictL1, Scope_t scope) {
  LSC_FS lsc_scope = CONVERT_SCOPE_SPIRV_TO_VISA(scope, invalidateL1);
  __builtin_IB_memfence(true, flushRW, false, false, false, isGlobal, invalidateL1, evictL1, lsc_scope);
}

void __intel_memfence_handler(bool flushRW, bool isGlobal, bool invalidateL1, bool evictL1, Scope_t scope) {
  bool LegacyScope = BIF_FLAG_CTRL_GET(RenderFamily) < IGFX_XE2_HPG_CORE;
  if (BIF_FLAG_CTRL_GET(OptDisable)) {
    if (LegacyScope)
      __intel_memfence_optnone(flushRW, isGlobal, invalidateL1, evictL1);
    else
      __intel_memfence_scope_optnone(flushRW, isGlobal, invalidateL1, evictL1, scope);
  } else {
    __intel_memfence(flushRW, isGlobal, invalidateL1, evictL1, LegacyScope && scope == CrossDevice ? Device : scope);
  }
}

// TYPEDMEMFENCE IMPLEMENTATION

void OPTNONE __intel_typedmemfence_optnone(bool invalidateL1) {
  if (invalidateL1)
    __builtin_IB_typedmemfence(true);
  else
    __builtin_IB_typedmemfence(false);
}

void __intel_typedmemfence(bool invalidateL1) { __builtin_IB_typedmemfence(invalidateL1); }

void __intel_typedmemfence_handler(bool invalidateL1) {
  if (BIF_FLAG_CTRL_GET(OptDisable))
    __intel_typedmemfence_optnone(invalidateL1);
  else
    __intel_typedmemfence(invalidateL1);
}

#include "include/atomic_work_item_fence.h"

void __attribute__((overloadable)) __spirv_MemoryBarrier(int Memory, int Semantics) {
  __intel_atomic_work_item_fence(Memory, Semantics);
}
