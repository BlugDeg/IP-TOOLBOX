# ip-widget.ps1 - zeigt die lokale IPv4 in der Taskleiste, automatisch links vom Tray-Bereich
# Linksklick  = naechster Adapter (Auto -> WLAN -> LAN -> VPN -> Auto ...)
# Rechtsklick = Menue (Adapter direkt waehlen / IP kopieren / Aktualisieren / Beenden)
param(
    [int]$IntervalMinutes = 5,          # Fallback-Intervall; bei Netzwerkwechsel wird sofort aktualisiert
    [int]$Margin = 8,                   # Abstand zum Tray-Pfeil in px (bei 100 %)
    [int]$OffsetRight = 300,            # nur Fallback, falls der Tray nicht erkannt wird
    [string]$TextColor = "#FFFFFF",
    [string]$LabelColor = "#9A9A9A",    # Farbe fuer "WLAN"/"LAN"/"VPN"
    [string]$FillColor = "#2B2B2B",
    [string]$BorderColor = "#5C5C5C"
)

Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing, UIAutomationClient, UIAutomationTypes, WindowsBase -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Text;
using System.Threading;
using System.Windows.Forms;
using System.Windows.Automation;
using System.Net;
using System.Net.Sockets;
using System.Net.NetworkInformation;
using System.Runtime.InteropServices;

public class AdapterInfo
{
    public string Name, Label, Ip;
    public AdapterInfo(string name, string label, string ip) { Name = name; Label = label; Ip = ip; }
}

