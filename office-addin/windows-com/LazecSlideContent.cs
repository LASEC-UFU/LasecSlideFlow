using System;
using System.Collections;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Drawing.Text;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Web.Script.Serialization;
using System.Xml.Linq;

namespace LasecSlideFlow.PowerPointAddin
{
    /// <summary>
    /// Interactive slide content stored in the PPTX exactly as LasecSlideFlow
    /// writes it: one Activity per slide in the Lazec metadata custom XML part
    /// (single source of truth), web packages in their own custom XML part,
    /// and a native picture on the slide as fallback for viewers without the
    /// add-in. Used by the ribbon (insert) and by the slide host (Python edits).
    /// </summary>
    internal static class LazecSlideContent
    {
        internal const string MetadataNamespace = "urn:lazec:presentation-metadata:v1";
        internal const string DashboardNamespace = "urn:lazec:dashboard-package:v1";
        internal const string PythonMarker = "LazecPythonPreview:";
        internal const string DashboardMarker = "LazecDashboardPreview:";
        /// <summary>Alt text of the Quiz slide picture (same as LasecSlideFlow writes).</summary>
        internal const string QuizPreviewAlt = "LazecQuizPreview";
        internal const string SimulationSuspended =
            "A simulação do LasecSimul está desativada nesta versão do LasecSlideFlow.";

        internal const string StarterPythonCode =
            "# Python interativo: edite o código e clique em Executar.\n" +
            "import math\n\n" +
            "for n in range(1, 6):\n" +
            "    print(n, math.factorial(n))\n";

        private static JavaScriptSerializer Json() =>
            new JavaScriptSerializer { MaxJsonLength = 64 * 1024 * 1024 };

        // ---- metadata part --------------------------------------------------

        internal static Dictionary<string, object> LoadMetadata(dynamic presentation, out dynamic part)
        {
            part = null;
            dynamic parts = presentation.CustomXMLParts;
            for (int i = 1; i <= (int)parts.Count; i++)
            {
                dynamic candidate = parts.Item(i);
                XElement root;
                try { root = XDocument.Parse((string)candidate.XML).Root; } catch { continue; }
                if (root == null || root.Name != XName.Get("presentationMetadata", MetadataNamespace)) continue;
                if ((string)root.Attribute("encoding") != "base64") continue;
                part = candidate;
                string text = Encoding.UTF8.GetString(Convert.FromBase64String(root.Value.Trim()));
                return Json().Deserialize<Dictionary<string, object>>(text);
            }
            return new Dictionary<string, object>
            {
                ["format"] = "lazec-presentation-metadata",
                ["formatVersion"] = 1,
                ["metadataStore"] = new Dictionary<string, object>
                {
                    ["schemaVersion"] = 1,
                    ["presentationId"] = "ppt-" + Guid.NewGuid().ToString("N"),
                    ["settings"] = new Dictionary<string, object>(),
                    ["activities"] = new ArrayList(),
                },
                ["slideIds"] = new Dictionary<string, object>(),
            };
        }

        internal static void SaveMetadata(dynamic presentation, dynamic previousPart, Dictionary<string, object> envelope)
        {
            string json = Json().Serialize(envelope);
            string xml = "<lz:presentationMetadata xmlns:lz=\"" + MetadataNamespace + "\" encoding=\"base64\">" +
                         Convert.ToBase64String(Encoding.UTF8.GetBytes(json)) + "</lz:presentationMetadata>";
            // LasecSlideFlow rejects duplicate metadata parts: replace, never add twice.
            if (previousPart != null) previousPart.Delete();
            presentation.CustomXMLParts.Add(xml);
        }

        internal static ArrayList Activities(Dictionary<string, object> envelope)
        {
            var store = (Dictionary<string, object>)envelope["metadataStore"];
            if (!(store["activities"] is ArrayList list))
            {
                list = new ArrayList((ICollection)(store["activities"] ?? new object[0]));
                store["activities"] = list;
            }
            return list;
        }

        internal static Dictionary<string, object> FindActivity(Dictionary<string, object> envelope, string id) =>
            Activities(envelope).OfType<Dictionary<string, object>>()
                .FirstOrDefault(a => Equals(a["id"], id));

