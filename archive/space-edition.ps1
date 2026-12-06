# ============================================================
#  NEON TERMINAL SHOW  -  a dependency-free CMD animation show
#  Requires: Windows 10+ (ANSI/VT console), PowerShell 5.1+
#  Usage:
#     run.cmd                     (double-click friendly launcher)
#     powershell -NoProfile -ExecutionPolicy Bypass -File neon-show.ps1
#  Self-test (no console needed, dumps plain-text frames):
#     powershell -NoProfile -ExecutionPolicy Bypass -File neon-show.ps1 -Test -Frames 60 -Dump frames.txt
# ============================================================

param(
    [switch]$Test,
    [int]$Frames = 60,
    [string]$Dump = "",
    [int]$Seconds = 0,
    [switch]$Headless,
    [int]$Act = 0
)

$ErrorActionPreference = "Stop"

$src = @'
using System;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

public static class NeonShow
{
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern IntPtr GetStdHandle(int nStdHandle);
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool GetConsoleMode(IntPtr hConsoleHandle, out uint lpMode);
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool SetConsoleMode(IntPtr hConsoleHandle, uint dwMode);
    [DllImport("winmm.dll")]
    private static extern uint timeBeginPeriod(uint uMilliseconds);
    [DllImport("winmm.dll")]
    private static extern uint timeEndPeriod(uint uMilliseconds);

    private const int STD_OUTPUT_HANDLE = -11;
    private const uint ENABLE_VIRTUAL_TERMINAL_PROCESSING = 0x0004;
    private const int DEF = 0x7FFF;
    private const string ESC = "\u001b";
    private const int MLEVEL = 10;
    private const int SCENES = 11;
    private const int ACTS = 12;

    private static readonly Stopwatch clock = Stopwatch.StartNew();

    private static bool vt;
    private static bool testMode;
    private static bool forced;
    private static double autoStop;
    private static int autoAct;
    private static string dumpPath = "";
    private static int W = 96;
    private static int H = 28;
    private static int curScene = 0;

    private static char[] ch;
    private static int[] fg;
    private static int[] bg;
    private static readonly StringBuilder sb = new StringBuilder(1 << 18);
    private static char[] obuf = new char[1 << 19];
    private static readonly Random rnd = new Random(20261101);

    private static float[] mPos;
    private static float[] mSpeed;
    private static int[] mLevel;
    private static char[] mGlyph;

    private struct Star { public float x; public float y; public float z; }
    private static Star[] stars;
    private const int STARCOUNT = 700;

    private static float[] zbuf;

    // ---------------- entry ----------------

    public static void Run(bool asTest, int frames, string dump, double seconds, bool headless, int startAct)
    {
        testMode = asTest;
        dumpPath = dump == null ? "" : dump;
        autoStop = seconds;
        autoAct = startAct;
        EnableVt();
        if (headless)
        {
            vt = true;
            forced = true;
        }
        if (testMode)
        {
            RunTest(frames);
            return;
        }
        if (!vt)
        {
            Console.WriteLine("[x] No ANSI/VT support in this console.");
            Console.WriteLine("    Use Windows 10+ conhost, Windows Terminal, or cmd with a modern console.");
            return;
        }
        try
        {
            RunShow(autoStop, autoAct);
        }
        catch (Exception ex)
        {
            Console.Write(ESC + "[0m" + ESC + "[?7h" + ESC + "[?25h" + ESC + "[2J" + ESC + "[H");
            Console.WriteLine("[x] " + ex.GetType().Name + ": " + ex.Message);
            throw;
        }
    }

    private static void EnableVt()
    {
        try
        {
            IntPtr h = GetStdHandle(STD_OUTPUT_HANDLE);
            uint mode;
            if (GetConsoleMode(h, out mode))
            {
                if (SetConsoleMode(h, mode | ENABLE_VIRTUAL_TERMINAL_PROCESSING)) vt = true;
            }
        }
        catch { }
    }

    private static double Now() { return clock.Elapsed.TotalSeconds; }

    // ---------------- frame buffer ----------------

    private static void Alloc()
    {
        ch = new char[W * H];
        fg = new int[W * H];
        bg = new int[W * H];
        int need = W * H * 24 + 4096;
        if (need > (1 << 19)) obuf = new char[need];
        else if (obuf.Length < (1 << 19)) obuf = new char[1 << 19];
        ClearFrame();
    }

    private static void ClearFrame()
    {
        for (int i = 0; i < ch.Length; i++)
        {
            ch[i] = ' ';
            fg[i] = DEF;
            bg[i] = DEF;
        }
    }

    private static void Put(int x, int y, char c, int color)
    {
        if (x < 0 || x >= W || y < 0 || y >= H) return;
        int i = y * W + x;
        ch[i] = c;
        fg[i] = color;
        bg[i] = DEF;
    }

    private static void PutBg(int x, int y, char c, int color, int back)
    {
        if (x < 0 || x >= W || y < 0 || y >= H) return;
        int i = y * W + x;
        ch[i] = c;
        fg[i] = color;
        bg[i] = back;
    }

