using System;
using System.Drawing;
using System.Drawing.Drawing2D;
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
    public static extern IntPtr SendMessage(IntPtr hWnd, int msg, IntPtr wParam, IntPtr lParam);
    [DllImport("user32.dll", EntryPoint = "GetWindowLongW")]
    public static extern int GetWindowLong32(IntPtr hWnd, int nIndex);
    [DllImport("user32.dll", EntryPoint = "SetWindowLongW")]
    public static extern int SetWindowLong32(IntPtr hWnd, int nIndex, int dwNewLong);
    [DllImport("user32.dll", EntryPoint = "GetWindowLongPtrW")]
    public static extern IntPtr GetWindowLongPtr64(IntPtr hWnd, int nIndex);
    [DllImport("user32.dll", EntryPoint = "SetWindowLongPtrW")]
    public static extern IntPtr SetWindowLongPtr64(IntPtr hWnd, int nIndex, IntPtr dwNewLong);

    // 追加普通窗口样式（如 WS_CLIPCHILDREN = 0x02000000，父容器不再覆盖子控件区域）
    public static void AddStyle(IntPtr hWnd, int style)
    {
        if (hWnd == IntPtr.Zero) return;
        const int GWL_STYLE = -16;
        if (IntPtr.Size == 8)
        {
            long cur = GetWindowLongPtr64(hWnd, GWL_STYLE).ToInt64();
            SetWindowLongPtr64(hWnd, GWL_STYLE, new IntPtr(cur | (long)(uint)style));
        }
        else
        {
            int cur = GetWindowLong32(hWnd, GWL_STYLE);
            SetWindowLong32(hWnd, GWL_STYLE, cur | style);
        }
    }
    // 给窗口追加扩展样式（如 WS_EX_COMPOSITED），32/64 位自动选择 API
    public static void AddExStyle(IntPtr hWnd, int exStyle)
    {
        if (hWnd == IntPtr.Zero) return;
        const int GWL_EXSTYLE = -20;
        if (IntPtr.Size == 8)
        {
            long cur = GetWindowLongPtr64(hWnd, GWL_EXSTYLE).ToInt64();
            SetWindowLongPtr64(hWnd, GWL_EXSTYLE, new IntPtr(cur | (long)(uint)exStyle));
        }
        else
        {
            int cur = GetWindowLong32(hWnd, GWL_EXSTYLE);
            SetWindowLong32(hWnd, GWL_EXSTYLE, cur | exStyle);
        }
    }

    public static long GetExStyle(IntPtr hWnd)
    {
        if (hWnd == IntPtr.Zero) return 0;
        const int GWL_EXSTYLE = -20;
        return IntPtr.Size == 8 ? GetWindowLongPtr64(hWnd, GWL_EXSTYLE).ToInt64() : (long)GetWindowLong32(hWnd, GWL_EXSTYLE);
    }
}

// ---------------------------------------------------------------------------
// 背景钩子：脚本把预合成好的"窗口背景"位图放到 Image 上，
// 卡片/分区标题画自己的圆角之前，先用它把身下那层背景补上，
// 圆角外面就不会出现一块死黑的方块（有图/视频背景时尤其明显）。
// 位置由 PointToScreen 现算，滚动、缩放都不用脚本干预。
// ---------------------------------------------------------------------------
public static class ZzzBackdrop
{
    public static Image Image;
    public static Image ImageDeep;      // 更深一层的模糊（给"浮在背景上的面板"用）
    public static Control Form;

    // 贴背景 + 压一层半透明黑（面板/工具栏这种"玻璃板"用）
    public static bool PaintLayer(Graphics g, Control c, bool deep, int alpha)
    {
        Image img = deep && ImageDeep != null ? ImageDeep : Image;
        if (!PaintImage(g, c, img)) return false;
        if (alpha > 0)
        {
            using (SolidBrush b = new SolidBrush(Color.FromArgb(alpha, 0, 0, 0)))
                g.FillRectangle(b, 0, 0, c.ClientSize.Width, c.ClientSize.Height);
        }
        return true;
    }

    public static bool Paint(Graphics g, Control c)
    {
        return PaintImage(g, c, Image);
    }

    // 控件自己贴背景：只贴主窗体上的控件。对话框里的控件坐标也会落进主窗体矩形，
    // 不挡一道就会把主界面的背景错贴到弹窗上。
    // alpha < 0 = 用"烘好的玻璃图"（Glass，同一张图同一个色调）：所有框、按钮圆角、
    // 列表行都直接贴这一张，不各自算透明度，所以永远对得上，不会出现深一块浅一块。
    public static Image Glass;

    public static bool PaintFor(Graphics g, Control c, bool deep, int alpha)
    {
        if (c == null || Form == null || g == null) return false;
        try { if (!c.IsHandleCreated || c.TopLevelControl != Form) return false; }
        catch { return false; }
        if (alpha < 0)
        {
            if (Glass == null) return false;
            return PaintImage(g, c, Glass);
        }
        return PaintLayer(g, c, deep, alpha);
    }

    // 按控件矩形算"这一块在整张背景里的位置"，供自己合成的控件（按钮圆角外、列表空区）使用
    public static bool PaintSlice(Graphics g, Control c, Image img, Rectangle r, int alpha)
    {
        if (img == null || Form == null || c == null || g == null) return false;
        if (r.Width <= 0 || r.Height <= 0) return false;
        try { if (!c.IsHandleCreated || c.TopLevelControl != Form) return false; }
        catch { return false; }
        try
        {
            Point org = Form.PointToScreen(Point.Empty);
            Point cp = c.PointToScreen(Point.Empty);
            int sx0 = cp.X - org.X + r.X, sy0 = cp.Y - org.Y + r.Y;
            Bitmap bmp = img as Bitmap;
            if (bmp == null || img.Width != Form.ClientSize.Width || img.Height != Form.ClientSize.Height) return false;
            int x0 = Math.Max(0, sx0), y0 = Math.Max(0, sy0);
            int x1 = Math.Min(img.Width, sx0 + r.Width), y1 = Math.Min(img.Height, sy0 + r.Height);
            if (x1 <= x0 || y1 <= y0) return false;
            IntPtr hb = BitmapOf(img);
            if (hb == IntPtr.Zero) return false;
            ZzzBlit.Draw(g, hb, x0, y0, x1 - x0, y1 - y0, r.X + (x0 - sx0), r.Y + (y0 - sy0), x1 - x0, y1 - y0);
            if (alpha > 0)
                using (SolidBrush b = new SolidBrush(Color.FromArgb(alpha, 0, 0, 0)))
                    g.FillRectangle(b, r);
            return true;
        }
        catch { return false; }
    }

    private static IntPtr bmpCache = IntPtr.Zero;
    private static Image bmpOwner = null;

    // 背景图 -> HBITMAP 缓存（背景换图时自动重建）
    private static IntPtr BitmapOf(Image img)
    {
        if (img == null) return IntPtr.Zero;
        if (object.ReferenceEquals(bmpOwner, img) && bmpCache != IntPtr.Zero) return bmpCache;
        if (bmpCache != IntPtr.Zero) { try { ZzzBlit.DeleteObject(bmpCache); } catch { } bmpCache = IntPtr.Zero; }
        bmpOwner = null;
        try { using (Bitmap b = new Bitmap(img)) bmpCache = b.GetHbitmap(); }
        catch { bmpCache = IntPtr.Zero; }
        bmpOwner = img;
        return bmpCache;
    }

    private static bool PaintImage(Graphics g, Control c, Image img)
    {
        if (img == null || Form == null || g == null || c == null) return false;
        try
        {
            Size fs = Form.ClientSize;
            if (fs.Width < 8 || fs.Height < 8) return false;
            Point org = Form.PointToScreen(Point.Empty);
            Point cp = c.PointToScreen(Point.Empty);
            int dx = org.X - cp.X, dy = org.Y - cp.Y;
            Rectangle inter = Rectangle.Intersect(c.ClientRectangle, new Rectangle(dx, dy, fs.Width, fs.Height));
            if (inter.Width <= 0 || inter.Height <= 0) return false;

            // 只搬控件盖住的那一小块，1:1 像素拷贝；以前每个控件都整窗重采样一次，
            // 列表里几十张卡片同时绘制时就是滚动的最大瓶颈
            if (img.Width == fs.Width && img.Height == fs.Height)
            {
                IntPtr hb = BitmapOf(img);
                if (hb != IntPtr.Zero)
                {
                    ZzzBlit.Draw(g, hb, inter.X - dx, inter.Y - dy, inter.Width, inter.Height, inter.X, inter.Y, inter.Width, inter.Height);
                    return true;
                }
            }
            g.InterpolationMode = InterpolationMode.HighQualityBilinear;
            g.PixelOffsetMode = PixelOffsetMode.Half;
            g.DrawImage(img, inter, inter.X - dx, inter.Y - dy, inter.Width, inter.Height, GraphicsUnit.Pixel);
            return true;
        }
        catch { return false; }
    }
}

// 玻璃面：谁实现这个接口，谁就能把"自己这一块的真实模糊背景"告诉子控件（按钮圆角要用）
public interface IGlassSurface
{
    bool Glassy { get; }
    int GlassAlpha { get; }
    bool GlassDeep { get; }
}

// ---------------------------------------------------------------------------
// 桌面模糊：把窗口背后那块桌面抓下来 → 缩到 1/N 做多次 box blur（近似高斯）→ 放大回窗口尺寸 → 压暗
// 全在 C# 里跑，一次约 20~40ms，比在脚本里逐像素快几十倍。
public static class ZzzBlur
{
    // 平均亮度（0~255）：玻璃压暗量按它自适应，背后是白色窗口时压狠一点，
    // 背后本来就黑时别再加黑（否则又变成一块死黑）
    public static int MeanLuma(Bitmap src)
    {
        if (src == null || src.Width < 4 || src.Height < 4) return 128;
        int w = src.Width, h = src.Height;
        var rect = new Rectangle(0, 0, w, h);
        long sum = 0, n = 0;
        var data = src.LockBits(rect, System.Drawing.Imaging.ImageLockMode.ReadOnly, System.Drawing.Imaging.PixelFormat.Format32bppPArgb);
        try
        {
            int stride = data.Stride;
            byte[] buf = new byte[stride * h];
            Marshal.Copy(data.Scan0, buf, 0, buf.Length);
            for (int y = 0; y < h; y += 4)
            {
                int row = y * stride;
                for (int x = 0; x < w; x += 4)
                {
                    int i = row + x * 4;
                    sum += (buf[i] + buf[i + 1] + buf[i + 2]) / 3;
                    n++;
                }
            }
        }
        finally { src.UnlockBits(data); }
        if (n == 0) return 128;
        return (int)(sum / n);
    }

    // 烘一张"玻璃底图"：把模糊桌面压进一条窄亮度带（保留桌面结构，但不再是刺眼的白）。
    // 整窗所有玻璃面都贴这一张，像素级完全一致，所以工具栏/侧栏/按钮圆角/列表行之间永远没有接缝。
    public static Bitmap Tint(Bitmap src, int lo, int hi, double gamma)
    {
        if (src == null) return null;
        int w = src.Width, h = src.Height;
        Bitmap dst = new Bitmap(w, h, System.Drawing.Imaging.PixelFormat.Format32bppPArgb);
        byte[] lut = new byte[256];
        for (int i = 0; i < 256; i++)
        {
            double v = Math.Pow(i / 255.0, gamma);
            int o = (int)Math.Round(lo + v * (hi - lo));
            lut[i] = (byte)(o < 0 ? 0 : (o > 255 ? 255 : o));
        }
        var rect = new Rectangle(0, 0, w, h);
        var ds = src.LockBits(rect, System.Drawing.Imaging.ImageLockMode.ReadOnly, System.Drawing.Imaging.PixelFormat.Format32bppPArgb);
        var dd = dst.LockBits(rect, System.Drawing.Imaging.ImageLockMode.WriteOnly, System.Drawing.Imaging.PixelFormat.Format32bppPArgb);
        try
        {
            int stride = ds.Stride;
            byte[] buf = new byte[stride * h];
            Marshal.Copy(ds.Scan0, buf, 0, buf.Length);
            for (int i = 0; i < buf.Length; i += 4)
            {
                buf[i] = lut[buf[i]];
                buf[i + 1] = lut[buf[i + 1]];
                buf[i + 2] = lut[buf[i + 2]];
            }
            Marshal.Copy(buf, 0, dd.Scan0, buf.Length);
        }
        finally { src.UnlockBits(ds); dst.UnlockBits(dd); }
        return dst;
    }

    public static Bitmap Make(Bitmap src, int w, int h, int radius, int darkAlpha, double scale)    {
        if (src == null || w < 8 || h < 8) return null;
        int sw = Math.Max(4, (int)(w * scale));
        int sh = Math.Max(4, (int)(h * scale));
        Bitmap result = new Bitmap(w, h, System.Drawing.Imaging.PixelFormat.Format32bppPArgb);
        using (Bitmap small = new Bitmap(sw, sh, System.Drawing.Imaging.PixelFormat.Format32bppArgb))
        {
            using (Graphics g = Graphics.FromImage(small))
            {
                g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                g.DrawImage(src, new Rectangle(0, 0, sw, sh));
            }
            int r = Math.Max(1, radius);
            BoxBlur(small, r);
            BoxBlur(small, r);
            BoxBlur(small, r);
            using (Graphics g = Graphics.FromImage(result))
            {
                g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                g.DrawImage(small, new Rectangle(0, 0, w, h));
            }
        }
        if (darkAlpha > 0)
        {
            using (Graphics g = Graphics.FromImage(result))
            using (SolidBrush b = new SolidBrush(Color.FromArgb(Math.Min(255, darkAlpha), 0, 0, 0)))
                g.FillRectangle(b, 0, 0, w, h);
        }
        // 亚克力那种"发光的雾面"：整体轻微提亮，避免背后是深色窗口时看着像块死黑板
        Lift(result, 1.14, 10);
        return result;
    }

    private static void Lift(Bitmap bmp, double gain, int add)
    {
        int w = bmp.Width, h = bmp.Height;
        var rect = new Rectangle(0, 0, w, h);
        var data = bmp.LockBits(rect, System.Drawing.Imaging.ImageLockMode.ReadWrite, System.Drawing.Imaging.PixelFormat.Format32bppPArgb);
        try
        {
            int stride = data.Stride;
            int bytes = stride * h;
            byte[] buf = new byte[bytes];
            Marshal.Copy(data.Scan0, buf, 0, bytes);
            for (int y = 0; y < h; y++)
            {
                int row = y * stride;
                for (int x = 0; x < w; x++)
                {
                    int i = row + x * 4;
                    for (int c = 0; c < 3; c++)
                    {
                        int v = (int)(buf[i + c] * gain) + add;
                        buf[i + c] = (byte)(v > 255 ? 255 : v);
                    }
                }
            }
            Marshal.Copy(buf, 0, data.Scan0, bytes);
        }
        finally { bmp.UnlockBits(data); }
    }

    private static void BoxBlur(Bitmap bmp, int radius)
    {
        int w = bmp.Width, h = bmp.Height;
        var rect = new Rectangle(0, 0, w, h);
        var data = bmp.LockBits(rect, System.Drawing.Imaging.ImageLockMode.ReadWrite, System.Drawing.Imaging.PixelFormat.Format32bppArgb);
        try
        {
            int stride = data.Stride;
            int bytes = stride * h;
            byte[] buf = new byte[bytes];
            Marshal.Copy(data.Scan0, buf, 0, bytes);
            byte[] tmp = new byte[bytes];

            // 横向
            for (int y = 0; y < h; y++)
            {
                int row = y * stride;
                for (int c = 0; c < 4; c++)
                {
                    int sum = 0, cnt = 0;
                    for (int x = -radius; x <= radius; x++)
                    {
                        int xx = x; if (xx < 0) xx = 0; if (xx >= w) xx = w - 1;
                        sum += buf[row + xx * 4 + c]; cnt++;
                    }
                    for (int x = 0; x < w; x++)
                    {
                        tmp[row + x * 4 + c] = (byte)(sum / cnt);
                        int xa = x + radius + 1; if (xa >= w) xa = w - 1;
                        int xr = x - radius; if (xr < 0) xr = 0;
                        sum += buf[row + xa * 4 + c] - buf[row + xr * 4 + c];
                    }
                }
            }
            // 纵向
            for (int x = 0; x < w; x++)
            {
                for (int c = 0; c < 4; c++)
                {
                    int sum = 0, cnt = 0;
                    for (int y = -radius; y <= radius; y++)
                    {
                        int yy = y; if (yy < 0) yy = 0; if (yy >= h) yy = h - 1;
                        sum += tmp[yy * stride + x * 4 + c]; cnt++;
                    }
                    for (int y = 0; y < h; y++)
                    {
                        buf[y * stride + x * 4 + c] = (byte)(sum / cnt);
                        int ya = y + radius + 1; if (ya >= h) ya = h - 1;
                        int yr = y - radius; if (yr < 0) yr = 0;
                        sum += tmp[ya * stride + x * 4 + c] - tmp[yr * stride + x * 4 + c];
                    }
                }
            }
            Marshal.Copy(buf, 0, data.Scan0, bytes);
        }
        finally { bmp.UnlockBits(data); }
    }
}

