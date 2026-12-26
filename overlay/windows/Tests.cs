// Zaytoon.exe --selftest report.txt    a made-up desktop, no window shown
// Zaytoon.exe --rehearse report.txt    the real thing, MOVING YOUR MOUSE for a minute; made for the build machine
using System;
using System.Collections.Generic;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Windows.Forms;

namespace Zaytoon;

static class Tests
{
    public static int Self(Dictionary<string, Clip> clips, string report)
    {
        var lines = new List<string>();
        int failures = 0;
        void Check(bool ok, string what) { lines.Add((ok ? "ok    " : "FAIL  ") + what); if (!ok) failures++; }

        var screen = new Monitor(new Box4(0, 0, 1600, 1000), new Box4(0, 0, 1600, 930));
        var side = new Monitor(new Box4(1600, -200, 1200, 900), new Box4(1600, -200, 1200, 900));
        var one = new List<Monitor> { screen };
        var bar = new Box4(500, 930, 600, 70);
        var chat = new Win(1, "Discord", new Box4(100, 150, 1000, 700));
        var note = new Win(2, "Notes", new Box4(1000, 420, 450, 300));
        var wide = new Win(3, "X", new Box4(600, 700, 200, 200));
        var full = new Win(4, "Y", new Box4(0, 0, 1600, 930));
        var message = new TextBoxPlace(1, "7", new Box4(300, 630, 680, 46), true);
        List<Ledge> Scene(List<Monitor> on, params Win[] wins) => Ledges.Find(wins, new[] { message }, on, bar, null);
        void Run(World w, double seconds, Func<bool>? until = null)
        {
            for (int i = 0; i < seconds * 30 && !(until?.Invoke() ?? false); i++) w.Step(1 / 30.0);
        }

        var ledges = Scene(one, note, chat);
        Check(ledges.First(l => l.Id == "w1").Y == 150, "a window's top is a ledge");
        var box = ledges.First(l => l.Id == "b1:7");
        Check(box.Y == 780 && box.Spans[0].A == 400 && box.Spans[0].B == 1080, "a text box is where its window puts it");
        Check(Scene(one, wide, chat).First(l => l.Id == "b1:7").Spans.Count == 2, "a window in front cuts the box in two");
        Check(Scene(one, full, chat).All(l => l.Kind is Kind.Dock or Kind.Floor), "nothing to stand on behind a full window");
        Check(ledges.First(l => l.Kind == Kind.Floor).Spans.Count == 2, "the floor stops at the taskbar");

        var world = new World(clips, one);
        world.Update(ledges);
        var cat = world.Home!;
        Run(world, 90, () => cat.Spot?.Ledge == "b1:7" && cat.Resting);
        Check(cat.Spot?.Ledge == "b1:7" && cat.Y == 780, "he lies on the text box being written in");
        double before = cat.X;
        world.Update(Scene(one, note, new Win(1, "Discord", chat.Frame.Moved(60, -40))));
        world.Step(1 / 30.0);
        Check(Math.Abs(cat.X - before - 60) < 0.01 && cat.Y == 740, "he rides along when the window moves");
        world.Update(Scene(one, note));
        world.Step(1 / 30.0);
        Check(cat.Airborne, "the window closes: he falls");
        Run(world, 3, () => !cat.Airborne);
        Check(cat.Spot != null && world.Point(cat.Spot) != null, "and lands on something that is there");

        world.Update(Scene(one, chat));
        cat.Grab(new Pt(700, 400));
        for (int i = 0; i < 30; i++) { cat.Drag(new Pt(700 - i * 5, 400), 1 / 30.0); world.Step(1 / 30.0); }
        Check(cat.Held && cat.X == 555 && cat.Tilt > 0.02, "he hangs from the hand and swings out behind it");
        for (int i = 0; i < 60; i++) { cat.Drag(new Pt(555, 400), 1 / 30.0); world.Step(1 / 30.0); }
        cat.Drop(world);
        Run(world, 3, () => !cat.Airborne);
        Check(cat.Spot?.Ledge == "b1:7" && Math.Abs(cat.X - 555) < 2, "let go over the text box, he lands on it");

        var calm = new World(clips, one);
        calm.Update(Scene(one, chat));
        var done = new HashSet<string>();
        for (int i = 0; i < 216000; i++) { calm.Step(1 / 30.0); done.Add(calm.Home!.State); }
        var unseen = clips.Keys.Where(k => !done.Contains(k) && !k.StartsWith("held")).ToList();
        Check(unseen.Count == 0, "left alone, he does everything he knows " + string.Join(" ", unseen));

        int astray = 0;
        var dice = Cat.Dice;
        world.Unleash(8, 120);
        for (int i = 0; i < 60000; i++)
        {
            if (i % 5000 == 0) world.Monitors = i % 10000 == 0 ? new List<Monitor> { screen, side } : one;
            if (i % 97 == 0)
            {
                var wins = new[] { note, chat, wide }.OrderBy(_ => dice.Next()).Take(dice.Next(4))
                    .Select(w => new Win(w.Id, w.App, w.Frame.Moved(Cat.Between(-300, 300), Cat.Between(-200, 200)))).ToList();
                if (i % 970 == 0) wins.Insert(0, full);
                world.Update(Scene(world.Monitors, wins.ToArray()));
            }
            if (i % 211 == 0) world.Cats[dice.Next(world.Cats.Count)].Grab(new Pt(Cat.Between(-50, 1650), Cat.Between(-50, 1050)));
            foreach (var c in world.Cats.Where(c => c.Held))
            {
                c.Drag(new Pt(c.X + Cat.Between(-80, 80), c.Y + Cat.Between(-80, 80)), 1 / 30.0);
                if (i % 53 == 0) c.Drop(world);
            }
            world.Step(1 / 30.0);
            foreach (var c in world.Cats)
                if (!c.Airborne && (c.Spot == null || world.Point(c.Spot) == null)) astray++;
        }
        Check(astray == 0, "no cat ever stands on thin air (" + astray + ")");
        foreach (var c in world.Cats) c.Drop(world);
        Run(world, 200, () => world.Cats.Count == 1);
        Check(world.Cats.Count == 1, "the visitors went home");
        lines.Add(failures == 0 ? "all good" : failures + " failed");
        File.WriteAllLines(report, lines);
        return failures == 0 ? 0 : 1;
    }
}

