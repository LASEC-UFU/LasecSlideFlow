using System;
using System.Linq;
using System.Runtime.InteropServices;
using System.Windows.Forms;

namespace LasecSlideFlow.PowerPointAddin
{
    [ComVisible(true)]
    [Guid("AA0F9F94-22F9-4C11-9800-AF7AB45EE261")]
    [ProgId("LasecSlideFlow.PowerPointQuizAddin")]
    [ClassInterface(ClassInterfaceType.None)]
    [ComDefaultInterface(typeof(IRibbonCallbacks))]
    public sealed class PowerPointQuizAddin : IDTExtensibility2, IRibbonExtensibility, IRibbonCallbacks
    {
        private object _application;
        private object _ribbon;
        private QuizSlideHost _host;

        public void OnConnection(object application, int connectMode, object addInInstance, ref Array custom)
        {
            _application = application;
            _host = new QuizSlideHost(application);
        }

        public void OnDisconnection(int removeMode, ref Array custom)
        {
            _host?.Dispose();
            _host = null;
            _application = null;
            _ribbon = null;
        }

        public void OnAddInsUpdate(ref Array custom) { }
        public void OnStartupComplete(ref Array custom) { }
        public void OnBeginShutdown(ref Array custom) { }

        public string GetCustomUI(string ribbonId) => @"
<customUI xmlns=""http://schemas.microsoft.com/office/2009/07/customui"" onLoad=""OnRibbonLoad"" loadImage=""LoadImage"">
  <ribbon>
    <tabs>
      <tab id=""LasecSlideFlow.QuizTab"" label=""LasecFlow"" insertAfterMso=""TabDeveloper"">
        <group id=""LasecSlideFlow.QuizGroup"" label=""LasecSlideFlow""><button id=""LasecSlideFlow.Insert"" label=""Inserir Quiz"" size=""large"" image=""quizInsert"" onAction=""OnInsert"" screentip=""Slide de Quiz"" supertip=""Insere um slide de Quiz; os alunos respondem pelo QR code.""/><button id=""LasecSlideFlow.Configure"" label=""Configurar Quiz"" size=""large"" image=""quizConfigure"" onAction=""OnConfigure"" screentip=""Quiz no arquivo PPTX"" supertip=""Configure questões, alternativas, gabarito e opções locais neste slide.""/><menu id=""LasecSlideFlow.ImportMenu"" label=""Importar questões"" size=""large"" imageMso=""FileOpen"" screentip=""Importar questões"" supertip=""De um arquivo XML exportado do Moodle, ou colando o XML ou o JSON da questão.""><button id=""LasecSlideFlow.Import"" label=""Arquivo XML do Moodle…"" imageMso=""FileOpen"" onAction=""OnImport""/><button id=""LasecSlideFlow.ImportPaste"" label=""Colar XML ou JSON…"" image=""quizPaste"" onAction=""OnImportPaste""/></menu><button id=""LasecSlideFlow.Moodle"" label=""Abrir Moodle"" size=""large"" imageMso=""HyperlinkInsert"" onAction=""OnMoodle""/></group>
        <group id=""LasecSlideFlow.InteractiveGroup"" label=""Slides interativos""><button id=""LasecSlideFlow.InsertPython"" label=""Inserir Python"" size=""large"" imageMso=""MacroPlay"" onAction=""OnInsertPython"" screentip=""Slide com Python interativo"" supertip=""Insere um slide com editor de código e resultado. Selecione o slide para editar e executar; o Python instalado roda fora do PowerPoint e pede confirmação a cada execução.""/><button id=""LasecSlideFlow.InsertWeb"" label=""Inserir projeto web"" size=""large"" imageMso=""WebPagePreview"" onAction=""OnInsertWeb"" screentip=""Slide com projeto HTML ou Flutter Web (WASM)"" supertip=""Insere um slide com um projeto HTML/JS/CSS ou Flutter Web (WASM): escolha o index.html do projeto (no Flutter, o de build/web), um .zip ou um .lazecdashboard. O projeto vai para dentro do PPTX e roda offline, em sandbox.""/></group>
      </tab>
    </tabs>
  </ribbon>
</customUI>";

