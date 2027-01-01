// G11-RF2 physical validation firmware (test harness only; no RTL change).
// Feeds the exact 50,000-vector risk corpus through the fixed G11 core via
// Mode A risk packets, reconfiguring the six 64-bit risk limit/tick/lot CSRs
// per vector.  Compares each hardware output accept/code against the Python
// reference expectation carried in the vector table and computes an FNV-1a
// 64-bit digest over all output packet words.  Result is written to
// 0x04100400 in DDR for read-only JTAG retrieval.
#include <stdint.h>
#include <stddef.h>

#define G11_REG(off) (*(volatile uint32_t *)(0x40000000u + (off)))

#define REG_ID              0x000
#define REG_VERSION         0x004
#define REG_CAPABILITIES    0x00C
#define REG_CTRL            0x010
#define REG_STATUS          0x014
#define REG_EMERGENCY_CLEAR 0x02C
#define REG_MAX_ORDER_QTY_LO    0x040
#define REG_MAX_ORDER_QTY_HI    0x044
#define REG_MAX_ORDER_NOTIONAL_LO 0x048
#define REG_MAX_ORDER_NOTIONAL_HI 0x04C
#define REG_MAX_POSITION_LO     0x050
#define REG_MAX_POSITION_HI     0x054
#define REG_MAX_EXPOSURE_LO     0x058
#define REG_MAX_EXPOSURE_HI     0x05C
#define REG_PRICE_TICK_LO       0x060
#define REG_PRICE_TICK_HI       0x064
#define REG_QUANTITY_LOT_LO     0x068
#define REG_QUANTITY_LOT_HI     0x06C
#define REG_INPUT_EVENTS        0x080
#define REG_RISK_CHECKS         0x090
#define REG_ORDERS_ACCEPTED     0x094
#define REG_ORDERS_REJECTED     0x098
#define REG_ERROR_COUNT         0x0A0
#define REG_DMA_SRC             0x100
#define REG_DMA_DST             0x104
#define REG_DMA_BEATS           0x108
#define REG_DMA_CTRL            0x10C
#define REG_DMA_JOB_STATUS      0x110
#define REG_DMA_BEATS_READ      0x114
#define REG_DMA_BEATS_WRITTEN   0x118
#define REG_DMA_LAST_CYCLES     0x124
#define REG_PKTS_SUBMITTED      0x130
#define REG_PKTS_COMPLETED      0x134
#define REG_PKTS_ERROR          0x138
#define REG_ENG3_COMPLETED      0x160
#define REG_SAFETY_CTRL         0x168

#define IN_BUF_BASE   0x05000000u
#define OUT_BUF_BASE  0x06000000u
#define TABLE_BASE    0x08000000u
#define RESULT_BASE   0x04100400u
#define N_VECTORS     50000u
#define TABLE_WORDS   12u
#define TABLE_STRIDE  (TABLE_WORDS * 8u)

#define RESULT_MAGIC  0x52463256u /* "RF2V" */
#define CTRL_ALL      0x0000003Fu
#define CTRL_SOFT_RST 0x000000BFu
#define EMERGENCY_MAGIC 0xA5A50001u

typedef struct {
  uint32_t magic;
  uint32_t done;
  uint32_t status;
  uint32_t vectors_done;
  uint32_t accepted;
  uint32_t rejected;
  uint32_t mismatches;
  uint32_t header_mismatches;
  uint32_t job_errors;
  uint32_t timeout_errors;
  uint32_t first_mismatch_index;
  uint64_t first_mismatch_hw;
  uint64_t first_mismatch_exp;
  uint64_t digest;
  uint64_t expected_digest_from_table;
  uint32_t last_job_status;
  uint32_t last_seq;
  uint32_t hw_reg_risk_checks;
  uint32_t hw_reg_accepted;
  uint32_t hw_reg_rejected;
  uint32_t hw_reg_error_count;
  uint32_t hw_reg_pkts_submitted;
  uint32_t hw_reg_pkts_completed;
  uint32_t hw_reg_pkts_error;
  uint32_t hw_reg_eng3_completed;
  uint32_t hw_reg_dma_beats_read;
  uint32_t hw_reg_dma_beats_written;
  uint32_t hw_reg_dma_last_cycles;
  uint32_t probe_id;
  uint32_t probe_version;
  uint32_t probe_capabilities;
  uint32_t probe_status;
  uint32_t reserved[8];
} rf2_result_t;

static inline void dsb(void) { __asm__ volatile("dsb" ::: "memory"); }
static inline void dmb(void) { __asm__ volatile("dmb" ::: "memory"); }
static inline void isb(void) { __asm__ volatile("isb" ::: "memory"); }

static void wr32(uint32_t off, uint32_t v) {
  G11_REG(off) = v;
  dsb();
}

static uint32_t rd32(uint32_t off) {
  uint32_t v = G11_REG(off);
  dmb();
  return v;
}

