/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#ifndef LIB_GENXCODEGEN_GENXLIVERANGES_H
#define LIB_GENXCODEGEN_GENXLIVERANGES_H

#include "FunctionGroup.h"

namespace llvm {
class GenXGroupBaling;
class GenXLiveness;

// GenXLiveRanges : builds the live ranges in GenXLiveness. See
// GenXLiveRanges.cpp.
class GenXLiveRanges : public FGPassImplInterface,
                       public IDMixin<GenXLiveRanges> {
  FunctionGroup *FG = nullptr;
  GenXGroupBaling *Baling = nullptr;
  GenXLiveness *Liveness = nullptr;

public:
  explicit GenXLiveRanges() {}
  static StringRef getPassName() { return "GenX live ranges analysis"; }
  static void getAnalysisUsage(AnalysisUsage &AU);
  bool runOnFunctionGroup(FunctionGroup &FG) override;

private:
  void buildLiveRanges();

  bool isPredefinedVariable(Value *) const;
};
// It fills GenXLiveness, so it must run whenever it is scheduled.
template <> struct FGRunsAsPass<GenXLiveRanges> : std::true_type {};

void initializeGenXLiveRangesWrapperPass(PassRegistry &);
using GenXLiveRangesWrapper = FunctionGroupWrapperPass<GenXLiveRanges>;
} // namespace llvm

#endif // LIB_GENXCODEGEN_GENXLIVERANGES_H