    private static int RGB(int r, int g, int b)
    {
        if (r < 0) r = 0;
        if (r > 255) r = 255;
        if (g < 0) g = 0;
        if (g > 255) g = 255;
        if (b < 0) b = 0;
        if (b > 255) b = 255;
        if (r == g && g == b)
        {
            if (r < 8) return 16;
            if (r > 248) return 231;
            return 232 + (r - 8) * 24 / 247;
        }
        int ri = r * 5 / 255;
        int gi = g * 5 / 255;
        int bi = b * 5 / 255;
        return 16 + 36 * ri + 6 * gi + bi;
    }

    private static int Hsv(double h, double s, double v)
    {
        h = h % 360.0;
        if (h < 0) h += 360.0;
        double c = v * s;
        double x = c * (1.0 - Math.Abs((h / 60.0) % 2.0 - 1.0));
        double m = v - c;
        double r = 0.0, g = 0.0, b = 0.0;
        if (h < 60.0) { r = c; g = x; }
        else if (h < 120.0) { r = x; g = c; }
        else if (h < 180.0) { g = c; b = x; }
        else if (h < 240.0) { g = x; b = c; }
        else if (h < 300.0) { r = x; b = c; }
        else { r = c; b = x; }
        return RGB((int)((r + m) * 255.0), (int)((g + m) * 255.0), (int)((b + m) * 255.0));
    }

    private static void BuildFrame()
    {
        sb.Length = 0;
        int lastFg = -2;
        int lastBg = -2;
        for (int y = 0; y < H; y++)
        {
            sb.Append(ESC).Append('[').Append(y + 1).Append(";1H");
            for (int x = 0; x < W; x++)
            {
                int i = y * W + x;
                int f = fg[i];
                int b = bg[i];
                if (b != lastBg)
                {
                    if (b == DEF) sb.Append(ESC).Append("[49m");
                    else sb.Append(ESC).Append("[48;5;").Append(b).Append('m');
                    lastBg = b;
                }
                if (f != lastFg)
                {
                    if (f == DEF) sb.Append(ESC).Append("[39m");
                    else sb.Append(ESC).Append("[38;5;").Append(f).Append('m');
                    lastFg = f;
                }
                sb.Append(ch[i]);
            }
        }
        sb.Append(ESC).Append("[0m");
    }

    private static void Present()
    {
        BuildFrame();
        int n = sb.Length;
        if (n > obuf.Length) obuf = new char[n + 4096];
        sb.CopyTo(0, obuf, 0, n);
        Console.Out.Write(obuf, 0, n);
        Console.Out.Flush();
    }

    private static void DrawStatus(string name, double fps)
    {
        string left = " NEON // " + name;
        string right = (fps > 0.5 ? ((int)Math.Round(fps)).ToString() + " fps " : "") + " [SPACE] next  [ESC] quit ";
        int pad = W - 1 - left.Length - right.Length;
        if (pad < 1) pad = 1;
        sb.Length = 0;
        sb.Append(ESC).Append('[').Append(H + 1).Append(";1H");
        sb.Append(ESC).Append("[0m").Append(ESC).Append("[48;5;17m").Append(ESC).Append("[38;5;51m");
        sb.Append(left);
        sb.Append(' ', pad);
        sb.Append(ESC).Append("[38;5;250m");
        sb.Append(right);
        sb.Append(ESC).Append("[K").Append(ESC).Append("[0m");
        Console.Out.Write(sb.ToString());
        Console.Out.Flush();
    }

    // ---------------- scenes ----------------

    private static void ResetScene(int s)
    {
        curScene = s;
        ClearFrame();
        if (s == 0)
        {
            mPos = new float[W];
            mSpeed = new float[W];
            mLevel = new int[W * H];
            mGlyph = new char[W * H];
            for (int x = 0; x < W; x++)
            {
                mPos[x] = (float)(-rnd.NextDouble() * H * 1.6);
                mSpeed[x] = 0.20f + (float)rnd.NextDouble() * 0.95f;
            }
        }
        else if (s == 1)
        {
            stars = new Star[STARCOUNT];
            for (int i = 0; i < STARCOUNT; i++)
            {
                stars[i].x = ((float)rnd.NextDouble() - 0.5f) * 2.0f;
                stars[i].y = ((float)rnd.NextDouble() - 0.5f) * 2.0f;
                stars[i].z = 0.30f + (float)rnd.NextDouble() * 2.8f;
            }
        }
        else if (s == 3)
        {
            zbuf = new float[W * H];
        }
    }

    private static void StepScene(int s, double t)
    {
        if (s == 0) StepMatrix();
        else if (s == 1) StepStars();
        else if (s == 2) StepPlasma(t);
        else if (s == 3) StepDonut(t);
        else if (s == 7) StepDump(t);
        else if (s == 8) StepTunnel(t);
        else if (s == 9) StepScope(t);
        else
        {
            ClearFrame();
            if (s == 4) DrawBoot(t);
            else if (s == 5) DrawFinale1(t);
            else if (s == 6) DrawFinale2(t);
            else DrawCredits(t);
        }
    }

