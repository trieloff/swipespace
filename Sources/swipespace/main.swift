import Cocoa
import ApplicationServices

// MARK: - Direction

enum Direction: String {
    case up, down, left, right
}

// MARK: - AX helpers

func axCopy(_ element: AXUIElement, _ attr: String) -> AnyObject? {
    var value: AnyObject?
    let err = AXUIElementCopyAttributeValue(element, attr as CFString, &value)
    return err == .success ? value : nil
}

func axBool(_ element: AXUIElement, _ attr: String) -> Bool {
    (axCopy(element, attr) as? Bool) ?? false
}

func axPoint(_ element: AXUIElement, _ attr: String) -> CGPoint? {
    guard let v = axCopy(element, attr), CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
    var pt = CGPoint.zero
    AXValueGetValue(v as! AXValue, .cgPoint, &pt)
    return pt
}

func axSize(_ element: AXUIElement, _ attr: String) -> CGSize? {
    guard let v = axCopy(element, attr), CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
    var sz = CGSize.zero
    AXValueGetValue(v as! AXValue, .cgSize, &sz)
    return sz
}

func axSetPoint(_ element: AXUIElement, _ attr: String, _ pt: CGPoint) {
    var p = pt
    if let v = AXValueCreate(.cgPoint, &p) {
        AXUIElementSetAttributeValue(element, attr as CFString, v)
    }
}

func axSetBool(_ element: AXUIElement, _ attr: String, _ b: Bool) {
    AXUIElementSetAttributeValue(element, attr as CFString, b as CFBoolean)
}

// MARK: - Coordinate conversion
//
// AX uses Quartz: origin top-left of primary screen, Y grows down.
// NSScreen uses Cocoa: origin bottom-left of primary screen, Y grows up.

let primaryMaxY: CGFloat = NSScreen.screens.first?.frame.maxY ?? 0

func quartzToCocoa(_ rect: CGRect) -> CGRect {
    CGRect(x: rect.minX, y: primaryMaxY - rect.maxY, width: rect.width, height: rect.height)
}

func cocoaTopLeftInQuartz(_ s: NSScreen) -> CGPoint {
    CGPoint(x: s.frame.minX, y: primaryMaxY - s.frame.maxY)
}

func screenContaining(quartzRect: CGRect) -> NSScreen? {
    let c = quartzToCocoa(quartzRect)
    let center = CGPoint(x: c.midX, y: c.midY)
    return NSScreen.screens.first { $0.frame.contains(center) }
}

// MARK: - Adjacency
//
// From source screen S in direction D, prefer screens whose perpendicular range
// includes the focused window's center. Fall back to any screen overlapping S
// on the perpendicular axis. Pick the nearest one along D.

func neighborScreen(from source: NSScreen, anchor: CGPoint, direction: Direction) -> NSScreen? {
    let candidates = NSScreen.screens.filter { $0 != source }

    func gap(_ s: NSScreen) -> CGFloat? {
        switch direction {
        case .up:    let g = s.frame.minY - source.frame.maxY; return g >= 0 ? g : nil
        case .down:  let g = source.frame.minY - s.frame.maxY; return g >= 0 ? g : nil
        case .left:  let g = source.frame.minX - s.frame.maxX; return g >= 0 ? g : nil
        case .right: let g = s.frame.minX - source.frame.maxX; return g >= 0 ? g : nil
        }
    }
    func perpContainsAnchor(_ s: NSScreen) -> Bool {
        switch direction {
        case .up, .down:    return anchor.x >= s.frame.minX && anchor.x <= s.frame.maxX
        case .left, .right: return anchor.y >= s.frame.minY && anchor.y <= s.frame.maxY
        }
    }
    func perpOverlapsSource(_ s: NSScreen) -> Bool {
        switch direction {
        case .up, .down:    return s.frame.maxX > source.frame.minX && s.frame.minX < source.frame.maxX
        case .left, .right: return s.frame.maxY > source.frame.minY && s.frame.minY < source.frame.maxY
        }
    }

    let strict = candidates.compactMap { s -> (NSScreen, CGFloat)? in
        guard let g = gap(s), perpContainsAnchor(s) else { return nil }
        return (s, g)
    }
    if let pick = strict.min(by: { $0.1 < $1.1 }) { return pick.0 }

    let loose = candidates.compactMap { s -> (NSScreen, CGFloat)? in
        guard let g = gap(s), perpOverlapsSource(s) else { return nil }
        return (s, g)
    }
    return loose.min(by: { $0.1 < $1.1 })?.0
}

// MARK: - Permissions

func ensureAccessibility() {
    let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
    let opts = [promptKey: true] as CFDictionary
    if !AXIsProcessTrustedWithOptions(opts) {
        FileHandle.standardError.write(Data(
            "swipespace: needs Accessibility permission. Grant it in System Settings → Privacy & Security → Accessibility, then re-run.\n".utf8))
        exit(2)
    }
}

// MARK: - Move flow

let kAXFullScreen = "AXFullScreen"

func focusedWindow() -> AXUIElement? {
    guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
    let appEl = AXUIElementCreateApplication(app.processIdentifier)
    var win: AnyObject?
    let err = AXUIElementCopyAttributeValue(appEl, kAXFocusedWindowAttribute as CFString, &win)
    guard err == .success, let w = win else { return nil }
    return (w as! AXUIElement)
}

