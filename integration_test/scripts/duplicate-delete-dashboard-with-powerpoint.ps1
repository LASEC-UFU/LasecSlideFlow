param(
  [Parameter(Mandatory = $true)][string]$InputPath,
  [Parameter(Mandatory = $true)][string]$DuplicatedPath,
  [Parameter(Mandatory = $true)][string]$OutputPath
)

$ErrorActionPreference = 'Stop'
$inputFullPath = [System.IO.Path]::GetFullPath($InputPath)
$duplicatedFullPath = [System.IO.Path]::GetFullPath($DuplicatedPath)
$outputFullPath = [System.IO.Path]::GetFullPath($OutputPath)
foreach ($path in @($duplicatedFullPath, $outputFullPath)) {
  if ([string]::Equals($inputFullPath, $path, [StringComparison]::OrdinalIgnoreCase)) {
    throw 'PowerPoint output paths must differ from the input.'
  }
}
if ([string]::Equals($duplicatedFullPath, $outputFullPath, [StringComparison]::OrdinalIgnoreCase)) {
  throw 'Intermediate and final PowerPoint output paths must differ.'
}
if (-not (Test-Path -LiteralPath $inputFullPath -PathType Leaf)) {
  throw "Input PPTX not found: $inputFullPath"
}
New-Item -ItemType Directory -Force -Path ([System.IO.Path]::GetDirectoryName($outputFullPath)) | Out-Null

$application = $null
$presentation = $null
try {
  $application = New-Object -ComObject PowerPoint.Application
  $application.DisplayAlerts = 1
  $presentation = $application.Presentations.Open($inputFullPath, 0, 0, 0)
  if ($presentation.Slides.Count -lt 1) { throw 'Input presentation has no slides.' }
  $duplicate = $presentation.Slides.Item(1).Duplicate()
  $duplicate.Item(1).MoveTo(1)
  $editedText = $presentation.Slides.Item(1).Shapes.AddTextbox(1, 20, 20, 420, 36)
  $editedText.TextFrame.TextRange.Text = 'PowerPoint edit survived Save As'
  $presentation.SaveAs($duplicatedFullPath, 24)
  $presentation.Close()
  $presentation = $null

  $presentation = $application.Presentations.Open($duplicatedFullPath, 0, 0, 0)
  if ($presentation.Slides.Count -lt 2) { throw 'PowerPoint did not preserve the duplicated slide.' }
  $presentation.Slides.Item(2).Delete()
  $presentation.SaveAs($outputFullPath, 24)
  $presentation.Close()
  $presentation = $null
  if (-not (Test-Path -LiteralPath $outputFullPath -PathType Leaf)) {
    throw 'PowerPoint did not produce the duplicate/delete output.'
  }
  Write-Output "PowerPoint $($application.Version) build $($application.Build) duplicated, moved, saved, deleted the source slide, and saved again: $outputFullPath"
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
