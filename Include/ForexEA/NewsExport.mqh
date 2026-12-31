//+------------------------------------------------------------------+
//| NewsExport.mqh - writes MT5's economic calendar to a CSV file    |
//| Not covered by the PC tests: the calendar exists only in MT5,    |
//| and not in the Strategy Tester.                                  |
//+------------------------------------------------------------------+
#ifndef FOREXEA_NEWSEXPORT_MQH
#define FOREXEA_NEWSEXPORT_MQH

#include "News.mqh"

#define NEWS_SHORT_RANGE (90 * 86400)

// Gets high-impact releases for one currency. For a long history, asking event
// by event is far quicker than downloading every minor release as well.
bool ReadNews(const string currency, const long from, const long to, MqlCalendarValue &found[])
  {
   ArrayResize(found, 0);
   MqlCalendarEvent events[];
   ResetLastError();
   int total = CalendarEventByCurrency(currency, events);
   if(total <= 0)
     {
      Print("Calendar events failed for " + currency + ", error " + IntegerToString(GetLastError()));
      return(false);
     }
   bool byEvent = (to - from > NEWS_SHORT_RANGE);
   MqlCalendarValue values[];
   if(!byEvent)
     {
      ResetLastError();
      if(!CalendarValueHistory(values, (datetime)from, (datetime)to, NULL, currency) && GetLastError() != 0)
        {
         Print("Calendar request failed for " + currency + ", error " + IntegerToString(GetLastError()));
         return(false);
        }
     }
   for(int e = 0; e < total; e++)
     {
      if(events[e].importance != CALENDAR_IMPORTANCE_HIGH)
         continue;
      if(byEvent)
        {
         bool ok = false;
         for(int attempt = 0; attempt < 3 && !ok && !IsStopped(); attempt++)
           {
            ResetLastError();
            ok = CalendarValueHistoryByEvent(events[e].id, values, (datetime)from, (datetime)to) ||
                 GetLastError() == 0;      // no releases in the range is not a failure
           }
         if(!ok)
           {
            Print("Calendar request failed for " + events[e].name + ", error " + IntegerToString(GetLastError()));
            return(false);
           }
        }
      for(int i = 0; i < ArraySize(values); i++)
        {
         if(values[i].event_id != events[e].id || (long)values[i].time < from || (long)values[i].time > to)
            continue;
         int n = ArraySize(found);
         ArrayResize(found, n + 1, 2000);
         found[n] = values[i];
        }
     }
   return(true);
  }

// Was the hour of `time` the most volatile of 13:00-17:59 that day?
// Returns 1 for yes, 0 for no, -1 without prices.
int WasBusiestHour(const string symbol, const long time)
  {
   long day = time - time % 86400;
   MqlRates rates[];
   if(CopyRates(symbol, PERIOD_H1, (datetime)(day + 13 * 3600), (datetime)(day + 17 * 3600), rates) != 5)
      return(-1);
   int best = 0;
   for(int i = 1; i < 5; i++)
      if(rates[i].high - rates[i].low > rates[best].high - rates[best].low)
         best = i;
   return((long)rates[best].time == time - time % 3600 ? 1 : 0);
  }

// Writes nothing unless every request succeeds. With showCheck, compares US
// payrolls times with EURUSD's busiest hour, which exposes clock errors.
bool ExportNews(const string file, const int commonFlag, const long from, const long to,
                const bool showCheck, const ENUM_SERVER_CLOCK clock = CLOCK_FIXED)
  {
   string currencies[4] = {"USD", "EUR", "GBP", "JPY"};
   long times[];
   string names[];
   int agree = 0, compared = 0;
   long now = (long)TimeTradeServer();
   int count = 0;

   for(int c = 0; c < 4; c++)
     {
      MqlCalendarValue values[];
      if(!ReadNews(currencies[c], from, to, values))
         return(false);
      int n = ArraySize(values);
      ArrayResize(times, count + n);
      ArrayResize(names, count + n);
      for(int i = 0; i < n; i++)
        {
         times[count] = MathMax(from, MathMin(to, PriceClock((long)values[i].time, now, clock)));
         names[count] = currencies[c];
         count++;
         MqlCalendarEvent event;
         if(showCheck && c == 0 && CalendarEventById(values[i].event_id, event) &&
            StringFind(event.name, "Nonfarm Payrolls") == 0 && times[count - 1] < D'2024.01.01')
           {
            int result = WasBusiestHour("EURUSD", times[count - 1]);
            if(result >= 0)
               compared++;
            if(result == 1)
               agree++;
           }
        }
      if(showCheck)
         Print(currencies[c] + ": " + IntegerToString(n) + " high-impact releases");
     }
   if(count == 0 || count > NEWS_MAX)
     {
      Print("Unusable calendar data: " + IntegerToString(count) + " events");
      return(false);
     }

   if(showCheck)
     {
      Print("Clock check: US payrolls match the busiest hour on " + IntegerToString(agree) + " of " +
            IntegerToString(compared) + " days");
      if(compared < 50 || agree * 100 < compared * 70)
        {
         Print("Clock check FAILED: try another server clock setting");
         return(false);
        }
     }
   int h = FileOpen(file, FILE_WRITE | FILE_CSV | FILE_ANSI | commonFlag, ',');
   if(h == INVALID_HANDLE)
      return(false);
   FileWrite(h, IntegerToString(from), IntegerToString(to));
   for(int i = 0; i < count; i++)
      FileWrite(h, IntegerToString(times[i]), names[i]);
   FileClose(h);

   return(true);
  }

#endif
