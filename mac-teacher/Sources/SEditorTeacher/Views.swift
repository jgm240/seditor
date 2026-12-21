import SwiftUI
import AppKit

// MARK: - palette & shared bits
extension Color {
    static let indigo1 = Color(red: 0.36, green: 0.33, blue: 0.97)
    static let violet1 = Color(red: 0.62, green: 0.36, blue: 0.98)
    static let amber1 = Color(red: 1.0, green: 0.72, blue: 0.20)
    static let mint1 = Color(red: 0.16, green: 0.78, blue: 0.55)
    static let rose1 = Color(red: 1.0, green: 0.42, blue: 0.42)
}
let brandGradient = LinearGradient(colors: [.indigo1, .violet1], startPoint: .topLeading, endPoint: .bottomTrailing)

/// SEditor's logo mark: a pencil drawn in code (not an Apple SF Symbol).
struct PencilMark: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: r.minX + r.width * x, y: r.minY + r.height * y) }
        p.move(to: pt(0.05, 0.5)); p.addLine(to: pt(0.22, 0.36)); p.addLine(to: pt(0.78, 0.36)); p.addLine(to: pt(0.78, 0.64)); p.addLine(to: pt(0.22, 0.64)); p.closeSubpath()
        p.addRoundedRect(in: CGRect(x: r.minX + r.width * 0.82, y: r.minY + r.height * 0.36, width: r.width * 0.13, height: r.height * 0.28), cornerSize: CGSize(width: 3, height: 3))
        let c = CGPoint(x: r.midX, y: r.midY)
        return p.applying(CGAffineTransform(translationX: c.x, y: c.y).rotated(by: -.pi / 4).scaledBy(x: 0.82, y: 0.82).translatedBy(x: -c.x, y: -c.y))
    }
}

struct Backdrop: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            ZStack {
                Color(red: 0.06, green: 0.06, blue: 0.13)
                Circle().fill(Color.indigo1.opacity(0.5)).frame(width: 520).offset(x: sin(t / 7) * 260 - 220, y: cos(t / 9) * 140 - 120)
                Circle().fill(Color.violet1.opacity(0.5)).frame(width: 560).offset(x: cos(t / 8) * 280 + 240, y: sin(t / 6) * 160 + 60)
                Circle().fill(Color(red: 0.12, green: 0.62, blue: 0.95).opacity(0.45)).frame(width: 420).offset(x: sin(t / 11) * 200, y: cos(t / 5) * 120 + 220)
            }.blur(radius: 90).ignoresSafeArea()
        }
    }
}

struct ToastView: View {
    let text: String?
    var body: some View {
        if let text {
            Text(text).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                .padding(.horizontal, 18).padding(.vertical, 10).background(.black.opacity(0.82), in: Capsule())
                .shadow(radius: 12).padding(.bottom, 40).transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

struct GlassField: View {
    let title: String; @Binding var text: String; var prompt = ""; var mono = false
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.uppercased()).font(.system(size: 10, weight: .bold)).tracking(1.2).foregroundStyle(.white.opacity(0.5))
            TextField("", text: $text, prompt: Text(prompt).foregroundStyle(.white.opacity(0.25)))
                .textFieldStyle(.plain).font(mono ? .system(size: 15, design: .monospaced) : .system(size: 15)).foregroundStyle(.white)
                .autocorrectionDisabled()
                .padding(.horizontal, 14).padding(.vertical, 11)
                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.14)))
        }
    }
}

struct GradientButton: View {
    let title: String; var busy = false; let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack { if busy { ProgressView().controlSize(.small).tint(.white) }; Text(title).font(.system(size: 15, weight: .bold)) }
                .frame(maxWidth: .infinity).padding(.vertical, 13).foregroundStyle(.white)
                .background(brandGradient, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                .shadow(color: .indigo1.opacity(0.5), radius: 14, y: 5)
        }.buttonStyle(.plain).disabled(busy)
    }
}

// MARK: - start
struct StartView: View {
    @ObservedObject var s: TeacherSession
    @State private var mode = 0

