import SwiftUI
import AppKit

/// An NSTextView with every kind of automatic text "help" disabled — and kept disabled,
/// even if the student finds the Edit ▸ Spelling / Substitutions menu items.
final class TestTextView: NSTextView {
    private static let blocked: Set<Selector> = [
        #selector(NSTextView.toggleAutomaticSpellingCorrection(_:)),
        #selector(NSTextView.toggleContinuousSpellChecking(_:)),
        #selector(NSTextView.toggleGrammarChecking(_:)),
        #selector(NSTextView.toggleAutomaticQuoteSubstitution(_:)),
        #selector(NSTextView.toggleAutomaticDashSubstitution(_:)),
        #selector(NSTextView.toggleAutomaticTextReplacement(_:)),
        #selector(NSTextView.toggleAutomaticLinkDetection(_:)),
        #selector(NSTextView.toggleAutomaticDataDetection(_:)),
        #selector(NSTextView.toggleSmartInsertDelete(_:)),
        #selector(NSTextView.checkSpelling(_:)),
        #selector(NSTextView.showGuessPanel(_:)),
        #selector(NSTextView.changeSpelling(_:)),
        #selector(NSTextView.ignoreSpelling(_:)),
        #selector(NSTextView.orderFrontSubstitutionsPanel(_:)),
        #selector(NSTextView.performTextFinderAction(_:)),
    ]

    func lockDown() {
        isAutomaticSpellingCorrectionEnabled = false
        isContinuousSpellCheckingEnabled = false
        isGrammarCheckingEnabled = false
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticLinkDetectionEnabled = false
        isAutomaticDataDetectionEnabled = false
        isAutomaticTextCompletionEnabled = false
        smartInsertDeleteEnabled = false
        inlinePredictionType = .no
        if #available(macOS 15.0, *) {
            mathExpressionCompletionType = .no
            writingToolsBehavior = .none
        }
        usesFindBar = false
    }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if let a = item.action, Self.blocked.contains(a) { return false }
        return super.validateUserInterfaceItem(item)
    }
    override func toggleAutomaticSpellingCorrection(_ sender: Any?) {}
    override func toggleContinuousSpellChecking(_ sender: Any?) {}
    override func toggleGrammarChecking(_ sender: Any?) {}
    override func toggleAutomaticQuoteSubstitution(_ sender: Any?) {}
    override func toggleAutomaticDashSubstitution(_ sender: Any?) {}
    override func toggleAutomaticTextReplacement(_ sender: Any?) {}
    override func toggleAutomaticLinkDetection(_ sender: Any?) {}
    override func toggleAutomaticDataDetection(_ sender: Any?) {}
    override func toggleSmartInsertDelete(_ sender: Any?) {}
    override func checkSpelling(_ sender: Any?) {}
    override func showGuessPanel(_ sender: Any?) {}
    override func orderFrontSubstitutionsPanel(_ sender: Any?) {}
    // Plain-text paste only.
    override func paste(_ sender: Any?) { pasteAsPlainText(sender) }
    override func writeSelection(to pboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
        super.writeSelection(to: pboard, types: types)
    }
}

/// Drives the text view from SwiftUI (toolbar buttons, file open/save, restore).
@MainActor
final class EditorController: ObservableObject {
    weak var textView: TestTextView?
    var onChange: (() -> Void)?
    @Published var bold = false
    @Published var italic = false
    @Published var underline = false
    @Published var strike = false

    private var tv: TestTextView? { textView }

