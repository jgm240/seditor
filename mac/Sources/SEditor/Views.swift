import SwiftUI
import UniformTypeIdentifiers

// MARK: - palette
extension Color {
    static let ink = Color(red: 0.09, green: 0.10, blue: 0.16)
    static let indigo1 = Color(red: 0.36, green: 0.33, blue: 0.97)
    static let violet1 = Color(red: 0.62, green: 0.36, blue: 0.98)
    static let amber1 = Color(red: 1.0, green: 0.72, blue: 0.20)
    static let mint1 = Color(red: 0.16, green: 0.78, blue: 0.55)
}
let brandGradient = LinearGradient(colors: [.indigo1, .violet1], startPoint: .topLeading, endPoint: .bottomTrailing)

// MARK: - animated backdrop
struct Backdrop: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            ZStack {
                Color(red: 0.06, green: 0.06, blue: 0.13)
                blob(.indigo1, x: sin(t / 7) * 260 - 220, y: cos(t / 9) * 140 - 120, size: 520)
                blob(.violet1, x: cos(t / 8) * 280 + 240, y: sin(t / 6) * 160 + 60, size: 560)
                blob(Color(red: 0.12, green: 0.62, blue: 0.95), x: sin(t / 11) * 200, y: cos(t / 5) * 120 + 220, size: 420)
            }
            .blur(radius: 90)
            .ignoresSafeArea()
        }
    }
    func blob(_ c: Color, x: Double, y: Double, size: CGFloat) -> some View {
        Circle().fill(c.opacity(0.55)).frame(width: size, height: size).offset(x: x, y: y)
    }
}

// MARK: - join
struct JoinScreen: View {
    @ObservedObject var session: Session
    @FocusState private var focus: Field?
    enum Field { case server, code, name }

    var body: some View {
        ZStack {
            Backdrop()
            VStack(spacing: 22) {
                VStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 20, style: .continuous).fill(brandGradient).frame(width: 64, height: 64)
                            .shadow(color: .indigo1.opacity(0.6), radius: 20, y: 8)
                        PencilMark().fill(.white).frame(width: 34, height: 34)
                    }
                    Text("SEditor").font(.system(size: 34, weight: .heavy, design: .rounded)).foregroundStyle(.white)
                    Text("Join your teacher's test session").font(.system(size: 14, weight: .medium)).foregroundStyle(.white.opacity(0.65))
                }

                VStack(spacing: 14) {
                    field("Server", icon: "wifi", text: $session.server, prompt: "192.168.0.10:3000", f: .server)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("JOIN CODE").font(.system(size: 10, weight: .bold)).tracking(1.2).foregroundStyle(.white.opacity(0.5))
                        TextField("", text: $session.code, prompt: Text("ABC123").foregroundStyle(.white.opacity(0.25)))
                            .textFieldStyle(.plain).focused($focus, equals: .code)
                            .font(.system(size: 30, weight: .heavy, design: .monospaced)).tracking(8).multilineTextAlignment(.center)
                            .foregroundStyle(.white).autocorrectionDisabled()
                            .padding(.vertical, 12)
                            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(focus == .code ? 0.5 : 0.12), lineWidth: 1))
                            .onChange(of: session.code) { _, v in session.code = String(v.uppercased().filter { $0.isLetter || $0.isNumber }.prefix(8)) }
                    }
                    field("Your name", icon: "person.fill", text: $session.name, prompt: "First and last name", f: .name)
                }

                if !session.error.isEmpty {
                    Label(session.error, systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(Color(red: 1, green: 0.55, blue: 0.5))
                        .multilineTextAlignment(.center)
                }

                Button { session.join() } label: {
                    HStack {
                        if session.connecting { ProgressView().controlSize(.small).tint(.white) }
                        Text(session.connecting ? "Connecting…" : "Join test").font(.system(size: 16, weight: .bold))
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 14)
                    .background(brandGradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .foregroundStyle(.white)
                    .shadow(color: .indigo1.opacity(0.55), radius: 16, y: 6)
                }
                .buttonStyle(.plain).keyboardShortcut(.defaultAction).disabled(session.connecting)

                Label("Autocorrect, spellcheck & grammar suggestions are off.\nYour teacher can see what you type.", systemImage: "lock.shield")
                    .font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.5)).multilineTextAlignment(.center)
            }
            .padding(30).frame(width: 400)
            .background(.ultraThinMaterial.opacity(0.85), in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(.white.opacity(0.14), lineWidth: 1))
            .shadow(color: .black.opacity(0.4), radius: 40, y: 20)
            .environment(\.colorScheme, .dark)
        }
        .onAppear { focus = session.server.isEmpty ? .server : .code }
    }

    func field(_ title: String, icon: String, text: Binding<String>, prompt: String, f: Field) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.uppercased()).font(.system(size: 10, weight: .bold)).tracking(1.2).foregroundStyle(.white.opacity(0.5))
            HStack(spacing: 10) {
                Image(systemName: icon).foregroundStyle(.white.opacity(0.5)).frame(width: 18)
                TextField("", text: text, prompt: Text(prompt).foregroundStyle(.white.opacity(0.25)))
                    .textFieldStyle(.plain).focused($focus, equals: f).foregroundStyle(.white).font(.system(size: 15))
                    .autocorrectionDisabled()
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(focus == f ? 0.5 : 0.12), lineWidth: 1))
        }
    }
}

