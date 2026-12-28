// lumi: brightness keys for external monitors. No permissions; the only UI is
// a copy of the macOS brightness overlay, on the external monitor.
// While an external display is connected, hidutil turns the brightness keys into
// F18/F19, which we receive as ordinary global hotkeys. Lid open or closed.
// Logi Options+ sends F14/F15 instead: macOS steps the built-in panel on those by
// itself (even though we get the hotkey too), so there we step only the monitors.
//   lumi            run (launchd starts it)
//   lumi --test     self-check
//   lumi --up|--down  one step now, without the keys
//   LUMI_FORCE=1    act as if an external display were connected (debug)
import Carbon
import Cocoa
import IOKit
import SwiftUI

let m1ddcPath = "/opt/homebrew/bin/m1ddc"
let force = ProcessInfo.processInfo.environment["LUMI_FORCE"] != nil

func log(_ s: String) {
    FileHandle.standardError.write(Data("\(Date().formatted(.iso8601)) \(s)\n".utf8))
}

/// The next of 16 notches, like macOS: from a level between two notches it lands on the nearest
/// one in that direction. Monitors only store whole numbers (68.75 reads back as 69), so a
/// level within a quarter notch counts as being on it.
func stepped(_ value: Double, up: Bool, max: Double) -> Double {
    let notch = value / max * 16
    let next = up ? (notch + 0.25).rounded(.down) + 1 : (notch - 0.25).rounded(.up) - 1
    return min(16, Swift.max(0, next)) / 16 * max
}

@discardableResult
func run(_ path: String, _ args: [String]) -> (ok: Bool, out: String) {
    let p = Process(), pipe = Pipe()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { log("cannot run \(path): \(error)"); return (false, "") }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return (p.terminationStatus == 0,
            String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
}

// MARK: displays

func onlineDisplays() -> [CGDirectDisplayID] {
    var ids = [CGDirectDisplayID](repeating: 0, count: 16), n: UInt32 = 0
    CGGetOnlineDisplayList(16, &ids, &n)
    return Array(ids.prefix(Int(n)))
}
func externals() -> [CGDirectDisplayID] { onlineDisplays().filter { CGDisplayIsBuiltin($0) == 0 } }

func uuid(_ id: CGDirectDisplayID) -> String? {
    guard let u = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return nil }
    return CFUUIDCreateString(nil, u) as String?
}

// Built-in panel: private framework, the only way to set it on Apple Silicon.
let displayServices = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW)
typealias GetFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
typealias SetFn = @convention(c) (CGDirectDisplayID, Float) -> Int32
let getBuiltin = dlsym(displayServices, "DisplayServicesGetBrightness").map { unsafeBitCast($0, to: GetFn.self) }
let setBuiltin = dlsym(displayServices, "DisplayServicesSetBrightness").map { unsafeBitCast($0, to: SetFn.self) }

func stepBuiltin(up: Bool) {
    for id in onlineDisplays() where CGDisplayIsBuiltin(id) != 0 {
        var v: Float = 0
        guard let getBuiltin, let setBuiltin, getBuiltin(id, &v) == 0 else { continue }
        _ = setBuiltin(id, Float(stepped(Double(v), up: up, max: 1)))
    }
}

// Copy of the macOS 27 brightness overlay, which macOS itself only shows for displays it
// controls. Sizes, colors and position were measured on the original (points).
final class BarView: NSView {
    var level = 0.0 { didSet { needsDisplay = true } }  // 0...1
    static let size = NSSize(width: 308, height: 66)
    private let sun = NSImage(systemSymbolName: "sun.max.fill", accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: 25, weight: .medium).applying(.init(paletteColors: [.white])))

    override func draw(_ dirty: NSRect) {
        func shape(_ r: NSRect) -> NSBezierPath {
            NSBezierPath(cgPath: Path(roundedRect: r, cornerRadius: r.height / 2, style: .continuous).cgPath)
        }
        let pill = shape(bounds)
        NSColor(srgbRed: 33 / 255, green: 33 / 255, blue: 33 / 255, alpha: 1).setFill()
        pill.fill()

        // Hairline that catches the light at the top and bottom only.
        NSGraphicsContext.saveGraphicsState()
        let rim = shape(bounds)
        rim.append(shape(bounds.insetBy(dx: 0.75, dy: 0.75)))
        rim.windingRule = .evenOdd
        rim.addClip()
        let light = NSColor(white: 1, alpha: 0.42), none = NSColor(white: 1, alpha: 0)
        NSGradient(colorsAndLocations: (light, 0), (none, 0.3), (none, 0.7), (light, 1))?.draw(in: bounds, angle: 90)
        NSGraphicsContext.restoreGraphicsState()

        if let sun {
            sun.draw(in: NSRect(x: 36.25 - sun.size.width / 2, y: 33.75 - sun.size.height / 2,
                                width: sun.size.width, height: sun.size.height))
        }

        let bar = NSRect(x: 62.5, y: 31, width: 214, height: 4), pitch = (bar.width + 1) / 16
        NSBezierPath(roundedRect: bar, xRadius: 2, yRadius: 2).addClip()
        for i in 0..<16 {
            var r = NSRect(x: bar.minX + Double(i) * pitch, y: bar.minY, width: pitch - 1, height: bar.height)
            NSColor(srgbRed: 88 / 255, green: 88 / 255, blue: 88 / 255, alpha: 1).setFill()
            r.fill()
            r.size.width *= min(1, max(0, level * 16 - Double(i)))
            NSColor.white.setFill()
            r.fill()
        }
    }
}

