// Zaytoon: his pictures, how he moves, and the world he moves in. Knows nothing of macOS windows.
import AppKit

struct SheetMeta: Decodable {
    struct Anim: Decodable { let row: Int; let frames: Int; let fps: Double }
    let frame_w: Int
    let frame_h: Int
    let anims: [String: Anim]
}

struct Clip {
    let frames: [CGImage]
    let fps: Double
    /// Where the cat's middle and the ground lie in the frame, from the bottom left.
    let origin: CGPoint
}

/// All of Zaytoon's moves: the ones he has everywhere, and those for lying on a rim.
func loadClips(_ folder: URL) throws -> [String: Clip] {
    var clips: [String: Clip] = [:]
    // rest: he lies with his belly on row 61, and 54 px in is where he settled down.
    // The last row of a standing frame is empty. idle: sitting, his feet at 56, 73. scruff: the fold of skin by which he is held, at 41, 13.
    for (name, origin) in [("sheet", CGPoint(x: 40, y: 1)), ("rest", CGPoint(x: 54, y: 104 - 61)),
                           ("idle", CGPoint(x: 56, y: 78 - 73)), ("scruff", CGPoint(x: 41, y: 98 - 13))] {
        let meta = try JSONDecoder().decode(
            SheetMeta.self, from: Data(contentsOf: folder.appendingPathComponent("\(name).json")))
        let data = try Data(contentsOf: folder.appendingPathComponent("\(name).png"))
        guard let image = NSBitmapImageRep(data: data)?.cgImage else {
            throw CocoaError(.fileReadCorruptFile)
        }
        for (anim, a) in meta.anims {
            let frames = (0..<a.frames).compactMap {
                image.cropping(to: CGRect(x: $0 * meta.frame_w, y: a.row * meta.frame_h,
                                          width: meta.frame_w, height: meta.frame_h))
            }
            clips[anim] = Clip(frames: frames, fps: a.fps, origin: origin)
        }
    }
    return clips
}

// MARK: - Cat

final class Cat {
    static let scale: CGFloat = 1.5
    static let speed: CGFloat = 300
    static let highestLeap: CGFloat = 650
    /// Startle frames 0-2 are still the lying cat; it turns on frame 3.
    static let turnFrame = 3
    static let nowAndThen = ["ear", "tail", "dream", "ear", "yawn", "tail", "stretch", "look"]

    static let sitting = ["lick_paw", "lick_paw", "wash_face", "lick_side", "scratch", "look_about", "tail_swish", "bat", "meow"]
    static let sitFrame = 16  // of "wake": he sits, and all of the above begin and end so

    /// A place on a ledge, measured from its left end so that it moves with a window.
    struct Spot { var ledge: String; var dx: CGFloat }
    private struct Leap { let from: CGPoint; var to: Spot?; var land: CGPoint; var t = 0.0; let time: Double; let lift: CGFloat }

    let clips: [String: Clip]
    let visitor: Bool
    private(set) var x: CGFloat
    private(set) var y: CGFloat
    private(set) var dir: CGFloat = 1
    private(set) var state = "run"
    private(set) var spot: Spot?
    private(set) var gone = false
    private var goal: Spot?
    private var leap: Leap?
    private var nextDir: CGFloat = 1
    private var clock = 0.0
    private var rest = 0.0
    private var stir = 0.0
    private var life: Double
    private var leaving = false
    private var plans: [String] = []  // what he still means to do before he lies down again

    /// Held by the scruff: x and y are then the hand, and he hangs from it.
    private(set) var held = false
    private(set) var tilt: CGFloat = 0  // radians he swings out, counted to the left as you see it
    private var swing: CGFloat = 0
    private var hand = CGVector.zero    // how fast it moves, points a second
    private var wriggle = 2.0

    /// He arrives in a leap from outside the screen.
    init(clips: [String: Clip], from: CGPoint, world: World, visitorFor seconds: Double? = nil) {
        self.clips = clips
        visitor = seconds != nil
        life = seconds ?? 0
        x = from.x
        y = from.y
        if let to = world.pick(for: self) { fly(to, world) }
    }

