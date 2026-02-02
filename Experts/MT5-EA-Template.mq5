//-PROPERTIES-//
#property link          "https://www.earnforex.com/metatrader-expert-advisors/mt5-ea-template/"
#property version       "3.00"
#property copyright     "EarnForex.com - 2025"
#property description   "Final Strategy EA based on Client Constitution"
#property description   "1. 7h MA Filter (Mean Reversion)"
#property description   "2. Trend Confirmation (Last 15-25 Candles)"
#property description   "3. First Reversal Candle Trigger"
#property description   "4. Execution: 3 Trades within first 20 seconds"
#property description   "5. Exit: Manual Only (No TP/SL)"
// #property icon          "\\Files\\EF-Icon-64x64px.ico"

//-INCLUDES-//
#include <Trade\Trade.mqh>
#include <MQLTA ErrorHandling.mqh>
#include <MQLTA Utils.mqh>

//-ENUMS-//
enum ENUM_TREND_DIR { TREND_NONE, TREND_UP, TREND_DOWN };

//-INPUTS-//
input string Comment_0 = "==========";          // Strategy Parameters
input double InpLotSize = 0.01;                 // Fixed Lot Size (Manual Input)
input int InpTradeCount = 3;                    // Number of Trades to Open per Signal
input int InpMAHours = 7;                       // MA Filter Period (Hours) - Mean Reversion
input int InpTrendCandles = 25;                 // Trend Analysis Period (15 or 25)
input int InpMaxDelaySeconds = 20;              // Max Random Delay (Seconds) after signal

input string Comment_Time = "==========";       // Time Filters
input int InpStartHour = 5;                     // Start Hour (Monday Filter)
input datetime InpEndTime = D'2099.12.31 23:59:59'; // End Time (Backtest Filter)

input string Comment_Exit = "==========";       // Exit Settings (Momentum TP)
input double InpTP_Fast = 10.0;                 // Target Profit USD (Fast/Strong Momentum)
input double InpTP_Slow = 2.0;                  // Target Profit USD (Slow/Weak Momentum)
input int InpMomentumTime = 15;                 // Time Threshold (Minutes) for Fast vs Slow

input string Comment_Sys = "==========";        // System Settings
input long MagicNumber = 20260201;              // Magic Number

//-GLOBALS-//
CTrade Trade;
int HandleMA7h = INVALID_HANDLE;
bool TimerActive = false;
int PendingSignalDir = 0; // 1 = Buy, -1 = Sell, 0 = None

//-INIT-//
int OnInit()
{
    // Initialize Trade Object
    Trade.SetExpertMagicNumber(MagicNumber);
    Trade.SetDeviationInPoints(10); // Slightly increased deviation for better execution

    // Initialize Indicators
    // 7-Hour MA: We use H1 timeframe with period = InpMAHours (7)
    HandleMA7h = iMA(_Symbol, PERIOD_H1, InpMAHours, 0, MODE_SMA, PRICE_CLOSE);
    if(HandleMA7h == INVALID_HANDLE)
    {
        Print("Failed to create MA handle");
        return INIT_FAILED;
    }

    // Seed random generator
    MathSrand(GetTickCount());

    return INIT_SUCCEEDED;
}

//-DEINIT-//
void OnDeinit(const int reason)
{
    EventKillTimer();
}

//-TICK-//
void OnTick()
{
    // 1. Backtest End Filter
    if(TimeCurrent() >= InpEndTime) return;

    // 2. Manage Exits (Momentum TP)
    ManageExits();

    // 3. Signal Processing (Only on New Bar to prevent repainting/noise)
    if(IsNewBar())
    {
        ProcessSignal();
    }
}

//-TIMER-//
void OnTimer()
{
    // Random delay finished, execute trades
    if(TimerActive && PendingSignalDir != 0)
    {
        EventKillTimer(); // Stop timer
        TimerActive = false;

        Print("Timer finished. Executing ", InpTradeCount, " trades. Direction: ", PendingSignalDir);

        for(int i=0; i<InpTradeCount; i++)
        {
            if(PendingSignalDir == 1) // BUY
            {
                if(Trade.Buy(InpLotSize, _Symbol, 0, 0, 0, "Constitution_Buy"))
                    Print("Buy Order ", i+1, " executed");
                else
                    Print("Buy Failed: ", Trade.ResultRetcodeDescription());
            }
            else if(PendingSignalDir == -1) // SELL
            {
                if(Trade.Sell(InpLotSize, _Symbol, 0, 0, 0, "Constitution_Sell"))
                    Print("Sell Order ", i+1, " executed");
                else
                    Print("Sell Failed: ", Trade.ResultRetcodeDescription());
            }
        }

        PendingSignalDir = 0; // Reset signal
    }
}

//-FUNCTIONS-//

