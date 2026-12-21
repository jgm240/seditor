using System.IO;
using System.IO.Compression;
using System.Text;
using System.Text.RegularExpressions;
using System.Windows;
using System.Windows.Documents;
using System.Windows.Media;
using System.Xml.Linq;

namespace SEditor;

/// <summary>A styled piece of text. C = inline code.</summary>
public record Run(string T, bool B = false, bool I = false, bool U = false, bool S = false, bool C = false);

/// <summary>Type: p, h1, h2, h3, quote, ul, ol.</summary>
public class Blk
{
    public string Type = "p";
    public List<Run> Runs = new();
    public int N = 1;
    public string Plain => string.Concat(Runs.Select(r => r.T));
}

public enum Fmt { Docx, Odt, Rtf, Md, Txt }

public static class Docs
{
    public const double BaseSize = 16;
    static readonly Regex WordRe = new(@"[\p{L}\p{N}]+(?:['’-][\p{L}\p{N}]+)*", RegexOptions.Compiled);
    public static int CountWords(string s) => WordRe.Matches(s).Count;

    public static string Ext(Fmt f) => f.ToString().ToLowerInvariant();
    public static string Label(Fmt f) => f switch
    {
        Fmt.Docx => "Word (.docx)", Fmt.Odt => "OpenDocument (.odt)", Fmt.Rtf => "Rich Text (.rtf)",
        Fmt.Md => "Markdown (.md)", _ => "Plain text (.txt)",
    };
    public static Fmt? FromExt(string ext) => ext.TrimStart('.').ToLowerInvariant() switch
    {
        "docx" => Fmt.Docx, "odt" => Fmt.Odt, "rtf" => Fmt.Rtf, "md" or "markdown" => Fmt.Md, "txt" or "text" => Fmt.Txt, _ => null,
    };

    public static string PlainText(List<Blk> blocks) => string.Join("\n", blocks.Select(b => b.Plain));

    // ------------------------------------------------------------------ FlowDocument <-> blocks
    public static List<Blk> ToBlocks(FlowDocument doc)
    {
        // body size = most common run size, so headings are recognised in foreign documents too
        var sizes = new Dictionary<double, int>();
        void Collect(IEnumerable<System.Windows.Documents.Block> bs)
        {
            foreach (var b in bs)
            {
                if (b is Paragraph p) foreach (var r in AllRuns(p.Inlines)) sizes[Math.Round(r.FontSize)] = sizes.GetValueOrDefault(Math.Round(r.FontSize)) + r.Text.Length;
                else if (b is System.Windows.Documents.List l) foreach (var li in l.ListItems) Collect(li.Blocks);
                else if (b is Section s) Collect(s.Blocks);
            }
        }
        Collect(doc.Blocks);
        double mode = sizes.Count > 0 ? sizes.OrderByDescending(k => k.Value).First().Key : BaseSize;
        if (mode < 1) mode = BaseSize;

        var o = new List<Blk>();
        void Add(System.Windows.Documents.Block b)
        {
            switch (b)
            {
                case Paragraph p: o.Add(FromParagraph(p, "p", mode)); break;
                case System.Windows.Documents.List l:
                    bool ordered = l.MarkerStyle is TextMarkerStyle.Decimal or TextMarkerStyle.LowerLatin or TextMarkerStyle.UpperLatin or TextMarkerStyle.LowerRoman or TextMarkerStyle.UpperRoman;
                    int n = l.StartIndex > 0 ? l.StartIndex : 1;
                    foreach (var li in l.ListItems)
                        foreach (var ib in li.Blocks)
                            if (ib is Paragraph lp) { var bl = FromParagraph(lp, ordered ? "ol" : "ul", mode); bl.N = n++; o.Add(bl); }
                    break;
                case Section s: foreach (var x in s.Blocks) Add(x); break;
            }
        }
        foreach (var b in doc.Blocks) Add(b);
        if (o.Count == 0) o.Add(new Blk());
        return o;
    }

    static IEnumerable<System.Windows.Documents.Run> AllRuns(InlineCollection inlines)
    {
        foreach (var i in inlines)
        {
            if (i is System.Windows.Documents.Run r) yield return r;
            else if (i is Span s) foreach (var x in AllRuns(s.Inlines)) yield return x;
        }
    }

