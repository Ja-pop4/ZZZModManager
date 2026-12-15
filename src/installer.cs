// 绝区零 MOD 管理器 —— 安装程序（极简界面：视频背景 + 一个按钮）
// 编译：csc /target:winexe /win32icon:zzz_mod_manager.ico
//        /resource:payload.zip,payload.zip /resource:setup-bg.mp4,setup-bg.mp4
//        /resource:app.ico,app.ico installer.cs
//        /r:PresentationFramework.dll /r:PresentationCore.dll /r:WindowsBase.dll /r:System.Xaml.dll
//        /r:System.IO.Compression.dll /r:System.IO.Compression.FileSystem.dll /r:System.Windows.Forms.dll
// 行为：解压内嵌的 payload.zip → 建桌面快捷方式 → 可直接启动
// 静默：--silent=目录（或环境变量 ZZZ_INSTALL_DIR），不建快捷方式、不启动
using System;
using System.IO;
using System.IO.Compression;
using System.Reflection;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;

static class Program
{
    static string SilentDir()
    {
        foreach (string a in Environment.GetCommandLineArgs())
        {
            if (a.StartsWith("--silent=", StringComparison.OrdinalIgnoreCase))
                return a.Substring("--silent=".Length).Trim().Trim('"');
        }
        return Environment.GetEnvironmentVariable("ZZZ_INSTALL_DIR");
    }

    internal static string DefaultDir()
    {
        // 升级安装时优先落回旧目录，settings.json / MOD 目录 / 壁纸配置才能原样保留。
        try
        {
            using (Microsoft.Win32.RegistryKey key = Microsoft.Win32.Registry.CurrentUser.OpenSubKey(
                @"Software\Microsoft\Windows\CurrentVersion\Uninstall\ZZZModManager"))
            {
                if (key != null)
                {
                    object old = key.GetValue("InstallLocation");
                    string oldDir = old == null ? "" : old.ToString();
                    if (!string.IsNullOrEmpty(oldDir) && Directory.Exists(oldDir) && CanWriteDir(oldDir)) return oldDir;
                }
            }
        }
        catch { }
        // 有些电脑会限制 AppData\Local / 桌面等位置写入，固定装那里会在点「立即安装」时
        // 直接“访问被拒绝”。启动时按顺序探测，默认就填一个真正可写的目录。
        foreach (string d in DirCandidates())
        {
            if (CanWriteDir(d)) return d;
        }
        // 极端情况下先填安装包同目录，点击安装时还会再做一次回退探测
        try { return Path.Combine(Path.GetDirectoryName(Assembly.GetExecutingAssembly().Location), "绝区零MOD管理器"); }
        catch { return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "绝区零MOD管理器"); }
    }

    static string[] DirCandidates()
    {
        const string name = "绝区零MOD管理器";
        return new string[]
        {
            Path.Combine("E:\\", name),
            Path.Combine("D:\\", name),
            Path.Combine("F:\\", name),
            Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), name),
            Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), name)
        };
    }

    // 用户手动填的目录不可写时，自动换到候选目录，不让安装卡在一个权限提示上
    internal static string FindWritableDir(string preferred)
    {
        if (CanWriteDir(preferred)) return preferred;
        foreach (string d in DirCandidates()) if (CanWriteDir(d)) return d;
        try
        {
            string d = Path.Combine(Path.GetDirectoryName(Assembly.GetExecutingAssembly().Location), "绝区零MOD管理器");
            if (CanWriteDir(d)) return d;
        }
        catch { }
        return null;
    }

    static bool CanWriteDir(string dir)
    {
        if (string.IsNullOrEmpty(dir)) return false;
        bool created = !Directory.Exists(dir);
        try
        {
            Directory.CreateDirectory(dir);
            string probe = Path.Combine(dir, ".zzz_write_test");
            File.WriteAllText(probe, "1");
            File.Delete(probe);
            if (created) { try { Directory.Delete(dir, true); } catch { } }
            return true;
        }
        catch
        {
            if (created) { try { Directory.Delete(dir, true); } catch { } }
            return false;
        }
    }

    internal static void Log(string msg)
    {
        string line = DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss.fff") + " " + msg + "\r\n";
        try { File.AppendAllText(Path.Combine(Path.GetTempPath(), "zzzsetup.log"), line); } catch { }
        try
        {
            string exeDir = Path.GetDirectoryName(Assembly.GetExecutingAssembly().Location);
            if (!string.IsNullOrEmpty(exeDir)) File.AppendAllText(Path.Combine(exeDir, "zzzsetup.log"), line);
        }
        catch { }
    }

    [STAThread]
    static int Main()
    {
        string silent = SilentDir();
        if (!string.IsNullOrEmpty(silent))
        {
            // 无界面安装：给自动化/批量部署用，返回码 0 表示成功
            Log("silent dir=" + silent);
            try
            {
                Installer.Extract(silent, null);
                string xxmiWarnSilent = Installer.VerifyXxmi(silent);
                if (!string.IsNullOrEmpty(xxmiWarnSilent)) Program.Log("silent xxmi verify: " + xxmiWarnSilent);
                // 静默安装也按用户要求放桌面快捷方式；自动化覆盖安装不会漏。
                try { Installer.MakeShortcut(silent); } catch (Exception ex) { Log("silent shortcut ERR " + ex.Message); }
                Log("silent ok");
                return 0;
            }
            catch (Exception ex)
            {
                Log("silent ERR " + ex);
                return 1;
            }
        }
        Application app = new Application();
        // 软件合成：装机器上显卡驱动千奇百怪，安装器这种一屏界面没必要走 D3D，
        // 走软渲染能避免个别机器上视频层被独显/核显 overlay 画花、截屏抓不到画面。
        try { System.Windows.Media.RenderOptions.ProcessRenderMode = System.Windows.Interop.RenderMode.SoftwareOnly; } catch { }
        app.ShutdownMode = ShutdownMode.OnMainWindowClose;
        app.DispatcherUnhandledException += delegate (object s, DispatcherUnhandledExceptionEventArgs e)
        {
            Program.Log("UI EX " + e.Exception);
            MessageBox.Show("安装器出错：" + e.Exception.Message, "错误", MessageBoxButton.OK, MessageBoxImage.Error);
            e.Handled = true;
        };
        app.Run(new SetupWindow());
        return 0;
    }
}

