// Signal to order, with fake bars, indicators, news and broker
#include "mql_shim.h"
#include "../../Include/ForexEA/Config.mqh"
#include "../../Include/ForexEA/StrategyRunner.mqh"

static int checks = 0, failures = 0;
static void Check(bool ok, const char *what) {
  checks++;
  if (!ok) { failures++; printf("FAILED: %s\n", what); }
}
static bool Said(const string &text) { for (auto &d : mt.details) if (d.find(text) != string::npos) return true; return false; }

const long T = 1767571200 + 86400 + 8 * 3600;   // Tuesday 08:00, an H4 and H1 boundary
static CNews news;                              // large, so not on the stack

struct Bot {
  CRiskManager risk; CExecution exec; CFilters filters; CStrategyRunner run;
  void Start(int only, bool signalsOnly = false) {
    SRiskLimits l; SStrategyParams p; SFilterParams f;
    Check(LoadLimits(l) && LoadParams(p) && LoadFilters(f) && risk.Init(l, 1, 7.0, 0), "init");
    exec.Init(1, 20, risk.JournalFile());
    filters.Setup(f);
    run.Setup(p, signalsOnly, risk.JournalFile());
    run.Enable(only, true);
    Check(run.SetSymbol(0, "EURUSD", 15, 20, 50) && run.SetSymbol(1, "GBPUSD", 20, 20, 50) && run.SetSymbol(2, "USDJPY", 20, 20, 50), "symbols");
  }
  void Step(int seconds = 1) {
    mt.ticks += seconds * 1000; mt.now += seconds;
    bool ready = risk.Update();
    exec.Process(risk.FlattenRequired());
    run.Process(risk, exec, filters, news, ready);
  }
};
static void AddBar(const string &s, int tf, long time) {
  auto &b = BarsOf(s, tf); b.insert(b.begin(), {time, 1.1010, 1.0990, 1.1000});
}
static void SetNews(long at, const string &currency) {
  mt.csv["n"] = {std::to_string(T - 9 * 86400), std::to_string(T + 9 * 86400), std::to_string(at), currency};
  Check(news.Load("n", 0), "news loads");
}
// Flat market up to 40 seconds before T. Values that give no signal.
static void World() {
  mt = FakeMt5();
  mt.balance = mt.equity = 10000;
  mt.now = T - 40;
  mt.deals.push_back({1, DEAL_TYPE_BALANCE, mt.now, 10000});
  for (string s : {"EURUSD", "GBPUSD", "USDJPY"}) {
    for (int i = 700; i >= 1; i--) { AddBar(s, PERIOD_H4, T - i * 14400); AddBar(s, PERIOD_H1, T - i * 3600); }
    std::vector<double> atr(50, 0.0020), rsi(50, 50), ema(50, 1.0900), mid(50, 1.1000), up(50, 1.1050), low(50, 1.0950), adx(50, 15);
    mt.indicators[s + "/atr4/0"] = atr; mt.indicators[s + "/atr1/0"] = atr; mt.indicators[s + "/rsi/0"] = rsi;
    mt.indicators[s + "/ema/0"] = ema; mt.indicators[s + "/bands/0"] = mid; mt.indicators[s + "/bands/1"] = up;
    mt.indicators[s + "/bands/2"] = low; mt.indicators[s + "/adx/0"] = adx;
  }
  SetNews(T + 5 * 86400, "USD");
}
static void Open_(int tf, long time) { for (string s : {"EURUSD", "GBPUSD", "USDJPY"}) AddBar(s, tf, time); }
// EURUSD's latest closed H4 bar breaks out
static void Breakout() { Open_(PERIOD_H4, T); Open_(PERIOD_H1, T); BarsOf("EURUSD", PERIOD_H4)[1].close = 1.1011; BarsOf("EURUSD", PERIOD_H4)[1].high = 1.1012; }
static void Begin(Bot &b, int only, bool signalsOnly = false) { World(); b.Start(only, signalsOnly); b.Step(); b.Step(35); }

