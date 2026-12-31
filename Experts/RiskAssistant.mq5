//+------------------------------------------------------------------+
//| RiskAssistant.mq5 - sizes your own trades and guards the account |
//| Attach to the chart you trade from. One chart per account.       |
//| It only warns until InpEnforce is set to true.                   |
//+------------------------------------------------------------------+
#property version "1.00"

#include "../Include/ForexEA/RiskConfig.mqh"
#include "../Include/ForexEA/Assistant.mqh"

input long   InpMagic        = 20261240; // Magic number (this and the next 9 are used)
input bool   InpEnforce      = false;    // PROTECT: close trades at a loss limit or without a stop
input int    InpGraceSeconds = 120;      // Seconds allowed to add a missing stop
input double InpTargetR      = 2.0;      // Target, x risk (0 = none)
input bool   InpPush         = false;    // Send warnings to your phone

#define PREFIX        "RiskAssistant_"
#define STOP_LINE     "RiskAssistant_stop"
#define TARGET_LINE   "RiskAssistant_target"
#define CONFIRM_MS    5000
#define TEXT_LINES    7

CAssistant g_assistant;
string g_confirm = "";          // button waiting for its second click
ulong  g_confirmSince = 0;
bool   g_confirmBuy = false;

//--- drawing ---------------------------------------------------------

void Place_(const string name, const int x, const int y)
  {
   ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
  }

void Button(const string id, const string text, const int x, const int width)
  {
   string name = PREFIX + id;
   ObjectCreate(0, name, OBJ_BUTTON, 0, 0, 0);
   Place_(name, x, 178);
   ObjectSetInteger(0, name, OBJPROP_XSIZE, width);
   ObjectSetInteger(0, name, OBJPROP_YSIZE, 26);
   ObjectSetInteger(0, name, OBJPROP_FONTSIZE, 9);
   ObjectSetString(0, name, OBJPROP_TEXT, text);
  }

void Text(const int line, const string text, const color c)
  {
   string name = PREFIX + "text" + IntegerToString(line);
   ObjectSetString(0, name, OBJPROP_TEXT, text == "" ? " " : text);
   ObjectSetInteger(0, name, OBJPROP_COLOR, c);
  }

void DrawPanel()
  {
   string back = PREFIX + "back";
   ObjectCreate(0, back, OBJ_RECTANGLE_LABEL, 0, 0, 0);
   Place_(back, 10, 30);
   ObjectSetInteger(0, back, OBJPROP_XSIZE, 400);
   ObjectSetInteger(0, back, OBJPROP_YSIZE, 184);
   ObjectSetInteger(0, back, OBJPROP_BGCOLOR, C'28,32,40');
   ObjectSetInteger(0, back, OBJPROP_BORDER_TYPE, BORDER_FLAT);
   for(int i = 0; i < TEXT_LINES; i++)
     {
      string name = PREFIX + "text" + IntegerToString(i);
      ObjectCreate(0, name, OBJ_LABEL, 0, 0, 0);
      Place_(name, 20, 36 + i * 19);
      ObjectSetInteger(0, name, OBJPROP_FONTSIZE, 9);
      ObjectSetString(0, name, OBJPROP_FONT, "Segoe UI");
     }
   Button("line", "Stop line", 20, 90);
   Button("place", "Place trade", 116, 180);
   Button("close", "Close all", 302, 98);
  }

string LossText(const string name, const double loss, const double limit)
  {
   return(name + ": " + (loss > 0.0 ? "down " : "up ") + DoubleToString(MathAbs(loss), 2) +
          "%   (limit " + DoubleToString(limit, 1) + "%)");
  }

color LossColor(const double loss, const double limit)
  {
   return(loss >= limit ? clrTomato : loss >= limit * 0.6 ? clrOrange : clrGainsboro);
  }

