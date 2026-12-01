<#
.SYNOPSIS
    EVE Online daily-gift claimer - standalone, reliable (numpy image matching).

.DESCRIPTION
    Launches the EVE client from the launcher, finds the Daily Login Campaigns
    "Claim" button by image match, and claims it, then closes the client.
    Run in your INTERACTIVE desktop session, as Administrator.

    Does NOT use Auto Macro Recorder - AMR's matcher wouldn't match the small text
    buttons. Matches physical-resolution templates with numpy (85-100% live).

    Requires: Python with numpy+PIL (see $PyExe), templates\*.png, tools\match.py.

.PARAMETER Test
    DRY RUN: find the Claim button and show a "FOUND" box, but do NOT click (no claim
    spent). Without it, the default is to CLAIM FOR REAL.
.PARAMETER SelectedOnly
    Only the currently-selected account. Without it, the default is to sweep EVERY
    account in the launcher (accounts are found by matching the generic per-account
    icon, so the count auto-adapts - add/remove accounts, or run on another PC).

.EXAMPLE
    .\src\Claim-DailyGifts.ps1                # CLAIM FOR REAL, every account (default)
.EXAMPLE
    .\src\Claim-DailyGifts.ps1 -Test          # dry run (no clicking), every account
.EXAMPLE
    .\src\Claim-DailyGifts.ps1 -SelectedOnly  # claim only the currently-selected account
#>
[CmdletBinding()]
param(
    [switch] $Test,          # DRY RUN: find Claim, show a box, click nothing (default: claim for real)
    [switch] $SelectedOnly,  # only the selected account (default: sweep ALL accounts)
    [switch] $Real,          # legacy / explicit "real" (real is the default anyway)
    [switch] $All,           # legacy / explicit "all"  (all is the default anyway)
    [int]    $PopupSeconds     = 10,
    [int]    $ClientTimeoutSec = 180,   # slow/late client launches (esp. the 5th in a row) need headroom
    [switch] $NoLaunch,
    [switch] $NoRun            # dot-source the functions without running (for testing)
)

$ErrorActionPreference = 'Stop'
# Defaults: CLAIM FOR REAL, ALL accounts. Opt out with -Test and/or -SelectedOnly.
$Test = $Test -and -not $Real      # -Real forces real even if -Test was also given
$Real = -not $Test
$All  = -not $SelectedOnly          # sweeping all accounts is the default; -SelectedOnly limits to one