// MARK: - editor screen
struct EditorScreen: View {
    @ObservedObject var session: Session
    @ObservedObject var editor: EditorController
    @State private var format: DocFormat = .docx
    @State private var fileName = "Untitled"
    @State private var confirmSubmit = false

    var body: some View {
        ZStack {
            Backdrop().opacity(0.9)
            VStack(spacing: 0) {
                topBar
                toolbar
                HStack(alignment: .top, spacing: 0) {
                    if !session.questions.isEmpty { QuestionSidebar(session: session) }
                    VStack(spacing: 0) {
                        if !session.questions.isEmpty { QuestionCard(session: session).padding(.top, 18).padding(.horizontal, 20) }
                        EditorView(controller: editor)
                            .background(Color.white)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .shadow(color: .black.opacity(0.35), radius: 30, y: 12)
                            .frame(maxWidth: 840, maxHeight: .infinity)
                            .padding(.horizontal, 20).padding(.vertical, 18)
                    }
                }
                statusBar
            }
            if session.watching { WatchingGlow() }
            if session.locked { LockBanner() }
            if let g = session.gradeResult { GradeCard(g: g) { session.gradeResult = nil } }
            if let lb = session.leaderboard { LeaderboardOverlay(rows: lb, you: session.name) { session.leaderboard = nil } }
        }
        .confirmationDialog("Submit your work?", isPresented: $confirmSubmit) {
            Button("Submit") { session.submit() }
            Button("Keep writing", role: .cancel) {}
        } message: { Text("You can keep editing afterwards, but your teacher will be told you are finished.") }
    }

    var topBar: some View {
        HStack(spacing: 14) {
            HStack(spacing: 8) {
                PencilMark().fill(brandGradient).frame(width: 20, height: 20)
                Text("SEditor").font(.system(size: 15, weight: .heavy, design: .rounded))
            }
            Text(session.name).font(.system(size: 13)).foregroundStyle(.secondary)
            Spacer()
            if session.watching { WatchingBadge() }
            Toggle(isOn: Binding(get: { session.participate }, set: { session.setParticipate($0) })) { Text("Participate on Leaderboard").font(.system(size: 12, weight: .semibold)) }
                .toggleStyle(.checkbox).help("Show my grade on the class leaderboard when the teacher reveals it")
            WordRing(words: session.words, minimum: session.minWords)
            if session.submitted { Label("Submitted", systemImage: "checkmark.seal.fill").font(.system(size: 12, weight: .bold)).foregroundStyle(Color.mint1) }
            Circle().fill(session.online ? Color.mint1 : .red).frame(width: 9, height: 9)
                .help(session.online ? "Connected" : "Reconnecting…")
            Button { confirmSubmit = true } label: {
                Text("Submit").font(.system(size: 13, weight: .bold)).padding(.horizontal, 18).padding(.vertical, 8)
                    .background(session.canSubmit ? AnyShapeStyle(brandGradient) : AnyShapeStyle(Color.gray.opacity(0.35)), in: Capsule())
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain).disabled(!session.canSubmit)
            .help(session.words < session.minWords ? "You need at least \(session.minWords) words to submit" : "")
        }
        .padding(.horizontal, 18).padding(.vertical, 10).padding(.top, 8)
        .background(.regularMaterial)
        .environment(\.colorScheme, .dark)
    }

