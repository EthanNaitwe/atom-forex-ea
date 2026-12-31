"""python tools/backtest/test_backtest.py"""
import contextlib
import io
import itertools
import random
import tempfile
import unittest
from datetime import datetime, timezone
from pathlib import Path

import analyse as an
import protocol as P
import run_mt5


def ts(y, m=1, d=1, h=0):
    return int(datetime(y, m, d, h, tzinfo=timezone.utc).timestamp())


def trade(opened, net, commission=0.0, spread=10.0, equity=10000.0, closed=None):
    return an.Trade("EURUSD", 1, opened, opened + 3600 if closed is None else closed, 0.5, net, commission, equity, spread, 0.5)


class Costs(unittest.TestCase):
    run_ = an.Run("A_20_2", 10000, [trade(0, 0), trade(0, 0, spread=20)], [])

    def test_normal(self):    # 3.50 commission + 4 points at 0.50
        self.assertAlmostEqual(an.cost(trade(0, 0), self.run_), 5.5)

    def test_commission_not_charged_twice(self):
        self.assertAlmostEqual(an.cost(trade(0, 0, commission=-3.5), self.run_), 2.0)
        self.assertAlmostEqual(an.cost(trade(0, 0, commission=-9), self.run_), 2.0)

    def test_stress(self):    # 3.50 + (6 slippage + 5 extra spread) at 0.50
        self.assertAlmostEqual(an.cost(trade(0, 0), self.run_, 1.5), 9.0)

    def test_unseen_spread_uses_median(self):
        self.assertAlmostEqual(an.cost(trade(0, 0, spread=-1), self.run_, 1.5), 3.5 + (6 + 7.5) * 0.5)


class Numbers(unittest.TestCase):
    def test_profit_factor(self):
        self.assertAlmostEqual(an.profit_factor([3, -1, -1]), 1.5)
        self.assertEqual(an.profit_factor([]), 0.0)

    def test_returns_by_entry_year_and_finished_only(self):
        r = an.Run("A", 10000, [trade(ts(2018), 105.5), trade(ts(2019), 55.5), trade(ts(2019, 2), 999, closed=0)], [])
        self.assertAlmostEqual(an.returns(r, {2019})[0], 0.005)
        self.assertEqual(len(an.returns(r)), 2)

    def test_drawdown_sees_inside_the_day(self):
        self.assertAlmostEqual(an.drawdown([(1, 1.1, 1.1), (0.9, 1.0, 1.0)]), 10.0)
        self.assertAlmostEqual(an.drawdown([(0.95, 1.0, 1.0)]), 5.0)

    def test_daily_costs_reduce_equity(self):
        r = an.Run("A", 10000, [trade(ts(2018, 1, 2, 5), 0)], [an.Day(ts(2018), 10000, 10000, 10000), an.Day(ts(2018, 1, 2), 9900, 10000, 10000)])
        low, high, last = an.daily(r)[1]
        self.assertAlmostEqual(low, 0.98945)
        self.assertAlmostEqual(last, 0.99945)

    def test_monte_carlo(self):
        self.assertAlmostEqual(an.monte_carlo([0.01] * 50, 50), 0.0)
        streaky = [0.005] * 100 + [-0.005] * 10 + [0.005] * 100
        self.assertGreater(an.monte_carlo(streaky, 300), an.trade_drawdown([-0.005] * 9))
        self.assertEqual(an.monte_carlo(streaky, 100), an.monte_carlo(streaky, 100))


class Choice(unittest.TestCase):
    def grid(self, pf):
        runs = {}
        for point, v in pf.items():
            trades = [trade(ts(2015, 1 + i % 12, 1 + i % 28), (100 * v if i % 2 else -100) + 5.5) for i in range(100)]
            runs[point] = an.Run("A", 10000, trades, [])
        return runs

    def test_prefers_a_plateau_to_a_spike(self):
        pf = {(float(x), float(y)): 0.8 for x in range(5) for y in range(5)}
        pf[(0.0, 0.0)] = 3.0
        for p in [(3, 3), (2, 3), (4, 3), (3, 2), (3, 4)]:
            pf[tuple(map(float, p))] = 1.4
        self.assertEqual(an.choose(self.grid(pf), {2015})[0], (3.0, 3.0))

    def test_only_training_years_count(self):
        self.assertIsNone(an.choose(self.grid({(1.0, 1.0): 2.0}), {2016})[0])


