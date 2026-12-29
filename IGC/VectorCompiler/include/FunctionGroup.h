/*========================== begin_copyright_notice ============================

Copyright (C) 2017-2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

//
/// FunctionGroup
/// -------------
///
/// FunctionGroup is a generic mechanism for maintaining a group of Functions.
///
/// FunctionGroupAnalysis is a Module analysis that maintains all the
/// FunctionGroups in the Module. It is up to some other pass to use
/// FunctionGroupAnalysis to create and populate the FunctionGroups, and thus
/// attach some semantics to what a FunctionGroup represents.
///
/// FunctionGroupPass is a type of pass (with associated pass manager) that
/// runs a pass instance per FunctionGroup.
///
/// This file is currently in lib/Target/GenX, as that is the only place it
/// is used. It could be moved somewhere more general.
///
//===----------------------------------------------------------------------===//
#ifndef LIB_GENXCODEGEN_FUNCTIONGROUP_H
#define LIB_GENXCODEGEN_FUNCTIONGROUP_H

#include "vc/Support/BackendConfig.h"
#include "vc/Utils/GenX/KernelInfo.h"

#include <llvm/ADT/SetVector.h>
#include <llvm/ADT/SmallPtrSet.h>
#include <llvm/ADT/SmallVector.h>
#include <llvm/CodeGen/TargetPassConfig.h>
#include <llvm/Config/abi-breaking.h>
#include <llvm/Config/llvm-config.h>
#include <llvm/IR/Module.h>
#include <llvm/IR/PassManager.h>
#include <llvm/IR/ValueHandle.h>
#include <llvm/Pass.h>
#include <llvm/Support/ErrorHandling.h>
#include <llvm/Support/TypeName.h>
#include <llvm/Target/TargetMachine.h>

#include "Probe/Assertion.h"

#include <functional>
#include <map>
#include <string>
#include <type_traits>
#include <unordered_map>
#include <unordered_set>

namespace llvm {

class FunctionGroup;
class FunctionGroupAnalysis;
class LLVMContext;
class PMStack;

ModulePass *createGenXGroupPrinterPass(raw_ostream &O,
                                       const std::string &Banner);

namespace genx {
namespace fg {
inline bool isGroupHead(const Function &F) { return vc::isKernel(&F); }
inline bool isSubGroupHead(const Function &F) {
  return vc::requiresStackCall(F);
}
inline bool isHead(const Function &F) {
  return isGroupHead(F) || isSubGroupHead(F);
}
} // namespace fg
} // namespace genx

//----------------------------------------------------------------------
// FunctionGroupFunctionVH : handle to a Function of a FunctionGroup. Deleting
// the Function is an error, unless the FunctionGroupAnalysis allows it, which
// then becomes stale.
class FunctionGroupFunctionVH {
  class Handle final : public CallbackVH {
    FunctionGroup *FG;
    void deleted() override;

  public:
    Handle(Function *F, FunctionGroup *FG) : CallbackVH(F), FG(FG) {}
    using CallbackVH::setValPtr;
    Function *get() const { return cast_or_null<Function>(getValPtr()); }
  };
  Handle H;

  Function *get() const {
    Function *F = H.get();
    IGC_ASSERT_MESSAGE(F, "Function of a stale FunctionGroup");
    return F;
  }

public:
  FunctionGroupFunctionVH(Function *F, FunctionGroup *FG) : H(F, FG) {}
  FunctionGroupFunctionVH(const FunctionGroupFunctionVH &) = default;
  FunctionGroupFunctionVH(FunctionGroupFunctionVH &&) = default;
  FunctionGroupFunctionVH &operator=(const FunctionGroupFunctionVH &) = default;
  FunctionGroupFunctionVH &operator=(FunctionGroupFunctionVH &&) = default;
  FunctionGroupFunctionVH &operator=(Function *F) {
    H.setValPtr(F);
    return *this;
  }
  operator Function *() const { return get(); }
  Function *operator->() const { return get(); }
  Function &operator*() const { return *get(); }
};

template <> struct simplify_type<FunctionGroupFunctionVH> {
  using SimpleType = Function *;
  static SimpleType getSimplifiedValue(const FunctionGroupFunctionVH &VH) {
    return VH;
  }
};
template <> struct simplify_type<const FunctionGroupFunctionVH> {
  using SimpleType = Function *;
  static SimpleType getSimplifiedValue(const FunctionGroupFunctionVH &VH) {
    return VH;
  }
};

//----------------------------------------------------------------------
// FunctionGroup : a group of Functions
//
class FunctionGroup {
  FunctionGroupAnalysis *FGA = nullptr;
  // Vector of Functions in the FunctionGroup. Element 0 is the head.
  // The handles spot when a Function in the group gets destroyed too early.
  SmallVector<FunctionGroupFunctionVH, 8> Functions;
  // FunctionGroup can call the head function of another FunctionGroups with
  // SUBGROUP type.
  SetVector<const FunctionGroup *> Subgroups;
  // Creation order in the FunctionGroupAnalysis, unique unlike the head name.
  unsigned Index;

public:
  FunctionGroup(FunctionGroupAnalysis *FGA, unsigned Index)
      : FGA(FGA), Index(Index) {}
  FunctionGroupAnalysis *getParent() const { return FGA; }
  unsigned getIndex() const { return Index; }
  // push_back : push a Function into the group. The first time this is done,
  // the Function is the head Function.
  void push_back(Function *F) {
    Functions.push_back(FunctionGroupFunctionVH(F, this));
  }
  // iterator and forwarders. The iterator iterates over the Functions in the
  // group, starting with the head Function.
  FunctionGroupFunctionVH &at(unsigned i) { return Functions[i]; }
  typedef SmallVectorImpl<FunctionGroupFunctionVH>::iterator iterator;
  typedef SmallVectorImpl<FunctionGroupFunctionVH>::const_iterator
      const_iterator;
  iterator begin() { return Functions.begin(); }
  iterator end() { return Functions.end(); }
  const_iterator begin() const { return Functions.begin(); }
  const_iterator end() const { return Functions.end(); }
  typedef SmallVectorImpl<FunctionGroupFunctionVH>::reverse_iterator
      reverse_iterator;
  reverse_iterator rbegin() { return Functions.rbegin(); }
  reverse_iterator rend() { return Functions.rend(); }
  size_t size() const { return Functions.size(); }
  // accessors
  Function *getHead() const {
    IGC_ASSERT(size());
    return *begin();
  }
  StringRef getName() const { return getHead()->getName(); }
  LLVMContext &getContext() const { return getHead()->getContext(); }
  Module *getModule() const { return getHead()->getParent(); }
  void addSubgroup(FunctionGroup *FG) {
    IGC_ASSERT(FG);
    IGC_ASSERT(FG->getHead());
    IGC_ASSERT_MESSAGE(genx::fg::isSubGroupHead(*FG->getHead()),
                       "Provided function group has incorrect type");
    Subgroups.insert(FG);
  }
  using subgroup_iterator = decltype(Subgroups)::iterator;
  using const_subgroup_iterator = decltype(Subgroups)::const_iterator;
  subgroup_iterator begin_subgroup() { return Subgroups.begin(); }
  subgroup_iterator end_subgroup() { return Subgroups.end(); }
  const_subgroup_iterator begin_subgroup() const { return Subgroups.begin(); }
  const_subgroup_iterator end_subgroup() const { return Subgroups.end(); }
  iterator_range<subgroup_iterator> subgroups() {
    return make_range(begin_subgroup(), end_subgroup());
  }
  iterator_range<const_subgroup_iterator> subgroups() const {
    return make_range(begin_subgroup(), end_subgroup());
  }

  bool verify() const;

  void print(raw_ostream &OS) const;
#if !defined(NDEBUG) || defined(LLVM_ENABLE_DUMP)
  void dump() const;
#endif // if !defined(NDEBUG) || defined(LLVM_ENABLE_DUMP)
};

//----------------------------------------------------------------------
// FunctionGroupAnalysis - a Module analysis that maintains all the
// FunctionGroups in the Module. It is up to some other pass to use
// FunctionGroupAnalysis to create the FunctionGroups and then populate them.
//
class FunctionGroupAnalysis : public ModulePass {
public:
  // FunctionGroup types:
  // * GROUP - GENX_MAIN kernel and its underlying callgraph
  // * SUBGROUP - GENX_STACKCALL function and its underlying callgraph including
  //    subroutines only
  // Groups are necessary to perform cloning of subroutines
  // called from different kernels and/or stack functions
  enum class FGType { GROUP, SUBGROUP, MAX };
  const FGType TypesToProcess[static_cast<size_t>(FGType::MAX)] = {
      FGType::GROUP, FGType::SUBGROUP};

private:
  Module *M = nullptr;
  SmallVector<std::unique_ptr<FunctionGroup>, 8> Groups;

  // storage for FunctionGroups that aren't of type GROUP,
  // i.e. not necessarily GENX_MAIN headed
  // TODO: mb increase 8 as there can be many stack funcs hence may subgroups
  SmallVector<std::unique_ptr<FunctionGroup>, 8> NonMainGroups;

  class FGMap {
    using ElementType = std::map<const Function *, FunctionGroup *>;
    std::array<ElementType, static_cast<size_t>(FGType::MAX)> data = {};

  public:
    ElementType &operator[](FGType type) {
      auto index = static_cast<size_t>(type);
      IGC_ASSERT(index < data.size());
      return data[index];
    }
    const ElementType &operator[](FGType type) const {
      auto index = static_cast<size_t>(type);
      IGC_ASSERT(index < data.size());
      return data[index];
    }
  };

  FGMap GroupMap;
  // Set when the analysis is only cached, so deleting a grouped Function makes
  // it stale instead of being an error.
  bool AllowFunctionDeletion = false;
  bool Stale = false;

public:
  static char ID;
  explicit FunctionGroupAnalysis() : ModulePass(ID) {}
  ~FunctionGroupAnalysis() { clear(); }
  FunctionGroupAnalysis(const FunctionGroupAnalysis &) = delete;
  FunctionGroupAnalysis &operator=(const FunctionGroupAnalysis &) = delete;

  void allowFunctionDeletion() { AllowFunctionDeletion = true; }
  bool isStale() const { return Stale; }
  void functionDeleted(const Function &F) {
    // Matches the AssertingVH that the FunctionGroups used to keep.
#if LLVM_ENABLE_ABI_BREAKING_CHECKS
    if (!AllowFunctionDeletion)
      report_fatal_error("Function " + F.getName() +
                         " of a FunctionGroup was deleted");
#endif
    Stale = true;
  }

  StringRef getPassName() const override { return "function group analysis"; }
  // runOnModule : does almost nothing
  bool runOnModule(Module &ArgM) override {
    clear();
    M = &ArgM;
    return false;
  }
  void releaseMemory() override { clear(); }
  // getModule : get the Module that this FunctionGroupAnalysis is for
  Module *getModule() { return M; }
  // clear : clear out the FunctionGroupAnalysis
  void clear();
  // getGroup : get the FunctionGroup containing Function F, else 0
  FunctionGroup *getGroup(const Function *F, FGType Type) const;
  FunctionGroup *getGroup(const Function *F) const;
  FunctionGroup *getSubGroup(const Function *F) const;
  // get group or subgroup depending on where the function is.
  FunctionGroup *getAnyGroup(const Function *F) const;
  // getGroupForHead : get the FunctionGroup for which Function F is the
  // head, else 0
  FunctionGroup *getGroupForHead(const Function *F) const;
  // replaceFunction : replace a Function in a FunctionGroup
  void replaceFunction(Function *OldF, Function *NewF);
  // iterator for FunctionGroups in the analysis
  typedef SmallVectorImpl<FunctionGroup *>::iterator iterator;
  typedef SmallVectorImpl<FunctionGroup *>::const_iterator const_iterator;
  using all_iterator = concat_iterator<FunctionGroup *, iterator, iterator>;
  using const_all_iterator =
      concat_iterator<FunctionGroup *const, const_iterator, const_iterator>;
  iterator begin() { return iterator(Groups.begin()); }
  iterator end() { return iterator(Groups.end()); }
  const_iterator begin() const { return const_iterator(Groups.begin()); }
  const_iterator end() const { return const_iterator(Groups.end()); }

  iterator subgroup_begin() { return iterator(NonMainGroups.begin()); }
  iterator subgroup_end() { return iterator(NonMainGroups.end()); }
  const_iterator subgroup_begin() const {
    return const_iterator(NonMainGroups.begin());
  }
  const_iterator subgroup_end() const {
    return const_iterator(NonMainGroups.end());
  }
  iterator_range<iterator> subgroups() {
    return make_range(subgroup_begin(), subgroup_end());
  }
  iterator_range<const_iterator> subgroups() const {
    return make_range(subgroup_begin(), subgroup_end());
  }

  iterator_range<all_iterator> AllGroups() {
    return concat<FunctionGroup *>(
        make_range(begin(), end()),
        make_range(subgroup_begin(), subgroup_end()));
  }
  iterator_range<const_all_iterator> AllGroups() const {
    return concat<FunctionGroup *const>(
        make_range(begin(), end()),
        make_range(subgroup_begin(), subgroup_end()));
  }

  size_t size() const { return Groups.size(); }
  bool legalizeGroups();
  // addToFunctionGroup : add Function F to FunctionGroup FG
  // Using this (rather than calling push_back directly on the FunctionGroup)
  // means that the mapping from F to FG will be created, and getGroup() will
  // work for this Function.
  void addToFunctionGroup(FunctionGroup *FG, Function *F, FGType Type);
  // createFunctionGroup : create new FunctionGroup for which F is the head
  FunctionGroup *createFunctionGroup(Function *F, FGType Type);
  using CallGraphTy = std::unordered_map<Function *, std::vector<Function *>>;
  void buildGroup(const CallGraphTy &CG, Function *Head,
                  FGType Type = FGType::GROUP);
  void buildGroups();

  bool verify() const;

  void print(raw_ostream &OS, const Module *) const override;
#if !defined(NDEBUG) || defined(LLVM_ENABLE_DUMP)
  void dump() const;
#endif // if !defined(NDEBUG) || defined(LLVM_ENABLE_DUMP)
};

ModulePass *createFunctionGroupAnalysisPass();
void initializeFunctionGroupAnalysisPass(PassRegistry &);

inline raw_ostream &operator<<(raw_ostream &OS,
                               const FunctionGroupAnalysis::FGType &T) {
  switch (T) {
  case FunctionGroupAnalysis::FGType::GROUP:
    OS << "Group";
    break;
  case FunctionGroupAnalysis::FGType::SUBGROUP:
    OS << "Subgroup";
    break;
  default:
    IGC_ASSERT_EXIT_MESSAGE(0, "Invalid FG type");
    break;
  }
  return OS;
}

template <typename FGPassImpl> struct IDMixin {
  inline static char ID = 0;
};

// FunctionGroupWrapperPass - a type of pass that
// runs a pass instance per FunctionGroup, and for each FunctionGroup data holds
// separately
struct FunctionGroupWrapperMapComparator {
  // Orders by head name for deterministic dumps; unnamed heads share a name.
  bool operator()(const FunctionGroup *Lhs, const FunctionGroup *Rhs) const {
    return std::make_pair(Lhs->getName(), Lhs->getIndex()) <
           std::make_pair(Rhs->getName(), Rhs->getIndex());
  }
};
template <typename FGPassImpl>
class FunctionGroupWrapperPass : public IDMixin<FGPassImpl>, public ModulePass {
  using StoreStruct =
      std::map<FunctionGroup *, FGPassImpl, FunctionGroupWrapperMapComparator>;
  StoreStruct Passes;
  std::function<FGPassImpl &(FunctionGroup *, StoreStruct &)>
      createPassImplForFunctionGroup;

public:
  using IDMixin<FGPassImpl>::ID;

  // NOTE: arguments are copied and used in construction during runOnModule, so
  // MAKE SURE that all arguments are alive
  template <typename... FGPassArgs>
  explicit FunctionGroupWrapperPass(FGPassArgs... FGArgs)
      : ModulePass(ID),
        createPassImplForFunctionGroup(
            [FGArgs...](FunctionGroup *FG,
                        StoreStruct &Passes) -> FGPassImpl & {
              [[maybe_unused]] bool isEmplaced =
                  Passes.try_emplace(FG, FGArgs...).second;
              IGC_ASSERT_MESSAGE(isEmplaced == true, "PassImpl not created");
              return Passes.at(FG);
            }) {}
  void getAnalysisUsage(AnalysisUsage &AU) const override {
    AU.addRequired<FunctionGroupAnalysis>();
    AU.addPreserved<FunctionGroupAnalysis>();
    FGPassImpl::getAnalysisUsage(AU);
  }
  StringRef getPassName() const override { return FGPassImpl::getPassName(); }

  // need to set up Passes that collect any data
  void releaseMemory() override {
    for (auto &[FG, PassImpl] : Passes)
      PassImpl.releaseMemory();
    Passes.clear();
  }
  void verifyAnalysis() const override {
    for (auto &[FG, PassImpl] : Passes)
      PassImpl.verifyAnalysis();
  }

  void print(raw_ostream &OS, const Module *M) const override {
    auto PassName = FGPassImpl::getPassName();
    const auto *PassInfo = Pass::lookupPassInfo(getPassID());
    if (PassInfo)
      PassName = PassInfo->getPassArgument();

    for (auto &[FG, PassImpl] : Passes) {
      OS << "Dump of <" << PassName << ">"
         << " for FunctionGroup: " << FG->getName() << " --start\n";
      PassImpl.getAsFGPassImplInterface().print(OS, FG);
      OS << "Dump of <" << PassName << ">"
         << " for FunctionGroup: " << FG->getName() << " --end\n";
      OS << "\n";
    }
  }
  // createPrinterPass : get a pass to print the IR, together with the GenX
  // specific analyses
  Pass *createPrinterPass(raw_ostream &O,
                          const std::string &Banner) const override {
    return createGenXGroupPrinterPass(O, Banner);
  }
  bool runOnModule(Module &M) override {
    bool Changed = false;
    FunctionGroupAnalysis &FGA =
        this->template getAnalysis<FunctionGroupAnalysis>();
    for (auto *currentFG : FGA.AllGroups()) {
      FGPassImpl &CurrentPass =
          createPassImplForFunctionGroup(currentFG, Passes);
      CurrentPass.Parent = this;
      CurrentPass.AnalyzedFG = currentFG;
      Changed |= CurrentPass.runOnFunctionGroup(*currentFG);
    }
    return Changed;
  }
  FGPassImpl &getFGPassImpl(FunctionGroup *FG) {
    IGC_ASSERT_MESSAGE(FG, "Nullptr input in getFGPassImpl");
    IGC_ASSERT_MESSAGE(
        Passes.count(FG) == 1,
        "Wrapper does not have PassImpl, associated with this FunctionGroup");
    return Passes[FG];
  }
};

// Whether FGPassImpl must run as a pass even if it preserves all, because it
// updates the results of other analyses or is updated by later passes.
template <typename FGPassImpl> struct FGRunsAsPass : std::false_type {};

// The type a FunctionGroup pass gets for a module-level legacy analysis.
template <typename LegacyAnalysis> struct FGModuleAnalysisResult {
  using type = LegacyAnalysis;
};
template <> struct FGModuleAnalysisResult<GenXBackendConfig> {
  using type = GenXBackendConfigResult;
};

#if LLVM_VERSION_MAJOR >= 16
template <typename FGPassImpl> class FunctionGroupWrapperAnalysis;

// Operations on a FunctionGroup analysis that another one depends on.
struct FGAnalysisDepOps {
  bool (*Invalidate)(Module &, const PreservedAnalyses &,
                     ModuleAnalysisManager::Invalidator &);
  // Whether the cached result of this analysis uses the given one.
  bool (*DependsOn)(Module &, ModuleAnalysisManager &,
                    const FGAnalysisDepOps *);
  AnalysisKey *Key;
  // Legacy pass ID, to check it against a legacy AnalysisUsage.
  const void *LegacyID;
};
using FGAnalysisDeps = SmallSetVector<const FGAnalysisDepOps *, 4>;

// Maps a module-level legacy analysis used by FunctionGroup passes to its
// new pass manager counterpart. Specialized for the ported analyses.
template <typename LegacyAnalysis> struct NewPMModuleAnalysis {
  using ResultT = typename FGModuleAnalysisResult<LegacyAnalysis>::type;
  static ResultT &get(ModuleAnalysisManager &, Module &) {
    report_fatal_error(Twine("VC: ") + getTypeName<LegacyAnalysis>() +
                       " is not available in the new pass manager");
  }
  static ResultT *getIfAvailable(ModuleAnalysisManager &, Module &) {
    return nullptr;
  }
};

template <> struct NewPMModuleAnalysis<GenXBackendConfig> {
  static GenXBackendConfigResult &get(ModuleAnalysisManager &MAM, Module &M) {
    return MAM.getResult<GenXBackendConfigPass>(M);
  }
  static GenXBackendConfigResult *getIfAvailable(ModuleAnalysisManager &MAM,
                                                 Module &M) {
    return MAM.getCachedResult<GenXBackendConfigPass>(M);
  }
};

// FGTargetMachineAnalysis : the TargetMachine, which the legacy passes get
// from TargetPassConfig.
class FGTargetMachineAnalysis
    : public AnalysisInfoMixin<FGTargetMachineAnalysis> {
  std::function<TargetMachine *()> GetTM;

public:
  explicit FGTargetMachineAnalysis(std::function<TargetMachine *()> GetTM)
      : GetTM(std::move(GetTM)) {}
  struct Result {
    TargetMachine *TM;
    bool invalidate(Module &, const PreservedAnalyses &,
                    ModuleAnalysisManager::Invalidator &) {
      return false;
    }
  };
  Result run(Module &, ModuleAnalysisManager &) { return {GetTM()}; }
  inline static AnalysisKey Key;
};
#endif

struct FGAnalysisGetter {
  ModulePass *Parent = nullptr;
  FunctionGroup *AnalyzedFG = nullptr;
#if LLVM_VERSION_MAJOR >= 16
  // Set instead of Parent when the pass runs under the new pass manager.
  ModuleAnalysisManager *MAM = nullptr;
  // FunctionGroup analyses used by the pass, whose invalidation invalidates it.
  FGAnalysisDeps *Deps = nullptr;
#endif
  template <typename AnalysisPass>
  typename std::enable_if_t<std::is_base_of_v<FGAnalysisGetter, AnalysisPass>,
                            AnalysisPass &>
  getAnalysis() const {
#if LLVM_VERSION_MAJOR >= 16
    if (MAM) {
      using AnalysisT = FunctionGroupWrapperAnalysis<AnalysisPass>;
      AnalysisT::checkRegistered(*MAM, *AnalyzedFG->getModule());
      auto &Res = MAM->template getResult<AnalysisT>(*AnalyzedFG->getModule());
      AnalysisT::addDependency(Deps, Res);
      return Res.get(AnalyzedFG);
    }
#endif
    return Parent->getAnalysis<FunctionGroupWrapperPass<AnalysisPass>>()
        .getFGPassImpl(AnalyzedFG);
  }
  template <typename AnalysisPass>
  typename std::enable_if_t<
      !std::is_base_of_v<FGAnalysisGetter, AnalysisPass>,
      typename FGModuleAnalysisResult<AnalysisPass>::type &>
  getAnalysis() const {
#if LLVM_VERSION_MAJOR >= 16
    if (MAM)
      return NewPMModuleAnalysis<AnalysisPass>::get(*MAM,
                                                    *AnalyzedFG->getModule());
#endif
    return Parent->getAnalysis<AnalysisPass>();
  }

  template <typename AnalysisPass>
  typename std::enable_if_t<std::is_base_of_v<FGAnalysisGetter, AnalysisPass>,
                            AnalysisPass *>
  getAnalysisIfAvailable() const {
#if LLVM_VERSION_MAJOR >= 16
    if (MAM) {
      using AnalysisT = FunctionGroupWrapperAnalysis<AnalysisPass>;
      if (!AnalysisT::isRegistered(*MAM, *AnalyzedFG->getModule()))
        return nullptr;
      auto *Res =
          MAM->template getCachedResult<AnalysisT>(*AnalyzedFG->getModule());
      auto *Impl = Res ? Res->getIfAvailable(AnalyzedFG) : nullptr;
      if (Impl)
        AnalysisT::addDependency(Deps, *Res);
      return Impl;
    }
#endif
    using WrapperT = FunctionGroupWrapperPass<AnalysisPass>;
    WrapperT *WrapperPtr = Parent->getAnalysisIfAvailable<WrapperT>();
    if (WrapperPtr)
      return &(WrapperPtr->getFGPassImpl(AnalyzedFG));
    return nullptr;
  }
  template <typename AnalysisPass>
  typename std::enable_if_t<
      !std::is_base_of_v<FGAnalysisGetter, AnalysisPass>,
      typename FGModuleAnalysisResult<AnalysisPass>::type *>
  getAnalysisIfAvailable() const {
#if LLVM_VERSION_MAJOR >= 16
    if (MAM)
      return NewPMModuleAnalysis<AnalysisPass>::getIfAvailable(
          *MAM, *AnalyzedFG->getModule());
#endif
    return Parent->getAnalysisIfAvailable<AnalysisPass>();
  }

  template <typename TMType> TMType &getTM() const {
#if LLVM_VERSION_MAJOR >= 16
    if (MAM)
      return static_cast<TMType &>(
          *MAM->getResult<FGTargetMachineAnalysis>(*AnalyzedFG->getModule())
               .TM);
#endif
    return Parent->getAnalysis<TargetPassConfig>().getTM<TMType>();
  }
};

struct FGPassImplInterface;

// FGImplRef : a pointer to another FGPassImpl that becomes null when that impl
// is destroyed, e.g. when the pass manager drops or recomputes its result.
class FGImplRefBase {
  friend struct FGPassImplInterface;

protected:
  FGPassImplInterface *Target = nullptr;
  void reset(FGPassImplInterface *NewTarget);

public:
  FGImplRefBase() = default;
  FGImplRefBase(const FGImplRefBase &) = delete;
  FGImplRefBase &operator=(const FGImplRefBase &) = delete;
  ~FGImplRefBase() { reset(nullptr); }
};

template <typename T> class FGImplRef : public FGImplRefBase {
public:
  FGImplRef &operator=(T *P) {
    reset(P);
    return *this;
  }
  T *get() const { return static_cast<T *>(Target); }
  T *getChecked() const {
    if (!Target)
      report_fatal_error(Twine("VC: ") + getTypeName<T>() +
                         " was not installed or has been invalidated");
    return get();
  }
  T *operator->() const { return getChecked(); }
  operator T *() const { return get(); }
};

struct FGPassImplInterface : public FGAnalysisGetter {
  FGPassImplInterface() = default;
  // A copy is another impl, which the FGImplRefs do not point to.
  FGPassImplInterface(const FGPassImplInterface &Other)
      : FGAnalysisGetter(Other) {}
  FGPassImplInterface &operator=(const FGPassImplInterface &Other) {
    FGAnalysisGetter::operator=(Other);
    return *this;
  }
  virtual ~FGPassImplInterface() {
    for (FGImplRefBase *Ref : Refs)
      Ref->Target = nullptr;
  }
  virtual void releaseMemory() {}
  virtual void print(raw_ostream &OS, const FunctionGroup *FG) const {}
  virtual bool runOnFunctionGroup(FunctionGroup &FG) = 0;
  virtual void verifyAnalysis() const {}
  const FGPassImplInterface &getAsFGPassImplInterface() const { return *this; }
  // Please define those static function members too:
  // static getAnalysisUsage(AnalysisUsage& AU)
  // static getPassName()

private:
  friend class FGImplRefBase;
  SmallPtrSet<FGImplRefBase *, 2> Refs;
};

inline void FGImplRefBase::reset(FGPassImplInterface *NewTarget) {
  if (Target)
    Target->Refs.erase(this);
  Target = NewTarget;
  if (Target)
    Target->Refs.insert(this);
}

//----------------------------------------------------------------------
// DominatorTreeGroupWrapperPass : Analysis pass which computes a DominatorTree
// per Function in the FunctionGroup.
class DominatorTree;

class DominatorTreeGroupWrapperPass
    : public FGPassImplInterface,
      public IDMixin<DominatorTreeGroupWrapperPass> {
  std::map<Function *, DominatorTree *> DTs;

public:
  DominatorTreeGroupWrapperPass() {}
  ~DominatorTreeGroupWrapperPass() { releaseMemory(); }
  DominatorTreeGroupWrapperPass(const DominatorTreeGroupWrapperPass &) = delete;
  DominatorTreeGroupWrapperPass &
  operator=(const DominatorTreeGroupWrapperPass &) = delete;

  DominatorTree *getDomTree(Function *F) { return DTs[F]; }

  bool runOnFunctionGroup(FunctionGroup &FG) override;

  void verifyAnalysis() const override;

  static void getAnalysisUsage(AnalysisUsage &AU) { AU.setPreservesAll(); }
  static StringRef getPassName() {
    return "DominatorTreeGroupWrapperPassWrapper";
  }

  void releaseMemory() override;

  void print(raw_ostream &OS, const FunctionGroup *FG = nullptr) const override;
};
using DominatorTreeGroupWrapperPassWrapper =
    FunctionGroupWrapperPass<DominatorTreeGroupWrapperPass>;
void initializeDominatorTreeGroupWrapperPassWrapperPass(PassRegistry &);

//----------------------------------------------------------------------
// LoopInfoGroupWrapperPass : Analysis pass which computes a LoopInfo
// per Function in the FunctionGroup.
class LoopInfo;

class LoopInfoGroupWrapperPass : public FGPassImplInterface,
                                 public IDMixin<LoopInfoGroupWrapperPass> {
  std::map<Function *, LoopInfo *> LIs;

public:
  LoopInfoGroupWrapperPass() {}
  ~LoopInfoGroupWrapperPass() { releaseMemory(); }
  LoopInfoGroupWrapperPass(const LoopInfoGroupWrapperPass &) = delete;
  LoopInfoGroupWrapperPass &
  operator=(const LoopInfoGroupWrapperPass &) = delete;

  LoopInfo *getLoopInfo(Function *F) { return LIs[F]; }
  const DominatorTree &getDomTree();

  bool runOnFunctionGroup(FunctionGroup &FG) override;

  void verifyAnalysis() const override;

  static void getAnalysisUsage(AnalysisUsage &AU) {
    AU.addRequired<DominatorTreeGroupWrapperPass>();
    AU.setPreservesAll();
  }
  static StringRef getPassName() { return "LoopInfoGroupWrapperPassWrapper"; }

  void releaseMemory() override;

  void print(raw_ostream &OS, const FunctionGroup *FG = nullptr) const override;
};
using LoopInfoGroupWrapperPassWrapper =
    FunctionGroupWrapperPass<LoopInfoGroupWrapperPass>;
void initializeLoopInfoGroupWrapperPassWrapperPass(PassRegistry &);

#if LLVM_VERSION_MAJOR >= 16
//----------------------------------------------------------------------
// New pass manager support
//
// FunctionGroupAnalysisPass : the FunctionGroups of a module. The groups are
// built from the call graph, so FunctionGroupLegalizationPass must run first.
class FunctionGroupAnalysisPass
    : public AnalysisInfoMixin<FunctionGroupAnalysisPass> {
  using FGAnalysisList = SmallVector<const FGAnalysisDepOps *, 8>;
  // The FunctionGroupWrapperAnalyses registered with the same analysis
  // manager as this analysis.
  FGAnalysisList FGAnalyses;

public:
  explicit FunctionGroupAnalysisPass(FGAnalysisList FGAnalyses = {})
      : FGAnalyses(std::move(FGAnalyses)) {}

  class Result {
    std::unique_ptr<FunctionGroupAnalysis> FGA;
    FGAnalysisList FGAnalyses;

  public:
    Result(std::unique_ptr<FunctionGroupAnalysis> FGA,
           FGAnalysisList FGAnalyses)
        : FGA(std::move(FGA)), FGAnalyses(std::move(FGAnalyses)) {}
    FunctionGroupAnalysis &getFGA() { return *FGA; }
    ArrayRef<const FGAnalysisDepOps *> getFGAnalyses() const {
      return FGAnalyses;
    }
    bool hasFGAnalysis(const FGAnalysisDepOps *Ops) const {
      return is_contained(FGAnalyses, Ops);
    }
    // Function passes can change the call graph too, e.g. make an indirect
    // call direct, so the groups are only kept if explicitly preserved.
    bool invalidate(Module &, const PreservedAnalyses &PA,
                    ModuleAnalysisManager::Invalidator &) {
      auto PAC = PA.getChecker<FunctionGroupAnalysisPass>();
      return FGA->isStale() ||
             !(PAC.preserved() || PAC.preservedSet<AllAnalysesOn<Module>>());
    }
  };
  Result run(Module &M, ModuleAnalysisManager &);
  static AnalysisKey Key;
};

template <> struct NewPMModuleAnalysis<FunctionGroupAnalysis> {
  static FunctionGroupAnalysis &get(ModuleAnalysisManager &MAM, Module &M) {
    return MAM.getResult<FunctionGroupAnalysisPass>(M).getFGA();
  }
  static FunctionGroupAnalysis *getIfAvailable(ModuleAnalysisManager &MAM,
                                               Module &M) {
    auto *Res = MAM.getCachedResult<FunctionGroupAnalysisPass>(M);
    return Res ? &Res->getFGA() : nullptr;
  }
};

// FunctionGroupLegalizationPass : clones the functions that are called from
// several function groups, so that each function belongs to one group.
struct FunctionGroupLegalizationPass
    : public PassInfoMixin<FunctionGroupLegalizationPass> {
  PreservedAnalyses run(Module &M, ModuleAnalysisManager &);
  static bool isRequired() { return true; }
};

struct FunctionGroupAnalysisPrinterPass
    : public PassInfoMixin<FunctionGroupAnalysisPrinterPass> {
  raw_ostream &OS;
  explicit FunctionGroupAnalysisPrinterPass(raw_ostream &OS) : OS(OS) {}
  PreservedAnalyses run(Module &M, ModuleAnalysisManager &MAM) {
    MAM.getResult<FunctionGroupAnalysisPass>(M).getFGA().print(OS, &M);
    return PreservedAnalyses::all();
  }
  static bool isRequired() { return true; }
};

// FunctionGroupWrapperAnalysis : a module analysis holding one FGPassImpl per
// FunctionGroup, the new pass manager counterpart of FunctionGroupWrapperPass.
// An FGPassImpl that changes the IR (does not preserve all) or is marked with
// FGRunsAsPass is not computed lazily: FunctionGroupRunPass must run it before
// it is used.
template <typename FGPassImpl>
class FunctionGroupWrapperAnalysis
    : public AnalysisInfoMixin<FunctionGroupWrapperAnalysis<FGPassImpl>> {
public:
  inline static AnalysisKey Key;

  using ImplMap =
      std::map<FunctionGroup *, FGPassImpl, FunctionGroupWrapperMapComparator>;
  using CreateFn = std::function<FGPassImpl &(FunctionGroup *, ImplMap &)>;

  class Result {
    ImplMap Impls;
    // On the heap, as the Impls keep a pointer to it and Result is moved.
    std::unique_ptr<FGAnalysisDeps> Deps = std::make_unique<FGAnalysisDeps>();
    bool Computed = false;

    void clear() {
      for (auto &[FG, Impl] : Impls)
        Impl.releaseMemory();
      Impls.clear();
    }

  public:
    Result() = default;
    Result(Result &&) = default;
    Result &operator=(Result &&) = default;
    ~Result() { clear(); }

    // Runs FGPassImpl on every FunctionGroup. Returns true if the IR changed.
    bool compute(Module &M, ModuleAnalysisManager &MAM,
                 const CreateFn &Create) {
      clear();
      Deps->clear();
      Computed = true;
      bool Changed = false;
      auto &FGA = MAM.getResult<FunctionGroupAnalysisPass>(M).getFGA();
      for (auto *FG : FGA.AllGroups()) {
        FGPassImpl &Impl = Create(FG, Impls);
        Impl.MAM = &MAM;
        Impl.Deps = Deps.get();
        Impl.AnalyzedFG = FG;
        Changed |= Impl.runOnFunctionGroup(*FG);
        // The analysis manager may move, and later queries must not add deps.
        Impl.MAM = nullptr;
        Impl.Deps = nullptr;
      }
      return Changed;
    }
    FGPassImpl *getIfAvailable(FunctionGroup *FG) {
      auto It = Impls.find(FG);
      return It == Impls.end() ? nullptr : &It->second;
    }
    const FGAnalysisDeps &deps() const { return *Deps; }
    FGPassImpl &get(FunctionGroup *FG) {
      checkComputed();
      auto *Impl = getIfAvailable(FG);
      IGC_ASSERT_MESSAGE(Impl, "No result for this FunctionGroup");
      return *Impl;
    }
    void print(raw_ostream &OS) const {
      checkComputed();
      for (auto &[FG, Impl] : Impls) {
        OS << "Dump of <" << FGPassImpl::getPassName()
           << "> for FunctionGroup: " << FG->getName() << " --start\n";
        Impl.getAsFGPassImplInterface().print(OS, FG);
        OS << "Dump of <" << FGPassImpl::getPassName()
           << "> for FunctionGroup: " << FG->getName() << " --end\n\n";
      }
    }
    void checkComputed() const {
      if (!Computed)
        report_fatal_error(Twine(FGPassImpl::getPassName()) +
                               " must run as a pass before it is used",
                           /*gen_crash_diag=*/false);
    }
    bool invalidate(Module &M, const PreservedAnalyses &PA,
                    ModuleAnalysisManager::Invalidator &Inv) {
      auto PAC = PA.getChecker<FunctionGroupWrapperAnalysis>();
      if (!(PAC.preserved() ||
            PAC.template preservedSet<AllAnalysesOn<Module>>()))
        return true;
      // An empty result depends on nothing.
      if (!Computed)
        return false;
      return Inv.invalidate<FunctionGroupAnalysisPass>(M, PA) ||
             any_of(*Deps, [&](const FGAnalysisDepOps *Dep) {
               return Dep->Invalidate(M, PA, Inv);
             });
    }
  };

  static bool isRegistered(ModuleAnalysisManager &MAM, Module &M) {
    return MAM.getResult<FunctionGroupAnalysisPass>(M).hasFGAnalysis(&DepOps);
  }
  static void checkRegistered(ModuleAnalysisManager &MAM, Module &M) {
    if (!isRegistered(MAM, M))
      report_fatal_error(Twine("VC: ") + FGPassImpl::getPassName() +
                         " is not available in the new pass manager");
  }
  // Records Res and, transitively, its dependencies, so that a pass keeping Res
  // keeps everything it relies on.
  static void addDependency(FGAnalysisDeps *Deps, const Result &Res) {
    if (!Deps)
      return;
    Deps->insert(&DepOps);
    Deps->insert(Res.deps().begin(), Res.deps().end());
  }

  static bool invalidateDependent(Module &M, const PreservedAnalyses &PA,
                                  ModuleAnalysisManager::Invalidator &Inv) {
    return Inv.invalidate<FunctionGroupWrapperAnalysis>(M, PA);
  }
  static bool dependsOn(Module &M, ModuleAnalysisManager &MAM,
                        const FGAnalysisDepOps *Dep) {
    auto *Res = MAM.getCachedResult<FunctionGroupWrapperAnalysis>(M);
    return Res && Res->deps().count(Dep);
  }
  inline static const FGAnalysisDepOps DepOps = {
      &invalidateDependent, &dependsOn, &Key, &IDMixin<FGPassImpl>::ID};

  static bool preservesAll() {
    AnalysisUsage AU;
    FGPassImpl::getAnalysisUsage(AU);
    return AU.getPreservesAll();
  }
  // Whether the analysis is computed when it is first used.
  static bool isLazy() {
    return preservesAll() && !FGRunsAsPass<FGPassImpl>::value;
  }
  // Whether the legacy pass preserves the legacy analysis with LegacyID.
  // setPreservesCFG() lists only the registered CFG-only passes, so the
  // legacy GenX passes must be registered (LLVMInitializeGenXPasses).
  static bool preserves(const void *LegacyID) {
    AnalysisUsage AU;
    FGPassImpl::getAnalysisUsage(AU);
    return AU.getPreservesAll() || is_contained(AU.getPreservedSet(), LegacyID);
  }
  static FGPassImpl &createDefault(FunctionGroup *FG, ImplMap &Impls) {
    auto [It, Inserted] = Impls.try_emplace(FG);
    IGC_ASSERT_MESSAGE(Inserted, "PassImpl not created");
    (void)Inserted;
    return It->second;
  }

  Result run(Module &M, ModuleAnalysisManager &MAM) {
    Result Res;
    if (isLazy())
      Res.compute(M, MAM, createDefault);
    return Res;
  }
};