        internal static string StableSlideId(Dictionary<string, object> envelope, int nativeSlideId)
        {
            var map = (Dictionary<string, object>)envelope["slideIds"];
            string key = nativeSlideId.ToString();
            if (map.TryGetValue(key, out object existing) && existing is string text && text.Length > 0) return text;
            string id = "ppt-slide-" + Guid.NewGuid().ToString("N").Substring(0, 12);
            map[key] = id;
            return id;
        }

        internal static string MarkerActivityId(string marker, string prefix)
        {
            if (string.IsNullOrEmpty(marker) || !marker.StartsWith(prefix, StringComparison.Ordinal)) return null;
            string rest = marker.Substring(prefix.Length);
            int end = rest.IndexOf(':');
            string id = end < 0 ? rest : rest.Substring(0, end);
            return id.Length == 0 ? null : id;
        }

        // ---- insert ---------------------------------------------------------

        private static dynamic NewSlideAfterCurrent(dynamic application)
        {
            dynamic presentation = application.ActivePresentation;
            int index = (int)presentation.Slides.Count + 1;
            try { index = (int)application.ActiveWindow.View.Slide.SlideIndex + 1; } catch { }
            dynamic slide = presentation.Slides.Add(index, 12); // ppLayoutBlank
            try { application.ActiveWindow.View.GotoSlide(index); } catch { }
            return slide;
        }

        private static dynamic AddFittedPicture(dynamic presentation, dynamic slide, string pngPath, int pixelWidth, int pixelHeight)
        {
            float slideWidth = (float)presentation.PageSetup.SlideWidth;
            float slideHeight = (float)presentation.PageSetup.SlideHeight;
            float aspect = (float)pixelWidth / pixelHeight;
            float width = slideWidth, height = slideWidth / aspect;
            if (height > slideHeight) { height = slideHeight; width = slideHeight * aspect; }
            return slide.Shapes.AddPicture(pngPath, 0, -1,
                (slideWidth - width) / 2, (slideHeight - height) / 2, width, height);
        }

        /// <summary>Inserts a new Python slide after the selected one.</summary>
        internal static string InsertPythonSlide(dynamic application, string code = null)
        {
            code = code ?? StarterPythonCode;
            dynamic presentation = application.ActivePresentation;
            var envelope = LoadMetadata(presentation, out dynamic part);
            dynamic slide = NewSlideAfterCurrent(application);
            string slideId = StableSlideId(envelope, (int)slide.SlideID);
            string activityId = "ppt-python-" + Guid.NewGuid().ToString("N").Substring(0, 12);
            Activities(envelope).Add(new Dictionary<string, object>
            {
                ["id"] = activityId,
                ["slideId"] = slideId,
                ["type"] = "python",
                ["schemaVersion"] = 1,
                ["data"] = new Dictionary<string, object>
                {
                    ["code"] = code,
                    ["runtimePreference"] = "auto",
                    ["dependencies"] = new ArrayList(),
                    ["timeoutSeconds"] = 30,
                },
            });
            string png = RenderPythonPreview(code);
            try
            {
                dynamic picture = AddFittedPicture(presentation, slide, png, 1280, 720);
                picture.AlternativeText = PythonMarker + activityId + ":Python";
                picture.Name = "Lazec Python " + activityId;
            }
            finally { TryDelete(png); }
            SaveMetadata(presentation, part, envelope);
            return activityId;
        }

        /// <summary>Inserts a new slide running a .lazecdashboard web package
        /// (HTML/JS/CSS or Flutter Web WASM).</summary>
        /// <summary>Result of packing a web project with LasecSlideFlow.exe.</summary>
        internal sealed class WebPackResult
        {
            public byte[] Package;
            public byte[] Preview;
            public string PackageId;
            public string Name;
            public List<string> Errors = new List<string>();
            public List<string> Warnings = new List<string>();
            public bool Ok => Package != null;
        }

        /// <summary>Path of LasecSlideFlow.exe: LASEC_SLIDE_FLOW_EXECUTABLE or
        /// the one installed by the MSI next to the add-in.</summary>
        internal static string SlideFlowExecutable()
        {
            string assembly = Path.GetDirectoryName(typeof(LazecSlideContent).Assembly.Location);
            string configured = Environment.GetEnvironmentVariable("LASEC_SLIDE_FLOW_EXECUTABLE");
            string executable = String.IsNullOrWhiteSpace(configured)
                ? Path.GetFullPath(Path.Combine(assembly, "..", "..", "LasecSlideFlow.exe"))
                : Path.GetFullPath(configured.Trim());
            if (!File.Exists(executable)) throw new FileNotFoundException("Instale o MSI completo do LasecSlideFlow.", executable);
            return executable;
        }

