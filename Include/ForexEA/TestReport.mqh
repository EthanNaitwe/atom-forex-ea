//+------------------------------------------------------------------+
//| TestReport.mqh - Strategy Tester only: writes every trade and a  |
//| daily equity record to the shared MT5 folder. tools/backtest     |
//| adds costs and does the analysis.                                |
//|                                                                  |
//| Lines: META,key,value                                            |
//|        TRADE,position,symbol,strategy,direction,opened,closed,   |
//|              lots,net,commission,entry equity,spread,point value,|
//|              swap                                                |
//|        DAY,day start,lowest,highest,last equity                  |
//| net includes swap and the commission the tester charged. Spread  |
//| is in points at entry, -1 if not seen. closed is 0 if the trade  |
//| was still open at the end.                                       |
//+------------------------------------------------------------------+
#ifndef FOREXEA_TESTREPORT_MQH
#define FOREXEA_TESTREPORT_MQH

#define REPORT_MAX_TRADES 20000
#define REPORT_MAX_DAYS   6000

struct SReportTrade
  {
   long              position;
   long              magic;
   long              opened;
   long              closed;
   int               direction;
   double            lots;
   double            net;
   double            commission;
   double            equity;
   double            spread;
   double            pointValue;
   double            swap;
  };

struct SReportDay
  {
   long              start;
   double            low;
   double            high;
   double            last;
  };

