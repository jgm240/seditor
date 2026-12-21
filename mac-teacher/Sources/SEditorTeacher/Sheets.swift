import SwiftUI
import AppKit

// MARK: - questions
struct QuestionsSheet: View {
    @ObservedObject var s: TeacherSession
    @Environment(\.dismiss) private var dismiss
    @State private var items: [QuestionItem] = []

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Test questions").font(.system(size: 18, weight: .bold))
                Spacer()
                Button { items.append(QuestionItem(id: String(UUID().uuidString.prefix(8)).lowercased(), text: "")) } label: { Label("Add question", systemImage: "plus") }
                Button("Save & send to students") {
                    s.saveQuestions(items.map { QuestionItem(id: $0.id, text: $0.text.trimmingCharacters(in: .whitespacesAndNewlines)) }.filter { !$0.text.isEmpty })
                    dismiss()
                }.glassButtonStyle(prominent: true).tint(.indigo1)
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(16)
            Divider()
            ScrollView {
                VStack(spacing: 12) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { i, q in
                        HStack(alignment: .top, spacing: 10) {
                            Text("\(i + 1).").font(.system(size: 15, weight: .bold)).foregroundStyle(.secondary).frame(width: 28, alignment: .trailing).padding(.top, 8)
                            TextEditor(text: Binding(get: { items[safe: i]?.text ?? "" }, set: { if items.indices.contains(i) { items[i].text = $0 } }))
                                .font(.system(size: 14)).frame(minHeight: 64).scrollContentBackground(.hidden)
                                .padding(6).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 18, style: .continuous)).autocorrectionDisabled()
                            VStack(spacing: 6) {
                                Button { if i > 0 { items.swapAt(i, i - 1) } } label: { Image(systemName: "arrow.up") }.disabled(i == 0)
                                Button(role: .destructive) { items.remove(at: i) } label: { Image(systemName: "trash") }
                            }.glassButtonStyle().controlSize(.small)
                        }
                    }
                    if items.isEmpty { Text("No questions: students just get one blank page.").foregroundStyle(.secondary).padding(40) }
                }.padding(20)
            }
        }
        .frame(minWidth: 680, minHeight: 520).onAppear { items = s.questions.isEmpty ? [QuestionItem(id: String(UUID().uuidString.prefix(8)).lowercased(), text: "")] : s.questions }
    }
}
extension Array { subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil } }

