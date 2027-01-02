# atom-forex-ea

MT5 Expert Advisor with strict loss limits. See [IMPLEMENTATION_PLAN.md](IMPLEMENTATION_PLAN.md) for the design and status.

**It only logs signals by default.** It has four strategies, entry filters and strict risk limits, but **all four lost money after costs in walk-forward backtests** (see phases 3 and 3b in the plan). Do not trade them with real money.

Attach it to **one** chart. It handles EURUSD, GBPUSD and USDJPY itself. If your broker adds a suffix, such as `EURUSD.m`, change the symbol inputs.

## Install

Link the repo into the MT5 data folder (in MT5: File > Open Data Folder), using PowerShell:

```
$data = "<data folder>"
$repo = "H:\Projects\WithAtom\atom-forex-ea"
New-Item -ItemType Junction -Path "$data\MQL5\Experts\atom-forex-ea" -Target $repo
New-Item -ItemType Junction -Path "$data\MQL5\Scripts\atom-forex-ea" -Target $repo
```

Then compile these in MetaEditor (F7): `Experts/ForexEA.mq5`, `Experts/RiskAssistant.mq5`, `Experts/Tests/TestAssistant.mq5`, `Scripts/Tests/TestRiskMath.mq5`, `Scripts/Tests/TestStrategy.mq5` and `Scripts/Tools/ExportNews.mq5`.

## Tests

In MT5: run `Scripts/Tests/TestRiskMath` and `TestStrategy` on any chart and read the Experts tab.

On the PC, with any C++17 compiler (example uses `pip install ziglang`):

```
python -m ziglang c++ -std=c++17 -Wno-keyword-macro tools/host_tests/risk_math.cpp -o risk_math.exe
python -m ziglang c++ -std=c++17 -Wno-keyword-macro tools/host_tests/risk_manager.cpp -o risk_manager.exe
python -m ziglang c++ -std=c++17 -Wno-keyword-macro tools/host_tests/execution.cpp -o execution.exe
python -m ziglang c++ -std=c++17 -Wno-keyword-macro tools/host_tests/strategy.cpp -o strategy.exe
python -m ziglang c++ -std=c++17 -Wno-keyword-macro tools/host_tests/runner.cpp -o runner.exe
python -m ziglang c++ -std=c++17 -Wno-keyword-macro tools/host_tests/report.cpp -o report.exe
python -m ziglang c++ -std=c++17 -Wno-keyword-macro tools/host_tests/assistant.cpp -o assistant.exe
python tools/backtest/test_backtest.py
python tools/backtest/test_cr_model.py
python tools/backtest/test_crt_model.py
```

The PC tests check logic against a fake account. They do not replace compiling in MetaEditor or testing on demo.

## Signals and trading

Every signal, skipped entry and exit is written to `MQL5/Files/ForexEA_journal_<account>.csv` with its reason and indicator values. To let the EA trade, set `InpSignalsOnly` to `false`. Do this on demo or in the Strategy Tester only, until the gates in the plan have passed.

## News

Live, the EA refreshes MT5's economic calendar itself. The Strategy Tester cannot read the calendar, so run `Scripts/Tools/ExportNews` once before backtesting. MT5 gives past calendar dates with today's clock offset, so the script corrects for clock changes. It then checks that US payrolls line up with price jumps and writes no file if they do not. If that happens, change its `InpClock` input: many brokers follow US clock changes, MetaQuotes-Demo follows European ones.

If news data is missing, entries are blocked.

## Risk assistant

`Experts/RiskAssistant` is a separate program for trades **you** decide on. It cannot make a losing trade profitable; it limits what one can cost. Attach it to one chart, the one you trade from, and do not run `ForexEA` on the same account.

1. Turn on **Algo Trading** in MT5.
2. Click **Stop line** and drag the red line to your stop. Below the price means buy, above means sell.
3. The panel shows the size that risks at most 0.5% of the account, or why the trade is not allowed.
4. Click the green or red button, then click it again within 5 seconds.

It watches every trade on the account, including those opened by hand or from the phone:

| | Warnings only (default) | Protecting (`InpEnforce = true`) |
|---|---|---|
| Trade without a stop | Warns | Warns, then closes it after `InpGraceSeconds` (120) |
| Daily 2%, weekly 4% or total 8% loss | Warns | **Closes every trade**, and any opened before the limit lifts |
| Trade risking too much | Warns | Warns |

- Losses can end past a limit, because prices move before the trades close.
- It works only while MT5 is running, online and has Algo Trading on. Set a stop on every trade, so the broker holds it if MT5 stops.
- Pending orders placed by hand are not removed at a limit. If one fills, the trade is closed.
- The 8% halt stays until you set `InpHaltResetCode` to a new number. The emergency stop below also works, using the assistant's own magic number.
- For phone warnings, set your MetaQuotes ID in Tools > Options > Notifications, then set `InpPush` to `true`.

## Backtesting

Needs Python 3 and MT5 logged in to a hedging account. **Close MT5 first**: the runner starts it, runs the test and lets it shut down. Tests place no orders on the account.

```
python tools/backtest/run_mt5.py news        # once: export news history
python tools/backtest/run_mt5.py unit        # unit tests inside MT5
python tools/backtest/run_mt5.py assistant   # risk assistant, on real tester trades
python tools/backtest/run_mt5.py smoke       # one short run
python tools/backtest/run_mt5.py grid A      # then B and C
python tools/backtest/analyse.py walkforward <label printed by the run>

# 9 AM CR model: simulated on the PC (needs numpy), not part of the EA. It failed too
python tools/backtest/run_mt5.py bars --market 0    # repeat for 1, 2, 3, 5 and 6
python tools/backtest/cr_model.py E                 # indices; F is forex and gold

# 4-hour CRT model: the same, and it failed too. Also needs market 7
python tools/backtest/crt_model.py G                # indices; H is forex
```

`final` and `holdout` runs, and all options, are described at the top of `run_mt5.py`. Every run is logged in `results/runs.csv`. The holdout (2024-2026) can be opened once only, so do not use those years in the Strategy Tester by hand.

## Test trades (demo accounts only)

In MT5 press F3 and add a global variable named `ForexEA_TEST_<magic number>`. The EA deletes it and opens one trade on its chart symbol. The value is the stop distance in points: `200` buys and `-200` sells with a 20-pip stop on a 5-digit symbol. Entries wait 30 seconds after the EA starts.

## Stopping and restarting

- **Emergency stop:** in MT5 press F3 and add a global variable named `ForexEA_STOP_<magic number>` with any value.
- **Restart after a halt:** delete that variable if it exists, then set the `InpHaltResetCode` input to a number not used before. Drawdown is then measured from the current equity.
