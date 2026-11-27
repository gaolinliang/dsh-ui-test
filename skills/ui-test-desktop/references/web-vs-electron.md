# Web 技术桌面应用（Electron / WebView2）与网页：能不能用同一套输入？

结论先行：**"同一套输入"在三个不同层级上有三个答案。**

| 层级 | 网页 | Electron 桌面应用 | 说明 |
|---|---|---|---|
| 页面协议（CDP `Input.*`） | ✅ 首选 | ⚠️ 只有能开 `--remote-debugging-port` 时可用 | 走浏览器输入管线、事件受信任；后台、不抢焦点 |
| 无障碍动作（UIA Invoke/SelectionItem） | 不适用 | ✅ 可用（**前提：应用未提权、且 a11y 可用**） | 直接触发语义动作，不发鼠标事件 |
| 操作系统输入（SendInput / PostMessage） | 能用但脆 | ✅ 可用（需前台、需 DPI 处理） | 真实输入路径；坐标依赖窗口位置与缩放 |
| 原生外壳（菜单/标题栏/托盘/文件对话框/主进程） | N/A | ❌ 只有 OS/UIA 能碰 | CDP 永远够不到 |

因此：**想用"完全一样的方式"，只有 OS 输入这一层成立，而它是最不稳的一层。**
真正推荐的路线是「能开调试端口就当网页测」，把 Electron 降级成网页；做不到才退回本地通道。

---

## 实测环境（2026-11-27）

- 被测应用：`autoTest - 智能测试工具`（`E:\code\auto-test\autoTest`，electron-vite + React 19 + Ant Design 6）
- 运行时：Electron 39.2.7 / Chrome 142 / `dpr = 1.5`（144 DPI，窗口 1920×1200 物理像素）
- 实例 A：用户原有实例，**已提权**（`isAdmin()` 用 `net session` 探测，未提权会弹框要求 UAC）
- 实例 B：本次实验启动，**未提权** + `--remote-debugging-port=9224` + 独立 `--user-data-dir`
  （用 PATH 里的 `net.cmd` shim 让它跳过提权框，仅为测试手段，不修改应用代码）

## 实测结果

| 观测项 | 实例 A（提权） | 实例 B（未提权） |
|---|---|---|
| UIA 树 | **3 个节点**，只有窗口 + `Chrome Legacy Window` 空壳 | **29+ 节点**，完整 DOM：`ant-tabs-tab`、按钮文案、`下一步` disabled 状态 |
| 能否定位到控件 | ❌ 不能（跨完整性级别 UIA 只给窗口骨架，等同 UIPI） | ✅ 能（`find` 命中 `TabItem`「语义解析」，带 `SelectionItem` 模式） |
| CDP 调试端口 | ❌ 未监听（无法事后打开） | ✅ `/json/list` 返回 page target |
| 驱动方式 | 无法自动化 | CDP / UIA 动作 / 后台消息 / 前台 SendInput 四种均生效 |

### 同一次操作（点击顶部 tab「语义解析」）的耗时

| 步骤 | CDP 通道 | 本地通道（OS 输入） |
|---|---|---|
| 建立控制 / 准备 | `Runtime.enable` 3.3 ms | —— |
| 定位控件 | DOM 查询 **0.7 ms**（遍历元素后按文本精确命中） | UIA `find` **~420 ms**（3 次：421/443/427 ms）；整树读取 327 ms |
| 派发点击 | `Input.dispatchMouseEvent` **53.6 ms** | `SetCursorPos` + `mouse_event` **514 ms** |
| 置前（唤醒窗口） | 不需要（后台） | `SetForegroundWindow` + 等待 **372.5 ms** |
| 验证 | DOM 轮询 **8.1 ms** | UIA 读树/查询 **~420 ms** |
| 截图 | `Page.captureScreenshot` **232.6 ms**（页面像素 1899×1145） | PrintWindow **96.6 / 73 ms**（窗口像素 1920×1200，含边框） |

> 结论：**精度和稳定性差一个数量级，而不是差在"点得动点不动"**。本地通道能点动，但定位慢、依赖坐标、必须前台。

### 四种输入在本应用上的效果（可信度从高到低）

1. **CDP `Input.dispatchMouseEvent`** ✅ 生效，页面坐标，窗口不需要在前台，不移动系统鼠标
2. **UIA `SelectionItem.Select`**（无障碍动作）✅ 生效，后台执行；不产生鼠标事件，依赖控件暴露语义模式
3. **后台 `PostMessage` 坐标点击** ✅ 在本应用生效（发到 `Chrome_RenderWidgetHostHWND`）
   —— 但**不要写成通例**：同一台机器上 UWP（Windows 设置）就完全忽略后台点击，是否生效取决于框架