    static Blk FromParagraph(Paragraph p, string kind, double mode)
    {
        var b = new Blk { Type = kind };
        double max = 0;
        void Walk(InlineCollection inlines)
        {
            foreach (var i in inlines)
            {
                if (i is System.Windows.Documents.Run r)
                {
                    if (r.Text.Length == 0) continue;
                    max = Math.Max(max, r.FontSize);
                    bool u = r.TextDecorations.Any(d => d.Location == TextDecorationLocation.Underline);
                    bool s = r.TextDecorations.Any(d => d.Location == TextDecorationLocation.Strikethrough);
                    bool code = r.FontFamily.Source.Contains("Consolas", StringComparison.OrdinalIgnoreCase) || r.FontFamily.Source.Contains("Courier", StringComparison.OrdinalIgnoreCase);
                    b.Runs.Add(new Run(r.Text, r.FontWeight == FontWeights.Bold || r.FontWeight.ToOpenTypeWeight() >= 600, r.FontStyle == FontStyles.Italic, u, s, code));
                }
                else if (i is LineBreak) b.Runs.Add(new Run("\n"));
                else if (i is Span sp) Walk(sp.Inlines);
            }
        }
        Walk(p.Inlines);
        if (kind == "p")
        {
            if (p.Tag is string tag && (tag == "quote" || tag is "h1" or "h2" or "h3")) b.Type = tag;
            else
            {
                double ratio = max / mode;
                if (max > 0 && ratio >= 1.7) b.Type = "h1"; else if (max > 0 && ratio >= 1.4) b.Type = "h2"; else if (max > 0 && ratio >= 1.15) b.Type = "h3";
                else if (p.Margin.Left >= 24 && p.FontStyle == FontStyles.Italic) b.Type = "quote";
            }
            if (b.Type.StartsWith('h')) b.Runs = b.Runs.Select(r => r with { B = false }).ToList();
        }
        b.Runs = Merge(b.Runs);
        return b;
    }

    public static FlowDocument ToFlow(List<Blk> blocks)
    {
        var fd = new FlowDocument { FontFamily = new FontFamily("Georgia"), FontSize = BaseSize, PagePadding = new Thickness(0), LineHeight = 26 };
        System.Windows.Documents.List? cur = null; string? curKind = null;
        foreach (var b in blocks)
        {
            var p = new Paragraph { Margin = new Thickness(0, 0, 0, 8) };
            foreach (var r in b.Runs) p.Inlines.Add(MakeRun(r));
            if (b.Type is "ul" or "ol")
            {
                if (cur == null || curKind != b.Type)
                {
                    cur = new System.Windows.Documents.List { MarkerStyle = b.Type == "ol" ? TextMarkerStyle.Decimal : TextMarkerStyle.Disc, StartIndex = b.Type == "ol" ? Math.Max(1, b.N) : 1, Margin = new Thickness(0, 0, 0, 8) };
                    curKind = b.Type; fd.Blocks.Add(cur);
                }
                p.Margin = new Thickness(0);
                cur.ListItems.Add(new ListItem(p));
                continue;
            }
            cur = null; curKind = null;
            switch (b.Type)
            {
                case "h1": Heading(p, 30, "h1"); break;
                case "h2": Heading(p, 24, "h2"); break;
                case "h3": Heading(p, 19, "h3"); break;
                case "quote": p.Margin = new Thickness(28, 0, 0, 8); p.FontStyle = FontStyles.Italic; p.Tag = "quote"; break;
            }
            fd.Blocks.Add(p);
        }
        if (fd.Blocks.Count == 0) fd.Blocks.Add(new Paragraph());
        return fd;
    }

    static void Heading(Paragraph p, double size, string tag) { p.FontSize = size; p.FontWeight = FontWeights.Bold; p.Tag = tag; p.Margin = new Thickness(0, 6, 0, 6); }

    static System.Windows.Documents.Run MakeRun(Run r)
    {
        var run = new System.Windows.Documents.Run(r.T);
        if (r.B) run.FontWeight = FontWeights.Bold;
        if (r.I) run.FontStyle = FontStyles.Italic;
        var dec = new TextDecorationCollection();
        if (r.U) foreach (var d in TextDecorations.Underline) dec.Add(d);
        if (r.S) foreach (var d in TextDecorations.Strikethrough) dec.Add(d);
        if (dec.Count > 0) run.TextDecorations = dec;
        if (r.C) { run.FontFamily = new FontFamily("Consolas"); run.Background = new SolidColorBrush(Color.FromRgb(0xEE, 0xF0, 0xF4)); }
        return run;
    }

    static List<Run> Merge(List<Run> runs)
    {
        var o = new List<Run>();
        foreach (var r in runs)
        {
            if (o.Count > 0 && o[^1] is var l && l.B == r.B && l.I == r.I && l.U == r.U && l.S == r.S && l.C == r.C) o[^1] = l with { T = l.T + r.T };
            else o.Add(r);
        }
        return o;
    }

    // ------------------------------------------------------------------ HTML (sent to the teacher)
    static string Esc(string s) => s.Replace("&", "&amp;").Replace("<", "&lt;").Replace(">", "&gt;");
    public static string Html(List<Blk> blocks)
    {
        var sb = new StringBuilder(); string? open = null;
        void Close() { if (open != null) { sb.Append($"</{open}>"); open = null; } }
        foreach (var b in blocks)
        {
            var inner = string.Concat(Merge(b.Runs).Select(r =>
            {
                var h = Esc(r.T).Replace("\n", "<br>");
                if (r.C) h = $"<code>{h}</code>"; if (r.S) h = $"<s>{h}</s>"; if (r.U) h = $"<u>{h}</u>";
                if (r.I) h = $"<em>{h}</em>"; if (r.B) h = $"<strong>{h}</strong>";
                return h;
            }));
            if (inner.Length == 0) inner = "<br>";
            if (b.Type is "ul" or "ol")
            {
                if (open != b.Type) { Close(); sb.Append(b.Type == "ol" && b.N > 1 ? $"<ol start=\"{b.N}\">" : $"<{b.Type}>"); open = b.Type; }
                sb.Append($"<li>{inner}</li>");
                continue;
            }
            Close();
            sb.Append(b.Type switch { "quote" => $"<blockquote>{inner}</blockquote>", "p" => $"<p>{inner}</p>", var h => $"<{h}>{inner}</{h}>" });
        }
        Close();
        return sb.ToString();
    }