// 自绘列表专用：原生 ListView 在 owner-draw 下每次条目变化都会先擦背景再逐项补画，
// 两次操作之间会露出"整片空白"的中间帧（就是看到的闪一下）。
// 这里做两件事：1) 句柄创建时打上 LVS_EX_DOUBLEBUFFER；2) 屏蔽 WM_ERASEBKGND 的背景擦除。
public class ZzzListView : ListView
{
    private const int WM_ERASEBKGND = 0x0014;
    private const int LVM_SETEXTENDEDLISTVIEWSTYLE = 0x1036;
    private const int LVS_EX_DOUBLEBUFFER = 0x00010000;

    public ZzzListView()
    {
        this.SetStyle(ControlStyles.OptimizedDoubleBuffer | ControlStyles.AllPaintingInWmPaint, true);
        UpdateStyles();
    }

    protected override void OnHandleCreated(EventArgs e)
    {
        base.OnHandleCreated(e);
        try { ZzzWin32.SendMessage(this.Handle, LVM_SETEXTENDEDLISTVIEWSTYLE, (IntPtr)LVS_EX_DOUBLEBUFFER, (IntPtr)LVS_EX_DOUBLEBUFFER); }
        catch { }
    }

    protected override void WndProc(ref Message m)
    {
        // 背景擦除交给下一位绘制者：我们的每一行都会自己铺满底色
        if (m.Msg == WM_ERASEBKGND) { m.Result = (IntPtr)1; return; }
        base.WndProc(ref m);
    }

    // 列表整体重建（行数变化）时用一次，避免屏蔽擦除后留下旧行残影
    public void HardClear()
    {
        if (!IsHandleCreated) return;
        try { using (var g = Graphics.FromHwnd(this.Handle)) { g.Clear(this.BackColor); } }
        catch { }
    }
}

public class HotKeyWindow : NativeWindow, IDisposable
{    public const int WM_HOTKEY = 0x0312;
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

// ---------------------------------------------------------------------------
// 绝区零风格按钮：圆角立体块
//   · 圆角矩形 + 2px 纯黑描边
//   · 上下渐变做出"鼓起来"的面，下方 3px 深色底座做出厚度
//   · 悬停：面提亮 + 黄色描边；按下：整体下沉 2px，厚度收缩（真实按压感）
//   · Primary / Selected：黄底黑字（游戏里的选中态就是这个）
// 每次 OnPaint 先用父容器底色铺满，杜绝旧样式残影叠字
// ---------------------------------------------------------------------------
public class ZzzButton : Button
{
    private bool hover = false;
    private bool pressed = false;
    private bool selected = false;

    public int Skew = 5;          // 旧参数，保留兼容（圆角样式不再斜切）
    public bool Primary = false;  // 主按钮（黄底黑字）
    public int Radius = 9;        // 圆角半径

    public static Color Accent = Color.FromArgb(243, 227, 0);
    public static Color Ink = Color.FromArgb(11, 11, 12);

    public bool Selected
    {
        get { return selected; }
        set
        {
            if (selected != value)
            {
                selected = value;
                Invalidate();
                if (IsHandleCreated) Update();
            }
        }
    }

    public ZzzButton()
    {
        SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint |
                 ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw, true);
        SetStyle(ControlStyles.Selectable, false);
        FlatStyle = FlatStyle.Flat;
        FlatAppearance.BorderSize = 0;
        Font = ZzzFont.Get(9.5f, true);
        Height = 32;
        Cursor = Cursors.Hand;
        UseVisualStyleBackColor = false;
        TabStop = false;
        BackColor = Color.FromArgb(19, 19, 22);
        ForeColor = Color.White;
    }

    // 自己负责整块背景，禁止系统再擦一遍（否则会闪、会残影）
    protected override void OnPaintBackground(PaintEventArgs e) { }

    protected override void OnMouseEnter(EventArgs e) { hover = true; Invalidate(); base.OnMouseEnter(e); }
    protected override void OnMouseLeave(EventArgs e) { hover = false; pressed = false; Invalidate(); base.OnMouseLeave(e); }
    protected override void OnMouseDown(MouseEventArgs e)
    {
        if (e.Button == MouseButtons.Left) { pressed = true; Invalidate(); }
        base.OnMouseDown(e);
    }
    protected override void OnMouseUp(MouseEventArgs e) { pressed = false; Invalidate(); base.OnMouseUp(e); }
    protected override void OnEnabledChanged(EventArgs e) { hover = false; pressed = false; Invalidate(); base.OnEnabledChanged(e); }
    protected override void OnTextChanged(EventArgs e) { Invalidate(); base.OnTextChanged(e); }

    public static GraphicsPath RoundRect(Rectangle r, int radius)
    {
        GraphicsPath p = new GraphicsPath();
        int d = radius * 2;
        if (d > r.Width) d = r.Width;
        if (d > r.Height) d = r.Height;
        if (d < 2) d = 2;
        p.AddArc(r.X, r.Y, d, d, 180, 90);
        p.AddArc(r.Right - d, r.Y, d, d, 270, 90);
        p.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
        p.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
        p.CloseFigure();
        return p;
    }

    // 按钮外观（底色/渐变/纹理/描边/文字）只跟尺寸+状态+文案有关：画一次存成位图，
    // 之后每帧只是贴一张图。一屏上百个按钮时，这一项省下来的就是实打实的滚动帧率
    private static readonly System.Collections.Generic.Dictionary<string, Bitmap> FaceCache =
        new System.Collections.Generic.Dictionary<string, Bitmap>();

    protected override void OnPaint(PaintEventArgs e)
    {
        if (Width < 6 || Height < 6) return;
        Color pbg = Color.FromArgb(10, 10, 12);
        try { if (Parent != null) pbg = Parent.BackColor; } catch { }
        string key = string.Concat(Width, "x", Height, "|", hover ? "h" : "-", pressed ? "p" : "-",
            selected ? "s" : "-", Primary ? "P" : "-", Enabled ? "e" : "-",
            "|", Radius, "|", pbg.ToArgb(), "|", Accent.ToArgb(), "|", Ink.ToArgb(), "|", Text);
        Bitmap face;
        if (!FaceCache.TryGetValue(key, out face))
        {
            if (FaceCache.Count > 160)
            {
                foreach (Bitmap b in FaceCache.Values) { try { b.Dispose(); } catch { } }
                FaceCache.Clear();
            }
            face = new Bitmap(Width, Height, System.Drawing.Imaging.PixelFormat.Format32bppPArgb);
            using (Graphics gb = Graphics.FromImage(face))
            {
                gb.Clear(Color.Transparent);
                Render(gb, pbg);
            }
            FaceCache[key] = face;
        }
        // 圆角外面要露出"父容器那一块真实的模糊背景"，不能是一块死黑：
        // 父容器是玻璃面就直接问它要同样的深度/压暗，贴不上才退回父容器底色
        bool ok = false;
        IGlassSurface gs = Parent as IGlassSurface;
        if (gs != null && gs.Glassy) ok = ZzzBackdrop.PaintFor(e.Graphics, this, gs.GlassDeep, -1);
        // 不再回退到"窗口背景"：按钮在卡片里时那会贴到视频里的亮色像素，
        // 圆角外沿出现一条粉/橙毛边。非玻璃父容器一律用父容器底色补。
        if (!ok) using (SolidBrush b = new SolidBrush(pbg)) e.Graphics.FillRectangle(b, ClientRectangle);
        e.Graphics.DrawImageUnscaled(face, 0, 0);
    }

    private void Render(Graphics g, Color parentBg)
    {
        g.SmoothingMode = SmoothingMode.AntiAlias;
        g.PixelOffsetMode = PixelOffsetMode.HighQuality;
        g.CompositingQuality = System.Drawing.Drawing2D.CompositingQuality.HighQuality;

        bool on = (hover || selected) && Enabled;
        bool filled = (Primary || selected) && Enabled;
        int press = pressed ? 2 : 0;

        // 面：留出 1px 描边 + 底部 3px 厚度
        Rectangle face = new Rectangle(1, 1, Width - 3, Height - 4);
        Rectangle baseRect = new Rectangle(face.X, face.Y + 3, face.Width, face.Height);
        if (pressed) { face.Offset(0, 3); face.Height -= 1; }

        Color baseColor;
        if (filled) baseColor = Color.FromArgb(122, 100, 0);
        else if (on) baseColor = Color.FromArgb(6, 6, 8);
        else baseColor = Color.FromArgb(0, 0, 0);
        if (!Enabled) baseColor = Color.FromArgb(18, 18, 22);

        using (GraphicsPath bp = RoundRect(baseRect, Radius))
        using (SolidBrush bs = new SolidBrush(Color.FromArgb(220, baseColor)))
            g.FillPath(bs, bp);

        Color top, bottom, fore, border;
        if (!Enabled)
        {
            top = Color.FromArgb(34, 34, 39); bottom = Color.FromArgb(23, 23, 27);
            fore = Color.FromArgb(104, 108, 116); border = Color.FromArgb(42, 42, 48);
        }
        else if (filled)
        {
            if (pressed) { top = Color.FromArgb(212, 192, 0); bottom = Color.FromArgb(233, 213, 0); }
            else if (hover) { top = Color.FromArgb(255, 242, 106); bottom = Color.FromArgb(246, 224, 0); }
            else { top = Color.FromArgb(255, 238, 82); bottom = Color.FromArgb(240, 216, 0); }
            fore = Ink; border = Color.FromArgb(8, 8, 10);
        }
        else if (pressed)
        {
            top = Color.FromArgb(26, 26, 31); bottom = Color.FromArgb(16, 16, 20);
            fore = Accent; border = Accent;
        }
        else if (on)
        {
            top = Color.FromArgb(58, 58, 68); bottom = Color.FromArgb(28, 28, 34);
            fore = Color.FromArgb(255, 255, 255); border = Accent;
        }
        else
        {
            top = Color.FromArgb(46, 46, 53); bottom = Color.FromArgb(22, 22, 27);
            fore = Color.FromArgb(244, 244, 248); border = Color.FromArgb(70, 70, 82);
        }

        // 面本身留一点透明度：背后的模糊桌面会从按钮里透出来，才不像贴了一块黑塑料
        int fa = filled ? 255 : (Enabled ? 216 : 198);
        top = Color.FromArgb(fa, top.R, top.G, top.B);
        bottom = Color.FromArgb(fa, bottom.R, bottom.G, bottom.B);

        using (GraphicsPath fp = RoundRect(face, Radius))
        {
            using (LinearGradientBrush lb = new LinearGradientBrush(
                       new Rectangle(face.X, face.Y, face.Width, Math.Max(4, face.Height)),
                       top, bottom, LinearGradientMode.Vertical))
                g.FillPath(lb, fp);

            // 碳纤维点阵 + 斜纹质感（绝区零面板底材）
            ZzzTex.Overlay(g, fp, filled);

            // 底部内阴影：一条压暗的窄带，让按钮看起来是"鼓出来"的立体块
            Region oldClip = g.Clip;
            g.SetClip(fp);
            using (LinearGradientBrush sh = new LinearGradientBrush(
                       new Rectangle(face.X, face.Bottom - 8, face.Width, 8),
                       Color.FromArgb(0, 0, 0, 0), Color.FromArgb(filled ? 70 : 120, 0, 0, 0),
                       LinearGradientMode.Vertical))
                g.FillRectangle(sh, face.X, face.Bottom - 8, face.Width, 8);
            g.Clip = oldClip;

            // 顶部高光：只沿上沿走一条，做出"面被上方光打亮"的立体感（不像描边那样一圈白）
            Rectangle inner = new Rectangle(face.X + 2, face.Y + 1, Math.Max(4, face.Width - 4), Math.Max(4, face.Height - 2));
            using (GraphicsPath ip = RoundRect(inner, Math.Max(2, Radius - 2)))
            using (Pen hl = new Pen(Color.FromArgb(filled ? 120 : 48, 255, 255, 255), 1f))
            {
                Region oc = g.Clip;
                g.SetClip(new Rectangle(inner.X, inner.Y, inner.Width, 2), CombineMode.Intersect);
                g.DrawPath(hl, ip);
                g.Clip = oc;
            }

            using (Pen bp2 = new Pen(border, 2f)) g.DrawPath(bp2, fp);
        }

        // 2) 文字
        // 黄底（主按钮 / 选中态）上的字改成一档轻一点的字重：Noto Sans SC Black 压亮黄太沉，
        // 暗底按钮仍用超粗展示体，保持绝区零的那种硬朗感
        Font tf = Font;
        bool own = false;
        if (filled)
        {
            try { tf = ZzzFont.GetSoft(Font.SizeInPoints); own = true; } catch { tf = Font; own = false; }
        }
        Rectangle tr = new Rectangle(6, press, Math.Max(8, Width - 12), Height - 2);
        if (filled)
        {
            // GDI(TextRenderer) 不认 Multi-face 的 Medium 字重，会退回超粗那一档，
            // 所以黄底这一档改用 GDI+ 绘制，字重才真的是 Medium
            using (System.Drawing.StringFormat sf = new System.Drawing.StringFormat())
            using (SolidBrush tb = new SolidBrush(fore))
            {
                sf.Alignment = StringAlignment.Center;
                sf.LineAlignment = StringAlignment.Center;
                sf.FormatFlags = StringFormatFlags.NoWrap;
                g.TextRenderingHint = System.Drawing.Text.TextRenderingHint.AntiAliasGridFit;
                g.DrawString(Text, tf, tb, new RectangleF(tr.X, tr.Y, tr.Width, tr.Height + 1), sf);
            }
        }
        else
        {
            TextRenderer.DrawText(g, Text, tf, tr, fore,
                TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter |
                TextFormatFlags.EndEllipsis | TextFormatFlags.NoPadding);
        }
        if (own) { try { tf.Dispose(); } catch { } }
    }
}

// ---------------------------------------------------------------------------
// 卡片容器：圆角 + 黑描边，悬停变黄描边并浮起一点
// 子控件移动进来也算悬停（修复"鼠标移到文字上"时整卡状态丢失）
// ---------------------------------------------------------------------------
public class ZzzCard : Panel
{
    private bool hover = false;
    private Timer leaveTimer;

    public Color BorderColor = Color.FromArgb(54, 54, 64);
    public Color BorderHoverColor = Color.FromArgb(243, 227, 0);
    public int Radius = 12;

    // 卡片外壳（圆角底/纹理/明暗/描边）是静态的：画一次存成位图，
    // 之后每帧只做一次 1:1 贴图。列表里几十张卡同时在滚，这是最省的一档
    private Bitmap chromeNormal;
    private Bitmap chromeHover;
    private Size chromeSize;
    private string chromeSig = "";

    // 卡片上的四行文字（分类 / 标题 / 作者 / 数据）原本是四个 Label 子窗口。
    // 每张卡省 4 个 HWND，一屏 50 张就是 200 个窗口的创建与绘制开销
    public string CatText = "";
    public string NameText = "";
    public string AuthorText = "";
    public string MetaText = "";
    public Font CatFont, NameFont, AuthorFont, MetaFont;
    public Color CatColor = Color.FromArgb(243, 227, 0);
    public Color NameColor = Color.FromArgb(255, 255, 255);
    public Color AuthorColor = Color.FromArgb(140, 144, 152);
    public Color MetaColor = Color.FromArgb(140, 144, 152);

