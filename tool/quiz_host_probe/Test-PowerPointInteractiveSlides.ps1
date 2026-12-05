<#
End-to-end check of the four interactive slide kinds in real PowerPoint:
Quiz, Python, HTML/JS/CSS package and Flutter Web (WASM) package.

For every slide, in the normal (editing) view AND in the slide show, it
verifies that the add-in host starts the isolated LasecSlideFlow viewer for
that slide's Activity, attaches it to the PowerPoint window and places it
over the slide. Screenshots are written to -OutputDirectory for visual
review. A Python code edit coming from the viewer is written back to the
PPTX metadata (single source of truth) and the deck is saved for reopening
in LasecSlideFlow (see test/powerpoint_authored_deck_test.dart).

Run with no other PowerPoint instance open.
#>
param(
    [Parameter(Mandatory=$true)][string]$AddinDll,
    [Parameter(Mandatory=$true)][string]$SlideFlowExecutable,
    [Parameter(Mandatory=$true)][string]$HtmlPackage,
    [Parameter(Mandatory=$true)][string]$FlutterPackage,
    [Parameter(Mandatory=$true)][string]$OutputDirectory,
    [int]$RenderSeconds = 6,
    # Sends real mouse clicks to the viewers over the slide (edit mode). Do
    # not touch the mouse while it runs.
    [switch]$Interact,
    # "x;y" fractions of the slide where the run confirmation's
    # "Executar agora" button is (e.g. "0.651;0.657"); clicked after Run.
    [string]$ConfirmAt,
    # Extra slide show sessions: each starts the show, reaches the Quiz slide
    # from different neighbours (plain, web, back) and ends with Esc,
    # checking that the Quiz is over the slide every time.
    [int]$ShowCycles = 0
)
$ErrorActionPreference = 'Stop'
if (Get-Process -Name POWERPNT -ErrorAction SilentlyContinue) {
    throw 'Feche o PowerPoint antes deste probe. Nenhuma apresentação existente será fechada.'
}
New-Item -ItemType Directory -Force -Path $OutputDirectory | Out-Null
$OutputDirectory = (Resolve-Path -LiteralPath $OutputDirectory).Path
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class SlideProbeNative {
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
  [DllImport("user32.dll")] public static extern IntPtr GetParent(IntPtr window);
  [DllImport("user32.dll")] public static extern IntPtr GetAncestor(IntPtr window, uint flags);
  [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr window);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr window);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr window, out RECT rect);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr window, out uint pid);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr window);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr window, int command);
  [DllImport("user32.dll")] public static extern void keybd_event(byte key, byte scan, uint flags, UIntPtr extra);
  // Windows only lets the foreground process hand the foreground over; a
  // synthetic Alt press makes this process eligible (documented exception).
  public static bool BringToFront(IntPtr window) {
    if (GetAncestor(GetForegroundWindow(), 2) == window) return true;
    keybd_event(0x12, 0, 0, UIntPtr.Zero); keybd_event(0x12, 0, 2, UIntPtr.Zero);
    ShowWindow(window, 9);
    SetForegroundWindow(window);
    System.Threading.Thread.Sleep(300);
    return GetAncestor(GetForegroundWindow(), 2) == window;
  }
  [DllImport("user32.dll")] public static extern bool SetProcessDpiAwarenessContext(IntPtr context);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassName(IntPtr window, System.Text.StringBuilder name, int size);
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern void mouse_event(uint flags, int dx, int dy, uint data, UIntPtr extra);
  [StructLayout(LayoutKind.Sequential)] public struct POINT { public int X, Y; }
  [DllImport("user32.dll")] public static extern IntPtr WindowFromPoint(POINT point);
  [DllImport("user32.dll")] public static extern bool GetCursorPos(out POINT point);
  public static void Click(int x, int y) {
    SetCursorPos(x, y); System.Threading.Thread.Sleep(80);
    mouse_event(0x0002, 0, 0, 0, UIntPtr.Zero); System.Threading.Thread.Sleep(60);
    mouse_event(0x0004, 0, 0, 0, UIntPtr.Zero);
  }
}
'@
# The add-in runs inside POWERPNT.exe, which is per-monitor DPI aware. The
# host is loaded into this process here, so match that or window and slide
# coordinates would be mixed between physical and virtualized pixels.
[void][SlideProbeNative]::SetProcessDpiAwarenessContext([IntPtr](-4))
$assembly = [Reflection.Assembly]::LoadFrom((Resolve-Path -LiteralPath $AddinDll).Path)
$hostType = $assembly.GetType('LasecSlideFlow.PowerPointAddin.QuizSlideHost', $true)
$contentType = $assembly.GetType('LasecSlideFlow.PowerPointAddin.LazecSlideContent', $true)
$editorType = $assembly.GetType('LasecSlideFlow.PowerPointAddin.QuizEditorForm', $true)
$instance = [Reflection.BindingFlags]'Instance,NonPublic,Public'
$static = [Reflection.BindingFlags]'Static,NonPublic,Public'
$previousExecutable = [Environment]::GetEnvironmentVariable('LASEC_SLIDE_FLOW_EXECUTABLE', 'Process')
[Environment]::SetEnvironmentVariable('LASEC_SLIDE_FLOW_EXECUTABLE', (Resolve-Path -LiteralPath $SlideFlowExecutable).Path, 'Process')

