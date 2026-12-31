// Just enough MQL5 for the EA headers to compile as C++, plus a fake account.
// It catches logic errors. It does not prove that MetaEditor accepts the code.
#pragma once
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <map>
#include <string>
#include <vector>

typedef std::string string;
typedef uint64_t ulong;
typedef unsigned int uint;
typedef int64_t datetime;
#define long int64_t   // MQL5 long is 64-bit
#define input static

template <class T> void ZeroMemory(T &v) { memset((void *)&v, 0, sizeof(T)); }
inline bool MathIsValidNumber(double v) { return std::isfinite(v); }
inline double MathAbs(double v) { return std::fabs(v); }
inline double MathFloor(double v) { return std::floor(v); }
template <class T> T MathMax(T a, T b) { return a > b ? a : b; }
template <class T> T MathMin(T a, T b) { return a < b ? a : b; }
inline double NormalizeDouble(double v, int d) { double p = std::pow(10.0, d); return std::round(v * p) / p; }
inline string IntegerToString(long v) { return std::to_string(v); }
inline string DoubleToString(double v, int d) { char b[64]; snprintf(b, 64, "%.*f", d, v); return b; }
inline bool g_quiet = false;
inline void Print(const string &s) { if (!g_quiet) printf("%s\n", s.c_str()); }

inline std::vector<string> g_alerts;
inline bool g_pushOk = true;
inline void Alert(const string &s) { g_alerts.push_back(s); }
inline bool SendNotification(const string &) { return g_pushOk; }

// ---- fake account ----
struct FakeDeal { long ticket, type, time; double profit; string symbol = ""; long magic = 0, entry = 0; ulong position = 0; double volume = 0, price = 0; };
struct FakePos { string symbol; long type; double volume, open, sl, current; long magic = 0; ulong ticket = 0; double tp = 0; long time = 0; };
struct FakeBar { long time; double high, low, close; };
// What the fake broker does with the next order: reply code, whether it really
// executes, and whether the new position is visible straight away
struct FakeReply { uint code = 10009; bool executes = true, visible = true; };
struct FakeMt5 {
  long login = 555, marginMode = 2, now = 1767571200;
  ulong ticks = 1000;
  bool connected = true, tester = false;
  double balance = 0, credit = 0, equity = 0;
  std::vector<FakeDeal> deals;
  std::vector<FakePos> positions;
  std::map<string, std::vector<char>> files;
  std::map<string, double> globals;
  std::vector<string> journal;
  size_t selected = 0;
  bool tradeAllowed = true, checkOk = true;
  double bid = 1.1000, ask = 1.1001, stopsLevel = 10;
  long fillingModes = 1;
  std::vector<FakeReply> replies;      // used in order, then the default
  std::vector<FakePos> hidden;         // filled, not visible yet
  std::vector<std::pair<string, long>> orders;
  ulong nextTicket = 100;
  int sends = 0;
  std::map<string, std::vector<string>> csv;        // tokens of readable CSV files
  std::map<string, std::vector<FakeBar>> bars;      // "EURUSD/16385", newest first
  std::map<string, std::vector<double>> indicators; // "EURUSD/rsi/0", by shift
  std::vector<string> handles, details;
  bool indicatorsReady = true, lazy = false;
  std::map<int, bool> wasRead;
  long quoteAge = 0;
};
inline FakeMt5 mt;