    public ZzzCard()
    {
        SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint |
                 ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw, true);
        BackColor = Color.FromArgb(19, 19, 22);
    }

    protected override void OnControlAdded(ControlEventArgs e)
    {
        base.OnControlAdded(e);
        Hook(e.Control);
    }

    private void Hook(Control c)
    {
        c.MouseEnter += delegate { SetHover(true); };
        c.MouseLeave += delegate { ScheduleCheck(); };
        c.ControlAdded += delegate(object s, ControlEventArgs ce) { Hook(ce.Control); };
    }

    private void ScheduleCheck()
    {
        if (leaveTimer == null)
        {
            leaveTimer = new Timer();
            leaveTimer.Interval = 40;
            leaveTimer.Tick += delegate
            {
                leaveTimer.Stop();
                Point p = PointToClient(Cursor.Position);
                SetHover(ClientRectangle.Contains(p));
            };
        }
        leaveTimer.Start();
    }

    private void SetHover(bool v)
    {
        if (hover != v) { hover = v; Invalidate(); }
    }

    private void DropChrome()
    {
        if (chromeNormal != null) { try { chromeNormal.Dispose(); } catch { } chromeNormal = null; }
        if (chromeHover != null) { try { chromeHover.Dispose(); } catch { } chromeHover = null; }
    }

    private Bitmap Chrome(bool hov)
    {
        string sig = string.Concat(BackColor.ToArgb(), "#", BorderColor.ToArgb(), "#", BorderHoverColor.ToArgb(),
            "#", Radius, "#", CatText, "#", NameText, "#", AuthorText, "#", MetaText,
            "#", CatColor.ToArgb(), "#", NameColor.ToArgb(), "#", AuthorColor.ToArgb(), "#", MetaColor.ToArgb());
        if (chromeSize != Size || chromeSig != sig)
        {
            DropChrome();
            chromeSize = Size; chromeSig = sig;
        }
        Bitmap b = hov ? chromeHover : chromeNormal;
        if (b != null) return b;
        if (Width < 6 || Height < 6) return null;

        b = new Bitmap(Width, Height, System.Drawing.Imaging.PixelFormat.Format32bppPArgb);
        using (Graphics g = Graphics.FromImage(b))
        {
            g.SmoothingMode = SmoothingMode.AntiAlias;
            // 关键：没有像素偏移校正时，抗锯齿边缘会坐在半像素上，圆角看起来是锯齿阶梯
            g.PixelOffsetMode = PixelOffsetMode.HighQuality;
            g.CompositingQuality = System.Drawing.Drawing2D.CompositingQuality.HighQuality;
            Rectangle body = new Rectangle(0, 0, Width - 1, Height - 1);
            // 描边单独用内缩 1px 的轮廓：2px 的笔以路径为中心，画在外轮廓上会有一半落在位图外，
            // 被裁掉之后四条边只剩 1px、圆角处会留下像"切口"一样的断线
            Rectangle edge = new Rectangle(1, 1, Width - 3, Height - 3);
            using (GraphicsPath path = ZzzButton.RoundRect(body, Radius))
            {
                using (SolidBrush bb = new SolidBrush(BackColor)) g.FillPath(bb, path);
                ZzzTex.Overlay(g, path, false);

                // 底部内阴影 + 顶部亮边：卡片像一块微微鼓起的面板
                Region oldClip = g.Clip;
                g.SetClip(path, CombineMode.Intersect);
                using (LinearGradientBrush sh = new LinearGradientBrush(
                           new Rectangle(0, Height - 16, Math.Max(4, Width), 16),
                           Color.FromArgb(0, 0, 0, 0), Color.FromArgb(110, 0, 0, 0),
                           LinearGradientMode.Vertical))
                    g.FillRectangle(sh, 0, Height - 16, Width, 16);
                using (LinearGradientBrush gl = new LinearGradientBrush(
                           new Rectangle(0, 0, Math.Max(4, Width), 12),
                           Color.FromArgb(26, 255, 255, 255), Color.FromArgb(0, 255, 255, 255),
                           LinearGradientMode.Vertical))
                    g.FillRectangle(gl, 0, 0, Width, 12);

                // 悬停时顶部冒出一小条黄块，呼应游戏里的"选中标记"
                // 画在裁剪区内，圆角不会把这条色块切出直角
                if (hov)
                {
                    using (SolidBrush m = new SolidBrush(BorderHoverColor))
                        g.FillRectangle(m, Radius, 1, 26, 3);
                }
                g.Clip = oldClip;
            }
            using (GraphicsPath ep = ZzzButton.RoundRect(edge, Math.Max(2, Radius - 1)))
            using (Pen pen = new Pen(hov ? BorderHoverColor : BorderColor, 2f))
                g.DrawPath(pen, ep);

            DrawTexts(g);
        }
        if (hov) chromeHover = b; else chromeNormal = b;
        return b;
    }

    private void DrawTexts(Graphics g)
    {
        if (Width < 40 || Height < 260) return;
        // TextRenderer 不跟随 Graphics.ScaleTransform，字体和文字矩形必须分别按倍数计算
        float k = Height / 306f;
        if (k < 0.1f) k = 1f;
        int w = Width - (int)Math.Round(24 * k);
        TextFormatFlags one = TextFormatFlags.Left | TextFormatFlags.VerticalCenter |
                              TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix;
        TextFormatFlags two = TextFormatFlags.Left | TextFormatFlags.Top |
                              TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix;
        Font fc = CatFont != null ? new Font(CatFont.FontFamily, CatFont.Size * k, CatFont.Style) : Font;
        Font fn = NameFont != null ? new Font(NameFont.FontFamily, NameFont.Size * k, NameFont.Style) : Font;
        Font fa = AuthorFont != null ? new Font(AuthorFont.FontFamily, AuthorFont.Size * k, AuthorFont.Style) : Font;
        Font fm = MetaFont != null ? new Font(MetaFont.FontFamily, MetaFont.Size * k, MetaFont.Style) : Font;
        if (CatText.Length > 0)
            TextRenderer.DrawText(g, CatText, fc, new Rectangle((int)(12 * k), (int)(158 * k), w, (int)(18 * k)), CatColor, one);
        if (NameText.Length > 0)
            TextRenderer.DrawText(g, NameText, fn, new Rectangle((int)(12 * k), (int)(176 * k), w, (int)(42 * k)), NameColor, two);
        if (AuthorText.Length > 0)
            TextRenderer.DrawText(g, AuthorText, fa, new Rectangle((int)(12 * k), (int)(222 * k), w, (int)(18 * k)), AuthorColor, one);
        if (MetaText.Length > 0)
            TextRenderer.DrawText(g, MetaText, fm, new Rectangle((int)(12 * k), (int)(242 * k), w, (int)(18 * k)), MetaColor, one);
        if (CatFont != null) fc.Dispose();
        if (NameFont != null) fn.Dispose();
        if (AuthorFont != null) fa.Dispose();
        if (MetaFont != null) fm.Dispose();
    }

    protected override void OnPaintBackground(PaintEventArgs e) { }

    protected override void OnPaint(PaintEventArgs e)
    {
        Graphics g = e.Graphics;
        if (Width < 6 || Height < 6) return;

        Color parentBg = Color.FromArgb(10, 10, 12);
        try { if (Parent != null) parentBg = Parent.BackColor; } catch { }
        // 圆角外面露出的那点像素，要跟卡片所在的网格底板完全一致：底板贴的是
        // "烘好的玻璃图"（Glass），卡片这里也必须贴同一张。之前贴的是原始视频帧，
        // 比底板亮一档，四角就显出一个淡淡的矩形印子，看着像卡片底下垫了层透明底
        bool painted = ZzzBackdrop.PaintFor(g, this, false, -1);
        if (!painted) painted = ZzzBackdrop.Paint(g, this);
        if (!painted)
        {
            using (SolidBrush bg = new SolidBrush(parentBg)) g.FillRectangle(bg, ClientRectangle);
        }

        Bitmap b = Chrome(hover);
        if (b != null) g.DrawImageUnscaled(b, 0, 0);
    }
}
public class ZzzSectionHeader : Control
{
    public Color Accent = Color.FromArgb(243, 227, 0);
    public Color Ink = Color.FromArgb(11, 11, 12);
    public Color LineColor = Color.FromArgb(52, 52, 60);
    public int BlockHeight = 26;

    public ZzzSectionHeader()
    {
        SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint |
                 ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw, true);
        SetStyle(ControlStyles.Selectable, false);
        Font = ZzzFont.Get(10.5f, true);
        Height = 30;
        BackColor = Color.FromArgb(10, 10, 12);
    }

    protected override void OnPaintBackground(PaintEventArgs e) { }

    protected override void OnPaint(PaintEventArgs e)
    {
        Graphics g = e.Graphics;
        Color parentBg = Color.FromArgb(10, 10, 12);
        try { if (Parent != null) parentBg = Parent.BackColor; } catch { }
        if (!ZzzBackdrop.Paint(g, this))
        {
            using (SolidBrush bg = new SolidBrush(parentBg)) g.FillRectangle(bg, ClientRectangle);
        }
        if (Width < 10 || Height < 8) return;

        g.SmoothingMode = SmoothingMode.AntiAlias;

        string txt = Text == null ? "" : Text;
        Size ts;
        using (Font f = ZzzFont.Get(Font.Size, true))
            ts = TextRenderer.MeasureText(txt, f, new Size(2000, 40), TextFormatFlags.NoPadding);

        float hk = Height / 30f;
        if (hk < 0.1f) hk = 1f;
        int h = Math.Min((int)Math.Round(BlockHeight * hk), Height - 4);
        int y = (Height - h) / 2;
        int w = Math.Min(Width - 4, ts.Width + (int)Math.Round(30 * hk));

        // 黄块（右侧一个小切角，像游戏里的标签）
        Point[] pts = new Point[] {
            new Point(0, y),
            new Point(w - 8, y),
            new Point(w, y + h / 2),
            new Point(w - 8, y + h),
            new Point(0, y + h)
        };
        using (SolidBrush b = new SolidBrush(Accent)) g.FillPolygon(b, pts);

        // 标题右侧不再画横向细长分割线（用户要求去掉那条长条）

        Rectangle tr = new Rectangle(4, y, Math.Max(10, w - 12), h);
        // 标签字用超粗体 + 轻微前倾，和游戏内的区块标题一致
        ZzzFont.DrawSkew(g, txt, Font, tr, Ink, 8f, Color.Empty, 0f);
    }
}

// ---------------------------------------------------------------------------
// 顶栏 / 工具条底板：纯黑 + 45° 细斜纹（游戏界面的底纹），可选黄线
// ---------------------------------------------------------------------------
public class ZzzBar : Panel, IGlassSurface
{
    public bool AccentBottom = false;
    public bool AccentTop = false;
    public int HatchAlpha = 7;
    public int HatchStep = 12;
    // 玻璃模式：贴上"窗口背后真实的模糊桌面"，再压一层半透明黑
    private bool glassy = false;
    private int glassAlpha = -1;
    private bool glassDeep = false;
    public bool Glassy
    {
        get { return glassy; }
        set { glassy = value; Invalidate(); }
    }
    public int GlassAlpha
    {
        get { return glassAlpha; }
        set { glassAlpha = value; Invalidate(); }
    }
    public bool GlassDeep
    {
        get { return glassDeep; }
        set { glassDeep = value; Invalidate(); }
    }

    public ZzzBar()
    {
        SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint |
                 ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw, true);
        BackColor = Color.FromArgb(10, 10, 12);
    }

    protected override void OnPaintBackground(PaintEventArgs e)
    {
        Graphics g = e.Graphics;
        bool glassed = false;
        if (Glassy) glassed = ZzzBackdrop.PaintFor(g, this, GlassDeep, GlassAlpha);
        if (!glassed)
            using (SolidBrush b = new SolidBrush(BackColor)) g.FillRectangle(b, ClientRectangle);

        if (HatchAlpha > 0 && Width > 8 && Height > 8)
        {
            g.SmoothingMode = SmoothingMode.None;
            using (Pen p = new Pen(Color.FromArgb(HatchAlpha, 255, 255, 255), 1f))
            {
                for (int x = -Height; x < Width; x += HatchStep)
                    g.DrawLine(p, x, Height, x + Height, 0);
            }
        }

        using (Pen line = new Pen(Color.FromArgb(38, 38, 45), 1f))
        {
            // 以前 AccentBottom 会在底部压 3px 黄线、AccentTop 压 2px 黄线，
            // 横贯整窗太抢眼，现在统一只留一条克制的深灰分隔线
            g.DrawLine(line, 0, Height - 1, Width, Height - 1);
        }
    }
}

// ---------------------------------------------------------------------------
// 玻璃面板：把"窗口背后真实的模糊桌面"贴在自己身上（和内容区同一张图、同一处坐标）
// 这样工具栏、下载条、搜索条、状态栏都不会再是一块死黑
// ---------------------------------------------------------------------------
public class ZzzGlassPanel : Panel, IGlassSurface
{
    private bool glassy = true;
    private int glassAlpha = -1;
    private bool glassDeep = false;
    public bool Glassy
    {
        get { return glassy; }
        set { glassy = value; Invalidate(); }
    }
    public int GlassAlpha
    {
        get { return glassAlpha; }
        set { glassAlpha = value; Invalidate(); }
    }
    public bool GlassDeep
    {
        get { return glassDeep; }
        set { glassDeep = value; Invalidate(); }
    }

    public ZzzGlassPanel()
    {
        SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint |
                 ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw, true);
        BackColor = Color.FromArgb(10, 10, 12);
    }

    protected override void OnPaintBackground(PaintEventArgs e)
    {
        if (Glassy && ZzzBackdrop.PaintFor(e.Graphics, this, GlassDeep, GlassAlpha)) return;
        using (SolidBrush b = new SolidBrush(BackColor)) e.Graphics.FillRectangle(b, ClientRectangle);
    }
}

public class ZzzGlassFlow : FlowLayoutPanel, IGlassSurface
{
    private bool glassy = true;
    private int glassAlpha = -1;
    private bool glassDeep = false;
    public bool Glassy
    {
        get { return glassy; }
        set { glassy = value; Invalidate(); }
    }
    public int GlassAlpha
    {
        get { return glassAlpha; }
        set { glassAlpha = value; Invalidate(); }
    }
    public bool GlassDeep
    {
        get { return glassDeep; }
        set { glassDeep = value; Invalidate(); }
    }

    public ZzzGlassFlow()
    {
        SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint |
                 ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw, true);
        BackColor = Color.FromArgb(10, 10, 12);
    }

    protected override void OnPaintBackground(PaintEventArgs e)
    {
        if (Glassy && ZzzBackdrop.PaintFor(e.Graphics, this, GlassDeep, GlassAlpha)) return;
        using (SolidBrush b = new SolidBrush(BackColor)) e.Graphics.FillRectangle(b, ClientRectangle);
    }
}

// 玻璃 ListBox：行是脚本自绘的，行以下那片空白也得是同一张模糊背景，
// 否则侧栏底下永远挂着一块死黑（原生 ListBox 只会用自己的 BackColor 擦背景）
public class ZzzListBox : ListBox, IGlassSurface
{
    private bool glassy = true;
    private int glassAlpha = -1;
    private bool glassDeep = false;
    public bool Glassy
    {
        get { return glassy; }
        set { glassy = value; Invalidate(); }
    }
    public int GlassAlpha
    {
        get { return glassAlpha; }
        set { glassAlpha = value; Invalidate(); }
    }
    public bool GlassDeep
    {
        get { return glassDeep; }
        set { glassDeep = value; Invalidate(); }
    }

    protected override void WndProc(ref Message m)
    {
        if (m.Msg == 0x0014 && Glassy)   // WM_ERASEBKGND
        {
            bool ok = false;
            try
            {
                using (Graphics g = Graphics.FromHdc(m.WParam))
                    ok = ZzzBackdrop.PaintFor(g, this, GlassDeep, GlassAlpha);
            }
            catch { ok = false; }
            if (ok) { m.Result = (IntPtr)1; return; }
        }
        base.WndProc(ref m);
    }
}

// 单选行：原生 RadioButton 不支持透明底，放在玻璃上就是一块黑方块（"按键周围的黑边"）
// 自己画一行：方形标记 + 文字，底色直接用同一块模糊背景
public class ZzzOption : Control, IGlassSurface
{
    private bool hover = false;
    private bool pressed = false;
    private bool check = false;
    private bool glassy = true;
    private int glassAlpha = -1;
    private bool glassDeep = false;
    public Color Mark = Color.FromArgb(243, 227, 0);
    public event EventHandler CheckedChanged;

    public bool Glassy
    {
        get { return glassy; }
        set { glassy = value; Invalidate(); }
    }
    public int GlassAlpha
    {
        get { return glassAlpha; }
        set { glassAlpha = value; Invalidate(); }
    }
    public bool GlassDeep
    {
        get { return glassDeep; }
        set { glassDeep = value; Invalidate(); }
    }
    public bool Checked
    {
        get { return check; }
        set
        {
            if (check == value) return;
            check = value;
            Invalidate();
            if (IsHandleCreated) Update();
            if (CheckedChanged != null) CheckedChanged(this, EventArgs.Empty);
        }
    }

