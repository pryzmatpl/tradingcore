#include "g11_ref.h"

static void safety_state(const g11_config_t *cfg, int *block, int *kill,
                         int *stale, uint8_t *code) {
  int risk_en = (cfg->ctrl >> 4) & 1;
  int exec_en = (cfg->ctrl >> 5) & 1;
  int k = (!risk_en) || (!exec_en) || cfg->emergency_stop || cfg->ext_emergency ||
          cfg->watchdog_expired;
  int s = cfg->feed_stale || cfg->watchdog_expired;
  int b = cfg->emergency_stop || cfg->ext_emergency || cfg->watchdog_expired ||
          cfg->feed_stale || (!risk_en) || (!exec_en);
  *block = b; *kill = k; *stale = s;
  if (k) *code = 1;
  else if (cfg->feed_stale) *code = 2;
  else *code = 0;
}

void g11_config_defaults(g11_config_t *cfg) {
  cfg->ctrl = 0x1F;
  cfg->ofi_threshold = 0;
  cfg->quote_qty = 0x0000000000989680ULL;
  cfg->max_order_qty = 0x0000000005F5E100ULL;
  cfg->max_order_notional = 0x000000E8D4A51000ULL;
  cfg->max_position = 0x000000000BEBC200ULL;
  cfg->max_exposure = 0x000009184E72A000ULL;
  cfg->price_tick = 0x00000000000F4240ULL;
  cfg->quantity_lot = 0x0000000000002710ULL;
  cfg->emergency_stop = 0;
  cfg->watchdog_expired = 0;
  cfg->feed_stale = 0;
  cfg->ext_emergency = 0;
}

void g11_risk_eval(const g11_config_t *cfg, int buy, uint64_t qty, uint64_t price,
                   int64_t pos, uint64_t exposure, int kill_in, int stale_in,
                   int *accept, uint8_t *code, int *kill_used, int *stale_used) {
  int block, s_kill, s_stale;
  uint8_t s_code;
  int kill, stale;
  int a = 0;
  uint8_t c = 0;
  safety_state(cfg, &block, &s_kill, &s_stale, &s_code);
  kill = kill_in || s_kill;
  stale = stale_in || s_stale;
  *kill_used = kill;
  *stale_used = stale;
  if (kill) c = 1;
  else if (stale) c = 2;
  else if (price == 0 || qty == 0) c = 7;
  else if (cfg->price_tick != 0 && (price % cfg->price_tick) != 0) c = 7;
  else if (cfg->quantity_lot != 0 && (qty % cfg->quantity_lot) != 0) c = 7;
  else if (qty > cfg->max_order_qty) c = 3;
  else {
    u128_t prod, lim;
    mul_u64(price, qty, &prod);
    mul_u64(cfg->max_order_notional, 100000000ULL, &lim);
    if (u128_cmp(prod, lim) > 0) c = 4;
    else {
      i128_t pos_ext = i128_from_i64(pos);
      i128_t qty_ext = {0, qty};
      i128_t res = buy ? i128_add(pos_ext, qty_ext) : i128_sub(pos_ext, qty_ext);
      u128_t absres = i128_abs_u128(res);
      u128_t maxpos = {0, cfg->max_position};
      if (u128_cmp(absres, maxpos) > 0) c = 5;
      else {
        uint64_t room = (cfg->max_exposure > exposure) ?
                        (cfg->max_exposure - exposure) : 0ULL;
        u128_t exp_lim;
        mul_u64(room, 100000000ULL, &exp_lim);
        if (exposure > cfg->max_exposure || u128_cmp(prod, exp_lim) > 0) c = 6;
        else { a = 1; c = 0; }
      }
    }
  }
  if (a && block) { a = 0; c = s_code ? s_code : c; }
  *accept = a;
  *code = c;
}

void g11_ref_init(g11_ref_t *r, const g11_config_t *cfg) {
  if (cfg) r->cfg = *cfg;
  else g11_config_defaults(&r->cfg);
  ofi_init(&r->ofi);
  r->book_valid[0] = r->book_valid[1] = r->book_valid[2] = r->book_valid[3] = 0;
  r->position = 0;
  r->exposure = 0;
  r->counters.packets_submitted = 0;
  r->counters.packets_completed = 0;
  r->counters.packets_error = 0;
  r->counters.input_events = 0;
  r->counters.ofi_updates = 0;
  r->counters.micro_done = 0;
  r->counters.fixed_done = 0;
  r->counters.risk_checks = 0;
  r->counters.accepted = 0;
  r->counters.rejected = 0;
  r->counters.decisions_rejected = 0;
  r->counters.error_count = 0;
  for (int i = 0; i < 5; i++) r->counters.eng_completed[i] = 0;
}