    var toolbar: some View {
        HStack(spacing: 6) {
            group {
                tool("bold", on: editor.bold, key: "b") { editor.toggle(.boldFontMask) }
                tool("italic", on: editor.italic, key: "i") { editor.toggle(.italicFontMask) }
                tool("underline", on: editor.underline, key: "u") { editor.toggleAttribute(.underlineStyle) }
                tool("strikethrough", on: editor.strike, key: nil) { editor.toggleAttribute(.strikethroughStyle) }
            }
            group {
                textTool("H1") { editor.setHeading(1) }
                textTool("H2") { editor.setHeading(2) }
                textTool("H3") { editor.setHeading(3) }
                tool("text.alignleft", on: false, key: nil, help: "Normal text") { editor.setHeading(0) }
            }
            group {
                tool("list.bullet", on: false, key: nil) { editor.toggleList(ordered: false) }
                tool("list.number", on: false, key: nil) { editor.toggleList(ordered: true) }
                tool("text.quote", on: false, key: nil) { editor.toggleQuote() }
            }
            Spacer()
            if session.allowOpen {
                Button { openFile() } label: { Label("Open", systemImage: "folder") }.buttonStyle(.bordered).keyboardShortcut("o")
            }
            TextField("File name", text: $fileName).textFieldStyle(.roundedBorder).frame(width: 140).autocorrectionDisabled()
            Picker("", selection: $format) { ForEach(DocFormat.allCases) { Text($0.label).tag($0) } }.labelsHidden().frame(width: 160)
            Button { saveFile() } label: { Label("Save", systemImage: "square.and.arrow.down") }
                .buttonStyle(.borderedProminent).tint(.indigo1).keyboardShortcut("s")
        }
        .padding(.horizontal, 18).padding(.vertical, 8)
        .background(.thinMaterial)
        .environment(\.colorScheme, .dark)
    }

