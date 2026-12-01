using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Net.Http;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Web.Script.Serialization;
using System.Windows.Forms;

// Integration probe: runs the real add-in host against a native Office-like
// viewport and the actual packaged Flutter runner. No Office installation is
// needed for these checks. This does not certify the Office COM loader itself.
public static class Program
{
    [STAThread]
    public static int Main(string[] args)
    {
        if (args.Length != 1) { Console.Error.WriteLine("Pass the packaged add-in DLL path."); return 2; }
        Application.EnableVisualStyles();
        var viewport = new Form { Width = 1120, Height = 760, ShowInTaskbar = false, Text = "Quiz host integration probe", StartPosition = FormStartPosition.Manual, Location = new Point(-20000, -20000) };
        var fake = new FakePowerPoint(viewport);
        string original = Marker("Questão de integração", 30);
        fake.ActiveWindow.View.Slide.Shapes.Shape.AlternativeText = original;
        object host = null;
        Process process = null;
        int stage = 0, result = 1;
        var started = DateTime.UtcNow;
        var http = new HttpClient { Timeout = TimeSpan.FromSeconds(2) };
        string baseUrl = "";
        var type = Assembly.LoadFrom(Path.GetFullPath(args[0])).GetType("LasecSlideFlow.PowerPointAddin.QuizSlideHost", true);
        var flags = BindingFlags.NonPublic | BindingFlags.Instance;
        var timer = new Timer { Interval = 500 };
        viewport.Shown += delegate {
            host = Activator.CreateInstance(type, flags, null, new object[] { fake }, null);
            timer.Start();
        };
        timer.Tick += delegate {
            try {
                if ((DateTime.UtcNow - started).TotalSeconds > 90) throw new TimeoutException("Host probe timed out at stage " + stage);
                if (host == null) return;
                var hostedProcess = type.GetField("_process", flags).GetValue(host) as Process;
                if (hostedProcess == null) return;
                if (process == null) { process = Process.GetProcessById(hostedProcess.Id); process.StartInfo.Arguments = hostedProcess.StartInfo.Arguments; }
                if (process.HasExited) throw new Exception("Flutter process exited: " + process.ExitCode);
                var handle = (IntPtr)type.GetField("_handle", flags).GetValue(host);
                if (handle == IntPtr.Zero) return;
                if (GetParent(handle) != viewport.Handle) throw new Exception("Quiz is not parented to the slide viewport.");
                if (stage == 0) {
                    RECT childBounds;
                    GetWindowRect(handle, out childBounds);
                    if (childBounds.Right - childBounds.Left != 960 ||
                        childBounds.Bottom - childBounds.Top != 540)
                        throw new Exception("Editing Quiz must fit the 960x540 slide rectangle, not the entire window.");
                    var match = Regex.Match(process.StartInfo.Arguments, @"--quiz-port (\d+)");
                    baseUrl = "http://127.0.0.1:" + match.Groups[1].Value;
                    var health = http.GetStringAsync(baseUrl + "/api/health").GetAwaiter().GetResult();
                    if (!health.Contains("ready")) return;
                    Console.WriteLine("PASS: native child and local server ready");
                    fake.SlideShowWindows.Count = 1;
                    stage = 1; return;
                }
                if (stage == 1) {
                    string question;
                    try { question = http.GetStringAsync(baseUrl + "/api/question/1").GetAwaiter().GetResult(); } catch (HttpRequestException) { return; }
                    if (!question.Contains("integra")) return;
                    Console.WriteLine("PASS: slideshow activates the embedded question");
                    string statePath = (string)type.GetField("_statePath", flags).GetValue(host);
                    File.WriteAllText(statePath + ".result-1", new JavaScriptSerializer().Serialize(new { slide = "1", marker = Marker("Questão atualizada", 60) }), new UTF8Encoding(false));
                    stage = 2; return;
                }
                if (stage == 2) {
                    if (fake.ActiveWindow.View.Slide.Shapes.Shape.AlternativeText == original) return;
                    Console.WriteLine("PASS: in-slide changes return to PPTX metadata");
                    fake.ActiveWindow.View.Slide.Shapes.Shape.AlternativeText = "";
                    stage = 3; return;
                }
                if (stage == 3) {
                    if (IsWindowVisible(handle)) return;
                    Console.WriteLine("PASS: ordinary slide hides the Quiz host");
                    fake.ActiveWindow.View.Slide.Shapes.Shape.AlternativeText = original;
                    stage = 4; return;
                }
                if (stage == 4) {
                    if (!IsWindowVisible(handle)) return;
                    Console.WriteLine("PASS: returning to Quiz reuses the host process");
                    ((IDisposable)host).Dispose(); host = null;
                    result = 0; timer.Stop(); viewport.Close();
                }
            } catch (HttpRequestException) { } // Startup HTTP listener is not ready yet.
            catch (System.Threading.Tasks.TaskCanceledException) { } // First Flutter frame / repository initialization.
            catch (Exception error) { Console.Error.WriteLine(error); timer.Stop(); viewport.Close(); }
        };
        try { Application.Run(viewport); }
        finally {
            timer.Dispose(); http.Dispose();
            if (host != null) ((IDisposable)host).Dispose();
            if (process != null) {
                if (!process.HasExited && !process.WaitForExit(5000)) { process.Kill(); result = 1; Console.Error.WriteLine("FAIL: child did not exit after disposal"); }
                process.Dispose();
            }
        }
        return result;
    }

