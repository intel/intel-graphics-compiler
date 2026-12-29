;=========================== begin_copyright_notice ============================
;
; Copyright (C) 2026 Intel Corporation
;
; SPDX-License-Identifier: MIT
;
;============================ end_copyright_notice =============================
; REQUIRES: regkeys

; RUN: igc_opt %s --opaque-pointers -igc-emit-visa -platformCri -simd-mode 32 -regkey DumpVISAASMToConsole | FileCheck %s

; CHECK-LABEL: .kernel "test_clustered_v8_c4"
; CHECK:       setp (M1_NM, 32) [[EM:P[0-9]+]] 0x0:ud
; CHECK-NEXT:  cmp.eq (M1, 32) [[EM]]
; CHECK-NEXT:  ([[EM]]) sel (M1_NM, 32) [[WORK:[A-Za-z0-9_]+]](0,0)<1> [[SRC:[A-Za-z0-9_]+]](0,0)<1;1,0> 0x80000000:f
; CHECK-NEXT:  ([[EM]]) sel (M1_NM, 32) [[WORK]](2,0)<1> [[SRC]](2,0)<1;1,0> 0x80000000:f
; CHECK-NEXT:  ([[EM]]) sel (M1_NM, 32) [[WORK]](4,0)<1> [[SRC]](4,0)<1;1,0> 0x80000000:f
; CHECK-NEXT:  ([[EM]]) sel (M1_NM, 32) [[WORK]](6,0)<1> [[SRC]](6,0)<1;1,0> 0x80000000:f
; CHECK-NEXT:  ([[EM]]) sel (M1_NM, 32) [[WORK]](8,0)<1> [[SRC]](8,0)<1;1,0> 0x80000000:f
; CHECK-NEXT:  ([[EM]]) sel (M1_NM, 32) [[WORK]](10,0)<1> [[SRC]](10,0)<1;1,0> 0x80000000:f
; CHECK-NEXT:  ([[EM]]) sel (M1_NM, 32) [[WORK]](12,0)<1> [[SRC]](12,0)<1;1,0> 0x80000000:f
; CHECK-NEXT:  ([[EM]]) sel (M1_NM, 32) [[WORK]](14,0)<1> [[SRC]](14,0)<1;1,0> 0x80000000:f
; CHECK-NEXT:  add (M1_NM, 16) [[WORK]](0,0)<2> [[WORK]](0,1)<2;1,0> [[WORK]](0,0)<2;1,0>
; CHECK-NEXT:  add (M1_NM, 16) [[WORK]](2,0)<2> [[WORK]](2,1)<2;1,0> [[WORK]](2,0)<2;1,0>
; CHECK-NEXT:  add (M1_NM, 16) [[WORK]](4,0)<2> [[WORK]](4,1)<2;1,0> [[WORK]](4,0)<2;1,0>
; CHECK-NEXT:  add (M1_NM, 16) [[WORK]](6,0)<2> [[WORK]](6,1)<2;1,0> [[WORK]](6,0)<2;1,0>
; CHECK-NEXT:  add (M1_NM, 16) [[WORK]](8,0)<2> [[WORK]](8,1)<2;1,0> [[WORK]](8,0)<2;1,0>
; CHECK-NEXT:  add (M1_NM, 16) [[WORK]](10,0)<2> [[WORK]](10,1)<2;1,0> [[WORK]](10,0)<2;1,0>
; CHECK-NEXT:  add (M1_NM, 16) [[WORK]](12,0)<2> [[WORK]](12,1)<2;1,0> [[WORK]](12,0)<2;1,0>
; CHECK-NEXT:  add (M1_NM, 16) [[WORK]](14,0)<2> [[WORK]](14,1)<2;1,0> [[WORK]](14,0)<2;1,0>
; CHECK-NEXT:  add (M1_NM, 8) [[WORK]](0,0)<4> [[WORK]](0,2)<4;1,0> [[WORK]](0,0)<4;1,0>
; CHECK-NEXT:  add (M1_NM, 8) [[WORK]](2,0)<4> [[WORK]](2,2)<4;1,0> [[WORK]](2,0)<4;1,0>
; CHECK-NEXT:  add (M1_NM, 8) [[WORK]](4,0)<4> [[WORK]](4,2)<4;1,0> [[WORK]](4,0)<4;1,0>
; CHECK-NEXT:  add (M1_NM, 8) [[WORK]](6,0)<4> [[WORK]](6,2)<4;1,0> [[WORK]](6,0)<4;1,0>
; CHECK-NEXT:  add (M1_NM, 8) [[WORK]](8,0)<4> [[WORK]](8,2)<4;1,0> [[WORK]](8,0)<4;1,0>
; CHECK-NEXT:  add (M1_NM, 8) [[WORK]](10,0)<4> [[WORK]](10,2)<4;1,0> [[WORK]](10,0)<4;1,0>
; CHECK-NEXT:  add (M1_NM, 8) [[WORK]](12,0)<4> [[WORK]](12,2)<4;1,0> [[WORK]](12,0)<4;1,0>
; CHECK-NEXT:  add (M1_NM, 8) [[WORK]](14,0)<4> [[WORK]](14,2)<4;1,0> [[WORK]](14,0)<4;1,0>
; CHECK-NEXT:  mov (M1, 32) [[DSTUD:[A-Za-z0-9_]+]](0,0)<1> [[WORKUD:[A-Za-z0-9_]+]](0,0)<4;4,0>
; CHECK-NEXT:  mov (M1, 32) [[DSTUD]](2,0)<1> [[WORKUD]](2,0)<4;4,0>
; CHECK-NEXT:  mov (M1, 32) [[DSTUD]](4,0)<1> [[WORKUD]](4,0)<4;4,0>
; CHECK-NEXT:  mov (M1, 32) [[DSTUD]](6,0)<1> [[WORKUD]](6,0)<4;4,0>
; CHECK-NEXT:  mov (M1, 32) [[DSTUD]](8,0)<1> [[WORKUD]](8,0)<4;4,0>
; CHECK-NEXT:  mov (M1, 32) [[DSTUD]](10,0)<1> [[WORKUD]](10,0)<4;4,0>
; CHECK-NEXT:  mov (M1, 32) [[DSTUD]](12,0)<1> [[WORKUD]](12,0)<4;4,0>
; CHECK-NEXT:  mov (M1, 32) [[DSTUD]](14,0)<1> [[WORKUD]](14,0)<4;4,0>
; CHECK-NEXT:  lsc_store.ugm

