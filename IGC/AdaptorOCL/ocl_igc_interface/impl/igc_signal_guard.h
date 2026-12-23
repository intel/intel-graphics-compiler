/*========================== begin_copyright_notice ============================

Copyright (C) 2024 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#ifndef IGC_SIGNAL_GUARD_H
#define IGC_SIGNAL_GUARD_H

#include <csignal>

namespace IGC::detail {
// A host that handles SIGABRT, SIGFPE or SIGILL may leave IGC with longjmp, as
// ocloc does, which would skip the SignalGuard destructors. SIGSEGV is not
// checked: NEO's page fault manager handles it and chains faults it doesn't own.
inline bool hostHandlesCrashSignals(void (*Handler)(int, siginfo_t *, void *)) {
  static const int CrashSignals[] = {SIGABRT, SIGFPE, SIGILL};
  for (int Signal : CrashSignals) {
    struct sigaction SA;
    if (sigaction(Signal, nullptr, &SA) != 0)
      continue;
    if (SA.sa_handler != SIG_DFL && SA.sa_handler != SIG_IGN && SA.sa_sigaction != Handler)
      return true;
  }
  return false;
}

class SignalGuard {
public:
  SignalGuard(int Signal, void (*Handler)(int, siginfo_t *, void *), bool Enabled) : Signal(Signal) {
    sigaction(Signal, nullptr, &SAOld);
    Installed = Enabled && SAOld.sa_handler == SIG_DFL;
    if (Installed) {
      struct sigaction SA;
      sigemptyset(&SA.sa_mask);
      SA.sa_sigaction = Handler;
      SA.sa_flags = 0;
      sigaction(Signal, &SA, nullptr);
    }
  }

  ~SignalGuard() {
    if (Installed)
      sigaction(Signal, &SAOld, nullptr);
  }

  SignalGuard(const SignalGuard &) = delete;
  SignalGuard &operator=(const SignalGuard &) = delete;

private:
  const int Signal;
  struct sigaction SAOld;
  bool Installed;
}; // class SignalGuard
} // namespace IGC::detail

// Decided once per guarded call, before any handler is installed.
#define INIT_SIG_HANDLERS() const bool SigHandlersEnabled = !::IGC::detail::hostHandlesCrashSignals(signalHandler);

#define SET_SIG_HANDLER(SIG) ::IGC::detail::SignalGuard SG##SIG(SIG, signalHandler, SigHandlersEnabled);

#define REMOVE_SIG_HANDLER(SIG) (void)SG##SIG;

#endif // IGC_SIGNAL_GUARD_H
