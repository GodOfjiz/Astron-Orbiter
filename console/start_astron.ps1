# Astron Sim starter (run through start_astron.bat).
# Visitors must never see the simulator's own name or logo, so a black
# ASTRON cover stays on top of EVERY screen while the simulator loads; it is
# removed only when the mission script is running. The simulator is then
# placed full screen on the chosen screen (the TV).
#
# Logos (optional, shown on the cover when present):
#   console\brand\astron_logo.png   ASTRON SPACE LAB round logo (centre)
#   console\brand\60pins_logo.png   60Pins logo (bottom)

# ---------------- settings ----------------
param(
    # Screen for the simulator, e.g. 'DISPLAY7' (see console\show_screens.bat).
    # Empty = the Windows main display.
    [string]$SimDisplay = 'DISPLAY7',
    # Small USB-C screen, e.g. 'DISPLAY8'. 'auto' = the screen that is neither the
    # laptop nor the TV (nothing opened when there is none). Empty = never.
    [string]$PanelDisplay = 'auto',
    # What it shows: 'display' (Mission Control, no touch needed) or 'panel' (touch controls)
    [string]$PanelPage = 'display',
    [switch]$NoPanel,              # skip the touch panel
    [switch]$NoOperator,           # skip the operator page (laptop)
    [string]$Orbiter = "$env:USERPROFILE\Downloads\Orbiter-2024",
    [string]$Python  = "$env:LOCALAPPDATA\Programs\Thonny\python.exe",
    [string]$Edge    = "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe",
    [int]$Port = 8060
)
# -------------------------------------------

$Here  = Split-Path -Parent $PSScriptRoot
$Brand = Join-Path $PSScriptRoot 'brand'

Add-Type @"
using System;
using System.Runtime.InteropServices;
public static class Win {
    [DllImport("user32.dll")] public static extern bool SetProcessDpiAwarenessContext(IntPtr v);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int cmd);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
}
"@
# real pixels on every screen (the laptop runs at 125 %, the TV at 100 %)
[void][Win]::SetProcessDpiAwarenessContext([IntPtr](-4))
Add-Type -AssemblyName System.Windows.Forms, System.Drawing

function Get-Screen([string]$name) {
    $all = [System.Windows.Forms.Screen]::AllScreens
    if ($name) {
        $s = $all | Where-Object { $_.DeviceName -like "*$name" } | Select-Object -First 1
        if ($s) { return $s }
    }
    return [System.Windows.Forms.Screen]::PrimaryScreen
}
# the TV: the named display, else the largest screen that is not the laptop
# (Windows may renumber displays after re-plugging)
$simScreen = [System.Windows.Forms.Screen]::AllScreens | Where-Object { $SimDisplay -and $_.DeviceName -like "*$SimDisplay" } | Select-Object -First 1
if (-not $simScreen) {
    $simScreen = [System.Windows.Forms.Screen]::AllScreens | Where-Object { -not $_.Primary } |
        Sort-Object { $_.Bounds.Width * $_.Bounds.Height } -Descending | Select-Object -First 1
}
if (-not $simScreen) { $simScreen = [System.Windows.Forms.Screen]::PrimaryScreen }

# remove the logo overlay of an earlier run (a new one starts after the reveal)
Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -like '*tv_overlay.ps1*' } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }

# ---------- covers on every screen ----------
function New-Cover($screen) {
    $b = $screen.Bounds
    $f = New-Object System.Windows.Forms.Form
    $f.FormBorderStyle = 'None'; $f.StartPosition = 'Manual'; $f.Bounds = $b
    $f.BackColor = [System.Drawing.Color]::Black
    $f.TopMost = $true; $f.ShowInTaskbar = $false
    $f.Cursor = [System.Windows.Forms.Cursors]::No
    $h = $b.Height; $w = $b.Width

    $logoFile = Join-Path $Brand 'astron_logo.png'
    $y = [int]($h * 0.40)
    if (Test-Path $logoFile) {
        $pb = New-Object System.Windows.Forms.PictureBox
        $pb.Image = [System.Drawing.Image]::FromFile($logoFile)
        $pb.SizeMode = 'Zoom'
        $size = [int]($h * 0.34)
        $pb.SetBounds([int](($w - $size) / 2), [int]($h * 0.12), $size, $size)
        $f.Controls.Add($pb)
        $y = [int]($h * 0.49)
    }

    $title = New-Object System.Windows.Forms.Label
    $title.Text = 'ASTRON Sim'
    $title.ForeColor = [System.Drawing.Color]::FromArgb(255, 204, 77)
    $title.Font = New-Object System.Drawing.Font('Segoe UI', [single]($h * 0.07), [System.Drawing.FontStyle]::Bold, [System.Drawing.GraphicsUnit]::Pixel)
    $title.TextAlign = 'MiddleCenter'
    $title.SetBounds(0, $y, $w, [int]($h * 0.11))
    $f.Controls.Add($title)

    $sub = New-Object System.Windows.Forms.Label
    $sub.Text = 'Preparing your mission...'
    $sub.ForeColor = [System.Drawing.Color]::FromArgb(127, 139, 171)
    $sub.Font = New-Object System.Drawing.Font('Segoe UI', [single]($h * 0.03), [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Pixel)
    $sub.TextAlign = 'MiddleCenter'
    $sub.SetBounds(0, $y + [int]($h * 0.11), $w, [int]($h * 0.06))
    $f.Controls.Add($sub)

    $pinsFile = Join-Path $Brand '60pins_logo.png'
    if (Test-Path $pinsFile) {
        $pb2 = New-Object System.Windows.Forms.PictureBox
        $pb2.Image = [System.Drawing.Image]::FromFile($pinsFile)
        $pb2.SizeMode = 'Zoom'
        $ph = [int]($h * 0.12); $pw = [int]($w * 0.30)
        $pb2.SetBounds([int](($w - $pw) / 2), [int]($h * 0.83), $pw, $ph)
        $f.Controls.Add($pb2)
    }
    $f | Add-Member -NotePropertyName SubLabel -NotePropertyValue $sub
    $f.Show()
    return $f
}
$covers = @([System.Windows.Forms.Screen]::AllScreens | ForEach-Object { New-Cover $_ })
[System.Windows.Forms.Application]::DoEvents()

function Wait-Cover([double]$seconds) {
    $end = (Get-Date).AddSeconds($seconds)
    while ((Get-Date) -lt $end) {
        foreach ($c in $covers) { $c.TopMost = $true; $c.BringToFront() }
        [System.Windows.Forms.Application]::DoEvents()
        Start-Sleep -Milliseconds 100
    }
}

# put the simulator's window exactly over the chosen screen (no resize if same size)
function Move-Sim {
    $sim = Get-Process Orbiter -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 } | Select-Object -First 1
    if (-not $sim) { return $false }
    $b = $simScreen.Bounds
    $r = New-Object Win+RECT
    [void][Win]::GetWindowRect($sim.MainWindowHandle, [ref]$r)
    if ($r.Left -ne $b.X -or $r.Top -ne $b.Y -or ($r.Right - $r.Left) -ne $b.Width -or ($r.Bottom - $r.Top) -ne $b.Height) {
        # 0x0010 NOACTIVATE | 0x0004 NOZORDER
        [void][Win]::SetWindowPos($sim.MainWindowHandle, [IntPtr]::Zero, $b.X, $b.Y, $b.Width, $b.Height, 0x0014)
    }
    return $true
}