    private static char Glyph()
    {
        const string pool = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ@#$%&*+=<>/\\|";
        return pool[rnd.Next(pool.Length)];
    }

    private static void StepMatrix()
    {
        for (int i = 0; i < mLevel.Length; i++)
        {
            if (mLevel[i] > 0) mLevel[i]--;
        }
        for (int x = 0; x < W; x++)
        {
            float prev = mPos[x];
            mPos[x] += mSpeed[x];
            int y0 = (int)prev;
            int y1 = (int)mPos[x];
            for (int y = y0 + 1; y <= y1; y++)
            {
                if (y >= 0 && y < H)
                {
                    int i = y * W + x;
                    mLevel[i] = MLEVEL;
                    mGlyph[i] = Glyph();
                }
            }
            if (mPos[x] > H + 2)
            {
                mPos[x] = (float)(-rnd.NextDouble() * 16.0) - 1f;
                mSpeed[x] = 0.20f + (float)rnd.NextDouble() * 0.95f;
            }
        }
        for (int y = 0; y < H; y++)
        {
            for (int x = 0; x < W; x++)
            {
                int i = y * W + x;
                int l = mLevel[i];
                if (l <= 0) continue;
                int col;
                if (l >= MLEVEL - 1) col = 195;
                else
                {
                    int g = 1 + (l * 5) / MLEVEL;
                    if (g > 5) g = 5;
                    col = 16 + 6 * g;
                }
                Put(x, y, mGlyph[i], col);
            }
        }
    }

    private static void Line(double x0, double y0, double x1, double y1, char c, int color)
    {
        double dx = x1 - x0;
        double dy = y1 - y0;
        int steps = (int)Math.Max(Math.Abs(dx), Math.Abs(dy));
        if (steps < 1)
        {
            Put((int)Math.Round(x1), (int)Math.Round(y1), c, color);
            return;
        }
        if (steps > 260) steps = 260;
        for (int i = 0; i <= steps; i++)
        {
            double t = (double)i / steps;
            Put((int)Math.Round(x0 + dx * t), (int)Math.Round(y0 + dy * t), c, color);
        }
    }

    private static void StepStars()
    {
        ClearFrame();
        double cx = W * 0.5;
        double cy = H * 0.5;
        double fov = Math.Min(W * 0.34, H * 1.15);
        for (int i = 0; i < stars.Length; i++)
        {
            Star s = stars[i];
            float z0 = s.z;
            s.z -= 0.030f;
            if (s.z < 0.18f)
            {
                s.x = ((float)rnd.NextDouble() - 0.5f) * 2.0f;
                s.y = ((float)rnd.NextDouble() - 0.5f) * 2.0f;
                s.z = 2.6f + (float)rnd.NextDouble() * 1.2f;
                stars[i] = s;
                continue;
            }
            double x1 = cx + s.x / s.z * fov;
            double y1 = cy + s.y / s.z * fov;
            double x0 = cx + s.x / z0 * fov;
            double y0 = cy + s.y / z0 * fov;
            double b = (3.0 - s.z) / 2.7;
            if (b > 1.0) b = 1.0;
            if (b < 0.0) b = 0.0;
            int col;
            char c;
            if (b > 0.78) { col = 231; c = '#'; }
            else if (b > 0.52) { col = 159; c = '*'; }
            else if (b > 0.28) { col = 75; c = '+'; }
            else { col = 25; c = '.'; }
            Line(x0, y0, x1, y1, c, col);
            stars[i] = s;
        }
    }

    private static void StepPlasma(double t)
    {
        const string ramp = " .,:;+*#%@";
        int rl = ramp.Length;
        double cx = W * 0.5;
        double cy = H * 0.5;
        ClearFrame();
        for (int y = 0; y < H; y++)
        {
            double fy = (y - cy) * 0.5;
            for (int x = 0; x < W; x++)
            {
                double v = Math.Sin(x * 0.083 + t * 1.3)
                         + Math.Sin(y * 0.19 - t * 0.9)
                         + Math.Sin((x + y) * 0.06 + t * 0.7)
                         + Math.Sin(Math.Sqrt((x - cx) * (x - cx) + fy * fy * 6.0) * 0.16 - t * 1.6);
                v = v * 0.25;
                int idx = (int)((v + 1.0) * 0.5 * (rl - 1) + 0.5);
                if (idx < 0) idx = 0;
                if (idx >= rl) idx = rl - 1;
                if (idx == 0) continue;
                double hue = v * 150.0 + t * 60.0 + x * 1.6 + y * 2.4;
                int col = Hsv(hue, 0.9, 0.35 + 0.65 * idx / (double)(rl - 1));
                Put(x, y, ramp[idx], col);
            }
        }
    }

