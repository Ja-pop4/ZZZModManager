# ============================================================================
#  绝区零 MOD 管理器  (ZZZ Mod Manager)
#  ---------------------------------------------------------------------------
#  · 全局热键 Ctrl+F12 呼出 / 隐藏置顶面板
#  · 内置 GameBanana 下载安装：自动抓取 mod 名称、作者、预览图并记录来源
#  · 自动识别 Mods 文件夹里的 mod（内置目录 + 包内预览图 + 手动补全）
#  · 启用/禁用 = 文件夹名加/去 "DISABLED " 前缀（3dmigoto exclude_recursive）
#  运行环境：Windows PowerShell 5.1（系统自带，无需安装任何东西）
# ============================================================================
#requires -Version 5.1
param(
    [switch]$SelfTest,        # 无界面自检：不弹任何窗口，打印检查结果后退出
    [int]$AutoExit = 0,       # 启动 N 秒后自动退出（冒烟测试用）
    [switch]$SmokeTest,       # 冒烟测试：等同于 -AutoExit 8，且所有弹窗只写日志不显示
    [int]$TestInstall = 0,    # 自动化下载安装测试：传入 GameBanana mod 编号
    [string]$TestOpenFolder = '',  # 自动化测试：调用打开文件夹链路并输出结果
    [string]$TestRename = '',  # 自动化测试：对指定文件夹做改名往返测试
    [switch]$TestLayout,      # 自动化测试：多种窗口尺寸下的布局审计
    [string]$DumpJson = '',   # WebView2 外壳用：把已安装 mod / 壁纸库导出成 JSON，无界面
    [switch]$Bridge,          # WebView2 后端：常驻进程，按行 JSON 收发（list/toggle/refresh）
    [string]$JobDir = '',     # 1.4.0：下载/安装作业子进程，传入作业目录后跑完即退
    [switch]$PerfTest,        # 性能测试：构建界面并重复刷新，输出耗时
    [switch]$FlickerTest,     # 闪烁取证：界面里定时切换勾选状态，配合外部连拍帧
    [switch]$CleanupBackup,   # 只做备份清理：无界面清掉过期备份并打印结果
    [switch]$CleanupAll,      # 只做备份清空：无界面删掉备份目录里的全部内容
    [switch]$TestSettings,    # 只打开设置对话框并自动截图关闭（布局检查用）
    [string]$TestRank = '',   # 排行榜自检：dl / like，启动后切到对应排序并打印结果
    [string]$TestBrowse = '',  # 浏览页自检：分区名（如 UI）或 all，核对图标与单批 50 个并截图
    [switch]$TestMax,         # 自检时把窗口最大化，用来验证拉大后的栅格排版
    [switch]$TestBg,          # 自检：启动后自动打开「背景设置」对话框（截图核对用）
    [switch]$TestWe,          # 自检：只扫描 Wallpaper Engine 壁纸库并打印结果（无界面）
    [switch]$TestCat,         # 自检：展开角色/分类下拉框并截图（核对头像）
    [int]$TestCatIndex = 9,   # 自检时选中的下拉项下标
    [switch]$TestXxmi,        # 自检：强制打开「一键部署 XXMI」面板（不看本机是否已装）
    [int]$TestIntro = -1,     # 自检：只放开场动画并定格在指定毫秒后截图退出
    [switch]$NoIntro          # 跳过开场动画（自动化/调试）
)

$ErrorActionPreference = 'Stop'

# 开场动画只给"正常启动"用：任何自检/自动化/无界面模式一律不放，
# 不然这些模式会多等两秒、还会抢占桌面（截图自检会拍到幕布）
$script:IntroWanted = (-not $NoIntro) -and ($env:ZZZ_NOINTRO -ne '1') -and
    (-not ($SelfTest -or $TestLayout -or $PerfTest -or $FlickerTest -or $SmokeTest -or
            $TestSettings -or $TestBg -or $TestCat -or $TestXxmi -or $TestWe -or $CleanupBackup -or $CleanupAll)) -and
    (-not $JobDir) -and
    ($TestBrowse -eq '') -and ($TestRank -eq '') -and ($TestOpenFolder -eq '') -and
    ($TestRename -eq '') -and ($TestInstall -le 0) -and ($TestIntro -lt 0) -and ($AutoExit -le 0)

# ----------------------------------------------------------------------------
# 全局状态
# ----------------------------------------------------------------------------
$script:AppDir        = Split-Path -Parent $MyInvocation.MyCommand.Path
$script:ScriptPath    = $PSCommandPath
$script:SettingsFile  = Join-Path $script:AppDir 'settings.json'
$script:CatalogFile   = Join-Path $script:AppDir 'mods-catalog.json'
$script:GameBoardsFile = Join-Path $script:AppDir 'gameboards.json'
$script:SelfTestMode  = [bool]$SelfTest
$script:FlickerTestMode = [bool]$FlickerTest
$script:SuppressDialogs = [bool]$SmokeTest
$script:UA            = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36'
$script:AppVersion    = '1.4.8'
$script:AppUpdateRepo = 'Ja-pop4/ZZZModManager'
$script:GBGameId      = 19567   # GameBanana 上《绝区零》的 game id
$script:GBSiteDefault = 'https://gamebanana.com/games/19567'
$script:GBBaseUrl     = 'https://gamebanana.com'
$script:ReallyExit    = $false
$script:Populating    = $false
$script:PaintCount    = 0       # 自绘列表累计重画行数，用来量化“闪”的程度
$script:HotKeyRegistered = $false
$script:CurrentUrl    = $null
$script:CurrentAuthorUrl = $null
$script:CurrentPreview = $null
$script:ImageList     = $null
$script:InfoModItem   = $null
$script:BrowseCards   = @()
$script:BrowsePage    = 1
$script:BrowseDone    = $false
$script:BrowseGen     = 0
$script:BrowseBusy    = $false
$script:BrowseInitialized = $false
$script:ConflictMap   = @{}
$script:LastScanSig   = ''
$script:IconPathDisk  = $null   # 封面路径落盘缓存（懒加载）
$script:IconPathDirty = $false
$script:ScanCacheDisk = $null   # mod 扫描结果落盘缓存（懒加载）
$script:ScanCacheDirty = $false
$script:BulkToggling  = $false
$script:LastBrowseRoot = ''
$script:R18Values     = @('all', 'sfw', 'r18')
$script:RootCatFilter = ''
$script:RootCatsLoaded = $false
$script:PopulatingCats = $false
$script:RootCatNames  = @('')
$script:RootCatIds    = @(0)
$script:RootCatIcons  = @{}
$script:RootCatImgCache = @{}
$script:BrowseFeedPage  = 1
$script:BrowseIndexPage = 1
$script:BrowsePendingReset = $false
$script:BrowseCarry = @()
$script:ImgQueue = @()
$script:ImgTimer = $null
$script:IconsDir = ''
$script:BrowseHeaders = @()
$script:HeaderSyncing = $false
$script:CharImgCache = @{}
$script:CatNoReload = $false
$script:CharIconPs = $null
$script:CharIconTimer = $null

try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]::Tls11 } catch {}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
try { Add-Type -AssemblyName System.IO.Compression.FileSystem } catch {}

# ----------------------------------------------------------------------------
# Win32 / C# 辅助（全局热键、前台窗口）
# ----------------------------------------------------------------------------
$win32Src = @'
using System;
using System.Runtime.InteropServices;
using System.Windows.Forms;

public static class ZzzWin32
{
    [DllImport("user32.dll")]
    public static extern bool RegisterHotKey(IntPtr hWnd, int id, uint fsModifiers, uint vk);
    [DllImport("user32.dll")]
    public static extern bool UnregisterHotKey(IntPtr hWnd, int id);
    [DllImport("user32.dll")]
    public static extern bool SetForegroundWindow(IntPtr hWnd);
    [DllImport("user32.dll")]
    public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
    [DllImport("user32.dll")]
    public static extern bool BringWindowToTop(IntPtr hWnd);
    [DllImport("user32.dll")]
    public static extern IntPtr SendMessage(IntPtr hWnd, int msg, IntPtr wParam, IntPtr lParam);
}

public class HotKeyWindow : NativeWindow, IDisposable
{
    public const int WM_HOTKEY = 0x0312;
    public event EventHandler HotKeyPressed;
    public HotKeyWindow() { this.CreateHandle(new CreateParams()); }
    protected override void WndProc(ref Message m)
    {
        base.WndProc(ref m);
        if (m.Msg == WM_HOTKEY)
        {
            EventHandler h = HotKeyPressed;
            if (h != null) h(this, EventArgs.Empty);
        }
    }
    public void Dispose() { this.DestroyHandle(); }
}

public static class ZzzTitle
{
    [DllImport("dwmapi.dll")]
    private static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size);
    public static void SetDark(IntPtr hwnd, int attr)
    {
        int v = 1;
        DwmSetWindowAttribute(hwnd, attr, ref v, 4);
    }
}

public class ZzzButton : Button
{
    private bool hover = false;
    public ZzzButton()
    {
        SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw, true);
        FlatStyle = FlatStyle.Flat;
        FlatAppearance.BorderSize = 0;
        Font = new Font("Microsoft YaHei UI", 9f, FontStyle.Bold);
        Height = 28;
        Cursor = Cursors.Hand;
    }
    protected override void OnMouseEnter(EventArgs e) { hover = true; Invalidate(); base.OnMouseEnter(e); }
    protected override void OnMouseLeave(EventArgs e) { hover = false; Invalidate(); base.OnMouseLeave(e); }
    protected override void OnEnabledChanged(EventArgs e) { Invalidate(); base.OnEnabledChanged(e); }
    protected override void OnPaint(PaintEventArgs e)
    {
        Graphics g = e.Graphics;
        g.SmoothingMode = SmoothingMode.AntiAlias;
        Color yellow = Color.FromArgb(255, 210, 30);
        Color dark = Color.FromArgb(26, 28, 34);
        Color gray = Color.FromArgb(90, 92, 100);
        int skew = 7;
        int h = Height - 1;
        int w = Width - 1;
        Point[] pts = new Point[] { new Point(skew, 0), new Point(w, 0), new Point(w - skew, h), new Point(0, h) };
        bool down = (Control.MouseButtons & MouseButtons.Left) == MouseButtons.Left && ClientRectangle.Contains(PointToClient(Cursor.Position));
        using (GraphicsPath path = new GraphicsPath())
        {
            path.AddPolygon(pts);
            Color fill;
            if (!Enabled) fill = Color.FromArgb(30, 32, 36);
            else if (down) fill = yellow;
            else if (hover) fill = Color.FromArgb(70, 255, 210, 30);
            else fill = dark;
            using (SolidBrush b = new SolidBrush(fill)) g.FillPath(b, path);
            Color border = !Enabled ? gray : (hover || down ? yellow : Color.FromArgb(110, 255, 210, 30));
            using (Pen pen = new Pen(border, 1.4f)) g.DrawPath(pen, path);
        }
        Color txt = !Enabled ? gray : ((down || hover) ? Color.Black : Color.FromArgb(242, 242, 245));
        TextRenderer.DrawText(g, Text, Font, ClientRectangle, txt, TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis);
    }
}
'@

# ----------------------------------------------------------------------------
# 日志
# ----------------------------------------------------------------------------
function Write-Log([string]$msg) {
    try { Add-Content -LiteralPath (Join-Path $script:AppDir 'debug.log') -Value ('[{0}] {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $msg) -Encoding UTF8 } catch {}
}

# 性能埋点：只写 perf.log，便于量化按钮耗时
function Write-Perf([string]$msg) {
    try {
        $f = Join-Path $script:AppDir 'perf.log'
        [IO.File]::AppendAllText($f, ((Get-Date).ToString('HH:mm:ss.fff') + '  ' + $msg + [Environment]::NewLine), (New-Object Text.UTF8Encoding($false)))
    } catch {}
}

# ----------------------------------------------------------------------------
# 加载 C# 辅助类型：优先用随程序附带的 zzzhelpers.dll（无需运行时编译），
# 失败时再尝试内嵌编译；两者都失败则程序仍可运行，只是没有全局热键。
# ----------------------------------------------------------------------------
$script:HelpersReady = $false
$helpersDll = Join-Path $script:AppDir 'zzzhelpers.dll'
if (Test-Path -LiteralPath $helpersDll) {
    try {
        # 用字节方式加载：本机对 LoadFrom/Add-Type -Path 的程序集路径加载有策略限制，字节加载不受影响
        [Reflection.Assembly]::Load([IO.File]::ReadAllBytes($helpersDll)) | Out-Null
        if ('HotKeyWindow' -as [type]) { $script:HelpersReady = $true }
    } catch {
        Write-Log ('zzzhelpers.dll 字节加载失败: ' + $_.Exception.Message)
    }
}
if (-not $script:HelpersReady) {
    try {
        Add-Type -TypeDefinition $win32Src -ReferencedAssemblies @('System.Windows.Forms', 'System.Drawing', 'System') -ErrorAction Stop
        $script:HelpersReady = $true
        Write-Log '使用内嵌 C# 编译热键辅助类型（未使用 zzzhelpers.dll）'
    } catch {
        Write-Log ('热键辅助类型不可用（DLL 与内嵌编译均失败）: ' + $_.Exception.Message)
    }
}

# 1.4.1：GameBanana 大文件并行分段下载器。
# 单连接实测只有 0.3–0.6 MB/s，且速度抖动很大；8 线程各取 1 MB 分段并行落盘，
# 实测可到 3–5 MB/s。服务器不支持 Range 时返回 200，调用方会自动回退单连接。
if (-not ('ZzzRangeDownloader' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Concurrent;
using System.Diagnostics;
using System.IO;
using System.Net;
using System.Threading;

public sealed class ZzzRangeDownloader : IDisposable
{
    private sealed class Chunk
    {
        public long Start;
        public long End;
        public Chunk(long start, long end) { Start = start; End = end; }
        public long Length { get { return End - Start + 1; } }
    }

    private readonly ConcurrentQueue<Chunk> _queue = new ConcurrentQueue<Chunk>();
    private readonly ConcurrentBag<HttpWebRequest> _requests = new ConcurrentBag<HttpWebRequest>();
    private readonly object _writeLock = new object();
    private readonly object _errorLock = new object();
    private FileStream _file;
    private long _bytes;
    private long _total;
    private volatile bool _cancel;
    private volatile bool _failed;
    private volatile bool _done;
    private string _error = "";
    private string _url = "";
    private string _ua = "";
    private string _referer = "";
    private int _timeoutMs = 30000;
    private long _rateBps;
    private long _rateTokens;
    private long _rateLastTicks;
    private readonly object _rateLock = new object();

    public long TotalBytes { get { return _total; } }
    public long BytesDownloaded { get { return Interlocked.Read(ref _bytes); } }
    public bool IsDone { get { return _done; } }
    public bool IsFailed { get { return _failed; } }
    public string LastError { get { return _error; } }
    public long RateBytesPerSec
    {
        get { return Interlocked.Read(ref _rateBps); }
        set { Interlocked.Exchange(ref _rateBps, value); }
    }

    private void ResetRateClock()
    {
        lock (_rateLock)
        {
            _rateTokens = 0;
            _rateLastTicks = Stopwatch.GetTimestamp();
        }
    }

    private void Throttle(int bytes)
    {
        if (Interlocked.Read(ref _rateBps) <= 0) return;
        while (!_cancel && !_failed)
        {
            int waitMs = 0;
            lock (_rateLock)
            {
                long rate = Interlocked.Read(ref _rateBps);
                if (rate <= 0) return;
                long now = Stopwatch.GetTimestamp();
                if (_rateLastTicks <= 0) _rateLastTicks = now;
                long elapsed = now - _rateLastTicks;
                if (elapsed > 0)
                {
                    double seconds = elapsed / (double)Stopwatch.Frequency;
                    long add = (long)(rate * seconds);
                    if (add > 0)
                    {
                        _rateTokens += add;
                        _rateLastTicks = now;
                        long cap = rate < 65536 ? 65536 : rate;
                        if (_rateTokens > cap) _rateTokens = cap;
                    }
                }
                if (_rateTokens >= bytes)
                {
                    _rateTokens -= bytes;
                    return;
                }
                waitMs = (int)Math.Ceiling((bytes - _rateTokens) * 1000.0 / rate);
                if (waitMs < 1) waitMs = 1;
                if (waitMs > 200) waitMs = 200;
            }
            Thread.Sleep(waitMs);
        }
    }

    private int BufferSize()
    {
        long rate = Interlocked.Read(ref _rateBps);
        if (rate <= 0) return 65536;
        long size = rate / 4;
        if (size < 1024) size = 1024;
        if (size > 65536) size = 65536;
        return (int)size;
    }

    public void Cancel()
    {
        _cancel = true;
        foreach (HttpWebRequest req in _requests)
        {
            try { req.Abort(); } catch { }
        }
    }

    public void Download(string url, string outFile, string ua, string referer, long total, int workers, int chunkSize, int timeoutMs)
    {
        if (total <= 0) throw new ArgumentException("total must be > 0");
        if (workers < 1) workers = 1;
        if (chunkSize < 65536) chunkSize = 65536;
        _url = url;
        _ua = ua;
        _referer = referer;
        _total = total;
        _timeoutMs = timeoutMs;
        _bytes = 0;
        _failed = false;
        _cancel = false;
        _done = false;
        _error = "";
        ResetRateClock();
        for (long pos = 0; pos < total; pos += chunkSize)
        {
            long end = pos + chunkSize - 1;
            if (end >= total) end = total - 1;
            _queue.Enqueue(new Chunk(pos, end));
        }
        try { ServicePointManager.DefaultConnectionLimit = Math.Max(64, ServicePointManager.DefaultConnectionLimit); } catch { }
        _file = new FileStream(outFile, FileMode.Create, FileAccess.Write, FileShare.Read);
        _file.SetLength(total);
        Thread[] threads = new Thread[workers];
        for (int i = 0; i < workers; i++)
        {
            threads[i] = new Thread(Worker);
            threads[i].IsBackground = true;
            threads[i].Start();
        }
        for (int i = 0; i < workers; i++) threads[i].Join();
        try { _file.Flush(); _file.Close(); } catch { }
        _done = true;
        if (_cancel) throw new Exception("cancelled");
        if (_failed) throw new Exception(_error);
        if (Interlocked.Read(ref _bytes) != total) throw new Exception("incomplete: " + Interlocked.Read(ref _bytes) + "/" + total);
    }

    public void DownloadSingle(string url, string outFile, string ua, string referer, long total, int timeoutMs)
    {
        _url = url;
        _ua = ua;
        _referer = referer;
        _total = total;
        _timeoutMs = timeoutMs;
        _bytes = 0;
        _failed = false;
        _cancel = false;
        _done = false;
        _error = "";
        ResetRateClock();
        try { ServicePointManager.DefaultConnectionLimit = Math.Max(64, ServicePointManager.DefaultConnectionLimit); } catch { }
        HttpWebRequest req = (HttpWebRequest)WebRequest.Create(url);
        req.Proxy = WebRequest.DefaultWebProxy;
        if (!String.IsNullOrEmpty(ua)) req.UserAgent = ua;
        if (!String.IsNullOrEmpty(referer)) req.Referer = referer;
        req.Timeout = timeoutMs;
        req.ReadWriteTimeout = timeoutMs;
        req.AllowAutoRedirect = true;
        req.KeepAlive = true;
        try { req.ServicePoint.ConnectionLimit = 64; } catch { }
        _requests.Add(req);
        try
        {
            using (HttpWebResponse resp = (HttpWebResponse)req.GetResponse())
            {
                if (resp.StatusCode != HttpStatusCode.OK && resp.StatusCode != HttpStatusCode.PartialContent)
                    throw new Exception("HTTP " + (int)resp.StatusCode);
                if (resp.ContentLength > 0) _total = resp.ContentLength;
                using (FileStream fs = new FileStream(outFile, FileMode.Create, FileAccess.Write, FileShare.Read))
                using (Stream stream = resp.GetResponseStream())
                {
                    byte[] buffer = new byte[BufferSize()];
                    int read;
                    while ((read = stream.Read(buffer, 0, buffer.Length)) > 0)
                    {
                        if (_cancel || _failed) break;
                        Throttle(read);
                        if (_cancel || _failed) break;
                        fs.Write(buffer, 0, read);
                        Interlocked.Add(ref _bytes, read);
                    }
                    fs.Flush();
                }
            }
            _done = true;
            if (_cancel) throw new Exception("cancelled");
            if (_failed) throw new Exception(_error);
            if (_total > 0 && Interlocked.Read(ref _bytes) != _total)
                throw new Exception("incomplete: " + Interlocked.Read(ref _bytes) + "/" + _total);
        }
        finally
        {
            HttpWebRequest removed;
            _requests.TryTake(out removed);
        }
    }

    private void Worker()
    {
        try
        {
            Chunk chunk;
            while (!_cancel && !_failed && _queue.TryDequeue(out chunk))
            {
                int attempt = 0;
                while (true)
                {
                    if (_cancel) return;
                    if (_failed) return;
                    try { DownloadChunk(chunk); break; }
                    catch (Exception ex)
                    {
                        if (_cancel) return;
                        attempt++;
                        if (attempt >= 3) { SetError(ex.Message); return; }
                        Thread.Sleep(300 * attempt);
                    }
                }
            }
        }
        catch (Exception ex) { SetError(ex.Message); }
    }

    private void DownloadChunk(Chunk chunk)
    {
        HttpWebRequest req = (HttpWebRequest)WebRequest.Create(_url);
        req.Proxy = WebRequest.DefaultWebProxy;
        if (!String.IsNullOrEmpty(_ua)) req.UserAgent = _ua;
        if (!String.IsNullOrEmpty(_referer)) req.Referer = _referer;
        req.AddRange(chunk.Start, chunk.End);
        req.Timeout = _timeoutMs;
        req.ReadWriteTimeout = _timeoutMs;
        req.AllowAutoRedirect = true;
        req.KeepAlive = true;
        try { req.ServicePoint.ConnectionLimit = 64; } catch { }
        _requests.Add(req);
        try
        {
            using (HttpWebResponse resp = (HttpWebResponse)req.GetResponse())
            {
                if (resp.StatusCode != HttpStatusCode.PartialContent)
                    throw new Exception("range not supported: HTTP " + (int)resp.StatusCode);
                using (Stream stream = resp.GetResponseStream())
                {
                    byte[] buffer = new byte[BufferSize()];
                    long written = 0;
                    int read;
                    while ((read = stream.Read(buffer, 0, buffer.Length)) > 0)
                    {
                        if (_cancel) return;
                        if (_failed) return;
                        Throttle(read);
                        if (_cancel) return;
                        if (_failed) return;
                        lock (_writeLock)
                        {
                            _file.Position = chunk.Start + written;
                            _file.Write(buffer, 0, read);
                        }
                        written += read;
                        Interlocked.Add(ref _bytes, read);
                    }
                    if (written != chunk.Length)
                        throw new Exception("chunk incomplete: " + written + "/" + chunk.Length);
                }
            }
        }
        finally
        {
            HttpWebRequest removed;
            _requests.TryTake(out removed);
        }
    }

    private void SetError(string message)
    {
        lock (_errorLock)
        {
            if (!_failed)
            {
                _failed = true;
                _error = message;
            }
        }
    }

    public void Dispose()
    {
        _cancel = true;
        try { if (_file != null) _file.Close(); } catch { }
    }
}
'@ -ErrorAction Stop
}

# 绝区零观感字体工厂：-Heavy 取超粗展示体（Noto Sans SC Black），否则常规黑体
function New-ZzzFont([float]$size, [switch]$Heavy) {
    if ('ZzzFont' -as [type]) {
        try { return [ZzzFont]::Get([float]$size, [bool]$Heavy) } catch {}
    }
    if ($Heavy) { return (New-Object System.Drawing.Font('Microsoft YaHei UI', $size, [System.Drawing.FontStyle]::Bold)) }
    return (New-Object System.Drawing.Font('Microsoft YaHei UI', $size))
}
# ----------------------------------------------------------------------------
# JSON / Hashtable 辅助
# ----------------------------------------------------------------------------
function ConvertTo-Hashtable($obj) {
    if ($null -eq $obj) { return $null }
    if ($obj -is [System.Collections.IEnumerable] -and $obj -isnot [string]) {
        $arr = @()
        foreach ($i in $obj) { $arr += ConvertTo-Hashtable $i }
        return ,$arr
    }
    if ($obj -is [System.Management.Automation.PSCustomObject]) {
        $h = @{}
        foreach ($p in $obj.PSObject.Properties) { $h[$p.Name] = ConvertTo-Hashtable $p.Value }
        return $h
    }
    return $obj
}

function Merge-Defaults($def, $act) {
    if ($null -eq $act) { return $def }
    foreach ($k in $def.Keys) {
        if (-not $act.ContainsKey($k)) { $act[$k] = $def[$k] }
        elseif ($def[$k] -is [hashtable] -and $act[$k] -is [hashtable]) { $act[$k] = Merge-Defaults $def[$k] $act[$k] }
    }
    return $act
}

function Write-Utf8NoBom([string]$path, [string]$text) {
    [IO.File]::WriteAllText($path, $text, (New-Object System.Text.UTF8Encoding($false)))
}

# ----------------------------------------------------------------------------
# 7-Zip 探测：安装版 / 便携版 / PATH / 注册表 / 自定义目录统一走这里
# ----------------------------------------------------------------------------
$script:Zzz7zProbeCache = @{}

function Get-Zzz7zInfo([string]$Path) {
    $p = ([string]$Path).Trim().Trim('"')
    if (-not $p) { return $null }
    try { $p = [IO.Path]::GetFullPath($p) } catch { return $null }
    if ($script:Zzz7zProbeCache.ContainsKey($p)) { return $script:Zzz7zProbeCache[$p] }
    $info = $null
    try {
        if (Test-Path -LiteralPath $p -PathType Leaf) {
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $p
            $psi.Arguments = 'i'
            $psi.UseShellExecute = $false
            $psi.CreateNoWindow = $true
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $proc = [System.Diagnostics.Process]::Start($psi)
            try {
                $outTask = $proc.StandardOutput.ReadToEndAsync()
                $null = $proc.StandardError.ReadToEndAsync()
                if ($proc.WaitForExit(3000)) {
                    $proc.WaitForExit()
                    $outText = ''
                    try { $outText = [string]$outTask.Result } catch {}
                    if ($proc.ExitCode -eq 0 -and $outText -match '(?i)7-Zip') {
                        $ver = ''
                        foreach ($line in @($outText -split "`r?`n")) {
                            $t = $line.Trim()
                            if ($t) {
                                if ($t -match '^7-Zip\s+([0-9][0-9A-Za-z\.\-]*)') { $ver = $Matches[1] }
                                break
                            }
                        }
                        $info = @{ Path = $p; Version = $ver }
                    }
                } else {
                    try { $proc.Kill() } catch {}
                }
            } finally {
                try { if ($proc -and -not $proc.HasExited) { $proc.Kill() } } catch {}
                try { $proc.Dispose() } catch {}
            }
        }
    } catch {}
    # 只缓存成功结果：用户装好 7-Zip 后无需重启管理器；失效路径由 -Refresh 重新探测。
    if ($info) { $script:Zzz7zProbeCache[$p] = $info } else { [void]$script:Zzz7zProbeCache.Remove($p) }
    return $info
}

function Test-Zzz7zExe([string]$Path) {
    return ($null -ne (Get-Zzz7zInfo $Path))
}

function Get-Zzz7zCandidates([string]$Preferred) {
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $out = New-Object System.Collections.ArrayList
    $add = {
        param([string]$p)
        if (-not $p) { return }
        $p = $p.Trim().Trim('"')
        if (-not $p) { return }
        try { $p = [IO.Path]::GetFullPath($p) } catch {}
        if ($seen.Add($p)) { [void]$out.Add($p) }
    }
    $pref = ([string]$Preferred).Trim().Trim('"')
    if ($pref) {
        & $add $pref
        try { if (Test-Path -LiteralPath $pref -PathType Container) { & $add (Join-Path $pref '7z.exe') } } catch {}
    }
    foreach ($rel in @('tools\7z.exe', '7z.exe', '7z\7z.exe')) {
        try { & $add (Join-Path $script:AppDir $rel) } catch {}
    }
    foreach ($base in @($env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramW6432)) {
        if ($base) { try { & $add (Join-Path $base '7-Zip\7z.exe') } catch {} }
    }
    if ($env:LOCALAPPDATA) {
        try { & $add (Join-Path $env:LOCALAPPDATA 'Programs\7-Zip\7z.exe') } catch {}
    }
    foreach ($k in @('HKLM:\SOFTWARE\7-Zip', 'HKLM:\SOFTWARE\WOW6432Node\7-Zip', 'HKCU:\Software\7-Zip')) {
        try {
            $rp = Get-ItemProperty -LiteralPath $k -ErrorAction Stop
            foreach ($vn in @('Path', 'Path64', 'Path32')) {
                try {
                    $dir = [string]$rp.$vn
                    if ($dir) {
                        $dir = [Environment]::ExpandEnvironmentVariables($dir.Trim().Trim('"'))
                        if ($dir) { & $add (Join-Path $dir '7z.exe') }
                    }
                } catch {}
            }
        } catch {}
    }
    foreach ($k in @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\7zFM.exe',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\App Paths\7zFM.exe',
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\App Paths\7zFM.exe',
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\7z.exe',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\App Paths\7z.exe',
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\App Paths\7z.exe'
    )) {
        try {
            $ik = Get-Item -LiteralPath $k -ErrorAction Stop
            $val = [string]$ik.GetValue('')
            if ($val) {
                $val = [Environment]::ExpandEnvironmentVariables($val.Trim().Trim('"'))
                if ($val -match '\.exe$') { & $add (Join-Path (Split-Path -Parent $val) '7z.exe') }
            }
        } catch {}
    }
    try {
        $g = Get-Command '7z.exe' -ErrorAction SilentlyContinue
        if ($g) { & $add ([string]$g.Source) }
    } catch {}
    try {
        foreach ($drv in [IO.DriveInfo]::GetDrives()) {
            if ($drv.DriveType -ne [IO.DriveType]::Fixed) { continue }
            $root = $drv.RootDirectory.FullName
            try { & $add (Join-Path $root '7-Zip\7z.exe') } catch {}
            try {
                foreach ($d in @(Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue)) {
                    if ($d.Name -match '(?i)^7-?zip') { & $add (Join-Path $d.FullName '7z.exe') }
                }
            } catch {}
        }
    } catch {}
    return $out.ToArray()
}

function Find-ZzzSevenZip([string]$Preferred) {
    foreach ($c in @(Get-Zzz7zCandidates $Preferred)) {
        $info = Get-Zzz7zInfo $c
        if ($info) { return $info }
    }
    return $null
}

function Resolve-ZzzSevenZip([switch]$Persist, [switch]$Refresh) {
    if ($Refresh) { $script:Zzz7zProbeCache = @{} }
    $cur = ''
    try { if ($script:Settings) { $cur = [string]$script:Settings.sevenZip } } catch {}
    $info = $null
    if ($cur) { $info = Get-Zzz7zInfo $cur }
    if (-not $info) {
        $found = Find-ZzzSevenZip $cur
        if ($found) {
            $info = $found
            if ([string]$found.Path -ne $cur) {
                try {
                    $script:Settings.sevenZip = [string]$found.Path
                    $suffix = if ($cur) { '（原路径失效：' + $cur + '）' } else { '' }
                    Write-Log ('7-Zip 自动探测：' + $found.Path + $suffix)
                    if ($Persist) { try { Save-Settings } catch { Write-Log ('保存 7-Zip 路径失败：' + $_.Exception.Message) } }
                } catch {}
            }
        }
    }
    return $info
}

# ----------------------------------------------------------------------------
# 设置
# ----------------------------------------------------------------------------
# ---- 便携默认值：换台电脑也能直接跑。路径全部现场探测，绝不写死某台机器的盘符/用户名 ----
function Get-ZzzPortableDefaults {
    $appdata = ''
    try { $appdata = [Environment]::GetFolderPath('ApplicationData') } catch {}
    if (-not $appdata) { $appdata = Join-Path $env:USERPROFILE 'AppData\Roaming' }
    $pf = $env:ProgramFiles
    $pf86 = ${env:ProgramFiles(x86)}

    # ① XXMI 的 Mods 目录（ZZMI 插件的常规位置）
    $mods = Join-Path $appdata 'XXMI Launcher\ZZMI\Mods'
    foreach ($c in @((Join-Path $appdata 'XXMI Launcher\ZZMI\Mods'),
                     (Join-Path $appdata 'XXMI Launcher\ZZMI\Mods\..\Mods'),
                     (Join-Path $appdata 'XXMI Launcher\Mods'))) {
        if ($c -and (Test-Path -LiteralPath $c)) { $mods = $c; break }
    }
    # 便携版可能被放在 E:\xxml... 这类自定义目录，启动时扫一遍盘根目录
    $portableRoots = New-Object System.Collections.ArrayList
    try {
        foreach ($drv in @(Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue)) {
            $r = [string]$drv.Root
            if (-not $r -or -not (Test-Path -LiteralPath $r)) { continue }
            try {
                foreach ($d in @(Get-ChildItem -LiteralPath $r -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '(?i)^(xxml|xxmi)' })) {
                    if (-not $portableRoots.Contains($d.FullName)) { [void]$portableRoots.Add($d.FullName) }
                }
            } catch {}
        }
    } catch {}
    foreach ($pr in $portableRoots) {
        foreach ($rel in @('ZZMI\Mods', 'Mods')) {
            $c = Join-Path $pr $rel
            if (Test-Path -LiteralPath $c) { $mods = $c; break }
        }
        if (Test-Path -LiteralPath $mods) { break }
    }

    # ② 7-Zip（安装版 / 便携版 / PATH / 本程序目录）
    # ② 7-Zip（安装版 / 便携版 / PATH / 注册表 / 自定义目录）
    $seven = ''
    $zinfo = Find-ZzzSevenZip
    if ($zinfo) { $seven = [string]$zinfo.Path }

    # ③ XXMI Launcher（用于"启动游戏"）
    $xxmi = ''
    $xc = New-Object System.Collections.ArrayList
    [void]$xc.Add((Join-Path $appdata 'XXMI Launcher\Resources\Bin\XXMI Launcher.exe'))
    if ($pf)   { [void]$xc.Add((Join-Path $pf 'XXMI Launcher\XXMI Launcher.exe')) }
    if ($pf86) { [void]$xc.Add((Join-Path $pf86 'XXMI Launcher\XXMI Launcher.exe')) }
    $xc.Add((Join-Path $script:AppDir 'XXMI Launcher.exe'))
    foreach ($pr in $portableRoots) {
        [void]$xc.Add((Join-Path $pr 'Resources\Bin\XXMI Launcher.exe'))
        [void]$xc.Add((Join-Path $pr 'XXMI Launcher.exe'))
    }
    try {
        foreach ($d in @('Desktop', 'Programs')) {
            $dd = [Environment]::GetFolderPath($d)
            if ($dd -and (Test-Path -LiteralPath $dd)) { [void]$xc.Add((Join-Path $dd 'XXMI Launcher.exe')) }
        }
    } catch {}
    foreach ($c in @($xc)) { if ($c -and (Test-Path -LiteralPath $c)) { $xxmi = $c; break } }

    return @{ modsPath = $mods; sevenZip = $seven; xxmi = $xxmi }
}

$pd = Get-ZzzPortableDefaults

# 新装默认背景：使用随包的 bg-default.mp4。
# 视频不存在时退回随包静帧，再不存在则使用橙色渐变，不依赖开发机上的绝对路径。
$defBgKind = 'gradient'
$defBgPath = ''
$defVid = Join-Path $script:AppDir 'bg-default.mp4'
$defStill = Join-Path $script:AppDir 'bg-default.png'
if (Test-Path -LiteralPath $defVid) {
    $defBgKind = 'video'
    $defBgPath = $defVid
} elseif (Test-Path -LiteralPath $defStill) {
    $defBgKind = 'image'
    $defBgPath = $defStill
}

$script:DefaultSettings = @{
    modsPath    = [string]$pd.modsPath
    hotkey      = @{ ctrl = $true; alt = $false; shift = $false; key = 'F12' }
    alwaysOnTop = $false
    contentFilter = 'all'
    # 窗口适配档位：1920x1080 / 2560x1440 / 3840x2160
    # 以 1080p 为基准，窗口、控件和文字分别按 1.0 / 1.333 / 2.0 倍显示
    windowProfile = '1920x1080'
    tempDir     = ''
    backupDir   = ''
    backupKeepDays = 7
    # MOD 包下载限速（MB/s）：0 = 不限速；只影响 MOD 包下载，不影响图标/元数据。
    downloadLimitMBps = 0
    sevenZip    = [string]$pd.sevenZip
    launchGame  = @{
        exe  = [string]$pd.xxmi
        args = '--nogui --xxmi ZZMI'
    }
    # 开场动画与启动游戏动画分开保存；1 个=固定，多个=每次随机
    animations  = @{
        opening = @('intro-opening.webm')
        launch  = @(
            'webui\animations\launch-scene.webm',
            'webui\animations\launch-zzz-seed.mp4',
            'webui\animations\launch-ellen.mp4',
            'webui\animations\launch-yeshunguang.mp4'
        )
    }
    # 窗口背景：gradient / image / video（桌面模糊 blur 已停用，见 archive\透明桌面-已停用）
    # 新装默认底：随包的 fairy 静帧（bg-default.png），没有这张图才退本机壁纸视频 / 橙色渐变
    background  = @{
        kind  = $defBgKind
        path  = $defBgPath
        scrim = 15
        motion = $true
    }
    # GameBanana 站点：默认自动追踪官方绝区零分区；用户手填后改为 manual，不再自动追踪。
    customModGroups = @()
    customModAssignments = @{}
    gbSiteUrl       = 'https://gamebanana.com/games/19567'
    gbSiteMode      = 'auto'
    gbSiteCheckedAt = ''
}

$script:SettingsFileMissing = -not (Test-Path -LiteralPath $script:SettingsFile)

$defHash = ConvertTo-Hashtable (($script:DefaultSettings | ConvertTo-Json -Depth 8) | ConvertFrom-Json)
$actHash = $null
if (Test-Path -LiteralPath $script:SettingsFile) {
    try { $actHash = ConvertTo-Hashtable (Get-Content -LiteralPath $script:SettingsFile -Raw -Encoding UTF8 | ConvertFrom-Json) }
    catch { Write-Log ('settings.json 解析失败：' + $_.Exception.Message) }
}
$script:Settings = Merge-Defaults $defHash $actHash
# 老版本 settings.json 里没有 bgVer 标记（合并默认值会补上，所以必须看原始文件）
$script:SettingsBgLegacy = -not ($actHash -and $actHash.ContainsKey('bgVer'))
if ([string]::IsNullOrWhiteSpace([string]$script:Settings.modsPath)) { $script:Settings.modsPath = $defHash.modsPath }

# 启动时按已保存的站点校正全局 BaseUrl / GameId；格式不合法就回到默认官方分区。
try {
    $site0 = [string]$script:Settings.gbSiteUrl
    if ($site0 -match '^https?://(?:www\.)?gamebanana\.com/(?:mods/)?games/(\d+)/?$') {
        $script:GBGameId = [int]$Matches[1]
        $script:GBBaseUrl = 'https://gamebanana.com'
    } else {
        $script:Settings.gbSiteUrl = $script:GBSiteDefault
        $script:Settings.gbSiteMode = 'auto'
    }
} catch {}

function Save-Settings {
    Write-Utf8NoBom $script:SettingsFile (($script:Settings | ConvertTo-Json -Depth 8))
}

# 旧版 settings.json 里的 sevenZip 可能为空或已失效：启动时自动重新探测一次（有效的自定义路径不会被覆盖）。
if (-not $script:SettingsFileMissing) {
    try { $null = Resolve-ZzzSevenZip -Persist } catch { Write-Log ('7-Zip 启动探测失败：' + $_.Exception.Message) }
}

# ---- 窗口适配：1080p / 2K / 4K 三档，文字与控件一起缩放 ----
function Get-WindowProfileInfo([string]$profile) {
    switch ([string]$profile) {
        '2560x1440' { return @{ Name = '2560x1440'; Width = 2560; Height = 1440; Scale = (4.0 / 3.0) } }
        '3840x2160' { return @{ Name = '3840x2160'; Width = 3840; Height = 2160; Scale = 2.0 } }
        default     { return @{ Name = '1920x1080'; Width = 1920; Height = 1080; Scale = 1.0 } }
    }
}
$script:WindowProfile = [string]$script:Settings.windowProfile
$script:WindowProfileInfo = Get-WindowProfileInfo $script:WindowProfile
$script:WindowProfile = [string]$script:WindowProfileInfo.Name
$script:UiScale = [double]$script:WindowProfileInfo.Scale
$script:ApplyingUiScale = $false
function Z([float]$value) { return [int][Math]::Round($value * $script:UiScale) }

function Set-MainWindowBounds([hashtable]$info) {
    if (-not $script:Form) { return }
    $screen = [System.Windows.Forms.Screen]::FromControl($script:Form)
    $wa = $screen.WorkingArea
    $winW = [Math]::Min([int]$info.Width, [Math]::Max(960, $wa.Width - 40))
    $winH = [Math]::Min([int]$info.Height, [Math]::Max(600, $wa.Height - 40))
    $script:Form.MinimumSize = New-Object System.Drawing.Size([Math]::Min((Z 1000), $winW), [Math]::Min((Z 640), $winH))
    if ($script:Form.WindowState -ne [System.Windows.Forms.FormWindowState]::Maximized) {
        $script:Form.Width = $winW
        $script:Form.Height = $winH
        $script:Form.Location = New-Object System.Drawing.Point(($wa.Left + [int](($wa.Width - $winW) / 2)), ($wa.Top + [int](($wa.Height - $winH) / 2)))
    }
}

function Update-ScaledMetrics {
    # 不挂在 Control.Font 上的自绘字体要单独更新；Form.Scale 不会碰这些缓存
    if ($script:DrawCache) {
        try { if ($script:DrawCache.Bold9) { $script:DrawCache.Bold9.Dispose() } } catch {}
        $script:DrawCache.Bold9 = New-ZzzFont (9 * $script:UiScale) -Heavy
    }
    try { if ($script:RootCatFont) { $script:RootCatFont.Dispose() } } catch {}
    if ($script:AgePanel) {
        $script:RootCatFont = New-ZzzFont (9.5 * $script:UiScale) -Heavy
        $script:RootCatRowTop = Z 256
        $script:RootCatRowH = Z 26
    }
    if ($script:SortBox) { $script:SortBox.ItemHeight = Z 22 }
    if ($script:CatBox) { $script:CatBox.ItemHeight = Z 28 }
    if ($script:BrowseSplit) {
        $script:BrowseSplit.Panel1MinSize = Z 186
        $script:BrowseSplit.SplitterWidth = Z 3
        try { $script:BrowseSplit.SplitterDistance = Z 196 } catch {}
    }
    if ($script:Split) {
        # Panel2MinSize 会立刻校验当前 SplitterDistance；缩放中宽度尚未排好，交给 Arrange-UI 统一处理
        $script:Split.SplitterWidth = Z 4
    }
    if ($script:BrowseBottom) { $script:BrowseBottom.Height = Z 46 }
    if ($script:BrowseBar) { $script:BrowseBar.Height = Z 42 }
    if ($script:InfoBtnPanel) { $script:InfoBtnPanel.Height = Z 38 }
    if ($script:BrowseFlow -and $script:BrowseFlow.PSObject.Properties['WheelPixels']) { $script:BrowseFlow.WheelPixels = Z 108 }
}

function Scale-ControlFontTree([System.Windows.Forms.Control]$root, [float]$ratio) {
    if (-not $root -or [Math]::Abs($ratio - 1.0) -lt 0.001) { return }
    $stack = New-Object System.Collections.Stack
    $stack.Push($root)
    while ($stack.Count -gt 0) {
        $c = $stack.Pop()
        try {
            $old = $c.Font
            if ($old) {
                $newSize = [float][Math]::Max(6.0, $old.Size * $ratio)
                $c.Font = New-Object System.Drawing.Font($old.FontFamily, $newSize, $old.Style)
            }
        } catch {}
        foreach ($child in $c.Controls) { $stack.Push($child) }
    }
}

function Scale-ZzzDialog([System.Windows.Forms.Form]$form) {
    if ($form -and [Math]::Abs($script:UiScale - 1.0) -gt 0.001) {
        $form.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::None
        $form.Scale([float]$script:UiScale)
        Scale-ControlFontTree $form ([float]$script:UiScale)
    }
}

function Set-MainWindowProfile([string]$profile, [bool]$persist = $true) {
    $info = Get-WindowProfileInfo $profile
    $newScale = [double]$info.Scale
    $oldScale = [double]$script:UiScale
    if (-not $script:Form) {
        $script:WindowProfile = [string]$info.Name
        $script:UiScale = $newScale
        return
    }
    $script:ApplyingUiScale = $true
    try {
        $script:Form.SuspendLayout()
        if ([Math]::Abs($newScale - $oldScale) -gt 0.001) {
            $ratio = [float]($newScale / $oldScale)
            $script:Form.Scale($ratio)
            Scale-ControlFontTree $script:Form $ratio
        }
        $script:UiScale = $newScale
        $script:WindowProfile = [string]$info.Name
        $script:WindowProfileInfo = $info
        Set-MainWindowBounds $info
        Update-ScaledMetrics
        $script:ApplyingUiScale = $false
        Arrange-UI
        $script:Form.PerformLayout()
        $script:Form.Invalidate($true)
        if ($script:Form.Visible -and $script:ListView) { try { Update-List -Force -NoNotes } catch {} }
        if ($persist) {
            $script:Settings.windowProfile = $script:WindowProfile
            Save-Settings
        }
        Write-Log ('窗口适配: ' + $script:WindowProfile + ' scale=' + $script:UiScale + ' window=' + $script:Form.Width + 'x' + $script:Form.Height)
    } catch { Write-Log ('窗口适配失败: ' + $_.Exception.ToString()) }
    finally {
        $script:ApplyingUiScale = $false
        try { $script:Form.ResumeLayout($true) } catch {}
    }
}

# 第一次运行（没有 settings.json）：把探测结果落盘，用户随手能改，也不会每次重算
if ($script:SettingsFileMissing) {
    try {
        Save-Settings
        Write-Log ('首次运行：已生成 settings.json（Mods=' + $script:Settings.modsPath + ' 7z=' + $script:Settings.sevenZip + ' XXMI=' + $script:Settings.launchGame.exe + '）')
    } catch { Write-Log ('写默认 settings.json 失败: ' + $_.Exception.Message) }
}

# ----------------------------------------------------------------------------
# 物理盘定位（Mods 可能是 Junction，比如 C:\...\ZZMI\Mods -> E:\XXMI Mods）
# 下载、解压、备份都要落在 Mods 真正所在的那块盘上，不能悄悄写到 C 盘
# ----------------------------------------------------------------------------
function Get-ModsVolumeRoot {
    if ($script:ModsVolumeRoot_) { return $script:ModsVolumeRoot_ }
    $p = [string]$script:Settings.modsPath
    $root = ''
    try {
        for ($i = 0; $i -lt 12 -and $p; $i++) {
            $it = Get-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue
            if (-not $it) { break }
            $tg = @($it.Target)
            if ($it.LinkType -and $tg.Count -gt 0 -and $tg[0]) { $p = [string]$tg[0]; continue }
            if (-not $it.Parent) { $root = [IO.Path]::GetPathRoot($it.FullName); break }
            $p = $it.Parent.FullName
        }
    } catch {}
    if (-not $root) {
        try { $root = [IO.Path]::GetPathRoot([IO.Path]::GetFullPath([string]$script:Settings.modsPath)) } catch { $root = 'C:\' }
    }
    $script:ModsVolumeRoot_ = $root
    return $root
}

# ----------------------------------------------------------------------------
# 内置目录（mod 名称 / 作者 / 来源）
# ----------------------------------------------------------------------------
$script:Catalog = @()
if (Test-Path -LiteralPath $script:CatalogFile) {
    try {
        $loaded = ConvertTo-Hashtable (Get-Content -LiteralPath $script:CatalogFile -Raw -Encoding UTF8 | ConvertFrom-Json)
        if ($null -ne $loaded) { $script:Catalog = @($loaded) }
    } catch { Write-Log ('mods-catalog.json 解析失败：' + $_.Exception.Message) }
}

function Save-Catalog {
    Write-Utf8NoBom $script:CatalogFile (($script:Catalog | ConvertTo-Json -Depth 8))
}

function Set-CatalogEntry($entry, [bool]$Save = $true) {
    $found = $false
    for ($i = 0; $i -lt $script:Catalog.Count; $i++) {
        if ($script:Catalog[$i].folder -eq $entry.folder) { $script:Catalog[$i] = $entry; $found = $true; break }
    }
    if (-not $found) { $script:Catalog += $entry }
    if ($Save) { Save-Catalog }
}

# ----------------------------------------------------------------------------
# 3dmigoto Mods 目录操作
# ----------------------------------------------------------------------------
function Get-InstalledMods {
    $p = $script:Settings.modsPath
    if ([string]::IsNullOrWhiteSpace($p) -or -not (Test-Path -LiteralPath $p)) { return @() }
    @(Get-ChildItem -LiteralPath $p -Directory | Sort-Object { Get-BaseName $_.Name })
}

function Test-ModFolderDisplayable([string]$Path) {
    # ZZMI 会递归读取 Mods；管理器也必须识别“外层只有 .locktest，真正 ini/dds 在子目录”的 MOD。
    # 找到第一份有效载荷就立即停止，避免为了判断一个目录而遍历完整大 MOD。
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return $false }
    $payloadExt = @('.ini', '.dds', '.buf', '.ib', '.vb', '.fmt', '.json', '.xml', '.cfg', '.hlsl', '.png', '.jpg', '.jpeg', '.webp', '.zip', '.7z', '.rar', '.pak', '.bin')
    $files = @(Get-ChildItem -LiteralPath $Path -File -Force -ErrorAction SilentlyContinue)
    foreach ($f in $files) {
        if ($payloadExt -contains $f.Extension.ToLowerInvariant()) { return $true }
    }
    try {
        foreach ($f in [IO.Directory]::EnumerateFiles($Path, '*', [IO.SearchOption]::AllDirectories)) {
            if ($payloadExt -contains [IO.Path]::GetExtension($f).ToLowerInvariant()) { return $true }
        }
    } catch {
        foreach ($f in @(Get-ChildItem -LiteralPath $Path -File -Recurse -Force -ErrorAction SilentlyContinue)) {
            if ($payloadExt -contains $f.Extension.ToLowerInvariant()) { return $true }
        }
    }
    return $false
}

function Get-BaseName([string]$name) {
    return ($name -replace '^DISABLED\s?', '')
}

function Get-ModEnabled($dirInfo) {
    return ($dirInfo.Name -notmatch '^DISABLED')
}

function Set-ModEnabled($dirInfo, [bool]$enabled) {
    $name   = $dirInfo.Name
    $base   = Get-BaseName $name
    $target = if ($enabled) { $base } else { 'DISABLED ' + $base }
    if ($target -eq $name) { return $dirInfo }
    $src = $dirInfo.FullName
    $dst = Join-Path $dirInfo.Parent.FullName $target
    $errs = @()
    # 先直接改名：正常情况一次就成，避免每次调用都做 GC（那是点击卡顿的主因）
    for ($round = 1; $round -le 3; $round++) {
    if ($round -gt 1) {
        # 只有失败后才释放本进程占用的文件句柄（缩略图/元数据），再重试
        [GC]::Collect(); [GC]::WaitForPendingFinalizers(); [GC]::Collect()
        Start-Sleep -Milliseconds 120
    }
    $errs = @()
    try { Rename-Item -LiteralPath $src -NewName $target -ErrorAction Stop; return (Get-Item -LiteralPath $dst -Force) }
    catch { $errs += ('Rename-Item: ' + $_.Exception.Message) }
    # 2) .NET Directory.Move（直接系统调用，可能绕过部分拦截）
    try { [IO.Directory]::Move($src, $dst); return (Get-Item -LiteralPath $dst -Force) }
    catch { $errs += ('IO.Move: ' + $_.Exception.Message) }
    # 3) FileSystemObject COM
    try {
        $fso = New-Object -ComObject Scripting.FileSystemObject
        $fso.MoveFolder($src, $dst)
        return (Get-Item -LiteralPath $dst -Force)
    } catch { $errs += ('FSO: ' + $_.Exception.Message) }
    Write-Log ('改名第 ' + $round + ' 轮失败：' + $target)
    [GC]::Collect(); [GC]::WaitForPendingFinalizers(); [GC]::Collect()
    Start-Sleep -Milliseconds 250
    }
    throw ('文件夹改名被系统拦截（可能被游戏或预览占用）。' + ($errs -join ' | '))
}

function Set-ItemEnabled($item, [bool]$enabled) {
    $cur = Get-ModEnabled $item.Tag.Dir
    if ($cur -eq $enabled) {
        if ($item.Checked -ne $enabled) {
            $script:Populating = $true
            try { $item.Checked = $enabled } finally { $script:Populating = $false }
        }
        return $true
    }
    $newDir = Set-ModEnabled $item.Tag.Dir $enabled
    $item.Tag.Dir = $newDir
    $item.Tag.BaseName = (Get-BaseName $newDir.Name)
    if ($item.SubItems.Count -ge 4) { $item.SubItems[3].Text = if ($enabled) { '已启用' } else { '已禁用' } }
    $script:Populating = $true
    try { $item.Checked = $enabled } finally { $script:Populating = $false }
    # 勾选框是自绘的，位置在列 0 中间，必须主动失效这一行，否则旧勾/新勾会残留
    try { $script:ListView.Invalidate($item.Bounds) } catch {}
    return $true
}

function Copy-ModTree([string]$srcDir, [string]$dstDir) {
    # 同一块物理盘时直接改名搬移：瞬间完成，也不会在盘上留两份占用
    if (Test-ModsVol $srcDir) {
        try {
            Move-Item -Path (Join-Path $srcDir '*') -Destination $dstDir -Force -ErrorAction Stop
            return
        } catch { Write-Log ('同盘搬移失败，退回复制：' + $_.Exception.Message) }
    }
    try {
        Copy-Item -Path (Join-Path $srcDir '*') -Destination $dstDir -Recurse -Force -ErrorAction Stop
        return
    } catch { Write-Log ('Copy-Item 失败，改用 robocopy: ' + $_.Exception.Message) }
    $robocopy = Join-Path $env:SystemRoot 'System32\robocopy.exe'
    if (Test-Path -LiteralPath $robocopy) {
        $null = Start-Process -FilePath $robocopy -ArgumentList ('"{0}" "{1}" /E /NFL /NDL /NJH /NJS' -f $srcDir, $dstDir) -Wait -WindowStyle Hidden -ErrorAction SilentlyContinue
        if ((Get-ChildItem -LiteralPath $dstDir -Force -ErrorAction SilentlyContinue | Measure-Object).Count -gt 0) { return }
    }
    throw '复制文件被系统拦截（Copy-Item 与 robocopy 均失败），请检查安全软件设置'
}

# ----------------------------------------------------------------------------
# 元数据解析（内置目录 + 未识别兜底）
# ----------------------------------------------------------------------------
function Resolve-ModMeta([string]$folderName) {
    $base = Get-BaseName $folderName
    foreach ($c in $script:Catalog) {
        if ($c.folder -eq $base -or $c.folder -eq $folderName) { return $c }
    }
    return @{ folder = $base; name = $base; author = '未知'; source = '未识别'; url = ''; category = ''; desc = '' }
}

# ----------------------------------------------------------------------------
# 图标
# ----------------------------------------------------------------------------
# 封面路径落盘缓存：给每个 mod 递归找封面是启动最贵的一步（15 个 mod 要 1.4 秒），
# 把「目录最后修改时间 → 命中的封面文件」记到 icons\iconpath-cache.json，
# 下次启动目录没变就直接命中，不再碰磁盘枚举。
function Get-IconPathCacheFile { return (Join-Path $script:AppDir 'icons\iconpath-cache.json') }

function Read-IconPathCache {
    if ($null -ne $script:IconPathDisk) { return $script:IconPathDisk }
    $m = @{}
    try {
        $p = Get-IconPathCacheFile
        if (Test-Path -LiteralPath $p) {
            $o = Get-Content -LiteralPath $p -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($k in $o.PSObject.Properties) {
                $st = 0L
                try { $st = [long]$k.Value.s } catch { $st = 0L }
                $m[[string]$k.Name] = @{ Stamp = $st; Path = [string]$k.Value.p }
            }
        }
    } catch {}
    $script:IconPathDisk = $m
    return $m
}

function Save-IconPathCache {
    if (-not $script:IconPathDirty) { return }
    if ($null -eq $script:IconPathDisk) { return }
    try {
        $o = @{}
        foreach ($k in @($script:IconPathDisk.Keys)) {
            $e = $script:IconPathDisk[$k]
            $o[$k] = @{ s = [string]$e.Stamp; p = [string]$e.Path }
        }
        $json = $o | ConvertTo-Json -Depth 4 -Compress
        $f = Get-IconPathCacheFile
        $d = Split-Path -Parent $f
        if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
        [IO.File]::WriteAllText($f, $json, (New-Object System.Text.UTF8Encoding($false)))
        $script:IconPathDirty = $false
        Write-Log ('封面路径缓存已落盘: ' + @($script:IconPathDisk.Keys).Count + ' 条')
    } catch { Write-Log ('封面路径缓存落盘失败: ' + $_.Exception.Message) }
}

function Get-ModIconPath($meta, $folderPath) {
    if ($meta -and $meta.icon) {
        $abs = [string]$meta.icon
        if (-not [IO.Path]::IsPathRooted($abs)) { $abs = Join-Path $script:AppDir $abs }
        if (Test-Path -LiteralPath $abs) { return $abs }
    }
    if ([string]::IsNullOrWhiteSpace($folderPath) -or -not (Test-Path -LiteralPath $folderPath)) { return $null }
    # 缓存：按文件夹最后修改时间做 key，避免每次刷新都递归扫一遍目录（递归扫是卡顿大户）
    if (-not $script:IconCache) { $script:IconCache = @{} }
    $key = $folderPath.ToLowerInvariant()
    $stamp = 0L
    try { $stamp = (Get-Item -LiteralPath $folderPath -Force).LastWriteTimeUtc.Ticks } catch {}
    if ($script:IconCache.ContainsKey($key)) {
        $e = $script:IconCache[$key]
        if ($e.Stamp -eq $stamp) { return $e.Path }
    }
    # 落盘缓存命中：直接跳过下面的递归枚举（这一步是唯一的大开销）
    $diskIco = Read-IconPathCache
    if ($diskIco.ContainsKey($key)) {
        $de = $diskIco[$key]
        if ($de.Stamp -eq $stamp) {
            $dp = [string]$de.Path
            if (-not $dp -or (Test-Path -LiteralPath $dp)) {
                $script:IconCache[$key] = @{ Stamp = $stamp; Path = $dp }
                return $dp
            }
        }
    }
    # .NET 枚举 + 显式扩展名白名单：Get-ChildItem 的 -Include 会把 .dds 等大文件也带进来，
    # 那些几十 MB 的贴图解码会抛 OutOfMemory 并白白耗掉几秒
    $cand = @()
    try {
        $di = New-Object System.IO.DirectoryInfo($folderPath)
        $cand = @($di.EnumerateFiles('*', [System.IO.SearchOption]::AllDirectories) |
            Where-Object { $_.Extension -match '^\.(png|jpg|jpeg|bmp|gif)$' -and $_.Length -ge 20KB -and $_.Length -le 16MB -and $_.FullName -notmatch 'ShaderFixes|ShaderCache|\\Frames\\' })
    } catch { $cand = @() }
    $imgs = @($cand | Where-Object { $_.Length -ge 80KB } |
        Sort-Object @{Expression = { if ($_.Name -match 'preview|cover|icon|background|menu') { 0 } else { 1 } }}, @{Expression = { $_.Length }; Descending = $true})
    if ($imgs.Count -eq 0) {
        $imgs = @($cand | Sort-Object Length -Descending)
    }
    $found = if ($imgs.Count -gt 0) { $imgs[0].FullName } else { $null }
    $script:IconCache[$key] = @{ Stamp = $stamp; Path = $found }
    try {
        $diskIco2 = Read-IconPathCache
        $diskIco2[$key] = @{ Stamp = $stamp; Path = [string]$found }
        $script:IconPathDirty = $true
    } catch {}
    if ($found) { return $found }
    return $null
}

function New-ThumbImage([string]$path, [int]$size = 44) {
    try {
        if (-not $script:ThumbCache) { $script:ThumbCache = @{} }
        $stamp = 0L; $len = 0
        try { $fi = Get-Item -LiteralPath $path -Force -ErrorAction Stop; $stamp = $fi.LastWriteTimeUtc.Ticks; $len = $fi.Length } catch { return $null }
        $key = ($path.ToLowerInvariant() + '|' + $size + '|' + $stamp + '|' + $len)
        # 落盘缓存：每张图缩到 44px 要 20ms 上下，十几个 mod 就是半秒；
        # 存成 png 后下次启动直接读小图（几十年都没问题，键里带了修改时间和大小）
        $cacheFile = ''
        try {
            $md5 = [System.Security.Cryptography.MD5]::Create()
            $hash = ([BitConverter]::ToString($md5.ComputeHash([Text.Encoding]::UTF8.GetBytes($key)))).Replace('-', '').ToLowerInvariant()
            $md5.Dispose()
            $cacheDir = Join-Path $script:AppDir 'icons'
            if (-not (Test-Path -LiteralPath $cacheDir)) { New-Item -ItemType Directory -Path $cacheDir -Force | Out-Null }
            $cacheFile = Join-Path $cacheDir ('thumb-' + $size + '-' + $hash.Substring(0, 16) + '.png')
        } catch { $cacheFile = '' }
        if ($cacheFile -and (Test-Path -LiteralPath $cacheFile)) {
            try {
                $ci = [System.Drawing.Image]::FromFile($cacheFile)
                $cb = New-Object System.Drawing.Bitmap($ci)
                $ci.Dispose()
                try { $script:ThumbCache[$key] = New-Object System.Drawing.Bitmap($cb) } catch {}
                return $cb
            } catch {}
        }
        if ($script:ThumbCache.ContainsKey($key)) {
            $c = $script:ThumbCache[$key]
            try { return (New-Object System.Drawing.Bitmap($c)) } catch {}
        }
        $src = [System.Drawing.Image]::FromFile($path)
        $t = New-Object System.Drawing.Bitmap($size, $size)
        $g = [System.Drawing.Graphics]::FromImage($t)
        $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
        $g.Clear([System.Drawing.Color]::FromArgb(24, 24, 32))
        # 居中裁切铺满（cover），而不是整图缩进去留黑边：横版封面在 44px 里才不会只剩一条
        $scale = [Math]::Max($size / $src.Width, $size / $src.Height)
        $w = [int][Math]::Ceiling($src.Width * $scale); $h = [int][Math]::Ceiling($src.Height * $scale)
        $x = [int](($size - $w) / 2); $y = [int](($size - $h) / 2)
        $g.DrawImage($src, $x, $y, $w, $h)
        $g.Dispose(); $src.Dispose()
        # 留一份缩小后的副本做缓存，下次刷新直接复用，不再解码原图
        try { $script:ThumbCache[$key] = New-Object System.Drawing.Bitmap($t) } catch {}
        if ($cacheFile) { try { $t.Save($cacheFile, [System.Drawing.Imaging.ImageFormat]::Png) } catch {} }
        return $t
    } catch { return $null }
}

function New-ColorFromHsv([double]$h, [double]$s, [double]$v) {
    $h = $h % 360; if ($h -lt 0) { $h += 360 }
    $h = $h / 60.0
    $i = [Math]::Floor($h); $f = $h - $i
    $p = $v * (1 - $s); $q = $v * (1 - $s * $f); $t = $v * (1 - $s * (1 - $f))
    switch ($i) {
        0 { $r = $v; $g = $t; $b = $p }
        1 { $r = $q; $g = $v; $b = $p }
        2 { $r = $p; $g = $v; $b = $t }
        3 { $r = $p; $g = $q; $b = $v }
        4 { $r = $t; $g = $p; $b = $v }
        default { $r = $v; $g = $p; $b = $q }
    }
    return [System.Drawing.Color]::FromArgb([int](255 * $r), [int](255 * $g), [int](255 * $b))
}

function New-LetterIcon([string]$name, [bool]$enabled, [int]$size = 44) {
    $bmp = New-Object System.Drawing.Bitmap($size, $size)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::AntiAlias
    if ($enabled) {
        $sum = 0; foreach ($ch in $name.ToCharArray()) { $sum += [int]$ch }
        $c = New-ColorFromHsv ($sum % 360) 0.45 0.30
        $g.Clear([System.Drawing.Color]::FromArgb(30, 30, 42))
        $brush = New-Object System.Drawing.SolidBrush($c)
        $r = [Math]::Max(2, [int]($size * 0.05))
        $g.FillEllipse($brush, $r, $r, $size - 2 * $r, $size - 2 * $r)
        $brush.Dispose()
    } else {
        $g.Clear([System.Drawing.Color]::FromArgb(38, 38, 48))
    }
    $letters = ''
    foreach ($ch in $name.ToCharArray()) {
        if ($letters.Length -lt 2 -and [char]::IsLetterOrDigit($ch)) { $letters += $ch }
    }
    if ($letters -eq '') { $letters = 'M' }
    $letters = $letters.ToUpper()
    $font = New-ZzzFont ([float]($size * 0.32)) -Heavy
    $fg = if ($enabled) { [System.Drawing.Color]::White } else { [System.Drawing.Color]::FromArgb(150, 150, 160) }
    $brushFg = New-Object System.Drawing.SolidBrush($fg)
    $sf = New-Object System.Drawing.StringFormat
    $sf.Alignment = [System.Drawing.StringAlignment]::Center
    $sf.LineAlignment = [System.Drawing.StringAlignment]::Center
    $g.DrawString($letters, $font, $brushFg, (New-Object System.Drawing.RectangleF(0, [float]($size * 0.04), $size, $size)), $sf)
    $sf.Dispose(); $brushFg.Dispose(); $font.Dispose(); $g.Dispose()
    return $bmp
}

function Get-ModThumbnail($dirInfo, $meta, $on) {
    $swIco = [Diagnostics.Stopwatch]::StartNew()
    $p = Get-ModIconPath $meta $dirInfo.FullName
    $script:PerfIconMs = [int]$script:PerfIconMs + [int]$swIco.ElapsedMilliseconds
    if ($p) {
        $swDec = [Diagnostics.Stopwatch]::StartNew()
        $t = New-ThumbImage $p
        $script:PerfDecodeMs = [int]$script:PerfDecodeMs + [int]$swDec.ElapsedMilliseconds
        if ($t) { return $t }
    }
    return New-LetterIcon $dirInfo.Name $on
}

function New-AppIcon([int]$size = 32) {
    $bmp = New-Object System.Drawing.Bitmap($size, $size)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.Clear([System.Drawing.Color]::FromArgb(24, 24, 34))
    $brush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(230, 180, 30))
    $g.FillEllipse($brush, 1, 1, $size - 2, $size - 2)
    $brush.Dispose()
    $font = New-ZzzFont ([float]($size * 0.5)) -Heavy
    $wb = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(20, 20, 28))
    $sf = New-Object System.Drawing.StringFormat
    $sf.Alignment = [System.Drawing.StringAlignment]::Center
    $sf.LineAlignment = [System.Drawing.StringAlignment]::Center
    $g.DrawString('Z', $font, $wb, (New-Object System.Drawing.RectangleF(0, 0, $size, $size)), $sf)
    $sf.Dispose(); $wb.Dispose(); $font.Dispose(); $g.Dispose()
    $ico = [System.Drawing.Icon]::FromHandle($bmp.GetHicon())
    return $ico
}

# ----------------------------------------------------------------------------
# 消息框（SelfTest 模式下只打印）
# ----------------------------------------------------------------------------
function Show-InfoBox([string]$text, [string]$title = '提示', [string]$icon = 'Information') {
    if ($script:SelfTestMode) { Write-Output ('[MSG:{0}] {1} :: {2}' -f $icon, $title, $text); return }
    if ($script:SuppressDialogs) { Write-Log ('[MSG:{0}] {1} :: {2}' -f $icon, $title, $text); return }
    $ic = switch ($icon) {
        'Warning' { [System.Windows.Forms.MessageBoxIcon]::Warning }
        'Error'   { [System.Windows.Forms.MessageBoxIcon]::Error }
        'Question'{ [System.Windows.Forms.MessageBoxIcon]::Question }
        default   { [System.Windows.Forms.MessageBoxIcon]::Information }
    }
    [System.Windows.Forms.MessageBox]::Show($text, $title, [System.Windows.Forms.MessageBoxButtons]::OK, $ic) | Out-Null
}

function Confirm-Box([string]$text, [string]$title = '确认') {
    if ($script:SelfTestMode) { Write-Output ('[ASK] ' + $text + ' => auto:No'); return $false }
    if ($script:SuppressDialogs) { Write-Log ('[ASK] ' + $text + ' => auto:No'); return $false }
    $r = [System.Windows.Forms.MessageBox]::Show($text, $title, [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
    return ($r -eq [System.Windows.Forms.DialogResult]::Yes)
}

# ----------------------------------------------------------------------------
# 热键
# ----------------------------------------------------------------------------
$script:VkMap = @{}
for ($i = 1; $i -le 12; $i++) { $script:VkMap['F' + $i] = 0x6F + $i }
for ($i = 0; $i -le 9; $i++)  { $script:VkMap[('' + $i)] = 0x30 + $i }
for ($i = 65; $i -le 90; $i++) { $script:VkMap[([string][char]$i)] = $i }
$script:VkMap['SPACE'] = 0x20; $script:VkMap['TAB'] = 0x09
$script:VkMap['HOME'] = 0x24; $script:VkMap['END'] = 0x23
$script:VkMap['PGUP'] = 0x21; $script:VkMap['PGDN'] = 0x22
$script:VkMap['INSERT'] = 0x2D; $script:VkMap['DELETE'] = 0x2E

function Get-VkCode([string]$k) {
    $k = $k.ToUpper()
    if ($script:VkMap.ContainsKey($k)) { return $script:VkMap[$k] }
    return 0
}

function Get-HotkeyLabel {
    $hk = $script:Settings.hotkey
    $parts = @()
    if ($hk.ctrl)  { $parts += 'Ctrl' }
    if ($hk.alt)   { $parts += 'Alt' }
    if ($hk.shift) { $parts += 'Shift' }
    $parts += [string]$hk.key
    return ($parts -join '+')
}

function Register-Hotkey {
    if (-not $script:HelpersReady) {
        Write-Log '热键不可用（辅助类型未加载），请用托盘图标或重启快捷方式打开面板'
        return $false
    }
    if ($script:HotKeyRegistered -and $script:HotKeyWin) {
        try { [ZzzWin32]::UnregisterHotKey($script:HotKeyWin.Handle, 1) | Out-Null } catch {}
        $script:HotKeyRegistered = $false
    }
    if (-not $script:HotKeyWin) { $script:HotKeyWin = New-Object HotKeyWindow }
    $hk = $script:Settings.hotkey
    $mods = [uint32]0
    if ($hk.ctrl)  { $mods = $mods -bor 2 }
    if ($hk.alt)   { $mods = $mods -bor 1 }
    if ($hk.shift) { $mods = $mods -bor 4 }
    $mods = $mods -bor 0x4000   # MOD_NOREPEAT
    $vk = Get-VkCode ([string]$hk.key)
    if ($vk -eq 0) { $vk = 0x7B }
    $ok = [ZzzWin32]::RegisterHotKey($script:HotKeyWin.Handle, 1, [uint32]$mods, [uint32]$vk)
    $script:HotKeyRegistered = [bool]$ok
    return [bool]$ok
}

function Unregister-Hotkey {
    if ($script:HotKeyRegistered -and $script:HotKeyWin) {
        try { [ZzzWin32]::UnregisterHotKey($script:HotKeyWin.Handle, 1) | Out-Null } catch {}
        $script:HotKeyRegistered = $false
    }
}

# ----------------------------------------------------------------------------
# GameBanana
# ----------------------------------------------------------------------------
# 线路顺序：系统代理 -> 宽带直连 -> GameBanana 官方备用 API / 文件 CDN。
$script:ZzzSystemWebProxy = $null
try { $script:ZzzSystemWebProxy = [Net.WebRequest]::GetSystemWebProxy() } catch {}
function Test-ZzzSystemProxy([string]$Url = 'https://gamebanana.com/') {
    foreach ($k in @('HTTPS_PROXY','https_proxy','HTTP_PROXY','http_proxy','ALL_PROXY','all_proxy')) {
        if ([Environment]::GetEnvironmentVariable($k)) { return $true }
    }
    if (-not $script:ZzzSystemWebProxy) { return $false }
    try {
        $u = [uri]$Url
        $p = $script:ZzzSystemWebProxy.GetProxy($u)
        return ($p -and $p.AbsoluteUri.TrimEnd('/') -ne $u.AbsoluteUri.TrimEnd('/'))
    } catch { return $false }
}
function Set-ZzzDirectNetwork {
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]::Tls11 } catch {}
    try { [Net.WebRequest]::DefaultWebProxy = [Net.GlobalProxySelection]::GetEmptyWebProxy() } catch {}
}
function Set-ZzzPreferredNetwork {
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]::Tls11 } catch {}
    try { $script:ZzzSystemWebProxy = [Net.WebRequest]::GetSystemWebProxy() } catch {}
    if (Test-ZzzSystemProxy) { [Net.WebRequest]::DefaultWebProxy = $script:ZzzSystemWebProxy }
    else { Set-ZzzDirectNetwork }
}
Set-ZzzPreferredNetwork

function Save-GBFile([string]$url, [string]$outFile, [int]$timeoutSec = 15) {
    try {
        Invoke-WebRequest -Uri $url -OutFile $outFile -UserAgent $script:UA -UseBasicParsing -TimeoutSec $timeoutSec -ErrorAction Stop
        if ((Test-Path -LiteralPath $outFile) -and (Get-Item -LiteralPath $outFile).Length -gt 0) { return $true }
    } catch {}
    try {
        $wc = (New-Object System.Net.WebClient -Property @{ Proxy = [System.Net.WebRequest]::DefaultWebProxy })
        $wc.Headers.Add('User-Agent', $script:UA)
        $wc.DownloadFile($url, $outFile)
        if ((Test-Path -LiteralPath $outFile) -and (Get-Item -LiteralPath $outFile).Length -gt 0) { return $true }
    } catch {}
    try {
        $curl = Join-Path $env:SystemRoot 'System32\curl.exe'
        if (-not (Test-Path -LiteralPath $curl)) { $curl = 'curl.exe' }
        $null = Start-Process -FilePath $curl -ArgumentList '-s', '-L', '--noproxy', '*', '--max-time', ('' + $timeoutSec), '-A', $script:UA, '-o', ('"{0}"' -f $outFile), ('"{0}"' -f $url) -Wait -WindowStyle Hidden -ErrorAction Stop
        if ((Test-Path -LiteralPath $outFile) -and (Get-Item -LiteralPath $outFile).Length -gt 0) { return $true }
    } catch {}
    return $false
}

function Get-ZzzCacheDir {
    $dir = Join-Path $env:LOCALAPPDATA 'ZZZModManager\cache'
    try { if (-not (Test-Path -LiteralPath $dir)) { $null = New-Item -ItemType Directory -Path $dir -Force } } catch {}
    return $dir
}

function Get-ZzzUrlCacheName([string]$Url) {
    try {
        $md5 = [Security.Cryptography.MD5]::Create()
        $h = $md5.ComputeHash([Text.Encoding]::UTF8.GetBytes($Url))
        return ('url-' + ([BitConverter]::ToString($h) -replace '-', '').ToLower() + '.json')
    } catch { return '' }
}

function Save-ZzzUrlCache([string]$Url, [string]$Text) {
    try {
        $n = Get-ZzzUrlCacheName $Url
        if (-not $n) { return }
        $f = Join-Path (Get-ZzzCacheDir) $n
        $obj = [pscustomobject]@{ url = $Url; at = (Get-Date).ToString('s'); text = $Text }
        [IO.File]::WriteAllText($f, ($obj | ConvertTo-Json -Depth 3 -Compress), (New-Object System.Text.UTF8Encoding($false)))
    } catch {}
}

function Read-ZzzUrlCache([string]$Url, [int]$MaxAgeSec = 86400) {
    try {
        $n = Get-ZzzUrlCacheName $Url
        if (-not $n) { return $null }
        $f = Join-Path (Get-ZzzCacheDir) $n
        if (-not (Test-Path -LiteralPath $f)) { return $null }
        $o = Get-Content -LiteralPath $f -Raw -Encoding UTF8 | ConvertFrom-Json
        $at = [datetime]::Parse([string]$o.at)
        if (((Get-Date) - $at).TotalSeconds -gt $MaxAgeSec) { return $null }
        return [string]$o.text
    } catch { return $null }
}

function Get-GBProfilePrimary([int]$id) {
    $u = ('{0}/apiv11/Mod/{1}/ProfilePage' -f $script:GBBaseUrl, $id)
    # 1.4.0：单步最多 5 秒，三路合计有上限，详情页不会卡到前端超时。
    return Invoke-RestMethod -Uri $u -UserAgent $script:UA -TimeoutSec 5 -ErrorAction Stop
}

function Invoke-GBCoreData([string]$Url) {
    Set-ZzzPreferredNetwork
    try { return Invoke-RestMethod -Uri $Url -UserAgent $script:UA -TimeoutSec 5 -ErrorAction Stop } catch {}
    try {
        Set-ZzzDirectNetwork
        return Invoke-RestMethod -Uri $Url -UserAgent $script:UA -TimeoutSec 5 -ErrorAction Stop
    } finally { Set-ZzzPreferredNetwork }
}

# ---------------------------- 打开 GameBanana（随包 RGC 扩展） ----------------------------
function Normalize-GBUrl([string]$Url) {
    if (-not $Url) { return $Url }
    # 旧链接 /mods/games/19567 在 2026-12 后会被站点重定向或 404，统一成 /games/19567。
    return ($Url -replace '(?i)^https?://(www\.)?gamebanana\.com/mods/games/', 'https://gamebanana.com/games/')
}

# ----------------------------------------------------------------------------
# GameBanana 站点地址：默认自动追踪，允许用户手填；手填后不再自动切换
# ----------------------------------------------------------------------------
function Normalize-GbSiteUrl([string]$Url) {
    if ([string]::IsNullOrWhiteSpace($Url)) { return '' }
    $s = $Url.Trim()
    if ($s -notmatch '^[a-zA-Z][a-zA-Z0-9+.-]*://') { $s = 'https://' + $s }
    try { $u = [uri]$s } catch { return '' }
    $hostName = $u.Host.ToLowerInvariant()
    if ($hostName -ne 'gamebanana.com' -and $hostName -ne 'www.gamebanana.com') { return '' }
    $path = $u.AbsolutePath -replace '(?i)/mods/games/(\d+)', '/games/$1'
    $m = [regex]::Match($path, '^/games/(\d+)/?$')
    if (-not $m.Success) { return '' }
    $gid = 0
    if (-not [int]::TryParse($m.Groups[1].Value, [ref]$gid) -or $gid -le 0) { return '' }
    return ('https://gamebanana.com/games/' + $gid)
}

function Set-GbActiveSite([string]$Url) {
    $site = Normalize-GbSiteUrl $Url
    if (-not $site) { return $false }
    $m = [regex]::Match($site, '/games/(\d+)$')
    if (-not $m.Success) { return $false }
    $script:GBBaseUrl = 'https://gamebanana.com'
    $script:GBGameId = [int]$m.Groups[1].Value
    $script:LastGBRoute = ''
    return $true
}

function Clear-GbSiteCache {
    foreach ($rel in @('cache\gb-feed-cache.json', 'cache\gb-categories.json')) {
        try {
            $p = Join-Path $script:AppDir $rel
            if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue }
        } catch {}
    }
}

function Get-GbSiteTutorial {
    return '打开 https://gamebanana.com/ ，点进《绝区零》MOD 分区，复制浏览器地址栏里的网址（例如 https://gamebanana.com/games/19567 ），粘贴到上面的输入框，再点「检测并刷新」。'
}

function Test-GbSiteUrl([string]$Url) {
    $site = Normalize-GbSiteUrl $Url
    if (-not $site) {
        return [pscustomobject]@{ ok = $false; url = ''; gameId = 0; error = '链接格式不对，需要是 GameBanana 的绝区零 MOD 分区网址。'; tutorial = (Get-GbSiteTutorial) }
    }
    $m = [regex]::Match($site, '/games/(\d+)$')
    $gid = [int]$m.Groups[1].Value
    $apiUrl = ('https://gamebanana.com/apiv11/Game/{0}/ProfilePage' -f $gid)
    $t0 = Get-Date
    $r = $null
    $err = ''
    try {
        $r = Invoke-GBWithPump {
            param($pageUrl, $apiUrl, $ua)
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]::Tls11
            function Invoke-Fetch([string]$u, [bool]$useProxy) {
                $route = $(if ($useProxy) { 'proxy' } else { 'direct' })
                try {
                    $req = [Net.HttpWebRequest]::Create($u)
                    $req.UserAgent = $ua
                    $req.Timeout = 6000
                    $req.ReadWriteTimeout = 6000
                    $req.AllowAutoRedirect = $true
                    if ($useProxy) {
                        $px = [Net.WebRequest]::GetSystemWebProxy()
                        if (-not $px) { return [pscustomobject]@{ ok = $false; error = '没有系统代理'; route = $route; text = ''; final = '' } }
                        $req.Proxy = $px
                        $req.Credentials = [Net.CredentialCache]::DefaultCredentials
                    } else {
                        $req.Proxy = $null
                    }
                    $resp = $req.GetResponse()
                    try {
                        $final = $resp.ResponseUri.AbsoluteUri
                        $sr = New-Object IO.StreamReader($resp.GetResponseStream(), [Text.Encoding]::UTF8)
                        $txt = $sr.ReadToEnd()
                        $sr.Dispose()
                    } finally { $resp.Close() }
                    return [pscustomobject]@{ ok = $true; error = ''; route = $route; text = $txt; final = $final }
                } catch {
                    return [pscustomobject]@{ ok = $false; error = $_.Exception.Message; route = $route; text = ''; final = '' }
                }
            }
            $api = Invoke-Fetch $apiUrl $false
            $apiOk = $false
            if ($api.ok) {
                try { $j = $api.text | ConvertFrom-Json; if ($j -and [string]$j._sName) { $apiOk = $true } } catch {}
            }
            if (-not $apiOk) {
                $apiP = Invoke-Fetch $apiUrl $true
                if ($apiP.ok) {
                    try { $j = $apiP.text | ConvertFrom-Json; if ($j -and [string]$j._sName) { $apiOk = $true; $api = $apiP } } catch {}
                }
                if (-not $apiOk) { $api = $apiP }
            }
            $page = Invoke-Fetch $pageUrl $false
            $pageOk = $false
            if ($page.ok -and $page.text.Length -gt 2000 -and $page.text -match '(?i)zenless|绝区零') { $pageOk = $true }
            if (-not $pageOk -and -not $apiOk) {
                $pageP = Invoke-Fetch $pageUrl $true
                if ($pageP.ok -and $pageP.text.Length -gt 2000 -and $pageP.text -match '(?i)zenless|绝区零') { $page = $pageP; $pageOk = $true }
                elseif (-not $page.ok) { $page = $pageP }
            }
            return [pscustomobject]@{
                apiOk = $apiOk; pageOk = $pageOk
                route = $api.route
                finalUrl = $page.final
                apiError = $api.error; pageError = $page.error
            }
        } @{ pageUrl = $site; apiUrl = $apiUrl; ua = $script:UA } 32
    } catch { $err = $_.Exception.Message }
    $ms = [int](((Get-Date) - $t0).TotalMilliseconds)
    if (-not $r) {
        return [pscustomobject]@{ ok = $false; url = $site; gameId = $gid; ms = $ms; error = ('检测请求失败：' + $err); tutorial = (Get-GbSiteTutorial) }
    }
    $finalUrl = $site
    if ($r.finalUrl) {
        $n = Normalize-GbSiteUrl ([string]$r.finalUrl)
        if ($n) { $finalUrl = $n }
    }
    if ([bool]$r.apiOk) {
        return [pscustomobject]@{ ok = $true; url = $finalUrl; gameId = $gid; ms = $ms; route = [string]$r.route; pageOk = [bool]$r.pageOk; error = ''; tutorial = '' }
    }
    $detail = @()
    if ($r.apiError) { $detail += ('接口 ' + [string]$r.apiError) }
    if ($r.pageError) { $detail += ('页面 ' + [string]$r.pageError) }
    $msg = '这个地址现在打不开'
    if ($detail.Count -gt 0) { $msg += '（' + ($detail -join '；') + '）' }
    return [pscustomobject]@{ ok = $false; url = $site; gameId = $gid; ms = $ms; route = [string]$r.route; pageOk = [bool]$r.pageOk; error = $msg; tutorial = (Get-GbSiteTutorial) }
}

function Get-BundledRgcDir {
    $p = Join-Path $script:AppDir 'extensions\rgc'
    if (Test-Path -LiteralPath (Join-Path $p 'manifest.json')) { return $p }
    return ''
}

function Install-BundledRgc {
    $src = Get-BundledRgcDir
    if (-not $src) { return '' }
    $ver = '0.10.23'
    try { $ver = [string]((Get-Content -LiteralPath (Join-Path $src 'manifest.json') -Raw -Encoding UTF8 | ConvertFrom-Json).version) } catch {}
    if (-not $ver) { $ver = '0' }
    $root = Join-Path $env:LOCALAPPDATA 'ZZZModManager\extensions'
    $dst = Join-Path $root ('rgc-' + ($ver -replace '[^0-9A-Za-z\._-]', '_'))
    try {
        if (Test-Path -LiteralPath (Join-Path $dst 'manifest.json')) { return $dst }
        if (-not (Test-Path -LiteralPath $root)) { $null = New-Item -ItemType Directory -Path $root -Force }
        $tmp = $dst + '.tmp'
        if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
        Copy-Item -LiteralPath $src -Destination $tmp -Recurse -Force
        if (Test-Path -LiteralPath $dst) { Remove-Item -LiteralPath $dst -Recurse -Force -ErrorAction SilentlyContinue }
        Move-Item -LiteralPath $tmp -Destination $dst -Force
        return $dst
    } catch { return '' }
}

function Get-EdgeExe {
    $c = @(
        (Join-Path ${env:ProgramFiles(x86)} 'Microsoft\Edge\Application\msedge.exe'),
        (Join-Path $env:ProgramFiles 'Microsoft\Edge\Application\msedge.exe'),
        (Join-Path $env:LOCALAPPDATA 'Microsoft\Edge\Application\msedge.exe')
    )
    foreach ($p in $c) { if ($p -and (Test-Path -LiteralPath $p)) { return $p } }
    return ''
}

function Open-GBPage([string]$Url) {
    $u = Normalize-GBUrl $Url
    if (-not $u) { return }
    if ($u -match '(?i)^https?://(www\.)?gamebanana\.com/') {
        $edge = Get-EdgeExe
        $ext = Install-BundledRgc
        if ($edge -and $ext) {
            $profile = Join-Path $env:LOCALAPPDATA 'ZZZModManager\edge-profile'
            try { if (-not (Test-Path -LiteralPath $profile)) { $null = New-Item -ItemType Directory -Path $profile -Force } } catch {}
            $argList = @(
                ('--user-data-dir=' + $profile),
                ('--load-extension=' + $ext),
                '--no-first-run',
                '--no-default-browser-check',
                $u
            )
            try { Start-Process -FilePath $edge -ArgumentList $argList; return } catch {}
        }
    }
    Start-Process $u
}

$script:GBCoreFields = 'name,description,text,creator,Owner().name,Category().name,RootCategory().name,catid,Game().name,Files().aFiles(),Preview().sSubFeedImageUrl(),Preview().sStructuredDataFullsizeUrl(),Url().sProfileUrl(),Nsfw().bIsNsfw(),likes,downloads,date,mdate,udate,is_obsolete,RootCategory().id'
function Convert-GBCoreProfile([int]$Id, [object[]]$Record) {
    $r = @($Record)
    if ($r.Count -lt 20 -or -not [string]$r[0]) { throw ('官方备用 API 未返回 MOD #' + $Id) }
    $files = @()
    if ($r[9]) { $files = @($r[9].PSObject.Properties | ForEach-Object { $_.Value }) }
    $imgs = @()
    $img = [string]$r[10]
    if ($img) {
        $cut = $img.LastIndexOf('/')
        if ($cut -gt 8) {
            $imgs += [pscustomobject]@{
                _sBaseUrl = $img.Substring(0, $cut); _sFile220 = $img.Substring($cut + 1)
                _sFile530 = $img.Substring($cut + 1); _sFile = $img.Substring($cut + 1)
            }
        }
    }
    $isZzz = ([string]$r[8] -eq 'Zenless Zone Zero')
    return [pscustomobject]@{
        _idRow = $Id; _sName = [string]$r[0]; _sDescription = [string]$r[1]; _sText = [string]$r[2]
        _aSubmitter = [pscustomobject]@{ _sName = [string]$r[4] }
        _aCategory = [pscustomobject]@{ _sName = [string]$r[5]; _idRow = $(if ($r.Count -gt 7 -and $r[7]) { [int]$r[7] } else { 0 }) }
        _aRootCategory = [pscustomobject]@{ _sName = [string]$r[6]; _idRow = $(if ($r.Count -gt 20 -and $r[20]) { [int]$r[20] } else { [int]$r[7] }) }
        _aGame = [pscustomobject]@{ _sName = [string]$r[8]; _idRow = $(if ($isZzz) { 19567 } else { 0 }) }
        _aFiles = $files; _aPreviewMedia = [pscustomobject]@{ _aImages = $imgs }; _sImageUrl = $img
        _sProfileUrl = [string]$r[12]; _bIsNsfw = [bool]$r[13]
        _nLikeCount = [int]$r[14]; _nDownloadCount = [int]$r[15]
        _tsDateAdded = [long]$r[16]; _sDateAdded = (Format-UnixDate $r[16])
        _bIsObsolete = ([string]$r[19] -eq 'true')
    }
}

function Get-GBCoreProfile([int]$Id) {
    $u = 'https://api.gamebanana.com/Core/Item/Data?itemtype=Mod&itemid=' + $Id + '&fields=' + $script:GBCoreFields
    $raw = @(Invoke-GBCoreData $u)
    $r = $(if ($raw.Count -eq 1 -and $raw[0] -is [Array]) { @($raw[0]) } else { $raw })
    return Convert-GBCoreProfile $Id $r
}

function Get-GBProfile([int]$id) {
    Set-ZzzPreferredNetwork
    try {
        $p = Get-GBProfilePrimary $id
        if ($p -and $p._sName) { $script:LastGBRoute = $(if (Test-ZzzSystemProxy) { 'proxy' } else { 'direct' }); return $p }
    } catch {}
    try {
        Set-ZzzDirectNetwork
        $p = Get-GBProfilePrimary $id
        if ($p -and $p._sName) { $script:LastGBRoute = 'direct'; return $p }
    } catch {} finally { Set-ZzzPreferredNetwork }
    $p = Get-GBCoreProfile $id
    if ($p -and $p._sName) { $script:LastGBRoute = 'official-api'; return $p }
    throw ('没读到 MOD 信息（#' + $id + '）')
}

function Get-GBProfileFast([int]$id) {
    return Get-GBProfile $id
}

function Invoke-GBWithPump([scriptblock]$script, [hashtable]$params, [int]$maxSeconds) {
    $ps = [powershell]::Create()
    $null = $ps.AddScript($script)
    if ($params) { $null = $ps.AddParameters($params) }
    $h = $ps.BeginInvoke()
    $t0 = Get-Date
    while (-not $h.IsCompleted) {
        [System.Windows.Forms.Application]::DoEvents()
        Start-Sleep -Milliseconds 100
        if (((Get-Date) - $t0).TotalSeconds -gt $maxSeconds) {
            try { $ps.Stop() } catch {}
            $ps.Dispose()
            throw ('请求超时（{0} 秒）' -f $maxSeconds)
        }
    }
    try { $out = $ps.EndInvoke($h) } catch { $ps.Dispose(); throw }
    $ps.Dispose()
    # EndInvoke 返回集合，取第一个元素（真正的返回对象）
    $out = @($out) | Select-Object -First 1
    return $out
}

function ConvertFrom-Html([string]$s) {
    if (-not $s) { return '' }
    $s = $s -replace '<br\s*/?>', "
" -replace '</p>', "
" -replace '</h1>', "
" -replace '<[^>]+>', ''
    $s = $s -replace '&amp;', '&' -replace '&lt;', '<' -replace '&gt;', '>' -replace '&quot;', '"' -replace '&#39;', "'" -replace '&nbsp;', ' '
    return $s.Trim()
}

function Truncate-Text([string]$s, [int]$max) {
    if (-not $s) { return '' }
    if ($s.Length -le $max) { return $s }
    return $s.Substring(0, $max) + '…'
}

function Sanitize-Name([string]$s) {
    $bad = [IO.Path]::GetInvalidFileNameChars() -join ''
    $r = ($s -replace ("[{0}]" -f [regex]::Escape($bad)), '').Trim()
    $r = $r.TrimEnd('.')
    if ([string]::IsNullOrWhiteSpace($r)) { $r = 'Mod' }
    return $r
}

function Test-IsHtmlFile([string]$path) {
    try {
        $fs = [IO.File]::OpenRead($path)
        $buf = New-Object byte[] 256
        $n = $fs.Read($buf, 0, 256)
        $fs.Close()
        $s = [Text.Encoding]::ASCII.GetString($buf, 0, $n)
        return ($s -match '^\s*<!DOCTYPE|^\s*<html|^\s*<head|^\s*<body')
    } catch { return $false }
}

function Save-GBIcon($profile, [int]$id) {
    try {
        $imgs = @($profile._aPreviewMedia._aImages)
        if ($imgs.Count -eq 0) { return $null }
        $url = [string]$imgs[0]._sBaseUrl + '/' + [string]$imgs[0]._sFile
        $iconsDir = Join-Path $script:AppDir 'icons'
        if (-not (Test-Path -LiteralPath $iconsDir)) { New-Item -ItemType Directory -Path $iconsDir -Force | Out-Null }
        $ext = [IO.Path]::GetExtension($url)
        if (-not $ext -or $ext.Length -gt 5) { $ext = '.jpg' }
        $rel = ('icons/gb-' + $id + $ext)
        if (Save-GBFile $url (Join-Path $script:AppDir $rel) 20) { return $rel }
        return $null
    } catch { Write-Log ('图标下载失败: ' + $_.Exception.Message); return $null }
}

# ----------------------------------------------------------------------------
# GameBanana 浏览（列表 / 搜索 / 分类 / 卡片）
# ----------------------------------------------------------------------------
function Get-GBFeed([int]$page, [string]$sort, [string]$search) {
    $qs = '_nPage={0}&_sSort={1}' -f $page, $sort
    if ($search) { $qs += '&_sName=' + [uri]::EscapeDataString($search) }
    return Invoke-RestMethod -Uri ('{0}/apiv11/Game/{1}/Subfeed?{2}' -f $script:GBBaseUrl, $script:GBGameId, $qs) -UserAgent $script:UA -TimeoutSec 40 -ErrorAction Stop
}

function Join-GBImageUrl([string]$base, [string]$file) {
    if (-not $file) { return '' }
    if ($file -match '^https?://') { return $file }
    if (-not $base) { return '' }
    return ($base.TrimEnd('/') + '/' + $file.TrimStart('/'))
}

function Get-GBImageUrl($record) {
    # 列表卡片只需要小图：优先 220，降低首屏和翻页时的图片下载量；详情页仍用 530。
    foreach ($i in @($record._aPreviewMedia._aImages)) {
        if (-not $i) { continue }
        foreach ($key in @('_sFile220', '_sFile530', '_sFile', '_sFile100')) {
            $file = [string]$i.$key
            if ($file) {
                $u = Join-GBImageUrl ([string]$i._sBaseUrl) $file
                if ($u) { return $u }
            }
        }
    }
    # 没有预览图的 MOD 用分区/游戏图标兜底，避免卡片整块空白。
    foreach ($obj in @($record._aRootCategory, $record._aCategory, $record._aGame)) {
        if ($obj -and $obj._sIconUrl) { return [string]$obj._sIconUrl }
    }
    foreach ($key in @('_sImageUrl', '_sThumbUrl', '_sIconUrl')) {
        $u = [string]$record.$key
        if ($u) { return $u }
    }
    return ''
}

function Get-GBImageList($record, [int]$max = 6) {
    $list = New-Object System.Collections.ArrayList
    foreach ($i in @($record._aPreviewMedia._aImages)) {
        if (-not $i) { continue }
        $u = ''
        foreach ($key in @('_sFile530', '_sFile220', '_sFile', '_sFile100')) {
            $file = [string]$i.$key
            if ($file) { $u = Join-GBImageUrl ([string]$i._sBaseUrl) $file; if ($u) { break } }
        }
        if ($u -and -not $list.Contains($u)) { $null = $list.Add($u) }
        if ($list.Count -ge $max) { break }
    }
    if ($list.Count -eq 0) {
        foreach ($obj in @($record._aRootCategory, $record._aCategory, $record._aGame)) {
            if ($obj -and $obj._sIconUrl) { $null = $list.Add([string]$obj._sIconUrl); break }
        }
    }
    return @($list)
}


function Format-UnixDate($ts) {
    try { return [DateTimeOffset]::FromUnixTimeSeconds([double]$ts).LocalDateTime.ToString('yyyy-MM-dd') } catch { return '' }
}

function Test-ModFolderInstalled([int]$modId) {
    foreach ($c in $script:Catalog) {
        if ([string]$c.modId -eq [string]$modId -and $c.folder) {
            $p = Join-Path $script:Settings.modsPath ([string]$c.folder)
            if (Test-Path -LiteralPath $p) { return $true }
        }
    }
    return $false
}

function Get-ComboValue($box, $values) {
    if ($box -and $box.SelectedIndex -ge 0 -and $box.SelectedIndex -lt $values.Count) {
        return [string]$values[$box.SelectedIndex]
    }
    return ''
}

function Get-R18FilterValue {
    if ($script:RbR18 -and $script:RbR18.Checked) { return 'r18' }
    if ($script:RbSfw -and $script:RbSfw.Checked) { return 'sfw' }
    return 'all'
}

function Set-R18Filter([string]$v) {
    $script:Settings.contentFilter = $v
    Save-Settings
    Load-BrowsePage $true
}

function Get-RootCatLabel([string]$en) {
    switch ($en) {
        'Character Skins' { return '角色皮肤' }
        'UI'              { return '用户界面' }
        'Other/Misc'      { return '其他杂项' }
        'Bangboo Skins'   { return '邦布皮肤' }
        default           { return $en }
    }
}

function Get-CharCn([string]$en) {
    # 角色英文名 -> 中文，取自顶部「角色」下拉里那张中英对照表（CatDefs）
    if (-not $en) { return '' }
    $k = $en.Trim()
    if (-not $k) { return '' }
    try { if ($script:CharNameCn -and $script:CharNameCn.ContainsKey($k.ToLowerInvariant())) { return [string]$script:CharNameCn[$k.ToLowerInvariant()] } } catch {}
    if (-not $script:CharCnMap) {
        $m = @{}
        try {
            foreach ($d in $script:CatDefs) {
                $lab = [string]$d[0]
                $key = [string]$d[1]
                if ($lab -match '^(.+?)\s+[A-Za-z]') { $m[$key] = ([string]$Matches[1]).Trim() }
            }
        } catch {}
        $script:CharCnMap = $m
    }
    if ($script:CharCnMap.Count -eq 0) { return '' }
    if ($script:CharCnMap.ContainsKey($k)) { return [string]$script:CharCnMap[$k] }
    foreach ($kk in $script:CharCnMap.Keys) {
        if ($k -like ('*' + $kk + '*')) { return [string]$script:CharCnMap[$kk] }
    }
    return ''
}

# ----------------------------------------------------------------------------
# 已安装 MOD 分组：GameBanana 根分类（角色皮肤 / 邦布皮肤 / 用户界面 / 其他杂项）
# ----------------------------------------------------------------------------
$script:KnownGbClassById = @{
    '619073' = @{ root = 'Character Skins'; cat = 'Belle' }
    '752531' = @{ root = 'Bangboo Skins'; cat = 'Eous' }
    '755582' = @{ root = 'Character Skins'; cat = 'Nekomiya Mana' }
    '564149' = @{ root = 'Character Skins'; cat = 'Nicole Demara' }
    '586745' = @{ root = 'Character Skins'; cat = 'Qingyi' }
    '531649' = @{ root = 'Other/Misc'; cat = 'Other/Misc' }
    '751901' = @{ root = 'Character Skins'; cat = 'Dracaene Sunbringer' }
    '561629' = @{ root = 'Character Skins'; cat = 'Jane Doe' }
    '710452' = @{ root = 'UI'; cat = 'UI' }
    '742422' = @{ root = 'Character Skins'; cat = 'Zhu Yuan' }
    '703295' = @{ root = 'UI'; cat = 'UI' }
    '735935' = @{ root = 'UI'; cat = 'UI' }
    '658778' = @{ root = 'UI'; cat = 'UI' }
}
# 角色英文名（GameBanana 分类名）→ 中文。只用于显示；找不到就回退英文，不猜。
$script:CharNameCn = @{
    'anby' = '安比'; 'anby demara' = '安比'
    'nicole' = '妮可'; 'nicole demara' = '妮可'
    'nekomata' = '猫又'; 'nekomiya mana' = '猫又'
    'koleda' = '珂蕾妲'; 'koleda belobog' = '珂蕾妲'
    'corin' = '可琳'; 'corin wickes' = '可琳'
    'rina' = '丽娜'; 'alexandrina sebastiane' = '丽娜'
    'ellen' = '艾莲'; 'ellen joe' = '艾莲'
    'lycaon' = '莱卡恩'; 'von lycaon' = '莱卡恩'
    'lucy' = '露西'; 'luciana de montefio' = '露西'
    'piper' = '派派'; 'piper wheel' = '派派'
    'grace' = '格莉丝'; 'grace howard' = '格莉丝'
    'jane' = '简·杜'; 'jane doe' = '简·杜'
    'qingyi' = '青衣'
    'zhu yuan' = '朱鸢'
    'caesar' = '凯撒'; 'caesar king' = '凯撒'
    'burnice' = '柏妮思'; 'burnice white' = '柏妮思'
    'yanagi' = '月城柳'; 'yanagi tsukishiro' = '月城柳'
    'harumasa' = '悠真'; 'asaba harumasa' = '悠真'
    'miyabi' = '星见雅'; 'hoshimi miyabi' = '星见雅'
    'astra' = '耀嘉音'; 'astra yao' = '耀嘉音'
    'evelyn' = '伊芙琳'; 'evelyn chevalier' = '伊芙琳'
    'trigger' = '扳机'
    'pulchra' = '波可娜'; 'pulchra fellini' = '波可娜'
    'vivian' = '薇薇安'; 'vivian banshee' = '薇薇安'
    'yixuan' = '仪玄'
    'ju fufu' = '橘福福'
    'lucia' = '卢西娅'; 'lucia elowen' = '卢西娅'
    'alice' = '爱丽丝·泰姆菲尔德'; 'alice thymefield' = '爱丽丝·泰姆菲尔德'
    'yuzuha' = '浮波柚叶'; 'yuzuha ukinami' = '浮波柚叶'
    'sunbringer' = '太阳使者'
    'dracaene' = '德拉塞恩'; 'dracaene sunbringer' = '德拉塞恩'
    'eldreda' = '艾尔黛拉'; 'eldreda sunbringer' = '艾尔黛拉'
    'lindverne' = '林德芙'; 'lindverne sunbringer' = '林德芙'
    'robin' = '罗宾'
    'kafka' = '卡芙卡'
    'sigrid' = '希格莉德'; "sigrid de l'azur" = '希格莉德'
    'dialyn' = '黛琳'
    'yidhari' = '伊德海莉'; 'yidhari murphy' = '伊德海莉'
    'belle' = '铃'
    'wise' = '哲'
    'billy' = '比利'; 'billy kid' = '比利'
    'anton' = '安东'; 'anton ivanov' = '安东'
    'ben' = '本'; 'ben bigger' = '本'
    'soukaku' = '苍角'
    'eous' = '伊埃斯'
    'zhao' = '照'
}
$script:ModClassMapsReady = $false
$script:CharAliasToLeaf = @{}
$script:CharAliasKeys = @()
$script:BangbooAliasToLeaf = @{}
$script:BangbooAliasKeys = @()

function Get-ModGroupKey([string]$Root) {
    $r = ([string]$Root).Trim()
    if (-not $r) { return '' }
    if ($r -match '(?i)^character') { return 'character' }
    if ($r -match '(?i)^bangboo') { return 'bangboo' }
    if ($r -match '(?i)^ui$') { return 'ui' }
    if ($r -match '(?i)^other') { return 'other' }
    return ''
}

function Get-ModGroupLabel([string]$Key) {
    switch ([string]$Key) {
        'character' { return '角色皮肤' }
        'bangboo'   { return '邦布皮肤' }
        'ui'        { return '用户界面' }
        'other'     { return '其他杂项' }
        default     { return '未分类' }
    }
}

function Get-CharDisplayName([string]$Leaf) {
    $s = ([string]$Leaf).Trim()
    if (-not $s) { return '' }
    $k = $s.ToLowerInvariant()
    if ($script:CharNameCn.ContainsKey($k)) { return [string]$script:CharNameCn[$k] }
    return $s
}

function Initialize-ModClassMaps {
    if ($script:ModClassMapsReady) { return }
    $script:ModClassMapsReady = $true
    try {
        foreach ($k in $script:CatSubNames.Keys) {
            $full = [string]$script:CatSubNames[$k]
            if (-not $full) { continue }
            $script:CharAliasToLeaf[([string]$k).ToLowerInvariant()] = $full
            $script:CharAliasToLeaf[$full.ToLowerInvariant()] = $full
            $cn = Get-CharDisplayName $full
            if ($cn -and $cn -ne $full -and $cn.Length -ge 2) { $script:CharAliasToLeaf[$cn.ToLowerInvariant()] = $full }
        }
        $extra = @(
            @('Belle', @('belle', '铃')), @('Wise', @('wise', '哲')),
            @('Billy', @('billy', 'billy kid', '比利')), @('Anton', @('anton', 'anton ivanov', '安东')),
            @('Ben', @('ben', 'ben bigger', '本')), @('Soukaku', @('soukaku', '苍角'))
        )
        foreach ($e in $extra) {
            $leaf = [string]$e[0]
            foreach ($a in @($e[1])) {
                $lk = ([string]$a).ToLowerInvariant()
                if (-not $script:CharAliasToLeaf.ContainsKey($lk)) { $script:CharAliasToLeaf[$lk] = $leaf }
            }
        }
        $script:CharAliasKeys = @($script:CharAliasToLeaf.Keys | Sort-Object Length -Descending)
        foreach ($pair in @(@('eous', 'Eous'), @('伊埃斯', 'Eous'))) {
            $script:BangbooAliasToLeaf[[string]$pair[0]] = [string]$pair[1]
        }
        $script:BangbooAliasKeys = @($script:BangbooAliasToLeaf.Keys | Sort-Object Length -Descending)
    } catch { Write-Log ('初始化 MOD 分类映射失败: ' + $_.Exception.Message) }
}

function Find-ModTextAlias([string]$Hay, $AliasTable, $AliasKeys) {
    if (-not $Hay) { return '' }
    foreach ($a in @($AliasKeys)) {
        $key = [string]$a
        if (-not $key) { continue }
        # 中文别名只认 2 个字以上，避免单字（如「铃」）在普通标题里误命中。
        if ($key -match '[^\x00-\x7F]') {
            if ($key.Length -lt 2) { continue }
            if ($Hay.IndexOf($key, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) { return [string]$AliasTable[$key] }
        } else {
            $pat = '(?i)(^|[^a-z0-9])' + [regex]::Escape($key) + '([^a-z0-9]|$)'
            if ([regex]::IsMatch($Hay, $pat)) { return [string]$AliasTable[$key] }
        }
    }
    return ''
}

function Get-ModClassInfo($meta, [string]$FolderName) {
    Initialize-ModClassMaps
    $root = ''; $leaf = ''; $classified = $false
    if ($meta) {
        if ($meta.gbRoot) { $root = [string]$meta.gbRoot }
        if ($meta.gbCategory) { $leaf = [string]$meta.gbCategory }
    }
    $mid = 0
    try { if ($meta -and [int]::TryParse([string]$meta.modId, [ref]$mid) -and $mid -gt 0) { } } catch { $mid = 0 }
    if ($mid -gt 0 -and $script:KnownGbClassById.ContainsKey([string]$mid)) {
        $kc = $script:KnownGbClassById[[string]$mid]
        if (-not $root) { $root = [string]$kc.root }
        if (-not $leaf) { $leaf = [string]$kc.cat }
    }
    $legacy = ''
    if ($meta -and $meta.category) { $legacy = ([string]$meta.category).Trim() }
    if (-not $root -and $legacy) {
        switch -Regex ($legacy) {
            '(?i)^(character\s*skins|角色.*皮肤)$' { $root = 'Character Skins' }
            '(?i)^(bangboo\s*skins|邦布.*皮肤)$' { $root = 'Bangboo Skins' }
            '(?i)^(ui|user\s*interface|用户界面|界面)$' { $root = 'UI' }
            '(?i)^(other|other/misc|misc|其他.*|杂项|特效|前置插件|着色器修复)$' { $root = 'Other/Misc' }
        }
    }
    $group = Get-ModGroupKey $root
    # 没有分类记录时，用名称和文件夹名做一次保守的本地兜底（只认完整角色名/别名）。
    $hay = ''
    if ($meta) { $hay = ([string]$meta.name + ' ' + [string]$FolderName).Trim() } else { $hay = [string]$FolderName }
    if ($group -eq 'bangboo' -and -not $leaf) {
        $leaf = Find-ModTextAlias $hay $script:BangbooAliasToLeaf $script:BangbooAliasKeys
    } elseif (-not $group -and $mid -eq 0) {
        $bb = Find-ModTextAlias $hay $script:BangbooAliasToLeaf $script:BangbooAliasKeys
        if ($bb) { $root = 'Bangboo Skins'; $leaf = $bb; $group = 'bangboo' }
    }
    if (-not $group -and $mid -eq 0 -and $legacy -eq '') {
        $ch = Find-ModTextAlias $hay $script:CharAliasToLeaf $script:CharAliasKeys
        if ($ch) { $root = 'Character Skins'; $leaf = $ch; $group = 'character' }
    } elseif ($group -eq 'character' -and -not $leaf) {
        $leaf = Find-ModTextAlias $hay $script:CharAliasToLeaf $script:CharAliasKeys
    }
    if (-not $group) { $group = 'unclassified' }
    $charKey = ''; $charName = ''
    if ($group -eq 'character' -or $group -eq 'bangboo') {
        $charKey = $leaf
        $charName = Get-CharDisplayName $leaf
    }
    if ($group -ne 'unclassified') { $classified = $true }
    return @{
        group = $group; groupLabel = (Get-ModGroupLabel $group)
        categoryRoot = $root; categoryLeaf = $leaf
        characterKey = $charKey; character = $charName; classified = $classified
        category = $legacy
    }
}

function Set-ModClassFields($entry, [string]$Root, [string]$Cat) {
    if (-not $entry) { return }
    $stamp = (Get-Date).ToString('s')
    try { $entry | Add-Member -NotePropertyName gbRoot -NotePropertyValue ([string]$Root) -Force } catch {}
    try { $entry | Add-Member -NotePropertyName gbCategory -NotePropertyValue ([string]$Cat) -Force } catch {}
    try { $entry | Add-Member -NotePropertyName classifiedAt -NotePropertyValue $stamp -Force } catch {}
    try { if ($entry -is [System.Collections.IDictionary]) { $entry['gbRoot'] = [string]$Root; $entry['gbCategory'] = [string]$Cat; $entry['classifiedAt'] = $stamp } } catch {}
}

function Get-GbModCategories([int[]]$Ids) {
    $out = @{}
    $ids = @($Ids | Where-Object { $_ -gt 0 } | Sort-Object -Unique)
    if ($ids.Count -eq 0) { return $out }
    try {
        Add-Type -AssemblyName System.Net.Http -ErrorAction SilentlyContinue
        $pool = [runspacefactory]::CreateRunspacePool(1, [Math]::Min(8, $ids.Count))
        $pool.Open()
        $jobs = @()
        foreach ($modId in $ids) {
            $ps = [powershell]::Create(); $ps.RunspacePool = $pool
            $null = $ps.AddScript({
                param($id, $ua)
                try {
                    Add-Type -AssemblyName System.Net.Http
                    $h = New-Object System.Net.Http.HttpClientHandler
                    $h.Proxy = $null; $h.UseProxy = $false
                    $c = New-Object System.Net.Http.HttpClient($h)
                    $c.Timeout = [TimeSpan]::FromSeconds(9)
                    $null = $c.DefaultRequestHeaders.TryAddWithoutValidation('User-Agent', $ua)
                    $u = 'https://api.gamebanana.com/Core/Item/Data?itemtype=Mod&itemid=' + $id + '&fields=RootCategory().name,Category().name'
                    $body = $c.GetStringAsync($u).GetAwaiter().GetResult()
                    $c.Dispose(); $h.Dispose()
                    return [pscustomobject]@{ id = $id; json = $body }
                } catch { return $null }
            }).AddParameters(@{ id = $modId; ua = $script:UA })
            $jobs += @{ ps = $ps; h = $ps.BeginInvoke() }
        }
        foreach ($j in $jobs) {
            try {
                $res = $j.ps.EndInvoke($j.h)
                foreach ($x in @($res)) {
                    if (-not $x -or -not $x.json) { continue }
                    $raw = @($x.json | ConvertFrom-Json)
                    if ($raw.Count -eq 1 -and $raw[0] -is [Array]) { $raw = @($raw[0]) }
                    if ($raw.Count -ge 2 -and $raw[0] -and $raw[1]) {
                        $out[[int]$x.id] = @{ root = [string]$raw[0]; cat = [string]$raw[1] }
                    }
                }
            } catch {} finally { try { $j.ps.Dispose() } catch {} }
        }
        $pool.Close(); $pool.Dispose()
    } catch { Write-Log ('GameBanana 分类读取失败: ' + $_.Exception.Message) }
    return $out
}

function Get-RootCatIconPath([string]$name, [string]$url) {
    if (-not $url) { return '' }
    $dir = Join-Path $PSScriptRoot 'icons'
    if (-not (Test-Path -LiteralPath $dir)) { try { New-Item -ItemType Directory -Path $dir -Force | Out-Null } catch { return '' } }
    $safe = ($name -replace '[^A-Za-z0-9]+', '_').Trim('_')
    if (-not $safe) { $safe = 'cat' }
    $ext = '.png'
    try {
        $u = [Uri]$url
        $e = [IO.Path]::GetExtension($u.AbsolutePath)
        if ($e -and $e.Length -le 5) { $ext = $e.ToLower() }
    } catch {}
    $p = Join-Path $dir ('cat-' + $safe + $ext)
    if ((Test-Path -LiteralPath $p) -and (Get-Item -LiteralPath $p).Length -gt 0) { return $p }
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]::Tls11
        $wc = (New-Object System.Net.WebClient -Property @{ Proxy = [System.Net.WebRequest]::DefaultWebProxy })
        $wc.Headers.Add('User-Agent', $script:UA)
        $bytes = $wc.DownloadData($url)
        if ($bytes -and $bytes.Length -gt 0) {
            [IO.File]::WriteAllBytes($p, $bytes)
            Write-Log ('分区图标: ' + $name + ' -> ' + (Split-Path -Leaf $p))
            return $p
        }
    } catch {
        Write-Log ('分区图标下载失败 ' + $name + ': ' + $_.Exception.Message)
    }
    return ''
}

# ----------------------------------------------------------------------------
# 角色头像：GameBanana 角色分类图标（_sIconUrl），缓存到 icons\char-*.png
# ----------------------------------------------------------------------------
$script:CharIconUrls = @{
    'Anby'       = 'https://images.gamebanana.com/img/ico/ModCategory/68801f9677d60.png'
    'Nicole'     = 'https://images.gamebanana.com/img/ico/ModCategory/688021b432ccd.png'
    'Nekomata'   = 'https://images.gamebanana.com/img/ico/ModCategory/688021a8820be.png'
    'Koleda'     = 'https://images.gamebanana.com/img/ico/ModCategory/6880218e23b76.png'
    'Corin'      = 'https://images.gamebanana.com/img/ico/ModCategory/68802042411e5.png'
    'Rina'       = 'https://images.gamebanana.com/img/ico/ModCategory/68801f7c58e90.png'
    'Ellen'      = 'https://images.gamebanana.com/img/ico/ModCategory/68802045acf1f.png'
    'Lycaon'     = 'https://images.gamebanana.com/img/ico/ModCategory/68802109702bf.png'
    'Lucy'       = 'https://images.gamebanana.com/img/ico/ModCategory/6880219faadde.png'
    'Piper'      = 'https://images.gamebanana.com/img/ico/ModCategory/68802260a03a1.png'
    'Grace'      = 'https://images.gamebanana.com/img/ico/ModCategory/6880204e4ab41.png'
    'Jane'       = 'https://images.gamebanana.com/img/ico/ModCategory/6880216d8ef4e.png'
    'Qingyi'     = 'https://images.gamebanana.com/img/ico/ModCategory/688022732c334.png'
    'Zhu Yuan'   = 'https://images.gamebanana.com/img/ico/ModCategory/6880215c7dd3d.png'
    'Caesar'     = 'https://images.gamebanana.com/img/ico/ModCategory/6880203cc8387.png'
    'Burnice'    = 'https://images.gamebanana.com/img/ico/ModCategory/6880203460d5d.png'
    'Yanagi'     = 'https://images.gamebanana.com/img/ico/ModCategory/688021362ae6a.png'
    'Harumasa'   = 'https://images.gamebanana.com/img/ico/ModCategory/68801f84a739f.png'
    'Miyabi'     = 'https://images.gamebanana.com/img/ico/ModCategory/688020525e72e.png'
    'Astra'      = 'https://images.gamebanana.com/img/ico/ModCategory/6880201ac98e0.png'
    'Evelyn'     = 'https://images.gamebanana.com/img/ico/ModCategory/68802049b9df6.png'
    'Trigger'    = 'https://images.gamebanana.com/img/ico/ModCategory/688020e4257b1.png'
    'Pulchra'    = 'https://images.gamebanana.com/img/ico/ModCategory/68802267199f2.png'
    'Vivian'     = 'https://images.gamebanana.com/img/ico/ModCategory/688020fed3d80.png'
    'Yixuan'     = 'https://images.gamebanana.com/img/ico/ModCategory/6880212c0ae1e.png'
    'Ju Fufu'    = 'https://images.gamebanana.com/img/ico/ModCategory/6880218846023.png'
    'Lucia'      = 'https://images.gamebanana.com/img/ico/ModCategory/68efc6a1177c8.png'
    'Alice'      = 'https://images.gamebanana.com/img/ico/ModCategory/68801f9b72225.png'
    'Yuzuha'     = 'https://images.gamebanana.com/img/ico/ModCategory/688020f7c4ca0.png'
    'Sunbringer' = 'https://images.gamebanana.com/img/ico/ModCategory/6b0c83ece1a4c.png'
    'Dracaene'   = 'https://images.gamebanana.com/img/ico/ModCategory/6b0c84f1becf8.png'
    'Eldreda'    = 'https://images.gamebanana.com/img/ico/ModCategory/6b0c8458e5825.png'
    'Lindverne'  = 'https://images.gamebanana.com/img/ico/ModCategory/6b0c84bad5bc5.png'
    'Robin'      = 'https://images.gamebanana.com/img/ico/ModCategory/6b0c85837acce.png'
    'Kafka'      = 'https://images.gamebanana.com/img/ico/ModCategory/6b0c85e7061e2.png'
    'Sigrid'     = 'https://images.gamebanana.com/img/ico/ModCategory/6a68e57e738cd.png'
    'Dialyn'     = 'https://images.gamebanana.com/img/ico/ModCategory/6927284c29db9.png'
    'Yidhari'    = 'https://images.gamebanana.com/img/ico/ModCategory/690b8e4d43c77.png'
}

# 前 5 项（全部 / 角色皮肤 / 界面 / 邦布 / 其他）沿用左侧分区图标
$script:CatLocalIcons = @{
    'Character Skins' = 'cat-Character_Skins.gif'
    'UI'              = 'cat-UI.png'
    'Bangboo'         = 'cat-Bangboo_Skins.png'
    'Other'           = 'cat-Other_Misc.png'
}

# 角色小类 → GameBanana 子分类名（用于精确匹配，避免 Sunbringer 把 Dracaene/Eldreda/Lindverne 也算进来）
$script:CatSubNames = @{
    'Anby'       = 'Anby Demara'
    'Nicole'     = 'Nicole Demara'
    'Nekomata'   = 'Nekomiya Mana'
    'Koleda'     = 'Koleda Belobog'
    'Corin'      = 'Corin Wickes'
    'Rina'       = 'Alexandrina Sebastiane'
    'Ellen'      = 'Ellen Joe'
    'Lycaon'     = 'Von Lycaon'
    'Lucy'       = 'Luciana de Montefio'
    'Piper'      = 'Piper Wheel'
    'Grace'      = 'Grace Howard'
    'Jane'       = 'Jane Doe'
    'Qingyi'     = 'Qingyi'
    'Zhu Yuan'   = 'Zhu Yuan'
    'Caesar'     = 'Caesar King'
    'Burnice'    = 'Burnice White'
    'Yanagi'     = 'Yanagi Tsukishiro'
    'Harumasa'   = 'Asaba Harumasa'
    'Miyabi'     = 'Hoshimi Miyabi'
    'Astra'      = 'Astra Yao'
    'Evelyn'     = 'Evelyn Chevalier'
    'Trigger'    = 'Trigger'
    'Pulchra'    = 'Pulchra Fellini'
    'Vivian'     = 'Vivian Banshee'
    'Yixuan'     = 'Yixuan'
    'Ju Fufu'    = 'Ju Fufu'
    'Lucia'      = 'Lucia Elowen'
    'Alice'      = 'Alice Thymefield'
    'Yuzuha'     = 'Yuzuha Ukinami'
    'Sunbringer' = 'Sunbringer'
    'Dracaene'   = 'Dracaene Sunbringer'
    'Eldreda'    = 'Eldreda Sunbringer'
    'Lindverne'  = 'Lindverne Sunbringer'
    'Robin'      = 'Robin'
    'Kafka'      = 'Kafka'
    'Sigrid'     = "Sigrid de L'Azur"
    'Dialyn'     = 'Dialyn'
    'Yidhari'    = 'Yidhari Murphy'
}

# 角色小类 → GameBanana 子分类 id（选中角色时直接走服务端过滤，一页 50 条）
$script:CatSubIds = @{
    'Anby'       = 30336
    'Nicole'     = 30346
    'Nekomata'   = 30345
    'Koleda'     = 30343
    'Corin'      = 30340
    'Rina'       = 30335
    'Ellen'      = 30341
    'Lycaon'     = 30309
    'Lucy'       = 30344
    'Piper'      = 30347
    'Grace'      = 30342
    'Jane'       = 30580
    'Qingyi'     = 30578
    'Zhu Yuan'   = 30350
    'Caesar'     = 32164
    'Burnice'    = 32531
    'Yanagi'     = 33018
    'Harumasa'   = 34036
    'Miyabi'     = 30579
    'Astra'      = 34740
    'Evelyn'     = 35123
    'Trigger'    = 36133
    'Pulchra'    = 35673
    'Vivian'     = 36560
    'Yixuan'     = 37289
    'Ju Fufu'    = 37309
    'Lucia'      = 40361
    'Alice'      = 38196
    'Yuzuha'     = 38177
    'Sunbringer' = 52084
    'Dracaene'   = 52087
    'Eldreda'    = 52085
    'Lindverne'  = 52086
    'Robin'      = 52088
    'Kafka'      = 52089
    'Sigrid'     = 47715
    'Dialyn'     = 41303
    'Yidhari'    = 40880
}

function Get-CharIconFile([string]$key) {
    if (-not $key) { return '' }
    $icons = Join-Path $script:AppDir 'icons'
    if ($script:CharIconUrls.ContainsKey($key)) {
        $safe = ($key -replace '[^A-Za-z0-9]', '_')
        return (Join-Path $icons ('char-' + $safe + '.png'))
    }
    if ($script:CatLocalIcons.ContainsKey($key)) {
        $p = Join-Path $icons ([string]$script:CatLocalIcons[$key])
        if (Test-Path -LiteralPath $p) { return $p }
    }
    return ''
}

function Start-CharIconFetch {
    if ($script:CharIconPs) { return }
    $icons = Join-Path $script:AppDir 'icons'
    if (-not (Test-Path -LiteralPath $icons)) { New-Item -ItemType Directory -Path $icons -Force | Out-Null }
    $map = @{}
    foreach ($k in $script:CharIconUrls.Keys) { $map[$k] = $script:CharIconUrls[$k] }
    try {
        $ps = [PowerShell]::Create()
        $null = $ps.AddScript({
            param($map, $dir, $ua)
            foreach ($k in $map.Keys) {
                $out = Join-Path $dir ('char-' + ($k -replace '[^A-Za-z0-9]', '_') + '.png')
                try { if ((Test-Path -LiteralPath $out) -and (Get-Item -LiteralPath $out).Length -gt 0) { continue } } catch {}
                try {
                    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]::Tls11
                    $wc = (New-Object System.Net.WebClient -Property @{ Proxy = [System.Net.WebRequest]::DefaultWebProxy })
                    $wc.Headers.Add('User-Agent', $ua)
                    $wc.DownloadFile([string]$map[$k], $out)
                } catch {}
            }
        }).AddArgument($map).AddArgument($icons).AddArgument($script:UA)
        $null = $ps.BeginInvoke()
        $script:CharIconPs = $ps
        Write-Log '角色头像开始下载'
    } catch { Write-Log ('角色头像下载启动失败: ' + $_.Exception.Message) }
}

function Load-RootCategories {
    if ($script:RootCatsLoaded) { return }
    $script:RootCatsLoaded = $true
    $list = $script:RootCatItems
    if ($null -eq $list) { return }
    $script:PopulatingCats = $true
    try {
        $list.Clear()
        $script:RootCatNames = @('')
        $script:RootCatIds = @(0)
        $script:RootCatIcons = @{}
        $list.Add('全部 mod') | Out-Null
        $cats = Invoke-GBWithPump {
            param($ua)
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]::Tls11
            $u = ('{0}/apiv11/Game/{1}/ProfilePage' -f $script:GBBaseUrl, $script:GBGameId)
            try { return Invoke-RestMethod -Uri $u -UserAgent $ua -TimeoutSec 12 -ErrorAction Stop } catch {}
            try {
                $wc = (New-Object System.Net.WebClient -Property @{ Proxy = [System.Net.WebRequest]::DefaultWebProxy })
                $wc.Headers.Add('User-Agent', $ua)
                return ($wc.DownloadString($u) | ConvertFrom-Json)
            } catch {}
            return $null
        } @{ ua = $script:UA } 30
        $added = 0
        if ($cats -and $cats._aModRootCategories) {
            foreach ($c in $cats._aModRootCategories) {
                $cn = [string]$c._sName
                $label = Get-RootCatLabel $cn
                # 分类栏跟着 GameBanana 的根分类走：角色皮肤 / 邦布皮肤 / 用户界面 / 其他杂项 全都在
                $n = [int]$c._nItemCount
                $disp = if ($n -ge 1000) { ('{0} ({1}k)' -f $label, [math]::Round($n / 1000, 1)) } else { ('{0} ({1})' -f $label, $n) }
                $list.Add($disp) | Out-Null
                $script:RootCatNames += $cn
                $script:RootCatIds += [int]$c._idRow
                $ip = Get-RootCatIconPath $cn ([string]$c._sIconUrl)
                if ($ip) { $script:RootCatIcons[$cn] = $ip }
                $added++
            }
        }
        if ($added -eq 0) {
            foreach ($cn in @('Character Skins', 'Bangboo Skins', 'UI', 'Other/Misc')) {
                $list.Add((Get-RootCatLabel $cn)) | Out-Null
                $script:RootCatNames += $cn
                $script:RootCatIds += 0
            }
        }
        Write-Log ('分区加载: ' + ($list.Count - 1) + ' 个分类')
    } catch {
        Write-Log ('分区加载失败: ' + $_.Exception.Message)
    } finally {
        Select-RootCat 0
        $script:PopulatingCats = $false
    }
}

function Test-RecordIsR18($r) {
    if ($r._bHasContentRatings) { return $true }
    $v = [string]$r._sInitialVisibility
    if ($v -eq 'hide' -or $v -eq 'warn') { return $true }
    return $false
}

function Get-GBModelId($obj) {
    # GameBanana 的 Mod/Index 记录里，_aSubCategory / _aRootCategory 经常只有
    # _sProfileUrl，没有 _idRow；分类 id 只能从 URL 末尾解析。
    if (-not $obj) { return 0 }
    try { if ($null -ne $obj._idRow -and [int]$obj._idRow -gt 0) { return [int]$obj._idRow } } catch {}
    $u = [string]$obj._sProfileUrl
    if ($u) {
        $m = [regex]::Match($u, '/(\d+)/?(?:[?#].*)?$')
        if ($m.Success) {
            $id = 0
            if ([int]::TryParse($m.Groups[1].Value, [ref]$id) -and $id -gt 0) { return $id }
        }
    }
    return 0
}

function Apply-BrowseFilters($records) {
    $out = @($records)
    $cat = Get-ComboValue $script:CatBox $script:CatValues
    $search = ''
    if ($script:SearchBox) { $search = $script:SearchBox.Text.Trim() }
    if ($cat -and $cat -ne '*') {
        $pat = [regex]::Escape($cat)
        $subName = ''
        if ($script:CatSubNames -and $script:CatSubNames.ContainsKey($cat)) { $subName = [string]$script:CatSubNames[$cat] }
        $out = @($out | Where-Object {
            $sub = ''; $root = ''; $nm = [string]$_._sName
            if ($_._aSubCategory) { $sub = [string]$_._aSubCategory._sName }
            if ($_._aRootCategory) { $root = [string]$_._aRootCategory._sName }
            # 已知角色：只认它自己的子分类（Sunbringer ≠ Dracaene/Eldreda/Lindverne）
            if ($subName -and $sub) { return ($sub -eq $subName) }
            ($nm -match $pat) -or ($sub -match $pat) -or ($root -match $pat)
        })
    }
    if ($search) {
        $pat = [regex]::Escape($search)
        $out = @($out | Where-Object {
            $author = ''
            if ($_._aSubmitter) { $author = [string]$_._aSubmitter._sName }
            (([string]$_._sName + ' ' + $author) -match $pat)
        })
    }
    # mod 分区过滤（左侧栏选择根分类）
    if ($script:RootCatFilter) {
        $rootF = $script:RootCatFilter
        $out = @($out | Where-Object {
            $rn = ''
            if ($_._aRootCategory -and $_._aRootCategory._sName) { $rn = [string]$_._aRootCategory._sName }
            ($rn -eq $rootF)
        })
    }
    # 年龄分级过滤：all=全部 / sfw=仅全年龄 / r18=仅成人内容
    $r18 = Get-R18FilterValue
    if (-not $r18) { $r18 = 'all' }
    if ($r18 -eq 'sfw') {
        $out = @($out | Where-Object { -not (Test-RecordIsR18 $_) })
    } elseif ($r18 -eq 'r18') {
        $out = @($out | Where-Object { Test-RecordIsR18 $_ })
    }
    return $out
}

function Clear-BrowseCards {
    foreach ($c in $script:BrowseCards) {
        if ($c.Tag -and $c.Tag.KeepImage) { try { $c.Tag.KeepImage.Dispose() } catch {} }
        try { $c.Dispose() } catch {}
    }
    $script:BrowseCards = @()
    $script:BrowseHeaders = @()
    $script:BrowseFlow.Controls.Clear()
    Set-PageDirty 0
}

# 分区标题（按根分类划分区域）：宽度跟随列表实际宽度，窗口拉大/缩小时同步
# 注意：改宽度会触发布局 → 可能再次引发 ClientSizeChanged，必须做阈值+重入保护，否则会死循环
function Update-BrowseHeaderWidths {
    if (-not $script:BrowseFlow -or $script:HeaderSyncing) { return }
    $w = [Math]::Max((Z 200), $script:BrowseFlow.ClientSize.Width - (Z 40))
    $script:HeaderSyncing = $true
    try {
        foreach ($h in @($script:BrowseHeaders)) {
            if ($h -and -not $h.IsDisposed -and [Math]::Abs($h.Width - $w) -gt (Z 24)) { $h.Width = $w }
        }
    } finally { $script:HeaderSyncing = $false }
}

function Add-BrowseHeader([string]$text) {
    $disp = Get-RootCatLabel $text
    if ($disp -eq $text -and $text -notmatch '[\u4e00-\u9fa5]') { $disp = $text.ToUpper() }
    $lbl = $null
    if ('ZzzSectionHeader' -as [type]) {
        $lbl = New-Object ZzzSectionHeader
        $lbl.Accent = $script:C_ACCENT
        $lbl.Ink = $script:C_INK
        $lbl.LineColor = $script:C_LINE
        $lbl.BackColor = $script:C_BG
        $lbl.Height = 30
        $lbl.Text = $disp
    } else {
        $lbl = New-Object System.Windows.Forms.Label
        $lbl.Text = '▰ ' + $text
        $lbl.Font = New-ZzzFont (11) -Heavy
        $lbl.ForeColor = $script:C_ACCENT
        $lbl.Height = 30
    }
    $lbl.AutoSize = $false
    $baseHeaderW = [Math]::Max(200, [int](($script:BrowseFlow.ClientSize.Width - (Z 68)) / $script:UiScale))
    $lbl.Width = $baseHeaderW
    $lbl.Margin = New-Object System.Windows.Forms.Padding(6, 12, 6, 4)
    if ([Math]::Abs($script:UiScale - 1.0) -gt 0.001) {
        $lbl.Scale([float]$script:UiScale)
        Scale-ControlFontTree $lbl ([float]$script:UiScale)
    }
    $lbl.Margin = New-Object System.Windows.Forms.Padding((Z 6), (Z 12), (Z 6), (Z 4))
    $lbl.Tag = 'browseheader'
    $script:BrowseHeaders += $lbl
    $script:BrowseFlow.Controls.Add($lbl)
}

function Start-BrowseImageLoad([int]$gen) {
    $iconsDir = Join-Path $script:AppDir 'icons'
    if (-not (Test-Path -LiteralPath $iconsDir)) { New-Item -ItemType Directory -Path $iconsDir -Force | Out-Null }
    $script:IconsDir = $iconsDir
    if (-not $script:ImgTimer) {
        # 缩略图走排队定时器：每拍只下载 1 张（命中缓存可多张），50 张卡也不会卡界面
        $script:ImgTimer = New-Object System.Windows.Forms.Timer
        $script:ImgTimer.Interval = 60
        $script:ImgTimer.Add_Tick({
            if (-not $script:ImgQueue -or @($script:ImgQueue).Count -eq 0) { $script:ImgTimer.Stop(); return }
            $dl = 0
            $n = 0
            while (@($script:ImgQueue).Count -gt 0 -and $n -lt 12 -and $dl -lt 1) {
                $job = @($script:ImgQueue)[0]
                $script:ImgQueue = @(@($script:ImgQueue) | Select-Object -Skip 1)
                $n++
                if (-not $job) { continue }
                if ($job.Gen -ne $script:BrowseGen) { continue }
                $card = $job.Card
                $info = $job.Info
                if (-not $card -or -not $info) { continue }
                if ($info.KeepImage) { continue }
                try {
                    $cache = Join-Path $script:IconsDir ('browse-' + $info.Id + '.jpg')
                    if (-not (Test-Path -LiteralPath $cache)) {
                        if (-not (Save-GBFile ([string]$info.PreviewUrl) $cache 8)) { continue }
                        $dl++
                    }
                    if (Test-Path -LiteralPath $cache) {
                        $pic = $card.Controls['pic']
                        $tw = 246; $th = 140
                        if ($pic -and $pic.Width -gt 8 -and $pic.Height -gt 8) { $tw = [int]$pic.Width; $th = [int]$pic.Height }
                        # 先按显示尺寸缩好再交给 PictureBox：直接塞原图进去，
                        # 等于每次重画都做一遍高质量缩放，这是上下翻列表时最贵的一步
                        $img = $null
                        try {
                            $src = [System.Drawing.Image]::FromFile($cache)
                            try {
                                $sc = [Math]::Min(($tw / $src.Width), ($th / $src.Height))
                                $dw = [Math]::Max(1, [int][Math]::Round($src.Width * $sc))
                                $dh = [Math]::Max(1, [int][Math]::Round($src.Height * $sc))
                                $bmp = New-Object System.Drawing.Bitmap($tw, $th)
                                $g2 = [System.Drawing.Graphics]::FromImage($bmp)
                                $g2.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
                                $g2.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
                                $g2.Clear([System.Drawing.Color]::FromArgb(10, 10, 12))
                                $g2.DrawImage($src, [int](($tw - $dw) / 2), [int](($th - $dh) / 2), $dw, $dh)
                                $g2.Dispose()
                                $img = $bmp
                            } finally { $src.Dispose() }
                        } catch { $img = $null }
                        if ($img) {
                            $info.KeepImage = $img
                            if ($pic) { $pic.Image = $img }
                        }
                    }
                } catch {}
            }
        })
    }
    $script:ImgQueue = @()
    foreach ($card in $script:BrowseCards) {
        $info = $card.Tag
        if (-not $info -or -not $info.PreviewUrl) { continue }
        if ($info.KeepImage) { continue }
        $script:ImgQueue += @{ Card = $card; Info = $info; Gen = $gen }
    }
    if (@($script:ImgQueue).Count -gt 0 -and -not $script:ImgTimer.Enabled) { $script:ImgTimer.Start() }
}

function Add-BrowseCard($r) {
    $id = [int]$r._idRow
    $name = [string]$r._sName
    $author = ''
    if ($r._aSubmitter -and $r._aSubmitter._sName) { $author = [string]$r._aSubmitter._sName }
    $sub = ''
    if ($r._aSubCategory -and $r._aSubCategory._sName) { $sub = [string]$r._aSubCategory._sName }
    $root = ''
    if ($r._aRootCategory -and $r._aRootCategory._sName) { $root = [string]$r._aRootCategory._sName }
    $likes = 0
    if ($null -ne $r._nLikeCount) { $likes = [int]$r._nLikeCount }
    $views = $null
    if ($null -ne $r._nViewCount) { $views = [int]$r._nViewCount }
    $viewsTxt = if ($null -ne $views) { [string](Format-Count $views) } else { '—' }
    $date = Format-UnixDate $(if ($r._tsDateUpdated) { $r._tsDateUpdated } else { $r._tsDateAdded })
    $obsolete = [bool]$r._bIsObsolete
    $nsfw = Test-RecordIsR18 $r
    $imgUrl = Get-GBImageUrl $r
    $installed = Test-ModFolderInstalled $id
    $pageUrl = [string]$r._sProfileUrl

    $cw = 262; $ch = 306
    $card = $null
    if ('ZzzCard' -as [type]) { $card = New-Object ZzzCard }
    if (-not $card) { $card = New-Object System.Windows.Forms.Panel }
    $card.Width = $cw; $card.Height = $ch
    $card.BackColor = $script:C_PANEL
    $card.Margin = New-Object System.Windows.Forms.Padding(8)
    $card.Tag = @{ Id = $id; Name = $name; Url = $pageUrl; PreviewUrl = $imgUrl; KeepImage = $null; Installed = $installed }

    if ('ZzzImageBox' -as [type]) {
        $pic = New-Object ZzzImageBox
    } else {
        $pic = New-Object System.Windows.Forms.PictureBox
        $pic.SizeMode = [System.Windows.Forms.PictureBoxSizeMode]::Zoom
    }
    $pic.Name = 'pic'
    $pic.SetBounds(12, 12, $cw - 24, 132)
    $pic.BackColor = $script:C_BG
    $pic.Tag = $card.Tag
    $card.Controls.Add($pic)

    # 已安装标记（左上角，压在预览图上）
    $lblInst = $null
    if ($installed) {
        $lblInst = New-Object System.Windows.Forms.Label
        $lblInst.Text = '✓ 已安装'
        $lblInst.AutoSize = $false
        # 角标要缩进到缩略图圆角里面，否则方角会压在卡片的圆弧上，看着像被切了一刀
        $lblInst.Size = New-Object System.Drawing.Size(74, 21)
        $lblInst.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
        $lblInst.Left = 22; $lblInst.Top = 20
        $lblInst.Font = New-ZzzFont (8.5) -Heavy
        $lblInst.ForeColor = $script:C_ACCENT
        $lblInst.BackColor = [System.Drawing.Color]::FromArgb(13, 14, 17)
        $lblInst.Padding = New-Object System.Windows.Forms.Padding(0)
        try {
            $gpI = [ZzzButton]::RoundRect((New-Object System.Drawing.Rectangle(0, 0, 74, 21)), 5)
            $lblInst.Region = New-Object System.Drawing.Region($gpI)
        } catch {}
        $lblInst.Tag = $card.Tag
        $card.Controls.Add($lblInst)
        $lblInst.BringToFront()
    }

    # 18+ 红色角标（右上角）
    $lblR18 = $null
    if ($nsfw) {
        $lblR18 = New-Object System.Windows.Forms.Label
        $lblR18.Text = '18+'
        $lblR18.AutoSize = $false
        $lblR18.Size = New-Object System.Drawing.Size(38, 21)
        $lblR18.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
        $lblR18.Font = New-ZzzFont (9) -Heavy
        $lblR18.ForeColor = [System.Drawing.Color]::White
        $lblR18.BackColor = [System.Drawing.Color]::FromArgb(205, 40, 40)
        $lblR18.Padding = New-Object System.Windows.Forms.Padding(0)
        try {
            $gpR = [ZzzButton]::RoundRect((New-Object System.Drawing.Rectangle(0, 0, 38, 21)), 5)
            $lblR18.Region = New-Object System.Drawing.Region($gpR)
        } catch {}
        $lblR18.Left = $cw - 60; $lblR18.Top = 20
        $lblR18.Tag = $card.Tag
        $card.Controls.Add($lblR18)
        $lblR18.BringToFront()
    }

    # 卡片文案汉化：分类行给中文根分类 + 中文角色名（没有对照就保留英文原名），
    # 作者行把 "by" 换成「作者」，统计行把图标换成「下载 / 浏览」这种看得懂的字
    $cnRoot = ''
    if ($root) { $cnRoot = [string](Get-RootCatLabel $root) }
    $cnChar = Get-CharCn $sub
    $subShow = if ($cnChar) { $cnChar } else { $sub }
    $catText = ''
    if ($subShow -and $cnRoot -and $cnRoot -ne $subShow) { $catText = $cnRoot + ' · ' + $subShow }
    elseif ($subShow) { $catText = $subShow }
    elseif ($cnRoot) { $catText = $cnRoot }
    if ($obsolete) { $catText = $catText + '  ⚠ 已失效' }

    # 排行榜模式下会带上真实下载量（⬇），普通列表还是点赞/浏览/更新日期
    $dlc = $null
    if ($r.PSObject.Properties['_zzzDownloads']) { $dlc = $r._zzzDownloads }
    if ($dlc -ne $null) {
        $metaText = ('下载 {0}   ·   ♥ {1}   ·   浏览 {2}' -f (Format-Count $dlc), (Format-Count $likes), $viewsTxt)
    } else {
        $metaText = ('♥ {0}   ·   浏览 {1}   ·   {2}' -f (Format-Count $likes), $viewsTxt, $date)
    }

    # 四行字交给 ZzzCard 自己画：每张卡少 4 个 Label 子窗口，
    # 50 张卡就是 200 个 HWND 的绘制开销，翻列表/切页时省下的全是这个
    $lblCat = $null; $lblName = $null; $lblAuthor = $null; $lblMeta = $null
    $selfDraw = $false
    if (('ZzzCard' -as [type]) -and ($card -is [ZzzCard])) {
        if (-not $script:CardFontCat) {
            $script:CardFontCat = New-ZzzFont (8.5)
            $script:CardFontName = New-ZzzFont (9.5) -Heavy
        }
        $card.CatText = $catText
        $card.NameText = $name
        $card.AuthorText = '作者 ' + $author
        $card.MetaText = $metaText
        $card.CatFont = $script:CardFontCat
        $card.NameFont = $script:CardFontName
        $card.AuthorFont = $script:CardFontCat
        $card.MetaFont = $script:CardFontCat
        $card.CatColor = if ($obsolete) { [System.Drawing.Color]::FromArgb(255, 96, 96) } else { $script:C_ACCENT }
        $card.NameColor = if ($obsolete) { [System.Drawing.Color]::FromArgb(255, 100, 100) } else { $script:C_FG }
        $card.AuthorColor = $script:C_DIM
        $card.MetaColor = $script:C_DIM
        $selfDraw = $true
    }

    if (-not $selfDraw) {
        $lblCat = New-Object System.Windows.Forms.Label
        $lblCat.SetBounds(12, 158, $cw - 24, 18)
        $lblCat.AutoSize = $false
        $lblCat.AutoEllipsis = $true
        $lblCat.Text = $catText
        $lblCat.ForeColor = if ($obsolete) { [System.Drawing.Color]::FromArgb(255, 96, 96) } else { $script:C_ACCENT }
        $lblCat.Font = New-ZzzFont (8.5)
        $lblCat.Tag = $card.Tag
        $card.Controls.Add($lblCat)

        $lblName = New-Object System.Windows.Forms.Label
        $lblName.SetBounds(12, 178, $cw - 24, 40)
        $lblName.AutoSize = $false
        $lblName.AutoEllipsis = $true
        $lblName.Text = $name
        $lblName.Font = New-ZzzFont (9.5) -Heavy
        $lblName.ForeColor = if ($obsolete) { [System.Drawing.Color]::FromArgb(255, 100, 100) } else { $script:C_FG }
        $lblName.Tag = $card.Tag
        $card.Controls.Add($lblName)

        $lblAuthor = New-Object System.Windows.Forms.Label
        $lblAuthor.SetBounds(12, 222, $cw - 24, 18)
        $lblAuthor.AutoSize = $false
        $lblAuthor.AutoEllipsis = $true
        $lblAuthor.Text = '作者 ' + $author
        $lblAuthor.ForeColor = $script:C_DIM
        $lblAuthor.Font = New-ZzzFont (8.5)
        $lblAuthor.Tag = $card.Tag
        $card.Controls.Add($lblAuthor)

        $lblMeta = New-Object System.Windows.Forms.Label
        $lblMeta.SetBounds(12, 242, $cw - 24, 18)
        $lblMeta.AutoSize = $false
        $lblMeta.AutoEllipsis = $true
        $lblMeta.Text = $metaText
        $lblMeta.ForeColor = $script:C_DIM
        $lblMeta.Font = New-ZzzFont (8.5)
        $lblMeta.Tag = $card.Tag
        $card.Controls.Add($lblMeta)
    }

    $btnDl = New-FlatButton $(if ($installed) { '✓ 已安装' } else { '下载并安装' }) 146
    $btnDl.Left = 12; $btnDl.Top = 266
    $btnDl.Tag = $card.Tag
    if ($installed) { $btnDl.Enabled = $false }

    $btnPage = New-FlatButton '打开页面' 86
    $btnPage.Left = 164; $btnPage.Top = 266
    $btnPage.Tag = $card.Tag

    $card.Controls.Add($btnDl)
    $card.Controls.Add($btnPage)
    if ([Math]::Abs($script:UiScale - 1.0) -gt 0.001) {
        $card.Scale([float]$script:UiScale)
        Scale-ControlFontTree $card ([float]$script:UiScale)
    }
    $card.Margin = New-Object System.Windows.Forms.Padding((Z 8))
    $script:BrowseFlow.Controls.Add($card)
    $script:BrowseCards += $card

    $openPage = { $t = $this.Tag; if ($t -and $t.Url) { Open-GBPage ([string]$t.Url) } }
    $pic.Add_DoubleClick($openPage)
    $card.Add_DoubleClick($openPage)
    if ($lblName) { $lblName.Add_DoubleClick($openPage) }
    if ($lblAuthor) { $lblAuthor.Add_DoubleClick($openPage) }
    if ($lblMeta) { $lblMeta.Add_DoubleClick($openPage) }
    if ($lblCat) { $lblCat.Add_DoubleClick($openPage) }
    if ($lblR18) { $lblR18.Add_DoubleClick($openPage) }
    if ($lblInst) { $lblInst.Add_DoubleClick($openPage) }
    $btnPage.Add_Click($openPage)
    $btnDl.Add_Click({
        $t = $this.Tag
        if (-not $t) { return }
        try {
            $ok = Install-FromGameBanana ([string]$t.Id) -Auto
            if ($ok) { $this.Text = '✓ 已安装'; $this.Enabled = $false }
        } catch { Show-InfoBox ('下载失败：' + $_.Exception.Message) '错误' 'Error' }
    })
}

function Format-Count($n) {
    $v = [double]$n
    if ($v -ge 1000000) { return ('{0:0.#}M' -f ($v / 1000000)) }
    if ($v -ge 10000) { return ('{0:0}k' -f ($v / 1000)) }
    if ($v -ge 1000) { return ('{0:0.#}k' -f ($v / 1000)) }
    return [string][int]$v
}

# ---------------------------- 排行榜（下载量 / 点赞） ----------------------------
# GameBanana 的 Subfeed 接口只支持 default / new 两种排序，下载量也不在列表里。
# 所以排行榜 = 抓若干页候选 → 批量补下载量 → 本地按指标排序。
function Test-ZhTextIsChinese([string]$Text) {
    if ([string]::IsNullOrWhiteSpace($Text)) { return $true }
    $cjk = [regex]::Matches($Text, '[\u4e00-\u9fff]').Count
    return ($cjk -gt [Math]::Max(3, [int]($Text.Length * 0.3)))
}

function Invoke-YoudaoTranslate([string]$Text) {
    if ([string]::IsNullOrWhiteSpace($Text)) { return '' }
    if ($Text.Length -gt 2000) { throw 'too long' }
    $req = [Net.HttpWebRequest]::Create('https://m.youdao.com/translate')
    $req.Method = 'POST'
    $req.Proxy = $null
    $req.UserAgent = $script:UA
    $req.ContentType = 'application/x-www-form-urlencoded'
    $req.Timeout = 6000
    $req.ReadWriteTimeout = 6000
    $body = 'inputtext=' + [uri]::EscapeDataString($Text) + '&type=AUTO'
    $bytes = [Text.Encoding]::UTF8.GetBytes($body)
    $req.ContentLength = $bytes.Length
    $rs = $req.GetRequestStream()
    try { $rs.Write($bytes, 0, $bytes.Length) } finally { $rs.Close() }
    $resp = $req.GetResponse()
    try {
        $sr = New-Object IO.StreamReader($resp.GetResponseStream(), [Text.Encoding]::UTF8)
        $html = $sr.ReadToEnd()
        $sr.Dispose()
    } finally { $resp.Close() }
    if ($html -match '(?s)<ul[^>]*translateResult[^>]*>(.*?)</ul>') {
        $sb = New-Object System.Text.StringBuilder
        foreach ($li in [regex]::Matches($matches[1], '(?s)<li[^>]*>(.*?)</li>')) {
            $x = [regex]::Replace($li.Groups[1].Value, '(?s)<[^>]+>', '')
            $x = [Net.WebUtility]::HtmlDecode($x).Trim()
            if ($x) { [void]$sb.Append($x) }
        }
        $s = $sb.ToString()
        if ($s) { return $s }
    }
    throw 'empty'
}

function ConvertTo-ZhChunk([string]$Text) {
    try { return (Invoke-YoudaoTranslate $Text) } catch {}
    $u = 'https://translate.googleapis.com/translate_a/single?client=gtx&sl=auto&tl=zh-CN&dt=t&q=' + [uri]::EscapeDataString($Text)
    $r = Invoke-RestMethod -Uri $u -UserAgent $script:UA -TimeoutSec 10 -ErrorAction Stop
    $sb = New-Object System.Text.StringBuilder
    foreach ($seg in @($r[0])) {
        if ($seg -and $seg.Count -ge 1 -and $seg[0]) { [void]$sb.Append([string]$seg[0]) }
    }
    return $sb.ToString()
}

function ConvertTo-ZhText([string]$Text) {
    if ([string]::IsNullOrWhiteSpace($Text)) { return '' }
    if (Test-ZhTextIsChinese $Text) { return $Text }
    $paras = @($Text -split "`r?`n")
    $out = New-Object System.Collections.ArrayList
    foreach ($p in $paras) {
        if ($p -eq '') { $null = $out.Add(''); continue }
        $start = 0
        while ($start -lt $p.Length) {
            $n = [Math]::Min(900, $p.Length - $start)
            $chunk = $p.Substring($start, $n)
            try { $null = $out.Add((ConvertTo-ZhChunk $chunk)) } catch { $null = $out.Add($chunk) }
            $start += $n
        }
    }
    return ($out -join "`n")
}

function Translate-GBTextBatch([string[]]$Texts, [int]$MaxSeconds = 30) {
    if (-not $script:ZhCache) { $script:ZhCache = @{} }
    $need = @($Texts | Where-Object { $_ } | Select-Object -Unique | Where-Object { -not $script:ZhCache.ContainsKey($_) })
    if ($need.Count -eq 0) {
        return @($Texts | ForEach-Object { if ($_ -and $script:ZhCache.ContainsKey($_)) { $script:ZhCache[$_] } else { $_ } })
    }
    $workers = [Math]::Min(4, $need.Count)
    $chunks = @{}
    for ($i = 0; $i -lt $need.Count; $i++) {
        $k = $i % $workers
        if (-not $chunks.ContainsKey($k)) { $chunks[$k] = New-Object System.Collections.ArrayList }
        $null = $chunks[$k].Add($need[$i])
    }
    $jobs = @()
    foreach ($k in @($chunks.Keys)) {
        $ps = [powershell]::Create()
        $null = $ps.AddScript({
            param($texts, $ua)
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            function Test-Cn([string]$t) {
                if ([string]::IsNullOrWhiteSpace($t)) { return $true }
                $c = [regex]::Matches($t, '[\u4e00-\u9fff]').Count
                return ($c -gt [Math]::Max(3, [int]($t.Length * 0.3)))
            }
            function One([string]$t) {
                if ([string]::IsNullOrWhiteSpace($t) -or (Test-Cn $t)) { return $t }
                try {
                    $req = [Net.HttpWebRequest]::Create('https://m.youdao.com/translate')
                    $req.Method = 'POST'; $req.Proxy = $null; $req.UserAgent = $ua
                    $req.ContentType = 'application/x-www-form-urlencoded'
                    $req.Timeout = 5000; $req.ReadWriteTimeout = 5000
                    $body = 'inputtext=' + [uri]::EscapeDataString($t) + '&type=AUTO'
                    $bytes = [Text.Encoding]::UTF8.GetBytes($body)
                    $req.ContentLength = $bytes.Length
                    $rs = $req.GetRequestStream()
                    try { $rs.Write($bytes, 0, $bytes.Length) } finally { $rs.Close() }
                    $resp = $req.GetResponse()
                    try {
                        $sr = New-Object IO.StreamReader($resp.GetResponseStream(), [Text.Encoding]::UTF8)
                        $html = $sr.ReadToEnd(); $sr.Dispose()
                    } finally { $resp.Close() }
                    if ($html -match '(?s)<ul[^>]*translateResult[^>]*>(.*?)</ul>') {
                        $sb = New-Object System.Text.StringBuilder
                        foreach ($li in [regex]::Matches($matches[1], '(?s)<li[^>]*>(.*?)</li>')) {
                            $x = [regex]::Replace($li.Groups[1].Value, '(?s)<[^>]+>', '')
                            $x = [Net.WebUtility]::HtmlDecode($x).Trim()
                            if ($x) { [void]$sb.Append($x) }
                        }
                        if ($sb.Length -gt 0) { return $sb.ToString() }
                    }
                } catch {}
                $u = 'https://translate.googleapis.com/translate_a/single?client=gtx&sl=auto&tl=zh-CN&dt=t&q=' + [uri]::EscapeDataString($t)
                $r = Invoke-RestMethod -Uri $u -UserAgent $ua -TimeoutSec 15 -ErrorAction Stop
                $sb = New-Object System.Text.StringBuilder
                foreach ($seg in @($r[0])) {
                    if ($seg -and $seg.Count -ge 1 -and $seg[0]) { [void]$sb.Append([string]$seg[0]) }
                }
                return $sb.ToString()
            }
            $res = @{}
            foreach ($t in $texts) {
                try { $res[[string]$t] = (One $t) } catch { $res[[string]$t] = $t }
            }
            return $res
        }).AddParameters(@{ texts = @($chunks[$k]); ua = $script:UA })
        $jobs += @{ ps = $ps; h = $ps.BeginInvoke() }
    }
    $t0 = Get-Date
    while ($true) {
        $allDone = $true
        foreach ($j in $jobs) { if (-not $j.h.IsCompleted) { $allDone = $false; break } }
        if ($allDone) { break }
        if (((Get-Date) - $t0).TotalSeconds -gt $MaxSeconds) { break }
        try { [System.Windows.Forms.Application]::DoEvents() } catch {}
        Start-Sleep -Milliseconds 60
    }
    foreach ($j in $jobs) {
        try {
            $out = $j.ps.EndInvoke($j.h)
            foreach ($o in @($out)) {
                if ($o -is [hashtable]) {
                    foreach ($kk in @($o.Keys)) { $script:ZhCache[[string]$kk] = $o[$kk] }
                }
            }
        } catch { Write-Log ('汉化失败: ' + $_.Exception.Message) }
        try { $j.ps.Dispose() } catch {}
    }
    return @($Texts | ForEach-Object { if ($_ -and $script:ZhCache.ContainsKey($_)) { $script:ZhCache[$_] } else { $_ } })
}

function Get-GBStatsBatch([string[]]$ids, [int]$maxSeconds = 30) {
    if (-not $script:StatCache) { $script:StatCache = @{} }
    $need = @($ids | Where-Object { $_ } | Select-Object -Unique | Where-Object { -not $script:StatCache.ContainsKey($_) })
    if ($need.Count -eq 0) { return }
    $workers = [Math]::Min(6, $need.Count)
    $chunks = @{}
    for ($i = 0; $i -lt $need.Count; $i++) {
        $k = $i % $workers
        if (-not $chunks.ContainsKey($k)) { $chunks[$k] = New-Object System.Collections.ArrayList }
        $null = $chunks[$k].Add($need[$i])
    }
    $jobs = @()
    foreach ($k in @($chunks.Keys)) {
        $ps = [powershell]::Create()
        $null = $ps.AddScript({
            param($ids, $ua, $baseUrl)
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]::Tls11
            $res = @{}
            foreach ($id in $ids) {
                try {
                    $p = Invoke-RestMethod -Uri ('{0}/apiv11/Mod/{1}/ProfilePage' -f $baseUrl, $id) -UserAgent $ua -TimeoutSec 12 -ErrorAction Stop
                    $res[[string]$id] = @{ dl = [int]$p._nDownloadCount; like = [int]$p._nLikeCount }
                } catch { $res[[string]$id] = $null }
            }
            return $res
        }).AddParameters(@{ ids = @($chunks[$k]); ua = $script:UA; baseUrl = $script:GBBaseUrl })
        $jobs += @{ ps = $ps; h = $ps.BeginInvoke() }
    }
    $t0 = Get-Date
    while ($true) {
        $allDone = $true
        foreach ($j in $jobs) { if (-not $j.h.IsCompleted) { $allDone = $false; break } }
        if ($allDone) { break }
        if (((Get-Date) - $t0).TotalSeconds -gt $maxSeconds) { break }
        try { [System.Windows.Forms.Application]::DoEvents() } catch {}
        Start-Sleep -Milliseconds 60
    }
    foreach ($j in $jobs) {
        try {
            $out = $j.ps.EndInvoke($j.h)
            foreach ($o in @($out)) {
                if ($o -is [hashtable]) {
                    foreach ($kk in @($o.Keys)) { $script:StatCache[[string]$kk] = $o[$kk] }
                }
            }
        } catch { Write-Log ('下载量统计失败: ' + $_.Exception.Message) }
        try { $j.ps.Dispose() } catch {}
    }
}

function Get-RankMetric($r, [string]$sort) {
    $id = [string]$r._idRow
    if ($sort -eq 'dl') {
        if ($script:StatCache -and $script:StatCache.ContainsKey($id) -and $script:StatCache[$id]) { return [int]$script:StatCache[$id].dl }
        return 0
    }
    return [int]$r._nLikeCount
}

# 并发抓多页 Subfeed（4 个 worker），用来一次凑满 50 个，避免串行等 8 次
function Get-GBFeedBatch([int[]]$pages, [string]$sortKey, [string]$searchText, [int]$workers = 4, [int]$maxSeconds = 25) {
    $res = @{}
    if (-not $pages -or $pages.Count -eq 0) { return $res }
    $w = [Math]::Max(1, [Math]::Min($workers, $pages.Count))
    $chunks = @{}
    for ($i = 0; $i -lt $pages.Count; $i++) {
        $k = $i % $w
        if (-not $chunks.ContainsKey($k)) { $chunks[$k] = New-Object System.Collections.ArrayList }
        $null = $chunks[$k].Add([int]$pages[$i])
    }
    $jobs = @()
    foreach ($k in @($chunks.Keys)) {
        $ps = [powershell]::Create()
        $null = $ps.AddScript({
            param($pgList, $sortKey, $searchText, $ua, $baseUrl, $gameId)
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]::Tls11
            $out = @{}
            foreach ($pg in $pgList) {
                $qs = '_nPage={0}&_sSort={1}' -f [int]$pg, $sortKey
                if ($searchText) { $qs += '&_sName=' + [uri]::EscapeDataString($searchText) }
                $u = ('{0}/apiv11/Game/{1}/Subfeed?' -f $baseUrl, $gameId) + $qs
                $out[[int]$pg] = $null
                try { $out[[int]$pg] = Invoke-RestMethod -Uri $u -UserAgent $ua -TimeoutSec 14 -ErrorAction Stop }
                catch {
                    try {
                        $wc = (New-Object System.Net.WebClient -Property @{ Proxy = [System.Net.WebRequest]::DefaultWebProxy })
                        $wc.Headers.Add('User-Agent', $ua)
                        $out[[int]$pg] = ($wc.DownloadString($u) | ConvertFrom-Json)
                    } catch { $out[[int]$pg] = $null }
                }
            }
            return $out
        }).AddParameters(@{ pgList = @($chunks[$k]); sortKey = $sortKey; searchText = $searchText; ua = $script:UA; baseUrl = $script:GBBaseUrl; gameId = $script:GBGameId })
        $jobs += @{ ps = $ps; h = $ps.BeginInvoke() }
    }
    $t0 = Get-Date
    while ($true) {
        $allDone = $true
        foreach ($j in $jobs) { if (-not $j.h.IsCompleted) { $allDone = $false; break } }
        if ($allDone) { break }
        if (((Get-Date) - $t0).TotalSeconds -gt $maxSeconds) { break }
        [System.Windows.Forms.Application]::DoEvents()
        Start-Sleep -Milliseconds 50
    }
    foreach ($j in $jobs) {
        try {
            foreach ($o in @($j.ps.EndInvoke($j.h))) {
                if ($o -is [hashtable]) {
                    foreach ($kk in @($o.Keys)) { $res[[int]$kk] = $o[$kk] }
                }
            }
        } catch { Write-Log ('批量抓页失败: ' + $_.Exception.Message) }
        try { $j.ps.Dispose() } catch {}
    }
    return $res
}

# 抓一页 Subfeed（后台线程 + 消息泵，界面不假死）
# 注意：runspace 里没有父会话的函数（Save-ZzzUrlCache / Read-ZzzUrlCache / Get-WorkTempDir），
# 所以只做纯网络请求，缓存读写和临时目录全部留在父会话。
function Get-GBFeedPumped([int]$page, [string]$sortKey, [string]$searchText, [int]$timeoutSec = 40) {
    $qs = '_nPage={0}&_sSort={1}' -f $page, $sortKey
    if ($searchText) { $qs += '&_sName=' + [uri]::EscapeDataString($searchText) }
    $u = ('{0}/apiv11/Game/{1}/Subfeed?' -f $script:GBBaseUrl, $script:GBGameId) + $qs
    $tmpDir = Get-WorkTempDir
    try {
        $out = Invoke-GBWithPump {
            param($u, $ua, $tmpDir)
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]::Tls11
            # 1.4.0：每条线路单独 6 秒，全失败就回旧缓存；绝不让某一层无限挂住。
            try {
                $r = Invoke-RestMethod -Uri $u -UserAgent $ua -TimeoutSec 6 -ErrorAction Stop
                if ($r) { return [pscustomobject]@{ value = $r; text = ($r | ConvertTo-Json -Depth 8 -Compress) } }
            } catch {}
            try {
                $req = [Net.HttpWebRequest]::Create($u)
                $req.UserAgent = $ua
                $req.Timeout = 6000
                $req.ReadWriteTimeout = 6000
                $resp = $req.GetResponse()
                try {
                    $sr = New-Object IO.StreamReader($resp.GetResponseStream())
                    $txt = $sr.ReadToEnd()
                    $sr.Dispose()
                } finally { $resp.Close() }
                if ($txt) { return [pscustomobject]@{ value = ($txt | ConvertFrom-Json); text = $txt } }
            } catch {}
            $curl = Join-Path $env:SystemRoot 'System32\curl.exe'
            if (-not (Test-Path -LiteralPath $curl)) { $curl = 'curl.exe' }
            $tmp = Join-Path $tmpDir ('gbcurl_' + [guid]::NewGuid().ToString('N') + '.json')
            try {
                $null = Start-Process -FilePath $curl -ArgumentList '-s', '-L', '--noproxy', '*', '--max-time', '6', '-A', $ua, '-o', ('"{0}"' -f $tmp), ('"{0}"' -f $u) -Wait -WindowStyle Hidden -ErrorAction Stop
                if ((Test-Path -LiteralPath $tmp) -and (Get-Item -LiteralPath $tmp).Length -gt 0) {
                    $j = [IO.File]::ReadAllText($tmp)
                    Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
                    if ($j) { return [pscustomobject]@{ value = ($j | ConvertFrom-Json); text = $j } }
                }
            } catch {}
            return $null
        } @{ u = $u; ua = $script:UA; tmpDir = $tmpDir } 25
        if ($out -and $null -ne $out.value) {
            if ($out.text) { Save-ZzzUrlCache $u $out.text }
            return $out.value
        }
    } catch {}
    $cached = Read-ZzzUrlCache $u 604800
    if ($cached) { return ($cached | ConvertFrom-Json) }
    throw '网络请求全部失败'
}

# 按"根分区（Category）"或整个游戏取列表：Mod/Index 支持分区、官方 Generic 排序
function Get-GBIndexPumped([int]$page, [int]$catId, [int]$perPage = 50, [string]$sortAlias = '', [int]$gameId = 0, [string]$contentRating = '') {
    $qs = '_nPage={0}&_nPerpage={1}' -f $page, $perPage
    if ($sortAlias) { $qs += '&_sSort=' + $sortAlias }
    if ($catId -gt 0) { $qs += '&_aFilters%5BGeneric_Category%5D=' + $catId }
    if ($gameId -gt 0) { $qs += '&_aFilters%5BGeneric_Game%5D=' + $gameId }
    if ($contentRating) { $qs += '&_aFilters%5BGeneric_ContentRatings%5D=' + [uri]::EscapeDataString($contentRating) }
    $u = ('{0}/apiv11/Mod/Index?' -f $script:GBBaseUrl) + $qs
    $tmpDir = Get-WorkTempDir
    try {
        $out = Invoke-GBWithPump {
            param($u, $ua, $tmpDir)
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]::Tls11
            try {
                $r = Invoke-RestMethod -Uri $u -UserAgent $ua -TimeoutSec 6 -ErrorAction Stop
                if ($r) { return [pscustomobject]@{ value = $r; text = ($r | ConvertTo-Json -Depth 8 -Compress) } }
            } catch {}
            try {
                $req = [Net.HttpWebRequest]::Create($u)
                $req.UserAgent = $ua
                $req.Timeout = 6000
                $req.ReadWriteTimeout = 6000
                $resp = $req.GetResponse()
                try {
                    $sr = New-Object IO.StreamReader($resp.GetResponseStream())
                    $txt = $sr.ReadToEnd()
                    $sr.Dispose()
                } finally { $resp.Close() }
                if ($txt) { return [pscustomobject]@{ value = ($txt | ConvertFrom-Json); text = $txt } }
            } catch {}
            $curl = Join-Path $env:SystemRoot 'System32\curl.exe'
            if (-not (Test-Path -LiteralPath $curl)) { $curl = 'curl.exe' }
            $tmp = Join-Path $tmpDir ('gbcurl_' + [guid]::NewGuid().ToString('N') + '.json')
            try {
                $null = Start-Process -FilePath $curl -ArgumentList '-s', '-L', '--noproxy', '*', '--max-time', '6', '-A', $ua, '-o', ('"{0}"' -f $tmp), ('"{0}"' -f $u) -Wait -WindowStyle Hidden -ErrorAction Stop
                if ((Test-Path -LiteralPath $tmp) -and (Get-Item -LiteralPath $tmp).Length -gt 0) {
                    $j = [IO.File]::ReadAllText($tmp)
                    Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
                    if ($j) { return [pscustomobject]@{ value = ($j | ConvertFrom-Json); text = $j } }
                }
            } catch {}
            return $null
        } @{ u = $u; ua = $script:UA; tmpDir = $tmpDir } 25
        if ($out -and $null -ne $out.value) {
            if ($out.text) { Save-ZzzUrlCache $u $out.text }
            return $out.value
        }
    } catch {}
    $cached = Read-ZzzUrlCache $u 604800
    if ($cached) { return ($cached | ConvertFrom-Json) }
    throw '网络请求全部失败'
}

function Load-RankBrowse([string]$sort, [string]$search, [bool]$reset) {    if (-not $script:StatCache) { $script:StatCache = @{} }
    $key = $sort + '|' + $search + '|' + (Get-R18FilterValue) + '|' + [string](Get-ComboValue $script:CatBox $script:CatValues) + '|' + [string]$script:RootCatFilter
    if ($reset -or $key -ne $script:RankKey) {
        $script:RankKey = $key
        $script:RankPool = @()
        $script:RankShown = @{}
        $script:RankPages = 0
        Clear-BrowseCards
        $script:LastBrowseRoot = ''
        $script:BtnMore.Enabled = $true
        $script:BtnMore.Text = '加载更多 ↓'
        $script:BrowseDone = $false
    }

    $title = if ($sort -eq 'dl') { '总下载排行' } else { '最受喜爱' }
    $want = $script:RankShown.Count + 50

    # 池子不够就一次多抓 3 页候选
    $round = 0
    while (@($script:RankPool).Count -lt $want -and $round -lt 3) {
        $round++
        $p0 = $script:RankPages + 1
        $nPages = if ($script:RankPages -eq 0) { 4 } else { 3 }
        $script:BrowseStatus.Text = ('正在抓取候选（第 {0} 页起）…' -f $p0)
        $got = @()
        for ($pg = $p0; $pg -lt ($p0 + $nPages); $pg++) {
            $feed = Get-GBFeedPumped $pg 'default' $search 40
            $script:RankPages = $pg
            $script:BrowseStatus.Text = ('正在抓取候选（第 {0} 页）…' -f $pg)
            $recs = @($feed._aRecords | Where-Object { $_._sModelName -eq 'Mod' -and $_._bHasFiles })
            $pas = @(Apply-BrowseFilters $recs)
            $got += $pas
            if ($feed._aMetadata._bIsComplete) { $script:BrowseDone = $true; break }
        }
        $have = @{}
        foreach ($r in $script:RankPool) { $have[[string]$r._idRow] = $true }
        foreach ($r in $got) {
            $id = [string]$r._idRow
            if (-not $have.ContainsKey($id)) { $script:RankPool += $r; $have[$id] = $true }
        }
        if ($sort -eq 'dl') {
            $ids = @($script:RankPool | ForEach-Object { [string]$_._idRow } | Where-Object { -not $script:StatCache.ContainsKey($_) })
            if ($ids.Count -gt 0) {
                $script:BrowseStatus.Text = ('正在统计下载量（{0} 个 mod）…' -f $ids.Count)
                Get-GBStatsBatch $ids
            }
        }
        $script:RankPool = @($script:RankPool | Sort-Object `
            @{Expression = { Get-RankMetric $_ $sort }; Descending = $true}, `
            @{Expression = { [int]$_._nLikeCount }; Descending = $true})
        if ($got.Count -eq 0) { $script:BrowseDone = $true; break }
    }

    # 只追加还没画过的（保持已显示的排行顺序，不重排整屏）
    $shownNow = 0
    $script:BrowseFlow.SuspendLayout()
    try {
    foreach ($r in @($script:RankPool)) {
        if ($script:RankShown.Count -ge $want) { break }
        $id = [string]$r._idRow
        if ($script:RankShown.ContainsKey($id)) { continue }
        if ($sort -eq 'dl' -and $script:StatCache.ContainsKey($id) -and $script:StatCache[$id]) {
            $r | Add-Member -NotePropertyName _zzzDownloads -NotePropertyValue ([int]$script:StatCache[$id].dl) -Force
        }
        Add-BrowseCard $r
        $script:RankShown[$id] = $true
        $shownNow++
    }
    } finally { $script:BrowseFlow.ResumeLayout($true); $script:BrowseFlow.PerformLayout() }

    $n = $script:RankShown.Count
    $pool = @($script:RankPool).Count
    $script:BrowseStatus.Text = ('{0} · 已显示 {1} 个 · 候选池 {2} 个' -f $title, $n, $pool)
    if ($script:BrowseDone -and $n -ge $pool) { $script:BtnMore.Text = '已到底部'; $script:BtnMore.Enabled = $false }
    Write-Log ('{0}: 显示 {1} 个 / 池 {2} 个 / 本次新增 {3}' -f $title, $n, $pool, $shownNow)
}

function Load-BrowsePage([bool]$reset) {
    # 正在加载时再点筛选：记一个待办，等本次结束后自动按新条件重跑，不丢点击
    if ($script:BrowseBusy) { $script:BrowsePendingReset = $true; return }
    $script:BrowseBusy = $true
    $script:BrowseGen++
    $gen = $script:BrowseGen
    try {
        if ($reset) {
            Clear-BrowseCards
            $script:BrowsePage = 1
            $script:BrowseFeedPage = 1
            $script:BrowseIndexPage = 1
            $script:BrowseDone = $false
            $script:LastBrowseRoot = ''
            $script:BrowseCarry = @()
            $script:BtnMore.Enabled = $true
            $script:BtnMore.Text = '加载更多 ↓'
        }
        $sort = Get-ComboValue $script:SortBox $script:SortValues
        if (-not $sort) { $sort = 'default' }
        $search = $script:SearchBox.Text.Trim()
        # 排行榜：接口不支持按下载量/点赞排序，改走"抓候选池 + 本地排序"
        if ($sort -eq 'dl' -or $sort -eq 'like') {
            if ($reset) { $script:BrowsePage = 1 }
            $script:BrowseStatus.Text = '正在整理排行榜…'
            Load-RankBrowse $sort $search $reset
            Start-BrowseImageLoad $gen
            return
        }
        $script:BrowseStatus.Text = '正在加载 GameBanana…'

        # 分区过滤：Subfeed 不支持按分区筛，走 Mod/Index（能一次给 50 条）
        # 角色小类优先（角色皮肤下的子分区），其次是左侧选中的大区分类
        $catId = 0
        $catSel = ''
        if ($script:CatBox) { $catSel = [string](Get-ComboValue $script:CatBox $script:CatValues) }
        if ($catSel -and $catSel -ne '*' -and $script:CatSubIds -and $script:CatSubIds.ContainsKey($catSel)) {
            $catId = [int]$script:CatSubIds[$catSel]
        } elseif ($script:RootCatFilter) {
            $ci = [array]::IndexOf($script:RootCatNames, $script:RootCatFilter)
            if ($ci -ge 0 -and $ci -lt $script:RootCatIds.Count) { $catId = [int]$script:RootCatIds[$ci] }
        }

        $target = 50
        $records = @($script:BrowseCarry)
        $script:BrowseCarry = @()
        $total = -1
        $round = 0
        $seen = @{}
        foreach ($r in $records) { $seen[[string]$r._idRow] = $true }
        while (@($records).Count -lt $target -and $round -lt 10 -and -not $script:BrowseDone) {
            $round++
            $batch = @()
            if ($catId -gt 0) {
                # 分区模式：Mod/Index 一页 50 条，最多两页就够
                $batch = @($script:BrowseIndexPage)
                $script:BrowseIndexPage++
                $feeds = @{}
                $feeds[$batch[0]] = Get-GBIndexPumped $batch[0] $catId 50 '' $script:GBGameId
            } else {
                # 全部模式：Subfeed 固定 15 条/页，直接并发抓 8 页（约 120 条）再筛
                for ($b = 0; $b -lt 8; $b++) { $batch += ($script:BrowseFeedPage + $b) }
                $script:BrowseFeedPage += 8
                $feeds = Get-GBFeedBatch $batch $sort $search
            }
            $gotAny = $false
            foreach ($pgNo in $batch) {
                if (@($records).Count -ge $target) { break }
                $feed = $feeds[$pgNo]
                if (-not $feed) { continue }
                $gotAny = $true
                if ($total -lt 0) { $total = [int]$feed._aMetadata._nRecordCount }
                $raw = @($feed._aRecords)
                $pageMods = @($raw | Where-Object { $_._sModelName -eq 'Mod' -and $_._bHasFiles })
                foreach ($r in @(Apply-BrowseFilters $pageMods)) {
                    $rid = [string]$r._idRow
                    if ($seen.ContainsKey($rid)) { continue }
                    $seen[$rid] = $true
                    $records += $r
                    if (@($records).Count -ge $target) { break }
                }
                if ($feed._aMetadata._bIsComplete -or $raw.Count -eq 0) { $script:BrowseDone = $true; break }
            }
            if (-not $gotAny) { $script:BrowseDone = $true; break }
            if (-not $script:BrowseDone -and @($records).Count -lt $target) {
                $script:BrowseStatus.Text = ('已载入 {0} 个，继续补齐到 {1}…' -f @($records).Count, $target)
            }
        }

        # 单批最多 50 个：多出来的顺延到下一批，不丢
        if (@($records).Count -gt $target) {
            $script:BrowseCarry = @($records[$target..(@($records).Count - 1)])
            $records = @($records[0..($target - 1)])
        }
        if ($script:R18CountLabel) {
            $script:R18CountLabel.Text = ('本页 18+：{0} / {1}' -f @($records | Where-Object { Test-RecordIsR18 $_ }).Count, @($records).Count)
        }

        # 卡片仍按根分类排在一起（同类挨着），但不再插「邦布皮肤／角色皮肤」这种分区标题：
        # 分区靠左侧「mod 分区」和顶部「人物名称」这类筛选，界面上不再出现大横条
        if ($sort -eq 'new') {
            $records = @($records | Sort-Object @{Expression = { [double]$(if ($_._tsDateAdded) { $_._tsDateAdded } else { 0 }) }; Descending = $true})
        } else {
            $records = @($records | Sort-Object @{Expression = { if ($_._aRootCategory -and $_._aRootCategory._sName) { [string]$_._aRootCategory._sName } else { '其他' } }}, @{Expression = { if ($_._aSubCategory -and $_._aSubCategory._sName) { [string]$_._aSubCategory._sName } else { '' } }})
        }
        $script:BrowseFlow.SuspendLayout()
        try {
            foreach ($r in $records) {
                Add-BrowseCard $r
            }
        } finally { $script:BrowseFlow.ResumeLayout($true); $script:BrowseFlow.PerformLayout() }
        Write-Log ('浏览加载成功: 本页 ' + @($records).Count + ' 个 mod，共 ' + $total + ' 个 (cat=' + $catId + ' round=' + $round + ')')
        Set-PageDirty 0
        $script:BrowseStatus.Text = ('第 {0} 批 · 本页 {1} 个 · 共 {2} 个' -f $script:BrowsePage, @($records).Count, $total)
        if (@($records).Count -eq 0) { $script:BrowseDone = $true }
        if ($script:BrowseDone) { $script:BtnMore.Text = '已到底部'; $script:BtnMore.Enabled = $false }
        $script:BrowsePage++
        Start-BrowseImageLoad $gen
        if ($env:ZZZ_PROBE -eq '1' -and -not $script:ProbeDone) {
            $script:ProbeDone = $true
            $script:ProbeTimer = New-Object System.Windows.Forms.Timer
            $script:ProbeTimer.Interval = 7000
            $script:ProbeTimer.Add_Tick({
                try { $script:ProbeTimer.Stop() } catch {}
                try {
                    $f = $script:BrowseFlow
                    $oc = $f.Controls.Count
                    $sw1 = [Diagnostics.Stopwatch]::StartNew()
                    for ($i = 0; $i -lt 8; $i++) { $f.Invalidate($true); $f.Update() }
                    $rep = [int]($sw1.ElapsedMilliseconds / 8)
                    $sw2 = [Diagnostics.Stopwatch]::StartNew()
                    for ($i = 0; $i -lt 20; $i++) {
                        $p0 = -$f.AutoScrollPosition.Y
                        $f.AutoScrollPosition = New-Object System.Drawing.Point(0, ($p0 + 60))
                        $f.Update()
                    }
                    $scr = [int]($sw2.ElapsedMilliseconds / 20)
                    $pg = $script:PageBrowse
                    $sw3 = [Diagnostics.Stopwatch]::StartNew()
                    for ($i = 0; $i -lt 5; $i++) { $pg.Invalidate($true); $pg.Update() }
                    $pgMs = [int]($sw3.ElapsedMilliseconds / 5)
                    $sw4 = [Diagnostics.Stopwatch]::StartNew()
                    for ($i = 0; $i -lt 5; $i++) { $script:AgePanel.Invalidate($true); $script:AgePanel.Update() }
                    $ageMs = [int]($sw4.ElapsedMilliseconds / 5)
                    $sw5 = [Diagnostics.Stopwatch]::StartNew()
                    for ($i = 0; $i -lt 5; $i++) { $script:Form.Invalidate($true); $script:Form.Update() }
                    $formMs = [int]($sw5.ElapsedMilliseconds / 5)
                    $sw6 = [Diagnostics.Stopwatch]::StartNew()
                    for ($i = 0; $i -lt 5; $i++) { $pg.PerformLayout() }
                    $layMs = [int]($sw6.ElapsedMilliseconds / 5)
                    $sw7 = [Diagnostics.Stopwatch]::StartNew()
                    for ($i = 0; $i -lt 5; $i++) { $pg.Invalidate($false); $pg.Update() }
                    $pgBg = [int]($sw7.ElapsedMilliseconds / 5)
                    $sw8 = [Diagnostics.Stopwatch]::StartNew()
                    for ($i = 0; $i -lt 5; $i++) { $f.Invalidate($false); $f.Update() }
                    $flowBg = [int]($sw8.ElapsedMilliseconds / 5)
                    $sw9 = [Diagnostics.Stopwatch]::StartNew()
                    for ($i = 0; $i -lt 5; $i++) { $script:AgePanel.Invalidate($false); $script:AgePanel.Update() }
                    $ageBg = [int]($sw9.ElapsedMilliseconds / 5)
                    Write-Perf ('PROBE controls=' + $oc + ' flowRepaint=' + $rep + 'ms scroll60=' + $scr + 'ms pageRepaint=' + $pgMs + 'ms pageBgOnly=' + $pgBg + 'ms agePanel=' + $ageMs + 'ms ageBgOnly=' + $ageBg + 'ms flowBgOnly=' + $flowBg + 'ms formRepaint=' + $formMs + 'ms performLayout=' + $layMs + 'ms')
                } catch {}
            })
            $script:ProbeTimer.Start()
        }
    } catch {
        $script:BrowseStatus.Text = ('加载失败：' + $_.Exception.Message + '（可点「搜索」或切换筛选重试）')
        Write-Log ('浏览加载失败: ' + $_.Exception.Message + ' @ ' + $_.InvocationInfo.PositionMessage)
    } finally {
        $script:BrowseBusy = $false
        if ($script:BrowsePendingReset) {
            $script:BrowsePendingReset = $false
            try { Load-BrowsePage $true } catch { Write-Log ('待办重载失败: ' + $_.Exception.Message) }
        }
    }
}

function Enrich-CatalogIcons {
    foreach ($c in $script:Catalog) {
        if (-not $c.modId -or $c.icon) { continue }
        $rel = 'icons/gb-' + $c.modId + '.jpg'
        $abs = Join-Path $script:AppDir $rel
        if (Test-Path -LiteralPath $abs) { $c.icon = $rel; continue }
        try {
            $ok = Invoke-GBWithPump {
                param($id, $ua, $outAbs)
                [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]::Tls11
                $pu = ('https://gamebanana.com/apiv11/Mod/{0}/ProfilePage' -f $id)
                $p = $null
                try { $p = Invoke-RestMethod -Uri $pu -UserAgent $ua -TimeoutSec 12 -ErrorAction Stop } catch {}
                if (-not $p) {
                    try {
                        $wc = (New-Object System.Net.WebClient -Property @{ Proxy = [System.Net.WebRequest]::DefaultWebProxy })
                        $wc.Headers.Add('User-Agent', $ua)
                        $p = ($wc.DownloadString($pu) | ConvertFrom-Json)
                    } catch {}
                }
                if (-not $p) { return $false }
                $imgs = @($p._aPreviewMedia._aImages)
                if ($imgs.Count -gt 0) {
                    $url = [string]$imgs[0]._sBaseUrl + '/' + [string]$imgs[0]._sFile
                    $got = $false
                    try { Invoke-WebRequest -Uri $url -OutFile $outAbs -UserAgent $ua -UseBasicParsing -TimeoutSec 20 -ErrorAction Stop; $got = $true } catch {}
                    if (-not $got) {
                        try {
                            $wc2 = (New-Object System.Net.WebClient -Property @{ Proxy = [System.Net.WebRequest]::DefaultWebProxy })
                            $wc2.Headers.Add('User-Agent', $ua)
                            $wc2.DownloadFile($url, $outAbs)
                            $got = $true
                        } catch {}
                    }
                    return $got
                }
                return $false
            } @{ id = [int]$c.modId; ua = $script:UA; outAbs = $abs } 30
            if ($ok -and (Test-Path -LiteralPath $abs)) { $c.icon = $rel; Save-Catalog }
        } catch { Write-Log ('enrich icon fail #' + $c.modId + ': ' + $_.Exception.Message) }
        [System.Windows.Forms.Application]::DoEvents()
    }
    Update-List -NoNotes
    Start-NotesTimer
}

# ----------------------------------------------------------------------------
# 冲突 / 可用性检测（每个 mod 只扫描一次，边扫边泵消息保持界面响应）
# ----------------------------------------------------------------------------
# 扫描结果也要落盘：一套几百个 mod 的 Mods 目录第一次扫要二十多秒，
# 之前只有内存缓存，重启一次等于白扫。键还是"路径+目录修改时间"，
# 目录没变就直接复用上次的结果，只重扫刚装/刚改的那几个。
function Get-ScanCacheFile { return (Join-Path $script:AppDir 'scan-cache.json') }

function Read-ScanCacheDisk {
    if ($null -ne $script:ScanCacheDisk) { return $script:ScanCacheDisk }
    $m = @{}
    try {
        $p = Get-ScanCacheFile
        if (Test-Path -LiteralPath $p) {
            $o = Get-Content -LiteralPath $p -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($k in $o.PSObject.Properties) {
                $st = 0L
                try { $st = [long]$k.Value.s } catch { $st = 0L }
                $m[[string]$k.Name] = @{ s = $st; h = @($k.Value.h); c = [int]$k.Value.c; a = [string]$k.Value.a }
            }
        }
    } catch {}
    $script:ScanCacheDisk = $m
    return $m
}

function Save-ScanCacheDisk {
    if (-not $script:ScanCacheDirty) { return }
    if ($null -eq $script:ScanCacheDisk) { return }
    try {
        $json = $script:ScanCacheDisk | ConvertTo-Json -Depth 6 -Compress
        [IO.File]::WriteAllText((Get-ScanCacheFile), $json, (New-Object System.Text.UTF8Encoding($false)))
        $script:ScanCacheDirty = $false
    } catch {}
}

function Get-ModScanInfo($dirInfo) {
    # 缓存：键用"物理路径（去掉 DISABLED 前缀）"，改名不改内容 → 点启用/禁用后无需重扫磁盘
    if (-not $script:ScanCache) { $script:ScanCache = @{} }
    $baseKey = (Join-Path $dirInfo.Parent.FullName (Get-BaseName $dirInfo.Name)).ToLowerInvariant()
    $stamp = 0L
    try { $stamp = $dirInfo.LastWriteTimeUtc.Ticks } catch {}
    if ($script:ScanCache.ContainsKey($baseKey)) {
        $c = $script:ScanCache[$baseKey]
        if ($c.Stamp -eq $stamp) { return $c.Info }
    } else {
        $sd = Read-ScanCacheDisk
        if ($sd.ContainsKey($baseKey) -and [long]$sd[$baseKey].s -eq $stamp) {
            $h = @{}
            foreach ($x in @($sd[$baseKey].h)) { if ($x) { $h[[string]$x] = $true } }
            $cached = @{ Hashes = $h; ResourceCount = [int]$sd[$baseKey].c; ArchiveName = [string]$sd[$baseKey].a; Texts = @() }
            $script:ScanCache[$baseKey] = @{ Stamp = $stamp; Info = $cached }
            return $cached
        }
    }
    $info = @{ Hashes = @{}; ResourceCount = 0; ArchiveName = ''; Texts = @() }
    # 用 .NET 枚举替代 Get-ChildItem：几千个 .dds 时快一个数量级
    $files = @()
    try {
        $di = New-Object System.IO.DirectoryInfo($dirInfo.FullName)
        $files = @($di.EnumerateFiles('*', [System.IO.SearchOption]::AllDirectories))
    } catch {
        try { $files = @(Get-ChildItem -LiteralPath $dirInfo.FullName -Recurse -File -ErrorAction SilentlyContinue) } catch { $files = @() }
    }
    foreach ($f in $files) {
        $ext = $f.Extension.ToLower()
        if ($ext -match '^\.(dds|ib|vb|buf|bin|ini|hlsl|mp4|wav|png|json)$') { $info.ResourceCount++ }
        if ($ext -match '^\.(dds|ib|vb|buf|bin|hlsl|json|ini)$') {
            if ($f.Name -match '^([0-9a-fA-F]{8,16})([^0-9a-zA-Z]|$)') { $info.Hashes[$Matches[1].ToLower()] = $true }
        }
        if ($ext -eq '.ini' -or $ext -eq '.txt') {
            if ($f.Length -lt 512KB -and $f.Name -notmatch 'readme|说明|help|license' -and $info.Texts.Count -lt 80) {
                $info.Texts += $f
            }
        }
        if ($f.DirectoryName -eq $dirInfo.FullName -and $ext -match '^\.(zip|rar|7z)$' -and -not $info.ArchiveName) {
            $info.ArchiveName = $f.Name
        }
    }
    foreach ($t in $info.Texts) {
        try {
            $c = Get-Content -LiteralPath $t.FullName -Raw -ErrorAction SilentlyContinue
            if (-not $c) { continue }
            foreach ($m in [regex]::Matches($c, '(?m)^[^\r\n;]*[0-9a-fA-F]{12,16}\s*=')) {
                $h = [regex]::Match($m.Value, '([0-9a-fA-F]{12,16})\s*=')
                if ($h.Success) { $info.Hashes[$h.Groups[1].Value.ToLower()] = $true }
            }
            foreach ($m in [regex]::Matches($c, 'Override[0-9a-fA-F]{8,16}')) {
                $h = [regex]::Match($m.Value, '([0-9a-fA-F]{8,16})$')
                if ($h.Success) { $info.Hashes[$h.Groups[1].Value.ToLower()] = $true }
            }
        } catch {}
    }
    $info.Texts = @()
    $script:ScanCache[$baseKey] = @{ Stamp = $stamp; Info = $info }
    try {
        $sd2 = Read-ScanCacheDisk
        $sd2[$baseKey] = @{ s = $stamp; h = @($info.Hashes.Keys); c = [int]$info.ResourceCount; a = [string]$info.ArchiveName }
        $script:ScanCacheDirty = $true
    } catch {}
    return $info
}

function Get-ScanSignature($dirs) {
    $sig = ''
    foreach ($d in $dirs) {
        try { $sig += $d.Name + '|' + $d.LastWriteTimeUtc.Ticks.ToString() + ';' } catch {}
    }
    return $sig
}

function New-NotesMapFromScan($scan) {
    $notes = @{}
    foreach ($name in $scan.Keys) {
        $s = $scan[$name]
        if ($s.ResourceCount -eq 0) { $notes[$name] = '不可用：未检测到模组文件（压缩包未解压？）'; continue }
        if ($s.ArchiveName) { $notes[$name] = '含未解压压缩包：' + $s.ArchiveName }
    }
    $hashToMods = @{}
    $enabledNames = @($scan.Keys | Where-Object { $_ -notmatch '^DISABLED' })
    foreach ($name in $enabledNames) {
        foreach ($h in $scan[$name].Hashes.Keys) {
            if (-not $hashToMods.ContainsKey($h)) { $hashToMods[$h] = @() }
            $hashToMods[$h] += $name
        }
    }
    $conf = @{}
    foreach ($h in $hashToMods.Keys) {
        $mods = @($hashToMods[$h] | Select-Object -Unique)
        if ($mods.Count -gt 1) {
            foreach ($m in $mods) {
                if (-not $conf.ContainsKey($m)) { $conf[$m] = @{} }
                foreach ($o in $mods) { if ($o -ne $m) { $conf[$m][$o] = $true } }
            }
        }
    }
    foreach ($m in $conf.Keys) {
        if (-not $notes.ContainsKey($m)) {
            $others = @($conf[$m].Keys | Sort-Object)
            $notes[$m] = ('与 ' + (($others | Select-Object -First 3) -join '、') + ' 资源重叠')
        }
    }
    return $notes
}

function Get-AllModNotes($dirs) {
    $scan = @{}
    foreach ($d in $dirs) {
        $scan[$d.Name] = Get-ModScanInfo $d
        [System.Windows.Forms.Application]::DoEvents()
    }
    $notes = New-NotesMapFromScan $scan
    try { Save-ScanCacheDisk } catch {}
    return $notes
}

# ----------------------------------------------------------------------------
# 压缩包 / 安装
# ----------------------------------------------------------------------------
function Expand-ArchiveFile([string]$archive, [string]$dest) {
    $ext = [IO.Path]::GetExtension($archive).ToLower()
    $zinfo = Resolve-ZzzSevenZip -Persist
    if ($zinfo) {
        $seven = [string]$zinfo.Path
        $out = & $seven x $archive ("-o" + $dest) -y 2>&1
        if ($LASTEXITCODE -ne 0) {
            throw ('7z 解压失败：' + (($out | Select-Object -Last 5) -join ' '))
        }
        return
    }
    if ($ext -eq '.zip') {
        [System.IO.Compression.ZipFile]::ExtractToDirectory($archive, $dest)
        return
    }
    throw ('需要 7-Zip 才能解压 {0} 格式。已检查程序目录、Program Files、注册表安装信息和 PATH；请安装官方 7-Zip 后重试，或到「更多 → 设置 → 7-Zip 路径」选择 7z.exe（留空会自动检测）。' -f $ext)
}

function Get-ModRoot([string]$dir) {
    $children = @(Get-ChildItem -LiteralPath $dir -Force)
    if ($children.Count -eq 1 -and $children[0].PSIsContainer) { return $children[0].FullName }
    return $dir
}

function Move-ToBackup([string]$path) {
    $bak = Join-Path (Get-ModBackupRoot) (Get-Date -Format 'yyyyMMdd_HHmmss')
    New-Item -ItemType Directory -Path $bak -Force | Out-Null
    Move-Item -LiteralPath $path -Destination (Join-Path $bak (Split-Path -Leaf $path)) -Force
    # 顺手清一次过期备份（通常只有几项，开销可忽略）
    try { $null = Invoke-BackupCleanup } catch { Write-Log ('备份清理异常: ' + $_.Exception.Message) }
}

function Ensure-DestFolder([string]$name) {
    $modsDir = $script:Settings.modsPath
    if (-not (Test-Path -LiteralPath $modsDir)) { New-Item -ItemType Directory -Path $modsDir -Force | Out-Null }
    $dest = Join-Path $modsDir $name
    if (-not (Test-Path -LiteralPath $dest)) {
        # 必须先创建目录：否则压缩包内是散文件时 Copy-Item 会把目标当成文件名
        New-Item -ItemType Directory -Path $dest -Force | Out-Null
        return $dest
    }
    if ($script:SelfTestMode -or $script:SuppressDialogs) { return $dest }
    $r = [System.Windows.Forms.MessageBox]::Show(
        ('Mods 文件夹中已存在「{0}」。' + "
" + '  是 = 覆盖（旧版本移到备份）' + "
" + '  否 = 自动改名安装' + "
" + '  取消 = 中止') -f $name,
        '目标已存在', [System.Windows.Forms.MessageBoxButtons]::YesNoCancel, [System.Windows.Forms.MessageBoxIcon]::Warning)
    switch ($r.ToString()) {
        'Yes' { Move-ToBackup $dest; New-Item -ItemType Directory -Path $dest -Force | Out-Null; return $dest }
        'No' {
            $i = 2
            while ($true) {
                $cand = Join-Path $modsDir ('{0} ({1})' -f $name, $i)
                if (-not (Test-Path -LiteralPath $cand)) { New-Item -ItemType Directory -Path $cand -Force | Out-Null; return $cand }
                $i++
            }
        }
        default { throw '已取消安装' }
    }
}

function Install-ArchiveFile([string]$archive, [string]$modName, [string]$author, [string]$source, [string]$url) {
    $name = Sanitize-Name $modName
    if ([string]::IsNullOrWhiteSpace($name)) { $name = Sanitize-Name ([IO.Path]::GetFileNameWithoutExtension($archive)) }
    $extract = Join-Path (Get-WorkTempDir) ('zzzmod_ext_' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $extract -Force | Out-Null
    try {
        Expand-ArchiveFile $archive $extract
        $root = Get-ModRoot $extract
        $dest = Ensure-DestFolder $name
        Copy-ModTree $root $dest
    } catch {
        Remove-Item -LiteralPath $extract -Recurse -Force -ErrorAction SilentlyContinue
        throw
    }
    Remove-Item -LiteralPath $extract -Recurse -Force -ErrorAction SilentlyContinue
    $meta = @{
        folder      = (Split-Path -Leaf $dest)
        name        = $modName
        author      = if ($author) { $author } else { '未知' }
        authorUrl   = ''
        source      = if ($source) { $source } else { '手动导入' }
        url         = $url
        category    = ''
        desc        = ''
        installedAt = (Get-Date -Format 'yyyy-MM-dd HH:mm')
    }
    Set-CatalogEntry $meta
    Update-List
    Show-InfoBox ('已安装：' + $modName + "
" + '列表里可以看到它的名称、作者与来源。游戏内按 F10 重新加载生效。') '导入完成' 'Information'
}

function New-ProgressForm([string]$text) {
    $f = New-Object System.Windows.Forms.Form
    $f.Text = '请稍候'
    $f.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $f.ControlBox = $false
    $f.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterScreen
    $f.Width = 420; $f.Height = 130
    $f.TopMost = $true
    $f.BackColor = [System.Drawing.Color]::FromArgb(24, 24, 34)
    $lbl = New-Object System.Windows.Forms.Label
    $lbl.Text = $text
    $lbl.ForeColor = [System.Drawing.Color]::White
    $lbl.AutoSize = $false
    $lbl.Dock = [System.Windows.Forms.DockStyle]::Fill
    $lbl.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
    $lbl.Font = New-ZzzFont (9.5)
    $f.Controls.Add($lbl)
    $f.Tag = $lbl
    return $f
}

function Get-DownloadMirrors([string]$Url, [string]$Referer = '', [string]$FileName = '') {
    # 无代理下载线路：GitHub 走公共加速镜像；GameBanana 走官方 CDN 多文件节点。
    # 只返回候选地址，实际是否可用由下载函数逐个尝试。
    if ([string]::IsNullOrWhiteSpace($Url)) { return @() }
    if (-not $script:MirrorCache) { $script:MirrorCache = @{} }
    if ($script:MirrorCache.ContainsKey($Url)) { return @($script:MirrorCache[$Url]) }

    $list = New-Object System.Collections.ArrayList
    $add = {
        param($u)
        if ($u -and -not $list.Contains([string]$u)) { [void]$list.Add([string]$u) }
    }

    if ($Url -match '^https://github\.com/') {
        & $add ('https://ghfast.top/' + $Url)
        & $add ('https://gh-proxy.com/' + $Url)
        & $add ('https://ghproxy.net/' + $Url)
        & $add $Url
    } else {
        & $add $Url
        if ($Url -match '^https://gamebanana\.com/dl/') {
            # GameBanana 的真实文件在 filecache CDN 上；优先直连 CDN，再回退下载跳转页。
            # HEAD 只用于发现 CDN 地址，固定走直连并限时，避免死代理把这里也拖住。
            $prevHeadProxy = [Net.WebRequest]::DefaultWebProxy
            try {
                Set-ZzzDirectNetwork
                $headHeaders = @{}
                if ($Referer) { $headHeaders['Referer'] = $Referer }
                $r = Invoke-WebRequest -Uri $Url -Method Head -MaximumRedirection 10 -UserAgent $script:UA `
                    -Headers $headHeaders -TimeoutSec 6 -UseBasicParsing -ErrorAction Stop
                $final = [string]$r.BaseResponse.RequestMessage.RequestUri
                if ($final -and $final -ne $Url) {
                    [void]$list.Insert(0, $final)
                }
            } catch {
            } finally {
                try { [Net.WebRequest]::DefaultWebProxy = $prevHeadProxy } catch {}
            }
            if ($FileName) {
                $cdn = 'https://files.gamebanana.com/mods/' + [uri]::EscapeDataString($FileName)
                $at = $(if ($list.Count -gt 1) { 1 } else { 0 })
                if (-not $list.Contains($cdn)) { [void]$list.Insert($at, $cdn) }
            }
        }
    }

    $script:MirrorCache[$Url] = @($list)
    return @($list)
}

function Set-ZzzProxyNetwork {
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]::Tls11 } catch {}
    try {
        if (-not $script:ZzzSystemWebProxy) { $script:ZzzSystemWebProxy = [Net.WebRequest]::GetSystemWebProxy() }
        if ($script:ZzzSystemWebProxy) { [Net.WebRequest]::DefaultWebProxy = $script:ZzzSystemWebProxy }
    } catch {}
}

function Set-ZzzDownloadRoute([string]$Route) {
    if ($Route -eq 'proxy') { Set-ZzzProxyNetwork } else { Set-ZzzDirectNetwork }
}

function Measure-ZzzDownloadRoute([string]$Url, [string]$Referer = '', [bool]$UseProxy = $false) {
    # 各拉 256 KB，比较真实吞吐；只探测、不落盘。超时 6 秒，失败返回 0。
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $bytes = 0L
    $req = $null
    $resp = $null
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]::Tls11
        $req = [Net.HttpWebRequest]::Create($Url)
        if ($UseProxy) {
            if (-not $script:ZzzSystemWebProxy) { $script:ZzzSystemWebProxy = [Net.WebRequest]::GetSystemWebProxy() }
            if ($script:ZzzSystemWebProxy) { $req.Proxy = $script:ZzzSystemWebProxy }
        } else {
            $req.Proxy = [Net.GlobalProxySelection]::GetEmptyWebProxy()
        }
        if ($script:UA) { $req.UserAgent = [string]$script:UA }
        if ($Referer) { $req.Referer = $Referer }
        $req.Timeout = 6000
        $req.ReadWriteTimeout = 6000
        $req.AllowAutoRedirect = $true
        $req.KeepAlive = $false
        $req.AddRange(0, 262143)
        $resp = $req.GetResponse()
        $stream = $resp.GetResponseStream()
        $buf = New-Object byte[] 65536
        while ($bytes -lt 262144) {
            $want = [Math]::Min($buf.Length, 262144 - $bytes)
            $n = $stream.Read($buf, 0, $want)
            if ($n -le 0) { break }
            $bytes += $n
        }
        try { $stream.Dispose() } catch {}
        $sw.Stop()
        $bps = 0L
        if ($sw.Elapsed.TotalSeconds -gt 0.05 -and $bytes -gt 0) { $bps = [long]($bytes / $sw.Elapsed.TotalSeconds) }
        return [pscustomobject]@{ ok = ($bytes -gt 0); bps = $bps; ms = [long]$sw.ElapsedMilliseconds; bytes = $bytes; error = '' }
    } catch {
        $sw.Stop()
        return [pscustomobject]@{ ok = $false; bps = 0L; ms = [long]$sw.ElapsedMilliseconds; bytes = $bytes; error = $_.Exception.Message }
    } finally {
        if ($resp) { try { $resp.Dispose() } catch {} }
        if ($req) { try { $req.Abort() } catch {} }
    }
}

function Select-ZzzDownloadRoute([string]$Url, [string]$Referer = '') {
    if (-not $script:RouteCache) { $script:RouteCache = @{} }
    $hostKey = ''
    try { $hostKey = ([uri]$Url).Host } catch { $hostKey = $Url }
    if ($script:RouteCache.ContainsKey($hostKey)) {
        $cached = $script:RouteCache[$hostKey]
        if ($cached -and ((Get-Date) - $cached.at).TotalMinutes -lt 5) { return $cached }
    }
    $direct = Measure-ZzzDownloadRoute $Url $Referer $false
    $proxy = $null
    if (Test-ZzzSystemProxy) { $proxy = Measure-ZzzDownloadRoute $Url $Referer $true }
    $route = 'auto'
    $reason = ''
    if ($direct -and $direct.ok -and $proxy -and $proxy.ok) {
        if ($proxy.bps -gt ($direct.bps * 1.15)) {
            $route = 'proxy'; $reason = '代理更快'
        } else {
            $route = 'direct'; $reason = '直连更快'
        }
    } elseif ($direct -and $direct.ok) {
        $route = 'direct'; $reason = '代理不可用'
    } elseif ($proxy -and $proxy.ok) {
        $route = 'proxy'; $reason = '直连不可用'
    } else {
        $reason = '两条线路探测都失败'
    }
    $pick = [pscustomobject]@{ route = $route; reason = $reason; direct = $direct; proxy = $proxy; at = (Get-Date) }
    $script:RouteCache[$hostKey] = $pick
    $directTxt = $(if ($direct -and $direct.ok) { ('{0:0.0} KB/s' -f ($direct.bps / 1KB)) } else { '失败' })
    $proxyTxt = $(if ($proxy -and $proxy.ok) { ('{0:0.0} KB/s' -f ($proxy.bps / 1KB)) } else { '未测/失败' })
    Write-Log ('下载选路: ' + $hostKey + ' -> ' + $route + ' (' + $reason + ') 直连=' + $directTxt + ' 代理=' + $proxyTxt)
    return $pick
}

function Get-ZzzRemoteFileLength([string]$Url, [string]$Referer = '') {
    $req = $null
    $resp = $null
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]::Tls11
        $req = [Net.HttpWebRequest]::Create($Url)
        $req.Method = 'HEAD'
        $req.Proxy = [Net.WebRequest]::DefaultWebProxy
        if ($script:UA) { $req.UserAgent = [string]$script:UA }
        if ($Referer) { $req.Referer = $Referer }
        $req.Timeout = 8000
        $req.ReadWriteTimeout = 8000
        $req.AllowAutoRedirect = $true
        $resp = $req.GetResponse()
        return [long]$resp.ContentLength
    } catch {
        return 0L
    } finally {
        if ($resp) { try { $resp.Dispose() } catch {} }
        if ($req) { try { $req.Abort() } catch {} }
    }
}

function Download-GBFileSingle([string]$url, [string]$outFile, [string]$referer, $dlForm, [long]$totalBytes = 0, [int]$PctFrom = 5, [int]$PctTo = 50, [int]$IdleTimeoutSec = 30) {
    $script:DownloadCancelled = $false
    $limitBps = 0L
    try { $limitMB = [double]$script:Settings.downloadLimitMBps } catch { $limitMB = 0.0 }
    if ($limitMB -gt 0) { $limitBps = [long]($limitMB * 1048576) }

    if ($totalBytes -le 0) { $totalBytes = Get-ZzzRemoteFileLength $url $referer }

    # 1.4.3：CDN 按连接限速，单连接经常只有 0.1–0.3 MB/s；>=2 MB 即并行。
    # 8–16 路各取 512 KB 分段并行落盘，失败自动回退单连接；限速仍由共享令牌桶统一控制。
    if ($totalBytes -ge 2MB) {
        $workers = 8
        $chunkBytes = 524288
        $rangeTimeout = 60000
        if ($totalBytes -ge 8MB) { $workers = 16 }
        $rangeErr = ''
        $rangeDownloader = $null
        $rangePs = $null
        $rangeHandle = $null
        try {
            $rangeDownloader = New-Object ZzzRangeDownloader
            $rangeDownloader.RateBytesPerSec = $limitBps
            $rangePs = [powershell]::Create()
            $null = $rangePs.AddScript({
                param($dl, $u, $o, $ua, $ref, $total, $workers, $chunkBytes, $timeoutMs)
                $dl.Download($u, $o, $ua, $ref, $total, $workers, $chunkBytes, $timeoutMs)
            }).AddParameters(@{ dl = $rangeDownloader; u = $url; o = $outFile; ua = $script:UA; ref = $referer; total = $totalBytes; workers = $workers; chunkBytes = $chunkBytes; timeoutMs = $rangeTimeout })
            $rangeHandle = $rangePs.BeginInvoke()
            $rangeT0 = Get-Date
            $rangeLastAt = Get-Date
            $rangeLastBytes = 0L
            $rangeSpd = 0L
            while (-not $rangeHandle.IsCompleted) {
                [System.Windows.Forms.Application]::DoEvents()
                Start-Sleep -Milliseconds 120
                if ($script:DownloadCancelled) {
                    $script:DownloadCancelled = $false
                    try { $rangeDownloader.Cancel() } catch {}
                    try { $rangePs.Stop() } catch {}
                    throw '已取消下载'
                }
                if ($script:JobCancelFile -and (Test-Path -LiteralPath $script:JobCancelFile)) {
                    try { $rangeDownloader.Cancel() } catch {}
                    try { $rangePs.Stop() } catch {}
                    throw '已取消下载'
                }
                if (((Get-Date) - $rangeT0).TotalSeconds -gt 1800) {
                    try { $rangeDownloader.Cancel() } catch {}
                    try { $rangePs.Stop() } catch {}
                    throw '下载超时（30 分钟没有完成）'
                }
                if ($dlForm -and $dlForm.Tag) {
                    try { $dlForm.Tag.Text = ('正在下载 … 已用 {0:0} 秒（请勿关闭）' -f ((Get-Date) - $rangeT0).TotalSeconds) } catch {}
                }
                if ($script:JobProgressFile) {
                    try {
                        if (((Get-Date) - $rangeLastAt).TotalMilliseconds -ge 500) {
                            $sz = [long]$rangeDownloader.BytesDownloaded
                            $dt = ((Get-Date) - $rangeLastAt).TotalSeconds
                            if ($dt -gt 0.05 -and $sz -ge $rangeLastBytes) {
                                $inst = [long](($sz - $rangeLastBytes) / $dt)
                                if ($rangeSpd -le 0) { $rangeSpd = $inst } else { $rangeSpd = [long]($rangeSpd * 0.4 + $inst * 0.6) }
                            } elseif ($sz -lt $rangeLastBytes) { $rangeSpd = 0L }
                            $pctNow = [int]($PctFrom + ($PctTo - $PctFrom) * ([Math]::Min(1.0, ($sz / [double]$totalBytes))))
                            Write-JobProgress $pctNow '下载中' $sz $totalBytes $rangeSpd
                            $rangeLastAt = Get-Date
                            $rangeLastBytes = $sz
                        }
                    } catch {}
                }
            }
            try { $rangePs.EndInvoke($rangeHandle) } catch { throw }
            if ($rangePs.Streams.Error.Count -gt 0) { throw [string]$rangePs.Streams.Error[0] }
            if ($rangeDownloader.IsFailed) { throw [string]$rangeDownloader.LastError }
            if ($rangeDownloader.BytesDownloaded -ne $totalBytes) { throw ('分段下载字节数不符: ' + $rangeDownloader.BytesDownloaded + '/' + $totalBytes) }
            $rangeLen = 0L
            try { $rangeLen = (Get-Item -LiteralPath $outFile -ErrorAction SilentlyContinue).Length } catch {}
            if ($rangeLen -ne $totalBytes) { throw ('分段下载长度不符: ' + $rangeLen + '/' + $totalBytes) }
            Write-Log ('下载通道: 并行分段 ' + $workers + ' 线程 x ' + [Math]::Round($chunkBytes / 1KB) + ' KB | ' + $totalBytes + ' B | ' + $url)
            return
        } catch {
            $rangeErr = $_.Exception.Message
            if ($rangeErr -like '*已取消*' -or $rangeErr -like '*cancelled*') { throw '已取消下载' }
            Write-Log ('并行分段失败，回退单连接: ' + $rangeErr)
            try { if ($rangeDownloader) { $rangeDownloader.Cancel() } } catch {}
            try { if ($rangePs) { $rangePs.Stop() } } catch {}
            Remove-Item -LiteralPath $outFile -Force -ErrorAction SilentlyContinue
        } finally {
            try { if ($rangePs) { $rangePs.Dispose() } } catch {}
            try { if ($rangeDownloader) { $rangeDownloader.Dispose() } } catch {}
        }
    }

    # 1.4.2：用户填了 MB/s 限速时，单连接也走同一个 C# 读取循环，逐块按共享令牌桶限速。
    if ($IdleTimeoutSec -gt 0 -or $limitBps -gt 0) {
        $singleDl = $null
        $singlePs = $null
        $singleHandle = $null
        try {
            $singleDl = New-Object ZzzRangeDownloader
            $singleDl.RateBytesPerSec = $limitBps
            $singlePs = [powershell]::Create()
            $null = $singlePs.AddScript({
                param($dl, $u, $o, $ua, $ref, $total, $timeout)
                $dl.DownloadSingle($u, $o, $ua, $ref, $total, $timeout)
            }).AddParameters(@{ dl = $singleDl; u = $url; o = $outFile; ua = $script:UA; ref = $referer; total = $totalBytes; timeout = ([Math]::Max(1000, $IdleTimeoutSec * 1000)) })
            $singleHandle = $singlePs.BeginInvoke()
            $st0 = Get-Date
            $lastAt = Get-Date
            $lastBytes = 0L
            $spd = 0L
            while (-not $singleHandle.IsCompleted) {
                [System.Windows.Forms.Application]::DoEvents()
                Start-Sleep -Milliseconds 120
                if ($script:DownloadCancelled) {
                    $script:DownloadCancelled = $false
                    try { $singleDl.Cancel() } catch {}
                    try { $singlePs.Stop() } catch {}
                    throw '已取消下载'
                }
                if ($script:JobCancelFile -and (Test-Path -LiteralPath $script:JobCancelFile)) {
                    try { $singleDl.Cancel() } catch {}
                    try { $singlePs.Stop() } catch {}
                    throw '已取消下载'
                }
                if (((Get-Date) - $st0).TotalSeconds -gt 1800) {
                    try { $singleDl.Cancel() } catch {}
                    try { $singlePs.Stop() } catch {}
                    throw '下载超时（30 分钟没有完成）'
                }
                if ($dlForm -and $dlForm.Tag) {
                    try { $dlForm.Tag.Text = ('正在下载 … 已用 {0:0} 秒（请勿关闭）' -f ((Get-Date) - $st0).TotalSeconds) } catch {}
                }
                if ($script:JobProgressFile) {
                    try {
                        if (((Get-Date) - $lastAt).TotalMilliseconds -ge 500) {
                            $sz = [long]$singleDl.BytesDownloaded
                            $tot = [long]$singleDl.TotalBytes
                            if ($tot -le 0) { $tot = $totalBytes }
                            $dt = ((Get-Date) - $lastAt).TotalSeconds
                            if ($dt -gt 0.05 -and $sz -ge $lastBytes) {
                                $inst = [long](($sz - $lastBytes) / $dt)
                                if ($spd -le 0) { $spd = $inst } else { $spd = [long]($spd * 0.4 + $inst * 0.6) }
                            } elseif ($sz -lt $lastBytes) { $spd = 0L }
                            $pctNow = -1
                            if ($tot -gt 0) { $pctNow = [int]($PctFrom + ($PctTo - $PctFrom) * ([Math]::Min(1.0, ($sz / [double]$tot)))) }
                            Write-JobProgress $pctNow '下载中' $sz $tot $spd
                            $lastAt = Get-Date
                            $lastBytes = $sz
                        }
                    } catch {}
                }
            }
            try { $singlePs.EndInvoke($singleHandle) } catch { throw }
            if ($singlePs.Streams.Error.Count -gt 0) { throw [string]$singlePs.Streams.Error[0] }
            if ($singleDl.IsFailed) { throw [string]$singleDl.LastError }
            if ($totalBytes -gt 0 -and $singleDl.BytesDownloaded -ne $totalBytes) {
                throw ('单连接下载字节数不符: ' + $singleDl.BytesDownloaded + '/' + $totalBytes)
            }
            $lenNow = 0L
            try { $lenNow = (Get-Item -LiteralPath $outFile -ErrorAction SilentlyContinue).Length } catch {}
            if ($totalBytes -gt 0 -and $lenNow -ne $totalBytes) {
                throw ('单连接下载长度不符: ' + $lenNow + '/' + $totalBytes)
            }
            $rateTxt = $(if ($limitBps -gt 0) { '限速 ' + [Math]::Round($limitBps / 1MB, 2) + ' MB/s' } else { '不限速' })
            Write-Log ('下载通道: 单连接（' + $rateTxt + '，空闲超时 ' + $IdleTimeoutSec + ' 秒） | ' + $url)
            return
        } catch {
            $limitErr = $_.Exception.Message
            try { if ($singleDl) { $singleDl.Cancel() } } catch {}
            try { if ($singlePs) { $singlePs.Stop() } } catch {}
            Remove-Item -LiteralPath $outFile -Force -ErrorAction SilentlyContinue
            if ($limitErr -like '*已取消*' -or $limitErr -like '*cancelled*') { throw '已取消下载' }
            Write-Log ('单连接失败: ' + $limitErr)
            throw
        } finally {
            try { if ($singlePs) { $singlePs.Dispose() } } catch {}
            try { if ($singleDl) { $singleDl.Dispose() } } catch {}
        }
    }

    $ps = [powershell]::Create()
    $null = $ps.AddScript({
        param($u, $o, $ua, $ref)
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]::Tls11
        $e1 = ''; $e2 = ''
        # 1.4.1：WebClient 走流式落盘，实测比 Invoke-WebRequest -OutFile 快一个数量级。
        # 原来先跑 IWR，IWR 虽能成功但只有 0.3–0.6 MB/s，导致 WebClient 兜底永远不执行。
        try {
            $wc = New-Object System.Net.WebClient
            $wc.Proxy = [System.Net.WebRequest]::DefaultWebProxy
            if ($ua) { $wc.Headers.Add('User-Agent', $ua) }
            if ($ref) { $wc.Headers.Add('Referer', $ref) }
            $wc.DownloadFile($u, $o)
            if ((Get-Item -LiteralPath $o -ErrorAction SilentlyContinue).Length -gt 0) { return }
        } catch {
            $e1 = $_.Exception.Message
            Remove-Item -LiteralPath $o -Force -ErrorAction SilentlyContinue
        }
        try {
            Invoke-WebRequest -Uri $u -OutFile $o -UserAgent $ua -Headers @{ Referer = $ref } -MaximumRedirection 10 -TimeoutSec 1800 -UseBasicParsing -ErrorAction Stop
            if ((Get-Item -LiteralPath $o -ErrorAction SilentlyContinue).Length -gt 0) { return }
        } catch {
            $e2 = $_.Exception.Message
            Remove-Item -LiteralPath $o -Force -ErrorAction SilentlyContinue
        }
        $curl = Join-Path $env:SystemRoot 'System32\curl.exe'
        if (-not (Test-Path -LiteralPath $curl)) { $curl = 'curl.exe' }
        $null = Start-Process -FilePath $curl -ArgumentList '-s', '-L', '--noproxy', '*', '--max-time', '1800', '-A', $ua, '-e', $ref, '-o', ('"{0}"' -f $o), ('"{0}"' -f $u) -Wait -WindowStyle Hidden -ErrorAction SilentlyContinue
        if ((Get-Item -LiteralPath $o -ErrorAction SilentlyContinue).Length -gt 0) { return }
        throw ('下载失败 | WebClient: ' + $e1 + ' | PowerShell: ' + $e2 + ' | curl: 无输出')
    }).AddParameters(@{ u = $url; o = $outFile; ua = $script:UA; ref = $referer })
    $h = $ps.BeginInvoke()
    $t0 = Get-Date
    $lastAt = Get-Date
    $lastBytes = 0L
    $spd = 0L
    $lastGrowAt = Get-Date
    $lastGrowBytes = 0L
    $lastSizeCheckAt = Get-Date
    while (-not $h.IsCompleted) {
        [System.Windows.Forms.Application]::DoEvents()
        Start-Sleep -Milliseconds 120
        if ($script:DownloadCancelled) {
            $script:DownloadCancelled = $false
            try { $ps.Stop() } catch {}
            $ps.Dispose()
            throw '已取消下载'
        }
        if ($script:JobCancelFile -and (Test-Path -LiteralPath $script:JobCancelFile)) {
            try { $ps.Stop() } catch {}
            $ps.Dispose()
            throw '已取消下载'
        }
        if (((Get-Date) - $t0).TotalSeconds -gt 1800) {
            try { $ps.Stop() } catch {}
            $ps.Dispose()
            throw '下载超时（30 分钟没有完成）'
        }
        # 空闲超时：WebClient/Invoke-WebRequest/curl 单连接没有内置超时，代理或镜像挂起会无限等待。
        if (((Get-Date) - $lastSizeCheckAt).TotalMilliseconds -ge 250) {
            try {
                $curSize = 0L
                if (Test-Path -LiteralPath $outFile) { $curSize = (Get-Item -LiteralPath $outFile).Length }
                if ($curSize -gt $lastGrowBytes) { $lastGrowBytes = $curSize; $lastGrowAt = Get-Date }
            } catch {}
            $lastSizeCheckAt = Get-Date
        }
        if ($IdleTimeoutSec -gt 0 -and (((Get-Date) - $lastGrowAt).TotalSeconds -ge $IdleTimeoutSec)) {
            try { $ps.Stop() } catch {}
            try { $ps.Dispose() } catch {}
            Remove-Item -LiteralPath $outFile -Force -ErrorAction SilentlyContinue
            throw ('下载超时（' + $IdleTimeoutSec + ' 秒没有收到数据）')
        }
        try {
            if ($dlForm -and $dlForm.Tag) {
                $dlForm.Tag.Text = ('正在下载 … 已用 {0:0} 秒（请勿关闭）' -f ((Get-Date) - $t0).TotalSeconds)
            }
        } catch {}
        # 1.4.1：带上文件总大小，下载阶段显示百分比；速度用最近 0.5 秒的瞬时值平滑。
        if ($script:JobProgressFile) {
            try {
                if (((Get-Date) - $lastAt).TotalMilliseconds -ge 500) {
                    $sz = 0L
                    try { if (Test-Path -LiteralPath $outFile) { $sz = (Get-Item -LiteralPath $outFile).Length } } catch {}
                    $dt = ((Get-Date) - $lastAt).TotalSeconds
                    # 1.4.1：显示“最近 0.5 秒”的实时速度，而不是从 0 开始累计的平均值。
                    # 不设任何上限；用户宽带/代理跑多快就显示多快。轻微平滑，避免文件系统采样跳动。
                    if ($dt -gt 0.05 -and $sz -ge $lastBytes) {
                        $inst = [long](($sz - $lastBytes) / $dt)
                        if ($spd -le 0) { $spd = $inst } else { $spd = [long]($spd * 0.4 + $inst * 0.6) }
                    } elseif ($sz -lt $lastBytes) { $spd = 0L }
                    $pctNow = -1
                    if ($totalBytes -gt 0) {
                        $pctNow = [int]($PctFrom + ($PctTo - $PctFrom) * ([Math]::Min(1.0, ($sz / [double]$totalBytes))))
                    }
                    Write-JobProgress $pctNow '下载中' $sz $totalBytes $spd
                    $lastAt = Get-Date
                    $lastBytes = $sz
                }
            } catch {}
        }
    }
    try { $ps.EndInvoke($h) } catch { $ps.Dispose(); throw }
    if ($ps.Streams.Error.Count -gt 0) {
        $singleErr = [string]$ps.Streams.Error[0]
        $ps.Dispose()
        throw $singleErr
    }
    $ps.Dispose()
}

function Download-GBFile([string]$url, [string]$outFile, [string]$referer, $dlForm, [string]$fileName = '', [long]$totalBytes = 0, [int]$PctFrom = 5, [int]$PctTo = 50) {
    # 1.4.3：先实测直连/代理，谁快用谁；失败自动换另一条。每条线路内部按 CDN / dl 跳转顺序尝试。
    $lastError = '未知错误'
    $prevProxy = [Net.WebRequest]::DefaultWebProxy
    $candidates = @(Get-DownloadMirrors $url $referer $fileName)
    if ($candidates.Count -eq 0) { throw '没有可用下载地址' }
    $pick = $null
    if ($totalBytes -le 0 -or $totalBytes -ge 2MB) {
        $probeUrl = $candidates[0]
        foreach ($c in $candidates) { if ($c -match 'filecache|files\.gamebanana\.com') { $probeUrl = $c; break } }
        try { $pick = Select-ZzzDownloadRoute $probeUrl $referer } catch { Write-Log ('下载选路失败，按直连优先: ' + $_.Exception.Message) }
    }
    $firstRoute = 'auto'
    if ($pick) { $firstRoute = [string]$pick.route }
    $routeOrder = @('direct', 'proxy')
    if ($firstRoute -eq 'proxy') { $routeOrder = @('proxy', 'direct') }
    if (-not (Test-ZzzSystemProxy)) { $routeOrder = @('direct') }
    try {
        foreach ($route in $routeOrder) {
            if ($route -eq 'proxy' -and -not (Test-ZzzSystemProxy)) { continue }
            Set-ZzzDownloadRoute $route
            foreach ($u in $candidates) {
                try {
                    Download-GBFileSingle $u $outFile $referer $dlForm $totalBytes $PctFrom $PctTo
                    if ($route -eq 'proxy') { $script:LastGBRoute = 'proxy' }
                    elseif ($u -match '^https://files\.gamebanana\.com/') { $script:LastGBRoute = 'official-cdn' }
                    else { $script:LastGBRoute = 'direct' }
                    return
                } catch {
                    $lastError = $_.Exception.Message
                    if ($lastError -like '*已取消*') { throw }
                }
            }
            Write-Log ('下载线路 ' + $route + ' 失败，尝试下一条: ' + $lastError)
        }
    } finally {
        try { [Net.WebRequest]::DefaultWebProxy = $prevProxy } catch {}
    }
    throw ('直连、代理及官方 CDN 均失败（已尝试 ' + $candidates.Count + ' 条）：' + $lastError)
}

function Select-GBFile($files) {
    $f = New-Object System.Windows.Forms.Form
    $f.Text = '该 mod 有多个文件，请选择要下载的版本'
    $f.Width = 460; $f.Height = 320
    $f.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $f.TopMost = $true
    $f.BackColor = [System.Drawing.Color]::FromArgb(24, 24, 34)
    $list = New-Object System.Windows.Forms.ListBox
    $list.Dock = [System.Windows.Forms.DockStyle]::Fill
    $list.BackColor = [System.Drawing.Color]::FromArgb(32, 32, 44)
    $list.ForeColor = [System.Drawing.Color]::White
    $list.Font = New-ZzzFont (9.5)
    foreach ($fl in $files) {
        $mb = [Math]::Round([double]$fl._nFilesize / 1MB, 1)
        $list.Items.Add(('{0}   （{1} MB，下载 {2} 次）' -f $fl._sFile, $mb, $fl._nDownloadCount)) | Out-Null
    }
    $list.SelectedIndex = 0
    $panel = New-Object System.Windows.Forms.Panel
    $panel.Dock = [System.Windows.Forms.DockStyle]::Bottom
    $panel.Height = 46
    $btnOk = New-Object System.Windows.Forms.Button
    $btnOk.Text = '确定'; $btnOk.Width = 90; $btnOk.Height = 28
    $btnOk.Left = ($f.Width - 200) / 2 + 4; $btnOk.Top = 9
    $btnOk.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $btnCancel = New-Object System.Windows.Forms.Button
    $btnCancel.Text = '取消'; $btnCancel.Width = 90; $btnCancel.Height = 28
    $btnCancel.Left = $btnOk.Right + 12; $btnCancel.Top = 9
    $btnCancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $panel.Controls.Add($btnOk); $panel.Controls.Add($btnCancel)
    $f.Controls.Add($list); $f.Controls.Add($panel)
    $f.AcceptButton = $btnOk; $f.CancelButton = $btnCancel
    Scale-ZzzDialog $f
    if ($f.ShowDialog($script:Form) -ne [System.Windows.Forms.DialogResult]::OK) { return $null }
    if ($list.SelectedIndex -lt 0) { return $null }
    return $files[$list.SelectedIndex]
}

function Install-FromGameBanana([string]$inputText, [switch]$Auto) {
    if ([string]::IsNullOrWhiteSpace($inputText)) { throw '请先粘贴 GameBanana mod 链接或编号' }
    $id = $null
    if ($inputText -match '^\s*(\d+)\s*$') { $id = [int]$Matches[1] }
    elseif ($inputText -match 'gamebanana\.com/mods/(\d+)') { $id = [int]$Matches[1] }
    elseif ($inputText -match 'gamebanana\.com/(?:apiv11/Mod/)?(\d+)') { $id = [int]$Matches[1] }
    if (-not $id) { throw '无法识别链接。请粘贴类似 https://gamebanana.com/mods/533514 的地址或纯数字编号' }

    $dlForm = New-ProgressForm ('正在读取 mod 信息 #' + $id + ' …')
    $dlForm.Show()
    [System.Windows.Forms.Application]::DoEvents()
    try { $p = Get-GBProfile $id } finally { $dlForm.Close() }
    if (-not $p -or -not $p._sName) { throw ('未获取到 mod 信息（编号 ' + $id + ' 可能不存在或网络异常）') }

    if ($p._aGame -and $p._aGame._idRow -ne $script:GBGameId) {
        $gname = if ($p._aGame._sName) { [string]$p._aGame._sName } else { '未知游戏' }
        if (-not (Confirm-Box ('注意：该 mod 属于《{0}》，不是绝区零的 mod，确定仍要安装？' -f $gname))) { return $false }
    }

    if ($p._bIsObsolete -and -not $Auto) {
        if (-not (Confirm-Box '作者已标记该 mod 失效/停更，游戏更新后可能无法使用。仍要下载？')) { return $false }
    }

    $isR18 = $false
    if ($p._aContentRatings -and $p._aContentRatings.PSObject.Properties.Count -gt 0) { $isR18 = $true }
    if ($isR18 -and -not $Auto) {
        if (-not (Confirm-Box '该 mod 含成人内容（18+）。确定下载？')) { return $false }
    }

    $files = @($p._aFiles)
    if ($files.Count -eq 0) { throw '该 mod 没有可下载的文件' }
    $file = $files[0]
    if ($files.Count -gt 1) {
        $file = Select-GBFile $files
        if (-not $file) { return }
    }

    $sizeMb = [Math]::Round([double]$file._nFilesize / 1MB, 1)
    $author = if ($p._aSubmitter -and $p._aSubmitter._sName) { [string]$p._aSubmitter._sName } else { '未知' }
    $cat = ''
    if ($p._aSuperCategory -and $p._aSuperCategory._sName) { $cat = [string]$p._aSuperCategory._sName }
    if ($p._aCategory -and $p._aCategory._sName) { $cat = $cat + ' / ' + [string]$p._aCategory._sName }
    $msg = ('名称：{0}' + "
" + '作者：{1}' + "
" + '大小：{2} MB' + "
" + '分类：{3}' + "

" + '下载并安装到 Mods 文件夹？') -f $p._sName, $author, $sizeMb, $cat
    if (-not $Auto) {
        if (-not (Confirm-Box $msg '确认下载')) { return $false }
    }

    $name = Sanitize-Name ([string]$p._sName)
    $ext = [IO.Path]::GetExtension([string]$file._sFile)
    if (-not $ext) { $ext = '.zip' }
    $tmp = Join-Path (Get-WorkTempDir) ('zzzmod_' + $id + '_' + [guid]::NewGuid().ToString('N') + $ext)

    $dlForm = New-ProgressForm ('正在下载：' + [string]$p._sName)
    $dlForm.Show()
    [System.Windows.Forms.Application]::DoEvents()
    $dlErr = $null
    try {
        Download-GBFile ([string]$file._sDownloadUrl) $tmp ([string]$p._sProfileUrl) $dlForm ([string]$file._sFile) ([long]$file._nFilesize)
    } catch { $dlErr = $_ } finally { $dlForm.Close() }

    if ($dlErr) {
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        if (Confirm-Box ('自动下载失败：' + $dlErr.Exception.Message + "

" + '是否改用浏览器打开下载页面手动下载？（下载完成后可用「导入压缩包」安装）')) {
            Start-Process ([string]$file._sDownloadUrl)
        }
        return
    }

    if ($file._sMd5Checksum) {
        $actualMd5 = (Get-FileHash -LiteralPath $tmp -Algorithm MD5).Hash.ToLowerInvariant()
        if ($actualMd5 -ne ([string]$file._sMd5Checksum).ToLowerInvariant()) {
            Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
            throw '下载文件 MD5 与 GameBanana 官方记录不一致，已拒绝安装'
        }
    }

    if (Test-IsHtmlFile $tmp) {
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        if (Confirm-Box '下载到的是网页而不是压缩包（可能需要登录或人工验证）。是否用浏览器打开下载页面？') {
            Start-Process ([string]$file._sDownloadUrl)
        }
        return
    }

    $extract = $null
    try {
        $extract = Join-Path (Get-WorkTempDir) ('zzzmod_ext_' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $extract -Force | Out-Null
        Expand-ArchiveFile $tmp $extract
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        $root = Get-ModRoot $extract
        $dest = Ensure-DestFolder $name
        Copy-ModTree $root $dest
        Remove-Item -LiteralPath $extract -Recurse -Force -ErrorAction SilentlyContinue
    } catch {
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        if ($extract) { Remove-Item -LiteralPath $extract -Recurse -Force -ErrorAction SilentlyContinue }
        throw
    }

    $iconRel = Save-GBIcon $p $id
    $meta = @{
        folder      = (Split-Path -Leaf $dest)
        name        = [string]$p._sName
        author      = $author
        authorUrl   = if ($p._aSubmitter -and $p._aSubmitter._sProfileUrl) { [string]$p._aSubmitter._sProfileUrl } else { '' }
        source      = 'GameBanana'
        url         = [string]$p._sProfileUrl
        modId       = [string]$id
        icon        = $iconRel
        category    = $cat
        likes       = $p._nLikeCount
        obsolete    = [bool]$p._bIsObsolete
        r18         = $isR18
        desc        = (Truncate-Text (ConvertFrom-Html ([string]$p._sText)) 2000)
        installedAt = (Get-Date -Format 'yyyy-MM-dd HH:mm')
    }
    Set-CatalogEntry $meta
    Update-List
    Show-InfoBox ('安装完成：' + $p._sName + "
" + '列表里已能看到它的名称、作者与来源（GameBanana 页面）。游戏内按 F10 重新加载生效。') '下载完成' 'Information'
    return $true
}

function Extract-InnerArchives($dirInfo) {
    $archives = @(Get-ChildItem -LiteralPath $dirInfo.FullName -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -match '^\.(zip|rar|7z)$' })
    if ($archives.Count -eq 0) { Show-InfoBox '该 mod 文件夹内没有压缩包。' '提示' 'Information'; return }
    if (-not (Confirm-Box ('找到 {0} 个压缩包，解压到该 mod 文件夹内（同名文件覆盖）？' -f $archives.Count))) { return }
    foreach ($a in $archives) { Expand-ArchiveFile $a.FullName $dirInfo.FullName }
    Update-List
    Show-InfoBox ('已解压 {0} 个压缩包。请在游戏内按 F10 重新加载。' -f $archives.Count) '完成' 'Information'
}

# ----------------------------------------------------------------------------
# 界面构建
# ----------------------------------------------------------------------------
$script:C_BG     = [System.Drawing.Color]::FromArgb(10, 10, 12)
$script:C_PANEL  = [System.Drawing.Color]::FromArgb(16, 16, 19)
$script:C_INPUT  = [System.Drawing.Color]::FromArgb(26, 26, 31)
$script:C_FG     = [System.Drawing.Color]::FromArgb(255, 255, 255)
$script:C_DIM    = [System.Drawing.Color]::FromArgb(140, 144, 152)
$script:C_ACCENT = [System.Drawing.Color]::FromArgb(243, 227, 0)
$script:C_BTN    = [System.Drawing.Color]::FromArgb(23, 23, 27)
$script:C_LINE   = [System.Drawing.Color]::FromArgb(44, 44, 52)
$script:C_HOVER  = [System.Drawing.Color]::FromArgb(36, 36, 42)
$script:C_INK    = [System.Drawing.Color]::FromArgb(10, 10, 12)

# 按文字实测宽度算按钮宽，避免出现「打开Mods文…」这种被截断的字
function Get-BtnWidth([string]$text, [int]$min = 76, [int]$pad = 34) {
    try {
        $f = New-ZzzFont (9) -Heavy
        $sz = [System.Windows.Forms.TextRenderer]::MeasureText($text, $f)
        $f.Dispose()
        return [int][Math]::Max($min, $sz.Width + $pad)
    } catch { return $min }
}

function New-FlatButton([string]$text, [int]$w = 0, [switch]$Primary) {
    if ('ZzzButton' -as [type]) {
        $b = New-Object ZzzButton
    } else {
        $b = New-Object System.Windows.Forms.Button
        $b.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
        $b.BackColor = $script:C_BTN
        $b.ForeColor = $script:C_FG
        $b.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(110, 255, 210, 30)
        $b.Font = New-ZzzFont (9) -Heavy
    }
    $b.Text = $text
    $b.Height = 30
    if ($w -le 0) { $w = Get-BtnWidth $text }
    $b.Width = $w
    if ($Primary -and ('ZzzButton' -as [type])) { $b.Primary = $true }
    return $b
}

# 下拉框边框自绘：原生 Flat 下拉框会画一圈浅灰边，用 1px 面板盖成深灰
function New-ComboFrame($cmb, $parent) {
    $h = $cmb.Height
    $w = $cmb.Width
    $defs = @(
        @($cmb.Left, $cmb.Top, $w, 1),
        @($cmb.Left, ($cmb.Top + $h - 1), $w, 1),
        @($cmb.Left, $cmb.Top, 1, $h),
        @(($cmb.Left + $w - 1), $cmb.Top, 1, $h)
    )
    foreach ($d in $defs) {
        $pl = New-Object System.Windows.Forms.Panel
        $pl.Left = [int]$d[0]; $pl.Top = [int]$d[1]; $pl.Width = [int]$d[2]; $pl.Height = [int]$d[3]
        $pl.BackColor = $script:C_LINE
        $parent.Controls.Add($pl)
        $pl.BringToFront()
    }
}

# 下拉框右侧箭头自绘：原生 Flat 下拉箭头在暗底上是一块浅灰，和整套风格不搭
function New-ComboArrow($cmb, $parent) {
    $p = New-Object System.Windows.Forms.Panel
    $p.Width = 24
    $p.Height = [Math]::Max(10, $cmb.Height - 2)
    $p.Left = $cmb.Left + $cmb.Width - $p.Width - 1
    $p.Top = $cmb.Top + 1
    $p.BackColor = $script:C_INPUT
    $p.Cursor = [System.Windows.Forms.Cursors]::Hand
    $p.Tag = $cmb
    $p.Add_Paint({
        $g = $_.Graphics
        $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $br = New-Object System.Drawing.SolidBrush($script:C_INPUT)
        $g.FillRectangle($br, $this.ClientRectangle)
        $br.Dispose()
        $pen = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(60, 60, 72), 1)
        $g.DrawLine($pen, 0, 4, 0, ($this.Height - 5))
        $pen.Dispose()
        $cx = [int]($this.Width / 2) + 1
        $cy = [int]($this.Height / 2)
        $pts = New-Object 'System.Drawing.Point[]' 3
        $pts[0] = New-Object System.Drawing.Point(($cx - 4), ($cy - 2))
        $pts[1] = New-Object System.Drawing.Point(($cx + 4), ($cy - 2))
        $pts[2] = New-Object System.Drawing.Point($cx, ($cy + 3))
        $b2 = New-Object System.Drawing.SolidBrush($script:C_ACCENT)
        $g.FillPolygon($b2, $pts)
        $b2.Dispose()
    })
    $p.Add_Click({
        $c = $this.Tag
        if (-not $c) { return }
        try { [ZzzWin32]::SendMessage($c.Handle, 0x014F, [IntPtr]1, [IntPtr]::Zero) | Out-Null } catch {}
    })
    $parent.Controls.Add($p)
    $p.BringToFront()
    return $p
}

# 分隔线（工具栏分组用）
function New-ToolSeparator {
    $sep = New-Object System.Windows.Forms.Panel
    $sep.Width = 1
    $sep.Height = 18
    $sep.BackColor = $script:C_LINE
    $sep.Margin = New-Object System.Windows.Forms.Padding(9, 6, 9, 6)
    return $sep
}

function Update-List([switch]$NoNotes, [switch]$Force) {
    if (-not $script:ListView) { return }
    $swAll = [Diagnostics.Stopwatch]::StartNew()
    $thumbMs = 0
    $script:PerfIconMs = 0
    $script:PerfDecodeMs = 0
    $script:Populating = $true
    $lv = $script:ListView
    try {
        # 内容没变就什么都不做：切页、点刷新、重复刷新都不该再“重建整张表”
        $dirsPre = @(Get-InstalledMods)
        $sigPre = ''
        foreach ($d in $dirsPre) { try { $sigPre += $d.Name + '@' + $d.LastWriteTimeUtc.Ticks + ';' } catch {} }
        try { $sigPre += 'C' + (Get-Item -LiteralPath (Join-Path $script:AppDir 'mods-catalog.json') -Force).LastWriteTimeUtc.Ticks } catch {}
        if (-not $Force -and $sigPre -eq $script:LastListSig -and $lv.Items.Count -eq $dirsPre.Count) {
            $script:Populating = $false
            Update-StatusCount
            Write-Perf 'Update-List skipped(内容未变，不重建列表)'
            return
        }
        $script:LastListSig = $sigPre
    } catch {}

    # 重建前记下滚动位置与选中行，重建后原样还原，避免列表“跳回顶部/清空重画”的观感
    $keepTop = -1
    $keepSel = @()
    try {
        if ($lv.TopItem) { $keepTop = $lv.TopItem.Index }
        foreach ($i in $lv.SelectedIndices) { $keepSel += [int]$i }
    } catch {}

    # 整表重填期间暂停重绘（BeginUpdate/EndUpdate 成对使用，结束时再统一重画，
    # 只画一次；注意不能在循环里 DoEvents，否则每加一行都要重画整个可见区）
    try { $lv.BeginUpdate() } catch {}
    try {
        $lv.SmallImageList = $null
        $lv.LargeImageList = $null
        if ($script:ImageList) {
            foreach ($img in $script:ImageList.Images) { try { $img.Dispose() } catch {} }
            try { $script:ImageList.Dispose() } catch {}
            $script:ImageList = $null
        }
        $lv.Items.Clear()
        # 列表被清空/重填时先整片擦一次：屏幕层已屏蔽背景擦除，行数变少会留下旧行残影
        if ($lv.PSObject.Methods['HardClear']) { try { $lv.HardClear() } catch {} }
        $imgList = New-Object System.Windows.Forms.ImageList
        $imgList.ImageSize = New-Object System.Drawing.Size((Z 44), (Z 44))
        $imgList.ColorDepth = [System.Windows.Forms.ColorDepth]::Depth32Bit
        # 必须在建 item 之前挂上 SmallImageList：等到加完 item 再赋值，ListView 会把
        # 每个 item 的 ImageIndex 重置成 -1，缩略图列就永远是空的（这就是那一列一直空着的真正原因）
        $lv.SmallImageList = $imgList

        $swp = [Diagnostics.Stopwatch]::StartNew()
        $dirs = @(Get-InstalledMods)
        $msDirs = $swp.ElapsedMilliseconds
        $sig = Get-ScanSignature $dirs
        $msSig = $swp.ElapsedMilliseconds - $msDirs
        if ($NoNotes) {
            # 首屏不等冲突扫描（十几万文件要 1~2 秒），先出列表，稍后由定时器补算
            $script:NotesPending = $true
        } elseif ($script:LastScanSig -eq $sig -and $null -ne $script:ConflictMap) {
            $script:NotesPending = $false
        } else {
            # 只读磁盘缓存；读不到就挂起，交给分片扫描，绝不在主线程“一把梭”
            $c = Read-NotesCache $sig
            if ($null -ne $c) {
                $script:ConflictMap = $c
                $script:LastScanSig = $sig
                $script:NotesPending = $false
            } else {
                $script:NotesPending = $true
            }
        }
        $msNotes = $swp.ElapsedMilliseconds - $msDirs - $msSig
        $swItems = [Diagnostics.Stopwatch]::StartNew()
        # 缩略图改成“先占位、后台补”：列表立刻出来，封面在 1 秒内自己长上去，
        # 不再为了 17 张 44px 图把首屏卡住 140ms
        $script:ThumbEpoch = [int]$script:ThumbEpoch + 1
        $script:ThumbQueue = New-Object System.Collections.ArrayList
        $n = $dirs.Count
        $names = New-Object 'string[]' $n
        $authors = New-Object 'string[]' $n
        $sources = New-Object 'string[]' $n
        $stat = New-Object 'string[]' $n
        $notes = New-Object 'string[]' $n
        $checks = New-Object 'bool[]' $n
        $dirObjs = New-Object 'object[]' $n
        $metas = New-Object 'object[]' $n
        $bases = New-Object 'string[]' $n
        $cm = $script:ConflictMap
        for ($i = 0; $i -lt $n; $i++) {
            $d = $dirs[$i]
            $on = [bool](Get-ModEnabled $d)
            $meta = Resolve-ModMeta $d.Name
            $note = ''
            if ($cm) {
                if ($cm.ContainsKey($d.Name)) { $note = $cm[$d.Name] }
                elseif ($cm.ContainsKey((Get-BaseName $d.Name))) { $note = $cm[(Get-BaseName $d.Name)] }
            }
            if (-not $note -and $meta.obsolete) { $note = '作者标记已失效' }
            $names[$i] = if ($meta.name) { [string]$meta.name } else { $d.Name }
            $authors[$i] = [string]$meta.author
            $sources[$i] = [string]$meta.source
            $stat[$i] = if ($on) { '已启用' } else { '已禁用' }
            $notes[$i] = $note
            $checks[$i] = $on
            $dirObjs[$i] = $d
            $metas[$i] = $meta
            $bases[$i] = Get-BaseName $d.Name
        }
        # 建行搬到 C#：17 行从 250ms 降到个位数；300 个 mod 也不再是三四秒
        [ZzzListBuilder]::AddRows($lv, $names, $authors, $sources, $stat, $notes, $checks, $dirObjs, $metas, $bases, $script:C_DIM)
        $script:ImageList = $imgList
        # 缩略图先空着，由后台队列逐张解码后填进来
        for ($i = 0; $i -lt $n; $i++) {
            $null = $script:ThumbQueue.Add(@{ Dir = $dirObjs[$i]; Meta = $metas[$i]; On = $checks[$i]; Item = $lv.Items[$i]; Epoch = [int]$script:ThumbEpoch })
        }
        $script:InfoModItem = $null
        $script:PreviewBox.Image = $null
        Update-StatusCount
        Write-Perf ('Update-List items=' + $dirs.Count + ' total=' + $swAll.ElapsedMilliseconds + 'ms thumb=' + $thumbMs + 'ms ico=' + $script:PerfIconMs + 'ms decode=' + $script:PerfDecodeMs + 'ms dirs=' + $msDirs + 'ms sig=' + $msSig + 'ms notes=' + $msNotes + 'ms rows=' + $swItems.ElapsedMilliseconds + 'ms')
        Set-PageDirty 1
    } finally {
        $script:Populating = $false
        try { $lv.EndUpdate() } catch {}
        # 还原滚动位置与选中行
        try {
            if ($keepSel.Count -gt 0) {
                try { $lv.BeginUpdate() } catch {}
                try {
                    foreach ($it in $lv.Items) { if ($it.Selected) { $it.Selected = $false } }
                    foreach ($idx in $keepSel) { if ($idx -ge 0 -and $idx -lt $lv.Items.Count) { $lv.Items[$idx].Selected = $true } }
                } finally { try { $lv.EndUpdate() } catch {} }
            }
            if ($keepTop -ge 0 -and $keepTop -lt $lv.Items.Count) { try { $lv.TopItem = $lv.Items[$keepTop] } catch {} }
        } catch {}
        try { $lv.Invalidate($true) } catch {}
        # 封面路径缓存攒够一轮再落盘一次，不在循环里写文件
        try { Save-IconPathCache } catch {}
        # 列表已经上屏，剩下的缩略图交给定时器慢慢补
        try { Start-ThumbTimer } catch {}
        # 备注缓存没命中就先起分片扫描（不在主线程算；窗口还没显示时留给 Show-Panel）
        if ($script:NotesPending -and $script:Form -and $script:Form.Visible) { try { Start-NotesTimer } catch {} }
    }
}

function Update-StatusCount {
    $on = 0; $conf = 0
    foreach ($i in $script:ListView.Items) {
        if ($i.Checked) { $on++ }
        if ($i.Tag.Note) { $conf++ }
    }
    $txt = ('已启用 {0} / {1} 个 mod' -f $on, $script:ListView.Items.Count)
    if ($conf -gt 0) { $txt += ('    ·    ⚠ 冲突/问题 {0} 个（红色）' -f $conf) }
    $script:StatusLabel.Text = $txt
}

# 重新检测冲突并原位更新列表颜色/备注（勾选开关 mod 后调用，冲突自动消除）
# 冲突备注落盘缓存：签名（各 mod 目录名+修改时间）没变就直接读上次的结果，
# 省掉每次启动都把十几万文件重扫一遍（那是启动后最明显的一次"卡"）
function Get-NotesCachePath { return (Join-Path $script:AppDir 'notes-cache.json') }

function Read-NotesCache([string]$sig) {
    try {
        if (-not $sig) { return $null }
        $p = Get-NotesCachePath
        if (-not (Test-Path -LiteralPath $p)) { return $null }
        $o = Get-Content -LiteralPath $p -Raw -Encoding UTF8 | ConvertFrom-Json
        if ([string]$o.sig -ne $sig) { return $null }
        $m = @{}
        foreach ($k in $o.notes.PSObject.Properties) { $m[$k.Name] = [string]$k.Value }
        return $m
    } catch { return $null }
}

function Save-NotesCache([string]$sig, $map) {
    try {
        $o = @{ sig = $sig; notes = @{} }
        foreach ($k in @($map.Keys)) { $o.notes[$k] = [string]$map[$k] }
        $json = $o | ConvertTo-Json -Depth 4 -Compress
        [IO.File]::WriteAllText((Get-NotesCachePath), $json, (New-Object System.Text.UTF8Encoding($false)))
    } catch {}
}

function Get-ModNotesCached($dirs, [string]$sig) {
    $c = Read-NotesCache $sig
    if ($null -ne $c) { return $c }
    $m = Get-AllModNotes $dirs
    Save-NotesCache $sig $m
    return $m
}

function Apply-NotesToRows {
    $script:NotesChangedRows = 0
    foreach ($item in $script:ListView.Items) {
        $d = $item.Tag.Dir
        $note = ''
        if ($script:ConflictMap.ContainsKey($d.Name)) { $note = $script:ConflictMap[$d.Name] }
        elseif ($script:ConflictMap.ContainsKey((Get-BaseName $d.Name))) { $note = $script:ConflictMap[(Get-BaseName $d.Name)] }
        if (-not $note -and $item.Tag.Meta.obsolete) { $note = '作者标记已失效' }
        $color = if ($note) { [System.Drawing.Color]::FromArgb(255, 92, 92) }
                 elseif ($item.Checked) { $script:C_FG }
                 else { $script:C_DIM }
        # 只在真正有变化时才改控件：无条件重写每一行的文字/颜色会让整张表都重画（就是看到的“闪一下”）
        $changed = $false
        if ([string]$item.Tag.Note -ne $note) { $item.Tag.Note = $note; $changed = $true }
        if ([string]$item.SubItems[4].Text -ne $note) { $item.SubItems[4].Text = $note }
        if ($item.ForeColor -ne $color) { $item.ForeColor = $color; $changed = $true }
        if ([string]$item.ToolTipText -ne $note) { $item.ToolTipText = $note }
        if ($changed) {
            $script:NotesChangedRows = [int]$script:NotesChangedRows + 1
            try { $script:ListView.Invalidate($item.Bounds) } catch {}
        }
    }
    Update-StatusCount
}

function Refresh-NotesInPlace {
    $swR = [Diagnostics.Stopwatch]::StartNew()
    $dirs = @(Get-InstalledMods)
    $sig = Get-ScanSignature $dirs
    # 后台分片扫描还没跑完时别在主线程再算一遍（那一下就是 7 秒的假死）
    if ($script:NotesScanState -and $script:NotesScanState.Running) { return }
    if ($sig -ne $script:LastScanSig -or $null -eq $script:ConflictMap) {
        $script:ConflictMap = Get-ModNotesCached $dirs $sig
        $script:LastScanSig = $sig
    }
    Apply-NotesToRows
    Write-Perf ('Refresh-Notes total=' + $swR.ElapsedMilliseconds + 'ms changedRows=' + [int]$script:NotesChangedRows)
}

function Show-InfoPanel($item) {
    if (-not $item) { return }
    $script:InfoModItem = $item
    $meta = $item.Tag.Meta
    $script:InfoName.Text = $item.Text
    $script:InfoAuthor.Text = '作者：' + [string]$meta.author
    if ($meta.authorUrl) {
        $script:CurrentAuthorUrl = [string]$meta.authorUrl
        $script:InfoAuthorLink.Text = '作者主页（点击打开）'
        $script:InfoAuthorLink.Enabled = $true
    } else {
        $script:CurrentAuthorUrl = $null
        $script:InfoAuthorLink.Text = ''
        $script:InfoAuthorLink.Enabled = $false
    }
    if ($meta.url) {
        $script:CurrentUrl = [string]$meta.url
        $script:InfoSource.Text = ('来源：{0} · 点击打开 mod 页面' -f [string]$meta.source)
        $script:InfoSource.Enabled = $true
    } else {
        $script:CurrentUrl = $null
        $script:InfoSource.Text = ('来源：{0}（右键 mod → 编辑信息 可补全）' -f [string]$meta.source)
        $script:InfoSource.Enabled = $false
    }
    $extra = ''
    if ($meta.likes) { $extra += ' · ♥ ' + [string]$meta.likes }
    if ($meta.r18) { $extra += ' · 🔞 18+' }
    if ($meta.installedAt) { $extra += ' · 安装于 ' + [string]$meta.installedAt }
    $script:InfoCat.Text = ('分类：{0}{1}' -f [string]$meta.category, $extra)
    $desc = if ($meta.desc) { [string]$meta.desc } else { '（无说明）' }
    if ($item.Tag.Note) { $desc = ('⚠ ' + [string]$item.Tag.Note + "

" + $desc) }
    $script:InfoDesc.Text = $desc
    $p = Get-ModIconPath $meta $item.Tag.Dir.FullName
    if ($p) {
        try {
            $img = [System.Drawing.Image]::FromFile($p)
            if ($script:CurrentPreview) { try { $script:CurrentPreview.Dispose() } catch {} }
            $script:CurrentPreview = $img
            $script:PreviewBox.Image = $img
            return
        } catch {}
    }
    if ($script:CurrentPreview) { try { $script:CurrentPreview.Dispose() } catch {}; $script:CurrentPreview = $null }
    $script:PreviewBox.Image = $null
}

function Toggle-Panel {
    if ($script:Form.Visible) {
        $script:Form.Hide()
        Focus-GameWindow
    } else {
        Show-Panel
    }
}

function Apply-DarkTitle {
    try {
        if (-not $script:Form) { return }
        $h = $script:Form.Handle
        if ($h -eq [IntPtr]::Zero) { return }
        if ('ZzzTitle' -as [type]) {
            try { [ZzzTitle]::SetDark($h, 20) | Out-Null } catch {}
            try { [ZzzTitle]::SetDark($h, 19) | Out-Null } catch {}
            # 绝区零配色：标题栏近黑，窗口外框暗黄
            try { [ZzzTitle]::SetCaptionColor($h, [System.Drawing.Color]::FromArgb(30, 30, 28)) | Out-Null } catch {}
            try { [ZzzTitle]::SetBorderColor($h, [System.Drawing.Color]::FromArgb(96, 90, 0)) | Out-Null } catch {}
        }
    } catch {}
}

function Start-ThumbTimer {
    # 缩略图后台补：每 50ms 只干 30ms，一次最多解两张，绝不跟滚动/点击抢主线程
    if (-not $script:ThumbQueue -or $script:ThumbQueue.Count -eq 0) { return }
    if ($script:ThumbTimer) { return }
    try {
        $script:ThumbTimer = New-Object System.Windows.Forms.Timer
        $script:ThumbTimer.Interval = 50
        $script:ThumbTimer.Add_Tick({
            try {
                $sw = [Diagnostics.Stopwatch]::StartNew()
                $done = 0
                while ($script:ThumbQueue.Count -gt 0 -and $sw.ElapsedMilliseconds -lt 30) {
                    $q = $script:ThumbQueue[0]
                    $script:ThumbQueue.RemoveAt(0)
                    if ([int]$q.Epoch -ne [int]$script:ThumbEpoch) { continue }
                    try {
                        $t = Get-ModThumbnail $q.Dir $q.Meta $q.On
                        if ($t -and $script:ImageList) {
                            $null = $script:ImageList.Images.Add($t)
                            $q.Item.ImageIndex = [int]$script:ImageList.Images.Count - 1
                            try { $script:ListView.Invalidate($q.Item.Bounds) } catch {}
                            $done++
                        }
                    } catch {}
                }
                if ($script:ThumbQueue.Count -eq 0) {
                    try { $script:ThumbTimer.Stop(); $script:ThumbTimer = $null } catch {}
                    Write-Perf ('缩略图异步补完 +' + $done + ' 张')
                }
            } catch {
                try { $script:ThumbTimer.Stop(); $script:ThumbTimer = $null } catch {}
                Write-Log ('缩略图后台补失败：' + $_.Exception.Message)
            }
        })
        $script:ThumbTimer.Start()
    } catch { Write-Log ('启动缩略图定时器失败：' + $_.Exception.Message) }
}

function Start-NotesTimer {
    # 冲突备注后台补算：只在窗口已经显示、且确实还没算过时启动一次。
    # 冷启动原本是“一把梭”7 秒（Get-AllModNotes 递归扫十几万文件），现在改成 40ms 一帧、
    # 每帧最多干 35ms、按 mod 目录切片，列表照样能点能滚，红色备注一格格补出来。
    if (-not $script:NotesPending) { return }
    if ($script:NotesTimer) { return }
    try {
        $dirs = @(Get-InstalledMods)
        $sig = Get-ScanSignature $dirs
        # 缓存命中（文件签名没变）就一次算完，通常几十毫秒
        $cached = Read-NotesCache $sig
        if ($null -ne $cached) {
            $script:ConflictMap = $cached
            $script:LastScanSig = $sig
            $script:NotesPending = $false
            try { Apply-NotesToRows } catch {}
            Write-Perf ('Notes(缓存命中) total=' + $dirs.Count + '个mod，无需扫描')
            return
        }
        $script:NotesScanState = @{
            Dirs = $dirs; Index = 0; Scan = @{}; Sig = $sig; Running = $true
            Sw = [Diagnostics.Stopwatch]::StartNew()
        }
        try { $script:StatusLabel.Text = ('正在检测 mod 冲突… 0/{0}（列表可以照常操作）' -f $dirs.Count) } catch {}
        $script:NotesTimer = New-Object System.Windows.Forms.Timer
        $script:NotesTimer.Interval = 60
        $script:NotesTimer.Add_Tick({
            $st = $script:NotesScanState
            if (-not $st -or -not $st.Running) { try { $script:NotesTimer.Stop(); $script:NotesTimer = $null } catch {}; return }
            try {
                $budget = [Diagnostics.Stopwatch]::StartNew()
                while ($st.Index -lt $st.Dirs.Count -and $budget.ElapsedMilliseconds -lt 25) {
                    $d = $st.Dirs[$st.Index]
                    $st.Scan[$d.Name] = Get-ModScanInfo $d
                    $st.Index = [int]$st.Index + 1
                }
                if ($st.Index -ge $st.Dirs.Count) {
                    $st.Running = $false
                    try { $script:NotesTimer.Stop(); $script:NotesTimer = $null } catch {}
                    $m = New-NotesMapFromScan $st.Scan
                    try { Save-ScanCacheDisk } catch {}
                    try { Save-NotesCache $st.Sig $m } catch {}
                    $script:ConflictMap = $m
                    $script:LastScanSig = $st.Sig
                    Apply-NotesToRows
                    $script:NotesPending = $false
                    Write-Perf ('Notes分片扫描 total=' + $st.Sw.ElapsedMilliseconds + 'ms（每帧≤35ms）')
                } else {
                    try { $script:StatusLabel.Text = ('正在检测 mod 冲突… {0}/{1}（列表可以照常操作）' -f $st.Index, $st.Dirs.Count) } catch {}
                }
            } catch {
                $st.Running = $false
                try { $script:NotesTimer.Stop(); $script:NotesTimer = $null } catch {}
                Write-Log ('分片扫描失败：' + $_.Exception.Message)
            }
        })
        $script:NotesTimer.Start()
    } catch { Write-Log ('启动备注定时器失败：' + $_.Exception.Message) }
}

function Show-Panel {
    $script:Form.Show()
    try { Apply-DarkTitle } catch {}
    $script:Form.BringToFront()
    $script:Form.Activate()
    Update-List -NoNotes   # 先显示再刷新，保证热键呼出即时响应
    Start-NotesTimer
}

function Show-ZzzIntro {
    # 开场视频已经在自己的线程上播完了，这里只负责"掀幕布"：
    # 主窗体此刻已经显示并画好，淡出才是往真实界面上化开，而不是先露半张再补齐
    if (-not ('ZzzVideoIntro' -as [type])) { return }
    try {
        $swI = [Diagnostics.Stopwatch]::StartNew()
        [ZzzVideoIntro]::Reveal()
        $ok = [ZzzVideoIntro]::WaitClosed(6000)
        Write-Perf ('Intro 淡出 closed=' + $ok + ' ' + $swI.ElapsedMilliseconds + 'ms')
    } catch { Write-Log ('开场收尾失败: ' + $_.Exception.Message) }
}

function Focus-GameWindow {
    try {
        $p = Get-Process -Name 'ZenlessZoneZero' -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 } | Select-Object -First 1
        if ($p) { [ZzzWin32]::SetForegroundWindow($p.MainWindowHandle) | Out-Null }
    } catch {}
}

function Get-ExplorerLocations {
    try {
        $sh = New-Object -ComObject Shell.Application
        return @($sh.Windows() | ForEach-Object { [uri]::UnescapeDataString([string]$_.LocationURL) })
    } catch { return @() }
}

function Test-FolderWindowOpen([string]$path) {
    $expected = 'file:///' + ($path -replace '\\', '/')
    foreach ($loc in @(Get-ExplorerLocations)) {
        if ($loc -eq $expected -or $loc -eq ($expected + '/')) { return $true }
    }
    return $false
}

function Focus-FolderWindow([string]$path) {
    if (-not $script:HelpersReady) { return }
    $expected = 'file:///' + ($path -replace '\\', '/')
    try {
        $sh = New-Object -ComObject Shell.Application
        foreach ($w in @($sh.Windows())) {
            $loc = [uri]::UnescapeDataString([string]$w.LocationURL)
            if ($loc -eq $expected -or $loc -eq ($expected + '/')) {
                try { [ZzzWin32]::SetForegroundWindow([IntPtr]$w.HWND) | Out-Null } catch {}
                return
            }
        }
    } catch {}
}

function Open-FolderPath([string]$path) {
    if ([string]::IsNullOrWhiteSpace($path)) { return }
    if (-not (Test-Path -LiteralPath $path)) { Show-InfoBox ('文件夹不存在：' + $path) '提示' 'Warning'; return }
    $opened = $false
    try {
        # 1) /n 强制新窗口直连
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = (Join-Path $env:SystemRoot 'explorer.exe')
        $psi.Arguments = ('/n,"{0}"' -f $path)
        $psi.UseShellExecute = $false
        $psi.WindowStyle = [System.Diagnostics.ProcessWindowStyle]::Normal
        $null = [System.Diagnostics.Process]::Start($psi)
        Write-Log ('打开文件夹: 方式1(/n) ' + $path)
        for ($i = 0; $i -lt 7; $i++) {
            Start-Sleep -Milliseconds 500
            [System.Windows.Forms.Application]::DoEvents()
            if (Test-FolderWindowOpen $path) { $opened = $true; break }
        }
    } catch { Write-Log ('打开文件夹 方式1 失败: ' + $_.Exception.Message) }
    if (-not $opened) {
        try {
            # 2) 普通路径直连
            $psi2 = New-Object System.Diagnostics.ProcessStartInfo
            $psi2.FileName = (Join-Path $env:SystemRoot 'explorer.exe')
            $psi2.Arguments = ('"{0}"' -f $path)
            $psi2.UseShellExecute = $false
            $psi2.WindowStyle = [System.Diagnostics.ProcessWindowStyle]::Normal
            $null = [System.Diagnostics.Process]::Start($psi2)
            Write-Log '打开文件夹: 方式2(直连)'
            for ($i = 0; $i -lt 7; $i++) {
                Start-Sleep -Milliseconds 500
                [System.Windows.Forms.Application]::DoEvents()
                if (Test-FolderWindowOpen $path) { $opened = $true; break }
            }
        } catch { Write-Log ('打开文件夹 方式2 失败: ' + $_.Exception.Message) }
    }
    if ($opened) {
        # 确认窗口已打开：把文件夹窗口置前。
        # 面板保持打开不隐藏；临时取消置顶让文件夹窗口能显示在面板上方，
        # 点回管理器面板时自动恢复置顶（见 Form.Activated）。
        try { if ($script:Form) { $script:Form.TopMost = $false } } catch {}
        Focus-FolderWindow $path
        $script:StatusLabel.Text = '已打开 Mods 文件夹（面板保持打开，点击面板恢复置顶）'
        Write-Log ('打开文件夹成功: ' + $path)
        return
    }
    # 不再尝试外壳/cmd（会触发 Windows 自身的"访问被拒绝"错误框）。
    # 直接给出友好提示：路径已复制到剪贴板，按 Win+E 粘贴即可手动打开。
    try { [System.Windows.Forms.Clipboard]::SetText($path) } catch {}
    Show-InfoBox ('自动打开被系统安全软件拦截（未弹任何错误框）。' + "
" + '文件夹路径已复制到剪贴板：按 Win+E 打开资源管理器，在地址栏按 Ctrl+V 回车即可。' + "

" + $path) '打开文件夹' 'Information'
}

function Get-WorkTempDir {
    $t = [string]$script:Settings.tempDir
    if ($t) {
        # 设置了路径但目录不存在时直接创建，绝不悄悄退回 C 盘
        try {
            if (-not (Test-Path -LiteralPath $t)) { New-Item -ItemType Directory -Path $t -Force | Out-Null }
            return $t
        } catch { Write-Log ('临时目录不可用，改用 Mods 所在盘：' + $t + ' | ' + $_.Exception.Message) }
    }
    # 默认落在 Mods 的物理盘（Mods 是指向 E 盘的 Junction 时就是 E 盘）
    $vol = Get-ModsVolumeRoot
    $cands = @((Join-Path $vol 'ZZMI-Temp'))
    try { $cands += (Join-Path (Split-Path -Parent ([string]$script:Settings.modsPath)) 'ZZMI-Temp') } catch {}
    foreach ($cand in $cands) {
        try {
            if (-not (Test-Path -LiteralPath $cand)) { New-Item -ItemType Directory -Path $cand -Force -ErrorAction Stop | Out-Null }
            return $cand
        } catch { Write-Log ('创建同盘临时目录失败: ' + $cand + ' | ' + $_.Exception.Message) }
    }
    # 兜底：程序目录（仍在 C 盘，但只会在 Mods 盘不可写时走到这里）
    $d = Join-Path $script:AppDir 'downloads'
    try {
        if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
        return $d
    } catch {
        Write-Log ('创建工作目录失败，退回系统临时目录: ' + $_.Exception.Message)
        return $env:TEMP
    }
}

function Get-ModBackupRoot {
    $b = [string]$script:Settings.backupDir
    if ($b) {
        try {
            if (-not (Test-Path -LiteralPath $b)) { New-Item -ItemType Directory -Path $b -Force | Out-Null }
            return $b
        } catch { Write-Log ('备份目录不可用，改用 Mods 所在盘：' + $b + ' | ' + $_.Exception.Message) }
    }
    # 备份同样放在 Mods 的物理盘：卸载/覆盖大 mod 时是瞬间改名，不占 C 盘
    $vol = Get-ModsVolumeRoot
    $cands = @((Join-Path $vol 'ZZMI-Backup'))
    try { $cands += (Join-Path (Split-Path -Parent ([string]$script:Settings.modsPath)) 'ZZMI-Backup') } catch {}
    foreach ($cand in $cands) {
        try {
            if (-not (Test-Path -LiteralPath $cand)) { New-Item -ItemType Directory -Path $cand -Force -ErrorAction Stop | Out-Null }
            return $cand
        } catch { Write-Log ('创建同盘备份目录失败: ' + $cand + ' | ' + $_.Exception.Message) }
    }
    $d = Join-Path $script:AppDir 'backup'
    New-Item -ItemType Directory -Path $d -Force | Out-Null
    return $d
}

function Test-ModsVol([string]$path) {
    try {
        $r = [IO.Path]::GetPathRoot([IO.Path]::GetFullPath($path))
        return ($r -eq (Get-ModsVolumeRoot))
    } catch { return $false }
}

# ---------------------------- 备份自动清理 ----------------------------
# 卸载/覆盖的旧 mod 会进备份目录（同盘，瞬间改名）。这里按"保留 N 天"自动清掉过期的，
# 也提供手动入口：清理过期 / 清空全部。
function Get-BackupEntries {
    $root = Get-ModBackupRoot
    if (-not (Test-Path -LiteralPath $root)) { return @() }
    @(Get-ChildItem -LiteralPath $root -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -notmatch '^\.' })
}

function Get-BackupEntryTime($entry) {
    # 目录名形如 20261208_073000，优先按名字判断（改名搬移不会动名字，比时间戳可靠）
    $m = [regex]::Match($entry.Name, '^(\d{8})_(\d{6})')
    if ($m.Success) {
        try { return [datetime]::ParseExact($m.Value, 'yyyyMMdd_HHmmss', $null) } catch {}
    }
    try { return $entry.LastWriteTime } catch {}
    return (Get-Date)
}

function Get-BackupTotalMB {
    $sum = 0.0
    foreach ($e in (Get-BackupEntries)) {
        try {
            if ($e.PSIsContainer) { $sum += [double](Get-ChildItem -LiteralPath $e.FullName -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum }
            else { $sum += [double]$e.Length }
        } catch {}
    }
    return [math]::Round($sum / 1MB, 1)
}

function Invoke-BackupCleanup([int]$days = 0) {
    $res = @{ removed = 0; failed = 0; freedMB = 0; kept = 0; days = 0 }
    if ($days -le 0) { $days = [int]$script:Settings.backupKeepDays }
    if ($days -le 0) { return $res }
    $res.days = $days
    $root = Get-ModBackupRoot
    if (-not (Test-Path -LiteralPath $root)) { return $res }
    $limit = (Get-Date).AddDays(-$days)
    $freed = 0.0
    foreach ($e in (Get-BackupEntries)) {
        $t = Get-BackupEntryTime $e
        if ($t -ge $limit) { $res.kept++; continue }
        $size = 0.0
        try {
            if ($e.PSIsContainer) { $size = [double](Get-ChildItem -LiteralPath $e.FullName -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum }
            else { $size = [double]$e.Length }
        } catch {}
        try {
            if ($e.PSIsContainer) { Remove-Item -LiteralPath $e.FullName -Recurse -Force -ErrorAction Stop }
            else { Remove-Item -LiteralPath $e.FullName -Force -ErrorAction Stop }
            $res.removed++; $freed += $size
        } catch {
            $res.failed++
            Write-Log ('清理备份失败: ' + $e.FullName + ' | ' + $_.Exception.Message)
        }
    }
    $res.freedMB = [math]::Round($freed / 1MB, 1)
    if ($res.removed -gt 0 -or $res.failed -gt 0) {
        Write-Log ('备份清理：删除 ' + $res.removed + ' 项，失败 ' + $res.failed + ' 项，释放 ' + $res.freedMB + ' MB，保留 ' + $res.kept + ' 项（保留 ' + $days + ' 天）')
    }
    return $res
}

function Clear-AllBackups {
    $entries = @(Get-BackupEntries)
    if ($entries.Count -eq 0) { return @{ removed = 0; failed = 0; freedMB = 0 } }
    $removed = 0; $failed = 0; $freed = 0.0
    foreach ($e in $entries) {
        try {
            if ($e.PSIsContainer) { $freed += [double](Get-ChildItem -LiteralPath $e.FullName -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum }
            else { $freed += [double]$e.Length }
            if ($e.PSIsContainer) { Remove-Item -LiteralPath $e.FullName -Recurse -Force -ErrorAction Stop }
            else { Remove-Item -LiteralPath $e.FullName -Force -ErrorAction Stop }
            $removed++
        } catch { $failed++; Write-Log ('清空备份失败: ' + $e.FullName + ' | ' + $_.Exception.Message) }
    }
    Write-Log ('清空备份：删除 ' + $removed + ' 项，失败 ' + $failed + ' 项，释放 ' + [math]::Round($freed / 1MB, 1) + ' MB')
    return @{ removed = $removed; failed = $failed; freedMB = [math]::Round($freed / 1MB, 1) }
}

function Open-ModsFolder {
    $p = $script:Settings.modsPath
    if (-not (Test-Path -LiteralPath $p)) {
        try { New-Item -ItemType Directory -Path $p -Force | Out-Null } catch { Show-InfoBox ('Mods 文件夹不存在：' + $p) '提示' 'Warning'; return }
    }
    Open-FolderPath $p
}

function Launch-Game {
    $lg = $script:Settings.launchGame
    if (-not $lg -or -not $lg.exe -or -not (Test-Path -LiteralPath $lg.exe)) {
        Show-InfoBox ('未找到 XXMI Launcher：' + [string]$lg.exe + "
" + '请检查 settings.json 的 launchGame.exe') '启动游戏' 'Warning'
        return
    }
    try {
        Start-Process -FilePath $lg.exe -ArgumentList $lg.args
        $script:StatusLabel.Text = '正在启动游戏（XXMI 注入）…'
        Start-GameWatch
    } catch { Show-InfoBox ('启动失败：' + $_.Exception.Message) '启动游戏' 'Error' }
}

function Get-GameInstallExe {
    # 没有 XXMI 时也能启动游戏；优先当前电脑上的米哈游启动器游戏目录。
    $cands = New-Object System.Collections.ArrayList
    foreach ($root in @($env:SystemDrive, 'C:', 'D:', 'E:')) {
        if (-not $root) { continue }
        try {
            if (-not (Test-Path -LiteralPath ($root.TrimEnd('\') + '\'))) { continue }
        } catch { continue }
        foreach ($suffix in @(
            'miHoYo Launcher\games\ZenlessZoneZero Game\ZenlessZoneZero.exe',
            'HoYoPlay\games\ZenlessZoneZero Game\ZenlessZoneZero.exe',
            'Program Files\HoYoPlay\games\ZenlessZoneZero Game\ZenlessZoneZero.exe',
            'Games\HoYoPlay\games\ZenlessZoneZero Game\ZenlessZoneZero.exe'
        )) {
            try { [void]$cands.Add((Join-Path $root $suffix)) } catch {}
        }
    }
    try {
        $uninstall = Get-ItemProperty @(
            'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
        ) -ErrorAction SilentlyContinue
        foreach ($u in @($uninstall)) {
            if ([string]$u.DisplayName -match '绝区零|Zenless') {
                $loc = [string]$u.InstallLocation
                if ($loc) {
                    try { [void]$cands.Add((Join-Path $loc 'games\ZenlessZoneZero Game\ZenlessZoneZero.exe')) } catch {}
                    try { [void]$cands.Add((Join-Path $loc 'ZenlessZoneZero Game\ZenlessZoneZero.exe')) } catch {}
                }
            }
        }
    } catch {}
    foreach ($c in @($cands)) {
        try { if ($c -and (Test-Path -LiteralPath $c)) { return [IO.Path]::GetFullPath($c) } } catch {}
    }
    return ''
}

function Test-XxmiLauncherHealthy([string]$Exe) {
    # 便携版必须带 Python 运行库、customtkinter 主题、tkhtml 与 Locale；
    # 少一个启动就会报“找不到指定路径 / 主题不存在”。
    try {
        if (-not $Exe -or -not (Test-Path -LiteralPath $Exe)) { return $false }
        $bin = Split-Path -Parent $Exe
        $root = Split-Path -Parent (Split-Path -Parent $bin)
        if (-not (Test-Path -LiteralPath (Join-Path $bin 'python313.dll'))) { return $false }
        if (-not (Test-Path -LiteralPath (Join-Path $bin 'customtkinter\assets\themes\blue.json'))) { return $false }
        if (-not (Test-Path -LiteralPath (Join-Path $bin 'tkinterweb_tkhtml\tkhtml\libTkhtml3.0.dll'))) { return $false }
        if (-not (Test-Path -LiteralPath (Join-Path $root 'Themes\Default\custom-tkinter-theme.json'))) { return $false }
        if (-not (Test-Path -LiteralPath (Join-Path $root 'Locale\Strings'))) { return $false }
        return $true
    } catch { return $false }
}

function Write-XxmiShortcutIcon([string]$Exe, [string]$AppDir) {
    # 桌面快捷方式启动的是 XXMI Launcher，图标必须用官方 XXMI 本体图标
    # （Themes\Default\window-icon.ico）；ZZMI.ico 是插件图标，不能混用。
    try {
        $official = Join-Path $AppDir 'xxmi-official.ico'
        if (Test-Path -LiteralPath $official) { return $official }

        # 1) 已部署的 XXMI 目录里直接就有官方图标
        try {
            $st = Get-XxmiState
            if ($st.Root) {
                $installedIco = Join-Path ([string]$st.Root) 'Themes\Default\window-icon.ico'
                if (Test-Path -LiteralPath $installedIco) {
                    Copy-Item -LiteralPath $installedIco -Destination $official -Force
                    if (Test-Path -LiteralPath $official) { return $official }
                }
            }
        } catch {}

        # 2) 从安装包内置的 XXMI 便携包里取 Themes/Default/window-icon.ico
        try {
            $assets = Get-XxmiOfflineAssets
            if ($assets -and [string]$assets.Portable -and (Test-Path -LiteralPath ([string]$assets.Portable))) {
                Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
                $zip = [IO.Compression.ZipFile]::OpenRead([string]$assets.Portable)
                try {
                    $entry = $zip.GetEntry('Themes/Default/window-icon.ico')
                    if ($entry) {
                        $fs = [IO.File]::Create($official)
                        $src = $entry.Open()
                        $src.CopyTo($fs)
                        $src.Dispose(); $fs.Dispose()
                    }
                } finally { $zip.Dispose() }
                if (Test-Path -LiteralPath $official) { return $official }
            }
        } catch {}

        # 3) 兜底才用 XXMI 本体 exe 图标
        $fallback = Join-Path $AppDir 'xxmi-launcher.ico'
        if (Test-Path -LiteralPath $fallback) { return $fallback }
        Add-Type -AssemblyName System.Drawing -ErrorAction SilentlyContinue
        $icon = [System.Drawing.Icon]::ExtractAssociatedIcon($Exe)
        if ($icon) {
            $fs = [IO.File]::Create($fallback)
            $icon.Save($fs)
            $fs.Dispose(); $icon.Dispose()
            if (Test-Path -LiteralPath $fallback) { return $fallback }
        }
    } catch {}
    return ''
}

function Write-XxmiLauncherVbs([string]$Exe, [string]$Root, [string]$AppDir) {
    # .lnk 里直接写含替换字符的路径会失败；把真实路径放进 Unicode VBS，
    # 快捷方式只指向 wscript.exe，删掉其它快捷方式也不会互相影响。
    try {
        if (-not $AppDir) { $AppDir = $PSScriptRoot }
        $vbs = Join-Path $AppDir 'XXMI启动器.vbs'
        $exeEsc = ([string]$Exe).Replace('"', '""')
        $rootEsc = ([string]$Root).Replace('"', '""')
        $content = @"
Option Explicit
Dim fso, sh, exePath, workDir
Set fso = CreateObject("Scripting.FileSystemObject")
exePath = "$exeEsc"
workDir = "$rootEsc"
If Not fso.FileExists(exePath) Then
    MsgBox "找不到 XXMI 启动器：" & vbCrLf & exePath, 16, "XXMI 启动器"
    WScript.Quit 1
End If
Set sh = CreateObject("WScript.Shell")
sh.CurrentDirectory = workDir
sh.Run Chr(34) & exePath & Chr(34), 1, False
"@
        [IO.File]::WriteAllText($vbs, $content, (New-Object Text.UnicodeEncoding($false, $true)))
        return $vbs
    } catch { return '' }
}

function New-XxmiDesktopShortcut([string]$Exe, [string]$DesktopDir = '', [string]$RuntimeDir = '') {
    try {
        if (-not $Exe -or -not (Test-Path -LiteralPath $Exe)) { return $false }
        $desktop = [string]$DesktopDir
        if (-not $desktop) { $desktop = [Environment]::GetFolderPath('Desktop') }
        if (-not $desktop) { $desktop = Join-Path $env:PUBLIC 'Desktop' }
        if (-not $desktop) { return $false }
        # 桌面目录可能还没建（比如新用户或测试目录），补建一下
        try { if (-not (Test-Path -LiteralPath $desktop)) { $null = New-Item -ItemType Directory -Path $desktop -Force } } catch {}
        # XXMI 的主题和 Locale 相对安装根目录，快捷方式工作目录必须是安装根，不是 Resources\Bin
        $root = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $Exe))
        $appDir = if ($script:AppDir) { [string]$script:AppDir } else { $PSScriptRoot }
        # 脚本/图标先放在管理器目录；管理器目录不可写（只读介质/权限）时退到 %LOCALAPPDATA%，快捷方式仍然能建。
        $runtime = [string]$RuntimeDir
        if (-not $runtime) {
            $candidate = $appDir
            try {
                if (-not $candidate) { throw 'no app dir' }
                $probe = Join-Path $candidate ('.xxmi-write-' + [Guid]::NewGuid().ToString('N'))
                [IO.File]::WriteAllText($probe, '')
                Remove-Item -LiteralPath $probe -Force -ErrorAction SilentlyContinue
                $runtime = $candidate
            } catch {
                $runtime = Join-Path $env:LOCALAPPDATA 'ZZMI Launcher'
                try { if (-not (Test-Path -LiteralPath $runtime)) { $null = New-Item -ItemType Directory -Path $runtime -Force } } catch {}
            }
        } else {
            try { if (-not (Test-Path -LiteralPath $runtime)) { $null = New-Item -ItemType Directory -Path $runtime -Force } } catch {}
        }
        $vbs = Write-XxmiLauncherVbs $Exe $root $runtime
        if (-not $vbs -or -not (Test-Path -LiteralPath $vbs)) {
            Write-Log '写入 XXMI 启动器脚本失败'
            return $false
        }

        # 只保留一个桌面快捷方式，清掉历史版本生成的别名
        foreach ($legacy in @('ZZMI 启动器.lnk', 'ZZMI Quick Start.lnk', 'ZZMI Launcher.lnk', 'XXMI Launcher.lnk')) {
            $p = Join-Path $desktop $legacy
            try { if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Force -ErrorAction Stop } } catch {}
        }
        # 清掉旧方案留下的目录联接（只删我们自己创建且指向同一根的联接）
        try {
            $oldLink = Join-Path $env:LOCALAPPDATA 'Programs\ZZMI Launcher'
            if (Test-Path -LiteralPath $oldLink) {
                $it = Get-Item -LiteralPath $oldLink -Force
                $isLink = [bool]($it.Attributes -band [IO.FileAttributes]::ReparsePoint)
                $targetNow = ''
                try { $targetNow = [string]@($it.Target)[0] } catch {}
                if ($isLink -and $targetNow -eq $root) { Remove-Item -LiteralPath $oldLink -Force -Recurse:$false -ErrorAction SilentlyContinue }
            }
        } catch {}

        $lnk = Join-Path $desktop 'XXMI 启动器.lnk'
        $wscript = Join-Path $env:SystemRoot 'System32\wscript.exe'
        $w = New-Object -ComObject WScript.Shell
        $s = $w.CreateShortcut($lnk)
        $s.TargetPath = $wscript
        $s.Arguments = '"' + $vbs + '"'
        $s.WorkingDirectory = $runtime
        $icon = Write-XxmiShortcutIcon $Exe $runtime
        if (-not $icon) {
            $icon = Join-Path $appDir '绝区零MOD管理器.exe'
            if (-not (Test-Path -LiteralPath $icon)) { $icon = Join-Path $env:SystemRoot 'System32\shell32.dll' }
        }
        $s.IconLocation = $icon + ',0'
        $s.Description = 'XXMI Launcher（ZZMI 插件已安装）'
        $s.Save()

        # 保存后必须读回核对，避免「日志说建好了、桌面却没有」的情况
        $ok = Test-Path -LiteralPath $lnk
        $verifyErr = ''
        if ($ok) {
            try {
                $w2 = New-Object -ComObject WScript.Shell
                $s2 = $w2.CreateShortcut($lnk)
                $tp = [string]$s2.TargetPath
                $argNow = ([string]$s2.Arguments).Trim()
                if ($argNow.StartsWith('"') -and $argNow.EndsWith('"')) { $argNow = $argNow.Substring(1, $argNow.Length - 2) }
                if (-not ($tp -ieq $wscript)) { $ok = $false; $verifyErr = '快捷方式目标不是 wscript.exe' }
                elseif (-not ($argNow -ieq $vbs)) { $ok = $false; $verifyErr = ('快捷方式脚本参数不符: ' + $argNow) }
            } catch { $ok = $false; $verifyErr = $_.Exception.Message }
        } else {
            $verifyErr = '快捷方式文件未生成'
        }
        if (-not $ok) {
            Write-Log ('XXMI 快捷方式校验失败: ' + $verifyErr)
            return $false
        }
        Write-Log ('已创建唯一 XXMI 桌面快捷方式: ' + $lnk)
        return $true
    } catch {
        Write-Log ('创建 XXMI 快捷方式失败: ' + $_.Exception.Message)
        return $false
    }
}

function Find-ModsFolder {
    # 玩家可能把 XXMI 放在 E 盘、启动器目录或自定义目录。
    # 自动找 ZZMI\Mods，并优先选已经有 MOD 内容的目录，避免误填空 Mods。
    $cands = New-Object 'System.Collections.Generic.List[string]'
    $addCand = {
        param([string]$p)
        if (-not $p) { return }
        try {
            $p = [IO.Path]::GetFullPath($p)
            if (-not $cands.Contains($p)) { $cands.Add($p) | Out-Null }
        } catch {}
    }
    $addRoot = {
        param([string]$r)
        if (-not $r) { return }
        & $addCand (Join-Path $r 'ZZMI\Mods')
        & $addCand (Join-Path $r 'Mods')
        & $addCand (Join-Path $r 'ZZMI')
    }

    # 1) 常见安装位置
    foreach ($p in @(
            'E:\XXMI\ZZMI\Mods',
            'E:\XXMI Launcher\ZZMI\Mods',
            'E:\zzmi\Mods',
            'E:\ZZMI\Mods',
            'D:\XXMI\ZZMI\Mods',
            'D:\zzmi\Mods',
            'D:\ZZMI\Mods',
            (Join-Path $env:LOCALAPPDATA 'Programs\XXMI Launcher\ZZMI\Mods'),
            (Join-Path $env:LOCALAPPDATA 'XXMI Launcher\ZZMI\Mods'),
            (Join-Path $env:APPDATA 'XXMI Launcher\ZZMI\Mods'),
            (Join-Path $env:USERPROFILE 'ZZMI\Mods')
        )) { & $addCand $p }

    # 2) 管理器自己记录的根 + 已知扫描根
    try { & $addRoot (Get-XxmiSavedRoot) } catch {}
    try { foreach ($r in @(Get-XxmiRootCandidates)) { & $addRoot $r } } catch {}

    # 3) 扫各固定盘顶层，找 XXMI / ZZMI / 含 XXMI Launcher.exe 的目录
    try {
        $driveOrder = @('E:\', 'D:\', 'F:\', 'C:\')
        foreach ($base in $driveOrder) {
            if (-not (Test-Path -LiteralPath $base)) { continue }
            & $addRoot $base
            foreach ($d in @(Get-ChildItem -LiteralPath $base -Directory -ErrorAction SilentlyContinue)) {
                $isXxmi = $d.Name -match '(?i)^(xxmi|xxml|zzmi|绝区零)'
                $hasExe = Test-Path -LiteralPath (Join-Path $d.FullName 'Resources\Bin\XXMI Launcher.exe')
                if ($isXxmi -or $hasExe) { & $addRoot $d.FullName }
            }
        }
    } catch {}

    # 4) 每个候选根里的配置可能把 importer_folder 指到别处
    try {
        foreach ($r in @($cands | Where-Object { $_ -match '(?i)(\\XXMI|\\XXMI Launcher|\\ZZMI)(\\|$)' } | Select-Object -Unique)) {
            $rootGuess = $r
            if ($rootGuess -match '(?i)\\ZZMI(\\|$)') { $rootGuess = Split-Path -Parent $rootGuess }
            if ($rootGuess -match '(?i)\\Mods$') { $rootGuess = Split-Path -Parent $rootGuess }
            $cfg = Join-Path $rootGuess 'XXMI Launcher Config.json'
            if (Test-Path -LiteralPath $cfg) {
                try {
                    $j = Get-Content -LiteralPath $cfg -Raw -Encoding UTF8 | ConvertFrom-Json
                    $imp = [string]$j.Importers.ZZMI.Importer.importer_folder
                    if ($imp) {
                        $imp = $imp -replace '/', '\'
                        if (-not [IO.Path]::IsPathRooted($imp)) { $imp = Join-Path $rootGuess $imp }
                        & $addCand (Join-Path $imp 'Mods')
                    }
                } catch {}
            }
        }
    } catch {}

    # 5) 只保留存在的目录；优先有 MOD 内容的，其次 E 盘 / XXMI
    $valid = @($cands | Select-Object -Unique | Where-Object { try { Test-Path -LiteralPath $_ } catch { $false } })
    if ($valid.Count -eq 0) { return '' }
    $nonEmpty = @($valid | Where-Object {
            try { @(Get-ChildItem -LiteralPath $_ -Force -ErrorAction Stop).Count -gt 0 } catch { $false }
        })
    $pool = if ($nonEmpty.Count -gt 0) { $nonEmpty } else { $valid }
    $cur = [string]$script:Settings.modsPath
    $preferred = @($pool | Where-Object { $_ -eq $cur })
    if ($preferred.Count -gt 0) { return [string]$preferred[0] }
    $eRoot = @($pool | Where-Object { $_ -like 'E:\*' })
    if ($eRoot.Count -gt 0) {
        $xxmi = @($eRoot | Where-Object { $_ -match '(?i)\\XXMI(\\|$)' })
        if ($xxmi.Count -gt 0) { return [string]$xxmi[0] }
        return [string]$eRoot[0]
    }
    return [string]$pool[0]
}

function Get-XxmiLauncherExe {
    # 部署 XXMI 后它的默认位置会变（LOCALAPPDATA / 用户选的盘符都可能），所以启动前动态找一遍
    foreach ($root in @(Get-XxmiRootCandidates)) {
        if (-not $root) { continue }
        foreach ($rel in @('Resources\Bin\XXMI Launcher.exe', 'XXMI Launcher.exe', 'Bin\XXMI Launcher.exe')) {
            $p = Join-Path $root $rel
            try { if ((Test-Path -LiteralPath $p) -and (Test-XxmiLauncherHealthy $p)) { return [string]$p } } catch {}
        }
    }
    return ''
}

function Get-ZzmiConfigInfo {
    param([string]$LauncherExe = '')
    # 便携版优先读启动器根目录配置；没有便携配置时才退回 Roaming。
    $cfgList = New-Object 'System.Collections.Generic.List[string]'
    $addCfg = {
        param([string]$p)
        if ($p -and -not $cfgList.Contains($p)) { $cfgList.Add($p) | Out-Null }
    }
    $exe = $LauncherExe
    if (-not $exe) { try { $exe = [string]$script:Settings.launchGame.exe } catch {} }
    if ($exe) {
        try {
            $bin = Split-Path -Parent $exe
            $resources = Split-Path -Parent $bin
            $root = if ((Split-Path $bin -Leaf) -ieq 'Bin' -and (Split-Path $resources -Leaf) -ieq 'Resources') {
                Split-Path -Parent $resources
            } else { $bin }
            & $addCfg (Join-Path $root 'XXMI Launcher Config.json')
        } catch {}
    }
    try { foreach ($r in @(Get-XxmiRootCandidates)) { & $addCfg (Join-Path ([string]$r) 'XXMI Launcher Config.json') } } catch {}
    & $addCfg (Join-Path $env:APPDATA 'XXMI Launcher\XXMI Launcher Config.json')

    foreach ($cfg in $cfgList) {
        if (-not (Test-Path -LiteralPath $cfg)) { continue }
        try {
            $j = Get-Content -LiteralPath $cfg -Raw -Encoding UTF8 | ConvertFrom-Json
            $rawImp = [string]$j.Importers.ZZMI.Importer.importer_folder
            if ([string]::IsNullOrWhiteSpace($rawImp)) { continue }
            $imp = $rawImp.Trim().Trim('"') -replace '/', '\'
            if (-not [IO.Path]::IsPathRooted($imp)) { $imp = Join-Path (Split-Path -Parent $cfg) $imp }
            $imp = [IO.Path]::GetFullPath($imp)
            return [pscustomobject]@{
                ConfigPath = [string]$cfg
                Json = $j
                ImporterFolder = $imp
                ModsPath = [IO.Path]::GetFullPath((Join-Path $imp 'Mods'))
            }
        } catch { Write-Log ('读取 ZZMI 配置失败: ' + $cfg + ' · ' + $_.Exception.Message) }
    }
    return $null
}

function Sync-ZzmiModsPathFromLauncher {
    param([string]$LauncherExe = '')
    $info = Get-ZzmiConfigInfo $LauncherExe
    if (-not $info) { return $false }
    $mods = [string]$info.ModsPath
    if (-not (Test-Path -LiteralPath $mods)) {
        # 已经配置了 ZZMI 根目录但尚未建 Mods 时，补齐空目录；根目录不存在则不擅自创建。
        if (-not (Test-Path -LiteralPath $info.ImporterFolder)) { return $false }
        try { $null = New-Item -ItemType Directory -Path $mods -Force -ErrorAction Stop } catch { return $false }
    }
    $cur = [string]$script:Settings.modsPath
    try { if ($cur) { $cur = [IO.Path]::GetFullPath($cur) } } catch {}
    if ($cur -ine $mods) {
        $script:Settings.modsPath = $mods
        Save-Settings
        Write-Log ('已从 ZZMI 同步 Mods 路径: ' + $mods)
    }
    return $true
}

function Set-ZzmiLauncherModsPath {
    param([string]$ModsPath, [string]$LauncherExe = '')
    if ([string]::IsNullOrWhiteSpace($ModsPath) -or -not (Test-Path -LiteralPath $ModsPath)) { throw 'Mods 目录不存在' }
    $item = Get-Item -LiteralPath $ModsPath -ErrorAction Stop
    if ($item.Name -ine 'Mods') {
        $child = Join-Path $item.FullName 'Mods'
        if (Test-Path -LiteralPath $child) { $item = Get-Item -LiteralPath $child }
        else { throw '要让 ZZMI 同步读取，请选择名为 Mods 的文件夹（或包含 Mods 的 ZZMI 目录）' }
    }
    $mods = [IO.Path]::GetFullPath($item.FullName)
    $info = Get-ZzmiConfigInfo $LauncherExe
    if (-not $info) {
        return [pscustomobject]@{ ModsPath = $mods; Synced = $false; RestartRequired = $false; Message = '未找到 ZZMI 配置，仅保存了管理器路径' }
    }
    $importer = [IO.Path]::GetFullPath($item.Parent.FullName)
    $changed = [string]$info.ImporterFolder -ine $importer
    if ($changed) {
        $backup = [string]$info.ConfigPath + '.bak-before-mods-sync'
        try { Copy-Item -LiteralPath $info.ConfigPath -Destination $backup -Force -ErrorAction Stop } catch {}
        $info.Json.Importers.ZZMI.Importer.importer_folder = $importer
        Write-Utf8NoBom $info.ConfigPath ($info.Json | ConvertTo-Json -Depth 100)
        Write-Log ('已把管理器 Mods 路径同步到 ZZMI: ' + $mods)
    }
    $running = $false
    try { $running = @(Get-Process -Name 'XXMI Launcher' -ErrorAction SilentlyContinue).Count -gt 0 } catch {}
    return [pscustomobject]@{
        ModsPath = $mods; Synced = $true; RestartRequired = ($running -and $changed)
        Message = $(if ($running -and $changed) { 'ZZMI 路径已同步，重启 XXMI 启动器后生效' } else { 'ZZMI 路径已同步' })
    }
}

function Repair-XxmiEnvironment {
    # 每次网页壳启动都校正：启动器路径 / 桌面快捷方式 / 启动方式 / Mods 目录
    try {
        $xxmi = Get-XxmiLauncherExe
        if ($xxmi) {
            [void](New-XxmiDesktopShortcut $xxmi)
            if (-not $script:Settings.launchGame) { $script:Settings.launchGame = @{} }
            $script:Settings.launchGame.exe = $xxmi
            $script:Settings.launchGame.args = '--nogui --xxmi ZZMI'
            Save-Settings
            Write-Log ('已校正 XXMI 启动器: ' + $xxmi)
        }
    } catch { Write-Log ('校正 XXMI 启动器失败: ' + $_.Exception.Message) }
    try {
        $syncedFromZzmi = Sync-ZzmiModsPathFromLauncher ([string]$script:Settings.launchGame.exe)
        if (-not $syncedFromZzmi) {
            $mp = [string]$script:Settings.modsPath
            $needFind = (-not $mp -or -not (Test-Path -LiteralPath $mp))
            if (-not $needFind) {
                try { $needFind = (@(Get-ChildItem -LiteralPath $mp -Force -ErrorAction Stop).Count -eq 0) } catch { $needFind = $true }
            }
            if ($needFind) {
                $found = Find-ModsFolder
                if ($found -and $found -ne $mp) {
                    $script:Settings.modsPath = $found
                    Save-Settings
                    Write-Log ('已自动识别 Mods 目录: ' + $found)
                }
            }
        }
    } catch { Write-Log ('自动识别 Mods 目录失败: ' + $_.Exception.Message) }
}

function Start-GameFromUi {
    $already = @(Get-Process -Name 'ZenlessZoneZero' -ErrorAction SilentlyContinue)
    if ($already.Count -gt 0) {
        Focus-GameWindow
        return [pscustomobject]@{
            started = $true; already = $true; fallback = $false
            pid = $already[0].Id; exe = ''; message = '游戏已在运行，已切回游戏窗口'
        }
    }

    $lg = $script:Settings.launchGame
    $exe = ''
    $args = ''
    $fallback = $false
    $direct = $false
    # 必须从 ZZMI / XXMI 注入启动；直接拉起游戏本体不会加载任何 MOD。
    $xxmi = Get-XxmiLauncherExe
    if ($xxmi) {
        $exe = $xxmi
        $args = '--nogui --xxmi ZZMI'
        try {
            if (-not $script:Settings.launchGame) { $script:Settings.launchGame = @{} }
            $script:Settings.launchGame.exe = $xxmi
            $script:Settings.launchGame.args = $args
            Save-Settings
        } catch {}
    } elseif ($lg -and $lg.exe -and (Test-Path -LiteralPath ([string]$lg.exe)) -and (Test-XxmiLauncherHealthy ([string]$lg.exe))) {
        $exe = [string]$lg.exe
        $args = if ([string]$lg.args) { [string]$lg.args } else { '--nogui --xxmi ZZMI' }
    }
    if (-not $exe) {
        throw '未检测到可用的 ZZMI / XXMI 启动器，直接启动游戏不会加载 MOD。请先在「⋯ → 部署 XXMI」里部署。'
    }
    try {
        $wd = Split-Path -Parent $exe
        if ($args) { $p = Start-Process -FilePath $exe -ArgumentList $args -WorkingDirectory $wd -PassThru }
        else { $p = Start-Process -FilePath $exe -WorkingDirectory $wd -PassThru }
        $script:GameLaunchStartedAt = Get-Date
        $msg = '正在通过 ZZMI 启动游戏（MOD 注入）'
        return [pscustomobject]@{
            started = $true; already = $false; fallback = $fallback; direct = $direct
            pid = $p.Id; exe = $exe; message = $msg
        }
    } catch {
        throw ('启动失败：' + $_.Exception.Message)
    }
}

function Get-GameLaunchStatus {
    $ps = @(Get-Process -Name 'ZenlessZoneZero' -ErrorAction SilentlyContinue)
    $win = $ps | Where-Object { $_.MainWindowHandle -ne 0 } | Select-Object -First 1
    $elapsed = 0
    if ($script:GameLaunchStartedAt) {
        try { $elapsed = [int]((Get-Date) - [datetime]$script:GameLaunchStartedAt).TotalSeconds } catch {}
    }
    return [pscustomobject]@{
        running = ($ps.Count -gt 0)
        window = [bool]$win
        pid = if ($win) { [int]$win.Id } elseif ($ps.Count -gt 0) { [int]$ps[0].Id } else { 0 }
        title = if ($win) { [string]$win.MainWindowTitle } else { '' }
        elapsed = $elapsed
    }
}


# 启动游戏后盯一下进程：起来了状态栏显示运行中，游戏关掉自动恢复成 mod 计数，
# 否则点过启动游戏后状态栏会一直挂着启动中不回去
function Start-GameWatch {
    try {
        if ($script:GameWatchTimer) { $script:GameWatchTimer.Stop(); $script:GameWatchTimer.Dispose() }
        $script:GameWatchTimer = $null
        $script:GameWatchSeen = $false
        $script:GameWatchTicks = 0
        $t = New-Object System.Windows.Forms.Timer
        $t.Interval = 2000
        $t.Add_Tick({
            try {
                $script:GameWatchTicks = [int]$script:GameWatchTicks + 1
                $n = 0
                try { $n = @(Get-Process -Name ZenlessZoneZero -ErrorAction SilentlyContinue).Count } catch { $n = 0 }
                if ($n -gt 0) {
                    $script:GameWatchSeen = $true
                    if ($script:StatusLabel.Text -ne '游戏运行中（关闭游戏窗口后自动恢复）') {
                        $script:StatusLabel.Text = '游戏运行中（关闭游戏窗口后自动恢复）'
                    }
                    return
                }
                if ($script:GameWatchSeen) {
                    $script:GameWatchTimer.Stop(); $script:GameWatchTimer.Dispose(); $script:GameWatchTimer = $null
                    Update-StatusCount
                    return
                }
                if ($script:GameWatchTicks -ge 45) {
                    $script:GameWatchTimer.Stop(); $script:GameWatchTimer.Dispose(); $script:GameWatchTimer = $null
                    $script:StatusLabel.Text = '游戏未能启动，请检查 XXMI Launcher'
                }
            } catch { }
        })
        $script:GameWatchTimer = $t
        $t.Start()
    } catch { }
}
function Open-UrlOrNothing($url) {
    if ($url) { try { Start-Process $url } catch {} }
}

function Show-EditDialog($item) {
    $meta = $item.Tag.Meta
    $f = New-Object System.Windows.Forms.Form
    $f.Text = '编辑 mod 信息'
    $f.Width = 430; $f.Height = 300
    $f.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $f.TopMost = $true
    $f.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $f.BackColor = $script:C_BG
    $f.ForeColor = $script:C_FG
    $f.Font = New-ZzzFont (9)

    $rows = @(
        @('名称', [string]$meta.name),
        @('作者', [string]$meta.author),
        @('来源', [string]$meta.source),
        @('链接', [string]$meta.url)
    )
    $boxes = @{}
    $y = 14
    foreach ($r in $rows) {
        $lbl = New-Object System.Windows.Forms.Label
        $lbl.Text = $r[0]; $lbl.Left = 20; $lbl.Top = $y + 4; $lbl.Width = 50
        $lbl.ForeColor = $script:C_DIM
        $tb = New-Object System.Windows.Forms.TextBox
        $tb.Text = $r[1]; $tb.Left = 80; $tb.Top = $y; $tb.Width = 320
        $tb.BackColor = $script:C_INPUT; $tb.ForeColor = $script:C_FG
        $tb.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
        $f.Controls.Add($lbl); $f.Controls.Add($tb)
        $boxes[$r[0]] = $tb
        $y += 42
    }
    $btnOk = New-FlatButton '保存'
    $btnOk.Left = 120; $btnOk.Top = $y + 6
    $btnOk.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $btnCancel = New-FlatButton '取消'
    $btnCancel.Left = 230; $btnCancel.Top = $y + 6
    $btnCancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $f.Controls.Add($btnOk); $f.Controls.Add($btnCancel)
    $f.AcceptButton = $btnOk; $f.CancelButton = $btnCancel
    Scale-ZzzDialog $f
    if ($f.ShowDialog($script:Form) -ne [System.Windows.Forms.DialogResult]::OK) { return }
    $meta.name   = $boxes['名称'].Text.Trim()
    $meta.author = $boxes['作者'].Text.Trim()
    $meta.source = $boxes['来源'].Text.Trim()
    $meta.url    = $boxes['链接'].Text.Trim()
    if (-not $meta.name) { $meta.name = $item.Tag.BaseName }
    $meta.folder = $item.Tag.BaseName
    Set-CatalogEntry $meta
    Update-List
}

function Show-HotkeyDialog {
    $hk = $script:Settings.hotkey
    $f = New-Object System.Windows.Forms.Form
    $f.Text = '热键设置'
    $f.Width = 330; $f.Height = 240
    $f.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $f.TopMost = $true
    $f.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $f.BackColor = $script:C_BG
    $f.ForeColor = $script:C_FG
    $f.Font = New-ZzzFont (9)
    $cbCtrl = New-Object System.Windows.Forms.CheckBox
    $cbCtrl.Text = 'Ctrl'; $cbCtrl.Left = 24; $cbCtrl.Top = 22; $cbCtrl.Width = 70
    $cbCtrl.Checked = [bool]$hk.ctrl; $cbCtrl.BackColor = $script:C_BG; $cbCtrl.ForeColor = $script:C_FG
    $cbAlt = New-Object System.Windows.Forms.CheckBox
    $cbAlt.Text = 'Alt'; $cbAlt.Left = 100; $cbAlt.Top = 22; $cbAlt.Width = 60
    $cbAlt.Checked = [bool]$hk.alt; $cbAlt.BackColor = $script:C_BG; $cbAlt.ForeColor = $script:C_FG
    $cbShift = New-Object System.Windows.Forms.CheckBox
    $cbShift.Text = 'Shift'; $cbShift.Left = 168; $cbShift.Top = 22; $cbShift.Width = 70
    $cbShift.Checked = [bool]$hk.shift; $cbShift.BackColor = $script:C_BG; $cbShift.ForeColor = $script:C_FG
    $lbl = New-Object System.Windows.Forms.Label
    $lbl.Text = '按键：'; $lbl.Left = 24; $lbl.Top = 62; $lbl.Width = 60
    $lbl.ForeColor = $script:C_DIM
    $cmb = New-Object System.Windows.Forms.ComboBox
    $cmb.Left = 90; $cmb.Top = 58; $cmb.Width = 110
    $cmb.DropDownStyle = [System.Windows.Forms.ComboBoxStyle]::DropDownList
    $keys = @()
    for ($i = 1; $i -le 12; $i++) { $keys += 'F' + $i }
    for ($i = 0; $i -le 9; $i++) { $keys += '' + $i }
    for ($i = 65; $i -le 90; $i++) { $keys += [string][char]$i }
    $keys += @('SPACE', 'HOME', 'END', 'PGUP', 'PGDN')
    foreach ($k in $keys) { $cmb.Items.Add($k) | Out-Null }
    $cur = ([string]$hk.key).ToUpper()
    if ($cmb.Items.Contains($cur)) { $cmb.SelectedItem = $cur } else { $cmb.SelectedItem = 'F12' }
    $cmb.BackColor = $script:C_INPUT; $cmb.ForeColor = $script:C_FG
    $cmb.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnOk = New-FlatButton '保存'
    $btnOk.Left = 70; $btnOk.Top = 108; $btnOk.Width = 80
    $btnOk.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $btnCancel = New-FlatButton '取消'
    $btnCancel.Left = 165; $btnCancel.Top = 108; $btnCancel.Width = 80
    $btnCancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    foreach ($c in @($cbCtrl, $cbAlt, $cbShift, $lbl, $cmb, $btnOk, $btnCancel)) { $f.Controls.Add($c) }
    $f.AcceptButton = $btnOk; $f.CancelButton = $btnCancel
    Scale-ZzzDialog $f
    if ($f.ShowDialog($script:Form) -ne [System.Windows.Forms.DialogResult]::OK) { return }
    $script:Settings.hotkey.ctrl  = $cbCtrl.Checked
    $script:Settings.hotkey.alt   = $cbAlt.Checked
    $script:Settings.hotkey.shift = $cbShift.Checked
    $script:Settings.hotkey.key   = [string]$cmb.SelectedItem
    Save-Settings
    if ($script:HelperProvidingHotkey) {
        Update-HotkeyCaptions
        Show-InfoBox ('已保存：' + (Get-HotkeyLabel) + '。' + "
" + '该热键由启动器常驻宿主提供，重新启动程序后生效。') '热键设置' 'Information'
        return
    }
    if (Register-Hotkey) {
        Update-HotkeyCaptions
        Show-InfoBox ('热键已改为 ' + (Get-HotkeyLabel)) '热键设置' 'Information'
    } else {
        Show-InfoBox '热键注册失败（可能被其他程序占用），已保留原热键。' '热键设置' 'Warning'
        Register-Hotkey | Out-Null
        Update-HotkeyCaptions
    }
}

function Update-HotkeyCaptions {
    $label = (Get-HotkeyLabel)
    $script:Form.Text = ('绝区零 MOD 管理器  ·  ' + $label)
    $script:HintLabel.Text = ('热键 ' + $label + ' 显示/隐藏  ·  改动后请在游戏内按 F10 重新加载')
}

function Show-SettingsDialog {
    $f = New-Object System.Windows.Forms.Form
    $f.Text = '设置'
    $f.Width = 600; $f.Height = 405
    $f.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $f.TopMost = $true
    $f.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $f.MaximizeBox = $false; $f.MinimizeBox = $false
    $f.BackColor = $script:C_BG
    $f.ForeColor = $script:C_FG
    $f.Font = New-ZzzFont (9)
    $script:SettingsDlg = $f
    $lbl1 = New-Object System.Windows.Forms.Label
    $lbl1.Text = 'Mods 文件夹'; $lbl1.Left = 20; $lbl1.Top = 26; $lbl1.AutoSize = $true
    $lbl1.ForeColor = $script:C_DIM
    $tbMods = New-Object System.Windows.Forms.TextBox
    $tbMods.Left = 180; $tbMods.Top = 22; $tbMods.Width = 288
    $tbMods.Text = [string]$script:Settings.modsPath
    $tbMods.AutoSize = $false; $tbMods.Height = 24
    $tbMods.BackColor = $script:C_INPUT; $tbMods.ForeColor = $script:C_FG
    $tbMods.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $btnPick1 = New-FlatButton '浏览…'
    $btnPick1.Left = 478; $btnPick1.Top = 20; $btnPick1.Width = 84

    $lbl2 = New-Object System.Windows.Forms.Label
    $lbl2.Text = '下载临时目录'; $lbl2.Left = 20; $lbl2.Top = 78; $lbl2.AutoSize = $true
    $lbl2.ForeColor = $script:C_DIM
    $tbTemp = New-Object System.Windows.Forms.TextBox
    $tbTemp.Left = 180; $tbTemp.Top = 74; $tbTemp.Width = 288
    $tbTemp.Text = [string]$script:Settings.tempDir
    $tbTemp.AutoSize = $false; $tbTemp.Height = 24
    $tbTemp.BackColor = $script:C_INPUT; $tbTemp.ForeColor = $script:C_FG
    $tbTemp.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $btnPick2 = New-FlatButton '浏览…'
    $btnPick2.Left = 478; $btnPick2.Top = 72; $btnPick2.Width = 84

    $lblNote = New-Object System.Windows.Forms.Label
    $lblNote.Text = '下载/解压在此目录进行，完成后移入 Mods。留空则自动用 Mods 所在的那块盘（如 E:\ZZMI-Temp），不占 C 盘。'
    $lblNote.Left = 180; $lblNote.Top = 106; $lblNote.Width = 388; $lblNote.Height = 44
    $lblNote.ForeColor = $script:C_DIM
    $lblNote.Font = New-ZzzFont (8.5)

    $lbl3 = New-Object System.Windows.Forms.Label
    $lbl3.Text = '备份保留'; $lbl3.Left = 20; $lbl3.Top = 162; $lbl3.AutoSize = $true
    $lbl3.ForeColor = $script:C_DIM
    $tbDays = New-Object System.Windows.Forms.TextBox
    $tbDays.Left = 180; $tbDays.Top = 158; $tbDays.Width = 52
    $tbDays.Text = [string]$script:Settings.backupKeepDays
    $tbDays.AutoSize = $false; $tbDays.Height = 24
    $tbDays.BackColor = $script:C_INPUT; $tbDays.ForeColor = $script:C_FG
    $tbDays.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $lbl3b = New-Object System.Windows.Forms.Label
    $lbl3b.Text = '天（卸载/覆盖的旧 mod 超期自动删除，0 = 不自动删）'
    $lbl3b.Left = 242; $lbl3b.Top = 162; $lbl3b.Width = 330
    $lbl3b.ForeColor = $script:C_DIM
    $lbl3b.Font = New-ZzzFont (8.5)
    $btnBakOpen = New-FlatButton '打开备份目录'
    $btnBakOpen.Left = 128; $btnBakOpen.Top = 196; $btnBakOpen.Width = 140
    $btnBakClean2 = New-FlatButton '清理过期备份'
    $btnBakClean2.Left = 280; $btnBakClean2.Top = 196; $btnBakClean2.Width = 130
    $btnBakWipe = New-FlatButton '清空备份'
    $btnBakWipe.Left = 422; $btnBakWipe.Top = 196; $btnBakWipe.Width = 110

    $lblScale = New-Object System.Windows.Forms.Label
    $lblScale.Text = '窗口适配'; $lblScale.Left = 20; $lblScale.Top = 240; $lblScale.AutoSize = $true
    $lblScale.ForeColor = $script:C_DIM
    $cmbScale = New-Object System.Windows.Forms.ComboBox
    $cmbScale.Left = 180; $cmbScale.Top = 236; $cmbScale.Width = 330
    $cmbScale.DropDownStyle = [System.Windows.Forms.ComboBoxStyle]::DropDownList
    $cmbScale.BackColor = $script:C_INPUT; $cmbScale.ForeColor = $script:C_FG
    [void]$cmbScale.Items.Add('1920×1080 · 标准')
    [void]$cmbScale.Items.Add('2560×1440 · 2K 大字')
    [void]$cmbScale.Items.Add('3840×2160 · 4K 最大字')
    $cmbScale.SelectedIndex = switch ([string]$script:WindowProfile) { '2560x1440' { 1 } '3840x2160' { 2 } default { 0 } }
    $lblScaleNote = New-Object System.Windows.Forms.Label
    $lblScaleNote.Text = '保存后立即调整主窗口、控件和文字；屏幕放不下时自动贴合桌面。'
    $lblScaleNote.Left = 180; $lblScaleNote.Top = 274; $lblScaleNote.Width = 388; $lblScaleNote.Height = 34
    $lblScaleNote.ForeColor = $script:C_DIM
    $lblScaleNote.Font = New-ZzzFont (8.5)

    $btnOk = New-FlatButton '保存'
    $btnOk.Left = 205; $btnOk.Top = 330; $btnOk.Width = 90
    $btnOk.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $btnCancel = New-FlatButton '取消'
    $btnCancel.Left = 311; $btnCancel.Top = 330; $btnCancel.Width = 90
    $btnCancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel

    foreach ($c in @($lbl1, $tbMods, $btnPick1, $lbl2, $tbTemp, $btnPick2, $lblNote, $lbl3, $tbDays, $lbl3b, $btnBakOpen, $btnBakClean2, $btnBakWipe, $lblScale, $cmbScale, $lblScaleNote, $btnOk, $btnCancel)) { $f.Controls.Add($c) }
    $f.AcceptButton = $btnOk
    $f.CancelButton = $btnCancel

    $btnPick1.Add_Click({
        $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
        $dlg.Description = '选择 Mods 文件夹（通常是 XXMI Launcher 里的 ZZMI\Mods）'
        try { if ($tbMods.Text -and (Test-Path -LiteralPath $tbMods.Text)) { $dlg.SelectedPath = $tbMods.Text } } catch {}
        if ($dlg.ShowDialog($script:Form) -eq [System.Windows.Forms.DialogResult]::OK) { $tbMods.Text = $dlg.SelectedPath }
    })
    $btnPick2.Add_Click({
        $dlg2 = New-Object System.Windows.Forms.FolderBrowserDialog
        $dlg2.Description = '选择下载临时目录（建议与 Mods 同一块盘，留空则自动用 Mods 所在盘）'
        try { if ($tbTemp.Text -and (Test-Path -LiteralPath $tbTemp.Text)) { $dlg2.SelectedPath = $tbTemp.Text } } catch {}
        if ($dlg2.ShowDialog($script:Form) -eq [System.Windows.Forms.DialogResult]::OK) { $tbTemp.Text = $dlg2.SelectedPath }
    })
    $btnBakOpen.Add_Click({
        try { Open-FolderPath (Get-ModBackupRoot) } catch { Write-Log ('打开备份目录异常: ' + $_.Exception.Message) }
    })
    $btnBakClean2.Add_Click({
        $d = 0
        if (-not [int]::TryParse($tbDays.Text.Trim(), [ref]$d)) { $d = [int]$script:Settings.backupKeepDays }
        $r = Invoke-BackupCleanup $d
        Show-InfoBox ('已按「保留 {0} 天」清理备份。' + "

" + '删除：{1} 项' + "
" + '保留：{2} 项' + "
" + '释放：{3} MB' + "
" + '失败：{4} 项') -f $r.days, $r.removed, $r.kept, $r.freedMB, $r.failed '清理过期备份' 'Information'
    })
    $btnBakWipe.Add_Click({
        $n = @(Get-BackupEntries).Count
        if ($n -eq 0) { Show-InfoBox '备份目录现在是空的。' '清空备份' 'Information'; return }
        $mb = Get-BackupTotalMB
        if (-not (Confirm-Box ('备份目录里有 {0} 项，共 {1} MB。' + "

" + '全部删除后无法恢复，确定清空吗？' -f $n, $mb))) { return }
        $r = Clear-AllBackups
        Show-InfoBox ('已清空备份，删除 {0} 项，释放 {1} MB。' -f $r.removed, $r.freedMB) '清空备份' 'Information'
    })

    Scale-ZzzDialog $f
    if ($f.ShowDialog($script:Form) -ne [System.Windows.Forms.DialogResult]::OK) { return }
    $mp = $tbMods.Text.Trim()
    if (-not $mp) { Show-InfoBox 'Mods 文件夹不能为空' '设置' 'Warning'; return }
    if (-not (Test-Path -LiteralPath $mp)) {
        try { New-Item -ItemType Directory -Path $mp -Force | Out-Null }
        catch { Show-InfoBox ('无法创建该文件夹：' + $_.Exception.Message) '设置' 'Error'; return }
    }
    try {
        $syncResult = Set-ZzmiLauncherModsPath $mp ([string]$script:Settings.launchGame.exe)
        $mp = [string]$syncResult.ModsPath
        $script:Settings.modsPath = $mp
    } catch { Show-InfoBox ('Mods 路径未保存：' + $_.Exception.Message) '设置' 'Error'; return }
    $script:Settings.tempDir = $tbTemp.Text.Trim()
    $selectedProfile = @('1920x1080', '2560x1440', '3840x2160')[[Math]::Max(0, $cmbScale.SelectedIndex)]
    $script:Settings.windowProfile = $selectedProfile
    $keep = 0
    if ([int]::TryParse($tbDays.Text.Trim(), [ref]$keep) -and $keep -ge 0 -and $keep -le 3650) { $script:Settings.backupKeepDays = $keep }
    else { Show-InfoBox '备份保留天数需要填 0~3650 的整数（0 = 不自动删除）。' '设置' 'Warning'; return }
    # 路径已在上方同步到 ZZMI，不再让玩家保存一个游戏实际不会读取的目录。
    Save-Settings
    Set-MainWindowProfile $selectedProfile $false
    Update-List
    $msgSaved = '已保存。' + "
" + 'Mods 文件夹：' + $mp + "
" + '下载临时目录：' + (Get-WorkTempDir) + "
" + '备份目录：' + (Get-ModBackupRoot) + "
" + '备份保留：' + $(if ($script:Settings.backupKeepDays -gt 0) { [string]$script:Settings.backupKeepDays + ' 天（超期自动删除）' } else { '不自动删除' })
    $msgSaved += "
" + [string]$syncResult.Message
    Show-InfoBox $msgSaved '设置' 'Information'
}

function Get-RoundPath([System.Drawing.Rectangle]$r, [int]$rad) {
    if ($rad -lt 1) { $rad = 1 }
    if ($rad * 2 -gt $r.Height) { $rad = [int]($r.Height / 2) }
    if ($rad * 2 -gt $r.Width) { $rad = [int]($r.Width / 2) }
    $p = New-Object System.Drawing.Drawing2D.GraphicsPath
    $d = $rad * 2
    $p.AddArc($r.X, $r.Y, $d, $d, 180, 90)
    $p.AddArc(($r.Right - $d), $r.Y, $d, $d, 270, 90)
    $p.AddArc(($r.Right - $d), ($r.Bottom - $d), $d, $d, 0, 90)
    $p.AddArc($r.X, ($r.Bottom - $d), $d, $d, 90, 90)
    $p.CloseFigure()
    return $p
}

# ============================================================================
#  窗口背景：默认「橙色渐变」，也可以选图片或视频（静音循环，逐帧抓取）
#  画法：先把背景预合成成一张跟窗口一样大的位图（BgFrame），
#        各个容器在 Paint 里把它按自己的窗口位置裁一段贴上去，
#        这样窗口里所有留白处都透出同一张背景，卡片照旧是实心浮在上面。
# ============================================================================
$script:BgKind        = 'gradient'
$script:BgPath        = ''
$script:BgScrim       = 15
# 所有"框"（工具栏 / 下载条 / 切换条 / 搜索条 / 侧栏 / 状态栏）统一压暗量：
# 同一张模糊桌面 + 同一层黑，界面才像一整块磨砂玻璃，而不是几块死黑糊在上面
$script:GlassScrim    = 58
$script:BgFrame       = $null
$script:BgFrameDeep   = $null
$script:BgFrameX      = $null
$script:BgFrameY      = $null
$script:BgRefresh     = $false
$script:BgBusy        = $false
$script:BgVideoBusy   = $false
$script:BgScrimAt     = -1
$script:BgFpsCount    = 0
$script:BgFpsClock    = $null
$script:BgComposeMs   = 0.0
$script:BgPaintMs     = 0.0
$script:BgGlassAt     = 0
$script:BgPaintN      = 0
$script:BgFrameW      = 0
$script:BgFrameH      = 0
$script:BgImage       = $null
$script:BgImageStream = $null
$script:BgVideoFrame  = $null
$script:BgVideoBmp    = $null
$script:BgVideoMp     = $null
$script:BgVideoTimer  = $null
$script:BgRtb         = $null
$script:BgVisual      = $null
$script:BgBytes       = $null
$script:BgDecW        = 0
$script:BgDecH        = 0
$script:BgPipe          = $null
$script:BgPipeResizeAt  = 0
$script:BgFfmpegPath    = ''
$script:BgFfmpegChecked = $false
$script:BgVideoMode     = ''
$script:BgSurfaces    = @()
$script:BgResizeTimer = $null
$script:BgIdleSkip     = 0
# 背景动效开关（默认关）：关＝视频只抽一帧当静态底，整幅画面钉在窗口正中，不跟时间动、不上下滑
$script:BgMotion       = $false
$script:BgStill        = $null
$script:BgStillStream  = $null
# 视频自带的上下胶片黑边框（先裁掉再铺满，否则窗口上下会留两条黑带）
$script:BgCropPath     = ''
$script:BgCropL        = 0
$script:BgCropT        = 0
$script:BgCropW        = 0
$script:BgCropH        = 0

function Draw-BgCover([System.Drawing.Graphics]$g, [System.Drawing.Image]$img, [int]$w, [int]$h) {
    if (-not $img -or $w -lt 2 -or $h -lt 2) { return }
    $iw = [double]$img.Width; $ih = [double]$img.Height
    if ($iw -lt 1 -or $ih -lt 1) { return }
    # cover：等比放大到铺满，多出来的部分居中裁掉
    $s = [Math]::Max($w / $iw, $h / $ih)
    $dw = [int][Math]::Ceiling($iw * $s)
    $dh = [int][Math]::Ceiling($ih * $s)
    $dx = [int](($w - $dw) / 2)
    $dy = [int](($h - $dh) / 2)
    # 图片/视频帧一律高质量重采样：缩小时不要糊、放大时不要糊成马赛克
    $im = $g.InterpolationMode; $po = $g.PixelOffsetMode; $cq = $g.CompositingQuality
    try {
        $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
        $g.CompositingQuality = [System.Drawing.Drawing2D.CompositingQuality]::HighQuality
        $g.DrawImage($img, (New-Object System.Drawing.Rectangle($dx, $dy, $dw, $dh)))
    } finally {
        $g.InterpolationMode = $im; $g.PixelOffsetMode = $po; $g.CompositingQuality = $cq
    }
}

function Draw-BgGradient([System.Drawing.Graphics]$g, [int]$w, [int]$h) {
    $rect = New-Object System.Drawing.Rectangle(0, 0, $w, $h)
    # 1) 竖向主渐变：上亮橙 → 中部绝区零橙 → 下部深褐 → 底部近黑
    $cT = [System.Drawing.Color]::FromArgb(255, 255, 132, 26)
    $cM = [System.Drawing.Color]::FromArgb(255, 206, 70, 0)
    $cB = [System.Drawing.Color]::FromArgb(255, 74, 20, 2)
    $cE = [System.Drawing.Color]::FromArgb(255, 16, 5, 3)
    $br = New-Object System.Drawing.Drawing2D.LinearGradientBrush($rect, $cT, $cE, 90.0)
    $blend = New-Object System.Drawing.Drawing2D.ColorBlend(4)
    $blend.Colors = @($cT, $cM, $cB, $cE)
    $blend.Positions = @(0.0, 0.30, 0.62, 1.0)
    $br.InterpolationColors = $blend
    $g.FillRectangle($br, $rect)
    $br.Dispose()
    # 2) 左上柔光（径向渐隐的高光团）
    $cx = 0.30 * $w; $cy = 0.26 * $h
    $rx = 0.62 * $w; $ry = 0.50 * $h
    $gp = New-Object System.Drawing.Drawing2D.GraphicsPath
    $gp.AddEllipse(($cx - $rx), ($cy - $ry), ($rx * 2), ($ry * 2))
    $pg = New-Object System.Drawing.Drawing2D.PathGradientBrush($gp)
    $pg.CenterPoint = New-Object System.Drawing.PointF($cx, $cy)
    $pg.CenterColor = [System.Drawing.Color]::FromArgb(190, 255, 190, 110)
    $pg.SurroundColors = @([System.Drawing.Color]::FromArgb(0, 255, 140, 40))
    $g.FillPath($pg, $gp)
    $pg.Dispose(); $gp.Dispose()
    # 3) 45° 极细斜纹，呼应界面底板的碳纤质感
    $pen = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(16, 255, 255, 255), 1)
    for ($x = -$h; $x -lt ($w + $h); $x += 38) { $g.DrawLine($pen, $x, 0, ($x + $h), $h) }
    $pen.Dispose()
}

# 画一张完整背景（内容 + 遮罩），窗口背景与设置里的预览都走它
function Draw-BgScene([System.Drawing.Graphics]$g, [int]$w, [int]$h) {
    # 桌面模糊：合成好的帧本身就是"模糊+压暗"的，直接缩放铺满
    if ($script:BgKind -eq 'blur' -and $script:BgFrame) {
        Draw-BgCover $g $script:BgFrame $w $h
        return
    }
    $g.Clear([System.Drawing.Color]::FromArgb(255, 14, 5, 2))
    if ($script:BgKind -eq 'image' -and $script:BgImage) { Draw-BgCover $g $script:BgImage $w $h }
    elseif ($script:BgKind -eq 'video' -and $script:BgStill) { Draw-BgCover $g $script:BgStill $w $h }
    elseif ($script:BgKind -eq 'video' -and $script:BgVideoFrame) { Draw-BgCover $g $script:BgVideoFrame $w $h }
    elseif ($script:BgKind -eq 'gradient') { Draw-BgGradient $g $w $h }
    else {
        # 视频还没解出第一帧（ffmpeg 启动 + 扫黑边要一两秒）：先铺深蓝黑占位。
        # 以前这条兜底走的是橙色渐变，启动那一下就会有区块闪成橙色，
        # 玻璃底图也是照这张橙图烘的，所以"部分区域变橙"一直散不掉
        $sbWait = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 12, 15, 20))
        $g.FillRectangle($sbWait, 0, 0, $w, $h)
        $sbWait.Dispose()
    }
    $eff = [int]$script:BgScrim
    if ($script:BgKind -eq 'gradient') { $eff = [int]([Math]::Round($eff * 0.5)) }   # 渐变本身已经压暗，遮罩减半
    if ($eff -gt 0) {
        $a = [int]([Math]::Round(255 * ($eff / 100.0)))
        if ($a -gt 255) { $a = 255 }
        $sb = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb($a, 0, 0, 0))
        $g.FillRectangle($sb, 0, 0, $w, $h)
        $sb.Dispose()
    }
}

# 桌面透明/抓屏背景已整段摘除，归档在 <程序目录>\archive\透明桌面-已停用\桌面透明-原代码存档.ps1
# 这里原来有：ZzzCapture 类型 + Get-BgWallpaper / New-BgDesktopSnapshot / New-BgBehindSnapshot
# / Update-BgBlurFrame / Update-BgLiveFrame / Start-BgLive / Stop-BgLive / Test-BgGeometryChanged

function Update-BgFrame {
    if (-not $script:Form -or $script:Form.IsDisposed) { return }
    try {
        $W = [int]$script:Form.ClientSize.Width
        $H = [int]$script:Form.ClientSize.Height
        if ($W -lt 80 -or $H -lt 60) { return }
        # 桌面透明/桌面抓屏背景已停用（2026-12-08）：
        # 抓屏/放大镜/亚克力那套在这台机器上没法做到"实时且不闪"，整块功能连同试验程序
        # 全部归档在 <程序目录>\archive\透明桌面-已停用\ 里；这里不再有任何抓屏调用。
        # 统一按窗口尺寸合成：绘制时就是 1:1 贴图，最省 CPU（视频只在合成这一步缩放一次）
        $fw = $W
        $fh = $H
        if (-not $script:BgFrame -or $script:BgFrame.Width -ne $fw -or $script:BgFrame.Height -ne $fh) {
            # 同上：旧帧交给 GC，别在重绘期间 Dispose
            $script:BgFrame = New-Object System.Drawing.Bitmap($fw, $fh, [System.Drawing.Imaging.PixelFormat]::Format32bppPArgb)
        }
        $script:BgFrameW = $W
        $script:BgFrameH = $H
        $g = [System.Drawing.Graphics]::FromImage($script:BgFrame)
        try {
            # 视频是动态的，缩放用最便宜的档位，别在背景上烧 CPU
            if ($script:BgKind -eq 'video') {
                $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::Bilinear
                $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighSpeed
            } else {
                $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
                $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
            }
            Draw-BgScene $g $fw $fh
        } finally { $g.Dispose() }
        # 卡片/分区标题补背景用（重建位图后必须同步，否则卡片还在画上一张）
        if ('ZzzBackdrop' -as [type]) {
            try { [ZzzBackdrop]::Image = $script:BgFrame; if (-not [ZzzBackdrop]::Form) { [ZzzBackdrop]::Form = $script:Form } } catch {}
        }
        Update-BgGlass -Force
    } catch { Write-Log ('背景合成失败: ' + $_.Exception.Message) }
}

# 玻璃条/玻璃面板用的"烘好的玻璃底图"：从当前背景帧模糊+压暗一张，整窗共用同一张，
# 所以工具栏/侧栏/列表行之间永远没有接缝。以前这张图只在"桌面模糊"模式下生成，
# 现在背景换成视频/图片也照样烘（约 1 秒一次，约 30ms，占一个核的 3%）。
function Update-BgGlass([switch]$Force) {
    if (-not ('ZzzBlur' -as [type])) { return }
    if (-not ('ZzzBackdrop' -as [type])) { return }
    $f = $script:BgFrame
    if (-not $f) { return }
    $now = [Environment]::TickCount
    if (-not $Force -and $script:BgGlassAt -ne 0 -and (($now - $script:BgGlassAt) -lt 1500)) { return }
    $script:BgGlassAt = $now
    try {
        # 必须和窗口同尺寸：贴图按 1:1 像素坐标取源，尺寸不一致会画错位（出现过竖条和重影）
        $b = [ZzzBlur]::Make($f, $f.Width, $f.Height, 14, 84, 0.14)
        # 玻璃面保留视频的明暗层次（以前压到 16..92，整窗基本是黑的，看不出背景视频）
        $t = [ZzzBlur]::Tint($b, 12, 150, 0.9)
        [ZzzBackdrop]::Glass = $t
        if (-not [ZzzBackdrop]::Form) { [ZzzBackdrop]::Form = $script:Form }
        # 玻璃底图换了，玻璃条必须重画：否则会永远停在启动时烘的那张（那时还没视频帧，是橙色渐变）
        try {
            foreach ($bc in $script:BgGlassBars) {
                if ($bc -and -not $bc.IsDisposed -and $bc.Visible) { $bc.Invalidate() }
            }
        } catch {}
    } catch { Write-Log ('玻璃底图烘焙失败: ' + $_.Exception.Message) }
}

# 某个容器把自己那块背景贴出来（坐标换算到窗口客户区，所以滚动时背景不跟着动）
# 注意：只贴本控件对应的那一小块。整张背景每次都画一遍的话，7 个容器就是 7 次全屏拷贝，
# 视频背景时能把一个核吃满。
function Paint-AppBackdrop([System.Drawing.Graphics]$g, $ctrl, $frame = $null, [int]$darken = 0) {
    if (-not $script:BgFrame -or -not $script:Form -or $script:BgFrameW -le 0) { return }
    $src = if ($frame) { $frame } else { $script:BgFrame }
    if (-not $src) { return }
    try {
        $cw = [int]$ctrl.ClientSize.Width
        $ch = [int]$ctrl.ClientSize.Height
        if ($cw -le 0 -or $ch -le 0) { return }
        $org = $script:Form.PointToScreen([System.Drawing.Point]::Empty)
        $cp = $ctrl.PointToScreen([System.Drawing.Point]::Empty)
        $sx = [int]($cp.X - $org.X)
        $sy = [int]($cp.Y - $org.Y)
        $dx = 0; $dy = 0; $w = $cw; $h = $ch
        if ($sx -lt 0) { $dx = -$sx; $w += $sx; $sx = 0 }
        if ($sy -lt 0) { $dy = -$sy; $h += $sy; $sy = 0 }
        if (($sx + $w) -gt $script:BgFrameW) { $w = $script:BgFrameW - $sx }
        if (($sy + $h) -gt $script:BgFrameH) { $h = $script:BgFrameH - $sy }
        if ($w -le 0 -or $h -le 0) { return }
        $srcR = New-Object System.Drawing.Rectangle($sx, $sy, $w, $h)
        $dstR = New-Object System.Drawing.Rectangle($dx, $dy, $w, $h)
        if ($src.Width -eq $script:BgFrameW -and $src.Height -eq $script:BgFrameH) {
            $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::NearestNeighbor
            $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::None
        } else {
            $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::Bilinear
            $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::Half
        }
        # 背景帧本身是不透明的：直接覆盖写，省掉逐像素 alpha 混合（快 2~3 倍）
        $cm = $g.CompositingMode
        $g.CompositingMode = [System.Drawing.Drawing2D.CompositingMode]::SourceCopy
        $tk = [System.Diagnostics.Stopwatch]::GetTimestamp()
        $g.DrawImage($src, $dstR, $srcR, [System.Drawing.GraphicsUnit]::Pixel)
        if ($script:BgKind -eq 'video') { $script:BgPaintMs = $script:BgPaintMs + ([System.Diagnostics.Stopwatch]::GetTimestamp() - $tk) * 1000.0 / [System.Diagnostics.Stopwatch]::Frequency; $script:BgPaintN = [int]$script:BgPaintN + 1 }
        $g.CompositingMode = $cm
        if ($darken -gt 0) {
            $sb = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb($darken, 0, 0, 0))
            $g.FillRectangle($sb, 0, 0, $cw, $ch)
            $sb.Dispose()
        }
    } catch {}
}

# 给"不好整体做透明"的小控件（列表行、标签）画一块：更深的模糊背景 + 半透明黑
function Paint-BgPlateRect([System.Drawing.Graphics]$g, $ctrl, [System.Drawing.Rectangle]$r, [int]$alpha) {
    if ($r.Width -le 0 -or $r.Height -le 0) { return }
    # 和身下那层用同一张背景、同一个压暗量：行与行之间、行与空白处才接得上
    $done = $false
    if ('ZzzBackdrop' -as [type]) {
        try {
            $gimg = [ZzzBackdrop]::Glass
            if (-not $gimg) { $gimg = [ZzzBackdrop]::Image }
            $done = [ZzzBackdrop]::PaintSlice($g, $ctrl, $gimg, $r, 0)
        } catch { $done = $false }
    }
    if ($done) { return }
    $src = $script:BgFrame
    $done = $false
    if ($src -and $script:Form) {
        try {
            $org = $script:Form.PointToScreen([System.Drawing.Point]::Empty)
            $cp = $ctrl.PointToScreen([System.Drawing.Point]::Empty)
            $sx = [int]($cp.X - $org.X) + $r.X
            $sy = [int]($cp.Y - $org.Y) + $r.Y
            $dw = $r.Width; $dh = $r.Height
            $dx = 0; $dy = 0
            if ($sx -lt 0) { $dx = -$sx; $dw += $sx; $sx = 0 }
            if ($sy -lt 0) { $dy = -$sy; $dh += $sy; $sy = 0 }
            if ($sy + $dh -gt $script:BgFrameH) { $dh = $script:BgFrameH - $sy }
            if ($sx + $dw -gt $script:BgFrameW) { $dw = $script:BgFrameW - $sx }
            if ($dw -gt 0 -and $dh -gt 0) {
                $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::NearestNeighbor
                $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::None
                $g.DrawImage($src,
                    (New-Object System.Drawing.Rectangle(($r.X + $dx), ($r.Y + $dy), $dw, $dh)),
                    (New-Object System.Drawing.Rectangle($sx, $sy, $dw, $dh)),
                    [System.Drawing.GraphicsUnit]::Pixel)
                $done = $true
            }
        } catch { $done = $false }
    }
    if (-not $done) {
        $sb = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 16, 16, 19))
        $g.FillRectangle($sb, $r); $sb.Dispose()
    }
    if ($alpha -gt 0) {
        $sb = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb($alpha, 0, 0, 0))
        $g.FillRectangle($sb, $r); $sb.Dispose()
    }
}

function Invalidate-BgSurfaces([switch]$Deep) {
    $targets = if ($Deep) { @($script:BgSurfaces) } else { @($script:BgHot) }
    foreach ($c in $targets) {
        if (-not $c -or $c.IsDisposed) { continue }
        # 隐藏页里的容器不重画（Visible 会把父链上的隐藏算进来）
        if (-not $c.Visible) { continue }
        try { $c.Invalidate([bool]$Deep) } catch {}
    }
}

function Stop-BgVideo {
    $script:BgGlassSeeded = $false
    if ($script:BgVideoTimer) { try { $script:BgVideoTimer.Stop() } catch {} }
    if ($script:BgPipe) { try { $script:BgPipe.Dispose() } catch {} }
    $script:BgPipe = $null
    $script:BgPipeResizeAt = 0
    $script:BgVideoMode = ''
    if ($script:BgVideoMp) {
        try { $script:BgVideoMp.Stop() } catch {}
        try { $script:BgVideoMp.Close() } catch {}
        $script:BgVideoMp = $null
    }
    if ($script:BgVideoBmp) { try { $script:BgVideoBmp.Dispose() } catch {} }
    $script:BgVideoBmp = $null
    $script:BgVideoFrame = $null
    $script:BgRtb = $null
    $script:BgVisual = $null
    $script:BgBytes = $null
    $script:BgDecW = 0
    $script:BgDecH = 0
}

function Get-BgFfmpeg {
    if ($script:BgFfmpegChecked) { return $script:BgFfmpegPath }
    $script:BgFfmpegChecked = $true
    $cand = New-Object System.Collections.ArrayList
    try { $c = (Get-Command 'ffmpeg.exe' -ErrorAction SilentlyContinue); if ($c) { [void]$cand.Add($c.Source) } } catch {}
    [void]$cand.Add((Join-Path $script:AppDir 'ffmpeg.exe'))
    @('C:\Program Files\Jellyfin\Server\ffmpeg.exe',
      'C:\Program Files\Virtual Desktop Streamer\ffmpeg.exe',
      'C:\ffmpeg\bin\ffmpeg.exe') | ForEach-Object { [void]$cand.Add($_) }
    foreach ($f in $cand) {
        if ($f -and (Test-Path -LiteralPath $f)) { $script:BgFfmpegPath = $f; return $f }
    }
    $script:BgFfmpegPath = ''
    return ''
}

# 静态背景：用 ffmpeg 从视频里抽一帧（第 4 秒，跳过片头黑场）当底图，
# 缓存到程序目录 bg-still.png；源文件路径/大小/时间戳没变就复用，不再解码。
# 抽出来的这一帧只按 cover 居中贴一次，永远不动，所以不会再出现画面慢慢上下移。
function Get-BgStillFrame([string]$path) {
    if ($script:BgStill) { try { $script:BgStill.Dispose() } catch {} }
    $script:BgStill = $null
    if ($script:BgStillStream) { try { $script:BgStillStream.Dispose() } catch {} }
    $script:BgStillStream = $null
    if (-not $path) { return $null }
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    $cache = Join-Path $script:AppDir 'bg-still.png'
    $meta = Join-Path $script:AppDir 'bg-still.txt'
    $key = ''
    try {
        $it = Get-Item -LiteralPath $path
        $key = $path + '|' + $it.Length + '|' + $it.LastWriteTimeUtc.Ticks
    } catch { return $null }
    $ok = $false
    if ((Test-Path -LiteralPath $cache) -and (Test-Path -LiteralPath $meta)) {
        try {
            $old = Get-Content -LiteralPath $meta -Raw -Encoding UTF8
            if (([string]$old).Trim() -eq $key) { $ok = $true }
        } catch {}
    }
    if (-not $ok) {
        $ff = Get-BgFfmpeg
        if (-not $ff) { Write-Log '静态背景抽取失败: 没有找到 ffmpeg'; return $null }
        try { if (Test-Path -LiteralPath $cache) { Remove-Item -LiteralPath $cache -Force -ErrorAction SilentlyContinue } } catch {}
        $args2 = @(
            ('-hide_banner -loglevel error -y -ss 4 -i "' + $path + '" -frames:v 1 -vf "scale=1920:-2:flags=bicubic" "' + $cache + '"'),
            ('-hide_banner -loglevel error -y -i "' + $path + '" -frames:v 1 -vf "scale=1920:-2:flags=bicubic" "' + $cache + '"')
        )
        foreach ($arg in $args2) {
            if (Test-Path -LiteralPath $cache) { break }
            try {
                $psi = New-Object System.Diagnostics.ProcessStartInfo($ff, $arg)
                $psi.UseShellExecute = $false
                $psi.CreateNoWindow = $true
                $pr = [System.Diagnostics.Process]::Start($psi)
                try { $pr.WaitForExit(12000) | Out-Null } catch {}
                try { if (-not $pr.HasExited) { $pr.Kill() } } catch {}
                try { $pr.Dispose() } catch {}
            } catch { Write-Log ('静态背景抽取失败: ' + $_.Exception.Message) }
        }
        if (-not (Test-Path -LiteralPath $cache)) { Write-Log '静态背景抽取失败: ffmpeg 没有产出图片'; return $null }
        try { Write-Utf8NoBom $meta $key } catch {}
    }
    try {
        $ms = New-Object System.IO.MemoryStream(, ([IO.File]::ReadAllBytes($cache)))
        $img = [System.Drawing.Image]::FromStream($ms)
        $script:BgStill = $img
        $script:BgStillStream = $ms
        Write-Log ('静态背景已就绪: ' + $img.Width + 'x' + $img.Height + ' 源=' + $path)
        return $img
    } catch {
        Write-Log ('静态背景读取失败: ' + $_.Exception.Message)
        return $null
    }
}

# 量视频自带黑边：抽一帧缩到 480 宽，逐行算亮度找有效画面band（这套 fairy 壁纸上下各有一大段黑边，
# 里面有亮一点的齿孔，ffmpeg 的 cropdetect 只认左右 36px 的暗边，抓不到上下，所以自己扫行）。
# 只接受"上下各裁掉一圈、且基本居中、留下 55%~97% 高度"的结果，正常视频一律不裁。
function Get-BgVideoCrop([string]$path, [int]$vw, [int]$vh) {
    $script:BgCropPath = [string]$path
    $script:BgCropL = 0; $script:BgCropT = 0; $script:BgCropW = 0; $script:BgCropH = 0
    if (-not $path -or $vw -lt 64 -or $vh -lt 64) { return }
    $ff = Get-BgFfmpeg
    if (-not $ff) { return }
    $tmp = Join-Path $env:TEMP ('zzz-bgcrop-' + [int]$PID + '.png')
    try { if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue } } catch {}
    try {
        $arg = '-hide_banner -loglevel error -y -ss 3 -i "' + $path + '" -frames:v 1 -vf "scale=480:-2" "' + $tmp + '"'
        $psi = New-Object System.Diagnostics.ProcessStartInfo($ff, $arg)
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $pr = [System.Diagnostics.Process]::Start($psi)
        try { $pr.WaitForExit(8000) | Out-Null } catch {}
        try { if (-not $pr.HasExited) { $pr.Kill() } } catch {}
        try { $pr.Dispose() } catch {}
    } catch { return }
    if (-not (Test-Path -LiteralPath $tmp)) { return }
    $sw = 0; $sh = 0; $rows = $null
    try {
        if (-not ('System.Drawing.Bitmap' -as [type])) { Add-Type -AssemblyName System.Drawing }
        $bmp = [System.Drawing.Bitmap]::FromFile($tmp)
        $sw = $bmp.Width; $sh = $bmp.Height
        $bd = $bmp.LockBits((New-Object System.Drawing.Rectangle(0, 0, $sw, $sh)), [System.Drawing.Imaging.ImageLockMode]::ReadOnly, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
        $stride = $bd.Stride
        $buf = New-Object byte[] ($stride * $sh)
        [System.Runtime.InteropServices.Marshal]::Copy($bd.Scan0, $buf, 0, $buf.Length)
        $bmp.UnlockBits($bd)
        $bmp.Dispose()
        $rows = New-Object double[] $sh
        for ($y = 0; $y -lt $sh; $y++) {
            $sum = 0.0; $n = 0
            $rowBase = $y * $stride
            for ($x = 0; $x -lt $sw; $x += 4) {
                $i = $rowBase + $x * 4
                $sum += ($buf[$i + 2] + $buf[$i + 1] + $buf[$i]) / 3.0
                $n++
            }
            if ($n -gt 0) { $rows[$y] = $sum / $n }
        }
    } catch {
        try { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue } catch {}
        return
    }
    try { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue } catch {}
    if ($sh -lt 40) { return }
    $thr = 20.0
    $need = [int][Math]::Max(6, [Math]::Round($sh * 0.03))
    $top = -1
    for ($y = 0; $y -le ($sh - $need); $y++) {
        $good = $true
        for ($k = 0; $k -lt $need; $k++) { if ($rows[$y + $k] -lt $thr) { $good = $false; break } }
        if ($good) { $top = $y; break }
    }
    $bot = -1
    for ($y = $sh - 1; $y -ge ($need - 1); $y--) {
        $good = $true
        for ($k = 0; $k -lt $need; $k++) { if ($rows[$y - $k] -lt $thr) { $good = $false; break } }
        if ($good) { $bot = $y; break }
    }
    if ($top -lt 0 -or $bot -lt 0 -or $bot -le $top) { return }
    $chS = $bot - $top + 1
    if ($chS -lt [int]($sh * 0.55) -or $chS -gt [int]($sh * 0.97)) { return }
    $syS = [int](($sh - $chS) / 2)
    if ([Math]::Abs($top - $syS) -gt [int]($sh * 0.08)) { return }
    # 换算回源像素，再往里收 2 像素，别贴到黑边边缘；crop 要求偶数
    $k2 = $vh / [double]$sh
    $ty = [int][Math]::Round(($top + 2) * $k2)
    $by = [int][Math]::Round(($bot - 1) * $k2)
    if (($ty % 2) -ne 0) { $ty = $ty + 1 }
    if (($by % 2) -ne 0) { $by = $by - 1 }
    $chh = $by - $ty + 1
    if ($chh -lt [int]($vh * 0.5) -or $chh -gt $vh) { return }
    $script:BgCropL = 0
    $script:BgCropT = $ty
    $script:BgCropW = $vw
    $script:BgCropH = $chh
    Write-Log ('视频有效画面框: ' + $vw + 'x' + $chh + ' @0,' + $ty + '（源 ' + $vw + 'x' + $vh + '，上下黑边已裁）')
}
function Start-BgVideoPipe([string]$path, [int]$W, [int]$H) {
    $ff = Get-BgFfmpeg
    if (-not $ff) { return $false }
    if (-not ('ZzzVideoPipe' -as [type])) { return $false }
    if ($W -lt 80 -or $H -lt 60) { return $false }
    $k = [Math]::Round(1 - ([int]$script:BgScrim / 100.0), 3)
    # 源尺寸探测（48ms 左右）：源比窗口大时直接裁切，零重采样 = 原画质
    $vw = 0; $vh = 0
    try {
        $psi = New-Object System.Diagnostics.ProcessStartInfo($ff, ('-hide_banner -i "' + $path + '"'))
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $psi.RedirectStandardError = $true
        $psi.RedirectStandardOutput = $true
        $pr = [System.Diagnostics.Process]::Start($psi)
        $txt = $pr.StandardError.ReadToEnd()
        try { $pr.WaitForExit(3000) | Out-Null } catch {}
        try { if (-not $pr.HasExited) { $pr.Kill() } } catch {}
        try { $pr.Dispose() } catch {}
        if ($txt -match 'Video:.*?(\d{2,5})x(\d{2,5})') { $vw = [int]$Matches[1]; $vh = [int]$Matches[2] }
    } catch {}
    if ($script:BgCropPath -ne [string]$path) { Get-BgVideoCrop $path $vw $vh }
    # 先裁掉视频自带的黑边，再按 cover 铺满窗口：这样上下不会留两条黑带
    $pre = ''
    if ($script:BgCropW -gt 0 -and $script:BgCropH -gt 0 -and $script:BgCropW -le $vw -and $script:BgCropH -le $vh) {
        $pre = 'crop=' + $script:BgCropW + ':' + $script:BgCropH + ':' + $script:BgCropL + ':' + $script:BgCropT + ','
        $vw = $script:BgCropW
        $vh = $script:BgCropH
    }
    if ($vw -ge $W -and $vh -ge $H -and $vw -gt 0) {
        $vf = $pre + 'crop=' + $W + ':' + $H
    } else {
        $vf = $pre + 'scale=' + $W + ':' + $H + ':force_original_aspect_ratio=increase:flags=bicubic,crop=' + $W + ':' + $H
    }
    # 背景视频普遍偏暗（这套 fairy 壁纸大面积近黑），先提一档gamma再压遮罩，
    # 不然铺到窗口上整片看着像没背景；只改亮度曲线，不动构图也不动位置
    # 注意 ffmpeg 的 eq gamma 大于 1 才是变亮
    $vf += ',eq=gamma=1.35:brightness=0.03:saturation=1.08'
    $vf += ',format=bgra'
    # 压暗用 lutrgb（查表，几乎不耗 CPU），比 colorchannelmixer 省 2/3 解码开销
    if ($k -lt 0.999) {
        $kk = [string]::Format([Globalization.CultureInfo]::InvariantCulture, '{0:0.###}', $k)
        $vf += ",lutrgb=r='val*$kk':g='val*$kk':b='val*$kk'"
    }
    $arg = '-hide_banner -loglevel error -nostdin -stream_loop -1 -re -i "' + $path + '" -an -sn -r 20 -vf "' + $vf + '" -f rawvideo pipe:1'
    try {
        $pipe = New-Object ZzzVideoPipe($ff, $arg, $W, $H)
    } catch {
        Write-Log ('视频管线启动失败: ' + $_.Exception.Message)
        return $false
    }
    Start-Sleep -Milliseconds 350
    if (-not $pipe.Alive -and $pipe.Frames -eq 0) {
        Write-Log ('视频管线无输出（' + $ff + '），回退 WPF 软解: ' + [string]$pipe.LastError)
        try { $pipe.Dispose() } catch {}
        return $false
    }
    $script:BgPipe = $pipe
    $script:BgVideoMode = 'pipe'
    return $true
}

function Start-BgVideo([string]$path) {
    Stop-BgVideo
    $W = [int]$script:Form.ClientSize.Width
    $H = [int]$script:Form.ClientSize.Height
    $ok = $false
    if (Start-BgVideoPipe $path $W $H) { $ok = $true }
    if (-not $ok) {
        try {
            Add-Type -AssemblyName PresentationCore -ErrorAction Stop
            Add-Type -AssemblyName WindowsBase -ErrorAction Stop
        } catch {
            Write-Log ('视频背景不可用（WPF 媒体组件加载失败）: ' + $_.Exception.Message)
            return $false
        }
        try {
            $mp = New-Object System.Windows.Media.MediaPlayer
            $mp.Volume = 0
            $mp.IsMuted = $true
            $mp.ScrubbingEnabled = $true
            $mp.Open((New-Object System.Uri($path)))
            $mp.Play()
            $script:BgVideoMp = $mp
            $script:BgVideoMode = 'wpf'
            $ok = $true
        } catch {
            Write-Log ('视频背景启动失败: ' + $_.Exception.Message)
            return $false
        }
    }
    try {
        if (-not $script:BgVideoTimer) {
            $t = New-Object System.Windows.Forms.Timer
            # 16ms 轮询：有新帧就画（30fps 源约每两拍一帧），抖动不会整拍丢掉
            $t.Interval = 16
            $t.Add_Tick({ Update-BgVideoFrame })
            $script:BgVideoTimer = $t
        }
        $script:BgFpsCount = 0
        $script:BgFpsClock = [System.Diagnostics.Stopwatch]::StartNew()
        $script:BgVideoTimer.Start()
    } catch {}
    return $ok
}

function Update-BgVideoFrame {
    if ($script:BgVideoBusy) { return }
    if ($script:BgPipe) { Update-BgVideoFramePipe; return }
    Update-BgVideoFrameWpf
}

function Update-BgVideoFramePipe {
    $pipe = $script:BgPipe
    if (-not $pipe -or -not $script:Form) { return }
    $script:BgVideoBusy = $true
    try {
        if ($script:Form.WindowState -eq [System.Windows.Forms.FormWindowState]::Minimized) { return }
        if (-not $script:Form.Visible) { return }
        if (-not $script:Form.ContainsFocus) {
            $script:BgIdleSkip = [int]$script:BgIdleSkip + 1
            if (($script:BgIdleSkip % 4) -ne 0) { return }
        } else {
            $script:BgIdleSkip = 0
        }
        $W = [int]$script:Form.ClientSize.Width
        $H = [int]$script:Form.ClientSize.Height
        if ($W -lt 80 -or $H -lt 60) { return }
        # 窗口尺寸变了：等稳定 300ms 再重建管线（避免拖动时反复重启 ffmpeg）
        if ($pipe.Width -ne $W -or $pipe.Height -ne $H) {
            if ($script:BgPipeResizeAt -eq 0) { $script:BgPipeResizeAt = [Environment]::TickCount }
            elseif (([Environment]::TickCount - $script:BgPipeResizeAt) -gt 300) {
                $script:BgPipeResizeAt = 0
                $script:BgVideoBusy = $false
                Start-BgVideo $script:BgPath | Out-Null
                return
            }
            return
        }
        $script:BgPipeResizeAt = 0
        if (-not $script:BgFrame -or $script:BgFrame.Width -ne $W -or $script:BgFrame.Height -ne $H) { Update-BgFrame }
        if (-not $script:BgFrame -or $script:BgFrame.Width -ne $W -or $script:BgFrame.Height -ne $H) { return }
        if (-not $script:BgBytes -or $script:BgBytes.Length -ne ($W * 4 * $H)) { $script:BgBytes = New-Object byte[] ($W * 4 * $H) }
        $t0 = [System.Diagnostics.Stopwatch]::GetTimestamp()
        if (-not $pipe.TakeFrame($script:BgBytes)) { return }
        $rect = New-Object System.Drawing.Rectangle(0, 0, $W, $H)
        $bd = $script:BgFrame.LockBits($rect, [System.Drawing.Imaging.ImageLockMode]::WriteOnly, [System.Drawing.Imaging.PixelFormat]::Format32bppPArgb)
        try { [System.Runtime.InteropServices.Marshal]::Copy($script:BgBytes, 0, $bd.Scan0, $script:BgBytes.Length) }
        finally { $script:BgFrame.UnlockBits($bd) }
        $script:BgComposeMs = $script:BgComposeMs + ([System.Diagnostics.Stopwatch]::GetTimestamp() - $t0) * 1000.0 / [System.Diagnostics.Stopwatch]::Frequency
        if ('ZzzBackdrop' -as [type]) { try { [ZzzBackdrop]::Image = $script:BgFrame } catch {} }
        if (-not $script:BgGlassSeeded) {
            # 第一帧视频到手：立刻重烘玻璃（启动时烘的是占位色），否则玻璃条/侧栏会是另一套色
            $script:BgGlassSeeded = $true
            Update-BgGlass -Force
            Invalidate-BgSurfaces -Deep
            # 再整窗（含所有子控件）重画一次，把启动阶段任何用占位色画过的地方一次顶掉
            try { if ($script:Form -and -not $script:Form.IsDisposed) { $script:Form.Invalidate($true) } } catch {}
        }
        Update-BgGlass
        Invalidate-BgSurfaces
        $script:BgFpsCount = [int]$script:BgFpsCount + 1
        if ($script:BgFpsClock -and $script:BgFpsClock.ElapsedMilliseconds -ge 5000) {
            $fps = [Math]::Round($script:BgFpsCount * 1000.0 / $script:BgFpsClock.ElapsedMilliseconds, 1)
            $n = [int]$script:BgFpsCount
            $cmp = if ($n -gt 0) { [Math]::Round($script:BgComposeMs / $n, 1) } else { 0 }
            $pn = [int]$script:BgPaintN
            $pnt = if ($pn -gt 0) { [Math]::Round($script:BgPaintMs / $pn, 1) } else { 0 }
            $diagFrame = 'null'
            $diagPx = ''
            try {
                if ($script:BgFrame) {
                    $diagFrame = [string]$script:BgFrame.Width + 'x' + [string]$script:BgFrame.Height
                    $px1 = $script:BgFrame.GetPixel([int]($W / 2), [int]($H / 2))
                    $px2 = $script:BgFrame.GetPixel(10, 10)
                    $diagPx = '中=(%R1%,%G1%,%B1%) 左=(%R2%,%G2%,%B2%)'
                    $diagPx = $diagPx.Replace('%R1%', [string]$px1.R).Replace('%G1%', [string]$px1.G).Replace('%B1%', [string]$px1.B).Replace('%R2%', [string]$px2.R).Replace('%G2%', [string]$px2.G).Replace('%B2%', [string]$px2.B)
                }
            } catch { $diagPx = '像素读取失败:' + $_.Exception.Message }
            $diagGlass = if ('ZzzBackdrop' -as [type]) { [string]([bool]([ZzzBackdrop]::Glass)) } else { 'noType' }
            $diagKinds = $(if ('ZzzBackdrop' -as [type]) { 'BD' } else { '-BD' }) + ',' + $(if ('ZzzBlur' -as [type]) { 'BL' } else { '-BL' }) + ',' + $(if ('ZzzVideoPipe' -as [type]) { 'VP' } else { '-VP' })
            Write-Log ('视频背景 fps=' + $fps + ' 合成=' + $cmp + 'ms 绘制=' + $pnt + 'ms 次数=' + $pn + ' 模式=ffmpeg直读 窗口=' + $W + 'x' + $H + ' | kind=' + $script:BgKind + ' vm=' + $script:BgVideoMode + ' frame=' + $diagFrame + ' glass=' + $diagGlass + ' types=' + $diagKinds + ' ' + $diagPx)
            $script:BgFpsCount = 0
            $script:BgComposeMs = 0
            $script:BgPaintMs = 0
            $script:BgPaintN = 0
            $script:BgFpsClock.Restart()
        }
    } catch {} finally { $script:BgVideoBusy = $false }
}

function Update-BgVideoFrameWpf {
    $mp = $script:BgVideoMp
    if (-not $mp -or -not $script:Form) { return }
    if ($script:BgVideoBusy) { return }
    $script:BgVideoBusy = $true
    try {
        if ($script:Form.WindowState -eq [System.Windows.Forms.FormWindowState]::Minimized) { return }
        if (-not $script:Form.Visible) { return }
        # 窗口在后台（用户在别的程序里）时降到 ~8fps：还看得出在动，但不抢 CPU
        if (-not $script:Form.ContainsFocus) {
            $script:BgIdleSkip = [int]$script:BgIdleSkip + 1
            if (($script:BgIdleSkip % 4) -ne 0) { return }
        } else {
            $script:BgIdleSkip = 0
        }
        $vw = [int]$mp.NaturalVideoWidth
        $vh = [int]$mp.NaturalVideoHeight
        if ($vw -le 0 -or $vh -le 0) { return }
        $W = [int]$script:Form.ClientSize.Width
        $H = [int]$script:Form.ClientSize.Height
        if ($W -lt 80 -or $H -lt 60) { return }
        # 窗口尺寸变了：先让 BgFrame 重建到窗口大小
        if (-not $script:BgFrame -or $script:BgFrame.Width -ne $W -or $script:BgFrame.Height -ne $H) { Update-BgFrame }
        if (-not $script:BgFrame -or $script:BgFrame.Width -ne $W -or $script:BgFrame.Height -ne $H) { return }
        # WPF 直接把视频按 cover 铺进「窗口大小」的渲染目标（源分辨率解码，不预先降采样），
        # 压暗遮罩也画在这一层里 —— GDI+ 这边就只剩 1:1 拷贝，每帧少一次全屏填充
        if (-not $script:BgRtb -or $script:BgDecW -ne $W -or $script:BgDecH -ne $H -or $script:BgScrimAt -ne [int]$script:BgScrim) {
            $s = [Math]::Max($W / $vw, $H / $vh)
            $dw = [int][Math]::Ceiling($vw * $s)
            $dh = [int][Math]::Ceiling($vh * $s)
            $dx = [int](($W - $dw) / 2)
            $dy = [int](($H - $dh) / 2)
            $dv = New-Object System.Windows.Media.DrawingVisual
            $dc = $dv.RenderOpen()
            $dc.DrawVideo($mp, (New-Object System.Windows.Rect($dx, $dy, $dw, $dh)))
            $sa = [int]([Math]::Round(255 * ([int]$script:BgScrim / 100.0)))
            if ($sa -gt 0) {
                $brush = New-Object System.Windows.Media.SolidColorBrush([System.Windows.Media.Color]::FromArgb([byte]$sa, 0, 0, 0))
                $brush.Freeze()
                $dc.DrawRectangle($brush, $null, (New-Object System.Windows.Rect(0, 0, $W, $H)))
            }
            $dc.Close()
            $script:BgVisual = $dv
            $script:BgRtb = New-Object System.Windows.Media.Imaging.RenderTargetBitmap($W, $H, 96, 96, [System.Windows.Media.PixelFormats]::Pbgra32)
            $script:BgBytes = New-Object byte[] ($W * 4 * $H)
            $script:BgDecW = $W
            $script:BgDecH = $H
            $script:BgScrimAt = [int]$script:BgScrim
        }
        $t0 = [System.Diagnostics.Stopwatch]::GetTimestamp()
        $script:BgRtb.Render($script:BgVisual)
        $script:BgRtb.CopyPixels($script:BgBytes, ($W * 4), 0)
        $rect = New-Object System.Drawing.Rectangle(0, 0, $W, $H)
        $bd = $script:BgFrame.LockBits($rect, [System.Drawing.Imaging.ImageLockMode]::WriteOnly, [System.Drawing.Imaging.PixelFormat]::Format32bppPArgb)
        try { [System.Runtime.InteropServices.Marshal]::Copy($script:BgBytes, 0, $bd.Scan0, $script:BgBytes.Length) }
        finally { $script:BgFrame.UnlockBits($bd) }
        $script:BgComposeMs = $script:BgComposeMs + ([System.Diagnostics.Stopwatch]::GetTimestamp() - $t0) * 1000.0 / [System.Diagnostics.Stopwatch]::Frequency
        if ('ZzzBackdrop' -as [type]) { try { [ZzzBackdrop]::Image = $script:BgFrame } catch {} }
        # 循环
        try {
            $dur = $mp.NaturalDuration
            if ($dur -and $dur.HasTimeSpan) {
                $total = $dur.TimeSpan.TotalMilliseconds
                if ($total -gt 300 -and $mp.Position.TotalMilliseconds -gt ($total - 150)) {
                    $mp.Position = [TimeSpan]::Zero
                    $mp.Play()
                }
            }
        } catch {}
        Invalidate-BgSurfaces
        # 帧率自查（每 5 秒记一条）
        $script:BgFpsCount = [int]$script:BgFpsCount + 1
        if ($script:BgFpsClock -and $script:BgFpsClock.ElapsedMilliseconds -ge 5000) {
            $fps = [Math]::Round($script:BgFpsCount * 1000.0 / $script:BgFpsClock.ElapsedMilliseconds, 1)
            $n = [int]$script:BgFpsCount
            $cmp = if ($n -gt 0) { [Math]::Round($script:BgComposeMs / $n, 1) } else { 0 }
            $pnt = if ($n -gt 0) { [Math]::Round($script:BgPaintMs / $n, 1) } else { 0 }
            Write-Log ('视频背景 fps=' + $fps + ' 合成=' + $cmp + 'ms 绘制=' + $pnt + 'ms 次数=' + $script:BgPaintN + ' 源=' + $vw + 'x' + $vh + ' 窗口=' + $W + 'x' + $H)
            $script:BgFpsCount = 0
            $script:BgComposeMs = 0
            $script:BgPaintMs = 0
            $script:BgPaintN = 0
            $script:BgFpsClock.Restart()
        }
    } catch {}
    finally { $script:BgVideoBusy = $false }
}

# 换背景（切 kind / 文件 / 遮罩 / 动效），失败自动退回橙色渐变
function Set-Background([string]$kind, [string]$path, $scrim, $motion) {
    if ($null -eq $scrim) { $scrim = 52 }
    if ($null -ne $motion) { $script:BgMotion = [bool]$motion }
    $s = [int]$scrim
    if ($s -lt 0) { $s = 0 }
    if ($s -gt 85) { $s = 85 }
    $script:BgScrim = $s
    $kind = if ($kind) { ([string]$kind).ToLower() } else { 'gradient' }
    Stop-BgVideo
    if ($script:BgImage) { try { $script:BgImage.Dispose() } catch {} }
    $script:BgImage = $null
    if ($script:BgImageStream) { try { $script:BgImageStream.Dispose() } catch {} }
    $script:BgImageStream = $null
    $script:BgPath = ''
    if ($kind -ne 'video') {
        # 不播视频了就把静止底图一起放掉，别占着 8MB
        if ($script:BgStill) { try { $script:BgStill.Dispose() } catch {} }
        $script:BgStill = $null
        if ($script:BgStillStream) { try { $script:BgStillStream.Dispose() } catch {} }
        $script:BgStillStream = $null
    }
    if ($kind -eq 'image' -and $path -and (Test-Path -LiteralPath $path)) {
        try {
            # 从字节读，选中的图片不会被本程序占住
            $ms = New-Object System.IO.MemoryStream(, ([IO.File]::ReadAllBytes($path)))
            $script:BgImage = [System.Drawing.Image]::FromStream($ms)
            $script:BgImageStream = $ms
            $script:BgPath = $path
            $script:BgKind = 'image'
            Write-Log ('背景已切换为图片: ' + $path + ' (' + $script:BgImage.Width + 'x' + $script:BgImage.Height + ')')
        } catch {
            Write-Log ('图片背景加载失败: ' + $_.Exception.Message)
            $script:BgKind = 'gradient'
        }
    } elseif ($kind -eq 'video' -and $path -and (Test-Path -LiteralPath $path)) {
        $script:BgKind = 'video'
        $script:BgPath = $path
        $started = $false
        if ($script:BgMotion) {
            # 播放模式：ffmpeg 直读管线（实时视频）
            $started = Start-BgVideo $path
        } else {
            # 静止模式：只抽一帧铺满，画面钉在窗口正中不动
            $still = Get-BgStillFrame $path
            if ($still) {
                $started = $true
                Write-Log ('背景已切换为视频（静止居中，不播放）: ' + $path)
            } else {
                Write-Log '静态背景抽取不到帧，退回播放模式'
                $started = Start-BgVideo $path
            }
        }
        if (-not $started) { $script:BgKind = 'gradient'; $script:BgPath = '' }
    } elseif ($kind -eq 'blur') {
        # 桌面透明/抓屏背景已停用，老设置里的 blur 一律落到渐变
        $script:BgKind = 'gradient'
        $script:BgPath = ''
        Write-Log '桌面模糊背景已停用，改用渐变'
    } else {
        $script:BgKind = 'gradient'
    }
    Update-BgFrame
    Invalidate-BgSurfaces -Deep
}

function Set-BgScrim([int]$v) {
    if ($v -lt 0) { $v = 0 }
    if ($v -gt 85) { $v = 85 }
    $script:BgScrim = $v
    Update-BgFrame
    Invalidate-BgSurfaces -Deep
}

function Save-BackgroundSetting {
    try {
        $script:Settings.background = @{ kind = [string]$script:BgKind; path = [string]$script:BgPath; scrim = [int]$script:BgScrim; motion = [bool]$script:BgMotion }
        Save-Settings
    } catch { Write-Log ('背景设置保存失败: ' + $_.Exception.Message) }
}


function Init-Background {
    # 需要透出背景的容器（工具栏/切换条/状态栏/侧栏保持实心，看起来像浮在背景上的面板）
    $list = New-Object System.Collections.ArrayList
    $script:BgHookOk = 0
    foreach ($c in @($script:PageHost, $script:PageBrowse, $script:PageInstalled, $script:BrowseFlow, $script:Split, $script:BrowseSplit)) {
        if ($c) { [void]$list.Add($c) }
    }
    if ($script:BrowseSplit -and $script:BrowseSplit.Panel2) { [void]$list.Add($script:BrowseSplit.Panel2) }
    if ($script:Split -and $script:Split.Panel2) { [void]$list.Add($script:Split.Panel2) }
    foreach ($c in $list) {
        try { $c.Add_Paint({ $dk = 55; if ($this -eq $script:BrowseFlow) { $dk = 86 } elseif ($this -eq $script:PageBrowse -or $this -eq $script:PageHost) { $dk = 40 }; Paint-AppBackdrop $_.Graphics $this $null $dk }); $script:BgHookOk = [int]$script:BgHookOk + 1 } catch { Write-Log ('Paint钩子挂载失败 ' + $c.GetType().Name + ': ' + $_.Exception.Message) }
    }
    $script:BgSurfaces = @($list)
    # 玻璃条 / 玻璃面板：自己会画背景（OnPaintBackground），只需要在换背景时被通知重画
    $extra = New-Object System.Collections.ArrayList
    foreach ($c in @($script:ToolBar, $script:TopBar, $script:TabBar, $script:StatusStrip,
                     $script:BrowseBar, $script:BrowseBottom, $script:AgePanel,
                     $(if ($script:BrowseSplit) { $script:BrowseSplit.Panel1 }),
                     $(if ($script:Split) { $script:Split.Panel1 }))) {
        if ($c) { [void]$extra.Add($c) }
    }
    $script:BgSurfaces = @($script:BgSurfaces + $extra)
    $script:BgGlassBars = @($extra)
    Write-Log ('背景Paint钩子挂载: ' + [int]$script:BgHookOk + ' / ' + $list.Count + ' 个容器')
    # 真正"露在外面"的那几块：视频逐帧刷新只重画这些，父容器只在外层被揭开时自己重画
    $hot = New-Object System.Collections.ArrayList
    foreach ($c in @($script:BrowseFlow, $(if ($script:BrowseSplit) { $script:BrowseSplit.Panel2 }), $(if ($script:Split) { $script:Split.Panel2 }))) {
        if ($c) { [void]$hot.Add($c) }
    }
    $script:BgHot = @($hot)
    # WS_CLIPCHILDREN：父容器重画背景时不要覆盖子控件区域，
    # 否则视频背景每帧都会把整屏 20~30 个卡片连带重画一遍（实测占了一帧一半的时间）
    if ('ZzzWin32' -as [type]) {
        foreach ($c in @($script:BrowseFlow, $(if ($script:BrowseSplit) { $script:BrowseSplit.Panel1 }), $(if ($script:BrowseSplit) { $script:BrowseSplit.Panel2 }), $(if ($script:Split) { $script:Split.Panel1 }), $(if ($script:Split) { $script:Split.Panel2 }), $script:PageHost)) {
            if ($c -and $c.IsHandleCreated) { try { [ZzzWin32]::AddStyle($c.Handle, 0x02000000) } catch {} }
        }
    }
    # 双缓冲：背景切片直接画到屏幕 DC 上很慢（每帧 10ms+），先画到内存再一次性贴上去
    try {
        $dbProp = [System.Windows.Forms.Control].GetProperty('DoubleBuffered', [System.Reflection.BindingFlags]'Instance,NonPublic')
        foreach ($c in $script:BgSurfaces) {
            if ($c -and -not $c.IsDisposed) { try { $dbProp.SetValue($c, $true, $null) } catch {} }
        }
    } catch {}
    # 按键条 / 顶部条 / 切换条：玻璃条（同一张模糊桌面 + 同一层压暗），不再是一块死黑
    foreach ($bar in @($script:ToolBar, $script:TopBar, $script:TabBar)) {
        if ($bar -and $bar.PSObject.Properties['Glassy']) {
            try { $bar.Glassy = $true; $bar.GlassAlpha = -1; $bar.GlassDeep = $false } catch {}
        }
    }
    # 侧栏整块（内容分级 / 年龄分级 / mod 分区）已经是玻璃面板（ZzzGlassPanel），自己会画
    # 卡片 / 分区标题画圆角时，把身下那层背景补上（否则圆角外面是一块死黑）
    # 这里只把"当前背景位图 + 窗体"交给 C#，位置由 C# 用 PointToScreen 现算，不走脚本回调
    if ('ZzzBackdrop' -as [type]) {
        try { [ZzzBackdrop]::Form = $script:Form } catch { Write-Log ('背景钩子注册失败: ' + $_.Exception.Message) }
    }
    # 窗口尺寸变化后重建背景（防抖，拖拽缩放时不至于每帧重画）
    # 注意：事件回调里不能用局部变量（$rt/$mv 在回调里是 $null，Stop() 会被空 catch 吞掉，
    # 定时器从此永久空转 —— 这个 bug 真出现过），回调只认 $script: 变量和 $this（sender）。
    $rt = New-Object System.Windows.Forms.Timer
    $rt.Interval = 180
    $rt.Add_Tick({
        try { $this.Stop() } catch {}
        Update-BgFrame
        Invalidate-BgSurfaces -Deep
    })
    $script:BgResizeTimer = $rt
    $script:Form.Add_ClientSizeChanged({ try { $script:BgResizeTimer.Stop(); $script:BgResizeTimer.Start() } catch {} })
    if ($env:ZZZ_BGEV -eq '1') {
        $script:Form.Add_ClientSizeChanged({ Write-Log ('EV ClientSizeChanged ' + $script:Form.ClientSize.Width + 'x' + $script:Form.ClientSize.Height) })
        $script:Form.Add_LocationChanged({ Write-Log ('EV LocationChanged ' + $script:Form.Location.X + ',' + $script:Form.Location.Y) })
        $script:Form.Add_Activated({ Write-Log 'EV Activated' })
        $script:Form.Add_Deactivate({ Write-Log 'EV Deactivate' })
        $mt = New-Object System.Windows.Forms.Timer
        $mt.Interval = 2000
        $mt.Add_Tick({ try { Write-Log ('EV state=' + $script:Form.WindowState + ' vis=' + $script:Form.Visible + ' client=' + $script:Form.ClientSize.Width + 'x' + $script:Form.ClientSize.Height + ' loc=' + $script:Form.Location.X + ',' + $script:Form.Location.Y) } catch {} })
        $mt.Start()
        $script:BgEvTimer = $mt
    }

    $bg = $null
    try { $bg = $script:Settings.background } catch {}
    $kind = 'gradient'; $path = ''; $scrim = 15; $motion = $false
    if ($bg -is [hashtable]) {
        if ($bg['kind']) { $kind = [string]$bg['kind'] }
        if ($bg['path']) { $path = [string]$bg['path'] }
        if ($null -ne $bg['scrim']) { $scrim = [int]$bg['scrim'] }
        if ($null -ne $bg['motion']) { $motion = [bool]$bg['motion'] }
        # 老版本默认遮罩 52%，视频被压得几乎全黑（用户反馈看不到背景视频）。只迁移一次。
        if ($script:SettingsBgLegacy -and $kind -eq 'video' -and $scrim -gt 35) {
            $scrim = 15
            try {
                $script:Settings['background'] = @{ kind = $kind; path = $path; scrim = 15 }
                $script:Settings['bgVer'] = 2
                Save-Settings
                Write-Log '背景遮罩 52% -> 15%（旧版本默认值迁移）'
            } catch {}
        }
    }
    # 老版本默认底是本机 Steam 工坊那条 fairy 视频：换成随包的同一个 mp4（bg-default.mp4），
    # 这样别人的机器上也一定是这段视频，不会因为没装 Wallpaper Engine 就变成别的底
    $defVid = Join-Path $script:AppDir 'bg-default.mp4'
    if ($kind -eq 'video' -and $path -and (Test-Path -LiteralPath $defVid) -and ([IO.Path]::GetFileName($path) -eq 'fairy_project.mp4')) {
        $path = $defVid
        $motion = $true
        try {
            $script:Settings['background'] = @{ kind = 'video'; path = $defVid; scrim = [int]$scrim; motion = $true }
            $script:Settings['bgVer'] = 3
            Save-Settings
            Write-Log '默认视频背景改为随包的 bg-default.mp4（旧的本机壁纸路径迁移）'
        } catch {}
    }
    # v4：视频背景默认改静止。播放模式每帧整窗重绘，实测只有 9fps，主线程被它拖住，
    # 表现就是“别家管理器很顺、我这加载很卡”。只迁移一次；想播放去设置点“动效：播放”。
    $bgVerNow = 0
    try { $bgVerNow = [int]$script:Settings['bgVer'] } catch {}
    if ($bgVerNow -lt 4 -and $kind -eq 'video' -and $motion) {
        $motion = $false
        try {
            $script:Settings['background'] = @{ kind = $kind; path = $path; scrim = [int]$scrim; motion = $false }
            $script:Settings['bgVer'] = 4
            Save-Settings
            Write-Log '视频背景 播放 -> 静止（v4 性能迁移）'
        } catch {}
    }
    Set-Background $kind $path $scrim $motion
    if ('ZzzBackdrop' -as [type]) {
        Write-Log ('背景钩子状态: image=' + ([bool]([ZzzBackdrop]::Image)) + ' form=' + ([bool]([ZzzBackdrop]::Form)) + ' frame=' + ([bool]$script:BgFrame))
    }
}

# 设置里的背景预览：把当前选择按 16:9 画一张小图
function New-BgVideoPreviewBitmap([int]$w, [int]$h) {
    # 用正在播放的 WPF 播放器抓当前帧，缩到预览大小（对话框里能直接看到视频长啥样）
    $mp = $script:BgVideoMp
    if (-not $mp) {
        # ffmpeg 直读模式没有 WPF 播放器，就拿管道里的当前帧缩到预览框
        $srcFrame = $null
        if ($script:BgFrame) { $srcFrame = $script:BgFrame }
        elseif ($script:BgVideoFrame) { $srcFrame = $script:BgVideoFrame }
        if ($srcFrame) {
            $fb = New-Object System.Drawing.Bitmap($w, $h, [System.Drawing.Imaging.PixelFormat]::Format32bppPArgb)
            $fg = [System.Drawing.Graphics]::FromImage($fb)
            try {
                $fg.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
                Draw-BgCover $fg $srcFrame $w $h
                $eff2 = [int]$script:BgScrim
                if ($eff2 -gt 0) {
                    $a2 = [int]([Math]::Round(255 * ($eff2 / 100.0)))
                    if ($a2 -gt 255) { $a2 = 255 }
                    $sb2 = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb($a2, 0, 0, 0))
                    $fg.FillRectangle($sb2, 0, 0, $w, $h)
                    $sb2.Dispose()
                }
            } finally { $fg.Dispose() }
            return $fb
        }
        return $null
    }
    $vw = [int]$mp.NaturalVideoWidth; $vh = [int]$mp.NaturalVideoHeight
    if ($vw -le 0 -or $vh -le 0) { return $null }
    $s = [Math]::Max($w / $vw, $h / $vh)
    $dw = [int][Math]::Ceiling($vw * $s); $dh = [int][Math]::Ceiling($vh * $s)
    $dx = [int](($w - $dw) / 2); $dy = [int](($h - $dh) / 2)
    $dv = New-Object System.Windows.Media.DrawingVisual
    $dc = $dv.RenderOpen()
    $dc.DrawVideo($mp, (New-Object System.Windows.Rect($dx, $dy, $dw, $dh)))
    $dc.Close()
    $rtb = New-Object System.Windows.Media.Imaging.RenderTargetBitmap($w, $h, 96, 96, [System.Windows.Media.PixelFormats]::Pbgra32)
    $rtb.Render($dv)
    $bytes = New-Object byte[] ($w * 4 * $h)
    $rtb.CopyPixels($bytes, ($w * 4), 0)
    $bmp = New-Object System.Drawing.Bitmap($w, $h, [System.Drawing.Imaging.PixelFormat]::Format32bppPArgb)
    $bd = $bmp.LockBits((New-Object System.Drawing.Rectangle(0, 0, $w, $h)), [System.Drawing.Imaging.ImageLockMode]::WriteOnly, [System.Drawing.Imaging.PixelFormat]::Format32bppPArgb)
    try { [System.Runtime.InteropServices.Marshal]::Copy($bytes, 0, $bd.Scan0, $bytes.Length) }
    finally { $bmp.UnlockBits($bd) }
    # 遮罩跟着一起画，所见即所得
    $eff = [int]$script:BgScrim
    if ($eff -gt 0) {
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        $a = [int]([Math]::Round(255 * ($eff / 100.0)))
        if ($a -gt 255) { $a = 255 }
        $sb = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb($a, 0, 0, 0))
        $g.FillRectangle($sb, 0, 0, $w, $h)
        $sb.Dispose(); $g.Dispose()
    }
    return $bmp
}

function New-BgPreviewBitmap([int]$w, [int]$h) {
    if ($script:BgKind -eq 'video') {
        try {
            $vb = New-BgVideoPreviewBitmap $w $h
            if ($vb) { return $vb }
        } catch {}
    }
    $bmp = New-Object System.Drawing.Bitmap($w, $h, [System.Drawing.Imaging.PixelFormat]::Format32bppPArgb)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    try {
        $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        Draw-BgScene $g $w $h
    } finally { $g.Dispose() }
    return $bmp
}

# ----------------------------------------------------------------------------
# 个人档案（右上角胶囊）：头像 / 昵称 / 等级 / 电量 / 丁尼 / 菲林
#   · 游戏本体不对外提供本地读取接口，所以资料由「个人档案」面板填一次，
#     电量按游戏规则（每 6 分钟回 1 点，上限 240）自动走表，随时看得到当前值。
# ----------------------------------------------------------------------------
$script:ProfileFile = Join-Path $script:AppDir 'profile.json'
$script:Profile = @{
    name = '未绑定账号'; uid = ''; server = '新艾利都'; level = 1
    avatar = ''; battery = 0; batteryAt = ''; batteryMax = 240
    dennies = 0; film = 0
}

function Load-Profile {
    try {
        if (Test-Path -LiteralPath $script:ProfileFile) {
            $o = Get-Content -LiteralPath $script:ProfileFile -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($k in @('name', 'uid', 'server', 'avatar', 'batteryAt')) {
                if ($null -ne $o.$k) { $script:Profile[$k] = [string]$o.$k }
            }
            foreach ($k in @('level', 'battery', 'batteryMax')) {
                if ($null -ne $o.$k) { $script:Profile[$k] = [int]$o.$k }
            }
            foreach ($k in @('dennies', 'film')) {
                if ($null -ne $o.$k) { $script:Profile[$k] = [long]$o.$k }
            }
        }
    } catch { Write-Log ('个人档案读取失败: ' + $_.Exception.Message) }
}

function Save-Profile {
    try {
        $o = [ordered]@{
            name = [string]$script:Profile['name']; uid = [string]$script:Profile['uid']
            server = [string]$script:Profile['server']; level = [int]$script:Profile['level']
            avatar = [string]$script:Profile['avatar']; battery = [int]$script:Profile['battery']
            batteryAt = [string]$script:Profile['batteryAt']; batteryMax = [int]$script:Profile['batteryMax']
            dennies = [long]$script:Profile['dennies']; film = [long]$script:Profile['film']
        }
        $json = $o | ConvertTo-Json -Depth 4
        [IO.File]::WriteAllText($script:ProfileFile, $json, (New-Object System.Text.UTF8Encoding($false)))
    } catch { Write-Log ('个人档案保存失败: ' + $_.Exception.Message) }
}

# 返回 @(当前电量, 上限, 满电还需秒数)
function Get-ProfileBatteryNow {
    $max = 240
    try { $max = [int]$script:Profile['batteryMax'] } catch {}
    if ($max -le 0) { $max = 240 }
    $v = 0
    try { $v = [int]$script:Profile['battery'] } catch {}
    if ($v -lt 0) { $v = 0 }
    if ($v -ge $max) { return @($max, $max, 0) }
    $sec = 0.0
    $at = [string]$script:Profile['batteryAt']
    if ($at) {
        try { $sec = ([DateTime]::Now - [DateTime]::Parse($at)).TotalSeconds } catch { $sec = 0 }
    }
    if ($sec -lt 0) { $sec = 0 }
    $add = [int][Math]::Floor($sec / 360.0)
    $cur = [Math]::Min($max, $v + $add)
    $rest = [int][Math]::Max(0, ($max - $cur) * 360 - ($sec - [Math]::Floor($sec / 360.0) * 360))
    return @($cur, $max, $rest)
}

function Format-Plain([long]$v) {
    if ($v -ge 100000000L) { return ('{0:0.##}亿' -f ($v / 100000000.0)) }
    if ($v -ge 10000L) { return ('{0:0.#}万' -f ($v / 10000.0)) }
    return $v.ToString('#,0')
}

function Update-ProfileChip {
    $c = $script:ProfileChip
    if (-not $c) { return }
    try {
        $b = Get-ProfileBatteryNow
        $c.PlayerName = [string]$script:Profile['name']
        $c.Uid = [string]$script:Profile['uid']
        $c.Level = [int]$script:Profile['level']
        $c.Battery = [int]$b[0]
        $c.BatteryMax = [int]$b[1]
        $c.Dennies = [long]$script:Profile['dennies']
        $c.Film = [long]$script:Profile['film']
        $av = [string]$script:Profile['avatar']
        if ($av -and (Test-Path -LiteralPath $av)) {
            if ($script:ProfileAvatarPath -ne $av -or -not $c.Avatar) {
                try {
                    if ($c.Avatar) { $c.Avatar.Dispose() }
                    $c.Avatar = [System.Drawing.Image]::FromFile($av)
                    $script:ProfileAvatarPath = $av
                } catch { $c.Avatar = $null }
            }
        } else {
            $script:ProfileAvatarPath = ''
        }
        $c.Invalidate()
    } catch { Write-Log ('档案胶囊刷新失败: ' + $_.Exception.Message) }
}

function Show-ProfileDialog {
    $f = New-Object System.Windows.Forms.Form
    $f.Text = '个人档案'
    $f.Width = 560; $f.Height = 430
    $f.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $f.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $f.MaximizeBox = $false; $f.MinimizeBox = $false
    $f.BackColor = $script:C_BG
    $f.ForeColor = $script:C_FG
    $f.Font = New-ZzzFont (9)
    $f.TopMost = $true

    $t = New-Object System.Windows.Forms.Label
    $t.Text = '个人档案'
    $t.Left = 22; $t.Top = 14; $t.AutoSize = $true
    $t.Font = New-ZzzFont (11) -Heavy
    $t.ForeColor = $script:C_ACCENT
    $f.Controls.Add($t)

    # 头像预览 + 选择
    $pv = New-Object System.Windows.Forms.Panel
    $pv.Left = 24; $pv.Top = 52; $pv.Width = 72; $pv.Height = 72
    $pv.BackColor = $script:C_PANEL
    $pv.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $pv.BackgroundImageLayout = [System.Windows.Forms.ImageLayout]::Zoom
    $f.Controls.Add($pv)
    $btnAv = New-FlatButton '选择头像…' 100
    $btnAv.Left = 24; $btnAv.Top = 132
    $f.Controls.Add($btnAv)

    $newAvatar = [string]$script:Profile['avatar']

    $rows = @(
        @('昵称', 'name', 120),
        @('UID', 'uid', 190),
        @('服务器', 'server', 200),
        @('等级', 'level', 80),
        @('电量', 'battery', 80),
        @('丁尼', 'dennies', 150),
        @('菲林', 'film', 150)
    )
    $boxes = @{}
    $y = 54
    foreach ($r in $rows) {
        $lb = New-Object System.Windows.Forms.Label
        $lb.Text = [string]$r[0]
        $lb.Left = 150; $lb.Top = ($y + 4); $lb.Width = 56; $lb.AutoSize = $false
        $lb.ForeColor = $script:C_DIM
        $lb.Font = New-ZzzFont (9)
        $f.Controls.Add($lb)
        $tb = New-Object System.Windows.Forms.TextBox
        $tb.Left = 210; $tb.Top = $y; $tb.Width = [int]$r[2]
        $tb.BackColor = $script:C_INPUT; $tb.ForeColor = $script:C_FG
        $tb.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
        $tb.Font = New-ZzzFont (9.5)
        $tb.Text = [string]$script:Profile[[string]$r[1]]
        $f.Controls.Add($tb)
        $boxes[[string]$r[1]] = $tb
        $y += 34
    }

    $hint = New-Object System.Windows.Forms.Label
    $hint.Text = '电量按游戏规则每 6 分钟回 1 点、上限 240，填一次就会自己走表；头像裁成正方形效果最好。' + "
" + '资料只存在本机 profile.json，不上传任何地方；点右上角头像可随时再改。'
    $hint.Left = 24; $hint.Top = 288; $hint.Width = 512; $hint.Height = 40
    $hint.ForeColor = $script:C_DIM
    $hint.Font = New-ZzzFont (8)
    $f.Controls.Add($hint)

    if ($newAvatar -and (Test-Path -LiteralPath $newAvatar)) {
        try { $pv.BackgroundImage = [System.Drawing.Image]::FromFile($newAvatar) } catch {}
    }

    $btnAv.Add_Click({
        $dlg = New-Object System.Windows.Forms.OpenFileDialog
        $dlg.Filter = '图片|*.png;*.jpg;*.jpeg;*.bmp;*.webp|所有文件|*.*'
        if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
            $script:ProfileDlgAvatar = $dlg.FileName
            try {
                if ($pv.BackgroundImage) { $pv.BackgroundImage.Dispose() }
                $pv.BackgroundImage = [System.Drawing.Image]::FromFile($dlg.FileName)
                $pv.BackgroundImageLayout = [System.Windows.Forms.ImageLayout]::Zoom
            } catch {}
        }
    })

    $btnOk = New-FlatButton '保存' 100 -Primary
    $btnOk.Left = 336; $btnOk.Top = 348
    $btnCancel = New-FlatButton '取消' 100
    $btnCancel.Left = 444; $btnCancel.Top = 348
    $f.Controls.Add($btnOk); $f.Controls.Add($btnCancel)

    $btnCancel.Add_Click({ $f.Close() })
    $btnOk.Add_Click({
        $script:Profile['name'] = ([string]$boxes['name'].Text).Trim()
        if (-not $script:Profile['name']) { $script:Profile['name'] = '未绑定账号' }
        $script:Profile['uid'] = ([string]$boxes['uid'].Text).Trim()
        $script:Profile['server'] = ([string]$boxes['server'].Text).Trim()
        $lv = 0; try { $lv = [int](([string]$boxes['level'].Text) -replace '[^0-9]', '') } catch {}
        if ($lv -gt 0) { $script:Profile['level'] = $lv }
        $bt = 0; try { $bt = [int](([string]$boxes['battery'].Text) -replace '[^0-9]', '') } catch {}
        $script:Profile['battery'] = $bt
        $script:Profile['batteryAt'] = (Get-Date).ToString('s')
        $dn = 0L; try { $dn = [long](([string]$boxes['dennies'].Text) -replace '[^0-9]', '') } catch {}
        $fm = 0L; try { $fm = [long](([string]$boxes['film'].Text) -replace '[^0-9]', '') } catch {}
        $script:Profile['dennies'] = $dn
        $script:Profile['film'] = $fm
        if ($script:ProfileDlgAvatar) { $script:Profile['avatar'] = $script:ProfileDlgAvatar }
        Save-Profile
        $script:ProfileAvatarPath = ''
        Update-ProfileChip
        $f.Close()
    })

    $script:ProfileDlgAvatar = ''
    $f.Add_Shown({ try { $f.Activate() } catch {} })
    Scale-ZzzDialog $f
    [void]$f.ShowDialog($script:Form)
    try { if ($pv.BackgroundImage) { $pv.BackgroundImage.Dispose() } } catch {}
    $f.Dispose()
}

# ----------------------------------------------------------------------------
# XXMI 一键部署：XXMI Launcher（加载器）+ ZZMI 插件（绝区零模型导入器）
# ----------------------------------------------------------------------------
function Get-XxmiSavedRoot {
    # 记录上次装到哪儿（客户自己选的目录），下次直接认它
    $f = Join-Path $script:AppDir 'xxmi-root.txt'
    if (Test-Path -LiteralPath $f) {
        try {
            $v = (Get-Content -LiteralPath $f -Raw -Encoding UTF8).Trim()
            if ($v) { return $v }
        } catch {}
    }
    return ''
}

function Get-XxmiRootCandidates {
    # 便携版可能被放在任意盘符 / 任意中文目录；优先用上次记录，再扫各盘根目录里的 xxml / XXMI 文件夹。
    if ($script:XxmiRootCache -and ((Get-Date) - $script:XxmiRootCache.At).TotalSeconds -lt 30) {
        return @($script:XxmiRootCache.Roots)
    }
    $roots = New-Object System.Collections.Generic.List[string]
    $add = {
        param($r)
        if ($r -and -not $roots.Contains([string]$r)) { $roots.Add([string]$r) | Out-Null }
    }
    & $add (Get-XxmiSavedRoot)
    & $add (Join-Path $env:APPDATA 'XXMI Launcher')
    & $add (Join-Path $env:LOCALAPPDATA 'XXMI Launcher')
    & $add (Join-Path $env:LOCALAPPDATA 'Programs\XXMI Launcher')
    try {
        foreach ($drv in @(Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue)) {
            $root = [string]$drv.Root
            if (-not $root -or -not (Test-Path -LiteralPath $root)) { continue }
            try {
                foreach ($d in @(Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '(?i)^(xxml|xxmi)' })) {
                    & $add $d.FullName
                }
            } catch {}
        }
    } catch {}
    # 注册表里的 XXMI 安装目录（安装版/便携版都可能写）
    foreach ($hk in @('HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*')) {
        try {
            Get-ItemProperty -Path $hk -ErrorAction SilentlyContinue |
                Where-Object { $_.DisplayName -like '*XXMI*' -and $_.InstallLocation } |
                ForEach-Object { & $add ([string]$_.InstallLocation) }
        } catch {}
    }
    $arr = @($roots)
    $script:XxmiRootCache = @{ At = (Get-Date); Roots = $arr }
    return $arr
}

function Get-XxmiConfigPath {
    # 先找实际 Launcher 根目录里的配置（便携版写在这里）；找不到才用 APPDATA 的老位置。
    foreach ($r in @(Get-XxmiRootCandidates)) {
        if (-not $r) { continue }
        $c = Join-Path $r 'XXMI Launcher Config.json'
        if (Test-Path -LiteralPath $c) { return $c }
    }
    return (Join-Path (Join-Path $env:APPDATA 'XXMI Launcher') 'XXMI Launcher Config.json')
}

function Get-XxmiState {
    $roots = New-Object System.Collections.Generic.List[string]
    foreach ($r in @(Get-XxmiRootCandidates)) { if ($r) { $roots.Add([string]$r) | Out-Null } }
    $launcher = ''; $root = ''
    foreach ($r in $roots) {
        if (-not $r) { continue }
        foreach ($rel in @('Resources\Bin\XXMI Launcher.exe', 'XXMI Launcher.exe', 'Bin\XXMI Launcher.exe')) {
            $c = Join-Path $r $rel
            if (Test-Path -LiteralPath $c) { $launcher = $c; $root = $r; break }
        }
        if ($launcher) { break }
    }
    $zzmi = $false
    if ($root) {
        if (Test-Path -LiteralPath (Join-Path $root 'ZZMI\d3d11.dll')) { $zzmi = $true }
    }
    # 插件目录可能被用户在 XXMI 里改到别的盘（配置里 importer_folder 说了算）
    if (-not $zzmi) {
        try {
            $p = Get-XxmiImporterTarget $root
            if ($p -and (Test-Path -LiteralPath (Join-Path $p 'd3d11.dll'))) { $zzmi = $true }
        } catch {}
    }
    return [pscustomobject]@{ Launcher = $launcher; Root = $root; Zzmi = $zzmi }
}

function Get-XxmiRelease {
    try {
        $j = Invoke-RestMethod -Uri 'https://api.github.com/repos/SpectrumQT/XXMI-Launcher/releases/latest' -UserAgent $script:UA -TimeoutSec 20 -ErrorAction Stop
        $a = @($j.assets) | Where-Object { $_.name -like '*Installer*Online*.msi' } | Select-Object -First 1
        if (-not $a) { $a = @($j.assets) | Where-Object { $_.name -like '*.msi' } | Select-Object -First 1 }
        $z = @($j.assets) | Where-Object { $_.name -like '*Portable*.zip' } | Select-Object -First 1
        if ($a) {
            return [pscustomobject]@{
                Version = [string]$j.tag_name
                Url     = [string]$a.browser_download_url
                Size    = [long]$a.size
                ZipUrl  = if ($z) { [string]$z.browser_download_url } else { '' }
                ZipSize = if ($z) { [long]$z.size } else { 0L }
            }
        }
    } catch {}
    # 兜底：直连最新已知版本（GitHub API 被墙时还能装）
    return [pscustomobject]@{
        Version = 'v2.5.0'
        Url     = 'https://github.com/SpectrumQT/XXMI-Launcher/releases/download/v2.5.0/XXMI-Launcher-Installer-Online-v2.5.0.msi'
        Size    = 103527936L
        ZipUrl  = 'https://github.com/SpectrumQT/XXMI-Launcher/releases/download/v2.5.0/XXMI-Launcher-Portable-v2.5.0.zip'
        ZipSize = 61136855L
    }
}

function Set-XxmiUi([hashtable]$ui, [string]$stage, $pct, [double]$ratio, [System.Drawing.Color]$color) {
    if (-not $ui) { return }
    try { if ($stage) { $ui.Lbl.Text = $stage } } catch {}
    try { if ($null -ne $pct) { $ui.Pct.Text = [string]$pct } } catch {}
    try {
        if ($ratio -ge 0) {
            $w = [int]([Math]::Min(1.0, [Math]::Max(0.0, $ratio)) * ($ui.Track.Width - 2))
            if ($w -lt 1 -and $ratio -gt 0) { $w = 1 }
            $ui.Fill.Width = $w
        }
    } catch {}
    if ($color -ne [System.Drawing.Color]::Empty) { try { $ui.Fill.BackColor = $color } catch {} }
    try { $ui.Lbl.Refresh(); $ui.Pct.Refresh(); $ui.Track.Refresh() } catch {}
}

function Get-XxmiPortableTarget {
    # 默认部署到 E 盘，不能把几百 MB 的 XXMI / Mods 塞进 C 盘用户目录。
    # E 盘不可写时再退回用户目录，保证极少数机器还能用。
    $e = 'E:\XXMI'
    try {
        if (Test-Path -LiteralPath 'E:\') {
            $probe = Join-Path 'E:\' ('.zzz_write_' + [Guid]::NewGuid().ToString('N'))
            [IO.File]::WriteAllText($probe, 'ok')
            Remove-Item -LiteralPath $probe -Force
            return $e
        }
    } catch {}
    return (Join-Path $env:LOCALAPPDATA 'Programs\XXMI Launcher')
}

function Get-XxmiOfflineAssets {
    # 安装包自带的离线资源：程序目录下 xxmi\ 里的两个压缩包 + 一份配置模板
    $res = [pscustomobject]@{
        Portable        = ''
        Plugin          = ''
        Template        = ''
        LibsManifest    = ''
        LauncherVersion = ''
        LibsVersion     = ''
        ZzmiVersion     = ''
        PluginVersion   = ''
    }
    $dir = Join-Path $script:AppDir 'xxmi'
    if (-not (Test-Path -LiteralPath $dir)) { return $res }
    try {
        $pc = @(Get-ChildItem -LiteralPath $dir -File -Filter 'XXMI-Launcher-Portable-*.zip' -ErrorAction Stop | Sort-Object Name)
        $pf = $pc | Where-Object { $_.Length -gt 20MB } | Select-Object -First 1
        # 文件在、但小得离谱（下载中断/被截断）时也要把路径交给完整性校验，
        # 让它给出 ASSET_CORRUPT，而不是当作「没带离线包」悄悄跳过插件。
        if (-not $pf -and $pc.Count -gt 0) { $pf = $pc[0] }
        if ($pf) {
            $res.Portable = $pf.FullName
            if ($pf.BaseName -match 'v(\d+(?:\.\d+)+)') { $res.LauncherVersion = 'v' + $Matches[1] }
        }
    } catch {}
    try {
        $zc = @(Get-ChildItem -LiteralPath $dir -File -Filter 'ZZMI-Plugin-*.zip' -ErrorAction Stop | Sort-Object Name)
        $zf = $zc | Where-Object { $_.Length -gt 1MB } | Select-Object -First 1
        if (-not $zf -and $zc.Count -gt 0) { $zf = $zc[0] }
        if ($zf) {
            $res.Plugin = $zf.FullName
            if ($zf.BaseName -match '(\d+(?:\.\d+)+)') { $res.PluginVersion = $Matches[1] }
        }
    } catch {}
    $t = Join-Path $dir 'XXMI-Config-Template.json'
    if (Test-Path -LiteralPath $t) { $res.Template = $t }
    $lm = Join-Path $dir 'Manifest.json'
    if (Test-Path -LiteralPath $lm) { $res.LibsManifest = $lm }
    try {
        $m = Get-XxmiManifest
        if ($m -and $m.Ok -and $m.Components) {
            $res.LauncherVersion = ConvertTo-XxmiVersion ([string]$m.Components.Launcher)
            $res.LibsVersion = ConvertTo-XxmiVersion ([string]$m.Components.Libs)
            $res.ZzmiVersion = ConvertTo-XxmiVersion ([string]$m.Components.Zzmi)
            if (-not $res.ZzmiVersion) { $res.ZzmiVersion = ConvertTo-XxmiVersion ([string]$res.PluginVersion) }
        }
    } catch {}
    return $res
}


# ============================================================================
# 1.4.4 离线包完整性 / 杀软隔离判定 / 修复
# 背景：XXMI 便携包与 ZZMI 插件包是 60MB / 4MB 的二进制包，Defender 与第三方杀软
# 会把包里的 d3d11.dll 当成 MinHook 特征隔离。关掉实时保护也不一定救得回来：
# 已有隔离记录、受控文件夹访问、后台扫描都会继续删，所以必须先把「包本身」
# 和「解压落地」分开判，再给对应的修复动作。
# ============================================================================
function Get-XxmiManifest {
    if (-not (Test-Path variable:script:XxmiManifestCache)) { $script:XxmiManifestCache = $null }
    if ($script:XxmiManifestCache -and $script:XxmiManifestCache.At -gt (Get-Date).AddSeconds(-5)) { return $script:XxmiManifestCache.Data }
    $res = [pscustomobject]@{ Ok = $false; Path = ''; Packages = @(); Components = [pscustomobject]@{ Launcher = ''; Libs = ''; Zzmi = '' }; Error = '未找到完整性清单 xxmi.manifest.json' }
    try {
        $f = Join-Path (Join-Path $script:AppDir 'xxmi') 'xxmi.manifest.json'
        if (Test-Path -LiteralPath $f) {
            $j = Get-Content -LiteralPath $f -Raw -Encoding UTF8 | ConvertFrom-Json
            $pkgs = @()
            foreach ($p in @($j.packages)) {
                $pkgs += [pscustomobject]@{
                    Id       = [string]$p.id
                    Kind     = [string]$p.kind
                    File     = [string]$p.file
                    Version  = [string]$p.version
                    Size     = [long]$p.size
                    Sha256   = ([string]$p.sha256).ToLower()
                    Required = @($p.required | ForEach-Object { [string]$_ })
                }
            }
            $comp = [pscustomobject]@{
                Launcher = if ($j.components) { [string]$j.components.launcher } else { '' }
                Libs     = if ($j.components) { [string]$j.components.libs } else { '' }
                Zzmi     = if ($j.components) { [string]$j.components.zzmi } else { '' }
            }
            $res = [pscustomobject]@{ Ok = $true; Path = $f; Packages = $pkgs; Components = $comp; Error = '' }
        }
    } catch {
        $res = [pscustomobject]@{ Ok = $false; Path = ''; Packages = @(); Components = [pscustomobject]@{ Launcher = ''; Libs = ''; Zzmi = '' }; Error = $_.Exception.Message }
    }
    $script:XxmiManifestCache = [pscustomobject]@{ At = (Get-Date); Data = $res }
    return $res
}

function Get-XxmiManifestPackage([string]$Id) {
    $m = Get-XxmiManifest
    if (-not $m.Ok) { return $null }
    return @($m.Packages | Where-Object { $_.Id -eq $Id } | Select-Object -First 1)
}

function Get-XxmiZipEntryNames([string]$ZipPath) {
    $names = New-Object System.Collections.Generic.List[string]
    Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
    $zip = [IO.Compression.ZipFile]::OpenRead($ZipPath)
    try {
        foreach ($e in $zip.Entries) { $names.Add(([string]$e.FullName -replace '\\', '/')) }
    } finally { $zip.Dispose() }
    return $names
}

function Test-XxmiZipEntries([string]$ZipPath, [string[]]$Required) {
    $missing = @()
    try {
        $names = @(Get-XxmiZipEntryNames $ZipPath)
        $set = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
        foreach ($n in $names) { [void]$set.Add(([string]$n).TrimEnd('/')) }
        foreach ($r in @($Required)) {
            $want = (([string]$r) -replace '\\', '/').TrimEnd('/')
            if (-not $set.Contains($want)) { $missing += [string]$r }
        }
        return [pscustomobject]@{ Ok = ($missing.Count -eq 0); Missing = $missing; Entries = $names.Count; Error = '' }
    } catch {
        return [pscustomobject]@{ Ok = $false; Missing = @(); Entries = 0; Error = $_.Exception.Message }
    }
}

function Test-XxmiPackageIntegrity([string]$Path, [string]$Id) {
    $out = [pscustomobject]@{ Ok = $false; Code = 'ASSET_MISSING'; Message = ''; SizeOk = $false; HashOk = $false; EntriesOk = $false; Missing = @(); HasManifest = $false; ExpectedSha = ''; ActualSha = ''; Size = 0 }
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) {
        $out.Message = '内置离线包不存在（安装包可能不完整）'
        return $out
    }
    $f = Get-Item -LiteralPath $Path
    $out.Size = [long]$f.Length
    $pkg = Get-XxmiManifestPackage $Id
    if (-not $pkg) {
        try {
            $n = @(Get-XxmiZipEntryNames $Path)
            $out.EntriesOk = ($n.Count -gt 0)
            $out.Ok = $out.EntriesOk
            $out.Code = $(if ($out.EntriesOk) { 'OK' } else { 'ASSET_CORRUPT' })
        } catch {
            $out.Code = 'ASSET_CORRUPT'
            $out.Message = $_.Exception.Message
        }
        return $out
    }
    $out.HasManifest = $true
    $out.ExpectedSha = [string]$pkg.Sha256
    $out.SizeOk = ([long]$pkg.Size -eq [long]$f.Length)
    try {
        $h = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLower()
        $out.ActualSha = $h
        $out.HashOk = ($h -eq $out.ExpectedSha)
    } catch { $out.HashOk = $false }
    if ([string]$pkg.Kind -eq 'json' -or ([IO.Path]::GetExtension($Path) -ieq '.json')) {
        # Manifest.json 不是压缩包：只校验 JSON 可解析、版本与清单声明一致、三个运行库都有签名。
        $out.EntriesOk = $true
        try {
            $jj = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
            $jv = ConvertTo-XxmiVersion ([string]$jj.version)
            $ev = ConvertTo-XxmiVersion ([string]$pkg.Version)
            if ($ev -and $jv -and ((ConvertTo-VersionKey $jv) -ne (ConvertTo-VersionKey $ev))) {
                $out.EntriesOk = $false
                $out.Message = ('内置清单版本不符：' + $jv + '/' + $ev)
                $out.Code = 'ASSET_CORRUPT'
                return $out
            }
            $sig = @($jj.signatures.PSObject.Properties.Name)
            foreach ($need in @('3dmloader.dll', 'd3d11.dll', 'd3dcompiler_47.dll')) {
                if ($sig -notcontains $need) { $out.Missing += $need }
            }
            if (@($out.Missing).Count -gt 0) { $out.EntriesOk = $false }
        } catch {
            $out.EntriesOk = $false
            $out.Message = '内置清单不是有效的 JSON：' + $_.Exception.Message
        }
        if ($out.HashOk -and $out.EntriesOk) { $out.Code = 'OK'; $out.Ok = $true; return $out }
        if ((-not $out.SizeOk) -or (-not $out.HashOk)) {
            $out.Code = 'ASSET_CORRUPT'
            if (-not $out.Message) { $out.Message = '内置离线包与发布校验值不一致（下载不完整或被杀毒改写过）' }
            return $out
        }
        $out.Code = 'ASSET_MISSING_ENTRY'
        if (-not $out.Message) { $out.Message = ('内置离线包缺少关键文件：' + (@($out.Missing) -join '、')) }
        return $out
    }
    $ent = Test-XxmiZipEntries $Path @($pkg.Required)
    $out.EntriesOk = [bool]$ent.Ok
    $out.Missing = @($ent.Missing)
    if ($out.HashOk -and $out.EntriesOk) { $out.Code = 'OK'; $out.Ok = $true; return $out }
    if ((-not $out.SizeOk) -or (-not $out.HashOk)) {
        $out.Code = 'ASSET_CORRUPT'
        $out.Message = '内置离线包与发布校验值不一致（下载不完整或被杀毒改写过）'
        return $out
    }
    $out.Code = 'ASSET_MISSING_ENTRY'
    $out.Message = ('内置离线包缺少关键文件：' + (@($out.Missing) -join '、'))
    return $out
}

function Test-XxmiTree([string]$Root, [string]$Id) {
    # 解压落地后逐项核对；缺文件 = 那次解压没写完（最常见是杀软把 dll 吃掉了）
    $pkg = Get-XxmiManifestPackage $Id
    $required = @()
    if ($pkg) { $required = @($pkg.Required) } else { $required = @('Resources/Bin/XXMI Launcher.exe') }
    $missing = @()
    foreach ($r in $required) {
        $p = Join-Path $Root (([string]$r) -replace '/', '\')
        if (-not (Test-Path -LiteralPath $p)) { $missing += [string]$r }
    }
    return [pscustomobject]@{ Ok = ($missing.Count -eq 0); Missing = $missing; Root = $Root }
}

function Get-XxmiAntivirusEvidence {
    # 只读、尽力而为：拿不到就是空，不能因为它失败而中断安装
    # Get-MpThreatDetection 在装了 Defender 的机器上要 300ms 起步，网页端每次打开 XXMI 面板都会查一遍：
    # 缓存 60 秒，既保证刚被隔离能立刻看到，又不会把面板拖慢。
    if ($script:XxmiAvCache) {
        $ttl = if ($script:XxmiAvCache.Data -and $script:XxmiAvCache.Data.TimedOut) { 15 } else { 60 }
        if ($script:XxmiAvCache.At -gt (Get-Date).AddSeconds(-$ttl)) { return $script:XxmiAvCache.Data }
    }
    # 1.4.5：Defender 查询放到带超时的子 runspace。某些机器上 Get-MpThreatDetection /
    # Get-WinEvent 会卡很久，绝不能让「打开部署面板」跟着一起卡住。
    $probe = {
        $detected = $false
        $src = @()
        try {
            $q = @(Get-MpThreatDetection -ErrorAction Stop | Where-Object { (($_.Resources) -join ' ') -match '(?i)xxmi|zzmi|d3d11' } | Select-Object -First 5)
            foreach ($t in $q) {
                $detected = $true
                $src += ('Defender 检测记录：' + (($t.Resources | Select-Object -First 1) -join '') + ' 处理成功=' + [string]$t.ActionSuccess)
            }
        } catch {}
        try {
            $ev = @(Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-Windows Defender/Operational'; Id = 1116, 1117, 1118, 1119 } -MaxEvents 40 -ErrorAction Stop |
                Where-Object { $_.Message -match '(?i)xxmi|zzmi|d3d11' } | Select-Object -First 3)
            foreach ($e in $ev) {
                $detected = $true
                $m = ($e.Message -replace '\s+', ' ')
                $src += ('Defender 事件 ' + $e.Id + '：' + $m.Substring(0, [Math]::Min(180, $m.Length)))
            }
        } catch {}
        [pscustomobject]@{ Detected = $detected; Sources = $src }
    }
    $r = Invoke-XxmiTimedProbe -Script $probe -TimeoutMs 3000
    $out = [pscustomobject]@{ Detected = $false; Sources = @(); Hint = ''; TimedOut = [bool]$r.TimedOut }
    if (-not $r.TimedOut -and $r.Result) {
        $out.Detected = [bool]$r.Result.Detected
        if ($r.Result.Sources) { $out.Sources = @($r.Result.Sources) }
    }
    if ($out.Detected) { $out.Hint = 'Defender 动过 XXMI 相关文件：先去「保护历史记录」还原，再把 XXMI 目录与安装包目录都加进排除项。' }
    $script:XxmiAvCache = [pscustomobject]@{ At = (Get-Date); Data = $out }
    return $out
}

function Invoke-XxmiTimedProbe {
    # 用独立 runspace 跑可能卡住的 WMI/CIM/事件日志查询，最多等 TimeoutMs 毫秒。
    param([scriptblock]$Script, [int]$TimeoutMs = 3000)
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $out = [pscustomobject]@{ TimedOut = $false; Error = ''; Result = $null; Ms = 0 }
    $ps = $null
    try {
        $ps = [powershell]::Create()
        $null = $ps.AddScript($Script.ToString())
        $ar = $ps.BeginInvoke()
        if (-not $ar.AsyncWaitHandle.WaitOne($TimeoutMs)) {
            $out.TimedOut = $true
            try { $ps.Stop() } catch {}
        } else {
            $res = @($ps.EndInvoke($ar))
            if ($res.Count -gt 0) { $out.Result = $res[0] }
        }
    } catch {
        $out.Error = $_.Exception.Message
    } finally {
        if ($ps) { try { $ps.Dispose() } catch {} }
    }
    $out.Ms = [int]$sw.ElapsedMilliseconds
    return $out
}

function Expand-XxmiZipTo([string]$ZipPath, [string]$Target, [switch]$SkipConfig) {
    # 1.4.4：先解到目标目录里的临时 staging，校验通过再合入；
    # 解压中途被杀软删文件时，目标目录不会留下半套，重试一次即可自愈。
    if (-not (Test-Path -LiteralPath $ZipPath)) { throw ('缺少压缩包：' + $ZipPath) }
    $null = New-Item -ItemType Directory -Force -Path $Target
    $attempts = 0
    $lastErr = ''
    while ($attempts -lt 2) {
        $attempts++
        $stage = Join-Path $Target ('.xxmi-stage-' + [Guid]::NewGuid().ToString('N'))
        try {
            $null = New-Item -ItemType Directory -Force -Path $stage
            Expand-XxmiZip $ZipPath $stage
            Get-ChildItem -LiteralPath $stage -Force | ForEach-Object {
                # 根级 XXMI Launcher Config.json 交给 Set-XxmiConfig 统一处理，解压时不要覆盖用户已有配置
                if ($SkipConfig -and -not $_.PSIsContainer -and $_.Name -ieq 'XXMI Launcher Config.json') { return }
                Copy-Item -LiteralPath $_.FullName -Destination $Target -Recurse -Force
            }
            return $attempts
        } catch {
            $lastErr = $_.Exception.Message
            Start-Sleep -Milliseconds 350
        } finally {
            try { Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue } catch {}
        }
    }
    throw ('解压失败（已重试 1 次）：' + $lastErr)
}

function Install-XxmiPackage([string]$Id, [string]$ZipPath, [string]$Target) {
    # 统一入口：完整性 -> 解压（带重试）-> 落地核对 -> 结构化失败码
    $chk = Test-XxmiPackageIntegrity $ZipPath $Id
    if (-not $chk.Ok) { throw ([string]$chk.Code + '|' + [string]$chk.Message) }
    $tries = 0
    try { $tries = Expand-XxmiZipTo $ZipPath $Target } catch { throw ('EXTRACT_FAILED|' + $_.Exception.Message) }
    $tree = Test-XxmiTree $Target $Id
    if (-not $tree.Ok) {
        $av = Get-XxmiAntivirusEvidence
        $miss = (@($tree.Missing) -join '、')
        if ($av.Detected) { throw ('AV_QUARANTINE|解压后关键文件被删除：' + $miss + '。' + $av.Hint) }
        throw ('MISSING_FILES|解压后缺少关键文件：' + $miss)
    }
    return $tries
}

function Get-XxmiConfigLibsVersion([string]$Root) {
    if (-not $Root) { return '' }
    try {
        $cfg = Join-Path $Root 'XXMI Launcher Config.json'
        if (-not (Test-Path -LiteralPath $cfg)) { return '' }
        $j = Get-Content -LiteralPath $cfg -Raw -Encoding UTF8 | ConvertFrom-Json
        return (ConvertTo-XxmiVersion ([string]$j.Packages.packages.XXMI.deployed_version))
    } catch { return '' }
}

function Test-XxmiPackageCache([string]$Root, [string]$ExpectedVersion = '') {
    # XXMI Launcher 启动时从 Resources\Packages\XXMI 读已安装版本与 Manifest.json；缺了就会去 GitHub 重新下载。
    $res = [pscustomobject]@{ Ok = $false; Path = ''; Exists = $false; Missing = @(); ManifestVersion = ''; ExpectedVersion = [string]$ExpectedVersion; VersionOk = $true; SignaturesOk = $false; Error = '' }
    if (-not $Root) { $res.Missing = @('Resources/Packages/XXMI'); $res.Error = '未确定 XXMI 安装目录'; return $res }
    $dir = Join-Path $Root 'Resources\Packages\XXMI'
    $res.Path = $dir
    $res.Exists = [bool](Test-Path -LiteralPath $dir)
    $missing = @()
    foreach ($n in @('3dmloader.dll', 'd3d11.dll', 'd3dcompiler_47.dll', 'Manifest.json')) {
        if (-not (Test-Path -LiteralPath (Join-Path $dir $n))) { $missing += ('Resources/Packages/XXMI/' + $n) }
    }
    $res.Missing = @($missing)
    if ($missing.Count -eq 0) {
        try {
            $m = Get-Content -LiteralPath (Join-Path $dir 'Manifest.json') -Raw -Encoding UTF8 | ConvertFrom-Json
            $res.ManifestVersion = ConvertTo-XxmiVersion ([string]$m.version)
            $keys = @($m.signatures.PSObject.Properties.Name)
            $sigOk = $true
            foreach ($n in @('3dmloader.dll', 'd3d11.dll', 'd3dcompiler_47.dll')) { if ($keys -notcontains $n) { $sigOk = $false } }
            $res.SignaturesOk = $sigOk
            if ($ExpectedVersion -and $res.ManifestVersion -and ((ConvertTo-VersionKey $res.ManifestVersion) -ne (ConvertTo-VersionKey $ExpectedVersion))) { $res.VersionOk = $false }
        } catch {
            $res.Error = 'Manifest.json 无法解析：' + $_.Exception.Message
        }
    }
    $res.Ok = [bool]($missing.Count -eq 0 -and $res.ManifestVersion -and $res.SignaturesOk -and $res.VersionOk -and (-not $res.Error))
    return $res
}

function Get-XxmiExpectedLibsVersion([string]$Root, [string]$Preferred = '') {
    if ($Preferred) { $v = ConvertTo-XxmiVersion $Preferred; if ($v) { return $v } }
    $v = Get-XxmiConfigLibsVersion $Root
    if ($v) { return $v }
    try {
        $o = Get-XxmiOfflineAssets
        if ($o -and $o.LibsVersion) { return (ConvertTo-XxmiVersion ([string]$o.LibsVersion)) }
    } catch {}
    return ''
}

function Write-XxmiPackageCache {
    # 把运行库三个 DLL 和官方 Manifest.json 写入 Resources\Packages\XXMI，让 XXMI Launcher 认为运行库已安装。
    param([string]$TargetRoot, [string]$ZzmiDir, [string]$ManifestPath, [string]$LibsVersion = '', [string[]]$FallbackZips = @())
    if (-not $TargetRoot) { throw '缺少 XXMI 安装目录' }
    if (-not $ManifestPath -or -not (Test-Path -LiteralPath $ManifestPath)) { throw '缺少运行库清单 Manifest.json，无法写入包缓存' }
    $dlls = @('3dmloader.dll', 'd3d11.dll', 'd3dcompiler_47.dll')
    $extracted = @()
    foreach ($n in $dlls) {
        $src = Join-Path $ZzmiDir $n
        if (Test-Path -LiteralPath $src) { continue }
        # 旧版离线包可能缺 3dmloader.dll：从离线/在线运行库包补到 ZZMI 目录，再写入缓存。
        $found = $false
        foreach ($z in @($FallbackZips)) {
            if (-not $z -or -not (Test-Path -LiteralPath $z)) { continue }
            try {
                Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
                $zip = [IO.Compression.ZipFile]::OpenRead($z)
                try {
                    $hit = @($zip.Entries | Where-Object { ([string]$_.FullName -replace '\\', '/') -ieq $n } | Select-Object -First 1)
                    if ($hit.Count -gt 0) {
                        $fs = [IO.File]::Open($src, [IO.FileMode]::Create, [IO.FileAccess]::Write)
                        try { $es = $hit[0].Open(); try { $es.CopyTo($fs) } finally { $es.Dispose() } } finally { $fs.Dispose() }
                        $found = $true
                    }
                } finally { $zip.Dispose() }
            } catch { Write-Log ('XXMI: 从压缩包补 ' + $n + ' 失败: ' + $_.Exception.Message) }
            if ($found) { break }
        }
        if (-not $found) { throw ('运行库文件缺失：' + $n) }
        $extracted += $n
    }
    $mv = ''
    try {
        $j = Get-Content -LiteralPath $ManifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
        $mv = ConvertTo-XxmiVersion ([string]$j.version)
        if ($LibsVersion -and $mv -and ((ConvertTo-VersionKey $mv) -ne (ConvertTo-VersionKey $LibsVersion))) { throw ('Manifest.json 版本为 ' + $mv + '，与运行库版本 ' + $LibsVersion + ' 不一致') }
        $keys = @($j.signatures.PSObject.Properties.Name)
        foreach ($n in $dlls) { if ($keys -notcontains $n) { throw ('Manifest.json 缺少签名：' + $n) } }
    } catch {
        throw ('Manifest.json 校验失败：' + $_.Exception.Message)
    }
    $dir = Join-Path $TargetRoot 'Resources\Packages\XXMI'
    $null = New-Item -ItemType Directory -Force -Path $dir
    foreach ($n in $dlls) { Copy-Item -LiteralPath (Join-Path $ZzmiDir $n) -Destination (Join-Path $dir $n) -Force }
    Copy-Item -LiteralPath $ManifestPath -Destination (Join-Path $dir 'Manifest.json') -Force
    Write-Log ('XXMI: 已写入运行库包缓存 ' + $dir)
    return [pscustomobject]@{ Ok = $true; Path = $dir; Files = @($dlls + 'Manifest.json'); Extracted = @($extracted); ManifestVersion = $mv }
}

function Get-XxmiDiagnostics {
    # 给网页端的一站式体检：包好不好、装好的目录缺不缺、有没有杀软痕迹
    $o = Get-XxmiOfflineAssets
    $m = Get-XxmiManifest
    $pc = if ([string]$o.Portable) { Test-XxmiPackageIntegrity ([string]$o.Portable) 'portable' } else { $null }
    $pl = if ([string]$o.Plugin) { Test-XxmiPackageIntegrity ([string]$o.Plugin) 'plugin' } else { $null }
    $lm = if ([string]$o.LibsManifest) { Test-XxmiPackageIntegrity ([string]$o.LibsManifest) 'libsmanifest' } else { $null }
    $st = Get-XxmiState
    $tree = $null
    $cacheChk = $null
    if ($st.Launcher -and $st.Root -and (Test-Path -LiteralPath ([string]$st.Root))) {
        $zzmi = Join-Path ([string]$st.Root) 'ZZMI'
        $tree = Test-XxmiTree $zzmi 'plugin'
        $ss = Read-XxmiSourceState -Root ([string]$st.Root) -Launcher ([string]$st.Launcher)
        $expectedLibs = Get-XxmiExpectedLibsVersion ([string]$st.Root) ([string]$ss.LibsVersion)
        $cacheChk = Test-XxmiPackageCache ([string]$st.Root) $expectedLibs
    }
    $av = Get-XxmiAntivirusEvidence
    return [pscustomobject]@{
        installed     = [bool]$st.Launcher
        manifest      = [bool]$m.Ok
        manifestError = [string]$m.Error
        portable      = $pc
        plugin        = $pl
        libsManifest  = $lm
        installedRoot = [string]$st.Root
        packageCache  = $cacheChk
        packageCacheOk = $(if (-not $st.Launcher) { $true } elseif ($cacheChk) { [bool]$cacheChk.Ok } else { $false })
        packageCacheMissing = $(if ($cacheChk) { @($cacheChk.Missing) } else { @() })
        treeOk        = $(if (-not $st.Launcher) { $true } elseif ($tree) { [bool]$tree.Ok } else { $false })
        treeMissing   = $(if ($tree) { @($tree.Missing) } else { @() })
        antivirus     = $av
    }
}

function Get-XxmiAssetQuickCode([string]$Path, [string]$Id) {
    # 部署面板只做「文件在不在 / 大小对不对」的毫秒级检查；SHA-256 与解压由「检查」按钮按需做。
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return 'ASSET_MISSING' }
    try {
        $pkg = Get-XxmiManifestPackage $Id
        if ($pkg) {
            $len = [long](Get-Item -LiteralPath $Path).Length
            if ([long]$pkg.Size -gt 0 -and $len -ne [long]$pkg.Size) { return 'ASSET_CORRUPT' }
        }
    } catch {}
    return 'OK'
}

function ConvertTo-XxmiVersion([string]$Value) {
    # 版本号统一成不带 v 的数字串，方便比较与显示
    $v = ([string]$Value).Trim()
    if (-not $v) { return '' }
    try {
        $m = [regex]::Match($v, '\d+(?:\.\d+){1,3}')
        if ($m.Success) { return $m.Value }
    } catch {}
    return ''
}

function Get-XxmiLauncherVersion([string]$Exe) {
    if (-not $Exe -or -not (Test-Path -LiteralPath $Exe)) { return '' }
    try {
        $vi = (Get-Item -LiteralPath $Exe).VersionInfo
        $v = ConvertTo-XxmiVersion ([string]$vi.ProductVersion)
        if (-not $v) { $v = ConvertTo-XxmiVersion ([string]$vi.FileVersion) }
        return $v
    } catch { return '' }
}

function Read-XxmiSourceState {
    # 记录这套 XXMI 是离线包还是在线下载装的；只有状态里的根目录与当前检测到的根一致才算有效。
    param([string]$Root = '', [string]$Launcher = '')
    $res = [pscustomobject]@{
        Exists = $false; Valid = $false; Root = ''; Source = ''; SourceLabel = ''
        LauncherVersion = ''; LibsVersion = ''; ZzmiVersion = ''; InstalledAt = ''
        Shortcut = ''; ManagedLauncher = @(); ManagedZzmi = @(); Stale = $false
    }
    $f = Join-Path $script:AppDir 'xxmi-install-state.json'
    if (-not (Test-Path -LiteralPath $f)) { return $res }
    $res.Exists = $true
    $j = $null
    try { $j = Get-Content -LiteralPath $f -Raw -Encoding UTF8 | ConvertFrom-Json } catch { return $res }
    if (-not $j) { return $res }
    try {
        $res.Root = [string]$j.root
        $res.Source = [string]$j.source
        if ($res.Source -eq 'offline') { $res.SourceLabel = '离线版' }
        elseif ($res.Source -eq 'online') { $res.SourceLabel = '在线版' }
        $res.LauncherVersion = [string]$j.launcherVersion
        $res.LibsVersion = [string]$j.libsVersion
        $res.ZzmiVersion = [string]$j.zzmiVersion
        $res.InstalledAt = [string]$j.installedAt
        $res.Shortcut = [string]$j.shortcut
        if ($j.managed) {
            if ($j.managed.launcher) { $res.ManagedLauncher = @($j.managed.launcher | Where-Object { $_ } | ForEach-Object { [string]$_ }) }
            if ($j.managed.zzmi) { $res.ManagedZzmi = @($j.managed.zzmi | Where-Object { $_ } | ForEach-Object { [string]$_ }) }
        }
    } catch {}
    $curRoot = [string]$Root
    $curExe = [string]$Launcher
    if (-not $curRoot -or -not $curExe) {
        try { $st = Get-XxmiState; $curRoot = [string]$st.Root; $curExe = [string]$st.Launcher } catch {}
    }
    $res.Valid = [bool]($res.Root -and $res.Source -and $curRoot -and $curExe -and ($res.Root.TrimEnd('\') -ieq $curRoot.TrimEnd('\')) -and (Test-Path -LiteralPath $curExe))
    if ($res.Valid) {
        $actual = Get-XxmiLauncherVersion $curExe
        if ($actual -and $res.LauncherVersion -and ((ConvertTo-VersionKey $actual) -ne (ConvertTo-VersionKey $res.LauncherVersion))) { $res.Stale = $true }
    } else {
        # 换了根目录或者文件被删掉时，来源就不能再相信了（按来源未知处理）
        $res.Source = ''
        $res.SourceLabel = ''
    }
    return $res
}

function Save-XxmiSourceState {
    param(
        [string]$Source, [string]$Root, [string]$LauncherVersion = '', [string]$LibsVersion = '',
        [string]$ZzmiVersion = '', [string[]]$ManagedLauncher = @(), [string[]]$ManagedZzmi = @(),
        [string]$Shortcut = ''
    )
    $obj = [ordered]@{
        schema = 1
        root = [string]$Root
        source = [string]$Source
        launcherVersion = [string]$LauncherVersion
        libsVersion = [string]$LibsVersion
        zzmiVersion = [string]$ZzmiVersion
        installedAt = (Get-Date).ToString('o')
        shortcut = [string]$Shortcut
        managed = [ordered]@{
            launcher = @($ManagedLauncher)
            zzmi = @($ManagedZzmi)
        }
    }
    $f = Join-Path $script:AppDir 'xxmi-install-state.json'
    $tmp = $f + '.tmp'
    [IO.File]::WriteAllText($tmp, ($obj | ConvertTo-Json -Depth 6), (New-Object Text.UTF8Encoding($false)))
    if (Test-Path -LiteralPath $f) { [IO.File]::Replace($tmp, $f, [NullString]::Value) } else { [IO.File]::Move($tmp, $f) }
}

function Read-XxmiInstallLock {
    # API 启动前先用它挡一下；真正互斥靠 Enter-XxmiInstallLock 的 CreateNew 原子创建。
    $res = [pscustomobject]@{ Busy = $false; JobId = ''; Pid = 0; StartedAt = '' }
    $f = Join-Path $script:AppDir 'xxmi-install.lock'
    if (-not (Test-Path -LiteralPath $f)) { return $res }
    $j = $null
    try { $j = Get-Content -LiteralPath $f -Raw -Encoding UTF8 | ConvertFrom-Json } catch {
        try {
            if (((Get-Date) - (Get-Item -LiteralPath $f).LastWriteTime).TotalMinutes -lt 30) { $res.Busy = $true }
            else { Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue }
        } catch {}
        return $res
    }
    $pidVal = 0
    try { $pidVal = [int]$j.pid } catch {}
    $age = 0.0
    try { $age = ((Get-Date) - [datetime]::Parse([string]$j.startedAt)).TotalMinutes } catch { $age = 0.0 }
    $alive = $false
    if ($pidVal -gt 0) { try { $alive = [bool](Get-Process -Id $pidVal -ErrorAction SilentlyContinue) } catch {} }
    if ($alive -and $age -lt 30) {
        $res.Busy = $true
        $res.JobId = [string]$j.jobId
        $res.Pid = $pidVal
        $res.StartedAt = [string]$j.startedAt
    } else {
        try { Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue } catch {}
    }
    return $res
}

function Enter-XxmiInstallLock([string]$JobId) {
    $f = Join-Path $script:AppDir 'xxmi-install.lock'
    $fs = $null
    try {
        $fs = [IO.File]::Open($f, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::Read)
        $obj = [pscustomobject]@{ jobId = $JobId; pid = $PID; startedAt = (Get-Date).ToString('o') }
        $bytes = [Text.Encoding]::UTF8.GetBytes(($obj | ConvertTo-Json -Compress))
        $fs.Write($bytes, 0, $bytes.Length)
        $fs.Flush()
        return $true
    } catch { return $false } finally {
        if ($fs) { try { $fs.Dispose() } catch {} }
    }
}

function Exit-XxmiInstallLock([string]$JobId) {
    $f = Join-Path $script:AppDir 'xxmi-install.lock'
    if (-not (Test-Path -LiteralPath $f)) { return }
    try {
        $j = Get-Content -LiteralPath $f -Raw -Encoding UTF8 | ConvertFrom-Json
        if ((-not $j.jobId) -or ([string]$j.jobId -eq $JobId)) { Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue }
    } catch {}
}

function Get-GitHubLatestRelease([string]$Repo) {
    # 先走系统网络（系统代理若开着也能用），失败再清掉代理直连重试一次。
    $url = 'https://api.github.com/repos/' + $Repo + '/releases/latest'
    $prev = [Net.WebRequest]::DefaultWebProxy
    try {
        try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.ServicePointManager]::SecurityProtocol } catch {}
        try { return (Invoke-RestMethod -Uri $url -UserAgent $script:UA -TimeoutSec 20 -ErrorAction Stop) } catch {
            try { [Net.WebRequest]::DefaultWebProxy = [Net.GlobalProxySelection]::GetEmptyWebProxy() } catch {}
            return (Invoke-RestMethod -Uri $url -UserAgent $script:UA -TimeoutSec 20 -ErrorAction Stop)
        }
    } finally {
        try { [Net.WebRequest]::DefaultWebProxy = $prev } catch {}
    }
}

function Get-XxmiGitHubRelease([string]$Repo) {
    return (Get-GitHubLatestRelease -Repo $Repo)
}

function Select-XxmiReleaseAsset($Release, [string[]]$Patterns) {
    if (-not $Release) { return $null }
    $assets = @($Release.assets)
    foreach ($pat in @($Patterns)) {
        $a = $assets | Where-Object { [string]$_.name -like $pat -and [string]$_.name -notlike '*.msi' } | Select-Object -First 1
        if ($a) { return $a }
    }
    return $null
}

function New-XxmiPlanAsset($Asset, [string]$Id, [string]$Repo, [string]$Version, [string[]]$Required, [string]$Kind = 'zip', [string]$CacheName = '') {
    $sha = ''
    try { if ([string]$Asset.digest -match '^sha256:([0-9a-fA-F]{64})$') { $sha = $Matches[1].ToLower() } } catch {}
    $name = [string]$Asset.name
    if (-not $CacheName) { $CacheName = $name }
    return [pscustomobject]@{
        Id = $Id; Repo = $Repo; Name = $name; Version = $Version
        Url = [string]$Asset.browser_download_url; Size = [long]$Asset.size
        Sha256 = $sha; Required = @($Required); Kind = $Kind; CacheName = $CacheName
    }
}

function Get-XxmiOnlinePlanFromReleases($LauncherRelease, $LibsRelease, $ZzmiRelease) {
    # 纯解析：把三个 GitHub release JSON 转成三个包的下载计划；网络请求在外面做，方便单独测试。
    foreach ($rel in @($LauncherRelease, $LibsRelease, $ZzmiRelease)) {
        if (-not $rel) { throw 'GH_API_FAILED|读取 GitHub 最新版本失败，请检查网络后重试' }
    }
    $lv = ConvertTo-XxmiVersion ([string]$LauncherRelease.tag_name)
    $lvs = ConvertTo-XxmiVersion ([string]$LibsRelease.tag_name)
    $zv = ConvertTo-XxmiVersion ([string]$ZzmiRelease.tag_name)
    if (-not $lv -or -not $lvs -or -not $zv) { throw 'GH_API_FAILED|GitHub 返回的版本号为空，暂时无法确定最新版' }
    $a1 = Select-XxmiReleaseAsset $LauncherRelease @('XXMI-Launcher-Portable-*.zip', '*Portable*.zip')
    $a2 = Select-XxmiReleaseAsset $LibsRelease @('XXMI-PACKAGE-*.zip')
    $a3 = Select-XxmiReleaseAsset $ZzmiRelease @('ZZMI-PACKAGE-*.zip')
    $a4 = Select-XxmiReleaseAsset $LibsRelease @('Manifest.json')
    if (-not $a1) { throw 'GH_ASSET_MISSING|XXMI Launcher 最新版里没有 Portable zip' }
    if (-not $a2) { throw 'GH_ASSET_MISSING|XXMI-Libs-Package 最新版里没有运行库压缩包' }
    if (-not $a3) { throw 'GH_ASSET_MISSING|ZZMI-Package 最新版里没有插件压缩包' }
    if (-not $a4) { throw 'GH_ASSET_MISSING|XXMI-Libs-Package 最新版里没有 Manifest.json' }
    $assets = @(
        (New-XxmiPlanAsset $a1 'portable' 'SpectrumQT/XXMI-Launcher' $lv @('Resources/Bin/XXMI Launcher.exe')),
        (New-XxmiPlanAsset $a2 'libs' 'SpectrumQT/XXMI-Libs-Package' $lvs @('3dmloader.dll', 'd3d11.dll', 'd3dcompiler_47.dll')),
        (New-XxmiPlanAsset $a3 'zzmi' 'leotorrez/ZZMI-Package' $zv @('d3dx.ini', 'Core/ZZMI/help.ini')),
        (New-XxmiPlanAsset $a4 'libsmanifest' 'SpectrumQT/XXMI-Libs-Package' $lvs @() 'json' ('Manifest-' + $lvs + '.json'))
    )
    return [pscustomobject]@{ Source = 'online'; LauncherVersion = $lv; LibsVersion = $lvs; ZzmiVersion = $zv; Assets = $assets }
}

function Get-XxmiOnlinePlan {
    $lr = $null; $br = $null; $zr = $null
    try { $lr = Get-XxmiGitHubRelease 'SpectrumQT/XXMI-Launcher' } catch { throw ('GH_API_FAILED|读取 XXMI Launcher 最新版失败：' + $_.Exception.Message) }
    try { $br = Get-XxmiGitHubRelease 'SpectrumQT/XXMI-Libs-Package' } catch { throw ('GH_API_FAILED|读取 XXMI 运行库最新版失败：' + $_.Exception.Message) }
    try { $zr = Get-XxmiGitHubRelease 'leotorrez/ZZMI-Package' } catch { throw ('GH_API_FAILED|读取 ZZMI 插件最新版失败：' + $_.Exception.Message) }
    return Get-XxmiOnlinePlanFromReleases $lr $br $zr
}

function Get-XxmiOnlineCacheDir {
    $dir = Join-Path (Get-ZzzCacheDir) 'xxmi'
    try { if (-not (Test-Path -LiteralPath $dir)) { $null = New-Item -ItemType Directory -Path $dir -Force } } catch {}
    return $dir
}

function Test-XxmiOnlineAssetFile([string]$Path, $Asset) {
    $res = [pscustomobject]@{ Ok = $false; Code = 'ONLINE_DOWNLOAD_FAILED'; Message = '' }
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { $res.Message = '文件不存在'; return $res }
    $f = Get-Item -LiteralPath $Path
    if ([long]$Asset.Size -gt 0 -and [long]$f.Length -ne [long]$Asset.Size) {
        $res.Code = 'ONLINE_VERIFY_FAILED'; $res.Message = ('文件大小不符：' + $f.Length + '/' + $Asset.Size); return $res
    }
    if ([string]$Asset.Sha256) {
        $h = ''
        try { $h = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLower() } catch {}
        if ($h -ne ([string]$Asset.Sha256).ToLower()) { $res.Code = 'ONLINE_VERIFY_FAILED'; $res.Message = 'SHA-256 校验不一致'; return $res }
    }
    $isJson = ([string]$Asset.Kind -eq 'json' -or ([IO.Path]::GetExtension($Path) -ieq '.json'))
    if (-not $isJson) {
        $ent = Test-XxmiZipEntries $Path @($Asset.Required)
        if (-not $ent.Ok) {
            $res.Code = 'ONLINE_VERIFY_FAILED'; $res.Message = ('压缩包缺少关键文件：' + (@($ent.Missing) -join '、')); return $res
        }
    } else {
        try {
            $mj = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
            $sig = @($mj.signatures.PSObject.Properties.Name)
            foreach ($need in @('3dmloader.dll', 'd3d11.dll', 'd3dcompiler_47.dll')) {
                if ($sig -notcontains $need) { $res.Code = 'ONLINE_VERIFY_FAILED'; $res.Message = ('Manifest.json 缺少签名：' + $need); return $res }
            }
        } catch {
            $res.Code = 'ONLINE_VERIFY_FAILED'; $res.Message = 'Manifest.json 不是有效的 JSON'; return $res
        }
    }
    $res.Ok = $true; $res.Code = 'OK'; return $res
}

function Get-XxmiOnlineAssetFile($Asset, [string]$CacheDir, [int]$PctFrom, [int]$PctTo) {
    $cacheName = [string]$Asset.CacheName
    if (-not $cacheName) { $cacheName = [string]$Asset.Name }
    $dest = Join-Path $CacheDir $cacheName
    if (Test-Path -LiteralPath $dest) {
        $v = Test-XxmiOnlineAssetFile $dest $Asset
        if ($v.Ok) {
            Write-Log ('XXMI 在线: 复用缓存 ' + [string]$Asset.Name)
            return $dest
        }
        try { Remove-Item -LiteralPath $dest -Force -ErrorAction SilentlyContinue } catch {}
    }
    $part = $dest + '.part'
    try { if (Test-Path -LiteralPath $part) { Remove-Item -LiteralPath $part -Force -ErrorAction SilentlyContinue } } catch {}
    $lastErr = ''
    $verifyFailed = $false
    $ok = $false
    if ([string]$Asset.Sha256) {
        # 有官方 SHA-256：先按既有逻辑走 GitHub 镜像；下载后必须校验通过才算数。
        try {
            Download-GBFile ([string]$Asset.Url) $part '' $null $cacheName ([long]$Asset.Size) $PctFrom $PctTo
        } catch {
            $lastErr = $_.Exception.Message
            if ($lastErr -like '*已取消*') { throw }
        }
        if (Test-Path -LiteralPath $part) {
            $v = Test-XxmiOnlineAssetFile $part $Asset
            if ($v.Ok) { $ok = $true }
            else {
                $lastErr = $v.Message; $verifyFailed = $true
                try { Remove-Item -LiteralPath $part -Force -ErrorAction SilentlyContinue } catch {}
            }
        }
        if (-not $ok) {
            # 镜像或校验失败：删掉后改用 GitHub 官方直链重新下一次，再校验。
            try {
                Download-GBFileSingle ([string]$Asset.Url) $part '' $cacheName ([long]$Asset.Size) $PctFrom $PctTo
                $v = Test-XxmiOnlineAssetFile $part $Asset
                if ($v.Ok) { $ok = $true }
                else {
                    $lastErr = $v.Message; $verifyFailed = $true
                    try { Remove-Item -LiteralPath $part -Force -ErrorAction SilentlyContinue } catch {}
                }
            } catch {
                $lastErr = $_.Exception.Message; $verifyFailed = $false
                if ($lastErr -like '*已取消*') { throw }
            }
        }
    } else {
        # API 没给校验值时不敢用第三方镜像，只从官方直链下载，并校验大小与 zip 必需条目。
        try {
            Download-GBFileSingle ([string]$Asset.Url) $part '' $cacheName ([long]$Asset.Size) $PctFrom $PctTo
            $v = Test-XxmiOnlineAssetFile $part $Asset
            if ($v.Ok) { $ok = $true }
            else {
                $lastErr = $v.Message; $verifyFailed = $true
                try { Remove-Item -LiteralPath $part -Force -ErrorAction SilentlyContinue } catch {}
            }
        } catch {
            $lastErr = $_.Exception.Message; $verifyFailed = $false
            if ($lastErr -like '*已取消*') { throw }
        }
    }
    if (-not $ok) {
        try { if (Test-Path -LiteralPath $part) { Remove-Item -LiteralPath $part -Force -ErrorAction SilentlyContinue } } catch {}
        if ($verifyFailed) { throw ('ONLINE_VERIFY_FAILED|下载的 ' + [string]$Asset.Name + ' 校验失败：' + $lastErr) }
        throw ('ONLINE_DOWNLOAD_FAILED|下载 ' + [string]$Asset.Name + ' 失败：' + $lastErr)
    }
    try { Move-Item -LiteralPath $part -Destination $dest -Force -ErrorAction Stop } catch {
        throw ('ONLINE_DOWNLOAD_FAILED|保存下载文件失败：' + $_.Exception.Message)
    }
    Write-Log ('XXMI 在线: 已下载 ' + [string]$Asset.Name + ' (' + $Asset.Size + ' B)')
    return $dest
}

function Get-XxmiZipManagedList([string]$ZipPath, [string]$Prefix = '') {
    # 记录包内所有普通文件相对安装根的路径，用于切换来源时清理上一来源多出来的文件。
    $out = @()
    try {
        foreach ($n in @(Get-XxmiZipEntryNames $ZipPath)) {
            $rel = ([string]$n -replace '\\', '/').TrimStart('/')
            if (-not $rel -or $rel.EndsWith('/')) { continue }
            if ($rel -ieq 'XXMI Launcher Config.json') { continue }
            if ($rel -match '(?i)^ZZMI/Mods(/|$)') { continue }
            $full = if ($Prefix) { $Prefix.TrimEnd('/') + '/' + $rel } else { $rel }
            $full = $full -replace '/', '\'
            if ($out -notcontains $full) { $out += $full }
        }
    } catch {}
    return $out
}

function Remove-XxmiStaleManaged {
    # 只删旧来源 managed 清单里、且新来源不再提供的文件；Mods 与配置文件永远不碰。
    param([string]$Root, [string[]]$OldPaths = @(), [string[]]$NewPaths = @())
    $rootFull = [IO.Path]::GetFullPath($Root).TrimEnd('\')
    $keep = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($p in @($NewPaths)) { [void]$keep.Add(([string]$p).Trim().TrimStart('\', '/').Replace('/', '\')) }
    $dirs = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($p in @($OldPaths)) {
        $rel = ([string]$p).Trim().TrimStart('\', '/').Replace('/', '\')
        if (-not $rel) { continue }
        if ($rel -match '(?i)^ZZMI\\Mods(\\|$)') { continue }
        if ($rel -ieq 'XXMI Launcher Config.json') { continue }
        if ($keep.Contains($rel)) { continue }
        $full = Join-Path $rootFull $rel
        try {
            $fullFull = [IO.Path]::GetFullPath($full)
            if (-not $fullFull.StartsWith($rootFull + '\', [System.StringComparison]::OrdinalIgnoreCase)) { continue }
            if (Test-Path -LiteralPath $fullFull -PathType Leaf) {
                Remove-Item -LiteralPath $fullFull -Force -ErrorAction Stop
                $parent = Split-Path -Parent $fullFull
                while ($parent -and $parent.Length -gt $rootFull.Length -and $parent.StartsWith($rootFull + '\', [System.StringComparison]::OrdinalIgnoreCase)) {
                    [void]$dirs.Add($parent)
                    $parent = Split-Path -Parent $parent
                }
            }
        } catch {}
    }
    foreach ($d in @($dirs | Sort-Object { $_.Length } -Descending)) {
        try {
            if ((Test-Path -LiteralPath $d -PathType Container) -and -not (Get-ChildItem -LiteralPath $d -Force -ErrorAction SilentlyContinue | Select-Object -First 1)) {
                Remove-Item -LiteralPath $d -Force -ErrorAction SilentlyContinue
            }
        } catch {}
    }
}


function Get-XxmiDeployInfo {
    # 1.4.5：打开「部署 XXMI」面板用的轻量信息。绝不做哈希、不查 Defender、不解 zip，
    # 否则慢机器上点菜单后十几秒没反应（用户以为按钮没生效）。
    $s = Get-XxmiState
    $o = Get-XxmiOfflineAssets
    $m = Get-XxmiManifest
    $ss = Read-XxmiSourceState -Root ([string]$s.Root) -Launcher ([string]$s.Launcher)
    $actualVersion = Get-XxmiLauncherVersion ([string]$s.Launcher)
    $portable = ''
    if ($o -and [string]$o.Portable) { $portable = [string]$o.Portable }
    $plugin = ''
    if ($o -and [string]$o.Plugin) { $plugin = [string]$o.Plugin }
    $tree = $null
    $cacheChk = $null
    if ($s.Launcher -and $s.Root) {
        $tree = Test-XxmiTree (Join-Path ([string]$s.Root) 'ZZMI') 'plugin'
        $expectedLibs = Get-XxmiExpectedLibsVersion ([string]$s.Root) ([string]$ss.LibsVersion)
        $cacheChk = Test-XxmiPackageCache ([string]$s.Root) $expectedLibs
    }
    return [pscustomobject]@{
        installed = [bool]$s.Launcher
        launcher = [string]$s.Launcher
        root = [string]$s.Root
        zzmi = [bool]$s.Zzmi
        complete = [bool]($s.Launcher -and $s.Zzmi)
        source = [string]$ss.Source
        sourceLabel = [string]$ss.SourceLabel
        sourceStale = [bool]$ss.Stale
        launcherVersion = $actualVersion
        libsVersion = [string]$ss.LibsVersion
        zzmiVersion = [string]$ss.ZzmiVersion
        modsPath = $(if ($s.Root) { Join-Path ([string]$s.Root) 'ZZMI\Mods' } else { '' })
        shortcut = (Join-Path ([Environment]::GetFolderPath('Desktop')) 'XXMI 启动器.lnk')
        shortcutPath = (Join-Path ([Environment]::GetFolderPath('Desktop')) 'XXMI 启动器.lnk')
        shortcutExists = [bool](Test-Path -LiteralPath (Join-Path ([Environment]::GetFolderPath('Desktop')) 'XXMI 启动器.lnk'))
        hasOffline = [bool]($portable -or $plugin)
        portableSize = $(if ($portable -and (Test-Path -LiteralPath $portable)) { [long](Get-Item -LiteralPath $portable).Length } else { 0 })
        manifest = [bool]$m.Ok
        manifestError = [string]$m.Error
        assetPortable = (Get-XxmiAssetQuickCode $portable 'portable')
        assetPlugin = (Get-XxmiAssetQuickCode $plugin 'plugin')
        assetLibsManifest = $(if ($o -and [string]$o.LibsManifest) { Get-XxmiAssetQuickCode ([string]$o.LibsManifest) 'libsmanifest' } else { 'ASSET_MISSING' })
        offlineReady = [bool]($m.Ok -and $portable -and $plugin -and $o.LibsManifest -and ((Get-XxmiAssetQuickCode $portable 'portable') -eq 'OK') -and ((Get-XxmiAssetQuickCode $plugin 'plugin') -eq 'OK') -and ((Get-XxmiAssetQuickCode ([string]$o.LibsManifest) 'libsmanifest') -eq 'OK'))
        offlineVersions = [pscustomobject]@{
            launcher = (ConvertTo-XxmiVersion ([string]$o.LauncherVersion))
            libs = (ConvertTo-XxmiVersion ([string]$o.LibsVersion))
            zzmi = (ConvertTo-XxmiVersion ([string]$o.ZzmiVersion))
        }
        treeOk = $(if (-not $s.Launcher) { $true } elseif ($tree) { [bool]$tree.Ok } else { $false })
        treeMissing = $(if ($tree) { @($tree.Missing) } else { @() })
        packageCacheOk = $(if (-not $s.Launcher) { $true } elseif ($cacheChk) { [bool]$cacheChk.Ok } else { $false })
        packageCacheMissing = $(if ($cacheChk) { @($cacheChk.Missing) } else { @() })
        packageCacheVersion = $(if ($cacheChk) { [string]$cacheChk.ManifestVersion } else { '' })
        antivirus = $false
        avHint = ''
        diagChecked = $false
    }
}

function Split-XxmiError([string]$Raw) {
    # 结构化失败码约定：'CODE|人类可读说明'
    $code = 'INSTALL_FAILED'
    $msg = [string]$Raw
    try {
        $i = $msg.IndexOf('|')
        if ($i -gt 0 -and $i -lt 40) {
            $code = $msg.Substring(0, $i)
            $msg = $msg.Substring($i + 1)
        }
    } catch {}
    return [pscustomobject]@{ Code = $code; Message = $msg }
}

function Get-XxmiFailureData([string]$Raw) {
    # 统一失败对象：带错误码 + 体检结果，供 API 和作业子进程共用
    $e = Split-XxmiError $Raw
    $dg = $null
    try { $dg = Get-XxmiDiagnostics } catch {}
    try { Write-BridgeLog ('xxmi failure code=' + $e.Code + ' msg=' + $e.Message) } catch {}
    return [pscustomobject]@{
        ok = $false
        code = $e.Code
        message = $e.Message
        missing = $(if ($dg) { @($dg.treeMissing) } else { @() })
        antivirus = $(if ($dg) { [bool]$dg.antivirus.Detected } else { $false })
        avHint = $(if ($dg) { [string]$dg.antivirus.Hint } else { '' })
        assetPortable = $(if ($dg -and $dg.portable) { [string]$dg.portable.Code } else { '' })
        assetPlugin = $(if ($dg -and $dg.plugin) { [string]$dg.plugin.Code } else { '' })
        manifest = $(if ($dg) { [bool]$dg.manifest } else { $false })
    }
}

function Send-XxmiFailure([long]$Id, [string]$Raw) {
    # 安装/修复失败统一回包：带上体检结果，网页端可以直接给「还原+白名单」指引
    $fd = Get-XxmiFailureData $Raw
    Send-UiReply ([pscustomobject]@{ id = $Id; ok = $true; data = $fd })
}

function Get-XxmiImporterTarget([string]$Root = '') {
    # 跟着 XXMI 现有配置走；没有配置就用客户选的安装目录（再不行才用它自己的默认位置）
    $cfg = Get-XxmiConfigPath
    if (Test-Path -LiteralPath $cfg) {
        try {
            $j = Get-Content -LiteralPath $cfg -Raw -Encoding UTF8 | ConvertFrom-Json
            $p = [string]$j.Importers.ZZMI.Importer.importer_folder
            if ($p) {
                $p = $p -replace '/', '\'
                if (-not [IO.Path]::IsPathRooted($p)) {
                    $base = Split-Path -Parent $cfg
                    if ($Root) { $base = $Root }
                    $p = Join-Path $base $p
                }
                return $p
            }
        } catch {}
    }
    if ($Root) { return (Join-Path $Root 'ZZMI') }
    return (Join-Path (Join-Path $env:APPDATA 'XXMI Launcher') 'ZZMI')
}

function Expand-XxmiZip([string]$zipPath, [string]$target) {
    if (-not (Test-Path -LiteralPath $zipPath)) { throw ('缺少压缩包：' + $zipPath) }
    $null = New-Item -ItemType Directory -Force -Path $target
    $7z = ''
    try { $zinfo = Resolve-ZzzSevenZip; if ($zinfo) { $7z = [string]$zinfo.Path } } catch {}
    if ($7z) {
        $p = Start-Process -FilePath $7z -ArgumentList @('x', '-y', '-bso0', '-bsp0', ('-o' + $target), $zipPath) -PassThru -WindowStyle Hidden
        $p.WaitForExit()
        if ($p.ExitCode -eq 0) { return }
        Write-Log ('XXMI 离线: 7z 解压返回 ' + $p.ExitCode + '，改用内置解压')
    }
    Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
    $tmp = Join-Path $env:TEMP ('xxmi_unzip_' + [Guid]::NewGuid().ToString('N'))
    try {
        [IO.Compression.ZipFile]::ExtractToDirectory($zipPath, $tmp)
        Get-ChildItem -LiteralPath $tmp -Force | ForEach-Object {
            Copy-Item -LiteralPath $_.FullName -Destination $target -Recurse -Force
        }
    } finally {
        try { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue } catch {}
    }
}

function Set-XxmiConfig([string]$importerFolder, [string]$TargetRoot = '', [string]$LauncherVersion = '', [string]$LibsVersion = '', [string]$ZzmiVersion = '', [string]$BackupSuffix = '.bak-before-switch') {
    # 让 XXMI 认为 ZZMI 已经部署过，不再弹 Install；离线/在线都用它，保留用户其它设置。
    if ($TargetRoot) {
        $cfg = Join-Path $TargetRoot 'XXMI Launcher Config.json'
    } else {
        $cfg = Get-XxmiConfigPath
    }
    $dir = Split-Path -Parent $cfg
    try { $null = New-Item -ItemType Directory -Force -Path $dir } catch {}
    $had = Test-Path -LiteralPath $cfg
    if (-not $had) {
        $tpl = (Get-XxmiOfflineAssets).Template
        if (-not $tpl) { Write-Log 'XXMI: 没有配置模板，无法创建配置'; return $false }
        try {
            $raw = Get-Content -LiteralPath $tpl -Raw -Encoding UTF8
            $esc = $importerFolder.Replace('\', '\\')
            $raw = $raw.Replace('__IMPORTER_FOLDER__', $esc)
            [IO.File]::WriteAllText($cfg, $raw, (New-Object Text.UTF8Encoding($false)))
            Write-Log ('XXMI: 用模板写了配置 ' + $cfg)
        } catch { Write-Log ('XXMI: 写配置模板失败 ' + $_.Exception.Message); return $false }
    } else {
        if (-not $BackupSuffix) { $BackupSuffix = '.bak-before-switch' }
        try { Copy-Item -LiteralPath $cfg -Destination ($cfg + $BackupSuffix) -Force -ErrorAction SilentlyContinue } catch {}
    }
    try {
        $j = Get-Content -LiteralPath $cfg -Raw -Encoding UTF8 | ConvertFrom-Json
        try { $j.Launcher.active_importer = 'ZZMI' } catch {}
        try {
            # 关闭 XXMI Launcher 自带的 GitHub 自动下载：它走 Python requests 不走系统代理，国内经常超时；更新统一由管理器负责。
            if ($j.Launcher.PSObject.Properties['auto_update']) { $j.Launcher.auto_update = $false }
            else { $j.Launcher | Add-Member -NotePropertyName 'auto_update' -NotePropertyValue $false }
        } catch { Write-Log ('XXMI: 关闭自动更新开关失败 ' + $_.Exception.Message) }
        try {
            $en = @($j.Launcher.enabled_importers | Where-Object { $_ })
            if (-not ($en -contains 'ZZMI')) { $j.Launcher.enabled_importers = @($en + 'ZZMI') }
        } catch {}
        try {
            $pkgs = $j.Packages.packages
            $pairs = @(
                @('Launcher', [string]$LauncherVersion),
                @('XXMI', [string]$LibsVersion),
                @('ZZMI', [string]$ZzmiVersion)
            )
            foreach ($pair in $pairs) {
                $name = [string]$pair[0]
                $ver = [string]$pair[1]
                $pkg = $null
                try { $pkg = $pkgs.$name } catch { $pkg = $null }
                if (-not $pkg) {
                    $pkg = [pscustomobject]@{
                        latest_version = ''; skipped_version = ''; deployed_version = ''
                        update_check_time = 0; latest_release_notes = ''; deployed_release_notes = ''
                    }
                    $pkgs | Add-Member -NotePropertyName $name -NotePropertyValue $pkg
                }
                if ($ver) {
                    foreach ($propName in @('deployed_version', 'latest_version')) {
                        try {
                            if ($pkg.PSObject.Properties[$propName]) { $pkg.$propName = $ver }
                            else { $pkg | Add-Member -NotePropertyName $propName -NotePropertyValue $ver }
                        } catch {}
                    }
                }
            }
        } catch { Write-Log ('XXMI: 更新版本字段失败 ' + $_.Exception.Message) }
        try {
            $node = $j
            foreach ($part in @('Importers', 'ZZMI', 'Importer')) {
                $prop = $node.PSObject.Properties[$part]
                if (-not $prop -or -not $prop.Value) {
                    $child = [pscustomobject]@{}
                    $node | Add-Member -NotePropertyName $part -NotePropertyValue $child -Force
                    $node = $child
                } else { $node = $prop.Value }
            }
            $folderVal = $importerFolder.Replace('\', '/')
            if ($node.PSObject.Properties['importer_folder']) { $node.importer_folder = $folderVal }
            else { $node | Add-Member -NotePropertyName 'importer_folder' -NotePropertyValue $folderVal }
        } catch { Write-Log ('XXMI: 更新导入器路径失败 ' + $_.Exception.Message) }
        $json = $j | ConvertTo-Json -Depth 40
        [IO.File]::WriteAllText($cfg, $json, (New-Object Text.UTF8Encoding($false)))
        Write-Log ('XXMI: 已更新配置 ' + $cfg)
        return $true
    } catch {
        Write-Log ('XXMI: 写配置失败 ' + $_.Exception.Message)
        return $false
    }
}

function Set-XxmiOfflineConfig([string]$importerFolder, [string]$pluginVersion, [string]$TargetRoot = '') {
    # 旧 WinForms 流程的兼容入口：只设置 ZZMI 版本，备份后缀沿用离线名
    return Set-XxmiConfig -importerFolder $importerFolder -TargetRoot $TargetRoot -LauncherVersion '' -LibsVersion '' -ZzmiVersion $pluginVersion -BackupSuffix '.bak-before-offline'
}

function Test-XxmiBundleFiles([string]$Base, [string[]]$Required) {
    $missing = @()
    foreach ($rel in @($Required)) {
        $r = ([string]$rel).Trim().Replace('/', '\').TrimStart('\')
        if (-not $r) { continue }
        $p = Join-Path $Base $r
        if (-not (Test-Path -LiteralPath $p)) { $missing += [string]$rel }
    }
    return [pscustomobject]@{ Ok = ($missing.Count -eq 0); Missing = @($missing) }
}

function Repair-XxmiPackageCache {
    # 1.4.7：不重新部署，只补齐 XXMI Launcher 启动时检查的 Resources\Packages\XXMI 缓存。
    $st = Get-XxmiState
    if (-not $st.Launcher -or -not $st.Root) { throw 'NOT_INSTALLED|XXMI 尚未安装' }
    $root = [string]$st.Root
    $zzmiDir = Join-Path $root 'ZZMI'
    $ss = Read-XxmiSourceState -Root $root -Launcher ([string]$st.Launcher)
    $expected = Get-XxmiExpectedLibsVersion $root ([string]$ss.LibsVersion)
    if (-not $expected) { throw 'CACHE_REPAIR_UNAVAILABLE|无法确定已安装的运行库版本，请点击「更新 Launcher + ZZMI」重新部署 XXMI' }
    $manifest = ''
    $fallback = @()
    $o = Get-XxmiOfflineAssets
    if ($o) {
        if ([string]$o.LibsManifest -and (Test-Path -LiteralPath ([string]$o.LibsManifest))) { $manifest = [string]$o.LibsManifest }
        if ([string]$o.Plugin -and (Test-Path -LiteralPath ([string]$o.Plugin))) { $fallback += [string]$o.Plugin }
    }
    $cacheDir = Get-XxmiOnlineCacheDir
    $onlineZip = Join-Path $cacheDir ('XXMI-PACKAGE-v' + $expected + '.zip')
    if (Test-Path -LiteralPath $onlineZip) { $fallback += $onlineZip }
    if (-not $manifest) {
        foreach ($n in @(('Manifest-' + $expected + '.json'), 'Manifest.json')) {
            $p = Join-Path $cacheDir $n
            if (Test-Path -LiteralPath $p) {
                try {
                    $mj = Get-Content -LiteralPath $p -Raw -Encoding UTF8 | ConvertFrom-Json
                    $mv = ConvertTo-XxmiVersion ([string]$mj.version)
                    if (-not $mv -or ((ConvertTo-VersionKey $mv) -eq (ConvertTo-VersionKey $expected))) { $manifest = $p; break }
                } catch {}
            }
        }
    }
    if (-not $manifest) { throw 'CACHE_REPAIR_UNAVAILABLE|找不到与已安装版本对应的 Manifest.json，请点击「更新 Launcher + ZZMI」重新部署 XXMI' }
    try { $w = Write-XxmiPackageCache -TargetRoot $root -ZzmiDir $zzmiDir -ManifestPath $manifest -LibsVersion $expected -FallbackZips $fallback } catch { throw ('INSTALL_FAILED|修复运行库缓存失败：' + $_.Exception.Message) }
    $cfg = Join-Path $root 'XXMI Launcher Config.json'
    if (Test-Path -LiteralPath $cfg) {
        try {
            $j = Get-Content -LiteralPath $cfg -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($j.Launcher.PSObject.Properties['auto_update']) { $j.Launcher.auto_update = $false } else { $j.Launcher | Add-Member -NotePropertyName 'auto_update' -NotePropertyValue $false }
            $json = $j | ConvertTo-Json -Depth 40
            [IO.File]::WriteAllText($cfg, $json, (New-Object Text.UTF8Encoding($false)))
        } catch {}
    }
    $pc = Test-XxmiPackageCache $root $expected
    return [pscustomobject]@{ Ok = [bool]$pc.Ok; packageCache = $pc; packageCacheOk = [bool]$pc.Ok; packageCacheMissing = @($pc.Missing); packageCacheVersion = [string]$pc.ManifestVersion; Extracted = @($w.Extracted); Path = [string]$w.Path }
}

function Install-XxmiBundle {
    # 离线/在线统一安装引擎：先完整校验/下载，失败不动现有安装；切换时强制覆盖并清掉上一来源多出来的文件。
    param(
        [string]$Source = 'offline',
        [string]$Target = '',
        $Plan = $null,
        [string]$JobId = '',
        [switch]$SkipShortcut
    )
    $Source = ([string]$Source).Trim().ToLower()
    if ($Source -ne 'offline' -and $Source -ne 'online') { throw ('INSTALL_FAILED|未知的安装来源：' + $Source) }
    $running = @()
    try { $running = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -like 'XXMI Launcher*' }) } catch {}
    if ($running.Count -gt 0) { throw 'XXMI_RUNNING|XXMI Launcher 正在运行，请先完全退出后再部署' }

    $lockId = if ($JobId) { [string]$JobId } else { 'direct-' + $PID + '-' + [Guid]::NewGuid().ToString('N') }
    if (-not (Enter-XxmiInstallLock $lockId)) {
        $lk = Read-XxmiInstallLock
        if ($lk.Busy) { throw ('BUSY|另一个 XXMI 部署任务正在进行（' + $lk.JobId + '），请等它完成') }
        throw 'BUSY|无法取得 XXMI 部署锁，请稍后重试'
    }
    try {
        Write-JobProgress 1 '检查安装环境'
        $targetRoot = [string]$Target
        if ($targetRoot) {
            $targetRoot = $targetRoot.Trim().Trim('"')
            if (-not [IO.Path]::IsPathRooted($targetRoot)) { $targetRoot = [IO.Path]::GetFullPath($targetRoot) }
        } else {
            $targetRoot = [string](Get-XxmiSavedRoot)
            if (-not $targetRoot -or -not (Test-Path -LiteralPath $targetRoot)) {
                $cur = Get-XxmiState
                if ($cur.Root -and (Test-Path -LiteralPath $cur.Root)) { $targetRoot = [string]$cur.Root }
                else { $targetRoot = Get-XxmiPortableTarget }
            }
        }
        if (-not $targetRoot) { throw '无法确定 XXMI 安装目录' }
        $targetRoot = [IO.Path]::GetFullPath($targetRoot).TrimEnd('\')
        $targetExe = Join-Path $targetRoot 'Resources\Bin\XXMI Launcher.exe'
        $zzmiDir = Join-Path $targetRoot 'ZZMI'
        $modsDir = Join-Path $zzmiDir 'Mods'

        $oldState = Read-XxmiSourceState -Root $targetRoot -Launcher $targetExe
        $oldManaged = @()
        if ($oldState.Exists -and $oldState.Root -and ($oldState.Root.TrimEnd('\') -ieq $targetRoot)) {
            # 托管清单统一用相对安装根的路径；旧记录里 zzmi 项可能没带 ZZMI\ 前缀，这里补上再清理
            $oldZzmi = @($oldState.ManagedZzmi | Where-Object { $_ } | ForEach-Object { if ($_ -notmatch '(?i)^ZZMI\\') { 'ZZMI\' + [string]$_ } else { [string]$_ } })
            $oldManaged = @($oldState.ManagedLauncher) + $oldZzmi
        }

        $portableZip = ''; $libsZip = ''; $zzmiZip = ''; $pluginZip = ''
        $libsManifest = ''
        $lv = ''; $lvs = ''; $zv = ''
        $newManaged = @(); $requiredPortable = @(); $requiredZzmi = @()
        $cacheDir = ''; $aPortable = $null; $aLibs = $null; $aZzmi = $null; $aManifest = $null

        if ($Source -eq 'offline') {
            Write-JobProgress 3 '检查内置离线包'
            $o = Get-XxmiOfflineAssets
            if (-not $o -or ((-not [string]$o.Portable) -and (-not [string]$o.Plugin))) { throw 'ASSET_MISSING|安装包里没有内置的 XXMI 离线资源（assets\xxmi），请重新下载安装包' }
            if (-not [string]$o.Portable) { throw 'ASSET_MISSING|离线包里缺少 XXMI Launcher 便携版，请重新下载安装包' }
            if (-not [string]$o.Plugin) { throw 'ASSET_MISSING|离线包里缺少 ZZMI 插件包，请重新下载安装包' }
            $chk1 = Test-XxmiPackageIntegrity ([string]$o.Portable) 'portable'
            if (-not $chk1.Ok) { throw ([string]$chk1.Code + '|' + [string]$chk1.Message) }
            $chk2 = Test-XxmiPackageIntegrity ([string]$o.Plugin) 'plugin'
            if (-not $chk2.Ok) { throw ([string]$chk2.Code + '|' + [string]$chk2.Message) }
            if (-not [string]$o.LibsManifest) { throw 'ASSET_MISSING|离线包里缺少运行库清单 Manifest.json，请重新下载安装包' }
            $chk3 = Test-XxmiPackageIntegrity ([string]$o.LibsManifest) 'libsmanifest'
            if (-not $chk3.Ok) { throw ([string]$chk3.Code + '|' + [string]$chk3.Message) }
            $portableZip = [string]$o.Portable
            $pluginZip = [string]$o.Plugin
            $libsManifest = [string]$o.LibsManifest
            $lv = ([string]$o.LauncherVersion).TrimStart('v')
            $lvs = [string]$o.LibsVersion
            $zv = [string]$o.ZzmiVersion
            if (-not $zv) { $zv = ([string]$o.PluginVersion).TrimStart('v') }
            $newManaged = @(Get-XxmiZipManagedList $portableZip '') + @(Get-XxmiZipManagedList $pluginZip 'ZZMI')
            $pkgP = $null; $pkgZ = $null
            try { $pkgP = Get-XxmiManifestPackage 'portable' } catch {}
            try { $pkgZ = Get-XxmiManifestPackage 'plugin' } catch {}
            if ($pkgP) { $requiredPortable = @($pkgP.Required) }
            if ($pkgZ) { $requiredZzmi = @($pkgZ.Required) }
        } else {
            Write-JobProgress 3 '读取 GitHub 最新版本'
            if (-not $Plan) { $Plan = Get-XxmiOnlinePlan }
            $byId = @{}
            foreach ($a in @($Plan.Assets)) { if ($a -and $a.Id) { $byId[[string]$a.Id] = $a } }
            $aPortable = $byId['portable']; $aLibs = $byId['libs']; $aZzmi = $byId['zzmi']; $aManifest = $byId['libsmanifest']
            if (-not $aPortable -or -not $aLibs -or -not $aZzmi -or -not $aManifest) { throw 'GH_ASSET_MISSING|在线安装计划不完整（缺少 Launcher / 运行库 / Manifest / ZZMI 包）' }
            $lv = [string]$Plan.LauncherVersion
            $lvs = [string]$Plan.LibsVersion
            $zv = [string]$Plan.ZzmiVersion
            $cacheDir = Get-XxmiOnlineCacheDir
            $totalBytes = 0L
            foreach ($a in @($aPortable, $aLibs, $aZzmi, $aManifest)) { $totalBytes += [long]$a.Size }
            $cur = 5.0
            $zipPaths = @{}
            foreach ($pair in @(@('portable', $aPortable), @('libs', $aLibs), @('zzmi', $aZzmi), @('libsmanifest', $aManifest))) {
                $id = [string]$pair[0]
                $aNew = $pair[1]
                $share = if ($totalBytes -gt 0) { 70.0 * ([double]$aNew.Size / [double]$totalBytes) } else { 70.0 / 4.0 }
                $from = [int][Math]::Floor($cur)
                $to = [int][Math]::Min(75, [Math]::Ceiling($cur + $share))
                if ($to -le $from) { $to = [Math]::Min(75, $from + 1) }
                Write-JobProgress $from ('下载 ' + [string]$aNew.Name) 0 ([long]$aNew.Size) 0
                $zipPaths[$id] = Get-XxmiOnlineAssetFile $aNew $cacheDir $from $to
                $cur += $share
            }
            if (Test-JobCancelled) { throw '已取消下载' }
            $portableZip = [string]$zipPaths['portable']
            $libsZip = [string]$zipPaths['libs']
            $zzmiZip = [string]$zipPaths['zzmi']
            $libsManifest = [string]$zipPaths['libsmanifest']
            $newManaged = @(Get-XxmiZipManagedList $portableZip '') + @(Get-XxmiZipManagedList $libsZip 'ZZMI') + @(Get-XxmiZipManagedList $zzmiZip 'ZZMI')
            $requiredPortable = @($aPortable.Required)
            $requiredZzmi = @($aLibs.Required) + @($aZzmi.Required)
        }

        Write-JobProgress 76 '解压 XXMI Launcher'
        try { $null = New-Item -ItemType Directory -Force -Path $targetRoot } catch {}
        try { $null = Expand-XxmiZipTo $portableZip $targetRoot -SkipConfig } catch { throw ('EXTRACT_FAILED|解压 XXMI Launcher 失败：' + $_.Exception.Message) }
        try { $null = New-Item -ItemType Directory -Force -Path $zzmiDir } catch {}
        Write-JobProgress 82 '解压 ZZMI 插件'
        if ($Source -eq 'online') {
            try { $null = Expand-XxmiZipTo $libsZip $zzmiDir } catch { throw ('EXTRACT_FAILED|解压 XXMI 运行库失败：' + $_.Exception.Message) }
            Write-JobProgress 86 '解压 ZZMI 插件'
            try { $null = Expand-XxmiZipTo $zzmiZip $zzmiDir } catch { throw ('EXTRACT_FAILED|解压 ZZMI 插件失败：' + $_.Exception.Message) }
        } else {
            try { $null = Expand-XxmiZipTo $pluginZip $zzmiDir } catch { throw ('EXTRACT_FAILED|解压 ZZMI 插件失败：' + $_.Exception.Message) }
        }

        Write-JobProgress 90 '核对关键文件'
        $missing = @()
        $chkP = Test-XxmiBundleFiles $targetRoot $requiredPortable
        if (-not $chkP.Ok) { $missing += @($chkP.Missing) }
        $chkZ = Test-XxmiBundleFiles $zzmiDir $requiredZzmi
        if (-not $chkZ.Ok) { $missing += @($chkZ.Missing) }
        if ($missing.Count -gt 0) {
            $av = $null
            try { $av = Get-XxmiAntivirusEvidence } catch {}
            $miss = (@($missing) -join '、')
            if ($av -and $av.Detected) { throw ('AV_QUARANTINE|解压后关键文件被删除：' + $miss + '。' + [string]$av.Hint) }
            throw ('MISSING_FILES|解压后缺少关键文件：' + $miss)
        }
        if (-not (Test-Path -LiteralPath $targetExe)) { throw 'MISSING_FILES|没有找到 Resources\Bin\XXMI Launcher.exe' }

        Write-JobProgress 91 '写入运行库包缓存'
        try {
            $fallback = if ($Source -eq 'online') { @($libsZip) } else { @($pluginZip) }
            $null = Write-XxmiPackageCache -TargetRoot $targetRoot -ZzmiDir $zzmiDir -ManifestPath $libsManifest -LibsVersion $lvs -FallbackZips $fallback
        } catch { throw ('INSTALL_FAILED|写入 XXMI 运行库缓存失败：' + $_.Exception.Message) }
        $newManaged += @(
            'Resources\Packages\XXMI\3dmloader.dll',
            'Resources\Packages\XXMI\d3d11.dll',
            'Resources\Packages\XXMI\d3dcompiler_47.dll',
            'Resources\Packages\XXMI\Manifest.json'
        )

        Write-JobProgress 92 '写入 XXMI 配置'
        $cfgOk = $false
        try { $cfgOk = [bool](Set-XxmiConfig $zzmiDir $targetRoot $lv $lvs $zv) } catch { $cfgOk = $false }
        if (-not $cfgOk) { throw ('CONFIG_FAILED|写入 XXMI 配置失败（安装目录不可写或配置被占用），请重试：' + (Join-Path $targetRoot 'XXMI Launcher Config.json')) }
        try { $null = New-Item -ItemType Directory -Force -Path $modsDir } catch {}

        if ($oldManaged.Count -gt 0) {
            try { Remove-XxmiStaleManaged $targetRoot $oldManaged $newManaged } catch { Write-Log ('XXMI: 清理旧来源文件失败: ' + $_.Exception.Message) }
        }

        $shortcutOk = $true
        $shortcutPath = ''
        if (-not $SkipShortcut) {
            Write-JobProgress 95 '创建桌面快捷方式'
            $shortcutOk = $false
            for ($i = 0; $i -lt 2 -and -not $shortcutOk; $i++) {
                try { $shortcutOk = [bool](New-XxmiDesktopShortcut $targetExe) } catch { $shortcutOk = $false }
                if (-not $shortcutOk -and $i -eq 0) { Start-Sleep -Milliseconds 500 }
            }
        }
        foreach ($d in @([Environment]::GetFolderPath('Desktop'), (Join-Path $env:PUBLIC 'Desktop'))) {
            if ($d) { $p = Join-Path $d 'XXMI 启动器.lnk'; if (Test-Path -LiteralPath $p) { $shortcutPath = $p; break } }
        }

        Write-JobProgress 97 '保存安装状态'
        $managedLauncher = @($newManaged | Where-Object { $_ -and $_ -notmatch '(?i)^ZZMI\\' })
        $managedZzmi = @($newManaged | Where-Object { $_ -and $_ -match '(?i)^ZZMI\\' })
        try {
            Save-XxmiSourceState -Source $Source -Root $targetRoot -LauncherVersion $lv -LibsVersion $lvs -ZzmiVersion $zv -ManagedLauncher $managedLauncher -ManagedZzmi $managedZzmi -Shortcut $shortcutPath
        } catch { throw ('STATE_SAVE_FAILED|保存安装来源记录失败：' + $_.Exception.Message) }

        try { [IO.File]::WriteAllText((Join-Path $script:AppDir 'xxmi-root.txt'), $targetRoot, (New-Object Text.UTF8Encoding($false))) } catch {}
        $script:XxmiRootCache = $null

        if ($Source -eq 'online' -and $cacheDir -and (Test-Path -LiteralPath $cacheDir)) {
            try {
                $keepNames = @([string]$aPortable.Name, [string]$aLibs.Name, [string]$aZzmi.Name, [string]$aManifest.CacheName, [string]$aManifest.Name)
                Get-ChildItem -LiteralPath $cacheDir -File -Force -ErrorAction SilentlyContinue | Where-Object { $keepNames -notcontains $_.Name } | ForEach-Object { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue }
            } catch {}
        }

        if (-not $shortcutOk) { throw 'SHORTCUT_FAILED|XXMI 已安装，但桌面快捷方式创建失败（可稍后在面板点击「创建桌面快捷方式」重试）' }
        Write-JobProgress 100 '完成'
        $st = Get-XxmiState
        return [pscustomobject]@{
            Launcher = [string]$st.Launcher
            Root = [string]$st.Root
            Zzmi = [bool]$st.Zzmi
            Source = $Source
            LauncherVersion = $lv
            LibsVersion = $lvs
            ZzmiVersion = $zv
            ModsPath = $modsDir
            Shortcut = $shortcutPath
            ShortcutOk = [bool]$shortcutOk
        }
    } finally {
        Exit-XxmiInstallLock $lockId
    }
}

function Install-XxmiOffline([string]$Target, [switch]$SkipShortcut) {
    # 离线安装兼容包装：首次运行、旧 WinForms 流程用；WebUI 的新流程走 Install-XxmiBundle 任务。
    return Install-XxmiBundle -Source 'offline' -Target $Target -SkipShortcut:$SkipShortcut
}

function Uninstall-XxmiPlugin {
    # 只卸载 ZZMI 注入插件本体，保留 ZZMI\Mods 和 XXMI Launcher，避免误删用户 MOD。
    $st = Get-XxmiState
    if (-not $st.Root -or -not (Test-Path -LiteralPath $st.Root)) { throw '没有检测到已安装的 XXMI 目录' }
    $zzmi = Join-Path ([string]$st.Root) 'ZZMI'
    if (-not (Test-Path -LiteralPath $zzmi)) {
        return [pscustomobject]@{ root = [string]$st.Root; removed = 0; keptMods = $false; zzmi = $false }
    }
    $mods = Join-Path $zzmi 'Mods'
    $removed = 0
    foreach ($it in @(Get-ChildItem -LiteralPath $zzmi -Force | Where-Object { $_.Name -ne 'Mods' })) {
        Remove-Item -LiteralPath $it.FullName -Recurse -Force -ErrorAction Stop
        $removed++
    }
    $script:XxmiRootCache = $null
    return [pscustomobject]@{
        root = [string]$st.Root
        removed = $removed
        keptMods = [bool](Test-Path -LiteralPath $mods)
        zzmi = $false
        launcher = [string]$st.Launcher
    }
}

function Read-GbProfileCache([int]$Id) {
    try {
        $f = Join-Path (Get-ZzzCacheDir) ('gb-' + $Id + '.json')
        if (-not (Test-Path -LiteralPath $f)) { return $null }
        $o = Get-Content -LiteralPath $f -Raw -Encoding UTF8 | ConvertFrom-Json
        if (-not $o -or -not $o.data -or -not $o.data._sName) { return $null }
        return [pscustomobject]@{ at = [long]$o.at; data = $o.data }
    } catch { return $null }
}
function Save-GbProfileCache([int]$Id, $Profile) {
    try {
        if (-not $Profile -or -not $Profile._sName) { return }
        $dir = Get-ZzzCacheDir
        if (-not (Test-Path -LiteralPath $dir)) { $null = New-Item -ItemType Directory -Path $dir -Force }
        $o = [pscustomobject]@{ at = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds(); data = $Profile }
        Write-Utf8NoBom (Join-Path $dir ('gb-' + $Id + '.json')) ($o | ConvertTo-Json -Depth 24 -Compress)
    } catch {}
}
function Get-GbDetail([int]$Id) {
    # 1.4.0：详情先吃本地缓存（3 天内直接返回），弱网/断网也能打开；失败再走网络并回写。
    $cached = Read-GbProfileCache $Id
    $p = $null
    if ($cached -and ((Get-Date) - [DateTimeOffset]::FromUnixTimeSeconds($cached.at).LocalDateTime).TotalDays -lt 3) {
        $p = $cached.data
    }
    if (-not $p) {
        try {
            $p = Get-GBProfile $Id
            if ($p -and $p._sName) { Save-GbProfileCache $Id $p }
        } catch {
            if ($cached) { $p = $cached.data } else { throw }
        }
    }
    if (-not $p -or -not $p._sName) { throw ('没读到 MOD 信息（#' + $Id + '）') }
    $desc = [string]$p._sText
    if ($desc) {
        $desc = [regex]::Replace($desc, '<br\s*/?>', "`n")
        $desc = [regex]::Replace($desc, '</p>', "`n")
        $desc = [regex]::Replace($desc, '<[^>]+>', '')
        $desc = [System.Net.WebUtility]::HtmlDecode($desc)
        $desc = [regex]::Replace($desc, '[ \t]+', ' ')
        $desc = [regex]::Replace($desc, "(\r?\n){3,}", "`n`n").Trim()
        if ($desc.Length -gt 3000) { $desc = $desc.Substring(0, 3000) + '…' }
    }
    $author = if ($p._aSubmitter -and $p._aSubmitter._sName) { [string]$p._aSubmitter._sName } else { '未知' }
    $cat = ''
    if ($p._aCategory -and $p._aCategory._sName) { $cat = [string]$p._aCategory._sName }
    elseif ($p._aRootCategory -and $p._aRootCategory._sName) { $cat = [string]$p._aRootCategory._sName }
    $files = @()
    foreach ($f in @($p._aFiles)) {
        if (-not $f) { continue }
        $files += [pscustomobject]@{ name = [string]$f._sFile; mb = [Math]::Round(([double]$f._nFilesize / 1MB), 1) }
    }
    $url = [string]$p._sProfileUrl
    if (-not $url) { $url = 'https://gamebanana.com/mods/' + $Id }
    return [pscustomobject]@{
        id = $Id
        name = [string]$p._sName
        author = $author
        category = $cat
        desc = $desc
        thumb = [string](Get-GBImageUrl $p)
        images = @(Get-GBImageList $p 6)
        likes = [int]$p._nLikeCount
        downloads = [int]$p._nDownloadCount
        url = $url
        r18 = [bool](Test-RecordIsR18 $p)
        files = $files
        obsolete = [bool]$p._bIsObsolete
    }
}

function Get-GbCategoriesPrimary {
    return Invoke-RestMethod -Uri ('{0}/apiv11/Game/{1}/ProfilePage' -f $script:GBBaseUrl, $script:GBGameId) -UserAgent $script:UA -TimeoutSec 5 -ErrorAction Stop
}
function Convert-GbCategories($j) {
    $out = @([pscustomobject]@{ id = 0; label = '全部 mod'; count = 0 })
    if ($j -and $j._aModRootCategories) {
        foreach ($c in @($j._aModRootCategories)) {
            $u = [string]$c._sIconUrl
            if ($u -and $u.StartsWith('/')) { $u = $script:GBBaseUrl + $u }
            $out += [pscustomobject]@{
                id = [int]$c._idRow
                label = (Get-RootCatLabel ([string]$c._sName))
                count = [int]$c._nItemCount
                icon = $u
            }
        }
    }
    return $out
}

function Get-GbCategories {
    $cache = Join-Path $script:AppDir 'cache\gb-categories.json'
    Set-ZzzPreferredNetwork
    try {
        $items = @(Convert-GbCategories (Get-GbCategoriesPrimary))
        if ($items.Count -gt 0) {
            $dir = Split-Path -Parent $cache
            if (-not (Test-Path -LiteralPath $dir)) { $null = New-Item -ItemType Directory -Path $dir -Force }
            Write-Utf8NoBom $cache ($items | ConvertTo-Json -Depth 5 -Compress)
        }
        return $items
    } catch {}
    if (Test-ZzzSystemProxy) {
        try {
            Set-ZzzDirectNetwork
            return @(Convert-GbCategories (Get-GbCategoriesPrimary))
        } catch {} finally { Set-ZzzPreferredNetwork }
    }
    try {
        if (Test-Path -LiteralPath $cache) { return @(Get-Content -LiteralPath $cache -Raw -Encoding UTF8 | ConvertFrom-Json) }
    } catch {}
    return @([pscustomobject]@{ id = 0; label = '全部 mod'; count = 0 })
}

function Test-OneDragonRoot([string]$Dir) {
    if (-not $Dir -or -not (Test-Path -LiteralPath $Dir)) { return $false }
    $exe = Join-Path $Dir 'OneDragon-Launcher.exe'
    if (-not (Test-Path -LiteralPath $exe)) { return $false }
    # 官方安装目录一定带代码/环境；只有 exe 的目录也接受，但优先级更低。
    return $true
}

function Get-OneDragonInstall {
    # 自动识别本机是否装了一条龙：官方安装目录、桌面快捷方式、注册表和常见位置。
    # 一条龙的正确启动入口就是安装目录里的 OneDragon-Launcher.exe，工作目录必须是安装根。
    $cands = New-Object System.Collections.ArrayList
    $add = {
        param($p)
        if (-not $p) { return }
        $p = [string]$p
        if (-not $p.Trim()) { return }
        $p = $p.Trim().Trim('"')
        if (-not $cands.Contains($p)) { [void]$cands.Add($p) }
    }
    $addRoot = {
        param($dir)
        if (-not $dir) { return }
        $dir = [string]$dir
        if (-not (Test-Path -LiteralPath $dir)) { return }
        & $add (Join-Path $dir 'OneDragon-Launcher.exe')
    }

    # 1) 桌面 / 开始菜单快捷方式：一条龙安装器安装完成后会创建它，目标最可靠。
    try {
        $ws = New-Object -ComObject WScript.Shell
        $lnkRoots = @(
            [Environment]::GetFolderPath('Desktop'),
            [Environment]::GetFolderPath('CommonDesktopDirectory'),
            [Environment]::GetFolderPath('Programs'),
            [Environment]::GetFolderPath('CommonPrograms')
        )
        foreach ($root in $lnkRoots) {
            if (-not $root -or -not (Test-Path -LiteralPath $root)) { continue }
            foreach ($lnk in @(Get-ChildItem -LiteralPath $root -Filter '*.lnk' -File -Force -ErrorAction SilentlyContinue)) {
                try {
                    $t = [string]$ws.CreateShortcut($lnk.FullName).TargetPath
                    if ($t -match 'OneDragon' -and $t -match '\.exe$' -and (Test-Path -LiteralPath $t)) { & $add $t }
                } catch {}
            }
        }
    } catch {}

    # 2) 注册表卸载项里的安装目录（只读取，不改系统）。
    try {
        $keys = @(
            'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
        )
        foreach ($k in $keys) {
            foreach ($item in @(Get-ItemProperty -Path $k -ErrorAction SilentlyContinue)) {
                $name = [string]$item.DisplayName
                if ($name -notmatch '一条龙|OneDragon') { continue }
                foreach ($base in @([string]$item.InstallLocation, [string]$item.DisplayIcon)) {
                    if (-not $base) { continue }
                    $base = $base.Trim().Trim('"')
                    if ($base -match '\.exe$') { & $add $base }
                    elseif (Test-Path -LiteralPath $base) { & $addRoot $base }
                }
            }
        }
    } catch {}

    # 3) E/D/F 盘常见安装位置：官方教程推荐全英文短路径，例如 E:\ZZZ-OD。
    #    同时兼容用户已有的 E:\zzz.one\.claude 这类两层目录。
    foreach ($root in @('E:\', 'D:\', 'F:\')) {
        if (-not (Test-Path -LiteralPath $root)) { continue }
        foreach ($dir in @(Get-ChildItem -LiteralPath $root -Directory -Force -ErrorAction SilentlyContinue)) {
            $n = [string]$dir.Name
            if ($n -match 'OneDragon|ZZZ|zzz|绝区零|one.?dragon|claude|one-dragon') {
                if (Test-OneDragonRoot $dir.FullName) { & $addRoot $dir.FullName }
            }
            foreach ($sub in @(Get-ChildItem -LiteralPath $dir.FullName -Directory -Force -ErrorAction SilentlyContinue)) {
                if ($sub.Name -match 'OneDragon|ZZZ|zzz|绝区零|one.?dragon|claude') {
                    if (Test-OneDragonRoot $sub.FullName) { & $addRoot $sub.FullName }
                }
            }
        }
    }

    # 4) 常见默认安装位置 / 历史硬编码位置。
    & $add 'E:\zzz.one\.claude\OneDragon-Launcher.exe'
    & $add 'E:\OneDragon\OneDragon-Launcher.exe'
    & $add 'D:\ZZZ-OD\OneDragon-Launcher.exe'
    & $add 'D:\OneDragon\OneDragon-Launcher.exe'
    & $add (Join-Path $env:USERPROFILE 'OneDragon\OneDragon-Launcher.exe')
    & $add (Join-Path $env:USERPROFILE 'OneDragon\OneDragon Launcher.exe')
    & $add (Join-Path $env:LOCALAPPDATA 'OneDragon\OneDragon-Launcher.exe')
    & $add (Join-Path $env:LOCALAPPDATA 'Programs\OneDragon\OneDragon-Launcher.exe')
    & $add (Join-Path $env:APPDATA 'OneDragon\OneDragon-Launcher.exe')
    & $add 'C:\OneDragon\OneDragon-Launcher.exe'

    # 5) 已经在运行的一条龙：进程名通常是 OneDragon-Launcher 或 python。
    #    直接拿进程路径最可靠；python 窗口拿不到路径时仍按窗口标题识别。
    try {
        foreach ($proc in @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -match 'OneDragon' })) {
            try { if ($proc.Path -and (Test-Path -LiteralPath $proc.Path)) { & $add $proc.Path } } catch {}
        }
    } catch {}

    foreach ($p in @($cands)) {
        if (-not (Test-Path -LiteralPath $p)) { continue }
        $dir = Split-Path -Parent $p
        if (-not (Test-OneDragonRoot $dir)) { continue }
        $ver = ''
        try { $ver = [string](Get-Item -LiteralPath $p).VersionInfo.FileVersion } catch {}
        return [pscustomobject]@{
            installed = $true
            launcher = $p
            installDir = $dir
            version = $ver
        }
    }
    return [pscustomobject]@{ installed = $false; launcher = ''; installDir = ''; version = '' }
}

function Get-OneDragonWindow {
    # 一条龙主界面实际是 python.exe，标题“绝区零 一条龙 01”；引导器短暂存在时标题是 exe 路径。
    return @(Get-Process -ErrorAction SilentlyContinue | Where-Object {
        $_.MainWindowHandle -ne 0 -and $_.MainWindowTitle -and (
            $_.MainWindowTitle -match '一条龙|OneDragon' -or
            ($_.ProcessName -match 'OneDragon' -and $_.MainWindowTitle -notmatch 'MOD MANAGER|MOD 管理器')
        )
    } | Select-Object -First 1)
}

function Show-OneDragonWindow([int]$TimeoutMs = 18000) {
    # 启动后窗口可能被管理器/其他窗口压在后面；主动恢复并置前，避免用户误以为没启动。
    $deadline = (Get-Date).AddMilliseconds($TimeoutMs)
    while ((Get-Date) -lt $deadline) {
        $w = Get-OneDragonWindow
        if ($w) {
            try { [ZzzWin32]::ShowWindow($w.MainWindowHandle, 9) | Out-Null } catch {}
            try { [ZzzWin32]::BringWindowToTop($w.MainWindowHandle) | Out-Null } catch {}
            try { [ZzzWin32]::SetForegroundWindow($w.MainWindowHandle) | Out-Null } catch {}
            return $w
        }
        Start-Sleep -Milliseconds 300
    }
    return $null
}

function Start-OneDragonApp {
    param($Install)
    if (-not $Install -or -not $Install.launcher) { throw '未检测到本机安装的一条龙，请先按 B站教程安装。' }
    $exe = [string]$Install.launcher
    if (-not (Test-Path -LiteralPath $exe)) { throw ('一条龙启动器不存在：' + $exe) }
    $root = if ($Install.installDir) { [string]$Install.installDir } else { Split-Path -Parent $exe }
    if (-not (Test-Path -LiteralPath $root)) { $root = Split-Path -Parent $exe }

    # 已经在运行：不重复拉起，直接把窗口带到前台。
    $running = Get-OneDragonWindow
    if ($running) {
        try { [ZzzWin32]::ShowWindow($running.MainWindowHandle, 9) | Out-Null } catch {}
        try { [ZzzWin32]::BringWindowToTop($running.MainWindowHandle) | Out-Null } catch {}
        try { [ZzzWin32]::SetForegroundWindow($running.MainWindowHandle) | Out-Null } catch {}
        return [pscustomobject]@{
            started = $true
            alreadyRunning = $true
            foreground = $true
            launcher = $exe
            windowTitle = [string]$running.MainWindowTitle
        }
    }

    # 官方启动方式：直接运行安装目录里的 OneDragon-Launcher.exe，工作目录设为安装根。
    # 不加 -o；-o 是“启动后自动运行一条龙”，会把 GUI 变成任务模式。
    $p = Start-Process -FilePath $exe -WorkingDirectory $root -PassThru
    $win = Show-OneDragonWindow 18000
    return [pscustomobject]@{
        started = $true
        alreadyRunning = $false
        foreground = [bool]$win
        launcher = $exe
        workDir = $root
        pid = if ($p) { $p.Id } else { 0 }
        windowTitle = if ($win) { [string]$win.MainWindowTitle } else { '' }
    }
}

function Add-OneDragonLocalState($info) {
    if (-not $info) { return $info }
    $od = Get-OneDragonInstall
    $installer = Join-Path $script:AppDir 'onedragon\OneDragon-Installer.exe'
    $info | Add-Member -NotePropertyName installed -NotePropertyValue ([bool]$od.installed) -Force
    $info | Add-Member -NotePropertyName launcher -NotePropertyValue ([string]$od.launcher) -Force
    $info | Add-Member -NotePropertyName installDir -NotePropertyValue ([string]$od.installDir) -Force
    $info | Add-Member -NotePropertyName installedVersion -NotePropertyValue ([string]$od.version) -Force
    $info | Add-Member -NotePropertyName installer -NotePropertyValue ([string]$installer) -Force
    $info | Add-Member -NotePropertyName installerBundled -NotePropertyValue ([bool](Test-Path -LiteralPath $installer)) -Force
    return $info
}

function Get-OneDragonInfo {
    # 一条龙官方 Release；缓存 10 分钟，网络失败时回退到已知可用版本。
    $fallback = [pscustomobject]@{
        version = 'v2.6.2'
        sizeMB = 97.4
        name = 'ZenlessZoneZero-OneDragon-v2.6.2-Installer.exe'
        downloadUrl = 'https://github.com/OneDragon-Anything/ZenlessZoneZero-OneDragon/releases/download/v2.6.2/ZenlessZoneZero-OneDragon-v2.6.2-Installer.exe'
        repoUrl = 'https://github.com/OneDragon-Anything/ZenlessZoneZero-OneDragon'
        releaseUrl = 'https://github.com/OneDragon-Anything/ZenlessZoneZero-OneDragon/releases/tag/v2.6.2'
        tutorialUrl = 'https://www.bilibili.com/video/BV1HEk4zPEgb?vd_source=c81cc7adfae619bd165644b1ffbf396a'
    }
    if ($script:OneDragonCache -and $script:OneDragonCache.Data -and ((Get-Date) - $script:OneDragonCache.At).TotalSeconds -lt 600) {
        return (Add-OneDragonLocalState $script:OneDragonCache.Data)
    }
    try {
        $j = Invoke-RestMethod -Uri 'https://api.github.com/repos/OneDragon-Anything/ZenlessZoneZero-OneDragon/releases/latest' `
            -Headers @{ 'User-Agent' = $script:UA; 'Accept' = 'application/vnd.github+json' } -TimeoutSec 20 -ErrorAction Stop
        $asset = @($j.assets | Where-Object { $_.name -like '*Installer.exe' } | Select-Object -First 1)
        if (-not $asset) { throw '未找到 Installer.exe' }
        $a = $asset[0]
        $info = [pscustomobject]@{
            version = [string]$j.tag_name
            sizeMB = [math]::Round(([double]$a.size / 1MB), 1)
            name = [string]$a.name
            downloadUrl = [string]$a.browser_download_url
            repoUrl = 'https://github.com/OneDragon-Anything/ZenlessZoneZero-OneDragon'
            releaseUrl = [string]$j.html_url
            tutorialUrl = $fallback.tutorialUrl
        }
        $script:OneDragonCache = @{ At = (Get-Date); Data = $info }
        return (Add-OneDragonLocalState $info)
    } catch {
        return (Add-OneDragonLocalState $fallback)
    }
}

function Get-GbCharacters {
    # v1.2 的 38 个角色分类；id 直接使用 GameBanana 子分类，服务端过滤更准。
    $cn = @{
        'Anby' = '安比'; 'Nicole' = '妮可'; 'Nekomata' = '猫又'; 'Koleda' = '珂蕾妲'; 'Corin' = '可琳';
        'Rina' = '丽娜'; 'Ellen' = '艾莲'; 'Lycaon' = '莱卡恩'; 'Lucy' = '露西'; 'Piper' = '派派';
        'Grace' = '格莉丝'; 'Jane' = '简·杜'; 'Qingyi' = '青衣'; 'Zhu Yuan' = '朱鸢'; 'Caesar' = '凯撒';
        'Burnice' = '柏妮思'; 'Yanagi' = '月城柳'; 'Harumasa' = '悠真'; 'Miyabi' = '星见雅'; 'Astra' = '耀嘉音';
        'Evelyn' = '伊芙琳'; 'Trigger' = '扳机'; 'Pulchra' = '波可娜'; 'Vivian' = '薇薇安'; 'Yixuan' = '仪玄';
        'Ju Fufu' = '橘福福'; 'Lucia' = '卢西娅'; 'Alice' = '爱丽丝·泰姆菲尔德'; 'Yuzuha' = '浮波柚叶'; 'Sunbringer' = '太阳使者';
        'Dracaene' = '德拉塞恩'; 'Eldreda' = '艾尔黛拉'; 'Lindverne' = '林德芙'; 'Robin' = '罗宾'; 'Kafka' = '卡芙卡';
        'Sigrid' = '希格莉德'; 'Dialyn' = '黛琳'; 'Yidhari' = '伊德海莉'
    }
    $order = @(
        'Anby','Nicole','Nekomata','Koleda','Corin','Rina','Ellen','Lycaon','Lucy','Piper','Grace','Jane',
        'Qingyi','Zhu Yuan','Caesar','Burnice','Yanagi','Harumasa','Miyabi','Astra','Evelyn','Trigger',
        'Pulchra','Vivian','Yixuan','Ju Fufu','Lucia','Alice','Yuzuha','Sunbringer','Dracaene','Eldreda',
        'Lindverne','Robin','Kafka','Sigrid','Dialyn','Yidhari'
    )
    $items = @()
    foreach ($key in $order) {
        if (-not $script:CatSubIds.ContainsKey($key)) { continue }
        $icon = ''
        if ($script:CharIconUrls.ContainsKey($key)) { $icon = [string]$script:CharIconUrls[$key] }
        if ($icon -and $icon.StartsWith('/')) { $icon = $script:GBBaseUrl + $icon }
        $items += [pscustomobject]@{
            key = $key
            cn = $(if ($cn.ContainsKey($key)) { $cn[$key] } else { $key })
            en = $key
            sub = $(if ($script:CatSubNames.ContainsKey($key)) { [string]$script:CatSubNames[$key] } else { $key })
            id = [int]$script:CatSubIds[$key]
            icon = $icon
        }
    }
    return @{ count = $items.Count; items = $items }
}

function Get-GbFeedItemsPrimary([int]$Page, [string]$Sort, [string]$Search, [int]$CatId = 0, [string]$R18 = 'all') {
    # GameBanana 官方排序别名：Subfeed 只认 default/new，榜单必须走 Mod/Index。
    $rankAlias = ''
    if ($Sort -eq 'like') { $rankAlias = 'Generic_MostLiked' }
    elseif ($Sort -eq 'dl') { $rankAlias = 'Generic_MostDownloaded' }
    elseif ($Sort -eq 'hot' -or $Sort -eq 'popular') { $rankAlias = 'Generic_MostViewed' }
    $rankMode = ($rankAlias -ne '')
    $postSort = $false

    if ($rankMode -and $Search) {
        # Subfeed 不支持榜单排序；先按搜索取回结果，再用官方 Profile 数据排序。
        $f = Get-GBFeedPumped $Page 'default' $Search 40
        $postSort = $true
    } elseif ($rankMode) {
        $sfwApi = ''
        if ($R18 -eq 'sfw') { $sfwApi = '-' }
        if ($CatId -gt 0) { $f = Get-GBIndexPumped $Page $CatId 30 $rankAlias $script:GBGameId $sfwApi }
        else { $f = Get-GBIndexPumped $Page 0 30 $rankAlias $script:GBGameId $sfwApi }
    } elseif ($CatId -gt 0) {
        $catSort = ''
        if ($Sort -eq 'new') { $catSort = 'Generic_Newest' }
        $sfwApi = ''
        if ($R18 -eq 'sfw') { $sfwApi = '-' }
        # 分区也必须同时带 Game 过滤；只按 Category 会混进其他游戏的同 ID/同根分区内容。
        $f = Get-GBIndexPumped $Page $CatId 30 $catSort $script:GBGameId $sfwApi
    } elseif ($Search) {
        # 搜索走绝区零 Subfeed（接口本身按 Game 19567 限定）。
        $subSort = 'default'
        if ($Sort -eq 'new') { $subSort = 'new' }
        $f = Get-GBFeedPumped $Page $subSort $Search 40
    } else {
        # 默认/最新也改用 Mod/Index + Generic_Game=19567，返回体带 _aGame，能逐条校验，
        # 从根源上杜绝把 GameBanana 其他游戏的 MOD 混进绝区零列表。
        $catSort = ''
        if ($Sort -eq 'new') { $catSort = 'Generic_Newest' }
        $sfwApi = ''
        if ($R18 -eq 'sfw') { $sfwApi = '-' }
        $f = Get-GBIndexPumped $Page 0 30 $catSort $script:GBGameId $sfwApi
    }

    $recs = @($f._aRecords)
    $out = @()
    foreach ($r in $recs) {
        if (-not $r -or -not $r._idRow) { continue }
        # 硬校验：Mod/Index 返回 _aGame。只要不是当前配置的绝区零 GameId，无论哪个分区/排序都丢弃。
        if ($r._aGame -and $r._aGame._idRow -and ([int]$r._aGame._idRow -ne [int]$script:GBGameId)) { continue }
        if ($CatId -gt 0) {
            # 新版接口返回 _aSubCategory（角色小类）+ _aRootCategory，且子分类常常没有 _idRow。
            $leaf = Get-GBModelId $r._aSubCategory
            if ($leaf -le 0) { $leaf = Get-GBModelId $r._aCategory }
            $root = Get-GBModelId $r._aRootCategory
            if ($leaf -ne $CatId -and $root -ne $CatId) { continue }
        }
        $isR18 = (Test-RecordIsR18 $r)
        if ($R18 -eq 'sfw' -and $isR18) { continue }
        if ($R18 -eq 'r18' -and (-not $isR18)) { continue }
        $author = ''
        if ($r._aSubmitter -and $r._aSubmitter._sName) { $author = [string]$r._aSubmitter._sName }
        $cat = ''
        if ($r._aSubCategory -and $r._aSubCategory._sName) { $cat = [string]$r._aSubCategory._sName }
        elseif ($r._aCategory -and $r._aCategory._sName) { $cat = [string]$r._aCategory._sName }
        elseif ($r._aRootCategory -and $r._aRootCategory._sName) { $cat = [string]$r._aRootCategory._sName }
        $icon = ''
        foreach ($obj in @($r._aSubCategory, $r._aRootCategory, $r._aCategory, $r._aGame)) {
            if ($obj -and $obj._sIconUrl) { $icon = [string]$obj._sIconUrl; break }
        }
        $date = [string]$r._sDateAdded
        if (-not $date -and $r._tsDateAdded) { $date = [string]$r._tsDateAdded }
        $out += [pscustomobject]@{
            id = [int]$r._idRow
            name = [string]$r._sName
            author = $author
            category = $cat
            thumb = [string](Get-GBImageUrl $r)
            icon = $icon
            images = @(Get-GBImageList $r 4)
            likes = [int]$r._nLikeCount
            downloads = [int]$r._nDownloadCount
            url = [string]$r._sProfileUrl
            date = $date
            r18 = [bool]$isR18
            gameId = [int]$script:GBGameId
        }
    }

    # 榜单/分区页只展示前 18 个，避免一次补齐过多 Profile 拖慢首页。
    if (($rankMode -or $CatId -gt 0) -and $out.Count -gt 18) { $out = @($out[0..17]) }

    # 正常翻页/首屏绝不再现场抓 Profile 统计：那会把 15 个 MOD 的 ♥/↓ 请求串在页面响应里，
    # 是下滑后要等 2~3 秒的主因。榜单排序由 GameBanana Mod/Index 服务端完成，卡片先显示已有数据。
    if ($out.Count -gt 0 -and $script:StatCache) {
        foreach ($o in $out) {
            $idKey = [string]$o.id
            $st = $script:StatCache[$idKey]
            if ($st) {
                if ($null -ne $st.like) { $o.likes = [int]$st.like }
                if ($null -ne $st.dl) { $o.downloads = [int]$st.dl }
            }
        }
    }
    # 仅“搜索 + 按喜爱/下载排序”这种服务端无法直接排的少数场景才补统计；普通翻页不走这里。
    if ($postSort -and $out.Count -gt 0) {
        $ids = @($out | ForEach-Object { [string]$_.id })
        try { Get-GBStatsBatch $ids 6 } catch { Write-Log ('搜索榜单统计补齐失败: ' + $_.Exception.Message) }
        if ($script:StatCache) {
            foreach ($o in $out) {
                $idKey = [string]$o.id
                $st = $script:StatCache[$idKey]
                if ($st) {
                    if ($null -ne $st.like) { $o.likes = [int]$st.like }
                    if ($null -ne $st.dl) { $o.downloads = [int]$st.dl }
                }
            }
        }
    }

    if ($postSort) {
        if ($Sort -eq 'dl') { $out = @($out | Sort-Object -Property downloads -Descending) }
        else { $out = @($out | Sort-Object -Property likes -Descending) }
    }
    return $out
}

function Get-GBCoreFeed([int]$Page, [string]$Sort, [string]$Search, [int]$CatId = 0, [string]$R18 = 'all') {
    if ($Page -lt 1) { $Page = 1 }
    $listUrl = 'https://api.gamebanana.com/Core/List/New?itemtype=Mod&gameid=' + [string]$script:GBGameId + '&page=' + $Page + '&include_updated=1'
    $listRaw = @(Invoke-GBCoreData $listUrl)
    $rows = $(if ($listRaw.Count -eq 1 -and $listRaw[0] -is [Array]) { @($listRaw[0]) } else { $listRaw })
    $ids = @()
    foreach ($row in $rows) {
        try { if ([string]$row[0] -eq 'Mod' -and [int]$row[1] -gt 0) { $ids += [int]$row[1] } } catch {}
    }
    if ($ids.Count -eq 0) { return @() }
    Add-Type -AssemblyName System.Net.Http -ErrorAction SilentlyContinue
    $pool = [runspacefactory]::CreateRunspacePool(1, [Math]::Min(8, $ids.Count))
    $pool.Open()
    $jobs = @()
    # api.gamebanana.com 直连稳定；系统代理经常是关掉的本地端口（127.0.0.1:7897），
    # 走它只会让备用线路也超时。这里强制直连，主线路仍按需走代理。
    $proxy = $null
    foreach ($modId in $ids) {
        $ps = [powershell]::Create(); $ps.RunspacePool = $pool
        $null = $ps.AddScript({
            param($id, $ua, $proxyObj, $fields)
            try {
                Add-Type -AssemblyName System.Net.Http
                $h = New-Object System.Net.Http.HttpClientHandler
                if ($proxyObj) { $h.Proxy = $proxyObj; $h.UseProxy = $true } else { $h.UseProxy = $false }
                $c = New-Object System.Net.Http.HttpClient($h)
                $c.Timeout = [TimeSpan]::FromSeconds(9)
                $null = $c.DefaultRequestHeaders.TryAddWithoutValidation('User-Agent', $ua)
                $u = 'https://api.gamebanana.com/Core/Item/Data?itemtype=Mod&itemid=' + $id + '&fields=' + $fields
                $body = $c.GetStringAsync($u).GetAwaiter().GetResult()
                $c.Dispose(); $h.Dispose()
                return [pscustomobject]@{ id = $id; json = $body }
            } catch { return $null }
        }).AddParameters(@{ id = $modId; ua = $script:UA; proxyObj = $proxy; fields = $script:GBCoreFields })
        $jobs += @{ ps = $ps; h = $ps.BeginInvoke() }
    }
    $out = @()
    foreach ($j in $jobs) {
        try {
            $res = $j.ps.EndInvoke($j.h)
            foreach ($x in @($res)) {
                if (-not $x -or -not $x.json) { continue }
                $raw = @($x.json | ConvertFrom-Json)
                if ($raw.Count -eq 1 -and $raw[0] -is [Array]) { $raw = @($raw[0]) }
                $p = Convert-GBCoreProfile ([int]$x.id) $raw
                if (-not $p._aGame -or [int]$p._aGame._idRow -ne [int]$script:GBGameId) { continue }
                $isNsfw = [bool]$p._bIsNsfw
                if ($R18 -eq 'sfw' -and $isNsfw) { continue }
                if ($R18 -eq 'r18' -and -not $isNsfw) { continue }
                # 角色分类通常是子分类（Category 的 id），只比 RootCategory 会永远是空列表。
                if ($CatId -gt 0 -and [int]$p._aRootCategory._idRow -ne $CatId -and [int]$p._aCategory._idRow -ne $CatId) { continue }
                if ($Search) {
                    $hay = ([string]$p._sName + "`n" + [string]$p._aSubmitter._sName + "`n" + [string]$p._sDescription)
                    if ($hay -notmatch [regex]::Escape($Search)) { continue }
                }
                $out += [pscustomobject]@{
                    id = [int]$p._idRow; name = [string]$p._sName; author = [string]$p._aSubmitter._sName
                    category = $(if ($p._aCategory._sName) { [string]$p._aCategory._sName } else { [string]$p._aRootCategory._sName }); thumb = [string](Get-GBImageUrl $p); icon = ''
                    images = @(Get-GBImageList $p 4); likes = [int]$p._nLikeCount; downloads = [int]$p._nDownloadCount
                    url = [string]$p._sProfileUrl; date = [string]$p._sDateAdded; r18 = $isNsfw; gameId = [int]$script:GBGameId; catId = [int]$p._aCategory._idRow
                }
            }
        } catch {} finally { $j.ps.Dispose() }
    }
    $pool.Close(); $pool.Dispose()
    if ($ids.Count -gt 0 -and $out.Count -eq 0 -and -not $Search -and $CatId -eq 0 -and $R18 -eq 'all') { throw '官方备用 API 并行读取失败' }
    if ($Sort -eq 'dl') { $out = @($out | Sort-Object downloads -Descending) }
    elseif ($Sort -eq 'like') { $out = @($out | Sort-Object likes -Descending) }
    else { $out = @($out | Sort-Object id -Descending) }
    return $out
}

function Get-GBFeedCacheFile { return (Join-Path $script:AppDir 'cache\gb-feed-cache.json') }
function Save-GBFeedCache([string]$Key, [object[]]$Items) {
    if ($Items.Count -le 0) { return }
    try {
        $all = @{}
        $f = Get-GBFeedCacheFile
        if (Test-Path -LiteralPath $f) {
            $old = Get-Content -LiteralPath $f -Raw -Encoding UTF8 | ConvertFrom-Json
            # 只保留 v2 键：1.4.0 之前 SFW 缓存可能混入 18+ 条目，不能继续复用。
            foreach ($p in $old.PSObject.Properties) { if ($p.Name -like 'v2|*') { $all[$p.Name] = $p.Value } }
        }
        $all[$Key] = @{ saved = (Get-Date).ToString('s'); items = $Items }
        $dir = Split-Path -Parent $f
        if (-not (Test-Path -LiteralPath $dir)) { $null = New-Item -ItemType Directory -Path $dir -Force }
        Write-Utf8NoBom $f ($all | ConvertTo-Json -Depth 8 -Compress)
    } catch {}
}
function Read-GBFeedCache([string]$Key, [string]$R18 = 'all') {
    try {
        $f = Get-GBFeedCacheFile
        if (-not (Test-Path -LiteralPath $f)) { return @() }
        $all = Get-Content -LiteralPath $f -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($all.PSObject.Properties[$Key]) {
            $items = @($all.$Key.items)
            if ($R18 -eq 'sfw') { $items = @($items | Where-Object { -not $_.r18 }) }
            elseif ($R18 -eq 'r18') { $items = @($items | Where-Object { $_.r18 }) }
            return $items
        }
    } catch {}
    return @()
}

function Get-GbFeedItems([int]$Page, [string]$Sort, [string]$Search, [int]$CatId = 0, [string]$R18 = 'all') {
    $key = ('v2|' + $script:GBBaseUrl + '|' + $script:GBGameId + '|' + $Page.ToString() + '|' + $Sort + '|' + $Search + '|' + $CatId + '|' + $R18)
    Set-ZzzPreferredNetwork
    try {
        $items = @(Get-GbFeedItemsPrimary $Page $Sort $Search $CatId $R18)
        $script:LastGBRoute = $(if (Test-ZzzSystemProxy) { 'proxy' } else { 'direct' })
        Save-GBFeedCache $key $items
        return $items
    } catch {}
    if (Test-ZzzSystemProxy) {
        try {
            Set-ZzzDirectNetwork
            $items = @(Get-GbFeedItemsPrimary $Page $Sort $Search $CatId $R18)
            $script:LastGBRoute = 'direct'
            Save-GBFeedCache $key $items
            return $items
        } catch {} finally { Set-ZzzPreferredNetwork }
    }
    try {
        $items = @(Get-GBCoreFeed $Page $Sort $Search $CatId $R18)
        $script:LastGBRoute = 'official-api'
        Save-GBFeedCache $key $items
        return $items
    } catch {}
    if (Test-ZzzSystemProxy) {
        try {
            Set-ZzzDirectNetwork
            $items = @(Get-GBCoreFeed $Page $Sort $Search $CatId $R18)
            $script:LastGBRoute = 'official-api'
            Save-GBFeedCache $key $items
            return $items
        } catch {} finally { Set-ZzzPreferredNetwork }
    }
    $cached = @(Read-GBFeedCache $key $R18)
    if ($cached.Count -gt 0) { $script:LastGBRoute = 'cache'; return $cached }
    $script:LastGBRoute = 'failed'
    throw 'GameBanana 暂时无法连接，且没有该页的本地缓存'
}


function Install-GBModHeadless([int]$Id) {
    if ($Id -le 0) { throw '这个 MOD 缺少有效编号，请刷新列表后重试' }
    $p = Get-GBProfile $Id
    if (-not $p -or -not $p._sName) { throw ('没读到 MOD 信息（#' + $Id + '），可能不存在或网络异常') }
    if ($p._aGame -and $p._aGame._idRow -and ([int]$p._aGame._idRow -ne [int]$script:GBGameId)) {
        throw ('该 MOD 不属于绝区零专区（GameBanana GameID ' + $script:GBGameId + '），已拒绝安装')
    }
    Write-JobProgress 3 '读取信息' 0 0 0
    $files = @($p._aFiles)
    if ($files.Count -eq 0) { throw '该 MOD 没有可下载文件' }
    $file = $files[0]
    $ext = [IO.Path]::GetExtension([string]$file._sFile)
    if (-not $ext) { $ext = '.zip' }
    $tmp = Join-Path (Get-WorkTempDir) ('zzzgb_' + $Id + '_' + [guid]::NewGuid().ToString('N') + $ext)
    try {
        # 代理 -> 直连 -> 官方 CDN；下载后核对官方 MD5。
        Write-JobProgress 5 '准备下载' 0 0 0
        Download-GBFile ([string]$file._sDownloadUrl) $tmp ([string]$p._sProfileUrl) $null ([string]$file._sFile) ([long]$file._nFilesize)
        if (-not (Test-Path -LiteralPath $tmp) -or (Get-Item -LiteralPath $tmp).Length -lt 1) { throw '下载失败或文件为空' }
        Write-JobProgress 55 '下载完成，校验中' ([long](Get-Item -LiteralPath $tmp).Length) ([long](Get-Item -LiteralPath $tmp).Length) 0
        if (Test-IsHtmlFile $tmp) { throw 'GameBanana 返回了网页而非压缩包（可能需要登录/验证）' }
        if ($file._sMd5Checksum) {
            $actualMd5 = (Get-FileHash -LiteralPath $tmp -Algorithm MD5).Hash.ToLowerInvariant()
            if ($actualMd5 -ne ([string]$file._sMd5Checksum).ToLowerInvariant()) { throw '下载文件 MD5 与官方记录不一致，已拒绝安装' }
        }
        $extract = Join-Path (Get-WorkTempDir) ('zzzgb_ext_' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $extract -Force | Out-Null
        try {
            Expand-ArchiveFile $tmp $extract
            $root = Get-ModRoot $extract
            Write-JobProgress 75 '解压完成' 0 0 0
            $name = Sanitize-Name ([string]$p._sName)
            $dest = Ensure-DestFolder $name
            Copy-ModTree $root $dest
            Write-JobProgress 92 '写入 MOD 目录' 0 0 0
        } finally {
            Remove-Item -LiteralPath $extract -Recurse -Force -ErrorAction SilentlyContinue
        }
        $author = if ($p._aSubmitter -and $p._aSubmitter._sName) { [string]$p._aSubmitter._sName } else { '未知' }
        $cat = ''
        if ($p._aCategory -and $p._aCategory._sName) { $cat = [string]$p._aCategory._sName }
        Set-CatalogEntry @{
            folder = (Split-Path -Leaf $dest); name = [string]$p._sName; author = $author
            authorUrl = ''; source = 'GameBanana'; url = [string]$p._sProfileUrl
            category = $cat; desc = ''; installedAt = (Get-Date -Format 'yyyy-MM-dd HH:mm')
        }
        Update-List
        return (Split-Path -Leaf $dest)
    } finally {
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
    }
}

function Start-XxmiDownloadAsync([string]$url, [string]$out) {
    # 插件安装包也优先走 GitHub 加速镜像，避免用户必须开代理。
    $mirrors = @(Get-DownloadMirrors $url)
    if ($mirrors.Count -gt 0) { $url = [string]$mirrors[0] }
    try {
        $ps = [powershell]::Create()
        $null = $ps.AddScript({
                param($u, $o, $ua)
                try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}
                try {
                    $wc = (New-Object System.Net.WebClient -Property @{ Proxy = [System.Net.WebRequest]::DefaultWebProxy })
                    $wc.Headers.Add('User-Agent', $ua)
                    $wc.DownloadFile($u, $o)
                } catch {
                    $curl = Join-Path $env:SystemRoot 'System32\curl.exe'
                    if (-not (Test-Path -LiteralPath $curl)) { $curl = 'curl.exe' }
                    & $curl '-s' '-L' '--max-time' '1800' '-A' $ua '-o' $o $u 2>&1 | Out-Null
                    if (-not (Test-Path -LiteralPath $o)) { throw }
                    if ((Get-Item -LiteralPath $o).Length -le 0) { throw }
                }
            }).AddParameters(@{ u = $url; o = $out; ua = $script:UA })
        $h = $ps.BeginInvoke()
        Write-Log ('XXMI 下载开始: ' + $url)
        return @{ Ps = $ps; Handle = $h }
    } catch {
        Write-Log ('XXMI 下载启动失败: ' + $_.Exception.Message)
        return $null
    }
}

function Show-XxmiSetupDialog([switch]$Force) {
    $st0 = Get-XxmiState
    $off = Get-XxmiOfflineAssets
    $offlineReady = [bool]($off.Portable -or $off.Plugin)
    if (-not $Force) {
        if ($st0.Launcher -and $st0.Zzmi) {
            [void][System.Windows.Forms.MessageBox]::Show("XXMI Launcher 与 ZZMI 插件都已经就位：
$($st0.Launcher)", '无需部署')
            return
        }
        if ($st0.Launcher -and -not $st0.Zzmi -and -not $off.Plugin) {
            # 加载器有了、插件没装、手上也没有离线包：只能让官方流程去装 ZZMI
            try { Start-Process -FilePath $st0.Launcher } catch {
                [void][System.Windows.Forms.MessageBox]::Show("打开失败：$($_.Exception.Message)
路径：$($st0.Launcher)", 'XXMI')
                return
            }
            [void][System.Windows.Forms.MessageBox]::Show("已打开 XXMI Launcher。

在里面选 Zenless Zone Zero → 点 Install，ZZMI 插件会自动下载部署（约 15 MB，官方签名校验）。
装完回到这里，这个按钮会自动变灰。", '装 ZZMI 插件')
            Update-XxmiButton
            return
        }
    }

    # 自带离线包时完全不去碰 GitHub（断网也能走完，且不会卡 20 秒超时）
    $rel = if ($off.Portable) {
        [pscustomobject]@{ Version = $(if ($off.LauncherVersion) { $off.LauncherVersion } else { 'v2.5.0' }) }
    } else { Get-XxmiRelease }
    $f = New-Object System.Windows.Forms.Form
    $f.Text = '一键部署 XXMI'
    $f.Width = 672; $f.Height = 412
    $f.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $f.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $f.MaximizeBox = $false; $f.MinimizeBox = $false
    $f.BackColor = $script:C_BG
    $f.ForeColor = $script:C_FG
    $f.Font = New-ZzzFont (9)
    $f.TopMost = $true

    $t = New-Object System.Windows.Forms.Label
    $t.Text = '一键部署 mod 环境'
    $t.Left = 22; $t.Top = 14; $t.AutoSize = $true
    $t.Font = New-ZzzFont (11.5) -Heavy
    $t.ForeColor = $script:C_ACCENT
    $f.Controls.Add($t)

    $sub = New-Object System.Windows.Forms.Label
    $sub.Text = '绝区零的 mod 靠这两样才能跑起来：'
    $sub.Left = 24; $sub.Top = 48; $sub.AutoSize = $true
    $sub.ForeColor = $script:C_DIM
    $sub.Font = New-ZzzFont (9)
    $f.Controls.Add($sub)

    $xxmiTitle = 'XXMI Launcher  ·  ' + [string]$rel.Version
    $pluginTitle = 'ZZMI 插件'
    if ($off.PluginVersion) { $pluginTitle = 'ZZMI 插件  ·  ' + $off.PluginVersion }
    $d1 = '加载器本体 —— 管插件、注入游戏。下载官方安装包（约 99 MB）后静默装好'
    $d2 = '绝区零专用模型导入器 —— 装完自动打开 XXMI，点一下 Install 即可（约 15 MB）'
    if ($off.Portable) { $d1 = '加载器本体 —— 安装包内已内置（约 61 MB），本地解压，不访问 GitHub' }
    if ($off.Plugin) { $d2 = '绝区零专用模型导入器 —— 安装包内已内置（约 4 MB），本地解压部署，不用点 Install' }
    if ($st0.Launcher) { $d1 = '已检测到本机 XXMI Launcher，这一步自动跳过' }
    $lines = @(
        @('①', $xxmiTitle, $d1),
        @('②', $pluginTitle, $d2)
    )
    $y = 76
    foreach ($ln in $lines) {
        $n = New-Object System.Windows.Forms.Label
        $n.Text = [string]$ln[0]
        $n.Left = 26; $n.Top = $y; $n.Width = 18; $n.AutoSize = $false
        $n.ForeColor = $script:C_ACCENT; $n.Font = New-ZzzFont (10) -Heavy
        $f.Controls.Add($n)
        $nm = New-Object System.Windows.Forms.Label
        $nm.Text = [string]$ln[1]
        $nm.Left = 48; $nm.Top = $y; $nm.AutoSize = $true
        $nm.ForeColor = $script:C_FG; $nm.Font = New-ZzzFont (9.5) -Heavy
        $f.Controls.Add($nm)
        $ds = New-Object System.Windows.Forms.Label
        $ds.Text = [string]$ln[2]
        $ds.Left = 48; $ds.Top = ($y + 23); $ds.Width = 590; $ds.Height = 18; $ds.AutoSize = $false
        $ds.ForeColor = $script:C_DIM; $ds.Font = New-ZzzFont (8.5)
        $f.Controls.Add($ds)
        $y += 56
    }

    # 安装位置：让客户自己选（默认给一个不需要管理员权限的目录）
    $lblPath = New-Object System.Windows.Forms.Label
    $lblPath.Text = '安装位置'
    $lblPath.Left = 24; $lblPath.Top = 191; $lblPath.Width = 62; $lblPath.Height = 18; $lblPath.AutoSize = $false
    $lblPath.ForeColor = $script:C_DIM; $lblPath.Font = New-ZzzFont (9)
    $f.Controls.Add($lblPath)

    $defaultTarget = $null
    if ($st0.Launcher) { $defaultTarget = [string]$st0.Root }
    if (-not $defaultTarget) {
        $savedRoot = Get-XxmiSavedRoot
        if ($savedRoot) { $defaultTarget = $savedRoot }
    }
    if (-not $defaultTarget) { $defaultTarget = Get-XxmiPortableTarget }

    $txtPath = New-Object System.Windows.Forms.TextBox
    $txtPath.Left = 92; $txtPath.Top = 187; $txtPath.Width = 416; $txtPath.Height = 24
    $txtPath.Text = $defaultTarget
    $txtPath.BackColor = $script:C_PANEL
    $txtPath.ForeColor = $script:C_FG
    $txtPath.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $txtPath.Font = New-ZzzFont (8.5)
    $f.Controls.Add($txtPath)
    $script:XxmiTargetPath = $defaultTarget

    $btnPick = New-FlatButton '选择…' 96
    $btnPick.Left = 518; $btnPick.Top = 186
    $f.Controls.Add($btnPick)
    if ($st0.Launcher) {
        # 已经装过就别让改位置，免得装出第二个副本
        $txtPath.ReadOnly = $true
        $btnPick.Enabled = $false
    }
    $btnPick.Add_Click({
            $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
            $dlg.Description = '选择 XXMI Launcher 的安装目录（建议选不需要管理员权限的盘，比如 E:\XXMI）'
            $dlg.ShowNewFolderButton = $true
            if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
                $script:XxmiTargetPath = $dlg.SelectedPath
                $txtPath.Text = $dlg.SelectedPath
            }
            try { $dlg.Dispose() } catch {}
        })

    $where = New-Object System.Windows.Forms.Label
    if ($offlineReady) {
        $where.Text = '离线模式：安装包内已带 XXMI Launcher 与 ZZMI 插件，全程不访问 GitHub，断网也能装。' + "
" + '装好后这个按钮自动变灰；要重装就删掉 XXMI 目录再点一次。'
    } else {
        $where.Text = '被系统策略拦了会自动改走免安装版（不要管理员）。' + "
" + '装好后这个按钮自动变灰；要重装就删掉 XXMI 目录再点一次。'
    }
    $where.Left = 24; $where.Top = 218; $where.Width = 620; $where.Height = 34; $where.AutoSize = $false
    $where.ForeColor = $script:C_DIM; $where.Font = New-ZzzFont (8)
    $f.Controls.Add($where)

    $track = New-Object System.Windows.Forms.Panel
    $track.Left = 24; $track.Top = 262; $track.Width = 616; $track.Height = 10
    $track.BackColor = $script:C_LINE
    $f.Controls.Add($track)
    $fill = New-Object System.Windows.Forms.Panel
    $fill.Left = 1; $fill.Top = 1; $fill.Width = 0; $fill.Height = 8
    $fill.BackColor = $script:C_ACCENT
    $track.Controls.Add($fill)

    $lblStage = New-Object System.Windows.Forms.Label
    $lblStage.Text = '准备就绪，点右下角「开始部署」'
    $lblStage.Left = 24; $lblStage.Top = 278; $lblStage.Width = 616; $lblStage.Height = 20; $lblStage.AutoSize = $false
    $lblStage.ForeColor = $script:C_FG; $lblStage.Font = New-ZzzFont (9)
    $f.Controls.Add($lblStage)
    $lblPct = New-Object System.Windows.Forms.Label
    $lblPct.Text = ''
    $lblPct.Left = 24; $lblPct.Top = 294; $lblPct.Width = 616; $lblPct.Height = 20; $lblPct.AutoSize = $false
    $lblPct.ForeColor = $script:C_DIM; $lblPct.Font = New-ZzzFont (8.5)
    $f.Controls.Add($lblPct)

    $btnGo = New-FlatButton '开始部署' 118 -Primary
    $btnGo.Left = 404; $btnGo.Top = 336
    $btnClose = New-FlatButton '关闭' 100
    $btnClose.Left = 534; $btnClose.Top = 336
    $f.Controls.Add($btnGo); $f.Controls.Add($btnClose)

    $ui = @{ Lbl = $lblStage; Pct = $lblPct; Track = $track; Fill = $fill }
    $script:XxmiCancel = $false
    $script:XxmiGo = 'deploy'
    $script:XxmiOff = $off
    $xxmiTmp = Join-Path $env:TEMP 'xxmi_setup'
    $xxmiMsi = Join-Path $xxmiTmp ('XXMI-Launcher-Installer-' + ([string]$rel.Version -replace '[^\w\.\-]', '') + '.msi')
    $script:XxmiRun = @{ Phase = 'idle'; Step = 'launcher'; Ps = $null; Handle = $null; Proc = $null; Msi = $xxmiMsi; Size = 0L }

    # 状态机跑在定时器里：全程走正常消息循环，不在模态窗里手工泵消息（会卡死）
    $tmr = New-Object System.Windows.Forms.Timer
    $tmr.Interval = 220
    $script:XxmiTmr = $tmr
    $tmr.Add_Tick({
            $r = $script:XxmiRun
            if (-not $r) { return }
            $yellow = [System.Drawing.Color]::FromArgb(243, 227, 0)
            $green = [System.Drawing.Color]::FromArgb(120, 214, 120)
            $red = [System.Drawing.Color]::FromArgb(235, 96, 74)

            # ---------- 下载阶段（安装包 / 免安装包 共用轮询） ----------
            if (($r.Phase -eq 'download') -or ($r.Phase -eq 'dlportable')) {
                $len = 0
                try { $len = (Get-Item -LiteralPath $r.Msi -ErrorAction Stop).Length } catch {}
                $isMsi = ($r.Phase -eq 'download')
                $head = if ($isMsi) { '正在下载 XXMI Launcher …' } else { '安装器被系统策略拦了，正在下载免安装版 …' }
                if ($r.Handle -and (-not $r.Handle.IsCompleted)) {
                    if ($r.Size -gt 0) {
                        $ratio = [Math]::Min(1.0, [double]$len / [double]$r.Size)
                        Set-XxmiUi $ui $head ('{0:0}%   {1:0.0} / {2:0.0} MB' -f ($ratio * 100), ($len / 1MB), ($r.Size / 1MB)) $ratio $yellow
                    } else {
                        Set-XxmiUi $ui $head ('{0:0.0} MB' -f ($len / 1MB)) (-1) $yellow
                    }
                    return
                }
                if ($r.Handle) {
                    $okDl = $true
                    try { $r.Ps.EndInvoke($r.Handle) | Out-Null } catch { $okDl = $false; Write-Log ('XXMI 下载异常: ' + $_.Exception.Message) }
                    try { $r.Ps.Dispose() } catch {}
                    $r.Ps = $null; $r.Handle = $null
                    if ((-not $okDl) -or ($len -le 0)) {
                        Write-Log 'XXMI 部署: 下载失败'
                        Set-XxmiUi $ui '下载失败：网络被拦或超时。开代理后重试，或点「打开下载页」手动下' '' 1 $red
                        $r.Phase = 'idle'
                        $script:XxmiGo = 'folder'
                        $btnGo.Text = '打开下载页'
                        $btnGo.Enabled = $true
                        $this.Stop()
                        try { Start-Process ([string]$rel.Url) } catch {}
                        return
                    }
                }
                if ($len -le 0) {
                    # 复用已有文件时长度取自磁盘；这里兜底再读一次
                    try { $len = (Get-Item -LiteralPath $r.Msi -ErrorAction Stop).Length } catch {}
                }
                Write-Log ('XXMI 部署: 下载完成 ' + $len + ' 字节')
                if ($isMsi) {
                    Set-XxmiUi $ui '下载完成，正在静默安装（1–3 分钟，别关窗口）…' ('{0:0.0} MB' -f ($len / 1MB)) 1 $yellow
                    $log = Join-Path $xxmiTmp 'install.log'
                    try {
                        $r.Proc = Start-Process -FilePath 'msiexec.exe' -ArgumentList @('/i', ('"' + $r.Msi + '"'), '/qn', '/norestart', '/l*v', ('"' + $log + '"')) -PassThru
                        $r.Phase = 'install'
                    } catch {
                        Write-Log ('XXMI 部署: msiexec 启动失败 ' + $_.Exception.Message)
                        Set-XxmiUi $ui ('启动安装程序失败：' + $_.Exception.Message) '' 1 $red
                        $r.Phase = 'idle'; $btnGo.Enabled = $true; $this.Stop()
                    }
                } else {
                    $tgt = [string]$r.Target
                    Set-XxmiUi $ui ('免安装版已下好，正在解压到 ' + $tgt + ' …') ('{0:0.0} MB' -f ($len / 1MB)) 1 $yellow
                    $r.Phase = 'busy'
                    try { $null = New-Item -ItemType Directory -Force -Path $tgt } catch {}
                    $7z = ''
                    try { $zinfo = Resolve-ZzzSevenZip; if ($zinfo) { $7z = [string]$zinfo.Path } } catch {}
                    if ($7z) {
                        try {
                            $r.Proc = Start-Process -FilePath $7z -ArgumentList @('x', '-y', ('-o' + $tgt), ('"' + $r.Msi + '"')) -PassThru -WindowStyle Hidden
                            $r.Phase = 'unzip'
                        } catch { $7z = '' }
                    }
                    if (-not $7z) {
                        try {
                            Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
                            [IO.Compression.ZipFile]::ExtractToDirectory($r.Msi, $tgt)
                            $r.Phase = 'verify'
                        } catch {
                            Write-Log ('XXMI 部署: 解压失败 ' + $_.Exception.Message)
                            Set-XxmiUi $ui ('解压失败：' + $_.Exception.Message + '；压缩包在 ' + $xxmiTmp) '' 1 $red
                            $r.Phase = 'idle'; $script:XxmiGo = 'folder'
                            $btnGo.Text = '打开下载目录'; $btnGo.Enabled = $true; $this.Stop()
                        }
                    }
                }
                return
            }

            switch ([string]$r.Phase) {
                'local' {
                    # 离线：解压内置包 → 部署插件 → 写配置 → 校验，全程不联网
                    $o = $script:XxmiOff
                    $r.Phase = 'busy'
                    switch ([string]$r.Step) {
                        'launcher' {
                            $cur = Get-XxmiState
                            if ($cur.Launcher -or (-not [string]$o.Portable)) { $r.Step = 'plugin'; $r.Phase = 'local'; return }
                            $tgt = [string]$script:XxmiTargetPath
                            if (-not $tgt) { $tgt = Get-XxmiPortableTarget }
                            Set-XxmiUi $ui ('离线包：正在解压 XXMI Launcher 到 ' + $tgt + ' …（约 61 MB，十几秒）') '' 0.35 $yellow
                            try {
                                Expand-XxmiZip ([string]$o.Portable) $tgt
                                $r.Target = $tgt
                                try { [IO.File]::WriteAllText((Join-Path $script:AppDir 'xxmi-root.txt'), $tgt, (New-Object Text.UTF8Encoding($false))) } catch {}
                                Write-Log ('XXMI 离线: 加载器解压完成 ' + $tgt)
                            } catch {
                                Write-Log ('XXMI 离线: 加载器解压失败 ' + $_.Exception.Message)
                                Set-XxmiUi $ui ('离线包解压失败：' + $_.Exception.Message) '' 1 $red
                                $r.Phase = 'idle'; $btnGo.Enabled = $true; $this.Stop()
                                return
                            }
                            $r.Step = 'plugin'; $r.Phase = 'local'; return
                        }
                        'plugin' {
                            if ([string]$o.Plugin) {
                                $tgt = Get-XxmiImporterTarget ([string]$script:XxmiTargetPath)
                                $r.ImpTarget = $tgt
                                Set-XxmiUi $ui ('离线包：正在部署 ZZMI 插件到 ' + $tgt + ' …') '' 0.6 $yellow
                                try {
                                    Expand-XxmiZip ([string]$o.Plugin) $tgt
                                    Write-Log ('XXMI 离线: 插件部署完成 ' + $tgt)
                                } catch {
                                    Write-Log ('XXMI 离线: 插件解压失败 ' + $_.Exception.Message)
                                    Set-XxmiUi $ui ('插件解压失败：' + $_.Exception.Message) '' 1 $red
                                    $r.Phase = 'idle'; $btnGo.Enabled = $true; $this.Stop()
                                    return
                                }
                            }
                            $r.Step = 'config'; $r.Phase = 'local'; return
                        }
                        'config' {
                            Set-XxmiUi $ui '离线包：写入 XXMI 配置，标记 ZZMI 已部署（免得它再去联网装）…' '' 0.8 $yellow
                            $pv = ''
                            if ([string]$o.Plugin) { $pv = if ([string]$o.PluginVersion) { [string]$o.PluginVersion } else { '1.5.3' } }
                            $imp = [string]$r.ImpTarget
                            if (-not $imp) { $imp = Get-XxmiImporterTarget ([string]$script:XxmiTargetPath) }
                            try { [void](Set-XxmiOfflineConfig $imp $pv) } catch {
                                Write-Log ('XXMI 离线: 写配置异常 ' + $_.Exception.Message)
                            }
                            $r.Step = 'verify'; $r.Phase = 'local'; return
                        }
                        'verify' {
                            $now = Get-XxmiState
                            Write-Log ('XXMI 离线: 校验结果 Launcher=' + [string]$now.Launcher + ' Zzmi=' + [string]$now.Zzmi)
                            if ($now.Launcher -and $now.Zzmi) {
                                Set-XxmiUi $ui '离线部署完成（全程没联网），正在打开 XXMI …' '' 1 $green
                                try { Start-Process -FilePath $now.Launcher } catch {}
                                Set-XxmiUi $ui '完成。ZZMI 插件已就位，点 Launch 就能进游戏；本按钮已变灰' '' 1 $green
                                $r.Phase = 'done'; $script:XxmiGo = 'open'
                                $btnGo.Text = '再打开 XXMI'; $btnGo.Enabled = $true
                                $this.Stop()
                                Update-XxmiButton
                            } else {
                                Set-XxmiUi $ui '离线部署没走通：没找到 Launcher 或插件。检查安装包里 xxmi 目录是否完整' '' 1 $red
                                $r.Phase = 'idle'; $btnGo.Enabled = $true; $this.Stop()
                            }
                            return
                        }
                    }
                }
                'install' {
                    if ($r.Proc -and (-not $r.Proc.HasExited)) { return }
                    $r.Phase = 'busy'
                    $code = -1
                    try { $code = $r.Proc.ExitCode } catch {}
                    Write-Log ('XXMI 部署: 静默安装结束 code=' + $code)
                    $now = Get-XxmiState
                    if ($now.Launcher) {
                        Write-Log ('XXMI 部署: 安装成功 ' + $now.Launcher)
                        Set-XxmiUi $ui 'XXMI Launcher 已装好，正在打开它 …' '' 1 $green
                        try { Start-Process -FilePath $now.Launcher } catch {}
                        Set-XxmiUi $ui '完成。在 XXMI 里选 Zenless Zone Zero → 点 Install 装 ZZMI 插件，装完本按钮自动变灰' '' 1 $green
                        $r.Phase = 'done'
                        $script:XxmiGo = 'open'
                        $btnGo.Text = '再打开 XXMI'
                        $btnGo.Enabled = $true
                        $this.Stop()
                        Update-XxmiButton
                        return
                    }
                    # 静默安装被系统策略/权限拦（1625、1603 等）→ 换免安装版，全程不用管理员
                    Write-Log ('XXMI 部署: 静默安装失败 code=' + $code + '，改走免安装版')
                    $zipPath = Join-Path $xxmiTmp ('XXMI-Launcher-Portable-' + ([string]$rel.Version -replace '[^\w\.\-]', '') + '.zip')
                    $r.Msi = $zipPath
                    $r.Target = if ([string]$script:XxmiTargetPath) { [string]$script:XxmiTargetPath } else { Get-XxmiPortableTarget }
                    $haveZip = $false
                    try { $haveZip = ((Test-Path -LiteralPath $zipPath) -and ((Get-Item -LiteralPath $zipPath).Length -gt 30MB)) } catch {}
                    if ($haveZip) {
                        $r.Size = (Get-Item -LiteralPath $zipPath).Length
                        $r.Ps = $null
                        $r.Handle = $null
                        $r.Phase = 'dlportable'
                        Set-XxmiUi $ui '复用已下好的免安装包，准备解压 …' '' 1 $yellow
                        return
                    }
                    Set-XxmiUi $ui '安装器被系统策略拦了（代码 ' + $code + '），正在下载免安装版，不用管理员 …' '' 0.02 $yellow
                    $r.Size = [long]$rel.ZipSize
                    $dlz = Start-XxmiDownloadAsync ([string]$rel.ZipUrl) $zipPath
                    if (-not $dlz) {
                        Set-XxmiUi $ui ('免安装版也下不下来，压缩包可以手动下。目录：' + $xxmiTmp) '' 1 $red
                        $r.Phase = 'idle'; $script:XxmiGo = 'folder'
                        $btnGo.Text = '打开下载目录'; $btnGo.Enabled = $true; $this.Stop()
                        return
                    }
                    $r.Ps = $dlz.Ps; $r.Handle = $dlz.Handle; $r.Phase = 'dlportable'
                }
                'unzip' {
                    if ($r.Proc -and (-not $r.Proc.HasExited)) { return }
                    $r.Phase = 'busy'
                    Write-Log 'XXMI 部署: 解压完成，开始校验'
                    $r.Phase = 'verify'
                }
                'verify' {
                    $r.Phase = 'busy'
                    $now = Get-XxmiState
                    Write-Log ('XXMI 部署: 校验结果 Launcher=' + [string]$now.Launcher + ' Zzmi=' + [string]$now.Zzmi)
                    if ($now.Launcher) {
                        Set-XxmiUi $ui 'XXMI Launcher 已就位，正在打开它 …' '' 1 $green
                        try { Start-Process -FilePath $now.Launcher } catch {}
                        Set-XxmiUi $ui '完成。在 XXMI 里选 Zenless Zone Zero → 点 Install 装 ZZMI 插件，装完本按钮自动变灰' '' 1 $green
                        $r.Phase = 'done'; $script:XxmiGo = 'open'
                        $btnGo.Text = '再打开 XXMI'; $btnGo.Enabled = $true; $this.Stop()
                        Update-XxmiButton
                    } else {
                        Set-XxmiUi $ui ('解压完了但没找到 XXMI Launcher.exe，位置：' + [string]$r.Target) '' 1 $red
                        $r.Phase = 'idle'; $script:XxmiGo = 'folder'
                        $btnGo.Text = '打开下载目录'; $btnGo.Enabled = $true; $this.Stop()
                    }
                }
                'interactive' {
                    if ($r.Proc -and (-not $r.Proc.HasExited)) { return }
                    $r.Phase = 'busy'
                    $f.TopMost = $true
                    $now = Get-XxmiState
                    if ($now.Launcher) {
                        Set-XxmiUi $ui 'XXMI Launcher 已装好，正在打开它 …' '' 1 $green
                        try { Start-Process -FilePath $now.Launcher } catch {}
                        Set-XxmiUi $ui '完成。在 XXMI 里选 Zenless Zone Zero → 点 Install 装 ZZMI 插件，装完本按钮自动变灰' '' 1 $green
                        $r.Phase = 'done'; $script:XxmiGo = 'open'
                        $btnGo.Text = '再打开 XXMI'; $btnGo.Enabled = $true; $this.Stop()
                        Update-XxmiButton
                    } else {
                        Set-XxmiUi $ui '还是没装上。安装包已经留着，可以手动双击装：' $xxmiTmp 1 $red
                        $r.Phase = 'idle'; $script:XxmiGo = 'folder'
                        $btnGo.Text = '打开安装包目录'; $btnGo.Enabled = $true; $this.Stop()
                    }
                }
            }
        })

    $btnClose.Add_Click({ $script:XxmiCancel = $true; $f.Close() })

    $btnGo.Add_Click({
            $r = $script:XxmiRun
            if ($script:XxmiGo -eq 'open') {
                $s = Get-XxmiState
                if ($s.Launcher) { try { Start-Process -FilePath $s.Launcher } catch {} }
                return
            }
            if ($script:XxmiGo -eq 'folder') {
                try { Start-Process -FilePath 'explorer.exe' -ArgumentList $xxmiTmp } catch {}
                return
            }
            if ($r.Phase -ne 'idle') { return }
            $btnGo.Enabled = $false
            $tp = ([string]$txtPath.Text).Trim()
            if ($tp) { $script:XxmiTargetPath = $tp }
            $o = $script:XxmiOff
            if ($o -and (([string]$o.Portable) -or ([string]$o.Plugin))) {
                # 有离线包：完全不碰网络，定时器里一步步本地完成
                Write-Log 'XXMI 部署: 使用安装包内置离线资源'
                Set-XxmiUi $ui '安装包内已内置离线文件，直接本地解压，全程不联网 …' '' 0.15 ([System.Drawing.Color]::FromArgb(243, 227, 0))
                $r.Step = 'launcher'
                $r.Phase = 'local'
                try { $script:XxmiTmr.Start() } catch {
                    Set-XxmiUi $ui ('启动部署失败：' + $_.Exception.Message) '' 1 $red
                    $btnGo.Enabled = $true
                }
                return
            }
            $null = New-Item -ItemType Directory -Force -Path $xxmiTmp
            $r.Msi = $xxmiMsi
            $haveIt = $false
            try { $haveIt = ((Test-Path -LiteralPath $xxmiMsi) -and ((Get-Item -LiteralPath $xxmiMsi).Length -gt 30MB)) } catch {}
            $yellow = [System.Drawing.Color]::FromArgb(243, 227, 0)
            $red = [System.Drawing.Color]::FromArgb(235, 96, 74)
            if ($haveIt) {
                Write-Log 'XXMI 部署: 复用已下好的安装包'
                Set-XxmiUi $ui '复用上次下好的安装包，正在静默安装（1–3 分钟）…' '' 1 $yellow
                try {
                    $r.Proc = Start-Process -FilePath 'msiexec.exe' -ArgumentList @('/i', ('"' + $xxmiMsi + '"'), '/qn', '/norestart') -PassThru
                    $r.Phase = 'install'
                    $this.Start()
                } catch {
                    Set-XxmiUi $ui ('启动安装程序失败：' + $_.Exception.Message) '' 1 $red
                    $btnGo.Enabled = $true
                }
                return
            }
            Set-XxmiUi $ui '正在连接 GitHub …' '' 0.02 $yellow
            Write-Log ('XXMI 部署: 开始下载 ' + [string]$rel.Url)
            $dl = Start-XxmiDownloadAsync ([string]$rel.Url) $xxmiMsi
            if (-not $dl) {
                Set-XxmiUi $ui '下载任务没起来（可能被安全软件拦了），点「打开下载页」手动下' '' 1 $red
                $script:XxmiGo = 'folder'
                $btnGo.Text = '打开下载页'; $btnGo.Enabled = $true
                try { Start-Process ([string]$rel.Url) } catch {}
                return
            }
            $r.Ps = $dl.Ps; $r.Handle = $dl.Handle; $r.Size = [long]$rel.Size; $r.Phase = 'download'
            $this.Start()
        })

    $f.Add_Shown({ try { $f.Activate() } catch {} })
    $f.Add_FormClosed({
            $script:XxmiCancel = $true
            # 关窗时用 $script: 引用停表：这里 $this 是窗口不是定时器，且函数作用域的 $tmr 在回调里取不到
            try { if ($script:XxmiTmr) { $script:XxmiTmr.Stop(); $script:XxmiTmr.Dispose(); $script:XxmiTmr = $null } } catch {}
            $r = $script:XxmiRun
            if ($r -and $r.Ps) { try { $r.Ps.Stop() } catch {}; try { $r.Ps.Dispose() } catch {} }
            $script:XxmiRun = $null
        })
    Scale-ZzzDialog $f
    [void]$f.ShowDialog($script:Form)
    $f.Dispose()
}

function Update-XxmiButton {
    if (-not $script:BtnXxmi) { return }
    $now = [DateTime]::Now
    if ($script:XxmiCheckAt -and (($now - $script:XxmiCheckAt).TotalMilliseconds -lt 2500)) { return }
    $script:XxmiCheckAt = $now
    $st = Get-XxmiState
    $t = '一键装 XXMI'
    if ($st.Launcher -and $st.Zzmi) { $t = 'XXMI 已就绪' }
    elseif ($st.Launcher) { $t = '装 ZZMI 插件' }
    if ($script:BtnXxmi.Text -ne $t) {
        $script:BtnXxmi.Text = $t
        $script:BtnXxmi.Width = Get-BtnWidth $t
    }
    $script:BtnXxmi.Enabled = -not ($st.Launcher -and $st.Zzmi)
    $script:XxmiState = $st
}

# ----------------------------------------------------------------------------
# Wallpaper Engine 壁纸库
# 只读 Steam 的 libraryfolders.vdf 和 431960 创意工坊目录，不启动 WE、不联网。
# 能直接用的只有 Video / Picture；Scene（3D）、Web（网页）需要 WE 自己的引擎，这里只提供预览图。
# ----------------------------------------------------------------------------
function Get-SteamLibraries {
    $res = New-Object System.Collections.ArrayList
    $seenLower = @{}
    $sp = ''
    try { $sp = [string](Get-ItemProperty -Path 'HKCU:\Software\Valve\Steam' -Name SteamPath -ErrorAction Stop).SteamPath } catch {}
    if (-not $sp) { try { $sp = [string](Get-ItemProperty -Path 'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam' -Name InstallPath -ErrorAction Stop).InstallPath } catch {} }
    $vdfDirs = @()
    if ($sp) {
        $vdf = Join-Path $sp 'steamapps\libraryfolders.vdf'
        if (Test-Path -LiteralPath $vdf) {
            try {
                $txt = [IO.File]::ReadAllText($vdf)
                foreach ($m in [regex]::Matches($txt, '"path"\s+"([^"]+)"')) {
                    $p = $m.Groups[1].Value -replace '\\\\', '\'
                    if ($p) { $vdfDirs += $p }
                }
            } catch {}
        }
    }
    foreach ($p in (@($sp) + $vdfDirs)) {
        if (-not $p) { continue }
        try {
            $full = [IO.Path]::GetFullPath($p)
            $k = $full.ToLowerInvariant()
            if ((Test-Path -LiteralPath $full) -and -not $seenLower.ContainsKey($k)) {
                $seenLower[$k] = $true
                $res.Add($full) | Out-Null
            }
        } catch {}
    }
    return $res
}

function Get-StaticWallpaperThumb([string]$preview) {
    if (-not $preview -or $preview -notmatch '\.gif$') { return $preview }
    try {
        $thumbDir = Join-Path $script:AppDir 'thumbs'
        if (-not (Test-Path -LiteralPath $thumbDir)) { New-Item -ItemType Directory -Path $thumbDir -Force | Out-Null }
        $key = Split-Path -Leaf (Split-Path -Parent $preview)
        $dest = Join-Path $thumbDir ($key + '-' + [IO.Path]::GetFileNameWithoutExtension($preview) + '.jpg')
        if (Test-Path -LiteralPath $dest) {
            try { if ((Get-Item -LiteralPath $dest).LastWriteTimeUtc -ge (Get-Item -LiteralPath $preview).LastWriteTimeUtc) { return $dest } } catch {}
        }
        Add-Type -AssemblyName System.Drawing -ErrorAction SilentlyContinue
        $src = [System.Drawing.Image]::FromFile($preview)
        try {
            if ($src.FrameDimensionsList.Count -gt 0) {
                $dim = New-Object System.Drawing.Imaging.FrameDimension($src.FrameDimensionsList[0])
                $src.SelectActiveFrame($dim, 0) | Out-Null
            }
            $bmp = New-Object System.Drawing.Bitmap($src.Width, $src.Height, [System.Drawing.Imaging.PixelFormat]::Format24bppRgb)
            $g = [System.Drawing.Graphics]::FromImage($bmp)
            try {
                $g.Clear([System.Drawing.Color]::Black)
                $g.DrawImage($src, 0, 0, $src.Width, $src.Height)
                $bmp.Save($dest, [System.Drawing.Imaging.ImageFormat]::Jpeg)
            } finally { $g.Dispose(); $bmp.Dispose() }
        } finally { $src.Dispose() }
        if (Test-Path -LiteralPath $dest) { return $dest }
    } catch {}
    return $preview
}

function Get-MediaPixelSize([string]$path) {
    # 壁纸卡片要显示「真实分辨率」而不是预览图那几百像素，
    # 否则 4K 视频壁纸会被标成 512×512，看着像低清。这里直接读 MP4 的 tkhd 轨道头。
    # 注意：不能用逐字节 for 循环扫 12MB（PowerShell 里会烧掉整颗 CPU），必须走原生的 IndexOf。
    try {
        if (-not (Test-Path -LiteralPath $path)) { return $null }
        $len = (Get-Item -LiteralPath $path).Length
        $be32 = { param($b, $o) ([uint32]$b[$o] -shl 24) -bor ([uint32]$b[$o + 1] -shl 16) -bor ([uint32]$b[$o + 2] -shl 8) -bor [uint32]$b[$o + 3] }
        $scan = {
            param($buf)
            $str = [Text.Encoding]::GetEncoding(28591).GetString($buf)
            $from = 0
            while ($true) {
                $hit = $str.IndexOf('tkhd', $from, [StringComparison]::Ordinal)
                if ($hit -lt 0) { return $null }
                $from = $hit + 4
                $box = $hit - 4
                if ($box -lt 0 -or ($box + 92) -gt $buf.Length) { continue }
                $size = & $be32 $buf $box
                $ver = $buf[$box + 8]
                $off = if ($ver -eq 1) { $box + 96 } else { $box + 84 }
                if ($size -lt 92 -or ($off + 8) -gt $buf.Length) { continue }
                $w = (& $be32 $buf $off) / 65536
                $h = (& $be32 $buf ($off + 4)) / 65536
                if ($w -ge 320 -and $w -le 8192 -and $h -ge 200 -and $h -le 8192) {
                    return [pscustomobject]@{ width = [int]$w; height = [int]$h }
                }
            }
        }
        $fs = [IO.File]::OpenRead($path)
        try {
            # 有些 MP4 把 moov（含 tkhd）放在文件末尾，只看文件头会漏；头尾各取一段都扫一遍。
            $headN = [int][math]::Min($len, 6MB)
            $head = New-Object byte[] $headN
            [void]$fs.Read($head, 0, $headN)
            $r = & $scan $head
            if ($r) { return $r }
            if ($len -gt $headN) {
                $tailN = [int][math]::Min($len, 6MB)
                $tail = New-Object byte[] $tailN
                $fs.Position = $len - $tailN
                [void]$fs.Read($tail, 0, $tailN)
                $r = & $scan $tail
                if ($r) { return $r }
            }
        } finally { $fs.Dispose() }
        return $null
    } catch { return $null }
}

function Get-MediaPixelSizeCached([string]$path) {
    # 每次打开壁纸库都重新读几十个视频的轨道头会很慢；按「路径+大小+修改时间」缓存结果。
    try {
        if (-not $script:MediaSizeCache) {
            $script:MediaSizeCache = @{}
            $cf = Join-Path $script:AppDir 'cache\media-size.json'
            if (Test-Path -LiteralPath $cf) {
                try {
                    $obj = [IO.File]::ReadAllText($cf, [Text.Encoding]::UTF8) | ConvertFrom-Json
                    foreach ($p in $obj.PSObject.Properties) { $script:MediaSizeCache[[string]$p.Name] = $p.Value }
                } catch {}
            }
        }
        $it = Get-Item -LiteralPath $path -ErrorAction Stop
        $key = 'v3|' + ([string]$path).ToLowerInvariant() + '|' + $it.Length + '|' + $it.LastWriteTimeUtc.Ticks
        if ($script:MediaSizeCache.ContainsKey($key)) {
            $v = $script:MediaSizeCache[$key]
            if ($null -eq $v) { return $null }
            return [pscustomobject]@{ width = [int]$v.w; height = [int]$v.h }
        }
        $size = Get-MediaPixelSize $path
        if ($size) { $script:MediaSizeCache[$key] = [pscustomobject]@{ w = $size.width; h = $size.height } }
        else { $script:MediaSizeCache[$key] = $null }
        if ($script:MediaSizeCache.Count -le 4000) {
            try {
                $dir = Join-Path $script:AppDir 'cache'
                if (-not (Test-Path -LiteralPath $dir)) { [void][IO.Directory]::CreateDirectory($dir) }
                [IO.File]::WriteAllText((Join-Path $dir 'media-size.json'), ($script:MediaSizeCache | ConvertTo-Json -Compress), (New-Object Text.UTF8Encoding($false)))
            } catch {}
        }
        return $size
    } catch { return $null }
}

function Resolve-WallpaperFallbackFile([string]$dir) {
    # 少数创意工坊项目没写 type / file（WE 只塞了 preview.gif 当缩略图），但目录里其实留着能用的素材。
    # 依次挑：大视频 → 大图；都没有就返回空，前端继续走预览。
    if (-not $dir) { return $null }
    $videos = @()
    $images = @()
    foreach ($scan in @($dir, (Join-Path $dir 'files'))) {
        if (-not (Test-Path -LiteralPath $scan -PathType Container)) { continue }
        try {
            foreach ($f in [IO.Directory]::EnumerateFiles($scan, '*.*', [IO.SearchOption]::TopDirectoryOnly)) {
                $ext = [IO.Path]::GetExtension($f)
                $len = 0
                try { $len = (Get-Item -LiteralPath $f).Length } catch { continue }
                if ($ext -match '(?i)^\.(mp4|webm|mov|m4v)$') {
                    if ($len -ge 2097152) { $videos += [pscustomobject]@{ Path = $f; Size = $len } }
                    continue
                }
                if ($ext -notmatch '(?i)^\.(jpe?g|png|webp|bmp)$') { continue }
                if ((Split-Path -Leaf $f) -match '(?i)^preview\.') { continue }
                if ($len -lt 20480) { continue }
                try {
                    $img = [System.Drawing.Image]::FromFile($f)
                    try { $w = [int]$img.Width; $h = [int]$img.Height } finally { $img.Dispose() }
                } catch { continue }
                if (([Math]::Min($w, $h) -lt 480) -or (($w * $h) -lt 307200)) { continue }
                $images += [pscustomobject]@{ Path = $f; Size = $len; Area = ($w * $h) }
            }
        } catch {}
    }
    if ($videos.Count -gt 0) {
        $v = $videos | Sort-Object Size -Descending | Select-Object -First 1
        return [pscustomobject]@{ Path = [string]$v.Path; Kind = 'video' }
    }
    if ($images.Count -gt 0) {
        $i = $images | Sort-Object -Property Area -Descending | Select-Object -First 1
        return [pscustomobject]@{ Path = [string]$i.Path; Kind = 'image' }
    }
    return $null
}
function Get-WallpaperEngineProjects {
    $out = New-Object System.Collections.ArrayList
    $seen = @{}
    $seenIds = @{}
    try { if (-not $script:WeShell) { $script:WeShell = New-Object -ComObject Shell.Application } } catch {}
    foreach ($lib in (Get-SteamLibraries)) {
        # Wallpaper Engine 的安装目录名可能是 "wallpaper_engine" 而不是 "Wallpaper Engine"；
        # 有些盘的该目录还开了大小写敏感，写死名字会整批扫不到（自带壁纸就是这样丢的）。
        $weRoots = @()
        $common = Join-Path $lib 'steamapps\common'
        if ([IO.Directory]::Exists($common)) {
            try {
                foreach ($sub in [IO.Directory]::GetDirectories($common)) {
                    if ((Split-Path -Leaf $sub) -match '^wallpaper[_ -]?engine$') { $weRoots += $sub }
                }
            } catch {}
        }
        $roots = @(
            (Join-Path $lib 'steamapps\workshop\content\431960')
        )
        foreach ($we in $weRoots) { $roots += (Join-Path $we 'projects') }
        # 管理器「直连下载」把壁纸下载到自己的 workshop 目录；不扫这里就会出现“下载了却看不到”。
        $ownCache = Join-Path $script:AppDir 'workshop'
        if ([IO.Directory]::Exists($ownCache)) { $roots += $ownCache }
        foreach ($root in $roots) {
            if (-not (Test-Path -LiteralPath $root)) { continue }
            $files = @()
            try { $files = [IO.Directory]::EnumerateFiles($root, 'project.json', [IO.SearchOption]::AllDirectories) } catch { continue }
            foreach ($pj in $files) {
                try {
                    $dir = Split-Path -Parent $pj
                    if ($seen.ContainsKey($dir.ToLowerInvariant())) { continue }
                    $raw = [IO.File]::ReadAllText($pj, [Text.Encoding]::UTF8)
                    try {
                        $o = $raw | ConvertFrom-Json
                    } catch {
                        # Windows PowerShell 5.1 对部分老工坊 project.json（preset 里带全角引号/坏字符）会解析失败；
                        # 这类项目仍然有 title/preview，宽松提取后照常展示，不能让壁纸库莫名少几张。
                        $titleM = [regex]::Match($raw, '"title"\s*:\s*"([^"]*)"')
                        $prevM = [regex]::Match($raw, '"preview"\s*:\s*"([^"]*)"')
                        $widM = [regex]::Match($raw, '"workshopid"\s*:\s*"([^"]*)"')
                        $o = [pscustomobject]@{
                            title = $(if ($titleM.Success) { $titleM.Groups[1].Value } else { Split-Path -Leaf $dir })
                            preview = $(if ($prevM.Success) { $prevM.Groups[1].Value } else { '' })
                            file = ''; type = 'other'
                            workshopid = $(if ($widM.Success) { $widM.Groups[1].Value } else { '' })
                            contentrating = 'Unrated'; tags = @(); general = $null
                        }
                    }
                    $type = ([string]$o.type).ToLower()
                    if (-not $type) { $type = 'other' }
                    $seen[$dir.ToLowerInvariant()] = $true
                    $file = ''
                    if ($o.file) { $file = Join-Path $dir ([string]$o.file) }
                    $prev = ''
                    if ($o.preview) { $prev = Join-Path $dir ([string]$o.preview) }
                    $kind = Get-WallpaperKind $type $file $prev
                    # 没声明加载文件、或者文件已经不在：退一步用项目里的 mp4 / 原画大图。
                    if ((-not $file) -or -not (Test-Path -LiteralPath $file -PathType Leaf)) {
                        $fb = Resolve-WallpaperFallbackFile $dir
                        if ($fb) { $file = $fb.Path; $kind = Get-WallpaperKind $fb.Kind $file $prev }
                    }
                    # 创意工坊目录名就是权威编号；project.json 里的 workshopid 有时缺失或写成别的值，
                    # 用它会跟订阅清单对不上，表现为“文件在、壁纸库却显示待下载”。
                    $leaf = Split-Path -Leaf $dir
                    $widVal = if ($leaf -match '^\d{6,}$') { $leaf } elseif ($o.workshopid) { [string]$o.workshopid } else { $leaf }
                    # 同一创意工坊 ID 可能被多个库/软链接目录重复枚举；按 ID 去重。
                    $idKey = 'id:' + $widVal.ToLowerInvariant()
                    if ($seenIds.ContainsKey($idKey)) { continue }
                    $seenIds[$idKey] = $true
                    $title = if ($o.title) { [string]$o.title } else { Split-Path -Leaf $dir }
                    $pw = 0; $ph = 0
                    if ($kind -eq 'video' -and $file -and (Test-Path -LiteralPath $file)) {
                        try {
                            $folder = $script:WeShell.Namespace((Split-Path -Parent $file))
                            $it = $folder.ParseName((Split-Path -Leaf $file))
                            $w = $it.ExtendedProperty('System.Video.FrameWidth')
                            $h = $it.ExtendedProperty('System.Video.FrameHeight')
                            if ($w) { $pw = [int]$w }; if ($h) { $ph = [int]$h }
                        } catch {}
                    }
                    if (($pw -le 0 -or $ph -le 0) -and ($kind -eq 'image' -or $kind -eq 'gif') -and $file -and (Test-Path -LiteralPath $file)) {
                        try {
                            $img = [System.Drawing.Image]::FromFile($file)
                            try { $pw = [int]$img.Width; $ph = [int]$img.Height } finally { $img.Dispose() }
                        } catch {}
                    }
                    if (($pw -le 0 -or $ph -le 0) -and $prev -and (Test-Path -LiteralPath $prev)) {
                        try {
                            $img = [System.Drawing.Image]::FromFile($prev)
                            try { $pw = [int]$img.Width; $ph = [int]$img.Height } finally { $img.Dispose() }
                        } catch {}
                    }
                    $rating = [string]$o.contentrating
                    if (-not $rating) { $rating = 'Unrated' }
                    $tags = @()
                    try { $tags = @($o.tags | ForEach-Object { [string]$_ }) } catch {}
                    $props = @()
                    try {
                        if ($o.general.properties) {
                            foreach ($p in $o.general.properties.PSObject.Properties) {
                                $props += [pscustomobject]@{ name = [string]$p.Name; label = [string]$p.Value.text; type = [string]$p.Value.type; value = $p.Value.value }
                            }
                        }
                    } catch {}
                    $orient = if ($pw -gt 0 -and $ph -gt 0) { if ($pw -ge $ph) { 'landscape' } else { 'portrait' } } else { 'unknown' }
                    # GIF 分类要让卡片真正动起来；其他视频预览仍转静态 JPG，避免一次加载几百张动图。
                    $thumb = if ($kind -eq 'gif') { if ($prev) { $prev } else { $file } } else { Get-StaticWallpaperThumb $prev }
                    # 真实分辨率：视频读 MP4 轨道头，图片/GIF 读文件本身；场景壁纸只有 pkg，拿不到就不瞎标。
                    $realW = 0; $realH = 0
                    try {
                        if ($kind -eq 'video' -and $file -and $file -match '\.(mp4|mov|m4v)$') {
                            $msz = Get-MediaPixelSizeCached $file
                            if ($msz) { $realW = [int]$msz.width; $realH = [int]$msz.height }
                        } elseif ($kind -in @('image', 'gif') -and $file -and (Test-Path -LiteralPath $file)) {
                            $img2 = [System.Drawing.Image]::FromFile($file)
                            try { $realW = [int]$img2.Width; $realH = [int]$img2.Height } finally { $img2.Dispose() }
                        }
                    } catch {}
                    $native = ($kind -eq 'video' -or $kind -eq 'image' -or $kind -eq 'gif')
                    $out.Add([pscustomobject]@{
                        Title = $title; Type = $type; Kind = $kind; Gif = ($kind -eq 'gif'); Dir = $dir; File = $file; Preview = $prev
                        Thumb = $thumb
                        Id = $widVal
                        Rating = $rating; Tags = $tags; PreviewW = $pw; PreviewH = $ph; Orientation = $orient
                        RealW = $realW; RealH = $realH; Native = $native
                        Props = $props; Source = 'we'
                    }) | Out-Null
                } catch {}
            }
        }
    }
    # 能播的排前面，同类型按名字排
    return @($out | Sort-Object @{ Expression = { switch ($_.Kind) { 'video' { 0 } 'gif' { 1 } 'image' { 2 } default { 3 } } } }, @{ Expression = { $_.Title.ToLower() } })
}

function Get-WallpaperKind([string]$type, [string]$file, [string]$preview) {
    # Wallpaper Engine 里真正的 GIF 壁纸有两种：
    # 1) type=image 且加载文件是 .gif（用户直接导入 GIF）；
    # 2) type=scene 但模板文件是 gifscene.json（WE 的“GIF background”模板，实际 GIF 打进 pkg）。
    # 不能只看预览图后缀（视频壁纸的预览也常是 preview.gif），要先看真正加载的文件。
    $t = ([string]$type).ToLowerInvariant()
    if ($file -match '\.gif$') { return 'gif' }
    if ($file -and ((Split-Path -Leaf $file) -match '^gifscene\.json$')) { return 'gif' }
    if ($t -eq 'video') { return 'video' }
    # 少数创意工坊项目没有 type / file，只剩一个 preview.gif；这类应归到 GIF，而不是隐藏或标成场景。
    if (-not $file -and $preview -match '\.gif$') { return 'gif' }
    if ($t -eq 'image' -or $t -eq 'picture') { return 'image' }
    return 'other'
}

function Get-SteamWorkshopInstalledMap {
    # 只按磁盘目录判断“是否真的下载完整”，不能信 acf 里登记的条目。
    $map = @{}
    foreach ($lib in (Get-SteamLibraries)) {
        $root = Join-Path $lib 'steamapps\workshop\content\431960'
        if (-not (Test-Path -LiteralPath $root)) { continue }
        try { $dirs = [IO.Directory]::GetDirectories($root) } catch { continue }
        foreach ($d in $dirs) {
            $wid = Split-Path -Leaf $d
            if (-not $wid) { continue }
            $pj = Join-Path $d 'project.json'
            $state = if (Test-Path -LiteralPath $pj) { 'ok' } else { 'partial' }
            if ($map.ContainsKey($wid) -and $map[$wid] -eq 'ok') { continue }
            $map[$wid] = $state
        }
    }
    return $map
}

function Get-SteamWorkshopManifest {
    # Steam 把“已订阅/已安装”的创意工坊编号记在 appworkshop_431960.acf；
    # 文件被清掉后这些编号仍在，壁纸库不能因此少掉一大半。
    $res = New-Object System.Collections.ArrayList
    $seen = @{}
    $installed = Get-SteamWorkshopInstalledMap
    foreach ($lib in (Get-SteamLibraries)) {
        $acf = Join-Path $lib 'steamapps\workshop\appworkshop_431960.acf'
        if (-not (Test-Path -LiteralPath $acf)) { continue }
        try { $txt = [IO.File]::ReadAllText($acf) } catch { continue }
        $start = $txt.IndexOf('"WorkshopItemsInstalled"')
        if ($start -lt 0) { continue }
        $end = $txt.IndexOf('"WorkshopItemDetails"', $start)
        if ($end -lt 0) { $end = $txt.Length }
        $slice = $txt.Substring($start, $end - $start)
        foreach ($m in [regex]::Matches($slice, '"(\d{6,})"\s*\{([^}]*)\}')) {
            $wid = [string]$m.Groups[1].Value
            if (-not $wid -or $seen.ContainsKey($wid)) { continue }
            $seen[$wid] = $true
            $body = $m.Groups[2].Value
            $szM = [regex]::Match($body, '"size"\s+"(\d+)"')
            $size = if ($szM.Success) { [int64]$szM.Groups[1].Value } else { 0 }
            $state = if ($installed.ContainsKey($wid)) { [string]$installed[$wid] } else { 'missing' }
            [void]$res.Add([pscustomobject]@{ Id = $wid; Size = $size; State = $state })
        }
    }
    return @($res)
}

function Get-SteamWorkshopDetails([string[]]$Ids) {
    # 官方公开接口，不需要 key：编号 → 标题 / 封面 / 文件大小。
    $cacheDir = Join-Path $script:AppDir 'cache'
    $cachePath = Join-Path $cacheDir 'workshop-details.json'
    $cache = @{}
    if (Test-Path -LiteralPath $cachePath) {
        try {
            $raw = Get-Content -LiteralPath $cachePath -Raw
            if ($raw) {
                $obj = $raw | ConvertFrom-Json
                foreach ($p in $obj.PSObject.Properties) {
                    if ($p.Value -and $p.Value.title) {
                        $cache[[string]$p.Name] = [pscustomobject]@{
                            title = [string]$p.Value.title; preview = [string]$p.Value.preview
                            size = [int64]$p.Value.size; updated = [int64]$p.Value.updated
                        }
                    }
                }
            }
        } catch {}
    }
    $need = @($Ids | Where-Object { $_ -and -not $cache.ContainsKey([string]$_) } | ForEach-Object { [string]$_ } | Select-Object -Unique)
    if ($need.Count -gt 0) {
        $changed = $false
        for ($i = 0; $i -lt $need.Count; $i += 100) {
            $chunk = @($need[$i..([Math]::Min($i + 99, $need.Count - 1))])
            $body = @{ itemcount = $chunk.Count }
            for ($j = 0; $j -lt $chunk.Count; $j++) { $body["publishedfileids[$j]"] = $chunk[$j] }
            $resp = $null
            try {
                $resp = Invoke-RestMethod -Uri 'https://api.steampowered.com/ISteamRemoteStorage/GetPublishedFileDetails/v1/' -Method Post -Body $body -TimeoutSec 25
            } catch {
                # 代理不通就临时直连一次，和浏览线路保持同样的降级顺序。
                try { Set-ZzzDirectNetwork; $resp = Invoke-RestMethod -Uri 'https://api.steampowered.com/ISteamRemoteStorage/GetPublishedFileDetails/v1/' -Method Post -Body $body -TimeoutSec 20 }
                finally { Set-ZzzPreferredNetwork }
            }
            if (-not $resp) { continue }
            foreach ($d in @($resp.response.publishedfiledetails)) {
                if (-not $d -or [int]$d.result -ne 1) { continue }
                $id = [string]$d.publishedfileid
                if (-not $id) { continue }
                $preview = [string]$d.preview_url
                if ($preview -and $preview -notmatch '^https?://') { $preview = 'https://images.steamusercontent.com/' + ($preview.TrimStart('/')) }
                $cache[$id] = [pscustomobject]@{
                    title = [string]$d.title; preview = $preview
                    size = [int64]$d.file_size; updated = [int64]$d.time_updated
                }
                $changed = $true
            }
        }
        if ($changed) {
            try {
                if (-not (Test-Path -LiteralPath $cacheDir)) { New-Item -ItemType Directory -Path $cacheDir -Force | Out-Null }
                $save = @{}
                foreach ($k in $cache.Keys) {
                    $save[$k] = [pscustomobject]@{ title = $cache[$k].title; preview = $cache[$k].preview; size = $cache[$k].size; updated = $cache[$k].updated }
                }
                [IO.File]::WriteAllText($cachePath, ($save | ConvertTo-Json -Depth 4 -Compress), (New-Object Text.UTF8Encoding($false)))
            } catch {}
        }
    }
    return $cache
}

function Get-WeTypeName([string]$kind, [string]$type) {
    switch ($kind) {
        'video' { return '视频' }
        'image' { return '图片' }
        'gif' { return 'GIF' }
        default {
            if ($type -eq 'scene') { return '场景（仅预览）' }
            if ($type -eq 'web') { return '网页（仅预览）' }
            if ($type -eq 'application') { return '应用（不支持）' }
            return '其他'
        }
    }
}

function Get-CustomWallpaperProjects {
    $out = New-Object System.Collections.ArrayList
    $seen = @{}
    $roots = @(
        (Join-Path $script:AppDir 'wallpapers'),
        (Join-Path $script:AppDir 'workshop')
    )
    foreach ($root in $roots) {
        if (-not (Test-Path -LiteralPath $root)) { continue }
        # DepotDownloader 下载下来的创意工坊目录仍带 project.json
        $projects = @()
        try { $projects = [IO.Directory]::EnumerateFiles($root, 'project.json', [IO.SearchOption]::AllDirectories) } catch {}
        foreach ($pj in $projects) {
            try {
                $dir = Split-Path -Parent $pj
                $o = [IO.File]::ReadAllText($pj, [Text.Encoding]::UTF8) | ConvertFrom-Json
                $type = ([string]$o.type).ToLower()
                $file = if ($o.file) { Join-Path $dir ([string]$o.file) } else { '' }
                $prev = if ($o.preview) { Join-Path $dir ([string]$o.preview) } else { '' }
                $kind = Get-WallpaperKind $type $file $prev
                if ((-not $file) -or -not (Test-Path -LiteralPath $file -PathType Leaf)) {
                    $fb = Resolve-WallpaperFallbackFile $dir
                    if ($fb) { $file = $fb.Path; $kind = Get-WallpaperKind $fb.Kind $file $prev }
                }
                $idKey = if ($o.workshopid) { 'id:' + ([string]$o.workshopid).ToLowerInvariant() } else { 'dir:' + $dir.ToLowerInvariant() }
                if ($seen.ContainsKey($idKey)) { continue }
                $seen[$idKey] = $true
                $title = if ($o.title) { [string]$o.title } else { Split-Path -Leaf $dir }
                $pw = 0; $ph = 0
                if ($prev -and (Test-Path -LiteralPath $prev)) {
                    try {
                        $img = [System.Drawing.Image]::FromFile($prev)
                        try { $pw = [int]$img.Width; $ph = [int]$img.Height } finally { $img.Dispose() }
                    } catch {}
                }
                $thumb = if ($kind -eq 'gif') { if ($prev) { $prev } else { $file } } else { $prev }
                $out.Add([pscustomobject]@{
                    Title = $title; Type = $type; Kind = $kind; Gif = ($kind -eq 'gif'); Dir = $dir; File = $file; Preview = $prev; Thumb = $thumb
                    Id = $(if ($o.workshopid) { [string]$o.workshopid } else { Split-Path -Leaf $dir })
                    Rating = $(if ($o.contentrating) { [string]$o.contentrating } else { 'Unrated' })
                    Tags = @(); PreviewW = $pw; PreviewH = $ph
                    Orientation = $(if ($pw -gt 0 -and $ph -gt 0) { if ($pw -ge $ph) { 'landscape' } else { 'portrait' } } else { 'unknown' })
                    Props = @(); Source = 'workshop'
                }) | Out-Null
            } catch {}
        }
        # 直接放进 wallpapers 的图片 / 视频
        if ($root -eq (Join-Path $script:AppDir 'wallpapers')) {
            try {
                $files = @(Get-ChildItem -LiteralPath $root -File -ErrorAction SilentlyContinue |
                    Where-Object { $_.Extension -match '^\.(mp4|webm|mov|m4v|jpg|jpeg|png|gif|webp|bmp)$' })
                foreach ($f in $files) {
                    $fileKey = 'file:' + $f.FullName.ToLowerInvariant()
                    if ($seen.ContainsKey($fileKey)) { continue }
                    $seen[$fileKey] = $true
                    $type = if ($f.Extension -match '^\.(mp4|webm|mov|m4v)$') { 'video' } else { 'image' }
                    $kind = Get-WallpaperKind $type $f.FullName $f.FullName
                    $prev = $f.FullName
                    if ($kind -eq 'video') {
                        $poster = [IO.Path]::ChangeExtension($f.FullName, '.jpg')
                        if (Test-Path -LiteralPath $poster) { $prev = $poster } else { $prev = '' }
                    }
                    $pw = 0; $ph = 0
                    if ($prev) { try { $img = [System.Drawing.Image]::FromFile($prev); try { $pw = $img.Width; $ph = $img.Height } finally { $img.Dispose() } } catch {} }
                    $out.Add([pscustomobject]@{
                        Title = [IO.Path]::GetFileNameWithoutExtension($f.Name); Type = $kind; Kind = $kind; Gif = ($kind -eq 'gif')
                        Dir = $root; File = $f.FullName; Preview = $prev; Thumb = $prev; Id = $f.Name
                        Rating = 'Everyone'; Tags = @(); PreviewW = $pw; PreviewH = $ph
                        Orientation = $(if ($pw -gt 0 -and $ph -gt 0) { if ($pw -ge $ph) { 'landscape' } else { 'portrait' } } else { 'unknown' })
                        Props = @(); Source = 'custom'
                    }) | Out-Null
                }
            } catch {}
        }
    }
    return @($out)
}

function Get-SteamClientInfo {
    $steamPath = ''
    try { $steamPath = [string](Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction Stop).SteamPath } catch {}
    if (-not $steamPath) {
        foreach ($p in @((Join-Path ${env:ProgramFiles(x86)} 'Steam'), (Join-Path $env:ProgramFiles 'Steam'))) {
            if (Test-Path -LiteralPath $p) { $steamPath = $p; break }
        }
    }
    $running = @(Get-Process -Name 'steam' -ErrorAction SilentlyContinue).Count -gt 0
    $logged = $false; $account = ''; $persona = ''
    try {
        $vdf = Join-Path $steamPath 'config\loginusers.vdf'
        if (Test-Path -LiteralPath $vdf) {
            $txt = [IO.File]::ReadAllText($vdf, [Text.Encoding]::UTF8)
            foreach ($m in [regex]::Matches($txt, '"(\d{6,})"\s*\{([^}]*)\}')) {
                $body = $m.Groups[2].Value
                $acct = [regex]::Match($body, '"AccountName"\s*"([^"]*)"').Groups[1].Value
                $name = [regex]::Match($body, '"PersonaName"\s*"([^"]*)"').Groups[1].Value
                $recent = [regex]::Match($body, '"MostRecent"\s*"([^"]*)"').Groups[1].Value
                if ($recent -eq '1' -or -not $account) { $account = $acct; $persona = $name; if ($recent -eq '1') { $logged = $true } }
            }
            if (-not $logged -and $account) { $logged = $running }
        }
    } catch {}
    if (-not $persona) { $persona = $account }
    $we = ''
    try {
        foreach ($lib in (Get-SteamLibraries)) {
            $common = Join-Path $lib 'steamapps\common'
            if (-not (Test-Path -LiteralPath $common)) { continue }
            $weDir = Get-ChildItem -LiteralPath $common -Directory -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -match 'wallpaper[ _-]?engine' } | Select-Object -First 1
            if ($weDir) {
                foreach ($exeName in @('wallpaper32.exe', 'wallpaper64.exe')) {
                    $exe = Join-Path $weDir.FullName $exeName
                    if (Test-Path -LiteralPath $exe) { $we = $exe; break }
                }
                if ($we) { break }
            }
        }
    } catch {}
    $depot = Join-Path $script:AppDir 'tools\DepotDownloader.exe'
    $cache = Join-Path $script:AppDir 'workshop'
    return [pscustomobject]@{
        steamPath = $steamPath; running = $running; loggedIn = $logged; account = $account; persona = $persona
        weExe = $we; weInstalled = [bool]$we
        depotReady = [bool](Test-Path -LiteralPath $depot); cache = $cache
    }
}

function Get-SteamWorkshopFeed([string]$sort, [int]$days, [string]$q, [int]$page) {
    $browse = switch ($sort) {
        'latest' { 'mostrecent' }
        'updated' { 'lastupdated' }
        'subscribed' { 'mostsubscribed' }
        'favorited' { 'mostfavorited' }
        'created' { 'mostrecent' }
        'toprated' { 'toprated' }
        default { 'trend' }
    }
    $u = 'https://steamcommunity.com/workshop/browse/?appid=431960&browsesort=' + $browse + '&section=readonly&p=' + ([Math]::Max(1, $page))
    if ($days -gt 0 -and $browse -eq 'trend') { $u += '&days=' + $days }
    if ($q) { $u += '&searchtext=' + [uri]::EscapeDataString($q) }
    $resp = Invoke-WebRequest -Uri $u -UseBasicParsing -TimeoutSec 25 -Headers @{ 'User-Agent' = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/131 Safari/537.36'; 'Accept-Language' = 'zh-CN,zh;q=0.9' }
    $txt = [string]$resp.Content
    $txt = $txt.Replace('\"', '"')
    $items = New-Object System.Collections.ArrayList
    $seen = @{}
    foreach ($m in [regex]::Matches($txt, '"publishedfileid":"(\d+)".*?"link_tags":\[\]\}')) {
        try {
            $raw = '{' + $m.Value
            $o = $raw | ConvertFrom-Json
            $id = [string]$o.publishedfileid
            if (-not $id -or $seen.ContainsKey($id)) { continue }
            $seen[$id] = $true
            $tags = @()
            $tagNames = @()
            foreach ($t in @($o.tags)) {
                $n = [string]$t.display_name
                if (-not $n) { $n = [string]$t.tag }
                if ($n) { $tags += [pscustomobject]@{ tag = [string]$t.tag; name = $n }; $tagNames += $n }
            }
            $lower = ($tagNames -join '|').ToLowerInvariant()
            $type = if ($lower -match '\bgif\b') { 'gif' } elseif ($lower -match '\bscene\b') { 'scene' } elseif ($lower -match '\bweb\b') { 'web' } elseif ($lower -match '\bvideo\b') { 'video' } else { 'other' }
            $rating = if ($lower -match 'everyone') { 'everyone' } elseif ($lower -match 'pg13|questionable') { 'pg13' } elseif ($lower -match 'mature|adult') { 'mature' } else { 'unrated' }
            $res = [regex]::Match(($tagNames -join ' '), '(\d{3,5})\s*x\s*(\d{3,5})')
            $rw = 0; $rh = 0
            if ($res.Success) { $rw = [int]$res.Groups[1].Value; $rh = [int]$res.Groups[2].Value }
            $items.Add([pscustomobject]@{
                id = $id; title = [string]$o.title; preview = [string]$o.preview_url
                creator = [string]$o.creator; desc = [string]$o.short_description
                subscriptions = [int]$o.subscriptions; favorited = [int]$o.favorited
                created = [int64]$o.time_created; updated = [int64]$o.time_updated
                size = [int64]$o.file_size; tags = $tags; tagNames = $tagNames
                type = $type; rating = $rating; width = $rw; height = $rh
                url = 'https://steamcommunity.com/sharedfiles/filedetails/?id=' + $id
            }) | Out-Null
        } catch {}
    }
    return @($items)
}

function Repair-WallpaperWorkshop {
    $s = Get-SteamClientInfo
    $lines = New-Object System.Collections.ArrayList
    try {
        if (-not $s.depotReady) {
            $lines.Add('直连下载组件缺失：重新安装最新版可恢复 tools\DepotDownloader.exe') | Out-Null
        } else { $lines.Add('直连下载组件：正常') | Out-Null }
        if ($s.steamPath) { $lines.Add('Steam 客户端：' + $s.steamPath) | Out-Null } else { $lines.Add('未找到 Steam 客户端') | Out-Null }
        if (-not $s.running) {
            try { if ($s.steamPath) { Start-Process (Join-Path $s.steamPath 'steam.exe') | Out-Null; $lines.Add('已尝试启动 Steam 客户端') | Out-Null } } catch { $lines.Add('启动 Steam 失败：' + $_.Exception.Message) | Out-Null }
        }
        if ($s.weInstalled) { $lines.Add('Wallpaper Engine：正常') | Out-Null } else { $lines.Add('未检测到 Wallpaper Engine') | Out-Null }
        New-Item -ItemType Directory -Path $s.cache -Force | Out-Null
        Get-ChildItem -LiteralPath $s.cache -File -Filter '*.part' -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
        $lines.Add('下载缓存：已重置') | Out-Null
        return [pscustomobject]@{ ok = $s.depotReady -and [bool]$s.steamPath; lines = @($lines); steam = $s }
    } catch {
        return [pscustomobject]@{ ok = $false; lines = @('修复失败：' + $_.Exception.Message); steam = $s }
    }
}

function Start-WorkshopDownload([string]$id, [string]$title) {
    Write-Log ('直连下载请求: ' + $id + ' · ' + $title)
    $s = Get-SteamClientInfo
    if (-not $s.depotReady) { throw '直连下载组件缺失，请先点「修复工具」或重新安装管理器' }
    $safeId = [regex]::Replace($id, '[^0-9]', '')
    if (-not $safeId) { throw '无效的创意工坊编号' }
    $dir = Join-Path $s.cache $safeId
    Write-Log ('下载目录: ' + $dir)
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $depot = Join-Path $script:AppDir 'tools\DepotDownloader.exe'
    $cmd = Join-Path $s.cache ('download-' + $safeId + '.cmd')
    $text = @"
@echo off
chcp 65001 >nul
title 绝区零MOD管理器 - 创意工坊直连下载
echo 正在下载创意工坊壁纸：$title
echo 首次使用会显示 Steam 登录二维码，请用 Steam 手机令牌扫码。
echo 下载完成后回到管理器点「刷新壁纸」。
echo.
"$depot" -app 431960 -pubfile $safeId -dir "$dir" -qr
echo.
echo 下载结束。按任意键关闭窗口。
pause >nul
"@
    [IO.File]::WriteAllText($cmd, $text, (New-Object Text.UTF8Encoding($false)))
    Start-Process 'cmd.exe' -ArgumentList '/c', ('"' + $cmd + '"') -WorkingDirectory $s.cache | Out-Null
    return [pscustomobject]@{ started = $true; dir = $dir; cmd = $cmd }
}

# 壁纸库选择器：左边列表（带预览缩略图，异步加载），右边大图预览
function Show-WallpaperPicker($parent) {
    if (-not $script:WeProjects) { $script:WeProjects = @(Get-WallpaperEngineProjects) }
    $items = @($script:WeProjects)
    if ($items.Count -eq 0) {
        Show-InfoBox ('没有找到 Wallpaper Engine 壁纸库。' + "
" + '需要先安装 Steam 版 Wallpaper Engine，并在创意工坊订阅过壁纸；' + "
" + '装在其它盘也可以，管理器会读 Steam 的 libraryfolders.vdf 自动找到。') '壁纸引擎' 'Warning'
        return $null
    }

    $f = New-Object System.Windows.Forms.Form
    $f.Text = '从壁纸引擎选择（共 ' + $items.Count + ' 个）'
    $f.Width = 820; $f.Height = 560
    $f.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $f.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $f.MaximizeBox = $false; $f.MinimizeBox = $false
    $f.BackColor = $script:C_BG; $f.ForeColor = $script:C_FG
    $f.Font = New-ZzzFont (9)
    $f.TopMost = $true

    $lv = New-Object System.Windows.Forms.ListView
    $lv.Left = 14; $lv.Top = 14; $lv.Width = 500; $lv.Height = 460
    $lv.View = [System.Windows.Forms.View]::Details
    $lv.FullRowSelect = $true
    $lv.MultiSelect = $false
    $lv.HideSelection = $false
    $lv.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $lv.BackColor = $script:C_PANEL; $lv.ForeColor = $script:C_FG
    $lv.Columns.Add('壁纸', 360) | Out-Null
    $lv.Columns.Add('类型', 110) | Out-Null

    $il = New-Object System.Windows.Forms.ImageList
    $il.ImageSize = New-Object System.Drawing.Size(56, 56)
    $il.ColorDepth = [System.Windows.Forms.ColorDepth]::Depth32Bit
    $lv.SmallImageList = $il

    $prev = New-Object System.Windows.Forms.PictureBox
    $prev.Left = 528; $prev.Top = 14; $prev.Width = 262; $prev.Height = 160
    $prev.SizeMode = [System.Windows.Forms.PictureBoxSizeMode]::Zoom
    $prev.BackColor = $script:C_PANEL

    $lblInfo = New-Object System.Windows.Forms.Label
    $lblInfo.Left = 528; $lblInfo.Top = 184; $lblInfo.Width = 262; $lblInfo.Height = 120
    $lblInfo.ForeColor = $script:C_DIM

    $lblTip = New-Object System.Windows.Forms.Label
    $lblTip.Left = 528; $lblTip.Top = 306; $lblTip.Width = 262; $lblTip.Height = 60
    $lblTip.ForeColor = $script:C_DIM
    $lblTip.Text = '视频会跟着管理器播放；场景/网页壁纸只能用它的预览图当静态底。'

    $btnUse = New-FlatButton '使用这个壁纸' 140
    $btnUse.Left = 528; $btnUse.Top = 372
    $btnUse.Enabled = $false
    $btnPrev = New-FlatButton '用预览图' 110
    $btnPrev.Left = 680; $btnPrev.Top = 372
    $btnPrev.Enabled = $false
    $btnCancel = New-FlatButton '取消' 90
    $btnCancel.Left = 700; $btnCancel.Top = 452
    $btnCancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel

    foreach ($c in @($lv, $prev, $lblInfo, $lblTip, $btnUse, $btnPrev, $btnCancel)) { $f.Controls.Add($c) }
    $f.CancelButton = $btnCancel

    $script:WePickResult = $null
    foreach ($it in $items) {
        $li = New-Object System.Windows.Forms.ListViewItem([string]$it.Title)
        $li.SubItems.Add((Get-WeTypeName $it.Kind $it.Type)) | Out-Null
        $li.Tag = $it
        $lv.Items.Add($li) | Out-Null
    }
    # 预览图异步加载：310 个壁纸不能一次性解码（那是好几秒）
    $script:WeThumbQueue = New-Object System.Collections.ArrayList
    for ($i = 0; $i -lt $items.Count; $i++) {
        $null = $script:WeThumbQueue.Add([pscustomobject]@{ Index = $i; Item = $lv.Items[$i]; Preview = [string]$items[$i].Preview })
    }
    $script:WeThumbTimer = New-Object System.Windows.Forms.Timer
    $script:WeThumbTimer.Interval = 40
    $script:WeThumbTimer.Add_Tick({
        try {
            $sw = [Diagnostics.Stopwatch]::StartNew()
            while ($script:WeThumbQueue.Count -gt 0 -and $sw.ElapsedMilliseconds -lt 25) {
                $q = $script:WeThumbQueue[0]
                $script:WeThumbQueue.RemoveAt(0)
                $p = [string]$q.Preview
                if (-not $p -or -not (Test-Path -LiteralPath $p)) { continue }
                try {
                    $t = New-ThumbImage $p 56
                    if ($t) {
                        $null = $il.Images.Add($t)
                        $q.Item.ImageIndex = [int]$il.Images.Count - 1
                    }
                } catch {}
            }
            if ($script:WeThumbQueue.Count -eq 0) { $script:WeThumbTimer.Stop() }
        } catch { try { $script:WeThumbTimer.Stop() } catch {} }
    })
    $script:WeThumbTimer.Start()

    $showSel = {
        try {
            $sel = $lv.SelectedItems
            if ($sel.Count -eq 0) { return }
            $it = $sel[0].Tag
            $prev.Image = $null
            if ($it.Preview -and (Test-Path -LiteralPath $it.Preview)) {
                try {
                    $img = [System.Drawing.Image]::FromFile([string]$it.Preview)
                    $prev.Image = $img
                } catch {}
            }
            $lblInfo.Text = ([string]$it.Title + "
" + '类型：' + (Get-WeTypeName $it.Kind $it.Type) + "
" + '来源：' + [string]$it.Dir)
            $btnUse.Enabled = ($it.Kind -eq 'video' -or $it.Kind -eq 'image')
            $btnPrev.Enabled = [bool]($it.Preview -and (Test-Path -LiteralPath $it.Preview))
        } catch {}
    }
    $lv.Add_SelectedIndexChanged({ & $showSel })
    $lv.Add_DoubleClick({ if ($btnUse.Enabled) { $btnUse.PerformClick() } })

    $apply = {
        param($kind, $path)
        if (-not $path) { return }
        Set-Background $kind $path $script:BgDlgVal
        if ($script:BgKind -ne $kind) {
            Show-InfoBox '这个壁纸加载不了（视频可能不是 H.264，或文件已被清理），已保持原背景。' '壁纸引擎' 'Warning'
            return
        }
        $script:WePickResult = @{ Kind = $kind; Path = $path }
        $f.DialogResult = [System.Windows.Forms.DialogResult]::OK
        $f.Close()
    }
    $btnUse.Add_Click({
        try {
            $sel = $lv.SelectedItems
            if ($sel.Count -eq 0) { return }
            $it = $sel[0].Tag
            if ($it.Kind -eq 'video' -or $it.Kind -eq 'image') { & $apply $it.Kind ([string]$it.File) }
        } catch {}
    })
    $btnPrev.Add_Click({
        try {
            $sel = $lv.SelectedItems
            if ($sel.Count -eq 0) { return }
            $it = $sel[0].Tag
            if ($it.Preview -and (Test-Path -LiteralPath $it.Preview)) { & $apply 'image' ([string]$it.Preview) }
        } catch {}
    })

    try { $f.ShowDialog($parent) | Out-Null } finally {
        try { $script:WeThumbTimer.Stop(); $script:WeThumbTimer.Dispose() } catch {}
        try { if ($prev.Image) { $prev.Image.Dispose() } } catch {}
    }
    return $script:WePickResult
}

function Show-BackgroundDialog {
    $f = New-Object System.Windows.Forms.Form
    $f.Text = '背景设置'
    $f.Width = 660; $f.Height = 402
    $f.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $f.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $f.MaximizeBox = $false; $f.MinimizeBox = $false
    $f.BackColor = $script:C_BG
    $f.ForeColor = $script:C_FG
    $f.Font = New-ZzzFont (9)
    $f.TopMost = $true

    # 进来先记住原始设置，点取消要还原
    $oldKind = [string]$script:BgKind
    $oldPath = [string]$script:BgPath
    $oldScrim = [int]$script:BgScrim
    $oldMotion = [bool]$script:BgMotion

    $lblTitle = New-Object System.Windows.Forms.Label
    $lblTitle.Text = '窗口背景'
    $lblTitle.Left = 22; $lblTitle.Top = 16; $lblTitle.AutoSize = $true
    $lblTitle.Font = New-ZzzFont (11) -Heavy
    $lblTitle.ForeColor = $script:C_ACCENT

    # 桌面模糊/透明背景已停用（归档在 archive\透明桌面-已停用），这里只保留渐变/图片/视频
    $btnGrad = New-FlatButton '橙色渐变' 112
    $btnGrad.Left = 22; $btnGrad.Top = 48
    $btnImg = New-FlatButton '选图片…' 104
    $btnImg.Left = 142; $btnImg.Top = 48
    $btnVid = New-FlatButton '选视频…' 104
    $btnVid.Left = 254; $btnVid.Top = 48
    # 视频背景的动效开关：默认静止（抽一帧铺满、钉在窗口正中、不上下滑）
    $mSel = '动效：静止'
    if ($script:BgMotion) { $mSel = '动效：播放' }
    $btnMotion = New-FlatButton $mSel 116
    $btnMotion.Left = 366; $btnMotion.Top = 48

    # 壁纸引擎：读 Steam 创意工坊 431960（含其它盘的 SteamLibrary），视频可直接当动态底
    $btnWe = New-FlatButton '壁纸引擎…' 120
    $btnWe.Left = 490; $btnWe.Top = 48

    # 预览
    $prev = New-Object System.Windows.Forms.Panel
    $prev.Left = 22; $prev.Top = 92; $prev.Width = 288; $prev.Height = 162
    $prev.BackColor = $script:C_PANEL
    $prev.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $prev.BackgroundImageLayout = [System.Windows.Forms.ImageLayout]::Stretch
    $script:BgDlgPrev = $prev

    $lblCur = New-Object System.Windows.Forms.Label
    $lblCur.Left = 326; $lblCur.Top = 96; $lblCur.Width = 300; $lblCur.Height = 46
    $lblCur.ForeColor = $script:C_FG
    $lblCur.Font = New-ZzzFont (9)

    $lblTip = New-Object System.Windows.Forms.Label
    $lblTip.Left = 326; $lblTip.Top = 146; $lblTip.Width = 300; $lblTip.Height = 100
    $lblTip.ForeColor = $script:C_DIM
    $lblTip.Font = New-ZzzFont (8.5)
    $lblTip.Text = '图片：jpg / png / bmp / gif / webp' + "
" + '视频：mp4 / mov / webm / mkv / avi' + "
" + '视频默认抽一帧铺满，钉在窗口正中、不上下滑' + "
" + '要它真动，点「动效」切成播放；取消可还原'

    $lblScrim = New-Object System.Windows.Forms.Label
    $lblScrim.Text = '压暗遮罩'
    $lblScrim.Left = 22; $lblScrim.Top = 272; $lblScrim.AutoSize = $true
    $lblScrim.ForeColor = $script:C_DIM
    $slScrim = New-Object System.Windows.Forms.Panel
    $slScrim.Left = 96; $slScrim.Top = 260; $slScrim.Width = 380; $slScrim.Height = 28
    $slScrim.BackColor = $script:C_BG
    $slScrim.Cursor = [System.Windows.Forms.Cursors]::Hand
    $script:BgDlgVal = [int]$script:BgScrim
    $slScrim.Add_Paint({
        $g = $_.Graphics
        $cw = [int]$slScrim.ClientSize.Width; $ch = [int]$slScrim.ClientSize.Height
        $pad = 9
        $tw = $cw - $pad * 2
        $cy = [int]($ch / 2)
        $frac = 0.0
        if ($script:BgDlgVal -gt 0) { $frac = ([double]$script:BgDlgVal) / 80.0 }
        $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        # 轨道：深色底 + 已选段黄
        $bBase = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 46, 36, 26))
        $g.FillRectangle($bBase, $pad, ($cy - 4), $tw, 8)
        $bBase.Dispose()
        $vw = [int]($tw * $frac)
        if ($vw -gt 0) {
            $bOn = New-Object System.Drawing.SolidBrush($script:C_ACCENT)
            $g.FillRectangle($bOn, $pad, ($cy - 4), $vw, 8)
            $bOn.Dispose()
        }
        # 滑块：黄圆 + 深色内圈，带一点立体阴影
        $kx = [int]($pad + $vw)
        $kb = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(90, 0, 0, 0))
        $g.FillEllipse($kb, ($kx - 9), ($cy - 7), 18, 18)
        $kb.Dispose()
        $kf = New-Object System.Drawing.SolidBrush($script:C_ACCENT)
        $g.FillEllipse($kf, ($kx - 8), ($cy - 8), 16, 16)
        $kf.Dispose()
        $kp = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(255, 20, 16, 10), 2)
        $g.DrawEllipse($kp, ($kx - 5), ($cy - 5), 10, 10)
        $kp.Dispose()
    })
    $lblScrimVal = New-Object System.Windows.Forms.Label
    $lblScrimVal.Left = 486; $lblScrimVal.Top = 272; $lblScrimVal.Width = 130
    $lblScrimVal.ForeColor = $script:C_FG

    $btnOk = New-FlatButton '保存' 90
    $btnOk.Left = 240; $btnOk.Top = 316
    $btnOk.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $btnCancel = New-FlatButton '取消' 90
    $btnCancel.Left = 346; $btnCancel.Top = 316
    $btnCancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel

    foreach ($c in @($lblTitle, $btnGrad, $btnImg, $btnVid, $btnMotion, $btnWe, $prev, $lblCur, $lblTip, $lblScrim, $slScrim, $lblScrimVal, $btnOk, $btnCancel)) { $f.Controls.Add($c) }
    $f.AcceptButton = $btnOk
    $f.CancelButton = $btnCancel

    # 预览 + 文字统一刷新
    $refresh = {
        try {
            $w = [int]$prev.ClientSize.Width; $h = [int]$prev.ClientSize.Height
            if ($w -gt 4 -and $h -gt 4) {
                $bmp = New-BgPreviewBitmap $w $h
                $old = $prev.BackgroundImage
                $prev.BackgroundImage = $bmp
                if ($old) { try { $old.Dispose() } catch {} }
            }
        } catch {}
        $kn = switch ([string]$script:BgKind) {
            'image' { '图片' }
            'video' { '视频' }
            'blur' { '桌面模糊' }
            default { '橙色渐变' }
        }
        $txt = '当前：' + $kn
        if ($script:BgKind -ne 'gradient' -and $script:BgPath) {
            $fn = [IO.Path]::GetFileName([string]$script:BgPath)
            if ($fn.Length -gt 30) { $fn = $fn.Substring(0, 17) + '…' + $fn.Substring($fn.Length - 11) }
            $txt += "
" + $fn
        }
        $lblCur.Text = $txt
        $lblScrimVal.Text = ('遮罩 ' + [int]$script:BgScrim + '%')
    }
    & $refresh

    $btnGrad.Add_Click({ Set-Background 'gradient' '' $script:BgDlgVal; & $refresh })
    $btnWe.Add_Click({
        try {
            $r = Show-WallpaperPicker $f
            if ($r) { & $refresh }
        } catch { Write-Log ('壁纸引擎选择失败: ' + $_.Exception.Message) }
    })
    $btnImg.Add_Click({
        $ofd = New-Object System.Windows.Forms.OpenFileDialog
        $ofd.Title = '选一张图片当背景'
        $ofd.Filter = '图片 (jpg;png;bmp;gif;webp)|*.jpg;*.jpeg;*.png;*.bmp;*.gif;*.webp|所有文件 (*.*)|*.*'
        $ofd.CheckFileExists = $true
        if ($ofd.ShowDialog($f) -eq [System.Windows.Forms.DialogResult]::OK) {
            Set-Background 'image' $ofd.FileName $script:BgDlgVal
            if ($script:BgKind -ne 'image') { Show-InfoBox '这张图片读不出来（可能格式不支持或文件损坏），已保持原背景。' '背景' 'Warning' }
            & $refresh
        }
    })
    $btnVid.Add_Click({
        $ofd = New-Object System.Windows.Forms.OpenFileDialog
        $ofd.Title = '选一个视频当背景'
        $ofd.Filter = '视频 (mp4;mov;webm;mkv;avi;wmv;m4v)|*.mp4;*.mov;*.webm;*.mkv;*.avi;*.wmv;*.m4v|所有文件 (*.*)|*.*'
        $ofd.CheckFileExists = $true
        if ($ofd.ShowDialog($f) -eq [System.Windows.Forms.DialogResult]::OK) {
            Set-Background 'video' $ofd.FileName $script:BgDlgVal
            if ($script:BgKind -ne 'video') { Show-InfoBox '这个视频播放不了（系统缺少对应解码器，比如部分 mkv/hevc），已保持原背景。换成 mp4(H.264) 一般都能播。' '背景' 'Warning' }
            & $refresh
        }
    })
    # 静止/播放切换：只有视频背景才有意义，点了立刻重铺一次
    $btnMotion.Add_Click({
        $m = -not [bool]$script:BgMotion
        if ($script:BgKind -eq 'video' -and $script:BgPath) {
            Set-Background 'video' $script:BgPath ([int]$script:BgDlgVal) $m
        } else {
            $script:BgMotion = $m
        }
        if ($script:BgMotion) { $btnMotion.Text = '动效：播放' } else { $btnMotion.Text = '动效：静止' }
        & $refresh
    })
    # 自绘滑块：点哪跳哪，按住拖也行
    $moveTo = {
        param([int]$x)
        $cw = [int]$slScrim.ClientSize.Width
        $tw = $cw - 18
        if ($tw -le 0) { return }
        $v = [int][Math]::Round((($x - 9) / [double]$tw) * 80)
        if ($v -lt 0) { $v = 0 }
        if ($v -gt 80) { $v = 80 }
        $script:BgDlgVal = $v
        Set-BgScrim $v
        $slScrim.Invalidate()
        & $refresh
    }
    $slScrim.Add_MouseDown({ & $moveTo $_.X })
    $slScrim.Add_MouseMove({ if ($_.Button -eq [System.Windows.Forms.MouseButtons]::Left) { & $moveTo $_.X } })

    Scale-ZzzDialog $f
    $dlgResult = $f.ShowDialog($script:Form)
    try { if ($script:BgDlgPrev -and $script:BgDlgPrev.BackgroundImage) { $script:BgDlgPrev.BackgroundImage.Dispose(); $script:BgDlgPrev.BackgroundImage = $null } } catch {}
    if ($dlgResult -ne [System.Windows.Forms.DialogResult]::OK) {
        # 取消：还原原背景
        Set-Background $oldKind $oldPath $oldScrim $oldMotion
        return
    }
    Save-BackgroundSetting
}

# 标记某一页内容变了：下次显示时补一次整页重绘（平时靠像素缓存，切换几乎零成本）
function Set-PageDirty([int]$i) {
    if (-not $script:PageDirty) { $script:PageDirty = @{ 0 = $false; 1 = $false } }
    $script:PageDirty[$i] = $true
}

function Switch-Tab([int]$idx) {
    try {
        if (-not $script:PageLayoutSize) { $script:PageLayoutSize = @{ 0 = [System.Drawing.Size]::Empty; 1 = [System.Drawing.Size]::Empty } }
        $swT = [Diagnostics.Stopwatch]::StartNew()
        # 只保留真正要显示的那一页：两页同时可见时，后页的子窗口会盖住前页（卡片压到列表上），
        # 所以这里仍然用 Visible 切换，代价是显示时要整页画一次
        if ($script:PageBrowse) { $script:PageBrowse.Visible = ($idx -eq 0) }
        if ($script:PageInstalled) { $script:PageInstalled.Visible = ($idx -eq 1) }
        if ('ZzzButton' -as [type]) {
            if ($script:TabBtn1) { $script:TabBtn1.Selected = ($idx -eq 0) }
            if ($script:TabBtn2) { $script:TabBtn2.Selected = ($idx -eq 1) }
        }
        $msVis = $swT.ElapsedMilliseconds
        if ($idx -eq 1) { try { Update-List -NoNotes; Start-NotesTimer } catch {} }
        $msList = $swT.ElapsedMilliseconds - $msVis
        Arrange-UI
        $msArrange = $swT.ElapsedMilliseconds - $msVis - $msList
        try {
            $pg = if ($idx -eq 1) { $script:PageInstalled } else { $script:PageBrowse }
            if ($pg) {
                # 尺寸没变就不重排（隐藏期间位置由 Arrange-UI 一直在维持）
                if ($pg.ClientSize -ne $script:PageLayoutSize[$idx]) {
                    $pg.PerformLayout()
                    $script:PageLayoutSize[$idx] = $pg.ClientSize
                }
                $msLay = $swT.ElapsedMilliseconds
                # 一次画完再交出去：分几次画就会出现"半张旧画面 + 半张新画面"的撕裂感
                $pg.Invalidate($true)
                $pg.Update()
                $msUpd = $swT.ElapsedMilliseconds
            }
            if ($idx -eq 1 -and $script:ListView) {
                # 只按需重算列宽；不再整表 Refresh（那会让列表整片重画，看起来像在“刷新”）
                if ($script:FitListCols) { & $script:FitListCols }
                # 自绘 ListView 在“行以下的空白区”不会自己擦底，切回来时会露出上一页的残留像素
                # （截图里表现为列表下方浮着一排卡片）。只补那一条空白，不整表重画，避免"刷新感"
                try {
                    $lv = $script:ListView
                    $hgt = $lv.ClientSize.Height
                    $top = 0
                    if ($lv.Items.Count -gt 0) { $top = $lv.Items[$lv.Items.Count - 1].Bounds.Bottom }
                    if ($top -lt $hgt) {
                        $rc = New-Object System.Drawing.Rectangle(0, $top, $lv.ClientSize.Width, $hgt - $top)
                        $lv.Invalidate($rc, $false)
                        $lv.Update()
                    }
                } catch {}
            }
        } catch {}
        Write-Perf ('Switch-Tab idx=' + $idx + ' vis=' + $msVis + ' list=' + $msList + ' arrange=' + $msArrange + ' lay=' + $msLay + ' upd=' + $msUpd + ' total=' + $swT.ElapsedMilliseconds + 'ms')
    } catch { Write-Log ('Switch-Tab 异常: ' + $_.Exception.Message) }
}

function Arrange-UI {
    if ($script:ApplyingUiScale) { return }
    try {
        # 主框架：黄条 / 工具栏 / 地址栏 / 切换条 / 内容 / 状态栏（显式定位，不依赖停靠顺序）
        if ($script:Form -and $script:PageHost) {
            $cs = $script:Form.ClientSize
            $W = [int]$cs.Width; $H = [int]$cs.Height
            $m = 0   # 窗口描边改为浮层（不占内容宽度），内容仍按满宽排
            $y = $m
            if ($script:AccentStripe) { $script:AccentStripe.SetBounds($m, $y, ($W - 2 * $m), (Z 2)); $y += (Z 2) }
            if ($script:ToolBar) { $script:ToolBar.SetBounds($m, $y, ($W - 2 * $m), (Z 48)); $y += (Z 48) }
            # 右上角个人档案胶囊：与工具条同一行，贴右边
            if ($script:ProfileChip) {
                $cw = [int]$script:ProfileChip.Width
                if (($W - 2 * $m) -ge ($cw + (Z 1010))) {
                    $script:ProfileChip.Visible = $true
                    $oldR = $script:ProfileChip.Bounds
                    $script:ProfileChip.SetBounds((($W - 2 * $m) - $cw - (Z 12)), ($m + (Z 6)), $cw, (Z 40))
                    try { $script:ProfileChip.BringToFront() } catch {}
                    if ($oldR -ne $script:ProfileChip.Bounds) {
                        # 位置变了：把新旧位置都擦一遍，避免留下"重影"
                        try {
                            $u = [System.Drawing.Rectangle]::Union($oldR, $script:ProfileChip.Bounds)
                            $u.Inflate(4, 4)
                            $script:Form.Invalidate($u, $true)
                        } catch {}
                    }
                } else {
                    $script:ProfileChip.Visible = $false
                }
            }
            if ($script:TopBar) { $script:TopBar.SetBounds($m, $y, ($W - 2 * $m), (Z 48)); $y += (Z 48) }
            if ($script:TabBar) { $script:TabBar.SetBounds($m, $y, ($W - 2 * $m), (Z 46)); $y += (Z 46) }
            $stripH = Z 26
            if ($script:StatusStrip) { $script:StatusStrip.SetBounds($m, ($H - $stripH - $m), ($W - 2 * $m), $stripH) }
            $script:PageHost.SetBounds($m, $y, ($W - 2 * $m), [Math]::Max(60, $H - $y - $stripH - $m))
            # 窗口边缘的 3px 半透明描边，跟着窗口尺寸走，并压在最上层
            if ($script:EdgeStrips) {
                $es = $script:EdgeStrips
                $es[0].SetBounds(0, 0, $W, 3)
                $es[1].SetBounds(0, ($H - 3), $W, 3)
                $es[2].SetBounds(0, 0, 3, $H)
                $es[3].SetBounds(($W - 3), 0, 3, $H)
                foreach ($s in $es) { try { $s.BringToFront() } catch {} }
            }
            # 两个页面用显式尺寸并立即重排（隐藏状态下也排好），显示时不会出现白边/空列表
            $phs = $script:PageHost.ClientSize
            foreach ($pg in @($script:PageBrowse, $script:PageInstalled)) {
                if ($pg) { $pg.SetBounds(0, 0, [int]$phs.Width, [int]$phs.Height); $pg.PerformLayout() }
            }
        }
        # 顶部 URL 栏
        if ($script:TopBar -and $script:UrlBox -and $script:BtnDl) {            $bw = [int]$script:TopBar.ClientSize.Width
            if ($bw -gt 300) {
                $script:BtnDl.Left = $bw - (Z 112) - (Z 14)
                $script:UrlBox.Width = [Math]::Max((Z 150), $bw - (Z 158) - (Z 112) - (Z 40))
            }
        }
        # 已安装页信息面板
        if ($script:InfoPanel) {
            $pw = [int]$script:InfoPanel.ClientSize.Width
            $ph = [int]$script:InfoPanel.ClientSize.Height
            $w2 = [Math]::Max((Z 120), $pw - (Z 24))
            # 预览图按 16:9 撑满面板宽度（原来固定 170 高，宽图被 Zoom 压成一条）
            $pvh = [int]($w2 * 9 / 16)
            $capH = [Math]::Max((Z 150), [int]($ph * 0.55))
            if ($pvh -gt $capH) { $pvh = $capH }
            if ($pvh -lt (Z 120)) { $pvh = Z 120 }
            if ($script:PreviewBox) { $script:PreviewBox.SetBounds((Z 10), (Z 10), $w2, $pvh) }
            $iy = (Z 10) + $pvh + (Z 12)
            if ($script:InfoName) { $script:InfoName.SetBounds((Z 12), $iy, $w2, (Z 34)); $iy += (Z 32) }
            if ($script:InfoAuthor) { $script:InfoAuthor.Location = (New-Object System.Drawing.Point((Z 12), $iy)); $iy += (Z 20) }
            if ($script:InfoAuthorLink) { $script:InfoAuthorLink.Location = (New-Object System.Drawing.Point((Z 12), $iy)); $iy += (Z 22) }
            if ($script:InfoSource) { $script:InfoSource.SetBounds((Z 12), $iy, $w2, (Z 20)); $iy += (Z 22) }
            if ($script:InfoCat) { $script:InfoCat.SetBounds((Z 12), $iy, $w2, (Z 18)); $iy += (Z 22) }
            if ($script:InfoDesc) { $script:InfoDesc.SetBounds((Z 12), $iy, $w2, [Math]::Max((Z 60), $ph - $iy - (Z 14))) }
        }
        # 浏览页底部提示右对齐
        if ($script:BrowseBottom -and $script:BrowseHint) {
            $ww = [int]$script:BrowseBottom.ClientSize.Width
            $script:BrowseHint.Left = [Math]::Max((Z 330), $ww - $script:BrowseHint.Width - (Z 14))
        }
        # 侧栏 mod 分区：行是画在玻璃面板上的，宽度跟着面板走，这里只需要重排分隔线
        if ($script:AgePanel -and $script:AgeDivider) {
            $aw = [int]$script:AgePanel.ClientSize.Width
            $script:AgeDivider.Width = [Math]::Max((Z 80), $aw - (Z 28))
        }
        # 信息面板底部按钮行等分排列
        if ($script:FitInfoBtns) { & $script:FitInfoBtns }

        # 已安装页左右分栏自适应
        if ($script:Split) {
            $sw = [int]$script:Split.ClientSize.Width
            if ($sw -gt 500) {
                $sd = [Math]::Max((Z 260), $sw - (Z 344))
                try { if ($sd -ne $script:Split.SplitterDistance) { $script:Split.SplitterDistance = $sd } } catch {}
            }
        }
        # 已装列表首列自适应
        if ($script:ListView -and $script:FitListCols) { & $script:FitListCols }
    } catch { Write-Log ('Arrange-UI 异常: ' + $_.Exception.Message) }
}

function Test-ControlLayout {
    $out = @()
    $stack = New-Object System.Collections.Stack
    $stack.Push(@{ C = $script:Form; Path = '' })
    while ($stack.Count -gt 0) {
        $node = $stack.Pop()
        $parent = $node.C
        $path = $node.Path
        try { $pc = $parent.ClientSize } catch { $pc = New-Object System.Drawing.Size(0, 0) }
        foreach ($c in $parent.Controls) {
            if (-not $c.Visible) { continue }
            $label = ''
            try { $label = [string]$c.Text } catch {}
            $label = ($label -replace "`r?`n", ' ')
            if ($label.Length -gt 18) { $label = $label.Substring(0, 18) + '…' }
            $childPath = $path + '/' + $c.GetType().Name + '[' + $label + ']'
            $b = $c.Bounds
            $flags = @()
            if ($b.Right -gt $pc.Width + 2 -or $b.Bottom -gt $pc.Height + 2 -or $b.Left -lt -2 -or $b.Top -lt -2) {
                $flags += ('溢出父容器(父=' + $pc.Width + 'x' + $pc.Height + ', 控件=' + $b.Left + ',' + $b.Top + ',' + $b.Width + 'x' + $b.Height + ')')
            }
            if ($c -is [System.Windows.Forms.Label] -and -not $c.AutoSize) {
                try {
                    $m = [System.Windows.Forms.TextRenderer]::MeasureText($c.Text, $c.Font, (New-Object System.Drawing.Size([int]([Math]::Max(50, $c.Width)), 2000)), [System.Windows.Forms.TextFormatFlags]::WordBreak)
                    if ($m.Height -gt $c.Height + 2) {
                        $flags += ('文字被截断(需要高 ' + $m.Height + ', 实际 ' + $c.Height + ')')
                    }
                } catch {}
            }
            if ($c -is [System.Windows.Forms.Button] -or $c -is [System.Windows.Forms.ComboBox] -or $c -is [System.Windows.Forms.TextBox]) {
                if ($b.Width -lt 40) { $flags += ('控件过窄(' + $b.Width + ')') }
            }
            if ($flags.Count -gt 0) {
                $out += ($childPath + ' : ' + ($flags -join ' ; '))
            }
            if ($c.HasChildren) { $stack.Push(@{ C = $c; Path = $childPath }) }
        }
    }
    return $out
}

function Run-LayoutAudit {
    $script:SelfTestMode = $true
    Build-UI
    # 必须先显示窗口，TabControl/分割容器内部才会真正布局
    try { $script:Form.Show(); $script:Form.CreateControl() | Out-Null; [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 400 } catch {}
    $log = @()
    foreach ($sz in @(@(1120, 700), @(1400, 900), @(1600, 960), @(1000, 640), @(1280, 760))) {
        try {
            $script:Form.ClientSize = New-Object System.Drawing.Size($sz[0], $sz[1])
            Arrange-UI
            $script:Form.PerformLayout()
            [System.Windows.Forms.Application]::DoEvents()
            Start-Sleep -Milliseconds 300
            $log += ('===== 窗口 ' + $sz[0] + 'x' + $sz[1] + ' =====')
            $issues = @(Test-ControlLayout)
            if ($issues.Count -eq 0) { $log += '  OK: 无溢出/文字截断/过窄控件' }
            else { foreach ($i in $issues) { $log += ('  ! ' + $i) } }
        } catch {
            $log += ('  审计异常: ' + $_.Exception.Message)
        }
    }
    try { $script:Form.Hide(); $script:Form.Dispose() } catch {}
    $lf = Join-Path $script:AppDir 'layout_audit.log'
    try { [IO.File]::WriteAllLines($lf, $log, (New-Object Text.UTF8Encoding($false))) } catch {}
    Write-Output ('布局审计完成，问题行数: ' + @($log | Where-Object { $_ -like '  !*' }).Count)
}

function Show-ModDetailDialog($item) {
    $meta = $item.Tag.Meta
    $note = [string]$item.Tag.Note
    $f = New-Object System.Windows.Forms.Form
    $f.Text = 'mod 详情'
    $f.Width = 560; $f.Height = 640
    $f.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $f.TopMost = $true
    $f.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $f.MaximizeBox = $false; $f.MinimizeBox = $false
    $f.BackColor = $script:C_BG
    $f.ForeColor = $script:C_FG
    $f.Font = New-ZzzFont (9)

    $pic = New-Object System.Windows.Forms.PictureBox
    $pic.Left = 10; $pic.Top = 10; $pic.Width = 524; $pic.Height = 240
    $pic.SizeMode = [System.Windows.Forms.PictureBoxSizeMode]::Zoom
    $pic.BackColor = [System.Drawing.Color]::FromArgb(22, 22, 30)
    $pic.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $iconPath = Get-ModIconPath $meta $item.Tag.Dir.FullName
    if ($iconPath) { try { $pic.Image = [System.Drawing.Image]::FromFile($iconPath) } catch {} }

    $lblName = New-Object System.Windows.Forms.Label
    $lblName.Left = 14; $lblName.Top = 258; $lblName.Width = 520; $lblName.Height = 30
    $lblName.AutoSize = $false
    $lblName.Font = New-ZzzFont (11.5) -Heavy
    if ($note) { $lblName.Text = '⚠ ' + $item.Text; $lblName.ForeColor = [System.Drawing.Color]::FromArgb(255, 92, 92) }
    else { $lblName.Text = $item.Text; $lblName.ForeColor = $script:C_FG }

    $extra = ''
    if ($meta.likes) { $extra += ' · ♥ ' + [string]$meta.likes }
    if ($meta.r18) { $extra += ' · 🔞 18+' }
    if ($meta.installedAt) { $extra += ' · 安装于 ' + [string]$meta.installedAt }
    $lblInfo = New-Object System.Windows.Forms.Label
    $lblInfo.Left = 14; $lblInfo.Top = 290; $lblInfo.Width = 520; $lblInfo.Height = 36
    $lblInfo.AutoSize = $false
    $lblInfo.Text = ('作者：{0}      来源：{1}      分类：{2}{3}' -f [string]$meta.author, [string]$meta.source, [string]$meta.category, $extra)
    $lblInfo.ForeColor = $script:C_DIM

    $lblNote = New-Object System.Windows.Forms.Label
    $lblNote.Left = 14; $lblNote.Top = 330; $lblNote.Width = 520; $lblNote.Height = 24
    $lblNote.AutoSize = $false
    if ($note) { $lblNote.Text = '冲突/问题：' + $note; $lblNote.ForeColor = [System.Drawing.Color]::FromArgb(255, 92, 92) }
    else { $lblNote.Text = '状态：正常'; $lblNote.ForeColor = [System.Drawing.Color]::FromArgb(120, 190, 120) }

    $txtDesc = New-Object System.Windows.Forms.TextBox
    $txtDesc.Left = 14; $txtDesc.Top = 358; $txtDesc.Width = 520; $txtDesc.Height = 180
    $txtDesc.Multiline = $true
    $txtDesc.ReadOnly = $true
    $txtDesc.ScrollBars = [System.Windows.Forms.ScrollBars]::Vertical
    $txtDesc.BackColor = $script:C_INPUT
    $txtDesc.ForeColor = $script:C_FG
    $txtDesc.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $txtDesc.Text = if ($meta.desc) { [string]$meta.desc } else { '（无说明）' }

    $btnSrc = New-FlatButton '打开来源'
    $btnSrc.Left = 14; $btnSrc.Top = 548; $btnSrc.Width = 100
    if (-not $meta.url) { $btnSrc.Enabled = $false }
    $btnDir = New-FlatButton '打开目录'
    $btnDir.Left = 128; $btnDir.Top = 548; $btnDir.Width = 110
    $btnEdit = New-FlatButton '编辑信息'
    $btnEdit.Left = 252; $btnEdit.Top = 548; $btnEdit.Width = 100
    $btnClose = New-FlatButton '关闭'
    $btnClose.Left = 424; $btnClose.Top = 548; $btnClose.Width = 100

    foreach ($c in @($pic, $lblName, $lblInfo, $lblNote, $txtDesc, $btnSrc, $btnDir, $btnEdit, $btnClose)) { $f.Controls.Add($c) }
    $f.AcceptButton = $btnClose
    $f.CancelButton = $btnClose
    $btnClose.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $btnSrc.Add_Click({ Open-UrlOrNothing $meta.url })
    $btnDir.Add_Click({ try { Open-FolderPath $item.Tag.Dir.FullName } catch { Write-Log ('详情打开文件夹异常: ' + $_.Exception.ToString()) } })
    $btnEdit.Add_Click({
        try { $f.Close(); Show-EditDialog $item } catch { Write-Log ('详情编辑异常: ' + $_.Exception.ToString()) }
    })
    $f.Add_FormClosed({ try { if ($pic.Image) { $pic.Image.Dispose() } } catch {} })
    Scale-ZzzDialog $f
    $f.ShowDialog($script:Form) | Out-Null
}

function Build-UI {
    $script:Form = New-Object System.Windows.Forms.Form
    $script:Form.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::None
    $script:Form.Text = '绝区零 MOD 管理器'
    # 按所选适配档位打开；屏幕放不下时按工作区自动收，居中显示
    $wa = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    $wantW = [int]$script:WindowProfileInfo.Width
    $wantH = [int]$script:WindowProfileInfo.Height
    $winW = [Math]::Min($wantW, [Math]::Max(960, $wa.Width - 40))
    $winH = [Math]::Min($wantH, [Math]::Max(600, $wa.Height - 40))
    $script:Form.Width = $winW
    $script:Form.Height = $winH
    $minW = [Math]::Min(1000, $winW)
    $minH = [Math]::Min(640, $winH)
    $script:Form.MinimumSize = New-Object System.Drawing.Size($minW, $minH)
    $script:Form.BackColor = $script:C_BG
    # 窗口边框已去掉（原来是 3px 半透明黄玻璃边，现在整窗就是背景，不再描边）
    $script:EdgeStrips = @()
    $script:Form.ForeColor = $script:C_FG
    $script:Form.Font = New-ZzzFont (9)
    $script:Form.StartPosition = [System.Windows.Forms.FormStartPosition]::Manual
    $locX = $wa.Left + [int](($wa.Width - $winW) / 2)
    $locY = $wa.Top + [int](($wa.Height - $winH) / 2)
    $script:Form.Location = New-Object System.Drawing.Point($locX, $locY)
    # 开场视频就盖这一块：把窗口几何报给开场线程，它按这个矩形开窗（不是全屏）
    try {
        if ('ZzzVideoIntro' -as [type]) {
            $ib = New-Object System.Drawing.Rectangle($locX, $locY, $winW, $winH)
            [ZzzVideoIntro]::SetTarget($ib)
        }
    } catch {}
    $script:Form.TopMost = [bool]$script:Settings.alwaysOnTop
    # 任务栏身份：界面进程其实是 powershell.exe，不设这个任务栏就只会显示 PowerShell 的图标。
    # 这里和「开始菜单\绝区零MOD管理器.lnk」里的 System.AppUserModel.ID 保持一致，任务栏才认我们自己的 ico
    try {
        if (-not ('ZzzAppIdNative' -as [type])) {
            Add-Type -TypeDefinition 'using System; using System.Runtime.InteropServices; public static class ZzzAppIdNative { [DllImport("shell32.dll", CharSet=CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string id); }'
        }
        [void][ZzzAppIdNative]::SetCurrentProcessExplicitAppUserModelID('ZZZModManager.Desktop')
    } catch { Write-Log ('设置 AppUserModelID 失败: ' + $_.Exception.Message) }
    # 图标：优先用自绘的「CRT 电视 + 管 + ZZZ」ico（任务栏、Alt-Tab 都跟着变）
    $icoFile = Join-Path $script:AppDir 'zzz_mod_manager.ico'
    try {
        if (Test-Path -LiteralPath $icoFile) { $script:Form.Icon = New-Object System.Drawing.Icon($icoFile, 64, 64) }
        else { $script:Form.Icon = New-AppIcon 32 }
    } catch {
        try { $script:Form.Icon = New-AppIcon 32 } catch {}
    }

    # ---- 页面容器（必须先加 Fill，再加各 Top 栏，否则会被顶栏压住 / 盖掉切换条）----
    # 实测：WS_EX_COMPOSITED 会让滚动翻页更贵（52ms/步 vs 10ms），只在需要核对合成效果时用 ZZZ_COMP=1 打开
    if (('ZzzComposited' -as [type]) -and $env:ZZZ_COMP -eq '1') { $script:PageHost = New-Object ZzzComposited } else { $script:PageHost = New-Object System.Windows.Forms.Panel }
    $script:PageHost.Dock = [System.Windows.Forms.DockStyle]::None
    $script:PageHost.BackColor = $script:C_BG
    $script:Form.Controls.Add($script:PageHost)

    # 板块切换条（绝区零风格：黑底斜纹 + 底部黄线，选中为黄块）
    if ('ZzzBar' -as [type]) {
        $script:TabBar = New-Object ZzzBar
        $script:TabBar.AccentBottom = $true
        $script:TabBar.HatchAlpha = 6
        $script:TabBar.BackColor = $script:C_BG
    } else {
        $script:TabBar = New-Object System.Windows.Forms.Panel
        $script:TabBar.BackColor = $script:C_PANEL
    }
    $script:TabBar.Dock = [System.Windows.Forms.DockStyle]::None
    $script:TabBar.Height = 46
    $script:Form.Controls.Add($script:TabBar)

    # ---- 底部状态栏 ----
    $strip = New-Object System.Windows.Forms.StatusStrip
    $strip.BackColor = $script:C_PANEL
    # 状态栏也是 ToolStrip（自己擦背景），换成同款玻璃渲染器，底部那条才不是死黑
    if ('ZzzStripRenderer' -as [type]) {
        try {
            $stripRnd = New-Object ZzzStripRenderer
            $stripRnd.Alpha = -1
            $strip.Renderer = $stripRnd
            $script:StripRenderer = $stripRnd
        } catch {}
    }
    $strip.SizingGrip = $false
    $strip.Dock = [System.Windows.Forms.DockStyle]::None
    $script:StatusStrip = $strip
    $strip.AutoSize = $false
    $strip.Height = 26
    $strip.Padding = New-Object System.Windows.Forms.Padding(12, 0, 12, 0)
    $strip.Font = New-ZzzFont (8.5)
    $script:StatusLabel = New-Object System.Windows.Forms.ToolStripStatusLabel
    $script:StatusLabel.Text = '已启用 0 / 0 个 mod'
    $script:StatusLabel.ForeColor = [System.Drawing.Color]::FromArgb(214, 216, 222)
    $script:StatusLabel.Spring = $true
    $script:StatusLabel.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
    $script:HintLabel = New-Object System.Windows.Forms.ToolStripStatusLabel
    $script:HintLabel.Text = '热键 Ctrl+F12 显示/隐藏  ·  改动后请在游戏内按 F10 重新加载'
    $script:HintLabel.ForeColor = $script:C_DIM
    $script:HintLabel.Spring = $true
    $script:HintLabel.TextAlign = [System.Drawing.ContentAlignment]::MiddleRight
    $strip.Items.Add($script:StatusLabel) | Out-Null
    $strip.Items.Add($script:HintLabel) | Out-Null
    $script:Form.Controls.Add($strip)

    # ---- 顶部：下载栏 ----
    if ('ZzzBar' -as [type]) {
        $script:TopBar = New-Object ZzzBar
        $script:TopBar.HatchAlpha = 5
        $script:TopBar.BackColor = $script:C_BG
    } else {
        $script:TopBar = New-Object System.Windows.Forms.Panel
        $script:TopBar.BackColor = $script:C_PANEL
    }
    $script:TopBar.Dock = [System.Windows.Forms.DockStyle]::None
    $script:TopBar.Height = 48
    $lblUrl = New-Object System.Windows.Forms.Label
    $lblUrl.Text = 'GameBanana 链接 / 编号'
    $lblUrl.Left = 14; $lblUrl.Top = 16; $lblUrl.AutoSize = $true
    $lblUrl.BackColor = [System.Drawing.Color]::Transparent
    $lblUrl.ForeColor = $script:C_DIM
    $lblUrl.Font = New-ZzzFont (9)
    $script:UrlBox = New-Object System.Windows.Forms.TextBox
    $script:UrlBox.Left = 158; $script:UrlBox.Top = 13; $script:UrlBox.Width = 560
    $script:UrlBox.Anchor = [System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Left
    $script:UrlBox.BackColor = $script:C_INPUT
    $script:UrlBox.ForeColor = $script:C_FG
    $script:UrlBox.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $script:UrlBox.Font = New-ZzzFont (9.5)
    $script:BtnDl = New-FlatButton '下载并安装' 112 -Primary
    $script:BtnDl.Left = 745; $script:BtnDl.Top = 9; $script:BtnDl.Width = 112
    $script:BtnDl.Anchor = [System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Right

    $script:TopBar.Controls.Add($lblUrl); $script:TopBar.Controls.Add($script:UrlBox); $script:TopBar.Controls.Add($script:BtnDl)
    $script:Form.Controls.Add($script:TopBar)

    # ---- 工具栏（分组 + 分隔线，按钮宽度按文字实测，杜绝挤压截断）----
    # 以前这块是实心 FlowLayoutPanel（黑条），现在换成玻璃 FlowLayoutPanel：
    # 贴的是窗口背后真实的模糊桌面，按钮圆角外也走同一张图，没有黑边
    if ('ZzzGlassFlow' -as [type]) {
        $toolBar = New-Object ZzzGlassFlow
    } else {
        $toolBar = New-Object System.Windows.Forms.FlowLayoutPanel
    }
    $toolBar.Dock = [System.Windows.Forms.DockStyle]::None
    $script:ToolBar = $toolBar
    $toolBar.Height = 48
    $toolBar.BackColor = $script:C_PANEL
    $toolBar.Padding = New-Object System.Windows.Forms.Padding(12, 9, 12, 9)
    $toolBar.WrapContents = $false
    $toolBar.AutoSize = $false
    $toolBar.FlowDirection = [System.Windows.Forms.FlowDirection]::LeftToRight
    $btnAllOn = New-FlatButton '全部启用'
    $btnAllOff = New-FlatButton '全部禁用'
    $btnRefresh = New-FlatButton '刷新列表'
    $btnImport = New-FlatButton '导入压缩包'
    $btnOpen = New-FlatButton 'Mods 文件夹' 110
    $btnBrowse = New-FlatButton '浏览社区'
    $btnInstalled = New-FlatButton '已安装 Mod'
    $btnLaunch = New-FlatButton '启动游戏'
    $btnHotkey = New-FlatButton '热键设置'
    $btnSettings = New-FlatButton '设置' 70
    $btnBg = New-FlatButton '更换背景' 96
    $btnXxmi = New-FlatButton '一键装 XXMI' 130
    $script:BtnXxmi = $btnXxmi
    $btnXxmi.Add_Click({ Show-XxmiSetupDialog })
    try {
        $tipXxmi = New-Object System.Windows.Forms.ToolTip
        $tipXxmi.SetToolTip($btnXxmi, '一键下载并安装 XXMI Launcher，再引导装 ZZMI 插件（绝区零 mod 必备）')
        $script:XxmiTip = $tipXxmi
    } catch {}
    $toolGroups = @(
        @($btnAllOn, $btnAllOff),
        @($btnRefresh, $btnImport),
        @($btnOpen),
        @($btnXxmi),
        @($btnLaunch, $btnHotkey, $btnSettings, $btnBg)
    )
    $gi = 0
    foreach ($grp in $toolGroups) {
        if ($gi -gt 0) { $toolBar.Controls.Add((New-ToolSeparator)) }
        $bi = 0
        foreach ($b in $grp) {
            $gap = if ($bi -lt ($grp.Count - 1)) { 8 } else { 0 }
            $b.Margin = New-Object System.Windows.Forms.Padding(0, 0, $gap, 0)
            $toolBar.Controls.Add($b)
            $bi++
        }
        $gi++
    }
    $script:Form.Controls.Add($toolBar)
    # XXMI 部署按钮状态：已装（含 ZZMI 插件）就自动变灰
    Update-XxmiButton
    try { $script:Form.Add_Activated({ try { Update-XxmiButton } catch {} }) } catch {}
    # ---- 右上角个人档案胶囊（游戏头像 / 昵称 / 等级 / 电量 / 丁尼 / 菲林）----
    if ('ZzzProfile' -as [type]) {
        Load-Profile
        $script:ProfileChip = New-Object ZzzProfile
        $script:ProfileChip.Width = 396
        $script:ProfileChip.Height = 40
        $script:ProfileChip.BackColor = $script:C_PANEL
        $script:ProfileChip.Add_Click({ Show-ProfileDialog })
        try {
            $tip = New-Object System.Windows.Forms.ToolTip
            $tip.SetToolTip($script:ProfileChip, '个人档案：点头像/等级区域编辑昵称、等级、电量、丁尼、菲林')
            $script:ProfileTip = $tip
        } catch {}
        $script:Form.Controls.Add($script:ProfileChip)
        $script:ProfileTimer = New-Object System.Windows.Forms.Timer
        $script:ProfileTimer.Interval = 30000
        $script:ProfileTimer.Add_Tick({ Update-ProfileChip })
        $script:ProfileTimer.Start()
        Update-ProfileChip
    }
    # 工具栏下方原来有一条 2px 黄色装饰条，横贯整窗太扎眼，这里不再创建
    # （布局里对 $script:AccentStripe 的判断是 null 安全的）
    $script:AccentStripe = $null

    # ---- 主体：左右分栏 ----
    $split = New-Object System.Windows.Forms.SplitContainer
    $split.Width = 1120
    $split.Height = 580
    $split.Dock = [System.Windows.Forms.DockStyle]::Fill
    $split.Orientation = [System.Windows.Forms.Orientation]::Vertical
    $split.SplitterWidth = 4
    $split.BackColor = $script:C_BG
    $split.FixedPanel = [System.Windows.Forms.FixedPanel]::Panel2
    $split.SplitterDistance = 690
    $split.Panel1MinSize = 100
    $split.Panel2MinSize = 300
    $script:Split = $split
    $split.Panel1.BackColor = $script:C_BG
    $split.Panel2.BackColor = $script:C_PANEL

    # 左侧：mod 列表（ZzzListView = ListView + 原生双缓冲 + 屏蔽背景擦除，专治勾选时整片闪白）
    $script:ListView = New-Object ZzzListView
    $script:ListView.Dock = [System.Windows.Forms.DockStyle]::Fill
    $script:ListView.View = [System.Windows.Forms.View]::Details
    $script:ListView.CheckBoxes = $true
    $script:ListView.FullRowSelect = $true
    $script:ListView.HideSelection = $false
    $script:ListView.MultiSelect = $true
    $script:ListView.BorderStyle = [System.Windows.Forms.BorderStyle]::None
    $script:ListView.BackColor = [System.Drawing.Color]::FromArgb(20, 22, 27)
    $script:ListView.ForeColor = $script:C_FG
    $script:ListView.Font = New-ZzzFont (9.5)
    $script:ListView.ShowItemToolTips = $true
    $script:ListView.OwnerDraw = $true
    $script:ListView.Columns.Add('名称', 200) | Out-Null
    $script:ListView.Columns.Add('作者', 110) | Out-Null
    $script:ListView.Columns.Add('来源', 80) | Out-Null
    $script:ListView.Columns.Add('状态', 60) | Out-Null
    $script:ListView.Columns.Add('备注', 200) | Out-Null
    $script:ListCols = @(200, 110, 80, 60, 200)
    $script:ListRowWidth = 850
    $split.Panel1.Controls.Add($script:ListView)
    # 立即创建窗口句柄，否则首次显示时原生控件会重置 Checked 状态并误触发事件
    try { $script:ListView.CreateControl() | Out-Null } catch {}
    # 原生列表控件自绘时最容易闪，必须打开系统级双缓冲（LVS_EX_DOUBLEBUFFER）：
    # 只设 .NET 的 DoubleBuffered 对 ListView 无效，行一变依旧会"擦背景—逐行重画"分两帧上屏。
    # 注意：这个扩展样式挂在窗口句柄上，句柄一旦重建就丢了，所以放进函数，由 HandleCreated 反复补设。
    $script:SetListDoubleBuffer = {
        try {
            $lv = $script:ListView
            if (-not $lv -or -not $lv.IsHandleCreated) { return }
            $LVM_SETEXTENDEDLISTVIEWSTYLE = 0x1036
            $LVM_GETEXTENDEDLISTVIEWSTYLE = 0x1037
            $LVS_EX_DOUBLEBUFFER = 0x00010000
            [ZzzWin32]::SendMessage($lv.Handle, $LVM_SETEXTENDEDLISTVIEWSTYLE, [IntPtr]$LVS_EX_DOUBLEBUFFER, [IntPtr]$LVS_EX_DOUBLEBUFFER) | Out-Null
            $cur = [ZzzWin32]::SendMessage($lv.Handle, $LVM_GETEXTENDEDLISTVIEWSTYLE, [IntPtr]0, [IntPtr]0).ToInt64()
            Write-Log ('列表双缓冲 exStyle=0x{0:X} doublebuffer={1}' -f $cur, (($cur -band $LVS_EX_DOUBLEBUFFER) -ne 0))
        } catch { Write-Log ('开启列表双缓冲失败: ' + $_.Exception.Message) }
    }
    & $script:SetListDoubleBuffer
    $script:ListView.Add_HandleCreated({ try { & $script:SetListDoubleBuffer } catch {} })
    # 自绘 ListView 的每一项是直接画在窗口 DC 上的，LVS_EX_DOUBLEBUFFER 对"逐项重画"覆盖不到，
    # 行状态一变仍能拍到"擦掉一大片、只补回一两行"的中间帧。
    # 注意：给顶层窗体加 WS_EX_COMPOSITED 实测会把自绘列表画残（表头错位、行丢失、右栏发黑），已放弃。
    # 列宽铺满：最后一列吃掉剩余宽度，否则表头右侧/空白区会露出系统白底
    $script:FitListCols = {
        try {
            $lv = $script:ListView
            if (-not $lv -or $lv.Columns.Count -lt 5) { return }
            # 预留垂直滚动条的宽度：否则列宽总和超过客户区，会冒出横向滚动条
            # （横向一滚，勾选框的绘制位置和点击判定就对不上）
            $w = [int]$lv.ClientSize.Width - [int][System.Windows.Forms.SystemInformation]::VerticalScrollBarWidth - 2
            if ($w -lt (Z 380)) { return }
            $c0 = [int]([Math]::Max((Z 170), $w * 0.40))
            $c1 = [int]([Math]::Max((Z 78), $w * 0.14))
            $c2 = [int]([Math]::Max((Z 56), $w * 0.09))
            $c3 = Z 60
            $c4 = [Math]::Max((Z 90), $w - $c0 - $c1 - $c2 - $c3)
            $lv.Columns[0].Width = $c0
            $lv.Columns[1].Width = $c1
            $lv.Columns[2].Width = $c2
            $lv.Columns[3].Width = $c3
            $lv.Columns[4].Width = $c4
            # 行绘制在 C# 里一次画完整行，列宽必须同步给它（否则文字会串格）
            $script:ListCols = @([int]$lv.Columns[0].Width, [int]$lv.Columns[1].Width, [int]$lv.Columns[2].Width, [int]$lv.Columns[3].Width, [int]$lv.Columns[4].Width)
            $script:ListRowWidth = [int]($lv.Columns[0].Width + $lv.Columns[1].Width + $lv.Columns[2].Width + $lv.Columns[3].Width + $lv.Columns[4].Width)
        } catch {}
    }
    $script:ListView.Add_Resize($script:FitListCols)
    # 双缓冲：自绘列表必须开，否则滚动/切换会闪
    try {
        $pi = $script:ListView.GetType().GetProperty('DoubleBuffered', [System.Reflection.BindingFlags]'Instance,NonPublic')
        if ($pi) { $pi.SetValue($script:ListView, $true, $null) }
    } catch {}
    # 自绘列表：深色表头 + 斑马纹 + 自定义勾选框，和整体皮肤统一
    # 所有 GDI 对象只建一次：以前每个单元格都 new Brush/Pen/Font，翻一屏要上千次，滚动/切页就卡
    if (-not $script:DrawCache) {
        $script:DrawCache = @{
            RowEven = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(20, 22, 27))
            RowOdd  = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(24, 26, 32))
            RowSel  = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(44, 48, 59))
            Sep     = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(32, 35, 42), 1)
            HeadBg  = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(30, 33, 41))
            HeadSep = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(52, 56, 66), 1)
            AccentB = New-Object System.Drawing.SolidBrush($script:C_ACCENT)
            CheckP  = New-Object System.Drawing.Pen($script:C_INK, 2)
            BoxP    = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(90, 95, 105), 1)
            Bold9   = New-ZzzFont (9) -Heavy
        }
    }

    $script:ListView.Add_DrawColumnHeader({
        $g = $_.Graphics
        $b = $_.Bounds
        $dc = $script:DrawCache
        $g.FillRectangle($dc.HeadBg, $b)
        $g.DrawLine($dc.HeadSep, $b.Left, $b.Top, $b.Left, $b.Bottom)
        $g.DrawLine($dc.HeadSep, $b.Left, $b.Bottom - 1, $b.Right, $b.Bottom - 1)
        $r = New-Object System.Drawing.Rectangle(($b.X + (Z 12)), $b.Y, ($b.Width - (Z 18)), $b.Height)
        [System.Windows.Forms.TextRenderer]::DrawText($g, $_.Header.Text, $script:ListView.Font, $r,
            [System.Drawing.Color]::FromArgb(158, 163, 173),
            ([System.Windows.Forms.TextFormatFlags]::VerticalCenter -bor [System.Windows.Forms.TextFormatFlags]::EndEllipsis -bor [System.Windows.Forms.TextFormatFlags]::NoPrefix))
    })
    # 整行一次画完：以前每格都回调一次脚本（一屏 85 个单元格 ≈ 260ms），现在一次 C# 调用
    $script:ListView.Add_DrawItem({
        $script:PaintCount = [int]$script:PaintCount + 1
        $e = $_
        $e.DrawDefault = $false
        try {
            if (-not $script:ListCols) { return }
            $it = $e.Item
            $texts = New-Object 'string[]' 5
            $texts[0] = [string]$it.Text
            $subs = $it.SubItems
            for ($ci = 1; $ci -lt 5; $ci++) {
                if ($ci -lt $subs.Count) { $texts[$ci] = [string]$subs[$ci].Text } else { $texts[$ci] = '' }
            }
            $img = $null
            try {
                if ($script:ImageList -and $it.ImageIndex -ge 0 -and $it.ImageIndex -lt $script:ImageList.Images.Count) { $img = $script:ImageList.Images[$it.ImageIndex] }
            } catch {}
            $note = $false
            try { $note = [bool]$it.Tag.Note } catch {}
            $fg = $it.ForeColor
            if ($it.Selected -and -not $note) { $fg = $script:C_FG }
            $b = $e.Bounds
            if ($b.Width -lt $script:ListRowWidth) { $b = New-Object System.Drawing.Rectangle($b.X, $b.Y, $script:ListRowWidth, $b.Height) }
            $dc = $script:DrawCache
            [ZzzRowPainter]::PaintRow($e.Graphics, $b, $texts, $script:ListCols, [double]$script:UiScale, [bool]$it.Checked, [bool]$it.Selected, [int]$it.Index, $img, $script:ListView.Font, $dc.Bold9, $fg, $script:C_ACCENT, $script:C_INK, $note)
        } catch {}
    })
    # 行已经画完，子项回调只负责“告诉系统别再画”，否则会和自绘内容叠影
    $script:ListView.Add_DrawSubItem({ $_.DrawDefault = $false })

    # 右侧：信息面板
    $script:InfoPanel = New-Object System.Windows.Forms.Panel
    $script:InfoPanel.Dock = [System.Windows.Forms.DockStyle]::Fill
    $script:InfoPanel.BackColor = $script:C_BG

    # 底部按钮行
    $btnPanel = New-Object System.Windows.Forms.Panel
    $btnPanel.Dock = [System.Windows.Forms.DockStyle]::Bottom
    $btnPanel.Height = 38
    $btnPanel.BackColor = $script:C_BG
    $btnInfoSrc = New-FlatButton '打开来源'
    $btnInfoSrc.Left = 6; $btnInfoSrc.Top = 5; $btnInfoSrc.Width = 82
    $btnInfoDir = New-FlatButton '打开目录'
    $btnInfoDir.Left = 94; $btnInfoDir.Top = 5; $btnInfoDir.Width = 96
    $btnInfoEdit = New-FlatButton '编辑信息'
    $btnInfoEdit.Left = 196; $btnInfoEdit.Top = 5; $btnInfoEdit.Width = 82
    $btnInfoDel = New-FlatButton '卸载备份'
    $btnInfoDel.Left = 284; $btnInfoDel.Top = 5; $btnInfoDel.Width = 96
    $script:InfoBtnRow = @($btnInfoSrc, $btnInfoDir, $btnInfoEdit, $btnInfoDel)
    foreach ($c in @($btnInfoSrc, $btnInfoDir, $btnInfoEdit, $btnInfoDel)) { $btnPanel.Controls.Add($c) }
    $script:InfoPanel.Controls.Add($btnPanel)
    $script:InfoBtnPanel = $btnPanel
    # 按钮按面板实际宽度等分（用面板自身 Resize，最可靠）
    $script:FitInfoBtns = {
        try {
            $p = $script:InfoBtnPanel
            $row = $script:InfoBtnRow
            if (-not $p -or -not $row -or $row.Count -eq 0) { return }
            $w = [int]$p.ClientSize.Width
            $n = $row.Count
            $gap = Z 6
            $bw = [Math]::Max((Z 52), [int](($w - $gap * ($n + 1)) / $n))
            for ($i = 0; $i -lt $n; $i++) {
                try { $row[$i].Left = $gap + $i * ($bw + $gap); $row[$i].Width = $bw } catch {}
            }
        } catch {}
    }
    $btnPanel.Add_Resize($script:FitInfoBtns)

    $script:PreviewBox = New-Object System.Windows.Forms.PictureBox
    $script:PreviewBox.Left = 10; $script:PreviewBox.Top = 10
    $script:PreviewBox.Width = 300; $script:PreviewBox.Height = 170
    $script:PreviewBox.Anchor = [System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Left
    $script:PreviewBox.SizeMode = [System.Windows.Forms.PictureBoxSizeMode]::Zoom
    $script:PreviewBox.BackColor = $script:C_BG
    $script:PreviewBox.BorderStyle = [System.Windows.Forms.BorderStyle]::None
    $script:InfoName = New-Object System.Windows.Forms.Label
    $script:InfoName.Left = 10; $script:InfoName.Top = 188
    $script:InfoName.AutoSize = $false; $script:InfoName.Width = 300; $script:InfoName.Height = 36
    $script:InfoName.Anchor = [System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Left
    $script:InfoName.Font = New-ZzzFont (11) -Heavy
    $script:InfoName.ForeColor = $script:C_FG
    $script:InfoAuthor = New-Object System.Windows.Forms.Label
    $script:InfoAuthor.Left = 10; $script:InfoAuthor.Top = 228
    $script:InfoAuthor.AutoSize = $true
    $script:InfoAuthor.ForeColor = $script:C_DIM
    $script:InfoAuthorLink = New-Object System.Windows.Forms.LinkLabel
    $script:InfoAuthorLink.Left = 10; $script:InfoAuthorLink.Top = 248
    $script:InfoAuthorLink.AutoSize = $true
    $script:InfoAuthorLink.LinkColor = [System.Drawing.Color]::FromArgb(109, 179, 242)
    $script:InfoAuthorLink.ActiveLinkColor = [System.Drawing.Color]::FromArgb(109, 179, 242)
    $script:InfoSource = New-Object System.Windows.Forms.LinkLabel
    $script:InfoSource.Left = 10; $script:InfoSource.Top = 270
    $script:InfoSource.AutoSize = $false; $script:InfoSource.Width = 300; $script:InfoSource.Height = 20
    $script:InfoSource.Anchor = [System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Left
    $script:InfoSource.LinkColor = [System.Drawing.Color]::FromArgb(109, 179, 242)
    $script:InfoSource.ActiveLinkColor = [System.Drawing.Color]::FromArgb(109, 179, 242)
    $script:InfoCat = New-Object System.Windows.Forms.Label
    $script:InfoCat.Left = 10; $script:InfoCat.Top = 294
    $script:InfoCat.AutoSize = $false; $script:InfoCat.Width = 300; $script:InfoCat.Height = 18
    $script:InfoCat.Anchor = [System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Left
    $script:InfoCat.ForeColor = $script:C_DIM
    $script:InfoDesc = New-Object System.Windows.Forms.TextBox
    $script:InfoDesc.Left = 10; $script:InfoDesc.Top = 316
    $script:InfoDesc.Width = 300; $script:InfoDesc.Height = 140
    $script:InfoDesc.Anchor = [System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Left
    $script:InfoDesc.Multiline = $true
    $script:InfoDesc.ReadOnly = $true
    $script:InfoDesc.ScrollBars = [System.Windows.Forms.ScrollBars]::None
    $script:InfoDesc.BackColor = $script:C_BG
    $script:InfoDesc.ForeColor = $script:C_FG
    $script:InfoDesc.BorderStyle = [System.Windows.Forms.BorderStyle]::None
    $script:InfoDesc.Font = New-ZzzFont (9)
    foreach ($c in @($script:PreviewBox, $script:InfoName, $script:InfoAuthor, $script:InfoAuthorLink, $script:InfoSource, $script:InfoCat, $script:InfoDesc)) {
        $script:InfoPanel.Controls.Add($c)
    }
    $split.Panel2.Controls.Add($script:InfoPanel)

    # ================= 页面内容 =================
    # 容器（PageHost / TabBar）已在 Build-UI 开头创建并加入窗体，这里只建页面本身

    # ===== 选项卡 1：浏览 GameBanana =====
    $tabBrowse = New-Object System.Windows.Forms.Panel
    $tabBrowse.Dock = [System.Windows.Forms.DockStyle]::None
    $tabBrowse.BackColor = $script:C_BG
    $tabBrowse.Visible = $true

    if (('ZzzFlow' -as [type]) -and $env:ZZZ_NOFLOW -ne '1') { $script:BrowseFlow = New-Object ZzzFlow; try { if ($env:ZZZ_NOSCROLLFX -eq '1') { $script:BrowseFlow.InstantScroll = $true } } catch {} } else { $script:BrowseFlow = New-Object System.Windows.Forms.FlowLayoutPanel }
    $script:BrowseFlow.Dock = [System.Windows.Forms.DockStyle]::Fill
    $script:BrowseFlow.AutoScroll = $true
    $script:BrowseFlow.BackColor = $script:C_BG
    $script:BrowseFlow.Padding = New-Object System.Windows.Forms.Padding(10, 10, 10, 10)
    # 打开双缓冲，窗口缩放时不会留下卡片残影
    try {
        $pi = $script:BrowseFlow.GetType().GetProperty('DoubleBuffered', [System.Reflection.BindingFlags]'Instance,NonPublic')
        if ($pi) { $pi.SetValue($script:BrowseFlow, $true, $null) }
    } catch {}
    $script:BrowseFlow.Add_ClientSizeChanged({ Update-BrowseHeaderWidths })

    $script:BrowseBottom = if ('ZzzGlassPanel' -as [type]) { New-Object ZzzGlassPanel } else { New-Object System.Windows.Forms.Panel }
    $script:BrowseBottom.Dock = [System.Windows.Forms.DockStyle]::Bottom
    $script:BrowseBottom.Height = 46
    $script:BrowseBottom.BackColor = $script:C_PANEL
    $script:BtnMore = New-FlatButton '加载更多 ↓'
    $script:BtnMore.Left = 12; $script:BtnMore.Top = 8; $script:BtnMore.Width = 130
    $script:BrowseStatus = New-Object System.Windows.Forms.Label
    $script:BrowseStatus.Left = 158; $script:BrowseStatus.Top = 14
    $script:BrowseStatus.AutoSize = $true
    $script:BrowseStatus.BackColor = [System.Drawing.Color]::Transparent
    $script:BrowseStatus.ForeColor = $script:C_DIM
    $script:BrowseStatus.Text = '第 1 页'
    $script:BrowseHint = New-Object System.Windows.Forms.Label
    $script:BrowseHint.Top = 14; $script:BrowseHint.Height = 20
    $script:BrowseHint.AutoSize = $true
    $script:BrowseHint.Anchor = [System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Left
    $script:BrowseHint.Left = 700
    $script:BrowseHint.BackColor = [System.Drawing.Color]::Transparent
    $script:BrowseHint.ForeColor = $script:C_DIM
    $script:BrowseHint.Text = '双击卡片打开 GameBanana 页面 · 下载后自动安装并记录来源'
    $script:BrowseBottom.Controls.Add($script:BtnMore)
    $script:BrowseBottom.Controls.Add($script:BrowseStatus)
    $script:BrowseBottom.Controls.Add($script:BrowseHint)

    $browseBar = if ('ZzzGlassPanel' -as [type]) { New-Object ZzzGlassPanel } else { New-Object System.Windows.Forms.Panel }
    $browseBar.Dock = [System.Windows.Forms.DockStyle]::Top
    $browseBar.Height = 42
    $browseBar.BackColor = $script:C_PANEL
    $script:BrowseBar = $browseBar
    $script:SearchBox = New-Object System.Windows.Forms.TextBox
    $script:SearchBox.Left = 12; $script:SearchBox.Top = 8; $script:SearchBox.Width = 230
    $script:SearchBox.BackColor = $script:C_INPUT
    $script:SearchBox.ForeColor = $script:C_FG
    $script:SearchBox.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $script:SearchBox.Font = New-ZzzFont (9.5)
    $btnSearch = New-FlatButton '搜索'
    $btnSearch.Left = 250; $btnSearch.Top = 7; $btnSearch.Width = 60
    $lblSort = New-Object System.Windows.Forms.Label
    $lblSort.Text = '排序'; $lblSort.Left = 326; $lblSort.Top = 13; $lblSort.AutoSize = $false; $lblSort.Width = 30; $lblSort.Height = 24
    $lblSort.BackColor = [System.Drawing.Color]::Transparent
    $lblSort.ForeColor = $script:C_DIM
    $script:SortBox = New-Object System.Windows.Forms.ComboBox
    $script:SortBox.Left = 356; $script:SortBox.Top = 8; $script:SortBox.Width = 150
    $script:SortBox.DropDownStyle = [System.Windows.Forms.ComboBoxStyle]::DropDownList
    $script:SortBox.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $script:SortBox.DrawMode = [System.Windows.Forms.DrawMode]::OwnerDrawFixed
    $script:SortBox.ItemHeight = 22
    $script:SortBox.BackColor = $script:C_INPUT
    $script:SortBox.ForeColor = $script:C_FG
    $script:SortBox.Font = New-ZzzFont (9.5)
    $script:SortBox.Add_DrawItem({
        $g = $_.Graphics
        $i = $_.Index
        if ($i -lt 0 -or $i -ge $this.Items.Count) { return }
        $b = $_.Bounds
        if ($b.Width -le 0) { return }
        $sel = (($_.State -band [System.Windows.Forms.DrawItemState]::Selected) -ne 0)
        $bg = if ($sel) { [System.Drawing.Color]::FromArgb(243, 227, 0) } else { $script:C_INPUT }
        $br = New-Object System.Drawing.SolidBrush($bg)
        $g.FillRectangle($br, $b)
        $br.Dispose()
        $fg = if ($sel) { $script:C_INK } else { $script:C_FG }
        $r = New-Object System.Drawing.Rectangle(($b.X + (Z 20)), $b.Y, ([int]($b.Width - (Z 34))), $b.Height)
        [System.Windows.Forms.TextRenderer]::DrawText($g, [string]$this.Items[$i], $this.Font, $r, $fg,
            ([System.Windows.Forms.TextFormatFlags]::VerticalCenter -bor [System.Windows.Forms.TextFormatFlags]::EndEllipsis -bor [System.Windows.Forms.TextFormatFlags]::NoPrefix))
    })
    $script:SortValues = @('default', 'new', 'dl', 'like')
    $script:SortBox.Items.Add('综合（默认）') | Out-Null
    $script:SortBox.Items.Add('最新上传') | Out-Null
    $script:SortBox.Items.Add('总下载排行') | Out-Null
    $script:SortBox.Items.Add('最受喜爱') | Out-Null
    $script:SortBox.SelectedIndex = 0
    $lblCat = New-Object System.Windows.Forms.Label
    $lblCat.Text = '角色'; $lblCat.Left = 526; $lblCat.Top = 13; $lblCat.AutoSize = $false; $lblCat.Width = 30; $lblCat.Height = 24
    $lblCat.BackColor = [System.Drawing.Color]::Transparent
    $lblCat.ForeColor = $script:C_DIM
    $script:CatBox = New-Object System.Windows.Forms.ComboBox
    $script:CatBox.Left = 588; $script:CatBox.Top = 6; $script:CatBox.Width = 268
    $script:CatBox.DropDownStyle = [System.Windows.Forms.ComboBoxStyle]::DropDownList
    $script:CatBox.DrawMode = [System.Windows.Forms.DrawMode]::OwnerDrawFixed
    $script:CatBox.ItemHeight = 28
    $script:CatBox.MaxDropDownItems = 16
    $script:CatBox.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $script:CatBox.BackColor = $script:C_INPUT
    $script:CatBox.ForeColor = $script:C_FG
    $script:CatBox.Font = New-ZzzFont (9.5)
    $script:CatBox.Items.Add('全部角色') | Out-Null
    $script:CatValues = New-Object System.Collections.ArrayList
    $script:CatValues.Add('*') | Out-Null
    # 这里只放“角色小类”（角色皮肤下的子分类）；大区分类（角色皮肤/用户界面/其他杂项/邦布皮肤）由左侧「mod 分区」负责
    $script:CatDefs = @(
        @('安比 Anby', 'Anby'), @('妮可 Nicole', 'Nicole'), @('猫又 Nekomata', 'Nekomata'), @('珂蕾妲 Koleda', 'Koleda'),
        @('可琳 Corin', 'Corin'), @('丽娜 Rina', 'Rina'), @('艾莲 Ellen', 'Ellen'), @('莱卡恩 Lycaon', 'Lycaon'),
        @('露西 Lucy', 'Lucy'), @('派派 Piper', 'Piper'), @('格莉丝 Grace', 'Grace'), @('简·杜 Jane', 'Jane'),
        @('青衣 Qingyi', 'Qingyi'), @('朱鸢 Zhu Yuan', 'Zhu Yuan'), @('凯撒 Caesar', 'Caesar'), @('柏妮思 Burnice', 'Burnice'),
        @('月城柳 Yanagi', 'Yanagi'), @('悠真 Harumasa', 'Harumasa'), @('星见雅 Miyabi', 'Miyabi'), @('耀嘉音 Astra', 'Astra'),
        @('伊芙琳 Evelyn', 'Evelyn'), @('扳机 Trigger', 'Trigger'), @('波可娜 Pulchra', 'Pulchra'), @('薇薇安 Vivian', 'Vivian'),
        @('仪玄 Yixuan', 'Yixuan'), @('橘福福 Ju Fufu', 'Ju Fufu'), @('卢西娅 Lucia', 'Lucia'), @('爱丽丝·泰姆菲尔德 Alice', 'Alice'),
        @('浮波柚叶 Yuzuha', 'Yuzuha'), @('Sunbringer', 'Sunbringer'), @('Dracaene', 'Dracaene'), @('Eldreda', 'Eldreda'),
        @('Lindverne', 'Lindverne'), @('罗宾 Robin', 'Robin'), @('卡芙卡 Kafka', 'Kafka'), @('Sigrid', 'Sigrid'),
        @('Dialyn', 'Dialyn'), @('Yidhari', 'Yidhari')
    )
    foreach ($catDef in $script:CatDefs) {
        $script:CatBox.Items.Add($catDef[0]) | Out-Null
        $script:CatValues.Add($catDef[1]) | Out-Null
    }
    $script:CatBox.SelectedIndex = 0
    $script:CatBox.DropDownWidth = 300
    # 自绘：人物头像 + 名称
    $script:CatBox.Add_DrawItem({
        try {
        $g = $_.Graphics
        $i = $_.Index
        if ($i -lt 0 -or $i -ge $this.Items.Count) { return }
        $b = $_.Bounds
        if ($b.Width -le 0) { return }
        $sel = (($_.State -band [System.Windows.Forms.DrawItemState]::Selected) -ne 0)
        $bg = if ($sel) { [System.Drawing.Color]::FromArgb(36, 42, 54) } else { $script:C_INPUT }
        $br = New-Object System.Drawing.SolidBrush($bg)
        $g.FillRectangle($br, $b)
        $br.Dispose()
        $fg = if ($sel) { $script:C_ACCENT } else { $script:C_FG }
        $key = ''
        if ($i -lt $script:CatValues.Count) { $key = [string]$script:CatValues[$i] }
        $txt = [string]$this.Items[$i]
        $s = Z 22
        $ix = $b.X + (Z 4)
        $iy = $b.Y + [int](($b.Height - $s) / 2)
        $icon = $null
        $fp = ''
        if ($key -and $key -ne '*') {
            $fp = Get-CharIconFile $key
            if ($fp -and (Test-Path -LiteralPath $fp)) {
                if (-not $script:CharImgCache.ContainsKey($fp)) {
                    $img = $null
                    try { $img = [System.Drawing.Image]::FromFile($fp) } catch { $img = $null }
                    $script:CharImgCache[$fp] = $img
                }
                $icon = $script:CharImgCache[$fp]
            }
        }
        if ($icon) {
            $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
            $g.DrawImage($icon, (New-Object System.Drawing.Rectangle($ix, $iy, $s, $s)))
        } else {
            $bb = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(46, 52, 64))
            $g.FillRectangle($bb, $ix, $iy, $s, $s)
            $bb.Dispose()
            $ch = if ($txt.Length -gt 0) { $txt.Substring(0, 1) } else { '·' }
            $f2 = New-ZzzFont (8.5 * $script:UiScale) -Heavy
            $tb = New-Object System.Drawing.SolidBrush($fg)
            $sf = New-Object System.Drawing.StringFormat
            $sf.Alignment = [System.Drawing.StringAlignment]::Center
            $sf.LineAlignment = [System.Drawing.StringAlignment]::Center
            $rf = New-Object System.Drawing.RectangleF([float]$ix, [float]$iy, [float]$s, [float]$s)
            $g.DrawString($ch, $f2, $tb, $rf, $sf)
            $tb.Dispose(); $f2.Dispose(); $sf.Dispose()
        }
        $tx = $ix + $s + (Z 7)
        $r = New-Object System.Drawing.Rectangle($tx, $b.Y, ([int]($b.Right - $tx - (Z 4))), $b.Height)
        # 粗体 + 轻微前倾（游戏里分类列表的字样）
        [ZzzFont]::DrawSkew($g, $txt, $this.Font, $r, $fg, (Z 7), [System.Drawing.Color]::Empty, 0)
        } catch { Write-Log ('CATDRAW ERR ' + $_.Exception.Message) }
    })

    # 头像下载完成后刷新下拉框（只画一次，不打断浏览）
    $script:CharIconTimer = New-Object System.Windows.Forms.Timer
    $script:CharIconTimer.Interval = 500
    $script:CharIconTimer.Add_Tick({
        if (-not $script:CharIconPs) { return }
        $st = ''
        try { $st = [string]$script:CharIconPs.InvocationStateInfo.State } catch {}
        if (-not $st -or $st -eq 'Running') { return }
        try { $script:CharIconTimer.Stop() } catch {}
        try { $script:CharIconPs.Dispose() } catch {}
        $script:CharIconPs = $null
        $script:CharImgCache.Clear()
        try { if ($script:CatBox) { $script:CatBox.Invalidate() } } catch {}
        $n = 0
        try { $n = @(Get-ChildItem -LiteralPath (Join-Path $script:AppDir 'icons') -Filter 'char-*.png' -ErrorAction SilentlyContinue).Count } catch {}
        Write-Log ('角色头像下载完成: ' + $n + ' 个')
    })
    $script:CharIconTimer.Start()

    foreach ($c in @($script:SearchBox, $btnSearch, $lblSort, $script:SortBox, $lblCat, $script:CatBox)) { $browseBar.Controls.Add($c) }
    $script:SortArrow = New-ComboArrow $script:SortBox $browseBar
    $script:CatArrow = New-ComboArrow $script:CatBox $browseBar
    New-ComboFrame $script:SortBox $browseBar
    New-ComboFrame $script:CatBox $browseBar
    $lblSort.BringToFront()
    $lblCat.BringToFront()

    # ===== 左侧栏：年龄筛选板块 =====
    $browseSplit = New-Object System.Windows.Forms.SplitContainer
    $browseSplit.Width = 1120
    $browseSplit.Height = 560
    $browseSplit.Dock = [System.Windows.Forms.DockStyle]::Fill
    $browseSplit.Orientation = [System.Windows.Forms.Orientation]::Vertical
    $browseSplit.FixedPanel = [System.Windows.Forms.FixedPanel]::Panel1
    $browseSplit.Panel1MinSize = 186
    $browseSplit.SplitterDistance = 196
    $browseSplit.SplitterWidth = 3
    $browseSplit.Panel1.BackColor = $script:C_PANEL
    # SplitterPanel 是系统内置类，换不了类型：用 Paint 补同一张模糊桌面（自动压暗量）
    try {
        if ('ZzzBackdrop' -as [type]) {
            $browseSplit.Panel1.Add_Paint({
                try { [void][ZzzBackdrop]::PaintFor($_.Graphics, $this, $false, -1) } catch {}
            })
        }
    } catch {}
    $browseSplit.Panel2.BackColor = $script:C_BG
    $script:BrowseSplit = $browseSplit

    $script:AgePanel = if ('ZzzGlassPanel' -as [type]) { New-Object ZzzGlassPanel } else { New-Object System.Windows.Forms.Panel }
    $script:AgePanel.Dock = [System.Windows.Forms.DockStyle]::Fill
    $script:AgePanel.BackColor = $script:C_PANEL

    $lblAgeTitle = New-Object System.Windows.Forms.Label
    $lblAgeTitle.Text = '内容分级'
    $lblAgeTitle.Left = 14; $lblAgeTitle.Top = 16; $lblAgeTitle.AutoSize = $true
    $lblAgeTitle.Font = New-ZzzFont (10.5) -Heavy
    $lblAgeTitle.BackColor = [System.Drawing.Color]::Transparent
    $lblAgeTitle.ForeColor = $script:C_ACCENT

    $lblAgeSub = New-Object System.Windows.Forms.Label
    $lblAgeSub.Text = '筛选后自动记住'
    $lblAgeSub.Left = 15; $lblAgeSub.Top = 46; $lblAgeSub.AutoSize = $true
    $lblAgeSub.Font = New-ZzzFont (8)
    $lblAgeSub.BackColor = [System.Drawing.Color]::Transparent
    $lblAgeSub.ForeColor = $script:C_DIM

    # 原生 RadioButton 不支持透明底，放在玻璃上就是一块黑方块（"按键周围的黑边"）：
    # 换成自绘的单选行，底色直接贴背后的模糊桌面
    function New-AgeOption([string]$text, [int]$top) {
        if ('ZzzOption' -as [type]) {
            $o = New-Object ZzzOption
            $o.Left = 8; $o.Top = $top; $o.Width = 172; $o.Height = 27
        } else {
            $o = New-Object System.Windows.Forms.RadioButton
            $o.AutoSize = $true
            $o.BackColor = $script:C_PANEL
            $o.Left = 15; $o.Top = $top + 2
        }
        $o.Text = $text
        $o.ForeColor = $script:C_FG
        return $o
    }

    $script:RbAll = New-AgeOption '全部内容' 66
    $script:RbSfw = New-AgeOption '仅全年龄 (SFW)' 94
    $script:RbR18 = New-AgeOption '仅 18+' 122

    $cf = [string]$script:Settings.contentFilter
    if ($cf -eq 'sfw') { $script:RbSfw.Checked = $true }
    elseif ($cf -eq 'r18') { $script:RbR18.Checked = $true }
    else { $script:RbAll.Checked = $true }

    $script:R18CountLabel = New-Object System.Windows.Forms.Label
    $script:R18CountLabel.Text = '本页 18+：-'
    $script:R18CountLabel.Left = 15; $script:R18CountLabel.Top = 160
    $script:R18CountLabel.AutoSize = $true
    $script:R18CountLabel.Font = New-ZzzFont (8.5)
    $script:R18CountLabel.BackColor = [System.Drawing.Color]::Transparent
    $script:R18CountLabel.ForeColor = $script:C_DIM

    $lblAgeNote = New-Object System.Windows.Forms.Label
    $lblAgeNote.Text = '18+ 卡片带红色角标'
    $lblAgeNote.Left = 15; $lblAgeNote.Top = 182
    $lblAgeNote.AutoSize = $false
    $lblAgeNote.Width = 150; $lblAgeNote.Height = 18
    $lblAgeNote.BackColor = [System.Drawing.Color]::Transparent
    $lblAgeNote.ForeColor = $script:C_DIM
    $lblAgeNote.Font = New-ZzzFont (8)

    # 分隔线
    $script:AgeDivider = New-Object System.Windows.Forms.Panel
    $script:AgeDivider.Left = 14; $script:AgeDivider.Top = 212
    $script:AgeDivider.Width = 150; $script:AgeDivider.Height = 1
    $script:AgeDivider.BackColor = $script:C_LINE

    # mod 分区板块
    $lblZoneTitle = New-Object System.Windows.Forms.Label
    $lblZoneTitle.Text = 'mod 分区'
    $lblZoneTitle.Left = 14; $lblZoneTitle.Top = 226; $lblZoneTitle.AutoSize = $true
    $lblZoneTitle.Font = New-ZzzFont (10.5) -Heavy
    $lblZoneTitle.BackColor = [System.Drawing.Color]::Transparent
    $lblZoneTitle.ForeColor = $script:C_ACCENT

    # mod 分区行：不用 ListBox。ListBox 会整块擦自己的底色，侧栏上就挂出一块比周围深一档、
    # 右边缘还差十几像素的方板（就是那块"多余的遮罩"）。现在行直接画在玻璃面板上，
    # 行、行间空白、面板边缘都是同一张背景，右边也不再留缝。
    $script:RootCatItems = New-Object System.Collections.ArrayList
    $script:RootCatRowTop = 256
    $script:RootCatRowH = 26
    $script:RootCatSel = -1
    $script:RootCatHover = -1
    $script:RootCatFont = New-ZzzFont (9.5) -Heavy

    function global:Get-RootCatIndexAt([int]$py) {
        if ($null -eq $script:RootCatItems) { return -1 }
        if ($py -lt $script:RootCatRowTop) { return -1 }
        $i = [int][Math]::Floor(($py - $script:RootCatRowTop) / $script:RootCatRowH)
        if ($i -lt 0 -or $i -ge $script:RootCatItems.Count) { return -1 }
        return $i
    }

    function global:Get-RootCatRowRect([int]$i) {
        $w = 180
        if ($script:AgePanel) { $w = [int]$script:AgePanel.ClientSize.Width }
        $ww = [Math]::Max((Z 80), $w - (Z 12))
        return (New-Object System.Drawing.Rectangle((Z 6), ($script:RootCatRowTop + $i * $script:RootCatRowH), $ww, $script:RootCatRowH))
    }

    function global:Select-RootCat([int]$idx) {
        if ($null -eq $script:RootCatItems) { return }
        if ($idx -lt 0 -or $idx -ge $script:RootCatItems.Count) { return }
        $changed = ($idx -ne $script:RootCatSel)
        $script:RootCatSel = $idx
        if ($script:AgePanel -and -not $script:AgePanel.IsDisposed) { $script:AgePanel.Invalidate() }
        if (-not $changed) { return }
        if ($script:PopulatingCats -or -not $script:BrowseInitialized) { return }
        if ($idx -ge $script:RootCatNames.Count) { return }
        $script:RootCatFilter = $script:RootCatNames[$idx]
        # 选了大区分类就把角色小类清空，避免两个过滤器互相打架
        if ($script:CatBox -and $script:CatBox.SelectedIndex -ne 0) {
            $script:CatNoReload = $true
            try { $script:CatBox.SelectedIndex = 0 } finally { $script:CatNoReload = $false }
        }
        Load-BrowsePage $true
    }

    function global:Draw-RootCats([System.Drawing.Graphics]$g) {
        if (-not $g) { return }
        if ($null -eq $script:RootCatItems -or $script:RootCatItems.Count -eq 0) { return }
        $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        for ($i = 0; $i -lt $script:RootCatItems.Count; $i++) {
            $b = Get-RootCatRowRect $i
            $txt = [string]$script:RootCatItems[$i]
            $sel = ($i -eq $script:RootCatSel)
            if ($sel) {
                $rr = New-Object System.Drawing.Rectangle(($b.X + (Z 2)), ($b.Y + (Z 3)), ($b.Width - (Z 4)), ($b.Height - (Z 6)))
                $gp2 = Get-RoundPath $rr (Z 7)
                $br = New-Object System.Drawing.SolidBrush($script:C_ACCENT)
                $g.FillPath($br, $gp2)
                $br.Dispose(); $gp2.Dispose()
            } elseif ($i -eq $script:RootCatHover) {
                $rr = New-Object System.Drawing.Rectangle(($b.X + (Z 2)), ($b.Y + (Z 3)), ($b.Width - (Z 4)), ($b.Height - (Z 6)))
                $gp2 = Get-RoundPath $rr (Z 7)
                $br = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(20, 255, 255, 255))
                $g.FillPath($br, $gp2)
                $br.Dispose(); $gp2.Dispose()
            }
            $fg = if ($sel) { $script:C_INK } else { [System.Drawing.Color]::FromArgb(214, 216, 222) }
            # 分区图标：来自 GameBanana 的 _sIconUrl，缓存到 icons\cat-*.png
            $icon = $null
            $cn = ''
            if ($i -gt 0 -and $i -lt $script:RootCatNames.Count) { $cn = [string]$script:RootCatNames[$i] }
            if ($cn -and $script:RootCatIcons.ContainsKey($cn)) {
                $ip = [string]$script:RootCatIcons[$cn]
                if ($ip) {
                    if (-not $script:RootCatImgCache.ContainsKey($ip)) {
                        $img = $null
                        try { $img = [System.Drawing.Image]::FromFile($ip) } catch { $img = $null }
                        $script:RootCatImgCache[$ip] = $img
                    }
                    $icon = $script:RootCatImgCache[$ip]
                }
            }
            if ($icon) {
                $s = Z 18
                $y = $b.Y + [int](($b.Height - $s) / 2)
                $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
                $g.DrawImage($icon, (New-Object System.Drawing.Rectangle(($b.X + (Z 12)), $y, $s, $s)))
                $tx = $b.X + (Z 12) + $s + (Z 8)
            } else {
                # 无图标的行（含「全部 mod」）画一个带首字的方块占位，保持对齐
                $s = Z 18
                $x0 = $b.X + (Z 12)
                $y0 = $b.Y + [int](($b.Height - $s) / 2)
                if ($sel) {
                    $bb = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(58, 52, 8))
                } else {
                    $bb = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(46, 52, 64))
                }
                $g.FillRectangle($bb, $x0, $y0, $s, $s)
                $bb.Dispose()
                $ch = if ($txt.Length -gt 0) { $txt.Substring(0, 1) } else { '·' }
                $f2 = New-ZzzFont (8 * $script:UiScale) -Heavy
                $tb = New-Object System.Drawing.SolidBrush($fg)
                $sf = New-Object System.Drawing.StringFormat
                $sf.Alignment = [System.Drawing.StringAlignment]::Center
                $sf.LineAlignment = [System.Drawing.StringAlignment]::Center
                $rf = New-Object System.Drawing.RectangleF([float]$x0, [float]$y0, [float]$s, [float]$s)
                $g.DrawString($ch, $f2, $tb, $rf, $sf)
                $tb.Dispose(); $f2.Dispose(); $sf.Dispose()
                $tx = $x0 + $s + (Z 8)
            }
            $r = New-Object System.Drawing.Rectangle($tx, $b.Y, ([int]($b.Width - ($tx - $b.X) - (Z 8))), $b.Height)
            [ZzzFont]::DrawSkew($g, $txt, $script:RootCatFont, $r, $fg, (Z 7), [System.Drawing.Color]::Empty, 0)
        }
    }

    $script:AgePanel.Add_Paint({
        try { Draw-RootCats $_.Graphics }
        catch {
            if (-not $script:RootCatPaintErr) {
                $script:RootCatPaintErr = $true
                Write-Log ('分区行绘制失败: ' + $_.Exception.ToString())
            }
        }
    })
    $script:AgePanel.Add_MouseMove({
        try {
            $i = Get-RootCatIndexAt $_.Y
            if ($i -ne $script:RootCatHover) {
                $script:RootCatHover = $i
                $script:AgePanel.Cursor = if ($i -ge 0) { [System.Windows.Forms.Cursors]::Hand } else { [System.Windows.Forms.Cursors]::Default }
                $script:AgePanel.Invalidate()
            }
        } catch {}
    })
    $script:AgePanel.Add_MouseLeave({
        try {
            if ($script:RootCatHover -ne -1) {
                $script:RootCatHover = -1
                $script:AgePanel.Cursor = [System.Windows.Forms.Cursors]::Default
                $script:AgePanel.Invalidate()
            }
        } catch {}
    })
    $script:AgePanel.Add_MouseClick({
        try { $i = Get-RootCatIndexAt $_.Y; if ($i -ge 0) { Select-RootCat $i } } catch {}
    })


    foreach ($c in @($lblAgeTitle, $lblAgeSub, $script:RbAll, $script:RbSfw, $script:RbR18, $script:R18CountLabel, $lblAgeNote, $script:AgeDivider, $lblZoneTitle)) { $script:AgePanel.Controls.Add($c) }
    $browseSplit.Panel1.Controls.Add($script:AgePanel)
    $browseSplit.Panel2.Controls.Add($script:BrowseFlow)
    $browseSplit.Panel2.Controls.Add($script:BrowseBottom)
    $browseSplit.Panel2.Controls.Add($browseBar)
    $tabBrowse.Controls.Add($browseSplit)

    # ===== 选项卡 2：已安装 Mod =====
    $tabInstalled = New-Object System.Windows.Forms.Panel
    $tabInstalled.Dock = [System.Windows.Forms.DockStyle]::None
    $tabInstalled.BackColor = $script:C_BG
    $tabInstalled.Visible = $false
    $tabInstalled.Controls.Add($split)

    $script:PageBrowse = $tabBrowse
    $script:PageInstalled = $tabInstalled

    # 切换条按钮（切换条容器在 Build-UI 开头已加到窗体，这里只补按钮）
    $script:TabBtn1 = New-FlatButton '▣ 浏览社区' 168
    $script:TabBtn1.Left = 12; $script:TabBtn1.Top = 8
    $script:TabBtn2 = New-FlatButton '已安装 Mod' 132
    $script:TabBtn2.Left = 188; $script:TabBtn2.Top = 8
    $script:TabBar.Controls.Add($script:TabBtn1)
    $script:TabBar.Controls.Add($script:TabBtn2)
    $script:TabBtn1.Add_Click({ Switch-Tab 0 })
    $script:TabBtn2.Add_Click({ Switch-Tab 1 })
    if ('ZzzButton' -as [type]) { $script:TabBtn1.Selected = $true }

    $script:PageHost.Controls.Add($script:PageBrowse)
    $script:PageHost.Controls.Add($script:PageInstalled)
    if (-not $script:PageLayoutSize) { $script:PageLayoutSize = @{ 0 = [System.Drawing.Size]::Empty; 1 = [System.Drawing.Size]::Empty } }
    # 页面像素缓存状态：Painted=这一页是否已经画过一遍；Dirty=内容改过、下次显示要整页重画
    $script:PagePainted = @{ 0 = $true; 1 = $false }
    $script:PageDirty = @{ 0 = $false; 1 = $false }

    # ---- 浏览页事件 ----
    $btnSearch.Add_Click({ Load-BrowsePage $true })
    $script:SearchBox.Add_KeyDown({
        if ($_.KeyCode -eq [System.Windows.Forms.Keys]::Enter) { $_.SuppressKeyPress = $true; Load-BrowsePage $true }
    })
    $script:SortBox.Add_SelectedIndexChanged({ if ($script:BrowseInitialized) { Load-BrowsePage $true } })
    $script:CatBox.Add_SelectedIndexChanged({ if ($script:CatNoReload) { return }; if ($script:BrowseInitialized) { Load-BrowsePage $true } })
    $script:RbAll.Add_CheckedChanged({
        if ($this.Checked) { if ($script:RbSfw.Checked) { $script:RbSfw.Checked = $false }; if ($script:RbR18.Checked) { $script:RbR18.Checked = $false } }
        if ($script:BrowseInitialized -and $this.Checked) { Set-R18Filter 'all' }
    })
    $script:RbSfw.Add_CheckedChanged({
        if ($this.Checked) { if ($script:RbAll.Checked) { $script:RbAll.Checked = $false }; if ($script:RbR18.Checked) { $script:RbR18.Checked = $false } }
        if ($script:BrowseInitialized -and $this.Checked) { Set-R18Filter 'sfw' }
    })
    $script:RbR18.Add_CheckedChanged({
        if ($this.Checked) { if ($script:RbAll.Checked) { $script:RbAll.Checked = $false }; if ($script:RbSfw.Checked) { $script:RbSfw.Checked = $false } }
        if ($script:BrowseInitialized -and $this.Checked) { Set-R18Filter 'r18' }
    })
    $script:BtnMore.Add_Click({ if (-not $script:BrowseDone) { Load-BrowsePage $false } })

    # ---- 事件 ----
    $script:ListView.Add_ItemChecked({
        if ($script:Populating) { return }
        $item = $_.Item
        if ($item.Checked -eq (Get-ModEnabled $item.Tag.Dir)) { return }
        try {
            $newDir = Set-ModEnabled $item.Tag.Dir $item.Checked
            $item.Tag.Dir = $newDir
            $item.Tag.BaseName = (Get-BaseName $newDir.Name)
            $item.SubItems[3].Text = if ($item.Checked) { '已启用' } else { '已禁用' }
            if ($script:BulkToggling) { Update-StatusCount } else { Refresh-NotesInPlace }
        } catch {
            $script:Populating = $true
            $item.Checked = -not $item.Checked
            $script:Populating = $false
            Show-InfoBox ('操作失败：' + $_.Exception.Message + "

" + '如果持续出现「访问被拒绝」，说明安全软件在拦截程序对 Mods 文件夹的改名：请在安全软件（360/电脑管家等）中把本程序目录或 Mods 文件夹加入信任区，或临时退出安全软件再试。') '错误' 'Error'
        }
    })
    $script:ListView.Add_SelectedIndexChanged({
        if ($script:ListView.SelectedItems.Count -gt 0) { Show-InfoPanel $script:ListView.SelectedItems[0] }
    })
    $script:ListView.Add_DoubleClick({
        $it = $script:ListView.FocusedItem
        if ($it) { try { Show-ModDetailDialog $it } catch { Write-Log ('详情弹窗异常: ' + $_.Exception.ToString()) } }
    })

    $script:BtnDl.Add_Click({
        try { Install-FromGameBanana $script:UrlBox.Text } catch { Show-InfoBox ('下载失败：' + $_.Exception.Message) '错误' 'Error' }
    })
    $script:UrlBox.Add_KeyDown({
        if ($_.KeyCode -eq [System.Windows.Forms.Keys]::Enter) {
            $_.SuppressKeyPress = $true
            try { Install-FromGameBanana $script:UrlBox.Text } catch { Show-InfoBox ('下载失败：' + $_.Exception.Message) '错误' 'Error' }
        }
    })

    # 点击左侧勾选区域 = 开关这个 mod（自绘的框就是可点区域）
    $script:ListView.Add_MouseClick({
        try {
            $lv = $script:ListView
            $pt = $lv.PointToClient([System.Windows.Forms.Cursor]::Position)
            $hit = $lv.HitTest($pt)
            if (-not $hit.Item) { Write-Log ('勾选点击：未命中行 pt=' + $pt.X + ',' + $pt.Y); return }
            $relX = $pt.X - $hit.Item.Bounds.X
            if ($relX -lt 42 -or $relX -gt 76) { Write-Log ('勾选点击：relX=' + $relX + ' 不在 42..76'); return }
            $it = $hit.Item
            Write-Log ('勾选点击：relX=' + $relX + ' 行=' + $it.Text + ' Checked=' + $it.Checked + ' enabled=' + (Get-ModEnabled $it.Tag.Dir))
            try {
                $p0 = [int]$script:PaintCount
                Set-ItemEnabled $it (-not $it.Checked) | Out-Null
                Update-StatusCount
                Refresh-NotesInPlace
                try { $script:ListView.Update() } catch {}
                Write-Perf ('单行切换 repaintRows=' + ([int]$script:PaintCount - $p0))
            } catch {
                Write-Log ('切换开关失败: ' + $_.Exception.Message)
                Show-InfoBox ('操作失败：' + $_.Exception.Message + "

" + '如果一直出现「访问被拒绝」，多半是安全软件在拦截对 Mods 文件夹的改名：把本程序目录或 Mods 文件夹加进信任区，或临时退出安全软件再试。') '错误' 'Error'
            }
        } catch { Write-Log ('勾选点击异常: ' + $_.Exception.Message) }
    })

    $btnAllOn.Add_Click({
        $sw = [Diagnostics.Stopwatch]::StartNew()
        $p0 = [int]$script:PaintCount
        $done = 0; $fail = 0
        $items = @($script:ListView.Items)
        # 不要在这里 DoEvents / 改窗口光标：逐项泵消息会让列表一行行地补画，看起来就是“闪一下”。
        # 整个过程在一次消息循环里跑完，最后统一刷新一次。
        $oldCursor = [System.Windows.Forms.Cursor]::Current
        try { [System.Windows.Forms.Cursor]::Current = [System.Windows.Forms.Cursors]::WaitCursor } catch {}
        foreach ($i in $items) {
            try {
                Set-ItemEnabled $i $true | Out-Null
                $done++
            } catch { $fail++; Write-Log ('全部启用失败 ' + $i.Text + ' : ' + $_.Exception.Message) }
        }
        try { [System.Windows.Forms.Cursor]::Current = $oldCursor } catch {}
        Update-StatusCount
        Refresh-NotesInPlace
        try { $script:ListView.Update() } catch {}
        Write-Log ('全部启用：成功 ' + $done + ' 项，失败 ' + $fail + ' 项')
        Write-Perf ('全部启用 total=' + $sw.ElapsedMilliseconds + 'ms ok=' + $done + ' fail=' + $fail + ' repaintRows=' + ([int]$script:PaintCount - $p0))
        if ($fail -gt 0) { Show-InfoBox ('有 ' + $fail + ' 个 mod 改名失败（多为安全软件拦截），其余已处理。') '部分失败' 'Warning' }
    })
    $btnAllOff.Add_Click({
        $sw = [Diagnostics.Stopwatch]::StartNew()
        $p0 = [int]$script:PaintCount
        $done = 0; $fail = 0
        $items = @($script:ListView.Items)
        $oldCursor = [System.Windows.Forms.Cursor]::Current
        try { [System.Windows.Forms.Cursor]::Current = [System.Windows.Forms.Cursors]::WaitCursor } catch {}
        foreach ($i in $items) {
            try {
                Set-ItemEnabled $i $false | Out-Null
                $done++
            } catch { $fail++; Write-Log ('全部禁用失败 ' + $i.Text + ' : ' + $_.Exception.Message) }
        }
        try { [System.Windows.Forms.Cursor]::Current = $oldCursor } catch {}
        Update-StatusCount
        Refresh-NotesInPlace
        try { $script:ListView.Update() } catch {}
        Write-Log ('全部禁用：成功 ' + $done + ' 项，失败 ' + $fail + ' 项')
        Write-Perf ('全部禁用 total=' + $sw.ElapsedMilliseconds + 'ms ok=' + $done + ' fail=' + $fail + ' repaintRows=' + ([int]$script:PaintCount - $p0))
        if ($fail -gt 0) { Show-InfoBox ('有 ' + $fail + ' 个 mod 改名失败（多为安全软件拦截），其余已处理。') '部分失败' 'Warning' }
    })
    $btnRefresh.Add_Click({ Update-List })
    $btnImport.Add_Click({ Import-Archive })
    $btnOpen.Add_Click({ try { Open-ModsFolder } catch { Write-Log ('打开文件夹异常: ' + $_.Exception.ToString()); Show-InfoBox ('打开文件夹出错：' + $_.Exception.Message) '错误' 'Error' } })
    $btnBrowse.Add_Click({ Switch-Tab 0 })
    $btnInstalled.Add_Click({ Switch-Tab 1 })
    $btnLaunch.Add_Click({ Launch-Game })
    $btnHotkey.Add_Click({ Show-HotkeyDialog })
    $btnSettings.Add_Click({ try { Show-SettingsDialog } catch { Write-Log ('设置对话框异常: ' + $_.Exception.ToString()); Show-InfoBox ('设置出错：' + $_.Exception.Message) '错误' 'Error' } })
    $btnBg.Add_Click({ try { Show-BackgroundDialog } catch { Write-Log ('背景设置异常: ' + $_.Exception.ToString()); Show-InfoBox ('背景设置出错：' + $_.Exception.Message) '错误' 'Error' } })
    $btnInfoSrc.Add_Click({ Open-UrlOrNothing $script:CurrentUrl })
    $btnInfoDir.Add_Click({ if ($script:InfoModItem) { try { Open-FolderPath $script:InfoModItem.Tag.Dir.FullName } catch { Write-Log ('打开文件夹异常: ' + $_.Exception.ToString()) } } })
    $btnInfoEdit.Add_Click({ if ($script:InfoModItem) { Show-EditDialog $script:InfoModItem } })
    $btnInfoDel.Add_Click({
        $it = $script:InfoModItem
        if (-not $it) { return }
        $bkMsg = ('将「{0}」移到备份文件夹？' + "
" + (Get-ModBackupRoot)) -f $it.Text
        if (Confirm-Box $bkMsg) {
            try { Move-ToBackup $it.Tag.Dir.FullName; Update-List } catch { Show-InfoBox ('卸载失败：' + $_.Exception.Message) '错误' 'Error' }
        }
    })
    $script:InfoSource.Add_LinkClicked({ Open-UrlOrNothing $script:CurrentUrl })
    $script:InfoAuthorLink.Add_LinkClicked({ Open-UrlOrNothing $script:CurrentAuthorUrl })

    # 右键菜单
    $menu = New-Object System.Windows.Forms.ContextMenuStrip
    $menu.BackColor = $script:C_PANEL
    $menu.ForeColor = $script:C_FG
    $menu.Font = New-ZzzFont (9)
    $miToggle = $menu.Items.Add('启用 / 禁用')
    $miSource = $menu.Items.Add('打开来源页面')
    $miFolder = $menu.Items.Add('打开文件夹')
    $miExtract = $menu.Items.Add('解压内部压缩包')
    $miEdit = $menu.Items.Add('编辑信息')
    $miBackup = $menu.Items.Add('卸载（移到备份）')
    $script:ListView.ContextMenuStrip = $menu
    $miToggle.Add_Click({
        $script:BulkToggling = $true
        foreach ($it in $script:ListView.SelectedItems) { $it.Checked = -not $it.Checked }
        $script:BulkToggling = $false
        Refresh-NotesInPlace
        try { $script:ListView.Update() } catch {}
    })
    $miSource.Add_Click({
        foreach ($it in $script:ListView.SelectedItems) { if ($it.Tag.Meta.url) { Open-UrlOrNothing ([string]$it.Tag.Meta.url) } }
    })
    $miFolder.Add_Click({
        foreach ($it in $script:ListView.SelectedItems) { try { Open-FolderPath $it.Tag.Dir.FullName } catch { Write-Log ('打开文件夹异常: ' + $_.Exception.ToString()) } }
    })
    $miExtract.Add_Click({
        foreach ($it in $script:ListView.SelectedItems) { try { Extract-InnerArchives $it.Tag.Dir } catch { Show-InfoBox ('解压失败：' + $_.Exception.Message) '错误' 'Error' } }
    })
    $miEdit.Add_Click({
        if ($script:ListView.SelectedItems.Count -gt 0) { Show-EditDialog $script:ListView.SelectedItems[0] }
    })
    $miBackup.Add_Click({
        foreach ($it in $script:ListView.SelectedItems) {
            if (Confirm-Box ('将「{0}」移到备份文件夹？' -f $it.Text)) {
                try { Move-ToBackup $it.Tag.Dir.FullName } catch { Show-InfoBox ('卸载失败：' + $_.Exception.Message) '错误' 'Error' }
            }
        }
        Update-List
    })

    # 关闭 = 隐藏到托盘；真正退出走托盘菜单
    $script:Form.Add_FormClosing({
        if (-not $script:ReallyExit) { $_.Cancel = $true; $script:Form.Hide(); Focus-GameWindow }
    })
    # 真正退出时把后台还活着的东西一起收掉：视频管线（连带 ffmpeg 子进程）、定时器、单实例文件。
    # 少了这一步，ffmpeg 有可能在窗口关了以后还挂着解码，任务管理器里就是“僵尸进程”。
    $script:Form.Add_FormClosed({
        try { $script:ReallyExit = $true } catch {}
        try { Stop-BgVideo } catch {}
        try { if ($script:NotesTimer) { $script:NotesTimer.Stop(); $script:NotesTimer.Dispose() } } catch {}
        try { if ($script:HotPollTimer) { $script:HotPollTimer.Stop() } } catch {}
        try { Save-IconPathCache } catch {}
        try { Save-ScanCacheDisk } catch {}
        Remove-InstanceLock
    })
    # 点击面板时恢复置顶（打开文件夹时曾临时取消置顶）
    $script:Form.Add_Activated({
        try { if ([bool]$script:Settings.alwaysOnTop -and -not $script:Form.TopMost) { $script:Form.TopMost = $true } } catch {}
    })

    Update-HotkeyCaptions
    # 先按 1080p 基准创建全部控件，再一次性缩放，避免字体被重复放大
    $script:ApplyingUiScale = $true
    try {
        if ([Math]::Abs($script:UiScale - 1.0) -gt 0.001) {
            $script:Form.Scale([float]$script:UiScale)
            Scale-ControlFontTree $script:Form ([float]$script:UiScale)
        }
    } finally { $script:ApplyingUiScale = $false }
    Set-MainWindowBounds $script:WindowProfileInfo
    Update-ScaledMetrics
    Update-List -NoNotes
    try { Arrange-UI } catch {}
    $script:Form.Add_Resize({ try { Arrange-UI } catch {} })
    $script:Form.Add_Shown({ try { Apply-DarkTitle } catch {} })
    # 背景最后初始化：此时窗口尺寸、页面容器都已就位，第一帧就能按正确比例合成
    try { Init-Background } catch { Write-Log ('背景初始化失败: ' + $_.Exception.ToString()) }
}

function Import-Archive {
    $ofd = New-Object System.Windows.Forms.OpenFileDialog
    $ofd.Filter = 'mod 压缩包 (*.zip;*.rar;*.7z)|*.zip;*.rar;*.7z|所有文件 (*.*)|*.*'
    $ofd.Title = '选择要导入的 mod 压缩包'
    if ($ofd.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { return }

    $f = New-Object System.Windows.Forms.Form
    $f.Text = '填写 mod 信息（列表里会显示，方便以后认出它）'
    $f.Width = 460; $f.Height = 330
    $f.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $f.TopMost = $true
    $f.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $f.BackColor = $script:C_BG
    $f.ForeColor = $script:C_FG
    $f.Font = New-ZzzFont (9)
    $rows = @(
        @('名称', [IO.Path]::GetFileNameWithoutExtension($ofd.FileName)),
        @('作者', '未知'),
        @('来源', '手动导入'),
        @('链接', '')
    )
    $boxes = @{}
    $y = 16
    foreach ($r in $rows) {
        $lbl = New-Object System.Windows.Forms.Label
        $lbl.Text = $r[0]; $lbl.Left = 24; $lbl.Top = $y + 4; $lbl.Width = 50
        $lbl.ForeColor = $script:C_DIM
        $tb = New-Object System.Windows.Forms.TextBox
        $tb.Text = $r[1]; $tb.Left = 86; $tb.Top = $y; $tb.Width = 340
        $tb.BackColor = $script:C_INPUT; $tb.ForeColor = $script:C_FG
        $tb.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
        $f.Controls.Add($lbl); $f.Controls.Add($tb)
        $boxes[$r[0]] = $tb
        $y += 44
    }
    $btnOk = New-FlatButton '导入安装'
    $btnOk.Left = 130; $btnOk.Top = $y + 8
    $btnOk.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $btnCancel = New-FlatButton '取消'
    $btnCancel.Left = 240; $btnCancel.Top = $y + 8
    $btnCancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $f.Controls.Add($btnOk); $f.Controls.Add($btnCancel)
    $f.AcceptButton = $btnOk; $f.CancelButton = $btnCancel
    Scale-ZzzDialog $f
    if ($f.ShowDialog($script:Form) -ne [System.Windows.Forms.DialogResult]::OK) { return }
    try {
        Install-ArchiveFile $ofd.FileName $boxes['名称'].Text.Trim() $boxes['作者'].Text.Trim() $boxes['来源'].Text.Trim() $boxes['链接'].Text.Trim()
    } catch {
        Show-InfoBox ('导入失败：' + $_.Exception.Message) '错误' 'Error'
    }
}

# ----------------------------------------------------------------------------
# 托盘
# ----------------------------------------------------------------------------
function Setup-Tray {
    $script:Tray = New-Object System.Windows.Forms.NotifyIcon
    try { $script:Tray.Icon = New-AppIcon 16 } catch {}
    $script:Tray.Text = '绝区零 MOD 管理器'
    $script:Tray.Visible = $true
    $menu = New-Object System.Windows.Forms.ContextMenuStrip
    $menu.BackColor = $script:C_PANEL
    $menu.ForeColor = $script:C_FG
    $menu.Font = New-ZzzFont (9)
    $mi1 = $menu.Items.Add('显示 / 隐藏面板')
    $mi2 = $menu.Items.Add('启动游戏')
    $mi3 = New-Object System.Windows.Forms.ToolStripSeparator
    $menu.Items.Add($mi3) | Out-Null
    $mi4 = $menu.Items.Add('退出')
    $mi1.Add_Click({ Toggle-Panel })
    $mi2.Add_Click({ Launch-Game })
    $mi4.Add_Click({ $script:ReallyExit = $true; $script:Form.Close() })
    $script:Tray.ContextMenuStrip = $menu
    $script:Tray.Add_DoubleClick({ Toggle-Panel })
}

# ----------------------------------------------------------------------------
# 自检（无界面）
# ----------------------------------------------------------------------------
function Run-SelfTest {
    Write-Output '=== ZZZ Mod Manager SelfTest ==='
    Write-Output ('AppDir    : ' + $script:AppDir)
    Write-Output ('ModsPath  : ' + $script:Settings.modsPath + '  exists=' + (Test-Path -LiteralPath $script:Settings.modsPath))
    $self7z = $null
    try { $self7z = Resolve-ZzzSevenZip } catch {}
    if ($self7z) {
        Write-Output ('7z        : ' + $self7z.Path + '  exists=True' + $(if ($self7z.Version) { '  version=' + $self7z.Version } else { '' }))
    } else {
        Write-Output ('7z        : ' + $script:Settings.sevenZip + '  exists=' + (Test-Path -LiteralPath $script:Settings.sevenZip))
    }
    Write-Output ('ModsVol   : ' + (Get-ModsVolumeRoot))
    Write-Output ('TempDir   : ' + (Get-WorkTempDir))
    Write-Output ('BackupDir : ' + (Get-ModBackupRoot))
    Write-Output ('Catalog   : ' + $script:Catalog.Count + ' entries')
    $dirs = @(Get-InstalledMods)
    Write-Output ('Installed : ' + $dirs.Count + ' mod folders')
    $notes = Get-AllModNotes $dirs
    foreach ($d in $dirs) {
        $on = Get-ModEnabled $d
        $meta = Resolve-ModMeta $d.Name
        $thumb = Get-ModThumbnail $d $meta $on
        $note = if ($notes.ContainsKey($d.Name)) { $notes[$d.Name] } else { '' }
        $clsShow = Get-ModClassInfo $meta $d.Name
        Write-Output (' - [' + $(if ($on) { 'ON ' } else { 'OFF' }) + '] ' + $d.Name)
        Write-Output ('     name=' + $meta.name + '  author=' + $meta.author + '  source=' + $meta.source + '  icon=' + ($null -ne $thumb))
        Write-Output ('     group=' + $clsShow.group + ' (' + $clsShow.groupLabel + ')  category=' + $clsShow.categoryRoot + '/' + $clsShow.categoryLeaf + '  character=' + $clsShow.character)
        Write-Output ('     note=' + $note)
        if ($thumb) { $thumb.Dispose() }
    }
    if ($script:HelpersReady) {
        $hw = New-Object HotKeyWindow
        $reg = [ZzzWin32]::RegisterHotKey($hw.Handle, 1, [uint32](0x0002 -bor 0x4000), [uint32]0x7B)
        Write-Output ('Hotkey    : Ctrl+F12 register = ' + $reg)
        if ($reg) { [ZzzWin32]::UnregisterHotKey($hw.Handle, 1) | Out-Null }
        $hw.Dispose()
    } else {
        Write-Output 'Hotkey    : SKIP (helpers not loaded)'
    }
    $json = $script:Catalog | ConvertTo-Json -Depth 8
    Write-Output ('CatalogJSON : ' + $json.Length + ' chars')
    Write-Output 'SELFTEST OK'
}

# ----------------------------------------------------------------------------
# 主流程
# ----------------------------------------------------------------------------
function Test-OtherInstance {
    $lockFile = Join-Path $script:AppDir 'instance.pid'
    if (-not (Test-Path -LiteralPath $lockFile)) { return $false }
    try { $txt = (Get-Content -LiteralPath $lockFile -Raw -ErrorAction Stop).Trim() } catch { return $false }
    $otherPid = 0
    if (-not [int]::TryParse($txt, [ref]$otherPid)) { return $false }
    if ($otherPid -le 0 -or $otherPid -eq $PID) { return $false }
    try {
        $p = [System.Diagnostics.Process]::GetProcessById($otherPid)
        if ($p -and -not $p.HasExited -and $p.MainWindowTitle -like '*绝区零 MOD 管理器*') { return $true }
    } catch {}
    return $false
}

function Write-InstanceLock {
    try { Set-Content -LiteralPath (Join-Path $script:AppDir 'instance.pid') -Value ([string]$PID) -Encoding ASCII } catch {}
}

function Remove-InstanceLock {
    try {
        $lockFile = Join-Path $script:AppDir 'instance.pid'
        if (Test-Path -LiteralPath $lockFile) {
            $v = (Get-Content -LiteralPath $lockFile -Raw).Trim()
            if ($v -eq [string]$PID) { Remove-Item -LiteralPath $lockFile -Force -ErrorAction SilentlyContinue }
        }
    } catch {}
}

function Start-HotkeyTriggerPolling {
    $script:HotTriggerFile = Join-Path $script:AppDir 'hotkey.trigger'
    $script:LastTrigger = ''
    try {
        if (Test-Path -LiteralPath $script:HotTriggerFile) {
            $script:LastTrigger = (Get-Item -LiteralPath $script:HotTriggerFile).LastWriteTimeUtc.Ticks.ToString()
        }
    } catch {}
    $script:HotPollTimer = New-Object System.Windows.Forms.Timer
    $script:HotPollTimer.Interval = 400
    $script:HotPollTimer.Add_Tick({
        try {
            if (Test-Path -LiteralPath $script:HotTriggerFile) {
                $stamp = (Get-Item -LiteralPath $script:HotTriggerFile).LastWriteTimeUtc.Ticks.ToString()
                if ($stamp -ne $script:LastTrigger) {
                    $script:LastTrigger = $stamp
                    $want = ''
                    try { $want = (Get-Content -LiteralPath $script:HotTriggerFile -Raw).Trim() } catch {}
                    # 双击桌面图标来的是 show：只负责把面板叫出来，不会把已经开着的面板藏起来
                    if ($want -eq 'show') { Show-Panel } else { Toggle-Panel }
                }
            }
        } catch {}
    })
    $script:HotPollTimer.Start()
}

function Trim-LogFile([string]$path, [int]$maxBytes, [int]$keepLines) {
    try {
        if (-not (Test-Path -LiteralPath $path)) { return }
        if ((Get-Item -LiteralPath $path -Force).Length -le $maxBytes) { return }
        $lines = @(Get-Content -LiteralPath $path -Encoding UTF8 -ErrorAction Stop)
        if ($lines.Count -gt $keepLines) { $lines = @($lines[($lines.Count - $keepLines)..($lines.Count - 1)]) }
        [IO.File]::WriteAllLines($path, $lines, (New-Object System.Text.UTF8Encoding($false)))
    } catch {}
}

# 收拾上一次异常退出留下的东西：
# 1) 死掉的 instance.pid（残留会让新实例误判“已有实例在跑”，双击图标没反应）
# 2) 没人管的 ffmpeg 子进程（正常退出时管道一断它自己会走，但被强杀/断电时可能留下来空转吃 CPU）
function Clear-StaleRuntime {
    try {
        $lock = Join-Path $script:AppDir 'instance.pid'
        if (Test-Path -LiteralPath $lock) {
            $v = 0
            $txt = ''
            try { $txt = ((Get-Content -LiteralPath $lock -Raw) -replace '\s', '') } catch {}
            $alive = $false
            if ([int]::TryParse($txt, [ref]$v) -and $v -gt 0) {
                try {
                    $p = [System.Diagnostics.Process]::GetProcessById($v)
                    if ($p -and -not $p.HasExited) { $alive = $true }
                } catch {}
            }
            if (-not $alive) {
                Remove-Item -LiteralPath $lock -Force -ErrorAction SilentlyContinue
                Write-Log '清理上次残留的 instance.pid'
            }
        }
    } catch {}
    try {
        $mine = $script:AppDir.ToLowerInvariant()
        $n = 0
        foreach ($fp in @(Get-CimInstance Win32_Process -Filter "Name='ffmpeg.exe'" -ErrorAction SilentlyContinue)) {
            $cl = [string]$fp.CommandLine
            if ($cl -and $cl.ToLowerInvariant().Contains($mine)) {
                try { Stop-Process -Id $fp.ProcessId -Force -ErrorAction Stop; $n++ } catch {}
            }
        }
        if ($n -gt 0) { Write-Log ('清理上次残留的 ffmpeg 进程: ' + $n + ' 个') }
    } catch {}
    # 3) 上次留下的 hotkey.trigger（残留会让新实例一启动就把面板又弹一次）
    try {
        $tf = Join-Path $script:AppDir 'hotkey.trigger'
        if (Test-Path -LiteralPath $tf) {
            $age = ((Get-Date) - (Get-Item -LiteralPath $tf).LastWriteTime).TotalSeconds
            if ($age -gt 5) { Remove-Item -LiteralPath $tf -Force -ErrorAction SilentlyContinue }
        }
    } catch {}
    # 4) 日志瘦身：天天开的话 debug.log 几个月能涨到几十 MB，读起来也慢
    Trim-LogFile (Join-Path $script:AppDir 'debug.log') 1048576 400
    Trim-LogFile (Join-Path $script:AppDir 'perf.log') 524288 300
}

function Main {
    if (-not $SmokeTest) {
        if (Test-OtherInstance) {
            Show-InfoBox ('绝区零 MOD 管理器已有一个实例在运行。' + "
" + '若看不到窗口：按 Ctrl+F12（占用时是 Ctrl+F11）呼出面板，或在系统托盘图标上双击。') '提示' 'Information'
            return
        }
        Clear-StaleRuntime
        Write-InstanceLock
    }
    # 开场：直接播包里的开场视频（只盖主窗口那一块，不全屏、无任何交互），
    # 播完再淡出到界面。界面在后头搭，谁也等不谁
    if ($script:IntroWanted) {
        try {
            $introVid = Join-Path $script:AppDir 'intro-opening.webm'
            $ffIntro = ''
            try { $ffIntro = [string](Get-BgFfmpeg) } catch {}
            if ((Test-Path -LiteralPath $introVid) -and $ffIntro) {
                [ZzzVideoIntro]::SetVideo($ffIntro, $introVid)
                [ZzzVideoIntro]::StartThread()
                $script:IntroStarted = $true
            } else {
                Write-Log ('开场跳过: 视频=' + (Test-Path -LiteralPath $introVid) + ' ffmpeg=[' + $ffIntro + ']')
            }
        } catch { Write-Log ('开场启动失败: ' + $_.Exception.Message) }
    }
    Build-UI
    Setup-Tray
    Start-HotkeyTriggerPolling
    $script:HelperProvidingHotkey = $false
    $helperFile = Join-Path $script:AppDir 'helper.pid'
    if (Test-Path -LiteralPath $helperFile) {
        try {
            $hpid = [int](Get-Content -LiteralPath $helperFile -Raw).Trim()
            if ($hpid -gt 0) {
                $hp = [System.Diagnostics.Process]::GetProcessById($hpid)
                if ($hp -and -not $hp.HasExited) { $script:HelperProvidingHotkey = $true }
            }
        } catch {}
    }
    $script:Form.Add_Shown({
        if (-not $script:BrowseInitialized) {
            $script:BrowseInitialized = $true
            Load-RootCategories
            Load-BrowsePage $true
            Enrich-CatalogIcons
            Start-CharIconFetch
        }
        try { $script:Form.Activate(); $script:Form.BringToFront() } catch {}
        if ($TestXxmi) {
            # 自检：强制打开 XXMI 部署面板，外部截图核对排版
            $script:XxmiTestTimer = New-Object System.Windows.Forms.Timer
            $script:XxmiTestTimer.Interval = 4000
            $script:XxmiTestTimer.Add_Tick({
                try { $script:XxmiTestTimer.Stop() } catch {}
                try { Show-XxmiSetupDialog -Force } catch { Write-Log ('TestXxmi 异常: ' + $_.Exception.ToString()) }
            })
            $script:XxmiTestTimer.Start()
        }
        if ($TestBg) {
            # 自检：自动打开背景设置对话框，外部截图核对排版
            $script:BgTestTimer = New-Object System.Windows.Forms.Timer
            $script:BgTestTimer.Interval = 4000
            $script:BgTestTimer.Add_Tick({
                try { $script:BgTestTimer.Stop() } catch {}
                try { Show-BackgroundDialog } catch { Write-Log ('TestBg 异常: ' + $_.Exception.ToString()) }
            })
            $script:BgTestTimer.Start()
        }
        # 窗口已经出来了，再补算冲突备注，避免首屏被十几万文件扫描拖住
        Start-NotesTimer
        if ($script:FlickerTestMode) {
            # 自动化闪烁取证：切到已安装页，每隔 1.5s 用真实链路切换第 4 行的启用状态
            try { Switch-Tab 1 } catch {}
            $script:FTIndex = 0
            $ftTimer = New-Object System.Windows.Forms.Timer
            $ftTimer.Interval = 1500
            $ftTimer.Add_Tick({
                $script:FTIndex = [int]$script:FTIndex + 1
                if ($script:FTIndex -gt 9) { $this.Stop(); $this.Dispose(); return }
                if ($script:FTIndex -eq 9) {
                    # 自绘 + 屏蔽背景擦除后，滚动/缩放最容易露残影，这里在进程内自己截图核对
                    try {
                        $shotDir = Join-Path $script:AppDir '_shots3'
                        if (-not (Test-Path $shotDir)) { New-Item -ItemType Directory -Path $shotDir -Force | Out-Null }
                        $grab = {
                            param($name)
                            $b = $script:Form.Bounds
                            $bmp = New-Object System.Drawing.Bitmap($b.Width, $b.Height)
                            $g2 = [System.Drawing.Graphics]::FromImage($bmp)
                            $g2.CopyFromScreen($b.X, $b.Y, 0, 0, (New-Object System.Drawing.Size($b.Width, $b.Height)))
                            $g2.Dispose()
                            $bmp.Save((Join-Path $shotDir ($name + '.png')), [System.Drawing.Imaging.ImageFormat]::Png)
                            $bmp.Dispose()
                        }
                        & $grab 's0_top'
                        $last = $script:ListView.Items.Count - 1
                        $script:ListView.EnsureVisible($last)
                        [System.Windows.Forms.Application]::DoEvents()
                        Start-Sleep -Milliseconds 400
                        & $grab 's1_bottom'
                        $script:ListView.EnsureVisible(0)
                        [System.Windows.Forms.Application]::DoEvents()
                        Start-Sleep -Milliseconds 400
                        & $grab 's2_backtop'
                        $script:Form.Width = $script:Form.Width - 200
                        [System.Windows.Forms.Application]::DoEvents()
                        Start-Sleep -Milliseconds 500
                        & $grab 's3_resize'
                        Write-Perf 'SCROLLSHOTS OK'
                    } catch { Write-Perf ('SCROLLSHOTS ERR ' + $_.Exception.Message) }
                    return
                }
                try {
                    $script:ListView.Update()
                } catch {}
                try {
                    $it = $script:ListView.Items[3]
                    if (-not $it) { return }
                    Write-Perf ('FLICKER-TOGGLE ' + $script:FTIndex)
                    $p0 = [int]$script:PaintCount
                    $swF = [Diagnostics.Stopwatch]::StartNew()
                    if ($script:FTIndex -eq 5 -or $script:FTIndex -eq 6) {
                        # 批量路径：和工具栏"全部禁用/全部启用"完全一致
                        $want = ($script:FTIndex -eq 6)
                        foreach ($x in @($script:ListView.Items)) { try { Set-ItemEnabled $x $want | Out-Null } catch {} }
                        Update-StatusCount
                        Refresh-NotesInPlace
                        Write-Perf ('FLICKER-BATCH ' + $want + ' ' + $swF.ElapsedMilliseconds + 'ms repaint=' + ([int]$script:PaintCount - $p0))
                    } else {
                        Set-ItemEnabled $it (-not $it.Checked) | Out-Null
                        Refresh-NotesInPlace
                        Write-Perf ('FLICKER-DONE ' + $swF.ElapsedMilliseconds + 'ms repaint=' + ([int]$script:PaintCount - $p0))
                    }
                    $script:ListView.Update()
                } catch { Write-Perf ('FLICKER-ERR ' + $_.Exception.Message) }
            })
            $ftTimer.Start()
        }
        try {
            $script:Tray.ShowBalloonTip(4000, '绝区零 MOD 管理器已启动', ('面板已打开，按 ' + (Get-HotkeyLabel) + ' 呼出/隐藏。改动 mod 后请在游戏内按 F10 重新加载。'), [System.Windows.Forms.ToolTipIcon]::Info)
        } catch {}
    })
    if ($script:HelperProvidingHotkey) {
        Write-Log '全局热键由启动器常驻宿主提供（按热键写 hotkey.trigger，程序轮询响应）'
    } elseif (-not (Register-Hotkey)) {
        $origKey = [string]$script:Settings.hotkey.key
        $script:Settings.hotkey.key = 'F11'
        if (Register-Hotkey) {
            Save-Settings
            Update-HotkeyCaptions
            if ($origKey -eq 'F12') {
                Show-InfoBox ('Ctrl+F12 已被其他程序占用（如修改器、剪辑软件等）。' + "
" + '已自动改用 Ctrl+F11，可在「热键设置」中随时修改。') '热键提示' 'Warning'
            }
        } else {
            $script:Settings.hotkey.key = $origKey
            Show-InfoBox '全局热键注册失败（可能被其他程序占用），可用托盘图标或重新双击快捷方式打开面板。' '提示' 'Warning'
        }
    }
    if ($SmokeTest) { $AutoExit = 8 }
    if ($SmokeTest) {
        # 硬看门狗：即使 UI 线程被阻塞也保证冒烟测试能退出
        $script:SmokeWatchdog = New-Object System.Threading.Timer({ [Environment]::Exit(0) }, $null, 18000, -1)
    }
    if ($AutoExit -gt 0) {
        $script:SmokeTimer = New-Object System.Windows.Forms.Timer
        $script:SmokeTimer.Interval = $AutoExit * 1000
        $script:SmokeTimer.Add_Tick({
            try {
                Write-Log ('AutoExit tick: closing form')
                $script:ReallyExit = $true
                $script:Form.Close()
                [System.Windows.Forms.Application]::Exit()
            } catch { Write-Log ('AutoExit tick error: ' + $_.Exception.Message) }
        })
        $script:SmokeTimer.Start()
        Write-Log ('AutoExit timer started: ' + $AutoExit + 's')
    }
    $wkTemp = ''; $wkBak = ''
    try { $wkTemp = Get-WorkTempDir } catch {}
    try { $wkBak = Get-ModBackupRoot } catch {}
    Write-Log ('盘位: ModsVol=' + (Get-ModsVolumeRoot) + ' Mods=' + [string]$script:Settings.modsPath + ' Temp=' + $wkTemp + ' Backup=' + $wkBak)

    # 启动后延迟清理过期备份（不跟首屏抢时间；通常只有几项，删起来很快）
    $script:BackupCleanTimer = New-Object System.Windows.Forms.Timer
    $script:BackupCleanTimer.Interval = 2500
    $script:BackupCleanTimer.Add_Tick({
        $script:BackupCleanTimer.Stop()
        try {
            $r = Invoke-BackupCleanup
            if ($r.removed -gt 0) {
                Write-Log ('启动清理：删除过期备份 ' + $r.removed + ' 项，释放 ' + $r.freedMB + ' MB')
                try { $script:StatusLabel.Text = ('已自动清理 ' + $r.removed + ' 份过期备份，释放 ' + $r.freedMB + ' MB') } catch {}
            }
        } catch { Write-Log ('启动备份清理异常: ' + $_.Exception.Message) }
    })
    $script:BackupCleanTimer.Start()

    if ($TestRank) {
        # 排行榜自检：等浏览页初始化完，切到对应排序，跑一轮并把结果写日志
        $script:RankTestTimer = New-Object System.Windows.Forms.Timer
        $script:RankTestTimer.Interval = 3000
        $script:RankTestTimer.Add_Tick({
            $script:RankTestTimer.Stop()
            $t0 = Get-Date
            try {
                $idx = if ($TestRank -eq 'like') { 3 } else { 2 }
                $script:SortBox.SelectedIndex = $idx
                $script:BrowseInitialized = $true
                Load-BrowsePage $true
                $secs = [math]::Round(((Get-Date) - $t0).TotalSeconds, 1)
                Write-Log ('TESTRANK ' + $TestRank + ' cards=' + @($script:BrowseCards).Count + ' secs=' + $secs + ' status=' + $script:BrowseStatus.Text)
                $i = 0
                foreach ($c in $script:BrowseCards) {
                    $i++
                    if ($i -gt 6) { break }
                    $txt = @()
                    foreach ($cc in $c.Controls) { if ($cc -is [System.Windows.Forms.Label] -and $cc.Text) { $txt += $cc.Text } }
                    Write-Log ('TESTRANK #' + $i + ' ' + ($txt -join ' | '))
                }
                # 再模拟点一次「加载更多」，确认追加逻辑
                Load-BrowsePage $false
                Write-Log ('TESTRANK after-more cards=' + @($script:BrowseCards).Count + ' status=' + $script:BrowseStatus.Text)
                # 顺手截一张图，供人工核对排版
                try {
                    $fb = $script:Form.Bounds
                    $bmp = New-Object System.Drawing.Bitmap -ArgumentList ([int]$fb.Width), ([int]$fb.Height)
                    $g = [System.Drawing.Graphics]::FromImage($bmp)
                    $g.CopyFromScreen($fb.X, $fb.Y, 0, 0, $bmp.Size)
                    $bmp.Save((Join-Path $script:AppDir ('_rank_' + $TestRank + '.png')), [System.Drawing.Imaging.ImageFormat]::Png)
                    $g.Dispose(); $bmp.Dispose()
                    Write-Log ('TESTRANK shot ' + $fb.Width + 'x' + $fb.Height)
                } catch { Write-Log ('TESTRANK shot err ' + $_.Exception.Message) }
            } catch {
                Write-Log ('TESTRANK ERR ' + $_.Exception.Message + ' @ ' + $_.InvocationInfo.PositionMessage)
            }
            $script:ReallyExit = $true
            $script:Form.Close()
            [System.Windows.Forms.Application]::Exit()
        })
        $script:RankTestTimer.Start()
    }

    if ($TestCat) {
        # 角色下拉框自检：切到浏览页 → 选中某个角色 → 分别截“闭合”和“展开”两张图
        $script:CatTestTimer = New-Object System.Windows.Forms.Timer
        $script:CatTestTimer.Interval = 4000
        $script:CatTestTimer.Add_Tick({
            $script:CatTestTimer.Stop()
            try {
                if ($script:TabBtn1) { $script:TabBtn1.PerformClick() }
                try { $script:Form.TopMost = $true } catch {}
                [System.Windows.Forms.Application]::DoEvents()
                Start-Sleep -Milliseconds 600
                $idxSel = [Math]::Min([Math]::Max(0, [int]$TestCatIndex), ($script:CatBox.Items.Count - 1))
                $script:CatBox.SelectedIndex = $idxSel
                [System.Windows.Forms.Application]::DoEvents()
                Start-Sleep -Milliseconds 500
                $fb = $script:Form.Bounds
                $bmp = New-Object System.Drawing.Bitmap -ArgumentList ([int]$fb.Width), ([int]$fb.Height)
                $g = [System.Drawing.Graphics]::FromImage($bmp)
                $g.CopyFromScreen($fb.X, $fb.Y, 0, 0, $bmp.Size)
                $bmp.Save((Join-Path $script:AppDir '_cat_closed.png'), [System.Drawing.Imaging.ImageFormat]::Png)
                $g.Dispose(); $bmp.Dispose()
                $script:CatBox.DroppedDown = $true
                [System.Windows.Forms.Application]::DoEvents()
                Start-Sleep -Milliseconds 900
                $bmp2 = New-Object System.Drawing.Bitmap -ArgumentList ([int]$fb.Width), ([int]$fb.Height)
                $g2 = [System.Drawing.Graphics]::FromImage($bmp2)
                $g2.CopyFromScreen($fb.X, $fb.Y, 0, 0, $bmp2.Size)
                $bmp2.Save((Join-Path $script:AppDir '_cat_open.png'), [System.Drawing.Imaging.ImageFormat]::Png)
                $g2.Dispose(); $bmp2.Dispose()
                $script:CatBox.DroppedDown = $false
                Write-Log ('TESTCAT ok sel=' + $script:CatBox.SelectedIndex + ' w=' + $script:CatBox.Width + ' itemh=' + $script:CatBox.ItemHeight + ' items=' + $script:CatBox.Items.Count)
            } catch { Write-Log ('TESTCAT ERR ' + $_.Exception.Message) }
            $script:ReallyExit = $true
            $script:Form.Close()
            [System.Windows.Forms.Application]::Exit()
        })
        $script:CatTestTimer.Start()
    }

    if ($TestBrowse) {
        # 浏览页自检：切到指定分区，等界面真正空闲后用短定时器轮询，再日志+截图（不能在加载的泵里等待，会死锁）
        $script:BrowseWaitTicks = 0
        $script:BrowseShotTimer = New-Object System.Windows.Forms.Timer
        $script:BrowseShotTimer.Interval = 1500
        $script:BrowseShotTimer.Add_Tick({
            $script:BrowseWaitTicks++
            if ((($script:BrowseBusy -or $script:BrowsePendingReset) -or @($script:ImgQueue).Count -gt 0) -and $script:BrowseWaitTicks -lt 40) { return }
            $script:BrowseShotTimer.Stop()
            try {
                Write-Log ('TESTBROWSE cat=' + $script:RootCatFilter + ' cards=' + @($script:BrowseCards).Count + ' status=' + $script:BrowseStatus.Text)
                Write-Log ('TESTBROWSE icons: ' + (($script:RootCatIcons.GetEnumerator() | ForEach-Object { $_.Key + '=' + (Split-Path -Leaf $_.Value) }) -join ' ; '))
                Write-Log ('TESTBROWSE ids: ' + (($script:RootCatNames) -join ',') + ' | ' + (($script:RootCatIds) -join ','))
                if ($TestMax) {
                    # 校验运行中缩放不会死循环：缩小→放大，量一下耗时
                    try {
                        $t1 = Get-Date
                        $script:Form.WindowState = [System.Windows.Forms.FormWindowState]::Normal
                        $script:Form.Size = New-Object System.Drawing.Size(1000, 700)
                        [System.Windows.Forms.Application]::DoEvents()
                        Start-Sleep -Milliseconds 300
                        $script:Form.WindowState = [System.Windows.Forms.FormWindowState]::Maximized
                        [System.Windows.Forms.Application]::DoEvents()
                        Start-Sleep -Milliseconds 500
                        Update-BrowseHeaderWidths
                        [System.Windows.Forms.Application]::DoEvents()
                        Write-Log ('TESTBROWSE resize-cycle secs=' + [math]::Round(((Get-Date) - $t1).TotalSeconds, 1) + ' hdrw=' + (@($script:BrowseHeaders) | Select-Object -First 1).Width + ' client=' + $script:BrowseFlow.ClientSize.Width)
                    } catch { Write-Log ('TESTBROWSE resize err ' + $_.Exception.Message) }
                }
                try {
                    $fb = $script:Form.Bounds
                    $bmp = New-Object System.Drawing.Bitmap -ArgumentList ([int]$fb.Width), ([int]$fb.Height)
                    $g = [System.Drawing.Graphics]::FromImage($bmp)
                    $g.CopyFromScreen($fb.X, $fb.Y, 0, 0, $bmp.Size)
                    $bmp.Save((Join-Path $script:AppDir ('_browse_' + ($TestBrowse -replace '[^A-Za-z0-9]', '') + '.png')), [System.Drawing.Imaging.ImageFormat]::Png)
                    $g.Dispose(); $bmp.Dispose()
                    Write-Log ('TESTBROWSE shot ' + $fb.Width + 'x' + $fb.Height)
                } catch { Write-Log ('TESTBROWSE shot err ' + $_.Exception.Message) }
                # 再模拟一次「加载更多」，核对追加与去重
                try {
                    Load-BrowsePage $false
                    Write-Log ('TESTBROWSE more cards=' + @($script:BrowseCards).Count + ' status=' + $script:BrowseStatus.Text)
                    $fb2 = $script:Form.Bounds
                    $bmp2 = New-Object System.Drawing.Bitmap -ArgumentList ([int]$fb2.Width), ([int]$fb2.Height)
                    $g2 = [System.Drawing.Graphics]::FromImage($bmp2)
                    $g2.CopyFromScreen($fb2.X, $fb2.Y, 0, 0, $bmp2.Size)
                    $bmp2.Save((Join-Path $script:AppDir ('_browseM_' + ($TestBrowse -replace '[^A-Za-z0-9]', '') + '.png')), [System.Drawing.Imaging.ImageFormat]::Png)
                    $g2.Dispose(); $bmp2.Dispose()
                    Write-Log 'TESTBROWSE more shot ok'
                } catch { Write-Log ('TESTBROWSE more err ' + $_.Exception.Message) }
            } catch {
                Write-Log ('TESTBROWSE ERR ' + $_.Exception.Message + ' @ ' + $_.InvocationInfo.PositionMessage)
            }
            $script:ReallyExit = $true
            $script:Form.Close()
            [System.Windows.Forms.Application]::Exit()
        })

        $script:BrowseTestTimer = New-Object System.Windows.Forms.Timer
        $script:BrowseTestTimer.Interval = 3500
        $script:BrowseTestTimer.Add_Tick({
            $script:BrowseTestTimer.Stop()
            try {
                if ($TestMax) {
                    $script:Form.WindowState = [System.Windows.Forms.FormWindowState]::Maximized
                    [System.Windows.Forms.Application]::DoEvents()
                    Start-Sleep -Milliseconds 400
                    Update-BrowseHeaderWidths
                }
                if ($script:TabBtn1) { $script:TabBtn1.PerformClick() }
                Load-RootCategories
                $idx = 0
                if ($TestBrowse -ne 'all') {
                    $i = [array]::IndexOf($script:RootCatNames, $TestBrowse)
                    if ($i -ge 0) { $idx = $i }
                }
                $script:PopulatingCats = $false
                Select-RootCat $idx
                $script:RootCatFilter = $script:RootCatNames[$idx]
                $script:BrowseInitialized = $true
                Load-BrowsePage $true
            } catch {
                Write-Log ('TESTBROWSE ERR ' + $_.Exception.Message + ' @ ' + $_.InvocationInfo.PositionMessage)
            }
            $script:BrowseShotTimer.Start()
        })
        $script:BrowseTestTimer.Start()
    }

    # 首次运行：补齐 XXMI 启动器 + 桌面快捷方式，并自动识别 Mods 目录
    if ($script:SettingsFileMissing) {
        try {
            $xxmi = Get-XxmiLauncherExe
            if (-not $xxmi) {
                $off = Get-XxmiOfflineAssets
                if ($off.Portable) {
                    Write-Log '首次运行：自动安装离线 XXMI…'
                    $null = Install-XxmiOffline ''
                    $xxmi = Get-XxmiLauncherExe
                }
            }
            if ($xxmi) {
                [void](New-XxmiDesktopShortcut $xxmi)
                Write-Log ('首次运行：XXMI 就绪 ' + $xxmi)
            }
        } catch { Write-Log ('首次运行自动安装 XXMI 失败: ' + $_.Exception.Message) }
    }

    # 每次启动都校正桌面快捷方式：旧版可能指向已失效的 Roaming 路径
    try {
        $xxmiForShortcut = Get-XxmiLauncherExe
        if ($xxmiForShortcut) { [void](New-XxmiDesktopShortcut $xxmiForShortcut) }
    } catch { Write-Log ('校正 XXMI 快捷方式失败: ' + $_.Exception.Message) }

    try {
        $syncedFromZzmi = Sync-ZzmiModsPathFromLauncher ([string]$script:Settings.launchGame.exe)
        if (-not $syncedFromZzmi) {
            $mp = [string]$script:Settings.modsPath
            $needFind = (-not $mp -or -not (Test-Path -LiteralPath $mp))
            if (-not $needFind) {
                try { $needFind = (@(Get-ChildItem -LiteralPath $mp -Force -ErrorAction Stop).Count -eq 0) } catch { $needFind = $true }
            }
            if ($needFind) {
                $found = Find-ModsFolder
                if ($found -and $found -ne $mp) {
                    $script:Settings.modsPath = $found
                    Save-Settings
                    Write-Log ('已自动识别 Mods 目录: ' + $found)
                }
            }
        }
    } catch { Write-Log ('自动识别 Mods 目录失败: ' + $_.Exception.Message) }

    Write-Log 'Entering Application.Run'
    if ($script:IntroStarted) {
        # 先把主窗体在幕布底下显示并画完，再掀幕布：淡出那一层就是真实界面
        try {
            if (-not $script:Form.Visible) { $script:Form.Show() }
            $script:Form.BringToFront()
            $script:Form.Activate()
            $script:Form.Update()
        } catch { Write-Log ('开场前显示主窗体失败: ' + $_.Exception.Message) }
        try { Show-ZzzIntro } catch { Write-Log ('开场异常: ' + $_.Exception.Message) }
    }
    # 全局 UI 异常兜底：任何界面线程异常只写日志，绝不闪退
    try { [System.Windows.Forms.Application]::add_ThreadException({ Write-Log ('UI线程异常: ' + $_.Exception.ToString()) }) } catch {}
    [System.Windows.Forms.Application]::Run($script:Form)
    Write-Log 'Application.Run returned, cleaning up'
    Unregister-Hotkey
    Remove-InstanceLock
    if ($script:Tray) { try { $script:Tray.Visible = $false; $script:Tray.Dispose() } catch {} }
}

function Resolve-AnimationPath([string]$path) {
    if ([string]::IsNullOrWhiteSpace($path)) { return '' }
    try {
        if ([IO.Path]::IsPathRooted($path)) {
            if (Test-Path -LiteralPath $path) { return [IO.Path]::GetFullPath($path) }
            return ''
        }
        $candidate = Join-Path $script:AppDir $path
        if (Test-Path -LiteralPath $candidate) { return [IO.Path]::GetFullPath($candidate) }
    } catch {}
    return ''
}

function Get-AnimationDefaults {
    $d = $script:DefaultSettings.animations
    $opening = @()
    foreach ($p in @($d.opening)) { $r = Resolve-AnimationPath ([string]$p); if ($r) { $opening += $r } }
    $launch = @()
    foreach ($p in @($d.launch)) { $r = Resolve-AnimationPath ([string]$p); if ($r) { $launch += $r } }
    return [pscustomobject]@{ opening = @($opening); launch = @($launch) }
}

function Get-AnimationInfo {
    $a = $script:Settings.animations
    $def = Get-AnimationDefaults
    $opening = @()
    $launch = @()
    foreach ($p in @($a.opening)) { $r = Resolve-AnimationPath ([string]$p); if ($r) { $opening += $r } }
    foreach ($p in @($a.launch)) { $r = Resolve-AnimationPath ([string]$p); if ($r) { $launch += $r } }
    if ($opening.Count -eq 0) { $opening = @($def.opening) }
    if ($launch.Count -eq 0) { $launch = @($def.launch) }
    return [pscustomobject]@{
        opening = @($opening)
        launch = @($launch)
        defaults = [pscustomobject]@{ opening = @($def.opening); launch = @($def.launch) }
    }
}

function Resolve-SceneWallpaperDir([string]$dir) {
    # 场景壁纸原生画质只存在于 scene.pkg 里；网页要自己解包渲染，就必须按需把包读出去。
    # 这里只放行管理器会扫描的那些壁纸来源，避免变成「任意路径读文件」的后门。
    if (-not $dir) { throw '缺少壁纸目录' }
    $full = [IO.Path]::GetFullPath($dir)
    if (-not (Test-Path -LiteralPath $full -PathType Container)) { throw ('壁纸目录不存在: ' + $full) }
    $allowed = $false
    if ($full -match '(?i)[\\/]steamapps[\\/]workshop[\\/]content[\\/]431960([\\/]|$)') { $allowed = $true }
    if ($full -match '(?i)[\\/]wallpaper[_ -]?engine[\\/]projects([\\/]|$)') { $allowed = $true }
    foreach ($own in @((Join-Path $script:AppDir 'wallpapers'), (Join-Path $script:AppDir 'workshop'))) {
        try { $ownFull = [IO.Path]::GetFullPath($own).TrimEnd('\', '/') + '\' } catch { continue }
        if ($full.TrimEnd('\', '/').StartsWith($ownFull.TrimEnd('\'), [StringComparison]::OrdinalIgnoreCase)) { $allowed = $true }
    }
    if (-not $allowed) { throw ('不在允许的壁纸目录里: ' + $full) }
    if (-not (Test-Path -LiteralPath (Join-Path $full 'project.json') -PathType Leaf)) { throw ('不是壁纸项目目录（缺 project.json）: ' + $full) }
    return $full
}

function Get-WallpaperLibrary {
    # 壁纸库与 MOD 列表拆开：MOD 区不再被 300+ 个创意工坊项目的 JSON 扫描拖慢。
    param([switch]$Force)
    if (-not $Force -and $script:WallpaperCache -and $script:WallpaperCache.Data -and
        ((Get-Date) - $script:WallpaperCache.At).TotalSeconds -lt 90) {
        return @($script:WallpaperCache.Data)
    }
    $wallpapers = @()
    try {
        $weItems = @(Get-WallpaperEngineProjects | Select-Object -First 600 | ForEach-Object {
                # 场景壁纸的原生画面在 scene.pkg 里（preview.gif 往往只有一两百像素），
                # 网页要拿 WebGL 引擎自己解包渲染就得知道包在哪、多大。
                $pkgPath = ''
                $pkgSize = [long]0
                if ($_.Dir) {
                    # 原生画面在包里：场景是 scene.pkg，WE 的「GIF 背景」是 gifscene.pkg（preview.gif 只有一两百像素）。
                    $cand = Join-Path ([string]$_.Dir) 'scene.pkg'
                    if (-not (Test-Path -LiteralPath $cand -PathType Leaf)) { $cand = Join-Path ([string]$_.Dir) 'gifscene.pkg' }
                    if (Test-Path -LiteralPath $cand -PathType Leaf) {
                        $pkgPath = [string]$cand
                        try { $pkgSize = [long](Get-Item -LiteralPath $cand).Length } catch { $pkgSize = [long]0 }
                    }
                }
                [pscustomobject]@{
                    title = $_.Title; kind = $_.Kind; gif = [bool]$_.Gif; type = $_.Type; file = $_.File; preview = $_.Preview; thumb = $_.Thumb
                    id = $_.Id; rating = $_.Rating; orientation = $_.Orientation; width = $_.PreviewW; height = $_.PreviewH
                    realW = [int]$_.RealW; realH = [int]$_.RealH; native = [bool]$_.Native
                    tags = @($_.Tags); source = $_.Source; props = @($_.Props)
                    dir = [string]$_.Dir; pkg = $pkgPath; hasPkg = [bool]($pkgPath -ne ''); pkgSize = $pkgSize
                }
            })
        $custom = @(Get-CustomWallpaperProjects | ForEach-Object {
                $pkgPath = ''
                $pkgSize = [long]0
                if ($_.Dir) {
                    # 原生画面在包里：场景是 scene.pkg，WE 的「GIF 背景」是 gifscene.pkg（preview.gif 只有一两百像素）。
                    $cand = Join-Path ([string]$_.Dir) 'scene.pkg'
                    if (-not (Test-Path -LiteralPath $cand -PathType Leaf)) { $cand = Join-Path ([string]$_.Dir) 'gifscene.pkg' }
                    if (Test-Path -LiteralPath $cand -PathType Leaf) {
                        $pkgPath = [string]$cand
                        try { $pkgSize = [long](Get-Item -LiteralPath $cand).Length } catch { $pkgSize = [long]0 }
                    }
                }
                [pscustomobject]@{
                    title = $_.Title; kind = $_.Kind; gif = [bool]$_.Gif; type = $_.Type; file = $_.File; preview = $_.Preview
                    thumb = $(if ($_.Gif) { [string]$_.Preview } else { Get-StaticWallpaperThumb $_.Preview })
                    id = $_.Id; rating = $_.Rating; orientation = $_.Orientation; width = $_.PreviewW; height = $_.PreviewH
                    realW = [int]$_.RealW; realH = [int]$_.RealH; native = [bool]$_.Native
                    tags = @($_.Tags); source = $_.Source; props = @($_.Props)
                    dir = [string]$_.Dir; pkg = $pkgPath; hasPkg = [bool]($pkgPath -ne ''); pkgSize = $pkgSize
                }
            })
        # 自定义导入和 Wallpaper Engine 可能把同一项目各枚举一次；按创意工坊 ID 去重。
        # 不能用 file/preview 去重：几百个 scene 项目共用 scene.json、preview.gif，会把不同作品误删。
        $seenWall = @{}
        $merged = New-Object System.Collections.ArrayList
        foreach ($wp in @($custom + $weItems)) {
            if (-not $wp) { continue }
            $key = if ($wp.id) { 'id:' + ([string]$wp.id).Trim().ToLowerInvariant() } elseif ($wp.file) { 'file:' + ([string]$wp.file).ToLowerInvariant() } else { 'title:' + ([string]$wp.title).ToLowerInvariant() }
            if ($seenWall.ContainsKey($key)) { continue }
            $seenWall[$key] = $true
            [void]$merged.Add($wp)
        }
        # 磁盘上只认完整项目；清单里其余编号补成「待下载」卡片，避免壁纸库只剩几张。
        # 这一步依赖网络和 Steam 清单，单独兜底：失败时至少保留本地能用的壁纸。
        $wallpapers = @($merged)
        try {
            $haveIds = @{}
            foreach ($wp in @($merged)) { if ($wp.id) { $haveIds[([string]$wp.id).Trim().ToLowerInvariant()] = $true } }
            $manifest = @(Get-SteamWorkshopManifest)
            $missing = @($manifest | Where-Object { $_.Id -and -not $haveIds.ContainsKey(([string]$_.Id).Trim().ToLowerInvariant()) })
            if ($missing.Count -gt 0) {
                $details = Get-SteamWorkshopDetails @($missing | ForEach-Object { [string]$_.Id })
                foreach ($m in $missing) {
                    $wid = [string]$m.Id
                    $d = $null
                    if ($details.ContainsKey($wid)) { $d = $details[$wid] }
                    $title = if ($d -and $d.title) { [string]$d.title } else { '创意工坊壁纸 ' + $wid }
                    $prev = if ($d) { [string]$d.preview } else { '' }
                    [void]$merged.Add([pscustomobject]@{
                            title = $title; kind = 'missing'; gif = $false; type = 'scene'; file = ''; preview = $prev
                            thumb = $prev; id = $wid; rating = 'unrated'; orientation = 'unknown'; width = 0; height = 0
                            tags = @(); source = 'steam'; props = @(); installed = $false
                            size = [int64]$m.Size; partial = ([string]$m.State -eq 'partial')
                        })
                }
                $wallpapers = @($merged)
            }
        } catch { Write-Log ('读取创意工坊清单失败: ' + $_.Exception.Message) }
    } catch { Write-Log ('导出壁纸库失败: ' + $_.Exception.Message) }
    $script:WallpaperCache = @{ At = (Get-Date); Data = @($wallpapers) }
    return @($wallpapers)
}

function Get-KnownGbIcon([string]$FolderName) {
    $base = Get-BaseName $FolderName
    # 这个玩家目录名带一个弯引号，按前缀归一化，避免脚本编码影响匹配。
    if ($base -like 'zhuli*') { $base = 'zhuli' }
    $map = @{
        '伤害数字优化' = @{ id = 703295; name = '以万为单位的伤害数字mod'; author = 'whicheart'; thumb = 'https://images.gamebanana.com/img/ss/mods/220-90_6a7c71c92d548.jpg' }
        '先保存再下载头像改影画3.4' = @{ id = 735935; name = 'Agent M6 Select Portraits.'; author = 'Rodnii'; thumb = 'https://images.gamebanana.com/img/ss/mods/220-90_6aeca5f51b9a0.jpg' }
        '隐藏uid' = @{ id = 658778; name = 'Hide UID 2.6'; author = 'Squeebus'; thumb = 'https://images.gamebanana.com/img/ss/mods/220-90_69aed215e7278.jpg' }
        'Blell' = @{ id = 619073; name = 'Belle Undressed: Outfit Customization & Nude Mod'; author = 'RenKamui'; thumb = 'https://images.gamebanana.com/img/ss/mods/220-90_68c0520e318fc.jpg' }
        'Eous Begone' = @{ id = 752531; name = 'Eous Begone'; author = 'Xsolaris'; thumb = 'https://images.gamebanana.com/img/ss/mods/220-90_6b16d163b8b74.jpg' }
        'LUOLI' = @{ id = 552736; name = 'Nekomata Leotard Top'; author = 'SonicHakeem'; thumb = 'https://images.gamebanana.com/img/ss/mods/220-90_67247a9550c8c.jpg' }
        'niko' = @{ id = 564149; name = 'Nicole Amillion'; author = 'FleurNaive'; thumb = 'https://images.gamebanana.com/img/ss/mods/220-90_6769ab11972ec.jpg' }
        'qinyi' = @{ id = 586745; name = 'Qinyi Bottom Heavy - Clothing Break(NSFW)+(SFW)'; author = 'Silver Taurus'; thumb = 'https://images.gamebanana.com/img/ss/mods/220-90_67fa5e99b25cb.jpg' }
        'RabbitFX' = @{ id = 531649; name = 'ZZMI RabbitFX - Glow FX + Censor Remover'; author = 'caverabbit'; thumb = 'https://images.gamebanana.com/img/ss/mods/220-90_66a8054aa3360.jpg' }
        'shuni' = @{ id = 751901; name = 'Dracaene_Pearl Cove'; author = 'SparxieS'; thumb = 'https://images.gamebanana.com/img/ss/mods/220-90_6b1550f9aa645.jpg' }
        'shushu' = @{ id = 561629; name = 'Jane Doe Succubus Multitoggle V3'; author = 'lewdlad'; thumb = 'https://images.gamebanana.com/img/ss/mods/220-90_6a8b787e4def4.jpg' }
        'wallpaper' = @{ id = 710452; name = 'Jane Doe wallpaper'; author = 'Bogdy_01'; thumb = 'https://images.gamebanana.com/img/ss/mods/220-90_6a907942433cc.jpg' }
        'zhuli' = @{ id = 742422; name = 'ZhuyuanLEDSpirals'; author = 'npcXinYin'; thumb = 'https://images.gamebanana.com/img/ss/mods/220-90_6afde9ca2873a.jpg' }
    }
    if ($map.ContainsKey($base)) { return $map[$base] }
    return $null
}

function Get-GbIconMatchKey([string]$Text) {
    if (-not $Text) { return '' }
    return ($Text.ToLowerInvariant() -replace '[\W_]', '')
}

function Sync-LocalModIcons {
    param([string[]]$Folders = @())
    Initialize-ModClassMaps
    $results = @()
    $changed = $false
    $rows = @()
    $needIds = @()
    foreach ($d in @(Get-InstalledMods)) {
        $folder = [string]$d.Name
        $base = Get-BaseName $folder
        if ($Folders.Count -gt 0 -and $Folders -notcontains $folder -and $Folders -notcontains $base) { continue }
        $existing = Resolve-ModMeta $folder
        $mid = 0
        try { if ($existing -and [int]::TryParse([string]$existing.modId, [ref]$mid) -and $mid -gt 0) { } } catch { $mid = 0 }
        $inCatalog = $false
        foreach ($c in $script:Catalog) { if ($c.folder -eq $existing.folder) { $inCatalog = $true; break } }
        if ($mid -gt 0 -and $inCatalog -and -not $existing.gbRoot -and -not $script:KnownGbClassById.ContainsKey([string]$mid)) { $needIds += $mid }
        $rows += @{ d = $d; base = $base; folder = $folder; existing = $existing; mid = $mid; inCatalog = $inCatalog }
    }
    $fetched = @{}
    try { $fetched = Get-GbModCategories @($needIds) } catch { Write-Log ('GameBanana 分类批次失败: ' + $_.Exception.Message) }
    foreach ($row in $rows) {
        $d = $row.d; $base = [string]$row.base; $folder = [string]$row.folder
        $existing = $row.existing; $mid = [int]$row.mid; $inCatalog = [bool]$row.inCatalog
        $clsData = $null
        if ($mid -gt 0) {
            if ($script:KnownGbClassById.ContainsKey([string]$mid)) { $clsData = $script:KnownGbClassById[[string]$mid] }
            elseif ($existing -and $existing.gbRoot) { $clsData = @{ root = [string]$existing.gbRoot; cat = [string]$existing.gbCategory } }
            elseif ($fetched.ContainsKey([int]$mid)) { $clsData = $fetched[[int]$mid] }
        }
        if ($clsData -and $inCatalog) {
            if ([string]$existing.gbRoot -ne [string]$clsData.root -or [string]$existing.gbCategory -ne [string]$clsData.cat) {
                Set-ModClassFields $existing ([string]$clsData.root) ([string]$clsData.cat)
                $changed = $true
            }
        }
        $info = Get-ModClassInfo $existing $folder
        if ($existing -and $existing.iconUrl -and $mid -gt 0) {
            $results += [pscustomobject]@{ folder = $folder; matched = $true; id = $mid; name = [string]$existing.name; author = [string]$existing.author; icon = [string]$existing.iconUrl; group = [string]$info.group; groupLabel = [string]$info.groupLabel; categoryRoot = [string]$info.categoryRoot; categoryLeaf = [string]$info.categoryLeaf; characterKey = [string]$info.characterKey; character = [string]$info.character; classified = [bool]$info.classified }
            continue
        }
        $known = Get-KnownGbIcon $folder
        if (-not $known -and $base -notin @('-0CharUPD', 'MiscUPD', 'Jane Doe')) {
            # 新 MOD 只接受名称完全一致的单个结果，不用“相似角色”猜封面。
            try {
                $normalized = Get-GbIconMatchKey $base
                $candidates = @(Get-GbFeedItems 1 'default' $base 0 'all')
                $exact = @($candidates | Where-Object { (Get-GbIconMatchKey ([string]$_.name)) -eq $normalized -and $_.thumb })
                if ($exact.Count -eq 1) {
                    $g = $exact[0]
                    $known = @{ id = [int]$g.id; name = [string]$g.name; author = [string]$g.author; thumb = [string]$g.thumb }
                }
            } catch { Write-Log ('GameBanana 图标匹配失败: ' + $base + ' · ' + $_.Exception.Message) }
        }
        if (-not $known -or -not $known.thumb) {
            $results += [pscustomobject]@{ folder = $folder; matched = $false; id = 0; name = [string]$base; author = ''; icon = ''; group = [string]$info.group; groupLabel = [string]$info.groupLabel; categoryRoot = [string]$info.categoryRoot; categoryLeaf = [string]$info.categoryLeaf; characterKey = [string]$info.characterKey; character = [string]$info.character; classified = [bool]$info.classified }
            continue
        }
        $newMid = [int]$known.id
        $entryClass = $clsData
        if (-not $entryClass) {
            if ($script:KnownGbClassById.ContainsKey([string]$newMid)) { $entryClass = $script:KnownGbClassById[[string]$newMid] }
            elseif ($fetched.ContainsKey($newMid)) { $entryClass = $fetched[$newMid] }
        }
        $entry = [pscustomobject]@{
            folder = $base; name = [string]$known.name; author = [string]$known.author
            source = 'GameBanana'; url = ('https://gamebanana.com/mods/' + [int]$known.id)
            category = ''; desc = ''; modId = $newMid; icon = ''; iconUrl = [string]$known.thumb
            iconSyncedAt = (Get-Date).ToString('s')
        }
        if ($entryClass) { Set-ModClassFields $entry ([string]$entryClass.root) ([string]$entryClass.cat) }
        Set-CatalogEntry $entry $false
        $changed = $true
        $info2 = Get-ModClassInfo $entry $folder
        $results += [pscustomobject]@{ folder = $folder; matched = $true; id = $newMid; name = [string]$known.name; author = [string]$known.author; icon = [string]$known.thumb; group = [string]$info2.group; groupLabel = [string]$info2.groupLabel; categoryRoot = [string]$info2.categoryRoot; categoryLeaf = [string]$info2.categoryLeaf; characterKey = [string]$info2.characterKey; character = [string]$info2.character; classified = [bool]$info2.classified }
    }
    if ($changed) { Save-Catalog }
    return @($results)
}

function Get-ModSizeCacheFile { return (Join-Path $script:AppDir 'cache\mod-sizes.json') }
function Read-ModSizeCache {
    if ($null -ne $script:ModSizeDisk) { return $script:ModSizeDisk }
    $m = @{}
    try {
        $p = Get-ModSizeCacheFile
        if (Test-Path -LiteralPath $p) {
            $o = Get-Content -LiteralPath $p -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($k in $o.PSObject.Properties) { $m[[string]$k.Name] = @{ Stamp = [long]$k.Value.t; Size = [long]$k.Value.s } }
        }
    } catch {}
    $script:ModSizeDisk = $m
    return $script:ModSizeDisk
}
function Save-ModSizeCache {
    if (-not $script:ModSizeDirty -or $null -eq $script:ModSizeDisk) { return }
    try {
        $o = @{}
        foreach ($k in @($script:ModSizeDisk.Keys)) { $o[$k] = @{ t = [long]$script:ModSizeDisk[$k].Stamp; s = [long]$script:ModSizeDisk[$k].Size } }
        $f = Get-ModSizeCacheFile
        $dir = Split-Path -Parent $f
        if (-not (Test-Path -LiteralPath $dir)) { $null = New-Item -ItemType Directory -Path $dir -Force }
        Write-Utf8NoBom $f ($o | ConvertTo-Json -Depth 4 -Compress)
        $script:ModSizeDirty = $false
    } catch { Write-Log ('MOD 大小缓存保存失败: ' + $_.Exception.Message) }
}

function Get-ModDirectorySize {
    param([string]$Path)
    $key = $Path.ToLowerInvariant()
    $stamp = 0L
    try { $stamp = (Get-Item -LiteralPath $Path -Force).LastWriteTimeUtc.Ticks } catch {}
    $cache = Read-ModSizeCache
    if ($cache.ContainsKey($key)) {
        $e = $cache[$key]
        if ([long]$e.Stamp -eq $stamp) { return [long]$e.Size }
    }
    $sum = [long]0
    try {
        $di = New-Object System.IO.DirectoryInfo($Path)
        foreach ($f in $di.EnumerateFiles('*', [IO.SearchOption]::AllDirectories)) { $sum += [long]$f.Length }
    } catch {}
    $cache[$key] = @{ Stamp = $stamp; Size = $sum }
    $script:ModSizeDirty = $true
    return $sum
}

# 玩家自定义 MOD 分组：只保存逻辑归属，不移动 MOD 文件；键统一去掉 DISABLED 前缀。
function Get-CustomModGroups {
    if (-not $script:Settings.customModGroups) { $script:Settings.customModGroups = @() }
    return @($script:Settings.customModGroups | Where-Object { $_ -and $_.id -and $_.name })
}
function Get-CustomModGroup([string]$GroupId) {
    return @(Get-CustomModGroups | Where-Object { [string]$_.id -eq $GroupId } | Select-Object -First 1)
}
function Get-CustomModAssignment([string]$FolderName) {
    $key = (Get-BaseName $FolderName).ToLowerInvariant()
    $map = $script:Settings.customModAssignments
    if ($null -eq $map) { return '' }
    if ($map -is [Collections.IDictionary]) {
        if ($map.Contains($key)) { return [string]$map[$key] }
    } else {
        $p = $map.PSObject.Properties[$key]
        if ($p) { return [string]$p.Value }
    }
    return ''
}
function Set-CustomModAssignment([string]$FolderName, [string]$GroupId) {
    $key = (Get-BaseName $FolderName).ToLowerInvariant()
    if (-not ($script:Settings.customModAssignments -is [Collections.IDictionary])) { $script:Settings.customModAssignments = @{} }
    if ($GroupId) { $script:Settings.customModAssignments[$key] = $GroupId }
    else { $script:Settings.customModAssignments.Remove($key) }
}
function Save-CustomModGroupIcon([string]$Source, [string]$GroupId, [string]$Current = '') {
    if ([string]::IsNullOrWhiteSpace($Source)) { return '' }
    if ($Current -and $Source -eq $Current) { return $Current }
    if (-not (Test-Path -LiteralPath $Source -PathType Leaf)) { throw '找不到分类头像图片' }
    $ext = [IO.Path]::GetExtension($Source).ToLowerInvariant()
    if ($ext -notin '.png', '.jpg', '.jpeg', '.webp', '.gif', '.ico') { throw '分类头像仅支持 PNG / JPG / WebP / GIF / ICO' }
    if ((Get-Item -LiteralPath $Source).Length -gt 10485760) { throw '分类头像不能超过 10 MB' }
    $dir = Join-Path $script:AppDir 'cache\custom-groups'
    if (-not (Test-Path -LiteralPath $dir)) { $null = New-Item -ItemType Directory -Path $dir -Force }
    $dest = Join-Path $dir ($GroupId + $ext)
    Copy-Item -LiteralPath $Source -Destination $dest -Force
    # 同组换格式时清掉旧扩展名，避免留下无用的头像副本。
    foreach ($old in @(Get-ChildItem -LiteralPath $dir -File -ErrorAction SilentlyContinue | Where-Object { $_.BaseName -eq $GroupId -and $_.FullName -ne $dest })) {
        Remove-Item -LiteralPath $old.FullName -Force -ErrorAction SilentlyContinue
    }
    return $dest
}
function Remove-CustomModGroupIcon([string]$GroupId) {
    $dir = Join-Path $script:AppDir 'cache\custom-groups'
    if (Test-Path -LiteralPath $dir) {
        foreach ($f in @(Get-ChildItem -LiteralPath $dir -File -ErrorAction SilentlyContinue | Where-Object { $_.BaseName -eq $GroupId })) {
            Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue
        }
    }
}
function Get-UiSnapshot {
    param([switch]$IncludeWallpapers)
    # WebView2 网页壳的数据源：已安装 MOD + 当前背景；壁纸库按需单独加载。
    $allDirs = @(Get-InstalledMods)
    # 不把空壳目录、壁纸视频目录混进 MOD 列表（只隐藏，不删除磁盘文件）。
    $dirs = @($allDirs | Where-Object { Test-ModFolderDisplayable $_.FullName })
    $hiddenJunk = [int]($allDirs.Count - $dirs.Count)
    $sig = Get-ScanSignature $dirs
    $notes = $null
    try { $notes = Read-NotesCache $sig } catch {}
    $mods = @()
    foreach ($d in $dirs) {
        $meta = Resolve-ModMeta $d.Name
        $on = [bool](Get-ModEnabled $d)
        $note = ''
        if ($notes) {
            if ($notes.ContainsKey($d.Name)) { $note = [string]$notes[$d.Name] }
            elseif ($notes.ContainsKey((Get-BaseName $d.Name))) { $note = [string]$notes[(Get-BaseName $d.Name)] }
        }
        if (-not $note -and $meta.obsolete) { $note = '作者标记已失效' }
        $icon = ''
        try {
            if ([string]$meta.iconUrl -match '^https://(images\.)?gamebanana\.com/') { $icon = [string]$meta.iconUrl }
            else { $icon = [string](Get-ModIconPath $meta $d.FullName) }
        } catch {}
        if (-not $icon) {
            try {
                $imgs = @(Get-ChildItem -LiteralPath $d.FullName -File -ErrorAction SilentlyContinue |
                    Where-Object { $_.Extension -in '.png', '.jpg', '.jpeg', '.webp' } |
                    Sort-Object Length -Descending)
                if ($imgs.Count -gt 0) { $icon = [string]$imgs[0].FullName }
                else {
                    $sub = @(Get-ChildItem -LiteralPath $d.FullName -Directory -ErrorAction SilentlyContinue |
                        Where-Object { $_.Name -match '^(preview|Preview|screenshot|Screenshot|thumb|Thumb)' } | Select-Object -First 1)
                    if ($sub.Count -gt 0) {
                        $imgs2 = @(Get-ChildItem -LiteralPath $sub[0].FullName -File -ErrorAction SilentlyContinue |
                            Where-Object { $_.Extension -in '.png', '.jpg', '.jpeg', '.webp' } | Sort-Object Length -Descending)
                        if ($imgs2.Count -gt 0) { $icon = [string]$imgs2[0].FullName }
                    }
                }
            } catch {}
        }
        # 文件大小由 modSizes 命令在首屏显示后再算，避免大 MOD 阻塞列表和图标。
        $size = 0
        $cls = Get-ModClassInfo $meta $d.Name
        $customGroupId = Get-CustomModAssignment $d.Name
        $customGroup = if ($customGroupId) { Get-CustomModGroup $customGroupId | Select-Object -First 1 } else { $null }
        $customGroupLabel = if ($customGroup) { [string]$customGroup.name } else { '' }
        $mods += [pscustomobject]@{
            name = $(if ($meta.name) { [string]$meta.name } else { $d.Name })
            customGroupId = $customGroupId
            customGroupLabel = $customGroupLabel
            dir = [string]$d.FullName
            folder = [string]$d.Name
            author = [string]$meta.author
            source = [string]$meta.source
            category = [string]$meta.category
            group = [string]$cls.group
            groupLabel = [string]$cls.groupLabel
            categoryRoot = [string]$cls.categoryRoot
            categoryLeaf = [string]$cls.categoryLeaf
            characterKey = [string]$cls.characterKey
            character = [string]$cls.character
            classified = [bool]$cls.classified
            enabled = $on
            note = $note
            icon = [string]$icon
            size = $size
        }
    }
    $wallpapers = if ($IncludeWallpapers) { @(Get-WallpaperLibrary) } else { @() }
    $bgKind = [string]$script:BgKind
    $bgPath = [string]$script:BgPath
    $bgScrim = [int]$script:BgScrim
    $bgObj = $null
    try {
        $bgFile = Join-Path $script:AppDir 'webui-bg.json'
        if (Test-Path -LiteralPath $bgFile) {
            $bgSaved = Get-Content -LiteralPath $bgFile -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($bgSaved.kind) { $bgKind = [string]$bgSaved.kind }
            if ($bgSaved.path) { $bgPath = [string]$bgSaved.path }
            if ($bgSaved.scrim -ne $null) { $bgScrim = [int]$bgSaved.scrim }
            $bgObj = $bgSaved
        }
    } catch {}
    if (-not $bgObj) {
        $bgObj = [pscustomobject]@{
            kind = $bgKind; path = $bgPath; scrim = $bgScrim; title = ''
            blur = 0; brightness = 100; contrast = 100; saturation = 100
            fit = 'cover'; flip = $false; posX = 0; posY = 0; zoom = 100; opacity = 100
            sound = $false; volume = 80
            glass = [pscustomobject]@{ enabled = $true; preset = 'balanced'; radius = 14; fidelity = 80; accent = '#67DCE7'; color = '#0D1524'; theme = 'pure' }
            playback = [pscustomobject]@{ transition = 'fade'; transitionMs = 1800; rotation = $false; rotationMin = 10; rate = 1; pauseHidden = $true; customDir = '' }
        }
    }
    $snap = [pscustomobject]@{
        generatedAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        background = $bgObj
        animations = Get-AnimationInfo
        customModGroups = @(Get-CustomModGroups)
        mods = $mods
        hiddenJunk = $hiddenJunk
    }
    if ($IncludeWallpapers) {
        $snap | Add-Member -NotePropertyName wallpapers -NotePropertyValue @($wallpapers) -Force
    }
    return $snap
}

function Write-BridgeLog($msg) {
    # 桥接诊断日志：出问题（例如网页端报“后端没有响应”）时先看这个文件。
    try {
        $f = Join-Path $script:AppDir 'webui-bridge.log'
        try {
            if ((Test-Path -LiteralPath $f) -and ((Get-Item -LiteralPath $f).Length -gt 262144)) { Remove-Item -LiteralPath $f -Force }
        } catch {}
        $nl = [string][char]13 + [string][char]10
        $line = ((Get-Date).ToString('HH:mm:ss.fff')) + ' ' + [string]$msg + $nl
        [IO.File]::AppendAllText($f, $line, (New-Object System.Text.UTF8Encoding($false)))
    } catch {}
}

function Send-UiReply($obj) {
    try {
        $line = $obj | ConvertTo-Json -Depth 8 -Compress
        [Console]::Out.WriteLine($line)
        [Console]::Out.Flush()
    } catch {
        # 序列化失败也必须回一个包：否则网页端会一直等到 45 秒超时（表现为“后端没有响应”）
        try { Write-BridgeLog ('reply-fail ' + $_.Exception.Message) } catch {}
        $fid = 0
        try { if ($obj -and $obj.PSObject.Properties['id']) { $fid = [int]$obj.id } } catch {}
        try {
            [Console]::Out.WriteLine('{"id":' + $fid + ',"ok":false,"error":"reply serialize failed"}')
            [Console]::Out.Flush()
        } catch {}
    }
}

# ============================================================================
# 1.4.0 异步作业 / 翻译 worker / 自检诊断
# ============================================================================

# ============================================================================
# 1.4.7 应用自动更新（追踪 GitHub 发布 -> 后台下载 -> 静默覆盖 -> 启动显示更新说明）
# ============================================================================

function ConvertTo-VersionKey([string]$Version) {
    $v = [string]$Version
    if (-not $v) { return '' }
    $m = [regex]::Match($v, '\d+(\.\d+)+')
    if (-not $m.Success) { return '' }
    $parts = @()
    foreach ($p in ($m.Value -split '\.')) {
        $n = 0
        if ([int]::TryParse($p, [ref]$n)) { $parts += $n } else { $parts += 0 }
    }
    while ($parts.Count -gt 1 -and $parts[$parts.Count - 1] -eq 0) { $parts = @($parts[0..($parts.Count - 2)]) }
    return ($parts -join '.')
}

function Test-VersionNewer([string]$A, [string]$B) {
    $ka = ConvertTo-VersionKey $A
    $kb = ConvertTo-VersionKey $B
    if (-not $ka) { return $false }
    if (-not $kb) { return $true }
    $pa = @($ka -split '\.' | ForEach-Object { [int]$_ })
    $pb = @($kb -split '\.' | ForEach-Object { [int]$_ })
    $n = [Math]::Max($pa.Count, $pb.Count)
    for ($i = 0; $i -lt $n; $i++) {
        $x = 0; $y = 0
        if ($i -lt $pa.Count) { $x = $pa[$i] }
        if ($i -lt $pb.Count) { $y = $pb[$i] }
        if ($x -gt $y) { return $true }
        if ($x -lt $y) { return $false }
    }
    return $false
}

function Select-AppReleaseNotes([string]$Body, [string]$Version) {
    if (-not $Body) { return '' }
    $text = ([string]$Body) -replace "`r`n", "`n"
    $v = [regex]::Escape([string]$Version)
    $m = [regex]::Match($text, '(?im)^##\s*v?' + $v + '\b[^\n]*\n')
    if (-not $m.Success) { return '' }
    $rest = $text.Substring($m.Index + $m.Length)
    $next = [regex]::Match($rest, '(?im)^##\s+v?\d+(\.\d+)+')
    if ($next.Success) { $rest = $rest.Substring(0, $next.Index) }
    $rest = $rest.Trim()
    if ($rest.Length -gt 20000) { $rest = $rest.Substring(0, 20000) + '...' }
    return $rest
}

function ConvertTo-AppUpdateRelease($Release, [string]$Current = '') {
    if (-not $Release) { throw 'APP_UPDATE_CHECK_FAILED|GitHub 返回的发布信息为空' }
    $tag = [string]$Release.tag_name
    $version = $tag.TrimStart('v', 'V')
    if (-not (ConvertTo-VersionKey $version)) { throw 'APP_UPDATE_CHECK_FAILED|无法识别发布版本号：' + $tag }
    $asset = $null
    foreach ($a in @($Release.assets)) {
        $nm = [string]$a.name
        if ($nm -match '^ZZZModManager-Setup-\d+(\.\d+)+\.exe$') { $asset = $a; break }
    }
    if (-not $asset) { throw 'APP_UPDATE_ASSET_MISSING|最新发布里没有找到 ZZZModManager-Setup-*.exe 安装包' }
    $digest = [string]$asset.digest
    $m = [regex]::Match($digest, '^sha256:([0-9a-fA-F]{64})$')
    if (-not $m.Success) { throw 'APP_UPDATE_NO_DIGEST|GitHub 没有提供安装包的 SHA-256 校验值' }
    $sha = $m.Groups[1].Value.ToLower()
    $size = [long]$asset.size
    if ($size -le 0) { throw 'APP_UPDATE_CHECK_FAILED|安装包大小异常' }
    $body = [string]$Release.body
    $notes = Select-AppReleaseNotes $body $version
    $title = [string]$Release.name
    if (-not $title) { $title = '绝区零 MOD 管理器 v' + $version }
    return [pscustomobject]@{
        version = $version; tag = $tag; title = $title; publishedAt = [string]$Release.published_at
        body = $body; notes = $notes; pageUrl = [string]$Release.html_url
        assetName = [string]$asset.name; assetUrl = [string]$asset.browser_download_url
        assetSize = $size; assetSha256 = $sha
    }
}

function Get-AppUpdateCacheDir {
    $dir = Join-Path (Get-ZzzCacheDir) 'update'
    try { if (-not (Test-Path -LiteralPath $dir)) { $null = New-Item -ItemType Directory -Path $dir -Force } } catch {}
    return $dir
}

function Get-AppUpdateDefaults {
    return [pscustomobject]@{
        schema = 1
        lastCheckAt = ''
        lastCheckError = ''
        latest = $null
        downloaded = $null
        autoCheck = $true
        autoDownload = $true
        pending = $null
        lastApply = $null
        lastShownVersion = ''
        lastDownloadError = ''
        lastDownloadErrorAt = ''
    }
}

function Get-AppUpdateState {
    $s = Get-AppUpdateDefaults
    $f = Join-Path $script:AppDir 'update-state.json'
    if (Test-Path -LiteralPath $f) {
        try {
            $j = Get-Content -LiteralPath $f -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($j) {
                foreach ($p in $s.PSObject.Properties) {
                    $jp = $j.PSObject.Properties[$p.Name]
                    if ($jp -and ($null -ne $jp.Value)) { $p.Value = $jp.Value }
                }
            }
        } catch {}
    }
    $s.schema = 1
    $s.autoCheck = [bool]$s.autoCheck
    $s.autoDownload = [bool]$s.autoDownload
    return $s
}

function Save-AppUpdateState($State) {
    $f = Join-Path $script:AppDir 'update-state.json'
    $tmp = $f + '.tmp'
    $enc = New-Object System.Text.UTF8Encoding($false)
    [IO.File]::WriteAllText($tmp, ($State | ConvertTo-Json -Depth 12), $enc)
    Move-Item -LiteralPath $tmp -Destination $f -Force
}

function Get-AppUpdateRunningJob([string[]]$Commands = @()) {
    $found = $null
    try {
        if (-not $script:UiJobs) { return $null }
        foreach ($j in @($script:UiJobs.Values)) {
            if ($j.done -or -not $j.hidden) { continue }
            if ($Commands.Count -gt 0 -and ($Commands -notcontains [string]$j.cmd)) { continue }
            $found = $j
            break
        }
    } catch {}
    return $found
}

function Invoke-AppUpdateDownloadAsset($A) {
    $version = [string]$A.version
    $url = [string]$A.url
    $size = [long]$A.size
    $sha = ([string]$A.sha256).ToLower()
    $assetName = [string]$A.assetName
    if (-not $assetName) { throw 'APP_UPDATE_DOWNLOAD_FAILED|下载参数不完整，请重新检查更新' }
    if (-not $version -or -not $url -or $size -le 0 -or -not ($sha -match '^[0-9a-f]{64}$')) { throw 'APP_UPDATE_DOWNLOAD_FAILED|下载参数不完整，请重新检查更新' }
    $dir = Join-Path (Get-AppUpdateCacheDir) $version
    try { if (-not (Test-Path -LiteralPath $dir)) { $null = New-Item -ItemType Directory -Path $dir -Force } } catch { throw ('APP_UPDATE_DOWNLOAD_FAILED|无法创建下载目录：' + $_.Exception.Message) }
    $dest = Join-Path $dir $assetName
    if (Test-Path -LiteralPath $dest) {
        try {
            $fi = Get-Item -LiteralPath $dest
            if ([long]$fi.Length -eq $size -and (Get-FileHash -LiteralPath $dest -Algorithm SHA256).Hash.ToLower() -eq $sha) {
                return [pscustomobject]@{ version = $version; path = $dest; size = $size; sha256 = $sha; at = (Get-Date).ToString('o') }
            }
        } catch {}
    }
    $part = $dest + '.part'
    try { if (Test-Path -LiteralPath $part) { Remove-Item -LiteralPath $part -Force -ErrorAction SilentlyContinue } } catch {}
    $free = -1
    try {
        $root = [IO.Path]::GetPathRoot($dir)
        if ($root) { $free = [long](New-Object IO.DriveInfo($root)).AvailableFreeSpace }
    } catch {}
    $need = $size + (50 * 1024 * 1024)
    if ($free -ge 0 -and $free -lt $need) {
        throw ('APP_UPDATE_DISK_FULL|磁盘剩余空间不足：需要约 ' + [Math]::Round($need / 1MB) + ' MB，可用 ' + [Math]::Round($free / 1MB) + ' MB')
    }
    Write-JobProgress 3 '准备下载' 0 $size 0
    try {
        Download-GBFile $url $part '' $null $assetName $size 5 95
    } catch {
        $msg = $_.Exception.Message
        if ($msg -match '^APP_UPDATE_') { throw }
        throw ('APP_UPDATE_DOWNLOAD_FAILED|下载安装包失败：' + $msg)
    }
    if (-not (Test-Path -LiteralPath $part)) { throw 'APP_UPDATE_DOWNLOAD_FAILED|下载完成但没有找到安装包文件' }
    $fi = Get-Item -LiteralPath $part
    if ([long]$fi.Length -ne $size) {
        try { Remove-Item -LiteralPath $part -Force -ErrorAction SilentlyContinue } catch {}
        throw ('APP_UPDATE_VERIFY_FAILED|安装包大小不对（' + $fi.Length + ' / ' + $size + '）')
    }
    $actual = (Get-FileHash -LiteralPath $part -Algorithm SHA256).Hash.ToLower()
    if ($actual -ne $sha) {
        try { Remove-Item -LiteralPath $part -Force -ErrorAction SilentlyContinue } catch {}
        throw 'APP_UPDATE_VERIFY_FAILED|安装包 SHA-256 校验失败，请重试'
    }
    try { Move-Item -LiteralPath $part -Destination $dest -Force } catch { throw ('APP_UPDATE_DOWNLOAD_FAILED|无法保存安装包：' + $_.Exception.Message) }
    Write-JobProgress 96 '下载完成' $size $size 0
    return [pscustomobject]@{ version = $version; path = $dest; size = $size; sha256 = $sha; at = (Get-Date).ToString('o') }
}

function Get-AppUpdateInfo {
    $s = Get-AppUpdateState
    $current = [string]$script:AppVersion
    $chk = Get-AppUpdateRunningJob @('appUpdateCheck')
    $dl = Get-AppUpdateRunningJob @('appUpdateDownload')
    $latest = $s.latest
    if ($latest -and (-not (Test-VersionNewer ([string]$latest.version) $current))) { $latest = $null }
    $downloaded = $s.downloaded
    if ($downloaded) {
        $dp = [string]$downloaded.path
        if (-not $dp -or -not (Test-Path -LiteralPath $dp)) { $downloaded = $null }
        elseif ($latest -and ([string]$downloaded.version -ne [string]$latest.version)) { $downloaded = $null }
    }
    $latestView = $null
    $latestNotes = ''
    if ($latest) {
        $latestView = [pscustomobject]@{
            version = [string]$latest.version; tag = [string]$latest.tag; title = [string]$latest.title
            publishedAt = [string]$latest.publishedAt; assetName = [string]$latest.assetName
            assetUrl = [string]$latest.assetUrl; assetSize = [long]$latest.assetSize
            assetSha256 = [string]$latest.assetSha256; pageUrl = [string]$latest.pageUrl
        }
        $latestNotes = [string]$latest.notes
        if (-not $latestNotes) { $latestNotes = Select-AppReleaseNotes ([string]$latest.body) ([string]$latest.version) }
    }
    $should = $false
    if ([bool]$s.autoCheck -and -not $chk) {
        if (-not $s.lastCheckAt) { $should = $true }
        else {
            try { $dt = [datetime]::Parse([string]$s.lastCheckAt); if (((Get-Date) - $dt).TotalMinutes -ge 30) { $should = $true } } catch { $should = $true }
        }
    }
    $job = $chk
    if (-not $job) { $job = $dl }
    $progress = $null
    if ($job -and $job.last) {
        $progress = [pscustomobject]@{
            pct = [int]$job.last.pct; stage = [string]$job.last.stage; message = [string]$job.last.message
            bytes = [long]$job.last.bytes; total = [long]$job.last.total; speed = [long]$job.last.speed
            updatedAt = [string]$job.last.updatedAt; cmd = [string]$job.cmd
        }
    }
    $currentNotes = ''
    try {
        $np = Join-Path (Get-AppUpdateCacheDir) ('notes-' + $current + '.json')
        if (Test-Path -LiteralPath $np) {
            $nj = Get-Content -LiteralPath $np -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($nj.notes) { $currentNotes = [string]$nj.notes }
        }
    } catch {}
    return [pscustomobject]@{
        current = $current
        repo = [string]$script:AppUpdateRepo
        pageUrl = 'https://github.com/' + [string]$script:AppUpdateRepo + '/releases'
        autoCheck = [bool]$s.autoCheck
        autoDownload = [bool]$s.autoDownload
        latest = $latestView
        latestNotes = $latestNotes
        downloaded = $downloaded
        pending = $s.pending
        lastApply = $s.lastApply
        lastCheckAt = [string]$s.lastCheckAt
        lastCheckError = [string]$s.lastCheckError
        lastDownloadError = [string]$s.lastDownloadError
        lastDownloadErrorAt = [string]$s.lastDownloadErrorAt
        lastShownVersion = [string]$s.lastShownVersion
        currentNotes = $currentNotes
        shouldAutoCheck = $should
        checkRunning = [bool]$chk
        downloadRunning = [bool]$dl
        progress = $progress
    }
}

function Complete-AppUpdateJob($job, $res) {
    $s = Get-AppUpdateState
    $now = (Get-Date).ToString('o')
    $cmd = [string]$job.cmd
    if ($cmd -eq 'appUpdateCheck') {
        $s.lastCheckAt = $now
        if ($res.ok) {
            $s.lastCheckError = ''
            $latest = $null
            if ($res.data -and $res.data.latest) { $latest = $res.data.latest }
            if ($latest -and (-not (Test-VersionNewer ([string]$latest.version) $script:AppVersion))) { $latest = $null }
            $s.latest = $latest
            if ($latest) {
                $notes = [string]$latest.notes
                if (-not $notes) { $notes = Select-AppReleaseNotes ([string]$latest.body) ([string]$latest.version) }
                try {
                    $np = Join-Path (Get-AppUpdateCacheDir) ('notes-' + [string]$latest.version + '.json')
                    $nj = [pscustomobject]@{ version = [string]$latest.version; title = [string]$latest.title; notes = $notes; savedAt = $now } | ConvertTo-Json -Depth 5
                    Write-Utf8NoBom $np $nj
                } catch {}
                $dl = $null
                if ($res.data -and $res.data.downloaded) { $dl = $res.data.downloaded }
                if ($dl) {
                    $s.downloaded = $dl
                    $s.lastDownloadError = ''
                    $s.lastDownloadErrorAt = ''
                } elseif ($res.data -and $res.data.downloadError) {
                    $s.lastDownloadError = [string]$res.data.downloadError
                    $s.lastDownloadErrorAt = $now
                    if (-not ($s.downloaded -and ([string]$s.downloaded.version -eq [string]$latest.version) -and (Test-Path -LiteralPath ([string]$s.downloaded.path)))) { $s.downloaded = $null }
                } elseif (-not ($s.downloaded -and ([string]$s.downloaded.version -eq [string]$latest.version) -and (Test-Path -LiteralPath ([string]$s.downloaded.path)))) {
                    $s.downloaded = $null
                }
            } else {
                $s.downloaded = $null
                $s.lastDownloadError = ''
                $s.lastDownloadErrorAt = ''
            }
        } else {
            $s.lastCheckError = [string]$res.error
        }
    } elseif ($cmd -eq 'appUpdateDownload') {
        if ($res.ok -and $res.data -and $res.data.downloaded) {
            $s.downloaded = $res.data.downloaded
            $s.lastDownloadError = ''
            $s.lastDownloadErrorAt = ''
        } else {
            $s.lastDownloadError = [string]$res.error
            $s.lastDownloadErrorAt = $now
        }
    }
    Save-AppUpdateState $s
    return (Get-AppUpdateInfo)
}

function Resolve-StaleAppUpdate {
    $dir = Get-AppUpdateCacheDir
    $af = Join-Path $dir 'apply.json'
    if (-not (Test-Path -LiteralPath $af)) { return }
    try { if (((Get-Date) - (Get-Item -LiteralPath $af).LastWriteTime).TotalSeconds -lt 120) { return } } catch {}
    $pidFile = $af + '.helper.pid'
    $alive = $false
    try {
        if (Test-Path -LiteralPath $pidFile) {
            $raw = (Get-Content -LiteralPath $pidFile -Raw -ErrorAction Stop).Trim()
            $n = 0
            if ([int]::TryParse($raw, [ref]$n) -and $n -gt 0) { if (Get-Process -Id $n -ErrorAction SilentlyContinue) { $alive = $true } }
        }
    } catch {}
    if ($alive) { return }
    $apply = $null
    try { $apply = Get-Content -LiteralPath $af -Raw -Encoding UTF8 | ConvertFrom-Json } catch {}
    try { Remove-Item -LiteralPath $af -Force -ErrorAction SilentlyContinue } catch {}
    try { Remove-Item -LiteralPath $pidFile -Force -ErrorAction SilentlyContinue } catch {}
    if ($apply) {
        try {
            $s = Get-AppUpdateState
            $s.lastApply = [pscustomobject]@{ version = [string]$apply.newVersion; ok = $false; error = '上次更新没有完成（更新程序提前退出），已保留当前版本'; at = (Get-Date).ToString('o') }
            Save-AppUpdateState $s
            Write-BridgeLog ('stale app update cleaned ' + [string]$apply.newVersion)
        } catch {}
    }
}

function Invoke-AppUpdateApply {
    if (Get-AppUpdateRunningJob) { throw 'APP_UPDATE_BUSY|还有后台任务正在进行，请等几秒再试' }
    $activeVisible = @()
    try { if ($script:UiJobs) { $activeVisible = @($script:UiJobs.Values | Where-Object { -not $_.done -and -not $_.hidden }) } } catch {}
    if ($activeVisible.Count -gt 0) { throw 'APP_UPDATE_BUSY|还有安装/部署任务正在进行，请等它完成后再更新' }
    $s = Get-AppUpdateState
    $d = $s.downloaded
    if (-not $d -or -not $d.path -or -not (Test-Path -LiteralPath ([string]$d.path))) { throw 'APP_UPDATE_NOT_DOWNLOADED|还没有下载更新安装包，请先点「检查更新」或「下载更新」' }
    if (-not (Test-VersionNewer ([string]$d.version) $script:AppVersion)) { throw 'APP_UPDATE_UP_TO_DATE|当前已经是最新版本，无需更新' }
    $instPath = [string]$d.path
    $fi = Get-Item -LiteralPath $instPath
    if ([long]$fi.Length -ne [long]$d.size) { throw 'APP_UPDATE_VERIFY_FAILED|更新安装包大小不对，请重新下载' }
    $sha = (Get-FileHash -LiteralPath $instPath -Algorithm SHA256).Hash.ToLower()
    if ($sha -ne ([string]$d.sha256).ToLower()) { throw 'APP_UPDATE_VERIFY_FAILED|更新安装包校验失败，请重新下载' }
    $dir = Get-AppUpdateCacheDir
    $shellPid = 0
    $launcherPid = 0
    try { $raw = (Get-Content -LiteralPath (Join-Path $script:AppDir 'instance.pid') -Raw -ErrorAction Stop).Trim(); $null = [int]::TryParse($raw, [ref]$shellPid) } catch {}
    try { $raw = (Get-Content -LiteralPath (Join-Path $script:AppDir 'helper.pid') -Raw -ErrorAction Stop).Trim(); $null = [int]::TryParse($raw, [ref]$launcherPid) } catch {}
    $title = ''
    $notes = ''
    if ($s.latest) { $title = [string]$s.latest.title; $notes = [string]$s.latest.notes }
    if (-not $notes -or -not $title) {
        try {
            $npath = Join-Path $dir ('notes-' + [string]$d.version + '.json')
            if (Test-Path -LiteralPath $npath) {
                $nj = Get-Content -LiteralPath $npath -Raw -Encoding UTF8 | ConvertFrom-Json
                if (-not $notes -and $nj.notes) { $notes = [string]$nj.notes }
                if (-not $title -and $nj.title) { $title = [string]$nj.title }
            }
        } catch {}
    }
    if (-not $title) { $title = '绝区零 MOD 管理器 v' + [string]$d.version }
    $restartExe = Join-Path $script:AppDir '绝区零MOD管理器.exe'
    $apply = [pscustomobject]@{
        appDir = [string]$script:AppDir; installer = $instPath; sha256 = [string]$d.sha256; size = [long]$d.size
        oldVersion = [string]$script:AppVersion; newVersion = [string]$d.version; title = $title; notes = $notes
        restartExe = $restartExe; shellPid = $shellPid; launcherPid = $launcherPid; bridgePid = $PID; createdAt = (Get-Date).ToString('o')
    }
    $scriptPath = Join-Path $dir 'apply-update.ps1'
    [IO.File]::WriteAllText($scriptPath, [string]$script:AppUpdateApplyScript, (New-Object System.Text.ASCIIEncoding))
    $applyFile = Join-Path $dir 'apply.json'
    [IO.File]::WriteAllText($applyFile, ($apply | ConvertTo-Json -Depth 6), (New-Object System.Text.UTF8Encoding($false)))
    $psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $argLine = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $scriptPath + '" -ApplyFile "' + $applyFile + '"'
    $elevated = $false
    try {
        $wid = [Security.Principal.WindowsIdentity]::GetCurrent()
        $wpr = New-Object Security.Principal.WindowsPrincipal($wid)
        $elevated = $wpr.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch {}
    try {
        # 安装包 manifest 要求管理员；没提权时由这里发起 UAC，让更新助手整体以管理员运行。
        if ($elevated) {
            Start-Process -FilePath $psExe -ArgumentList $argLine -WindowStyle Hidden | Out-Null
        } else {
            Start-Process -FilePath $psExe -ArgumentList $argLine -WindowStyle Hidden -Verb RunAs | Out-Null
        }
    } catch {
        try { Remove-Item -LiteralPath $applyFile -Force } catch {}
        throw ('APP_UPDATE_APPLY_FAILED|无法启动更新程序：' + $_.Exception.Message)
    }
    Write-BridgeLog ('app update apply spawn ' + [string]$d.version)
    return [pscustomobject]@{ ok = $true; closing = $true; version = [string]$d.version; applyFile = $applyFile }
}

$script:AppUpdateApplyScript = @'
param([Parameter(Mandatory=$true)][string]$ApplyFile)

$ErrorActionPreference = 'Stop'
$logFile = Join-Path (Split-Path -Parent $ApplyFile) 'apply.log'
$pidFile = $ApplyFile + '.helper.pid'

function Write-ApplyLog([string]$Message) {
    try { Add-Content -LiteralPath $logFile -Value ((Get-Date).ToString('yyyy-MM-dd HH:mm:ss') + ' ' + $Message) -Encoding ASCII } catch {}
}
function Set-JsonProperty($Object, [string]$Name, $Value) {
    $prop = $Object.PSObject.Properties[$Name]
    if ($prop) { $prop.Value = $Value } else { $Object | Add-Member -NotePropertyName $Name -NotePropertyValue $Value }
}
function Read-UpdateState([string]$File) {
    $def = [pscustomobject]@{
        schema = 1; lastCheckAt = ''; lastCheckError = ''; latest = $null; downloaded = $null
        autoCheck = $true; autoDownload = $true; pending = $null; lastApply = $null
        lastShownVersion = ''; lastDownloadError = ''; lastDownloadErrorAt = ''
    }
    if (Test-Path -LiteralPath $File) {
        try {
            $j = Get-Content -LiteralPath $File -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($j) {
                foreach ($p in $def.PSObject.Properties) {
                    $jp = $j.PSObject.Properties[$p.Name]
                    if ($jp) { $p.Value = $jp.Value }
                }
            }
        } catch {}
    }
    return $def
}
function Save-UpdateState([string]$File, $State) {
    $enc = New-Object System.Text.UTF8Encoding($false)
    $tmp = $File + '.tmp'
    [IO.File]::WriteAllText($tmp, ($State | ConvertTo-Json -Depth 12), $enc)
    Move-Item -LiteralPath $tmp -Destination $File -Force
}

$af = $null
try { $af = Get-Content -LiteralPath $ApplyFile -Raw -Encoding UTF8 | ConvertFrom-Json } catch { Write-ApplyLog ('cannot read apply file: ' + $_.Exception.Message); exit 1 }
try { [IO.File]::WriteAllText($pidFile, [string]$PID, (New-Object System.Text.UTF8Encoding($false))) } catch {}

$appDir = [string]$af.appDir
$stateFile = Join-Path $appDir 'update-state.json'
$installer = [string]$af.installer
$newVersion = [string]$af.newVersion
$oldVersion = [string]$af.oldVersion
$ok = $false
$err = ''

Write-ApplyLog ('helper start pid=' + $PID + ' ' + $oldVersion + ' -> ' + $newVersion)
try {
    if (-not (Test-Path -LiteralPath $installer)) { throw 'installer file is missing' }
    $fi = Get-Item -LiteralPath $installer
    if ([long]$fi.Length -ne [long]$af.size) { throw ('installer size mismatch: ' + [string]$fi.Length + ' vs ' + [string]$af.size) }
    $sha = (Get-FileHash -LiteralPath $installer -Algorithm SHA256).Hash.ToLower()
    if ($sha -ne ([string]$af.sha256).ToLower()) { throw 'installer SHA-256 mismatch' }
    Write-ApplyLog 'installer verified'

    $pids = @()
    foreach ($v in @($af.launcherPid, $af.shellPid, $af.bridgePid)) {
        $n = 0
        if ([int]::TryParse([string]$v, [ref]$n) -and $n -gt 0 -and $n -ne $PID) {
            if ($pids -notcontains $n) { $pids += $n }
        }
    }
    $deadline = (Get-Date).AddSeconds(30)
    while ((Get-Date) -lt $deadline) {
        $alive = $false
        foreach ($id in $pids) { if (Get-Process -Id $id -ErrorAction SilentlyContinue) { $alive = $true } }
        if (-not $alive) { break }
        Start-Sleep -Milliseconds 300
    }
    foreach ($id in $pids) {
        try {
            if (Get-Process -Id $id -ErrorAction SilentlyContinue) {
                Write-ApplyLog ('force stop pid ' + $id)
                Stop-Process -Id $id -Force -ErrorAction SilentlyContinue
            }
        } catch {}
    }
    Start-Sleep -Milliseconds 800

    $psElevated = $false
    try {
        $dwid = [Security.Principal.WindowsIdentity]::GetCurrent()
        $dwpr = New-Object Security.Principal.WindowsPrincipal($dwid)
        $psElevated = $dwpr.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch {}
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $installer
    $psi.Arguments = '--silent="' + $appDir + '"'
    if ($psElevated) {
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
    } else {
        $psi.UseShellExecute = $true
        $psi.Verb = 'runas'
        $psi.WindowStyle = 'Hidden'
    }
    $psi.WorkingDirectory = Split-Path -Parent $ApplyFile
    Write-ApplyLog 'run installer silent'
    $proc = [System.Diagnostics.Process]::Start($psi)
    if (-not $proc.WaitForExit(300000)) {
        try { $proc.Kill() } catch {}
        throw 'installer timeout'
    }
    $code = $proc.ExitCode
    Write-ApplyLog ('installer exit=' + $code)
    if ($code -ne 0) { throw ('installer exit code ' + $code) }
    $restartExe = [string]$af.restartExe
    if (-not $restartExe -or -not (Test-Path -LiteralPath $restartExe)) { throw 'launcher exe missing after install' }
    $ok = $true
} catch {
    $err = $_.Exception.Message
    Write-ApplyLog ('update failed: ' + $err)
}

try {
    $st = Read-UpdateState $stateFile
    $now = (Get-Date).ToString('o')
    if ($ok) {
        $title = [string]$af.title
        if (-not $title) { $title = 'ZZZ Mod Manager v' + $newVersion }
        $pending = [pscustomobject]@{ version = $newVersion; title = $title; notes = [string]$af.notes; appliedAt = $now }
        Set-JsonProperty $st 'pending' $pending
        Set-JsonProperty $st 'lastApply' ([pscustomobject]@{ version = $newVersion; ok = $true; error = ''; at = $now })
        Set-JsonProperty $st 'downloaded' $null
        Set-JsonProperty $st 'latest' $null
        Set-JsonProperty $st 'lastCheckError' ''
        Set-JsonProperty $st 'lastDownloadError' ''
    } else {
        Set-JsonProperty $st 'lastApply' ([pscustomobject]@{ version = $newVersion; ok = $false; error = $err; at = $now })
    }
    Save-UpdateState $stateFile $st
} catch { Write-ApplyLog ('state write failed: ' + $_.Exception.Message) }

try { Remove-Item -LiteralPath $ApplyFile -Force -ErrorAction SilentlyContinue } catch {}
try { Remove-Item -LiteralPath $pidFile -Force -ErrorAction SilentlyContinue } catch {}
if ($ok) {
    try {
        $instDir = Split-Path -Parent $installer
        if ($instDir -and (($instDir -replace '/', '\') -like '*\cache\update\*')) {
            Remove-Item -LiteralPath $instDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    } catch {}
}
try {
    $restartExe = [string]$af.restartExe
    if ($restartExe -and (Test-Path -LiteralPath $restartExe)) {
        Start-Process -FilePath $restartExe -WorkingDirectory $appDir | Out-Null
        Write-ApplyLog 'restart launched'
    }
} catch { Write-ApplyLog ('restart failed: ' + $_.Exception.Message) }
if ($ok) { exit 0 } else { exit 1 }
'@

function Get-ZzzJobRoot {
    $root = Join-Path $env:TEMP 'zzz-jobs'
    try { if (-not (Test-Path -LiteralPath $root)) { $null = New-Item -ItemType Directory -Path $root -Force } } catch {}
    try {
        foreach ($d in @(Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue)) {
            if (((Get-Date) - $d.LastWriteTime).TotalHours -gt 24) { Remove-Item -LiteralPath $d.FullName -Recurse -Force -ErrorAction SilentlyContinue }
        }
    } catch {}
    return $root
}

function Send-UiEvent($evt) { Send-UiReply $evt }

# 注意：不要把这个参数命名为 $args；PowerShell 的自动 $args 会吞掉作业负载。
function Start-UiJob([string]$cmd, $jobArgs, [switch]$Hidden) {
    $root = Get-ZzzJobRoot
    $jobId = 'job-' + (Get-Date -Format 'yyyyMMddHHmmss') + '-' + (Get-Random -Minimum 1000 -Maximum 9999)
    $dir = Join-Path $root $jobId
    $null = New-Item -ItemType Directory -Path $dir -Force
    $req = [pscustomobject]@{ cmd = $cmd; args = $jobArgs; appDir = [string]$script:AppDir; createdAt = (Get-Date).ToString('s') }
    [IO.File]::WriteAllText((Join-Path $dir 'request.json'), ($req | ConvertTo-Json -Depth 6 -Compress), (New-Object System.Text.UTF8Encoding($false)))
    $scriptPath = [string]$script:ScriptPath
    if (-not $scriptPath) { $scriptPath = [string]$PSCommandPath }
    $argLine = '-NoProfile -ExecutionPolicy Bypass -File "' + $scriptPath + '" -JobDir "' + $dir + '"'
    $p = Start-Process -FilePath 'powershell.exe' -ArgumentList $argLine -WindowStyle Hidden -PassThru
    $job = [pscustomobject]@{
        id = $jobId; cmd = $cmd; dir = $dir; proc = $p; started = (Get-Date)
        timeoutSec = 1500; offset = 0L; done = $false; hidden = [bool]$Hidden
        last = [pscustomobject]@{ pct = 0; stage = '准备中'; message = '已开始'; bytes = 0L; total = 0L; speed = 0L; updatedAt = (Get-Date).ToString('HH:mm:ss') }
    }
    $script:UiJobs[$jobId] = $job
    if (-not $Hidden) {
        Send-UiEvent ([pscustomobject]@{ event = 'job'; jobId = $jobId; cmd = $cmd; phase = 'accepted'; active = $true; pct = 0; stage = '准备中'; message = '已开始' })
    }
    Write-BridgeLog ('job start ' + $jobId + ' ' + $cmd)
    return $jobId
}

function Set-UiJobSnapshot($job, [int]$pct, [string]$stage, [string]$message, [long]$bytes, [long]$total, [long]$speed) {
    if (-not $job.last) {
        $job | Add-Member -NotePropertyName last -NotePropertyValue ([pscustomobject]@{ pct = 0; stage = ''; message = ''; bytes = 0L; total = 0L; speed = 0L; updatedAt = '' }) -Force
    }
    $job.last.pct = [int]$pct
    $job.last.stage = [string]$stage
    $job.last.message = [string]$message
    $job.last.bytes = [long]$bytes
    $job.last.total = [long]$total
    $job.last.speed = [long]$speed
    $job.last.updatedAt = (Get-Date).ToString('HH:mm:ss')
}

function Read-UiJobProgress($job) {
    $pf = Join-Path $job.dir 'progress.jsonl'
    if (-not (Test-Path -LiteralPath $pf)) { return }
    try {
        $fs = [IO.File]::Open($pf, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
        try {
            if ($fs.Length -le $job.offset) { return }
            [void]$fs.Seek($job.offset, [IO.SeekOrigin]::Begin)
            $sr = New-Object System.IO.StreamReader($fs, [Text.Encoding]::UTF8)
            $text = $sr.ReadToEnd()
            $job.offset = $fs.Position
        } finally { $fs.Dispose() }
        foreach ($ln in ($text -split [string][char]10)) {
            $ln = $ln.Trim()
            if (-not $ln) { continue }
            try {
                $o = $ln | ConvertFrom-Json
                Set-UiJobSnapshot $job ([int]$o.pct) ([string]$o.stage) ([string]$o.message) ([long]$o.bytes) ([long]$o.total) ([long]$o.speed)
                if ($job.hidden) {
                    Send-UiEvent ([pscustomobject]@{
                        event = 'appUpdate'; kind = 'progress'; cmd = $job.cmd; jobId = $job.id
                        pct = [int]$o.pct; stage = [string]$o.stage; message = [string]$o.message
                        bytes = [long]$o.bytes; total = [long]$o.total; speed = [long]$o.speed
                    })
                } else {
                    Send-UiEvent ([pscustomobject]@{
                        event = 'job'; jobId = $job.id; cmd = $job.cmd; phase = 'progress'; active = $true
                        pct = [int]$o.pct; stage = [string]$o.stage; message = [string]$o.message
                        bytes = [long]$o.bytes; total = [long]$o.total; speed = [long]$o.speed
                    })
                }
            } catch {}
        }
    } catch {}
}

function Update-UiJobs {
    if (-not $script:UiJobs) { return }
    foreach ($job in @($script:UiJobs.Values)) {
        if ($job.done) { continue }
        Read-UiJobProgress $job
        $rf = Join-Path $job.dir 'result.json'
        if (Test-Path -LiteralPath $rf) {
            $res = $null
            try { $res = Get-Content -LiteralPath $rf -Raw -Encoding UTF8 | ConvertFrom-Json } catch {}
            if ($res) {
                if ($res.ok) {
                    Set-UiJobSnapshot $job 100 '完成' '' ([long]$job.last.bytes) ([long]$job.last.total) 0
                    $job.done = $true
                    if ($job.hidden) {
                        $data = $null
                        try { $data = Complete-AppUpdateJob $job $res } catch { Write-BridgeLog ('app update state fail ' + $_.Exception.Message) }
                        Send-UiEvent ([pscustomobject]@{ event = 'appUpdate'; kind = 'done'; cmd = $job.cmd; jobId = $job.id; phase = 'done'; data = $data })
                        continue
                    }
                    if ($job.cmd -eq 'xxmiInstall') {
                        $script:XxmiRootCache = $null
                        try {
                            $mp = ''
                            if ($res.data -and $res.data.modsPath) { $mp = [string]$res.data.modsPath }
                            if ($mp -and ($mp -ne [string]$script:Settings.modsPath)) {
                                $script:Settings.modsPath = $mp
                                Save-Settings
                            }
                        } catch {}
                    }
                    Send-UiEvent ([pscustomobject]@{ event = 'job'; jobId = $job.id; cmd = $job.cmd; phase = 'done'; active = $false; pct = 100; stage = '完成'; message = ''; data = $res.data })
                } else {
                    Set-UiJobSnapshot $job ([int]$res.pct) ([string]$res.stage) ([string]$res.error) ([long]$job.last.bytes) ([long]$job.last.total) 0
                    $job.done = $true
                    if ($job.hidden) {
                        $data = $null
                        try { $data = Complete-AppUpdateJob $job $res } catch { Write-BridgeLog ('app update state fail ' + $_.Exception.Message) }
                        Send-UiEvent ([pscustomobject]@{ event = 'appUpdate'; kind = 'done'; cmd = $job.cmd; jobId = $job.id; phase = 'error'; pct = [int]$res.pct; stage = [string]$res.stage; message = [string]$res.error; code = [string]$res.code; data = $data })
                        continue
                    }
                    if ($job.cmd -eq 'xxmiInstall') { $script:XxmiRootCache = $null }
                    Send-UiEvent ([pscustomobject]@{ event = 'job'; jobId = $job.id; cmd = $job.cmd; phase = 'error'; active = $false; pct = [int]$res.pct; stage = [string]$res.stage; message = [string]$res.error; code = [string]$res.code; data = $res.data })
                }
                continue
            }
        }
        if ($job.proc -and $job.proc.HasExited) {
            Start-Sleep -Milliseconds 300
            if (-not (Test-Path -LiteralPath $rf)) {
                Set-UiJobSnapshot $job 0 '退出' '下载进程提前退出（可能被杀毒软件拦截）' ([long]$job.last.bytes) ([long]$job.last.total) 0
                $job.done = $true
                if ($job.hidden) {
                    $data = $null
                    try { $data = Complete-AppUpdateJob $job ([pscustomobject]@{ ok = $false; error = '后台更新进程提前退出（可能被杀毒软件拦截）'; data = $null }) } catch { Write-BridgeLog ('app update state fail ' + $_.Exception.Message) }
                    Send-UiEvent ([pscustomobject]@{ event = 'appUpdate'; kind = 'done'; cmd = $job.cmd; jobId = $job.id; phase = 'error'; message = '后台更新进程提前退出（可能被杀毒软件拦截）'; code = 'PROCESS_EXITED'; data = $data })
                    continue
                }
                if ($job.cmd -eq 'xxmiInstall') { $script:XxmiRootCache = $null }
                Send-UiEvent ([pscustomobject]@{ event = 'job'; jobId = $job.id; cmd = $job.cmd; phase = 'error'; active = $false; pct = 0; stage = '退出'; message = '下载进程提前退出（可能被杀毒软件拦截）'; code = $(if ($job.cmd -eq 'xxmiInstall') { 'PROCESS_EXITED' } else { '' }); data = $null })
            }
            continue
        }
        if (((Get-Date) - $job.started).TotalSeconds -gt $job.timeoutSec) {
            $null = Stop-UiJob $job.id '下载超时（20 分钟），已停止'
        }
    }
}

function Stop-UiJob([string]$jobId, [string]$reason = '已取消') {
    $job = $script:UiJobs[$jobId]
    if (-not $job) { return $false }
    if ($job.done) {
        if (-not $job.hidden) { Send-UiEvent ([pscustomobject]@{ event = 'job'; jobId = $job.id; cmd = $job.cmd; phase = 'error'; active = $false; pct = 0; stage = '已取消'; message = $reason; cancelled = $true }) }
        return $true
    }
    try { [IO.File]::WriteAllText((Join-Path $job.dir 'cancel.flag'), '1') } catch {}
    try {
        if ($job.proc -and -not $job.proc.HasExited) {
            $tk = Join-Path (Join-Path $env:SystemRoot 'System32') 'taskkill.exe'
            $null = Start-Process -FilePath $tk -ArgumentList @('/PID', [string]$job.proc.Id, '/T', '/F') -WindowStyle Hidden -Wait
        }
    } catch {}
    $job.done = $true
    Set-UiJobSnapshot $job 0 '已取消' $reason ([long]$job.last.bytes) ([long]$job.last.total) 0
    if ($job.hidden) {
        $data = $null
        try { $data = Complete-AppUpdateJob $job ([pscustomobject]@{ ok = $false; error = $reason; data = $null }) } catch {}
        Send-UiEvent ([pscustomobject]@{ event = 'appUpdate'; kind = 'done'; cmd = $job.cmd; jobId = $job.id; phase = 'error'; message = $reason; cancelled = $true; data = $data })
    } else {
        Send-UiEvent ([pscustomobject]@{ event = 'job'; jobId = $job.id; cmd = $job.cmd; phase = 'error'; active = $false; pct = 0; stage = '已取消'; message = $reason; cancelled = $true })
    }
    return $true
}

function Stop-AllUiJobs {
    if (-not $script:UiJobs) { return }
    foreach ($job in @($script:UiJobs.Values)) {
        if (-not $job.done) {
            try {
                if ($job.proc -and -not $job.proc.HasExited) {
                    $tk = Join-Path (Join-Path $env:SystemRoot 'System32') 'taskkill.exe'
                    $null = Start-Process -FilePath $tk -ArgumentList @('/PID', [string]$job.proc.Id, '/T', '/F') -WindowStyle Hidden -Wait
                }
            } catch {}
        }
    }
    $script:UiJobs = @{}
}

function Write-JobProgress([int]$pct, [string]$stage, [long]$bytes = 0, [long]$total = 0, [long]$speed = 0) {
    $script:JobStage = $stage
    $script:JobPct = $pct
    $f = [string]$script:JobProgressFile
    if (-not $f) { return }
    if ($script:JobLastProgressAt -and ((Get-Date) - $script:JobLastProgressAt).TotalMilliseconds -lt 400 -and $pct -lt 100) { return }
    $script:JobLastProgressAt = Get-Date
    try {
        $obj = [pscustomobject]@{ pct = $pct; stage = $stage; bytes = $bytes; total = $total; speed = $speed; at = (Get-Date).ToString('HH:mm:ss') }
        [IO.File]::AppendAllText($f, ($obj | ConvertTo-Json -Compress) + [string][char]10, (New-Object System.Text.UTF8Encoding($false)))
    } catch {}
}

function Test-JobCancelled {
    if ($script:JobCancelFile -and (Test-Path -LiteralPath $script:JobCancelFile)) { throw '已取消下载' }
}

function Invoke-JobChild([string]$dir) {
    $script:SuppressDialogs = $true
    $script:JobProgressFile = Join-Path $dir 'progress.jsonl'
    $script:JobCancelFile = Join-Path $dir 'cancel.flag'
    $req = $null
    $result = $null
    $cmd = ''
    try {
        $req = Get-Content -LiteralPath (Join-Path $dir 'request.json') -Raw -Encoding UTF8 | ConvertFrom-Json
        $cmd = [string]$req.cmd
        switch ($cmd) {
            'gbInstall' {
                Write-JobProgress 1 '准备' 0 0 0
                $folder = Install-GBModHeadless ([int]$req.args.modId)
                $result = [pscustomobject]@{ ok = $true; data = ([pscustomobject]@{ folder = $folder }) }
            }
            'testDownload' {
                $url = [string]$req.args.url
                $out = Join-Path $dir 'test.bin'
                Download-GBFile $url $out '' $null ''
                $result = [pscustomobject]@{ ok = $true; data = ([pscustomobject]@{ bytes = [long](Get-Item -LiteralPath $out).Length }) }
            }
            'appUpdateCheck' {
                $current = [string]$req.args.current
                if (-not $current) { $current = [string]$script:AppVersion }
                $autoDownload = [bool]$req.args.autoDownload
                Write-JobProgress 5 '检查更新' 0 0 0
                $release = Get-GitHubLatestRelease ([string]$script:AppUpdateRepo)
                $latest = ConvertTo-AppUpdateRelease $release $current
                $ret = [pscustomobject]@{ latest = $null; downloaded = $null; downloadError = '' }
                if (Test-VersionNewer ([string]$latest.version) $current) {
                    $ret.latest = $latest
                    if ($autoDownload) {
                        Write-JobProgress 10 ('发现新版本 v' + [string]$latest.version) ([long]$latest.assetSize) 0
                        try {
                            $asset = [pscustomobject]@{
                                version = [string]$latest.version; url = [string]$latest.assetUrl
                                size = [long]$latest.assetSize; sha256 = [string]$latest.assetSha256; assetName = [string]$latest.assetName
                            }
                            $ret.downloaded = Invoke-AppUpdateDownloadAsset $asset
                        } catch {
                            $ret.downloadError = [string]$_.Exception.Message
                        }
                    }
                }
                $result = [pscustomobject]@{ ok = $true; data = $ret }
            }
            'appUpdateDownload' {
                Write-JobProgress 1 '准备下载' 0 0 0
                $asset = [pscustomobject]@{
                    version = [string]$req.args.version; url = [string]$req.args.url
                    size = [long]$req.args.size; sha256 = [string]$req.args.sha256; assetName = [string]$req.args.assetName
                }
                $dl = Invoke-AppUpdateDownloadAsset $asset
                $result = [pscustomobject]@{ ok = $true; data = ([pscustomobject]@{ downloaded = $dl }) }
            }
            'xxmiInstall' {
                $src = [string]$req.args.source
                if (-not $src) { $src = 'offline' }
                $tgt = [string]$req.args.target
                Write-JobProgress 1 '准备' 0 0 0
                $r = Install-XxmiBundle -Source $src -Target $tgt -JobId ([IO.Path]::GetFileName($dir))
                $result = [pscustomobject]@{ ok = $true; data = ([pscustomobject]@{
                            ok = $true; code = 'OK'
                            source = [string]$r.Source
                            launcher = [string]$r.Launcher
                            root = [string]$r.Root
                            zzmi = [bool]$r.Zzmi
                            modsPath = [string]$r.ModsPath
                            shortcut = [string]$r.Shortcut
                            shortcutOk = [bool]$r.ShortcutOk
                            launcherVersion = [string]$r.LauncherVersion
                            libsVersion = [string]$r.LibsVersion
                            zzmiVersion = [string]$r.ZzmiVersion
                        }) }
            }
            default { throw ('未知作业: ' + $cmd) }
        }
    } catch {
        if ($cmd -eq 'xxmiInstall') {
            $fd = $null
            try { $fd = Get-XxmiFailureData $_.Exception.Message } catch {}
            if ($fd) {
                $result = [pscustomobject]@{ ok = $false; error = [string]$fd.message; stage = [string]$script:JobStage; pct = [int]$script:JobPct; code = [string]$fd.code; data = $fd }
            } else {
                $result = [pscustomobject]@{ ok = $false; error = $_.Exception.Message; stage = [string]$script:JobStage; pct = [int]$script:JobPct; code = 'INSTALL_FAILED'; data = $null }
            }
        } else {
            $code = ''
            $msg = [string]$_.Exception.Message
            if ($msg -match '^([A-Z][A-Z0-9_]+)\|') { $code = $Matches[1] }
            $result = [pscustomobject]@{ ok = $false; error = $msg; stage = [string]$script:JobStage; pct = [int]$script:JobPct; code = $code }
        }
    }
    try {
        $tmp = Join-Path $dir 'result.tmp'
        [IO.File]::WriteAllText($tmp, ($result | ConvertTo-Json -Depth 8 -Compress), (New-Object System.Text.UTF8Encoding($false)))
        Move-Item -LiteralPath $tmp -Destination (Join-Path $dir 'result.json') -Force
    } catch {}
}

$script:TranslateWorkerCode = @'
param($inbox, $outbox, $ua, $cacheFile)

[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$cache = @{}
try {
    if (Test-Path -LiteralPath $cacheFile) {
        $raw = Get-Content -LiteralPath $cacheFile -Raw -Encoding UTF8
        if ($raw) {
            $obj = $raw | ConvertFrom-Json
            foreach ($p in $obj.PSObject.Properties) { $cache[[string]$p.Name] = [string]$p.Value }
        }
    }
} catch {}

function Test-Cn([string]$t) {
    if ([string]::IsNullOrWhiteSpace($t)) { return $true }
    $c = [regex]::Matches($t, '[一-鿿]').Count
    return ($c -gt [Math]::Max(3, [int]($t.Length * 0.3)))
}

function One-Google([string]$t) {
    $u = 'https://translate.googleapis.com/translate_a/single?client=gtx&sl=auto&tl=zh-CN&dt=t&q=' + [uri]::EscapeDataString($t)
    $r = Invoke-RestMethod -Uri $u -UserAgent $ua -TimeoutSec 2 -ErrorAction Stop
    $sb = New-Object System.Text.StringBuilder
    foreach ($seg in @($r[0])) {
        if ($seg -and $seg.Count -ge 1 -and $seg[0]) { [void]$sb.Append([string]$seg[0]) }
    }
    $s = $sb.ToString()
    if ($s) { return $s }
    throw 'empty'
}

function One-Youdao([string]$t) {
    # 有道移动端网页接口：国内直连、无需 Key，返回 HTML 里的 <ul id="translateResult">。
    if ($t.Length -gt 2000) { throw 'too long' }
    $req = [Net.HttpWebRequest]::Create('https://m.youdao.com/translate')
    $req.Method = 'POST'
    $req.Proxy = $null
    $req.UserAgent = $ua
    $req.ContentType = 'application/x-www-form-urlencoded'
    $req.Timeout = 4000
    $req.ReadWriteTimeout = 4000
    $body = 'inputtext=' + [uri]::EscapeDataString($t) + '&type=AUTO'
    $bytes = [Text.Encoding]::UTF8.GetBytes($body)
    $req.ContentLength = $bytes.Length
    $rs = $req.GetRequestStream()
    try { $rs.Write($bytes, 0, $bytes.Length) } finally { $rs.Close() }
    $resp = $req.GetResponse()
    try {
        $sr = New-Object IO.StreamReader($resp.GetResponseStream(), [Text.Encoding]::UTF8)
        $html = $sr.ReadToEnd()
        $sr.Dispose()
    } finally { $resp.Close() }
    if ($html -match '(?s)<ul[^>]*translateResult[^>]*>(.*?)</ul>') {
        $sb = New-Object System.Text.StringBuilder
        foreach ($li in [regex]::Matches($matches[1], '(?s)<li[^>]*>(.*?)</li>')) {
            $x = [regex]::Replace($li.Groups[1].Value, '(?s)<[^>]+>', '')
            $x = [Net.WebUtility]::HtmlDecode($x).Trim()
            if ($x) { [void]$sb.Append($x) }
        }
        $s = $sb.ToString()
        if ($s) { return $s }
    }
    throw 'empty'
}

function One-MM([string]$t) {
    if ($t.Length -gt 480) { throw 'too long' }
    # MyMemory 不接受 auto 源语言（会回一段英文报错），按文字猜测源语言。
    $src = 'en'
    if ($t -match '[ぁ-ゟ゠-ヿ]') { $src = 'ja' }
    $u = 'https://api.mymemory.translated.net/get?q=' + [uri]::EscapeDataString($t) + '&langpair=' + [uri]::EscapeDataString($src + '|zh-CN')
    $r = Invoke-RestMethod -Uri $u -UserAgent $ua -TimeoutSec 2 -ErrorAction Stop
    $s = [string]$r.responseData.translatedText
    if ([int]$r.responseStatus -ne 200) { throw 'status' }
    if ($s -and $s -notmatch '(?i)MYMEMORY WARNING|INVALID SOURCE LANGUAGE|QUERY LENGTH LIMIT|PLEASE SELECT TWO DISTINCT') { return $s }
    throw 'empty'
}

$youdaoFail = [DateTime]::MinValue
$googleFail = [DateTime]::MinValue
$mmFail = [DateTime]::MinValue
$hardFail = [DateTime]::MinValue

try { [Net.WebRequest]::DefaultWebProxy = $null } catch {}

while ($true) {
    $item = $null
    if (-not $inbox.TryDequeue([ref]$item)) { Start-Sleep -Milliseconds 40; continue }
    if ($null -eq $item) { break }
    $texts = @($item.texts)
    $provider = [string]$item.provider
    if (-not $provider) { $provider = 'auto' }
    for ($i = 0; $i -lt $texts.Count; $i++) {
        $orig = [string]$texts[$i]
        $tr = $orig
        $ok = $true
        $used = ''
        if (-not [string]::IsNullOrWhiteSpace($orig) -and -not (Test-Cn $orig)) {
            if ($cache.ContainsKey($orig)) { $tr = [string]$cache[$orig]; $used = 'cache' }
            elseif ((Get-Date) -lt $hardFail) { $ok = $false; $used = 'cooldown' }
            elseif ($provider -eq 'off') { $ok = $false; $used = 'off' }
            else {
                $got = $null
                if ($provider -ne 'mymemory' -and $provider -ne 'google' -and (Get-Date) -ge $youdaoFail) {
                    try { $got = One-Youdao $orig; $used = 'youdao' } catch { $youdaoFail = (Get-Date).AddMinutes(10) }
                }
                if (-not $got -and $provider -ne 'youdao' -and $provider -ne 'google' -and (Get-Date) -ge $mmFail) {
                    try { $got = One-MM $orig; $used = 'mymemory' } catch { $mmFail = (Get-Date).AddMinutes(10) }
                }
                if (-not $got -and $provider -ne 'youdao' -and $provider -ne 'mymemory' -and (Get-Date) -ge $googleFail) {
                    try { $got = One-Google $orig; $used = 'google' } catch { $googleFail = (Get-Date).AddMinutes(10) }
                }
                if ($got) {
                    $tr = [string]$got
                    $cache[$orig] = $tr
                } else {
                    $ok = $false
                    $used = 'failed'
                    if ((Get-Date) -ge $youdaoFail -and (Get-Date) -ge $mmFail -and (Get-Date) -ge $googleFail) { $hardFail = (Get-Date).AddMinutes(10) }
                }
            }
        }
        $outbox.Enqueue([pscustomobject]@{ event = 'translate'; jobId = [string]$item.jobId; index = $i; text = $orig; translated = $tr; ok = $ok; provider = $used })
    }
    $outbox.Enqueue([pscustomobject]@{ event = 'translate'; jobId = [string]$item.jobId; done = $true; count = $texts.Count })
    try {
        $dir = Split-Path -Parent $cacheFile
        if (-not (Test-Path -LiteralPath $dir)) { $null = New-Item -ItemType Directory -Path $dir -Force }
        $keep = @{}
        $n = 0
        foreach ($k in @($cache.Keys)) {
            if ($n -ge 4000) { break }
            $keep[$k] = $cache[$k]
            $n++
        }
        [IO.File]::WriteAllText($cacheFile, ($keep | ConvertTo-Json -Compress), (New-Object System.Text.UTF8Encoding($false)))
    } catch {}
}
'@

function Get-TranslateCacheFile {
    $dir = Join-Path $env:LOCALAPPDATA 'ZZZModManager\cache'
    try { if (-not (Test-Path -LiteralPath $dir)) { $null = New-Item -ItemType Directory -Path $dir -Force } } catch {}
    return (Join-Path $dir 'translate.json')
}

function Start-UiTranslateWorker {
    if ($script:TranslateState) {
        $st = $script:TranslateState
        if (-not $st.Handle.IsCompleted) { return }
        try { $st.Ps.Dispose() } catch {}
        $script:TranslateState = $null
    }
    $inbox = [System.Collections.Concurrent.ConcurrentQueue[object]]::new()
    $outbox = [System.Collections.Concurrent.ConcurrentQueue[object]]::new()
    $ps = [powershell]::Create()
    $null = $ps.AddScript($script:TranslateWorkerCode).AddParameter('inbox', $inbox).AddParameter('outbox', $outbox).AddParameter('ua', [string]$script:UA).AddParameter('cacheFile', (Get-TranslateCacheFile))
    $h = $ps.BeginInvoke()
    $script:TranslateState = [pscustomobject]@{ Ps = $ps; Handle = $h; Inbox = $inbox; Outbox = $outbox }
}

function Start-UiTranslate([string[]]$texts) {
    $clean = @($texts | ForEach-Object { [string]$_ } | Select-Object -First 30)
    if ($clean.Count -eq 0) { return $null }
    Start-UiTranslateWorker
    $jobId = 'tr-' + (Get-Date -Format 'HHmmssfff') + '-' + (Get-Random -Minimum 100 -Maximum 999)
    $provider = 'auto'
    try {
        if ($script:Settings.translation -and $script:Settings.translation.provider) { $provider = [string]$script:Settings.translation.provider }
    } catch {}
    $script:TranslateState.Inbox.Enqueue([pscustomobject]@{ jobId = $jobId; texts = $clean; provider = $provider })
    return $jobId
}

function Update-UiTranslate {
    $st = $script:TranslateState
    if (-not $st) { return }
    while ($true) {
        $msg = $null
        if (-not $st.Outbox.TryDequeue([ref]$msg)) { break }
        if ($msg) { Send-UiReply $msg }
    }
    if ($st.Handle.IsCompleted) {
        try { $st.Ps.Dispose() } catch {}
        $script:TranslateState = $null
        Write-BridgeLog 'translate worker exited'
    }
}

function Stop-UiTranslate {
    $st = $script:TranslateState
    if (-not $st) { return }
    try { $st.Inbox.Enqueue($null) } catch {}
    try { $st.Ps.Stop() } catch {}
    try { $st.Ps.Dispose() } catch {}
    $script:TranslateState = $null
}

function Get-ZzzWebView2Version {
    $keys = @(
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}',
        'HKLM:\SOFTWARE\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}',
        'HKCU:\SOFTWARE\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}'
    )
    foreach ($k in $keys) {
        try {
            $v = (Get-ItemProperty -Path $k -ErrorAction Stop).pv
            if ($v) { return [string]$v }
        } catch {}
    }
    return ''
}

function Get-ZzzNetRelease {
    try { return [int](Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full' -ErrorAction Stop).Release } catch { return 0 }
}

function Test-ZzzUrl([string]$Url, [int]$TimeoutSec = 4, [switch]$Direct) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $old = $null
    try {
        $old = [Net.WebRequest]::DefaultWebProxy
        if ($Direct) { Set-ZzzDirectNetwork } else { Set-ZzzPreferredNetwork }
        $r = Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec $TimeoutSec -ErrorAction Stop
        return [pscustomobject]@{ ok = $true; ms = [int]$sw.ElapsedMilliseconds; code = [int]$r.StatusCode }
    } catch {
        return [pscustomobject]@{ ok = $false; ms = [int]$sw.ElapsedMilliseconds; code = 0; error = $_.Exception.Message }
    } finally {
        try { if ($old) { [Net.WebRequest]::DefaultWebProxy = $old } } catch {}
    }
}

function Get-ZzzDiskFreeMB([string]$Path) {
    try {
        $root = [IO.Path]::GetPathRoot([IO.Path]::GetFullPath($Path))
        $d = New-Object System.IO.DriveInfo($root)
        return [long]($d.AvailableFreeSpace / 1MB)
    } catch { return -1 }
}

function Get-EnvCheck {
    # 1.4.0 运行环境自检：用户点「环境诊断」时跑一遍，给每条一个 ok/warn/fail 和修法。
    $rows = New-Object System.Collections.ArrayList
    $add = { param($k, $l, $s, $d, $h) $null = $rows.Add([pscustomobject]@{ key = $k; label = $l; status = $s; detail = $d; hint = $h }) }

    $ver = $PSVersionTable.PSVersion
    if ($ver.Major -gt 5 -or ($ver.Major -eq 5 -and $ver.Minor -ge 1)) {
        & $add 'ps' 'PowerShell' 'ok' ([string]$ver) ''
    } else {
        & $add 'ps' 'PowerShell' 'fail' ([string]$ver) '需要 PowerShell 5.1 或更高。打开 Windows 设置 → 应用 → 可选功能，安装 PowerShell 5.1，或升级到 Windows 10 1903 以上。'
    }

    $os = [Environment]::OSVersion.Version
    if ($os.Build -ge 17763) { & $add 'os' 'Windows 版本' 'ok' ([string]$os) '' }
    else { & $add 'os' 'Windows 版本' 'fail' ([string]$os) '需要 Windows 10 1809（17763）或更高。' }

    $wv = Get-ZzzWebView2Version
    if ($wv) { & $add 'webview2' 'WebView2 运行时' 'ok' $wv '' }
    else { & $add 'webview2' 'WebView2 运行时' 'fail' '未检测到' '安装 Microsoft WebView2 Runtime（常青版）后重启管理器：https://developer.microsoft.com/microsoft-edge/webview2/' }

    $net = Get-ZzzNetRelease
    if ($net -ge 528040) { & $add 'dotnet' '.NET Framework' 'ok' ('4.8 / ' + $net) '' }
    elseif ($net -gt 0) { & $add 'dotnet' '.NET Framework' 'warn' ([string]$net) '建议升级到 .NET Framework 4.8；网页壳依赖它，太低会启动失败。' }
    else { & $add 'dotnet' '.NET Framework' 'warn' '未读到注册表' '如果程序能打开可忽略；打不开时装 .NET Framework 4.8。' }

    $tls12 = $false
    try { $tls12 = (([Net.ServicePointManager]::SecurityProtocol -band [Net.SecurityProtocolType]::Tls12) -ne 0) } catch {}
    if ($tls12) { & $add 'tls' 'TLS 1.2' 'ok' ([string][Net.ServicePointManager]::SecurityProtocol) '' }
    else { & $add 'tls' 'TLS 1.2' 'fail' ([string][Net.ServicePointManager]::SecurityProtocol) '系统禁用了 TLS 1.2，GameBanana / GitHub 都会连不上。用「游戏修复」或 InetCpl.cpl 里重新勾选 TLS 1.2。' }

    $proxyOn = $true
    try { $proxyOn = Test-ZzzSystemProxy } catch {}
    $proxyEnv = [Environment]::GetEnvironmentVariable('HTTPS_PROXY')
    if ($proxyOn) { & $add 'proxy' '系统代理' 'warn' ('已开启' + $(if ($proxyEnv) { '（含环境变量）' } else { '' })) '开着梯子时，如果 GameBanana 连不上，试试关掉代理或把代理软件切到「规则模式」。管理器会自动在代理/直连之间切换。' }
    else { & $add 'proxy' '系统代理' 'ok' '未开启（直连）' '' }

    $gb = Test-ZzzUrl 'https://gamebanana.com/apiv11/Game/19567/ProfilePage' 4
    if ($gb.ok) { & $add 'gb' 'GameBanana 连接' 'ok' ('直连 ' + $gb.ms + ' ms') '' }
    else {
        $gb2 = Test-ZzzUrl 'https://gamebanana.com/apiv11/Game/19567/ProfilePage' 4 -Direct
        if ($gb2.ok) { & $add 'gb' 'GameBanana 连接' 'warn' ('走代理失败，直连 ' + $gb2.ms + ' ms 可用') '代理软件可能拦了 GameBanana。把「gamebanana.com」加进代理白名单，或关闭代理。' }
        else { & $add 'gb' 'GameBanana 连接' 'fail' ('失败：' + $gb.error) 'GameBanana 被墙/被运营商拦截。开梯子（全局或给 gamebanana.com 加规则）后重试；不开梯子只能看本地缓存。' }
    }

    $tr = Test-ZzzUrl 'https://m.youdao.com/' 4
    if ($tr.ok) { & $add 'translate' '翻译服务（有道）' 'ok' ('可用 ' + $tr.ms + ' ms') '' }
    else {
        $tr2 = Test-ZzzUrl 'https://translate.googleapis.com/translate_a/single?client=gtx&sl=auto&tl=zh-CN&dt=t&q=hello' 4
        if ($tr2.ok) { & $add 'translate' '翻译服务（Google 备用）' 'ok' ('有道不可达，Google 可用 ' + $tr2.ms + ' ms') '有道走国内直连，通常不需要梯子；现在会退回 Google / MyMemory。' }
        else { & $add 'translate' '翻译服务' 'warn' '有道和 Google 都不可达（会退回 MyMemory / 显示原文）' '不影响刷列表和下载；只是详情慢一点、可能显示英文原文。' }
    }

    $appWritable = $false
    try {
        $probe = Join-Path $script:AppDir ('.diag-' + [Guid]::NewGuid().ToString('N') + '.tmp')
        [IO.File]::WriteAllText($probe, 'ok')
        Remove-Item -LiteralPath $probe -Force
        $appWritable = $true
    } catch {}
    if ($appWritable) { & $add 'appdir' '安装目录可写' 'ok' ([string]$script:AppDir) '' }
    else { & $add 'appdir' '安装目录可写' 'fail' ([string]$script:AppDir) '程序装在 C:\Program Files 等受保护目录，普通权限写不进去（壁纸、缓存、备份都会失败）。把整个文件夹移到 D 盘或用户目录。' }

    $tempWritable = $false
    try {
        $tf = Join-Path $env:TEMP ('.zzz-diag-' + [Guid]::NewGuid().ToString('N') + '.tmp')
        [IO.File]::WriteAllText($tf, 'ok')
        Remove-Item -LiteralPath $tf -Force
        $tempWritable = $true
    } catch {}
    if ($tempWritable) { & $add 'temp' '临时目录可写' 'ok' ([string]$env:TEMP) '' }
    else { & $add 'temp' '临时目录可写' 'fail' ([string]$env:TEMP) '清理 %TEMP% 或改环境变量 TEMP 到可写目录。' }

    $freeMB = Get-ZzzDiskFreeMB $script:AppDir
    if ($freeMB -lt 0) { & $add 'disk' '磁盘空间' 'warn' '读不到' '' }
    elseif ($freeMB -lt 512) { & $add 'disk' '磁盘空间' 'fail' ($freeMB.ToString() + ' MB') '至少留 2 GB；MOD 解压要占空间。' }
    elseif ($freeMB -lt 2048) { & $add 'disk' '磁盘空间' 'warn' ($freeMB.ToString() + ' MB') '建议留 2 GB 以上。' }
    else { & $add 'disk' '磁盘空间' 'ok' ($freeMB.ToString() + ' MB') '' }

    $zinfo = $null
    try { $zinfo = Resolve-ZzzSevenZip -Refresh } catch {}
    if ($zinfo) {
        $zdetail = [string]$zinfo.Path
        if ($zinfo.Version) { $zdetail = '7-Zip ' + $zinfo.Version + ' · ' + $zdetail }
        & $add '7z' '7-Zip（.7z/.rar 解压）' 'ok' $zdetail ''
    } else {
        $saved7z = ''
        try { $saved7z = [string]$script:Settings.sevenZip } catch {}
        if ($saved7z) {
            & $add '7z' '7-Zip（.7z/.rar 解压）' 'warn' ('未找到（已保存路径不可用：' + $saved7z + '）') 'zip 包不受影响；到「更多 → 设置 → 7-Zip 路径」重新选择 7z.exe，或清空后留空自动检测。也可从 https://www.7-zip.org/ 安装官方 7-Zip。'
        } else {
            & $add '7z' '7-Zip（.7z/.rar 解压）' 'warn' '未找到' 'zip 包不受影响；需要解压 .7z/.rar 请从 https://www.7-zip.org/ 安装官方 7-Zip，然后到「更多 → 设置 → 7-Zip 路径」选择 7z.exe 或留空自动检测。'
        }
    }

    $longPaths = 0
    try { $longPaths = [int](Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem' -ErrorAction Stop).LongPathsEnabled } catch {}
    if ($longPaths -eq 1) { & $add 'longpath' '长路径支持' 'ok' '已启用' '' }
    else { & $add 'longpath' '长路径支持' 'warn' '未启用' '个别名字很长的 MOD 会解压失败。管理员运行：reg add "HKLM\SYSTEM\CurrentControlSet\Control\FileSystem" /v LongPathsEnabled /t REG_DWORD /d 1 /f 然后重启。' }

    $fail = @($rows | Where-Object { $_.status -eq 'fail' }).Count
    $warn = @($rows | Where-Object { $_.status -eq 'warn' }).Count
    $okCount = @($rows | Where-Object { $_.status -eq 'ok' }).Count
    $verdict = if ($fail -gt 0) { '有 ' + $fail + ' 项会直接影响使用，先按提示修' } elseif ($warn -gt 0) { '能用，但有 ' + $warn + ' 项建议优化' } else { '环境正常' }
    return [pscustomobject]@{
        items = @($rows)
        ok = $okCount
        warn = $warn
        fail = $fail
        verdict = $verdict
        checkedAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
    }
}

function Export-ZzzDiag {
    # 1.4.0 一键诊断包：环境、设置（脱敏）、桥日志尾巴、最近作业结果、屏幕/DPI。
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $stage = Join-Path $env:TEMP ('zzz-diag-' + $stamp)
    try { $null = New-Item -ItemType Directory -Path $stage -Force } catch { throw '建不了临时目录' }
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    try {
        $envInfo = Get-EnvCheck
        [IO.File]::WriteAllText((Join-Path $stage 'env.json'), ($envInfo | ConvertTo-Json -Depth 6), $utf8)
    } catch {}
    try {
        $cfgJson = $script:Settings | ConvertTo-Json -Depth 8
        $cfgJson = [regex]::Replace($cfgJson, '(?i)("(?:password|passwd|token|secret|cookie|apiKey)"\s*:\s*")[^"]*"', '$1***"')
        [IO.File]::WriteAllText((Join-Path $stage 'settings.json'), $cfgJson, $utf8)
    } catch {}
    try {
        $log = Join-Path $script:AppDir 'webui-bridge.log'
        if (Test-Path -LiteralPath $log) {
            $lines = @(Get-Content -LiteralPath $log -Encoding UTF8 -Tail 400)
            [IO.File]::WriteAllText((Join-Path $stage 'bridge.log'), ($lines -join [string][char]13 + [string][char]10), $utf8)
        }
    } catch {}
    try {
        $jobs = @()
        foreach ($d in @(Get-ChildItem -LiteralPath (Get-ZzzJobRoot) -Directory -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 10)) {
            $req = $null; $res = $null
            try { $req = Get-Content -LiteralPath (Join-Path $d.FullName 'request.json') -Raw -Encoding UTF8 | ConvertFrom-Json } catch {}
            try { $res = Get-Content -LiteralPath (Join-Path $d.FullName 'result.json') -Raw -Encoding UTF8 | ConvertFrom-Json } catch {}
            $jobs += [pscustomobject]@{ dir = $d.Name; at = $d.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss'); cmd = $(if ($req) { [string]$req.cmd } else { '' }); result = $res }
        }
        [IO.File]::WriteAllText((Join-Path $stage 'jobs.json'), ($jobs | ConvertTo-Json -Depth 6), $utf8)
    } catch {}
    try {
        $info = [pscustomobject]@{
    version = [string]$script:AppVersion
            appDir = [string]$script:AppDir
            ps = [string]$PSVersionTable.PSVersion
            os = [string][Environment]::OSVersion.Version
            arch = [string]$env:PROCESSOR_ARCHITECTURE
            screen = $(try { (@([System.Windows.Forms.Screen]::AllScreens) | ForEach-Object { $_.Bounds.Width.ToString() + 'x' + $_.Bounds.Height.ToString() }) -join ', ' } catch { '' })
            temp = [string]$env:TEMP
            generatedAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        }
        [IO.File]::WriteAllText((Join-Path $stage 'info.json'), ($info | ConvertTo-Json -Depth 4), $utf8)
    } catch {}
    $zip = Join-Path $script:AppDir ('zzz-diag-' + $stamp + '.zip')
    try {
        if (Test-Path -LiteralPath $zip) { Remove-Item -LiteralPath $zip -Force }
        Compress-Archive -Path (Join-Path $stage '*') -DestinationPath $zip -Force
    } catch { throw ('打包失败：' + $_.Exception.Message) }
    try { Remove-Item -LiteralPath $stage -Recurse -Force } catch {}
    return [pscustomobject]@{ path = $zip; name = (Split-Path -Leaf $zip); dir = (Split-Path -Parent $zip) }
}

if (-not ('ZzzStdinPump' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Concurrent;
using System.IO;
using System.Text;
using System.Threading;

public static class ZzzStdinPump {
    public static BlockingCollection<string> Start() {
        var q = new BlockingCollection<string>();
        var t = new Thread(() => {
            try {
                var r = new StreamReader(Console.OpenStandardInput(), new UTF8Encoding(false));
                string line;
                while ((line = r.ReadLine()) != null) q.Add(line);
            } catch { }
            finally { try { q.CompleteAdding(); } catch { } }
        });
        t.IsBackground = true;
        t.Name = "zzz-stdin";
        t.Start();
        return q;
    }
}
'@
}

function Get-GameBoardsState {
    $list = @()
    if (-not (Test-Path -LiteralPath $script:GameBoardsFile -PathType Leaf)) { return $list }
    $obj = $null
    try {
        $raw = Get-Content -LiteralPath $script:GameBoardsFile -Raw -Encoding UTF8
        if (-not $raw -or -not $raw.Trim()) { return $list }
        $obj = $raw | ConvertFrom-Json
    } catch {
        Write-Log ('gameboards.json 读取失败，已按空列表处理：' + $_.Exception.Message)
        try { Copy-Item -LiteralPath $script:GameBoardsFile -Destination ($script:GameBoardsFile + '.bak') -Force -ErrorAction Stop } catch { Write-Log ('gameboards.json 备份失败：' + $_.Exception.Message) }
        return $list
    }
    if ($null -eq $obj) { return $list }
    $rawBoards = $null
    try { $rawBoards = $obj.boards } catch { $rawBoards = $null }
    if ($null -eq $rawBoards) { return $list }
    foreach ($b in @($rawBoards)) {
        if ($null -eq $b) { continue }
        $id = [string]$b.id
        $name = [string]$b.name
        if (-not $id.Trim() -or -not $name.Trim()) { continue }
        $icon = [string]$b.icon
        $icon = $icon.Trim()
        if (-not $icon -or $icon.Length -gt 8) { $icon = '🎮' }
        $accent = ([string]$b.accent).Trim()
        if ($accent -notmatch '^#[0-9a-fA-F]{6}$') { $accent = '#67DCE7' }
        $list += [pscustomobject]@{
            id = $id.Trim()
            name = $name.Trim()
            icon = $icon
            accent = $accent
            launcherExe = ([string]$b.launcherExe).Trim()
            launcherArgs = ([string]$b.launcherArgs).Trim()
            gameDir = ([string]$b.gameDir).Trim()
            website = ([string]$b.website).Trim()
            notes = ([string]$b.notes).Trim()
        }
    }
    return $list
}

function Save-GameBoardsFile($Boards) {
    $rows = @()
    foreach ($b in @($Boards)) {
        $rows += [pscustomobject]@{
            id = [string]$b.id
            name = [string]$b.name
            icon = [string]$b.icon
            accent = [string]$b.accent
            launcherExe = [string]$b.launcherExe
            launcherArgs = [string]$b.launcherArgs
            gameDir = [string]$b.gameDir
            website = [string]$b.website
            notes = [string]$b.notes
        }
    }
    $json = ([pscustomobject]@{ schema = 1; boards = @($rows) }) | ConvertTo-Json -Depth 6
    Write-Utf8NoBom $script:GameBoardsFile $json
}

function Get-GameBoardsInfo {
    $rows = @()
    foreach ($b in @(Get-GameBoardsState)) {
        $exeOk = $false
        if ($b.launcherExe) { try { $exeOk = Test-Path -LiteralPath $b.launcherExe -PathType Leaf } catch { $exeOk = $false } }
        $dirOk = $false
        if ($b.gameDir) { try { $dirOk = Test-Path -LiteralPath $b.gameDir -PathType Container } catch { $dirOk = $false } }
        $rows += [pscustomobject]@{
            id = $b.id; name = $b.name; icon = $b.icon; accent = $b.accent
            launcherExe = $b.launcherExe; launcherArgs = $b.launcherArgs
            gameDir = $b.gameDir; website = $b.website; notes = $b.notes
            exeExists = $exeOk; dirExists = $dirOk
        }
    }
    return [pscustomobject]@{
        builtin = [pscustomobject]@{
            id = 'zzz'
            name = '绝区零'
            subtitle = 'MOD 管理 · 浏览 / 安装 / XXMI 启动'
            icon = '🎮'
            accent = '#F5E600'
        }
        boards = @($rows)
    }
}

function Save-GameBoard($req) {
    $boardId = ([string]$req.boardId).Trim()
    if ($boardId -eq 'zzz') { throw '绝区零板块由管理器内置，不能修改' }
    $name = ([string]$req.name).Trim()
    if (-not $name) { throw '请填写游戏名称' }
    if ($name.Length -gt 40) { throw '游戏名称不能超过 40 个字' }
    $icon = ([string]$req.icon).Trim()
    if (-not $icon) { $icon = '🎮' }
    if ($icon.Length -gt 8) { throw '图标不能超过 8 个字符' }
    $accent = ([string]$req.accent).Trim()
    if ($accent -notmatch '^#[0-9a-fA-F]{6}$') { $accent = '#67DCE7' }
    $exePath = (([string]$req.launcherExe).Trim()).Trim('"')
    $argLine = ([string]$req.launcherArgs).Trim()
    $gameDir = (([string]$req.gameDir).Trim()).Trim('"')
    $website = ([string]$req.website).Trim()
    $notes = ([string]$req.notes).Trim()
    if ($exePath.Length -gt 500) { throw '启动程序路径不能超过 500 个字符' }
    if ($argLine.Length -gt 500) { throw '启动参数不能超过 500 个字符' }
    if ($gameDir.Length -gt 500) { throw '游戏目录不能超过 500 个字符' }
    if ($website.Length -gt 500) { throw '官网链接不能超过 500 个字符' }
    if ($notes.Length -gt 500) { throw '备注不能超过 500 个字符' }
    if ($website -and $website -notmatch '^https?://') { throw '官网链接必须以 http:// 或 https:// 开头' }
    $boards = @(Get-GameBoardsState)
    $id = $boardId
    if ($boardId) {
        $hit = @($boards | Where-Object { $_.id -eq $boardId }).Count -gt 0
        if (-not $hit) { throw '找不到要修改的游戏板块（可能已被删除）' }
    } else {
        do { $id = 'b' + [Guid]::NewGuid().ToString('N').Substring(0, 12) } while (@($boards | Where-Object { $_.id -eq $id }).Count -gt 0)
    }
    $row = [pscustomobject]@{
        id = $id; name = $name; icon = $icon; accent = $accent
        launcherExe = $exePath; launcherArgs = $argLine; gameDir = $gameDir
        website = $website; notes = $notes
    }
    $next = @()
    $replaced = $false
    foreach ($b in $boards) {
        if ($b.id -eq $id) { $next += $row; $replaced = $true } else { $next += $b }
    }
    if (-not $replaced) { $next += $row }
    Save-GameBoardsFile $next
    $info = Get-GameBoardsInfo
    return [pscustomobject]@{ saved = $true; id = $id; boards = @($info.boards) }
}

function Remove-GameBoard([string]$Id) {
    $boardId = ([string]$Id).Trim()
    if ($boardId -eq 'zzz') { throw '绝区零板块由管理器内置，不能删除' }
    if (-not $boardId) { throw '缺少要删除的板块 id' }
    $boards = @(Get-GameBoardsState)
    if (@($boards | Where-Object { $_.id -eq $boardId }).Count -eq 0) { throw '找不到要删除的游戏板块（可能已被删除）' }
    $next = @($boards | Where-Object { $_.id -ne $boardId })
    Save-GameBoardsFile $next
    $info = Get-GameBoardsInfo
    return [pscustomobject]@{ deleted = $true; id = $boardId; boards = @($info.boards) }
}

function Start-GameBoard([string]$Id) {
    $boardId = ([string]$Id).Trim()
    if (-not $boardId) { throw '缺少要启动的板块 id' }
    if ($boardId -eq 'zzz') { throw '绝区零请使用现有的启动按钮' }
    $boards = @(Get-GameBoardsState)
    $b = $boards | Where-Object { $_.id -eq $boardId } | Select-Object -First 1
    if (-not $b) { throw '找不到这个游戏板块（可能已被删除）' }
    $exe = [string]$b.launcherExe
    if (-not $exe) { throw ('还没有为「' + $b.name + '」选择启动程序，请先编辑板块选择启动程序') }
    if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) { throw ('启动程序不存在：' + $exe + '，请编辑板块重新选择') }
    $resolvedExe = $exe
    try { $resolvedExe = (Resolve-Path -LiteralPath $exe -ErrorAction Stop).Path } catch {}
    $wd = [string]$b.gameDir
    if (-not $wd -or -not (Test-Path -LiteralPath $wd -PathType Container)) { $wd = Split-Path -Parent $resolvedExe }
    $argLine = [string]$b.launcherArgs
    try {
        if ($argLine) { $proc = Start-Process -FilePath $resolvedExe -ArgumentList $argLine -WorkingDirectory $wd -PassThru -ErrorAction Stop }
        else { $proc = Start-Process -FilePath $resolvedExe -WorkingDirectory $wd -PassThru -ErrorAction Stop }
    } catch {
        throw ('启动失败：' + $_.Exception.Message)
    }
    return [pscustomobject]@{ started = $true; pid = [int]$proc.Id; exe = $resolvedExe }
}

function Start-UiBridge {
    # 常驻后端：一行一个 JSON 请求，一行一个 JSON 回复
    try { [Console]::InputEncoding = New-Object System.Text.UTF8Encoding($false) } catch {}
    try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false) } catch {}
    $script:SuppressDialogs = $true
    # 网页壳没有走 WinForms 的启动修复流程，这里补上：快捷方式、ZZMI 启动路径、Mods 目录。
    Write-BridgeLog 'bridge starting'
    Repair-XxmiEnvironment
    try { Resolve-StaleAppUpdate } catch {}
    Write-BridgeLog 'bridge repair done'
    Send-UiReply ([pscustomobject]@{ id = 0; ok = $true; ready = $true })
    $script:UiJobs = @{}
    # 1.4.1：Console.In.ReadLineAsync 在 stdin 上会同步阻塞，下载期间进度事件只能等
    # 下一条命令到达才一起冲出去（看起来像卡在 950 KB/s）。改为独立线程阻塞读 + 队列，
    # 主循环每 80ms 取一次命令，即使没有输入也持续推送作业进度。
    $inbox = $null
    try { $inbox = [ZzzStdinPump]::Start() } catch { Write-BridgeLog ('stdin pump failed: ' + $_.Exception.Message) }
    if (-not $inbox) { $inbox = New-Object 'System.Collections.Concurrent.BlockingCollection[string]' }
    while ($true) {
        $line = $null
        $got = $false
        try { $got = $inbox.TryTake([ref]$line, 80) } catch { break }
        try { Update-UiJobs } catch { Write-BridgeLog ('jobs pump: ' + $_.Exception.Message) }
        try { Update-UiTranslate } catch { Write-BridgeLog ('translate pump: ' + $_.Exception.Message) }
        if (-not $got) {
            if ($inbox.IsCompleted) { break }
            continue
        }
        if ($line.Trim() -eq '') { continue }
        if ([int][char]$line[0] -eq 0xFEFF) { $line = $line.Substring(1) }
        $id = 0
        try {
            $req = $line | ConvertFrom-Json
            if ($null -ne $req.id -and "$($req.id)" -ne '') { $tmpId = 0L; if ([int64]::TryParse([string]$req.id, [ref]$tmpId)) { $id = $tmpId } }
            $cmd = [string]$req.cmd
            $swCmd = [Diagnostics.Stopwatch]::StartNew()
            switch ($cmd) {
                'ping' { Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = 'pong' }) }
                'iconSync' {
                    $iconFolders = @($req.folders | ForEach-Object { [string]$_ })
                    $iconItems = @(Sync-LocalModIcons $iconFolders)
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = ([pscustomobject]@{ items = $iconItems; matched = @($iconItems | Where-Object { $_.matched }).Count }) })
                }
                'modSizes' {
                    $requested = @($req.folders | ForEach-Object { [string]$_ })
                    $sizeItems = @()
                    foreach ($d in @(Get-InstalledMods)) {
                        if ($requested.Count -gt 0 -and $requested -notcontains $d.Name) { continue }
                        $sizeItems += [pscustomobject]@{ folder = [string]$d.Name; size = [long](Get-ModDirectorySize $d.FullName) }
                        Start-Sleep -Milliseconds 15
                    }
                    Save-ModSizeCache
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = ([pscustomobject]@{ items = @($sizeItems) }) })
                }
                'list' { Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = (Get-UiSnapshot) }) }
                'refresh' { Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = (Get-UiSnapshot) }) }
                'wallpapers' {
                    $w = if ([bool]$req.force) { @(Get-WallpaperLibrary -Force) } else { @(Get-WallpaperLibrary) }
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = ([pscustomobject]@{
                                    wallpapers = @($w)
                                    generatedAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
                                }) })
                }
                'sceneProject' {
                    # 引擎建场景要 project.json（type/file/preview/general.props）；这里只回文本，大小封顶 512KB。
                    $dir = Resolve-SceneWallpaperDir ([string]$req.dir)
                    $pj = Join-Path $dir 'project.json'
                    if (-not (Test-Path -LiteralPath $pj -PathType Leaf)) { throw '这个壁纸项目没有 project.json' }
                    $len = [long](Get-Item -LiteralPath $pj).Length
                    if ($len -gt 524288) { throw ('project.json 太大: ' + $len) }
                    $txt = [IO.File]::ReadAllText($pj, [Text.Encoding]::UTF8)
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = ([pscustomobject]@{ dir = $dir; text = $txt }) })
                }
                'scenePkg' {
                    # 分块读 scene.pkg。preview.gif 只有一百多像素，原生 4K 画面必须由网页里的 WebGL 引擎解包渲染。
                    $dir = Resolve-SceneWallpaperDir ([string]$req.dir)
                    $name = [string]$req.name
                    if (-not $name) { $name = 'scene.pkg' }
                    if (($name -notmatch '^[A-Za-z0-9_.-]+$') -or ($name -match '\.\.')) { throw ('非法的包名: ' + $name) }
                    $pk = [IO.Path]::GetFullPath((Join-Path $dir $name))
                    $dirFull = [IO.Path]::GetFullPath($dir).TrimEnd('\', '/') + '\'
                    if (-not $pk.StartsWith($dirFull, [StringComparison]::OrdinalIgnoreCase)) { throw '包路径越界' }
                    if (-not (Test-Path -LiteralPath $pk -PathType Leaf)) { throw ('找不到 ' + $name) }
                    $size = [long](Get-Item -LiteralPath $pk).Length
                    $off = [long]$req.off
                    if ($off -lt 0 -or $off -gt $size) { throw ('偏移越界: ' + $off) }
                    $len = [long]$req.len
                    if ($len -le 0) { $len = 4194304 }
                    if ($len -gt 8388608) { $len = 8388608 }
                    if (($off + $len) -gt $size) { $len = $size - $off }
                    $buf = New-Object byte[] ([int]$len)
                    $read = 0
                    $fs = [IO.File]::Open($pk, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
                    try {
                        [void]$fs.Seek($off, [IO.SeekOrigin]::Begin)
                        while ($read -lt $len) {
                            $n = $fs.Read($buf, [int]$read, [int]($len - $read))
                            if ($n -le 0) { break }
                            $read += $n
                        }
                    } finally { $fs.Dispose() }
                    $b64 = if ($read -gt 0) { [Convert]::ToBase64String($buf, 0, [int]$read) } else { '' }
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = ([pscustomobject]@{
                                    name = $name; size = $size; off = $off; len = $read; b64 = $b64
                                }) })
                }
                'modGroups' {
                    $action = ([string]$req.action).Trim().ToLowerInvariant()
                    $groups = @(Get-CustomModGroups)
                    $resultGroup = $null
                    $resultFolder = ''
                    $resultGroupId = ''
                    $resultGroupLabel = ''
                    if ($action -eq 'create' -or $action -eq 'rename') {
                        $name = ([string]$req.name).Trim()
                        if (-not $name -or $name.Length -gt 30) { throw '分类名称需为 1–30 个字符' }
                        if (@($groups | Where-Object { $_.name -ieq $name -and ($action -ne 'rename' -or [string]$_.id -ne [string]$req.groupId) }).Count -gt 0) { throw '已经有同名分类' }
                        if ($action -eq 'create') {
                            if ($groups.Count -ge 50) { throw '最多可创建 50 个自定义分类' }
                            $gid = [Guid]::NewGuid().ToString('N').Substring(0, 12)
                            $icon = Save-CustomModGroupIcon ([string]$req.icon) $gid
                            $resultGroup = [pscustomobject]@{ id = $gid; name = $name; icon = [string]$icon }
                            $script:Settings.customModGroups = @($groups + $resultGroup)
                        } else {
                            $found = @(Get-CustomModGroup ([string]$req.groupId))
                            if ($found.Count -eq 0) { throw '找不到这个自定义分类' }
                            $resultGroup = $found[0]
                            $newIcon = if ($req.PSObject.Properties['icon']) { [string]$req.icon } else { [string]$resultGroup.icon }
                            $resultGroup.icon = Save-CustomModGroupIcon $newIcon ([string]$resultGroup.id) ([string]$resultGroup.icon)
                            $resultGroup.name = $name
                        }
                    } elseif ($action -eq 'delete') {
                        $gid = [string]$req.groupId
                        if (@(Get-CustomModGroup $gid).Count -eq 0) { throw '找不到这个自定义分类' }
                        $script:Settings.customModGroups = @($groups | Where-Object { [string]$_.id -ne $gid })
                        if ($script:Settings.customModAssignments -is [Collections.IDictionary]) {
                            foreach ($key in @($script:Settings.customModAssignments.Keys)) {
                                if ([string]$script:Settings.customModAssignments[$key] -eq $gid) { $script:Settings.customModAssignments.Remove($key) }
                            }
                        }
                        Remove-CustomModGroupIcon $gid
                    } elseif ($action -eq 'assign') {
                        $folder = [string]$req.folder
                        $target = @(Get-InstalledMods | Where-Object { $_.Name -eq $folder -or (Get-BaseName $_.Name) -eq (Get-BaseName $folder) } | Select-Object -First 1)
                        if ($target.Count -eq 0) { throw '找不到这个 MOD 目录' }
                        $gid = [string]$req.groupId
                        if ($gid) {
                            $found = @(Get-CustomModGroup $gid)
                            if ($found.Count -eq 0) { throw '找不到目标自定义分类' }
                            $resultGroupLabel = [string]$found[0].name
                        }
                        Set-CustomModAssignment $target[0].Name $gid
                        $resultFolder = [string]$target[0].Name
                        $resultGroupId = $gid
                    } else { throw ('未知的分类操作：' + $action) }
                    Save-Settings
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = ([pscustomobject]@{
                        groups = @(Get-CustomModGroups); group = $resultGroup; folder = $resultFolder
                        groupId = $resultGroupId; groupLabel = $resultGroupLabel
                    }) })
                }
                'toggle' {
                    $folder = [string]$req.folder
                    $want = [bool]$req.on
                    $target = @(Get-InstalledMods | Where-Object { $_.Name -eq $folder -or (Get-BaseName $_.Name) -eq (Get-BaseName $folder) } | Select-Object -First 1)
                    if ($target.Count -eq 0) { throw '找不到这个 MOD 目录（可能已被改名或删除）' }
                    $newDir = Set-ModEnabled $target[0] $want
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = ([pscustomobject]@{
                                        folder = [string]$newDir.Name
                                        dir = [string]$newDir.FullName
                                        enabled = [bool](Get-ModEnabled $newDir)
                                    }) })
                }
                'xxmiInfo' {
                    # 1.4.5：只回轻量状态，保证点「部署 XXMI」后面板立刻出来；
                    # 完整哈希 + 杀软记录由面板里的「检查」按钮调用 xxmiDiag 按需执行。
                    $data = Get-XxmiDeployInfo
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = $data })
                }
                'xxmiDiag' {
                    $dg = Get-XxmiDiagnostics
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = $dg })
                }
                'xxmiFixCache' {
                    # 1.4.7：只补运行库包缓存（Resources\Packages\XXMI）并关掉 XXMI 自带自动下载，不重装文件。
                    try {
                        $fx = Repair-XxmiPackageCache
                        Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = ([pscustomobject]@{ ok = $true; packageCacheOk = [bool]$fx.packageCacheOk; packageCacheMissing = @($fx.packageCacheMissing); packageCacheVersion = [string]$fx.packageCacheVersion; path = [string]$fx.Path; extracted = @($fx.Extracted); info = (Get-XxmiDeployInfo) }) })
                    } catch {
                        $raw = [string]$_.Exception.Message
                        $code = 'INSTALL_FAILED'; $msg = $raw
                        if ($raw -match '^([A-Z][A-Z0-9_]+)\|(.*)$') { $code = $Matches[1]; $msg = $Matches[2] }
                        Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = ([pscustomobject]@{ ok = $false; code = $code; message = $msg }) })
                    }
                }
                'xxmiInstall' {
                    # 1.4.6：离线/在线双模式部署交给后台作业（下载 60MB+ 不阻塞桥），进度经 job 事件推送。
                    $src = ([string]$req.source).Trim().ToLower()
                    if (-not $src) { $src = 'offline' }
                    if ($src -ne 'offline' -and $src -ne 'online') {
                        Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = ([pscustomobject]@{ ok = $false; code = 'INSTALL_FAILED'; message = ('未知的部署方式：' + $src) }) })
                    } else {
                        $lk = Read-XxmiInstallLock
                        if ($lk.Busy) {
                            $holder = if ($lk.JobId) { '（' + $lk.JobId + '）' } else { '' }
                            Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = ([pscustomobject]@{ ok = $false; code = 'BUSY'; message = ('另一个 XXMI 部署任务正在进行' + $holder + '，请等它完成') }) })
                        } else {
                            $jobId = Start-UiJob 'xxmiInstall' ([pscustomobject]@{ source = $src; target = [string]$req.target })
                            Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = ([pscustomobject]@{ ok = $true; jobId = $jobId; async = $true }) })
                        }
                    }
                }
                'xxmiShortcut' {
                    # 已装好但快捷方式缺失时单独重试，不重装任何文件
                    try {
                        $stX = Get-XxmiState
                        if (-not $stX.Launcher -or -not (Test-Path -LiteralPath ([string]$stX.Launcher))) {
                            Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = ([pscustomobject]@{ ok = $false; code = 'SHORTCUT_FAILED'; message = '还没有安装 XXMI Launcher，请先部署 XXMI' }) })
                        } else {
                            $okSc = $false
                            try { $okSc = [bool](New-XxmiDesktopShortcut ([string]$stX.Launcher)) } catch { $okSc = $false }
                            if (-not $okSc) {
                                Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = ([pscustomobject]@{ ok = $false; code = 'SHORTCUT_FAILED'; message = '创建桌面快捷方式失败：桌面不可写或被安全软件拦截' }) })
                            } else {
                                $sp = ''
                                foreach ($d in @([Environment]::GetFolderPath('Desktop'), (Join-Path $env:PUBLIC 'Desktop'))) {
                                    if ($d) { $p = Join-Path $d 'XXMI 启动器.lnk'; if (Test-Path -LiteralPath $p) { $sp = $p; break } }
                                }
                                Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = ([pscustomobject]@{ ok = $true; shortcut = $sp; exists = [bool]($sp -and (Test-Path -LiteralPath $sp)); launcher = [string]$stX.Launcher }) })
                            }
                        }
                    } catch {
                        Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = ([pscustomobject]@{ ok = $false; code = 'SHORTCUT_FAILED'; message = $_.Exception.Message }) })
                    }
                }
                'xxmiUninstall' {
                    $u = Uninstall-XxmiPlugin
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = ([pscustomobject]@{
                                    root = [string]$u.root
                                    removed = [int]$u.removed
                                    keptMods = [bool]$u.keptMods
                                    zzmi = $false
                                    launcher = [string]$u.launcher
                                }) })
                }
                'installZip' {
                    $zip = [string]$req.path
                    if (-not (Test-Path -LiteralPath $zip)) { throw '安装包不存在' }
                    $name = if ($req.name) { [string]$req.name } else { [IO.Path]::GetFileNameWithoutExtension($zip) }
                    $r = Install-ArchiveFile $zip $name '' '本地安装' ''
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = ([pscustomobject]@{ folder = [string]$r }) })
                }
                'gbFeed' {
                    $items = @(Get-GbFeedItems ([int]($req.page -as [int])) ([string]$req.sort) ([string]$req.search) ([int]($req.catId -as [int])) ([string]$req.r18))
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = ([pscustomobject]@{
                        items = $items; count = $items.Count; route = [string]$script:LastGBRoute
                        gameId = [int]$script:GBGameId; siteUrl = [string]$script:Settings.gbSiteUrl
                    }) })
                }
                'gbCategories' {
                    $cats = @(Get-GbCategories)
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = ([pscustomobject]@{ items = $cats }) })
                }
                'gbSiteCheck' {
                    $wantUrl = [string]$req.url
                    $force = [bool]$req.force
                    $mode = [string]$script:Settings.gbSiteMode
                    if (-not $mode) { $mode = 'auto' }
                    $checkedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
                    if (-not $wantUrl -and -not $force -and $script:Settings.gbSiteCheckedAt) {
                        $due = $true
                        try { $due = (((Get-Date) - [datetime]::Parse([string]$script:Settings.gbSiteCheckedAt)).TotalHours -ge 6) } catch {}
                        if (-not $due) {
                            Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = ([pscustomobject]@{
                                ok = $true; skipped = $true; reason = 'notDue'; mode = $mode
                                gameId = [int]$script:GBGameId
                                url = [string]$script:Settings.gbSiteUrl; checkedAt = [string]$script:Settings.gbSiteCheckedAt
                            }) })
                            break
                        }
                    }
                    if (-not $wantUrl -and $mode -eq 'manual' -and -not $force) {
                        # 用户手填过地址后，不再自动实时追踪；只有手动检测或地址失效时才校验。
                        Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = ([pscustomobject]@{
                            ok = $true; skipped = $true; reason = 'manual'; mode = 'manual'
                            gameId = [int]$script:GBGameId
                            url = [string]$script:Settings.gbSiteUrl; checkedAt = [string]$script:Settings.gbSiteCheckedAt
                        }) })
                        break
                    }
                    $oldUrl = [string]$script:Settings.gbSiteUrl
                    $targets = @()
                    if ($wantUrl) { $targets = @($wantUrl) }
                    elseif ($mode -eq 'manual') { $targets = @($oldUrl) }
                    else { $targets = @(@($oldUrl, $script:GBSiteDefault) | Where-Object { $_ } | Select-Object -Unique) }
                    $last = $null; $good = $null
                    foreach ($t in $targets) {
                        $last = Test-GbSiteUrl $t
                        if ($last -and $last.ok) { $good = $last; break }
                    }
                    if ($good) {
                        $newUrl = [string]$good.url
                        $changed = ($newUrl -ne $oldUrl)
                        if ($changed) { Clear-GbSiteCache }
                        $script:Settings.gbSiteUrl = $newUrl
                        $script:Settings.gbSiteMode = $(if ($wantUrl) { 'manual' } else { $mode })
                        $script:Settings.gbSiteCheckedAt = $checkedAt
                        $null = Set-GbActiveSite $newUrl
                        Save-Settings
                        Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = ([pscustomobject]@{
                            ok = $true; skipped = $false; changed = $changed; mode = [string]$script:Settings.gbSiteMode
                            gameId = [int]$good.gameId; url = $newUrl; checkedAt = $checkedAt; route = [string]$good.route; ms = [int]$good.ms; pageOk = [bool]$good.pageOk
                        }) })
                    } else {
                        $script:Settings.gbSiteCheckedAt = $checkedAt
                        Save-Settings
                        $msg = 'GameBanana 站点暂时连不上，请重新复制链接输入。'
                        if ($last -and $last.error) { $msg = [string]$last.error }
                        $tut = $(if ($last -and $last.tutorial) { [string]$last.tutorial } else { (Get-GbSiteTutorial) })
                        Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = ([pscustomobject]@{
                            ok = $false; skipped = $false; mode = $mode; url = $oldUrl; checkedAt = $checkedAt
                            gameId = [int]$script:GBGameId; error = $msg; tutorial = $tut
                        }) })
                    }
                }
                'gbCharacters' {
                    $chars = Get-GbCharacters
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = $chars })
                }
                'oneDragonInfo' {
                    $info = Get-OneDragonInfo
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = $info })
                }
                'oneDragonLaunch' {
                    $od = Get-OneDragonInstall
                    if (-not $od.installed -or -not $od.launcher) { throw '未检测到本机安装的一条龙，请先按 B站教程安装。' }
                    $r = Start-OneDragonApp $od
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = $r })
                }
                'oneDragonInstall' {
                    # 管理器只负责提供安装包，不代下载、不自动安装。
                    # 玩家按 B站教程安装后，oneDragonInfo 会自动识别并切换为“打开一条龙”。
                    $od = Get-OneDragonInstall
                    if ($od.installed -and $od.launcher) {
                        $r = Start-OneDragonApp $od
                        $r | Add-Member -NotePropertyName alreadyInstalled -NotePropertyValue $true -Force
                        Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = $r })
                    } else {
                        $installer = Join-Path $script:AppDir 'onedragon\OneDragon-Installer.exe'
                        if (-not (Test-Path -LiteralPath $installer)) {
                            $fallbacks = @(
                                'E:\onedragon\ZenlessZoneZero-OneDragon-v2.6.2-Full-Environment\OneDragon-Installer.exe',
                                'E:\zzz.one\.claude\OneDragon-Installer.exe'
                            )
                            foreach ($p in $fallbacks) { if (Test-Path -LiteralPath $p) { $installer = $p; break } }
                        }
                        if (Test-Path -LiteralPath $installer) {
                            Start-Process -FilePath 'explorer.exe' -ArgumentList ('/select,"{0}"' -f $installer)
                            Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = ([pscustomobject]@{ started = $false; provided = $true; installer = $installer; folder = (Split-Path -Parent $installer); alreadyInstalled = $false }) })
                        } else {
                            $folder = Join-Path $script:AppDir 'onedragon'
                            if (Test-Path -LiteralPath $folder) { Start-Process -FilePath 'explorer.exe' -ArgumentList ('"{0}"' -f $folder) }
                            throw '随包的一条龙安装包缺失，请按 B站教程从官方 Release 下载安装包。'
                        }
                    }
                }
                'animationInfo' {
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = (Get-AnimationInfo) })
                }
                'animationSave' {
                    $opening = @()
                    $launch = @()
                    foreach ($p in @($req.opening)) {
                        $full = Resolve-AnimationPath ([string]$p)
                        if ($full -and $full -match '(?i)\.(mp4|webm|mov|m4v)$') { $opening += $full }
                    }
                    foreach ($p in @($req.launch)) {
                        $full = Resolve-AnimationPath ([string]$p)
                        if ($full -and $full -match '(?i)\.(mp4|webm|mov|m4v)$') { $launch += $full }
                    }
                    if ($opening.Count -eq 0) { $opening = @($script:DefaultSettings.animations.opening) }
                    if ($launch.Count -eq 0) { $launch = @($script:DefaultSettings.animations.launch) }
                    $script:Settings.animations = @{ opening = @($opening); launch = @($launch) }
                    Save-Settings
                    $result = Get-AnimationInfo
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = $result })
                }
                'gameLaunch' {
                    $r = Start-GameFromUi
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = $r })
                }
                'gameStatus' {
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = (Get-GameLaunchStatus) })
                }
                'gameFocus' {
                    Focus-GameWindow
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = ([pscustomobject]@{ focused = $true }) })
                }
                'gbDetail' {
                    $d = Get-GbDetail ([int]$req.modId)
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = $d })
                }
                'gbTranslate' {
                    # 1.4.0：翻译丢给常驻 worker，逐条事件回前端；这里立刻返回，绝不阻塞桥。
                    $texts = @($req.texts | ForEach-Object { [string]$_ })
                    $trJob = Start-UiTranslate $texts
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = ([pscustomobject]@{ jobId = $trJob; count = $texts.Count; async = $true }) })
                }
                'gbInstall' {
                    $modId = 0
                    if (-not [int]::TryParse(([string]$req.modId).Trim(), [ref]$modId) -or $modId -le 0) {
                        throw '这个 MOD 缺少有效编号，请刷新列表后重试'
                    }
                    $jobId = Start-UiJob 'gbInstall' ([pscustomobject]@{ modId = $modId; name = [string]$req.name })
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = ([pscustomobject]@{ jobId = $jobId; async = $true }) })
                }
                'jobCancel' {
                    $okCancel = Stop-UiJob ([string]$req.jobId) ([string]$req.reason)
                    if (-not $okCancel) { throw '找不到这个任务' }
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = ([pscustomobject]@{ cancelled = $true }) })
                }
                'jobList' {
                    $list = @()
                    foreach ($j in @($script:UiJobs.Values)) {
                        if ($j.hidden) { continue }
                        $l = $j.last
                        $list += [pscustomobject]@{
                            id = $j.id; cmd = $j.cmd; done = [bool]$j.done; active = (-not $j.done)
                            pct = [int]$l.pct; stage = [string]$l.stage; message = [string]$l.message
                            bytes = [long]$l.bytes; total = [long]$l.total; speed = [long]$l.speed
                            started = $j.started.ToString('HH:mm:ss'); updatedAt = [string]$l.updatedAt
                        }
                    }
                    $list = @($list | Sort-Object -Property @{ Expression = { if ($_.active) { 0 } else { 1 } } }, @{ Expression = { $_.id }; Descending = $true })
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = ([pscustomobject]@{ jobs = $list; count = $list.Count }) })
                }
                'appUpdateInfo' {
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = (Get-AppUpdateInfo) })
                }
                'appUpdateCheck' {
                    $force = [bool]$req.force
                    $running = Get-AppUpdateRunningJob @('appUpdateCheck')
                    if ($running) {
                        Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = ([pscustomobject]@{ started = $false; running = $true; data = (Get-AppUpdateInfo) }) })
                    } else {
                        $info = Get-AppUpdateInfo
                        if ((-not $force) -and (-not $info.shouldAutoCheck)) {
                            Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = ([pscustomobject]@{ started = $false; skipped = $true; data = $info }) })
                        } else {
                            $s = Get-AppUpdateState
                            $jobId = Start-UiJob 'appUpdateCheck' ([pscustomobject]@{ current = [string]$script:AppVersion; autoDownload = [bool]$s.autoDownload; auto = (-not $force) }) -Hidden
                            Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = ([pscustomobject]@{ started = $true; jobId = $jobId; data = (Get-AppUpdateInfo) }) })
                        }
                    }
                }
                'appUpdateDownload' {
                    $info = Get-AppUpdateInfo
                    if ($info.downloaded) {
                        Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = ([pscustomobject]@{ started = $false; done = $true; data = $info }) })
                    } elseif ($info.downloadRunning) {
                        Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = ([pscustomobject]@{ started = $false; running = $true; data = $info }) })
                    } elseif (-not $info.latest) {
                        Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = ([pscustomobject]@{ started = $false; upToDate = $true; data = $info }) })
                    } else {
                        $lat = $info.latest
                        $jobId = Start-UiJob 'appUpdateDownload' ([pscustomobject]@{
                            version = [string]$lat.version; url = [string]$lat.assetUrl; size = [long]$lat.assetSize
                            sha256 = [string]$lat.assetSha256; assetName = [string]$lat.assetName; current = [string]$script:AppVersion
                        }) -Hidden
                        Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = ([pscustomobject]@{ started = $true; jobId = $jobId; data = (Get-AppUpdateInfo) }) })
                    }
                }
                'appUpdateApply' {
                    $r = $null
                    try {
                        $r = Invoke-AppUpdateApply
                    } catch {
                        $msg = [string]$_.Exception.Message
                        $code = ''
                        if ($msg -match '^([A-Z][A-Z0-9_]+)\|') { $code = $Matches[1]; $msg = $msg.Substring($Matches[0].Length) }
                        $r = [pscustomobject]@{ ok = $false; code = $code; message = $msg }
                    }
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = $r })
                }
                'appUpdateAck' {
                    $s = Get-AppUpdateState
                    $ver = [string]$req.version
                    if ($s.pending) { $ver = [string]$s.pending.version }
                    if ($ver) { $s.lastShownVersion = $ver }
                    $s.pending = $null
                    Save-AppUpdateState $s
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = (Get-AppUpdateInfo) })
                }
                'appUpdateConfig' {
                    $s = Get-AppUpdateState
                    if ($req.PSObject.Properties['autoCheck'] -and ($null -ne $req.autoCheck)) { $s.autoCheck = [bool]$req.autoCheck }
                    if ($req.PSObject.Properties['autoDownload'] -and ($null -ne $req.autoDownload)) { $s.autoDownload = [bool]$req.autoDownload }
                    Save-AppUpdateState $s
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = (Get-AppUpdateInfo) })
                }
                'envCheck' {
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = (Get-EnvCheck) })
                }
                'diagExport' {
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = (Export-ZzzDiag) })
                }
                'workshopFeed' {
                    $items = @(Get-SteamWorkshopFeed ([string]$req.sort) ([int]($req.days -as [int])) ([string]$req.q) ([int]($req.page -as [int])))
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = ([pscustomobject]@{ items = $items; count = $items.Count; page = [int]($req.page -as [int]) }) })
                }
                'workshopStatus' {
                    $s = Get-SteamClientInfo
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = $s })
                }
                'workshopRepair' {
                    $r = Repair-WallpaperWorkshop
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = $r })
                }
                'workshopDownload' {
                    # 参数名不能叫 id：会跟请求自带的 id 撞成重复键，网页壳解析 JSON 时整条丢掉。
                    $widArg = if ($req.wid) { [string]$req.wid } else { [string]$req.id }
                    $r = Start-WorkshopDownload $widArg ([string]$req.title)
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = $r })
                }
                'steamLogin' {
                    $s = Get-SteamClientInfo
                    if (-not $s.steamPath) { throw '没有找到 Steam 客户端' }
                    try { if (-not $s.running) { Start-Process (Join-Path $s.steamPath 'steam.exe') | Out-Null } } catch {}
                    Start-Process 'steam://openurl/https://store.steampowered.com/login/'
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = ([pscustomobject]@{ opened = $true }) })
                }
                'workshopOpen' {
                    $widArg = if ($req.wid) { [string]$req.wid } else { [string]$req.id }
                    $wid = [regex]::Replace($widArg, '[^0-9]', '')
                    if (-not $wid) { throw '无效的创意工坊编号' }
                    Start-Process ('steam://url/CommunityFilePage/' + $wid)
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = ([pscustomobject]@{ opened = $true }) })
                }
                'importWallpaper' {
                    $ofd = New-Object System.Windows.Forms.OpenFileDialog
                    $ofd.Title = '导入壁纸'
                    $ofd.Filter = '壁纸文件 (视频/图片)|*.mp4;*.webm;*.mov;*.m4v;*.jpg;*.jpeg;*.png;*.gif;*.webp;*.bmp|所有文件 (*.*)|*.*'
                    $ofd.CheckFileExists = $true
                    $ofd.TopMost = $true
                    if ($ofd.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) {
                        Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = ([pscustomobject]@{ cancelled = $true }) })
                    } else {
                        $destDir = Join-Path $script:AppDir 'wallpapers'
                        New-Item -ItemType Directory -Path $destDir -Force | Out-Null
                        $src = $ofd.FileName
                        $name = [IO.Path]::GetFileName($src)
                        $dest = Join-Path $destDir $name
                        if ([IO.Path]::GetFullPath($src) -ne [IO.Path]::GetFullPath($dest)) { Copy-Item -LiteralPath $src -Destination $dest -Force }
                        $script:WallpaperCache = $null
                        $kind = if ([IO.Path]::GetExtension($src) -match '^\.(mp4|webm|mov|m4v)$') { 'video' } else { 'image' }
                        Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = ([pscustomobject]@{ title = [IO.Path]::GetFileNameWithoutExtension($name); kind = $kind; path = $dest; cancelled = $false }) })
                    }
                }
                'chooseAudioFile' {
                    # 给图片 / GIF / 网页壁纸配「背景音乐」：只选不复制，用户往往就想用歌单里那个文件
                    $ofd = New-Object System.Windows.Forms.OpenFileDialog
                    $ofd.Title = '选择背景音乐'
                    $ofd.Filter = '音频文件 (mp3/ogg/wav/flac/m4a)|*.mp3;*.ogg;*.oga;*.opus;*.wav;*.flac;*.m4a;*.aac|所有文件 (*.*)|*.*'
                    $ofd.CheckFileExists = $true
                    $ofd.TopMost = $true
                    if ($ofd.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) {
                        Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = ([pscustomobject]@{ cancelled = $true; path = ''; name = '' }) })
                    } else {
                        $ap = $ofd.FileName
                        Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = ([pscustomobject]@{ cancelled = $false; path = $ap; name = [IO.Path]::GetFileName($ap) }) })
                    }
                }
                'chooseCustomDir' {
                    $owner = [IntPtr]::Zero
                    try {
                        $wp = Get-Process -Name 'ZzzWebShell' -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 } | Select-Object -First 1
                        if ($wp) { $owner = $wp.MainWindowHandle }
                    } catch {}
                    $selected = ''
                    try { $selected = [ZzzModernFolderDialog]::Show($owner, '选择自定义壁纸存放目录', '') } catch {
                        $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
                        $dlg.Description = '选择自定义壁纸存放目录'
                        if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) { $selected = [string]$dlg.SelectedPath }
                    }
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = ([pscustomobject]@{ path = [string]$selected }) })
                }
                'weLaunch' {
                    $s = Get-SteamClientInfo
                    if (-not $s.weExe) { throw '没有找到 Wallpaper Engine，可先在 Steam 里安装或校验文件' }
                    try {
                        if (-not $s.running) { Start-Process -FilePath $s.weExe | Out-Null }
                        else { Start-Process 'steam://run/431960' | Out-Null }
                    } catch {}
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = ([pscustomobject]@{ exe = [string]$s.weExe; running = [bool]$s.running }) })
                }
                'weSettings' {
                    $s = Get-SteamClientInfo
                    if (-not $s.weExe) { throw '没有找到 Wallpaper Engine，可先安装 Steam 版壁纸引擎' }
                    Start-Process -FilePath $s.weExe -ArgumentList '-settings' -ErrorAction SilentlyContinue
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = ([pscustomobject]@{ opened = $true; exe = $s.weExe }) })
                }
                'settingsInfo' {
                    $h = $script:Settings.hotkey
                    $parts = @()
                    if ($h.ctrl) { $parts += 'Ctrl' }
                    if ($h.alt) { $parts += 'Alt' }
                    if ($h.shift) { $parts += 'Shift' }
                    $hk = ($parts -join '+')
                    if ($hk) { $hk += '+' }
                    $hk += [string]$h.key
                    $zi = Get-ZzmiConfigInfo ([string]$script:Settings.launchGame.exe)
                    $zm = if ($zi) { [string]$zi.ModsPath } else { '' }
                    $zsync = $false
                    if ($zm) {
                        try { $zsync = [IO.Path]::GetFullPath($zm) -ieq [IO.Path]::GetFullPath([string]$script:Settings.modsPath) } catch {}
                    }
                    $z7info = $null
                    try { $z7info = Resolve-ZzzSevenZip -Refresh } catch {}
                    $z7resolved = ''
                    $z7ver = ''
                    if ($z7info) { $z7resolved = [string]$z7info.Path; $z7ver = [string]$z7info.Version }
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = ([pscustomobject]@{
                                    modsPath = [string]$script:Settings.modsPath
                                    tempDir = [string]$script:Settings.tempDir
                                    backupDir = [string]$script:Settings.backupDir
                                    backupKeepDays = [int]$script:Settings.backupKeepDays
                                    downloadLimitMBps = [double]$script:Settings.downloadLimitMBps
                                    sevenZip = [string]$script:Settings.sevenZip
                                    sevenZipResolved = $z7resolved
                                    sevenZipVersion = $z7ver
                                    hotkey = $hk
                                    launchExe = [string]$script:Settings.launchGame.exe
                                    zzmiModsPath = $zm
                                    zzmiConfigPath = $(if ($zi) { [string]$zi.ConfigPath } else { '' })
                                    modsPathSynced = $zsync
                                    gbSiteUrl = [string]$script:Settings.gbSiteUrl
                                    gbSiteMode = [string]$script:Settings.gbSiteMode
                                    gbSiteCheckedAt = [string]$script:Settings.gbSiteCheckedAt
                                }) })
                }
                'settingsSave' {
                    $mp = [string]$req.modsPath
                    $syncResult = $null
                    if ($mp) {
                        if (-not (Test-Path -LiteralPath $mp)) { throw 'Mods 目录不存在' }
                        $syncResult = Set-ZzmiLauncherModsPath $mp ([string]$script:Settings.launchGame.exe)
                        $script:Settings.modsPath = [string]$syncResult.ModsPath
                    }
                    if ($null -ne $req.tempDir) { $script:Settings.tempDir = [string]$req.tempDir }
                    if ($null -ne $req.backupDir) { $script:Settings.backupDir = [string]$req.backupDir }
                    if ($null -ne $req.backupKeepDays) {
                        $k = 0
                        if ([int]::TryParse([string]$req.backupKeepDays, [ref]$k) -and $k -ge 0 -and $k -le 3650) { $script:Settings.backupKeepDays = $k }
                    }
                    if ($null -ne $req.downloadLimitMBps) {
                        $rawLimit = ([string]$req.downloadLimitMBps).Trim()
                        if (-not $rawLimit) {
                            $script:Settings.downloadLimitMBps = [double]0
                        } else {
                            $lim = 0.0
                            $limOk = [double]::TryParse($rawLimit, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$lim)
                            if (-not $limOk -or [double]::IsNaN($lim) -or [double]::IsInfinity($lim) -or $lim -lt 0 -or $lim -gt 1024) { throw '下载限速请填 0–1024 之间的数字（单位 MB/s，留空表示不限速）' }
                            $script:Settings.downloadLimitMBps = [Math]::Round($lim, 3)
                        }
                    }
                    if ($null -ne $req.sevenZip) {
                        $raw7z = ([string]$req.sevenZip).Trim().Trim('"')
                        if (-not $raw7z) {
                            $script:Settings.sevenZip = ''
                        } else {
                            $zi7 = Get-Zzz7zInfo $raw7z
                            if (-not $zi7) { throw ('不是可用的 7-Zip（7z.exe）：' + $raw7z + '。请选择 7-Zip 安装目录里的 7z.exe，或留空自动检测。') }
                            $script:Settings.sevenZip = [string]$zi7.Path
                        }
                    }
                    if ([string]$req.gbSiteMode -eq 'auto') {
                        # 恢复自动追踪：回到官方默认分区，下一次自动检测会重新确认。
                        $script:Settings.gbSiteUrl = $script:GBSiteDefault
                        $script:Settings.gbSiteMode = 'auto'
                        $null = Set-GbActiveSite $script:GBSiteDefault
                        Clear-GbSiteCache
                    } elseif ($null -ne $req.gbSiteUrl) {
                        $rawSite = [string]$req.gbSiteUrl
                        if ($rawSite) {
                            $site = Normalize-GbSiteUrl $rawSite
                            if (-not $site) { throw ('GameBanana 站点地址格式不对。' + (Get-GbSiteTutorial)) }
                            if ($site -ne [string]$script:Settings.gbSiteUrl) { Clear-GbSiteCache }
                            $script:Settings.gbSiteUrl = $site
                            $script:Settings.gbSiteMode = 'manual'
                            $null = Set-GbActiveSite $site
                        }
                    }
                    if ($null -ne $req.sevenZip -and -not [string]$script:Settings.sevenZip) {
                        try { $null = Resolve-ZzzSevenZip -Refresh } catch {}
                    }
                    Save-Settings
                    Update-List
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = ([pscustomobject]@{
                        saved = $true
                        modsPath = [string]$script:Settings.modsPath
                        zzmiSynced = $(if ($syncResult) { [bool]$syncResult.Synced } else { $false })
                        zzmiRestartRequired = $(if ($syncResult) { [bool]$syncResult.RestartRequired } else { $false })
                        zzmiMessage = $(if ($syncResult) { [string]$syncResult.Message } else { '' })
                        gbSiteUrl = [string]$script:Settings.gbSiteUrl
                        gbSiteMode = [string]$script:Settings.gbSiteMode
                        sevenZip = [string]$script:Settings.sevenZip
                    }) })
                }
                'installFolder' {
                    $src = [string]$req.path
                    if (-not $src -or -not (Test-Path -LiteralPath $src)) { throw '文件夹不存在' }
                    $item = Get-Item -LiteralPath $src
                    $nm = if ([string]$req.name) { [string]$req.name } else { $item.Name }
                    $name = Sanitize-Name $nm
                    if ([string]::IsNullOrWhiteSpace($name)) { $name = Sanitize-Name $item.Name }
                    $root = Get-ModRoot $src
                    $dest = Ensure-DestFolder $name
                    Copy-ModTree $root $dest
                    Set-CatalogEntry @{
                        folder = (Split-Path -Leaf $dest); name = $nm; author = '未知'
                        authorUrl = ''; source = '本地文件夹'; url = ''
                        category = ''; desc = ''; installedAt = (Get-Date -Format 'yyyy-MM-dd HH:mm')
                    }
                    Update-List
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = ([pscustomobject]@{ folder = (Split-Path -Leaf $dest) }) })
                }
                'deleteMod' {
                    $folder = [string]$req.folder
                    $p = Join-Path $script:Settings.modsPath $folder
                    if (-not (Test-Path -LiteralPath $p)) { throw 'MOD 目录不存在（可能已被改名）' }
                    Move-ToBackup $p | Out-Null
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = ([pscustomobject]@{ folder = $folder }) })
                }
                'backupInfo' {
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = ([pscustomobject]@{
                                    count = @(Get-BackupEntries).Count
                                    totalMB = [int](Get-BackupTotalMB)
                                }) })
                }
                'cleanupBackups' {
                    $r = Invoke-BackupCleanup 0
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = $r })
                }
                'gameBoardsInfo' {
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = (Get-GameBoardsInfo) })
                }
                'gameBoardSave' {
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = (Save-GameBoard $req) })
                }
                'gameBoardDelete' {
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = (Remove-GameBoard ([string]$req.id)) })
                }
                'gameBoardLaunch' {
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = (Start-GameBoard ([string]$req.id)) })
                }
                'open' {
                    $p = [string]$req.path
                    if ($p -and (Test-Path -LiteralPath $p)) { Start-Process 'explorer.exe' -ArgumentList ('"' + $p + '"') }
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true })
                }
                'openUrl' {
                    $u = [string]$req.url
                    if ($u -notmatch '^https?://') { throw '不支持的链接' }
                    Open-GBPage $u
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true })
                }
                'wallpaper' {
                    $bk = [string]$req.kind
                    $bp = [string]$req.path
                    $bs = if ($req.scrim -ne $null) { [int]$req.scrim } else { 20 }
                    if ($bk -notin 'video', 'image', 'gradient', 'scene') { throw ('不支持的壁纸类型: ' + $bk) }
                    if ($bk -ne 'gradient' -and -not (Test-Path -LiteralPath $bp)) { throw '壁纸文件不存在' }
                    if ($bk -eq 'scene' -and ($bp -notmatch '(?i)\.pkg$')) { throw '场景壁纸要给 scene.pkg 的路径' }
                    # 背景音乐：图片 / GIF / 网页壁纸没有自带音轨，可以挂一首歌。
                    # 只认存在 + 音频扩展名的路径，免得把任意文件写进配置再被前端当音源播。
                    $ba = [string]$req.audio
                    if ("$($req.audio)" -ne '') {
                        if (-not (Test-Path -LiteralPath $ba)) { throw '背景音乐文件不存在' }
                        if ($ba -notmatch '(?i)\.(mp3|ogg|oga|opus|wav|flac|m4a|aac)$') { throw '背景音乐的格式不支持（mp3 / ogg / wav / flac / m4a）' }
                    } else {
                        $ba = ''
                    }
                    $script:BgKind = $bk
                    $script:BgPath = $bp
                    $script:BgScrim = $bs
                    $obj = [pscustomobject]@{
                        kind = $bk; path = $bp; scrim = $bs; title = [string]$req.title
                        blur = if ($null -ne $req.blur) { [double]$req.blur } else { 0 }
                        brightness = if ($null -ne $req.brightness) { [int]$req.brightness } else { 100 }
                        contrast = if ($null -ne $req.contrast) { [int]$req.contrast } else { 100 }
                        saturation = if ($null -ne $req.saturation) { [int]$req.saturation } else { 100 }
                        fit = if ([string]$req.fit) { [string]$req.fit } else { 'cover' }
                        flip = [bool]$req.flip
                        posX = if ($null -ne $req.posX) { [int]$req.posX } else { 0 }
                        posY = if ($null -ne $req.posY) { [int]$req.posY } else { 0 }
                        zoom = if ($null -ne $req.zoom) { [int]$req.zoom } else { 100 }
                        opacity = if ($null -ne $req.opacity) { [int]$req.opacity } else { 100 }
                        sound = [bool]$req.sound
                        volume = if ($null -ne $req.volume) { [int]$req.volume } else { 80 }
                        audio = $ba
                        glass = $req.glass
                        playback = $req.playback
                    }
                    if ($bk -eq 'scene') {
                        # 场景 / GIF 壁纸重启后还要能认出来：网页靠 wpType 判断「这是实时渲染的场景」，
                        # 否则会把 preview.gif 当普通图片铺满 4K 屏，看起来就是「糊」。
                        # GIF 背景（gifscene.pkg）同样走引擎，但 wpType 记成 gif，界面上文案才分得清。
                        $obj | Add-Member -NotePropertyName wpType -NotePropertyValue $(if ([string]$req.wpType) { [string]$req.wpType } else { 'scene' }) -Force
                        $obj | Add-Member -NotePropertyName id -NotePropertyValue ([string]$req.id) -Force
                        $obj | Add-Member -NotePropertyName wallDir -NotePropertyValue ([string]$req.wallDir) -Force
                        $obj | Add-Member -NotePropertyName props -NotePropertyValue $req.props -Force
                        $obj | Add-Member -NotePropertyName fps -NotePropertyValue $(if ($null -ne $req.fps) { [int]$req.fps } else { 30 }) -Force
                        $obj | Add-Member -NotePropertyName quality -NotePropertyValue $(if ([string]$req.quality) { [string]$req.quality } else { 'native' }) -Force
                        $obj | Add-Member -NotePropertyName allowScripts -NotePropertyValue ([bool]$req.allowScripts) -Force
                        $obj | Add-Member -NotePropertyName pkgSize -NotePropertyValue $(if ($null -ne $req.pkgSize) { [long]$req.pkgSize } else { 0 }) -Force
                    }
                    $f = Join-Path $script:AppDir 'webui-bg.json'
                    [IO.File]::WriteAllText($f, ($obj | ConvertTo-Json -Compress), (New-Object System.Text.UTF8Encoding($false)))
                    Send-UiReply ([pscustomobject]@{ id = $id; ok = $true; data = $obj })
                }
                'quit' { Send-UiReply ([pscustomobject]@{ id = $id; ok = $true }); return }
                default { throw ('未知命令: ' + $cmd) }
            }
            Write-BridgeLog ('cmd=' + $cmd + ' id=' + $id + ' ms=' + [int]$swCmd.Elapsed.TotalMilliseconds)
        } catch {
            $elapsed = -1
            try { if ($swCmd) { $elapsed = [int]$swCmd.Elapsed.TotalMilliseconds } } catch {}
            Write-BridgeLog ('cmd=' + $cmd + ' id=' + $id + ' ms=' + $elapsed + ' ERR ' + $_.Exception.Message)
            Send-UiReply ([pscustomobject]@{ id = $id; ok = $false; error = $_.Exception.Message })
        }
    }
    # 网页正常关闭时别把子进程留在后台。
    Stop-AllUiJobs
    Stop-UiTranslate
}

try {
    if ($SelfTest) { Run-SelfTest }
    elseif ($CleanupBackup) {
        $r = Invoke-BackupCleanup
        Write-Output ('CLEANUP removed=' + $r.removed + ' failed=' + $r.failed + ' freedMB=' + $r.freedMB + ' kept=' + $r.kept + ' days=' + $r.days)
        Write-Output ('BACKUPDIR ' + (Get-ModBackupRoot) + '  left=' + @(Get-BackupEntries).Count + '  sizeMB=' + (Get-BackupTotalMB))
    }
    elseif ($CleanupAll) {
        $r = Clear-AllBackups
        Write-Output ('CLEARALL removed=' + $r.removed + ' failed=' + $r.failed + ' freedMB=' + $r.freedMB)
        Write-Output ('BACKUPDIR ' + (Get-ModBackupRoot) + '  left=' + @(Get-BackupEntries).Count)
    }
    elseif ($TestIntro -ge 0) {
        $script:SelfTestMode = $true
        $intro = New-Object ZzzIntro
        $intro.FreezeMs = $TestIntro
        $intro.Show()
        [System.Windows.Forms.Application]::DoEvents()
        Start-Sleep -Milliseconds 400
        $b = $intro.Bounds
        $bmp = New-Object System.Drawing.Bitmap -ArgumentList ([int]$b.Width), ([int]$b.Height)
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        $g.CopyFromScreen($b.X, $b.Y, 0, 0, $bmp.Size)
        $outf = Join-Path $script:AppDir ('_intro_' + $TestIntro + '.png')
        $bmp.Save($outf, [System.Drawing.Imaging.ImageFormat]::Png)
        $g.Dispose(); $bmp.Dispose()
        Write-Output ('INTROSHOT ' + $outf + ' ' + $b.Width + 'x' + $b.Height)
        $intro.Close()
        $intro.Dispose()
    }
    elseif ($TestSettings) {
        $script:SelfTestMode = $true
        $shotTimer = New-Object System.Windows.Forms.Timer
        $shotTimer.Interval = 1500
        $shotTimer.Add_Tick({
            $this.Stop()
            try {
                $d = $script:SettingsDlg
                if ($d) {
                    $b = $d.Bounds
                    $bmp = New-Object System.Drawing.Bitmap -ArgumentList ([int]$b.Width), ([int]$b.Height)
                    $g = [System.Drawing.Graphics]::FromImage($bmp)
                    $g.CopyFromScreen($b.X, $b.Y, 0, 0, $bmp.Size)
                    $out = Join-Path $script:AppDir '_settings.png'
                    $bmp.Save($out, [System.Drawing.Imaging.ImageFormat]::Png)
                    $g.Dispose(); $bmp.Dispose()
                    Write-Output ('SETTINGSHOT ' + $out + ' ' + $b.Width + 'x' + $b.Height)
                } else { Write-Output 'SETTINGSHOT NODLG' }
                if ($d) { $d.Close() }
            } catch { Write-Output ('SETTINGSHOT ERR ' + $_.Exception.Message) }
        })
        $shotTimer.Start()
        Show-SettingsDialog
        Start-Sleep -Milliseconds 400
    }
    elseif ($TestInstall -gt 0) {
        $script:SelfTestMode = $true
        $script:SuppressDialogs = $true
        $ok = Install-FromGameBanana ([string]$TestInstall) -Auto
        if ($ok) { Write-Output 'TESTINSTALL OK' } else { Write-Output 'TESTINSTALL ABORT' }
    }
    elseif ($TestOpenFolder) {
        $script:SelfTestMode = $true
        Open-FolderPath ([string]$TestOpenFolder)
        Start-Sleep -Seconds 4
        Write-Output ('TESTOPENFOLDER opened=' + (Test-FolderWindowOpen ([string]$TestOpenFolder)))
    }
    elseif ($DumpJson) {
        # 给 WebView2 网页壳喂数据：只读，不建界面
        $obj = Get-UiSnapshot -IncludeWallpapers
        $json = $obj | ConvertTo-Json -Depth 8
        [IO.File]::WriteAllText($DumpJson, $json, (New-Object System.Text.UTF8Encoding($false)))
        Write-Output ('DUMP mods=' + @($obj.mods).Count + ' wallpapers=' + @($obj.wallpapers).Count + ' -> ' + $DumpJson)
        exit
    }
    elseif ($JobDir) {
        # 1.4.0：下载/安装作业子进程。跑完把结果写到 result.json，父进程轮询转发给前端。
        Invoke-JobChild $JobDir
        exit
    }
    elseif ($Bridge) {
        Start-UiBridge
        exit
    }
    elseif ($TestWe) {
        Write-Output ('WE-LIBS ' + (@(Get-SteamLibraries) -join ' ; '))
        $list = @(Get-WallpaperEngineProjects)
        Write-Output ('WE-COUNT ' + $list.Count)
        foreach ($grp in ($list | Group-Object Kind)) { Write-Output ('WE-KIND ' + $grp.Name + '=' + $grp.Count) }
        foreach ($it in ($list | Select-Object -First 10)) {
            Write-Output ('WE-ITEM ' + $it.Kind + ' | ' + $it.Title + ' | ' + $it.File)
        }
        exit
    }
    elseif ($TestLayout) {
        Run-LayoutAudit
    }
    elseif ($PerfTest) {
        $script:SelfTestMode = $true
        $script:SuppressDialogs = $true
        $sw = [Diagnostics.Stopwatch]::StartNew()
        Build-UI
        Write-Output ('BUILD ' + $sw.ElapsedMilliseconds + 'ms')
        $sw.Restart(); Update-List; Write-Output ('UPDATELIST-1 ' + $sw.ElapsedMilliseconds + 'ms')
        $sw.Restart(); Update-List; Write-Output ('UPDATELIST-2 ' + $sw.ElapsedMilliseconds + 'ms')
        $sw.Restart(); Update-List; Write-Output ('UPDATELIST-3 ' + $sw.ElapsedMilliseconds + 'ms')
        # 批量改名耗时探针：在 Mods 目录建临时空目录，来回改名 15 次×2，不碰真实 mod
        try {
            $probe = Join-Path $script:Settings.modsPath '__perfprobe__'
            if (Test-Path -LiteralPath $probe) { Remove-Item -LiteralPath $probe -Recurse -Force }
            New-Item -ItemType Directory -Path $probe -Force | Out-Null
            $sw.Restart()
            $cur = $probe
            for ($k = 0; $k -lt 15; $k++) {
                $di2 = Get-Item -LiteralPath $cur -Force
                $r1 = Set-ModEnabled $di2 $false
                $cur = $r1.FullName
                $di3 = Get-Item -LiteralPath $cur -Force
                $r2 = Set-ModEnabled $di3 $true
                $cur = $r2.FullName
            }
            Write-Output ('RENAME-30 ' + $sw.ElapsedMilliseconds + 'ms')
            # 改名后再做一次备注重算（= 点击启用/禁用后的收尾开销）
            $sw.Restart(); Refresh-NotesInPlace
            Write-Output ('NOTES-AFTER-TOGGLE ' + $sw.ElapsedMilliseconds + 'ms')
            Remove-Item -LiteralPath $cur -Recurse -Force
        } catch { Write-Output ('RENAME-ERR ' + $_.Exception.Message) }
        $sw.Restart(); Switch-Tab 1; Write-Output ('SWITCH-INSTALLED ' + $sw.ElapsedMilliseconds + 'ms')
        $sw.Restart(); Switch-Tab 0; Write-Output ('SWITCH-BROWSE ' + $sw.ElapsedMilliseconds + 'ms')
        $sw.Restart(); Switch-Tab 1; Write-Output ('SWITCH-BACK ' + $sw.ElapsedMilliseconds + 'ms')
        exit
    }
    elseif ($TestRename) {
        # 改名往返测试：完全走真实改名链路
        $rp = [string]$TestRename
        $logf = Join-Path $script:AppDir 'rename_test.log'
        $out = @()
        try {
            $out += '--- whoami /user ---'
            $out += (& whoami /user 2>&1 | Out-String).Trim()
            $out += '--- whoami /groups (Mandatory Label 行) ---'
            $out += (& whoami /groups 2>&1 | Select-String -Pattern 'Mandatory|Restricted|Integrity' | Out-String).Trim()
        } catch { $out += ('whoami 失败: ' + $_.Exception.Message) }
        try {
            $dirInfo = Get-Item -LiteralPath $rp -Force -ErrorAction Stop
            $out += 'start: ' + $dirInfo.Name
            $newDir = Set-ModEnabled $dirInfo $false
            $out += 'disable OK -> ' + $newDir.Name
            $back = Set-ModEnabled $newDir $true
            $out += 'enable OK -> ' + $back.Name
            $out += 'RESULT=OK'
        } catch {
            $out += ('ERROR: ' + $_.Exception.Message)
            $out += 'RESULT=FAIL'
        }
        try { [IO.File]::WriteAllLines($logf, $out, (New-Object Text.UTF8Encoding($false))) } catch {}
        Write-Output ($out -join ' | ')
    }
    else { Main }
    exit 0
} catch {
    Write-Log ('未捕获异常: ' + $_.Exception.ToString())
    if (-not $SelfTest) { Show-InfoBox ('发生错误：' + $_.Exception.Message + "
" + '详情见 debug.log') '错误' 'Error' }
    exit 1
}
