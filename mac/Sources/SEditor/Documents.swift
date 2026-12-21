import AppKit

enum DocFormat: String, CaseIterable, Identifiable {
    case docx, odt, rtf, md, txt
    var id: String { rawValue }
    var label: String {
        switch self {
        case .docx: return "Word (.docx)"
        case .odt: return "OpenDocument (.odt)"
        case .rtf: return "Rich Text (.rtf)"
        case .md: return "Markdown (.md)"
        case .txt: return "Plain text (.txt)"
        }
    }
    static func from(ext: String) -> DocFormat? {
        switch ext.lowercased() {
        case "docx": return .docx
        case "odt": return .odt
        case "rtf": return .rtf
        case "md", "markdown": return .md
        case "txt", "text": return .txt
        default: return nil
        }
    }
}

enum Look {
    static let baseSize: CGFloat = 17
    static var body: NSFont { NSFont(name: "Georgia", size: baseSize) ?? .systemFont(ofSize: baseSize) }
    static func mono(_ size: CGFloat = baseSize - 2) -> NSFont { .monospacedSystemFont(ofSize: size, weight: .regular) }
    static let headingSizes: [Int: CGFloat] = [1: 32, 2: 26, 3: 21]
    static var paragraph: NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 5; p.paragraphSpacing = 8
        return p
    }
    static var bodyAttrs: [NSAttributedString.Key: Any] {
        [.font: body, .foregroundColor: NSColor.black, .paragraphStyle: paragraph]
    }
}

enum Words {
    static let regex = try! NSRegularExpression(pattern: "[\\p{L}\\p{N}]+(?:['’-][\\p{L}\\p{N}]+)*")
    static func count(_ s: String) -> Int {
        regex.numberOfMatches(in: s, range: NSRange(s.startIndex..., in: s))
    }
}

// MARK: - block model used for HTML + Markdown export

struct Run { var text: String; var b = false, i = false, u = false, s = false, c = false }
enum BlockKind { case p, h(Int), quote, ul, ol(Int) }
struct Block { var kind: BlockKind; var runs: [Run] }

extension NSFont {
    var isBold: Bool { fontDescriptor.symbolicTraits.contains(.bold) }
    var isItalic: Bool { fontDescriptor.symbolicTraits.contains(.italic) }
    var isMono: Bool { fontDescriptor.symbolicTraits.contains(.monoSpace) }
}

enum DocModel {
    /// Splits the attributed text into semantic blocks (headings, lists, quotes, paragraphs).
    static func blocks(_ a: NSAttributedString) -> [Block] {
        let ns = a.string as NSString
        var out: [Block] = []
        var loc = 0
        repeat {
            let pr = ns.paragraphRange(for: NSRange(location: loc, length: 0))
            var contentRange = pr
            while contentRange.length > 0, [10, 13, 0x2029].contains(ns.character(at: contentRange.upperBound - 1)) { contentRange.length -= 1 }
            loc = max(pr.upperBound, loc + 1)
            var kind: BlockKind = .p
            var runs: [Run] = []
            var maxSize: CGFloat = 0
            if contentRange.length > 0 {
                a.enumerateAttributes(in: contentRange) { attrs, r, _ in
                    let f = (attrs[.font] as? NSFont) ?? Look.body
                    maxSize = max(maxSize, f.pointSize)
                    var run = Run(text: ns.substring(with: r))
                    run.b = f.isBold; run.i = f.isItalic; run.c = f.isMono
                    run.u = (attrs[.underlineStyle] as? Int ?? 0) != 0
                    run.s = (attrs[.strikethroughStyle] as? Int ?? 0) != 0
                    runs.append(run)
                }
                let ps = a.attribute(.paragraphStyle, at: contentRange.location, effectiveRange: nil) as? NSParagraphStyle
                let ratio = maxSize / Look.baseSize
                if ratio >= 1.7 { kind = .h(1) } else if ratio >= 1.4 { kind = .h(2) } else if ratio >= 1.15 { kind = .h(3) }
                if case .h = kind {
                    runs = runs.map { var r = $0; r.b = false; return r }
                } else if let first = runs.first?.text {
                    if first.hasPrefix("•\t") || first.hasPrefix("• ") {
                        kind = .ul; runs[0].text = String(first.dropFirst(2))
                    } else if let m = first.range(of: "^\\d{1,3}\\.[\\t ]", options: .regularExpression) {
                        kind = .ol(Int(first.prefix(while: { $0 != "." })) ?? 1); runs[0].text = String(first[m.upperBound...])
                    } else if (ps?.headIndent ?? 0) >= 24 && (ps?.firstLineHeadIndent ?? 0) >= 24 {
                        kind = .quote
                        runs = runs.map { var r = $0; r.i = false; return r }
                    }
                }
            }
            out.append(Block(kind: kind, runs: merge(runs)))
        } while loc < ns.length
        return out.isEmpty ? [Block(kind: .p, runs: [])] : out
    }