# Base dir works whether this runs as src\Claim-DailyGifts.ps1 OR as a compiled .exe at the
# project root. Root = whichever of (base, base's parent) actually holds the templates folder.
$base = if ($PSScriptRoot) { $PSScriptRoot }
        else { Split-Path -Parent ([System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName) }
$Root = $base
if (-not (Test-Path (Join-Path $Root 'templates'))) {
    $parent = Split-Path -Parent $base
    if ($parent -and (Test-Path (Join-Path $parent 'templates'))) { $Root = $parent }
}
$Tpl  = Join-Path $Root 'templates'
$Cap  = Join-Path $Root 'captures'
$Match = Join-Path $Root 'tools\match.py'
if (-not (Test-Path $Cap)) { New-Item -ItemType Directory -Path $Cap -Force | Out-Null }

# Python with numpy + PIL. Override with $env:EVE_PYEXE; otherwise pick the first candidate
# (PATH python, then per-user Python installs) that can actually import numpy + PIL. Some
# machines have a python on PATH that lacks numpy (e.g. another tool's venv), so we must
# verify, not just take the first python found.
$PyExe = $null
$pyCands = @()
if ($env:EVE_PYEXE) { $pyCands += $env:EVE_PYEXE }
$pathPy = (Get-Command python.exe -ErrorAction SilentlyContinue | Select-Object -First 1).Source
if ($pathPy) { $pyCands += $pathPy }
$pyCands += @(Get-ChildItem "$env:LOCALAPPDATA\Programs\Python\Python*\python.exe" -ErrorAction SilentlyContinue |
              Sort-Object FullName -Descending | Select-Object -Expand FullName)
foreach ($c in ($pyCands | Select-Object -Unique)) {
    if (-not $c) { continue }
    try { & $c -c 'import numpy, PIL' 2>$null | Out-Null } catch { continue }
    if ($LASTEXITCODE -eq 0) { $PyExe = $c; break }
}
if (-not $PyExe) { $PyExe = if ($env:EVE_PYEXE) { $env:EVE_PYEXE } else { 'python' } }

# EVE launcher exe. Classic installs live at C:\EVE; the current Windows one-click
# installer puts it under %LOCALAPPDATA%\eve-online\app-<ver>. Pick whichever exists
# (override with $env:EVE_LAUNCHER). $null is fine: if the launcher is already running we
# never need the path, and if it isn't we warn instead of crashing.
$LauncherExe = $null
$lCands = @()
if ($env:EVE_LAUNCHER) { $lCands += $env:EVE_LAUNCHER }
$lCands += 'C:\EVE\eve-online.exe'
$lCands += @(Get-ChildItem "$env:LOCALAPPDATA\eve-online\app-*\eve-online.exe" -ErrorAction SilentlyContinue |
             Sort-Object FullName -Descending | Select-Object -Expand FullName)
foreach ($c in $lCands) { if ($c -and (Test-Path $c)) { $LauncherExe = $c; break } }
$LauncherArgs = '--product=eve-online'

# ---- Resolution independence -------------------------------------------------
# Nothing below is an absolute screen coordinate. Every click target and search
# region is a FRACTION of the relevant window's client (content) area, converted to
# pixels at runtime from the live window rect. Templates are matched at a scale factor
# derived from measured-size / reference-size, so the same images match whatever the
# launcher/client is rendered at (DPI scaling, different resolution). Reference sizes =
# the window content sizes the templates were authored at.
$LauncherRefW = 1556; $LauncherRefH = 883     # EVE launcher content area (measured)
$ClientRefW   = 1920; $ClientRefH   = 1080    # char-select client (fullscreen 1080p)

$ClaimTpls   = @('daily_claim.png')
$YesTpls     = @('quit_yes.png', 'quit_yes_p10.png')   # 2nd = native capture for wider (2560-px) clients
$PlayNowTpl  = 'play_now.png'
$CharSelTpl  = 'charselect.png'   # the "EVE ONLINE" logo at char-select top-centre (loaded-screen anchor)

# Fractional regions (x0,y0,x1,y1 as fractions of the owning window's content rect).
$PlayNowFrac = @(0.42, 0.36, 0.82, 0.66)       # launcher: PLAY NOW button area (wide: the
                                                 # button's vertical position varies by build)

# In-CLIENT popups (Daily "Claim", Quit "Yes") are horizontally CENTRED and a FIXED pixel size, so
# a button sits a fixed px OFFSET from the client centre regardless of client width or how many
# monitors the client spans - NOT at a fixed fraction (that fails once the client is wider than the
# 1080p reference, or maximised across a dual-monitor desktop). So we search a small box anchored to
# the client CENTRE: x = centre + [xOffLo, xOffHi] px, with a fractional Y band (the vertical
# position does scale with resolution). A small, centre-anchored box also keeps the match FAST even
# though Get-Shot captures the whole (possibly 5120-wide) virtual desktop. @(xOffLo,xOffHi,fy0,fy1):
$ClaimBox = @(40, 600, 0.69, 0.80)      # "Claim": bottom-right of the centred Daily popup (right of centre)
$YesBox   = @(-430, 110, 0.44, 0.68)    # Quit "Yes": in the centred confirm dialog (just left of centre)
$CharSelBox = @(-230, 230, 0.02, 0.22)  # "EVE ONLINE" logo: centred, near the top of the char-select screen

# Once the char-select screen is confirmed loaded, the Daily popup (if any) is already up or
# never coming, so only wait this many more seconds for it rather than the full client timeout.
$CharSelGraceSec = 20

# Account detection: match the per-account SUBSCRIPTION BADGE - the Omega/Alpha hexagon
# shown on EVERY account row. This is present on every launcher build, unlike the old
# person-in-hexagon icon which some launchers (e.g. ones that show account names as text)
# don't render. Every row has exactly one badge (Omega OR Alpha), so the combined match
# count = number of accounts, stable top-to-bottom. Portable: no per-account images.
$OmegaTpl    = 'omega.png'
$AlphaTpl    = 'alpha.png'
$BadgeFrac   = @(0.44, 0.08, 0.54, 0.74)        # launcher: NARROW badge column (x~0.49 on
                                                 # every launcher) - keeps the scale-1 match fast
$BadgeTol    = 24                                # tight enough to keep Omega and Alpha distinct
$BadgeThresh = 0.76                              # self ~1.0; cross-machine ~0.81 (X/Y filter cleans noise)
$BadgeScales = @(0.8, 0.9, 1.0)                  # badge pixel size varies a little by launcher build

# Settle time after switching account (the launcher reflows; PLAY NOW must be ready).
$SwitchSettleMs = 2500

# Position cache: remember where each button was last found (as a fraction of its window's
# content rect) and, next run, look there FIRST in a tiny box (fast + accurate, full-res) -
# falling back to the full-region search only if that misses. Seeded with measured defaults.
$StateDir   = Join-Path $Root 'state'
$PosFile    = Join-Path $StateDir 'positions.json'
$DefaultPos = @{ play_now = @(618, 533); claim = @(668, 726); yes = @(425, 524) }  # permille of content rect

# ---------------------------------------------------------------- win32
if (-not ('EveIO' -as [type])) { Add-Type @"
using System;
using System.Runtime.InteropServices;
public struct RECT { public int Left, Top, Right, Bottom; }
public struct POINT { public int X, Y; }
public static class EveIO {
  [DllImport("user32.dll")] public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr c);
  [DllImport("user32.dll")] public static extern int GetSystemMetrics(int n);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool ClientToScreen(IntPtr h, ref POINT p);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int n);
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern void mouse_event(uint f, uint x, uint y, uint d, IntPtr e);
}
"@ }
foreach ($v in @(-4, -3)) { try { if ([EveIO]::SetThreadDpiAwarenessContext([IntPtr]$v) -ne [IntPtr]::Zero) { break } } catch {} }
# System.Drawing.Common on PowerShell 7, System.Drawing on Windows PowerShell 5.1.
$drawingOk = $false
foreach ($asm in @('System.Drawing.Common', 'System.Drawing')) {
    try { Add-Type -AssemblyName $asm -ErrorAction Stop; $drawingOk = $true; break } catch {}
}
if (-not $drawingOk) { throw 'Could not load System.Drawing (needed for screenshots).' }

