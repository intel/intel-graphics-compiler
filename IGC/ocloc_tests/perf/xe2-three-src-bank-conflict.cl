/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

// REQUIRES: regkeys, bmg-supported
// RUN: ocloc compile -file %s -device bmg -options "-igc_opts 'VISAOptions=-asmToConsole'" > %t
// RUN: FileCheck %s --check-prefix=MAD < %t
// RUN: FileCheck %s < %t
// RUN: FileCheck %s --check-prefix=INV < %t
// RUN: FileCheck %s --check-prefix=LC < %t
// RUN: ocloc compile -file %s -device bmg -options "-igc_opts 'VISAOptions=-asmToConsole -noPreAssignedBankBCR'" | FileCheck %s --check-prefix=OPT

// On Xe2 (measured on BMG) a floating-point mad runs slower when three of
// the GRFs it reads are in one bank (r % 2), or two of them have the same
// r % 16. Read suppression does not hide this for a loop-invariant
// operand, which is read again after the loop's add/cmp/jmpi. The scalar
// argument s is in the payload (an odd GRF, r3.4), so in each mad that reads
// it, the vector c and the chain value must not both be in odd GRFs.

// clang-format off
__attribute__((intel_reqd_sub_group_size(32)))
kernel void fma_chains(global half *A, half s, global const half *C, uint n) {
  size_t i = get_global_id(0);
  half c = C[i];
  half a0 = A[i], a1 = a0 + 1, a2 = a0 + 2, a3 = a0 + 3;
  half a4 = a0 + 4, a5 = a0 + 5, a6 = a0 + 6, a7 = a0 + 7;
  for (uint k = 0; k < n; ++k) {
#pragma unroll 4
    for (int u = 0; u < 4; ++u) {
      a0 = fma(a0, c, s); a1 = fma(a1, c, s); a2 = fma(a2, c, s); a3 = fma(a3, c, s);
      a4 = fma(a4, c, s); a5 = fma(a5, c, s); a6 = fma(a6, c, s); a7 = fma(a7, c, s);
    }
  }
  A[i] = a0 + a1 + a2 + a3 + a4 + a5 + a6 + a7;
}
// clang-format on

// The test relies on the loop reading s from an odd payload GRF.
// MAD-LABEL: .kernel fma_chains
// MAD: mad (32|M0) {{[^ ]+}} r{{[0-9]*[13579]}}.{{[0-9]+}}<0;0>:hf

// No mad reads two odd vector GRFs; next to s that would be three GRFs in one
// bank.
// CHECK-LABEL: .kernel fma_chains
// CHECK-NOT: mad (32|M0) {{[^ ]+}} {{(.* )?}}r{{[0-9]*[13579]}}.0<1{{(;0)?}}>:hf {{(.* )?}}r{{[0-9]*[13579]}}.0<1{{(;0)?}}>:hf
// CHECK: EOT

