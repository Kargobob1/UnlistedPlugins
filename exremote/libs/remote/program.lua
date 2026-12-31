return [===[
/* 2>nul
@echo off
cls
title ExRemote
set "APP=%LOCALAPPDATA%\ExRemote"
set "CSC=%WINDIR%\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
if not exist "%CSC%" set "CSC=%WINDIR%\Microsoft.NET\Framework\v4.0.30319\csc.exe"
if not exist "%CSC%" echo The .NET Framework 4 is missing. Windows 10 and 11 normally have it. & pause & exit /b 1
if not exist "%APP%" mkdir "%APP%"
if exist "%APP%\ExRemote.exe" start "" /wait "%APP%\ExRemote.exe" --quit
echo Preparing ExRemote, one moment...
"%CSC%" /nologo /target:winexe /optimize /codepage:65001 /out:"%APP%\ExRemote.exe" /r:System.Web.Extensions.dll /r:System.Security.dll /r:System.Windows.Forms.dll /r:System.Drawing.dll "%~f0"
if errorlevel 1 echo. & echo ExRemote could not be prepared. Please report the lines above. & pause & exit /b 1
start "" "%APP%\ExRemote.exe" --folder "%~dp0."
exit /b 0
*/
using System;
using System.Collections;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Web.Script.Serialization;
using System.Windows.Forms;
using Microsoft.Win32;
using Map = System.Collections.Generic.Dictionary<string, object>;

[assembly: System.Reflection.AssemblyTitle("ExRemote")]
[assembly: System.Reflection.AssemblyVersion("1.0.3.0")]

static class J
{
    public static string Write(object o) { return new JavaScriptSerializer { MaxJsonLength = 4000000 }.Serialize(o); }
    public static object Read(string s) { try { return new JavaScriptSerializer { MaxJsonLength = 4000000 }.DeserializeObject(s); } catch (Exception) { return null; } }
    public static object Get(object m, string key) { var d = m as Map; object v; return d != null && d.TryGetValue(key, out v) ? v : null; }
    public static string Str(object m, string key) { var v = Get(m, key); return v == null || v is Map || v is object[] ? null : Convert.ToString(v, System.Globalization.CultureInfo.InvariantCulture); }
    public static bool Yes(object m, string key) { var v = Get(m, key); return v is bool && (bool)v; }
    public static double Num(object m, string key, double none) { double d; return double.TryParse(Str(m, key), System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out d) ? d : none; }
    public static object[] List(object m, string key) { return Get(m, key) as object[] ?? new object[0]; }
    public static Map Make(params object[] pairs) { var m = new Map(); for (int i = 0; i < pairs.Length; i += 2) m[(string)pairs[i]] = pairs[i + 1]; return m; }
}

static class Settings
{
    static readonly object gate = new object();
    static Map data = new Map();
    public static string Folder;

    static string File_ { get { return Path.Combine(Folder, "settings.json"); } }
    public static void Load(string folder)
    {
        Folder = folder;
        Directory.CreateDirectory(folder);
        try { if (File.Exists(File_)) data = J.Read(File.ReadAllText(File_)) as Map ?? new Map(); } catch (IOException) { }
    }
    static void Save()
    {
        var temp = File_ + ".new";
        File.WriteAllText(temp, J.Write(data));
        if (File.Exists(File_)) File.Replace(temp, File_, null); else File.Move(temp, File_);
    }
    public static string Get(string key) { lock (gate) return J.Str(data, key) ?? ""; }
    public static bool On(string key, bool none) { lock (gate) { var v = J.Get(data, key); return v is bool ? (bool)v : none; } }
    public static void Set(string key, object value) { lock (gate) { if (value == null) data.Remove(key); else data[key] = value; Save(); } }
    public static string Secret(string key)
    {
        var v = Get(key);
        if (v == "") return "";
        try { return Encoding.UTF8.GetString(ProtectedData.Unprotect(Convert.FromBase64String(v), null, DataProtectionScope.CurrentUser)); }
        catch (Exception) { return ""; }
    }
    public static void SetSecret(string key, string value)
    {
        Set(key, string.IsNullOrEmpty(value) ? null : Convert.ToBase64String(ProtectedData.Protect(Encoding.UTF8.GetBytes(value), null, DataProtectionScope.CurrentUser)));
    }
    public static List<Map> Phones() { lock (gate) return J.List(data, "phones").OfType<Map>().ToList(); }
    public static void SetPhones(List<Map> phones) { Set("phones", phones.Cast<object>().ToArray()); }
}

class Order { public string Id, What, Text; public bool Sent, Done, Ok; public DateTime At = DateTime.UtcNow; }

static class Hub
{
    public const string Version = "1.0.3";
    const int Forgotten = 40;
    public static int Silent = 45;
    static readonly object gate = new object();
    static readonly List<Map> log = new List<Map>();
    static readonly List<Order> orders = new List<Order>();
    static readonly HashSet<string> Known = new HashSet<string> { "run", "stop", "hideout", "revive", "login", "logout", "auto_on", "auto_off" };
    static Map state = new Map();
    static DateTime seen = DateTime.MinValue, focused = DateTime.MinValue;
    static string session = "";
    static volatile string front = "";
    static double news;
    static bool up, lost;
    static int number;

    public static bool Up { get { lock (gate) return up; } }

    static void Note(string level, string text, bool tell)
    {
        lock (gate)
        {
            log.Insert(0, J.Make("at", Now(), "level", level, "text", text));
            if (log.Count > 100) log.RemoveAt(log.Count - 1);
        }
        if (tell) Chat.Tell((level == "warning" ? "\u26A0\uFE0F " : level == "good" ? "\u2705 " : "") + text, level == "warning" && Settings.On("picture", false));
    }
    public static long Now() { return (long)(DateTime.UtcNow - new DateTime(1970, 1, 1)).TotalSeconds; }

    public static Map Receive(Map m)
    {
        var arrived = new List<object>();
        var send = new List<object>();
        var fresh = new List<Map>();
        bool back = false;
        double have;
        lock (gate)
        {
            state = m;
            seen = DateTime.UtcNow;
            if (!up) { up = true; back = lost; lost = false; }
            if (J.Str(m, "session") != session) { session = J.Str(m, "session"); news = 0; foreach (var o in orders) if (o.Sent && !o.Done) Finish(o, false, "The plugin was restarted"); }
            foreach (var n in J.List(m, "news").OfType<Map>())
                if (J.Num(n, "n", 0) > news) { news = J.Num(n, "n", 0); fresh.Add(n); }
            have = news;
            foreach (var d in J.List(m, "done"))
            {
                var id = J.Str(d, "id");
                arrived.Add(id);
                var o = orders.Find(x => x.Id == id);
                if (o != null && !o.Done) Finish(o, J.Yes(d, "ok"), J.Str(d, "text"));
            }
            foreach (var o in orders) if (!o.Sent && !o.Done) { o.Sent = true; send.Add(J.Make("id", o.Id, "what", o.What)); }
        }
        if (back) Note("good", "The game is connected again", true);
        foreach (var n in fresh)
        {
            var level = J.Str(n, "level") ?? "info";
            Note(level, J.Str(n, "text") ?? "", level != "info" || Settings.On("everything", false));
        }
        var focus = J.Str(m, "focus");
        if (focus == null) front = "";
        else if (focus == "auto" && Game.IdleSeconds() <= 60) front = "Somebody is using the PC";
        else if (DateTime.UtcNow - focused > TimeSpan.FromSeconds(3))
        {
            focused = DateTime.UtcNow;
            ThreadPool.QueueUserWorkItem(delegate { front = Game.Focus(); });
        }
        return J.Make("news", have, "done", arrived, "orders", send, "url", Web.Address, "telegram", Telegram.Ready, "discord", Discord.Ready, "version", Version, "front", front);
    }

    static void Finish(Order o, bool ok, string text) { o.Done = true; o.Ok = ok; o.Text = text ?? ""; Monitor.PulseAll(gate); }

    public static Order Give(string what)
    {
        if (!Known.Contains(what)) return null;
        lock (gate)
        {
            var o = new Order { Id = "o" + ++number, What = what };
            if (!up) { o.Done = true; o.Text = "The game is not connected"; }
            orders.Add(o);
            if (orders.Count > 30) orders.RemoveAt(0);
            return o;
        }
    }
    public static bool Wait(Order o, int seconds)
    {
        var end = DateTime.UtcNow.AddSeconds(seconds);
        lock (gate) while (!o.Done) { var left = end - DateTime.UtcNow; if (left <= TimeSpan.Zero) return false; Monitor.Wait(gate, left); }
        return true;
    }

    public static Map View()
    {
        lock (gate)
        {
            var v = J.Make("connected", up, "now", Now(), "log", log.Take(60).ToArray(),
                "orders", orders.Skip(Math.Max(0, orders.Count - 6)).Select(o => J.Make("id", o.Id, "what", o.What, "done", o.Done, "ok", o.Ok, "text", o.Text)).ToArray());
            foreach (var key in new[] { "where", "name", "level", "life", "area", "bot", "wanted", "auto", "login", "problem" }) v[key] = J.Get(state, key);
            return v;
        }
    }

    public static string Where(Map v)
    {
        if (!J.Yes(v, "connected")) return "Not connected";
        switch (J.Str(v, "where"))
        {
            case "login": return "At the login screen";
            case "characters": return "At the character selection";
            case "loading": return "Loading";
            case "game": return J.Yes(v, "problem") ? "Needs you" : J.Yes(J.Get(v, "bot"), "running") ? "Playing" : "In the game, bot stopped";
        }
        return "Unknown screen";
    }
    public static string Words()
    {
        var v = View();
        var bot = J.Get(v, "bot");
        var s = Where(v);
        if (J.Str(v, "name") != null) s += "\n" + J.Str(v, "name") + ", level " + J.Str(v, "level");
        if (!J.Yes(v, "connected")) return s;
        if (J.Str(v, "area") != null) s += "\n" + J.Str(v, "area") + ", life " + Math.Round(J.Num(v, "life", 0)) + "%";
        s += "\nBot: " + (bot == null ? "Pinguu-Pilot is not on" : (J.Yes(bot, "running") ? "running" : "stopped") + "\n" + J.Str(bot, "status"));
        if (J.Str(v, "login") != null) s += "\nLogin: " + J.Str(v, "login");
        return s;
    }

    public static void Watchdog()
    {
        var awake = DateTime.MinValue;
        while (true)
        {
            Thread.Sleep(1000);
            try
            {
                bool gone = false, cared, running;
                lock (gate)
                {
                    running = J.Yes(J.Get(state, "bot"), "running");
                    cared = running || J.Yes(state, "wanted");
                    if (up && (DateTime.UtcNow - seen).TotalSeconds > Silent) { up = false; gone = true; lost = cared; }
                    foreach (var o in orders) if (!o.Done && (DateTime.UtcNow - o.At).TotalSeconds > Forgotten) Finish(o, false, "No answer from the game");
                    running = running && up;
                }
                if (gone) Note("warning", !Game.Runs() ? "The game is closed or has crashed" : Game.Hangs() ? "The game is frozen" : "The game runs, but the plugin does not answer. Is Unlisted still on?", cared);
                if (running && DateTime.UtcNow - awake > TimeSpan.FromSeconds(30)) { awake = DateTime.UtcNow; Game.KeepAwake(); }
            }
            catch (Exception e) { Program.Report(e); }
        }
    }
}

static class Game
{
    [StructLayout(LayoutKind.Sequential)] struct RECT { public int L, T, R, B; }
    [StructLayout(LayoutKind.Sequential)] struct POINT { public int X, Y; }
    [StructLayout(LayoutKind.Sequential)] struct LASTINPUT { public int Size; public uint Time; }
    [StructLayout(LayoutKind.Sequential)] struct MOUSEINPUT { public int X, Y; public uint Data, Flags, Time; public IntPtr Extra; }
    [StructLayout(LayoutKind.Sequential)] struct KEYBDINPUT { public ushort Vk, Scan; public uint Flags, Time; public IntPtr Extra; }
    [StructLayout(LayoutKind.Explicit)] struct UNION { [FieldOffset(0)] public MOUSEINPUT Mouse; [FieldOffset(0)] public KEYBDINPUT Key; }
    [StructLayout(LayoutKind.Sequential)] struct INPUT { public uint Type; public UNION U; }
    delegate bool EnumProc(IntPtr w, IntPtr p);

    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc f, IntPtr p);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr w);
    [DllImport("user32.dll")] static extern bool IsIconic(IntPtr w);
    [DllImport("user32.dll")] static extern bool IsHungAppWindow(IntPtr w);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr w, out uint pid);
    [DllImport("user32.dll")] static extern bool GetClientRect(IntPtr w, out RECT r);
    [DllImport("user32.dll")] static extern bool ClientToScreen(IntPtr w, ref POINT p);
    [DllImport("user32.dll")] static extern IntPtr WindowFromPoint(POINT p);
    [DllImport("user32.dll")] static extern IntPtr GetAncestor(IntPtr w, uint how);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr w);
    [DllImport("user32.dll")] static extern bool BringWindowToTop(IntPtr w);
    [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr w, int how);
    [DllImport("user32.dll")] static extern bool AttachThreadInput(uint a, uint b, bool on);
    [DllImport("user32.dll")] static extern bool PrintWindow(IntPtr w, IntPtr dc, uint flags);
    [DllImport("user32.dll")] static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] static extern uint SendInput(uint n, INPUT[] i, int size);
    [DllImport("user32.dll")] static extern uint MapVirtualKey(uint code, uint type);
    [DllImport("user32.dll")] static extern bool GetLastInputInfo(ref LASTINPUT i);
    [DllImport("user32.dll", SetLastError = true)] static extern IntPtr OpenInputDesktop(uint flags, bool inherit, uint access);
    [DllImport("user32.dll")] static extern bool CloseDesktop(IntPtr d);
    [DllImport("kernel32.dll")] static extern uint GetCurrentThreadId();
    [DllImport("kernel32.dll")] static extern uint SetThreadExecutionState(uint s);
    [DllImport("kernel32.dll")] static extern IntPtr OpenProcess(uint access, bool inherit, uint pid);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    [DllImport("advapi32.dll")] static extern bool OpenProcessToken(IntPtr p, uint access, out IntPtr token);

    public static string Exe = "pathofexile";
    static readonly object gate = new object();
    static byte[] last;
    static DateTime lastAt = DateTime.MinValue;

    static HashSet<uint> Processes()
    {
        var ids = new HashSet<uint>();
        foreach (var p in Process.GetProcesses()) { if (p.ProcessName.StartsWith(Exe, StringComparison.OrdinalIgnoreCase)) ids.Add((uint)p.Id); p.Dispose(); }
        return ids;
    }
    public static bool Runs() { return Processes().Count > 0; }

    static IntPtr Find()
    {
        var ids = Processes();
        IntPtr best = IntPtr.Zero;
        long size = 0;
        if (ids.Count > 0) EnumWindows(delegate(IntPtr w, IntPtr p)
        {
            uint pid; RECT r;
            GetWindowThreadProcessId(w, out pid);
            if (!ids.Contains(pid) || !IsWindowVisible(w)) return true;
            GetClientRect(w, out r);
            long s = IsIconic(w) ? 1 : (long)r.R * r.B;
            if (s > size) { size = s; best = w; }
            return true;
        }, IntPtr.Zero);
        return best;
    }
    public static bool Hangs() { var w = Find(); return w != IntPtr.Zero && IsHungAppWindow(w); }

    static uint person, ownFrom, ownTo;
    static bool own;
    public static double IdleSeconds()
    {
        var i = new LASTINPUT { Size = Marshal.SizeOf(typeof(LASTINPUT)) };
        if (!GetLastInputInfo(ref i)) return 0;
        if (!own || unchecked(i.Time - ownFrom) > unchecked(ownTo - ownFrom)) person = i.Time;
        return unchecked((uint)Environment.TickCount - person) / 1000.0;
    }
    public static void KeepAwake() { SetThreadExecutionState(1 | 2); }

    static bool Locked() { var d = OpenInputDesktop(0, false, 0x100); if (d == IntPtr.Zero) return true; CloseDesktop(d); return false; }
    static bool OutOfReach(IntPtr w)
    {
        uint pid; IntPtr token;
        GetWindowThreadProcessId(w, out pid);
        var p = OpenProcess(0x1000, false, pid);
        if (p == IntPtr.Zero) return true;
        bool ok = OpenProcessToken(p, 8, out token);
        if (ok) CloseHandle(token);
        CloseHandle(p);
        return !ok;
    }

    public static string Focus()
    {
        lock (gate)
        {
            var w = Find();
            if (w == IntPtr.Zero) return "The game is not running";
            if (Locked()) return "The PC is locked";
            if (GetForegroundWindow() == w) return "";
            if (IsIconic(w)) ShowWindow(w, 9);
            Send(Key(0xE8, false), Key(0xE8, true));
            uint pid, me = GetCurrentThreadId(), other = GetWindowThreadProcessId(GetForegroundWindow(), out pid);
            bool tied = other != 0 && other != me && AttachThreadInput(me, other, true);
            BringWindowToTop(w);
            SetForegroundWindow(w);
            if (tied) AttachThreadInput(me, other, false);
            for (int i = 0; i < 20; i++) { if (GetForegroundWindow() == w) return ""; Thread.Sleep(50); }
            return OutOfReach(w) ? "The game runs as administrator, so ExRemote has to as well" : "The game window did not come to the front";
        }
    }

    static INPUT Key(ushort vk, bool release) { var i = new INPUT { Type = 1 }; i.U.Key = new KEYBDINPUT { Vk = vk, Scan = (ushort)MapVirtualKey(vk, 0), Flags = release ? 2u : 0u }; return i; }
    static INPUT Mouse(uint flags) { var i = new INPUT { Type = 0 }; i.U.Mouse = new MOUSEINPUT { Flags = flags }; return i; }
    static void Send(params INPUT[] list)
    {
        IdleSeconds();
        uint from = (uint)Environment.TickCount;
        foreach (var i in list) { SendInput(1, new[] { i }, Marshal.SizeOf(typeof(INPUT))); Thread.Sleep(40); }
        ownFrom = from;
        ownTo = (uint)Environment.TickCount;
        own = true;
    }

    static readonly Dictionary<string, ushort> Keys_ = new Dictionary<string, ushort> { { "enter", 0x0D }, { "escape", 0x1B }, { "space", 0x20 } };
    public static string Press(string key)
    {
        ushort vk;
        if (key == null || !Keys_.TryGetValue(key, out vk)) return "Unknown key";
        var why = Focus();
        if (why == "") Send(Key(vk, false), Key(vk, true));
        return why;
    }
    public static string Tap(double x, double y)
    {
        if (!(x >= 0 && x <= 1 && y >= 0 && y <= 1)) return "Outside the picture";
        var why = Focus();
        if (why != "") return why;
        var w = Find();
        RECT r;
        GetClientRect(w, out r);
        var p = new POINT { X = Math.Min(r.R - 1, (int)(x * r.R)), Y = Math.Min(r.B - 1, (int)(y * r.B)) };
        ClientToScreen(w, ref p);
        if (GetAncestor(WindowFromPoint(p), 2) != w) return "Another window is over that point";
        SetCursorPos(p.X, p.Y);
        Thread.Sleep(80);
        Send(Mouse(2), Mouse(4));
        return "";
    }

    public static byte[] Picture(int width, out string why)
    {
        lock (gate)
        {
            why = "";
            if (last != null && (DateTime.UtcNow - lastAt).TotalMilliseconds < 300) return last;
            last = null;
            var w = Find();
            RECT r;
            if (w == IntPtr.Zero) { why = "The game is not running"; return null; }
            if (IsIconic(w)) { why = "The game is minimised"; return null; }
            if (Locked()) { why = "The PC is locked"; return null; }
            if (!GetClientRect(w, out r) || r.R < 50 || r.B < 50) { why = "The game shows no picture"; return null; }
            using (var full = new Bitmap(r.R, r.B, PixelFormat.Format32bppRgb))
            {
                using (var g = Graphics.FromImage(full))
                {
                    var dc = g.GetHdc();
                    bool ok = PrintWindow(w, dc, 3);
                    g.ReleaseHdc(dc);
                    if (!ok) { why = "The game gave no picture"; return null; }
                }
                int height = Math.Max(1, (int)((long)width * r.B / r.R));
                using (var small = new Bitmap(width, height, PixelFormat.Format24bppRgb))
                using (var stream = new MemoryStream())
                using (var quality = new EncoderParameters(1))
                {
                    using (var g = Graphics.FromImage(small)) { g.InterpolationMode = InterpolationMode.HighQualityBilinear; g.PixelOffsetMode = PixelOffsetMode.HighQuality; g.DrawImage(full, 0, 0, width, height); }
                    quality.Param[0] = new EncoderParameter(System.Drawing.Imaging.Encoder.Quality, 62L);
                    small.Save(stream, ImageCodecInfo.GetImageEncoders().First(c => c.MimeType == "image/jpeg"), quality);
                    last = stream.ToArray();
                    lastAt = DateTime.UtcNow;
                    return last;
                }
            }
        }
    }
}

static class Call
{
    public static string TelegramBase = "https://api.telegram.org", DiscordBase = "https://discord.com/api/v10";

