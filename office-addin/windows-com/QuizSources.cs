using System;
using System.Collections.Generic;
using System.Linq;
using System.Net.Http;
using System.Text.RegularExpressions;
using System.Windows.Forms;
using System.Xml;
using System.Xml.Linq;

namespace LasecSlideFlow.PowerPointAddin
{
    internal sealed partial class QuizEditorForm
    {
        private readonly ComboBox _questionType = new ComboBox();
        private Dictionary<string, object> _sourcePayload = new Dictionary<string, object>();

        internal void OpenImport() => ImportMoodleXml();
        internal void OpenSources() { foreach (Control control in Controls) if (control is TabControl tabs) tabs.SelectedIndex = 1; }

        private void BuildSourcesPage(TabControl tabs)
        {
            var page = new TabPage("Importar / Moodle");
            tabs.TabPages.Insert(1, page);
            var panel = new FlowLayoutPanel { Dock = DockStyle.Fill, FlowDirection = FlowDirection.TopDown, AutoScroll = true, Padding = new Padding(18), WrapContents = false };
            page.Controls.Add(panel);
            panel.Controls.Add(new Label { Text = "Importe questões prontas ou vincule um questionário remoto ao slide atual.", AutoSize = true });
            var import = new Button { Text = "Importar questões de XML Moodle…", AutoSize = true };
            import.Click += (_, __) => ImportMoodleXml();
            panel.Controls.Add(import);
            var paste = new Button { Text = "Colar XML ou JSON da questão…", AutoSize = true };
            paste.Click += (_, __) => OpenPaste();
            panel.Controls.Add(paste);
            panel.Controls.Add(new Label { Text = "Moodle remoto: endereço, usuário e senha do professor", AutoSize = true });
            var url = new TextBox { Width = 580, Text = "https://" };
            var user = new TextBox { Width = 580 };
            var password = new TextBox { Width = 580, UseSystemPasswordChar = true };
            panel.Controls.Add(url); panel.Controls.Add(user); panel.Controls.Add(password);
            var courses = new ComboBox { Width = 580, DropDownStyle = ComboBoxStyle.DropDownList, DisplayMember = "Name" };
            var quizzes = new ComboBox { Width = 580, DropDownStyle = ComboBoxStyle.DropDownList, DisplayMember = "Name" };
            var status = new Label { AutoSize = true, MaximumSize = new System.Drawing.Size(580, 0) };
            var connect = new Button { Text = "Conectar e abrir cursos", AutoSize = true };
            string token = "", connectedUrl = "";
            connect.Click += async (_, __) => {
                connect.Enabled = false;
                try {
                    connectedUrl = url.Text.Trim().TrimEnd('/');
                    if (!Uri.TryCreate(connectedUrl, UriKind.Absolute, out var uri) || (uri.Scheme != "https" && uri.Scheme != "http")) throw new Exception("Informe o endereço completo do Moodle.");
                    using (var client = new HttpClient { Timeout = TimeSpan.FromSeconds(30) }) {
                        var response = await client.PostAsync(connectedUrl + "/login/token.php", new FormUrlEncodedContent(new Dictionary<string,string> { ["username"] = user.Text.Trim(), ["password"] = password.Text, ["service"] = "moodle_mobile_app" }));
                        response.EnsureSuccessStatusCode();
                        var data = Deserialize(await response.Content.ReadAsStringAsync());
                        if (data.ContainsKey("error")) throw new Exception(GetString(data,"error"));
                        token = GetString(data,"token");
                        if (token.Length == 0) throw new Exception("Moodle não retornou token.");
                        var info = await MoodleCall(client, connectedUrl, token, "core_webservice_get_site_info");
                        var list = await MoodleCall(client, connectedUrl, token, "core_enrol_get_users_courses", "userid", GetString(info,"userid"));
                        courses.Items.Clear(); quizzes.Items.Clear();
                        foreach (var c in ((object[])list["items"]).OfType<Dictionary<string,object>>()) courses.Items.Add(new MoodleEntry(GetInt(c,"id",0), GetString(c,"fullname")));
                        status.Text = courses.Items.Count + " curso(s). Selecione um curso para abrir seus questionários.";
                    }
                    password.Clear();
                } catch (Exception error) { status.Text = error.Message; }
                finally { connect.Enabled = true; }
            };
            courses.SelectedIndexChanged += async (_, __) => {
                if (!(courses.SelectedItem is MoodleEntry course)) return;
                courses.Enabled = false; quizzes.Items.Clear();
                try { using (var client = new HttpClient { Timeout = TimeSpan.FromSeconds(30) }) {
                    var result = await MoodleCall(client, connectedUrl, token, "mod_quiz_get_quizzes_by_courses", "courseids[0]", course.Id.ToString());
                    foreach (var q in ((object[])result["quizzes"]).OfType<Dictionary<string,object>>()) quizzes.Items.Add(new MoodleEntry(GetInt(q,"id",0), GetString(q,"name")));
                    status.Text = quizzes.Items.Count + " questionário(s) disponíveis.";
                }} catch (Exception error) { status.Text = error.Message; }
                finally { courses.Enabled = true; }
            };
            var link = new Button { Text = "Inserir slide com este questionário Moodle", AutoSize = true };
            link.Click += (_, __) => {
                if (!(courses.SelectedItem is MoodleEntry course) || !(quizzes.SelectedItem is MoodleEntry quiz)) { status.Text = "Escolha o curso e o questionário."; return; }
                InsertQuizSlide();
                var entry = _shapePicker.SelectedItem as ShapeEntry;
                if (entry == null) return;
                _sourcePayload = new Dictionary<string,object> { ["schemaVersion"]=1, ["mode"]="moodle", ["type"]="multichoice", ["question"]=quiz.Name, ["moodleBaseUrl"]=connectedUrl, ["moodleCourseId"]=course.Id, ["moodleQuizId"]=quiz.Id };
                entry.Shape.AlternativeText = Encode(_sourcePayload, "");
                entry.Shape.TextFrame.TextRange.Text = "Moodle: " + quiz.Name;
                status.Text = "Vínculo salvo no slide. Cada aluno usa sua conta Moodle. Salve a apresentação.";
            };
            panel.Controls.Add(connect); panel.Controls.Add(courses); panel.Controls.Add(quizzes); panel.Controls.Add(link); panel.Controls.Add(status);
        }

