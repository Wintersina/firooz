// Zaytoon, how he moves, and what he can stand on. The same rules as overlay/Zaytoon.swift and
// overlay/Desktop.swift: change them together. y goes down; lengths are pixels at 100 % scaling.
using System;
using System.Collections.Generic;
using System.Linq;

namespace Zaytoon;

struct Pt(double x, double y) { public double X = x, Y = y; }

struct Box4(double x, double y, double w, double h)
{
    public double X = x, Y = y, W = w, H = h;
    public readonly double Right => X + W;
    public readonly double Bottom => Y + H;
    public readonly bool Has(double px, double py) => px >= X && px < Right && py >= Y && py < Bottom;
    public readonly bool Has(Box4 o) => o.X >= X && o.Right <= Right && o.Y >= Y && o.Bottom <= Bottom;
    public readonly Box4 Moved(double dx, double dy) => new(X + dx, Y + dy, W, H);
}

struct Span(double a, double b)
{
    public double A = a, B = b;
    public readonly double Width => B - A;
    public readonly bool Has(double x) => x >= A && x <= B;
}

sealed class Win(long id, string app, Box4 frame)
{
    public readonly long Id = id;
    public readonly string App = app;
    public readonly Box4 Frame = frame;
}

/// A text box, placed relative to its window so that it moves along between two scans.
sealed class TextBoxPlace(long window, string key, Box4 place, bool focused)
{
    public readonly long Window = window;
    public readonly string Key = key;
    public readonly Box4 Place = place;
    public readonly bool Focused = focused;
}

sealed class Monitor(Box4 frame, Box4 visible) { public readonly Box4 Frame = frame, Visible = visible; }

enum Kind { Box, Window, Dock, Floor }

sealed class Ledge(string id, Kind kind, string app, double left, double y, List<Span> spans, bool focused = false)
{
    public readonly string Id = id, App = app;
    public readonly Kind Kind = kind;
    public readonly double Left = left, Y = y;
    public readonly List<Span> Spans = spans;
    public readonly bool Focused = focused;
    public Span? At(double x) { foreach (var s in Spans) if (s.Has(x)) return s; return null; }
}

static class Ledges
{
    const double Headroom = 52, Narrowest = 120;

    /// windows: front to back.
    public static List<Ledge> Find(IList<Win> windows, IList<TextBoxPlace> boxes, IList<Monitor> monitors, Box4? dock, string? only)
    {
        var found = new List<Ledge>();

        void Add(string id, Kind kind, string app, double a, double b, double y, int covers, bool focused)
        {
            var spans = new List<Span>();
            foreach (var m in monitors)
            {
                if (y - Headroom < m.Visible.Y || y > m.Frame.Bottom - 10) continue;
                double l = Math.Max(a, m.Frame.X), r = Math.Min(b, m.Frame.Right);
                if (l < r) spans.Add(new Span(l, r));
            }
            for (int i = 0; i < covers; i++)
            {
                var c = windows[i].Frame;
                if (c.Y < y + 6 && c.Bottom > y - 40) spans = Cut(spans, c.X, c.Right);
            }
            spans.RemoveAll(s => s.Width < Narrowest);
            if (spans.Count > 0) found.Add(new Ledge(id, kind, app, a, y, spans, focused));
        }

        for (int i = 0; i < windows.Count; i++)
        {
            var w = windows[i];
            var f = w.Frame;
            if (only != null && !w.App.StartsWith(only, StringComparison.OrdinalIgnoreCase)) continue;
            if (f.W >= 200 && f.H >= 120) Add("w" + w.Id, Kind.Window, w.App, f.X + 8, f.Right - 8, f.Y, i, false);
            foreach (var b in boxes)
            {
                if (b.Window != w.Id) continue;
                var r = b.Place.Moved(f.X, f.Y);
                // Scrolled out of its window, it is no place to lie.
                if (r.Y <= f.Y + 4 || r.Y >= f.Bottom - 10) continue;
                Add("b" + w.Id + ":" + b.Key, Kind.Box, w.App, Math.Max(r.X, f.X), Math.Min(r.Right, f.Right), r.Y, i, b.Focused);
            }
        }
        if (only != null) return found;
        for (int i = 0; i < monitors.Count; i++)
        {
            var s = monitors[i].Frame;
            var spans = new List<Span> { new(s.X, s.Right) };
            if (dock is Box4 d && s.Has(d.X + d.W / 2, d.Y + 5))
            {
                spans = Cut(spans, d.X, d.Right);
                found.Add(new Ledge("dock", Kind.Dock, "Taskbar", d.X, d.Y, new List<Span> { new(d.X, d.Right) }));
            }
            spans.RemoveAll(p => p.Width < Narrowest);
            if (spans.Count > 0) found.Add(new Ledge("f" + i, Kind.Floor, "Desktop", s.X, s.Bottom, spans));
        }
        return found;
    }

