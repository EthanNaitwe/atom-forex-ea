"""Turns backtest files into a walk-forward verdict. Standard library only.

    python tools/backtest/analyse.py walkforward <run label>
    python tools/backtest/analyse.py single <run label>
"""
import json
import os
import random
import statistics
import sys
from collections import namedtuple
from datetime import datetime, timezone
from pathlib import Path

import protocol as P

COMMON = Path(os.environ.get("APPDATA", ".")) / "MetaQuotes/Terminal/Common/Files/ForexEA_tests"
Trade = namedtuple("Trade", "symbol strategy opened closed lots net commission equity spread point_value swap", defaults=[0.0])
Day = namedtuple("Day", "start low high last")


class Run:
    def __init__(self, settings, start_balance, trades, days):
        self.settings, self.start_balance, self.trades, self.days = settings, start_balance, trades, days
        known = [t.spread for t in trades if t.spread >= 0]
        self.typical_spread = statistics.median(known) if known else 0.0


def year(t):
    return datetime.fromtimestamp(t, timezone.utc).year


def load(path):
    meta, trades, days = {}, [], []
    for line in Path(path).read_text(encoding="latin-1").splitlines():
        f = line.split(",")
        if f[0] == "META":
            meta[f[1]] = f[2]
        elif f[0] == "TRADE":
            trades.append(Trade(f[2], int(f[3]), int(f[5]), int(f[6]), *map(float, f[7:14])))
        elif f[0] == "DAY":
            days.append(Day(int(f[1]), *map(float, f[2:5])))
    if meta.get("format") != "1" or int(meta.get("complete", -1)) != len(trades):
        raise ValueError(f"{path} is incomplete")
    return Run(meta["settings"], float(meta["start_balance"]), trades, days)


def cost(t, run, stress=1.0):
    """Money to take off a trade, beyond what the tester already charged."""
    spread = t.spread if t.spread >= 0 else run.typical_spread
    points = P.SLIPPAGE_BY_SYMBOL.get(t.symbol, P.SLIPPAGE_POINTS) * stress + spread * (stress - 1.0)
    return max(0.0, P.COMMISSION_PER_LOT * t.lots + t.commission) + points * t.point_value


def returns(run, years=None, stress=1.0):
    """Net return of each finished trade as a fraction of equity, by entry year."""
    out = []
    equity = run.start_balance
    for t in run.trades:
        if t.equity > 0:
            equity = t.equity
        if t.closed and (years is None or year(t.opened) in years):
            out.append((t.net - cost(t, run, stress)) / equity)
    return out


def profit_factor(rs):
    won, lost = sum(r for r in rs if r > 0), -sum(r for r in rs if r < 0)
    return won / lost if lost > 0 else (float("inf") if won > 0 else 0.0)


def daily(run, years=None, stress=1.0):
    """(low, high, last) factors against the previous day's end, after costs."""
    charges = {}
    for t in run.trades:
        day = t.opened - t.opened % 86400
        charges[day] = charges.get(day, 0.0) + cost(t, run, stress)
    out, previous = [], run.start_balance
    for d in run.days:
        c = charges.get(d.start, 0.0)
        if years is None or year(d.start) in years:
            out.append(((d.low - c) / previous, d.high / previous, (d.last - c) / previous))
        previous = d.last
    return out


def drawdown(days):
    """Largest fall in %, from daily lows. The day's high is assumed to come
    before its low, so this can only overstate."""
    level, peak, worst = 1.0, 1.0, 0.0
    for low, high, last in days:
        peak = max(peak, level * high)
        worst = max(worst, 1.0 - level * low / peak)
        level *= last
        peak = max(peak, level)
    return worst * 100.0


def growth(days):
    level = 1.0
    for _, _, last in days:
        level *= last
    return (level - 1.0) * 100.0