$failures = New-Object System.Collections.Generic.List[string]
function Pass([string]$text) { Write-Output "PASS: $text" }
function Fail([string]$text) { Write-Output "FAIL: $text"; $failures.Add($text) }
function Pump([double]$seconds) {
    $until = [DateTime]::UtcNow.AddSeconds($seconds)
    while ([DateTime]::UtcNow -lt $until) { [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 40 }
}
function Wait-Until([scriptblock]$condition, [int]$seconds = 60) {
    $until = [DateTime]::UtcNow.AddSeconds($seconds)
    while ([DateTime]::UtcNow -lt $until) {
        [Windows.Forms.Application]::DoEvents()
        if (& $condition) { return $true }
        Start-Sleep -Milliseconds 40
    }
    return $false
}
function HostField([string]$name) { $hostType.GetField($name, $instance).GetValue($script:viewerHost) }
function Content([string]$method, [object[]]$arguments) {
    $contentType.GetMethod($method, $static).Invoke($null, $arguments)
}
function Save-Screen([string]$name, [SlideProbeNative+RECT]$rect) {
    $width = $rect.Right - $rect.Left; $height = $rect.Bottom - $rect.Top
    if ($width -le 0 -or $height -le 0) { return }
    $bitmap = New-Object Drawing.Bitmap $width, $height
    $graphics = [Drawing.Graphics]::FromImage($bitmap)
    $graphics.CopyFromScreen($rect.Left, $rect.Top, 0, 0, $bitmap.Size)
    $path = Join-Path $OutputDirectory "$name.png"
    $bitmap.Save($path, [Drawing.Imaging.ImageFormat]::Png)
    $graphics.Dispose(); $bitmap.Dispose()
    Write-Output "  screenshot: $path"
}
function Read-Metadata($deck) {
    foreach ($part in $deck.CustomXMLParts) {
        if ($part.NamespaceURI -eq 'urn:lazec:presentation-metadata:v1') {
            $xml = [xml]$part.XML
            $json = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($xml.DocumentElement.InnerText.Trim()))
            return $json | ConvertFrom-Json
        }
    }
    return $null
}

