# Makes console\brand\astron_logo.png from the ASTRON SPACE LAB logo
# (PDF, PNG or JPG): renders page 1 of a PDF with Windows' own PDF engine,
# then cuts the round patch out with a transparent background (no white
# square on the black screens).
#   powershell -ExecutionPolicy Bypass -File tools\make_astron_logo.ps1 "<logo file>"
param([Parameter(Mandatory = $true)][string]$Source)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
$Source = (Resolve-Path $Source).Path
$out = Join-Path (Split-Path -Parent $PSScriptRoot) 'console\brand\astron_logo.png'

function Get-SourceBitmap([string]$path) {
    if ([IO.Path]::GetExtension($path).ToLower() -ne '.pdf') { return [Drawing.Bitmap]::FromFile($path) }
    Add-Type -AssemblyName System.Runtime.WindowsRuntime
    $null = [Windows.Storage.StorageFile, Windows.Storage, ContentType = WindowsRuntime]
    $null = [Windows.Data.Pdf.PdfDocument, Windows.Data.Pdf, ContentType = WindowsRuntime]
    $null = [Windows.Storage.Streams.InMemoryRandomAccessStream, Windows.Storage.Streams, ContentType = WindowsRuntime]
    $ext = [System.WindowsRuntimeSystemExtensions].GetMethods()
    $asTaskOp = $ext | Where-Object { $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' } | Select-Object -First 1
    $asTaskAct = $ext | Where-Object { $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncAction' } | Select-Object -First 1
    function Wait-Op($op, [Type]$t) { $task = $asTaskOp.MakeGenericMethod($t).Invoke($null, @($op)); $task.Wait(); $task.Result }
    $file = Wait-Op ([Windows.Storage.StorageFile]::GetFileFromPathAsync($path)) ([Windows.Storage.StorageFile])
    $doc = Wait-Op ([Windows.Data.Pdf.PdfDocument]::LoadFromFileAsync($file)) ([Windows.Data.Pdf.PdfDocument])
    $page = $doc.GetPage(0)
    $stream = New-Object Windows.Storage.Streams.InMemoryRandomAccessStream
    $opts = New-Object Windows.Data.Pdf.PdfPageRenderOptions
    $opts.DestinationWidth = 1600
    $asTaskAct.Invoke($null, @($page.RenderToStreamAsync($stream, $opts))).Wait()
    $stream.Seek(0)
    $net = [System.IO.WindowsRuntimeStreamExtensions]::AsStreamForRead($stream)
    $ms = New-Object IO.MemoryStream
    $net.CopyTo($ms)
    return New-Object Drawing.Bitmap $ms
}

$src = Get-SourceBitmap $Source
"source {0} x {1}" -f $src.Width, $src.Height

# bounding box of everything that is not (near) white
$minX = $src.Width; $minY = $src.Height; $maxX = 0; $maxY = 0
for ($y = 0; $y -lt $src.Height; $y += 2) {
    for ($x = 0; $x -lt $src.Width; $x += 2) {
        $c = $src.GetPixel($x, $y)
        if ($c.A -gt 40 -and ($c.R + $c.G + $c.B) -lt 690) {
            if ($x -lt $minX) { $minX = $x }; if ($x -gt $maxX) { $maxX = $x }
            if ($y -lt $minY) { $minY = $y }; if ($y -gt $maxY) { $maxY = $y }
        }
    }
}
$d = [Math]::Max($maxX - $minX, $maxY - $minY) + 2
$cx = ($minX + $maxX) / 2; $cy = ($minY + $maxY) / 2
"patch: centre {0:N0},{1:N0}  diameter {2}" -f $cx, $cy, $d

# round cut-out, smooth edge, transparent outside
$S = 800
$dst = New-Object Drawing.Bitmap $S, $S, ([Drawing.Imaging.PixelFormat]::Format32bppArgb)
$g = [Drawing.Graphics]::FromImage($dst)
$g.SmoothingMode = 'AntiAlias'; $g.InterpolationMode = 'HighQualityBicubic'; $g.PixelOffsetMode = 'HighQuality'
$g.Clear([Drawing.Color]::Transparent)
$scaled = New-Object Drawing.Bitmap $S, $S
$gs = [Drawing.Graphics]::FromImage($scaled)
$gs.InterpolationMode = 'HighQualityBicubic'
$gs.DrawImage($src, (New-Object Drawing.RectangleF 0, 0, $S, $S), (New-Object Drawing.RectangleF ([single]($cx - $d / 2)), ([single]($cy - $d / 2)), ([single]$d), ([single]$d)), [Drawing.GraphicsUnit]::Pixel)
$brush = New-Object Drawing.TextureBrush $scaled
$g.FillEllipse($brush, 1, 1, $S - 2, $S - 2)
$dst.Save($out, [Drawing.Imaging.ImageFormat]::Png)
"saved $out"
$g.Dispose(); $gs.Dispose(); $brush.Dispose(); $scaled.Dispose(); $dst.Dispose(); $src.Dispose()