        /// <summary>Packs a web project (its index.html or folder, a .zip or a
        /// .lazecdashboard) with the same packer and checks as the app, in a
        /// separate LasecSlideFlow process with no window. Only files are read:
        /// nothing from the project runs, here or there.</summary>
        internal static WebPackResult PackWebProject(string projectPath)
        {
            string work = Path.Combine(Path.GetTempPath(), "lazec-web-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(work);
            try
            {
                string output = Path.Combine(work, "project.lazecdashboard");
                string report = Path.Combine(work, "report.json");
                string executable = SlideFlowExecutable();
                using (var process = System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(executable,
                    "--pack-dashboard " + Quote(projectPath) + " --pack-output " + Quote(output) + " --pack-report " + Quote(report))
                { WorkingDirectory = Path.GetDirectoryName(executable), UseShellExecute = false, CreateNoWindow = true }))
                {
                    if (!process.WaitForExit(180000))
                    {
                        try { process.Kill(); } catch { }
                        throw new TimeoutException("O LasecSlideFlow não terminou de preparar o projeto em 3 minutos.");
                    }
                }
                if (!File.Exists(report)) throw new InvalidOperationException("O LasecSlideFlow não gerou o relatório do projeto.");
                var json = Json().Deserialize<Dictionary<string, object>>(File.ReadAllText(report, Encoding.UTF8));
                var result = new WebPackResult();
                result.Errors.AddRange(Issues(json, "errors"));
                result.Warnings.AddRange(Issues(json, "warnings"));
                if (json.TryGetValue("ok", out object ok) && ok is bool done && done)
                {
                    if (json.TryGetValue("mode", out object mode) && (mode as string) == "lasecsimul-core")
                        throw new InvalidOperationException(SimulationSuspended);
                    result.PackageId = json["packageId"] as string;
                    result.Name = json["name"] as string;
                    result.Package = File.ReadAllBytes(output);
                    result.Preview = File.ReadAllBytes(output + ".preview.png");
                }
                return result;
            }
            finally
            {
                try { Directory.Delete(work, true); } catch { }
            }
        }

        private static string Quote(string value) => "\"" + value.Replace("\"", "") + "\"";

        private static IEnumerable<string> Issues(Dictionary<string, object> json, string key)
        {
            if (!json.TryGetValue(key, out object list) || !(list is IEnumerable items)) yield break;
            foreach (object item in items)
            {
                if (item is Dictionary<string, object> issue)
                    yield return (issue.TryGetValue("path", out object path) ? path + ": " : "") +
                        (issue.TryGetValue("message", out object message) ? message : "");
            }
        }

        /// <summary>Packs [projectPath] and inserts it; errors throw. Used by
        /// the probe; the ribbon button shows errors and warnings first.</summary>
        internal static string InsertWebSlide(dynamic application, string projectPath)
        {
            var packed = PackWebProject(projectPath);
            if (!packed.Ok) throw new InvalidDataException(String.Join(Environment.NewLine, packed.Errors));
            return InsertWebSlide(application, packed);
        }