    var airborne: Bool { leap != nil || held }
    var resting: Bool { state == "idle" || state == "wake" || state == "roll" || upright || lounging }
    private var upright: Bool { Cat.sitting.contains(state) }
    private var lounging: Bool { state == "breathe" || state == "hang" || Cat.nowAndThen.contains(state) }
    private var frameIndex: Int { Int(clock * (clips[state]?.fps ?? 10)) }
    private var finished: Bool { frameIndex >= (clips[state]?.frames.count ?? 1) }

    /// What to draw now, and the point of it that belongs at x, y.
    var picture: (image: CGImage, origin: CGPoint)? {
        if let leap {
            guard let c = clips["startle"] else { return nil }
            return (c.frames[min(7, 3 + Int(leap.t / leap.time * 5))], c.origin)
        }
        guard let c = clips[state], !c.frames.isEmpty else { return nil }
        return (c.frames[frameIndex % c.frames.count], c.origin)
    }

    /// Moves a drawing of the picture (y up, its corner at 0, 0) so that its origin lies at 0, 0, as he looks now.
    func placing(_ origin: CGPoint) -> CGAffineTransform {
        CGAffineTransform(translationX: -origin.x * Cat.scale, y: -origin.y * Cat.scale)
            .concatenating(CGAffineTransform(scaleX: dir, y: 1))
            .concatenating(CGAffineTransform(rotationAngle: tilt))
    }

    var body: CGRect {
        let tall: CGFloat = upright ? 94 : 62
        return CGRect(x: x - 50, y: y - tall, width: 100, height: tall + 2)
    }

    private func enter(_ next: String) {
        state = next
        clock = 0
        if next == "idle" { rest = visitor ? .random(in: 0.5...2.5) : .random(in: 5...14) }
        if next == "hang" {
            rest = visitor ? .random(in: 2...5) : .random(in: 25...70)
            stir = .random(in: 3...6)
        }
    }

    // MARK: What makes him move

    func bolt(_ world: World) { if let to = world.pick(for: self) { go(to, world) } }

    func go(_ to: Spot, _ world: World) {
        guard leap == nil, !held, !leaving, let p = world.point(to) else { return }
        goal = to
        nextDir = p.x >= x ? 1 : -1
        plans = []
        if lounging || upright {
            enter("startle")
            clock = 2 / (clips["startle"]?.fps ?? 14)  // not curled up: straight to the arched back
        } else if resting {
            enter("startle")
        } else if state != "startle" {
            dir = nextDir
            enter("run")
        }
    }

    /// Petted or fed: he looks up from the edge, or sits up for it.
    func notice(_ with: [String]) {
        if state == "breathe" { enter("look") } else if state == "idle" { sitUp(with) } else if upright { plans = with }
    }

    private func sitUp(_ what: [String]) {
        plans = what
        enter("wake")
    }

    /// Off the bottom of the screen.
    func leave(_ world: World) {
        guard !leaving, !held else { return }
        leaving = true
        let p = CGPoint(x: x + dir * 140, y: world.bottom + 160)
        leap = Leap(from: CGPoint(x: x, y: y), to: nil, land: p, time: 0.45 + Double(p.y - y) / 1500, lift: 60)
        spot = nil
    }

    private func fly(_ to: Spot, _ world: World, lift: CGFloat = 50) {
        guard let p = world.point(to) else { return }
        if abs(p.x - x) > 2 { dir = p.x > x ? 1 : -1 }
        leap = Leap(from: CGPoint(x: x, y: y), to: to, land: p,
                    time: 0.32 + Double(hypot(p.x - x, p.y - y)) / 1500, lift: lift)
        spot = nil
        goal = nil
    }

    // MARK: Picked up

    func grab(at p: CGPoint) {
        guard !leaving else { return }
        held = true
        leap = nil
        spot = nil
        goal = nil
        plans = []
        enter("held")
        hand = .zero
        tilt = 0
        swing = 0
        (x, y) = (p.x, p.y)
    }

