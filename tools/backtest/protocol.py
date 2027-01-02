"""The test protocol from IMPLEMENTATION_PLAN.md section 7, fixed before any run.

Do not change these after seeing results: that would defeat the purpose.
"""
from datetime import date
from itertools import product

DEV = (date(2015, 1, 1), date(2023, 12, 31))
HOLDOUT = (date(2024, 1, 1), date(2026, 12, 25))
TRAIN_YEARS = 3
LAST_TEST_YEAR = 2023

# D is slow, so it gets more years. Its extra history is older, never newer.
# E starts when 1-minute index data does.
DEV_START = {"D": date(2010, 1, 1), "E": date(2018, 1, 1), "G": date(2018, 1, 1)}
# D: smaller trades so more trends fit inside the same total limits. News is off:
# the calendar starts in 2015 and D enters overnight. The larger deposit keeps
# lot rounding from hiding the result; the size an account needs is reported.
EXTRA_INPUTS = {"D": {"InpRiskPerTradePct": 0.25, "InpUseNews": "false"}}
DEPOSIT = {"D": 100000}

# input name: (start, step, stop). The middle of each is the plan's starting value.
GRIDS = {
    "A": {"InpBreakoutBars": (10, 10, 50), "InpBreakoutStopAtr": (1.5, 0.5, 3.0)},
    "B": {"InpPullbackRsi": (30, 5, 45), "InpPullbackStopAtr": (1.0, 0.5, 2.0), "InpPullbackTargetR": (1.5, 0.5, 3.0)},
    "C": {"InpReversionMaxAdx": (15, 5, 30), "InpReversionStopAtr": (1.0, 0.5, 2.0), "InpReversionMaxBars": (12, 12, 36)},
    "D": {"InpDailyBars": (20, 20, 100), "InpDailyStopAtr": (2.0, 1.0, 5.0)},
    # 9 AM CR model, simulated by cr_model.py: E on indices, F on forex and gold.
    # Latest entry hour (New York), key level distance (x 8am range), least reward (x risk)
    "E": {"end_hour": (10, 1, 12), "max_level": (0.25, 0.25, 1.0), "min_reward": (1, 1, 3)},
    "F": {"end_hour": (10, 1, 12), "max_level": (0.25, 0.25, 1.0), "min_reward": (1, 1, 3)},
    # 4-hour CRT, simulated by crt_model.py: G on indices, H on forex.
    # Smallest stop (x range); exit: 1 all at the middle, 2 half at each, 3 all at the far side
    "G": {"min_stop": (0.1, 0.1, 0.3), "exit": (1, 1, 3)},
    "H": {"min_stop": (0.1, 0.1, 0.3), "exit": (1, 1, 3)},
}
SWITCH = {"A": "InpUseBreakout", "B": "InpUsePullback", "C": "InpUseReversion", "D": "InpUseDaily"}

# Costs added on top of the tester's own spread and swap
COMMISSION_PER_LOT = 7.0     # round trip, less whatever the tester already charged
SLIPPAGE_POINTS = 4.0        # round trip: 0.2 pips on entry and 0.2 on exit
SLIPPAGE_BY_SYMBOL = {"XAUUSD": 20.0, "US500": 50.0, "USTECH100M": 10.0, "US30": 200.0}
STRESS = 1.5                 # spread and slippage multiplier in the stress test

MIN_TRAIN_TRADES = 60        # a setting with fewer in 3 years cannot be chosen
MONTE_CARLO_RUNS = 5000
BLOCK = 10                   # consecutive trades kept together

MIN_TRADES = 200
MIN_PROFIT_FACTOR = 1.2
MAX_DRAWDOWN = 7.0
MAX_MC_DRAWDOWN = 10.0


def dev_period(use):
    """Combinations use the latest start, so every strategy has its data."""
    return max(DEV_START.get(s, DEV[0]) for s in use), DEV[1]


def first_test_year(strategy):
    return dev_period(strategy)[0].year + TRAIN_YEARS


def grid_values(spec):
    start, step, stop = spec
    return [start + step * i for i in range(int(round((stop - start) / step)) + 1)]


def grid_size(strategy):
    n = 1
    for spec in GRIDS[strategy].values():
        n *= len(grid_values(spec))
    return n


def grid_points(strategy):
    names = list(GRIDS[strategy])
    return [dict(zip(names, values)) for values in product(*(grid_values(GRIDS[strategy][n]) for n in names))]
