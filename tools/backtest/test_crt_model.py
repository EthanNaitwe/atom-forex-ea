import unittest
from datetime import datetime, timezone

import cr_model as C
import crt_model as M

BEGIN = int(datetime(2023, 8, 16, 8, 0, tzinfo=timezone.utc).timestamp())     # 1:00 New York on the server clock
END = BEGIN + M.H4


def candle(i, o, h, l, c, start=END):
    """One 15-minute candle as 15 one-minute bars that open at o and close at c."""
    bars = []
    for m in range(15):
        p = o + (c - o) * m / 15
        q = o + (c - o) * (m + 1) / 15
        bars.append([start + i * 900 + m * 60, p, max(p, q), min(p, q), q])
    bars[5][2], bars[9][3] = h, l
    return [C.Bar(*b, 0) for b in bars]


RANGE = [b for i in range(16) for b in candle(i, 150, 200 if i == 3 else 151, 100 if i == 9 else 149, 150, BEGIN)]


def after(*shapes, then=150, hours=11):
    bars = [b for i, s in enumerate(shapes) for b in candle(i, *s)]
    return bars + [b for i in range(len(shapes), hours * 4 + 1) for b in candle(i, then, then, then, then)]


BREAK = (190, 210, 189, 205)      # takes the range high of 200
SWEEP = (205, 215, 204, 208)      # above 210, closes back below it


class Signal(unittest.TestCase):
    def sell(self, *shapes, **kw):
        bars = C.mirror(after(*shapes, **kw))
        return M.signal(M.quarter_hours(bars), -200, -150, END + M.H4)

    def test_second_candle_sweeps(self):
        self.assertEqual(self.sell(BREAK, SWEEP).t, END + 900)

    def test_close_beyond_the_high_moves_the_count_on(self):
        self.assertEqual(self.sell(BREAK, (205, 220, 204, 215), (215, 225, 210, 218)).t, END + 1800)

    def test_video_eurusd_example(self):
        """Candle 3 does not take candle 2's high; candle 4 takes candle 3's."""
        got = self.sell((190, 206, 189, 204), (204, 212, 203, 207), (207, 209, 203, 205), (205, 211, 204, 208))
        self.assertEqual(got.t, END + 3 * 900)

    def test_dead_after_candle_four(self):
        up = [(190 + 10 * i, 205 + 10 * i, 189 + 10 * i, 204 + 10 * i) for i in range(1, 5)]
        self.assertIsNone(self.sell(*up, (244, 250, 240, 242)))

    def test_late_break_or_used_target(self):
        self.assertIsNone(self.sell(*[(190, 191, 189, 190)] * 16, BREAK, SWEEP))
        self.assertIsNone(self.sell(BREAK, (205, 215, 150, 208)))


class Trades(unittest.TestCase):
    def go(self, bars, buy_side=False, blocked=lambda t: False, symbol="USTECH100M"):
        before = C.mirror(RANGE) if buy_side else RANGE
        got = M.day_trades(symbol, before, C.mirror(bars) if buy_side else bars, END, END + 11 * 3600, blocked, True)
        return got[0] if got else None

    def test_sell_to_each_target(self):
        bars = after(BREAK, SWEEP, (208, 208, 140, 141), (141, 141, 99, 100), then=100)
        got = self.go(bars)
        self.assertEqual(got[0.1, 1].opened, END + 1800)
        self.assertFalse(got[0.1, 1].buy)
        risk = 10.0                       # 0.1 x the 100-point range beats the 7.1-point wick
        self.assertAlmostEqual(got[0.1, 1].r, 58 / risk, places=6)
        self.assertAlmostEqual(got[0.1, 3].r, 108 / risk, places=6)
        self.assertAlmostEqual(got[0.1, 2].r, 83 / risk, places=6)
        self.assertAlmostEqual(got[0.3, 1].r, 58 / 30, places=6)

    def test_half_can_stop_out_after_the_first_target(self):
        got = self.go(after(BREAK, SWEEP, (208, 208, 145, 150), (150, 260, 150, 255), then=255))
        self.assertAlmostEqual(got[0.1, 2].r, (5.8 - 1) / 2, places=6)

    def test_buys_mirror_sells(self):
        bars = after(BREAK, SWEEP, (208, 208, 140, 141), (141, 141, 99, 100), then=100)
        sell, buy = self.go(bars), self.go(bars, True)
        self.assertTrue(buy[0.2, 2].buy)
        self.assertAlmostEqual(sell[0.2, 2].r, buy[0.2, 2].r)

    def test_news_blocks(self):
        self.assertIsNone(self.go(after(BREAK, SWEEP), blocked=lambda t: True))

    def test_later_prices_do_not_change_the_entry(self):
        a = self.go(after(BREAK, SWEEP, (208, 209, 190, 191), then=100))
        b = self.go(after(BREAK, SWEEP, (208, 209, 190, 191), then=300))
        self.assertEqual((a[0.1, 1].opened, a[0.1, 1].stop_points), (b[0.1, 1].opened, b[0.1, 1].stop_points))


if __name__ == "__main__":
    unittest.main()
