// Deterministic synthetic TradingCore workloads shared by the G11-OPT ARM
// firmware and the host CPU benchmark.  No live market data or real orders.
#ifndef G11_WORKLOADS_H
#define G11_WORKLOADS_H

#include <stdint.h>

#define G11_WL_MIXA      0u
#define G11_WL_MODEB     1u
#define G11_WL_OFI       2u
#define G11_WL_FIXED     3u
#define G11_WL_MICRO     4u
#define G11_WL_RISK      5u

static inline uint64_t g11opt_lfsr64(uint64_t *s) {
  uint64_t x = *s;
  x ^= x << 13; x ^= x >> 7; x ^= x << 17;
  *s = x;
  return x;
}

static inline uint64_t g11opt_hdr(uint32_t ver, uint32_t eng, uint32_t seq,
                                  uint32_t flags, uint32_t plen) {
  return ((uint64_t)ver << 56) | ((uint64_t)eng << 48) |
         ((uint64_t)(seq & 0xFFFFu) << 32) |
         ((uint64_t)(flags & 0xFFFFu) << 16) | (uint64_t)(plen & 0xFFFFu);
}

static inline void g11opt_put_packet(uint64_t *buf, uint32_t idx, uint64_t hdr,
                                     uint64_t w1, uint64_t w2, uint64_t w3,
                                     uint64_t w4, uint64_t w5) {
  volatile uint64_t *p = buf + (uint64_t)idx * 8u;
  p[0] = hdr; p[1] = w1; p[2] = w2; p[3] = w3;
  p[4] = w4; p[5] = w5; p[6] = 0; p[7] = 0;
}

