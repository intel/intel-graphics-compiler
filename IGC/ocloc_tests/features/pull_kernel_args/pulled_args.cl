/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

// End-to-end check of pulled kernel arguments: argument limits, payload layout in zeinfo and the loads of pulled
// arguments in vISA.

// REQUIRES: regkeys, bmg-supported, cri-supported

// Without pulling, the arguments must fit in the 2048 B push limit, but the test exceeds that limit and fails
// RUN: not ocloc compile -file %s -device bmg -64 -options "-igc_opts 'PullKernelArgs=0'" 2>&1 | FileCheck %s --check-prefix=NOPULL
// RUN: not ocloc compile -file %s -device cri -64 -options "-igc_opts 'PullKernelArgs=0'" 2>&1 | FileCheck %s --check-prefix=NOPULL

// With pulling, the limit is 32 KiB, the test exceeds that limit and fails
// RUN: not ocloc compile -file %s -device bmg -64 -options "-D OVER_LIMIT -igc_opts 'PullKernelArgs=1'" 2>&1 | FileCheck %s --check-prefix=OVER
// RUN: not ocloc compile -file %s -device cri -64 -options "-D OVER_LIMIT -igc_opts 'PullKernelArgs=1'" 2>&1 | FileCheck %s --check-prefix=OVER

// With pulling, the arguments fit in the 32 KiB limit and the payload layout is checked in zeinfo and vISA
// RUN: ocloc compile -file %s -device bmg -64 -options "-igc_opts 'PullKernelArgs=1,DumpZEInfoToConsole=1'" | FileCheck %s --check-prefixes=ZEINFO,ZEINFO-BMG
// RUN: ocloc compile -file %s -device cri -64 -options "-igc_opts 'PullKernelArgs=1,DumpZEInfoToConsole=1'" | FileCheck %s --check-prefixes=ZEINFO,ZEINFO-CRI
// RUN: ocloc compile -file %s -device bmg -64 -options "-igc_opts 'PullKernelArgs=1,DumpVISAASMToConsole=1'" | FileCheck %s --check-prefixes=VISA,VISA-BMG
// RUN: ocloc compile -file %s -device cri -64 -options "-igc_opts 'PullKernelArgs=1,DumpVISAASMToConsole=1'" | FileCheck %s --check-prefixes=VISA,VISA-CRI

#ifdef OVER_LIMIT
#define N 8200
#else
#define N 1000
#endif

typedef struct {
  int v[N];
} Big;

// "out" and "a" fit in the push limit. "big" doesn't fit, so "big" and every argument after it is pulled
kernel void k(global int *out, int a, Big big, global const int *in, local int *slm, char c, short s, float f, int b) {
  size_t g = get_global_id(0);
  size_t l = get_local_id(0);
  slm[l] = in[g] + c;
  barrier(CLK_LOCAL_MEM_FENCE);
  out[g] = a + big.v[0] + big.v[N - 1] + slm[l] + s + (int)f + b;
}


// NOPULL: error: in kernel 'k': Total size of kernel arguments exceeds limit! Total arguments size: 4039, limit: 2048

// OVER: error: in kernel 'k': Total size of kernel arguments exceeds limit! Total arguments size: 32839, limit: 32768

