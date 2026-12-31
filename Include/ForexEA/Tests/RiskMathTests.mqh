//+------------------------------------------------------------------+
//| RiskMathTests.mqh - run in MT5 by Scripts/Tests/TestRiskMath.mq5 |
//| and on the PC by tools/host_tests                                |
//+------------------------------------------------------------------+
#ifndef FOREXEA_RISKMATHTESTS_MQH
#define FOREXEA_RISKMATHTESTS_MQH

#include "../RiskMath.mqh"

int g_checks = 0;
int g_failures = 0;

void Check(const bool ok, const string what)
  {
   g_checks++;
   if(!ok)
     {
      g_failures++;
      Print("FAILED: " + what);
     }
  }

bool Near(const double a, const double b)
  {
   return(MathAbs(a - b) < 1e-6);
  }

#define T_MON 1767571200   // Monday 2026-01-05 00:00
#define T_DAY 86400

void DefaultLimits(SRiskLimits &l)
  {
   l.riskPerTradePct = 0.5;
   l.maxOpenRiskPct = 1.5;
   l.maxNetUsdRiskPct = 1.0;
   l.dailyLossPct = 2.0;
   l.weeklyLossPct = 4.0;
   l.throttleDdPct = 5.0;
   l.haltDdPct = 8.0;
  }

void NewState(SRiskState &s)
  {
   ZeroMemory(s);
   StateStart(s, T_MON, 10000.0);
  }

void TestLimits()
  {
   SRiskLimits l;
   DefaultLimits(l);
   Check(LimitsValid(l), "default limits are valid");
   l.haltDdPct = 5.0;
   Check(!LimitsValid(l), "halt must be above throttle");
   DefaultLimits(l);
   l.riskPerTradePct = 0.0;
   Check(!LimitsValid(l), "zero risk is invalid");
   DefaultLimits(l);
   l.weeklyLossPct = 1.0;
   Check(!LimitsValid(l), "weekly limit below daily is invalid");
   DefaultLimits(l);
   l.riskPerTradePct = 5.0;
   Check(!LimitsValid(l), "excessive risk per trade is invalid");
  }

void TestSizing()
  {
   Check(Near(LotsForRisk(10.0, 1000.0, 0.01, 100.0, 0.01), 0.01), "exactly the minimum lot");
   Check(LotsForRisk(9.99, 1000.0, 0.01, 100.0, 0.01) == 0.0, "never rounds up to the minimum");
   Check(Near(LotsForRisk(50.0, 507.0, 0.01, 100.0, 0.01), 0.09), "rounds down");
   Check(Near(LotsForRisk(300.0, 1000.0, 0.01, 100.0, 0.01), 0.30), "exact multiple is kept");
   Check(Near(LotsForRisk(1000000.0, 100.0, 0.01, 50.0, 0.01), 50.0), "capped at the maximum");
   Check(LotsForRisk(50.0, 0.0, 0.01, 50.0, 0.01) == 0.0, "zero loss per lot is refused");
   Check(LotsForRisk(-50.0, 100.0, 0.01, 50.0, 0.01) == 0.0, "negative budget is refused");
   Check(LotsForRisk(50.0, 100.0, 0.01, 50.0, 0.0) == 0.0, "zero step is refused");
   // Across many sizes: never over budget, never a whole step under it
   bool over = false, under = false;
   for(int i = 1; i <= 5000; i++)
     {
      double money = i * 0.37;
      double lots = LotsForRisk(money, 733.0, 0.01, 1000.0, 0.01);
      if(lots * 733.0 > money + 0.001)
         over = true;
      if((lots + 0.0101) * 733.0 < money)
         under = true;
     }
   Check(!over, "sizing never exceeds the budget");
   Check(!under, "sizing uses the budget");
  }