    func group<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        HStack(spacing: 2) { c() }.padding(3).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
    func tool(_ symbol: String, on: Bool, key: KeyEquivalent?, help: String = "", action: @escaping () -> Void) -> some View {
        let b = Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold)).frame(width: 30, height: 26)
                .background(on ? Color.indigo1.opacity(0.9) : .clear, in: RoundedRectangle(cornerRadius: 7))
                .foregroundStyle(.white)
        }.buttonStyle(.plain).help(help)
        return Group { if let key { b.keyboardShortcut(key, modifiers: .command) } else { b } }
    }
    func textTool(_ t: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(t).font(.system(size: 12, weight: .bold)).frame(width: 30, height: 26).foregroundStyle(.white) }.buttonStyle(.plain)
    }

    var statusBar: some View {
        HStack(spacing: 16) {
            Label("Autocorrect off", systemImage: "checkmark.shield.fill")
            Label("Spellcheck off", systemImage: "checkmark.shield.fill")
            Label("Grammar off", systemImage: "checkmark.shield.fill")
            Spacer()
            Text("Markdown works as you type:  # heading · **bold** · *italic* · `code` · - list · 1. list · > quote")
        }
        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
        .padding(.horizontal, 18).padding(.vertical, 7).background(.black.opacity(0.25))
    }

    // MARK: files
    func openFile() {
        guard session.allowOpen else { return }
        let p = NSOpenPanel()
        p.allowedContentTypes = ["docx", "odt", "rtf", "md", "markdown", "txt"].compactMap { UTType(filenameExtension: $0) }
        p.allowsMultipleSelection = false
        guard p.runModal() == .OK, let url = p.url else { return }
        guard let f = DocFormat.from(ext: url.pathExtension) else { session.showToast("Unsupported file type"); return }
        if !editor.isEmpty {
            let a = NSAlert(); a.messageText = "Replace what you have written with this file?"
            a.addButton(withTitle: "Replace"); a.addButton(withTitle: "Cancel")
            if a.runModal() != .alertFirstButtonReturn { return }
        }
        do {
            editor.load(try DocIO.importData(Data(contentsOf: url), format: f))
            format = f; fileName = url.deletingPathExtension().lastPathComponent
            session.showToast("Opened \(url.lastPathComponent)")
        } catch { session.showToast("Could not open file: \(error.localizedDescription)") }
    }

    func saveFile() {
        let p = NSSavePanel()
        let base = fileName.trimmingCharacters(in: .whitespaces).isEmpty ? "Untitled" : fileName
        p.nameFieldStringValue = "\(base).\(format.rawValue)"
        if let t = UTType(filenameExtension: format.rawValue) { p.allowedContentTypes = [t] }
        guard p.runModal() == .OK, let url = p.url else { return }
        do {
            try DocIO.export(editor.attributed, as: format).write(to: url)
            session.showToast("Saved \(url.lastPathComponent)")
        } catch { session.showToast("Save failed: \(error.localizedDescription)") }
    }
}

// MARK: - components
struct WordRing: View {
    let words: Int, minimum: Int
    var progress: Double { minimum == 0 ? 1 : min(1, Double(words) / Double(minimum)) }
    var met: Bool { words >= minimum }
    var body: some View {
        HStack(spacing: 9) {
            ZStack {
                Circle().stroke(.white.opacity(0.15), lineWidth: 4)
                Circle().trim(from: 0, to: progress).stroke(met ? Color.mint1 : Color.amber1, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90)).animation(.smooth, value: progress)
                if met && minimum > 0 { Image(systemName: "checkmark").font(.system(size: 9, weight: .heavy)).foregroundStyle(Color.mint1) }
            }.frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 0) {
                Text(minimum > 0 ? "\(words) / \(minimum)" : "\(words)").font(.system(size: 14, weight: .bold, design: .rounded)).monospacedDigit()
                    .contentTransition(.numericText())
                Text("words").font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
            }
        }
    }
}

struct WatchingBadge: View {
    @State private var pulse = false
    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "eye.fill").font(.system(size: 12, weight: .bold))
            Text("Teacher is watching").font(.system(size: 12, weight: .bold))
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .foregroundStyle(Color(red: 0.2, green: 0.1, blue: 0))
        .background(Color.amber1, in: Capsule())
        .shadow(color: Color.amber1.opacity(pulse ? 0.9 : 0.2), radius: pulse ? 14 : 4)
        .onAppear { withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) { pulse = true } }
        .transition(.scale.combined(with: .opacity))
    }
}

/// A soft amber rim around the window while the teacher is watching.
struct WatchingGlow: View {
    @State private var on = false
    var body: some View {
        Rectangle().strokeBorder(Color.amber1.opacity(on ? 0.75 : 0.25), lineWidth: 3).blur(radius: 2)
            .allowsHitTesting(false).ignoresSafeArea()
            .onAppear { withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) { on = true } }
            .transition(.opacity)
    }
}

