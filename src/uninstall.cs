// 绝区零mod管理器 —— 卸载程序
// 随安装包释放到安装目录；复制自身到临时目录后再执行删除，避免“文件正在使用”。
using System;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows.Forms;

static class UninstallApp
{
    const string AppName = "绝区零mod管理器";
    const string UninstallFile = "卸载绝区零MOD管理器.exe";

    [STAThread]
    static int Main(string[] args)
    {
        string dir = null;
        bool yes = false, deleteConfig = false;
        foreach (string a in args)
        {
            if (a.StartsWith("--dir=", StringComparison.OrdinalIgnoreCase)) dir = a.Substring(6).Trim().Trim('"');
            else if (a.Equals("--yes", StringComparison.OrdinalIgnoreCase)) yes = true;
            else if (a.Equals("--delete-config", StringComparison.OrdinalIgnoreCase)) deleteConfig = true;
        }

        // 第一阶段：从安装目录启动时，先把自己复制到临时目录，再由临时副本执行卸载
        if (string.IsNullOrEmpty(dir))
        {
            dir = AppDomain.CurrentDomain.BaseDirectory.TrimEnd(Path.DirectorySeparatorChar);
            try
            {
                string tmp = Path.Combine(Path.GetTempPath(), "zzz-uninstall-" + Guid.NewGuid().ToString("N") + ".exe");
                File.Copy(Application.ExecutablePath, tmp, true);
                string extra = (yes ? " --yes" : "") + (deleteConfig ? " --delete-config" : "");
                Process.Start(new ProcessStartInfo(tmp, "--dir=\"" + dir + "\"" + extra) { UseShellExecute = true });
                return 0;
            }
            catch (Exception ex)
            {
                MessageBox.Show("无法准备卸载程序：" + ex.Message, AppName, MessageBoxButtons.OK, MessageBoxIcon.Error);
                return 1;
            }
        }

        dir = dir.TrimEnd(Path.DirectorySeparatorChar);
        if (!yes)
        {
            using (ConfirmForm f = new ConfirmForm())
            {
                if (f.ShowDialog() != DialogResult.OK) return 0;
                deleteConfig = f.DeleteConfig;
            }
        }

        try
        {
            StopRunning(dir);
            RemoveShortcuts();
            RemoveRegistry();
            DeleteFiles(dir, deleteConfig);
            if (!yes) MessageBox.Show("卸载完成。", AppName, MessageBoxButtons.OK, MessageBoxIcon.Information);
            DeleteSelfLater();
            return 0;
        }
        catch (Exception ex)
        {
            if (!yes) MessageBox.Show("卸载未完全完成：" + ex.Message + "\r\n请关闭管理器后重试。", AppName, MessageBoxButtons.OK, MessageBoxIcon.Warning);
            DeleteSelfLater();
            return 1;
        }
    }

    static void StopRunning(string dir)
    {
        // 界面是 powershell 启动的，exe 路径不在安装目录；按命令行里的脚本路径精确结束它。
        // 提权后可以读到这些进程的命令行，不会误伤其它目录的管理器。
        try
        {
            using (System.Management.ManagementObjectSearcher searcher = new System.Management.ManagementObjectSearcher(
                "SELECT ProcessId, CommandLine, ExecutablePath FROM Win32_Process"))
            using (System.Management.ManagementObjectCollection list = searcher.Get())
            {
                foreach (System.Management.ManagementObject obj in list)
                {
                    try
                    {
                        int pid = Convert.ToInt32(obj["ProcessId"]);
                        if (pid == Process.GetCurrentProcess().Id) continue;
                        string cmd = obj["CommandLine"] as string;
                        string exe = obj["ExecutablePath"] as string;
                        bool match = (!string.IsNullOrEmpty(cmd) && cmd.IndexOf(dir, StringComparison.OrdinalIgnoreCase) >= 0) ||
                                     (!string.IsNullOrEmpty(exe) && exe.StartsWith(dir + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase));
                        if (match) { try { Process.GetProcessById(pid).Kill(); } catch { } }
                    }
                    catch { }
                    finally { try { obj.Dispose(); } catch { } }
                }
            }
        }
        catch { }

        // 再按 pid 文件关闭界面和热键宿主，作为 WMI 不可用时的兜底
        foreach (string name in new string[] { "instance.pid", "helper.pid" })
        {
            try
            {
                string f = Path.Combine(dir, name);
                if (!File.Exists(f)) continue;
                int pid;
                if (int.TryParse(File.ReadAllText(f).Trim(), out pid) && pid > 0 && pid != Process.GetCurrentProcess().Id)
                {
                    try { Process.GetProcessById(pid).Kill(); } catch { }
                }
            }
            catch { }
        }
        foreach (Process p in Process.GetProcesses())
        {
            try
            {
                if (p.Id == Process.GetCurrentProcess().Id) continue;
                string path = p.MainModule.FileName;
                if (!string.IsNullOrEmpty(path) && path.StartsWith(dir + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase)) p.Kill();
            }
            catch { }
            finally { try { p.Dispose(); } catch { } }
        }
        // 界面退出后，播放背景视频的 ffmpeg 偶尔还会滞留几秒，按文件占用精确找到它
        try
        {
            string bg = Path.Combine(dir, "bg-default.mp4");
            if (File.Exists(bg))
            {
                foreach (int pid in LockingProcesses(bg))
                {
                    if (pid > 0 && pid != Process.GetCurrentProcess().Id) { try { Process.GetProcessById(pid).Kill(); } catch { } }
                }
            }
        }
        catch { }
        Thread.Sleep(1200);
    }

