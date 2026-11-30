// Dynarmic::SpinLock::Lock/Unlock run lock code that dynarmic generates at start-up into its JIT page; iOS
// can't execute that (mmap gives plain memory), and the runtime takes the lock when a guest thread exits.
// The same lock natively: one 32-bit word, 0 free, 1 held.
#include <stdatomic.h>
#include <stdint.h>
#include <sched.h>
#include "host_syms.h"

static void spin_lock(_Atomic uint32_t *s) {
    while (atomic_exchange_explicit(s, 1, memory_order_acquire))
        while (atomic_load_explicit(s, memory_order_relaxed)) sched_yield();
}
static void spin_unlock(_Atomic uint32_t *s) { atomic_store_explicit(s, 0, memory_order_release); }

void spinlock_install(uintptr_t hostBase) {
    *(void **)(hostBase + HOOK_host__ZN8Dynarmic8SpinLock4LockEv) = (void *)spin_lock;
    *(void **)(hostBase + HOOK_host__ZN8Dynarmic8SpinLock6UnlockEv) = (void *)spin_unlock;
}
