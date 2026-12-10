<div align="center">

# WinScan

**离线 · 免安装 · 不联网的 Windows 硬件与软件信息采集器**

现在有了 **WPF 桌面版**：深色科技主题、可视化进度、历史记录持久化、两次扫描对比、跨设备汇总。采集引擎仍是那套 ~3200 行 PowerShell 脚本，桌面版以子进程调起它，不重写。

[![Platform](https://img.shields.io/badge/platform-Windows%2010%20%7C%2011-0078D6?logo=windows&logoColor=white)](#运行要求)
[![PowerShell](https://img.shields.io/badge/PowerShell-5.1%2B-5391FE?logo=powershell&logoColor=white)](#运行要求)
[![.NET](https://img.shields.io/badge/.NET-8.0-512BD4?logo=dotnet&logoColor=white)](#桌面版)
[![License](https://img.shields.io/badge/license-MIT-green.svg)](#许可证)
[![Version](https://img.shields.io/badge/version-1.1.0-blue.svg)](#)
[![Offline](https://img.shields.io/badge/network-not%20required-lightgrey.svg)](#隐私与安全)

</div>

---

> [!IMPORTANT]
> **本工具仅用于对自己拥有所有权、或已获得明确书面授权的设备进行信息查询。**
> 请勿在未经许可的电脑上运行。使用前请阅读文末完整的[免责声明](#免责声明)。

## 简介

WinScan 是一个 Windows 信息采集工具，面向装机验收、二手设备核验、IT 资产盘点、远程排障前摸底等场景。

它有两种形态：

| 形态 | 适合谁 | 入口 |
| --- | --- | --- |
| **PowerShell 脚本版**（原 v1.0.0） | U 盘巡检、计划任务、批量脚本调用 | `run.bat` / `collector.ps1` |
| **WPF 桌面版**（v1.1.0 新增） | 日常使用、可视化操作、历史对比 | `WinScan.exe`（安装包） |

两者共用同一个采集引擎 `collector.ps1`，生成同样的报告文件（HTML / JSON / CSV / Agent Markdown）。

## 功能特性

### 采集引擎（两种形态共用）

- **开箱即用**：拷进 U 盘 → 双击 `run.bat` → 读报告，无需安装、无需配置环境
- **离线运行**：全程不联网、不上传、不调用任何云服务
- **报告友好**：HTML 单文件，带目录导航、关键字过滤、打印样式
- **多机汇总**：每次运行自动向 `inventory.csv` 追加一行，天然适合批量巡检
- **隐私可控**：内置脱敏开关，可隐藏序列号、用户名、网络信息
- **规则可扩展**：AI 软件识别关键词、杀毒软件关键词全部外置在 `config.json`
- **优雅降级**：WMI 查询失败只记录警告，不影响其余项目

### WPF 桌面版（v1.1.0 新增）

- **深色科技主题**：深蓝黑底 + 青绿点缀，自定义控件样式，不套现成 UI 库
- **可视化采集控制**：模式选择（完整/快速）、脱敏开关、输出目录浏览，一键开始/停止
- **实时进度**：步骤列表逐项点亮（运行中脉冲动画）、运行日志滚动、已用计时器
- **采集动效**：logo 青绿扫描线扫动、启动淡入
- **历史记录持久化**：SQLite 本地数据库，搜索、打开历史报告、打开报告目录、删除单条/清空全部
- **两次扫描对比**：任选两次记录，自动 diff 硬件规格、安全项、已装软件（新增/移除/版本变化）
- **跨设备汇总**：按主机名分组，每台取最近一次有效扫描，并行加载报告
- **设置页**：只读展示应用信息、config.json 路径、数据库路径，提供"打开"按钮

## 桌面版

### 系统要求

| 项目 | 要求 |
| --- | --- |
| 操作系统 | Windows 10 1809+ / Windows 11（x64） |
| 运行库 | .NET 8.0 Desktop Runtime（安装包会自动检测） |
| 权限 | **需要管理员身份运行**（app.manifest 已设 requireAdministrator），否则 SMART 健康、BitLocker 等信息缺失 |
| 网络 | 不需要 |

### 安装

1. 从 [Releases](https://github.com/KoBe-qwq/winscan/releases) 下载 `WinScan-Setup-1.1.0.exe`
2. 双击安装（会 UAC 提权），默认装到 `C:\Program Files\WinScan\`
3. 桌面 / 开始菜单自动创建快捷方式
4. 首次启动会请求管理员权限，允许后即可使用

### 使用

1. 在「采集」页选择模式（完整/快速）、是否脱敏、输出目录
2. 点「开始采集」，观察步骤进度和运行日志
3. 采集完成后，点「打开 HTML 报告」在浏览器中查看
4. 切到「历史」页查看所有历史扫描记录（自动持久化）
5. 切到「对比」页选两条记录，看硬件/安全/软件差异
6. 切到「汇总」页看所有主机的最近一次扫描清单

### 卸载

控制面板 → 程序和功能 → WinScan → 卸载。历史数据库和报告目录保留在 `%LocalAppData%\WinScan\`，如需彻底清除可手动删除该目录。

## 采集内容

| 模块 | 采集项 |
| --- | --- |
| 整机 | 厂商、型号、序列号、UUID、机箱类型、BIOS 版本与日期、主板厂商与型号 |
| 操作系统 | 名称、版本、内部版本号、安装日期、上次启动时间、运行时长、系统架构、激活状态、已安装补丁 |
| CPU | 型号、物理核心数、逻辑线程数、基准/最大频率、二级/三级缓存、插槽、虚拟化支持 |
| 内存 | 总容量、每根内存条的类型（DDR3/DDR4/DDR5/LPDDR）、频率、厂商、料号、容量 |
| 显卡 | 型号、显存（优先读注册表真实值）、驱动版本与日期、当前分辨率、刷新率 |
| 存储 | 物理磁盘型号、容量、介质类型（SSD/HDD/SCM）、总线类型（NVMe/SATA/USB）、健康状态；各分区容量、已用空间、使用率、文件系统、卷标；光驱 |
| 网络 | 网卡型号、连接类型（有线/无线）、MAC、IPv4/IPv6、网关、DNS、链路速率、DHCP 状态 |
| 安全 | 杀毒软件（名称、启用状态、病毒库时效）、防火墙各配置文件状态、Secure Boot、TPM 版本与状态、BitLocker 卷状态、UAC 级别 |
| 软件 | 已安装软件清单（名称/版本/发布者/安装日期）、Microsoft Store 应用、常见运行时（.NET、VC++、Java、Python、Node.js） |
| AI 软件 | 本地推理、对话助手、编程助手、图像/视频生成、语音处理、开发框架、AI Agent 等分类识别，附置信度与判断依据 |
| 外设 | 显示器型号与分辨率、电池健康度与循环次数、异常设备（带错误码）、开机启动项 |
| 日志 | 每一步的耗时、成功/失败状态、错误与警告明细，便于定位采集失败原因 |

## 运行要求（脚本版）

| 项目 | 要求 |
| --- | --- |
| 操作系统 | Windows 10 / Windows 11（完整支持）<br>Windows 7 SP1 / Windows 8.1（需先安装 [WMF 5.1](https://www.microsoft.com/download/details.aspx?id=54616)，部分项目降级） |
| PowerShell | 5.1 及以上（Win10/11 系统自带） |
| 权限 | 普通用户可运行；**建议以管理员身份运行**，否则 SMART 健康、BitLocker、部分 TPM 信息可能缺失 |
| 磁盘空间 | 约 1 MB（脚本 + 单次报告） |
| 网络 | 不需要 |
| 运行库 | 无，无需 .NET 安装包、无需 Python |

## 快速开始（脚本版）

### 方式一：U 盘即插即用（推荐）

1. 下载本仓库，把 `run.bat`、`collector.ps1`、`config.json` 三个文件放到 U 盘的同一个文件夹里
2. 把 U 盘插到目标电脑，双击 `run.bat`
3. 等待进度输出结束，按提示按回车退出
4. 打开输出目录中的 `report.html` 查看报告

### 方式二：命令行运行

```powershell
# 完整模式（默认）
powershell -NoProfile -ExecutionPolicy Bypass -File .\collector.ps1

# 指定输出目录并静默运行
powershell -NoProfile -ExecutionPolicy Bypass -File .\collector.ps1 -OutDir D:\Reports -Silent

# 快速模式 + 脱敏
powershell -NoProfile -ExecutionPolicy Bypass -File .\collector.ps1 -Mode Fast -Redact
```

## 项目结构

```
WinScan/
├── run.bat              # 脚本版双击启动器（纯 ASCII）
├── collector.ps1        # 采集主脚本（UTF-8 with BOM，~3200 行）
├── config.json          # 外置配置：隐私/输出/扫描开关、AI 与杀软识别规则
├── WinScan.App/         # WPF 桌面版（net8.0-windows，MVVM）
│   ├── MainWindow.xaml
│   ├── Themes/Theme.xaml        # 深色科技主题
│   ├── ViewModels/              # 主 VM、历史、对比、汇总、设置
│   ├── Views/                   # 历史页、对比页、汇总页、设置页
│   ├── Services/                # 采集子进程、SQLite 历史库、报告加载
│   └── Models/
├── installer/           # Inno Setup 安装包脚本（winscan.iss）
├── assets/logo/         # Logo 源文件（SVG + 多尺寸 PNG）
├── docs/images/         # README 截图
├── README.md
└── LICENSE
```

## 隐私与安全

- **不联网**：脚本和桌面版都没有任何 HTTP / Socket 调用，不访问互联网，不上传任何数据
- **不修改系统**：不写注册表、不装服务、不建计划任务、不改系统策略（桌面版安装时除外）
- **数据只落本地**：报告文件写入 `%LocalAppData%\WinScan\Reports\`，历史数据库在 `%LocalAppData%\WinScan\winscan.db`
- **可脱敏**：`-Redact` 或桌面版勾选"脱敏输出"可隐藏敏感标识
- **源码可审计**：采集脚本约 3200 行 PowerShell，桌面版 C# 代码全部可见

> [!WARNING]
> 报告文件本身包含主机名、用户名、序列号、IP/MAC、软件清单等**可能属于个人隐私或企业敏感信息**的数据。
> 分享报告前请自行评估风险；对外提供时建议使用 `-Redact` 生成脱敏版本。由此产生的信息泄露风险由使用者自行承担。

## 注意事项

1. **需要管理员权限才能拿全信息**：普通权限下 SMART 健康状态、BitLocker、部分 TPM 数据可能为空，这是 Windows 的安全限制，不是工具缺陷。
2. **可能被安全软件拦截**：脚本未做数字签名，部分杀毒软件会对"从 U 盘运行 PowerShell"或"未知发布者的 exe"提示风险。请先确认单位安全策略允许，或将文件加入信任列表。
3. **企业环境合规**：在公司电脑上运行前，请确认符合公司的 IT 管理与数据安全规定。
4. **Windows 7 需先装 WMF 5.1**：Win7 自带 PowerShell 2.0 无法运行脚本版；桌面版仅支持 Win10 1809+。
5. **绿色软件可能漏检**：不写注册表卸载项的便携软件不会被"已安装软件"列表收录，只能依赖 AI 关键词、进程或目录特征识别。
6. **AI 识别是启发式结果**：关键词匹配可能漏掉新出现的工具，也可能因名称相似产生误报，请结合"判断依据"人工复核。
7. **不要修改脚本编码**：`.ps1` 需保持 UTF-8 with BOM，`run.bat` 需保持纯 ASCII，否则可能出现中文乱码或解析失败。
8. **Fast 模式会减少采集项**：需要完整信息（激活状态、商店应用、启动项、模型文件）时请使用默认的 `Full` 模式。

## 常见问题

<details>
<summary><b>桌面版启动后一闪而过 / 报错</b></summary>

请确认已安装 [.NET 8.0 Desktop Runtime](https://dotnet.microsoft.com/download/dotnet/8.0)。未安装时桌面版无法启动。
</details>

<details>
<summary><b>桌面版历史记录为空</b></summary>

历史记录在首次采集完成后自动写入。如果没有跑过采集，历史页就是空的。切到「采集」页跑一次完整采集，再回「历史」页查看。
</details>

<details>
<summary><b>桌面版对比页提示"至少需要两条记录"</b></summary>

对比功能需要同一台电脑至少跑过两次采集。先跑一次，等几分钟再跑一次（可以改输出目录避免覆盖），然后再来对比。
</details>

<details>
<summary><b>双击 run.bat 后窗口一闪而过</b></summary>

正常结束时会提示"按 Enter 键退出"；如果窗口直接关闭，通常是脚本异常退出。可在命令行中手动运行以查看错误：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\collector.ps1
```
</details>

<details>
<summary><b>提示"无法加载文件，因为在此系统上禁止运行脚本"</b></summary>

使用 `run.bat` 启动即可，它已带 `-ExecutionPolicy Bypass`。若手动运行，请加上同样的参数。
</details>

<details>
<summary><b>报告里中文显示为乱码</b></summary>

请确认 `collector.ps1` 保存为 **UTF-8 with BOM**，且使用仓库原版的 `run.bat`（其中已设置 `chcp 65001`）。用文本编辑器另存时不要选 ANSI。
</details>

<details>
<summary><b>Windows 7 上提示 PowerShell 版本过低</b></summary>

安装微软官方 [Windows Management Framework 5.1](https://www.microsoft.com/download/details.aspx?id=54616) 后重启，再运行本工具。桌面版不支持 Windows 7。
</details>

<details>
<summary><b>为什么杀毒软件显示"已禁用"</b></summary>

安装了第三方杀毒软件（如火绒、360）后，Windows 会自动关闭 Defender 实时防护，这是系统设计行为。报告会在 Defender 区块注明"被其他安全软件接管"，属于正常状态。
</details>

<details>
<summary><b>如何批量汇总多台电脑</b></summary>

保持 U 盘目录不变，依次在各台电脑上运行。所有记录会追加到同一个 `inventory.csv`，每台一行，扫描时间与主机名用于区分。桌面版则自动按主机名分组，在「汇总」页展示。
</details>

<details>
<summary><b>报告会被上传到什么地方吗</b></summary>

不会。脚本和桌面版都没有任何网络访问代码，所有数据只写入本地。你可以用任意文本编辑器通读 `collector.ps1` 和桌面版源码自行验证。
</details>

## 参与贡献

欢迎提交 Issue 与 Pull Request，尤其是：

- 补充新的 AI / Agent 软件识别关键词（直接改 `config.json`）
- 补充杀毒软件识别规则
- 反馈特定品牌或机型的采集异常
- 改进桌面版 UI 细节或交互
- 改进 Windows 7 / 8.1 兼容性

提交前请自测：脚本能正常解析、能完整生成三份报告、HTML 无乱码；桌面版 `dotnet build -c Release` 0 警告 0 错误。

## 许可证

本项目基于 [MIT License](LICENSE) 开源，可自由使用、修改与分发，保留版权声明即可。

Copyright © 2026 Kevin Yu

Logo designed by Kevin Yu.

## 免责声明

> **请在使用前完整阅读以下内容。下载、复制或运行本工具，即视为你已阅读、理解并同意本声明全部条款。**

1. **合法授权**：本工具仅用于查询**你本人拥有所有权的设备**，或**已取得设备所有者明确书面授权**的设备。严禁用于未经授权的计算机、他人设备、公共终端或任何侵犯他人隐私的场景。
2. **合规使用**：使用者应自行确保使用行为符合所在国家/地区的法律法规、行业规范以及所在单位的信息安全管理规定。因使用本工具违反法律、法规、合同或单位制度所产生的全部责任，由使用者自行承担。
3. **数据责任**：本工具采集的报告可能包含主机名、用户名、序列号、IP/MAC 地址、软件清单等敏感信息。使用者对报告的生成、存储、传输、分享及由此产生的一切后果负全部责任。请妥善保管报告，避免泄露。
4. **准确性不作保证**：本工具依赖 Windows WMI/CIM、注册表与系统 API 获取信息，不同硬件、驱动、系统版本和权限下结果可能存在缺失、偏差或过时。报告内容**仅供参考**，不构成任何形式的硬件检测结论、资产评估依据或法律证据。请勿将本工具的输出作为唯一的决策依据。
5. **无担保**：本软件按"现状"（AS-IS）提供，不附带任何明示或暗示的担保，包括但不限于适销性、特定用途适用性和非侵权担保。
6. **责任限制**：在适用法律允许的最大范围内，作者及贡献者不对因使用或无法使用本工具而导致的任何直接、间接、附带、特殊、惩罚性或后果性损害承担责任，包括但不限于数据丢失、业务中断、设备损坏、利润损失或法律纠纷，即使已被告知发生此类损害的可能性。
7. **安全软件提示**：本工具未做数字签名，可能触发杀毒软件或终端安全管理系统的告警。请在使用前确认符合所在环境的安全策略；因绕过安全管控造成的后果由使用者自行承担。
8. **权利保留**：作者保留随时修改本工具功能、本免责声明及许可条款的权利。你若不同意本声明的任何内容，请立即停止使用并删除本工具及其产生的所有文件。

---

<div align="center">

如果这个工具帮到了你，欢迎点一个 ⭐ Star。

</div>
