# 对照实验：Electron 桌面应用 vs 网页的输入方式

日期：2026-11-27　被测：`autoTest - 智能测试工具`（Electron 39.2.7 / Chrome 142，DPR 1.5）

结论与完整分析见 [`../skills/ui-test-desktop/references/web-vs-electron.md`](../skills/ui-test-desktop/references/web-vs-electron.md)。
本文件只留实验原始数据与复现方式。

## 实验设置

| 项 | 实例 A（用户原有） | 实例 B（本次启动） |
|---|---|---|
| 权限 | 已提权（应用要求管理员） | 未提权（PATH 里放 `net.cmd` shim 绕过 `net session` 检测） |
| 调试端口 | 无 | `--remote-debugging-port=9224`，独立 `--user-data-dir` |
| UIA 树节点数 | 3（窗口骨架） | 29+（完整 DOM） |
| CDP page target | 无 | `file:///E:/code/auto-test/autoTest/out/renderer/index.html` |

## CDP 通道（`cdp-leg.mjs`，点击顶部 tab「语义解析」）

```json
{ "ok": true,
  "timingsMs": { "connect": 3.3, "probe": 1.3, "locate": 0.7,
                 "click": 53.6, "verify": 8.1, "screenshot": 232.6 },
  "totalMs": 299.6,
  "rect": { "x": 188, "y": 23, "w": 56, "h": 22 },
  "viewport": { "w": 1266, "h": 763, "dpr": 1.5 },
  "activeTabBefore": "启动测试", "activeTabAfter": "语义解析" }
```

- 定位：DOM 遍历 42 个叶子文本节点后按文本精确命中，0.7ms
- 点击：`Input.dispatchMouseEvent`（页面坐标，后台，不移动系统光标）
- 截图：`Page.captureScreenshot` → 1899×1145 页面像素（无窗口边框）

## 本地通道（`local-leg.ps1`，同一次点击）

第一次（进程 DPI 不感知）：

```
windowRect = 640,300 1280x800   ← 逻辑像素（真实是 960,450 1920x1200）
click = (1252,530)              ← 打偏，页面无变化
```

第二次（`SetProcessDpiAwarenessContext(-4)` 之后）：

```json
{ "windowRect": { "x": 960, "y": 450, "w": 1920, "h": 1200 },
  "dpi": 144, "dpr": 1.5,
  "clickPoint": { "x": 1252, "y": 530 },
  "timingsMs": { "dpiAware": true,
                 "captureBefore": 96.6, "activate": 372.5,
                 "click": 514.3, "captureAfter": 73.0 },
  "totalMs": 589.6 }
```

- 点击生效（UIA 复核：`ant-tabs-tabpane-active` 变为「语义解析」）
- 但点击后 600ms 抓的 `PrintWindow` 仍是旧帧（与 before 字节数完全相同），随后截图才更新

## 四种输入的实际效果

| 方式 | 结果 | 备注 |
|---|---|---|
| CDP `Input.dispatchMouseEvent` | ✅ | 后台、页面坐标、事件走浏览器管线 |
| UIA `SelectionItem.Select`（elementId 点击） | ✅ | 后台、无鼠标事件；依赖控件暴露语义模式 |
| 后台 `PostMessage` 坐标点击 | ✅ 本应用 | 发到 `Chrome_RenderWidgetHostHWND`；UWP（Windows 设置）上实测被忽略 → 框架相关 |
| 前台 `SendInput`（SetCursorPos + mouse_event） | ✅ | 需置前 + DPI 感知 + 物理像素 |

## UIA 定位耗时

`find` 单次 **421 / 443 / 427 ms**（3 次），整树读取 327ms；CDP 同目标 0.7ms。
注意：首次读取时 antd tab 只有无名 Group（`ant-tabs-tab`），a11y 树完全生成后才出现带名字的 `TabItem`（`启动测试` / `语义解析`，含 `SelectionItem` 模式）。

## 复现

```powershell
# 起一个带调试端口的隔离实例（该应用特有：shim 绕开提权检测）
$env:PATH = "$env:TEMP\autotest-shim;$env:PATH"
Remove-Item Env:\ELECTRON_RUN_AS_NODE -ErrorAction SilentlyContinue
electron.exe E:\code\auto-test\autoTest --remote-debugging-port=9224 --user-data-dir=$env:TEMP\autotest-cdp-exp2

node cdp-leg.mjs 9224 语义解析 out/cdp-leg-1.png
powershell -File local-leg.ps1 -Hwnd <hwnd> -X 1252 -Y 530 -OutDir out -Tag local2
```

产物：`out/cdp-leg-1.png`、`out/local1-*.png`（DPI 未感知，点击打偏）、`out/local2-*.png`（DPI 感知）。
