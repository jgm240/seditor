import SwiftUI
import AppKit

@main
struct SEditorApp: App {
    init() {
        // Belt and braces: system-wide defaults for this app say "no help, please".
        UserDefaults.standard.register(defaults: [
            "NSAllowContinuousSpellChecking": false,
            "NSAutomaticSpellingCorrectionEnabled": false,
            "NSAutomaticQuoteSubstitutionEnabled": false,
            "NSAutomaticDashSubstitutionEnabled": false,
            "NSAutomaticTextReplacementEnabled": false,
            "NSAutomaticPeriodSubstitutionEnabled": false,
            "NSAutomaticCapitalizationEnabled": false,
            "NSAutomaticTextCompletionEnabled": false,
        ])
        for k in ["NSAllowContinuousSpellChecking", "NSAutomaticSpellingCorrectionEnabled", "NSAutomaticQuoteSubstitutionEnabled",
                  "NSAutomaticDashSubstitutionEnabled", "NSAutomaticTextReplacementEnabled", "NSAutomaticPeriodSubstitutionEnabled",
                  "NSAutomaticCapitalizationEnabled", "NSAutomaticTextCompletionEnabled"] {
            UserDefaults.standard.set(false, forKey: k)
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .frame(minWidth: 860, minHeight: 620)
                .preferredColorScheme(.dark)
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .textEditing) {}   // hides Spelling & Grammar / Substitutions
        }
    }
}

struct RootView: View {
    @StateObject private var session = Session()
    @StateObject private var editor = EditorController()

    var body: some View {
        ZStack {
            if session.joined {
                EditorScreen(session: session, editor: editor)
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
            } else {
                JoinScreen(session: session)
                    .transition(.opacity)
            }
        }
        .animation(.smooth(duration: 0.45), value: session.joined)
        .onChange(of: session.locked) { _, on in if on { Kiosk.shared.engage() } else { Kiosk.shared.disengage() } }
        .onChange(of: session.joined) { _, j in if !j { Kiosk.shared.disengage() } }
        .overlay(alignment: .bottom) { ToastView(text: session.toast) }
        .onAppear {
            session.snapshot = { (DocModel.html(editor.attributed), editor.plainText) }
            session.restore = { html in
                if editor.isEmpty, let a = DocIO.fromHTML(html) { editor.load(a) }
            }
            session.liveAttributed = { editor.attributed }
            session.loadAttributed = { editor.load($0) }
            Kiosk.shared.onAway = { [weak session] in session?.reportAway($0) }
            Debug.run(session: session, editor: editor)
            editor.onChange = { [weak session, weak editor] in
                guard let session, let editor else { return }
                session.documentChanged()
            }
        }
    }
}

/// Developer hooks used for automated screenshots (SEDITOR_SNAPSHOT / SEDITOR_AUTOJOIN env vars). Inert otherwise.
@MainActor
enum Debug {
    static func run(session: Session, editor: EditorController) {
        let env = ProcessInfo.processInfo.environment
        if let j = env["SEDITOR_AUTOJOIN"] {
            let p = j.components(separatedBy: "|")
            if p.count == 3 { session.server = p[0]; session.code = p[1]; session.name = p[2]; session.join() }
        }
        if let text = env["SEDITOR_TYPE"] {
            func attempt(_ n: Int) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    fputs("attempt \(n) tv=\(editor.textView != nil) win=\(editor.textView?.window != nil) joined=\(session.joined)\n", stderr)
                    guard let tv = editor.textView, tv.window != nil else { if n < 40 { attempt(n + 1) }; return }
                    tv.window?.makeFirstResponder(tv)
                    for ch in text { tv.insertText(String(ch), replacementRange: NSRange(location: NSNotFound, length: 0)) }
                    fputs("typed -> \(tv.string.count) chars\n", stderr)
                }
            }
            attempt(0)
        }
        if let out = env["SEDITOR_KIOSK_TEST"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                var log = "before: opts=\(NSApp.presentationOptions.rawValue) frame=\(NSApp.windows.first?.frame ?? .zero)\n"
                session.locked = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    let w = NSApp.windows.first
                    log += "relaxed(teacher app running)=\(NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == Kiosk.teacherBundleID }) "
                    log += "locked: engaged=\(Kiosk.shared.engaged) opts=\(NSApp.presentationOptions.rawValue) frame=\(w?.frame ?? .zero) screen=\(w?.screen?.frame ?? .zero) level=\(w?.level.rawValue ?? -1) movable=\(w?.isMovable ?? true)\n"
                    session.locked = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                        log += "unlocked: engaged=\(Kiosk.shared.engaged) opts=\(NSApp.presentationOptions.rawValue) frame=\(NSApp.windows.first?.frame ?? .zero)\n"
                        try? log.write(toFile: out, atomically: true, encoding: .utf8); exit(0)
                    }
                }
            }
        }
        if let path = env["SEDITOR_SNAPSHOT"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + (Double(env["SEDITOR_SNAPSHOT_DELAY"] ?? "") ?? 2.5)) {
                guard let v = NSApp.windows.first?.contentView,
                      let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { exit(2) }
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
                if let dump = env["SEDITOR_DUMP"] { try? DocModel.html(editor.attributed).write(toFile: dump, atomically: true, encoding: .utf8) }
                exit(0)
            }
        }
    }
}
