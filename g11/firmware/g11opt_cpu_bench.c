// G11-OPT host CPU benchmark using the same exact C reference and the same
// deterministic synthetic workload generator as the ARM firmware.
// Build: gcc -O3 -march=native -std=gnu11 -o g11opt_cpu_bench g11opt_cpu_bench.c g11_math.c g11_ref.c
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include <time.h>
#include "g11_ref.h"
#include "g11_workloads.h"

#define MAX_PKTS 16384u

static double now_ns(void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (double)ts.tv_sec * 1e9 + (double)ts.tv_nsec;
}

static uint64_t fnv_words(uint64_t h, const uint64_t *w, int n) {
  for (int i = 0; i < n; i++) { h ^= w[i]; h *= 0x100000001B3ULL; }
  return h;
}

static int cmp_u32(const void *a, const void *b) {
  uint32_t x = *(const uint32_t *)a, y = *(const uint32_t *)b;
  return (x > y) - (x < y);
}

int main(int argc, char **argv) {
  const char *out_path = argc > 1 ? argv[1] : NULL;
  uint32_t n_mix = 4096, n_modeb = 1024, n_single = 4096;
  static uint64_t in_buf[MAX_PKTS * 8];
  g11_config_t cfg;
  g11_ref_t ref;
  uint64_t out[8];
  g11_config_defaults(&cfg);
  cfg.ctrl = 0x3F;

  FILE *fo = out_path ? fopen(out_path, "w") : stdout;
  if (!fo) { perror("fopen"); return 2; }
  fprintf(fo, "{\n  \"schema\": \"tradingcore.g11opt-cpu-bench/v1\",\n");
  fprintf(fo, "  \"compiler\": \"gcc -O3 -march=native -std=gnu11\",\n");
  fprintf(fo, "  \"boundary\": \"host CPU packet/kernel loops, pre-generated inputs in memory, CLOCK_MONOTONIC\",\n");
  fprintf(fo, "  \"workloads\": {\n");

  const char *names[6] = {"mixa", "modeb", "ofi", "fixed_mul", "microprice", "risk_gate"};
  for (uint32_t wl = 0; wl < 6; wl++) {
    uint32_t n = (wl == 0) ? n_mix : (wl == 1) ? n_modeb : n_single;
    uint32_t reps = (wl == 0) ? 10 : (wl == 1) ? 20 : 50;
    g11opt_generate(in_buf, wl, n, 0x123456789ABCDEF1ULL);
    // warmup + expected digest
    g11_ref_init(&ref, &cfg);
    uint64_t exp_dig = 0xCBF29CE484222325ULL;
    for (uint32_t i = 0; i < n; i++) {
      g11_ref_process(&ref, in_buf + (uint64_t)i * 8u, out);
      exp_dig = fnv_words(exp_dig, out, 8);
    }
    double t0 = now_ns();
    uint64_t act_dig = 0;
    for (uint32_t r = 0; r < reps; r++) {
      g11_ref_init(&ref, &cfg);
      uint64_t h = 0xCBF29CE484222325ULL;
      for (uint32_t i = 0; i < n; i++) {
        g11_ref_process(&ref, in_buf + (uint64_t)i * 8u, out);
        h = fnv_words(h, out, 8);
      }
      act_dig = h;
    }
    double t1 = now_ns();
    double total_ns = t1 - t0;
    double ns_per_op = total_ns / ((double)n * reps);
    double ops_s = 1e9 / ns_per_op;
    fprintf(fo, "    \"%s\": {\"packets\": %u, \"repeats\": %u, \"ns_per_op\": %.3f, \"ops_per_s\": %.1f, \"digest_match\": %s},\n",
            names[wl], n, reps, ns_per_op, ops_s, (act_dig == exp_dig) ? "true" : "false");
    fflush(fo);
  }

  // Kernel-only loops for the four engines (no packet parsing/validation).
  volatile uint64_t sink = 0;
  fprintf(fo, "    \"kernel_only\": {\n");
  for (uint32_t wl = 2; wl < 6; wl++) {
    uint32_t n = n_single;
    g11opt_generate(in_buf, wl, n, 0x123456789ABCDEF1ULL);
    uint32_t reps = 100;
    ofi_state_t ofi;
    ofi_init(&ofi);
    double t0 = now_ns();
    for (uint32_t r = 0; r < reps; r++) {
      if (wl == G11_WL_OFI) {
        for (uint32_t i = 0; i < n; i++) {
          const uint64_t *in = in_buf + (uint64_t)i * 8u;
          sink += (uint64_t)ofi_kernel(&ofi, in[1], in[2], in[3], in[4]);
        }
      } else if (wl == G11_WL_FIXED) {
        for (uint32_t i = 0; i < n; i++) {
          const uint64_t *in = in_buf + (uint64_t)i * 8u;
          int64_t res; int ovf = fixed_mul_kernel((int64_t)in[1], (int64_t)in[2], &res);
          sink += (uint64_t)res ^ (uint64_t)ovf;
        }
      } else if (wl == G11_WL_MICRO) {
        for (uint32_t i = 0; i < n; i++) {
          const uint64_t *in = in_buf + (uint64_t)i * 8u;
          uint64_t res; int dbz;
          microprice_kernel(in[1], in[2], in[3], in[4], &res, &dbz);
          sink += res ^ (uint64_t)dbz;
        }
      } else {
        for (uint32_t i = 0; i < n; i++) {
          const uint64_t *in = in_buf + (uint64_t)i * 8u;
          int acc, ku, su; uint8_t code;
          g11_risk_eval(&cfg, (int)((in[0] >> 16) & 1u), in[1], in[2], (int64_t)in[3], in[4],
                        (int)((in[0] >> 17) & 1u), (int)((in[0] >> 18) & 1u),
                        &acc, &code, &ku, &su);
          sink += (uint64_t)acc ^ (uint64_t)code ^ (uint64_t)ku ^ (uint64_t)su;
        }
      }
    }
    double t1 = now_ns();
    double ns_per_op = (t1 - t0) / ((double)n * reps);
    fprintf(fo, "      \"%s\": {\"packets\": %u, \"repeats\": %u, \"ns_per_op\": %.3f, \"ops_per_s\": %.1f},\n",
            names[wl], n, reps, ns_per_op, 1e9 / ns_per_op);
    fflush(fo);
  }
  fprintf(fo, "      \"sink\": %llu\n    }\n  },\n", (unsigned long long)sink);

  // Single-event packet latency distribution (1M measured calls where practical).
  fprintf(fo, "  \"single_event_latency_ns\": {\n");
  const uint32_t lat_n = 200000;
  static uint32_t samples[200000];
  for (uint32_t wl = 1; wl < 6; wl++) {
    g11opt_generate(in_buf, wl, 2, 0x123456789ABCDEF1ULL);
    if (wl == G11_WL_MODEB || wl == G11_WL_MICRO) {
      for (int k = 0; k < 8; k++) in_buf[k] = in_buf[8 + k];
    }
    g11_ref_init(&ref, &cfg);
    for (uint32_t i = 0; i < 1000; i++) { g11_ref_process(&ref, in_buf, out); }
    for (uint32_t i = 0; i < lat_n; i++) {
      double t0 = now_ns();
      g11_ref_process(&ref, in_buf, out);
      double t1 = now_ns();
      double dt = t1 - t0;
      if (dt < 0) dt = 0;
      if (dt > 4294967295.0) dt = 4294967295.0;
      samples[i] = (uint32_t)dt;
      sink += out[1];
    }
    qsort(samples, lat_n, sizeof(uint32_t), cmp_u32);
    uint32_t p50 = samples[(uint32_t)((uint64_t)lat_n * 50 / 100)];
    uint32_t p90 = samples[(uint32_t)((uint64_t)lat_n * 90 / 100)];
    uint32_t p99 = samples[(uint32_t)((uint64_t)lat_n * 99 / 100)];
    uint32_t p999 = samples[(uint32_t)((uint64_t)lat_n * 999 / 1000)];
    fprintf(fo, "    \"%s\": {\"samples\": %u, \"min_ns\": %u, \"p50_ns\": %u, \"p90_ns\": %u, \"p99_ns\": %u, \"p999_ns\": %u, \"max_ns\": %u},\n",
            names[wl], lat_n, samples[0], p50, p90, p99, p999, samples[lat_n - 1]);
    fflush(fo);
  }
  fprintf(fo, "    \"sink\": %llu\n  }\n}\n", (unsigned long long)sink);
  if (out_path) fclose(fo);
  return 0;
}
