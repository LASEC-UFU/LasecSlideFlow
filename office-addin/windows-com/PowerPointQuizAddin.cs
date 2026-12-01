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

        public void OnConnection(object application, int connectMode, object addInInstance, ref Array custom)
        {
            _application = application;
        }

        public void OnDisconnection(int removeMode, ref Array custom)
        {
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
      <tab id=""LasecSlideFlow.QuizTab"" label=""Quiz"" insertAfterMso=""TabDeveloper"">
        <group id=""LasecSlideFlow.QuizGroup"" label=""LasecSlideFlow""><button id=""LasecSlideFlow.Configure"" label=""Configurar Quiz"" size=""large"" imageMso=""QuestionMark"" onAction=""OnConfigure"" screentip=""Quiz no arquivo PPTX"" supertip=""Configure questões, alternativas, gabarito e opções locais neste slide.""/><button id=""LasecSlideFlow.Import"" label=""Importar quest?es"" size=""large"" imageMso=""FileOpen"" onAction=""OnImport""/><button id=""LasecSlideFlow.Moodle"" label=""Abrir Moodle"" size=""large"" imageMso=""HyperlinkInsert"" onAction=""OnMoodle""/></group>
      </tab>
    </tabs>
  </ribbon>
</customUI>";

        public void OnRibbonLoad(object ribbonUi) => _ribbon = ribbonUi;

        public void OnImport(object control) { if (_application == null) return; using (var form = new QuizEditorForm(_application)) { form.Shown += (_, __) => form.OpenImport(); form.ShowDialog(); } }

        public void OnMoodle(object control) { if (_application == null) return; using (var form = new QuizEditorForm(_application)) { form.OpenSources(); form.ShowDialog(); } }

        public void OnConfigure(object control)
        {
            if (_application == null)
            {
                MessageBox.Show("O PowerPoint ainda não disponibilizou a apresentação ativa.",
                    "LasecSlideFlow", MessageBoxButtons.OK, MessageBoxIcon.Information);
                return;
            }

            using (var form = new QuizEditorForm(_application))
            {
                form.ShowDialog();
            }
        }
    }
}
