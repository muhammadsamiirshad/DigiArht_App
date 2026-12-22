# Starts the phone app and the admin console together, with one command (Windows PowerShell):
#   powershell -ExecutionPolicy Bypass -File tools\run_all.ps1            (from the app folder)
#   powershell -ExecutionPolicy Bypass -File tools\run_all.ps1 -DebugMode (phone app in debug mode, with hot reload)
# The admin console opens in Chrome in its own window (http://localhost:5000); the phone app runs here.
param([switch]$DebugMode)
$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')

if (-not (Test-Path 'config\dev.json')) {
    Write-Host 'config\dev.json is missing: copy config\dev.example.json to config\dev.json and fill it in.' -ForegroundColor Red
    exit 1
}

flutter pub get | Out-Null

# the first Android phone that is plugged in (USB debugging on)
$devices = flutter devices --machine | ConvertFrom-Json
$phone = $devices | Where-Object { $_.targetPlatform -like 'android*' } | Select-Object -First 1
if (-not $phone) {
    Write-Host 'No Android phone found. Plug it in, allow USB debugging, and check with: flutter devices' -ForegroundColor Red
    exit 1
}

Write-Host 'Starting the admin console in Chrome (new window)...' -ForegroundColor Cyan
Start-Process cmd -ArgumentList '/k', 'title DigiArht admin console && flutter run -d chrome -t lib/main_admin.dart --web-port 5000 --no-pub --dart-define-from-file=config/dev.json'

$mode = if ($DebugMode) { '--debug' } else { '--release' }
Write-Host "Starting the app on $($phone.name) ($mode)..." -ForegroundColor Cyan
flutter run -d $phone.id $mode --no-pub --dart-define-from-file=config/dev.json
