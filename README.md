# atom-forex-ea

MT5 Expert Advisor with strict loss limits. See [IMPLEMENTATION_PLAN.md](IMPLEMENTATION_PLAN.md) for the design and status.

**It has no strategy yet.** It enforces the risk limits and closes its own positions when one is hit. The only way to open a trade is the demo-only test command below. It has not been tested against a real MT5 terminal.

## Install

Link the repo into the MT5 data folder (in MT5: File > Open Data Folder), using PowerShell:

```
$data = "<data folder>"
$repo = "H:\Projects\WithAtom\atom-forex-ea"
New-Item -ItemType Junction -Path "$data\MQL5\Experts\atom-forex-ea" -Target $repo
New-Item -ItemType Junction -Path "$data\MQL5\Scripts\atom-forex-ea" -Target $repo
```

Then compile `Experts/ForexEA.mq5` and `Scripts/Tests/TestRiskMath.mq5` in MetaEditor (F7).

## Tests

In MT5: run `Scripts/Tests/TestRiskMath` on any chart and read the Experts tab.

On the PC, with any C++17 compiler (example uses `pip install ziglang`):

```
python -m ziglang c++ -std=c++17 -Wno-keyword-macro tools/host_tests/risk_math.cpp -o risk_math.exe
python -m ziglang c++ -std=c++17 -Wno-keyword-macro tools/host_tests/risk_manager.cpp -o risk_manager.exe
python -m ziglang c++ -std=c++17 -Wno-keyword-macro tools/host_tests/execution.cpp -o execution.exe
```

The PC tests check logic against a fake account. They do not replace compiling in MetaEditor or testing on demo.

## Test trades (demo accounts only)

In MT5 press F3 and add a global variable named `ForexEA_TEST_<magic number>`. The EA deletes it and opens one trade on its chart symbol. The value is the stop distance in points: `200` buys and `-200` sells with a 20-pip stop on a 5-digit symbol. Entries wait 30 seconds after the EA starts.

## Stopping and restarting

- **Emergency stop:** in MT5 press F3 and add a global variable named `ForexEA_STOP_<magic number>` with any value.
- **Restart after a halt:** delete that variable if it exists, then set the `InpHaltResetCode` input to a number not used before. Drawdown is then measured from the current equity.