    var body: some View {
        VStack(spacing: 20) {
            VStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 20, style: .continuous).fill(brandGradient).frame(width: 64, height: 64).shadow(color: .indigo1.opacity(0.6), radius: 20, y: 8)
                    PencilMark().fill(.white).frame(width: 34, height: 34)
                }
                Text("SEditor Teacher").font(.system(size: 30, weight: .heavy, design: .rounded)).foregroundStyle(.white)
                Text("Run a test session for your class").font(.system(size: 14, weight: .medium)).foregroundStyle(.white.opacity(0.65))
            }
            Picker("", selection: $mode) { Text("Host a session").tag(0); Text("Connect to a server").tag(1) }
                .pickerStyle(.segmented).labelsHidden()
            if mode == 0 {
                GlassField(title: "Your name (shown in result files)", text: $s.teacherName, prompt: "Ms Lee")
                HStack(spacing: 12) {
                    GlassField(title: "Port", text: $s.port, prompt: "3000")
                    VStack(alignment: .leading, spacing: 6) {
                        Text("MIN. WORDS").font(.system(size: 10, weight: .bold)).tracking(1.2).foregroundStyle(.white.opacity(0.5))
                        Stepper(value: $s.hostMinWords, in: 0...5000, step: 25) { Text("\(s.hostMinWords)").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white).monospacedDigit() }
                            .padding(.horizontal, 14).padding(.vertical, 8).background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
            } else {
                GlassField(title: "Server address", text: $s.address, prompt: "192.168.0.10:3000 — or paste the teacher link", mono: true)
                GlassField(title: "Teacher key", text: $s.key, prompt: "printed by the server", mono: true)
            }
            if !s.error.isEmpty {
                Label(s.error, systemImage: "exclamationmark.triangle.fill").font(.system(size: 12.5, weight: .medium)).foregroundStyle(Color.rose1).multilineTextAlignment(.leading)
            }
            GradientButton(title: s.phase == .connecting ? "Starting…" : (mode == 0 ? "Start session" : "Connect"), busy: s.phase == .connecting) {
                if mode == 0 { s.host() } else { s.connectToExisting() }
            }.keyboardShortcut(.defaultAction)
            Text(mode == 0 ? "Hosting needs Node.js on this Mac. Students join with the code and your Mac's address on the same network."
                           : "Use this when someone already runs node server.js. The teacher key is part of the teacher link it prints.")
                .font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.5)).multilineTextAlignment(.center)
        }
        .padding(30).frame(width: 440)
        .background(.ultraThinMaterial.opacity(0.85), in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(.white.opacity(0.14)))
        .shadow(color: .black.opacity(0.4), radius: 40, y: 20)
        .environment(\.colorScheme, .dark)
    }
}

// MARK: - dashboard
enum Sheet: Identifiable, Equatable {
    case questions, grading, results, viewer(String)
    var id: String { switch self { case .questions: "q"; case .grading: "g"; case .results: "r"; case .viewer(let i): "v" + i } }
}

struct Dashboard: View {
    @ObservedObject var s: TeacherSession
    @State private var sheet: Sheet?
    @State private var confirmDrum = false
    @State private var confirmLock = false

