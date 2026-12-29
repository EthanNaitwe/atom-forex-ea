//+------------------------------------------------------------------+
//| MarketData.mqh - reads closed bars and MT5's own indicators, so  |
//| the values match what you see on a chart                         |
//+------------------------------------------------------------------+
#ifndef FOREXEA_MARKETDATA_MQH
#define FOREXEA_MARKETDATA_MQH

#include "StrategyRules.mqh"

#define TREND_EMA_PERIOD 200
#define MIN_TREND_BARS   600      // lets the 200 EMA settle

ENUM_TIMEFRAMES StrategyTimeframe(const int strategy)
  {
   return(strategy == STRATEGY_BREAKOUT ? PERIOD_H4 : PERIOD_H1);
  }

class CMarketData
  {
private:
   string            m_symbol;
   int               m_channelBars;
   int               m_atrH4;
   int               m_atrH1;
   int               m_emaH4;
   int               m_rsiH1;
   int               m_bandsH1;
   int               m_adxH1;

   bool              Value(const int handle, const int buffer, const int shift, double &value)
     {
      double v[1];
      if(CopyBuffer(handle, buffer, shift, 1, v) != 1 || !MathIsValidNumber(v[0]) || v[0] == EMPTY_VALUE)
         return(false);
      value = v[0];
      return(true);
     }

   bool              Close(const ENUM_TIMEFRAMES tf, const int shift, double &value)
     {
      value = iClose(m_symbol, tf, shift);
      return(value > 0.0);
     }

   // An indicator can lag a new bar by a moment; reading then gives old values
   bool              UpToDate(const int handle, const ENUM_TIMEFRAMES tf)
     {
      return(BarsCalculated(handle) >= Bars(m_symbol, tf));
     }

   // Latest bar of tf that had closed by `at`
   int               ClosedShift(const ENUM_TIMEFRAMES tf, const long at)
     {
      int shift = iBarShift(m_symbol, tf, (datetime)at, false);
      if(shift < 0)
         return(-1);
      long opened = (long)iTime(m_symbol, tf, shift);
      return(opened + PeriodSeconds(tf) <= at ? shift : shift + 1);
     }

public:
   bool              Init(const string symbol, const int channelBars)
     {
      m_symbol = symbol;
      m_channelBars = channelBars;
      if(!SymbolSelect(symbol, true))
         return(false);
      m_atrH4 = iATR(symbol, PERIOD_H4, 14);
      m_atrH1 = iATR(symbol, PERIOD_H1, 14);
      m_emaH4 = iMA(symbol, PERIOD_H4, TREND_EMA_PERIOD, 0, MODE_EMA, PRICE_CLOSE);
      m_rsiH1 = iRSI(symbol, PERIOD_H1, 14, PRICE_CLOSE);
      m_bandsH1 = iBands(symbol, PERIOD_H1, 20, 0, 2.0, PRICE_CLOSE);
      m_adxH1 = iADX(symbol, PERIOD_H1, 14);
      return(m_atrH4 != INVALID_HANDLE && m_atrH1 != INVALID_HANDLE && m_emaH4 != INVALID_HANDLE &&
             m_rsiH1 != INVALID_HANDLE && m_bandsH1 != INVALID_HANDLE && m_adxH1 != INVALID_HANDLE);
     }

   string            Symbol_()
     {
      return(m_symbol);
     }

   // Reads what one strategy needs as of the bar that opened at barTime.
   // Returns false while MT5 is still loading or calculating.
   bool              Read(const int strategy, const long barTime, SBarData &d)
     {
      ZeroMemory(d);
      ENUM_TIMEFRAMES tf = StrategyTimeframe(strategy);
      int s = ClosedShift(tf, barTime);
      if(s < 1 || !Close(tf, s, d.close1) || !Close(tf, s + 1, d.close2))
         return(false);

      int atr = strategy == STRATEGY_BREAKOUT ? m_atrH4 : m_atrH1;
      if(!UpToDate(atr, tf) || !Value(atr, 0, s, d.atr1) || d.atr1 <= 0.0)
         return(false);

      if(strategy == STRATEGY_BREAKOUT)
        {
         int high = iHighest(m_symbol, tf, MODE_HIGH, m_channelBars, s + 1);
         int low = iLowest(m_symbol, tf, MODE_LOW, m_channelBars, s + 1);
         if(high < 0 || low < 0 || Bars(m_symbol, tf) < s + 1 + m_channelBars)
            return(false);
         d.channelHigh = iHigh(m_symbol, tf, high);
         d.channelLow = iLow(m_symbol, tf, low);
         return(d.channelHigh > 0.0 && d.channelLow > 0.0);
        }
      if(strategy == STRATEGY_PULLBACK)
        {
         int t = ClosedShift(PERIOD_H4, barTime);
         if(t < 0 || Bars(m_symbol, PERIOD_H4) < MIN_TREND_BARS)
            return(false);
         return(UpToDate(m_emaH4, PERIOD_H4) && UpToDate(m_rsiH1, tf) &&
                Close(PERIOD_H4, t, d.trendClose) && Value(m_emaH4, 0, t, d.trendEma) &&
                Value(m_rsiH1, 0, s, d.rsi1) && Value(m_rsiH1, 0, s + 1, d.rsi2));
        }
      // iBands buffers: 0 middle, 1 upper, 2 lower
      return(UpToDate(m_bandsH1, tf) && UpToDate(m_adxH1, tf) &&
             Value(m_bandsH1, 0, s, d.middle1) &&
             Value(m_bandsH1, 1, s, d.upper1) && Value(m_bandsH1, 1, s + 1, d.upper2) &&
             Value(m_bandsH1, 2, s, d.lower1) && Value(m_bandsH1, 2, s + 1, d.lower2) &&
             Value(m_adxH1, 0, s, d.adx1));
     }
  };

#endif