# Checks that the viewer for $expected (flag + identity fragment) is alive,
# child of PowerPoint, visible and inside $bounds; then screenshots it.
function Assert-Viewer([string]$label, [string]$flag, [scriptblock]$stateCheck, $bounds, [string]$shot) {
    $ok = Wait-Until {
        $handle = [IntPtr](HostField '_handle')
        $process = HostField '_process'
        $handle -ne [IntPtr]::Zero -and $null -ne $process -and -not $process.HasExited -and
            (HostField '_activeLaunchFlag') -eq $flag -and
            [SlideProbeNative]::IsWindowVisible($handle) -and (& $stateCheck)
    } 90
    if (-not $ok) { Fail "$label`: viewer $flag não ficou ativo (flag atual: $(HostField '_activeLaunchFlag'))"; return }
    Pump $RenderSeconds
    $handle = [IntPtr](HostField '_handle')
    $process = HostField '_process'
    if ($process.HasExited) { Fail "$label`: o processo do viewer encerrou"; return }
    [uint32]$owner = 0; [void][SlideProbeNative]::GetWindowThreadProcessId($handle, [ref]$owner)
    if ($owner -ne $process.Id) { Fail "$label`: a janela não pertence ao processo isolado"; return }
    $root = [SlideProbeNative]::GetAncestor($handle, 2)
    [uint32]$rootPid = 0; [void][SlideProbeNative]::GetWindowThreadProcessId($root, [ref]$rootPid)
    $powerPointPid = (Get-Process -Name POWERPNT | Select-Object -First 1).Id
    if ($rootPid -ne $powerPointPid) { Fail "$label`: o viewer não está dentro de uma janela do PowerPoint"; return }
    $rect = New-Object SlideProbeNative+RECT
    [void][SlideProbeNative]::GetWindowRect($handle, [ref]$rect)
    if ($null -eq $bounds) {
        # Slide show: the slide fills PowerPoint's slide show window, which
        # must be the viewer's parent.
        $bounds = New-Object SlideProbeNative+RECT
        [void][SlideProbeNative]::GetWindowRect([SlideProbeNative]::GetParent($handle), [ref]$bounds)
        $className = New-Object Text.StringBuilder 256
        [void][SlideProbeNative]::GetClassName([SlideProbeNative]::GetParent($handle), $className, 256)
        if ($className.ToString() -ne 'screenClass') { Fail "$label`: o viewer não está na janela de apresentação (pai: $className)"; return }
    }
    $tolerance = 3
    $inside = $rect.Left -ge $bounds.Left - $tolerance -and $rect.Top -ge $bounds.Top - $tolerance -and
        $rect.Right -le $bounds.Right + $tolerance -and $rect.Bottom -le $bounds.Bottom + $tolerance
    $area = ($rect.Right - $rect.Left) * ($rect.Bottom - $rect.Top)
    $boundsArea = ($bounds.Right - $bounds.Left) * ($bounds.Bottom - $bounds.Top)
    Save-Screen $shot $bounds
    if (-not $inside -or $area -lt 0.8 * $boundsArea) {
        Fail ("$label`: viewer [{0},{1},{2},{3}] fora da área do slide [{4},{5},{6},{7}]" -f $rect.Left, $rect.Top, $rect.Right, $rect.Bottom, $bounds.Left, $bounds.Top, $bounds.Right, $bounds.Bottom)
        return
    }
    Pass ("$label`: viewer isolado (pid {0}) dentro do PowerPoint, sobre a área do slide [{1},{2},{3},{4}]" -f $process.Id, $rect.Left, $rect.Top, $rect.Right, $rect.Bottom)
}
function State() {
    $path = [string](HostField '_statePath')
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    try { return Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json } catch { return $null }
}

