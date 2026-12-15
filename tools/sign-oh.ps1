# Optional local OpenHarmony signing. Never copy key stores into a generated project.
param(
  [Parameter(Mandatory)][string]$SigningDir,
  [string]$Sdk = $env:DEVECO_SDK_HOME,
  [string]$Project = (Split-Path -Parent $PSScriptRoot),
  [ValidatePattern('^[a-zA-Z0-9_]+$')][string]$Module = 'entry'
)
$ErrorActionPreference = 'Stop'
$lib = Join-Path $Sdk 'default/openharmony/toolchains/lib'
$jar = Join-Path $lib 'hap-sign-tool.jar'
$store = Join-Path $SigningDir 'OpenHarmony.p12'
$cert = Join-Path $SigningDir 'OpenHarmonyApplication.pem'
$secret = Get-Content -LiteralPath (Join-Path $SigningDir 'signing.local.json') -Raw | ConvertFrom-Json
$bundle = (Get-Content -LiteralPath (Join-Path $Project 'AppScope/app.json5') -Raw | ConvertFrom-Json).app.bundleName
$source = Join-Path $Project "$Module/build/default/outputs/default/$Module-default-unsigned.hap"
if (!(Test-Path -LiteralPath $source) -or !$bundle) { throw 'Build the unsigned module first.' }
$out = Join-Path $Project ".hcompass/signed/$Module"
New-Item -ItemType Directory -Force -Path $out | Out-Null
$profile = Get-Content -LiteralPath (Join-Path $SigningDir 'UnsgnedReleasedProfileTemplate.json') -Raw | ConvertFrom-Json
$profile.'bundle-info'.'bundle-name' = $bundle
$profile.'bundle-info'.apl = 'normal'
$profile.'bundle-info'.'app-feature' = 'hos_normal_app'
$profile.acls = @{ 'allowed-acls' = @() }
$profile.permissions = @{ 'restricted-permissions' = @() }
$profile.uuid = [guid]::NewGuid().ToString()
if ($profile.validity.'not-after' -le [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()) { throw 'Profile expired.' }
[IO.File]::WriteAllText("$out/profile.json", ($profile | ConvertTo-Json -Depth 12), [Text.UTF8Encoding]::new($false))
function Invoke-HapTool([string[]]$Parameters) {
  & java -jar $jar @Parameters
  if ($LASTEXITCODE -ne 0) { throw "hap-sign-tool failed: $($Parameters[0])" }
}
$common = @('-keyAlias','OpenHarmony Application Release','-signAlg','SHA256withECDSA','-mode','localSign',
  '-keystoreFile',$store,'-keystorePwd',$secret.KeystorePassword,'-keyPwd',$secret.KeyPassword)
Invoke-HapTool (@('sign-profile','-profileCertFile',$cert,'-inFile',"$out/profile.json",'-outFile',"$out/profile.p7b") + $common)
Invoke-HapTool (@('sign-app','-appCertFile',$cert,'-profileFile',"$out/profile.p7b",'-inFile',$source,
  '-outFile',"$out/$Module-signed.hap",'-compatibleVersion','23') + $common)
Invoke-HapTool @('verify-app','-inFile',"$out/$Module-signed.hap",'-outCertChain',"$out/chain.cer",'-outProfile',"$out/embedded.p7b")
Invoke-HapTool @('verify-profile','-inFile',"$out/embedded.p7b",'-outFile',"$out/verified.json")
$verified = (Get-Content -LiteralPath "$out/verified.json" -Raw | ConvertFrom-Json).content
if ($verified.'bundle-info'.'bundle-name' -ne $bundle -or $verified.'bundle-info'.apl -ne 'normal') {
  throw 'Unexpected application identity'
}
Write-Host "Verified $bundle ($Module) -> $out/$Module-signed.hap"