        private async System.Threading.Tasks.Task<Dictionary<string,object>> MoodleCall(HttpClient client, string url, string token, string function, string key = null, string value = null)
        {
            var fields = new Dictionary<string,string> { ["wstoken"]=token, ["wsfunction"]=function, ["moodlewsrestformat"]="json" };
            if (key != null) fields[key] = value;
            using (var response = await client.PostAsync(url + "/webservice/rest/server.php", new FormUrlEncodedContent(fields))) {
                response.EnsureSuccessStatusCode();
                var json = await response.Content.ReadAsStringAsync();
                if (json.TrimStart().StartsWith("[")) return new Dictionary<string,object> { ["items"]=new System.Web.Script.Serialization.JavaScriptSerializer().Deserialize<object[]>(json) };
                var data = Deserialize(json);
                if (data.ContainsKey("exception")) throw new Exception(GetString(data,"message"));
                return data;
            }
        }

        private void ImportMoodleXml()
        {
            using (var picker = new OpenFileDialog { Filter = "XML Moodle (*.xml)|*.xml", Title = "Importar questões prontas" }) {
                if (picker.ShowDialog(this) != DialogResult.OK) return;
                try {
                    XDocument document;
                    using (var reader = XmlReader.Create(picker.FileName, SafeXml)) document = XDocument.Load(reader);
                    if (document.Root == null || document.Root.Name.LocalName != "quiz") throw new FormatException("Selecione um XML de exportação Moodle com raiz quiz.");
                    ImportQuestions(document, System.IO.Path.GetFileNameWithoutExtension(picker.FileName));
                } catch (Exception error) { MessageBox.Show(this,error.Message,"Importar XML",MessageBoxButtons.OK,MessageBoxIcon.Error); }
            }
        }