def trade_drawdown(rs):
    level, peak, worst = 1.0, 1.0, 0.0
    for r in rs:
        level *= 1.0 + r
        if level > peak:
            peak = level
        elif 1.0 - level / peak > worst:
            worst = 1.0 - level / peak
    return worst * 100.0


def monte_carlo(rs, runs=P.MONTE_CARLO_RUNS, seed=1):
    """95th percentile drawdown: the worse of shuffling single trades and blocks."""
    if not rs:
        return 0.0
    rng, n, result = random.Random(seed), len(rs), []
    for block in (1, P.BLOCK):
        falls = []
        for _ in range(runs):
            if block == 1:
                sample = rng.choices(rs, k=n)
            else:
                sample = []
                while len(sample) < n:
                    i = rng.randrange(n)
                    sample += (rs[i:i + block] + rs[:max(0, i + block - n)])
                sample = sample[:n]
            falls.append(trade_drawdown(sample))
        falls.sort()
        result.append(falls[int(0.95 * (len(falls) - 1))])
    return max(result)


def parse_settings(text):
    parts = text.split("_")
    return parts[0], tuple(float(v) for v in parts[1:])


def neighbours(point, points):
    """The setting itself and those one step away in one parameter."""
    axes = [sorted({p[i] for p in points}) for i in range(len(point))]
    near = [point]
    for i, axis in enumerate(axes):
        at = axis.index(point[i])
        for j in (at - 1, at + 1):
            if 0 <= j < len(axis):
                near.append(point[:i] + (axis[j],) + point[i + 1:])
    return [p for p in near if p in points]


def choose(runs, years):
    """Setting whose neighbourhood has the best median profit factor."""
    pf, enough = {}, {}
    for point, run in runs.items():
        rs = returns(run, years)
        pf[point], enough[point] = min(profit_factor(rs), 5.0), len(rs) >= P.MIN_TRAIN_TRADES
    scores = {p: statistics.median(pf[q] for q in neighbours(p, pf)) for p in pf if enough[p]}
    if not scores:
        return None, 0.0
    best = max(sorted(scores), key=scores.get)
    return best, scores[best]


def verdict(rs, days, stressed, by_year):
    pf, dd, mc = profit_factor(rs), drawdown(days), monte_carlo(rs)
    rest = growth_without_best(by_year)
    tests = [
        ("Trades", len(rs), f"at least {P.MIN_TRADES}", len(rs) >= P.MIN_TRADES),
        ("Profit factor", round(pf, 3), f"at least {P.MIN_PROFIT_FACTOR}", pf >= P.MIN_PROFIT_FACTOR),
        ("Max drawdown %", round(dd, 2), f"at most {P.MAX_DRAWDOWN}", dd <= P.MAX_DRAWDOWN),
        ("Monte Carlo 95% drawdown %", round(mc, 2), f"at most {P.MAX_MC_DRAWDOWN}", mc <= P.MAX_MC_DRAWDOWN),
        ("Stressed costs, total %", round(sum(stressed) * 100, 2), "above 0", sum(stressed) > 0),
        ("Without best year, total %", round(rest, 2), "above 0", rest > 0),
    ]
    return tests


def growth_without_best(by_year):
    totals = [sum(rs) * 100 for rs in by_year.values()]
    return sum(totals) - max(totals) if totals else 0.0


def stopped_early(run):
    """No entry in the last 60 days: the 50% backstop halt fired."""
    return not run.trades or run.trades[-1].opened < run.days[-1].start - 60 * 86400


def show(tests):
    for name, value, need, ok in tests:
        print(f"  {'pass' if ok else 'FAIL'}  {name:<28} {value:>9}   needs {need}")


def load_label(label, folder=COMMON):
    runs = [load(f) for f in sorted(Path(folder).glob(f"{label}__*.csv"))]
    if not runs:
        raise SystemExit(f"No files for {label} in {folder}")
    return runs


