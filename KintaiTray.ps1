# =============================================================
#  勤怠トレイ (KintaiTray)
#  タスクバー上に「勤務トグル + 今日/今月の集計」パネルを常時表示し、
#  通知領域にもアイコンを置きます。
#  記録ファイル: %APPDATA%\KintaiTray\records.csv
# =============================================================

# ---- 設定 ----------------------------------------------------
$HourlyWage = 2500   # 時給（円）

# ---- 準備 ----------------------------------------------------
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# フォーカスを奪わず、最前面に居続けるパネル用のウィンドウ
$cs = @'
using System;
using System.Text;
using System.Drawing;
using System.Windows.Forms;
using System.Runtime.InteropServices;

public class KintaiPanelForm : Form {
    [DllImport("user32.dll")]
    static extern bool SetWindowPos(IntPtr hWnd, IntPtr after, int x, int y, int cx, int cy, uint flags);
    [DllImport("user32.dll")]
    public static extern bool SetProcessDPIAware();

    [StructLayout(LayoutKind.Sequential)]
    struct RECT { public int Left, Top, Right, Bottom; }
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern IntPtr FindWindow(string cls, string name);
    [DllImport("user32.dll")]
    static extern bool GetWindowRect(IntPtr hWnd, out RECT r);
    [DllImport("shell32.dll")]
    static extern int SHQueryUserNotificationState(out int state);

    // タスクバーの現在の位置（自動で隠す設定のときは画面外へ移動している）
    public static Rectangle GetTaskbarRect() {
        IntPtr h = FindWindow("Shell_TrayWnd", null);
        RECT r;
        if (h == IntPtr.Zero || !GetWindowRect(h, out r)) return Rectangle.Empty;
        return Rectangle.FromLTRB(r.Left, r.Top, r.Right, r.Bottom);
    }

    [StructLayout(LayoutKind.Sequential)]
    struct POINT { public int X, Y; }
    [DllImport("user32.dll")]
    static extern IntPtr WindowFromPoint(POINT p);
    [DllImport("user32.dll")]
    static extern IntPtr GetAncestor(IntPtr hWnd, uint flags);

    [DllImport("user32.dll")]
    static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern int GetClassName(IntPtr hWnd, StringBuilder sb, int max);

    // タスクバーが見えているか。
    //  1. 自動で隠す設定で画面外へ退いているときは false
    //  2. タスクバーの左端か右端が見えていれば true
    //  3. 見えないときは、全画面アプリが前面にある場合だけ false（スタートメニュー等が重なっているだけなら true）
    public static bool IsTaskbarVisible() {
        IntPtr tb = FindWindow("Shell_TrayWnd", null);
        RECT r;
        if (tb == IntPtr.Zero || !GetWindowRect(tb, out r)) return true;
        Rectangle scr = Screen.PrimaryScreen.Bounds;
        if (r.Top < scr.Top - 2 || r.Bottom > scr.Bottom + 2) return false;

        int y = (r.Top + r.Bottom) / 2;
        int[] xs = { r.Left + 2, r.Right - 3 };
        foreach (int x in xs) {
            POINT p; p.X = x; p.Y = y;
            IntPtr h = WindowFromPoint(p);
            if (h != IntPtr.Zero && GetAncestor(h, 2) == tb) return true;   // 2 = GA_ROOT
        }

        IntPtr fg = GetForegroundWindow();
        RECT fr;
        if (fg == IntPtr.Zero || !GetWindowRect(fg, out fr)) return true;
        StringBuilder sb = new StringBuilder(256);
        GetClassName(fg, sb, 256);
        string cls = sb.ToString();
        if (cls == "Progman" || cls == "WorkerW" || cls == "Shell_TrayWnd") return true;
        Rectangle mon = Screen.FromHandle(fg).Bounds;
        bool covers = fr.Left <= mon.Left && fr.Top <= mon.Top && fr.Right >= mon.Right && fr.Bottom >= mon.Bottom;
        return !(covers && mon == scr);
    }

    // 全画面アプリ（動画・ゲーム・プレゼン）を使用中か（現在は未使用）
    public static bool IsFullscreenAppRunning() {
        int st;
        if (SHQueryUserNotificationState(out st) != 0) return false;
        // 2=QUNS_BUSY, 3=QUNS_RUNNING_D3D_FULL_SCREEN, 4=QUNS_PRESENTATION_MODE
        return st == 2 || st == 3 || st == 4;
    }

    public KintaiPanelForm() {
        FormBorderStyle = FormBorderStyle.None;
        ShowInTaskbar = false;
        StartPosition = FormStartPosition.Manual;
        TopMost = true;
        DoubleBuffered = true;
    }
    protected override CreateParams CreateParams {
        get {
            CreateParams cp = base.CreateParams;
            // WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW | WS_EX_TOPMOST
            cp.ExStyle |= 0x08000000 | 0x00000080 | 0x00000008;
            return cp;
        }
    }
    protected override bool ShowWithoutActivation { get { return true; } }
    public void BringToTop() {
        // HWND_TOPMOST, SWP_NOSIZE|SWP_NOMOVE|SWP_NOACTIVATE
        SetWindowPos(Handle, new IntPtr(-1), 0, 0, 0, 0, 0x0001 | 0x0002 | 0x0010);
    }
}

public class KintaiFlyoutForm : Form {
    [DllImport("dwmapi.dll")]
    static extern int DwmSetWindowAttribute(IntPtr hWnd, int attr, ref int val, int size);
    [DllImport("user32.dll")]
    static extern bool SetForegroundWindow(IntPtr hWnd);

    public KintaiFlyoutForm() {
        FormBorderStyle = FormBorderStyle.None;
        ShowInTaskbar = false;
        StartPosition = FormStartPosition.Manual;
        TopMost = true;
        KeyPreview = true;
        AutoScaleMode = AutoScaleMode.None;
    }
    protected override CreateParams CreateParams {
        get {
            CreateParams cp = base.CreateParams;
            cp.ClassStyle |= 0x00020000;   // CS_DROPSHADOW
            cp.ExStyle |= 0x00000080;      // WS_EX_TOOLWINDOW
            return cp;
        }
    }
    protected override void OnHandleCreated(EventArgs e) {
        base.OnHandleCreated(e);
        try { int v = 2; DwmSetWindowAttribute(Handle, 33, ref v, 4); } catch { }  // Windows 11 の角丸
    }
    public void ShowAndFocus() {
        Show();
        Activate();
        SetForegroundWindow(Handle);
    }
}
'@
Add-Type -TypeDefinition $cs -ReferencedAssemblies System.Windows.Forms, System.Drawing -ErrorAction Stop

