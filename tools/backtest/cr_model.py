"""Simulates the 9 AM CR model (IMPLEMENTATION_PLAN.md, phase 3c) on 1-minute prices.

    python tools/backtest/cr_model.py E      Nasdaq 100 and S&P 500
    python tools/backtest/cr_model.py F      forex and gold

Needs numpy, and the price files written by Experts/Tests/ExportBars.mq5. Writes
one result file per setting, in the EA's own format, so analyse.py judges this
strategy exactly as it judged the others.
"""
import sys
from bisect import bisect_left, bisect_right
from collections import namedtuple
from concurrent.futures import ProcessPoolExecutor
from datetime import date, datetime, timedelta

import protocol as P
from analyse import COMMON

BARS = COMMON.parent / "ForexEA_bars"
NEWS = COMMON.parent / "ForexEA_news_history.csv"
HOUR = 3600

# point, lowest spread believed (points), commission in points (None: $7 a lot on a
# USD-based pair, which depends on the price), news currencies, USD side of a buy
Market = namedtuple("Market", "point min_spread commission news usd")
MARKETS = {
    "USTECH100M": Market(0.1, 10, 0, ("USD",), 0),
    "US500": Market(0.01, 40, 0, ("USD",), 0),
    "US30": Market(0.01, 150, 0, ("USD",), 0),
    "EURUSD": Market(0.00001, 6, 7, ("EUR", "USD"), -1),
    "GBPUSD": Market(0.00001, 8, 7, ("GBP", "USD"), -1),
    "USDJPY": Market(0.001, 7, None, ("USD", "JPY"), 1),
    "XAUUSD": Market(0.01, 15, 7, ("USD",), -1),
}
GROUPS = {"E": ("USTECH100M", "US500"), "F": ("EURUSD", "GBPUSD", "USDJPY", "XAUUSD")}

LOOKBACK = 120               # hourly candles searched for key levels
SWING = 2                    # higher lows needed on each side
GAP_AGE = 30 * 60
MAX_COST = 0.25              # of the risk
RISK, MAX_OPEN, MAX_USD = 0.005, 0.015, 0.010
NEWS_WINDOW = 30 * 60
START = 100000.0

Bar = namedtuple("Bar", "t o h l c s")
Signal = namedtuple("Signal", "at stop target")          # `at`: index of the entry bar
Trade = namedtuple("Trade", "symbol buy opened closed r mae stop_points spread commission level rr")


# ---- clocks ----

def sunday_from(y, m, d):
    day = date(y, m, d)
    return day + timedelta(days=(6 - day.weekday()) % 7)


def ny_offset(day):
    """Seconds to take off server time (GMT+2, +3 in European summer) to get New York time."""
    europe = sunday_from(day.year, 3, 25) <= day < sunday_from(day.year, 10, 25)
    us = sunday_from(day.year, 3, 8) <= day < sunday_from(day.year, 11, 1)
    return (7 + europe - us) * HOUR


def clock_fix(symbol, day):
    """Seconds to add to a price time to put it on the forex server clock. Found by matching
    each week's minute-by-minute moves with EURUSD; only the indices needed it."""
    if day >= date(2022, 7, 1) or sunday_from(day.year, 3, 25) <= day < sunday_from(day.year, 10, 25):
        return 0
    if symbol == "USTECH100M":                 # stayed on GMT+3 all year
        return -HOUR
    us_summer = sunday_from(day.year, 3, 8) <= day < sunday_from(day.year, 11, 1)
    return -HOUR if symbol in ("US500", "US30") and us_summer else 0


# ---- rules. Written for buys; sells use the same code on mirrored prices ----

def mirror(bars):
    return [Bar(b.t, -b.o, -b.l, -b.h, -b.c, b.s) for b in bars]


def key_level(hours, low):
    """Nearest hourly swing low or unfilled bullish gap at or below `low`, or None.
    `hours` are closed candles, the last being the 8am one."""
    best, later = None, float("inf")           # later: lowest low after candle k
    for k in range(len(hours) - 1, -1, -1):
        h = hours[k]
        if SWING <= k < len(hours) - SWING and h.l < later and h.l <= low and \
           all(h.l < hours[j].l for j in range(k - SWING, k + SWING + 1) if j != k):
            best = h.l if best is None else max(best, h.l)
        if k >= 2 and hours[k - 2].h < h.l and later > hours[k - 2].h and low > hours[k - 2].h:
            level = min(h.l, low)
            best = level if best is None else max(best, level)
        later = min(later, h.l)
    return best