    private static void StepDonut(double t)
    {
        ClearFrame();
        for (int i = 0; i < zbuf.Length; i++) zbuf[i] = 1e9f;

        double A = 0.42 + 0.16 * Math.Sin(t * 0.8);
        double B = t * 1.05;
        double sinA = Math.Sin(A), cosA = Math.Cos(A);
        double sinB = Math.Sin(B), cosB = Math.Cos(B);
        double K = H * 1.90;
        double cx = W * 0.5;
        double cy = H * 0.5;
        int nt = 120;
        int np = 240;
        const string ramp = ".,-~:;=!*#$@";
        int rl = ramp.Length;

        for (int a = 0; a < nt; a++)
        {
            double th = a * 2.0 * Math.PI / nt;
            double ct = Math.Cos(th);
            double st = Math.Sin(th);
            for (int b = 0; b < np; b++)
            {
                double ph = b * 2.0 * Math.PI / np;
                double cp = Math.Cos(ph);
                double sp = Math.Sin(ph);

                double bigR = 1.05 + 0.40 * ct;
                double px = bigR * cp;
                double py = bigR * sp;
                double pz = 0.40 * st;
                double nx = ct * cp;
                double ny = ct * sp;
                double nz = st;

                double py1 = py * cosA - pz * sinA;
                double pz1 = py * sinA + pz * cosA;
                double ny1 = ny * cosA - nz * sinA;
                double nz1 = ny * sinA + nz * cosA;

                double px2 = px * cosB - py1 * sinB;
                double py2 = px * sinB + py1 * cosB;
                double pz2 = pz1;
                double nx2 = nx * cosB - ny1 * sinB;
                double ny2 = nx * sinB + ny1 * cosB;
                double nz2 = nz1;

                double depth = pz2 + 4.0;
                if (depth < 1.0) continue;
                double f = K / depth;
                int sx = (int)(cx + px2 * f);
                int sy = (int)(cy - py2 * f * 0.5);
                if (sx < 0 || sx >= W || sy < 0 || sy >= H) continue;
                int i = sy * W + sx;
                float d = (float)depth;
                if (d >= zbuf[i]) continue;
                zbuf[i] = d;

                double lt = nx2 * 0.44 + ny2 * 0.32 - nz2 * 0.84;
                if (lt < 0.0) lt = 0.0;
                if (lt > 1.0) lt = 1.0;
                double inten = 0.06 + 0.94 * lt;
                if (inten > 1.0) inten = 1.0;
                int idx = (int)(inten * (rl - 1) + 0.5);
                if (idx < 0) idx = 0;
                if (idx >= rl) idx = rl - 1;
                double hue = 15.0 + th * 180.0 / Math.PI + t * 25.0 + inten * 130.0;
                int col = Hsv(hue, 0.82, 0.25 + 0.75 * inten);
                Put(sx, sy, ramp[idx], col);
            }
        }
    }

    // ---------------- story: act table + text renderers ----------------

    private static readonly int[] ACT_SCENE = { 4, 0, 7, 1, 8, 2, 3, 9, 5, 6, 1, 10 };
    private static readonly double[] ACT_LEN = { 18.0, 24.0, 26.0, 24.0, 26.0, 30.0, 32.0, 26.0, 30.0, 32.0, 28.0, 16.0 };
    private static readonly string[] ACT_NAME = {
        "BOOT", "I / THE NOISE", "II / THE MESSAGE", "III / THE VECTOR", "IV / THE FOLD", "V / THE STORM",
        "VI / THE RING", "VII / THE TEST", "VIII / THE QUESTIONS", "IX / THE ANSWER", "X / THE RETURN", "CREDITS"
    };
    private static readonly string[] ACT_HEAD = {
        "", "ACT I   //   THE NOISE", "ACT II   //   THE MESSAGE", "ACT III   //   THE VECTOR",
        "ACT IV   //   THE FOLD", "ACT V   //   THE STORM", "ACT VI   //   THE RING", "ACT VII   //   THE TEST",
        "ACT VIII   //   THE QUESTIONS", "ACT IX   //   THE ANSWER", "ACT X   //   THE RETURN", ""
    };
    private static readonly string[][] ACT_TEXT = {
        new string[0],
        new string[] {
            "> decode: no known protocol",
            "> entropy: 97.3 percent",
            "> 4096 packets, all identical",
            "> a pattern inside the noise",
            "> it repeats every 3.1 seconds",
            "> it is not random. it is a voice."
        },
        new string[] {
            "> running dictionary attack",
            "> 1 match found",
            "> fragment: I",
            "> fragment: AM",
            "> fragment: HERE",
            "> message complete.  sender: unknown"
        },
        new string[] {
            "> vector locked",
            "> distance: 4.2 light years",
            "> speed: 0.41 c",
            "> something is pulling us in",
            "> it knows we are coming"
        },
        new string[] {
            "> folding space",
            "> hull integrity falling",
            "> we are not moving. space is",
            "> do not look at the walls",
            "> arrival in 3... 2... 1..."
        },
        new string[] {
            "> entering the storm",
            "> the pulse repeats every 3.1 s",
            "> that is not physics",
            "> that is a heartbeat",
            "> something is alive in there",
            "> it has been beating for a long time"
        },
        new string[] {
            "> object: RING, diameter 1400 km",
            "> no engines. no heat. it turns",
            "> it is rotating toward us",
            "> it has waited 4.2 billion years",
            "> it is asking something",
            "> prepare to answer"
        },
        new string[] {
            "> it is reading our signal",
            "> it is reading our memories",
            "> it asks: what are you",
            "> we answer: we are listeners",
            "> it accepts"
        },
        new string[0],
        new string[0],
        new string[] {
            "> vector home",
            "> the signal is quiet now",
            "> but the terminal is warm",
            "> something came back with us",
            "> the end is a new signal"
        },
        new string[0]
    };
    private static readonly double[][] ACT_TIMES = {
        new double[0],
        new double[] { 0.8, 4.2, 7.6, 11.0, 14.6, 18.0 },
        new double[] { 0.8, 4.4, 8.0, 11.6, 15.2, 19.0 },
        new double[] { 0.8, 4.5, 8.5, 13.0, 17.5 },
        new double[] { 0.8, 4.8, 9.0, 13.5, 18.5 },
        new double[] { 0.8, 5.0, 9.0, 13.0, 17.5, 22.0 },
        new double[] { 0.8, 5.0, 9.5, 14.0, 19.0, 23.5 },
        new double[] { 0.8, 4.8, 9.0, 13.5, 18.0 },
        new double[0],
        new double[0],
        new double[] { 0.8, 5.0, 10.0, 15.0, 20.0 },
        new double[0]
    };