// Pulled arguments keep their place in the payload, after the pushed ones.
// BMG has 32 B of inline data. CRI has 64 B of inline data and 16 B more of implicit arguments (indirect_data_pointer,
// scratch_pointer) in front of "out", so pushed arguments end at 52, inside inline data, and "big" starts at 64.
// ZEINFO-LABEL:     - name: k
// ZEINFO:           execution_env:
// ZEINFO-BMG:         cross_thread_load_size: 36
// ZEINFO-CRI:         cross_thread_load_size: 64
// ZEINFO-BMG:         inline_data_payload_size: 32
// ZEINFO-CRI:         inline_data_payload_size: 64
// ZEINFO:           payload_arguments:
// ZEINFO:             - arg_type: arg_bypointer
// ZEINFO-BMG-NEXT:      offset: 24
// ZEINFO-CRI-NEXT:      offset: 40
// ZEINFO-NEXT:          size: 8
// ZEINFO-NEXT:          arg_index: 0
// ZEINFO:             - arg_type: arg_byvalue
// ZEINFO-BMG-NEXT:      offset: 32
// ZEINFO-CRI-NEXT:      offset: 48
// ZEINFO-NEXT:          size: 4
// ZEINFO-NEXT:          arg_index: 1
// ZEINFO:             - arg_type: arg_byvalue
// ZEINFO-BMG-NEXT:      offset: 36
// ZEINFO-CRI-NEXT:      offset: 64
// ZEINFO-NEXT:          size: 4000
// ZEINFO-NEXT:          arg_index: 2
// ZEINFO:             - arg_type: arg_bypointer
// ZEINFO-BMG-NEXT:      offset: 4040
// ZEINFO-CRI-NEXT:      offset: 4064
// ZEINFO-NEXT:          size: 8
// ZEINFO-NEXT:          arg_index: 3
// ZEINFO-NEXT:          addrmode: stateless
// ZEINFO:             - arg_type: arg_bypointer
// ZEINFO-BMG-NEXT:      offset: 4048
// ZEINFO-CRI-NEXT:      offset: 4072
// ZEINFO-NEXT:          size: 8
// ZEINFO-NEXT:          arg_index: 4
// ZEINFO-NEXT:          addrmode: slm
// ZEINFO:             - arg_type: arg_byvalue
// ZEINFO-BMG-NEXT:      offset: 4056
// ZEINFO-CRI-NEXT:      offset: 4080
// ZEINFO-NEXT:          size: 1
// ZEINFO-NEXT:          arg_index: 5
// ZEINFO:             - arg_type: arg_byvalue
// ZEINFO-BMG-NEXT:      offset: 4060
// ZEINFO-CRI-NEXT:      offset: 4084
// ZEINFO-NEXT:          size: 2
// ZEINFO-NEXT:          arg_index: 6
// ZEINFO:             - arg_type: arg_byvalue
// ZEINFO-BMG-NEXT:      offset: 4064
// ZEINFO-CRI-NEXT:      offset: 4088
// ZEINFO-NEXT:          size: 4
// ZEINFO-NEXT:          arg_index: 7
// ZEINFO:             - arg_type: arg_byvalue
// ZEINFO-BMG-NEXT:      offset: 4068
// ZEINFO-CRI-NEXT:      offset: 4092
// ZEINFO-NEXT:          size: 4
// ZEINFO-NEXT:          arg_index: 8

