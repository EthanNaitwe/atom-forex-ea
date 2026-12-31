//+------------------------------------------------------------------+
//| StrategyTests.mqh - entry, exit and time rules                   |
//| Run in MT5 by Scripts/Tests/TestStrategy.mq5 and on the PC       |
//+------------------------------------------------------------------+
#ifndef FOREXEA_STRATEGYTESTS_MQH
#define FOREXEA_STRATEGYTESTS_MQH

#include "RiskMathTests.mqh"
#include "../StrategyRules.mqh"
#include "../Filters.mqh"

void DefaultParams(SStrategyParams &p)
  {
   p.breakoutStopAtr = 2.0;
   p.pullbackStopAtr = 1.5;
   p.pullbackRsi = 40.0;
   p.pullbackTargetR = 2.0;
   p.reversionStopAtr = 1.5;
   p.reversionMaxAdx = 20.0;
   p.reversionMaxBars = 24;
   p.dailyStopAtr = 3.0;
  }

void TestBreakout()
  {
   SStrategyParams p;
   SBarData d;
   DefaultParams(p);
   ZeroMemory(d);
   d.channelHigh = 1.2;
   d.channelLow = 1.1;
   d.atr1 = 0.005;
   d.close1 = 1.2;
   Check(EntrySignal(STRATEGY_BREAKOUT, d, p) == 0, "touching the channel is not a breakout");
   d.close1 = 1.2001;
   Check(EntrySignal(STRATEGY_BREAKOUT, d, p) == 1, "breakout up");
   d.close1 = 1.0999;
   Check(EntrySignal(STRATEGY_BREAKOUT, d, p) == -1, "breakout down");
   d.close1 = 1.25;
   Check(Near(StopDistance(STRATEGY_BREAKOUT, d, p), 0.01), "breakout stop is 2 ATR");
   Check(TargetDistance(STRATEGY_BREAKOUT, 0.01, p) == 0.0, "breakout has no fixed target");
   Check(Near(TrailingStop(STRATEGY_BREAKOUT, true, d, p), 1.24), "buy trail sits below the close");
   Check(Near(TrailingStop(STRATEGY_BREAKOUT, false, d, p), 1.26), "sell trail sits above the close");
   Check(!ExitSignal(STRATEGY_BREAKOUT, true, 999, d, p), "breakout exits only by its stop");
   Check(EntrySignal(STRATEGY_DAILY, d, p) == 1, "daily trend buys a breakout");
   Check(Near(StopDistance(STRATEGY_DAILY, d, p), 0.015), "daily stop is 3 ATR");
   Check(Near(TrailingStop(STRATEGY_DAILY, true, d, p), 1.235), "daily trail uses its own distance");
   Check(TargetDistance(STRATEGY_DAILY, 0.015, p) == 0.0 && !ExitSignal(STRATEGY_DAILY, true, 999, d, p), "daily exits only by its stop");
   Check(BarGapOk(1767571200, 1767571200 + 2 * 86400, 86400), "a midweek holiday is a normal gap on daily bars");
   Check(!BarGapOk(1767571200, 1767571200 + 6 * 86400, 86400), "a missing week of daily bars is not");
  }

void TestPullback()
  {
   SStrategyParams p;
   SBarData d;
   DefaultParams(p);
   ZeroMemory(d);
   d.atr1 = 0.002;
   d.trendClose = 1.2;
   d.trendEma = 1.1;
   d.rsi2 = 39.0;
   d.rsi1 = 40.0;
   Check(EntrySignal(STRATEGY_PULLBACK, d, p) == 1, "RSI recovers in an uptrend");
   d.rsi1 = 39.5;
   Check(EntrySignal(STRATEGY_PULLBACK, d, p) == 0, "RSI has not recovered yet");
   d.rsi2 = 45.0;
   d.rsi1 = 50.0;
   Check(EntrySignal(STRATEGY_PULLBACK, d, p) == 0, "there was no pullback");
   d.rsi2 = 61.0;
   d.rsi1 = 60.0;
   Check(EntrySignal(STRATEGY_PULLBACK, d, p) == 0, "no selling in an uptrend");
   d.trendClose = 1.0;
   Check(EntrySignal(STRATEGY_PULLBACK, d, p) == -1, "RSI falls back in a downtrend");
   Check(Near(TargetDistance(STRATEGY_PULLBACK, StopDistance(STRATEGY_PULLBACK, d, p), p), 0.006), "target is twice the stop");
   Check(ExitSignal(STRATEGY_PULLBACK, true, 1, d, p), "a buy exits when the trend turns down");
   Check(!ExitSignal(STRATEGY_PULLBACK, false, 1, d, p), "a sell stays while the trend is down");
   Check(TrailingStop(STRATEGY_PULLBACK, true, d, p) == 0.0, "pullback does not trail");
  }

