//+------------------------------------------------------------------+
//| Assistant.mqh - looks after trades you decide on yourself        |
//|                                                                  |
//| It sizes and places a trade from a stop price, and watches every |
//| position on the account however it was opened. With enforce off  |
//| it only warns. With enforce on it closes everything at a loss    |
//| limit, and closes a position left without a stop.                |
//+------------------------------------------------------------------+
#ifndef FOREXEA_ASSISTANT_MQH
#define FOREXEA_ASSISTANT_MQH

#include "Execution.mqh"

#define WATCH_MAX       200
#define STOP_RETRY_MS   10000
#define SIZE_TOLERANCE  1.1       // warn when a trade risks over 110% of the allowance

struct SAssistantSettings
  {
   bool              enforce;
   int               graceSeconds;   // time to add a missing stop
   double            targetR;        // target as a multiple of the risk; 0 = none
   bool              push;           // also notify the phone
  };

struct STradePlan
  {
   bool              ok;
   bool              isBuy;
   double            lots;
   double            risk;           // account currency, commission included
   double            target;
  };

struct SWatched
  {
   ulong             ticket;
   bool              present;
   bool              noStop;
   bool              sizeTold;
   ulong             since;
   ulong             nextTry;
  };

string RejectText(const ENUM_RISK_REJECT reject)
  {
   switch(reject)
     {
      case REJECT_NONE:          return("OK");
      case REJECT_NOT_READY:     return("Account data not ready");
      case REJECT_HALTED:        return("Trading is halted");
      case REJECT_WEEK_LOCKED:   return("Weekly loss limit reached");
      case REJECT_DAY_LOCKED:    return("Daily loss limit reached");
      case REJECT_BAD_STOP:      return("Stop is on the wrong side");
      case REJECT_SYMBOL_BUSY:   return("Already in a trade on this symbol");
      case REJECT_UNPROTECTED:   return("Another trade has no stop-loss");
      case REJECT_CALC_FAILED:   return("Risk could not be calculated");
      case REJECT_BELOW_MIN_LOT: return("Stop too far for this account size");
      case REJECT_OPEN_RISK:     return("Too much risk already open");
      case REJECT_USD_RISK:      return("Too much risk on the US dollar");
      case REJECT_DAILY_BUDGET:  return("Could pass today's loss limit");
     }
   return("Refused");
  }

string ResultText(const ENUM_EXEC_RESULT result)
  {
   switch(result)
     {
      case EXEC_OPENED:      return("Trade opened");
      case EXEC_PENDING:     return("Sent; waiting for the broker");
      case EXEC_BUSY:        return("Not sent: still starting, or closing trades");
      case EXEC_NOT_ALLOWED: return("Not sent: trading is not allowed");
      case EXEC_BAD_PRICE:   return("Not sent: stop too close, or no price");
      case EXEC_RISK_REJECT: return("Not sent: outside your risk limits");
      case EXEC_REJECTED:    return("Refused by the broker");
     }
   return("Unknown result");
  }