; CHECK-LABEL: .kernel "test_clustered_v8_c8"
; CHECK:       setp (M1_NM, 32) [[EM:P[0-9]+]] 0x0:ud
; CHECK-NEXT:  cmp.eq (M1, 32) [[EM]]
; CHECK-NEXT:  ([[EM]]) sel (M1_NM, 32) [[WORK:[A-Za-z0-9_]+]](0,0)<1> [[SRC:[A-Za-z0-9_]+]](0,0)<1;1,0> 0x80000000:f
; CHECK-NEXT:  ([[EM]]) sel (M1_NM, 32) [[WORK]](2,0)<1> [[SRC]](2,0)<1;1,0> 0x80000000:f
; CHECK-NEXT:  ([[EM]]) sel (M1_NM, 32) [[WORK]](4,0)<1> [[SRC]](4,0)<1;1,0> 0x80000000:f
; CHECK-NEXT:  ([[EM]]) sel (M1_NM, 32) [[WORK]](6,0)<1> [[SRC]](6,0)<1;1,0> 0x80000000:f
; CHECK-NEXT:  ([[EM]]) sel (M1_NM, 32) [[WORK]](8,0)<1> [[SRC]](8,0)<1;1,0> 0x80000000:f
; CHECK-NEXT:  ([[EM]]) sel (M1_NM, 32) [[WORK]](10,0)<1> [[SRC]](10,0)<1;1,0> 0x80000000:f
; CHECK-NEXT:  ([[EM]]) sel (M1_NM, 32) [[WORK]](12,0)<1> [[SRC]](12,0)<1;1,0> 0x80000000:f
; CHECK-NEXT:  ([[EM]]) sel (M1_NM, 32) [[WORK]](14,0)<1> [[SRC]](14,0)<1;1,0> 0x80000000:f
; CHECK-NEXT:  add (M1_NM, 16) [[WORK]](0,0)<1> [[WORK]](0,1)<2;1,0> [[WORK]](0,0)<2;1,0>
; CHECK-NEXT:  add (M1_NM, 16) [[WORK]](1,0)<1> [[WORK]](2,1)<2;1,0> [[WORK]](2,0)<2;1,0>
; CHECK-NEXT:  add (M1_NM, 16) [[WORK]](2,0)<1> [[WORK]](4,1)<2;1,0> [[WORK]](4,0)<2;1,0>
; CHECK-NEXT:  add (M1_NM, 16) [[WORK]](3,0)<1> [[WORK]](6,1)<2;1,0> [[WORK]](6,0)<2;1,0>
; CHECK-NEXT:  add (M1_NM, 16) [[WORK]](4,0)<1> [[WORK]](8,1)<2;1,0> [[WORK]](8,0)<2;1,0>
; CHECK-NEXT:  add (M1_NM, 16) [[WORK]](5,0)<1> [[WORK]](10,1)<2;1,0> [[WORK]](10,0)<2;1,0>
; CHECK-NEXT:  add (M1_NM, 16) [[WORK]](6,0)<1> [[WORK]](12,1)<2;1,0> [[WORK]](12,0)<2;1,0>
; CHECK-NEXT:  add (M1_NM, 16) [[WORK]](7,0)<1> [[WORK]](14,1)<2;1,0> [[WORK]](14,0)<2;1,0>
; CHECK-NEXT:  add (M1_NM, 16) [[WORK]](0,0)<1> [[WORK]](0,1)<2;1,0> [[WORK]](0,0)<2;1,0>
; CHECK-NEXT:  add (M1_NM, 16) [[WORK]](1,0)<1> [[WORK]](2,1)<2;1,0> [[WORK]](2,0)<2;1,0>
; CHECK-NEXT:  add (M1_NM, 16) [[WORK]](2,0)<1> [[WORK]](4,1)<2;1,0> [[WORK]](4,0)<2;1,0>
; CHECK-NEXT:  add (M1_NM, 16) [[WORK]](3,0)<1> [[WORK]](6,1)<2;1,0> [[WORK]](6,0)<2;1,0>
; CHECK-NEXT:  add (M1_NM, 16) [[WORK]](0,0)<1> [[WORK]](0,1)<2;1,0> [[WORK]](0,0)<2;1,0>
; CHECK-NEXT:  add (M1_NM, 16) [[WORK]](1,0)<1> [[WORK]](2,1)<2;1,0> [[WORK]](2,0)<2;1,0>
; CHECK-NEXT:  mov (M1, 32) [[DSTUD:[A-Za-z0-9_]+]](0,0)<1> [[WORKUD:[A-Za-z0-9_]+]](0,0)<1;8,0>
; CHECK-NEXT:  mov (M1, 32) [[DSTUD]](2,0)<1> [[WORKUD]](0,4)<1;8,0>
; CHECK-NEXT:  mov (M1, 32) [[DSTUD]](4,0)<1> [[WORKUD]](0,8)<1;8,0>
; CHECK-NEXT:  mov (M1, 32) [[DSTUD]](6,0)<1> [[WORKUD]](0,12)<1;8,0>
; CHECK-NEXT:  mov (M1, 32) [[DSTUD]](8,0)<1> [[WORKUD]](1,0)<1;8,0>
; CHECK-NEXT:  mov (M1, 32) [[DSTUD]](10,0)<1> [[WORKUD]](1,4)<1;8,0>
; CHECK-NEXT:  mov (M1, 32) [[DSTUD]](12,0)<1> [[WORKUD]](1,8)<1;8,0>
; CHECK-NEXT:  mov (M1, 32) [[DSTUD]](14,0)<1> [[WORKUD]](1,12)<1;8,0>
; CHECK-NEXT:  lsc_store.ugm

