//+------------------------------------------------------------------+
//| Execution.mqh - the only code that sends orders                  |
//|                                                                  |
//| Rules:                                                           |
//|  - every entry passes CRiskManager::CheckEntry and carries its   |
//|    stop in the original request;                                 |
//|  - after an unclear reply nothing is re-sent. All entries wait   |
//|    until the broker's positions, orders and deals show what      |
//|    happened;                                                     |
//|  - closing is always safe to repeat: it names a position ticket, |
//|    so on a hedging account it cannot open a new position.        |
//|                                                                  |
//| Call Process() on every tick and timer event.                    |
//+------------------------------------------------------------------+
#ifndef FOREXEA_EXECUTION_MQH
#define FOREXEA_EXECUTION_MQH

#include "RiskManager.mqh"

#define ENTRY_ATTEMPTS     3
#define PENDING_TIMEOUT_MS 30000   // connected time before an unseen order counts as not filled
#define START_WAIT_MS      30000   // lets an order sent before a restart show up
#define CLOSE_RETRY_MS     2000
#define MAGIC_RANGE        10      // base magic + strategy number (0 to 9)

enum ENUM_EXEC_RESULT
  {
   EXEC_OPENED = 0,
   EXEC_PENDING,        // outcome not known yet; do not send again
   EXEC_BUSY,           // waiting on an earlier order, a restart or a close-all
   EXEC_NOT_ALLOWED,    // trading is off in the terminal, account or symbol
   EXEC_BAD_PRICE,      // no quote, or a stop/target the broker would refuse
   EXEC_RISK_REJECT,
   EXEC_REJECTED        // refused by the broker
  };

