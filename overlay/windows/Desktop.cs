// What Windows has on the screen: windows, monitors, the taskbar, and text boxes through UI Automation.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows.Automation;
using System.Windows.Forms;

namespace Zaytoon;

static class Native
{
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
    [StructLayout(LayoutKind.Sequential)] public struct POINT { public int X, Y; }
    [StructLayout(LayoutKind.Sequential)] public struct SIZE { public int W, H; }
    [StructLayout(LayoutKind.Sequential, Pack = 1)] public struct BLEND { public byte Op, Flags, Alpha, Format; }
    public delegate bool EnumProc(IntPtr h, IntPtr l);

    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc f, IntPtr l);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
    [DllImport("user32.dll")] public static extern int GetWindowLong(IntPtr h, int i);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindow(string cls, string? name);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern short GetAsyncKeyState(int k);
    [DllImport("user32.dll")] public static extern int GetSystemMetrics(int i);
    [DllImport("user32.dll")] public static extern IntPtr WindowFromPoint(POINT p);
    [DllImport("user32.dll")] public static extern void mouse_event(uint flags, int x, int y, uint data, UIntPtr extra);
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int w, int hh, uint flags);
    [DllImport("user32.dll")] public static extern IntPtr GetDC(IntPtr h);
    [DllImport("user32.dll")] public static extern int ReleaseDC(IntPtr h, IntPtr dc);
    [DllImport("user32.dll", SetLastError = true)]
    public static extern bool UpdateLayeredWindow(IntPtr h, IntPtr dst, ref POINT at, ref SIZE size, IntPtr src, ref POINT from, int key, ref BLEND blend, int flags);
    [DllImport("gdi32.dll")] public static extern IntPtr CreateCompatibleDC(IntPtr dc);
    [DllImport("gdi32.dll")] public static extern bool DeleteDC(IntPtr dc);
    [DllImport("gdi32.dll")] public static extern IntPtr SelectObject(IntPtr dc, IntPtr o);
    [DllImport("gdi32.dll")] public static extern bool DeleteObject(IntPtr o);
    [DllImport("dwmapi.dll")] public static extern int DwmGetWindowAttribute(IntPtr h, int a, out RECT r, int size);
    [DllImport("dwmapi.dll")] public static extern int DwmGetWindowAttribute(IntPtr h, int a, out int v, int size);

    public static bool MouseDown => (GetAsyncKeyState(GetSystemMetrics(23) != 0 ? 2 : 1) & 0x8000) != 0;  // 23: buttons swapped
}

static class Desktop
{
    /// Real pixels to one of the world's. Set once, from the main monitor.
    public static readonly double Zoom = GetZoom();
    static readonly Dictionary<uint, string> names = new();
    static readonly uint me = (uint)Process.GetCurrentProcess().Id;

    static double GetZoom() { using var g = Graphics.FromHwnd(IntPtr.Zero); return g.DpiX / 96.0; }

    public static Box4 FromPixels(double x, double y, double w, double h) => new(x / Zoom, y / Zoom, w / Zoom, h / Zoom);
    static Box4 From(Rectangle r) => FromPixels(r.X, r.Y, r.Width, r.Height);

    public static List<Monitor> Monitors() =>
        Screen.AllScreens.OrderByDescending(s => s.Primary).Select(s => new Monitor(From(s.Bounds), From(s.WorkingArea))).ToList();

    public static Box4? Taskbar()
    {
        var h = Native.FindWindow("Shell_TrayWnd", null);
        if (h == IntPtr.Zero || !Native.IsWindowVisible(h) || !Native.GetWindowRect(h, out var r)) return null;
        var bounds = Screen.FromHandle(h).Bounds;
        // Only along the bottom, and not while it hides itself.
        if (r.R - r.L < r.B - r.T || r.T < bounds.Y + bounds.Height / 2 || r.T > bounds.Bottom - 10) return null;
        return FromPixels(r.L, r.T, r.R - r.L, r.B - r.T);
    }

    /// Ordinary windows, front to back.
    public static List<Win> Windows()
    {
        var found = new List<Win>();
        Native.EnumWindows((h, _) =>
        {
            if (!Native.IsWindowVisible(h) || Native.IsIconic(h)) return true;
            Native.GetWindowThreadProcessId(h, out uint pid);
            if (pid == me) return true;
            const int tool = 0x80, through = 0x20;
            if ((Native.GetWindowLong(h, -20) & (tool | through)) != 0) return true;
            if (Native.DwmGetWindowAttribute(h, 14, out int cloaked, 4) == 0 && cloaked != 0) return true;  // on another desktop
            var cls = new StringBuilder(64);
            Native.GetClassName(h, cls, 64);
            if (cls.ToString() is "Progman" or "WorkerW" or "Shell_TrayWnd" or "Shell_SecondaryTrayWnd") return true;
            if (Native.DwmGetWindowAttribute(h, 9, out Native.RECT r, 16) != 0 && !Native.GetWindowRect(h, out r)) return true;
            if (r.R - r.L < 2 || r.B - r.T < 2) return true;
            found.Add(new Win(h.ToInt64(), Name(pid), FromPixels(r.L, r.T, r.R - r.L, r.B - r.T)));
            return true;
        }, IntPtr.Zero);
        return found;
    }