[void][KintaiPanelForm]::SetProcessDPIAware()
[System.Windows.Forms.Application]::EnableVisualStyles()

$AppName   = '勤怠トレイ'
$DataDir   = Join-Path $env:APPDATA 'KintaiTray'
$DataFile  = Join-Path $DataDir 'records.csv'
$PanelFile = Join-Path $DataDir 'panel.txt'
$DateFmt   = 'yyyy-MM-dd HH:mm:ss'
$Culture   = [System.Globalization.CultureInfo]::InvariantCulture
$Utf8      = New-Object System.Text.UTF8Encoding($false)
$Utf8Bom   = New-Object System.Text.UTF8Encoding($true)   # Excel でも文字化けしないように

# 二重起動の防止
$script:Mutex = New-Object System.Threading.Mutex($false, 'Local\KintaiTray_SingleInstance')
if (-not $script:Mutex.WaitOne(0)) {
    [System.Windows.Forms.MessageBox]::Show('勤怠トレイは既に起動しています。', $AppName) | Out-Null
    exit
}

if (-not (Test-Path $DataDir)) { New-Item -ItemType Directory -Path $DataDir | Out-Null }

# 画面の拡大率
$gTmp = [System.Drawing.Graphics]::FromHwnd([IntPtr]::Zero)
$script:DpiScale = $gTmp.DpiX / 96.0
$gTmp.Dispose()
function Px([double]$v) { return [int][math]::Round($v * $script:DpiScale) }

# ---- 記録の読み書き ------------------------------------------
# 1行 = 1回の勤務。End が空なら勤務中。Note は作業内容。
$script:Records = New-Object System.Collections.ArrayList

function Load-Records {
    $script:Records.Clear()
    if (-not (Test-Path $DataFile)) { return }
    $lines = [System.IO.File]::ReadAllLines($DataFile, $Utf8)
    foreach ($line in ($lines | Select-Object -Skip 1)) {
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        $cols  = $line.Split([char[]]',', 3)
        $start = [datetime]::ParseExact($cols[0].Trim(), $DateFmt, $Culture)
        $end   = $null
        if ($cols.Count -gt 1 -and $cols[1].Trim() -ne '') {
            $end = [datetime]::ParseExact($cols[1].Trim(), $DateFmt, $Culture)
        }
        $note = ''
        if ($cols.Count -gt 2) {
            $note = $cols[2].Trim()
            if ($note.Length -ge 2 -and $note.StartsWith('"') -and $note.EndsWith('"')) {
                $note = $note.Substring(1, $note.Length - 2).Replace('""', '"')
            }
        }
        [void]$script:Records.Add([pscustomobject]@{ Start = $start; End = $end; Note = $note })
    }
}

function Save-Records {
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add('Start,End,Note')
    foreach ($r in $script:Records) {
        $e = ''
        if ($null -ne $r.End) { $e = $r.End.ToString($DateFmt, $Culture) }
        $n = '"' + ([string]$r.Note).Replace('"', '""') + '"'
        $lines.Add($r.Start.ToString($DateFmt, $Culture) + ',' + $e + ',' + $n)
    }
    [System.IO.File]::WriteAllLines($DataFile, $lines, $Utf8Bom)
}

function Get-OpenRecord {
    $script:Records | Where-Object { $null -eq $_.End } | Select-Object -Last 1
}

# 指定期間 [from, to) に含まれる労働秒数（勤務中の分は現在時刻まで）
function Get-WorkedSeconds([datetime]$from, [datetime]$to) {
    $now = Get-Date
    $total = 0.0
    foreach ($r in $script:Records) {
        $s = $r.Start
        $e = if ($null -ne $r.End) { $r.End } else { $now }
        if ($s -lt $from) { $s = $from }
        if ($e -gt $to)   { $e = $to }
        if ($e -gt $s)    { $total += ($e - $s).TotalSeconds }
    }
    return $total
}

function Format-Duration([double]$seconds) {
    $min = [math]::Floor($seconds / 60)
    return ('{0}時間{1:00}分' -f [math]::Floor($min / 60), ($min % 60))
}
function Get-Wage([double]$seconds) { return [math]::Floor($seconds / 3600 * $HourlyWage) }
function Format-Yen([double]$yen) { return ('{0:N0}円' -f $yen) }

function Get-Summary {
    $today      = (Get-Date).Date
    $monthStart = New-Object DateTime($today.Year, $today.Month, 1)
    $todaySec   = Get-WorkedSeconds $today $today.AddDays(1)
    $monthSec   = Get-WorkedSeconds $monthStart $monthStart.AddMonths(1)
    return [pscustomobject]@{
        Open      = Get-OpenRecord
        TodaySec  = $todaySec
        TodayWage = Get-Wage $todaySec
        MonthSec  = $monthSec
        MonthWage = Get-Wage $monthSec
    }
}

function Get-NowSec {
    $now = Get-Date
    return $now.AddTicks(-($now.Ticks % [TimeSpan]::TicksPerSecond))
}

# ---- 色（Windows のライト/ダーク設定に合わせる）---------------
$isLight = $true
try {
    $v = Get-ItemPropertyValue 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' 'SystemUsesLightTheme' -ErrorAction Stop
    $isLight = ($v -eq 1)
} catch { }

if ($isLight) {
    $ColBg     = [System.Drawing.Color]::FromArgb(243, 243, 243)
    $ColBorder = [System.Drawing.Color]::FromArgb(205, 205, 205)
    $ColText   = [System.Drawing.Color]::FromArgb(25, 25, 25)
    $ColSub    = [System.Drawing.Color]::FromArgb(95, 95, 95)
    $ColOff    = [System.Drawing.Color]::FromArgb(150, 150, 150)
} else {
    $ColBg     = [System.Drawing.Color]::FromArgb(36, 36, 36)
    $ColBorder = [System.Drawing.Color]::FromArgb(70, 70, 70)
    $ColText   = [System.Drawing.Color]::FromArgb(240, 240, 240)
    $ColSub    = [System.Drawing.Color]::FromArgb(180, 180, 180)
    $ColOff    = [System.Drawing.Color]::FromArgb(110, 110, 110)
}
$ColOn = [System.Drawing.Color]::FromArgb(34, 160, 90)

