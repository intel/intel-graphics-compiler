/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#include "VRTRASaveRestore.h"
#include "FlowGraph.h"

#include <algorithm>
#include <cctype>
#include <fstream>
#include <iostream>
#include <sstream>

using namespace vISA;

PointsToAnalysis::State PointsToAnalysis::saveState() const {
  State state;
  state.numBBs = numBBs;
  state.numAddrs = numAddrs;
  state.indirectUses.assign(indirectUses.get(), indirectUses.get() + numBBs);
  state.pointsToSets = pointsToSets;
  state.addrExpSets = addrExpSets;
  state.addrPointsToSetIndex = addrPointsToSetIndex;
  state.regVars = regVars;
  return state;
}

void PointsToAnalysis::restoreState(const State &state) {
  numBBs = state.numBBs;
  numAddrs = state.numAddrs;
  indirectUses = std::make_unique<REGVAR_VECTOR[]>(numBBs);
  std::copy(state.indirectUses.begin(), state.indirectUses.end(),
            indirectUses.get());
  pointsToSets = state.pointsToSets;
  addrExpSets = state.addrExpSets;
  addrPointsToSetIndex = state.addrPointsToSetIndex;
  regVars = state.regVars;
}

void PointsToAnalysis::printState(std::ostream &os) const {
  auto printVars = [&os](const REGVAR_VECTOR &vars) {
    for (const pointInfo &pt : vars)
      os << " " << pt.var->getName() << "+" << (unsigned)pt.off;
    os << "\n";
  };
  os << "numBBs=" << numBBs << " numAddrs=" << numAddrs << "\n";
  for (unsigned i = 0; i < numBBs; ++i) {
    os << "indirect uses BB" << i << ":";
    printVars(indirectUses[i]);
  }
  // regVars is ordered by pointer, which doesn't change between a save and a
  // restore.
  for (const auto &[var, idx] : regVars) {
    os << "addr " << var->getName() << " id=" << idx;
    if (idx < addrPointsToSetIndex.size())
      os << " set=" << addrPointsToSetIndex[idx];
    os << "\n";
  }
  for (size_t i = 0; i < pointsToSets.size(); ++i) {
    os << "set " << i << ":";
    printVars(pointsToSets[i]);
  }
  for (size_t i = 0; i < addrExpSets.size(); ++i) {
    os << "addr exps " << i << ":";
    for (const addrExpInfo &exp : addrExpSets[i])
      os << " addrof(" << exp.exp->getRegVar()->getName() << ")+"
         << exp.exp->getOffset() << "/" << (unsigned)exp.off;
    os << "\n";
  }
}

// Debug builds check every rollback. Other builds check the rollback that
// -stressRARollback forces.
bool GlobalRA::checkRollback() const {
#ifdef _DEBUG
  return true;
#else
  return builder.getOption(vISA_StressRARollback);
#endif
}

// Remove lexical ids ("&N:") from printed IR, as RA renumbers instructions
// when it inserts new ones.
static std::string stripLexicalIds(const std::string &text) {
  std::string result;
  result.reserve(text.size());
  auto isDigit = [](char c) { return std::isdigit((unsigned char)c) != 0; };
  for (size_t i = 0; i < text.size(); ++i) {
    if (text[i] == '&' && i + 1 < text.size() && isDigit(text[i + 1])) {
      size_t j = i + 1;
      while (j < text.size() && isDigit(text[j]))
        ++j;
      if (j < text.size() && text[j] == ':') {
        i = j; // drop "&N:"
        continue;
      }
    }
    result += text[i];
  }
  return result;
}

