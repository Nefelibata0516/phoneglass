# phoneglass

**把手机投屏变成 VSCode 的半透明动态背景。** Windows 原生实现：不装 VSCode 插件、不修改 VSCode 安装文件、不用 AutoHotkey。

> Turn your mirrored phone screen into a translucent live wallpaper behind VS Code — pure Win32 layered windows, no VS Code patching.

```
桌面  →  [黑色衬底]  →  [scrcpy 投屏窗口]  →  [VSCode（半透明）]
```

代码浮在手机画面之上，VSCode 整体半透明，透出来的是手机里的视频/直播/聊天，而桌面图标、壁纸不会一起透进来。

| 文件 | 作用 |
| --- | --- |
| `scrcpy-start.cmd` | 启动无边框投屏 |
| `phoneglass.cmd` | 启动守护进程（后台把三层叠好并维持透明度） |
| `phoneglass.ps1` | 守护进程本体 |
| `stop-phoneglass.cmd` | 一键还原 |
| `demo-phone.html` | 没插手机时，用浏览器窗口假装手机画面的测试页 |

---

## 一、准备

1. **scrcpy**（已安装可跳过）
   ```powershell
   winget install --exact Genymobile.scrcpy
   ```
2. **手机**：开发者选项 → 打开 **USB 调试**，用数据线连电脑，手机上点「允许调试」。
   验证：`adb devices` 能看到设备号。
3. **VSCode**：正常打开一个项目窗口即可，不需要任何插件。

## 二、运行

双击两个文件（先后顺序无所谓）：

1. `scrcpy-start.cmd` —— 出现无边框投屏窗口。
2. `phoneglass.cmd` —— 守护进程。它会：

   * 找到 VSCode 窗口并设为半透明；
   * 在 VSCode 背后铺一层纯黑衬底，挡住桌面壁纸和图标；
   * 把投屏窗口塞到「衬底之上、VSCode 之下」，默认**居中**成一条竖屏；
   * 每 150ms 校正一次（VSCode 缩放、移动、切换都能跟上）。

调效果用热键（全局生效）：

| 热键 | 作用 |
| --- | --- |
| `Ctrl+Alt+↑` / `↓` | 透明度 +10 / -10 |
| `Ctrl+Alt+Shift+↑` / `↓` | 同上，备用键位（见下方「热键没反应」） |
| `Ctrl+Alt+0` | 透明 / 不透明 切换 |
| `Ctrl+Alt+T` | 手机画面**提到前面** / 收回背景（想直接操作手机时用） |
| `Ctrl+Alt+Shift+T` | 同上，备用键位 |
| `Ctrl+Alt+P` | 触控穿透开 / 关（默认开） |
| `Ctrl+Alt+Q` | 退出并还原 |

启动时日志会写明**实际注册成功**的键位；注册失败（被别的程序占用）的会单独打一行 `hotkey N (...) 注册失败 err=1409`。

也可以带参数启动：

```powershell
phoneglass.cmd -Alpha 180            # 更透，手机更明显
phoneglass.cmd -Alpha 235            # 更实，代码更清楚
phoneglass.cmd -Layout Center        # 默认：居中竖条
phoneglass.cmd -Layout Right         # 贴右边
phoneglass.cmd -Layout Left          # 贴左边
phoneglass.cmd -Layout Full          # 投屏铺满整个 VSCode 窗口
phoneglass.cmd -PhoneScale 0.7       # 竖条只占 70% 高，中间一小块
phoneglass.cmd -PhoneOffsetX -120    # 在 Center 基础上再往左挪 120px
phoneglass.cmd -NoMatte              # 不要黑衬底（桌面会一起透出来）
phoneglass.cmd -FgProcess Code -BgProcess scrcpy
```

还原：双击 `stop-phoneglass.cmd`，或按 `Ctrl+Alt+Q`。

## 三、直接在 VSCode 上划手机