// Fill n 8-word packets.  Returns the number of malformed packets emitted.
static inline uint32_t g11opt_generate(uint64_t *buf, uint32_t workload,
                                       uint32_t n, uint64_t seed) {
  uint64_t s = seed ? seed : 1ULL;
  uint32_t bad = 0;
  if (workload == G11_WL_MIXA) {
    for (uint32_t i = 0; i < n; i++) {
      uint32_t seq = i + 1;
      uint32_t eng = i & 3u;
      uint64_t hdr, w1 = 0, w2 = 0, w3 = 0, w4 = 0, w5 = 0;
      if ((i % 97u) == 0) {
        g11opt_put_packet(buf, i, g11opt_hdr(2, eng, seq, 0, 4), 1, 2, 3, 4, 0);
        bad++; continue;
      }
      if ((i % 89u) == 0) {
        g11opt_put_packet(buf, i, g11opt_hdr(1, 9, seq, 0, 4), 1, 2, 3, 4, 0);
        bad++; continue;
      }
      if ((i % 83u) == 0) {
        g11opt_put_packet(buf, i, g11opt_hdr(1, eng, seq, 0, 3), 1, 2, 3, 0, 0);
        bad++; continue;
      }
      if (eng == 0) {
        uint64_t bp = 10000000000ULL + (uint64_t)(i % 7u) * 1000000ULL;
        hdr = g11opt_hdr(1, 0, seq, 0, 4);
        w1 = bp; w2 = ((i % 13u) + 1u) * 10000u;
        w3 = bp + 1000000ULL; w4 = ((i % 17u) + 1u) * 10000u;
      } else if (eng == 1) {
        int64_t a = (int64_t)g11opt_lfsr64(&s);
        int64_t b = (int64_t)g11opt_lfsr64(&s);
        hdr = g11opt_hdr(1, 1, seq, 0, 2);
        w1 = (uint64_t)a; w2 = (uint64_t)b;
      } else if (eng == 2) {
        uint64_t bp = 10000000000ULL + (uint64_t)(i % 5u) * 1000000ULL;
        hdr = g11opt_hdr(1, 2, seq, 0, 4);
        w1 = bp;
        w2 = ((i % 53u) == 0) ? 0ULL : (((i % 19u) + 1u) * 10000u);
        w3 = bp + 1000000ULL;
        w4 = ((i % 23u) == 0) ? 0ULL : (((i % 29u) + 1u) * 10000u);
      } else {
        hdr = g11opt_hdr(1, 3, seq, (i & 7u), 4);
        w1 = 10000000ULL;
        w2 = 10000000000ULL;
        w3 = (uint64_t)(int64_t)((int32_t)(i % 3u) - 1) * 1000000ULL;
        w4 = (uint64_t)(i % 5u) * 1000000ULL;
      }
      g11opt_put_packet(buf, i, hdr, w1, w2, w3, w4, w5);
    }
  } else if (workload == G11_WL_MODEB) {
    uint64_t bp = 10000000000ULL;
    for (uint32_t i = 0; i < n; i++) {
      uint32_t seq = i + 1;
      uint32_t instr = ((i % 11u) == 0) ? 1u : 0u;
      if ((i % 13u) == 0) instr = 4u;
      if ((i % 17u) == 0) bp = 10000000000ULL;
      else if ((i % 3u) == 0) bp += ((g11opt_lfsr64(&s) & 1u) ? 1000000ULL : 0ULL);
      else bp -= ((g11opt_lfsr64(&s) & 1u) ? 1000000ULL : 0ULL);
      if (bp < 9000000000ULL) bp = 9000000000ULL;
      uint64_t ap = bp + 1000000ULL;
      if ((i % 19u) == 0) ap += 1ULL;
      uint64_t bq = ((i % 23u) == 0) ? 0ULL : (((i % 31u) + 1u) * 10000u);
      uint64_t aq = ((i % 23u) == 0) ? 0ULL : (((i % 37u) + 1u) * 10000u);
      g11opt_put_packet(buf, i, g11opt_hdr(1, 4, seq, instr, 5),
                        1000u + i, bp, bq, ap, aq);
    }
  } else if (workload == G11_WL_OFI) {
    for (uint32_t i = 0; i < n; i++) {
      uint64_t bp = 10000000000ULL + (uint64_t)(i % 7u) * 1000000ULL;
      uint64_t ap = bp + 1000000ULL;
      g11opt_put_packet(buf, i, g11opt_hdr(1, 0, i + 1, 0, 4),
                        bp, ((i % 13u) + 1u) * 10000u,
                        ap, ((i % 17u) + 1u) * 10000u, 0);
    }
  } else if (workload == G11_WL_FIXED) {
    for (uint32_t i = 0; i < n; i++) {
      uint64_t a = g11opt_lfsr64(&s);
      uint64_t b = g11opt_lfsr64(&s);
      g11opt_put_packet(buf, i, g11opt_hdr(1, 1, i + 1, 0, 2), a, b, 0, 0, 0);
    }
  } else if (workload == G11_WL_MICRO) {
    for (uint32_t i = 0; i < n; i++) {
      uint64_t bp = 10000000000ULL + (uint64_t)(i % 5u) * 1000000ULL;
      uint64_t bq = ((i % 53u) == 0) ? 0ULL : (((i % 19u) + 1u) * 10000u);
      uint64_t aq = ((i % 23u) == 0) ? 0ULL : (((i % 29u) + 1u) * 10000u);
      g11opt_put_packet(buf, i, g11opt_hdr(1, 2, i + 1, 0, 4),
                        bp, bq, bp + 1000000ULL, aq, 0);
    }
  } else { // G11_WL_RISK
    for (uint32_t i = 0; i < n; i++) {
      g11opt_put_packet(buf, i, g11opt_hdr(1, 3, i + 1, i & 7u, 4),
                        10000000ULL, 10000000000ULL,
                        (uint64_t)(int64_t)((int32_t)(i % 3u) - 1) * 1000000ULL,
                        (uint64_t)(i % 5u) * 1000000ULL, 0);
    }
  }
  return bad;
}

#endif