$FontMain  = New-Object System.Drawing.Font('Yu Gothic UI', 9, [System.Drawing.FontStyle]::Regular)
$FontBold  = New-Object System.Drawing.Font('Yu Gothic UI', 9, [System.Drawing.FontStyle]::Bold)
$FontSmall = New-Object System.Drawing.Font('Yu Gothic UI', 8, [System.Drawing.FontStyle]::Bold)

# ---- 通知領域アイコン（勤務中=緑 / 勤務外=灰）-----------------
function New-StatusIcon([System.Drawing.Color]$color) {
    $bmp = New-Object System.Drawing.Bitmap(32, 32)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.Clear([System.Drawing.Color]::Transparent)
    $brush = New-Object System.Drawing.SolidBrush($color)
    $g.FillEllipse($brush, 1, 1, 30, 30)
    $pen = New-Object System.Drawing.Pen([System.Drawing.Color]::White, 3.5)
    $pen.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
    $pen.EndCap   = [System.Drawing.Drawing2D.LineCap]::Round
    $g.DrawLine($pen, 16, 16, 16, 7)
    $g.DrawLine($pen, 16, 16, 23, 16)
    $g.Dispose(); $brush.Dispose(); $pen.Dispose()
    return [System.Drawing.Icon]::FromHandle($bmp.GetHicon())
}
$IconWorking = New-StatusIcon $ColOn
$IconIdle    = New-StatusIcon ([System.Drawing.Color]::FromArgb(120, 120, 120))

# ---- メニュー（右クリック）------------------------------------
$notify = New-Object System.Windows.Forms.NotifyIcon
$menu   = New-Object System.Windows.Forms.ContextMenuStrip

$miFly      = New-Object System.Windows.Forms.ToolStripMenuItem('作業内容・今日の記録を開く')
$miStart    = New-Object System.Windows.Forms.ToolStripMenuItem('労働開始')
$miEnd      = New-Object System.Windows.Forms.ToolStripMenuItem('労働終了')
$miToday    = New-Object System.Windows.Forms.ToolStripMenuItem('今日の労働時間: -')
$miTodayPay = New-Object System.Windows.Forms.ToolStripMenuItem('今日の賃金: -')
$miMonthPay = New-Object System.Windows.Forms.ToolStripMenuItem('今月の賃金: -')
$miShowPnl  = New-Object System.Windows.Forms.ToolStripMenuItem('パネルを表示')
$miResetPos = New-Object System.Windows.Forms.ToolStripMenuItem('パネルの位置を元に戻す')
$miExcel    = New-Object System.Windows.Forms.ToolStripMenuItem('Excelで開く')
$miOpenFile = New-Object System.Windows.Forms.ToolStripMenuItem('記録ファイル（CSV）を開く')
$miExit     = New-Object System.Windows.Forms.ToolStripMenuItem('アプリを終了')

$miStart.Font = $FontBold
$miEnd.Font   = $FontBold
$miShowPnl.Checked = $true

foreach ($item in @($miFly, (New-Object System.Windows.Forms.ToolStripSeparator), $miStart, $miEnd, (New-Object System.Windows.Forms.ToolStripSeparator),
                    $miToday, $miTodayPay, $miMonthPay, (New-Object System.Windows.Forms.ToolStripSeparator),
                    $miExcel, $miOpenFile, (New-Object System.Windows.Forms.ToolStripSeparator),
                    $miShowPnl, $miResetPos, $miExit)) {
    [void]$menu.Items.Add($item)
}
$notify.ContextMenuStrip = $menu

function Show-Balloon([string]$title, [string]$text) {
    $notify.ShowBalloonTip(4000, $title, $text, [System.Windows.Forms.ToolTipIcon]::Info)
}

function Invoke-Safely([scriptblock]$action) {
    try { & $action }
    catch {
        [System.Windows.Forms.MessageBox]::Show("エラーが発生しました:`n" + $_.Exception.Message, $AppName) | Out-Null
    }
}

# ---- タスクバーパネル ----------------------------------------
$panel = New-Object KintaiPanelForm
$panel.BackColor = $ColBg
$panelTip = New-Object System.Windows.Forms.ToolTip
$panelTip.ShowAlways = $true

$script:Summary = $null
$script:Working = $false
$script:L = $null   # レイアウト情報

function Get-TaskbarRect {
    $r = [KintaiPanelForm]::GetTaskbarRect()
    if ($r.IsEmpty -or $r.Width -lt $r.Height) {
        # 見つからない / 縦置きのときは画面下端に仮のタスクバーがあるものとする
        $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
        $r = New-Object System.Drawing.Rectangle($b.Left, ($b.Bottom - (Px 48)), $b.Width, (Px 48))
    }
    return $r
}

function New-RoundPath([System.Drawing.Rectangle]$r) {
    $p = New-Object System.Drawing.Drawing2D.GraphicsPath
    $d = $r.Height
    $p.AddArc($r.X, $r.Y, $d, $d, 90, 180)
    $p.AddArc($r.Right - $d, $r.Y, $d, $d, 270, 180)
    $p.CloseFigure()
    return $p
}

function Update-PanelLayout {
    $s = $script:Summary
    $statusText = if ($script:Working) { '勤務中' } else { '勤務外' }
    $line1 = '今日  ' + (Format-Duration $s.TodaySec) + '   ' + (Format-Yen $s.TodayWage)
    $line2 = '今月  ' + (Format-Yen $s.MonthWage)

    $flags = [System.Windows.Forms.TextFormatFlags]::NoPadding
    $sz1 = [System.Windows.Forms.TextRenderer]::MeasureText($line1, $FontMain, [System.Drawing.Size]::Empty, $flags)
    $sz2 = [System.Windows.Forms.TextRenderer]::MeasureText($line2, $FontMain, [System.Drawing.Size]::Empty, $flags)
    $szS = [System.Windows.Forms.TextRenderer]::MeasureText('勤務外', $FontSmall, [System.Drawing.Size]::Empty, $flags)

    $tb = Get-TaskbarRect
    $h = if ($tb.Height -ge (Px 36)) { [math]::Min((Px 42), $tb.Height - (Px 6)) } else { Px 42 }
    $h = [math]::Max($h, $sz1.Height + $sz2.Height + (Px 6))

    $pad   = Px 10
    $pillW = Px 38
    $pillH = Px 18
    $col1W = [math]::Max($pillW, $szS.Width)
    $textW = [math]::Max($sz1.Width, $sz2.Width)
    $w = $pad + $col1W + $pad + (Px 4) + $textW + $pad

    $col1Top = [int](($h - ($pillH + (Px 2) + $szS.Height)) / 2)
    $pillX = $pad + [int](($col1W - $pillW) / 2)
    $textX = $pad + $col1W + $pad + (Px 4)
    $textTop = [int](($h - ($sz1.Height + $sz2.Height + (Px 2))) / 2)

    $script:L = [pscustomobject]@{
        Pill       = New-Object System.Drawing.Rectangle($pillX, $col1Top, $pillW, $pillH)
        StatusRect = New-Object System.Drawing.Rectangle($pad, ($col1Top + $pillH + (Px 2)), $col1W, $szS.Height)
        HitRect    = New-Object System.Drawing.Rectangle(0, 0, ($pad + $col1W + $pad), $h)
        SepX       = $pad + $col1W + $pad
        StatusText = $statusText
        Line1      = $line1
        Line2      = $line2
        Line1Pt    = New-Object System.Drawing.Point($textX, $textTop)
        Line2Pt    = New-Object System.Drawing.Point($textX, ($textTop + $sz1.Height + (Px 2)))
    }
    $panel.ClientSize = New-Object System.Drawing.Size($w, $h)
}

