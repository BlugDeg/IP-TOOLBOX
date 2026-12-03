# uninstall-ip-widget.ps1 - entfernt das IP-Widget vollstaendig
# Aufruf: powershell -ExecutionPolicy Bypass -File .\uninstall-ip-widget.ps1
$ErrorActionPreference = 'Stop'

$dir     = Join-Path $env:LOCALAPPDATA 'IpWidget'
$lnkPath = Join-Path ([Environment]::GetFolderPath('Startup')) 'IP-Widget.lnk'

# 1. laufende Instanzen beenden
$procs = Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" |
    Where-Object { $_.CommandLine -like '*ip-widget.ps1*' -and $_.ProcessId -ne $PID }
foreach ($p in $procs) { Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue }
Write-Host ("Beendete Instanzen:   {0}" -f @($procs).Count)

# 2. Autostart-Verknuepfung entfernen
if (Test-Path $lnkPath) { Remove-Item $lnkPath -Force; Write-Host "Autostart entfernt:   $lnkPath" }
else { Write-Host "Autostart:            nicht vorhanden" }

# 3. installierte Kopie entfernen (der Quellordner, z. B. Documents\IP-TOOLBOX, bleibt)
Start-Sleep -Milliseconds 300
if (Test-Path $dir) { Remove-Item $dir -Recurse -Force; Write-Host "Ordner entfernt:      $dir" }
else { Write-Host "Ordner:               nicht vorhanden" }

Write-Host "IP-Widget deinstalliert." -ForegroundColor Green
