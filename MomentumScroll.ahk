#Requires AutoHotkey v2.0
#SingleInstance Force
Persistent
 
; ============================================================================
; MomentumScroll.ahk - macOS / iOS style smooth, inertial mouse-wheel scrolling
; Version 1.5.1
; Copyright (c) 2026 Dylan Maxwell Reilly
; SPDX-License-Identifier: MIT
; Licensed under the MIT License; see the LICENSE file in the repository root.
;
; Written for AutoHotkey v2 (https://www.autohotkey.com/), a separate project
; licensed under GPLv2. This script is not affiliated with or endorsed by the
; AutoHotkey project.
;
;
;  How it works
;  ------------
;  Every wheel notch adds an "impulse" of velocity. A glide loop integrates that
;  velocity into small high-resolution wheel events while friction bleeds the
;  velocity off exponentially (so it glides to a stop like macOS).
;
;  The *rate* of incoming notches decides how hard each notch hits:
;     - leisurely scrolling  -> small, controlled steps, almost no momentum
;     - fast spinning        -> bigger steps, momentum builds up to a maximum
;
;  Hotkey: Ctrl+Alt+S toggles the script on/off (change ToggleHotkey below).
;  Ctrl/Alt/Shift/Win + wheel always pass through untouched (zoom, h-scroll...).
; ============================================================================
try
{
    TraySetIcon("MomentumScroll.ico")
}
 
; ============================================================================
;  TUNABLE CONSTANTS  (defaults aim for a macOS-like feel)
;
;  These are the DEFAULTS. Most of them can also be changed from the settings GUI
;  (tray icon > Settings...), which saves to MomentumScroll.ini next to this script;
;  values from that file override these at startup.
; ============================================================================
 
; --- Exclusions ---------------------------------------------------------------
; While the mouse is over a matching window, wheel input is passed through to the
; application completely untouched (no smoothing, no momentum).
; One list of rules; each rule is a pair  [type, text]  and a window is excluded if ANY
; rule matches. Matching is case-insensitive. The window checked is the top-level window
; under the mouse pointer (not the focused one).
;
;   By.Exe       executable name, exact match
;   By.Title     text contained anywhere in the window title
;   By.WinClass  window class name, exact match
;
; Tip: AutoHotkey's "Window Spy" (in its tray menu) shows a window's exe, title and class.
; Example:
;   Exclusions := [
;       [By.Exe, "blender.exe"],
;       [By.Title, "- Excel"],
;       [By.WinClass, "Notepad"]
;   ]
class By
{
    static Exe := 1
    static Title := 2
    static WinClass := 3
}
 
Exclusions := [
    [By.Exe, "AbioticFactor-Win64-Shipping.exe"]
]
 
; --- Distance per notch -----------------------------------------------------
; Distance (in "lines") a single, isolated notch glides in total.
; The actual value is interpolated between these two based on input speed.
MinLinesPerTick     := 3.0     ; slow/leisurely notches
MaxLinesPerTick     := 6.5     ; very fast notches
 
; --- Friction / decay ---------------------------------------------------------
; Fraction of velocity kept every 1/60th of a second (frame-rate independent).
; Closer to 1.0 = long floaty glide, lower = stops quickly.
;   0.93 snappy | 0.955 macOS-like | 0.975 very floaty
;Friction            := 0.955
Friction            := 0.940
 
; --- Update pacing ------------------------------------------------------------
; false = (recommended) emit a scroll event every TickMs milliseconds on a fixed
;         schedule. Wheel notches are handled the moment they arrive, so their
;         timing (and therefore the speed/momentum logic) stays accurate.
; true  = emit one event per display refresh by blocking on the DWM compositor.
;         In testing this made notch timing jumpy (notches get handled in
;         per-frame batches) and stuttered more, so it's off by default.
; Smaller TickMs = finer steps and less beat against the monitor refresh, at the
; cost of more wheel events per second. 4-8 is a good range.
SyncToDisplay       := false
TickMs              := 6
 
; --- Momentum -----------------------------------------------------------------
; Momentum is an extra multiplier on each notch's impulse (impulse * (1+momentum)).
MomentumBuildup     := 0.30    ; momentum gained per notch at full intensity
MaxMomentum         := 2.5     ; cap on momentum (2.5 => up to 3.5x impulse)
MomentumDecay       := 2.5     ; how fast momentum drains per second when you slow down
 
; --- Input rate -> acceleration relationship ---------------------------------
; "Intensity" (0..1) is computed from the smoothed notches-per-second:
;   rate <= RateSlow  -> intensity 0 (min lines, no momentum gain)
;   rate >= RateFast  -> intensity 1 (max lines, full momentum gain)
RateSlow            := 5       ; notches/sec considered "leisurely"
RateFast            := 30      ; notches/sec considered "fast"
RateCurve           := 1.5     ; >1 = boost kicks in later/more sharply, <1 = earlier
;RateSmoothing       := 0.5     ; 0..1, how quickly the measured rate follows input (lower = smoother)
RateSmoothing       := 0.3
GestureTimeoutMs    := 300     ; pause longer than this = new scroll gesture (rate resets)
 
; --- Limits & misc ------------------------------------------------------------
MaxVelocity         := 350     ; hard speed cap, lines/sec
StopVelocity        := 2.0     ; below this speed (lines/sec) the glide ends. 0.4 caused impreceptible creep
SystemLinesPerNotch := 3       ; Windows "lines per wheel notch" setting (default 3)
InvertDirection     := false   ; true = "natural scrolling" (content follows fingers)
StopOnClick         := true    ; any mouse button press halts the glide (like touching the trackpad)
SwallowReversalNotch := false  ; true = a notch in the opposite direction only brakes the glide (no scroll)
ReversalCarry       := 0.2     ; 0..1 fraction of the old speed carried into the new direction on a
                               ; reversal (0 = hard stop; higher = smaller dip, more "bounce")
ReversalConfirmNotches := 2    ; while gliding, this many opposite-direction notches in quick succession
                               ; are needed to count as a real reversal. A lone opposite notch (wheel
                               ; chatter / a flick that doesn't follow through) just takes one impulse
                               ; off the speed instead of collapsing it. 1 = react to the first notch.
ToggleHotkey        := "^!s"   ; enable/disable the effect 
 
; ============================================================================
;  IMPLEMENTATION  (you shouldn't need to edit below this line)
; ============================================================================
 
A_MaxHotkeysPerInterval := 99000000   ; don't trip flood warning when spinning the wheel
A_HotkeyInterval := 2000
 
; --- Settings: INI file + GUI ---------------------------------------------------
; Everything above is the default; MomentumScroll.ini (if present) overrides it here,
; before the derived values below are computed.
IniFile := A_ScriptDir "\MomentumScroll.ini"
hotkeysReady := false                 ; set once the wheel hotkeys exist
wheelState := "On"                    ; current On/Off state of the wheel hotkeys
overExcluded := false                 ; true while the mouse is over an excluded window
exclX := -1, exclY := -1, exclTick := 0
exclHwnd := 0, exclResult := false, exclVerdictTick := 0
settingsGui := ""
ui := Map()                           ; the settings window's controls, by name
RuleTypeLabels := ["Executable", "Title contains", "Window class"]   ; index = By.Exe / By.Title / By.WinClass
 
; The settings exposed in the GUI / INI. lo/hi = allowed range, dec = decimals.
SettingsSpec := [
    {key: "InvertDirection", type: "bool", section: "Direction",
        label: "Invert direction (natural scrolling)", hint: ""},
    {key: "MinLinesPerTick", type: "num", section: "Scroll distance per notch",
        label: "Minimum lines", lo: 0.5, hi: 50, dec: 1, hint: "slow, leisurely scrolling"},
    {key: "MaxLinesPerTick", type: "num", section: "Scroll distance per notch",
        label: "Maximum lines", lo: 0.5, hi: 100, dec: 1, hint: "very fast scrolling"},
    {key: "Friction", type: "num", section: "Glide",
        label: "Friction", lo: 0.8, hi: 0.995, dec: 3, hint: "higher = longer glide (0.93 snappy, 0.975 floaty)"},
    {key: "MaxMomentum", type: "num", section: "Momentum",
        label: "Momentum (maximum boost)", lo: 0, hi: 10, dec: 1, hint: "extra boost when spinning fast; 0 = none"},
    {key: "MomentumDecay", type: "num", section: "Momentum",
        label: "Momentum decay (per second)", lo: 0.1, hi: 20, dec: 1, hint: "higher = momentum fades faster"},
    {key: "RateSlow", type: "num", section: "Input speed (notches per second)",
        label: "Slow rate", lo: 1, hi: 100, dec: 1, hint: "at or below = minimum distance, no momentum"},
    {key: "RateFast", type: "num", section: "Input speed (notches per second)",
        label: "Fast rate", lo: 2, hi: 200, dec: 1, hint: "at or above = maximum distance and momentum"},
    {key: "MaxVelocity", type: "num", section: "Limits",
        label: "Maximum velocity (lines/sec)", lo: 10, hi: 3000, dec: 0, hint: "hard cap on scroll speed"}
]
HasExclusions := Exclusions.Length > 0
Defaults := Map()
InitSettings()
 
; Derived values
K := -Ln(Friction) * 60               ; continuous decay rate (1/sec)
DeltaPerLine := 120 / SystemLinesPerNotch   ; WHEEL_DELTA units per line
MinIntervalMs := 8                    ; caps measured rate for hi-res wheels
HasExclusions := Exclusions.Length > 0
ExclusionPollMs := 30                 ; how often the exclusion poller looks at the cursor (ms)
ExclusionRecheckMs := 250             ; re-evaluate the window under a still cursor / reuse a verdict this long
TargetRecheckMs := 100                ; idle safety-net recheck of the window under the mouse (ms)
 
; State
v := 0.0            ; signed velocity (lines/sec)
momentum := 0.0
rate := 0.0         ; smoothed notches/sec
accum := 0.0        ; fractional wheel-delta carry
curDir := 0
oppCount := 0      ; consecutive notches against the current direction
lastInput := 0.0
lastStep := 0.0
timerOn := false    ; true while a glide is active
loopRunning := false ; true while GlideLoop is alive
enabled := true
lastHwnd := 0       ; window under the mouse when the glide started
lastX := 0          ; cursor position at the last window check
lastY := 0
lastCheck := 0.0
 
; Reusable INPUT struct for SendInput (mouse wheel).
; dwExtraInfo carries AutoHotkey's own "ignore" marker so our injected events
; do not re-trigger the WheelUp/WheelDown hotkeys below.
global inpSize := (A_PtrSize = 8) ? 40 : 28
global mBase := (A_PtrSize = 8) ? 8 : 4
global inp := Buffer(inpSize, 0)
NumPut("UInt", 0, inp, 0)                                    ; INPUT_MOUSE
NumPut("UInt", 0x0800, inp, mBase + 12)                      ; MOUSEEVENTF_WHEEL
NumPut("UPtr", 0xFFC3D44F, inp, mBase + ((A_PtrSize = 8) ? 24 : 20))
 
DllCall("winmm\timeBeginPeriod", "UInt", 1)                  ; 1 ms timer resolution
OnExit((*) => DllCall("winmm\timeEndPeriod", "UInt", 1))
 
; --- Anti-hitch measures ------------------------------------------------------
; (kept ABOVE the hotkey definitions so they are certain to run at startup)
ProcessSetPriority("High")                                   ; win scheduling fights under CPU load
 
; Windows 11 silently ignores timeBeginPeriod (and may throttle) for processes with
; no visible window, which makes timing jittery. Opt out of that throttling.
try
{
    state := Buffer(12, 0)
    NumPut("UInt", 1, state, 0)        ; Version = PROCESS_POWER_THROTTLING_CURRENT_VERSION
    NumPut("UInt", 0x5, state, 4)      ; ControlMask = EXECUTION_SPEED | IGNORE_TIMER_RESOLUTION
    NumPut("UInt", 0, state, 8)        ; StateMask = 0 -> throttling disabled for both
    DllCall("SetProcessInformation", "Ptr", DllCall("GetCurrentProcess", "Ptr"),
            "Int", 4, "Ptr", state, "UInt", 12)              ; 4 = ProcessPowerThrottling
}
 
Hotkey(ToggleHotkey, ToggleScript)
 
; The wheel hotkeys are UNCONDITIONAL: the mouse hook decides on its own, so there is
; no round trip to the script's main thread for every wheel event (a #HotIf expression
; needs one, which adds latency/contention during rapid wheel input and showed up as
; stutter). Per-window exclusions are handled differently: a light poller (see
; PollExclusions) notices when the mouse enters/leaves an excluded window and simply
; turns the wheel hotkeys Off/On. While they're Off, wheel input reaches the
; application completely natively.
ValidateExclusions()
RegisterWheelHotkeys()
hotkeysReady := true
UpdateExclusionPolling()
 
A_TrayMenu.Add()
A_TrayMenu.Add("Settings...", ShowSettings)
A_TrayMenu.Default := "Settings..."
 
RegisterWheelHotkeys()
{
    Hotkey("WheelUp", (*) => OnWheel(1), "On")
    Hotkey("WheelDown", (*) => OnWheel(-1), "On")
}
 
; The wheel hotkeys are active only while the script is enabled AND the mouse is not
; over an excluded window.
ApplyWheelState()
{
    global wheelState
    want := (enabled && !overExcluded) ? "On" : "Off"
    if (want = wheelState)
    {
        return
    }
    wheelState := want
    Hotkey("WheelUp", want)
    Hotkey("WheelDown", want)
}
 
; Any mouse button press stops the glide. The "~" lets the click pass through normally.
~LButton::OnClick()
~RButton::OnClick()
~MButton::OnClick()
~XButton1::OnClick()
~XButton2::OnClick()
 
 
; Start/stop the exclusion poller to match the current Exclusions list.
UpdateExclusionPolling()
{
    global overExcluded
    if HasExclusions
    {
        SetTimer(PollExclusions, ExclusionPollMs)
        PollExclusions(true)
    }
    else
    {
        SetTimer(PollExclusions, 0)
        overExcluded := false
        ApplyWheelState()
    }
}
 
; Runs every ExclusionPollMs. Normally it costs one GetCursorPos (a memory read) and
; returns; only when the cursor moved (or every ExclusionRecheckMs) does it ask which
; window is under it, and a window's verdict is reused so the expensive process/title
; lookups stay rare. When the verdict flips, the wheel hotkeys are switched Off/On.
; (Entering an excluded window can therefore be smoothed for up to ExclusionPollMs.)
PollExclusions(force := false)
{
    global overExcluded, exclX, exclY, exclTick, exclHwnd, exclResult, exclVerdictTick
    static pt := Buffer(8, 0)
    DllCall("GetCursorPos", "Ptr", pt)
    x := NumGet(pt, 0, "Int"), y := NumGet(pt, 4, "Int")
    now := A_TickCount
    if (!force 
        && x = exclX 
        && y = exclY 
        && now - exclTick < ExclusionRecheckMs)
    {
        return
    }
    exclX := x, exclY := y, exclTick := now
    t0 := QPC()
    try
    {
        MouseGetPos(, , &hwnd)
        if (force 
            || hwnd != exclHwnd 
            || now - exclVerdictTick >= ExclusionRecheckMs)
        {
            exclResult := IsExcludedWindow(hwnd)
            exclHwnd := hwnd
            exclVerdictTick := now
        }
    }
    catch
    {
        exclResult := false               ; can't inspect the window: smooth as usual
    }
    if (exclResult != overExcluded)
    {
        overExcluded := exclResult
        ApplyWheelState()
    }
}
 
IsExcludedWindow(hwnd)
{
    id := "ahk_id " hwnd
    attrs := Map()                      ; each window property is fetched at most once per call
    for rule in Exclusions
    {
        kind := rule[1], text := rule[2]
        if (text = "")
        {
            continue
        }
        if !attrs.Has(kind)
        {
            attrs[kind] := GetWindowAttr(kind, id)
        }
        value := attrs[kind]
        if (kind = By.Title)
        {
            if InStr(value, text)       ; InStr is case-insensitive by default
                return true
        }
        else if (StrLower(value) = StrLower(text))
        {
            return true
        }
    }
    return false
}
 
GetWindowAttr(kind, id)
{
    switch kind
    {
        case By.Exe:      return WinGetProcessName(id)
        case By.Title:    return WinGetTitle(id)
        case By.WinClass: return WinGetClass(id)
    }
    return ""
}
 
; Catch typos in the Exclusions list at startup instead of silently ignoring them.
ValidateExclusions()
{
    for i, rule in Exclusions
    {
        if !(rule is Array) 
            || rule.Length != 2
            || !IsInteger(rule[1])
            || rule[1] < By.Exe
            || rule[1] > By.WinClass
            || !(rule[2] is String)
        {
            MsgBox("Exclusions entry #" i " is invalid.`n`n"
                 . 'Each entry must look like  [By.Exe, "game.exe"],  [By.Title, "text"]  or  [By.WinClass, "class"].',
                   "MomentumScroll", "Iconx")
            ExitApp
        }
    }
}
 
; "Did the window under the mouse change?" test, used to cancel a glide when the
; pointer moves onto another window, so the momentum never carries over into it.
;
; It's driven by cursor MOVEMENT rather than a timer, so it doesn't depend on frame
; or input rate: every frame does one GetCursorPos (a plain memory read, ~free), and
; only if the cursor actually moved does it ask which window is under it. The very
; next frame after any movement therefore sees the change, and a still cursor costs
; nothing. TargetRecheckMs is just a slow safety net for the rare case where a
; window appears/moves under a stationary cursor.
CheckTargetChanged(now)
{
    global lastHwnd, lastX, lastY, lastCheck
    static pt := Buffer(8, 0)
    DllCall("GetCursorPos", "Ptr", pt)
    x := NumGet(pt, 0, "Int"), y := NumGet(pt, 4, "Int")
    moved := (x != lastX || y != lastY)
    if (!moved && lastHwnd != 0 && now - lastCheck < TargetRecheckMs)
    {
        return false
    }
    lastX := x, lastY := y, lastCheck := now
    t0 := QPC()
    try
    {
        MouseGetPos(, , &hwnd)
    }
    catch
    {
        return false
    }
    if (lastHwnd = 0)                   ; first sample of a glide = baseline only
    {
        lastHwnd := hwnd
        return false
    }
    if (hwnd = lastHwnd)
    {
        return false
    }
    lastHwnd := hwnd
    return true
}
 
OnWheel(dir)
{
    global v, momentum, rate, accum, curDir, oppCount, lastInput, lastStep, timerOn
    global loopRunning, lastHwnd, lastCheck
    Critical
    if InvertDirection
        dir := -dir
 
    now := QPC()
    dt := now - lastInput
    lastInput := now
 
    if (dir != curDir)
    {
        oppCount += 1
        ; While gliding, a lone notch against the current direction is treated as
        ; tentative (wheel chatter, or a flick that doesn't follow through): it simply
        ; subtracts one impulse from the speed below. Only ReversalConfirmNotches in
        ; quick succession count as a real reversal. Idle or after a pause, a notch
        ; in a new direction is just a new gesture and takes effect immediately.
        tentative := timerOn && dt <= GestureTimeoutMs && oppCount < ReversalConfirmNotches
        if !tentative
        {
            curDir := dir
            oppCount := 0
            ; Optional old behavior: the reversing notch only brakes, it doesn't scroll.
            if (SwallowReversalNotch && timerOn)
            {
                StopGlide()
                return
            }
            ; Confirmed reversal: cancel the old direction's motion, but instead of
            ; dropping to zero (a stall followed by a slow ramp-up) carry a fraction of
            ; the old speed into the new direction...
            v := dir * ReversalCarry * Abs(v)
            accum := 0.0
            ; ...and keep momentum when the reversal is quick, because it measures how
            ; hard you're spinning the wheel, not which way. A slow, deliberate reversal
            ; (longer than GestureTimeoutMs) counts as a fresh gesture instead.
            if (dt > GestureTimeoutMs)
            {
                momentum := 0.0
            }
        }
    }
    else
    {
        oppCount := 0
    }
 
    ; Notch-rate tracking. The measured rate is deliberately kept across a reversal
    ; so quick back-and-forth scrolling stays responsive instead of restarting slow.
    if (dt > GestureTimeoutMs)
    {
        rate := 0.0                       ; new gesture; leftover momentum keeps draining
    }
    else
    {
        inst := 1000 / Max(dt, MinIntervalMs)
        rate := (rate = 0) ? inst * RateSmoothing : rate + RateSmoothing * (inst - rate)
    }
 
    ; Input rate -> intensity (0..1)
    intensity := Clamp((rate - RateSlow) / (RateFast - RateSlow), 0, 1) ** RateCurve
 
    ; Distance for this notch, boosted by built-up momentum
    lines := MinLinesPerTick + (MaxLinesPerTick - MinLinesPerTick) * intensity
    impulse := lines * K * (1 + momentum)   ; v0 = distance * k  =>  glide distance = lines
 
    momentum := Min(MaxMomentum, momentum + MomentumBuildup * intensity)
    v := Clamp(v + dir * impulse, -MaxVelocity, MaxVelocity)
 
    if !timerOn
    {
        timerOn := true
        lastStep := now
        lastHwnd := 0, lastCheck := 0.0       ; re-baseline the target-window check
    }
    if !loopRunning
    {
        loopRunning := true
        ; Start the loop thread at the DEFAULT priority (0). Hotkey threads run at
        ; priority 0 too, and a lower-priority thread can't interrupt a higher one,
        ; so giving this long-running loop priority 1 would block every wheel notch
        ; until the glide ended.
        SetTimer(GlideLoop, -1)
    }
}
 
; The glide loop. Runs as its own thread for as long as a glide is active.
; With SyncToDisplay it blocks on the compositor so each Step() lands right after
; a screen refresh; otherwise it just sleeps TickMs.
GlideLoop()
{
    global loopRunning
    nextTick := QPC()
    while true
    {
        if SyncToDisplay
        {
            t0 := QPC()
            DllCall("dwmapi\DwmFlush")
            if (QPC() - t0 < 1)           ; returned instantly (display off/locked?) -> don't spin
            {
                Sleep(8)
            }
        }
        else
        {
            ; Fixed schedule: each frame is due TickMs after the previous *due time*,
            ; not after the previous frame finished, so Sleep() overshoot and the time
            ; spent in Step() don't accumulate into uneven spacing.
            nextTick += TickMs
            wait := nextTick - QPC()
            if (wait > 0)
            {
                Sleep(Round(wait))        ; also services wheel/click hotkeys while waiting
            }
            else if (wait < -3 * TickMs)
            {
                nextTick := QPC()         ; fell far behind (system hiccup): resync, don't burst
            }
        }
        tWake := QPC()
        Sleep(0)                          ; let any pending wheel/click hotkeys run first
        tDrain := QPC()
 
        Critical
        if !timerOn
        {
            loopRunning := false          ; checked + cleared atomically (Critical)
            return
        }
        Step()
        Critical "Off"
    }
}
 
; One animation frame. Always called from GlideLoop (which holds Critical).
Step()
{
    global v, momentum, accum, lastStep
    now := QPC()
    rawDt := now - lastStep
    dt := Min(rawDt / 1000, 0.05)
    lastStep := now
 
    ; Stop when the pointer moves to a different window
    if CheckTargetChanged(now)
    {
        StopGlide()
        return
    }
 
    decay := Exp(-K * dt)
    v *= decay
    momentum *= Exp(-MomentumDecay * dt)
    if (momentum < 0.001)
    {
        momentum := 0.0
    }
 
    if (Abs(v) < StopVelocity)
    {
        StopGlide()
        return
    }
 
    accum += v * dt * DeltaPerLine
    ; Skip sub-pixel-sized wheel events. Was causing issues with some apps (e.g., Firefox)
    ; when an input was given during tail end of animation.
    if (Abs(accum) >= 4)              
    {
        whole := (accum >= 0) ? Floor(accum) : Ceil(accum)
        accum -= whole
        SendWheel(whole)
    }
}
 
SendWheel(delta)
{
    NumPut("Int", delta, inp, mBase + 8)                     ; mouseData
    DllCall("SendInput", "UInt", 1, "Ptr", inp, "Int", inpSize)
}
 
OnClick()
{
    if StopOnClick && timerOn
    {
        StopGlide()
    }
}
 
; Kill all velocity/momentum immediately. The glide loop notices timerOn=false
; and exits on its own.
StopGlide()
{
    global v, momentum, rate, accum, timerOn, oppCount
    Critical
    v := 0.0, momentum := 0.0, rate := 0.0, accum := 0.0
    oppCount := 0
    timerOn := false
}
 
 
ToggleScript(*)
{
    global enabled
    enabled := !enabled
    ApplyWheelState()
    if !enabled
    {
        StopGlide()
    }
    ToolTip("Momentum scrolling: " (enabled ? "ON" : "OFF"))
    SetTimer(() => ToolTip(), -1200)
}
 
Clamp(x, lo, hi) => Min(Max(x, lo), hi)
 
QPC()
{
    static freq := 0, buf := Buffer(8)
    if !freq
    {
        DllCall("QueryPerformanceFrequency", "Ptr", buf)
        freq := NumGet(buf, "Int64") / 1000
    }
    DllCall("QueryPerformanceCounter", "Ptr", buf)
    return NumGet(buf, "Int64") / freq   ; milliseconds
}
 
 
; ============================================================================
;  SETTINGS: apply / load / save / GUI
; ============================================================================
 
InitSettings()
{
    global Defaults
    Defaults := Map("InvertDirection", InvertDirection
                  , "MinLinesPerTick", MinLinesPerTick
                  , "MaxLinesPerTick", MaxLinesPerTick
                  , "Friction", Friction
                  , "MaxMomentum", MaxMomentum
                  , "MomentumDecay", MomentumDecay
                  , "RateSlow", RateSlow
                  , "RateFast", RateFast
                  , "MaxVelocity", MaxVelocity
                  , "Exclusions", CloneRules(Exclusions))
    ApplySettings(LoadSettings(), false)
}
 
; Push a settings Map into the live variables. Takes effect immediately.
ApplySettings(S, live := true)
{
    global InvertDirection, MinLinesPerTick, MaxLinesPerTick, Friction, MaxMomentum
    global MomentumDecay, RateSlow, RateFast, MaxVelocity, Exclusions, K, HasExclusions
    InvertDirection := S["InvertDirection"]
    MinLinesPerTick := S["MinLinesPerTick"]
    MaxLinesPerTick := S["MaxLinesPerTick"]
    Friction := S["Friction"]
    MaxMomentum := S["MaxMomentum"]
    MomentumDecay := S["MomentumDecay"]
    RateSlow := S["RateSlow"]
    RateFast := S["RateFast"]
    MaxVelocity := S["MaxVelocity"]
    Exclusions := CloneRules(S["Exclusions"])
    K := -Ln(Friction) * 60
    HasExclusions := Exclusions.Length > 0
    ; Start/stop/refresh the exclusion poller for the new list.
    if (live && hotkeysReady)
    {
        UpdateExclusionPolling()
    }
}
 
CloneRules(rules)
{
    out := []
    for r in rules
    {
        out.Push([r[1], r[2]])
    }
    return out
}
 
FormatNum(v, dec) => Format("{:." dec "f}", v)
 
RuleKindName(kind) => ["Exe", "Title", "WinClass"][kind]
 
RuleKindFromName(name)
{
    switch StrLower(name)
    {
        case "exe":      return By.Exe
        case "title":    return By.Title
        case "winclass": return By.WinClass
    }
    return 0
}
 
; "Exe|blender.exe" -> [By.Exe, "blender.exe"]  (returns "" if malformed)
ParseRule(raw)
{
    pos := InStr(raw, "|")
    if !pos
    {
        return ""
    }
    kind := RuleKindFromName(SubStr(raw, 1, pos - 1))
    text := SubStr(raw, pos + 1)
    if !kind || text = ""
    {
        return ""
    }
    return [kind, text]
}
 
; Defaults, overridden by whatever valid values the INI file holds.
LoadSettings()
{
    S := Map()
    for k, val in Defaults
    {
        S[k] := (val is Array) ? CloneRules(val) : val
    }
    if !FileExist(IniFile)
    {
        return S
    }
    try
    {
        for spec in SettingsSpec
        {
            raw := IniRead(IniFile, "Settings", spec.key, "")
            if (raw = "")
            {
                continue
            }
            if (spec.type = "bool")
            {
                S[spec.key] := (raw = "1" || StrLower(raw) = "true")
            }
            else if IsNumber(raw)
            {
                S[spec.key] := Clamp(Round(Number(raw), spec.dec), spec.lo, spec.hi)
            }
        }
        count := IniRead(IniFile, "Exclusions", "Count", "")
        if IsInteger(count) && count >= 0
        {
            rules := []
            Loop count
            {
                rule := ParseRule(IniRead(IniFile, "Exclusions", "Rule" A_Index, ""))
                if rule
                    rules.Push(rule)
            }
            S["Exclusions"] := rules
        }
    }
    if (S["MaxLinesPerTick"] < S["MinLinesPerTick"])
    {
        S["MaxLinesPerTick"] := S["MinLinesPerTick"]
    }
    if (S["RateFast"] <= S["RateSlow"])
    {
        S["RateFast"] := S["RateSlow"] + 1
    }
    return S
}
 
SaveSettings(S)
{
    try
    {
        if !FileExist(IniFile)
        {
            FileAppend("[Settings]`r`n", IniFile, "UTF-16")     ; UTF-16 so non-ASCII window titles survive
        }
        for spec in SettingsSpec
        {
            val := (spec.type = "bool") ? (S[spec.key] ? "1" : "0") : FormatNum(S[spec.key], spec.dec)
            IniWrite(val, IniFile, "Settings", spec.key)
        }
        try IniDelete(IniFile, "Exclusions")
        IniWrite(S["Exclusions"].Length, IniFile, "Exclusions", "Count")
        for i, rule in S["Exclusions"]
        {
            IniWrite(RuleKindName(rule[1]) "|" rule[2], IniFile, "Exclusions", "Rule" i)
        }
        return true
    }
    catch as e
    {
        MsgBox("The settings were applied but could not be saved to:`n" IniFile "`n`n" e.Message,
               "MomentumScroll", "Iconx")
        return false
    }
}
 
; ----------------------------------------------------------------------------
;  Settings window
; ----------------------------------------------------------------------------
ShowSettings(*)
{
    global settingsGui, ui
    if settingsGui
    {
        settingsGui.Show()
        return
    }
    g := Gui(, "MomentumScroll Settings")
    g.SetFont("s9", "Segoe UI")
    g.OnEvent("Close", CloseSettings)
    g.OnEvent("Escape", CloseSettings)
    ui := Map()
 
    section := ""
    for spec in SettingsSpec
    {
        if (spec.section != section)
        {
            section := spec.section
            g.SetFont("bold")
            g.AddText("xm y+14 w620", section)
            g.SetFont("norm")
        }
        if (spec.type = "bool")
        {
            ui[spec.key] := g.AddCheckbox("xm w620", spec.label)
        }
        else
        {
            g.AddText("xm w210 h22 +0x200", spec.label)
            ui[spec.key] := g.AddEdit("x+8 yp w80 h22 Right")
            g.AddText("x+10 yp w320 h22 +0x200 cGray"
                    , spec.hint "  (default " FormatNum(Defaults[spec.key], spec.dec) ")")
        }
    }
 
    g.SetFont("bold")
    g.AddText("xm y+16 w620", "Exclusions")
    g.SetFont("norm")
    g.AddText("xm w620", "Wheel input is passed through untouched while the mouse is over a matching window.")
    ui["lv"] := g.AddListView("xm w620 r6 -Multi", ["Type", "Text"])
    ui["lv"].ModifyCol(1, 120)
    ui["lv"].ModifyCol(2, 470)
    ui["type"] := g.AddDropDownList("xm w140 Choose1", RuleTypeLabels)
    ui["text"] := g.AddEdit("x+8 w250")
    g.AddButton("x+8 w60", "Add").OnEvent("Click", AddRule)
    g.AddButton("x+8 w150", "Pick from window...").OnEvent("Click", PickWindow)
    g.AddButton("xm w140", "Remove selected").OnEvent("Click", RemoveRule)
 
    g.AddButton("xm y+20 w130", "Reset to defaults").OnEvent("Click", SettingsReset)
    g.AddButton("x+250 w110 Default", "Save").OnEvent("Click", SettingsSave)
    g.AddButton("x+8 w110", "Cancel").OnEvent("Click", CloseSettings)
 
    PopulateSettingsGui(CurrentSettings())
    settingsGui := g
    g.Show()
}
 
CurrentSettings()
{
    return Map("InvertDirection", InvertDirection
             , "MinLinesPerTick", MinLinesPerTick
             , "MaxLinesPerTick", MaxLinesPerTick
             , "Friction", Friction
             , "MaxMomentum", MaxMomentum
             , "MomentumDecay", MomentumDecay
             , "RateSlow", RateSlow
             , "RateFast", RateFast
             , "MaxVelocity", MaxVelocity
             , "Exclusions", Exclusions)
}
 
PopulateSettingsGui(S)
{
    for spec in SettingsSpec
    {
        if (spec.type = "bool")
        {
            ui[spec.key].Value := S[spec.key] ? 1 : 0
        }
        else
        {
            ui[spec.key].Value := FormatNum(S[spec.key], spec.dec)
        }
    }
    lv := ui["lv"]
    lv.Delete()
    for rule in S["Exclusions"]
    {
        lv.Add("", RuleTypeLabels[rule[1]], rule[2])
    }
}
 
; Validate the window's fields; returns a settings Map, or "" after showing an error.
ReadSettingsGui()
{
    S := Map()
    for spec in SettingsSpec
    {
        ctrl := ui[spec.key]
        if (spec.type = "bool")
        {
            S[spec.key] := ctrl.Value ? true : false
            continue
        }
        txt := Trim(ctrl.Value)
        if !IsNumber(txt)
        {
            MsgBox(spec.label " must be a number (use . as the decimal separator).", "MomentumScroll", "Icon!")
            ctrl.Focus()
            return ""
        }
        val := Round(Number(txt), spec.dec)
        if (val < spec.lo || val > spec.hi)
        {
            MsgBox(spec.label " must be between " spec.lo " and " spec.hi ".", "MomentumScroll", "Icon!")
            ctrl.Focus()
            return ""
        }
        S[spec.key] := val
    }
    if (S["MaxLinesPerTick"] < S["MinLinesPerTick"])
    {
        MsgBox("Maximum lines must be at least the minimum lines.", "MomentumScroll", "Icon!")
        ui["MaxLinesPerTick"].Focus()
        return ""
    }
    if (S["RateFast"] <= S["RateSlow"])
    {
        MsgBox("The fast rate must be greater than the slow rate.", "MomentumScroll", "Icon!")
        ui["RateFast"].Focus()
        return ""
    }
    rules := []
    Loop ui["lv"].GetCount()
    {
        rules.Push([RuleTypeLabelToKind(ui["lv"].GetText(A_Index, 1)), ui["lv"].GetText(A_Index, 2)])
    }
    S["Exclusions"] := rules
    return S
}
 
RuleTypeLabelToKind(label)
{
    for i, l in RuleTypeLabels
    {
        if (l = label)
        {
            return i
        }
    }
    return By.Exe
}
 
SettingsSave(*)
{
    S := ReadSettingsGui()
    if !S
    {
        return
    }
    ApplySettings(S)
    if SaveSettings(S)
    {
        CloseSettings()
    }
}
 
SettingsReset(*)
{
    PopulateSettingsGui(Defaults)         ; only fills the fields; nothing is saved until you press Save
}
 
CloseSettings(*)
{
    global settingsGui
    ToolTip()
    settingsGui.Destroy()
    settingsGui := ""
}
 
AddRule(*)
{
    text := Trim(ui["text"].Value)
    if (text = "")
    {
        return
    }
    ui["lv"].Add("", RuleTypeLabels[ui["type"].Value], text)
    ui["text"].Value := ""
    ui["text"].Focus()
}
 
RemoveRule(*)
{
    row := ui["lv"].GetNext(0)
    if row
    {
        ui["lv"].Delete(row)
    }
}
 
; Fill the text box from whatever window is under the mouse 3 seconds from now.
PickWindow(*)
{
    ToolTip("Hover over the window to exclude... (3 seconds)")
    SetTimer(DoPickWindow, -3000)
}
 
DoPickWindow()
{
    ToolTip()
    if !settingsGui
    {
        return
    }
    MouseGetPos(, , &h)
    try
    {
        id := "ahk_id " h
        switch ui["type"].Value
        {
            case By.Exe:      picked := WinGetProcessName(id)
            case By.Title:    picked := WinGetTitle(id)
            case By.WinClass: picked := WinGetClass(id)
        }
        ui["text"].Value := picked
    }
}
 