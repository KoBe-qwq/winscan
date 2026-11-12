<div align="center">

# WinScan

**离线 · 免安装 · 不驻留的 Windows 硬件与软件信息采集器**

把整个文件夹拷进 U 盘，双击 `run.bat`，几十秒后自动生成一份可读的 HTML 报告、一份结构化 JSON、一行可汇总的 CSV 记录，以及一份可直接喂给 AI Agent 的 Markdown 任务书。

[![Platform](https://img.shields.io/badge/platform-Windows%2010%20%7C%2011-0078D6?logo=windows&logoColor=white)](#运行要求)
[![PowerShell](https://img.shields.io/badge/PowerShell-5.1%2B-5391FE?logo=powershell&logoColor=white)](#运行要求)
[![License](https://img.shields.io/badge/license-MIT-green.svg)](#许可证)
[![Version](https://img.shields.io/badge/version-1.0.0-blue.svg)](#)
[![Offline](https://img.shields.io/badge/network-not%20required-lightgrey.svg)](#隐私与安全)

</div>

---

> [!IMPORTANT]
> **本工具仅用于对自己拥有所有权、或已获得明确书面授权的设备进行信息查询。**
> 请勿在未经许可的电脑上运行。使用前请阅读文末完整的[免责声明](#免责声明)。

## 简介

WinScan 是一个纯 PowerShell 实现的 Windows 信息采集脚本，面向装机验收、二手设备核验、IT 资产盘点、远程排障前摸底等场景。

它不安装任何软件、不写注册表、不注册服务、不常驻后台、不访问网络。所有结果都写入脚本所在目录（或你指定的目录），拔掉 U 盘即走，不在目标电脑上留下痕迹。

生成的四份文件：

| 文件 | 用途 |
| --- | --- |
| `report.html` | 单文件自包含报告，双击即可用浏览器打开，支持目录跳转、软件搜索过滤、折叠面板与打印 |
| `report.json` | 完整结构化数据，字段稳定，便于二次开发或接入资产系统 |
| `inventory.csv` | 多台电脑追加到同一个 CSV，Excel 直接打开不乱码，适合批量汇总 |
| `agent-report.md` | 自包含 Markdown 任务书（提示词 + 精简数据 + 输出契约），复制粘贴给任意 AI Agent 即可获得诊断与修复方案 |

## 功能特性

- **开箱即用**：拷进 U 盘 → 双击 `run.bat` → 读报告，无需安装、无需配置环境
- **离线运行**：全程不联网、不上传、不调用任何云服务
- **免安装不驻留**：只在内存中运行，退出后不在系统留驻任何组件
- **报告友好**：HTML 单文件，带目录导航、关键字过滤、打印样式
- **多机汇总**：每次运行自动向 `inventory.csv` 追加一行，天然适合批量巡检
- **隐私可控**：内置脱敏开关，可隐藏序列号、用户名、网络信息
- **规则可扩展**：AI 软件识别关键词、杀毒软件关键词全部外置在 `config.json`，改配置即可，无需动代码
- **优雅降级**：WMI 查询失败只记录警告，不影响其余项目；兼容 CIM 与旧版 WMI
- **Windows 7 兼容**：在安装 WMF 5.1 的 Win7 SP1 上可运行，SSD/HDD 判定有专门兜底方案

## 界面预览

**运行过程**：11 个采集步骤逐项输出状态与耗时，结束时汇总错误/警告数量和报告目录。

![WinScan 运行界面](docs/images/run-console.png)

**报告页首**：概览卡片集中展示处理器、内存、显卡、磁盘、杀毒与 AI 软件等关键信息，顶部为章节导航。

![WinScan 报告概览](docs/images/report-overview.png)

**AI 软件识别**：每条结果都标注分类、版本、置信度与判断依据，方便人工复核。

![AI 软件识别结果](docs/images/report-ai.png)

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

## 运行要求

| 项目 | 要求 |
| --- | --- |
| 操作系统 | Windows 10 / Windows 11（完整支持）<br>Windows 7 SP1 / Windows 8.1（需先安装 [WMF 5.1](https://www.microsoft.com/download/details.aspx?id=54616)，部分项目降级） |
| PowerShell | 5.1 及以上（Win10/11 系统自带） |
| 权限 | 普通用户可运行；**建议以管理员身份运行**，否则 SMART 健康、BitLocker、部分 TPM 信息可能缺失 |
| 磁盘空间 | 约 1 MB（脚本 + 单次报告） |
| 网络 | 不需要 |
| 运行库 | 无，无需 .NET 安装包、无需 Python |

> [!NOTE]
> Windows 7 默认自带 PowerShell 2.0，无法运行本工具。请先安装微软官方 WMF 5.1 组件后再使用。
> 32 位系统同样可用（启动器会优先选择 64 位 PowerShell）。

## 快速开始

### 方式一：U 盘即插即用（推荐）

1. 下载本仓库，把 `run.bat`、`collector.ps1`、`config.json` 三个文件放到 U 盘的同一个文件夹里
2. 把 U 盘插到目标电脑，双击 `run.bat`
3. 等待进度输出结束，按提示按回车退出
4. 打开输出目录中的 `report.html` 查看报告

输出目录优先级：

```
-OutDir 指定目录
  → 脚本所在目录\_reports
    → 桌面\WinScan_reports
      → %TEMP%\WinScan_reports
        → 当前目录\WinScan_reports
```

每次运行会在该目录下新建 `主机名_yyyyMMdd_HHmmss` 子文件夹，CSV 汇总文件 `inventory.csv` 位于目录根部。

### 方式二：命令行运行

```powershell
# 完整模式（默认）
powershell -NoProfile -ExecutionPolicy Bypass -File .\collector.ps1

# 指定输出目录并静默运行
powershell -NoProfile -ExecutionPolicy Bypass -File .\collector.ps1 -OutDir D:\Reports -Silent

# 快速模式 + 脱敏
powershell -NoProfile -ExecutionPolicy Bypass -File .\collector.ps1 -Mode Fast -Redact
```

> 企业环境中如果 PowerShell 执行策略受限，`run.bat` 已内置 `-ExecutionPolicy Bypass`，仅在本次进程内生效，不会修改系统策略。

## 命令行参数

| 参数 | 可选值 | 默认 | 说明 |
| --- | --- | --- | --- |
| `-Mode` | `Fast` / `Full` | `Full` | `Fast` 跳过激活状态、商店应用、AI 服务层、模型文件扫描、开机启动项，速度更快 |
| `-OutDir` | 路径 | 见上方优先级 | 指定根输出目录 |
| `-Silent` | 开关 | 关 | 不输出进度信息 |
| `-NoPause` | 开关 | 关 | 结束后不等待回车（适合计划任务、批处理调用） |
| `-Redact` | 开关 | 关 | 脱敏：序列号、用户名、网络信息打码 |
| `-NoHtml` | 开关 | 关 | 不生成 HTML |
| `-NoCsv` | 开关 | 关 | 不追加 CSV 汇总 |
| `-NoAgent` | 开关 | 关 | 不生成 Agent Markdown 报告 |

示例：只生成 JSON，用于接入资产系统。

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\collector.ps1 -NoHtml -NoCsv -NoPause -Silent
```

## 输出说明

### 目录结构

```
_reports/
├── inventory.csv                     # 多机汇总（每次运行追加一行）
└── DESKTOP-8A3F2K_20261109_143022/   # 单机报告目录
    ├── report.html                   # 可视化报告
    ├── report.json                   # 结构化数据
    └── agent-report.md               # AI Agent 任务书（提示词 + 精简数据）
```

### HTML 报告

单文件、无外部依赖、可离线打开。包含 13 个章节，顶部有吸顶目录导航：

`概览` · `系统与主板` · `操作系统` · `处理器` · `内存` · `显卡` · `存储` · `网络` · `安全软件` · `已安装软件` · `AI 软件` · `外设与健康` · `采集日志`

已安装软件列表支持关键字即时过滤，长列表默认折叠；样式已适配打印（A4 打印时自动隐藏导航、避免卡片截断）。

### JSON 结构

```jsonc
{
  "meta":        { "tool": "WinScan", "toolVersion": "1.0.0", "schemaVersion": "1.0",
                   "scanTimeLocal": "...", "hostname": "...", "isAdmin": true, "durationSec": 18.42 },
  "system":      { "manufacturer": "...", "model": "...", "serial": "...", "bios": {...} },
  "os":          { "caption": "...", "build": "...", "activation": "...", "hotfixes": [...] },
  "cpu":         [ { "name": "...", "cores": 10, "threads": 12, ... } ],
  "memory":      { "totalGB": 32.0, "modules": [...] },
  "gpu":         [ { "name": "...", "vramGB": 1.0, ... } ],
  "storage":     { "physicalDisks": [...], "volumes": [...], "opticalDrives": [...] },
  "network":     [ { "name": "...", "ipv4": [...], "linkSpeed": "...", ... } ],
  "security":    { "antivirus": [...], "firewall": {...}, "secureBoot": "...", "tpm": {...} },
  "software":    { "installed": [...], "storeApps": [...], "runtimes": [...] },
  "ai":          [ { "name": "Ollama", "category": "本地推理", "confidence": 98, "evidence": [...] } ],
  "peripherals": { "monitors": [...], "battery": {...}, "problemDevices": [...], "startup": [...] },
  "errors":      [],
  "warnings":    []
}
```

### CSV 汇总

`inventory.csv` 使用 UTF-8 BOM 编码，Excel/WPS 双击打开中文不乱码。每台电脑一行，列为：

`扫描时间`、`主机名`、`使用人`、`厂商`、`型号`、`序列号`、`机箱`、`操作系统`、`版本`、`CPU`、`核心/线程`、`内存GB`、`显卡`、`硬盘`、`磁盘用量`、`杀毒软件`、`AI软件`、`管理员`、`报告目录`

### Agent 报告

`agent-report.md` 是一份自包含的 Markdown 文件，专为"喂给 AI Agent"设计。文件分四段：

1. **提示词**：告诉 Agent 扮演 Windows 运维专家，基于数据诊断问题并输出修复方案
2. **数据说明**：采集时间、模式、脱敏状态等元信息
3. **精简数据**：从完整 JSON 中裁剪出诊断所需的字段（约 10KB），软件清单只保留数量和运行时
4. **输出契约**：要求 Agent 按固定结构回答（结论摘要 → 问题清单 → 修复方案 → 补充信息）

**使用方式**：打开 `agent-report.md` → 全选复制 → 粘贴给任意 AI Agent（ChatGPT / Claude / Copilot / Trae 等）。

**脱敏策略**：Agent 文件**始终强制脱敏**（序列号/MAC/IP/主机名/用户名打码），与 `-Redact` 开关无关。因为 Agent 文件大概率会被上传到云端 AI 服务。

可通过 `-NoAgent` 参数或 `config.json` 中 `output.agent: false` 关闭此输出。

## 配置说明

所有可调项集中在 `config.json`。文件缺失或损坏时脚本会使用内置默认配置，不会中断运行。

| 配置项 | 类型 | 说明 |
| --- | --- | --- |
| `privacy.redactSerial` | bool | 序列号等硬件标识脱敏 |
| `privacy.redactNetwork` | bool | MAC、IP、主机名等网络信息脱敏 |
| `privacy.redactUser` | bool | 用户名、域信息脱敏 |
| `output.html` / `output.json` / `output.csv` / `output.agent` | bool | 控制四种输出是否生成 |
| `scan.includeStoreApps` | bool | 是否枚举 Microsoft Store 应用 |
| `scan.includeStartup` | bool | 是否枚举开机启动项 |
| `scan.modelFileScan` | bool | 是否扫描本地大模型文件（`.gguf`/`.safetensors` 等） |
| `scan.modelScanSeconds` | int | 模型文件扫描时间上限（秒），防止拖慢 |
| `scan.modelScanDepth` | int | 模型文件扫描目录深度 |
| `aiKeywords` | array | AI 软件识别规则：`pattern` 正则、`name` 显示名、`category` 分类 |
| `aiPaths` | array | 典型安装/配置目录推断 |
| `aiModelRoots` | array | 模型文件扫描根目录 |
| `aiModelExtensions` | array | 视为模型文件的扩展名 |
| `avFallbackKeywords` | array | 杀毒软件补充识别关键词（支持正则） |

### 自定义 AI 软件识别规则

向 `aiKeywords` 数组追加一条即可，`pattern` 支持 .NET 正则：

```json
{ "pattern": "WorkBuddy", "name": "腾讯 WorkBuddy", "category": "AI Agent" }
```

规则按数组顺序匹配，先命中先归类。因此更具体的规则要放在更宽泛的规则前面，例如 `Claude Code` 要放在 `\bClaude\b` 之前。

### AI 软件识别原理

系统并不存在"AI 软件清单"，WinScan 采用多证据交叉匹配，每个命中都带置信度：

| 证据层 | 示例 | 基础置信度 |
| --- | --- | --- |
| 已安装软件名 | `Ollama 0.40.14` | 80 |
| Store 应用 | `ChatGPT` | 75 |
| 运行中的进程 | `ollama.exe` | 95 |
| 系统服务 | `Huorong`、`Copilot` 相关服务 | 90 |
| 典型目录存在 | `%USERPROFILE%\.ollama` | 55 |
| 本地模型文件 | `.gguf` / `.safetensors` | 45 |

同一软件的多条证据会合并为一条，置信度取最高值；证据达到 2 条以上再加 3 分。因此"已安装且正在运行"的软件分数很高，而"仅发现一个目录"的条目分数偏低，可用于区分实锤与疑似。

## 隐私与安全

- **不联网**：脚本内没有任何 HTTP / Socket 调用，不访问互联网，不上传任何数据
- **不修改系统**：不写注册表、不装服务、不建计划任务、不改系统策略
- **不驻留**：进程退出即结束，不保留后台程序
- **数据只落本地**：所有文件写入脚本目录、U 盘或你指定的目录
- **可脱敏**：`-Redact` 或 `config.json` 中的隐私开关可隐藏敏感标识
- **源码可审计**：单文件 PowerShell 脚本，约 2900 行，全部逻辑可见

> [!WARNING]
> 报告文件本身包含主机名、用户名、序列号、IP/MAC、软件清单等**可能属于个人隐私或企业敏感信息**的数据。
> 分享报告前请自行评估风险；对外提供时建议使用 `-Redact` 生成脱敏版本。由此产生的信息泄露风险由使用者自行承担。

## 注意事项

1. **需要管理员权限才能拿全信息**：普通权限下 SMART 健康状态、BitLocker、部分 TPM 数据可能为空，这是 Windows 的安全限制，不是脚本缺陷。
2. **可能被安全软件拦截**：脚本未做数字签名，部分杀毒软件会对"从 U 盘运行 PowerShell"的行为提示风险。请先确认单位安全策略允许，或将文件加入信任列表。
3. **企业环境合规**：在公司电脑上运行前，请确认符合公司的 IT 管理与数据安全规定。
4. **Windows 7 需先装 WMF 5.1**：Win7 自带 PowerShell 2.0 无法运行；未安装 WMF 5.1 时脚本会给出明确提示后退出。
5. **绿色软件可能漏检**：不写注册表卸载项的便携软件不会被"已安装软件"列表收录，只能依赖 AI 关键词、进程或目录特征识别。
6. **AI 识别是启发式结果**：关键词匹配可能漏掉新出现的工具，也可能因名称相似产生误报，请结合"判断依据"人工复核。
7. **白牌机型号可能为空**：部分组装机/白牌机的 BIOS 未写入厂商型号，报告中显示为空属正常现象。
8. **U 盘请使用可写介质**：若 U 盘写保护或目录不可写，脚本会自动回退到桌面、临时目录或当前目录。
9. **不要修改脚本编码**：`.ps1` 需保持 UTF-8 with BOM，`run.bat` 需保持纯 ASCII，否则可能出现中文乱码或解析失败。
10. **Fast 模式会减少采集项**：需要完整信息（激活状态、商店应用、启动项、模型文件）时请使用默认的 `Full` 模式。
11. **单次运行不成功可以多试几次**：WMI 服务刚启动、U 盘读取较慢或安全软件短暂拦截，都可能导致某次运行失败或采集不全，重新运行通常即可恢复；连续多次失败再排查权限与安全软件设置。

## 常见问题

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

安装微软官方 [Windows Management Framework 5.1](https://www.microsoft.com/download/details.aspx?id=54616) 后重启，再运行本工具。
</details>

<details>
<summary><b>为什么杀毒软件显示"已禁用"</b></summary>

安装了第三方杀毒软件（如火绒、360）后，Windows 会自动关闭 Defender 实时防护，这是系统设计行为。报告会在 Defender 区块注明"被其他安全软件接管"，属于正常状态。
</details>

<details>
<summary><b>如何批量汇总多台电脑</b></summary>

保持 U 盘目录不变，依次在各台电脑上运行。所有记录会追加到同一个 `inventory.csv`，每台一行，扫描时间与主机名用于区分。
</details>

<details>
<summary><b>报告会被上传到什么地方吗</b></summary>

不会。脚本没有任何网络访问代码，所有数据只写入本地或 U 盘。你可以用任意文本编辑器通读 `collector.ps1` 自行验证。
</details>

## 项目结构

```
WinScan/
├── run.bat              # 双击启动器（纯 ASCII，自动选择 64 位 PowerShell）
├── collector.ps1        # 采集主脚本（UTF-8 with BOM）
├── config.json          # 外置配置：隐私/输出/扫描开关、AI 与杀软识别规则
├── docs/
│   └── images/          # README 截图
├── README.md            # 本文档
└── LICENSE              # 开源许可证
```

## 参与贡献

欢迎提交 Issue 与 Pull Request，尤其是：

- 补充新的 AI / Agent 软件识别关键词（直接改 `config.json`）
- 补充杀毒软件识别规则
- 反馈特定品牌或机型的采集异常
- 改进 Windows 7 / 8.1 兼容性

提交前请自测：脚本能正常解析、能完整生成三份报告、HTML 无乱码。

## 许可证

本项目基于 [MIT License](LICENSE) 开源，可自由使用、修改与分发，保留版权声明即可。

Copyright © 2026 Kevin Yu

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