投屏窗口压在 VSCode 底下，本来点不到。守护进程在手机竖条的位置放了一块
**alpha=3 的挡板窗口**（肉眼几乎看不见），它接住鼠标事件，再按「屏幕坐标 − 竖条原点」
换算成投屏窗口的客户区坐标转发过去，所以：

* **VSCode 前台时**，鼠标移到手机竖条上，光标就变成手机可点的样子，可以直接点按、拖拽、上下滑、滚轮；
* 竖条以外的地方完全是 VSCode，照常写代码；
* VSCode 一旦不是前台（切到浏览器等），挡板立刻收起，滚轮和点击完全不受影响。

想临时把手机**整个提到前面**（比如要打字、长按、双指），按 `Ctrl+Alt+T`，投屏窗口会跳到
VSCode 之上变成正常窗口，手机自己也能操作；再按一次收回背景。

如果点按没反应，按 `Ctrl+Alt+T` 用上面的方式操作即可；触控转发依赖 scrcpy 接收窗口消息，
个别版本/多显示器缩放下可能不灵，也可以 `phoneglass.cmd -NoTouch` 彻底关掉这层。

### 手机横过来

**不用重启任何东西**。守护进程每秒通过 `adb shell dumpsys window displays` 读一次屏幕方向，
也会盯着投屏窗口自己的宽高比（scrcpy 转屏时会自己改窗口尺寸），两条路任意一条变了就重排：

```
11:12:37  aspect init 2.23  横屏
11:12:37  bg placed 365,310,1190,535     ← 横条：宽 62% 窗口宽，纵向落在 62% 处（中间靠下）
11:13:52  aspect 2.23 -> 0.45  竖屏 (window)
11:13:52  bg placed 902,243,331,736      ← 转回竖条
```

横屏默认**居中靠下**（横向居中、纵向 62%），因为上半屏通常要看代码和终端；想要更靠上/更靠下：

```bat
phoneglass.cmd -LandscapeAnchor 0.75
```

`0` = 贴着窗口顶边，`1` = 贴着底边。嫌宽就 `-LandscapeScale 0.5`。

## 四、参数说明

| 参数 | 默认 | 说明 |
| --- | --- | --- |
| `-Alpha` | `200` | VSCode 不透明度 0–255。越小越透；低于 150 代码就不太好认了 |
| `-Layout` | `Center` | `Center` 居中竖条、`Right`/`Left` 贴边、`Full` 铺满整个窗口 |
| `-PhoneAspect` | `0.46` | 竖条的宽/高**兜底值**；`Full` 模式下无效。正常由 adb 自动读真实比例 |
| `-PhoneScale` | `1.0` | 竖条高度占 VSCode 窗口高度的比例，`0.6~0.8` 就是中间一小块 |
| `-LandscapeScale` | `0.62` | 横屏时横条宽度占窗口宽度的比例 |
| `-LandscapeAnchor` | `0.62` | 横屏时纵向位置，`0` 顶边、`1` 底边；0.62 ≈ 中间靠下 |
| `-PhoneOffsetX` | `0` | 竖条水平微调，正数右移（相对所选 `-Layout` 的位置） |
| `-PhoneOffsetY` | `0` | 整体垂直微调，正数下移 |
| `-FgProcess` | `Code` | 要变透明的进程名（改成 `WindowsTerminal` 之类也能用） |
| `-BgProcess` | `scrcpy` | 当背景的进程名 |
| `-NoMatte` | 关 | 不加黑色衬底 |
| `-NoTouch` | 关 | 关掉手机竖条上的触控穿透 |
| `-NoAdb` | 关 | 不调 adb 探方向，只按投屏窗口宽高比自适应（adb 不在时自动降级） |
| `-AdbPath` | 自动 | 手动指定 `adb.exe`，默认在 WinGet 的 scrcpy 目录里找 |
| `-Interval` | `150` | 轮询间隔 ms |
| `-Restore` | — | 只做还原 |

