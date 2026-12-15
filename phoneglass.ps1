<#
  phoneglass.ps1  —  把「手机投屏」变成 VSCode 的半透明动态背景
  ---------------------------------------------------------------------------
  三层结构（自下而上）：
      桌面  →  [黑色衬底]  →  [scrcpy 投屏窗口]  →  [VSCode（整体半透明）]

    * 黑色衬底：盖住桌面壁纸/图标，VSCode 透出来的只有"黑玻璃 + 手机画面"，不花。
    * scrcpy：无边框、居中竖条、禁止激活（点不到、抢不到焦点），
      紧贴在衬底上面、VSCode 下面。
    * VSCode：WS_EX_LAYERED + SetLayeredWindowAttributes(alpha)，与下层合成。

  用法：
    phoneglass.cmd                            默认：居中竖条，alpha 200
    phoneglass.cmd -Layout Right              贴右侧竖条
    phoneglass.cmd -Layout Center -PhoneScale 0.8   居中且矮一点
    phoneglass.cmd -Alpha 210 -Layout Full    铺满 + 更透
    phoneglass.cmd -Restore                   还原（撤销透明、关掉衬底）

  横屏：手机转成横屏后，投屏窗口会自动变成「中间靠下」的横条
    phoneglass.cmd -LandscapeScale 0.55    横条更窄（占 VSCode 宽度的比例）
    phoneglass.cmd -LandscapeAnchor 0.5    横条竖直居中（0=贴顶 1=贴底）
    phoneglass.cmd -PhoneOffsetY -40       整体上移 40px

  热键：
    Ctrl+Alt+↑ / ↓   透明度 ±10
    Ctrl+Alt+0       透明 / 不透明 切换
    Ctrl+Alt+T       手机提到最前 / 沉回底层
    Ctrl+Alt+P       触控穿透开 / 关
    Ctrl+Alt+Q       退出并还原
#>
param(
    [int]$Alpha = 200,                 # VSCode 不透明度 0-255，越小越透。200≈78%
    [string]$FgProcess = 'Code',       # 前景（被透明的）进程名，不带 .exe
    [string]$BgProcess = 'scrcpy',     # 背景（手机投屏）进程名
    [ValidateSet('Right', 'Center', 'Left', 'Full')]
    [string]$Layout = 'Center',        # Center=居中竖条  Right/Left=贴边  Full=铺满
    [double]$PhoneAspect = 0.46,       # 竖屏初始宽/高（运行中以投屏窗口实际比例为准）
    [double]$PhoneScale = 1.0,         # 竖屏：竖条高度占 VSCode 高度的比例
    [double]$LandscapeScale = 0.62,    # 横屏：宽度占 VSCode 宽度的比例
    [double]$LandscapeAnchor = 0.62,   # 横屏：竖直位置 0=贴顶 0.5=居中 1=贴底，默认偏下
    [double]$PhoneOffsetX = 0,         # 水平微调（像素，正=右移）
    [double]$PhoneOffsetY = 0,         # 竖直微调（像素，正=下移）
    [switch]$NoMatte,                  # 不加黑色衬底（桌面会一起透出来）
    [switch]$NoTouch,                  # 关闭「鼠标穿透操作手机」的触控层
    [switch]$Restore,                  # 只做还原
    [int]$Interval = 150,              # 轮询间隔（毫秒）
    [string]$AdbPath = '',            # adb.exe 路径，留空自动在 scrcpy 目录里找
    [switch]$NoAdb,                   # 不靠 adb 探测转屏，只看窗口比例变化
    [switch]$NoHotkeys,
    [switch]$Quiet
)

$ErrorActionPreference = 'Stop'
$script:LogFile = Join-Path $PSScriptRoot 'phoneglass.log'
$script:PidFile = Join-Path $PSScriptRoot 'phoneglass.pid'

function Write-Log([string]$msg) {
    if ($Quiet) { return }
    try {
        Add-Content -LiteralPath $script:LogFile -Value ("{0:HH:mm:ss}  {1}" -f (Get-Date), $msg) -Encoding UTF8
    } catch { }
}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -TypeDefinition @'
using System;
using System.Text;
using System.Runtime.InteropServices;
using System.Windows.Forms;