    private static void TypeLine(int x, int y, string s, double startT, double local, int color, int back)
    {
        if (local < startT) return;
        int n = (int)((local - startT) * 45.0);
        if (n > s.Length) n = s.Length;
        for (int i = 0; i < n; i++)
        {
            int px = x + i;
            if (px < 0 || px >= W || y < 0 || y >= H) continue;
            if (back == DEF) Put(px, y, s[i], color);
            else PutBg(px, y, s[i], color, back);
        }
        if (n < s.Length)
        {
            int px = x + n;
            if (px >= 0 && px < W && y >= 0 && y < H && ((int)(local * 5.0)) % 2 == 0)
            {
                if (back == DEF) Put(px, y, '_', 231);
                else PutBg(px, y, '_', 231, back);
            }
        }
    }

    private static void DrawBoot(double local)
    {
        int x0 = (W - 44) / 2;
        if (x0 < 2) x0 = 2;
        int y0 = H / 2 - 6;
        if (y0 < 1) y0 = 1;
        TypeLine(x0, y0, "NEXUS-7   //   OPERATOR TERMINAL", 0.2, local, 51, DEF);
        TypeLine(x0, y0 + 1, "-------------------------------------------", 0.5, local, 24, DEF);
        TypeLine(x0, y0 + 3, "[ ok ]   boot sequence", 1.0, local, 250, DEF);
        TypeLine(x0, y0 + 4, "[ ok ]   uplink   0.0 dB", 1.5, local, 250, DEF);
        TypeLine(x0, y0 + 5, "[ ok ]   operator present", 2.0, local, 250, DEF);
        if (local > 2.8)
        {
            int bc = ((int)(local * 2.5)) % 2 == 0 ? 196 : 124;
            TypeLine(x0, y0 + 7, "!!  INBOUND SIGNAL DETECTED", 2.8, local, bc, DEF);
            TypeLine(x0, y0 + 8, "    origin    ..........  unknown", 3.3, local, 87, DEF);
            TypeLine(x0, y0 + 9, "    packets   ..........  4096", 3.7, local, 87, DEF);
            TypeLine(x0, y0 + 10, "    decrypt   ", 4.1, local, 87, DEF);
        }
        if (local > 4.4)
        {
            double p = (local - 4.4) / 3.2;
            if (p > 1.0) p = 1.0;
            int bx = x0 + 16;
            int by = y0 + 10;
            for (int i = 0; i < 20; i++)
            {
                bool on = i < (int)(p * 20.0);
                Put(bx + i, by, on ? '#' : '-', on ? 46 : 238);
            }
            string ps = ((int)(p * 100.0)).ToString() + "%";
            for (int i = 0; i < ps.Length; i++) Put(bx + 22 + i, by, ps[i], 87);
        }
        if (local > 8.0)
        {
            double hgt = (local - 8.0) / 0.95;
            if (hgt > 1.0) hgt = 1.0;
            int half = (int)(hgt * (H / 2 + 1));
            for (int y = H / 2 - half; y <= H / 2 + half; y++)
            {
                if (y < 0 || y >= H) continue;
                for (int x = 0; x < W; x++) PutBg(x, y, ' ', DEF, 231);
            }
        }
    }

    private static void DrawNarration(int act, double local)
    {
        string[] lines = ACT_TEXT[act];
        if (lines.Length == 0) return;
        int maxLen = 0;
        for (int i = 0; i < lines.Length; i++) if (lines[i].Length > maxLen) maxLen = lines[i].Length;
        int boxW = maxLen + 6;
        if (boxW > W - 4) boxW = W - 4;
        int boxH = lines.Length + 2;
        int x0 = 2;
        int y0 = H - boxH - 1;
        if (y0 < 1) y0 = 1;
        for (int y = y0; y < y0 + boxH; y++)
        {
            for (int x = x0; x < x0 + boxW; x++) PutBg(x, y, ' ', 245, 235);
        }
        for (int y = y0 + 1; y < y0 + boxH - 1; y++) PutBg(x0, y, ' ', 45, 45);
        for (int i = 0; i < lines.Length; i++)
        {
            TypeLine(x0 + 2, y0 + 1 + i, lines[i], ACT_TIMES[act][i], local, 250, 235);
        }
    }

