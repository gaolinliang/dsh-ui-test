# dsh-ui-test

> 给 **DeepSeek Harness（DSH）** 的 UI 自动化测试技能包：一句话描述用例，自动分步点击/输入、逐步截图、多轮回归并汇总成功率。

安装后，你只需要说：

> 我要在「DemoApp」测试「登录 → 进主页 → 退出登录」功能，测试 3 次，通道：投屏

DSH 会自己定位控件、执行操作、每步截图，最后交出**归档目录 + 成功率**。

---

## ✨ 特性

- **自然语言驱动**：说清「目标 + 分步用例 + 次数 + 通道」即可，无需写脚本
- **每步留档**：`N-stepi.png` 截图 + `record.md` 结果总览
- **多轮回归**：支持测试 N 次，自动统计成功率
- **失败可追溯**：记录失败步骤与原因（全通过时不写）
- **低 token**：定位只输出命中项，不把整棵 UI 树塞进上下文
- **可分享**：纯文本技能包 + PowerShell 脚本，无编译依赖

## 📦 安装

### 方式一：全局安装（推荐，对本机所有项目生效）

```powershell
git clone https://github.com/<your-account>/dsh-ui-test.git
cd dsh-ui-test
powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1
```

安装到 `%DSH_HOME%\skills\ui-test-desktop`（通常是 `C:\Users\<你>\.dsh\skills\`）。

### 方式二：只装到某个项目

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1 -Project "E:\your-workspace"
```

安装到 `<项目>/.dsh/skills/ui-test-desktop`，只在该项目内可见。

### 方式三：手动

把 `skills/ui-test-desktop/` 整个目录复制到 `%DSH_HOME%\skills\` 下即可。

> DSH 会监听技能目录，**无需重启**；新会话或下一步就能在技能目录里看到 `ui-test-desktop`。

### 卸载

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\uninstall.ps1
```

## ✅ 前置要求

| 项 | 说明 |
|---|---|
| DSH | 任意桌面版 |
| PowerShell | Windows PowerShell 5.1 或 PowerShell 7 均可 |
| 投屏通道 | `adb`（scrcpy 自带或 platform-tools）；设备已开启 USB 调试并授权 |
| 本地应用通道 | 插件 `dsh-computer-use-win`（插件管理里搜索安装） |
| Web 通道 | DSH 内置 browser lane，无需额外安装 |

## 🚀 使用

用自然语言说清四要素：

1. **目标**：应用/窗口名称
2. **用例**：分步描述（每步 = 操作 + 预期结果）
3. **次数**：重复测试多少轮
4. **通道**：`投屏` / `Web` / `本地应用`（未说明时，DSH 会主动询问）

示例：

> 我要在「DemoApp」测试以下功能，测试 2 次，通道：投屏
> 1. 在系统首页点击 DemoApp 图标，预期进入登录页
> 2. 用户名输入 admin、密码输入 admin123，点击登录，预期进入主页
> 3. 点击右上角「退出登录」，预期回到登录页
> 4. 退出应用，预期回到系统主页

## 📁 产出

```
<归档目录>/
  record.md          # 每轮结果总览 + 失败原因（仅当有失败）+ 成功率
  results.jsonl      # 每步原始记录（机器可读）
  meta.json          # 用例名 / 通道 / 设备 / 开始时间
  1-step0.png        # 第 1 轮初始状态
  1-step1.png        # 第 1 轮第 1 步结果
  2-step0.png        # 第 2 轮初始状态
  ...
```

命名规则：`N-stepi.png`，`N` = 第几轮测试，`i` = 步骤序号（0 = 初始状态）。

示例见 [examples/record.example.md](examples/record.example.md)。

## 🧭 通道支持

| 通道 | 状态 | 说明 |
|---|---|---|
| 投屏（Android / scrcpy） | ✅ 已端到端验证 | adb：定位、点击、输入、滑动、退出、截图 |
| Web 网页 | ⚠️ 实验性（TODO） | 走 DSH 内置 browser lane（CDP） |
| 本地应用 | ⚠️ 实验性（TODO） | 需安装 `dsh-computer-use-win`；受 UIPI 限制 |

## 📂 目录结构

```
dsh-ui-test/
├── install.ps1                          # 全局/项目级安装
├── uninstall.ps1                        # 卸载
├── examples/
│   └── record.example.md                # 输出样例
├── skills/
│   └── ui-test-desktop/
│       ├── SKILL.md                     # 技能主文档
│       ├── references/
│       │   └── channels.md              # 三条通道的做法与回退
│       └── scripts/
│           └── uitest.ps1               # adb 原语封装
├── LICENSE
└── README.md
```

## 🛠 常见问题

| 现象 | 处理 |
|---|---|
| `NO_DEVICE` | 设备未连接/未授权：`adb devices` 查看，手机上允许 USB 调试 |
| `NOT_FOUND` | 目标可能在别的桌面页或需要滚动；先截图确认，或改用 `-Desc` / `-Class` |
| `uiautomator dump 失败` | 页面正在动画或为安全窗口；稍等重试，或改用截图 + 坐标 |
| 点击无反应（投屏） | 优先 `find` 定位再点；确认坐标是设备像素 |
| 本地窗口点击被拒（UIPI） | 目标以管理员运行；改普通权限，或提高 DSH 权限 |
| 输入串到上一个框 | 键盘顶起表单：输入后先收键盘，再用 TAB 切框 |
| 应用被误关闭 | `BACK` 在键盘未弹出时会退出应用；先看 `state` 的 `imeShown` |

## 📄 License

本项目采用 [MIT License](LICENSE) 开源：可自由使用、修改、分发，保留版权声明即可。

仓库内示例仅用于演示输出格式，不含任何真实业务数据。
