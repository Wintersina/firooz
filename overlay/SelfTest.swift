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
    func scene(_ wins: [Win], _ boxes: [Box] = [message]) -> [Ledge] {
        findLedges(windows: wins, boxes: boxes, screens: [screen], dock: dock, only: nil)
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
    run(world, 90) { cat.spot?.ledge == "b1:7" && cat.state == "breathe" }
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

    // Hours of windows opening, moving and closing at random
    var astray = 0
    world.handle(HubEvent(kind: "unleash", seconds: 120, cats: 8))
    for i in 0..<60_000 {
        if i % 97 == 0 {
            var wins = [note, chat, wide].shuffled().prefix(Int.random(in: 0...3)).map {
                Win(id: $0.id, pid: $0.pid, app: $0.app, frame: $0.frame.offsetBy(dx: .random(in: -300...300), dy: .random(in: -200...200)))
            }
            if i % 970 == 0 { wins.insert(full, at: 0) }
            world.update(scene(wins))
        }
        world.step(1.0 / 30)
        for c in world.cats where !c.airborne {
            if !(c.x.isFinite && c.y.isFinite) || c.spot.flatMap(world.point) == nil { astray += 1 }
        }
    }
    check(astray == 0, "no cat ever stands on thin air (\(astray))")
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
        for c in party.cats {
            guard let (image, o) = c.picture else { continue }
            let s = Cat.scale
            ctx.saveGState()
            ctx.interpolationQuality = .none
            ctx.translateBy(x: c.x, y: 1000 - c.y)
            ctx.scaleBy(x: c.dir, y: 1)
            ctx.draw(image, in: CGRect(x: -o.x * s, y: -o.y * s, width: CGFloat(image.width) * s, height: CGFloat(image.height) * s))
            ctx.restoreGState()
        }
        try! NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
            .write(to: URL(fileURLWithPath: picture))
    }
    print(failures == 0 ? "all good" : "\(failures) failed")
    exit(failures == 0 ? 0 : 1)
}