        private static readonly XmlReaderSettings SafeXml = new XmlReaderSettings { DtdProcessing = DtdProcessing.Prohibit, XmlResolver = null };

        private static List<XElement> QuestionsOf(XDocument document) =>
            document.Descendants("question").Where(q => (string)q.Attribute("type") != "category").ToList();

        /// <summary>Asks which questions to insert (when there are several) and
        /// creates the Quiz slides. <paramref name="title"/> names a slide that
        /// gathers several questions.</summary>
        private void ImportQuestions(XDocument document, string title)
        {
            var questions = QuestionsOf(document);
            if (questions.Count == 0) throw new FormatException("Nenhuma questão encontrada.");
            var selected = questions;
            var together = true;
            if (questions.Count > 1) {
                using (var chooser = new Form { Text = "Selecione as questões a inserir", Width=650, Height=480, StartPosition=FormStartPosition.CenterParent }) {
                    var list = new CheckedListBox { Dock=DockStyle.Fill, CheckOnClick=true };
                    foreach (var q in questions) list.Items.Add(((string)q.Element("name")?.Element("text") ?? "Questão") + " [" + (string)q.Attribute("type") + "]", true);
                    var insert = new Button { Text="Inserir questões selecionadas", Dock=DockStyle.Bottom, Height=40, DialogResult=DialogResult.OK };
                    var singleQuiz = new CheckBox { Text="Reunir as questões em um único slide de Quiz", Checked=true, Dock=DockStyle.Bottom, Height=32 };
                    chooser.Controls.Add(list); chooser.Controls.Add(singleQuiz); chooser.Controls.Add(insert);
                    if (chooser.ShowDialog(this) != DialogResult.OK) return;
                    selected = list.CheckedIndices.Cast<int>().Select(i => questions[i]).ToList();
                    together = singleQuiz.Checked;
                }
                if (selected.Count == 0) throw new FormatException("Selecione ao menos uma questão.");
            }
            var groups = together
                ? new List<List<XElement>> { selected }
                : selected.Select(q => new List<XElement> { q }).ToList();
            foreach (var group in groups) {
                var q = group[0];
                InsertQuizSlide();
                var entry = _shapePicker.SelectedItem as ShapeEntry;
                if (entry == null) throw new Exception("Não foi possível criar o slide.");
                var answers = q.Elements("answer").ToList();
                var html = (string)q.Element("questiontext")?.Element("text") ?? "";
                var text = System.Net.WebUtility.HtmlDecode(Regex.Replace(html,"<[^>]+>"," ")).Trim();
                var payload = new Dictionary<string,object> { ["schemaVersion"]=1, ["mode"]="local", ["type"]=(string)q.Attribute("type"), ["question"]=text, ["choices"]=answers.Select(a => (string)a.Element("text") ?? "").ToArray(), ["correctIndex"]=Math.Max(0, answers.FindIndex(a => (string)a.Attribute("fraction") == "100")), ["points"]=1, ["durationSeconds"]=30, ["showFeedback"]=true };
                payload["moodleXml"] = new XElement("quiz", group.Select(item => new XElement(item))).ToString();
                if (group.Count > 1) { payload["question"] = title; text = title; }
                entry.Shape.AlternativeText = Encode(payload, "");
                entry.Shape.TextFrame.TextRange.Text = text;
            }
            RefreshShapes();
        }