        internal static string InsertWebSlide(dynamic application, WebPackResult packed)
        {
            byte[] bytes = packed.Package;
            string hash = Sha256(bytes);
            string packageId = packed.PackageId, name = packed.Name;
            byte[] preview = packed.Preview;
            dynamic presentation = application.ActivePresentation;
            var envelope = LoadMetadata(presentation, out dynamic part);
            if (!HasDashboardPart(presentation, hash))
            {
                presentation.CustomXMLParts.Add(
                    "<lz:dashboardPackage xmlns:lz=\"" + DashboardNamespace + "\" packageId=\"" +
                    System.Security.SecurityElement.Escape(packageId) + "\" sha256=\"" + hash +
                    "\"><lz:archive encoding=\"base64\">" + Convert.ToBase64String(bytes) +
                    "</lz:archive></lz:dashboardPackage>");
            }
            dynamic slide = NewSlideAfterCurrent(application);
            string slideId = StableSlideId(envelope, (int)slide.SlideID);
            string activityId = "ppt-web-" + Guid.NewGuid().ToString("N").Substring(0, 12);
            Activities(envelope).Add(new Dictionary<string, object>
            {
                ["id"] = activityId,
                ["slideId"] = slideId,
                ["type"] = "dashboard",
                ["schemaVersion"] = 1,
                ["data"] = new Dictionary<string, object>
                {
                    ["packageId"] = packageId,
                    ["sha256"] = hash,
                    ["displayMode"] = "inline",
                    ["initialState"] = new Dictionary<string, object>(),
                },
            });
            string png = Path.Combine(Path.GetTempPath(), "lazec-web-preview-" + Guid.NewGuid().ToString("N") + ".png");
            File.WriteAllBytes(png, preview);
            try
            {
                int w, h;
                using (var image = Image.FromFile(png)) { w = image.Width; h = image.Height; }
                dynamic picture = AddFittedPicture(presentation, slide, png, w, h);
                picture.AlternativeText = DashboardMarker + activityId + ":" + name;
                picture.Name = "Lazec Web " + activityId;
            }
            finally { TryDelete(png); }
            SaveMetadata(presentation, part, envelope);
            return activityId;
        }

        internal static bool HasDashboardPart(dynamic presentation, string hash)
        {
            dynamic parts = presentation.CustomXMLParts;
            for (int i = 1; i <= (int)parts.Count; i++)
            {
                try
                {
                    var root = XDocument.Parse((string)parts.Item(i).XML).Root;
                    if (root != null && root.Name == XName.Get("dashboardPackage", DashboardNamespace) &&
                        (string)root.Attribute("sha256") == hash) return true;
                }
                catch { }
            }
            return false;
        }

        // ---- Python edits from the slide host -------------------------------

        /// <summary>Stores code edited in the slide host in its Activity and
        /// refreshes the native preview picture on the slide.</summary>
        internal static void UpdatePythonCode(dynamic presentation, int nativeSlideId, string activityId, string code)
        {
            var envelope = LoadMetadata(presentation, out dynamic part);
            var activity = FindActivity(envelope, activityId);
            if (activity == null || !Equals(activity["type"], "python")) return;
            var data = (Dictionary<string, object>)activity["data"];
            if (Equals(data["code"], code)) return;
            data["code"] = code;
            SaveMetadata(presentation, part, envelope);

            dynamic slide = presentation.Slides.FindBySlideID(nativeSlideId);
            for (int i = (int)slide.Shapes.Count; i >= 1; i--)
            {
                dynamic shape = slide.Shapes.Item(i);
                string marker = (string)shape.AlternativeText ?? "";
                if (MarkerActivityId(marker, PythonMarker) != activityId) continue;
                string png = RenderPythonPreview(code);
                try
                {
                    float left = (float)shape.Left, top = (float)shape.Top, width = (float)shape.Width, height = (float)shape.Height;
                    int z = (int)shape.ZOrderPosition;
                    string name = (string)shape.Name;
                    shape.Delete();
                    dynamic picture = slide.Shapes.AddPicture(png, 0, -1, left, top, width, height);
                    picture.AlternativeText = marker;
                    picture.Name = name;
                    while ((int)picture.ZOrderPosition > z) picture.ZOrder(3); // msoSendBackward
                }
                finally { TryDelete(png); }
                break;
            }
        }

        // ---- Quiz preview ---------------------------------------------------

        private static readonly System.Text.RegularExpressions.Regex QuizDataRegex =
            new System.Text.RegularExpressions.Regex(@"(?im)^\s*quiz_data\s*=\s*(?<data>[^\r\n]+)\s*$");

        /// <summary>Reads the Quiz JSON from a {QUIZ} marker (empty when absent or invalid).</summary>
        internal static Dictionary<string, object> DecodeQuiz(string marker)
        {
            try
            {
                var match = QuizDataRegex.Match(marker ?? "");
                if (!match.Success) return new Dictionary<string, object>();
                string value = match.Groups["data"].Value.Trim().Replace('-', '+').Replace('_', '/');
                value = value.PadRight((value.Length + 3) / 4 * 4, '=');
                string json = Encoding.UTF8.GetString(Convert.FromBase64String(value));
                return Json().Deserialize<Dictionary<string, object>>(json) ?? new Dictionary<string, object>();
            }
            catch (Exception) { return new Dictionary<string, object>(); }
        }