static int engine_enabled(uint32_t ctrl, uint8_t eng) {
  int core = ctrl & 1;
  if (eng == 0) return core && (ctrl & 0x2);
  if (eng == 1) return core && (ctrl & 0x8);
  if (eng == 2) return core && (ctrl & 0x4);
  if (eng == 3) return core && (ctrl & 0x10);
  if (eng == 4) return core && (ctrl & 0x2) && (ctrl & 0x4);
  return 0;
}

static void error_response(uint8_t eng, uint16_t seq, uint8_t status, uint64_t out[8]) {
  out[0] = ((uint64_t)1 << 56) | ((uint64_t)eng << 48) | ((uint64_t)seq << 32) |
           ((uint64_t)status << 24);
  for (int i = 1; i < 8; i++) out[i] = 0;
}

void g11_ref_process(g11_ref_t *r, const uint64_t in[8], uint64_t out[8]) {
  uint64_t hdr = in[0];
  uint8_t ver = (uint8_t)(hdr >> 56);
  uint8_t eng = (uint8_t)(hdr >> 48);
  uint16_t seq = (uint16_t)(hdr >> 32);
  uint16_t flags = (uint16_t)(hdr >> 16);
  uint16_t plen = (uint16_t)hdr;
  uint16_t expected = 0;
  uint8_t status = 0;
  int ok = 1;
  r->counters.packets_submitted++;
  if (ver != 1) { ok = 0; status = 1; }
  else if (eng > 4) { ok = 0; status = 2; }
  else {
    expected = (eng == 1) ? 2 : (eng == 4) ? 5 : 4;
    if (plen != expected) { ok = 0; status = 3; }
  }
  if (!ok) {
    r->counters.packets_error++;
    r->counters.error_count++;
    r->counters.packets_completed++;
    error_response(eng, seq, status, out);
    return;
  }
  if (!engine_enabled(r->cfg.ctrl, eng)) {
    r->counters.packets_error++;
    r->counters.error_count++;
    r->counters.packets_completed++;
    error_response(eng, seq, 4, out);
    return;
  }
  if (eng == 4) {
    uint8_t instrument = (uint8_t)(flags & 0xFF);
    uint64_t ts = in[1], bp = in[2], bq = in[3], ap = in[4], aq = in[5];
    int64_t ofi_acc;
    uint64_t micro_val;
    int micro_dbz;
    int cand_buy, cand_sell, candidate, accept = 0, side = 0;
    uint8_t reject_code = 0;
    uint64_t exec_price = 0, exec_qty = 0;
    int kill_used = 0, stale_used = 0, exp_overflow = 0;
    int64_t pos_after = r->position;
    r->counters.input_events++;
    if (instrument < 4) r->book_valid[instrument] = 1;
    ofi_acc = ofi_kernel(&r->ofi, bp, bq, ap, aq);
    r->counters.ofi_updates++;
    microprice_kernel(bp, bq, ap, aq, &micro_val, &micro_dbz);
    r->counters.micro_done++;
    {
      int book_ev = (instrument < 4) && r->book_valid[instrument];
      cand_buy = book_ev && ap != 0 && ofi_acc > (int64_t)r->cfg.ofi_threshold && !micro_dbz;
      cand_sell = book_ev && bp != 0 && ofi_acc < -(int64_t)r->cfg.ofi_threshold &&
                  r->position > 0 && !micro_dbz;
    }
    candidate = cand_buy || cand_sell;
    side = cand_buy;
    if (candidate) {
      uint64_t price = cand_buy ? ap : bp;
      uint64_t qty;
      int acc_i;
      uint8_t code;
      r->counters.risk_checks++;
      if (cand_buy) qty = r->cfg.quote_qty;
      else {
        uint64_t pos_u = (uint64_t)r->position;
        qty = (r->cfg.quote_qty < pos_u) ? r->cfg.quote_qty : pos_u;
      }
      g11_risk_eval(&r->cfg, cand_buy, qty, price, r->position, r->exposure,
                    0, 0, &acc_i, &code, &kill_used, &stale_used);
      accept = acc_i;
      reject_code = code;
      if (accept) {
        i128_t newpos = cand_buy ?
          i128_add(i128_from_i64(r->position), (i128_t){0, qty}) :
          i128_sub(i128_from_i64(r->position), (i128_t){0, qty});
        i128_t maxv = {0, 0x7FFFFFFFFFFFFFFFULL};
        i128_t minv = {~0ULL, 0x8000000000000000ULL};
        if (i128_cmp_signed(newpos, maxv) > 0) r->position = INT64_MAX;
        else if (i128_cmp_signed(newpos, minv) < 0) r->position = INT64_MIN;
        else r->position = (int64_t)newpos.lo;
        pos_after = r->position;
        exec_price = price;
        exec_qty = qty;
        {
          u128_t prod, q;
          int qovf;
          mul_u64(price, qty, &prod);
          div_u129_by_den(0, prod.hi, prod.lo, 0, 100000000ULL, &q, &qovf);
          if (qovf || q.hi != 0 || (r->exposure + q.lo) < r->exposure) {
            r->exposure = 0xFFFFFFFFFFFFFFFFULL;
            exp_overflow = 1;
            r->counters.error_count++;
          } else {
            r->exposure += q.lo;
          }
        }
        r->counters.accepted++;
      } else {
        r->counters.rejected++;
        r->counters.decisions_rejected++;
      }
    }
    r->counters.eng_completed[4]++;
    r->counters.packets_completed++;
    {
      uint8_t err = (micro_dbz ? 2 : 0) | ((candidate && !accept) ? 4 : 0) |
                    (kill_used ? 8 : 0) | (stale_used ? 16 : 0) |
                    (candidate ? 32 : 0) | (accept ? 64 : 0) |
                    (exp_overflow ? 128 : 0);
      uint32_t decision = ((uint32_t)instrument << 16) |
                          ((uint32_t)reject_code << 8) |
                          ((uint32_t)(micro_dbz ? 1 : 0) << 3) |
                          ((uint32_t)(candidate ? 1 : 0) << 2) |
                          ((uint32_t)(side ? 1 : 0) << 1) |
                          (uint32_t)(accept ? 1 : 0);
      out[0] = ((uint64_t)1 << 56) | ((uint64_t)4 << 48) |
               ((uint64_t)seq << 32) | ((uint64_t)err << 16) |
               ((uint64_t)reject_code << 8) | (uint64_t)instrument;
      out[1] = micro_val;
      out[2] = (uint64_t)ofi_acc;
      out[3] = (uint64_t)decision;
      out[4] = exec_price;
      out[5] = exec_qty;
      out[6] = ts;
      out[7] = (uint64_t)pos_after;
    }
    return;
  }
  // Mode A
  {
    uint64_t result = 0;
    uint8_t err = 0, aux = 0;
    if (eng == 0) {
      result = (uint64_t)ofi_kernel(&r->ofi, in[1], in[2], in[3], in[4]);
      r->counters.ofi_updates++;
    } else if (eng == 1) {
      int64_t res;
      int ovf = fixed_mul_kernel((int64_t)in[1], (int64_t)in[2], &res);
      result = (uint64_t)res;
      err = ovf ? 1 : 0;
      r->counters.fixed_done++;
    } else if (eng == 2) {
      uint64_t mv;
      int dbz;
      microprice_kernel(in[1], in[2], in[3], in[4], &mv, &dbz);
      result = mv;
      err = dbz ? 2 : 0;
      r->counters.micro_done++;
    } else {
      int buy = flags & 1;
      int kill_in = (flags >> 1) & 1;
      int stale_in = (flags >> 2) & 1;
      int acc_i, kill_u, stale_u;
      uint8_t code;
      r->counters.risk_checks++;
      g11_risk_eval(&r->cfg, buy, in[1], in[2], (int64_t)in[3], in[4],
                    kill_in, stale_in, &acc_i, &code, &kill_u, &stale_u);
      result = acc_i ? 1 : 0;
      aux = code;
      err = (acc_i ? 0 : 4) | (kill_u ? 8 : 0) | (stale_u ? 16 : 0);
      if (acc_i) r->counters.accepted++;
      else r->counters.rejected++;
    }
    r->counters.eng_completed[eng]++;
    r->counters.packets_completed++;
    out[0] = ((uint64_t)1 << 56) | ((uint64_t)eng << 48) |
             ((uint64_t)seq << 32) | ((uint64_t)err << 16) |
             ((uint64_t)aux << 8);
    out[1] = result;
    for (int i = 2; i < 8; i++) out[i] = 0;
  }
}
