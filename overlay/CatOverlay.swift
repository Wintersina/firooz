// Cats that walk over the Discord window. Build and run with: make cat-overlay
import AppKit

// MARK: - Sprites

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
    for (name, origin) in [("sheet", CGPoint(x: 40, y: 0)), ("rest", CGPoint(x: 54, y: 104 - 61))] {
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

// MARK: - Cat behavior

final class Cat {
    static let scale: CGFloat = 1.5
    static let size: CGFloat = 80 * scale
    static let speed: CGFloat = 300
    /// Startle frames 0-2 are still the sleeping cat; it turns on frame 3.
    static let turnFrame = 3
    /// How high the top of Discord's message box is: his favorite place to lie.
    static var rim: CGFloat = 68
    static let nowAndThen = ["ear", "tail", "dream", "ear", "yawn", "tail", "stretch", "look"]

    let clips: [String: Clip]
    let visitor: Bool
    var x: CGFloat
    var y: CGFloat
    var dir: CGFloat
    private(set) var state = "run"
    private(set) var gone = false
    private var clock = 0.0
    private var rest = 0.0
    private var stir = 0.0
    private var target: CGFloat
    private var lane: CGFloat
    private var life: Double
    private var leaving = false

    init(clips: [String: Clip], area: CGSize, visitorFor seconds: Double? = nil) {
        self.clips = clips
        visitor = seconds != nil
        life = seconds ?? 0
        dir = Bool.random() ? 1 : -1
        x = dir > 0 ? -Cat.size : area.width + Cat.size
        lane = Cat.pickLane(area, visitor: seconds != nil)
        y = lane
        target = CGFloat.random(in: 0.15...0.85) * area.width
    }

    /// He mostly lies on the message box, sometimes on the bottom edge; visitors go anywhere.
    static func pickLane(_ area: CGSize, visitor: Bool) -> CGFloat {
        if visitor { return CGFloat.random(in: 0...max(1, area.height - size * 1.3)) }
        return .random(in: 0..<1) < 0.75 ? rim : 4
    }

    var rect: CGRect { CGRect(x: x - Cat.size / 2, y: y, width: Cat.size, height: Cat.size) }

    private var frameIndex: Int { Int(clock * (clips[state]?.fps ?? 10)) }
    private var finished: Bool { frameIndex >= (clips[state]?.frames.count ?? 1) }
    private var onRim: Bool { !visitor && lane == Cat.rim }
    private var lounging: Bool { state == "breathe" || state == "hang" || Cat.nowAndThen.contains(state) }

    private func enter(_ next: String) {
        state = next
        clock = 0
        if next == "idle" { rest = visitor ? .random(in: 0.5...2.5) : .random(in: 8...25) }
    }

    private var nextDir: CGFloat = 1

    /// Jump up and run to a new spot, or off the nearest edge when leaving.
    func bolt(area: CGSize, to goal: CGFloat? = nil) {
        if leaving {
            target = x < area.width / 2 ? -Cat.size * 2 : area.width + Cat.size * 2
        } else {
            target = goal ?? CGFloat.random(in: 0.08...0.92) * area.width
            lane = Cat.pickLane(area, visitor: visitor)
        }
        nextDir = target >= x ? 1 : -1
        if lounging {
            enter("startle")
            clock = 2 / (clips["startle"]?.fps ?? 14)  // he is not curled up: straight to the arched back
        } else if state == "idle" || state == "wake" { enter("startle") }
        else if state != "startle" { dir = nextDir; enter("run") }
    }

    /// Petted or fed: he looks up from the rim, or wakes and yawns.
    func notice() {
        if state == "breathe" { enter("look") } else if state == "idle" { enter("wake") }
    }

    func leave(area: CGSize) {
        guard !leaving else { return }
        leaving = true
        bolt(area: area)
    }

    func step(_ dt: Double, area: CGSize) {
        clock += dt
        if visitor {
            life -= dt
            if life <= 0 { leave(area: area) }
        }
        switch state {
        case "run":
            x += dir * Cat.speed * CGFloat(dt)
            y += (lane - y) * min(1, CGFloat(dt) * 3)
            if (target - x) * dir <= 0 {
                if leaving { gone = true } else { enter("settle") }
            }
        case "startle":
            if frameIndex >= Cat.turnFrame { dir = nextDir }
            if finished { dir = nextDir; enter("run") }
        case "settle", "wake":
            if finished {
                if state == "settle" && onRim {
                    enter("hang")  // a foreleg and the tail slip over the edge
                    rest = .random(in: 25...70)
                    stir = .random(in: 3...6)
                } else { enter("idle") }
            }
        case _ where lounging:
            keepInside(area)
            rest -= dt
            stir -= dt
            if state != "breathe" {
                if finished { enter("breathe") }
            } else if rest <= 0 {
                bolt(area: area)
            } else if stir <= 0 {
                stir = .random(in: 4...8)
                enter(Cat.nowAndThen.randomElement()!)
            }
        default:
            keepInside(area)
            if clock >= rest {
                if visitor || Bool.random() { bolt(area: area) } else { enter("wake") }
            }
        }
    }

    /// The window may have shrunk under a sleeping cat.
    private func keepInside(_ area: CGSize) {
        x = min(max(x, Cat.size / 2), max(Cat.size / 2, area.width - Cat.size / 2))
        y = min(y, max(0, area.height - Cat.size))
    }

    func draw(in ctx: CGContext) {
        guard let clip = clips[state], !clip.frames.isEmpty else { return }
        let image = clip.frames[frameIndex % clip.frames.count]
        let s = Cat.scale
        ctx.saveGState()
        ctx.interpolationQuality = .none
        ctx.translateBy(x: x.rounded(), y: y.rounded())
        ctx.scaleBy(x: dir, y: 1)
        ctx.draw(image, in: CGRect(x: -clip.origin.x * s, y: -clip.origin.y * s,
                                   width: CGFloat(image.width) * s, height: CGFloat(image.height) * s))
        ctx.restoreGState()
    }
}

final class World {
    let clips: [String: Clip]
    var area: CGSize
    private(set) var cats: [Cat] = []

    init(clips: [String: Clip], area: CGSize) {
        self.clips = clips
        self.area = area
        cats = [Cat(clips: clips, area: area)]
    }

    func step(_ dt: Double) {
        cats.forEach { $0.step(dt, area: area) }
        cats.removeAll { $0.gone }
    }

    func handle(_ event: HubEvent) {
        switch event.kind {
        case "unleash":
            let seconds = Double(min(max(event.seconds ?? 30, 1), 120))
            for _ in 0..<min(max(event.cats ?? 8, 1), 20) {
                cats.append(Cat(clips: clips, area: area, visitorFor: seconds))
            }
        case "stop": cats.filter(\.visitor).forEach { $0.leave(area: area) }
        case "call": cats.first { !$0.visitor }?.bolt(area: area, to: area.width / 2)
        case "pet", "feed": cats.forEach { $0.notice() }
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

// MARK: - Finding Discord

struct Host { let frame: CGRect; let covers: [CGRect] }

/// The app's biggest window and whatever lies on top of it, in AppKit coordinates.
func findHost(_ app: String) -> Host? {
    guard let list = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
          let primary = NSScreen.screens.first else { return nil }
    let me = Int(ProcessInfo.processInfo.processIdentifier)
    var covers: [CGRect] = []
    var best: Host?
    for w in list {  // front to back
        guard (w[kCGWindowLayer as String] as? Int) == 0,
              (w[kCGWindowOwnerPID as String] as? Int) != me,
              (w[kCGWindowAlpha as String] as? Double ?? 1) > 0,
              let bounds = w[kCGWindowBounds as String] as? NSDictionary,
              var r = CGRect(dictionaryRepresentation: bounds) else { continue }
        r.origin.y = primary.frame.height - r.maxY
        if (w[kCGWindowOwnerName as String] as? String ?? "").hasPrefix(app) {
            if r.width > 400, r.height > 300,
               r.width * r.height > (best.map { $0.frame.width * $0.frame.height } ?? 0) {
                best = Host(frame: r, covers: covers)
            }
        } else {
            covers.append(r)
        }
    }
    return best
}

// MARK: - Overlay window

final class CatView: NSView {
    var world: World?
    var isCovered: (Cat) -> Bool = { _ in false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        world?.cats.filter { !isCovered($0) }.forEach { $0.draw(in: ctx) }
    }

    override func mouseDown(with event: NSEvent) {
        guard let world else { return }
        let p = convert(event.locationInWindow, from: nil)
        world.cats.last { $0.rect.contains(p) && !isCovered($0) }?.bolt(area: world.area)
    }
}

final class App: NSObject, NSApplicationDelegate {
    let app: String, clips: [String: Clip], hub: HubClient
    let view = CatView()
    var panel: NSPanel!
    var status: NSStatusItem!
    var host: Host?
    var tick = 0
    var last = CACurrentMediaTime()

    init(app: String, clips: [String: Clip], hub: HubClient) {
        self.app = app; self.clips = clips; self.hub = hub
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.contentView = view
        view.isCovered = { [unowned self] cat in
            guard let host else { return true }
            let r = cat.rect.offsetBy(dx: host.frame.minX, dy: host.frame.minY)
            return host.covers.contains { $0.intersects(r) }
        }

        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        status.button?.title = "🐈"
        let menu = NSMenu()
        menu.addItem(withTitle: "Unleash the cats", action: #selector(unleash), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        status.menu = menu

        hub.onEvent = { [unowned self] in view.world?.handle($0) }
        let frames = Timer(timeInterval: 1.0 / 30, repeats: true) { [unowned self] _ in frame() }
        RunLoop.main.add(frames, forMode: .common)
        let polls = Timer(timeInterval: 1, repeats: true) { [unowned self] _ in hub.poll() }
        RunLoop.main.add(polls, forMode: .common)
        print("Zaytoon is watching for \(app). Quit from the 🐈 menu or with Ctrl+C.")
    }

    @objc func unleash() {
        view.world?.handle(HubEvent(kind: "unleash", seconds: 30, cats: 8))
    }

    func frame() {
        let now = CACurrentMediaTime()
        let dt = min(now - last, 0.1)
        last = now
        tick += 1
        // Follow the window closely while it shows, and barely look when it does not.
        if tick % (host == nil ? 15 : 3) == 0 {
            host = findHost(app)
            if let host {
                if panel.frame != host.frame { panel.setFrame(host.frame, display: false) }
                if let world = view.world { world.area = host.frame.size }
                else { view.world = World(clips: clips, area: host.frame.size) }
                if !panel.isVisible { panel.orderFrontRegardless() }
            } else if panel.isVisible {
                panel.orderOut(nil)
            }
        }
        guard host != nil, let world = view.world else { return }
        world.step(dt)
        let mouse = NSEvent.mouseLocation
        let p = CGPoint(x: mouse.x - panel.frame.minX, y: mouse.y - panel.frame.minY)
        // Clicks go through to Discord unless the pointer is on a cat.
        panel.ignoresMouseEvents = !world.cats.contains { $0.rect.contains(p) && !view.isCovered($0) }
        view.needsDisplay = true
    }
}

// MARK: - Main

setvbuf(stdout, nil, _IOLBF, 0)
let args = CommandLine.arguments
func option(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    return args[i + 1]
}
guard let assets = option("--assets") else {
    print("usage: cat-overlay --assets DIR [--app Discord] [--hub URL] [--rim POINTS] [--snapshot FILE | --probe]")
    exit(2)
}
let clips: [String: Clip]
do {
    clips = try loadClips(URL(fileURLWithPath: assets).appendingPathComponent("zaytoon"))
} catch {
    print("Could not load Zaytoon from \(assets): \(error)")
    exit(1)
}
if let rim = option("--rim").flatMap(Double.init) { Cat.rim = CGFloat(rim) }
let target = option("--app") ?? "Discord"
guard let hubURL = URL(string: option("--hub") ?? "http://127.0.0.1:8765/events") else {
    print("Bad --hub URL")
    exit(2)
}
let hub = HubClient(url: hubURL)

if let file = option("--snapshot") {
    // Draws a takeover to a PNG with no window, to check the art and motion.
    let area = CGSize(width: 1000, height: 600)
    let world = World(clips: clips, area: area)
    world.handle(HubEvent(kind: "unleash", seconds: 60, cats: 8))
    let moments = [1.0, 3.0, 5.0]
    let ctx = CGContext(data: nil, width: 2000, height: 1200, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    var clock = 0.0
    for (i, moment) in moments.enumerated() {
        while clock < moment { world.step(1.0 / 30); clock += 1.0 / 30 }
        let cell = CGRect(x: CGFloat(i % 2) * area.width, y: CGFloat(1 - i / 2) * area.height,
                          width: area.width, height: area.height)
        ctx.saveGState()
        ctx.clip(to: cell)
        ctx.setFillColor(CGColor(gray: i % 3 == 0 ? 0.2 : 0.27, alpha: 1))
        ctx.fill(cell)
        ctx.translateBy(x: cell.minX, y: cell.minY)
        world.cats.forEach { $0.draw(in: ctx) }
        ctx.restoreGState()
    }
    // Last picture: Zaytoon alone on a stand-in for the message box.
    let alone = World(clips: clips, area: area)
    var tries = 0
    while alone.cats[0].state != "look" && tries < 60_000 { alone.step(1.0 / 30); tries += 1 }
    for _ in 0..<18 { alone.step(1.0 / 30) }
    ctx.setFillColor(CGColor(gray: 0.2, alpha: 1))
    ctx.fill(CGRect(x: 1000, y: 0, width: 1000, height: 600))
    ctx.setFillColor(CGColor(gray: 0.3, alpha: 1))
    ctx.fill(CGRect(x: 1020, y: 20, width: 960, height: Cat.rim - 20))
    ctx.translateBy(x: 1000, y: 0)
    alone.cats[0].draw(in: ctx)
    // Everyone must have gone home once their time is up.
    while clock < 75 { world.step(1.0 / 30); clock += 1.0 / 30 }
    print("cats left after the takeover: \(world.cats.count)")
    let png = NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
    try! png.write(to: URL(fileURLWithPath: file))
    exit(0)
}

if args.contains("--probe") {
    // Reports what the overlay would see, without showing anything.
    if let host = findHost(target) { print("\(target) window: \(host.frame), covered by \(host.covers.count)") }
    else { print("\(target) window: not on screen") }
    hub.onEvent = { print("event: \($0.kind)") }
    let timer = Timer(timeInterval: 0.3, repeats: true) { _ in hub.poll() }
    RunLoop.main.add(timer, forMode: .common)
    RunLoop.main.run(until: Date().addingTimeInterval(4))
    exit(0)
}

let nsApp = NSApplication.shared
nsApp.setActivationPolicy(.accessory)
let delegate = App(app: target, clips: clips, hub: hub)
nsApp.delegate = delegate
nsApp.run()
