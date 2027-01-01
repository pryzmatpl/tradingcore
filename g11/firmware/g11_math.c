#include "g11_math.h"

void mul_u64(uint64_t a, uint64_t b, u128_t *out) {
  uint64_t a0 = (uint32_t)a, a1 = a >> 32;
  uint64_t b0 = (uint32_t)b, b1 = b >> 32;
  uint64_t p00 = a0 * b0;
  uint64_t p01 = a0 * b1;
  uint64_t p10 = a1 * b0;
  uint64_t p11 = a1 * b1;
  uint64_t mid = (p00 >> 32) + (uint32_t)p01 + (uint32_t)p10;
  out->lo = (p00 & 0xFFFFFFFFULL) | (mid << 32);
  out->hi = p11 + (p01 >> 32) + (p10 >> 32) + (mid >> 32);
}

int u128_cmp(u128_t a, u128_t b) {
  if (a.hi < b.hi) return -1;
  if (a.hi > b.hi) return 1;
  if (a.lo < b.lo) return -1;
  if (a.lo > b.lo) return 1;
  return 0;
}

i128_t i128_from_i64(int64_t v) {
  i128_t r;
  r.lo = (uint64_t)v;
  r.hi = (v < 0) ? ~0ULL : 0ULL;
  return r;
}

i128_t i128_add(i128_t a, i128_t b) {
  i128_t r;
  r.lo = a.lo + b.lo;
  r.hi = a.hi + b.hi + (r.lo < a.lo ? 1ULL : 0ULL);
  return r;
}

i128_t i128_neg(i128_t a) {
  i128_t r;
  r.lo = ~a.lo + 1ULL;
  r.hi = ~a.hi + (r.lo == 0ULL ? 1ULL : 0ULL);
  return r;
}

i128_t i128_sub(i128_t a, i128_t b) {
  return i128_add(a, i128_neg(b));
}

int i128_cmp_signed(i128_t a, i128_t b) {
  int sa = (int)(a.hi >> 63);
  int sb = (int)(b.hi >> 63);
  if (sa != sb) return sa ? -1 : 1;
  if (a.hi < b.hi) return -1;
  if (a.hi > b.hi) return 1;
  if (a.lo < b.lo) return -1;
  if (a.lo > b.lo) return 1;
  return 0;
}

u128_t i128_abs_u128(i128_t a) {
  u128_t r;
  if (a.hi >> 63) {
    i128_t n = i128_neg(a);
    r.hi = n.hi; r.lo = n.lo;
  } else {
    r.hi = a.hi; r.lo = a.lo;
  }
  return r;
}

void div_u129_by_den(uint64_t n2, uint64_t n1, uint64_t n0,
                     uint64_t den_hi, uint64_t den_lo,
                     u128_t *q, int *q_overflow) {
  uint64_t rem_lo = 0, rem_hi = 0;
  uint64_t q_lo = 0, q_hi = 0;
  int q_top = 0;
  int i;
  for (i = 128; i >= 0; i--) {
    uint64_t bit;
    int ge;
    if (i >= 128) bit = (n2 >> (i - 128)) & 1ULL;
    else if (i >= 64) bit = (n1 >> (i - 64)) & 1ULL;
    else bit = (n0 >> i) & 1ULL;
    rem_hi = (rem_hi << 1) | (rem_lo >> 63);
    rem_lo = (rem_lo << 1) | bit;
    ge = (rem_hi > den_hi) || (rem_hi == den_hi && rem_lo >= den_lo);
    if (ge) {
      uint64_t borrow = (rem_lo < den_lo) ? 1ULL : 0ULL;
      rem_lo -= den_lo;
      rem_hi -= den_hi + borrow;
    }
    q_top = (int)((q_hi >> 63) & 1ULL);
    q_hi = (q_hi << 1) | (q_lo >> 63);
    q_lo = (q_lo << 1) | (ge ? 1ULL : 0ULL);
  }
  q->hi = q_hi; q->lo = q_lo;
  *q_overflow = q_top;
}

