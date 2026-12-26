// make cat-overlay-test: Zaytoon on a made-up desktop, with no window shown.
import AppKit

func selfTest(_ clips: [String: Clip], picture: String?) -> Never {
    var failures = 0
    func check(_ ok: Bool, _ what: String) {
        print(ok ? "ok    \(what)" : "FAIL  \(what)")
        if !ok { failures += 1 }
    }
    let screen = Screen(frame: CGRect(x: 0, y: 0, width: 1600, height: 1000), visible: CGRect(x: 0, y: 30, width: 1600, height: 900))
    let dock = CGRect(x: 500, y: 930, width: 600, height: 70)
    let chat = Win(id: 1, pid: 1, app: "Discord", frame: CGRect(x: 100, y: 150, width: 1000, height: 700))
    let note = Win(id: 2, pid: 2, app: "Notes", frame: CGRect(x: 1000, y: 420, width: 450, height: 300))
    let message = Box(window: 1, key: 7, place: CGRect(x: 300, y: 630, width: 680, height: 46), focused: true)
    func scene(_ wins: [Win], _ boxes: [Box] = [message], screens: [Screen]? = nil) -> [Ledge] {
        let screens = screens ?? [screen]
        return findLedges(windows: wins, boxes: boxes, screens: screens, dock: dock, only: nil)
    }
    func run(_ w: World, _ seconds: Double, until: () -> Bool = { false }) {
        for _ in 0..<Int(seconds * 30) where !until() { w.step(1.0 / 30) }
    }

    // What counts as a ledge
    var ledges = scene([note, chat])
    let top = ledges.first { $0.id == "w1" }!
    check(top.y == 150 && top.spans.count == 1, "a window's top is a ledge")
    let box = ledges.first { $0.id == "b1:7" }!
    check(box.y == 780 && box.spans == [400...1080], "a text box is where its window puts it")
    let wide = Win(id: 3, pid: 3, app: "X", frame: CGRect(x: 600, y: 700, width: 200, height: 200))
    check(scene([wide, chat]).first { $0.id == "b1:7" }!.spans == [400...600, 800...1080], "a window in front cuts the box in two")
    let full = Win(id: 4, pid: 4, app: "Y", frame: screen.visible)
    check(scene([full, chat]).allSatisfy { $0.kind == .dock || $0.kind == .floor }, "nothing to stand on behind a full window, nor under the menu bar")
    check(ledges.first { $0.kind == .floor }!.spans == [0...500, 1100...1600], "the floor stops at the Dock")
    let scrolled = Box(window: 1, key: 8, place: CGRect(x: 300, y: 900, width: 600, height: 40), focused: false)
    check(!scene([chat], [scrolled]).contains { $0.kind == .box }, "a box scrolled out of its window does not count")

    // Riding, falling, coming when called
    let world = World(clips: clips, screens: [screen])
    world.update(ledges)
    let cat = world.cats[0]
    run(world, 90) { cat.spot?.ledge == "b1:7" && cat.resting }
    check(cat.spot?.ledge == "b1:7" && cat.y == 780, "he lies on the text box being written in")
    let before = cat.x
    let moved = Win(id: 1, pid: 1, app: "Discord", frame: chat.frame.offsetBy(dx: 60, dy: -40))
    world.update(scene([note, moved]))
    world.step(1.0 / 30)
    check(cat.x == before + 60 && cat.y == 740, "he rides along when the window moves")
    world.update(scene([note]))
    world.step(1.0 / 30)
    check(cat.airborne, "the window closes: he falls")
    run(world, 3) { !cat.airborne }
    check(cat.spot != nil && world.point(cat.spot!) != nil, "and lands on something that is there")

    // Picked up by the scruff
    world.update(scene([chat]))
    cat.grab(at: CGPoint(x: 700, y: 400))
    for i in 0..<30 { cat.drag(to: CGPoint(x: 700 - CGFloat(i) * 5, y: 400), 1.0 / 30); world.step(1.0 / 30) }
    check(cat.held && cat.x == 555 && cat.y == 400, "he hangs from the hand")
    check(cat.tilt > 0.02, "and swings out behind it")
    for _ in 0..<60 { cat.drag(to: CGPoint(x: 555, y: 400), 1.0 / 30); world.step(1.0 / 30) }
    cat.drop(world)
    run(world, 3) { !cat.airborne }
    check(cat.spot?.ledge == "b1:7" && abs(cat.x - 555) < 2, "let go over the text box, he lands on it")
    cat.grab(at: CGPoint(x: 700, y: 400))
    for i in 0..<10 { cat.drag(to: CGPoint(x: 700 + CGFloat(i) * 25, y: 400), 1.0 / 30) }
    cat.drop(world)
    run(world, 3) { !cat.airborne }
    check(cat.x > 1000, "thrown to the right, he lands further right")
    cat.grab(at: CGPoint(x: 1595, y: 999))
    cat.drop(world)
    run(world, 3) { !cat.airborne }
    check(cat.spot != nil && cat.x < 1560, "let go in a corner, he ends up in sight")

    // Two quiet hours
    let calm = World(clips: clips, screens: [screen])
    calm.update(scene([chat]))
    var done: Set<String> = []
    for _ in 0..<216_000 {
        calm.step(1.0 / 30)
        done.insert(calm.cats[0].state)
    }
    let unseen = Set(clips.keys).subtracting(done).filter { !$0.hasPrefix("held") }
    check(unseen.isEmpty, "left alone, he does everything he knows \(unseen.sorted())")

    // Hours of windows opening, moving and closing at random
    var astray = 0
    world.handle(HubEvent(kind: "unleash", seconds: 120, cats: 8))
    for i in 0..<60_000 {
        if i % 97 == 0 {
            var wins = [note, chat, wide].shuffled().prefix(Int.random(in: 0...3)).map {
                Win(id: $0.id, pid: $0.pid, app: $0.app, frame: $0.frame.offsetBy(dx: .random(in: -300...300), dy: .random(in: -200...200)))
            }
            if i % 970 == 0 { wins.insert(full, at: 0) }
            world.update(scene(wins, screens: world.screens))
        }
        if i % 211 == 0 { world.cats.randomElement()?.grab(at: CGPoint(x: .random(in: -50...1650), y: .random(in: -50...1050))) }
        for c in world.cats where c.held {
            c.drag(to: CGPoint(x: c.x + .random(in: -80...80), y: c.y + .random(in: -80...80)), 1.0 / 30)
            if i % 53 == 0 { c.drop(world) }
        }
        if i % 5000 == 0 {  // a second screen comes and goes
            let side = Screen(frame: CGRect(x: 1600, y: -200, width: 1200, height: 900), visible: CGRect(x: 1600, y: -170, width: 1200, height: 870))
            world.screens = i % 10_000 == 0 ? [screen, side] : [screen]
        }
        world.step(1.0 / 30)
        for c in world.cats where !c.airborne {
            if !(c.x.isFinite && c.y.isFinite) || c.spot.flatMap(world.point) == nil { astray += 1 }
        }
    }
    check(astray == 0, "no cat ever stands on thin air (\(astray))")
    world.cats.forEach { $0.drop(world) }
    run(world, 200) { world.cats.count == 1 }
    check(world.cats.count == 1, "the visitors went home")

    if let picture {
        ledges = scene([note, chat])
        let ctx = CGContext(data: nil, width: 1600, height: 1000, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        func fill(_ r: CGRect, _ g: CGFloat) {
            ctx.setFillColor(CGColor(gray: g, alpha: 1))
            ctx.fill(CGRect(x: r.minX, y: 1000 - r.maxY, width: r.width, height: r.height))
        }
        fill(screen.frame, 0.45); fill(chat.frame, 0.2)
        fill(message.place.offsetBy(dx: 100, dy: 150), 0.32); fill(note.frame, 0.75); fill(dock, 0.6)
        let party = World(clips: clips, screens: [screen])
        party.update(ledges)
        party.handle(HubEvent(kind: "unleash", seconds: 60, cats: 8))
        run(party, 90) { party.cats[0].state == "look" && party.cats[0].spot?.ledge == "b1:7" }
        if party.cats.count == 1 { party.handle(HubEvent(kind: "unleash", seconds: 60, cats: 8)); run(party, 3.4) }
        for (i, c) in party.cats.dropFirst().prefix(3).enumerated() {  // three of them held, at rest and swinging
            var x = CGFloat(250 + i * 220)
            c.grab(at: CGPoint(x: x, y: 330))
            for _ in 0..<12 { x += CGFloat(i - 1) * 22; c.drag(to: CGPoint(x: x, y: 330), 1.0 / 30); c.step(1.0 / 30, party) }
        }
        for c in party.cats {
            guard let (image, o) = c.picture else { continue }
            let s = Cat.scale
            ctx.saveGState()
            ctx.interpolationQuality = .none
            ctx.translateBy(x: c.x, y: 1000 - c.y)
            ctx.concatenate(c.placing(o))
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(image.width) * s, height: CGFloat(image.height) * s))
            ctx.restoreGState()
        }
        try! NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
            .write(to: URL(fileURLWithPath: picture))
    }
    print(failures == 0 ? "all good" : "\(failures) failed")
    exit(failures == 0 ? 0 : 1)
}