    var body: some View {
        VStack(spacing: 0) {
            header
            controls
            ScrollView {
                if s.students.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "person.3").font(.system(size: 40)).foregroundStyle(.white.opacity(0.35))
                        Text("Waiting for students to join…").foregroundStyle(.white.opacity(0.6))
                        Text("Code \(s.code)  ·  \(s.urls.first ?? "")").font(.system(.callout, design: .monospaced)).foregroundStyle(.white.opacity(0.45))
                    }.frame(maxWidth: .infinity).padding(.top, 110)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 290), spacing: 14)], spacing: 14) {
                        ForEach(s.students.sorted { $0.name.localizedCompare($1.name) == .orderedAscending }) { st in
                            StudentCard(s: s, st: st) { sheet = .viewer(st.id) }
                        }
                    }.padding(20)
                }
            }.scrollIndicators(.hidden)
        }
        .sheet(item: $sheet) { sh in
            switch sh {
            case .questions: QuestionsSheet(s: s)
            case .grading: GradingSheet(s: s)
            case .results: ResultsSheet(s: s)
            case .viewer(let id): ViewerSheet(s: s, id: id)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .debugSheet)) { n in
            switch n.object as? String { case "questions": sheet = .questions; case "grading": sheet = .grading; case "results": sheet = .results
            case "viewer": if let f = s.students.first { sheet = .viewer(f.id) }; default: break }
        }
        .confirmationDialog("Start the drumroll?", isPresented: $confirmDrum) {
            Button("Start drumroll") { s.startDrumroll() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("This also sends every student their own grade, and shows the leaderboard to students who joined it.") }
        .confirmationDialog("Lock every student screen?", isPresented: $confirmLock) {
            Button("Lock screens") { s.setLock(true) }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Mac and Windows student apps go full screen and block other windows. Students in a browser are asked to stay in full screen and you are told when they leave. You can unlock at any time.") }
        .environment(\.colorScheme, .dark)
    }

    var header: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("JOIN CODE").font(.system(size: 10, weight: .bold)).tracking(1.4).foregroundStyle(.white.opacity(0.5))
                Text(s.code).font(.system(size: 34, weight: .heavy, design: .monospaced)).tracking(6).foregroundStyle(.white).textSelection(.enabled)
                    .padding(.horizontal, 14).padding(.vertical, 4).background(Color.indigo1.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("Students open").font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
                ForEach(s.urls.isEmpty ? ["http://localhost"] : s.urls, id: \.self) { u in
                    Text(u).font(.system(size: 13, weight: .semibold, design: .monospaced)).foregroundStyle(.white).textSelection(.enabled)
                }
                Text("…or the Mac/Windows student app, with the address and code").font(.system(size: 11)).foregroundStyle(.white.opacity(0.4))
            }
            Spacer()
            Circle().fill(s.online ? Color.mint1 : Color.rose1).frame(width: 9, height: 9).help(s.online ? "Connected" : "Reconnecting…")
            Button { s.leave() } label: { Label("End session", systemImage: "xmark.circle") }.buttonStyle(.bordered)
        }
        .padding(.horizontal, 22).padding(.top, 30).padding(.bottom, 12).background(.black.opacity(0.35))
    }

    var controls: some View {
        VStack(spacing: 8) {
            HStack(spacing: 14) {
                HStack(spacing: 8) {
                    Text("Min. words").font(.system(size: 12)).foregroundStyle(.white.opacity(0.6)).fixedSize()
                    Stepper(value: Binding(get: { s.defaultMin }, set: { s.setMin($0) }), in: 0...5000, step: 25) {
                        Text("\(s.defaultMin)").font(.system(size: 13, weight: .bold)).monospacedDigit().frame(minWidth: 36, alignment: .trailing)
                    }.fixedSize()
                }.padding(.horizontal, 12).padding(.vertical, 5).background(.white.opacity(0.07), in: Capsule())
                Toggle("Allow opening files", isOn: Binding(get: { s.allowOpen }, set: { s.setAllowOpen($0) })).toggleStyle(.switch).controlSize(.small).fixedSize()
                Toggle("Watch everyone", isOn: Binding(get: { s.watchAll }, set: { s.setWatchAll($0) })).toggleStyle(.switch).controlSize(.small).fixedSize()
                Spacer()
                Text("Your name").font(.system(size: 12)).foregroundStyle(.white.opacity(0.6)).fixedSize()
                TextField("Teacher", text: $s.teacherName).textFieldStyle(.roundedBorder).frame(width: 130).onSubmit { s.saveTeacherName() }
            }
            HStack(spacing: 10) {
                Button { if s.locked { s.setLock(false) } else { confirmLock = true } } label: { Label(s.locked ? "Unlock screens" : "Lock screens", systemImage: s.locked ? "lock.fill" : "lock.open") }
                    .buttonStyle(.bordered).tint(s.locked ? Color.rose1 : nil).help("Native apps: kiosk mode with no other windows. Browser: forces full screen and reports when a student leaves.")
                Button { sheet = .questions } label: { Label("Questions (\(s.questions.count))", systemImage: "list.bullet.rectangle") }.buttonStyle(.bordered)
                Button { sheet = .grading } label: { Label("Grading", systemImage: "graduationcap") }.buttonStyle(.bordered)
                Button { s.requestResults(); sheet = .results } label: { Label("Results", systemImage: "chart.bar.doc.horizontal") }.buttonStyle(.bordered)
                Button { exportAll() } label: { Label("Export all results", systemImage: "square.and.arrow.down") }.buttonStyle(.bordered)
                if !s.dataDir.isEmpty { Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: s.dataDir)]) } label: { Label("Show saved files", systemImage: "folder") }.buttonStyle(.bordered) }
                Spacer()
                Button { confirmDrum = true } label: { Text("🥁  Drumroll").fontWeight(.bold).padding(.horizontal, 10) }.buttonStyle(.borderedProminent).tint(.indigo1).controlSize(.large)
            }.lineLimit(1)
        }
        .padding(.horizontal, 22).padding(.vertical, 10).background(.black.opacity(0.2))
    }

    func exportAll() {
        let host = s.address.replacingOccurrences(of: "http://", with: "")
        guard let u = URL(string: "http://\(host)/api/export?key=\(s.key)") else { return }
        let panel = NSSavePanel(); panel.nameFieldStringValue = "results-\(s.code).zip"
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        Task {
            do { let (data, _) = try await URLSession.shared.data(from: u); try data.write(to: dest); s.showToast("Saved \(dest.lastPathComponent)") }
            catch { s.showToast("Export failed: \(error.localizedDescription)") }
        }
    }
}