// No later mad reads a chain value from a GRF with the r % 16 of c (C).
// INV-LABEL: .kernel fma_chains
// INV: mad (32|M0) {{[^ ]+}} r{{[0-9]+}}.{{[0-9]+}}<0;0>:hf acc{{[0-9]}}.0<1;0>:hf r[[#%d,C:]].0<1>:hf
// INV-NOT: mad (32|M0) {{[^ ]+}} {{[^ ]+}} r[[#C-112]].0<1;0>:hf r[[#C]].0<1>:hf
// INV-NOT: mad (32|M0) {{[^ ]+}} {{[^ ]+}} r[[#C-96]].0<1;0>:hf r[[#C]].0<1>:hf
// INV-NOT: mad (32|M0) {{[^ ]+}} {{[^ ]+}} r[[#C-80]].0<1;0>:hf r[[#C]].0<1>:hf
// INV-NOT: mad (32|M0) {{[^ ]+}} {{[^ ]+}} r[[#C-64]].0<1;0>:hf r[[#C]].0<1>:hf
// INV-NOT: mad (32|M0) {{[^ ]+}} {{[^ ]+}} r[[#C-48]].0<1;0>:hf r[[#C]].0<1>:hf
// INV-NOT: mad (32|M0) {{[^ ]+}} {{[^ ]+}} r[[#C-32]].0<1;0>:hf r[[#C]].0<1>:hf
// INV-NOT: mad (32|M0) {{[^ ]+}} {{[^ ]+}} r[[#C-16]].0<1;0>:hf r[[#C]].0<1>:hf
// INV-NOT: mad (32|M0) {{[^ ]+}} {{[^ ]+}} r[[#C+16]].0<1;0>:hf r[[#C]].0<1>:hf
// INV-NOT: mad (32|M0) {{[^ ]+}} {{[^ ]+}} r[[#C+32]].0<1;0>:hf r[[#C]].0<1>:hf
// INV-NOT: mad (32|M0) {{[^ ]+}} {{[^ ]+}} r[[#C+48]].0<1;0>:hf r[[#C]].0<1>:hf
// INV-NOT: mad (32|M0) {{[^ ]+}} {{[^ ]+}} r[[#C+64]].0<1;0>:hf r[[#C]].0<1>:hf
// INV-NOT: mad (32|M0) {{[^ ]+}} {{[^ ]+}} r[[#C+80]].0<1;0>:hf r[[#C]].0<1>:hf
// INV-NOT: mad (32|M0) {{[^ ]+}} {{[^ ]+}} r[[#C+96]].0<1;0>:hf r[[#C]].0<1>:hf
// INV-NOT: mad (32|M0) {{[^ ]+}} {{[^ ]+}} r[[#C+112]].0<1;0>:hf r[[#C]].0<1>:hf
// INV: EOT

// -noPreAssignedBankBCR is accepted.
// OPT-LABEL: .kernel fma_chains
// OPT: //.options_string "{{.*}}-noPreAssignedBankBCR
// OPT: EOT

// A latency-bound loop: every mad reads c as src0 and s as src2, and the
// chain value a is carried in acc. A loop counter in the bank of c or with
// the r % 16 of s slows such a loop down on BMG; the bound only at the
// r % 16 of s or c.
// clang-format off
__attribute__((intel_reqd_sub_group_size(32)))
kernel void fma_single_chain(global half *A, half s, global const half *C, uint n) {
  size_t i = get_global_id(0);
  half a = A[i];
  half c = C[i];
#pragma unroll 4
  for (uint k = 0; k < n; ++k)
    a = fma(a, s, c);
  A[i] = a;
}
// clang-format on

// From the first mad of the unrolled loop to its back edge, no scalar add or
// cmp uses an even GRF (the bank of c) or a GRF with the r % 16 of s.
// LC-LABEL: .kernel fma_single_chain
// LC: mad (32|M0) acc0.0<1>:hf r{{[0-9]*[02468]}}.0<1;0>:hf r{{[0-9]+}}.0<1;0>:hf r[[#S:]].{{[0-9]+}}<0>:hf
// LC-NOT: {{(add \(1\|M0\)|cmp \(32\|M0\)) .*}} r{{[0-9]*[02468]}}.
// LC-NOT: {{(add \(1\|M0\)|cmp \(32\|M0\)) .*}} r[[#S]].
// LC-NOT: {{(add \(1\|M0\)|cmp \(32\|M0\)) .*}} r[[#S+16]].
// LC-NOT: {{(add \(1\|M0\)|cmp \(32\|M0\)) .*}} r[[#S+32]].
// LC-NOT: {{(add \(1\|M0\)|cmp \(32\|M0\)) .*}} r[[#S+48]].
// LC-NOT: {{(add \(1\|M0\)|cmp \(32\|M0\)) .*}} r[[#S+64]].
// LC-NOT: {{(add \(1\|M0\)|cmp \(32\|M0\)) .*}} r[[#S+80]].
// LC-NOT: {{(add \(1\|M0\)|cmp \(32\|M0\)) .*}} r[[#S+96]].
// LC-NOT: {{(add \(1\|M0\)|cmp \(32\|M0\)) .*}} r[[#S+112]].
// LC: (W&~f{{[0-9.]+}}) jmpi
