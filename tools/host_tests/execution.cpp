// CExecution with a fake broker that can lie, delay and refuse
#include "mql_shim.h"
#include "../../Include/ForexEA/Config.mqh"
#include "../../Include/ForexEA/Execution.mqh"

static int checks = 0, failures = 0;
static void Check(bool ok, const char *what) {
  checks++;
  if (!ok) { failures++; printf("FAILED: %s\n", what); }
}
static int Logged(const string &type) { int n = 0; for (auto &j : mt.journal) n += j == type; return n; }

struct Bot {
  CRiskManager risk;
  CExecution exec;
  void Start() {
    SRiskLimits l;
    Check(LoadLimits(l) && risk.Init(l, 1, 7.0, 0), "init");
    exec.Init(1, 20, risk.JournalFile());
  }
  bool Step(int ms = 1000) {
    mt.ticks += ms;
    bool ready = risk.Update();
    exec.Process(risk.FlattenRequired());
    return ready;
  }
  ENUM_EXEC_RESULT Buy(const string &s = "EURUSD", double stop = 1.0950, double target = 0) {
    return exec.Open(risk, s, true, stop, target, "t");
  }
};
static void Fund() {
  mt = FakeMt5();
  mt.balance = mt.equity = 10000;
  mt.deals.push_back({1, DEAL_TYPE_BALANCE, mt.now, 10000});
}
static void Ready(Bot &b) { Fund(); b.Start(); b.Step(); b.Step(30000); }
static void Reveal() { for (auto &p : mt.hidden) mt.positions.push_back(p); mt.hidden.clear(); }