struct StudentCard: View {
    @ObservedObject var s: TeacherSession
    let st: StudentInfo
    let open: () -> Void
    var body: some View {
        let met = st.min == 0 || st.words >= st.min
        let pct = st.min > 0 ? min(1, Double(st.words) / Double(st.min)) : 1
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle().fill(st.online ? Color.mint1 : .gray).frame(width: 9, height: 9)
                Text(st.name).font(.system(size: 15, weight: .bold)).lineLimit(1)
                Spacer()
                if st.participate { Image(systemName: "trophy.fill").foregroundStyle(Color.amber1).help("On the leaderboard") }
                if st.away { Label("away", systemImage: "rectangle.dashed.badge.record").font(.system(size: 10.5, weight: .bold)).foregroundStyle(Color.rose1).help("Outside the editor right now") }
                if st.awayCount > 0 { Text("left ×\(st.awayCount)").font(.system(size: 10.5, weight: .bold)).padding(.horizontal, 6).padding(.vertical, 2).background(Color.amber1.opacity(0.25), in: Capsule()).foregroundStyle(Color.amber1).help("Times the student left the editor window") }
                if st.submitted { Label("Submitted", systemImage: "checkmark.seal.fill").font(.system(size: 10.5, weight: .bold)).foregroundStyle(Color.mint1) }
                if st.watched { Label("watching", systemImage: "eye.fill").font(.system(size: 10.5, weight: .bold)).foregroundStyle(Color.amber1) }
            }
            ProgressView(value: pct).tint(met ? Color.mint1 : Color.amber1)
            HStack {
                Text("\(st.words)").fontWeight(.bold).monospacedDigit() + Text(st.min > 0 ? " / \(st.min) words\(st.custom ? " (custom)" : "")" : " words").foregroundColor(.white.opacity(0.55))
                Spacer()
                if st.total > 0 { Text("\(st.answered)/\(st.total) answered\(st.skipped > 0 ? " · \(st.skipped) skipped" : "")").foregroundStyle(.white.opacity(0.5)) }
                else { Text(st.online ? "online" : "offline").foregroundStyle(.white.opacity(0.5)) }
            }.font(.system(size: 12))
            Text(st.snippet.isEmpty ? "nothing yet" : st.snippet).font(.system(size: 12.5, design: .serif)).foregroundStyle(.white.opacity(st.snippet.isEmpty ? 0.35 : 0.8))
                .frame(maxWidth: .infinity, minHeight: 74, maxHeight: 74, alignment: .bottomLeading).clipped()
                .padding(9).background(.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 9))
            HStack {
                Button { s.watch(st.id); open() } label: { Label("Watch live", systemImage: "eye") }.buttonStyle(.bordered).controlSize(.small)
                Button(role: .destructive) { s.kick(st.id) } label: { Text("Remove") }.buttonStyle(.bordered).controlSize(.small)
            }
        }
        .padding(14).foregroundStyle(.white)
        .background(.white.opacity(st.online ? 0.09 : 0.04), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(st.watched ? Color.amber1.opacity(0.8) : .white.opacity(0.1), lineWidth: st.watched ? 2 : 1))
        .opacity(st.online ? 1 : 0.65)
    }
}

