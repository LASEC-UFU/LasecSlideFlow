using System;
using System.Diagnostics;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Text;
using System.Web.Script.Serialization;
using System.Windows.Forms;

namespace LasecSlideFlow.PowerPointAddin
{
    // Hosts the shared Flutter Quiz surface as a child of the slide viewport.
    // Polling stays on the Office STA; startup never blocks OnConnection.
    internal sealed class QuizSlideHost : IDisposable
    {
        private readonly dynamic _powerPoint;
        private readonly Timer _timer = new Timer { Interval = 400 };
        private Process _process;
        private readonly string _directory;
        private readonly string _statePath;
        private string _lastState;
        private bool _busy;
        private bool _enabled = true;
        private IntPtr _lastParent;
        private IntPtr _handle;
        private DateTime _started;
        private string _action = "";
        private int _actionId;

        internal void RequestMoodle() { _action = "moodle"; _actionId++; Show(); }

        internal QuizSlideHost(object application)
        {
            _powerPoint = application;
            _directory = Path.Combine(Path.GetTempPath(), "LasecSlideFlow", "powerpoint-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(_directory);
            _statePath = Path.Combine(_directory, "slide.json");
            _timer.Tick += (_, __) => Refresh();
            _timer.Start();
        }

        internal void Show()
        {
            if (_process != null && _process.HasExited) { _process.Dispose(); _process = null; _handle = IntPtr.Zero; }
            _enabled = true; Refresh();
        }

        private void Refresh()
        {
            if (_busy || !_enabled) return;
            _busy = true;
            try
            {
                dynamic view;
                IntPtr parent;
                RECT slideRect = default(RECT);
                bool presenting = (int)_powerPoint.SlideShowWindows.Count > 0;
                if (presenting)
                {
                    dynamic show = _powerPoint.SlideShowWindows.Item(1);
                    view = show.View;
                    parent = ResolveParent(show, true);
                }
                else
                {
                    dynamic window = _powerPoint.ActiveWindow;
                    if ((int)window.WindowState == 2) { Hide(); return; } // minimized
                    view = window.View;
                    if (!TryGetSlideScreenRect(window, out slideRect)) { Hide(); return; }
                    parent = ResolveParent(window, false, slideRect);
                }
                dynamic slide = view.Slide;
                dynamic target = null;
                for (int i = 1; i <= (int)slide.Shapes.Count; i++)
                {
                    dynamic shape = slide.Shapes.Item(i);
                    string text = (string)shape.AlternativeText ?? "";
                    if (text.Contains("{QUIZ}") && text.Contains("quiz_data=")) { target = shape; break; }
                }
                if (target == null) { Hide(); return; }
                string slideKey = ((int)slide.SlideID).ToString();
                ReadChanges(slideKey, target);
                string marker = (string)target.AlternativeText ?? "";
                string state = new JavaScriptSerializer().Serialize(new { slide = slideKey, marker, presenting, action = _action, actionId = _actionId });
                if (state != _lastState)
                {
                    string temporary = _statePath + ".tmp";
                    File.WriteAllText(temporary, state, new UTF8Encoding(false));
                    if (File.Exists(_statePath)) File.Replace(temporary, _statePath, null);
                    else File.Move(temporary, _statePath);
                    _lastState = state;
                }
                if (_process != null && _process.HasExited)
                {
                    if (_lastParent != IntPtr.Zero && !IsWindow(_lastParent))
                    {
                        // PowerPoint destroys the slideshow window on Esc.
                        // Windows also destroys its child: rebuild in the editor.
                        _process.Dispose(); _process = null; _handle = IntPtr.Zero;
                    }
                    else
                    {
                    _enabled = false;
                    throw new InvalidOperationException("O motor do Quiz encerrou. Use Configurar Quiz para tentar novamente.");
                    }
                }
                if (_process == null)
                {
                    Start(parent);
                    return;
                }
                _process.Refresh();
                IntPtr handle = FindHostWindow(parent);
                if (handle == IntPtr.Zero)
                {
                    if ((DateTime.UtcNow - _started).TotalSeconds > 45)
                        throw new InvalidOperationException("O motor do Quiz não criou sua janela. Consulte o log do host.");
                    return;
                }
                if (_lastParent != parent || GetParent(handle) != parent)
                {
                    SetParent(handle, parent);
                    _lastParent = parent;
                }
                RECT bounds;
                GetClientRect(parent, out bounds);
                int x = 0, y = 0, width = bounds.Right, height = bounds.Bottom;
                if (!presenting)
                {
                    var origin = new POINT { X = slideRect.Left, Y = slideRect.Top };
                    ScreenToClient(parent, ref origin);
                    x = Math.Max(0, origin.X); y = Math.Max(0, origin.Y);
                    width = Math.Min(slideRect.Right - slideRect.Left, bounds.Right - x);
                    height = Math.Min(slideRect.Bottom - slideRect.Top, bounds.Bottom - y);
                }
                if (width > 0 && height > 0)
                {
                    SetWindowPos(handle, IntPtr.Zero, x, y, width, height, 0x0010 | 0x0040);
                }
            }
            catch (COMException error) { LogOnce(error); Hide(); } // No active presentation / view transition.
            catch (Exception error) { Log(error); Hide(); }
            finally { _busy = false; }
        }

        // PointsToScreenPixels only works while the slide pane is active. With
        // the thumbnail or notes pane focused it throws "Illegal value", which
        // used to keep the Quiz hidden in edit mode. Measure through the slide
        // pane once per layout and reuse the result while the layout is the same.
        private RECT _cachedSlideRect;
        private string _cachedLayout;
        private string _failedLayout;

        private bool TryGetSlideScreenRect(dynamic window, out RECT rect)
        {
            rect = default(RECT);
            string layout = LayoutKey(window);
            try
            {
                rect = MeasureSlide(window);
                _cachedSlideRect = rect; _cachedLayout = layout;
                return true;
            }
            catch (COMException) { }
            if (layout != null && layout == _cachedLayout) { rect = _cachedSlideRect; return true; }
            // Never fight the user's focus: one pane switch per layout change.
            if (layout == null || layout == _failedLayout) return false;
            _failedLayout = layout;
            dynamic panes = window.Panes;
            int active = 0, slidePane = 0;
            int activeType = (int)window.ActivePane.ViewType;
            for (int i = 1; i <= (int)panes.Count; i++)
            {
                int type = (int)panes.Item(i).ViewType;
                if (type == activeType && active == 0) active = i;
                if (type == 1 /* ppViewSlide */) slidePane = i;
            }
            if (slidePane == 0) return false;
            try
            {
                panes.Item(slidePane).Activate();
                rect = MeasureSlide(window);
                _cachedSlideRect = rect; _cachedLayout = layout;
                return true;
            }
            catch (COMException) { return false; }
            finally
            {
                if (active != 0 && active != slidePane)
                {
                    try { panes.Item(active).Activate(); } catch (COMException) { }
                }
            }
        }

        private RECT MeasureSlide(dynamic window)
        {
            dynamic setup = _powerPoint.ActivePresentation.PageSetup;
            float slideWidth = (float)setup.SlideWidth, slideHeight = (float)setup.SlideHeight;
            return new RECT
            {
                Left = window.PointsToScreenPixelsX(0f),
                Top = window.PointsToScreenPixelsY(0f),
                Right = window.PointsToScreenPixelsX(slideWidth),
                Bottom = window.PointsToScreenPixelsY(slideHeight),
            };
        }

        private string LayoutKey(dynamic window)
        {
            try
            {
                dynamic presentation = _powerPoint.ActivePresentation;
                string zoom = "";
                try
                {
                    dynamic panes = window.Panes;
                    for (int i = 1; i <= (int)panes.Count; i++)
                        if ((int)panes.Item(i).ViewType == 1) zoom = Convert.ToString(panes.Item(i).View.Zoom);
                }
                catch (COMException) { }
                // The MDI client moves with the ribbon, the status bar and the window size.
                IntPtr frame = _lastParent != IntPtr.Zero && IsWindow(_lastParent) ? _lastParent : IntPtr.Zero;
                IntPtr mdi = frame == IntPtr.Zero ? IntPtr.Zero : FindWindowEx(frame, IntPtr.Zero, "MDIClient", null);
                RECT area = default(RECT);
                if (mdi != IntPtr.Zero) GetWindowRect(mdi, out area);
                return string.Join("|", new object[] {
                    (string)presentation.FullName, (int)window.WindowState, (int)window.SplitHorizontal,
                    (int)window.SplitVertical, zoom, area.Left, area.Top, area.Right, area.Bottom,
                    (float)presentation.PageSetup.SlideWidth, (float)presentation.PageSetup.SlideHeight });
            }
            catch (Exception) { return null; }
        }

        private string _lastLogged;
        private void LogOnce(Exception error)
        {
            string message = error.GetType().Name + ": " + error.Message;
            if (message == _lastLogged) return;
            _lastLogged = message;
            Log(error);
        }

        private void ReadChanges(string slideKey, dynamic shape)
        {
            foreach (string path in Directory.GetFiles(_directory, "slide.json.result-*"))
            {
            if (path.EndsWith(".tmp", StringComparison.Ordinal)) continue;
            var result = new JavaScriptSerializer().Deserialize<System.Collections.Generic.Dictionary<string, object>>(File.ReadAllText(path));
            string changedSlide = Convert.ToString(result["slide"]);
            if (changedSlide == slideKey) shape.AlternativeText = Convert.ToString(result["marker"]);
            else
            {
                dynamic previousSlide = _powerPoint.ActivePresentation.Slides.FindBySlideID(int.Parse(changedSlide));
                for (int i = 1; i <= (int)previousSlide.Shapes.Count; i++)
                {
                    dynamic previousShape = previousSlide.Shapes.Item(i);
                    if (((string)previousShape.AlternativeText ?? "").Contains("quiz_data="))
                    { previousShape.AlternativeText = Convert.ToString(result["marker"]); break; }
                }
            }
            File.Delete(path);
            }
        }

        private void Start(IntPtr parent)
        {
            string assembly = Path.GetDirectoryName(typeof(QuizSlideHost).Assembly.Location);
            string executable = Path.GetFullPath(Path.Combine(assembly, "..", "..", "LasecSlideFlow.exe"));
            if (!File.Exists(executable)) throw new FileNotFoundException("Instale o MSI completo para iniciar o motor do Quiz.", executable);
            var listener = new TcpListener(IPAddress.Loopback, 0);
            listener.Start();
            int port = ((IPEndPoint)listener.LocalEndpoint).Port;
            listener.Stop();
            _process = Process.Start(new ProcessStartInfo(executable,
                "--quiz-state \"" + _statePath + "\" --quiz-parent " + parent.ToInt64() + " --quiz-port " + port)
            { WorkingDirectory = Path.GetDirectoryName(executable), UseShellExecute = false, CreateNoWindow = true });
            _started = DateTime.UtcNow;
            _lastParent = parent;
        }

        private void Hide()
        {
            if (_process != null && !_process.HasExited)
            {
                if (_handle != IntPtr.Zero) ShowWindow(_handle, 0);
            }
        }

        private static void Log(Exception error)
        {
            try
            {
                string folder = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "LasecSlideFlow", "logs");
                Directory.CreateDirectory(folder);
                File.AppendAllText(Path.Combine(folder, "powerpoint-host.log"), DateTime.Now.ToString("O") + " " + error + Environment.NewLine);
            }
            catch { }
        }