    static List<Span> Cut(List<Span> spans, double a, double b)
    {
        var left = new List<Span>();
        foreach (var s in spans)
        {
            if (b <= s.A || a >= s.B) { left.Add(s); continue; }
            if (a > s.A) left.Add(new Span(s.A, a));
            if (b < s.B) left.Add(new Span(b, s.B));
        }
        return left;
    }
}

/// One of his moves: a row of a sheet, and the point of a frame that stands on the ground (or hangs from the hand).
sealed class Clip(string sheet, int row, int frames, double fps, int w, int h, int ox, int oy)
{
    public readonly string Sheet = sheet;
    public readonly int Row = row, Frames = frames, W = w, H = h, Ox = ox, Oy = oy;
    public readonly double Fps = fps;
}

/// A place on a ledge, measured from its left end so that it moves with a window.
sealed class Spot(string ledge, double dx) { public readonly string Ledge = ledge; public double Dx = dx; }

sealed class Cat
{
    public const double Speed = 300, HighestLeap = 650;
    const int TurnFrame = 3;   // startle frames 0-2 are still the lying cat
    const int SitFrame = 16;   // of "wake": he sits, and all of Sitting begins and ends so
    static readonly string[] NowAndThen = { "ear", "tail", "dream", "ear", "yawn", "tail", "stretch", "look" };
    static readonly string[] Sitting = { "lick_paw", "lick_paw", "wash_face", "lick_side", "scratch", "look_about", "tail_swish", "bat", "meow" };

    sealed class Flight { public Pt From, Land; public Spot? To; public double T, Time, Lift; }

    public static readonly Random Dice = new();
    public static double Between(double a, double b) => a + Dice.NextDouble() * (b - a);

    readonly Dictionary<string, Clip> clips;
    public readonly bool Visitor;
    public double X { get; private set; }
    public double Y { get; private set; }
    public double Dir { get; private set; } = 1;
    public string State { get; private set; } = "run";
    public Spot? Spot { get; private set; }
    public bool Gone { get; private set; }
    public bool Held { get; private set; }
    public double Tilt { get; private set; }   // radians he swings out, against the clock as you see it
    Spot? goal;
    Flight? leap;
    List<string> plans = new();
    double nextDir = 1, clock, rest, stir, life, swing, handX, handY, wriggle = 2;
    bool leaving;

    /// He arrives in a leap from outside the screen.
    public Cat(Dictionary<string, Clip> clips, Pt from, World world, double? visitorFor = null)
    {
        this.clips = clips;
        Visitor = visitorFor != null;
        life = visitorFor ?? 0;
        X = from.X;
        Y = from.Y;
        if (world.Pick(this) is Spot to) Fly(to, world, 50);
    }

    public bool Airborne => leap != null || Held;
    bool Upright => Array.IndexOf(Sitting, State) >= 0;
    bool Lounging => State == "breathe" || State == "hang" || Array.IndexOf(NowAndThen, State) >= 0;
    public bool Resting => State is "idle" or "wake" or "roll" || Upright || Lounging;
    int Frame => (int)(clock * clips[State].Fps);
    bool Finished => Frame >= clips[State].Frames;

    public (Clip clip, int frame) Picture
    {
        get
        {
            if (leap != null) return (clips["startle"], Math.Min(7, 3 + (int)(leap.T / leap.Time * 5)));
            var c = clips[State];
            return (c, Frame % c.Frames);
        }
    }

    void Enter(string next)
    {
        State = next;
        clock = 0;
        if (next == "idle") rest = Visitor ? Between(0.5, 2.5) : Between(5, 14);
        if (next == "hang") { rest = Visitor ? Between(2, 5) : Between(25, 70); stir = Between(3, 6); }
    }

    public void Bolt(World world) { if (world.Pick(this) is Spot to) Go(to, world); }

