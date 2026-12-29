// Run once on a chart before backtesting. Writes high-impact news history to
// the shared MT5 folder, where the Strategy Tester can read it.
#property version "1.00"
#property script_show_inputs

#include "../../Include/ForexEA/NewsExport.mqh"

input datetime InpFrom = D'2015.01.01';                 // First date
input string   InpFile = "ForexEA_news_history.csv";    // File in the common folder

void OnStart()
  {
   long to = (long)TimeTradeServer() + 14 * 86400;
   if(ExportNews(InpFile, FILE_COMMON, (long)InpFrom, to, true))
      Print("News history written to " + InpFile);
   else
      Print("News export FAILED; no usable file was written");
  }
