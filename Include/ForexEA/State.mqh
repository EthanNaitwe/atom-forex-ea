//+------------------------------------------------------------------+
//| State.mqh - saves risk state so a restart cannot clear a halt    |
//| Two identical copies are written one after the other. A crash    |
//| during a write can damage only one of them.                      |
//+------------------------------------------------------------------+
#ifndef FOREXEA_STATE_MQH
#define FOREXEA_STATE_MQH

#include "RiskMath.mqh"

#define STATE_VERSION 1

enum ENUM_STATE_LOAD
  {
   STATE_LOADED,
   STATE_MISSING,   // no file: first run
   STATE_CORRUPT    // files exist but none is usable: do not trade
  };

class CStateStore
  {
private:
   string            m_base;
   long              m_login;

   string            FileName(const int copy)
     {
      return(m_base + (copy == 0 ? "_a.bin" : "_b.bin"));
     }

   bool              ReadCopy(const int copy, SRiskState &s)
     {
      int h = FileOpen(FileName(copy), FILE_READ | FILE_BIN);
      if(h == INVALID_HANDLE)
         return(false);
      bool ok = (FileReadStruct(h, s) == sizeof(SRiskState));
      FileClose(h);
      return(ok && StateValid(s, STATE_VERSION, m_login));
     }

   bool              WriteCopy(const int copy, const SRiskState &s)
     {
      int h = FileOpen(FileName(copy), FILE_WRITE | FILE_BIN);
      if(h == INVALID_HANDLE)
         return(false);
      bool ok = (FileWriteStruct(h, s) == sizeof(SRiskState));
      FileFlush(h);
      FileClose(h);
      return(ok);
     }

public:
   void              Setup(const string base, const long login)
     {
      m_base = base;
      m_login = login;
     }

   ENUM_STATE_LOAD   Load(SRiskState &s)
     {
      if(!FileIsExist(FileName(0)) && !FileIsExist(FileName(1)))
         return(STATE_MISSING);
      SRiskState a, b;
      bool okA = ReadCopy(0, a);
      bool okB = ReadCopy(1, b);
      if(!okA && !okB)
         return(STATE_CORRUPT);
      if(okA && (!okB || a.sequence >= b.sequence))
         s = a;
      else
         s = b;
      return(STATE_LOADED);
     }

   bool              Save(SRiskState &s)
     {
      s.version = STATE_VERSION;
      s.login = m_login;
      s.sequence++;
      s.checksum = StateChecksum(s);
      bool okA = WriteCopy(0, s);
      bool okB = WriteCopy(1, s);
      return(okA && okB);
     }
  };

#endif