enum { ACCOUNT_TRADE_ALLOWED = 50, ACCOUNT_TRADE_EXPERT, ACCOUNT_LOGIN, ACCOUNT_MARGIN_MODE, ACCOUNT_SERVER, ACCOUNT_BALANCE, ACCOUNT_CREDIT, ACCOUNT_EQUITY };
enum { ACCOUNT_MARGIN_MODE_RETAIL_HEDGING = 2 };
enum { MQL_OPTIMIZATION = 90 };
enum { MQL_TESTER, TERMINAL_CONNECTED, MQL_TRADE_ALLOWED, TERMINAL_TRADE_ALLOWED };
enum { DEAL_TYPE, DEAL_TIME, DEAL_PROFIT, DEAL_SWAP, DEAL_COMMISSION, DEAL_FEE, DEAL_SYMBOL, DEAL_MAGIC, DEAL_ENTRY, DEAL_POSITION_ID, DEAL_VOLUME, DEAL_PRICE };
enum { DEAL_ENTRY_IN, DEAL_ENTRY_OUT };
enum { DEAL_TYPE_BUY, DEAL_TYPE_SELL, DEAL_TYPE_BALANCE, DEAL_TYPE_CREDIT, DEAL_TYPE_CHARGE, DEAL_TYPE_CORRECTION, DEAL_TYPE_BONUS };
enum { POSITION_SYMBOL, POSITION_SL, POSITION_TYPE, POSITION_VOLUME, POSITION_PRICE_OPEN, POSITION_PRICE_CURRENT, POSITION_MAGIC, POSITION_TP, POSITION_TIME };
enum { POSITION_TYPE_BUY, POSITION_TYPE_SELL };
enum { ORDER_TYPE_BUY, ORDER_TYPE_SELL };
enum { SYMBOL_CURRENCY_BASE, SYMBOL_CURRENCY_PROFIT, SYMBOL_VOLUME_MIN, SYMBOL_VOLUME_MAX, SYMBOL_VOLUME_STEP, SYMBOL_POINT, SYMBOL_TRADE_TICK_SIZE };
enum { FILE_READ = 1, FILE_WRITE = 2, FILE_BIN = 4, FILE_CSV = 8, FILE_TXT = 16, FILE_ANSI = 32, FILE_SHARE_READ = 128, FILE_COMMON = 4096 };
enum { TIME_DATE = 1, TIME_SECONDS = 4 };
#define INVALID_HANDLE (-1)
#undef SEEK_END
#define SEEK_END 2

inline long AccountInfoInteger(int p) { return p == ACCOUNT_LOGIN ? mt.login : p == ACCOUNT_MARGIN_MODE ? mt.marginMode : 1; }
inline double AccountInfoDouble(int p) { return p == ACCOUNT_BALANCE ? mt.balance : p == ACCOUNT_CREDIT ? mt.credit : mt.equity; }
inline string AccountInfoString(int) { return "Fake-Demo"; }
inline long MQLInfoInteger(int p) { return p == MQL_TESTER ? mt.tester : p == MQL_OPTIMIZATION ? 0 : 1; }
inline long TerminalInfoInteger(int p) { return p == TERMINAL_CONNECTED ? mt.connected : mt.tradeAllowed; }
inline datetime TimeCurrent() { return mt.now; }
inline string TimeToString(datetime t, int) { return std::to_string(t); }
inline ulong GetTickCount64() { return mt.ticks; }
inline bool GlobalVariableCheck(const string &n) { return mt.globals.count(n) > 0; }

inline bool HistorySelect(datetime, datetime) { return true; }
inline int HistoryDealsTotal() { return (int)mt.deals.size(); }
inline ulong HistoryDealGetTicket(int i) { return mt.deals[i].ticket; }
inline const FakeDeal &DealBy(ulong t) { for (auto &d : mt.deals) if ((ulong)d.ticket == t) return d; abort(); }
inline long HistoryDealGetInteger(ulong t, int p) { const FakeDeal &d = DealBy(t); return p == DEAL_TYPE ? d.type : p == DEAL_TIME ? d.time : p == DEAL_MAGIC ? d.magic : p == DEAL_POSITION_ID ? (long)d.position : d.entry; }
inline string HistoryDealGetString(ulong t, int) { return DealBy(t).symbol; }
inline double HistoryDealGetDouble(ulong t, int p) { return p == DEAL_PROFIT ? DealBy(t).profit : p == DEAL_VOLUME ? DealBy(t).volume : p == DEAL_PRICE ? DealBy(t).price : 0.0; }

