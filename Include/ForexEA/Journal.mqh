//+------------------------------------------------------------------+
//| Journal.mqh - appends events to a CSV and the Experts log        |
//+------------------------------------------------------------------+
#ifndef FOREXEA_JOURNAL_MQH
#define FOREXEA_JOURNAL_MQH

class CJournal
  {
private:
   string            m_file;

public:
   void              Setup(const string file)
     {
      m_file = file;
     }

   void              Write(const string type, const string symbol, const string detail)
     {
      if(MQLInfoInteger(MQL_OPTIMIZATION) != 0)
         return;                       // hundreds of test runs: no journal
      Print(type + " " + symbol + " " + detail);
      int h = FileOpen(m_file, FILE_READ | FILE_WRITE | FILE_CSV | FILE_ANSI, ',');
      if(h == INVALID_HANDLE)
        {
         Print("Journal file could not be opened");
         return;
        }
      FileSeek(h, 0, SEEK_END);
      FileWrite(h, TimeToString(TimeCurrent(), TIME_DATE | TIME_SECONDS), type, symbol, detail);
      FileClose(h);
     }
  };

#endif
