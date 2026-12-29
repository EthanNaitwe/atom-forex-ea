//+------------------------------------------------------------------+
//| NewsExport.mqh - writes MT5's economic calendar to a CSV file    |
//| Not covered by the PC tests: the calendar exists only in MT5,    |
//| and not in the Strategy Tester.                                  |
//+------------------------------------------------------------------+
#ifndef FOREXEA_NEWSEXPORT_MQH
#define FOREXEA_NEWSEXPORT_MQH

#include "News.mqh"

#define NEWS_CHUNK_SECONDS (90 * 86400)

// Writes nothing unless every request succeeds. With showCheck, prints the
// hours at which US payrolls appear, which exposes clock-change errors.
bool ExportNews(const string file, const int commonFlag, const long from, const long to,
                const bool showCheck)
  {
   string currencies[4] = {"USD", "EUR", "GBP", "JPY"};
   long times[];
   string names[];
   int hours[24];
   ArrayInitialize(hours, 0);
   int count = 0;

   for(int c = 0; c < 4; c++)
     {
      int before = count;
      for(long start = from; start < to; start += NEWS_CHUNK_SECONDS)
        {
         long end = MathMin(start + NEWS_CHUNK_SECONDS - 1, to);
         MqlCalendarValue values[];
         ResetLastError();
         if(!CalendarValueHistory(values, (datetime)start, (datetime)end, NULL, currencies[c]) &&
            GetLastError() != 0)
           {
            Print("Calendar request failed for " + currencies[c] + ", error " + IntegerToString(GetLastError()));
            return(false);
           }
         for(int i = 0; i < ArraySize(values); i++)
           {
            MqlCalendarEvent event;
            if(!CalendarEventById(values[i].event_id, event))
               return(false);
            if(event.importance != CALENDAR_IMPORTANCE_HIGH)
               continue;
            long time = (long)values[i].time;
            if(time < from || time > to)
               continue;
            ArrayResize(times, count + 1, 2000);
            ArrayResize(names, count + 1, 2000);
            times[count] = time;
            names[count] = currencies[c];
            count++;
            if(c == 0 && StringFind(event.name, "Nonfarm Payrolls") == 0)
               hours[(int)((time / 3600) % 24)]++;
           }
        }
      if(showCheck)
         Print(currencies[c] + ": " + IntegerToString(count - before) + " high-impact events");
     }
   if(count == 0 || count > NEWS_MAX)
     {
      Print("Unusable calendar data: " + IntegerToString(count) + " events");
      return(false);
     }

   int h = FileOpen(file, FILE_WRITE | FILE_CSV | FILE_ANSI | commonFlag, ',');
   if(h == INVALID_HANDLE)
      return(false);
   FileWrite(h, IntegerToString(from), IntegerToString(to));
   for(int i = 0; i < count; i++)
      FileWrite(h, IntegerToString(times[i]), names[i]);
   FileClose(h);

   if(showCheck)
      for(int i = 0; i < 24; i++)
         if(hours[i] > 0)
            Print("US payrolls at " + IntegerToString(i) + ":xx server time: " + IntegerToString(hours[i]));
   return(true);
  }

#endif