void TestReversion()
  {
   SStrategyParams p;
   SBarData d;
   DefaultParams(p);
   ZeroMemory(d);
   d.atr1 = 0.002;
   d.adx1 = 15.0;
   d.lower1 = 1.10;
   d.lower2 = 1.10;
   d.middle1 = 1.11;
   d.upper1 = 1.12;
   d.upper2 = 1.12;
   d.close2 = 1.099;
   d.close1 = 1.101;
   Check(EntrySignal(STRATEGY_REVERSION, d, p) == 1, "back inside from below");
   d.adx1 = 20.0;
   Check(EntrySignal(STRATEGY_REVERSION, d, p) == 0, "not while trending");
   d.adx1 = 15.0;
   d.close1 = 1.0995;
   Check(EntrySignal(STRATEGY_REVERSION, d, p) == 0, "still outside the band");
   d.close1 = 1.115;
   Check(EntrySignal(STRATEGY_REVERSION, d, p) == 0, "already past the middle");
   d.close2 = 1.121;
   d.close1 = 1.119;
   Check(EntrySignal(STRATEGY_REVERSION, d, p) == -1, "back inside from above");
   Check(!ExitSignal(STRATEGY_REVERSION, false, 5, d, p), "a sell is held above the middle");
   Check(ExitSignal(STRATEGY_REVERSION, false, 24, d, p), "time limit");
   d.close1 = 1.11;
   Check(ExitSignal(STRATEGY_REVERSION, false, 5, d, p) && ExitSignal(STRATEGY_REVERSION, true, 5, d, p), "exit at the middle band");
  }

void TestTimeRules()
  {
   Check(WeekDay(T_MON) == 1, "2026-01-05 is a Monday");
   Check(InRollover(T_MON, 0, 30) && InRollover(T_MON - 29 * 60, 0, 30) && InRollover(T_MON + 29 * 60, 0, 30), "blocked around midnight");
   Check(!InRollover(T_MON - 30 * 60, 0, 30) && !InRollover(T_MON + 30 * 60, 0, 30), "open at the edges");
   Check(InRollover(T_MON + 23 * 3600, 23, 5) && !InRollover(T_MON, 23, 5), "other rollover hours");
   long friday = T_MON + 4 * T_DAY;
   Check(!WeekendBlocked(friday + 20 * 3600 - 1, 20) && WeekendBlocked(friday + 20 * 3600, 20), "Friday cut-off");
   Check(WeekendBlocked(friday + T_DAY, 20) && WeekendBlocked(friday + 2 * T_DAY, 20), "Saturday and Sunday");
   Check(!WeekendBlocked(T_MON, 20), "Monday is open");
   Check(BarGapOk(T_MON, T_MON + 3600, 3600), "consecutive bars");
   Check(!BarGapOk(T_MON, T_MON + 7200, 3600), "a missing bar");
   Check(BarGapOk(friday + 23 * 3600, T_MON + 7 * T_DAY, 3600), "a weekend gap");
   Check(!BarGapOk(friday - T_DAY, friday + 3 * T_DAY, 3600), "a missing Friday");
  }

bool RunStrategyTests()
  {
   int checksBefore = g_checks;
   int failuresBefore = g_failures;
   TestBreakout();
   TestPullback();
   TestReversion();
   TestTimeRules();
   Print("Strategy: " + IntegerToString(g_checks - checksBefore) + " checks, " +
         IntegerToString(g_failures - failuresBefore) + " failed");
   return(g_failures == failuresBefore);
  }

#endif