public static class PG {
    public delegate bool EnumProc(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr l);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll")] public static extern IntPtr GetWindowLongPtr(IntPtr h, int i);
    [DllImport("user32.dll")] public static extern IntPtr SetWindowLongPtr(IntPtr h, int i, IntPtr v);
    [DllImport("user32.dll")] public static extern bool SetLayeredWindowAttributes(IntPtr h, uint k, byte a, uint f);
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int cmd);
    [DllImport("user32.dll", SetLastError = true)] public static extern bool RegisterHotKey(IntPtr h, int id, uint mods, uint vk);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern IntPtr GetAncestor(IntPtr h, uint flags);
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint msg, IntPtr w, IntPtr l);
    public const uint GA_ROOT = 2;
    public const uint WM_MOUSEMOVE   = 0x0200;
    public const uint WM_LBUTTONDOWN = 0x0201;
    public const uint WM_LBUTTONUP   = 0x0202;
    public const uint WM_MOUSEWHEEL  = 0x020A;
    public static readonly IntPtr HWND_TOP = IntPtr.Zero;

    public const int GWL_EXSTYLE      = -20;
    public const int WS_EX_LAYERED    = 0x00080000;
    public const int WS_EX_NOACTIVATE = 0x08000000;
    public const int WS_EX_TOOLWINDOW = 0x00000080;
    public const uint LWA_ALPHA       = 0x2;
    public const uint SWP_NOSIZE      = 0x0001;
    public const uint SWP_NOMOVE      = 0x0002;
    public const uint SWP_NOACTIVATE  = 0x0010;
    public const uint SWP_SHOWWINDOW  = 0x0040;
    public static readonly IntPtr HWND_BOTTOM = new IntPtr(1);
    public static readonly IntPtr HWND_TOPMOST = new IntPtr(-1);

    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }

    public static string Title(IntPtr h) { var s = new StringBuilder(512); GetWindowText(h, s, 512); return s.ToString(); }
    public static int PidOf(IntPtr h) { uint p; GetWindowThreadProcessId(h, out p); return (int)p; }

    public static bool RectOf(IntPtr h, out RECT r) { return GetWindowRect(h, out r); }

    public static void AddExStyle(IntPtr h, int bits) {
        long s = GetWindowLongPtr(h, GWL_EXSTYLE).ToInt64();
        long b = (long)(uint)bits;
        SetWindowLongPtr(h, GWL_EXSTYLE, new IntPtr(s | b));
    }
    public static void DelExStyle(IntPtr h, int bits) {
        long s = GetWindowLongPtr(h, GWL_EXSTYLE).ToInt64();
        long b = (long)(uint)bits;
        SetWindowLongPtr(h, GWL_EXSTYLE, new IntPtr(s & ~b));
    }
    public static bool HasExStyle(IntPtr h, int bits) {
        return (GetWindowLongPtr(h, GWL_EXSTYLE).ToInt64() & (long)bits) != 0;
    }
}

public class HotkeyForm : Form {
    public static int Last = 0;
    protected override void WndProc(ref Message m) {
        if (m.Msg == 0x0312) { Last = m.WParam.ToInt32(); }
        base.WndProc(ref m);
    }
}
'@ -ReferencedAssemblies System.Windows.Forms, System.Drawing

# ------------------------------------------------------------ window 枚举 ---
function Get-VisibleWindows {
    $script:winCache = New-Object System.Collections.ArrayList
    $cb = [PG+EnumProc]{
        param($h, $l)
        if ([PG]::IsWindowVisible($h)) {
            $r = New-Object PG+RECT
            if ([PG]::RectOf($h, [ref]$r)) {
                $w = $r.R - $r.L; $ht = $r.B - $r.T
                if ($w -gt 100 -and $ht -gt 60) {
                    [void]$script:winCache.Add([pscustomobject]@{
                        H = $h; Pid = [PG]::PidOf($h); Title = [PG]::Title($h)
                        L = $r.L; T = $r.T; W = $w; Ht = $ht
                    })
                }
            }
        }
        return $true
    }
    [void][PG]::EnumWindows($cb, [IntPtr]::Zero)
    return $script:winCache
}

function Get-WinInfo([IntPtr]$h) {
    $r = New-Object PG+RECT
    if (-not [PG]::RectOf($h, [ref]$r)) { return $null }
    $w = $r.R - $r.L; $ht = $r.B - $r.T
    return [pscustomobject]@{
        H = $h; Pid = [PG]::PidOf($h); Title = [PG]::Title($h)
        L = $r.L; T = $r.T; W = $w; Ht = $ht
    }
}

# 多开 VSCode 时不能只挑「面积最大的窗口」：两个窗口一样大时排序不稳定，
# 会随机挑到被压在后面的那个，于是变透明的是后面那个，前面这个看起来毫无反应。
# 优先级：前台窗口自己 → 上次选中的窗口 → z 序最靠上的窗口。
function Get-TargetWindowOf([string]$name, [IntPtr]$prefer) {
    $fgRoot = [PG]::GetAncestor([PG]::GetForegroundWindow(), [PG]::GA_ROOT)
    if ($fgRoot -ne [IntPtr]::Zero) {
        $p = Get-Process -Id ([PG]::PidOf($fgRoot)) -ErrorAction SilentlyContinue
        if ($p -and $p.ProcessName -eq $name) {
            $wi = Get-WinInfo $fgRoot
            if ($wi -and $wi.W -gt 100 -and $wi.Ht -gt 60) { return $wi }
        }
    }
    if ($prefer -ne [IntPtr]::Zero -and [PG]::IsWindow($prefer) -and [PG]::IsWindowVisible($prefer)) {
        $p = Get-Process -Id ([PG]::PidOf($prefer)) -ErrorAction SilentlyContinue
        if ($p -and $p.ProcessName -eq $name) {
            $wi = Get-WinInfo $prefer
            if ($wi -and $wi.W -gt 100 -and $wi.Ht -gt 60) { return $wi }
        }
    }
    $ids = @(Get-Process -Name $name -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Id)
    if ($ids.Count -eq 0) { return $null }
    $cand = @(Get-VisibleWindows | Where-Object { $ids -contains $_.Pid })
    if ($cand.Count -eq 0) { return $null }
    return $cand[0]        # EnumWindows 的顺序就是 z 序 top -> bottom
}

