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
                    using (var reader = XmlReader.Create(picker.FileName, new XmlReaderSettings { DtdProcessing = DtdProcessing.Prohibit, XmlResolver = null })) document = XDocument.Load(reader);
                    if (document.Root == null || document.Root.Name.LocalName != "quiz") throw new FormatException("Selecione um XML de exportação Moodle com raiz quiz.");
                    var questions = document.Descendants("question").Where(q => (string)q.Attribute("type") != "category").ToList();
                    using (var chooser = new Form { Text = "Selecione as questões a inserir", Width=650, Height=480, StartPosition=FormStartPosition.CenterParent }) {
                        var list = new CheckedListBox { Dock=DockStyle.Fill, CheckOnClick=true };
                        foreach (var q in questions) list.Items.Add(((string)q.Element("name")?.Element("text") ?? "Questão") + " [" + (string)q.Attribute("type") + "]", true);
                        var insert = new Button { Text="Inserir questões selecionadas", Dock=DockStyle.Bottom, Height=40, DialogResult=DialogResult.OK };
                        var singleQuiz = new CheckBox { Text="Reunir as questões em um único slide de Quiz", Checked=true, Dock=DockStyle.Bottom, Height=32 };
                        chooser.Controls.Add(list); chooser.Controls.Add(singleQuiz); chooser.Controls.Add(insert);
                        if (chooser.ShowDialog(this) != DialogResult.OK) return;
                        var selected = list.CheckedIndices.Cast<int>().Select(i => questions[i]).ToList();
                        if (selected.Count == 0) throw new FormatException("Selecione ao menos uma questão.");
                        var groups = singleQuiz.Checked
                            ? new List<List<XElement>> { selected }
                            : selected.Select(q => new List<XElement> { q }).ToList();
                        foreach (var group in groups) {
                            var q = group[0];
                            InsertQuizSlide();
                            var entry = _shapePicker.SelectedItem as ShapeEntry;
                            if (entry == null) throw new Exception("Não foi possível criar o slide.");
                            var answers = q.Elements("answer").ToList();
                            var html = (string)q.Element("questiontext")?.Element("text") ?? "";
                            var text = System.Net.WebUtility.HtmlDecode(Regex.Replace(html,"<[^>]+>"," "));
                            var payload = new Dictionary<string,object> { ["schemaVersion"]=1, ["mode"]="local", ["type"]=(string)q.Attribute("type"), ["question"]=text, ["choices"]=answers.Select(a => (string)a.Element("text") ?? "").ToArray(), ["correctIndex"]=Math.Max(0, answers.FindIndex(a => (string)a.Attribute("fraction") == "100")), ["moodleXml"]=new XElement("quiz",new XElement(q)).ToString(), ["studentPassword"]=_studentPassword.Text, ["points"]=1, ["durationSeconds"]=30, ["showFeedback"]=true };
                            payload["moodleXml"] = new XElement("quiz", group.Select(item => new XElement(item))).ToString();
                            if (singleQuiz.Checked) { payload["question"] = System.IO.Path.GetFileNameWithoutExtension(picker.FileName); text = Convert.ToString(payload["question"]); }
                            entry.Shape.AlternativeText = Encode(payload, "");
                            entry.Shape.TextFrame.TextRange.Text = text;
                        }
                    }
                    RefreshShapes();
                } catch (Exception error) { MessageBox.Show(this,error.Message,"Importar XML",MessageBoxButtons.OK,MessageBoxIcon.Error); }
            }
        }
        private sealed class MoodleEntry { public int Id { get; } public string Name { get; } public MoodleEntry(int id,string name) { Id=id; Name=name; } }
    }
}