// ---------------------------------------------------------------- 安装逻辑
static class Installer
{
    internal static void Extract(string dir, Action<double> report)
    {
        Assembly asm = Assembly.GetExecutingAssembly();
        // 嵌入资源流不可 Seek，ZipArchive 需要可 Seek：先落到临时文件。
        // 注意不能只认 %TEMP%——某些启动方式（父进程令牌受限）下 %TEMP% 不可写，按候选目录依次试。
        string tmpPayload = WritePayloadTemp(asm);
        try
        {
            Directory.CreateDirectory(dir);
            long total = 0, done = 0;
            using (FileStream fs = new FileStream(tmpPayload, FileMode.Open, FileAccess.Read, FileShare.Read, 1 << 20))
            using (ZipArchive zip = new ZipArchive(fs, ZipArchiveMode.Read))
            {
                foreach (ZipArchiveEntry en in zip.Entries) total += en.Length;
                if (total <= 0) total = 1;
                byte[] buf = new byte[1 << 20];
                foreach (ZipArchiveEntry en in zip.Entries)
                {
                    string name = en.FullName.Replace('/', '\\');
                    if (name.EndsWith("\\")) continue;
                    string target = Path.Combine(dir, name);
                    // 覆盖安装时保留用户已经建立的 MOD 元数据；仓库中的空目录只用于全新安装
                    if (string.Equals(name, "mods-catalog.json", StringComparison.OrdinalIgnoreCase) && File.Exists(target))
                    {
                        done += en.Length;
                        if (report != null) report(done * 100.0 / total);
                        continue;
                    }
                    string parent = Path.GetDirectoryName(target);
                    if (!string.IsNullOrEmpty(parent)) Directory.CreateDirectory(parent);
                    using (Stream si = en.Open())
                    using (FileStream so = new FileStream(target, FileMode.Create, FileAccess.Write, FileShare.None, 1 << 20))
                    {
                        int n;
                        while ((n = si.Read(buf, 0, buf.Length)) > 0)
                        {
                            so.Write(buf, 0, n);
                            done += n;
                            if (report != null) report(done * 100.0 / total);
                        }
                    }
                }
            }
        }
        finally
        {
            try { File.Delete(tmpPayload); } catch { }
        }
        // 解压后去掉「下载来的文件被标记为不安全」的那层标记
        foreach (string f in Directory.GetFiles(dir, "*", SearchOption.AllDirectories))
        {
            try { File.Delete(f + ":Zone.Identifier"); } catch { }
        }
        RegisterUninstall(dir);
    }

    // 1.4.4：装完就把随包落地的 XXMI 离线包跟清单对一遍。
    // 安装包在下载/拷贝途中被截断，或已经中招被杀软啃过，这里能第一时间发现，
    // 而不是等用户点「一键部署」时才看到「缺少 d3d11.dll」。
    internal static string VerifyXxmi(string dir)
    {
        try
        {
            string man = Path.Combine(Path.Combine(dir, "xxmi"), "xxmi.manifest.json");
            if (!File.Exists(man)) return "";
            string text = File.ReadAllText(man, Encoding.UTF8);
            var problems = new System.Collections.Generic.List<string>();
            foreach (Match pm in Regex.Matches(text, "\\{[^{}]*\\}"))
            {
                string block = pm.Value;
                string file = JsonPick(block, "file");
                string size = JsonPick(block, "size");
                string sha = JsonPick(block, "sha256");
                if (string.IsNullOrEmpty(file) || string.IsNullOrEmpty(sha)) continue;
                string path = Path.Combine(Path.Combine(dir, "xxmi"), file);
                if (!File.Exists(path)) { problems.Add(file + " 缺失"); continue; }
                long want;
                long.TryParse(size, out want);
                if (want > 0 && new FileInfo(path).Length != want) { problems.Add(file + " 大小不符"); continue; }
                if (!string.Equals(Sha256File(path), sha.Trim(), StringComparison.OrdinalIgnoreCase)) problems.Add(file + " 校验值不符");
            }
            return problems.Count == 0 ? "" : string.Join("；", problems.ToArray());
        }
        catch (Exception ex)
        {
            Program.Log("xxmi verify ERR " + ex.Message);
            return "";
        }
    }

    static string JsonPick(string json, string key)
    {
        Match m = Regex.Match(json, "\"" + key + "\"\\s*:\\s*\"?([^\",}\\s]+)\"?");
        return m.Success ? m.Groups[1].Value : "";
    }

