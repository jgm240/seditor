using System.Text.RegularExpressions;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Media;

namespace SEditor;

/// <summary>Markdown-as-you-type for the RichTextBox. No spelling or text "help" of any kind.</summary>
public static class Rules
{
    static readonly (Regex re, string kind)[] Inline =
    {
        (new Regex(@"\*\*([^*\s](?:[^*]*[^*\s])?)\*\*$"), "bold"),
        (new Regex(@"(?<![\w])__([^_\s](?:[^_]*[^_\s])?)__$"), "bold"),
        (new Regex(@"~~([^~\s](?:[^~]*[^~\s])?)~~$"), "strike"),
        (new Regex(@"(?<![*\w])\*([^*\s](?:[^*]*[^*\s])?)\*$"), "italic"),
        (new Regex(@"(?<![_\w])_([^_\s](?:[^_]*[^_\s])?)_$"), "italic"),
        (new Regex(@"`([^`]+)`$"), "code"),
    };

    public static TextPointer? PointerAt(TextPointer start, int offset)
    {
        var pos = start; int remaining = offset;
        while (pos != null)
        {
            if (pos.GetPointerContext(LogicalDirection.Forward) == TextPointerContext.Text)
            {
                int len = pos.GetTextRunLength(LogicalDirection.Forward);
                if (remaining <= len) return pos.GetPositionAtOffset(remaining);
                remaining -= len;
                pos = pos.GetPositionAtOffset(len);
            }
            else pos = pos.GetNextContextPosition(LogicalDirection.Forward);
        }
        return null;
    }

    public static void MakeHeading(Paragraph p, int level)
    {
        if (level == 0) { p.ClearValue(TextElement.FontSizeProperty); p.ClearValue(TextElement.FontWeightProperty); p.Tag = null; p.Margin = new Thickness(0, 0, 0, 8); return; }
        p.FontSize = level switch { 1 => 30, 2 => 24, _ => 19 }; p.FontWeight = FontWeights.Bold; p.Tag = "h" + level; p.Margin = new Thickness(0, 6, 0, 6);
    }

    public static void MakeQuote(Paragraph p, bool on)
    {
        if (on) { p.Margin = new Thickness(28, 0, 0, 8); p.FontStyle = FontStyles.Italic; p.Tag = "quote"; }
        else { p.Margin = new Thickness(0, 0, 0, 8); p.ClearValue(TextElement.FontStyleProperty); p.Tag = null; }
    }

    /// <summary>Called right after a character was typed.</summary>
    public static void After(RichTextBox rtb, string typed)
    {
        var caret = rtb.CaretPosition; var p = caret.Paragraph;
        if (p == null || caret.Parent is not (System.Windows.Documents.Run or Paragraph or Span)) return;
        var before = new TextRange(p.ContentStart, caret).Text;

        if (typed == " ")
        {
            var m = Regex.Match(before, @"^(#{1,3}|[-*+]|\d{1,3}\.|>) $");
            if (!m.Success || p.Parent is ListItem) return;
            var marker = m.Groups[1].Value;
            new TextRange(p.ContentStart, caret).Text = "";
            rtb.CaretPosition = p.ContentStart;
            if (marker[0] == '#') MakeHeading(p, marker.Length);
            else if (marker == ">") MakeQuote(p, true);
            else if (char.IsDigit(marker[0])) EditingCommands.ToggleNumbering.Execute(null, rtb);
            else EditingCommands.ToggleBullets.Execute(null, rtb);
            return;
        }
        if (typed.Length != 1 || "*_~`".IndexOf(typed[0]) < 0) return;
        if (caret.Parent is System.Windows.Documents.Run { FontFamily.Source: var ff } && ff.Contains("Consolas")) return;

        foreach (var (re, kind) in Inline)
        {
            var m = re.Match(before);
            if (!m.Success) continue;
            var start = PointerAt(p.ContentStart, m.Index);
            if (start == null) return;
            var range = new TextRange(start, caret) { Text = m.Groups[1].Value };
            switch (kind)
            {
                case "bold": range.ApplyPropertyValue(TextElement.FontWeightProperty, FontWeights.Bold); break;
                case "italic": range.ApplyPropertyValue(TextElement.FontStyleProperty, FontStyles.Italic); break;
                case "strike": range.ApplyPropertyValue(Inline_TextDecorations, TextDecorations.Strikethrough); break;
                case "code":
                    range.ApplyPropertyValue(TextElement.FontFamilyProperty, new FontFamily("Consolas"));
                    range.ApplyPropertyValue(TextElement.BackgroundProperty, new SolidColorBrush(Color.FromRgb(0xEE, 0xF0, 0xF4)));
                    break;
            }
            rtb.CaretPosition = range.End;
            // what is typed next must NOT carry the formatting
            var sel = rtb.Selection;
            switch (kind)
            {
                case "bold": sel.ApplyPropertyValue(TextElement.FontWeightProperty, FontWeights.Normal); break;
                case "italic": sel.ApplyPropertyValue(TextElement.FontStyleProperty, FontStyles.Normal); break;
                case "strike": sel.ApplyPropertyValue(Inline_TextDecorations, new TextDecorationCollection()); break;
                case "code":
                    sel.ApplyPropertyValue(TextElement.FontFamilyProperty, rtb.FontFamily);
                    sel.ApplyPropertyValue(TextElement.BackgroundProperty, Brushes.Transparent); break;
            }
            return;
        }
    }

    static readonly DependencyProperty Inline_TextDecorations = Inline_TD();
    static DependencyProperty Inline_TD() => System.Windows.Documents.Inline.TextDecorationsProperty;
}
