param(
    [Parameter(Mandatory=$true)][string]$AddinDll,
    [Parameter(Mandatory=$true)][string]$DashboardPackage,
    [string]$SlideFlowExecutable,
    [switch]$KeepOpen
)
$ErrorActionPreference = 'Stop'
if (Get-Process -Name POWERPNT -ErrorAction SilentlyContinue) {
    throw 'Feche a instância de teste do PowerPoint antes deste probe. Nenhuma apresentação existente será fechada.'
}
$taskBytes = [System.IO.File]::ReadAllBytes((Resolve-Path -LiteralPath $DashboardPackage).Path)
$taskSha = [System.Security.Cryptography.SHA256]::Create()
$taskHash = [BitConverter]::ToString($taskSha.ComputeHash($taskBytes)).Replace('-', '').ToLowerInvariant()
$taskSha.Dispose()
Add-Type -AssemblyName System.IO.Compression.FileSystem
$taskZip = [System.IO.Compression.ZipFile]::OpenRead((Resolve-Path -LiteralPath $DashboardPackage).Path)
try {
    $taskManifestEntry = $taskZip.GetEntry('manifest.json')
    if ($null -eq $taskManifestEntry) { throw 'O pacote não contém manifest.json.' }
    $taskReader = New-Object IO.StreamReader($taskManifestEntry.Open())
    try { $taskPackageManifest = $taskReader.ReadToEnd() | ConvertFrom-Json } finally { $taskReader.Dispose() }
} finally { $taskZip.Dispose() }
$taskPackageId = [string]$taskPackageManifest.packageId
if ([string]::IsNullOrWhiteSpace($taskPackageId)) { throw 'O pacote não informa packageId.' }
if ($taskPackageManifest.capabilities -contains 'lab-process' -and -not $taskPackageManifest.extensions.'lasecsimul.calculus-lab.v1') {
    throw 'O pacote declara lab-process, mas não contém o contrato do Laboratório.'
}
Add-Type -AssemblyName System.Windows.Forms
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class DashboardHostNativeProbe {
  [DllImport("user32.dll")] public static extern IntPtr GetParent(IntPtr window);
  [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr window);
}
'@
$taskAssembly = [Reflection.Assembly]::LoadFrom((Resolve-Path -LiteralPath $AddinDll).Path)
$taskHostType = $taskAssembly.GetType('LasecSlideFlow.PowerPointAddin.QuizSlideHost',$true)
$taskBinding = [Reflection.BindingFlags]'Instance,NonPublic'
$taskPreviousExecutable = [Environment]::GetEnvironmentVariable('LASEC_SLIDE_FLOW_EXECUTABLE','Process')
$taskConfiguredExecutable = if ($SlideFlowExecutable) { (Resolve-Path -LiteralPath $SlideFlowExecutable).Path } else { $null }
$taskOffice = $null
$taskDeck = $null
$taskHost = $null
function Wait-DashboardHost([scriptblock]$Condition) {
    $taskDeadline = [DateTime]::UtcNow.AddSeconds(60)
    while ([DateTime]::UtcNow -lt $taskDeadline) {
        [Windows.Forms.Application]::DoEvents()
        if (& $Condition) { return }
        Start-Sleep -Milliseconds 40
    }
    throw 'O probe excedeu o tempo aguardando o host do Dashboard.'
}
try {
    if ($taskConfiguredExecutable) { [Environment]::SetEnvironmentVariable('LASEC_SLIDE_FLOW_EXECUTABLE',$taskConfiguredExecutable,'Process') }
    $taskOffice = New-Object -ComObject PowerPoint.Application
    $taskOffice.Visible = -1
    Write-Output 'PowerPoint started.'
    $taskDeck = $taskOffice.Presentations.Add(-1)
    $taskSlide = $taskDeck.Slides.Add(1,12)
    Write-Output 'Scratch presentation created.'
    $taskShape = $taskSlide.Shapes.AddTextbox(1,20,20,900,500)
    $taskActivityId = 'dashboard-test-activity'
    $taskShape.AlternativeText = "LazecDashboardPreview:$taskActivityId:Laboratório de Cálculo"
    $taskStableSlideId = 'slide-test-stable'
    $taskNativeSlideId = [string]$taskSlide.SlideID
    $taskMetadataStore = @{
        schemaVersion = 1
        presentationId = 'dashboard-com-probe'
        settings = @{}
        activities = @(@{
            id = $taskActivityId
            slideId = $taskStableSlideId
            type = 'dashboard'
            schemaVersion = 1
            data = @{ packageId = $taskPackageId; sha256 = $taskHash; displayMode = 'fullscreen'; initialState = @{} }
        })
    }
    $taskMetadata = @{
        format = 'lazec-presentation-metadata'
        formatVersion = 1
        metadataStore = $taskMetadataStore
        slideIds = @{ $taskNativeSlideId = $taskStableSlideId }
    } | ConvertTo-Json -Depth 20 -Compress
    $taskMetadata64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($taskMetadata))
    $taskMetadataXml = '<lz:presentationMetadata xmlns:lz="urn:lazec:presentation-metadata:v1" encoding="base64">' + $taskMetadata64 + '</lz:presentationMetadata>'
    $taskArchive64 = [Convert]::ToBase64String($taskBytes)
    $taskDashboardXml = '<lz:dashboardPackage xmlns:lz="urn:lazec:dashboard-package:v1" packageId="' + $taskPackageId + '" sha256="' + $taskHash + '"><lz:archive encoding="base64">' + $taskArchive64 + '</lz:archive></lz:dashboardPackage>'
    Write-Output 'Metadata generated.'
    [void]$taskDeck.CustomXMLParts.Add($taskMetadataXml)
    Write-Output 'Metadata part added.'
    [void]$taskDeck.CustomXMLParts.Add($taskDashboardXml)
    Write-Output 'Dashboard package part added.'
    $taskOffice.ActiveWindow.View.GotoSlide(1)
    $taskHost = [Activator]::CreateInstance($taskHostType,$taskBinding,$null,@($taskOffice),$null)
    $taskHostType.GetMethod('Show',$taskBinding).Invoke($taskHost,@())
    Wait-DashboardHost { ($taskHostType.GetField('_handle',$taskBinding).GetValue($taskHost)) -ne [IntPtr]::Zero }
    $taskHandle = [IntPtr]$taskHostType.GetField('_handle',$taskBinding).GetValue($taskHost)
    if (-not [DashboardHostNativeProbe]::IsWindow($taskHandle)) { throw 'O handle do viewer deixou de existir.' }
    $taskProcess = $taskHostType.GetField('_process',$taskBinding).GetValue($taskHost)
    if ($null -eq $taskProcess -or $taskProcess.HasExited) { throw 'O processo isolado do SlideFlow não permaneceu ativo.' }
    $taskStatePath = [string]$taskHostType.GetField('_statePath',$taskBinding).GetValue($taskHost)
    $taskState = Get-Content -LiteralPath $taskStatePath -Raw | ConvertFrom-Json
    if ($taskState.activityId -ne $taskActivityId -or $taskState.packageSha256 -ne $taskHash) {
        throw 'O host não resolveu a atividade e o hash do pacote a partir do Custom XML do PPTX.'
    }
    if (-not $taskState.packageBase64 -or $taskState.packagePath) {
        throw 'O viewer recebeu um arquivo externo em vez dos bytes contidos no PPTX.'
    }
    if ([DashboardHostNativeProbe]::GetParent($taskHandle) -eq [IntPtr]::Zero) {
        throw 'O viewer não foi associado à janela do PowerPoint.'
    }
    Write-Output 'PASS: host COM encontra a atividade no Custom XML e inicia o viewer isolado.'
    Write-Output 'PASS: o estado IPC contém os bytes do pacote e nenhum caminho .lazecdashboard.'
} finally {
    if (-not $KeepOpen) {
        if ($null -ne $taskHost) { $taskHost.Dispose() }
        if ($null -ne $taskDeck) { $taskDeck.Saved = -1; $taskDeck.Close() }
        if ($null -ne $taskOffice) { $taskOffice.Quit(); [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($taskOffice) }
    }
    [Environment]::SetEnvironmentVariable('LASEC_SLIDE_FLOW_EXECUTABLE',$taskPreviousExecutable,'Process')
}