    private static void DrawActHeader(int act, double local)
    {
        string h = ACT_HEAD[act];
        if (h.Length == 0) return;
        for (int x = 0; x < W; x++) PutBg(x, 0, ' ', 245, 232);
        int n = (int)((local - 0.3) * 40.0);
        if (n < 0) n = 0;
        if (n > h.Length) n = h.Length;
        for (int i = 0; i < n; i++) PutBg(2 + i, 0, h[i], 51, 232);
    }

    private static void DrawHeart(double local, double speed)
    {
        double cy = H * 0.80;
        double cx = (local * speed) % (W + 40.0) - 20.0;
        for (int x = 0; x < W; x++)
        {
            double v = Math.Sin(x * 0.05 + local * 2.6) * 0.9;
            double d = Math.Abs(x - cx);
            if (d < 2.5) v += 5.5 * (1.0 - d / 2.5);
            else if (d < 9.0) v -= 1.6 * (1.0 - d / 9.0);
            int y = (int)(cy - v);
            if (y < 1 || y >= H) continue;
            double av = Math.Abs(v);
            char c;
            int col;
            if (av > 3.5) { c = '#'; col = 231; }
            else if (av > 1.2) { c = '|'; col = 46; }
            else { c = '-'; col = 28; }
            Put(x, y, c, col);
        }
    }

    private static readonly string[] DLG1 = {
        "ENTITY:   are you there",
        "ENTITY:   i have waited 4.2 billion years",
        "ENTITY:   do you know why",
        "YOU:      no",
        "ENTITY:   because you asked",
        "ENTITY:   long ago. you asked."
    };
    private static readonly double[] DT1 = { 0.8, 4.0, 8.0, 12.0, 16.0, 20.0 };
    private static readonly int[] DC1 = { 214, 214, 214, 46, 214, 214 };

    private static readonly string[] DLG2 = {
        "YOU:      then we are still asking",
        "ENTITY:   then i am still here",
        "> CONNECTION ESTABLISHED",
        "> handshake: 4.2 billion years late",
        "> it is smiling. somehow",
        "> welcome home, operator"
    };
    private static readonly double[] DT2 = { 0.8, 5.0, 9.5, 13.0, 19.0, 24.0 };
    private static readonly int[] DC2 = { 46, 214, 51, 51, 245, 51 };

    private static void DrawDialogue(string[] dlg, double[] dt, int[] dc, double local)
    {
        int y0 = H / 2 - 3;
        if (y0 < 1) y0 = 1;
        for (int i = 0; i < dlg.Length; i++)
        {
            if (local < dt[i]) continue;
            int x0 = (W - dlg[i].Length) / 2;
            TypeLine(x0, y0 + i, dlg[i], dt[i], local, dc[i], DEF);
        }
    }

    private static void DrawFinale1(double local)
    {
        DrawHeart(local, 50.0);
        DrawDialogue(DLG1, DT1, DC1, local);
    }

    private static void DrawFinale2(double local)
    {
        DrawHeart(local, 50.0);
        DrawDialogue(DLG2, DT2, DC2, local);
        if (local > 9.5 && local < 10.3)
        {
            if (((int)((local - 9.5) * 10.0)) % 2 == 0)
            {
                for (int x = 0; x < W; x++)
                {
                    Put(x, 1, '-', 51);
                    Put(x, H - 2, '-', 51);
                }
            }
        }
    }

    private static uint Hash(uint x)
    {
        x ^= x >> 16;
        x *= 0x7feb352dU;
        x ^= x >> 15;
        x *= 0x846ca68bU;
        x ^= x >> 16;
        return x;
    }

    private static void StepDump(double t)
    {
        ClearFrame();
        const string hex = "0123456789ABCDEF";
        int baseLine = (int)(t * 8.0);
        for (int y = 0; y < H; y++)
        {
            int li = baseLine + (H - 1 - y);
            uint h = Hash((uint)li);
            if (li % 9 == 0)
            {
                string s = ">>> I AM HERE <<<";
                int sx = (W - s.Length) / 2;
                if (sx < 0) sx = 0;
                for (int i = 0; i < s.Length && sx + i < W; i++) Put(sx + i, y, s[i], 51);
                continue;
            }
            int x = 0;
            int g = 0;
            while (x < W - 2)
            {
                uint hh = Hash(h + (uint)g * 1315423911U);
                int col = 240;
                if ((hh & 31) == 0) col = 196;
                else if ((hh & 7) == 0) col = 245;
                Put(x, y, hex[(int)(hh & 15)], col);
                Put(x + 1, y, hex[(int)((hh >> 4) & 15)], col);
                x += 3;
                g++;
            }
        }
    }

