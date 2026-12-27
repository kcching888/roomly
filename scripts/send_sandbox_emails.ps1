param(
  [string]$Secret = $env:NOTIFICATION_WEBHOOK_SECRET,
  [string]$Url = "https://pfpfjbgbmgfcrznweyih.supabase.co/functions/v1/send-notifications",
  [int]$MaxPasses = 10
)

$ErrorActionPreference = "Stop"

# Try loading NOTIFICATION_WEBHOOK_SECRET from local env file if not provided.
if ([string]::IsNullOrWhiteSpace($Secret)) {
  $envFile = Join-Path $PSScriptRoot "..\supabase\.env.mailtrap.local"
  if (Test-Path $envFile) {
    $line = Get-Content $envFile | Where-Object { $_ -match "^NOTIFICATION_WEBHOOK_SECRET=" } | Select-Object -First 1
    if ($line) {
      $Secret = ($line -replace "^NOTIFICATION_WEBHOOK_SECRET=", "").Trim().Trim('"').Trim("'")
    }
  }
}

# Prompt if still missing.
if ([string]::IsNullOrWhiteSpace($Secret)) {
  $Secret = (Read-Host "Enter NOTIFICATION_WEBHOOK_SECRET").Trim()
}

if ([string]::IsNullOrWhiteSpace($Secret)) {
  Write-Error "NOTIFICATION_WEBHOOK_SECRET is required."
  exit 1
}

$totalSent = 0
$totalFailed = 0

try {
  for ($pass = 1; $pass -le $MaxPasses; $pass++) {
    Write-Host "Triggering Roomly notification dispatcher (pass $pass)..." -ForegroundColor Cyan
    $response = Invoke-RestMethod `
      -Method Post `
      -Uri $Url `
      -Headers @{ "x-webhook-secret" = $Secret } `
      -ContentType "application/json" `
      -Body "{}"

    $queued = [int]$response.queued
    $sent = [int]$response.sent
    $failed = [int]$response.failed
    $totalSent += $sent
    $totalFailed += $failed

    Write-Host "  Batch: queued=$queued, sent=$sent, failed=$failed" -ForegroundColor Green

    if ($queued -eq 0 -or $queued -eq $sent -or ($sent -eq 0 -and $failed -eq 0)) {
      break
    }

    if ($pass -lt $MaxPasses) {
      Start-Sleep -Seconds 5
    }
  }

  Write-Host "Total sent: $totalSent (retried/failed attempts: $totalFailed)" -ForegroundColor Green
}
catch {
  $status = $_.Exception.Response.StatusCode.value__
  if ($status -eq 401) {
    Write-Host "401 Unauthorized: x-webhook-secret did not match Supabase's NOTIFICATION_WEBHOOK_SECRET." -ForegroundColor Red
    Write-Host "To set/rotate it in Supabase, run:" -ForegroundColor Yellow
    Write-Host '  supabase secrets set NOTIFICATION_WEBHOOK_SECRET="your-new-secret" --project-ref pfpfjbgbmgfcrznweyih'
  }
  else {
    Write-Host "Request failed (HTTP $status): $($_.Exception.Message)" -ForegroundColor Red
  }
  exit 1
}
