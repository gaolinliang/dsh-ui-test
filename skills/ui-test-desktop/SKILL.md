---
name: ui-test-desktop
description: 对投屏窗口（Android/scrcpy）、Web 网页、本地桌面应用执行自然语言 UI 测试：逐步点击/输入/滑动、每步留档截图、多轮重复、汇总成功率并输出归档目录。当用户要求"在 XXX 应用测试 XXX 功能，测试 X 次"或需要 UI 回归留档时使用。
whenToUse: 用户要求对一个窗口/应用跑 UI 测试用例（含点击、文本输入、滑动、预期结果），需要分步截图留档、多轮重复和成功率汇总时。
---

# 桌面 UI 测试（分步 · 留档 · 汇总）

本技能把一句自然语言用例变成可复现的测试序列，并把每步证据落到归档目录。

## 0. 开工前必须确认（缺一项就停下来问）

1. **目标**：应用/窗口名称（投屏通道还需窗口标题或设备序列号）
2. **用例**：分步骤描述，每步 = 操作 + 预期结果
3. **次数**：重复测试多少轮
4. **通道**：用户指定「投屏 / Web / 本地应用」

> 通道**不要替用户猜**。用户没说就明确问："这次走投屏、Web 还是本地应用窗口？"
> 通道确定后如需回退（例如投屏 adb 不可用），先说明原因并征得同意，再换通道。

## 1. 通道路由

> **版本状态**：v0.1 已端到端验证：「投屏」通道、「本地应用」通道（2026-11-12，Windows 设置冒烟 ×1 轮）；
> 「Electron/WebView2 桌面应用」做了 CDP vs 本地通道对照实验（2026-11-27，见 `references/web-vs-electron.md`）；
> 「Web」为实验性支持（TODO，尚未在本机验证）。

| 用户指定 | 主通道 | 备用 |
|---|---|---|
| 投屏 | **adb**（`scripts/uitest.ps1`） | computer-use 插件（坐标点击）→ 仍不行则停止并报告 |
| Web | DSH 内置 browser lane（CDP） | 本地窗口 + 插件 |
| 本地应用 | computer-use 插件（UIA 定位 / 前台点击 / PrintWindow 截图），已验证 | 坐标点击 → 仍不行则停止并报告 |
| Electron / WebView2 | 能开 `--remote-debugging-port` → 当网页测（CDP）；否则按本地应用通道 | 本地通道 → 仍不行则停止并报告 |

细节见 `references/channels.md`；Electron 类应用的判定与实测数据见 `references/web-vs-electron.md`。

**投屏通道的前置检查**：
```
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/uitest.ps1 devices
```
无 `device` → 请用户连接设备/开启 USB 调试，不要静默换方案。

**本地应用通道的前置检查**：
- 插件可用：能调用 `windows_computer_use_*`，`list_windows` 有返回；
- 目标窗口可见（截图依赖可见性），且**不是僵尸窗口**：`list_windows` 里同名却 UIA 树为空/无响应的 `ApplicationFrameWindow` 会让应用启动失败或激活挂起 → 先 `close_window` 再启动；
- 目标若以管理员运行，会因 UIPI 无法注入 → 请用户改用普通权限启动。

## 2. 创建归档

```
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/uitest.ps1 newrun -Case "<用例名>" -Channel 本地应用 [-Dir <父目录>]
```
命令 **stdout 即归档目录绝对路径**，后续所有 `-Dir` 都用它。
默认父目录：当前工作目录下 `ui-test-runs/`。

> 非投屏通道务必显式带 `-Channel 本地应用`（或 `Web`）：默认值是 `投屏`，会去解析 adb。

## 3. 每轮测试（N = 1..次数）

1. **复位**：`stop -Package <包名>`（若已知包名）或 `home`，回到初始状态
2. **初始截图**：`step -Dir <dir> -Run N -Index 0`
3. **逐步执行**（i = 1,2,...）：
   a. `find -Text/-Desc/-Class` 拿精确 `bounds` + `center`；**禁止靠截图估坐标**
   b. 动作：`tap` / `text` / `key` / `swipe`
   c. `wait -WaitMs 800`（或轮询 `state` 直到界面稳定）
   d. **结果截图**：`step -Dir <dir> -Run N -Index i`
   e. `result -Dir <dir> -Run N -Index i -Title "..." -Expect "..." -Actual "..." -Ok`（失败用 `-Fail`）
   f. 失败则**立即停止本轮**，开始下一轮（不要带病继续，避免误判后续步骤）