    public static int Json(string method, string url, object body, string token, int seconds, out string answer)
    {
        return Send(method, url, body == null ? null : Encoding.UTF8.GetBytes(J.Write(body)), "application/json", token, seconds, out answer);
    }
    public static int Form(string url, Map fields, string fileField, byte[] file, string token, out string answer)
    {
        var mark = "----ExRemote" + Guid.NewGuid().ToString("N");
        using (var m = new MemoryStream())
        {
            Action<string> put = delegate(string s) { var b = Encoding.UTF8.GetBytes(s); m.Write(b, 0, b.Length); };
            foreach (var f in fields) put("--" + mark + "\r\nContent-Disposition: form-data; name=\"" + f.Key + "\"\r\n\r\n" + f.Value + "\r\n");
            put("--" + mark + "\r\nContent-Disposition: form-data; name=\"" + fileField + "\"; filename=\"game.jpg\"\r\nContent-Type: image/jpeg\r\n\r\n");
            m.Write(file, 0, file.Length);
            put("\r\n--" + mark + "--\r\n");
            return Send("POST", url, m.ToArray(), "multipart/form-data; boundary=" + mark, token, 30, out answer);
        }
    }
    static int Send(string method, string url, byte[] body, string type, string token, int seconds, out string answer)
    {
        answer = "";
        try
        {
            var r = (HttpWebRequest)WebRequest.Create(url);
            r.Method = method;
            r.Timeout = r.ReadWriteTimeout = seconds * 1000;
            r.AllowAutoRedirect = false;
            r.UserAgent = "DiscordBot (https://discord.com, 1.0)";
            if (token != null) r.Headers["Authorization"] = "Bot " + token;
            if (body != null) { r.ContentType = type; r.ContentLength = body.Length; using (var s = r.GetRequestStream()) s.Write(body, 0, body.Length); }
            using (var a = (HttpWebResponse)r.GetResponse()) return Read(a, out answer);
        }
        catch (WebException e) { var a = e.Response as HttpWebResponse; if (a == null) return 0; using (a) return Read(a, out answer); }
        catch (IOException) { return 0; }
        catch (UriFormatException) { return 0; }
    }
    static int Read(HttpWebResponse a, out string answer) { using (var s = new StreamReader(a.GetResponseStream(), Encoding.UTF8)) answer = s.ReadToEnd(); return (int)a.StatusCode; }
    public static int PauseFrom(string answer) { var m = J.Read(answer); return (int)Math.Ceiling(Math.Max(J.Num(m, "retry_after", 0), J.Num(J.Get(m, "parameters"), "retry_after", 0))); }
}

class Outbox
{
    class Letter { public string Text; public byte[] Picture; public DateTime At = DateTime.UtcNow; }
    readonly Queue<Letter> letters = new Queue<Letter>();
    readonly Func<string, byte[], int> send;
    public Outbox(Func<string, byte[], int> send) { this.send = send; Program.Background(Run); }
    public void Add(string text, byte[] picture) { lock (letters) { if (letters.Count < 50) letters.Enqueue(new Letter { Text = text.Length > 1900 ? text.Substring(0, 1900) : text, Picture = picture }); Monitor.Pulse(letters); } }
    void Run()
    {
        while (true)
        {
            Letter l;
            lock (letters) { while (letters.Count == 0) Monitor.Wait(letters); l = letters.Peek(); }
            int wait = DateTime.UtcNow - l.At > TimeSpan.FromMinutes(30) ? -1 : send(l.Text, l.Picture);
            if (wait > 0) { Thread.Sleep(Math.Min(wait, 120) * 1000); continue; }
            lock (letters) letters.Dequeue();
        }
    }
}

static class Chat
{
    public static void Tell(string text, bool withPicture)
    {
        ThreadPool.QueueUserWorkItem(delegate
        {
            string why;
            var picture = withPicture ? Game.Picture(1280, out why) : null;
            if (Telegram.Ready) Telegram.Out.Add(text, picture);
            if (Discord.Ready) Discord.Out.Add(text, picture);
        });
    }

    const string Help = "status - what is going on\npicture - the game right now\nrun - start the bot\nstop - stop the bot\nhideout, revive\nlogin, logout\nauto on, auto off - log back in by itself\ncode - open the page on another PC or phone";
    static readonly Dictionary<string, string> Words = new Dictionary<string, string> {
        { "run", "run" }, { "start bot", "run" }, { "stop", "stop" }, { "stop bot", "stop" }, { "hideout", "hideout" }, { "revive", "revive" }, { "login", "login" }, { "log in", "login" },
        { "logout", "logout" }, { "log out", "logout" }, { "auto on", "auto_on" }, { "auto off", "auto_off" } };

    public static void Answer(string text, Action<string, byte[]> reply)
    {
        text = Regex.Replace(Regex.Replace(text.Trim().ToLowerInvariant(), "^[/!]", ""), "@\\w+", "").Replace('_', ' ').Trim();
        if (text == "status") { reply(Hub.Words(), null); return; }
        if (text == "picture") { string why; var p = Game.Picture(1280, out why); reply(p == null ? why : "", p); return; }
        if (text == "code") { reply("Code: " + Web.NewCode() + "\nIt works once, for ten minutes. Open this on the other device:\n" + Web.FarAddress, null); return; }
        string what;
        if (!Words.TryGetValue(text, out what)) { reply(Help, null); return; }
        var o = Hub.Give(what);
        bool done = Hub.Wait(o, 45);
        reply((done && o.Ok ? "\u2705 " : "\u274C ") + (done ? o.Text : "No answer from the game"), null);
    }
}

static class Telegram
{
    public static readonly Outbox Out = new Outbox(Send);
    public static string Name = "", Problem = "", Code = NewCode();
    static int turn;

    static string Token { get { return Settings.Secret("telegram_token"); } }
    static string ChatId { get { return Settings.Get("telegram_chat"); } }
    public static bool Ready { get { return Settings.Get("telegram_token") != "" && ChatId != ""; } }
    public static string Link { get { return Name == "" ? "" : "https://t.me/" + Name + "?start=" + Code; } }
    static string NewCode() { return Web.Digits(12); }
    static string Url(string what) { return Call.TelegramBase + "/bot" + Token + "/" + what; }

    public static string Connect(string token)
    {
        token = (token ?? "").Trim();
        if (!Regex.IsMatch(token, "^\\d{5,15}:[A-Za-z0-9_-]{30,60}$")) return "That does not look like a bot token. It has the form 123456789:AAE...";
        string a;
        int s = Call.Json("GET", Call.TelegramBase + "/bot" + token + "/getMe", null, null, 15, out a);
        if (s != 200) return s == 0 ? "Telegram did not answer" : "Telegram does not know this token";
        Settings.SetSecret("telegram_token", token);
        Settings.Set("telegram_chat", null);
        Name = J.Str(J.Get(J.Read(a), "result"), "username") ?? "";
        Code = NewCode();
        Problem = "";
        Interlocked.Increment(ref turn);
        return "";
    }
    public static void Off() { Settings.SetSecret("telegram_token", null); Settings.Set("telegram_chat", null); Name = Problem = ""; Interlocked.Increment(ref turn); }

    static readonly Map Buttons = J.Make("keyboard", new object[] { new object[] { "Status", "Picture" }, new object[] { "Start bot", "Stop bot" }, new object[] { "Hideout", "Log in", "Log out" } }, "resize_keyboard", true, "is_persistent", true);

    static int Send(string text, byte[] picture)
    {
        if (!Ready) return -1;
        string a;
        int s = picture == null ? Call.Json("POST", Url("sendMessage"), J.Make("chat_id", ChatId, "text", text == "" ? "-" : text, "reply_markup", Buttons), null, 20, out a)
            : Call.Form(Url("sendPhoto"), J.Make("chat_id", ChatId, "caption", text.Length > 1000 ? text.Substring(0, 1000) : text), "photo", picture, null, out a);
        if (s == 200) { Problem = ""; return 0; }
        if (s == 0 || s >= 500) return 20;
        if (s == 429) return Math.Max(1, Call.PauseFrom(a));
        Problem = s == 401 ? "Telegram does not accept the token any more" : s == 403 ? "You blocked the bot in Telegram" : "Telegram refused a message (" + s + ")";
        return -1;
    }

    public static void Run()
    {
        long offset = 0;
        int mine = -1;
        while (true)
        {
            if (Settings.Get("telegram_token") == "") { Thread.Sleep(1000); continue; }
            if (mine != turn) { mine = turn; offset = 0; }
            string a;
            if (Name == "" && Call.Json("GET", Url("getMe"), null, null, 15, out a) == 200) Name = J.Str(J.Get(J.Read(a), "result"), "username") ?? "";
            int s = Call.Json("POST", Url("getUpdates"), J.Make("offset", offset, "timeout", 25, "allowed_updates", new object[] { "message" }), null, 35, out a);
            if (mine != turn) continue;
            if (s != 200)
            {
                if (s == 401 || s == 404) Problem = "Telegram does not accept the token any more";
                if (s == 409) Problem = "Another program is reading this bot's messages";
                Thread.Sleep(s == 429 ? 1000 * Math.Max(1, Call.PauseFrom(a)) : s == 0 ? 5000 : 15000);
                continue;
            }
            Problem = "";
            foreach (var u in J.List(J.Read(a), "result"))
            {
                offset = Math.Max(offset, (long)J.Num(u, "update_id", 0) + 1);
                var m = J.Get(u, "message");
                var text = J.Str(m, "text");
                var chat = J.Str(J.Get(m, "chat"), "id");
                if (text == null || chat == null || J.Str(J.Get(m, "chat"), "type") != "private") continue;
                if (text == "/start " + Code)
                {
                    Settings.Set("telegram_chat", chat);
                    Code = NewCode();
                    Out.Add("Connected. Warnings come here, and the buttons below control the bot.", null);
                    continue;
                }
                if (chat != ChatId || Hub.Now() - (long)J.Num(m, "date", 0) > 120) continue;
                ThreadPool.QueueUserWorkItem(delegate { Program.Try(delegate { Chat.Answer(text, Out.Add); }); });
            }
        }
    }
}

static class Discord
{
    public static readonly Outbox Out = new Outbox(Send);
    public static string Problem = "";
    static string channel = "";
    static int turn;

    static string Token { get { return Settings.Secret("discord_token"); } }
    static string User { get { return Settings.Get("discord_user"); } }
    public static bool HasBot { get { return Settings.Get("discord_token") != "" && User != ""; } }
    public static bool HasHook { get { return Settings.Get("discord_hook") != ""; } }
    public static bool Ready { get { return HasBot || HasHook; } }
    static readonly Map NoPings = J.Make("parse", new object[0]);

    public static string ConnectHook(string url)
    {
        url = (url ?? "").Trim();
        if (!Regex.IsMatch(url, "^https://(\\w+\\.)?(discord|discordapp)\\.com/api/(v\\d+/)?webhooks/\\d+/[\\w-]+$")) return "That is not a Discord webhook address. It starts with https://discord.com/api/webhooks/";
        string a;
        var path = Regex.Replace(url, "^https://[^/]+/api/(v\\d+/)?", "/");
        int s = Call.Json("GET", Call.DiscordBase + path, null, null, 15, out a);
        if (s != 200) return s == 0 ? "Discord did not answer" : "Discord does not know this webhook";
        Settings.SetSecret("discord_hook", path);
        Problem = "";
        return "";
    }
    public static string ConnectBot(string token, string user)
    {
        token = (token ?? "").Trim();
        user = (user ?? "").Trim();
        if (!Regex.IsMatch(token, "^[\\w-]+\\.[\\w-]+\\.[\\w-]+$")) return "That does not look like a bot token";
        if (!Regex.IsMatch(user, "^\\d{15,21}$")) return "Your user ID is a number with about 18 digits";
        string a;
        int s = Call.Json("POST", Call.DiscordBase + "/users/@me/channels", J.Make("recipient_id", user), token, 15, out a);
        if (s != 200) return s == 0 ? "Discord did not answer" : s == 401 ? "Discord does not know this token" : "Discord does not let the bot write to you. Is it on a server you are on, and is the ID yours?";
        var c = J.Str(J.Read(a), "id") ?? "";
        s = Call.Json("POST", Call.DiscordBase + "/channels/" + c + "/messages", J.Make("content", "Connected. Warnings come here. Write \"help\" to see what you can tell me.", "allowed_mentions", NoPings), token, 15, out a);
        if (s != 200) return "Discord does not let the bot write to you. Allow direct messages from members of the server you share with it.";
        Settings.SetSecret("discord_token", token);
        Settings.Set("discord_user", user);
        channel = c;
        Problem = "";
        Interlocked.Increment(ref turn);
        return "";
    }
    public static void HookOff() { Settings.SetSecret("discord_hook", null); Problem = ""; }
    public static void BotOff() { Settings.SetSecret("discord_token", null); Settings.Set("discord_user", null); channel = Problem = ""; Interlocked.Increment(ref turn); }

    static bool Open()
    {
        if (channel != "") return true;
        string a;
        int s = Call.Json("POST", Call.DiscordBase + "/users/@me/channels", J.Make("recipient_id", User), Token, 15, out a);
        if (s == 200) channel = J.Str(J.Read(a), "id") ?? "";
        else if (s == 401) Problem = "Discord does not accept the bot token any more";
        return channel != "";
    }
    static int Post(string url, string token, string text, byte[] picture)
    {
        string a;
        var m = J.Make("content", text, "allowed_mentions", NoPings);
        int s = picture == null ? Call.Json("POST", url, m, token, 20, out a) : Call.Form(url, J.Make("payload_json", J.Write(m)), "files[0]", picture, token, out a);
        if (s >= 200 && s < 300) { Problem = ""; return 0; }
        if (s == 0 || s >= 500) return 20;
        if (s == 429) return Math.Max(1, Call.PauseFrom(a));
        Problem = "Discord refused a message (" + s + ")";
        return -1;
    }
    static int Send(string text, byte[] picture)
    {
        if (HasBot) return Open() ? Post(Call.DiscordBase + "/channels/" + channel + "/messages", Token, text, picture) : 30;
        return HasHook ? Post(Call.DiscordBase + Settings.Secret("discord_hook"), null, text, picture) : -1;
    }

    public static void Run()
    {
        string newest = null, a;
        int mine = -1;
        while (true)
        {
            Thread.Sleep(3000);
            if (mine != turn) { mine = turn; newest = null; }
            if (!HasBot || !Open()) { if (HasBot) Thread.Sleep(15000); continue; }
            int s = Call.Json("GET", Call.DiscordBase + "/channels/" + channel + "/messages?limit=" + (newest == null ? "1" : "20&after=" + newest), null, Token, 15, out a);
            if (mine != turn) continue;
            if (s == 429) { Thread.Sleep(1000 * Math.Max(1, Call.PauseFrom(a))); continue; }
            if (s != 200) { if (s == 401) Problem = "Discord does not accept the bot token any more"; Thread.Sleep(15000); continue; }
            var list = (J.Read(a) as object[] ?? new object[0]).OrderBy(m => (long)ulong.Parse(J.Str(m, "id") ?? "0")).ToList();
            bool first = newest == null;
            newest = list.Count > 0 ? J.Str(list[list.Count - 1], "id") : newest ?? "0";
            if (first) continue;
            foreach (var m in list)
            {
                var text = J.Str(m, "content");
                if (J.Str(J.Get(m, "author"), "id") != User || string.IsNullOrEmpty(text)) continue;
                ThreadPool.QueueUserWorkItem(delegate { Program.Try(delegate { Chat.Answer(text, Out.Add); }); });
            }
        }
    }
}

class Request
{
    public string Method, Path;
    public Dictionary<string, string> Headers = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
    public string Body = "";
    public IPAddress From;
    public string Header(string name) { string v; return Headers.TryGetValue(name, out v) ? v : ""; }
}
class Reply
{
    public int Status = 200;
    public string Type = "application/json; charset=utf-8", Cookie, Policy = "default-src 'none'";
    public byte[] Body = new byte[0];
    public static Reply Json(object o) { return new Reply { Body = Encoding.UTF8.GetBytes(J.Write(o)) }; }
    public static Reply Error(int status, string text) { var r = Json(J.Make("error", text)); r.Status = status; return r; }
}

static class Web
{
    public static int Port = 47811;
    public static bool OnlyHere;
    public static bool PhoneSeen;
    const int MaxBody = 200000, SessionDays = 90;
    static readonly object gate = new object();
    static string code;
    static DateTime codeUntil = DateTime.MinValue, lockedUntil = DateTime.MinValue;
    static int wrong;

    public static string Digits(int n)
    {
        var s = new StringBuilder();
        var b = new byte[1];
        using (var r = RandomNumberGenerator.Create()) while (s.Length < n) { r.GetBytes(b); if (b[0] < 250) s.Append((char)('0' + b[0] % 10)); }
        return s.ToString();
    }
    static string Random_() { var b = new byte[32]; using (var r = RandomNumberGenerator.Create()) r.GetBytes(b); return BitConverter.ToString(b).Replace("-", "").ToLowerInvariant(); }
    static string Hash(string s) { using (var h = SHA256.Create()) return BitConverter.ToString(h.ComputeHash(Encoding.UTF8.GetBytes(s))).Replace("-", ""); }
    static bool Same(string a, string b) { int d = a.Length ^ b.Length; for (int i = 0; i < a.Length && i < b.Length; i++) d |= a[i] ^ b[i]; return d == 0; }

    public static string Code { get { lock (gate) { if (code == null || DateTime.UtcNow > codeUntil) { code = Digits(8); codeUntil = DateTime.UtcNow.AddMinutes(10); } return code; } } }

    public static string NewCode() { lock (gate) code = null; var c = Code; Window.Refresh_(); return c.Substring(0, 4) + " " + c.Substring(4); }
    public static string FarAddress { get { return Addresses().LastOrDefault() ?? "http://127.0.0.1:" + Port; } }

    public static List<string> Addresses()
    {
        var home = new List<string>();
        var away = new List<string>();
        foreach (var n in NetworkInterface.GetAllNetworkInterfaces())
        {
            if (n.OperationalStatus != OperationalStatus.Up || n.NetworkInterfaceType == NetworkInterfaceType.Loopback) continue;
            var p = n.GetIPProperties();
            bool leads = p.GatewayAddresses.Any(g => g.Address.AddressFamily == AddressFamily.InterNetwork && !g.Address.Equals(IPAddress.Any));
            foreach (var u in p.UnicastAddresses)
            {
                if (u.Address.AddressFamily != AddressFamily.InterNetwork || !Near(u.Address)) continue;
                var b = u.Address.GetAddressBytes();
                if (b[0] == 100) away.Add(u.Address.ToString()); else if (leads) home.Add(u.Address.ToString());
            }
        }
        return home.Concat(away).Select(a => "http://" + a + ":" + Port).ToList();
    }
    static string address = "";
    static DateTime addressAt = DateTime.MinValue;
    public static string Address { get { if (DateTime.UtcNow - addressAt > TimeSpan.FromSeconds(30)) { addressAt = DateTime.UtcNow; address = Addresses().FirstOrDefault() ?? "http://127.0.0.1:" + Port; } return address; } }

    static bool Near(IPAddress a)
    {
        if (a.IsIPv4MappedToIPv6) a = a.MapToIPv4();
        if (IPAddress.IsLoopback(a)) return true;
        if (a.AddressFamily != AddressFamily.InterNetwork) return false;
        var b = a.GetAddressBytes();
        return b[0] == 10 || b[0] == 192 && b[1] == 168 || b[0] == 172 && b[1] >= 16 && b[1] < 32 || b[0] == 100 && b[1] >= 64 && b[1] < 128;
    }

    public static void Start()
    {
        Listen(new TcpListener(OnlyHere ? IPAddress.Loopback : IPAddress.Any, Port), Page);
    }
    static void Listen(TcpListener l, Func<Request, Reply> answer)
    {
        l.Server.ExclusiveAddressUse = true;
        l.Start();
        var free = new SemaphoreSlim(24);
        Program.Background(delegate
        {
            while (true)
            {
                var c = l.AcceptTcpClient();
                if (!Near(((IPEndPoint)c.Client.RemoteEndPoint).Address) || !free.Wait(0)) { c.Close(); continue; }
                ThreadPool.QueueUserWorkItem(delegate { try { Serve(c, answer); } catch (IOException) { } catch (SocketException) { } catch (Exception e) { Program.Report(e); } finally { c.Close(); free.Release(); } });
            }
        });
    }

    static string Line(Stream s, ref int left)
    {
        var b = new StringBuilder();
        while (true)
        {
            int c = s.ReadByte();
            if (c < 0 || --left < 0) throw new IOException();
            if (c == '\n') return b.ToString().TrimEnd('\r');
            b.Append((char)c);
        }
    }
    static void Serve(TcpClient c, Func<Request, Reply> answer)
    {
        c.ReceiveTimeout = c.SendTimeout = 10000;
        using (var s = new BufferedStream(c.GetStream()))
        {
            int left = 16000;
            var first = Line(s, ref left).Split(' ');
            if (first.Length < 3) return;
            var q = new Request { Method = first[0], Path = first[1].Split('?')[0], From = ((IPEndPoint)c.Client.RemoteEndPoint).Address };
            string h;
            while ((h = Line(s, ref left)) != "") { int i = h.IndexOf(':'); if (i > 0) q.Headers[h.Substring(0, i).Trim()] = h.Substring(i + 1).Trim(); }
            int n;
            Reply r;
            if (q.Header("Transfer-Encoding") != "") r = Reply.Error(411, "Length needed");
            else if (int.TryParse(q.Header("Content-Length"), out n) && (n < 0 || n > MaxBody)) r = Reply.Error(413, "Too long");
            else
            {
                if (n > 0) { var b = new byte[n]; int at = 0, got; while (at < n && (got = s.Read(b, at, n - at)) > 0) at += got; if (at < n) return; q.Body = Encoding.UTF8.GetString(b); }
                r = answer(q);
            }
            var head = "HTTP/1.1 " + r.Status + " " + (r.Status == 200 ? "OK" : "Error") + "\r\nContent-Type: " + r.Type + "\r\nContent-Length: " + r.Body.Length + "\r\nConnection: close\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\nX-Frame-Options: DENY\r\nReferrer-Policy: no-referrer\r\nContent-Security-Policy: " + r.Policy + "\r\n" + (r.Cookie == null ? "" : "Set-Cookie: " + r.Cookie + "\r\n") + "\r\n";
            var hb = Encoding.ASCII.GetBytes(head);
            s.Write(hb, 0, hb.Length);
            s.Write(r.Body, 0, r.Body.Length);
            s.Flush();
        }
    }