void TestDayAndWeek()
  {
   SRiskLimits l;
   SRiskState s;
   DefaultLimits(l);
   Check(WeekKey(T_MON - 1) == WeekKey(T_MON), "Sunday belongs to the new week");
   Check(WeekKey(T_MON - T_DAY - 1) == WeekKey(T_MON) - 1, "Saturday belongs to the old week");

   NewState(s);
   Check(RiskStep(s, l, T_MON + 60, 9801.0, true) == 0, "1.99% loss does not lock");
   Check(RiskStep(s, l, T_MON + 61, 9800.0, true) == EVENT_DAY_LOCK, "2% loss locks the day");
   Check(MustFlatten(s), "a day lock requires flattening");
   RiskStep(s, l, T_MON + 62, 9950.0, true);
   Check(s.dayLocked == 1, "recovery does not unlock the day");
   int ev = RiskStep(s, l, T_MON + T_DAY, 9950.0, true);
   Check(ev == EVENT_NEW_DAY && !MustFlatten(s), "a new day unlocks");
   Check(Near(s.dayStartEquity, 9950.0), "new day baseline");

   RiskStep(s, l, T_MON + T_DAY + 1, 9760.0, true);
   ev = RiskStep(s, l, T_MON + 2 * T_DAY, 9600.0, true);
   Check((ev & EVENT_WEEK_LOCK) != 0, "4% loss locks the week");
   RiskStep(s, l, T_MON + 3 * T_DAY, 9600.0, true);
   Check(s.dayLocked == 0 && MustFlatten(s), "a new day does not clear a week lock");
   ev = RiskStep(s, l, T_MON + 7 * T_DAY, 9600.0, true);
   Check((ev & EVENT_NEW_WEEK) != 0 && !MustFlatten(s), "a new week unlocks");

   NewState(s);
   ev = RiskStep(s, l, T_MON + T_DAY, 9790.0, true);
   Check((ev & EVENT_NEW_DAY) != 0 && (ev & EVENT_DAY_LOCK) != 0, "an overnight gap counts as today's loss");

   NewState(s);
   RiskStep(s, l, T_MON + 1, 9800.0, true);
   RiskStep(s, l, T_MON - 5 * T_DAY, 9800.0, true);
   Check(s.dayLocked == 1, "a clock going backwards does not unlock");
  }

void TestDrawdown()
  {
   SRiskLimits l;
   SRiskState s;
   DefaultLimits(l);
   NewState(s);
   long t = T_MON;
   RiskStep(s, l, t, 11000.0, true);
   Check(Near(s.peakEquity, 11000.0), "peak follows equity up");
   Check(Near(RiskPctNow(s, l), 0.5), "normal risk");
   int ev = RiskStep(s, l, t + 1, 10450.0, true);
   Check((ev & EVENT_THROTTLE_ON) != 0 && Near(RiskPctNow(s, l), 0.25), "5% drawdown halves risk");
   RiskStep(s, l, t + 2, 10900.0, true);
   Check(s.throttled == 1, "partial recovery keeps risk halved");
   ev = RiskStep(s, l, t + 3, 11000.0, true);
   Check((ev & EVENT_THROTTLE_OFF) != 0, "regaining the peak restores risk");
   Check((RiskStep(s, l, t + 4, 10121.0, true) & EVENT_HALT) == 0, "7.99% does not halt");
   Check((RiskStep(s, l, t + 5, 10120.0, true) & EVENT_HALT) != 0, "8% halts");
   RiskStep(s, l, t + 30 * T_DAY, 12000.0, true);
   Check(s.haltReason == HALT_DRAWDOWN && MustFlatten(s), "time and profit do not clear a halt");
   ClearHalt(s, 10120.0);
   Check(s.haltReason == HALT_NONE && Near(s.peakEquity, 10120.0), "manual restart");
  }