        public void OnRibbonLoad(object ribbonUi) => _ribbon = ribbonUi;

        public void OnInsert(object control)
        {
            if (_application == null) return;
            using (var form = new QuizEditorForm(_application)) form.InsertQuizSlide();
            _host?.Show();
        }

        public void OnInsertPython(object control)
        {
            if (_application == null) return;
            try { LazecSlideContent.InsertPythonSlide(_application); _host?.Show(); }
            catch (Exception error) { MessageBox.Show("Não foi possível inserir o slide Python. " + error.Message, "LasecSlideFlow"); }
        }
        public void OnInsertWeb(object control)
        {
            if (_application == null) return;
            // The author picks the project itself; packing is done here, by
            // LasecSlideFlow.exe, with the same checks as the app.
            using (var dialog = new OpenFileDialog
            {
                Title = "Escolha o index.html do projeto web (ou do build/web do Flutter)",
                Filter = "Projeto web (index.html, .zip, .lazecdashboard)|*.html;*.htm;*.zip;*.lazecdashboard|Todos os arquivos|*.*",
            })
            {
                if (dialog.ShowDialog() != DialogResult.OK) return;
                try
                {
                    LazecSlideContent.WebPackResult packed;
                    Cursor previous = Cursor.Current;
                    Cursor.Current = Cursors.WaitCursor;
                    try { packed = LazecSlideContent.PackWebProject(dialog.FileName); }
                    finally { Cursor.Current = previous; }
                    if (!packed.Ok)
                    {
                        MessageBox.Show("O projeto não pode ser incorporado. Corrija no projeto e tente de novo:" +
                            Environment.NewLine + Environment.NewLine + String.Join(Environment.NewLine, packed.Errors),
                            "LasecSlideFlow", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                        return;
                    }
                    // A missing preview.png only means a simple generated preview.
                    var warnings = packed.Warnings.Where(w => !w.StartsWith("preview.png:")).ToList();
                    if (warnings.Count > 0 && MessageBox.Show(
                            "Isto pode não funcionar no slide (sem internet, em sandbox):" + Environment.NewLine + Environment.NewLine +
                            String.Join(Environment.NewLine, warnings) + Environment.NewLine + Environment.NewLine + "Inserir mesmo assim?",
                            "LasecSlideFlow", MessageBoxButtons.YesNo, MessageBoxIcon.Question) != DialogResult.Yes)
                        return;
                    LazecSlideContent.InsertWebSlide(_application, packed);
                    _host?.Show();
                }
                catch (Exception error) { MessageBox.Show("Não foi possível inserir o projeto web. " + error.Message, "LasecSlideFlow"); }
            }
        }
        public void OnImport(object control) { if (_application == null) return; using (var form = new QuizEditorForm(_application)) form.OpenImport(); _host?.Show(); }

        public void OnImportPaste(object control) { if (_application == null) return; using (var form = new QuizEditorForm(_application)) form.OpenPaste(); _host?.Show(); }

        public object LoadImage(string imageId) => RibbonIcons.Load(imageId);

        public void OnMoodle(object control) { if (EnsureQuizSlide()) _host?.RequestMoodle(); }

        private bool EnsureQuizSlide()
        {
            if (_application == null) return false;
            try
            {
                dynamic application = _application;
                dynamic slide = application.ActiveWindow.View.Slide;
                for (int i = 1; i <= (int)slide.Shapes.Count; i++)
                {
                    if (((string)slide.Shapes.Item(i).AlternativeText ?? "").Contains("quiz_data=")) return true;
                }
                using (var form = new QuizEditorForm(_application)) form.InsertQuizSlide();
                return true;
            }
            catch (Exception error)
            {
                MessageBox.Show("Abra uma apresentação e selecione um slide. " + error.Message, "LasecSlideFlow");
                return false;
            }
        }

        public void OnConfigure(object control)
        {
            if (_application == null)
            {
                MessageBox.Show("O PowerPoint ainda não disponibilizou a apresentação ativa.",
                    "LasecSlideFlow", MessageBoxButtons.OK, MessageBoxIcon.Information);
                return;
            }

            if (EnsureQuizSlide()) _host?.Show();
        }
    }
}
