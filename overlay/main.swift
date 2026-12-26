// Zaytoon on your desktop. Build and run with: make cat-overlay
import AppKit

/// One small see-through window per cat.
final class CatPanel: NSPanel {
    static let half: CGFloat = 88 * Cat.scale, up: CGFloat = 80 * Cat.scale, down: CGFloat = 43 * Cat.scale
    static let hang: CGFloat = 98 * Cat.scale  // from the hand down
    private let sprite = CALayer()
    var onPress: () -> Void = {}

    init() {
        super.init(contentRect: CGRect(x: 0, y: 0, width: CatPanel.half * 2, height: CatPanel.up + CatPanel.down),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .floating
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let view = ClickView()
        view.pressed = { [unowned self] in onPress() }
        view.wantsLayer = true
        contentView = view
        sprite.magnificationFilter = .nearest
        sprite.anchorPoint = .zero
        view.layer?.addSublayer(sprite)
    }

    // He may hang half out of the screen.
    override func constrainFrameRect(_ r: NSRect, to screen: NSScreen?) -> NSRect { r }

    func show(_ cat: Cat, mainHeight: CGFloat, mouse: CGPoint) {
        guard let (image, origin) = cat.picture else { orderOut(nil); return }
        let s = Cat.scale
        // Held, most of him is below the hand; standing, above his feet.
        let foot = cat.held ? CatPanel.hang : CatPanel.down
        setFrameOrigin(CGPoint(x: (cat.x - CatPanel.half).rounded(), y: (mainHeight - cat.y - foot).rounded()))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sprite.contents = image
        sprite.bounds = CGRect(x: 0, y: 0, width: CGFloat(image.width) * s, height: CGFloat(image.height) * s)
        sprite.position = CGPoint(x: CatPanel.half, y: foot)
        sprite.setAffineTransform(cat.placing(origin))
        CATransaction.commit()
        // Only his body takes clicks; all else goes to what is behind him.
        ignoresMouseEvents = !cat.held && !cat.body.contains(CGPoint(x: mouse.x, y: mainHeight - mouse.y))
        if !isVisible { orderFrontRegardless() }
    }
}

final class ClickView: NSView {
    var pressed: () -> Void = {}
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { pressed() }
}

final class App: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    let only: String?, hub: HubClient, verbose: Bool, world: World, face: NSImage?
    let scanner = Scanner()
    var status: NSStatusItem!
    var panels: [ObjectIdentifier: CatPanel] = [:]
    var windows: [Win] = []
    var boxes: [Box] = []
    var dock: CGRect?
    var scanned = !AXIsProcessTrusted()  // he waits for the first look round
    var tick = 0
    var last = CACurrentMediaTime()
    var movedAt = 0.0
    /// The mouse, y up. The rehearsal puts its own in place.
    var hand: () -> (at: CGPoint, down: Bool) = { (NSEvent.mouseLocation, NSEvent.pressedMouseButtons & 1 == 1) }
    var pressed: (cat: Cat, at: CGPoint)?
    var told = ""
    var signals: [DispatchSourceSignal] = []