    var attributed: NSAttributedString { tv?.attributedString() ?? NSAttributedString() }
    var plainText: String { tv?.string ?? "" }
    var isEmpty: Bool { plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    func load(_ a: NSAttributedString) {
        guard let tv, let ts = tv.textStorage else { return }
        ts.setAttributedString(a)
        tv.typingAttributes = Look.bodyAttrs
        tv.setSelectedRange(NSRange(location: ts.length, length: 0))
        onChange?()
    }

    // MARK: formatting
    private func modifyFonts(_ transform: @escaping (NSFont) -> NSFont) {
        guard let tv, let ts = tv.textStorage else { return }
        let r = tv.selectedRange()
        if r.length == 0 {
            var t = tv.typingAttributes
            t[.font] = transform((t[.font] as? NSFont) ?? Look.body)
            tv.typingAttributes = t
        } else if tv.shouldChangeText(in: r, replacementString: nil) {
            ts.beginEditing()
            ts.enumerateAttribute(.font, in: r) { v, sub, _ in
                ts.addAttribute(.font, value: transform((v as? NSFont) ?? Look.body), range: sub)
            }
            ts.endEditing(); tv.didChangeText()
        }
        refreshState()
    }

    func toggle(_ trait: NSFontTraitMask) {
        guard let tv else { return }
        let r = tv.selectedRange()
        let probe = r.length > 0 ? (tv.textStorage?.attribute(.font, at: r.location, effectiveRange: nil) as? NSFont) : (tv.typingAttributes[.font] as? NSFont)
        let has = trait == .boldFontMask ? (probe?.isBold ?? false) : (probe?.isItalic ?? false)
        modifyFonts { f in
            let fm = NSFontManager.shared
            return has ? fm.convert(f, toNotHaveTrait: trait) : fm.convert(f, toHaveTrait: trait)
        }
    }

    func toggleAttribute(_ key: NSAttributedString.Key) {
        guard let tv, let ts = tv.textStorage else { return }
        let r = tv.selectedRange()
        if r.length == 0 {
            var t = tv.typingAttributes
            if (t[key] as? Int ?? 0) != 0 { t.removeValue(forKey: key) } else { t[key] = NSUnderlineStyle.single.rawValue }
            tv.typingAttributes = t
        } else if tv.shouldChangeText(in: r, replacementString: nil) {
            let on = (ts.attribute(key, at: r.location, effectiveRange: nil) as? Int ?? 0) != 0
            if on { ts.removeAttribute(key, range: r) } else { ts.addAttribute(key, value: NSUnderlineStyle.single.rawValue, range: r) }
            tv.didChangeText()
        }
        refreshState()
    }

    func refreshState() {
        guard let tv else { return }
        let r = tv.selectedRange()
        let a: [NSAttributedString.Key: Any] = r.length > 0 && r.location < tv.string.utf16.count
            ? (tv.textStorage?.attributes(at: r.location, effectiveRange: nil) ?? [:]) : tv.typingAttributes
        let f = a[.font] as? NSFont
        bold = f?.isBold ?? false; italic = f?.isItalic ?? false
        underline = (a[.underlineStyle] as? Int ?? 0) != 0; strike = (a[.strikethroughStyle] as? Int ?? 0) != 0
    }

    func setHeading(_ level: Int) {
        guard let tv, let ts = tv.textStorage else { return }
        let para = (ts.string as NSString).paragraphRange(for: tv.selectedRange())
        guard tv.shouldChangeText(in: para, replacementString: nil) else { return }
        let size = level == 0 ? Look.baseSize : (Look.headingSizes[level] ?? Look.baseSize)
        ts.beginEditing()
        ts.enumerateAttribute(.font, in: para) { v, sub, _ in
            var f = ((v as? NSFont) ?? Look.body).withSize(size)
            let fm = NSFontManager.shared
            f = level == 0 ? fm.convert(f, toNotHaveTrait: .boldFontMask) : fm.convert(f, toHaveTrait: .boldFontMask)
            ts.addAttribute(.font, value: f, range: sub)
        }
        ts.endEditing(); tv.didChangeText()
        var t = tv.typingAttributes
        t[.font] = level == 0 ? Look.body : NSFontManager.shared.convert(Look.body.withSize(size), toHaveTrait: .boldFontMask)
        tv.typingAttributes = t
    }

    func toggleList(ordered: Bool) {
        guard let tv, let ts = tv.textStorage else { return }
        let para = (ts.string as NSString).paragraphRange(for: tv.selectedRange())
        let text = (ts.string as NSString).substring(with: para)
        let existing = text.range(of: "^(•|\\d{1,3}\\.)\\t", options: .regularExpression)
        if let e = existing {
            let len = text.distance(from: text.startIndex, to: e.upperBound)
            let r = NSRange(location: para.location, length: len)
            if tv.shouldChangeText(in: r, replacementString: "") { ts.replaceCharacters(in: r, with: ""); tv.didChangeText() }
            let p = (ts.string as NSString).paragraphRange(for: NSRange(location: min(para.location, ts.length), length: 0))
            if p.length > 0 { ts.addAttribute(.paragraphStyle, value: Look.paragraph, range: p) }
        } else {
            EditorRules.makeListItem(tv, at: para.location, prefix: ordered ? "1.\t" : "•\t")
        }
    }

    func toggleQuote() {
        guard let tv, let ts = tv.textStorage else { return }
        let para = (ts.string as NSString).paragraphRange(for: tv.selectedRange())
        guard tv.shouldChangeText(in: para, replacementString: nil) else { return }
        let cur = ts.length > 0 ? ts.attribute(.paragraphStyle, at: min(para.location, ts.length - 1), effectiveRange: nil) as? NSParagraphStyle : nil
        let isQuote = (cur?.headIndent ?? 0) >= 24 && (cur?.firstLineHeadIndent ?? 0) >= 24
        let ps = NSMutableParagraphStyle(); ps.setParagraphStyle(Look.paragraph)
        if !isQuote { ps.headIndent = 28; ps.firstLineHeadIndent = 28 }
        if para.length > 0 { ts.addAttribute(.paragraphStyle, value: ps, range: para) }
        var t = tv.typingAttributes; t[.paragraphStyle] = ps; tv.typingAttributes = t
        tv.didChangeText()
    }
}

/// Markdown-as-you-type + list continuation.
@MainActor
enum EditorRules {
    static func makeListItem(_ tv: NSTextView, at loc: Int, prefix: String) {
        guard let ts = tv.textStorage else { return }
        let ps = NSMutableParagraphStyle(); ps.setParagraphStyle(Look.paragraph)
        ps.headIndent = 26; ps.firstLineHeadIndent = 0
        ps.tabStops = [NSTextTab(textAlignment: .left, location: 26)]; ps.defaultTabInterval = 26
        var attrs = tv.typingAttributes; attrs[.paragraphStyle] = ps; attrs[.font] = Look.body
        attrs.removeValue(forKey: .strikethroughStyle); attrs.removeValue(forKey: .underlineStyle)
        let r = NSRange(location: loc, length: 0)
        guard tv.shouldChangeText(in: r, replacementString: prefix) else { return }
        ts.replaceCharacters(in: r, with: NSAttributedString(string: prefix, attributes: attrs))
        tv.didChangeText()
        let para = (ts.string as NSString).paragraphRange(for: NSRange(location: loc, length: 0))
        ts.addAttribute(.paragraphStyle, value: ps, range: para)
        tv.typingAttributes = attrs
        tv.setSelectedRange(NSRange(location: loc + (prefix as NSString).length, length: 0))
    }

