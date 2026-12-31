//+------------------------------------------------------------------+
//| RiskManager.mqh - connects the risk rules to the MT5 account     |
//|                                                                  |
//| Call Update() on every tick and timer event, then:               |
//|  - if FlattenRequired(), close this EA's positions and keep      |
//|    retrying until none are left;                                 |
//|  - call CheckEntry() immediately before each order. It sees only |
//|    positions MT5 already reports, so the execution code must     |
//|    wait for one order to appear before asking about the next.    |
//+------------------------------------------------------------------+
#ifndef FOREXEA_RISKMANAGER_MQH
#define FOREXEA_RISKMANAGER_MQH

#include "RiskMath.mqh"
#include "State.mqh"
#include "Journal.mqh"
#include "Clock.mqh"

#define UNSETTLED_TIMEOUT_MS 60000
#define ROUTINE_SAVE_MS      60000

// Where the account stands against its limits. Losses are positive percentages.
struct SRiskView
  {
   bool              started;
   double            dayLoss;
   double            weekLoss;
   double            drawdown;
   double            riskPct;          // per trade, after any throttle
   bool              dayLocked;
   bool              weekLocked;
   int               haltReason;
  };

class CRiskManager
  {
private:
   SRiskLimits       m_limits;
   SRiskState        m_state;
   CStateStore       m_store;
   CJournal          m_journal;
   double            m_commission;
   long              m_login;
   long              m_resetCode;
   string            m_stopName;
   string            m_journalFile;
   bool              m_persist;
   bool              m_started;       // m_state holds real values
   bool              m_settled;       // last Update() fully explained the balance
   bool              m_scanDeals;     // force a history scan
   bool              m_warned;
   bool              m_unsettledNow;
   ulong             m_unsettledSince;
   ulong             m_lastSave;

   void              Save()
     {
      m_lastSave = ClockMs();
      if(m_persist && !m_store.Save(m_state))
         m_journal.Write("ERROR", "", "risk state could not be saved");
     }

   // Adds up deals after the last processed one. `total` is their effect on
   // balance; `flow` is the part that is deposits and withdrawals.
   bool              ReadDeals(double &total, double &flow, long &lastTicket, long &lastTime)
     {
      total = 0.0;
      flow = 0.0;
      long from = lastTime > 86400 ? lastTime - 86400 : 0;
      if(!HistorySelect((datetime)from, (datetime)(TimeCurrent() + 86400)))
         return(false);
      long after = lastTicket;
      int count = HistoryDealsTotal();
      for(int i = 0; i < count; i++)
        {
         ulong ticket = HistoryDealGetTicket(i);
         if(ticket == 0)
            return(false);
         if((long)ticket <= after)
            continue;
         long type = HistoryDealGetInteger(ticket, DEAL_TYPE);
         lastTicket = MathMax(lastTicket, (long)ticket);
         lastTime = MathMax(lastTime, (long)HistoryDealGetInteger(ticket, DEAL_TIME));
         if(type == DEAL_TYPE_CREDIT)
            continue;                 // changes credit, not balance
         double amount = HistoryDealGetDouble(ticket, DEAL_PROFIT) +
                         HistoryDealGetDouble(ticket, DEAL_SWAP) +
                         HistoryDealGetDouble(ticket, DEAL_COMMISSION) +
                         HistoryDealGetDouble(ticket, DEAL_FEE);
         total += amount;
         if(type == DEAL_TYPE_BALANCE || type == DEAL_TYPE_BONUS)
            flow += amount;
        }
      return(true);
     }

   // Equity can show a deposit before the deal history does. Only when the
   // deals explain the new balance is it safe to tell deposits from profit.
   bool              Settle(const double balance, const double credit, double &flow)
     {
      flow = 0.0;
      if(!m_scanDeals && balance == m_state.lastBalance && credit == m_state.lastCredit)
         return(true);
      double total = 0.0;
      long ticket = m_state.lastDealTicket;
      long time = m_state.lastDealTime;
      if(!ReadDeals(total, flow, ticket, time))
         return(false);
      if(MathAbs(m_state.lastBalance + total - balance) > 0.011)
         return(false);
      flow += credit - m_state.lastCredit;
      m_state.lastDealTicket = ticket;
      m_state.lastDealTime = time;
      m_state.lastBalance = balance;
      m_state.lastCredit = credit;
      m_scanDeals = false;
      return(true);
     }

   // First run: the state starts from the current account
   bool              TryStart(const double equity, const double balance, const double credit)
     {
      double total = 0.0, flow = 0.0;
      long ticket = 0, time = 0;
      bool complete = ReadDeals(total, flow, ticket, time) && MathAbs(total - balance) <= 0.011;
      if(!complete && !TimedOut())
         return(false);
      if(!complete)
         m_journal.Write("WARNING", "", "account history is incomplete; starting from current balance");
      StateStart(m_state, (long)TimeCurrent(), equity);
      m_state.lastBalance = balance;
      m_state.lastCredit = credit;
      m_state.lastDealTicket = ticket;
      m_state.lastDealTime = time;
      m_state.resetCode = m_resetCode;
      m_started = true;
      m_scanDeals = false;
      m_journal.Write("START", "", "new risk state, equity " + DoubleToString(equity, 2));
      Save();
      return(true);
     }

   bool              TimedOut()
     {
      if(!m_unsettledNow)
        {
         m_unsettledNow = true;
         m_unsettledSince = ClockMs();
         return(false);
        }
      return(ClockMs() - m_unsettledSince >= UNSETTLED_TIMEOUT_MS);
     }

   void              Report(const int events, const double equity)
     {
      string at = "equity " + DoubleToString(equity, 2);
      if((events & EVENT_NEW_WEEK) != 0)
         m_journal.Write("NEW_WEEK", "", at);
      if((events & EVENT_NEW_DAY) != 0)
         m_journal.Write("NEW_DAY", "", at);
      if((events & EVENT_DAY_LOCK) != 0)
         m_journal.Write("DAY_LOCK", "", at);
      if((events & EVENT_WEEK_LOCK) != 0)
         m_journal.Write("WEEK_LOCK", "", at);
      if((events & EVENT_THROTTLE_ON) != 0)
         m_journal.Write("THROTTLE_ON", "", at);
      if((events & EVENT_THROTTLE_OFF) != 0)
         m_journal.Write("THROTTLE_OFF", "", at);
      if((events & EVENT_HALT) != 0)
         m_journal.Write("HALT", "", "drawdown limit, " + at);
     }

   // Loss in account currency when price moves from `from` to `stop`; negative is profit
   bool              LossAtStop(const string symbol, const bool isBuy, const double volume,
                                const double from, const double stop, double &loss)
     {
      double profit = 0.0;
      if(!OrderCalcProfit(isBuy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, symbol, volume, from, stop, profit))
         return(false);
      loss = -profit;
      return(MathIsValidNumber(loss));
     }

   // Counts every position on the account, not only this EA's
   ENUM_RISK_REJECT  ReadExposure(const string newSymbol, SExposure &e)
     {
      e.riskFromEntry = 0.0;
      e.riskFromNow = 0.0;
      e.netUsdRisk = 0.0;
      int count = PositionsTotal();
      for(int i = 0; i < count; i++)
        {
         if(PositionGetTicket(i) == 0)
            return(REJECT_CALC_FAILED);
         string symbol = PositionGetString(POSITION_SYMBOL);
         if(symbol == newSymbol)
            return(REJECT_SYMBOL_BUSY);
         double stop = PositionGetDouble(POSITION_SL);
         if(stop <= 0.0)
            return(REJECT_UNPROTECTED);
         bool isBuy = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
         double volume = PositionGetDouble(POSITION_VOLUME);
         double fromEntry = 0.0, fromNow = 0.0;
         if(!LossAtStop(symbol, isBuy, volume, PositionGetDouble(POSITION_PRICE_OPEN), stop, fromEntry) ||
            !LossAtStop(symbol, isBuy, volume, PositionGetDouble(POSITION_PRICE_CURRENT), stop, fromNow))
            return(REJECT_CALC_FAILED);
         // A stop beyond entry locks in profit; it does not offset other trades
         fromEntry = MathMax(0.0, fromEntry + volume * m_commission);
         e.riskFromEntry += fromEntry;
         e.riskFromNow += MathMax(0.0, fromNow + volume * m_commission);
         e.netUsdRisk += UsdSign(symbol, isBuy) * fromEntry;
        }
      return(REJECT_NONE);
     }

   int               UsdSign(const string symbol, const bool isBuy)
     {
      if(SymbolInfoString(symbol, SYMBOL_CURRENCY_BASE) == "USD")
         return(isBuy ? 1 : -1);
      if(SymbolInfoString(symbol, SYMBOL_CURRENCY_PROFIT) == "USD")
         return(isBuy ? -1 : 1);
      return(0);
     }

public:
   // Returns false when it is not safe to run at all
   bool              Init(const SRiskLimits &limits, const long magic,
                          const double commissionPerLot, const long resetCode)
     {
      m_limits = limits;
      m_commission = commissionPerLot;
      m_resetCode = resetCode;
      m_login = AccountInfoInteger(ACCOUNT_LOGIN);
      m_persist = (MQLInfoInteger(MQL_TESTER) == 0);   // each backtest starts clean
      m_started = false;
      m_settled = false;
      m_scanDeals = true;
      m_warned = false;
      m_unsettledNow = false;
      m_unsettledSince = 0;
      m_lastSave = 0;
      ZeroMemory(m_state);

      string id = AccountInfoString(ACCOUNT_SERVER) + "_" + IntegerToString(m_login) +
                  "_" + IntegerToString(magic);
      m_stopName = "ForexEA_STOP_" + IntegerToString(magic);
      m_journalFile = "ForexEA_journal_" + id + ".csv";
      m_journal.Setup(m_journalFile);
      m_store.Setup("ForexEA_state_" + id, m_login);

      if(m_login == 0)
        {
         m_journal.Write("ERROR", "", "not logged in to an account");
         return(false);
        }
      if(!LimitsValid(m_limits))
        {
         m_journal.Write("ERROR", "", "risk limits are invalid");
         return(false);
        }
      if(AccountInfoInteger(ACCOUNT_MARGIN_MODE) != ACCOUNT_MARGIN_MODE_RETAIL_HEDGING)
        {
         m_journal.Write("ERROR", "", "a hedging account is required");
         return(false);
        }
      if(!m_persist)
         return(true);

      ENUM_STATE_LOAD result = m_store.Load(m_state);
      if(result == STATE_CORRUPT)
        {
         m_journal.Write("ERROR", "", "saved risk state is damaged; check it before trading");
         return(false);
        }
      m_started = (result == STATE_LOADED);
      if(m_started)
         m_journal.Write("RESUME", "", "peak equity " + DoubleToString(m_state.peakEquity, 2) +
                         ", halt " + IntegerToString(m_state.haltReason));
      return(true);
     }

   // Returns true when entries may be considered
   bool              Update()
     {
      m_settled = false;
      if(AccountInfoInteger(ACCOUNT_LOGIN) != m_login)
         return(false);
      if(MQLInfoInteger(MQL_TESTER) == 0 && TerminalInfoInteger(TERMINAL_CONNECTED) == 0)
         return(false);

      double balance = AccountInfoDouble(ACCOUNT_BALANCE);
      double credit = AccountInfoDouble(ACCOUNT_CREDIT);
      double equity = AccountInfoDouble(ACCOUNT_EQUITY);
      if(balance != AccountInfoDouble(ACCOUNT_BALANCE) || credit != AccountInfoDouble(ACCOUNT_CREDIT))
         return(false);               // changed while reading; try again next time
      if(!MathIsValidNumber(equity) || TimeCurrent() <= 0)
         return(false);

      if(!m_started && (equity <= 0.0 || !TryStart(equity, balance, credit)))
         return(false);

      // The manual stop works even while the balance is unexplained
      bool changed = false;
      if(GlobalVariableCheck(m_stopName))
        {
         if(m_state.haltReason == HALT_NONE)
           {
            m_state.haltReason = HALT_MANUAL;
            m_journal.Write("HALT", "", "manual stop");
            Save();
           }
        }

      double flow = 0.0;
      bool settled = Settle(balance, credit, flow);
      if(settled)
        {
         m_unsettledNow = false;
         m_warned = false;
         if(flow != 0.0)
           {
            ApplyCashFlow(m_state, equity, flow);
            m_journal.Write("CASH_FLOW", "", DoubleToString(flow, 2));
            changed = true;
           }
         if(m_resetCode != m_state.resetCode)
           {
            m_state.resetCode = m_resetCode;
            changed = true;
            if(m_state.haltReason != HALT_NONE && !GlobalVariableCheck(m_stopName))
              {
               ClearHalt(m_state, equity);
               m_journal.Write("HALT_CLEARED", "", "equity " + DoubleToString(equity, 2));
              }
           }
        }
      else
        {
         if(!TimedOut())
            return(false);
         if(!m_warned)
           {
            m_warned = true;
            m_journal.Write("WARNING", "", "balance change not explained by deal history; entries blocked");
           }
        }

      int events = RiskStep(m_state, m_limits, (long)TimeCurrent(), equity, settled);
      Report(events, equity);
      if(changed || events != 0 || ClockMs() - m_lastSave >= ROUTINE_SAVE_MS)
         Save();
      m_settled = settled;
      return(settled && !MustFlatten(m_state));
     }

   string            JournalFile()
     {
      return(m_journalFile);
     }

   void              View(SRiskView &v)
     {
      double equity = AccountInfoDouble(ACCOUNT_EQUITY);
      v.started = m_started;
      v.dayLoss = m_started ? LossPct(m_state.dayStartEquity, equity) : 0.0;
      v.weekLoss = m_started ? LossPct(m_state.weekStartEquity, equity) : 0.0;
      v.drawdown = m_started ? LossPct(m_state.peakEquity, equity) : 0.0;
      v.riskPct = RiskPctNow(m_state, m_limits);
      v.dayLocked = m_state.dayLocked != 0;
      v.weekLocked = m_state.weekLocked != 0;
      v.haltReason = m_state.haltReason;
     }

   bool              FlattenRequired()
     {
      return(m_started && MustFlatten(m_state));
     }

   // Approves or rejects a trade. On approval, sets the volume and the money at risk.
   ENUM_RISK_REJECT  CheckEntry(const string symbol, const bool isBuy, const double entry,
                                const double stop, double &lots, double &riskMoney)
     {
      lots = 0.0;
      riskMoney = 0.0;
      if(!m_started || !m_settled)
         return(REJECT_NOT_READY);
      if(m_state.haltReason != HALT_NONE)
         return(REJECT_HALTED);
      if(m_state.weekLocked != 0)
         return(REJECT_WEEK_LOCKED);
      if(m_state.dayLocked != 0)
         return(REJECT_DAY_LOCKED);
      if(!IsPositive(entry) || !IsPositive(stop) || (isBuy ? stop >= entry : stop <= entry))
         return(REJECT_BAD_STOP);

      SExposure exposure;
      ENUM_RISK_REJECT reject = ReadExposure(symbol, exposure);
      if(reject != REJECT_NONE)
         return(reject);

      double lossPerLot = 0.0;
      if(!LossAtStop(symbol, isBuy, 1.0, entry, stop, lossPerLot) || lossPerLot <= 0.0)
         return(REJECT_CALC_FAILED);
      lossPerLot += m_commission;

      double equity = AccountInfoDouble(ACCOUNT_EQUITY);
      double volume = LotsForRisk(equity * RiskPctNow(m_state, m_limits) / 100.0, lossPerLot,
                                  SymbolInfoDouble(symbol, SYMBOL_VOLUME_MIN),
                                  SymbolInfoDouble(symbol, SYMBOL_VOLUME_MAX),
                                  SymbolInfoDouble(symbol, SYMBOL_VOLUME_STEP));
      if(volume <= 0.0)
         return(REJECT_BELOW_MIN_LOT);

      double risk = volume * lossPerLot;
      reject = CheckExposure(m_state, m_limits, exposure, equity, risk, UsdSign(symbol, isBuy));
      if(reject != REJECT_NONE)
         return(reject);
      lots = NormalizeDouble(volume, 8);
      riskMoney = risk;
      return(REJECT_NONE);
     }

   void              Shutdown()
     {
      if(m_started)
         Save();
     }
  };

#endif