void TestCashFlow()
  {
   SRiskLimits l;
   SRiskState s;
   DefaultLimits(l);

   NewState(s);
   RiskStep(s, l, T_MON + 1, 9900.0, true);
   ApplyCashFlow(s, 4900.0, -5000.0);
   Check(Near(LossPct(s.peakEquity, 4900.0), 1.0), "a withdrawal keeps the drawdown percentage");
   Check(RiskStep(s, l, T_MON + 2, 4900.0, true) == 0, "a withdrawal triggers nothing");

   NewState(s);
   RiskStep(s, l, T_MON + 1, 9850.0, true);
   ApplyCashFlow(s, 19850.0, 10000.0);
   Check(Near(LossPct(s.dayStartEquity, 19850.0), 1.5), "a deposit does not hide today's loss");
   Check(RiskStep(s, l, T_MON + 2, 19850.0, true) == 0, "a deposit is not a new peak");

   NewState(s);
   ApplyCashFlow(s, 1000.0, 1000.0);
   Check(Near(s.peakEquity, 1000.0), "funding an empty account restarts the baselines");

   NewState(s);
   RiskStep(s, l, T_MON + 1, 20000.0, false);
   Check(Near(s.peakEquity, 10000.0), "untrusted equity does not raise the peak");
   Check((RiskStep(s, l, T_MON + 2, 9000.0, false) & EVENT_HALT) != 0, "untrusted equity can still halt");
  }

void TestExposure()
  {
   SRiskLimits l;
   SRiskState s;
   SExposure e;
   DefaultLimits(l);
   NewState(s);
   e.riskFromEntry = 0.0;
   e.riskFromNow = 0.0;
   e.netUsdRisk = 0.0;
   Check(CheckExposure(s, l, e, 10000.0, 50.0, -1) == REJECT_NONE, "first trade allowed");

   e.riskFromEntry = 50.0;
   e.riskFromNow = 50.0;
   e.netUsdRisk = -50.0;
   Check(CheckExposure(s, l, e, 10000.0, 50.0, -1) == REJECT_NONE, "second short-USD trade allowed");

   e.riskFromEntry = 100.0;
   e.riskFromNow = 100.0;
   e.netUsdRisk = -100.0;
   Check(CheckExposure(s, l, e, 10000.0, 50.0, -1) == REJECT_USD_RISK, "third short-USD trade rejected");
   Check(CheckExposure(s, l, e, 10000.0, 50.0, 1) == REJECT_NONE, "offsetting trade allowed");

   e.riskFromEntry = 150.0;
   e.riskFromNow = 150.0;
   e.netUsdRisk = 0.0;
   Check(CheckExposure(s, l, e, 10000.0, 50.0, 1) == REJECT_OPEN_RISK, "open risk cap");

   e.riskFromEntry = 50.0;
   e.riskFromNow = 50.0;
   Check(CheckExposure(s, l, e, 9900.0, 49.5, 1) == REJECT_NONE, "daily budget not yet used");
   Check(CheckExposure(s, l, e, 9880.0, 49.4, 1) == REJECT_DAILY_BUDGET, "loss + open risk + new risk over 2%");
   e.riskFromNow = 60.0;
   Check(CheckExposure(s, l, e, 9900.0, 49.5, 1) == REJECT_DAILY_BUDGET, "daily budget exceeded");
  }

void TestChecksum()
  {
   SRiskState s;
   NewState(s);
   s.version = 1;
   s.login = 555;
   s.checksum = StateChecksum(s);
   Check(StateValid(s, 1, 555), "valid state");
   Check(!StateValid(s, 1, 556), "another account's state is refused");
   Check(!StateValid(s, 2, 555), "another version is refused");
   s.haltReason = HALT_DRAWDOWN;
   Check(!StateValid(s, 1, 555), "an edited state is refused");
  }

bool RunRiskMathTests()
  {
   TestLimits();
   TestSizing();
   TestDayAndWeek();
   TestDrawdown();
   TestCashFlow();
   TestExposure();
   TestChecksum();
   Print("RiskMath: " + IntegerToString(g_checks) + " checks, " +
         IntegerToString(g_failures) + " failed");
   return(g_failures == 0);
  }

#endif
