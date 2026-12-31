# Observe a signed desktop process and verify a designated read-only test file.
# Run once for each drive route on the Windows machines under qualification.
param(
  [Parameter(Mandatory=$true)][int]$ProcessId,
  [Parameter(Mandatory=$true)][ValidatePattern('^[a-fA-F0-9]{40}$')][string]$Thumbprint,
  [Parameter(Mandatory=$true)][ValidateSet('WinFsp','CloudFiles')][string]$Route,
  [Parameter(Mandatory=$true)][string]$ReadProbe,
  [Parameter(Mandatory=$true)][ValidatePattern('^[a-fA-F0-9]{64}$')][string]$ExpectedSha256
)
$ErrorActionPreference='Stop'
$target=Get-Process -Id $ProcessId
if($target.ProcessName -ne 'Floppy' -or !$target.MainWindowHandle.ToInt64()){throw 'Select the running Floppy desktop window.'}
$binary=$target.Path
$signature=Get-AuthenticodeSignature -LiteralPath $binary
if($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Thumbprint -ne $Thumbprint -or !$signature.TimeStamperCertificate){throw 'Use the signed, timestamped release candidate.'}
$hash=(Get-FileHash -LiteralPath $binary -Algorithm SHA256).Hash
$sample=(Get-Item -LiteralPath $ReadProbe)
if($sample.PSIsContainer -or $sample.Length -lt 4096 -or $sample.Length -gt 16777216){throw 'Provide one generated 4 KiB to 16 MiB probe file.'}
$report=Join-Path $PWD ("soak-$Route-"+[guid]::NewGuid()+'.jsonl')
Write-Output "Soak log $report"
$clock=[Diagnostics.Stopwatch]::StartNew()
$last=0
$deadline=[TimeSpan]::FromHours(72)
do {
  $target.Refresh()
  if($target.HasExited -or !$target.Responding){throw 'Desktop process exited or hung.'}
  $read=[Diagnostics.Stopwatch]::StartNew()
  $actual=(Get-FileHash -LiteralPath $sample.FullName -Algorithm SHA256).Hash
  $read.Stop()
  if ($actual -ne $ExpectedSha256){throw 'Drive readback mismatch.'}
  $elapsed=$clock.Elapsed.TotalSeconds
  if($elapsed-$last -gt 120){throw 'Monitoring interrupted or drive unavailable for over two minutes.'}
  $last=$elapsed
  [ordered]@{
    utc=[DateTime]::UtcNow.ToString('o');route=$Route;hostBuild=[Environment]::OSVersion.Version.ToString()
    binary=$hash;sample=$actual;seconds=$elapsed;readMs=$read.ElapsedMilliseconds
    privateBytes=$target.PrivateMemorySize64;handles=$target.HandleCount;cpuSeconds=$target.CPU
  } | ConvertTo-Json -Compress | Add-Content -LiteralPath $report -Encoding UTF8
  if($clock.Elapsed -ge $deadline){break}
  Start-Sleep -Seconds 60
} while($true)
if($target.HasExited -or (Get-FileHash -LiteralPath $binary -Algorithm SHA256).Hash -ne $hash){throw 'Build changed.'}
Write-Output "PASS 72 hours of process and probe monitoring on $Route. Review resource trends in $report."
