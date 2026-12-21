import Foundation
import SwiftUI
import AppKit

// MARK: - value types
struct StudentInfo: Identifiable, Equatable {
    var id: String; var name: String; var online: Bool; var words: Int; var min: Int; var custom: Bool
    var snippet: String; var submitted: Bool; var watched: Bool; var participate: Bool
    var skipped: Int; var answered: Int; var total: Int
    var away = false; var awayCount = 0
}
struct GradeRange: Identifiable, Equatable { var label: String; var min: Double; var id: String { label } }
struct Grading: Equatable {
    var kind = "1-5"; var highBest = true; var max: Double = 100; var deduction: Double = 1; var lang = "en"; var grades: [GradeRange] = []
}
struct Misspelled: Hashable { var word: String; var count: Int }
struct ResultRow: Identifiable, Equatable {
    var id: String; var name: String; var words: Int; var errors: Int; var misspelled: [Misspelled]
    var autoPoints: Double; var manualPoints: Double?; var manualGrade: String?; var points: Double; var grade: String
    var manual: Bool; var participate: Bool; var submitted: Bool; var min: Int
}
struct LBEntry: Identifiable, Equatable { var rank: Int; var name: String; var points: Double; var grade: String; var id: String { "\(rank)-\(name)" } }
struct QuestionItem: Identifiable, Equatable { var id: String; var text: String }
struct Preset: Identifiable, Hashable { var id: String; var name: String; var labels: [String]; var percents: [Double] }
struct Lang: Identifiable, Hashable { var id: String; var label: String }

enum Phase { case start, connecting, running }

private func num(_ v: Any?) -> Double { (v as? NSNumber)?.doubleValue ?? 0 }
private func int(_ v: Any?) -> Int { (v as? NSNumber)?.intValue ?? 0 }
private func bool(_ v: Any?) -> Bool { (v as? NSNumber)?.boolValue ?? false }
private func str(_ v: Any?) -> String { v as? String ?? "" }

/// Everything the teacher dashboard shows; talks to the SEditor server.
@MainActor
final class TeacherSession: ObservableObject {
    @Published var phase = Phase.start
    @Published var error = ""
    @Published var online = false

    // connection
    @Published var address = UserDefaults.standard.string(forKey: "t.address") ?? ""
    @Published var key = ""
    @Published var teacherName = UserDefaults.standard.string(forKey: "t.name") ?? ""
    @Published var port = UserDefaults.standard.string(forKey: "t.port") ?? "3000"
    @Published var hostMinWords = 0

    // live state
    @Published var code = "······"
    @Published var urls: [String] = []
    @Published var dataDir = ""
    @Published var defaultMin = 0
    @Published var allowOpen = true
    @Published var locked = false
    @Published var watchAll = false
    @Published var watchId: String?
    @Published var students: [StudentInfo] = []
    @Published var questions: [QuestionItem] = []
    @Published var grading = Grading()
    @Published var langs: [Lang] = []
    @Published var presets: [Preset] = []
    @Published var results: [ResultRow] = []
    @Published var resultsMax: Double = 100
    @Published var viewerHTML = ""
    @Published var drumroll: [LBEntry]?
    @Published var drumMax: Double = 100
    @Published var toast: String?

    private var task: URLSessionWebSocketTask?
    private var process: Process?
    private var generation = 0
    private var retry: Task<Void, Never>?
    private var toastWork: Task<Void, Never>?
    private var connectURL: URL?

