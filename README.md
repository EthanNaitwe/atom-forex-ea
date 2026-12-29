# atom-forex-ea

MT5 Expert Advisor with strict loss limits. See [IMPLEMENTATION_PLAN.md](IMPLEMENTATION_PLAN.md) for the design and status.

**It only logs signals by default.** It has three strategies, entry filters and strict risk limits, but no strategy has been backtested, so none is known to be profitable. It compiles in MetaEditor but has not been run in a real MT5 terminal.

Attach it to **one** chart. It handles EURUSD, GBPUSD and USDJPY itself. If your broker adds a suffix, such as `EURUSD.m`, change the symbol inputs.

## Install

Link the repo into the MT5 data folder (in MT5: File > Open Data Folder), using PowerShell:

```
$data = "<data folder>"
$repo = "H:\Projects\WithAtom\atom-forex-ea"
New-Item -ItemType Junction -Path "$data\MQL5\Experts\atom-forex-ea" -Target $repo
New-Item -ItemType Junction -Path "$data\MQL5\Scripts\atom-forex-ea" -Target $repo
```

Then compile these in MetaEditor (F7): `Experts/ForexEA.mq5`, `Scripts/Tests/TestRiskMath.mq5`, `Scripts/Tests/TestStrategy.mq5` and `Scripts/Tools/ExportNews.mq5`.

## Tests

In MT5: run `Scripts/Tests/TestRiskMath` and `TestStrategy` on any chart and read the Experts tab.

On the PC, with any C++17 compiler (example uses `pip install ziglang`):

```
python -m ziglang c++ -std=c++17 -Wno-keyword-macro tools/host_tests/risk_math.cpp -o risk_math.exe
python -m ziglang c++ -std=c++17 -Wno-keyword-macro tools/host_tests/risk_manager.cpp -o risk_manager.exe
python -m ziglang c++ -std=c++17 -Wno-keyword-macro tools/host_tests/execution.cpp -o execution.exe
python -m ziglang c++ -std=c++17 -Wno-keyword-macro tools/host_tests/strategy.cpp -o strategy.exe
python -m ziglang c++ -std=c++17 -Wno-keyword-macro tools/host_tests/runner.cpp -o runner.exe
```

The PC tests check logic against a fake account. They do not replace compiling in MetaEditor or testing on demo.

## Signals and trading

Every signal, skipped entry and exit is written to `MQL5/Files/ForexEA_journal_<account>.csv` with its reason and indicator values. To let the EA trade, set `InpSignalsOnly` to `false`. Do this on demo or in the Strategy Tester only, until the gates in the plan have passed.

## News

Live, the EA refreshes MT5's economic calendar itself. The Strategy Tester cannot read the calendar, so run `Scripts/Tools/ExportNews` once before backtesting. It lists the server hours at which US payrolls appear. They should nearly all share one hour; two common hours mean the history is an hour out for part of each year, and the news filter cannot be trusted in backtests.

If news data is missing, entries are blocked.

## Test trades (demo accounts only)

In MT5 press F3 and add a global variable named `ForexEA_TEST_<magic number>`. The EA deletes it and opens one trade on its chart symbol. The value is the stop distance in points: `200` buys and `-200` sells with a 20-pip stop on a 5-digit symbol. Entries wait 30 seconds after the EA starts.

## Stopping and restarting

- **Emergency stop:** in MT5 press F3 and add a global variable named `ForexEA_STOP_<magic number>` with any value.
- **Restart after a halt:** delete that variable if it exists, then set the `InpHaltResetCode` input to a number not used before. Drawdown is then measured from the current equity.