    // ------------------------------------------------------------------ TXT / Markdown
    public static string ToTxt(List<Blk> bl) => string.Join("\n", bl.Select(b => b.Type switch
    {
        "ul" => "- " + b.Plain, "ol" => b.N + ". " + b.Plain, "quote" => "> " + b.Plain, _ => b.Plain,
    })) + "\n";

    public static List<Blk> FromTxt(string t)
    {
        var lines = t.Replace("\r\n", "\n").Split('\n').ToList();
        if (lines.Count > 1 && lines[^1] == "") lines.RemoveAt(lines.Count - 1);
        return lines.Select(l => new Blk { Runs = l.Length > 0 ? new() { new Run(l) } : new() }).ToList();
    }

    public static string ToMd(List<Blk> bl)
    {
        var lines = new List<string>(); bool prevList = false;
        foreach (var b in bl)
        {
            var t = string.Concat(Merge(b.Runs).Select(r =>
            {
                if (string.IsNullOrWhiteSpace(r.T)) return r.T;
                var core = r.T.Trim().Replace("\n", "  \n");
                var lead = r.T[..(r.T.Length - r.T.TrimStart().Length)];
                if (r.C) core = $"`{core}`"; if (r.S) core = $"~~{core}~~"; if (r.I) core = $"*{core}*"; if (r.B) core = $"**{core}**"; if (r.U) core = $"<u>{core}</u>";
                return lead + core;
            }));
            bool isList = b.Type is "ul" or "ol";
            if (lines.Count > 0 && !(isList && prevList)) lines.Add("");
            prevList = isList;
            lines.Add(b.Type switch
            {
                "h1" => "# " + t, "h2" => "## " + t, "h3" => "### " + t, "quote" => "> " + t, "ul" => "- " + t, "ol" => b.N + ". " + t, _ => t,
            });
        }
        return string.Join("\n", lines) + "\n";
    }

    static readonly (Regex re, Func<Run, Run> f, bool raw)[] MdPats =
    {
        (new Regex(@"`([^`]+)`"), r => r with { C = true }, true),
        (new Regex(@"\*\*(.+?)\*\*"), r => r with { B = true }, false),
        (new Regex(@"__(.+?)__"), r => r with { B = true }, false),
        (new Regex(@"~~(.+?)~~"), r => r with { S = true }, false),
        (new Regex(@"<u>(.+?)</u>", RegexOptions.IgnoreCase), r => r with { U = true }, false),
        (new Regex(@"\*(?!\s)(.+?)\*"), r => r with { I = true }, false),
    };

    static void MdInline(string s, Run st, List<Run> o)
    {
        while (s.Length > 0)
        {
            Match? best = null; int bi = -1;
            for (int i = 0; i < MdPats.Length; i++)
            {
                var m = MdPats[i].re.Match(s);
                if (m.Success && (best == null || m.Index < best.Index)) { best = m; bi = i; }
            }
            if (best == null) { o.Add(st with { T = s }); return; }
            if (best.Index > 0) o.Add(st with { T = s[..best.Index] });
            var inner = best.Groups[1].Value;
            var styled = MdPats[bi].f(st);
            if (MdPats[bi].raw) o.Add(styled with { T = inner }); else MdInline(inner, styled, o);
            s = s[(best.Index + best.Length)..];
        }
    }

    public static List<Blk> FromMd(string md)
    {
        var src = new List<string>();
        foreach (var l in md.Replace("\r\n", "\n").Split('\n'))
        {
            if (src.Count > 0 && src[^1].EndsWith("  ") && l.Trim().Length > 0 && !Regex.IsMatch(l, @"^\s*(#|>|[-*+]\s|\d+[.)]\s)")) src[^1] += "\n" + l;
            else src.Add(l);
        }
        var o = new List<Blk>();
        foreach (var line in src)
        {
            if (line.Trim().Length == 0) continue;
            Match m; var b = new Blk(); string text = line;
            if ((m = Regex.Match(line, @"^(#{1,6})\s+(.*)$")).Success) { b.Type = "h" + Math.Min(3, m.Groups[1].Length); text = m.Groups[2].Value; }
            else if (Regex.IsMatch(line, @"^\s*([-*_])(\s*\1){2,}\s*$")) { continue; }
            else if ((m = Regex.Match(line, @"^\s*[-*+]\s+(.*)$")).Success) { b.Type = "ul"; text = m.Groups[1].Value; }
            else if ((m = Regex.Match(line, @"^\s*(\d+)[.)]\s+(.*)$")).Success) { b.Type = "ol"; b.N = int.Parse(m.Groups[1].Value); text = m.Groups[2].Value; }
            else if ((m = Regex.Match(line, @"^\s*>\s?(.*)$")).Success) { b.Type = "quote"; text = m.Groups[1].Value; }
            var runs = new List<Run>(); MdInline(text.Replace("  \n", "\n"), new Run(""), runs);
            b.Runs = Merge(runs); o.Add(b);
        }
        int n = 0; string? prev = null;
        foreach (var b in o) { if (b.Type == "ol") { n = prev == "ol" ? n + 1 : b.N; b.N = n; } else n = 0; prev = b.Type; }
        return o.Count > 0 ? o : new() { new Blk() };
    }

