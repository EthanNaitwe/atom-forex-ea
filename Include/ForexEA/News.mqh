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
      int h = FileOpen(file, FILE_READ | FILE_CSV | FILE_ANSI | commonFlag, ',');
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
