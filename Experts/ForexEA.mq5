//+------------------------------------------------------------------+
//| ForexEA.mq5                                                      |
//| Phase 1: enforces the risk limits and closes this EA's own       |
//| positions when one is hit. It has no strategy yet. The only way  |
//| to open a trade is the test command below, on demo accounts.     |
//+------------------------------------------------------------------+
#property version "0.2"

#include "../Include/ForexEA/Config.mqh"
#include "../Include/ForexEA/Execution.mqh"

CRiskManager g_risk;
CExecution   g_exec;
string       g_testName;

int OnInit()
  {
   SRiskLimits limits;
   if(!LoadLimits(limits))
     {
      Print("Invalid inputs: check the risk limits, commission and slippage");
      return(INIT_PARAMETERS_INCORRECT);
     }
   if(!g_risk.Init(limits, InpMagic, InpCommissionPerLot, InpHaltResetCode))
      return(INIT_FAILED);
   g_exec.Init(InpMagic, (uint)InpMaxSlippagePoints, g_risk.JournalFile());
   g_testName = "ForexEA_TEST_" + IntegerToString(InpMagic);
   if(!EventSetTimer(1))
      return(INIT_FAILED);
   return(INIT_SUCCEEDED);
  }

void OnDeinit(const int reason)
  {
   EventKillTimer();
   g_risk.Shutdown();
  }

// Demo only: a terminal global variable named ForexEA_TEST_<magic> opens one
// trade on this chart's symbol. Its value is the stop distance in points:
// 200 buys, -200 sells.
void TestCommand()
  {
   if(!GlobalVariableCheck(g_testName))
      return;
   double value = GlobalVariableGet(g_testName);
   if(!GlobalVariableDel(g_testName))   // removed first, so it can never fire twice
      return;
   if(AccountInfoInteger(ACCOUNT_TRADE_MODE) != ACCOUNT_TRADE_MODE_DEMO)
     {
      Print("Test trades are allowed on demo accounts only");
      return;
     }
   MqlTick tick;
   if(value == 0.0 || !SymbolInfoTick(_Symbol, tick))
      return;
   bool isBuy = value > 0.0;
   double stop = (isBuy ? tick.ask : tick.bid) - value * _Point;
   ENUM_EXEC_RESULT result = g_exec.Open(g_risk, _Symbol, isBuy, stop, 0.0, "test");
   Print("Test trade: " + EnumToString(result));
  }

void Process()
  {
   bool ready = g_risk.Update();
   g_exec.Process(g_risk.FlattenRequired());
   if(ready)
      TestCommand();
  }

void OnTick()
  {
   Process();
  }

void OnTimer()
  {
   Process();
  }