        internal static bool HasQuizPreview(dynamic slide)
        {
            for (int i = 1; i <= (int)slide.Shapes.Count; i++)
                if (((string)slide.Shapes.Item(i).AlternativeText ?? "") == QuizPreviewAlt) return true;
            return false;
        }

        /// <summary>
        /// Puts an answer-safe picture of the Quiz over the whole slide (or
        /// replaces the existing one), like LasecSlideFlow's Quiz preview. The
        /// {QUIZ} marker stays on its own shape; the picture is only what
        /// viewers without the add-in (and the thumbnails) show.
        /// </summary>
        internal static void RefreshQuizPreview(dynamic presentation, dynamic slide, string marker)
        {
            string png = RenderQuizPreview(DecodeQuiz(marker));
            try
            {
                for (int i = (int)slide.Shapes.Count; i >= 1; i--)
                {
                    dynamic shape = slide.Shapes.Item(i);
                    if (((string)shape.AlternativeText ?? "") == QuizPreviewAlt) shape.Delete();
                }
                float width = (float)presentation.PageSetup.SlideWidth;
                float height = (float)presentation.PageSetup.SlideHeight;
                dynamic picture = slide.Shapes.AddPicture(png, 0, -1, 0f, 0f, width, height);
                picture.AlternativeText = QuizPreviewAlt;
                picture.Name = "LasecSlideFlow Quiz (prévia)";
            }
            finally { TryDelete(png); }
        }

        internal static void RemoveQuizPreview(dynamic slide)
        {
            for (int i = (int)slide.Shapes.Count; i >= 1; i--)
            {
                dynamic shape = slide.Shapes.Item(i);
                if (((string)shape.AlternativeText ?? "") == QuizPreviewAlt) shape.Delete();
            }
        }

        /// <summary>
        /// Same card as LasecSlideFlow's QuizPreviewRenderer: question and
        /// choices, never the correct answer, credentials or Moodle details.
        /// </summary>
        internal static string RenderQuizPreview(Dictionary<string, object> quiz)
        {
            string question = quiz.TryGetValue("question", out object q) ? Convert.ToString(q)?.Trim() ?? "" : "";
            var choices = new List<string>();
            if (quiz.TryGetValue("choices", out object c) && c is IEnumerable list && !(c is string))
                foreach (object choice in list) choices.Add(Convert.ToString(choice)?.Trim() ?? "");
            if (choices.Count > 6) choices = choices.Take(6).ToList();
            while (choices.Count < 4) choices.Add("");
            if (question.Length == 0) question = "Novo Quiz: configure a pergunta pela aba LasecFlow.";

            string path = Path.Combine(Path.GetTempPath(), "lazec-quiz-preview-" + Guid.NewGuid().ToString("N") + ".png");
            using (var bitmap = new Bitmap(1280, 720))
            using (var g = Graphics.FromImage(bitmap))
            {
                g.SmoothingMode = SmoothingMode.AntiAlias;
                g.TextRenderingHint = TextRenderingHint.ClearTypeGridFit;
                g.Clear(Color.FromArgb(16, 11, 41));
                using (var panel = new SolidBrush(Color.FromArgb(27, 21, 59))) g.FillRectangle(panel, 34, 30, 1211, 659);
                using (var accent = new SolidBrush(Color.FromArgb(111, 92, 246))) g.FillRectangle(accent, 34, 30, 1211, 12);
                using (var small = new Font("Segoe UI", 22, FontStyle.Bold, GraphicsUnit.Pixel))
                using (var lilac = new SolidBrush(Color.FromArgb(184, 173, 255)))
                    g.DrawString("LASEC FLOW  /  QUIZ", small, lilac, 76, 72);
                var trim = new StringFormat { Trimming = StringTrimming.EllipsisWord };
                using (var title = new Font("Segoe UI", 40, FontStyle.Bold, GraphicsUnit.Pixel))
                using (var white = new SolidBrush(Color.White))
                    g.DrawString(question, title, white, new RectangleF(76, 120, 1128, 250), trim);
                int count = choices.Count;
                using (var card = new SolidBrush(Color.FromArgb(43, 36, 82)))
                using (var border = new Pen(Color.FromArgb(91, 80, 143), 2))
                using (var accent = new SolidBrush(Color.FromArgb(111, 92, 246)))
                using (var letterFont = new Font("Segoe UI", 22, FontStyle.Bold, GraphicsUnit.Pixel))
                using (var choiceFont = new Font("Segoe UI", 22, GraphicsUnit.Pixel))
                using (var text = new SolidBrush(Color.FromArgb(245, 243, 255)))
                using (var white = new SolidBrush(Color.White))
                {
                    var center = new StringFormat { Alignment = StringAlignment.Center, LineAlignment = StringAlignment.Center };
                    var middle = new StringFormat { LineAlignment = StringAlignment.Center, Trimming = StringTrimming.EllipsisWord };
                    for (int i = 0; i < count; i++)
                    {
                        int x = 76 + (i % 2) * 548, y = 390 + (i / 2) * 90;
                        g.FillRectangle(card, x, y, 520, 74);
                        g.DrawRectangle(border, x, y, 520, 74);
                        g.FillEllipse(accent, x + 20, y + 19, 36, 36);
                        g.DrawString(((char)('A' + i)).ToString(), letterFont, white, new RectangleF(x + 20, y + 19, 36, 36), center);
                        g.DrawString(choices[i].Length == 0 ? "—" : choices[i], choiceFont, text, new RectangleF(x + 68, y + 4, 440, 66), middle);
                    }
                }
                bitmap.Save(path, ImageFormat.Png);
            }
            return path;
        }

