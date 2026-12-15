# PowerShell 7. If no external signing directory is specified, leave the HAP unsigned.
param(
  [string]$SigningDir = $env:HCOMPASS_SIGNING_DIR,
  [ValidatePattern('^[a-zA-Z0-9_]+$')][string]$Module = 'entry',
  [ValidateSet('debug','release')][string]$Mode = 'debug'
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Push-Location $root
try {
  if (!$env:DEVECO_SDK_HOME) {
    $tools = Split-Path -Parent (Split-Path -Parent (Get-Command hvigorw).Source)
    $env:DEVECO_SDK_HOME = Join-Path $tools 'sdk'
  }
  if (!$SigningDir -and (Test-Path -LiteralPath '.hcompass/signing-dir.txt')) {
    $SigningDir = (Get-Content -LiteralPath '.hcompass/signing-dir.txt' -Raw).Trim()
  }
  node tools/hcompass.cjs check
  if ($LASTEXITCODE -ne 0) { throw 'Dependency check failed' }
  ohpm install --all
  if ($LASTEXITCODE -ne 0) { throw 'Dependency installation failed' }
  hvigorw --mode module -p "module=$Module@default" -p product=default -p "buildMode=$Mode" default@PackingCheck --no-daemon
  if ($LASTEXITCODE -ne 0) { throw 'HAP packaging failed' }
  if ($SigningDir) {
    & "$PSScriptRoot/sign-oh.ps1" -SigningDir $SigningDir -Project $root -Module $Module
  } else {
    Write-Host "Unsigned HAP: $root/$Module/build/default/outputs/default/$Module-default-unsigned.hap"
  }
} finally {
  Pop-Location
}