    static var busy = false   // our own edits call shouldChangeText, which would re-enter the delegate

    /// Called from `textView(_:shouldChangeTextIn:replacementString:)`. Returns true if we handled Enter ourselves.
    static func handleEnter(_ tv: NSTextView) -> Bool {
        if busy { return false }
        busy = true; defer { busy = false }
        guard let ts = tv.textStorage else { return false }
        let sel = tv.selectedRange()
        guard sel.length == 0 else { return false }
        let ns = ts.string as NSString
        let para = ns.paragraphRange(for: sel)
        let line = ns.substring(with: para).trimmingCharacters(in: .newlines)
        if let m = line.range(of: "^(•|(\\d{1,3})\\.)\\t", options: .regularExpression) {
            let prefix = String(line[m])
            if line.count == prefix.count { // empty item: leave the list
                let r = NSRange(location: para.location, length: (prefix as NSString).length)
                if tv.shouldChangeText(in: r, replacementString: "") {
                    ts.replaceCharacters(in: r, with: ""); tv.didChangeText()
                    ts.addAttribute(.paragraphStyle, value: Look.paragraph, range: (ts.string as NSString).paragraphRange(for: NSRange(location: para.location, length: 0)))
                    tv.typingAttributes = Look.bodyAttrs
                }
                return true
            }
            var next = "•\t"
            if let n = Int(prefix.prefix(while: { $0.isNumber })) { next = "\(n + 1).\t" }
            let at = sel.location
            guard tv.shouldChangeText(in: NSRange(location: at, length: 0), replacementString: "\n") else { return true }
            ts.replaceCharacters(in: NSRange(location: at, length: 0), with: NSAttributedString(string: "\n", attributes: tv.typingAttributes))
            tv.didChangeText()
            makeListItem(tv, at: at + 1, prefix: next)
            return true
        }
        return false
    }