        public void Dispose()
        {
            _timer.Stop(); _timer.Dispose();
            if (_process != null)
            {
                if (!_process.HasExited && _handle != IntPtr.Zero) PostMessage(_handle, 0x0010, IntPtr.Zero, IntPtr.Zero);
                _process.Dispose();
            }
            try
            {
                foreach (string path in Directory.GetFiles(_directory, "slide.json*")) File.Delete(path);
                Directory.Delete(_directory);
            } catch { }
        }

        private IntPtr FindHostWindow(IntPtr parent)
        {
            if (_handle != IntPtr.Zero && IsWindow(_handle)) return _handle;
            EnumChildWindows(parent, (handle, data) => {
                uint processId;
                GetWindowThreadProcessId(handle, out processId);
                var className = new StringBuilder(128);
                GetClassName(handle, className, className.Capacity);
                if (processId == _process.Id && className.ToString() == "FLUTTER_RUNNER_WIN32_WINDOW")
                { _handle = handle; return false; }
                return true;
            }, IntPtr.Zero);
            return _handle;
        }

        private IntPtr ResolveParent(dynamic window, bool presenting, RECT slideRect = default(RECT))
        {
            // DocumentWindow does not expose HWND in all PowerPoint versions.
            // Resolve the actual native frame from the slide's screen position.
            try {
                IntPtr direct = new IntPtr(Convert.ToInt64(window.HWND));
                if (direct != IntPtr.Zero && IsWindow(direct)) return direct;
            } catch { }
            if (!presenting) {
                var center = new POINT {
                    X = (slideRect.Left + slideRect.Right) / 2,
                    Y = (slideRect.Top + slideRect.Bottom) / 2,
                };
                var frame = GetAncestor(WindowFromPoint(center), 2);
                var name = new StringBuilder(128);
                GetClassName(frame, name, name.Capacity);
                if (name.ToString().StartsWith("PPTFrameClass", StringComparison.Ordinal)) return frame;
            }
            IntPtr result = IntPtr.Zero;
            string caption = presenting ? "" : Path.GetFileNameWithoutExtension((string)_powerPoint.ActivePresentation.Name);
            EnumWindows((handle, data) => {
                var name = new StringBuilder(128);
                GetClassName(handle, name, name.Capacity);
                var title = new StringBuilder(512);
                GetWindowText(handle, title, title.Capacity);
                if ((presenting && name.ToString() == "screenClass") ||
                    (!presenting && name.ToString().StartsWith("PPTFrameClass", StringComparison.Ordinal) && title.ToString().Contains(caption)))
                { result = handle; return false; }
                return true;
            }, IntPtr.Zero);
            if (result == IntPtr.Zero) throw new InvalidOperationException("Não foi possível localizar a área nativa do PowerPoint.");
            return result;
        }

