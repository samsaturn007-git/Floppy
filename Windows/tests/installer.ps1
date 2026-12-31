# Only for a clean, disposable Windows hosted runner. Use UI Automation on
# the exact installer dialog. Never click a similarly titled user window.
param([Parameter(Mandatory=$true)][string]$Setup, [string]$PreviousSetup)
$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted') {
  throw 'Installer test requires a disposable GitHub-hosted VM.'
}
$installed = Join-Path $env:LOCALAPPDATA 'Programs\Floppy'
$shortcut = Join-Path ([Environment]::GetFolderPath('Programs')) 'Floppy.lnk'
$data=Join-Path $env:LOCALAPPDATA 'Floppy'
if ((Test-Path $installed) -or (Test-Path $shortcut) -or (Test-Path $data) -or
    (Test-Path "$installed.previous") -or (Test-Path "$installed.newer") -or (Test-Path "$installed.removed")) { throw 'An existing installation was detected.' }
Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes
Add-Type @'
using System;
using System.Runtime.InteropServices;
public class SetupDialog {
    [DllImport("user32.dll")] public static extern IntPtr GetDlgItem(IntPtr window, int id);
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr hwnd, uint msg, IntPtr w, IntPtr l);
}
'@
function Invoke-FloppySetup([string]$Mode,[string]$Path=$Setup) {
$launch=@{FilePath=(Resolve-Path -LiteralPath $Path).Path;PassThru=$true}
if($Mode){$launch.ArgumentList=$Mode}
$process=Start-Process @launch
$filter = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ProcessIdProperty, [int]$process.Id)
$dialog=$null
for ($i=0;$i -lt 120 -and !$dialog;$i++) {
  Start-Sleep -Milliseconds 250
  $dialog = [System.Windows.Automation.AutomationElement]::RootElement.FindFirst([System.Windows.Automation.TreeScope]::Children,$filter)
}
if (!$dialog -or $dialog.Current.Name -ne 'Floppy for Windows') { throw 'Setup dialog unavailable.' }
$condition=New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::AutomationIdProperty,'6')
$button=$dialog.FindFirst([System.Windows.Automation.TreeScope]::Descendants,$condition)
if (!$button) { throw 'Missing setup confirmation button.' }
# The classic Win32 MessageBox on Server can lack UIA InvokePattern.
# Only click the IDYES control belonging to the exact setup process.
$yes = [SetupDialog]::GetDlgItem([IntPtr]$dialog.Current.NativeWindowHandle, 6)
if ($yes -eq [IntPtr]::Zero -or ![SetupDialog]::PostMessage($yes, 0xF5, [IntPtr]::Zero, [IntPtr]::Zero)) { throw 'Cannot confirm installation.' }
if (!$process.WaitForExit(90000) -or $process.ExitCode -ne 0) { throw 'Setup did not finish.' }
}
if($PreviousSetup){Invoke-FloppySetup -Path $PreviousSetup} else {Invoke-FloppySetup}
$exe=Join-Path $installed 'Floppy.exe'
if (!(Test-Path $exe) -or !(Test-Path $shortcut)) { throw 'Missing executable or Start menu shortcut.' }
$link=(New-Object -ComObject WScript.Shell).CreateShortcut($shortcut)
if ($link.TargetPath -ne $exe) { throw 'Incorrect Start menu target.' }
function Stop-InstalledFixture {
$desktop=$null
for ($i=0;$i -lt 60 -and !$desktop;$i++) {
  Start-Sleep -Milliseconds 500
  $desktop = Get-Process -Name Floppy -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $exe -and $_.MainWindowTitle -eq 'Floppy' } | Select-Object -First 1
}
if (!$desktop) {throw 'Installed app did not launch.'}
Write-Output 'PASS installer, Start menu target and first window'
# The freshly installed app auto-starts. Close that disposable instance so
# Playwright can start the same EXE with an isolated test profile.
Get-Process -Name Floppy -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $exe } | Stop-Process -Force -ErrorAction SilentlyContinue
Start-Sleep -Seconds 2
}
Stop-InstalledFixture
$metadata=Join-Path $installed 'resources\app\package.json'
function Get-FloppyVersion { (Get-Content -LiteralPath $metadata -Raw | ConvertFrom-Json).version }
function Test-TransferPhase([string]$Phase,[string]$Program=$installed) {
  $mode=$env:ELECTRON_RUN_AS_NODE
  try {
    $env:ELECTRON_RUN_AS_NODE='1'
    & "$Program\Floppy.exe" (Join-Path $PSScriptRoot 'upgrade.js') "$Program\resources\app\app" $data $Phase | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "Failed to verify transfer during $Phase." }
  } finally { $env:ELECTRON_RUN_AS_NODE=$mode }
}
$original=Get-FloppyVersion
$originalDigest=(Get-FileHash -LiteralPath $metadata).Hash
[IO.File]::WriteAllText((Join-Path $data 'upgrade-fixture.flag'),'Disposable installer test')
Test-TransferPhase 'seed'
$marker=Join-Path $installed 'old-version-probe.txt'
[IO.File]::WriteAllText($marker,'old version')
Invoke-FloppySetup
Stop-InstalledFixture
if ((Test-Path $marker) -or !(Test-Path "$installed.previous\old-version-probe.txt")) {throw 'Update mixed old and new program trees.'}
$upgraded=Get-FloppyVersion
if ($PreviousSetup -and $upgraded -eq $original) {throw 'Expected a different build.'}
Test-TransferPhase 'upgrade'
Invoke-FloppySetup '--rollback'
if ((Get-FileHash -LiteralPath $metadata).Hash -ne $originalDigest) {throw 'Wrong build after rollback.'}
Test-TransferPhase 'rollback'
if (!(Test-Path $marker) -or !(Test-Path "$installed.newer\Floppy.exe")) {throw 'Rollback failed.'}
if ($env:FLOPPY_REMOVE_TEST -ne '1') {
  Write-Output 'PASS staged reinstall, rollback and user data retention'
  return
}
Invoke-FloppySetup '--uninstall'
if ((Test-Path $installed) -or (Test-Path $shortcut) -or !(Test-Path "$installed.removed\Floppy.exe")) {throw 'Removal failed.'}
Test-TransferPhase 'removed' "$installed.removed"
Write-Output 'PASS staged reinstall, rollback, removal and user data retention'
