# Local Windows smoke test. The extension sees only a new empty folder and a disposable profile.
param([string]$Code = "$env:LOCALAPPDATA\Programs\Microsoft VS Code\Code.exe")
$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path "$PSScriptRoot\..\..").Path
$base = Join-Path $repo ('.hcompass\ide-test-' + [guid]::NewGuid().ToString('N'))
$ext = Join-Path $base 'extension'
$project = Join-Path $base 'empty-project'
New-Item -ItemType Directory -Path $ext,$project | Out-Null
Push-Location $repo
try {
  $tar = npm.cmd pack ./tools/harness-client --offline --ignore-scripts --pack-destination $base --silent
  if ($LASTEXITCODE -ne 0 -or !$tar) { throw 'Cannot pack the client' }
  Copy-Item -Path "$PSScriptRoot\*.cjs" -Destination $ext
  $manifest = Get-Content -Raw -Encoding UTF8 -LiteralPath "$PSScriptRoot\package.json"
  $manifest.Replace('file:../harness-client', "file:../$tar") | Set-Content -Encoding UTF8 -LiteralPath "$ext\package.json"
  npm.cmd install --prefix $ext --offline --ignore-scripts --no-audit --no-fund
  if ($LASTEXITCODE -ne 0) { throw 'Cannot install the local client' }
  $env:HCOMPASS_NODE = (Get-Command node.exe).Source
  $env:HCOMPASS_HOST = Join-Path $repo 'tools\harness-sdk.cjs'
  $env:HCOMPASS_REPORT = Join-Path $base 'result.txt'
  $options = @("--extensionDevelopmentPath=$ext", "--extensionTestsPath=$ext\integration.cjs",
    "--user-data-dir=$base\profile", "--extensions-dir=$base\addons", '--disable-extensions',
    '--disable-workspace-trust', '--disable-telemetry', '--disable-updates','--disable-gpu',
    '--skip-welcome', '--skip-release-notes', '--disable-crash-reporter', $project)
  $run = Start-Process -FilePath $Code -ArgumentList ($options | ForEach-Object { '"' + $_ + '"' }) -WindowStyle Hidden -PassThru
  if (!$run.WaitForExit(60000)) { throw "Timed out waiting for test process $($run.Id)" }
  Get-Content -LiteralPath $env:HCOMPASS_REPORT -Encoding UTF8
  if ($run.ExitCode -ne 0) { throw 'Extension test failed' }
} finally {
  Pop-Location
}
