// TradingCore G11 bare-metal PS application (ARM Cortex-A9).
//
// Capabilities:
//  - Zynq SLCR unlock / PS-PL level shifter and AXI reset release
//  - AXI-Lite register access (ID/version, counters, e-stop, watchdog, DMA)
//  - explicit cache maintenance and barriers around non-coherent HP DMA
//  - native CPU reference for all four engines and the integrated Mode B flow
//  - Mode A / Mode B streaming verification and benchmark capture
//  - mailbox command interface for a host harness (no UART required)
//
// The default bring-up image runs with MMU/caches off (safe physical-address
// bring-up); cache maintenance routines are still executed around every DMA
// buffer and buffers are 64-byte aligned.  The same maintenance calls are the
// required ones if caches are enabled by a later variant.
#include <stdint.h>
#include <stddef.h>
#include "g11_regs.h"
#include "cache.h"
#include "g11_math.h"
#include "g11_ref.h"
#include "g11_workloads.h"

#define MAILBOX_BASE 0x04100000u
#define IN_BUF_BASE  0x05000000u
#define OUT_BUF_BASE 0x06000000u
#define LAT_BUF_BASE 0x04200000u
#define MAX_PACKETS  16384u

typedef struct {
  uint32_t magic, ready, cmd, last_cmd, done, status;
  uint32_t id, version, capabilities;
  uint32_t cpu_selftest;
  uint32_t mode_a_ok, mode_a_packets, mode_a_err;
  uint32_t mode_a_exp_lo, mode_a_exp_hi, mode_a_act_lo, mode_a_act_hi;
  uint32_t mode_b_ok, mode_b_events, mode_b_err;
  uint32_t mode_b_exp_lo, mode_b_exp_hi, mode_b_act_lo, mode_b_act_hi;
  uint32_t estop_ok, watchdog_ok, dma_abort_ok, reset_ok;
  uint32_t dma_job_status, dma_error_code, fifo_ovf, hw_error_count;
  uint32_t hw_pkts_submitted, hw_pkts_completed, hw_pkts_error;
  uint32_t hw_eng0, hw_eng1, hw_eng2, hw_eng3, hw_eng4;
  uint32_t cpu_cycles_a_lo, cpu_cycles_a_hi;
  uint32_t e2e_cycles_a_lo, e2e_cycles_a_hi;
  uint32_t pl_cycles_a_lo, pl_cycles_a_hi;
  uint32_t cpu_cycles_b_lo, cpu_cycles_b_hi;
  uint32_t e2e_cycles_b_lo, e2e_cycles_b_hi;
  uint32_t pl_cycles_b_lo, pl_cycles_b_hi;
  uint32_t lat_count, lat_min, lat_max;
  uint32_t synth_label; // 0x53594E54 "SYNT" for synthetic workloads
} g11_mailbox_t;

static volatile g11_mailbox_t *const mb = (volatile g11_mailbox_t *)MAILBOX_BASE;

#define OPT_MB_BASE      0x04100100u
#define OPT_PS_HIST_BASE 0x04200000u
#define OPT_PL_HIST_BASE 0x04280000u
#define OPT_HIST_BINS    16384u

typedef struct {
  uint32_t magic, version, ready, cmd, last_cmd, done, status;
  uint32_t workload, count, repeats;
  uint32_t passes, fails, mismatches;
  uint32_t pl_cycles_total_lo, pl_cycles_total_hi;
  uint32_t ps_cycles_total_lo, ps_cycles_total_hi;
  uint32_t cpu_cycles_total_lo, cpu_cycles_total_hi;
  uint32_t pl_last_job_lo, pl_last_job_hi;
  uint32_t ps_hist_count, ps_hist_min, ps_hist_max;
  uint32_t ps_hist_p50, ps_hist_p90, ps_hist_p99, ps_hist_p999;
  uint32_t ps_hist_mean_x100, ps_hist_stdev_x100;
  uint32_t pl_hist_count, pl_hist_min, pl_hist_max;
  uint32_t pl_hist_p50, pl_hist_p90, pl_hist_p99, pl_hist_p999;
  uint32_t pl_hist_mean_x100, pl_hist_stdev_x100;
  uint32_t hist_bin_width, hist_bins;
  uint32_t submit_lo, submit_hi, cache_lo, cache_hi;
  uint32_t wait_lo, wait_hi, result_lo, result_hi;
  uint32_t exp_digest_lo, exp_digest_hi, act_digest_lo, act_digest_hi;
  uint32_t timer_hz, pl_hz, ratio_x1000;
  uint32_t hw_dma_beats_read, hw_dma_beats_written;
  uint32_t hw_pkts_submitted, hw_pkts_completed, hw_pkts_error;
  uint32_t hw_eng0, hw_eng1, hw_eng2, hw_eng3, hw_eng4;
  uint32_t hw_fifo_ovf, hw_error_count, hw_stall_cycles;
  uint32_t hw_reset_count, hw_dma_abort_count;
  uint32_t reserved[8];
} g11_opt_mb_t;

static volatile g11_opt_mb_t *const omb = (volatile g11_opt_mb_t *)OPT_MB_BASE;

void *memset(void *dst, int c, size_t n) {
  uint8_t *p = (uint8_t *)dst;
  while (n--) *p++ = (uint8_t)c;
  return dst;
}
void *memcpy(void *dst, const void *src, size_t n) {
  uint8_t *d = (uint8_t *)dst;
  const uint8_t *s = (const uint8_t *)src;
  while (n--) *d++ = *s++;
  return dst;
}

static inline uint32_t reg_read(uint32_t off) { return G11_REG(off); }
static inline void reg_write(uint32_t off, uint32_t v) { G11_REG(off) = v; dsb(); }

static uint64_t global_timer64(void) {
  volatile uint32_t *lo = (volatile uint32_t *)0xF8F00200u;
  volatile uint32_t *hi = (volatile uint32_t *)0xF8F00204u;
  uint32_t h1, l, h2;
  do { h1 = *hi; l = *lo; h2 = *hi; } while (h1 != h2);
  return ((uint64_t)h2 << 32) | l;
}

