param(
  [Parameter(Mandatory = $true)][string]$InputPath,
  [Parameter(Mandatory = $true)][string]$OutputPath,
  [Parameter(Mandatory = $true)][string]$DashboardPackagePath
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
$packageFullPath = [System.IO.Path]::GetFullPath($DashboardPackagePath)
if (-not (Test-Path -LiteralPath $packageFullPath -PathType Leaf)) {
  throw "Dashboard package not found: $packageFullPath"
}
$packageBytes = [System.IO.File]::ReadAllBytes($packageFullPath)
$packageBase64 = [Convert]::ToBase64String($packageBytes)
$sha256 = [Security.Cryptography.SHA256]::Create()
try { $packageHash = ([BitConverter]::ToString($sha256.ComputeHash($packageBytes))).Replace('-', '').ToLowerInvariant() }
finally { $sha256.Dispose() }
$packageId = 'office-roundtrip-probe'

$application = $null
$presentation = $null
$customerData = $null
$customXmlPart = $null
$dashboardXmlPart = $null
$dashboardCustomerData = $null
try {
  $application = New-Object -ComObject PowerPoint.Application
  $application.DisplayAlerts = 1
  $presentation = $application.Presentations.Open($inputFullPath, 0, 0, 0)
  $customerData = $presentation.CustomerData
  $customXmlPart = $customerData.Add()
  $xml = '<lz:metadata xmlns:lz="urn:lazec:presentation-metadata:v1"><lz:formatVersion>1</lz:formatVersion><lz:storeJson>{&quot;schemaVersion&quot;:1}</lz:storeJson></lz:metadata>'
  if (-not $customXmlPart.LoadXML($xml)) {
    throw 'PowerPoint rejected the custom XML probe payload.'
  }
  $dashboardCustomerData = $presentation.CustomerData
  $dashboardXmlPart = $dashboardCustomerData.Add()
  $dashboardXml = '<lz:dashboardPackage xmlns:lz="urn:lazec:dashboard-package:v1" packageId="' + $packageId + '" sha256="' + $packageHash + '"><lz:archive encoding="base64">' + $packageBase64 + '</lz:archive></lz:dashboardPackage>'
  if (-not $dashboardXmlPart.LoadXML($dashboardXml)) {
    throw 'PowerPoint rejected the dashboard custom XML package payload.'
  }
  $presentation.SaveAs($outputFullPath, 24)
  $presentation.Close()
  $presentation = $null
  Write-Output "PowerPoint saved custom XML part $($customXmlPart.Id): $outputFullPath"
}
finally {
  if ($null -ne $dashboardXmlPart) {
    [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($dashboardXmlPart)
  }
  if ($null -ne $dashboardCustomerData) {
    [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($dashboardCustomerData)
  }
  if ($null -ne $customXmlPart) {
    [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($customXmlPart)
  }
  if ($null -ne $customerData) {
    [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($customerData)
  }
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