    // ------------------------------------------------------------------ DOCX
    const string WNs = "http://schemas.openxmlformats.org/wordprocessingml/2006/main";
    const string XmlHead = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n";
    static string X(string s) => s.Replace("&", "&amp;").Replace("<", "&lt;").Replace(">", "&gt;").Replace("\"", "&quot;");

    static void Put(ZipArchive z, string name, string content, bool store = false)
    {
        var e = z.CreateEntry(name, store ? CompressionLevel.NoCompression : CompressionLevel.Optimal);
        using var w = new StreamWriter(e.Open(), new UTF8Encoding(false)); w.Write(content);
    }

    public static byte[] ToDocx(List<Blk> blocks)
    {
        var body = new StringBuilder(); int numId = 100; var ord = new List<int>(); string? prev = null;
        foreach (var b in blocks)
        {
            string style = b.Type switch { "h1" => "Heading1", "h2" => "Heading2", "h3" => "Heading3", "quote" => "Quote", "ul" or "ol" => "ListParagraph", _ => "" };
            string ppr = "";
            if (b.Type == "ul") ppr = "<w:numPr><w:ilvl w:val=\"0\"/><w:numId w:val=\"1\"/></w:numPr>";
            if (b.Type == "ol") { if (prev != "ol") { numId++; ord.Add(numId); } ppr = $"<w:numPr><w:ilvl w:val=\"0\"/><w:numId w:val=\"{numId}\"/></w:numPr>"; }
            body.Append("<w:p><w:pPr>" + (style != "" ? $"<w:pStyle w:val=\"{style}\"/>" : "") + ppr + "</w:pPr>");
            foreach (var r in Merge(b.Runs))
            {
                var pr = "<w:noProof/>";
                if (r.B) pr += "<w:b/>"; if (r.I) pr += "<w:i/>"; if (r.S) pr += "<w:strike/>"; if (r.U) pr += "<w:u w:val=\"single\"/>";
                if (r.C) pr = "<w:rFonts w:ascii=\"Courier New\" w:hAnsi=\"Courier New\" w:cs=\"Courier New\"/>" + pr;
                var parts = string.Concat(Regex.Split(r.T, "(\n|\t)").Select(p => p == "\n" ? "<w:br/>" : p == "\t" ? "<w:tab/>" : p.Length > 0 ? $"<w:t xml:space=\"preserve\">{X(p)}</w:t>" : ""));
                body.Append($"<w:r><w:rPr>{pr}</w:rPr>{parts}</w:r>");
            }
            body.Append("</w:p>");
            prev = b.Type;
        }
        if (body.Length == 0) body.Append("<w:p/>");
        string H(int n, int sz) => $"<w:style w:type=\"paragraph\" w:styleId=\"Heading{n}\"><w:name w:val=\"heading {n}\"/><w:basedOn w:val=\"Normal\"/><w:next w:val=\"Normal\"/><w:qFormat/><w:pPr><w:keepNext/><w:spacing w:before=\"240\" w:after=\"80\"/><w:outlineLvl w:val=\"{n - 1}\"/></w:pPr><w:rPr><w:b/><w:sz w:val=\"{sz}\"/></w:rPr></w:style>";
        var doc = $"{XmlHead}<w:document xmlns:w=\"{WNs}\"><w:body>{body}<w:sectPr><w:pgSz w:w=\"11906\" w:h=\"16838\"/><w:pgMar w:top=\"1440\" w:right=\"1440\" w:bottom=\"1440\" w:left=\"1440\" w:header=\"708\" w:footer=\"708\" w:gutter=\"0\"/></w:sectPr></w:body></w:document>";
        var styles = $"{XmlHead}<w:styles xmlns:w=\"{WNs}\"><w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii=\"Calibri\" w:hAnsi=\"Calibri\" w:cs=\"Calibri\"/><w:sz w:val=\"24\"/><w:lang w:val=\"en-US\"/></w:rPr></w:rPrDefault><w:pPrDefault><w:pPr><w:spacing w:after=\"120\" w:line=\"276\" w:lineRule=\"auto\"/></w:pPr></w:pPrDefault></w:docDefaults><w:style w:type=\"paragraph\" w:default=\"1\" w:styleId=\"Normal\"><w:name w:val=\"Normal\"/><w:qFormat/></w:style>{H(1, 44)}{H(2, 36)}{H(3, 30)}<w:style w:type=\"paragraph\" w:styleId=\"Quote\"><w:name w:val=\"Quote\"/><w:basedOn w:val=\"Normal\"/><w:qFormat/><w:pPr><w:ind w:left=\"720\"/></w:pPr><w:rPr><w:i/></w:rPr></w:style><w:style w:type=\"paragraph\" w:styleId=\"ListParagraph\"><w:name w:val=\"List Paragraph\"/><w:basedOn w:val=\"Normal\"/><w:qFormat/><w:pPr><w:ind w:left=\"720\"/><w:contextualSpacing/></w:pPr></w:style></w:styles>";
        string Abs(int id, string fmt, string text) => $"<w:abstractNum w:abstractNumId=\"{id}\"><w:multiLevelType w:val=\"hybridMultilevel\"/><w:lvl w:ilvl=\"0\"><w:start w:val=\"1\"/><w:numFmt w:val=\"{fmt}\"/><w:lvlText w:val=\"{text}\"/><w:lvlJc w:val=\"left\"/><w:pPr><w:ind w:left=\"720\" w:hanging=\"360\"/></w:pPr></w:lvl></w:abstractNum>";
        var nums = "<w:num w:numId=\"1\"><w:abstractNumId w:val=\"1\"/></w:num>" + string.Concat(ord.Select(id => $"<w:num w:numId=\"{id}\"><w:abstractNumId w:val=\"2\"/><w:lvlOverride w:ilvl=\"0\"><w:startOverride w:val=\"1\"/></w:lvlOverride></w:num>"));
        var numbering = $"{XmlHead}<w:numbering xmlns:w=\"{WNs}\">{Abs(1, "bullet", "•")}{Abs(2, "decimal", "%1.")}{nums}</w:numbering>";
        var settings = $"{XmlHead}<w:settings xmlns:w=\"{WNs}\"><w:hideSpellingErrors/><w:hideGrammaticalErrors/><w:defaultTabStop w:val=\"720\"/></w:settings>";
        using var ms = new MemoryStream();
        using (var z = new ZipArchive(ms, ZipArchiveMode.Create, true))
        {
            Put(z, "[Content_Types].xml", $"{XmlHead}<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/word/document.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml\"/><Override PartName=\"/word/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml\"/><Override PartName=\"/word/numbering.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.numbering+xml\"/><Override PartName=\"/word/settings.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.settings+xml\"/></Types>");
            Put(z, "_rels/.rels", $"{XmlHead}<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"word/document.xml\"/></Relationships>");
            Put(z, "word/_rels/document.xml.rels", $"{XmlHead}<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/><Relationship Id=\"rId2\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/numbering\" Target=\"numbering.xml\"/><Relationship Id=\"rId3\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/settings\" Target=\"settings.xml\"/></Relationships>");
            Put(z, "word/document.xml", doc); Put(z, "word/styles.xml", styles); Put(z, "word/numbering.xml", numbering); Put(z, "word/settings.xml", settings);
        }
        return ms.ToArray();
    }