static uint64_t pl_timestamp64(void) {
  uint32_t h1, l, h2;
  do {
    h1 = reg_read(G11_TIMESTAMP_HI);
    l = reg_read(G11_TIMESTAMP_LO);
    h2 = reg_read(G11_TIMESTAMP_HI);
  } while (h1 != h2);
  return ((uint64_t)h2 << 32) | l;
}

static void pl_init(void) {
  *(volatile uint32_t *)0xF8000008u = 0xDF0Du; // SLCR unlock
  dsb();
  *(volatile uint32_t *)0xF8000900u = 0xFu;    // enable PS<->PL level shifters
  dsb();
  *(volatile uint32_t *)0xF8000240u = 0x0u;    // release PS-PL AXI resets
  dsb();
}

static uint32_t wait_dma(uint32_t max_polls) {
  uint32_t st = 0;
  for (uint32_t i = 0; i < max_polls; i++) {
    st = reg_read(G11_DMA_JOB_STATUS);
    if (!(st & 1u)) return st;
  }
  return st;
}

static uint32_t run_dma(uint32_t src, uint32_t dst, uint32_t beats) {
  uint32_t st;
  dcache_clean_range((void *)src, (size_t)beats * 8u);
  dcache_clean_range((void *)dst, (size_t)beats * 8u);
  dmb();
  reg_write(G11_DMA_SRC, src);
  reg_write(G11_DMA_DST, dst);
  reg_write(G11_DMA_BEATS, beats);
  reg_write(G11_DMA_CTRL, 1u);
  st = wait_dma(20000000u);
  dsb();
  dcache_invalidate_range((void *)dst, (size_t)beats * 8u);
  return st;
}

static uint64_t digest_words(const uint64_t *w, uint32_t n) {
  uint64_t h = 0xCBF29CE484222325ULL;
  for (uint32_t i = 0; i < n; i++) {
    h ^= w[i];
    h *= 0x100000001B3ULL;
  }
  return h;
}

static void generate_mode_a(uint32_t n, uint64_t seed) {
  g11opt_generate((uint64_t *)IN_BUF_BASE, G11_WL_MIXA, n, seed);
}

static void generate_mode_b(uint32_t n, uint64_t seed) {
  g11opt_generate((uint64_t *)IN_BUF_BASE, G11_WL_MODEB, n, seed);
}

static int cpu_selftest(void) {
  static const uint64_t in0[8] = {0x0101000100000002ULL, 0x0000000100000000ULL, 0x0000000200000000ULL, 0, 0, 0, 0, 0};
  static const uint64_t in1[8] = {0x0102000200000004ULL, 100, 10, 101, 20, 0, 0, 0};
  static const uint64_t in2[8] = {0x0103000300010004ULL, 10000000ULL, 10000000000ULL, 0, 0, 0, 0, 0};
  static const uint64_t in3[8] = {0x0100000400000004ULL, 100, 10, 101, 20, 0, 0, 0};
  static const uint64_t in4[8] = {0x0100000500000004ULL, 102, 15, 103, 25, 0, 0, 0};
  g11_config_t cfg;
  g11_ref_t r;
  uint64_t out[8];
  g11_config_defaults(&cfg);
  cfg.ctrl = 0x3F;
  g11_ref_init(&r, &cfg);
  g11_ref_process(&r, in0, out);
  if (out[0] != 0x0101000100000000ULL || out[1] != 0x0000000200000000ULL) return 1;
  g11_ref_process(&r, in1, out);
  if (out[0] != 0x0102000200000000ULL || out[1] != 100ULL) return 2;
  g11_ref_process(&r, in2, out);
  if (out[0] != 0x0103000300000000ULL || out[1] != 1ULL) return 3;
  g11_ref_process(&r, in3, out);
  if (out[0] != 0x0100000400000000ULL || out[1] != 0ULL) return 4;
  g11_ref_process(&r, in4, out);
  if (out[0] != 0x0100000500000000ULL || out[1] != 0x23ULL) return 5;
  return 0;
}

static uint32_t verify_mode_a(uint32_t n, uint32_t *exp_lo, uint32_t *exp_hi,
                              uint32_t *act_lo, uint32_t *act_hi,
                              uint32_t *cpu_lo, uint32_t *cpu_hi,
                              uint32_t *e2e_lo, uint32_t *e2e_hi,
                              uint32_t *pl_lo, uint32_t *pl_hi) {
  g11_config_t cfg;
  g11_ref_t ref;
  uint64_t out[8];
  uint64_t exp_dig, act_dig;
  uint64_t t0, t1, t2, t3, p0, p1;
  uint32_t st;
  g11_config_defaults(&cfg);
  cfg.ctrl = 0x3F;
  generate_mode_a(n, 0x123456789ABCDEF1ULL);
  g11_ref_init(&ref, &cfg);
  t0 = global_timer64();
  for (uint32_t i = 0; i < n; i++) {
    const uint64_t *in = (const uint64_t *)(IN_BUF_BASE + i * 64u);
    g11_ref_process(&ref, in, out);
  }
  t1 = global_timer64();
  // Recompute expected digest from a second reference pass without a buffer.
  {
    g11_ref_t ref2;
    g11_ref_init(&ref2, &cfg);
    uint64_t h = 0xCBF29CE484222325ULL;
    for (uint32_t i = 0; i < n; i++) {
      const uint64_t *in = (const uint64_t *)(IN_BUF_BASE + i * 64u);
      g11_ref_process(&ref2, in, out);
      for (int k = 0; k < 8; k++) { h ^= out[k]; h *= 0x100000001B3ULL; }
    }
    exp_dig = h;
  }
  t2 = global_timer64();
  p0 = pl_timestamp64();
  st = run_dma(IN_BUF_BASE, OUT_BUF_BASE, n * 8u);
  p1 = pl_timestamp64();
  t3 = global_timer64();
  act_dig = digest_words((const uint64_t *)OUT_BUF_BASE, n * 8u);
  *exp_lo = (uint32_t)exp_dig; *exp_hi = (uint32_t)(exp_dig >> 32);
  *act_lo = (uint32_t)act_dig; *act_hi = (uint32_t)(act_dig >> 32);
  *cpu_lo = (uint32_t)(t1 - t0); *cpu_hi = (uint32_t)((t1 - t0) >> 32);
  *e2e_lo = (uint32_t)(t3 - t2); *e2e_hi = (uint32_t)((t3 - t2) >> 32);
  *pl_lo = (uint32_t)(p1 - p0); *pl_hi = (uint32_t)((p1 - p0) >> 32);
  if (st & 1u) return 100;
  if (st & 4u) return 101;
  if (st & 8u) return 102;
  if (exp_dig != act_dig) return 103;
  if (reg_read(G11_FIFO_OVF) != 0) return 104;
  if (reg_read(G11_PKTS_COMPLETED) != n) return 105;
  if (reg_read(G11_PKTS_SUBMITTED) != n) return 106;
  if (reg_read(G11_PKTS_ERROR) != ref.counters.packets_error) return 107;
  return 0;
}