void ShowStatus(const SRiskView &v)
  {
   Text(0, InpEnforce ? "RISK ASSISTANT: PROTECTING" : "RISK ASSISTANT: WARNINGS ONLY", InpEnforce ? clrLimeGreen : clrOrange);
   string status = "Account OK";
   color c = clrLimeGreen;
   if(!v.started)
      status = "Reading the account...";
   else
      if(v.haltReason != HALT_NONE)
         status = v.haltReason == HALT_MANUAL ? "HALTED by you" : "HALTED: total drawdown limit reached";
      else
         if(v.weekLocked)
            status = "STOP: weekly loss limit reached";
         else
            if(v.dayLocked)
               status = "STOP: daily loss limit reached";
            else
               if(!g_assistant.CanTrade())
                  status = "Algo Trading is off or MT5 is offline: cannot place or close trades";
   if(status != "Account OK")
      c = clrTomato;
   Text(1, status, c);
   Text(2, LossText("Today", v.dayLoss, InpDailyLossPct), LossColor(v.dayLoss, InpDailyLossPct));
   Text(3, LossText("This week", v.weekLoss, InpWeeklyLossPct), LossColor(v.weekLoss, InpWeeklyLossPct));
   Text(4, LossText("From peak", v.drawdown, InpHaltDdPct), LossColor(v.drawdown, InpHaltDdPct));
   Text(6, g_assistant.Message(), clrSilver);
  }

void ShowPlan()
  {
   string place = PREFIX + "place";
   if(ObjectFind(0, STOP_LINE) < 0)
     {
      ObjectDelete(0, TARGET_LINE);
      Text(5, "Click Stop line, then drag it to where you are wrong", clrGainsboro);
      ObjectSetString(0, place, OBJPROP_TEXT, "Place trade");
      ObjectSetInteger(0, place, OBJPROP_BGCOLOR, clrDimGray);
      ObjectSetInteger(0, place, OBJPROP_COLOR, clrWhite);
      return;
     }
   STradePlan plan;
   string why = g_assistant.Plan(_Symbol, ObjectGetDouble(0, STOP_LINE, OBJPROP_PRICE), plan);
   string side = plan.isBuy ? "BUY " : "SELL ";
   string lots = DoubleToString(plan.lots, 2);
   if(plan.ok)
      Text(5, side + lots + " lots, risking " + DoubleToString(plan.risk, 2) + " " +
           AccountInfoString(ACCOUNT_CURRENCY), clrWhite);
   else
      Text(5, "Not allowed: " + why, clrOrange);
   bool confirming = (g_confirm == "place" && plan.ok && plan.isBuy == g_confirmBuy);
   ObjectSetString(0, place, OBJPROP_TEXT, !plan.ok ? "Place trade" :
                   (confirming ? "Click again: " : "") + side + lots);
   ObjectSetInteger(0, place, OBJPROP_BGCOLOR, !plan.ok ? clrDimGray : plan.isBuy ? clrSeaGreen : clrFireBrick);
   ObjectSetInteger(0, place, OBJPROP_COLOR, clrWhite);
   if(plan.target > 0.0 && plan.ok)
     {
      if(ObjectFind(0, TARGET_LINE) < 0)
        {
         ObjectCreate(0, TARGET_LINE, OBJ_HLINE, 0, 0, plan.target);
         ObjectSetInteger(0, TARGET_LINE, OBJPROP_COLOR, clrSeaGreen);
         ObjectSetInteger(0, TARGET_LINE, OBJPROP_STYLE, STYLE_DOT);
         ObjectSetInteger(0, TARGET_LINE, OBJPROP_SELECTABLE, false);
        }
      ObjectSetDouble(0, TARGET_LINE, OBJPROP_PRICE, plan.target);
     }
   else
      ObjectDelete(0, TARGET_LINE);
  }

void Refresh()
  {
   if(g_confirm != "" && GetTickCount64() - g_confirmSince > CONFIRM_MS)
      g_confirm = "";
   SRiskView view;
   g_assistant.View(view);
   ShowStatus(view);
   ShowPlan();
   ObjectSetString(0, PREFIX + "close", OBJPROP_TEXT, g_confirm == "close" ? "Click again" : "Close all");
   ChartRedraw();
  }

//--- buttons ---------------------------------------------------------