# パネルの横位置 = タスクバー右端からの距離。縦位置は常にタスクバーに合わせる。
$script:DefaultRightOffset = Px 430
$script:RightOffset = $script:DefaultRightOffset

function Save-PanelLocation {
    [System.IO.File]::WriteAllText($PanelFile, [string]$script:RightOffset, $Utf8)
}

function Load-PanelLocation {
    if (Test-Path $PanelFile) {
        try {
            $t = ([System.IO.File]::ReadAllText($PanelFile, $Utf8)).Trim()
            if ($t -match '^-?\d+$') { $script:RightOffset = [int]$t }
        } catch { }
    }
}

function Get-PanelTarget {
    $tb = Get-TaskbarRect
    $x = $tb.Right - $script:RightOffset - $panel.Width
    $minX = $tb.Left + (Px 4)
    $maxX = $tb.Right - $panel.Width - (Px 4)
    if ($x -lt $minX) { $x = $minX }
    if ($x -gt $maxX) { $x = $maxX }
    $y = $tb.Top + [int](($tb.Height - $panel.Height) / 2)
    return New-Object System.Drawing.Point($x, $y)
}

# タスクバーに合わせてパネルを動かす（100ミリ秒ごとに呼ぶ）
$script:PanelWanted = $true
function Sync-Panel {
    if (-not $script:PanelWanted) {
        if ($panel.Visible) { $panel.Hide() }
        return
    }
    if ($null -ne $script:DragStart) { return }

    # マウスがパネル上にある間は、タスクバーが隠れ始めてもその場に残してクリックできるようにする
    if ($panel.Visible -and $panel.Bounds.Contains([System.Windows.Forms.Cursor]::Position)) {
        if (-not $menu.Visible) { $panel.BringToTop() }
        return
    }

    # タスクバーが見えていないとき（全画面アプリ・自動で隠れている）はパネルも隠す
    if (-not [KintaiPanelForm]::IsTaskbarVisible()) {
        if ($panel.Visible) { $panel.Hide() }
        return
    }

    $target = Get-PanelTarget
    # 念のため、主ディスプレイからはみ出す位置には出さない（上下2画面対策）
    $mainScreen = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $rect = New-Object System.Drawing.Rectangle($target.X, $target.Y, $panel.Width, $panel.Height)
    if (-not $mainScreen.Contains($rect)) {
        if ($panel.Visible) { $panel.Hide() }
        return
    }

    if ($panel.Location -ne $target) { $panel.Location = $target }
    if (-not $panel.Visible) { $panel.Show() }
    if (-not $menu.Visible) { $panel.BringToTop() }
}

$panel.add_Paint({
    param($sender, $e)
    $L = $script:L
    if ($null -eq $L) { return }
    $g = $e.Graphics
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $w = $panel.ClientSize.Width; $h = $panel.ClientSize.Height

    $pen = New-Object System.Drawing.Pen($ColBorder, 1)
    $g.DrawRectangle($pen, 0, 0, $w - 1, $h - 1)
    $g.DrawLine($pen, $L.SepX, (Px 8), $L.SepX, $h - (Px 8))
    $pen.Dispose()

    # トグルスイッチ
    $on = $script:Working
    $path = New-RoundPath $L.Pill
    $brush = New-Object System.Drawing.SolidBrush($(if ($on) { $ColOn } else { $ColOff }))
    $g.FillPath($brush, $path)
    $brush.Dispose(); $path.Dispose()
    $m = Px 3
    $d = $L.Pill.Height - 2 * $m
    $kx = if ($on) { $L.Pill.Right - $m - $d } else { $L.Pill.X + $m }
    $g.FillEllipse([System.Drawing.Brushes]::White, $kx, $L.Pill.Y + $m, $d, $d)

    $center = [System.Windows.Forms.TextFormatFlags]::HorizontalCenter -bor [System.Windows.Forms.TextFormatFlags]::NoPadding
    $statusColor = if ($on) { $ColOn } else { $ColSub }
    [System.Windows.Forms.TextRenderer]::DrawText($g, $L.StatusText, $FontSmall, $L.StatusRect, $statusColor, $center)

    # 集計
    $np = [System.Windows.Forms.TextFormatFlags]::NoPadding
    [System.Windows.Forms.TextRenderer]::DrawText($g, $L.Line1, $FontMain, $L.Line1Pt, $ColText, $np)
    [System.Windows.Forms.TextRenderer]::DrawText($g, $L.Line2, $FontMain, $L.Line2Pt, $ColText, $np)
})

# ドラッグで移動 / トグル部分クリックで開始・終了 / 右クリックでメニュー
$script:DragStart = $null
$script:FormStart = $null
$script:Dragged   = $false

$panel.add_MouseDown({
    param($sender, $e)
    if ($e.Button -eq [System.Windows.Forms.MouseButtons]::Left) {
        $script:DragStart = [System.Windows.Forms.Cursor]::Position
        $script:FormStart = $panel.Location
        $script:Dragged   = $false
    }
})
$panel.add_MouseMove({
    param($sender, $e)
    if ($null -ne $script:DragStart -and $e.Button -eq [System.Windows.Forms.MouseButtons]::Left) {
        $p  = [System.Windows.Forms.Cursor]::Position
        $dx = $p.X - $script:DragStart.X
        $dy = $p.Y - $script:DragStart.Y
        if (([math]::Abs($dx) + [math]::Abs($dy)) -gt (Px 4)) { $script:Dragged = $true }
        if ($script:Dragged) {
            $panel.Left = $script:FormStart.X + $dx
        }
    }
})
$panel.add_MouseUp({
    param($sender, $e)
    if ($e.Button -eq [System.Windows.Forms.MouseButtons]::Left) {
        if ($script:Dragged) {
            Invoke-Safely {
                $tb = Get-TaskbarRect
                $script:RightOffset = $tb.Right - $panel.Right
                Save-PanelLocation
            }
        } elseif ($script:L -and $script:L.HitRect.Contains($e.Location)) {
            Invoke-Safely { Do-Toggle }
        } else {
            Invoke-Safely { Open-Flyout }
        }
        $script:DragStart = $null
        $script:Dragged = $false
    } elseif ($e.Button -eq [System.Windows.Forms.MouseButtons]::Right) {
        Invoke-Safely { Update-Ui }
        $menu.Show($panel, $e.Location)
    }
})

