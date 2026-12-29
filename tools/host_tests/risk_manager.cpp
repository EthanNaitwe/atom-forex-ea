// CRiskManager against a fake account
#include "mql_shim.h"
#include "../../Include/ForexEA/Config.mqh"
#include "../../Include/ForexEA/RiskManager.mqh"

static int checks = 0, failures = 0;
static void Check(bool ok, const char *what) {
  checks++;
  if (!ok) { failures++; printf("FAILED: %s\n", what); }
}
static void Deal(long type, double amount) {
  mt.deals.push_back({(long)mt.deals.size() + 1, type, mt.now, amount});
}
static void Fund(double v) { mt = FakeMt5(); mt.balance = mt.equity = v; Deal(DEAL_TYPE_BALANCE, v); }
static bool Start(CRiskManager &r, long reset = 0) {
  SRiskLimits l;
  return LoadLimits(l) && r.Init(l, 1, 7.0, reset);
}
static int Logged(const string &type) { int n = 0; for (auto &j : mt.journal) n += j == type; return n; }

int main() {
  g_quiet = true;
  double lots, risk;
  const double E = 1.1000;

  { // sizing through the account layer: 50 pips = $500 + $7 per lot
    Fund(10000); CRiskManager r;
    Check(Start(r) && r.Update(), "starts on a funded account");
    Check(r.CheckEntry("EURUSD", true, E, E - 0.0050, lots, risk) == REJECT_NONE, "entry allowed");
    Check(MathAbs(lots - 0.09) < 1e-9 && risk <= 50.0, "0.09 lots within $50");
    Check(r.CheckEntry("USDJPY", true, 150.0, 149.5, lots, risk) == REJECT_NONE && risk <= 50.0 && risk > 45.0, "USDJPY sized in USD");
    Check(r.CheckEntry("EURUSD", true, E, E + 0.0050, lots, risk) == REJECT_BAD_STOP && lots == 0, "stop on wrong side");
    Check(r.CheckEntry("EURUSD", false, E, E - 0.0050, lots, risk) == REJECT_BAD_STOP, "sell stop on wrong side");
    Check(r.CheckEntry("EURUSD", true, E, 0, lots, risk) == REJECT_BAD_STOP, "missing stop");
    mt.positions = {{"EURUSD", 0, 0.09, E, E - 0.0050, E}};
    Check(r.CheckEntry("EURUSD", true, E, E - 0.0050, lots, risk) == REJECT_SYMBOL_BUSY, "one position per symbol");
    Check(r.CheckEntry("GBPUSD", true, 1.3, 1.295, lots, risk) == REJECT_NONE, "second short-USD trade");
    mt.positions.push_back({"GBPUSD", 0, 0.09, 1.3, 1.295, 1.3});
    Check(r.CheckEntry("USDJPY", false, 150, 150.5, lots, risk) == REJECT_USD_RISK, "third short-USD trade");
    Check(r.CheckEntry("USDJPY", true, 150, 149.5, lots, risk) == REJECT_NONE, "long USD offsets");
    mt.positions[0].sl = 0;
    Check(r.CheckEntry("USDJPY", true, 150, 149.5, lots, risk) == REJECT_UNPROTECTED, "position without a stop blocks entries");
  }
  { // small account
    Fund(500); CRiskManager r; Start(r); r.Update();
    Check(r.CheckEntry("EURUSD", true, E, E - 0.0100, lots, risk) == REJECT_BELOW_MIN_LOT, "small account skips");
  }
  { // deposit appears in balance before history
    Fund(10000); CRiskManager r; Start(r); r.Update();
    mt.balance = mt.equity = 20000;
    Check(!r.Update() && r.CheckEntry("EURUSD", true, E, E - 0.005, lots, risk) == REJECT_NOT_READY, "unexplained deposit blocks entries");
    Deal(DEAL_TYPE_BALANCE, 10000);
    Check(r.Update() && !r.FlattenRequired(), "deposit then explained, no false halt");
    mt.balance = mt.equity = 5000; Deal(DEAL_TYPE_BALANCE, -15000);
    Check(r.Update() && !r.FlattenRequired(), "withdrawal causes no halt");
    mt.credit = 1000; mt.equity = 6000; Deal(DEAL_TYPE_CREDIT, 1000);
    Check(r.Update() && !r.FlattenRequired(), "credit is not profit");
    mt.credit = 0; mt.equity = 5000; Deal(DEAL_TYPE_CREDIT, -1000);
    Check(r.Update() && !r.FlattenRequired(), "credit removal is not loss");
  }
  { // balance never explained: protection returns after the timeout
    Fund(10000); CRiskManager r; Start(r); r.Update();
    mt.balance = mt.equity = 9000;
    r.Update(); Check(!r.FlattenRequired(), "waits for history first");
    mt.ticks += 60001;
    Check(!r.Update() && r.FlattenRequired(), "limits apply after the timeout");
    r.Update(); Check(Logged("WARNING") == 1, "warns once");
  }
  { // ordinary trading loss locks the day; restart keeps it
    Fund(10000); CRiskManager r; Start(r); r.Update();
    mt.balance = mt.equity = 9790; Deal(DEAL_TYPE_SELL, -210);
    Check(!r.Update() && r.FlattenRequired(), "2% loss locks");
    CRiskManager r2;
    Check(Start(r2) && r2.FlattenRequired(), "lock survives a restart before the first update");
    r2.Update();
    Check(r2.CheckEntry("EURUSD", true, E, E - 0.005, lots, risk) == REJECT_DAY_LOCKED, "still locked");
    mt.now += 86400; Check(r2.Update(), "unlocked next day");
  }
  { // drawdown halt, restart, reset code
    Fund(10000); CRiskManager r; Start(r); r.Update();
    mt.equity = 9100; r.Update();
    mt.equity = 10000; mt.now += 30 * 86400;
    CRiskManager r2; Start(r2); r2.Update();
    Check(r2.CheckEntry("EURUSD", true, E, E - 0.005, lots, risk) == REJECT_HALTED, "halt survives restart and time");
    CRiskManager r3; Start(r3, 1); Check(r3.Update(), "new reset code restarts trading");
    mt.equity = 9100; r3.Update();
    CRiskManager r4; Start(r4, 1); r4.Update();
    // Not FlattenRequired(): the day lock would also make that true
    Check(r4.CheckEntry("EURUSD", true, E, E - 0.005, lots, risk) == REJECT_HALTED, "a used reset code does not work twice");
  }
  { // manual stop
    Fund(10000); CRiskManager r; Start(r); r.Update();
    mt.globals["ForexEA_STOP_1"] = 1; r.Update();
    Check(r.FlattenRequired(), "manual stop halts");
    CRiskManager r2; Start(r2, 1); r2.Update();
    Check(r2.FlattenRequired(), "reset is refused while the stop is set");
    mt.globals.clear();
    CRiskManager r3; Start(r3, 2); Check(r3.Update(), "reset works once the stop is removed");
  }
  { // damaged files
    Fund(10000); CRiskManager r; Start(r); r.Update();
    mt.equity = 9100; r.Update();
    const string base = "ForexEA_state_Fake-Demo_555_1";
    mt.files[base + "_a.bin"].resize(10);
    CRiskManager r2; Check(Start(r2) && r2.FlattenRequired(), "second copy is used");
    mt.files[base + "_b.bin"][60] ^= 0x7f;
    CRiskManager r3; Check(!Start(r3), "refuses to start when both copies are damaged");
  }
  { // environment checks
    Fund(10000); mt.marginMode = 0; CRiskManager r; Check(!Start(r), "netting account refused");
    Fund(10000); CRiskManager r2; Start(r2); r2.Update(); mt.connected = false;
    Check(!r2.Update() && r2.CheckEntry("EURUSD", true, E, E - 0.005, lots, risk) == REJECT_NOT_READY, "no entries while disconnected");
    Fund(10000); mt.tester = true; CRiskManager r3; Start(r3); r3.Update();
    int saved = 0; for (auto &f : mt.files) saved += f.first.find("state") != string::npos;
    Check(saved == 0, "backtests leave no saved state");
  }
  printf("RiskManager: %d checks, %d failed\n", checks, failures);
  return failures ? 1 : 0;
}
