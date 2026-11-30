// The engine's guest heap (dlmalloc mspaces in libKRAS.so) with slack after every block. The 2012 texture
// loader reads a texture's whole mip chain into a buffer sized for its top level (a 64x64 DXT1 texture:
// 2744 bytes into 2048), overwriting the next block's header. On Android the overrun happens to land
// somewhere harmless; here it corrupted the heap during the first load. With half a block of slack
// (+256 bytes) the mip chain always fits.
#include <stdint.h>
#include <stddef.h>
#include "host_syms.h"

static size_t pad(size_t n) { return n + n / 2 + 256; }

// The original functions: their first three instructions (moved out by the hook) run in asm.S, which then
// continues at the fourth.
void *guestheap_malloc_orig(void *msp, size_t n);
void *guestheap_realloc_orig(void *msp, void *p, size_t n);
uintptr_t guestheap_malloc_cont, guestheap_realloc_cont;

static void *hook_malloc(void *msp, size_t n) { return guestheap_malloc_orig(msp, pad(n)); }
static void *hook_realloc(void *msp, void *p, size_t n) { return guestheap_realloc_orig(msp, p, pad(n)); }

void guestheap_install(uintptr_t hostBase) {
    guestheap_malloc_cont = hostBase + ELF_host_mspace_malloc + 12;
    guestheap_realloc_cont = hostBase + ELF_host_mspace_realloc + 12;
    *(void **)(hostBase + HOOK_host_mspace_malloc) = (void *)hook_malloc;
    *(void **)(hostBase + HOOK_host_mspace_realloc) = (void *)hook_realloc;
}
