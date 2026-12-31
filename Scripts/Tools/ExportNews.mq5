// Run once on a chart before backtesting. Writes high-impact news history to
// the shared MT5 folder, where the Strategy Tester can read it.
#property version "1.00"

#include "../../Include/ForexEA/NewsExport.mqh"

input datetime InpFrom = D'2015.01.01';                 // First date
input ENUM_SERVER_CLOCK InpClock = CLOCK_EUROPE;        // Server clock changes (MetaQuotes-Demo: Europe)
input string   InpFile = "ForexEA_news_history.csv";    // File in the common folder

void OnStart()
  {
   // Started from the command line, this runs before MT5 has connected
   for(int i = 0; i < 120 && !IsStopped() && TerminalInfoInteger(TERMINAL_CONNECTED) == 0; i++)
      Sleep(1000);
   Sleep(5000);
   long to = (long)TimeTradeServer() + 14 * 86400;
   if(ExportNews(InpFile, FILE_COMMON, (long)InpFrom, to, true, InpClock))
      Print("News history written to " + InpFile);
   else
      Print("News export FAILED; no usable file was written");
  }