final class Overlay {
    private let view = BarView(frame: NSRect(origin: .zero, size: BarView.size))
    private let panel = NSPanel(contentRect: NSRect(origin: .zero, size: BarView.size),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private var hide: DispatchWorkItem?
    private static var all: [CGDirectDisplayID: Overlay] = [:]

    private init() {
        panel.contentView = view
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.level = NSWindow.Level(rawValue: 2005)  // same as the original
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.alphaValue = 0
    }

    static func show(_ id: CGDirectDisplayID, level: Double) {  // main thread
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        guard let screen = NSScreen.screens.first(where: { $0.deviceDescription[key] as? CGDirectDisplayID == id }) else { return }
        let o = all[id] ?? Overlay()
        all[id] = o
        o.show(on: screen, level: level)
    }

    private func show(on screen: NSScreen, level: Double) {
        view.level = level
        panel.setFrameOrigin(NSPoint(x: screen.frame.maxX - 12.5 - BarView.size.width,
                                     y: screen.visibleFrame.maxY - 9 - BarView.size.height))
        panel.orderFrontRegardless()
        fade(to: 1, 0.12)
        hide?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.fade(to: 0, 0.35) }
        hide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.1, execute: work)
    }
    private func fade(to alpha: CGFloat, _ seconds: Double) {
        NSAnimationContext.runAnimationGroup { $0.duration = seconds; panel.animator().alphaValue = alpha }
    }
}

// External monitors: DDC is slow, so it lives on its own queue and only the newest target is sent.
final class Monitors {
    private let queue = DispatchQueue(label: "ddc")
    private var state: [String: (value: Double, max: Double)] = [:]
    private var lastUse = Date.distantPast
    private let lock = NSLock()
    private var pending = 0

    func step(up: Bool) {
        lock.withLock { pending += up ? 1 : -1 }
        queue.async { self.flush() }
    }
    func wait() { queue.sync {} }

    private func flush() {
        let steps = lock.withLock { let p = pending; pending = 0; return p }
        guard steps != 0 else { return }
        // Re-read after a pause: the monitor's own buttons may have changed the level.
        let stale = Date().timeIntervalSince(lastUse) > 5
        for id in externals() {
            guard let u = uuid(id) else { continue }
            if stale || state[u] == nil, let v = read(u, "get") {
                state[u] = (v, state[u]?.max ?? read(u, "max") ?? 100)
            }
            // ponytail: monitors that never answer reads start from 50%
            var s = state[u] ?? (50, 100)
            for _ in 0..<abs(steps) { s.value = stepped(s.value, up: steps > 0, max: s.max) }
            state[u] = s
            DispatchQueue.main.async { [level = s.value / s.max] in Overlay.show(id, level: level) }
            let ok = run(m1ddcPath, ["display", u, "set", "luminance", String(Int(s.value.rounded()))]).ok
            log("\(u) -> \(Int(s.value.rounded()))/\(Int(s.max)) \(ok ? "ok" : "FAILED (no DDC on this connection?)")")
        }
        lastUse = Date()
    }
    private func read(_ u: String, _ verb: String) -> Double? {
        let r = run(m1ddcPath, ["display", u, verb, "luminance"])
        guard r.ok, let v = Double(r.out), v >= 0, verb == "get" || v > 0 else { return nil }
        return v
    }
}
let monitors = Monitors()

func step(up: Bool, builtin: Bool = true) {
    if builtin { stepBuiltin(up: up) }
    monitors.step(up: up)
}

// MARK: key remap (brightness keys -> F18 down / F19 up)

// ponytail: replaces any other hidutil remap; merge with the existing list if you ever use one
func setRemap(_ on: Bool) {
    let f18 = 0x7_0000_006D, f19 = 0x7_0000_006E
    let map = [(0xFF01_0000_0021, f18), (0xFF01_0000_0020, f19),  // Apple keyboards
               (0xFF_0000_0005, f18), (0xFF_0000_0004, f19),      // built-in keyboard (FnFunctionUsageMap in ioreg)
               (0xC_0000_0070, f18), (0xC_0000_006F, f19)]        // other keyboards
        .map { "{\"HIDKeyboardModifierMappingSrc\":\($0.0),\"HIDKeyboardModifierMappingDst\":\($0.1)}" }
    let list = on ? map.joined(separator: ",") : ""
    if !run("/usr/bin/hidutil", ["property", "--set", "{\"UserKeyMapping\":[\(list)]}"]).ok { log("hidutil failed") }
}