$office = $null; $deck = $null; $script:viewerHost = $null; $installedAddins = @()
try {
    $office = New-Object -ComObject PowerPoint.Application
    $office.Visible = -1
    # An installed LasecSlideFlow add-in would run a second host over the same
    # slide. Disconnect it for this session only; restored in finally.
    $installedAddins = @($office.COMAddIns | Where-Object { $_.ProgId -like 'LasecSlideFlow*' -and $_.Connect })
    foreach ($addin in $installedAddins) { $addin.Connect = $false; Write-Output "  add-in instalado desconectado nesta sessão: $($addin.ProgId)" }
    $deck = $office.Presentations.Add(-1)
    [void]$deck.Slides.Add(1, 12)
    $window = $office.ActiveWindow
    $window.WindowState = 1 # normal
    $window.Left = 0; $window.Top = 0; $window.Width = 1100; $window.Height = 720
    $window.ViewType = 9 # ppViewNormal
    $window.View.GotoSlide(1)
    if (-not [SlideProbeNative]::BringToFront([IntPtr]$office.HWND)) {
        Write-Output 'AVISO: o PowerPoint não ficou em primeiro plano; capturas podem mostrar outra janela'
    }

    # Insert through the same code paths as the ribbon buttons.
    $editor = [Activator]::CreateInstance($editorType, $instance, $null, @($office), $null)
    $editorType.GetMethod('InsertQuizSlide', $instance).Invoke($editor, @())
    $editor.Dispose()
    $pythonActivity = [string](Content 'InsertPythonSlide' @($office, $null))
    $htmlActivity = [string](Content 'InsertWebSlide' @($office, (Resolve-Path -LiteralPath $HtmlPackage).Path))
    $flutterActivity = [string](Content 'InsertWebSlide' @($office, (Resolve-Path -LiteralPath $FlutterPackage).Path))
    if ($deck.Slides.Count -ne 5) { Fail "esperados 5 slides após inserir, há $($deck.Slides.Count)" }
    else { Pass 'Quiz, Python, HTML e Flutter WASM inseridos como slides (2..5)' }
    $quizPreviews = @($deck.Slides.Item(2).Shapes | Where-Object { [string]$_.AlternativeText -eq 'LazecQuizPreview' })
    if ($quizPreviews.Count -eq 1 -and $quizPreviews[0].Type -eq 13) { Pass 'slide de Quiz com prévia nativa (imagem LazecQuizPreview)' }
    else { Fail "slide de Quiz sem prévia nativa única (encontradas: $($quizPreviews.Count))" }

    $metadata = Read-Metadata $deck
    $types = @($metadata.metadataStore.activities | ForEach-Object { $_.type })
    if (($types | Where-Object { $_ -eq 'python' }).Count -eq 1 -and ($types | Where-Object { $_ -eq 'dashboard' }).Count -eq 2) {
        Pass "metadados do PPTX com Activities: $($types -join ', ')"
    } else { Fail "Activities inesperadas no PPTX: $($types -join ', ')" }
    $packages = @($deck.CustomXMLParts | Where-Object { $_.NamespaceURI -eq 'urn:lazec:dashboard-package:v1' })
    if ($packages.Count -eq 2) { Pass 'os dois pacotes web estão dentro do PPTX (Custom XML)' } else { Fail "pacotes no PPTX: $($packages.Count)" }

    $script:viewerHost = [Activator]::CreateInstance($hostType, $instance, $null, @($office), $null)
    $hostType.GetMethod('Show', $instance).Invoke($script:viewerHost, @())
    $slides = @(
        @{ index = 2; label = 'Quiz'; flag = '--quiz-state'; check = { $s = State; $null -ne $s -and [string]$s.marker -like '*{QUIZ}*' } },
        @{ index = 3; label = 'Python'; flag = '--python-state'; check = { $s = State; $null -ne $s -and $s.activityId -eq $pythonActivity -and $s.activity.data.code -like '*factorial*' } },
        @{ index = 4; label = 'HTML'; flag = '--dashboard-state'; check = { $s = State; $null -ne $s -and $s.activityId -eq $htmlActivity -and $s.packageBase64 } },
        @{ index = 5; label = 'Flutter WASM'; flag = '--dashboard-state'; check = { $s = State; $null -ne $s -and $s.activityId -eq $flutterActivity -and $s.packageBase64 } }
    )

    # --- Normal (editing) view -------------------------------------------
    foreach ($slide in $slides) {
        $window.View.GotoSlide($slide.index)
        $window.Activate()
        [void](Wait-Until { -not [bool](HostField '_busy') } 5)
        Pump 1
        $hostRect = HostField '_cachedSlideRect'
        $slideRect = New-Object SlideProbeNative+RECT
        foreach ($side in 'Left','Top','Right','Bottom') {
            $slideRect.$side = [int]$hostRect.GetType().GetField($side).GetValue($hostRect)
        }
        Assert-Viewer "edição/$($slide.label)" $slide.flag $slide.check $slideRect "edit-$($slide.index)-$($slide.label -replace ' ','-')"
    }

    # --- Navigating from the thumbnails pane (how people switch slides) ----
    # With the thumbnails pane active, PowerPoint refuses to convert slide
    # points to screen pixels; switching between interactive slide types
    # used to leave the next viewer hidden.
    $byIndex = @{}; foreach ($slide in $slides) { $byIndex[$slide.index] = $slide }
    foreach ($index in @(3, 2, 4, 2, 1, 5, 3, 2)) {
        $window.Panes.Item(1).Activate()
        $deck.Slides.Item($index).Select()
        Pump 1
        if ($window.ActivePane.ViewType -ne 11) { Fail "miniaturas: o painel de miniaturas não ficou ativo (ViewType $($window.ActivePane.ViewType))" }
        if ($index -eq 1) {
            if (Wait-Until { $h = [IntPtr](HostField '_handle'); $h -eq [IntPtr]::Zero -or -not [SlideProbeNative]::IsWindowVisible($h) -or $null -eq (HostField '_process') } 20) {
                Pass 'miniaturas/slide comum: nenhum viewer sobre o slide'
            } else { Fail 'miniaturas/slide comum: o viewer continuou visível' }
            continue
        }
        $slide = $byIndex[$index]
        Assert-Viewer "miniaturas/$($slide.label)" $slide.flag $slide.check $slideRect "thumbs-$index-$($slide.label -replace ' ','-')"
    }

    # --- Quiz slide made before the preview existed -------------------------
    # A text box with the {QUIZ} marker, as older add-ins inserted it: the
    # add-in adds the native preview picture when the slide is shown.
    $legacy = $deck.Slides.Add($deck.Slides.Count + 1, 12)
    $box = $legacy.Shapes.AddTextbox(1, 50, 60, 850, 560)
    $box.Name = 'LasecSlideFlow Quiz'
    $box.AlternativeText = $deck.Slides.Item(2).Shapes | Where-Object { [string]$_.AlternativeText -like '*quiz_data=*' } | Select-Object -First 1 -ExpandProperty AlternativeText
    $box.TextFrame.TextRange.Text = "Novo Quiz`r`n`r`nConfigure a pergunta pela aba LasecFlow."
    $window.Panes.Item(1).Activate()
    $legacy.Select()
    if (Wait-Until { @($legacy.Shapes | Where-Object { [string]$_.AlternativeText -eq 'LazecQuizPreview' }).Count -eq 1 } 30) {
        Pass 'Quiz antigo (caixa de texto): prévia nativa criada ao selecionar o slide'
    } else { Fail 'Quiz antigo (caixa de texto): a prévia nativa não foi criada' }
    Assert-Viewer 'miniaturas/Quiz antigo' '--quiz-state' { $s = State; $null -ne $s -and [string]$s.marker -like '*{QUIZ}*' } $slideRect 'thumbs-legacy-quiz'
    # What PowerPoint itself renders for the slide (no viewer): the preview.
    $legacy.Export((Join-Path $OutputDirectory 'native-legacy-quiz.png'), 'PNG', 1280, 720)
    $deck.Slides.Item(2).Export((Join-Path $OutputDirectory 'native-quiz.png'), 'PNG', 1280, 720)
    $window.View.GotoSlide(1)
    Pump 2
    $legacy.Delete()

    if ($Interact) {
        # Click positions are fractions of the slide area (the viewer fills it).
        function Click-Slide([double]$fx, [double]$fy) {
            $r = $script:lastSlideRect
            $x = [int]($r.Left + $fx * ($r.Right - $r.Left)); $y = [int]($r.Top + $fy * ($r.Bottom - $r.Top))
            $point = New-Object SlideProbeNative+POINT; $point.X = $x; $point.Y = $y
            $target = [SlideProbeNative]::WindowFromPoint($point)
            [uint32]$targetPid = 0; [void][SlideProbeNative]::GetWindowThreadProcessId($target, [ref]$targetPid)
            $class = New-Object Text.StringBuilder 256; [void][SlideProbeNative]::GetClassName($target, $class, 256)
            # Never click anything but the viewer: another window on top
            # (an editor, a notification) would receive the click instead.
            $viewerPid = (HostField '_process').Id
            if ($targetPid -ne $viewerPid) {
                Fail ("interação: o ponto ({0},{1}) pertence a {2} (pid {3}), não ao viewer (pid {4}); clique não enviado" -f $x, $y, $class, $targetPid, $viewerPid)
                return
            }
            [SlideProbeNative]::Click($x, $y)
            $cursor = New-Object SlideProbeNative+POINT; [void][SlideProbeNative]::GetCursorPos([ref]$cursor)
            Write-Output ("  clique ({0},{1}) cursor=({2},{3}) janela={4} classe={5} pid={6} viewer={7}" -f $x, $y, $cursor.X, $cursor.Y, $target, $class, $targetPid, (HostField '_process').Id)
            Get-CimInstance Win32_Process -Filter "Name='LasecSlideFlow.exe'" | ForEach-Object {
                $flag = if ($_.CommandLine -match '(--\w+-state)') { $Matches[1] } else { '?' }
                Write-Output ("    viewer pid={0} pai={1} {2} criado={3}" -f $_.ProcessId, $_.ParentProcessId, $flag, $_.CreationDate.ToString('HH:mm:ss'))
            }
        }
        $steps = @(
            @{ index = 3; flag = '--python-state'; name = 'Python-executar'; clicks = @(,@(0.25, 0.945)) },
            @{ index = 5; flag = '--dashboard-state'; name = 'Flutter-mais-c'; clicks = @(@(0.528, 0.208), @(0.528, 0.208), @(0.528, 0.208)) },
            # First click on a fresh HTML viewer is a <button> (needs a complete
            # down/up/click, like a Flutter button), then the angle slider.
            @{ index = 4; flag = '--dashboard-state'; name = 'HTML-lancar-angulo'; clicks = @(@(0.868, 0.275), @(0.12, 0.29)) }
        )
        foreach ($step in $steps) {
            $window.View.GotoSlide($step.index)
            $window.Activate()
            if (-not [SlideProbeNative]::BringToFront([IntPtr]$office.HWND)) {
                Fail "interação/$($step.name): o PowerPoint não ficou em primeiro plano"
            }
            [void](Wait-Until { (HostField '_activeLaunchFlag') -eq $step.flag -and [IntPtr](HostField '_handle') -ne [IntPtr]::Zero } 60)
            Pump $RenderSeconds
            $hostRect = HostField '_cachedSlideRect'
            $script:lastSlideRect = New-Object SlideProbeNative+RECT
            foreach ($side in 'Left','Top','Right','Bottom') {
                $script:lastSlideRect.$side = [int]$hostRect.GetType().GetField($side).GetValue($hostRect)
            }
            foreach ($click in $step.clicks) { Click-Slide $click[0] $click[1]; Pump 1.5 }
            Pump 2
            Save-Screen "interact-$($step.name)" $script:lastSlideRect
            if ($step.name -eq 'Python-executar' -and $ConfirmAt) {
                $confirm = @($ConfirmAt.Split(';') | ForEach-Object { [double]::Parse($_, [Globalization.CultureInfo]::InvariantCulture) })
                Click-Slide $confirm[0] $confirm[1]
                Pump 6
                Save-Screen 'interact-Python-resultado' $script:lastSlideRect
            }
        }
    }

    # A slide without interactive content hides the viewer.
    $window.View.GotoSlide(1)
    if (Wait-Until { $h = [IntPtr](HostField '_handle'); $h -eq [IntPtr]::Zero -or -not [SlideProbeNative]::IsWindowVisible($h) -or $null -eq (HostField '_process') } 20) {
        Pass 'edição/slide comum: nenhum viewer sobre o slide'
    } else { Fail 'edição/slide comum: o viewer continuou visível' }

    # --- Python edit coming from the viewer -> PPTX metadata --------------
    $window.View.GotoSlide(3)
    [void](Wait-Until { (HostField '_activeLaunchFlag') -eq '--python-state' } 60)
    $nativeId = [string]$deck.Slides.Item(3).SlideID
    $directory = [string](HostField '_directory')
    $editedCode = "print('editado no modo de edicao do PowerPoint')`n"
    $change = @{ slide = $nativeId; activityId = $pythonActivity; code = $editedCode } | ConvertTo-Json -Compress
    $changePath = Join-Path $directory 'slide.json.python-result-probe-0'
    [IO.File]::WriteAllText("$changePath.tmp", $change, (New-Object Text.UTF8Encoding $false))
    Move-Item -LiteralPath "$changePath.tmp" -Destination $changePath
    $synced = Wait-Until {
        $m = Read-Metadata $deck
        $a = $m.metadataStore.activities | Where-Object { $_.id -eq $pythonActivity }
        $null -ne $a -and $a.data.code -eq $editedCode -and -not (Test-Path -LiteralPath $changePath)
    } 20
    $previews = @($deck.Slides.Item(3).Shapes | Where-Object { ([string]$_.AlternativeText).StartsWith("LazecPythonPreview:$pythonActivity") })
    if ($synced -and $previews.Count -eq 1) { Pass 'edição de código no viewer gravada na Activity do PPTX; prévia nativa substituída (1 imagem)' }
    else { Fail "sincronização do código Python: synced=$synced, prévias=$($previews.Count)" }

    # Leaving the slide and coming back must reopen the viewer with the
    # edited code, not the code of its first launch.
    function Python-StateCode() { $s = State; if ($null -eq $s -or $null -eq $s.activity) { return $null }; [string]$s.activity.data.code }
    $window.View.GotoSlide(1)
    [void](Wait-Until { $null -eq (HostField '_process') } 20)
    $window.View.GotoSlide(3)
    if (Wait-Until { (HostField '_activeLaunchFlag') -eq '--python-state' -and (Python-StateCode) -eq $editedCode } 30) {
        Pass 'Python: ao sair do slide e voltar, o viewer abre com o código editado'
    } else { Fail "Python: ao voltar ao slide o viewer abriu com outro código: $(Python-StateCode)" }

    if ($Interact) {
        # Real typing, then leaving the slide at once (inside the editor's
        # 500 ms debounce): the edit must still reach the PPTX.
        [void](Wait-Until { [IntPtr](HostField '_handle') -ne [IntPtr]::Zero } 30)
        $window.Activate(); [void][SlideProbeNative]::BringToFront([IntPtr]$office.HWND)
        Pump $RenderSeconds
        $r = HostField '_cachedSlideRect'
        $rx = [int]$r.GetType().GetField('Left').GetValue($r); $ry = [int]$r.GetType().GetField('Top').GetValue($r)
        $rw = [int]$r.GetType().GetField('Right').GetValue($r) - $rx; $rh = [int]$r.GetType().GetField('Bottom').GetValue($r) - $ry
        $point = New-Object SlideProbeNative+POINT; $point.X = $rx + [int](0.25 * $rw); $point.Y = $ry + [int](0.5 * $rh)
        [uint32]$targetPid = 0; [void][SlideProbeNative]::GetWindowThreadProcessId([SlideProbeNative]::WindowFromPoint($point), [ref]$targetPid)
        if ($targetPid -ne (HostField '_process').Id) {
            Fail "Python digitado: o ponto ($($point.X),$($point.Y)) não é do viewer; nada digitado"
        } else {
            [SlideProbeNative]::Click($point.X, $point.Y); Pump 0.5
            [Windows.Forms.SendKeys]::SendWait('^{END}{ENTER}x = 42')
            $window.View.GotoSlide(1)
            $typed = Wait-Until {
                $a = (Read-Metadata $deck).metadataStore.activities | Where-Object { $_.id -eq $pythonActivity }
                $null -ne $a -and ([string]$a.data.code).Contains('x = 42')
            } 20
            if ($typed) { Pass 'Python: código digitado e saída imediata do slide gravados no PPTX' }
            else { Fail 'Python: o código digitado logo antes de sair do slide se perdeu' }
            $window.View.GotoSlide(3)
            if (Wait-Until { ([string](Python-StateCode)).Contains('x = 42') } 30) {
                Pass 'Python: de volta ao slide, o viewer mostra o código digitado'
            } else { Fail 'Python: de volta ao slide, o código digitado não estava no viewer' }
        }
        # Keep the fixture's known code for test/powerpoint_authored_deck_test.dart.
        [IO.File]::WriteAllText("$changePath.tmp", $change, (New-Object Text.UTF8Encoding $false))
        Move-Item -LiteralPath "$changePath.tmp" -Destination $changePath
        [void](Wait-Until {
            $a = (Read-Metadata $deck).metadataStore.activities | Where-Object { $_.id -eq $pythonActivity }
            $null -ne $a -and $a.data.code -eq $editedCode } 20)
    }

    # --- Slide show: same slides, same Activities -------------------------
    $show = $deck.SlideShowSettings.Run()
    Pump 2
    foreach ($slide in $slides) {
        $show.View.GotoSlide($slide.index)
        Pump 1
        $check = $slide.check
        if ($slide.label -eq 'Python') {
            $check = { $s = State; $null -ne $s -and $s.activityId -eq $pythonActivity }
        }
        Assert-Viewer "apresentação/$($slide.label)" $slide.flag $check $null "show-$($slide.index)-$($slide.label -replace ' ','-')"
    }
    $python = State
    $show.View.GotoSlide(3); Pump 3; $python = State
    if ($python.activity.data.code -eq $editedCode) { Pass 'apresentação/Python usa a mesma Activity editada no modo de edição' }
    else { Fail 'apresentação/Python não recebeu o código editado' }
    $show.View.Exit()
    Pump 2

    $quiz = $slides | Where-Object { $_.index -eq 2 }
    for ($cycle = 1; $cycle -le $ShowCycles; $cycle++) {
        $show = $deck.SlideShowSettings.Run()
        Pump 2
        foreach ($route in @(@(1, 2), @(4, 2), @(5, 3, 2))) {
            foreach ($index in $route) { $show.View.GotoSlide($index); Pump 1.5 }
            Assert-Viewer ("apresentação {0}/{1}: Quiz vindo de {2}" -f $cycle, $ShowCycles, ($route -join '>')) $quiz.flag $quiz.check $null "cycle-$cycle-$($route -join '-')"
        }
        $show.View.Exit()
        Pump 2
        # Back in the editor (same layout as the edit checks above).
        $window.View.GotoSlide(2)
        Assert-Viewer "edição depois da apresentação $cycle`: Quiz" $quiz.flag $quiz.check $slideRect "cycle-$cycle-edit"
    }

    $deckPath = Join-Path $OutputDirectory 'powerpoint-interactive-slides.pptx'
    if (Test-Path -LiteralPath $deckPath) { Remove-Item -LiteralPath $deckPath }
    $deck.SaveAs($deckPath, 24)
    Pass "deck salvo pelo PowerPoint: $deckPath"
} finally {
    if ($null -ne $script:viewerHost) { $script:viewerHost.Dispose() }
    if ($null -ne $deck) { $deck.Saved = -1; $deck.Close() }
    foreach ($addin in @($installedAddins)) { if ($null -ne $addin) { $addin.Connect = $true } }
    if ($null -ne $office) { $office.Quit(); [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($office) }
    [Environment]::SetEnvironmentVariable('LASEC_SLIDE_FLOW_EXECUTABLE', $previousExecutable, 'Process')
}
if ($failures.Count -gt 0) { throw "$($failures.Count) verificação(ões) falharam." }
Write-Output 'Todas as verificações do PowerPoint passaram.'