// MARK: - grading setup
struct GradingSheet: View {
    @ObservedObject var s: TeacherSession
    @Environment(\.dismiss) private var dismiss
    @State private var g = Grading()

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Grading").font(.system(size: 18, weight: .bold)); Spacer()
                Button("Save") { s.saveGrading(g); dismiss() }.glassButtonStyle(prominent: true).tint(.indigo1)
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(16)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 12) {
                        GridRow {
                            Text("Grade scale")
                            CapsuleMenu(selection: Binding(get: { g.kind }, set: { g.kind = $0; spread() }),
                                        title: ["1-5": "1 – 5", "1-6": "1 – 6", "A-F": "A+ to F-"][g.kind] ?? s.presets.first(where: { $0.id == g.kind })?.name ?? g.kind) {
                                Section("Generic scales") { Text("1 – 5").tag("1-5"); Text("1 – 6").tag("1-6"); Text("A+ to F-").tag("A-F") }
                                Section("By country (default ranges, editable)") { ForEach(s.presets) { Text($0.name).tag($0.id) } }
                            }
                        }
                        if g.kind == "1-5" || g.kind == "1-6" {
                            GridRow { Text(""); Toggle("Higher number = better grade", isOn: Binding(get: { g.highBest }, set: { g.highBest = $0; spread() })) }
                        }
                        GridRow {
                            Text("Max points")
                            TextField("", value: Binding(get: { g.max }, set: { g.max = max(1, $0); spread() }), format: .number).textFieldStyle(.plain).roundField(vertical: 5).frame(width: 100)
                        }
                        GridRow {
                            Text("Points lost per misspelled word")
                            TextField("", value: $g.deduction, format: .number).textFieldStyle(.plain).roundField(vertical: 5).frame(width: 100)
                        }
                        GridRow {
                            Text("Spell-check language")
                            CapsuleMenu(selection: $g.lang, title: s.langs.first(where: { $0.id == g.lang })?.label ?? g.lang) { ForEach(s.langs) { Text($0.label).tag($0.id) } }
                        }
                    }
                    Text("Automatic points = max points (scaled down if the student is under the minimum word count) minus the spelling deduction. You can overrule any student in Results.")
                        .font(.callout).foregroundStyle(.secondary)
                    Text("Points needed for each grade").font(.system(size: 15, weight: .bold)).padding(.top, 6)
                    Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 6) {
                        GridRow { Text(""); Text("from points").font(.caption).foregroundStyle(.secondary); Text("up to").font(.caption).foregroundStyle(.secondary) }
                        ForEach(Array(g.grades.enumerated()), id: \.element.id) { i, r in
                            GridRow {
                                Text(r.label).font(.system(size: 16, weight: .heavy))
                                TextField("", value: Binding(get: { g.grades[safe: i]?.min ?? 0 }, set: { if g.grades.indices.contains(i) { g.grades[i].min = max(0, min(g.max, $0)) } }), format: .number)
                                    .textFieldStyle(.plain).roundField(vertical: 5).frame(width: 90).disabled(i == g.grades.count - 1)
                                Text(i == 0 ? "\(fmt(g.max))" : "< \(fmt(g.grades[i - 1].min))").foregroundStyle(.secondary).monospacedDigit()
                            }
                        }
                    }
                    Button("Reset ranges to defaults") { spread() }.controlSize(.small)
                }.padding(22)
            }
        }
        .frame(minWidth: 640, minHeight: 560).onAppear { g = s.grading }
    }
    func spread() { g.grades = s.defaultGrades(kind: g.kind, highBest: g.highBest, max: g.max) }
    func fmt(_ d: Double) -> String { d == d.rounded() ? String(Int(d)) : String(format: "%.1f", d) }
}

// MARK: - results
struct ResultsSheet: View {
    @ObservedObject var s: TeacherSession
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDrum = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Results").font(.system(size: 18, weight: .bold)); Spacer()
                Button("Refresh") { s.requestResults() }
                Button("Release grades") { s.release() }.help("Send each student their own grade")
                Button { confirmDrum = true } label: { Text("🥁 Drumroll").fontWeight(.bold) }.glassButtonStyle(prominent: true).tint(.indigo1)
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(16)
            Divider()
            ScrollView {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 0) {
                    GridRow {
                        ForEach(["STUDENT", "WORDS", "SPELLING", "AUTO", "POINTS / \(Int(s.resultsMax))", "GRADE", "LEADERBOARD", ""], id: \.self) { Text($0).font(.system(size: 10, weight: .bold)).tracking(0.8).foregroundStyle(.secondary) }
                    }.padding(.vertical, 8)
                    Divider().gridCellUnsizedAxes(.horizontal)
                    ForEach(s.results.sorted { $0.name.localizedCompare($1.name) == .orderedAscending }) { r in
                        ResultRowView(s: s, r: r)
                        Divider().gridCellUnsizedAxes(.horizontal)
                    }
                }.padding(.horizontal, 20).padding(.vertical, 6)
                if s.results.isEmpty { Text("No students yet.").foregroundStyle(.secondary).padding(40) }
            }
        }
        .frame(minWidth: 900, minHeight: 520)
        .onAppear { s.requestResults() }
        .confirmationDialog("Start the drumroll?", isPresented: $confirmDrum) {
            Button("Start drumroll") { s.startDrumroll(); dismiss() }; Button("Cancel", role: .cancel) {}
        } message: { Text("This also sends every student their own grade, and shows the leaderboard to students who joined it.") }
    }
}

struct ResultRowView: View {
    @ObservedObject var s: TeacherSession
    let r: ResultRow
    @State private var pointsText = ""
    @State private var showWords = false

