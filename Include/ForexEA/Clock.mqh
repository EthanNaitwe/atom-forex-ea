//+------------------------------------------------------------------+
//| Clock.mqh - milliseconds for timeouts                            |
//| In the Strategy Tester this follows simulated time, so timeouts  |
//| do not depend on how fast the PC runs the test.                  |
//+------------------------------------------------------------------+
#ifndef FOREXEA_CLOCK_MQH
#define FOREXEA_CLOCK_MQH

ulong ClockMs()
  {
   if(MQLInfoInteger(MQL_TESTER) != 0)
      return((ulong)TimeCurrent() * 1000);
   return(GetTickCount64());
  }

#endif
