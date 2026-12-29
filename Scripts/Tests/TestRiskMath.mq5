// Drag onto any chart; results appear in the Experts tab. Places no orders.
#property version "0.1"

#include "../../Include/ForexEA/Tests/RiskMathTests.mqh"

void OnStart()
  {
   RunRiskMathTests();
  }
