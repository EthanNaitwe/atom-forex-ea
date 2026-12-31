//+------------------------------------------------------------------+
//| Filters.mqh - reasons not to enter right now                     |
//+------------------------------------------------------------------+
#ifndef FOREXEA_FILTERS_MQH
#define FOREXEA_FILTERS_MQH

#include "News.mqh"

enum ENUM_FILTER
  {
   FILTER_PASS = 0,
   FILTER_STALE_QUOTE,
   FILTER_SPREAD,
   FILTER_ROLLOVER,
   FILTER_WEEKEND,
   FILTER_NEWS,
   FILTER_NEWS_UNKNOWN
  };

struct SFilterParams
  {
   int               rolloverHour;        // server time
   int               rolloverMinutes;     // blocked either side of it
   int               fridayLastHour;      // no entries from this hour on Friday
   int               maxQuoteAge;         // seconds
   bool              useNews;
   int               newsMinutes;         // blocked either side of an event
  };

bool FiltersValid(const SFilterParams &p)
  {
   return(p.rolloverHour >= 0 && p.rolloverHour <= 23 &&
          p.rolloverMinutes >= 0 && p.rolloverMinutes <= 360 &&
          p.fridayLastHour >= 0 && p.fridayLastHour <= 24 &&
          p.maxQuoteAge > 0 && p.newsMinutes >= 0 && p.newsMinutes <= 1440);
  }

// 0 = Sunday ... 6 = Saturday
int WeekDay(const long t)
  {
   return((int)((t / 86400 + 4) % 7));
  }

bool InRollover(const long t, const int hour, const int minutes)
  {
   int distance = (int)MathAbs((double)((t % 86400) / 60 - hour * 60));
   if(distance > 720)
      distance = 1440 - distance;         // across midnight
   return(distance < minutes);
  }

bool WeekendBlocked(const long t, const int fridayLastHour)
  {
   int day = WeekDay(t);
   return(day == 0 || day == 6 || (day == 5 && (t % 86400) / 3600 >= fridayLastHour));
  }

// Is `previous` the bar directly before `current`? A weekend gap is normal, and
// so is a holiday next to a weekend on daily bars.
bool BarGapOk(const long previous, const long current, const int periodSeconds)
  {
   long gap = current - previous;
   if(gap == periodSeconds)
      return(true);
   if(periodSeconds == 86400)
      return(gap > 0 && gap <= 5 * 86400);
   return(gap > 0 && WeekDay(previous) == 5 && gap <= 3 * 86400 + periodSeconds);
  }

class CFilters
  {
private:
   SFilterParams     m_p;

public:
   void              Setup(const SFilterParams &p)
     {
      m_p = p;
     }

   ENUM_FILTER       Check(CNews &news, const string symbol, const int maxSpreadPoints)
     {
      long now = (long)TimeTradeServer();   // keeps running when quotes stop
      MqlTick tick;
      if(!SymbolInfoTick(symbol, tick) || tick.bid <= 0.0 || tick.ask < tick.bid ||
         now - (long)tick.time > m_p.maxQuoteAge)
         return(FILTER_STALE_QUOTE);
      if(WeekendBlocked(now, m_p.fridayLastHour))
         return(FILTER_WEEKEND);
      if(InRollover(now, m_p.rolloverHour, m_p.rolloverMinutes))
         return(FILTER_ROLLOVER);
      if(m_p.useNews)
        {
         ENUM_NEWS_CHECK result = news.Check(SymbolInfoString(symbol, SYMBOL_CURRENCY_BASE),
                                             SymbolInfoString(symbol, SYMBOL_CURRENCY_PROFIT),
                                             now, m_p.newsMinutes);
         if(result == NEWS_UNKNOWN)
            return(FILTER_NEWS_UNKNOWN);
         if(result == NEWS_NEARBY)
            return(FILTER_NEWS);
        }
      if((tick.ask - tick.bid) / SymbolInfoDouble(symbol, SYMBOL_POINT) > maxSpreadPoints + 0.01)
         return(FILTER_SPREAD);
      return(FILTER_PASS);
     }
  };

#endif
