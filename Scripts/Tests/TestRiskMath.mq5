// Drag onto any chart; results appear in the Experts tab. Places no orders.
#property version "1.00"

#include "../../Include/ForexEA/Tests/RiskMathTests.mqh"

void OnStart()
  {
   RunRiskMathTests();
  }