public class IpWidget : Form
{
    [DllImport("user32.dll")] static extern IntPtr FindWindow(string cls, string win);
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder sb, int max);
    [DllImport("user32.dll")] static extern bool SetProcessDPIAware();
    [DllImport("gdi32.dll")] static extern IntPtr CreateRoundRectRgn(int l, int t, int r, int b, int w, int h);
    [DllImport("gdi32.dll")] static extern bool DeleteObject(IntPtr h);

    [StructLayout(LayoutKind.Sequential)]
    public struct RECT { public int L, T, R, B; }

    static readonly IntPtr HWND_TOPMOST = new IntPtr(-1);
    const uint SWP_NOACTIVATE = 0x0010;
    const TextFormatFlags TF = TextFormatFlags.SingleLine | TextFormatFlags.NoPadding | TextFormatFlags.VerticalCenter;

    List<AdapterInfo> adapters = new List<AdapterInfo>();
    string selectedName = null;        // null = automatisch (Standardroute)
    AdapterInfo current = null;        // was gerade angezeigt wird
    string flash = null;               // kurze Rueckmeldung, z. B. "Kopiert!"
    int margin, offsetRight;
    float scale;
    DateTime started;
    Color textColor, labelColor, borderColor;
    volatile int trayLeft = -1;
    int scanBusy = 0;
    ToolTip tip = new ToolTip();
    System.Windows.Forms.Timer flashTimer = new System.Windows.Forms.Timer();

    public IpWidget(int intervalMinutes, int margin, int offsetRight, string text, string label, string fill, string border)
    {
        this.margin = margin;
        this.offsetRight = offsetRight;
        using (Graphics g = Graphics.FromHwnd(IntPtr.Zero)) { scale = g.DpiX / 96f; }
        textColor = ColorTranslator.FromHtml(text);
        labelColor = ColorTranslator.FromHtml(label);
        borderColor = ColorTranslator.FromHtml(border);

        FormBorderStyle = FormBorderStyle.None;
        ShowInTaskbar = false;
        TopMost = true;
        StartPosition = FormStartPosition.Manual;
        Location = new Point(-32000, -32000);   // Start ausserhalb des Bildschirms
        Opacity = 0;                            // unsichtbar, bis die Position steht
        started = DateTime.Now;
        BackColor = ColorTranslator.FromHtml(fill);
        Font = new Font("Segoe UI", 9f);
        DoubleBuffered = true;
        Cursor = Cursors.Hand;

        ContextMenuStrip = new ContextMenuStrip();
        ContextMenuStrip.Opening += delegate { BuildMenu(); };
        MouseClick += delegate (object s, MouseEventArgs e) { if (e.Button == MouseButtons.Left) NextAdapter(); };

        flashTimer.Interval = 1200;
        flashTimer.Tick += delegate { flashTimer.Stop(); flash = null; Reposition(); Invalidate(); };

        System.Windows.Forms.Timer ipTimer = new System.Windows.Forms.Timer();
        ipTimer.Interval = Math.Max(1, intervalMinutes) * 60 * 1000;
        ipTimer.Tick += delegate { RefreshIp(); };
        ipTimer.Start();

        System.Windows.Forms.Timer scanTimer = new System.Windows.Forms.Timer();
        scanTimer.Interval = 2000;
        scanTimer.Tick += delegate { ScanTray(); };
        scanTimer.Start();

        System.Windows.Forms.Timer posTimer = new System.Windows.Forms.Timer();
        posTimer.Interval = 500;
        posTimer.Tick += delegate { Reposition(); };
        posTimer.Start();

        NetworkChange.NetworkAddressChanged += delegate {
            if (IsHandleCreated) BeginInvoke((MethodInvoker)delegate { RefreshIp(); });
        };

        RefreshIp();
        ScanTray();
        Reposition();
    }

    protected override CreateParams CreateParams
    {
        get
        {
            CreateParams cp = base.CreateParams;
            cp.ExStyle |= 0x80;        // WS_EX_TOOLWINDOW: nicht in Alt+Tab
            cp.ExStyle |= 0x08000000;  // WS_EX_NOACTIVATE: stiehlt keinen Fokus
            return cp;
        }
    }

    // ---------- Adapter / IP ----------
    static string Classify(NetworkInterface ni)
    {
        string d = (ni.Description + " " + ni.Name).ToLowerInvariant();
        string[] vpn = { "vpn", "wireguard", "wintun", "tap-", "openvpn", "tailscale", "zerotier", "teleport", "anyconnect", "fortinet", "globalprotect" };
        foreach (string k in vpn) if (d.Contains(k)) return "VPN";
        if (ni.NetworkInterfaceType == NetworkInterfaceType.Ppp || ni.NetworkInterfaceType == NetworkInterfaceType.Tunnel) return "VPN";
        string[] vm = { "hyper-v", "vethernet", "virtualbox", "vmware", "wsl" };
        foreach (string k in vm) if (d.Contains(k)) return "VM";
        if (ni.NetworkInterfaceType == NetworkInterfaceType.Wireless80211) return "WLAN";
        return "LAN";
    }

    static List<AdapterInfo> GetAdapters()
    {
        List<AdapterInfo> list = new List<AdapterInfo>();
        try
        {
            foreach (NetworkInterface ni in NetworkInterface.GetAllNetworkInterfaces())
            {
                if (ni.OperationalStatus != OperationalStatus.Up) continue;
                if (ni.NetworkInterfaceType == NetworkInterfaceType.Loopback) continue;
                foreach (UnicastIPAddressInformation ua in ni.GetIPProperties().UnicastAddresses)
                {
                    if (ua.Address.AddressFamily != AddressFamily.InterNetwork) continue;
                    string s = ua.Address.ToString();
                    if (s.StartsWith("169.254.")) continue;
                    list.Add(new AdapterInfo(ni.Name, Classify(ni), s));
                    break;
                }
            }
        }
        catch { }
        return list;
    }

    static string GetDefaultRouteIp()
    {
        try
        {
            // UDP-"Connect" sendet nichts, liefert aber die Quell-IP der Standardroute
            using (Socket s = new Socket(AddressFamily.InterNetwork, SocketType.Dgram, ProtocolType.Udp))
            {
                s.Connect(IPAddress.Parse("8.8.8.8"), 53);
                return ((IPEndPoint)s.LocalEndPoint).Address.ToString();
            }
        }
        catch { return null; }
    }

    void RefreshIp()
    {
        adapters = GetAdapters();
        current = null;
        if (selectedName != null)
        {
            foreach (AdapterInfo a in adapters) if (a.Name == selectedName) current = a;
            if (current == null) selectedName = null;   // Adapter weg -> zurueck auf Auto
        }
        if (current == null)
        {
            string ip = GetDefaultRouteIp();
            if (ip != null)
            {
                foreach (AdapterInfo a in adapters) if (a.Ip == ip) current = a;
                if (current == null) current = new AdapterInfo("", "", ip);
            }
        }
        UpdateTooltip();
        Reposition();
        Invalidate();
    }

    void NextAdapter()
    {
        adapters = GetAdapters();
        int idx = -1;   // -1 = Auto
        for (int i = 0; i < adapters.Count; i++) if (adapters[i].Name == selectedName) idx = i;
        idx++;
        selectedName = idx < adapters.Count ? adapters[idx].Name : null;
        RefreshIp();
        ShowFlash(null);
    }

    void SelectAdapter(string name)
    {
        selectedName = name;
        RefreshIp();
    }

    void CopyIp()
    {
        if (current == null) return;
        try { Clipboard.SetText(current.Ip); ShowFlash("Kopiert!"); } catch { }
    }

    void ShowFlash(string text)
    {
        if (text == null) return;
        flash = text;
        flashTimer.Stop();
        flashTimer.Start();
        Invalidate();
    }

    void BuildMenu()
    {
        adapters = GetAdapters();
        ContextMenuStrip m = ContextMenuStrip;
        m.Items.Clear();
        ToolStripMenuItem auto = new ToolStripMenuItem("Automatisch (Standardroute)");
        auto.Checked = selectedName == null;
        auto.Click += delegate { SelectAdapter(null); };
        m.Items.Add(auto);
        foreach (AdapterInfo a in adapters)
        {
            string name = a.Name;
            ToolStripMenuItem it = new ToolStripMenuItem(a.Label + "  " + a.Ip + "   (" + a.Name + ")");
            it.Checked = selectedName == a.Name;
            it.Click += delegate { SelectAdapter(name); };
            m.Items.Add(it);
        }
        m.Items.Add(new ToolStripSeparator());
        m.Items.Add("IP kopieren", null, delegate { CopyIp(); });
        m.Items.Add("Aktualisieren", null, delegate { RefreshIp(); ScanTray(); });
        m.Items.Add("Beenden", null, delegate { Close(); });
    }

    void UpdateTooltip()
    {
        string t = current == null ? "Keine Verbindung" :
            "IP: " + current.Ip + (current.Name != "" ? "\nAdapter: " + current.Name : "");
        t += "\nModus: " + (selectedName == null ? "automatisch (Standardroute)" : "fix gewaehlt");
        t += "\nStand: " + DateTime.Now.ToString("HH:mm:ss");
        if (trayLeft < 0) t += "\nPosition: Fallback (Tray nicht erkannt)";
        t += "\n\nKlick = naechster Adapter\nRechtsklick = Menue / kopieren";
        tip.SetToolTip(this, t);
    }

    // ---------- Tray-Erkennung per UI Automation ----------
    void ScanTray()
    {
        if (Interlocked.Exchange(ref scanBusy, 1) == 1) return;
        float sc = scale;
        ThreadPool.QueueUserWorkItem(delegate
        {
            try
            {
                IntPtr tray = FindWindow("Shell_TrayWnd", null);
                RECT tr;
                if (tray == IntPtr.Zero || !GetWindowRect(tray, out tr)) { trayLeft = -1; return; }

                AutomationElement root = AutomationElement.FromHandle(tray);
                AutomationElementCollection btns = root.FindAll(TreeScope.Descendants,
                    new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.Button));

                List<System.Windows.Rect> rects = new List<System.Windows.Rect>();
                foreach (AutomationElement b in btns)
                {
                    System.Windows.Rect br;
                    try
                    {
                        if (b.Current.IsOffscreen) continue;
                        br = b.Current.BoundingRectangle;
                    }
                    catch { continue; }
                    if (br.IsEmpty || br.Width < 1 || br.Height < 1) continue;
                    if (br.Bottom < tr.T || br.Top > tr.B || br.Left < tr.L || br.Right > tr.R) continue;
                    rects.Add(br);
                }
                if (rects.Count == 0) { trayLeft = -1; return; }

                rects.Sort(delegate (System.Windows.Rect a, System.Windows.Rect b) { return b.Right.CompareTo(a.Right); });
                double gap = 30 * sc;
                double left = rects[0].Left;
                for (int i = 1; i < rects.Count; i++)
                {
                    if (rects[i].Right >= left - gap) left = Math.Min(left, rects[i].Left);
                    else break;
                }
                trayLeft = (int)left;
            }
            catch { trayLeft = -1; }
            finally { Interlocked.Exchange(ref scanBusy, 0); }
        });
    }

    // ---------- Position ----------
    bool ForegroundIsFullscreen()
    {
        IntPtr fg = GetForegroundWindow();
        if (fg == IntPtr.Zero || fg == Handle) return false;
        StringBuilder sb = new StringBuilder(64);
        GetClassName(fg, sb, 64);
        string cls = sb.ToString();
        if (cls == "Progman" || cls == "WorkerW" || cls == "Shell_TrayWnd") return false;
        RECT r;
        if (!GetWindowRect(fg, out r)) return false;
        Rectangle b = Screen.FromHandle(fg).Bounds;
        return r.L <= b.Left && r.T <= b.Top && r.R >= b.Right && r.B >= b.Bottom;
    }

    string LabelText { get { return (current == null || current.Label == "") ? "" : current.Label; } }
    string IpText { get { return current == null ? "offline" : current.Ip; } }
    int Gap { get { return (int)(3 * scale); } }

    int ContentWidth()
    {
        if (flash != null) return TextRenderer.MeasureText(flash, Font, Size.Empty, TF).Width;
        int w = TextRenderer.MeasureText(IpText, Font, Size.Empty, TF).Width;
        if (LabelText != "") w += TextRenderer.MeasureText(LabelText, Font, Size.Empty, TF).Width + Gap;
        return w;
    }

    void Reposition()
    {
        if (!IsHandleCreated) return;
        IntPtr tray = FindWindow("Shell_TrayWnd", null);
        RECT r;
        if (tray == IntPtr.Zero || !GetWindowRect(tray, out r) || ForegroundIsFullscreen())
        {
            if (Visible) Hide();
            return;
        }
        if (!Visible) Show();

        int barH = r.B - r.T;
        int padX = (int)(8 * scale);
        int w = ContentWidth() + 2 * padX;
        int h = Math.Max(16, barH - (int)(16 * scale));
        int right = trayLeft >= 0 ? trayLeft - (int)(margin * scale)
                                  : r.R - (int)(offsetRight * scale);
        SetWindowPos(Handle, HWND_TOPMOST, right - w, r.T + (barH - h) / 2, w, h, SWP_NOACTIVATE);

        // Erst einblenden, wenn der Tray erkannt ist (spaetestens nach 5 s mit Fallback-Position)
        if (Opacity < 1 && (trayLeft >= 0 || (DateTime.Now - started).TotalSeconds > 5))
            Opacity = 1;
    }

    // ---------- Darstellung ----------
    int Radius { get { return (int)(8 * scale); } }

    protected override void OnSizeChanged(EventArgs e)
    {
        base.OnSizeChanged(e);
        IntPtr rgn = CreateRoundRectRgn(0, 0, Width + 1, Height + 1, Radius, Radius);
        Region = Region.FromHrgn(rgn);
        DeleteObject(rgn);
        Invalidate();
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        Graphics g = e.Graphics;
        g.SmoothingMode = SmoothingMode.AntiAlias;
        int d = Radius;
        Rectangle rc = new Rectangle(0, 0, Width - 1, Height - 1);
        using (GraphicsPath p = new GraphicsPath())
        {
            p.AddArc(rc.X, rc.Y, d, d, 180, 90);
            p.AddArc(rc.Right - d, rc.Y, d, d, 270, 90);
            p.AddArc(rc.Right - d, rc.Bottom - d, d, d, 0, 90);
            p.AddArc(rc.X, rc.Bottom - d, d, d, 90, 90);
            p.CloseFigure();
            using (Pen pen = new Pen(borderColor, Math.Max(1f, scale))) g.DrawPath(pen, p);
        }

        int x = (Width - ContentWidth()) / 2;
        if (flash != null)
        {
            TextRenderer.DrawText(g, flash, Font, new Rectangle(x, 0, Width - x, Height), textColor, BackColor, TF);
            return;
        }
        if (LabelText != "")
        {
            TextRenderer.DrawText(g, LabelText, Font, new Rectangle(x, 0, Width - x, Height), labelColor, BackColor, TF);
            x += TextRenderer.MeasureText(LabelText, Font, Size.Empty, TF).Width + Gap;
        }
        TextRenderer.DrawText(g, IpText, Font, new Rectangle(x, 0, Width - x, Height), textColor, BackColor, TF);
    }

    public static void Run(int intervalMinutes, int margin, int offsetRight, string text, string label, string fill, string border)
    {
        bool isNew;
        using (Mutex m = new Mutex(true, "IpTaskbarWidget_SingleInstance", out isNew))
        {
            if (!isNew) return;   // laeuft schon
            SetProcessDPIAware();
            Application.EnableVisualStyles();
            Application.Run(new IpWidget(intervalMinutes, margin, offsetRight, text, label, fill, border));
        }
    }
}
'@

[IpWidget]::Run($IntervalMinutes, $Margin, $OffsetRight, $TextColor, $LabelColor, $FillColor, $BorderColor)
