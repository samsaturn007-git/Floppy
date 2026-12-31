# Run on a Windows machine with publisher trust and timestamp chain validation.
param(
  [Parameter(Mandatory=$true)][string]$Release,
  [Parameter(Mandatory=$true)][ValidatePattern('^[A-Fa-f0-9]{40}$')][string]$Thumbprint
)
$ErrorActionPreference='Stop'
function Confirm-FloppySignature([string]$Path) {
  $signature=Get-AuthenticodeSignature -LiteralPath $Path
  if($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Thumbprint -ne $Thumbprint -or !$signature.TimeStamperCertificate) {
    throw "A trusted, timestamped signature from the expected publisher is required for $Path."
  }
  Write-Output "PASS signed and timestamped $Path"
}
$folder=(Resolve-Path -LiteralPath $Release).Path
$expected=@('Floppy-Setup-x64.exe','Floppy-Windows-x64.zip','Floppy-Windows-Source.zip')
$manifest=@(Get-Content -LiteralPath (Join-Path $folder 'SHA256SUMS'))
if($manifest.Count -ne $expected.Count){throw 'Unexpected manifest.'}
foreach($file in $expected){
  $digest=(Get-FileHash -LiteralPath (Join-Path $folder $file) -Algorithm SHA256).Hash
  if($manifest -notcontains "$digest  $file"){throw "Incorrect hash for $file."}
}
Confirm-FloppySignature (Join-Path $folder 'Floppy-Setup-x64.exe')
$root=Join-Path ([IO.Path]::GetTempPath()) ('floppy-verify-'+[guid]::NewGuid())
New-Item -ItemType Directory -Path $root | Out-Null
try {
  Expand-Archive -LiteralPath (Join-Path $folder 'Floppy-Windows-x64.zip') -DestinationPath $root
  $package=Join-Path $root 'Floppy\resources\app\app\assets\Floppy-Explorer.msix'
  if(Test-Path -LiteralPath $package){
    Confirm-FloppySignature $package
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archive=[IO.Compression.ZipFile]::OpenRead($package)
    try{
      $file=Join-Path $root 'FloppyCommand.dll'
      [IO.Compression.ZipFileExtensions]::ExtractToFile($archive.GetEntry('FloppyCommand.dll'),$file)
      Confirm-FloppySignature $file
    }finally{$archive.Dispose()}
  }
  foreach($exe in @('Floppy','floppy-agent','floppy-recover','floppy-drive','floppy-cloud')){
    Confirm-FloppySignature (Join-Path $root "Floppy\$exe.exe")
  }
} finally {Remove-Item -LiteralPath $root -Recurse -Force}