static void wr64(uint32_t lo_off, uint32_t hi_off, uint64_t v) {
  wr32(lo_off, (uint32_t)v);
  wr32(hi_off, (uint32_t)(v >> 32));
}

static void pl_init(void) {
  *(volatile uint32_t *)0xF8000008u = 0xDF0Du;
  dsb();
  *(volatile uint32_t *)0xF8000900u = 0xFu;
  dsb();
  *(volatile uint32_t *)0xF8000240u = 0x0u;
  dsb();
}

static uint64_t fnv_word(uint64_t h, uint64_t w) {
  h ^= w;
  h *= 0x100000001B3ULL;
  return h;
}

static inline uint64_t make_hdr(uint32_t seq, uint32_t flags) {
  return ((uint64_t)1u << 56) | ((uint64_t)3u << 48) |
         ((uint64_t)(seq & 0xFFFFu) << 32) |
         ((uint64_t)(flags & 0xFFFFu) << 16) | 4u;
}

int main(void) {
  volatile rf2_result_t *res = (volatile rf2_result_t *)RESULT_BASE;
  volatile uint64_t *tbl = (volatile uint64_t *)TABLE_BASE;
  volatile uint64_t *inbuf = (volatile uint64_t *)IN_BUF_BASE;
  volatile uint64_t *outbuf = (volatile uint64_t *)OUT_BUF_BASE;

  res->done = 0;
  res->magic = 0;
  dsb();

  pl_init();
  wr32(REG_CTRL, CTRL_ALL);
  wr32(REG_EMERGENCY_CLEAR, EMERGENCY_MAGIC);
  wr32(REG_SAFETY_CTRL, 0);
  wr32(REG_CTRL, CTRL_SOFT_RST);
  for (volatile uint32_t i = 0; i < 2000u; i++) { }
  wr32(REG_CTRL, CTRL_ALL);
  wr32(REG_EMERGENCY_CLEAR, EMERGENCY_MAGIC);
  wr32(REG_SAFETY_CTRL, 0);
  dsb();

  uint32_t accepted = 0, rejected = 0, mismatches = 0, header_mismatches = 0;
  uint32_t job_errors = 0, timeout_errors = 0, vectors_done = 0;
  uint32_t first_mismatch_index = 0xFFFFFFFFu;
  uint64_t first_mismatch_hw = 0, first_mismatch_exp = 0;
  uint64_t digest = 0xCBF29CE484222325ULL;
  uint64_t expected_digest = 0xCBF29CE484222325ULL;
  uint32_t last_job_status = 0, last_seq = 0;

  for (uint32_t i = 0; i < N_VECTORS; i++) {
    const volatile uint64_t *v = tbl + (uint64_t)i * TABLE_WORDS;
    uint64_t w0 = v[0], qty = v[1], price = v[2], pos = v[3], expv = v[4];
    uint64_t maxq = v[5], maxn = v[6], maxp = v[7], maxe = v[8];
    uint64_t tick = v[9], lot = v[10], expmeta = v[11];
    uint32_t flags = (uint32_t)(w0 & 7u);
    uint32_t seq = (i + 1u) & 0xFFFFu;
    uint64_t hdr = make_hdr(seq, flags);

    wr64(REG_MAX_ORDER_QTY_LO, REG_MAX_ORDER_QTY_HI, maxq);
    wr64(REG_MAX_ORDER_NOTIONAL_LO, REG_MAX_ORDER_NOTIONAL_HI, maxn);
    wr64(REG_MAX_POSITION_LO, REG_MAX_POSITION_HI, maxp);
    wr64(REG_MAX_EXPOSURE_LO, REG_MAX_EXPOSURE_HI, maxe);
    wr64(REG_PRICE_TICK_LO, REG_PRICE_TICK_HI, tick);
    wr64(REG_QUANTITY_LOT_LO, REG_QUANTITY_LOT_HI, lot);

    inbuf[0] = hdr; inbuf[1] = qty; inbuf[2] = price; inbuf[3] = pos;
    inbuf[4] = expv; inbuf[5] = 0; inbuf[6] = 0; inbuf[7] = 0;
    dsb();

    /* Clear old job status, then start one 8-beat packet job. */
    wr32(REG_DMA_CTRL, 4u);
    for (volatile uint32_t k = 0; k < 8u; k++) { }
    wr32(REG_DMA_SRC, IN_BUF_BASE);
    wr32(REG_DMA_DST, OUT_BUF_BASE);
    wr32(REG_DMA_BEATS, 8u);
    wr32(REG_DMA_CTRL, 1u);

    uint32_t st = 0, guard = 0, timed_out = 0;
    for (;;) {
      st = rd32(REG_DMA_JOB_STATUS);
      if ((st & 1u) == 0u && (st & 0x0Eu) != 0u) break;
      if (++guard >= 2000000u) { timed_out = 1; break; }
    }
    last_job_status = st;
    last_seq = seq;
    if (timed_out) timeout_errors++;
    if ((st & 0x0Fu) != 0x2u) job_errors++;

    dsb();
    uint64_t o0 = outbuf[0], o1 = outbuf[1], o2 = outbuf[2], o3 = outbuf[3];
    uint64_t o4 = outbuf[4], o5 = outbuf[5], o6 = outbuf[6], o7 = outbuf[7];
    uint64_t hw_accept = o1 & 1u;
    uint32_t hw_code = (uint32_t)((o0 >> 8) & 0xFFu);
    uint32_t exp_accept = (uint32_t)(expmeta & 1u);
    uint32_t exp_code = (uint32_t)((expmeta >> 1) & 0xFFu);
    if (hw_accept) accepted++; else rejected++;
    if (hw_accept != exp_accept || hw_code != exp_code) {
      if (mismatches == 0) {
        first_mismatch_index = i;
        first_mismatch_hw = (hw_accept << 8) | hw_code;
        first_mismatch_exp = (exp_accept << 8) | exp_code;
      }
      mismatches++;
    }
    uint32_t hdr_seq = (uint32_t)((o0 >> 32) & 0xFFFFu);
    uint32_t hdr_eng = (uint32_t)((o0 >> 48) & 0xFFu);
    uint32_t hdr_ver = (uint32_t)((o0 >> 56) & 0xFFu);
    if (hdr_seq != seq || hdr_eng != 3u || hdr_ver != 1u) header_mismatches++;

    digest = fnv_word(digest, o0);
    digest = fnv_word(digest, o1);
    digest = fnv_word(digest, o2);
    digest = fnv_word(digest, o3);
    digest = fnv_word(digest, o4);
    digest = fnv_word(digest, o5);
    digest = fnv_word(digest, o6);
    digest = fnv_word(digest, o7);
    /* Reference output for a Mode A risk packet has only words 0 and 1
       non-zero; expected digest mirrors this. */
    expected_digest = fnv_word(expected_digest,
        ((uint64_t)1u << 56) | ((uint64_t)3u << 48) |
        ((uint64_t)seq << 32) |
        ((uint64_t)(0u & 0xFFu) << 24) |
        ((uint64_t)((exp_accept ? 0u : 4u) |
                    ((flags & 2u) ? 8u : 0u) |
                    ((flags & 4u) ? 16u : 0u)) << 16) |
        ((uint64_t)exp_code << 8));
    expected_digest = fnv_word(expected_digest, (uint64_t)exp_accept);
    for (int k = 2; k < 8; k++) expected_digest = fnv_word(expected_digest, 0);

    vectors_done = i + 1u;
    if (timed_out) break;
  }

  res->status = (mismatches || header_mismatches || job_errors ||
                 timeout_errors) ? 1u : 0u;
  res->vectors_done = vectors_done;
  res->accepted = accepted;
  res->rejected = rejected;
  res->mismatches = mismatches;
  res->header_mismatches = header_mismatches;
  res->job_errors = job_errors;
  res->timeout_errors = timeout_errors;
  res->first_mismatch_index = first_mismatch_index;
  res->first_mismatch_hw = first_mismatch_hw;
  res->first_mismatch_exp = first_mismatch_exp;
  res->digest = digest;
  res->expected_digest_from_table = expected_digest;
  res->last_job_status = last_job_status;
  res->last_seq = last_seq;
  res->hw_reg_risk_checks = rd32(REG_RISK_CHECKS);
  res->hw_reg_accepted = rd32(REG_ORDERS_ACCEPTED);
  res->hw_reg_rejected = rd32(REG_ORDERS_REJECTED);
  res->hw_reg_error_count = rd32(REG_ERROR_COUNT);
  res->hw_reg_pkts_submitted = rd32(REG_PKTS_SUBMITTED);
  res->hw_reg_pkts_completed = rd32(REG_PKTS_COMPLETED);
  res->hw_reg_pkts_error = rd32(REG_PKTS_ERROR);
  res->hw_reg_eng3_completed = rd32(REG_ENG3_COMPLETED);
  res->hw_reg_dma_beats_read = rd32(REG_DMA_BEATS_READ);
  res->hw_reg_dma_beats_written = rd32(REG_DMA_BEATS_WRITTEN);
  res->hw_reg_dma_last_cycles = rd32(REG_DMA_LAST_CYCLES);
  res->probe_id = rd32(REG_ID);
  res->probe_version = rd32(REG_VERSION);
  res->probe_capabilities = rd32(REG_CAPABILITIES);
  res->probe_status = rd32(REG_STATUS);
  dsb();
  res->magic = RESULT_MAGIC;
  res->done = 1u;
  dsb();
  for (;;) { __asm__ volatile("wfe"); }
}
