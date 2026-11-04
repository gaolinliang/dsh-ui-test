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

---

## C. 本地应用窗口 — computer-use 插件（UIA / 截图 / SendInput）

> 需要先安装市场插件 `dsh-computer-use-win`（`dsh plugin add dsh-computer-use-win`，或插件管理里搜索安装）。

### 看
1. `windows_computer_use_list_windows` → 找目标窗口 `nativeWindowHandle` / `processId`
2. `windows_computer_use_activate_window`（需要操作时先置前）
3. `windows_computer_use_accessibility_tree` 或 `find`（带 `query`）→ 拿 `elementId`
4. `windows_computer_use_screenshot`（`nativeWindowHandle`）→ 视觉兜底

### 做
- `windows_computer_use_click`（`elementId` 优先；无控件时用 `x/y` 屏幕坐标）
- `windows_computer_use_set_value` / `type_text` / `keypress` / `drag` / `scroll`

### 验
- UIA 状态变化（`accessibility_tree` 再读）
- 或截图对比

### 限制（务必提前告知用户）
- **UIPI**：DSH 权限 < 目标窗口权限时无法注入（管理员运行的应用/投屏窗口会失败）。解决：目标程序用普通权限重启，或提高 DSH 权限。
- 坐标为**屏幕物理像素**，受多屏/DPI 影响；用插件返回的 `bounds`，不要自己换算。
- 截图依赖窗口可见（PrintWindow 对部分 GPU 渲染窗口返回空白，会回退屏幕截取）。

---

## D. 回退决策树

```
用户指定通道
   ├─ 投屏 → adb 可用? ──是──> 用 adb（首选）
   │                     └否─> 用户同意? ──是─> 插件坐标点击
   │                                        └否─> 停止并报告
   ├─ Web  → browser lane 可用? ──是──> CDP
   │                             └否─> 询问用户是否改用本地窗口方案
   └─ 本地 → 插件已装? ──是──> UIA
                        └否─> 提示安装插件；用户拒绝则停止
```

任何一次"通道不可用"都要**明确报告原因**（设备未授权 / 插件未装 / UIPI 拒绝 / 元素找不到），
不要静默换方案，也不要重复同一失败的调用超过 2 次。