    static bool SignedIn(Request q)
    {
        var m = Regex.Match(q.Header("Cookie"), "(?:^|;\\s*)exremote=([0-9a-f]{64})(?:;|$)");
        if (!m.Success) return false;
        var hash = Hash(m.Groups[1].Value);
        return Settings.Phones().Any(p => Same(J.Str(p, "key") ?? "", hash) && Hub.Now() < J.Num(p, "until", 0));
    }
    static Reply SignIn(Request q)
    {
        var given = Regex.Replace(J.Str(J.Read(q.Body), "code") ?? "", "\\D", "");
        lock (gate)
        {
            if (DateTime.UtcNow < lockedUntil) return Reply.Error(429, "Too many wrong codes. Try again in " + Math.Ceiling((lockedUntil - DateTime.UtcNow).TotalSeconds) + " s");
            if (!Same(given, Code))
            {
                if (++wrong >= 5) { lockedUntil = DateTime.UtcNow.AddSeconds(Math.Min(3600, 60 * Math.Pow(2, wrong - 5))); code = null; }
                return Reply.Error(403, "Wrong code. The window of ExRemote on your PC shows the right one");
            }
            wrong = 0;
            code = null;
        }
        var key = Random_();
        var phones = Settings.Phones().Where(p => Hub.Now() < J.Num(p, "until", 0)).ToList();
        while (phones.Count >= 10) phones.RemoveAt(0);
        phones.Add(J.Make("key", Hash(key), "until", Hub.Now() + SessionDays * 86400L));
        Settings.SetPhones(phones);
        PhoneSeen |= !IPAddress.IsLoopback(q.From);
        Window.Refresh_();
        var r = Reply.Json(J.Make("ok", true));
        r.Cookie = "exremote=" + key + "; Path=/; Max-Age=" + SessionDays * 86400 + "; HttpOnly; SameSite=Strict";
        return r;
    }

    static Reply Page(Request q)
    {
        PhoneSeen |= !IPAddress.IsLoopback(q.From);
        if (q.Method == "GET" && q.Path == "/")
        {
            var nonce = Random_();
            return new Reply { Type = "text/html; charset=utf-8", Body = Encoding.UTF8.GetBytes(Html.Text.Replace("%NONCE%", nonce)),
                Policy = "default-src 'none'; script-src 'nonce-" + nonce + "'; style-src 'nonce-" + nonce + "'; img-src 'self' blob: data:; font-src data:; connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'" };
        }
        if (q.Method == "POST")
        {
            var origin = q.Header("Origin");
            if (origin != "" && origin != "http://" + q.Header("Host") && origin != "https://" + q.Header("Host") || !q.Header("Content-Type").StartsWith("application/json")) return Reply.Error(403, "Not from this page");
            if (q.Path == "/api/login") return SignIn(q);
        }
        if (!q.Path.StartsWith("/api/")) return Reply.Error(404, "Not here");
        if (!SignedIn(q)) return Reply.Error(401, "Not signed in");
        if (q.Method == "GET" && q.Path == "/api/state") return Reply.Json(State());
        if (q.Method == "GET" && q.Path == "/api/picture")
        {
            string why;
            var p = Game.Picture(1280, out why);
            return p == null ? Reply.Error(503, why) : new Reply { Type = "image/jpeg", Body = p };
        }
        var m = J.Read(q.Body) as Map;
        if (q.Method != "POST" || m == null) return Reply.Error(404, "Not here");
        if (q.Path == "/api/do") return Do(m);
        if (q.Path == "/api/code") return Reply.Json(J.Make("code", NewCode(), "url", FarAddress));
        if (q.Path == "/api/settings") return Change(m);
        return Reply.Error(404, "Not here");
    }

    static Map State()
    {
        var v = Hub.View();
        v["title"] = Hub.Where(v);
        v["control"] = Settings.On("control", true);
        v["picture"] = Settings.On("picture", false);
        v["everything"] = Settings.On("everything", false);
        v["telegram"] = J.Make("set", Settings.Get("telegram_token") != "", "ready", Telegram.Ready, "name", Telegram.Name, "link", Telegram.Ready ? "" : Telegram.Link, "problem", Telegram.Problem);
        v["discord"] = J.Make("hook", Discord.HasHook, "bot", Discord.HasBot, "problem", Discord.Problem);
        v["version"] = Hub.Version;
        return v;
    }
    static Reply Do(Map m)
    {
        var what = J.Str(m, "what");
        if (what == "tap" || what == "key")
        {
            if (!Settings.On("control", true)) return Reply.Error(403, "Clicks from the phone are switched off");
            var why = what == "tap" ? Game.Tap(J.Num(m, "x", -1), J.Num(m, "y", -1)) : Game.Press(J.Str(m, "key"));
            return why == "" ? Reply.Json(J.Make("ok", true)) : Reply.Error(409, why);
        }
        var o = Hub.Give(what);
        return o == null ? Reply.Error(400, "Unknown order") : Reply.Json(J.Make("id", o.Id));
    }
    static Reply Change(Map m)
    {
        var why = "";
        switch (J.Str(m, "what"))
        {
            case "switch":
                var key = J.Str(m, "key");
                if (key != "control" && key != "picture" && key != "everything") return Reply.Error(400, "Unknown switch");
                Settings.Set(key, J.Yes(m, "on"));
                break;
            case "telegram": why = Telegram.Connect(J.Str(m, "token")); break;
            case "telegram_off": Telegram.Off(); break;
            case "discord_hook": why = Discord.ConnectHook(J.Str(m, "url")); break;
            case "discord_hook_off": Discord.HookOff(); break;
            case "discord_bot": why = Discord.ConnectBot(J.Str(m, "token"), J.Str(m, "user")); break;
            case "discord_bot_off": Discord.BotOff(); break;
            case "test":
                if (!Telegram.Ready && !Discord.Ready) return Reply.Error(409, "Neither Telegram nor Discord is connected");
                Chat.Tell("This is a test. Warnings will look like this.", Settings.On("picture", false));
                break;
            case "forget_phones": Settings.SetPhones(new List<Map>()); break;
            default: return Reply.Error(400, "Unknown setting");
        }
        return why == "" ? Reply.Json(State()) : Reply.Error(409, why);
    }
}

static class Mail
{
    public static string Folder = "";
    static string last;

    public static string Choose(string given)
    {
        if (given != "" && Directory.Exists(given))
        {
            given = Path.GetFullPath(given).TrimEnd('\\');
            if (Settings.Get("mail") == "" || File.Exists(Path.Combine(given, "to-program.json"))) Settings.Set("mail", given);
        }
        return Settings.Get("mail");
    }
    public static void Run()
    {
        while (true)
        {
            Thread.Sleep(150);
            if (Folder != "") try { Look(); } catch (IOException) { } catch (UnauthorizedAccessException) { }
        }
    }
    static void Look()
    {
        var f = new FileInfo(Path.Combine(Folder, "to-program.json"));
        if (!f.Exists || f.Length > 400000) return;
        string text;
        using (var s = new StreamReader(new FileStream(f.FullName, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete), Encoding.UTF8)) text = s.ReadToEnd();
        if (text == last) return;
        bool old = last == null && DateTime.UtcNow - f.LastWriteTimeUtc > TimeSpan.FromSeconds(10);
        var m = J.Read(text) as Map;
        if (m == null && !old) return;
        last = text;
        if (old || J.Str(m, "id") == null) return;
        var a = Hub.Receive(m);
        a["id"] = J.Str(m, "id");
        string to = Path.Combine(Folder, "to-plugin.json"), temp = to + ".new";
        File.WriteAllText(temp, J.Write(a));
        for (int i = 0; ; i++)
        {
            try { if (File.Exists(to)) File.Replace(temp, to, null); else File.Move(temp, to); return; }
            catch (IOException) { if (i == 20) throw; }
            Thread.Sleep(50);
        }
    }
}

static class Qr
{
    static readonly int[] DataBytes = { 0, 19, 34, 55, 80, 108 }, CheckBytes = { 0, 7, 10, 15, 20, 26 };

    static int Mul(int a, int b) { int r = 0; for (; b > 0; b >>= 1) { if ((b & 1) != 0) r ^= a; a <<= 1; if ((a & 256) != 0) a ^= 0x11D; } return r; }
    static byte[] Check(byte[] data, int n)
    {
        var g = new int[n]; g[n - 1] = 1;
        for (int i = 0, root = 1; i < n; i++, root = Mul(root, 2)) for (int j = 0; j < n; j++) { g[j] = Mul(g[j], root); if (j + 1 < n) g[j] ^= g[j + 1]; }
        var r = new int[n];
        foreach (var b in data) { int f = b ^ r[0]; Array.Copy(r, 1, r, 0, n - 1); r[n - 1] = 0; for (int j = 0; j < n; j++) r[j] ^= Mul(g[j], f); }
        return r.Select(x => (byte)x).ToArray();
    }

    public static bool[,] Make(string text)
    {
        var bytes = Encoding.UTF8.GetBytes(text);
        int v = 1;
        while (v < 6 && (v == 6 || bytes.Length + 2 > DataBytes[v])) if (++v == 6) throw new ArgumentException("Too long for a QR code");
        int size = 17 + 4 * v, room = DataBytes[v];
        var bits = new List<bool>();
        Action<int, int> put = delegate(int value, int n) { for (int i = n - 1; i >= 0; i--) bits.Add((value >> i & 1) != 0); };
        put(4, 4); put(bytes.Length, 8);
        foreach (var b in bytes) put(b, 8);
        put(0, Math.Min(4, room * 8 - bits.Count));
        while (bits.Count % 8 != 0) bits.Add(false);
        for (int pad = 0xEC; bits.Count < room * 8; pad ^= 0xEC ^ 0x11) put(pad, 8);
        var data = new byte[room];
        for (int i = 0; i < bits.Count; i++) if (bits[i]) data[i / 8] |= (byte)(128 >> i % 8);
        var all = data.Concat(Check(data, CheckBytes[v])).ToArray();

        var dark = new bool[size, size];
        var taken = new bool[size, size];
        Action<int, int, bool> set = delegate(int x, int y, bool on) { if (x >= 0 && y >= 0 && x < size && y < size) { dark[x, y] = on; taken[x, y] = true; } };
        for (int i = 0; i < size; i++) { set(6, i, i % 2 == 0); set(i, 6, i % 2 == 0); }
        foreach (var c in new[] { new[] { 3, 3 }, new[] { size - 4, 3 }, new[] { 3, size - 4 } })
            for (int dx = -4; dx <= 4; dx++) for (int dy = -4; dy <= 4; dy++) { int d = Math.Max(Math.Abs(dx), Math.Abs(dy)); set(c[0] + dx, c[1] + dy, d != 2 && d != 4); }
        if (v > 1) for (int dx = -2; dx <= 2; dx++) for (int dy = -2; dy <= 2; dy++) set(size - 7 + dx, size - 7 + dy, Math.Max(Math.Abs(dx), Math.Abs(dy)) != 1);
        Format(set, size, 0);
        int at = 0;
        for (int right = size - 1; right >= 1; right -= 2)
        {
            if (right == 6) right = 5;
            for (int k = 0; k < size; k++) for (int j = 0; j < 2; j++)
            {
                int x = right - j, y = (right + 1 & 2) == 0 ? size - 1 - k : k;
                if (!taken[x, y] && at < all.Length * 8) { dark[x, y] = (all[at >> 3] >> 7 - (at & 7) & 1) != 0; at++; }
            }
        }
        bool[,] best = null;
        int least = int.MaxValue;
        for (int mask = 0; mask < 8; mask++)
        {
            var t = (bool[,])dark.Clone();
            for (int y = 0; y < size; y++) for (int x = 0; x < size; x++) if (!taken[x, y] && Flip(mask, x, y)) t[x, y] = !t[x, y];
            Format(delegate(int x, int y, bool on) { t[x, y] = on; }, size, mask);
            int p = Penalty(t, size);
            if (p < least) { least = p; best = t; }
        }
        return best;
    }
    static bool Flip(int m, int x, int y)
    {
        switch (m)
        {
            case 0: return (x + y) % 2 == 0;
            case 1: return y % 2 == 0;
            case 2: return x % 3 == 0;
            case 3: return (x + y) % 3 == 0;
            case 4: return (x / 3 + y / 2) % 2 == 0;
            case 5: return x * y % 2 + x * y % 3 == 0;
            case 6: return (x * y % 2 + x * y % 3) % 2 == 0;
            default: return ((x + y) % 2 + x * y % 3) % 2 == 0;
        }
    }
    static void Format(Action<int, int, bool> set, int size, int mask)
    {
        int data = 1 << 3 | mask, rem = data;
        for (int i = 0; i < 10; i++) rem = rem << 1 ^ (rem >> 9) * 0x537;
        int bits = (data << 10 | rem) ^ 0x5412;
        Func<int, bool> bit = i => (bits >> i & 1) != 0;
        for (int i = 0; i <= 5; i++) set(8, i, bit(i));
        set(8, 7, bit(6)); set(8, 8, bit(7)); set(7, 8, bit(8));
        for (int i = 9; i < 15; i++) set(14 - i, 8, bit(i));
        for (int i = 0; i < 8; i++) set(size - 1 - i, 8, bit(i));
        for (int i = 8; i < 15; i++) set(8, size - 15 + i, bit(i));
        set(8, size - 8, true);
    }
    static int Penalty(bool[,] t, int size)
    {
        int p = 0, on = 0;
        for (int way = 0; way < 2; way++) for (int a = 0; a < size; a++)
        {
            int run = 0; bool last = false; int history = 0;
            for (int b = 0; b < size; b++)
            {
                bool d = way == 0 ? t[b, a] : t[a, b];
                if (b > 0 && d == last) { run++; if (run == 5) p += 3; else if (run > 5) p++; } else { run = 1; last = d; }
                history = (history << 1 | (d ? 1 : 0)) & 0x7FF;
                if (b >= 10 && (history == 0x5D0 || history == 0x05D)) p += 40;
                if (way == 0 && d) on++;
            }
        }
        for (int x = 0; x < size - 1; x++) for (int y = 0; y < size - 1; y++) if (t[x, y] == t[x + 1, y] && t[x, y] == t[x, y + 1] && t[x, y] == t[x + 1, y + 1]) p += 3;
        return p + Math.Abs(on * 20 - size * size * 10) / (size * size) * 10;
    }
}

class Window : Form
{
    static Window self;
    static readonly Color Back_ = Color.FromArgb(8, 9, 17), Text_ = Color.FromArgb(243, 244, 251), Muted = Color.FromArgb(165, 171, 194), Accent = Color.FromArgb(47, 240, 178), Second = Color.FromArgb(21, 151, 255);
    [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr w, int what, ref int value, int size);
    readonly PictureBox qr = new PictureBox();
    readonly Label address = new Label(), code = new Label(), state = new Label();
    readonly ComboBox where = new ComboBox();
    readonly CheckBox auto = new CheckBox();
    readonly NotifyIcon tray = new NotifyIcon();
    string drawn;
    bool quit, hidden;

    const string RunKey = "Software\\Microsoft\\Windows\\CurrentVersion\\Run";

    public Window(bool hidden)
    {
        self = this;
        this.hidden = hidden;
        SuspendLayout();
        AutoScaleDimensions = new SizeF(96, 96);
        AutoScaleMode = AutoScaleMode.Dpi;
        Text = "ExRemote";
        Font = new Font("Segoe UI", 10);
        BackColor = Back_; ForeColor = Text_;
        FormBorderStyle = FormBorderStyle.FixedSingle; MaximizeBox = false; StartPosition = FormStartPosition.CenterScreen;
        ClientSize = new Size(380, 648);
        Icon = MakeIcon();
        Put(new Label { Text = "Scan this with your phone", Font = new Font("Segoe UI Semibold", 15) }, 24, 20, 332, 32);
        Put(new Label { Text = "Your phone has to be in the same Wi-Fi as this PC.", ForeColor = Muted }, 24, 52, 332, 22);
        qr.BackColor = Back_; qr.SizeMode = PictureBoxSizeMode.CenterImage;
        Put(qr, 70, 88, 240, 240);
        Put(new Label { Text = "Or open this address and type the code", ForeColor = Muted, TextAlign = ContentAlignment.MiddleCenter }, 24, 342, 332, 22);
        address.Font = new Font("Consolas", 11); address.TextAlign = ContentAlignment.MiddleCenter;
        Put(address, 24, 366, 332, 24);
        where.DropDownStyle = ComboBoxStyle.DropDownList; where.FlatStyle = FlatStyle.Flat; where.BackColor = Color.FromArgb(29, 32, 49); where.ForeColor = Text_;
        where.SelectedIndexChanged += delegate { drawn = null; Draw(); };
        Put(where, 24, 366, 332, 26);
        code.Font = new Font("Consolas", 20, FontStyle.Bold); code.ForeColor = Accent; code.TextAlign = ContentAlignment.MiddleCenter;
        Put(code, 24, 396, 332, 38);
        state.ForeColor = Muted;
        Put(state, 24, 442, 332, 100);
        auto.Text = "Start ExRemote with Windows"; auto.Checked = Autostart; auto.FlatStyle = FlatStyle.Flat;
        auto.CheckedChanged += delegate { Autostart = auto.Checked; };
        Put(auto, 24, 548, 332, 26);
        var open = new Glow { Text = "Open the page on this PC", Font = new Font("Segoe UI Semibold", 11), ForeColor = Back_, BackColor = Back_, Cursor = Cursors.Hand };
        open.Click += delegate { OpenPage(); };
        Put(open, 24, 584, 332, 46);
        ResumeLayout(false);

        tray.Icon = Icon; tray.Text = "ExRemote"; tray.Visible = true;
        tray.ContextMenuStrip = new ContextMenuStrip();
        tray.ContextMenuStrip.Items.Add("Connect a phone", null, delegate { Front(); });
        tray.ContextMenuStrip.Items.Add("Open the page", null, delegate { OpenPage(); });
        tray.ContextMenuStrip.Items.Add("Quit", null, delegate { quit = true; Close(); });
        tray.MouseClick += delegate(object s, MouseEventArgs e) { if (e.Button == MouseButtons.Left) Front(); };
        var t = new System.Windows.Forms.Timer { Interval = 1000 };
        t.Tick += delegate { Draw(); };
        t.Start();
        Draw();
        var needed = Handle;
    }

    void Put(Control c, int x, int y, int w, int h) { c.SetBounds(x, y, w, h); Controls.Add(c); }
    static Icon MakeIcon()
    {
        using (var b = new Bitmap(32, 32))
        {
            using (var g = Graphics.FromImage(b))
            using (var round = new GraphicsPath())
            using (var wave = new GraphicsPath())
            using (var fill = new LinearGradientBrush(new Rectangle(0, 10, 32, 23), Accent, Second, 90f))
            using (var glass = new SolidBrush(Color.FromArgb(18, 22, 38)))
            using (var rim = new Pen(Accent, 2.4f))
            {
                g.SmoothingMode = SmoothingMode.AntiAlias;
                round.AddEllipse(2, 2, 28, 28);
                wave.AddCurve(new[] { new Point(0, 15), new Point(9, 12), new Point(20, 17), new Point(32, 13) });
                wave.AddLine(32, 32, 0, 32);
                g.FillPath(glass, round);
                g.SetClip(round); g.FillPath(fill, wave); g.ResetClip();
                g.DrawPath(rim, round);
            }
            return Icon.FromHandle(b.GetHicon());
        }
    }
    public static GraphicsPath Rounded(RectangleF r, float d)
    {
        var p = new GraphicsPath();
        p.AddArc(r.X, r.Y, d, d, 180, 90); p.AddArc(r.Right - d, r.Y, d, d, 270, 90); p.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90); p.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
        p.CloseFigure();
        return p;
    }
    class Glow : Button
    {
        bool over;
        protected override void OnMouseEnter(EventArgs e) { over = true; Invalidate(); base.OnMouseEnter(e); }
        protected override void OnMouseLeave(EventArgs e) { over = false; Invalidate(); base.OnMouseLeave(e); }
        protected override void OnPaint(PaintEventArgs e)
        {
            var g = e.Graphics;
            g.Clear(BackColor);
            g.SmoothingMode = SmoothingMode.AntiAlias;
            using (var p = Rounded(new RectangleF(1, 1, Width - 3, Height - 3), Height * .72f))
            using (var f = new LinearGradientBrush(new Rectangle(0, 0, Width, Height + 1), over ? Color.White : Color.FromArgb(125, 246, 207), Accent, 90f))
            {
                g.FillPath(f, p);
                if (Focused && ShowFocusCues) using (var line = new Pen(Color.White, 2)) g.DrawPath(line, p);
            }
            TextRenderer.DrawText(g, Text, Font, ClientRectangle, ForeColor, TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter);
        }
    }
    static bool Autostart
    {
        get { using (var k = Registry.CurrentUser.OpenSubKey(RunKey)) return k != null && k.GetValue("ExRemote") != null; }
        set { using (var k = Registry.CurrentUser.CreateSubKey(RunKey)) if (value) k.SetValue("ExRemote", "\"" + Application.ExecutablePath + "\" --hidden"); else k.DeleteValue("ExRemote", false); }
    }
    static void OpenPage() { Process.Start("http://127.0.0.1:" + Web.Port + "/#" + Web.Code); }

    void Draw()
    {
        if (!Visible && drawn != null) return;
        var list = Web.Addresses();
        if (list.Count == 0) list.Add("http://127.0.0.1:" + Web.Port);
        if (!list.SequenceEqual(where.Items.Cast<string>()))
        {
            var old = where.SelectedItem;
            where.Items.Clear();
            where.Items.AddRange(list.Cast<object>().ToArray());
            where.SelectedItem = old ?? list[0];
            if (where.SelectedIndex < 0) where.SelectedIndex = 0;
        }
        where.Visible = list.Count > 1;
        address.Visible = !where.Visible;
        var url = (string)where.SelectedItem ?? list[0];
        var c = Web.Code;
        address.Text = url;
        code.Text = c.Substring(0, 4) + " " + c.Substring(4);
        state.Text = (Hub.Up ? "The game is connected." : Mail.Folder == "" ? "Start ExRemote.cmd in the plugin's folder, so that the plugin is found." : "Waiting for the game. Is the ExRemote plugin switched on in Unlisted?")
            + (Web.PhoneSeen ? "" : "\nIf Windows asks about the firewall, allow private networks, or your phone cannot reach this PC.");
        if (drawn == url + c) return;
        drawn = url + c;
        var m = Qr.Make(url + "/#" + c);
        int n = m.GetLength(0), px = Math.Max(1, qr.Width / (n + 8));
        var b = new Bitmap(qr.Width, qr.Height);
        int left = (b.Width - n * px) / 2, top = (b.Height - n * px) / 2;
        using (var g = Graphics.FromImage(b))
        {
            g.SmoothingMode = SmoothingMode.AntiAlias;
            using (var p = Rounded(new RectangleF(0, 0, b.Width - 1, b.Height - 1), b.Width * .17f)) g.FillPath(Brushes.White, p);
            g.SmoothingMode = SmoothingMode.None;
            for (int x = 0; x < n; x++) for (int y = 0; y < n; y++) if (m[x, y]) g.FillRectangle(Brushes.Black, left + x * px, top + y * px, px, px);
        }
        var before = qr.Image;
        qr.Image = b;
        if (before != null) before.Dispose();
    }
    void Front() { hidden = false; Show(); WindowState = FormWindowState.Normal; Draw(); Activate(); }
    public static void Refresh_() { Later(delegate { self.Draw(); }); }
    public static void ShowIt() { Later(delegate { self.Front(); }); }
    public static void QuitIt() { Later(delegate { self.quit = true; self.Close(); }); }
    static void Later(MethodInvoker f) { if (self != null && self.IsHandleCreated) self.BeginInvoke(f); }

    protected override void OnHandleCreated(EventArgs e)
    {
        base.OnHandleCreated(e);
        int dark = 1, back = ColorTranslator.ToWin32(Back_);
        try { DwmSetWindowAttribute(Handle, 20, ref dark, 4); DwmSetWindowAttribute(Handle, 35, ref back, 4); } catch (Exception) { }
    }
    protected override void SetVisibleCore(bool on) { base.SetVisibleCore(on && !hidden); }
    protected override void OnFormClosing(FormClosingEventArgs e)
    {
        if (!quit && e.CloseReason == CloseReason.UserClosing)
        {
            e.Cancel = true;
            Hide();
            tray.ShowBalloonTip(3000, "ExRemote keeps running", "You find it here, next to the clock.", ToolTipIcon.None);
            return;
        }
        tray.Visible = false;
        base.OnFormClosing(e);
        Application.Exit();
    }
}