;==== test_clustered_v8_c4: full vISA (DumpVISAASMToConsole, CRI SIMD32)
; .version 4.2
;
; .kernel "test_clustered_v8_c4"
;
; /// VISA Predefined Variables
; // .decl V0 v_type=G v_name=%null
; // .decl V1 v_type=G v_name=%thread_x
; // .decl V2 v_type=G v_name=%thread_y
; // .decl V3 v_type=G v_name=%group_id_x
; // .decl V4 v_type=G v_name=%group_id_y
; // .decl V5 v_type=G v_name=%group_id_z
; // .decl V6 v_type=G v_name=%tsc
; // .decl V7 v_type=G v_name=%r0
; // .decl V8 v_type=G v_name=%arg
; // .decl V9 v_type=G v_name=%retval
; // .decl V10 v_type=G v_name=%sp
; // .decl V11 v_type=G v_name=%fp
; // .decl V12 v_type=G v_name=%hw_id
; // .decl V13 v_type=G v_name=%sr0
; // .decl V14 v_type=G v_name=%cr0
; // .decl V15 v_type=G v_name=%ce0
; // .decl V16 v_type=G v_name=%dbg0
; // .decl V17 v_type=G v_name=%color
; // .decl V18 v_type=G v_name=%impl_arg_buf_ptr
; // .decl V19 v_type=G v_name=%local_id_buf_ptr
; // .decl V20 v_type=G v_name=%msg0
; // .decl V21 v_type=G v_name=%scratchloc
; // .decl V22 v_type=G v_name=%global_timer
; // .decl T0 v_type=T v_name=%slm
; // .decl T1 v_type=T v_name=T1
; // .decl T2 v_type=T v_name=T2
; // .decl T3 v_type=T v_name=TSS
; // .decl T4 v_type=T v_name=%bss
; // .decl T5 v_type=T v_name=%scratch
;
; .decl R0 v_type=G type=d num_elts=16 align=wordx32
; .decl R0_0v v_type=G type=d num_elts=16 align=wordx32 alias=<%r0, 0>
; .decl p v_type=G type=uq num_elts=1 align=qword
; .decl lid v_type=G type=w num_elts=32 align=wordx32
; .decl lid64 v_type=G type=q num_elts=32 align=wordx32
; .decl lid_0v v_type=G type=uw num_elts=32 align=wordx32 alias=<lid, 0>
; .decl in v_type=G type=uq num_elts=32 align=wordx32
; .decl V0032 v_type=G type=uq num_elts=32 align=wordx32
; .decl V0033 v_type=G type=uq num_elts=32 align=wordx32
; .decl V0034 v_type=G type=uq num_elts=32 align=wordx32
; .decl v v_type=G type=f num_elts=256 align=wordx32
; .decl in_0v v_type=G type=uq num_elts=32 align=wordx32
; .decl r v_type=G type=f num_elts=256 align=wordx32
; .decl clusteredSrc v_type=G type=f num_elts=256 align=wordx32
; .decl V0035 v_type=G type=uw num_elts=1 align=word
; .decl clusteredSrc_0v v_type=G type=ud num_elts=256 align=wordx32 alias=<clusteredSrc, 0>
; .decl r_0v v_type=G type=ud num_elts=256 align=wordx32 alias=<r, 0>
; .decl in_1v v_type=G type=uq num_elts=32 align=wordx32
; .decl P1 v_type=P num_elts=32
; .decl S0 v_type=S num_elts=1 v_name=S000
; .decl T6 v_type=T num_elts=1 v_name=T006
; .input p offset=0 size=8
; .kernel_attr Target="3d"
; .kernel_attr SimdSize=32
;
; .function "_main_0"
; _main_0:
;     mov (M1_NM, 8) lid(0,0)<1> 0x76543210:v                                      /// $1
;     add (M1_NM, 8) lid(0,8)<1> lid(0,0)<1;1,0> 0x8:w                             /// $2
;     add (M1_NM, 16) lid(0,16)<1> lid(0,0)<1;1,0> 0x10:w                          /// $3
;     mov (M1, 32) lid64(0,0)<1> lid_0v(0,0)<1;1,0>                                /// $4
;     shl (M1, 32) V0033(0,0)<1> lid64(0,0)<1;1,0> 0x5:ud                          /// $5
;     add (M1, 32) V0034(0,0)<1> p(0,0)<0;1,0> V0033(0,0)<1;1,0>                   /// $6
;     mov (M1, 32) in(0,0)<1> V0034(0,0)<1;1,0>                                    /// $7
;     lsc_load.ugm (M1, 32)  v:d32x4  flat[in]:a64                                 /// $8
;     add (M1, 32) in_0v(0,0)<1> in(0,0)<1;1,0> 0x10:ud                            /// $9
;     lsc_load.ugm (M1, 32)  v.512:d32x4  flat[in_0v]:a64                          /// $10
;     setp (M1_NM, 32) P1 0x0:ud                                                   /// $11
;     cmp.eq (M1, 32) P1 V0035(0,0)<0;1,0> V0035(0,0)<0;1,0>                       /// $12
;     (P1) sel (M1_NM, 32) clusteredSrc(0,0)<1> v(0,0)<1;1,0> 0x0:f                /// $13
;     (P1) sel (M1_NM, 32) clusteredSrc(2,0)<1> v(2,0)<1;1,0> 0x0:f                /// $14
;     (P1) sel (M1_NM, 32) clusteredSrc(4,0)<1> v(4,0)<1;1,0> 0x0:f                /// $15
;     (P1) sel (M1_NM, 32) clusteredSrc(6,0)<1> v(6,0)<1;1,0> 0x0:f                /// $16
;     (P1) sel (M1_NM, 32) clusteredSrc(8,0)<1> v(8,0)<1;1,0> 0x0:f                /// $17
;     (P1) sel (M1_NM, 32) clusteredSrc(10,0)<1> v(10,0)<1;1,0> 0x0:f              /// $18
;     (P1) sel (M1_NM, 32) clusteredSrc(12,0)<1> v(12,0)<1;1,0> 0x0:f              /// $19
;     (P1) sel (M1_NM, 32) clusteredSrc(14,0)<1> v(14,0)<1;1,0> 0x0:f              /// $20
;     add (M1_NM, 16) clusteredSrc(0,0)<2> clusteredSrc(0,1)<2;1,0> clusteredSrc(0,0)<2;1,0> /// $21
;     add (M1_NM, 16) clusteredSrc(2,0)<2> clusteredSrc(2,1)<2;1,0> clusteredSrc(2,0)<2;1,0> /// $22
;     add (M1_NM, 16) clusteredSrc(4,0)<2> clusteredSrc(4,1)<2;1,0> clusteredSrc(4,0)<2;1,0> /// $23
;     add (M1_NM, 16) clusteredSrc(6,0)<2> clusteredSrc(6,1)<2;1,0> clusteredSrc(6,0)<2;1,0> /// $24
;     add (M1_NM, 16) clusteredSrc(8,0)<2> clusteredSrc(8,1)<2;1,0> clusteredSrc(8,0)<2;1,0> /// $25
;     add (M1_NM, 16) clusteredSrc(10,0)<2> clusteredSrc(10,1)<2;1,0> clusteredSrc(10,0)<2;1,0> /// $26
;     add (M1_NM, 16) clusteredSrc(12,0)<2> clusteredSrc(12,1)<2;1,0> clusteredSrc(12,0)<2;1,0> /// $27
;     add (M1_NM, 16) clusteredSrc(14,0)<2> clusteredSrc(14,1)<2;1,0> clusteredSrc(14,0)<2;1,0> /// $28
;     add (M1_NM, 8) clusteredSrc(0,0)<4> clusteredSrc(0,2)<4;1,0> clusteredSrc(0,0)<4;1,0> /// $29
;     add (M1_NM, 8) clusteredSrc(2,0)<4> clusteredSrc(2,2)<4;1,0> clusteredSrc(2,0)<4;1,0> /// $30
;     add (M1_NM, 8) clusteredSrc(4,0)<4> clusteredSrc(4,2)<4;1,0> clusteredSrc(4,0)<4;1,0> /// $31
;     add (M1_NM, 8) clusteredSrc(6,0)<4> clusteredSrc(6,2)<4;1,0> clusteredSrc(6,0)<4;1,0> /// $32
;     add (M1_NM, 8) clusteredSrc(8,0)<4> clusteredSrc(8,2)<4;1,0> clusteredSrc(8,0)<4;1,0> /// $33
;     add (M1_NM, 8) clusteredSrc(10,0)<4> clusteredSrc(10,2)<4;1,0> clusteredSrc(10,0)<4;1,0> /// $34
;     add (M1_NM, 8) clusteredSrc(12,0)<4> clusteredSrc(12,2)<4;1,0> clusteredSrc(12,0)<4;1,0> /// $35
;     add (M1_NM, 8) clusteredSrc(14,0)<4> clusteredSrc(14,2)<4;1,0> clusteredSrc(14,0)<4;1,0> /// $36
;     mov (M1, 32) r_0v(0,0)<1> clusteredSrc_0v(0,0)<4;4,0>                        /// $37
;     mov (M1, 32) r_0v(2,0)<1> clusteredSrc_0v(2,0)<4;4,0>                        /// $38
;     mov (M1, 32) r_0v(4,0)<1> clusteredSrc_0v(4,0)<4;4,0>                        /// $39
;     mov (M1, 32) r_0v(6,0)<1> clusteredSrc_0v(6,0)<4;4,0>                        /// $40
;     mov (M1, 32) r_0v(8,0)<1> clusteredSrc_0v(8,0)<4;4,0>                        /// $41
;     mov (M1, 32) r_0v(10,0)<1> clusteredSrc_0v(10,0)<4;4,0>                      /// $42
;     mov (M1, 32) r_0v(12,0)<1> clusteredSrc_0v(12,0)<4;4,0>                      /// $43
;     mov (M1, 32) r_0v(14,0)<1> clusteredSrc_0v(14,0)<4;4,0>                      /// $44
;     lsc_store.ugm (M1, 32)  flat[in]:a64  r:d32x4                                /// $45
;     add (M1, 32) in_1v(0,0)<1> in(0,0)<1;1,0> 0x10:ud                            /// $46
;     lsc_store.ugm (M1, 32)  flat[in_1v]:a64  r.512:d32x4                         /// $47
;     ret (M1, 1)                                                                  /// $48
;
; //Platform: XE3P_CRI
; //Build option: "-enableUnsafeCP_DF -autoGRFSelection -wideMulMadOpsEn -enableCoalesceScalarMoves -supportLSCImmScale 0 -samplerHeaderWA -enablePreemption -noStitchExternFunc -emitCrossThreadOffR0Reloc -abortOnSpill 4 -enableBundleCR 3 -freqBasedSpillCost 8 -freqBasedSpillCostFunc 1 -boundsChecking -nopresched -nodpsendreorder -PVCSendWARWA -dumpcommonisa -isaasmToConsole -printHexFloatInAsm -noverifyCISA -enableHalfLSC -partialInt64 -activeThreadsOnlyBarrier -GRFBumpUpNumber 2 "
;==== end of test_clustered_v8_c4 dumps