    init(only: String?, clips: [String: Clip], face: NSImage?, hub: HubClient, verbose: Bool) {
        self.face = face
        self.only = only; self.hub = hub; self.verbose = verbose
        world = World(clips: clips, screens: readScreens())
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let face {
            face.size = NSSize(width: 20, height: 18)
            status.button?.image = face
        } else {
            status.button?.title = "🐈"
        }
        status.button?.toolTip = "Zaytoon"
        status.button?.setAccessibilityLabel("Zaytoon")
        let menu = NSMenu()
        menu.addItem(withTitle: "Call Zaytoon", action: #selector(call), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Unleash the cats", action: #selector(unleash), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Send the cats home", action: #selector(sendHome), keyEquivalent: "").target = self
        if !AXIsProcessTrusted() {
            menu.addItem(withTitle: "Let him find text boxes…", action: #selector(ask), keyEquivalent: "").target = self
            print("No Accessibility access: he knows windows, but not text boxes or the Dock's size. See his menu.")
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        status.menu = menu
        for s in [SIGINT, SIGTERM] {  // so that browsers are always set back
            signal(s, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: s, queue: .main)
            source.setEventHandler { NSApp.terminate(nil) }
            source.resume()
            signals.append(source)
        }
        hub.onEvent = { [unowned self] in world.handle($0) }
        every(1.0 / 30) { [unowned self] in frame() }
        every(0.7) { [unowned self] in scan() }
        every(1) { [unowned self] in hub.poll() }
        scan()
        if Bundle.main.bundlePath.hasSuffix(".app"), !AXIsProcessTrusted() { ask() }  // a downloaded app must ask for itself
        print("Zaytoon is out. Quit from his face in the menu bar or with Ctrl+C.")
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        item.action != #selector(sendHome) || world.cats.contains(where: \.visitor)
    }

    func applicationWillTerminate(_ note: Notification) { scanner.release() }

    private func every(_ seconds: Double, _ work: @escaping () -> Void) {
        RunLoop.main.add(Timer(timeInterval: seconds, repeats: true) { _ in work() }, forMode: .common)
    }

    @objc func call() { world.handle(HubEvent(kind: "call", seconds: nil, cats: nil)) }
    @objc func unleash() { world.handle(HubEvent(kind: "unleash", seconds: 30, cats: 8)) }
    @objc func sendHome() { world.handle(HubEvent(kind: "stop", seconds: nil, cats: nil)) }
    @objc func ask() {
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
    }

    func scan() {
        scanner.scan(windows.isEmpty ? readWindows() : windows) { [unowned self] in boxes = $0; dock = $1; scanned = true }
    }

    func frame() {
        let now = CACurrentMediaTime()
        let dt = min(now - last, 0.1)
        last = now
        tick += 1
        // Look closely only while a window is being moved.
        if tick % 3 == 0 || now - movedAt < 0.5 {
            let new = readWindows()
            if new.map(\.frame) != windows.map(\.frame) { movedAt = now }
            windows = new
            world.screens = readScreens()
            if scanned { world.update(findLedges(windows: windows, boxes: boxes, screens: world.screens, dock: dock, only: only)) }
        }
        guard scanned else { return }
        handle(dt)
        world.step(dt)
        draw()
        if verbose { tell() }
    }

    /// A click startles him, a drag picks him up. Asking where the mouse is, instead of waiting
    /// to be told, he can never stay stuck to a hand that has let go.
    private func handle(_ dt: Double) {
        guard let (cat, start) = pressed, let height = NSScreen.screens.first?.frame.height else { return }
        let (at, down) = hand()
        let p = CGPoint(x: at.x, y: height - at.y)
        if !down {
            if cat.held { cat.drop(world) } else { cat.bolt(world) }
            pressed = nil
        } else if cat.held {
            cat.drag(to: p, dt)
        } else if hypot(at.x - start.x, at.y - start.y) > 4 {
            cat.grab(at: p)
        }
    }

    private func draw() {
        let cats = world.ledges.isEmpty ? [] : world.cats
        let alive = Set(cats.map(ObjectIdentifier.init))
        for (id, panel) in panels where !alive.contains(id) { panel.close(); panels[id] = nil }
        guard let height = NSScreen.screens.first?.frame.height else { return }
        let mouse = hand().at
        for cat in cats {
            let id = ObjectIdentifier(cat)
            let panel = panels[id] ?? CatPanel()
            if panels[id] == nil {
                panels[id] = panel
                panel.onPress = { [unowned self, weak cat] in
                    if let cat { pressed = (cat, hand().at) }
                }
            }
            panel.show(cat, mainHeight: height, mouse: mouse)
        }
    }

    private func tell() {
        guard let cat = world.cats.first(where: { !$0.visitor }) else { return }
        let l = cat.spot.flatMap { world.ledge($0.ledge) }
        let now = "\(cat.held ? "held" : cat.airborne ? "leap" : cat.state) \(l.map { "\($0.kind) of \($0.app)" } ?? "-")"
        if now != told { told = now; print(now, "at", Int(cat.x), Int(cat.y)) }
    }
}

// MARK: - Main

setvbuf(stdout, nil, _IOLBF, 0)
let args = CommandLine.arguments
func option(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    return args[i + 1]
}
let bundled = Bundle.main.bundlePath.hasSuffix(".app")
guard let assets = option("--assets") ?? (bundled ? Bundle.main.resourcePath : nil) else {
    print("usage: cat-overlay --assets DIR [--app NAME] [--hub URL] [--verbose] [--ledges] [--selftest [--picture FILE]] [--rehearse SECONDS]")
    exit(2)
}
let clips: [String: Clip]
do {
    clips = try loadClips(URL(fileURLWithPath: assets).appendingPathComponent("zaytoon"))
} catch {
    print("Could not load Zaytoon from \(assets): \(error)")
    exit(1)
}
if args.contains("--selftest") { selfTest(clips, picture: option("--picture")) }

if args.contains("--ledges") {
    // Prints what he could stand on right now.
    let scanner = Scanner(), windows = readWindows()
    func scan(then next: @escaping ([Box], CGRect?) -> Void) { scanner.scan(windows, done: next) }
    scan { _, _ in
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {  // browsers need a moment to show their pages
            scan { boxes, dock in
                for l in findLedges(windows: windows, boxes: boxes, screens: readScreens(), dock: dock, only: option("--app")) {
                    print(l.kind, "of", l.app, "y", Int(l.y), l.spans.map { "\(Int($0.lowerBound))-\(Int($0.upperBound))" }, l.focused ? "focused" : "")
                }
                scanner.release()
                exit(0)
            }
        }
    }
    RunLoop.main.run(until: Date().addingTimeInterval(15))
    print("no answer (is Accessibility access on?)")
    exit(1)
}

guard let hubURL = URL(string: option("--hub") ?? "http://127.0.0.1:8765/events") else {
    print("Bad --hub URL")
    exit(2)
}
let nsApp = NSApplication.shared
nsApp.setActivationPolicy(.accessory)
let delegate = App(only: option("--app"), clips: clips,
                   face: NSImage(contentsOfFile: assets + "/zaytoon/icon.png"), hub: HubClient(url: hubURL), verbose: args.contains("--verbose"))
nsApp.delegate = delegate
var rehearsal: Rehearsal?
if let seconds = option("--rehearse").flatMap(Double.init) { rehearsal = Rehearsal(delegate, seconds) }
nsApp.run()
