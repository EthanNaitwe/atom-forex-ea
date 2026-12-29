//+------------------------------------------------------------------+
//| RiskMath.mqh                                                     |
//| Pure risk rules: no MT5 API calls, so the same code runs in MT5  |
//| and in the C++ host tests (tools/host_tests).                    |
//| Percentages are plain numbers: 0.5 means 0.5%.                   |
//+------------------------------------------------------------------+
#ifndef FOREXEA_RISKMATH_MQH
#define FOREXEA_RISKMATH_MQH

#define RISK_EPS 1e-9

enum ENUM_RISK_REJECT
  {
   REJECT_NONE = 0,
   REJECT_NOT_READY,        // account data not loaded or not consistent
   REJECT_HALTED,
   REJECT_WEEK_LOCKED,
   REJECT_DAY_LOCKED,
   REJECT_BAD_STOP,         // stop missing or on the wrong side
   REJECT_SYMBOL_BUSY,      // already a position on this symbol
   REJECT_UNPROTECTED,      // an open position has no stop
   REJECT_CALC_FAILED,
   REJECT_BELOW_MIN_LOT,
   REJECT_OPEN_RISK,
   REJECT_USD_RISK,
   REJECT_DAILY_BUDGET
  };

enum ENUM_HALT_REASON
  {
   HALT_NONE = 0,
   HALT_DRAWDOWN = 1,
   HALT_MANUAL = 2
  };

// Bit flags returned by RiskStep
enum ENUM_RISK_EVENT
  {
   EVENT_NEW_DAY = 1,
   EVENT_NEW_WEEK = 2,
   EVENT_DAY_LOCK = 4,
   EVENT_WEEK_LOCK = 8,
   EVENT_THROTTLE_ON = 16,
   EVENT_THROTTLE_OFF = 32,
   EVENT_HALT = 64
  };

struct SRiskLimits
  {
   double            riskPerTradePct;
   double            maxOpenRiskPct;
   double            maxNetUsdRiskPct;
   double            dailyLossPct;
   double            weeklyLossPct;
   double            throttleDdPct;
   double            haltDdPct;
  };

// Saved to disk as is: simple types only.
struct SRiskState
  {
   long              version;
   long              sequence;        // increases with every save
   long              login;
   long              dayKey;
   long              weekKey;
   double            dayStartEquity;
   double            weekStartEquity;
   double            peakEquity;
   double            lastEquity;
   double            lastBalance;
   double            lastCredit;
   long              lastDealTicket;
   long              lastDealTime;
   long              resetCode;       // last halt-reset code already used
   int               dayLocked;
   int               weekLocked;
   int               throttled;
   int               haltReason;
   double            checksum;
  };

// What is open now, in account currency
struct SExposure
  {
   double            riskFromEntry;   // loss at stops measured from entry prices
   double            riskFromNow;     // equity lost if every stop is hit from here
   double            netUsdRisk;      // signed: + long USD, - short USD
  };

//--- Time keys, in broker server time ------------------------------

long DayKey(const long t)
  {
   return(t / 86400);
  }

// Weeks start on Sunday, so Sunday-evening quotes belong to the new week.
long WeekKey(const long t)
  {
   return((t / 86400 + 4) / 7);
  }

//--- Validation -----------------------------------------------------

bool IsPositive(const double v)
  {
   return(MathIsValidNumber(v) && v > 0.0);
  }

bool LimitsValid(const SRiskLimits &l)
  {
   if(!IsPositive(l.riskPerTradePct) || !IsPositive(l.maxOpenRiskPct) ||
      !IsPositive(l.maxNetUsdRiskPct) || !IsPositive(l.dailyLossPct) ||
      !IsPositive(l.weeklyLossPct) || !IsPositive(l.throttleDdPct) ||
      !IsPositive(l.haltDdPct))
      return(false);
   if(l.riskPerTradePct > 2.0 || l.haltDdPct > 50.0)
      return(false);
   if(l.maxOpenRiskPct < l.riskPerTradePct || l.maxNetUsdRiskPct < l.riskPerTradePct)
      return(false);
   if(l.dailyLossPct < l.riskPerTradePct || l.weeklyLossPct < l.dailyLossPct)
      return(false);
   return(l.throttleDdPct < l.haltDdPct);
  }

