// Zaytoon on your Windows desktop.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.IO;
using System.Linq;
using System.Net;
using System.Reflection;
using System.Threading;
using System.Web.Script.Serialization;
using System.Windows.Forms;

namespace Zaytoon;

static class Art
{
    public const double Scale = 1.5;
    public static readonly Dictionary<string, Bitmap> Sheets = new();

    static Stream Open(string name) => Assembly.GetExecutingAssembly().GetManifestResourceStream(name)
        ?? throw new FileNotFoundException(name);

    public static Bitmap Picture(string name)
    {
        using var s = Open(name);
        using var raw = new Bitmap(s);
        return raw.Clone(new Rectangle(0, 0, raw.Width, raw.Height), PixelFormat.Format32bppPArgb);
    }

    public static Dictionary<string, Clip> Load()
    {
        var clips = new Dictionary<string, Clip>();
        // Where in a frame he stands: his feet, the rim he lies on, or the fold of skin by which he is held.
        foreach (var (name, ox, oy) in new[] { ("sheet", 40, 79), ("rest", 54, 61), ("idle", 56, 73), ("scruff", 41, 13) })
        {
            Sheets[name] = Picture(name + ".png");
            using var reader = new StreamReader(Open(name + ".json"));
            var meta = (Dictionary<string, object>)new JavaScriptSerializer().DeserializeObject(reader.ReadToEnd());
            foreach (var move in (Dictionary<string, object>)meta["anims"])
            {
                var a = (Dictionary<string, object>)move.Value;
                clips[move.Key] = new Clip(name, Convert.ToInt32(a["row"]), Convert.ToInt32(a["frames"]), Convert.ToDouble(a["fps"]),
                    Convert.ToInt32(meta["frame_w"]), Convert.ToInt32(meta["frame_h"]), ox, oy);
            }
        }
        return clips;
    }

    /// Draws him with X, Y at the given pixel.
    public static void Draw(Graphics g, Cat cat, double x, double y, double zoom)
    {
        var (clip, frame) = cat.Picture;
        var before = g.Transform;
        g.InterpolationMode = InterpolationMode.NearestNeighbor;
        g.PixelOffsetMode = PixelOffsetMode.Half;
        g.TranslateTransform((float)x, (float)y);
        g.RotateTransform((float)(-cat.Tilt * 180 / Math.PI));
        g.ScaleTransform((float)(cat.Dir * Scale * zoom), (float)(Scale * zoom));
        g.DrawImage(Sheets[clip.Sheet], new Rectangle(-clip.Ox, -clip.Oy, clip.W, clip.H),
            new Rectangle(frame * clip.W, clip.Row * clip.H, clip.W, clip.H), GraphicsUnit.Pixel);
        g.Transform = before;
    }
}

/// One small see-through window per cat. Where he is transparent, clicks go to what is behind him.
sealed class CatForm : Form
{
    static readonly double Unit = Art.Scale * Desktop.Zoom;
    static readonly int Half = (int)(100 * Unit), Up = (int)(82 * Unit), Down = (int)(102 * Unit);
    readonly Bitmap canvas = new(Half * 2, Up + Down, PixelFormat.Format32bppPArgb);
    (Clip, int, double, double) shown;
    Point at;
    public Action Pressed = () => { };

    public CatForm()
    {
        FormBorderStyle = FormBorderStyle.None;
        ShowInTaskbar = false;
        StartPosition = FormStartPosition.Manual;
        AutoScaleMode = AutoScaleMode.None;
        Bounds = new Rectangle(-10000, -10000, canvas.Width, canvas.Height);
        MouseDown += (_, e) => { if (e.Button == MouseButtons.Left) Pressed(); };
    }

    protected override bool ShowWithoutActivation => true;

    protected override CreateParams CreateParams
    {
        get
        {
            var p = base.CreateParams;
            p.ExStyle |= 0x80000 | 0x80 | 0x8 | 0x8000000;  // layered, tool window, on top, never active
            return p;
        }
    }

    protected override void WndProc(ref Message m)
    {
        if (m.Msg == 0x21) { m.Result = (IntPtr)3; return; }  // a click must not take the focus from your work
        base.WndProc(ref m);
    }