    static void RemoveShortcuts()
    {
        foreach (string desktop in new string[] {
            Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory),
            Environment.GetFolderPath(Environment.SpecialFolder.CommonDesktopDirectory) })
        {
            if (string.IsNullOrEmpty(desktop)) continue;
            foreach (string name in new string[] { "绝区零mod管理器.lnk", "绝区零MOD管理器.lnk" })
            {
                try { string f = Path.Combine(desktop, name); if (File.Exists(f)) File.Delete(f); } catch { }
            }
        }
    }

    static void RemoveRegistry()
    {
        try { Microsoft.Win32.Registry.CurrentUser.DeleteSubKeyTree(@"Software\Microsoft\Windows\CurrentVersion\Uninstall\ZZZModManager", false); } catch { }
    }

    static void DeleteFiles(string dir, bool deleteConfig)
    {
        // 重试几轮，等待视频/图片句柄完全释放
        for (int round = 0; round < 8; round++)
        {
            try
            {
                if (deleteConfig)
                {
                    if (Directory.Exists(dir)) Directory.Delete(dir, true);
                    return;
                }

                // 保留用户配置；程序、缓存、日志和桌面入口都清掉
                foreach (string f in Directory.GetFiles(dir, "*", SearchOption.AllDirectories))
                {
                    string name = Path.GetFileName(f);
                    if (string.Equals(name, "settings.json", StringComparison.OrdinalIgnoreCase) ||
                        string.Equals(name, "profile.json", StringComparison.OrdinalIgnoreCase) ||
                        string.Equals(name, "notes-cache.json", StringComparison.OrdinalIgnoreCase)) continue;
                    File.SetAttributes(f, FileAttributes.Normal);
                    File.Delete(f);
                }
                // 删除空目录（从下往上）
                string[] dirs = Directory.GetDirectories(dir, "*", SearchOption.AllDirectories);
                Array.Sort(dirs, delegate (string a, string b) { return b.Length.CompareTo(a.Length); });
                foreach (string d in dirs)
                {
                    try { if (Directory.GetFileSystemEntries(d).Length == 0) Directory.Delete(d); } catch { }
                }
                return;
            }
            catch (IOException) { Thread.Sleep(600); }
            catch (UnauthorizedAccessException) { Thread.Sleep(600); }
        }
        // 最后再试一次，失败会把真实原因交给上层提示
        if (deleteConfig) { if (Directory.Exists(dir)) Directory.Delete(dir, true); }
        else foreach (string f in Directory.GetFiles(dir, "*", SearchOption.AllDirectories))
        {
            string name = Path.GetFileName(f);
            if (name == "settings.json" || name == "profile.json" || name == "notes-cache.json") continue;
            File.Delete(f);
        }
    }

    static void DeleteSelfLater()
    {
        try
        {
            string self = Application.ExecutablePath;
            Process.Start(new ProcessStartInfo("cmd.exe", "/c ping 127.0.0.1 -n 3 > nul & del /f /q \"" + self + "\"")
            { UseShellExecute = false, CreateNoWindow = true, WindowStyle = ProcessWindowStyle.Hidden });
        }
        catch { }
    }

    // ---- 用 Restart Manager 精确查找文件占用者，避免误伤其它 ffmpeg / 程序
    static int[] LockingProcesses(string path)
    {
        uint handle;
        string key = Guid.NewGuid().ToString();
        if (RmStartSession(out handle, 0, key) != 0) return new int[0];
        try
        {
            if (RmRegisterResources(handle, 1, new string[] { path }, 0, IntPtr.Zero, 0, null) != 0) return new int[0];
            uint needed = 0, count = 0, reason = 0;
            RmGetList(handle, out needed, ref count, null, ref reason);
            if (needed == 0) return new int[0];
            RM_PROCESS_INFO[] arr = new RM_PROCESS_INFO[needed];
            count = needed;
            if (RmGetList(handle, out needed, ref count, arr, ref reason) != 0) return new int[0];
            int[] ids = new int[count];
            for (int i = 0; i < count; i++) ids[i] = arr[i].Process.dwProcessId;
            return ids;
        }
        finally { RmEndSession(handle); }
    }

    [StructLayout(LayoutKind.Sequential)]
    struct RM_UNIQUE_PROCESS { public int dwProcessId; public System.Runtime.InteropServices.ComTypes.FILETIME ProcessStartTime; }
    enum RM_APP_TYPE { RmUnknownApp = 0, RmMainWindow = 1, RmOtherWindow = 2, RmService = 3, RmExplorer = 4, RmConsole = 5, RmCritical = 1000 }
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct RM_PROCESS_INFO
    {
        public RM_UNIQUE_PROCESS Process;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 256)] public string strAppName;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 64)] public string strServiceShortName;
        public RM_APP_TYPE ApplicationType;
        public uint AppStatus;
        public uint TSSessionId;
        [MarshalAs(UnmanagedType.Bool)] public bool bRestartable;
    }
    [DllImport("rstrtmgr.dll", CharSet = CharSet.Unicode)] static extern int RmStartSession(out uint h, int flags, string key);
    [DllImport("rstrtmgr.dll")] static extern int RmEndSession(uint h);
    [DllImport("rstrtmgr.dll", CharSet = CharSet.Unicode)] static extern int RmRegisterResources(uint h, uint nFiles, string[] files, uint nApps, IntPtr apps, uint nServices, string[] services);
    [DllImport("rstrtmgr.dll")] static extern int RmGetList(uint h, out uint needed, ref uint count, [In, Out] RM_PROCESS_INFO[] apps, ref uint reason);
}

