import AppKit

/// "Lock screen": single-app kiosk mode driven by the teacher.
///
/// Allowed while locked: this editor, and the SEditor Teacher app (so a teacher who runs both on one Mac is never locked out).
/// Everything else is blocked.
///  • Strict mode (no teacher app running – a normal student computer): Dock and menu bar hidden, ⌘-Tab / Force Quit / Hide disabled,
///    editor covers the screen above all windows; if focus is ever lost it takes it back and tells the teacher.
///  • Allow-list mode (the teacher app is running on this Mac): ⌘-Tab still works, but only the teacher app may take focus –
///    any other app that comes to the front is hidden again and the editor is re-activated.
/// Apple's documented kiosk APIs only; it never records the screen or keys. The teacher can unlock at any time.
@MainActor
final class Kiosk {
    static let shared = Kiosk()
    static let teacherBundleID = "app.seditor.teacher"
    var onAway: ((Bool) -> Void)?
    private(set) var engaged = false
    private var tokens: [(NotificationCenter, NSObjectProtocol)] = []
    private var savedFrame: NSRect?
    private var savedLevel: NSWindow.Level = .normal
    private var away = false
    private var relaxed = false

    private var window: NSWindow? { NSApp.windows.first(where: { $0.isVisible && !($0 is NSPanel) }) ?? NSApp.windows.first }
    private var teacherRunning: Bool { NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == Self.teacherBundleID } }

    func engage() {
        guard !engaged, let w = window else { return }
        engaged = true
        savedFrame = w.frame; savedLevel = w.level
        NSApp.activate(ignoringOtherApps: true)
        applyMode()
        w.makeKeyAndOrderFront(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in if let self, self.engaged, let w = self.window { self.fit(w) } }   // again once the menu bar is gone

        let nc = NotificationCenter.default, ws = NSWorkspace.shared.notificationCenter
        func watch(_ center: NotificationCenter, _ name: Notification.Name, _ body: @escaping @MainActor (Notification) -> Void) {
            tokens.append((center, center.addObserver(forName: name, object: nil, queue: .main) { n in MainActor.assumeIsolated { body(n) } }))
        }
        watch(nc, NSApplication.didResignActiveNotification) { [weak self] _ in DispatchQueue.main.async { self?.checkFocus() } }
        watch(nc, NSApplication.didBecomeActiveNotification) { [weak self] _ in self?.checkFocus() }
        watch(nc, NSApplication.didChangeScreenParametersNotification) { [weak self] _ in if let w = self?.window { self?.fit(w) } }
        watch(ws, NSWorkspace.didActivateApplicationNotification) { [weak self] _ in self?.checkFocus() }
        watch(ws, NSWorkspace.didLaunchApplicationNotification) { [weak self] _ in self?.applyMode() }
        watch(ws, NSWorkspace.didTerminateApplicationNotification) { [weak self] _ in self?.applyMode() }
    }

    func disengage() {
        guard engaged else { return }
        engaged = false
        tokens.forEach { $0.0.removeObserver($0.1) }; tokens = []
        NSApp.presentationOptions = []
        if let w = window {
            w.level = savedLevel; w.isMovable = true
            if let f = savedFrame { w.setFrame(f, display: true, animate: true) }
        }
        if away { away = false; onAway?(false) }
    }

    /// Strict when no teacher app is around, allow-list otherwise. Re-evaluated whenever apps start or quit.
    private func applyMode() {
        guard engaged, let w = window else { return }
        relaxed = teacherRunning
        if relaxed {
            NSApp.presentationOptions = [.hideDock, .disableForceQuit]      // ⌘-Tab stays available, for the teacher app only
            w.level = .normal
        } else {
            NSApp.presentationOptions = [.hideDock, .hideMenuBar, .disableProcessSwitching, .disableForceQuit, .disableHideApplication]
            w.level = .mainMenu + 1
        }
        w.isMovable = false
        fit(w)
    }

    private func fit(_ w: NSWindow) { if let sc = w.screen ?? NSScreen.main { w.setFrame(sc.frame, display: true) } }

    /// Who has focus right now? The editor and (in allow-list mode) the teacher app are fine; anything else is pushed back.
    private func checkFocus() {
        guard engaged else { return }
        let front = NSWorkspace.shared.frontmostApplication
        let id = front?.bundleIdentifier
        if front == nil || front!.processIdentifier == ProcessInfo.processInfo.processIdentifier { returned(); return }
        if relaxed && id == Self.teacherBundleID { returned(); return }          // allowed: the teacher app
        if front!.activationPolicy != .regular { return }                          // system UI (notifications, Spotlight, …)
        if !away { away = true; onAway?(true) }
        front!.hide()                                                              // send the other app away …
        NSApp.activate(ignoringOtherApps: true)                                    // … and take focus back
        window?.makeKeyAndOrderFront(nil)
    }

    private func returned() { if away { away = false; onAway?(false) } }
}
