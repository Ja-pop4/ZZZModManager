using System;
using System.Collections.Generic;
using System.Collections.Concurrent;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Net;
using System.Net.Http;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using Timer = System.Windows.Forms.Timer;
using System.Web.Script.Serialization;
using System.Windows.Forms;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;

namespace ZzzWebShell
{
    // 绝区零 MOD 管理器 · WebView2 外壳
    // UI 在网页层，业务逻辑仍在 PowerShell（-Bridge 常驻进程，按行 JSON 通信）
    static class Program
    {
        [DllImport("user32.dll")]
        static extern bool ReleaseCapture();
        [DllImport("user32.dll")]
        static extern IntPtr SendMessage(IntPtr hWnd, int Msg, IntPtr wParam, IntPtr lParam);
        [DllImport("user32.dll")]
        static extern int GetWindowLong(IntPtr hWnd, int nIndex);
        [DllImport("user32.dll")]
        static extern int SetWindowLong(IntPtr hWnd, int nIndex, int dwNewLong);
        [DllImport("user32.dll")]
        static extern bool SetForegroundWindow(IntPtr hWnd);
        [DllImport("user32.dll")]
        static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
        [DllImport("user32.dll")]
        static extern IntPtr GetForegroundWindow();
        [DllImport("user32.dll")]
        static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint processId);
        [DllImport("user32.dll")]
        static extern bool AttachThreadInput(uint idAttach, uint idAttachTo, bool fAttach);
        [DllImport("user32.dll")]
        static extern bool BringWindowToTop(IntPtr hWnd);
        [DllImport("user32.dll")]
        static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int x, int y, int cx, int cy, uint uFlags);

        // ---- DPI / 分辨率适配 -------------------------------------------------
        [DllImport("user32.dll")]
        static extern bool SetProcessDPIAware();
        [DllImport("user32.dll")]
        static extern bool SetProcessDpiAwarenessContext(IntPtr value);
        [DllImport("shcore.dll")]
        static extern int SetProcessDpiAwareness(int value);
        [DllImport("user32.dll")]
        static extern uint GetDpiForSystem();
        [DllImport("shcore.dll")]
        static extern int GetDpiForMonitor(IntPtr hmonitor, int dpiType, out uint dpiX, out uint dpiY);
        [DllImport("user32.dll")]
        static extern IntPtr MonitorFromPoint(POINT pt, uint flags);

        [StructLayout(LayoutKind.Sequential)]
        struct POINT { public int X; public int Y; }

        const int DESIGN_WIDTH = 1920;   // 1080p 设计基准
        const int DESIGN_HEIGHT = 1080;
        const uint MONITOR_DEFAULTTONEAREST = 2;
        const int MDT_EFFECTIVE_DPI = 0;

        static void EnablePerMonitorDpi()
        {
            // 先按 Win10 的 PerMonitorV2 申请，失败再退回系统 DPI 感知。
            try { if (SetProcessDpiAwarenessContext(new IntPtr(-4))) return; } catch { }
            try { if (SetProcessDpiAwareness(2) == 0) return; } catch { }
            try { SetProcessDPIAware(); } catch { }
        }

        static uint GetDpiForScreen(Screen screen)
        {
            try
            {
                POINT pt;
                pt.X = screen.Bounds.Left + 1;
                pt.Y = screen.Bounds.Top + 1;
                IntPtr mon = MonitorFromPoint(pt, MONITOR_DEFAULTTONEAREST);
                uint dx = 0, dy = 0;
                if (GetDpiForMonitor(mon, MDT_EFFECTIVE_DPI, out dx, out dy) == 0 && dx > 0) return dx;
            }
            catch { }
            try
            {
                uint d = GetDpiForSystem();
                if (d > 0) return d;
            }
            catch { }
            return 96;
        }

        static Screen GetStartupScreen()
        {
            try
            {
                Screen s = Screen.FromPoint(Cursor.Position);
                if (s != null) return s;
            }
            catch { }
            return Screen.PrimaryScreen;
        }

        static void ApplyInitialWindowSize()
        {
            Screen screen = GetStartupScreen();
            if (screen == null) return;
            double scale = GetDpiForScreen(screen) / 96.0;
            Rectangle work = screen.WorkingArea;

            // 初始窗口 = 1080p 逻辑尺寸；高 DPI 下换算成物理像素，内容仍是 1920×1080 CSS。
            int wantW = (int)Math.Round(DESIGN_WIDTH * scale);
            int wantH = (int)Math.Round(DESIGN_HEIGHT * scale);
            int w = Math.Min(wantW, work.Width);
            int h = Math.Min(wantH, work.Height);

            // 最小尺寸同步缩放，但不允许超过屏幕可用区域。
            int minW = Math.Min((int)Math.Round(1080 * scale), work.Width);
            int minH = Math.Min((int)Math.Round(680 * scale), work.Height);
            Host.MinimumSize = new Size(minW, minH);

            Host.StartPosition = FormStartPosition.Manual;
            Host.Bounds = new Rectangle(
                work.Left + Math.Max(0, (work.Width - w) / 2),
                work.Top + Math.Max(0, (work.Height - h) / 2),
                w, h);
            Log("window init " + w + "x" + h + " dpi=" + (int)Math.Round(scale * 96) + " screen=" + work.Width + "x" + work.Height);
        }

        const int WM_NCLBUTTONDOWN = 0xA1;
        const int HTCAPTION = 2;
        const int GWL_STYLE = -16;
        const int WS_THICKFRAME = 0x00040000;
        const int WS_MINIMIZEBOX = 0x00020000;
        const int WS_MAXIMIZEBOX = 0x00010000;
        const int WS_SYSMENU = 0x00080000;

        static Process Bridge;
        static WebView2 View;
        static ShellForm Host;
        static Timer WindowTimer;
        static Timer GameRestoreTimer;
        static bool WindowDrag;
        static int WindowResizeDir;
        static Point WindowDragStart;
        static Point WindowPosStart;
        static Rectangle WindowResizeBounds;
        static string LogPath = Path.Combine(Path.GetTempPath(), "zzz-webshell.log");

        // GameBanana 预览图：WebView2 请求直接走本地缓存；冷图由 HttpClient 并行拉取。
        // 缓存放在管理器所在盘（默认 E 盘），不占用系统盘，也不依赖玩家代理。
        static readonly ConcurrentDictionary<string, Task<byte[]>> GbImageInflight =
            new ConcurrentDictionary<string, Task<byte[]>>(StringComparer.OrdinalIgnoreCase);
        static readonly SemaphoreSlim GbImageSlots = new SemaphoreSlim(6, 6);
        static HttpClient GbImageHttp;
        static HttpClient GbImageDirectHttp;
        static string GbImageDir;

        static void InitGbImageCache(string appDir)
        {
            GbImageDir = Path.Combine(appDir, "cache", "gb-images");
            Directory.CreateDirectory(GbImageDir);
            ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12 | SecurityProtocolType.Tls11 | SecurityProtocolType.Tls;
            ServicePointManager.DefaultConnectionLimit = 24;
            var handler = new HttpClientHandler();
            handler.UseProxy = true;
            handler.Proxy = WebRequest.GetSystemWebProxy();
            handler.AutomaticDecompression = DecompressionMethods.GZip | DecompressionMethods.Deflate;
            GbImageHttp = new HttpClient(handler);
            var directHandler = new HttpClientHandler();
            directHandler.UseProxy = false;
            directHandler.Proxy = null;
            directHandler.AutomaticDecompression = DecompressionMethods.GZip | DecompressionMethods.Deflate;
            GbImageDirectHttp = new HttpClient(directHandler);
            foreach (var client in new[] { GbImageHttp, GbImageDirectHttp })
            {
                client.Timeout = TimeSpan.FromSeconds(10);
                client.DefaultRequestHeaders.TryAddWithoutValidation("User-Agent",
                    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/126.0.0.0 Safari/537.36");
                client.DefaultRequestHeaders.TryAddWithoutValidation("Accept", "image/avif,image/webp,image/apng,image/*,*/*;q=0.8");
            }
        }

        static string GbImageCachePath(string url)
        {
            using (var sha = SHA256.Create())
            {
                var hash = sha.ComputeHash(Encoding.UTF8.GetBytes(url));
                var sb = new StringBuilder(hash.Length * 2);
                foreach (var b in hash) sb.Append(b.ToString("x2"));
                return Path.Combine(GbImageDir, sb.ToString() + ".img");
            }
        }

        static string ImageMime(byte[] b)
        {
            if (b.Length >= 12 && b[0] == 0x52 && b[1] == 0x49 && b[2] == 0x46 && b[3] == 0x46 &&
                b[8] == 0x57 && b[9] == 0x45 && b[10] == 0x42 && b[11] == 0x50) return "image/webp";
            if (b.Length >= 8 && b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4e && b[3] == 0x47) return "image/png";
            if (b.Length >= 6 && b[0] == 0x47 && b[1] == 0x49 && b[2] == 0x46) return "image/gif";
            if (b.Length >= 3 && b[0] == 0xff && b[1] == 0xd8 && b[2] == 0xff) return "image/jpeg";
            return "application/octet-stream";
        }

        static byte[] ReadGbImageCache(string path)
        {
            try
            {
                var fi = new FileInfo(path);
                if (!fi.Exists || fi.Length < 32 || fi.Length > 8 * 1024 * 1024) return null;
                // GameBanana 预览图 URL 带内容标识；命中后直接本地返回，避免重复联网。
                return File.ReadAllBytes(path);
            }
            catch { return null; }
        }

        static async Task<byte[]> FetchGbImage(HttpClient client, string url)
        {
            using (var resp = await client.GetAsync(url, HttpCompletionOption.ResponseHeadersRead).ConfigureAwait(false))
            {
                if (!resp.IsSuccessStatusCode) return null;
                if (resp.Content.Headers.ContentLength.HasValue && resp.Content.Headers.ContentLength.Value > 8 * 1024 * 1024) return null;
                var bytes = await resp.Content.ReadAsByteArrayAsync().ConfigureAwait(false);
                if (bytes.Length < 32 || bytes.Length > 8 * 1024 * 1024 || ImageMime(bytes) == "application/octet-stream") return null;
                return bytes;
            }
        }

        static async Task<byte[]> DownloadGbImage(string url, string path)
        {
            await GbImageSlots.WaitAsync().ConfigureAwait(false);
            try
            {
                byte[] bytes = null;
                try { bytes = await FetchGbImage(GbImageHttp, url).ConfigureAwait(false); }
                catch (Exception ex) { Log("image proxy " + ex.Message); }
                if (bytes == null)
                {
                    try { bytes = await FetchGbImage(GbImageDirectHttp, url).ConfigureAwait(false); }
                    catch (Exception ex) { Log("image direct " + ex.Message); }
                }
                if (bytes == null) return null;
                try
                {
                    var tmp = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
                    File.WriteAllBytes(tmp, bytes);
                    try { if (!File.Exists(path)) File.Move(tmp, path); }
                    finally { if (File.Exists(tmp)) File.Delete(tmp); }
                }
                catch { }
                return bytes;
            }
            catch (Exception ex) { Log("image download " + ex.ToString()); return null; }
            finally { GbImageSlots.Release(); }
        }

        static async void OnGbImageRequested(object sender, CoreWebView2WebResourceRequestedEventArgs e)
        {
            Uri uri;
            if (!Uri.TryCreate(e.Request.Uri, UriKind.Absolute, out uri)) return;
            if (!string.Equals(uri.Scheme, "https", StringComparison.OrdinalIgnoreCase)) return;
            if (!string.Equals(uri.Host, "gamebanana.com", StringComparison.OrdinalIgnoreCase) &&
                !uri.Host.EndsWith(".gamebanana.com", StringComparison.OrdinalIgnoreCase)) return;

            var deferral = e.GetDeferral();
            try
            {
                string url = uri.AbsoluteUri;
                string path = GbImageCachePath(url);
                byte[] bytes = ReadGbImageCache(path);
                if (bytes == null)
                {
                    Task<byte[]> task;
                    Task<byte[]> existing;
                    if (GbImageInflight.TryGetValue(url, out existing)) task = existing;
                    else
                    {
                        task = DownloadGbImage(url, path);
                        task = GbImageInflight.GetOrAdd(url, task);
                    }
                    bytes = await task;
                    if (bytes == null) { Task<byte[]> ignored; GbImageInflight.TryRemove(url, out ignored); }
                }
                if (bytes != null)
                {
                    string headers = "Content-Type: " + ImageMime(bytes) + "\r\nCache-Control: public, max-age=604800\r\nAccess-Control-Allow-Origin: *";
                    e.Response = View.CoreWebView2.Environment.CreateWebResourceResponse(new MemoryStream(bytes, false), 200, "OK", headers);
                }
            }
            catch (Exception ex) { Log("image cache " + ex.Message); }
            finally { deferral.Complete(); }
        }

        class ShellForm : Form
        {
            public void SetMaximizedBounds(Rectangle r) { MaximizedBounds = r; }
        }

        static void EnsureWindowTimer()
        {
            if (WindowTimer != null) return;
            WindowTimer = new Timer();
            WindowTimer.Interval = 16;
            WindowTimer.Tick += delegate
            {
                try
                {
                    if ((Control.MouseButtons & MouseButtons.Left) != MouseButtons.Left)
                    {
                        WindowDrag = false;
                        WindowResizeDir = 0;
                        WindowTimer.Stop();
                        return;
                    }
                    Point now = Cursor.Position;
                    int dx = now.X - WindowDragStart.X;
                    int dy = now.Y - WindowDragStart.Y;
                    if (WindowDrag)
                    {
                        Host.Location = new Point(WindowPosStart.X + dx, WindowPosStart.Y + dy);
                        return;
                    }
                    if (WindowResizeDir <= 0) return;

                    int left = WindowResizeBounds.Left, top = WindowResizeBounds.Top;
                    int right = WindowResizeBounds.Right, bottom = WindowResizeBounds.Bottom;
                    int dir = WindowResizeDir;
                    bool west = (dir == 10 || dir == 13 || dir == 16);
                    bool east = (dir == 11 || dir == 14 || dir == 17);
                    bool north = (dir == 12 || dir == 13 || dir == 14);
                    bool south = (dir == 15 || dir == 16 || dir == 17);
                    if (west) left += dx;
                    if (east) right += dx;
                    if (north) top += dy;
                    if (south) bottom += dy;
                    int minW = Math.Max(320, Host.MinimumSize.Width);
                    int minH = Math.Max(240, Host.MinimumSize.Height);
                    if (right - left < minW) { if (west) left = right - minW; else right = left + minW; }
                    if (bottom - top < minH) { if (north) top = bottom - minH; else bottom = top + minH; }
                    Host.Bounds = new Rectangle(left, top, right - left, bottom - top);
                }
                catch { WindowDrag = false; WindowResizeDir = 0; WindowTimer.Stop(); }
            };
        }

        static void BeginWindowDrag()
        {
            if (Host.WindowState == FormWindowState.Maximized) return;
            EnsureWindowTimer();
            WindowResizeDir = 0;
            WindowDrag = true;
            WindowDragStart = Cursor.Position;
            WindowPosStart = Host.Location;
            WindowTimer.Start();
        }

        static void BeginWindowResize(int dir)
        {
            if (Host.WindowState == FormWindowState.Maximized) return;
            EnsureWindowTimer();
            WindowDrag = false;
            WindowResizeDir = dir;
            WindowDragStart = Cursor.Position;
            WindowResizeBounds = Host.Bounds;
            WindowTimer.Start();
        }

        static void FocusGameWindow()
        {
            try
            {
                IntPtr h = IntPtr.Zero;
                foreach (var p in Process.GetProcessesByName("ZenlessZoneZero"))
                {
                    if (p.MainWindowHandle != IntPtr.Zero) { h = p.MainWindowHandle; break; }
                }
                if (h == IntPtr.Zero) return;
                ShowWindow(h, 9);
                uint fgPid = 0;
                IntPtr fg = GetForegroundWindow();
                uint fgThread = fg == IntPtr.Zero ? 0 : GetWindowThreadProcessId(fg, out fgPid);
                uint gamePid = 0;
                uint gameThread = GetWindowThreadProcessId(h, out gamePid);
                bool attached = false;
                if (fgThread != 0 && gameThread != 0 && fgThread != gameThread)
                    attached = AttachThreadInput(fgThread, gameThread, true);
                // 先置顶再恢复，绕过 Windows 前台锁；随后重新挂回原前台线程。
                SetWindowPos(h, new IntPtr(-1), 0, 0, 0, 0, 0x0001 | 0x0002 | 0x0040);
                BringWindowToTop(h);
                SetForegroundWindow(h);
                SetWindowPos(h, new IntPtr(-2), 0, 0, 0, 0, 0x0001 | 0x0002 | 0x0040);
                if (attached) AttachThreadInput(fgThread, gameThread, false);
                bool ok = GetForegroundWindow() == h;
                Log("focus game hwnd=" + h + " ok=" + ok);
                if (!ok)
                {
                    // Windows 前台锁在部分机器上仍会拦住 SetForegroundWindow；
                    // 这时把管理器最小化，游戏窗口一定不会被管理器盖住，游戏退出后再自动还原。
                    try { Host.WindowState = FormWindowState.Minimized; } catch { }
                    WatchGameExitToRestore();
                }
            }
            catch (Exception ex) { Log("focus game err " + ex.Message); }
        }

        static void WatchGameExitToRestore()
        {
            try
            {
                if (GameRestoreTimer != null) return;
                GameRestoreTimer = new Timer();
                GameRestoreTimer.Interval = 2000;
                GameRestoreTimer.Tick += delegate
                {
                    try
                    {
                        if (Process.GetProcessesByName("ZenlessZoneZero").Length > 0) return;
                        GameRestoreTimer.Stop();
                        GameRestoreTimer.Dispose();
                        GameRestoreTimer = null;
                        if (Host.WindowState == FormWindowState.Minimized)
                        {
                            Host.WindowState = FormWindowState.Normal;
                            Host.Show();
                            Host.Activate();
                            SetForegroundWindow(Host.Handle);
                            Log("game exited, manager restored");
                        }
                    }
                    catch { }
                };
                GameRestoreTimer.Start();
            }
            catch (Exception ex) { Log("game restore watch err " + ex.Message); }
        }

        static void Log(string m)
        {
            try { File.AppendAllText(LogPath, DateTime.Now.ToString("HH:mm:ss.fff") + " " + m + Environment.NewLine, Encoding.UTF8); } catch { }
        }

        [STAThread]
        static void Main(string[] args)
        {
            EnablePerMonitorDpi();
            string ps = GetArg(args, "--ps");
            string html = GetArg(args, "--html");
            string userdata = GetArg(args, "--userdata");
            string testJs = GetArg(args, "--js");
            string dump = GetArg(args, "--dump");
            if (userdata == null) userdata = Path.Combine(Path.GetTempPath(), "ZZZWebShell.UserData");
            if (!Directory.Exists(userdata)) Directory.CreateDirectory(userdata);

            string appDir = Path.GetDirectoryName(Application.ExecutablePath);
            string pidFile = Path.Combine(appDir, "instance.pid");
            try { File.WriteAllText(pidFile, Process.GetCurrentProcess().Id.ToString()); } catch { }

            try { if (File.Exists(LogPath)) File.Delete(LogPath); } catch { }

            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);

            Host = new ShellForm();
            try {
                string appIco = Path.Combine(appDir, "zzz_mod_manager.ico");
                if (File.Exists(appIco)) Host.Icon = new Icon(appIco);
            } catch { }
            Host.Text = "绝区零 MOD 管理器";
            Host.StartPosition = FormStartPosition.Manual;
            Host.Size = new Size(DESIGN_WIDTH, DESIGN_HEIGHT);
            Host.MinimumSize = new Size(1080, 680);
            Host.BackColor = Color.FromArgb(16, 15, 13);
            // 按当前屏幕 DPI 和可用工作区，把初始窗口适配成 1080p 逻辑窗口。
            ApplyInitialWindowSize();
            // 标题栏改由网页层绘制：壁纸能透上来，颜色跟随玻璃/主题一起变。
            Host.FormBorderStyle = FormBorderStyle.None;
            Host.ControlBox = false;
            Host.MaximizeBox = false;
            Host.MinimizeBox = false;
            Host.HandleCreated += delegate
            {
                try
                {
                    int style = GetWindowLong(Host.Handle, GWL_STYLE);
                    SetWindowLong(Host.Handle, GWL_STYLE, style | WS_THICKFRAME | WS_MINIMIZEBOX | WS_MAXIMIZEBOX | WS_SYSMENU);
                }
                catch { }
            };

            View = new WebView2();
            View.Dock = DockStyle.Fill;
            Host.Controls.Add(View);

            Host.FormClosing += delegate
            {
                try
                {
                    if (Bridge != null && !Bridge.HasExited)
                    {
                        try { WriteBridgeLine(Bridge, "{\"id\":999,\"cmd\":\"quit\"}"); } catch { }
                        System.Threading.Thread.Sleep(60);
                        try { Bridge.Kill(); } catch { }
                    }
                }
                catch { }
            };

            Host.FormClosed += delegate
            {
                try
                {
                    string t = File.Exists(pidFile) ? File.ReadAllText(pidFile).Trim() : "";
                    if (t == Process.GetCurrentProcess().Id.ToString()) File.Delete(pidFile);
                }
                catch { }
            };

            Host.Shown += async delegate
            {
                try
                {
                    try { Host.SetMaximizedBounds(Screen.FromControl(Host).WorkingArea); } catch { }
                    StartBridge(ps);
                    Log("creating webview env");
                    var envOpts = new CoreWebView2EnvironmentOptions("--autoplay-policy=no-user-gesture-required");
                    var env = await CoreWebView2Environment.CreateAsync(null, userdata, envOpts);
                    await View.EnsureCoreWebView2Async(env);
                    var s = View.CoreWebView2.Settings;
                    s.AreDefaultContextMenusEnabled = false;
                    s.AreDevToolsEnabled = false;
                    s.IsStatusBarEnabled = false;
                    s.AreBrowserAcceleratorKeysEnabled = false;
                    s.IsZoomControlEnabled = false;

                    InitGbImageCache(appDir);
                    View.CoreWebView2.AddWebResourceRequestedFilter("*", CoreWebView2WebResourceContext.Image);
                    View.CoreWebView2.WebResourceRequested += OnGbImageRequested;

                    View.CoreWebView2.WebMessageReceived += (o, e) =>
                    {
                        try
                        {
                            string msg = e.TryGetWebMessageAsString();
                            if (msg == null) return;
                            var jo = new JavaScriptSerializer().DeserializeObject(msg) as Dictionary<string, object>;
                            if (jo == null) return;
                            object cmdObj; jo.TryGetValue("cmd", out cmdObj);
                            string cmd = cmdObj as string;

                            if (cmd == "quit") { Host.Close(); return; }
                            if (cmd == "winDrag")
                            {
                                BeginWindowDrag();
                                return;
                            }
                            if (cmd == "winMin") { Host.WindowState = FormWindowState.Minimized; return; }
                            if (cmd == "winMaxToggle")
                            {
                                Host.WindowState = Host.WindowState == FormWindowState.Maximized ? FormWindowState.Normal : FormWindowState.Maximized;
                                return;
                            }
                            if (cmd == "winClose") { Host.Close(); return; }
                            if (cmd == "winResize")
                            {
                                try
                                {
                                    object d; jo.TryGetValue("dir", out d);
                                    int dir = Convert.ToInt32(d);
                                    if (dir >= 10 && dir <= 17) BeginWindowResize(dir);
                                }
                                catch { }
                                return;
                            }
                            if (cmd == "jsError")
                            {
                                object m; jo.TryGetValue("msg", out m); Log("JS ERROR " + m); return;
                            }
                            if (cmd == "winTopMost")
                            {
                                try
                                {
                                    object on; jo.TryGetValue("on", out on);
                                    Host.TopMost = Convert.ToBoolean(on);
                                    Log("topmost=" + Host.TopMost);
                                }
                                catch { }
                                return;
                            }
                            if (cmd == "winFocusGame") { FocusGameWindow(); return; }
                            if (cmd == "pickVideos")
                            {
                                var vd = new OpenFileDialog();
                                vd.Title = "添加开场 / 启动游戏动画";
                                vd.Multiselect = true;
                                vd.Filter = "视频文件|*.mp4;*.webm;*.mov;*.m4v|所有文件|*.*";
                                if (vd.ShowDialog(Host) == DialogResult.OK)
                                {
                                    string pickedVideos = new JavaScriptSerializer().Serialize(vd.FileNames);
                                    View.CoreWebView2.ExecuteScriptAsync("window.__zzzPickVideos && window.__zzzPickVideos(" + pickedVideos + ")");
                                }
                                return;
                            }
                            // openUrl 统一交给 PowerShell 后端：GameBanana 链接要用随包 RGC 的独立 Edge 配置打开。
                            // 如果在这里直接 ShellExecute，会绕过扩展注入，RGC 就永远装不上。
                            if (cmd == "openFolder")
                            {
                                object p; jo.TryGetValue("path", out p);
                                if (p is string && Directory.Exists((string)p))
                                    Process.Start("explorer.exe", "\"" + (string)p + "\"");
                                return;
                            }
                            if (cmd == "pickFolder")
                            {
                                object titleObj, initialObj;
                                jo.TryGetValue("title", out titleObj);
                                jo.TryGetValue("initial", out initialObj);
                                string title = titleObj as string;
                                string initial = initialObj as string;
                                string selected = null;
                                try { selected = ZzzModernFolderDialog.Show(Host.Handle, title, initial); }
                                catch (Exception ex)
                                {
                                    Log("modern folder dialog " + ex.Message);
                                    using (var fd = new FolderBrowserDialog())
                                    {
                                        fd.Description = string.IsNullOrEmpty(title) ? "选择目录" : title;
                                        fd.ShowNewFolderButton = true;
                                        try { if (!string.IsNullOrEmpty(initial)) fd.SelectedPath = initial; } catch { }
                                        if (fd.ShowDialog(Host) == DialogResult.OK) selected = fd.SelectedPath;
                                    }
                                }
                                if (!string.IsNullOrEmpty(selected))
                                {
                                    string pickedDir = new JavaScriptSerializer().Serialize(selected);
                                    View.CoreWebView2.ExecuteScriptAsync("window.__zzzPickDir && window.__zzzPickDir(" + pickedDir + ")");
                                }
                                return;
                            }
                            if (cmd == "pickFile")
                            {
                                object titleObj, filterObj, initialObj, targetObj;
                                jo.TryGetValue("title", out titleObj);
                                jo.TryGetValue("filter", out filterObj);
                                jo.TryGetValue("initial", out initialObj);
                                jo.TryGetValue("target", out targetObj);
                                string pickTitle = titleObj as string;
                                string pickFilter = filterObj as string;
                                string pickInitial = initialObj as string;
                                string pickTarget = targetObj as string;
                                var dlg = new OpenFileDialog();
                                dlg.Title = string.IsNullOrEmpty(pickTitle) ? "选择 MOD 安装包" : pickTitle;
                                dlg.Filter = string.IsNullOrEmpty(pickFilter) ? "MOD 压缩包|*.zip;*.7z;*.rar|所有文件|*.*" : pickFilter;
                                try { if (!string.IsNullOrEmpty(pickInitial) && Directory.Exists(pickInitial)) dlg.InitialDirectory = pickInitial; } catch { }
                                if (dlg.ShowDialog(Host) == DialogResult.OK)
                                {
                                    string picked = new JavaScriptSerializer().Serialize(dlg.FileName);
                                    string pickedTarget = string.IsNullOrEmpty(pickTarget) ? "null" : new JavaScriptSerializer().Serialize(pickTarget);
                                    View.CoreWebView2.ExecuteScriptAsync("window.__zzzPick && window.__zzzPick(" + picked + "," + pickedTarget + ")");
                                }
                                return;
                            }
                            // 其余命令转发给 PowerShell 后端
                            if (Bridge != null && !Bridge.HasExited)
                            {
                                Log("fwd " + msg.Substring(0, Math.Min(90, msg.Length)));
                                WriteBridgeLine(Bridge, msg);
                            }
                        }
                        catch (Exception ex) { Log("msg err " + ex.Message); }
                    };

                    string target = new Uri(Path.GetFullPath(html)).AbsoluteUri;
                    View.CoreWebView2.Navigate(target);
                    Log("navigate " + target);

                    if (!string.IsNullOrEmpty(dump))
                    {
                        var dt = new System.Windows.Forms.Timer();
                        dt.Interval = 9000;
                        dt.Tick += async (o3, e3) =>
                        {
                            dt.Stop();
                            try
                            {
                                string r = await View.CoreWebView2.ExecuteScriptAsync(
                                    "JSON.stringify({wp:document.querySelectorAll('.wp').length,h:(document.querySelector('.wp')||{offsetHeight:0}).offsetHeight,pv:(document.querySelector('.wp .pv')||{offsetHeight:-1}).offsetHeight,pvH:(document.querySelector('.wp .pv')?getComputedStyle(document.querySelector('.wp .pv')).height:'none'),tH:(document.querySelector('.wp .t')?getComputedStyle(document.querySelector('.wp .t')).height:'none'),disp:(document.querySelector('.wp')?getComputedStyle(document.querySelector('.wp')).display:'none'),body:document.querySelector('#wpList').scrollHeight,html:document.querySelector('#wpList').innerHTML.slice(0,600)})");
                                Log("dump " + r);
                            }
                            catch (Exception ex) { Log("dump err " + ex.Message); }
                        };
                        dt.Start();
                    }

                    if (!string.IsNullOrEmpty(testJs))
                    {
                        var t = new System.Windows.Forms.Timer();
                        t.Interval = 9000;
                        t.Tick += async (o2, e2) =>
                        {
                            t.Stop();
                            try
                            {
                                string r = await View.CoreWebView2.ExecuteScriptAsync(testJs);
                                Log("testjs result " + r);
                            }
                            catch (Exception ex) { Log("testjs err " + ex.Message); }
                        };
                        t.Start();
                    }
                }
                catch (Exception ex)
                {
                    Log("INIT FAIL " + ex);
                    MessageBox.Show("WebView2 初始化失败:\r\n" + ex.Message, "绝区零 MOD 管理器");
                }
            };

            Application.Run(Host);
        }

        static void WriteBridgeLine(Process bridge, string msg)
        {
            // 目标 .NET 没有 StandardInputEncoding；直接写 UTF-8 字节，中文路径不会转成败码。
            byte[] data = Encoding.UTF8.GetBytes(msg + "\n");
            bridge.StandardInput.BaseStream.Write(data, 0, data.Length);
            bridge.StandardInput.BaseStream.Flush();
        }

        static void StartBridge(string psPath)
        {
            if (string.IsNullOrEmpty(psPath))
            {
                Log("no --ps, bridge disabled");
                return;
            }
            try
            {
                var psi = new ProcessStartInfo();
                psi.FileName = "powershell.exe";
                psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -File \"" + psPath + "\" -Bridge";
                psi.UseShellExecute = false;
                psi.CreateNoWindow = true;
                psi.RedirectStandardInput = true;
                psi.RedirectStandardOutput = true;
                psi.RedirectStandardError = true;
                psi.StandardOutputEncoding = Encoding.UTF8;
                Bridge = Process.Start(psi);
                // 后端会做目录遍历与解压；降低 CPU 调度优先级，避免抢占桌面和鼠标响应。
                try { Bridge.PriorityClass = ProcessPriorityClass.BelowNormal; } catch { }
                Log("bridge started pid=" + Bridge.Id);

                var reader = new System.Threading.Thread(() =>
                {
                    try
                    {
                        string line;
                        while ((line = Bridge.StandardOutput.ReadLine()) != null)
                        {
                            if (line.Length == 0) continue;
                            if (line[0] != '{') { Log("bridge-nonjson " + line.Substring(0, Math.Min(80, line.Length))); continue; }
                            string payload = line;
                            try
                            {
                                Host.BeginInvoke((Action)(() =>
                                {
                                    try
                                    {
                                        Log("push " + payload.Substring(0, Math.Min(120, payload.Length)));
                                        var task = View.CoreWebView2.ExecuteScriptAsync("window.__zzzApi && window.__zzzApi(" + payload + ")");
                                        task.ContinueWith(t =>
                                        {
                                            if (t.IsFaulted)
                                            {
                                                var ex = t.Exception != null ? t.Exception.GetBaseException() : null;
                                                Log("push fail " + (ex != null ? ex.Message : "unknown"));
                                            }
                                        }, TaskScheduler.Default);
                                    }
                                    catch (Exception ex) { Log("push err " + ex.Message); }
                                }));
                            }
                            catch { }
                        }
                        Log("bridge stdout closed");
                    }
                    catch (Exception ex) { Log("bridge reader err " + ex.Message); }
                });
                reader.IsBackground = true;
                reader.Start();

                var errReader = new System.Threading.Thread(() =>
                {
                    try
                    {
                        string line;
                        while ((line = Bridge.StandardError.ReadLine()) != null)
                        {
                            if (line.Trim().Length == 0) continue;
                            Log("bridge-stderr " + line.Substring(0, Math.Min(160, line.Length)));
                        }
                    }
                    catch { }
                });
                errReader.IsBackground = true;
                errReader.Start();
            }
            catch (Exception ex) { Log("bridge start fail " + ex.Message); }
        }

        static string GetArg(string[] a, string key)
        {
            for (int i = 0; i < a.Length - 1; i++) if (a[i] == key) return a[i + 1];
            return null;
        }
    }
}