    public ZzzOption()
    {
        SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint |
                 ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw, true);
        BackColor = Color.FromArgb(16, 16, 19);
        Height = 26;
        Cursor = Cursors.Hand;
        Font = ZzzFont.Get(9.3f, false);
    }

    protected override void OnPaintBackground(PaintEventArgs e) { }

    protected override void OnPaint(PaintEventArgs e)
    {
        Graphics g = e.Graphics;
        bool ok = Glassy && ZzzBackdrop.PaintFor(g, this, glassDeep, glassAlpha);
        if (!ok) using (SolidBrush b = new SolidBrush(BackColor)) g.FillRectangle(b, ClientRectangle);
        if (hover)
            using (SolidBrush b = new SolidBrush(Color.FromArgb(pressed ? 26 : 14, 255, 255, 255)))
                g.FillRectangle(b, ClientRectangle);

        g.SmoothingMode = SmoothingMode.AntiAlias;
        int s = 10;
        Rectangle mr = new Rectangle(8, (Height - s) / 2, s, s);
        if (check)
        {
            using (SolidBrush b = new SolidBrush(Mark)) g.FillRectangle(b, mr);
            using (SolidBrush b = new SolidBrush(Color.FromArgb(11, 11, 12)))
                g.FillRectangle(b, new Rectangle(mr.X + 3, mr.Y + 3, s - 6, s - 6));
        }
        else
        {
            using (Pen p = new Pen(Color.FromArgb(126, 130, 140), 1f)) g.DrawRectangle(p, mr);
        }
        Color fg = check ? Color.White : Color.FromArgb(206, 209, 216);
        Rectangle tr = new Rectangle(mr.Right + 9, 0, Math.Max(8, Width - mr.Right - 9), Height);
        TextRenderer.DrawText(g, Text, check ? ZzzFont.Get(9.3f, true) : Font, tr, fg,
            TextFormatFlags.Left | TextFormatFlags.VerticalCenter |
            TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix);
    }

    protected override void OnMouseEnter(EventArgs e) { hover = true; Invalidate(); base.OnMouseEnter(e); }
    protected override void OnMouseLeave(EventArgs e) { hover = false; pressed = false; Invalidate(); base.OnMouseLeave(e); }
    protected override void OnMouseDown(MouseEventArgs e)
    {
        if (e.Button == MouseButtons.Left) { pressed = true; Invalidate(); }
        base.OnMouseDown(e);
    }
    protected override void OnMouseUp(MouseEventArgs e)
    {
        pressed = false;
        if (e.Button == MouseButtons.Left && ClientRectangle.Contains(e.Location)) Checked = true;
        Invalidate();
        base.OnMouseUp(e);
    }
    protected override void OnTextChanged(EventArgs e) { Invalidate(); base.OnTextChanged(e); }
}

// 状态栏（ToolStrip）自己画的背景，同样换成背后的模糊桌面
public class ZzzStripRenderer : ToolStripProfessionalRenderer
{
    public int Alpha = 58;
    protected override void OnRenderToolStripBackground(ToolStripRenderEventArgs e)
    {
        if (e.Graphics != null && e.ToolStrip != null &&
            ZzzBackdrop.PaintFor(e.Graphics, e.ToolStrip, false, Alpha)) return;
        base.OnRenderToolStripBackground(e);
    }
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

    // 0x00BBGGRR（COLORREF）
    private static int ToRef(Color c) { return (c.R) | (c.G << 8) | (c.B << 16); }

    // Win11 窗口外框颜色（DWMWA_BORDER_COLOR）
    public static void SetBorderColor(IntPtr hwnd, Color c)
    {
        int v = ToRef(c);
        DwmSetWindowAttribute(hwnd, 34, ref v, 4);
    }

    // Win11 标题栏底色（DWMWA_CAPTION_COLOR）
    public static void SetCaptionColor(IntPtr hwnd, Color c)
    {
        int v = ToRef(c);
        DwmSetWindowAttribute(hwnd, 35, ref v, 4);
    }
}

// ---------------------------------------------------------------------------
// 面板质感：细密点阵 + 45° 极细斜纹，模拟绝区零 UI 的碳纤维 / 网格底材
// 贴图一次生成缓存，平铺绘制，开销约等于一次 FillPath
// ---------------------------------------------------------------------------
public static class ZzzTex
{
    private static TextureBrush strong;   // 普通深色面
    private static TextureBrush pale;     // 黄底 / 亮面（点更弱）

    // 24x24 一个循环单元：45 度细斜纹（间距 24px，相位对齐所以能无缝拼接）
    // + 12px 点阵。之前是 16px 间距、alpha 也高一档，一屏几十张卡横着排，
    // 斜纹连成一片会"扎眼"；现在间距放大、透明度压到只剩一点质感
    private static TextureBrush Build(int dotA, int hatchA)
    {
        Bitmap b = new Bitmap(24, 24);
        using (Graphics g = Graphics.FromImage(b))
        {
            g.Clear(Color.Transparent);
            using (Pen p = new Pen(Color.FromArgb(hatchA, 255, 255, 255), 1f))
            {
                p.StartCap = LineCap.Flat; p.EndCap = LineCap.Flat;
                g.DrawLine(p, 0, 24, 24, 0);      // x + y = 24
                g.DrawLine(p, -12, 12, 12, -12);  // x + y = 0
                g.DrawLine(p, 12, 36, 36, 12);    // x + y = 48
            }
            using (SolidBrush d = new SolidBrush(Color.FromArgb(dotA, 255, 255, 255)))
            {
                g.FillRectangle(d, 0, 0, 1, 1);
                g.FillRectangle(d, 12, 12, 1, 1);
            }
        }
        TextureBrush tb = new TextureBrush(b);
        tb.WrapMode = WrapMode.Tile;
        return tb;
    }

    private static void Ensure()
    {
        if (strong == null) strong = Build(15, 4);
        if (pale == null) pale = Build(8, 3);
    }

    public static void Overlay(Graphics g, GraphicsPath path, bool light)
    {
        Ensure();
        Region old = g.Clip;
        g.SetClip(path, CombineMode.Intersect);
        g.FillPath(light ? pale : strong, path);
        g.Clip = old;
    }
}

// 背景切片快速搬运：GDI BitBlt 从位图（缓存 HBITMAP）直接拷到控件的 HDC，
// 比 GDI+ DrawImage 快 3~5 倍 —— 视频背景每帧要整窗重绘，这里省下来就是实打实的帧率。
public static class ZzzBlit
{
    [DllImport("gdi32.dll")] static extern IntPtr CreateCompatibleDC(IntPtr hdc);
    [DllImport("gdi32.dll")] static extern IntPtr SelectObject(IntPtr hdc, IntPtr obj);
    [DllImport("gdi32.dll")] static extern bool DeleteDC(IntPtr hdc);
    [DllImport("gdi32.dll")] public static extern bool DeleteObject(IntPtr obj);
    [DllImport("gdi32.dll")] static extern bool BitBlt(IntPtr hdcDst, int x, int y, int w, int h, IntPtr hdcSrc, int xs, int ys, uint rop);
    [DllImport("gdi32.dll")] static extern int SetStretchBltMode(IntPtr hdc, int mode);
    [DllImport("gdi32.dll")] static extern bool SetBrushOrgEx(IntPtr hdc, int x, int y, IntPtr prev);
    [DllImport("gdi32.dll")] static extern bool StretchBlt(IntPtr hdcDst, int x, int y, int w, int h, IntPtr hdcSrc, int xs, int ys, int ws, int hs, uint rop);

    const uint SRCCOPY = 0x00CC0020;

    // 位图 -> 目标：1:1 走 BitBlt，需要缩放时走 StretchBlt(HALFTONE)
    public static void Draw(Graphics g, IntPtr hBmp, int srcX, int srcY, int srcW, int srcH, int dstX, int dstY, int dstW, int dstH)
    {
        if (g == null || hBmp == IntPtr.Zero || dstW <= 0 || dstH <= 0) return;
        IntPtr hdcDst = g.GetHdc();
        IntPtr hdcSrc = IntPtr.Zero;
        IntPtr old = IntPtr.Zero;
        try
        {
            hdcSrc = CreateCompatibleDC(hdcDst);
            old = SelectObject(hdcSrc, hBmp);
            if (srcW == dstW && srcH == dstH)
            {
                BitBlt(hdcDst, dstX, dstY, dstW, dstH, hdcSrc, srcX, srcY, SRCCOPY);
            }
            else
            {
                SetStretchBltMode(hdcDst, 4);          // HALFTONE
                SetBrushOrgEx(hdcDst, 0, 0, IntPtr.Zero);
                StretchBlt(hdcDst, dstX, dstY, dstW, dstH, hdcSrc, srcX, srcY, srcW, srcH, SRCCOPY);
            }
        }
        finally
        {
            if (old != IntPtr.Zero && hdcSrc != IntPtr.Zero) SelectObject(hdcSrc, old);
            if (hdcSrc != IntPtr.Zero) DeleteDC(hdcSrc);
            g.ReleaseHdc(hdcDst);
        }
    }
}

// 视频背景直读管线：外挂 ffmpeg 解出 BGRA 原始帧，后台线程收帧，UI 只做 1:1 拷贝。
// 不经过 WPF 软件合成，1080p 全分辨率也能跑到源帧率。
public sealed class ZzzVideoPipe : IDisposable
{
    private readonly System.Diagnostics.Process _proc;
    private readonly System.IO.Stream _stream;
    private readonly System.Threading.Thread _thread;
    private readonly object _lock = new object();
    private byte[] _ready;      // 已收到的完整一帧
    private byte[] _stage;      // 正在收的帧
    private bool _has;
    private volatile bool _stop;
    private long _frames;

    public int Width { get; private set; }
    public int Height { get; private set; }
    public bool Alive { get; private set; }
    public long Frames { get { return System.Threading.Interlocked.Read(ref _frames); } }
    public string LastError { get; private set; }

    public ZzzVideoPipe(string exe, string args, int w, int h)
    {
        Width = w; Height = h; Alive = true;
        int len = w * h * 4;
        _ready = new byte[len];
        _stage = new byte[len];
        var psi = new System.Diagnostics.ProcessStartInfo(exe, args);
        psi.UseShellExecute = false;
        psi.CreateNoWindow = true;
        psi.RedirectStandardOutput = true;
        psi.RedirectStandardError = false;
        _proc = System.Diagnostics.Process.Start(psi);
        _stream = _proc.StandardOutput.BaseStream;
        _thread = new System.Threading.Thread(Loop);
        _thread.IsBackground = true;
        _thread.Name = "ZzzVideoPipe";
        _thread.Start();
    }

    private void Loop()
    {
        try
        {
            int len = _stage.Length;
            int got = 0;
            while (!_stop)
            {
                int n = _stream.Read(_stage, got, len - got);
                if (n <= 0)
                {
                    if (_proc.HasExited) { Alive = false; break; }
                    System.Threading.Thread.Sleep(5);
                    continue;
                }
                got += n;
                if (got >= len)
                {
                    lock (_lock)
                    {
                        byte[] t = _ready; _ready = _stage; _stage = t;
                        _has = true;
                        System.Threading.Interlocked.Increment(ref _frames);
                    }
                    got = 0;
                    // 只有上一帧被取走才继续收：给 ffmpeg 制造背压，避免它满速空转烧 CPU
                    while (!_stop && _has) System.Threading.Thread.Sleep(4);
                }
            }
        }
        catch (Exception ex) { LastError = ex.Message; Alive = false; }
    }

    // 取最新一帧（没有新帧返回 false），dst 长度必须等于 W*H*4
    public bool TakeFrame(byte[] dst)
    {
        lock (_lock)
        {
            if (!_has) return false;
            Buffer.BlockCopy(_ready, 0, dst, 0, _ready.Length);
            _has = false;
            return true;
        }
    }

    public void Dispose()
    {
        _stop = true;
        try { if (_proc != null && !_proc.HasExited) _proc.Kill(); } catch { }
        try { if (_thread != null) _thread.Join(250); } catch { }
        try { if (_stream != null) _stream.Dispose(); } catch { }
        try { if (_proc != null) _proc.Dispose(); } catch { }
        Alive = false;
    }
}
// ---------------------------------------------------------------------------
// 绝区零观感字体：超粗展示体（Noto Sans SC Black，等价思源黑体 Heavy）+ 常规黑体，
// 外加"前倾"斜切绘制，用于列表行/标签，贴近游戏里那种粗窄斜的字样。
// 机器上没有 Noto Sans SC 时自动回退微软雅黑粗体，不会崩。
// ---------------------------------------------------------------------------
public static class ZzzFont
{
    public static readonly string Display = "Noto Sans SC Black";
    public static readonly string Text = "Noto Sans SC";
    public static readonly string Medium = "Noto Sans SC Medium";
    public static readonly string Fallback = "Microsoft YaHei UI";
    private static int _hasDisplay = -1;
    private static int _hasText = -1;
    private static int _hasMedium = -1;

    private static bool Has(string name, ref int flag)
    {
        if (flag >= 0) return flag == 1;
        bool ok = false;
        try
        {
            foreach (FontFamily f in FontFamily.Families)
            {
                if (string.Equals(f.Name, name, StringComparison.OrdinalIgnoreCase)) { ok = true; break; }
            }
        }
        catch { }
        flag = ok ? 1 : 0;
        return ok;
    }

    public static bool DisplayReady() { return Has(Display, ref _hasDisplay); }

    // heavy=true：超粗展示体（标题/按钮/分区标签）；false：常规黑体（正文）
    public static Font Get(float size, bool heavy)
    {
        if (heavy)
        {
            if (Has(Display, ref _hasDisplay)) { try { return new Font(Display, size); } catch { } }
            return new Font(Fallback, size, FontStyle.Bold);
        }
        if (Has(Text, ref _hasText)) { try { return new Font(Text, size); } catch { } }
        return new Font(Fallback, size);
    }

    // 一档介于 Black 和常规之间的字重：黄底按钮上用，纯黑超粗压在亮黄上太沉
    public static Font GetSoft(float size)
    {
        if (Has(Medium, ref _hasMedium)) { try { return new Font(Medium, size); } catch { } }
        if (Has(Text, ref _hasText)) { try { return new Font(Text, size); } catch { } }
        return new Font(Fallback, size);
    }

    private static int Measure(Graphics g, string t, Font f)
    {
        return TextRenderer.MeasureText(g, t, f, new Size(8000, 200), TextFormatFlags.NoPadding).Width;
    }

    // 斜切绘制：以底边为枢轴向右倾（正是游戏列表那种"向上冲"的字样），可选描边
    public static void DrawSkew(Graphics g, string text, Font font, Rectangle rect, Color fill, float skewDeg, Color edge, float edgeW)
    {
        if (text == null || text.Length == 0 || font == null) return;
        if (rect.Width < 6 || rect.Height < 6) return;
        string t = text;
        int avail = rect.Width - 4;
        if (Measure(g, t, font) > avail)
        {
            while (t.Length > 1 && Measure(g, t + "…", font) > avail) t = t.Substring(0, t.Length - 1);
            t += "…";
        }
        GraphicsState st = g.Save();
        try
        {
            g.SmoothingMode = SmoothingMode.AntiAlias;
            g.TextRenderingHint = System.Drawing.Text.TextRenderingHint.AntiAlias;
            float sk = (float)Math.Tan(skewDeg * Math.PI / 180.0);
            float pivot = rect.Y + rect.Height;
            using (Matrix m = new Matrix(1f, 0f, -sk, 1f, sk * pivot, 0f))
                g.MultiplyTransform(m, MatrixOrder.Append);
            using (StringFormat fmt = new StringFormat(StringFormat.GenericDefault))
            {
                fmt.Alignment = StringAlignment.Near;
                fmt.LineAlignment = StringAlignment.Center;
                fmt.FormatFlags = StringFormatFlags.NoWrap | StringFormatFlags.NoClip;
                fmt.Trimming = StringTrimming.None;
                RectangleF rf = new RectangleF(rect.X, rect.Y, rect.Width - 2, rect.Height);
                if (edgeW > 0f)
                {
                    using (SolidBrush eb = new SolidBrush(edge))
                    using (StringFormat f2 = new StringFormat(fmt))
                    {
                        f2.Alignment = StringAlignment.Near;
                        for (int dx = -1; dx <= 1; dx++)
                            for (int dy = -1; dy <= 1; dy++)
                            {
                                if (dx == 0 && dy == 0) continue;
                                RectangleF r2 = new RectangleF(rect.X + dx * edgeW, rect.Y + dy * edgeW, rect.Width - 2, rect.Height);
                                g.DrawString(t, font, eb, r2, f2);
                            }
                    }
                }
                using (SolidBrush b = new SolidBrush(fill)) g.DrawString(t, font, b, rf, fmt);
            }
        }
        catch { }
        finally { g.Restore(st); }
    }
}
// ---------------------------------------------------------------------------
// 右上角「个人档案」胶囊：游戏内头像 + 昵称 + 等级 + 电量/丁尼/菲林
// 纯自绘，半透明底，跟着绝区零的黑黄风格走；点一下打开编辑面板。
// ---------------------------------------------------------------------------
public class ZzzProfile : Control
{
    public Image Avatar;
    public string PlayerName = "未绑定账号";
    public string Uid = "";
    public int Level = 0;
    public int Battery = 0;
    public int BatteryMax = 240;
    public long Dennies = 0;
    public long Film = 0;
    public bool Linked = false;
    private bool hover;

