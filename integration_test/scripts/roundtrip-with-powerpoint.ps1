param(
  [Parameter(Mandatory = $true)][string]$InputPath,
  [Parameter(Mandatory = $true)][string]$OutputPath,
  [string]$PreviewImagePath
)

$ErrorActionPreference = 'Stop'
$inputFullPath = [System.IO.Path]::GetFullPath($InputPath)
$outputFullPath = [System.IO.Path]::GetFullPath($OutputPath)
if (-not (Test-Path -LiteralPath $inputFullPath -PathType Leaf)) {
  throw "Input PPTX not found: $inputFullPath"
}
if ([string]::Equals($inputFullPath, $outputFullPath, [StringComparison]::OrdinalIgnoreCase)) {
  throw 'Input and output PPTX paths must be different.'
}
$outputDirectory = [System.IO.Path]::GetDirectoryName($outputFullPath)
New-Item -ItemType Directory -Force -Path $outputDirectory | Out-Null

$application = $null
$presentation = $null
try {
  $application = New-Object -ComObject PowerPoint.Application
  $application.DisplayAlerts = 1
  $presentation = $application.Presentations.Open($inputFullPath, 0, 0, 0)
  $presentation.SaveAs($outputFullPath, 24)
  if (-not [string]::IsNullOrWhiteSpace($PreviewImagePath)) {
    $previewFullPath = [System.IO.Path]::GetFullPath($PreviewImagePath)
    New-Item -ItemType Directory -Force -Path ([System.IO.Path]::GetDirectoryName($previewFullPath)) | Out-Null
    $presentation.Slides.Item(1).Export($previewFullPath, 'PNG', 1920, 1080)
  }
  $presentation.Close()
  $presentation = $null
  if (-not (Test-Path -LiteralPath $outputFullPath -PathType Leaf)) {
    throw 'PowerPoint did not produce the round-trip PPTX.'
  }
  Write-Output "PowerPoint $($application.Version) build $($application.Build) saved: $outputFullPath"
}
finally {
  if ($null -ne $presentation) {
    try { $presentation.Close() } catch { }
    [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($presentation)
  }
  if ($null -ne $application) {
    try { $application.Quit() } catch { }
    [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($application)
  }
  [GC]::Collect()
  [GC]::WaitForPendingFinalizers()
}