function Get-AllWindowsOf([string]$name) {
    $ids = @(Get-Process -Name $name -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Id)
    if ($ids.Count -eq 0) { return @() }
    return @(Get-VisibleWindows | Where-Object { $ids -contains $_.Pid })
}

# 背景窗口（scrcpy）用：进程下 z 序最靠上、尺寸正常的那个
function Get-MainWindowOf([string]$name) {
    $cand = @(Get-AllWindowsOf $name)
    if ($cand.Count -eq 0) { return $null }
    return $cand[0]
}

# -------------------------------------------------------------- 属性操作 ---
function Set-Alpha([IntPtr]$h, [int]$a) {
    if ($a -gt 255) { $a = 255 }
    if ($a -lt 0)   { $a = 0 }
    if (-not [PG]::HasExStyle($h, [PG]::WS_EX_LAYERED)) {
        [PG]::AddExStyle($h, [PG]::WS_EX_LAYERED)
    }
    [void][PG]::SetLayeredWindowAttributes($h, 0, [byte]$a, [PG]::LWA_ALPHA)
}

function Clear-Alpha([IntPtr]$h) {
    if ([PG]::HasExStyle($h, [PG]::WS_EX_LAYERED)) {
        [void][PG]::SetLayeredWindowAttributes($h, 0, 255, [PG]::LWA_ALPHA)
        [PG]::DelExStyle($h, [PG]::WS_EX_LAYERED)
    }
}

function Get-BgRect($fg) {
    $scr = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    if ($Layout -eq 'Full') {
        $x = [Math]::Max($fg.L, $scr.Left)
        $y = [Math]::Max($fg.T, $scr.Top)
        $w = [Math]::Min($fg.W, $scr.Width)
        $h = [Math]::Min($fg.Ht, $scr.Height)
        return @($x, $y, $w, $h)
    }
    # 竖屏：高度主导（可缩放），宽度按手机比例算
    # 横屏：宽度主导，高度由手机比例反推，竖直位置偏下
    $vw = [Math]::Min($fg.W, $scr.Width)
    $vh = [Math]::Min($fg.Ht, $scr.Height)
    $aspect = $script:DeviceAspect
    if ($aspect -le 0) { $aspect = 0.46 }
    if ($aspect -ge 1.05) {
        $w = [int]($vw * $LandscapeScale)
        if ($w -lt 240) { $w = $vw }
        $h = [int]($w / $aspect)
        if ($h -gt $vh) { $h = $vh; $w = [int]($h * $aspect) }
        if ($h -lt 60) { $h = 60; $w = [int]($h * $aspect) }
        $y = $fg.T + [int](($fg.Ht - $h) * $LandscapeAnchor)
    } else {
        $h = [int]($vh * $PhoneScale)
        if ($h -lt 120) { $h = $vh }
        $w = [Math]::Max(80, [int]($h * $aspect))
        $y = $fg.T + [int](($fg.Ht - $h) / 2)
    }
    switch ($Layout) {
        'Left'   { $x = $fg.L }
        'Center' { $x = $fg.L + [int](($fg.W - $w) / 2) }
        default  { $x = $fg.L + $fg.W - $w }
    }
    $x = $x + [int]$PhoneOffsetX
    $y = $y + [int]$PhoneOffsetY
    $maxX = $fg.L + $fg.W - $w
    $maxY = $fg.T + $fg.Ht - $h
    if ($x -lt $fg.L) { $x = $fg.L }
    if ($x -gt $maxX) { $x = $maxX }
    if ($y -lt $fg.T) { $y = $fg.T }
    if ($y -gt $maxY) { $y = $maxY }
    return @($x, $y, $w, $h)
}

# ------------------------------------------------------------------ 转屏探测 --
# 手机转屏时 scrcpy 会把窗口改成新比例，但守护进程会把它摆成固定形状，
# 所以主要靠 adb 读当前显示尺寸来判断横竖屏；读不到就退回「看窗口比例变化」。
function Resolve-Adb {
    if ($AdbPath -and (Test-Path -LiteralPath $AdbPath)) { return $AdbPath }
    $pkg = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages'
    if (Test-Path -LiteralPath $pkg) {
        $f = Get-ChildItem -LiteralPath $pkg -Recurse -Filter 'adb.exe' -ErrorAction SilentlyContinue |
             Select-Object -First 1 -ExpandProperty FullName
        if ($f) { return $f }
    }
    $c = Get-Command 'adb.exe' -ErrorAction SilentlyContinue
    if ($c) { return $c.Source }
    return $null
}

function Get-DeviceAspect([string]$adb) {
    if (-not $adb) { return 0 }
    try {
        $out = & $adb shell dumpsys window displays 2>$null
        $m = ($out | Select-String -Pattern 'cur=(\d+)x(\d+)' | Select-Object -First 1)
        if ($m) {
            $w = [int]$m.Matches[0].Groups[1].Value
            $h = [int]$m.Matches[0].Groups[2].Value
            if ($w -gt 0 -and $h -gt 0) { return ($w / $h) }
        }
    } catch { }
    return 0
}

