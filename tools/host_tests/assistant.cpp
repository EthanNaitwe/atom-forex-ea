// The risk assistant with a fake broker: warnings, protection and placing trades
#include "mql_shim.h"
#include "../../Include/ForexEA/RiskConfig.mqh"
#include "../../Include/ForexEA/Assistant.mqh"

static int checks = 0, failures = 0;
static void Check(bool ok, const char *what) {
  checks++;
  if (!ok) { failures++; printf("FAILED: %s\n", what); }
}
static int Logged(const string &type) { int n = 0; for (auto &j : mt.journal) n += j == type; return n; }

static void Begin(CAssistant &a, bool enforce, double targetR = 2.0) {
  mt = FakeMt5(); g_alerts.clear();
  mt.balance = mt.equity = 10000;
  mt.deals.push_back({1, DEAL_TYPE_BALANCE, mt.now, 10000});
  SRiskLimits l; SAssistantSettings s{enforce, 120, targetR, false};
  Check(LoadLimits(l) && a.Init(l, s, 50, 7.0, 0, 20), "starts");
}
static void Step(CAssistant &a, int seconds = 1) { mt.ticks += seconds * 1000; mt.now += seconds; a.Process(); }
static void Ready(CAssistant &a, bool enforce, double targetR = 2.0) { Begin(a, enforce, targetR); Step(a); Step(a, 31); }
// A trade opened by hand: no magic number
static ulong Manual(double volume, double stop, const string &symbol = "EURUSD") {
  mt.positions.push_back({symbol, POSITION_TYPE_BUY, volume, 1.1001, stop, 1.1000, 0, ++mt.nextTicket, 0, mt.now});
  return mt.nextTicket;
}