define spir_kernel void @test_clustered_v8_c4(ptr addrspace(1) %p) {
entry:
  %lid = call i16 @llvm.genx.GenISA.simdLaneId()
  %lid64 = zext i16 %lid to i64
  %in = getelementptr <8 x float>, ptr addrspace(1) %p, i64 %lid64
  %v = load <8 x float>, ptr addrspace(1) %in, align 32
  %r = call <8 x float> @llvm.genx.GenISA.WaveClustered.v8f32(<8 x float> %v, i8 9, i32 4, i32 0)
  store <8 x float> %r, ptr addrspace(1) %in, align 32
  ret void
}

;==== test_clustered_v8_c8: full vISA (DumpVISAASMToConsole, CRI SIMD32)
; .version 4.2
;
; .kernel "test_clustered_v8_c8"
;
; /// VISA Predefined Variables
; // .decl V0 v_type=G v_name=%null
; // .decl V1 v_type=G v_name=%thread_x
; // .decl V2 v_type=G v_name=%thread_y
; // .decl V3 v_type=G v_name=%group_id_x
; // .decl V4 v_type=G v_name=%group_id_y
; // .decl V5 v_type=G v_name=%group_id_z
; // .decl V6 v_type=G v_name=%tsc
; // .decl V7 v_type=G v_name=%r0
; // .decl V8 v_type=G v_name=%arg
; // .decl V9 v_type=G v_name=%retval
; // .decl V10 v_type=G v_name=%sp
; // .decl V11 v_type=G v_name=%fp
; // .decl V12 v_type=G v_name=%hw_id
; // .decl V13 v_type=G v_name=%sr0
; // .decl V14 v_type=G v_name=%cr0
; // .decl V15 v_type=G v_name=%ce0
; // .decl V16 v_type=G v_name=%dbg0
; // .decl V17 v_type=G v_name=%color
; // .decl V18 v_type=G v_name=%impl_arg_buf_ptr
; // .decl V19 v_type=G v_name=%local_id_buf_ptr
; // .decl V20 v_type=G v_name=%msg0
; // .decl V21 v_type=G v_name=%scratchloc
; // .decl V22 v_type=G v_name=%global_timer
; // .decl T0 v_type=T v_name=%slm
; // .decl T1 v_type=T v_name=T1
; // .decl T2 v_type=T v_name=T2
; // .decl T3 v_type=T v_name=TSS
; // .decl T4 v_type=T v_name=%bss
; // .decl T5 v_type=T v_name=%scratch
;
; .decl R0 v_type=G type=d num_elts=16 align=wordx32
; .decl R0_0v v_type=G type=d num_elts=16 align=wordx32 alias=<%r0, 0>
; .decl p v_type=G type=uq num_elts=1 align=qword
; .decl lid v_type=G type=w num_elts=32 align=wordx32
; .decl lid64 v_type=G type=q num_elts=32 align=wordx32
; .decl lid_0v v_type=G type=uw num_elts=32 align=wordx32 alias=<lid, 0>
; .decl in v_type=G type=uq num_elts=32 align=wordx32
; .decl V0032 v_type=G type=uq num_elts=32 align=wordx32
; .decl V0033 v_type=G type=uq num_elts=32 align=wordx32
; .decl V0034 v_type=G type=uq num_elts=32 align=wordx32
; .decl v v_type=G type=f num_elts=256 align=wordx32
; .decl in_0v v_type=G type=uq num_elts=32 align=wordx32
; .decl r v_type=G type=f num_elts=256 align=wordx32
; .decl clusteredSrc v_type=G type=f num_elts=256 align=wordx32
; .decl V0035 v_type=G type=uw num_elts=1 align=word
; .decl clusteredSrc_0v v_type=G type=ud num_elts=256 align=wordx32 alias=<clusteredSrc, 0>
; .decl r_0v v_type=G type=ud num_elts=256 align=wordx32 alias=<r, 0>
; .decl in_1v v_type=G type=uq num_elts=32 align=wordx32
; .decl P1 v_type=P num_elts=32
; .decl S0 v_type=S num_elts=1 v_name=S000
; .decl T6 v_type=T num_elts=1 v_name=T006
; .input p offset=0 size=8
; .kernel_attr Target="3d"
; .kernel_attr SimdSize=32
;
; .function "_main_0"
; _main_0:
;     mov (M1_NM, 8) lid(0,0)<1> 0x76543210:v                                      /// $1
;     add (M1_NM, 8) lid(0,8)<1> lid(0,0)<1;1,0> 0x8:w                             /// $2
;     add (M1_NM, 16) lid(0,16)<1> lid(0,0)<1;1,0> 0x10:w                          /// $3
;     mov (M1, 32) lid64(0,0)<1> lid_0v(0,0)<1;1,0>                                /// $4
;     shl (M1, 32) V0033(0,0)<1> lid64(0,0)<1;1,0> 0x5:ud                          /// $5
;     add (M1, 32) V0034(0,0)<1> p(0,0)<0;1,0> V0033(0,0)<1;1,0>                   /// $6
;     mov (M1, 32) in(0,0)<1> V0034(0,0)<1;1,0>                                    /// $7
;     lsc_load.ugm (M1, 32)  v:d32x4  flat[in]:a64                                 /// $8
;     add (M1, 32) in_0v(0,0)<1> in(0,0)<1;1,0> 0x10:ud                            /// $9
;     lsc_load.ugm (M1, 32)  v.512:d32x4  flat[in_0v]:a64                          /// $10
;     setp (M1_NM, 32) P1 0x0:ud                                                   /// $11
;     cmp.eq (M1, 32) P1 V0035(0,0)<0;1,0> V0035(0,0)<0;1,0>                       /// $12
;     (P1) sel (M1_NM, 32) clusteredSrc(0,0)<1> v(0,0)<1;1,0> 0x0:f                /// $13
;     (P1) sel (M1_NM, 32) clusteredSrc(2,0)<1> v(2,0)<1;1,0> 0x0:f                /// $14
;     (P1) sel (M1_NM, 32) clusteredSrc(4,0)<1> v(4,0)<1;1,0> 0x0:f                /// $15
;     (P1) sel (M1_NM, 32) clusteredSrc(6,0)<1> v(6,0)<1;1,0> 0x0:f                /// $16
;     (P1) sel (M1_NM, 32) clusteredSrc(8,0)<1> v(8,0)<1;1,0> 0x0:f                /// $17
;     (P1) sel (M1_NM, 32) clusteredSrc(10,0)<1> v(10,0)<1;1,0> 0x0:f              /// $18
;     (P1) sel (M1_NM, 32) clusteredSrc(12,0)<1> v(12,0)<1;1,0> 0x0:f              /// $19
;     (P1) sel (M1_NM, 32) clusteredSrc(14,0)<1> v(14,0)<1;1,0> 0x0:f              /// $20
;     add (M1_NM, 16) clusteredSrc(0,0)<1> clusteredSrc(0,1)<2;1,0> clusteredSrc(0,0)<2;1,0> /// $21
;     add (M1_NM, 16) clusteredSrc(1,0)<1> clusteredSrc(2,1)<2;1,0> clusteredSrc(2,0)<2;1,0> /// $22
;     add (M1_NM, 16) clusteredSrc(2,0)<1> clusteredSrc(4,1)<2;1,0> clusteredSrc(4,0)<2;1,0> /// $23
;     add (M1_NM, 16) clusteredSrc(3,0)<1> clusteredSrc(6,1)<2;1,0> clusteredSrc(6,0)<2;1,0> /// $24
;     add (M1_NM, 16) clusteredSrc(4,0)<1> clusteredSrc(8,1)<2;1,0> clusteredSrc(8,0)<2;1,0> /// $25
;     add (M1_NM, 16) clusteredSrc(5,0)<1> clusteredSrc(10,1)<2;1,0> clusteredSrc(10,0)<2;1,0> /// $26
;     add (M1_NM, 16) clusteredSrc(6,0)<1> clusteredSrc(12,1)<2;1,0> clusteredSrc(12,0)<2;1,0> /// $27
;     add (M1_NM, 16) clusteredSrc(7,0)<1> clusteredSrc(14,1)<2;1,0> clusteredSrc(14,0)<2;1,0> /// $28
;     add (M1_NM, 16) clusteredSrc(0,0)<1> clusteredSrc(0,1)<2;1,0> clusteredSrc(0,0)<2;1,0> /// $29
;     add (M1_NM, 16) clusteredSrc(1,0)<1> clusteredSrc(2,1)<2;1,0> clusteredSrc(2,0)<2;1,0> /// $30
;     add (M1_NM, 16) clusteredSrc(2,0)<1> clusteredSrc(4,1)<2;1,0> clusteredSrc(4,0)<2;1,0> /// $31
;     add (M1_NM, 16) clusteredSrc(3,0)<1> clusteredSrc(6,1)<2;1,0> clusteredSrc(6,0)<2;1,0> /// $32
;     add (M1_NM, 16) clusteredSrc(0,0)<1> clusteredSrc(0,1)<2;1,0> clusteredSrc(0,0)<2;1,0> /// $33
;     add (M1_NM, 16) clusteredSrc(1,0)<1> clusteredSrc(2,1)<2;1,0> clusteredSrc(2,0)<2;1,0> /// $34
;     mov (M1, 32) r_0v(0,0)<1> clusteredSrc_0v(0,0)<1;8,0>                        /// $35
;     mov (M1, 32) r_0v(2,0)<1> clusteredSrc_0v(0,4)<1;8,0>                        /// $36
;     mov (M1, 32) r_0v(4,0)<1> clusteredSrc_0v(0,8)<1;8,0>                        /// $37
;     mov (M1, 32) r_0v(6,0)<1> clusteredSrc_0v(0,12)<1;8,0>                       /// $38
;     mov (M1, 32) r_0v(8,0)<1> clusteredSrc_0v(1,0)<1;8,0>                        /// $39
;     mov (M1, 32) r_0v(10,0)<1> clusteredSrc_0v(1,4)<1;8,0>                       /// $40
;     mov (M1, 32) r_0v(12,0)<1> clusteredSrc_0v(1,8)<1;8,0>                       /// $41
;     mov (M1, 32) r_0v(14,0)<1> clusteredSrc_0v(1,12)<1;8,0>                      /// $42
;     lsc_store.ugm (M1, 32)  flat[in]:a64  r:d32x4                                /// $43
;     add (M1, 32) in_1v(0,0)<1> in(0,0)<1;1,0> 0x10:ud                            /// $44
;     lsc_store.ugm (M1, 32)  flat[in_1v]:a64  r.512:d32x4                         /// $45
;     ret (M1, 1)                                                                  /// $46
;
; //Platform: XE3P_CRI
; //Build option: "-enableUnsafeCP_DF -autoGRFSelection -wideMulMadOpsEn -enableCoalesceScalarMoves -supportLSCImmScale 0 -samplerHeaderWA -enablePreemption -noStitchExternFunc -emitCrossThreadOffR0Reloc -abortOnSpill 4 -enableBundleCR 3 -freqBasedSpillCost 8 -freqBasedSpillCostFunc 1 -boundsChecking -nopresched -nodpsendreorder -PVCSendWARWA -dumpcommonisa -isaasmToConsole -printHexFloatInAsm -noverifyCISA -enableHalfLSC -partialInt64 -activeThreadsOnlyBarrier -GRFBumpUpNumber 2 "
;==== end of test_clustered_v8_c8 dumps