    init() {
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.process?.terminate() }
        }
    }

    // MARK: hosting
    static func findNode() -> String? {
        let fm = FileManager.default
        for p in ["/opt/homebrew/bin/node", "/usr/local/bin/node", "/usr/bin/node", NSHomeDirectory() + "/.volta/bin/node", NSHomeDirectory() + "/.nvm/current/bin/node"] where fm.isExecutableFile(atPath: p) { return p }
        // login shell PATH (nvm, asdf, …)
        let sh = Process(); sh.executableURL = URL(fileURLWithPath: "/bin/zsh"); sh.arguments = ["-lc", "command -v node"]
        let pipe = Pipe(); sh.standardOutput = pipe; sh.standardError = Pipe()
        try? sh.run(); sh.waitUntilExit()
        let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return out.isEmpty ? nil : out
    }

    /// First free TCP port at or above `start` (checked by trying to bind it).
    static func freePort(from start: Int) -> Int? {
        for p in start..<(start + 50) where p < 65535 {
            let fd = socket(AF_INET, SOCK_STREAM, 0); if fd < 0 { continue }
            var yes: Int32 = 1; setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
            var addr = sockaddr_in(); addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size); addr.sin_family = sa_family_t(AF_INET); addr.sin_port = in_port_t(p).bigEndian; addr.sin_addr.s_addr = INADDR_ANY
            let ok = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } } == 0
            close(fd); if ok { return p }
        }
        return nil
    }

    func host() {
        error = ""
        guard let node = Self.findNode() else {
            error = "Node.js is needed to host a session. Install it from nodejs.org, or use “Connect to a server”."; return
        }
        let serverDir = Bundle.main.resourceURL?.appendingPathComponent("server").path ?? FileManager.default.currentDirectoryPath + "/../"
        guard FileManager.default.fileExists(atPath: serverDir + "/server.js") else { error = "The bundled server files are missing."; return }
        let data = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("SEditor Teacher/submissions").path
        try? FileManager.default.createDirectory(atPath: data, withIntermediateDirectories: true)
        if let free = Self.freePort(from: Int(port) ?? 3000) { port = String(free) }   // e.g. 3000 is often taken by another program
        UserDefaults.standard.set(teacherName, forKey: "t.name"); UserDefaults.standard.set(port, forKey: "t.port")
        let k = (0..<12).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
        var args = ["server.js", "--no-open", "--port", port, "--key", k, "--data", data, "--min", String(hostMinWords)]
        if !teacherName.trimmingCharacters(in: .whitespaces).isEmpty { args += ["--teacher", teacherName] }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: node); p.arguments = args; p.currentDirectoryURL = URL(fileURLWithPath: serverDir)
        let log = Pipe(); p.standardOutput = log; p.standardError = log
        p.terminationHandler = { [weak self] pr in
            Task { @MainActor in
                guard let self, self.process === pr else { return }
                if self.phase != .start { self.error = "The server stopped (exit \(pr.terminationStatus)). Is port \(self.port) already in use?"; self.leave() }
            }
        }
        do { try p.run() } catch { self.error = "Could not start the server: \(error.localizedDescription)"; return }
        process = p
        key = k; address = "localhost:\(port)"
        phase = .connecting
        beginConnect(retries: 25)
    }

    func connectToExisting() {
        error = ""
        guard !address.trimmingCharacters(in: .whitespaces).isEmpty, !key.trimmingCharacters(in: .whitespaces).isEmpty else { error = "Enter the server address and the teacher key."; return }
        UserDefaults.standard.set(address, forKey: "t.address")
        phase = .connecting
        beginConnect(retries: 3)
    }

    private func normalizedAddress() -> String {
        var s = address.trimmingCharacters(in: .whitespaces)
        for p in ["http://", "https://", "ws://", "wss://"] where s.lowercased().hasPrefix(p) { s = String(s.dropFirst(p.count)) }
        while s.hasSuffix("/") { s.removeLast() }
        // a pasted teacher link: host:port/teacher?key=…
        if let r = s.range(of: "/teacher") { let rest = String(s[r.upperBound...]); s = String(s[..<r.lowerBound])
            if let kr = rest.range(of: "key=") { key = String(rest[kr.upperBound...].prefix { $0.isHexDigit }) } }
        return s
    }

    private func beginConnect(retries: Int) {
        let host = normalizedAddress()
        guard let u = URL(string: "ws://\(host)/ws?role=teacher&key=\(key.trimmingCharacters(in: .whitespaces))") else { error = "Bad address."; phase = .start; return }
        connectURL = u
        Task {
            for attempt in 0..<retries {
                if await probe(host) { open(u); return }
                if attempt < retries - 1 { try? await Task.sleep(nanoseconds: 300_000_000) }
            }
            error = "Cannot reach the server at \(host)."; process?.terminate(); process = nil; phase = .start
        }
    }

    private func probe(_ host: String) async -> Bool {
        guard let u = URL(string: "http://\(host)/api/info?key=\(key)") else { return false }
        var req = URLRequest(url: u); req.timeoutInterval = 1.5
        guard let (data, resp) = try? await URLSession.shared.data(for: req), (resp as? HTTPURLResponse)?.statusCode == 200,
              let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        urls = (o["urls"] as? [String]) ?? []; dataDir = str(o["outDir"]); code = str(o["code"])
        return true
    }

    private func open(_ u: URL) {
        generation += 1; let gen = generation
        task?.cancel(with: .goingAway, reason: nil)
        let t = URLSession.shared.webSocketTask(with: u); task = t; t.resume()
        receive(t, gen)
    }

    private func receive(_ t: URLSessionWebSocketTask, _ gen: Int) {
        t.receive { [weak self] result in
            Task { @MainActor in
                guard let self, gen == self.generation else { return }
                switch result {
                case .success(let m):
                    if case .string(let s) = m, let d = s.data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] { self.handle(o) }
                    self.receive(t, gen)
                case .failure:
                    self.online = false
                    if self.phase == .running { self.retry = Task { [weak self] in try? await Task.sleep(nanoseconds: 1_500_000_000); if !Task.isCancelled, let self, let u = self.connectURL { self.open(u) } } }
                    else if self.phase == .connecting { self.error = "Could not connect."; self.phase = .start }
                }
            }
        }
    }

    func send(_ o: [String: Any]) {
        guard let d = try? JSONSerialization.data(withJSONObject: o), let s = String(data: d, encoding: .utf8) else { return }
        task?.send(.string(s)) { _ in }
    }

    func leave() {
        generation += 1; task?.cancel(with: .goingAway, reason: nil); task = nil
        let p = process; process = nil; p?.terminate()
        phase = .start; online = false; students = []; drumroll = nil
    }

    // MARK: messages
    private func parseStudent(_ d: [String: Any]) -> StudentInfo {
        StudentInfo(id: str(d["id"]), name: str(d["name"]), online: bool(d["online"]), words: int(d["words"]), min: int(d["min"]), custom: bool(d["override"]),
                    snippet: str(d["snippet"]), submitted: bool(d["submitted"]), watched: bool(d["watched"]), participate: bool(d["participate"]),
                    skipped: int(d["skipped"]), answered: int(d["answered"]), total: int(d["total"]),
                    away: bool(d["away"]), awayCount: int(d["awayCount"]))
    }
    private func parseGrading(_ d: [String: Any]) -> Grading {
        Grading(kind: str(d["kind"]), highBest: bool(d["highBest"]), max: num(d["max"]), deduction: num(d["deduction"]), lang: str(d["lang"]),
                grades: (d["grades"] as? [[String: Any]] ?? []).map { GradeRange(label: str($0["label"]), min: num($0["min"])) })
    }

    private func handle(_ m: [String: Any]) {
        switch str(m["t"]) {
        case "error": error = str(m["msg"]); phase = .start
        case "state":
            phase = .running; online = true; error = ""
            code = str(m["code"]); defaultMin = int(m["defaultMin"]); allowOpen = bool(m["allowOpen"]); locked = bool(m["locked"]); watchAll = bool(m["watchAll"])
            watchId = m["watchId"] as? String
            if let n = m["teacher"] as? String, !(n == "Teacher" && !teacherName.isEmpty) { teacherName = n == "Teacher" ? "" : n }
            students = (m["students"] as? [[String: Any]] ?? []).map(parseStudent)
            questions = (m["questions"] as? [[String: Any]] ?? []).map { QuestionItem(id: str($0["id"]), text: str($0["text"])) }
            if let g = m["grading"] as? [String: Any] { grading = parseGrading(g) }
            presets = (m["presets"] as? [[String: Any]] ?? []).map { Preset(id: str($0["id"]), name: str($0["name"]), labels: ($0["labels"] as? [String]) ?? [], percents: ($0["percents"] as? [NSNumber] ?? []).map { $0.doubleValue }) }
            langs = (m["langs"] as? [[String: Any]] ?? []).map { Lang(id: str($0["id"]), label: str($0["label"])) }
            Task { await refreshInfo() }
        case "student":
            if let d = m["s"] as? [String: Any] {
                let s = parseStudent(d)
                if let i = students.firstIndex(where: { $0.id == s.id }) { students[i] = s } else { students.append(s) }
            }
        case "watchState": watchAll = bool(m["watchAll"]); watchId = m["watchId"] as? String
            for i in students.indices { students[i].watched = watchAll || students[i].id == watchId }
        case "doc": if str(m["id"]) == watchId { viewerHTML = str(m["html"]) }
        case "results":
            resultsMax = num(m["max"])
            results = (m["list"] as? [[String: Any]] ?? []).map { d in
                ResultRow(id: str(d["id"]), name: str(d["name"]), words: int(d["words"]), errors: int(d["errors"]),
                          misspelled: (d["misspelled"] as? [[String: Any]] ?? []).map { Misspelled(word: str($0["word"]), count: int($0["count"])) },
                          autoPoints: num(d["autoPoints"]), manualPoints: (d["manualPoints"] as? NSNumber)?.doubleValue, manualGrade: d["manualGrade"] as? String,
                          points: num(d["points"]), grade: str(d["grade"]), manual: bool(d["manual"]), participate: bool(d["participate"]),
                          submitted: bool(d["submitted"]), min: int(d["min"]))
            }
        case "drumroll":
            drumMax = num(m["max"])
            drumroll = (m["entries"] as? [[String: Any]] ?? []).map { LBEntry(rank: int($0["rank"]), name: str($0["name"]), points: num($0["points"]), grade: str($0["grade"])) }
        // NOTE: the teacher app is exempt from the lock by design: it has no kiosk code, and the server sends "lock" only to student clients.
        default: break
        }
    }

    private func refreshInfo() async {
        _ = await probe(normalizedAddress())
    }

    // MARK: actions
    func setMin(_ n: Int) { defaultMin = n; send(["t": "setMin", "id": NSNull(), "min": n]) }
    func setMin(_ n: Int, for id: String) { send(["t": "setMin", "id": id, "min": n]) }
    func resetMin(for id: String) { send(["t": "setMin", "id": id, "reset": true]) }
    func setAllowOpen(_ on: Bool) { allowOpen = on; send(["t": "allowOpen", "on": on]) }
    func setLock(_ on: Bool) { locked = on; send(["t": "lock", "on": on]); showToast(on ? "Student screens locked" : "Student screens unlocked") }
    func setWatchAll(_ on: Bool) { watchAll = on; send(["t": "watchAll", "on": on]) }
    func watch(_ id: String?) { send(["t": "watch", "id": id ?? NSNull()]); if id == nil { viewerHTML = "" } }
    func kick(_ id: String) { send(["t": "kick", "id": id]) }
    func saveTeacherName() { send(["t": "setTeacher", "name": teacherName]) }
    func saveQuestions(_ qs: [QuestionItem]) { send(["t": "setQuestions", "questions": qs.map { ["id": $0.id, "text": $0.text] }]) }
    func saveGrading(_ g: Grading) {
        send(["t": "setGrading", "grading": ["kind": g.kind, "highBest": g.highBest, "max": g.max, "deduction": g.deduction, "lang": g.lang,
                                              "grades": g.grades.map { ["label": $0.label, "min": $0.min] }]])
    }
    func requestResults() { send(["t": "results"]) }
    func setPoints(_ id: String, _ p: Double?) { send(["t": "grade", "id": id, "points": p as Any? ?? NSNull()]) }
    func setGrade(_ id: String, _ g: String?) { send(["t": "grade", "id": id, "grade": g as Any? ?? NSNull()]) }
    func resetGrade(_ id: String) { send(["t": "grade", "id": id, "reset": true]) }
    func release() { send(["t": "releaseGrades"]); showToast("Grades sent to students") }
    func startDrumroll() { send(["t": "drumroll"]) }

    func showToast(_ s: String) {
        toastWork?.cancel(); withAnimation(.spring(duration: 0.35)) { toast = s }
        toastWork = Task { [weak self] in try? await Task.sleep(nanoseconds: 2_800_000_000); if !Task.isCancelled { withAnimation { self?.toast = nil } } }
    }

    // MARK: default ranges (same maths as the server)
    /// A regional preset's own percentages, otherwise an even spread.
    func defaultGrades(kind: String, highBest: Bool, max: Double) -> [GradeRange] {
        if let p = presets.first(where: { $0.id == kind }), p.labels.count == p.percents.count {
            return zip(p.labels, p.percents).map { GradeRange(label: $0, min: (max * $1).rounded() / 100) }
        }
        let af = ["A+", "A", "A-", "B+", "B", "B-", "C+", "C", "C-", "D+", "D", "D-", "F+", "F", "F-"]
        var labels = af
        if kind != "A-F" { let n = kind == "1-6" ? 6 : 5; labels = (1...n).map(String.init); if highBest { labels.reverse() } }
        let k = Double(labels.count)
        return labels.enumerated().map { j, l in GradeRange(label: l, min: (max * (k - 1 - Double(j)) / k * 10).rounded() / 10) }
    }
}