class CTestReport
  {
private:
   long              m_magic;
   bool              m_overflow;
   int               m_seen;                          // positions noticed while open
   long              m_seenId[REPORT_MAX_TRADES];
   double            m_seenEquity[REPORT_MAX_TRADES];
   double            m_seenSpread[REPORT_MAX_TRADES];
   int               m_trades;
   SReportTrade      m_trade[REPORT_MAX_TRADES];
   string            m_symbol[REPORT_MAX_TRADES];
   int               m_days;
   SReportDay        m_day[REPORT_MAX_DAYS];

   bool              Own(const long magic)
     {
      return(magic >= m_magic && magic < m_magic + 10);
     }

   // Newest first: a position is looked up soon after it was added
   int               FindSeen(const long id)
     {
      for(int i = m_seen - 1; i >= 0; i--)
         if(m_seenId[i] == id)
            return(i);
      return(-1);
     }

   int               FindTrade(const long id)
     {
      for(int i = m_trades - 1; i >= 0; i--)
         if(m_trade[i].position == id)
            return(i);
      return(-1);
     }

   // Money made or lost when the price moves one point
   double            PointValue(const string symbol, const double lots, const double price)
     {
      double profit = 0.0;
      double point = SymbolInfoDouble(symbol, SYMBOL_POINT);
      if(!OrderCalcProfit(ORDER_TYPE_BUY, symbol, lots, price, price + point * 100.0, profit))
         return(-1.0);
      return(profit / 100.0);
     }

   bool              Collect()
     {
      m_trades = 0;
      if(!HistorySelect(0, (datetime)(TimeCurrent() + 86400)))
         return(false);
      int count = HistoryDealsTotal();
      for(int i = 0; i < count; i++)
        {
         ulong deal = HistoryDealGetTicket(i);
         long type = HistoryDealGetInteger(deal, DEAL_TYPE);
         if(type != DEAL_TYPE_BUY && type != DEAL_TYPE_SELL)
            continue;
         long id = HistoryDealGetInteger(deal, DEAL_POSITION_ID);
         int t;
         if(HistoryDealGetInteger(deal, DEAL_ENTRY) == DEAL_ENTRY_IN)
           {
            if(!Own(HistoryDealGetInteger(deal, DEAL_MAGIC)))
               continue;
            if(m_trades >= REPORT_MAX_TRADES)
               return(false);
            t = m_trades++;
            m_symbol[t] = HistoryDealGetString(deal, DEAL_SYMBOL);
            m_trade[t].position = id;
            m_trade[t].magic = HistoryDealGetInteger(deal, DEAL_MAGIC);
            m_trade[t].opened = (long)HistoryDealGetInteger(deal, DEAL_TIME);
            m_trade[t].closed = 0;
            m_trade[t].direction = (type == DEAL_TYPE_BUY ? 1 : -1);
            m_trade[t].lots = HistoryDealGetDouble(deal, DEAL_VOLUME);
            m_trade[t].net = 0.0;
            m_trade[t].commission = 0.0;
            m_trade[t].swap = 0.0;
            m_trade[t].pointValue = PointValue(m_symbol[t], m_trade[t].lots,
                                               HistoryDealGetDouble(deal, DEAL_PRICE));
            int seen = FindSeen(id);
            m_trade[t].equity = seen < 0 ? -1.0 : m_seenEquity[seen];
            m_trade[t].spread = seen < 0 ? -1.0 : m_seenSpread[seen];
           }
         else
           {
            t = FindTrade(id);
            if(t < 0)
               continue;
            m_trade[t].closed = (long)HistoryDealGetInteger(deal, DEAL_TIME);
           }
         double charged = HistoryDealGetDouble(deal, DEAL_COMMISSION) + HistoryDealGetDouble(deal, DEAL_FEE);
         m_trade[t].commission += charged;
         m_trade[t].swap += HistoryDealGetDouble(deal, DEAL_SWAP);
         m_trade[t].net += HistoryDealGetDouble(deal, DEAL_PROFIT) + HistoryDealGetDouble(deal, DEAL_SWAP) + charged;
        }
      return(true);
     }

   void              Line(const int h, const string text)
     {
      FileWriteString(h, text + "\r\n");
     }

public:
   void              Init(const long magic)
     {
      m_magic = magic;
      m_overflow = false;
      m_seen = 0;
      m_trades = 0;
      m_days = 0;
     }

   // Call after everything else in each event
   void              Update()
     {
      double equity = AccountInfoDouble(ACCOUNT_EQUITY);
      long now = (long)TimeCurrent();
      long start = now - now % 86400;
      if(m_days == 0 || m_day[m_days - 1].start != start)
        {
         if(m_days >= REPORT_MAX_DAYS)
           {
            m_overflow = true;
            return;
           }
         m_day[m_days].start = start;
         m_day[m_days].low = equity;
         m_day[m_days].high = equity;
         m_days++;
        }
      int d = m_days - 1;
      m_day[d].low = MathMin(m_day[d].low, equity);
      m_day[d].high = MathMax(m_day[d].high, equity);
      m_day[d].last = equity;

      for(int i = PositionsTotal() - 1; i >= 0; i--)
        {
         ulong ticket = PositionGetTicket(i);
         if(ticket == 0 || FindOpen((long)ticket))
            continue;
         if(m_seen >= REPORT_MAX_TRADES)
           {
            m_overflow = true;
            return;
           }
         string symbol = PositionGetString(POSITION_SYMBOL);
         MqlTick tick;
         m_seenId[m_seen] = (long)ticket;
         m_seenEquity[m_seen] = equity;
         m_seenSpread[m_seen] = SymbolInfoTick(symbol, tick) ?
                                (tick.ask - tick.bid) / SymbolInfoDouble(symbol, SYMBOL_POINT) : -1.0;
         m_seen++;
        }
     }

   bool              FindOpen(const long ticket)
     {
      return(FindSeen(ticket) >= 0);
     }

   // Returns the number of trades written, or -1 if there is no complete file
   int               Write(const string name, const string settings, const double startBalance)
     {
      if(m_overflow || !Collect())
        {
         Print("Test report not written: too many trades or days, or no history");
         return(-1);
        }
      int h = FileOpen("ForexEA_tests\\" + name + ".csv", FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_COMMON);
      if(h == INVALID_HANDLE)
        {
         Print("Test report file could not be opened, error " + IntegerToString(GetLastError()));
         return(-1);
        }
      Line(h, "META,format,1");
      Line(h, "META,settings," + settings);
      Line(h, "META,start_balance," + DoubleToString(startBalance, 2));
      for(int i = 0; i < m_trades; i++)
         Line(h, "TRADE," + IntegerToString(m_trade[i].position) + "," + m_symbol[i] + "," +
              IntegerToString(m_trade[i].magic - m_magic) + "," + IntegerToString(m_trade[i].direction) + "," +
              IntegerToString(m_trade[i].opened) + "," + IntegerToString(m_trade[i].closed) + "," +
              DoubleToString(m_trade[i].lots, 2) + "," + DoubleToString(m_trade[i].net, 2) + "," +
              DoubleToString(m_trade[i].commission, 2) + "," + DoubleToString(m_trade[i].equity, 2) + "," +
              DoubleToString(m_trade[i].spread, 1) + "," + DoubleToString(m_trade[i].pointValue, 5) + "," +
              DoubleToString(m_trade[i].swap, 2));
      for(int i = 0; i < m_days; i++)
         Line(h, "DAY," + IntegerToString(m_day[i].start) + "," + DoubleToString(m_day[i].low, 2) + "," +
              DoubleToString(m_day[i].high, 2) + "," + DoubleToString(m_day[i].last, 2));
      Line(h, "META,complete," + IntegerToString(m_trades));
      FileClose(h);
      return(m_trades);
     }
  };

#endif
