// Portable 128-bit arithmetic and TradingCore kernel contracts for the G11
// ARM Cortex-A9 CPU reference.  No compiler __int128 extension is used so the
// same source builds for 32-bit ARM bare-metal and the host test harness.
#ifndef G11_MATH_H
#define G11_MATH_H

#include <stdint.h>

typedef struct { uint64_t hi, lo; } u128_t;
typedef struct { uint64_t hi, lo; } i128_t;

void mul_u64(uint64_t a, uint64_t b, u128_t *out);
int u128_cmp(u128_t a, u128_t b);
i128_t i128_from_i64(int64_t v);
i128_t i128_add(i128_t a, i128_t b);
i128_t i128_sub(i128_t a, i128_t b);
i128_t i128_neg(i128_t a);
int i128_cmp_signed(i128_t a, i128_t b);
u128_t i128_abs_u128(i128_t a);

// floor((n2:n1:n0) / (den_hi:den_lo)) for a 129-bit numerator and 65-bit
// denominator.  q is the low 128 bits; q_overflow is set if the quotient
// needs more than 128 bits.
void div_u129_by_den(uint64_t n2, uint64_t n1, uint64_t n0,
                     uint64_t den_hi, uint64_t den_lo,
                     u128_t *q, int *q_overflow);

int fixed_mul_kernel(int64_t a, int64_t b, int64_t *result);
int microprice_kernel(uint64_t bp, uint64_t bq, uint64_t ap, uint64_t aq,
                      uint64_t *result, int *div_by_zero);

typedef struct {
  uint64_t prev_bp, prev_bq, prev_ap, prev_aq;
  int64_t acc;
  int has_prev;
} ofi_state_t;

void ofi_init(ofi_state_t *st);
int64_t ofi_kernel(ofi_state_t *st, uint64_t bp, uint64_t bq,
                   uint64_t ap, uint64_t aq);

#endif