static uint32_t verify_mode_b(uint32_t n, uint32_t *exp_lo, uint32_t *exp_hi,
                              uint32_t *act_lo, uint32_t *act_hi,
                              uint32_t *cpu_lo, uint32_t *cpu_hi,
                              uint32_t *e2e_lo, uint32_t *e2e_hi,
                              uint32_t *pl_lo, uint32_t *pl_hi) {
  g11_config_t cfg;
  g11_ref_t ref, ref2;
  uint64_t out[8];
  uint64_t exp_dig, act_dig;
  uint64_t t0, t1, t2, t3, p0, p1;
  uint32_t st;
  g11_config_defaults(&cfg);
  cfg.ctrl = 0x3F;
  generate_mode_b(n, 0x0F1E2D3C4B5A6978ULL);
  g11_ref_init(&ref, &cfg);
  t0 = global_timer64();
  for (uint32_t i = 0; i < n; i++) {
    const uint64_t *in = (const uint64_t *)(IN_BUF_BASE + i * 64u);
    g11_ref_process(&ref, in, out);
  }
  t1 = global_timer64();
  g11_ref_init(&ref2, &cfg);
  {
    uint64_t h = 0xCBF29CE484222325ULL;
    for (uint32_t i = 0; i < n; i++) {
      const uint64_t *in = (const uint64_t *)(IN_BUF_BASE + i * 64u);
      g11_ref_process(&ref2, in, out);
      for (int k = 0; k < 8; k++) { h ^= out[k]; h *= 0x100000001B3ULL; }
    }
    exp_dig = h;
  }
  t2 = global_timer64();
  p0 = pl_timestamp64();
  st = run_dma(IN_BUF_BASE, OUT_BUF_BASE, n * 8u);
  p1 = pl_timestamp64();
  t3 = global_timer64();
  act_dig = digest_words((const uint64_t *)OUT_BUF_BASE, n * 8u);
  *exp_lo = (uint32_t)exp_dig; *exp_hi = (uint32_t)(exp_dig >> 32);
  *act_lo = (uint32_t)act_dig; *act_hi = (uint32_t)(act_dig >> 32);
  *cpu_lo = (uint32_t)(t1 - t0); *cpu_hi = (uint32_t)((t1 - t0) >> 32);
  *e2e_lo = (uint32_t)(t3 - t2); *e2e_hi = (uint32_t)((t3 - t2) >> 32);
  *pl_lo = (uint32_t)(p1 - p0); *pl_hi = (uint32_t)((p1 - p0) >> 32);
  if (st & 1u) return 200;
  if (st & 4u) return 201;
  if (st & 8u) return 202;
  if (exp_dig != act_dig) return 203;
  if (reg_read(G11_FIFO_OVF) != 0) return 204;
  if (reg_read(G11_INPUT_EVENTS) != ref.counters.input_events) return 205;
  if (reg_read(G11_RISK_CHECKS) != ref.counters.risk_checks) return 206;
  if (reg_read(G11_ORDERS_ACCEPTED) != ref.counters.accepted) return 207;
  if (reg_read(G11_ORDERS_REJECTED) != ref.counters.rejected) return 208;
  if (reg_read(G11_DECISIONS_REJECTED) != ref.counters.decisions_rejected) return 209;
  return 0;
}

static int test_safety(void) {
  reg_write(G11_EMERGENCY_STOP, 1);
  if (!(reg_read(G11_EMERGENCY_STOP) & 1u)) return 1;
  reg_write(G11_CTRL, G11_CTRL_ALL | 0x80u); // soft reset, e-stop must stay sticky
  for (volatile uint32_t i = 0; i < 200; i++) {}
  if (!(reg_read(G11_EMERGENCY_STOP) & 1u)) return 2;
  reg_write(G11_EMERGENCY_CLEAR, 0xDEADBEEFu);
  if (!(reg_read(G11_EMERGENCY_STOP) & 1u)) return 3;
  reg_write(G11_EMERGENCY_CLEAR, G11_EMERGENCY_MAGIC);
  if (reg_read(G11_EMERGENCY_STOP) & 1u) return 4;
  reg_write(G11_CTRL, G11_CTRL_ALL | 0x40u); // watchdog enable
  reg_write(G11_WATCHDOG_TIMEOUT, 32);
  for (volatile uint32_t i = 0; i < 200; i++) {}
  if (!(reg_read(G11_STATUS) & 2u)) return 5;
  reg_write(G11_EMERGENCY_CLEAR, G11_EMERGENCY_MAGIC);
  reg_write(G11_CTRL, G11_CTRL_ALL);
  return 0;
}