    var body: some View {
        GridRow {
            HStack(spacing: 6) { Text(r.name).fontWeight(.bold); if r.submitted { Image(systemName: "checkmark.seal.fill").foregroundStyle(Color.mint1) } }
            Text("\(r.words)\(r.min > 0 ? " / \(r.min)" : "")").monospacedDigit()
            Group {
                if r.errors == 0 { Text("0") }
                else {
                    Button { showWords = true } label: { Text("\(r.errors)").foregroundStyle(Color.rose1).underline() }.buttonStyle(.plain)
                        .popover(isPresented: $showWords) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Misspelled words").font(.headline)
                                ForEach(r.misspelled, id: \.self) { m in Text("\(m.word)\(m.count > 1 ? "  ×\(m.count)" : "")").font(.system(.body, design: .monospaced)) }
                            }.padding(14).frame(minWidth: 180)
                        }
                }
            }
            Text(fmt(r.autoPoints)).monospacedDigit().foregroundStyle(.secondary)
            TextField(fmt(r.autoPoints), text: $pointsText).textFieldStyle(.plain).roundField(vertical: 5).frame(width: 80)
                .onSubmit { commitPoints() }
            HStack(spacing: 8) {
                CapsuleMenu(selection: Binding(get: { r.manualGrade ?? "" }, set: { s.setGrade(r.id, $0.isEmpty ? nil : $0) }),
                            title: r.manualGrade ?? "\(r.grade) (auto)") {
                    Text(r.manualGrade == nil ? "\(r.grade) (auto)" : "auto").tag("")
                    ForEach(s.grading.grades) { Text($0.label).tag($0.label) }
                }
                Text(r.grade).font(.system(size: 20, weight: .heavy))
            }
            Image(systemName: r.participate ? "checkmark.circle.fill" : "minus").foregroundStyle(r.participate ? Color.mint1 : .secondary)
            Group { if r.manual { Button("Reset") { s.resetGrade(r.id) }.controlSize(.small) } else { Text("") } }
        }
        .padding(.vertical, 8)
        .onAppear { pointsText = r.manualPoints.map(fmt) ?? "" }
        .onChange(of: r.manualPoints) { _, v in pointsText = v.map(fmt) ?? "" }
    }
    func commitPoints() {
        let t = pointsText.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        s.setPoints(r.id, t.isEmpty ? nil : Double(t))
    }
    func fmt(_ d: Double) -> String { d == d.rounded() ? String(Int(d)) : String(format: "%.1f", d) }
}

// MARK: - drumroll
struct Confetti: View {
    struct P { var x: Double; var delay: Double; var dur: Double; var color: Color; var w: Double; var h: Double; var spin: Double }
    let ps: [P] = (0..<140).map { _ in P(x: .random(in: 0...1), delay: .random(in: 0...0.8), dur: .random(in: 2.5...5), color: [Color.amber1, .indigo1, .mint1, .rose1, .white, .cyan].randomElement()!, w: .random(in: 6...11), h: .random(in: 10...18), spin: .random(in: 2...8)) }
    let start = Date()
    var body: some View {
        TimelineView(.animation) { ctx in
            Canvas { g, size in
                let t = ctx.date.timeIntervalSince(start)
                for p in ps {
                    let k = (t - p.delay) / p.dur; if k < 0 || k > 1 { continue }
                    var path = Path(CGRect(x: -p.w / 2, y: -p.h / 2, width: p.w, height: p.h))
                    path = path.applying(CGAffineTransform(rotationAngle: k * p.spin).concatenating(CGAffineTransform(translationX: p.x * size.width + sin(k * 6 + p.x * 9) * 30, y: -20 + k * (size.height + 60))))
                    g.fill(path, with: .color(p.color))
                }
            }
        }.allowsHitTesting(false).ignoresSafeArea()
    }
}

struct DrumrollView: View {
    @ObservedObject var s: TeacherSession
    @State private var shown: [LBEntry] = []
    @State private var title = "🥁"
    @State private var rolling = false
    @State private var confetti = false
    @State private var audio = DrumAudio()