var active = false
var refreshWork: DispatchWorkItem?
/// Displays and keyboards arrive in bursts of events: wait for them to settle.
func refreshSoon() {
    refreshWork?.cancel()
    refreshWork = DispatchWorkItem {
        let on = force || !externals().isEmpty
        if on != active { log(on ? "external display: keys on" : "no external display: keys back to macOS") }
        if on || active { setRemap(on) }  // re-applied so that new keyboards get it too
        active = on
        if !on { stopRepeat() }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: refreshWork!)
}

// MARK: hotkeys

var repeatTimer: Timer?
func stopRepeat() { repeatTimer?.invalidate(); repeatTimer = nil }
func keyDown(up: Bool, builtin: Bool) {
    guard active else { return }
    stopRepeat()
    step(up: up, builtin: builtin)
    var left = 20  // a lost key-up cannot run away
    repeatTimer = Timer(fire: Date() + 0.4, interval: 0.09, repeats: true) { _ in
        left -= 1
        if left < 0 { stopRepeat() } else { step(up: up, builtin: builtin) }
    }
    RunLoop.main.add(repeatTimer!, forMode: .common)
}

func registerHotkeys() -> Bool {
    var specs = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                 EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
    InstallEventHandler(GetEventDispatcherTarget(), { _, event, _ in
        var id = EventHotKeyID()
        GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                          nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
        if GetEventKind(event) == UInt32(kEventHotKeyPressed) { keyDown(up: id.id % 2 == 0, builtin: id.id <= 2) } else { stopRepeat() }
        return noErr
    }, 2, &specs, nil, nil)
    return [(kVK_F18, 1), (kVK_F19, 2), (kVK_F14, 3), (kVK_F15, 4)].allSatisfy { key, id in
        var ref: EventHotKeyRef?
        return RegisterEventHotKey(UInt32(key), 0, EventHotKeyID(signature: 0x6C75_6D69, id: UInt32(id)),
                                   GetEventDispatcherTarget(), 0, &ref) == noErr
    }
}

// MARK: main

switch CommandLine.arguments.dropFirst().first {
case "--test":
    precondition(stepped(50, up: true, max: 100) == 56.25)
    precondition(stepped(2, up: false, max: 100) == 0)
    precondition(stepped(99, up: true, max: 100) == 100)
    precondition(stepped(128, up: true, max: 256) == 144)
    precondition(stepped(67, up: true, max: 100) == 68.75)   // between notches: snaps
    precondition(stepped(67, up: false, max: 100) == 62.5)
    for n in 0..<16 {  // every notch survives the monitor's rounding, both ways
        let a = Double(n) / 16 * 100, b = Double(n + 1) / 16 * 100
        precondition(stepped(a.rounded(), up: true, max: 100) == b && stepped(b.rounded(), up: false, max: 100) == a)
    }
    precondition(getBuiltin != nil && setBuiltin != nil, "DisplayServices missing")
    precondition(FileManager.default.isExecutableFile(atPath: m1ddcPath), "m1ddc missing")
    print("ok, external displays: \(externals().compactMap(uuid))")
    exit(0)
case "--up", "--down":
    step(up: CommandLine.arguments[1] == "--up")
    monitors.wait()
    exit(0)
case nil: break
default: print("usage: lumi [--test|--up|--down]"); exit(2)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)  // no Dock icon, no menu bar, but may show the overlay
guard registerHotkeys() else { log("F14/F15/F18/F19 already taken by another app"); exit(1) }

CGDisplayRegisterReconfigurationCallback({ _, flags, _ in
    if !flags.contains(.beginConfigurationFlag) { refreshSoon() }
}, nil)
NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in refreshSoon() }

// A keyboard that connects later (Bluetooth, dock) needs the remap as well.
let port = IONotificationPortCreate(kIOMainPortDefault)
IONotificationPortSetDispatchQueue(port, .main)
var keyboards: io_iterator_t = 0
IOServiceAddMatchingNotification(port, kIOFirstMatchNotification, IOServiceMatching("IOHIDEventService"), { _, it in
    while case let s = IOIteratorNext(it), s != 0 { IOObjectRelease(s) }
    refreshSoon()
}, nil, &keyboards)
while case let s = IOIteratorNext(keyboards), s != 0 { IOObjectRelease(s) }

// Give the keys back on exit.
let signals = [SIGTERM, SIGINT].map { sig in
    signal(sig, SIG_IGN)
    let src = DispatchSource.makeSignalSource(signal: sig, queue: .main)
    src.setEventHandler { if active { setRemap(false) }; exit(0) }
    src.resume()
    return src
}

log("started")
active = true  // so a remap left behind by a crash is cleared if no display is connected
refreshSoon()
app.run()
