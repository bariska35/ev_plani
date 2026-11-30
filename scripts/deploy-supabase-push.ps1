param(
  [Parameter(Mandatory = $true)]
  [ValidatePattern('^https://')]
  [string]$AppOrigin,

  [string]$ProjectRef = 'lhgzrtfeebxmommbzszr',
  [string]$VapidSubject = 'mailto:admin@evplani.app'
)

$ErrorActionPreference = 'Stop'
$privateKeyPath = Join-Path $env:TEMP 'ev_plani_vapid_private.txt'
$secretFile = Join-Path $env:TEMP 'ev_plani_supabase_secrets.env'
$envPath = Join-Path (Get-Location) '.env.local'

if (-not (Test-Path -LiteralPath $privateKeyPath)) {
  throw "VAPID private key temp file not found: $privateKeyPath. Generate a new VAPID key pair before deploying."
}
if (-not (Test-Path -LiteralPath $envPath)) {
  throw '.env.local not found in the project root.'
}

$publicLine = Get-Content -LiteralPath $envPath | Where-Object { $_ -match '^VITE_VAPID_PUBLIC_KEY=' } | Select-Object -First 1
if (-not $publicLine) { throw 'VITE_VAPID_PUBLIC_KEY is missing from .env.local.' }
$publicKey = $publicLine.Substring('VITE_VAPID_PUBLIC_KEY='.Length).Trim()
$privateKey = (Get-Content -LiteralPath $privateKeyPath -Raw).Trim()
if (-not $publicKey -or -not $privateKey) { throw 'VAPID key is empty.' }

@(
  "VAPID_PUBLIC_KEY=$publicKey"
  "VAPID_PRIVATE_KEY=$privateKey"
  "VAPID_SUBJECT=$VapidSubject"
  "APP_ORIGIN=$AppOrigin"
) | Set-Content -LiteralPath $secretFile -Encoding ascii

try {
  npx.cmd supabase secrets set --project-ref $ProjectRef --env-file $secretFile
  if ($LASTEXITCODE -ne 0) { throw 'Supabase secret upload failed.' }
  Remove-Item -LiteralPath $secretFile -Force
  Remove-Item -LiteralPath $privateKeyPath -Force

  npx.cmd supabase functions deploy push-event --project-ref $ProjectRef
  if ($LASTEXITCODE -ne 0) { throw 'Edge Function deployment failed.' }
  Write-Host 'Push secrets configured and push-event deployed.'
}
finally {
  if (Test-Path -LiteralPath $secretFile) { Remove-Item -LiteralPath $secretFile -Force }
}
