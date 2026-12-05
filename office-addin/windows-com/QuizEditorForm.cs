using System;
using System.Collections.Generic;
using System.Drawing;
using System.Globalization;
using System.Linq;
using System.Net.Http;
using System.Text;
using System.Text.RegularExpressions;
using System.Web.Script.Serialization;
using System.Windows.Forms;

namespace LasecSlideFlow.PowerPointAddin
{
    internal sealed partial class QuizEditorForm : Form
    {
        private const string MarkerLine = "{QUIZ}";
        private static readonly Regex MarkerRegex = new Regex(@"^\s*\{QUIZ(?:\s*[:;|][^{}]*)?\}\s*$",
            RegexOptions.IgnoreCase | RegexOptions.Multiline | RegexOptions.Compiled);
        private static readonly Regex OptionRegex = new Regex(@"^\s*quiz_[a-z0-9_.-]+\s*=.*$",
            RegexOptions.IgnoreCase | RegexOptions.Multiline | RegexOptions.Compiled);
        private static readonly Regex DataRegex = new Regex(@"(?im)^\s*quiz_data\s*=\s*(?<data>[^\r\n]+)\s*$",
            RegexOptions.Compiled);

        private readonly dynamic _powerPoint;
        private readonly TextBox _serverUrl = new TextBox();
        private readonly Label _sessionState = new Label();
        private readonly ListBox _participants = new ListBox();
        private readonly ListBox _scores = new ListBox();
        private readonly TextBox _question = new TextBox();
        private readonly TextBox[] _choices = new TextBox[4];
        private readonly ComboBox _correct = new ComboBox();
        private readonly NumericUpDown _points = new NumericUpDown();
        private readonly NumericUpDown _duration = new NumericUpDown();
        private readonly CheckBox _feedback = new CheckBox();
        private readonly CheckBox _developerMode = new CheckBox();
        private readonly CheckBox _startOnFirst = new CheckBox();
        private readonly Label _selectedShape = new Label();
        private readonly ComboBox _shapePicker = new ComboBox();
        private readonly List<ShapeEntry> _shapes = new List<ShapeEntry>();
        private readonly HttpClient _http = new HttpClient { Timeout = TimeSpan.FromSeconds(15) };

        internal QuizEditorForm(object powerPoint)
        {
            _powerPoint = powerPoint;
            Text = "LasecSlideFlow | Configuração do Quiz";
            StartPosition = FormStartPosition.CenterParent;
            MinimumSize = new Size(640, 650);
            Size = new Size(760, 790);
            Font = new Font("Segoe UI", 9F);
            BackColor = Color.FromArgb(247, 248, 252);
            BuildInterface();
            RefreshShapes();
        }

        private void BuildInterface()
        {
            var tabs = new TabControl { Dock = DockStyle.Fill, Padding = new Point(14, 6) };
            var quizPage = new TabPage("Quiz") { BackColor = Color.White };
            var sessionPage = new TabPage("Sessão local") { BackColor = Color.White };
            tabs.TabPages.Add(quizPage);
            tabs.TabPages.Add(sessionPage);
            Controls.Add(tabs);

            var quiz = new TableLayoutPanel
            {
                Dock = DockStyle.Fill,
                Padding = new Padding(18),
                ColumnCount = 2,
                AutoScroll = true,
            };
            quiz.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 160));
            quiz.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
            quizPage.Controls.Add(quiz);
            AddHeader(quiz, "Quiz nesta apresentação");
            AddLabel(quiz, "Objeto do slide");
            _shapePicker.Dock = DockStyle.Fill;
            _shapePicker.DropDownStyle = ComboBoxStyle.DropDownList;
            _shapePicker.SelectedIndexChanged += (_, __) => LoadSelectedShape();
            quiz.Controls.Add(_shapePicker, 1, quiz.RowCount - 1);
            AddLabel(quiz, "Tipo de quest?o");
            _questionType.DropDownStyle = ComboBoxStyle.DropDownList;
            _questionType.Items.AddRange(new object[] { "multichoice", "truefalse", "shortanswer", "numerical", "essay" });
            _questionType.SelectedIndex = 0;
            AddControl(quiz, _questionType);
            AddLabel(quiz, "Enunciado");
            _question.Multiline = true;
            _question.Height = 70;
            _question.ScrollBars = ScrollBars.Vertical;
            AddControl(quiz, _question);