    static string? Attr(XElement? e, string local) => e?.Attributes().FirstOrDefault(a => a.Name.LocalName == local)?.Value;
    static XElement? Child(XElement e, string local) => e.Elements().FirstOrDefault(c => c.Name.LocalName == local);
    static bool On(XElement? e) => e != null && Attr(e, "val") is not ("0" or "false" or "off");
    static XDocument? ReadXml(ZipArchive z, string name) { var e = z.GetEntry(name); if (e == null) return null; using var s = e.Open(); return XDocument.Load(s); }

    public static List<Blk> FromDocx(byte[] data)
    {
        using var z = new ZipArchive(new MemoryStream(data), ZipArchiveMode.Read);
        var doc = ReadXml(z, "word/document.xml") ?? throw new InvalidDataException("Not a valid .docx file");
        var names = new Dictionary<string, string>();
        var styles = ReadXml(z, "word/styles.xml");
        if (styles != null) foreach (var s in styles.Descendants().Where(d => d.Name.LocalName == "style")) names[Attr(s, "styleId") ?? ""] = (Attr(Child(s, "name"), "val") ?? "").ToLowerInvariant();
        var fmt = new Dictionary<string, string>();
        var nx = ReadXml(z, "word/numbering.xml");
        if (nx != null)
        {
            var abs = nx.Descendants().Where(d => d.Name.LocalName == "abstractNum").ToDictionary(a => Attr(a, "abstractNumId") ?? "", a => { var l = a.Descendants().FirstOrDefault(d => d.Name.LocalName == "lvl"); return Attr(l == null ? null : Child(l, "numFmt"), "val") ?? "bullet"; });
            foreach (var n in nx.Descendants().Where(d => d.Name.LocalName == "num")) fmt[Attr(n, "numId") ?? ""] = abs.GetValueOrDefault(Attr(Child(n, "abstractNumId"), "val") ?? "", "bullet");
        }
        var o = new List<Blk>(); int ordN = 0; string? last = null;
        foreach (var p in doc.Descendants().Where(d => d.Name.LocalName == "p"))
        {
            var ppr = Child(p, "pPr");
            var sid = Attr(ppr == null ? null : Child(ppr, "pStyle"), "val");
            var sname = sid != null ? names.GetValueOrDefault(sid, sid.ToLowerInvariant()) : "";
            var b = new Blk(); Match m;
            if ((m = Regex.Match(sname, @"^heading\s*(\d)")).Success) b.Type = "h" + Math.Min(3, int.Parse(m.Groups[1].Value));
            else if (Regex.IsMatch(sname, "^title|^subtitle")) b.Type = "h1";
            else if (sname.Contains("quote")) b.Type = "quote";
            string? num = null;
            var np = ppr == null ? null : Child(ppr, "numPr");
            if (np != null) { var id = Attr(Child(np, "numId"), "val"); if (id != null && id != "0") num = id; }
            if (num != null)
            {
                var f = fmt.GetValueOrDefault(num, "bullet");
                b.Type = f is "bullet" or "none" ? "ul" : "ol";
                if (b.Type == "ol") { ordN = last == num ? ordN + 1 : 1; b.N = ordN; }
            }
            last = num;
            foreach (var r in p.Descendants().Where(d => d.Name.LocalName == "r"))
            {
                var rpr = Child(r, "rPr");
                bool B = rpr != null && Child(rpr, "b") is { } be && On(be), I = rpr != null && Child(rpr, "i") is { } ie && On(ie);
                bool U = rpr != null && Child(rpr, "u") is { } ue && Attr(ue, "val") != "none", S = rpr != null && Child(rpr, "strike") is { } se && On(se);
                bool C = rpr != null && Child(rpr, "rFonts") is { } fe && Regex.IsMatch(Attr(fe, "ascii") ?? "", "courier|consolas|mono", RegexOptions.IgnoreCase);
                var rs = new Run("", B && !b.Type.StartsWith('h'), I, U, S, C);
                foreach (var c in r.Elements())
                {
                    if (c.Name.LocalName == "t") b.Runs.Add(rs with { T = c.Value });
                    else if (c.Name.LocalName == "tab") b.Runs.Add(rs with { T = "\t" });
                    else if (c.Name.LocalName == "br" && Attr(c, "type") != "page") b.Runs.Add(rs with { T = "\n" });
                }
            }
            b.Runs = Merge(b.Runs); o.Add(b);
        }
        return o.Count > 0 ? o : new() { new Blk() };
    }

