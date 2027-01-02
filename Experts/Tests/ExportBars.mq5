//+------------------------------------------------------------------+
//| ExportBars.mq5 - Strategy Tester only. Writes one market's       |
//| closed 1-minute bars to Common\Files\ForexEA_bars\<symbol>.bin   |
//| for tools/backtest/cr_model.py. Places no orders.                |
//+------------------------------------------------------------------+
#property version "1.00"

#define BARS_PER_READ 2000            // read every 4 hours, which is at most 240

input int InpMarket = 0;              // 0 to 7, in the order below

string NAMES[8] = {"EURUSD", "GBPUSD", "USDJPY", "XAUUSD", "USTEC", "US500", "USTECH100M", "US30"};

struct SBar
  {
   int               time;
   int               spread;
   double            open;
   double            high;
   double            low;
   double            close;
  };

string   g_symbol;
int      g_file = INVALID_HANDLE;
datetime g_next = 0;                  // first bar not yet written
datetime g_block = 0;
long     g_total = 0;

int OnInit()
  {
   if(MQLInfoInteger(MQL_TESTER) == 0 || InpMarket < 0 || InpMarket >= ArraySize(NAMES))
      return(INIT_PARAMETERS_INCORRECT);
   g_symbol = NAMES[InpMarket];
   SymbolSelect(g_symbol, true);
   g_file = FileOpen("ForexEA_bars\\" + g_symbol + ".bin", FILE_WRITE | FILE_BIN | FILE_COMMON);
   return(g_file == INVALID_HANDLE ? INIT_FAILED : INIT_SUCCEEDED);
  }

void WriteBars()
  {
   // By position: a request by date fails where a market has only daily bars
   MqlRates r[];
   int n = CopyRates(g_symbol, PERIOD_M1, 1, BARS_PER_READ, r);
   for(int i = 0; i < n; i++)
     {
      if(r[i].time < g_next)
         continue;
      SBar b;
      b.time = (int)r[i].time;
      b.spread = r[i].spread;
      b.open = r[i].open;
      b.high = r[i].high;
      b.low = r[i].low;
      b.close = r[i].close;
      FileWriteStruct(g_file, b);
      g_total++;
     }
   if(n > 0)
      g_next = MathMax(g_next, r[n - 1].time + 60);
  }

void OnTick()
  {
   datetime block = iTime(_Symbol, PERIOD_H4, 0);
   if(block == g_block)
      return;
   g_block = block;
   WriteBars();
  }

double OnTester()
  {
   WriteBars();
   return((double)g_total);
  }

void OnDeinit(const int reason)
  {
   if(g_file != INVALID_HANDLE)
      FileClose(g_file);
  }