static int test_dma_recovery(void) {
  uint32_t st;
  generate_mode_a(64, 0x1122334455667788ULL);
  reg_write(G11_CTRL, G11_CTRL_ALL);
  reg_write(G11_DMA_CTRL, 4); // clear status
  dcache_clean_range((void *)IN_BUF_BASE, 64u * 64u);
  reg_write(G11_DMA_SRC, IN_BUF_BASE);
  reg_write(G11_DMA_DST, OUT_BUF_BASE);
  reg_write(G11_DMA_BEATS, 64u * 8u);
  reg_write(G11_DMA_CTRL, 1);
  for (volatile uint32_t i = 0; i < 20; i++) {}
  reg_write(G11_DMA_CTRL, 2); // manual abort
  for (volatile uint32_t i = 0; i < 2000; i++) {}
  st = reg_read(G11_DMA_JOB_STATUS);
  if (st & 1u) return 1;
  if (!(st & 8u)) return 2;
  // Soft reset while a job is active, then a normal job must complete.
  reg_write(G11_DMA_CTRL, 4);
  reg_write(G11_DMA_SRC, IN_BUF_BASE);
  reg_write(G11_DMA_DST, OUT_BUF_BASE);
  reg_write(G11_DMA_BEATS, 64u * 8u);
  reg_write(G11_DMA_CTRL, 1);
  for (volatile uint32_t i = 0; i < 5; i++) {}
  reg_write(G11_CTRL, G11_CTRL_ALL | 0x80u);
  for (volatile uint32_t i = 0; i < 2000; i++) {}
  reg_write(G11_CTRL, G11_CTRL_ALL);
  st = run_dma(IN_BUF_BASE, OUT_BUF_BASE, 16u * 8u);
  if (!(st & 2u)) return 3;
  return 0;
}

static void run_latency_probe(uint32_t iterations) {
  uint32_t n = 0;
  uint32_t minv = 0xFFFFFFFFu, maxv = 0;
  generate_mode_a(1, 0xCAFEBABE12345678ULL);
  reg_write(G11_CTRL, G11_CTRL_ALL);
  for (uint32_t i = 0; i < iterations && i < 256u; i++) {
    uint64_t t0 = global_timer64();
    uint32_t st = run_dma(IN_BUF_BASE, OUT_BUF_BASE, 8u);
    uint64_t t1 = global_timer64();
    if (st & 2u) {
      uint32_t dt = (uint32_t)(t1 - t0);
      ((volatile uint32_t *)LAT_BUF_BASE)[i] = dt;
      if (dt < minv) minv = dt;
      if (dt > maxv) maxv = dt;
      n++;
    }
  }
  mb->lat_count = n;
  mb->lat_min = minv;
  mb->lat_max = maxv;
}

static void run_verify_command(void) {
  uint32_t exp_lo, exp_hi, act_lo, act_hi;
  uint32_t c_lo, c_hi, e_lo, e_hi, p_lo, p_hi;
  uint32_t rc;
  mb->status = 0;
  mb->synth_label = 0x53594E54u; // "SYNT" synthetic
  mb->id = reg_read(G11_ID);
  mb->version = reg_read(G11_VERSION);
  mb->capabilities = reg_read(G11_CAPABILITIES);
  mb->cpu_selftest = (uint32_t)cpu_selftest();
  reg_write(G11_CTRL, G11_CTRL_ALL);
  rc = verify_mode_a(4096u, &exp_lo, &exp_hi, &act_lo, &act_hi,
                     &c_lo, &c_hi, &e_lo, &e_hi, &p_lo, &p_hi);
  mb->mode_a_ok = (rc == 0);
  mb->mode_a_packets = 4096;
  mb->mode_a_err = rc;
  mb->mode_a_exp_lo = exp_lo; mb->mode_a_exp_hi = exp_hi;
  mb->mode_a_act_lo = act_lo; mb->mode_a_act_hi = act_hi;
  mb->cpu_cycles_a_lo = c_lo; mb->cpu_cycles_a_hi = c_hi;
  mb->e2e_cycles_a_lo = e_lo; mb->e2e_cycles_a_hi = e_hi;
  mb->pl_cycles_a_lo = p_lo; mb->pl_cycles_a_hi = p_hi;
  mb->hw_pkts_submitted = reg_read(G11_PKTS_SUBMITTED);
  mb->hw_pkts_completed = reg_read(G11_PKTS_COMPLETED);
  mb->hw_pkts_error = reg_read(G11_PKTS_ERROR);
  mb->hw_eng0 = reg_read(G11_ENG0_COMPLETED);
  mb->hw_eng1 = reg_read(G11_ENG1_COMPLETED);
  mb->hw_eng2 = reg_read(G11_ENG2_COMPLETED);
  mb->hw_eng3 = reg_read(G11_ENG3_COMPLETED);
  mb->hw_eng4 = reg_read(G11_ENG4_COMPLETED);
  mb->fifo_ovf = reg_read(G11_FIFO_OVF);
  mb->hw_error_count = reg_read(G11_ERROR_COUNT);

  rc = verify_mode_b(1024u, &exp_lo, &exp_hi, &act_lo, &act_hi,
                     &c_lo, &c_hi, &e_lo, &e_hi, &p_lo, &p_hi);
  mb->mode_b_ok = (rc == 0);
  mb->mode_b_events = 1024;
  mb->mode_b_err = rc;
  mb->mode_b_exp_lo = exp_lo; mb->mode_b_exp_hi = exp_hi;
  mb->mode_b_act_lo = act_lo; mb->mode_b_act_hi = act_hi;
  mb->cpu_cycles_b_lo = c_lo; mb->cpu_cycles_b_hi = c_hi;
  mb->e2e_cycles_b_lo = e_lo; mb->e2e_cycles_b_hi = e_hi;
  mb->pl_cycles_b_lo = p_lo; mb->pl_cycles_b_hi = p_hi;

  mb->estop_ok = (test_safety() == 0);
  mb->dma_abort_ok = (test_dma_recovery() == 0);
  mb->reset_ok = (reg_read(G11_RESET_COUNT) != 0);
  if (mb->cpu_selftest || !mb->mode_a_ok || !mb->mode_b_ok ||
      !mb->estop_ok || !mb->dma_abort_ok) mb->status = 1;
}

