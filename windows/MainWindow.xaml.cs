using System.IO;
using System.Net.WebSockets;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Threading;
using Microsoft.Win32;

namespace SEditor;

public partial class MainWindow : Window
{
    record Question(string Id, string Text);
    enum QState { Open, Skipped, Done }

    // ---- connection / session
    ClientWebSocket? ws;
    int generation;
    readonly SemaphoreSlim sendLock = new(1, 1);
    string studentId = "", code = "", name = "";
    bool joined, online, hasJoinedOnce, allowOpen = true, watching;
    int minWords;
    bool locked;
    Kiosk kiosk = null!;
    CancellationTokenSource? failsafe;

    // ---- questions
    List<Question> questions = new();
    readonly Dictionary<string, List<Blk>> answers = new();
    readonly HashSet<string> skipped = new();
    string? cur;
    bool loading;

    readonly DispatcherTimer sendTimer = new() { Interval = TimeSpan.FromMilliseconds(120) };
    readonly DispatcherTimer toastTimer = new() { Interval = TimeSpan.FromSeconds(3.2) };
    static readonly string SettingsPath = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "SEditor", "settings.json");

    public MainWindow()
    {
        InitializeComponent();
        kiosk = new Kiosk(this) { OnAway = away => _ = Send(new JsonObject { ["t"] = "focus", ["away"] = away }) };
        LoadSettings();
        foreach (var f in Enum.GetValues<Fmt>()) FormatBox.Items.Add(new ComboBoxItem { Content = Docs.Label(f), Tag = f });
        FormatBox.SelectedIndex = 0;

        // --- no help of any kind in the editor
        SpellCheck.SetIsEnabled(Editor, false);
        Editor.IsDocumentEnabled = false;
        Editor.Document = Docs.ToFlow(new List<Blk> { new() });
        DataObject.AddPastingHandler(Editor, OnPaste);                 // plain text only
        Editor.PreviewTextInput += (_, e) => { var t = e.Text; Dispatcher.BeginInvoke(() => Rules.After(Editor, t), DispatcherPriority.Background); };
        Editor.PreviewKeyDown += OnEditorKey;
        Editor.TextChanged += (_, _) => OnChanged();
        Editor.SelectionChanged += (_, _) => { };

        sendTimer.Tick += (_, _) => { sendTimer.Stop(); PushNow(); };
        toastTimer.Tick += (_, _) => { toastTimer.Stop(); Toast.Visibility = Visibility.Collapsed; };

        JoinBtn.Click += (_, _) => Join();
        SubmitBtn.Click += (_, _) =>
        {
            if (MessageBox.Show(this, "You can keep editing afterwards, but your teacher will be told you are finished.", "Submit your work?", MessageBoxButton.OKCancel, MessageBoxImage.Question) != MessageBoxResult.OK) return;
            PushNow(); _ = Send(new JsonObject { ["t"] = "submit" });
        };
        BoldBtn.Click += (_, _) => EditingCommands.ToggleBold.Execute(null, Editor);
        ItalicBtn.Click += (_, _) => EditingCommands.ToggleItalic.Execute(null, Editor);
        UnderBtn.Click += (_, _) => EditingCommands.ToggleUnderline.Execute(null, Editor);
        StrikeBtn.Click += (_, _) => ToggleStrike();
        H1Btn.Click += (_, _) => SetHeading(1); H2Btn.Click += (_, _) => SetHeading(2); H3Btn.Click += (_, _) => SetHeading(3);
        NormalBtn.Click += (_, _) => { SetHeading(0); if (Editor.CaretPosition.Paragraph is { } p) Rules.MakeQuote(p, false); Editor.Focus(); };
        BulletBtn.Click += (_, _) => { EditingCommands.ToggleBullets.Execute(null, Editor); Editor.Focus(); };
        NumberBtn.Click += (_, _) => { EditingCommands.ToggleNumbering.Execute(null, Editor); Editor.Focus(); };
        QuoteBtn.Click += (_, _) => { if (Editor.CaretPosition.Paragraph is { } p) Rules.MakeQuote(p, !(p.Tag is "quote")); Editor.Focus(); };
        PartBox.Click += (_, _) => { _ = Send(new JsonObject { ["t"] = "participate", ["on"] = PartBox.IsChecked == true }); ShowToast(PartBox.IsChecked == true ? "You will appear on the leaderboard" : "You will not appear on the leaderboard"); };
        GradeClose.Click += (_, _) => GradeOverlay.Visibility = Visibility.Collapsed;
        LbClose.Click += (_, _) => LbOverlay.Visibility = Visibility.Collapsed;
        OpenBtn.Click += (_, _) => OpenFile();
        SaveBtn.Click += (_, _) => SaveFile();
        SkipBtn.Click += (_, _) => SkipCurrent();
        NextBtn.Click += (_, _) => { var n = NextPending(); if (n != null) SwitchTo(n.Id); else ShowToast("That was the last open question"); };
        CommandBindings.Add(new CommandBinding(ApplicationCommands.Save, (_, _) => { if (joined) SaveFile(); }));
        InputBindings.Add(new KeyBinding(ApplicationCommands.Save, Key.S, ModifierKeys.Control));
        Closing += (_, e) =>
        {
            if (locked) { e.Cancel = true; return; }                  // no closing while the teacher has the test locked
            kiosk.Disengage();
            if (joined && !IsEmpty() && MessageBox.Show(this, "Your teacher keeps a copy of your work, but you will leave the test.", "Close SEditor?", MessageBoxButton.OKCancel, MessageBoxImage.Warning) != MessageBoxResult.OK) e.Cancel = true;
        };
        UpdateUi();
    }

    // ============================================================ settings
    void LoadSettings()
    {
        try
        {
            if (File.Exists(SettingsPath) && JsonNode.Parse(File.ReadAllText(SettingsPath)) is JsonObject o)
            {
                ServerBox.Text = (string?)o["server"] ?? ""; NameBox.Text = (string?)o["name"] ?? ""; studentId = (string?)o["id"] ?? "";
            }
        }
        catch { /* first run */ }
    }
    void SaveSettings()
    {
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(SettingsPath)!);
            File.WriteAllText(SettingsPath, new JsonObject { ["server"] = ServerBox.Text.Trim(), ["name"] = NameBox.Text.Trim(), ["id"] = studentId }.ToJsonString());
        }
        catch { }
    }

    // ============================================================ networking
    async void Join()
    {
        JoinError.Text = "";
        if (ServerBox.Text.Trim().Length == 0) { JoinError.Text = "Enter the server address your teacher gave you."; return; }
        if (CodeBox.Text.Trim().Length == 0) { JoinError.Text = "Enter the join code."; return; }
        if (NameBox.Text.Trim().Length == 0) { JoinError.Text = "Enter your name."; return; }
        code = CodeBox.Text.Trim().ToUpperInvariant(); name = NameBox.Text.Trim();
        SaveSettings();
        JoinBtn.IsEnabled = false; JoinBtn.Content = "Connecting…";
        await Connect();
        if (!joined) { JoinBtn.IsEnabled = true; JoinBtn.Content = "Join test"; }
    }

    async Task Connect()
    {
        var gen = ++generation;
        try { ws?.Abort(); } catch { }
        var host = ServerBox.Text.Trim();
        foreach (var pre in new[] { "http://", "https://", "ws://", "wss://" }) if (host.StartsWith(pre, StringComparison.OrdinalIgnoreCase)) host = host[pre.Length..];
        host = host.TrimEnd('/');
        var sock = new ClientWebSocket(); ws = sock;
        try
        {
            await sock.ConnectAsync(new Uri($"ws://{host}/ws?role=student"), CancellationToken.None);
        }
        catch
        {
            if (gen != generation) return;
            if (joined) { online = false; UpdateUi(); _ = Task.Delay(1500).ContinueWith(_ => Dispatcher.Invoke(async () => { if (joined && gen == generation) await Connect(); })); }
            else JoinError.Text = "Cannot reach the server. Check the address and your Wi-Fi.";
            return;
        }
        await Send(new JsonObject { ["t"] = "join", ["code"] = code, ["name"] = name, ["id"] = studentId });
        _ = ReceiveLoop(sock, gen);
    }

    async Task ReceiveLoop(ClientWebSocket sock, int gen)
    {
        var buf = new byte[64 * 1024];
        try
        {
            while (sock.State == WebSocketState.Open)
            {
                using var ms = new MemoryStream(); WebSocketReceiveResult r;
                do { r = await sock.ReceiveAsync(buf, CancellationToken.None); ms.Write(buf, 0, r.Count); } while (!r.EndOfMessage);
                if (r.MessageType == WebSocketMessageType.Close) break;
                if (JsonNode.Parse(Encoding.UTF8.GetString(ms.ToArray())) is JsonObject o && gen == generation) Handle(o);
            }
        }
        catch { }
        if (gen != generation) return;
        online = false; UpdateUi();
        if (locked)   // failsafe: never trap a student if the teacher's computer disappears
        {
            failsafe?.Cancel(); var cts = failsafe = new CancellationTokenSource();
            _ = Task.Delay(TimeSpan.FromMinutes(2), cts.Token).ContinueWith(t => { if (!t.IsCanceled) Dispatcher.Invoke(() => { if (!online && locked) { SetLocked(false, false); ShowToast("Connection to your teacher was lost for 2 minutes – the lock was released"); } }); });
        }
        if (joined) { await Task.Delay(1500); if (joined && gen == generation) await Connect(); }
    }

    async Task Send(JsonObject o)
    {
        var sock = ws; if (sock == null || sock.State != WebSocketState.Open) return;
        var bytes = Encoding.UTF8.GetBytes(o.ToJsonString());
        await sendLock.WaitAsync();
        try { await sock.SendAsync(bytes, WebSocketMessageType.Text, true, CancellationToken.None); } catch { } finally { sendLock.Release(); }
    }

    void Handle(JsonObject m)
    {
        switch ((string?)m["t"])
        {
            case "joinError":
                joined = false; generation++; try { ws?.Abort(); } catch { }
                JoinError.Text = (string?)m["msg"] ?? "Could not join."; JoinBtn.IsEnabled = true; JoinBtn.Content = "Join test";
                EditorPanel.Visibility = Visibility.Collapsed; JoinPanel.Visibility = Visibility.Visible;
                break;
            case "joined":
                studentId = (string?)m["id"] ?? studentId; SaveSettings();
                minWords = (int?)m["min"] ?? 0; allowOpen = (bool?)m["allowOpen"] ?? true;
                PartBox.IsChecked = (bool?)m["participate"] ?? false;
                failsafe?.Cancel(); SetLocked((bool?)m["locked"] ?? false, false);
                online = true; joined = true;
                JoinPanel.Visibility = Visibility.Collapsed; EditorPanel.Visibility = Visibility.Visible;
                WhoText.Text = name;
                SetWatching((bool?)m["watching"] ?? false);
                SubmittedText.Visibility = (bool?)m["submitted"] == true ? Visibility.Visible : Visibility.Collapsed;
                if (m["questions"] is JsonArray qa && qa.Count > 0)
                {
                    if (!hasJoinedOnce) ApplyQuestions(qa, m["answers"] as JsonObject);
                }
                else if (!hasJoinedOnce && (string?)m["html"] is { Length: > 0 } html) { /* server copy is only a fallback after a crash */ RestoreHtml(html); }
                hasJoinedOnce = true;
                UpdateUi(); PushNow(); Editor.Focus();
                break;
            case "min": minWords = (int?)m["min"] ?? 0; UpdateUi(); ShowToast(minWords > 0 ? $"Minimum is now {minWords} words" : "No minimum word count"); break;
            case "lock": SetLocked((bool?)m["on"] ?? false, true); break;
            case "grade": ShowGrade(m); break;
            case "leaderboard": ShowLeaderboard(m); break;
            case "watching": SetWatching((bool?)m["on"] ?? false); break;
            case "allowOpen": allowOpen = (bool?)m["on"] ?? true; UpdateUi(); ShowToast(allowOpen ? "Opening files is now allowed" : "Opening files is now disabled"); break;
            case "questions":
                ApplyQuestions(m["questions"] as JsonArray ?? new JsonArray(), null);
                ShowToast(questions.Count == 0 ? "Questions removed" : "Your teacher updated the questions"); break;
            case "submitted": SubmittedText.Visibility = Visibility.Visible; ShowToast("Submitted ✓"); break;
            case "submitError": ShowToast((string?)m["msg"] ?? "Cannot submit yet"); break;
            case "kicked":
                joined = false; generation++; try { ws?.Abort(); } catch { }
                MessageBox.Show(this, "Your teacher removed you from the session.", "SEditor"); Close(); break;
        }
    }

    void SetLocked(bool on, bool announce)
    {
        locked = on; LockBanner.Visibility = on ? Visibility.Visible : Visibility.Collapsed;
        if (on) kiosk.Engage(); else kiosk.Disengage();
        if (announce) ShowToast(on ? "🔒 Your teacher locked the test" : "🔓 Test unlocked");
    }

    void ShowGrade(JsonObject m)
    {
        double pts = (double?)m["points"] ?? 0, max = (double?)m["max"] ?? 0; int errors = (int?)m["errors"] ?? 0;
        GradeBig.Text = (string?)m["grade"] ?? ""; GradePts.Text = $"{pts:0.#} / {max:0.#} points";
        var words = (m["misspelled"] as JsonArray)?.Select(n => (string?)n?["word"] ?? "") ?? Enumerable.Empty<string>();
        GradeInfo.Text = (bool?)m["manual"] == true ? "Adjusted by your teacher." : errors == 0 ? "No spelling mistakes found." : $"{errors} spelling mistake{(errors == 1 ? "" : "s")}: {string.Join(", ", words)}";
        GradeOverlay.Visibility = Visibility.Visible;
    }

    void ShowLeaderboard(JsonObject m)
    {
        GradeOverlay.Visibility = Visibility.Collapsed; LbList.Children.Clear();
        var you = (string?)m["you"] ?? "";
        var podium = new[] { Color.FromRgb(0xF7, 0xC9, 0x48), Color.FromRgb(0xCF, 0xD6, 0xE0), Color.FromRgb(0xD9, 0x95, 0x5A) };
        foreach (var e in (m["entries"] as JsonArray) ?? new JsonArray())
        {
            int rank = (int?)e?["rank"] ?? 0; var name = (string?)e?["name"] ?? ""; var grade = (string?)e?["grade"] ?? "";
            bool top = rank is >= 1 and <= 3; var fg = top ? new SolidColorBrush(Color.FromRgb(0x22, 0x22, 0x22)) : Brushes.White;
            var row = new DockPanel { LastChildFill = false };
            var rk = new TextBlock { Text = "#" + rank, FontFamily = new FontFamily("Consolas"), FontSize = 22, FontWeight = FontWeights.Black, Width = 60, Foreground = fg };
            var nm = new TextBlock { Text = name, FontSize = 19, FontWeight = FontWeights.Bold, Foreground = fg, VerticalAlignment = VerticalAlignment.Center };
            var gr = new TextBlock { Text = grade, FontSize = 26, FontWeight = FontWeights.Black, Foreground = fg };
            DockPanel.SetDock(gr, Dock.Right); row.Children.Add(rk); row.Children.Add(gr); row.Children.Add(nm);
            LbList.Children.Add(new Border
            {
                Child = row, Padding = new Thickness(18, 10, 18, 10), Margin = new Thickness(0, 0, 0, 8), CornerRadius = new CornerRadius(14),
                Background = top ? new SolidColorBrush(podium[rank - 1]) : new SolidColorBrush(Color.FromArgb(0x1A, 255, 255, 255)),
                BorderBrush = name == you ? (Brush)FindResource("Indigo") : Brushes.Transparent, BorderThickness = new Thickness(3),
            });
        }
        LbOverlay.Visibility = Visibility.Visible;
    }

    void RestoreHtml(string html)
    {
        // minimal: strip tags into plain paragraphs (the server copy is only used after a crash)
        var text = System.Text.RegularExpressions.Regex.Replace(System.Text.RegularExpressions.Regex.Replace(html, "</(p|h[1-3]|li|blockquote)>", "\n"), "<[^>]+>", "");
        text = System.Net.WebUtility.HtmlDecode(text);
        if (IsEmpty()) LoadBlocks(Docs.FromTxt(text));
    }

    void PushNow()
    {
        if (!joined || !online) return;
        var blocks = Docs.ToBlocks(Editor.Document);
        var o = new JsonObject { ["t"] = "doc", ["html"] = Docs.Html(blocks), ["text"] = Docs.PlainText(blocks) };
        if (questions.Count > 0 && cur != null) o["q"] = cur;
        _ = Send(o);
    }

    // ============================================================ state / UI
    string EditorText() => new TextRange(Editor.Document.ContentStart, Editor.Document.ContentEnd).Text;
    bool IsEmpty() => string.IsNullOrWhiteSpace(EditorText());

    QState StateOf(Question q)
    {
        var text = q.Id == cur ? EditorText() : (answers.TryGetValue(q.Id, out var b) ? Docs.PlainText(b) : "");
        if (!string.IsNullOrWhiteSpace(text)) return QState.Done;
        return skipped.Contains(q.Id) ? QState.Skipped : QState.Open;
    }

    int TotalWords()
    {
        if (questions.Count == 0) return Docs.CountWords(EditorText());
        return questions.Sum(q => Docs.CountWords(q.Id == cur ? EditorText() : (answers.TryGetValue(q.Id, out var b) ? Docs.PlainText(b) : "")));
    }

    void OnChanged()
    {
        if (loading) return;
        SubmittedText.Visibility = Visibility.Collapsed;
        UpdateUi();
        sendTimer.Stop(); sendTimer.Start();
    }

    void UpdateUi()
    {
        int w = TotalWords();
        WordText.Text = minWords > 0 ? $"{w} / {minWords} words" : $"{w} words";
        WordBar.Value = minWords > 0 ? Math.Min(1.0, (double)w / minWords) : 1;
        WordBar.Foreground = (Brush)FindResource(w >= minWords ? "Mint" : "Amber");
        SubmitBtn.IsEnabled = joined && online && w >= minWords;
        SubmitBtn.ToolTip = w < minWords ? $"You need at least {minWords} words to submit" : null;
        ConnDot.Fill = online ? (Brush)FindResource("Mint") : Brushes.Red;
        OpenBtn.Visibility = allowOpen ? Visibility.Visible : Visibility.Collapsed;
        RenderQuestions();
    }

    void SetWatching(bool on)
    {
        if (on && !watching) ShowToast("👁  Your teacher is now watching");
        watching = on;
        WatchBadge.Visibility = on ? Visibility.Visible : Visibility.Collapsed;
        if (on) WatchBadge.BeginAnimation(OpacityProperty, new DoubleAnimation(1, 0.55, TimeSpan.FromSeconds(1.1)) { AutoReverse = true, RepeatBehavior = RepeatBehavior.Forever });
        else WatchBadge.BeginAnimation(OpacityProperty, null);
    }

    void ShowToast(string text)
    {
        ToastText.Text = text; Toast.Visibility = Visibility.Visible;
        toastTimer.Stop(); toastTimer.Start();
    }

    // ============================================================ questions
    void ApplyQuestions(JsonArray list, JsonObject? serverAnswers)
    {
        var qs = list.Select(n => new Question((string?)n?["id"] ?? "", (string?)n?["text"] ?? "")).Where(q => q.Id.Length > 0).ToList();
        if (serverAnswers != null)
            foreach (var q in qs)
                if (serverAnswers[q.Id] is JsonObject a)
                {
                    if ((string?)a["text"] is { Length: > 0 } t) answers[q.Id] = Docs.FromTxt(t);
                    if ((bool?)a["skipped"] == true) skipped.Add(q.Id);
                }
        questions = qs;
        if (qs.Count == 0) { cur = null; UpdateUi(); return; }
        if (cur == null || !qs.Any(q => q.Id == cur))
        {
            cur = null;
            SwitchTo((qs.FirstOrDefault(q => StateOf(q) == QState.Open) ?? qs[0]).Id);
        }
        else UpdateUi();
    }

    void LoadBlocks(List<Blk> blocks)
    {
        loading = true;
        Editor.Document = Docs.ToFlow(blocks);
        loading = false;
    }

    void SwitchTo(string id)
    {
        if (id == cur || !questions.Any(q => q.Id == id)) return;
        if (cur != null) answers[cur] = Docs.ToBlocks(Editor.Document);
        cur = id;
        LoadBlocks(answers.TryGetValue(id, out var b) ? b : new List<Blk> { new() });
        UpdateUi(); PushNow(); Editor.Focus();
    }

    Question? NextPending()
    {
        int start = questions.FindIndex(q => q.Id == cur);
        if (start < 0 || questions.Count < 2) return null;
        var order = Enumerable.Range(1, questions.Count - 1).Select(k => questions[(start + k) % questions.Count]).ToList();
        return order.FirstOrDefault(q => StateOf(q) == QState.Open) ?? order.FirstOrDefault(q => StateOf(q) == QState.Skipped);
    }

    void SkipCurrent()
    {
        if (cur == null || !IsEmpty()) return;
        skipped.Add(cur); answers[cur] = new List<Blk> { new() };
        _ = Send(new JsonObject { ["t"] = "skip", ["q"] = cur, ["on"] = true });
        var n = NextPending();
        if (n != null) { SwitchTo(n.Id); ShowToast("Skipped – it stays in the list on the left"); }
        else { UpdateUi(); ShowToast("No other questions left"); }
    }

    void RenderQuestions()
    {
        bool on = questions.Count > 0;
        Sidebar.Visibility = on ? Visibility.Visible : Visibility.Collapsed;
        QCard.Visibility = on ? Visibility.Visible : Visibility.Collapsed;
        if (!on) return;
        int idx = Math.Max(0, questions.FindIndex(q => q.Id == cur));
        QNum.Text = $"QUESTION {idx + 1} OF {questions.Count}";
        QText.Text = questions[idx].Text;
        SkipBtn.IsEnabled = IsEmpty();
        SkipBtn.ToolTip = SkipBtn.IsEnabled ? "Come back to this question later" : "Clear your answer first if you want to skip";
        QList.Children.Clear();
        for (int i = 0; i < questions.Count; i++)
        {
            var q = questions[i]; var st = StateOf(q);
            var badge = new Border
            {
                Width = 22, Height = 22, CornerRadius = new CornerRadius(11), VerticalAlignment = VerticalAlignment.Top,
                Background = new SolidColorBrush(st == QState.Done ? Color.FromArgb(0x40, 0x29, 0xC7, 0x8C) : st == QState.Skipped ? Color.FromArgb(0x40, 0xFF, 0xB8, 0x33) : Color.FromArgb(0x25, 255, 255, 255)),
                Child = new TextBlock { Text = st == QState.Done ? "✓" : st == QState.Skipped ? "⏭" : (i + 1).ToString(), Foreground = Brushes.White, FontSize = 11, FontWeight = FontWeights.Bold, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center },
            };
            var label = new StackPanel { Margin = new Thickness(9, 0, 0, 0) };
            label.Children.Add(new TextBlock { Text = q.Text, Foreground = Brushes.White, FontSize = 12.5, FontWeight = FontWeights.Medium, TextWrapping = TextWrapping.Wrap, MaxHeight = 36, TextTrimming = TextTrimming.CharacterEllipsis });
            label.Children.Add(new TextBlock { Text = st == QState.Done ? "Answered" : st == QState.Skipped ? "Skipped – come back" : "Not answered", FontSize = 10.5, Foreground = st == QState.Skipped ? (Brush)FindResource("Amber") : new SolidColorBrush(Color.FromArgb(0x73, 255, 255, 255)) });
            var row = new DockPanel(); DockPanel.SetDock(badge, Dock.Left); row.Children.Add(badge); row.Children.Add(label);
            var id = q.Id;
            var item = new Border
            {
                Child = row, Padding = new Thickness(9), CornerRadius = new CornerRadius(11), Margin = new Thickness(0, 0, 0, 6), Cursor = Cursors.Hand,
                Background = new SolidColorBrush(q.Id == cur ? Color.FromArgb(0x73, 0x5C, 0x54, 0xF7) : Color.FromArgb(0x0D, 255, 255, 255)),
                BorderBrush = q.Id == cur ? (Brush)FindResource("Indigo") : Brushes.Transparent, BorderThickness = new Thickness(1),
            };
            item.MouseLeftButtonUp += (_, _) => SwitchTo(id);
            QList.Children.Add(item);
        }
    }

    // ============================================================ formatting
    void SetHeading(int level)
    {
        if (Editor.CaretPosition.Paragraph is { } p) { Rules.MakeHeading(p, level); if (level > 0) Rules.MakeQuote(p, false); }
        Editor.Focus(); OnChanged();
    }

    void ToggleStrike()
    {
        var sel = Editor.Selection;
        var cur = sel.GetPropertyValue(Inline.TextDecorationsProperty) as TextDecorationCollection;
        bool has = cur != null && cur.Any(d => d.Location == TextDecorationLocation.Strikethrough);
        sel.ApplyPropertyValue(Inline.TextDecorationsProperty, has ? new TextDecorationCollection() : TextDecorations.Strikethrough);
        Editor.Focus();
    }

    void OnEditorKey(object sender, KeyEventArgs e)
    {
        if (e.Key == Key.Enter && Keyboard.Modifiers == ModifierKeys.None)
        {
            // a new paragraph after a heading goes back to normal text
            Dispatcher.BeginInvoke(() =>
            {
                if (Editor.CaretPosition.Paragraph is { Tag: "h1" or "h2" or "h3" } np && string.IsNullOrWhiteSpace(new TextRange(np.ContentStart, np.ContentEnd).Text))
                    Rules.MakeHeading(np, 0);
            }, DispatcherPriority.Background);
        }
        // Spelling / text-service shortcuts are not wanted here
        if (e.Key == Key.F7) e.Handled = true;
    }

    void OnPaste(object sender, DataObjectPastingEventArgs e)
    {
        e.CancelCommand();
        if (!Clipboard.ContainsText()) return;
        var text = Clipboard.GetText().Replace("\r\n", "\n");
        var lines = text.Split('\n');
        for (int i = 0; i < lines.Length; i++)
        {
            if (i > 0) EditingCommands.EnterParagraphBreak.Execute(null, Editor);
            if (lines[i].Length > 0) { Editor.Selection.Text = lines[i]; Editor.CaretPosition = Editor.Selection.End; }
        }
    }

    // ============================================================ files
    void OpenFile()
    {
        if (!allowOpen) return;
        var dlg = new OpenFileDialog { Filter = "Documents|*.docx;*.odt;*.rtf;*.md;*.markdown;*.txt|All files|*.*" };
        if (dlg.ShowDialog(this) != true) return;
        var f = Docs.FromExt(Path.GetExtension(dlg.FileName));
        if (f == null) { ShowToast("Unsupported file type"); return; }
        if (!IsEmpty() && MessageBox.Show(this, "Replace what you have written with this file?", "Open file", MessageBoxButton.OKCancel) != MessageBoxResult.OK) return;
        try
        {
            var blocks = Docs.Import(File.ReadAllBytes(dlg.FileName), f.Value);
            LoadBlocks(blocks);
            if (cur != null) answers[cur] = blocks;
            FileNameBox.Text = Path.GetFileNameWithoutExtension(dlg.FileName);
            FormatBox.SelectedIndex = (int)f.Value;
            ShowToast($"Opened {Path.GetFileName(dlg.FileName)}");
            OnChanged();
        }
        catch (Exception ex) { ShowToast("Could not open file: " + ex.Message); }
    }

    void SaveFile()
    {
        var fmt = (Fmt)((ComboBoxItem)FormatBox.SelectedItem).Tag;
        var baseName = string.IsNullOrWhiteSpace(FileNameBox.Text) ? "Untitled" : FileNameBox.Text.Trim();
        var dlg = new SaveFileDialog { FileName = baseName + "." + Docs.Ext(fmt), Filter = $"{Docs.Label(fmt)}|*.{Docs.Ext(fmt)}" };
        if (dlg.ShowDialog(this) != true) return;
        try { File.WriteAllBytes(dlg.FileName, Docs.Export(Editor.Document, fmt)); ShowToast($"Saved {Path.GetFileName(dlg.FileName)}"); }
        catch (Exception ex) { ShowToast("Save failed: " + ex.Message); }
    }
}