double StateChecksum(const SRiskState &s)
  {
   return(s.version * 3.0 + s.sequence * 5.0 + s.login * 7.0 +
          s.dayKey * 11.0 + s.weekKey * 13.0 +
          s.dayStartEquity * 17.0 + s.weekStartEquity * 19.0 +
          s.peakEquity * 23.0 + s.lastEquity * 29.0 +
          s.lastBalance * 31.0 + s.lastCredit * 37.0 +
          s.lastDealTicket * 41.0 + s.lastDealTime * 43.0 +
          s.resetCode * 47.0 + s.dayLocked * 1009.0 + s.weekLocked * 2003.0 +
          s.throttled * 4001.0 + s.haltReason * 8009.0);
  }

bool StateValid(const SRiskState &s, const long version, const long login)
  {
   if(s.version != version || s.login != login)
      return(false);
   if(!IsPositive(s.dayStartEquity) || !IsPositive(s.weekStartEquity) ||
      !IsPositive(s.peakEquity) || !IsPositive(s.lastEquity))
      return(false);
   // Relative tolerance: compilers may order the additions differently
   double expected = StateChecksum(s);
   return(MathIsValidNumber(s.checksum) &&
          MathAbs(s.checksum - expected) <= 1e-12 * MathMax(1.0, MathAbs(expected)));
  }

//--- State machine --------------------------------------------------

void StateStart(SRiskState &s, const long now, const double equity)
  {
   s.dayKey = DayKey(now);
   s.weekKey = WeekKey(now);
   s.dayStartEquity = equity;
   s.weekStartEquity = equity;
   s.peakEquity = equity;
   s.lastEquity = equity;
   s.dayLocked = 0;
   s.weekLocked = 0;
   s.throttled = 0;
   s.haltReason = HALT_NONE;
  }

double LossPct(const double from, const double equity)
  {
   if(from <= 0.0)
      return(0.0);
   return(100.0 * (from - equity) / from);
  }

// Deposits and withdrawals scale the baselines, so every loss percentage is
// the same before and after. Adding the amount instead would let a withdrawal
// trigger a false halt. `equity` already includes the flow.
void ApplyCashFlow(SRiskState &s, const double equity, const double flow)
  {
   if(flow == 0.0 || equity <= 0.0)
      return;
   double before = equity - flow;
   if(before <= 0.0)
     {
      s.dayStartEquity = equity;
      s.weekStartEquity = equity;
      s.peakEquity = equity;
      s.lastEquity = equity;
      return;
     }
   double k = equity / before;
   s.dayStartEquity *= k;
   s.weekStartEquity *= k;
   s.peakEquity *= k;
   s.lastEquity *= k;
  }

