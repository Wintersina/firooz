// What is on the screen that a cat can stand on: windows, text boxes, the Dock, the floor.
// Everything here is in global coordinates with y going DOWN from the top of the main screen.
import AppKit
import ApplicationServices

struct Win { let id: Int; let pid: pid_t; let app: String; let frame: CGRect }

/// A text box, placed relative to its window so that it moves along between two scans.
struct Box { let window: Int; let key: UInt; let place: CGRect; let focused: Bool }

struct Screen { let frame: CGRect; let visible: CGRect }

struct Ledge {
    enum Kind { case box, window, dock, floor }
    let id: String
    let kind: Kind
    let app: String
    let left: CGFloat  // of the whole edge, covered or not: what a cat's place is measured from
    let y: CGFloat
    let spans: [ClosedRange<CGFloat>]  // the parts nothing covers
    var focused = false

    func span(at x: CGFloat) -> ClosedRange<CGFloat>? { spans.first { $0.contains(x) } }
}

let headroom: CGFloat = 52  // a lying cat's height
let narrowest: CGFloat = 120

/// The ledges a cat can use. windows: front to back.
func findLedges(windows: [Win], boxes: [Box], screens: [Screen], dock: CGRect?, only: String?) -> [Ledge] {
    var out: [Ledge] = []

    func add(_ id: String, _ kind: Ledge.Kind, _ app: String, _ edge: CGRect, under covers: ArraySlice<Win>,
             focused: Bool = false) {
        let y = edge.minY
        var spans: [ClosedRange<CGFloat>] = []
        for s in screens where y - headroom >= s.visible.minY && y <= s.frame.maxY - 10 {
            let a = max(edge.minX, s.frame.minX), b = min(edge.maxX, s.frame.maxX)
            if a < b { spans.append(a...b) }
        }
        for c in covers where c.frame.minY < y + 6 && c.frame.maxY > y - 40 {
            spans = spans.flatMap { cut($0, c.frame.minX, c.frame.maxX) }
        }
        spans.removeAll { $0.upperBound - $0.lowerBound < narrowest }
        if !spans.isEmpty {
            out.append(Ledge(id: id, kind: kind, app: app, left: edge.minX, y: y, spans: spans, focused: focused))
        }
    }

    for (i, w) in windows.enumerated() where only.map({ w.app.hasPrefix($0) }) ?? true {
        let covers = windows[..<i]
        if w.frame.width >= 200, w.frame.height >= 120 {
            add("w\(w.id)", .window, w.app, w.frame.insetBy(dx: 8, dy: 0), under: covers)
        }
        for b in boxes where b.window == w.id {
            let r = b.place.offsetBy(dx: w.frame.minX, dy: w.frame.minY)
            // Scrolled out of its window, it is no place to lie.
            guard r.minY > w.frame.minY + 4, r.minY < w.frame.maxY - 10 else { continue }
            add("b\(w.id):\(b.key)", .box, w.app, r.intersection(w.frame), under: covers, focused: b.focused)
        }
    }
    guard only == nil else { return out }
    for (i, s) in screens.enumerated() {
        var spans = [s.frame.minX...s.frame.maxX]
        if let dock, s.frame.contains(CGPoint(x: dock.midX, y: dock.minY + 5)) {
            spans = spans.flatMap { cut($0, dock.minX, dock.maxX) }
            out.append(Ledge(id: "dock", kind: .dock, app: "Dock", left: dock.minX, y: dock.minY,
                             spans: [dock.minX...dock.maxX]))
        }
        spans.removeAll { $0.upperBound - $0.lowerBound < narrowest }
        out.append(Ledge(id: "f\(i)", kind: .floor, app: "Desktop", left: s.frame.minX, y: s.frame.maxY, spans: spans))
    }
    return out
}

private func cut(_ r: ClosedRange<CGFloat>, _ a: CGFloat, _ b: CGFloat) -> [ClosedRange<CGFloat>] {
    if b <= r.lowerBound || a >= r.upperBound { return [r] }
    var out: [ClosedRange<CGFloat>] = []
    if a > r.lowerBound { out.append(r.lowerBound...a) }
    if b < r.upperBound { out.append(b...r.upperBound) }
    return out
}

// MARK: - Asking macOS

