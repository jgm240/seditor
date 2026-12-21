import Foundation
import SwiftUI
import AppKit

struct Question: Identifiable, Equatable { let id: String; let text: String }
enum QState { case open, skipped, done }
struct GradeResult: Equatable { var grade: String; var points: Double; var max: Double; var errors: Int; var words: [String]; var manual: Bool }
struct LBRow: Identifiable, Equatable { var rank: Int; var name: String; var points: Double; var grade: String; var id: String { "\(rank)-\(name)" } }

/// Talks to the teacher's SEditor server and holds everything the UI shows.
@MainActor
final class Session: ObservableObject {
    @Published var server = UserDefaults.standard.string(forKey: "server") ?? ""
    @Published var code = ""
    @Published var name = UserDefaults.standard.string(forKey: "name") ?? ""
    @Published var joined = false
    @Published var connecting = false
    @Published var online = false
    @Published var error = ""
    @Published var minWords = 0
    @Published var words = 0
    @Published var watching = false
    @Published var submitted = false
    @Published var allowOpen = true
    @Published var toast: String?
    @Published var locked = false
    @Published var participate = false
    @Published var gradeResult: GradeResult?
    @Published var leaderboard: [LBRow]?
    @Published var questions: [Question] = []
    @Published var currentQ: String?
    @Published private(set) var qRevision = 0          // bumps when per-question states change
    private var answers: [String: NSAttributedString] = [:]
    private var skipped: Set<String> = []
    private var loading = false
    /// Provided by the editor
    var liveAttributed: (() -> NSAttributedString)?
    var loadAttributed: ((NSAttributedString) -> Void)?

    /// Set by the editor: gives us the current document when we need to send it.
    var snapshot: (() -> (html: String, text: String))?
    /// Called once after the first join with the server's copy of the document (after a refresh/crash).
    var restore: ((String) -> Void)?

    private var task: URLSessionWebSocketTask?
    private var id = UserDefaults.standard.string(forKey: "id") ?? ""
    private var hasJoinedOnce = false
    private var retry: Task<Void, Never>?
    private var sendWork: Task<Void, Never>?
    private var toastWork: Task<Void, Never>?
    private var generation = 0
    private var failsafe: Task<Void, Never>?

    var canSubmit: Bool { joined && online && words >= minWords }

    // MARK: connect
    func join() {
        error = ""
        let s = server.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty else { error = "Enter the server address your teacher gave you."; return }
        guard !code.trimmingCharacters(in: .whitespaces).isEmpty else { error = "Enter the join code."; return }
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty else { error = "Enter your name."; return }
        UserDefaults.standard.set(s, forKey: "server")
        UserDefaults.standard.set(name, forKey: "name")
        connecting = true
        connect()
    }

    private func url() -> URL? {
        var s = server.trimmingCharacters(in: .whitespaces)
        for p in ["http://", "https://", "ws://", "wss://"] where s.lowercased().hasPrefix(p) { s = String(s.dropFirst(p.count)) }
        while s.hasSuffix("/") { s.removeLast() }
        return URL(string: "ws://\(s)/ws?role=student")
    }

    private func connect() {
        retry?.cancel()
        task?.cancel(with: .goingAway, reason: nil)
        guard let u = url() else { error = "That server address does not look right."; connecting = false; return }
        generation += 1
        let gen = generation
        let t = URLSession.shared.webSocketTask(with: u)
        task = t
        t.resume()
        send(["t": "join", "code": code.trimmingCharacters(in: .whitespaces).uppercased(),
              "name": name.trimmingCharacters(in: .whitespaces), "id": id])
        receive(t, gen)
    }