static void run_benchmark_command(void) {
  uint32_t exp_lo, exp_hi, act_lo, act_hi;
  uint32_t c_lo, c_hi, e_lo, e_hi, p_lo, p_hi;
  uint32_t rc;
  mb->status = 0;
  mb->synth_label = 0x53594E54u;
  reg_write(G11_CTRL, G11_CTRL_ALL);
  rc = verify_mode_a(16384u, &exp_lo, &exp_hi, &act_lo, &act_hi,
                     &c_lo, &c_hi, &e_lo, &e_hi, &p_lo, &p_hi);
  mb->mode_a_ok = (rc == 0); mb->mode_a_packets = 16384; mb->mode_a_err = rc;
  mb->mode_a_exp_lo = exp_lo; mb->mode_a_exp_hi = exp_hi;
  mb->mode_a_act_lo = act_lo; mb->mode_a_act_hi = act_hi;
  mb->cpu_cycles_a_lo = c_lo; mb->cpu_cycles_a_hi = c_hi;
  mb->e2e_cycles_a_lo = e_lo; mb->e2e_cycles_a_hi = e_hi;
  mb->pl_cycles_a_lo = p_lo; mb->pl_cycles_a_hi = p_hi;
  rc = verify_mode_b(4096u, &exp_lo, &exp_hi, &act_lo, &act_hi,
                     &c_lo, &c_hi, &e_lo, &e_hi, &p_lo, &p_hi);
  mb->mode_b_ok = (rc == 0); mb->mode_b_events = 4096; mb->mode_b_err = rc;
  mb->mode_b_exp_lo = exp_lo; mb->mode_b_exp_hi = exp_hi;
  mb->mode_b_act_lo = act_lo; mb->mode_b_act_hi = act_hi;
  mb->cpu_cycles_b_lo = c_lo; mb->cpu_cycles_b_hi = c_hi;
  mb->e2e_cycles_b_lo = e_lo; mb->e2e_cycles_b_hi = e_hi;
  mb->pl_cycles_b_lo = p_lo; mb->pl_cycles_b_hi = p_hi;
  run_latency_probe(128u);
  if (!mb->mode_a_ok || !mb->mode_b_ok) mb->status = 1;
}


static uint64_t isqrt64(uint64_t n) {
  uint64_t x, y;
  if (n == 0) return 0;
  x = n;
  y = (x + 1) >> 1;
  while (y < x) { x = y; y = (x + n / x) >> 1; }
  return x;
}

static void opt_hist_clear(volatile uint32_t *h, uint32_t bins) {
  for (uint32_t i = 0; i < bins; i++) h[i] = 0;
  dsb();
}

static uint32_t opt_hist_pct(volatile uint32_t *h, uint32_t bins, uint32_t count, uint32_t permille) {
  uint64_t target = ((uint64_t)count * permille + 999u) / 1000u;
  uint64_t cum = 0;
  for (uint32_t i = 0; i < bins; i++) {
    cum += h[i];
    if (cum >= target) return i;
  }
  return bins - 1;
}

static void opt_hist_summary(volatile uint32_t *h, uint32_t bins, uint32_t count,
                             uint32_t *mn, uint32_t *mx,
                             uint32_t *p50, uint32_t *p90, uint32_t *p99, uint32_t *p999,
                             uint32_t *mean_x100, uint32_t *stdev_x100) {
  uint64_t sum = 0, sumsq = 0;
  uint32_t lo = 0, hi = 0;
  int found = 0;
  for (uint32_t i = 0; i < bins; i++) {
    uint32_t c = h[i];
    if (c) {
      if (!found) { lo = i; found = 1; }
      hi = i;
      sum += (uint64_t)c * i;
      sumsq += (uint64_t)c * i * i;
    }
  }
  *mn = lo; *mx = hi;
  *p50 = opt_hist_pct(h, bins, count, 500u);
  *p90 = opt_hist_pct(h, bins, count, 900u);
  *p99 = opt_hist_pct(h, bins, count, 990u);
  *p999 = opt_hist_pct(h, bins, count, 999u);
  if (count == 0) { *mean_x100 = 0; *stdev_x100 = 0; return; }
  *mean_x100 = (uint32_t)((sum * 100u) / count);
  uint64_t num = sumsq * count - sum * sum;
  if (num == 0) { *stdev_x100 = 0; return; }
  // stdev_x100 = 100 * sqrt(num) / count, guarded against 64-bit overflow.
  if (num <= (0xFFFFFFFFFFFFFFFFULL / 10000ULL)) {
    *stdev_x100 = (uint32_t)(isqrt64(num * 10000ULL) / count);
  } else {
    uint64_t q = num / count;
    *stdev_x100 = (uint32_t)(isqrt64(q * 10000ULL) / isqrt64(count));
  }
}

static uint64_t opt_digest_output(uint32_t words) {
  return digest_words((const uint64_t *)OUT_BUF_BASE, words);
}

static uint64_t opt_cpu_expected_digest(uint32_t wl, uint32_t n) {
  g11_config_t cfg;
  g11_ref_t ref;
  uint64_t out[8];
  uint64_t h = 0xCBF29CE484222325ULL;
  g11_config_defaults(&cfg);
  cfg.ctrl = 0x3F;
  g11_ref_init(&ref, &cfg);
  for (uint32_t i = 0; i < n; i++) {
    const uint64_t *in = (const uint64_t *)(IN_BUF_BASE + i * 64u);
    g11_ref_process(&ref, in, out);
    for (int k = 0; k < 8; k++) { h ^= out[k]; h *= 0x100000001B3ULL; }
  }
  (void)wl;
  return h;
}

static uint32_t opt_calibrate(void) {
  static uint32_t calibrated = 0;
  static uint32_t ratio = 0;
  if (calibrated) return ratio;
  g11opt_generate((uint64_t *)IN_BUF_BASE, G11_WL_OFI, 4096u, 0x1122334455667788ULL);
  reg_write(G11_CTRL, G11_CTRL_ALL);
  dcache_clean_range((void *)IN_BUF_BASE, 4096u * 64u);
  dcache_clean_range((void *)OUT_BUF_BASE, 4096u * 64u);
  dmb();
  uint64_t t0 = global_timer64();
  reg_write(G11_DMA_SRC, IN_BUF_BASE);
  reg_write(G11_DMA_DST, OUT_BUF_BASE);
  reg_write(G11_DMA_BEATS, 4096u * 8u);
  reg_write(G11_DMA_CTRL, 1u);
  uint32_t st = wait_dma(20000000u);
  uint64_t t1 = global_timer64();
  uint32_t plc = reg_read(G11_DMA_LAST_CYCLES);
  (void)st;
  if (plc != 0 && t1 > t0) {
    uint64_t ps = t1 - t0;
    uint64_t r = (ps * 1000u) / plc;
    ratio = (uint32_t)r;
  }
  calibrated = 1;
  return ratio;
}

