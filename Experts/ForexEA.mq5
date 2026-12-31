//+------------------------------------------------------------------+
//| ForexEA.mq5                                                      |
//| Attach to ONE chart; it trades all configured symbols itself.    |
//| By default it only logs signals. Set InpSignalsOnly to false to  |
//| let it trade, on demo until the plan's gates have passed.        |
//+------------------------------------------------------------------+
#property version "1.00"

#include "../Include/ForexEA/Config.mqh"
#include "../Include/ForexEA/StrategyRunner.mqh"
#include "../Include/ForexEA/NewsExport.mqh"
#include "../Include/ForexEA/TestReport.mqh"

#define NEWS_LIVE_FILE "ForexEA_news_live.csv"

CRiskManager g_risk;
CExecution   g_exec;
CStrategyRunner g_runner;
CFilters     g_filters;
CNews        g_news;
string       g_testName;
ulong        g_nextNews = 0;
CTestReport  g_report;              // backtests only
bool         g_reporting = false;
double       g_startBalance = 0.0;

// Symbols 4 to 8 are loaded only if the daily strategy is on, or still has a
// position there to manage. An empty name leaves the slot unused.
bool SetDailySymbol(const int slot, const string symbol, const int maxSpread)
  {
   if(symbol == "" || (!InpUseDaily && g_exec.FindPosition(symbol, STRATEGY_DAILY) == 0))
      return(true);
   return(g_runner.SetSymbol(slot, symbol, maxSpread, InpBreakoutBars, InpDailyBars));
  }

int OnInit()
  {
   SRiskLimits limits;
   SStrategyParams params;
   SFilterParams filters;
   if(!LoadLimits(limits) || !LoadParams(params) || !LoadFilters(filters))
     {
      Print("Invalid inputs: check the risk, strategy and filter settings");
      return(INIT_PARAMETERS_INCORRECT);
     }
   if(!g_risk.Init(limits, InpMagic, InpCommissionPerLot, InpHaltResetCode))
      return(INIT_FAILED);
   g_exec.Init(InpMagic, (uint)InpMaxSlippagePoints, g_risk.JournalFile());
   g_filters.Setup(filters);
   g_runner.Setup(params, InpSignalsOnly, g_risk.JournalFile());
   g_runner.Enable(STRATEGY_BREAKOUT, InpUseBreakout);
   g_runner.Enable(STRATEGY_PULLBACK, InpUsePullback);
   g_runner.Enable(STRATEGY_REVERSION, InpUseReversion);
   g_runner.Enable(STRATEGY_DAILY, InpUseDaily);
   if(!g_runner.SetSymbol(0, InpSymbol1, InpMaxSpread1, InpBreakoutBars, InpDailyBars) ||
      !g_runner.SetSymbol(1, InpSymbol2, InpMaxSpread2, InpBreakoutBars, InpDailyBars) ||
      !g_runner.SetSymbol(2, InpSymbol3, InpMaxSpread3, InpBreakoutBars, InpDailyBars) ||
      !SetDailySymbol(3, InpSymbol4, InpMaxSpread4) || !SetDailySymbol(4, InpSymbol5, InpMaxSpread5) ||
      !SetDailySymbol(5, InpSymbol6, InpMaxSpread6) || !SetDailySymbol(6, InpSymbol7, InpMaxSpread7) ||
      !SetDailySymbol(7, InpSymbol8, InpMaxSpread8))
     {
      Print("A symbol could not be set up: check the names match your broker's");
      return(INIT_FAILED);
     }
   if(InpUseNews && MQLInfoInteger(MQL_TESTER) != 0 && !g_news.Load(InpNewsHistoryFile, FILE_COMMON))
     {
      Print("No news history: run Scripts/Tools/ExportNews first, or turn the news filter off");
      return(INIT_FAILED);
     }
   g_nextNews = 0;
   g_testName = "ForexEA_TEST_" + IntegerToString(InpMagic);
   g_reporting = (MQLInfoInteger(MQL_TESTER) != 0 && InpTestLabel != "");
   g_startBalance = AccountInfoDouble(ACCOUNT_BALANCE);
   if(g_reporting)
      g_report.Init(InpMagic);
   // The tester really simulates every timer event; once a second would mean
   // hundreds of millions of calls in a long test
   if(!EventSetTimer(MQLInfoInteger(MQL_TESTER) != 0 ? 60 : 1))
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

// Live only: refresh the calendar every 6 hours, or every minute after a failure.
// Old data stays in use meanwhile; once it runs out, entries are blocked.
void RefreshNews()
  {
   if(!InpUseNews || MQLInfoInteger(MQL_TESTER) != 0 || GetTickCount64() < g_nextNews ||
      TerminalInfoInteger(TERMINAL_CONNECTED) == 0)
      return;
   long now = (long)TimeTradeServer();
   bool ok = ExportNews(NEWS_LIVE_FILE, 0, now - 2 * 86400, now + 14 * 86400, false) &&
             g_news.Load(NEWS_LIVE_FILE, 0);
   g_nextNews = GetTickCount64() + (ok ? 6 * 3600 * 1000 : 60 * 1000);
  }

bool WeekendCloseDue()
  {
   return(InpCloseForWeekend && WeekendBlocked((long)TimeCurrent(), InpFridayCloseHour));
  }

void Process()
  {
   bool ready = g_risk.Update();
   bool limitHit = g_risk.FlattenRequired();
   g_exec.Process(limitHit || WeekendCloseDue(), limitHit ? "risk limit" : "weekend");
   RefreshNews();
   g_runner.Process(g_risk, g_exec, g_filters, g_news, ready);
   if(ready)
      TestCommand();
   if(g_reporting)
      g_report.Update();
  }

// The settings that vary between runs; also makes each file name unique
string SettingsText()
  {
   string text = "";
   if(InpUseBreakout)
      text += "A_" + IntegerToString(InpBreakoutBars) + "_" + DoubleToString(InpBreakoutStopAtr, 2);
   if(InpUsePullback)
      text += (text == "" ? "" : "-") + "B_" + DoubleToString(InpPullbackRsi, 1) + "_" +
              DoubleToString(InpPullbackStopAtr, 2) + "_" + DoubleToString(InpPullbackTargetR, 2);
   if(InpUseReversion)
      text += (text == "" ? "" : "-") + "C_" + DoubleToString(InpReversionMaxAdx, 1) + "_" +
              DoubleToString(InpReversionStopAtr, 2) + "_" + IntegerToString(InpReversionMaxBars);
   if(InpUseDaily)
      text += (text == "" ? "" : "-") + "D_" + IntegerToString(InpDailyBars) + "_" + DoubleToString(InpDailyStopAtr, 2);
   return(text);
  }

// Called by the Strategy Tester at the end of each run
double OnTester()
  {
   if(!g_reporting)
      return(0.0);
   // Several strategies together would make a very long file name
   string suffix = StringLen(SettingsText()) <= 24 ? SettingsText() : "run";
   return((double)g_report.Write(InpTestLabel + "__" + suffix, SettingsText(), g_startBalance));
  }

void OnTick()
  {
   Process();
  }

void OnTimer()
  {
   Process();
  }