@discardableResult
func waitFor(_ predicate: () -> Bool, timeout: TimeInterval, step: TimeInterval = 0.04) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if predicate() { return true }
        Thread.sleep(forTimeInterval: step)
    }
    return predicate()
}

func die(_ msg: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data("swipespace: \(msg)\n".utf8))
    exit(code)
}

func moveFocusedWindow(direction: Direction) {
    guard let win = focusedWindow() else { die("no focused window") }
    guard let pos = axPoint(win, kAXPositionAttribute as String),
          let sz  = axSize(win, kAXSizeAttribute as String) else {
        die("could not read window frame (is the focused app's window AX-accessible?)")
    }
    let qFrame = CGRect(origin: pos, size: sz)
    guard let source = screenContaining(quartzRect: qFrame) else {
        die("focused window is not on a known screen")
    }
    let cocoaCenter = CGPoint(x: qFrame.midX, y: primaryMaxY - qFrame.midY)
    guard let target = neighborScreen(from: source, anchor: cocoaCenter, direction: direction) else {
        // No neighbor in that direction — silent no-op so the gesture feels natural at edges.
        return
    }

    let wasFullscreen = axBool(win, kAXFullScreen)
    if wasFullscreen {
        axSetBool(win, kAXFullScreen, false)
        waitFor({ !axBool(win, kAXFullScreen) }, timeout: 2.5)
    }

    let targetTopLeft = cocoaTopLeftInQuartz(target)
    axSetPoint(win, kAXPositionAttribute as String, targetTopLeft)

    // Confirm the window is now on the target screen before re-entering fullscreen,
    // otherwise macOS may re-fullscreen it on the original display.
    waitFor({
        guard let p = axPoint(win, kAXPositionAttribute as String),
              let s = axSize(win, kAXSizeAttribute as String) else { return false }
        return screenContaining(quartzRect: CGRect(origin: p, size: s)) == target
    }, timeout: 1.0)

    if wasFullscreen {
        axSetBool(win, kAXFullScreen, true)
    }
}

// MARK: - CLI

func usage() -> Never {
    FileHandle.standardError.write(Data("""
    usage: swipespace --direction up|down|left|right [--dry-run]
           swipespace --info

    """.utf8))
    exit(64)
}

func printInfo() {
    print("Screens (Cocoa frames, primary first):")
    for (i, s) in NSScreen.screens.enumerated() {
        let f = s.frame
        let mark = (s == NSScreen.screens.first) ? " (primary)" : ""
        print(String(format: "  [%d] x=%.0f y=%.0f w=%.0f h=%.0f%@", i, f.minX, f.minY, f.width, f.height, mark))
    }
    if let win = focusedWindow(),
       let pos = axPoint(win, kAXPositionAttribute as String),
       let sz  = axSize(win, kAXSizeAttribute as String),
       let src = screenContaining(quartzRect: CGRect(origin: pos, size: sz)) {
        let app = NSWorkspace.shared.frontmostApplication?.localizedName ?? "?"
        print("Focused: \(app)  fullscreen=\(axBool(win, kAXFullScreen))  on screen index=\(NSScreen.screens.firstIndex(of: src) ?? -1)")
        let cocoaCenter = CGPoint(x: pos.x + sz.width/2, y: primaryMaxY - (pos.y + sz.height/2))
        for d in [Direction.up, .down, .left, .right] {
            let n = neighborScreen(from: src, anchor: cocoaCenter, direction: d)
            let idx = n.flatMap { NSScreen.screens.firstIndex(of: $0) }.map(String.init) ?? "—"
            print("  \(d.rawValue.padding(toLength: 5, withPad: " ", startingAt: 0)) -> screen \(idx)")
        }
    } else {
        print("Focused: (none / unreadable)")
    }
}

var directionArg: String?
var dryRun = false
var info = false
var args = Array(CommandLine.arguments.dropFirst())
while !args.isEmpty {
    let a = args.removeFirst()
    switch a {
    case "--direction", "-d":
        guard !args.isEmpty else { usage() }
        directionArg = args.removeFirst()
    case "--dry-run":
        dryRun = true
    case "--info":
        info = true
    case "-h", "--help":
        usage()
    default:
        usage()
    }
}

ensureAccessibility()

if info {
    printInfo()
    exit(0)
}

guard let dArg = directionArg, let dir = Direction(rawValue: dArg) else { usage() }

if dryRun {
    guard let win = focusedWindow(),
          let pos = axPoint(win, kAXPositionAttribute as String),
          let sz  = axSize(win, kAXSizeAttribute as String),
          let src = screenContaining(quartzRect: CGRect(origin: pos, size: sz)) else {
        die("dry-run: no readable focused window")
    }
    let cocoaCenter = CGPoint(x: pos.x + sz.width/2, y: primaryMaxY - (pos.y + sz.height/2))
    let target = neighborScreen(from: src, anchor: cocoaCenter, direction: dir)
    let srcIdx = NSScreen.screens.firstIndex(of: src) ?? -1
    let tgtIdx = target.flatMap { NSScreen.screens.firstIndex(of: $0) }.map(String.init) ?? "— (no neighbor)"
    print("would move from screen \(srcIdx) to screen \(tgtIdx) (fullscreen=\(axBool(win, kAXFullScreen)))")
    exit(0)
}

moveFocusedWindow(direction: dir)
