// Backtest report and simulated clock, with the fake account
#include "mql_shim.h"
#include "../../Include/ForexEA/Clock.mqh"
#include "../../Include/ForexEA/TestReport.mqh"

static int checks = 0, failures = 0;
static void Check(bool ok, const char *what) {
  checks++;
  if (!ok) { failures++; printf("FAILED: %s\n", what); }
}
static CTestReport report;   // large, so not on the stack
static string File() { auto &f = mt.files["ForexEA_tests\\run.csv"]; return string(f.begin(), f.end()); }
static bool Has(const string &s) { return File().find(s) != string::npos; }
static void Order(int type, double price, long magic, ulong close = 0) {
  MqlTradeRequest q; MqlTradeResult r;
  q.action = TRADE_ACTION_DEAL; q.type = type; q.price = price; q.magic = magic; q.position = close; q.symbol = "EURUSD"; q.volume = 0.5; q.sl = 1.09;
  OrderSend(q, r);
}

int main() {
  const long DAY = 1767571200;
  mt.now = DAY + 3600; mt.balance = mt.equity = 10000;
  Check(ClockMs() == 1000, "live clock is the PC clock");
  mt.tester = true;
  Check(ClockMs() == (ulong)mt.now * 1000, "tester clock is simulated time");

  report.Init(100);
  report.Update();
  Order(ORDER_TYPE_BUY, 1.1001, 102);             // position 101
  mt.equity = 9950; report.Update();
  mt.equity = 10080; report.Update();
  mt.now += 7200; Order(ORDER_TYPE_SELL, 1.1021, 102, 101);
  mt.equity = 10100; report.Update();
  mt.now = DAY + 86400 + 60; mt.equity = 10050; report.Update();
  Order(ORDER_TYPE_SELL, 1.1000, 101);            // position 102, still open and never seen
  Order(ORDER_TYPE_BUY, 1.1000, 999);             // someone else's
  Check(report.Write("run", "B_x", 10000) == 2, "two own trades");
  Check(Has("TRADE,101,EURUSD,2,1," + std::to_string(DAY + 3600) + "," + std::to_string(DAY + 10800) + ",0.50,100.00,0.00,9950.00,10.0,0.50000,0.00"), "closed trade row");
  Check(Has("TRADE,102,EURUSD,1,-1," + std::to_string(DAY + 86460) + ",0,"), "open trade has no closing time");
  Check(Has(",-1.00,-1.0,0.50000"), "unseen trade is marked");
  Check(Has("DAY," + std::to_string(DAY) + ",9950.00,10100.00,10100.00"), "first day low, high and last");
  Check(Has("DAY," + std::to_string(DAY + 86400) + ",10050.00,10050.00,10050.00"), "second day");
  Check(Has("META,settings,B_x") && Has("META,complete,2"), "settings and end marker");
  for (int i = 0; i <= REPORT_MAX_DAYS; i++) { mt.now += 86400; report.Update(); }
  g_quiet = true;
  Check(report.Write("run", "B_x", 10000) == -1, "refuses to write a cut-off record");
  printf("Report: %d checks, %d failed\n", checks, failures);
  return failures ? 1 : 0;
}