def walk_forward(label, folder=COMMON):
    loaded = load_label(label, folder)
    strategy = parse_settings(loaded[0].settings)[0]
    runs = {parse_settings(r.settings)[1]: r for r in loaded}
    if len(runs) != P.grid_size(strategy):
        raise SystemExit(f"{len(runs)} settings found, expected {P.grid_size(strategy)}: the grid is incomplete")
    names = list(P.GRIDS[strategy])
    print(f"\nStrategy {strategy}: {len(runs)} settings, {label}")

    whole = sorted(profit_factor(returns(r)) for r in runs.values())
    print(f"  All of {P.dev_period(strategy)[0].year}-{P.LAST_TEST_YEAR}, profit factor after costs: worst {whole[0]:.2f}, "
          f"median {statistics.median(whole):.2f}, best {whole[-1]:.2f}; "
          f"{sum(v > 1 for v in whole)} of {len(whole)} settings above 1")

    halted = [r.settings for r in runs.values() if stopped_early(r)]
    if halted:
        print(f"  WARNING: {len(halted)} settings lost 50% and stopped trading early. Later years without "
              f"trades count as no loss, so the result below is better than the truth")

    rs, stressed, days, by_year, folds = [], [], [], {}, []
    for test in range(P.first_test_year(strategy), P.LAST_TEST_YEAR + 1):
        train = range(test - P.TRAIN_YEARS, test)
        point, score = choose(runs, train)
        if point is None:
            print(f"  {test}: no setting had {P.MIN_TRAIN_TRADES} training trades; year skipped")
            by_year[test] = []
            continue
        got = returns(runs[point], {test})
        rs += got
        stressed += returns(runs[point], {test}, P.STRESS)
        days += daily(runs[point], {test})
        by_year[test] = got
        folds.append({"year": test, "setting": dict(zip(names, point)), "train_pf": score,
                      "test_pf": profit_factor(got), "trades": len(got), "total_pct": sum(got) * 100})
        print(f"  {test}: {point}  train {score:.2f}  test {profit_factor(got):.2f}  "
              f"{len(got)} trades  {sum(got) * 100:+.2f}%")
    tests = verdict(rs, days, stressed, by_year)
    show(tests)
    final, _ = choose(runs, range(P.LAST_TEST_YEAR - P.TRAIN_YEARS + 1, P.LAST_TEST_YEAR + 1))
    result = {"label": label, "strategy": strategy, "folds": folds,
              "tests": [dict(zip(("name", "value", "needs", "pass"), t)) for t in tests],
              "passed": all(t[3] for t in tests), "settings_halted_at_50pct": len(halted),
              "next_setting": dict(zip(names, final)) if final else None}
    print(f"  => {'PASSED' if result['passed'] else 'DID NOT PASS'}")
    return result


def single(label, folder=COMMON):
    for run in load_label(label, folder):
        rs = returns(run)
        by_year = {y: returns(run, {y}) for y in sorted({year(d.start) for d in run.days})}
        still_open = sum(not t.closed for t in run.trades)
        print(f"\n{run.settings}: {growth(daily(run)):+.2f}% after costs, {still_open} still open at the end")
        for y, got in by_year.items():
            print(f"  {y}: {len(got)} trades, profit factor {profit_factor(got):.2f}, {sum(got) * 100:+.2f}%")
        show(verdict(rs, daily(run), returns(run, None, P.STRESS), by_year))


if __name__ == "__main__":
    if len(sys.argv) != 3 or sys.argv[1] not in ("walkforward", "single"):
        raise SystemExit(__doc__)
    if sys.argv[1] == "single":
        single(sys.argv[2])
    else:
        outcome = walk_forward(sys.argv[2])
        target = Path(__file__).parents[2] / "results" / f"{sys.argv[2]}.json"
        target.parent.mkdir(exist_ok=True)
        target.write_text(json.dumps(outcome, indent=2, default=str) + "\n")
        print(f"  Saved {target}")
