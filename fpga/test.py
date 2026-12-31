#!/usr/bin/env python3
"""TradingCore hardware validation over JTAG on ALINX AX7010 (xc7z010clg400-1).

Runs on the FPGA host; uses the previously proven openFPGALoader-hosted
`cordic_jtag serve` binary only as a generic JTAG scan-frame master
(read/write registers), with the same proven BSCANE2 39-bit frame protocol.
Every expected value is recomputed independently here in Python arbitrary
precision (no TypeScript import, no RTL import).
"""
import json, os, random, subprocess, sys, time
from pathlib import Path

HERE = Path(__file__).resolve().parent
HOST_TOOL = Path(os.environ.get("TRADINGCORE_JTAG_TOOL", "cordic_jtag"))
LIBDIR = os.environ.get("TRADINGCORE_JTAG_LIBDIR", "")
MASK64 = (1 << 64) - 1
S64 = 1 << 63

# scan-visible word indices (host tool byte offset = idx*4)
ID, VERSION, STATUS, CTRL, ARG_ADDR, ARG_DATA, RES_LO, RES_HI, FLAGS, CYC_LO, CYC_HI, START_LO, START_HI, DONE_LO, DONE_HI, LATENCY = range(16)
MOD_OFI, MOD_FIX, MOD_MICRO, MOD_RISK = 1, 2, 3, 4

class JtagServe:
    def __init__(self, tool=HOST_TOOL):
        env = dict(os.environ)
        env["LD_LIBRARY_PATH"] = LIBDIR + ":" + env.get("LD_LIBRARY_PATH", "")
        last_err = ""
        for attempt in range(12):
            self.p = subprocess.Popen([str(tool), "serve"], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                      stderr=subprocess.PIPE, text=True, bufsize=1, env=env)
            deadline = time.time() + 5
            while time.time() < deadline:
                line = self.p.stdout.readline()
                if not line:
                    last_err = self.p.stderr.read()
                    break
                try:
                    obj = json.loads(line)
                    if obj.get("ready") == 1:
                        return
                except Exception:
                    continue
            try:
                self.p.kill()
            except Exception:
                pass
            time.sleep(0.7)
        raise RuntimeError(f"JTAG serve could not open cable/ready: {last_err}")
    def cmd(self, obj):
        self.p.stdin.write(json.dumps(obj, separators=(",", ":")) + "\n")
        self.p.stdin.flush()
        while True:
            line = self.p.stdout.readline()
            if not line:
                raise RuntimeError("JTAG serve closed: " + self.p.stderr.read())
            try:
                return json.loads(line)
            except Exception:
                continue
    def read_word(self, idx):
        r = self.cmd({"op": "read", "reg": idx * 4})
        if not r.get("ok"):
            raise RuntimeError(f"read {idx}: {r}")
        return int(r["v"]) & 0xFFFFFFFF
    def write_word(self, idx, val):
        r = self.cmd({"op": "write", "reg": idx * 4, "v": int(val) & 0xFFFFFFFF})
        if not r.get("ok"):
            raise RuntimeError(f"write {idx}: {r}")
    def read64(self, lo_idx):
        return self.read_word(lo_idx) | (self.read_word(lo_idx + 1) << 32)
    def close(self):
        try:
            self.cmd({"op": "quit"})
        except Exception:
            pass
        self.p.wait(timeout=3)

def to_signed64(x):
    x &= MASK64
    return x - (1 << 64) if x >= S64 else x

def fixed_mul_kernel(a, b):
    # a,b are signed int64
    p = a * b
    r = (p + (1 << 31)) >> 32
    if r > S64 - 1: return S64 - 1, True
    if r < -S64: return -S64, True
    return r, False

def ofi_step(state, bp, bq, ap, aq):
    prev = state["prev"]
    acc = state["acc"]
    delta = 0
    if state["has"]:
        pbp, pbq, pap, paq = prev
        bid_term = (bq if bp >= pbp else 0) - (pbq if bp <= pbp else 0)
        ask_term = (aq if ap <= pap else 0) - (paq if ap >= pap else 0)
        delta = bid_term - ask_term
    total = acc + delta
    if total > S64 - 1: total = S64 - 1
    elif total < -S64: total = -S64
    state["acc"] = total
    state["prev"] = (bp, bq, ap, aq)
    state["has"] = True
    return total