    public void Present(Cat cat)
    {
        var to = new Point((int)Math.Round(cat.X * Desktop.Zoom) - Half, (int)Math.Round(cat.Y * Desktop.Zoom) - Up);
        var (clip, frame) = cat.Picture;
        var now = (clip, frame, cat.Dir, cat.Tilt);
        if (!Visible) Show();
        if (now.Equals(shown) && to == at) return;
        if (!now.Equals(shown))
        {
            using var g = Graphics.FromImage(canvas);
            g.Clear(Color.Transparent);
            Art.Draw(g, cat, Half, Up, Desktop.Zoom);
        }
        shown = now;
        at = to;
        Push();
    }

    /// A pixel of the screen, near his chest, where he is not transparent.
    public Point Solid()
    {
        for (int d = 0; d < 60; d++)
            foreach (int x in new[] { Half - d, Half + d })
                foreach (int y in new[] { Up - (int)(18 * Desktop.Zoom), Up - (int)(30 * Desktop.Zoom) })
                    if (canvas.GetPixel(x, y).A > 200) return new Point(at.X + x, at.Y + y);
        return new Point(at.X + Half, at.Y + Up);
    }

    void Push()
    {
        IntPtr screen = Native.GetDC(IntPtr.Zero), memory = Native.CreateCompatibleDC(screen);
        IntPtr bitmap = canvas.GetHbitmap(Color.FromArgb(0)), old = Native.SelectObject(memory, bitmap);
        try
        {
            var size = new Native.SIZE { W = canvas.Width, H = canvas.Height };
            var from = new Native.POINT();
            var where = new Native.POINT { X = at.X, Y = at.Y };
            var blend = new Native.BLEND { Alpha = 255, Format = 1 };
            Native.UpdateLayeredWindow(Handle, screen, ref where, ref size, memory, ref from, 0, ref blend, 2);
        }
        finally
        {
            Native.SelectObject(memory, old);
            Native.DeleteObject(bitmap);
            Native.DeleteDC(memory);
            Native.ReleaseDC(IntPtr.Zero, screen);
        }
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing) canvas.Dispose();
        base.Dispose(disposing);
    }
}

/// Asks Firooz once a second what happened. Without him, the cat carries on alone.
sealed class Hub(string url)
{
    long? seq;
    int busy;
    public readonly System.Collections.Concurrent.ConcurrentQueue<(string kind, int? seconds, int? cats)> Events = new();

    public void Poll()
    {
        if (Interlocked.Exchange(ref busy, 1) == 1) return;
        ThreadPool.QueueUserWorkItem(_ =>
        {
            try
            {
                var ask = WebRequest.CreateHttp(url + (seq is long n ? "?after=" + n : ""));
                ask.Timeout = 5000;
                ask.Proxy = null;
                using var answer = new StreamReader(ask.GetResponse().GetResponseStream());
                var d = (Dictionary<string, object>)new JavaScriptSerializer().DeserializeObject(answer.ReadToEnd());
                seq = Convert.ToInt64(d["seq"]);
                foreach (Dictionary<string, object> e in (object[])d["events"])
                {
                    int? Number(string k) => e.TryGetValue(k, out var v) ? Convert.ToInt32(v) : null;
                    Events.Enqueue(((string)e["kind"], Number("seconds"), Number("cats")));
                }
            }
            catch (Exception) { }
            Volatile.Write(ref busy, 0);
        });
    }
}

sealed class App : ApplicationContext
{
    readonly string? only;
    readonly Hub hub;
    readonly Scanner scanner = new();
    readonly NotifyIcon tray;
    readonly System.Windows.Forms.Timer timer = new() { Interval = 30 };
    readonly Stopwatch watch = Stopwatch.StartNew();
    public readonly World World;
    public readonly Dictionary<Cat, CatForm> Forms = new();
    List<Win> windows = Desktop.Windows();
    double last, movedAt = -1, scannedAt = -1, polledAt;
    int tick;
    (Cat cat, Point at)? pressed;
    public Action? AfterFrame;
    public Scanner Scanner => scanner;

