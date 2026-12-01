param(
    [Parameter(Mandatory=$true)][string]$AddinDll,
    [Parameter(Mandatory=$true)][string]$OutputPptx
)
$ErrorActionPreference = 'Stop'
if (Get-Process -Name POWERPNT -ErrorAction SilentlyContinue) {
    throw 'Feche a instância de teste do PowerPoint antes deste probe. Nenhuma apresentação existente será fechada.'
}
Add-Type -AssemblyName System.Windows.Forms
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class SlideHostNativeProbe {
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left,Top,Right,Bottom; }
  [DllImport("user32.dll")] public static extern IntPtr GetParent(IntPtr window);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr window,out RECT rect);
  [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr window,out RECT rect);
}
'@
$taskAssembly = [Reflection.Assembly]::LoadFrom((Resolve-Path -LiteralPath $AddinDll).Path)
$taskHostType = $taskAssembly.GetType('LasecSlideFlow.PowerPointAddin.QuizSlideHost',$true)
$taskBinding = [Reflection.BindingFlags]'Instance,NonPublic'
$taskOffice = $null
$taskDeck = $null
$taskHost = $null
function Wait-Host([scriptblock]$Condition) {
    $taskDeadline = [DateTime]::UtcNow.AddSeconds(45)
    while ([DateTime]::UtcNow -lt $taskDeadline) {
        [Windows.Forms.Application]::DoEvents()
        if (& $Condition) { return }
        Start-Sleep -Milliseconds 30
    }
    throw 'O probe excedeu o tempo aguardando a janela do Quiz.'
}
function Get-QuizHandle {
    $taskHostType.GetField('_handle',$taskBinding).GetValue($taskHost)
}
try {
    $taskOffice = New-Object -ComObject PowerPoint.Application
    $taskDeck = $taskOffice.Presentations.Add(-1)
    $taskSlide = $taskDeck.Slides.Add(1,12)
    $taskShape = $taskSlide.Shapes.AddTextbox(1,30,30,800,450)
    $taskPayload = @{schemaVersion=1;question='Questão temporária de validação';type='multichoice';choices=@('Correta','Incorreta');correctIndex=0;mode='local';durationSeconds=30;studentPassword='123456'} | ConvertTo-Json -Compress
    $taskEncoded = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($taskPayload)).TrimEnd('=').Replace('+','-').Replace('/','_')
    $taskShape.AlternativeText = "{QUIZ}`nquiz_data=$taskEncoded"
    $taskDeck.Saved = -1
    $taskHost = [Activator]::CreateInstance($taskHostType,$taskBinding,$null,@($taskOffice),$null)
    Wait-Host { (Get-QuizHandle) -ne [IntPtr]::Zero }
    $taskHandle = Get-QuizHandle
    $taskFrame = [SlideHostNativeProbe]::GetParent($taskHandle)
    $taskChildBounds = New-Object SlideHostNativeProbe+RECT
    $taskFrameBounds = New-Object SlideHostNativeProbe+RECT
    [void][SlideHostNativeProbe]::GetWindowRect($taskHandle,[ref]$taskChildBounds)
    [void][SlideHostNativeProbe]::GetClientRect($taskFrame,[ref]$taskFrameBounds)
    if (($taskChildBounds.Right-$taskChildBounds.Left) -ge $taskFrameBounds.Right -or
        ($taskChildBounds.Bottom-$taskChildBounds.Top) -ge $taskFrameBounds.Bottom) {
        throw 'O Quiz está cobrindo a janela de edição inteira.'
    }
    Write-Output 'PASS: PowerPoint real mantém o Quiz limitado ao slide na edição.'

    $taskShow = $taskDeck.SlideShowSettings.Run()
    Wait-Host { [SlideHostNativeProbe]::GetParent((Get-QuizHandle)) -ne $taskFrame }
    $taskHandle = Get-QuizHandle
    $taskShowParent = [SlideHostNativeProbe]::GetParent($taskHandle)
    [void][SlideHostNativeProbe]::GetWindowRect($taskHandle,[ref]$taskChildBounds)
    [void][SlideHostNativeProbe]::GetClientRect($taskShowParent,[ref]$taskFrameBounds)
    if ([Math]::Abs(($taskChildBounds.Right-$taskChildBounds.Left)-$taskFrameBounds.Right) -gt 2) {
        throw 'O Quiz não preenche o slide no modo de apresentação.'
    }
    Write-Output 'PASS: modo de apresentação preenche a área projetada.'

    $taskShow.View.Exit()
    Wait-Host { (Get-QuizHandle) -ne [IntPtr]::Zero -and [SlideHostNativeProbe]::GetParent((Get-QuizHandle)) -eq $taskFrame }
    Write-Output 'PASS: ao sair da apresentação, o Quiz retorna ao slide no editor.'

    $taskState = $taskHostType.GetField('_statePath',$taskBinding).GetValue($taskHost)
    $taskSlideId = [string]$taskSlide.SlideID
    $taskChangedPayload = $taskPayload | ConvertFrom-Json
    $taskChangedPayload.durationSeconds = 60
    $taskChangedEncoded = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(($taskChangedPayload | ConvertTo-Json -Compress))).TrimEnd('=').Replace('+','-').Replace('/','_')
    $taskChangedMarker = "{QUIZ}`nquiz_data=$taskChangedEncoded"
    @{slide=$taskSlideId;marker=$taskChangedMarker} | ConvertTo-Json -Compress | Set-Content -LiteralPath "$taskState.result-$taskSlideId" -Encoding UTF8
    Wait-Host { $taskShape.AlternativeText -eq $taskChangedMarker }
    $taskDeck.SaveAs([IO.Path]::GetFullPath($OutputPptx),24)
    $taskHost.Dispose(); $taskHost = $null
    $taskDeck.Close(); $taskDeck = $null
    $taskDeck = $taskOffice.Presentations.Open([IO.Path]::GetFullPath($OutputPptx),-1,0,0)
    if ($taskDeck.Slides.Item(1).Shapes.Item(1).AlternativeText -ne $taskChangedMarker) {
        throw 'A configuração do Quiz não persistiu após salvar e reabrir o PPTX.'
    }
    Write-Output 'PASS: alteração feita no painel persiste no PPTX salvo e reaberto pelo PowerPoint.'
} finally {
    if ($null -ne $taskHost) { $taskHost.Dispose() }
    if ($null -ne $taskDeck) { $taskDeck.Saved = -1; $taskDeck.Close() }
    if ($null -ne $taskOffice) { $taskOffice.Quit(); [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($taskOffice) }
}