def signals(bars, nine, last_entry, low, high, level, point):
    """Every confirmed entry in the window. bars start at 8:30; `nine` is the index of 9:00."""
    out, gaps, inverted = [], [], False
    extreme, at = float("inf"), None           # lowest low since 9:00
    for i in range(2, len(bars) - 1):
        b = bars[i]
        if i >= nine:
            if b.h >= high:
                break                          # the target has been used
            if b.l < extreme:
                extreme, at, inverted = b.l, i, False
        # Only earlier gaps can be inverted by this candle
        broken = [g for g in gaps if b.c > g[1]]
        gaps = [g for g in gaps if b.c <= g[1]]
        swept = i >= nine and extreme < low and extreme <= level
        if swept and any(b.t - g[0] <= GAP_AGE for g in broken):
            inverted = True
        if bars[i - 2].l > b.h:
            gaps.append((b.t, bars[i - 2].l))
        if not (swept and inverted):
            continue
        block = next((bars[j].o for j in range(at, -1, -1) if bars[j].c < bars[j].o), None)
        if block is None or b.c <= block:
            continue
        inverted = False                       # one entry per inversion
        if bars[i + 1].t > last_entry:
            break
        out.append(Signal(i + 1, extreme - point, high))
    return out


def run_trade(bars, sig, buy, spread, flat_at):
    """(result in R, worst R, risk, closing time). Bars show the bid, so a buy enters
    at the ask, and a sell leaves at it. Spread is included; other costs are not."""
    entry = bars[sig.at].o + (spread if buy else 0.0)
    shift = 0.0 if buy else spread
    stop = sig.stop - shift
    risk, worst = entry - stop, 0.0
    if risk <= 0:
        return None
    price, closed = None, None
    for b in bars[sig.at:]:
        if b.t >= flat_at:
            price, closed = b.o - shift, b.t
            break
        worst = min(worst, (b.l - shift - entry) / risk)
        if b.l - shift <= stop:
            # A gap through the stop fills at the open, which is worse
            price, closed = min(stop, b.o - shift), b.t
            break
        if b.h - shift >= sig.target:
            price, closed = sig.target, b.t
            break
    if price is None:
        price, closed = bars[-1].c - shift, bars[-1].t
    r = (price - entry) / risk
    return r, max(min(worst, r, 0.0), min(r, -1.0)), risk, closed


def commission_points(m, price):
    return m.commission if m.commission is not None else P.COMMISSION_PER_LOT * price / 100.0


