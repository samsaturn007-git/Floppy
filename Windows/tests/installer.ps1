# Only for a clean, disposable Windows hosted runner. Use UI Automation on
# the exact installer dialog. Never click a similarly titled user window.
param([Parameter(Mandatory=$true)][string]$Setup)
$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted') {
  throw 'Installer test requires a disposable GitHub-hosted VM.'
}
$installed = Join-Path $env:LOCALAPPDATA 'Programs\Floppy'
$shortcut = Join-Path ([Environment]::GetFolderPath('Programs')) 'Floppy.lnk'
if ((Test-Path $installed) -or (Test-Path $shortcut)) { throw 'An existing installation was detected.' }
Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes
$process = Start-Process -FilePath (Resolve-Path $Setup).Path -PassThru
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
Add-Type @'
using System;
using System.Runtime.InteropServices;
public class SetupDialog {
    [DllImport("user32.dll")] public static extern IntPtr GetDlgItem(IntPtr window, int id);
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr hwnd, uint msg, IntPtr w, IntPtr l);
}
'@
$yes = [SetupDialog]::GetDlgItem([IntPtr]$dialog.Current.NativeWindowHandle, 6)
if ($yes -eq [IntPtr]::Zero -or ![SetupDialog]::PostMessage($yes, 0xF5, [IntPtr]::Zero, [IntPtr]::Zero)) { throw 'Cannot confirm installation.' }
if (!$process.WaitForExit(90000) -or $process.ExitCode -ne 0) { throw 'Setup did not finish.' }
$exe=Join-Path $installed 'Floppy.exe'
if (!(Test-Path $exe) -or !(Test-Path $shortcut)) { throw 'Missing executable or Start menu shortcut.' }
$link=(New-Object -ComObject WScript.Shell).CreateShortcut($shortcut)
if ($link.TargetPath -ne $exe) { throw 'Incorrect Start menu target.' }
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