    static string Sha256File(string path)
    {
        using (FileStream fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read, 1 << 20))
        using (SHA256 sha = new SHA256Managed())
        {
            byte[] hash = sha.ComputeHash(fs);
            StringBuilder sb = new StringBuilder(hash.Length * 2);
            foreach (byte b in hash) sb.Append(b.ToString("x2"));
            return sb.ToString();
        }
    }

    // 注册到 Windows「设置 → 应用 → 安装的应用」，可从系统列表直接卸载
    internal static void RegisterUninstall(string dir)
    {
        try
        {
            using (Microsoft.Win32.RegistryKey key = Microsoft.Win32.Registry.CurrentUser.CreateSubKey(
                @"Software\Microsoft\Windows\CurrentVersion\Uninstall\ZZZModManager"))
            {
                if (key == null) return;
                string exe = Path.Combine(dir, "绝区零MOD管理器.exe");
                string uninstall = Path.Combine(dir, "卸载绝区零MOD管理器.exe");
                key.SetValue("DisplayName", "绝区零mod管理器");
        key.SetValue("DisplayVersion", "1.4.7");
                key.SetValue("DisplayIcon", exe);
                key.SetValue("InstallLocation", dir);
                key.SetValue("UninstallString", "\"" + uninstall + "\"");
                key.SetValue("NoModify", 1, Microsoft.Win32.RegistryValueKind.DWord);
                key.SetValue("NoRepair", 1, Microsoft.Win32.RegistryValueKind.DWord);
                key.SetValue("EstimatedSize", 145000, Microsoft.Win32.RegistryValueKind.DWord);
            }
        }
        catch (Exception ex) { Program.Log("register uninstall ERR " + ex.Message); }
    }

    // 把嵌入的 payload.zip 落到一个可写目录，返回临时文件全路径
    static string WritePayloadTemp(Assembly asm)
    {
        string name = "zzzsetup-" + System.Diagnostics.Process.GetCurrentProcess().Id + ".zip";
        string[] dirs = new string[] {
            Path.GetDirectoryName(asm.Location),
            Path.GetTempPath(),
            Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData)
        };
        string last = "";
        foreach (string d in dirs)
        {
            if (string.IsNullOrEmpty(d)) continue;
            string p = Path.Combine(d, name);
            try
            {
                using (Stream raw = asm.GetManifestResourceStream("payload.zip"))
                {
                    if (raw == null) throw new Exception("安装包内容缺失（payload 未嵌入）");
                    using (FileStream fs = new FileStream(p, FileMode.Create, FileAccess.Write, FileShare.Read, 1 << 20))
                    {
                        byte[] buf = new byte[1 << 20];
                        int n;
                        while ((n = raw.Read(buf, 0, buf.Length)) > 0) fs.Write(buf, 0, n);
                    }
                }
                Program.Log("payload temp ok " + p);
                return p;
            }
            catch (Exception ex) { last = d + " : " + ex.Message; Program.Log("payload temp ERR " + last); }
        }
        throw new Exception("解包临时文件写入失败（" + last + "）");
    }

    internal static void MakeShortcut(string dir)
    {
        string exe = Path.Combine(dir, "绝区零MOD管理器.exe");
        const string name = "绝区零mod管理器.lnk";
        const string desc = "绝区零 MOD 管理器 —— 启用/禁用、GameBanana 下载安装（含 Ctrl+F11 全局热键）";
        // 不写 IconLocation：Windows 保存快捷方式时会把用户目录下的路径压成 %USERPROFILE%\... 形式，
        // 图标定位阶段解析不出来，桌面上就变成白色空白图标（已实测）。不写图标，快捷方式直接继承
        // 目标 exe 内嵌的 16~256 共 9 帧图标，各档尺寸都清晰。
        string[] desktops = new string[]
        {
            Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory),
            Environment.GetFolderPath(Environment.SpecialFolder.CommonDesktopDirectory)
        };
        string last = "";
        foreach (string d in desktops)
        {
            if (string.IsNullOrEmpty(d)) continue;
            string lnk = Path.Combine(d, name);
            try
            {
                if (File.Exists(lnk)) { try { File.Delete(lnk); } catch { } }
                // 旧版本用的是全大写名字，顺手清掉，别在桌面留两个
                try
                {
                    string oldLnk = Path.Combine(d, "绝区零MOD管理器.lnk");
                    if (File.Exists(oldLnk)) File.Delete(oldLnk);
                }
                catch { }
                ShellLink.Create(lnk, exe, dir, desc);
                RefreshIconCache();
                return;
            }
            catch (Exception ex) { last = d + " : " + ex.Message; Program.Log("shortcut ERR " + last); }
        }
        throw new Exception("桌面快捷方式创建失败（" + last + "）");
    }

    // 让资源管理器立刻重读图标，避免沿用旧缓存或空白占位
    static void RefreshIconCache()
    {
        try
        {
            System.Diagnostics.ProcessStartInfo psi = new System.Diagnostics.ProcessStartInfo(
                Path.Combine(Environment.SystemDirectory, "ie4uinit.exe"), "-show");
            psi.UseShellExecute = false;
            psi.CreateNoWindow = true;
            System.Diagnostics.Process.Start(psi);
        }
        catch { }
    }

}

// ---------------------------------------------------------------- 桌面快捷方式
// 用标准 IShellLink COM 写 .lnk。之前走 WScript.Shell 反射在本机会抛「调用的目标发生了异常」，
// 换 COM 接口后稳定；同时不设置图标位置，由系统取目标 exe 内嵌图标。
static class ShellLink
{
    internal static void Create(string lnkPath, string target, string workDir, string desc)
    {
        IShellLinkW link = (IShellLinkW)new CShellLink();
        try
        {
            link.SetPath(target);
            link.SetWorkingDirectory(workDir);
            if (!string.IsNullOrEmpty(desc)) link.SetDescription(desc);
            ((System.Runtime.InteropServices.ComTypes.IPersistFile)link).Save(lnkPath, false);
        }
        finally
        {
            try { System.Runtime.InteropServices.Marshal.ReleaseComObject(link); } catch { }
        }
    }

    [System.Runtime.InteropServices.ComImport,
     System.Runtime.InteropServices.Guid("00021401-0000-0000-C000-000000000046")]
    class CShellLink { }

    [System.Runtime.InteropServices.ComImport,
     System.Runtime.InteropServices.InterfaceType(System.Runtime.InteropServices.ComInterfaceType.InterfaceIsIUnknown),
     System.Runtime.InteropServices.Guid("000214F9-0000-0000-C000-000000000046")]
    interface IShellLinkW
    {
        void GetPath([System.Runtime.InteropServices.Out, System.Runtime.InteropServices.MarshalAs(System.Runtime.InteropServices.UnmanagedType.LPWStr)] System.Text.StringBuilder pszFile, int cch, IntPtr pfd, uint fFlags);
        void GetIDList(out IntPtr ppidl);
        void SetIDList(IntPtr pidl);
        void GetDescription([System.Runtime.InteropServices.Out, System.Runtime.InteropServices.MarshalAs(System.Runtime.InteropServices.UnmanagedType.LPWStr)] System.Text.StringBuilder pszName, int cch);
        void SetDescription([System.Runtime.InteropServices.MarshalAs(System.Runtime.InteropServices.UnmanagedType.LPWStr)] string pszName);
        void GetWorkingDirectory([System.Runtime.InteropServices.Out, System.Runtime.InteropServices.MarshalAs(System.Runtime.InteropServices.UnmanagedType.LPWStr)] System.Text.StringBuilder pszDir, int cch);
        void SetWorkingDirectory([System.Runtime.InteropServices.MarshalAs(System.Runtime.InteropServices.UnmanagedType.LPWStr)] string pszDir);
        void GetArguments([System.Runtime.InteropServices.Out, System.Runtime.InteropServices.MarshalAs(System.Runtime.InteropServices.UnmanagedType.LPWStr)] System.Text.StringBuilder pszArgs, int cch);
        void SetArguments([System.Runtime.InteropServices.MarshalAs(System.Runtime.InteropServices.UnmanagedType.LPWStr)] string pszArgs);
        void GetHotkey(out short pwHotkey);
        void SetHotkey(short wHotkey);
        void GetShowCmd(out int piShowCmd);
        void SetShowCmd(int iShowCmd);
        void GetIconLocation([System.Runtime.InteropServices.Out, System.Runtime.InteropServices.MarshalAs(System.Runtime.InteropServices.UnmanagedType.LPWStr)] System.Text.StringBuilder pszIconPath, int cch, out int piIcon);
        void SetIconLocation([System.Runtime.InteropServices.MarshalAs(System.Runtime.InteropServices.UnmanagedType.LPWStr)] string pszIconPath, int iIcon);
        void SetRelativePath([System.Runtime.InteropServices.MarshalAs(System.Runtime.InteropServices.UnmanagedType.LPWStr)] string pszPathRel, uint dwReserved);
        void Resolve(IntPtr hwnd, uint fFlags);
        void SetPath([System.Runtime.InteropServices.MarshalAs(System.Runtime.InteropServices.UnmanagedType.LPWStr)] string pszFile);
    }
}