// Pushed arguments (explicit and implicit) are kernel inputs, pulled arguments are not.
// The per-thread payload starts after all arguments.
// Each pulled argument is loaded from the cross-thread data address (relocation) plus its offset after inline data,
// e.g. b: 4068 - 32 = 0xfc4 on BMG, 4092 - 64 = 0xfbc on CRI.
// VISA-LABEL:    .kernel "k"
// VISA-BMG:      .input {{(out|V[0-9]+)}} offset=152 size=8
// VISA-BMG-NEXT: .input {{(a|V[0-9]+)}} offset=192 size=4
// VISA-CRI:      .input {{(out|V[0-9]+)}} offset=168 size=8
// VISA-CRI-NEXT: .input {{(a|V[0-9]+)}} offset=176 size=4
// VISA-BMG:   .kernel_attr PerThreadPayloadOffset=4064
// VISA-CRI:   .kernel_attr PerThreadPayloadOffset=4032
// VISA:       faddr __INTEL_PATCH_CROSS_THREAD_OFFSET_OFF_R0 [[BASE:[A-Za-z0-9_]+]](0,0)<1>
// VISA-BMG-DAG: add (M1_NM, 1) [[BIG:(big_pulled|V[0-9]+)]](0,0)<1> [[BASE]](0,0)<0;1,0> 0x4:ud
// VISA-BMG-DAG: add (M1_NM, 1) [[IN:(in_pulled|V[0-9]+)]](0,0)<1> [[BASE]](0,0)<0;1,0> 0xfa8:ud
// VISA-BMG-DAG: add (M1_NM, 1) [[SLM:(slm_pulled|V[0-9]+)]](0,0)<1> [[BASE]](0,0)<0;1,0> 0xfb0:ud
// VISA-BMG-DAG: add (M1_NM, 1) [[C:(c_pulled|V[0-9]+)]](0,0)<1> [[BASE]](0,0)<0;1,0> 0xfb8:ud
// VISA-BMG-DAG: add (M1_NM, 1) [[S:(s_pulled|V[0-9]+)]](0,0)<1> [[BASE]](0,0)<0;1,0> 0xfbc:ud
// VISA-BMG-DAG: add (M1_NM, 1) [[F:(f_pulled|V[0-9]+)]](0,0)<1> [[BASE]](0,0)<0;1,0> 0xfc0:ud
// VISA-BMG-DAG: add (M1_NM, 1) [[B:(b_pulled|V[0-9]+)]](0,0)<1> [[BASE]](0,0)<0;1,0> 0xfc4:ud
// VISA-CRI-DAG: add (M1_NM, 1) [[BIG:(big_pulled|V[0-9]+)]](0,0)<1> [[BASE]](0,0)<0;1,0> 0x0:ud
// VISA-CRI-DAG: add (M1_NM, 1) [[IN:(in_pulled|V[0-9]+)]](0,0)<1> [[BASE]](0,0)<0;1,0> 0xfa0:ud
// VISA-CRI-DAG: add (M1_NM, 1) [[SLM:(slm_pulled|V[0-9]+)]](0,0)<1> [[BASE]](0,0)<0;1,0> 0xfa8:ud
// VISA-CRI-DAG: add (M1_NM, 1) [[C:(c_pulled|V[0-9]+)]](0,0)<1> [[BASE]](0,0)<0;1,0> 0xfb0:ud
// VISA-CRI-DAG: add (M1_NM, 1) [[S:(s_pulled|V[0-9]+)]](0,0)<1> [[BASE]](0,0)<0;1,0> 0xfb4:ud
// VISA-CRI-DAG: add (M1_NM, 1) [[F:(f_pulled|V[0-9]+)]](0,0)<1> [[BASE]](0,0)<0;1,0> 0xfb8:ud
// VISA-CRI-DAG: add (M1_NM, 1) [[B:(b_pulled|V[0-9]+)]](0,0)<1> [[BASE]](0,0)<0;1,0> 0xfbc:ud
// VISA-DAG:   lsc_load.ugm (M1_NM, 1) {{.*}}:d32t arg{{\[}}[[BIG]]{{\]}}:a32
// VISA-DAG:   lsc_load.ugm (M1_NM, 1) {{.*}}:d64t arg{{\[}}[[IN]]{{\]}}:a32
// VISA-DAG:   lsc_load.ugm (M1_NM, 1) {{.*}}:d32t arg{{\[}}[[SLM]]{{\]}}:a32
// VISA-DAG:   lsc_load.ugm (M1_NM, 1) {{.*}}:d8u32 arg{{\[}}[[C]]{{\]}}:a32
// VISA-DAG:   lsc_load.ugm (M1_NM, 1) {{.*}}:d16u32 arg{{\[}}[[S]]{{\]}}:a32
// VISA-DAG:   lsc_load.ugm (M1_NM, 1) {{.*}}:d32t arg{{\[}}[[F]]{{\]}}:a32
// VISA-DAG:   lsc_load.ugm (M1_NM, 1) {{.*}}:d32t arg{{\[}}[[B]]{{\]}}:a32