# ---- フライアウト（トレイアイコン左クリック / パネルの集計部分クリックで開く）
if ($isLight) {
    $ColFlyBg   = [System.Drawing.Color]::FromArgb(249, 249, 249)
    $ColInputBg = [System.Drawing.Color]::White
    $ColLine    = [System.Drawing.Color]::FromArgb(225, 225, 225)
    $ColLink    = [System.Drawing.Color]::FromArgb(0, 95, 184)
} else {
    $ColFlyBg   = [System.Drawing.Color]::FromArgb(44, 44, 44)
    $ColInputBg = [System.Drawing.Color]::FromArgb(30, 30, 30)
    $ColLine    = [System.Drawing.Color]::FromArgb(70, 70, 70)
    $ColLink    = [System.Drawing.Color]::FromArgb(96, 170, 255)
}
$ColEnd = [System.Drawing.Color]::FromArgb(196, 43, 28)

$FontTitle  = New-Object System.Drawing.Font('Yu Gothic UI', 11, [System.Drawing.FontStyle]::Bold)
$FontButton = New-Object System.Drawing.Font('Yu Gothic UI', 11, [System.Drawing.FontStyle]::Bold)
$FontInput  = New-Object System.Drawing.Font('Yu Gothic UI', 10.5, [System.Drawing.FontStyle]::Regular)
$FontHint   = New-Object System.Drawing.Font('Yu Gothic UI', 8, [System.Drawing.FontStyle]::Regular)

$fly = New-Object KintaiFlyoutForm
$fly.BackColor = $ColFlyBg
$FlyW  = Px 340
$FlyM  = Px 16
$FlyIW = $FlyW - 2 * $FlyM

function New-FlyLabel([string]$text, $font, $color, [int]$x, [int]$y, [int]$w, [int]$h, [string]$align = 'MiddleLeft') {
    $l = New-Object System.Windows.Forms.Label
    $l.Text = $text
    $l.Font = $font
    $l.ForeColor = $color
    $l.BackColor = [System.Drawing.Color]::Transparent
    $l.AutoSize = $false
    $l.UseMnemonic = $false
    $l.AutoEllipsis = $true
    $l.TextAlign = [System.Drawing.ContentAlignment]::$align
    $l.SetBounds($x, $y, $w, $h)
    $fly.Controls.Add($l)
    return $l
}
function New-FlyLine([int]$y) {
    $p = New-Object System.Windows.Forms.Panel
    $p.BackColor = $ColLine
    $p.SetBounds($FlyM, $y, $FlyIW, 1)
    $fly.Controls.Add($p)
}

$fy = Px 12
[void](New-FlyLabel '勤怠トレイ' $FontTitle $ColText $FlyM $fy (Px 150) (Px 28))
$lblState = New-FlyLabel '' $FontMain $ColSub ($FlyM + (Px 150)) $fy ($FlyIW - (Px 150)) (Px 28) 'MiddleRight'
$fy += Px 38

$btnToggle = New-Object System.Windows.Forms.Button
$btnToggle.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnToggle.FlatAppearance.BorderSize = 0
$btnToggle.Font = $FontButton
$btnToggle.ForeColor = [System.Drawing.Color]::White
$btnToggle.Cursor = [System.Windows.Forms.Cursors]::Hand
$btnToggle.SetBounds($FlyM, $fy, $FlyIW, (Px 42))
$fly.Controls.Add($btnToggle)
$fy += Px 54

[void](New-FlyLabel '作業内容（一言）' $FontMain $ColSub $FlyM $fy $FlyIW (Px 20))
$fy += Px 22
$txtNote = New-Object System.Windows.Forms.TextBox
$txtNote.Font = $FontInput
$txtNote.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
$txtNote.BackColor = $ColInputBg
$txtNote.ForeColor = $ColText
$txtNote.MaxLength = 100
$txtNote.SetBounds($FlyM, $fy, $FlyIW, (Px 30))
$fly.Controls.Add($txtNote)
$fy += $txtNote.Height + (Px 4)
$lblHint = New-FlyLabel '' $FontHint $ColSub $FlyM $fy $FlyIW (Px 18) 'MiddleRight'
$fy += Px 26

New-FlyLine $fy
$fy += Px 10
$StatCapW = Px 150
[void](New-FlyLabel '今日の労働時間' $FontMain $ColSub $FlyM $fy $StatCapW (Px 24))
$valTodayH = New-FlyLabel '' $FontBold $ColText ($FlyM + $StatCapW) $fy ($FlyIW - $StatCapW) (Px 24) 'MiddleRight'
$fy += Px 26
[void](New-FlyLabel '今日の賃金' $FontMain $ColSub $FlyM $fy $StatCapW (Px 24))
$valTodayY = New-FlyLabel '' $FontBold $ColText ($FlyM + $StatCapW) $fy ($FlyIW - $StatCapW) (Px 24) 'MiddleRight'
$fy += Px 26
[void](New-FlyLabel '今月の賃金' $FontMain $ColSub $FlyM $fy $StatCapW (Px 24))
$valMonthY = New-FlyLabel '' $FontBold $ColText ($FlyM + $StatCapW) $fy ($FlyIW - $StatCapW) (Px 24) 'MiddleRight'
$fy += Px 32

New-FlyLine $fy
$fy += Px 10
[void](New-FlyLabel '今日の記録' $FontMain $ColSub $FlyM $fy $FlyIW (Px 20))
$fy += Px 22
$lblLog = New-FlyLabel '' $FontMain $ColText $FlyM $fy $FlyIW (Px 112) 'TopLeft'
$lblLog.AutoEllipsis = $false
$fy += Px 116