static class Program
{
    [DllImport("user32.dll")] static extern bool SetProcessDPIAware();

    public static void Background(ThreadStart f)
    {
        new Thread(delegate() { while (true) { try { f(); return; } catch (Exception e) { Report(e); Thread.Sleep(5000); } } }) { IsBackground = true }.Start();
    }
    public static void Try(Action f) { try { f(); } catch (Exception e) { Report(e); } }
    static readonly object gate = new object();
    public static void Report(Exception e)
    {
        lock (gate) try
        {
            var f = Path.Combine(Settings.Folder, "problems.txt");
            if (File.Exists(f) && new FileInfo(f).Length > 200000) File.Delete(f);
            File.AppendAllText(f, DateTime.Now.ToString("s") + " " + e.GetType().Name + " " + e.StackTrace + "\r\n");
        }
        catch (IOException) { }
    }

    [STAThread]
    static int Main(string[] args)
    {
        bool test = args.Length == 7 && args[0] == "--test";
        if (args.Length == 3 && args[0] == "--qr")
        {
            var m = Qr.Make(args[1]);
            var s = new StringBuilder();
            for (int y = 0; y < m.GetLength(0); y++) { for (int x = 0; x < m.GetLength(0); x++) s.Append(m[x, y] ? '1' : '0'); s.Append('\n'); }
            File.WriteAllText(args[2], s.ToString());
            return 0;
        }
        SetProcessDPIAware();
        ServicePointManager.SecurityProtocol |= SecurityProtocolType.Tls12;
        ServicePointManager.Expect100Continue = false;
        ServicePointManager.DefaultConnectionLimit = 8;
        bool first, firstQuit;
        var show = new EventWaitHandle(false, EventResetMode.AutoReset, test ? "ExRemote.show." + args[2] : "ExRemote.show", out first);
        var stop = new EventWaitHandle(false, EventResetMode.AutoReset, test ? "ExRemote.quit." + args[2] : "ExRemote.quit", out firstQuit);
        if (args.Contains("--quit"))
        {
            if (!first)
            {
                stop.Set();
                show.Dispose();
                for (int i = 0; i < 50; i++) { Thread.Sleep(100); EventWaitHandle still; if (!EventWaitHandle.TryOpenExisting("ExRemote.show", out still)) break; still.Dispose(); }
                Thread.Sleep(300);
            }
            return 0;
        }
        if (!first) { show.Set(); return 0; }

        Settings.Load(test ? args[1] : Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "ExRemote"));
        if (test)
        {
            Web.Port = int.Parse(args[2]); Web.OnlyHere = true;
            Call.TelegramBase = Call.DiscordBase = args[4]; Game.Exe = args[5]; Hub.Silent = int.Parse(args[6]);
        }
        try { Web.Start(); }
        catch (SocketException)
        {
            if (!test) MessageBox.Show("Another program uses port " + Web.Port + ", so ExRemote cannot start.", "ExRemote");
            return 1;
        }
        int at = Array.IndexOf(args, "--folder");
        Mail.Folder = test ? args[3] : Mail.Choose(at >= 0 && at + 1 < args.Length ? args[at + 1] : "");
        Background(Mail.Run);
        Background(Hub.Watchdog);
        Background(Telegram.Run);
        Background(Discord.Run);
        if (test) { File.WriteAllText(Path.Combine(args[1], "code.txt"), Web.Code); stop.WaitOne(); return 0; }
        Application.EnableVisualStyles();
        var w = new Window(args.Contains("--hidden"));
        Background(delegate { while (true) { show.WaitOne(); Window.ShowIt(); } });
        Background(delegate { stop.WaitOne(); Window.QuitIt(); });
        Application.Run(w);
        return 0;
    }
}