def day_trades(symbol, hours, minutes, nine_at, blocked):
    """Trades one day could produce, per side, before the grid's limits are applied."""
    m, out = MARKETS[symbol], []
    eight = [b for b in minutes if nine_at - HOUR <= b.t < nine_at]
    if len(eight) < 50 or not hours or hours[-1].t != nine_at - HOUR:
        return out
    bars = [b for b in minutes if b.t >= nine_at - HOUR // 2]
    nine = bisect_left([b.t for b in bars], nine_at)
    for buy in (True, False):
        hs, ms, es = (hours, bars, eight) if buy else (mirror(hours), mirror(bars), mirror(eight))
        low, high = min(b.l for b in es), max(b.h for b in es)
        level = key_level(hs, low)
        if level is None or high <= low:
            continue
        distance = (low - level) / (high - low)
        for sig in signals(ms, nine, nine_at + 3 * HOUR, low, high, level, m.point):
            b = ms[sig.at]
            if blocked(b.t):
                continue
            spread = max(b.s, m.min_spread)
            done = run_trade(ms, sig, buy, spread * m.point, nine_at + 7 * HOUR)
            if done is None:
                continue
            r, mae, risk, closed = done
            points, com = risk / m.point, commission_points(m, abs(b.o))
            if (spread + com + P.SLIPPAGE_BY_SYMBOL.get(symbol, P.SLIPPAGE_POINTS)) / points > MAX_COST:
                continue
            entry = b.o + (spread * m.point if buy else 0.0)
            out.append(Trade(symbol, buy, b.t, closed, r, mae, points, spread, com, distance, (sig.target - entry) / risk))
    return sorted(out, key=lambda t: t.opened)


# ---- data ----

def news_check(currencies):
    with NEWS.open() as f:
        first, last = map(int, f.readline().split(","))
        times = sorted(int(a) for a, b in (x.strip().split(",") for x in f if x.strip()) if b in currencies)

    def blocked(t):
        if t - NEWS_WINDOW < first or t + NEWS_WINDOW > last:
            return True
        return bisect_right(times, t + NEWS_WINDOW) > bisect_left(times, t - NEWS_WINDOW)
    return blocked


def symbol_group(symbol):
    return next(g for g, symbols in GROUPS.items() if symbol in symbols)


def load_bars(symbol):
    """(bars, times on the forex server clock). Refuses data from the holdout."""
    import numpy as np
    kind = np.dtype([("t", "<i4"), ("s", "<i4"), ("o", "<f8"), ("h", "<f8"), ("l", "<f8"), ("c", "<f8")])
    a = np.memmap(BARS / f"{symbol}.bin", dtype=kind, mode="r")
    t = np.array(a["t"], dtype="i8")
    days, at = np.unique(t // 86400, return_inverse=True)
    t += np.array([clock_fix(symbol, date(1970, 1, 1) + timedelta(days=int(d))) for d in days])[at]
    if (np.diff(t) <= 0).any():
        raise ValueError(f"{symbol}: bars out of order")
    if datetime.utcfromtimestamp(int(t[-1])).date() > P.DEV[1]:
        raise ValueError(f"{symbol}: the file reaches into the holdout")
    return a, t


def to_bars(a, t, i, j):
    return [Bar(int(x), float(b["o"]), float(b["h"]), float(b["l"]), float(b["c"]), int(b["s"])) for x, b in zip(t[i:j], a[i:j])]


def simulate(symbol):
    """Every possible trade in one market."""
    import numpy as np
    a, t = load_bars(symbol)
    starts = np.flatnonzero(np.diff(t // HOUR, prepend=-1))
    highs, lows = np.maximum.reduceat(a["h"], starts), np.minimum.reduceat(a["l"], starts)
    hour_t = t[starts] // HOUR * HOUR
    blocked, out = news_check(MARKETS[symbol].news), []
    day = max(P.dev_period(symbol_group(symbol))[0], datetime.utcfromtimestamp(int(t[0])).date() + timedelta(days=8))
    while day <= P.DEV[1]:
        if day.weekday() < 5:
            midnight = (day - date(1970, 1, 1)).days * 86400
            nine = midnight + 9 * HOUR + ny_offset(day)
            k = int(np.searchsorted(hour_t, nine))
            i, j = np.searchsorted(t, [nine - HOUR, nine + 7 * HOUR + 600])
            if j > i and k > LOOKBACK:
                hours = [Bar(int(hour_t[x]), 0.0, float(highs[x]), float(lows[x]), 0.0, 0) for x in range(k - LOOKBACK, k)]
                minutes = to_bars(a, t, i, j)
                out += [(nine, x) for x in day_trades(symbol, hours, minutes, nine, blocked)]
        day += timedelta(days=1)
    return out


# ---- one setting ----

def select(found, end_hour, max_level, min_rr):
    """First trade per market per day that fits the setting, then the account limits."""
    used, chosen, is_open = set(), [], []
    for nine, t in sorted(found, key=lambda x: (x[1].opened, x[1].symbol)):
        if (t.symbol, nine) in used or t.opened > nine + (end_hour - 9) * HOUR or t.level > max_level or t.rr < min_rr:
            continue
        is_open = [x for x in is_open if x.closed >= t.opened]
        usd = sum(MARKETS[x.symbol].usd * (1 if x.buy else -1) for x in is_open + [t])
        if (len(is_open) + 1) * RISK > MAX_OPEN + 1e-9 or abs(usd) * RISK > MAX_USD + 1e-9:
            continue
        used.add((t.symbol, nine))
        is_open.append(t)
        chosen.append(t)
    return chosen


def report(trades, settings):
    """The EA's result format. Equity excludes the costs that analyse.py adds."""
    lines = ["META,format,1", f"META,settings,{settings}", f"META,start_balance,{START:.2f}"]
    days, level, i = [], START, 0
    while i < len(trades):
        start = trades[i].opened - trades[i].opened % 86400
        today = [t for t in trades[i:i + 50] if t.opened - t.opened % 86400 == start]
        money = level * RISK
        for n, t in enumerate(today):
            value = money / t.stop_points
            lines.append(f"TRADE,{i + n + 1},{t.symbol},5,{1 if t.buy else -1},{t.opened},{t.closed},"
                         f"{t.commission * value / P.COMMISSION_PER_LOT:.6f},{money * t.r:.4f},0,{level:.4f},{t.spread},{value:.8f},0")
        last = level + money * sum(t.r for t in today)
        low = level + money * sum(t.mae for t in today)      # as if every worst moment coincided
        days.append(f"DAY,{start},{min(low, last):.4f},{max(level, last):.4f},{last:.4f}")
        level, i = last, i + len(today)
    return "\n".join(lines + days + [f"META,complete,{len(trades)}"]) + "\n"


def main():
    if len(sys.argv) != 2 or sys.argv[1] not in GROUPS:
        raise SystemExit(__doc__)
    group = sys.argv[1]
    with ProcessPoolExecutor(2) as pool:
        found = [x for part in pool.map(simulate, GROUPS[group]) for x in part]
    label = f"grid-{group}-{datetime.now():%Y%m%d-%H%M%S}"
    COMMON.mkdir(exist_ok=True)
    for point in P.grid_points(group):
        settings = group + "".join(f"_{v:g}" for v in point.values())
        (COMMON / f"{label}__{settings}.csv").write_text(report(select(found, *point.values()), settings))
    print(f"{label}: {P.grid_size(group)} settings, {len(found)} possible trades")


if __name__ == "__main__":
    main()