func readScreens() -> [Screen] {
    guard let main = NSScreen.screens.first else { return [] }
    func flip(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX, y: main.frame.height - r.maxY, width: r.width, height: r.height)
    }
    return NSScreen.screens.map { Screen(frame: flip($0.frame), visible: flip($0.visibleFrame)) }
}

/// Ordinary windows, front to back. Needs no permission.
func readWindows() -> [Win] {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        as? [[String: Any]] ?? []
    let me = ProcessInfo.processInfo.processIdentifier
    return list.compactMap { w in
        guard w[kCGWindowLayer as String] as? Int == 0,
              let id = w[kCGWindowNumber as String] as? Int,
              let pid = w[kCGWindowOwnerPID as String] as? pid_t, pid != me,
              (w[kCGWindowAlpha as String] as? Double ?? 1) > 0,
              let bounds = w[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
        return Win(id: id, pid: pid, app: w[kCGWindowOwnerName as String] as? String ?? "?", frame: frame)
    }
}

private func attribute(_ e: AXUIElement, _ name: String) -> AnyObject? {
    var v: AnyObject?
    return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
}

private func element(_ e: AXUIElement, _ name: String) -> AXUIElement? {
    guard let v = attribute(e, name), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
    return (v as! AXUIElement)
}

private func frame(_ e: AXUIElement) -> CGRect? {
    guard let v = attribute(e, "AXFrame"), CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
    var r = CGRect.zero
    return AXValueGetValue(v as! AXValue, .cgRect, &r) ? r : nil
}

/// Finds text boxes through Accessibility, away from the main thread. It asks only for the kind
/// and place of things, never for what is written in them.
final class Scanner {
    private struct Known { var webs: [AXUIElement]; var boxes: [AXUIElement]; var walked: Double }

    private static let roles: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"]
    private static let browsers: Set<String> = [
        "com.brave.Browser", "com.google.Chrome", "com.microsoft.edgemac", "com.vivaldi.Vivaldi",
        "com.operasoftware.Opera", "org.chromium.Chromium", "company.thebrowser.Browser",
    ]
    private let queue = DispatchQueue(label: "scanner", qos: .utility)
    private var known: [Int: Known] = [:]
    private var woken: [pid_t: String] = [:]
    private var seen: Set<pid_t> = []
    private var busy = false

    func scan(_ windows: [Win], done: @escaping ([Box], CGRect?) -> Void) {
        guard !busy, AXIsProcessTrusted() else { return }
        busy = true
        // A window wholly behind another one has no edge to stand on.
        let open = windows.enumerated().filter { i, w in
            w.frame.width >= 200 && !windows[..<i].contains { $0.frame.contains(w.frame) }
        }.prefix(10).map(\.element)
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        queue.async {
            let boxes = self.read(open, front: front)
            let dock = self.readDock()
            DispatchQueue.main.async { self.busy = false; done(boxes, dock) }
        }
    }

    /// Browsers go back to how they were.
    func release() {
        queue.sync {
            for (pid, name) in woken {
                AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), name as CFString, kCFBooleanFalse)
            }
            woken = [:]
        }
    }

    private func read(_ windows: [Win], front: pid_t?) -> [Box] {
        known = known.filter { id, _ in windows.contains { $0.id == id } }
        var out: [Box] = []
        for (pid, wins) in Dictionary(grouping: windows, by: \.pid) {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.3)
            wake(app, pid)
            let focus = pid == front ? element(app, "AXFocusedUIElement") : nil
            let sheets = (attribute(app, "AXWindows") as? [AXUIElement] ?? []).map { ($0, frame($0)) }
            for w in wins {
                guard let ax = sheets.first(where: { near($0.1, w.frame) })?.0 else { continue }
                out += read(w, ax, focus)
            }
        }
        return out
    }

    private func read(_ w: Win, _ ax: AXUIElement, _ focus: AXUIElement?) -> [Box] {
        let now = CACurrentMediaTime()
        // Walking a whole window is slow, asking again about what it held is not.
        if known[w.id].map({ now - $0.walked > ($0.webs.isEmpty ? 3 : 8) || $0.webs.contains { frame($0) == nil } }) ?? true {
            known[w.id] = walk(ax, now)
        }
        guard let k = known[w.id] else { return [] }
        var out: [Box] = []
        for e in k.boxes + k.webs.flatMap(fields) {
            if attribute(e, "AXSubrole") as? String == "AXSecureTextField" { continue }
            guard let inner = frame(e) else { continue }
            let r = outline(e, inner)
            guard r.width >= 150, (16...260).contains(r.height) else { continue }
            out.append(Box(window: w.id, key: CFHash(e), place: r.offsetBy(dx: -w.frame.minX, dy: -w.frame.minY),
                           focused: focus.map { CFEqual($0, e) } ?? false))
        }
        return out
    }

    private func walk(_ window: AXUIElement, _ now: Double) -> Known {
        var out = Known(webs: [], boxes: [], walked: now)
        var todo = [window], i = 0
        while i < todo.count, i < 1500, CACurrentMediaTime() - now < 0.4 {
            let e = todo[i]
            i += 1
            let role = attribute(e, "AXRole") as? String ?? ""
            if role == "AXWebArea" {
                out.webs.append(e)
            } else if Scanner.roles.contains(role) {
                out.boxes.append(e)
            } else {
                todo += attribute(e, "AXChildren") as? [AXUIElement] ?? []
            }
        }
        return out
    }

    /// The text boxes in sight on a web page.
    private func fields(_ web: AXUIElement) -> [AXUIElement] {
        let ask: [String: Any] = [
            "AXSearchKey": "AXTextFieldSearchKey", "AXDirection": "AXDirectionNext",
            "AXResultsLimit": 20, "AXVisibleOnly": true, "AXImmediateDescendantsOnly": false,
        ]
        var v: AnyObject?
        AXUIElementCopyParameterizedAttributeValue(
            web, "AXUIElementsForSearchPredicate" as CFString, ask as CFDictionary, &v)
        return v as? [AXUIElement] ?? []
    }

    /// Pages report only where the writing goes. The drawn box is a parent that sits evenly round it.
    private func outline(_ e: AXUIElement, _ inner: CGRect) -> CGRect {
        var out = inner, at = e
        for _ in 0..<6 {
            guard let up = element(at, "AXParent"), let r = frame(up),
                  r.insetBy(dx: -1, dy: -1).contains(out),
                  r.height <= inner.height + 44, r.width <= inner.width + 280,
                  abs((inner.minY - r.minY) - (r.maxY - inner.maxY)) <= 10 else { break }
            out = r
            at = up
        }
        return out
    }

    /// Chromium shows its pages to Accessibility only when asked.
    private func wake(_ app: AXUIElement, _ pid: pid_t) {
        guard seen.insert(pid).inserted, let running = NSRunningApplication(processIdentifier: pid),
              let bundle = running.bundleURL else { return }
        let electron = bundle.appendingPathComponent("Contents/Frameworks/Electron Framework.framework").path
        let name: String
        if FileManager.default.fileExists(atPath: electron) { name = "AXManualAccessibility" }
        else if Scanner.browsers.contains(running.bundleIdentifier ?? "") { name = "AXEnhancedUserInterface" }
        else { return }
        if attribute(app, name) as? Bool == true { return }  // someone else needs it: leave it be
        // Brave answers with an error and does it all the same.
        AXUIElementSetAttributeValue(app, name as CFString, kCFBooleanTrue)
        woken[pid] = name
    }

    private func readDock() -> CGRect? {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first,
              let bar = (attribute(AXUIElementCreateApplication(dock.processIdentifier), "AXChildren")
                as? [AXUIElement])?.first,
              let r = frame(bar), r.width > r.height else { return nil }
        // The bar says it begins a little above the glass one sees; the things in it begin with the glass.
        // One under the pointer may be magnified, so the lowest counts.
        let tops = (attribute(bar, "AXChildren") as? [AXUIElement] ?? []).compactMap { frame($0)?.minY }
        let top = max(r.minY, tops.max() ?? r.minY)
        let corner: CGFloat = 20  // round: nothing to stand on
        return CGRect(x: r.minX + corner, y: top, width: r.width - 2 * corner, height: r.maxY - top)
    }

    private func near(_ a: CGRect?, _ b: CGRect) -> Bool {
        guard let a else { return false }
        return abs(a.minX - b.minX) < 4 && abs(a.minY - b.minY) < 4
            && abs(a.width - b.width) < 4 && abs(a.height - b.height) < 4
    }
}
