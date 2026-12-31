//+------------------------------------------------------------------+
//| Config.mqh - inputs and their validation                         |
//+------------------------------------------------------------------+
#ifndef FOREXEA_CONFIG_MQH
#define FOREXEA_CONFIG_MQH

#include "RiskMath.mqh"

input long   InpMagic             = 20261229; // Magic number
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
