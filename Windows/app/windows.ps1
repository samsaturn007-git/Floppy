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
 'volume' {
   $volume = [System.IO.DriveInfo]::new($data.path)
   ConvertTo-Json -Compress -InputObject @{bsize=1;blocks=$volume.TotalSize;bavail=$volume.AvailableFreeSpace}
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
 'putBack' {
   $bin=(New-Object -ComObject Shell.Application).Namespace(10)
   $hits=@($bin.Items() | Where-Object {
      $_.ExtendedProperty('System.Recycle.DeletedFrom') -eq (Split-Path -Parent $data.path) -and
      ($_.Name -eq (Split-Path -Leaf $data.path) -or $_.ExtendedProperty('System.FileName') -eq (Split-Path -Leaf $data.path) -or $_.Name -eq [IO.Path]::GetFileNameWithoutExtension($data.path)) -and
      (Test-Path -LiteralPath $_.Path -PathType Leaf) -and
      (FileDigest $_.Path) -eq $data.hash
   })
   if ($hits.Count -ne 1 -or (Test-Path -LiteralPath $data.path)) { throw 'No unique matching item. Check Recycle Bin.' }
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
