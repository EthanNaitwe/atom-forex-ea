//+------------------------------------------------------------------+
//| Config.mqh - inputs and their validation                         |
//+------------------------------------------------------------------+
#ifndef FOREXEA_CONFIG_MQH
#define FOREXEA_CONFIG_MQH

#include "RiskMath.mqh"
#include "StrategyRules.mqh"
#include "Filters.mqh"

input long   InpMagic             = 20261229; // Magic number (this and the next 9 are used)
input double InpRiskPerTradePct   = 0.5;      // Risk per trade, % of equity
input double InpMaxOpenRiskPct    = 1.5;      // Max open risk, %
input double InpMaxNetUsdRiskPct  = 1.0;      // Max net USD risk, %
input double InpDailyLossPct      = 2.0;      // Daily loss limit, %
input double InpWeeklyLossPct     = 4.0;      // Weekly loss limit, %
input double InpThrottleDdPct     = 5.0;      // Drawdown that halves risk, %
input double InpHaltDdPct         = 8.0;      // Drawdown that halts trading, %
input double InpCommissionPerLot  = 7.0;      // Round-trip commission per lot, account currency
input int    InpMaxSlippagePoints = 20;       // Max slippage on entry, points (20 = 2 pips)
input long   InpHaltResetCode     = 0;        // Change to a new number to restart after a halt

input bool   InpSignalsOnly       = true;     // Log signals without trading
input bool   InpUseBreakout       = true;     // Strategy A: H4 breakout
input bool   InpUsePullback       = true;     // Strategy B: H1 pullback in the H4 trend
input bool   InpUseReversion      = true;     // Strategy C: H1 range reversion
input bool   InpUseDaily          = false;    // Strategy D: daily trend

input string InpSymbol1           = "EURUSD"; // Symbol 1 (add your broker's suffix if it has one)
input int    InpMaxSpread1        = 15;       // Symbol 1 max spread, points
input string InpSymbol2           = "GBPUSD"; // Symbol 2
input int    InpMaxSpread2        = 20;       // Symbol 2 max spread, points
input string InpSymbol3           = "USDJPY"; // Symbol 3
input int    InpMaxSpread3        = 20;       // Symbol 3 max spread, points
input string InpSymbol4           = "AUDUSD"; // Symbol 4 (4 to 8: daily trend only)
input int    InpMaxSpread4        = 25;       // Symbol 4 max spread, points
input string InpSymbol5           = "NZDUSD"; // Symbol 5
input int    InpMaxSpread5        = 30;       // Symbol 5 max spread, points
input string InpSymbol6           = "USDCAD"; // Symbol 6
input int    InpMaxSpread6        = 30;       // Symbol 6 max spread, points
input string InpSymbol7           = "USDCHF"; // Symbol 7
input int    InpMaxSpread7        = 30;       // Symbol 7 max spread, points
input string InpSymbol8           = "XAUUSD"; // Symbol 8
input int    InpMaxSpread8        = 60;       // Symbol 8 max spread, points

input int    InpBreakoutBars      = 20;       // A: channel length, bars
input double InpBreakoutStopAtr   = 2.0;      // A: stop and trail, x ATR
input double InpPullbackRsi       = 40.0;     // B: RSI buy level (sell is 100 minus this)
input double InpPullbackStopAtr   = 1.5;      // B: stop, x ATR
input double InpPullbackTargetR   = 2.0;      // B: target, x risk
input double InpReversionMaxAdx   = 20.0;     // C: only when ADX is below
input double InpReversionStopAtr  = 1.5;      // C: stop, x ATR
input int    InpReversionMaxBars  = 24;       // C: time limit, bars
input int    InpDailyBars         = 60;       // D: channel length, days
input double InpDailyStopAtr      = 3.0;      // D: stop and trail, x daily ATR

input int    InpRolloverHour      = 0;        // Rollover hour, server time
input int    InpRolloverMinutes   = 30;       // No entries this long either side of rollover
input int    InpFridayLastHour    = 20;       // No Friday entries from this hour
input bool   InpCloseForWeekend   = false;    // Close everything late on Friday
input int    InpFridayCloseHour   = 22;       // Friday closing hour, server time
input bool   InpUseNews           = true;     // Avoid high-impact news
input int    InpNewsMinutes       = 30;       // No entries this long either side of news
input string InpNewsHistoryFile   = "ForexEA_news_history.csv"; // News file for backtests
input string InpTestLabel         = "";       // Backtests: write results under this name

bool LoadParams(SStrategyParams &p)
  {
   p.breakoutStopAtr  = InpBreakoutStopAtr;
   p.pullbackStopAtr  = InpPullbackStopAtr;
   p.pullbackRsi      = InpPullbackRsi;
   p.pullbackTargetR  = InpPullbackTargetR;
   p.reversionStopAtr = InpReversionStopAtr;
   p.reversionMaxAdx  = InpReversionMaxAdx;
   p.reversionMaxBars = InpReversionMaxBars;
   p.dailyStopAtr     = InpDailyStopAtr;
   return(ParamsValid(p));
  }

bool LoadFilters(SFilterParams &p)
  {
   p.rolloverHour    = InpRolloverHour;
   p.rolloverMinutes = InpRolloverMinutes;
   p.fridayLastHour  = InpFridayLastHour;
   p.maxQuoteAge     = 60;
   p.useNews         = InpUseNews;
   p.newsMinutes     = InpNewsMinutes;
   return(FiltersValid(p) && InpFridayCloseHour >= 0 && InpFridayCloseHour <= 23);
  }

bool LoadLimits(SRiskLimits &l)
  {
   l.riskPerTradePct  = InpRiskPerTradePct;
   l.maxOpenRiskPct   = InpMaxOpenRiskPct;
   l.maxNetUsdRiskPct = InpMaxNetUsdRiskPct;
   l.dailyLossPct     = InpDailyLossPct;
   l.weeklyLossPct    = InpWeeklyLossPct;
   l.throttleDdPct    = InpThrottleDdPct;
   l.haltDdPct        = InpHaltDdPct;
   return(LimitsValid(l) && MathIsValidNumber(InpCommissionPerLot) && InpCommissionPerLot >= 0.0 &&
          InpMaxSlippagePoints >= 0 && InpMaxSlippagePoints <= 1000);
  }

#endif
