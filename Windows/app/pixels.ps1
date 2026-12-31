# Local still-image codecs. The caller supplies reviewed bytes on stdin, never a URI.
$ErrorActionPreference='Stop'
$bytes=[Convert]::FromBase64String([Console]::In.ReadToEnd())
if($env:FLOPPY_PIXEL_TASK -eq 'decode'){
  Add-Type -AssemblyName PresentationCore
  $stream=[IO.MemoryStream]::new($bytes,$false)
  $decoder=[System.Windows.Media.Imaging.BitmapDecoder]::Create($stream,'IgnoreColorProfile','OnDemand')
  if($decoder.Frames.Count -ne 1){throw 'Select one still frame.'}
  $frame=$decoder.Frames[0]
  if([long]$frame.PixelWidth*$frame.PixelHeight -gt 16000000){throw 'Image too large.'}
  $png=[System.Windows.Media.Imaging.PngBitmapEncoder]::new()
  $source=[System.Windows.Media.Imaging.FormatConvertedBitmap]::new($frame,[System.Windows.Media.PixelFormats]::Bgra32,$null,0)
  $png.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($source))
  $out=[IO.MemoryStream]::new()
  $png.Save($out)
  [Console]::Write([Convert]::ToBase64String($out.ToArray()))
  exit
}
Add-Type -AssemblyName System.Runtime.WindowsRuntime
function Wait-Result($operation,[Type]$type){
  $method=[System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
    $_.Name -eq 'AsTask' -and $_.IsGenericMethod -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1'
  } | Select-Object -First 1
  $task=$method.MakeGenericMethod($type).Invoke($null,@($operation))
  $task.GetAwaiter().GetResult()
}
if($env:FLOPPY_PIXEL_TASK -eq 'heic'){
  [void][Windows.Graphics.Imaging.BitmapEncoder,Windows.Graphics.Imaging,ContentType=WindowsRuntime]
  [void][Windows.Graphics.Imaging.BitmapPixelFormat,Windows.Graphics.Imaging,ContentType=WindowsRuntime]
  [void][Windows.Graphics.Imaging.BitmapAlphaMode,Windows.Graphics.Imaging,ContentType=WindowsRuntime]
  [void][Windows.Storage.Streams.InMemoryRandomAccessStream,Windows.Storage.Streams,ContentType=WindowsRuntime]
  $w=[uint32]$env:FLOPPY_WIDTH
  $h=[uint32]$env:FLOPPY_HEIGHT
  if($w -eq 0 -or $h -eq 0 -or [long]$w*$h -gt 16000000 -or $bytes.Length -ne [long]$w*$h*4){throw 'Invalid HEIC raster.'}
  $memory=[Windows.Storage.Streams.InMemoryRandomAccessStream]::new()
  $encoder=Wait-Result ([Windows.Graphics.Imaging.BitmapEncoder]::CreateAsync([Windows.Graphics.Imaging.BitmapEncoder]::HeifEncoderId,$memory)) ([Windows.Graphics.Imaging.BitmapEncoder])
  $encoder.SetPixelData([Windows.Graphics.Imaging.BitmapPixelFormat]::Bgra8,[Windows.Graphics.Imaging.BitmapAlphaMode]::Ignore,$w,$h,96,96,$bytes)
  $flush=[System.WindowsRuntimeSystemExtensions]::AsTask($encoder.FlushAsync())
  [void]$flush.GetAwaiter().GetResult()
  if($memory.Size -eq 0 -or $memory.Size -gt 67108864){throw 'HEIC encoding failed.'}
  $output=[IO.MemoryStream]::new()
  $inputStream=[System.IO.WindowsRuntimeStreamExtensions]::AsStreamForRead($memory.GetInputStreamAt(0))
  $inputStream.CopyTo($output)
  [Console]::Write([Convert]::ToBase64String($output.ToArray()))
  exit
}
[void][Windows.Media.FaceAnalysis.FaceDetector,Windows.Media.FaceAnalysis,ContentType=WindowsRuntime]
[void][Windows.Media.FaceAnalysis.DetectedFace,Windows.Media.FaceAnalysis,ContentType=WindowsRuntime]
[void][Windows.Graphics.Imaging.SoftwareBitmap,Windows.Graphics.Imaging,ContentType=WindowsRuntime]
[void][Windows.Graphics.Imaging.BitmapPixelFormat,Windows.Graphics.Imaging,ContentType=WindowsRuntime]
$format=[Windows.Graphics.Imaging.BitmapPixelFormat]::Gray8
if(![Windows.Media.FaceAnalysis.FaceDetector]::IsBitmapPixelFormatSupported($format)){throw 'Unavailable'}
$detector=Wait-Result ([Windows.Media.FaceAnalysis.FaceDetector]::CreateAsync()) ([Windows.Media.FaceAnalysis.FaceDetector])
$buffer=[System.Runtime.InteropServices.WindowsRuntime.WindowsRuntimeBufferExtensions]::AsBuffer($bytes)
$image=[Windows.Graphics.Imaging.SoftwareBitmap]::CreateCopyFromBuffer($buffer,$format,[int]$env:FLOPPY_WIDTH,[int]$env:FLOPPY_HEIGHT)
$faces=Wait-Result ($detector.DetectFacesAsync($image)) ([System.Collections.Generic.IList[Windows.Media.FaceAnalysis.DetectedFace]])
$rows=@(foreach($face in $faces){$face.FaceBox | Select-Object X,Y,Width,Height})
ConvertTo-Json -InputObject $rows -Compress