inline int PositionsTotal() { return (int)mt.positions.size(); }
inline ulong PositionGetTicket(int i) { mt.selected = i; return mt.positions[i].ticket ? mt.positions[i].ticket : i + 1; }
inline bool PositionSelectByTicket(ulong t) {
  for (size_t i = 0; i < mt.positions.size(); i++) if (mt.positions[i].ticket == t) { mt.selected = i; return true; }
  return false;
}
inline string PositionGetString(int) { return mt.positions[mt.selected].symbol; }
inline long PositionGetInteger(int p) { return p == POSITION_TIME ? mt.positions[mt.selected].time : p == POSITION_MAGIC ? mt.positions[mt.selected].magic : mt.positions[mt.selected].type; }
inline double PositionGetDouble(int p) {
  const FakePos &x = mt.positions[mt.selected];
  return p == POSITION_SL ? x.sl : p == POSITION_TP ? x.tp : p == POSITION_VOLUME ? x.volume : p == POSITION_PRICE_OPEN ? x.open : x.current;
}
inline string SymbolInfoString(const string &s, int p) { return p == SYMBOL_CURRENCY_BASE ? s.substr(0, 3) : s.substr(3, 3); }
inline double SymbolInfoDouble(const string &, int p) { return p == SYMBOL_VOLUME_MAX ? 100.0 : p == SYMBOL_POINT || p == SYMBOL_TRADE_TICK_SIZE ? 0.00001 : 0.01; }
inline bool OrderCalcProfit(int type, const string &s, double vol, double open, double close, double &profit) {
  profit = (type == ORDER_TYPE_BUY ? close - open : open - close) * 100000.0 * vol;
  if (s.substr(3, 3) != "USD") profit /= close;   // e.g. USDJPY: convert to USD
  return true;
}

inline std::vector<string> g_handles;
inline size_t g_csvPos = 0;
inline string FileReadString(int h) { auto &v = mt.csv[g_handles[h]]; return g_csvPos < v.size() ? v[g_csvPos++] : ""; }
inline bool FileIsEnding(int h) { return g_csvPos >= mt.csv[g_handles[h]].size(); }
inline long StringToInteger(const string &s) { return strtoll(s.c_str(), nullptr, 10); }
inline int StringLen(const string &s) { return (int)s.size(); }
inline bool FileIsExist(const string &n) { return mt.files.count(n) > 0; }
inline int FileOpen(const string &n, int flags, char = ',') {
  if (!(flags & FILE_WRITE) && mt.csv.count(n)) { g_handles.push_back(n); g_csvPos = 0; return (int)g_handles.size() - 1; }
  if (!(flags & FILE_WRITE) && !FileIsExist(n)) return INVALID_HANDLE;
  if ((flags & FILE_WRITE) && !(flags & FILE_READ)) mt.files[n].clear();
  g_handles.push_back(n);
  return (int)g_handles.size() - 1;
}
inline void FileClose(int) {}
inline int GetLastError() { return 0; }
inline void FileFlush(int) {}
inline void FileWriteString(int h, const string &s) { auto &f = mt.files[g_handles[h]]; f.insert(f.end(), s.begin(), s.end()); }
inline void FileSeek(int, long, int) {}
template <class T> uint FileWriteStruct(int h, const T &v) {
  const char *p = (const char *)&v;
  mt.files[g_handles[h]].assign(p, p + sizeof(T));
  return sizeof(T);
}
template <class T> uint FileReadStruct(int h, T &v) {
  auto &f = mt.files[g_handles[h]];
  size_t n = f.size() < sizeof(T) ? f.size() : sizeof(T);
  memcpy((void *)&v, f.data(), n);
  return (uint)n;
}
inline void FileWrite(int, const string &, const string &type, const string &symbol, const string &detail) {
  mt.journal.push_back(type);
  mt.details.push_back(type + " " + symbol + " " + detail);
}

