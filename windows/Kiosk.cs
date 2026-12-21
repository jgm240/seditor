using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Threading;

namespace SEditor;

/// <summary>
/// "Lock screen": single-window kiosk mode driven by the teacher.
///
/// Allowed while locked: this editor, and the SEditor Teacher app (so a teacher who runs both on one PC is never locked out).
///  • Strict mode (no teacher app running – a normal student PC): borderless, maximized, topmost window covering the taskbar; the shortcuts that
///    switch away (Win key, Alt+Tab, Alt+Esc, Ctrl+Esc, Ctrl+Shift+Esc, Alt+F4) are swallowed; if focus is lost the window takes it back.
///  • Allow-list mode (SEditorTeacher.exe is running on this PC): not topmost and switching keys work, but only the teacher app may take focus –
///    any other window that comes to the front is minimized and the editor is re-activated.
/// Keys are never recorded and nothing is captured. Ctrl+Alt+Del cannot be blocked by design.
/// </summary>
public sealed class Kiosk
{
    public bool Engaged { get; private set; }
    public Action<bool>? OnAway;
    const string TeacherProcess = "SEditorTeacher";

    readonly Window win;
    IntPtr hook = IntPtr.Zero;
    LowLevelKeyboardProc? proc;      // keep a reference so the delegate is not collected
    WindowStyle oldStyle; ResizeMode oldResize; WindowState oldState; bool oldTopmost;
    bool away; volatile bool relaxed;
    readonly DispatcherTimer modeTimer = new() { Interval = TimeSpan.FromSeconds(2) };

    public Kiosk(Window w) { win = w; modeTimer.Tick += (_, _) => RefreshMode(); }

    static bool TeacherRunning() { try { return Process.GetProcessesByName(TeacherProcess).Length > 0; } catch { return false; } }

    public void Engage()
    {
        if (Engaged) return;
        Engaged = true;
        oldStyle = win.WindowStyle; oldResize = win.ResizeMode; oldState = win.WindowState; oldTopmost = win.Topmost;
        win.WindowState = WindowState.Normal;
        win.WindowStyle = WindowStyle.None; win.ResizeMode = ResizeMode.NoResize;
        win.WindowState = WindowState.Maximized;
        RefreshMode();
        win.Activate();
        win.Deactivated += OnDeactivated; win.Activated += OnActivated;
        proc = HookProc;
        using var cur = Process.GetCurrentProcess(); using var mod = cur.MainModule!;
        hook = SetWindowsHookEx(WH_KEYBOARD_LL, proc, GetModuleHandle(mod.ModuleName), 0);
        modeTimer.Start();
    }

    public void Disengage()
    {
        if (!Engaged) return;
        Engaged = false; modeTimer.Stop();
        if (hook != IntPtr.Zero) { UnhookWindowsHookEx(hook); hook = IntPtr.Zero; }
        win.Deactivated -= OnDeactivated; win.Activated -= OnActivated;
        win.Topmost = oldTopmost; win.WindowState = WindowState.Normal;
        win.WindowStyle = oldStyle; win.ResizeMode = oldResize; win.WindowState = oldState;
        if (away) { away = false; OnAway?.Invoke(false); }
    }

    void RefreshMode() { relaxed = TeacherRunning(); win.Topmost = !relaxed; }

    static string? ForegroundProcessName()
    {
        try { var h = GetForegroundWindow(); if (h == IntPtr.Zero) return null; GetWindowThreadProcessId(h, out var pid); return Process.GetProcessById((int)pid).ProcessName; }
        catch { return null; }
    }

    void OnDeactivated(object? s, EventArgs e)
    {
        if (!Engaged) return;
        win.Dispatcher.BeginInvoke(DispatcherPriority.Background, new Action(() =>
        {
            if (!Engaged) return;
            var fg = ForegroundProcessName();
            if (relaxed && string.Equals(fg, TeacherProcess, StringComparison.OrdinalIgnoreCase)) return;        // the teacher app is allowed
            if (!away) { away = true; OnAway?.Invoke(true); }
            if (relaxed && fg != null && !string.Equals(fg, Process.GetCurrentProcess().ProcessName, StringComparison.OrdinalIgnoreCase))
            { var h = GetForegroundWindow(); if (h != IntPtr.Zero) ShowWindow(h, SW_MINIMIZE); }                   // send the other window away …
            win.Activate(); win.Focus();                                                                          // … and take focus back
        }));
    }
    void OnActivated(object? s, EventArgs e) { if (Engaged && away) { away = false; OnAway?.Invoke(false); } }

    IntPtr HookProc(int code, IntPtr wParam, IntPtr lParam)
    {
        if (code >= 0 && !relaxed)       // in allow-list mode switching keys work; focus is policed in OnDeactivated instead
        {
            var k = Marshal.PtrToStructure<KBDLLHOOKSTRUCT>(lParam);
            bool alt = (k.flags & 0x20) != 0;
            bool ctrl = (GetAsyncKeyState(0x11) & 0x8000) != 0;
            bool block =
                k.vkCode is 0x5B or 0x5C                                  // Windows keys
                || (alt && k.vkCode is 0x09 or 0x1B or 0x73)              // Alt+Tab, Alt+Esc, Alt+F4
                || (ctrl && k.vkCode == 0x1B);                            // Ctrl+Esc, Ctrl+Shift+Esc
            if (block) return (IntPtr)1;
        }
        return CallNextHookEx(hook, code, wParam, lParam);
    }

    const int WH_KEYBOARD_LL = 13, SW_MINIMIZE = 6;
    delegate IntPtr LowLevelKeyboardProc(int nCode, IntPtr wParam, IntPtr lParam);
    [StructLayout(LayoutKind.Sequential)] struct KBDLLHOOKSTRUCT { public uint vkCode, scanCode, flags, time; public IntPtr dwExtraInfo; }
    [DllImport("user32.dll", SetLastError = true)] static extern IntPtr SetWindowsHookEx(int idHook, LowLevelKeyboardProc lpfn, IntPtr hMod, uint dwThreadId);
    [DllImport("user32.dll", SetLastError = true)] static extern bool UnhookWindowsHookEx(IntPtr hhk);
    [DllImport("user32.dll")] static extern IntPtr CallNextHookEx(IntPtr hhk, int nCode, IntPtr wParam, IntPtr lParam);
    [DllImport("user32.dll")] static extern short GetAsyncKeyState(int vKey);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);
    [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern IntPtr GetModuleHandle(string lpModuleName);
}