            for (var i = 0; i < _choices.Length; i++)
            {
                AddLabel(quiz, $"Alternativa {(char)('A' + i)}");
                _choices[i] = new TextBox { Dock = DockStyle.Fill };
                AddControl(quiz, _choices[i]);
            }

            AddLabel(quiz, "Resposta correta");
            _correct.DropDownStyle = ComboBoxStyle.DropDownList;
            _correct.Items.AddRange(new object[] { "A", "B", "C", "D" });
            _correct.SelectedIndex = 0;
            AddControl(quiz, _correct);
            AddLabel(quiz, "Pontos");
            _points.Minimum = 0;
            _points.Maximum = 100000;
            _points.Value = 1;
            AddControl(quiz, _points);
            AddLabel(quiz, "Tempo (segundos)");
            _duration.Minimum = 0;
            _duration.Maximum = 86400;
            _duration.Value = 30;
            AddControl(quiz, _duration);

            AddLabel(quiz, "Opções");
            var options = new FlowLayoutPanel { Dock = DockStyle.Fill, AutoSize = true, FlowDirection = FlowDirection.TopDown };
            _feedback.Text = "Exibir feedback ao responder";
            _feedback.Checked = true;
            _developerMode.Text = "Habilitar modo desenvolvedor";
            _startOnFirst.Text = "Iniciar tempo na primeira resposta";
            options.Controls.Add(_feedback);
            options.Controls.Add(_developerMode);
            options.Controls.Add(_startOnFirst);
            AddControl(quiz, options);

            AddLabel(quiz, "Armazenamento");
            _selectedShape.Text = "A configuração é guardada no texto alternativo do objeto PPTX.";
            _selectedShape.Dock = DockStyle.Fill;
            _selectedShape.ForeColor = Color.DimGray;
            AddControl(quiz, _selectedShape);

            var actions = new FlowLayoutPanel { Dock = DockStyle.Fill, AutoSize = true };
            var insertSlide = new Button { Text = "Inserir slide de Quiz", AutoSize = true };
            insertSlide.Click += (_, __) => InsertQuizSlide();
            var refresh = new Button { Text = "Atualizar objetos", AutoSize = true };
            refresh.Click += (_, __) => RefreshShapes();
            var remove = new Button { Text = "Remover Quiz", AutoSize = true };
            remove.Click += (_, __) => RemoveQuiz();
            var save = new Button { Text = "Salvar no PPTX", AutoSize = true, BackColor = Color.FromArgb(83, 76, 239), ForeColor = Color.White, FlatStyle = FlatStyle.Flat };
            save.Click += (_, __) => SaveQuiz();
            var close = new Button { Text = "Fechar", AutoSize = true };
            close.Click += (_, __) => Close();
            actions.Controls.Add(insertSlide);
            actions.Controls.Add(refresh);
            actions.Controls.Add(remove);
            actions.Controls.Add(save);
            actions.Controls.Add(close);
            AddControl(quiz, actions);