static class Html
{
    public const string Text = @"<!doctype html>
<html lang=""en"">
<head>
<meta charset=""utf-8"">
<meta name=""viewport"" content=""width=device-width, initial-scale=1, viewport-fit=cover"">
<meta name=""color-scheme"" content=""dark"">
<meta name=""theme-color"" content=""#080911"">
<title>ExRemote</title>
<link rel=""icon"" href=""data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 32 32'%3E%3Ccircle cx='16' cy='16' r='14' fill='%2310131f'/%3E%3Cpath d='M3 17q6-5 13 0t13 0a13 13 0 0 1-26 0z' fill='%232ff0b2'/%3E%3C/svg%3E"">
<style nonce=""%NONCE%"">
@font-face { font-family: Archivo; src: url(data:font/woff2;base64,d09GMgABAAAAACTMABAAAAAAZSgAACRqAAIAQgAAAAAAAAAAAAAAAAAAAAAAAAAAGigbo2IcgSIGYD9TVEFUPgCDHhEICoGHeOwnATYCJAOFUAuCagAEIAWMTAcgDAcb01QV7NggHgcCdXUZRV0UpOqjKFuckdn/n5I7xLAX2A46UqZJFhO03YnpnVsNXrzKS7w1m+8ViLfpNRhcHiA9SZ4YGNC5JoP8jlxhD9ZX1vDX0Q0lzwzkjZVlvOyYPtDtHqHJKVp5/mPtd+77JqhG0UTINDqpUJn+S8Smb2tooyRmh2CbHaGAKNJKSgoYSAgGBlWKYmL0MKbOQHtTpytzkUYu2lX+97bPXPZ/L0q/z62qgtX69CNaScOTFmTFBdImHebMPT2e//4wz33/r+0sWApIPOOlc7g1bC6dIMCh8PvfOUvflIkcsNwUANj75RC1m7zJufcTm9xcy7epfWCWQ9KfLJDwYyrgA6T0NQDM1Lm8Ip+MoRLxspSidkfBcxPGT2Ib4AUAeKWrTNWrh71H6ckQ7bq8Jq78fGbK7ezLlY/U0oted1oqr04Pe2u6/TXs/p3pzqSTtHsmZpkPDMShIyBInWEQAUAWOcgpIgqS1EnA8PDe4m2FkuN+52FlaYHvxJ5nHFi2bHZLBFthHGwxxvo+y5Gplmu2k4twRR++IYwITzar+dMKkdaOMVc01vblEN0YyIFQ/5osgCkAChyEHoRRAwiPFlA77QQBAYzxyEB39o5PhHk69xJhwAHaNoA8XluJkIAAAg4KCcqniCDiwAE7GuYxd1pu0Kg2XeWiXXDICR+44Fe3PAg10yAoIKBgnepSREDHICQSTimKTbpSbo26bLbFjO2g1vdlj+GDZPo2qOfE/BosSn9gzXR9hPkJJNPXQZ85XzsRUK6AnUGEJ2PeBgVufd1tyMaQwzK0CvYzTk1Ge2L5ggQIAQzg4AXegABkWNnXRYW7+omJMbNBehkUYAAHL/AGBCDD2n5PuA70YAAjmMAMFrBO2L5wJnPhSRZkKy6CHMiFPMiHAqUQShGUEoNSKFtiw8KPsKJCqQBm3wRzwBJgGbACWAWsATYAm4AtwDZgB7AL2AccAA4BR4BjwAngFHAOuO0TUX3iCKCWN+DAbHuVQkQIAO0PAEDNuXsSd2+uehbUblPzt2n6HwY+c7Lr7F2ggicOpeqV3yzwEk7j/ia4qmwS+vPOq1bNhlL6sjl0yzO/Jmt+L9q53t28olvJc/Tr3etMvWOri2f716KcbGqb+VtWrkIcxuV91xLUZF+SXoHCiNf6+v9ujEvdNWdTo0zlArPCXzxxxKpqiSPO52jiwaZy+tqP2Xl2y7nsKEtPc4VfQmm1133rcyvI0+rKk41FYlKCftlYRpvRNmUxB245hDbjwuwcVy8vYjnJlXhO+pECv43Jrx7L0bYeVDX2LphCv1Z5mR3rUwwPJS9/WlB0la90tqDHHazCf4LcMNIf5+XPuueMVRZM6JaSfH2WrXo3gH5TfK0DCx8nqWMjru8OdhKpfuU/zrvZoLZl129v0gN/JXzgxNOqR7uBT9tSOtw0Ox0tsao+NTNaO81ONp87pNTFATUKHPVRkJSxZs+abcPf2j0Myb9vkZ/YoSXnsvPCbPyzP7pyw03/3VXdaelmp/qZ45feaTg/9VpVT3RU7C8PqDUJjv7ejPqdppvN+xI95BO7sThLdDYzqq/dp6+hn9xr74NkqXV041uZ9cOyzH4XjXtXJyrNXXB7fqY9O83b50pbscEMYS8b92euueVG5HPvu6X9+kVXPrryzn1TCVn651/ApR8y8O0GdI2pZq2C+fEvDOxj/BHHFo1MTUPMwEYiXbooLsWilSqj4eamU62RXqsedhtskGnSlCyz5rhAiUEgQCEhwaGgUPlAQ8LAgyMgoCEi8kFHF4CBwZ+QCEmoUFhhwqCFC4cjJgMjF8mXgoKAUhSUaNHw1NS8aGhAGBhAGFl5sbEJlC4dhUsxiFKlCMqU8ePmRlSthrdatYSWqOetQQOMRo0CtWpF1qYNW7t2wTp04OvUKchSSzEtswxPly5c3box9OjBssEGdJOmIMyawwGlBIEE5wMNiogIioaGgk0AKkQIqDBhfIULhyUm400ukh8FBT6lKGjRohHEiA4haVlRrolh71mcpFOHlC4DUqZsCC6FIIp+LEIxi1QiIKERpr9FYJHcdfHKLQbDQ6MgmKCuQJ16KEhAnHkLDM2ieTSXZtIMmkMH0PTWggwaEmjYCJq1YANtYKk2siQTWgBC2kdn/3Jn9gRTB2ppoE/3BSBM9EwGgYiAgAACKN6YBywSJOcDCqLlaqB7io/CRp0+L76I6DiEPGBskjW5cIZGUKVZ2GQtWkaFMdvAa295E9Q79QEWe55fmVc28gR0gFvR/el5hz7A2gyG1bYY6J5kFBCAWkEPAo7BQEAgwQDrIIAL0LcrX0YQAB5vSx8BkPtn4BEVFBQMFDQ0AAFQQKYFAzG94ek//1gwcBFiLDPtpIXjNRaFFbywwDGJ2ED5D07sDtDrK8DvYnVVN1neDYCGPb/P1pm1yU7zDpuz1TYb7TJk0qDNG/9dfr+99lnvEAgUH74wCIhIyGjoGJiCsAmFCBUmnJhcJAWlaOO2mHDQtKNiaGjpGdnYJUmWJl2GTFlcipQoVcatXLUatZZoMOqIMQd4gYJBgPOGhIbnDwuHKkAgCj8sfBxcAjy7BZOJICEVRWSReLFUEsVJoKZjZWJm4eSQIpVBtnw5chXKs0eBxSpUqlKnWD0ISC8sAWgAcgfkGNj4AweHAGwDoMDAwB8BGpsQEFBQkLct5G3oUECqXEwKDaeyc2uxFGQHBaQ6heIHKLxWUhDlT3sGOcU76ZjwPeYFqFIFx0mR5xvK9jIxxXFgZxjDp6gUXCbSuWrnE2PIsAGaMpmGCQzkZSYalcu35EKfppDzGAVmpuadf8mKl7zg5a2yzKU5A5qlh4kTIdm4XiammBzgzjCGjdIjni6k/YemB0ldxKQ611FgDpUO3lakS+YjGCwqFWaSkFAxJISYqjG1pUJaTNUn+45K5TKVuUxU2W/kGg1qADKblUTKSvDLEjc71obdENdekbapfRMWDmd5gWhSs4IQxmOl2LCRY37aBJDPXGMEz0/jv7uCtLWYxbTYSDtlm9v6NiMnTZU6s6syB9JB2cDNmmEQHh3fyHlAKhdjC74Nyw6uWqBovqyUdUQZ+dNVIZVPnfE07qVKJSy1Igqzimi5fHdZlMzGFBn1yL2AnFnfXjcaq80yKLSqynHA05p+elabWiAEjagqAUs9jCLmUMSAZTw97LtdxFz8SkPKNR95QgAVKQlqXBfiDXdpnGV32JzA8hiJ+/9OlQf7xr3XfBKoBr0fgVBXsVdyh2W+L7d5cQkZ4fmNRqFZ0gSST+EVU0Tq0fHtzDVyjoaNjXHW4oo4b9qBbaje7cGw/wT0xLSly1M1/e5AFlaB2LeE4FYEKkSLhFGwti2P/QCDAy0zlfP3RUXt28FKQD0ZVBS7YYig+ECZSYyNS6apVc9f6SnL4nHG4xHzS9igT3lwwEpj1+SSBw1P728zUu/tgcs2HK8ljUa5D5mYE7fTUdfjSgY0U+6kuNn8hOiN4WpF7HglhYlwES4GwEpwS2fro5CKwVMUYxGAoqCXM+yhFvf6Kngvhxz0qyssx3r19MWxmn42PNlknrOuD1dOxe+qIles3KmIwnVgR7fI0TqDRjszb/0hSm2TB83IQOK7lfep2BGXW35Q+59FYxETiDm4KgQiChUmqcBXVGrCvbiM54JgyFnzuWnQ0xpxTFELF14qbcrp+LqL0w5d+q0o+84Lsf6c4yLPMz1QM1JPaV1OGKkpDPgj1ltbtLzRrQ2bL09Tn2TN7W1GGpubVILJCRi4JlRrRauwZFLkzYKLoJsxnixiekyR4UQ9XSVkPD69jHz2FJDm/xrgcTcNamSjw8q6IDclgClUErxZI8drqC8qtiul5YBiLvFC/CQlnaFlK+nSVRtY2gK6xb0m4pxUMPHkQy9D0bmURtVEDBE9g6A3K/s0/qXlFlSph/PIe5DJOd99KVpaEeBOw4RgnyS9i1GTo7LbnJXGW85Apmlbuxr39ENfP729WjH/6toFtAVDrHzMx2A7Xo5oI0+x3Jme2/GLmt3t8Nke1JJEO3r+K4BDFMdKaj4uDu806ohRcQ8T8WV1TWLVh1W8KJlA32CBUBiztnw+msQHAZAExitMpnPvun2oei2y+JuMM2bdvmWZeNF/m09VnpZxskEcyfNBUJpouDE33AkotByWlOEDCUtd9meBAcHg+kR9LkasB9R5W97vZxjRBAwQCblv6JSFLje0DB4kJd+wZm6SgW2qKt2AINAGWI16oHdHw1maPIYidrqjkfqCeLzyEoXnEaRPOBXyEel7++Jng49z31sXPiFJNZlE1FwIOF+Ndayu/HnVVK7+hQlRZ+fqF4XyqDkrVhpqlx63IAlxdsxys0r8jbvgBRxaJqpKwpMfrFnmTKLCqT0fldoV0bLhCkTxDwzl9IZ3MuJvn6PzwAwxUuBCoRZBOV/t9Z4OgneeBVJDCA59EfRjdMqrIbyvU/HA0i5fExGjYSSjwCPh3jR0IJBQoeG86sU19B0sTfLhnoBsm+4uIW9Rd1yGoLS4XYgq4m6GPueiGICpffcM69DnwtCnBu3siH2Vv+G0mz09tl1OI7dddBo3XnfTFUMciHDfAkhPNvuFQ/KQNEmI/NNWCzHrP4qB7lBAOeKcI+4ZEmrRYPomdhUNrsdQxzARC90RBcGCL2xTMMfmFsMcXf4huUdoAcVDlkF/3I4T0IUk6WWJw17ff0mqnKKvOHSmUXLVxBXldU1E0xdMVm+Th02x/OWoZgRnyTp0XvEZg7hcABLqDUKRsuDVZbrrhqyQs7miSJ+oaLS9VMJXKt9fM7hjVkRmzD7PjQeqA06v+jbJSoBxa/n0G48q3zNK7dGanYnbgKxBaUF35CbBDptYVm48zffnGvj8O9eZ4hCd+gZ8I2JAYcx3doJByRsR1aRd1mVI9Gm4US49iYYRVteNOFNUN7P/aGmuBwlG/ihrMQs0o9WgCoDVfJd22joZo7HQzui61hgnDNIVuitJUJySv21Mu9galh2YolSP4KMzTdrEi8FvYUO+JPww/+Ww75ZtuBTKfsRVQOmfU0/FxeS9p5y+mERUhaxec0ry4cHKKVlAAQzhupZZJPBTLrorGcw+bPfZ07IfmXaQtIAG28hAq07YsSLmmGilucgUO4hrHITbTob5+d3v7eCSzlw7w02mDTywdy/uMejZnWcz+eyFRRXuCg76MOIT7A3bKd+N5ix7dNVOmnfqnhTxMwRJUIzCOOs4pqEgLROyGdPcrn3DoyM8T2KBF+lv2PEZ+6+W5Hf+hkgnrTz+k3XXVydypJIl2MRa5osomX5wO6wk++sh9f0v+rO9Uavkl4tilOJ5Y/Jl+ycNOAp27qDqigaA6/P35jm6qri8E87/SkFV9zWPDb3j14NBJN1Nu3FRBWMlDGrmZBGaa4YVSV6GDbWjbdYSp3P+4tUHjw0j7o3tbX7ENix4mXfG/o9qkRANOnE+CD6UA9VVfTNeG7rCa/tjh/s9lGpOcySuIYd2R1LL8pYlLb0t4317WN2yoctrZri0uDDx6fDwMxGjnzj89C+k0yTSGRI5I61rhlO3Te93qU/E+f4YneSWmBkPV4hYd47cbsAOAN188NfuVxHr1ndVyieauh+LeptsvZugsJhzwuG1FXhEzus3D8zANf9nVGaIzCYX/il6BR85yzaIE6OchSKVc5mU/ywkINITFNrOojnZpODjXD74DPceTnZNNh/46vgH1TvV+e2uUalCU8TR2CplUYV6qj6qiF6YsulL2AqNZHNWXseORPBlkq2HN0nbiRVYP2pAnJ95kZeZlR3MwXAGhac4C6Y89O4bBqW77h5wzWe37UvK29JQl7fV/NvOdp2Qp1M+YtvkAfJM/qjda/kJwGpwMSi2Pps1NjV68BOXGi4B1/za7v/Wn+06O/m6+86auVepHvY3ayLekAj726TXvwpgXyZe3atzUl0P3d2f75jomkCDC/jjCwePNZdOnk/uSx9ilidEF2i2cdRvU/3C40ooRgU/JYpiVxXUhTlSqlnLQhEL9dbOEky6NC+klgBc8+OYacz4/Dhtmnanze/1uVxiVyXnrtdIfws+VSJyhUsdmptTEot2dco0lanELQFKtUKl1hlMF8PtKdC1LY2BtJHfmXdJTotZ//F96VTfgRdTNL7y+CL5v6vyigQWNzJNEOVZlf/H/HgvFYnzRcb/BZmfXLtham3fX1cdSH+oF6UXuObX51Rtvf7dfgSRgK/cND+SW6P//xrC14tdFpx51HvJo8xBBrGbxZehkZqXfhn3nEktm2j0KLFYz/JbV0+j37LYfJpOyU9RBCoaQ6cojdgYrdYruE/EGXolBjD29DQiF+8kQW8UbdE4rFxjf76RmjopYSmS3d11WbrixNc0ygA/Pe48IQSozQ3lnpF9smRO5EAYUmcd4nsggj+bDbUbjj4d1hlr5+aeFnODC/wjQ8nJlnqfJp3Eq/AF/c5QGq0o0+mU7kXRRunjxX7yUnFQxz2uH8idH18sCTkSbZS7LMYY1g2QnZZY7fe5SNDS09mMBKjuU24ak42HXadneyVvx4aK/0a8zP+12VoYE1EUnxhf+WQEO9/xH+X/RqmYFMrI3h4kBVuwpZtYJFVmaGBIyCjUxzvouQsfRy97JTXjqO9bCHn+Jbg8ujU8xBQpDbdmSjsCk5JaKE55iEWC2YoOWG8hShMc2AJCwH4rLg9Tgs+jW8JDDXJHVvFoCJCJKCu/WhkoAmdxy5QlZaCkd3xpbmVpSUlVae7S8d6SlIFJS/Ch/PU/VX3T8I1d4fU0T4b7m4bV0jUkKV2QO9fL12fB/7Rs7IJPA63s4IFdwxtY4SmIQppkxe6RHbKD4LZ7cFfH3tiGFWJvWq4ti9yw92vPXlFjE9M7JKcqW9i5d8tvB890norvS2N4MVc0hradAvSwMpzl4oErPoevnMHpxFUXP3/nU30H7CTVttPfUlDfU+bjtpHuk3P3bPufOQn0+x4Ndw/r9z860g1eoS9Y/Wao4oREYyNn3CefGrRjWiI89xyHHoYhvcVqw1J+bnYLN96WeJcAxYnz5ugsIbzBiFyl5zrxyCrGu6pAKr2gC6PmskgXXvLKEv6s6pvK7ruJZ8PWh8P99SP9zc56fRfxTVa9VoR30/KL6cifzRu6vKaHhUmXw66EhV/dyuHTMi6Qr5DIV8kk8mm6kkbjNS/ol5pEnB+Omq8yvwddbx9tmYAWp/lqWNlhiYnWJu6kT0E5vuOHpKJziC//Zfy8pCVsWEkVR1uyQqVrygr7MqLDTJMHUHd84L02VGCyyxfT9CntosqHqfwSgqAq6G27kEYr6sFoOCzyz8hFNxWMyn57UIQ+sB4M4bhSERaJTvb8OOKFiF5nxAosNaqE1sL8hPb62EaPRMNhayVYKVuj5kp4nswYno+Uo9NwQSG6eHWcqS0/39S6Oq44oZyapAxxKNdyHeoAkdzI5ekjCXK+wcxVCNWUIna/MiQ1SVFOBcUfsAw+HtUKIftLiw4erGfGsaE4y3pyYw9FJ9XHJrTnFya01qosAgN2XTTCa+RHDzoZiS0VET1SDZetk/rwYjI9PImay9ZIsRK2VsMBi9Al/XHm1uw0Q3NXoouKNEbytzmPYA01KPV4ktfshbq63TMYfS6Caa4StukLTJ1r4kurFSYuXy8nyPl6E1ehMHN5d2dMxjOYucCNLhmItbYV5Jvb+uOKSj9K4KtAJEUG4WN8Ne2eXclw9ecFRRgC6xmyiodVfVNmujiMcWy6Zpc1pW2QZkTKSdb/ulz8iIk3DzX2BlI/W1ZTJpFyTRZ+DL7XfSc/USikh/fX9M+Cg+lQE+VimNA1dO1DhnD1hUXhWkGcxtrJcXEv7PhkVr6Cd7ex4uhDXkystY7vbKd9jMMdD6JaUjK0Urk1U6SkFmJx+19gqdRAf/WhUN5OrFKbOSLRL6hWX+oi+t9Xgf7HERRi8JbRn6fPC5XkmJJGFEE+D8/ShDr2mDAI6IoaRxqHi/xH/IF+kN2TXNk3jbd4V8/fPNzfMFyN+JSE5FQFLuvTkps2dsGn2E+TD5fvrxN8khfJxgXxR0JkDLtBlG4b+5/dO/jDN1cSdo/drXRueFF+ZGzZ45OOXP7SSuDrcsKdyPVq0XLqgjXZoWKXKXlEyXx1eoDC/3uxMGh4kP9ZB5WvZueyyLIP1mtFSQRBObz+uXxnlu+lphD2re0udEjIvj1HtxJBqWbUtuflm1vNp6RkTZylNT/P0m5asfrPwiAndiXKi86QCH9qz4rC2Lyqv6b199us4iec7HtZd8WPGNv6VJHVqfny9Qx7bnrxicR4ZrI7mCDflVZ8UmzncZxsvuIqJCJLdQ1EyGJa/zn8xGNzz2yI/ZdeJKddd+qSB+1A4kpFcUn1qoS2gvyE9ppYi8CIjYu83MiWqE06bwTrSiQaLkcvwUeOqZ2RESQier0BK7DWquJbO4zKGkytD77a0EkTU3OswZii+T4Sjj51L/iygnUxSy0Wt1+Q0FavSoorDcEi0Q7PJS7bcpBnwNakHNAEE6B6/n/gQpxdOsbHwz9ZquYrUf8HvQPx6JhFBLtgvwiOgK+FekEpNVe4nF9XBVDup/mt3mknzZKFodUmQQk+LioPb+C7eV4o6IgX6UUYy3/Dmhl/0jETevMvWTgdu10iDdZahG4cML9RR2Q5I6vIMepysiVUqA2PTkzv8dKh00rMhoT8OrG1uaY0uPIGj/9XO6+0Lov9fC9NqI8wifXkgmAE8EfHGFgsY4xfbk0hbeuSbT01Pe/Y60QJeZ+0bAB4tHtxaVXScMO6N434e1BpqB6dyE4IS+hzEMYTRN2D4x2GPcHi4261pvq8LBM9OTLc0l+PMaPl/xeyI8uQZQT8kuXtBxsfYcBXRczWTFjTmfWBCNXGS1oHbDwFJtp5Ro1IOHkiPgM+fAkzYvs7488vEhDxp29UWP8C6Ie4398cXT2LWDW7+/e397FHNh9HbDoOBtNBD57l6YNJ/3/+L2aj8lWPXF+KhE+/9p3Nf7nxy9tN4qxr6SzAYAgXLyjvtEPgpcxKuMfQVZFuVs1CjKJCV9P+yL8HwBs5mtCbSQUebtfUrJkdmf19lvo+VlvUONw4VOQ/7M+2bXU/Dv9oIat+s09uKdTfrYpfGdrRGGLN5vbl5ugYrFkNoY4UYmQ1cnLJsGTHfZKrVXopo8QaYSuXrpeoYg0SZrFt83Mfs8QgBamt36z4JoNQSi4UjCZEf9AKFAKJMFmvTo/aXVAYfZ5PefCzRGmgAxZzyJuONicVDcnyteU0UyTPHC4TJRvUWZG/aLQs1ofbu4AbXTEgM+SqsMPYsFSJPSNTEclv1WAEJZW53COVHKZFTQoR6UgtdMxAgNKU0SfNzVwWrk+LEdG30OAaP0eyTWXOXiUF02srG75w9hu2kh2j4yGlytK43BhzJvLInM1OcWryGuobtoHF6LKhGKtbP8Q/bqVHhFhoL8NCmoy0CO77l39YimUve9a13G/8YZQFF57ULNWXJZvNVStjQS3a3sRzOETduW7RcGpWszDJ1a5QlxgGBLj7YRqLnFFiztayk3D89BalukRnSapcHZVTLTcxTDwe38BURpqYmXyuwcQEOwYjtqUOLVqq39VdlfSFa5GjJsHDbUtQgCp0xaDEmB2nMjifTUjtEbH6zG5JXm6PRJ8ZGyGzT6jJeqcqzpg9ICmvdqbLxdL0SKczPVIqTpenysxpEnFYqthqSxWHidMkIAft6lCoS/WDAtz9UK1FTi8FxmwtJwnLT2/N3LFakyrWRLnsTbwUh7A8p6pJaHErjMxMHs9oZETKTcyMYO7jegBFCtKrIcQRYFbMLFfRvT+RFSXrep0qKBjx15+lio7Y/kkuGpQVaN0gDX63o3wZ5SxLz5qcq+duhTQnayljyl7d6QAdAFFUNIXIz7WjnNq8+o6gYyUzCN/RVyKydpVwQqxlz7t6wy+jzDjx5NNN3Z4zu61y+syMTEVFF8IpNfEe3thBEbp8SGLocm9o3LrMHkluXne5oQoqRs2Qp8gsfWy2lI5p7ICAffDNckapyazj2PtYHIn0jDQxZqYB+EdqG90xCrT7tI32fNottUYrfd6ADxye0e2jc/u1A6bgKIcGRhZldAdjRwHKrzO+3sv8etV16HUCuxzMPrQd+/4Jqt+XFzHB4WWHZv0Rft4DcJwfK/eoQVBASojJJtyeDGaEXH0ie/otKXDLZQ6xBlREn/3v0L01VoG2Jaono1Fj82odPr3VtsxsjWpdGdVWahEko8Pm3WXdrL4lZavln1UO1IxfheyzsrKl7L6aslUncgXyZkPnDYQZv3AGSPwI2MJdNYiImPgWgr8nMnLz73e05z/gpWUMajbxp+x2ItjyIKi7HhgcVwenbdfRtHrjOEiclFp86A3Cy8TdVWQnqX0P8bJwOc2CltixLcfhqB9wF6JQwlEOAXkRtrMCD9jXaGH5GLf2k5zE0W1dBRu64cqp6FO5l4BHXYTvyCaAzKnuG2n1l+ud4MXVC1N3ue4SFX+zPHQ5+OlLci0Ym8zKA6o6jZMWH2RYt7VHK3aY+SBlkL5qdPUoY9VKhm1pzShz1ct5BWxZ67oskV2wX+iFgK2FeEMDa+5B2R3rpnfZibMB7tWJBKP4xTXq6mLyQwOvnDupt+nIzSoIdBmQXkaCaONM67W/bt5ZTabc21xUnLimEALRrJnBEo8p1CDkl5/dP//i/mXrB872GY3TM9PTJnOePztrNM3OzKyySQ2QdsOX4E78fEnNkuqh2ppaH7SnFP9bOaEcFHjVT4xPTNRhf2gCuV7Y75smua4g+3MBuB8uvmU20kN46oC3WjJPoKdX/FN902Wk9Vsjv9WQg4P1tGzgpn+4rmp7jgYFAwLws3CwhHZQ4UxME4pSYlWi5DRRotopgpuhivVbcAoTzTJzmB/zTTZbZkImzJy161XgYB1pQm7l0MlBMyD0Ww6IGB2/ntl6al1L1o6t5RciltSdDx3KSRpepGOWRep1Iis+WHzsZgIiY8qEFXJeMz4WxCi0xawVPskUZjoulBV6EYb2QOGokIJKjt1aGiQzRH9H2cgMMwhEeSmLa3o+iuse/jqpdqJ992e7fg5KQ6T4tTpPpvqlebORtJqHJ6hBqbV+9SzS6m1gM64fEztyEtW2jPfhf+ms0SpHxhZxVfkmcUpaNHnIl37XiY8KNaOjPglkKWc49eXtfDWugs99l0vSGzIpdeyPYeXNLoOldEskyP5wS8UWgEr+kd2dverdfgBF+/Ou83/Qx/2rBuwB4OO/ZgH+Hv5aDvOOnLhpA/RBM4T/LjT6zxfBNz9cbfbQauoG18iBfyyYR/pdeLm2PFTE1nLNLehscUXrnoVOix/98TiISi3ra4GnBTWHO3KeUPtGnGQukWbfaSolGJZMrofSu5pLWQtgZ7RJN+3J+c8q6OFCHwrYx3kLS1CnhQRn+cTqDH0dIIYz/fulpM4T12QTv6u6/jVPnwCiRGX9MXxX/25I/VWtCxuTj+41P1uXxGq4w7qCMcXZQ0fWRVA/mrML6dvKa0zIAz52ZGoTtJdokjno9RapSexe+0/9Z/IakFoXFfVleJ1HrS8i6qtYbgytfjYE5ocRChWggFBKgARyiFODaaSo2I5MF52U6JnHGf/0JrDWmLD0a8xu3DqHHAlA7KWEMD0luGFOHLJOKSVrRFQyUGdA1sTlw0h/6sihAYjAPCcd0NQxHQrBBrxnovIpoJ+7qEaz2FC54gOAABqLIZhAtS4cnthmMAAGMlEAeAd8BIJldwQK41IERunn5vB4xAs1vhFvrARHEJJjjCAFZqOCQsf9EZ8M52sETTmc5X0jfmGN1RGMyLk7goWZVyI42PloVIrA+WpcEACmC3wEAnwWTIUa6ygE2umPpHsmpX+WFKXH4+GjiZ8BZNmZTVaTVE9ZfDUVjVuJj7HBh5V1WrNIe167yWBQkPWZKsT9RInBRUgSB9d7/nQ2qLbyrerZRyY8mD9T8fSeFYGDHfeHw9H0cjrvpvkV96g3cl8BURKvnrKaZqYRACxgxZqapiKrQ49hlWPZq64f1LeoecBEem9g1ZLKULDKm87AzPA8CkiHUjXCRPflmRwwhZtRXjX/HWCRVS84W3inBKuG0rpSVH0igRfhMSBeKKwsLSuI0Uv9VXIdihJUmYAq5P4iRjSZr/fVKUi1cxVPe9kMSXOShkoPX+XwUKYuy/EHQnxoiVOtYIfBMwFLTRg5AMO3ourFWavvN6avgElZYhusWMLgtWKoPRbW17TFKIoXeOkOnhrw8Ab5CO2ae+yOW6XqNHvRlR6zoduk7mFUOYLrWFNaQ1ABgrRivkAt4NOgpjW7eRLCxA6H3xLEaWmPTnVlEJZli/6wva+P6faW8NKuubsS69BPpj3lM6upCFS1DuKlNKth52mBd4c/xQsrTAwBAAAA) format(""woff2""); font-weight: 100 900; font-display: block; }
@property --tone { syntax: ""<color>""; inherits: true; initial-value: #7f8aa6; }
@property --tone-2 { syntax: ""<color>""; inherits: true; initial-value: #46506c; }
@property --turn { syntax: ""<angle>""; inherits: false; initial-value: 0deg; }
:root {
  --ground: #080911; --card: rgb(255 255 255 / .045); --card-up: rgb(255 255 255 / .085); --edge: rgb(255 255 255 / .09); --solid: #171926;
  --text: #f3f4fb; --soft: #a5abc2; --on-tone: #070a12; --bad: #ff7a68; --good: #45eab4;
  --show: Archivo, system-ui, ""Segoe UI"", sans-serif; --body: system-ui, ""Segoe UI"", Roboto, sans-serif;
  --out: cubic-bezier(.16, 1, .3, 1);
  --spring: linear(0, .009, .035 2.1%, .141, .281 6.7%, .723 12.9%, .938 16.7%, 1.017, 1.077, 1.121, 1.149 24.3%, 1.159, 1.163, 1.161, 1.154 29.9%, 1.129 32.8%, 1.051 39.6%, 1.017 43.1%, .991, .977 51%, .974 53.8%, .975 57.1%, .997 69.8%, 1.003 76.9%, 1.004 83.8%, 1);
}
* { box-sizing: border-box; margin: 0; }
[hidden] { display: none !important; }
html { background: var(--ground); -webkit-text-size-adjust: 100%; -webkit-font-smoothing: antialiased; -moz-osx-font-smoothing: grayscale; }
html.held { overflow: hidden; }
body { --tone: #7f8aa6; --tone-2: #46506c; font: 16px/1.45 var(--body); color: var(--text); -webkit-tap-highlight-color: transparent; transition: --tone .9s ease, --tone-2 .9s ease; overflow-x: clip; }
body[data-tone=run] { --tone: #2ff0b2; --tone-2: #1597ff; }
body[data-tone=idle] { --tone: #a596ff; --tone-2: #d255f0; }
body[data-tone=alarm] { --tone: #ff6a55; --tone-2: #ff2f6d; }
body[data-tone=wait] { --tone: #ffc552; --tone-2: #ff7a3d; }
h1, h2, h3 { font-family: var(--show); font-weight: 650; }
h2 { font-size: 19px; letter-spacing: -.01em; text-wrap: balance; }
h3 { font-size: 16px; }
p { text-wrap: pretty; }
a { color: var(--tone); }
.soft { color: var(--soft); } .small { font-size: 14px; }
button, input { font: inherit; color: inherit; }
svg { display: block; }
.icon { width: 22px; height: 22px; fill: none; stroke: currentColor; stroke-width: 1.9; stroke-linecap: round; stroke-linejoin: round; flex: none; }
:focus-visible { outline: 2px solid var(--tone); outline-offset: 3px; }

.sky { position: fixed; inset: 0; z-index: -1; overflow: hidden; pointer-events: none; }
.sky i { position: absolute; inset: -14% -22%; background: radial-gradient(max(78vw, 480px) 62vh at 50% 6%, color-mix(in srgb, var(--tone-2) 44%, transparent), transparent); animation: drift 26s ease-in-out infinite alternate; }
.sky i + i { background: radial-gradient(max(60vw, 420px) 46vh at 66% 94%, color-mix(in srgb, var(--tone) 17%, transparent), transparent); animation: drift 19s ease-in-out infinite alternate-reverse; }
@keyframes drift { from { transform: translate3d(-10%, -3%, 0); } to { transform: translate3d(10%, 4%, 0); } }

button { position: relative; border: 0; border-radius: 18px; min-height: 52px; padding: 0 18px; background: var(--card-up); box-shadow: inset 0 1px 0 rgb(255 255 255 / .08), inset 0 0 0 1px var(--edge); font-weight: 600; cursor: pointer; touch-action: manipulation; user-select: none; -webkit-user-select: none; transition: transform .45s var(--spring), background-color .2s, opacity .25s, color .25s, box-shadow .25s; }
button:active:not(:disabled) { transform: scale(.955); transition-duration: .09s, .2s, .25s, .25s, .25s; }
button:disabled { cursor: default; opacity: .42; }
button.main, a.main { display: inline-flex; align-items: center; justify-content: center; gap: 10px; background: linear-gradient(180deg, color-mix(in srgb, var(--tone) 82%, #fff), var(--tone)); color: var(--on-tone); box-shadow: inset 0 1px 0 rgb(255 255 255 / .5), 0 10px 34px -12px color-mix(in srgb, var(--tone) 75%, transparent); font-family: var(--show); }
a.main { min-height: 52px; padding: 0 18px; border-radius: 18px; text-decoration: none; }
button.risky { color: var(--bad); }
@media (hover: hover) { button:hover:not(:disabled) { background-color: rgb(255 255 255 / .13); } button.main:hover:not(:disabled) { background: linear-gradient(180deg, #fff, var(--tone)); } }
[data-sure]::after { content: """"; position: absolute; inset: 0; border-radius: inherit; background: color-mix(in srgb, var(--bad) 30%, transparent); transform-origin: left; animation: fuse 3s linear forwards; pointer-events: none; }
[data-sure] { overflow: hidden; color: #fff; }
@keyframes fuse { from { transform: scaleX(1); } to { transform: scaleX(0); } }

#app { max-width: 1240px; margin: 0 auto; padding: calc(10px + env(safe-area-inset-top)) 16px calc(112px + env(safe-area-inset-bottom)); }
header { display: flex; align-items: center; justify-content: space-between; min-height: 48px; }
.brand { font: 650 17px/1 var(--show); letter-spacing: -.01em; }
#link { display: inline-flex; align-items: center; gap: 8px; padding: 7px 13px 7px 11px; border-radius: 99px; background: var(--card); box-shadow: inset 0 0 0 1px var(--edge); font-size: 14px; font-weight: 600; color: var(--soft); }
#link i { --tone: var(--good); position: relative; width: 8px; height: 8px; border-radius: 50%; background: var(--tone); }
body[data-tone=away] #link i { --tone: #7f8aa6; }
#link i::after { content: """"; position: absolute; inset: 0; border-radius: 50%; background: var(--tone); animation: ping 2s var(--out) infinite; }
@keyframes ping { from { transform: scale(1); opacity: .8; } 70%, to { transform: scale(3.4); opacity: 0; } }
nav { position: fixed; z-index: 20; left: 50%; bottom: calc(16px + env(safe-area-inset-bottom)); transform: translateX(-50%); display: grid; grid-template-columns: 1fr 1fr; width: min(312px, calc(100vw - 48px)); padding: 6px; border-radius: 28px; background: rgb(22 24 37 / .78); -webkit-backdrop-filter: blur(22px) saturate(1.5); backdrop-filter: blur(22px) saturate(1.5); box-shadow: inset 0 1px 0 rgb(255 255 255 / .1), inset 0 0 0 1px var(--edge), 0 18px 44px -10px rgb(0 0 0 / .8); }
nav button { display: flex; align-items: center; justify-content: center; gap: 9px; min-height: 50px; border-radius: 22px; background: none !important; box-shadow: none; color: var(--soft); }
nav button[aria-current=page] { color: var(--text); }
nav button .icon { transition: transform .6s var(--spring), stroke .3s; }
nav button[aria-current=page] .icon { stroke: var(--tone); transform: scale(1.12); }
nav > i { position: absolute; left: 6px; top: 6px; bottom: 6px; width: calc(50% - 6px); border-radius: 22px; background: rgb(255 255 255 / .1); box-shadow: inset 0 1px 0 rgb(255 255 255 / .12); transition: transform .7s var(--spring); }
nav > i::after { content: """"; position: absolute; left: 50%; bottom: -6px; width: 44px; height: 3px; margin-left: -22px; border-radius: 3px 3px 0 0; background: var(--tone); box-shadow: 0 -3px 18px 3px color-mix(in srgb, var(--tone) 60%, transparent); }
nav.second > i { transform: translateX(100%); }

.stage { display: grid; place-items: center; height: 300px; }
.orb { position: relative; width: 236px; height: 236px; }
.orb canvas { position: absolute; left: -18%; top: -18%; width: 136%; height: 136%; pointer-events: none; }
.orb.flat { border-radius: 50%; background: radial-gradient(circle at 35% 25%, rgb(255 255 255 / .25), transparent 30%), linear-gradient(0deg, var(--tone-2), var(--tone)); box-shadow: 0 0 70px -10px var(--tone); }
.core { position: absolute; inset: 0; display: grid; place-content: center; justify-items: center; text-align: center; text-shadow: 0 1px 3px rgb(4 6 16 / .55), 0 2px 22px rgb(4 6 16 / .8); }
.core b { font: 650 68px/1 var(--show); letter-spacing: -.045em; font-variant-numeric: tabular-nums; }
.core b::after { content: ""%""; font-size: .4em; letter-spacing: 0; margin-left: .1em; opacity: .75; }
.core span { font-size: 15px; font-weight: 650; }
.core .icon { width: 58px; height: 58px; stroke-width: 1.5; filter: drop-shadow(0 3px 14px rgb(4 6 16 / .8)); }

.now { display: grid; justify-items: center; text-align: center; gap: 6px; }
.now h1 { font-size: clamp(30px, 8.6vw, 38px); line-height: 1.06; letter-spacing: -.025em; text-wrap: balance; }
#who { min-height: 1.45em; }
#doing { display: -webkit-box; -webkit-box-orient: vertical; -webkit-line-clamp: 3; overflow: hidden; min-height: 1.45em; max-width: 34ch; overflow-wrap: anywhere; }
body[data-tone=alarm] #doing { color: #ffc2b8; }
.do { display: grid; grid-template-columns: repeat(3, 1fr); gap: 10px; margin-top: 20px; }
#toggle { grid-column: 1 / -1; display: flex; align-items: center; justify-content: center; gap: 12px; min-height: 64px; border-radius: 24px; font: 650 18px/1 var(--show); }
#toggle[data-what=stop] { background: var(--solid); color: var(--text); box-shadow: inset 0 0 0 1px var(--edge); }
#toggle[data-what=stop]::before { content: """"; position: absolute; inset: 0; border-radius: inherit; padding: 2px; background: conic-gradient(from var(--turn), transparent 0 52%, var(--tone-2) 72%, var(--tone) 90%, #fff 96%, transparent); -webkit-mask: linear-gradient(#000 0 0) content-box exclude, linear-gradient(#000 0 0); mask: linear-gradient(#000 0 0) content-box exclude, linear-gradient(#000 0 0); animation: turn 3.6s linear infinite; }
#toggle[data-what=stop]:disabled::before { animation-duration: 1.1s; }
@keyframes turn { to { --turn: 360deg; } }
.swap { position: relative; width: 22px; height: 22px; flex: none; }
.swap .icon { position: absolute; inset: 0; fill: currentColor; transition: opacity .25s, transform .5s var(--spring), filter .25s; }
.swap .icon:last-child, [data-what=stop] .swap .icon:first-child { opacity: 0; transform: scale(.3) rotate(-60deg); filter: blur(4px); }
[data-what=login] .swap .icon { fill: none; stroke-width: 2.4; }
[data-what=stop] .swap .icon:last-child { opacity: 1; transform: none; filter: none; }
.tile { background: linear-gradient(180deg, color-mix(in srgb, var(--tone) 13%, rgb(255 255 255 / .06)), rgb(255 255 255 / .035)); display: grid; justify-items: center; align-content: center; gap: 8px; min-height: 86px; padding: 0 6px; border-radius: 24px; font-size: 15px; }
.tile .icon { width: 25px; height: 25px; stroke: var(--tone); transition: transform .5s var(--spring); }
@media (hover: hover) { .tile:hover:not(:disabled) .icon { transform: translateY(-3px) scale(1.12); } }
.busy .icon { animation: hop .7s ease-in-out infinite alternate; }
@keyframes hop { to { transform: translateY(-5px); } }
.done { animation: glow 1.1s ease-out; }
@keyframes glow { from { box-shadow: 0 0 0 0 color-mix(in srgb, var(--good) 70%, transparent), inset 0 0 0 2px var(--good); } to { box-shadow: 0 0 0 16px transparent, inset 0 0 0 1px var(--edge); } }

.card { background: linear-gradient(180deg, color-mix(in srgb, var(--tone-2) 9%, rgb(255 255 255 / .05)), rgb(255 255 255 / .032) 320px); border-radius: 30px; box-shadow: inset 0 1px 0 rgb(255 255 255 / .07), inset 0 0 0 1px var(--edge); }
.view { padding: 10px; }
.screen { --ratio: 1.7778; position: relative; aspect-ratio: var(--ratio); background: #04050b; border-radius: 20px; overflow: hidden; }
.screen img { display: block; width: 100%; height: 100%; touch-action: manipulation; user-select: none; -webkit-user-select: none; }
.screen::after { content: """"; position: absolute; inset: 0; border-radius: inherit; box-shadow: inset 0 0 0 1px rgb(255 255 255 / .1); pointer-events: none; }
.over { position: absolute; inset: 0; display: grid; place-content: center; justify-items: center; gap: 12px; padding: 16px; text-align: center; background: repeating-linear-gradient(0deg, rgb(255 255 255 / .022) 0 1px, transparent 1px 4px), radial-gradient(75% 90% at 50% 115%, color-mix(in srgb, var(--tone-2) 42%, transparent), transparent), radial-gradient(60% 70% at 50% -10%, color-mix(in srgb, var(--tone) 18%, transparent), transparent); }
.over .icon { width: 26px; height: 26px; fill: currentColor; transform: translateX(2px); }
#live { width: 76px; height: 76px; padding: 0; display: grid; place-items: center; border-radius: 50%; background: linear-gradient(180deg, #fff, #cfd4ee); box-shadow: 0 14px 40px -10px color-mix(in srgb, var(--tone) 80%, transparent); }
#live::before, #live::after { content: """"; position: absolute; inset: 0; border-radius: 50%; box-shadow: 0 0 0 1.5px var(--tone); animation: wave 2.8s var(--out) infinite; }
#live::after { animation-delay: 1.4s; }
@keyframes wave { from { transform: scale(1); opacity: .7; } to { transform: scale(2.3); opacity: 0; } }
.over.starting #live { animation: hop .6s ease-in-out infinite alternate; pointer-events: none; }
.badge { position: absolute; left: 12px; top: 12px; display: flex; align-items: center; gap: 7px; padding: 5px 11px 5px 9px; border-radius: 99px; background: rgb(6 7 14 / .66); font-size: 13px; font-weight: 650; }
.badge i { width: 8px; height: 8px; border-radius: 50%; background: #ff4a4a; animation: blink 1.5s ease-in-out infinite; }
@keyframes blink { 50% { opacity: .25; } }
.tools { position: absolute; right: 8px; top: 8px; display: flex; gap: 6px; z-index: 1; }
.tools button { min-height: 44px; width: 44px; padding: 0; display: grid; place-items: center; border-radius: 50%; background: rgb(6 7 14 / .66); }
.tools .icon { width: 19px; height: 19px; }
.ring { position: absolute; z-index: 1; width: 54px; height: 54px; margin: -27px 0 0 -27px; border-radius: 50%; pointer-events: none; box-shadow: 0 0 0 2.5px var(--tone), 0 0 26px var(--tone), inset 0 0 18px var(--tone); animation: ring .65s var(--out) forwards; }
@keyframes ring { from { transform: scale(.15); opacity: 1; } to { transform: scale(1.35); opacity: 0; } }
.keys { display: grid; grid-template-columns: 1.3fr 1fr 1.6fr; gap: 8px; margin-top: 10px; }
.keys button { min-height: 50px; border-radius: 16px; background: linear-gradient(180deg, #2a2d42, #1d2031); box-shadow: inset 0 1px 0 rgb(255 255 255 / .16), 0 4px 0 #0f111c, 0 8px 16px -4px rgb(0 0 0 / .6); transition: transform .12s, box-shadow .12s, opacity .25s; }
.keys button:active:not(:disabled) { transform: translateY(4px); box-shadow: inset 0 1px 0 rgb(255 255 255 / .1), 0 0 0 #0f111c, 0 2px 6px rgb(0 0 0 / .6); }
#hint { padding: 14px 8px 4px; text-align: center; }
.screen.full { position: fixed; inset: 0; z-index: 40; border-radius: 0; aspect-ratio: auto; background: #000; }
.screen.full img { position: absolute; left: 50%; top: 50%; width: min(100vw, 100dvh * var(--ratio)); height: auto; aspect-ratio: var(--ratio); transform: translate(-50%, -50%); }
@media (orientation: portrait) { .screen.full img { width: min(100dvh, 100vw * var(--ratio)); transform: translate(-50%, -50%) rotate(90deg); } .full .badge { display: none; } }
.full .tools { right: calc(12px + env(safe-area-inset-right)); top: calc(12px + env(safe-area-inset-top)); }

.story { padding: 22px 18px 12px; }
.log { list-style: none; padding: 0; margin-top: 16px; }
.log li { position: relative; display: grid; grid-template-columns: 36px 1fr auto; gap: 0 12px; padding-bottom: 18px; overflow-wrap: anywhere; }
.log li::before { content: """"; position: absolute; left: 17px; top: 38px; bottom: 2px; width: 2px; border-radius: 2px; background: var(--edge); }
.log li:last-child::before { display: none; }
.log .mark { display: grid; place-items: center; width: 36px; height: 36px; border-radius: 50%; background: var(--card-up); color: var(--soft); }
.log .mark .icon { width: 18px; height: 18px; }
.log .warning .mark { background: color-mix(in srgb, var(--bad) 20%, transparent); color: var(--bad); }
.log .good .mark { background: color-mix(in srgb, var(--good) 18%, transparent); color: var(--good); }
.log p { padding-top: 7px; } .log .warning p { color: #ffc2b8; }
.log time { padding-top: 8px; color: var(--soft); font-size: 14px; font-variant-numeric: tabular-nums; }
#quiet { padding: 12px 0 14px; }
#more { width: 100%; margin-bottom: 8px; }

#home { display: grid; gap: 22px; }
#home > *, #setup > * { min-width: 0; }
@media (min-width: 900px) {
  #app { padding: 18px 32px 60px; }
  nav { position: absolute; top: 15px; bottom: auto; width: 300px; box-shadow: inset 0 1px 0 rgb(255 255 255 / .1), inset 0 0 0 1px var(--edge); }
  nav button { min-height: 44px; }
  header { min-height: 56px; margin-bottom: 14px; }
  #home { grid-template-columns: 380px 1fr; align-items: start; gap: 24px 28px; }
  #home .left { grid-row: 1 / span 2; position: sticky; top: 24px; }
  .stage { height: 316px; }
  .orb { width: 248px; height: 248px; }
  .story { padding: 26px 26px 14px; }
}

#setup, #toggle:not([data-what=stop]) { --tone: #2ff0b2; --tone-2: #1597ff; }
#setup { display: grid; gap: 34px; max-width: 660px; margin: 14px auto 0; }
#setup section { display: grid; gap: 12px; }
#setup section > h2 { padding: 0 6px; }
.group { overflow: hidden; }
.switch { display: grid; grid-template-columns: 1fr auto; gap: 1px 18px; align-items: center; min-height: 72px; padding: 14px 18px; cursor: pointer; font-weight: 600; }
.group > * + * { box-shadow: inset 0 1px 0 var(--edge); }
.switch small { grid-column: 1; color: var(--soft); font-size: 14px; font-weight: 400; }
.switch input { appearance: none; -webkit-appearance: none; width: 58px; height: 34px; border-radius: 17px; background: rgb(255 255 255 / .12); box-shadow: inset 0 1px 3px rgb(0 0 0 / .5); position: relative; cursor: pointer; transition: background-color .3s, opacity .3s; grid-column: 2; grid-row: 1 / span 2; }
.switch input::after { content: """"; position: absolute; left: 4px; top: 4px; width: 26px; height: 26px; border-radius: 13px; background: #fff; box-shadow: 0 3px 9px rgb(0 0 0 / .45); transition: transform .55s var(--spring), width .2s; }
.switch input:checked { background: #1fd59b; }
.switch input:checked::after { transform: translateX(24px); }
.switch:active input:not(:disabled)::after { width: 32px; } .switch:active input:checked:not(:disabled)::after { transform: translateX(18px); }
.switch input:disabled { opacity: .45; }
.channel > summary { display: grid; grid-template-columns: 46px 1fr auto; gap: 0 14px; align-items: center; min-height: 82px; padding: 14px 18px; cursor: pointer; list-style: none; }
summary::-webkit-details-marker { display: none; }
.channel > summary:focus-visible, .switch input:focus-visible { outline-offset: -3px; border-radius: 28px; }
.logo { width: 46px; height: 46px; }
.channel summary p { font-size: 14px; }
.fold { width: 20px; height: 20px; color: var(--soft); transition: transform .5s var(--spring); }
details[open] > summary .fold { transform: rotate(180deg); }
.inside { display: grid; gap: 14px; padding: 20px 18px 20px; }
details[open] > .inside { animation: unfold .5s var(--out); }
@keyframes unfold { from { opacity: 0; transform: translateY(-14px); } }
@supports (interpolate-size: allow-keywords) {
  :root { interpolate-size: allow-keywords; }
  details::details-content { height: 0; overflow: clip; transition: height .5s var(--out), content-visibility .5s allow-discrete; }
  details[open]::details-content { height: auto; }
}
ol { list-style: none; padding: 0; display: grid; gap: 14px; counter-reset: step; }
ol li { position: relative; padding-left: 42px; min-height: 28px; counter-increment: step; }
ol li::before { content: counter(step); position: absolute; left: 0; top: -2px; display: grid; place-items: center; width: 28px; height: 28px; border-radius: 50%; background: color-mix(in srgb, var(--tone) 20%, transparent); color: var(--tone); font: 650 14px/1 var(--show); }
form { display: grid; gap: 14px; }
label.field { display: grid; gap: 6px; font-size: 14px; color: var(--soft); }
input[type=text], input[type=password] { width: 100%; min-height: 54px; padding: 0 16px; border: 0; border-radius: 16px; background: rgb(3 4 10 / .55); box-shadow: inset 0 0 0 1px rgb(255 255 255 / .16); font-size: 16px; color: var(--text); outline: 0; transition: box-shadow .25s; }
input[type=text]:focus, input[type=password]:focus { box-shadow: inset 0 0 0 2px var(--tone), 0 0 0 5px color-mix(in srgb, var(--tone) 18%, transparent); }
.deeper > summary { list-style: none; display: flex; align-items: center; justify-content: space-between; min-height: 48px; cursor: pointer; font-weight: 600; color: var(--tone); }
.deeper > .inside { padding: 10px 0 4px; }
.on { color: var(--good); } .problem { color: var(--bad); }

#door { min-height: 100dvh; display: grid; align-content: center; justify-items: center; gap: 12px; padding: 24px 20px; text-align: center; }
#door h1 { font-size: clamp(26px, 7.6vw, 34px); letter-spacing: -.025em; line-height: 1.08; }
#signin { width: 100%; max-width: 352px; margin-top: 14px; gap: 18px; }
.pass { text-align: center; padding: 20px 18px; } .pass b { color: var(--text, #f3f4fb); font-weight: 600; overflow-wrap: anywhere; }
.digits { margin: 0 0 10px; font: 650 38px/1.1 var(--show); font-variant-numeric: tabular-nums; letter-spacing: .05em; white-space: pre; } .digits span { display: inline-block; }
.cells { position: relative; display: grid; grid-template-columns: repeat(4, 1fr) 10px repeat(4, 1fr); gap: 5px; }
.cells span { position: relative; display: grid; place-items: center; aspect-ratio: 1 / 1.3; border-radius: 13px; background: rgb(255 255 255 / .06); box-shadow: inset 0 0 0 1px var(--edge); font: 650 23px/1 var(--show); transition: box-shadow .25s, background-color .25s; }
.cells em { font-style: normal; }
.cells span.full { background: rgb(255 255 255 / .11); }
.cells input:focus ~ span.next { box-shadow: inset 0 0 0 2px var(--tone), 0 0 0 5px color-mix(in srgb, var(--tone) 20%, transparent); }
.cells input:focus ~ span.next:not(.full)::after { content: """"; width: 2px; height: 40%; border-radius: 2px; background: var(--tone); animation: blink 1.1s steps(1, end) infinite; }
.cells span:nth-of-type(5) { grid-column: 6; }
.cells input { position: absolute; inset: 0; z-index: 1; height: 100%; min-height: 0; padding: 0; background: none; box-shadow: none !important; color: transparent; caret-color: transparent; font-size: 16px; cursor: text; }
.cells input::selection { background: none; }
.cells.wrong input ~ span, .cells.wrong input:focus ~ span.next { background: color-mix(in srgb, var(--bad) 15%, transparent); box-shadow: inset 0 0 0 1.6px var(--bad); color: #ffc2b8; }
.cells.wrong span::after { display: none; }
#wrong { min-height: 1.45em; }

#toast { position: fixed; z-index: 50; left: 0; right: 0; bottom: calc(98px + env(safe-area-inset-bottom)); margin: 0 auto; width: fit-content; max-width: min(480px, calc(100% - 32px)); display: flex; align-items: center; gap: 12px; padding: 12px 20px 12px 12px; border-radius: 26px; background: #232639; box-shadow: inset 0 1px 0 rgb(255 255 255 / .14), 0 22px 54px -12px rgb(0 0 0 / .9); font-weight: 560; opacity: 0; transform: translateY(26px) scale(.9); transition: opacity .2s, transform .6s var(--spring); pointer-events: none; }
#toast.show { opacity: 1; transform: none; }
#toast svg { width: 32px; height: 32px; padding: 7px; border-radius: 50%; background: color-mix(in srgb, var(--good) 22%, transparent); color: var(--good); fill: none; stroke: currentColor; stroke-width: 2.8; stroke-linecap: round; stroke-linejoin: round; flex: none; }
#toast path { stroke-dasharray: 1; stroke-dashoffset: 1; }
#toast.show path { stroke-dashoffset: 0; transition: stroke-dashoffset .45s var(--out) .16s; }
#toast.bad svg { background: color-mix(in srgb, var(--bad) 22%, transparent); color: var(--bad); }
#toast .no, #toast.bad .yes { display: none; } #toast.bad .no { display: inline; }
@media (min-width: 900px) { #toast { bottom: 32px; } }
@media (prefers-reduced-motion: reduce) { *, *::before, *::after { transition-duration: .01ms !important; animation-duration: .01ms !important; animation-iteration-count: 1 !important; animation-delay: 0s !important; } [data-sure]::after { animation-duration: 3s !important; } #live::before, #live::after { display: none; } }
</style>
</head>
<body>
<div class=""sky"" aria-hidden=""true""><i></i><i></i></div>
<svg width=""0"" height=""0"" hidden aria-hidden=""true"">
  <symbol id=""i-play"" viewBox=""0 0 24 24""><path d=""M8 5.2v13.6L19 12z""/></symbol>
  <symbol id=""i-stop"" viewBox=""0 0 24 24""><path d=""M7 7h10v10H7z""/></symbol>
  <symbol id=""i-pause"" viewBox=""0 0 24 24""><path d=""M8.5 6v12M15.5 6v12""/></symbol>
  <symbol id=""i-camp"" viewBox=""0 0 24 24""><path d=""M12 4 3 20h18zM12 4l1.6-2M12 4l-1.6-2M12 12l-4 8M12 12l4 8""/></symbol>
  <symbol id=""i-heart"" viewBox=""0 0 24 24""><path d=""M12 20.5C7 17 3 13.400 3 9.200A4.700 4.700 0 0 1 12 7a4.700 4.700 0 0 1 9 2.200c0 4.200-4 7.800-9 11.300zM12 10v5M9.500 12.500h5""/></symbol>
  <symbol id=""i-out"" viewBox=""0 0 24 24""><path d=""M10 4H6a2 2 0 0 0-2 2v12a2 2 0 0 0 2 2h4M15 8l4 4-4 4M19 12H9.500""/></symbol>
  <symbol id=""i-in"" viewBox=""0 0 24 24""><path d=""M14 4h4a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2h-4M10 8l4 4-4 4M14 12H3.500""/></symbol>
  <symbol id=""i-pad"" viewBox=""0 0 24 24""><path d=""M7 7h10a4.500 4.500 0 0 1 4.400 5.500l-.9 4a2.600 2.600 0 0 1-4.600 1L14.500 16h-5l-1.400 1.500a2.600 2.600 0 0 1-4.600-1l-.9-4A4.500 4.500 0 0 1 7 7zM8 10v3M6.500 11.500h3M15.500 11.500h.01M18 11.500h.01""/></symbol>
  <symbol id=""i-tune"" viewBox=""0 0 24 24""><path d=""M4 8h8M18 8h2M4 16h2M12 16h8M15 5.500a2.500 2.500 0 1 0 0 5 2.500 2.500 0 0 0 0-5zM9 13.500a2.500 2.500 0 1 0 0 5 2.500 2.500 0 0 0 0-5z""/></symbol>
  <symbol id=""i-grow"" viewBox=""0 0 24 24""><path d=""M14 4h6v6M20 4l-7 7M10 20H4v-6M4 20l7-7""/></symbol>
  <symbol id=""i-shrink"" viewBox=""0 0 24 24""><path d=""M6 6l12 12M18 6 6 18""/></symbol>
  <symbol id=""i-warning"" viewBox=""0 0 24 24""><path d=""M12 4 2.800 19.500h18.400zM12 10v4.500M12 17h.01""/></symbol>
  <symbol id=""i-good"" viewBox=""0 0 24 24""><path d=""M5 12.500l4.500 4.500L19 7.500""/></symbol>
  <symbol id=""i-info"" viewBox=""0 0 24 24""><path d=""M12 3.500 14 10l6.500 2-6.500 2-2 6.500L10 14l-6.500-2L10 10z""/></symbol>
  <symbol id=""i-fold"" viewBox=""0 0 24 24""><path d=""M5 9l7 7 7-7""/></symbol>
  <symbol id=""i-lock"" viewBox=""0 0 24 24""><path d=""M6.500 10.500h11a1.500 1.500 0 0 1 1.500 1.500v7a1.500 1.500 0 0 1-1.500 1.500h-11A1.500 1.500 0 0 1 5 19v-7a1.500 1.500 0 0 1 1.500-1.500zM8 10.500V7.500a4 4 0 0 1 8 0v3M12 14.500v2.500""/></symbol>
  <symbol id=""i-plug"" viewBox=""0 0 24 24""><path d=""M9 3v5M15 3v5M6 8h12v3a6 6 0 0 1-12 0zM12 17v4""/></symbol>
  <symbol id=""i-load"" viewBox=""0 0 24 24""><path d=""M7 3h10M7 21h10M8 3v4l4 5 4-5V3M8 21v-4l4-5 4 5v4""/></symbol>
</svg>

<main id=""door"" hidden>
  <div class=""stage"" id=""door-stage""></div>
  <h1>Connect this device</h1>
  <p class=""soft"">Type the code from the ExRemote window on your PC. Not at home? Write ""code"" to your Telegram or Discord bot.</p>
  <form id=""signin"">
    <div class=""cells"" id=""cells""><input type=""text"" id=""code"" inputmode=""numeric"" autocomplete=""one-time-code"" maxlength=""9"" aria-label=""Code"" aria-describedby=""wrong"" required><span></span><span></span><span></span><span></span><span></span><span></span><span></span><span></span></div>
    <button class=""main"">Connect</button>
  </form>
  <p class=""problem"" id=""wrong"" role=""alert""></p>
</main>

<div id=""app"" hidden>
  <header><p class=""brand"">ExRemote</p><p id=""link""><i></i><span id=""link-text"">Connecting</span></p></header>
  <nav id=""nav"" aria-label=""Pages""><i></i><button id=""to-home"" aria-current=""page""><svg class=""icon""><use href=""#i-pad""/></svg>Control</button><button id=""to-setup""><svg class=""icon""><use href=""#i-tune""/></svg>Settings</button></nav>

  <main id=""home"">
    <div class=""left"">
      <div class=""stage"" id=""stage""><div class=""orb"" id=""orb""><canvas id=""glass"" aria-hidden=""true""></canvas><div class=""core"" id=""life"" role=""img""><b id=""percent"" hidden></b><span id=""percent-name"" hidden>Life</span><svg class=""icon"" id=""sign""><use href=""#i-lock""/></svg></div></div></div>
      <section class=""now"" id=""now"">
        <h1 id=""title"">Connecting</h1>
        <p class=""soft"" id=""who""></p>
        <p id=""doing""></p>
      </section>
      <div class=""do"">
        <button class=""main"" id=""toggle"" data-what=""run"" disabled><span class=""swap""><svg class=""icon""><use href=""#i-play""/></svg><svg class=""icon""><use href=""#i-stop""/></svg></span><span id=""toggle-text"">Start bot</span></button>
        <button class=""tile"" data-do=""hideout""><svg class=""icon""><use href=""#i-camp""/></svg>Hideout</button>
        <button class=""tile"" data-do=""revive""><svg class=""icon""><use href=""#i-heart""/></svg>Revive</button>
        <button class=""tile"" id=""door-button""><svg class=""icon""><use href=""#i-out""/></svg><span>Log out</span></button>
      </div>
    </div>
    <section class=""card view"" aria-label=""Game picture"">
      <div class=""screen"" id=""screen"">
        <img id=""picture"" alt=""The game right now"" draggable=""false"" hidden>
        <p class=""badge"" id=""badge"" hidden><i></i>Live</p>
        <div class=""tools"" id=""tools"" hidden><button id=""pause"" aria-label=""Pause the picture""><svg class=""icon""><use href=""#i-pause""/></svg></button><button id=""grow"" aria-label=""Full screen""><svg class=""icon""><use href=""#i-grow""/></svg></button></div>
        <div class=""over"" id=""over""><button class=""main"" id=""live"" aria-label=""Show the game""><svg class=""icon""><use href=""#i-play""/></svg></button><p id=""why"">Show the game</p></div>
      </div>
      <div class=""keys""><button data-key=""enter"">Enter</button><button data-key=""escape"">Esc</button><button data-key=""space"">Space</button></div>
      <p class=""soft small"" id=""hint"">Tap the picture to click there in the game.</p>
    </section>
    <section class=""card story"">
      <h2>What happened</h2>
      <ul class=""log"" id=""log""></ul>
      <button id=""more"" hidden>Show everything</button>
      <p class=""soft"" id=""quiet"">Nothing yet. Warnings show up here.</p>
    </section>
  </main>

  <main id=""setup"" hidden>
    <section>
      <h2>Warnings on your phone</h2>
      <details class=""card group channel"" id=""telegram"">
        <summary><svg class=""logo"" viewBox=""0 0 256 256"" aria-hidden=""true""><path fill=""#2aa5e4"" d=""M128 0a128 128 0 1 0 0 256 128 128 0 0 0 0-256z""/><path fill=""#fff"" d=""M57.940 126.648c37.320-16.256 62.200-26.974 74.640-32.152 35.560-14.786 42.940-17.354 47.760-17.441 1.060-.017 3.420.245 4.960 1.490 1.280 1.050 1.640 2.470 1.820 3.467.16.996.38 3.266.2 5.038-1.920 20.240-10.260 69.356-14.500 92.026-1.780 9.592-5.320 12.808-8.740 13.122-7.440.684-13.080-4.912-20.280-9.630-11.260-7.386-17.620-11.982-28.560-19.188-12.640-8.328-4.440-12.906 2.760-20.386 1.880-1.958 34.640-31.748 35.260-34.450.08-.338.16-1.598-.6-2.262-.74-.666-1.840-.438-2.640-.258-1.140.256-19.120 12.152-54 35.686-5.100 3.508-9.720 5.218-13.880 5.128-4.560-.098-13.360-2.584-19.900-4.708-8-2.606-14.380-3.984-13.820-8.410.28-2.304 3.460-4.662 9.520-7.072z""/></svg><div><h3>Telegram</h3><p id=""tg-state""></p></div><svg class=""icon fold""><use href=""#i-fold""/></svg></summary>
        <div class=""inside"">
          <form id=""tg-form"">
            <ol>
              <li>Open <a href=""https://t.me/BotFather"" target=""_blank"" rel=""noopener noreferrer"">@BotFather</a> in Telegram and send <b>/newbot</b>. Choose any name.</li>
              <li>It answers with a token. Paste it here.</li>
            </ol>
            <label class=""field"">Bot token<input type=""password"" name=""token"" autocomplete=""off"" required></label>
            <button class=""main"">Connect Telegram</button>
          </form>
          <a class=""main"" id=""tg-link"" target=""_blank"" rel=""noopener noreferrer"" hidden>Open your bot and press Start</a>
          <button class=""risky"" id=""tg-off"" hidden>Disconnect Telegram</button>
        </div>
      </details>
      <details class=""card group channel"" id=""discord"">
        <summary><svg class=""logo"" viewBox=""0 0 256 256"" aria-hidden=""true""><path fill=""#5865f2"" d=""M128 0a128 128 0 1 0 0 256 128 128 0 0 0 0-256z""/><path fill=""#fff"" transform=""translate(51 68) scale(.6)"" d=""M216.856 16.597A208.502 208.502 0 0 0 164.042 0c-2.275 4.113-4.933 9.645-6.766 14.046-19.692-2.961-39.203-2.961-58.533 0-1.832-4.400-4.550-9.933-6.846-14.046a207.809 207.809 0 0 0-52.855 16.638C5.618 67.147-3.443 116.400 1.087 164.956c22.169 16.555 43.653 26.612 64.775 33.193A161.094 161.094 0 0 0 79.735 175.300a136.413 136.413 0 0 1-21.846-10.632 108.636 108.636 0 0 0 5.356-4.237c42.122 19.702 87.890 19.702 129.510 0a131.660 131.660 0 0 0 5.355 4.237 136.070 136.070 0 0 1-21.886 10.653c4.006 8.020 8.638 15.670 13.873 22.848 21.142-6.580 42.646-16.637 64.815-33.213 5.316-56.288-9.080-105.090-38.056-148.360zM85.474 135.095c-12.645 0-23.015-11.805-23.015-26.180s10.149-26.200 23.015-26.200c12.867 0 23.236 11.804 23.015 26.200.02 14.375-10.148 26.180-23.015 26.180zm85.051 0c-12.645 0-23.014-11.805-23.014-26.180s10.148-26.200 23.014-26.200c12.867 0 23.236 11.804 23.015 26.200 0 14.375-10.148 26.180-23.015 26.180z""/></svg><div><h3>Discord</h3><p id=""dc-state""></p></div><svg class=""icon fold""><use href=""#i-fold""/></svg></summary>
        <div class=""inside"">
          <form id=""hook-form"">
            <p>For warnings only: on your own server open Server Settings, Integrations, Webhooks, create one and copy its address.</p>
            <label class=""field"">Webhook address<input type=""password"" name=""url"" autocomplete=""off"" required></label>
            <button class=""main"">Connect the webhook</button>
          </form>
          <button class=""risky"" id=""hook-off"" hidden>Disconnect the webhook</button>
          <details class=""deeper"" id=""bot-setup"">
            <summary>Control the bot from Discord as well<svg class=""icon fold""><use href=""#i-fold""/></svg></summary>
            <div class=""inside"">
              <form id=""bot-form"">
                <ol>
                  <li>Open the <a href=""https://discord.com/developers/applications"" target=""_blank"" rel=""noopener noreferrer"">Developer Portal</a>, press New Application, then Bot, then Reset Token, and copy the token.</li>
                  <li>Under Installation copy the install link, open it and add the bot to a server you are on.</li>
                  <li>In Discord switch on User Settings, Advanced, Developer Mode. Right-click your name and copy your user ID.</li>
                </ol>
                <label class=""field"">Bot token<input type=""password"" name=""token"" autocomplete=""off"" required></label>
                <label class=""field"">Your user ID<input type=""text"" name=""user"" inputmode=""numeric"" autocomplete=""off"" required></label>
                <button class=""main"">Connect the bot</button>
              </form>
            </div>
          </details>
          <button class=""risky"" id=""bot-off"" hidden>Disconnect the bot</button>
        </div>
      </details>
      <div class=""card group"">
        <label class=""switch"">Send a picture of the game along<small>It goes to Telegram or Discord with every warning</small><input type=""checkbox"" role=""switch"" data-switch=""picture""></label>
        <label class=""switch"">Also send deaths and level-ups<small>Otherwise only when something needs you</small><input type=""checkbox"" role=""switch"" data-switch=""everything""></label>
      </div>
      <button id=""test"">Send a test warning</button>
    </section>
    <section>
      <h2>Behaviour</h2>
      <div class=""card group"">
        <label class=""switch"">Log back in by itself<small>When the bot was running and the connection is lost</small><input type=""checkbox"" role=""switch"" id=""auto""></label>
        <label class=""switch"">Clicks from this page<small>Tap the picture, Enter, Esc and Space</small><input type=""checkbox"" role=""switch"" data-switch=""control""></label>
      </div>
    </section>
    <section>
      <h2>Devices</h2>
      <button id=""invite"">Connect another device</button>
      <div class=""card pass"" id=""pass"" hidden>
        <p class=""digits"" id=""pass-code"" aria-live=""polite""></p>
        <p class=""soft small"">Open <b id=""pass-url""></b> on the other device and type this code. It works once, for ten minutes.</p>
      </div>
      <button class=""risky"" id=""forget"">Disconnect all devices</button>
      <p class=""soft small"">A device stays connected for 90 days. <span id=""version""></span></p>
    </section>
  </main>
</div>
<div id=""toast"" role=""status""><svg viewBox=""0 0 24 24"" aria-hidden=""true""><path class=""yes"" pathLength=""1"" d=""M4 13l5.500 5.500L20 7""/><path class=""no"" pathLength=""1"" d=""M12 3v11M12 20v.5""/></svg><span id=""toast-text""></span></div>

<script type=""x-shader/x-fragment"" id=""orb-shader"" nonce=""%NONCE%"">
precision highp float;
uniform vec2 size;
uniform float flow, sweep, level, energy, busy, flash, awake;
uniform vec3 tone, tone2;
float hash(vec2 p) { p = fract(p * vec2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
float noise(vec2 p) { vec2 i = floor(p), f = fract(p); f = f * f * (3. - 2. * f); return mix(mix(hash(i), hash(i + vec2(1, 0)), f.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), f.x), f.y); }
float cloud(vec2 p) { float v = 0., a = .5; for (int i = 0; i < 4; i++) { v += a * noise(p); p = mat2(1.6, 1.2, -1.2, 1.6) * p + 7.3; a *= .5; } return v; }
void main() {
  vec2 p = (gl_FragCoord.xy * 2. - size) / size.x * 1.36;
  float r = length(p), px = 2.72 / size.x, a = fract(atan(p.x, p.y) / 6.2832 + 1.);
  vec3 c = vec3(0); float o = 0.;
  float inside = smoothstep(px, -px, r - 1.);
  if (inside > 0.) {
    float z = sqrt(max(0., 1. - r * r));
    vec2 q = p * (1.55 - .55 * z);
    vec2 w = vec2(cloud(q * 1.5 + vec2(0, flow * .22)), cloud(q * 1.5 + vec2(5.2, -flow * .18)));
    float m = cloud(q * 1.9 + w * 2.6 + vec2(flow * .1, -flow * .26));
    float top = level * 2. - 1., h = .022 + .03 * energy + .05 * busy;
    float near = top + h * sin(p.x * 4.6 + flow * 2.) + h * .55 * sin(p.x * 9.3 - flow * 2.9);
    float far = top + .055 * z + h * sin(p.x * 4.1 - flow * 1.7 + 1.4) + h * .5 * sin(p.x * 8. + flow * 2.3);
    float wet = smoothstep(px * 1.5, -px * 1.5, p.y - near), rear = smoothstep(px * 1.5, -px * 1.5, p.y - far);
    float deep = clamp((near - p.y) * .7, 0., 1.);
    vec3 air = vec3(.028, .032, .062) + tone2 * .1 * m + tone * .1 * pow(r, 5.);
    vec3 body = mix(tone2 * .62, tone, smoothstep(.36, .74, m + .16 - deep * .3));
    body += tone * pow(smoothstep(.42, .86, m), 2.) * (.55 + .5 * energy);
    body *= .5 + .62 * smoothstep(1., .1, r) + .2 * (1. - deep);
    vec2 g = vec2(p.x * 7., p.y * 7. - flow * (1.1 + energy)); vec2 k = floor(g); float s = hash(k);
    vec2 d = fract(g) - .5 - vec2((hash(k + 3.) - .5) * .5 + sin(s * 40. + flow) * .1, (hash(k + 9.) - .5) * .7);
    body += (tone * .5 + .5) * smoothstep(.04 + .12 * hash(k + 5.), .015, length(d)) * step(.78, s) * .5;
    c = mix(air, mix(air, tone2 * .5 + tone * .16, .85), rear);
    c = mix(c, body, wet);
    c += (tone * .6 + .4) * smoothstep(.022, 0., abs(p.y - near)) * .8 * step(.02, level) * smoothstep(1., .82, r);
    c *= 1. - .42 * smoothstep(.85, .1, length(p * vec2(1., 1.7)));
    c = mix(vec3(dot(c, vec3(.3, .5, .2))) * .75, c, awake);
    float rim = pow(1. - z, 2.6);
    c += mix(vec3(.5), tone, .75) * rim * (.42 + .25 * energy);
    float side = dot(normalize(p + 1e-4), normalize(vec2(-.62, .78)));
    c += vec3(1) * smoothstep(.075, 0., abs(r - .82)) * smoothstep(.82, 1., side) * .5;
    c += (tone * .4 + .6) * smoothstep(.55, 0., length((p - vec2(-.32, .48)) * vec2(1., 1.2))) * .09;
      c += vec3(1) * smoothstep(.05, .0, abs(r - .93)) * smoothstep(.55, 1., dot(normalize(p + 1e-4), normalize(vec2(.55, -.8)))) * .3;
    o = inside; c *= inside;
  }
  float halo = exp(-max(0., r - 1.) * 9.) * (1. - inside) * (.34 + .16 * energy) * mix(.35, 1., awake);
  float cell = abs(fract(a * 72.) - .5) * 2.; a = fract(floor(a * 72. + .5) / 72.);
  float ticks = smoothstep(.5, .36, 1. - cell) * smoothstep(px, -px, abs(r - 1.16) - .032);
  float tail = pow(fract(a - sweep), mix(7., 3., busy));
  float lit = max(.13, max(tail * max(energy, busy), smoothstep(.0, .01, level - a) * .42 * awake));
  float wave = smoothstep(.045, 0., abs(r - 1. - flash * .34)) * (1. - flash) * step(.001, flash) * (1. - inside);
  float fade = smoothstep(1.36, 1.24, r);
  vec3 ring = mix(tone, vec3(1), tail * .5 * max(energy, busy)) * ticks * lit;
  c += (tone * halo + ring + tone * wave) * fade;
  o = clamp(o + (halo + ticks * lit + wave) * fade, 0., 1.);
  gl_FragColor = vec4(c, o);
}
</script>
<script nonce=""%NONCE%"">
""use strict"";
const $ = id => document.getElementById(id), all = q => document.querySelectorAll(q);
const calm = matchMedia(""(prefers-reduced-motion: reduce)""), OUT = ""cubic-bezier(.16, 1, .3, 1)"";
let state = null, live = false, waiting = null, timer = 0, toastTimer = 0;
const move = (el, frames, ms, more) => calm.matches ? null : el.animate(frames, { duration: ms, easing: OUT, fill: ""backwards"", ...more });
const buzz = ms => { if (navigator.vibrate && navigator.userActivation && navigator.userActivation.hasBeenActive) navigator.vibrate(ms); };

async function call(path, body) {
  const r = await fetch(path, body ? { method: ""POST"", headers: { ""Content-Type"": ""application/json"" }, body: JSON.stringify(body) } : undefined);
  const a = await r.json().catch(() => ({}));
  if (r.status === 401) { showDoor(); throw new Error(""signed out""); }
  if (!r.ok) throw new Error(a.error || ""That did not work"");
  return a;
}
function toast(text, bad) {
  $(""toast"").className = bad ? ""bad"" : """";
  $(""toast-text"").textContent = text;
  $(""toast"").offsetWidth;
  $(""toast"").classList.add(""show"");
  if (bad) buzz([30, 40, 30]);
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => $(""toast"").classList.remove(""show""), 4500);
}
const complain = e => { if (e.message !== ""signed out"") toast(e instanceof TypeError ? ""Your PC does not answer"" : e.message, true); };
function words(el, text, small) {
  if (el.textContent === text) return;
  const first = !el.textContent;
  el.textContent = text;
  if (!first) move(el, small ? [{ opacity: 0, transform: ""translateY(6px)"" }, {}] : [{ opacity: 0, transform: ""translateY(14px) scale(.97)"", filter: ""blur(8px)"" }, {}], small ? 260 : 560);
}

const TONES = { run: [""2ff0b2"", ""1597ff""], idle: [""a596ff"", ""d255f0""], alarm: [""ff6a55"", ""ff2f6d""], wait: [""ffc552"", ""ff7a3d""], away: [""7f8aa6"", ""46506c""] };
const orb = { want: { level: .5, energy: 0, busy: 0, awake: 0 }, now: { level: 0, energy: 0, busy: 0, awake: 0 }, flow: Math.random() * 40, sweep: 0, flash: 0, tone: ""away"", rgb: [.5, .54, .65, .27, .31, .42], seen: true };
(function () {
  const canvas = $(""glass""), gl = canvas.getContext(""webgl"", { alpha: true, premultipliedAlpha: true, antialias: false, powerPreference: ""low-power"" });
  if (!gl) { $(""orb"").classList.add(""flat""); orb.paint = () => {}; return; }
  const part = (type, text) => { const s = gl.createShader(type); gl.shaderSource(s, text); gl.compileShader(s); return s; };
  let at;
  function build() {
    const p = gl.createProgram();
    gl.attachShader(p, part(gl.VERTEX_SHADER, ""attribute vec2 p; void main() { gl_Position = vec4(p, 0, 1); }""));
    gl.attachShader(p, part(gl.FRAGMENT_SHADER, $(""orb-shader"").textContent));
    gl.linkProgram(p);
    if (!gl.getProgramParameter(p, gl.LINK_STATUS)) { $(""orb"").classList.add(""flat""); at = null; return; }
    gl.useProgram(p);
    gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer());
    gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 3, -1, -1, 3]), gl.STATIC_DRAW);
    gl.enableVertexAttribArray(0); gl.bindAttribLocation(p, 0, ""p"");
    gl.vertexAttribPointer(gl.getAttribLocation(p, ""p""), 2, gl.FLOAT, false, 0, 0);
    at = {};
    for (const n of [""size"", ""flow"", ""sweep"", ""level"", ""energy"", ""busy"", ""flash"", ""awake"", ""tone"", ""tone2""]) at[n] = gl.getUniformLocation(p, n);
  }
  build();
  canvas.addEventListener(""webglcontextlost"", e => { e.preventDefault(); at = null; });
  canvas.addEventListener(""webglcontextrestored"", build);
  new IntersectionObserver(e => { orb.seen = e[0].isIntersecting; }).observe(canvas);
  let last = 0;
  orb.paint = t => {
    const wait = calm.matches ? 500 : 30, dt = Math.min(.1, (t - last) / 1000);
    if (!at || !orb.seen || t - last < wait) return;
    last = t;
    const n = orb.now, w = orb.want, k = calm.matches ? 1 : 1 - Math.exp(-dt * 3.2);
    for (const i in w) n[i] += (w[i] - n[i]) * k;
    TONES[orb.tone].join("""").match(/../g).forEach((h, i) => orb.rgb[i] += (parseInt(h, 16) / 255 - orb.rgb[i]) * k);
    if (!calm.matches) { orb.flow += dt * (.45 + n.energy * .75 + n.busy * 1.2); orb.sweep = (orb.sweep + dt * (.16 + n.busy * .75)) % 1; }
    if (orb.flash) { orb.flash += dt * 1.3; if (orb.flash >= 1) orb.flash = 0; }
    const side = Math.round(canvas.clientWidth * Math.min(devicePixelRatio || 1, 2));
    if (canvas.width !== side) { canvas.width = canvas.height = side; gl.viewport(0, 0, side, side); }
    gl.uniform2f(at.size, side, side);
    gl.uniform1f(at.flow, orb.flow); gl.uniform1f(at.sweep, orb.sweep); gl.uniform1f(at.flash, orb.flash);
    for (const i in n) gl.uniform1f(at[i], n[i]);
    gl.uniform3fv(at.tone, orb.rgb.slice(0, 3)); gl.uniform3fv(at.tone2, orb.rgb.slice(3));
    gl.clearColor(0, 0, 0, 0); gl.clear(gl.COLOR_BUFFER_BIT); gl.drawArrays(gl.TRIANGLES, 0, 3);
  };
  (function loop(t) { orb.paint(t); requestAnimationFrame(loop); })(0);
})();
function tone(name) { orb.tone = name; document.body.dataset.tone = name; }
function sign(icon) { const use = $(""sign"").firstElementChild, to = ""#i-"" + icon; if (use.getAttribute(""href"") !== to) { use.setAttribute(""href"", to); move($(""sign""), [{ opacity: 0, transform: ""scale(.5)"", filter: ""blur(8px)"" }, {}], 500); } }
let shown = null;
function percent(v) {
  const hide = v == null;
  $(""percent"").hidden = $(""percent-name"").hidden = hide; $(""sign"").toggleAttribute(""hidden"", !hide);
  if (hide) { shown = null; return; }
  const from = shown == null ? 0 : shown, to = Math.round(v), began = performance.now();
  if (from === to && $(""percent"").textContent) return;
  shown = to;
  (function step(t) { const k = calm.matches ? 1 : Math.min(1, Math.max(0, (t - began) / 700)); if (shown !== to) return; $(""percent"").textContent = Math.round(from + (to - from) * (1 - Math.pow(1 - k, 3))); if (k < 1) requestAnimationFrame(step); })(began);
}
function place(stage, from, to) {
  const a = $(""orb"").getBoundingClientRect();
  from.hidden = true; to.hidden = false; scrollTo(0, 0);
  if ($(""orb"").parentElement === stage) return;
  stage.append($(""orb""));
  const b = $(""orb"").getBoundingClientRect();
  if (a.width) move($(""orb""), [{ transform: `translate(${a.left - b.left}px, ${a.top - b.top}px) scale(${a.width / b.width})`, transformOrigin: ""0 0"" }, { transform: ""none"", transformOrigin: ""0 0"" }], 900);
}
const arrive = (list, gap = 60) => list.forEach((el, i) => move(el, [{ opacity: 0, transform: ""translateY(26px)"" }, {}], 760, { delay: i * gap }));

function showDoor() {
  clearTimeout(timer); live = false; waiting = null; full(false);
  if (!$(""door"").hidden) return;
  place($(""door-stage""), $(""app""), $(""door"")); tone(""idle""); percent(null); sign(""lock""); Object.assign(orb.want, { level: .3, energy: 0, busy: 0, awake: 1 });
  arrive([...$(""door"").children].slice(1));
}
async function signIn(code) {
  $(""wrong"").textContent = """"; $(""cells"").classList.remove(""wrong""); orb.want.busy = 1;
  try {
    await call(""/api/login"", { code });
    if (!$(""door"").hidden) {
      tone(""run""); orb.flash = .01; Object.assign(orb.want, { level: 1, busy: 0 });
      const boxes = [...all(""#cells span"")], middle = $(""cells"").getBoundingClientRect();
      boxes.forEach((c, i) => { const b = c.getBoundingClientRect(); move(c, [{}, { transform: `translateX(${middle.left + middle.width / 2 - b.left - b.width / 2}px) scale(.3)`, opacity: 0 }], 420, { delay: Math.abs(i - 3.5) * 26, easing: ""cubic-bezier(.55, 0, .2, 1)"", fill: ""both"" }); });
      if (!calm.matches) await new Promise(r => setTimeout(r, 520));
    }
    await refresh();
    all(""#cells span"").forEach(c => c.getAnimations().forEach(a => a.cancel()));
    $(""code"").value = """"; cells();
  } catch (e) {
    showDoor(); orb.want.busy = 0;
    $(""cells"").classList.add(""wrong""); $(""code"").select();
    $(""wrong"").textContent = e instanceof TypeError ? ""Your PC does not answer"" : e.message;
    move($(""cells""), [{ transform: ""translateX(-7px)"" }, { transform: ""translateX(6px)"" }, { transform: ""translateX(-3px)"" }, {}], 340);
  }
}
function cells(typed) {
  const v = $(""code"").value.replace(/\D/g, """").slice(0, 8);
  if ($(""code"").value !== v) $(""code"").value = v;
  all(""#cells span"").forEach((c, i) => {
    const had = c.textContent;
    if (had !== (v[i] || """")) { c.textContent = v[i] || """"; if (v[i]) move(c, [{ transform: ""scale(1.22)"" }, {}], 380); }
    c.classList.toggle(""full"", i < v.length); c.classList.toggle(""next"", i === Math.min(v.length, 7));
  });
  if (typed) { $(""cells"").classList.remove(""wrong""); $(""wrong"").textContent = """"; if (v.length === 8) $(""signin"").requestSubmit(); }
}
$(""code"").oninput = () => cells(true);
$(""signin"").onsubmit = e => { e.preventDefault(); signIn($(""code"").value); };
cells();

async function refresh() {
  clearTimeout(timer);
  try { draw(await call(""/api/state"")); }
  catch (e) {
    if (e.message === ""signed out"") return;
    enter(); tone(""away""); percent(null); sign(""plug""); Object.assign(orb.want, { level: .22, energy: 0, busy: 0, awake: 0 });
    words($(""link-text""), ""Offline"", true); words($(""title""), ""PC not reachable""); words($(""who""), """", true);
    words($(""doing""), ""Is it on, and is your phone in the same network?"", true);
    all("".do button, [data-key]"").forEach(b => b.disabled = true);
  }
  if (!document.hidden) timer = setTimeout(refresh, waiting ? 700 : 2000);
}
document.addEventListener(""visibilitychange"", () => { if (!document.hidden && $(""door"").hidden) { refresh(); if (live) look(); } });
function enter() {
  if (!$(""app"").hidden) return;
  place($(""stage""), $(""door""), $(""app""));
  arrive([$(""title""), $(""who""), $(""doing""), ...all("".do > *""), ...all(""#home > section"")], 45);
}

function draw(s) {
  state = s;
  enter();
  const inGame = s.connected && s.where === ""game"", bot = s.bot, running = !!(bot && bot.running), out = s.where === ""login"" || s.where === ""characters"";
  const trouble = s.connected && (s.problem || out && !s.login), alarm = trouble && (s.log.find(e => e.level === ""warning"") || {}).text;
  tone(!s.connected ? ""away"" : waiting || s.login || s.where === ""loading"" ? ""wait"" : trouble ? ""alarm"" : running ? ""run"" : ""idle"");
  const life = inGame && s.life != null ? Math.max(0, Math.min(100, s.life)) : null;
  percent(life); if (life == null) sign(!s.connected ? ""plug"" : out ? ""in"" : ""load"");
  $(""life"").setAttribute(""aria-label"", life == null ? s.title : ""Life "" + Math.round(life) + "" percent"");
  Object.assign(orb.want, { level: life == null ? s.connected ? .42 : .22 : life / 100, energy: running && inGame ? 1 : 0, busy: waiting || s.login || s.where === ""loading"" ? 1 : 0, awake: s.connected ? 1 : 0 });
  words($(""link-text""), s.connected ? ""Connected"" : ""No game"", true);
  words($(""title""), s.title === ""In the game, bot stopped"" ? ""Bot stopped"" : s.title);
  words($(""who""), s.name ? [s.name, ""level "" + s.level, inGame && s.area].filter(Boolean).join("" \u00b7 "") : """", true);
  words($(""doing""), !s.connected ? ""The game is closed, or the ExRemote plugin is off."" : s.login || (s.problem && alarm) || (bot ? plain(bot.status || """", running) : ""Pinguu-Pilot is not switched on.""), true);
  const toggle = $(""toggle""), sent = waiting && waiting.what;
  const next = out ? ""login"" : running ? ""stop"" : ""run"";
  if (toggle.dataset.what !== next) { toggle.dataset.what = next; if (next !== ""stop"") toggle.querySelector(""use"").setAttribute(""href"", next === ""login"" ? ""#i-in"" : ""#i-play""); }
  words($(""toggle-text""), (sent === next ? { login: ""Logging in"", stop: ""Stopping"", run: ""Starting"" } : { login: ""Log in"", stop: ""Stop bot"", run: ""Start bot"" })[next], true);
  toggle.disabled = !s.connected || !!waiting || !out && (!bot || !inGame && !running);
  all(""[data-do]"").forEach(b => { b.disabled = !inGame || !!waiting; b.classList.toggle(""busy"", sent === b.dataset.do); });
  const door = $(""door-button"");
  door.disabled = !inGame || !!waiting;
  door.classList.toggle(""busy"", sent === ""logout"");
  all(""[data-key]"").forEach(b => b.disabled = !s.control);
  $(""hint"").textContent = s.control ? ""Tap the picture to click there in the game."" : ""Clicks from this page are switched off in the settings."";
  story(s.log);

  const tg = s.telegram, dc = s.discord;
  if (document.activeElement !== $(""auto"")) $(""auto"").checked = !!s.auto;
  $(""auto"").disabled = !s.connected;
  all(""[data-switch]"").forEach(i => i.checked = !!s[i.dataset.switch]);
  $(""tg-form"").hidden = tg.set;
  $(""tg-off"").hidden = !tg.set;
  if (tg.link && $(""tg-link"").hidden) $(""telegram"").open = true;
  $(""tg-link"").hidden = !tg.link;
  if (tg.link) $(""tg-link"").href = tg.link;
  say($(""tg-state""), tg.problem, tg.ready ? ""Connected with @"" + tg.name : tg.set ? ""One step left: tell the bot who you are."" : ""Warnings and buttons"", tg.ready);
  $(""hook-form"").hidden = dc.hook || dc.bot;
  $(""hook-off"").hidden = !dc.hook;
  $(""bot-setup"").hidden = dc.bot;
  $(""bot-off"").hidden = !dc.bot;
  say($(""dc-state""), dc.problem, dc.bot ? ""The bot is connected. Write it a direct message."" : dc.hook ? ""The webhook is connected"" : ""Warnings in your own channel"", dc.bot || dc.hook);
  $(""test"").disabled = !(tg.ready || dc.hook || dc.bot);
  $(""version"").textContent = ""ExRemote "" + s.version;

  if (waiting) {
    const o = s.orders.find(o => o.id === waiting.id);
    if (!o || o.done) {
      const b = waiting.button;
      waiting = null;
      if (o) { toast(o.text, !o.ok); if (o.ok) { orb.flash = .01; if (b) { b.classList.remove(""done""); b.offsetWidth; b.classList.add(""done""); } } }
      draw(s);
    }
  }
}
function plain(status, running) {
  if (running || !status.startsWith(""stopped: "")) return status;
  const why = status.slice(9);
  return why === ""hotkey"" ? ""Stopped with its key"" : why[0].toUpperCase() + why.slice(1);
}
function say(p, problem, text, on) { p.textContent = problem || text; p.className = problem ? ""problem"" : on ? ""on"" : ""soft""; }

const rows = new Map();
let everything = false;
function row(e) {
  const li = document.createElement(""li""), t = document.createElement(""time""), p = document.createElement(""p""), mark = document.createElement(""span""), at = new Date(e.at * 1000);
  li.className = e.level;
  mark.className = ""mark"";
  const svg = document.createElementNS(""http://www.w3.org/2000/svg"", ""svg""), use = document.createElementNS(""http://www.w3.org/2000/svg"", ""use"");
  svg.setAttribute(""class"", ""icon""); use.setAttribute(""href"", ""#i-"" + (e.level === ""warning"" || e.level === ""good"" ? e.level : ""info""));
  svg.append(use); mark.append(svg);
  t.dateTime = at.toISOString();
  t.textContent = at.toLocaleTimeString([], { hour: ""2-digit"", minute: ""2-digit"", hour12: false });
  p.textContent = e.text;
  li.append(mark, p, t);
  return li;
}
function story(log) {
  const list = $(""log""), first = !rows.size, seen = new Set(), twin = {}, fresh = [], want = [];
  for (const e of [...log].reverse()) {
    let key = e.at + e.text; twin[key] = (twin[key] || 0) + 1; key += ""#"" + twin[key];
    seen.add(key);
    if (!rows.has(key)) { rows.set(key, row(e)); fresh.push(rows.get(key)); }
    want.unshift(rows.get(key));
  }
  for (const [key, li] of rows) if (!seen.has(key)) { li.remove(); rows.delete(key); }
  const show = everything ? want : want.slice(0, 8), before = list.offsetHeight;
  if (show.length !== list.children.length || show.some((li, i) => li !== list.children[i])) {
    list.replaceChildren(...show);
    if (!first && !everything) {
      const grown = fresh.reduce((h, li) => h + li.offsetHeight, 0);
      show.forEach(li => fresh.includes(li) ? move(li, [{ opacity: 0, transform: ""translateY(-18px) scale(.94)"" }, {}], 620) : before && move(li, [{ transform: `translateY(${-grown}px)` }, {}], 620));
    }
  }
  $(""more"").hidden = everything || want.length <= 8;
  $(""quiet"").hidden = log.length > 0;
}
$(""more"").onclick = () => { const had = $(""log"").children.length; everything = true; story(state.log); arrive([...$(""log"").children].slice(had, had + 14), 30); };

async function order(what, button) {
  if (waiting) return;
  buzz(12);
  waiting = { what, button };
  if (state) draw({ ...state, orders: [{ id: undefined, done: false }] });
  try { waiting.id = (await call(""/api/do"", { what })).id; } catch (e) { waiting = null; complain(e); }
  refresh();
}
$(""toggle"").onclick = e => order(e.currentTarget.dataset.what, e.currentTarget);
all(""[data-do]"").forEach(b => b.onclick = () => order(b.dataset.do, b));
all("".do button"").forEach(b => b.addEventListener(""animationend"", e => { if (e.animationName === ""glow"") b.classList.remove(""done""); }));
$(""auto"").onchange = e => order(e.target.checked ? ""auto_on"" : ""auto_off"");
$(""door-button"").onclick = e => {
  const b = e.currentTarget;
  if (b.dataset.sure) { delete b.dataset.sure; return order(""logout"", b); }
  sure(b, b.lastElementChild, ""Sure?"");
};
function sure(b, label, text) { const before = label.textContent; buzz(12); b.dataset.sure = ""1""; label.textContent = text; setTimeout(() => { if (b.dataset.sure) { delete b.dataset.sure; label.textContent = before; } }, 3000); }

async function look() {
  if (!live || document.hidden) return;
  const began = Date.now(), img = $(""picture"");
  try {
    const r = await fetch(""/api/picture"");
    if (r.status === 401) return showDoor();
    if (!r.ok) throw new Error((await r.json()).error);
    const old = img.src, url = URL.createObjectURL(await r.blob());
    img.src = url;
    await img.decode();
    if (old) URL.revokeObjectURL(old);
    if (!live) return;
    $(""screen"").style.setProperty(""--ratio"", (img.naturalWidth / img.naturalHeight).toFixed(4));
    if (img.hidden) {
      img.hidden = $(""badge"").hidden = $(""tools"").hidden = false; $(""over"").hidden = true;
      move(img, [{ opacity: 0, filter: ""blur(18px) brightness(1.8)"" }, {}], 700);
      move($(""badge""), [{ opacity: 0, transform: ""translateX(-14px)"" }, {}], 500, { delay: 250 }); move($(""tools""), [{ opacity: 0, transform: ""translateX(14px)"" }, {}], 500, { delay: 250 });
    }
    setTimeout(look, Math.max(100, 700 - (Date.now() - began)));
  } catch (e) { stopLooking(e instanceof TypeError ? ""Your PC does not answer"" : e.message); }
}
function stopLooking(why) { live = false; full(false); $(""why"").textContent = why || ""Show the game""; $(""over"").classList.remove(""starting""); $(""over"").hidden = false; $(""picture"").hidden = $(""badge"").hidden = $(""tools"").hidden = true; }
$(""live"").onclick = () => { if (live) return; live = true; $(""over"").classList.add(""starting""); $(""why"").textContent = ""One moment""; look(); };
$(""pause"").onclick = () => stopLooking("""");
function full(on) {
  $(""screen"").classList.toggle(""full"", on); document.documentElement.classList.toggle(""held"", on);
  $(""grow"").setAttribute(""aria-label"", on ? ""Leave full screen"" : ""Full screen""); $(""grow"").querySelector(""use"").setAttribute(""href"", on ? ""#i-shrink"" : ""#i-grow"");
}
$(""grow"").onclick = () => { full(!$(""screen"").classList.contains(""full"")); move($(""picture""), [{ opacity: 0 }, {}], 350); };
addEventListener(""keydown"", e => { if (e.key === ""Escape"") full(false); });
$(""picture"").onclick = async e => {
  if (!state || !state.control) return;
  const box = e.target.getBoundingClientRect(), frame = $(""screen"").getBoundingClientRect(), h = (e.clientX - box.left) / box.width, v = (e.clientY - box.top) / box.height;
  const lying = $(""screen"").classList.contains(""full"") && matchMedia(""(orientation: portrait)"").matches, x = lying ? v : h, y = lying ? 1 - h : v;
  const ring = document.createElement(""span"");
  ring.className = ""ring""; ring.style.left = e.clientX - frame.left + ""px""; ring.style.top = e.clientY - frame.top + ""px"";
  ring.onanimationend = () => ring.remove();
  $(""screen"").append(ring); buzz(8);
  try { await call(""/api/do"", { what: ""tap"", x, y }); } catch (err) { complain(err); }
};
all(""[data-key]"").forEach(b => b.onclick = async () => { buzz(8); try { await call(""/api/do"", { what: ""key"", key: b.dataset.key }); } catch (e) { complain(e); } });

function open(setup) {
  if ($(""setup"").hidden === !setup) return;
  $(""home"").hidden = setup; $(""setup"").hidden = !setup;
  $(""nav"").classList.toggle(""second"", setup);
  for (const [b, on] of [[$(""to-setup""), setup], [$(""to-home""), !setup]]) if (on) b.setAttribute(""aria-current"", ""page""); else b.removeAttribute(""aria-current"");
  scrollTo(0, 0);
  [...(setup ? $(""setup"") : $(""home"")).children].forEach((el, i) => move(el, [{ opacity: 0, transform: `translateX(${setup ? 44 : -44}px)` }, {}], 560, { delay: i * 50 }));
}
$(""to-home"").onclick = () => open(false);
$(""to-setup"").onclick = () => open(true);
async function change(body, done, button) {
  if (button) button.disabled = true;
  try { draw(await call(""/api/settings"", body)); if (done) toast(done); return true; }
  catch (e) { complain(e); if (state) draw(state); return false; }
  finally { if (button) button.disabled = false; }
}
all(""[data-switch]"").forEach(i => i.onchange = () => { buzz(8); change({ what: ""switch"", key: i.dataset.switch, on: i.checked }); });
function form(id, what, done) {
  $(id).onsubmit = async e => {
    e.preventDefault();
    const f = e.target;
    if (await change({ what, ...Object.fromEntries(new FormData(f)) }, done, f.querySelector(""button""))) f.reset();
  };
}
form(""tg-form"", ""telegram"", ""Token accepted"");
form(""hook-form"", ""discord_hook"", ""Webhook connected"");
form(""bot-form"", ""discord_bot"", ""Bot connected. It wrote you a message"");
$(""test"").onclick = () => change({ what: ""test"" }, ""Sent"");
const twice = (id, what, done) => $(id).onclick = e => { const b = e.currentTarget; if (b.dataset.sure) { delete b.dataset.sure; b.textContent = b.dataset.text; change({ what }, done); } else { b.dataset.text = b.textContent; sure(b, b, ""Tap again to confirm""); } };
twice(""tg-off"", ""telegram_off"", ""Telegram disconnected"");
twice(""hook-off"", ""discord_hook_off"", ""Webhook disconnected"");
twice(""bot-off"", ""discord_bot_off"", ""Bot disconnected"");
twice(""forget"", ""forget_phones"", """");
$(""invite"").onclick = async e => {
  const b = e.currentTarget;
  b.disabled = true;
  try {
    const p = await call(""/api/code"", {});
    $(""pass-url"").textContent = p.url;
    $(""pass-code"").replaceChildren(...[...p.code].map(c => { const s = document.createElement(""span""); s.textContent = c; return s; }));
    $(""pass"").hidden = false;
    b.textContent = ""New code"";
    [...$(""pass-code"").children].forEach((s, i) => move(s, [{ opacity: 0, transform: ""translateY(18px) scale(.7)"" }, {}], 520, { delay: i * 45 }));
  } catch (x) { complain(x); } finally { b.disabled = false; }
};

const given = location.hash.slice(1);
if (/^\d{8}$/.test(given)) { history.replaceState(null, """", ""/""); signIn(given); } else refresh();
</script>
</body>
</html>
";
}
]===]