    private static string Marker(string question, int seconds)
    {
        string payload = new JavaScriptSerializer().Serialize(new { schemaVersion = 1, question, type = "multichoice", choices = new[] { "Correta", "Incorreta" }, correctIndex = 0, durationSeconds = seconds, mode = "local", studentPassword = "123456" });
        return "{QUIZ}\nquiz_data=" + Convert.ToBase64String(Encoding.UTF8.GetBytes(payload)).TrimEnd('=').Replace('+', '-').Replace('/', '_');
    }
    [DllImport("user32.dll")] private static extern IntPtr GetParent(IntPtr window);
    [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr window);
    [StructLayout(LayoutKind.Sequential)] private struct RECT { public int Left, Top, Right, Bottom; }
    [DllImport("user32.dll")] private static extern bool GetWindowRect(IntPtr window, out RECT bounds);
}

public sealed class FakePowerPoint
{
    public FakeWindow ActiveWindow { get; private set; }
    public FakePresentation ActivePresentation { get; private set; }
    public FakeShows SlideShowWindows { get; private set; }
    public FakePowerPoint(Form form) { ActiveWindow = new FakeWindow(form); ActivePresentation = new FakePresentation(ActiveWindow.View.Slide); SlideShowWindows = new FakeShows(ActiveWindow); }
}
public sealed class FakeWindow
{
    private readonly Form _form;
    public int HWND { get { return _form.Handle.ToInt32(); } }
    public FakeView View { get; private set; }
    public FakeWindow(Form form) { _form = form; View = new FakeView(); }
    public int PointsToScreenPixelsX(float points) { return _form.PointToScreen(new Point(40 + (int)points, 40)).X; }
    public int PointsToScreenPixelsY(float points) { return _form.PointToScreen(new Point(40, 40 + (int)points)).Y; }
}
public sealed class FakeView { public FakeSlide Slide { get; private set; } = new FakeSlide(); }
public sealed class FakeSlide { public int SlideID { get { return 1; } } public FakeShapes Shapes { get; private set; } = new FakeShapes(); }
public sealed class FakeShapes { public int Count { get { return 1; } } public FakeShape Shape { get; private set; } = new FakeShape(); public FakeShape Item(int index) { return Shape; } }
public sealed class FakeShape { public string AlternativeText { get; set; } = ""; }
public sealed class FakePresentation { public FakePageSetup PageSetup { get; private set; } = new FakePageSetup(); public FakeSlides Slides { get; private set; } public FakePresentation(FakeSlide slide) { Slides = new FakeSlides(slide); } }
public sealed class FakePageSetup { public float SlideWidth { get { return 960; } } public float SlideHeight { get { return 540; } } }
public sealed class FakeSlides { private readonly FakeSlide _slide; public FakeSlides(FakeSlide slide) { _slide = slide; } public FakeSlide FindBySlideID(int id) { return _slide; } }
public sealed class FakeShows { public int Count { get; set; } private readonly FakeWindow _window; public FakeShows(FakeWindow window) { _window = window; } public FakeWindow Item(int index) { return _window; } }
