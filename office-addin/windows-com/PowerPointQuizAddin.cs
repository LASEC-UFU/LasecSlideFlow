using System;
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
<customUI xmlns=""http://schemas.microsoft.com/office/2009/07/customui"" onLoad=""OnRibbonLoad"">
  <ribbon>
    <tabs>
      <tab id=""LasecSlideFlow.QuizTab"" label=""LasecFlow"" insertAfterMso=""TabDeveloper"">
        <group id=""LasecSlideFlow.QuizGroup"" label=""LasecSlideFlow""><button id=""LasecSlideFlow.Insert"" label=""Inserir Quiz"" size=""large"" imageMso=""NewSlide"" onAction=""OnInsert""/><button id=""LasecSlideFlow.Configure"" label=""Configurar Quiz"" size=""large"" imageMso=""QuestionMark"" onAction=""OnConfigure"" screentip=""Quiz no arquivo PPTX"" supertip=""Configure questões, alternativas, gabarito e opções locais neste slide.""/><button id=""LasecSlideFlow.Import"" label=""Importar questões"" size=""large"" imageMso=""FileOpen"" onAction=""OnImport""/><button id=""LasecSlideFlow.Moodle"" label=""Abrir Moodle"" size=""large"" imageMso=""HyperlinkInsert"" onAction=""OnMoodle""/></group>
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

        public void OnImport(object control) { if (_application == null) return; using (var form = new QuizEditorForm(_application)) form.OpenImport(); _host?.Show(); }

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