function Update-Aspect([double]$a, [string]$why) {
    if ($a -le 0 -or $script:DeviceAspect -le 0) { return $false }
    if ([Math]::Abs($a - $script:DeviceAspect) / $script:DeviceAspect -le 0.06) { return $false }
    $old = $script:DeviceAspect
    $script:DeviceAspect = $a
    Write-Log ("aspect {0:N2} -> {1:N2}  {2} ({3})" -f $old, $a, $(if ($a -ge 1.05) { '横屏' } else { '竖屏' }), $why)
    return $true
}
# 请旧实例退出：发一次本程序的退出热键 Ctrl+Alt+Q。
# 这条路径的好处是不受权限限制——键盘热键由系统投递，即使旧实例是管理员权限，
# 普通权限的我们发的按键也能触发它（Stop-Process / PostMessage 反而会被 UIPI 拦）。
function Send-QuitHotkey {
    try {
        if (-not ('PGSendKey' -as [type])) {
            Add-Type -TypeDefinition @'
using System;using System.Runtime.InteropServices;
public static class PGSendKey {
  [DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte sc, uint f, IntPtr e);
}
'@
        }
        [PGSendKey]::keybd_event(0x11, 0, 0, [IntPtr]::Zero)     # Ctrl
        [PGSendKey]::keybd_event(0x12, 0, 0, [IntPtr]::Zero)     # Alt
        [PGSendKey]::keybd_event(0x51, 0, 0, [IntPtr]::Zero)     # Q
        Start-Sleep -Milliseconds 60
        [PGSendKey]::keybd_event(0x51, 0, 2, [IntPtr]::Zero)
        [PGSendKey]::keybd_event(0x12, 0, 2, [IntPtr]::Zero)
        [PGSendKey]::keybd_event(0x11, 0, 2, [IntPtr]::Zero)
    } catch { }
}

# -------------------------------------------------------------- 停止旧实例 --
function Stop-Previous {
    try {
        if (Test-Path $script:PidFile) {
            $old = (Get-Content -LiteralPath $script:PidFile -ErrorAction SilentlyContinue | Select-Object -First 1)
            if ($old) {
                $p = Get-Process -Id ([int]$old) -ErrorAction SilentlyContinue
                if ($p -and $p.ProcessName -like 'powershell*') {
                    Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
                    Start-Sleep -Milliseconds 300
                    if (Get-Process -Id $p.Id -ErrorAction SilentlyContinue) {
                        # 大概率是管理员权限的旧实例，普通权限杀不掉 → 用热键请它自己退
                        Write-Log "pid $($p.Id) 杀不掉（权限不足），改用退出热键"
                        Send-QuitHotkey
                        Start-Sleep -Milliseconds 800
                    }
                }
            }
            Remove-Item -LiteralPath $script:PidFile -ErrorAction SilentlyContinue
        }
    } catch { }
}

# ------------------------------------------------------------------ 还原 ---
function Restore-All {
    Stop-Previous
    Start-Sleep -Milliseconds 250
    $n = 0
    foreach ($w in @(Get-AllWindowsOf $FgProcess)) { Clear-Alpha $w.H; $n++ }
    Write-Log "restored $n window(s)"
    Write-Host '已还原：VSCode 恢复不透明。'
}

if ($Restore) { Restore-All; exit 0 }

# 单实例
# 注意：老实例如果是「以管理员身份」启动的，普通权限既 Stop-Process 不掉、
# 也收不到我们发的消息（UIPI），只能靠系统热键让它自己退。所以这里先抢锁，
# 抢不到就发一次 Ctrl+Alt+Q（本程序的退出热键）请它优雅退出，再抢第二次。
$mutex = New-Object System.Threading.Mutex($false, 'Local\PhoneGlass_Daemon')
$got = $mutex.WaitOne(0)

if (-not $got) {
    Write-Log 'another instance is running; asking it to quit'
    Write-Host '检测到已有实例，正在请它退出……'
    Send-QuitHotkey
    for ($i = 0; $i -lt 25 -and -not $got; $i++) {
        Start-Sleep -Milliseconds 100
        $got = $mutex.WaitOne(0)
    }
}

if (-not $got) {
    $old = ''
    if (Test-Path -LiteralPath $script:PidFile) {
        $old = (Get-Content -LiteralPath $script:PidFile -ErrorAction SilentlyContinue | Select-Object -First 1)
    }
    Write-Host ''
    Write-Host '另一个 phoneglass 还在运行，而且没响应退出请求。'
    if ($old) { Write-Host ("  旧实例 PID：{0}" -f $old) }
    Write-Host ''
    Write-Host '最常见的原因：上一次是用「管理员身份」打开的黑色窗口，'
    Write-Host '普通权限既杀不掉它、也没法让它退出。'
    Write-Host '解决办法二选一：'
    Write-Host '  1) 关掉那个标题带「管理员:」的黑色 cmd 窗口（在任务栏里找一下）；'
    Write-Host '  2) 用管理员身份运行 stop-phoneglass.cmd。'
    Write-Host ''
    Write-Host '然后重新双击 phoneglass.cmd 即可。'
    Write-Host ''
    Write-Host '按任意键关闭本窗口……'
    try { [void]$Host.UI.RawUI.ReadKey('NoEcho,IncludeKeyDown') } catch { Start-Sleep -Seconds 15 }
    exit 1
}
Stop-Previous