    public ZzzProfile()
    {
        SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint |
                 ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw |
                 ControlStyles.SupportsTransparentBackColor, true);
        BackColor = Color.Transparent;
        Cursor = Cursors.Hand;
        Height = 40;
        Width = 380;
    }

    protected override void OnMouseEnter(EventArgs e) { hover = true; Invalidate(); base.OnMouseEnter(e); }
    protected override void OnMouseLeave(EventArgs e) { hover = false; Invalidate(); base.OnMouseLeave(e); }

    private static GraphicsPath Round(Rectangle r, int rad)
    {
        GraphicsPath p = new GraphicsPath();
        int d = rad * 2;
        if (d > r.Width) d = r.Width;
        if (d > r.Height) d = r.Height;
        if (d < 2) { p.AddRectangle(r); return p; }
        p.AddArc(r.X, r.Y, d, d, 180, 90);
        p.AddArc(r.Right - d, r.Y, d, d, 270, 90);
        p.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
        p.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
        p.CloseFigure();
        return p;
    }

    private static string Short(long v)
    {
        if (v >= 100000000L) return (v / 100000000.0).ToString("0.##") + "亿";
        if (v >= 10000L) return (v / 10000.0).ToString("0.#") + "万";
        return v.ToString("#,0");
    }

    private static void BatteryIcon(Graphics g, Rectangle r, float ratio)
    {
        if (ratio < 0f) ratio = 0f;
        if (ratio > 1f) ratio = 1f;
        Rectangle body = new Rectangle(r.X, r.Y + 1, r.Width - 3, r.Height - 2);
        using (GraphicsPath p = Round(body, 2))
        {
            using (SolidBrush b = new SolidBrush(Color.FromArgb(70, 255, 255, 255))) g.FillPath(b, p);
            using (Pen pen = new Pen(Color.FromArgb(160, 243, 227, 0), 1f)) g.DrawPath(pen, p);
            Color fill = ratio > 0.3f ? Color.FromArgb(243, 227, 0) : Color.FromArgb(235, 96, 74);
            if (ratio > 0.02f)
            {
                int iw = (int)Math.Round((body.Width - 4) * ratio);
                if (iw < 1) iw = 1;
                using (SolidBrush b = new SolidBrush(fill)) g.FillRectangle(b, body.X + 2, body.Y + 2, iw, body.Height - 4);
            }
        }
        using (SolidBrush b = new SolidBrush(Color.FromArgb(160, 243, 227, 0)))
            g.FillRectangle(b, r.Right - 2, r.Y + r.Height / 2 - 2, 2, 4);
    }

    private static void CoinIcon(Graphics g, Rectangle r)
    {
        using (SolidBrush b = new SolidBrush(Color.FromArgb(240, 205, 120))) g.FillEllipse(b, r);
        using (Pen pen = new Pen(Color.FromArgb(150, 120, 80), 1f)) g.DrawEllipse(pen, r.X + 1, r.Y + 1, r.Width - 3, r.Height - 3);
    }

    private static void FilmIcon(Graphics g, Rectangle r)
    {
        // 胶片：浅蓝片基 + 上下两排齿孔 + 左右片边
        Color baseC = Color.FromArgb(198, 228, 244);
        using (SolidBrush b = new SolidBrush(baseC)) g.FillRectangle(b, r);
        using (SolidBrush d = new SolidBrush(Color.FromArgb(235, 22, 24, 30)))
        {
            int hw = Math.Max(1, r.Width / 4);
            g.FillRectangle(d, r.X + 1, r.Y, hw, 2);
            g.FillRectangle(d, r.X + r.Width - 1 - hw, r.Y, hw, 2);
            g.FillRectangle(d, r.X + 1, r.Bottom - 2, hw, 2);
            g.FillRectangle(d, r.X + r.Width - 1 - hw, r.Bottom - 2, hw, 2);
            g.FillRectangle(d, r.X, r.Y + 1, 1, r.Height - 2);
            g.FillRectangle(d, r.Right - 1, r.Y + 1, 1, r.Height - 2);
        }
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        float k = Height / 40f;
        if (k < 0.1f) k = 1f;
        if (Math.Abs(k - 1f) < 0.001f)
        {
            PaintProfileLogical(e.Graphics, Width, Height);
            return;
        }
        int lw = Math.Max(1, (int)Math.Round(Width / k));
        using (Bitmap bmp = new Bitmap(lw, 40, System.Drawing.Imaging.PixelFormat.Format32bppPArgb))
        {
            using (Graphics lg = Graphics.FromImage(bmp)) PaintProfileLogical(lg, lw, 40);
            e.Graphics.InterpolationMode = InterpolationMode.HighQualityBicubic;
            e.Graphics.PixelOffsetMode = PixelOffsetMode.HighQuality;
            e.Graphics.DrawImage(bmp, 0, 0, Width, Height);
        }
    }

    private void PaintProfileLogical(Graphics g, int Width, int Height)
    {
        g.SmoothingMode = SmoothingMode.AntiAlias;
        g.TextRenderingHint = System.Drawing.Text.TextRenderingHint.ClearTypeGridFit;
        Rectangle rc = new Rectangle(0, 0, Width - 1, Height - 1);
        using (GraphicsPath p = Round(rc, 12))
        {
            int a = hover ? 205 : 176;
            using (SolidBrush b = new SolidBrush(Color.FromArgb(a, 14, 15, 18))) g.FillPath(b, p);
            using (Pen pen = new Pen(Color.FromArgb(hover ? 120 : 64, 255, 255, 255), 1f)) g.DrawPath(pen, p);
        }
        // 左侧黄条（游戏里那种强调块）
        using (SolidBrush b = new SolidBrush(Color.FromArgb(hover ? 255 : 205, 243, 227, 0)))
            g.FillRectangle(b, 0, 6, 2, Height - 12);

        int av = Height - 10;
        Rectangle ar = new Rectangle(7, 5, av, av);
        using (GraphicsPath ap = Round(ar, 6))
        {
            if (Avatar != null)
            {
                GraphicsState st = g.Save();
                g.SetClip(ap);
                g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                g.DrawImage(Avatar, ar);
                g.Restore(st);
                using (Pen pen = new Pen(Color.FromArgb(150, 243, 227, 0), 1.2f)) g.DrawPath(pen, ap);
            }
            else
            {
                using (SolidBrush b = new SolidBrush(Color.FromArgb(255, 34, 36, 42))) g.FillPath(b, ap);
                string ch = string.IsNullOrEmpty(PlayerName) ? "?" : PlayerName.Substring(0, 1);
                using (Font f = ZzzFont.Get(11f, true))
                using (SolidBrush b = new SolidBrush(Color.FromArgb(200, 243, 227, 0)))
                {
                    StringFormat sf = new StringFormat();
                    sf.Alignment = StringAlignment.Center;
                    sf.LineAlignment = StringAlignment.Center;
                    g.DrawString(ch, f, b, new RectangleF(ar.X, ar.Y, ar.Width, ar.Height), sf);
                    sf.Dispose();
                }
                using (Pen pen = new Pen(Color.FromArgb(120, 255, 255, 255), 1f)) g.DrawPath(pen, ap);
            }
        }

        int x = ar.Right + 9;
        int right = Width - 10;

        // 第一行：昵称 + 等级 + UID
        using (Font fn = ZzzFont.Get(9.5f, true))
        {
            string uidTxt = string.IsNullOrEmpty(Uid) ? "" : ("UID " + Uid);
            int uidW = 0;
            using (Font fu = ZzzFont.Get(7.5f, false))
                if (uidTxt.Length > 0) uidW = TextRenderer.MeasureText(uidTxt, fu, new Size(400, 40), TextFormatFlags.NoPadding).Width + 8;
            int lvW = 0;
            string lvTxt = "Lv." + Level;
            using (Font fl = ZzzFont.Get(8f, true))
                lvW = TextRenderer.MeasureText(lvTxt, fl, new Size(200, 40), TextFormatFlags.NoPadding).Width + 12;
            int nameMax = Math.Max(30, right - uidW - lvW - x - 10);
            int nameW = TextRenderer.MeasureText(PlayerName, fn, new Size(2000, 40), TextFormatFlags.NoPadding).Width + 2;
            if (nameW > nameMax) nameW = nameMax;
            if (nameW < 30) nameW = 30;
            Rectangle rn = new Rectangle(x, 3, nameW, 17);
            using (StringFormat sf = new StringFormat())
            {
                sf.Trimming = StringTrimming.EllipsisCharacter;
                sf.FormatFlags = StringFormatFlags.NoWrap;
                sf.LineAlignment = StringAlignment.Center;
                using (SolidBrush b = new SolidBrush(Color.FromArgb(245, 246, 248)))
                    g.DrawString(PlayerName, fn, b, rn, sf);
            }
            int lx = x + nameW + 4;
            Rectangle rl = new Rectangle(lx, 4, lvW, 15);
            using (GraphicsPath p = Round(rl, 4))
            {
                using (SolidBrush b = new SolidBrush(Color.FromArgb(243, 227, 0))) g.FillPath(b, p);
                using (Font fl = ZzzFont.Get(8f, true))
                using (SolidBrush b = new SolidBrush(Color.FromArgb(12, 12, 14)))
                {
                    StringFormat sf = new StringFormat();
                    sf.Alignment = StringAlignment.Center;
                    sf.LineAlignment = StringAlignment.Center;
                    g.DrawString(lvTxt, fl, b, new RectangleF(rl.X, rl.Y, rl.Width, rl.Height), sf);
                    sf.Dispose();
                }
            }
            if (uidW > 0)
            {
                using (Font fu = ZzzFont.Get(7.5f, false))
                using (SolidBrush b = new SolidBrush(Color.FromArgb(150, 152, 158)))
                {
                    StringFormat sf = new StringFormat();
                    sf.Alignment = StringAlignment.Far;
                    sf.LineAlignment = StringAlignment.Center;
                    sf.FormatFlags = StringFormatFlags.NoWrap;
                    g.DrawString(uidTxt, fu, b, new RectangleF(rl.Right + 6, 3, right - rl.Right - 6, 17), sf);
                    sf.Dispose();
                }
            }
        }

        // 第二行：电量 / 丁尼 / 菲林
        int y2 = 22;
        using (Font fv = ZzzFont.Get(9f, true))
        using (Font fb = ZzzFont.Get(8f, false))
        {
            int bx = x;
            BatteryIcon(g, new Rectangle(bx, y2 + 2, 15, 10), BatteryMax > 0 ? (float)Battery / BatteryMax : 0f);
            bx += 19;
            string bt = Battery + "/" + BatteryMax;
            using (SolidBrush b = new SolidBrush(Color.FromArgb(232, 234, 238)))
                g.DrawString(bt, fv, b, bx, y2 - 1);
            bx += TextRenderer.MeasureText(bt, fv, new Size(400, 40), TextFormatFlags.NoPadding).Width + 12;

            CoinIcon(g, new Rectangle(bx, y2 + 3, 9, 9));
            bx += 13;
            string dn = Short(Dennies);
            using (SolidBrush b = new SolidBrush(Color.FromArgb(214, 217, 222)))
                g.DrawString(dn, fb, b, bx, y2);
            bx += TextRenderer.MeasureText(dn, fb, new Size(400, 40), TextFormatFlags.NoPadding).Width + 12;

            FilmIcon(g, new Rectangle(bx, y2 + 3, 10, 9));
            bx += 14;
            string fm = Short(Film);
            using (SolidBrush b = new SolidBrush(Color.FromArgb(198, 226, 240)))
                g.DrawString(fm, fb, b, bx, y2);
        }
    }
}
// ---------------------------------------------------------------------------
// 顺滑滚动容器：滚轮不再一格一格跳，而是拆成小步、逐帧追过去（缓出）
// 列表里几百个控件时，一次跳 120px 会把可见区整条重画，看起来就是"顿一下"
public class ZzzFlow : FlowLayoutPanel
{
    private Timer anim;
    private int target = -1;

    public int WheelPixels = 108;      // 一格滚轮(120)滚动多少像素
    public bool InstantScroll = true;  // 默认瞬时滚动：一次跳到位再整体重画，中间不留半帧（可撕画面）

    public ZzzFlow()
    {
        SetStyle(ControlStyles.OptimizedDoubleBuffer | ControlStyles.AllPaintingInWmPaint, true);
        DoubleBuffered = true;
        anim = new Timer();
        anim.Interval = 20;
        anim.Tick += delegate { Animate(); };
    }

    private int MaxY()
    {
        int m = VerticalScroll.Maximum - VerticalScroll.LargeChange + 1;
        return m < 0 ? 0 : m;
    }

    protected override void OnMouseWheel(MouseEventArgs e)
    {
        if (!VerticalScroll.Visible)
        {
            base.OnMouseWheel(e);
            return;
        }
        int cur = -AutoScrollPosition.Y;
        int start = target < 0 ? cur : target;
        int notches = Math.Max(1, Math.Abs(e.Delta) / 120);
        int next = start - Math.Sign(e.Delta) * WheelPixels * notches;
        next = Math.Max(0, Math.Min(MaxY(), next));
        target = next;
        if (!anim.Enabled) anim.Start();
    }

    private void Animate()
    {
        int cur = -AutoScrollPosition.Y;
        int tgt = target < 0 ? cur : target;
        int max = MaxY();
        if (tgt > max) tgt = max;
        if (tgt < 0) tgt = 0;
        int diff = tgt - cur;
        if (diff == 0) { anim.Stop(); target = -1; return; }
        int step = diff / 3;
        if (step == 0) step = diff > 0 ? 2 : -2;
        if (Math.Abs(step) > Math.Abs(diff)) step = diff;
        if (InstantScroll) step = diff;
        long t0 = Environment.TickCount;
        // 关键：先把这个子树的绘制整个锁住，移完再解锁统一重画。
        // 否则 25 张卡片是一张张挪的，挪到一半时屏幕上就是「上排新、下排旧」的撕裂画面。
        AutoScrollPosition = new Point(0, cur + step);
        // 卡片是独立子窗口：移动后必须让它们当场重画一遍（不是排队等消息循环），
        // 否则旧位置那份像素会留在屏上（表现为文字重影 / 画面割裂）。
        SyncRepaint();

    }

    // 父层 + 所有可见子控件同步重画：一帧要么整帧新，要么整帧旧，不会半新半旧
    private void SyncRepaint()
    {
        // 父层 + 每张卡片当场重画一次（卡片外壳/文字是缓存位图，一次不到 1ms）。
        // 一定要同步画（Update 而不是只 Invalidate）：否则移动和重画之间会露出
        // 「上排已经挪走、下排还停在旧位置」的半帧，也就是肉眼看到的画面割裂。
        Invalidate();
        Update();
        for (int i = 0; i < Controls.Count; i++)
        {
            Control c = Controls[i];
            if (c == null || !c.Visible) continue;
            c.Invalidate();
        }
        for (int i = 0; i < Controls.Count; i++)
        {
            Control c = Controls[i];
            if (c == null || !c.Visible) continue;
            c.Update();
        }
    }

    [System.Runtime.InteropServices.DllImport("user32.dll")]
    private static extern bool RedrawWindow(IntPtr hWnd, IntPtr lprcUpdate, IntPtr hrgnUpdate, uint flags);

    [System.Runtime.InteropServices.DllImport("user32.dll")]
    private static extern bool LockWindowUpdate(IntPtr hWndLock);

    // 排查用：把当前可见卡片的 位置/标题 落盘，和截图对照，就能分清「数据串了」还是「画面没刷」
    private void DumpCards(int cur)
    {
        try
        {
            System.Text.StringBuilder sb = new System.Text.StringBuilder();
            sb.Append("scroll=" + cur + "\r\n");
            for (int i = 0; i < Controls.Count; i++)
            {
                Control c = Controls[i];
                if (c == null) continue;
                System.Reflection.FieldInfo fi = c.GetType().GetField("NameText");
                string nm = fi == null ? c.GetType().Name : System.Convert.ToString(fi.GetValue(c));
                if (nm == null || nm.Length == 0) nm = "-";
                if (c.Top > -260 && c.Top < 900) sb.Append("  y=" + c.Top + " x=" + c.Left + " h=" + c.Height + " " + nm + "\r\n");
            }
            System.IO.File.AppendAllText("cards.log", sb.ToString());
        }
        catch { }
    }

    // 让可见子控件全部重画一次（卡片是缓存的 1:1 贴图，一次约 0.2ms，十几张也就 2~3ms）
    private void RepaintChildren()
    {
        for (int i = 0; i < Controls.Count; i++)
        {
            Control c = Controls[i];
            if (c == null || !c.Visible) continue;
            c.Invalidate();
        }
    }

    // 拖动滚动条 / 键盘翻页后，动画目标重新对齐，避免下一次滚轮从旧位置跳
    protected override void OnScroll(ScrollEventArgs se)
    {
        base.OnScroll(se);
        if (!anim.Enabled) target = -1;
    }
}