// Print everything that restoreRollbackState() restores, plus RA state that
// is not restored because RA must not change it after the save. Comparing the
// text printed at save time with the text printed after a restore checks both.
// State that RA recomputes in every iteration (liveness, interference, local
// split and bank conflict info) is not printed.
std::string GlobalRA::printRollbackCheckState() const {
  std::ostringstream os;
  os << "== IR\n";
  kernel.fg.print(os);

  // Instructions are printed as their BB id and index in the BB.
  std::unordered_map<const G4_INST *, std::pair<unsigned, unsigned>> instPos;
  for (G4_BB *bb : kernel.fg) {
    unsigned idx = 0;
    for (G4_INST *inst : *bb)
      instPos[inst] = {bb->getId(), idx++};
  }
  auto printInst = [&](const G4_INST *inst) {
    if (!inst) {
      os << " null";
      return;
    }
    auto it = instPos.find(inst);
    if (it == instPos.end())
      os << " detached";
    else
      os << " BB" << it->second.first << "." << it->second.second;
  };

  // Operands whose back pointer is not their instruction, and instructions
  // that need post-RA work.
  os << "== instructions\n";
  for (G4_BB *bb : kernel.fg) {
    for (G4_INST *inst : *bb) {
      auto printLink = [&](const G4_Operand *opnd, const char *what, int i) {
        if (!opnd || opnd->getInst() == inst)
          return;
        printInst(inst);
        os << " " << what;
        if (i >= 0)
          os << i;
        os << " links to";
        printInst(opnd->getInst());
        os << "\n";
      };
      printLink(inst->getDst(), "dst", -1);
      for (int i = 0, n = inst->getNumSrc(); i < n; ++i)
        printLink(inst->getSrc(i), "src", i);
      printLink(inst->getPredicate(), "predicate", -1);
      printLink(inst->getCondMod(), "condMod", -1);
      if (inst->getNeedPostRA()) {
        printInst(inst);
        os << " needPostRA\n";
      }
    }
  }
  // Prints a set of instructions in a fixed order.
  auto printInsts = [&](const char *name,
                        const std::unordered_set<G4_INST *> &insts) {
    std::vector<std::string> items;
    for (const G4_INST *inst : insts) {
      std::ostringstream item;
      auto it = instPos.find(inst);
      if (it == instPos.end())
        item << "detached";
      else
        item << "BB" << it->second.first << "." << it->second.second;
      items.push_back(item.str());
    }
    std::sort(items.begin(), items.end());
    os << name << ":";
    for (const std::string &item : items)
      os << " " << item;
    os << "\n";
  };
  auto printDcl = [&](const G4_Declare *dcl) {
    if (dcl)
      os << " " << dcl->getName();
    else
      os << " null";
  };

  os << "== declares\n";
  for (const G4_Declare *dcl : kernel.Declares) {
    os << dcl->getName() << " id=" << dcl->getDeclId()
       << " bytes=" << dcl->getByteSize() << " type=" << (int)dcl->getElemType()
       << " file=" << (int)dcl->getRegFile();
    if (const G4_Declare *alias = dcl->getAliasDeclare())
      os << " alias=" << alias->getName() << "+" << dcl->getAliasOffset();
    os << " align=" << (int)dcl->getSubRegAlign()
       << (dcl->isEvenAlign() ? " even" : "")
       << (dcl->isSpilled() ? " spilled" : "") << (dcl->isInput() ? " in" : "")
       << (dcl->isOutput() ? " out" : "")
       << (dcl->isDoNotSpill() ? " doNotSpill" : "")
       << (dcl->getAddressed() ? " addressed" : "");
    const G4_RegVar *var = dcl->getRegVar();
    os << " disp=" << var->getDisp();
    if (const G4_VarBase *phy = var->getPhyReg()) {
      if (phy->isGreg())
        os << " phy=r" << phy->asGreg()->getRegNum();
      else if (phy->isAreg())
        os << " phy=arf" << (int)phy->asAreg()->getArchRegType();
      else
        os << " phy=other";
      os << "." << var->getPhyRegOff();
    }
    if (dcl->getDeclId() < vars.size())
      os << " raAlign=" << (int)getSubRegAlign(dcl)
         << " augAlign=" << getAugAlign(dcl);
    os << "\n";
  }

  os << "== GlobalRA\n";
  std::vector<std::string> items;
  for (const auto &[dcl, result] : splitResults) {
    std::ostringstream item;
    item << dcl->getName() << " orig=";
    item << (result.origDcl ? result.origDcl->getName() : "null") << " ";
    std::vector<std::string> insts;
    for (const auto &[bb, bbInsts] : result.insts) {
      for (const G4_INST *inst : bbInsts) {
        auto it = instPos.find(inst);
        std::ostringstream pos;
        pos << "BB" << bb->getId() << ":";
        if (it == instPos.end())
          pos << "detached";
        else
          pos << it->second.first << "." << it->second.second;
        insts.push_back(pos.str());
      }
    }
    std::sort(insts.begin(), insts.end());
    for (const std::string &pos : insts)
      item << " " << pos;
    items.push_back(item.str());
  }
  std::sort(items.begin(), items.end());
  for (const std::string &item : items)
    os << "splitResults " << item << "\n";

  std::vector<unsigned> bbIds;
  for (const G4_BB *bb : BBsWithSpillCode)
    bbIds.push_back(bb->getId());
  std::sort(bbIds.begin(), bbIds.end());
  os << "BBsWithSpillCode:";
  for (unsigned id : bbIds)
    os << " BB" << id;
  os << "\n";

  printInsts("EUFusionNoMaskWAInsts", EUFusionNoMaskWAInsts);
  printInsts("dontRemat", dontRemat);

  std::vector<std::string> names;
  for (const G4_Declare *dcl : scalarSpills)
    names.push_back(dcl->getName());
  std::sort(names.begin(), names.end());
  os << "scalarSpills:";
  for (const std::string &name : names)
    os << " " << name;
  os << "\n";

  os << "nextSpillOffset=" << nextSpillOffset
     << " scratchOffset=" << scratchOffset;
  if (auto jitInfo = builder.getJitInfo())
    os << " avoidRetry=" << jitInfo->avoidRetry;
  os << "\n";

  IR_Builder::SpillVarState spillVars = builder.saveSpillVarState();
  os << "builder spill vars:";
  printDcl(spillVars.spillFillHeader);
  printDcl(spillVars.scatterSpillBaseAddress);
  printDcl(spillVars.scatterSpillAddress);
  printDcl(spillVars.oldA0Dot2Temp);
  printDcl(spillVars.scratchSurfaceOffset);
  printDcl(spillVars.scratchSurfaceEff64b);
  printInst(spillVars.instSSO);
  os << "\n";

  os << "== points-to\n";
  pointsToAnalysis.printState(os);

  return stripLexicalIds(os.str());
}