struct ToastView: View {
    let text: String?
    var body: some View {
        if let text {
            Text(text).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                .padding(.horizontal, 18).padding(.vertical, 10)
                .background(.black.opacity(0.82), in: Capsule())
                .shadow(radius: 12).padding(.bottom, 44)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

// MARK: - questions
struct QuestionSidebar: View {
    @ObservedObject var session: Session
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("QUESTIONS").font(.system(size: 10, weight: .bold)).tracking(1.2).foregroundStyle(.white.opacity(0.5)).padding(.horizontal, 6)
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(Array(session.questions.enumerated()), id: \.element.id) { i, q in
                        let st = session.qState(q)
                        Button { session.switchTo(q.id) } label: {
                            HStack(alignment: .top, spacing: 9) {
                                ZStack {
                                    Circle().fill(st == .done ? Color.mint1.opacity(0.25) : st == .skipped ? Color.amber1.opacity(0.25) : .white.opacity(0.1))
                                    switch st {
                                    case .done: Image(systemName: "checkmark").font(.system(size: 10, weight: .heavy)).foregroundStyle(Color.mint1)
                                    case .skipped: Image(systemName: "forward.end.fill").font(.system(size: 9)).foregroundStyle(Color.amber1)
                                    case .open: Text("\(i + 1)").font(.system(size: 11, weight: .bold)).foregroundStyle(.white.opacity(0.8))
                                    }
                                }.frame(width: 22, height: 22)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(q.text).lineLimit(2).font(.system(size: 12.5, weight: .medium)).multilineTextAlignment(.leading)
                                    Text(st == .done ? "Answered" : st == .skipped ? "Skipped – come back" : "Not answered")
                                        .font(.system(size: 10.5)).foregroundStyle(st == .skipped ? Color.amber1 : .white.opacity(0.45))
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(9).foregroundStyle(.white)
                            .background(q.id == session.currentQ ? Color.indigo1.opacity(0.45) : .white.opacity(0.05), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(q.id == session.currentQ ? Color.indigo1 : .clear, lineWidth: 1))
                        }.buttonStyle(.plain)
                    }
                }
            }.scrollIndicators(.hidden)
        }
        .padding(12).frame(width: 240).background(.black.opacity(0.25))
        .id(session.qRevision)
    }
}

struct QuestionCard: View {
    @ObservedObject var session: Session
    var body: some View {
        let idx = session.questions.firstIndex { $0.id == session.currentQ } ?? 0
        HStack(alignment: .top, spacing: 14) {
            RoundedRectangle(cornerRadius: 3).fill(brandGradient).frame(width: 4)
            VStack(alignment: .leading, spacing: 8) {
                Text("QUESTION \(idx + 1) OF \(session.questions.count)").font(.system(size: 10.5, weight: .bold)).tracking(1.2).foregroundStyle(Color.violet1)
                Text(session.questions.indices.contains(idx) ? session.questions[idx].text : "").font(.system(size: 16, weight: .medium))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            VStack(spacing: 8) {
                Button { session.skipCurrent() } label: { Label("Skip for later", systemImage: "forward.end") }
                    .buttonStyle(.bordered).disabled(!session.currentIsEmpty)
                    .help(session.currentIsEmpty ? "Come back to this question later" : "Clear your answer first if you want to skip")
                Button { session.nextQuestion() } label: { Label("Next", systemImage: "arrow.right") }.buttonStyle(.borderedProminent).tint(.indigo1)
            }.controlSize(.regular)
        }
        .padding(16).frame(maxWidth: 840).fixedSize(horizontal: false, vertical: true)
        .background(.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.12)))
        .foregroundStyle(.white)
        .id(session.qRevision)
    }
}

/// SEditor's own logo mark: a simple pencil (drawn here, not an Apple SF Symbol).
struct PencilMark: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: r.minX + r.width * x, y: r.minY + r.height * y) }
        // horizontal pencil in unit space, rotated 45° below
        p.move(to: pt(0.05, 0.5)); p.addLine(to: pt(0.22, 0.36)); p.addLine(to: pt(0.78, 0.36)); p.addLine(to: pt(0.78, 0.64)); p.addLine(to: pt(0.22, 0.64)); p.closeSubpath()
        p.addRoundedRect(in: CGRect(x: r.minX + r.width * 0.82, y: r.minY + r.height * 0.36, width: r.width * 0.13, height: r.height * 0.28), cornerSize: CGSize(width: 3, height: 3))
        let c = CGPoint(x: r.midX, y: r.midY)
        let t = CGAffineTransform(translationX: c.x, y: c.y).rotated(by: -.pi / 4).scaledBy(x: 0.82, y: 0.82).translatedBy(x: -c.x, y: -c.y)
        return p.applying(t)
    }
}

