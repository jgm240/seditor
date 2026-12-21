import SwiftUI
import AppKit

@main
struct SEditorTeacherApp: App {
    var body: some Scene {
        WindowGroup { RootView().frame(minWidth: 980, minHeight: 640).preferredColorScheme(.dark) }
            .windowStyle(.hiddenTitleBar)
            .commands { CommandGroup(replacing: .newItem) {} }
    }
}

struct RootView: View {
    @StateObject private var s = TeacherSession()
    var body: some View {
        ZStack {
            Backdrop()
            switch s.phase {
            case .running: Dashboard(s: s).transition(.opacity)
            default: StartView(s: s).transition(.opacity)
            }
            if s.drumroll != nil { DrumrollView(s: s).transition(.opacity).zIndex(5) }
        }
        .animation(.smooth(duration: 0.4), value: s.phase)
        .overlay(alignment: .bottom) { ToastView(text: s.toast) }
        .onAppear { Debug.run(s) }
    }
}

/// Developer hooks for automated screenshots (SEDITOR_*). Inert unless the env vars are set.
@MainActor enum Debug {
    static func run(_ s: TeacherSession) {
        let env = ProcessInfo.processInfo.environment
        if let a = env["SEDITOR_CONNECT"] { let p = a.components(separatedBy: "|"); if p.count == 2 { s.address = p[0]; s.key = p[1]; s.connectToExisting() } }
        if env["SEDITOR_HOST"] != nil { s.teacherName = "Ms Lee"; s.port = env["SEDITOR_PORT"] ?? "3431"; s.host() }
        if let sheet = env["SEDITOR_SHEET"] { DispatchQueue.main.asyncAfter(deadline: .now() + 3) { NotificationCenter.default.post(name: .debugSheet, object: sheet) } }
        if env["SEDITOR_DRUM"] != nil { DispatchQueue.main.asyncAfter(deadline: .now() + 4) { s.startDrumroll() } }
        if let path = env["SEDITOR_SNAPSHOT"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + (Double(env["SEDITOR_SNAPSHOT_DELAY"] ?? "") ?? 3)) {
                NSApp.activate(ignoringOtherApps: true); NSApp.windows.first?.orderFrontRegardless(); NSApp.windows.first?.makeKeyAndOrderFront(nil)
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                if let lp = env["SEDITOR_LOG"] { try? "phase=\(s.phase) students=\(s.students.count) windows=\(NSApp.windows.map { "\($0.frame) vis=\($0.isVisible) key=\($0.isKeyWindow)" })".write(toFile: lp, atomically: true, encoding: .utf8) }
                NSApp.activate(ignoringOtherApps: true); NSApp.windows.first?.makeKeyAndOrderFront(nil)
                let win = NSApp.windows.first(where: { $0.attachedSheet != nil })?.attachedSheet ?? NSApp.windows.first
                if env["SEDITOR_CAPTURE"] != "view", let w = win, let cg = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(w.windowNumber), [.boundsIgnoreFraming, .bestResolution]) {
                    let rep = NSBitmapImageRep(cgImage: cg)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
                } else if let v = win?.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                    v.cacheDisplay(in: v.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
                } else { exit(2) }
                s.leave(); exit(0)
                }
            }
        }
    }
}
extension Notification.Name { static let debugSheet = Notification.Name("debugSheet") }
