// G11 packet protocol + integrated market-flow CPU reference (Cortex-A9 C).
#ifndef G11_REF_H
#define G11_REF_H

#include <stdint.h>
#include "g11_math.h"

typedef struct {
  uint32_t ctrl;
  uint64_t ofi_threshold;
  uint64_t quote_qty;
  uint64_t max_order_qty;
  uint64_t max_order_notional;
  uint64_t max_position;
  uint64_t max_exposure;
  uint64_t price_tick;
  uint64_t quantity_lot;
  int emergency_stop;
  int watchdog_expired;
  int feed_stale;
  int ext_emergency;
} g11_config_t;

typedef struct {
  uint32_t packets_submitted;
  uint32_t packets_completed;
  uint32_t packets_error;
  uint32_t input_events;
  uint32_t ofi_updates;
  uint32_t micro_done;
  uint32_t fixed_done;
  uint32_t risk_checks;
  uint32_t accepted;
  uint32_t rejected;
  uint32_t decisions_rejected;
  uint32_t eng_completed[5];
  uint32_t error_count;
} g11_counters_t;

typedef struct {
  g11_config_t cfg;
  ofi_state_t ofi;
  uint8_t book_valid[4];
  int64_t position;
  uint64_t exposure;
  g11_counters_t counters;
} g11_ref_t;

void g11_config_defaults(g11_config_t *cfg);
void g11_ref_init(g11_ref_t *r, const g11_config_t *cfg);
void g11_ref_process(g11_ref_t *r, const uint64_t in[8], uint64_t out[8]);

// Single-risk-evaluation helper exposed for tests/firmware.
void g11_risk_eval(const g11_config_t *cfg, int buy, uint64_t qty, uint64_t price,
                   int64_t pos, uint64_t exposure, int kill_in, int stale_in,
                   int *accept, uint8_t *code, int *kill_used, int *stale_used);

#endif