$lnkFile = New-Object System.Windows.Forms.LinkLabel
$lnkFile.Text = 'Excelで開く'
$lnkFile.Font = $FontHint
$lnkFile.LinkColor = $ColLink
$lnkFile.ActiveLinkColor = $ColLink
$lnkFile.BackColor = [System.Drawing.Color]::Transparent
$lnkFile.AutoSize = $true
$lnkFile.Location = New-Object System.Drawing.Point($FlyM, $fy)
$fly.Controls.Add($lnkFile)
$lnkCsv = New-Object System.Windows.Forms.LinkLabel
$lnkCsv.Text = '記録ファイル（CSV）'
$lnkCsv.Font = $FontHint
$lnkCsv.LinkColor = $ColLink
$lnkCsv.ActiveLinkColor = $ColLink
$lnkCsv.BackColor = [System.Drawing.Color]::Transparent
$lnkCsv.AutoSize = $true
$lnkCsv.Location = New-Object System.Drawing.Point(($FlyM + (Px 110)), $fy)
$fly.Controls.Add($lnkCsv)
$fy += Px 26

$fly.ClientSize = New-Object System.Drawing.Size($FlyW, $fy)

# 勤務外のときに入力した作業内容は、次の労働開始で使う
$script:PendingNote = ''
$script:FlyHiddenAt = [datetime]::MinValue

function Get-TodayLog {
    $today = (Get-Date).Date
    $tomorrow = $today.AddDays(1)
    $now = Get-Date
    $items = @($script:Records | Where-Object { $_.Start -lt $tomorrow -and ($null -eq $_.End -or $_.End -gt $today) })
    if ($items.Count -eq 0) { return 'まだ記録はありません' }
    $out = New-Object System.Collections.Generic.List[string]
    foreach ($r in ($items | Select-Object -Last 5)) {
        $endTxt = if ($null -ne $r.End) { $r.End.ToString('HH:mm') } else { '勤務中' }
        $endAt  = if ($null -ne $r.End) { $r.End } else { $now }
        $note = [string]$r.Note
        if ($note.Length -gt 14) { $note = $note.Substring(0, 14) + '…' }
        $out.Add($r.Start.ToString('HH:mm') + '〜' + $endTxt + '   ' + (Format-Duration ($endAt - $r.Start).TotalSeconds) + '   ' + $note)
    }
    return ($out -join "`n")
}

function Get-CurrentNoteText {
    if ($script:Working -and $null -ne $script:Summary.Open) { return [string]$script:Summary.Open.Note }
    return $script:PendingNote
}

function Set-NoteHint {
    if ($script:Working) { $lblHint.Text = 'Enter で保存（今の勤務に記録されます）' }
    else { $lblHint.Text = '入力しておくと、次の労働開始時に記録されます' }
}

# 入力欄の内容を、勤務中なら今の記録へ、勤務外なら次回用に保存
function Commit-Note {
    $text = ($txtNote.Text -replace '[\r\n]+', ' ').Trim()
    Load-Records
    $open = Get-OpenRecord
    if ($null -ne $open) {
        if ([string]$open.Note -ne $text) { $open.Note = $text; Save-Records }
    } else {
        $script:PendingNote = $text
    }
}

function Update-Flyout {
    $s = $script:Summary
    if ($script:Working) {
        $lblState.Text = '勤務中  ' + $s.Open.Start.ToString('HH:mm') + '〜'
        $lblState.ForeColor = $ColOn
        $btnToggle.Text = '労働終了'
        $btnToggle.BackColor = $ColEnd
    } else {
        $lblState.Text = '勤務外'
        $lblState.ForeColor = $ColSub
        $btnToggle.Text = '労働開始'
        $btnToggle.BackColor = $ColOn
    }
    $btnToggle.FlatAppearance.MouseOverBackColor = [System.Windows.Forms.ControlPaint]::Light($btnToggle.BackColor, 0.2)
    $btnToggle.FlatAppearance.MouseDownBackColor = [System.Windows.Forms.ControlPaint]::Dark($btnToggle.BackColor, 0.05)
    $valTodayH.Text = Format-Duration $s.TodaySec
    $valTodayY.Text = Format-Yen $s.TodayWage
    $valMonthY.Text = Format-Yen $s.MonthWage
    $lblLog.Text = Get-TodayLog
}

function Get-FlyoutLocation {
    $scr = [System.Windows.Forms.Screen]::PrimaryScreen
    $bottom = $scr.WorkingArea.Bottom
    $tb = Get-TaskbarRect
    # タスクバーが今見えていれば、その上に出す
    if ($tb.Top -gt $scr.Bounds.Top + $scr.Bounds.Height / 2 -and $tb.Top -lt $scr.Bounds.Bottom - (Px 10)) {
        $bottom = [math]::Min($bottom, $tb.Top)
    }
    return New-Object System.Drawing.Point(($scr.WorkingArea.Right - $fly.Width - (Px 12)), ($bottom - $fly.Height - (Px 12)))
}

function Close-Flyout {
    if (-not $fly.Visible) { return }
    Commit-Note
    $fly.Hide()
    $script:FlyHiddenAt = Get-Date
    Update-Ui
}

function Open-Flyout {
    if ($fly.Visible) { Close-Flyout; return }
    # アイコンのクリックで閉じた直後に、同じクリックで開き直さない
    if (((Get-Date) - $script:FlyHiddenAt).TotalMilliseconds -lt 400) { return }
    Update-Ui
    $txtNote.Text = Get-CurrentNoteText
    Set-NoteHint
    Update-Flyout
    $fly.Location = Get-FlyoutLocation
    $fly.ShowAndFocus()
    [void]$txtNote.Focus()
    $txtNote.SelectAll()
}

# パネルのスイッチ・フライアウトのボタン共通の開始/終了
function Do-Toggle {
    if ($fly.Visible) { Commit-Note }
    Toggle-Work
    if ($fly.Visible) {
        $txtNote.Text = Get-CurrentNoteText
        Set-NoteHint
        Update-Flyout
    }
}

$btnToggle.add_Click({ Invoke-Safely { Do-Toggle } })
$txtNote.add_KeyDown({
    param($sender, $e)
    if ($e.KeyCode -eq [System.Windows.Forms.Keys]::Enter) {
        $e.SuppressKeyPress = $true
        Invoke-Safely {
            Commit-Note
            Update-Ui
            $lblHint.Text = '保存しました'
        }
    }
})
$fly.add_KeyDown({
    param($sender, $e)
    if ($e.KeyCode -eq [System.Windows.Forms.Keys]::Escape) {
        $e.SuppressKeyPress = $true
        Invoke-Safely { Close-Flyout }
    }
})
$fly.add_Deactivate({ Invoke-Safely { Close-Flyout } })
$lnkFile.add_LinkClicked({
    Invoke-Safely {
        Close-Flyout
        Export-Excel
    }
})
$lnkCsv.add_LinkClicked({
    Invoke-Safely {
        Close-Flyout
        if (-not (Test-Path $DataFile)) { Save-Records }
        Start-Process notepad.exe -ArgumentList ('"' + $DataFile + '"')
    }
})