            BuildSourcesPage(tabs);
            BuildSessionPage(sessionPage);
        }

        private void BuildSessionPage(Control page)
        {
            var panel = new TableLayoutPanel
            {
                Dock = DockStyle.Fill,
                Padding = new Padding(20),
                ColumnCount = 1,
                AutoScroll = true,
            };
            panel.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            page.Controls.Add(panel);
            panel.Controls.Add(new Label
            {
                Text = "Conexão ao servidor local do professor",
                Font = new Font(Font, FontStyle.Bold),
                AutoSize = true,
                Padding = new Padding(0, 0, 0, 12),
            });
            _serverUrl.Text = "http://localhost:8080";
            _serverUrl.Dock = DockStyle.Top;
            panel.Controls.Add(_serverUrl);
            var actions = new FlowLayoutPanel { AutoSize = true, Dock = DockStyle.Top };
            var connect = new Button { Text = "Conectar", AutoSize = true };
            connect.Click += async (_, __) => await RefreshSession();
            var reset = new Button { Text = "Reiniciar sessão", AutoSize = true };
            reset.Click += async (_, __) => await ResetSession();
            actions.Controls.Add(connect);
            actions.Controls.Add(reset);
            panel.Controls.Add(actions);
            _sessionState.Text = "A edição do Quiz no PPTX funciona offline. A sessão só precisa do servidor local.";
            _sessionState.AutoSize = true;
            _sessionState.MaximumSize = new Size(660, 0);
            _sessionState.Padding = new Padding(0, 12, 0, 12);
            panel.Controls.Add(_sessionState);
            panel.Controls.Add(new Label { Text = "Participantes", AutoSize = true, Font = new Font(Font, FontStyle.Bold) });
            _participants.Dock = DockStyle.Top;
            _participants.Height = 180;
            panel.Controls.Add(_participants);
            panel.Controls.Add(new Label { Text = "Pontuação", AutoSize = true, Font = new Font(Font, FontStyle.Bold), Padding = new Padding(0, 12, 0, 0) });
            _scores.Dock = DockStyle.Top;
            _scores.Height = 150;
            panel.Controls.Add(_scores);
        }

        private void RefreshShapes()
        {
            _shapes.Clear();
            _shapePicker.Items.Clear();
            try
            {
                dynamic window = _powerPoint.ActiveWindow;
                dynamic slide = window.View.Slide;
                dynamic shapes = slide.Shapes;
                var selectedIds = new HashSet<int>();
                try
                {
                    dynamic range = window.Selection.ShapeRange;
                    for (var i = 1; i <= (int)range.Count; i++)
                    {
                        dynamic selected = range.Item(i);
                        selectedIds.Add((int)selected.Id);
                    }
                }
                catch { }

                for (var i = 1; i <= (int)shapes.Count; i++)
                {
                    dynamic shape = shapes.Item(i);
                    // The Quiz preview picture is generated; the marker lives on its own shape.
                    if (((string)shape.AlternativeText ?? "") == LazecSlideContent.QuizPreviewAlt) continue;
                    var entry = new ShapeEntry(shape, (int)shape.Id, (string)shape.Name,
                        selectedIds.Contains((int)shape.Id));
                    _shapes.Add(entry);
                    _shapePicker.Items.Add(entry);
                }

                var selectedEntry = _shapes.FirstOrDefault(item => item.Selected)
                    ?? _shapes.FirstOrDefault(item => HasMarker((string)item.Shape.AlternativeText ?? ""))
                    ?? _shapes.FirstOrDefault();
                if (selectedEntry != null) _shapePicker.SelectedItem = selectedEntry;
                _selectedShape.Text = _shapes.Count == 0
                    ? "Este slide não tem objetos. Insira uma forma ou caixa de texto no PowerPoint."
                    : $"{_shapes.Count} objeto(s) encontrado(s). O marcador fica invisível no slide e viaja no arquivo PPTX.";
            }
            catch (Exception error)
            {
                _selectedShape.Text = "Abra uma apresentação e selecione um slide para configurar o Quiz. " + error.Message;
            }
        }

        internal void InsertQuizSlide()
        {
            try
            {
                dynamic window = _powerPoint.ActiveWindow;
                dynamic activeSlide = window.View.Slide;
                dynamic presentation = _powerPoint.ActivePresentation;
                var index = (int)activeSlide.SlideIndex + 1;
                dynamic slide = presentation.Slides.Add(index, 12); // ppLayoutBlank
                dynamic shape = slide.Shapes.AddTextbox(1, 50, 60, 850, 560);
                shape.Name = "LasecSlideFlow Quiz";
                shape.AlternativeText = Encode(new Dictionary<string, object> {
                    ["schemaVersion"] = 1, ["type"] = "multichoice", ["mode"] = "local",
                    ["question"] = "", ["choices"] = new string[] { "", "", "", "" },
                    ["durationSeconds"] = 30,
                    ["startOnFirstResponse"] = true,
                }, "");
                shape.TextFrame.TextRange.Text = "Novo Quiz\r\n\r\nConfigure a pergunta pela aba LasecFlow.";
                shape.TextFrame.TextRange.Font.Size = 28;
                LazecSlideContent.RefreshQuizPreview(presentation, slide, (string)shape.AlternativeText);
                window.View.GotoSlide(index);
                RefreshShapes();
                _selectedShape.Text = "Slide de Quiz inserido nesta posi\u00e7\u00e3o. Configure a pergunta e salve no PPTX.";
            }
            catch (Exception error)
            {
                MessageBox.Show("N\u00e3o foi poss\u00edvel inserir o slide de Quiz: " + error.Message,
                    "LasecSlideFlow", MessageBoxButtons.OK, MessageBoxIcon.Error);
            }
        }

        private void LoadSelectedShape()
        {
            var entry = _shapePicker.SelectedItem as ShapeEntry;
            if (entry == null) return;
            try
            {
                var description = (string)entry.Shape.AlternativeText ?? "";
                var payload = Decode(description);
                _sourcePayload = payload;
                _questionType.SelectedItem = GetString(payload, "type", "multichoice");
                var readOnly = payload.ContainsKey("moodleXml") || GetString(payload,"mode") == "moodle";
                _question.ReadOnly = readOnly;
                _questionType.Enabled = !readOnly;
                foreach (var choice in _choices) choice.ReadOnly = readOnly;
                _question.Text = GetString(payload, "question");
                var choices = payload.ContainsKey("choices") ? payload["choices"] as object[] : null;
                for (var i = 0; i < _choices.Length; i++)
                    _choices[i].Text = choices != null && i < choices.Length ? Convert.ToString(choices[i]) : "";
                _correct.SelectedIndex = ClampInt(GetInt(payload, "correctIndex", 0), 0, 3);
                _points.Value = ClampDecimal(GetInt(payload, "points", 1), 0, 100000);
                _duration.Value = ClampDecimal(GetInt(payload, "durationSeconds", 30), 0, 86400);
                _feedback.Checked = GetBool(payload, "showFeedback", true);
                _developerMode.Checked = GetBool(payload, "developerMode", false);
                _startOnFirst.Checked = GetBool(payload, "startOnFirstResponse", false);
                _selectedShape.Text = HasMarker(description)
                    ? $"Quiz carregado de: {entry.Name}"
                    : $"Sem Quiz configurado em: {entry.Name}";
            }
            catch (Exception error)
            {
                _selectedShape.Text = "Não foi possível ler os dados deste objeto: " + error.Message;
            }
        }

        private void SaveQuiz()
        {
            var entry = _shapePicker.SelectedItem as ShapeEntry;
            if (entry == null)
            {
                MessageBox.Show("Insira ou selecione um objeto no slide antes de salvar o Quiz.",
                    "LasecSlideFlow", MessageBoxButtons.OK, MessageBoxIcon.Information);
                return;
            }
            if (GetString(_sourcePayload, "mode") == "moodle" || _sourcePayload.ContainsKey("moodleXml"))
            {
                MessageBox.Show("Esta quest?o usa dados importados ou um v?nculo Moodle. Para preservar o tipo e as respostas, edite a origem e importe novamente.", "LasecSlideFlow");
                return;
            }
            if (string.IsNullOrWhiteSpace(_question.Text))
            {
                MessageBox.Show("Escreva o enunciado do Quiz.", "LasecSlideFlow",
                    MessageBoxButtons.OK, MessageBoxIcon.Information);
                return;
            }
            if ((_questionType.SelectedItem as string == "multichoice" || _questionType.SelectedItem as string == "truefalse") && _choices.Count(choice => !string.IsNullOrWhiteSpace(choice.Text)) < 2)
            {
                MessageBox.Show("Preencha ao menos duas alternativas.", "LasecSlideFlow",
                    MessageBoxButtons.OK, MessageBoxIcon.Information);
                return;
            }

            var quiz = new Dictionary<string, object>(_sourcePayload)
            {
                ["schemaVersion"] = 1,
                ["type"] = _questionType.SelectedItem as string ?? "multichoice",
                ["mode"] = "local",
                ["question"] = _question.Text.Trim(),
                ["choices"] = _choices.Select(choice => choice.Text.Trim()).ToArray(),
                ["correctIndex"] = _correct.SelectedIndex < 0 ? 0 : _correct.SelectedIndex,
                ["points"] = Decimal.ToInt32(_points.Value),
                ["showFeedback"] = _feedback.Checked,
                ["durationSeconds"] = Decimal.ToInt32(_duration.Value),
                ["developerMode"] = _developerMode.Checked,
                ["startOnFirstResponse"] = _startOnFirst.Checked,
            };

            try
            {
                var description = (string)entry.Shape.AlternativeText ?? "";
                entry.Shape.AlternativeText = Encode(quiz, description);
                var visible = new StringBuilder(_question.Text.Trim());
                for (var i = 0; i < _choices.Length; i++)
                {
                    if (string.IsNullOrWhiteSpace(_choices[i].Text)) continue;
                    visible.Append("\r\n\r\n").Append((char)('A' + i)).Append(". ").Append(_choices[i].Text.Trim());
                }
                if ((int)entry.Shape.HasTextFrame != 0) entry.Shape.TextFrame.TextRange.Text = visible.ToString();
                LazecSlideContent.RefreshQuizPreview(_powerPoint.ActivePresentation, entry.Shape.Parent, (string)entry.Shape.AlternativeText);
                _selectedShape.Text = $"Quiz salvo no PPTX: {entry.Name}";
            }
            catch (Exception error)
            {
                MessageBox.Show("Não foi possível salvar no objeto: " + error.Message,
                    "LasecSlideFlow", MessageBoxButtons.OK, MessageBoxIcon.Error);
            }
        }

        private void RemoveQuiz()
        {
            var entry = _shapePicker.SelectedItem as ShapeEntry;
            if (entry == null) return;
            try
            {
                var description = (string)entry.Shape.AlternativeText ?? "";
                if (!HasMarker(description))
                {
                    MessageBox.Show("O objeto selecionado não tem Quiz configurado.", "LasecSlideFlow",
                        MessageBoxButtons.OK, MessageBoxIcon.Information);
                    return;
                }
                entry.Shape.AlternativeText = RemoveMarker(description);
                LazecSlideContent.RemoveQuizPreview(entry.Shape.Parent);
                _question.Clear();
                foreach (var choice in _choices) choice.Clear();
                _correct.SelectedIndex = 0;
                _points.Value = 1;
                _duration.Value = 30;
                _feedback.Checked = true;
                _developerMode.Checked = false;
                _startOnFirst.Checked = false;
                _selectedShape.Text = $"Quiz removido: {entry.Name}";
            }
            catch (Exception error)
            {
                MessageBox.Show("Não foi possível remover a configuração: " + error.Message,
                    "LasecSlideFlow", MessageBoxButtons.OK, MessageBoxIcon.Error);
            }
        }

        private async System.Threading.Tasks.Task RefreshSession()
        {
            var baseUrl = _serverUrl.Text.Trim().TrimEnd('/');
            try
            {
                var health = Deserialize(await _http.GetStringAsync(baseUrl + "/api/health"));
                var state = Deserialize(await _http.GetStringAsync(baseUrl + "/api/state"));
                var students = Deserialize(await _http.GetStringAsync(baseUrl + "/api/students"));
                var scores = Deserialize(await _http.GetStringAsync(baseUrl + "/api/scores"));
                var names = students.ContainsKey("students") ? students["students"] as object[] : null;
                var ranking = scores.ContainsKey("scores") ? scores["scores"] as object[] : null;
                _participants.Items.Clear();
                if (names != null) foreach (var name in names) _participants.Items.Add(Convert.ToString(name));
                _scores.Items.Clear();
                if (ranking != null)
                {
                    foreach (var item in ranking.OfType<Dictionary<string, object>>())
                        _scores.Items.Add(GetString(item, "studentName", "Participante") + ": " + GetString(item, "score", "0") + " pontos");
                }
                _sessionState.Text = "Servidor local conectado. " + GetString(state, "quizTitle", "Sessão local") +
                    $" | status: {GetString(state, "status", "indisponível")}";
            }
            catch (Exception error)
            {
                _sessionState.Text = "Não conectado ao servidor local. Abra LasecSlideFlow Desktop durante a apresentação. " + error.Message;
            }
        }

        private async System.Threading.Tasks.Task ResetSession()
        {
            try
            {
                var baseUrl = _serverUrl.Text.Trim().TrimEnd('/');
                using (var response = await _http.PostAsync(baseUrl + "/api/reset",
                    new StringContent("{}", Encoding.UTF8, "application/json")))
                    response.EnsureSuccessStatusCode();
                await RefreshSession();
            }
            catch (Exception error)
            {
                _sessionState.Text = "Não foi possível reiniciar a sessão local: " + error.Message;
            }
        }

        private static void AddHeader(TableLayoutPanel panel, string text)
        {
            panel.RowCount++;
            panel.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            panel.Controls.Add(new Label { Text = text, Font = new Font("Segoe UI", 13F, FontStyle.Bold), AutoSize = true, Padding = new Padding(0, 2, 0, 12) }, 0, panel.RowCount - 1);
            panel.SetColumnSpan(panel.GetControlFromPosition(0, panel.RowCount - 1), 2);
        }

        private static void AddLabel(TableLayoutPanel panel, string text)
        {
            var row = panel.RowCount++;
            panel.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            panel.Controls.Add(new Label { Text = text, AutoSize = true, Anchor = AnchorStyles.Left, Padding = new Padding(0, 7, 8, 7) }, 0, row);
        }

        private static void AddControl(TableLayoutPanel panel, Control control)
        {
            var row = panel.RowCount - 1;
            control.Margin = new Padding(3, 4, 3, 8);
            panel.Controls.Add(control, 1, row);
        }

        private static string Encode(Dictionary<string, object> quiz, string existing)
        {
            var json = new JavaScriptSerializer().Serialize(quiz);
            var base64 = Convert.ToBase64String(Encoding.UTF8.GetBytes(json)).TrimEnd('=').Replace('+', '-').Replace('/', '_');
            var accessible = RemoveMarker(existing);
            var marker = MarkerLine + "\nquiz_data=" + base64;
            return string.IsNullOrWhiteSpace(accessible) ? marker : accessible + "\n" + marker;
        }

        private static Dictionary<string, object> Decode(string description)
        {
            var match = DataRegex.Match(description ?? "");
            if (!match.Success) return new Dictionary<string, object>();
            var value = match.Groups["data"].Value.Replace('-', '+').Replace('_', '/');
            value = value.PadRight((value.Length + 3) / 4 * 4, '=');
            var json = Encoding.UTF8.GetString(Convert.FromBase64String(value));
            return Deserialize(json);
        }

        private static Dictionary<string, object> Deserialize(string json) =>
            new JavaScriptSerializer().Deserialize<Dictionary<string, object>>(json) ?? new Dictionary<string, object>();

        private static bool HasMarker(string text) => MarkerRegex.IsMatch(text ?? "") || OptionRegex.IsMatch(text ?? "");

        private static string RemoveMarker(string text)
        {
            var value = MarkerRegex.Replace(text ?? "", "");
            value = OptionRegex.Replace(value, "");
            return Regex.Replace(value, @"\n{3,}", "\n\n").Trim();
        }

        private static string GetString(Dictionary<string, object> values, string key, string fallback = "") =>
            values.ContainsKey(key) ? Convert.ToString(values[key], CultureInfo.InvariantCulture) ?? fallback : fallback;

        private static int GetInt(Dictionary<string, object> values, string key, int fallback) =>
            values.ContainsKey(key) && int.TryParse(Convert.ToString(values[key], CultureInfo.InvariantCulture), out var result) ? result : fallback;

        private static bool GetBool(Dictionary<string, object> values, string key, bool fallback) =>
            values.ContainsKey(key) && bool.TryParse(Convert.ToString(values[key], CultureInfo.InvariantCulture), out var result) ? result : fallback;

        private static int ClampInt(int value, int min, int max) => Math.Max(min, Math.Min(max, value));
        private static decimal ClampDecimal(int value, int min, int max) => Math.Max(min, Math.Min(max, value));

        private sealed class ShapeEntry
        {
            internal readonly dynamic Shape;
            internal readonly int Id;
            internal readonly bool Selected;
            internal readonly string Name;

            internal ShapeEntry(object shape, int id, string name, bool selected)
            {
                Shape = shape;
                Id = id;
                Name = name;
                Selected = selected;
            }

            public override string ToString() => Name + (Selected ? " (selecionado)" : "");
        }
    }
}