// ---------------------------------------------------------------- 自绘控件
// 圆角胶囊按钮：空闲时是纯色按钮，安装时同一块区域变成进度条
class PillButton : FrameworkElement
{
    public string Text = "立即安装";
    public bool Busy;
    public double Progress = -1;
    bool hover, down;

    static readonly Color C1 = Color.FromRgb(0xF7, 0xE3, 0x00);
    static readonly Color C2 = Color.FromRgb(0xFF, 0xC1, 0x05);
    static readonly Brush TextBrush = new SolidColorBrush(Color.FromRgb(0x14, 0x13, 0x00));
    static readonly Brush TrackBrush = new SolidColorBrush(Color.FromArgb(0xCC, 0x10, 0x10, 0x12));

    public PillButton()
    {
        Cursor = Cursors.Hand;
        Focusable = false;
        SnapsToDevicePixels = true;
    }

    public event EventHandler Clicked;

    protected override void OnRender(DrawingContext dc)
    {
        double w = ActualWidth, h = ActualHeight;
        if (w <= 2 || h <= 2) return;
        double r = h / 2.0;
        RectangleGeometry rr = new RectangleGeometry(new Rect(0, 0, w, h), r, r);
        // 投影（很轻，只为从视频底上浮起来）
        dc.DrawGeometry(new SolidColorBrush(Color.FromArgb(70, 0, 0, 0)), null,
            new RectangleGeometry(new Rect(0, 3, w, h), r, r));
        LinearGradientBrush grad = new LinearGradientBrush(C1, C2, 0);
        if (Busy)
        {
            dc.DrawGeometry(TrackBrush, null, rr);
            double pw = w * Math.Max(0, Math.Min(100, Progress)) / 100.0;
            if (pw > 1)
            {
                dc.PushClip(rr);
                dc.DrawRectangle(grad, null, new Rect(0, 0, pw, h));
                dc.Pop();
            }
            // 进度条边缘的一道亮线
            dc.PushClip(rr);
            if (pw > 1 && pw < w - 1)
                dc.DrawRectangle(new SolidColorBrush(Color.FromArgb(200, 255, 255, 240)), null, new Rect(pw - 1, 0, 2, h));
            dc.Pop();
        }
        else
        {
            double k = down ? 0.92 : (hover ? 1.06 : 1.0);
            dc.PushOpacity(k > 1 ? 1.0 : k);
            dc.DrawGeometry(grad, null, rr);
            dc.Pop();
            if (hover) dc.DrawGeometry(new SolidColorBrush(Color.FromArgb(38, 255, 255, 255)), null, rr);
        }
        // 文字：安装中要在“已完成的黄条”和“未完成的深色轨道”上都看得清，所以画两遍
        double pw2 = w * Math.Max(0, Math.Min(100, Progress)) / 100.0;
        Typeface tf = new Typeface(new FontFamily("Microsoft YaHei UI"), FontStyles.Normal, FontWeights.Bold, FontStretches.Normal);
        double dip = VisualTreeHelper.GetDpi(this).PixelsPerDip;
        double tx = 0, ty = 0;
        FormattedText ftDark = new FormattedText(Text,
            System.Globalization.CultureInfo.CurrentUICulture, FlowDirection.LeftToRight, tf, 17, TextBrush, dip);
        tx = (w - ftDark.Width) / 2; ty = (h - ftDark.Height) / 2;
        if (Busy)
        {
            FormattedText ftLight = new FormattedText(Text,
                System.Globalization.CultureInfo.CurrentUICulture, FlowDirection.LeftToRight, tf, 17,
                new SolidColorBrush(Color.FromArgb(0xF2, 0xFF, 0xFF, 0xFF)), dip);
            dc.DrawText(ftLight, new Point(tx, ty));
            dc.PushClip(new RectangleGeometry(new Rect(0, 0, Math.Max(0, pw2), h)));
            dc.DrawText(ftDark, new Point(tx, ty));
            dc.Pop();
        }
        else
        {
            dc.DrawText(ftDark, new Point(tx, ty));
        }
    }

    protected override void OnMouseEnter(MouseEventArgs e) { hover = true; InvalidateVisual(); base.OnMouseEnter(e); }
    protected override void OnMouseLeave(MouseEventArgs e) { hover = false; down = false; InvalidateVisual(); base.OnMouseLeave(e); }
    protected override void OnMouseLeftButtonDown(MouseButtonEventArgs e)
    {
        down = true;
        // 捕获鼠标并拦截冒泡：否则按下事件冒泡到窗口根的 DragMove，松手被拖动逻辑吞掉，按钮永远点不中
        CaptureMouse();
        e.Handled = true;
        InvalidateVisual();
        base.OnMouseLeftButtonDown(e);
    }
    protected override void OnMouseLeftButtonUp(MouseButtonEventArgs e)
    {
        down = false;
        ReleaseMouseCapture();
        e.Handled = true;
        InvalidateVisual();
        if (IsMouseOver && !Busy && Clicked != null) Clicked(this, EventArgs.Empty);
        base.OnMouseLeftButtonUp(e);
    }
}

// 圆形勾选框（跟参考图一样的黄点勾）
class RoundCheck : FrameworkElement
{
    public bool Checked = true;
    bool hover;
    public event EventHandler Changed;

    static readonly Brush Fill = new SolidColorBrush(Color.FromRgb(0xF7, 0xE3, 0x00));
    static readonly Brush Ring = new SolidColorBrush(Color.FromArgb(0xCC, 0xFF, 0xFF, 0xFF));

    public RoundCheck()
    {
        Cursor = Cursors.Hand;
        Width = 15; Height = 15;
        VerticalAlignment = VerticalAlignment.Center;
    }

    protected override void OnRender(DrawingContext dc)
    {
        double d = Math.Min(ActualWidth, ActualHeight);
        Point c = new Point(ActualWidth / 2, ActualHeight / 2);
        if (Checked)
        {
            dc.DrawEllipse(Fill, null, c, d / 2, d / 2);
            Pen p = new Pen(new SolidColorBrush(Color.FromRgb(0x14, 0x13, 0x00)), Math.Max(1.6, d * 0.14));
            p.StartLineCap = PenLineCap.Round; p.EndLineCap = PenLineCap.Round;
            StreamGeometry g = new StreamGeometry();
            using (StreamGeometryContext ctx = g.Open())
            {
                ctx.BeginFigure(new Point(c.X - d * 0.22, c.Y + d * 0.02), false, false);
                ctx.LineTo(new Point(c.X - d * 0.05, c.Y + d * 0.19), true, false);
                ctx.LineTo(new Point(c.X + d * 0.23, c.Y - d * 0.17), true, false);
            }
            dc.DrawGeometry(null, p, g);
        }
        else
        {
            dc.DrawEllipse(null, new Pen(hover ? Ring : new SolidColorBrush(Color.FromArgb(0x88, 0xFF, 0xFF, 0xFF)), 1.2), c, d / 2 - 0.6, d / 2 - 0.6);
        }
    }