// FunctionGroupRunPass : runs FGPassImpl on every FunctionGroup as a pass
// and keeps the result for the passes that use it as an analysis.
template <typename FGPassImpl>
class FunctionGroupRunPass
    : public PassInfoMixin<FunctionGroupRunPass<FGPassImpl>> {
  using AnalysisT = FunctionGroupWrapperAnalysis<FGPassImpl>;
  typename AnalysisT::CreateFn Create;
  bool DefaultCreate;

public:
  FunctionGroupRunPass()
      : Create(AnalysisT::createDefault), DefaultCreate(true) {}
  explicit FunctionGroupRunPass(typename AnalysisT::CreateFn Create)
      : Create(std::move(Create)), DefaultCreate(false) {}

  PreservedAnalyses run(Module &M, ModuleAnalysisManager &MAM) {
    // Rerunning a lazy analysis gives the same result.
    if (DefaultCreate && AnalysisT::isLazy()) {
      MAM.getResult<AnalysisT>(M);
      return PreservedAnalyses::all();
    }
    auto &Res = MAM.getResult<AnalysisT>(M);
    bool Changed = Res.compute(M, MAM, Create);
    if (!Changed) {
      // Only the results that point into the replaced ones go away.
      auto PA = PreservedAnalyses::all();
      for (const FGAnalysisDepOps *FGAnalysis :
           MAM.getResult<FunctionGroupAnalysisPass>(M).getFGAnalyses())
        if (FGAnalysis->DependsOn(M, MAM, &AnalysisT::DepOps))
          PA.abandon(FGAnalysis->Key);
      return PA;
    }
    // Only this analysis and the ones it used and preserves are kept.
    PreservedAnalyses PA;
    PA.preserve<FunctionGroupAnalysisPass>();
    PA.preserve(AnalysisT::ID());
    for (const FGAnalysisDepOps *Dep : Res.deps())
      if (AnalysisT::preserves(Dep->LegacyID))
        PA.preserve(Dep->Key);
    return PA;
  }
  static bool isRequired() { return true; }
};