// Print the first line where two printRollbackCheckState() texts differ.
static void printFirstDifference(const std::string &saved,
                                 const std::string &restored,
                                 std::ostream &os) {
  std::istringstream savedIn(saved), restoredIn(restored);
  std::string savedLine, restoredLine;
  for (unsigned line = 1;; ++line) {
    bool hasSaved = (bool)std::getline(savedIn, savedLine);
    bool hasRestored = (bool)std::getline(restoredIn, restoredLine);
    if (!hasSaved && !hasRestored)
      return;
    if (hasSaved != hasRestored || savedLine != restoredLine) {
      os << "  first difference at line " << line << ":\n"
         << "    saved:    " << (hasSaved ? savedLine : "<end>") << "\n"
         << "    restored: " << (hasRestored ? restoredLine : "<end>") << "\n";
      return;
    }
  }
}

bool GlobalRA::canRollbackOnGRFBump(bool hasStackCall) const {
  // Only VRT changes the GRF count once RA has started. Stack calls,
  // incremental RA and hybrid RA with spill keep state that the rollback does
  // not save. Forced spills are a debug option for the first iteration.
  return builder.getOption(vISA_RollbackOnGRFBump) &&
         kernel.useAutoGRFSelection() && !hasStackCall && !incRA.isEnabled() &&
         !useHybridRAwithSpill && !builder.getOption(vISA_ForceSpills);
}

// Called when GRF coloring fails. Save the kernel before remat, splitting and
// spill code change it for the current GRF count, if the GRF count can still
// grow. Some bumps ignore the VRT step limit, so only the largest GRF count
// rules out a bump. A fail safe iteration is the last one, so it has nothing
// to roll back to.
// Returns true if saving the state added BBs to the CFG. The liveness, RPE and
// coloring of the current iteration don't cover those BBs, so the caller must
// redo the iteration before anything indexes them by BB id.
bool GlobalRA::saveStateForRollback(RARollbackState &rollback,
                                    unsigned iterationNo, bool reserveSpillReg,
                                    bool fastCompile) {
  if (!rollback.enabled || rollback.valid || iterationNo != 0 ||
      reserveSpillReg || kernel.getNumRegTotal() >= kernel.grfMode.getMaxGRF())
    return false;
  bool addedBBs = saveRollbackState(rollback, fastCompile);
  rollback.numGRF = kernel.getNumRegTotal();
  RA_TRACE(std::cout << "\t--saved RA state for rollback at " << rollback.numGRF
                     << " GRFs\n");
  return addedBBs;
}