class CExecution
  {
private:
   CJournal          m_journal;
   long              m_magic;
   long              m_login;
   uint              m_deviation;
   bool              m_tester;
   bool              m_wholeAccount;   // may close trades opened by hand or by other programs
   bool              m_flattening;     // stays on until no position is left
   bool              m_starting;
   ulong             m_startSince;
   bool              m_pending;
   string            m_pendingSymbol;
   double            m_pendingPrice;
   ulong             m_pendingSince;
   long              m_dealBefore;     // newest deal when the pending order was sent
   ulong             m_nextClose;

   bool              Connected()
     {
      if(AccountInfoInteger(ACCOUNT_LOGIN) != m_login)
         return(false);
      return(m_tester || TerminalInfoInteger(TERMINAL_CONNECTED) != 0);
     }

   bool              TradingAllowed()
     {
      return(TerminalInfoInteger(TERMINAL_TRADE_ALLOWED) != 0 &&
             MQLInfoInteger(MQL_TRADE_ALLOWED) != 0 &&
             AccountInfoInteger(ACCOUNT_TRADE_ALLOWED) != 0 &&
             AccountInfoInteger(ACCOUNT_TRADE_EXPERT) != 0);
     }

   // True when the broker certainly did not execute the order. Any code not
   // listed is treated as unclear, which costs a wait but never a duplicate.
   bool              DefinitelyRefused(const uint code)
     {
      return(code == TRADE_RETCODE_REQUOTE || code == TRADE_RETCODE_REJECT ||
             code == TRADE_RETCODE_CANCEL || code == TRADE_RETCODE_INVALID ||
             code == TRADE_RETCODE_INVALID_VOLUME || code == TRADE_RETCODE_INVALID_PRICE ||
             code == TRADE_RETCODE_INVALID_STOPS || code == TRADE_RETCODE_TRADE_DISABLED ||
             code == TRADE_RETCODE_MARKET_CLOSED || code == TRADE_RETCODE_NO_MONEY ||
             code == TRADE_RETCODE_PRICE_CHANGED || code == TRADE_RETCODE_PRICE_OFF ||
             code == TRADE_RETCODE_TOO_MANY_REQUESTS ||
             code == TRADE_RETCODE_SERVER_DISABLES_AT ||
             code == TRADE_RETCODE_CLIENT_DISABLES_AT ||
             code == TRADE_RETCODE_INVALID_FILL || code == TRADE_RETCODE_LIMIT_VOLUME);
     }

   ENUM_ORDER_TYPE_FILLING Filling(const string symbol)
     {
      long modes = SymbolInfoInteger(symbol, SYMBOL_FILLING_MODE);
      if((modes & SYMBOL_FILLING_FOK) != 0)
         return(ORDER_FILLING_FOK);
      if((modes & SYMBOL_FILLING_IOC) != 0)
         return(ORDER_FILLING_IOC);
      return(ORDER_FILLING_RETURN);
     }

   double            RoundPrice(const string symbol, const double price)
     {
      double tick = SymbolInfoDouble(symbol, SYMBOL_TRADE_TICK_SIZE);
      if(!IsPositive(tick))
         return(0.0);
      return(NormalizeDouble(MathRound(price / tick) * tick,
                             (int)SymbolInfoInteger(symbol, SYMBOL_DIGITS)));
     }

   // Stops and targets are measured from the price that would close the trade
   bool              LevelsOk(const string symbol, const bool isBuy, const double closePrice,
                              const double stop, const double target)
     {
      double point = SymbolInfoDouble(symbol, SYMBOL_POINT);
      double gap = SymbolInfoInteger(symbol, SYMBOL_TRADE_STOPS_LEVEL) * point - point * 0.01;
      double toStop = isBuy ? closePrice - stop : stop - closePrice;
      double toTarget = isBuy ? target - closePrice : closePrice - target;
      if(stop <= 0.0 || toStop <= 0.0 || toStop < gap)
         return(false);
      return(target == 0.0 || (toTarget > 0.0 && toTarget >= gap));
     }

   bool              OwnMagic(const long magic)
     {
      return(magic >= m_magic && magic < m_magic + MAGIC_RANGE);
     }

   bool              IsOwn(const ulong ticket)
     {
      return(ticket != 0 && OwnMagic(PositionGetInteger(POSITION_MAGIC)));
     }

   // Positions this program is allowed to close
   bool              InScope(const ulong ticket)
     {
      return(ticket != 0 && (m_wholeAccount || IsOwn(ticket)));
     }

   bool              SelectRecentDeals()
     {
      return(HistorySelect((datetime)(TimeCurrent() - 7 * 86400), (datetime)(TimeCurrent() + 86400)));
     }

   bool              NewestDeal(long &newest)
     {
      newest = 0;
      if(!SelectRecentDeals())
         return(false);
      int count = HistoryDealsTotal();
      for(int i = 0; i < count; i++)
         newest = MathMax(newest, (long)HistoryDealGetTicket(i));
      return(true);
     }

   void              StartPending(const string symbol, const double price)
     {
      m_pending = true;
      m_pendingSymbol = symbol;
      m_pendingPrice = price;
      m_pendingSince = ClockMs();
     }

   // Works out what happened to the pending order from the broker's records
   void              ResolvePending()
     {
      if(!m_pending)
         return;
      if(!Connected())
        {
         m_pendingSince = ClockMs();   // only connected time counts
         return;
        }

      int count = PositionsTotal();
      for(int i = 0; i < count; i++)
        {
         ulong ticket = PositionGetTicket(i);
         if(!IsOwn(ticket) || PositionGetString(POSITION_SYMBOL) != m_pendingSymbol)
            continue;
         m_pending = false;
         double price = PositionGetDouble(POSITION_PRICE_OPEN);
         m_journal.Write("OPENED", m_pendingSymbol, "ticket " + IntegerToString((long)ticket) +
                         ", price " + DoubleToString(price, 5) +
                         ", difference " + DoubleToString(price - m_pendingPrice, 5));
         return;
        }

      count = OrdersTotal();
      for(int i = 0; i < count; i++)
        {
         if(OrderGetTicket(i) != 0 && OwnMagic(OrderGetInteger(ORDER_MAGIC)) &&
            OrderGetString(ORDER_SYMBOL) == m_pendingSymbol)
           {
            m_pendingSince = ClockMs();   // still being processed
            return;
           }
        }

      if(!SelectRecentDeals())
         return;
      bool opened = false, closed = false;
      count = HistoryDealsTotal();
      for(int i = 0; i < count; i++)
        {
         ulong deal = HistoryDealGetTicket(i);
         if((long)deal <= m_dealBefore || HistoryDealGetString(deal, DEAL_SYMBOL) != m_pendingSymbol)
            continue;
         // The opening deal carries our magic; a manual close may not
         if(HistoryDealGetInteger(deal, DEAL_ENTRY) == DEAL_ENTRY_IN)
            opened = opened || OwnMagic(HistoryDealGetInteger(deal, DEAL_MAGIC));
         else
            closed = true;
        }
      if(opened && closed)
        {
         m_pending = false;
         m_journal.Write("OPENED", m_pendingSymbol, "and already closed");
         return;
        }
      if(opened)
        {
         m_pendingSince = ClockMs();      // filled; the position will appear
         return;
        }
      if(ClockMs() - m_pendingSince >= PENDING_TIMEOUT_MS)
        {
         m_pending = false;
         m_journal.Write("NOT_FILLED", m_pendingSymbol, "no position, order or deal found");
        }
     }

   bool              SendClose(const ulong ticket, const string reason)
     {
      if(!PositionSelectByTicket(ticket) || !InScope(ticket))
         return(false);
      string symbol = PositionGetString(POSITION_SYMBOL);
      bool isBuy = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
      MqlTick tick;
      if(!SymbolInfoTick(symbol, tick))
         return(false);
      MqlTradeRequest request;
      MqlTradeResult result;
      ZeroMemory(request);
      ZeroMemory(result);
      request.action = TRADE_ACTION_DEAL;
      request.position = ticket;
      request.magic = PositionGetInteger(POSITION_MAGIC);
      request.symbol = symbol;
      request.volume = PositionGetDouble(POSITION_VOLUME);
      request.type = isBuy ? ORDER_TYPE_SELL : ORDER_TYPE_BUY;
      request.price = isBuy ? tick.bid : tick.ask;
      request.deviation = m_deviation * 10;     // getting out matters more than the price
      request.type_filling = Filling(symbol);
      bool sent = OrderSend(request, result);
      bool ok = sent && (result.retcode == TRADE_RETCODE_DONE || result.retcode == TRADE_RETCODE_PLACED ||
                         result.retcode == TRADE_RETCODE_DONE_PARTIAL);
      m_journal.Write(ok ? "CLOSE_SENT" : "CLOSE_FAILED", symbol, reason + ", ticket " +
                      IntegerToString((long)ticket) + ", code " + IntegerToString(result.retcode));
      return(ok);
     }

   // Closes our positions: all of them, or only those without a stop.
   // Success is judged by the position disappearing, not by the reply.
   void              CloseOwn(const bool all, const string reason)
     {
      if(!m_tester && ClockMs() < m_nextClose)
         return;
      bool any = false;
      for(int i = PositionsTotal() - 1; i >= 0; i--)
        {
         ulong ticket = PositionGetTicket(i);
         if(!InScope(ticket) || (!all && PositionGetDouble(POSITION_SL) > 0.0))
            continue;
         any = true;
         SendClose(ticket, reason);
        }
      if(any)
         m_nextClose = ClockMs() + CLOSE_RETRY_MS;
     }

public:
   void              Init(const long magic, const uint deviationPoints, const string journalFile)
     {
      m_journal.Setup(journalFile);
      m_magic = magic;
      m_login = AccountInfoInteger(ACCOUNT_LOGIN);
      m_deviation = deviationPoints;
      m_tester = (MQLInfoInteger(MQL_TESTER) != 0);
      m_wholeAccount = false;
      m_flattening = false;
      m_starting = !m_tester;
      m_startSince = ClockMs();
      m_pending = false;
      m_pendingSymbol = "";
      m_pendingPrice = 0.0;
      m_pendingSince = 0;
      m_dealBefore = 0;
      m_nextClose = 0;
     }

   // For the risk assistant. Closing everything then covers every position, and
   // a missing stop is left to the caller, which gives the trader time to add one.
   void              WatchWholeAccount()
     {
      m_wholeAccount = true;
     }

   bool              CanTrade()
     {
      return(Connected() && TradingAllowed());
     }

   int               OwnPositions()
     {
      int own = 0;
      for(int i = PositionsTotal() - 1; i >= 0; i--)
         if(InScope(PositionGetTicket(i)))
            own++;
      return(own);
     }

   // Ticket of this strategy's position on the symbol, or 0
   ulong             FindPosition(const string symbol, const int strategy)
     {
      for(int i = PositionsTotal() - 1; i >= 0; i--)
        {
         ulong ticket = PositionGetTicket(i);
         if(ticket != 0 && PositionGetInteger(POSITION_MAGIC) == m_magic + strategy &&
            PositionGetString(POSITION_SYMBOL) == symbol)
            return(ticket);
        }
      return(0);
     }

   void              Process(const bool flattenRequired, const string reason = "risk limit")
     {
      ResolvePending();
      if(!Connected())
        {
         m_startSince = ClockMs();
         if(flattenRequired)
            m_flattening = true;
         return;
        }
      if(m_starting && ClockMs() - m_startSince >= START_WAIT_MS)
         m_starting = false;

      if(flattenRequired && !m_flattening)
        {
         m_flattening = true;
         m_nextClose = 0;
        }
      if(m_flattening)
        {
         // Keep going until flat, even if a new day lifts the lock meanwhile
         if(OwnPositions() == 0 && !m_pending)
            m_flattening = false;
         else
            CloseOwn(true, reason);
         return;
        }
      if(!m_wholeAccount)
         CloseOwn(false, "no stop-loss");
     }

   // Opens a market position. The risk manager must have been updated in this event.
   // target may be 0 for none.
   ENUM_EXEC_RESULT  Open(CRiskManager &risk, const string symbol, const bool isBuy,
                          const double stopPrice, const double targetPrice, const string tag,
                          const int strategy = 0)
     {
      if(m_pending || m_starting || m_flattening)
         return(EXEC_BUSY);
      if(!Connected() || !TradingAllowed() ||
         SymbolInfoInteger(symbol, SYMBOL_TRADE_MODE) != SYMBOL_TRADE_MODE_FULL)
        {
         m_journal.Write("SKIPPED", symbol, tag + ", trading not allowed");
         return(EXEC_NOT_ALLOWED);
        }
      double stop = RoundPrice(symbol, stopPrice);
      double target = targetPrice > 0.0 ? RoundPrice(symbol, targetPrice) : 0.0;

      for(int attempt = 1; attempt <= ENTRY_ATTEMPTS; attempt++)
        {
         MqlTick tick;
         if(!SymbolInfoTick(symbol, tick) || !IsPositive(tick.bid) || !IsPositive(tick.ask) ||
            !LevelsOk(symbol, isBuy, isBuy ? tick.bid : tick.ask, stop, target))
           {
            m_journal.Write("SKIPPED", symbol, tag + ", bad price or stop distance");
            return(EXEC_BAD_PRICE);
           }
         double price = isBuy ? tick.ask : tick.bid;

         // Checked again on every attempt, because the price has moved
         double lots = 0.0, riskMoney = 0.0;
         ENUM_RISK_REJECT reject = risk.CheckEntry(symbol, isBuy, price, stop, lots, riskMoney);
         if(reject != REJECT_NONE)
           {
            m_journal.Write("SKIPPED", symbol, tag + ", " + EnumToString(reject));
            return(EXEC_RISK_REJECT);
           }

         MqlTradeRequest request;
         MqlTradeResult result;
         MqlTradeCheckResult check;
         ZeroMemory(request);
         ZeroMemory(result);
         ZeroMemory(check);
         request.action = TRADE_ACTION_DEAL;
         request.magic = m_magic + strategy;
         request.symbol = symbol;
         request.volume = lots;
         request.type = isBuy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
         request.price = price;
         request.sl = stop;
         request.tp = target;
         request.deviation = m_deviation;
         request.type_filling = Filling(symbol);
         request.comment = tag;

         if(!OrderCheck(request, check))
           {
            m_journal.Write("REJECTED", symbol, tag + ", pre-check code " + IntegerToString(check.retcode));
            return(EXEC_REJECTED);
           }
         if(!NewestDeal(m_dealBefore))
            return(EXEC_BUSY);

         bool sent = OrderSend(request, result);
         m_journal.Write("ENTRY_SENT", symbol, tag + (isBuy ? ", buy " : ", sell ") +
                         DoubleToString(lots, 2) + " at " + DoubleToString(price, 5) +
                         ", stop " + DoubleToString(stop, 5) + ", risk " + DoubleToString(riskMoney, 2) +
                         ", sent " + (sent ? "yes" : "no") + ", code " + IntegerToString(result.retcode));

         if(DefinitelyRefused(result.retcode))
           {
            if(result.retcode == TRADE_RETCODE_REQUOTE || result.retcode == TRADE_RETCODE_PRICE_CHANGED)
               continue;
            return(EXEC_REJECTED);
           }
         StartPending(symbol, price);
         ResolvePending();
         return(m_pending ? EXEC_PENDING : EXEC_OPENED);
        }
      return(EXEC_REJECTED);
     }

   // Moves a stop closer. A stop is never loosened or removed.
   bool              TightenStop(const ulong ticket, const double newStop)
     {
      if(!Connected() || !PositionSelectByTicket(ticket) ||
         !OwnMagic(PositionGetInteger(POSITION_MAGIC)))
         return(false);
      string symbol = PositionGetString(POSITION_SYMBOL);
      bool isBuy = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
      double current = PositionGetDouble(POSITION_SL);
      double target = PositionGetDouble(POSITION_TP);
      double stop = RoundPrice(symbol, newStop);
      double half = SymbolInfoDouble(symbol, SYMBOL_POINT) * 0.5;
      MqlTick tick;
      if(current > 0.0 && (isBuy ? stop <= current + half : stop >= current - half))
         return(false);
      if(!SymbolInfoTick(symbol, tick) ||
         !LevelsOk(symbol, isBuy, isBuy ? tick.bid : tick.ask, stop, 0.0))
         return(false);
      MqlTradeRequest request;
      MqlTradeResult result;
      ZeroMemory(request);
      ZeroMemory(result);
      request.action = TRADE_ACTION_SLTP;
      request.position = ticket;
      request.magic = PositionGetInteger(POSITION_MAGIC);
      request.symbol = symbol;
      request.sl = stop;
      request.tp = target;
      bool ok = OrderSend(request, result) && result.retcode == TRADE_RETCODE_DONE;
      m_journal.Write(ok ? "STOP_MOVED" : "STOP_FAILED", symbol, "ticket " + IntegerToString((long)ticket) +
                      ", stop " + DoubleToString(stop, 5) + ", code " + IntegerToString(result.retcode));
      return(ok);
     }

   // For strategy exits. Check that the position is gone; call again if not.
   bool              Close(const ulong ticket, const string reason)
     {
      return(Connected() && SendClose(ticket, reason));
     }
  };

#endif