class EndToEnd(unittest.TestCase):
    def write(self, folder, edge):
        rng = random.Random(4)
        for point in itertools.product(*(P.grid_values(s) for s in P.GRIDS["A"].values())):
            rows, days, eq = [], [], 10000.0
            for i in range(9 * 12 * 6):
                t = ts(2015 + i // 72, 1 + i % 72 // 6, 1 + 4 * (i % 6), 9)
                net = (75 if rng.random() < 0.5 + edge else -50) if edge else rng.choice([50, -50])
                rows.append(f"TRADE,{i + 1},EURUSD,1,1,{t},{t + 3600},0.50,{net:.2f},0.00,{eq:.2f},10.0,0.50000")
                eq += net
                days.append(f"DAY,{t - 9 * 3600},{eq - 20:.2f},{eq:.2f},{eq:.2f}")
            text = f"A_{int(point[0])}_{point[1]:.2f}"
            body = ["META,format,1", f"META,settings,{text}", "META,start_balance,10000.00", *rows, *days, f"META,complete,{len(rows)}"]
            Path(folder, f"g__{text}.csv").write_text("\r\n".join(body))

    def run_case(self, edge):
        with tempfile.TemporaryDirectory() as d, contextlib.redirect_stdout(io.StringIO()):
            self.write(d, edge)
            return an.walk_forward("g", d)

    def test_real_edge_passes_and_coin_flips_fail(self):
        good, bad = self.run_case(0.1), self.run_case(0)
        self.assertTrue(good["passed"], good["tests"])
        self.assertFalse(bad["passed"])
        self.assertEqual([f["year"] for f in good["folds"]], list(range(2018, 2024)))

    def test_incomplete_grid_or_file_refused(self):
        with tempfile.TemporaryDirectory() as d, contextlib.redirect_stdout(io.StringIO()):
            self.write(d, 0.1)
            one = next(Path(d).glob("*.csv"))
            text = one.read_text()
            one.write_text(text[:text.index("META,complete")])
            self.assertRaises(ValueError, an.walk_forward, "g", d)
            one.unlink()
            self.assertRaises(SystemExit, an.walk_forward, "g", d)


class Files(unittest.TestCase):
    def test_stopped_early(self):
        days = [an.Day(ts(2018), 1, 1, 1), an.Day(ts(2019), 1, 1, 1)]
        self.assertTrue(an.stopped_early(an.Run("A", 1, [trade(ts(2018), 0)], days)))
        self.assertFalse(an.stopped_early(an.Run("A", 1, [trade(ts(2018, 12, 20), 0)], days)))

    def test_periods_do_not_overlap(self):
        self.assertLess(P.DEV[1], P.HOLDOUT[0])

    def test_grid_set(self):
        text = run_mt5.set_file("L", "B", {}, True)
        self.assertIn("InpPullbackStopAtr=1||1||0.5||2||Y", text)
        self.assertIn("InpUsePullback=true", text)
        self.assertIn("InpUseBreakout=false", text)
        self.assertIn("InpHaltDdPct=50", text)

    def test_daily_strategy_setup(self):
        text = run_mt5.set_file("L", "D", {}, True, {"InpDailyBars": 40, "InpDailyStopAtr": 2.0})
        for line in ("InpDailyBars=40", "InpDailyStopAtr=2", "InpUseDaily=true", "InpRiskPerTradePct=0.25", "InpUseNews=false"):
            self.assertIn(line + "\r\n", text)
        self.assertNotIn("||", text)
        self.assertEqual(len(P.grid_points("D")), 20)
        self.assertEqual((P.first_test_year("D"), P.first_test_year("A")), (2013, 2018))
        self.assertEqual(P.dev_period("AD")[0].year, 2015)
        self.assertNotIn("InpRiskPerTradePct", run_mt5.set_file("L", "A", {}, True))

    def test_resume_finds_missing_settings(self):
        points = P.grid_points("D")
        done = {an.parse_settings("D_20_3.00")[1], an.parse_settings("D_100_5.00")[1]}
        left = run_mt5.missing(points, done)
        self.assertEqual(len(left), 18)
        self.assertNotIn({"InpDailyBars": 20, "InpDailyStopAtr": 3.0}, left)

    def test_final_keeps_real_limits(self):
        self.assertNotIn("InpHaltDdPct", run_mt5.set_file("L", "A", {}, False))

    def test_holdout_guard(self):
        with tempfile.TemporaryDirectory() as d:
            old, run_mt5.RUNS = run_mt5.RUNS, Path(d) / "runs.csv"
            try:
                self.assertFalse(run_mt5.holdout_used())
                run_mt5.record({"label": "x", "kind": "holdout", "files": 0})
                self.assertFalse(run_mt5.holdout_used())
                run_mt5.record({"label": "x", "kind": "holdout", "files": "started"})
                self.assertTrue(run_mt5.holdout_used())
            finally:
                run_mt5.RUNS = old


if __name__ == "__main__":
    unittest.main()