    public void Go(Spot to, World world)
    {
        if (leap != null || Held || leaving || world.Point(to) is not Pt p) return;
        goal = to;
        nextDir = p.X >= X ? 1 : -1;
        plans.Clear();
        if (Lounging || Upright) { Enter("startle"); clock = 2 / clips["startle"].Fps; }  // straight to the arched back
        else if (Resting) Enter("startle");
        else if (State != "startle") { Dir = nextDir; Enter("run"); }
    }

    /// Petted or fed: he looks up from the edge, or sits up for it.
    public void Notice(params string[] with)
    {
        if (State == "breathe") Enter("look");
        else if (State == "idle") { plans = with.ToList(); Enter("wake"); }
        else if (Upright) plans = with.ToList();
    }

    /// Off the bottom of the screen.
    public void Leave(World world)
    {
        if (leaving || Held) return;
        leaving = true;
        var p = new Pt(X + Dir * 140, world.Bottom + 160);
        leap = new Flight { From = new Pt(X, Y), Land = p, Time = 0.45 + Math.Max(0, p.Y - Y) / 1500, Lift = 60 };
        Spot = null;
    }

    void Fly(Spot to, World world, double lift)
    {
        if (world.Point(to) is not Pt p) return;
        if (Math.Abs(p.X - X) > 2) Dir = p.X > X ? 1 : -1;
        double far = Math.Sqrt((p.X - X) * (p.X - X) + (p.Y - Y) * (p.Y - Y));
        leap = new Flight { From = new Pt(X, Y), To = to, Land = p, Time = 0.32 + far / 1500, Lift = lift };
        Spot = null;
        goal = null;
    }

    public void Grab(Pt p)
    {
        if (leaving) return;
        Held = true;
        leap = null;
        Spot = null;
        goal = null;
        plans.Clear();
        Enter("held");
        handX = handY = Tilt = swing = 0;
        X = p.X;
        Y = p.Y;
    }

    public void Drag(Pt p, double dt)
    {
        if (!Held || dt <= 0) return;
        double k = Math.Min(1, dt * 12);  // smoothed: a mouse moves in jerks
        handX += ((p.X - X) / dt - handX) * k;
        handY += ((p.Y - Y) / dt - handY) * k;
        X = p.X;
        Y = p.Y;
    }

    /// Let go, he falls on what is under the hand; thrown, a little further.
    public void Drop(World world)
    {
        if (!Held) return;
        Held = false;
        Tilt = 0;
        State = "run";
        double vx = Clamp(handX, -1500, 1500), up = Clamp(-handY, 0, 1500);
        double far = Clamp(X + vx * 0.3, world.Left + 85, world.Right - 85);
        if (world.Below(far, Y) is not Spot to || world.Point(to) is not Pt p) { Spot = null; return; }
        if (Math.Abs(vx) > 200) Dir = vx > 0 ? 1 : -1;
        Y = Math.Max(Y, Math.Min(Y + 60, p.Y));  // from now on X, Y are his feet again
        Fly(to, world, up * 0.1);
    }

    public static double Clamp(double v, double a, double b) => Math.Min(Math.Max(v, a), b);

    /// Hanging, he trails behind the hand and swings back.
    void Dangle(double dt)
    {
        double want = Clamp(-handX * 0.0009, -0.9, 0.9);
        swing += ((want - Tilt) * 70 - swing * 5) * dt;
        Tilt = Clamp(Tilt + swing * dt, -1.2, 1.2);
        wriggle -= dt;
        if (wriggle <= 0)
        {
            wriggle = Between(2, 4.5);
            Enter(Dice.Next(3) == 0 ? "held_meow" : "held_wriggle");
            if (State == "held_wriggle") swing += Dice.Next(2) == 0 ? 2.5 : -2.5;
        }
        if (State != "held" && Finished) Enter("held");
    }

