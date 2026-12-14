# ASTRON logos on the TV while the simulator runs (for guests' photos).
# A see-through, click-through window on top of the simulator:
#   bottom-left  : console\brand\astron_logo.png  (ASTRON SPACE LAB mission badge)
#   bottom-right : console\brand\60pins_logo.png
# Real per-pixel transparency (smooth logo edges). Stays on top, never takes
# focus, and closes itself when the simulator closes.
# Started by start_astron.ps1 with the TV's position and size.
param(
    [int]$X = 0, [int]$Y = 0, [int]$W = 1920, [int]$H = 1080,
    [double]$BadgeSize = 0.17,      # badge diameter as a fraction of the screen height
    [double]$PinsSize = 0.12,       # 60Pins badge height as a fraction of the screen height
    [double]$Margin = 0.025         # gap to the screen edges (fraction of the height)
)

Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing @"
using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
using System.Windows.Forms;

public class AlphaOverlay : Form {
    [DllImport("user32.dll")] static extern bool UpdateLayeredWindow(IntPtr hwnd, IntPtr hdcDst, ref Point pptDst, ref Size psize, IntPtr hdcSrc, ref Point pprSrc, int crKey, ref BLEND pblend, int dwFlags);
    [DllImport("user32.dll")] static extern IntPtr GetDC(IntPtr h);
    [DllImport("user32.dll")] static extern int ReleaseDC(IntPtr h, IntPtr dc);
    [DllImport("gdi32.dll")] static extern IntPtr CreateCompatibleDC(IntPtr dc);
    [DllImport("gdi32.dll")] static extern bool DeleteDC(IntPtr dc);
    [DllImport("gdi32.dll")] static extern IntPtr SelectObject(IntPtr dc, IntPtr o);
    [DllImport("gdi32.dll")] static extern bool DeleteObject(IntPtr o);
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint f);
    [DllImport("user32.dll")] public static extern bool SetProcessDpiAwarenessContext(IntPtr v);
    [StructLayout(LayoutKind.Sequential, Pack = 1)] struct BLEND { public byte Op, Flags, Alpha, Format; }

    public AlphaOverlay() { FormBorderStyle = FormBorderStyle.None; ShowInTaskbar = false; StartPosition = FormStartPosition.Manual; }

    protected override CreateParams CreateParams {
        get {
            CreateParams cp = base.CreateParams;
            // LAYERED | TRANSPARENT (click-through) | TOPMOST | TOOLWINDOW | NOACTIVATE
            cp.ExStyle |= 0x80000 | 0x20 | 0x8 | 0x80 | 0x08000000;
            return cp;
        }
    }
    protected override bool ShowWithoutActivation { get { return true; } }

    public void SetBitmap(Bitmap bmp, int x, int y) {
        IntPtr screenDc = GetDC(IntPtr.Zero), memDc = CreateCompatibleDC(screenDc);
        IntPtr hBmp = bmp.GetHbitmap(Color.FromArgb(0)), old = SelectObject(memDc, hBmp);
        Size size = new Size(bmp.Width, bmp.Height);
        Point src = new Point(0, 0), dst = new Point(x, y);
        BLEND b = new BLEND { Op = 0, Flags = 0, Alpha = 255, Format = 1 };   // AC_SRC_OVER, AC_SRC_ALPHA
        UpdateLayeredWindow(Handle, screenDc, ref dst, ref size, memDc, ref src, 0, ref b, 2);   // ULW_ALPHA
        SelectObject(memDc, old); DeleteObject(hBmp); DeleteDC(memDc); ReleaseDC(IntPtr.Zero, screenDc);
    }

    public void KeepOnTop() {
        // HWND_TOPMOST, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE
        SetWindowPos(Handle, new IntPtr(-1), 0, 0, 0, 0, 0x0002 | 0x0001 | 0x0010);
    }
}
"@

[void][AlphaOverlay]::SetProcessDpiAwarenessContext([IntPtr](-4))   # real pixels on every screen
$brand = Join-Path $PSScriptRoot 'brand'

# draw both logos into one transparent bitmap the size of the TV
$bmp = New-Object Drawing.Bitmap $W, $H, ([Drawing.Imaging.PixelFormat]::Format32bppArgb)
$g = [Drawing.Graphics]::FromImage($bmp)
$g.SmoothingMode = 'AntiAlias'; $g.InterpolationMode = 'HighQualityBicubic'; $g.PixelOffsetMode = 'HighQuality'
$g.Clear([Drawing.Color]::Transparent)
$m = [int]($H * $Margin)
$drawn = 0

$badgeFile = Join-Path $brand 'astron_logo.png'
if (Test-Path $badgeFile) {
    $img = [Drawing.Image]::FromFile($badgeFile)
    $d = [int]($H * $BadgeSize)
    $g.DrawImage($img, $m, $H - $m - $d, $d, $d)
    $img.Dispose(); $drawn++
}
$pinsFile = Join-Path $brand '60pins_logo.png'
if (Test-Path $pinsFile) {
    $img = [Drawing.Image]::FromFile($pinsFile)
    $ph = [int]($H * $PinsSize); $pw = [int]($ph * $img.Width / $img.Height)
    $g.DrawImage($img, $W - $m - $pw, $H - $m - $ph, $pw, $ph)
    $img.Dispose(); $drawn++
}
$g.Dispose()
if ($drawn -eq 0) { return }        # no logo files: nothing to show

$form = New-Object AlphaOverlay
$form.Bounds = New-Object Drawing.Rectangle $X, $Y, $W, $H
$form.Show()
$form.SetBitmap($bmp, $X, $Y)
$form.KeepOnTop()

# stay on top (the simulator may raise itself) and quit with the simulator
$timer = New-Object Windows.Forms.Timer
$timer.Interval = 1000
$timer.Add_Tick({
    if (-not (Get-Process Orbiter -ErrorAction SilentlyContinue)) { $form.Close(); return }
    $form.KeepOnTop()
})
$timer.Start()
[Windows.Forms.Application]::Run($form)