推荐值：**200 左右**兼顾护眼和「看得出在动」。居中模式下手机正对着代码，想让字更清楚就把 alpha 抬到 215–230；想更明显地摸鱼就用 170–185。

## 五、实现思路与踩过的坑

* **为什么不用 `vscode-transparency` 补丁？** 那是改 VSCode 的 dll/exe，每次自动更新就失效，还常报「安装似乎已损坏」。窗口 alpha 完全可以在外部做，升级不受影响。
* **为什么必须加黑色衬底？** 只把 VSCode 变透明，透出来的是整个桌面（壁纸、图标、其他窗口），非常花。垫一层跟随 VSCode 矩形的纯黑窗口在底下，透出来的就只有手机画面 + 黑色。
* **投屏窗口为什么点不到？** 它被加了 `WS_EX_NOACTIVATE` 并一直压在 VSCode 下面，所以不抢焦点。要操作手机就用第三节的触控穿透，或 `Ctrl+Alt+T` 把它提到前面。
* **「局部穿透」是怎么做的？** Windows 没有窗口级的点击穿透，只能反过来：在竖条位置盖一块 alpha=3 的挡板，挡板接住点击后 `PostMessage` 转给投屏窗口。挡板自己带 `WS_EX_NOACTIVATE`，不会抢焦点；VSCode 不在前台时直接隐藏，避免影响别的程序。
* **VSCode 是 Electron/Chromium**，整窗 alpha 由 DWM 在合成阶段完成，所以子窗口、视频、光标会一起变透明，不存在「只有背景透明、文字不透明」的取巧办法——也正因如此 alpha 不能太低。
* **层级顺序是易错点**：手机窗口要插在 **VSCode 正下方**（`SetWindowPos(..., $fgH, ...)`），而不是整摞窗口的最底。沉到最底的话，只要中间夹着浏览器、聊天窗、资源管理器，透过半透明的 VSCode 看到的就是那个窗口；插在 VSCode 正下方，黑色衬底才盖得住它们。衬底随后垫在手机窗口下面，顺序永远是 `衬底 → 手机 → VSCode`。
* **重复启动 scrcpy**：两个投屏窗口抢同一个视频端口，后起的会把前一个踢掉，表现为「画面时有时无」。`scrcpy-start.cmd` 已内置单实例检测。
* **横竖屏为什么不用重启**：守护进程同时看「adb 报的屏幕方向」和「投屏窗口的实际宽高比」两个信号。前者准但依赖 adb，后者永远可用但略滞后；任一变化超过 6% 就重算矩形、强制重排一次，所以转屏 1 秒内就贴着新的形状走。

## 六、声音

默认**把手机声音转发到电脑**（scrcpy 2.0+ 的默认行为，不需要任何开关），戴着电脑上的有线耳机就能听手机里的视频。

* 手机连的蓝牙耳机想在手机侧出声，或者不想让电脑这边串音：

  ```bat
  set PHONE_AUDIO=0
  scrcpy-start.cmd
  ```

* 电脑这边听不到：`scrcpy-start.cmd` 启动后的那个控制台窗口会打 `[i] screen-off=1  audio=1`，
  再检查 Windows 的默认播放设备是不是你现在戴的那副耳机。
* 投屏是从「媒体音量」抓的，手机静音/音量为 0 时电脑这边也没声音。

## 七、常见问题

**双击某个 .cmd 一闪而过 / 报「不是内部或外部命令」**

`.cmd` 必须是纯 ASCII。批处理由 `cmd.exe` 按系统 ANSI 代码页（中文系统是 GBK）读取，
如果文件存成 UTF-8，中文注释会变成乱码，里面的引号、`rem` 片段会被当成命令执行，
整个批处理直接崩掉。本项目的三个 `.cmd` 全部是纯 ASCII，中文说明只出现在 `.ps1`
（UTF-8 带 BOM，PowerShell 能正确识别）和本 README 里。以后改这些 `.cmd`：注释只用英文，
或另存为 ANSI/GBK，否则同样会炸。