int main() {
  g_quiet = true;
  { Bot b; Ready(b);
    Check(b.Buy("EURUSD", 1.0950, 1.1100) == EXEC_OPENED && mt.positions.size() == 1, "normal entry");
    Check(mt.positions[0].sl == 1.0950 && mt.positions[0].tp == 1.1100 && mt.positions[0].magic == 1, "stop and target are in the request");
    b.Step(5000); Check(mt.positions.size() == 1 && mt.sends == 1, "a healthy position is left alone");
    Check(b.Buy() == EXEC_RISK_REJECT && mt.sends == 1, "risk rejection sends nothing"); }
  { Bot b; Fund(); b.Start(); b.Step();
    Check(b.Buy() == EXEC_BUSY, "waits after a start");
    mt.connected = false; b.Step(60000); mt.connected = true; b.Step();
    Check(b.Buy() == EXEC_BUSY, "disconnected time does not count towards the wait");
    b.Step(30000); Check(b.Buy() == EXEC_OPENED, "trades after the wait"); }
  // the dangerous case: a timeout, but the order did fill
  { Bot b; Ready(b); mt.replies = {{TRADE_RETCODE_TIMEOUT, true, false}};
    Check(b.Buy() == EXEC_PENDING, "timeout is pending, not failed");
    Check(b.Buy() == EXEC_BUSY && b.Buy("GBPUSD") == EXEC_BUSY, "nothing else is sent meanwhile");
    b.Step(120000); Check(b.Buy() == EXEC_BUSY, "a fill in history blocks until the position appears");
    Reveal(); b.Step(); Check(Logged("OPENED") == 1 && mt.sends == 1, "position found, order sent once");
    Check(b.Buy() == EXEC_RISK_REJECT, "no duplicate afterwards"); }
  { Bot b; Ready(b); mt.replies = {{TRADE_RETCODE_CONNECTION, false, false}};
    Check(b.Buy() == EXEC_PENDING, "lost connection is pending");
    mt.connected = false; b.Step(300000); mt.connected = true; b.Step();
    Check(b.Buy() == EXEC_BUSY, "time offline is not proof of anything");
    b.Step(30000); Check(Logged("NOT_FILLED") == 1 && b.Buy() == EXEC_OPENED, "then declared not filled"); }
  { Bot b; Ready(b); mt.replies = {{TRADE_RETCODE_PLACED, false, false}}; b.Buy();
    mt.orders = {{"EURUSD", 1}}; b.Step(90000);
    Check(b.Buy() == EXEC_BUSY, "a working order keeps blocking");
    mt.orders.clear(); b.Step(30000); Check(b.Buy() == EXEC_OPENED, "cleared once it is gone"); }
  { Bot b; Ready(b); mt.replies = {{TRADE_RETCODE_DONE, true, false}}; b.Buy(); mt.hidden.clear();
    mt.deals.push_back({(long)mt.deals.size() + 1, DEAL_TYPE_SELL, mt.now, -45, "EURUSD", 0, DEAL_ENTRY_OUT});
    mt.balance -= 45; mt.equity -= 45; b.Step();
    Check(b.Buy("GBPUSD") == EXEC_OPENED, "filled and stopped out before being seen"); }
  { Bot b; Ready(b); mt.replies = {{99999, false, false}};
    Check(b.Buy() == EXEC_PENDING, "unknown codes are treated as unclear"); }
  // clear refusals
  { Bot b; Ready(b); mt.replies = {{TRADE_RETCODE_REQUOTE, false}, {TRADE_RETCODE_REQUOTE, false}};
    Check(b.Buy() == EXEC_OPENED && mt.sends == 3, "requotes are retried"); }
  { Bot b; Ready(b); for (int i = 0; i < 9; i++) mt.replies.push_back({TRADE_RETCODE_REQUOTE, false});
    Check(b.Buy() == EXEC_REJECTED && mt.sends == 3, "at most three attempts"); }
  { Bot b; Ready(b); mt.replies = {{TRADE_RETCODE_INVALID_STOPS, false}};
    Check(b.Buy() == EXEC_REJECTED && mt.sends == 1, "other refusals are not retried"); }
  { Bot b; Ready(b); mt.checkOk = false; Check(b.Buy() == EXEC_REJECTED && mt.sends == 0, "insufficient margin sends nothing"); }
  { Bot b; Ready(b); mt.tradeAllowed = false; Check(b.Buy() == EXEC_NOT_ALLOWED && mt.sends == 0, "trading switched off"); }
  { Bot b; Ready(b);
    Check(b.Buy("EURUSD", 0) == EXEC_BAD_PRICE, "no stop, no trade");
    Check(b.Buy("EURUSD", 1.09995) == EXEC_BAD_PRICE, "stop inside the broker's minimum");
    Check(b.Buy("EURUSD", 1.0950, 1.0990) == EXEC_BAD_PRICE && mt.sends == 0, "target on the wrong side"); }
  // closing
  { Bot b; Ready(b); b.Buy(); mt.positions.push_back({"GBPUSD", 0, 0.05, 1.3, 1.29, 1.3, 77, 900});
    mt.globals["ForexEA_STOP_1"] = 1; mt.replies = {{TRADE_RETCODE_REJECT, false}, {TRADE_RETCODE_TIMEOUT, false}};
    b.Step(); Check(b.exec.OwnPositions() == 1, "first close fails");
    int sent = mt.sends; b.Step(500); Check(mt.sends == sent, "retries are spaced out");
    b.Step(2000); b.Step(2000); Check(b.exec.OwnPositions() == 0, "retries until closed");
    Check(mt.positions.size() == 1 && mt.positions[0].magic == 77, "other positions are not touched"); }
  { Bot b; Ready(b); mt.replies = {{TRADE_RETCODE_TIMEOUT, true, false}}; b.Buy();
    mt.globals["ForexEA_STOP_1"] = 1; b.Step(); Reveal(); b.Step(3000); b.Step(3000);
    Check(mt.positions.empty(), "a late fill after a halt is closed"); }
  { Bot b; Ready(b); b.Buy(); mt.equity = 9790; for (int i = 0; i < 3; i++) mt.replies.push_back({TRADE_RETCODE_MARKET_CLOSED, false});
    b.Step(); mt.now += 86400; b.Step(3000); Check(!b.risk.FlattenRequired() && b.exec.OwnPositions() == 1, "new day while still open");
    b.Step(3000); b.Step(3000); Check(b.exec.OwnPositions() == 0, "closing finishes after the lock lifts"); }
  { Bot b; Ready(b); b.Buy(); mt.positions[0].sl = 0; b.Step(3000);
    Check(mt.positions.empty(), "a position that lost its stop is closed"); }
  { Bot b; Ready(b); b.Buy(); Bot c; c.Start(); mt.equity = 9100; c.Step();
    Check(mt.positions.empty(), "a restarted bot closes positions it did not open itself"); }
  { Bot b; Ready(b); b.Buy(); mt.globals["ForexEA_STOP_1"] = 1; mt.replies = {{TRADE_RETCODE_REJECT, false}}; b.Step();
    Check(b.exec.OwnPositions() == 1, "a close is outstanding"); mt.login = 999; int sent = mt.sends; b.Step(5000);
    Check(mt.sends == sent, "never acts on a different account"); }
  // moving stops
  { Bot b; Ready(b); b.Buy(); ulong t = mt.positions[0].ticket; mt.bid = 1.1100; mt.ask = 1.1101;
    Check(b.exec.TightenStop(t, 1.1000) && mt.positions[0].sl == 1.1000, "stop moves up");
    Check(!b.exec.TightenStop(t, 1.0900) && mt.positions[0].sl == 1.1000, "stop never loosens");
    Check(!b.exec.TightenStop(t, 1.1200) && !b.exec.TightenStop(t, 0), "stop beyond price or zero refused");
    Check(b.exec.Close(t, "exit") && mt.positions.empty(), "strategy exit"); }
  printf("Execution: %d checks, %d failed\n", checks, failures);
  return failures ? 1 : 0;
}
