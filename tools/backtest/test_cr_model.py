import unittest
from datetime import date, datetime, timezone

import analyse
import cr_model as C
import protocol as P

NINE = int(datetime(2023, 12, 13, 16, 0, tzinfo=timezone.utc).timestamp())     # 9:00 New York on the server clock


def bar(minute, o, h, l, c, spread=0):
    return C.Bar(NINE + minute * 60, o, h, l, c, spread)


def hour(i, h, l):
    return C.Bar(i * 3600, 0, h, l, 0, 0)


def video_day():
    """8am range 100 to 200; a fall through 100 to 95 leaves a gap (104 to 108), then a close at 110."""
    bars = [bar(m, 150, 151, 149, 150) for m in range(-60, 0)]
    bars[5] = bar(-55, 150, 200, 149, 150)
    bars[10] = bar(-50, 150, 151, 100, 150)
    bars += [bar(0, 130, 131, 120, 121), bar(1, 121, 122, 108, 109), bar(2, 109, 110, 103, 104), bar(3, 104, 104, 97, 98),
             bar(4, 98, 99, 95, 99), bar(5, 99, 105, 98, 104), bar(6, 104, 111, 103, 110), bar(7, 110, 130, 109, 129)]
    bars += [bar(m, 129 + (m - 8) * 5, 134 + (m - 8) * 5, 128 + (m - 8) * 5, 134 + (m - 8) * 5) for m in range(8, 30)]
    return bars


class Clock(unittest.TestCase):
    def test_new_york_time(self):
        for day, hours in ((date(2023, 1, 10), 7), (date(2023, 7, 10), 7), (date(2023, 3, 20), 6), (date(2023, 10, 30), 6),
                           (date(2023, 3, 10), 7), (date(2023, 3, 27), 7), (date(2023, 11, 6), 7)):
            self.assertEqual(C.ny_offset(day), hours * 3600, day)


    def test_index_clocks(self):
        fix = lambda s, *d: C.clock_fix(s, date(*d)) // 3600
        self.assertEqual([fix("US500", 2020, 3, 16), fix("US500", 2020, 1, 15), fix("US500", 2020, 7, 1), fix("US500", 2023, 3, 16), fix("US30", 2020, 3, 16)], [-1, 0, 0, 0, -1])
        self.assertEqual([fix("USTECH100M", 2021, 1, 15), fix("USTECH100M", 2021, 7, 1), fix("USTECH100M", 2023, 1, 16)], [-1, 0, 0])
        self.assertEqual(fix("EURUSD", 2020, 3, 16), 0)


class KeyLevel(unittest.TestCase):
    def test_swing_low(self):
        lows = [12, 11, 9, 11, 12, 13, 10]
        hours = [hour(i, 20, l) for i, l in enumerate(lows)]
        self.assertEqual(C.key_level(hours, 10), 9)
        self.assertIsNone(C.key_level(hours, 8.5), "above the 8am low")
        hours[5] = hour(5, 20, 8)
        self.assertIsNone(C.key_level(hours, 10), "broken swing")

    def test_gap(self):
        hours = [hour(0, 5, 4), hour(1, 9, 5), hour(2, 12, 8), hour(3, 13, 9), hour(4, 14, 10)]
        self.assertEqual(C.key_level(hours, 10), 8)
        self.assertEqual(C.key_level(hours, 7), 7, "already inside the gap")
        self.assertEqual(C.key_level(hours[:3], 8), 8)
        filled = hours[:3] + [hour(3, 13, 5)]
        self.assertIsNone(C.key_level(filled, 5), "filled gap")