// Called at the start of each RA iteration. If VRT moved the kernel to a
// larger GRF count since the state was saved, restore the state and reset the
// RA loop state, so that RA restarts from iteration 0 at the new GRF count.
void GlobalRA::restoreStateOnGRFBump(
    RARollbackState &rollback, unsigned &iterationNo,
    unsigned &failSafeRAIteration, unsigned initialFailSafeRAIteration,
    uint32_t &GRFSpillFillCount, uint32_t &spillSize, bool &rematDone,
    bool &alignedScalarSplitDone, bool &loadSplitTryDone,
    bool &enableSpillSpaceCompression, VarSplit &splitPass) {
  // Each restore needs a larger GRF count (apart from the one stress
  // restore), so this can't loop forever.
  if (!rollback.valid ||
      (kernel.getNumRegTotal() <= rollback.numGRF && !rollback.stressPending))
    return;
  rollback.stressPending = false;
  restoreRollbackState(rollback);
  RA_TRACE(std::cout << "--rolled back RA changes made for " << rollback.numGRF
                     << " GRFs, restarting RA with " << kernel.getNumRegTotal()
                     << " GRFs\n");
  rollback.numGRF = kernel.getNumRegTotal();
  iterationNo = 0;
  // A spill iteration may have pushed fail safe RA out by one iteration. The
  // restarted RA counts iterations from 0 again, so start from the initial
  // value, as RA run directly at the new GRF count would.
  failSafeRAIteration = initialFailSafeRAIteration;
  GRFSpillFillCount = 0;
  spillSize = 0;
  rematDone = false;
  alignedScalarSplitDone = false;
  loadSplitTryDone = false;
  // insertSpillCode() replaces this flag with its decision in iteration 0, so
  // reset it for the restarted iteration 0 to decide again.
  enableSpillSpaceCompression = builder.getOption(vISA_SpillSpaceCompression);
  splitPass.didGlobalSplit = false;
}

// Called after spill code insertion. -stressRARollback rolls back once, after
// the first spill code insertion, even without a GRF bump.
void GlobalRA::requestStressRollback(RARollbackState &rollback) {
  if (rollback.valid && !rollback.stressDone &&
      builder.getOption(vISA_StressRARollback)) {
    rollback.stressPending = true;
    rollback.stressDone = true;
  }
}

// Returns true if adding loop preheaders added BBs to the CFG.
bool GlobalRA::saveRollbackState(RARollbackState &state, bool fastCompile) {
  // splitOnSpill() may add loop preheaders, which changes the CFG. Add them
  // now, as splitOnSpill() would, so that the CFG doesn't change after the
  // state is saved. regAlloc() adds preheaders before RA starts, but this call
  // can still add BBs, for example after flag spill code recomputed the loops.
  const unsigned numBBsBefore = kernel.fg.getNumBB();
  if (splitOnSpillEnabled(fastCompile)) {
    kernel.fg.getLoops().computePreheaders();
    pointsToAnalysis.resizeNumBBs(kernel.fg.getNumBB());
  }

  state.bbInsts.clear();
  state.insts.clear();
  state.srcs.clear();
  state.opndInsts.clear();
  auto saveOpndInst = [&state](G4_Operand *opnd) {
    if (opnd)
      state.opndInsts.emplace_back(opnd, opnd->getInst());
  };
  for (G4_BB *bb : kernel.fg) {
    state.bbInsts.emplace_back(bb,
                               std::vector<G4_INST *>(bb->begin(), bb->end()));
    for (G4_INST *inst : *bb) {
      state.insts.push_back({inst, inst->getDst(), inst->getPredicate(),
                             inst->getCondMod(), inst->getOption(),
                             (unsigned)state.srcs.size()});
      saveOpndInst(inst->getDst());
      saveOpndInst(inst->getPredicate());
      saveOpndInst(inst->getCondMod());
      for (int i = 0, n = inst->getNumSrc(); i < n; ++i) {
        state.srcs.push_back(inst->getSrc(i));
        saveOpndInst(inst->getSrc(i));
      }
    }
  }
  state.numBBs = kernel.fg.getNumBB();

  state.declares = kernel.Declares;
  state.dcls.clear();
  state.dcls.reserve(kernel.Declares.size());
  for (G4_Declare *dcl : kernel.Declares)
    state.dcls.push_back(
        {dcl->isSpilled(), dcl->isOutput(), dcl->getRegVar()->getDisp()});

  state.splitResults = splitResults;
  state.bbsWithSpillCode = BBsWithSpillCode;
  state.euFusionNoMaskWAInsts = EUFusionNoMaskWAInsts;
  state.scalarSpills = scalarSpills;
  state.dontRemat = dontRemat;
  state.pointsTo = pointsToAnalysis.saveState();
  state.builderVars = builder.saveSpillVarState();
  state.nextSpillOffset = nextSpillOffset;
  state.scratchOffset = scratchOffset;
  if (auto jitInfo = builder.getJitInfo())
    state.avoidRetry = jitInfo->avoidRetry;
  if (checkRollback())
    state.checkText = printRollbackCheckState();
  state.valid = true;
  return kernel.fg.getNumBB() != numBBsBefore;
}