**投屏每隔几秒闪一下**

先分清是哪一侧的问题——双击 `stop-phoneglass.cmd`（只停透明化，scrcpy 继续投屏）：

* 停掉后**还闪** → 是 scrcpy / 手机侧：多半是 `--turn-screen-off` 让手机息屏后面板又亮一下。
  用 `set PHONE_SCREEN_OFF=0` 再跑一次 `scrcpy-start.cmd` 对比（代价是手机屏幕一直亮着）。
* 停掉后**不闪了** → 是透明层这边：层级校正太频繁会让投屏窗口反复重排。现版本已改成
  「位置不变就不动，最多 2 秒兜底一次」，并关闭了 scrcpy 的音频回传。

另外确认任务管理器里只有**一个** `scrcpy.exe`。

**投屏窗口没贴到位 / 不在 VSCode 后面**

守护进程没在跑，或找错了进程。看同目录的 `phoneglass.log`：

```
17:09:42  start alpha=200 fg=Code bg=scrcpy layout=Center matte=True
17:09:42  fg -> 0x206AE 'README.md - e: - Visual Studio Code' 1936x1048
17:09:42  bg placed 719,-8,482,1048
```

只有 `fg -> ...` 没有 `bg placed`，说明没找到投屏窗口（进程名不对、还没投屏，或被最小化了——
守护进程只认正常显示的窗口）。

**VSCode 变透明了但看不到手机**

1. 黑衬底挡住了？用 `-NoMatte` 对比一下。
2. 投屏窗口被别的全屏窗口盖住了（比如浏览器 F11）。
3. alpha 太高（225 以上基本看不出来），按 `Ctrl+Alt+↓` 降一点。

**代码看不清**

`Ctrl+Alt+↑` 把 alpha 提到 215–230；或换对比度更高的主题（如 Default High Contrast）、放大字号。

**手机转了横屏，但条子还是竖的（或位置没变）**

守护进程每秒探一次，正常 1 秒内就会重排，日志里会出现
`aspect 2.23 -> 0.45  竖屏 (window)` 这样一行。没出现的话：

1. `adb devices` 还能不能看到设备——线松了/adb 被别的软件抢占，方向就探不到。
   兜底是窗口宽高比那条路：只要 scrcpy 窗口自己变了形，一样会重排。
2. 用 `-NoAdb` 启动，完全靠窗口比例判断。
3. 手机开了「方向锁定」时系统不会转，自然也不会重排。

**手机连不上**

`adb devices` 里是 `unauthorized` 就在手机上重新点授权；`offline` 就 `adb kill-server` 再来。
scrcpy 自带 adb，和系统里别的 adb 冲突时先关掉别的。

**手机竖条上点不动 / 没反应**

1. 先看是不是 VSCode 在前台——挡板只在 VSCode 前台时存在。
2. 按 `Ctrl+Alt+T` 把手机提到前面直接操作，这是最稳的兜底。
3. 触控转发依赖 scrcpy 接收窗口消息，某些版本/多显示器缩放下不生效；可 `-NoTouch` 关掉这层。

**双击了两个 cmd，但什么都没发生 / 看不到手机**

按顺序排查：

1. **scrcpy 根本没起来**。先单独双击 `scrcpy-start.cmd`，看那个黑窗口里有没有报错并立刻关掉。
   最常见的两种：
   * `ambiguous option -- audio`——scrcpy 2.0+ **默认就转发音频**，没有 `--audio` 这个开关
     （它是 `--audio-codec` / `--audio-source` 的前缀），传了它 scrcpy 会直接退出。
     本仓库的 `scrcpy-start.cmd` 已按此修正，只会按需传 `--no-audio`。
   * `adb devices` 里设备是 `unauthorized`/`offline`——回手机重新点授权。