    func drag(to p: CGPoint, _ dt: Double) {
        guard held, dt > 0 else { return }
        let k = CGFloat(min(1, dt * 12))  // smoothed: a mouse moves in jerks
        hand.dx += ((p.x - x) / CGFloat(dt) - hand.dx) * k
        hand.dy += ((p.y - y) / CGFloat(dt) - hand.dy) * k
        (x, y) = (p.x, p.y)
    }

    /// Let go, he falls on what is under the hand; thrown, a little further.
    func drop(_ world: World) {
        guard held else { return }
        held = false
        tilt = 0
        let vx = min(max(hand.dx, -1500), 1500), up = min(max(-hand.dy, 0), 1500)
        let far = min(max(x + vx * 0.3, world.left + 85), world.right - 85)
        guard let to = world.below(far, y), let p = world.point(to) else { spot = nil; state = "run"; return }
        if abs(vx) > 200 { dir = vx > 0 ? 1 : -1 }
        y = max(y, min(y + 60, p.y))  // from now on x, y are his feet again
        fly(to, world, lift: up * 0.1)
    }

    /// Hanging, he trails behind the hand and swings back.
    private func dangle(_ dt: Double) {
        let h = CGFloat(dt)
        let want = min(max(-hand.dx * 0.0009, -0.9), 0.9)
        swing += ((want - tilt) * 70 - swing * 5) * h
        tilt = min(max(tilt + swing * h, -1.2), 1.2)
        wriggle -= dt
        if wriggle <= 0 {
            wriggle = .random(in: 2...4.5)
            enter(.random(in: 0..<3) == 0 ? "held_meow" : "held_wriggle")
            if state == "held_wriggle" { swing += Bool.random() ? 2.5 : -2.5 }
        }
        if state != "held", finished { enter("held") }
    }

    // MARK: Time passes

    func step(_ dt: Double, _ world: World) {
        clock += dt
        if visitor {
            life -= dt
            if life <= 0, leap == nil { leave(world) }
        }
        if held { dangle(dt); return }
        if leap != nil { soar(dt, world); return }
        guard let here = spot, let ledge = world.ledge(here.ledge) else { lose(world); return }
        x = ledge.left + here.dx
        y = ledge.y
        guard let span = ledge.span(at: x) else { lose(world); return }

        switch state {
        case "run":
            guard let to = goal, let p = world.point(to) else { goal = nil; enter("settle"); return }
            // To another ledge he takes off a little before he is level with the landing.
            let same = to.ledge == here.ledge && span.contains(p.x)
            let away: CGFloat = same ? 0 : (p.x > x ? -90 : 90)
            let stop = min(max(p.x + away, span.lowerBound), span.upperBound)
            let left = stop - x
            let stride = Cat.speed * CGFloat(dt)
            let past = !same && abs(p.x - x) <= 90
            if abs(left) <= stride || past {
                if !past { x = stop }
                spot?.dx = x - ledge.left
                if same { goal = nil; enter("settle") } else { fly(to, world) }
            } else {
                dir = left > 0 ? 1 : -1
                x += dir * stride
                spot?.dx = x - ledge.left
            }
        case "startle":
            if frameIndex >= Cat.turnFrame { dir = nextDir }
            if finished { dir = nextDir; enter("run") }
        case "settle":
            // On an edge he curls up, or a foreleg and the tail slip over it.
            if finished { enter((ledge.kind == .box || ledge.kind == .window) && .random(in: 0..<5) > 1 ? "hang" : "idle") }
        case "wake":
            if frameIndex == Cat.sitFrame, !plans.isEmpty { enter(plans.removeFirst()) }
            else if finished { enter("idle") }
        case _ where upright:
            guard finished else { break }
            if plans.isEmpty {
                enter("wake")
                clock = Double(Cat.sitFrame + 1) / (clips["wake"]?.fps ?? 10)  // and he lies down again
            } else { enter(plans.removeFirst()) }
        case "roll":
            if finished { enter("idle") }
        case "idle":
            guard clock >= rest else { break }
            let whim = Int.random(in: 0..<10)
            if whim < (visitor ? 7 : 3) { bolt(world) }
            else if whim < 8, world.canSit(x, y) { sitUp((0..<(visitor ? 1 : .random(in: 2...4))).map { _ in Cat.sitting.randomElement()! }) }
            else { enter("roll") }
        default:
            rest -= dt
            stir -= dt
            if state != "breathe" {
                if finished { enter("breathe") }
            } else if rest <= 0 {
                bolt(world)
            } else if stir <= 0 {
                stir = .random(in: 4...8)
                enter(Cat.nowAndThen.randomElement()!)
            }
        }
    }