// MARK: - live viewer
enum HTMLSafe {
    private static let allowed: Set<String> = ["p", "div", "h1", "h2", "h3", "ul", "ol", "li", "blockquote", "hr", "strong", "b", "em", "i", "u", "s", "strike", "del", "code", "br"]
    /// Student HTML is untrusted: keep a whitelist of bare tags (no attributes, no images, no scripts).
    static func sanitize(_ html: String) -> String {
        var h = html
        for tag in ["script", "style", "iframe", "object", "embed", "template"] {
            h = h.replacingOccurrences(of: "<\(tag)[\\s\\S]*?</\(tag)>", with: "", options: [.regularExpression, .caseInsensitive])
        }
        let re = try! NSRegularExpression(pattern: "<(/?)([a-zA-Z][a-zA-Z0-9]*)[^>]*>")
        var out = ""; var last = h.startIndex
        for m in re.matches(in: h, range: NSRange(h.startIndex..., in: h)) {
            guard let r = Range(m.range, in: h), let closing = Range(m.range(at: 1), in: h), let nm = Range(m.range(at: 2), in: h) else { continue }
            out += h[last..<r.lowerBound]
            let name = h[nm].lowercased()
            if allowed.contains(name) { out += "<\(h[closing])\(name)>" }
            last = r.upperBound
        }
        out += h[last...]
        return out
    }

    static func attributed(_ html: String) -> NSAttributedString {
        let wrapped = "<html><body style=\"font-family: Georgia; font-size: 16px; color: #000\">\(sanitize(html))</body></html>"
        guard let d = wrapped.data(using: .utf8),
              let a = try? NSAttributedString(data: d, options: [.documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue], documentAttributes: nil)
        else { return NSAttributedString(string: "") }
        let m = NSMutableAttributedString(attributedString: a)
        m.removeAttribute(.link, range: NSRange(location: 0, length: m.length))
        m.addAttribute(.foregroundColor, value: NSColor.black, range: NSRange(location: 0, length: m.length))
        return m
    }
}

struct ReadOnlyText: NSViewRepresentable {
    let html: String
    func makeNSView(context: Context) -> NSScrollView {
        let sv = NSTextView.scrollableTextView(); sv.drawsBackground = false
        if let tv = sv.documentView as? NSTextView {
            tv.isEditable = false; tv.isSelectable = true; tv.drawsBackground = false; tv.textContainerInset = NSSize(width: 40, height: 32)
            tv.isAutomaticLinkDetectionEnabled = false
        }
        return sv
    }
    func updateNSView(_ sv: NSScrollView, context: Context) {
        guard let tv = sv.documentView as? NSTextView, context.coordinator.last != html else { return }
        context.coordinator.last = html
        let atBottom = sv.contentView.bounds.maxY >= (sv.documentView?.frame.height ?? 0) - 60
        tv.textStorage?.setAttributedString(HTMLSafe.attributed(html))
        if atBottom { tv.scrollToEndOfDocument(nil) }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator { var last = "" }
}

struct ViewerSheet: View {
    @ObservedObject var s: TeacherSession
    let id: String
    @Environment(\.dismiss) private var dismiss
    var st: StudentInfo? { s.students.first { $0.id == id } }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(st?.name ?? "Student").font(.system(size: 18, weight: .bold))
                if st?.online == true { Label("LIVE", systemImage: "circle.fill").font(.system(size: 11, weight: .bold)).foregroundStyle(Color.mint1) }
                Text("\(st?.words ?? 0)\((st?.min ?? 0) > 0 ? " / \(st!.min)" : "") words").font(.system(size: 12, weight: .bold))
                    .padding(.horizontal, 10).padding(.vertical, 4).background((st.map { $0.min == 0 || $0.words >= $0.min } ?? true) ? Color.mint1.opacity(0.25) : Color.amber1.opacity(0.25), in: Capsule())
                Spacer()
                Text("Min. words").font(.system(size: 12)).foregroundStyle(.secondary)
                Stepper("", value: Binding(get: { st?.min ?? 0 }, set: { s.setMin($0, for: id) }), in: 0...5000, step: 25).labelsHidden()
                if st?.custom == true { Button("Reset") { s.resetMin(for: id) }.controlSize(.small) }
                Button("Close") { s.watch(nil); dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(16)
            Divider()
            ReadOnlyText(html: s.viewerHTML).background(Color.white).clipShape(RoundedRectangle(cornerRadius: 6)).padding(20)
        }
        .frame(minWidth: 820, minHeight: 620).onAppear { s.watch(id) }.onDisappear { s.watch(nil) }
    }
}