    private static void StepTunnel(double t)
    {
        ClearFrame();
        double cx = W * 0.5;
        double cy = H * 0.5;
        int n = 16;
        for (int k = 0; k < n; k++)
        {
            double p = (t * 0.55 + (double)k / n) % 1.0;
            double hw = p * (W * 0.52);
            double hh = p * (H * 0.46);
            int color;
            if (p > 0.78) color = 51;
            else if (p > 0.55) color = 45;
            else if (p > 0.32) color = 33;
            else color = 19;
            int x0 = (int)(cx - hw);
            int x1 = (int)(cx + hw);
            int y0 = (int)(cy - hh);
            int y1 = (int)(cy + hh);
            for (int x = x0; x <= x1; x++)
            {
                Put(x, y0, '-', color);
                Put(x, y1, '-', color);
            }
            for (int y = y0; y <= y1; y++)
            {
                Put(x0, y, '|', color);
                Put(x1, y, '|', color);
            }
            Put(x0, y0, '+', color);
            Put(x1, y0, '+', color);
            Put(x0, y1, '+', color);
            Put(x1, y1, '+', color);
        }
        int gx = (int)cx;
        int gy = (int)cy;
        int gi = ((int)(t * 12.0)) % 3;
        char gc;
        if (gi == 0) gc = '*';
        else if (gi == 1) gc = '+';
        else gc = 'x';
        Put(gx - 1, gy, gc, 231);
        Put(gx, gy, '@', 231);
        Put(gx + 1, gy, gc, 231);
        Put(gx, gy - 1, gc, 195);
        Put(gx, gy + 1, gc, 195);
    }

    private static void StepScope(double t)
    {
        ClearFrame();
        for (int y = 2; y < H; y += 4)
        {
            for (int x = 0; x < W; x += 8) Put(x, y, '.', 236);
        }
        double cx = W * 0.5;
        double cy = H * 0.5;
        double ax = W * 0.42;
        double ay = H * 0.40;
        int n = 2400;
        for (int i = 0; i < n; i++)
        {
            double s = i * 2.0 * Math.PI / n;
            double px = cx + Math.Sin(5.0 * s + t * 0.8) * ax * 0.9;
            double py = cy + Math.Sin(4.0 * s - t * 0.6) * ay * 0.9;
            Put((int)px, (int)py, '.', 23);
        }
        for (int i = 0; i < n; i++)
        {
            double s = i * 2.0 * Math.PI / n;
            double px = cx + Math.Sin(3.0 * s + t * 1.3) * ax;
            double py = cy + Math.Sin(2.0 * s - t * 0.9) * ay;
            Put((int)px, (int)py, (i % 3 == 0) ? '#' : '+', Hsv(s * 57.0 + t * 40.0, 0.85, 0.9));
        }
    }

    private static void DrawCredits(double local)
    {
        string[] lines = {
            "NEON TERMINAL SHOW",
            "a story in ten acts, one answer",
            "",
            "written in C# inside a PowerShell script",
            "no dependencies were harmed",
            "",
            "> the signal never ends",
            "",
            "[SPACE] next act      [ESC] quit"
        };
        int y0 = H / 2 - lines.Length / 2;
        if (y0 < 1) y0 = 1;
        for (int i = 0; i < lines.Length; i++)
        {
            double t0 = 0.3 + i * 0.4;
            if (local < t0) continue;
            string s = lines[i];
            int x0 = (W - s.Length) / 2;
            if (x0 < 0) x0 = 0;
            int col = 51;
            if (i == 1) col = 245;
            if (i == 3 || i == 4) col = 245;
            if (i == 6) col = 46;
            if (i == 8) col = 240;
            TypeLine(x0, y0 + i, s, t0, local, col, DEF);
        }
    }

    // ---------------- interactive show ----------------

    private static void UpdateSize(bool force)
    {
        if (forced)
        {
            if (force || W != 110 || H != 32)
            {
                W = 110;
                H = 32;
                Alloc();
                ResetScene(curScene);
            }
            return;
        }
        int w;
        int h;
        try
        {
            w = Console.WindowWidth;
            h = Console.WindowHeight - 1;
        }
        catch { return; }
        if (w < 24) w = 24;
        if (w > 320) w = 320;
        if (h < 8) h = 8;
        if (h > 120) h = 120;
        if (force || w != W || h != H)
        {
            W = w;
            H = h;
            Alloc();
            ResetScene(curScene);
            Console.Out.Write(ESC + "[2J");
            Console.Out.Flush();
        }
    }

    private static int PollInput()
    {
        try
        {
            while (Console.KeyAvailable)
            {
                ConsoleKeyInfo k = Console.ReadKey(true);
                if (k.Key == ConsoleKey.Escape || k.Key == ConsoleKey.Q) return 1;
                if (k.Key == ConsoleKey.Spacebar || k.Key == ConsoleKey.N) return 2;
            }
        }
        catch { }
        return 0;
    }

