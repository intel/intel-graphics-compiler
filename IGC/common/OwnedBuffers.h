/*========================== begin_copyright_notice ============================

Copyright (C) 2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

// Owning pointers for compiler output buffers.
//
// Every owner frees its buffer with the deallocation function that matches the
// allocator that produced it. When a buffer is handed to a public API record
// whose deleter frees it, the owner is release()d at that handoff; public
// records only ever see raw pointers.
//
// Owners are move-only. The one exception is reserved for the struct named by
// the Owner template parameter (the "Cloneable*" aliases): only that struct
// may copy the owner, and the copy is EMPTY (the buffer is neither shared nor
// duplicated). Output structs use it to implement clone() as "private
// member-wise copy (scalars, containers) + explicit deep copy of each buffer"
// without listing every field. Everywhere else a copy does not compile.

#pragma once

#include "common/allocator.h"
#include "Probe/Assertion.h"

#include <cstddef>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <type_traits>
#include <utility>

namespace IGC {

/// Deleter for buffers allocated with IGC::aligned_malloc.
struct AlignedFree {
  void operator()(void *p) const noexcept { IGC::aligned_free(p); }
};

/// Deleter for buffers allocated with malloc (e.g. GTPin buffers from vISA).
struct MallocFree {
  void operator()(void *p) const noexcept { std::free(p); }
};

/// Deleter for buffers allocated with new E[].
template <typename E> struct ArrayDelete {
  void operator()(E *p) const noexcept { delete[] p; }
};

/// Move-only owner of a raw buffer. If Owner is a class, that class (only) may
/// copy it, and the copy is empty; see the file comment.
template <typename E, typename Deleter, typename Owner = void> class UniqueBuffer {
public:
  using pointer = E *;

  constexpr UniqueBuffer() noexcept = default;
  constexpr UniqueBuffer(std::nullptr_t) noexcept {}
  explicit UniqueBuffer(pointer p) noexcept : m_ptr(p) {}

  UniqueBuffer(UniqueBuffer &&other) noexcept : m_ptr(other.release()) {}
  UniqueBuffer &operator=(UniqueBuffer &&other) noexcept {
    if (this != &other)
      reset(other.release());
    return *this;
  }
  /// Ownership moves freely between owners of the same buffer kind.
  template <typename OtherOwner>
  UniqueBuffer(UniqueBuffer<E, Deleter, OtherOwner> &&other) noexcept : m_ptr(other.release()) {}
  template <typename OtherOwner> UniqueBuffer &operator=(UniqueBuffer<E, Deleter, OtherOwner> &&other) noexcept {
    reset(other.release());
    return *this;
  }
  UniqueBuffer &operator=(std::nullptr_t) noexcept {
    reset();
    return *this;
  }
  UniqueBuffer &operator=(const UniqueBuffer &) = delete;

  ~UniqueBuffer() { reset(); }

  pointer get() const noexcept { return m_ptr; }
  explicit operator bool() const noexcept { return m_ptr != nullptr; }

  /// Give up ownership without freeing (transfer to a public record).
  [[nodiscard]] pointer release() noexcept {
    pointer p = m_ptr;
    m_ptr = nullptr;
    return p;
  }

  void reset(pointer p = nullptr) noexcept {
    pointer old = m_ptr;
    m_ptr = p;
    if (old)
      Deleter()(old);
  }

  friend bool operator==(const UniqueBuffer &a, std::nullptr_t) noexcept { return a.m_ptr == nullptr; }
  friend bool operator==(std::nullptr_t, const UniqueBuffer &a) noexcept { return a.m_ptr == nullptr; }
  friend bool operator!=(const UniqueBuffer &a, std::nullptr_t) noexcept { return a.m_ptr != nullptr; }
  friend bool operator!=(std::nullptr_t, const UniqueBuffer &a) noexcept { return a.m_ptr != nullptr; }

private:
  // Empty copy, reserved to Owner (ignored when Owner is not a class type).
  friend Owner;
  UniqueBuffer(const UniqueBuffer &) noexcept {}

  pointer m_ptr = nullptr;
};

using AlignedPtr = UniqueBuffer<void, AlignedFree>;                     ///< IGC::aligned_malloc'd buffer
using MallocPtr = UniqueBuffer<void, MallocFree>;                       ///< malloc'd buffer
template <typename E> using ArrayPtr = UniqueBuffer<E, ArrayDelete<E>>; ///< new E[] buffer

/// Owners whose empty copy is reserved to the enclosing struct Owner (clone()).
template <typename Owner> using CloneableAlignedPtr = UniqueBuffer<void, AlignedFree, Owner>;
template <typename Owner> using CloneableMallocPtr = UniqueBuffer<void, MallocFree, Owner>;
template <typename E, typename Owner> using CloneableArrayPtr = UniqueBuffer<E, ArrayDelete<E>, Owner>;

static_assert(!std::is_copy_constructible_v<AlignedPtr> && !std::is_copy_assignable_v<AlignedPtr> &&
              std::is_nothrow_move_constructible_v<AlignedPtr>);
struct UniqueBufferStaticAssertOwner;
static_assert(!std::is_copy_constructible_v<CloneableAlignedPtr<UniqueBufferStaticAssertOwner>>,
              "only the owning struct may copy a cloneable owner");

/// Deep copy of an aligned buffer; null unless @p src is non-null and @p size > 0.
inline AlignedPtr copyAligned(const void *src, size_t size, size_t align) {
  if (!src || size == 0)
    return AlignedPtr();
  void *dst = IGC::aligned_malloc(size, align);
  IGC_ASSERT_EXIT(dst);
  std::memcpy(dst, src, size);
  return AlignedPtr(dst);
}

/// Deep copy of a malloc'd buffer; null unless @p src is non-null and @p size > 0.
inline MallocPtr copyMalloc(const void *src, size_t size) {
  if (!src || size == 0)
    return MallocPtr();
  void *dst = std::malloc(size);
  IGC_ASSERT_EXIT(dst);
  std::memcpy(dst, src, size);
  return MallocPtr(dst);
}

/// Deep copy of a new[]'d array of @p count trivially copyable elements; null
/// unless @p src is non-null and @p count > 0.
template <typename E> ArrayPtr<E> copyArray(const E *src, size_t count) {
  if (!src || count == 0)
    return ArrayPtr<E>();
  ArrayPtr<E> dst(new E[count]);
  std::memcpy(dst.get(), src, count * sizeof(E));
  return dst;
}

} // namespace IGC
