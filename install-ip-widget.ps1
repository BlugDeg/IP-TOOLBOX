# install-ip-widget.ps1 - richtet das IP-Widget im Autostart ein (ohne sichtbares PowerShell-Fenster)
# Installieren:   powershell -ExecutionPolicy Bypass -File .\install-ip-widget.ps1
# Entfernen:      powershell -ExecutionPolicy Bypass -File .\install-ip-widget.ps1 -Uninstall
param([switch]$Uninstall)

$ErrorActionPreference = 'Stop'
$dir     = Join-Path $env:LOCALAPPDATA 'IpWidget'
$dst     = Join-Path $dir 'ip-widget.ps1'
$lnkPath = Join-Path ([Environment]::GetFolderPath('Startup')) 'IP-Widget.lnk'
$conhost = Join-Path $env:WINDIR 'System32\conhost.exe'

function Stop-Widget {
    # laufende Instanzen beenden (ausser diesem Installer selbst)
    Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" |
        Where-Object { $_.CommandLine -like '*ip-widget.ps1*' -and $_.ProcessId -ne $PID } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
}

if ($Uninstall) {
    Stop-Widget
    Remove-Item $lnkPath -Force -ErrorAction SilentlyContinue
    Remove-Item $dir -Recurse -Force -ErrorAction SilentlyContinue
    Write-Host "IP-Widget entfernt (Autostart-Verknuepfung und $dir)." -ForegroundColor Green
    return
}

$src = Join-Path $PSScriptRoot 'ip-widget.ps1'
if (-not (Test-Path $src)) { throw "ip-widget.ps1 nicht gefunden in $PSScriptRoot - bitte beide Dateien in denselben Ordner legen." }

# 1. Script an festen Ort kopieren (Downloads ist kein guter Dauerort)
New-Item -ItemType Directory -Path $dir -Force | Out-Null
Copy-Item $src $dst -Force
Unblock-File $dst    # "aus dem Internet heruntergeladen"-Markierung entfernen

# 2. Autostart-Verknuepfung: conhost --headless startet PowerShell ganz ohne Fenster
$psArgs = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$dst`""
$ws  = New-Object -ComObject WScript.Shell
$lnk = $ws.CreateShortcut($lnkPath)
$lnk.TargetPath       = $conhost
$lnk.Arguments        = "--headless powershell.exe $psArgs"
$lnk.WorkingDirectory = $dir
$lnk.WindowStyle      = 7      # minimiert, falls doch etwas aufgehen sollte
$lnk.Description      = 'Lokale IP in der Taskleiste'
$lnk.Save()

# 3. alte Instanz beenden und neu starten
Stop-Widget
Start-Sleep -Milliseconds 500
Start-Process -FilePath $conhost -ArgumentList "--headless powershell.exe $psArgs"

Write-Host "Installiert:" -ForegroundColor Green
Write-Host "  Script:    $dst"
Write-Host "  Autostart: $lnkPath"