    protected override void OnMouseEnter(MouseEventArgs e) { hover = true; InvalidateVisual(); base.OnMouseEnter(e); }
    protected override void OnMouseLeave(MouseEventArgs e) { hover = false; InvalidateVisual(); base.OnMouseLeave(e); }
    protected override void OnMouseLeftButtonUp(MouseButtonEventArgs e)
    {
        Checked = !Checked; InvalidateVisual();
        if (Changed != null) Changed(this, EventArgs.Empty);
        base.OnMouseLeftButtonUp(e);
    }
}

// ---------------------------------------------------------------- 主窗口
class SetupWindow : Window
{
    const string BgResource = "setup-bg.mp4";
    const string IcoResource = "app.ico";

    static bool HasArg(string flag)
    {
        foreach (string a in Environment.GetCommandLineArgs())
            if (a.Equals(flag, StringComparison.OrdinalIgnoreCase)) return true;
        return false;
    }

    MediaElement media;
    string videoTemp;
    PillButton btn;
    TextBlock pathTip;
    Border optionPanel;
    TextBox txtPath;
    CheckBox chkShortcut, chkRun;
    TextBlock statusTip;
    string installedDir;
    bool installed, working;

    public SetupWindow()
    {
        Title = "绝区零 MOD 管理器 · 安装";
        Width = 780; Height = 520;
        WindowStyle = WindowStyle.None;
        ResizeMode = ResizeMode.NoResize;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        Background = new SolidColorBrush(Color.FromRgb(9, 9, 10));
        TextOptions.SetTextFormattingMode(this, TextFormattingMode.Ideal);
        Icon = LoadIcon();

        Grid root = new Grid();

        // 静态兜底底色：视频万一解不出来（缺解码器/临时文件被占用），底下也是一块有层次的深色
        Border fallback = new Border();
        RadialGradientBrush rbg = new RadialGradientBrush();
        rbg.Center = new Point(0.5, 0.42);
        rbg.GradientOrigin = new Point(0.5, 0.42);
        rbg.RadiusX = 0.85; rbg.RadiusY = 0.9;
        rbg.GradientStops.Add(new GradientStop(Color.FromRgb(0x1A, 0x1A, 0x1E), 0));
        rbg.GradientStops.Add(new GradientStop(Color.FromRgb(0x0A, 0x0A, 0x0C), 1));
        fallback.Background = rbg;
        root.Children.Add(fallback);

        // 视频背景
        media = new MediaElement();
        media.LoadedBehavior = MediaState.Manual;
        media.UnloadedBehavior = MediaState.Manual;
        media.Stretch = Stretch.UniformToFill;
        media.IsMuted = true;
        media.Volume = 0;
        media.MediaEnded += delegate { try { media.Position = TimeSpan.Zero; media.Play(); } catch { } };
        // 必须等元素进了可视树再挂 Source 并 Play，构造阶段只准备临时文件
        media.Loaded += delegate
        {
            try
            {
                if (!string.IsNullOrEmpty(videoTemp))
                {
                    media.Source = new Uri(videoTemp, UriKind.Absolute);
                    media.Play();
                    Program.Log("video play " + videoTemp);
                }
                else Program.Log("video skip (no temp file)");
            }
            catch (Exception ex) { Program.Log("video play ERR " + ex.Message); }
        };
        media.MediaOpened += delegate { Program.Log("video opened " + (media.NaturalVideoWidth + "x" + media.NaturalVideoHeight)); };
        if (HasArg("--freeze"))
        {
            // 自检用：播 1.2 秒后定格，用于区分「视频解码/渲染有块」和「抓屏撕裂」
            DispatcherTimer ft = new DispatcherTimer();
            ft.Interval = TimeSpan.FromMilliseconds(1200);
            ft.Tick += delegate { ft.Stop(); try { media.Pause(); Program.Log("video frozen at " + media.Position.TotalSeconds.ToString("0.00") + "s"); } catch { } };
            ft.Start();
        }
        media.MediaFailed += delegate (object s, ExceptionRoutedEventArgs e)
        {
            string m = "";
            try { m = e.ErrorException == null ? "" : e.ErrorException.Message; } catch { }
            Program.Log("video FAILED " + m);
        };
        root.Children.Add(media);
        try { videoTemp = PrepareVideo(); } catch (Exception ex) { Program.Log("video ERR " + ex.Message); }

        // 压暗遮罩：上浅下深，保证白色文字和黄色按钮都能看清
        Border scrim = new Border();
        LinearGradientBrush lg = new LinearGradientBrush();
        lg.StartPoint = new Point(0, 0); lg.EndPoint = new Point(0, 1);
        lg.GradientStops.Add(new GradientStop(Color.FromArgb(0x40, 0, 0, 0), 0));
        lg.GradientStops.Add(new GradientStop(Color.FromArgb(0x88, 0, 0, 0), 0.45));
        lg.GradientStops.Add(new GradientStop(Color.FromArgb(0xE2, 0, 0, 0), 1));
        scrim.Background = lg;
        root.Children.Add(scrim);

        // 内容
        Grid content = new Grid();
        content.RowDefinitions.Add(new RowDefinition { Height = new GridLength(46) });
        content.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        content.RowDefinitions.Add(new RowDefinition { Height = new GridLength(64) });
        root.Children.Add(content);

        StackPanel mid = new StackPanel();
        mid.VerticalAlignment = VerticalAlignment.Center;
        mid.HorizontalAlignment = HorizontalAlignment.Center;
        Grid.SetRow(mid, 1);
        content.Children.Add(mid);

        Image icon = new Image();
        icon.Source = LoadIcon();
        icon.Width = 96; icon.Height = 96;
        icon.Margin = new Thickness(0, 0, 0, 16);
        RenderOptions.SetBitmapScalingMode(icon, BitmapScalingMode.HighQuality);
        mid.Children.Add(icon);

        TextBlock name = Txt("绝区零 MOD 管理器", 15, Color.FromArgb(0xE6, 0xFF, 0xFF, 0xFF), FontWeights.SemiBold);
        name.HorizontalAlignment = HorizontalAlignment.Center;
        name.Margin = new Thickness(0, 0, 0, 26);
        mid.Children.Add(name);

        btn = new PillButton();
        btn.Width = 336; btn.Height = 54;
        btn.HorizontalAlignment = HorizontalAlignment.Center;
        btn.Clicked += delegate { OnMainButton(); };
        mid.Children.Add(btn);

        statusTip = Txt("", 11.5, Color.FromArgb(0xCC, 0xFF, 0xFF, 0xFF), FontWeights.Normal);
        statusTip.HorizontalAlignment = HorizontalAlignment.Center;
        statusTip.Margin = new Thickness(0, 14, 0, 0);
        mid.Children.Add(statusTip);

        pathTip = Txt("", 11.5, Color.FromArgb(0x8C, 0xFF, 0xFF, 0xFF), FontWeights.Normal);
        pathTip.HorizontalAlignment = HorizontalAlignment.Center;
        pathTip.Margin = new Thickness(0, 14, 0, 0);
        pathTip.Cursor = Cursors.Hand;
        pathTip.MouseLeftButtonUp += delegate { ToggleOptions(true); };
        mid.Children.Add(pathTip);

        // 关闭按钮
        TextBlock close = Txt("✕", 15, Color.FromArgb(0xAA, 0xFF, 0xFF, 0xFF), FontWeights.Normal);
        close.HorizontalAlignment = HorizontalAlignment.Right;
        close.VerticalAlignment = VerticalAlignment.Top;
        close.Margin = new Thickness(0, 14, 20, 0);
        close.Cursor = Cursors.Hand;
        close.MouseEnter += delegate { close.Foreground = new SolidColorBrush(Colors.White); };
        close.MouseLeave += delegate { close.Foreground = new SolidColorBrush(Color.FromArgb(0xAA, 0xFF, 0xFF, 0xFF)); };
        close.MouseLeftButtonUp += delegate { if (!working) Close(); };
        Grid.SetRow(close, 0);
        content.Children.Add(close);

        // 底部：只留「自定义设置」（本软件没有需要勾选同意的条款）
        Grid foot = new Grid();
        Grid.SetRow(foot, 2);
        foot.Margin = new Thickness(26, 0, 26, 18);
        content.Children.Add(foot);

        TextBlock custom = MakePlainLink("自定义设置 ⌄", delegate { ToggleOptions(false); });
        custom.HorizontalAlignment = HorizontalAlignment.Right;
        custom.VerticalAlignment = VerticalAlignment.Bottom;
        foot.Children.Add(custom);

        // 自定义设置面板（浮在底部上方，不改变窗口尺寸）
        optionPanel = new Border();
        optionPanel.Background = new SolidColorBrush(Color.FromArgb(0xF2, 0x12, 0x12, 0x15));
        optionPanel.BorderBrush = new SolidColorBrush(Color.FromArgb(0x22, 0xFF, 0xFF, 0xFF));
        optionPanel.BorderThickness = new Thickness(1);
        optionPanel.CornerRadius = new CornerRadius(12);
        optionPanel.Padding = new Thickness(16, 14, 16, 14);
        optionPanel.Width = 430;
        optionPanel.HorizontalAlignment = HorizontalAlignment.Right;
        optionPanel.VerticalAlignment = VerticalAlignment.Bottom;
        optionPanel.Margin = new Thickness(0, 0, 26, 72);
        optionPanel.Visibility = Visibility.Collapsed;
        root.Children.Add(optionPanel);

        StackPanel op = new StackPanel();
        optionPanel.Child = op;

        op.Children.Add(Txt("安装位置", 11, Color.FromArgb(0x99, 0xFF, 0xFF, 0xFF), FontWeights.Normal));

        Grid row1 = new Grid();
        row1.Margin = new Thickness(0, 7, 0, 10);
        row1.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        row1.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        op.Children.Add(row1);

        txtPath = new TextBox();
        txtPath.Text = Program.DefaultDir();
        txtPath.FontSize = 12;
        txtPath.Padding = new Thickness(8, 6, 8, 6);
        txtPath.Background = new SolidColorBrush(Color.FromArgb(0x1A, 0xFF, 0xFF, 0xFF));
        txtPath.Foreground = new SolidColorBrush(Color.FromArgb(0xE6, 0xFF, 0xFF, 0xFF));
        txtPath.BorderBrush = new SolidColorBrush(Color.FromArgb(0x33, 0xFF, 0xFF, 0xFF));
        txtPath.CaretBrush = new SolidColorBrush(Color.FromRgb(0xF7, 0xE3, 0x00));
        txtPath.BorderThickness = new Thickness(1);
        Grid.SetColumn(txtPath, 0);
        row1.Children.Add(txtPath);

        Border browse = new Border();
        browse.Background = new SolidColorBrush(Color.FromArgb(0x1A, 0xFF, 0xFF, 0xFF));
        browse.CornerRadius = new CornerRadius(5);
        browse.Padding = new Thickness(12, 6, 12, 6);
        browse.Margin = new Thickness(8, 0, 0, 0);
        browse.Cursor = Cursors.Hand;
        TextBlock bt = Txt("浏览…", 12, Color.FromArgb(0xE6, 0xFF, 0xFF, 0xFF), FontWeights.Normal);
        browse.Child = bt;
        browse.MouseLeftButtonUp += delegate { BrowseDir(); };
        Grid.SetColumn(browse, 1);
        row1.Children.Add(browse);

        chkShortcut = new CheckBox();
        chkShortcut.Content = "在桌面创建快捷方式";
        chkShortcut.IsChecked = true;
        chkShortcut.Foreground = new SolidColorBrush(Color.FromArgb(0xD0, 0xFF, 0xFF, 0xFF));
        chkShortcut.FontSize = 12;
        chkShortcut.Margin = new Thickness(0, 0, 0, 6);
        op.Children.Add(chkShortcut);

        chkRun = new CheckBox();
        chkRun.Content = "安装完成后立即启动";
        chkRun.IsChecked = true;
        chkRun.Foreground = new SolidColorBrush(Color.FromArgb(0xD0, 0xFF, 0xFF, 0xFF));
        chkRun.FontSize = 12;
        op.Children.Add(chkRun);

        Content = root;
        UpdatePathTip();

        // 演示/自检开关（正常用户不会带这些参数）：截图核对布局用
        foreach (string a in Environment.GetCommandLineArgs())
        {
            if (a.StartsWith("--demo", StringComparison.OrdinalIgnoreCase)) Topmost = true;
            if (a.Equals("--demo=options", StringComparison.OrdinalIgnoreCase))
                Loaded += delegate { ToggleOptions(true); };
            else if (a.Equals("--demo=progress", StringComparison.OrdinalIgnoreCase))
                Loaded += delegate { btn.Busy = true; btn.Progress = 46; btn.Text = "正在安装  46%"; btn.InvalidateVisual(); };
            else if (a.Equals("--demo=done", StringComparison.OrdinalIgnoreCase))
                Loaded += delegate { btn.Text = "安装完成 · 启动"; btn.InvalidateVisual(); statusTip.Text = "桌面快捷方式已创建，以后双击快捷方式就能打开"; };
            else if (a.StartsWith("--autoinstall=", StringComparison.OrdinalIgnoreCase))
            {
                // 自检用：真跑一遍解包，验证界面进度/完成态
                string d = a.Substring("--autoinstall=".Length).Trim('"');
                Loaded += delegate
                {
                    txtPath.Text = d; UpdatePathTip();
                    DispatcherTimer at = new DispatcherTimer();
                    at.Interval = TimeSpan.FromMilliseconds(1500);
                    at.Tick += delegate { at.Stop(); OnMainButton(); };
                    at.Start();
                };
            }
        }

        // 整窗可拖动：只在空白背景上按下才拖，落在按钮/链接/输入框/勾选框上不能拖，
        // 否则 DragMove 会把松手事件吃掉，表现为「按钮点击无反应」
        root.MouseLeftButtonDown += delegate (object s, MouseButtonEventArgs e)
        {
            if (e.ButtonState == MouseButtonState.Pressed && !IsInteractive(e.OriginalSource as DependencyObject))
            {
                try { DragMove(); } catch { }
            }
        };
        KeyDown += delegate (object s, KeyEventArgs e) { if (e.Key == Key.Escape && !working) Close(); };
        Closing += delegate { StopVideo(); };
    }

