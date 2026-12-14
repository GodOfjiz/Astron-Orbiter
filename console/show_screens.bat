@echo off
rem Lists every screen with its position. Use the USB-C screen's X,Y
rem as $PanelX / $PanelY at the top of console\start_astron.ps1.
powershell -NoProfile -Command "Add-Type -AssemblyName System.Windows.Forms; [System.Windows.Forms.Screen]::AllScreens | ForEach-Object { '{0}  main={1}  X={2} Y={3}  size {4}x{5}' -f $_.DeviceName, $_.Primary, $_.Bounds.X, $_.Bounds.Y, $_.Bounds.Width, $_.Bounds.Height }"
pause