/// --rehearse: the real thing, with real windows and panels, but a hand of its own that clicks,
/// drags, drops and throws him. Your mouse is left alone.
final class Rehearsal {
    private let app: App, ends: Double
    private var at = CGPoint(x: 5, y: 5), down = false, aim = CGPoint.zero
    private var wait = 0, drag = 0, turn = 0
    private var frames = 0, clicks = 0, grabs = 0, wrong: [String: Int] = [:]
    private var grounds: Set<String> = []

    init(_ app: App, _ seconds: Double) {
        self.app = app
        ends = CACurrentMediaTime() + seconds
        app.hand = { [unowned self] in (at, down) }
        RunLoop.main.add(Timer(timeInterval: 1.0 / 30, repeats: true) { [unowned self] _ in step() }, forMode: .common)
    }

    private func fail(_ what: String) { wrong[what, default: 0] += 1 }

    private func step() {
        guard let height = NSScreen.screens.first?.frame.height, let width = NSScreen.screens.first?.frame.width,
              let cat = app.world.cats.first, let panel = app.panels[ObjectIdentifier(cat)] else { return }
        frames += 1
        if let l = cat.spot.flatMap({ app.world.ledge($0.ledge) }) { grounds.insert("\(l.kind)") }
        if !cat.airborne, cat.spot.flatMap(app.world.point) == nil { fail("stands on nothing") }
        if app.panels.count != app.world.cats.count { fail("panels do not match cats") }
        if NSApp.isActive { fail("took the focus") }
        let middle = CGPoint(x: cat.x, y: height - cat.y + 25)

        if drag > 0 {
            drag -= 1
            at.x += (aim.x - at.x) * 0.15
            at.y += (aim.y - at.y) * 0.15
            if drag < 35, !cat.held { fail("slipped out of the hand") }
            if cat.held, drag < 35, !panel.frame.contains(at) { fail("hangs beside the hand") }
            if drag == 0 { down = false; wait = 60 }
        } else if wait > 0 {
            wait -= 1
            if wait == 57, cat.held { fail("stuck to the hand") }
            if wait == 20 { at = middle }  // the pointer comes to rest on him
            if wait == 0 {
                guard !cat.airborne, cat.body.insetBy(dx: 10, dy: 5).contains(CGPoint(x: at.x, y: height - at.y)) else { wait = 30; return }
                // Would a real click here reach him, and one above him pass?
                if NSWindow.windowNumber(at: at, belowWindowWithWindowNumber: 0) != panel.windowNumber { fail("a click on him misses") }
                turn += 1
                down = true
                press(panel)
                if turn % 3 == 0 { clicks += 1; drag = 0; DispatchQueue.main.asyncAfter(deadline: .now() + 0.07) { self.down = false }; wait = 90 }
                else {
                    grabs += 1
                    drag = 45
                    aim = CGPoint(x: .random(in: 100...width - 100), y: .random(in: 200...height - 100))
                }
            }
        } else {
            wait = 60
        }
        if CACurrentMediaTime() > ends { finish() }
    }

    private func press(_ panel: CatPanel) {
        let p = CGPoint(x: at.x - panel.frame.minX, y: at.y - panel.frame.minY)
        if let e = NSEvent.mouseEvent(with: .leftMouseDown, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                      windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
            panel.sendEvent(e)
        }
    }

    private func finish() {
        print("rehearsed \(frames) frames, \(clicks) clicks, \(grabs) grabs; stood on: \(grounds.sorted().joined(separator: ", "))")
        print(wrong.isEmpty ? "all good" : "WRONG: \(wrong)")
        NSApp.terminate(nil)
    }
}