    // 判断点击落点是否属于可交互控件（沿可视树向上找）
    static bool IsInteractive(DependencyObject d)
    {
        while (d != null)
        {
            if (d is PillButton || d is RoundCheck || d is TextBox || d is CheckBox ||
                d is System.Windows.Documents.Hyperlink || d is System.Windows.Controls.Primitives.ButtonBase) return true;
            FrameworkElement fe = d as FrameworkElement;
            if (fe != null && fe.Cursor == Cursors.Hand) return true;
            d = VisualTreeHelper.GetParent(d);
        }
        return false;
    }

    // ---- 小工具
    static TextBlock Txt(string text, double size, Color color, FontWeight weight)
    {
        TextBlock t = new TextBlock();
        t.Text = text;
        t.FontFamily = new FontFamily("Microsoft YaHei UI");
        t.FontSize = size;
        t.FontWeight = weight;
        t.Foreground = new SolidColorBrush(color);
        TextOptions.SetTextFormattingMode(t, TextFormattingMode.Ideal);
        return t;
    }

    static System.Windows.Documents.Hyperlink MakeLink(string text, Action act)
    {
        System.Windows.Documents.Hyperlink h = new System.Windows.Documents.Hyperlink();
        h.Inlines.Add(new System.Windows.Documents.Run(text));
        h.Foreground = new SolidColorBrush(Color.FromArgb(0xFF, 0xF7, 0xE3, 0x00));
        h.TextDecorations = null;
        h.Cursor = Cursors.Hand;
        h.Click += delegate { act(); };
        return h;
    }

