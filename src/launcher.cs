using System;
using System.Diagnostics;
using System.IO;
using System.Text.RegularExpressions;
using System.Threading;
using System.Windows.Forms;

class ZzzModManagerLauncher
{
    static string appDir;
    static string triggerFile;
    static string helperPidFile;
    static string instanceFile;
    static int appPid = 0;

    static void Log(string msg)
    {
        try
        {
            File.AppendAllText(Path.Combine(appDir, "launcher.log"),
                DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss") + "  " + msg + Environment.NewLine);
        }
        catch { }
    }

    static string ReadJsonString(string json, string key)
    {
        Match m = Regex.Match(json, "\"" + key + "\"\\s*:\\s*\"([^\"]*)\"");
        return m.Success ? m.Groups[1].Value : "";
    }

    static bool ReadJsonBool(string json, string key)
    {
        Match m = Regex.Match(json, "\"" + key + "\"\\s*:\\s*(true|false)");
        return m.Success && m.Groups[1].Value == "true";
    }

    static void TouchTrigger(string mode)
    {
        try { File.WriteAllText(triggerFile, mode); } catch { }
    }

    // 只写触发文件即可唤醒程序；程序端轮询该文件
    class HotkeyHost : Form
    {
        public const int WM_HOTKEY = 0x0312;
        public event EventHandler Pressed;
        protected override void WndProc(ref Message m)
        {
            base.WndProc(ref m);
            if (m.Msg == WM_HOTKEY)
            {
                EventHandler h = Pressed;
                if (h != null) h(this, EventArgs.Empty);
            }
        }
    }

    [STAThread]
    static void Main(string[] args)
    {
        appDir = Path.GetDirectoryName(System.Reflection.Assembly.GetExecutingAssembly().Location);
        triggerFile = Path.Combine(appDir, "hotkey.trigger");
        helperPidFile = Path.Combine(appDir, "helper.pid");
        instanceFile = Path.Combine(appDir, "instance.pid");
        Log("launcher start, args=" + (args == null ? "" : string.Join(" ", args)));

        // ---- 已有常驻热键宿主在运行：只唤醒面板（相当于按一次热键） ----
        int hostPid;
        if (HelperAlive(out hostPid))
        {
            ActivateApp(false);
            Log("second launch -> activate app (host=" + hostPid + ")");
            return;
        }
        KillStaleHost();

        string script = Path.Combine(appDir, "ZZZModManager.ps1");
        if (!File.Exists(script))
        {
            Log("ERROR: script not found: " + script);
            MessageBox.Show("未找到 ZZZModManager.ps1，请保持所有文件在同一文件夹内。", "绝区零 MOD 管理器",
                MessageBoxButtons.OK, MessageBoxIcon.Error);
            return;
        }

        // ---- 读取热键配置（settings.json），失败则用 Ctrl+F11 ----
        bool ctrl = true, alt = false, shift = false;
        string keyName = "F12";
        try
        {
            string json = File.ReadAllText(Path.Combine(appDir, "settings.json"));
            string k = ReadJsonString(json, "key");
            if (k != "") keyName = k.ToUpper();
            ctrl = ReadJsonBool(json, "ctrl");
            alt = ReadJsonBool(json, "alt");
            shift = ReadJsonBool(json, "shift");
        }
        catch { }
        uint mods = 0;
        if (ctrl) mods |= 2;
        if (alt) mods |= 1;
        if (shift) mods |= 4;
        mods |= 0x4000; // MOD_NOREPEAT
        uint vk = VkFromName(keyName);

        // ---- 启动主程序（WebView2 网页壳；缺失时回退旧界面） ----
        string extra = "";
        if (args != null && args.Length > 0)
        {
            var parts = new System.Collections.Generic.List<string>();
            foreach (var a in args) parts.Add("\"" + a + "\"");
            extra = " " + string.Join(" ", parts);
        }
        string shell = Path.Combine(appDir, "ZzzWebShell.exe");
        string shellHtml = Path.Combine(appDir, "webui", "index.html");
        if (File.Exists(shell) && File.Exists(shellHtml))
        {
            try
            {
                var psiShell = new ProcessStartInfo
                {
                    FileName = shell,
                    Arguments = "--ps \"" + script + "\" --html \"" + shellHtml + "\" --userdata \"" + Path.Combine(appDir, "webui-data") + "\"",
                    WorkingDirectory = appDir,
                    UseShellExecute = false
                };
                var proc = Process.Start(psiShell);
                appPid = proc.Id;
                Log("web shell launched pid=" + appPid);
            }
            catch (Exception exShell)
            {
                Log("ERROR spawning web shell: " + exShell.Message);
                MessageBox.Show("启动失败：" + exShell.Message, "绝区零 MOD 管理器", MessageBoxButtons.OK, MessageBoxIcon.Error);
                return;
            }
        }
        else
        try
        {
            // 某些 WDAC / 应用程序控制策略会限制未签名 exe 派生的子进程，
            // 使 Mods 目录改名或写入返回 Access Denied。优先通过 runas 启动界面，
            // 用户取消提权或启动失败时，再退回普通方式 + VBS。
            string psExe = Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe");
            string psArgs = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File \"" + script + "\"" + extra;
            bool started = false;
            try
            {
                var psiElevated = new ProcessStartInfo
                {
                    FileName = psExe,
                    Arguments = psArgs,
                    WorkingDirectory = appDir,
                    UseShellExecute = true,
                    WindowStyle = ProcessWindowStyle.Hidden,
                    Verb = "runas"
                };
                Process.Start(psiElevated);
                started = true;
                Log("ui launched elevated (runas)");
            }
            catch (Exception exElev)
            {
                Log("elevated launch failed: " + exElev.Message);
            }
            if (!started)
            {
                string vbs = Path.Combine(appDir, "启动绝区零MOD管理器.vbs");
                if (File.Exists(vbs))
                {
                    Process.Start(vbs);
                    Log("ui launched via vbs (non-elevated fallback)");
                }
                else
                {
                    var psi = new ProcessStartInfo
                    {
                        FileName = psExe,
                        Arguments = psArgs,
                        WorkingDirectory = appDir,
                        UseShellExecute = true,
                        WindowStyle = ProcessWindowStyle.Hidden
                    };
                    Process.Start(psi);
                    Log("powershell started directly (may run restricted)");
                }
            }
        }
        catch (Exception ex)
        {
            Log("ERROR spawning ui: " + ex.Message);
            MessageBox.Show("启动失败：" + ex.Message, "绝区零 MOD 管理器", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return;
        }

        // ---- 常驻为热键宿主 ----
        try { File.WriteAllText(helperPidFile, Process.GetCurrentProcess().Id.ToString()); } catch { }
        var host = new HotkeyHost();
        host.ShowInTaskbar = false;
        host.WindowState = FormWindowState.Minimized;
        host.FormBorderStyle = FormBorderStyle.None;
        host.Opacity = 0;
        host.Show();
        IntPtr handle = host.Handle;
        bool registered = RegisterHotKey(handle, 1, mods, vk);
        Log("hotkey host registered=" + registered + " key=" + keyName);
        host.Pressed += delegate { ActivateApp(true); };

        // 定时检查主程序是否还活着；退出则结束宿主
        var watch = new System.Windows.Forms.Timer();
        watch.Interval = 2000;
        int waited = 0;
        int missCount = 0;
        watch.Tick += delegate
        {
            waited += 2;
            if (!File.Exists(instanceFile))
            {
                // 界面退出时会删掉 instance.pid；宿主不能一直赖着不走，否则下次双击会被它误判成"已在运行"
                if (appPid != 0)
                {
                    missCount++;
                    if (missCount >= 3)
                    {
                        Log("instance.pid gone, helper quits");
                        Application.Exit();
                    }
                }
                return;
            }
            try
            {
                {
                    string t = File.ReadAllText(instanceFile).Trim();
                    int pid;
                    if (int.TryParse(t, out pid) && pid > 0)
                    {
                        appPid = pid;
                        missCount = 0;
                        // 用 OpenProcess 精确判断：只有“进程不存在(87)”才算退出，
                        // 权限不足(5) 一律视为还活着（界面是提权进程，宿主无权查询）
                        IntPtr hp = OpenProcess(0x1000 /*QUERY_LIMITED_INFORMATION*/, false, pid);
                        bool alive;
                        if (hp != IntPtr.Zero) { alive = true; CloseHandle(hp); }
                        else
                        {
                            int err = System.Runtime.InteropServices.Marshal.GetLastWin32Error();
                            alive = (err != 87);
                        }
                        if (alive) return;
                        Log("app exited, helper quits");
                        Application.Exit();
                        return;
                    }
                }
            }
            catch { }
            if (waited > 30 && appPid == 0)
            {
                // 30 秒内主程序都没写 instance.pid，视为启动失败
                Log("WARN: app did not start in 30s, helper quits");
                Application.Exit();
            }
        };
        watch.Start();

        Application.Run(host);
        UnregisterHotKey(handle, 1);
        try
        {
            string t = File.ReadAllText(helperPidFile).Trim();
            if (t == Process.GetCurrentProcess().Id.ToString()) File.Delete(helperPidFile);
        }
        catch { }
        Log("helper stopped");
    }

    static IntPtr FindAppWindow()
    {
        int pid = ReadPidFile(instanceFile);
        if (pid > 0)
        {
            try
            {
                var p = Process.GetProcessById(pid);
                if (p.MainWindowHandle != IntPtr.Zero) return p.MainWindowHandle;
            }
            catch { }
        }
        return FindWindow(null, "绝区零 MOD 管理器");
    }

    static void ActivateApp(bool toggle)
    {
        try
        {
            IntPtr h = FindAppWindow();
            if (h == IntPtr.Zero) { TouchTrigger("show"); return; }
            if (IsIconic(h)) ShowWindow(h, 9);
            else if (toggle && GetForegroundWindow() == h) { ShowWindow(h, 6); return; }
            else ShowWindow(h, 9);
            SetForegroundWindow(h);
        }
        catch { }
    }

    static int ReadPidFile(string f)
    {
        try
        {
            if (!File.Exists(f)) return 0;
            string t = File.ReadAllText(f).Trim();
            int pid;
            return (int.TryParse(t, out pid) && pid > 0) ? pid : 0;
        }
        catch { return 0; }
    }

    // 界面进程是提权跑起来的，普通权限 Process.GetProcessById 会直接抛 AccessDenied，
    // 那会被误当成"界面已经没了"。这里统一用 OpenProcess 判断：
    // 拿到句柄 = 活着；ERROR_INVALID_PARAMETER(87) = 进程不存在；权限不足(5) = 活着。
    static bool IsAlive(int pid)
    {
        if (pid <= 0) return false;
        IntPtr h = OpenProcess(0x1000 /*QUERY_LIMITED_INFORMATION*/, false, pid);
        if (h != IntPtr.Zero) { CloseHandle(h); return true; }
        return System.Runtime.InteropServices.Marshal.GetLastWin32Error() != 87;
    }

    static bool IsOurHost(int pid)
    {
        if (!IsAlive(pid)) return false;
        try
        {
            return string.Equals(Process.GetProcessById(pid).ProcessName,
                Process.GetCurrentProcess().ProcessName, StringComparison.OrdinalIgnoreCase);
        }
        catch { return false; }
    }

    // 只有「热键宿主活着 + 界面进程也活着」才算真的在运行。
    // 只看 helper.pid 有两个坑：PID 被系统复用 → 误判在跑；界面早死了、宿主还挂着 →
    // 双击只写一个唤醒文件就返回，屏幕上什么都不会出现（就是"双击打不开"）。
    static bool HelperAlive(out int hostPid)
    {
        hostPid = ReadPidFile(helperPidFile);
        if (hostPid <= 0 || hostPid == Process.GetCurrentProcess().Id) return false;
        if (!IsOurHost(hostPid)) return false;
        return IsAlive(ReadPidFile(instanceFile));
    }

    // 清理残留宿主（界面已经退出，它却还在跑），否则它会一直占着热键、还会让下次启动误判
    static void KillStaleHost()
    {
        int stale = ReadPidFile(helperPidFile);
        if (stale > 0 && stale != Process.GetCurrentProcess().Id && IsOurHost(stale))
        {
            try
            {
                Process.GetProcessById(stale).Kill();
                Log("stale host killed pid=" + stale);
            }
            catch (Exception ex) { Log("stale host kill failed: " + ex.Message); }
        }
        try { if (File.Exists(helperPidFile)) File.Delete(helperPidFile); } catch { }
    }

    static uint VkFromName(string name)
    {
        if (name.StartsWith("F"))
        {
            int n;
            if (int.TryParse(name.Substring(1), out n) && n >= 1 && n <= 24) return (uint)(0x6F + n);
        }
        if (name.Length == 1)
        {
            char c = name[0];
            if (c >= '0' && c <= '9') return (uint)(0x30 + (c - '0'));
            if (c >= 'A' && c <= 'Z') return (uint)c;
        }
        switch (name)
        {
            case "SPACE": return 0x20;
            case "TAB": return 0x09;
            case "HOME": return 0x24;
            case "END": return 0x23;
            case "PGUP": return 0x21;
            case "PGDN": return 0x22;
            case "INSERT": return 0x2D;
            case "DELETE": return 0x2E;
        }
        return 0x7B; // 默认 F12，与程序内默认热键保持一致
    }

    [System.Runtime.InteropServices.DllImport("kernel32.dll", SetLastError = true)]
    static extern IntPtr OpenProcess(uint access, bool inherit, int pid);
    [System.Runtime.InteropServices.DllImport("kernel32.dll")]
    static extern bool CloseHandle(IntPtr h);
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    static extern bool RegisterHotKey(IntPtr hWnd, int id, uint fsModifiers, uint vk);
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    static extern bool UnregisterHotKey(IntPtr hWnd, int id);
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    static extern bool IsIconic(IntPtr hWnd);
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    static extern bool SetForegroundWindow(IntPtr hWnd);
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    static extern IntPtr GetForegroundWindow();
    [System.Runtime.InteropServices.DllImport("user32.dll", CharSet = System.Runtime.InteropServices.CharSet.Unicode)]
    static extern IntPtr FindWindow(string lpClassName, string lpWindowName);
}