$PID | Set-Content -LiteralPath $script:PidFile -Encoding ASCII
Write-Log "start alpha=$Alpha fg=$FgProcess bg=$BgProcess layout=$Layout matte=$(-not $NoMatte)"

# ------------------------------------------------- 衬底窗口 + 热键宿主窗口 ---
$form = New-Object HotkeyForm
$form.ShowInTaskbar = $false
$form.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::None
$form.StartPosition = [System.Windows.Forms.FormStartPosition]::Manual
$form.Text = 'PhoneGlass'
$form.BackColor = [System.Drawing.Color]::Black
if (-not $NoMatte) {
    $form.Opacity = 1
} else {
    $form.Width = 1; $form.Height = 1
    $form.Opacity = 0
    $form.Location = New-Object System.Drawing.Point(-4000, -4000)
}
$mh = $form.Handle                  # 只创建 HWND，不激活；真正显示用 SW_SHOWNOACTIVATE
[PG]::AddExStyle($mh, [PG]::WS_EX_TOOLWINDOW)   # 不出现在 Alt-Tab
[void][PG]::SetWindowPos($mh, [PG]::HWND_BOTTOM, 0, 0, 0, 0,
    ([PG]::SWP_NOMOVE -bor [PG]::SWP_NOSIZE -bor [PG]::SWP_NOACTIVATE))
if (-not $NoMatte) { [void][PG]::ShowWindow($mh, 4) }   # SW_SHOWNOACTIVATE

# ---------------------------------------- 触控层：隔着 VSCode 点/滑手机 ---
# Windows 没有「窗口局部点击穿透」，所以反过来做：在手机竖条的位置压一块
# 近乎全透明的挡板窗口（alpha=3/255，肉眼看不出来），鼠标事件被它接住后
# 换算成投屏窗口客户区坐标，用 PostMessage 直接喂给 scrcpy。
# 效果就是：鼠标落在手机区域 → 手机响应；落在别处 → 还是 VSCode。
$script:TouchTarget = [IntPtr]::Zero
$script:TouchOn     = (-not $NoTouch)
$script:Pressed     = $false

$shield = New-Object System.Windows.Forms.Form
$shield.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::None
$shield.ShowInTaskbar   = $false
$shield.StartPosition   = [System.Windows.Forms.FormStartPosition]::Manual
$shield.Text            = 'PhoneGlassTouch'
$shield.BackColor       = [System.Drawing.Color]::Black
$shield.Opacity         = 0.01
$sh = $shield.Handle
[PG]::AddExStyle($sh, [PG]::WS_EX_TOOLWINDOW)
[PG]::AddExStyle($sh, [PG]::WS_EX_NOACTIVATE)
if (-not [PG]::HasExStyle($sh, [PG]::WS_EX_LAYERED)) { [PG]::AddExStyle($sh, [PG]::WS_EX_LAYERED) }
[void][PG]::SetLayeredWindowAttributes($sh, 0, 3, [PG]::LWA_ALPHA)

function Send-Touch([uint32]$msg, [int]$x, [int]$y, [int]$buttons) {
    if ($script:TouchTarget -eq [IntPtr]::Zero) { return }
    if ($x -lt 0) { $x = 0 }; if ($y -lt 0) { $y = 0 }
    $lp = [IntPtr](((($y -band 0xFFFF) -shl 16) -bor ($x -band 0xFFFF)))
    [void][PG]::PostMessage($script:TouchTarget, $msg, [IntPtr]$buttons, $lp)
}

$shield.Add_MouseDown({
    param($s, $e)
    if ($e.Button -ne [System.Windows.Forms.MouseButtons]::Left) { return }
    if ($script:TouchTarget -eq [IntPtr]::Zero) { Write-Log 'touch down but no target'; return }
    $script:Pressed = ($e.Button -eq [System.Windows.Forms.MouseButtons]::Left)
    Send-Touch ([PG]::WM_MOUSEMOVE)   $e.X $e.Y 0
    Send-Touch ([PG]::WM_LBUTTONDOWN) $e.X $e.Y 1
})
$shield.Add_MouseMove({
    param($s, $e)
    if (-not $script:Pressed) { return }
    Send-Touch ([PG]::WM_MOUSEMOVE) $e.X $e.Y 1
})
$shield.Add_MouseUp({
    param($s, $e)
    if ($e.Button -ne [System.Windows.Forms.MouseButtons]::Left) { return }
    Send-Touch ([PG]::WM_LBUTTONUP) $e.X $e.Y 0
    $script:Pressed = $false
})
$shield.Add_MouseWheel({
    param($s, $e)
    if ($script:TouchTarget -eq [IntPtr]::Zero) { return }
    $sp = $s.PointToScreen($e.Location)
    $lp = [IntPtr](((($sp.Y -band 0xFFFF) -shl 16) -bor ($sp.X -band 0xFFFF)))
    $wp = [IntPtr]([int]($e.Delta) -shl 16)
    [void][PG]::PostMessage($script:TouchTarget, [PG]::WM_MOUSEWHEEL, $wp, $lp)
})

