#!/usr/bin/env python3
"""Generate the 50,000-vector risk table binary used by firmware_risk_validate.c.
Reads the deterministic vector corpus from evidence generator output and writes
12 little-endian uint64 words per vector.  Expected digest computed separately
with g11-reference.py; see risk-50k-expected.json.
"""
import sys
from pathlib import Path
def main():
    vec_file = Path(sys.argv[1])
    out = Path(sys.argv[2])
    lines = [l.strip() for l in vec_file.read_text().splitlines() if l.strip()]
    tbl = bytearray()
    for line in lines:
        f = line.split()
        side, qty, price = int(f[0],16), int(f[1],16), int(f[2],16)
        maxq, maxn, pos, maxp = int(f[3],16), int(f[4],16), int(f[5],16), int(f[6],16)
        expv, maxe, tick, lot = int(f[7],16), int(f[8],16), int(f[9],16), int(f[10],16)
        kill, stale = int(f[11],16), int(f[12],16)
        eacc, ecode = int(f[13]), int(f[14],16)
        flags = (side&1) | ((kill&1)<<1) | ((stale&1)<<2)
        words = [flags,qty,price,pos,expv,maxq,maxn,maxp,maxe,tick,lot,(eacc&1)|((ecode&0xFF)<<1)]
        for w in words:
            tbl += (w & ((1<<64)-1)).to_bytes(8,'little')
    out.write_bytes(tbl)
    print('wrote', len(lines), 'vectors', len(tbl), 'bytes')
if __name__ == '__main__':
    main()