void GlobalRA::restoreRollbackState(const RARollbackState &state) {
  vISA_ASSERT(state.valid, "no saved RA rollback state");
  vISA_ASSERT(kernel.fg.getNumBB() == state.numBBs,
              "CFG changed after the RA rollback state was saved");

  for (const auto &[bb, insts] : state.bbInsts) {
    INST_LIST &instList = bb->getInstList();
    instList.clear();
    instList.insert(instList.end(), insts.begin(), insts.end());
  }
  for (const auto &saved : state.insts) {
    G4_INST *inst = saved.inst;
    if (inst->getDst() != saved.dst)
      inst->setDest(saved.dst);
    for (int i = 0, n = inst->getNumSrc(); i < n; ++i) {
      G4_Operand *src = state.srcs[saved.firstSrc + i];
      if (inst->getSrc(i) != src)
        inst->setSrc(src, i);
    }
    if (inst->getPredicate() != saved.pred)
      inst->setPredicate(saved.pred);
    if (inst->getCondMod() != saved.condMod)
      inst->setCondMod(saved.condMod);
    if (inst->getOption() != saved.options)
      inst->setOptions(saved.options);
  }
  // Setting operands above changes back pointers, so restore them after all
  // operands are set.
  for (const auto &[opnd, inst] : state.opndInsts) {
    if (opnd->getInst() != inst)
      opnd->setInst(inst);
  }

  kernel.Declares = state.declares;
  for (size_t i = 0, e = state.declares.size(); i != e; ++i) {
    G4_Declare *dcl = state.declares[i];
    const auto &saved = state.dcls[i];
    // An alias reads the spill flag of its root declare.
    if (!dcl->getAliasDeclare() && dcl->isSpilled() != saved.spilled) {
      if (saved.spilled)
        dcl->setSpillFlag();
      else
        dcl->resetSpillFlag();
    }
    if (dcl->isOutput() != saved.liveOut) {
      if (saved.liveOut)
        dcl->setLiveOut();
      else
        dcl->resetLiveOut();
    }
    dcl->getRegVar()->setDisp(saved.disp);
  }

  splitResults = state.splitResults;
  BBsWithSpillCode = state.bbsWithSpillCode;
  for (G4_INST *inst : EUFusionNoMaskWAInsts) {
    if (!state.euFusionNoMaskWAInsts.count(inst))
      inst->setNeedPostRA(false);
  }
  EUFusionNoMaskWAInsts = state.euFusionNoMaskWAInsts;
  scalarSpills = state.scalarSpills;
  dontRemat = state.dontRemat;
  pointsToAnalysis.restoreState(state.pointsTo);
  builder.restoreSpillVarState(state.builderVars);
  nextSpillOffset = state.nextSpillOffset;
  scratchOffset = state.scratchOffset;
  if (auto jitInfo = builder.getJitInfo())
    jitInfo->avoidRetry = state.avoidRetry;
  if (builder.getFreqInfoManager().isFreqBasedSpillSelectionEnabled())
    builder.getFreqInfoManager().initGRFSpillFillFreq();

  if (!state.checkText.empty()) {
    std::string checkText = printRollbackCheckState();
    bool same = checkText == state.checkText;
    if (builder.getOption(vISA_StressRARollback))
      std::cerr << "--RA rollback check (" << kernel.getName()
                << "): " << (same ? "match" : "MISMATCH") << "\n";
    if (!same) {
      std::cerr << "RA rollback did not restore the state saved for "
                << kernel.getName() << "\n";
      printFirstDifference(state.checkText, checkText, std::cerr);
#ifndef DLL_MODE
      std::ofstream("ra_rollback_saved.txt") << state.checkText;
      std::ofstream("ra_rollback_restored.txt") << checkText;
      std::cerr << "  full state written to ra_rollback_saved.txt and "
                   "ra_rollback_restored.txt\n";
#endif
    }
    vISA_ASSERT(same, "RA rollback did not restore the saved kernel state");
  }
}