class CAssistant
  {
private:
   CRiskManager      m_risk;
   CExecution        m_exec;
   CJournal          m_journal;
   SAssistantSettings m_set;
   double            m_commission;
   bool              m_closeAll;
   bool              m_limitTold;
   string            m_message;
   int               m_count;
   SWatched          m_watch[WATCH_MAX];

   void              Tell(const string type, const string symbol, const string text)
     {
      m_message = (symbol == "" ? "" : symbol + ": ") + text;
      m_journal.Write(type, symbol, text);
      if(MQLInfoInteger(MQL_TESTER) != 0)
         return;
      Alert("Risk assistant: " + m_message);
      if(m_set.push && !SendNotification("Risk assistant: " + m_message))
         m_journal.Write("ERROR", "", "phone notification failed; check Tools > Options > Notifications");
     }

   int               Slot(const ulong ticket)
     {
      for(int i = 0; i < m_count; i++)
         if(m_watch[i].ticket == ticket)
            return(i);
      if(m_count >= WATCH_MAX)
         return(-1);
      ZeroMemory(m_watch[m_count]);
      m_watch[m_count].ticket = ticket;
      m_count++;
      return(m_count - 1);
     }

   // Loss at the stop measured from entry, or -1 if it cannot be calculated.
   // Uses the position that is currently selected.
   double            SelectedRisk()
     {
      double profit = 0.0;
      double volume = PositionGetDouble(POSITION_VOLUME);
      bool isBuy = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
      if(!OrderCalcProfit(isBuy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, PositionGetString(POSITION_SYMBOL), volume,
                          PositionGetDouble(POSITION_PRICE_OPEN), PositionGetDouble(POSITION_SL), profit))
         return(-1.0);
      return(MathMax(0.0, -profit + volume * m_commission));
     }

   // closing: everything is being closed already, so only watch
   void              WatchPositions(const bool closing)
     {
      SRiskView view;
      m_risk.View(view);
      if(!view.started)
         return;                       // account not loaded yet
      double allowed = AccountInfoDouble(ACCOUNT_EQUITY) * view.riskPct / 100.0;
      ulong now = ClockMs();
      for(int i = 0; i < m_count; i++)
         m_watch[i].present = false;

      for(int i = PositionsTotal() - 1; i >= 0; i--)
        {
         ulong ticket = PositionGetTicket(i);
         int w = ticket == 0 ? -1 : Slot(ticket);
         if(w < 0)
            continue;
         m_watch[w].present = true;
         string symbol = PositionGetString(POSITION_SYMBOL);
         if(PositionGetDouble(POSITION_SL) > 0.0)
           {
            m_watch[w].noStop = false;
            double risk = SelectedRisk();
            if(risk <= allowed * SIZE_TOLERANCE)
               m_watch[w].sizeTold = false;
            else
               if(!m_watch[w].sizeTold)
                 {
                  m_watch[w].sizeTold = true;
                  Tell("TOO_LARGE", symbol, "risks " + DoubleToString(risk, 2) + ", your limit is " +
                       DoubleToString(allowed, 2));
                 }
            continue;
           }
         if(!m_watch[w].noStop)
           {
            m_watch[w].noStop = true;
            m_watch[w].since = now;
            m_watch[w].nextTry = 0;
            Tell("NO_STOP", symbol, m_set.enforce ? "no stop-loss; closing in " +
                 IntegerToString(m_set.graceSeconds) + " seconds unless you add one" :
                 "no stop-loss; please add one");
           }
         if(m_set.enforce && !closing && now - m_watch[w].since >= (ulong)m_set.graceSeconds * 1000 &&
            now >= m_watch[w].nextTry && m_exec.CanTrade())
           {
            m_watch[w].nextTry = now + STOP_RETRY_MS;
            bool sent = m_exec.Close(ticket, "no stop-loss");
            Tell("NO_STOP", symbol, sent ? "closed, it had no stop-loss" : "has no stop-loss and could not be closed");
           }
        }

      int kept = 0;
      for(int i = 0; i < m_count; i++)
         if(m_watch[i].present)
            m_watch[kept++] = m_watch[i];
      m_count = kept;
     }

public:
   bool              Init(const SRiskLimits &limits, const SAssistantSettings &settings, const long magic,
                          const double commission, const long resetCode, const int slippagePoints)
     {
      m_set = settings;
      m_commission = commission;
      m_closeAll = false;
      m_limitTold = false;
      m_message = "";
      m_count = 0;
      if(settings.graceSeconds < 10 || settings.targetR < 0.0)
         return(false);
      if(!m_risk.Init(limits, magic, commission, resetCode))
         return(false);
      m_journal.Setup(m_risk.JournalFile());
      m_exec.Init(magic, (uint)slippagePoints, m_risk.JournalFile());
      m_exec.WatchWholeAccount();
      return(true);
     }

   void              Shutdown()
     {
      m_risk.Shutdown();
     }

   // Call on every tick and timer event
   void              Process()
     {
      m_risk.Update();
      bool hit = m_risk.FlattenRequired();
      if(hit && !m_limitTold)
         Tell("LIMIT", "", m_set.enforce ? "loss limit reached; closing every trade" :
              "loss limit reached; stop trading (warnings only, nothing was closed)");
      m_limitTold = hit;
      bool closing = (hit && m_set.enforce) || m_closeAll;
      m_exec.Process(closing, hit ? "risk limit" : "close all");
      m_closeAll = false;           // the execution code carries on until flat
      WatchPositions(closing);
     }

   // What placing a trade with this stop would do. A stop below the price means buy.
   string            Plan(const string symbol, const double stop, STradePlan &plan)
     {
      ZeroMemory(plan);
      MqlTick tick;
      if(!SymbolInfoTick(symbol, tick) || tick.bid <= 0.0)
         return("No price");
      if(stop >= tick.bid && stop <= tick.ask)
         return("Move the stop away from the price");
      plan.isBuy = stop < tick.bid;
      double price = plan.isBuy ? tick.ask : tick.bid;
      if(m_set.targetR > 0.0)
         plan.target = price + (price - stop) * m_set.targetR;
      ENUM_RISK_REJECT reject = m_risk.CheckEntry(symbol, plan.isBuy, price, stop, plan.lots, plan.risk);
      plan.ok = (reject == REJECT_NONE);
      return(RejectText(reject));
     }

   ENUM_EXEC_RESULT  Place(const string symbol, const double stop, const bool expectBuy)
     {
      m_risk.Update();
      STradePlan plan;
      string why = Plan(symbol, stop, plan);
      if(!plan.ok || plan.isBuy != expectBuy)
        {
         m_message = "Not sent: " + (plan.ok ? "price crossed your stop" : why);
         return(EXEC_RISK_REJECT);
        }
      ENUM_EXEC_RESULT result = m_exec.Open(m_risk, symbol, plan.isBuy, stop, plan.target, "assistant");
      m_message = ResultText(result);
      return(result);
     }

   void              CloseAll()
     {
      m_closeAll = true;
      m_message = "Closing every trade";
     }

   void              View(SRiskView &view)
     {
      m_risk.View(view);
     }

   bool              CanTrade()
     {
      return(m_exec.CanTrade());
     }

   string            Message()
     {
      return(m_message);
     }
  };

#endif
