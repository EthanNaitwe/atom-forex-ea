//+------------------------------------------------------------------+
//| News.mqh - high-impact news times, read from a CSV file          |
//| Backtests read an exported history file. Live trading reads a    |
//| file the EA refreshes itself, so both use the same code.         |
//| Format: first line from,to - then one time,currency per line.    |
//| Times are broker server time in seconds.                         |
//+------------------------------------------------------------------+
#ifndef FOREXEA_NEWS_MQH
#define FOREXEA_NEWS_MQH

#define NEWS_MAX 30000

enum ENUM_NEWS_CHECK
  {
   NEWS_CLEAR,
   NEWS_NEARBY,
   NEWS_UNKNOWN      // no data for this time: treat as unsafe
  };

// Which clock changes the broker's server follows
enum ENUM_SERVER_CLOCK
  {
   CLOCK_FIXED,      // none
   CLOCK_EUROPE,     // last Sunday of March to last Sunday of October
   CLOCK_US          // second Sunday of March to first Sunday of November
  };

// Midnight at the start of a date, in seconds
long DateSeconds(const int year, const int month, const int day)
  {
   long y = month <= 2 ? year - 1 : year;           // years start in March here
   long m = month <= 2 ? month + 9 : month - 3;
   long days = 365 * y + y / 4 - y / 100 + y / 400 + (153 * m + 2) / 5 + day - 1 - 719468;
   return(days * 86400);
  }

// First Sunday on or after a date
long SundayFrom(const int year, const int month, const int day)
  {
   long t = DateSeconds(year, month, day);
   long weekDay = (t / 86400 + 4) % 7;              // 0 = Sunday
   return(t + (7 - weekDay) % 7 * 86400);
  }

bool SummerTime(const long t, const ENUM_SERVER_CLOCK clock)
  {
   if(clock == CLOCK_FIXED)
      return(false);
   int year = 1970 + (int)(t / 31556952);           // right except within a day of New Year
   if(clock == CLOCK_EUROPE)
      return(t >= SundayFrom(year, 3, 25) && t < SundayFrom(year, 10, 25));
   return(t >= SundayFrom(year, 3, 8) && t < SundayFrom(year, 11, 1));
  }

// MT5 gives every calendar date with today's clock offset, while prices keep the
// offset of their own day. Returns the calendar time on the price clock.
long PriceClock(const long t, const long now, const ENUM_SERVER_CLOCK clock)
  {
   return(t + ((SummerTime(t, clock) ? 1 : 0) - (SummerTime(now, clock) ? 1 : 0)) * 3600);
  }

class CNews
  {
private:
   long              m_from;
   long              m_to;
   int               m_count;
   long              m_time[NEWS_MAX];
   string            m_currency[NEWS_MAX];

public:
                     CNews()
     {
      Clear();
     }

   void              Clear()
     {
      m_from = 0;
      m_to = 0;
      m_count = 0;
     }

   int               Count()
     {
      return(m_count);
     }

   // commonFlag is FILE_COMMON or 0. On any problem the data is left empty.
   bool              Load(const string file, const int commonFlag)
     {
      Clear();
      int h = FileOpen(file, FILE_READ | FILE_SHARE_READ | FILE_CSV | FILE_ANSI | commonFlag, ',');
      if(h == INVALID_HANDLE)
         return(false);
      long from = StringToInteger(FileReadString(h));
      long to = StringToInteger(FileReadString(h));
      bool ok = (from > 0 && to > from);
      while(ok && !FileIsEnding(h))
        {
         long time = StringToInteger(FileReadString(h));
         string currency = FileReadString(h);
         if(time == 0 && currency == "")
            continue;                      // trailing blank line
         if(time < from || time > to || StringLen(currency) != 3 || m_count >= NEWS_MAX)
           {
            ok = false;
            break;
           }
         m_time[m_count] = time;
         m_currency[m_count] = currency;
         m_count++;
        }
      FileClose(h);
      if(!ok || m_count == 0)
        {
         Clear();
         return(false);
        }
      m_from = from;
      m_to = to;
      return(true);
     }

   ENUM_NEWS_CHECK   Check(const string base, const string quote, const long now, const int minutes)
     {
      long window = minutes * 60;
      if(m_count == 0 || now - window < m_from || now + window > m_to)
         return(NEWS_UNKNOWN);
      for(int i = 0; i < m_count; i++)
        {
         if(m_time[i] >= now - window && m_time[i] <= now + window &&
            (m_currency[i] == base || m_currency[i] == quote))
            return(NEWS_NEARBY);
        }
      return(NEWS_CLEAR);
     }
  };

#endif
