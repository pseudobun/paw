import AppKit
import PawCore

/// Which displays show a full-screen window, native or an app's own borderless one: paw keeps
/// its overlays off those.
///
/// Native full screen changes the Space, which macOS announces, and most apps hide the menu bar for
/// their own. For the rest, and for windows that just close, WindowManager's 2 s prune timer looks too.
final class FullScreenWatcher {
    private(set) var displays: Set<CGDirectDisplayID> = []
    var onChange: (() -> Void)?
    private var observers: [NSObjectProtocol] = []
    private var presentation: NSKeyValueObservation?
    private var rechecks: [DispatchWorkItem] = []

    func start() {
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification,
                     NSWorkspace.didHideApplicationNotification, NSWorkspace.didUnhideApplicationNotification,
                     NSWorkspace.didTerminateApplicationNotification] {
            observers.append(ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.refreshSoon() })
        }
        // Apps hide the menu bar and the Dock for their full screen.
        presentation = NSApp.observe(\.currentSystemPresentationOptions) { [weak self] _, _ in
            DispatchQueue.main.async { self?.refreshSoon() }
        }
        refresh()
    }

    /// Now, and again once a transition or an app's own resizing settles.
    func refreshSoon() {
        refresh()
        for work in rechecks { work.cancel() }
        rechecks = [0.3, 0.8, 1.5].map { delay in
            let work = DispatchWorkItem { [weak self] in self?.refresh() }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
            return work
        }
    }

    func refresh() {
        let now = Self.current()
        guard now != displays else { return }
        displays = now
        Log.app.info("full screen on displays: \(now.sorted().map(String.init).joined(separator: ", "), privacy: .public)")
        onChange?()
    }

    private static func current() -> Set<CGDirectDisplayID> {
        let displays = NSScreen.screens.compactMap { s -> FullScreen.Display? in
            guard let id = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { return nil }
            let uuid = CGDisplayCreateUUIDFromDisplayID(id).flatMap { CFUUIDCreateString(nil, $0.takeRetainedValue()) as String? }
            return .init(id: id, uuid: uuid ?? "", frame: CGDisplayBounds(id))
        }
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let me = getpid()
        var windows = list.compactMap { w -> FullScreen.Window? in
            guard let layer = w[kCGWindowLayer as String] as? Int, layer >= 0,
                  let id = w[kCGWindowNumber as String] as? UInt32, let pid = w[kCGWindowOwnerPID as String] as? pid_t, pid != me,
                  (w[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let b = w[kCGWindowBounds as String] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: b as CFDictionary)
            else { return nil }
            return .init(id: id, pid: pid, layer: layer, frame: frame)
        }
        let frontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier
        if windows.contains(where: { w in displays.contains { FullScreen.covers(w, $0.frame, frontmost: frontmost) } }) {
            // Only ordinary apps: launchers, screenshot tools and the system put overlays over whole displays.
            var regular: [pid_t: Bool] = [:]
            windows.removeAll { w in
                let ok = regular[w.pid] ?? (NSRunningApplication(processIdentifier: w.pid)?.activationPolicy == .regular)
                regular[w.pid] = ok
                return !ok
            }
        } else {
            windows = []
        }
        return FullScreen.displays(displays, spaces: SkyLight.managedSpaces() ?? [], windows: windows, frontmost: frontmost) {
            (SkyLight.cornerRadius($0) ?? 0) > 0
        }
    }
}