    public App(Dictionary<string, Clip> clips, string? only, Hub hub)
    {
        this.only = only;
        this.hub = hub;
        World = new World(clips, Desktop.Monitors());
        var menu = new ContextMenuStrip();
        menu.Items.Add("Call Zaytoon", null, (_, _) => World.Handle("call", null, null));
        menu.Items.Add("Unleash the cats", null, (_, _) => World.Unleash(8, 30));
        var home = menu.Items.Add("Send the cats home", null, (_, _) => World.Handle("stop", null, null));
        menu.Opening += (_, _) => home.Enabled = World.Cats.Any(c => c.Visitor);
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add("Quit", null, (_, _) => ExitThread());
        tray = new NotifyIcon
        {
            Icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath), Text = "Zaytoon", ContextMenuStrip = menu, Visible = true,
        };
        timer.Tick += (_, _) => Frame();
        timer.Start();
    }

    protected override void ExitThreadCore()
    {
        timer.Stop();
        tray.Visible = false;
        tray.Dispose();
        foreach (var f in Forms.Values) f.Dispose();
        base.ExitThreadCore();
    }

    static Pt Hand() => new(Cursor.Position.X / Desktop.Zoom, Cursor.Position.Y / Desktop.Zoom);

    void Frame()
    {
        double now = watch.Elapsed.TotalSeconds, dt = Math.Min(now - last, 0.1);
        last = now;
        tick++;
        // Look closely only while a window is being moved.
        if (tick % 3 == 0 || now - movedAt < 0.5)
        {
            var next = Desktop.Windows();
            if (!next.Select(w => w.Frame).SequenceEqual(windows.Select(w => w.Frame))) movedAt = now;
            windows = next;
            World.Monitors = Desktop.Monitors();
            World.Update(Ledges.Find(windows, scanner.Boxes, World.Monitors, Desktop.Taskbar(), only));
        }
        if (now - scannedAt > 0.8) { scannedAt = now; scanner.Scan(windows); }
        if (now - polledAt > 1) { polledAt = now; hub.Poll(); }
        while (hub.Events.TryDequeue(out var e)) World.Handle(e.kind, e.seconds, e.cats);
        HandleMouse(dt);
        World.Step(dt);
        Draw();
        AfterFrame?.Invoke();
    }

    /// A click startles him, a drag picks him up. Asking where the mouse is, instead of waiting
    /// to be told, he can never stay stuck to a hand that has let go.
    void HandleMouse(double dt)
    {
        if (pressed is not (Cat cat, Point start)) return;
        if (!Native.MouseDown)
        {
            if (cat.Held) cat.Drop(World); else cat.Bolt(World);
            pressed = null;
        }
        else if (cat.Held) cat.Drag(Hand(), dt);
        else if (Math.Abs(Cursor.Position.X - start.X) + Math.Abs(Cursor.Position.Y - start.Y) > 5) cat.Grab(Hand());
    }

    void Draw()
    {
        var cats = World.All.Count == 0 ? new List<Cat>() : World.Cats;
        foreach (var gone in Forms.Keys.Where(c => !cats.Contains(c)).ToList()) { Forms[gone].Dispose(); Forms.Remove(gone); }
        foreach (var cat in cats)
        {
            if (!Forms.TryGetValue(cat, out var form))
            {
                form = Forms[cat] = new CatForm();
                form.Pressed = () => pressed = (cat, Cursor.Position);
            }
            form.Present(cat);
        }
    }
}

static class Program
{
    [STAThread]
    static int Main(string[] args)
    {
        string? Option(string name) { int i = Array.IndexOf(args, name); return i >= 0 && i + 1 < args.Length ? args[i + 1] : null; }
        var clips = Art.Load();
        if (Option("--selftest") is string report) return Tests.Self(clips, report);

        using var one = new Mutex(true, "Zaytoon-the-cat", out bool first);
        if (!first) return 0;  // he is out already
        Application.EnableVisualStyles();
        var app = new App(clips, Option("--app"), new Hub(Option("--hub") ?? "http://127.0.0.1:8765/events"));
        Rehearsal? rehearsal = Option("--rehearse") is string log ? new Rehearsal(app, log) : null;
        Application.Run(app);
        return rehearsal?.Failed == true ? 1 : 0;
    }
}
