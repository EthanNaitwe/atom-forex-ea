//+------------------------------------------------------------------+
//| StrategyRunner.mqh - runs each strategy on each symbol           |
//|                                                                  |
//| Once per new bar: manage the open position, then look for a      |
//| signal. A signal stays valid for a few minutes, so a brief wait  |
//| (wide spread, another order in progress) does not lose it.       |
//+------------------------------------------------------------------+
#ifndef FOREXEA_STRATEGYRUNNER_MQH
#define FOREXEA_STRATEGYRUNNER_MQH

#include "Execution.mqh"
#include "Filters.mqh"
#include "MarketData.mqh"

#define SYMBOL_COUNT     8
#define SHARED_SYMBOLS   3       // the rest are for the daily strategy only
#define SIGNAL_SECONDS   600     // measured from the bar's opening time
#define DAILY_SECONDS    14400   // daily bars open at rollover, when entries are blocked
#define EXIT_RETRY       5       // seconds

class CStrategyRunner
  {
private:
   CJournal          m_journal;
   SStrategyParams   m_params;
   bool              m_signalsOnly;
   CMarketData       m_data[SYMBOL_COUNT];
   int               m_maxSpread[SYMBOL_COUNT];
   bool              m_used[SYMBOL_COUNT];
   bool              m_enabled[STRATEGY_LAST + 1];

   // Indexed by symbol, then strategy
   long              m_bar[SYMBOL_COUNT][STRATEGY_LAST + 1];        // last bar handled
   bool              m_manage[SYMBOL_COUNT][STRATEGY_LAST + 1];     // position still to be checked
   int               m_signal[SYMBOL_COUNT][STRATEGY_LAST + 1];     // waiting signal: +1, -1 or 0
   double            m_stop[SYMBOL_COUNT][STRATEGY_LAST + 1];       // its stop distance
   string            m_wait[SYMBOL_COUNT][STRATEGY_LAST + 1];       // why it is waiting
   ulong             m_exit[SYMBOL_COUNT][STRATEGY_LAST + 1];       // ticket being closed
   long              m_nextExit[SYMBOL_COUNT][STRATEGY_LAST + 1];

   long              SignalSeconds(const int k)
     {
      return(k == STRATEGY_DAILY ? DAILY_SECONDS : SIGNAL_SECONDS);
     }

   string            Name(const int k)
     {
      if(k == STRATEGY_DAILY)
         return("daily");
      if(k == STRATEGY_BREAKOUT)
         return("breakout");
      return(k == STRATEGY_PULLBACK ? "pullback" : "reversion");
     }

   string            Describe(const int k, const SBarData &d)
     {
      string text = "close " + DoubleToString(d.close1, 5) + ", ATR " + DoubleToString(d.atr1, 5);
      if(k == STRATEGY_BREAKOUT || k == STRATEGY_DAILY)
         return(text + ", channel " + DoubleToString(d.channelLow, 5) + " to " + DoubleToString(d.channelHigh, 5));
      if(k == STRATEGY_PULLBACK)
         return(text + ", H4 close " + DoubleToString(d.trendClose, 5) + ", EMA " + DoubleToString(d.trendEma, 5) +
                ", RSI " + DoubleToString(d.rsi2, 1) + " then " + DoubleToString(d.rsi1, 1));
      return(text + ", bands " + DoubleToString(d.lower1, 5) + " to " + DoubleToString(d.upper1, 5) +
             ", ADX " + DoubleToString(d.adx1, 1));
     }

   void              Manage(CExecution &exec, const int s, const int k, const ulong ticket, const SBarData &d)
     {
      string symbol = m_data[s].Symbol_();
      if(!PositionSelectByTicket(ticket))
         return;
      bool isBuy = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
      int held = iBarShift(symbol, StrategyTimeframe(k), (datetime)PositionGetInteger(POSITION_TIME), false);
      if(ExitSignal(k, isBuy, held, d, m_params))
        {
         m_journal.Write("EXIT_SIGNAL", symbol, Name(k) + ", " + Describe(k, d));
         m_exit[s][k] = ticket;
         m_nextExit[s][k] = 0;
         return;
        }
      double stop = TrailingStop(k, isBuy, d, m_params);
      if(stop > 0.0)
         exec.TightenStop(ticket, stop);
     }

   void              OnBar(CExecution &exec, const int s, const int k)
     {
      string symbol = m_data[s].Symbol_();
      ENUM_TIMEFRAMES tf = StrategyTimeframe(k);
      long bar = (long)iTime(symbol, tf, 0);
      if(bar <= 0)
         return;
      bool first = (m_bar[s][k] == 0);
      if(first)
        {
         // Started partway through a bar: manage positions, but take no late signal
         m_bar[s][k] = bar;
         m_manage[s][k] = true;
        }
      bool isNew = (bar > m_bar[s][k]);
      if(!isNew && !m_manage[s][k])
         return;

      ulong ticket = exec.FindPosition(symbol, k);
      bool late = ((long)TimeCurrent() - bar > SignalSeconds(k));
      bool wantSignal = (isNew && m_enabled[k] && ticket == 0 && !late);
      if(ticket == 0 && !wantSignal)
        {
         if(isNew && m_enabled[k])
            m_journal.Write("NO_CHECK", symbol, Name(k) + ", bar seen too late, or data not ready: " + m_data[s].Problem());
         m_bar[s][k] = bar;
         m_manage[s][k] = false;
         return;
        }

      SBarData d;
      if(!m_data[s].Read(k, bar, d))
         return;                       // not ready: tried again on the next event
      m_bar[s][k] = bar;
      m_manage[s][k] = false;
      if(ticket != 0)
        {
         Manage(exec, s, k, ticket, d);
         return;
        }

      int direction = EntrySignal(k, d, m_params);
      if(direction == 0)
         return;
      m_journal.Write("SIGNAL", symbol, Name(k) + (direction > 0 ? " buy, " : " sell, ") + Describe(k, d));
      if(!BarGapOk((long)iTime(symbol, tf, 1), bar, PeriodSeconds(tf)))
        {
         m_journal.Write("SKIPPED", symbol, Name(k) + ", missing bar in the price data");
         return;
        }
      m_signal[s][k] = direction;
      m_stop[s][k] = StopDistance(k, d, m_params);
      m_wait[s][k] = "not tried";
     }

   void              TryEntry(CRiskManager &risk, CExecution &exec, CFilters &filters, CNews &news,
                              const bool ready, const int s, const int k)
     {
      string symbol = m_data[s].Symbol_();
      if((long)TimeCurrent() - m_bar[s][k] > SignalSeconds(k))
        {
         m_journal.Write("SKIPPED", symbol, Name(k) + ", signal expired: " + m_wait[s][k]);
         m_signal[s][k] = 0;
         return;
        }
      ENUM_FILTER filter = filters.Check(news, symbol, m_maxSpread[s]);
      if(m_signalsOnly)
        {
         m_journal.Write("NOT_TRADED", symbol, Name(k) + ", signals-only mode, " + EnumToString(filter));
         m_signal[s][k] = 0;
         return;
        }
      if(filter != FILTER_PASS)
        {
         m_wait[s][k] = EnumToString(filter);
         return;
        }
      if(!ready)
        {
         m_wait[s][k] = "risk manager not ready, or a loss limit is active";
         return;
        }
      MqlTick tick;
      if(!SymbolInfoTick(symbol, tick))
         return;
      bool isBuy = (m_signal[s][k] > 0);
      double price = isBuy ? tick.ask : tick.bid;
      double sign = isBuy ? 1.0 : -1.0;
      double target = TargetDistance(k, m_stop[s][k], m_params);
      ENUM_EXEC_RESULT result = exec.Open(risk, symbol, isBuy, price - sign * m_stop[s][k],
                                          target > 0.0 ? price + sign * target : 0.0, Name(k), k);
      if(result == EXEC_BUSY)
        {
         m_wait[s][k] = "another order or a restart wait";
         return;
        }
      m_signal[s][k] = 0;              // sent, or refused with its own journal line
     }

   void              RetryExit(CExecution &exec, const int s, const int k)
     {
      if(!PositionSelectByTicket(m_exit[s][k]))
        {
         m_exit[s][k] = 0;             // closed
         return;
        }
      if((long)TimeCurrent() < m_nextExit[s][k])
         return;
      m_nextExit[s][k] = (long)TimeCurrent() + EXIT_RETRY;
      exec.Close(m_exit[s][k], Name(k) + " exit");
     }

public:
   void              Setup(const SStrategyParams &params, const bool signalsOnly, const string journalFile)
     {
      m_params = params;
      m_signalsOnly = signalsOnly;
      m_journal.Setup(journalFile);
      for(int u = 0; u < SYMBOL_COUNT; u++)
         m_used[u] = false;
      for(int k = 0; k <= STRATEGY_LAST; k++)
        {
         m_enabled[k] = false;
         for(int s = 0; s < SYMBOL_COUNT; s++)
           {
            m_bar[s][k] = 0;
            m_manage[s][k] = false;
            m_signal[s][k] = 0;
            m_stop[s][k] = 0.0;
            m_wait[s][k] = "";
            m_exit[s][k] = 0;
            m_nextExit[s][k] = 0;
           }
        }
     }

   bool              SetSymbol(const int s, const string symbol, const int maxSpread, const int channelBars,
                               const int dailyBars)
     {
      m_maxSpread[s] = maxSpread;
      m_used[s] = (maxSpread > 0 && channelBars > 1 && dailyBars > 1 &&
                   m_data[s].Init(symbol, channelBars, dailyBars));
      return(m_used[s]);
     }

   // A disabled strategy opens nothing, but its open positions are still managed
   void              Enable(const int strategy, const bool on)
     {
      m_enabled[strategy] = on;
     }

   void              Process(CRiskManager &risk, CExecution &exec, CFilters &filters, CNews &news,
                             const bool ready)
     {
      for(int k = 1; k <= STRATEGY_LAST; k++)
         for(int s = 0; s < SYMBOL_COUNT; s++)
           {
            if(!m_used[s] || (s >= SHARED_SYMBOLS && k != STRATEGY_DAILY))
               continue;
            OnBar(exec, s, k);
            if(m_exit[s][k] != 0)
               RetryExit(exec, s, k);
            if(m_signal[s][k] != 0)
               TryEntry(risk, exec, filters, news, ready, s, k);
           }
     }
  };

#endif