        /// <summary>Import from text pasted by the author: Moodle XML
        /// (&lt;quiz&gt; or one &lt;question&gt;) or the question JSON found in
        /// Moodle pages. Same rules as the app (QuizSlideDocument.pastedToXml).</summary>
        internal void OpenPaste()
        {
            using (var dialog = new Form { Text = "Colar questão (XML ou JSON do Moodle)", Width = 760, Height = 560, StartPosition = FormStartPosition.CenterScreen, MinimizeBox = false, MaximizeBox = false, ShowInTaskbar = false })
            {
                var hint = new Label { Dock = DockStyle.Top, Height = 54, Padding = new Padding(10, 8, 10, 0), Text = "Cole o XML exportado do Moodle (<quiz> ou uma <question>) ou o JSON da questão: {\"type\": \"multichoice\", \"html\": \"Enunciado\", \"choices\": [{\"h\": \"A\", \"ok\": true}, {\"h\": \"B\"}]}. Aceita também uma lista ou {\"questions\": [...]}." };
                var text = new TextBox { Dock = DockStyle.Fill, Multiline = true, ScrollBars = ScrollBars.Both, WordWrap = false, AcceptsReturn = true, AcceptsTab = true, Font = new System.Drawing.Font("Consolas", 10f) };
                var status = new Label { Dock = DockStyle.Bottom, Height = 40, Padding = new Padding(10, 6, 10, 0) };
                var buttons = new FlowLayoutPanel { Dock = DockStyle.Bottom, Height = 44, FlowDirection = FlowDirection.RightToLeft, Padding = new Padding(6) };
                var cancel = new Button { Text = "Cancelar", AutoSize = true, DialogResult = DialogResult.Cancel };
                var import = new Button { Text = "Importar", AutoSize = true, Enabled = false, DialogResult = DialogResult.OK };
                buttons.Controls.Add(cancel); buttons.Controls.Add(import);
                dialog.Controls.Add(text); dialog.Controls.Add(hint); dialog.Controls.Add(status); dialog.Controls.Add(buttons);
                dialog.AcceptButton = null; dialog.CancelButton = cancel;
                XDocument converted = null;
                text.TextChanged += (_, __) => {
                    converted = null; import.Enabled = false;
                    if (text.Text.Trim().Length == 0) { status.Text = ""; return; }
                    try {
                        var document = PastedToXml(text.Text);
                        var questions = QuestionsOf(document);
                        if (questions.Count == 0) throw new FormatException("Nenhuma questão encontrada no texto.");
                        converted = document; import.Enabled = true;
                        status.ForeColor = System.Drawing.Color.FromArgb(0x10, 0x7C, 0x41);
                        status.Text = questions.Count == 1
                            ? "1 questão: " + ((string)questions[0].Element("name")?.Element("text") ?? "")
                            : questions.Count + " questões";
                    } catch (Exception error) {
                        status.ForeColor = System.Drawing.Color.Firebrick;
                        status.Text = error.Message;
                    }
                };
                try {
                    var clip = Clipboard.ContainsText() ? Clipboard.GetText().Trim() : "";
                    if (clip.StartsWith("<") || clip.StartsWith("{") || clip.StartsWith("[")) text.Text = clip;
                } catch (System.Runtime.InteropServices.ExternalException) { }
                if (dialog.ShowDialog() != DialogResult.OK || converted == null) return;
                try { ImportQuestions(converted, "Questões coladas"); }
                catch (Exception error) { MessageBox.Show(error.Message, "Colar questão", MessageBoxButtons.OK, MessageBoxIcon.Error); }
            }
        }

        internal static XDocument PastedToXml(string pasted)
        {
            var source = (pasted ?? "").Trim().TrimStart('﻿');
            if (source.Length == 0) throw new FormatException("Cole o texto da questão.");
            if (source.StartsWith("<")) {
                XDocument document;
                try { using (var reader = XmlReader.Create(new System.IO.StringReader(source), SafeXml)) document = XDocument.Load(reader); }
                catch (XmlException error) { throw new FormatException("XML inválido: " + error.Message); }
                var root = document.Root?.Name.LocalName;
                if (root == "quiz") return document;
                if (root == "question") return new XDocument(new XElement("quiz", document.Root));
                throw new FormatException("O XML deve ter raiz <quiz> ou <question> (exportação Moodle).");
            }
            if (!source.StartsWith("{") && !source.StartsWith("["))
                throw new FormatException("Cole um XML Moodle (<quiz> ou <question>) ou o JSON da questão.");
            object decoded;
            try { decoded = new System.Web.Script.Serialization.JavaScriptSerializer().DeserializeObject(source); }
            catch (Exception error) when (error is ArgumentException || error is InvalidOperationException) { throw new FormatException("JSON inválido: " + error.Message); }
            object[] items;
            if (decoded is Dictionary<string, object> map && map.TryGetValue("questions", out var list) && list is object[] listed) items = listed;
            else if (decoded is object[] array) items = array;
            else if (decoded is Dictionary<string, object> one) items = new object[] { one };
            else throw new FormatException("JSON sem questões.");
            if (items.Length == 0) throw new FormatException("JSON sem questões.");
            return new XDocument(new XElement("quiz", items.Select((item, i) => JsonQuestion(item, i + 1))));
        }

