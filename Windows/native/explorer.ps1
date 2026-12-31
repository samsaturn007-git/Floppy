# Run from an x64 Visual Studio Developer PowerShell. No registration unless -Install is supplied.
param([Parameter(Mandatory=$true)][string]$Thumbprint,[Parameter(Mandatory=$true)][uri]$TimestampUrl,[switch]$Install)
$ErrorActionPreference='Stop'
if ($TimestampUrl.Scheme -ne 'https' -or $Thumbprint -notmatch '^[a-fA-F0-9]{40}$'){throw 'Use a certificate thumbprint and HTTPS timestamp service.'}
$cert=Get-Item -LiteralPath "Cert:\CurrentUser\My\$Thumbprint"
function Set-FloppySignature($File) {
  & signtool.exe sign /sha1 $Thumbprint /fd SHA256 /tr $TimestampUrl.AbsoluteUri /td SHA256 $File
  if ($LASTEXITCODE) {throw 'Signing failed.'}
  $signature=Get-AuthenticodeSignature -LiteralPath $File
  if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Thumbprint -ne $Thumbprint -or !$signature.TimeStamperCertificate) {throw 'Signature verification failed.'}
}
Push-Location (Join-Path $PSScriptRoot '..')
try {
  if ($env:VSCMD_ARG_TGT_ARCH -ne 'x64') {throw 'Use an x64 Visual Studio Developer PowerShell.'}
  $source=Join-Path $PWD ('build\Explorer-'+[guid]::NewGuid())
  New-Item -ItemType Directory -Force -Path $source | Out-Null
  & cl.exe /nologo /LD /EHsc /std:c++17 /W4 /MT /DUNICODE /D_UNICODE /D_WIN32_WINNT=0x0A00 native\ExplorerCommand.cpp /Fobuild\ExplorerCommand.obj "/Fe$source\FloppyCommand.dll" /link /DEF:native\ExplorerCommand.def /IMPLIB:build\ExplorerCommand.lib
  if ($LASTEXITCODE) {throw 'Explorer command build failed.'}
  Set-FloppySignature "$source\FloppyCommand.dll"
  Copy-Item artwork\icon.png "$source\Icon.png"
  [xml]$manifest=Get-Content -Raw native\AppxManifest.xml
  $manifest.Package.Identity.Publisher=$cert.Subject
  $manifest.Save("$source\AppxManifest.xml")
  $package=Join-Path $PWD 'build\Floppy-Explorer.msix'
  & makeappx.exe pack /o /nv /d $source /p $package
  if ($LASTEXITCODE) {throw 'MSIX packaging failed.'}
  Set-FloppySignature $package
  if($Install){
    $dest=Join-Path $env:LOCALAPPDATA 'Programs\Floppy'
    $signature=Get-AuthenticodeSignature "$dest\Floppy.exe"
    if($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Thumbprint -ne $cert.Thumbprint -or !$signature.TimeStamperCertificate){throw 'Install the matching signed application first.'}
    Add-AppxPackage -Path $package -ExternalLocation $dest
    $entry=Get-AppxPackage -Name Floppy.ExplorerActions | Where-Object Publisher -eq $cert.Subject
    if(!$entry){throw 'Shell package registration failed.'}
    $state=Join-Path $env:LOCALAPPDATA 'Floppy'
    New-Item -ItemType Directory -Force -Path $state | Out-Null
    $entry.PackageFullName | Set-Content -LiteralPath "$state\Explorer.package" -Encoding Ascii
  }
} finally {Pop-Location}
