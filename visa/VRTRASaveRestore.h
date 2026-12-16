/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

// Saving and restoring the kernel state that GRF RA changes, so that RA can
// roll back remat, splitting and spill code done for a GRF count after VRT
// moves the kernel to a larger GRF count.

#ifndef VRT_RA_SAVE_RESTORE_H
#define VRT_RA_SAVE_RESTORE_H

#include "BuildIR.h"
#include "GraphColor.h"
#include "PointsToAnalysis.h"
#include "VarSplit.h"

#include <string>
#include <unordered_map>
#include <unordered_set>
#include <utility>
#include <vector>

namespace vISA {

struct GlobalRA::RARollbackState {
  // Whether RA rolls back on a GRF bump, see canRollbackOnGRFBump().
  bool enabled = false;
  // Whether a state was saved.
  bool valid = false;
  // GRF count that the saved state, or the last restore of it, was for.
  unsigned numGRF = 0;
  // -stressRARollback: roll back once after the first spill code insertion.
  bool stressPending = false;
  bool stressDone = false;
  unsigned numBBs = 0;
  // Instruction list of each BB. Instructions and operands come from the
  // kernel's memory pool and are not freed when they are erased from a BB, so
  // the saved pointers stay valid.
  std::vector<std::pair<G4_BB *, std::vector<G4_INST *>>> bbInsts;
  // Operands of each saved instruction. Remat, splitting and spill code
  // insertion replace operand pointers (setDest/setSrc) and do not edit
  // existing operands in place.
  struct InstOperands {
    G4_INST *inst;
    G4_DstRegRegion *dst;
    G4_Predicate *pred;
    G4_CondMod *condMod;
    unsigned options;
    unsigned firstSrc; // index of the first source in srcs
  };
  std::vector<InstOperands> insts;
  std::vector<G4_Operand *> srcs;
  // Back pointer of each operand. It is usually the instruction that has the
  // operand, but an operand that several instructions share points to only
  // one of them, and spill code may point it to a new instruction.
  std::vector<std::pair<G4_Operand *, G4_INST *>> opndInsts;
  // Declares, plus the per-declare state that spill code insertion changes.
  // New declares get new ids, so stale RA vars entries are never reused.
  struct DclState {
    bool spilled;
    bool liveOut;
    unsigned disp;
  };
  DECLARE_LIST declares;
  std::vector<DclState> dcls; // parallel to declares
  std::unordered_map<G4_Declare *, SplitResults> splitResults;
  std::unordered_set<G4_BB *> bbsWithSpillCode;
  std::unordered_set<G4_INST *> euFusionNoMaskWAInsts;
  std::unordered_set<G4_Declare *> scalarSpills;
  std::unordered_set<G4_INST *> dontRemat;
  PointsToAnalysis::State pointsTo;
  IR_Builder::SpillVarState builderVars;
  uint32_t nextSpillOffset = 0;
  uint32_t scratchOffset = 0;
  bool avoidRetry = false;
  // printRollbackCheckState() at save time, if checkRollback().
  std::string checkText;
};

} // namespace vISA

#endif // VRT_RA_SAVE_RESTORE_H
