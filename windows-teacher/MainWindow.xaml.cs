using System.Diagnostics;
using System.IO;
using System.Net.Http;
using System.Net.WebSockets;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Shapes;
using Path = System.IO.Path;
using System.Windows.Threading;
using Microsoft.Win32;

namespace SEditorTeacher;

public partial class MainWindow : Window
{
    record KindItem(string Id, string Name);

    // ---- connection
    ClientWebSocket? ws; int generation; readonly SemaphoreSlim sendLock = new(1, 1);
    Process? server; string address = "", key = ""; bool running, online;
    static readonly HttpClient Http = new() { Timeout = TimeSpan.FromSeconds(4) };
    static readonly string SettingsPath = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "SEditor Teacher", "settings.json");

    // ---- state
    readonly Dictionary<string, StudentInfo> students = new();
    List<QuestionItem> questions = new(); Grading grading = new(); List<Preset> presets = new(); List<Lang> langs = new();
    List<ResultRow> results = new(); double resultsMax = 100;
    string code = "······", dataDir = ""; List<string> urls = new();
    bool locked, allowOpen = true, watchAll; int defaultMin;
    string? viewerId, watchId; string lastViewerHtml = "";

    readonly DispatcherTimer cardTimer = new() { Interval = TimeSpan.FromMilliseconds(250) };
    readonly DispatcherTimer toastTimer = new() { Interval = TimeSpan.FromSeconds(2.8) };
    readonly DrumAudio audio = new(); CancellationTokenSource? drumCts;

    public MainWindow()
    {
        InitializeComponent();
        LoadSettings();
        ModeHost.Checked += (_, _) => SetMode(true); ModeConnect.Checked += (_, _) => SetMode(false);
        StartBtn.Click += async (_, _) => await StartAsync();
        EndBtn.Click += (_, _) => Leave();
        cardTimer.Tick += (_, _) => { cardTimer.Stop(); RenderCards(); };
        toastTimer.Tick += (_, _) => { toastTimer.Stop(); Toast.Visibility = Visibility.Collapsed; };

        MinBox.LostFocus += (_, _) => { if (int.TryParse(MinBox.Text, out var n)) { defaultMin = Math.Max(0, n); _ = Send(new JsonObject { ["t"] = "setMin", ["id"] = null, ["min"] = defaultMin }); } };
        AllowOpenBox.Click += (_, _) => { allowOpen = AllowOpenBox.IsChecked == true; _ = Send(new JsonObject { ["t"] = "allowOpen", ["on"] = allowOpen }); };
        WatchAllBox.Click += (_, _) => { watchAll = WatchAllBox.IsChecked == true; _ = Send(new JsonObject { ["t"] = "watchAll", ["on"] = watchAll }); };
        NameBox.LostFocus += (_, _) => _ = Send(new JsonObject { ["t"] = "setTeacher", ["name"] = NameBox.Text });
        LockBtn.Click += (_, _) =>
        {
            if (!locked && MessageBox.Show(this, "Mac and Windows student apps go full screen and block other windows. Students in a browser are asked to stay in full screen and you are told when they leave. You can unlock at any time.", "Lock every student screen?", MessageBoxButton.OKCancel, MessageBoxImage.Question) != MessageBoxResult.OK) return;
            _ = Send(new JsonObject { ["t"] = "lock", ["on"] = !locked });
        };
        QBtn.Click += (_, _) => OpenQuestions(); GBtn.Click += (_, _) => OpenGrading(); RBtn.Click += (_, _) => OpenResults();
        XBtn.Click += async (_, _) => await ExportAll();
        FolderBtn.Click += (_, _) => { if (dataDir.Length > 0 && Directory.Exists(dataDir)) Process.Start(new ProcessStartInfo("explorer.exe", $"\"{dataDir}\"") { UseShellExecute = true }); else ShowToast("Saved files are on the computer that hosts the server."); };
        DrumBtn.Click += (_, _) => ConfirmDrum(); RDrum.Click += (_, _) => ConfirmDrum();
        DrumClose.Click += (_, _) => StopDrum();
        ViewerClose.Click += (_, _) => CloseViewer();
        ViewerMin.LostFocus += (_, _) => { if (viewerId != null && int.TryParse(ViewerMin.Text, out var n)) _ = Send(new JsonObject { ["t"] = "setMin", ["id"] = viewerId, ["min"] = n }); };
        ViewerReset.Click += (_, _) => { if (viewerId != null) _ = Send(new JsonObject { ["t"] = "setMin", ["id"] = viewerId, ["reset"] = true }); };
        QClose.Click += (_, _) => HideSheets(); GClose.Click += (_, _) => HideSheets(); RClose.Click += (_, _) => HideSheets();
        QAdd.Click += (_, _) => QRows.Children.Add(QRow(new QuestionItem(NewId(), ""), QRows.Children.Count));
        QSave.Click += (_, _) => SaveQuestions();
        GKind.SelectionChanged += (_, _) => { if (!loadingGrading) { GHigh.Visibility = IsGenericNumeric(SelectedKind()) ? Visibility.Visible : Visibility.Collapsed; ResetRanges(); } };
        GHigh.Click += (_, _) => ResetRanges();
        GReset.Click += (_, _) => ResetRanges();
        GSave.Click += (_, _) => SaveGrading();
        RRefresh.Click += (_, _) => _ = Send(new JsonObject { ["t"] = "results" });
        RRelease.Click += (_, _) => { _ = Send(new JsonObject { ["t"] = "releaseGrades" }); ShowToast("Grades sent to students"); };
        Closing += (_, _) => { server?.Kill(true); };
        SetMode(true);
    }

    // ============================================================ start / settings
    void SetMode(bool host)
    {
        if (HostFields == null) return;
        HostFields.Visibility = host ? Visibility.Visible : Visibility.Collapsed; ConnectFields.Visibility = host ? Visibility.Collapsed : Visibility.Visible;
        StartBtn.Content = host ? "Start session" : "Connect";
        StartHint.Text = host ? "Hosting needs Node.js on this PC. Students join with the code and this PC's address on the same network."
                              : "Use this when someone already runs node server.js. The teacher key is part of the teacher link it prints.";
    }

    void LoadSettings()
    {
        try
        {
            if (File.Exists(SettingsPath) && JsonNode.Parse(File.ReadAllText(SettingsPath)) is JsonObject o)
            { TeacherNameBox.Text = (string?)o["name"] ?? ""; PortBox.Text = (string?)o["port"] ?? "3000"; AddressBox.Text = (string?)o["address"] ?? ""; }
        }
        catch { }
    }
    void SaveSettings()
    {
        try { Directory.CreateDirectory(Path.GetDirectoryName(SettingsPath)!); File.WriteAllText(SettingsPath, new JsonObject { ["name"] = TeacherNameBox.Text, ["port"] = PortBox.Text, ["address"] = AddressBox.Text }.ToJsonString()); } catch { }
    }

    static int FreePort(int start)
    {
        for (int p = start; p < start + 50 && p < 65535; p++)
        { try { var l = new System.Net.Sockets.TcpListener(System.Net.IPAddress.Any, p); l.Start(); l.Stop(); return p; } catch { } }
        return start;
    }

    static string? FindNode()
    {
        foreach (var dir in (Environment.GetEnvironmentVariable("PATH") ?? "").Split(Path.PathSeparator))
        { try { var p = Path.Combine(dir.Trim('"'), "node.exe"); if (File.Exists(p)) return p; } catch { } }
        foreach (var p in new[] { @"C:\Program Files\nodejs\node.exe", @"C:\Program Files (x86)\nodejs\node.exe", Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), @"Programs\nodejs\node.exe") })
            if (File.Exists(p)) return p;
        return null;
    }

    async Task StartAsync()
    {
        StartError.Text = ""; SaveSettings();
        StartBtn.IsEnabled = false; StartBtn.Content = "Starting…";
        try
        {
            if (ModeHost.IsChecked == true)
            {
                var node = FindNode();
                if (node == null) { StartError.Text = "Node.js is needed to host a session. Install it from nodejs.org, or use “Connect to a server”."; return; }
                var dir = Path.Combine(AppContext.BaseDirectory, "server");
                if (!File.Exists(Path.Combine(dir, "server.js"))) { StartError.Text = "The bundled server files are missing (the “server” folder next to the app)."; return; }
                var data = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "SEditor Teacher", "submissions"); Directory.CreateDirectory(data);
                key = Convert.ToHexString(RandomNumberGenerator.GetBytes(12)).ToLowerInvariant();
                int.TryParse(PortBox.Text.Trim(), out var wanted); if (wanted <= 0) wanted = 3000;
                var port = FreePort(wanted).ToString(); PortBox.Text = port;      // e.g. 3000 is often taken by another program
                int.TryParse(HostMinBox.Text, out var min);
                var psi = new ProcessStartInfo(node) { WorkingDirectory = dir, UseShellExecute = false, CreateNoWindow = true, RedirectStandardOutput = true, RedirectStandardError = true };
                foreach (var a in new[] { "server.js", "--no-open", "--port", port, "--key", key, "--data", data, "--min", min.ToString() }) psi.ArgumentList.Add(a);
                if (TeacherNameBox.Text.Trim().Length > 0) { psi.ArgumentList.Add("--teacher"); psi.ArgumentList.Add(TeacherNameBox.Text.Trim()); }
                server = Process.Start(psi); server!.EnableRaisingEvents = true; server.BeginOutputReadLine(); server.BeginErrorReadLine();
                server.Exited += (_, _) => Dispatcher.Invoke(() => { if (running) { MessageBox.Show(this, $"The server stopped. Is port {port} already in use?", "SEditor Teacher"); Leave(); } });
                address = $"localhost:{port}";
                await ConnectAsync(25);
            }
            else
            {
                if (AddressBox.Text.Trim().Length == 0 || (KeyBox.Text.Trim().Length == 0 && !AddressBox.Text.Contains("key="))) { StartError.Text = "Enter the server address and the teacher key."; return; }
                var a = AddressBox.Text.Trim(); key = KeyBox.Text.Trim();
                foreach (var pre in new[] { "http://", "https://", "ws://", "wss://" }) if (a.StartsWith(pre, StringComparison.OrdinalIgnoreCase)) a = a[pre.Length..];
                var t = a.IndexOf("/teacher", StringComparison.Ordinal);
                if (t >= 0) { var rest = a[t..]; a = a[..t]; var k = rest.IndexOf("key=", StringComparison.Ordinal); if (k >= 0) key = new string(rest[(k + 4)..].TakeWhile(Uri.IsHexDigit).ToArray()); }
                address = a.TrimEnd('/');
                await ConnectAsync(3);
            }
        }
        catch (Exception ex) { StartError.Text = ex.Message; }
        finally { if (!running) { StartBtn.IsEnabled = true; SetMode(ModeHost.IsChecked == true); } }
    }

    async Task ConnectAsync(int retries)
    {
        for (int i = 0; i < retries; i++)
        {
            if (await Probe()) { await OpenSocket(); return; }
            await Task.Delay(300);
        }
        StartError.Text = $"Cannot reach the server at {address}."; server?.Kill(true); server = null;
    }

    async Task<bool> Probe()
    {
        try
        {
            var o = JsonNode.Parse(await Http.GetStringAsync($"http://{address}/api/info?key={key}")) as JsonObject; if (o == null) return false;
            urls = (o["urls"] as JsonArray)?.Select(n => (string?)n ?? "").ToList() ?? new(); dataDir = (string?)o["outDir"] ?? ""; code = (string?)o["code"] ?? code;
            return true;
        }
        catch { return false; }
    }

    async Task OpenSocket()
    {
        var gen = ++generation; try { ws?.Abort(); } catch { }
        var sock = new ClientWebSocket(); ws = sock;
        try { await sock.ConnectAsync(new Uri($"ws://{address}/ws?role=teacher&key={key}"), CancellationToken.None); }
        catch { if (running && gen == generation) { online = false; UpdateTop(); await Task.Delay(1500); if (running && gen == generation) await OpenSocket(); } return; }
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
        online = false; UpdateTop();
        if (running) { await Task.Delay(1500); if (running && gen == generation) await OpenSocket(); }
    }

    async Task Send(JsonObject o)
    {
        var sock = ws; if (sock == null || sock.State != WebSocketState.Open) return;
        var bytes = Encoding.UTF8.GetBytes(o.ToJsonString());
        await sendLock.WaitAsync();
        try { await sock.SendAsync(bytes, WebSocketMessageType.Text, true, CancellationToken.None); } catch { } finally { sendLock.Release(); }
    }

    void Leave()
    {
        running = false; generation++; try { ws?.Abort(); } catch { }
        try { server?.Kill(true); } catch { } server = null;
        students.Clear(); StopDrum(); HideSheets();
        DashPanel.Visibility = Visibility.Collapsed; StartPanel.Visibility = Visibility.Visible; StartBtn.IsEnabled = true; SetMode(ModeHost.IsChecked == true);
    }

    // ============================================================ messages
    void Handle(JsonObject m)
    {
        switch ((string?)m["t"])
        {
            // NOTE: the teacher app is exempt from the lock by design: it has no kiosk code, and the server sends "lock" only to student clients.
            case "error": StartError.Text = (string?)m["msg"] ?? "Error"; break;
            case "state":
                running = true; online = true; StartPanel.Visibility = Visibility.Collapsed; DashPanel.Visibility = Visibility.Visible;
                code = (string?)m["code"] ?? code; defaultMin = (int?)m["defaultMin"] ?? 0; allowOpen = (bool?)m["allowOpen"] ?? true; locked = (bool?)m["locked"] ?? false; watchAll = (bool?)m["watchAll"] ?? false;
                watchId = (string?)m["watchId"];
                if (!MinBox.IsKeyboardFocused) MinBox.Text = defaultMin.ToString();
                if (!NameBox.IsKeyboardFocused) NameBox.Text = ((string?)m["teacher"] is { } tn && tn != "Teacher") ? tn : "";
                AllowOpenBox.IsChecked = allowOpen; WatchAllBox.IsChecked = watchAll;
                students.Clear(); foreach (var s in (m["students"] as JsonArray) ?? new JsonArray()) if (s is JsonObject so) { var si = StudentInfo.From(so); students[si.Id] = si; }
                questions = ((m["questions"] as JsonArray) ?? new JsonArray()).Select(q => new QuestionItem((string?)q?["id"] ?? "", (string?)q?["text"] ?? "")).ToList();
                if (m["grading"] is JsonObject g) grading = ParseGrading(g);
                presets = ((m["presets"] as JsonArray) ?? new JsonArray()).Select(p => new Preset((string?)p?["id"] ?? "", (string?)p?["name"] ?? "", (p?["labels"] as JsonArray)?.Select(x => (string?)x ?? "").ToList() ?? new(), (p?["percents"] as JsonArray)?.Select(x => (double?)x ?? 0).ToList() ?? new())).ToList();
                langs = ((m["langs"] as JsonArray) ?? new JsonArray()).Select(l => new Lang((string?)l?["id"] ?? "", (string?)l?["label"] ?? "")).ToList();
                UpdateTop(); RenderCards(); _ = Probe().ContinueWith(_ => Dispatcher.Invoke(UpdateTop));
                break;
            case "student": if (m["s"] is JsonObject d) { var si = StudentInfo.From(d); students[si.Id] = si; cardTimer.Stop(); cardTimer.Start(); if (viewerId == si.Id) UpdateViewerHead(); } break;
            case "watchState": watchAll = (bool?)m["watchAll"] ?? false; watchId = (string?)m["watchId"]; foreach (var s in students.Values) s.Watched = watchAll || s.Id == watchId; RenderCards(); break;
            case "doc": if ((string?)m["id"] == viewerId) ShowDoc((string?)m["html"] ?? ""); break;
            case "results":
                resultsMax = (double?)m["max"] ?? 100;
                results = ((m["list"] as JsonArray) ?? new JsonArray()).Select(n => n as JsonObject).Where(o => o != null).Select(o => new ResultRow
                {
                    Id = (string?)o!["id"] ?? "", Name = (string?)o["name"] ?? "", Words = (int?)o["words"] ?? 0, Errors = (int?)o["errors"] ?? 0, Min = (int?)o["min"] ?? 0,
                    AutoPoints = (double?)o["autoPoints"] ?? 0, Points = (double?)o["points"] ?? 0, ManualPoints = (double?)o["manualPoints"], ManualGrade = (string?)o["manualGrade"] ?? "",
                    Grade = (string?)o["grade"] ?? "", Manual = (bool?)o["manual"] ?? false, Participate = (bool?)o["participate"] ?? false, Submitted = (bool?)o["submitted"] ?? false,
                    Misspelled = ((o["misspelled"] as JsonArray) ?? new JsonArray()).Select(x => new Misspelled((string?)x?["word"] ?? "", (int?)x?["count"] ?? 0)).ToList(),
                }).ToList();
                if (RSheet.Visibility == Visibility.Visible) RenderResults();
                break;
            case "drumroll":
                var entries = ((m["entries"] as JsonArray) ?? new JsonArray()).Select(e => new LbEntry((int?)e?["rank"] ?? 0, (string?)e?["name"] ?? "", (double?)e?["points"] ?? 0, (string?)e?["grade"] ?? "")).ToList();
                _ = RunDrumroll(entries, (double?)m["max"] ?? 100);
                break;
        }
    }

    Grading ParseGrading(JsonObject g) => new()
    {
        Kind = (string?)g["kind"] ?? "1-5", HighBest = (bool?)g["highBest"] ?? true, Max = (double?)g["max"] ?? 100, Deduction = (double?)g["deduction"] ?? 1, Lang = (string?)g["lang"] ?? "en",
        Grades = ((g["grades"] as JsonArray) ?? new JsonArray()).Select(x => new GradeRange { Label = (string?)x?["label"] ?? "", Min = (double?)x?["min"] ?? 0 }).ToList(),
    };

    void UpdateTop()
    {
        CodeText.Text = code; UrlText.Text = urls.Count > 0 ? string.Join("   ", urls) : "http://localhost";
        ConnDot.Fill = online ? (Brush)FindResource("Mint") : Brushes.Red;
        LockBtn.Content = locked ? "🔒 Unlock screens" : "🔓 Lock screens"; LockBtn.Background = locked ? new SolidColorBrush(Color.FromRgb(0xC0, 0x40, 0x40)) : (Brush)FindResource("Glass");
        QBtn.Content = $"📝 Questions ({questions.Count})"; EmptyText.Visibility = students.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
    }

    void ShowToast(string s) { ToastText.Text = s; Toast.Visibility = Visibility.Visible; toastTimer.Stop(); toastTimer.Start(); }
    static string NewId() => Convert.ToHexString(RandomNumberGenerator.GetBytes(4)).ToLowerInvariant();
    static string Fmt(double d) => d == Math.Round(d) ? ((long)d).ToString() : d.ToString("0.#");

    // ============================================================ cards
    void RenderCards()
    {
        UpdateTop(); Cards.Children.Clear();
        foreach (var st in students.Values.OrderBy(s => s.Name, StringComparer.CurrentCultureIgnoreCase))
        {
            var met = st.Min == 0 || st.Words >= st.Min; var pct = st.Min > 0 ? Math.Min(1.0, (double)st.Words / st.Min) : 1.0;
            var head = new DockPanel();
            var dot = new Ellipse { Width = 9, Height = 9, Fill = st.Online ? (Brush)FindResource("Mint") : Brushes.Gray, Margin = new Thickness(0, 0, 8, 0) };
            head.Children.Add(dot);
            var badges = new StackPanel { Orientation = Orientation.Horizontal }; DockPanel.SetDock(badges, Dock.Right); head.Children.Add(badges);
            void Badge(string t, Brush c, string? tip = null) => badges.Children.Add(new TextBlock { Text = t, Foreground = c, FontSize = 11, FontWeight = FontWeights.Bold, Margin = new Thickness(6, 0, 0, 0), ToolTip = tip });
            if (st.Away) Badge("away", Brushes.IndianRed, "Outside the editor right now");
            if (st.AwayCount > 0) Badge($"left ×{st.AwayCount}", (Brush)FindResource("Amber"), "Times the student left the editor window");
            if (st.Participate) Badge("🏆", Brushes.Gold, "On the leaderboard");
            if (st.Submitted) Badge("✔ Submitted", (Brush)FindResource("Mint"));
            if (st.Watched) Badge("👁 watching", (Brush)FindResource("Amber"));
            head.Children.Add(new TextBlock { Text = st.Name, Foreground = Brushes.White, FontSize = 15, FontWeight = FontWeights.Bold, TextTrimming = TextTrimming.CharacterEllipsis });

            var bar = new ProgressBar { Minimum = 0, Maximum = 1, Value = pct, Height = 6, Margin = new Thickness(0, 10, 0, 8), Foreground = (Brush)FindResource(met ? "Mint" : "Amber"), Background = new SolidColorBrush(Color.FromArgb(0x30, 255, 255, 255)), BorderThickness = new Thickness(0) };
            var count = new TextBlock { Foreground = new SolidColorBrush(Color.FromArgb(0x99, 255, 255, 255)), FontSize = 12, Text = $"{st.Words}{(st.Min > 0 ? $" / {st.Min}" : "")} words{(st.Custom ? " (custom)" : "")}   ·   " + (st.Total > 0 ? $"{st.Answered}/{st.Total} answered{(st.Skipped > 0 ? $" · {st.Skipped} skipped" : "")}" : st.Online ? "online" : "offline") };
            var snip = new Border { Height = 72, Margin = new Thickness(0, 8, 0, 8), Padding = new Thickness(9), CornerRadius = new CornerRadius(8), Background = new SolidColorBrush(Color.FromArgb(0x40, 0, 0, 0)), ClipToBounds = true,
                Child = new TextBlock { Text = st.Snippet.Length > 0 ? st.Snippet : "nothing yet", Foreground = new SolidColorBrush(Color.FromArgb(st.Snippet.Length > 0 ? (byte)0xD0 : (byte)0x55, 255, 255, 255)), FontFamily = new FontFamily("Georgia"), FontSize = 12.5, TextWrapping = TextWrapping.Wrap, VerticalAlignment = VerticalAlignment.Bottom } };
            var id = st.Id;
            var watch = new Button { Content = "👁 Watch live", Style = (Style)FindResource("Tb"), Background = (Brush)FindResource("Glass"), Padding = new Thickness(10, 4, 10, 4), Margin = new Thickness(0, 0, 6, 0) };
            watch.Click += (_, _) => OpenViewer(id);
            var kick = new Button { Content = "Remove", Style = (Style)FindResource("Tb"), Background = (Brush)FindResource("Glass"), Padding = new Thickness(10, 4, 10, 4) };
            kick.Click += (_, _) => { if (MessageBox.Show(this, $"Remove {st.Name} from the session?", "SEditor Teacher", MessageBoxButton.OKCancel) == MessageBoxResult.OK) _ = Send(new JsonObject { ["t"] = "kick", ["id"] = id }); };
            var row = new StackPanel { Orientation = Orientation.Horizontal }; row.Children.Add(watch); row.Children.Add(kick);
            var stack = new StackPanel(); stack.Children.Add(head); stack.Children.Add(bar); stack.Children.Add(count); stack.Children.Add(snip); stack.Children.Add(row);
            Cards.Children.Add(new Border
            {
                Width = 300, Margin = new Thickness(7), Padding = new Thickness(14), CornerRadius = new CornerRadius(14), Child = stack, Opacity = st.Online ? 1 : 0.6,
                Background = new SolidColorBrush(Color.FromArgb(st.Online ? (byte)0x1F : (byte)0x0D, 255, 255, 255)),
                BorderBrush = st.Watched ? (Brush)FindResource("Amber") : new SolidColorBrush(Color.FromArgb(0x20, 255, 255, 255)), BorderThickness = new Thickness(st.Watched ? 2 : 1),
            });
        }
    }

    // ============================================================ sheets
    void ShowSheet(Border sheet) { foreach (var s in new[] { ViewerSheet, QSheet, GSheet, RSheet }) s.Visibility = s == sheet ? Visibility.Visible : Visibility.Collapsed; Scrim.Visibility = Visibility.Visible; }
    void HideSheets() { foreach (var s in new[] { ViewerSheet, QSheet, GSheet, RSheet }) s.Visibility = Visibility.Collapsed; Scrim.Visibility = Visibility.Collapsed; }

    // ---- viewer
    void OpenViewer(string id)
    {
        viewerId = id; lastViewerHtml = ""; ViewerDoc.Document = Html.ToFlow(""); UpdateViewerHead(); ShowSheet(ViewerSheet);
        _ = Send(new JsonObject { ["t"] = "watch", ["id"] = id });
    }
    void CloseViewer() { viewerId = null; HideSheets(); _ = Send(new JsonObject { ["t"] = "watch", ["id"] = null }); }
    void UpdateViewerHead()
    {
        if (viewerId == null || !students.TryGetValue(viewerId, out var s)) return;
        ViewerName.Text = s.Name; ViewerLive.Visibility = s.Online ? Visibility.Visible : Visibility.Collapsed;
        ViewerCount.Text = $"{s.Words}{(s.Min > 0 ? $" / {s.Min}" : "")} words"; if (!ViewerMin.IsKeyboardFocused) ViewerMin.Text = s.Min.ToString();
    }
    void ShowDoc(string html) { if (html == lastViewerHtml) return; lastViewerHtml = html; ViewerDoc.Document = Html.ToFlow(html); }

    // ---- questions
    UIElement QRow(QuestionItem q, int i)
    {
        var dock = new DockPanel { Margin = new Thickness(0, 0, 0, 10), Tag = q.Id };
        var side = new StackPanel { Margin = new Thickness(8, 0, 0, 0) }; DockPanel.SetDock(side, Dock.Right);
        var up = new Button { Content = "↑", Style = (Style)FindResource("Tb"), Background = (Brush)FindResource("Glass"), Margin = new Thickness(0, 0, 0, 6) };
        var del = new Button { Content = "✕", Style = (Style)FindResource("Tb"), Background = (Brush)FindResource("Glass") };
        side.Children.Add(up); side.Children.Add(del);
        var tb = new TextBox { Style = (Style)FindResource("Field"), Text = q.Text, AcceptsReturn = true, TextWrapping = TextWrapping.Wrap, MinHeight = 62 };
        dock.Children.Add(side); dock.Children.Add(tb);
        up.Click += (_, _) => { var idx = QRows.Children.IndexOf(dock); if (idx > 0) { QRows.Children.RemoveAt(idx); QRows.Children.Insert(idx - 1, dock); } };
        del.Click += (_, _) => QRows.Children.Remove(dock);
        return dock;
    }
    void OpenQuestions()
    {
        QRows.Children.Clear(); var list = questions.Count > 0 ? questions : new List<QuestionItem> { new(NewId(), "") };
        for (int i = 0; i < list.Count; i++) QRows.Children.Add(QRow(list[i], i));
        ShowSheet(QSheet);
    }
    void SaveQuestions()
    {
        var arr = new JsonArray();
        foreach (DockPanel d in QRows.Children) { var text = d.Children.OfType<TextBox>().First().Text.Trim(); if (text.Length > 0) arr.Add(new JsonObject { ["id"] = (string)d.Tag, ["text"] = text }); }
        if (students.Count > 0 && MessageBox.Show(this, $"Send {arr.Count} question(s) to {students.Count} student(s) now?", "SEditor Teacher", MessageBoxButton.OKCancel) != MessageBoxResult.OK) return;
        _ = Send(new JsonObject { ["t"] = "setQuestions", ["questions"] = arr }); HideSheets();
    }

    // ---- grading
    bool loadingGrading;
    static bool IsGenericNumeric(string k) => k is "1-5" or "1-6";
    string SelectedKind() => (GKind.SelectedItem as KindItem)?.Id ?? "1-5";
    List<GradeRange> Defaults(string kind, bool high, double max)
    {
        var p = presets.FirstOrDefault(x => x.Id == kind);
        if (p != null) return p.Labels.Select((l, j) => new GradeRange { Label = l, Min = Math.Round(max * p.Percents[j]) / 100 }).ToList();
        string[] af = { "A+", "A", "A-", "B+", "B", "B-", "C+", "C", "C-", "D+", "D", "D-", "F+", "F", "F-" };
        var labels = kind == "A-F" ? af.ToList() : Enumerable.Range(1, kind == "1-6" ? 6 : 5).Select(n => n.ToString()).ToList();
        if (kind != "A-F" && high) labels.Reverse();
        return labels.Select((l, j) => new GradeRange { Label = l, Min = Math.Round(max * (labels.Count - 1 - j) / labels.Count * 10) / 10 }).ToList();
    }
    void OpenGrading()
    {
        loadingGrading = true;
        var items = new List<KindItem> { new("1-5", "Generic: 1 – 5"), new("1-6", "Generic: 1 – 6"), new("A-F", "Generic: A+ to F-") };
        items.AddRange(presets.Select(p => new KindItem(p.Id, p.Name))); GKind.ItemsSource = items; GKind.SelectedItem = items.FirstOrDefault(i => i.Id == grading.Kind) ?? items[0];
        GHigh.IsChecked = grading.HighBest; GHigh.Visibility = IsGenericNumeric(grading.Kind) ? Visibility.Visible : Visibility.Collapsed;
        GMax.Text = Fmt(grading.Max); GDed.Text = Fmt(grading.Deduction);
        GLang.ItemsSource = langs; GLang.SelectedItem = langs.FirstOrDefault(l => l.Id == grading.Lang);
        FillRanges(grading.Grades, grading.Max); loadingGrading = false; ShowSheet(GSheet);
    }
    void FillRanges(List<GradeRange> grades, double max)
    {
        GRanges.Children.Clear();
        for (int i = 0; i < grades.Count; i++)
        {
            var row = new DockPanel { Margin = new Thickness(0, 0, 0, 4) };
            var lbl = new TextBlock { Text = grades[i].Label, Foreground = Brushes.White, FontSize = 16, FontWeight = FontWeights.ExtraBold, Width = 70 };
            var tb = new TextBox { Style = (Style)FindResource("Field"), Text = Fmt(grades[i].Min), Width = 100, Padding = new Thickness(8, 4, 8, 4), FontSize = 13, IsEnabled = i < grades.Count - 1, Tag = grades[i].Label };
            var up = new TextBlock { Foreground = new SolidColorBrush(Color.FromArgb(0x99, 255, 255, 255)), Margin = new Thickness(14, 0, 0, 0), VerticalAlignment = VerticalAlignment.Center, Text = i == 0 ? Fmt(max) : "< " + Fmt(grades[i - 1].Min) };
            row.Children.Add(lbl); row.Children.Add(tb); row.Children.Add(up); GRanges.Children.Add(row);
        }
    }
    void ResetRanges() { double.TryParse(GMax.Text.Replace(',', '.'), System.Globalization.NumberStyles.Any, System.Globalization.CultureInfo.InvariantCulture, out var max); if (max <= 0) max = 100; FillRanges(Defaults(SelectedKind(), GHigh.IsChecked == true, max), max); }
    void SaveGrading()
    {
        double P(string s) => double.TryParse(s.Replace(',', '.'), System.Globalization.NumberStyles.Any, System.Globalization.CultureInfo.InvariantCulture, out var v) ? v : 0;
        var grades = new JsonArray();
        foreach (DockPanel row in GRanges.Children) { var tb = row.Children.OfType<TextBox>().First(); grades.Add(new JsonObject { ["label"] = (string)tb.Tag, ["min"] = P(tb.Text) }); }
        _ = Send(new JsonObject { ["t"] = "setGrading", ["grading"] = new JsonObject { ["kind"] = SelectedKind(), ["highBest"] = GHigh.IsChecked == true, ["max"] = P(GMax.Text), ["deduction"] = P(GDed.Text), ["lang"] = (GLang.SelectedItem as Lang)?.Id ?? "en", ["grades"] = grades } });
        HideSheets();
    }

    // ---- results
    void OpenResults() { _ = Send(new JsonObject { ["t"] = "results" }); RenderResults(); ShowSheet(RSheet); }
    void RenderResults()
    {
        RRows.Children.Clear();
        var hdr = new Grid(); string[] heads = { "STUDENT", "WORDS", "SPELLING", "AUTO", $"POINTS / {Fmt(resultsMax)}", "GRADE", "BOARD", "" }; double[] w = { 190, 80, 80, 60, 110, 170, 60, 70 };
        for (int i = 0; i < heads.Length; i++) { hdr.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(w[i]) }); var t = new TextBlock { Text = heads[i], Foreground = new SolidColorBrush(Color.FromArgb(0x99, 255, 255, 255)), FontSize = 10, FontWeight = FontWeights.Bold, Margin = new Thickness(0, 6, 0, 6) }; Grid.SetColumn(t, i); hdr.Children.Add(t); }
        RRows.Children.Add(hdr);
        var gl = grading.Grades.Select(g => g.Label).ToList();
        foreach (var r in results.OrderBy(x => x.Name, StringComparer.CurrentCultureIgnoreCase))
        {
            var g = new Grid { Margin = new Thickness(0, 4, 0, 4) }; foreach (var cw in w) g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(cw) });
            void Put(UIElement e, int c) { Grid.SetColumn(e, c); g.Children.Add(e); }
            TextBlock T(string s, bool bold = false, Brush? fg = null) => new() { Text = s, Foreground = fg ?? Brushes.White, FontWeight = bold ? FontWeights.Bold : FontWeights.Normal, VerticalAlignment = VerticalAlignment.Center };
            Put(T(r.Name + (r.Submitted ? "  ✔" : ""), true), 0); Put(T($"{r.Words}{(r.Min > 0 ? $" / {r.Min}" : "")}"), 1);
            if (r.Errors == 0) Put(T("0"), 2);
            else { var b = new Button { Content = r.Errors.ToString(), Style = (Style)FindResource("Tb"), Foreground = Brushes.IndianRed, HorizontalAlignment = HorizontalAlignment.Left, Padding = new Thickness(6, 2, 6, 2) }; var words = string.Join("\n", r.Misspelled.Select(m => m.Word + (m.Count > 1 ? $"  ×{m.Count}" : ""))); b.Click += (_, _) => MessageBox.Show(this, words, "Misspelled words"); Put(b, 2); }
            Put(T(Fmt(r.AutoPoints), false, new SolidColorBrush(Color.FromArgb(0x99, 255, 255, 255))), 3);
            var pts = new TextBox { Style = (Style)FindResource("Field"), Width = 80, Padding = new Thickness(6, 3, 6, 3), FontSize = 13, HorizontalAlignment = HorizontalAlignment.Left, Text = r.ManualPoints is { } mp ? Fmt(mp) : "", ToolTip = $"auto: {Fmt(r.AutoPoints)}" };
            var id = r.Id;
            void Commit() { var t = pts.Text.Trim().Replace(',', '.'); _ = Send(new JsonObject { ["t"] = "grade", ["id"] = id, ["points"] = t.Length == 0 ? null : (double.TryParse(t, System.Globalization.NumberStyles.Any, System.Globalization.CultureInfo.InvariantCulture, out var v) ? v : 0) }); }
            pts.LostFocus += (_, _) => Commit(); pts.KeyDown += (_, e) => { if (e.Key == System.Windows.Input.Key.Enter) Commit(); };
            Put(pts, 4);
            var gp = new StackPanel { Orientation = Orientation.Horizontal };
            var cb = new ComboBox { Width = 100, Padding = new Thickness(6, 3, 6, 3) };
            cb.Items.Add(r.ManualGrade.Length == 0 ? $"{r.Grade} (auto)" : "auto"); foreach (var l in gl) cb.Items.Add(l);
            cb.SelectedIndex = r.ManualGrade.Length == 0 ? 0 : gl.IndexOf(r.ManualGrade) + 1;
            cb.SelectionChanged += (_, _) => { if (cb.IsKeyboardFocusWithin) _ = Send(new JsonObject { ["t"] = "grade", ["id"] = id, ["grade"] = cb.SelectedIndex <= 0 ? null : gl[cb.SelectedIndex - 1] }); };
            gp.Children.Add(cb); gp.Children.Add(new TextBlock { Text = r.Grade, Foreground = Brushes.White, FontSize = 20, FontWeight = FontWeights.ExtraBold, Margin = new Thickness(10, 0, 0, 0), VerticalAlignment = VerticalAlignment.Center });
            Put(gp, 5); Put(T(r.Participate ? "✅" : "—"), 6);
            if (r.Manual) { var rb = new Button { Content = "Reset", Style = (Style)FindResource("Tb"), Background = (Brush)FindResource("Glass"), Padding = new Thickness(8, 3, 8, 3) }; rb.Click += (_, _) => _ = Send(new JsonObject { ["t"] = "grade", ["id"] = id, ["reset"] = true }); Put(rb, 7); }
            RRows.Children.Add(g);
        }
        if (results.Count == 0) RRows.Children.Add(new TextBlock { Text = "No students yet.", Foreground = Brushes.Gray, Margin = new Thickness(0, 30, 0, 0) });
    }

    // ---- export
    async Task ExportAll()
    {
        var dlg = new SaveFileDialog { FileName = $"results-{code}.zip", Filter = "Zip archive|*.zip" }; if (dlg.ShowDialog(this) != true) return;
        try { var bytes = await Http.GetByteArrayAsync($"http://{address}/api/export?key={key}"); await File.WriteAllBytesAsync(dlg.FileName, bytes); ShowToast($"Saved {System.IO.Path.GetFileName(dlg.FileName)}"); }
        catch (Exception ex) { ShowToast("Export failed: " + ex.Message); }
    }

    // ============================================================ drumroll
    void ConfirmDrum()
    {
        if (MessageBox.Show(this, "This also sends every student their own grade, and shows the leaderboard to students who joined it.", "Start the drumroll?", MessageBoxButton.OKCancel, MessageBoxImage.Question) == MessageBoxResult.OK) _ = Send(new JsonObject { ["t"] = "drumroll" });
    }
    void StopDrum() { drumCts?.Cancel(); DrumPanel.Visibility = Visibility.Collapsed; ConfettiLayer.Children.Clear(); }

    async Task RunDrumroll(List<LbEntry> entries, double max)
    {
        StopDrum(); HideSheets(); var cts = drumCts = new CancellationTokenSource(); var ct = cts.Token;
        DrumPanel.Visibility = Visibility.Visible; DrumList.Children.Clear();
        async Task<bool> Pause(double sec) { try { await Task.Delay(TimeSpan.FromSeconds(sec), ct); return true; } catch (TaskCanceledException) { return false; } }
        void Shake(bool on) => ShakeRot.BeginAnimation(RotateTransform.AngleProperty, on ? new DoubleAnimation(-1.2, 1.2, TimeSpan.FromMilliseconds(45)) { AutoReverse = true, RepeatBehavior = RepeatBehavior.Forever } : null);
        if (entries.Count == 0) { DrumTitle.Text = "Nobody joined the leaderboard"; return; }
        DrumTitle.Text = "🥁 Drumroll…"; Shake(true); audio.Roll(4.2);
        if (!await Pause(4.3)) return;
        Shake(false); DrumTitle.Text = "The results are…"; if (!await Pause(0.9)) return;
        var order = entries.AsEnumerable().Reverse().ToList();
        for (int i = 0; i < order.Count; i++)
        {
            var e = order[i]; int remaining = order.Count - 1 - i;
            DrumList.Children.Insert(0, DrumRow(e, max)); audio.Boom(e.Rank == 1);
            if (e.Rank == 1) { DrumTitle.Text = "🏆 Winner!"; audio.Fanfare(); Confetti(); }
            if (remaining == 0) break;
            if (remaining <= 2) { if (!await Pause(1.0)) return; audio.Roll(2.1); Shake(true); if (!await Pause(2.2)) return; Shake(false); }
            else if (!await Pause(1.3)) return;
        }
    }

    UIElement DrumRow(LbEntry e, double max)
    {
        var podium = new[] { Color.FromRgb(0xF7, 0xC9, 0x48), Color.FromRgb(0xCF, 0xD6, 0xE0), Color.FromRgb(0xD9, 0x95, 0x5A) };
        bool top = e.Rank is >= 1 and <= 3; Brush fg = top ? new SolidColorBrush(Color.FromRgb(0x22, 0x22, 0x22)) : Brushes.White;
        var dock = new DockPanel();
        var gr = new TextBlock { Text = e.Grade, FontSize = 38, FontWeight = FontWeights.Black, Foreground = fg, MinWidth = 70, TextAlignment = TextAlignment.Right }; DockPanel.SetDock(gr, Dock.Right);
        var pt = new TextBlock { Text = $"{Fmt(e.Points)} / {Fmt(max)}", FontSize = 15, Foreground = fg, Opacity = 0.65, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 18, 0) }; DockPanel.SetDock(pt, Dock.Right);
        dock.Children.Add(gr); dock.Children.Add(pt);
        dock.Children.Add(new TextBlock { Text = "#" + e.Rank, FontFamily = new FontFamily("Consolas"), FontSize = 32, FontWeight = FontWeights.Black, Foreground = fg, Width = 74 });
        dock.Children.Add(new TextBlock { Text = e.Name, FontSize = 26, FontWeight = FontWeights.Bold, Foreground = fg, TextTrimming = TextTrimming.CharacterEllipsis, VerticalAlignment = VerticalAlignment.Center });
        var scale = new ScaleTransform(0.4, 0.4);
        var b = new Border { Child = dock, Padding = new Thickness(22, 12, 22, 12), Margin = new Thickness(0, 0, 0, 10), CornerRadius = new CornerRadius(16), RenderTransformOrigin = new Point(0.5, 0.5), RenderTransform = scale,
            Background = top ? new SolidColorBrush(podium[e.Rank - 1]) : new SolidColorBrush(Color.FromArgb(0x1A, 255, 255, 255)) };
        var ease = new BackEase { EasingMode = EasingMode.EaseOut, Amplitude = 0.6 };
        scale.BeginAnimation(ScaleTransform.ScaleXProperty, new DoubleAnimation(0.4, 1, TimeSpan.FromMilliseconds(550)) { EasingFunction = ease });
        scale.BeginAnimation(ScaleTransform.ScaleYProperty, new DoubleAnimation(0.4, 1, TimeSpan.FromMilliseconds(550)) { EasingFunction = ease });
        b.BeginAnimation(OpacityProperty, new DoubleAnimation(0, 1, TimeSpan.FromMilliseconds(300)));
        return b;
    }

    void Confetti()
    {
        var rnd = new Random(); Color[] cols = { Colors.Gold, Color.FromRgb(0x5C, 0x54, 0xF7), Color.FromRgb(0x29, 0xC7, 0x8C), Color.FromRgb(0xFF, 0x6B, 0x6B), Colors.White, Colors.Cyan };
        double w = ActualWidth, h = ActualHeight;
        for (int i = 0; i < 120; i++)
        {
            var r = new Rectangle { Width = 6 + rnd.NextDouble() * 5, Height = 10 + rnd.NextDouble() * 8, Fill = new SolidColorBrush(cols[i % cols.Length]), RenderTransformOrigin = new Point(0.5, 0.5), RenderTransform = new RotateTransform(rnd.NextDouble() * 360) };
            Canvas.SetLeft(r, rnd.NextDouble() * w); Canvas.SetTop(r, -20); ConfettiLayer.Children.Add(r);
            var fall = new DoubleAnimation(-20, h + 40, TimeSpan.FromSeconds(2.5 + rnd.NextDouble() * 2.5)) { BeginTime = TimeSpan.FromSeconds(rnd.NextDouble() * 0.8) };
            r.BeginAnimation(Canvas.TopProperty, fall);
            ((RotateTransform)r.RenderTransform).BeginAnimation(RotateTransform.AngleProperty, new DoubleAnimation(0, 720, TimeSpan.FromSeconds(3)) { BeginTime = fall.BeginTime });
        }
    }
}
