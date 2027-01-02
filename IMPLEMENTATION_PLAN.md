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
  Experts/RiskAssistant.mq5      panel for trades placed by hand
  Include/ForexEA/
    Config.mqh                   inputs and validation
    StrategyRules.mqh            entry and exit rules for A, B and C
    StrategyRunner.mqh           bars to signals to orders
    MarketData.mqh               closed bars and MT5 indicators
    Filters.mqh                  spread, session, weekend, stale quotes
    News.mqh, NewsExport.mqh     news filter and calendar export
    Assistant.mqh                watches and places manual trades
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
- [x] Run `TestStrategy` inside MT5 (36 checks, 0 failed)
- [x] Export news history and check its clock against prices (payrolls match on 89 of 108 days)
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
- [x] Trade-by-trade report from the Strategy Tester (`TestReport.mqh`)
- [x] Command-line runner, cost model, walk-forward, Monte Carlo (`tools/backtest`)
- [x] Export news history, run the unit tests in MT5, smoke test on 2022
- [x] Grid runs for A, B and C on 2015-2023
- [ ] Final settings with real limits, on real ticks where available, and each parameter moved 20%
- [ ] Holdout, once
- [x] Record every run, including failures (`results/runs.csv`)
- [ ] Choose one strategy or a combination

Status (2026-12-30): **none of the three strategies passed. The gate is not met**, so the plan returns to strategy design or stops. The holdout is unopened.

Walk-forward, 2018-2023, after costs:

| | A. Breakout | B. Pullback | C. Reversion | Needed |
|---|---|---|---|---|
| Trades | 1,008 | 1,002 | 1,380 | 200 |
| Profit factor | 0.97 | 0.86 | 0.83 | 1.2 |
| Max drawdown | 28% | 47% | 40% | 7% |
| Settings above 1.0, all of 2015-2023 | 5 of 20 | 0 of 48 | 0 of 36 | |

B is flattered: 32 of its 48 settings lost 50% and stopped trading early, which counts later years as no loss.

Faults found by running in MT5, all fixed: indicators in the tester update only when read, so the EA never traded; calendar times ignore past clock changes, so summer news was an hour out (MetaQuotes-Demo follows European changes); parallel agents could not share the news file.

Decisions, fixed before any result was seen (`tools/backtest/protocol.py`):

- Each strategy is tested alone: 20 settings for A, 48 for B, 36 for C.
- Each setting runs once over 2015-2023. Walk-forward then picks settings from the recorded trades: 3 years to choose, the next year to test, 2018 to 2023.
- The chosen setting has the best median profit factor across itself and its neighbours, with at least 60 trades in the 3 years.
- Costs: the tester's spread and swap, $7 per lot commission, and 0.4 pips slippage per round trip. The stress test multiplies spread and slippage by 1.5.
- Grid runs use 1-minute prices, with the 5% throttle and 8% halt moved out of reach. Final runs use the real limits.
- The holdout can be opened once; the runner refuses a second time.

Known limits: the tester applies today's swap rates to all past years. Added costs are taken off after the run, so the EA's own loss limits do not see them during it. A trade held over New Year counts in its entry year, but its daily equity counts in the year it happens.

**Gate:** all section 7 criteria are met. If none pass, return to strategy design or stop.

### Phase 3b: Daily trend strategy (D)
A new idea, not a retuned A, B or C. Design fixed on 2026-12-30, before any result:

- Enter when a daily candle closes beyond the high or low of the last N days (20 to 100). The stop trails K daily ATRs (2 to 5) behind each close and is never loosened. No target. 20 settings.
- EURUSD, GBPUSD, USDJPY, AUDUSD, NZDUSD, USDCAD, USDCHF and gold.
- Daily candles open at rollover, when entries are blocked, so its signals last 4 hours instead of 10 minutes.
- 0.25% risk per trade, so more trends fit within the same 1.5% open and 1% net USD limits.
- 2010 to 2023, walk-forward from 2013: a slow strategy needs more years for 200 trades. 2024-2026 stays locked.
- News filter off: the calendar starts in 2015, and entries are overnight.
- Tested on $100,000 so that lot rounding does not hide the result. The account size it needs is worked out separately.
- Pass marks in section 7 are unchanged. If it fails, it is not retuned.

- [x] Strategy, tests and setup
- [x] Grid run and walk-forward

**Result (2026-12-31): did not pass.** Walk-forward 2013-2023, after costs: 430 trades, profit factor 0.92 (needs 1.2), max drawdown 12.1% (limit 7%), Monte Carlo 95th percentile 18.5% (limit 10%). None of the 20 settings made money over 2010-2023.