    // ------------------------------------------------------------------ ODT
    const string OdtNs = "xmlns:office=\"urn:oasis:names:tc:opendocument:xmlns:office:1.0\" xmlns:style=\"urn:oasis:names:tc:opendocument:xmlns:style:1.0\" xmlns:text=\"urn:oasis:names:tc:opendocument:xmlns:text:1.0\" xmlns:table=\"urn:oasis:names:tc:opendocument:xmlns:table:1.0\" xmlns:fo=\"urn:oasis:names:tc:opendocument:xmlns:xsl-fo-compatible:1.0\" xmlns:svg=\"urn:oasis:names:tc:opendocument:xmlns:svg-compatible:1.0\"";
    static string OdtText(string t) => string.Concat(Regex.Split(t, "(\n|\t| {2,})").Select(p => p == "\n" ? "<text:line-break/>" : p == "\t" ? "<text:tab/>" : Regex.IsMatch(p, "^ {2,}$") ? $"<text:s text:c=\"{p.Length}\"/>" : X(p)));

    public static byte[] ToOdt(List<Blk> blocks)
    {
        var styles = new Dictionary<string, string>();
        string? Span(Run r)
        {
            var key = (r.B ? "b" : "") + (r.I ? "i" : "") + (r.U ? "u" : "") + (r.S ? "s" : "") + (r.C ? "c" : "");
            if (key == "") return null;
            if (!styles.ContainsKey(key)) styles[key] = "T" + (styles.Count + 1);
            return styles[key];
        }
        string Runs(List<Run> rs) => string.Concat(Merge(rs).Select(r => Span(r) is { } sn ? $"<text:span text:style-name=\"{sn}\">{OdtText(r.T)}</text:span>" : OdtText(r.T)));
        var body = new StringBuilder(); string? open = null;
        void Close() { if (open != null) { body.Append("</text:list>"); open = null; } }
        foreach (var b in blocks)
        {
            if (b.Type is "ul" or "ol")
            {
                if (open != b.Type) { Close(); body.Append($"<text:list text:style-name=\"{(b.Type == "ul" ? "LBullet" : "LNumber")}\">"); open = b.Type; }
                body.Append($"<text:list-item><text:p text:style-name=\"Standard\">{Runs(b.Runs)}</text:p></text:list-item>");
                continue;
            }
            Close();
            if (b.Type is "h1" or "h2" or "h3") body.Append($"<text:h text:style-name=\"Heading_20_{b.Type[1]}\" text:outline-level=\"{b.Type[1]}\">{Runs(b.Runs)}</text:h>");
            else if (b.Type == "quote") body.Append($"<text:p text:style-name=\"Quotations\">{Runs(b.Runs)}</text:p>");
            else body.Append($"<text:p text:style-name=\"Standard\">{Runs(b.Runs)}</text:p>");
        }
        Close();
        var spanDefs = string.Concat(styles.Select(kv =>
        {
            var a = "";
            if (kv.Key.Contains('b')) a += " fo:font-weight=\"bold\"";
            if (kv.Key.Contains('i')) a += " fo:font-style=\"italic\"";
            if (kv.Key.Contains('u')) a += " style:text-underline-style=\"solid\" style:text-underline-width=\"auto\" style:text-underline-color=\"font-color\"";
            if (kv.Key.Contains('s')) a += " style:text-line-through-style=\"solid\"";
            if (kv.Key.Contains('c')) a += " style:font-name=\"Courier New\"";
            return $"<style:style style:name=\"{kv.Value}\" style:family=\"text\"><style:text-properties{a}/></style:style>";
        }));
        string L(string kind, string inner) => $"<text:list-style style:name=\"{kind}\">{inner}</text:list-style>";
        const string lp = "<style:list-level-properties text:list-level-position-and-space-mode=\"label-alignment\"><style:list-level-label-alignment text:label-followed-by=\"listtab\" text:list-tab-stop-position=\"1.27cm\" fo:text-indent=\"-0.635cm\" fo:margin-left=\"1.27cm\"/></style:list-level-properties>";
        var listStyles = L("LBullet", $"<text:list-level-style-bullet text:level=\"1\" text:bullet-char=\"•\">{lp}</text:list-level-style-bullet>") + L("LNumber", $"<text:list-level-style-number text:level=\"1\" style:num-suffix=\".\" style:num-format=\"1\">{lp}</text:list-level-style-number>");
        var content = $"{XmlHead}<office:document-content {OdtNs} office:version=\"1.2\"><office:automatic-styles>{spanDefs}{listStyles}</office:automatic-styles><office:body><office:text>{(body.Length > 0 ? body.ToString() : "<text:p text:style-name=\"Standard\"/>")}</office:text></office:body></office:document-content>";
        string Hs(int n, int sz) => $"<style:style style:name=\"Heading_20_{n}\" style:display-name=\"Heading {n}\" style:family=\"paragraph\" style:parent-style-name=\"Standard\" style:next-style-name=\"Standard\" style:default-outline-level=\"{n}\"><style:paragraph-properties fo:margin-top=\"0.4cm\" fo:margin-bottom=\"0.15cm\" fo:keep-with-next=\"always\"/><style:text-properties fo:font-size=\"{sz}pt\" fo:font-weight=\"bold\"/></style:style>";
        var stylesXml = $"{XmlHead}<office:document-styles {OdtNs} office:version=\"1.2\"><office:styles><style:default-style style:family=\"paragraph\"><style:text-properties style:font-name=\"Calibri\" fo:font-size=\"12pt\" fo:language=\"en\" fo:country=\"US\" fo:hyphenate=\"false\" fo:no-hyphenation=\"true\"/></style:default-style><style:style style:name=\"Standard\" style:family=\"paragraph\" style:class=\"text\"><style:paragraph-properties fo:margin-bottom=\"0.21cm\"/></style:style>{Hs(1, 22)}{Hs(2, 18)}{Hs(3, 15)}<style:style style:name=\"Quotations\" style:family=\"paragraph\" style:parent-style-name=\"Standard\"><style:paragraph-properties fo:margin-left=\"1.27cm\"/><style:text-properties fo:font-style=\"italic\"/></style:style></office:styles><office:automatic-styles><style:page-layout style:name=\"pm1\"><style:page-layout-properties fo:page-width=\"21cm\" fo:page-height=\"29.7cm\" fo:margin-top=\"2.5cm\" fo:margin-bottom=\"2.5cm\" fo:margin-left=\"2.5cm\" fo:margin-right=\"2.5cm\"/></style:page-layout></office:automatic-styles><office:master-styles><style:master-page style:name=\"Standard\" style:page-layout-name=\"pm1\"/></office:master-styles></office:document-styles>";
        var manifest = $"{XmlHead}<manifest:manifest xmlns:manifest=\"urn:oasis:names:tc:opendocument:xmlns:manifest:1.0\" manifest:version=\"1.2\"><manifest:file-entry manifest:full-path=\"/\" manifest:version=\"1.2\" manifest:media-type=\"application/vnd.oasis.opendocument.text\"/><manifest:file-entry manifest:full-path=\"content.xml\" manifest:media-type=\"text/xml\"/><manifest:file-entry manifest:full-path=\"styles.xml\" manifest:media-type=\"text/xml\"/></manifest:manifest>";
        using var ms = new MemoryStream();
        using (var z = new ZipArchive(ms, ZipArchiveMode.Create, true))
        {
            Put(z, "mimetype", "application/vnd.oasis.opendocument.text", store: true);   // must be first and uncompressed
            Put(z, "META-INF/manifest.xml", manifest); Put(z, "content.xml", content); Put(z, "styles.xml", stylesXml);
        }
        return ms.ToArray();
    }

    public static List<Blk> FromOdt(byte[] data)
    {
        using var z = new ZipArchive(new MemoryStream(data), ZipArchiveMode.Read);
        var cx = ReadXml(z, "content.xml") ?? throw new InvalidDataException("Not a valid .odt file");
        var sx = ReadXml(z, "styles.xml");
        var span = new Dictionary<string, Run>(); var para = new Dictionary<string, Run>(); var parent = new Dictionary<string, string>(); var listKind = new Dictionary<string, string>();
        void Read(XDocument? x)
        {
            if (x == null) return;
            foreach (var s in x.Descendants().Where(d => d.Name.LocalName == "style"))
            {
                var name = Attr(s, "name") ?? ""; var fam = Attr(s, "family");
                var tp = s.Elements().FirstOrDefault(e => e.Name.LocalName == "text-properties");
                var r = new Run("");
                if (tp != null)
                {
                    var fw = Attr(tp, "font-weight") ?? ""; r = r with { B = fw == "bold" || Regex.IsMatch(fw, "^[6-9]00$"), I = Attr(tp, "font-style") == "italic" };
                    var us = Attr(tp, "text-underline-style"); var ls = Attr(tp, "text-line-through-style");
                    r = r with { U = us != null && us != "none", S = ls != null && ls != "none", C = Regex.IsMatch((Attr(tp, "font-name") ?? "") + (Attr(tp, "font-family") ?? ""), "courier|mono|consolas", RegexOptions.IgnoreCase) };
                }
                if (fam == "text") span[name] = r;
                if (fam == "paragraph") { para[name] = r; parent[name] = Attr(s, "parent-style-name") ?? ""; }
            }
            foreach (var l in x.Descendants().Where(d => d.Name.LocalName == "list-style"))
            {
                var first = l.Elements().FirstOrDefault();
                listKind[Attr(l, "name") ?? ""] = first != null && first.Name.LocalName.Contains("number") ? "ol" : "ul";
            }
        }
        Read(sx); Read(cx);
        bool IsQuote(string? n) { int g = 0; while (!string.IsNullOrEmpty(n) && g++ < 6) { if (n.StartsWith("Quot", StringComparison.OrdinalIgnoreCase)) return true; n = parent.GetValueOrDefault(n); } return false; }

        var o = new List<Blk>(); var counters = new Dictionary<XElement, int>();
        void Inline(XElement el, Run st, List<Run> outp)
        {
            foreach (var n in el.Nodes())
            {
                if (n is XText t) { if (t.Value.Length > 0) outp.Add(st with { T = t.Value }); continue; }
                if (n is not XElement e) continue;
                switch (e.Name.LocalName)
                {
                    case "span": { var sp = span.GetValueOrDefault(Attr(e, "style-name") ?? ""); Inline(e, sp == null ? st : st with { B = st.B || sp.B, I = st.I || sp.I, U = st.U || sp.U, S = st.S || sp.S, C = st.C || sp.C }, outp); break; }
                    case "s": outp.Add(st with { T = new string(' ', int.TryParse(Attr(e, "c"), out var c) ? c : 1) }); break;
                    case "tab": outp.Add(st with { T = "\t" }); break;
                    case "line-break": outp.Add(st with { T = "\n" }); break;
                    case "note": case "soft-page-break": case "bookmark": break;
                    default: Inline(e, st, outp); break;
                }
            }
        }
        void Walk(XElement el, (string kind, XElement el)? list)
        {
            foreach (var n in el.Elements())
            {
                var tag = n.Name.LocalName;
                if (tag is "h" or "p")
                {
                    var pname = Attr(n, "style-name") ?? "";
                    var runs = new List<Run>(); Inline(n, para.GetValueOrDefault(pname) is { } pr ? pr with { T = "" } : new Run(""), runs);
                    var b = new Blk();
                    if (tag == "h") b.Type = "h" + Math.Min(3, int.TryParse(Attr(n, "outline-level"), out var lv) ? lv : 1);
                    else if (list != null) { b.Type = list.Value.kind; if (b.Type == "ol") { counters[list.Value.el] = counters.GetValueOrDefault(list.Value.el) + 1; b.N = counters[list.Value.el]; } }
                    else if (IsQuote(pname)) b.Type = "quote";
                    if (b.Type.StartsWith('h')) runs = runs.Select(r => r with { B = false }).ToList();
                    if (b.Type == "quote") runs = runs.Select(r => r with { I = false }).ToList();
                    b.Runs = Merge(runs); o.Add(b);
                }
                else if (tag == "list")
                {
                    var kind = listKind.GetValueOrDefault(Attr(n, "style-name") ?? "", list?.kind ?? "ul");
                    Walk(n, (kind, n));
                }
                else Walk(n, list);
            }
        }
        var text = cx.Descendants().First(d => d.Name.LocalName == "text" && d.Parent?.Name.LocalName == "body");
        Walk(text, null);
        return o.Count > 0 ? o : new() { new Blk() };
    }

    // ------------------------------------------------------------------ top-level export / import
    public static byte[] Export(FlowDocument doc, Fmt f)
    {
        switch (f)
        {
            case Fmt.Rtf:
                using (var ms = new MemoryStream()) { new TextRange(doc.ContentStart, doc.ContentEnd).Save(ms, DataFormats.Rtf); return ms.ToArray(); }
            case Fmt.Docx: return ToDocx(ToBlocks(doc));
            case Fmt.Odt: return ToOdt(ToBlocks(doc));
            case Fmt.Md: return new UTF8Encoding(false).GetBytes(ToMd(ToBlocks(doc)));
            default: return new UTF8Encoding(false).GetBytes(ToTxt(ToBlocks(doc)));
        }
    }

    public static List<Blk> Import(byte[] data, Fmt f)
    {
        switch (f)
        {
            case Fmt.Docx: return FromDocx(data);
            case Fmt.Odt: return FromOdt(data);
            case Fmt.Md: return FromMd(Encoding.UTF8.GetString(data));
            case Fmt.Txt: return FromTxt(Encoding.UTF8.GetString(data));
            default:
            {
                var fd = new FlowDocument();
                using (var ms = new MemoryStream(data)) new TextRange(fd.ContentStart, fd.ContentEnd).Load(ms, DataFormats.Rtf);
                return ToBlocks(fd);
            }
        }
    }
}