$lastTouchKey = ''
$touchShown   = $false

$script:ModAlt = 0x1; $script:ModCtrl = 0x2; $script:ModShift = 0x4
$script:VK_UP = 0x26; $script:VK_DOWN = 0x28; $script:VK_0 = 0x30; $script:VK_Q = 0x51
$script:VK_T = 0x54; $script:VK_P = 0x50
if (-not $NoHotkeys) {
    try {
        # 主键位 + 备用键位。备用键位是为了躲开「键盘钩子把 Ctrl+Alt+↑/↓ 吃掉」的程序
        # （最常见的是 Intel 显卡的屏幕旋转热键——它能成功注册却收不到 WM_HOTKEY）。
        # 每个都单独查返回值，注册失败的写进日志，不再假装成功。
        $hotkeyDefs = @(
            @{ Id = 1; Name = 'Ctrl+Alt+UP';        Mods = ($script:ModCtrl -bor $script:ModAlt);                Vk = $script:VK_UP },
            @{ Id = 2; Name = 'Ctrl+Alt+DOWN';      Mods = ($script:ModCtrl -bor $script:ModAlt);                Vk = $script:VK_DOWN },
            @{ Id = 3; Name = 'Ctrl+Alt+0';         Mods = ($script:ModCtrl -bor $script:ModAlt);                Vk = $script:VK_0 },
            @{ Id = 4; Name = 'Ctrl+Alt+Q';         Mods = ($script:ModCtrl -bor $script:ModAlt);                Vk = $script:VK_Q },
            @{ Id = 5; Name = 'Ctrl+Alt+T';         Mods = ($script:ModCtrl -bor $script:ModAlt);                Vk = $script:VK_T },
            @{ Id = 6; Name = 'Ctrl+Alt+P';         Mods = ($script:ModCtrl -bor $script:ModAlt);                Vk = $script:VK_P },
            @{ Id = 7; Name = 'Ctrl+Alt+Shift+UP';  Mods = ($script:ModCtrl -bor $script:ModAlt -bor $script:ModShift); Vk = $script:VK_UP },
            @{ Id = 8; Name = 'Ctrl+Alt+Shift+DOWN';Mods = ($script:ModCtrl -bor $script:ModAlt -bor $script:ModShift); Vk = $script:VK_DOWN },
            @{ Id = 9; Name = 'Ctrl+Alt+Shift+T';   Mods = ($script:ModCtrl -bor $script:ModAlt -bor $script:ModShift); Vk = $script:VK_T }
        )
        $okNames = @()
        foreach ($d in $hotkeyDefs) {
            $ok = [PG]::RegisterHotKey($mh, $d.Id, [uint32]$d.Mods, [uint32]$d.Vk)
            if ($ok) { $okNames += $d.Name }
            else {
                $err = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
                Write-Log ("hotkey {0} ({1}) 注册失败 err={2}（被别的程序占用）" -f $d.Id, $d.Name, $err)
            }
        }
        Write-Log ("hotkeys registered: {0}" -f ($okNames -join ', '))
    } catch { Write-Log "hotkeys failed: $_" }
}

# -------------------------------------------------------------------- 主循环 --
$curAlpha     = [Math]::Min(255, [Math]::Max(60, $Alpha))
$script:DeviceAspect = $PhoneAspect   # 手机宽/高，转屏时自动更新
$script:AdbExe = ''
$script:LastProbe = [datetime]::MinValue
if (-not $NoAdb) {
    $script:AdbExe = Resolve-Adb
    if ($script:AdbExe) {
        $a0 = Get-DeviceAspect $script:AdbExe
        if ($a0 -gt 0) {
            $script:DeviceAspect = $a0
            Write-Log ("aspect init {0:N2}  {1}" -f $a0, $(if ($a0 -ge 1.05) { '横屏' } else { '竖屏' }))
        }
    } else {
        Write-Log 'adb 未找到 -> 只靠窗口比例判断横竖屏'
    }
}
$savedAlpha   = $curAlpha
$toggledOff   = $false
$fgH          = [IntPtr]::Zero
$bgH          = [IntPtr]::Zero
$lastFgKey    = ''
$lastBgKey    = ''
$lastMatteKey = ''
$lastBottomPin = [datetime]::MinValue
$appliedAlpha = -1
$matteShown   = $false
$bgFront      = $false        # $true = 手机窗口临时盖到 VSCode 上面（直接点/滑）
$quit         = $false