        private static XElement JsonQuestion(object item, int number)
        {
            var where = "Questão " + number;
            if (!(item is Dictionary<string, object> q)) throw new FormatException(where + ": esperado um objeto JSON.");
            string Field(Dictionary<string, object> m, params string[] keys) {
                foreach (var key in keys) if (m.TryGetValue(key, out var v) && v != null) return Convert.ToString(v, System.Globalization.CultureInfo.InvariantCulture).Trim();
                return "";
            }
            var type = Field(q, "type"); if (type.Length == 0) type = "multichoice";
            if (type != "multichoice" && type != "truefalse")
                throw new FormatException(where + ": tipo \"" + type + "\" não é aceito colado em JSON; use o XML do Moodle.");
            var html = Field(q, "html", "questiontext");
            if (html.Length == 0) throw new FormatException(where + ": falta \"html\" (o enunciado).");
            if (!(q.TryGetValue("choices", out var raw) && raw is object[] rawChoices && rawChoices.Length >= 2))
                throw new FormatException(where + ": \"choices\" precisa de ao menos 2 alternativas.");
            var choices = new List<(string Text, bool Ok)>();
            foreach (var choice in rawChoices) {
                if (!(choice is Dictionary<string, object> c)) throw new FormatException(where + ": cada alternativa é um objeto com \"h\" e \"ok\".");
                var text = Field(c, "h", "html", "text");
                if (text.Length == 0) throw new FormatException(where + ": alternativa sem texto (\"h\").");
                choices.Add((text, c.TryGetValue("ok", out var ok) && ok is bool yes && yes));
            }
            var correct = choices.Count(c => c.Ok);
            if (correct == 0) throw new FormatException(where + ": marque a alternativa correta com \"ok\": true.");
            if (type == "truefalse" && (choices.Count != 2 || correct != 1)) throw new FormatException(where + ": verdadeiro/falso tem 2 alternativas e 1 correta.");
            var plain = Regex.Replace(System.Net.WebUtility.HtmlDecode(Regex.Replace(html, "<[^>]*>", " ")), @"\s+", " ").Trim();
            var name = Field(q, "name");
            if (name.Length == 0) name = plain.Length == 0 ? where : plain.Length <= 60 ? plain : plain.Substring(0, 57) + "...";
            var points = q.TryGetValue("points", out var p) || q.TryGetValue("defaultgrade", out p) ? p : null;
            var grade = points is int || points is decimal || points is double ? Convert.ToString(points, System.Globalization.CultureInfo.InvariantCulture) : "1";
            string Fraction(double value) => value == Math.Round(value) ? ((int)value).ToString() : value.ToString("F5", System.Globalization.CultureInfo.InvariantCulture);
            var question = new XElement("question", new XAttribute("type", type),
                new XElement("name", new XElement("text", name)),
                new XElement("questiontext", new XAttribute("format", "html"), new XElement("text", html)),
                new XElement("defaultgrade", grade));
            if (type == "multichoice") {
                question.Add(new XElement("single", correct == 1 ? "true" : "false"));
                question.Add(new XElement("shuffleanswers", "0"));
            }
            foreach (var (text, ok) in choices)
                question.Add(new XElement("answer", new XAttribute("fraction", ok ? Fraction(100.0 / correct) : "0"), new XAttribute("format", "html"), new XElement("text", text)));
            return question;
        }
        private sealed class MoodleEntry { public int Id { get; } public string Name { get; } public MoodleEntry(int id,string name) { Id=id; Name=name; } }
    }
}
