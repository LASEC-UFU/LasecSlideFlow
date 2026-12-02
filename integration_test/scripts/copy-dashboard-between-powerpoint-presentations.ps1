param(
  [Parameter(Mandatory = $true)][string]$SourcePath,
  [Parameter(Mandatory = $true)][string]$TargetPath,
  [Parameter(Mandatory = $true)][string]$OutputPath
)

$ErrorActionPreference = 'Stop'
$sourceFullPath = [System.IO.Path]::GetFullPath($SourcePath)
$targetFullPath = [System.IO.Path]::GetFullPath($TargetPath)
$outputFullPath = [System.IO.Path]::GetFullPath($OutputPath)
if ([string]::Equals($sourceFullPath, $targetFullPath, [StringComparison]::OrdinalIgnoreCase) -or
    [string]::Equals($sourceFullPath, $outputFullPath, [StringComparison]::OrdinalIgnoreCase) -or
    [string]::Equals($targetFullPath, $outputFullPath, [StringComparison]::OrdinalIgnoreCase)) {
  throw 'Source, target, and output PowerPoint paths must differ.'
}
foreach ($path in @($sourceFullPath, $targetFullPath)) {
  if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "PowerPoint input not found: $path" }
}
New-Item -ItemType Directory -Force -Path ([System.IO.Path]::GetDirectoryName($outputFullPath)) | Out-Null

$application = $null
$source = $null
$target = $null
try {
  $application = New-Object -ComObject PowerPoint.Application
  $application.DisplayAlerts = 1
  $source = $application.Presentations.Open($sourceFullPath, 0, 0, 0)
  $target = $application.Presentations.Open($targetFullPath, 0, 0, 0)
  if ($source.Slides.Count -lt 1 -or $target.Slides.Count -lt 1) { throw 'Both PowerPoint presentations need at least one slide.' }
  $source.Slides.Item(1).Copy()
  Start-Sleep -Milliseconds 300
  $pasted = $target.Slides.Paste()
  if ($null -eq $pasted -or $pasted.Count -lt 1) { throw 'PowerPoint did not paste the Dashboard slide.' }
  $target.SaveAs($outputFullPath, 24)
  Write-Output "PowerPoint $($application.Version) build $($application.Build) copied a source slide into another presentation and saved: $outputFullPath"
  Write-Output "Target slides: $($target.Slides.Count); pasted slide index: $($pasted.Item(1).SlideIndex)"
}
finally {
  if ($null -ne $target) {
    try { $target.Close() } catch { }
    [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($target)
  }
  if ($null -ne $source) {
    try { $source.Close() } catch { }
    [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($source)
  }
  if ($null -ne $application) {
    try { $application.Quit() } catch { }
    [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($application)
  }
  [GC]::Collect()
  [GC]::WaitForPendingFinalizers()
}