// Core Signal Logic
void ProcessSignal()
{
    // A. Start Gate Filter (Monday Check)
    MqlDateTime dt;
    TimeCurrent(dt);
    if(dt.day_of_week == 1 && dt.hour < InpStartHour) // 1 = Monday
    {
        Print("Start Gate: Blocked (Monday before ", InpStartHour, ":00)");
        return;
    }

    // B. Data Retrieval
    // 1. Get 7h MA Value
    double maVal[1];
    if(CopyBuffer(HandleMA7h, 0, 0, 1, maVal) <= 0) return;
    double ma7h = maVal[0];
    double currentBid = SymbolInfoDouble(_Symbol, SYMBOL_BID);

    // 2. Trend Analysis (Candle Body Sum)
    ENUM_TREND_DIR trend = CalculateTrend(InpTrendCandles);

    // 3. Candle Color Analysis (Reversal)
    // We look at completed candles: index 1 (last closed) and index 2 (previous)
    double close1 = iClose(_Symbol, _Period, 1);
    double open1  = iOpen(_Symbol, _Period, 1);
    double close2 = iClose(_Symbol, _Period, 2);
    double open2  = iOpen(_Symbol, _Period, 2);

    bool isCandle1Green = (close1 > open1);
    bool isCandle2Red   = (close2 < open2);
    bool isCandle1Red   = (close1 < open1);
    bool isCandle2Green = (close2 > open2);

    // C. Signal Conditions

    // BUY SETUP
    // 1. Mean Reversion: Price < 7h MA (Buy Zone)
    // 2. Reversal: Red(2) -> Green(1) (First Green Candle)
    // 3. Trend Confirmation: Overall Bullish pressure in last N candles
    if((currentBid < ma7h) && isCandle2Red && isCandle1Green && (trend == TREND_UP))
    {
        Print("SIGNAL DETECTED: BUY (Cheap + Reversal + Trend Confirmed)");
        PrepareExecution(1);
    }

    // SELL SETUP
    // 1. Mean Reversion: Price > 7h MA (Sell Zone)
    // 2. Reversal: Green(2) -> Red(1) (First Red Candle)
    // 3. Trend Confirmation: Overall Bearish pressure in last N candles
    else if((currentBid > ma7h) && isCandle2Green && isCandle1Red && (trend == TREND_DOWN))
    {
        Print("SIGNAL DETECTED: SELL (Expensive + Reversal + Trend Confirmed)");
        PrepareExecution(-1);
    }
}

// Prepare Random Timer
void PrepareExecution(int dir)
{
    if(TimerActive) return; // Already waiting

    PendingSignalDir = dir;
    // Delay strictly between 0 and InpMaxDelaySeconds (e.g., 20)
    int delay = MathRand() % (InpMaxDelaySeconds * 1000); // ms conversion
    if(delay < 100) delay = 100; // Min 100ms safety

    Print("Signal accepted. Starting timer: ", delay, " ms (Max: ", InpMaxDelaySeconds, "s)");
    if(EventSetMillisecondTimer(delay))
    {
        TimerActive = true;
    }
    else
    {
        Print("Timer Set Failed! Executing immediately.");
        // Fallback: execute immediately manually if timer fails
        TimerActive = true;
        OnTimer();
    }
}

// Trend Calculation
ENUM_TREND_DIR CalculateTrend(int n)
{
    double sumBull = 0;
    double sumBear = 0;

    for(int i=1; i<=n; i++)
    {
        double c = iClose(_Symbol, _Period, i);
        double o = iOpen(_Symbol, _Period, i);

        if(c > o) sumBull += (c - o);       // Green Body
        else      sumBear += (o - c);       // Red Body
    }

    // "Trend Teyidi" logic:
    // If we look for BUY, we want to see that buyers were generally stronger or present
    // even if price fell recently.
    if(sumBull > sumBear) return TREND_UP;
    if(sumBear > sumBull) return TREND_DOWN;
    return TREND_NONE;
}

// Manage Exits based on Momentum (Time vs Profit)
void ManageExits()
{
    int total = PositionsTotal();
    for(int i=total-1; i>=0; i--)
    {
        if(PositionGetSymbol(i) == _Symbol && PositionGetInteger(POSITION_MAGIC) == MagicNumber)
        {
            ulong ticket = PositionGetInteger(POSITION_TICKET);
            double profit = PositionGetDouble(POSITION_PROFIT);
            datetime openTime = (datetime)PositionGetInteger(POSITION_TIME);
            long elapsedSeconds = TimeCurrent() - openTime;
            long elapsedMinutes = elapsedSeconds / 60;

            double targetProfit = InpTP_Fast; // Default to Fast Target

            // If time threshold passed, downgrade target to Slow Target
            if(elapsedMinutes >= InpMomentumTime)
            {
                targetProfit = InpTP_Slow;
            }

            if(profit >= targetProfit)
            {
                Print("Dynamic TP Hit. Ticket: ", ticket, " | Time: ", elapsedMinutes, "m | Profit: ", profit, " >= Target: ", targetProfit);
                Trade.PositionClose(ticket);
            }
        }
    }
}

// New Bar Check
bool IsNewBar()
{
    static datetime last_time = 0;
    datetime current_time = iTime(_Symbol, _Period, 0);
    if(last_time != current_time)
    {
        last_time = current_time;
        return true;
    }
    return false;
}
