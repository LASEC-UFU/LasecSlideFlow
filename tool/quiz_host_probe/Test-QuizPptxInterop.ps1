param(
    [Parameter(Mandatory=$true)][string]$InputPptx,
    [Parameter(Mandatory=$true)][string]$OutputPptx,
    [Parameter(Mandatory=$true)][string]$ExpectedMarkersJson
)
$ErrorActionPreference = 'Stop'
if (Get-Process -Name POWERPNT -ErrorAction SilentlyContinue) {
    throw 'O teste exige uma instância exclusiva de PowerPoint; nenhuma apresentação aberta será usada.'
}
$taskApp = $null
$taskDeck = $null
try {
    $taskApp = New-Object -ComObject PowerPoint.Application
    $taskDeck = $taskApp.Presentations.Open((Resolve-Path -LiteralPath $InputPptx).Path,-1,0,0)
    $taskExpected = Get-Content -LiteralPath $ExpectedMarkersJson -Raw -Encoding UTF8 | ConvertFrom-Json
    $taskIndex = 0
    for ($taskSi=1; $taskSi -le $taskDeck.Slides.Count; $taskSi++) {
        $taskSlide = $taskDeck.Slides.Item($taskSi)
        for ($taskEi=1; $taskEi -le $taskSlide.Shapes.Count; $taskEi++) {
            $taskActual = [string]$taskSlide.Shapes.Item($taskEi).AlternativeText
            if ($taskActual.Contains('quiz_data=')) {
                if ($taskIndex -ge $taskExpected.Count -or
                    $taskActual.Replace("`r`n","`n") -cne $taskExpected[$taskIndex].Replace("`r`n","`n")) {
                    throw "A configuração do Quiz $taskIndex divergiu ao abrir no PowerPoint."
                }
                $taskIndex++
            }
        }
    }
    if ($taskIndex -ne $taskExpected.Count) { throw 'A quantidade de Quizzes divergiu.' }
    Write-Output "PASS: PowerPoint preservou exatamente $taskIndex configurações exportadas pelo Desktop."
    $taskDeck.SaveAs([IO.Path]::GetFullPath($OutputPptx),24)
    Write-Output 'PASS: PowerPoint salvou o arquivo para a verificação de reabertura pelo Desktop.'
} finally {
    if ($null -ne $taskDeck) { $taskDeck.Saved = -1; $taskDeck.Close() }
    if ($null -ne $taskApp) { $taskApp.Quit(); [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($taskApp) }
}