    private static let inline: [(NSRegularExpression, String)] = [
        (try! NSRegularExpression(pattern: "\\*\\*([^*\\s](?:[^*]*[^*\\s])?)\\*\\*$"), "bold"),
        (try! NSRegularExpression(pattern: "(?<![\\w])__([^_\\s](?:[^_]*[^_\\s])?)__$"), "bold"),
        (try! NSRegularExpression(pattern: "~~([^~\\s](?:[^~]*[^~\\s])?)~~$"), "strike"),
        (try! NSRegularExpression(pattern: "(?<![*\\w])\\*([^*\\s](?:[^*]*[^*\\s])?)\\*$"), "italic"),
        (try! NSRegularExpression(pattern: "(?<![_\\w])_([^_\\s](?:[^_]*[^_\\s])?)_$"), "italic"),
        (try! NSRegularExpression(pattern: "`([^`]+)`$"), "code"),
    ]

    /// Runs after a single character was typed.
    static func afterTyping(_ tv: NSTextView, typed: String) {
        guard let ts = tv.textStorage else { return }
        let caret = tv.selectedRange().location
        guard tv.selectedRange().length == 0, caret > 0 else { return }
        let ns = ts.string as NSString
        let para = ns.paragraphRange(for: NSRange(location: caret - 1, length: 0))
        let before = ns.substring(with: NSRange(location: para.location, length: caret - para.location))

        if typed == " " {
            if let m = before.range(of: "^(#{1,3}|[-*+]|\\d{1,3}\\.|>) $", options: .regularExpression) {
                let marker = String(before[m]).trimmingCharacters(in: .whitespaces)
                let del = NSRange(location: para.location, length: (before as NSString).length)
                guard tv.shouldChangeText(in: del, replacementString: "") else { return }
                ts.replaceCharacters(in: del, with: ""); tv.didChangeText()
                tv.setSelectedRange(NSRange(location: para.location, length: 0))
                if marker.hasPrefix("#") {
                    let level = marker.count
                    let size = Look.headingSizes[level] ?? Look.baseSize
                    let f = NSFontManager.shared.convert(Look.body.withSize(size), toHaveTrait: .boldFontMask)
                    var t = Look.bodyAttrs; t[.font] = f; tv.typingAttributes = t
                    let p = ns.paragraphRange(for: NSRange(location: para.location, length: 0))
                    if p.length > 0 { ts.addAttribute(.font, value: f, range: NSRange(location: p.location, length: max(0, p.length - ((ts.string as NSString).substring(with: p).hasSuffix("\n") ? 1 : 0)))) }
                } else if marker == ">" {
                    let ps = NSMutableParagraphStyle(); ps.setParagraphStyle(Look.paragraph); ps.headIndent = 28; ps.firstLineHeadIndent = 28
                    var t = Look.bodyAttrs; t[.paragraphStyle] = ps; tv.typingAttributes = t
                    let p = (ts.string as NSString).paragraphRange(for: NSRange(location: para.location, length: 0))
                    if p.length > 0 { ts.addAttribute(.paragraphStyle, value: ps, range: p) }
                } else if let n = Int(marker.dropLast()) {
                    makeListItem(tv, at: para.location, prefix: "\(n).\t")
                } else {
                    makeListItem(tv, at: para.location, prefix: "•\t")
                }
            }
            return
        }
        guard "*_~`".contains(typed) else { return }
        // don't convert inside code
        if let f = ts.attribute(.font, at: caret - 1, effectiveRange: nil) as? NSFont, f.isMono { return }
        let full = NSRange(location: 0, length: (before as NSString).length)
        for (re, kind) in inline {
            guard let m = re.firstMatch(in: before, range: full) else { continue }
            let inner = (before as NSString).substring(with: m.range(at: 1))
            let whole = NSRange(location: para.location + m.range.location, length: m.range.length)
            var attrs = ts.attributes(at: whole.location, effectiveRange: nil)
            guard tv.shouldChangeText(in: whole, replacementString: inner) else { return }
            let fm = NSFontManager.shared
            var f = (attrs[.font] as? NSFont) ?? Look.body
            switch kind {
            case "bold": f = fm.convert(f, toHaveTrait: .boldFontMask)
            case "italic": f = fm.convert(f, toHaveTrait: .italicFontMask)
            case "code": f = Look.mono(f.pointSize - 2)
            default: break
            }
            var styled = attrs; styled[.font] = f
            if kind == "strike" { styled[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            ts.replaceCharacters(in: whole, with: NSAttributedString(string: inner, attributes: styled))
            tv.didChangeText()
            attrs.removeValue(forKey: .strikethroughStyle)
            tv.typingAttributes = attrs   // what follows is NOT bold/italic/etc.
            tv.setSelectedRange(NSRange(location: whole.location + (inner as NSString).length, length: 0))
            return
        }
    }
}

struct EditorView: NSViewRepresentable {
    @ObservedObject var controller: EditorController

    func makeCoordinator() -> Coordinator { Coordinator(controller) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.scrollerStyle = .overlay
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsets(top: 44, left: 0, bottom: 44, right: 0)
        scroll.borderType = .noBorder
        let tv = TestTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        tv.minSize = NSSize(width: 0, height: 0)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = true
        tv.textContainerInset = NSSize(width: 64, height: 0)
        tv.isRichText = true
        tv.importsGraphics = false
        tv.allowsUndo = true
        tv.drawsBackground = false
        tv.insertionPointColor = NSColor(calibratedRed: 0.33, green: 0.30, blue: 0.95, alpha: 1)
        tv.typingAttributes = Look.bodyAttrs
        tv.font = Look.body
        tv.lockDown()
        tv.delegate = context.coordinator
        scroll.documentView = tv
        controller.textView = tv
        DispatchQueue.main.async { tv.window?.makeFirstResponder(tv) }
        return scroll
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        (nsView.documentView as? TestTextView)?.lockDown()
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        let controller: EditorController
        var lastTyped: String?
        init(_ c: EditorController) { controller = c }

        func textView(_ tv: NSTextView, shouldChangeTextIn range: NSRange, replacementString s: String?) -> Bool {
            lastTyped = nil
            if s == "\n", range.length == 0, EditorRules.handleEnter(tv) { controller.onChange?(); return false }
            if let s, s.utf16.count == 1 { lastTyped = s }
            return true
        }

        func textDidChange(_ n: Notification) {
            guard let tv = n.object as? NSTextView else { return }
            if let t = lastTyped {
                lastTyped = nil
                if t == "\n" { // new paragraph after a heading goes back to body text
                    if let f = tv.typingAttributes[.font] as? NSFont, f.pointSize > Look.baseSize + 1 {
                        var a = tv.typingAttributes; a[.font] = Look.body; tv.typingAttributes = a
                    }
                } else { EditorRules.afterTyping(tv, typed: t) }
            }
            controller.refreshState()
            controller.onChange?()
        }

        func textViewDidChangeSelection(_ n: Notification) { controller.refreshState() }
    }
}
