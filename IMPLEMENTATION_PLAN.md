# Forex EA: Implementation Plan

Status: **phase 1 and 2 code compiles in MT5 but has not been run there; no gate passed yet** · Created 2026-12-29 · Tick items and record decisions here as work proceeds.

## 1. Goal

A fully automatic MT5 Expert Advisor for one personal account. It should earn the best return available **inside a 10% total drawdown limit**, and stop trading when a risk limit is hit.

"No strategy passes" is an acceptable outcome. If nothing clears the gates below, the EA does not go live.

## 2. Decisions

| Topic | Decision |
|---|---|
| Platform | MT5, MQL5 |
| Account | Personal, single user; no licensing or multi-user work |
| Markets | EURUSD, GBPUSD, USDJPY |
| Timeframes | H1 and H4 |
| Risk per trade | 0.5% of equity |
| Daily loss limit | 2% |
| Weekly loss limit | 4% (proposed) |
| Total drawdown limit | 10% from peak equity |
| Automation | Fully automatic on a Windows VPS, after demo |
| Never used | Martingale, grid, averaging down, trades without a stop-loss |

### Still open

| Item | Needed by | Working assumption |
|---|---|---|
| Broker | Phase 1 | Any regulated MT5 broker with low spreads and real-tick history |
| Account size | Phase 5 | At least $2,000 (see below) |
| Account currency | Phase 1 | USD |
| Leverage | Phase 1 | 1:30; the design must not depend on more |

**Why account size matters.** On EURUSD, the usual minimum of 0.01 lots is worth about $0.10 per pip. A 100-pip stop therefore risks about $10, which is 0.5% of $2,000. On a smaller account the EA would have to skip many trades. It must never round the lot size up to force a trade. A broker offering smaller lots lowers this threshold.

## 3. Risk rules

These sit outside the strategies, and no strategy can override them.

| Rule | Value | Action |
|---|---|---|
| Risk per trade | 0.5% | Lot size from stop distance, rounded **down**; skip if below the minimum lot |
| Open risk, all trades | 1.5% | Reject new entries |
| Net USD risk | 1.0% | Reject new entries (long EURUSD, long GBPUSD and short USDJPY are all short-USD bets) |
| Positions per symbol | 1 | Reject new entries |
| Daily budget | 2% | Reject an entry if today's loss + open risk + new risk would exceed 2% |
| Daily loss, including floating | 2% | Close all; resume next trading day |
| Weekly loss, including floating | 4% | Close all; resume next week |
| Drawdown warning | 5% | Halve risk per trade until a new equity peak |
| Total drawdown | 8% | Close all and halt; restart only by hand |

The total halt fires at 8%, not 10%, to leave room for slippage and gaps. Even so, **10% is a target, not a guarantee**: a severe gap can fill a stop far from its price.

- The trading day and week follow broker server time.
- Peak equity, daily and weekly baselines, and halt status are saved to disk, so a restart cannot clear a halt.
- Deposits and withdrawals adjust the baselines and are not counted as profit or loss.

### Entry filters

- **Spread:** reject when above a per-symbol limit.
- **News:** no entries from 30 minutes before to 30 minutes after high-impact news for either currency.
- **Session:** no entries around daily rollover.
- **Weekend:** no new entries late on Friday. Test closing everything against holding.
- **Data:** no entries on stale quotes or missing bars.

## 4. Candidate strategies

Each has few parameters and an exit defined before entry. Values are starting points for testing.

| | A. Breakout trend | B. Trend pullback | C. Range reversion |
|---|---|---|---|
| Timeframe | H4 | H4 trend, H1 entry | H1 |
| Entry | Close beyond the 20-bar high or low | Price on the trend side of the H4 200 EMA; H1 RSI recovers from a pullback | Close back inside the Bollinger Band while ADX is low |
| Stop | 2 × ATR | 1.5 × ATR | 1.5 × ATR |
| Exit | ATR trailing stop | 2R target or trend flip | Middle band or time limit |
| Main weakness | Many small losses in ranges | Late entries near trend ends | Large trends starting from a range |

Test each one alone first. Combine only those that pass individually, and only if the combination lowers drawdown.

## 5. Architecture

One EA on one chart trades all three symbols, so account-wide limits are enforced in one place.

```
Timer / new bar -> Strategy -> Signal -> Filters -> Risk manager -> Execution -> Broker
                                            |            |             |
                                            +------- Journal / alerts -+
```

