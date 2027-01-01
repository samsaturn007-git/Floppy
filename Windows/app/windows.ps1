$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$data = ConvertFrom-Json $env:FLOPPY_DATA
function StreamDigest([IO.Stream]$stream) {
  $sha=[Security.Cryptography.SHA256]::Create()
  try { return [BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-','') }
  finally { $sha.Dispose() }
}
function FileDigest([string]$file) {
  $inputFile=[IO.File]::OpenRead($file)
  try { return StreamDigest $inputFile } finally { $inputFile.Dispose() }
}
switch ($data.action) {
 'selectedInExplorer' {
   $shell=New-Object -ComObject Shell.Application
   $matchesForWindow=@($shell.Windows() | Where-Object {
     $_.HWND -eq [long]$data.handle -and $_.FullName -ieq (Join-Path $env:SystemRoot 'explorer.exe')
   })
   $paths=@()
   if($matchesForWindow.Count -eq 1) {
     $items=$matchesForWindow[0].Document.SelectedItems()
     if($items.Count -gt 20){throw 'Select up to 20 local items.'}
     foreach($entry in $items){
       if(-not $entry.IsFileSystem){throw 'Choose local files in Explorer.'}
       $paths+=[string]$entry.Path
     }
   }
   ConvertTo-Json -Compress -InputObject $paths
 }
 'explorerCommand' {
   Set-FloppyExplorerCommand $data.exe ([bool]$data.enable)
 }
 'volume' {
   $volume = [System.IO.DriveInfo]::new($data.path)
   ConvertTo-Json -Compress -InputObject @{bsize=1;format=$volume.DriveFormat;blocks=$volume.TotalSize;bavail=$volume.AvailableFreeSpace;type=$volume.DriveType.ToString()}
 }
 'volumes' {
   $rows=@(foreach($v in [IO.DriveInfo]::GetDrives()){
     if ($v.DriveType -notin @('Fixed','Removable')) {continue}
     try {
       if ($v.IsReady) {
         [pscustomobject]@{path=$v.Name;label=$v.VolumeLabel;type=$v.DriveType.ToString();free=$v.AvailableFreeSpace;total=$v.TotalSize;format=$v.DriveFormat;recycle=($v.DriveType -eq 'Fixed' -and $v.DriveFormat -eq 'NTFS')}
       }
     }catch{continue}
   })
   ConvertTo-Json -Compress -InputObject $rows
 }
 'safeSource' {
   $item=Get-Item -LiteralPath $data.path -Force
   if($item.Attributes -band (4+512+1024+4096+16384)){ throw 'Protected file. Keep it here.' }
   $streams=@(Get-Item -LiteralPath $data.path -Stream * | Where-Object { $_.Stream -ne ':$DATA' })
   if($streams.Count -and -not ($data.copyOnly -and $streams.Count -eq 1 -and $streams[0].Stream -eq 'Zone.Identifier')) {throw 'Alternate data streams cannot be preserved. Keep the original.'}
   try {
     $f=[IO.File]::Open($data.path,'Open','Read','None')
     $f.Dispose()
   } catch {
     $cause=$_.Exception.GetBaseException()
     if (($cause.HResult -band 65535) -in @(32,33)) { throw 'File in use. Close the other application and try again.' }
     throw
   }
 }
 'processes' {
   ConvertTo-Json -InputObject @(Get-Process | Select-Object -ExpandProperty ProcessName -Unique) -Compress
 }
 'copySelection' {
   Add-Type -AssemblyName System.Windows.Forms
   $paths=New-Object System.Collections.Specialized.StringCollection
   $paths.AddRange([string[]]$data.paths)
   [System.Windows.Forms.Clipboard]::SetFileDropList($paths)
 }
 'readSelection' {
   Add-Type -AssemblyName System.Windows.Forms
   $files=[System.Windows.Forms.Clipboard]::GetFileDropList()
   if(!$files -or $files.Count -gt 20) { throw 'Copy up to 20 local files first.' }
   ConvertTo-Json -InputObject @($files) -Compress
 }
 'fileOwner' {
   (Get-Acl -LiteralPath $data.path).Owner
 }
 'powerPolicy' {
   [void][Windows.System.Power.PowerManager,Windows.System.Power,ContentType=WindowsRuntime]
   [Windows.System.Power.PowerManager]::EnergySaverStatus.ToString()
 }
 'optimize' {
   Start-Process -FilePath "$env:SystemRoot\System32\dfrgui.exe"
 }
 'startupImpact' {
   $events=Get-WinEvent -FilterHashtable @{LogName='Microsoft-Windows-Diagnostics-Performance/Operational';Id=101;StartTime=(Get-Date).AddDays(-30)} -MaxEvents 50 -ErrorAction SilentlyContinue
   $rows=@(foreach($event in $events){
     [xml]$xml=$event.ToXml()
     $fields=@{}
     foreach($field in $xml.Event.EventData.Data){$fields[$field.Name]=$field.InnerText}
     if($fields.Name -and $fields.TotalTime -match '^\d+$'){
       $delay=$null
       if($fields.DegradationTime -match '^\d+$'){$delay=[long]$fields.DegradationTime}
       @{name=[IO.Path]::GetFileName($fields.Name);duration=[long]$fields.TotalTime;delay=$delay;time=([DateTimeOffset]$event.TimeCreated).ToUnixTimeMilliseconds()}
     }
   })
   ConvertTo-Json -InputObject $rows -Compress
 }
 'startupDirectory' {
   [Environment]::GetFolderPath([Environment+SpecialFolder]::Startup)
 }
 'ownedShortcut' {
   $sid=[Security.Principal.WindowsIdentity]::GetCurrent().User
   ((Get-Acl -LiteralPath $data.path).GetOwner([Security.Principal.SecurityIdentifier]) -eq $sid).ToString()
 }
 'moveShortcut' {
   $sid=[Security.Principal.WindowsIdentity]::GetCurrent().User
   if ((Get-Acl -LiteralPath $data.source).GetOwner([Security.Principal.SecurityIdentifier]) -ne $sid -or (FileDigest $data.source) -ne $data.hash) {throw 'Shortcut changed.'}
   [IO.File]::Move($data.source,$data.target)
 }
 'health' {
   $status=$null
   if(!$data.compact){try {$status=Get-MpComputerStatus | Select-Object AntivirusEnabled,RealTimeProtectionEnabled,AntivirusSignatureLastUpdated} catch{}}
   $cpu=$null;$battery=$null;$gpu=$null;$net=$null;$disk=$null
   try {$cpu=(Get-CimInstance Win32_Processor | Measure-Object -Property LoadPercentage -Average).Average} catch{}
   try {$battery=(Get-CimInstance Win32_Battery | Select-Object -First 1).EstimatedChargeRemaining} catch{}
   try {$gpu=(Get-CimInstance Win32_VideoController | Select-Object -First 1).Name} catch{}
   try {$net=(Get-CimInstance Win32_PerfFormattedData_Tcpip_NetworkInterface | Measure-Object -Property BytesTotalPersec -Sum).Sum} catch{}
   try {$disk=(Get-CimInstance Win32_PerfFormattedData_PerfDisk_PhysicalDisk | Where-Object Name -eq '_Total').DiskBytesPersec} catch{}
   $temp=$null;$gpuLoad=$null;$power=$null;$cycles=$null;$health=$null
   try {
     $engines=@(Get-CimInstance Win32_PerfFormattedData_GPUPerformanceCounters_GPUEngine -ErrorAction Stop | Where-Object Name -like '*engtype_3D')
     if($engines.Count){$gpuLoad=[Math]::Min(100.0,[double]($engines | Measure-Object UtilizationPercentage -Sum).Sum)}
   } catch{}
   try {
     $supply=Get-CimInstance -Namespace root/wmi -ClassName BatteryStatus -ErrorAction Stop | Select-Object -First 1
     if($supply){$power=if($supply.Charging){'Charging'}elseif($supply.PowerOnline){'AC power'}else{'Battery'}}
     $design=(Get-CimInstance -Namespace root/wmi -ClassName BatteryStaticData -ErrorAction Stop | Select-Object -First 1).DesignedCapacity
     $full=(Get-CimInstance -Namespace root/wmi -ClassName BatteryFullChargedCapacity -ErrorAction Stop | Select-Object -First 1).FullChargedCapacity
     if($design -gt 0 -and $full -gt 0){$health=[Math]::Round(100*$full/$design)}
     $cycles=(Get-CimInstance -Namespace root/wmi -ClassName BatteryCycleCount -ErrorAction Stop | Select-Object -First 1).CycleCount
   }catch{}
   $top=@();$startup=@()
   if(!$data.compact){
   try {
     $reading=(Get-CimInstance -Namespace root/wmi -ClassName MSAcpi_ThermalZoneTemperature -ErrorAction Stop | Select-Object -First 1).CurrentTemperature
     if($reading -gt 2200 -and $reading -lt 4300){$temp=[Math]::Round($reading/10-273.15,1)}
   }catch{}
   $top=@(Get-Process | Sort-Object WorkingSet64 -Descending | Select-Object -First 12 -Property ProcessName,Id,WorkingSet64)
   if($data.pin -and $data.pin -notin $top.ProcessName){
     $top+=@(Get-Process | Where-Object ProcessName -eq $data.pin | Sort-Object WorkingSet64 -Descending | Select-Object -First 1 -Property ProcessName,Id,WorkingSet64)
   }
   $startup=@(Get-CimInstance Win32_StartupCommand -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Name)
   }
   ConvertTo-Json -InputObject @{gpuLoad=$gpuLoad;power=$power;cycles=$cycles;batteryHealth=$health;security=$status;temperature=$temp;cpu=$cpu;gpu=$gpu;battery=$battery;network=$net;disk=$disk;top=$top;startup=$startup} -Compress -Depth 4
 }
 'zipFiles' {
   Add-Type -AssemblyName System.IO.Compression.FileSystem
   $archive=[IO.Compression.ZipFile]::Open($data.output,'Create')
   try {
     foreach($source in $data.paths){
       [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive,$source,[IO.Path]::GetFileName($source)) | Out-Null
     }
   }finally{$archive.Dispose()}
   $archive=[IO.Compression.ZipFile]::OpenRead($data.output)
   try{
     if ($archive.Entries.Count -ne $data.paths.Count){throw 'Incomplete ZIP.'}
     for($i=0;$i -lt $data.paths.Count;$i++){
       $stream=$archive.Entries[$i].Open()
       try{if((StreamDigest $stream) -ne (FileDigest $data.paths[$i])){throw 'Readback failed.'}}finally{$stream.Dispose()}
     }
   }finally{$archive.Dispose()}
 }
 'updates' {
   $winget=Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\winget.exe'
   $manager=Get-AppxPackage -Name Microsoft.DesktopAppInstaller | Where-Object { $_.PublisherId -eq '8wekyb3d8bbwe' }
   if(!$manager -or !(Test-Path -LiteralPath $winget)){throw 'Windows Package Manager unavailable. Use Store or vendor updates.'}
   $report=& $winget list --upgrade-available --source winget --disable-interactivity
   if($LASTEXITCODE -ne 0){ throw 'WinGet could not confirm updates. Check source access and agreements in Windows Package Manager.' }
   $report
 }
 'repair' {
   switch ($data.name) {
     'Refresh icons' {
       Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class FloppyShell {
    [DllImport("shell32.dll")] public static extern void SHChangeNotify(int change,uint flags,IntPtr first,IntPtr second);
}
'@
       [FloppyShell]::SHChangeNotify(0x08000000,0,[IntPtr]::Zero,[IntPtr]::Zero)
     }
     'DNS' { & "$env:SystemRoot\System32\ipconfig.exe" /flushdns | Out-Null; if($LASTEXITCODE){throw 'DNS refresh failed.'} }
     'Verify system files' {
       $job=Start-Process -FilePath "$env:SystemRoot\System32\sfc.exe" -ArgumentList '/verifyonly' -Verb RunAs -Wait -PassThru
       if($job.ExitCode -ne 0){throw 'Verification failed, found issues or was declined. Check Windows logs.'}
     }
     'Scan component store' {
       $job=Start-Process -FilePath "$env:SystemRoot\System32\Dism.exe" -ArgumentList '/Online','/Cleanup-Image','/ScanHealth' -Verb RunAs -Wait -PassThru
       if($job.ExitCode -ne 0){throw 'Scan failed or declined.'}
     }
     'Check image' {
        $job=Start-Process -FilePath "$env:SystemRoot\System32\Dism.exe" -ArgumentList '/Online','/Cleanup-Image','/CheckHealth' -Verb RunAs -Wait -PassThru
        if($job.ExitCode -ne 0){throw 'Health check failed or declined.'}
     }
     default {throw 'Unsupported action.'}
   }
   'Completed'
 }
 'taskManager' {
   Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\Taskmgr.exe')
 }
 'appResources' {
   $helpers=@()
   $startup=@()
   if($data.path -match '^[a-zA-Z]:\\[^\\]'){
     $prefix=([string]$data.path).TrimEnd('\')+'\'
     $helpers=@(foreach($proc in Get-Process -ErrorAction SilentlyContinue){
       try {
         if($proc.Path -and $proc.Path.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase)){
           [pscustomobject]@{name=$proc.ProcessName;id=$proc.Id;memory=$proc.WorkingSet64}
         }
       }catch{}
     })
     $startup=@(foreach($entry in Get-CimInstance Win32_StartupCommand -ErrorAction SilentlyContinue){
       if(([string]$entry.Command).TrimStart().TrimStart('"').StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase)){
         [string]$entry.Name
       }
     })
   }
   ConvertTo-Json -InputObject @{helpers=$helpers;startup=$startup} -Compress -Depth 4
 }
 'apps' {
   $running = @(Get-Process -ErrorAction SilentlyContinue | ForEach-Object { $_.Path } | Where-Object { $_ })
   $roots = @('HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*','HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*','HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*')
   $items = @(Get-ItemProperty -Path $roots -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -and !$_.SystemComponent } | Sort-Object DisplayName -Unique | ForEach-Object {
     $loc = ([string]$_.InstallLocation).Trim('"')
     $open = $false
     if ($loc) {
       foreach ($exe in $running) { if ($exe.StartsWith($loc.TrimEnd('\') + '\',[StringComparison]::OrdinalIgnoreCase)) { $open=$true;break } }
     }
     [pscustomobject]@{name=$_.DisplayName; version=$_.DisplayVersion; path=$loc; publisher=$_.Publisher; size=([long]$_.EstimatedSize*1024); running=$open}
   })
   ConvertTo-Json -InputObject $items -Compress
 }
 {$_ -in @('putBack','binCheck','binCopy')} {
   $bin=(New-Object -ComObject Shell.Application).Namespace(10)
   $hits=@($bin.Items() | Where-Object {
      $_.ExtendedProperty('System.Recycle.DeletedFrom') -eq (Split-Path -Parent $data.path) -and
      ($_.Name -eq (Split-Path -Leaf $data.path) -or $_.ExtendedProperty('System.FileName') -eq (Split-Path -Leaf $data.path) -or $_.Name -eq [IO.Path]::GetFileNameWithoutExtension($data.path)) -and
      (Test-Path -LiteralPath $_.Path -PathType Leaf) -and
      (FileDigest $_.Path) -eq $data.hash
   })
   if ($hits.Count -ne 1) { throw 'No unique matching item. Check Recycle Bin.' }
   if ($data.action -eq 'binCheck') { 'verified'; break }
   if ($data.action -eq 'binCopy') { [IO.File]::Copy($hits[0].Path,$data.dest,$false); break }
   if(Test-Path -LiteralPath $data.path){throw 'Path occupied.'}
   $hits[0].InvokeVerb('undelete')
 }
 'metered' {
   $net=[Windows.Networking.Connectivity.NetworkInformation, Windows.Networking.Connectivity, ContentType=WindowsRuntime]::GetInternetConnectionProfile()
   if ($net -and $net.GetConnectionCost().NetworkCostType.ToString() -eq 'Unrestricted') { 'no' } else { 'yes' }
 }
 'zip' {
   Add-Type -AssemblyName System.IO.Compression.FileSystem
   [IO.Compression.ZipFile]::CreateFromDirectory($data.path,$data.output)
 }
 'extract' {
   Add-Type -AssemblyName System.IO.Compression.FileSystem
   # Normalize 8.3 aliases on both sides of the containment check.
   $base=[IO.Path]::GetFullPath($data.dest)
   $zip=[IO.Compression.ZipFile]::OpenRead($data.path)
   try {
     foreach ($entry in $zip.Entries) {
       $name=$entry.FullName
       if ($name -match '[<>:"|?*]' -or [IO.Path]::IsPathRooted($name)) {throw 'Invalid archive path.'}
       $target=[IO.Path]::GetFullPath([IO.Path]::Combine($base,$name))
       if (!$target.StartsWith($base+'\',[StringComparison]::OrdinalIgnoreCase)) {throw 'Invalid archive path.'}
       if (!$entry.Name) {
         [IO.Directory]::CreateDirectory($target) | Out-Null
         continue
       }
       [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($target)) | Out-Null
       [IO.Compression.ZipFileExtensions]::ExtractToFile($entry,$target,$false)
       $stream=$entry.Open()
       try {
         if ((StreamDigest $stream) -ne (FileDigest $target)) {throw 'Extracted file did not verify.'}
       } finally {$stream.Dispose()}
     }
   } finally {$zip.Dispose()}
 }
 'archive' {
   $source=(Get-Item -LiteralPath $data.path)
   if (!$source.PSIsContainer -or $source.Parent -eq $null -or $source.Attributes.HasFlag([IO.FileAttributes]::ReparsePoint)) {throw 'Select a regular application directory.'}
   if ($data.output.StartsWith($source.FullName+'\',[StringComparison]::OrdinalIgnoreCase)) {throw 'Choose a separate folder.'}
   Add-Type -AssemblyName System.IO.Compression.FileSystem
   $list=@(Get-ChildItem -LiteralPath $source.FullName -Force -Recurse)
   foreach ($entry in $list) {if ($entry.Attributes.HasFlag([IO.FileAttributes]::ReparsePoint)) {throw 'Cannot archive linked directories.'}}
   [IO.Compression.ZipFile]::CreateFromDirectory($source.FullName,$data.output)
   $zip=[IO.Compression.ZipFile]::OpenRead($data.output)
   try {
     $count=0
     foreach ($entry in $zip.Entries) {
       if (!$entry.Name) {continue}
       $stream=$entry.Open()
       try {
         $expected=FileDigest (Join-Path $source.FullName $entry.FullName)
         if ((StreamDigest $stream) -ne $expected) {throw 'Archive verification failed.'}
         $count++
       } finally {$stream.Dispose()}
     }
     if ($count -ne @($list | Where-Object {!$_.PSIsContainer}).Count) {throw 'Incomplete archive.'}
   } finally {$zip.Dispose()}
 }
}