static void opt_fill_hw_counters(void) {
  omb->hw_dma_beats_read = reg_read(G11_DMA_BEATS_READ);
  omb->hw_dma_beats_written = reg_read(G11_DMA_BEATS_WRITTEN);
  omb->hw_pkts_submitted = reg_read(G11_PKTS_SUBMITTED);
  omb->hw_pkts_completed = reg_read(G11_PKTS_COMPLETED);
  omb->hw_pkts_error = reg_read(G11_PKTS_ERROR);
  omb->hw_eng0 = reg_read(G11_ENG0_COMPLETED);
  omb->hw_eng1 = reg_read(G11_ENG1_COMPLETED);
  omb->hw_eng2 = reg_read(G11_ENG2_COMPLETED);
  omb->hw_eng3 = reg_read(G11_ENG3_COMPLETED);
  omb->hw_eng4 = reg_read(G11_ENG4_COMPLETED);
  omb->hw_fifo_ovf = reg_read(G11_FIFO_OVF);
  omb->hw_error_count = reg_read(G11_ERROR_COUNT);
  omb->hw_stall_cycles = reg_read(G11_STALL_CYCLES);
  omb->hw_reset_count = reg_read(G11_RESET_COUNT);
  omb->hw_dma_abort_count = reg_read(G11_DMA_ABORT_COUNT);
}

static void opt_run_throughput(void) {
  uint32_t wl = omb->workload, n = omb->count, reps = omb->repeats;
  if (n == 0 || n > MAX_PACKETS) n = 1024;
  if (reps == 0) reps = 1;
  omb->workload = wl; omb->count = n; omb->repeats = reps;
  g11opt_generate((uint64_t *)IN_BUF_BASE, wl, n, 0x123456789ABCDEF1ULL);
  uint64_t exp_dig = opt_cpu_expected_digest(wl, n);
  uint32_t beats = n * 8u;
  reg_write(G11_CTRL, G11_CTRL_ALL);
  uint64_t ps_total = 0, pl_total = 0, cache_sum = 0, submit_sum = 0, wait_sum = 0, result_sum = 0;
  uint32_t passes = 0, fails = 0, mismatches = 0, last_st = 0, last_pl = 0;
  uint64_t last_act = 0;
  for (uint32_t r = 0; r < reps; r++) {
    uint64_t t0 = global_timer64();
    dcache_clean_range((void *)IN_BUF_BASE, (size_t)beats * 8u);
    dcache_clean_range((void *)OUT_BUF_BASE, (size_t)beats * 8u);
    dmb();
    uint64_t t1 = global_timer64();
    reg_write(G11_DMA_SRC, IN_BUF_BASE);
    reg_write(G11_DMA_DST, OUT_BUF_BASE);
    reg_write(G11_DMA_BEATS, beats);
    reg_write(G11_DMA_CTRL, 1u);
    uint64_t t2 = global_timer64();
    uint32_t st = wait_dma(20000000u);
    uint64_t t3 = global_timer64();
    dsb();
    dcache_invalidate_range((void *)OUT_BUF_BASE, (size_t)beats * 8u);
    uint64_t act = opt_digest_output(beats);
    uint64_t t4 = global_timer64();
    uint32_t plc = reg_read(G11_DMA_LAST_CYCLES);
    ps_total += t4 - t0;
    pl_total += plc;
    cache_sum += t1 - t0;
    submit_sum += t2 - t1;
    wait_sum += t3 - t2;
    result_sum += t4 - t3;
    last_st = st; last_pl = plc; last_act = act;
    if ((st & 1u) == 0 && (st & 4u) == 0 && (st & 8u) == 0) passes++; else fails++;
    if (act != exp_dig) mismatches++;
  }
  omb->passes = passes; omb->fails = fails; omb->mismatches = mismatches;
  omb->ps_cycles_total_lo = (uint32_t)ps_total; omb->ps_cycles_total_hi = (uint32_t)(ps_total >> 32);
  omb->pl_cycles_total_lo = (uint32_t)pl_total; omb->pl_cycles_total_hi = (uint32_t)(pl_total >> 32);
  omb->pl_last_job_lo = last_pl; omb->pl_last_job_hi = 0;
  omb->cache_lo = (uint32_t)cache_sum; omb->cache_hi = (uint32_t)(cache_sum >> 32);
  omb->submit_lo = (uint32_t)submit_sum; omb->submit_hi = (uint32_t)(submit_sum >> 32);
  omb->wait_lo = (uint32_t)wait_sum; omb->wait_hi = (uint32_t)(wait_sum >> 32);
  omb->result_lo = (uint32_t)result_sum; omb->result_hi = (uint32_t)(result_sum >> 32);
  omb->exp_digest_lo = (uint32_t)exp_dig; omb->exp_digest_hi = (uint32_t)(exp_dig >> 32);
  omb->act_digest_lo = (uint32_t)last_act; omb->act_digest_hi = (uint32_t)(last_act >> 32);
  omb->hist_bins = 0; omb->hist_bin_width = 0;
  omb->ps_hist_count = 0; omb->pl_hist_count = 0;
  opt_fill_hw_counters();
  omb->status = (fails || mismatches || (last_st & 4u) || (last_st & 8u)) ? 1 : 0;
}