    static func merge(_ runs: [Run]) -> [Run] {
        var out: [Run] = []
        for r in runs {
            if var l = out.last, l.b == r.b, l.i == r.i, l.u == r.u, l.s == r.s, l.c == r.c {
                l.text += r.text; out[out.count - 1] = l
            } else { out.append(r) }
        }
        return out
    }

    static func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }

    static func html(_ a: NSAttributedString) -> String {
        var out = ""
        var open: String?
        func close() { if let o = open { out += "</\(o)>"; open = nil } }
        for b in blocks(a) {
            let inner = b.runs.map { r -> String in
                var h = esc(r.text).replacingOccurrences(of: "\u{2028}", with: "<br>").replacingOccurrences(of: "\n", with: "<br>")
                if r.c { h = "<code>\(h)</code>" }
                if r.s { h = "<s>\(h)</s>" }
                if r.u { h = "<u>\(h)</u>" }
                if r.i { h = "<em>\(h)</em>" }
                if r.b { h = "<strong>\(h)</strong>" }
                return h
            }.joined()
            let body = inner.isEmpty ? "<br>" : inner
            switch b.kind {
            case .ul, .ol:
                let tag: String; var start = 1
                if case .ol(let n) = b.kind { tag = "ol"; start = n } else { tag = "ul" }
                if open != tag { close(); out += (tag == "ol" && start > 1) ? "<ol start=\"\(start)\">" : "<\(tag)>"; open = tag }
                out += "<li>\(body)</li>"
            case .h(let n): close(); out += "<h\(n)>\(body)</h\(n)>"
            case .quote: close(); out += "<blockquote>\(body)</blockquote>"
            case .p: close(); out += "<p>\(body)</p>"
            }
        }
        close()
        return out
    }

    // MARK: Markdown
    static func markdown(_ a: NSAttributedString) -> String {
        var lines: [String] = []
        var prevList = false
        for b in blocks(a) {
            let t = merge(b.runs).map { r -> String in
                if r.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return r.text }
                let lead = String(r.text.prefix(while: { $0 == " " })), core = r.text.trimmingCharacters(in: .whitespaces)
                var t = core.replacingOccurrences(of: "\n", with: "  \n")
                if r.c { t = "`\(t)`" }; if r.s { t = "~~\(t)~~" }; if r.i { t = "*\(t)*" }; if r.b { t = "**\(t)**" }
                if r.u { t = "<u>\(t)</u>" }
                return lead + t
            }.joined()
            var isList = false
            if !lines.isEmpty { /* blank line between blocks, except inside lists */ }
            switch b.kind {
            case .ul, .ol: isList = true
            default: break
            }
            if !lines.isEmpty && !(isList && prevList) { lines.append("") }
            prevList = isList
            switch b.kind {
            case .h(let n): lines.append(String(repeating: "#", count: n) + " " + t)
            case .quote: lines.append("> " + t)
            case .ul: lines.append("- " + t)
            case .ol(let n): lines.append("\(n). " + t)
            case .p: lines.append(t)
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static func fromMarkdown(_ md: String) -> NSAttributedString {
        let out = NSMutableAttributedString()
        var olCount = 0, prevOl = false
        let lines = md.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        for (idx, line) in lines.enumerated() {
            var text = line, kind = "p", level = 0
            if let m = line.range(of: "^#{1,6}\\s+", options: .regularExpression) {
                level = min(3, line[m].filter { $0 == "#" }.count); kind = "h"; text = String(line[m.upperBound...])
            } else if let m = line.range(of: "^\\s*[-*+]\\s+", options: .regularExpression) {
                kind = "ul"; text = String(line[m.upperBound...])
            } else if let m = line.range(of: "^\\s*\\d+[.)]\\s+", options: .regularExpression) {
                kind = "ol"; text = String(line[m.upperBound...])
            } else if let m = line.range(of: "^\\s*>\\s?", options: .regularExpression) {
                kind = "quote"; text = String(line[m.upperBound...])
            }
            olCount = (kind == "ol") ? (prevOl ? olCount + 1 : 1) : 0
            prevOl = kind == "ol"
            var prefix = ""
            if kind == "ul" { prefix = "•\t" } else if kind == "ol" { prefix = "\(olCount).\t" }
            let para = NSMutableAttributedString(attributedString: inlineMarkdown(prefix + text, heading: kind == "h" ? level : 0))
            let ps = NSMutableParagraphStyle(); ps.setParagraphStyle(Look.paragraph)
            if kind == "ul" || kind == "ol" { ps.headIndent = 26; ps.firstLineHeadIndent = 0; ps.tabStops = [NSTextTab(textAlignment: .left, location: 26)]; ps.defaultTabInterval = 26 }
            if kind == "quote" { ps.headIndent = 28; ps.firstLineHeadIndent = 28 }
            para.addAttribute(.paragraphStyle, value: ps, range: NSRange(location: 0, length: para.length))
            out.append(para)
            if idx < lines.count - 1 { out.append(NSAttributedString(string: "\n", attributes: Look.bodyAttrs)) }
        }
        return out
    }

    private static func inlineMarkdown(_ s: String, heading: Int) -> NSAttributedString {
        let size = heading > 0 ? (Look.headingSizes[heading] ?? Look.baseSize) : Look.baseSize
        var base = Look.body.withSize(size)
        if heading > 0 { base = NSFontManager.shared.convert(base, toHaveTrait: .boldFontMask) }
        let out = NSMutableAttributedString()
        let opts = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        let parsed = (try? AttributedString(markdown: s.replacingOccurrences(of: "<u>", with: "").replacingOccurrences(of: "</u>", with: ""), options: opts)) ?? AttributedString(s)
        for run in parsed.runs {
            var f = base
            let intent = run.inlinePresentationIntent ?? []
            if intent.contains(.stronglyEmphasized) { f = NSFontManager.shared.convert(f, toHaveTrait: .boldFontMask) }
            if intent.contains(.emphasized) { f = NSFontManager.shared.convert(f, toHaveTrait: .italicFontMask) }
            if intent.contains(.code) { f = Look.mono(size - 2) }
            var attrs: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: NSColor.black]
            if intent.contains(.strikethrough) { attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            out.append(NSAttributedString(string: String(parsed[run.range].characters), attributes: attrs))
        }
        return out
    }
}

// MARK: - import / export

enum DocIO {
    static func export(_ a: NSAttributedString, as f: DocFormat) throws -> Data {
        let full = NSRange(location: 0, length: a.length)
        switch f {
        case .txt: return Data(a.string.replacingOccurrences(of: "\t", with: "\t").utf8)
        case .md: return Data(DocModel.markdown(a).utf8)
        case .rtf: return try a.data(from: full, documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        case .docx: return try a.data(from: full, documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML])
        case .odt: return try a.data(from: full, documentAttributes: [.documentType: NSAttributedString.DocumentType.openDocument])
        }
    }

    static func importData(_ d: Data, format f: DocFormat) throws -> NSAttributedString {
        switch f {
        case .txt:
            return NSAttributedString(string: String(decoding: d, as: UTF8.self).replacingOccurrences(of: "\r\n", with: "\n"), attributes: Look.bodyAttrs)
        case .md: return DocModel.fromMarkdown(String(decoding: d, as: UTF8.self))
        case .rtf, .docx, .odt:
            let type: NSAttributedString.DocumentType = f == .rtf ? .rtf : (f == .docx ? .officeOpenXML : .openDocument)
            let a = try NSAttributedString(data: d, options: [.documentType: type], documentAttributes: nil)
            return normalize(a)
        }
    }

    /// Foreign documents use any font/size/colour. Re-style so they look like ours:
    /// same font family, body size scaled to 17pt, black text, white background.
    static func normalize(_ a: NSAttributedString) -> NSAttributedString {
        let m = NSMutableAttributedString(attributedString: a)
        var sizeChars: [CGFloat: Int] = [:]
        m.enumerateAttribute(.font, in: NSRange(location: 0, length: m.length)) { v, r, _ in
            if let f = v as? NSFont { sizeChars[(f.pointSize * 2).rounded() / 2, default: 0] += r.length }
        }
        let mode = sizeChars.max(by: { $0.value < $1.value })?.key ?? Look.baseSize
        let scale = Look.baseSize / max(mode, 1)
        m.enumerateAttribute(.font, in: NSRange(location: 0, length: m.length)) { v, r, _ in
            let old = (v as? NSFont) ?? Look.body
            var f: NSFont = old.isMono ? Look.mono(old.pointSize * scale) : Look.body.withSize(old.pointSize * scale)
            if old.isBold { f = NSFontManager.shared.convert(f, toHaveTrait: .boldFontMask) }
            if old.isItalic { f = NSFontManager.shared.convert(f, toHaveTrait: .italicFontMask) }
            m.addAttribute(.font, value: f, range: r)
        }
        let all = NSRange(location: 0, length: m.length)
        m.addAttribute(.foregroundColor, value: NSColor.black, range: all)
        m.removeAttribute(.backgroundColor, range: all)
        m.removeAttribute(.link, range: all)
        return m
    }

    static func fromHTML(_ html: String) -> NSAttributedString? {
        guard let d = html.data(using: .utf8),
              let a = try? NSAttributedString(data: d, options: [.documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue], documentAttributes: nil)
        else { return nil }
        return normalize(a)
    }
}

extension NSFont {
    func withSize(_ s: CGFloat) -> NSFont { NSFont(descriptor: fontDescriptor, size: s) ?? self }
}
