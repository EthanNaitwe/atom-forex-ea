//+------------------------------------------------------------------+
//| TestAssistant.mq5 - Strategy Tester only. Opens trades the way a |
//| person would and checks that the assistant handles them.         |
//| Run: python tools/backtest/run_mt5.py assistant                  |
//+------------------------------------------------------------------+
#property version "1.00"

#include "../../Include/ForexEA/RiskConfig.mqh"
#include "../../Include/ForexEA/Assistant.mqh"

CAssistant g_assistant;
int  g_step = 0, g_checks = 0, g_failures = 0;
long g_since = 0;

void Check(const bool ok, const string what)
  {
   g_checks++;
   if(!ok)
      g_failures++;
   Print((ok ? "ok: " : "FAILED: ") + what);
  }

bool ManualBuy(const double lots, const double stop)
  {
   MqlTradeRequest request;
   MqlTradeResult result;
   ZeroMemory(request);
   ZeroMemory(result);
   request.action = TRADE_ACTION_DEAL;
   request.symbol = _Symbol;
   request.volume = lots;
   request.type = ORDER_TYPE_BUY;
   request.price = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   request.sl = stop;
   request.deviation = 50;
   long modes = SymbolInfoInteger(_Symbol, SYMBOL_FILLING_MODE);
   request.type_filling = (modes & SYMBOL_FILLING_FOK) != 0 ? ORDER_FILLING_FOK :
                          (modes & SYMBOL_FILLING_IOC) != 0 ? ORDER_FILLING_IOC : ORDER_FILLING_RETURN;
   return(OrderSend(request, result) && result.retcode == TRADE_RETCODE_DONE);
  }

void Next()
  {
   g_step++;
   g_since = (long)TimeCurrent();
  }

int OnInit()
  {
   if(MQLInfoInteger(MQL_TESTER) == 0)
     {
      Print("Strategy Tester only");
      return(INIT_FAILED);
     }
   SRiskLimits limits;
   SAssistantSettings settings;
   settings.enforce = true;
   settings.graceSeconds = 120;
   settings.targetR = 2.0;
   settings.push = false;
   if(!LoadLimits(limits) || !g_assistant.Init(limits, settings, 20261240, InpCommissionPerLot, 0, InpMaxSlippagePoints))
      return(INIT_FAILED);
   return(EventSetTimer(10) ? INIT_SUCCEEDED : INIT_FAILED);
  }

void Run()
  {
   g_assistant.Process();
   long waited = (long)TimeCurrent() - g_since;
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   if((long)TimeCurrent() % 86400 < 2 * 3600 && g_step == 0)
      return;                          // the first quiet hours after midnight
   SRiskView view;
   g_assistant.View(view);
   switch(g_step)
     {
      case 0:
         Check(ManualBuy(0.1, 0.0), "a manual trade without a stop opens");
         Next();
         break;
      case 1:
         if(waited >= 60 && waited < 110 && PositionsTotal() != 1)
           {
            Check(false, "it was closed too early");
            Next();
           }
         if(PositionsTotal() == 0 || waited > 300)
           {
            Check(PositionsTotal() == 0 && waited >= 110, "it is closed after the grace period (" + IntegerToString(waited) + " s)");
            Next();
           }
         break;
      case 2:
        {
         STradePlan plan;
         string why = g_assistant.Plan(_Symbol, bid - 500 * _Point, plan);
         Check(plan.ok && plan.isBuy && plan.risk <= AccountInfoDouble(ACCOUNT_EQUITY) * 0.005 + 0.01,
               "a 50-pip stop is sized within 0.5%: " + DoubleToString(plan.lots, 2) + " lots, " + why);
         Check(g_assistant.Place(_Symbol, bid - 500 * _Point, true) == EXEC_OPENED, "the assistant places it");
         bool found = PositionsTotal() == 1 && PositionGetTicket(0) != 0;
         Check(found && PositionGetDouble(POSITION_SL) > 0.0 && PositionGetDouble(POSITION_TP) > 0.0, "with a stop and a target");
         Next();
         break;
        }
      case 3:
         Check(g_assistant.Place(_Symbol, bid - 500 * _Point, true) == EXEC_RISK_REJECT, "a second trade on the symbol is refused");
         g_assistant.CloseAll();
         Next();
         break;
      case 4:
         if(waited < 30)
            break;
         Check(PositionsTotal() == 0, "close all works");
         Check(ManualBuy(10.0, bid - 5000 * _Point), "a reckless manual trade opens");
         Next();
         break;
      case 5:
         if(PositionsTotal() == 0)
           {
            Check(view.dayLocked, "it is closed at the daily loss limit, down " + DoubleToString(view.dayLoss, 2) + "%");
            Check(view.dayLoss < 2.5, "close to the 2% limit");
            Check(ManualBuy(0.1, bid - 500 * _Point), "another manual trade opens while locked");
            Next();
           }
         break;
      case 6:
         if(waited < 60)
            break;
         Check(PositionsTotal() == 0, "and is closed at once");
         Next();
         break;
      case 7:
         if(view.dayLocked || (long)TimeCurrent() % 86400 < 2 * 3600)
            break;
         Check(g_assistant.Place(_Symbol, bid - 500 * _Point, true) == EXEC_OPENED, "trading resumes the next day");
         Next();
         break;
     }
  }

void OnTick()
  {
   Run();
  }

void OnTimer()
  {
   Run();
  }

double OnTester()
  {
   Check(g_step == 8, "every step was reached (" + IntegerToString(g_step) + " of 8)");
   Print("AssistantTest: " + IntegerToString(g_checks) + " checks, " + IntegerToString(g_failures) + " failed");
   return(g_failures);
  }