def microprice_kernel(bp, bq, ap, aq):
    den = bq + aq
    if den == 0: return 0, True
    num = bp * aq + ap * bq
    val = (num + den // 2) // den
    assert 0 <= val <= MASK64
    return val, False

def risk_gate_kernel(x):
    if x["kill"]: return False, 1
    if x["stale"]: return False, 2
    if x["price"] <= 0 or x["qty"] <= 0: return False, 7
    if x["tick"] > 0 and x["price"] % x["tick"] != 0: return False, 7
    if x["lot"] > 0 and x["qty"] % x["lot"] != 0: return False, 7
    if x["qty"] > x["max_qty"]: return False, 3
    notional = (x["price"] * x["qty"] + 10**8 - 1) // 10**8
    if notional > x["max_notional"]: return False, 4
    resulting = x["pos"] + (x["qty"] if x["buy"] else -x["qty"])
    if abs(resulting) > x["max_pos"]: return False, 5
    if x["exposure"] + notional > x["max_exposure"]: return False, 6
    return True, 0

def hw_args(j, words):
    # load 32-bit word list starting at arg index 0; writes auto-increment
    j.write_word(ARG_ADDR, 0)
    for w in words:
        j.write_word(ARG_DATA, w)

def split64(v):
    v &= MASK64
    return [v & 0xFFFFFFFF, (v >> 32) & 0xFFFFFFFF]

def run_job(j, module, arg_words, timeout_s=5.0):
    before = (j.read_word(STATUS) >> 16) & 0xFFFF
    hw_args(j, arg_words)
    t0 = time.monotonic()
    j.write_word(CTRL, (module & 0xF) | (1 << 8))
    deadline = time.time() + timeout_s
    while True:
        st = j.read_word(STATUS)
        if ((st >> 16) & 0xFFFF) != before:
            break
        if time.time() > deadline:
            raise RuntimeError(f"job timeout module={module} status=0x{st:08x}")
    elapsed = time.monotonic() - t0
    res = j.read64(RES_LO)
    flags = j.read_word(FLAGS)
    lat = j.read_word(LATENCY)
    return res, flags, lat, st, elapsed

def main():
    results = {"schema": "tradingcore.g4-fpga-hardware-test/v1", "timestamp": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
               "host": os.uname().nodename, "device": "xc7z010clg400-1", "tests": [], "failures": []}
    j = JtagServe()
    checks = 0
    def check(name, ok, detail):
        nonlocal checks
        checks += 1
        results["tests"].append({"name": name, "ok": bool(ok), "detail": detail})
        if not ok:
            results["failures"].append({"name": name, "detail": detail})
        print(("PASS " if ok else "FAIL ") + name + ": " + detail, flush=True)
    try:
        idv = j.read_word(ID)
        ver = j.read_word(VERSION)
        check("id", idv == 0x54434734, f"0x{idv:08x} expected 0x54434734")
        check("version", ver == 0x00040000, f"0x{ver:08x} expected 0x00040000")

        # Measure actual fabric clock via free-running cycle counter over a known wall interval.
        wall0 = time.monotonic(); c0 = j.read64(CYC_LO); wall1 = time.monotonic()
        time.sleep(2.0)
        wall2 = time.monotonic(); c1 = j.read64(CYC_LO); wall3 = time.monotonic()
        elapsed = ((wall2 - wall1) + (wall3 - wall0)) / 2.0
        cycles = (c1 - c0) & MASK64
        freq_mhz = (cycles / elapsed) / 1e6
        results["clockMeasurement"] = {"cycles": cycles, "elapsedSeconds": elapsed, "measuredFabricMHz": freq_mhz,
                                       "method": "free-running fabric cycle counter read over JTAG before/after 2 s sleep; host read timestamps averaged"}
        check("clock_counter_running", cycles > 1_000_000 and 40 < freq_mhz < 65, f"cycles={cycles} elapsed={elapsed:.3f}s measured={freq_mhz:.3f} MHz (expect ~50 MHz)")

        # ---- tc_fixed_mul ----
        NEG_MIN = -S64
        POS_MAX = S64 - 1
        QONE = 1 << 32
        fixed_cases = [
            (0, 0), (QONE, QONE), (NEG_MIN, POS_MAX), (POS_MAX, POS_MAX),
            (NEG_MIN, 1), (NEG_MIN, NEG_MIN), (NEG_MIN, POS_MAX),
            (3 * QONE // 2, 9 * QONE // 4),
            (-(3 * QONE // 2), 9 * QONE // 4), (POS_MAX, 2), (1, -(1 << 31)),
            (random.Random(101).randint(-(1 << 63), (1 << 63) - 1), random.Random(102).randint(-(1 << 63), (1 << 63) - 1)),
        ]
        for i, (a, b) in enumerate(fixed_cases):
            exp_v, exp_ovf = fixed_mul_kernel(a, b)
            words = split64(a) + split64(b)
            res, flags, lat, st, el = run_job(j, MOD_FIX, words)
            got_s = to_signed64(res)
            ok = got_s == exp_v and ((flags & 1) == 1) == exp_ovf
            check(f"fixed_mul_case_{i}", ok, f"a={a} b={b} got={got_s} ovf={flags&1} lat={lat} exp={exp_v} exp_ovf={int(exp_ovf)}")
        results["latency_fixed_mul_raw_cycles"] = lat

        # ---- tc_ofi ----
        # Include first event, zero, asymmetric, repeated, all-max/extremes, saturation, then pseudorandom.
        rng = random.Random(424242)
        ofi_cases = [
            (10000000000, 0, 10000000000, 0),
            (10000000000, 0, 10000000000, 0),
            (10000000000, 100000000, 10100000000, 100000000),
            (10001000000, 500000000, 10002000000, 200000000),
            (10001000000, 500000000, 10002000000, 700000000),
            (9999000000, 900000000, 10002000000, 100000000),
            (9999000000, 900000000, 10002000000, 100000000),
            (9999000000, 900000000, 10002000000, 100000000),
        ]
        for _ in range(24):
            bp = 2500000000000 + rng.randint(-500, 500) * 1000000
            ap = bp + 500000000 + rng.randint(0, 5) * 1000000
            bq = rng.randint(0, 500) * 1000000
            aq = rng.randint(0, 500) * 1000000
            ofi_cases.append((bp, bq, ap, aq))
        # saturation sequences (starting from current random state; expected computed independently)
        ofi_cases += [(MASK64, MASK64, MASK64, MASK64), (0, MASK64, 0, MASK64), (MASK64, MASK64, MASK64, MASK64), (0, MASK64, MASK64, MASK64), (MASK64, 0, 0, MASK64)]
        ofi_state = {"prev": (0, 0, 0, 0), "has": False, "acc": 0}
        for i, (bp, bq, ap, aq) in enumerate(ofi_cases):
            exp = ofi_step(ofi_state, bp, bq, ap, aq)
            words = split64(bp) + split64(bq) + split64(ap) + split64(aq)
            res, flags, lat, st, el = run_job(j, MOD_OFI, words)
            got_s = to_signed64(res)
            check(f"ofi_case_{i}", got_s == exp, f"got={got_s} exp={exp} lat={lat}")
        results["latency_ofi_raw_cycles"] = lat

        # ---- tc_microprice ----
        micro_cases = [
            (MASK64, MASK64, MASK64, MASK64),
            (S64, MASK64, MASK64, MASK64),
            (10000000000, 100000000, 10200000000, 300000000),
            (10000000000, 0, 10200000000, 0),
            (0, MASK64, MASK64, MASK64),
            (MASK64, 1, 0, 1),
            (12345678901234, 987654321, 12345678901235, 123456789),
        ]
        for _ in range(10):
            bp = rng.randint(0, MASK64); ap = rng.randint(0, MASK64)
            bq = rng.randint(0, MASK64); aq = rng.randint(0, MASK64)
            micro_cases.append((bp, bq, ap, aq))
        for i, (bp, bq, ap, aq) in enumerate(micro_cases):
            exp_v, exp_dz = microprice_kernel(bp, bq, ap, aq)
            words = split64(bp) + split64(bq) + split64(ap) + split64(aq)
            res, flags, lat, st, el = run_job(j, MOD_MICRO, words)
            got = res & MASK64
            ok = got == exp_v and (((flags >> 1) & 1) == 1) == exp_dz
            check(f"microprice_case_{i}", ok, f"got={got} exp={exp_v} divzero={(flags>>1)&1} exp_dz={int(exp_dz)} lat={lat}")
        results["latency_microprice_raw_cycles"] = lat

        # ---- tc_risk_gate ----
        base = {"buy": True, "qty": 100000000, "price": 2500000000000, "max_qty": 500000000,
                "max_notional": 10000000000000, "pos": 0, "max_pos": 1000000000,
                "exposure": 0, "max_exposure": 50000000000000, "kill": False, "stale": False,
                "tick": 1000000, "lot": 10000}
        risk_cases = [
            {},
            {"kill": True, "stale": True},
            {"stale": True, "price": 0},
            {"price": 0},
            {"price": 2500000000001},              # tick violation
            {"qty": 100000001},                     # lot violation (qty % 10000 != 0)
            {"qty": 600000000},                     # max qty
            {"max_notional": 2499900000000},        # notional > max: price*qty = 2.5e13 /1e8 = 250000? wait
            {"max_notional": 2500000000000},        # exactly at limit -> OK
            {"buy": False, "pos": 1000000000, "qty": 100000000},  # reduce/sell ok
            {"buy": True, "pos": 1000000000, "qty": 100000000},   # max position
            {"max_exposure": 100000000000},         # max exposure
            {"exposure": 60000000000000},           # exposure already over
        ]
        for i, patch in enumerate(risk_cases):
            c = dict(base); c.update(patch)
            exp_accept, exp_code = risk_gate_kernel(c)
            words = split64(c["qty"]) + split64(c["price"]) + split64(c["max_qty"]) + split64(c["max_notional"]) + \
                    split64(c["pos"]) + split64(c["max_pos"]) + split64(c["exposure"]) + split64(c["max_exposure"]) + \
                    split64(c["tick"]) + split64(c["lot"]) + [((1 if c["buy"] else 0) | (2 if c["kill"] else 0) | (4 if c["stale"] else 0))]
            res, flags, lat, st, el = run_job(j, MOD_RISK, words)
            got_code = res & 0xFF
            got_accept = (flags >> 2) & 1
            ok = (got_accept == int(exp_accept)) and (got_code == exp_code)
            check(f"risk_gate_case_{i}", ok, f"got accept={got_accept} code={got_code} lat={lat} exp accept={int(exp_accept)} code={exp_code}")
        results["latency_risk_gate_raw_cycles"] = lat
        results["latency_note"] = "raw cycles from argument launch edge to controller out_valid capture; OFI=1; multicycle modules include one synchronous observation edge over RTL contract cycles (fixed_mul/microprice/risk_gate)."
        results["host_jtag_latency"] = "register accesses go over JTAG/FTDI; see elapsed wall time per job; not fabric kernel latency."
    finally:
        j.close()
    results["checks"] = checks
    results["failed"] = len(results["failures"])
    out = Path(os.environ.get("TRADINGCORE_FPGA_RESULTS", str(HERE / "evidence" / "results.json")))
    out.write_text(json.dumps(results, indent=2) + "\n")
    print(f"TC_FPGA_HW_RESULT checks={checks} failures={len(results['failures'])} measured_fabric_MHz={results.get('clockMeasurement',{}).get('measuredFabricMHz')}")
    print("results:", out)
    return 1 if results["failures"] else 0

if __name__ == "__main__":
    sys.exit(main())
