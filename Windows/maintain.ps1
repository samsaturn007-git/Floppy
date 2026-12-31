$ErrorActionPreference='Stop'
$exe=$env:FLOPPY_EXE
$shell=New-Object -ComObject WScript.Shell
$program=Join-Path ([Environment]::GetFolderPath('Programs')) 'Floppy.lnk'
$send=Join-Path ([Environment]::GetFolderPath('SendTo')) 'Organize with Floppy.lnk'
$actions=Join-Path ([Environment]::GetFolderPath('SendTo')) 'Floppy Quick Actions.lnk'
if($env:FLOPPY_OPERATION -eq 'check'){
  $directory=Split-Path -Parent $exe
  $running=@(Get-Process -Name Floppy,floppy-drive,floppy-cloud,floppy-agent,floppy-recover -ErrorAction SilentlyContinue |
    Where-Object { !$_.Path -or (Split-Path -Parent $_.Path) -eq $directory })
  if($running.Count){throw 'Quit Floppy and its helpers first.'}
  exit 0
}
if($env:FLOPPY_OPERATION -eq 'remove'){
  $record=Join-Path $env:LOCALAPPDATA 'Floppy\Explorer.package'
  if(Test-Path -LiteralPath $record){
    $name=(Get-Content -LiteralPath $record -Raw).Trim()
    $entry=Get-AppxPackage -Name Floppy.ExplorerActions | Where-Object PackageFullName -eq $name
    if($entry){
      Remove-AppxPackage -Package $entry.PackageFullName
      Remove-Item -LiteralPath $record
    }
  }
  # Leave a command from a different portable installation alone.
  $owner=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Software\Classes\*\shell\Floppy.QuickActions\command')
  if ($owner) {
    try {$owned=$owner.GetValue('') -eq ('"'+$exe+'" --floppy-actions "%1"')} finally {$owner.Dispose()}
    if ($owned) {Set-FloppyExplorerCommand $exe $false}
  }
  foreach($link in @($program,$send,$actions)){
    if(Test-Path -LiteralPath $link -PathType Leaf){
      $old=$shell.CreateShortcut($link)
      if($old.TargetPath -eq $exe -and ($old.Arguments -in @('','--floppy-organize','--floppy-actions'))){
        Remove-Item -LiteralPath $link
      }
    }
  }
  $key='HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
  $run=Get-ItemProperty -LiteralPath $key -ErrorAction SilentlyContinue
  if($run){
    foreach($name in @('Floppy','Floppy.Desktop')){
      if($run.$name -and $run.$name.Trim('"') -eq $exe){Remove-ItemProperty -LiteralPath $key -Name $name}
    }
  }
  exit 0
}
$start=$shell.CreateShortcut($program)
if((Test-Path -LiteralPath $program) -and $start.TargetPath -ne $exe){throw 'Shortcut already owned.'}
$start.TargetPath=$exe
$start.Save()