// Puts the line below the price, or removes it
void ToggleStopLine()
  {
   if(ObjectFind(0, STOP_LINE) >= 0)
     {
      ObjectDelete(0, STOP_LINE);
      return;
     }
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double range = ChartGetDouble(0, CHART_PRICE_MAX) - ChartGetDouble(0, CHART_PRICE_MIN);
   ObjectCreate(0, STOP_LINE, OBJ_HLINE, 0, 0, bid - range * 0.2);
   ObjectSetInteger(0, STOP_LINE, OBJPROP_COLOR, clrTomato);
   ObjectSetInteger(0, STOP_LINE, OBJPROP_WIDTH, 2);
   ObjectSetString(0, STOP_LINE, OBJPROP_TEXT, _Symbol);
   ObjectSetInteger(0, STOP_LINE, OBJPROP_SELECTABLE, true);
   ObjectSetInteger(0, STOP_LINE, OBJPROP_SELECTED, true);
   ObjectSetString(0, STOP_LINE, OBJPROP_TOOLTIP, "Stop-loss. Below the price = buy, above = sell");
  }

// True on the second click within 5 seconds
bool Confirmed(const string id)
  {
   if(g_confirm == id && GetTickCount64() - g_confirmSince <= CONFIRM_MS)
     {
      g_confirm = "";
      return(true);
     }
   g_confirm = id;
   g_confirmSince = GetTickCount64();
   return(false);
  }

void PlaceClicked()
  {
   if(ObjectFind(0, STOP_LINE) < 0)
      return;
   double stop = ObjectGetDouble(0, STOP_LINE, OBJPROP_PRICE);
   STradePlan plan;
   g_assistant.Plan(_Symbol, stop, plan);
   if(!plan.ok)
     {
      g_confirm = "";
      return;
     }
   if(g_confirm == "place" && g_confirmBuy != plan.isBuy)
      g_confirm = "";                 // direction changed since the first click
   g_confirmBuy = plan.isBuy;
   if(!Confirmed("place"))
      return;
   ENUM_EXEC_RESULT result = g_assistant.Place(_Symbol, stop, plan.isBuy);
   if(result == EXEC_OPENED || result == EXEC_PENDING)
      ObjectDelete(0, STOP_LINE);
  }

//--- events ----------------------------------------------------------

int OnInit()
  {
   SRiskLimits limits;
   SAssistantSettings settings;
   settings.enforce = InpEnforce;
   settings.graceSeconds = InpGraceSeconds;
   settings.targetR = InpTargetR;
   settings.push = InpPush;
   if(!LoadLimits(limits) ||
      !g_assistant.Init(limits, settings, InpMagic, InpCommissionPerLot, InpHaltResetCode, InpMaxSlippagePoints))
     {
      Print("Risk assistant could not start: check the inputs and that this is a hedging account");
      return(INIT_FAILED);
     }
   if(ObjectFind(0, STOP_LINE) >= 0 && ObjectGetString(0, STOP_LINE, OBJPROP_TEXT) != _Symbol)
      ObjectDelete(0, STOP_LINE);      // it belongs to another symbol's prices
   DrawPanel();
   Refresh();
   return(EventSetTimer(1) ? INIT_SUCCEEDED : INIT_FAILED);
  }

void OnDeinit(const int reason)
  {
   EventKillTimer();
   g_assistant.Shutdown();
   if(reason != REASON_CHARTCHANGE)    // keep the stop line when only the timeframe changes
      ObjectsDeleteAll(0, PREFIX);
  }

void OnTick()
  {
   g_assistant.Process();
   Refresh();
  }

void OnTimer()
  {
   g_assistant.Process();
   Refresh();
  }

void OnChartEvent(const int id, const long &lparam, const double &dparam, const string &sparam)
  {
   if(id == CHARTEVENT_OBJECT_CLICK && StringFind(sparam, PREFIX) == 0)
     {
      ObjectSetInteger(0, sparam, OBJPROP_STATE, false);
      if(sparam == PREFIX + "line")
         ToggleStopLine();
      if(sparam == PREFIX + "place")
         PlaceClicked();
      if(sparam == PREFIX + "close" && Confirmed("close"))
         g_assistant.CloseAll();
      Refresh();
     }
   if(id == CHARTEVENT_OBJECT_DRAG && sparam == STOP_LINE)
      Refresh();
  }