// Creates a FunctionGroupRunPass that constructs FGPassImpl from Args.
template <typename FGPassImpl, typename... ArgsT>
FunctionGroupRunPass<FGPassImpl> createFunctionGroupRunPass(ArgsT... Args) {
  return FunctionGroupRunPass<FGPassImpl>(
      [Args...](FunctionGroup *FG,
                typename FunctionGroupWrapperAnalysis<FGPassImpl>::ImplMap
                    &Impls) -> FGPassImpl & {
        auto [It, Inserted] = Impls.try_emplace(FG, Args...);
        IGC_ASSERT_MESSAGE(Inserted, "PassImpl not created");
        (void)Inserted;
        return It->second;
      });
}

template <typename FGPassImpl>
struct FunctionGroupPrinterPass
    : public PassInfoMixin<FunctionGroupPrinterPass<FGPassImpl>> {
  raw_ostream &OS;
  explicit FunctionGroupPrinterPass(raw_ostream &OS) : OS(OS) {}
  PreservedAnalyses run(Module &M, ModuleAnalysisManager &MAM) {
    MAM.getResult<FunctionGroupWrapperAnalysis<FGPassImpl>>(M).print(OS);
    return PreservedAnalyses::all();
  }
  static bool isRequired() { return true; }
};
#endif // LLVM_VERSION_MAJOR >= 16
} // end namespace llvm

#endif // LIB_GENXCODEGEN_FUNCTIONGROUP_H