class ConfirmForm : Form
{
    public bool DeleteConfig;
    public ConfirmForm()
    {
        Text = "卸载 绝区零mod管理器";
        Width = 460; Height = 240;
        FormBorderStyle = FormBorderStyle.FixedDialog;
        MaximizeBox = false; MinimizeBox = false;
        StartPosition = FormStartPosition.CenterScreen;
        Font = new System.Drawing.Font("Microsoft YaHei UI", 10);

        Label tip = new Label();
        tip.Text = "确定要卸载绝区零mod管理器吗？\r\n\r\n将关闭正在运行的管理器，并删除程序文件和桌面快捷方式。游戏 MOD 文件不会被改动。";
        tip.AutoSize = false; tip.SetBounds(24, 20, 395, 82);
        Controls.Add(tip);

        CheckBox cfg = new CheckBox();
        cfg.Text = "同时删除本目录内的配置和缓存";
        cfg.AutoSize = true; cfg.SetBounds(26, 106, 360, 26);
        Controls.Add(cfg);

        Button cancel = new Button();
        cancel.Text = "取消"; cancel.DialogResult = DialogResult.Cancel;
        cancel.SetBounds(238, 148, 82, 32);
        Controls.Add(cancel);

        Button ok = new Button();
        ok.Text = "卸载"; ok.DialogResult = DialogResult.OK;
        ok.SetBounds(330, 148, 82, 32);
        ok.Click += delegate { DeleteConfig = cfg.Checked; };
        Controls.Add(ok);
        AcceptButton = ok; CancelButton = cancel;
    }
}