- Overnight swap is the largest cost. The tester applies today's rates to every year, which may be too harsh, but with no swap at all the best setting reaches only 1.11 and the median 1.00.
- EURUSD, USDJPY and gold were above 1.0 across all settings; the other five were not. Choosing those three now would be picking winners after the fact.
- At 0.25% risk, one minimum lot needs about $8,000 to $14,000 on the currency pairs and $33,000 on gold.
- AUDUSD and NZDUSD hardly traded in 2010-2012, because spreads were above the limit.
- The holdout is still unopened.

### Phase 3c: 9 AM CR model (E and F)
From a TikTok video the user chose ([video](https://vm.tiktok.com/YSJmw28XsF)), which trades Nasdaq futures. Rules fixed on 2027-01-01, before any result. All times are New York time.

| Step | Video | Rule tested (buys; sells are the mirror image) |
|---|---|---|
| Range | High and low of the 8am hourly candle | Same |
| Key level | Hourly fair value gap or swing low beyond it | Nearest one at or below the 8am low, from the last 120 hourly candles. A swing has 2 higher lows each side and is unbroken; a gap is not fully filled |
| Distance | Not stated | Level within 0.25, 0.5, 0.75 or 1.0 of the 8am range |
| Sweep | Price hits the 8am low and the key level | From 9:00, price trades below the 8am low and reaches the level |
| Inverted gap | Wait for one on the 1-minute chart | A 1-minute candle closes above a bearish gap formed in the last 30 minutes (from 8:30) |
| Order block | Wait for one | That close, or a later one before a new low, is also above the open of the last down candle at the low |
| Entry | Market | Open of the next 1-minute candle |
| Stop | The last low | One point beyond the low since 9:00 |
| Target | 8am high | Same |
| Minimum reward | Not stated (6.5 in the example) | 1, 2 or 3 times the risk |
| Window | Not stated | Entry by 10:00, 11:00 or 12:00 |

Also fixed, because the video is silent:

- No trade if the target was already hit since 9:00. One trade per market per day. Anything open at 16:00 is closed.
- Skip a trade if its costs exceed 25% of the risk.
- The bot's own risk rules, not the video's "full port": 0.5% per trade, 1.5% open, 1% net USD, and no entries within 30 minutes of high-impact news.
- E is the Nasdaq 100 and S&P 500, as the model is meant to be used. F is the same rules on EURUSD, GBPUSD, USDJPY and gold. 36 settings each. That is two chances to pass, so a narrow pass by one deserves suspicion.
- Costs: recorded spread, but never below 6, 8, 7 and 15 points for the F markets, 1.0 index point for Nasdaq and 0.4 for S&P (recorded forex spreads are mostly zero in 2021-2023). Forex and gold pay commission and slippage as before. Indices pay no commission, and slippage of 1.0 and 0.5 index points per round trip.
- If one candle touches both stop and target, it counts as a loss.
- Same walk-forward and pass marks as before. 2024-2026 stays locked and is not exported. If it fails, it is not retuned.

MetaQuotes-Demo has both indices but does not allow trading them, so the Strategy Tester cannot run E. The rules are simulated on 1-minute prices exported from MT5 (`tools/backtest/cr_model.py`). They go into the EA only if they pass.

- [x] Rules fixed
- [x] Price export, simulator and tests
- [x] Walk-forward, F
- [x] Walk-forward, E

Data decision for E, made before its result: real 1-minute data for US500 on this server starts in mid-2017 (earlier years hold only daily bars), so E uses 2018-2023 and its walk-forward tests only 2021-2023. Nasdaq uses USTECH100M (from June 2020), which goes back further than USTEC (July 2022). Until mid-2022 both indices ran on a different clock from the forex pairs, an hour out for part of each year; the simulator corrects this.

**Result for F (2027-01-01): did not pass.** Walk-forward 2018-2023, after costs: 1,428 trades, profit factor 0.67 (needs 1.2), max drawdown 87% (limit 7%). None of the 36 settings made money over 2015-2023; the best had a profit factor of 0.76.

- With every cost removed, the average trade makes about zero (between -0.03 and +0.07 times the risk, all within chance). The entry does not predict direction on these markets.
- The stops are tight, typically 9 to 12 pips on the currency pairs, so spread, commission and slippage take 17-19% of the risk on each trade.

**Result for E (2027-01-01): did not pass.** Walk-forward 2021-2023, after costs: 263 trades, profit factor 0.77 (needs 1.2), max drawdown 32% (limit 7%), Monte Carlo 95th percentile 44% (limit 10%). None of the 36 settings made money over 2018-2023; the best had a profit factor of 0.97.

- With every cost removed, the average trade again makes about zero: +0.02 times the risk on Nasdaq and 0.00 on the S&P 500, both within chance.
- Nasdaq has only 3.5 years of data here, so this is weaker evidence than F. It is not a close miss, though.
- Limits of the test: prices are 1-minute candles, not ticks; lot rounding is ignored; and the video leaves the key level, window and order block to judgement, so these rules are one fair reading of it.

The model is not added to the EA. The holdout is still unopened.

### Phase 3d: 4-hour CRT, "model one" (G and H)
From a second video the user chose ([Easiest CRT Entry Model](https://www.youtube.com/watch?v=lusK1UdAVeI)). A new idea with its own rules, not a retuned 9 AM model. Drafted on 2027-01-02, before any result. Approved by the user the same day, then tested unchanged.

Differences from phase 3c: a 4-hour range instead of 1-hour, 15-minute entries instead of 1-minute, no key level, gap or order block, and a first target at the middle of the range.

| Step | Video | Rule to test (sells; buys are the mirror image) |
|---|---|---|
| Range | High and low of one 4-hour candle: 7am for currencies, 8am for Nasdaq and US30 | The 1:00-5:00 New York candle for currencies, 2:00-6:00 for indices (see below) |
| Break | A 15-minute candle trades above the high. This is candle 1 | Same, during the next 4 hours |
| Entry signal | The next candle trades above candle 1's high and closes back below it. If not, the count moves on; only candles 1 to 3 may be swept | Same. Candle 4 is the last that can trigger |
| Entry | When that candle closes, never earlier | Open of the next 1-minute candle |
| Stop | Above the signal candle's wick; if that is "too small", above a recent high | One point above the wick, but at least 0.1, 0.2 or 0.3 of the range from entry |
| Targets | Half the range first, then the opposite side | Three versions: all at half; half at each; all at the opposite side |

9 settings per group.

**Time zone.** The video does not name one. The charts show the US stock open at 15:30, which is South African time in August. 7am there is then the 1:00 New York candle, which is also how charts divide the forex day. It is fixed in New York time so it stays the same candle all year.

Our choices, because the video is silent:

- One trade per market per day, the first valid signal. No trade if the middle of the range was already reached after the break.
- Anything open at 16:00 New York is closed. When half is closed at the first target, the stop on the rest stays where it is.
- US30 costs: spread never below 1.5 index points, slippage of 2.0 per round trip, no commission.
- Risk, news filter, other costs, the 25% cost limit, the worst-case rule for one candle hitting both stop and target, and the pass marks are as in phase 3c.

Groups:

- G: Nasdaq and US30, which the video names. Needs US30 prices exported, and its clock checked as for the other indices.
- H: EURUSD, GBPUSD and USDJPY. Prices are already exported.

Extra check on the video's main claim, that these particular candles work better: run the same rules on the other 4-hour candles of the day. The named candle should clearly beat them. This is a check only. Another candle doing well is not a pass.

These are the sixth and seventh chances to pass, so luck is a growing risk. A pass on the development data counts for nothing until the 2024-2026 holdout confirms it. If it fails, it is not retuned.

- [x] Rules drafted
- [x] User approved the rules (2027-01-02)
- [x] Export US30 and check its clock (same clock changes as US500)
- [x] Simulator and tests, including the video's EURUSD example pattern
- [x] Walk-forward, and the other-candles check
- Not done, because it failed: EA version, Strategy Tester run, holdout

**Result (2027-01-02): neither group passed.** Walk-forward, after costs:

| | G: Nasdaq, US30 | H: EURUSD, GBPUSD, USDJPY | Needed |
|---|---|---|---|
| Test years | 2021-2023 | 2018-2023 | |
| Trades | 572 | 1,052 | 200 |
| Profit factor | 0.77 | 0.84 | 1.2 |
| Max drawdown | 43% | 60% | 7% |
| Settings above 1.0, all years | 0 of 9 | 0 of 9 | |

- With every cost removed, the average trade makes about zero: 0.00 times the risk for G and -0.03 for H.
- The named candle is not special. Its median profit factor over all years was 0.80 for G, against 0.77 to 0.91 for the other four candles, and 0.77 for H, against 0.69 to 0.93 for the other five. The better ones are not followed up: picking them now would be choosing winners after the fact.
- The holdout is still unopened.

### Risk assistant
Built on 2026-12-31, after all four strategies failed. It reuses the risk and order code for trades the user decides on.

- [x] Position sizing and placing from a stop line
- [x] Watches the whole account: missing stops, oversized trades, loss limits
- [x] PC tests (55 checks) and a driver on real Strategy Tester trades (14 checks)
- [ ] Try it on the demo account: warnings first, then protection

Decisions:

- Warnings only by default, because protection closes trades the user opened by hand.
- A separate program from the EA, with its own magic number and saved state.
- One trade per symbol and the USD limit still apply to trades it places.
- Oversized manual trades are reported, not closed. The daily limit is the backstop.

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