int fixed_mul_kernel(int64_t a, int64_t b, int64_t *result) {
  int neg = (a < 0) ^ (b < 0);
  uint64_t ma = (a < 0) ? ((uint64_t)(-(a + 1)) + 1ULL) : (uint64_t)a;
  uint64_t mb = (b < 0) ? ((uint64_t)(-(b + 1)) + 1ULL) : (uint64_t)b;
  u128_t prod;
  uint64_t round, r_lo, r_hi;
  mul_u64(ma, mb, &prod);
  round = neg ? 0x7FFFFFFFULL : 0x80000000ULL;
  prod.lo += round;
  if (prod.lo < round) prod.hi += 1ULL;
  r_lo = (prod.lo >> 32) | (prod.hi << 32);
  r_hi = prod.hi >> 32;
  if (!neg) {
    if (r_hi != 0ULL || r_lo > 0x7FFFFFFFFFFFFFFFULL) {
      *result = INT64_MAX;
      return 1;
    }
    *result = (int64_t)r_lo;
    return 0;
  }
  if (r_hi != 0ULL || r_lo > 0x8000000000000000ULL) {
    *result = INT64_MIN;
    return 1;
  }
  if (r_lo == 0x8000000000000000ULL) {
    *result = INT64_MIN;
  } else {
    *result = -(int64_t)r_lo;
  }
  return 0;
}

int microprice_kernel(uint64_t bp, uint64_t bq, uint64_t ap, uint64_t aq,
                      uint64_t *result, int *div_by_zero) {
  uint64_t den_lo = bq + aq;
  uint64_t den_hi = (den_lo < bq) ? 1ULL : 0ULL;
  u128_t p1, p2, q;
  uint64_t lo, hi, n2, half, carry;
  int qovf;
  if (den_lo == 0ULL && den_hi == 0ULL) {
    *result = 0;
    *div_by_zero = 1;
    return 0;
  }
  *div_by_zero = 0;
  mul_u64(bp, aq, &p1);
  mul_u64(ap, bq, &p2);
  lo = p1.lo + p2.lo;
  carry = (lo < p1.lo) ? 1ULL : 0ULL;
  hi = p1.hi + p2.hi;
  {
    uint64_t c1 = (hi < p1.hi) ? 1ULL : 0ULL;
    uint64_t s = hi + carry;
    uint64_t c2 = (s < hi) ? 1ULL : 0ULL;
    hi = s;
    n2 = c1 | c2;
  }
  half = (den_lo >> 1) + (den_hi ? 0x8000000000000000ULL : 0ULL);
  lo += half;
  carry = (lo < half) ? 1ULL : 0ULL;
  hi += carry;
  if (hi < carry) n2 += 1ULL;
  div_u129_by_den(n2, hi, lo, den_hi, den_lo, &q, &qovf);
  if (qovf || q.hi != 0ULL) {
    *result = 0xFFFFFFFFFFFFFFFFULL;
  } else {
    *result = q.lo;
  }
  return 0;
}

void ofi_init(ofi_state_t *st) {
  st->prev_bp = st->prev_bq = st->prev_ap = st->prev_aq = 0;
  st->acc = 0;
  st->has_prev = 0;
}

int64_t ofi_kernel(ofi_state_t *st, uint64_t bp, uint64_t bq,
                   uint64_t ap, uint64_t aq) {
  i128_t acc_ext = i128_from_i64(st->acc);
  i128_t delta = {0, 0};
  if (st->has_prev) {
    i128_t bq_i = {0, bq};
    i128_t pbq_i = {0, st->prev_bq};
    i128_t aq_i = {0, aq};
    i128_t paq_i = {0, st->prev_aq};
    i128_t zero = {0, 0};
    i128_t bid_term = i128_sub((bp >= st->prev_bp) ? bq_i : zero,
                               (bp <= st->prev_bp) ? pbq_i : zero);
    i128_t ask_term = i128_sub((ap <= st->prev_ap) ? aq_i : zero,
                               (ap >= st->prev_ap) ? paq_i : zero);
    delta = i128_sub(bid_term, ask_term);
  }
  {
    i128_t total = i128_add(acc_ext, delta);
    i128_t maxv = {0, 0x7FFFFFFFFFFFFFFFULL};
    i128_t minv = {~0ULL, 0x8000000000000000ULL};
    if (i128_cmp_signed(total, maxv) > 0) st->acc = INT64_MAX;
    else if (i128_cmp_signed(total, minv) < 0) st->acc = INT64_MIN;
    else st->acc = (int64_t)total.lo;
  }
  st->prev_bp = bp; st->prev_bq = bq; st->prev_ap = ap; st->prev_aq = aq;
  st->has_prev = 1;
  return st->acc;
}