// WS_EX_COMPOSITED 面板：整棵子树先画进离屏面再一次性提交，切页/滚动不会露出半张画面
public class ZzzComposited : Panel
{
    protected override CreateParams CreateParams
    {
        get
        {
            CreateParams cp = base.CreateParams;
            cp.ExStyle |= 0x02000000;   // WS_EX_COMPOSITED
            return cp;
        }
    }
}
// ---------------------------------------------------------------------------
// 开场：黑底 CRT 噪点上把「Z」斜着擦出来（黄se重影 + 故障偏色）→ 标题落定 → 淡出
// 只负责画和淡出；什么时候淡出由脚本决定（主窗体先画好再淡，才不会露出半张脸）
// ---------------------------------------------------------------------------
public class ZzzIntro : Form
{
    private readonly System.Diagnostics.Stopwatch sw = new System.Diagnostics.Stopwatch();
    private readonly System.Diagnostics.Stopwatch fadeSw = new System.Diagnostics.Stopwatch();
    private readonly System.Windows.Forms.Timer tick;
    private const int HoldMs = 1950;
    private const int FadeMs = 430;

    private bool fading = false;
    private bool animDone = false;
    public bool SkipAnim = false;
    public int FreezeMs = -1;      // >=0 时定格在该毫秒（截图核对用）

    // 开场跑在自己的线程上：主线程要花几秒搭界面，谁也别等谁。
    // 界面搭好了由脚本调 Reveal()，幕布才开始淡出
    private static ZzzIntro current;
    private static volatile bool revealRequested;
    private static volatile bool closed;

    public static void StartThread()
    {
        if (current != null) return;
        System.Threading.Thread th = new System.Threading.Thread(delegate()
        {
            try
            {
                current = new ZzzIntro();
                Application.Run(current);
            }
            catch { }
            finally { closed = true; }
        });
        th.IsBackground = true;
        try { th.SetApartmentState(System.Threading.ApartmentState.STA); } catch { }
        th.Start();
    }

    public static void Reveal() { revealRequested = true; }

    public static bool WaitClosed(int ms)
    {
        System.Diagnostics.Stopwatch w = System.Diagnostics.Stopwatch.StartNew();
        while (!closed && w.ElapsedMilliseconds < ms) System.Threading.Thread.Sleep(20);
        return closed;
    }

    private readonly Bitmap scan;
    private readonly Bitmap noiseA;
    private readonly Bitmap noiseB;
    private GraphicsPath zPath;
    private float zPathH = -1f;

    public ZzzIntro()
    {
        FormBorderStyle = FormBorderStyle.None;
        StartPosition = FormStartPosition.Manual;
        BackColor = Color.Black;
        TopMost = true;
        ShowInTaskbar = false;
        KeyPreview = true;
        DoubleBuffered = true;
        SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint |
                 ControlStyles.OptimizedDoubleBuffer | ControlStyles.Opaque, true);
        try { Bounds = Screen.PrimaryScreen.Bounds; } catch { }
        scan = MakeScan();
        noiseA = MakeNoise(30);
        noiseB = MakeNoise(14);
        tick = new System.Windows.Forms.Timer();
        tick.Interval = 15;
        tick.Tick += delegate { OnTick(); };
    }

    protected override void OnShown(EventArgs e)
    {
        base.OnShown(e);
        sw.Start();
        if (FreezeMs < 0) tick.Start();
    }

    protected override void OnMouseDown(MouseEventArgs e) { SkipAnim = true; base.OnMouseDown(e); }
    protected override void OnKeyDown(KeyEventArgs e) { SkipAnim = true; base.OnKeyDown(e); }

    public void BeginFade()
    {
        if (fading) return;
        fading = true;
        fadeSw.Start();
    }

    private void OnTick()
    {
        if (fading)
        {
            double k = fadeSw.Elapsed.TotalMilliseconds / FadeMs;
            if (k >= 1)
            {
                try { Opacity = 0; } catch { }
                try { tick.Stop(); } catch { }
                Close();
                return;
            }
            // 先稳后散：幂函数让前 40% 几乎看不出变化，最后一下化开
            double a = 1.0 - Math.Pow(k, 1.45);
            try { Opacity = a < 0.02 ? 0 : a; } catch { }
        }
        else
        {
            if (sw.ElapsedMilliseconds >= HoldMs) animDone = true;
            // 界面准备好才化开；兜底 25 秒，别让人卡在开场里
            if ((animDone && revealRequested) || sw.ElapsedMilliseconds > 25000) BeginFade();
        }
        try { Invalidate(); } catch { }
    }

    private static Bitmap MakeScan()
    {
        Bitmap b = new Bitmap(4, 4, System.Drawing.Imaging.PixelFormat.Format32bppPArgb);
        using (Graphics g = Graphics.FromImage(b))
        {
            g.Clear(Color.Transparent);
            using (SolidBrush sb = new SolidBrush(Color.FromArgb(20, 0, 0, 0)))
                g.FillRectangle(sb, 0, 0, 4, 1);
            using (SolidBrush sb2 = new SolidBrush(Color.FromArgb(9, 0, 0, 0)))
                g.FillRectangle(sb2, 0, 2, 4, 1);
        }
        return b;
    }

    private static Bitmap MakeNoise(int alpha)
    {
        int n = 220;
        Bitmap b = new Bitmap(n, n, System.Drawing.Imaging.PixelFormat.Format32bppPArgb);
        Random r = new Random(20261208);
        for (int y = 0; y < n; y++)
            for (int x = 0; x < n; x++)
            {
                if (r.Next(100) < 22)
                    b.SetPixel(x, y, Color.FromArgb(r.Next(alpha), 255, 255, 255));
            }
        return b;
    }

    private static float Clamp01(double v) { return (float)(v < 0 ? 0 : (v > 1 ? 1 : v)); }
    private static float EaseOut(float p) { return 1f - (float)Math.Pow(1f - p, 3.0); }

    // 把「Z」做成路径：先取字体轮廓，再压扁一点、右倾，最后居中到画面
    private void BuildZ(float logoH, float cx, float cy)
    {
        FontFamily fam = null;
        try { fam = new FontFamily(ZzzFont.Display); } catch { }
        if (fam == null)
        {
            try { fam = new FontFamily("Arial"); } catch { fam = FontFamily.GenericSansSerif; }
        }
        GraphicsPath raw = new GraphicsPath();
        int style = fam.IsStyleAvailable(FontStyle.Regular) ? (int)FontStyle.Regular : (int)FontStyle.Bold;
        try { raw.AddString("Z", fam, style, 400f, new PointF(0, 0), StringFormat.GenericTypographic); }
        catch
        {
            fam = FontFamily.GenericSansSerif;
            raw.AddString("Z", fam, (int)FontStyle.Bold, 400f, new PointF(0, 0), StringFormat.GenericTypographic);
        }
        RectangleF b = raw.GetBounds();
        Matrix m = new Matrix();
        m.Translate(-b.X, -b.Y, MatrixOrder.Append);
        float k = logoH / Math.Max(1f, b.Height);
        m.Scale(k * 1.02f, k, MatrixOrder.Append);
        m.Shear(-0.15f, 0f, MatrixOrder.Append);     // 上沿向右压：游戏 logo 那股冲劲
        raw.Transform(m);
        RectangleF b2 = raw.GetBounds();
        Matrix mv = new Matrix();
        mv.Translate(cx - (b2.X + b2.Width / 2f), cy - (b2.Y + b2.Height / 2f), MatrixOrder.Append);
        raw.Transform(mv);
        if (zPath != null) zPath.Dispose();
        zPath = raw;
        zPathH = logoH;
    }

    // 逐字排开（游戏标题那种拉开字距的效果）
    private static void DrawTracked(Graphics g, string s, Font f, float cx, float y, Color c, float tracking)
    {
        float total = 0;
        float[] ws = new float[s.Length];
        for (int i = 0; i < s.Length; i++)
        {
            ws[i] = g.MeasureString(s.Substring(i, 1), f, PointF.Empty, StringFormat.GenericTypographic).Width;
            total += ws[i] + tracking;
        }
        total -= tracking;
        float x = cx - total / 2f;
        using (SolidBrush br = new SolidBrush(c))
        {
            for (int i = 0; i < s.Length; i++)
            {
                g.DrawString(s.Substring(i, 1), f, br, x, y, StringFormat.GenericTypographic);
                x += ws[i] + tracking;
            }
        }
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        Graphics g = e.Graphics;
        int W = ClientSize.Width, H = ClientSize.Height;
        if (W < 200 || H < 200) return;
        g.SmoothingMode = SmoothingMode.AntiAlias;
        g.TextRenderingHint = System.Drawing.Text.TextRenderingHint.AntiAliasGridFit;
        g.Clear(Color.Black);

        double t = FreezeMs >= 0 ? FreezeMs : sw.Elapsed.TotalMilliseconds;
        if (SkipAnim && FreezeMs < 0) t = HoldMs;   // 点一下直接跳到落定画面，但不催界面
        float cx = W * 0.5f, cy = H * 0.5f;

        // ---- 底光：正中一小团暖色，四周沉黑 ----
        using (GraphicsPath vp = new GraphicsPath())
        {
            vp.AddEllipse(cx - W * 0.46f, cy - H * 0.60f, W * 0.92f, H * 1.20f);
            using (PathGradientBrush pg = new PathGradientBrush(vp))
            {
                pg.CenterColor = Color.FromArgb(24, 21, 9);
                pg.SurroundColors = new Color[] { Color.FromArgb(0, 0, 0) };
                g.FillPath(pg, vp);
            }
        }

        // ---- 开局那点 CRT 味儿：噪点 + 滚动亮带 ----
        if (t < 520)
        {
            Bitmap nz = t < 260 ? noiseA : noiseB;
            using (TextureBrush tb = new TextureBrush(nz, WrapMode.Tile))
            {
                tb.TranslateTransform((float)(t * 1.7 % 100), (float)(t * 3.1 % 100));
                g.FillRectangle(tb, 0, 0, W, H);
            }
            float rollY = (float)(t / 520.0 * H * 1.35 - H * 0.15);
            // 两段渐变拼成一条亮带，两端都收到 0，不然上下会留一道硬边
            using (LinearGradientBrush rb = new LinearGradientBrush(
                       new Rectangle(0, (int)rollY - 70, W, 70),
                       Color.FromArgb(0, 255, 255, 255), Color.FromArgb(9, 255, 255, 255), LinearGradientMode.Vertical))
                g.FillRectangle(rb, 0, rollY - 70, W, 70);
            using (LinearGradientBrush rb2 = new LinearGradientBrush(
                       new Rectangle(0, (int)rollY, W, 70),
                       Color.FromArgb(9, 255, 255, 255), Color.FromArgb(0, 255, 255, 255), LinearGradientMode.Vertical))
                g.FillRectangle(rb2, 0, rollY, W, 70);
        }

        float scaleBase = H * 0.46f;
        float zcy = cy - H * 0.045f;
        if (zPath == null || Math.Abs(zPathH - scaleBase) > 0.5f) BuildZ(scaleBase, cx, zcy);
        float logoH = zPathH;

        float rpRaw = Clamp01((t - 200) / 620.0); float rp = rpRaw * rpRaw * (3f - 2f * rpRaw);   // smoothstep：两头软、中间匀速推
        float zoom = 1f + 0.026f * Clamp01((t - 900) / 1050.0);
        bool glitch = (t > 610 && t < 665) || (t > 700 && t < 750) || (t > 790 && t < 815 && ((int)(t / 30) % 2 == 0));

        GraphicsState gsLogo = g.Save();
        g.TranslateTransform(cx, cy, MatrixOrder.Append);
        g.ScaleTransform(zoom, zoom, MatrixOrder.Append);
        g.TranslateTransform(-cx, -cy, MatrixOrder.Append);

        RectangleF zb = zPath.GetBounds();
        bool wiping = rp < 1f;
        float edge = 0f;
        if (wiping)
        {
            edge = 0.255f * W + rp * 0.45f * W;
            using (GraphicsPath mask = new GraphicsPath())
            {
                mask.AddPolygon(new PointF[] {
                    new PointF(-W, -H),
                    new PointF(edge, -H),
                    new PointF(edge - H * 0.055f, H * 2f),
                    new PointF(-W, H * 2f) });
                g.SetClip(mask, CombineMode.Intersect);
            }
        }

        // 偏色重影：故障那几帧，左右各蹭一点青/黄
        if (glitch)
        {
            using (SolidBrush c1 = new SolidBrush(Color.FromArgb(95, 235, 238, 245)))
            using (SolidBrush c2 = new SolidBrush(Color.FromArgb(110, 243, 227, 0)))
            {
                GraphicsState st = g.Save();
                g.TranslateTransform(-logoH * 0.022f, 0);
                g.FillPath(c1, zPath);
                g.Restore(st);
                st = g.Save();
                g.TranslateTransform(logoH * 0.022f, 0);
                g.FillPath(c2, zPath);
                g.Restore(st);
            }
        }

        // 黄色错版重影（右下偏移），画面里最抓眼的那一笔
        using (GraphicsPath echo = (GraphicsPath)zPath.Clone())
        {
            using (Matrix em = new Matrix())
            {
                em.Translate(logoH * 0.032f, logoH * 0.028f, MatrixOrder.Append);
                echo.Transform(em);
            }
            using (SolidBrush eb = new SolidBrush(Color.FromArgb(238, 243, 227, 0))) g.FillPath(eb, echo);
        }

        // 主体
        using (LinearGradientBrush lb = new LinearGradientBrush(
                   new RectangleF(zb.X, zb.Y - 2, Math.Max(4f, zb.Width), Math.Max(4f, zb.Height + 4)),
                   Color.FromArgb(255, 255, 255), Color.FromArgb(228, 222, 192), LinearGradientMode.Vertical))
            g.FillPath(lb, zPath);
        using (Pen op = new Pen(Color.FromArgb(10, 10, 12), Math.Max(2f, logoH * 0.010f)))
            g.DrawPath(op, zPath);

        if (wiping)
        {
            // 擦出边缘一记亮线，让"推过去"这个动作看得见（先解掉遮罩，否则线也被自己裁掉一半）
            g.ResetClip();
            float la = Math.Min(1f, rp * 4f);          // 起手时先让线淡进来，别凭空戳一根
            using (Pen yp = new Pen(Color.FromArgb((int)(150 * la), 243, 227, 0), 7f))
                g.DrawLine(yp, edge + 3, cy - logoH * 0.95f, edge - logoH * 0.055f + 3, cy + logoH * 0.95f);
            using (Pen ep = new Pen(Color.FromArgb((int)(220 * la), 255, 255, 255), 2.2f))
                g.DrawLine(ep, edge, cy - logoH * 0.95f, edge - logoH * 0.055f, cy + logoH * 0.95f);
        }

        // ---- 标题 ----
        float sp = Clamp01((t - 860) / 420.0);
        if (sp > 0)
        {
            Font fTitle = ZzzFont.Get(Math.Max(14f, H * 0.036f), true);
            Font fMicro = ZzzFont.Get(Math.Max(8f, H * 0.0120f), true);
            float ty = cy + H * 0.30f;
            float ruleW = W * 0.26f * sp;
            using (SolidBrush yb = new SolidBrush(Color.FromArgb((int)(230 * sp), 243, 227, 0)))
                g.FillRectangle(yb, cx - ruleW / 2f, ty - H * 0.055f, ruleW, Math.Max(3f, H * 0.0032f));
            DrawTracked(g, "绝区零 MOD 管理器", fTitle, cx, ty, Color.FromArgb((int)(255 * sp), 255, 255, 255), H * 0.010f);
            DrawTracked(g, "ZENLESS ZONE ZERO  ·  MOD MANAGER", fMicro, cx, ty + H * 0.078f,
                Color.FromArgb((int)(120 * sp), 200, 200, 205), H * 0.0042f);
            DrawTracked(g, "ZENLESS  ·  ZONE  ·  ZERO", fMicro, cx, zcy - logoH * 0.70f,
                Color.FromArgb((int)(70 * sp), 190, 190, 196), H * 0.0055f);
            fTitle.Dispose();
            fMicro.Dispose();
        }
        g.Restore(gsLogo);

        // ---- 扫描线压在最上层，整幅画面才像一块屏 ----
        using (TextureBrush tb = new TextureBrush(scan, WrapMode.Tile)) g.FillRectangle(tb, 0, 0, W, H);

        if (FreezeMs < 0)
        {
            Font fHint = ZzzFont.Get(Math.Max(8f, H * 0.012f), false);
            using (SolidBrush hb = new SolidBrush(Color.FromArgb(t < 700 ? 0 : 70, 255, 255, 255)))
                g.DrawString("单击跳过", fHint, hb, W - H * 0.012f * 6f - 24, H - H * 0.05f);

            // 动画放完但界面还在准备时，别让画面死在这里：给一行"正在载入"
            if (!revealRequested && t >= HoldMs)
            {
                Font fLoad = ZzzFont.Get(Math.Max(9f, H * 0.0125f), false);
                int dots = (int)(t / 320.0) % 4;
                string s = "正在载入 Mod 列表" + new string('.', dots);
                using (SolidBrush lb = new SolidBrush(Color.FromArgb(95, 190, 192, 198)))
                    g.DrawString(s, fLoad, lb, cx - g.MeasureString(s, fLoad).Width / 2f, zcy - logoH * 0.70f + H * 0.048f);
                fLoad.Dispose();
            }
            fHint.Dispose();
        }
    }
}


