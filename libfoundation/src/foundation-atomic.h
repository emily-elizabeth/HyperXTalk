/*                                                                     -*-c++-*-
Copyright (C) 2026 HyperXTalk contributors

This file is part of LiveCode.

LiveCode is free software; you can redistribute it and/or modify it under
the terms of the GNU General Public License v3 as published by the Free
Software Foundation.

LiveCode is distributed in the hope that it will be useful, but WITHOUT ANY
WARRANTY; without even the implied warranty of MERCHANTABILITY or
FITNESS FOR A PARTICULAR PURPOSE.  See the GNU General Public License
for more details.

You should have received a copy of the GNU General Public License
along with LiveCode.  If not see <http://www.gnu.org/licenses/>.  */

#ifndef MC_FOUNDATION_ATOMIC_H
#define MC_FOUNDATION_ATOMIC_H

#include <atomic>
#include <cstdint>
#include <mutex>

/* Portable atomic operations on the plain uint32_t reference counts in
 * __MCValue.
 *
 * These replace the GCC/Clang-only __atomic_* built-ins, which MSVC does not
 * have.  'references' is a plain uint32_t in a struct that is shared with
 * C-style code, so it cannot itself be declared std::atomic; instead each
 * operation views the field as a std::atomic<uint32_t>.  That relies on the
 * two types having the same size and alignment and on the atomic being
 * lock-free (so it has no hidden state), all of which hold for every
 * compiler and target we build with and are checked below.  (C++20's
 * std::atomic_ref is the principled version of this, once the project
 * builds as C++20.)
 */

static_assert(sizeof(std::atomic<uint32_t>) == sizeof(uint32_t),
              "std::atomic<uint32_t> must be the same size as uint32_t");
static_assert(alignof(std::atomic<uint32_t>) == alignof(uint32_t),
              "std::atomic<uint32_t> must have the same alignment as uint32_t");
static_assert(sizeof(unsigned int) == sizeof(uint32_t) && ATOMIC_INT_LOCK_FREE == 2,
              "atomic uint32_t must be lock-free");

static inline std::atomic<uint32_t>& __MCAtomicRef(uint32_t *p_value)
{
    return *reinterpret_cast<std::atomic<uint32_t> *>(p_value);
}

static inline uint32_t __MCAtomicLoadRelaxed(uint32_t *p_value)
{
    return __MCAtomicRef(p_value).load(std::memory_order_relaxed);
}

static inline uint32_t __MCAtomicLoadAcquire(uint32_t *p_value)
{
    return __MCAtomicRef(p_value).load(std::memory_order_acquire);
}

static inline uint32_t __MCAtomicFetchAddRelaxed(uint32_t *p_value, uint32_t p_amount)
{
    return __MCAtomicRef(p_value).fetch_add(p_amount, std::memory_order_relaxed);
}

static inline uint32_t __MCAtomicFetchSubRelease(uint32_t *p_value, uint32_t p_amount)
{
    return __MCAtomicRef(p_value).fetch_sub(p_amount, std::memory_order_release);
}

/* Weak compare-and-swap with acquire ordering on success.  On failure
 * p_expected is updated with the value actually seen. */
static inline bool __MCAtomicCompareExchangeWeakAcquire(uint32_t *p_value,
                                                        uint32_t& p_expected,
                                                        uint32_t p_desired)
{
    return __MCAtomicRef(p_value).compare_exchange_weak(p_expected,
                                                        p_desired,
                                                        std::memory_order_acquire,
                                                        std::memory_order_relaxed);
}

static inline void __MCAtomicFenceAcquire(void)
{
    std::atomic_thread_fence(std::memory_order_acquire);
}

/* ----------------------------------------------------------------
 * Single-threaded fast path
 * ----------------------------------------------------------------
 *
 * Locked read-modify-writes, mutexes and thread_local lookups are not free,
 * and almost every program never starts a second thread.  So until the
 * engine tells us a worker thread is about to start
 * (MCFoundationEnableThreading, called before the first worker thread is
 * created), reference counts are changed with ordinary loads and stores,
 * the name-table and interning mutexes are not taken, and values are
 * pooled in a plain static pool instead of a thread_local one.  Once the
 * flag is set it is never cleared.
 *
 * This is safe because only the main thread exists until the flag is set,
 * the flag is set before the first worker thread is created (thread
 * creation synchronises-with the start of the new thread, so workers always
 * see it set), and the main thread sets it itself.  Plain stores made
 * before the flag is set are visible to atomic operations made after it.
 */
extern std::atomic<bool> g_MCFoundationThreaded;

static inline bool __MCFoundationIsThreaded(void)
{
    return g_MCFoundationThreaded.load(std::memory_order_relaxed);
}

static inline uint32_t __MCRefFetchAddRelaxed(uint32_t *p_value, uint32_t p_amount)
{
    if (!__MCFoundationIsThreaded())
    {
        uint32_t t_old = *p_value;
        *p_value = t_old + p_amount;
        return t_old;
    }
    return __MCAtomicFetchAddRelaxed(p_value, p_amount);
}

static inline uint32_t __MCRefFetchSubRelease(uint32_t *p_value, uint32_t p_amount)
{
    if (!__MCFoundationIsThreaded())
    {
        uint32_t t_old = *p_value;
        *p_value = t_old - p_amount;
        return t_old;
    }
    return __MCAtomicFetchSubRelease(p_value, p_amount);
}

/* Locks p_mutex only once threading has been enabled.  The decision is made
 * once, at construction, and remembered, so lock and unlock always match. */
struct __MCOptionalLock
{
    std::recursive_mutex *m;
    explicit __MCOptionalLock(std::recursive_mutex& p_mutex)
        : m(__MCFoundationIsThreaded() ? &p_mutex : nullptr)
    {
        if (m)
            m->lock();
    }
    ~__MCOptionalLock()
    {
        if (m)
            m->unlock();
    }
    __MCOptionalLock(const __MCOptionalLock&) = delete;
    __MCOptionalLock& operator=(const __MCOptionalLock&) = delete;
};

#endif /* MC_FOUNDATION_ATOMIC_H */