    public void Step(double dt, World world)
    {
        clock += dt;
        if (Visitor)
        {
            life -= dt;
            if (life <= 0 && leap == null) Leave(world);
        }
        if (Held) { Dangle(dt); return; }
        if (leap != null) { Soar(leap, dt, world); return; }
        if (Spot is not Spot here || world.Ledge(here.Ledge) is not Ledge ledge) { Lose(world); return; }
        X = ledge.Left + here.Dx;
        Y = ledge.Y;
        if (ledge.At(X) is not Span span) { Lose(world); return; }

        if (State == "run")
        {
            if (goal is not Spot to || world.Point(to) is not Pt p) { goal = null; Enter("settle"); return; }
            // To another ledge he takes off a little before he is level with the landing.
            bool same = to.Ledge == here.Ledge && span.Has(p.X);
            double stop = Clamp(p.X + (same ? 0 : p.X > X ? -90 : 90), span.A, span.B);
            double left = stop - X, stride = Speed * dt;
            bool past = !same && Math.Abs(p.X - X) <= 90;
            if (Math.Abs(left) <= stride || past)
            {
                if (!past) X = stop;
                here.Dx = X - ledge.Left;
                if (same) { goal = null; Enter("settle"); } else Fly(to, world, 50);
            }
            else
            {
                Dir = left > 0 ? 1 : -1;
                X += Dir * stride;
                here.Dx = X - ledge.Left;
            }
        }
        else if (State == "startle")
        {
            if (Frame >= TurnFrame) Dir = nextDir;
            if (Finished) { Dir = nextDir; Enter("run"); }
        }
        else if (State == "settle")
        {
            // On an edge he curls up, or a foreleg and the tail slip over it.
            if (Finished) Enter(ledge.Kind is Kind.Box or Kind.Window && Dice.Next(5) > 1 ? "hang" : "idle");
        }
        else if (State == "wake")
        {
            if (Frame == SitFrame && plans.Count > 0) NextPlan();
            else if (Finished) Enter("idle");
        }
        else if (Upright)
        {
            if (!Finished) return;
            if (plans.Count > 0) NextPlan();
            else { Enter("wake"); clock = (SitFrame + 1) / clips["wake"].Fps; }  // and he lies down again
        }
        else if (State == "roll")
        {
            if (Finished) Enter("idle");
        }
        else if (State == "idle")
        {
            if (clock < rest) return;
            int whim = Dice.Next(10);
            if (whim < (Visitor ? 7 : 3)) Bolt(world);
            else if (whim < 8 && world.CanSit(X, Y))
            {
                plans = Enumerable.Range(0, Visitor ? 1 : Dice.Next(2, 5)).Select(_ => Sitting[Dice.Next(Sitting.Length)]).ToList();
                Enter("wake");
            }
            else Enter("roll");
        }
        else
        {
            rest -= dt;
            stir -= dt;
            if (State != "breathe") { if (Finished) Enter("breathe"); }
            else if (rest <= 0) Bolt(world);
            else if (stir <= 0) { stir = Between(4, 8); Enter(NowAndThen[Dice.Next(NowAndThen.Length)]); }
        }
    }

    void NextPlan() { string next = plans[0]; plans.RemoveAt(0); Enter(next); }

    void Soar(Flight l, double dt, World world)
    {
        l.T += dt;
        if (l.To != null)
        {
            if (world.Point(l.To) is Pt p) l.Land = p;  // it may be moving
            else if (world.Below(X, Y) is Spot other) { leap = null; Fly(other, world, 0); return; }
        }
        double u = Math.Min(1, l.T / l.Time);
        // Up over the higher of the two, then down.
        double top = Math.Min(l.From.Y, l.Land.Y) - l.Lift;
        double bend = Math.Max(0, (l.From.Y + l.Land.Y) / 2 - top) * 4 * u * (1 - u);
        X = l.From.X + (l.Land.X - l.From.X) * u;
        Y = l.From.Y + (l.Land.Y - l.From.Y) * u - bend;
        if (u < 1) return;
        leap = null;
        if (leaving) { Gone = true; return; }
        Spot = l.To;
        Enter("settle");
    }

    /// What he stood on is gone or covered.
    void Lose(World world)
    {
        if (world.Below(X, Y) is Spot to) Fly(to, world, 30); else Spot = null;
    }
}

sealed class World(Dictionary<string, Clip> clips, List<Monitor> monitors)
{
    public readonly List<Cat> Cats = new();
    public List<Ledge> All { get; private set; } = new();
    public List<Monitor> Monitors = monitors;
    string? calledTo;
    double patience;

    public double Bottom => Monitors.Max(m => m.Frame.Bottom);
    public double Left => Monitors.Min(m => m.Frame.X);
    public double Right => Monitors.Max(m => m.Frame.Right);
    public Cat? Home => Cats.FirstOrDefault(c => !c.Visitor);
    public Ledge? Ledge(string id) => All.FirstOrDefault(l => l.Id == id);

    /// Sitting, he is taller than lying: is there room for his head?
    public bool CanSit(double x, double y) => Monitors.Any(m =>
        m.Frame.X <= x && x <= m.Frame.Right && m.Frame.Y < y && y <= m.Frame.Bottom && y - 94 >= m.Visible.Y);