        [StructLayout(LayoutKind.Sequential)] private struct RECT { public int Left, Top, Right, Bottom; }
        [StructLayout(LayoutKind.Sequential)] private struct POINT { public int X, Y; }
        [DllImport("user32.dll")] private static extern IntPtr SetParent(IntPtr child, IntPtr parent);
        [DllImport("user32.dll")] private static extern bool GetClientRect(IntPtr handle, out RECT rect);
        [DllImport("user32.dll")] private static extern bool ScreenToClient(IntPtr handle, ref POINT point);
        [DllImport("user32.dll")] private static extern bool SetWindowPos(IntPtr handle, IntPtr after, int x, int y, int width, int height, uint flags);
        [DllImport("user32.dll")] private static extern bool ShowWindow(IntPtr handle, int command);
        private delegate bool EnumWindowCallback(IntPtr window, IntPtr data);
        [DllImport("user32.dll")] private static extern bool EnumChildWindows(IntPtr parent, EnumWindowCallback callback, IntPtr data);
        [DllImport("user32.dll")] private static extern bool EnumWindows(EnumWindowCallback callback, IntPtr data);
        [DllImport("user32.dll")] private static extern IntPtr WindowFromPoint(POINT point);
        [DllImport("user32.dll")] private static extern IntPtr GetAncestor(IntPtr handle, uint flags);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetWindowText(IntPtr handle, StringBuilder text, int length);
        [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr handle, out uint processId);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetClassName(IntPtr handle, StringBuilder name, int length);
        [DllImport("user32.dll")] private static extern bool IsWindow(IntPtr handle);
        [DllImport("user32.dll")] private static extern IntPtr GetParent(IntPtr handle);
        [DllImport("user32.dll")] private static extern bool GetWindowRect(IntPtr handle, out RECT rect);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern IntPtr FindWindowEx(IntPtr parent, IntPtr after, string className, string title);
        [DllImport("user32.dll")] private static extern bool PostMessage(IntPtr handle, uint message, IntPtr wparam, IntPtr lparam);
    }
}