int main() {
  g_quiet = true;
  STradePlan p;
  // --- planning and placing
  { CAssistant a; Ready(a, false);
    Check(a.Plan("EURUSD", 1.0950, p) == "OK" && p.ok && p.isBuy && std::fabs(p.lots - 0.09) < 1e-9 && p.risk <= 50, "stop below the price plans a sized buy");
    Check(std::fabs(p.target - 1.1103) < 1e-9, "target is twice the risk");
    a.Plan("EURUSD", 1.1050, p); Check(p.ok && !p.isBuy && std::fabs(p.target - 1.0900) < 1e-9, "stop above the price plans a sell");
    Check(a.Plan("EURUSD", 1.10005, p) != "OK" && !p.ok, "stop inside the spread is refused");
    Check(a.Plan("EURUSD", 0.9, p) == "Stop too far for this account size" && !p.ok, "never rounds up to the minimum lot");
    Check(mt.sends == 0, "planning sends nothing");
    Check(a.Place("EURUSD", 1.0950, false) == EXEC_RISK_REJECT && mt.sends == 0, "no trade if the direction changed since the click");
    Check(a.Place("EURUSD", 1.0950, true) == EXEC_OPENED && mt.positions.size() == 1, "places the trade");
    Check(mt.positions[0].sl == 1.0950 && std::fabs(mt.positions[0].tp - 1.1103) < 1e-9 && mt.positions[0].magic == 50, "with stop, target and its own number");
    Step(a); Check(a.Place("EURUSD", 1.0950, true) == EXEC_RISK_REJECT && mt.sends == 1, "no second trade on the symbol");
    Check(g_alerts.empty(), "a correct trade raises no warning"); }
  { CAssistant a; Ready(a, false, 0); a.Plan("EURUSD", 1.0950, p); Check(p.target == 0, "target can be off"); }
  { CAssistant a; Begin(a, true); Step(a); Check(a.Place("EURUSD", 1.0950, true) == EXEC_BUSY && mt.sends == 0, "waits after a start"); }
  { CAssistant a; Ready(a, true); mt.tradeAllowed = false; Check(!a.CanTrade() && a.Place("EURUSD", 1.0950, true) == EXEC_NOT_ALLOWED, "Algo Trading off"); }

  // --- missing stop
  { CAssistant a; Ready(a, true); Manual(0.05, 0); Step(a);
    Check(g_alerts.size() == 1 && Logged("NO_STOP") == 1, "warns about a missing stop");
    Step(a, 118); Check(mt.positions.size() == 1 && g_alerts.size() == 1, "waits for the grace period and warns once");
    Step(a, 2); Check(mt.positions.empty() && mt.sends == 1, "then closes a manual trade"); }
  { CAssistant a; Ready(a, true); Manual(0.05, 0); Step(a, 1); Step(a, 100); mt.positions[0].sl = 1.0950; Step(a, 60);
    Check(mt.positions.size() == 1, "adding a stop in time keeps the trade");
    mt.positions[0].sl = 0; Step(a, 1); Step(a, 100); Check(mt.positions.size() == 1, "removing it later starts a new grace period");
    Step(a, 30); Check(mt.positions.empty(), "which also ends in a close"); }
  { CAssistant a; Ready(a, true); Manual(0.05, 0); Step(a); mt.replies = {{TRADE_RETCODE_REJECT, false}}; Step(a, 121);
    Check(mt.positions.size() == 1 && mt.sends == 1, "a refused close leaves the trade");
    Step(a, 5); Check(mt.sends == 1, "waits before trying again"); Step(a, 6); Check(mt.positions.empty(), "then tries again"); }
  { CAssistant a; Ready(a, true); Manual(0.05, 0); Step(a); mt.tradeAllowed = false; Step(a, 200); Check(mt.sends == 0, "does not spam orders while trading is off");
    mt.tradeAllowed = true; Step(a); Check(mt.positions.empty(), "acts once trading is back"); }

  // --- too large
  { CAssistant a; Ready(a, true); Manual(0.09, 1.0951); Step(a); Check(Logged("TOO_LARGE") == 0, "a trade within the limit is fine");
    Manual(0.50, 1.2900, "GBPUSD"); mt.positions[1].open = mt.positions[1].current = 1.3000; Step(a); Step(a);
    Check(Logged("TOO_LARGE") == 1 && mt.positions.size() == 2, "an oversized trade is reported once and not closed");
    mt.positions[1].sl = 1.3001; Step(a); mt.positions[1].sl = 1.2900; Step(a); Check(Logged("TOO_LARGE") == 2, "reported again if it grows back"); }

  // --- loss limits
  { CAssistant a; Ready(a, true); Manual(0.05, 1.0900); Manual(0.05, 0, "GBPUSD"); Step(a); mt.equity = 9790; Step(a);
    Check(mt.positions.empty() && mt.sends == 2 && Logged("LIMIT") == 1, "daily limit closes every trade once, whoever opened it");
    mt.equity = mt.balance; Step(a); Manual(0.05, 1.0900); Step(a, 3); Check(mt.positions.empty(), "a trade opened while locked is closed");
    Check(a.Plan("EURUSD", 1.0950, p) == "Daily loss limit reached", "and new ones are refused");
    SRiskView v; a.View(v); Check(v.dayLocked && !v.weekLocked && v.haltReason == HALT_NONE, "status shows the daily lock"); }
  { CAssistant a; Ready(a, false); Manual(0.05, 1.0900); Manual(0.05, 0, "GBPUSD"); Step(a); Step(a, 500); mt.equity = 9000; Step(a); Step(a, 60);
    Check(mt.positions.size() == 2 && mt.sends == 0, "warnings only: nothing is ever closed");
    Check(Logged("NO_STOP") == 1 && Logged("LIMIT") == 1 && Logged("TOO_LARGE") == 1 && g_alerts.size() == 3, "but each problem is reported once, including a trade too large for the halved allowance");
    Check(a.Place("USDJPY", 1.0950, true) == EXEC_RISK_REJECT && mt.sends == 0, "and its own trades are still refused"); }

  // --- close all
  { CAssistant a; Ready(a, false); Manual(0.05, 1.0900); Manual(0.05, 0, "GBPUSD"); Step(a); a.CloseAll();
    Check(mt.sends == 0, "close all acts on the next event"); mt.replies = {{TRADE_RETCODE_REJECT, false}}; Step(a);
    Check(mt.positions.size() == 1, "one close refused"); Step(a, 3); Check(mt.positions.empty(), "keeps going until flat");
    Step(a); Manual(0.05, 1.0900); Step(a, 5); Check(mt.positions.size() == 1, "then leaves new trades alone"); }

  // --- the trading EA must still leave other people's trades alone
  { mt = FakeMt5(); mt.balance = mt.equity = 10000; mt.deals.push_back({1, DEAL_TYPE_BALANCE, mt.now, 10000});
    CExecution e; e.Init(1, 20, "j"); Manual(0.05, 0); mt.ticks += 31000; e.Process(true); e.Process(false);
    Check(mt.positions.size() == 1 && mt.sends == 0 && !e.Close(mt.nextTicket, "x"), "ForexEA cannot close a manual trade"); }
  // phone failures are logged
  { CAssistant a; Begin(a, true); SRiskLimits l; LoadLimits(l); SAssistantSettings s{false, 120, 2, true}; a.Init(l, s, 50, 7, 0, 20); Step(a); g_pushOk = false; Manual(0.05, 0); Step(a);
    Check(Logged("ERROR") == 1, "failed phone notification is logged"); g_pushOk = true; }
  { CAssistant a; mt = FakeMt5(); SRiskLimits l; LoadLimits(l); SAssistantSettings s{true, 5, 2, false}; Check(!a.Init(l, s, 50, 7, 0, 20), "too short a grace period is refused"); }
  printf("Assistant: %d checks, %d failed\n", checks, failures);
  return failures ? 1 : 0;
}