    private func soar(_ dt: Double, _ world: World) {
        guard var l = leap else { return }
        l.t += dt
        if let to = l.to {
            if let p = world.point(to) { l.land = p }  // it may be moving
            else if let other = world.below(x, y) { leap = nil; fly(other, world, lift: 0); return }
        }
        let u = CGFloat(min(1, l.t / l.time))
        // Up over the higher of the two, then down.
        let top = min(l.from.y, l.land.y) - l.lift
        let bend = max(0, (l.from.y + l.land.y) / 2 - top) * 4 * u * (1 - u)
        x = l.from.x + (l.land.x - l.from.x) * u
        y = l.from.y + (l.land.y - l.from.y) * u - bend
        leap = l
        guard u >= 1 else { return }
        leap = nil
        if leaving { gone = true; return }
        spot = l.to
        enter("settle")
    }

    /// What he stood on is gone or covered.
    private func lose(_ world: World) {
        if let to = world.below(x, y) { fly(to, world, lift: 30) } else { spot = nil }
    }
}

// MARK: - World

final class World {
    let clips: [String: Clip]
    private(set) var cats: [Cat] = []
    private(set) var ledges: [Ledge] = []
    var screens: [Screen]
    private var calledTo: String?
    private var patience = 0.0

    init(clips: [String: Clip], screens: [Screen]) {
        self.clips = clips
        self.screens = screens
    }

    var bottom: CGFloat { screens.map(\.frame.maxY).max() ?? 0 }
    var left: CGFloat { screens.map(\.frame.minX).min() ?? 0 }
    var right: CGFloat { screens.map(\.frame.maxX).max() ?? 0 }
    func ledge(_ id: String) -> Ledge? { ledges.first { $0.id == id } }

    /// Sitting, he is taller than lying: is there room under the menu bar?
    func canSit(_ x: CGFloat, _ y: CGFloat) -> Bool {
        screens.contains { $0.frame.minX <= x && x <= $0.frame.maxX && $0.frame.minY < y && y <= $0.frame.maxY && y - 94 >= $0.visible.minY }
    }

    /// Where a spot is now; nil if it is gone or covered.
    func point(_ s: Cat.Spot) -> CGPoint? {
        guard let l = ledge(s.ledge), l.span(at: l.left + s.dx) != nil else { return nil }
        return CGPoint(x: l.left + s.dx, y: l.y)
    }

    func update(_ new: [Ledge]) {
        ledges = new
        guard !new.isEmpty, let s = screens.first else { return }
        if !cats.contains(where: { !$0.visitor }) {
            cats.append(Cat(clips: clips, from: CGPoint(x: s.frame.minX - 120, y: s.frame.maxY), world: self))
        }
    }

    func step(_ dt: Double) {
        guard !ledges.isEmpty else { return }
        // He comes to the box you begin to write in, though not every time you change your mind.
        patience -= dt
        let focus = ledges.first(where: \.focused)?.id
        if focus == nil { calledTo = nil }
        if let focus, focus != calledTo, patience <= 0, let l = ledge(focus),
           let cat = cats.first(where: { !$0.visitor }), cat.resting {
            calledTo = focus
            if cat.spot?.ledge != focus {
                cat.go(place(on: l, for: cat), self)
                patience = 10
            }
        }
        cats.forEach { $0.step(dt, self) }
        cats.removeAll(where: \.gone)
    }