4. 每轮结束无需额外命令，`report` 会按 run 分组。

> **本地应用通道的等价做法**：
> - 复位 = 激活目标窗口（`activate_window`）并回到用例起点，没有 adb 的 `home`/`stop`；
> - 定位 = 插件 `find` / `accessibility_tree` 拿 `elementId`（不信截图估坐标）；
> - 截图 = 插件 `screenshot`（带 `nativeWindowHandle`，通常 `printwindow` 出图）拿到 png 路径，再
>   `step -Dir <dir> -Run N -Index i -Channel 本地应用 -Path <png>` 归档成 `N-stepi.png`；
> - `result` / `report` 与投屏通道完全一致。

## 4. 留档命名（严格）

```
<归档目录>/
  meta.json
  results.jsonl
  record.md
  N-step0.png   ← 第 N 轮初始状态
  N-step1.png   ← 第 N 轮第 1 步结果
  N-step2.png   ← ...
```

## 5. 汇总与交付

```
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/uitest.ps1 report -Dir <dir>
```
生成 `record.md`：每轮结果总览表 + 失败原因（仅当有失败）+ 成功率。

**最终回复必须包含**：归档目录绝对路径 + 成功率 + （若有失败）失败步骤与原因。
不要把逐轮明细全部贴进对话，让用户打开 `record.md` 看。

## 6. 铁律（都是踩过的坑）

1. **BACK 会退出应用**：收键盘前先确认输入法状态；`state` 输出的 `imeShown=true` 才按 `key -Keys 4`。
2. **键盘会顶起表单**：输入完先收键盘，再点下一个控件；否则按静态坐标会点空。
3. **切输入框用 TAB**：`key -Keys 61` 比按坐标点更稳；清空用 `key -Keys 123`（到行尾）+ 若干 `67`（删除）。
4. **应用会恢复上次输入内容**：每轮开始前清空输入框，否则会拼成 `adminadmin`。
5. **自绘页面 `text` 为空**：定位时同时看 `content-desc`；`find -Desc` 失败再退回 `-Class` 或截图视觉。
6. **坐标一律设备像素**：来自 `find` 的 `bounds` 中心，不用截图缩放换算。
7. **省 token**：每步只 `find` 一次；只读脚本输出的匹配项，不要 dump 全量 XML。
8. **不猜状态**：每步之后必须有一次明确观测（`step` 截图或 `find` 命中）才写 `result`。
9. **后台点击对 UWP/Chromium 内容无效**：`click` 默认走后台消息会被忽略（截图哈希不变），改 `dispatch:'foreground'` 重试一次；输入类操作要等 `hasKeyboardFocus=true` 再 `type_text`。
10. **僵尸窗口先清理**：同名但 UIA 为空/无响应的窗口会让应用启动失败或激活挂起（`SystemSettings` 实测踩坑）。先 `close_window`，再启动并重新 `list_windows` 确认拿到新的内容窗口。
11. **截图依赖可见性**：窗口 `screenshot`（`nativeWindowHandle`）通常 `printwindow` 出图；若返回空白/全黑，改用桌面截图或先 `activate_window`。

## 7. 脚本速查

| 命令 | 用途 |
|---|---|
| `devices` | 列出在线设备 |
| `newrun -Case -Channel` | 建归档目录（输出路径；非投屏通道必须带 `-Channel`） |
| `state` | 前台应用 / 输入法 / 输入框 |
| `find -Text/-Desc/-Class` | 定位，输出 bounds+center |
| `tap -Text/-Desc/-X -Y` | 点击 |
| `text -Value` | 输入文本 |
| `key -Keys 61,123,67` | 按键（逗号分隔） |
| `swipe -From "x,y" -To "x,y" -Ms` | 滑动 |
| `step -Dir -Run -Index [-Channel 本地应用 -Path x.png]` | 截图 `N-stepi.png`（本地/Web 通道用 `-Path` 归档插件截图） |
| `home` / `stop -Package` | 回桌面 / 退出应用 |
| `wait -WaitMs` | 等待界面稳定 |
| `result ...` | 追加一条步骤结果 |
| `report -Dir` | 生成 record.md + 成功率 |

公共参数：`-Channel 投屏|Web|本地应用`（默认投屏）、`-Adb <adb.exe>`（默认自动探测）、`-Serial <序列号>`（多设备时必填）。