2. **`phoneglass.cmd` 的窗口被关了**。这个黑窗口就是守护进程本体，关掉即停止。重开即可。
3. **看日志**：同目录 `phoneglass.log` 里应该有 `bg placed x,y,w,h`。只有 `fg ->` 没有
   `bg placed` = 没找到投屏窗口（scrcpy 没跑）。
4. 投屏窗口被别的**粘性置顶**窗口压住（少数录屏/游戏助手），把那个程序退掉。
5. **同时开了多个 VSCode 窗口**。守护进程跟着「你正在用的那个」走：前台是 VSCode 就用前台那个，
   否则沿用上一次的。日志里 `fg -> 0x... '窗口标题'` 就是它选中的窗口——对比一下标题是不是你
   眼前那个。选错了说明那个窗口当时既不在前台、也不是上次那个（比如被最小化了）。
6. **上一次的守护进程还赖着（多半是管理员权限）**。如果上次是用「以管理员身份运行」打开的，
   普通权限既杀不掉它、它也占着单实例锁，于是新双击的只会静静地退出。
   本版本的处理：新实例会先发一次退出热键（`Ctrl+Alt+Q`）请旧实例自己退，再接管；
   实在退不掉就打印旧实例 PID 并停在窗口里提示处理办法。手动处理：关掉标题带「管理员:」的
   黑色 cmd 窗口，或用管理员身份运行 `stop-phoneglass.cmd`。

也就是说：**想重启，直接把 `phoneglass.cmd` 再双击一次就行**（会自动顶掉旧的），
不一定非要先 `stop-phoneglass.cmd`。

**热键没反应（比如 `Ctrl+Alt+↑/↓` 调不了透明度）**

1. 看 `phoneglass.log` 启动那几行：`hotkeys registered: ...` 里如果没有你的键位，说明被别的程序占用了
   （会有 `hotkey N (...) 注册失败 err=1409`）。
2. **注册成功也收不到**是另一回事：有程序装了键盘钩子把键先吞了。最典型的是 Intel 显卡驱动自带的
   「`Ctrl+Alt+↑/↓` 旋转屏幕」——本程序的注册会成功，但永远收不到 WM_HOTKEY。解决办法：
   用备用键位 `Ctrl+Alt+Shift+↑/↓`，或在 Intel 显卡控制中心里关掉旋转热键。
3. `Ctrl+Alt+T` 经常被别的程序占用（本机实测被占），于是「手机提到最前」按了没反应——用
   `Ctrl+Alt+Shift+T`。
4. 每次触发都会写一行 `hotkey N -> alpha=...`；按了没这行 = 键根本没送到程序（被钩子吞了，
   或者笔记本的 Fn 层把方向键变成了别的功能）。

**改了 `phoneglass.ps1` 之后启动就报一堆语法错**

这个脚本是 **UTF-8 带 BOM + CRLF** 的。用某些编辑器/VSCode 的「保存」保存成 LF 或无 BOM，
PowerShell 5.1 解析脚本里的 here-string（内嵌 C# 那段）就会失败，报的却是「缺少右花括号」之类
看起来跟 C# 无关的错误。改完执行一次：

```powershell
$p = "$PWD\phoneglass.ps1"
$t = [IO.File]::ReadAllText($p)
[IO.File]::WriteAllText($p, ($t -replace "`r`n","`n" -replace "`n","`r`n"), (New-Object Text.UTF8Encoding($true)))
```

**能不能开机自启？**

把 `phoneglass.cmd` 的快捷方式丢进 `shell:startup`（`Win+R` 输 `shell:startup`）。
投屏那条同理，但手机没插时会秒退，建议手动开。

## 八、性能

三层合成是 DWM 的活儿，几乎不吃 CPU；主要开销是 scrcpy 解码，`--max-size=1024 --max-fps=30`
足够流畅。笔记本用电池时建议 `-Alpha 230` 或干脆关掉，投屏本身比透明化更耗电。

## License

[MIT](LICENSE)
