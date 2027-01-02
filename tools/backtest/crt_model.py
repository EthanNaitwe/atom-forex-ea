"""Simulates the 4-hour CRT "model one" (IMPLEMENTATION_PLAN.md, phase 3d) on 1-minute prices.

    python tools/backtest/crt_model.py G      Nasdaq and US30
    python tools/backtest/crt_model.py H      forex

Fills, costs and account limits come from cr_model.py. Writes one result file per
setting for analyse.py, then compares the video's candle with the day's others.
"""
import statistics
import sys
from collections import namedtuple
from concurrent.futures import ProcessPoolExecutor
from datetime import date, datetime, timedelta

import analyse
import cr_model as C
import protocol as P

GROUPS = {"G": ("USTECH100M", "US30"), "H": ("EURUSD", "GBPUSD", "USDJPY")}
# New York opening hours of the 4-hour candles. The first is the video's
CANDLES = {"G": (2, 6, 10, 18, 22), "H": (1, 5, 9, 13, 17, 21)}
HOLD = {"G": 10, "H": 11}        # hours from the end of the range to 16:00, for the video's candle
M15, H4 = 900, 4 * C.HOUR
MAX_SWEPT = 3                    # candles 1 to 3 may be swept

Candle = namedtuple("Candle", "t h l c")


def quarter_hours(bars):
    out = []
    for b in bars:
        t = b.t - b.t % M15
        if out and out[-1].t == t:
            last = out[-1]
            out[-1] = Candle(t, max(last.h, b.h), min(last.l, b.l), b.c)
        else:
            out.append(Candle(t, b.h, b.l, b.c))
    return out


def signal(candles, low, middle, window_end):
    """The candle that gives a buy, or None. `candles` start when the range ends."""
    first = next((i for i, c in enumerate(candles) if c.l < low), None)
    if first is None or candles[first].t >= window_end:
        return None
    for i in range(first, min(first + MAX_SWEPT, len(candles) - 1)):
        swept, c = candles[i], candles[i + 1]
        if c.t != swept.t + M15 or c.h >= middle:
            return None                        # missing prices, or the first target has been used
        if c.l < swept.l and c.c > swept.l:
            return c
    return None


def day_trades(symbol, before, after, range_end, flat_at, blocked, free=False):
    """{(smallest stop, exit): trade}, for the first signal that could be traded.
    `before` is the range and `after` what follows it. free: leave out every cost."""
    m, options = C.MARKETS[symbol], []
    if len(before) < 200 or len(after) < 200:
        return []
    for buy in (True, False):
        bs, xs = (before, after) if buy else (C.mirror(before), C.mirror(after))
        low, high = min(b.l for b in bs), max(b.h for b in bs)
        middle = (low + high) / 2
        c = signal(quarter_hours(xs), low, middle, range_end + H4)
        if c is None:
            continue
        at = next((i for i, b in enumerate(xs) if b.t >= c.t + M15), None)
        if at is None or xs[at].t > c.t + M15 + 300 or blocked(xs[at].t):
            continue
        b = xs[at]
        spread = 0 if free else max(b.s, m.min_spread)
        com = 0 if free else C.commission_points(m, abs(b.o))
        slip = 0 if free else P.SLIPPAGE_BY_SYMBOL.get(symbol, P.SLIPPAGE_POINTS)
        if b.o + (spread * m.point if buy else 0.0) >= middle:
            continue
        found = {}
        for size in P.grid_values(P.GRIDS["G"]["min_stop"]):
            stop = min(c.l - m.point, b.o - size * (high - low))
            runs = [C.run_trade(xs, C.Signal(at, stop, target), buy, spread * m.point, flat_at) for target in (middle, high)]
            if None in runs:
                continue
            points = runs[0][2] / m.point
            if (spread + com + slip) / points > C.MAX_COST:
                continue
            (r1, w1, _, end1), (r2, w2, _, end2) = runs
            for kind, r, worst, end in ((1, r1, w1, end1), (2, (r1 + r2) / 2, (w1 + w2) / 2, max(end1, end2)), (3, r2, w2, end2)):
                found[round(size, 2), kind] = C.Trade(symbol, buy, b.t, end, r, worst, points, spread, com, 0.0, 0.0)
        if found:
            options.append(found)
    return options


def simulate(job):
    symbol, group, hour, free = job
    import numpy as np
    a, t = C.load_bars(symbol)
    blocked, out = C.news_check(C.MARKETS[symbol].news), []
    day = max(P.dev_period(group)[0], datetime.utcfromtimestamp(int(t[0])).date() + timedelta(days=2))
    while day < P.DEV[1]:
        begin = (day - date(1970, 1, 1)).days * 86400 + hour * C.HOUR + C.ny_offset(day)
        flat = begin + H4 + HOLD[group] * C.HOUR
        i, j, k = np.searchsorted(t, [begin, begin + H4, flat + 600])
        for found in day_trades(symbol, C.to_bars(a, t, i, j), C.to_bars(a, t, j, k), begin + H4, flat, blocked, free):
            out.append((begin, found))
        day += timedelta(days=1)
    return out


def pick(found, point):
    key = round(point["min_stop"], 2), int(point["exit"])
    return C.select([(begin, f[key]) for begin, f in found if key in f], 999, 1.0, 0.0)


def main():
    if len(sys.argv) != 2 or sys.argv[1] not in GROUPS:
        raise SystemExit(__doc__)
    group = sys.argv[1]
    jobs = [(s, group, h, free) for h in CANDLES[group] for free in (False, True) for s in GROUPS[group]]
    found = {}
    with ProcessPoolExecutor(4) as pool:
        for (s, _, h, free), part in zip(jobs, pool.map(simulate, jobs)):
            found.setdefault((h, free), []).extend(part)
    label = f"grid-{group}-{datetime.now():%Y%m%d-%H%M%S}"
    C.COMMON.mkdir(exist_ok=True)
    print(f"{label}\n  candle   trades   profit factor after costs (worst, median, best of 9)   average R: after costs, no costs")
    for h in CANDLES[group]:
        factors, net, gross, counts = [], [], [], []
        for point in P.grid_points(group):
            trades = pick(found[h, False], point)
            settings = group + "".join(f"_{v:g}" for v in point.values())
            path = C.COMMON / (f"{label}__{settings}.csv" if h == CANDLES[group][0] else f"other-{label[5:]}-{h}__{settings}.csv")
            path.write_text(C.report(trades, settings))
            rs = analyse.returns(analyse.load(path))
            factors.append(analyse.profit_factor(rs))
            net.append(statistics.mean(rs) / C.RISK)
            gross.append(statistics.mean(x.r for x in pick(found[h, True], point)))
            counts.append(len(rs))
        print(f"  {h:02}:00  {statistics.median(counts):6.0f}    {min(factors):.2f}  {statistics.median(factors):.2f}  {max(factors):.2f}"
              f"      {statistics.median(net):+.3f}  {statistics.median(gross):+.3f}" + ("   <- the video's" if h == CANDLES[group][0] else ""))


if __name__ == "__main__":
    main()