    /// Somewhere new to lie, the better places more often.
    func pick(for cat: Cat) -> Cat.Spot? {
        let near = ledges.filter { !$0.spans.isEmpty && cat.y - $0.y <= Cat.highestLeap }
        let options = (near.isEmpty ? ledges.filter { !$0.spans.isEmpty } : near).map { l -> (Ledge, Double) in
            var w: Double
            switch l.kind { case .box: w = l.focused ? 8 : 4; case .window: w = 3; case .dock: w = 1.5; case .floor: w = 1 }
            if cat.visitor { w = 1 }
            return (l, l.id == cat.spot?.ledge ? w / 4 : w)
        }
        var roll = Double.random(in: 0..<max(0.001, options.reduce(0) { $0 + $1.1 }))
        for (l, w) in options {
            roll -= w
            if roll < 0 { return place(on: l, for: cat) }
        }
        return options.last.map { place(on: $0.0, for: cat) }
    }

    func place(on l: Ledge, for cat: Cat) -> Cat.Spot {
        let s = l.spans.randomElement()!
        // Room for his head and his tail; on a text box at the right, off the writing.
        var a = s.lowerBound + 85, b = s.upperBound - 95
        if a > b { a = (s.lowerBound + s.upperBound) / 2; b = a }
        if l.kind == .box { a = b - (b - a) * 0.4 }
        return Cat.Spot(ledge: l.id, dx: CGFloat.random(in: a...b) - l.left)
    }

    /// The first thing he lands on from here, or the closest thing if there is only air.
    func below(_ x: CGFloat, _ y: CGFloat) -> Cat.Spot? {
        if let l = ledges.filter({ $0.y > y + 4 && $0.span(at: x) != nil }).min(by: { $0.y < $1.y }) {
            return Cat.Spot(ledge: l.id, dx: x - l.left)
        }
        var best: (Cat.Spot, CGFloat)?
        for l in ledges {
            for s in l.spans {
                let edge = min(85, (s.upperBound - s.lowerBound) / 2)
                let nx = min(max(x, s.lowerBound + edge), s.upperBound - edge)
                let d = hypot(nx - x, l.y - y)
                if d < best?.1 ?? .infinity { best = (Cat.Spot(ledge: l.id, dx: nx - l.left), d) }
            }
        }
        return best?.0
    }

    func handle(_ event: HubEvent) {
        let home = cats.first { !$0.visitor }
        switch event.kind {
        case "unleash":
            guard !ledges.isEmpty else { return }
            let seconds = Double(min(max(event.seconds ?? 30, 1), 120))
            for _ in 0..<min(max(event.cats ?? 8, 1), 20) {
                let s = screens.randomElement()!.frame  // it rains cats
                let from = CGPoint(x: .random(in: s.minX + 60...s.maxX - 60), y: s.minY - .random(in: 100...500))
                cats.append(Cat(clips: clips, from: from, world: self, visitorFor: seconds))
            }
        case "stop": cats.filter(\.visitor).forEach { $0.leave(self) }
        case "call":
            if let home, let l = ledges.first(where: \.focused) ?? ledges.first { home.go(place(on: l, for: home), self) }
        case "pet": cats.forEach { $0.notice(["meow", "look_about"]) }
        case "feed": cats.forEach { $0.notice(["lick_paw", "wash_face"]) }
        default: break
        }
    }
}

// MARK: - Events from Firooz

struct HubEvent: Decodable { let kind: String; let seconds: Int?; let cats: Int? }
struct HubReply: Decodable { let seq: Int; let events: [HubEvent] }

final class HubClient {
    private let url: URL
    private var seq: Int?
    private var busy = false
    var onEvent: (HubEvent) -> Void = { _ in }

    init(url: URL) { self.url = url }

    func poll() {
        guard !busy else { return }
        busy = true
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        if let seq { parts.queryItems = [URLQueryItem(name: "after", value: String(seq))] }
        var request = URLRequest(url: parts.url!)
        request.timeoutInterval = 5
        request.cachePolicy = .reloadIgnoringLocalCacheData
        URLSession.shared.dataTask(with: request) { data, _, _ in
            let reply = data.flatMap { try? JSONDecoder().decode(HubReply.self, from: $0) }
            DispatchQueue.main.async {
                self.busy = false
                guard let reply else { return }  // Firooz is off; the cats carry on alone
                self.seq = reply.seq
                reply.events.forEach(self.onEvent)
            }
        }.resume()
    }
}