static void opt_run_latency(void) {
  uint32_t wl = omb->workload, n = omb->count;
  if (n == 0) n = 100000;
  omb->workload = wl; omb->count = n;
  g11opt_generate((uint64_t *)IN_BUF_BASE, wl, 2u, 0x123456789ABCDEF1ULL);
  if (wl == G11_WL_MODEB || wl == G11_WL_MICRO) {
    volatile uint64_t *p = (volatile uint64_t *)IN_BUF_BASE;
    for (int k = 0; k < 8; k++) p[k] = p[8 + k];
  }
  g11_config_t cfg; g11_ref_t ref; uint64_t exp_out[8];
  g11_config_defaults(&cfg); cfg.ctrl = 0x3F; g11_ref_init(&ref, &cfg);
  g11_ref_process(&ref, (const uint64_t *)IN_BUF_BASE, exp_out);
  volatile uint32_t *ps_hist = (volatile uint32_t *)OPT_PS_HIST_BASE;
  volatile uint32_t *pl_hist = (volatile uint32_t *)OPT_PL_HIST_BASE;
  opt_hist_clear(ps_hist, OPT_HIST_BINS);
  opt_hist_clear(pl_hist, OPT_HIST_BINS);
  reg_write(G11_CTRL, G11_CTRL_ALL);
  // warmup
  for (uint32_t i = 0; i < 1000u; i++) {
    reg_write(G11_DMA_SRC, IN_BUF_BASE);
    reg_write(G11_DMA_DST, OUT_BUF_BASE);
    reg_write(G11_DMA_BEATS, 8u);
    reg_write(G11_DMA_CTRL, 1u);
    (void)wait_dma(2000000u);
  }
  uint64_t ps_sum = 0, pl_sum = 0, cache_sum = 0, submit_sum = 0, wait_sum = 0, result_sum = 0;
  uint32_t passes = 0, fails = 0, mismatches = 0, last_pl = 0, last_st = 0;
  for (uint32_t i = 0; i < n; i++) {
    uint64_t t0 = global_timer64();
    dcache_clean_range((void *)IN_BUF_BASE, 64u);
    dcache_clean_range((void *)OUT_BUF_BASE, 64u);
    dmb();
    uint64_t t1 = global_timer64();
    reg_write(G11_DMA_SRC, IN_BUF_BASE);
    reg_write(G11_DMA_DST, OUT_BUF_BASE);
    reg_write(G11_DMA_BEATS, 8u);
    reg_write(G11_DMA_CTRL, 1u);
    uint64_t t2 = global_timer64();
    uint32_t st = wait_dma(2000000u);
    uint64_t t3 = global_timer64();
    dsb();
    dcache_invalidate_range((void *)OUT_BUF_BASE, 64u);
    volatile uint64_t *out = (volatile uint64_t *)OUT_BUF_BASE;
    int match = 1;
    for (int k = 0; k < 8; k++) if (out[k] != exp_out[k]) match = 0;
    uint64_t t4 = global_timer64();
    uint32_t plc = reg_read(G11_DMA_LAST_CYCLES);
    uint64_t lat = t4 - t0;
    uint32_t b = (lat < OPT_HIST_BINS) ? (uint32_t)lat : (OPT_HIST_BINS - 1u);
    ps_hist[b]++;
    uint32_t pb = (plc < OPT_HIST_BINS) ? plc : (OPT_HIST_BINS - 1u);
    pl_hist[pb]++;
    ps_sum += lat;
    pl_sum += plc;
    cache_sum += t1 - t0;
    submit_sum += t2 - t1;
    wait_sum += t3 - t2;
    result_sum += t4 - t3;
    last_pl = plc; last_st = st;
    if ((st & 1u) == 0 && (st & 4u) == 0 && (st & 8u) == 0 && match) passes++;
    else { fails++; if (!match) mismatches++; }
  }
  dsb();
  uint32_t mn, mx, p50, p90, p99, p999, mean, stdev;
  opt_hist_summary(ps_hist, OPT_HIST_BINS, n, &mn, &mx, &p50, &p90, &p99, &p999, &mean, &stdev);
  omb->ps_hist_count = n; omb->ps_hist_min = mn; omb->ps_hist_max = mx;
  omb->ps_hist_p50 = p50; omb->ps_hist_p90 = p90; omb->ps_hist_p99 = p99; omb->ps_hist_p999 = p999;
  omb->ps_hist_mean_x100 = mean; omb->ps_hist_stdev_x100 = stdev;
  opt_hist_summary(pl_hist, OPT_HIST_BINS, n, &mn, &mx, &p50, &p90, &p99, &p999, &mean, &stdev);
  omb->pl_hist_count = n; omb->pl_hist_min = mn; omb->pl_hist_max = mx;
  omb->pl_hist_p50 = p50; omb->pl_hist_p90 = p90; omb->pl_hist_p99 = p99; omb->pl_hist_p999 = p999;
  omb->pl_hist_mean_x100 = mean; omb->pl_hist_stdev_x100 = stdev;
  omb->hist_bin_width = 1; omb->hist_bins = OPT_HIST_BINS;
  omb->passes = passes; omb->fails = fails; omb->mismatches = mismatches;
  omb->ps_cycles_total_lo = (uint32_t)ps_sum; omb->ps_cycles_total_hi = (uint32_t)(ps_sum >> 32);
  omb->pl_cycles_total_lo = (uint32_t)pl_sum; omb->pl_cycles_total_hi = (uint32_t)(pl_sum >> 32);
  omb->pl_last_job_lo = last_pl; omb->pl_last_job_hi = 0;
  omb->cache_lo = (uint32_t)cache_sum; omb->cache_hi = (uint32_t)(cache_sum >> 32);
  omb->submit_lo = (uint32_t)submit_sum; omb->submit_hi = (uint32_t)(submit_sum >> 32);
  omb->wait_lo = (uint32_t)wait_sum; omb->wait_hi = (uint32_t)(wait_sum >> 32);
  omb->result_lo = (uint32_t)result_sum; omb->result_hi = (uint32_t)(result_sum >> 32);
  omb->exp_digest_lo = 0; omb->exp_digest_hi = 0;
  omb->act_digest_lo = 0; omb->act_digest_hi = 0;
  opt_fill_hw_counters();
  omb->status = (fails || mismatches || (last_st & 4u) || (last_st & 8u)) ? 1 : 0;
}