        // ---- helpers --------------------------------------------------------

        internal static string RenderPythonPreview(string code)
        {
            string path = Path.Combine(Path.GetTempPath(), "lazec-python-preview-" + Guid.NewGuid().ToString("N") + ".png");
            using (var bitmap = new Bitmap(1280, 720))
            using (var g = Graphics.FromImage(bitmap))
            {
                g.SmoothingMode = SmoothingMode.AntiAlias;
                g.TextRenderingHint = TextRenderingHint.ClearTypeGridFit;
                g.Clear(Color.FromArgb(15, 26, 36));
                using (var header = new SolidBrush(Color.FromArgb(23, 38, 52))) g.FillRectangle(header, 0, 0, 1280, 84);
                using (var title = new Font("Segoe UI", 30, FontStyle.Bold, GraphicsUnit.Pixel))
                using (var yellow = new SolidBrush(Color.FromArgb(255, 212, 59)))
                    g.DrawString("Python interativo", title, yellow, 40, 18);
                using (var panel = new SolidBrush(Color.FromArgb(11, 18, 26))) g.FillRectangle(panel, 40, 112, 1200, 516);
                using (var border = new Pen(Color.FromArgb(45, 67, 86), 2)) g.DrawRectangle(border, 40, 112, 1200, 516);
                string[] lines = (code ?? "").Replace("\r\n", "\n").Split('\n');
                using (var mono = new Font("Consolas", 22, GraphicsUnit.Pixel))
                using (var text = new SolidBrush(Color.FromArgb(230, 237, 242)))
                {
                    for (int i = 0; i < lines.Length && i < 17; i++)
                    {
                        string line = lines[i].Replace("\t", "    ");
                        if (line.Length > 90) line = line.Substring(0, 87) + "...";
                        g.DrawString(i == 16 && lines.Length > 17 ? "..." : line, mono, text, 64, 128 + i * 28);
                    }
                }
                using (var footer = new Font("Segoe UI", 20, GraphicsUnit.Pixel))
                using (var muted = new SolidBrush(Color.FromArgb(159, 179, 195)))
                    g.DrawString("Abra no LasecSlideFlow para editar e executar este código.", footer, muted, 40, 656);
                bitmap.Save(path, ImageFormat.Png);
            }
            return path;
        }

        internal static string Sha256(byte[] bytes)
        {
            using (var sha = SHA256.Create())
                return BitConverter.ToString(sha.ComputeHash(bytes)).Replace("-", "").ToLowerInvariant();
        }

        private static void TryDelete(string path) { try { File.Delete(path); } catch { } }
    }
}