    static string Name(uint pid)
    {
        if (names.TryGetValue(pid, out var n)) return n;
        try { using var p = Process.GetProcessById((int)pid); n = p.ProcessName; } catch (Exception) { n = "?"; }
        return names[pid] = n;
    }
}

/// Looks for text boxes on its own thread. It asks only for the kind and place of things,
/// never for what is written in them.
sealed class Scanner
{
    static readonly Condition Fields = new AndCondition(
        new PropertyCondition(AutomationElement.IsOffscreenProperty, false),
        new PropertyCondition(AutomationElement.IsPasswordProperty, false),
        new OrCondition(
            new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.Edit),
            new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.ComboBox),
            new AndCondition(  // Notepad's page is a document; so is every web page, but that cannot be typed in
                new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.Document),
                new PropertyCondition(AutomationElement.IsTextPatternAvailableProperty, true))));

    readonly Dictionary<string, (double w, double h, Box4 grow)> outlines = new();
    int busy;
    volatile List<TextBoxPlace> boxes = new();
    public List<TextBoxPlace> Boxes => boxes;
    public int Rounds;
    public long Took;

    public void Scan(List<Win> windows)
    {
        if (Interlocked.Exchange(ref busy, 1) == 1) return;
        // A window wholly behind another one has no edge to stand on.
        var open = windows.Where((w, i) => w.Frame.W >= 200 && !windows.Take(i).Any(f => f.Frame.Has(w.Frame))).Take(10).ToList();
        ThreadPool.QueueUserWorkItem(_ =>
        {
            var clock = Stopwatch.StartNew();
            try { boxes = Read(open); }
            catch (Exception) { /* windows close while we look; next time, then */ }
            Took = clock.ElapsedMilliseconds;
            Interlocked.Increment(ref Rounds);
            Volatile.Write(ref busy, 0);
        });
    }

    List<TextBoxPlace> Read(List<Win> windows)
    {
        if (outlines.Count > 500) outlines.Clear();
        string? focus = null;
        try { focus = Key(AutomationElement.FocusedElement); } catch (Exception) { }
        var found = new List<TextBoxPlace>();
        var ask = new CacheRequest { AutomationElementMode = AutomationElementMode.Full };
        ask.Add(AutomationElement.BoundingRectangleProperty);
        foreach (var w in windows)
        {
            try
            {
                AutomationElementCollection all;
                using (ask.Activate())
                    all = AutomationElement.FromHandle(new IntPtr(w.Id)).FindAll(TreeScope.Descendants, Fields);
                foreach (AutomationElement e in all)
                {
                    var b = e.Cached.BoundingRectangle;
                    if (b.IsEmpty || double.IsInfinity(b.Width)) continue;
                    string key = Key(e);
                    var r = Outline(e, key, Desktop.FromPixels(b.X, b.Y, b.Width, b.Height));
                    if (r.W < 150 || r.H < 16 || r.H > 260) continue;
                    found.Add(new TextBoxPlace(w.Id, key, r.Moved(-w.Frame.X, -w.Frame.Y), key == focus));
                }
            }
            catch (Exception) { /* this window is closing, or does not answer */ }
        }
        return found;
    }

    static string Key(AutomationElement e) => string.Join(".", e.GetRuntimeId());

    /// Pages report only where the writing goes. The drawn box is a parent that sits evenly round it.
    Box4 Outline(AutomationElement e, string key, Box4 inner)
    {
        if (!outlines.TryGetValue(key, out var known) || known.w != inner.W || known.h != inner.H)
        {
            var o = inner;
            var at = e;
            for (int i = 0; i < 6; i++)
            {
                at = TreeWalker.RawViewWalker.GetParent(at);
                if (at == null) break;
                var b = at.Current.BoundingRectangle;
                if (b.IsEmpty) break;
                var r = Desktop.FromPixels(b.X, b.Y, b.Width, b.Height);
                bool round = r.X <= o.X + 1 && r.Y <= o.Y + 1 && r.Right >= o.Right - 1 && r.Bottom >= o.Bottom - 1;
                if (!round || r.H > inner.H + 44 || r.W > inner.W + 280 || Math.Abs((inner.Y - r.Y) - (r.Bottom - inner.Bottom)) > 10) break;
                o = r;
            }
            known = (inner.W, inner.H, new Box4(o.X - inner.X, o.Y - inner.Y, o.W - inner.W, o.H - inner.H));
            outlines[key] = known;
        }
        var g = known.grow;
        return new Box4(inner.X + g.X, inner.Y + g.Y, inner.W + g.W, inner.H + g.H);
    }
}