    var body: some View {
        ZStack {
            RadialGradient(colors: [Color(red: 0.23, green: 0.16, blue: 0.56), Color(red: 0.06, green: 0.06, blue: 0.13)], center: .top, startRadius: 20, endRadius: 900).ignoresSafeArea()
            VStack(spacing: 22) {
                Text(title).font(.system(size: 54, weight: .black, design: .rounded)).foregroundStyle(.white)
                    .modifier(Shake(on: rolling)).padding(.top, 36)
                ScrollView {
                    VStack(spacing: 10) {
                        ForEach(shown) { e in row(e).transition(.scale(scale: 0.4).combined(with: .opacity).combined(with: .move(edge: .bottom))) }
                    }.frame(maxWidth: 760).padding(.horizontal, 24)
                }.scrollIndicators(.hidden)
            }
            VStack { HStack { Spacer(); Button("Close") { s.drumroll = nil }.keyboardShortcut(.cancelAction).padding(18) }; Spacer() }
            if confetti { Confetti() }
        }
        .environment(\.colorScheme, .dark)
        .task { await run() }
    }

    func row(_ e: LBEntry) -> some View {
        let podium: [Color] = [Color(red: 0.97, green: 0.79, blue: 0.28), Color(red: 0.81, green: 0.84, blue: 0.88), Color(red: 0.85, green: 0.58, blue: 0.35)]
        let top = e.rank <= 3
        return HStack(spacing: 18) {
            Text("#\(e.rank)").font(.system(size: 32, weight: .black, design: .monospaced)).frame(width: 74, alignment: .leading)
            Text(e.name).font(.system(size: 26, weight: .bold)).lineLimit(1)
            Spacer()
            Text("\(fmt(e.points)) / \(fmt(s.drumMax))").font(.system(size: 15)).opacity(0.65)
            Text(e.grade).font(.system(size: 38, weight: .black, design: .rounded)).frame(minWidth: 70, alignment: .trailing)
        }
        .padding(.horizontal, 22).padding(.vertical, 14)
        .foregroundStyle(top ? Color.black.opacity(0.85) : .white)
        .background(top ? AnyShapeStyle(podium[e.rank - 1]) : AnyShapeStyle(Color.white.opacity(0.1)), in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .shadow(color: e.rank == 1 ? Color.amber1.opacity(0.8) : .clear, radius: 30)
        .scaleEffect(e.rank == 1 ? 1.05 : 1)
    }

    func fmt(_ d: Double) -> String { d == d.rounded() ? String(Int(d)) : String(format: "%.1f", d) }

    func run() async {
        let entries = s.drumroll ?? []
        guard !entries.isEmpty else { title = "Nobody joined the leaderboard"; return }
        func pause(_ sec: Double) async -> Bool { try? await Task.sleep(nanoseconds: UInt64(sec * 1_000_000_000)); return !Task.isCancelled }
        title = "🥁 Drumroll…"; rolling = true; audio.roll(seconds: 4.2)
        guard await pause(4.3) else { return }
        rolling = false; title = "The results are…"
        guard await pause(0.9) else { return }
        let order = Array(entries.reversed())          // last place first
        for (i, e) in order.enumerated() {
            let remaining = order.count - 1 - i
            withAnimation(.spring(duration: 0.6, bounce: 0.35)) { shown.insert(e, at: 0) }
            audio.boom(big: e.rank == 1)
            if e.rank == 1 { title = "🏆 Winner!"; audio.fanfare(); confetti = true }
            if remaining == 0 { break }
            if remaining <= 2 {                         // tension before the podium
                guard await pause(1.0) else { return }
                audio.roll(seconds: 2.1); rolling = true
                guard await pause(2.2) else { return }
                rolling = false
            } else { guard await pause(1.3) else { return } }
        }
    }
}

struct Shake: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View {
        TimelineView(.animation) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            content.offset(x: on ? sin(t * 70) * 3 : 0, y: on ? cos(t * 83) * 2 : 0).rotationEffect(.degrees(on ? sin(t * 60) : 0))
        }
    }
}