static void opt_run_cpu_packet(void) {
  uint32_t wl = omb->workload, n = omb->count, reps = omb->repeats;
  if (n == 0 || n > MAX_PACKETS) n = 1024;
  if (reps == 0) reps = 1;
  omb->workload = wl; omb->count = n; omb->repeats = reps;
  g11opt_generate((uint64_t *)IN_BUF_BASE, wl, n, 0x123456789ABCDEF1ULL);
  g11_config_t cfg; g11_ref_t ref; uint64_t out[8];
  g11_config_defaults(&cfg); cfg.ctrl = 0x3F;
  uint64_t total = 0, dig = 0;
  for (uint32_t r = 0; r < reps; r++) {
    g11_ref_init(&ref, &cfg);
    uint64_t h = 0xCBF29CE484222325ULL;
    uint64_t t0 = global_timer64();
    for (uint32_t i = 0; i < n; i++) {
      const uint64_t *in = (const uint64_t *)(IN_BUF_BASE + i * 64u);
      g11_ref_process(&ref, in, out);
      for (int k = 0; k < 8; k++) { h ^= out[k]; h *= 0x100000001B3ULL; }
    }
    uint64_t t1 = global_timer64();
    total += t1 - t0;
    dig = h;
  }
  omb->passes = reps; omb->fails = 0; omb->mismatches = 0;
  omb->cpu_cycles_total_lo = (uint32_t)total; omb->cpu_cycles_total_hi = (uint32_t)(total >> 32);
  omb->exp_digest_lo = (uint32_t)dig; omb->exp_digest_hi = (uint32_t)(dig >> 32);
  omb->act_digest_lo = (uint32_t)dig; omb->act_digest_hi = (uint32_t)(dig >> 32);
  omb->hist_bins = 0; omb->ps_hist_count = 0; omb->pl_hist_count = 0;
  omb->status = 0;
}

static void opt_run_cpu_kernel(void) {
  uint32_t wl = omb->workload, n = omb->count, reps = omb->repeats;
  if (n == 0 || n > MAX_PACKETS) n = 1024;
  if (reps == 0) reps = 1;
  omb->workload = wl; omb->count = n; omb->repeats = reps;
  if (wl != G11_WL_OFI && wl != G11_WL_FIXED && wl != G11_WL_MICRO && wl != G11_WL_RISK) {
    omb->status = 3; return;
  }
  g11opt_generate((uint64_t *)IN_BUF_BASE, wl, n, 0x123456789ABCDEF1ULL);
  g11_config_t cfg; g11_config_defaults(&cfg); cfg.ctrl = 0x3F;
  ofi_state_t ofi; ofi_init(&ofi);
  volatile uint64_t sink = 0;
  uint64_t total = 0;
  for (uint32_t r = 0; r < reps; r++) {
    uint64_t t0 = global_timer64();
    if (wl == G11_WL_OFI) {
      for (uint32_t i = 0; i < n; i++) {
        const uint64_t *in = (const uint64_t *)(IN_BUF_BASE + i * 64u);
        sink += (uint64_t)ofi_kernel(&ofi, in[1], in[2], in[3], in[4]);
      }
    } else if (wl == G11_WL_FIXED) {
      for (uint32_t i = 0; i < n; i++) {
        const uint64_t *in = (const uint64_t *)(IN_BUF_BASE + i * 64u);
        int64_t res; int ovf = fixed_mul_kernel((int64_t)in[1], (int64_t)in[2], &res);
        sink += (uint64_t)res ^ (uint64_t)ovf;
      }
    } else if (wl == G11_WL_MICRO) {
      for (uint32_t i = 0; i < n; i++) {
        const uint64_t *in = (const uint64_t *)(IN_BUF_BASE + i * 64u);
        uint64_t res; int dbz;
        microprice_kernel(in[1], in[2], in[3], in[4], &res, &dbz);
        sink += res ^ (uint64_t)dbz;
      }
    } else {
      for (uint32_t i = 0; i < n; i++) {
        const uint64_t *in = (const uint64_t *)(IN_BUF_BASE + i * 64u);
        int acc, ku, su; uint8_t code;
        g11_risk_eval(&cfg, (int)((in[0] >> 16) & 1u), in[1], in[2], (int64_t)in[3], in[4],
                      (int)((in[0] >> 17) & 1u), (int)((in[0] >> 18) & 1u),
                      &acc, &code, &ku, &su);
        sink += (uint64_t)acc ^ (uint64_t)code ^ (uint64_t)ku ^ (uint64_t)su;
      }
    }
    uint64_t t1 = global_timer64();
    total += t1 - t0;
  }
  omb->passes = reps; omb->fails = 0; omb->mismatches = 0;
  omb->cpu_cycles_total_lo = (uint32_t)total; omb->cpu_cycles_total_hi = (uint32_t)(total >> 32);
  omb->exp_digest_lo = (uint32_t)sink; omb->exp_digest_hi = (uint32_t)(sink >> 32);
  omb->act_digest_lo = (uint32_t)sink; omb->act_digest_hi = (uint32_t)(sink >> 32);
  omb->hist_bins = 0; omb->ps_hist_count = 0; omb->pl_hist_count = 0;
  omb->status = 0;
}

static void opt_set_timing_fields(void) {
  uint32_t ratio = opt_calibrate();
  omb->ratio_x1000 = ratio;
  omb->pl_hz = 50000000u;
  omb->timer_hz = ratio * 50000u;
}

int main(void) {
  pl_init();
  mb->magic = 0x47313152u; // "G11R"
  mb->ready = 1;
  mb->done = 0;
  mb->cmd = 0;
  mb->last_cmd = 0;
  mb->status = 0;
  mb->id = reg_read(G11_ID);
  mb->version = reg_read(G11_VERSION);
  mb->capabilities = reg_read(G11_CAPABILITIES);
  omb->magic = 0x4731314Fu; // "G11O"
  omb->version = 1;
  omb->ready = 1;
  omb->done = 0;
  omb->status = 0;
  for (;;) {
    uint32_t cmd = mb->cmd;
    if (cmd != 0 && cmd != mb->last_cmd) {
      mb->done = 0;
      mb->status = 0;
      if (cmd >= 11u && cmd <= 14u) {
        omb->done = 0; omb->status = 0;
        opt_set_timing_fields();
        if (cmd == 11u) opt_run_throughput();
        else if (cmd == 12u) opt_run_latency();
        else if (cmd == 13u) opt_run_cpu_packet();
        else opt_run_cpu_kernel();
        omb->cmd = cmd; omb->last_cmd = cmd; omb->done = 1;
        mb->status = omb->status;
      } else if (cmd == 1) run_verify_command();
      else if (cmd == 2) run_benchmark_command();
      else if (cmd == 3) {
        mb->cpu_selftest = (uint32_t)cpu_selftest();
        mb->status = (mb->cpu_selftest != 0);
      } else {
        mb->status = 2;
      }
      mb->last_cmd = cmd;
      mb->done = 1;
    }
  }
}
