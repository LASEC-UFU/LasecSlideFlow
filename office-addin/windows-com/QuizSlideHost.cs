using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Text;
using System.Web.Script.Serialization;
using System.Security.Cryptography;
using System.Xml.Linq;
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
        private string _dashboardHash;
        private string _dashboardPackageBase64;
        private string _dashboardStateKey;
        private string _dashboardCacheKey;
        private string _dashboardStableSlideId;
        private string _dashboardActivityId;
        private byte[] _dashboardPackageBytes;
        private string _activeLaunchFlag;
        private string _activeLaunchIdentity;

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
                    if ((int)window.WindowState == 2) { StopDashboardProcess(); Hide(); return; } // minimized
                    view = window.View;
                    if (!TryGetSlideScreenRect(window, out slideRect)) { Hide(); return; }
                    parent = ResolveParent(window, false, slideRect);
                }
                ReadPythonChanges();
                dynamic slide = view.Slide;
                dynamic target = null;
                bool dashboard = false;
                bool python = false;
                for (int i = 1; i <= (int)slide.Shapes.Count; i++)
                {
                    dynamic shape = slide.Shapes.Item(i);
                    string text = (string)shape.AlternativeText ?? "";
                    if (text.Contains("{QUIZ}") && text.Contains("quiz_data=")) { target = shape; dashboard = false; python = false; break; }
                    if (target == null && text.StartsWith(LazecSlideContent.DashboardMarker, StringComparison.Ordinal)) { target = shape; dashboard = true; }
                    if (target == null && text.StartsWith(LazecSlideContent.PythonMarker, StringComparison.Ordinal)) { target = shape; python = true; }
                }
                if (target == null) { StopDashboardProcess(); Hide(); return; }
                string slideKey = ((int)slide.SlideID).ToString();
                string marker = (string)target.AlternativeText ?? "";
                string state;
                string launchFlag;
                string launchIdentity;
                if (python)
                {
                    string activityId = LazecSlideContent.MarkerActivityId(marker, LazecSlideContent.PythonMarker);
                    var envelope = LazecSlideContent.LoadMetadata(_powerPoint.ActivePresentation, out dynamic _);
                    var activity = activityId == null ? null : LazecSlideContent.FindActivity(envelope, activityId);
                    if (activity == null || !Equals(activity["type"], "python")) { StopDashboardProcess(); Hide(); return; }
                    string stableSlideId = activity["slideId"] as string;
                    string presentationPath = (string)_powerPoint.ActivePresentation.FullName;
                    launchFlag = "--python-state";
                    launchIdentity = presentationPath + "|" + slideKey + "|" + activityId;
                    state = null;
                    if (_dashboardStateKey != launchIdentity)
                    {
                        state = new JavaScriptSerializer { MaxJsonLength = 16 * 1024 * 1024 }.Serialize(new
                        {
                            slide = slideKey,
                            activityId,
                            slideId = stableSlideId,
                            activity = new { type = "python", schemaVersion = activity["schemaVersion"], data = activity["data"] },
                        });
                        _dashboardStateKey = launchIdentity;
                    }
                }
                else if (dashboard)
                {
                    string markerActivityId = DashboardMarkerActivityId(marker);
                    string presentationPath = (string)_powerPoint.ActivePresentation.FullName;
                    long writeTicks = 0;
                    try { if (File.Exists(presentationPath)) writeTicks = File.GetLastWriteTimeUtc(presentationPath).Ticks; } catch { }
                    string cacheKey = presentationPath + "|" + slideKey + "|" + markerActivityId + "|" + writeTicks;
                    if (_dashboardCacheKey != cacheKey)
                    {
                        if (!TryReadDashboard((int)slide.SlideID, _powerPoint.ActivePresentation,
                            out _dashboardStableSlideId, out _dashboardActivityId, out _dashboardHash, out _dashboardPackageBytes))
                        { StopDashboardProcess(); Hide(); return; }
                        _dashboardPackageBase64 = Convert.ToBase64String(_dashboardPackageBytes);
                        _dashboardCacheKey = cacheKey;
                    }
                    string activityId = _dashboardActivityId;
                    string packageHash = _dashboardHash;
                    string stableSlideId = _dashboardStableSlideId;
                    state = null;
                    launchFlag = "--dashboard-state";
                    launchIdentity = presentationPath + "|" + slideKey + "|" + stableSlideId + "|" + activityId + "/" + packageHash;
                    if (_dashboardStateKey != launchIdentity)
                    {
                        // Pass the archive in the private IPC state. The deck remains the only
                        // persistent container; PowerPoint never creates a sibling .lazecdashboard.
                        state = new JavaScriptSerializer { MaxJsonLength = 128 * 1024 * 1024 }
                            .Serialize(new { slide = slideKey, activityId, slideId = stableSlideId, packageSha256 = packageHash, packageBase64 = _dashboardPackageBase64 });
                        _dashboardStateKey = launchIdentity;
                    }
                }
                else
                {
                    ReadChanges(slideKey, target);
                    marker = (string)target.AlternativeText ?? "";
                    // Quiz slides made before the preview existed ("Novo Quiz"
                    // text box): add the same picture LasecSlideFlow uses, once.
                    if (!presenting && !LazecSlideContent.HasQuizPreview(slide))
                        LazecSlideContent.RefreshQuizPreview(_powerPoint.ActivePresentation, slide, marker);
                    state = new JavaScriptSerializer().Serialize(new { slide = slideKey, marker, presenting, action = _action, actionId = _actionId });
                    launchFlag = "--quiz-state";
                    launchIdentity = "quiz";
                    _dashboardStateKey = null;
                }
                if (state != null && state != _lastState)
                {
                    string temporary = _statePath + ".tmp";
                    File.WriteAllText(temporary, state, new UTF8Encoding(false));
                    if (File.Exists(_statePath)) File.Replace(temporary, _statePath, null);
                    else File.Move(temporary, _statePath);
                    _lastState = state;
                }
                if (_process != null && !_process.HasExited &&
                    (_activeLaunchFlag != launchFlag ||
                     (launchFlag == "--dashboard-state" || launchFlag == "--python-state") && _activeLaunchIdentity != launchIdentity))
                {
                    StopCurrentProcess();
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
                    Start(parent, launchFlag, launchIdentity);
                    return;
                }
                _process.Refresh();
                IntPtr handle = FindHostWindow(parent);
                // PowerPoint may switch from the editor frame to a separate
                // slideshow HWND while Flutter is still creating its child
                // window. In that interval the window remains attached to the
                // previous parent, so searching only the new parent can never
                // find it and the host stays hidden at 1x1 indefinitely.
                if (handle == IntPtr.Zero && _lastParent != IntPtr.Zero && _lastParent != parent)
                    handle = FindHostWindow(_lastParent);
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
        //
        // The layout key must not depend on the viewer's own state: it used to
        // include the viewer's parent window, which is cleared whenever the
        // viewer is replaced (Python -> Quiz). The key then returned to a value
        // already marked as tried and the next interactive slide stayed hidden
        // for as long as the thumbnails pane had focus.
        private RECT _cachedSlideRect;
        private readonly Dictionary<string, RECT> _measuredLayouts = new Dictionary<string, RECT>();
        private string _failedLayout;
        private DateTime _failedAt;

        private bool TryGetSlideScreenRect(dynamic window, out RECT rect)
        {
            rect = default(RECT);
            string layout = LayoutKey(window);
            try
            {
                rect = MeasureSlide(window);
                _cachedSlideRect = rect;
                if (layout != null) _measuredLayouts[layout] = rect;
                return true;
            }
            catch (COMException) { }
            if (layout != null && _measuredLayouts.TryGetValue(layout, out rect)) { _cachedSlideRect = rect; return true; }
            // Never fight the user's focus: after a failed pane switch, wait
            // before trying again on the same layout.
            if (layout == null) return false;
            if (layout == _failedLayout && (DateTime.UtcNow - _failedAt).TotalSeconds < 3) return false;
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
                _cachedSlideRect = rect;
                _measuredLayouts[layout] = rect;
                return true;
            }
            catch (COMException) { _failedLayout = layout; _failedAt = DateTime.UtcNow; return false; }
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
                // No zoom here: a Pane has no View, and Window.View follows the
                // active pane. Zoom is changed on the slide pane, where every
                // refresh measures directly and updates the stored rectangle.
                // The MDI client moves with the ribbon, the status bar and the window size.
                IntPtr frame = IntPtr.Zero;
                try { frame = new IntPtr(Convert.ToInt64(_powerPoint.HWND)); } catch (Exception) { }
                if (frame != IntPtr.Zero && !IsWindow(frame)) frame = IntPtr.Zero;
                IntPtr mdi = frame == IntPtr.Zero ? IntPtr.Zero : FindWindowEx(frame, IntPtr.Zero, "MDIClient", null);
                RECT area = default(RECT);
                if (mdi != IntPtr.Zero) GetWindowRect(mdi, out area);
                return string.Join("|", new object[] {
                    (string)presentation.FullName, (int)window.WindowState, (int)window.SplitHorizontal,
                    (int)window.SplitVertical, area.Left, area.Top, area.Right, area.Bottom,
                    (float)presentation.PageSetup.SlideWidth, (float)presentation.PageSetup.SlideHeight });
            }
            catch (Exception error) { LogOnce(error); return null; }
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
            string newMarker = Convert.ToString(result["marker"]);
            dynamic presentation = _powerPoint.ActivePresentation;
            if (changedSlide == slideKey)
            {
                if (((string)shape.AlternativeText ?? "") != newMarker)
                {
                    shape.AlternativeText = newMarker;
                    LazecSlideContent.RefreshQuizPreview(presentation, shape.Parent, newMarker);
                }
            }
            else
            {
                dynamic previousSlide = presentation.Slides.FindBySlideID(int.Parse(changedSlide));
                for (int i = 1; i <= (int)previousSlide.Shapes.Count; i++)
                {
                    dynamic previousShape = previousSlide.Shapes.Item(i);
                    if (((string)previousShape.AlternativeText ?? "").Contains("quiz_data="))
                    {
                        if (((string)previousShape.AlternativeText ?? "") != newMarker)
                        {
                            previousShape.AlternativeText = newMarker;
                            LazecSlideContent.RefreshQuizPreview(presentation, previousSlide, newMarker);
                        }
                        break;
                    }
                }
            }
            File.Delete(path);
            }
        }

        private void Start(IntPtr parent, string launchFlag, string launchIdentity)
        {
            string assembly = Path.GetDirectoryName(typeof(QuizSlideHost).Assembly.Location);
            string configuredExecutable = Environment.GetEnvironmentVariable("LASEC_SLIDE_FLOW_EXECUTABLE");
            string executable = String.IsNullOrWhiteSpace(configuredExecutable)
                ? Path.GetFullPath(Path.Combine(assembly, "..", "..", "LasecSlideFlow.exe"))
                : Path.GetFullPath(configuredExecutable.Trim());
            if (!File.Exists(executable)) throw new FileNotFoundException("Instale o MSI completo para iniciar o motor do Quiz.", executable);
            var listener = new TcpListener(IPAddress.Loopback, 0);
            listener.Start();
            int port = ((IPEndPoint)listener.LocalEndpoint).Port;
            listener.Stop();
            _process = Process.Start(new ProcessStartInfo(executable,
                launchFlag + " \"" + _statePath + "\" --quiz-parent " + parent.ToInt64() + " --quiz-port " + port)
            { WorkingDirectory = Path.GetDirectoryName(executable), UseShellExecute = false, CreateNoWindow = true });
            _started = DateTime.UtcNow;
            _lastParent = parent;
            _activeLaunchFlag = launchFlag;
            _activeLaunchIdentity = launchIdentity;
        }

        /// <summary>Persists code edited in the Python slide host into its
        /// Activity in the PPTX and refreshes the slide's native preview.</summary>
        private void ReadPythonChanges()
        {
            string[] files;
            try { files = Directory.GetFiles(_directory, "slide.json.python-result-*"); } catch { return; }
            foreach (string path in files.OrderBy(File.GetLastWriteTimeUtc))
            {
                if (path.EndsWith(".tmp", StringComparison.Ordinal)) continue;
                try
                {
                    var change = new JavaScriptSerializer { MaxJsonLength = 16 * 1024 * 1024 }
                        .Deserialize<System.Collections.Generic.Dictionary<string, object>>(File.ReadAllText(path));
                    LazecSlideContent.UpdatePythonCode(_powerPoint.ActivePresentation,
                        int.Parse(Convert.ToString(change["slide"])),
                        Convert.ToString(change["activityId"]),
                        Convert.ToString(change["code"]));
                }
                catch (Exception error) { Log(error); }
                finally { try { File.Delete(path); } catch { } }
            }
        }

        private void StopDashboardProcess()
        {
            if ((_activeLaunchFlag != "--dashboard-state" && _activeLaunchFlag != "--python-state") || _process == null) return;
            StopCurrentProcess();
        }

        private void StopCurrentProcess()
        {
            if (_process == null) return;
            try
            {
                if (!_process.HasExited)
                {
                    if (_handle != IntPtr.Zero && IsWindow(_handle)) PostMessage(_handle, 0x0010, IntPtr.Zero, IntPtr.Zero);
                    else _process.CloseMainWindow();
                    if (!_process.WaitForExit(5000) && !_process.HasExited) _process.Kill();
                }
            }
            catch { }
            try { _process.Dispose(); } catch { }
            _process = null;
            _handle = IntPtr.Zero;
            _lastParent = IntPtr.Zero;
            _activeLaunchFlag = null;
            _activeLaunchIdentity = null;
        }

        private static bool TryReadDashboard(int nativeSlideId, dynamic presentation,
            out string stableSlideId, out string activityId, out string packageHash, out byte[] packageBytes)
        {
            stableSlideId = activityId = packageHash = null;
            packageBytes = null;
            try
            {
                dynamic parts = presentation.CustomXMLParts;
                string metadataJson = null;
                var archives = new System.Collections.Generic.List<Tuple<string, string, byte[]>>();
                for (int i = 1; i <= (int)parts.Count; i++)
                {
                    string xml = (string)parts.Item(i).XML;
                    var root = XDocument.Parse(xml).Root;
                    if (root == null) continue;
                    XNamespace metaNs = "urn:lazec:presentation-metadata:v1";
                    XNamespace dashboardNs = "urn:lazec:dashboard-package:v1";
                    if (root.Name == metaNs + "presentationMetadata" && (string)root.Attribute("encoding") == "base64")
                        metadataJson = Encoding.UTF8.GetString(Convert.FromBase64String(root.Value.Trim()));
                    else if (root.Name == dashboardNs + "dashboardPackage")
                    {
                        var archive = root.Element(dashboardNs + "archive");
                        if (archive != null && (string)archive.Attribute("encoding") == "base64")
                            archives.Add(Tuple.Create((string)root.Attribute("packageId"), (string)root.Attribute("sha256"), Convert.FromBase64String(archive.Value.Trim())));
                    }
                }
                if (metadataJson == null) return false;
                var serializer = new JavaScriptSerializer { MaxJsonLength = 64 * 1024 * 1024 };
                var metadataEnvelope = serializer.Deserialize<System.Collections.Generic.Dictionary<string, object>>(metadataJson);
                var store = (System.Collections.Generic.Dictionary<string, object>)metadataEnvelope["metadataStore"];
                var slideMap = (System.Collections.Generic.Dictionary<string, object>)metadataEnvelope["slideIds"];
                object mapped;
                if (!slideMap.TryGetValue(nativeSlideId.ToString(), out mapped) || !(mapped is string)) return false;
                stableSlideId = (string)mapped;
                var activities = store["activities"] as System.Collections.ArrayList;
                if (activities == null) return false;
                foreach (var raw in activities)
                {
                    var activity = raw as System.Collections.Generic.Dictionary<string, object>;
                    if (activity == null || !Equals(activity["slideId"], stableSlideId) || !Equals(activity["type"], "dashboard")) continue;
                    var data = activity["data"] as System.Collections.Generic.Dictionary<string, object>;
                    if (data == null) continue;
                    string wantedHash = data["sha256"] as string;
                    string wantedPackage = data["packageId"] as string;
                    var archive = archives.Find(item => item.Item1 == wantedPackage && item.Item2 == wantedHash);
                    if (archive == null || !IsSha256(archive.Item3, wantedHash)) continue;
                    activityId = activity["id"] as string;
                    packageHash = wantedHash;
                    packageBytes = archive.Item3;
                    return !String.IsNullOrEmpty(activityId);
                }
            }
            catch (Exception error) { Log(error); }
            return false;
        }

        private static string DashboardMarkerActivityId(string marker)
        {
            const string prefix = "LazecDashboardPreview:";
            if (String.IsNullOrEmpty(marker) || !marker.StartsWith(prefix, StringComparison.Ordinal)) return "";
            string remainder = marker.Substring(prefix.Length);
            int separator = remainder.IndexOf(':');
            return separator > 0 ? remainder.Substring(0, separator) : "";
        }

        private static bool IsSha256(byte[] bytes, string expected)
        {
            if (String.IsNullOrEmpty(expected)) return false;
            using (var sha = SHA256.Create())
                return String.Equals(BitConverter.ToString(sha.ComputeHash(bytes)).Replace("-", "").ToLowerInvariant(), expected, StringComparison.Ordinal);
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
            StopCurrentProcess();
            try
            {
                foreach (string path in Directory.GetFiles(_directory)) File.Delete(path);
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
