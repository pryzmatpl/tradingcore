// Bare-metal Cortex-A9 cache maintenance and barriers.
#ifndef G11_CACHE_H
#define G11_CACHE_H

#include <stdint.h>
#include <stddef.h>

static inline void dsb(void) { __asm__ volatile("dsb" ::: "memory"); }
static inline void dmb(void) { __asm__ volatile("dmb" ::: "memory"); }
static inline void isb(void) { __asm__ volatile("isb" ::: "memory"); }

// Clean+invalidate the entire L1 data cache by set/way.  Safe with caches
// disabled as well (no lines are dirty).  The Zynq HP port is not coherent,
// so software must clean inputs before DMA and invalidate outputs after DMA.
int dcache_enabled(void);
void dcache_clean_invalidate_all(void);
void dcache_clean_range(void *addr, size_t len);
void dcache_invalidate_range(void *addr, size_t len);
void cache_sync(void);

#endif