// ---------------------------------------------------------------------------
// 开场（视频版）：把包里的开场视频用 ffmpeg 解成裸帧，画在一块"和主窗口一样大"的
// 无边框窗体上——不是全屏，就盖住窗口那一块；没有任何按钮/提示/点击跳过，
// 播完自己淡出，露出下面已经画好的界面。跟 ZzzIntro 一样跑独立线程
// ---------------------------------------------------------------------------
public class ZzzVideoIntro : Form
{
    private static ZzzVideoIntro current;
    private static volatile bool revealRequested;
    private static volatile bool closed;
    private static string ffExe;
    private static string videoPath;
    private static Rectangle target = Rectangle.Empty;
    private static bool targetSet;

    private readonly string video;
    private readonly Bitmap frame;
    private readonly int vw;
    private readonly int vh;
    private readonly object sync = new object();
    private byte[] front;
    private byte[] back;
    private int frameSeq;
    private int shownSeq;
    private volatile bool eos;
    private bool fading;
    private long eosAt;
    private System.Diagnostics.Process ff;
    private System.Windows.Forms.Timer tick;
    private readonly System.Diagnostics.Stopwatch life = System.Diagnostics.Stopwatch.StartNew();
    private readonly System.Diagnostics.Stopwatch fadeSw = new System.Diagnostics.Stopwatch();

    public static void SetVideo(string ffmpegExe, string path)
    {
        ffExe = ffmpegExe;
        videoPath = path;
    }

    // 主窗体算好几何后报过来：开场就盖这一块
    public static void SetTarget(Rectangle r)
    {
        if (r.Width < 200 || r.Height < 120) return;
        target = r;
        targetSet = true;
    }

    public static void StartThread()
    {
        if (current != null || string.IsNullOrEmpty(videoPath)) return;
        System.Threading.Thread th = new System.Threading.Thread(delegate()
        {
            try
            {
                System.Diagnostics.Stopwatch w = System.Diagnostics.Stopwatch.StartNew();
                while (!targetSet && w.ElapsedMilliseconds < 4000) System.Threading.Thread.Sleep(10);
                Rectangle r = targetSet ? target : new Rectangle(0, 0, 1280, 720);
                current = new ZzzVideoIntro(videoPath, r);
                Application.Run(current);
            }
            catch { }
            finally { closed = true; }
        });
        th.IsBackground = true;
        try { th.SetApartmentState(System.Threading.ApartmentState.STA); } catch { }
        th.Start();
    }

    // 界面已经画好，可以掀幕布了（视频没播完时它会把最后一帧留住，播完再淡）
    public static void Reveal() { revealRequested = true; }

    public static bool WaitClosed(int ms)
    {
        System.Diagnostics.Stopwatch w = System.Diagnostics.Stopwatch.StartNew();
        while (!closed && w.ElapsedMilliseconds < ms) System.Threading.Thread.Sleep(20);
        return closed;
    }

    public ZzzVideoIntro(string path, Rectangle r)
    {
        video = path;
        FormBorderStyle = FormBorderStyle.None;
        StartPosition = FormStartPosition.Manual;
        Bounds = r;
        BackColor = Color.Black;
        TopMost = true;
        ShowInTaskbar = false;
        DoubleBuffered = true;
        SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint |
                 ControlStyles.OptimizedDoubleBuffer | ControlStyles.Opaque, true);
        vw = Math.Max(64, ClientSize.Width);
        vh = Math.Max(64, ClientSize.Height);
        frame = new Bitmap(vw, vh, System.Drawing.Imaging.PixelFormat.Format32bppPArgb);
        front = new byte[vw * vh * 4];
        back = new byte[vw * vh * 4];
        tick = new System.Windows.Forms.Timer();
        tick.Interval = 15;
        tick.Tick += delegate { OnTick(); };
    }

    protected override void OnShown(EventArgs e)
    {
        base.OnShown(e);
        life.Restart();
        try { StartDecode(); } catch { }
        tick.Start();
        Invalidate();
    }

    private static string Quote(string p) { return "\"" + p + "\""; }

    // 片子自带黑边（这条开场是戏院比例塞进 16:9 的，上下各一条黑带）：
    // 抽几帧缩到 192x108 量一下——黑带那一行整行都是纯黑（连高光都没有），
    // 取每帧上下的黑带高度做中位数，交给 crop 去掉，窗口里就是满幅画面
    private bool DetectBars(out double topFrac, out double heightFrac)
    {
        topFrac = 0;
        heightFrac = 1;
        try
        {
            if (string.IsNullOrEmpty(ffExe) || !System.IO.File.Exists(ffExe)) return false;
            System.Diagnostics.ProcessStartInfo psi = new System.Diagnostics.ProcessStartInfo();
            psi.FileName = ffExe;
            psi.Arguments = "-hide_banner -loglevel error -ss 0.5 -i " + Quote(video) +
                " -vf fps=1,scale=192:108 -frames:v 7 -pix_fmt gray -f rawvideo -";
            psi.UseShellExecute = false;
            psi.CreateNoWindow = true;
            psi.RedirectStandardOutput = true;
            psi.RedirectStandardError = true;
            using (System.Diagnostics.Process p = System.Diagnostics.Process.Start(psi))
            {
                if (p == null) return false;
                byte[] all = ReadAll(p.StandardOutput.BaseStream);
                try { p.WaitForExit(3000); } catch { }
                const int CW = 192, CH = 108;
                int fsz = CW * CH;
                int frames = all.Length / fsz;
                if (frames < 2) return false;
                System.Collections.Generic.List<int> tops = new System.Collections.Generic.List<int>();
                System.Collections.Generic.List<int> bots = new System.Collections.Generic.List<int>();
                for (int f = 0; f < frames; f++)
                {
                    int baseIdx = f * fsz;
                    int top = 0, bot = 0;
                    while (top < CH && RowMax(all, baseIdx, top, CW) <= 14) top++;
                    while (bot < CH && RowMax(all, baseIdx, CH - 1 - bot, CW) <= 14) bot++;
                    if (top >= CH) continue;                 // 整帧黑（淡入淡出），不算
                    tops.Add(top);
                    bots.Add(bot);
                }
                if (tops.Count < 2) return false;
                tops.Sort(); bots.Sort();
                int topMed = tops[tops.Count / 2];
                int botMed = bots[bots.Count / 2];
                if (topMed + botMed < 6) return false;       // 没黑边（或只有一两个像素的暗边）
                topFrac = (double)topMed / CH;
                heightFrac = (double)(CH - topMed - botMed) / CH;
                return topFrac > 0.01 && heightFrac > 0.2 && heightFrac < 0.99;
            }
        }
        catch { return false; }
    }

    private static int RowMax(byte[] buf, int baseIdx, int y, int cw)
    {
        int off = baseIdx + y * cw;
        int m = 0;
        for (int x = 0; x < cw; x++)
        {
            int v = buf[off + x];
            if (v > m) m = v;
        }
        return m;
    }

    private static byte[] ReadAll(System.IO.Stream s)
    {
        System.IO.MemoryStream ms = new System.IO.MemoryStream();
        byte[] buf = new byte[65536];
        while (true)
        {
            int n = 0;
            try { n = s.Read(buf, 0, buf.Length); } catch { n = 0; }
            if (n <= 0) break;
            ms.Write(buf, 0, n);
        }
        return ms.ToArray();
    }

    private void StartDecode()
    {
        if (string.IsNullOrEmpty(ffExe) || !System.IO.File.Exists(ffExe)) return;
        // 原比例整幅放进窗口（contain），上下留黑 —— 不再放大裁切。
        // 之前那版为了"铺满"把画面放大了 1.3 倍，片头的 Z 就被顶到满窗、糊得压人
        string vf = "fps=30,scale=" + vw + ":" + vh + ":force_original_aspect_ratio=decrease," +
                    "pad=" + vw + ":" + vh + ":(ow-iw)/2:(oh-ih)/2:black,setsar=1";
        System.Diagnostics.ProcessStartInfo psi = new System.Diagnostics.ProcessStartInfo();
        psi.FileName = ffExe;
        psi.Arguments = "-hide_banner -loglevel error -i " + Quote(video) +
            " -an -vf " + vf + " -pix_fmt bgra -f rawvideo -";
        psi.UseShellExecute = false;
        psi.CreateNoWindow = true;
        psi.RedirectStandardOutput = true;
        psi.RedirectStandardError = true;
        ff = System.Diagnostics.Process.Start(psi);
        if (ff == null) return;
        System.IO.Stream s = ff.StandardOutput.BaseStream;
        System.Threading.Thread th = new System.Threading.Thread(delegate() { ReadLoop(s); });
        th.IsBackground = true;
        th.Start();
    }

    // 读满一帧才换手：读取线程永远写 back，换到 front 才给界面画。
    // ffmpeg 解 1080p 远比实时快（6 秒的片子 1 秒就解完），所以这里按 30fps 自己配速，
    // 否则画面会几倍速冲过去
    private void ReadLoop(System.IO.Stream s)
    {
        int need = vw * vh * 4;
        System.Diagnostics.Stopwatch clock = System.Diagnostics.Stopwatch.StartNew();
        int idx = 0;
        while (true)
        {
            int got = 0;
            while (got < need)
            {
                int n = 0;
                try { n = s.Read(back, got, need - got); } catch { n = -1; }
                if (n <= 0) { eos = true; return; }
                got += n;
            }
            long due = (long)(idx * (1000.0 / 30.0));
            long now = clock.ElapsedMilliseconds;
            if (due > now)
            {
                int wait = (int)Math.Min(120, due - now);
                if (wait > 0) System.Threading.Thread.Sleep(wait);
            }
            lock (sync)
            {
                byte[] t = front; front = back; back = t;
                frameSeq++;
            }
            idx++;
        }
    }

    private void CopyFrame()
    {
        lock (sync)
        {
            Rectangle rect = new Rectangle(0, 0, vw, vh);
            System.Drawing.Imaging.BitmapData d = frame.LockBits(rect, System.Drawing.Imaging.ImageLockMode.WriteOnly,
                System.Drawing.Imaging.PixelFormat.Format32bppPArgb);
            try { Marshal.Copy(front, 0, d.Scan0, front.Length); }
            finally { frame.UnlockBits(d); }
        }
    }

    private void BeginFade()
    {
        if (fading) return;
        fading = true;
        fadeSw.Start();
    }

    private void OnTick()
    {
        if (fading)
        {
            double k = fadeSw.Elapsed.TotalMilliseconds / 420.0;
            if (k >= 1)
            {
                try { Opacity = 0; } catch { }
                try { tick.Stop(); } catch { }
                Close();
                return;
            }
            double a = 1.0 - k * k * (3.0 - 2.0 * k);    // smoothstep：两头软，中间推得快
            try { Opacity = a < 0.02 ? 0 : a; } catch { }
            return;
        }
        if (frameSeq != shownSeq)
        {
            try { CopyFrame(); } catch { }
            shownSeq = frameSeq;
            Invalidate();
        }
        long now = life.ElapsedMilliseconds;
        if (eos && eosAt == 0) eosAt = now;
        // 播完 + 界面就绪才淡出；界面还没好就把最后一帧留住
        if (eos && (revealRequested || now - eosAt > 3500)) BeginFade();
        if (now > 28000) BeginFade();                 // 兜底，别把界面挡死
        if (now > 5000 && frameSeq == 0) BeginFade(); // 解不出帧（编码不支持）：直接放界面出来
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        if (frameSeq == 0) { e.Graphics.Clear(Color.Black); return; }
        e.Graphics.InterpolationMode = InterpolationMode.Bilinear;
        e.Graphics.DrawImage(frame, new Rectangle(0, 0, ClientSize.Width, ClientSize.Height));
    }

    protected override void OnFormClosed(FormClosedEventArgs e)
    {
        try { tick.Stop(); } catch { }
        try { if (ff != null && !ff.HasExited) ff.Kill(); } catch { }
        try { ff.Dispose(); } catch { }
        base.OnFormClosed(e);
    }
}

// ---------------------------------------------------------------------------
// 实时背景：不靠"隐身抓屏"，而是每帧直接 StretchBlt 屏幕的一块（窗口已被
// WDA_EXCLUDEFROMCAPTURE 排除，抓到的永远是身后的真实画面）。
// 流程：抓→缩到 1/4（HALFTONE 自带低通）→ 小图上 box blur + 调色 LUT → 放大回窗口尺寸。
// 单帧约 30~40ms（1900x1040 窗口），10fps 约占一个核的 3~4 成，空闲时靠签名比对直接跳过。
public static class ZzzLiveBg
{
    [DllImport("user32.dll")] static extern IntPtr GetDC(IntPtr hWnd);
    [DllImport("user32.dll")] static extern int ReleaseDC(IntPtr hWnd, IntPtr hDC);
    [DllImport("gdi32.dll")] static extern int SetStretchBltMode(IntPtr hdc, int mode);
    [DllImport("gdi32.dll")] static extern bool StretchBlt(IntPtr hdcDest, int xDest, int yDest, int wDest, int hDest,
        IntPtr hdcSrc, int xSrc, int ySrc, int wSrc, int hSrc, int rop);

    const int HALFTONE = 4;
    const int SRCCOPY = 0x00CC0020;

    static Bitmap _small;
    static Bitmap _tint;
    static Bitmap _fullA, _fullB, _glassA, _glassB;
    static bool _useB;
    static IntPtr _screen;

    public static Bitmap Small { get { return _small; } }

    // 抓屏幕 (sx,sy,w,h) 这块，缩到 scale 倍并做 radius 半径的模糊；返回小图（未调色）
    public static Bitmap Grab(int sx, int sy, int w, int h, double scale, int radius)
    {
        if (w < 16 || h < 16) return null;
        if (scale <= 0.05 || scale > 1.0) scale = 0.25;
        int sw = Math.Max(24, (int)(w * scale));
        int sh = Math.Max(24, (int)(h * scale));
        if (_small == null || _small.Width != sw || _small.Height != sh)
        {
            _small = new Bitmap(sw, sh, System.Drawing.Imaging.PixelFormat.Format32bppRgb);
        }
        if (_screen == IntPtr.Zero) _screen = GetDC(IntPtr.Zero);
        bool ok = false;
        using (Graphics g = Graphics.FromImage(_small))
        {
            IntPtr dc = g.GetHdc();
            try
            {
                SetStretchBltMode(dc, HALFTONE);
                ok = StretchBlt(dc, 0, 0, sw, sh, _screen, sx, sy, w, h, SRCCOPY);
            }
            finally { g.ReleaseHdc(dc); }
        }
        if (!ok) return null;
        if (radius > 0) { BoxBlur(_small, radius); BoxBlur(_small, radius); }
        return _small;
    }

    public static int MeanLuma(Bitmap src)
    {
        if (src == null || src.Width < 4) return 128;
        int w = src.Width, h = src.Height;
        long sum = 0, n = 0;
        var rect = new Rectangle(0, 0, w, h);
        var d = src.LockBits(rect, System.Drawing.Imaging.ImageLockMode.ReadOnly, System.Drawing.Imaging.PixelFormat.Format32bppRgb);
        try
        {
            int stride = d.Stride;
            byte[] buf = new byte[stride * h];
            Marshal.Copy(d.Scan0, buf, 0, buf.Length);
            for (int y = 0; y < h; y += 3)
            {
                int row = y * stride;
                for (int x = 0; x < w; x += 3)
                {
                    int i = row + x * 4;
                    sum += (buf[i] + buf[i + 1] + buf[i + 2]) / 3; n++;
                }
            }
        }
        finally { src.UnlockBits(d); }
        return n == 0 ? 128 : (int)(sum / n);
    }

