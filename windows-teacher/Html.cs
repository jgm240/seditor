using System.Net;
using System.Text.RegularExpressions;
using System.Windows;
using System.Windows.Documents;
using System.Windows.Media;

namespace SEditorTeacher;

/// <summary>Student HTML is untrusted: only a fixed set of bare tags is understood; attributes, scripts, images, links are ignored.</summary>
public static class Html
{
    static readonly Regex Tag = new(@"<(/?)([a-zA-Z][a-zA-Z0-9]*)[^>]*>", RegexOptions.Compiled);
    static readonly Regex Dead = new(@"<(script|style|iframe|object|embed|template)[\s\S]*?</\1>", RegexOptions.Compiled | RegexOptions.IgnoreCase);

    public static FlowDocument ToFlow(string html)
    {
        var fd = new FlowDocument { FontFamily = new FontFamily("Georgia"), FontSize = 16, PagePadding = new Thickness(40, 30, 40, 30), LineHeight = 26, Background = Brushes.White, Foreground = Brushes.Black };
        html = Dead.Replace(html, "");
        Paragraph? p = null; System.Windows.Documents.List? list = null; bool ordered = false;
        int b = 0, i = 0, u = 0, s = 0, code = 0, quote = 0;
        string? heading = null;

        void NewPara()
        {
            p = new Paragraph { Margin = new Thickness(0, 0, 0, 8) };
            if (heading != null) { p.FontSize = heading == "h1" ? 30 : heading == "h2" ? 24 : 19; p.FontWeight = FontWeights.Bold; }
            if (quote > 0) { p.Margin = new Thickness(28, 0, 0, 8); p.FontStyle = FontStyles.Italic; }
            if (list != null) { list.ListItems.Add(new ListItem(p)); p.Margin = new Thickness(0); } else fd.Blocks.Add(p);
        }
        void Text(string t)
        {
            if (t.Length == 0) return;
            t = WebUtility.HtmlDecode(t).Replace("\u200b", "");
            if (p == null) NewPara();
            var r = new System.Windows.Documents.Run(t);
            if (b > 0) r.FontWeight = FontWeights.Bold; if (i > 0) r.FontStyle = FontStyles.Italic;
            var dec = new TextDecorationCollection();
            if (u > 0) foreach (var d in TextDecorations.Underline) dec.Add(d);
            if (s > 0) foreach (var d in TextDecorations.Strikethrough) dec.Add(d);
            if (dec.Count > 0) r.TextDecorations = dec;
            if (code > 0) { r.FontFamily = new FontFamily("Consolas"); r.Background = new SolidColorBrush(Color.FromRgb(0xEE, 0xF0, 0xF4)); }
            p!.Inlines.Add(r);
        }

        int last = 0;
        foreach (Match m in Tag.Matches(html))
        {
            Text(html[last..m.Index]); last = m.Index + m.Length;
            bool close = m.Groups[1].Length > 0; var name = m.Groups[2].Value.ToLowerInvariant();
            int d = close ? -1 : 1;
            switch (name)
            {
                case "strong": case "b": b = Math.Max(0, b + d); break;
                case "em": case "i": i = Math.Max(0, i + d); break;
                case "u": u = Math.Max(0, u + d); break;
                case "s": case "strike": case "del": s = Math.Max(0, s + d); break;
                case "code": code = Math.Max(0, code + d); break;
                case "br": if (!close) { if (p == null) NewPara(); p!.Inlines.Add(new LineBreak()); } break;
                case "p": case "div": case "h1": case "h2": case "h3": case "blockquote":
                    if (name.StartsWith('h')) heading = close ? null : name;
                    if (name == "blockquote") quote = Math.Max(0, quote + d);
                    p = null; if (!close && list == null && name != "blockquote") NewPara();
                    break;
                case "ul": case "ol":
                    p = null;
                    if (!close) { ordered = name == "ol"; list = new System.Windows.Documents.List { MarkerStyle = ordered ? TextMarkerStyle.Decimal : TextMarkerStyle.Disc, Margin = new Thickness(0, 0, 0, 8) }; fd.Blocks.Add(list); }
                    else list = null;
                    break;
                case "li": p = null; if (!close && list != null) NewPara(); break;
                case "hr": p = null; fd.Blocks.Add(new Paragraph(new System.Windows.Documents.Run("────────────")) { Foreground = Brushes.Gray }); break;
            }
        }
        Text(html[last..]);
        if (fd.Blocks.Count == 0) fd.Blocks.Add(new Paragraph());
        return fd;
    }
}