# ---------------------------------------------------------------- helpers
function Log($m, $c = 'Gray') {
    $line = "{0}  {1}" -f (Get-Date -Format 'HH:mm:ss'), $m
    Write-Host $line -ForegroundColor $c
    try { Add-Content -Path (Join-Path $Cap 'run.log') -Value $line -ErrorAction Stop } catch {}
}

function Get-Shot([string]$path) {
    $x = [EveIO]::GetSystemMetrics(76); $y = [EveIO]::GetSystemMetrics(77)
    $w = [EveIO]::GetSystemMetrics(78); $h = [EveIO]::GetSystemMetrics(79)
    $b = New-Object System.Drawing.Bitmap($w, $h)
    $g = [System.Drawing.Graphics]::FromImage($b)
    $g.CopyFromScreen($x, $y, 0, 0, $b.Size)
    $b.Save($path, [System.Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $b.Dispose()
}

function Click([int]$x, [int]$y) {
    [EveIO]::SetCursorPos($x, $y) | Out-Null; Start-Sleep -Milliseconds 150
    [EveIO]::mouse_event(0x02, 0, 0, 0, [IntPtr]::Zero); Start-Sleep -Milliseconds 70
    [EveIO]::mouse_event(0x04, 0, 0, 0, [IntPtr]::Zero)
}

# Deliberate click for the EVE client's custom-rendered UI (Claim button): move the cursor
# ONTO the control first so its hover state registers, dwell, then a longer press+hold.
# A too-quick click (as in Click) can be ignored by the client's own input handling.
function Click-Firm([int]$x, [int]$y) {
    [EveIO]::SetCursorPos(($x - 35), ($y + 22)) | Out-Null; Start-Sleep -Milliseconds 140
    [EveIO]::SetCursorPos($x, $y) | Out-Null; Start-Sleep -Milliseconds 380          # dwell = hover
    [EveIO]::mouse_event(0x02, 0, 0, 0, [IntPtr]::Zero); Start-Sleep -Milliseconds 170   # press + hold
    [EveIO]::mouse_event(0x04, 0, 0, 0, [IntPtr]::Zero); Start-Sleep -Milliseconds 250
}

# Live content (client-area) rect of a window, in physical screen coords: @{X;Y;W;H}.
# Uses GetClientRect + ClientToScreen so borders/title-bar are excluded (stable anchor).
function Get-ContentRect($proc) {
    if (-not $proc) { return $null }
    $h = $proc.MainWindowHandle
    $cr = New-Object RECT; [EveIO]::GetClientRect($h, [ref]$cr) | Out-Null
    $w = $cr.Right - $cr.Left; $ht = $cr.Bottom - $cr.Top
    if ($w -le 0 -or $ht -le 0) {   # fallback to full window rect
        $wr = New-Object RECT; [EveIO]::GetWindowRect($h, [ref]$wr) | Out-Null
        return @{ X = $wr.Left; Y = $wr.Top; W = $wr.Right - $wr.Left; H = $wr.Bottom - $wr.Top }
    }
    $p = New-Object POINT; $p.X = 0; $p.Y = 0; [EveIO]::ClientToScreen($h, [ref]$p) | Out-Null
    return @{ X = $p.X; Y = $p.Y; W = $w; H = $ht }
}

# Convert a fractional region @(fx0,fy0,fx1,fy1) to an absolute pixel region in $rect.
function Get-Region($rect, [double[]]$frac) {
    return @(
        [int]($rect.X + $frac[0] * $rect.W), [int]($rect.Y + $frac[1] * $rect.H),
        [int]($rect.X + $frac[2] * $rect.W), [int]($rect.Y + $frac[3] * $rect.H)
    )
}

# Centre-anchored pixel region for a CENTRED, fixed-size in-client popup button (see $ClaimBox).
# x = client-centre + [box[0], box[1]] px; y = fractional band box[2]..box[3] of client height.
# Stable across client width / monitor span, and small => fast to match on a large capture.
function Get-CenterRegion($rect, [double[]]$box) {
    $cx = [int]($rect.X + $rect.W / 2)
    return @(($cx + [int]$box[0]), [int]($rect.Y + $box[2] * $rect.H),
             ($cx + [int]$box[1]), [int]($rect.Y + $box[3] * $rect.H))
}

# Format a number with a '.' decimal separator regardless of Windows locale (the user's
# may be comma-based); Python's float()/match.py expects '.'.
function Inv($d) { return ([double]$d).ToString('0.####', [Globalization.CultureInfo]::InvariantCulture) }

# tplscales string centred on the window's size ratio vs reference, so templates match
# whatever scale the UI is rendered at (fullscreen vs windowed client, DPI, resolution).
# Default 5 samples +/-20%; pass $mult for a lighter set. $null rect -> plain "1".
function Get-TplScales($rect, [int]$refW, [double[]]$mult = @(0.80, 0.90, 1.00, 1.10, 1.20)) {
    if (-not $rect -or $refW -le 0) { return '1' }
    $sf = [double]$rect.W / $refW
    return ($mult | ForEach-Object { Inv ($sf * $_) }) -join ','
}

function Find-Template([string]$shot, [string[]]$tpls, [int[]]$region, [double]$thresh = 0.80,
                       [int]$matchScale = 2, [int]$tol = 0, [string]$tplScales = '1') {
    $best = [pscustomobject]@{ Found = $false; Score = 0.0; X = 0; Y = 0 }
    foreach ($t in $tpls) {
        $tp = Join-Path $Tpl $t
        if (-not (Test-Path $tp)) { continue }
        $a = @($shot, $tp, $region[0], $region[1], $region[2], $region[3],
               '--thresh', (Inv $thresh), '--scale', $matchScale, '--tplscales', $tplScales)
        if ($tol -gt 0) { $a += @('--tol', $tol) }
        # Full-res (scale 1) matches of the centre-anchored button boxes are O(region x
        # template) and crawl on a wide capture (a 5120px dual-monitor desktop took ~49s per
        # call). Add a coarse locate-then-refine pass there: it finds the button on a /4
        # downsample, then this fine pass runs only in a small box around it - same score,
        # ~15x faster. Scale-2 matches are already cheap, so they skip it.
        if ($matchScale -le 1) { $a += @('--coarse', 4) }
        $out = & $PyExe $Match @a 2>&1
        $hit = $out | Select-String '^RESULT '
        if (-not $hit) { continue }
        if ($hit[0].ToString() -match 'found=(\d) score=([\d.]+) cx=(\d+) cy=(\d+)') {
            $score = 0.0
            [void][double]::TryParse($Matches[2], [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$score)
            if ($score -gt $best.Score) {
                $best = [pscustomobject]@{ Found = ([int]$Matches[1] -eq 1); Score = $score; X = [int]$Matches[3]; Y = [int]$Matches[4] }
            }
        }
    }
    return $best
}

# ---- position cache ----------------------------------------------------------
$script:Positions = @{}
function Load-Positions {
    foreach ($k in $DefaultPos.Keys) { $script:Positions[$k] = @{ fx = $DefaultPos[$k][0]; fy = $DefaultPos[$k][1] } }
    if (Test-Path $PosFile) {
        try {
            $j = Get-Content $PosFile -Raw | ConvertFrom-Json
            foreach ($p in $j.PSObject.Properties) {
                $script:Positions[$p.Name] = @{ fx = [int]$p.Value.fx; fy = [int]$p.Value.fy }
            }
        } catch {}
    }
}
function Save-Positions {
    try {
        if (-not (Test-Path $StateDir)) { New-Item -ItemType Directory -Path $StateDir -Force | Out-Null }
        ($script:Positions | ConvertTo-Json) | Set-Content -Path $PosFile -Encoding UTF8
    } catch {}
}
# Store a found center as integer permille of the window content rect.
function Update-Pos([string]$key, $rect, [int]$cx, [int]$cy) {
    if (-not $rect -or $rect.W -le 0 -or $rect.H -le 0) { return }
    $script:Positions[$key] = @{
        fx = [int][math]::Round(($cx - $rect.X) / $rect.W * 1000)
        fy = [int][math]::Round(($cy - $rect.Y) / $rect.H * 1000)
    }
}
# Predicted pixel center for a key from the cache (or $null).
function Get-PredictedCenter([string]$key, $rect) {
    $sp = $script:Positions[$key]
    if (-not $sp -or -not $rect) { return $null }
    return @{ X = [int]($rect.X + ($sp.fx / 1000.0) * $rect.W); Y = [int]($rect.Y + ($sp.fy / 1000.0) * $rect.H) }
}

# Match with cache: look in a tiny box around the last-known spot first (full-res, accurate
# and fast on a small region); fall back to the full fractional region if that misses.
# Records the new center on success. tightScale/fullScale let the two passes differ.
function Find-Smart([string]$shot, [string[]]$tpls, $rect, [int]$refW, [string]$key,
                    [double]$thresh, [int]$tightScale, [int]$fullScale, [int]$tol,
                    [double[]]$fullFrac, [double[]]$mult) {
    $scales = Get-TplScales $rect $refW $mult
    $c = Get-PredictedCenter $key $rect
    if ($c) {
        $mx = [int]($rect.W * 0.09); $my = [int]($rect.H * 0.06)
        $tight = @(($c.X - $mx), ($c.Y - $my), ($c.X + $mx), ($c.Y + $my))
        $m = Find-Template $shot $tpls $tight $thresh $tightScale $tol $scales
        if ($m.Found) { Update-Pos $key $rect $m.X $m.Y; return $m }
    }
    $m = Find-Template $shot $tpls (Get-Region $rect $fullFrac) $thresh $fullScale $tol $scales
    if ($m.Found) { Update-Pos $key $rect $m.X $m.Y }
    return $m
}

function Popup([string]$text, [int]$type = 64) {
    try { (New-Object -ComObject WScript.Shell).Popup($text, $PopupSeconds, 'EVE Daily Gift', $type) | Out-Null } catch {}
}

function Get-Launcher {
    return (Get-Process -Name eve-online -ErrorAction SilentlyContinue |
            Where-Object { $_.MainWindowTitle -eq 'EVE Launcher' } | Select-Object -First 1)
}
function Focus-Launcher {
    $lp = Get-Launcher
    if ($lp) { [EveIO]::ShowWindow($lp.MainWindowHandle, 9) | Out-Null; [EveIO]::SetForegroundWindow($lp.MainWindowHandle) | Out-Null; Start-Sleep -Milliseconds 500 }
}

function Get-EveClient {
    return (Get-Process -Name exefile -ErrorAction SilentlyContinue |
            Where-Object { $_.MainWindowTitle -eq 'EVE' } | Select-Object -First 1)
}

# Make the client the ACTIVE/focused window (not just visible). Important before a real
# click on the client's custom UI: an unfocused window eats the first click to activate.
# Returns $true if the client ends up as the foreground window.
function Focus-Client($cp) {
    if (-not $cp) { return $false }
    $h = $cp.MainWindowHandle
    [EveIO]::ShowWindow($h, 9) | Out-Null
    [EveIO]::SetForegroundWindow($h) | Out-Null
    Start-Sleep -Milliseconds 400
    if ([EveIO]::GetForegroundWindow() -ne $h) {
        $wr = New-Object RECT; [EveIO]::GetWindowRect($h, [ref]$wr) | Out-Null
        Click ($wr.Left + 180) ($wr.Top + 12)        # click the title-bar frame to activate (harmless)
        Start-Sleep -Milliseconds 450
        [EveIO]::SetForegroundWindow($h) | Out-Null
        Start-Sleep -Milliseconds 300
    }
    return ([EveIO]::GetForegroundWindow() -eq $h)
}

function Close-Client {
    # SAFETY: only ever close a char-select client (title exactly 'EVE'), never an
    # in-game 'EVE - <char>'. Loops so a single missed close doesn't accumulate orphans.
    for ($pass = 0; $pass -lt 4; $pass++) {
        $p = Get-EveClient
        if (-not $p) { return }
        $wr = New-Object RECT
        [EveIO]::GetWindowRect($p.MainWindowHandle, [ref]$wr) | Out-Null
        $crect = Get-ContentRect $p
        $sf = if ($crect) { [double]$crect.W / $ClientRefW } else { 1.0 }
        [EveIO]::SetForegroundWindow($p.MainWindowHandle) | Out-Null; Start-Sleep -Milliseconds 400
        Click ($wr.Right - [int](25 * $sf)) ($wr.Top + [int](15 * $sf))   # title-bar X -> Quit Game dialog
        Start-Sleep -Milliseconds 1600
        $shot = Join-Path $Cap 'claim_close.png'; Get-Shot $shot
        # Same as Claim: the Quit-dialog "Yes" is a fixed-size centred UI button - match at full
        # res (scale 1) with absolute scales ~1.0, inside a small box anchored to the client CENTRE
        # (Get-CenterRegion $YesBox), so it is found on any width / monitor span and stays fast.
        $yes = if ($crect) { Find-Template $shot $YesTpls (Get-CenterRegion $crect $YesBox) 0.72 1 0 (Get-TplScales $crect $crect.W @(0.9, 1.0, 1.1)) }
               else { Find-Template $shot $YesTpls @(($wr.Left + 700), ($wr.Top + 520), ($wr.Left + 940), ($wr.Top + 720)) 0.72 2 0 '1' }
        if ($yes.Found) { Click $yes.X $yes.Y; Start-Sleep -Milliseconds 2500 }
        else { Log 'Quit "Yes" not matched - retrying...' 'Yellow'; Start-Sleep -Milliseconds 1000 }
    }
    if (Get-EveClient) { Log 'WARNING: a char-select client is still open after close attempts.' 'Red' }
}

# Find EVERY account in the launcher via its Omega/Alpha subscription badge, top-to-bottom =
# account order. Returns an array of @{X;Y;Score;Kind}. Count = number of accounts.
function Get-AccountBadges {
    $rect = Get-ContentRect (Get-Launcher)
    if (-not $rect) { Log "Launcher window not found." 'Red'; return @() }
    $shot = Join-Path $Cap 'launcher_scan.png'; Get-Shot $shot
    $r = Get-Region $rect $BadgeFrac
    $scales = ($BadgeScales | ForEach-Object { Inv $_ }) -join ','
    $found = @()
    foreach ($pair in @(@($OmegaTpl, 'omega'), @($AlphaTpl, 'alpha'))) {
        $tp = Join-Path $Tpl $pair[0]
        if (-not (Test-Path $tp)) { Log "Badge template missing: $tp" 'Red'; continue }
        # Badges are small -> match at full res (scale 1) over a broad scale set.
        $out = & $PyExe $Match $shot $tp $r[0] $r[1] $r[2] $r[3] `
                '--all' '--scale' 1 '--tol' $BadgeTol '--thresh' (Inv $BadgeThresh) '--tplscales' $scales 2>&1
        foreach ($line in ($out | Select-String '^RESULT ')) {
            if ($line.ToString() -match 'found=(\d) score=([\d.]+) cx=(\d+) cy=(\d+)') {
                $score = 0.0
                [void][double]::TryParse($Matches[2], [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$score)
                $found += [pscustomobject]@{ X = [int]$Matches[3]; Y = [int]$Matches[4]; Score = $score; Kind = $pair[1] }
            }
        }
    }
    # Merge Omega+Alpha hits. Each row has exactly one badge, so collapse any near-duplicate
    # Y (a rare cross-match) keeping the higher score. Then sort strictly top-to-bottom.
    $rowGap = [int]($rect.H * 0.03)
    $merged = @()
    foreach ($b in ($found | Sort-Object -Property @{ Expression = 'Score'; Descending = $true })) {
        $dup = $false
        foreach ($m in $merged) { if ([math]::Abs($m.Y - $b.Y) -lt $rowGap) { $dup = $true; break } }
        if (-not $dup) { $merged += $b }
    }
    # Real badges all sit in ONE vertical column; drop off-column outliers (stray matches)
    # by keeping only hits whose X is near the median X of all hits.
    if ($merged.Count -ge 2) {
        $xs = @($merged | ForEach-Object { $_.X } | Sort-Object)
        $medX = $xs[[int]($xs.Count / 2)]
        $xTol = [int]($rect.W * 0.025)
        $merged = @($merged | Where-Object { [math]::Abs($_.X - $medX) -le $xTol })
    }
    return @($merged | Sort-Object Y)
}

# Select account #$idx (0-based, top-to-bottom). Re-detects badges each call so the
# launcher's reflow (selected expands, others collapse) is handled. Clicks the account row
# just LEFT of its subscription badge - never ON the badge (which could open a subscription
# page) - which selects the account; re-clicking the selected one is a harmless no-op.
function Select-AccountByIndex([int]$idx) {
    Focus-Launcher
    foreach ($try in 1..2) {
        $badges = Get-AccountBadges
        if ($badges.Count -gt $idx) {
            $b = $badges[$idx]
            $lr = Get-ContentRect (Get-Launcher)
            $off = if ($lr) { [int]($lr.W * 0.035) } else { 50 }   # step left into the row body
            Click ($b.X - $off) $b.Y
            Start-Sleep -Milliseconds 1400
            return $true
        }
        Start-Sleep -Milliseconds 600
    }
    Log "  Could not locate account #$($idx + 1)." 'Yellow'
    return $false
}

# Launch the selected account's client, find Claim, (TEST: don't click / REAL: click), close.
# Returns a result object with the Claim find.
function Invoke-OneAccount([string]$label) {
    Focus-Launcher
    # PLAY NOW: locate the button by image match inside the launcher content rect, so the
    # click lands correctly wherever the launcher sits / whatever size it is rendered at.
    Start-Sleep -Milliseconds 700       # let the launcher finish painting before the screenshot
    $lrect = Get-ContentRect (Get-Launcher)
    $pnShot = Join-Path $Cap 'launcher_scan.png'; Get-Shot $pnShot
    # Cache-first (tiny box at last-known spot) then full region. In the tight box we already
    # know it's the button, so scale 2 is plenty and fast; the launcher scale is stable (3 scales).
    $pn = Find-Smart $pnShot @($PlayNowTpl) $lrect $LauncherRefW 'play_now' 0.60 2 2 0 $PlayNowFrac @(0.9, 1.0, 1.1)
    if ($pn.Found) {
        Log ("[$label] Clicking PLAY NOW at ({0},{1}) score={2:N2}" -f $pn.X, $pn.Y, $pn.Score)
        Click $pn.X $pn.Y
    } else {
        $c = Get-PredictedCenter 'play_now' $lrect   # guaranteed fallback: the known button spot
        if ($c) { Log "[$label] PLAY NOW not matched - clicking last-known spot ($($c.X),$($c.Y))." 'Yellow'; Click $c.X $c.Y }
    }
    $deadline = (Get-Date).AddSeconds($ClientTimeoutSec)
    $claim = [pscustomobject]@{ Found = $false; Score = 0.0; X = 0; Y = 0 }
    $csDeadline = $null   # set once char-select is confirmed loaded; then the wait is capped
    Log "[$label] Waiting for client + Daily Login popup..."
    Start-Sleep -Seconds 18
    while ((Get-Date) -lt $deadline) {
        $cp = Get-EveClient
        if ($cp) {
            # Bring the client in FRONT of the launcher first - otherwise the full-screen
            # screenshot captures the launcher over the client's region and Claim is missed.
            [EveIO]::ShowWindow($cp.MainWindowHandle, 9) | Out-Null
            [EveIO]::SetForegroundWindow($cp.MainWindowHandle) | Out-Null
            Start-Sleep -Milliseconds 500
            $crect = Get-ContentRect $cp
            if ($crect) {
                $shot = Join-Path $Cap 'claim_scan.png'; Get-Shot $shot
                # Match the Claim button at FULL res (scale 1 - the small 110x33 button is lost to
                # scale-2 downsampling on a high-res client) with ABSOLUTE template scales ~1.0
                # (refW = rect's own width => Get-TplScales returns $mult verbatim), inside a small
                # box anchored to the client CENTRE (Get-CenterRegion) rather than a fraction of the
                # whole width - so it works on any width / monitor span and stays fast.
                $claim = Find-Template $shot $ClaimTpls (Get-CenterRegion $crect $ClaimBox) 0.74 1 0 (Get-TplScales $crect $crect.W @(0.9, 1.0, 1.1))
                if ($claim.Found) { break }
                # No Claim yet. If the "EVE ONLINE" logo is up, the client has finished loading to
                # char-select, so the Daily popup is either already showing or there is no campaign -
                # don't burn the whole timeout; give it a short grace, then stop. While the client is
                # still launching/authenticating the logo is absent, $csDeadline stays unset, and the
                # full timeout applies as before. Cheap (scale-2 match of the big logo, same shot).
                if (-not $csDeadline) {
                    # tol 30: the backdrop showing between/around the logo letters varies by
                    # account/scene, so a forgiving tolerance keeps the logo at ~0.80 while a
                    # black/authenticating frame stays ~0.22 - a wide, safe margin under 0.60.
                    $cs = Find-Template $shot @($CharSelTpl) (Get-CenterRegion $crect $CharSelBox) 0.60 2 30 (Get-TplScales $crect $ClientRefW @(0.8, 1.0, 1.2))
                    if ($cs.Found) {
                        $csDeadline = (Get-Date).AddSeconds($CharSelGraceSec)
                        Log ("[$label] Char-select loaded - waiting up to {0}s for a Daily popup..." -f $CharSelGraceSec)
                    }
                }
                if ($csDeadline -and (Get-Date) -gt $csDeadline) { break }
            }
        }
        Start-Sleep -Seconds 5
    }
    if ($claim.Found) {
        Log ("[$label] Claim button FOUND at ({0},{1}) score={2:N2}" -f $claim.X, $claim.Y, $claim.Score) 'Green'
        if (-not $Test) {
            # SAFE CLAIM: never click blind. Each round we focus the client, move the cursor
            # OFF the button, take a FRESH screenshot and re-find Claim. Only if it is still
            # there (at the freshly-found spot) do we click. The Daily popup auto-closes on
            # idle and a stray click then ENTERS A CHARACTER (logs in), so if the button is
            # gone BEFORE we have clicked, we abort and click nothing. If it is gone AFTER a
            # click, that click claimed it. Up to 3 clicks.
            $claimed = $false       # button confirmed gone after a click
            $aborted = $false       # popup vanished before any click - do not touch char-select
            $clicks = 0
            while ($clicks -lt 3 -and -not $claimed) {
                $cpc = Get-EveClient
                if (-not $cpc) {
                    # char-select 'EVE' window gone: if we had clicked, it was claimed & we moved on;
                    # if not, something else changed - either way we do not click anything.
                    if ($clicks -gt 0) { $claimed = $true } else { $aborted = $true }
                    break
                }
                $foc = Focus-Client $cpc
                # move cursor well off the button so a hover tooltip can't mask it in the check
                $wr2 = New-Object RECT; [EveIO]::GetWindowRect($cpc.MainWindowHandle, [ref]$wr2) | Out-Null
                [EveIO]::SetCursorPos(($wr2.Left + 120), ($wr2.Top + 150)) | Out-Null; Start-Sleep -Milliseconds 300
                [EveIO]::SetForegroundWindow($cpc.MainWindowHandle) | Out-Null; Start-Sleep -Milliseconds 500
                $vrect = Get-ContentRect $cpc
                if (-not $vrect) { $aborted = $true; break }
                $vshot = Join-Path $Cap ("claim_check{0}.png" -f ($clicks + 1)); Get-Shot $vshot
                $chk = Find-Template $vshot $ClaimTpls (Get-CenterRegion $vrect $ClaimBox) 0.74 1 0 (Get-TplScales $vrect $vrect.W @(0.9, 1.0, 1.1))
                if (-not $chk.Found) {
                    if ($clicks -gt 0) { $claimed = $true }   # we clicked and it's now gone = claimed
                    else { $aborted = $true }                 # gone before we ever clicked = popup auto-closed
                    break
                }
                # Confirmed present on a fresh shot - safe to click at THIS spot.
                $clicks++
                Log ("[$label] claim click {0}: focused={1}, button present (score {2:N2}) - firm-click ({3},{4})" -f $clicks, $foc, $chk.Score, $chk.X, $chk.Y)
                Click-Firm $chk.X $chk.Y
                Start-Sleep -Milliseconds 2200
            }
            if ($claimed) { Log "[$label] CLAIMED (verified: Claim button gone after click)." 'Green' }
            elseif ($aborted) { Log "[$label] Claim button was GONE before any click (popup auto-closed) - clicked nothing, no character logged in." 'Yellow' }
            else { Log "[$label] CLAIM NOT CONFIRMED - button still present after $clicks click(s)." 'Red' }
        }
    } else {
        Log "[$label] Claim NOT found (already claimed / no active campaign)." 'Yellow'
    }
    Log "[$label] Closing client..."
    Close-Client
    return $claim
}

# ---------------------------------------------------------------- run
if ($NoRun) { return }
Load-Positions
$mode = if ($Test) { 'TEST - no clicking' } else { 'REAL - will claim' }
Log ("=== EVE daily-gift claim ({0}) {1} ===" -f $mode, $(if ($All) { '[ALL accounts]' } else { '[selected account]' })) 'Cyan'

if (-not $NoLaunch) {
    if (Get-Launcher) {
        Log "EVE launcher already running - skipping launch."
    }
    elseif ($LauncherExe) {
        Log ("Launching EVE launcher ({0})..." -f $LauncherExe)
        try { Start-Process -FilePath $LauncherExe -ArgumentList $LauncherArgs | Out-Null }
        catch { Log ("Could not start launcher: {0}" -f $_.Exception.Message) 'Yellow' }
        Start-Sleep -Seconds 8
    }
    else {
        Log 'EVE launcher exe not found (C:\EVE or %LOCALAPPDATA%\eve-online). Set $env:EVE_LAUNCHER, or just open the launcher yourself.' 'Yellow'
    }
    # Wait (up to ~40s) for the launcher window, whether we started it or it was opening.
    for ($w = 0; $w -lt 10 -and -not (Get-Launcher); $w++) { Start-Sleep -Seconds 4 }
    if (-not (Get-Launcher)) {
        Log "EVE launcher window still not found - open the launcher on the EVE Online tab and retry." 'Red'
        Popup "EVE launcher not found. Open it on the EVE Online tab and retry." 48
        return
    }
}

if ($All) {
    Focus-Launcher
    $badges = Get-AccountBadges
    $n = $badges.Count
    if ($n -lt 1) {
        Log "No account badges detected in the launcher - is it open and on the EVE Online tab?" 'Red'
        Popup "No accounts found in the launcher. Open the EVE launcher on the EVE Online tab and retry." 48
        return
    }
    Log ("Detected {0} account(s) in the launcher." -f $n) 'Cyan'
    $results = @()
    for ($i = 0; $i -lt $n; $i++) {
        Log ("===== Account {0}/{1} =====" -f ($i + 1), $n) 'Cyan'
        Select-AccountByIndex $i | Out-Null
        Start-Sleep -Milliseconds $SwitchSettleMs    # let the launcher reflow settle before PLAY NOW
        $r = Invoke-OneAccount ("acct$($i + 1)")
        $results += [pscustomobject]@{ Account = "acct$($i + 1)"; Found = $r.Found; X = $r.X; Y = $r.Y }
        Start-Sleep -Seconds 3
    }
    $foundN = (@($results | Where-Object { $_.Found })).Count
    $lines = ($results | ForEach-Object { "$($_.Account): " + $(if ($_.Found) { "FOUND ($($_.X),$($_.Y))" } else { "not found" }) }) -join "`n"
    Log ("===== Summary: Claim found on {0}/{1} accounts =====" -f $foundN, $results.Count) 'Cyan'
    $results | Format-Table Account, Found, X, Y -AutoSize | Out-Host
    if ($Test) {
        Popup ("TEST sweep done - NOTHING was claimed.`n`nClaim button found on $foundN of $($results.Count) accounts:`n`n$lines")
    }
} else {
    $r = Invoke-OneAccount 'selected'
    if ($Test) {
        if ($r.Found) { Popup ("Daily Login CLAIM button FOUND at ({0},{1}).`n`nTEST MODE - it was NOT clicked." -f $r.X, $r.Y) }
        else { Popup "Claim button NOT found (already claimed, no campaign, or client didn't reach character-select in time)." 48 }
    }
}
Save-Positions
Log "All done." 'Cyan'
# When launched as the compiled .exe (no $PSScriptRoot), keep the console open so the
# user can read the result instead of the window vanishing on a double-click.
if (-not $PSScriptRoot) { Write-Host "`nPress Enter to close..." -ForegroundColor DarkGray; [void](Read-Host) }