    // 背景到底变了没有：没变就别重画整个界面（空闲时 CPU 直接归零）
    public static long Signature(Bitmap src)
    {
        if (src == null) return 0;
        int w = src.Width, h = src.Height;
        long sig = 17;
        var rect = new Rectangle(0, 0, w, h);
        var d = src.LockBits(rect, System.Drawing.Imaging.ImageLockMode.ReadOnly, System.Drawing.Imaging.PixelFormat.Format32bppRgb);
        try
        {
            int stride = d.Stride;
            byte[] buf = new byte[stride * h];
            Marshal.Copy(d.Scan0, buf, 0, buf.Length);
            for (int y = 0; y < h; y += 5)
            {
                int row = y * stride;
                for (int x = 0; x < w; x += 5)
                {
                    int i = row + x * 4;
                    sig = (sig * 31 + buf[i] + (buf[i + 1] << 3) + (buf[i + 2] << 6)) & 0x3FFFFFFFFFFFFFFF;
                }
            }
        }
        finally { src.UnlockBits(d); }
        return sig;
    }

    // 在小图上压暗 + 提亮（LUT 一次扫完，小图 13 万像素不到 1ms）
    public static void Apply(int darkAlpha, double gain, int add)
    {
        if (_small == null) return;
        if (darkAlpha < 0) darkAlpha = 0;
        if (darkAlpha > 255) darkAlpha = 255;
        double mul = (1.0 - darkAlpha / 255.0) * gain;
        byte[] lut = new byte[256];
        for (int i = 0; i < 256; i++)
        {
            int v = (int)Math.Round(i * mul) + add;
            lut[i] = (byte)(v < 0 ? 0 : (v > 255 ? 255 : v));
        }
        ApplyLut(_small, lut);
    }

    // 放大回窗口尺寸（双缓冲交替，避免正在重绘的控件被抽掉底图）
    public static Bitmap Upscale(int w, int h)
    {
        if (_small == null || w < 16 || h < 16) return null;
        Bitmap dst = _useB ? _fullB : _fullA;
        if (dst == null || dst.Width != w || dst.Height != h) dst = new Bitmap(w, h, System.Drawing.Imaging.PixelFormat.Format32bppRgb);
        if (!Copy(dst, _small)) return null;
        if (_useB) _fullB = dst; else _fullA = dst;
        _useB = !_useB;
        return dst;
    }

    // 玻璃底图：把亮度压进 [lo,hi] 窄带，所有玻璃面板贴同一张，像素级一致无接缝
    public static Bitmap Tinted(int lo, int hi, double gamma, int w, int h)
    {
        if (_small == null || w < 16 || h < 16) return null;
        if (_tint == null || _tint.Width != _small.Width || _tint.Height != _small.Height)
            _tint = new Bitmap(_small.Width, _small.Height, System.Drawing.Imaging.PixelFormat.Format32bppRgb);
        using (Graphics g = Graphics.FromImage(_tint))
            g.DrawImageUnscaled(_small, 0, 0);
        byte[] lut = new byte[256];
        for (int i = 0; i < 256; i++)
        {
            double v = Math.Pow(i / 255.0, gamma);
            int o = (int)Math.Round(lo + v * (hi - lo));
            lut[i] = (byte)(o < 0 ? 0 : (o > 255 ? 255 : o));
        }
        ApplyLut(_tint, lut);
        Bitmap dst = _useB ? _glassB : _glassA;
        if (dst == null || dst.Width != w || dst.Height != h) dst = new Bitmap(w, h, System.Drawing.Imaging.PixelFormat.Format32bppRgb);
        if (!Copy(dst, _tint)) return null;
        if (_useB) _glassB = dst; else _glassA = dst;
        return dst;
    }

    static bool Copy(Bitmap dst, Bitmap src)
    {
        bool ok = false;
        using (Graphics gd = Graphics.FromImage(dst))
        {
            IntPtr ddc = gd.GetHdc();
            using (Graphics gs = Graphics.FromImage(src))
            {
                IntPtr sdc = gs.GetHdc();
                try
                {
                    SetStretchBltMode(ddc, HALFTONE);
                    ok = StretchBlt(ddc, 0, 0, dst.Width, dst.Height, sdc, 0, 0, src.Width, src.Height, SRCCOPY);
                }
                finally { gs.ReleaseHdc(sdc); }
            }
            gd.ReleaseHdc(ddc);
        }
        return ok;
    }

    static void ApplyLut(Bitmap bmp, byte[] lut)
    {
        int w = bmp.Width, h = bmp.Height;
        var rect = new Rectangle(0, 0, w, h);
        var d = bmp.LockBits(rect, System.Drawing.Imaging.ImageLockMode.ReadWrite, System.Drawing.Imaging.PixelFormat.Format32bppRgb);
        try
        {
            int stride = d.Stride;
            byte[] buf = new byte[stride * h];
            Marshal.Copy(d.Scan0, buf, 0, buf.Length);
            for (int i = 0; i < buf.Length; i += 4)
            {
                buf[i] = lut[buf[i]];
                buf[i + 1] = lut[buf[i + 1]];
                buf[i + 2] = lut[buf[i + 2]];
            }
            Marshal.Copy(buf, 0, d.Scan0, buf.Length);
        }
        finally { bmp.UnlockBits(d); }
    }

    static void BoxBlur(Bitmap bmp, int radius)
    {
        int w = bmp.Width, h = bmp.Height;
        if (radius < 1) return;
        var rect = new Rectangle(0, 0, w, h);
        var d = bmp.LockBits(rect, System.Drawing.Imaging.ImageLockMode.ReadWrite, System.Drawing.Imaging.PixelFormat.Format32bppRgb);
        try
        {
            int stride = d.Stride;
            byte[] buf = new byte[stride * h];
            byte[] tmp = new byte[stride * h];
            Marshal.Copy(d.Scan0, buf, 0, buf.Length);
            int win = radius * 2 + 1;
            for (int y = 0; y < h; y++)
            {
                int row = y * stride;
                for (int c = 0; c < 3; c++)
                {
                    int sum = 0;
                    for (int x = -radius; x <= radius; x++)
                    {
                        int xx = x < 0 ? 0 : (x >= w ? w - 1 : x);
                        sum += buf[row + xx * 4 + c];
                    }
                    for (int x = 0; x < w; x++)
                    {
                        tmp[row + x * 4 + c] = (byte)(sum / win);
                        int xa = x + radius + 1; if (xa >= w) xa = w - 1;
                        int xr = x - radius; if (xr < 0) xr = 0;
                        sum += buf[row + xa * 4 + c] - buf[row + xr * 4 + c];
                    }
                }
            }
            for (int x = 0; x < w; x++)
            {
                int col = x * 4;
                for (int c = 0; c < 3; c++)
                {
                    int sum = 0;
                    for (int y = -radius; y <= radius; y++)
                    {
                        int yy = y < 0 ? 0 : (y >= h ? h - 1 : y);
                        sum += tmp[yy * stride + col + c];
                    }
                    for (int y = 0; y < h; y++)
                    {
                        buf[y * stride + col + c] = (byte)(sum / win);
                        int ya = y + radius + 1; if (ya >= h) ya = h - 1;
                        int yr = y - radius; if (yr < 0) yr = 0;
                        sum += tmp[ya * stride + col + c] - tmp[yr * stride + col + c];
                    }
                }
            }
            Marshal.Copy(buf, 0, d.Scan0, buf.Length);
        }
        finally { bmp.UnlockBits(d); }
    }
}
// 圆角图片框：卡片预览图用。方角图片压在圆角卡片上会在四个角露出硬边，
// 这里统一按圆角裁切 + 居中等比缩放（等效 PictureBox Zoom）。
public class ZzzImageBox : Control
{
    private Image img;
    public int Radius = 10;
    public Color SurfaceColor = Color.FromArgb(16, 16, 19);

    public Image Image
    {
        get { return img; }
        set { if (!object.ReferenceEquals(img, value)) { img = value; Invalidate(); } }
    }

    public ZzzImageBox()
    {
        SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint |
                 ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw, true);
        BackColor = SurfaceColor;
    }

    protected override void OnPaintBackground(PaintEventArgs e) { }

    protected override void OnPaint(PaintEventArgs e)
    {
        Graphics g = e.Graphics;
        g.SmoothingMode = SmoothingMode.AntiAlias;
        g.PixelOffsetMode = PixelOffsetMode.HighQuality;
        if (Width < 4 || Height < 4) return;
        Rectangle r = new Rectangle(0, 0, Width - 1, Height - 1);
        Rectangle edge = new Rectangle(1, 1, Width - 3, Height - 3);
        using (GraphicsPath path = ZzzButton.RoundRect(r, Radius))
        {
            using (SolidBrush b = new SolidBrush(SurfaceColor)) g.FillPath(b, path);
            if (img != null)
            {
                Region old = g.Clip;
                g.SetClip(path, CombineMode.Intersect);
                try
                {
                    // cover 裁切：按长边铺满预览框，多出来的部分裁掉。
                    // 用 contain 会在这类非 1.8:1 的封面上留两条黑边，看着就像被切掉了
                    double s = Math.Max((double)Width / img.Width, (double)Height / img.Height);
                    int w = Math.Max(1, (int)Math.Round(img.Width * s));
                    int h = Math.Max(1, (int)Math.Round(img.Height * s));
                    int x = (Width - w) / 2, y = (Height - h) / 2;
                    g.InterpolationMode = InterpolationMode.HighQualityBilinear;
                    g.PixelOffsetMode = PixelOffsetMode.Half;
                    g.DrawImage(img, new Rectangle(x, y, w, h));

                    // 底部压一层极淡的黑：缩略图下沿和卡片底色过渡，不出现一条硬邦邦的接缝
                    int gh = Math.Min(30, Height / 3);
                    if (gh > 2)
                        using (LinearGradientBrush sh = new LinearGradientBrush(
                                   new Rectangle(0, Height - gh, Math.Max(4, Width), gh),
                                   Color.FromArgb(0, 0, 0, 0), Color.FromArgb(90, 0, 0, 0),
                                   LinearGradientMode.Vertical))
                            g.FillRectangle(sh, 0, Height - gh, Width, gh);
                }
                finally { g.Clip = old; }
            }
            g.SmoothingMode = SmoothingMode.AntiAlias;
            using (GraphicsPath ep = ZzzButton.RoundRect(edge, Math.Max(2, Radius - 1)))
            using (Pen p = new Pen(Color.FromArgb(46, 48, 56), 1f)) g.DrawPath(p, ep);
        }
    }
}

// 列表整行绘制：一次调用画完 5 个单元格。
// 原来每个单元格都回调一次 PowerShell（FillRectangle + DrawLine + TextRenderer 全在脚本层），
// 翻一屏 85 个单元格要 260ms 以上；搬到这里后同样的行只需几毫秒。
public static class ZzzRowPainter
{
    static SolidBrush bEven = new SolidBrush(Color.FromArgb(20, 22, 27));
    static SolidBrush bOdd = new SolidBrush(Color.FromArgb(24, 26, 32));
    static SolidBrush bSel = new SolidBrush(Color.FromArgb(44, 48, 59));
    static Pen pSep = new Pen(Color.FromArgb(32, 35, 42), 1f);
    static Pen pBox = new Pen(Color.FromArgb(90, 95, 105), 1f);
    static SolidBrush bAccent;
    static Pen pCheck;
    static Color cAccent = Color.Empty;
    static Color cInk = Color.Empty;

    static void SyncAccent(Color accent, Color ink)
    {
        if (bAccent == null || accent.ToArgb() != cAccent.ToArgb())
        {
            if (bAccent != null) bAccent.Dispose();
            bAccent = new SolidBrush(accent);
            cAccent = accent;
        }
        if (pCheck == null || ink.ToArgb() != cInk.ToArgb())
        {
            if (pCheck != null) pCheck.Dispose();
            pCheck = new Pen(ink, 2f);
            cInk = ink;
        }
    }

    public static void PaintRow(Graphics g, Rectangle b, string[] texts, int[] cols, double scale,
        bool chk, bool sel, int index, Image thumb, Font fReg, Font fBold,
        Color fg, Color accent, Color ink, bool note)
    {
        if (b.Width <= 0 || b.Height <= 0 || texts == null || cols == null) return;
        if (accent != cAccent || ink != cInk) SyncAccent(accent, ink);

        Func<double, int> Z = v => (int)Math.Round(v * scale);
        int bx = b.X, by = b.Y, bh = b.Height;

        SolidBrush back = sel ? bSel : ((index % 2) == 1 ? bOdd : bEven);
        g.FillRectangle(back, b);
        g.DrawLine(pSep, bx, by + bh - 1, bx + b.Width, by + bh - 1);

        int c0 = cols.Length > 0 ? cols[0] : b.Width;

        // 缩略图
        if (thumb != null)
        {
            int ih = Math.Min(Z(36), Math.Max(1, bh - Z(10)));
            if (ih > 1)
            {
                InterpolationMode old = g.InterpolationMode;
                g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                g.DrawImage(thumb, bx + Z(8), by + (bh - ih) / 2, ih, ih);
                g.InterpolationMode = old;
            }
        }

        // 勾选框（点击判定仍由原生 ListView 负责，这里只画）
        int cbx = bx + Z(50);
        int cby = by + (bh - Z(15)) / 2;
        if (chk)
        {
            int s = Z(15);
            g.FillRectangle(bAccent, cbx, cby, s, s);
            Point[] pts = new Point[]
            {
                new Point(cbx + Z(3), cby + Z(8)),
                new Point(cbx + Z(6), cby + Z(11)),
                new Point(cbx + Z(12), cby + Z(4))
            };
            g.DrawLines(pCheck, pts);
        }
        else
        {
            g.DrawRectangle(pBox, cbx + Z(1), cby + Z(1), Z(13), Z(13));
        }

        TextFormatFlags fl = TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix;

        // 第 0 列：名称
        Rectangle r0 = new Rectangle(bx + Z(74), by, Math.Max(Z(20), c0 - Z(80)), bh);
        TextRenderer.DrawText(g, texts.Length > 0 && texts[0] != null ? texts[0] : "", fReg, r0, fg, fl);

        // 其余列
        int x = bx + c0;
        for (int i = 1; i < cols.Length; i++)
        {
            int cw = cols[i];
            string t = (i < texts.Length && texts[i] != null) ? texts[i] : "";
            Font f = (i == 3) ? fBold : fReg;
            Color tc = (i == 3 && t == "已启用") ? accent : fg;
            Rectangle r = new Rectangle(x + Z(8), by, Math.Max(Z(20), cw - Z(14)), bh);
            TextRenderer.DrawText(g, t, f, r, tc, fl);
            x += cw;
        }
    }

    // 老入口保留给别处的自绘控件复用：整行底色 + 分隔线
    public static void PaintRowBackground(Graphics g, Rectangle b, bool sel, int index)
    {
        if (b.Width <= 0 || b.Height <= 0) return;
        g.FillRectangle(sel ? bSel : ((index % 2) == 1 ? bOdd : bEven), b);
        g.DrawLine(pSep, b.X, b.Bottom - 1, b.Right, b.Bottom - 1);
    }
}

// 行数据的载体：PowerShell 里继续用 $item.Tag.Dir / .Meta / .Note 这套写法，不用改业务代码
public class ZzzItemTag
{
    public object Dir;
    public object Meta;
    public string BaseName;
    public string Note;
    public bool Enabled;
}

// 批量建行：PowerShell 逐行 new ListViewItem + 4 个 SubItem 大约 15ms/行，
// 300 个 mod 就是 4.5 秒；放到 C# 里整批建，只剩零头。
public static class ZzzListBuilder
{
    public static void AddRows(ListView lv, string[] names, string[] authors, string[] sources,
        string[] status, string[] notes, bool[] chk, object[] dirs, object[] metas, string[] baseNames,
        Color dim)
    {
        if (lv == null || names == null) return;
        int n = names.Length;
        lv.BeginUpdate();
        try
        {
            for (int i = 0; i < n; i++)
            {
                ListViewItem it = new ListViewItem(names[i] != null ? names[i] : "");
                it.SubItems.Add(authors != null && i < authors.Length && authors[i] != null ? authors[i] : "");
                it.SubItems.Add(sources != null && i < sources.Length && sources[i] != null ? sources[i] : "");
                it.SubItems.Add(status != null && i < status.Length && status[i] != null ? status[i] : "");
                string note = (notes != null && i < notes.Length && notes[i] != null) ? notes[i] : "";
                it.SubItems.Add(note);
                it.Tag = new ZzzItemTag
                {
                    Dir = (dirs != null && i < dirs.Length) ? dirs[i] : null,
                    Meta = (metas != null && i < metas.Length) ? metas[i] : null,
                    BaseName = (baseNames != null && i < baseNames.Length) ? baseNames[i] : "",
                    Note = note,
                    Enabled = (chk != null && i < chk.Length) ? chk[i] : false
                };
                it.ToolTipText = note;
                lv.Items.Add(it);
                bool on = (chk != null && i < chk.Length) && chk[i];
                it.Checked = on;
                if (note.Length > 0) it.ForeColor = Color.FromArgb(255, 92, 92);
                else if (!on) it.ForeColor = dim;
            }
        }
        finally { lv.EndUpdate(); }
    }
}