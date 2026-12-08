/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#pragma once

#include <algorithm>
#include <cstddef>
#include <optional>

namespace IGC {

/// Registry must be sorted by GetKey, and CachedIndex must belong to this registry and query.
/// An empty cache is unqueried; Registry.size() represents a cached miss.
/// Query is evaluated only on a cache miss.
template <typename RegistryT, typename QueryT, typename ProjectionT>
constexpr const typename RegistryT::value_type *
LookupRegistryEntry(const RegistryT &Registry, std::optional<size_t> &CachedIndex, QueryT Query, ProjectionT GetKey) {
  if (!CachedIndex) {
    const auto Key = Query();
    auto It = std::lower_bound(Registry.begin(), Registry.end(), Key,
                               [&](const auto &Entry, const auto &Key) { return GetKey(Entry) < Key; });
    CachedIndex =
        It != Registry.end() && GetKey(*It) == Key ? static_cast<size_t>(It - Registry.begin()) : Registry.size();
  }
  return *CachedIndex < Registry.size() ? &Registry[*CachedIndex] : nullptr;
}

} // namespace IGC