// ---- fake broker ----
inline double MathRound(double v) { return std::round(v); }
template <class E> string EnumToString(E v) { return std::to_string((int)v); }
enum { SYMBOL_FILLING_MODE, SYMBOL_DIGITS, SYMBOL_TRADE_STOPS_LEVEL, SYMBOL_TRADE_MODE };
enum { SYMBOL_FILLING_FOK = 1, SYMBOL_FILLING_IOC = 2, SYMBOL_TRADE_MODE_FULL = 4 };
typedef int ENUM_ORDER_TYPE_FILLING;
enum { ORDER_FILLING_FOK, ORDER_FILLING_IOC, ORDER_FILLING_RETURN };
enum { ORDER_MAGIC, ORDER_SYMBOL };
enum { TRADE_ACTION_DEAL = 1, TRADE_ACTION_SLTP = 6 };
enum : uint {
  TRADE_RETCODE_REQUOTE = 10004, TRADE_RETCODE_REJECT = 10006, TRADE_RETCODE_CANCEL = 10007,
  TRADE_RETCODE_PLACED = 10008, TRADE_RETCODE_DONE = 10009, TRADE_RETCODE_DONE_PARTIAL = 10010,
  TRADE_RETCODE_TIMEOUT = 10012, TRADE_RETCODE_INVALID = 10013, TRADE_RETCODE_INVALID_VOLUME = 10014,
  TRADE_RETCODE_INVALID_PRICE = 10015, TRADE_RETCODE_INVALID_STOPS = 10016, TRADE_RETCODE_TRADE_DISABLED = 10017,
  TRADE_RETCODE_MARKET_CLOSED = 10018, TRADE_RETCODE_NO_MONEY = 10019, TRADE_RETCODE_PRICE_CHANGED = 10020,
  TRADE_RETCODE_PRICE_OFF = 10021, TRADE_RETCODE_TOO_MANY_REQUESTS = 10024, TRADE_RETCODE_SERVER_DISABLES_AT = 10026,
  TRADE_RETCODE_CLIENT_DISABLES_AT = 10027, TRADE_RETCODE_INVALID_FILL = 10030, TRADE_RETCODE_CONNECTION = 10031,
  TRADE_RETCODE_LIMIT_VOLUME = 10034, TRADE_RETCODE_POSITION_CLOSED = 10036
};
struct MqlTick { double bid = 0, ask = 0; long time = 0; };
struct MqlTradeRequest {
  int action = 0, type = 0, type_filling = 0;
  ulong magic = 0, position = 0, deviation = 0;
  string symbol, comment;
  double volume = 0, price = 0, sl = 0, tp = 0;
};
struct MqlTradeResult { uint retcode = 0; };
struct MqlTradeCheckResult { uint retcode = 0; };
inline void ZeroMemory(MqlTradeRequest &r) { r = MqlTradeRequest(); }

inline bool SymbolInfoTick(const string &, MqlTick &t) { t.bid = mt.bid; t.ask = mt.ask; t.time = mt.now - mt.quoteAge; return true; }
inline long SymbolInfoInteger(const string &, int p) {
  return p == SYMBOL_FILLING_MODE ? mt.fillingModes : p == SYMBOL_DIGITS ? 5
       : p == SYMBOL_TRADE_STOPS_LEVEL ? (long)mt.stopsLevel : (long)SYMBOL_TRADE_MODE_FULL;
}
inline int OrdersTotal() { return (int)mt.orders.size(); }
inline ulong OrderGetTicket(int i) { mt.selected = i; return i + 1; }
inline long OrderGetInteger(int) { return mt.orders[mt.selected].second; }
inline string OrderGetString(int) { return mt.orders[mt.selected].first; }
inline bool OrderCheck(const MqlTradeRequest &, MqlTradeCheckResult &c) { c.retcode = mt.checkOk ? 0 : 10019; return mt.checkOk; }

inline bool OrderSend(const MqlTradeRequest &q, MqlTradeResult &r) {
  mt.sends++;
  FakeReply reply;
  if (!mt.replies.empty()) { reply = mt.replies.front(); mt.replies.erase(mt.replies.begin()); }
  r.retcode = reply.code;
  if (reply.executes) {
    long id = (long)mt.deals.size() + 1;
    if (q.action == TRADE_ACTION_SLTP) {
      for (auto &p : mt.positions) if (p.ticket == q.position) p.sl = q.sl;
    } else if (q.position) {
      bool found = false;
      for (size_t i = 0; i < mt.positions.size(); i++) {
        FakePos p = mt.positions[i];
        if (p.ticket != q.position) continue;
        double profit = 0;
        OrderCalcProfit((int)p.type, p.symbol, p.volume, p.open, q.price, profit);
        mt.deals.push_back({id, DEAL_TYPE_SELL, mt.now, profit, p.symbol, p.magic, DEAL_ENTRY_OUT, p.ticket, p.volume, q.price});
        mt.balance += profit;
        mt.positions.erase(mt.positions.begin() + i);
        found = true;
        break;
      }
      if (!found) r.retcode = TRADE_RETCODE_POSITION_CLOSED;
    } else {
      FakePos p{q.symbol, q.type, q.volume, q.price, q.sl, q.price, (long)q.magic, ++mt.nextTicket, q.tp, mt.now};
      mt.deals.push_back({id, q.type, mt.now, 0.0, q.symbol, (long)q.magic, DEAL_ENTRY_IN, p.ticket, q.volume, q.price});
      (reply.visible ? mt.positions : mt.hidden).push_back(p);
    }
  }
  return r.retcode == TRADE_RETCODE_DONE || r.retcode == TRADE_RETCODE_PLACED;
}