// Advances the state to the current time and equity. Returns ENUM_RISK_EVENT flags.
// trusted=false means equity may include an unidentified deposit: loss limits
// still apply, but baselines are left alone.
int RiskStep(SRiskState &s, const SRiskLimits &l, const long now,
             const double equity, const bool trusted)
  {
   int events = 0;

   if(trusted)
     {
      // Using the last equity seen counts an overnight or weekend gap as a loss
      // of the new day. Keys only move forward, so a stale clock is harmless.
      double base = MathMax(s.lastEquity, equity);
      if(DayKey(now) > s.dayKey)
        {
         s.dayKey = DayKey(now);
         s.dayStartEquity = base;
         s.dayLocked = 0;
         events |= EVENT_NEW_DAY;
        }
      if(WeekKey(now) > s.weekKey)
        {
         s.weekKey = WeekKey(now);
         s.weekStartEquity = base;
         s.weekLocked = 0;
         events |= EVENT_NEW_WEEK;
        }
      if(equity >= s.peakEquity)
        {
         s.peakEquity = equity;
         if(s.throttled != 0)
           {
            s.throttled = 0;
            events |= EVENT_THROTTLE_OFF;
           }
        }
      s.lastEquity = equity;
     }

   if(s.dayLocked == 0 && LossPct(s.dayStartEquity, equity) >= l.dailyLossPct - RISK_EPS)
     {
      s.dayLocked = 1;
      events |= EVENT_DAY_LOCK;
     }
   if(s.weekLocked == 0 && LossPct(s.weekStartEquity, equity) >= l.weeklyLossPct - RISK_EPS)
     {
      s.weekLocked = 1;
      events |= EVENT_WEEK_LOCK;
     }
   double dd = LossPct(s.peakEquity, equity);
   if(s.throttled == 0 && dd >= l.throttleDdPct - RISK_EPS)
     {
      s.throttled = 1;
      events |= EVENT_THROTTLE_ON;
     }
   if(s.haltReason == HALT_NONE && dd >= l.haltDdPct - RISK_EPS)
     {
      s.haltReason = HALT_DRAWDOWN;
      events |= EVENT_HALT;
     }
   return(events);
  }

// Manual restart after a halt. Drawdown is measured afresh from here;
// day and week locks stay in force.
void ClearHalt(SRiskState &s, const double equity)
  {
   s.haltReason = HALT_NONE;
   s.throttled = 0;
   s.peakEquity = equity;
  }

// True while positions must be closed and kept closed
bool MustFlatten(const SRiskState &s)
  {
   return(s.haltReason != HALT_NONE || s.weekLocked != 0 || s.dayLocked != 0);
  }

double RiskPctNow(const SRiskState &s, const SRiskLimits &l)
  {
   return(s.throttled != 0 ? l.riskPerTradePct * 0.5 : l.riskPerTradePct);
  }

//--- Sizing and exposure --------------------------------------------

// Largest valid volume whose loss fits the budget. Rounds down;
// returns 0 when even the minimum volume risks too much.
double LotsForRisk(const double riskMoney, const double lossPerLot,
                   const double minLot, const double maxLot, const double step)
  {
   if(!IsPositive(riskMoney) || !IsPositive(lossPerLot) || !IsPositive(minLot) ||
      !IsPositive(maxLot) || !IsPositive(step))
      return(0.0);
   double raw = MathMin(riskMoney / lossPerLot, maxLot);
   if(raw < minLot - RISK_EPS)
      return(0.0);
   double steps = MathFloor((raw - minLot) / step + 1e-7);
   return(minLot + MathMax(0.0, steps) * step);
  }

// newUsdSign: +1 if the new trade is long USD, -1 if short USD, 0 if neither
ENUM_RISK_REJECT CheckExposure(const SRiskState &s, const SRiskLimits &l,
                               const SExposure &e, const double equity,
                               const double newRisk, const int newUsdSign)
  {
   if(!IsPositive(equity) || !IsPositive(newRisk))
      return(REJECT_CALC_FAILED);

   if(100.0 * (e.riskFromEntry + newRisk) / equity > l.maxOpenRiskPct + 1e-6)
      return(REJECT_OPEN_RISK);

   // A trade that reduces the net USD position is allowed
   double usdAfter = e.netUsdRisk + newUsdSign * newRisk;
   if(100.0 * MathAbs(usdAfter) / equity > l.maxNetUsdRiskPct + 1e-6 &&
      MathAbs(usdAfter) > MathAbs(e.netUsdRisk))
      return(REJECT_USD_RISK);

   // Worst case for today: every stop hit, including the new one
   double equityAtStops = equity - e.riskFromNow - newRisk;
   if(LossPct(s.dayStartEquity, equityAtStops) > l.dailyLossPct + 1e-6)
      return(REJECT_DAILY_BUDGET);

   return(REJECT_NONE);
  }

#endif