4. **前台 `SendInput`** ✅ 生效，但必须：窗口置前 + **进程 DPI 感知 + 物理像素坐标**

## 三个真实踩到的坑（都能让用例"看起来通过/失败"而其实测错了对象）

### 1. DPI 混淆：1920×1200 的窗口被读成 1280×800

同一份点击脚本：

- 进程 **DPI 不感知**：`GetWindowRect` 返回 1280×800（逻辑像素），按此坐标 `SetCursorPos` → 系统再缩放一次 → **点击打偏，页面毫无反应**；
- 进程声明 `SetProcessDpiAwarenessContext(-4)`（per-monitor v2）：同一窗口读到 1920×1200，坐标直接可用。

判据：`dpr = 1.5` 的机器上，若窗口宽度 × dpr ≠ 实际截图宽度，就是这个问题。
规避：坐标一律用**物理像素**（插件返回的 `bounds`、UIA 的 `boundingBox`），截图和点击都要来自 DPI 感知的进程。

### 2. 提权 = 两条通道同时断

该应用本身要求管理员权限（要捕获别人的窗口、注入输入）。于是：

- 提权后的实例：UIA 只返回窗口骨架（跨完整性级别被限制），**连定位都做不到**；
- 也没有调试端口可用（要提权 + 加参数启动，通常还得过 UAC）；
- 结果：**本地通道和 CDP 通道一起失效**。

对这类应用只有三条出路：以普通权限启动（多数业务应用可以）、应用侧加测试钩子、或在 CI 里用提权 runner 并接受只能跑原生层用例。

### 3. 截图可能拿到旧帧，OCR 对中文界面不可靠

- 点击后 600 ms 抓 `PrintWindow`，两张图的字节数完全一致（旧帧）；同一时刻 UIA/DOM 已经显示新页面 →
  **交互后不要只凭截图判定**，要么等 UI 稳定信号（DOM/UIA 变化），要么多抓几次。
- 插件 OCR 对这套中文 UI 输出乱码（`步 驟 1 / 3 ： 寻 入 瀏 這 用 例`），`matched=[]` →
  没有 a11y 的 Electron 应用只能靠**截图 + 视觉**定位，无法纯脚本化。

## 通道判定（建议写进 skill）

```
目标
 ├─ 浏览器页面（有 URL / 受管 tab）        → Web 通道（CDP）
 ├─ class = Chrome_WidgetWin_1（Electron / WebView2 / Tauri）
 │    ├─ 能用 --remote-debugging-port 起？   → 当网页测（CDP 原语与网页一致）
 │    │                                   └─ 原生外壳（菜单/标题栏/对话框/托盘）另走本地通道
 │    ├─ 不能，但进程未提权                 → 本地通道：UIA 定位 + 前台点击 + 截图
 │    └─ 已提权                             → 两条都不可用，先请用户以普通权限重启 / 加测试钩子
 └─ 其它 Win32 / UWP                       → 本地通道
```

## 复现

```powershell
# 1) 启动一个带调试端口的隔离实例（Electron 应用通用的测试姿势）
$env:PATH = "$env:TEMP\autotest-shim;$env:PATH"   # 该应用特有：绕开 net session 提权检测
Remove-Item Env:\ELECTRON_RUN_AS_NODE -ErrorAction SilentlyContinue
electron.exe <appDir> --remote-debugging-port=9224 --user-data-dir=$env:TEMP\autotest-cdp

# 2) CDP 通道：定位→点击→验证→截图，输出各步耗时
node experiments/cdp-leg.mjs 9224 语义解析 out/cdp-leg-1.png

# 3) 本地通道：PrintWindow 截图 + 置前 + SendInput 点击（含 DPI 感知）
powershell -File experiments/local-leg.ps1 -Hwnd <hwnd> -X <screenX> -Y <screenY> -OutDir out -Tag local2
```

产物（`experiments/out/`）：`cdp-leg-1.png`（页面像素，无窗口边框）、`local2-before/after.png`（窗口像素，含边框）。

> 注意：`ELECTRON_RUN_AS_NODE=1` 若被继承，`electron.exe` 会以纯 Node 运行并报
> `Cannot read properties of undefined (reading 'isPackaged')`。起 Electron 应用测试实例前先清掉它。