// ---- fake bars and indicators ----
typedef int ENUM_TIMEFRAMES;
enum { PERIOD_H1 = 16385, PERIOD_H4 = 16388, PERIOD_D1 = 16408 };
enum { MODE_EMA = 1, PRICE_CLOSE = 1, MODE_LOW = 1, MODE_HIGH = 2 };
#define EMPTY_VALUE 1.7976931348623157e308
inline std::vector<FakeBar> &BarsOf(const string &s, int tf) { return mt.bars[s + "/" + std::to_string(tf)]; }
inline int PeriodSeconds(int tf) { return tf == PERIOD_D1 ? 86400 : tf == PERIOD_H4 ? 14400 : 3600; }
inline datetime TimeTradeServer() { return mt.now; }
inline bool SymbolSelect(const string &s, bool) { return s != "MISSING"; }
inline int Bars(const string &s, int tf) { return (int)BarsOf(s, tf).size(); }
inline bool HasBar(const string &s, int tf, int i) { return i >= 0 && i < Bars(s, tf); }
inline datetime iTime(const string &s, int tf, int i) { return HasBar(s, tf, i) ? BarsOf(s, tf)[i].time : 0; }
inline double iClose(const string &s, int tf, int i) { return HasBar(s, tf, i) ? BarsOf(s, tf)[i].close : 0; }
inline double iHigh(const string &s, int tf, int i) { return HasBar(s, tf, i) ? BarsOf(s, tf)[i].high : 0; }
inline double iLow(const string &s, int tf, int i) { return HasBar(s, tf, i) ? BarsOf(s, tf)[i].low : 0; }
inline int iBarShift(const string &s, int tf, datetime t, bool) {
  for (int i = 0; i < Bars(s, tf); i++) if (BarsOf(s, tf)[i].time <= t) return i;
  return -1;
}
inline int iHighest(const string &s, int tf, int, int n, int from) {
  int best = from; for (int i = from; i < from + n; i++) if (iHigh(s, tf, i) > iHigh(s, tf, best)) best = i; return best;
}
inline int iLowest(const string &s, int tf, int, int n, int from) {
  int best = from; for (int i = from; i < from + n; i++) if (HasBar(s, tf, i) && iLow(s, tf, i) < iLow(s, tf, best)) best = i; return best;
}
inline int NewHandle(const string &k) { mt.handles.push_back(k); return (int)mt.handles.size() - 1; }
inline int iATR(const string &s, int tf, int) { return NewHandle(s + (tf == PERIOD_D1 ? "/atrd" : tf == PERIOD_H4 ? "/atr4" : "/atr1")); }
inline int iMA(const string &s, int, int, int, int, int) { return NewHandle(s + "/ema"); }
inline int iRSI(const string &s, int, int, int) { return NewHandle(s + "/rsi"); }
inline int iBands(const string &s, int, int, int, double, int) { return NewHandle(s + "/bands"); }
inline int iADX(const string &s, int, int) { return NewHandle(s + "/adx"); }
inline int BarsCalculated(int h) { return mt.indicatorsReady && (!mt.lazy || mt.wasRead[h]) ? 1000000 : 0; }
inline int CopyBuffer(int h, int buffer, int shift, int, double *out) {
  mt.wasRead[h] = true;
  auto &v = mt.indicators[mt.handles[h] + "/" + std::to_string(buffer)];
  if (shift < 0 || shift >= (int)v.size()) return -1;
  out[0] = v[shift];
  return 1;
}
