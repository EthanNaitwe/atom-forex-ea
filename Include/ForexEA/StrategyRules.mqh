//+------------------------------------------------------------------+
//| StrategyRules.mqh - entry and exit rules, with no MT5 API calls  |
//| Every value comes from a CLOSED bar. "1" is the latest closed    |
//| bar and "2" the one before it.                                   |
//+------------------------------------------------------------------+
#ifndef FOREXEA_STRATEGYRULES_MQH
#define FOREXEA_STRATEGYRULES_MQH

// Added to the base magic number, so each position shows who opened it.
// 0 is the demo test command.
#define STRATEGY_BREAKOUT  1
#define STRATEGY_PULLBACK  2
#define STRATEGY_REVERSION 3
#define STRATEGY_DAILY     4
#define STRATEGY_LAST      4

struct SBarData
  {
   double            close1;
   double            close2;
   double            atr1;
   double            channelHigh;     // breakout: the bars before bar 1
   double            channelLow;
   double            trendClose;      // pullback: latest closed H4 bar
   double            trendEma;
   double            rsi1;
   double            rsi2;
   double            upper1;          // reversion: Bollinger Bands
   double            upper2;
   double            lower1;
   double            lower2;
   double            middle1;
   double            adx1;
  };

struct SStrategyParams
  {
   double            breakoutStopAtr;
   double            pullbackStopAtr;
   double            pullbackRsi;      // buy level; the sell level mirrors it
   double            pullbackTargetR;
   double            reversionStopAtr;
   double            reversionMaxAdx;
   int               reversionMaxBars;
   double            dailyStopAtr;
  };

bool ParamsValid(const SStrategyParams &p)
  {
   return(p.breakoutStopAtr > 0.0 && p.pullbackStopAtr > 0.0 && p.reversionStopAtr > 0.0 &&
          p.pullbackRsi > 0.0 && p.pullbackRsi < 50.0 && p.pullbackTargetR > 0.0 &&
          p.reversionMaxAdx > 0.0 && p.reversionMaxBars > 0 && p.dailyStopAtr > 0.0);
  }

// Returns +1 to buy, -1 to sell, 0 for nothing
int EntrySignal(const int strategy, const SBarData &d, const SStrategyParams &p)
  {
   if(strategy == STRATEGY_BREAKOUT || strategy == STRATEGY_DAILY)
     {
      if(d.close1 > d.channelHigh)
         return(1);
      if(d.close1 < d.channelLow)
         return(-1);
     }
   if(strategy == STRATEGY_PULLBACK)
     {
      if(d.trendClose > d.trendEma && d.rsi2 < p.pullbackRsi && d.rsi1 >= p.pullbackRsi)
         return(1);
      if(d.trendClose < d.trendEma && d.rsi2 > 100.0 - p.pullbackRsi && d.rsi1 <= 100.0 - p.pullbackRsi)
         return(-1);
     }
   if(strategy == STRATEGY_REVERSION && d.adx1 < p.reversionMaxAdx)
     {
      // Back inside the band, with room left before the middle
      if(d.close2 < d.lower2 && d.close1 >= d.lower1 && d.close1 < d.middle1)
         return(1);
      if(d.close2 > d.upper2 && d.close1 <= d.upper1 && d.close1 > d.middle1)
         return(-1);
     }
   return(0);
  }

double StopDistance(const int strategy, const SBarData &d, const SStrategyParams &p)
  {
   if(strategy == STRATEGY_BREAKOUT)
      return(d.atr1 * p.breakoutStopAtr);
   if(strategy == STRATEGY_PULLBACK)
      return(d.atr1 * p.pullbackStopAtr);
   if(strategy == STRATEGY_DAILY)
      return(d.atr1 * p.dailyStopAtr);
   return(d.atr1 * p.reversionStopAtr);
  }

// 0 means no fixed target
double TargetDistance(const int strategy, const double stopDistance, const SStrategyParams &p)
  {
   return(strategy == STRATEGY_PULLBACK ? stopDistance * p.pullbackTargetR : 0.0);
  }

bool ExitSignal(const int strategy, const bool isBuy, const int barsHeld,
                const SBarData &d, const SStrategyParams &p)
  {
   if(strategy == STRATEGY_PULLBACK)
      return(isBuy ? d.trendClose < d.trendEma : d.trendClose > d.trendEma);
   if(strategy == STRATEGY_REVERSION)
      return(barsHeld >= p.reversionMaxBars || (isBuy ? d.close1 >= d.middle1 : d.close1 <= d.middle1));
   return(false);
  }

// New trailing stop, or 0 if the strategy does not trail
double TrailingStop(const int strategy, const bool isBuy, const SBarData &d, const SStrategyParams &p)
  {
   if(strategy != STRATEGY_BREAKOUT && strategy != STRATEGY_DAILY)
      return(0.0);
   double distance = StopDistance(strategy, d, p);
   return(isBuy ? d.close1 - distance : d.close1 + distance);
  }

#endif
