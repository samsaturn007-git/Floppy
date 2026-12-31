# Run with the extracted preview at -Folder. Uses disposable local data only.
param([Parameter(Mandatory=$true)][string]$Folder,[switch]$Codecs)
$ErrorActionPreference = 'Stop'
$folder = (Resolve-Path -LiteralPath $Folder).Path
$root = Join-Path ([IO.Path]::GetTempPath()) ('floppy-test-' + [guid]::NewGuid())
$previous = $env:LOCALAPPDATA
$token = $env:FLOPPY_GRANT
try {
  New-Item -ItemType Directory -Path $root | Out-Null
  $env:LOCALAPPDATA = $root
  $env:FLOPPY_GRANT = ''
  $priorMode=$env:ELECTRON_RUN_AS_NODE
  try {
    $env:ELECTRON_RUN_AS_NODE='1'
    & "$folder\Floppy.exe" (Join-Path $PSScriptRoot 'native-win.js') $folder | Out-Host
    if ($LASTEXITCODE) {throw 'Packaged native integration failed.'}
    if($Codecs) {
      & "$folder\Floppy.exe" (Join-Path $PSScriptRoot 'codecs-win.js') $folder | Out-Host
      if ($LASTEXITCODE) {throw 'Windows HEIC or face detector test failed.'}
    }
  } finally {$env:ELECTRON_RUN_AS_NODE=$priorMode}
  $kit = Join-Path $PSScriptRoot '..\..\Samples\RestoreDrill\Sample.floppykit'
  $vault = Join-Path $PSScriptRoot '..\..\Samples\RestoreDrill\Vault'
  & "$folder\floppy-recover.exe" $vault $kit "$root\Restored"
  if ($LASTEXITCODE -or !(Test-Path -LiteralPath "$root\Restored\Floppy-checksums.txt")) { throw 'Recovery failed.' }
  $OutputEncoding = [Text.UTF8Encoding]::new($false)
  $tools = '{"id":1,"jsonrpc":"2.0","method":"tools/list"}' | & "$folder\floppy-agent.exe" --desktop-plugin
  if ($LASTEXITCODE -or ($tools | ConvertFrom-Json).result.tools.Count -ne 6) { throw 'Agent discovery failed.' }
  & "$folder\floppy-drive.exe" mount --help | Out-Null
  if ($LASTEXITCODE) {throw 'Mount command missing.'}
  & "$folder\floppy-drive.exe" --config "$root\test.conf" copyto $kit "$root\sample-copy"
  if ($LASTEXITCODE -or [Convert]::ToBase64String([IO.File]::ReadAllBytes($kit)) -ne [Convert]::ToBase64String([IO.File]::ReadAllBytes("$root\sample-copy"))) { throw 'Local readback failed.' }
  Write-Output 'Recovery, agent discovery and local drive helper passed.'
} finally {
  $env:LOCALAPPDATA = $previous
  $env:FLOPPY_GRANT = $token
  if (Test-Path $root) { Remove-Item -LiteralPath $root -Recurse -Force }
}
