# 三条通道的详细做法

> 通道由用户指定；本文件描述每种通道"看 / 做 / 验"的首选原语与回退顺序。

---

## A. 投屏通道（Android / scrcpy）— 首选 adb

### 前置
- `uitest.ps1 devices` 必须能列出 `device`
- 多设备：`-Serial <序列号>`（序列号可从 `adb devices` 取）
- 设备分辨率：`adb shell wm size`（坐标单位就是它）

### 看
| 目的 | 命令 | 说明 |
|---|---|---|
| 当前前台 | `uitest.ps1 state` | 输出 `foreground=` + `imeShown=` + 输入框 |
| 定位控件 | `uitest.ps1 find -Text X` / `-Desc Y` / `-Class Z` | 输出 `bounds=[l,t][r,b]` 与 `center=x,y` |
| 全页面兜底 | `uitest.ps1 shot -Path x.png` 后自己看图 | 仅当 dump 无目标时使用 |
| 截图留档 | `uitest.ps1 step -Dir -Run -Index` | 命名 `N-stepi.png` |

### 做
| 动作 | 命令 |
|---|---|
| 点击 | `uitest.ps1 tap -Text X` / `-Desc Y` / `-X n -Y n` |
| 输入 | `uitest.ps1 text -Value "admin"` |
| 按键 | `uitest.ps1 key -Keys 61`（TAB）· `4`（BACK）· `3`（HOME）· `123`（MOVE_END）· `67`（DEL） |
| 滑动 | `uitest.ps1 swipe -From "1600,1900" -To "1600,900" -Ms 300` |
| 退出应用 | `uitest.ps1 stop -Package com.xxx.yyy`（内部 `am force-stop`） |

> `adb shell input tap/text` 是**设备级**输入：不受 Windows 窗口权限、遮挡、前台影响。

### 验
- `state` 的 `foreground=` 变化最可靠（例如 `com.miui.home` → `com.example.demo`）
- 界面内验证：`find` 能命中预期文本/描述
- 视觉验证：`step` 截图

### 投屏通道的回退
1. adb 无设备 / 无权限 → 报告并请用户处理；
2. adb 不可用但用户要求继续 → 用 computer-use 插件的 `screenshot` + `click`（坐标点击）；
3. 插件也被拒（UIPI：目标窗口以管理员运行）→ **停止**，说明需要普通权限重启目标程序，或把 DSH 提权。

### 常用包名探测
```
adb shell dumpsys window | findstr mCurrentFocusedWindow     # 前台 Activity
adb shell pm list packages | findstr dbs                     # 按关键字找包名
```

### 无退出功能应用的退出方式
1. `am force-stop <package>`（首选；adb 直接指令）
2. 手势：底部中间上滑 → 最近任务 → 把应用卡片上滑移除
   ```
   uitest.ps1 swipe -From "1600,2050" -To "1600,1600" -Ms 300   # 打开最近任务
   uitest.ps1 swipe -From "1600,1000" -To "1600,200"  -Ms 300   # 上滑移除
   ```

---

## B. Web 网页窗口 — 首选 DSH 内置 browser lane（CDP）

### 看
1. `list_windows` 找浏览器窗口/tab（浏览器窗口会返回 `browserTab` id）
2. `snapshot` / `accessibility_tree` 带 `browserTab` → 拿页面元素 id 与视口信息
3. `screenshot` 带 `browserTab` → 页面像素（不影响系统光标）

### 做
- `click` / `set_value` / `type_text` / `keypress` / `scroll`，带 `elementId`（页面元素 id，如 `t1a2b:57`）
- 新页面：`set_value` 传 `elementId="new-tab"`, `value="<url>"`
- **不要**用桌面坐标点网页（除非 CDP 不可用且用户同意）

### 验
- 再次 `snapshot`/`accessibility_tree` 看目标元素是否出现/消失
- 或 `screenshot` 视觉确认

### Electron / WebView2 桌面应用（用 Web 技术写的本地应用）

- 判据：`list_windows` 里 `className` 是 `Chrome_WidgetWin_1`（Electron）、或 WebView2 / Tauri 的宿主窗口
- **能开调试端口就当网页测**：`electron.exe <appDir> --remote-debugging-port=<port> --user-data-dir=<临时目录>`，
  渲染进程的 CDP 原语与网页完全一致（实测定位 0.7ms 级、页面像素截图、后台执行不抢焦点）
