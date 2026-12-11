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

  热键：
    Ctrl+Alt+↑ / ↓   透明度 ±10
    Ctrl+Alt+0       透明 / 不透明 切换
    Ctrl+Alt+Q       退出并还原
#>
param(
    [int]$Alpha = 200,                 # VSCode 不透明度 0-255，越小越透。200≈78%
    [string]$FgProcess = 'Code',       # 前景（被透明的）进程名，不带 .exe
    [string]$BgProcess = 'scrcpy',     # 背景（手机投屏）进程名
    [ValidateSet('Right', 'Center', 'Left', 'Full')]
    [string]$Layout = 'Center',        # Center=居中竖条  Right/Left=贴边  Full=铺满
    [double]$PhoneAspect = 0.46,       # 竖条宽/高，约 9:20 竖屏手机
    [double]$PhoneScale = 1.0,         # 竖条高度占 VSCode 窗口高度的比例
    [double]$PhoneOffsetX = 0,         # 竖条水平微调（像素，正=右移）
    [switch]$NoMatte,                  # 不加黑色衬底（桌面会一起透出来）
    [switch]$Restore,                  # 只做还原
    [int]$Interval = 150,              # 轮询间隔（毫秒）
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
    [DllImport("user32.dll")] public static extern bool RegisterHotKey(IntPtr h, int id, uint mods, uint vk);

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

function Get-MainWindowOf([string]$name) {
    $ids = @(Get-Process -Name $name -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Id)
    if ($ids.Count -eq 0) { return $null }
    $cand = @(Get-VisibleWindows | Where-Object { $ids -contains $_.Pid })
    if ($cand.Count -eq 0) { return $null }
    return ($cand | Sort-Object { $_.W * $_.Ht } -Descending | Select-Object -First 1)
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
    # 竖条：高度可缩放，宽度按手机比例算，然后 Left/Center/Right 定位
    $h = [int]([Math]::Min($fg.Ht, $scr.Height) * $PhoneScale)
    if ($h -lt 120) { $h = [int][Math]::Min($fg.Ht, $scr.Height) }
    $w = [Math]::Max(80, [int]($h * $PhoneAspect))
    $y = $fg.T + [int](($fg.Ht - $h) / 2)
    switch ($Layout) {
        'Left'   { $x = $fg.L }
        'Center' { $x = $fg.L + [int](($fg.W - $w) / 2) }
        default  { $x = $fg.L + $fg.W - $w }
    }
    $x = $x + [int]$PhoneOffsetX
    $maxX = $fg.L + $fg.W - $w
    if ($x -lt $fg.L) { $x = $fg.L }
    if ($x -gt $maxX) { $x = $maxX }
    if ($y -lt $fg.T) { $y = $fg.T }
    return @($x, $y, $w, $h)
}

# -------------------------------------------------------------- 停止旧实例 --
function Stop-Previous {
    try {
        if (Test-Path $script:PidFile) {
            $old = (Get-Content -LiteralPath $script:PidFile -ErrorAction SilentlyContinue | Select-Object -First 1)
            if ($old) {
                $p = Get-Process -Id ([int]$old) -ErrorAction SilentlyContinue
                if ($p -and $p.ProcessName -like 'powershell*') { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue }
            }
            Remove-Item -LiteralPath $script:PidFile -ErrorAction SilentlyContinue
        }
    } catch { }
}

# ------------------------------------------------------------------ 还原 ---
function Restore-All {
    Stop-Previous
    Start-Sleep -Milliseconds 250
    $fg = Get-MainWindowOf $FgProcess
    if ($fg) { Clear-Alpha $fg.H; Write-Log 'restored' }
    Write-Host '已还原：VSCode 恢复不透明。'
}

if ($Restore) { Restore-All; exit 0 }

# 单实例
$mutex = New-Object System.Threading.Mutex($false, 'Local\PhoneGlass_Daemon')
if (-not $mutex.WaitOne(0)) {
    Write-Host 'phoneglass 已在运行；如需重启用 stop-phoneglass.cmd 后再启动。'
    Start-Sleep -Seconds 3
    exit 0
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

$script:ModAlt = 0x1; $script:ModCtrl = 0x2
$script:VK_UP = 0x26; $script:VK_DOWN = 0x28; $script:VK_0 = 0x30; $script:VK_Q = 0x51
if (-not $NoHotkeys) {
    try {
        [void][PG]::RegisterHotKey($mh, 1, ($script:ModCtrl -bor $script:ModAlt), $script:VK_UP)
        [void][PG]::RegisterHotKey($mh, 2, ($script:ModCtrl -bor $script:ModAlt), $script:VK_DOWN)
        [void][PG]::RegisterHotKey($mh, 3, ($script:ModCtrl -bor $script:ModAlt), $script:VK_0)
        [void][PG]::RegisterHotKey($mh, 4, ($script:ModCtrl -bor $script:ModAlt), $script:VK_Q)
        Write-Log 'hotkeys registered'
    } catch { Write-Log "hotkeys failed: $_" }
}

# -------------------------------------------------------------------- 主循环 --
$curAlpha     = [Math]::Min(255, [Math]::Max(60, $Alpha))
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
                    if ($k -eq 1) { $curAlpha = [Math]::Min(255, $curAlpha + 10); $savedAlpha = $curAlpha; $toggledOff = $false }
                    if ($k -eq 2) { $curAlpha = [Math]::Max(60,  $curAlpha - 10); $savedAlpha = $curAlpha; $toggledOff = $false }
                    if ($k -eq 3) {
                        if ($toggledOff) { $curAlpha = $savedAlpha; $toggledOff = $false }
                        else { $savedAlpha = $curAlpha; $curAlpha = 255; $toggledOff = $true }
                    }
                    if ($k -eq 4) { $quit = $true }
                    if ($k -ne 4) { Write-Log "hotkey $k -> alpha=$curAlpha" }
                }
            }
            if ($quit) { break }

            # ---- 前景窗口
            if ($fgH -eq [IntPtr]::Zero -or -not [PG]::IsWindow($fgH)) {
                $fg = Get-MainWindowOf $FgProcess
                if ($fg) {
                    $fgH = $fg.H
                    Write-Log ("fg -> 0x{0:X} '{1}' {2}x{3}" -f $fgH.ToInt64(), $fg.Title, $fg.W, $fg.Ht)
                }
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

            $fgKey = "$($fgWin.L),$($fgWin.T),$($fgWin.W),$($fgWin.Ht)"
            $wanted = Get-BgRect $fgWin
            $bgKey = "$($wanted[0]),$($wanted[1]),$($wanted[2]),$($wanted[3]),$($bgH.ToInt64())"

            # ---- 1. 投屏窗口先压到最底（位置/尺寸只在变化时设）
            # 注意 SetWindowPos 的第二个参数 hWndInsertAfter 是“放到它下面”，
            # 所以这里用 HWND_BOTTOM 直接把投屏窗口沉底，再由下一步把衬底放到它下面。
            if ($bgKey -ne $lastBgKey) {
                [void][PG]::SetWindowPos($bgH, [PG]::HWND_BOTTOM, $wanted[0], $wanted[1], $wanted[2], $wanted[3],
                    ([PG]::SWP_NOACTIVATE -bor [PG]::SWP_SHOWWINDOW))
                if (-not [PG]::HasExStyle($bgH, [PG]::WS_EX_NOACTIVATE)) { [PG]::AddExStyle($bgH, [PG]::WS_EX_NOACTIVATE) }
                $lastBgKey = $bgKey
                $lastBottomPin = Get-Date
                Write-Log ("bg placed {0}" -f ($wanted -join ','))
            } elseif (((Get-Date) - $lastBottomPin).TotalSeconds -ge 2) {
                # 每 150ms 调一次 SetWindowPos 会让 SDL 窗口反复重排、偶发闪一下，
                # 改成 2 秒兜底一次，足够保证它一直待在底层。
                # 注意：沉底会把投屏窗口压到衬底“下面”，所以必须让衬底重新垫一次，
                # 否则黑色衬底跑到投屏上面，手机就整个被黑块盖住了。
                [void][PG]::SetWindowPos($bgH, [PG]::HWND_BOTTOM, 0, 0, 0, 0,
                    ([PG]::SWP_NOSIZE -bor [PG]::SWP_NOMOVE -bor [PG]::SWP_NOACTIVATE))
                $lastBottomPin = Get-Date
                $lastMatteKey = ''
            }

            # ---- 2. 黑色衬底：放到投屏窗口下面，并铺满 VSCode 窗口
            if (-not $NoMatte) {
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
    try { $form.Close(); $form.Dispose() } catch { }
    try { $mutex.ReleaseMutex() } catch { }
    try { Remove-Item -LiteralPath $script:PidFile -ErrorAction SilentlyContinue } catch { }
    Write-Log 'exit'
}