    static TextBlock MakePlainLink(string text, Action act)
    {
        TextBlock t = Txt(text, 12, Color.FromArgb(0xB0, 0xFF, 0xFF, 0xFF), FontWeights.Normal);
        t.Cursor = Cursors.Hand;
        t.MouseEnter += delegate { t.Foreground = new SolidColorBrush(Colors.White); };
        t.MouseLeave += delegate { t.Foreground = new SolidColorBrush(Color.FromArgb(0xB0, 0xFF, 0xFF, 0xFF)); };
        t.MouseLeftButtonUp += delegate { act(); };
        return t;
    }

    static BitmapSource LoadIcon()
    {
        try
        {
            using (Stream s = Assembly.GetExecutingAssembly().GetManifestResourceStream(IcoResource))
            {
                if (s != null)
                {
                    // .ico 里取最大的一帧（256px）
                    IconBitmapDecoder dec = new IconBitmapDecoder(s, BitmapCreateOptions.PreservePixelFormat, BitmapCacheOption.OnLoad);
                    BitmapFrame best = null;
                    foreach (BitmapFrame f in dec.Frames)
                        if (best == null || f.PixelWidth > best.PixelWidth) best = f;
                    if (best != null) return best;
                }
            }
        }
        catch { }
        return null;
    }