int main() {
  g_quiet = true;
  { Bot b; Begin(b, STRATEGY_BREAKOUT); Check(mt.sends == 0, "no signal in a flat market");
    Breakout(); b.Step(5);
    Check(mt.positions.size() == 1 && mt.positions[0].symbol == "EURUSD" && mt.positions[0].magic == 2, "breakout buys with its own magic");
    Check(MathAbs(mt.positions[0].sl - (mt.ask - 0.0040)) < 1e-9 && mt.positions[0].tp == 0, "2 ATR stop, no target");
    b.Step(5); Check(mt.sends == 1, "one entry per signal");
    BarsOf("EURUSD", PERIOD_H4)[0].close = 1.1100; mt.bid = 1.1099; mt.ask = 1.1100; mt.now = T + 14400; Open_(PERIOD_H4, mt.now); Open_(PERIOD_H1, mt.now); b.Step();
    Check(MathAbs(mt.positions[0].sl - 1.1060) < 1e-9, "stop trails on the next bar");
    Check(mt.positions.size() == 1, "still one position"); }
  { Bot b; Begin(b, STRATEGY_BREAKOUT); Open_(PERIOD_H4, T); BarsOf("EURUSD", PERIOD_H4)[0].close = 1.2; BarsOf("EURUSD", PERIOD_H4)[0].high = 1.2; b.Step(5);
    Check(mt.sends == 0, "the unfinished bar is ignored"); }
  { Bot b; World(); Breakout(); mt.now = T + 5; b.Start(STRATEGY_BREAKOUT); b.Step(); b.Step(35); b.Step(5);
    Check(mt.sends == 0, "no late entry after starting mid-bar"); }
  { Bot b; Begin(b, STRATEGY_BREAKOUT, true); Breakout(); b.Step(5);
    Check(mt.sends == 0 && Said("SIGNAL EURUSD breakout buy") && Said("NOT_TRADED"), "signals-only mode logs and sends nothing"); }
  { Bot b; Begin(b, STRATEGY_PULLBACK); Breakout(); b.Step(5); Check(mt.sends == 0, "a disabled strategy does not enter"); }
  // waits
  { Bot b; Begin(b, STRATEGY_BREAKOUT); Breakout(); mt.ask = mt.bid + 0.0016; b.Step(5); Check(mt.sends == 0, "wide spread waits");
    mt.ask = mt.bid + 0.0001; b.Step(5); Check(mt.positions.size() == 1, "enters once the spread normalises"); }
  { Bot b; Begin(b, STRATEGY_BREAKOUT); Breakout(); mt.quoteAge = 61; b.Step(5); Check(mt.sends == 0, "stale quote waits");
    mt.now = T + 601; b.Step(); mt.quoteAge = 0; b.Step(); Check(mt.sends == 0 && Said("signal expired"), "signals expire"); }
  { Bot b; Begin(b, STRATEGY_BREAKOUT); mt.indicatorsReady = false; Breakout(); b.Step(5); Check(mt.sends == 0, "waits for indicators");
    mt.indicatorsReady = true; b.Step(5); Check(mt.positions.size() == 1, "then enters"); }
  { Bot b; Begin(b, STRATEGY_BREAKOUT); Breakout(); mt.balance += 5; b.Step(5); Check(mt.sends == 0, "waits while the balance is unexplained");
    mt.balance -= 5; b.Step(5); Check(mt.positions.size() == 1, "the signal survives the wait"); }
  // news
  { Bot b; Begin(b, STRATEGY_BREAKOUT); SetNews(T + 1200, "EUR"); Breakout(); b.Step(5); Check(mt.sends == 0, "news on either currency blocks"); }
  { Bot b; Begin(b, STRATEGY_BREAKOUT); SetNews(T + 1200, "JPY"); Breakout(); b.Step(5); Check(mt.sends == 1, "other currencies do not"); }
  { Bot b; Begin(b, STRATEGY_BREAKOUT); news.Clear(); Breakout(); b.Step(5); Check(mt.sends == 0, "missing news data blocks"); }
  { World(); mt.csv["bad"] = {"100", "200", "150", "USD", "999", "EUR"}; Check(!news.Load("bad", 0) && news.Count() == 0, "a damaged news file is refused"); }
  // data gaps
  { Bot b; Begin(b, STRATEGY_BREAKOUT); BarsOf("EURUSD", PERIOD_H4).erase(BarsOf("EURUSD", PERIOD_H4).begin()); Breakout(); b.Step(5);
    Check(mt.sends == 0 && Said("missing bar"), "a missing bar blocks entry"); }
  // pullback: H1 signal with the H4 trend from a closed bar
  { Bot b; Begin(b, STRATEGY_PULLBACK); auto &r = mt.indicators["EURUSD/rsi/0"]; Open_(PERIOD_H4, T); Open_(PERIOD_H1, T); r[2] = 35; r[1] = 42; b.Step(5);
    Check(mt.positions.size() == 1 && mt.positions[0].magic == 3 && MathAbs(mt.positions[0].tp - (mt.ask + 0.0060)) < 1e-9, "pullback buys with a 2R target");
    r[2] = r[1] = 50; BarsOf("EURUSD", PERIOD_H4)[0].close = 1.0; mt.now = T + 3600; Open_(PERIOD_H1, mt.now); b.Step();
    Check(mt.positions.size() == 1, "the unfinished H4 bar cannot trigger the exit");
    BarsOf("EURUSD", PERIOD_H4)[1].close = 1.0; mt.now = T + 7200; Open_(PERIOD_H1, mt.now);
    mt.replies = {{TRADE_RETCODE_REJECT, false}}; b.Step(); Check(mt.positions.size() == 1, "exit refused once");
    b.Step(6); Check(mt.positions.empty(), "exit is retried"); }
  { Bot b; Begin(b, STRATEGY_PULLBACK); auto &r = mt.indicators["EURUSD/rsi/0"]; Open_(PERIOD_H1, T); r[2] = 35; r[1] = 42;
    BarsOf("EURUSD", PERIOD_H4)[0].close = 1.0; b.Step(5);
    Check(mt.sends == 0, "uses the H4 bar that just closed, even before the next one opens"); }
  // reversion
  { Bot b; Begin(b, STRATEGY_REVERSION); auto &h = BarsOf("GBPUSD", PERIOD_H1); h[1].close = 1.0940; h[0].close = 1.0960; Open_(PERIOD_H1, T); b.Step(5);
    Check(mt.positions.size() == 1 && mt.positions[0].symbol == "GBPUSD" && mt.positions[0].magic == 4, "reversion buys");
    BarsOf("GBPUSD", PERIOD_H1)[0].close = 1.1001; mt.now = T + 3600; Open_(PERIOD_H1, mt.now); b.Step(); b.Step();
    Check(mt.positions.empty(), "exits at the middle band"); }
  // restart: the new instance manages the old position, even when disabled
  { Bot b; Begin(b, STRATEGY_REVERSION); auto &h = BarsOf("GBPUSD", PERIOD_H1); h[1].close = 1.0940; h[0].close = 1.0960; Open_(PERIOD_H1, T); b.Step(5);
    BarsOf("GBPUSD", PERIOD_H1)[0].close = 1.1001; mt.now = T + 3600 + 1800; Open_(PERIOD_H1, T + 3600);
    Bot c; c.Start(STRATEGY_BREAKOUT); c.Step(); c.Step(); Check(mt.positions.empty(), "a restarted bot takes a missed exit"); }
  // two strategies cannot stack on one symbol; the loss limit blocks entries
  { Bot b; Begin(b, STRATEGY_BREAKOUT); b.run.Enable(STRATEGY_PULLBACK, true); Breakout(); auto &r = mt.indicators["EURUSD/rsi/0"]; r[2] = 35; r[1] = 42; b.Step(5);
    Check(mt.positions.size() == 1, "one position per symbol across strategies"); }
  { Bot b; Begin(b, STRATEGY_BREAKOUT); mt.equity = 9790; Breakout(); b.Step(5); Check(mt.sends == 0, "no entries after the daily limit"); }
  // daily trend: signal at midnight, entry after rollover, on a daily-only symbol
  { Bot b; World(); const long D = T - 8 * 3600; mt.now = D - 40; b.Start(STRATEGY_DAILY);
    Check(b.run.SetSymbol(3, "AUDUSD", 25, 20, 50), "daily symbol");
    for (string s : {"EURUSD", "GBPUSD", "USDJPY", "AUDUSD"}) { mt.indicators[s + "/atrd/0"] = std::vector<double>(50, 0.0080); for (int i = 100; i >= 1; i--) AddBar(s, PERIOD_D1, D - i * 86400); }
    b.Step(); b.Step(35); Check(mt.sends == 0, "no daily signal in a flat market");
    for (string s : {"EURUSD", "GBPUSD", "USDJPY", "AUDUSD"}) AddBar(s, PERIOD_D1, D);
    BarsOf("AUDUSD", PERIOD_D1)[1].close = 1.1011; b.Step(5); b.Step(1200);
    Check(mt.sends == 0 && Said("SIGNAL AUDUSD daily buy"), "a daily signal waits out rollover");
    b.Step(700); Check(mt.positions.size() == 1 && mt.positions[0].symbol == "AUDUSD" && mt.positions[0].magic == 5, "then it is taken");
    Check(std::fabs(mt.positions[0].open - mt.positions[0].sl - 0.024) < 2e-5, "daily stop is 3 ATR");
    mt.now = D + 86400 + 60; for (string s : {"EURUSD", "GBPUSD", "USDJPY", "AUDUSD"}) AddBar(s, PERIOD_D1, D + 86400);
    BarsOf("AUDUSD", PERIOD_D1)[1].close = 1.1090; mt.bid = 1.1090; mt.ask = 1.1091; mt.positions[0].current = 1.1090; b.Step();
    Check(std::fabs(mt.positions[0].sl - 1.0850) < 2e-5, "daily stop trails the close"); }
  // clock changes, checked against published dates
  Check(DateSeconds(1970, 1, 1) == 0 && DateSeconds(2020, 2, 29) == 1582934400 && DateSeconds(2023, 12, 31) == 1703980800, "date arithmetic");
  Check(!SummerTime(DateSeconds(2021, 3, 27), CLOCK_EUROPE) && SummerTime(DateSeconds(2021, 3, 28), CLOCK_EUROPE) &&
        SummerTime(DateSeconds(2021, 10, 30), CLOCK_EUROPE) && !SummerTime(DateSeconds(2021, 10, 31), CLOCK_EUROPE), "European dates");
  Check(!SummerTime(DateSeconds(2021, 3, 13), CLOCK_US) && SummerTime(DateSeconds(2021, 3, 14), CLOCK_US) &&
        SummerTime(DateSeconds(2021, 11, 6), CLOCK_US) && !SummerTime(DateSeconds(2021, 11, 7), CLOCK_US), "US dates");
  { long w = DateSeconds(2021, 1, 8), su = DateSeconds(2021, 7, 2);
    Check(PriceClock(su, w, CLOCK_EUROPE) == su + 3600 && PriceClock(w, w, CLOCK_EUROPE) == w && PriceClock(w, su, CLOCK_EUROPE) == w - 3600 &&
          PriceClock(su, w, CLOCK_FIXED) == su, "calendar to price clock"); }
  { Bot b; World(); mt.lazy = true; b.Start(STRATEGY_BREAKOUT); b.Step(); b.Step(35); Breakout(); b.Step(5);
    Check(mt.positions.size() == 1, "indicators that update only when read (Strategy Tester)"); }
  { Bot b; World(); b.Start(STRATEGY_BREAKOUT); Check(!b.run.SetSymbol(0, "MISSING", 15, 20, 50), "unknown symbol refused"); }
  printf("Runner: %d checks, %d failed\n", checks, failures);
  return failures ? 1 : 0;
}