- 原生外壳（菜单、标题栏、托盘、文件对话框、主进程 IPC）CDP 够不到，仍走本地通道
- 开不了端口时按「本地应用」通道：UIA 定位 + 前台 SendInput + 窗口截图
- **提权应用的坑**：跨完整性级别 UIA 只返回窗口骨架（实测 3 个节点），本地通道基本不可测
- 数据、DPI 陷阱与判定树见 [`web-vs-electron.md`](web-vs-electron.md)

---

## C. 本地应用窗口 — computer-use 插件（UIA / 截图 / SendInput）

> 需要先安装市场插件 `dsh-computer-use-win`（`dsh plugin add dsh-computer-use-win`，或插件管理里搜索安装）。
> **状态**：✅ 已端到端验证（2026-11-12，「Windows 设置」冒烟 1 轮，5 条记录全通过）。

### 开工前
1. `windows_computer_use_list_windows` → 找目标 `nativeWindowHandle`；**先确认不是僵尸窗口**：
   同名但 `accessibility_tree` 返回 `nodeCount` 极少 / `targetUnresponsive` 的 `ApplicationFrameWindow`
   会让应用启动失败、激活挂起（实测踩坑）→ `close_window` 关掉再启动。
2. 启动应用优先用 `launch_app`：Win32 程序给 `C:\Windows\System32\xxx.exe`；
   UWP/商店应用给 `C:\Windows\explorer.exe` + 参数 `shell:AppsFolder\<AppUserModelID>`
   （AppID 用 `Get-StartApps` 查）。`ms-settings:` 这类 URI 不能直接当 `target`。
3. `activate_window` 置前；窗口可见时截图才可靠。

### 看
1. `accessibility_tree`（`nativeWindowHandle`）→ 拿树与 `elementId`
2. `find`（`query` 用**可见文本**，如「系统」「查找设置」）→ 精确 `bounds` + `elementId`
3. `screenshot`（`nativeWindowHandle`）→ 通常 `printwindow` 出图，用于视觉兜底与留档

### 做
- `click`：`elementId` 优先；**UWP / Chromium 内容必须 `dispatch:'foreground'`**——
  默认后台消息会被静默忽略（表现为截图哈希与上一步完全相同）
- 输入：先点进输入框并确认 `hasKeyboardFocus=true`，再 `type_text`（非 Win32 编辑框走剪贴板粘贴）
- 清空：`keypress` `ctrl+a` → `delete`（UWP 编辑框实测有效）
- 其他：`set_value` / `keypress` / `drag` / `scroll`

### 留档
```powershell
# 插件截图拿到 png 路径后，归档为规范名 N-stepi.png
uitest.ps1 step   -Dir <归档目录> -Channel 本地应用 -Run N -Index i -Path <插件 png 路径>
uitest.ps1 result -Dir <归档目录> -Run N -Index i -Title ... -Expect ... -Actual ... -Ok
uitest.ps1 report -Dir <归档目录>
```

### 验
- UIA 状态变化（`find` 命中预期文本、`hasKeyboardFocus` / `value` 变化）
- 或截图对比（内容没变时截图哈希完全相同，是"操作未生效"的强信号）

### 限制（务必提前告知用户）
- **UIPI**：DSH 权限 < 目标窗口权限时无法注入（管理员运行的应用会失败）。解决：目标程序用普通权限重启，或提高 DSH 权限。
- 坐标为**屏幕物理像素**，受多屏/DPI 影响；用插件返回的 `bounds`，不要自己换算。
- 截图依赖窗口可见（PrintWindow 对部分 GPU 渲染窗口返回空白，会回退屏幕截取）。
- 目标进程若在别的用户会话下，`Get-Process` 看不到它；只能靠窗口标题 / UIA 判断状态。

---

## D. 回退决策树

```
用户指定通道
   ├─ 投屏 → adb 可用? ──是──> 用 adb（首选）
   │                     └否─> 用户同意? ──是─> 插件坐标点击
   │                                        └否─> 停止并报告
   ├─ Web  → browser lane 可用? ──是──> CDP
   │                             └否─> 询问用户是否改用本地窗口方案
   ├─ Electron/WebView2 → 能开 --remote-debugging-port? ──是──> 当网页测（CDP，渲染进程）
   │                                                    └否─> 本地通道（提权则报告不可用）
   └─ 本地 → 插件已装? ──是──> UIA（已验证；UWP 内容用 foreground 点击、先清僵尸窗口）
                        └否─> 提示安装插件；用户拒绝则停止
```

任何一次"通道不可用"都要**明确报告原因**（设备未授权 / 插件未装 / UIPI 拒绝 / 元素找不到），
不要静默换方案，也不要重复同一失败的调用超过 2 次。