    private func receive(_ t: URLSessionWebSocketTask, _ gen: Int) {
        t.receive { [weak self] result in
            Task { @MainActor in
                guard let self, gen == self.generation else { return }
                switch result {
                case .success(let msg):
                    if case .string(let s) = msg, let d = s.data(using: .utf8),
                       let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] { self.handle(obj) }
                    self.receive(t, gen)
                case .failure:
                    self.online = false
                    if self.locked {   // failsafe: never trap a student if the teacher's computer disappears
                        self.failsafe?.cancel()
                        self.failsafe = Task { [weak self] in
                            try? await Task.sleep(nanoseconds: 120_000_000_000)
                            if !Task.isCancelled, let self, !self.online, self.locked { self.locked = false; self.showToast("Connection to your teacher was lost for 2 minutes – the lock was released") }
                        }
                    }
                    if self.joined {
                        self.retry = Task { [weak self] in
                            try? await Task.sleep(nanoseconds: 1_500_000_000)
                            if !Task.isCancelled { self?.connect() }
                        }
                    } else if self.connecting {
                        self.connecting = false
                        if self.error.isEmpty { self.error = "Cannot reach the server. Check the address and your Wi-Fi." }
                    }
                }
            }
        }
    }

    private func send(_ obj: [String: Any]) {
        guard let d = try? JSONSerialization.data(withJSONObject: obj), let s = String(data: d, encoding: .utf8) else { return }
        task?.send(.string(s)) { _ in }
    }

    // MARK: messages
    private func handle(_ m: [String: Any]) {
        switch m["t"] as? String {
        case "joinError":
            connecting = false; joined = false
            error = m["msg"] as? String ?? "Could not join."
            generation += 1; task?.cancel(with: .goingAway, reason: nil)
        case "joined":
            id = m["id"] as? String ?? id
            UserDefaults.standard.set(id, forKey: "id")
            minWords = m["min"] as? Int ?? 0
            allowOpen = (m["allowOpen"] as? Bool) ?? true
            participate = (m["participate"] as? Bool) ?? false
            locked = (m["locked"] as? Bool) ?? false
            failsafe?.cancel()
            submitted = m["submitted"] as? Bool ?? false
            setWatching(m["watching"] as? Bool ?? false)
            online = true; connecting = false; joined = true
            if let list = m["questions"] as? [[String: Any]], !list.isEmpty {
                if !hasJoinedOnce { applyQuestions(list, answers: m["answers"] as? [String: Any]) }
            } else if !hasJoinedOnce, let html = m["html"] as? String, !html.isEmpty { restore?(html) }
            hasJoinedOnce = true
            pushNow()
        case "min":
            minWords = m["min"] as? Int ?? 0
            showToast(minWords > 0 ? "Minimum is now \(minWords) words" : "No minimum word count")
        case "questions":
            applyQuestions(m["questions"] as? [[String: Any]] ?? [], answers: nil)
            showToast(questions.isEmpty ? "Questions removed" : "Your teacher updated the questions")
        case "grade":
            let n = { (v: Any?) -> Double in (v as? NSNumber)?.doubleValue ?? 0 }
            gradeResult = GradeResult(grade: m["grade"] as? String ?? "", points: n(m["points"]), max: n(m["max"]), errors: Int(n(m["errors"])),
                                      words: (m["misspelled"] as? [[String: Any]] ?? []).compactMap { $0["word"] as? String }, manual: m["manual"] as? Bool ?? false)
        case "leaderboard":
            leaderboard = (m["entries"] as? [[String: Any]] ?? []).map { LBRow(rank: Int(($0["rank"] as? NSNumber)?.intValue ?? 0), name: $0["name"] as? String ?? "", points: ($0["points"] as? NSNumber)?.doubleValue ?? 0, grade: $0["grade"] as? String ?? "") }
            gradeResult = nil
        case "lock":
            locked = m["on"] as? Bool ?? false
            showToast(locked ? "🔒 Your teacher locked the test" : "🔓 Test unlocked")
        case "watching": setWatching(m["on"] as? Bool ?? false)
        case "allowOpen":
            allowOpen = m["on"] as? Bool ?? true
            showToast(allowOpen ? "Opening files is now allowed" : "Opening files is now disabled")
        case "submitted": submitted = true; showToast("Submitted ✓")
        case "submitError": showToast(m["msg"] as? String ?? "Cannot submit yet")
        case "kicked":
            generation += 1; task?.cancel(with: .goingAway, reason: nil)
            joined = false; online = false; hasJoinedOnce = false
            error = "Your teacher removed you from the session."
        default: break
        }
    }

    private func setWatching(_ on: Bool) {
        if on && !watching { showToast("👁  Your teacher is now watching") }
        withAnimation(.spring(duration: 0.4)) { watching = on }
    }

    func showToast(_ text: String) {
        toastWork?.cancel()
        withAnimation(.spring(duration: 0.35)) { toast = text }
        toastWork = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_200_000_000)
            if !Task.isCancelled { withAnimation { self?.toast = nil } }
        }
    }

    // MARK: document updates
    func qState(_ q: Question) -> QState {
        let text = q.id == currentQ ? (liveAttributed?().string ?? "") : (answers[q.id]?.string ?? "")
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .done }
        return skipped.contains(q.id) ? .skipped : .open
    }

    private func totalWords() -> Int {
        if questions.isEmpty { return Words.count(liveAttributed?().string ?? "") }
        return questions.reduce(0) { $0 + Words.count($1.id == currentQ ? (liveAttributed?().string ?? "") : (answers[$1.id]?.string ?? "")) }
    }

    func switchTo(_ id: String) {
        guard id != currentQ, questions.contains(where: { $0.id == id }) else { return }
        if let cur = currentQ, let a = liveAttributed?() { answers[cur] = a }
        currentQ = id
        loading = true
        loadAttributed?(answers[id] ?? NSAttributedString(string: "", attributes: Look.bodyAttrs))
        loading = false
        words = totalWords(); qRevision += 1
        pushNow()
    }

    private func nextPending() -> Question? {
        guard let start = questions.firstIndex(where: { $0.id == currentQ }), questions.count > 1 else { return nil }
        let order = (1..<questions.count).map { questions[(start + $0) % questions.count] }
        return order.first { qState($0) == .open } ?? order.first { qState($0) == .skipped }
    }

    var currentIsEmpty: Bool { (liveAttributed?().string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    func skipCurrent() {
        guard let cur = currentQ, currentIsEmpty else { return }
        skipped.insert(cur); answers[cur] = NSAttributedString(string: "")
        send(["t": "skip", "q": cur, "on": true])
        if let n = nextPending() { switchTo(n.id); showToast("Skipped – it stays in the list on the left") }
        else { qRevision += 1; showToast("No other questions left") }
    }
    func nextQuestion() {
        if let n = nextPending() { switchTo(n.id) } else { showToast("That was the last open question") }
    }

    private func applyQuestions(_ list: [[String: Any]], answers serverAnswers: [String: Any]?) {
        let qs = list.compactMap { d -> Question? in
            guard let id = d["id"] as? String, let t = d["text"] as? String else { return nil }
            return Question(id: id, text: t)
        }
        if let sa = serverAnswers {   // after a restart/refresh: rebuild from the server's copy
            for q in qs {
                guard let a = sa[q.id] as? [String: Any] else { continue }
                if let html = a["html"] as? String, !html.isEmpty, let att = DocIO.fromHTML(html) { answers[q.id] = att }
                if a["skipped"] as? Bool == true { skipped.insert(q.id) }
            }
        }
        questions = qs
        if qs.isEmpty { currentQ = nil; qRevision += 1; return }
        if currentQ == nil || !qs.contains(where: { $0.id == currentQ }) {
            currentQ = nil
            let first = qs.first { qState($0) == .open } ?? qs[0]
            switchTo(first.id)
        } else { qRevision += 1 }
        words = totalWords()
    }

    func documentChanged() {
        if loading { return }
        words = totalWords()
        qRevision += 1
        submitted = false
        sendWork?.cancel()
        sendWork = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 120_000_000)
            if !Task.isCancelled { self?.pushNow() }
        }
    }

    func pushNow() {
        guard joined, online, let snap = snapshot?() else { return }
        var m: [String: Any] = ["t": "doc", "html": snap.html, "text": snap.text]
        if !questions.isEmpty, let q = currentQ { m["q"] = q }
        send(m)
    }

    func setParticipate(_ on: Bool) { participate = on; send(["t": "participate", "on": on]); showToast(on ? "You will appear on the leaderboard" : "You will not appear on the leaderboard") }

    func reportAway(_ away: Bool) { send(["t": "focus", "away": away]) }

    func submit() { pushNow(); send(["t": "submit"]) }

    func leave() {
        generation += 1; task?.cancel(with: .goingAway, reason: nil)
        joined = false; online = false; hasJoinedOnce = false; connecting = false
        questions = []; currentQ = nil; answers = [:]; skipped = []
    }
}