class Entry(unittest.TestCase):
    def find(self, bars, level=97):
        bars = [b for b in bars if b.t >= NINE - 1800]
        return bars, C.signals(bars, 30, NINE + 3 * 3600, 100, 200, level, 0.01)

    def test_video_example(self):
        bars, got = self.find(video_day())     # later signals come from older gaps; only the first is traded
        self.assertEqual(bars[got[0].at].t, NINE + 7 * 60)
        self.assertAlmostEqual(got[0].stop, 94.99)
        self.assertEqual(got[0].target, 200)

    def test_needs_the_key_level(self):
        self.assertEqual(self.find(video_day(), 90)[1], [])

    def test_no_entry_once_the_target_was_hit(self):
        day = video_day()
        day[60] = bar(0, 130, 200, 120, 121)
        self.assertEqual(self.find(day)[1], [])

    def test_needs_a_close_above_the_gap(self):
        day = [b if b.t <= NINE + 5 * 60 else bar((b.t - NINE) // 60, 104, 107, 103, 104) for b in video_day()]
        self.assertEqual(self.find(day)[1], [])

    def test_later_prices_do_not_change_a_signal(self):
        day = video_day()
        first = self.find(day)[1]
        cut = self.find(day[:69])[1]
        self.assertTrue(cut)
        self.assertEqual(cut, first[:len(cut)])
        day[70:] = [bar(m, 50, 51, 49, 50) for m in range(10, 30)]
        self.assertEqual(self.find(day)[1][0], first[0])

    def test_sells_mirror_buys(self):
        bars = [C.Bar(b.t, 300 - b.o, 300 - b.l, 300 - b.h, 300 - b.c, 0) for b in video_day()]
        bars = [b for b in C.mirror(bars) if b.t >= NINE - 1800]
        got = C.signals(bars, 30, NINE + 3 * 3600, -200, -100, -203, 0.01)
        self.assertEqual(got[0].at, 37)
        self.assertAlmostEqual(got[0].stop, -205.01)


class Fill(unittest.TestCase):
    def go(self, bars, buy=True, spread=0.0, stop=90.0, target=120.0):
        return C.run_trade(bars, C.Signal(0, stop, target), buy, spread, NINE + 7 * 3600)

    def test_target_and_stop(self):
        self.assertAlmostEqual(self.go([bar(0, 100, 101, 99, 100), bar(1, 100, 121, 99, 120)])[0], 2.0)
        self.assertAlmostEqual(self.go([bar(0, 100, 101, 89, 100)])[0], -1.0)
        self.assertAlmostEqual(self.go([bar(0, 100, 125, 89, 100)])[0], -1.0, msg="both in one candle is a loss")
        self.assertAlmostEqual(self.go([bar(0, 100, 101, 99, 100), bar(1, 80, 81, 79, 80)])[0], -2.0, msg="gap through the stop")

    def test_spread_costs_both_directions_the_same(self):
        flat = [bar(0, 100, 100, 100, 100), C.Bar(NINE + 7 * 3600, 100, 100, 100, 100, 0)]
        buy = self.go(flat, True, 1.0)
        sell = self.go(C.mirror(flat), False, 1.0, stop=-110.0, target=-80.0)
        self.assertAlmostEqual(buy[0], -1 / 11)
        self.assertAlmostEqual(sell[0], -1 / 11)


class Report(unittest.TestCase):
    def test_round_trip_through_the_analyser(self):
        base = dict(mae=-0.5, stop_points=100.0, spread=10.0, commission=7.0, level=0.1, rr=3.0)
        trades = [C.Trade("EURUSD", True, NINE, NINE + 600, 2.0, **base),
                  C.Trade("USDJPY", True, NINE + 60, NINE + 600, -1.0, **base)]
        import tempfile, pathlib
        with tempfile.TemporaryDirectory() as d:
            path = pathlib.Path(d) / "x.csv"
            path.write_text(C.report(trades, "F_10_0.25_1"))
            run = analyse.load(path)
        # 7 points commission and 4 slippage on a 100-point stop is 0.11 R
        for got, want in zip(analyse.returns(run), (1.89, -1.11)):
            self.assertAlmostEqual(got, want * 0.005, places=6)
        # Stress adds half the spread and half the slippage
        self.assertAlmostEqual(analyse.returns(run, None, 1.5)[0], (1.89 - 0.07) * 0.005, places=6)

    def test_account_limits(self):
        base = dict(r=1.0, mae=0.0, stop_points=100.0, spread=1.0, commission=7.0, level=0.1, rr=3.0)
        t = [C.Trade(s, True, NINE + i, NINE + 999, **base) for i, s in enumerate(("EURUSD", "GBPUSD", "XAUUSD", "USDJPY"))]
        got = C.select([(NINE, x) for x in t] + [(NINE, t[0]._replace(opened=NINE + 500))], 12, 1.0, 1)
        self.assertEqual([x.symbol for x in got], ["EURUSD", "GBPUSD", "USDJPY"])      # gold would be 1.5% against USD
        self.assertEqual(C.select([(NINE, t[0])], 12, 1.0, 4), [])
        self.assertEqual(C.select([(NINE, t[0])], 12, 0.05, 1), [])


if __name__ == "__main__":
    unittest.main()
