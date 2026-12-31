# From an x64 Visual Studio Developer PowerShell with the Windows SDK.
param([string]$Thumbprint,[uri]$TimestampUrl,[switch]$Test)
$ErrorActionPreference='Stop'
if ($Test -and !$Thumbprint) {throw 'Use a publisher certificate to sign the field probe.'}
if ($Thumbprint -and ($TimestampUrl.Scheme -ne 'https' -or $Thumbprint -notmatch '^[a-fA-F0-9]{40}$')) {throw 'Use a certificate thumbprint and HTTPS timestamp service.'}
if ($env:VSCMD_ARG_TGT_ARCH -ne 'x64') {throw 'Use an x64 Visual Studio Developer PowerShell.'}
Push-Location (Join-Path $PSScriptRoot '..')
try {
  New-Item -ItemType Directory -Force -Path build | Out-Null
  foreach($item in @(@{Source='CloudProbe';Name='Floppy-Cloud-Probe'},@{Source='CloudRoot';Name='floppy-cloud'})) {
    $file="build\$($item.Name).exe"
    $source=$item.Source
    & cl.exe /nologo /EHsc /std:c++17 /W4 /MT /DUNICODE /D_UNICODE /D_WIN32_WINNT=0x0A00 /DNTDDI_VERSION=0x0A00000C "native\$source.cpp" "/Fobuild\$source.obj" "/Fe$file" /link Uuid.lib
    if ($LASTEXITCODE) {throw "Cloud Files SDK build failed for $file."}
    if ($Thumbprint) {
      & signtool.exe sign /sha1 $Thumbprint /fd SHA256 /tr $TimestampUrl.AbsoluteUri /td SHA256 $file
      if($LASTEXITCODE){throw 'Signing failed.'}
      $signature=Get-AuthenticodeSignature -LiteralPath $file
      if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Thumbprint -ne $Thumbprint -or !$signature.TimeStamperCertificate) {throw "Signature verification failed for $file."}
    }
  }
  if ($Test) {
    & .\build\Floppy-Cloud-Probe.exe --disposable-probe
    if($LASTEXITCODE){throw 'Native route remains unqualified. Inspect the generated probe folder.'}
  }
} finally {Pop-Location}