# ---- Excel への書き出し ----------------------------------------
# 記録（CSV）から、月ごとのシートに分けた Excel ファイルを作って開く。
# ※Excel で開いたままでもアプリが記録できるよう、記録そのものは CSV のまま。
$ExcelDir = [Environment]::GetFolderPath('MyDocuments')

function Test-FileLocked([string]$path) {
    if (-not (Test-Path $path)) { return $false }
    try {
        $fs = [System.IO.File]::Open($path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
        $fs.Close()
        return $false
    } catch { return $true }
}

# PowerShell は COM のプロパティへの代入で最初の型を覚えてしまうため、
# 文字は Value2（常に文字列）、数値は Formula（常に文字列で数値を書く）と分けて渡す。
function Set-Text($ws, [string]$addr, [string]$text) {
    $ws.Range($addr).Value2 = [string]("'" + $text)
}
function Set-Num($ws, [string]$addr, [double]$num) {
    $ws.Range($addr).Formula = [string]$num.ToString('R', $Culture)
}

function Export-Excel {
    Load-Records
    if ($script:Records.Count -eq 0) {
        [System.Windows.Forms.MessageBox]::Show('まだ記録がありません。', $AppName) | Out-Null
        return
    }
    try {
        $xl = New-Object -ComObject Excel.Application
    } catch {
        [System.Windows.Forms.MessageBox]::Show('Excel を起動できませんでした。Excel がインストールされているか確認してください。', $AppName) | Out-Null
        return
    }
    $wb = $null
    try {
        $xl.Visible = $false
        $xl.DisplayAlerts = $false
        $xl.ScreenUpdating = $false
        $wb = $xl.Workbooks.Add()
        while ($wb.Worksheets.Count -gt 1) { $wb.Worksheets.Item($wb.Worksheets.Count).Delete() }

        # 古い月から順に作る（Add は手前に挿入されるので、最新の月が左端になる）
        $groups = @($script:Records | Group-Object { $_.Start.ToString('yyyy-MM') } | Sort-Object Name)
        $isFirst = $true
        foreach ($grp in $groups) {
            if ($isFirst) { $ws = $wb.Worksheets.Item(1); $isFirst = $false }
            else { $ws = $wb.Worksheets.Add() }

            $ym = [datetime]::ParseExact($grp.Name, 'yyyy-MM', $Culture)
            $title = '{0}年{1}月' -f $ym.Year, $ym.Month
            $ws.Name = [string]$title
            $rows = @($grp.Group | Sort-Object Start)
            $n  = $rows.Count
            $r0 = 6
            $r1 = 5 + $n

            Set-Text $ws 'A1' ([string]($title + ' 勤怠記録'))
            $ws.Range('A1').Font.Bold = $true
            $ws.Range('A1').Font.Size = [double]14
            Set-Text $ws 'A2' '時給（円）'
            Set-Num $ws 'B2' ([double]$HourlyWage)
            $ws.Range('B2').NumberFormat = '#,##0'
            Set-Text $ws 'A3' '合計労働時間'
            $ws.Range('B3').Formula = [string]("=SUM(D" + $r0 + ":D" + $r1 + ")")
            $ws.Range('B3').NumberFormat = '0.00"時間"'
            Set-Text $ws 'A4' '合計賃金'
            $ws.Range('B4').Formula = [string]("=ROUNDDOWN(SUM(E" + $r0 + ":E" + $r1 + "),0)")
            $ws.Range('B4').NumberFormat = '#,##0"円"'
            $ws.Range('A2:B4').Font.Bold = $true

            $names = @('日付', '開始', '終了', '労働時間（h）', '賃金（円）', '作業内容')
            $cols  = @('A', 'B', 'C', 'D', 'E', 'F')
            for ($i = 0; $i -lt 6; $i++) { Set-Text $ws ($cols[$i] + '5') ([string]$names[$i]) }
            $ws.Range('A5:F5').Font.Bold = $true
            $ws.Range('A5:F5').Interior.Color = [double](218 * 65536 + 239 * 256 + 226)

            for ($i = 0; $i -lt $n; $i++) {
                $r = $rows[$i]
                $row = [string]($r0 + $i)
                Set-Num $ws ('A' + $row) ([double]$r.Start.Date.ToOADate())
                Set-Num $ws ('B' + $row) ([double]$r.Start.ToOADate())
                if ($null -ne $r.End) { Set-Num $ws ('C' + $row) ([double]$r.End.ToOADate()) }
                $note = [string]$r.Note
                if ($null -eq $r.End) { $note = '（勤務中）' + $note }
                if ($note -ne '') {
                    Set-Text $ws ('F' + $row) $note
                }
                # 労働時間と賃金は数式（勤務中の行は現在時刻まで）
                $ws.Range('D' + $row).Formula = [string]('=IF(C' + $row + '="",NOW()-B' + $row + ',C' + $row + '-B' + $row + ')*24')
                $ws.Range('E' + $row).Formula = [string]('=D' + $row + '*$B$2')
            }

                        $ws.Range('A' + $r0 + ':A' + $r1).NumberFormat = 'yyyy/mm/dd(aaa)'
            $ws.Range('B' + $r0 + ':C' + $r1).NumberFormat = 'hh:mm'
            $ws.Range('D' + $r0 + ':D' + $r1).NumberFormat = '0.00'
            $ws.Range('E' + $r0 + ':E' + $r1).NumberFormat = '#,##0'
            $ws.Range('A5:F' + $r1).Borders.LineStyle = [double]1
            [void]$ws.Range('A5:F' + $r1).AutoFilter()
            $ws.Range('A:A').ColumnWidth = [double]18
            $ws.Range('B:C').ColumnWidth = [double]9
            $ws.Range('D:E').ColumnWidth = [double]14
            $ws.Range('F:F').ColumnWidth = [double]40
        }
        [void]$wb.Worksheets.Item(1).Activate()

        $path = Join-Path $ExcelDir '勤怠記録.xlsx'
        if (Test-FileLocked $path) {
            # 前回のファイルを Excel で開いたままなら、別名で保存する
            $path = Join-Path $ExcelDir ('勤怠記録_' + (Get-Date).ToString('yyyyMMdd_HHmmss') + '.xlsx')
        }
        [void]$wb.SaveAs([string]$path, [int]51)   # 51 = .xlsx
        $xl.ScreenUpdating = $true
        $xl.DisplayAlerts = $true
        $xl.Visible = $true
        $xl.UserControl = $true
    } catch {
        $msg = $_.Exception.Message + "`n（" + $_.InvocationInfo.ScriptLineNumber + ' 行目: ' + $_.InvocationInfo.Line.Trim() + '）'
        try { if ($null -ne $wb) { $wb.Close($false) }; $xl.Quit() } catch { }
        [System.Windows.Forms.MessageBox]::Show("Excel への書き出しに失敗しました:`n" + $msg, $AppName) | Out-Null
    } finally {
        foreach ($o in @($ws, $wb, $xl)) {
            if ($null -ne $o) { try { [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($o) } catch { } }
        }
        [System.GC]::Collect()
    }
}

# ---- 画面更新 ------------------------------------------------
function Update-Ui {
    Load-Records
    $s = Get-Summary
    $script:Summary = $s
    $script:Working = $null -ne $s.Open

    $miStart.Enabled = -not $script:Working
    $miEnd.Enabled   = $script:Working
    $miToday.Text    = '今日の労働時間: ' + (Format-Duration $s.TodaySec)
    $miTodayPay.Text = '今日の賃金: '     + (Format-Yen $s.TodayWage)
    $miMonthPay.Text = '今月の賃金: '     + (Format-Yen $s.MonthWage)

    if ($script:Working) {
        $notify.Icon = $IconWorking
        $head = '勤務中 (' + $s.Open.Start.ToString('HH:mm') + '〜)'
    } else {
        $notify.Icon = $IconIdle
        $head = '勤務外'
    }
    $tip = $head + "`n今日 " + (Format-Duration $s.TodaySec) + ' / ' + (Format-Yen $s.TodayWage) +
           "`n今月 " + (Format-Yen $s.MonthWage)
    if ($tip.Length -gt 63) { $tip = $tip.Substring(0, 63) }
    $notify.Text = $tip

    $noteTxt = ''
    if ($script:Working -and [string]$s.Open.Note -ne '') { $noteTxt = '「' + $s.Open.Note + '」 ' }
    $panelTip.SetToolTip($panel, $head + ' ' + $noteTxt + "`nスイッチで開始/終了、集計部分のクリックで作業内容の入力、ドラッグで移動")

    Update-PanelLayout
    $panel.Invalidate()
    if ($fly.Visible) { Update-Flyout }
}

# ---- 操作 ----------------------------------------------------
function Start-Work {
    Load-Records
    if ($null -ne (Get-OpenRecord)) { Update-Ui; return }
    $now = Get-NowSec
    $note = $script:PendingNote
    $script:PendingNote = ''
    [void]$script:Records.Add([pscustomobject]@{ Start = $now; End = $null; Note = $note })
    Save-Records
    Update-Ui
    $msg = $now.ToString('HH:mm') + ' に勤務を開始しました。'
    if ($note -ne '') { $msg += "`n作業内容: " + $note }
    Show-Balloon '労働開始' $msg
}

function End-Work {
    Load-Records
    $open = Get-OpenRecord
    if ($null -eq $open) { Update-Ui; return }
    $open.End = Get-NowSec
    Save-Records
    Update-Ui
    $sec = ($open.End - $open.Start).TotalSeconds
    $s = $script:Summary
    $msg = "今回: " + (Format-Duration $sec) + ' / ' + (Format-Yen (Get-Wage $sec)) +
           "`n今日の合計: " + (Format-Duration $s.TodaySec) + ' / ' + (Format-Yen $s.TodayWage)
    if ([string]$open.Note -ne '') { $msg = '「' + $open.Note + "」`n" + $msg }
    Show-Balloon '労働終了' $msg
}

function Toggle-Work {
    Load-Records
    if ($null -ne (Get-OpenRecord)) { End-Work } else { Start-Work }
}

$miFly.add_Click({ Invoke-Safely { Open-Flyout } })
$miExcel.add_Click({ Invoke-Safely { Export-Excel } })
$miStart.add_Click({ Invoke-Safely { Do-Toggle } })
$miEnd.add_Click({ Invoke-Safely { Do-Toggle } })

$miShowPnl.add_Click({
    $miShowPnl.Checked = -not $miShowPnl.Checked
    $script:PanelWanted = $miShowPnl.Checked
    Sync-Panel
})

$miResetPos.add_Click({
    Invoke-Safely {
        $script:RightOffset = $script:DefaultRightOffset
        if (Test-Path $PanelFile) { Remove-Item $PanelFile }
        Sync-Panel
    }
})

$miOpenFile.add_Click({
    Invoke-Safely {
        if (-not (Test-Path $DataFile)) { Save-Records }
        Start-Process notepad.exe -ArgumentList ('"' + $DataFile + '"')
    }
})

$miExit.add_Click({
    if ($fly.Visible) { try { Commit-Note } catch { } ; $fly.Hide() }
    $script:PanelWanted = $false
    $notify.Visible = $false
    $panel.Hide()
    [System.Windows.Forms.Application]::Exit()
})

$menu.add_Opening({ Invoke-Safely { Update-Ui } })

# 通知領域アイコン: 左クリックでフライアウト、右クリックでメニュー
$notify.add_MouseUp({
    param($sender, $e)
    if ($e.Button -eq [System.Windows.Forms.MouseButtons]::Left) {
        Invoke-Safely { Open-Flyout }
    }
})

# ---- タイマー ------------------------------------------------
# 100ミリ秒ごと: タスクバーに追従 / 15秒ごと: 集計を更新
$script:TickCount = 0
$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 100
$timer.add_Tick({
    try {
        Sync-Panel
        $script:TickCount++
        if ($script:TickCount -ge 150) { $script:TickCount = 0; Update-Ui }
    } catch { }
})

# ---- 起動 ----------------------------------------------------
Load-PanelLocation
Update-Ui
$panel.Location = Get-PanelTarget
Sync-Panel
$notify.Visible = $true
$timer.Start()
[System.Windows.Forms.Application]::Run()

# ---- 後片付け ------------------------------------------------
$timer.Stop()
$notify.Dispose()
$panel.Dispose()
$script:Mutex.ReleaseMutex()