// MARK: - grade & leaderboard
struct GradeCard: View {
    let g: GradeResult; let close: () -> Void
    var body: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea().onTapGesture(perform: close)
            VStack(spacing: 10) {
                Text("YOUR GRADE").font(.system(size: 11, weight: .bold)).tracking(1.5).foregroundStyle(.white.opacity(0.6))
                Text(g.grade).font(.system(size: 96, weight: .black, design: .rounded)).foregroundStyle(brandGradient)
                Text("\(fmt(g.points)) / \(fmt(g.max)) points").font(.system(size: 17, weight: .bold)).foregroundStyle(.white)
                Text(g.manual ? "Adjusted by your teacher." : (g.errors == 0 ? "No spelling mistakes found." : "\(g.errors) spelling mistake\(g.errors == 1 ? "" : "s"): \(g.words.joined(separator: ", "))"))
                    .font(.system(size: 13)).foregroundStyle(.white.opacity(0.65)).multilineTextAlignment(.center).frame(maxWidth: 320)
                Button("OK", action: close).buttonStyle(.borderedProminent).tint(.indigo1).padding(.top, 8)
            }.padding(34).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 26, style: .continuous)).environment(\.colorScheme, .dark)
        }
    }
    func fmt(_ d: Double) -> String { d == d.rounded() ? String(Int(d)) : String(format: "%.1f", d) }
}

struct LeaderboardOverlay: View {
    let rows: [LBRow]; let you: String; let close: () -> Void
    var body: some View {
        ZStack {
            RadialGradient(colors: [Color(red: 0.23, green: 0.16, blue: 0.56), Color(red: 0.06, green: 0.06, blue: 0.13)], center: .top, startRadius: 20, endRadius: 900).ignoresSafeArea()
            VStack(spacing: 18) {
                Text("🏆 Leaderboard").font(.system(size: 40, weight: .black, design: .rounded)).foregroundStyle(.white).padding(.top, 30)
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(rows) { r in
                            let podium: [Color] = [Color(red: 0.97, green: 0.79, blue: 0.28), Color(red: 0.81, green: 0.84, blue: 0.88), Color(red: 0.85, green: 0.58, blue: 0.35)]
                            HStack(spacing: 14) {
                                Text("#\(r.rank)").font(.system(size: 22, weight: .black, design: .monospaced)).frame(width: 56, alignment: .leading)
                                Text(r.name).font(.system(size: 19, weight: .bold)); Spacer()
                                Text(r.grade).font(.system(size: 26, weight: .black, design: .rounded))
                            }
                            .padding(.horizontal, 18).padding(.vertical, 11)
                            .foregroundStyle(r.rank <= 3 ? Color.black.opacity(0.85) : .white)
                            .background(r.rank <= 3 ? AnyShapeStyle(podium[r.rank - 1]) : AnyShapeStyle(Color.white.opacity(0.1)), in: RoundedRectangle(cornerRadius: 14))
                            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(r.name == you ? Color.indigo1 : .clear, lineWidth: 3))
                        }
                    }.frame(maxWidth: 640).padding(.horizontal, 20)
                }
                Button("Close", action: close).buttonStyle(.borderedProminent).tint(.indigo1).padding(.bottom, 22)
            }
        }
    }
}

struct LockBanner: View {
    var body: some View {
        VStack {
            Label("Locked by your teacher", systemImage: "lock.fill").font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                .padding(.horizontal, 14).padding(.vertical, 6).background(Color(red: 1.0, green: 0.42, blue: 0.42).opacity(0.9), in: Capsule()).padding(.top, 10)
            Spacer()
        }.allowsHitTesting(false)
    }
}