define spir_kernel void @test_clustered_v8_c8(ptr addrspace(1) %p) {
entry:
  %lid = call i16 @llvm.genx.GenISA.simdLaneId()
  %lid64 = zext i16 %lid to i64
  %in = getelementptr <8 x float>, ptr addrspace(1) %p, i64 %lid64
  %v = load <8 x float>, ptr addrspace(1) %in, align 32
  %r = call <8 x float> @llvm.genx.GenISA.WaveClustered.v8f32(<8 x float> %v, i8 9, i32 8, i32 0)
  store <8 x float> %r, ptr addrspace(1) %in, align 32
  ret void
}

declare i16 @llvm.genx.GenISA.simdLaneId()
declare <8 x float> @llvm.genx.GenISA.WaveClustered.v8f32(<8 x float>, i8, i32, i32)

!igc.functions = !{!0, !3}
!0 = !{ptr @test_clustered_v8_c4, !1}
!1 = !{!2}
!2 = !{!"function_type", i32 0}
!3 = !{ptr @test_clustered_v8_c8, !1}
!IGCMetadata = !{!4}
!4 = !{!"ModuleMD", !5}
!5 = !{!"FuncMD", !6, !7, !8, !9}
!6 = !{!"FuncMDMap[0]", ptr @test_clustered_v8_c4}
!7 = !{!"FuncMDValue[0]", !10}
!8 = !{!"FuncMDMap[1]", ptr @test_clustered_v8_c8}
!9 = !{!"FuncMDValue[1]", !10}
!10 = !{!"resAllocMD", !11}
!11 = !{!"argAllocMDList", !12}
!12 = !{!"argAllocMDListVec[0]", !13}
!13 = !{!"type", i32 0}