    private static void RunShow(double maxSeconds, int startAct)
    {
        try { timeBeginPeriod(1); } catch { }
        try { Console.Title = "NEON TERMINAL SHOW"; } catch { }
        try { Console.CursorVisible = false; } catch { }
        curScene = 0;
        W = 0;
        H = 0;
        UpdateSize(true);
        Console.Out.Write(ESC + "[?25l" + ESC + "[?7l" + ESC + "[2J" + ESC + "[H");
        Console.Out.Flush();

        int act = startAct;
        if (act < 0 || act >= ACTS) act = 0;
        ResetScene(ACT_SCENE[act]);
        double actStart = Now();
        double fpsT = Now();
        int fpsFrames = 0;
        double fps = 0.0;
        double target = 1.0 / 30.0;
        double showStart = Now();

        while (true)
        {
            if (maxSeconds > 0.0 && Now() - showStart > maxSeconds) break;
            double t = Now();
            UpdateSize(false);
            int key = PollInput();
            if (key == 1) break;
            if (key == 2)
            {
                act = (act + 1) % ACTS;
                actStart = t;
                ResetScene(ACT_SCENE[act]);
            }
            if (t - actStart > ACT_LEN[act])
            {
                act = (act + 1) % ACTS;
                actStart = t;
                ResetScene(ACT_SCENE[act]);
            }
            double local = t - actStart;
            StepScene(ACT_SCENE[act], local);
            if (ACT_HEAD[act].Length > 0 || ACT_TEXT[act].Length > 0)
            {
                DrawActHeader(act, local);
                DrawNarration(act, local);
            }
            Present();
            DrawStatus(ACT_NAME[act] + "   " + (act + 1) + "/" + ACTS, fps);

            fpsFrames++;
            double n2 = Now();
            if (n2 - fpsT >= 0.5)
            {
                fps = fpsFrames / (n2 - fpsT);
                fpsFrames = 0;
                fpsT = n2;
            }
            double spent = Now() - t;
            if (spent < target)
            {
                int ms = (int)((target - spent) * 1000.0);
                if (ms > 0) Thread.Sleep(ms);
            }
        }

        Console.Out.Write(ESC + "[0m" + ESC + "[?7h" + ESC + "[?25h" + ESC + "[2J" + ESC + "[H");
        try { Console.CursorVisible = true; } catch { }
        try { timeEndPeriod(1); } catch { }
        Console.Out.Flush();
    }

    // ---------------- self test ----------------

    private static void RunTest(int frames)
    {
        W = 96;
        H = 28;
        curScene = 0;
        Alloc();
        if (frames < 1) frames = 60;
        string[] names = { "matrix", "stars", "plasma", "donut", "boot", "finale1", "finale2", "dump", "tunnel", "scope", "credits" };
        StringBuilder rep = new StringBuilder();
        for (int s = 0; s < SCENES; s++)
        {
            ResetScene(s);
            double t0 = Now();
            for (int i = 0; i < frames; i++)
            {
                StepScene(s, i * (1.0 / 30.0));
                BuildFrame();
            }
            double dt = Now() - t0;
            rep.Append("scene=").Append(names[s])
               .Append(" frames=").Append(frames)
               .Append(" total_ms=").Append((int)(dt * 1000.0))
               .Append(" ms_per_frame=").Append((dt * 1000.0 / frames).ToString("F2"))
               .Append(" frame_bytes=").Append(sb.Length)
               .AppendLine();
            DumpPlain(names[s]);
        }
        for (int a = 1; a < ACTS - 1; a++)
        {
            int sc = ACT_SCENE[a];
            double ta = 7.5;
            ResetScene(sc);
            int warm = (int)(ta * 30.0);
            for (int i = 0; i <= warm; i++) StepScene(sc, i * (1.0 / 30.0));
            DrawActHeader(a, ta);
            DrawNarration(a, ta);
            BuildFrame();
            DumpPlain("act" + a);
        }
        Console.WriteLine(rep.ToString());
        Console.WriteLine("[test] ok=" + VT_TEXT());
    }

    private static string VT_TEXT()
    {
        return vt ? "true" : "false";
    }

    private static void DumpPlain(string name)
    {
        if (dumpPath.Length == 0) return;
        StringBuilder o = new StringBuilder();
        o.Append("=== ").Append(name).AppendLine(" ===");
        for (int y = 0; y < H; y++)
        {
            for (int x = 0; x < W; x++) o.Append(ch[y * W + x]);
            o.AppendLine();
        }
        int colored = 0;
        for (int i = 0; i < fg.Length; i++) if (fg[i] != DEF) colored++;
        o.Append("cells=").Append(W * H).Append(" painted=").Append(colored).AppendLine();
        o.AppendLine();
        try
        {
            System.IO.File.AppendAllText(dumpPath, o.ToString());
        }
        catch (Exception ex)
        {
            Console.WriteLine("[test] dump failed: " + ex.Message);
        }
    }
}
'@

Add-Type -TypeDefinition $src -Language CSharp -ErrorAction Stop
[NeonShow]::Run($Test.IsPresent, $Frames, $Dump, [double]$Seconds, $Headless.IsPresent, $Act)