    /// Where a spot is now; null if it is gone or covered.
    public Pt? Point(Spot s) =>
        Ledge(s.Ledge) is Ledge l && l.At(l.Left + s.Dx) != null ? new Pt(l.Left + s.Dx, l.Y) : null;

    public void Update(List<Ledge> now)
    {
        All = now;
        if (now.Count == 0 || Home != null) return;
        var s = Monitors[0].Frame;
        Cats.Add(new Cat(clips, new Pt(s.X - 120, s.Bottom), this));
    }

    public void Step(double dt)
    {
        if (All.Count == 0) return;
        // He comes to the box you begin to write in, though not every time you change your mind.
        patience -= dt;
        var focus = All.FirstOrDefault(l => l.Focused);
        if (focus == null) calledTo = null;
        else if (focus.Id != calledTo && patience <= 0 && Home is Cat cat && cat.Resting)
        {
            calledTo = focus.Id;
            if (cat.Spot?.Ledge != focus.Id) { cat.Go(Place(focus), this); patience = 10; }
        }
        foreach (var c in Cats.ToArray()) c.Step(dt, this);
        Cats.RemoveAll(c => c.Gone);
    }

    /// Somewhere new to lie, the better places more often.
    public Spot? Pick(Cat cat)
    {
        var near = All.Where(l => cat.Y - l.Y <= Cat.HighestLeap).ToList();
        if (near.Count == 0) near = All;
        if (near.Count == 0) return null;
        double Weight(Ledge l)
        {
            double w = cat.Visitor ? 1 : l.Kind switch { Kind.Box => l.Focused ? 8 : 4, Kind.Window => 3, Kind.Dock => 1.5, _ => 1 };
            return l.Id == cat.Spot?.Ledge ? w / 4 : w;
        }
        double roll = Cat.Dice.NextDouble() * near.Sum(Weight);
        foreach (var l in near) { roll -= Weight(l); if (roll < 0) return Place(l); }
        return Place(near[near.Count - 1]);
    }

    public Spot Place(Ledge l)
    {
        var s = l.Spans[Cat.Dice.Next(l.Spans.Count)];
        // Room for his head and his tail; on a text box at the right, off the writing.
        double a = s.A + 85, b = s.B - 95;
        if (a > b) a = b = (s.A + s.B) / 2;
        if (l.Kind == Kind.Box) a = b - (b - a) * 0.4;
        return new Spot(l.Id, Cat.Between(a, b) - l.Left);
    }

    /// The first thing he lands on from here, or the closest thing if there is only air.
    public Spot? Below(double x, double y)
    {
        var under = All.Where(l => l.Y > y + 4 && l.At(x) != null).OrderBy(l => l.Y).FirstOrDefault();
        if (under != null) return new Spot(under.Id, x - under.Left);
        Spot? best = null;
        double least = double.MaxValue;
        foreach (var l in All)
            foreach (var s in l.Spans)
            {
                double edge = Math.Min(85, s.Width / 2), nx = Cat.Clamp(x, s.A + edge, s.B - edge);
                double d = (nx - x) * (nx - x) + (l.Y - y) * (l.Y - y);
                if (d < least) { least = d; best = new Spot(l.Id, nx - l.Left); }
            }
        return best;
    }

    public void Unleash(int cats, double seconds)
    {
        if (All.Count == 0) return;
        for (int i = 0; i < Math.Min(Math.Max(cats, 1), 20); i++)
        {
            var s = Monitors[Cat.Dice.Next(Monitors.Count)].Frame;  // it rains cats
            var from = new Pt(Cat.Between(s.X + 60, s.Right - 60), s.Y - Cat.Between(100, 500));
            Cats.Add(new Cat(clips, from, this, Cat.Clamp(seconds, 1, 120)));
        }
    }

    public void Handle(string kind, int? seconds, int? cats)
    {
        switch (kind)
        {
            case "unleash": Unleash(cats ?? 8, seconds ?? 30); break;
            case "stop": foreach (var c in Cats) if (c.Visitor) c.Leave(this); break;
            case "call": if (Home is Cat h && All.Count > 0) h.Go(Place(All.FirstOrDefault(l => l.Focused) ?? All[0]), this); break;
            case "pet": foreach (var c in Cats) c.Notice("meow", "look_about"); break;
            case "feed": foreach (var c in Cats) c.Notice("lick_paw", "wash_face"); break;
        }
    }
}