# ---------- console server (only one) ----------
$listening = Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue
if (-not $listening) {
    # pythonw = no console window, so nobody can close the server by accident
    $pyw = Join-Path (Split-Path -Parent $Python) 'pythonw.exe'
    if (Test-Path $pyw) { $Python = $pyw }
    Start-Process $Python -ArgumentList @('-I', "`"$Here\console\astron_server.py`"", '--orbiter', "`"$Orbiter`"", '--port', $Port) -WindowStyle Minimized
    Wait-Cover 2
}

# ---------- simulator ----------
# double-click = always a fresh start: an already running simulator is
# closed first (behind the covers, so nobody sees it)
if (Get-Process Orbiter -ErrorAction SilentlyContinue) {
    Stop-Process -Name Orbiter -Force -ErrorAction SilentlyContinue
    Wait-Cover 2
}
$t0 = Get-Date
$statusFile = Join-Path $Orbiter 'Astron_io\status.json'
Start-Process (Join-Path $Orbiter 'Orbiter_ng.exe') -ArgumentList '-s "Astron/Astron Sim - Mission 1"' -WorkingDirectory $Orbiter

# wait until the mission script writes its status (= scene loaded, script running);
# keep moving the simulator window onto its screen while it loads
$ready = $false
$deadline = $t0.AddSeconds(150)
while ((Get-Date) -lt $deadline) {
    Wait-Cover 0.5
    [void](Move-Sim)
    if ((Test-Path $statusFile) -and ((Get-Item $statusFile).LastWriteTime -gt $t0)) { $ready = $true; break }
}
if (-not $ready) { foreach ($c in $covers) { $c.SubLabel.Text = 'Not ready - please call staff' }; Wait-Cover 5 }

# minimize the simulator's text console (hosted by Windows Terminal or conhost)
Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowTitle -like '*Server\Orbiter*' } |
    ForEach-Object { [void][Win]::ShowWindow($_.MainWindowHandle, 6) }   # 6 = SW_MINIMIZE

# ---------- touch panel + operator page ----------
$panelScreen = $null
if ($PanelDisplay -eq 'auto') {
    $panelScreen = [System.Windows.Forms.Screen]::AllScreens |
        Where-Object { -not $_.Primary -and $_.DeviceName -ne $simScreen.DeviceName } | Select-Object -First 1
} elseif ($PanelDisplay) { $panelScreen = Get-Screen $PanelDisplay }
if (-not $NoPanel -and $panelScreen) {
    # close the small screen's page of an earlier run (else Edge just adds a window)
    Get-CimInstance Win32_Process -Filter "Name='msedge.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -like '*AstronPanelEdge*' } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    Start-Sleep -Milliseconds 800
    $pb = $panelScreen.Bounds
    Start-Process $Edge -ArgumentList @("--user-data-dir=`"$env:LOCALAPPDATA\AstronPanelEdge`"", '--no-first-run',
        "--window-position=$($pb.X),$($pb.Y)", '--kiosk', "http://127.0.0.1:$Port/$PanelPage", '--edge-kiosk-type=fullscreen')
}
$operatorOpen = Get-Process msedge, chrome -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowTitle -like '*Astron Sim - Operator*' }
if (-not $NoOperator -and -not $operatorOpen) {
    # Chrome if installed (the laptop's default browser), else Edge
    $chrome = @("$env:ProgramFiles\Google\Chrome\Application\chrome.exe", "${env:ProgramFiles(x86)}\Google\Chrome\Application\chrome.exe",
                "$env:LOCALAPPDATA\Google\Chrome\Application\chrome.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
    $browser = if ($chrome) { $chrome } else { $Edge }
    Start-Process $browser -ArgumentList @('--new-window', "http://127.0.0.1:$Port/operator")
}
Wait-Cover 3      # let the windows settle, still covered
[void](Move-Sim)
Wait-Cover 1

# ---------- reveal: simulator in front, covers away ----------
$sim = Get-Process Orbiter -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 } | Select-Object -First 1
foreach ($c in $covers) { $c.Close() }
if ($sim) { [void][Win]::SetForegroundWindow($sim.MainWindowHandle) }

# logos on the TV for the rest of the session (closes itself with the simulator)
$tb = $simScreen.Bounds
Start-Process powershell -WindowStyle Hidden -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File',
    "`"$PSScriptRoot\tv_overlay.ps1`"", '-X', $tb.X, '-Y', $tb.Y, '-W', $tb.Width, '-H', $tb.Height)