sealed class Rehearsal
{
    readonly App app;
    readonly string report;
    readonly Dictionary<string, int> wrong = new();
    readonly HashSet<string> grounds = new();
    readonly HashSet<string> ledges = new();
    readonly IntPtr focus = Native.GetForegroundWindow();
    int frames, drag, wait = 90, grabs, clicks, shots;
    Point aim;
    long slowest;
    public bool Failed => wrong.Count > 0;

    public Rehearsal(App app, string report)
    {
        this.app = app;
        this.report = report;
        app.AfterFrame = Step;
    }

    void Fail(string what) { wrong.TryGetValue(what, out int n); wrong[what] = n + 1; }

    void Step()
    {
        if (app.World.Home is not Cat cat || !app.Forms.TryGetValue(cat, out var form)) return;
        frames++;
        slowest = Math.Max(slowest, app.Scanner.Took);
        foreach (var l in app.World.All) ledges.Add($"{l.Kind} of {l.App} y {l.Y:0} x {string.Join(", ", l.Spans.Select(s => $"{s.A:0}-{s.B:0}"))}{(l.Focused ? " focused" : "")}");
        if (cat.Spot != null && app.World.Ledge(cat.Spot.Ledge) is Ledge on) grounds.Add(on.Kind + " of " + on.App);
        if (!cat.Airborne && (cat.Spot == null || app.World.Point(cat.Spot) == null)) Fail("stands on nothing");
        if (app.Forms.Count != app.World.Cats.Count) Fail("forms do not match cats");
        if (Native.GetForegroundWindow() == form.Handle) Fail("took the focus");

        if (drag > 0)
        {
            drag--;
            var p = Cursor.Position;
            Cursor.Position = new Point(p.X + (int)((aim.X - p.X) * 0.15), p.Y + (int)((aim.Y - p.Y) * 0.15));
            if (drag < 35 && !cat.Held) Fail("slipped out of the hand");
            if (drag == 25 && shots < 3) Shot("held");
            if (drag == 0) { Native.mouse_event(4, 0, 0, 0, UIntPtr.Zero); wait = 100; }
        }
        else if (--wait <= 0)
        {
            if (cat.Airborne) { wait = 10; return; }
            var p = form.Solid();
            var hit = Native.WindowFromPoint(new Native.POINT { X = p.X, Y = p.Y });
            if (hit != form.Handle)
            {
                // Another cat may lie in front of him; nothing else may.
                if (!app.Forms.Values.Any(f => f.Handle == hit)) Fail($"a click on him misses, {cat.State} at {cat.X:0}, {cat.Y:0}, hits {hit}");
                wait = 20;
                return;
            }
            if (shots < 6) Shot("rest");
            Cursor.Position = p;
            Native.mouse_event(2, 0, 0, 0, UIntPtr.Zero);
            if (++clicks % 4 == 0) { Native.mouse_event(4, 0, 0, 0, UIntPtr.Zero); wait = 100; return; }
            grabs++;
            drag = 45;
            var b = Screen.PrimaryScreen.Bounds;
            aim = new Point((int)Cat.Between(100, b.Width - 100), (int)Cat.Between(100, b.Height - 200));
        }
        if (wait == 97 && cat.Held) Fail("stuck to the hand");
        if (frames == 900) app.World.Unleash(8, 10);
        if (frames == 1000) Shot("unleashed");
        if (frames > 2400) Finish();
    }

    void Shot(string name)
    {
        shots++;
        var b = Screen.PrimaryScreen.Bounds;
        using var picture = new Bitmap(b.Width, b.Height);
        using (var g = Graphics.FromImage(picture)) g.CopyFromScreen(b.Location, Point.Empty, b.Size);
        picture.Save(Path.Combine(Path.GetDirectoryName(Path.GetFullPath(report))!, $"shot-{shots}-{name}.png"));
    }

    void Finish()
    {
        app.AfterFrame = null;
        if (drag > 0) Native.mouse_event(4, 0, 0, 0, UIntPtr.Zero);
        var lines = new List<string> { $"{frames} frames, {clicks} presses, {grabs} of them grabs; slowest look for text boxes {slowest} ms, zoom {Desktop.Zoom}" };
        lines.Add("stood on: " + string.Join("; ", grounds.OrderBy(x => x)));
        lines.AddRange(ledges.OrderBy(x => x).Take(60).Select(l => "  " + l));
        lines.AddRange(wrong.Select(w => $"WRONG {w.Key}: {w.Value}"));
        lines.Add(Failed ? "failed" : "all good");
        File.WriteAllLines(report, lines);
        app.ExitThread();
    }
}