```
atom-forex-ea/
  Experts/ForexEA.mq5            wiring and event handlers only
  Include/ForexEA/
    Config.mqh                   inputs and validation
    StrategyRules.mqh            entry and exit rules for A, B and C
    StrategyRunner.mqh           bars to signals to orders
    MarketData.mqh               closed bars and MT5 indicators
    Filters.mqh                  spread, session, weekend, stale quotes
    News.mqh, NewsExport.mqh     news filter and calendar export
    RiskManager.mqh              sizing, exposure, limits, halt
    Execution.mqh                orders, retries, reconciliation
    State.mqh                    saved state
    Journal.mqh                  trade and rejection log
    Alerts.mqh                   phone notifications
    Tests/                       unit test code
  Scripts/Tests/                 runs the unit tests inside MT5
  Scripts/Tools/ExportNews.mq5   news history for backtests
  tools/host_tests/              runs tests on the PC with a fake account
  tools/                         Python: Monte Carlo, reports
  presets/                       .set files per environment
  results/                       backtest reports with settings used
```

Technical points to handle:

- **Signals** use closed bars only, so they cannot repaint.
- **Sizing** uses `OrderCalcProfit` for the loss at the stop, which handles USDJPY and non-USD accounts.
- **Orders** respect the broker's volume step, minimum stop distance and filling mode, and carry the stop in the original request.
- **Unclear results**, such as a timeout, trigger a check of actual positions before any retry, to prevent duplicates.
- **Restart** rebuilds from broker positions identified by magic number. The broker is the source of truth.
- **Account mode**, hedging or netting, is checked at startup. V1 supports hedging only and should run on an account with no manual trading.
- **News in backtests:** MT5's calendar functions do not work in the Strategy Tester, so history must be exported to a file first.

## 6. Phases

A phase starts only when the previous gate has passed.

### Phase 0: Setup
- [ ] Choose a broker and open a **demo** account
- [x] Install MT5 (2026-12-29)
- [ ] Record contract specs, spreads, commission and swap for each symbol
- [x] Initialise the git repo; keep credentials out of it
- [ ] Download tick history and check for gaps

**Gate:** an empty EA compiles and runs on demo, and history covers the test periods in section 7.

### Phase 1: Risk and execution core
- [x] Config validation, state storage and journal
- [x] Position sizing and exposure caps
- [x] Daily, weekly and total limits, plus the emergency stop
- [x] Order execution, retries and restart recovery (pass on the PC against a fake broker)
- [x] Unit tests for sizing, rounding, limits, day rollover and deposits (pass on the PC)
- [x] Compile in MetaEditor (2026-12-29: 0 errors, 0 warnings)
- [ ] Run `TestRiskMath` inside MT5
- [ ] Forced tests on demo: each limit, a restart mid-trade, a dropped connection

Decisions made while building:

- Deposits and withdrawals scale the baselines, keeping loss percentages unchanged. Adding the amount would let a withdrawal cause a false halt.
- A new day or week starts from the last equity seen, so an overnight or weekend gap counts against the new period.
- The daily budget is measured from the day's starting equity, so profit made today adds room. The 1.5% open-risk cap still applies.
- Open risk counts every position on the account. One without a stop blocks all new entries.
- If deal history cannot explain a balance change, entries stop. After 60 seconds the loss limits apply to the unexplained equity anyway.
- Restarting after a halt needs a new `InpHaltResetCode`; drawdown is then measured from current equity.
- Damaged state files stop the EA from starting.
- After an unclear order reply, all entries wait until the broker's records show the result. With no trace after 30 connected seconds, the order counts as not filled.
- No entries for the first 30 connected seconds after a start, so an order sent just before a restart can appear.
- Only requotes and price changes are retried, at most three attempts, each with a fresh risk check.
- Once closing starts it continues until flat, even if a new day lifts the lock.
- The EA closes its own positions only. One found without a stop is closed at once.
- Stops can be tightened, never loosened.

**Gate:** all tests pass. On demo, forced tests of each limit, a mid-trade restart and a dropped connection leave no unprotected, duplicate or orphaned position.

### Phase 2: Filters and strategies
- [x] Spread, session, weekend and stale-data filters
- [x] News filter, with exported history for testing
- [x] Strategies A, B and C
- [x] Log the reason for every entry and rejection
- [x] Compile in MetaEditor (2026-12-29: 0 errors, 0 warnings)
- [ ] Run `TestStrategy` inside MT5
- [ ] Export news history and check the payrolls hours
- [ ] Run in signals-only mode and compare 20 signals per strategy with the chart

Written before the phase 1 gate passed. That gate still comes first.

Decisions made while building:

- Signals-only mode is the default.
- Indicators are MT5's built-in ones, so signals can be checked against a chart. MT5's ATR is a simple average, not Wilder's.
- A: any close beyond the previous 20 bars. The stop trails 2 ATR behind each H4 close.
- B: RSI(14) crosses back above 40 in an uptrend, or below 60 in a downtrend. It exits when H4 closes across the 200 EMA.
- C: the previous bar closes outside the 20-period, 2-deviation band, and the latest closes back inside with ADX(14) below 20. It exits at the middle band or after 24 bars.
- A signal lasts 10 minutes from the bar's opening, so a brief wide spread does not lose it. After that it is dropped, because the price it was based on is gone.
- Signals at midnight server time always expire, because rollover blocks entries until 00:30. This removes one in six H4 bars for A. Phase 3 should test how much that matters.
- Missing or damaged news data blocks entries.
- Each strategy uses its own magic number (base + 1, 2 or 3), so a restarted EA knows which rules manage a position.
- The base magic and the next 9 numbers belong to this EA.

**Gate:** 20 sampled signals per strategy match a manual chart check.

### Phase 3: Backtesting and selection
- [ ] Run the protocol in section 7
- [ ] Record every run, including failures
- [ ] Choose one strategy or a combination

**Gate:** all section 7 criteria are met. If none pass, return to strategy design or stop.

### Phase 4: Demo
- [ ] Deploy to a VPS close to the broker's servers
- [ ] Add phone alerts for trades, errors, halts and a daily heartbeat
- [ ] Set up an outside check that notices if the VPS or terminal goes down
- [ ] Compare demo trades with a backtest of the same dates each week

**Gate:** at least 3 months **and** 50 trades; no unresolved execution faults; drawdown below 8%; average slippage within the backtest's stressed costs.

### Phase 5: Live
- [ ] Confirm the account is large enough for the reduced risk level
- [ ] Trade at 0.25% risk for at least 3 months and 50 trades
- [ ] Move to 0.5% only if results stay within the Monte Carlo range
- [ ] Review monthly; do not change parameters in response to a few losses

**Stop and review if:** the 8% halt fires, drawdown exceeds the Monte Carlo 95th percentile, or live costs exceed the stressed assumption.

At 0.25% risk, the account needed for a 100-pip stop doubles to about $4,000. A smaller account must use smaller lots or start at 0.5%.

### Phase 6: Optional extras
- [ ] Telegram alerts
- [ ] Web dashboard
- [ ] More strategies or pairs, each repeating phases 2 to 4
- [ ] Market-condition detection

## 7. Backtest protocol

| Data | Period | Use |
|---|---|---|
| Development | 2015–2023 | Design and walk-forward testing |
| Holdout | 2024–2026 | Opened **once**, with final settings |

If the holdout fails, tuning against it and retrying makes it useless as evidence. A new version needs fresh data.

1. Use "Every tick based on real ticks" where available. Record any period that used generated ticks.
2. Include spread, commission, swap and slippage.
3. Walk forward: optimise on 3 years, test on the next year, then roll on.
4. Prefer settings whose neighbours also work over the single best result.
5. Repeat with spread and slippage at 1.5 times normal.
6. Run 5,000 Monte Carlo resamples, including blocks of consecutive trades so losing streaks are preserved.

| Pass criterion | Threshold |
|---|---|
| Trades across walk-forward tests | At least 200 |
| Profit factor, walk-forward and holdout | At least 1.2 after costs |
| Max equity drawdown, walk-forward and holdout | At most 7% |
| Monte Carlo 95th percentile drawdown | At most 10% |
| Stressed costs | Still profitable |
| Parameters moved ±20% | Still profitable |
| Dependence on one period | Profitable without its best year |

The thresholds are judgement calls. Set them before testing and do not loosen them afterwards. Turn the 8% halt **off** for one set of runs to see the strategy's true drawdown.

## 8. Main risks

| Risk | Response |
|---|---|
| Overfitting | Few parameters, walk-forward, single-use holdout |
| Price gaps past stops | Low risk per trade, exposure cap, news and weekend rules |
| Market conditions change | Drawdown throttle, halt, monthly review |
| VPS or terminal failure | Broker-side stops, outside monitoring, restart recovery |
| Broker differs from backtest | Demo comparison and stressed costs |
| Bug opens repeated trades | Position caps, reconciliation, emergency stop |

## 9. Next step

Phase 0: pick the broker and open a demo account. Code for phase 1 can be written before that, but it cannot be compiled or tested without MT5.