try {
    while (-not $quit) {
        try {
            [System.Windows.Forms.Application]::DoEvents()

            # ---- 热键
            if (-not $NoHotkeys) {
                $k = [HotkeyForm]::Last
                if ($k -ne 0) {
                    [HotkeyForm]::Last = 0
                    if ($k -eq 1 -or $k -eq 7) { $curAlpha = [Math]::Min(255, $curAlpha + 10); $savedAlpha = $curAlpha; $toggledOff = $false }
                    if ($k -eq 2 -or $k -eq 8) { $curAlpha = [Math]::Max(60,  $curAlpha - 10); $savedAlpha = $curAlpha; $toggledOff = $false }
                    if ($k -eq 3) {
                        if ($toggledOff) { $curAlpha = $savedAlpha; $toggledOff = $false }
                        else { $savedAlpha = $curAlpha; $curAlpha = 255; $toggledOff = $true }
                    }
                    if ($k -eq 4) { $quit = $true }
                    if ($k -eq 5 -or $k -eq 9) {
                        $bgFront = -not $bgFront
                        $lastBgKey = ''; $lastMatteKey = ''
                        if ($touchShown) { [void][PG]::ShowWindow($sh, 0); $touchShown = $false }
                        $script:TouchTarget = [IntPtr]::Zero
                        Write-Log ("hotkey 5 -> 手机窗口 {0}" -f $(if ($bgFront) { '提到最前（可直接操作）' } else { '沉回底层（穿透模式）' }))
                    }
                    if ($k -eq 6) {
                        $script:TouchOn = -not $script:TouchOn
                        if (-not $script:TouchOn) { [void][PG]::ShowWindow($sh, 0); $touchShown = $false; $script:TouchTarget = [IntPtr]::Zero }
                        Write-Log ("hotkey 6 -> 触控穿透 {0}" -f $(if ($script:TouchOn) { 'ON' } else { 'OFF' }))
                    }
                    if ($k -ne 4 -and $k -le 4) { Write-Log "hotkey $k -> alpha=$curAlpha" }
                    if ($k -eq 7 -or $k -eq 8) { Write-Log "hotkey $k -> alpha=$curAlpha" }
                }
            }
            if ($quit) { break }

            # ---- 前景窗口：跟着用户真正在用的那个 VSCode（多开时尤其重要）
            $fg = Get-TargetWindowOf $FgProcess $fgH
            if ($fg -and $fg.H -ne $fgH) {
                if ($fgH -ne [IntPtr]::Zero -and [PG]::IsWindow($fgH)) { Clear-Alpha $fgH }
                $fgH = $fg.H
                $lastFgKey = ''; $lastBgKey = ''; $lastMatteKey = ''; $lastTouchKey = ''
                Write-Log ("fg -> 0x{0:X} '{1}' {2}x{3}" -f $fgH.ToInt64(), $fg.Title, $fg.W, $fg.Ht)
            }
            $fgr = New-Object PG+RECT
            $fgOk = ($fgH -ne [IntPtr]::Zero) -and [PG]::IsWindow($fgH) -and
                    [PG]::RectOf($fgH, [ref]$fgr) -and -not [PG]::IsIconic($fgH) -and
                    (($fgr.R - $fgr.L) -gt 200)
            if (-not $fgOk) {
                if ($matteShown) { [void][PG]::ShowWindow($mh, 0); $matteShown = $false }   # SW_HIDE
                if ($fgH -ne [IntPtr]::Zero -and [PG]::IsWindow($fgH)) { Clear-Alpha $fgH; $appliedAlpha = -1 }
                Start-Sleep -Milliseconds $Interval
                continue
            }
            $fgWin = [pscustomobject]@{ L = $fgr.L; T = $fgr.T; W = ($fgr.R - $fgr.L); Ht = ($fgr.B - $fgr.T) }

            # ---- 背景（手机）
            $bg = Get-MainWindowOf $BgProcess
            if (-not $bg) {
                if ($matteShown) { [void][PG]::ShowWindow($mh, 0); $matteShown = $false }
                if ($appliedAlpha -ne -1) { Clear-Alpha $fgH; $appliedAlpha = -1; Write-Log 'bg 未就绪 -> VSCode 不透明' }
                Start-Sleep -Milliseconds $Interval
                continue
            }
            $bgH = $bg.H

            # ---- 屏幕方向：横竖屏自动切换
            $aspectChanged = $false
            if (-not $NoAdb -and $script:AdbExe -and ((Get-Date) - $script:LastProbe).TotalMilliseconds -ge 1000) {
                $script:LastProbe = Get-Date
                if (Update-Aspect (Get-DeviceAspect $script:AdbExe) 'adb') { $aspectChanged = $true }
            }
            $bgr = New-Object PG+RECT
            if ([PG]::RectOf($bgH, [ref]$bgr)) {
                $bw = $bgr.R - $bgr.L
                $bh = $bgr.B - $bgr.T
                if ($bw -gt 80 -and $bh -gt 80) {
                    if (Update-Aspect ($bw / $bh) 'window') { $aspectChanged = $true }
                }
            }
            if ($aspectChanged) { $lastBgKey = ''; $lastMatteKey = ''; $lastTouchKey = '' }
            $fgKey = "$($fgWin.L),$($fgWin.T),$($fgWin.W),$($fgWin.Ht)"
            $wanted = Get-BgRect $fgWin
            $bgKey = "$($wanted[0]),$($wanted[1]),$($wanted[2]),$($wanted[3]),$($bgH.ToInt64())"

            # ---- 1. 投屏窗口：平时沉底；交换模式下临时盖到 VSCode 上面
            if ($bgFront) {
                if ($bgKey -ne $lastBgKey) {
                    [void][PG]::SetWindowPos($bgH, [PG]::HWND_TOP, $wanted[0], $wanted[1], $wanted[2], $wanted[3],
                        ([PG]::SWP_NOACTIVATE -bor [PG]::SWP_SHOWWINDOW))
                    if (-not [PG]::HasExStyle($bgH, [PG]::WS_EX_NOACTIVATE)) { [PG]::AddExStyle($bgH, [PG]::WS_EX_NOACTIVATE) }
                    $lastBgKey = $bgKey
                    Write-Log ("bg raised {0}" -f ($wanted -join ','))
                }
            } elseif ($bgKey -ne $lastBgKey) {
                # 关键：插到「VSCode 正下方」，而不是整摞窗口的最底。
                # 沉到最底的话，中间只要夹着别的窗口（浏览器、聊天窗、资源管理器），
                # 透过半透明的 VSCode 看到的就是那个窗口，而不是黑衬底 + 手机。
                [void][PG]::SetWindowPos($bgH, $fgH, $wanted[0], $wanted[1], $wanted[2], $wanted[3],
                    ([PG]::SWP_NOACTIVATE -bor [PG]::SWP_SHOWWINDOW))
                if (-not [PG]::HasExStyle($bgH, [PG]::WS_EX_NOACTIVATE)) { [PG]::AddExStyle($bgH, [PG]::WS_EX_NOACTIVATE) }
                $lastBgKey = $bgKey
                $lastBottomPin = Get-Date
                Write-Log ("bg placed {0}" -f ($wanted -join ','))
            } elseif (((Get-Date) - $lastBottomPin).TotalSeconds -ge 2) {
                # 每 150ms 调一次 SetWindowPos 会让 SDL 窗口反复重排、偶发闪一下，
                # 改成 2 秒兜底一次：把投屏窗口重新插回 VSCode 正下方，再让衬底垫一次，
                # 防止别的窗口插到中间来。
                [void][PG]::SetWindowPos($bgH, $fgH, 0, 0, 0, 0,
                    ([PG]::SWP_NOSIZE -bor [PG]::SWP_NOMOVE -bor [PG]::SWP_NOACTIVATE))
                $lastBottomPin = Get-Date
                $lastMatteKey = ''
            }

            # ---- 2. 黑色衬底：放到投屏窗口下面，并铺满 VSCode 窗口
            if (-not $NoMatte -and -not $bgFront) {
                $matteKey = "$($fgWin.L),$($fgWin.T),$($fgWin.W),$($fgWin.Ht),$($bgH.ToInt64()),$($mh.ToInt64())"
                if ($matteKey -ne $lastMatteKey -or -not $matteShown) {
                    [void][PG]::SetWindowPos($mh, $bgH, $fgWin.L, $fgWin.T, $fgWin.W, $fgWin.Ht,
                        ([PG]::SWP_NOACTIVATE -bor [PG]::SWP_SHOWWINDOW))
                    $lastMatteKey = $matteKey
                    $matteShown = $true
                }
            }

            # ---- 3. VSCode 半透明
            if ($curAlpha -ne $appliedAlpha -or $fgKey -ne $lastFgKey) {
                Set-Alpha $fgH $curAlpha
                $appliedAlpha = $curAlpha
                $lastFgKey = $fgKey
            }

            # ---- 4. 触控层：只在「VSCode 是前台 + 手机在底层」时压在手机竖条上
            $shieldWanted = $false
            if ($script:TouchOn -and (-not $bgFront) -and ($bgH -ne [IntPtr]::Zero)) {
                $fgRoot = [PG]::GetAncestor([PG]::GetForegroundWindow(), [PG]::GA_ROOT)
                if ($fgRoot -eq $fgH) { $shieldWanted = $true }
            }
            if ($shieldWanted) {
                $script:TouchTarget = $bgH
                $tkey = "$($wanted[0]),$($wanted[1]),$($wanted[2]),$($wanted[3])"
                if ($tkey -ne $lastTouchKey -or -not $touchShown) {
                    [void][PG]::SetWindowPos($sh, [PG]::HWND_TOPMOST, $wanted[0], $wanted[1], $wanted[2], $wanted[3],
                        ([PG]::SWP_NOACTIVATE -bor [PG]::SWP_SHOWWINDOW))
                    $lastTouchKey = $tkey
                    $touchShown = $true
                }
            }
            if (-not $shieldWanted) {
                $script:TouchTarget = [IntPtr]::Zero
                if ($touchShown) { [void][PG]::ShowWindow($sh, 0); $touchShown = $false }
            }
        } catch {
            Write-Log "tick error: $_"
            $fgH = [IntPtr]::Zero; $lastBgKey = ''; $lastMatteKey = ''; $lastBottomPin = [datetime]::MinValue; $appliedAlpha = -1
        }
        Start-Sleep -Milliseconds $Interval
    }
}
finally {
    try { if ($fgH -ne [IntPtr]::Zero -and [PG]::IsWindow($fgH)) { Clear-Alpha $fgH } } catch { }
    try { [void][PG]::ShowWindow($mh, 0) } catch { }
    try { [void][PG]::ShowWindow($sh, 0) } catch { }
    try { $shield.Close(); $shield.Dispose() } catch { }
    try { $form.Close(); $form.Dispose() } catch { }
    try { $mutex.ReleaseMutex() } catch { }
    try { Remove-Item -LiteralPath $script:PidFile -ErrorAction SilentlyContinue } catch { }
    Write-Log 'exit'
}
