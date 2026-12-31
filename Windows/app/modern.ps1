# Current user only. No unsigned, portable or renderer-selected package path.
$ErrorActionPreference='Stop'
$data=ConvertFrom-Json $env:FLOPPY_DATA
$dest=Join-Path $env:LOCALAPPDATA 'Programs\Floppy'
$exe=Join-Path $dest 'Floppy.exe'
$record=Join-Path $env:LOCALAPPDATA 'Floppy\Explorer.package'
if($data.exe -ine $exe -or [Environment]::OSVersion.Version.Build -lt 22000){throw 'Use the installed Windows 11 app.'}
$app=Get-AuthenticodeSignature -LiteralPath $exe
if($app.Status -ne 'Valid' -or !$app.TimeStamperCertificate){throw 'A signed and timestamped installation is required.'}
$name='Floppy.ExplorerActions'
$subject=$app.SignerCertificate.Subject
function Get-FloppyEntry {
  Get-AppxPackage -Name $name | Where-Object { $_.Publisher -eq $subject -and $_.Architecture -eq 'X64' }
}
if(!$data.enable){
  if(!(Test-Path -LiteralPath $record -PathType Leaf)){return}
  $owned=(Get-Content -LiteralPath $record -Raw).Trim()
  $entry=Get-FloppyEntry | Where-Object PackageFullName -eq $owned
  if(!$entry){throw 'Check the installed package and publisher before removal.'}
  Remove-AppxPackage -Package $owned
  if(Get-FloppyEntry | Where-Object PackageFullName -eq $owned){throw 'The Explorer package is still registered.'}
  Remove-Item -LiteralPath $record
  return
}
$package=Join-Path $dest 'resources\app\app\assets\Floppy-Explorer.msix'
$lock=[IO.File]::Open($package,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
try{
  $sig=Get-AuthenticodeSignature -LiteralPath $package
  if($sig.Status -ne 'Valid' -or !$sig.TimeStamperCertificate -or $sig.SignerCertificate.Thumbprint -ne $app.SignerCertificate.Thumbprint){throw 'Explorer package signing identity mismatch.'}
  Add-Type -AssemblyName System.IO.Compression
  $zip=[IO.Compression.ZipArchive]::new($lock,[IO.Compression.ZipArchiveMode]::Read,$true)
  try{
    if(!$zip.GetEntry('AppxSignature.p7x') -or !$zip.GetEntry('FloppyCommand.dll')){throw 'Incomplete Explorer package.'}
    $stream=$zip.GetEntry('AppxManifest.xml').Open()
    try{
      $doc=[xml]::new()
      $doc.XmlResolver=$null
      $doc.Load($stream)
    }finally{$stream.Dispose()}
    $id=$doc.Package.Identity
    if($id.Name -ne $name -or $id.Publisher -ne $subject -or $id.ProcessorArchitecture -ne 'x64' -or $id.Version -ne $data.version){throw 'Use the matching release of Floppy Quick Actions.'}
  }finally{$zip.Dispose()}
  Add-AppxPackage -Path $package -ExternalLocation $dest
  $entry=Get-FloppyEntry | Where-Object { $_.Version.ToString() -eq $id.Version }
  if(!$entry){throw 'Registration could not be verified.'}
  $entry.PackageFullName | Set-Content -LiteralPath $record -Encoding Ascii
}finally{$lock.Dispose()}
