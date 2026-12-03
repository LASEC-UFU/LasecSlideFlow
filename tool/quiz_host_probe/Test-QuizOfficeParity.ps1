# Abre no PowerPoint um deck de paridade gerado por test/quiz_office_parity_test.dart,
# confere os marcadores {QUIZ}, move um slide, edita texto comum, salva como,
# fecha, reabre o arquivo salvo e salva como novamente.
# O resultado é verificado depois por: QUIZ_PARITY_OFFICE=<OutputPptx> flutter test test/quiz_office_parity_test.dart
param(
    [Parameter(Mandatory=$true)][string]$InputPptx,
    [Parameter(Mandatory=$true)][string]$OutputPptx,
    [Parameter(Mandatory=$true)][string]$ExpectedMarkersJson
)
$ErrorActionPreference = 'Stop'
if (Get-Process -Name POWERPNT -ErrorAction SilentlyContinue) {
    throw 'O teste exige uma instância exclusiva de PowerPoint; feche o PowerPoint antes.'
}
$ppSaveAsOpenXMLPresentation = 24
$inputPath = (Resolve-Path -LiteralPath $InputPptx).Path
$output = [IO.Path]::GetFullPath($OutputPptx)
$intermediate = [IO.Path]::ChangeExtension($output, '.step1.pptx')

function Get-QuizMarkers($deck) {
    $found = @()
    for ($si = 1; $si -le $deck.Slides.Count; $si++) {
        $slide = $deck.Slides.Item($si)
        for ($ei = 1; $ei -le $slide.Shapes.Count; $ei++) {
            $alt = [string]$slide.Shapes.Item($ei).AlternativeText
            if ($alt.Contains('quiz_data=')) { $found += $alt.Replace("`r`n", "`n").Replace("`r", "`n") }
        }
    }
    return ,$found
}

$app = $null
$deck = $null
try {
    $app = New-Object -ComObject PowerPoint.Application
    Write-Output ("PowerPoint " + $app.Version + " build " + $app.Build)
    $expected = @(Get-Content -LiteralPath $ExpectedMarkersJson -Raw -Encoding UTF8 | ConvertFrom-Json)

    # 1) Abrir o arquivo do Desktop e conferir os marcadores sem alteração.
    $deck = $app.Presentations.Open($inputPath, 0, 0, 0)
    $actual = Get-QuizMarkers $deck
    $a = ($actual | Sort-Object) -join "`n---`n"
    $e = ($expected | ForEach-Object { $_.Replace("`r`n", "`n") } | Sort-Object) -join "`n---`n"
    if ($a -cne $e) { throw "PowerPoint alterou os marcadores ao abrir ($($actual.Count) vs $($expected.Count))." }
    Write-Output "PASS: abertura preservou $($actual.Count) marcadores."

    # 2) Edições comuns do apresentador: mover slide e editar texto.
    $deck.Slides.Item(1).MoveTo($deck.Slides.Count)
    $box = $deck.Slides.Item(1).Shapes.AddTextbox(1, 20, 20, 300, 40)
    $box.TextFrame.TextRange.Text = 'Editado no PowerPoint'
    $deck.SaveAs($intermediate, $ppSaveAsOpenXMLPresentation)
    $deck.Close(); $deck = $null
    Write-Output 'PASS: mover/editar e Salvar como.'

    # 3) Reabrir o arquivo salvo pelo PowerPoint e salvar como de novo.
    $deck = $app.Presentations.Open($intermediate, 0, 0, 0)
    $again = Get-QuizMarkers $deck
    if ((($again | Sort-Object) -join "`n---`n") -cne $e) { throw 'Marcadores divergiram após reabrir.' }
    $deck.SaveAs($output, $ppSaveAsOpenXMLPresentation)
    $deck.Close(); $deck = $null
    Write-Output "PASS: reabertura e segundo Salvar como em $output"
} finally {
    if ($null -ne $deck) { $deck.Saved = -1; $deck.Close() }
    if ($null -ne $app) { $app.Quit(); [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($app) }
    [GC]::Collect(); [GC]::WaitForPendingFinalizers()
}