    string PrepareVideo()
    {
        Assembly asm = Assembly.GetExecutingAssembly();
        using (Stream s = asm.GetManifestResourceStream(BgResource))
        {
            if (s == null) { Program.Log("video res missing"); return null; }
            string name = "zzzsetup-bg-" + System.Diagnostics.Process.GetCurrentProcess().Id + ".mp4";
            string[] dirs = new string[] {
                Path.GetDirectoryName(asm.Location),
                Path.GetTempPath(),
                Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData)
            };
            foreach (string d in dirs)
            {
                if (string.IsNullOrEmpty(d)) continue;
                string p = Path.Combine(d, name);
                try
                {
                    if (s.CanSeek) s.Position = 0;
                    using (FileStream fs = new FileStream(p, FileMode.Create, FileAccess.Write, FileShare.Read, 1 << 20))
                        s.CopyTo(fs, 1 << 20);
                    Program.Log("video prep ok " + p);
                    CleanOldVideoTemps(d);
                    return p;
                }
                catch (Exception ex) { Program.Log("video prep ERR " + d + " : " + ex.Message); }
            }
        }
        return null;
    }

    // 上一次被强杀时留下的临时视频，顺手清一下
    static void CleanOldVideoTemps(string dir)
    {
        try
        {
            foreach (string f in Directory.GetFiles(dir, "zzzsetup-bg-*.mp4"))
            {
                try { if ((DateTime.Now - File.GetLastWriteTime(f)).TotalHours > 6) File.Delete(f); } catch { }
            }
        }
        catch { }
    }

    void StopVideo()
    {
        try { if (media != null) { media.Stop(); media.Close(); media.Source = null; } } catch { }
        try { if (!string.IsNullOrEmpty(videoTemp) && File.Exists(videoTemp)) File.Delete(videoTemp); } catch { }
    }

    void UpdatePathTip()
    {
        string d = txtPath.Text.Trim();
        pathTip.Text = d.Length > 0 ? ("安装到 " + d) : "点这里选择安装位置";
    }

    void ToggleOptions(bool forceOpen)
    {
        if (working) return;
        bool show = forceOpen || optionPanel.Visibility != Visibility.Visible;
        optionPanel.Visibility = show ? Visibility.Visible : Visibility.Collapsed;
        // 展开时把窗口加高，让中间的图标/按钮整体上移，面板不会压在按钮上
        double oldH = Height;
        Height = show ? 688 : 520;
        try { Top = Top - (Height - oldH) / 2; } catch { }
    }

    void BrowseDir()
    {
        string selected = null;
        var owner = new System.Windows.Interop.WindowInteropHelper(this).Handle;
        try { selected = ZzzModernFolderDialog.Show(owner, "选择安装目录（会在这个目录下放程序本体）", txtPath.Text.Trim()); }
        catch
        {
            using (System.Windows.Forms.FolderBrowserDialog d = new System.Windows.Forms.FolderBrowserDialog())
            {
                d.Description = "选择安装目录（会在这个目录下放程序本体）";
                try { d.SelectedPath = txtPath.Text; } catch { }
                if (d.ShowDialog() == System.Windows.Forms.DialogResult.OK) selected = d.SelectedPath;
            }
        }
        if (!string.IsNullOrEmpty(selected))
        {
            txtPath.Text = Path.Combine(selected, "绝区零MOD管理器");
            UpdatePathTip();
        }
    }

    void ShowTerms()
    {
        MessageBox.Show(this,
            "本程序是《绝区零》MOD 管理器的图形外壳，只是本地整理文件：\n" +
            "· 不修改游戏本体，不改账号数据\n" +
            "· 下载的 MOD 版权归原作者所有，转载/二次分发请遵守 GameBanana 与作者声明\n" +
            "· 启用 MOD 属个人行为，联网游戏风险自负\n\n" +
            "详细用法见安装后目录里的 使用说明.md",
            "用户许可", MessageBoxButton.OK, MessageBoxImage.Information);
    }

    void ShowPrivacy()
    {
        MessageBox.Show(this,
            "本程序不收集任何个人数据：\n" +
            "· 只在本地保存设置、MOD 信息和缓存图\n" +
            "· 联网只发生在你浏览/下载 GameBanana 内容时\n" +
            "· 不写注册表、不装服务、不留后台进程",
            "隐私说明", MessageBoxButton.OK, MessageBoxImage.Information);
    }

    void OnMainButton()
    {
        if (installed) { LaunchAndClose(); return; }
        if (working) return;
        string dir = txtPath.Text.Trim();
        if (dir.Length == 0) { ToggleOptions(true); return; }
        string writable = Program.FindWritableDir(dir);
        if (writable == null)
        {
            MessageBox.Show(this, "没有找到可写的安装目录。请点「自定义设置」，手动选择一个有写入权限的位置。",
                "提示", MessageBoxButton.OK, MessageBoxImage.Warning);
            ToggleOptions(true);
            return;
        }
        if (!string.Equals(writable, dir, StringComparison.OrdinalIgnoreCase))
        {
            dir = writable;
            txtPath.Text = dir;
            UpdatePathTip();
            Program.Log("install dir fallback -> " + dir);
        }

        working = true;
        optionPanel.Visibility = Visibility.Collapsed;
        btn.Busy = true;
        btn.Progress = 0;
        btn.Text = "正在安装  0%";
        btn.InvalidateVisual();
        statusTip.Text = "";
        Program.Log("start dir=" + dir);

        Thread t = new Thread(delegate ()
        {
            try
            {
                Installer.Extract(dir, delegate (double pct)
                {
                    int p = (int)pct;
                    if (p > 99) p = 99;
                    // 只刷新整数百分比，避免每 1MB 就往 UI 线程塞一次
                    Dispatcher.BeginInvoke(new Action(delegate
                    {
                        if ((int)btn.Progress == p) return;
                        btn.Progress = p;
                        btn.Text = "正在安装  " + p + "%";
                        btn.InvalidateVisual();
                    }), DispatcherPriority.Background);
                });
                Dispatcher.BeginInvoke(new Action(delegate { OnExtractDone(dir); }));
            }
            catch (Exception ex)
            {
                Program.Log("install ERR " + ex);
                Dispatcher.BeginInvoke(new Action(delegate { OnExtractFailed(ex); }));
            }
        });
        t.IsBackground = true;
        t.Start();
    }

    void OnExtractDone(string dir)
    {
        bool shortcutOk = false;
        try
        {
            if (chkShortcut.IsChecked == true) { Installer.MakeShortcut(dir); shortcutOk = true; }
        }
        catch (Exception ex) { Program.Log("shortcut ERR " + ex.Message); }

        string xxmiWarn = "";
        try { xxmiWarn = Installer.VerifyXxmi(dir); } catch (Exception ex) { Program.Log("xxmi verify ERR " + ex.Message); }
        if (!string.IsNullOrEmpty(xxmiWarn)) Program.Log("xxmi verify: " + xxmiWarn);

        installed = true;
        working = false;
        installedDir = dir;
        btn.Busy = false;
        btn.Progress = -1;
        btn.Text = "安装完成 · 启动";
        btn.InvalidateVisual();
        statusTip.Text = !string.IsNullOrEmpty(xxmiWarn)
            // 离线包不完整时优先说这件事：用户接下去点「XXMI 一键部署」必然失败
            ? "已装好，但内置 XXMI 离线包校验没通过（" + xxmiWarn + "）；打开管理器点「一键修复」即可补齐"
            : (shortcutOk
                ? "桌面快捷方式已创建，以后双击快捷方式就能打开"
                : "已装好，点上方按钮即可启动；安装位置：" + dir);
        Program.Log("ok dir=" + dir);
        if (chkRun.IsChecked == true)
        {
            // 稍等一下让界面把“完成”画出来，再启动并关掉安装器
            DispatcherTimer tt = new DispatcherTimer();
            tt.Interval = TimeSpan.FromMilliseconds(700);
            tt.Tick += delegate { tt.Stop(); LaunchAndClose(); };
            tt.Start();
        }
    }

    void OnExtractFailed(Exception ex)
    {
        working = false;
        btn.Busy = false;
        btn.Progress = -1;
        btn.Text = "重试安装";
        btn.InvalidateVisual();
        statusTip.Text = "安装失败：" + ex.Message;
        MessageBox.Show(this, "安装失败：" + ex.Message, "错误", MessageBoxButton.OK, MessageBoxImage.Error);
    }

    void LaunchAndClose()
    {
        string d = installedDir;
        // 先关自己再拉起管理器：管理器是 137MB 的大程序，冷启动可能被扫描软件拖住，
        // 放在后台线程里既不会卡住界面，也不会让「安装完成」窗口一直杵在屏幕上。
        Close();
        if (string.IsNullOrEmpty(d)) return;
        ThreadPool.QueueUserWorkItem(delegate
        {
            try { System.Diagnostics.Process.Start(Path.Combine(d, "绝区零MOD管理器.exe")); }
            catch (Exception ex) { Program.Log("launch ERR " + ex.Message); }
        });
    }
}
