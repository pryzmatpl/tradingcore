#include "cache.h"

int dcache_enabled(void) {
  uint32_t sctlr;
  __asm__ volatile("mrc p15, 0, %0, c1, c0, 0" : "=r"(sctlr));
  return (sctlr & 4u) != 0u;
}

void dcache_clean_invalidate_all(void) {
  uint32_t ccsidr, sets, ways, line_size, way, set;
  __asm__ volatile("mrc p15, 0, %0, c0, c0, 1" : "=r"(ccsidr));
  sets = ((ccsidr >> 13) & 0x7FFF) + 1;
  ways = ((ccsidr >> 3) & 0x3FF) + 1;
  line_size = 1u << ((ccsidr & 7) + 4);
  for (way = 0; way < ways; way++) {
    for (set = 0; set < sets; set++) {
      uint32_t val = (way << 30) | (set << (line_size == 64 ? 6 :
                    line_size == 32 ? 5 : 4));
      __asm__ volatile("mcr p15, 0, %0, c7, c14, 2" :: "r"(val) : "memory");
    }
  }
  dsb();
  isb();
}

void dcache_clean_range(void *addr, size_t len) {
  if (!dcache_enabled()) { dsb(); return; }
  uintptr_t p = ((uintptr_t)addr) & ~(uintptr_t)31;
  uintptr_t end = ((uintptr_t)addr + len + 31) & ~(uintptr_t)31;
  while (p < end) {
    __asm__ volatile("mcr p15, 0, %0, c7, c10, 1" :: "r"((uint32_t)p) : "memory");
    p += 32;
  }
  dsb();
}

void dcache_invalidate_range(void *addr, size_t len) {
  if (!dcache_enabled()) { dsb(); isb(); return; }
  uintptr_t p = ((uintptr_t)addr) & ~(uintptr_t)31;
  uintptr_t end = ((uintptr_t)addr + len + 31) & ~(uintptr_t)31;
  while (p < end) {
    __asm__ volatile("mcr p15, 0, %0, c7, c6, 1" :: "r"((uint32_t)p) : "memory");
    p += 32;
  }
  dsb();
  isb();
}

void cache_sync(void) {
  dsb();
  isb();
}
