<#
.SYNOPSIS
  WinScan - 电脑硬件 / 软件信息采集器（离线、免安装、不驻留）
.DESCRIPTION
  适用：Windows 10 / Windows 11（Windows PowerShell 5.1）。
  Windows 7 SP1 需先安装 WMF 5.1（微软官方组件）方可运行。
  所有数据仅写入本机或 U 盘，全程不联网、不上传。
.NOTES
  Version : 1.0.0
#>

[CmdletBinding()]
param(
    [ValidateSet('Fast','Full')]
    [string]$Mode = 'Full',
    [string]$OutDir = '',
    [switch]$Silent,
    [switch]$NoPause,
    [switch]$Redact,
    [switch]$NoHtml,
    [switch]$NoCsv,
    [switch]$NoAgent,
    [switch]$MachineReadable
)

# ============================================================
#  全局状态
# ============================================================
$script:ToolName      = 'WinScan'
$script:ToolVersion   = '1.0.0'
$script:SchemaVersion = '1.0'
$script:StartTime     = Get-Date
$script:Errors        = New-Object System.Collections.ArrayList
$script:Warnings      = New-Object System.Collections.ArrayList
$script:WmiCache      = @{}
$script:Quiet         = [bool]$Silent
$script:Redacted      = [bool]$Redact
$script:MachineReadable = [bool]$MachineReadable
if ($script:MachineReadable) { $script:Quiet = $true }
$script:HasCim        = $false
$script:IsAdmin       = $false
$script:Is64          = $false
$script:Config        = $null
$script:StepIndex     = 0
$script:ScriptRoot    = $PSScriptRoot
if (-not $script:ScriptRoot) {
    try { $script:ScriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Definition } catch { $script:ScriptRoot = '' }
}
if (-not $script:ScriptRoot) { $script:ScriptRoot = (Get-Location).Path }

# ============================================================
#  基础工具函数
# ============================================================
function Add-Err {
    param([string]$Collector, [string]$Message)
    [void]$script:Errors.Add([ordered]@{ collector = $Collector; message = $Message })
}

function Add-Warn {
    param([string]$Collector, [string]$Message)
    [void]$script:Warnings.Add([ordered]@{ collector = $Collector; message = $Message })
}

# 机器可读输出：向 stdout 写入一行 JSON，供 UI（WinScan.App）实时解析。
# 仅在 -MachineReadable 时生效；默认完全不影响原始终端输出。
function Emit-Machine {
    param([hashtable]$Data)
    if (-not $script:MachineReadable) { return }
    try {
        $Data['t'] = [DateTimeOffset]::Now.ToUnixTimeMilliseconds()
        [Console]::Out.WriteLine((ConvertTo-Json $Data -Compress -Depth 8))
    } catch { }
}

function Write-Log {
    param([string]$Text, [string]$Color = 'Gray')
    if ($script:MachineReadable) {
        if ($Text -ne '') { Emit-Machine @{ type = 'log'; text = $Text; color = $Color } }
        return
    }
    if ($script:Quiet) { return }
    Write-Host $Text -ForegroundColor $Color
}

function Write-Section {
    param([string]$Text)
    if ($script:MachineReadable) { Emit-Machine @{ type = 'section'; name = $Text }; return }
    if ($script:Quiet) { return }
    Write-Host ''
    Write-Host ('  ' + $Text) -ForegroundColor Cyan
}

$script:StepIndex = 0
function Invoke-Step {
    param([string]$Name, [scriptblock]$Block)
    $script:StepIndex++
    Emit-Machine @{ type = 'step'; index = $script:StepIndex; name = $Name; status = 'running' }
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        $result = & $Block
        $sw.Stop()
        if ($script:MachineReadable) {
            Emit-Machine @{ type = 'step'; index = $script:StepIndex; name = $Name; status = 'ok'; sec = [math]::Round($sw.Elapsed.TotalSeconds, 2) }
        } elseif (-not $script:Quiet) {
            Write-Host ('  [{0,2}] {1,-22}' -f $script:StepIndex, $Name) -NoNewline -ForegroundColor Gray
            Write-Host ('OK   {0:N2}s' -f $sw.Elapsed.TotalSeconds) -ForegroundColor DarkGreen
        }
        return $result
    } catch {
        $sw.Stop()
        Add-Err $Name $_.Exception.Message
        if ($script:MachineReadable) {
            Emit-Machine @{ type = 'step'; index = $script:StepIndex; name = $Name; status = 'fail'; sec = [math]::Round($sw.Elapsed.TotalSeconds, 2); message = $_.Exception.Message }
        } elseif (-not $script:Quiet) {
            Write-Host ('  [{0,2}] {1,-22}' -f $script:StepIndex, $Name) -NoNewline -ForegroundColor Gray
            Write-Host ('FAIL ' + $_.Exception.Message) -ForegroundColor Yellow
        }
        return $null
    }
}

function Format-Size {
    param([object]$Bytes)
    if ($null -eq $Bytes) { return '' }
    try { $b = [double]$Bytes } catch { return '' }
    if ($b -le 0) { return '' }
    if ($b -ge 1TB) { return ('{0:N2} TB' -f ($b / 1TB)) }
    if ($b -ge 1GB) { return ('{0:N2} GB' -f ($b / 1GB)) }
    if ($b -ge 1MB) { return ('{0:N1} MB' -f ($b / 1MB)) }
    return ('{0:N0} KB' -f ($b / 1KB))
}

function Convert-ToGB {
    param([object]$Bytes)
    if ($null -eq $Bytes) { return $null }
    try { return [math]::Round(([double]$Bytes / 1GB), 2) } catch { return $null }
}

function Clean-Dmi {
    param([object]$Value)
    if ($null -eq $Value) { return '' }
    $s = ([string]$Value).Trim()
    if ($s -eq '') { return '' }
    $bad = @(
        'to be filled by o.e.m.', 'to be filled by oem.', 'system product name',
        'system version', 'default string', 'not specified', 'not applicable',
        'o.e.m.', 'oem', 'unknown', 'none', 'n/a', 'na', '00000000',
        'system manufacturer', 'system serial number', 'chassis serial number',
        'base board serial number', 'invalid', '123456789', '0123456789',
        'default', 'empty', 'null', 'to be filled by o.e.m'
    )
    $low = $s.ToLowerInvariant()
    if ($bad -contains $low) { return '' }
    if ($s -match '^[0\s]+$') { return '' }
    if ($s -match '^[Ff]{8,}$') { return '' }
    return $s
}

function Mask-Text {
    param([object]$Value, [int]$Keep = 4)
    if ($null -eq $Value) { return '' }
    $s = [string]$Value
    if ($s -eq '') { return '' }
    if ($s.Length -le $Keep) { return ('*' * $s.Length) }
    return ('*' * ($s.Length - $Keep)) + $s.Substring($s.Length - $Keep)
}

function Expand-Env {
    param([string]$Path)
    if ([string]::IsNullOrEmpty($Path)) { return '' }
    try { return [Environment]::ExpandEnvironmentVariables($Path) } catch { return $Path }
}

function Get-Cfg {
    param([object]$Node, [string]$Name, [object]$Default = $null)
    if ($null -eq $Node) { return $Default }
    try {
        $p = $Node.PSObject.Properties[$Name]
        if ($null -eq $p) { return $Default }
        if ($null -eq $p.Value) { return $Default }
        return $p.Value
    } catch { return $Default }
}

function Initialize-Runtime {
    $script:HasCim = ($null -ne (Get-Command Get-CimInstance -ErrorAction SilentlyContinue))
    try { $script:Is64 = [Environment]::Is64BitProcess } catch { $script:Is64 = $false }
    try {
        $id = [Security.Principal.WindowsIdentity]::GetCurrent()
        $pr = New-Object Security.Principal.WindowsPrincipal($id)
        $script:IsAdmin = $pr.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch {
        $script:IsAdmin = $false
    }
}

function New-DefaultConfig {
    $json = @'
{
  "privacy": { "redactSerial": false, "redactNetwork": false, "redactUser": false },
  "output": { "html": true, "json": true, "csv": true, "agent": true },
  "scan": { "includeStoreApps": true, "includeStartup": true, "modelFileScan": true, "modelScanSeconds": 15, "modelScanDepth": 3 },
  "aiKeywords": [
    {"pattern":"Ollama","name":"Ollama","category":"本地推理"},
    {"pattern":"LM Studio","name":"LM Studio","category":"本地推理"},
    {"pattern":"\\bGPT4All\\b","name":"GPT4All","category":"本地推理"},
    {"pattern":"AnythingLLM","name":"AnythingLLM","category":"本地推理"},
    {"pattern":"Cherry Studio","name":"Cherry Studio","category":"对话助手"},
    {"pattern":"\\bChatbox\\b","name":"Chatbox","category":"对话助手"},
    {"pattern":"ComfyUI","name":"ComfyUI","category":"图像生成"},
    {"pattern":"Stable Diffusion","name":"Stable Diffusion","category":"图像生成"},
    {"pattern":"\\bCursor\\b","name":"Cursor","category":"编程助手"},
    {"pattern":"GitHub Copilot","name":"GitHub Copilot","category":"编程助手"},
    {"pattern":"ChatGPT","name":"ChatGPT","category":"对话助手"},
    {"pattern":"Claude Code","name":"Claude Code","category":"AI Agent"},
    {"pattern":"\\bClaude\\b","name":"Claude","category":"对话助手"},
    {"pattern":"豆包","name":"豆包","category":"对话助手"},
    {"pattern":"\\bKimi\\b","name":"Kimi","category":"对话助手"},
    {"pattern":"DeepSeek","name":"DeepSeek","category":"对话助手"},
    {"pattern":"CUDA Toolkit","name":"NVIDIA CUDA Toolkit","category":"开发框架"},
    {"pattern":"TensorRT","name":"NVIDIA TensorRT","category":"开发框架"},
    {"pattern":"WorkBuddy","name":"腾讯 WorkBuddy","category":"AI Agent"},
    {"pattern":"MiniMax","name":"MiniMax Code","category":"AI Agent"},
    {"pattern":"\\bManus\\b","name":"Manus","category":"AI Agent"},
    {"pattern":"\\bDevin\\b","name":"Devin","category":"AI Agent"},
    {"pattern":"OpenHands","name":"OpenHands","category":"AI Agent"},
    {"pattern":"AutoGPT","name":"AutoGPT","category":"AI Agent"},
    {"pattern":"AgentGPT","name":"AgentGPT","category":"AI Agent"},
    {"pattern":"CrewAI","name":"CrewAI","category":"AI Agent"},
    {"pattern":"\\bAutoGen\\b","name":"Microsoft AutoGen","category":"AI Agent"},
    {"pattern":"\\bCoze\\b|扣子","name":"扣子 Coze","category":"AI Agent"},
    {"pattern":"腾讯元器","name":"腾讯元器","category":"AI Agent"},
    {"pattern":"\\bCline\\b","name":"Cline","category":"AI Agent"},
    {"pattern":"Roo Code","name":"Roo Code","category":"AI Agent"},
    {"pattern":"\\bAider\\b","name":"Aider","category":"AI Agent"},
    {"pattern":"\\bKiro\\b","name":"Kiro","category":"AI Agent"},
    {"pattern":"LangChain","name":"LangChain","category":"AI Agent"}
  ],
  "aiPaths": [],
  "aiModelRoots": [ "%USERPROFILE%\\Downloads", "%USERPROFILE%\\Documents" ],
  "aiModelExtensions": [ ".gguf", ".safetensors", ".onnx" ],
  "avFallbackKeywords": [ "360(?![\\d.])", "火绒", "Huorong", "金山毒霸", "毒霸", "Kaspersky", "ESET", "McAfee", "Symantec", "Norton", "Sophos", "CrowdStrike", "SentinelOne", "Bitdefender", "Avast", "AVG", "奇安信", "深信服", "Windows Defender", "Microsoft Defender" ]
}
'@
    try { return ($json | ConvertFrom-Json) } catch { return $null }
}

function Load-Config {
    $path = Join-Path $script:ScriptRoot 'config.json'
    if (-not (Test-Path -LiteralPath $path)) {
        Add-Warn 'config' '未找到 config.json，AI / 杀毒软件关键词使用内置精简列表。'
        return (New-DefaultConfig)
    }
    try {
        $raw = [System.IO.File]::ReadAllText($path, [System.Text.Encoding]::UTF8)
        $obj = $raw | ConvertFrom-Json
        if ($null -eq $obj) { throw '配置内容为空' }
        return $obj
    } catch {
        Add-Warn 'config' ('config.json 解析失败，使用内置默认配置：' + $_.Exception.Message)
        return (New-DefaultConfig)
    }
}

# ============================================================
#  WMI / CIM 统一入口（自动兼容 PowerShell 版本，永不抛异常）
# ============================================================
function Get-WmiSafe {
    param(
        [Parameter(Mandatory=$true)][string]$Class,
        [string]$Namespace = 'root/cimv2',
        [string]$Filter = '',
        [switch]$Optional
    )
    $key = $Namespace + '|' + $Class + '|' + $Filter
    if ($script:WmiCache.ContainsKey($key)) { return $script:WmiCache[$key] }

    $result = @()
    try {
        if ($script:HasCim) {
            $p = @{ Namespace = $Namespace; ClassName = $Class; ErrorAction = 'Stop' }
            if ($Filter -ne '') { $p['Filter'] = $Filter }
            if ($Namespace -eq 'root/cimv2') { $p['OperationTimeoutSec'] = 20 }
            $result = @(Get-CimInstance @p)
        } else {
            $p = @{ Namespace = $Namespace; Class = $Class; ErrorAction = 'Stop' }
            if ($Filter -ne '') { $p['Filter'] = $Filter }
            $result = @(Get-WmiObject @p)
        }
    } catch {
        if ($Optional) {
            Add-Warn ('WMI:' + $Class) $_.Exception.Message
        } else {
            Add-Err ('WMI:' + $Class) $_.Exception.Message
        }
        $result = @()
    }
    $script:WmiCache[$key] = $result
    return $result
}

# ============================================================
#  输出目录
# ============================================================
function Resolve-OutputDir {
    param([string]$Preferred)
    $candidates = New-Object System.Collections.ArrayList
    if ($Preferred -ne '') { [void]$candidates.Add($Preferred) }
    [void]$candidates.Add((Join-Path $script:ScriptRoot '_reports'))
    try {
        $desktop = [Environment]::GetFolderPath('Desktop')
        if ($desktop) { [void]$candidates.Add((Join-Path $desktop 'WinScan_reports')) }
    } catch { }
    if ($env:TEMP) { [void]$candidates.Add((Join-Path $env:TEMP 'WinScan_reports')) }
    [void]$candidates.Add((Join-Path (Get-Location).Path 'WinScan_reports'))

    foreach ($c in $candidates) {
        try {
            $full = [System.IO.Path]::GetFullPath($c)
            if (-not (Test-Path -LiteralPath $full)) {
                New-Item -ItemType Directory -Path $full -Force -ErrorAction Stop | Out-Null
            }
            $probe = Join-Path $full ('.wscan_{0}.tmp' -f [Guid]::NewGuid().ToString('N'))
            [System.IO.File]::WriteAllText($probe, 'ok')
            Remove-Item -LiteralPath $probe -Force -ErrorAction SilentlyContinue
            return $full
        } catch { continue }
    }
    return (Get-Location).Path
}

function New-MachineFolder {
    param([string]$Base, [string]$HostName)
    $safe = ($HostName -replace '[\\/:*?"<>|]', '_')
    if ([string]::IsNullOrEmpty($safe)) { $safe = 'PC' }
    $stamp = (Get-Date).ToString('yyyyMMdd_HHmmss')
    $dir = Join-Path $Base ($safe + '_' + $stamp)
    if (-not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force -ErrorAction Stop | Out-Null
    }
    return $dir
}
# ============================================================
#  通用转换
# ============================================================
function Convert-WmiDate {
    param([object]$Value)
    if ($null -eq $Value) { return $null }
    if ($Value -is [datetime]) { return $Value }
    try { return [Management.ManagementDateTimeConverter]::ToDateTime([string]$Value) } catch { }
    try { return [datetime]::Parse([string]$Value) } catch { }
    return $null
}

function Get-ChassisName {
    param([int]$Code)
    $map = @{
        1 = '其他'; 2 = '未知'; 3 = '台式机'; 4 = '低配台式机'; 5 = '一体机'; 6 = '迷你塔式';
        7 = '塔式'; 8 = '便携式'; 9 = '笔记本'; 10 = '笔记本'; 11 = '手持设备'; 12 = '扩展坞';
        13 = '一体机'; 14 = '超极本'; 15 = '超薄台式机'; 16 = '饭盒式'; 17 = '主机'; 18 = '扩展机箱';
        19 = '子机箱'; 20 = '总线扩展机箱'; 21 = '外设机箱'; 22 = '存储机箱'; 23 = '机架式';
        24 = '密封机箱'; 25 = '平板'; 26 = '可转换'; 27 = '可拆卸'; 28 = '迷你 PC'; 29 = 'U 盘式 PC'
    }
    if ($map.ContainsKey($Code)) { return $map[$Code] }
    return ('未知(' + $Code + ')')
}

# 已知的便携机型（本身就不该被判为台式机）
function Test-PortableChassis {
    param([object]$Code)
    if ($null -eq $Code) { return $false }
    $c = -1
    try { $c = [int]$Code } catch { return $false }
    return (@(8, 9, 10, 11, 14, 25, 26, 27) -contains $c)
}

# ============================================================
#  系统 / 主板
# ============================================================
function Get-SystemFacts {
    $cs   = @(Get-WmiSafe -Class Win32_ComputerSystem) | Select-Object -First 1
    $csp  = @(Get-WmiSafe -Class Win32_ComputerSystemProduct) | Select-Object -First 1
    $bb   = @(Get-WmiSafe -Class Win32_BaseBoard) | Select-Object -First 1
    $bios = @(Get-WmiSafe -Class Win32_BIOS) | Select-Object -First 1
    $enc  = @(Get-WmiSafe -Class Win32_SystemEnclosure) | Select-Object -First 1

    $chassisCode = $null
    $chassisName = ''
    if ($null -ne $enc -and $null -ne $enc.ChassisTypes) {
        $codes = @($enc.ChassisTypes)
        if ($codes.Count -gt 0) {
            $chassisCode = [int]$codes[0]
            $chassisName = Get-ChassisName $chassisCode
        }
    }

    # 电池兜底：部分笔记本固件把机箱类型错报为台式机（3/4/6/7 等）。
    # 只要检测到内置电池、且机箱类型不属于已知便携机型，就判定为笔记本。
    if (-not (Test-PortableChassis $chassisCode)) {
        $hasBattery = $false
        foreach ($bat in @(Get-WmiSafe -Class Win32_Battery -Optional)) {
            $batName = ''
            try { $batName = [string]$bat.Name } catch { }
            if ($batName -match 'UPS|不间断') { continue }
            $hasBattery = $true
            break
        }
        if ($hasBattery) { $chassisName = '笔记本' }
    }

    $manufacturer = ''
    if ($null -ne $cs) { $manufacturer = Clean-Dmi $cs.Manufacturer }
    if ($manufacturer -eq '' -and $null -ne $csp) { $manufacturer = Clean-Dmi $csp.Vendor }

    $model = ''
    if ($null -ne $cs) { $model = Clean-Dmi $cs.Model }
    if ($model -eq '' -and $null -ne $csp) { $model = Clean-Dmi $csp.Name }

    $serial = ''
    if ($null -ne $bios) { $serial = Clean-Dmi $bios.SerialNumber }
    if ($serial -eq '' -and $null -ne $csp) { $serial = Clean-Dmi $csp.IdentifyingNumber }
    if ($script:Redacted -and $serial -ne '') { $serial = Mask-Text $serial }

    $uuid = ''
    if ($null -ne $csp) { $uuid = Clean-Dmi $csp.UUID }

    $biosInfo = [ordered]@{
        vendor      = ''
        version     = ''
        releaseDate = ''
        serial      = ''
    }
    if ($null -ne $bios) {
        $biosInfo['vendor']  = Clean-Dmi $bios.Manufacturer
        $biosInfo['version'] = Clean-Dmi $bios.SMBIOSBIOSVersion
        if ($biosInfo['version'] -eq '') { $biosInfo['version'] = Clean-Dmi $bios.BIOSVersion }
        $bd = Convert-WmiDate $bios.ReleaseDate
        if ($null -ne $bd) { $biosInfo['releaseDate'] = $bd.ToString('yyyy-MM-dd') }
        $bs = Clean-Dmi $bios.SerialNumber
        if ($script:Redacted -and $bs -ne '') { $bs = Mask-Text $bs }
        $biosInfo['serial'] = $bs
    }

    $boardInfo = [ordered]@{
        manufacturer = ''
        product      = ''
        version      = ''
        serial       = ''
    }
    if ($null -ne $bb) {
        $boardInfo['manufacturer'] = Clean-Dmi $bb.Manufacturer
        $boardInfo['product']      = Clean-Dmi $bb.Product
        $boardInfo['version']      = Clean-Dmi $bb.Version
        $bser = Clean-Dmi $bb.SerialNumber
        if ($script:Redacted -and $bser -ne '') { $bser = Mask-Text $bser }
        $boardInfo['serial'] = $bser
    }

    $family = ''
    if ($null -ne $cs) { $family = Clean-Dmi $cs.SystemFamily }
    $sku = ''
    if ($null -ne $csp) { $sku = Clean-Dmi $csp.Version }

    return [ordered]@{
        manufacturer = $manufacturer
        model        = $model
        family       = $family
        sku          = $sku
        serial       = $serial
        uuid         = $uuid
        chassisCode  = $chassisCode
        chassisType  = $chassisName
        bios         = $biosInfo
        board        = $boardInfo
    }
}

# ============================================================
#  操作系统
# ============================================================
function Get-OsFacts {
    $os = @(Get-WmiSafe -Class Win32_OperatingSystem) | Select-Object -First 1
    $r = [ordered]@{
        caption      = ''
        version      = ''
        build        = ''
        arch         = ''
        installDate  = ''
        lastBoot     = ''
        uptimeHours  = $null
        locale       = ''
        systemDrive  = ''
        windowsDir   = ''
        registeredTo = ''
        productId    = ''
        activation   = ''
        hotfixCount  = 0
        hotfixes     = @()
    }
    if ($null -eq $os) { return $r }

    $r['caption'] = [string]$os.Caption
    $r['version'] = [string]$os.Version
    $r['build']   = [string]$os.BuildNumber
    $r['arch']    = [string]$os.OSArchitecture
    $r['locale']  = [string]$os.Locale
    $r['systemDrive'] = [string]$os.SystemDrive
    $r['windowsDir']  = [string]$os.WindowsDirectory
    $r['registeredTo'] = [string]$os.RegisteredUser
    $r['productId'] = [string]$os.SerialNumber

    $inst = Convert-WmiDate $os.InstallDate
    if ($null -ne $inst) { $r['installDate'] = $inst.ToString('yyyy-MM-dd HH:mm:ss') }
    $boot = Convert-WmiDate $os.LastBootUpTime
    if ($null -ne $boot) {
        $r['lastBoot'] = $boot.ToString('yyyy-MM-dd HH:mm:ss')
        try { $r['uptimeHours'] = [math]::Round(((Get-Date) - $boot).TotalHours, 1) } catch { }
    }

    if ($Mode -eq 'Full') {
        try {
            $sl = @(Get-WmiSafe -Class SoftwareLicensingProduct -Filter "ApplicationId='55c92734-d682-4d71-983e-d6ec3f16059f' AND PartialProductKey IS NOT NULL" -Optional)
            $row = $sl | Select-Object -First 1
            if ($null -ne $row) {
                $map = @{ 0 = '未授权'; 1 = '已激活'; 2 = '宽限期'; 3 = '额外宽限'; 4 = '非正版宽限'; 5 = '通知状态'; 6 = '扩展宽限' }
                $code = -1
                try { $code = [int]$row.LicenseStatus } catch { }
                if ($map.ContainsKey($code)) { $r['activation'] = $map[$code] }
                elseif ($row.LicenseStatusName) { $r['activation'] = [string]$row.LicenseStatusName }
            }
        } catch { }

        $hf = @(Get-WmiSafe -Class Win32_QuickFixEngineering -Optional)
        $r['hotfixCount'] = $hf.Count
        $list = New-Object System.Collections.ArrayList
        foreach ($h in $hf) {
            $d = Convert-WmiDate $h.InstalledOn
            $dt = ''
            if ($null -ne $d) { $dt = $d.ToString('yyyy-MM-dd') }
            [void]$list.Add([ordered]@{
                id      = [string]$h.HotFixID
                desc    = [string]$h.Description
                date    = $dt
                by      = [string]$h.InstalledBy
            })
        }
        $sorted = $list | Sort-Object { $_.date } -Descending
        $r['hotfixes'] = @($sorted | Select-Object -First 10)
    }
    return $r
}

# ============================================================
#  处理器
# ============================================================
function Get-CpuFacts {
    $cpus = @(Get-WmiSafe -Class Win32_Processor)
    $archMap = @{ 0 = 'x86'; 1 = 'MIPS'; 2 = 'Alpha'; 3 = 'PowerPC'; 5 = 'ARM'; 6 = 'IA64'; 9 = 'x64'; 12 = 'ARM64' }
    $list = New-Object System.Collections.ArrayList
    foreach ($c in $cpus) {
        $arch = ''
        try {
            $a = [int]$c.Architecture
            if ($archMap.ContainsKey($a)) { $arch = $archMap[$a] }
        } catch { }

        $virt = $null
        try { $virt = $c.VirtualizationFirmwareEnabled } catch { }

        $slat = $null
        try { $slat = $c.SecondLevelAddressTranslationExtensions } catch { }

        $load = $null
        try { $load = $c.LoadPercentage } catch { }

        [void]$list.Add([ordered]@{
            name          = ([string]$c.Name).Trim()
            manufacturer  = [string]$c.Manufacturer
            cores         = $c.NumberOfCores
            threads       = $c.NumberOfLogicalProcessors
            maxClockMHz   = $c.MaxClockSpeed
            socket        = [string]$c.SocketDesignation
            l2KB          = $c.L2CacheSize
            l3KB          = $c.L3CacheSize
            arch          = $arch
            addressWidth  = $c.AddressWidth
            virtualization = $virt
            slat          = $slat
            processorId   = ([string]$c.ProcessorId).Trim()
            loadPercent   = $load
        })
    }
    return $list
}

# ============================================================
#  内存
# ============================================================
function Get-MemoryFacts {
    $cs = @(Get-WmiSafe -Class Win32_ComputerSystem) | Select-Object -First 1
    $mods = @(Get-WmiSafe -Class Win32_PhysicalMemory)

    $typeMap = @{ 20 = 'DDR'; 21 = 'DDR2'; 22 = 'DDR2 FB-DIMM'; 24 = 'DDR3'; 26 = 'DDR4'; 27 = 'LPDDR'; 28 = 'LPDDR2'; 29 = 'LPDDR3'; 30 = 'LPDDR4'; 34 = 'DDR5'; 35 = 'LPDDR5' }
    $ffMap = @{ 7 = 'SIMM'; 8 = 'DIMM'; 11 = 'RIMM'; 12 = 'SODIMM'; 13 = 'SRIMM'; 23 = 'LGA' }

    $list = New-Object System.Collections.ArrayList
    $sumBytes = 0
    foreach ($m in $mods) {
        $cap = 0
        try { $cap = [uint64]$m.Capacity } catch { }
        $sumBytes = $sumBytes + $cap

        $typeCode = -1
        try { if ($null -ne $m.SMBIOSMemoryType) { $typeCode = [int]$m.SMBIOSMemoryType } } catch { }
        if ($typeCode -le 0) { try { $typeCode = [int]$m.MemoryType } catch { } }
        $typeName = ''
        if ($typeMap.ContainsKey($typeCode)) { $typeName = $typeMap[$typeCode] }

        $ffCode = -1
        try { $ffCode = [int]$m.FormFactor } catch { }
        $ffName = ''
        if ($ffMap.ContainsKey($ffCode)) { $ffName = $ffMap[$ffCode] }

        $speed = $null
        try { $speed = $m.Speed } catch { }
        $conf = $null
        try { $conf = $m.ConfiguredClockSpeed } catch { }
        if ($null -eq $conf -and $null -ne $speed) { $conf = $speed }

        $ser = ([string]$m.SerialNumber).Trim()
        if ($script:Redacted -and $ser -ne '') { $ser = Mask-Text $ser }

        # 部分内存厂商在 SMBIOS 中只写 JEDEC 厂商码（如 0x0E2A），映射常见值便于阅读
        $mfr = ([string]$m.Manufacturer).Trim()
        if ($mfr -match '^0x[0-9A-Fa-f]+$') {
            $jedec = @{
                '0X80AD' = 'SK Hynix'; '0X80CE' = 'Samsung'; '0X802C' = 'Micron';
                '0X0E2A' = 'Ramaxel（记忆科技）'; '0X0198' = 'Kingston'; '0X029E' = 'Corsair';
                '0X04CB' = 'A-DATA'; '0X830B' = 'Nanya'; '0X8551' = 'Nanya'
            }
            $mk = $mfr.ToUpperInvariant()
            if ($jedec.ContainsKey($mk)) { $mfr = $jedec[$mk] + '（' + $mfr + '）' }
        }

        [void]$list.Add([ordered]@{
            bank         = [string]$m.BankLabel
            slot         = [string]$m.DeviceLocator
            sizeGB       = Convert-ToGB $cap
            speedMHz     = $speed
            configuredMHz = $conf
            manufacturer = $mfr
            partNumber   = ([string]$m.PartNumber).Trim()
            type         = $typeName
            formFactor   = $ffName
            serial       = $ser
            dataWidth    = $m.DataWidth
            totalWidth   = $m.TotalWidth
        })
    }

    $totalBytes = $sumBytes
    if ($null -ne $cs) {
        try { if ($cs.TotalPhysicalMemory -and [uint64]$cs.TotalPhysicalMemory -gt 0) { $totalBytes = [uint64]$cs.TotalPhysicalMemory } } catch { }
    }

    $totalGB = $null
    if ($null -ne $totalBytes -and [double]$totalBytes -gt 0) { $totalGB = Convert-ToGB $totalBytes }

    return [ordered]@{
        totalBytes = $totalBytes
        totalGB    = $totalGB
        moduleCount = $mods.Count
        modules    = $list
    }
}

# ============================================================
#  显卡
# ============================================================
function Get-VramMap {
    $map = @{}
    $base = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}'
    try { $keys = @(Get-ChildItem -Path $base -ErrorAction Stop) } catch { return $map }

    foreach ($k in $keys) {
        if ($k.PSChildName -notmatch '^\d{4}$') { continue }
        try { $props = Get-ItemProperty -Path $k.PSPath -ErrorAction Stop } catch { continue }
        $desc = ''
        try { $desc = [string]$props.DriverDesc } catch { }
        if ($desc -eq '') { continue }

        $vram = $null
        try {
            $q = $props.'HardwareInformation.qwMemorySize'
            if ($null -ne $q) { $vram = [uint64]$q }
        } catch { }
        if ($null -eq $vram) {
            try {
                $raw = $props.'HardwareInformation.MemorySize'
                if ($null -ne $raw) {
                    if ($raw -is [byte[]]) {
                        $acc = [uint64]0
                        for ($i = 0; $i -lt $raw.Length; $i++) { $acc = $acc -bor ([uint64]$raw[$i] -shl (8 * $i)) }
                        $vram = $acc
                    } else {
                        $vram = [uint64]$raw
                    }
                }
            } catch { }
        }
        if ($null -ne $vram -and $vram -gt 0) {
            $map[$desc.ToLowerInvariant()] = $vram
        }
    }
    return $map
}

function Get-GpuFacts {
    $gpus = @(Get-WmiSafe -Class Win32_VideoController)
    $vramMap = Get-VramMap
    $list = New-Object System.Collections.ArrayList

    foreach ($g in $gpus) {
        $name = ([string]$g.Name).Trim()
        if ($name -eq '') { continue }

        $vram = $null
        $src = ''
        $key = $name.ToLowerInvariant()
        if ($vramMap.ContainsKey($key)) {
            $vram = $vramMap[$key]
            $src = '注册表准确值'
        } else {
            foreach ($k in $vramMap.Keys) {
                if ($k -like ('*' + $key + '*') -or $key -like ('*' + $k + '*')) {
                    $vram = $vramMap[$k]
                    $src = '注册表近似匹配'
                    break
                }
            }
        }
        if ($null -eq $vram -and $null -ne $g.AdapterRAM) {
            try {
                if ([uint64]$g.AdapterRAM -gt 0) {
                    $vram = [uint64]$g.AdapterRAM
                    $src = 'WMI AdapterRAM（超过 4GB 可能不准）'
                }
            } catch { }
        }

        $res = ''
        try {
            if ($null -ne $g.CurrentHorizontalResolution -and $null -ne $g.CurrentVerticalResolution) {
                $res = ([string]$g.CurrentHorizontalResolution) + ' x ' + ([string]$g.CurrentVerticalResolution)
                if ($null -ne $g.CurrentRefreshRate) { $res = $res + ' @ ' + ([string]$g.CurrentRefreshRate) + ' Hz' }
            }
        } catch { }

        $ddate = Convert-WmiDate $g.DriverDate
        $ddateText = ''
        if ($null -ne $ddate) { $ddateText = $ddate.ToString('yyyy-MM-dd') }

        [void]$list.Add([ordered]@{
            name          = $name
            vendor        = [string]$g.AdapterCompatibility
            vramBytes     = $vram
            vramGB        = Convert-ToGB $vram
            vramSource    = $src
            driverVersion = [string]$g.DriverVersion
            driverDate    = $ddateText
            resolution    = $res
            videoProcessor = [string]$g.VideoProcessor
            status         = [string]$g.Status
            pnpId          = [string]$g.PNPDeviceID
        })
    }
    return $list
}

# ============================================================
#  存储（物理盘 / 分区 / 光驱）
# ============================================================
function Get-DiskLetterMap {
    $map = @{}
    # 兼容两种来源：Get-CimInstance 返回的 Antecedent/Dependent 是带 DeviceID 属性的对象；
    # Get-WmiObject 返回的是 WMI 路径字符串（\\HOST\root\cimv2:Win32_DiskDrive.DeviceID="..."）
    $getRefId = {
        param($ref, [string]$className)
        $id = ''
        if ($null -eq $ref) { return '' }
        try {
            $prop = $ref.DeviceID
            if ($null -ne $prop -and [string]$prop -ne '') { return [string]$prop }
        } catch { }
        $s = [string]$ref
        $m = [regex]::Match($s, [regex]::Escape($className) + '\.DeviceID="([^"]+)"')
        if ($m.Success) { $id = $m.Groups[1].Value }
        return $id
    }
    try {
        $d2p = @(Get-WmiSafe -Class Win32_DiskDriveToDiskPartition -Optional)
        $p2l = @(Get-WmiSafe -Class Win32_LogicalDiskToPartition -Optional)
        foreach ($link in $d2p) {
            $diskDevId = & $getRefId $link.Antecedent 'Win32_DiskDrive'
            $partKey   = & $getRefId $link.Dependent  'Win32_DiskPartition'
            if ($diskDevId -eq '' -or $partKey -eq '') { continue }
            $idxM = [regex]::Match($diskDevId, 'PHYSICALDRIVE(\d+)')
            if (-not $idxM.Success) { continue }
            $idx = [int]$idxM.Groups[1].Value
            foreach ($l in $p2l) {
                $antPart = & $getRefId $l.Antecedent 'Win32_DiskPartition'
                if ($antPart -eq '' -or $antPart -ne $partKey) { continue }
                $logId = & $getRefId $l.Dependent 'Win32_LogicalDisk'
                if ($logId -ne '') {
                    if (-not $map.ContainsKey($idx)) { $map[$idx] = New-Object System.Collections.ArrayList }
                    if (-not ($map[$idx] -contains $logId)) { [void]$map[$idx].Add($logId) }
                }
            }
        }
    } catch { }
    return $map
}

function Get-SeekPenaltyInfo {
    $out = @{}
    $code = @'
using System;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

public static class WScanDiskMedia
{
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    private static extern SafeFileHandle CreateFileW(string lpFileName, uint dwDesiredAccess,
        uint dwShareMode, IntPtr lpSecurityAttributes, uint dwCreationDisposition,
        uint dwFlagsAndAttributes, IntPtr hTemplateFile);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool DeviceIoControl(SafeFileHandle hDevice, uint dwIoControlCode,
        IntPtr lpInBuffer, uint nInBufferSize, IntPtr lpOutBuffer, uint nOutBufferSize,
        out uint lpBytesReturned, IntPtr lpOverlapped);

    [StructLayout(LayoutKind.Sequential)]
    private struct STORAGE_PROPERTY_QUERY
    {
        public uint PropertyId;
        public uint QueryType;
        public byte AdditionalParameters;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct DEVICE_SEEK_PENALTY_DESCRIPTOR
    {
        public uint Version;
        public uint Size;
        public byte IncursSeekPenalty;
    }

    public static int Query(int index)
    {
        SafeFileHandle h = CreateFileW(@"\\.\PhysicalDrive" + index, 0, 3, IntPtr.Zero, 3, 0, IntPtr.Zero);
        if (h.IsInvalid) return -1;
        try
        {
            STORAGE_PROPERTY_QUERY q = new STORAGE_PROPERTY_QUERY();
            q.PropertyId = 7;
            q.QueryType = 0;
            int qSize = Marshal.SizeOf(q);
            IntPtr qPtr = Marshal.AllocHGlobal(qSize);
            IntPtr dPtr = IntPtr.Zero;
            try
            {
                Marshal.StructureToPtr(q, qPtr, false);
                DEVICE_SEEK_PENALTY_DESCRIPTOR d = new DEVICE_SEEK_PENALTY_DESCRIPTOR();
                int dSize = Marshal.SizeOf(d);
                dPtr = Marshal.AllocHGlobal(dSize);
                uint returned;
                bool ok = DeviceIoControl(h, 0x002D1400, qPtr, (uint)qSize, dPtr, (uint)dSize, out returned, IntPtr.Zero);
                if (!ok) return -1;
                d = (DEVICE_SEEK_PENALTY_DESCRIPTOR)Marshal.PtrToStructure(dPtr, typeof(DEVICE_SEEK_PENALTY_DESCRIPTOR));
                return d.IncursSeekPenalty != 0 ? 1 : 0;
            }
            finally
            {
                Marshal.FreeHGlobal(qPtr);
                if (dPtr != IntPtr.Zero) Marshal.FreeHGlobal(dPtr);
            }
        }
        finally { h.Close(); }
    }
}
'@
    try {
        if (-not ('WScanDiskMedia' -as [type])) {
            Add-Type -TypeDefinition $code -ErrorAction Stop | Out-Null
        }
        for ($i = 0; $i -lt 16; $i++) {
            $r = -1
            try { $r = [WScanDiskMedia]::Query($i) } catch { $r = -1 }
            if ($r -eq 1) { $out[$i] = $true }
            elseif ($r -eq 0) { $out[$i] = $false }
        }
    } catch {
        Add-Warn 'disk-media' ('无法调用接口判断 SSD/HDD：' + $_.Exception.Message)
    }
    return $out
}

function Get-StorageFacts {
    $result = [ordered]@{ physicalDisks = @(); volumes = @(); optical = @() }
    $letterMap = Get-DiskLetterMap
    $wmiDisks = @(Get-WmiSafe -Class Win32_DiskDrive)

    $pd = @()
    if ($script:HasCim) {
        try {
            $pd = @(Get-CimInstance -Namespace 'root/Microsoft/Windows/Storage' -ClassName MSFT_PhysicalDisk -ErrorAction Stop)
        } catch { $pd = @() }
    }

    $typeMap = @{ 0 = '未知'; 3 = 'HDD'; 4 = 'SSD'; 5 = 'SCM' }
    $busMap = @{ 0 = 'Unknown'; 1 = 'SCSI'; 2 = 'ATAPI'; 3 = 'ATA'; 4 = 'IEEE1394'; 5 = 'SSA'; 6 = 'FibreChannel'; 7 = 'USB'; 8 = 'RAID'; 9 = 'iSCSI'; 10 = 'SAS'; 11 = 'SATA'; 12 = 'SD'; 13 = 'MMC'; 14 = 'Virtual'; 15 = 'FileBackedVirtual'; 16 = 'StorageSpaces'; 17 = 'NVMe'; 18 = 'SCM'; 19 = 'UFS' }
    # MSFT_PhysicalDisk.HealthStatus：0=Healthy 1=Warning 2=Unhealthy 5=Unknown
    $healthMap = @{ 0 = '健康'; 1 = '警告'; 2 = '异常'; 5 = '未知' }
    $opMap = @{ 0 = '未知'; 1 = '正常'; 2 = '降级'; 3 = '过载'; 4 = '预示故障'; 5 = '错误'; 6 = '不可恢复错误'; 7 = '启动中'; 8 = '停止中'; 9 = '已停止'; 10 = '服务中'; 11 = '无接触'; 12 = '中止命令'; 13 = '中止命令'; 14 = '未知'; 15 = '正常'; 16 = '正常' }

    $diskList = New-Object System.Collections.ArrayList

    if ($pd.Count -gt 0) {
        foreach ($d in $pd) {
            $media = '未知'
            try {
                $mt = [int]$d.MediaType
                if ($typeMap.ContainsKey($mt)) { $media = $typeMap[$mt] }
            } catch { }
            $bus = ''
            try {
                $bt = [int]$d.BusType
                if ($busMap.ContainsKey($bt)) { $bus = $busMap[$bt] }
            } catch { }
            $health = ''
            try {
                $hs = [int]$d.HealthStatus
                if ($healthMap.ContainsKey($hs)) { $health = $healthMap[$hs] }
            } catch { }

            $idx = -1
            try { $idx = [int]$d.DeviceId } catch { }

            $serial = ([string]$d.SerialNumber).Trim()
            if ($script:Redacted -and $serial -ne '') { $serial = Mask-Text $serial }

            $letters = @()
            if ($idx -ge 0 -and $letterMap.ContainsKey($idx)) { $letters = @($letterMap[$idx]) }

            $opText = ''
            try {
                $ops = @()
                foreach ($o in @($d.OperationalStatus)) {
                    $oi = -1
                    try { $oi = [int]$o } catch { }
                    if ($opMap.ContainsKey($oi)) { $ops += $opMap[$oi] } else { $ops += ([string]$o) }
                }
                $opText = ($ops -join ',')
            } catch { }

            [void]$diskList.Add([ordered]@{
                index        = $idx
                model        = ([string]$d.FriendlyName).Trim()
                media        = $media
                bus          = $bus
                sizeBytes    = $d.Size
                sizeText     = Format-Size $d.Size
                spindleRPM   = $d.SpindleSpeed
                health       = $health
                operational  = $opText
                firmware     = ([string]$d.FirmwareVersion).Trim()
                serial       = $serial
                letters      = $letters
                source       = 'MSFT_PhysicalDisk'
            })
        }
    } else {
        $seek = Get-SeekPenaltyInfo
        foreach ($d in $wmiDisks) {
            $idx = -1
            try { $idx = [int]$d.Index } catch { }
            $media = '未知'
            if ($idx -ge 0 -and $seek.ContainsKey($idx)) {
                if ($seek[$idx]) { $media = 'HDD' } else { $media = 'SSD' }
            } else {
                $modelU = ([string]$d.Model).ToUpperInvariant()
                if ($modelU -match 'SSD|NVME|SOLID STATE|M\.2') { $media = 'SSD（型号推断）' }
                elseif ($modelU -match 'HDD|HARD DISK|ROTATIONAL') { $media = 'HDD（型号推断）' }
            }

            $bus = [string]$d.InterfaceType
            $serial = ([string]$d.SerialNumber).Trim()
            if ($script:Redacted -and $serial -ne '') { $serial = Mask-Text $serial }
            $letters = @()
            if ($idx -ge 0 -and $letterMap.ContainsKey($idx)) { $letters = @($letterMap[$idx]) }

            [void]$diskList.Add([ordered]@{
                index        = $idx
                model        = ([string]$d.Model).Trim()
                media        = $media
                bus          = $bus
                sizeBytes    = $d.Size
                sizeText     = Format-Size $d.Size
                spindleRPM   = $null
                health       = [string]$d.Status
                operational  = ''
                firmware     = ([string]$d.FirmwareRevision).Trim()
                serial       = $serial
                letters      = $letters
                source       = 'Win32_DiskDrive'
            })
        }
    }
    $result['physicalDisks'] = $diskList

    $driveTypeMap = @{ 0 = '未知'; 1 = '无根目录'; 2 = '可移动磁盘'; 3 = '本地磁盘'; 4 = '网络驱动器'; 5 = '光驱'; 6 = '内存盘' }
    $vols = @(Get-WmiSafe -Class Win32_LogicalDisk)
    $volList = New-Object System.Collections.ArrayList
    foreach ($v in $vols) {
        $dt = -1
        try { $dt = [int]$v.DriveType } catch { }
        $typeName = '未知'
        if ($driveTypeMap.ContainsKey($dt)) { $typeName = $driveTypeMap[$dt] }

        $size = $null
        $free = $null
        try { if ($null -ne $v.Size) { $size = [uint64]$v.Size } } catch { }
        try { if ($null -ne $v.FreeSpace) { $free = [uint64]$v.FreeSpace } } catch { }

        $used = $null
        $pct = $null
        if ($null -ne $size -and $null -ne $free) {
            $used = $size - $free
            if ($size -gt 0) { $pct = [math]::Round((([double]$used / [double]$size) * 100), 1) }
        }

        [void]$volList.Add([ordered]@{
            letter       = [string]$v.DeviceID
            label        = [string]$v.VolumeName
            fs           = [string]$v.FileSystem
            driveType    = $typeName
            driveTypeCode = $dt
            totalBytes   = $size
            totalText    = Format-Size $size
            freeBytes    = $free
            freeText     = Format-Size $free
            usedBytes    = $used
            usedText     = Format-Size $used
            usedPercent  = $pct
            compressed   = $v.Compressed
            description  = [string]$v.Description
            provider     = [string]$v.ProviderName
        })
    }
    $result['volumes'] = $volList

    $cd = @(Get-WmiSafe -Class Win32_CDROMDrive -Optional)
    $cdList = New-Object System.Collections.ArrayList
    foreach ($c in $cd) {
        [void]$cdList.Add([ordered]@{
            drive   = [string]$c.Drive
            name    = ([string]$c.Caption).Trim()
            media   = [string]$c.MediaType
            size    = Format-Size $c.Size
            status  = [string]$c.Status
        })
    }
    $result['optical'] = $cdList

    return $result
}
# ============================================================
#  网络
# ============================================================
function Get-NetworkFacts {
    $adapters = @(Get-WmiSafe -Class Win32_NetworkAdapter -Optional)
    $configs  = @(Get-WmiSafe -Class Win32_NetworkAdapterConfiguration -Filter 'IPEnabled=True' -Optional)

    $byIndex = @{}
    foreach ($a in $adapters) {
        try { $byIndex[[int]$a.Index] = $a } catch { }
    }

    $list = New-Object System.Collections.ArrayList
    foreach ($c in $configs) {
        $idx = -1
        try { $idx = [int]$c.Index } catch { }

        $name = ''
        $adapterType = ''
        $speedMbps = $null
        $connStatus = ''
        if ($byIndex.ContainsKey($idx)) {
            $a = $byIndex[$idx]
            $name = [string]$a.NetConnectionID
            if ($name -eq '') { $name = [string]$a.Name }
            $adapterType = [string]$a.AdapterType
            # AdapterType 对无线网卡常误报为"以太网 802.3"，按名称特征修正
            $wifiTxt = ([string]$a.Name + ' ' + [string]$a.NetConnectionID + ' ' + [string]$c.Description)
            if ($wifiTxt -match 'Wireless|Wi-?Fi|WLAN|802\.11|无线') { $adapterType = 'WLAN 无线' }
            try {
                if ($null -ne $a.Speed -and [uint64]$a.Speed -gt 0) {
                    $speedMbps = [math]::Round(([double]$a.Speed / 1000000), 0)
                }
            } catch { }
            try { $connStatus = [string]$a.NetConnectionStatus } catch { }
        }
        if ($name -eq '') { $name = [string]$c.Description }

        $mac = [string]$c.MACAddress
        if ($script:Redacted -and $mac -ne '') { $mac = ($mac -replace '[0-9A-Fa-f]', '*') }

        $ips = @()
        $subnets = @()
        $gateways = @()
        $dns = @()
        try { $ips = @($c.IPAddress) } catch { }
        try { $subnets = @($c.IPSubnet) } catch { }
        try { $gateways = @($c.DefaultIPGateway) } catch { }
        try { $dns = @($c.DNSServerSearchOrder) } catch { }

        $v4 = @()
        $v6 = @()
        foreach ($ip in $ips) {
            $s = [string]$ip
            if ($s -eq '') { continue }
            if ($s.Contains(':')) { $v6 += $s } else { $v4 += $s }
        }

        $dhcp = $null
        try { $dhcp = [bool]$c.DHCPEnabled } catch { }

        [void]$list.Add([ordered]@{
            name        = $name
            description = [string]$c.Description
            type        = $adapterType
            status      = $connStatus
            mac         = $mac
            ipv4        = $v4
            ipv6        = $v6
            subnet      = $subnets
            gateway     = $gateways
            dns         = $dns
            dhcp        = $dhcp
            dnsHostName = [string]$c.DNSHostName
            dnsDomain   = [string]$c.DNSDomain
            speedMbps   = $speedMbps
        })
    }
    return $list
}

# ============================================================
#  安全（杀毒 / 防火墙 / 启动 / TPM / BitLocker / UAC）
# ============================================================
function Decode-AvState {
    param([int]$State)
    $enabled  = (($State -band 0x1000) -ne 0)
    $upToDate = (($State -band 0x10) -eq 0)
    return [ordered]@{ enabled = $enabled; upToDate = $upToDate }
}

function Get-SecurityFacts {
    $r = [ordered]@{
        antivirus  = @()
        defender   = [ordered]@{ available = $false }
        firewall   = [ordered]@{ available = $false; domain = $null; private = $null; public = $null }
        secureBoot = ''
        tpm        = [ordered]@{ present = $false }
        bitlocker  = @()
        uac        = [ordered]@{}
    }

    $avList = New-Object System.Collections.ArrayList
    $seen = @{}

    $av = @(Get-WmiSafe -Class AntiVirusProduct -Namespace 'root/SecurityCenter2' -Optional)
    foreach ($p in $av) {
        $name = ''
        try { $name = [string]$p.displayName } catch { }
        if ($name -eq '') { continue }
        $state = 0
        try { $state = [int]$p.productState } catch { }
        $dec = Decode-AvState $state
        $last = ''
        try {
            $d = Convert-WmiDate $p.timestamp
            if ($null -ne $d) { $last = $d.ToString('yyyy-MM-dd HH:mm:ss') }
        } catch { }

        [void]$avList.Add([ordered]@{
            name       = $name
            enabled    = $dec.enabled
            upToDate   = $dec.upToDate
            stateHex   = ('0x{0:X}' -f $state)
            source     = 'SecurityCenter2'
            lastReport = $last
        })
        $seen[$name.ToLowerInvariant()] = $true
    }

    if (Get-Command Get-MpComputerStatus -ErrorAction SilentlyContinue) {
        try {
            $mp = Get-MpComputerStatus -ErrorAction Stop
            $sigTime = ''
            try {
                if ($null -ne $mp.AntivirusSignatureLastUpdated) {
                    $sigTime = ([datetime]$mp.AntivirusSignatureLastUpdated).ToString('yyyy-MM-dd HH:mm:ss')
                }
            } catch { }
            $tamper = $null
            try { $tamper = $mp.IsTamperProtected } catch { }
            $def = [ordered]@{
                available           = $true
                antivirusEnabled    = $mp.AntivirusEnabled
                realTimeProtection  = $mp.RealTimeProtectionEnabled
                antispywareEnabled  = $mp.AntispywareEnabled
                signatureVersion    = [string]$mp.AntivirusSignatureVersion
                signatureUpdated    = $sigTime
                engineVersion       = [string]$mp.AMEngineVersion
                productVersion      = [string]$mp.AMProductVersion
                tamperProtected     = $tamper
            }
            $r['defender'] = $def
            if (-not $seen.ContainsKey('windows defender')) {
                $enabled = $false
                try { $enabled = [bool]$mp.AntivirusEnabled } catch { }
                if ($enabled) {
                    [void]$avList.Add([ordered]@{
                        name       = 'Microsoft Defender'
                        enabled    = $enabled
                        upToDate   = $true
                        stateHex   = ''
                        source     = 'Get-MpComputerStatus'
                        lastReport = $sigTime
                    })
                }
            }
        } catch {
            Add-Warn 'defender' ('读取 Defender 状态失败：' + $_.Exception.Message)
        }
    }

    # 补充检测：无论 SecurityCenter2 是否返回结果，都再用「服务名 + 已安装软件名」关键词扫一遍。
    # 部分杀软（如火绒某些版本）不一定登记在 SecurityCenter2，仅靠第一来源会漏报。
    $keywords = @(Get-Cfg $script:Config 'avFallbackKeywords' @())
    if ($keywords.Count -gt 0) {
        $svcs = @(Get-WmiSafe -Class Win32_Service -Optional)
        foreach ($s in $svcs) {
            # 已停止的服务视为卸载残留，不作为杀软存在证据（已安装软件匹配层会兜底）
            if ([string]$s.State -ne 'Running') { continue }
            $txt = [string]$s.Name
            try { $txt = $txt + ' ' + [string]$s.DisplayName + ' ' + [string]$s.PathName } catch { }
            foreach ($kw in $keywords) {
                $k = [string]$kw
                if ($k -eq '') { continue }
                # Defender 已由 SecurityCenter2 / Get-MpComputerStatus 准确覆盖，跳过服务匹配避免重复与误报
                if ($k -match 'Defender') { continue }
                # 关键词按正则处理（兼容普通词，也支持 "360(?![\d.])" 这类防误报写法）
                $hit = $false
                try { $hit = ($txt -match $k) } catch { $hit = $false }
                if ($hit) {
                    $nm = [string]$s.DisplayName
                    if ($nm -eq '') { $nm = [string]$s.Name }
                    if (-not $seen.ContainsKey($nm.ToLowerInvariant())) {
                        [void]$avList.Add([ordered]@{
                            name       = $nm
                            enabled    = ([string]$s.State -eq 'Running')
                            upToDate   = $null
                            stateHex   = ''
                            source     = '服务名匹配'
                            lastReport = ''
                        })
                        $seen[$nm.ToLowerInvariant()] = $true
                    }
                    break
                }
            }
        }

        # 已安装软件名匹配（注册表卸载项，64/32 位 + 当前用户）
        $uninstPaths = @(
            'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
        )
        foreach ($up in $uninstPaths) {
            $items = $null
            try { $items = Get-ItemProperty -Path $up -ErrorAction SilentlyContinue } catch { $items = $null }
            if ($null -eq $items) { continue }
            foreach ($it in @($items)) {
                $dn = ''
                try { $dn = [string]$it.DisplayName } catch { }
                if ($dn -eq '') { continue }
                foreach ($kw in $keywords) {
                    $k = [string]$kw
                    if ($k -eq '') { continue }
                    $hit = $false
                    try { $hit = ($dn -match $k) } catch { $hit = $false }
                    if ($hit) {
                        $key = $dn.ToLowerInvariant()
                        if (-not $seen.ContainsKey($key)) {
                            [void]$avList.Add([ordered]@{
                                name       = $dn
                                enabled    = $null
                                upToDate   = $null
                                stateHex   = ''
                                source     = '已安装软件匹配'
                                lastReport = ''
                            })
                            $seen[$key] = $true
                        }
                        break
                    }
                }
            }
        }
    }

    # 若存在其他杀软而 Defender 处于禁用状态，补充说明（Windows 的正常接管行为）
    if ($r['defender'].available -and -not [bool]$r['defender'].antivirusEnabled) {
        foreach ($a in $avList) {
            $nm = [string]$a.name
            if ($nm -match 'Defender') { continue }
            if ($a.enabled -eq $true -or $a.enabled -eq $null) {
                $r['defender']['note'] = ('检测到其他安全软件（' + $nm + '），Defender 被接管后自动关闭属正常现象。')
                break
            }
        }
    }
    $r['antivirus'] = $avList

    # 防火墙
    try {
        $pol = New-Object -ComObject HNetCfg.FwPolicy2
        $fw = [ordered]@{ available = $true; domain = $null; private = $null; public = $null }
        try { $fw['domain'] = [bool]$pol.FirewallEnabled(1) } catch { }
        try { $fw['private'] = [bool]$pol.FirewallEnabled(2) } catch { }
        try { $fw['public'] = [bool]$pol.FirewallEnabled(4) } catch { }
        $r['firewall'] = $fw
    } catch {
        Add-Warn 'firewall' ('无法读取防火墙状态：' + $_.Exception.Message)
    }

    # 安全启动
    $sb = ''
    if (Get-Command Confirm-SecureBootUEFI -ErrorAction SilentlyContinue) {
        try {
            if (Confirm-SecureBootUEFI) { $sb = '已启用' } else { $sb = '未启用' }
        } catch { $sb = '不支持（Legacy BIOS 或权限不足）' }
    } else {
        $sb = '系统不支持'
    }
    $r['secureBoot'] = $sb

    # TPM
    $tpm = [ordered]@{ present = $false; version = ''; enabled = $null; activated = $null; manufacturer = '' }
    if (Get-Command Get-Tpm -ErrorAction SilentlyContinue) {
        try {
            $t = Get-Tpm -ErrorAction Stop
            $tpm['present'] = [bool]$t.TpmPresent
            $tpm['enabled'] = [bool]$t.TpmEnabled
            $tpm['activated'] = [bool]$t.TpmActivated
        } catch { }
    }
    if (-not $tpm['present']) {
        $wt = @(Get-WmiSafe -Class Win32_Tpm -Namespace 'root/cimv2/security/microsofttpm' -Optional)
        if ($wt.Count -gt 0) {
            $t0 = $wt[0]
            $tpm['present'] = $true
            try { $tpm['version'] = ([string]$t0.SpecVersion).Trim() } catch { }
            try { $tpm['enabled'] = [bool]$t0.IsEnabled_InitialValue } catch { }
            try { $tpm['activated'] = [bool]$t0.IsActivated_InitialValue } catch { }
            try { $tpm['manufacturer'] = ([string]$t0.ManufacturerIdTxt).Trim() } catch { }
        }
    }
    $r['tpm'] = $tpm

    # BitLocker
    $blList = New-Object System.Collections.ArrayList
    if (Get-Command Get-BitLockerVolume -ErrorAction SilentlyContinue) {
        try {
            $bl = @(Get-BitLockerVolume -ErrorAction Stop)
            foreach ($v in $bl) {
                [void]$blList.Add([ordered]@{
                    mountPoint = [string]$v.MountPoint
                    status     = [string]$v.VolumeStatus
                    protection = [string]$v.ProtectionStatus
                    method     = [string]$v.EncryptionMethod
                })
            }
        } catch {
            if ($script:IsAdmin) {
                Add-Warn 'bitlocker' ('读取 BitLocker 状态失败：' + $_.Exception.Message)
            }
        }
    }
    $r['bitlocker'] = $blList

    # UAC
    $uac = [ordered]@{ enabled = $null; level = $null; levelText = '' }
    try {
        $k = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' -ErrorAction Stop
        if ($null -ne $k.EnableLUA) { $uac['enabled'] = ([int]$k.EnableLUA -eq 1) }
        if ($null -ne $k.ConsentPromptBehaviorAdmin) {
            $lvl = [int]$k.ConsentPromptBehaviorAdmin
            $uac['level'] = $lvl
            $map = @{
                0 = '从不通知'; 1 = '仅应用更改时通知（不降低桌面亮度）';
                2 = '仅应用更改时通知（降低桌面亮度）'; 5 = '始终通知'
            }
            if ($map.ContainsKey($lvl)) { $uac['levelText'] = $map[$lvl] }
        }
        if ($uac['enabled'] -eq $false -and $uac['levelText'] -eq '') { $uac['levelText'] = 'UAC 已被完全关闭' }
    } catch { }
    $r['uac'] = $uac

    return $r
}
# ============================================================
#  已安装软件
# ============================================================
function Normalize-Date {
    param([string]$Text)
    if ($Text -match '^\d{8}$') {
        return ($Text.Substring(0,4) + '-' + $Text.Substring(4,2) + '-' + $Text.Substring(6,2))
    }
    return $Text
}

function Get-InstalledSoftware {
    $paths = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKCU:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )
    $scopes = @('本机64位', '本机32位', '当前用户', '当前用户32位')
    $seen = @{}
    $list = New-Object System.Collections.ArrayList

    for ($i = 0; $i -lt $paths.Count; $i++) {
        $items = @()
        try { $items = @(Get-ItemProperty -Path $paths[$i] -ErrorAction Stop) } catch { continue }

        foreach ($it in $items) {
            $name = ''
            try { $name = [string]$it.DisplayName } catch { continue }
            if ($name -eq '' -or $name -match '^\s+$') { continue }

            $sysComp = $null
            try { $sysComp = $it.SystemComponent } catch { }
            if ($null -ne $sysComp -and [int]$sysComp -eq 1) { continue }

            $parent = ''
            try { $parent = [string]$it.ParentKeyName } catch { }
            if ($parent -ne '') { continue }

            $ver = ''
            try { $ver = [string]$it.DisplayVersion } catch { }
            $key = $name.Trim().ToLowerInvariant() + '|' + $ver
            if ($seen.ContainsKey($key)) { continue }
            $seen[$key] = $true

            $pub = ''
            try { $pub = [string]$it.Publisher } catch { }
            $inst = ''
            try { $inst = Normalize-Date ([string]$it.InstallDate) } catch { }
            $loc = ''
            try { $loc = [string]$it.InstallLocation } catch { }

            $sizeMB = $null
            try {
                if ($null -ne $it.EstimatedSize -and [int64]$it.EstimatedSize -gt 0) {
                    $sizeMB = [math]::Round(([double]$it.EstimatedSize / 1024), 1)
                }
            } catch { }

            [void]$list.Add([ordered]@{
                name            = $name.Trim()
                version         = $ver
                publisher       = $pub.Trim()
                installDate     = $inst
                installLocation = $loc.Trim()
                sizeMB          = $sizeMB
                scope           = $scopes[$i]
            })
        }
    }
    return @($list | Sort-Object { $_.name })
}

function Get-StoreApps {
    $out = New-Object System.Collections.ArrayList
    if (-not (Get-Command Get-AppxPackage -ErrorAction SilentlyContinue)) { return $out }
    try {
        $apps = @(Get-AppxPackage -ErrorAction Stop)
        foreach ($a in $apps) {
            try { if ($a.IsFramework) { continue } } catch { }
            try { if ([string]$a.SignatureKind -eq 'System') { continue } } catch { }
            [void]$out.Add([ordered]@{
                name      = [string]$a.Name
                version   = [string]$a.Version
                publisher = [string]$a.Publisher
                install   = [string]$a.InstallLocation
            })
        }
    } catch {
        Add-Warn 'appx' ('读取商店应用失败：' + $_.Exception.Message)
    }
    return $out
}

function Get-RuntimeFacts {
    param($Software)
    $r = [ordered]@{ dotnetFramework = ''; dotnetCore = @(); directX = ''; vcRedist = @() }

    try {
        $k = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full' -ErrorAction Stop
        $rel = 0
        try { $rel = [int]$k.Release } catch { }
        $pairs = @(
            @{ v = 533320; n = '4.8.1' }, @{ v = 528040; n = '4.8' }, @{ v = 461808; n = '4.7.2' },
            @{ v = 461308; n = '4.7.1' }, @{ v = 460798; n = '4.7' }, @{ v = 394802; n = '4.6.2' },
            @{ v = 394254; n = '4.6.1' }, @{ v = 393295; n = '4.6' }, @{ v = 379893; n = '4.5.2' },
            @{ v = 378675; n = '4.5.1' }, @{ v = 378389; n = '4.5' }
        )
        foreach ($p in $pairs) {
            if ($rel -ge $p.v) { $r['dotnetFramework'] = $p.n; break }
        }
    } catch { }

    $core = @()
    $dirs = @(
        'C:\Program Files\dotnet\shared\Microsoft.NETCore.App',
        'C:\Program Files\dotnet\shared\Microsoft.WindowsDesktop.App'
    )
    foreach ($d in $dirs) {
        try {
            if (Test-Path -LiteralPath $d) {
                foreach ($x in @(Get-ChildItem -LiteralPath $d -Directory -ErrorAction Stop)) {
                    if ($core -notcontains $x.Name) { $core += $x.Name }
                }
            }
        } catch { }
    }
    $r['dotnetCore'] = @($core | Sort-Object)

    try {
        $dx = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\DirectX' -ErrorAction Stop
        $r['directX'] = [string]$dx.Version
    } catch { }

    $vc = @()
    foreach ($s in @($Software)) {
        $n = [string]$s.name
        if ($n -match 'Visual C\+\+') { $vc += $n }
    }
    $r['vcRedist'] = @($vc | Sort-Object -Unique)

    return $r
}

function Get-SoftwareFacts {
    $items = @(Get-InstalledSoftware)
    $store = @()
    $scanCfg = Get-Cfg $script:Config 'scan' $null
    if ($Mode -eq 'Full' -and [bool](Get-Cfg $scanCfg 'includeStoreApps' $true)) {
        $store = @(Get-StoreApps)
    }
    $runtimes = Get-RuntimeFacts $items

    return [ordered]@{
        total         = $items.Count
        items         = $items
        storeAppCount = $store.Count
        storeApps     = $store
        runtimes      = $runtimes
    }
}
# ============================================================
#  AI 软件识别（启发式：软件清单 + 进程 + 服务 + 目录 + 模型文件）
# ============================================================
function Add-AiFinding {
    param(
        $Map,
        [string]$Name,
        [string]$Category,
        [string]$Evidence,
        [int]$Score,
        [string]$Version
    )
    if ($Name -eq '') { return }
    $k = $Name.ToLowerInvariant()
    if (-not $Map.ContainsKey($k)) {
        $Map[$k] = [ordered]@{
            name       = $Name
            category   = $Category
            version    = ''
            confidence = 0
            evidence   = (New-Object System.Collections.ArrayList)
        }
    }
    $f = $Map[$k]
    if ($Version -ne '' -and $f['version'] -eq '') { $f['version'] = $Version }
    if ($Evidence -ne '' -and -not ($f['evidence'] -contains $Evidence)) {
        [void]$f['evidence'].Add($Evidence)
    }
    if ($Score -gt $f['confidence']) { $f['confidence'] = $Score }
}

function Get-AiFacts {
    param($Software, $StoreApps)
    $findings = @{}
    $rules = @(Get-Cfg $script:Config 'aiKeywords' @())
    $softwareArr = @($Software)
    $storeArr = @($StoreApps)

    $rules2 = @()
    foreach ($rule in $rules) {
        $pat  = [string](Get-Cfg $rule 'pattern' '')
        $disp = [string](Get-Cfg $rule 'name' '')
        $cat  = [string](Get-Cfg $rule 'category' 'AI')
        if ($pat -eq '' -or $disp -eq '') { continue }
        $rx = $null
        try {
            $rx = New-Object System.Text.RegularExpressions.Regex($pat, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
        } catch {
            $rx = $null
        }
        if ($null -eq $rx) { continue }
        $rules2 += [ordered]@{ rx = $rx; name = $disp; category = $cat }
    }

    # 1) 已安装软件
    foreach ($r0 in $rules2) {
        foreach ($s in $softwareArr) {
            $nm = [string]$s.name
            if ($nm -eq '') { continue }
            if ($r0['rx'].IsMatch($nm)) {
                Add-AiFinding -Map $findings -Name $r0['name'] -Category $r0['category'] -Evidence ('已安装：' + $nm + ' ' + [string]$s.version) -Score 80 -Version ([string]$s.version)
            }
        }
    }

    # 2) 商店应用
    foreach ($r0 in $rules2) {
        foreach ($s in $storeArr) {
            $nm = [string]$s.name
            if ($nm -eq '') { continue }
            if ($r0['rx'].IsMatch($nm)) {
                Add-AiFinding -Map $findings -Name $r0['name'] -Category $r0['category'] -Evidence ('商店应用：' + $nm) -Score 75 -Version ([string]$s.version)
            }
        }
    }

    # 3) 运行中的进程
    $procNames = @()
    try {
        $procNames = @(Get-Process -ErrorAction Stop | ForEach-Object { $_.ProcessName })
    } catch { }
    foreach ($r0 in $rules2) {
        foreach ($pn in $procNames) {
            $p = [string]$pn
            if ($p -eq '') { continue }
            if ($r0['rx'].IsMatch($p)) {
                Add-AiFinding -Map $findings -Name $r0['name'] -Category $r0['category'] -Evidence ('进程运行中：' + $p) -Score 95 -Version ''
            }
        }
    }

    # 4) 服务（仅完整模式）
    if ($Mode -eq 'Full') {
        $svcs = @(Get-WmiSafe -Class Win32_Service -Optional)
        foreach ($r0 in $rules2) {
            foreach ($sv in $svcs) {
                $txt = [string]$sv.Name
                try { $txt = $txt + ' ' + [string]$sv.DisplayName } catch { }
                if ($r0['rx'].IsMatch($txt)) {
                    Add-AiFinding -Map $findings -Name $r0['name'] -Category $r0['category'] -Evidence ('服务：' + [string]$sv.Name) -Score 90 -Version ''
                }
            }
        }
    }

    # 5) 典型安装/数据目录
    $paths = @(Get-Cfg $script:Config 'aiPaths' @())
    foreach ($p in $paths) {
        $raw = [string](Get-Cfg $p 'path' '')
        $nm  = [string](Get-Cfg $p 'name' '')
        $cat = [string](Get-Cfg $p 'category' 'AI')
        if ($raw -eq '' -or $nm -eq '') { continue }
        $full = Expand-Env $raw
        if (Test-Path -LiteralPath $full) {
            # 若该目录对应的软件本身已被前几层识别（如 "Ollama 程序目录" -> "Ollama"），
            # 则合并为已有条目的证据，避免低置信度重复行
            $base = $nm -replace '\s*(程序|数据|模型)?目录$', ''
            $bk = $base.ToLowerInvariant()
            if ($base -ne '' -and $base -ne $nm -and $findings.ContainsKey($bk)) {
                Add-AiFinding -Map $findings -Name $base -Category $cat -Evidence ('目录存在：' + $full) -Score 58 -Version ''
            } else {
                Add-AiFinding -Map $findings -Name $nm -Category $cat -Evidence ('目录存在：' + $full) -Score 55 -Version ''
            }
        }
    }

    # 6) 本地模型文件（限定时长，避免拖慢扫描）
    $scanCfg = Get-Cfg $script:Config 'scan' $null
    $doModel = [bool](Get-Cfg $scanCfg 'modelFileScan' $true)
    if ($Mode -eq 'Full' -and $doModel -and $PSVersionTable.PSVersion.Major -ge 5) {
        $roots = @()
        foreach ($x in @(Get-Cfg $script:Config 'aiModelRoots' @())) { $roots += (Expand-Env ([string]$x)) }
        $exts = @()
        foreach ($x in @(Get-Cfg $script:Config 'aiModelExtensions' @())) { $exts += ([string]$x).ToLowerInvariant() }
        $maxSec = [int](Get-Cfg $scanCfg 'modelScanSeconds' 15)
        $depth = [int](Get-Cfg $scanCfg 'modelScanDepth' 3)
        if ($maxSec -le 0) { $maxSec = 15 }

        $found = @{}
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        foreach ($root in $roots) {
            if ($sw.Elapsed.TotalSeconds -gt $maxSec) { break }
            if ($root -eq '') { continue }
            if (-not (Test-Path -LiteralPath $root)) { continue }
            try {
                $files = @(Get-ChildItem -LiteralPath $root -Recurse -Depth $depth -File -ErrorAction SilentlyContinue)
                foreach ($f in $files) {
                    if ($sw.Elapsed.TotalSeconds -gt $maxSec) { break }
                    $e = ''
                    try { $e = $f.Extension.ToLowerInvariant() } catch { }
                    if ($exts -contains $e) {
                        if (-not $found.ContainsKey($e)) { $found[$e] = New-Object System.Collections.ArrayList }
                        [void]$found[$e].Add($f.FullName)
                    }
                }
            } catch { }
        }

        foreach ($e in $found.Keys) {
            $arr = @($found[$e])
            $sample = [string]$arr[0]
            Add-AiFinding -Map $findings -Name ('本地模型文件 ' + $e) -Category '本地推理' -Evidence ('发现 ' + $arr.Count + ' 个文件，示例：' + $sample) -Score 45 -Version ''
        }
    }

    $out = New-Object System.Collections.ArrayList
    foreach ($f in $findings.Values) {
        $cnt = 0
        try { $cnt = @($f['evidence']).Count } catch { $cnt = 0 }
        if ($cnt -ge 2 -and $f['confidence'] -lt 99) {
            $f['confidence'] = [Math]::Min(99, [int]$f['confidence'] + 3)
        }
        [void]$out.Add($f)
    }
    $sorted = $out | Sort-Object { $_.confidence } -Descending
    return @($sorted)
}

# ============================================================
#  外设与健康（显示器 / 电池 / 异常设备 / 启动项）
# ============================================================
function Convert-Uint16Array {
    param([object]$Arr)
    if ($null -eq $Arr) { return '' }
    try {
        $chars = @()
        foreach ($n in @($Arr)) {
            if ([int]$n -gt 0) { $chars += [char][int]$n }
        }
        return (-join $chars).Trim()
    } catch { return '' }
}

function Get-PeripheralFacts {
    $r = [ordered]@{
        monitors       = @()
        battery        = [ordered]@{ present = $false }
        problemDevices = @()
        startup        = @()
    }

    # 显示器
    $mons = @(Get-WmiSafe -Class WmiMonitorID -Namespace 'root/wmi' -Optional)
    $dmons = @(Get-WmiSafe -Class Win32_DesktopMonitor -Optional)
    $monList = New-Object System.Collections.ArrayList
    $monIdx = 0
    foreach ($m in $mons) {
        $mn = Convert-Uint16Array $m.ManufacturerName
        $un = Convert-Uint16Array $m.UserFriendlyName
        # 部分面板 UserFriendlyName 为空，用 PNP 监视器名兜底
        if ($un -eq '') {
            try {
                if ($monIdx -lt $dmons.Count -and [string]$dmons[$monIdx].Name -ne '') { $un = [string]$dmons[$monIdx].Name }
            } catch { }
        }
        $monIdx++
        $sn = Convert-Uint16Array $m.SerialNumberID
        if ($script:Redacted -and $sn -ne '') { $sn = Mask-Text $sn }
        $year = $null
        try { $year = $m.YearOfManufacture } catch { }
        [void]$monList.Add([ordered]@{
            manufacturer = $mn
            name         = $un
            serial       = $sn
            year         = $year
            active       = $m.Active
        })
    }
    $r['monitors'] = $monList

    # 电池
    $bat = @(Get-WmiSafe -Class Win32_Battery -Optional)
    if ($bat.Count -gt 0) {
        $b = $bat[0]
        $design = $null
        $full = $null
        $health = $null
        try {
            $st = @(Get-WmiSafe -Class BatteryStaticData -Namespace 'root/wmi' -Optional)
            if ($st.Count -gt 0) { $design = $st[0].DesignedCapacity }
            $fc = @(Get-WmiSafe -Class BatteryFullChargedCapacity -Namespace 'root/wmi' -Optional)
            if ($fc.Count -gt 0) { $full = $fc[0].FullChargedCapacity }
            if ($null -ne $design -and $null -ne $full -and [double]$design -gt 0) {
                $health = [math]::Round((([double]$full / [double]$design) * 100), 1)
            }
        } catch { }

        $r['battery'] = [ordered]@{
            present       = $true
            name          = [string]$b.Name
            chargePercent = $b.EstimatedChargeRemaining
            status        = $b.BatteryStatus
            chemistry     = $b.Chemistry
            designCapacity = $design
            fullCapacity   = $full
            healthPercent  = $health
        }
    }

    # 异常设备
    $errMap = @{
        1 = '设备未正确配置'; 3 = '驱动未安装'; 10 = '设备无法启动'; 12 = '资源不足';
        14 = '需要重启'; 18 = '需要重装驱动'; 19 = '注册表损坏'; 21 = '系统正在移除设备';
        22 = '设备已禁用'; 24 = '设备不存在'; 28 = '未安装驱动程序'; 31 = '驱动无法加载';
        43 = '设备报告故障'; 45 = '设备未连接'
    }
    $pd = @(Get-WmiSafe -Class Win32_PnPEntity -Filter 'ConfigManagerErrorCode <> 0' -Optional)
    $pdList = New-Object System.Collections.ArrayList
    foreach ($d in $pd) {
        $code = -1
        try { $code = [int]$d.ConfigManagerErrorCode } catch { }
        $desc = ''
        if ($errMap.ContainsKey($code)) { $desc = $errMap[$code] }
        [void]$pdList.Add([ordered]@{
            name  = [string]$d.Name
            class = [string]$d.PNPClass
            code  = $code
            desc  = $desc
            status = [string]$d.Status
        })
    }
    $r['problemDevices'] = @($pdList | Select-Object -First 30)

    # 启动项
    $scanCfg = Get-Cfg $script:Config 'scan' $null
    if ($Mode -eq 'Full' -and [bool](Get-Cfg $scanCfg 'includeStartup' $true)) {
        $su = @(Get-WmiSafe -Class Win32_StartupCommand -Optional)
        $suList = New-Object System.Collections.ArrayList
        foreach ($s in $su) {
            $u = [string]$s.User
            if ($script:Redacted -and $u -ne '') { $u = Mask-Text $u 2 }
            [void]$suList.Add([ordered]@{
                name     = [string]$s.Name
                command  = [string]$s.Command
                location = [string]$s.Location
                user     = $u
            })
        }
        $r['startup'] = @($suList | Select-Object -First 60)
    }

    return $r
}
# ============================================================
#  报告组装
# ============================================================
function Build-Report {
    param(
        $System, $Os, $Cpu, $Memory, $Gpu, $Storage, $Network,
        $Security, $Software, $Ai, $Peripheral, [double]$Duration
    )

    $userName = [string]$env:USERNAME
    if ($script:RedactUser -and $userName -ne '') { $userName = Mask-Text $userName 2 }
    $domain = [string]$env:USERDOMAIN
    if ($script:RedactUser -and $domain -ne '') { $domain = Mask-Text $domain 2 }

    $tz = ''
    try { $tz = [TimeZoneInfo]::Local.Id } catch { }
    $culture = ''
    try { $culture = [System.Globalization.CultureInfo]::CurrentCulture.Name } catch { }

    $hostName = [string]$env:COMPUTERNAME
    if ($hostName -eq '') {
        try { $hostName = [Environment]::MachineName } catch { $hostName = '' }
    }

    # PROCESSOR_ARCHITEW6432 只在 32 位进程下存在；64 位进程回退到 PROCESSOR_ARCHITECTURE
    $osArch = [string]$env:PROCESSOR_ARCHITEW6432
    if ($osArch -eq '') { $osArch = [string]$env:PROCESSOR_ARCHITECTURE }

    $meta = [ordered]@{
        tool           = $script:ToolName
        toolVersion    = $script:ToolVersion
        schemaVersion  = $script:SchemaVersion
        scanTimeLocal  = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss zzz')
        scanTimeUtc    = (Get-Date).ToUniversalTime().ToString('yyyy-MM-dd HH:mm:ss') + 'Z'
        hostname       = $hostName
        domain         = $domain
        userName       = $userName
        isAdmin        = $script:IsAdmin
        is64BitProcess = $script:Is64
        psVersion      = $PSVersionTable.PSVersion.ToString()
        processArch    = [string]$env:PROCESSOR_ARCHITECTURE
        osArchitecture = $osArch
        timezone       = $tz
        culture        = $culture
        mode           = $Mode
        redacted       = [bool]($script:Redacted -or $script:RedactNetwork -or $script:RedactUser)
        durationSec    = [math]::Round($Duration, 2)
    }

    $cpuArr = @()
    if ($null -ne $Cpu) { $cpuArr = @($Cpu) }
    $gpuArr = @()
    if ($null -ne $Gpu) { $gpuArr = @($Gpu) }
    $netArr = @()
    if ($null -ne $Network) { $netArr = @($Network) }
    $aiArr = @()
    if ($null -ne $Ai) { $aiArr = @($Ai) }

    $report = [ordered]@{
        meta        = $meta
        system      = $System
        os          = $Os
        cpu         = $cpuArr
        memory      = $Memory
        gpu         = $gpuArr
        storage     = $Storage
        network     = $netArr
        security    = $Security
        software    = $Software
        ai          = $aiArr
        peripherals = $Peripheral
        errors      = @($script:Errors)
        warnings    = @($script:Warnings)
    }
    return $report
}

function Write-JsonReport {
    param($Report, [string]$Path)
    $json = $Report | ConvertTo-Json -Depth 12
    [System.IO.File]::WriteAllText($Path, $json, (New-Object System.Text.UTF8Encoding($false)))
    return $Path
}

# ============================================================
#  Agent 报告（自包含 Markdown：提示词 + 精简数据 + 输出契约）
# ============================================================
function Protect-AgentField {
    # 强制脱敏：无论 -Redact 是否开启，Agent 文件中的敏感字段始终打码。
    # 已含 * 的值说明已被 -Redact 处理过，直接返回避免二次打码。
    param([object]$Value)
    $s = [string]$Value
    if ($s -eq '') { return '' }
    if ($s -match '\*') { return $s }
    return (Mask-Text $s)
}

function Protect-AgentIp {
    param([object]$Value)
    $s = [string]$Value
    if ($s -eq '') { return '' }
    if ($s -match '\*') { return $s }
    # IPv4：保留前两段判断网络类型，后两段打码
    if ($s -match '^(\d{1,3}\.\d{1,3})\.\d{1,3}\.\d{1,3}$') { return ($Matches[1] + '.*.*') }
    # IPv6：只保留前缀
    if ($s.Contains(':')) { return ($s.Split(':')[0] + ':****') }
    return (Mask-Text $s)
}

function New-AgentReport {
    param($Report, [string]$Path)

    $m = $Report.meta
    $sb = New-Object System.Text.StringBuilder
    $nl = "`r`n"

    function A([string]$line) { [void]$sb.Append($line + $nl) }

    # ---- 第一部分：提示词 ----
    A '# WinScan 体检报告 → 给 AI Agent 的任务书'
    A ''
    A '> **使用方式**：把本文件全文复制粘贴给任意 AI Agent（ChatGPT / Claude / Copilot / Trae 等），即可获得诊断与修复方案。'
    A ''
    A '---'
    A ''
    A '## 第一部分：角色与任务（给 Agent 的提示词）'
    A ''
    A '你是资深 Windows 运维与硬件诊断专家。以下是一台真实 Windows 电脑的离线采集数据，由 WinScan 工具生成。请基于且仅基于这些数据完成诊断。'
    A ''
    A '### 任务'
    A '1. 找出影响稳定性、性能、安全的问题，按 P0（严重）/P1（警告）/P2（建议）分级'
    A '2. 每个问题给出：根因分析 → 修复步骤（含具体命令或界面路径）→ 风险标注'
    A '3. 数据缺失时不要臆造，明确写「未采集」，并给出补充采集命令'
    A '4. 命令需兼容 Windows PowerShell 5.1，标注是否需管理员权限'
    A ''
    A '### 约束'
    A '- 仅依据提供的数据，不要假设未提及的硬件或软件存在'
    A '- 涉及数据操作（格式化、清盘、改注册表）必须标注风险并要求二次确认'
    A '- 引用数据依据（「因为报告显示 X，所以建议 Y」），减少幻觉'
    A '- 如果机器完全健康，输出「未发现问题」并给可选优化建议'
    A ''
    A '---'
    A ''

    # ---- 第二部分：数据说明 ----
    A '## 第二部分：数据说明'
    A ''
    A '| 项目 | 值 |'
    A '|---|---|'
    A ('| 采集时间 | ' + [string]$m.scanTimeLocal + ' |')
    A ('| 采集模式 | ' + [string]$m.mode + '（Full=完整 / Fast=快速） |')
    A ('| 管理员权限 | ' + $(if ($m.isAdmin) { '是' } else { '否' }) + ' |')
    A '| 数据脱敏 | 是（序列号/MAC/IP/主机名/用户名已打码） |'
    A ('| 采集耗时 | ' + [string]$m.durationSec + ' 秒 |')
    A ''
    A '> 完整软件清单、Store 应用列表等原始数据在同目录 report.json 中，如需请向用户索取。'
    A ''
    A '---'
    A ''

    # ---- 第三部分：机器数据 ----
    A '## 第三部分：机器数据'
    A ''

    # 整机
    $s = $Report.system
    A '### 整机'
    A ('- 厂商：' + [string]$s.manufacturer)
    A ('- 型号：' + [string]$s.model)
    A ('- 序列号：' + (Protect-AgentField $s.serial))
    A ('- 机箱类型：' + [string]$s.chassisType)
    $bios = $s.bios
    A ('- BIOS：' + [string]$bios.vendor + ' ' + [string]$bios.version + '（' + [string]$bios.releaseDate + '）')
    $board = $s.board
    A ('- 主板：' + [string]$board.manufacturer + ' ' + [string]$board.product)
    A ''

    # 操作系统
    $o = $Report.os
    A '### 操作系统'
    A ('- 版本：' + [string]$o.caption + '（Build ' + [string]$o.build + '，' + [string]$o.arch + '）')
    A ('- 安装日期：' + [string]$o.installDate)
    A ('- 上次启动：' + [string]$o.lastBoot + '（运行 ' + [string]$o.uptimeHours + ' 小时）')
    A ('- 激活状态：' + [string]$o.activation)
    $hfCount = 0
    try { $hfCount = [int]$o.hotfixCount } catch { }
    $hfTop = @()
    foreach ($h in @($o.hotfixes) | Select-Object -First 3) { $hfTop += ([string]$h.id + '（' + [string]$h.date + '）') }
    A ('- 补丁：共 ' + $hfCount + ' 个，最近：' + ($hfTop -join '、'))
    A ''

    # 处理器
    A '### 处理器'
    foreach ($c in @($Report.cpu)) {
        A ('- ' + [string]$c.name + '，' + [string]$c.cores + ' 核 ' + [string]$c.threads + ' 线程，基准 ' + [string]$c.maxClockMHz + ' MHz')
    }
    A ''

    # 内存
    $mem = $Report.memory
    A '### 内存'
    A ('- 总容量：' + [string]$mem.totalGB + ' GB（' + [string]$mem.moduleCount + ' 条）')
    foreach ($mod in @($mem.modules)) {
        A ('  - ' + [string]$mod.manufacturer + ' ' + [string]$mod.sizeGB + 'GB ' + [string]$mod.type + ' ' + [string]$mod.configuredMHz + 'MHz（' + [string]$mod.slot + '）')
    }
    A ''

    # 显卡
    A '### 显卡'
    foreach ($g in @($Report.gpu)) {
        $line = '- ' + [string]$g.name
        if ($null -ne $g.vramGB) { $line += '，显存 ' + [string]$g.vramGB + 'GB' }
        $line += '，驱动 ' + [string]$g.driverVersion + '（' + [string]$g.driverDate + '）'
        if ([string]$g.resolution -ne '') { $line += '，分辨率 ' + [string]$g.resolution }
        A $line
    }
    A ''

    # 存储
    $st = $Report.storage
    A '### 存储'
    foreach ($d in @($st.physicalDisks)) {
        $line = '- 磁盘' + [string]$d.index + '：' + [string]$d.model
        $line += '（' + [string]$d.media + '/' + [string]$d.bus + '），' + [string]$d.sizeText
        $line += '，健康：' + [string]$d.health
        if ([string]$d.operational -ne '') { $line += '，状态：' + [string]$d.operational }
        A $line
    }
    foreach ($v in @($st.volumes)) {
        $code = -1
        try { $code = [int]$v.driveTypeCode } catch { }
        if ($code -eq 4 -or $code -eq 5) { continue }
        $line = '- ' + [string]$v.letter + '：' + [string]$v.usedText + '/' + [string]$v.totalText
        if ($null -ne $v.usedPercent) { $line += '（' + [string]$v.usedPercent + '%）' }
        $line += '，' + [string]$v.fs
        if ([string]$v.label -ne '') { $line += '，卷标：' + [string]$v.label }
        A $line
    }
    A ''

    # 网络
    A '### 网络'
    foreach ($n in @($Report.network)) {
        $ip4 = @(); foreach ($ip in @($n.ipv4)) { $ip4 += (Protect-AgentIp $ip) }
        $gw = @(); foreach ($g in @($n.gateway)) { $gw += (Protect-AgentIp $g) }
        $dns = @(); foreach ($d in @($n.dns)) { $dns += (Protect-AgentIp $d) }
        $line = '- ' + [string]$n.name + '：' + [string]$n.type
        $line += '，IPv4=' + ($ip4 -join '/')
        if ($gw.Count -gt 0) { $line += '，网关=' + ($gw -join '/') }
        if ($dns.Count -gt 0) { $line += '，DNS=' + ($dns -join '/') }
        if ($null -ne $n.speedMbps) { $line += '，速率=' + [string]$n.speedMbps + 'Mbps' }
        A $line
    }
    A ''

    # 安全
    $sec = $Report.security
    A '### 安全'
    $avNames = @()
    foreach ($a in @($sec.antivirus)) {
        $en = ''
        if ($null -ne $a.enabled) { $en = $(if ($a.enabled) { '启用' } else { '禁用' }) }
        $avNames += ([string]$a.name + $(if ($en -ne '') { '（' + $en + '）' } else { '' }))
    }
    A ('- 杀毒软件：' + ($avNames -join '、'))
    $def = $sec.defender
    if ($def.available) {
        $defLine = '- Defender：'
        $defLine += $(if ($def.antivirusEnabled) { '已启用' } else { '已禁用' })
        if ($def.realTimeProtection) { $defLine += '，实时防护开启' } else { $defLine += '，实时防护关闭' }
        if ([string]$def.note -ne '') { $defLine += '（' + [string]$def.note + '）' }
        A $defLine
    }
    $fw = $sec.firewall
    if ($fw.available) {
        A ('- 防火墙：域=' + $fw.domain + ' / 专用=' + $fw.private + ' / 公用=' + $fw.public)
    }
    A ('- Secure Boot：' + [string]$sec.secureBoot)
    $tpm = $sec.tpm
    if ($tpm.present) {
        $tpmLine = '- TPM：存在'
        if ($tpm.enabled) { $tpmLine += '，已启用' }
        if ($tpm.activated) { $tpmLine += '，已激活' }
        A $tpmLine
    } else { A '- TPM：未检测到' }
    $blParts = @()
    foreach ($b in @($sec.bitlocker)) { $blParts += ([string]$b.mountPoint + '=' + [string]$b.protection) }
    if ($blParts.Count -gt 0) { A ('- BitLocker：' + ($blParts -join '、')) }
    $uac = $sec.uac
    if ($null -ne $uac -and [string]$uac.levelText -ne '') { A ('- UAC：' + [string]$uac.levelText) }
    A ''

    # 软件概况
    $sw = $Report.software
    A '### 软件概况'
    A ('- 已安装软件：' + [string]$sw.total + ' 个（完整清单见 report.json）')
    A ('- Store 应用：' + [string]$sw.storeAppCount + ' 个')
    $rtNames = @()
    foreach ($rt in @($sw.runtimes)) { $rtNames += ([string]$rt.name + ' ' + [string]$rt.version) }
    if ($rtNames.Count -gt 0) { A ('- 运行时：' + ($rtNames -join '、')) }
    A ''

    # AI 软件
    $aiArr = @($Report.ai)
    if ($aiArr.Count -gt 0) {
        A '### AI 软件'
        foreach ($a in $aiArr) {
            $line = '- ' + [string]$a.name + '（' + [string]$a.category + '）'
            if ([string]$a.version -ne '') { $line += '，版本 ' + [string]$a.version }
            $line += '，置信度 ' + [string]$a.confidence
            A $line
        }
        A ''
    }

    # 外设
    $per = $Report.peripherals
    A '### 外设'
    $monParts = @()
    foreach ($mon in @($per.monitors)) { $monParts += ([string]$mon.manufacturer + ' ' + [string]$mon.name) }
    if ($monParts.Count -gt 0) { A ('- 显示器：' + ($monParts -join '、')) }
    $bat = $per.battery
    if ($bat.present) {
        $batLine = '- 电池：' + [string]$bat.name + '，电量 ' + [string]$bat.chargePercent + '%'
        if ($null -ne $bat.healthPercent) { $batLine += '，健康度 ' + [string]$bat.healthPercent + '%' }
        A $batLine
    }
    $pdArr = @($per.problemDevices)
    if ($pdArr.Count -gt 0) {
        A ('- 异常设备：' + $pdArr.Count + ' 个')
        foreach ($pd in $pdArr) {
            A ('  - ' + [string]$pd.name + '（' + [string]$pd.desc + '，错误码 ' + [string]$pd.code + '）')
        }
    } else { A '- 异常设备：无' }
    A ''

    # 启动项
    $suArr = @($per.startup)
    if ($suArr.Count -gt 0) {
        A '### 启动项'
        $suShow = $suArr | Select-Object -First 50
        foreach ($su in $suShow) {
            A ('- ' + [string]$su.name + '：' + [string]$su.command)
        }
        if ($suArr.Count -gt 50) { A ('（共 ' + $suArr.Count + ' 条，仅显示前 50 条）') }
        A ''
    }

    # 采集日志
    $errs = @($Report.errors)
    $warns = @($Report.warnings)
    A '### 采集日志'
    A ('- 错误：' + $errs.Count + ' 个')
    foreach ($e in $errs) { A ('  - ' + [string]$e.collector + '：' + [string]$e.message) }
    A ('- 警告：' + $warns.Count + ' 个')
    foreach ($w in $warns) { A ('  - ' + [string]$w.collector + '：' + [string]$w.message) }
    A ''
    A '---'
    A ''

    # ---- 第四部分：输出契约 ----
    A '## 第四部分：输出格式要求'
    A ''
    A '请严格按以下结构输出：'
    A ''
    A '### 一、结论摘要'
    A '（3 行以内，概括机器整体状况）'
    A ''
    A '### 二、问题清单'
    A '| 级别 | 问题 | 数据依据 |'
    A '|---|---|---|'
    A '| P0/P1/P2 | … | … |'
    A ''
    A '### 三、逐项修复方案'
    A '（每个问题：根因 → 步骤 → 命令 → 风险）'
    A ''
    A '### 四、需要补充的信息'
    A '（列出需要用户额外提供的数据或操作）'

    [System.IO.File]::WriteAllText($Path, $sb.ToString(), (New-Object System.Text.UTF8Encoding($true)))
    return $Path
}

# ============================================================
#  CSV 汇总（多台电脑追加到同一个 inventory.csv）
# ============================================================
function ConvertTo-CsvCell {
    param([object]$Value)
    if ($null -eq $Value) { return '' }
    $s = [string]$Value
    if ($s -match '[",\r\n]') {
        $s = '"' + $s.Replace('"', '""') + '"'
    }
    return $s
}

function Write-CsvInventory {
    param($Report, [string]$BaseDir, [string]$ReportDir)

    $path = Join-Path $BaseDir 'inventory.csv'
    $headers = @(
        '扫描时间', '主机名', '使用人', '厂商', '型号', '序列号', '机箱',
        '操作系统', '版本', 'CPU', '核心/线程', '内存GB', '显卡',
        '硬盘', '磁盘用量', '杀毒软件', 'AI软件', '管理员', '报告目录'
    )

    $m = $Report.meta
    $s = $Report.system
    $o = $Report.os

    $cpuName = ''
    $cores = ''
    $cpuArr = @($Report.cpu)
    if ($cpuArr.Count -gt 0) {
        $cpuName = [string]$cpuArr[0].name
        $c1 = [string]$cpuArr[0].cores
        $c2 = [string]$cpuArr[0].threads
        if ($c1 -ne '' -or $c2 -ne '') { $cores = $c1 + '/' + $c2 }
    }

    $gpuParts = @()
    foreach ($g in @($Report.gpu)) { $gpuParts += [string]$g.name }

    $diskParts = @()
    foreach ($d in @($Report.storage.physicalDisks)) {
        $one = [string]$d.model
        if ([string]$d.media -ne '') { $one = $one + ' [' + ([string]$d.media) + ']' }
        if ([string]$d.sizeText -ne '') { $one = $one + ' ' + ([string]$d.sizeText) }
        $diskParts += $one
    }

    $volParts = @()
    foreach ($v in @($Report.storage.volumes)) {
        $code = -1
        try { $code = [int]$v.driveTypeCode } catch { }
        if ($code -eq 4 -or $code -eq 5) { continue }
        $one = [string]$v.letter
        if ([string]$v.totalText -ne '') {
            $one = $one + ' ' + ([string]$v.usedText) + '/' + ([string]$v.totalText)
            if ($null -ne $v.usedPercent) { $one = $one + ' (' + ([string]$v.usedPercent) + '%)' }
        }
        $volParts += $one
    }

    $avParts = @()
    foreach ($a in @($Report.security.antivirus)) { $avParts += [string]$a.name }

    $aiParts = @()
    foreach ($a in @($Report.ai)) { $aiParts += [string]$a.name }

    $row = @(
        [string]$m.scanTimeLocal,
        [string]$m.hostname,
        [string]$m.userName,
        [string]$s.manufacturer,
        [string]$s.model,
        [string]$s.serial,
        [string]$s.chassisType,
        [string]$o.caption,
        [string]$o.build,
        $cpuName,
        $cores,
        [string]$Report.memory.totalGB,
        ($gpuParts -join ' / '),
        ($diskParts -join ' / '),
        ($volParts -join ' | '),
        ($avParts -join ' / '),
        ($aiParts -join ' / '),
        $(if ($m.isAdmin) { '是' } else { '否' }),
        $ReportDir
    )

    $headerLine = (($headers | ForEach-Object { ConvertTo-CsvCell $_ }) -join ',')
    $line = (($row | ForEach-Object { ConvertTo-CsvCell $_ }) -join ',')
    $nl = "`r`n"

    try {
        if (Test-Path -LiteralPath $path) {
            [System.IO.File]::AppendAllText($path, $line + $nl, (New-Object System.Text.UTF8Encoding($false)))
        } else {
            [System.IO.File]::WriteAllText($path, $headerLine + $nl + $line + $nl, (New-Object System.Text.UTF8Encoding($true)))
        }
    } catch {
        Add-Warn 'csv' ('写入 inventory.csv 失败：' + $_.Exception.Message)
        return ''
    }
    return $path
}
# ============================================================
#  HTML 报告
# ============================================================
function Html-E {
    param([object]$Value)
    if ($null -eq $Value) { return '' }
    $s = [string]$Value
    if ($s -eq '') { return '' }
    $s = $s.Replace('&', '&amp;')
    $s = $s.Replace('<', '&lt;')
    $s = $s.Replace('>', '&gt;')
    $s = $s.Replace('"', '&quot;')
    $s = $s.Replace("'", '&#39;')
    $s = $s.Replace("`r`n", '<br>')
    $s = $s.Replace("`n", '<br>')
    return $s
}

function Html-V {
    param([object]$Value)
    if ($null -eq $Value) { return '<span class="muted">—</span>' }
    $s = [string]$Value
    if ($s -eq '') { return '<span class="muted">—</span>' }
    return (Html-E $s)
}

function Html-Badge {
    param([string]$Text, [string]$Kind = 'gray')
    if ($Text -eq '') { return '' }
    return ('<span class="badge b-' + $Kind + '">' + (Html-E $Text) + '</span>')
}

function Html-Bar {
    param([object]$Percent)
    if ($null -eq $Percent) { return '<span class="muted">—</span>' }
    $p = 0.0
    try { $p = [double]$Percent } catch { return '<span class="muted">—</span>' }
    if ($p -lt 0) { $p = 0 }
    if ($p -gt 100) { $p = 100 }
    $color = '#16a34a'
    if ($p -ge 90) { $color = '#dc2626' }
    elseif ($p -ge 75) { $color = '#f59e0b' }
    $w = $p.ToString('0.#', [System.Globalization.CultureInfo]::InvariantCulture)
    $txt = $p.ToString('0.0', [System.Globalization.CultureInfo]::InvariantCulture) + '%'
    return ('<div style="display:flex;align-items:center;gap:8px"><div class="bar" style="flex:1;min-width:90px"><i style="width:' + $w + '%;background:' + $color + '"></i></div><span class="mono" style="min-width:48px;text-align:right">' + $txt + '</span></div>')
}

function Html-Kv {
    param($Pairs)
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('<div class="kv">')
    foreach ($p in @($Pairs)) {
        if ($null -eq $p) { continue }
        $k = [string]$p[0]
        $v = [string]$p[1]
        [void]$sb.Append('<div class="k">' + (Html-E $k) + '</div><div class="v">' + $v + '</div>')
    }
    [void]$sb.Append('</div>')
    return $sb.ToString()
}

function Html-Table {
    param([string[]]$Headers, $Rows)
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('<table><thead><tr>')
    foreach ($h in $Headers) { [void]$sb.Append('<th>' + (Html-E $h) + '</th>') }
    [void]$sb.Append('</tr></thead><tbody>')
    $rowsArr = @($Rows)
    if ($rowsArr.Count -eq 0) {
        [void]$sb.Append('<tr><td colspan="' + $Headers.Count + '" class="muted">无数据</td></tr>')
    } else {
        foreach ($row in $rowsArr) {
            if ($null -eq $row) { continue }
            [void]$sb.Append('<tr>')
            foreach ($cell in @($row)) {
                [void]$sb.Append('<td>' + [string]$cell + '</td>')
            }
            [void]$sb.Append('</tr>')
        }
    }
    [void]$sb.Append('</tbody></table>')
    return $sb.ToString()
}

function Html-Cards {
    param($Items)
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('<div class="cards">')
    foreach ($it in @($Items)) {
        if ($null -eq $it) { continue }
        [void]$sb.Append('<div class="card"><div class="k">' + (Html-E ([string]$it.k)) + '</div><div class="v">' + [string]$it.v + '</div>')
        if ([string]$it.s -ne '') { [void]$sb.Append('<div class="s">' + [string]$it.s + '</div>') }
        [void]$sb.Append('</div>')
    }
    [void]$sb.Append('</div>')
    return $sb.ToString()
}

function New-HtmlReport {
    param($Report, [string]$Path)

    $m  = $Report.meta
    $s  = $Report.system
    $o  = $Report.os
    $mem = $Report.memory
    $st = $Report.storage
    $sec = $Report.security
    $sw = $Report.software
    $per = $Report.peripherals

    $cpuArr = @($Report.cpu)
    $gpuArr = @($Report.gpu)
    $netArr = @($Report.network)
    $aiArr  = @($Report.ai)
    $volArr = @($st.volumes)
    $pdArr  = @($st.physicalDisks)

    $isAdminText = '否'
    if ($m.isAdmin) { $isAdminText = '是' }

    $sb = New-Object System.Text.StringBuilder

    $css = @'
*{box-sizing:border-box}
body{margin:0;background:#f1f5f9;color:#0f172a;font:14px/1.65 -apple-system,BlinkMacSystemFont,"Segoe UI","Microsoft YaHei",sans-serif}
.wrap{max-width:1180px;margin:0 auto;padding:24px}
header{background:linear-gradient(135deg,#0f172a,#1d4ed8 62%,#3b82f6);color:#fff;border-radius:16px;padding:28px 32px;box-shadow:0 12px 32px rgba(29,78,216,.28)}
header h1{margin:0 0 6px;font-size:27px;letter-spacing:.5px}
header .sub{opacity:.88;font-size:14px}
header .chips{margin-top:16px;display:flex;flex-wrap:wrap;gap:8px}
.chip{background:rgba(255,255,255,.14);border:1px solid rgba(255,255,255,.24);padding:4px 12px;border-radius:999px;font-size:12px}
nav{position:sticky;top:0;z-index:10;background:rgba(241,245,249,.94);backdrop-filter:blur(8px);padding:10px 2px;margin:16px 0;border-bottom:1px solid #e2e8f0;overflow-x:auto;white-space:nowrap}
nav a{color:#1d4ed8;text-decoration:none;font-size:13px;margin-right:16px}
nav a:hover{text-decoration:underline}
section{background:#fff;border:1px solid #e2e8f0;border-radius:14px;padding:22px 24px;margin-bottom:18px;box-shadow:0 1px 2px rgba(15,23,42,.04)}
section h2{margin:0 0 16px;font-size:18px;display:flex;align-items:center;gap:9px}
section h2:before{content:"";width:4px;height:18px;background:#1d4ed8;border-radius:2px;display:inline-block}
.cards{display:grid;grid-template-columns:repeat(auto-fit,minmax(205px,1fr));gap:12px}
.card{background:#f8fafc;border:1px solid #e2e8f0;border-radius:12px;padding:14px 16px}
.card .k{font-size:12px;color:#64748b;margin-bottom:4px}
.card .v{font-size:15px;font-weight:600;word-break:break-word}
.card .s{font-size:12px;color:#94a3b8;margin-top:4px}
table{width:100%;border-collapse:collapse;font-size:13px}
th,td{text-align:left;padding:8px 10px;border-bottom:1px solid #eef2f7;vertical-align:top}
th{background:#f8fafc;color:#475569;font-weight:600}
tr:hover td{background:#f8fbff}
.kv{display:grid;grid-template-columns:170px 1fr;gap:9px 16px;font-size:13px}
.kv .k{color:#64748b}
.badge{display:inline-block;padding:2px 9px;border-radius:999px;font-size:11px;font-weight:600;border:1px solid transparent;white-space:nowrap}
.b-ok{background:#dcfce7;color:#15803d;border-color:#bbf7d0}
.b-warn{background:#fef3c7;color:#b45309;border-color:#fde68a}
.b-bad{background:#fee2e2;color:#b91c1c;border-color:#fecaca}
.b-info{background:#dbeafe;color:#1d4ed8;border-color:#bfdbfe}
.b-gray{background:#f1f5f9;color:#475569;border-color:#e2e8f0}
.bar{height:8px;background:#e2e8f0;border-radius:6px;overflow:hidden}
.bar>i{display:block;height:100%;border-radius:6px}
details{margin-top:12px}
summary{cursor:pointer;color:#1d4ed8;font-size:13px;font-weight:600;user-select:none;padding:4px 0}
.search{width:100%;padding:9px 12px;border:1px solid #cbd5e1;border-radius:9px;margin:10px 0;font-size:13px}
.mono{font-family:Consolas,"Courier New",monospace;font-size:12px}
.muted{color:#94a3b8}
.note{background:#f8fafc;border-left:3px solid #93c5fd;padding:9px 12px;border-radius:6px;font-size:12px;color:#475569;margin:10px 0}
.err{color:#b91c1c}
footer{text-align:center;color:#94a3b8;font-size:12px;padding:18px 0 34px}
@media print{body{background:#fff}nav{display:none}section{break-inside:avoid;box-shadow:none;border-color:#ddd}header{box-shadow:none}}
@media (max-width:760px){.kv{grid-template-columns:1fr}.wrap{padding:12px}section{padding:16px}}
'@

    [void]$sb.AppendLine('<!DOCTYPE html>')
    [void]$sb.AppendLine('<html lang="zh-CN"><head><meta charset="utf-8">')
    [void]$sb.AppendLine('<meta name="viewport" content="width=device-width,initial-scale=1">')
    [void]$sb.AppendLine('<title>电脑配置报告 - ' + (Html-E $m.hostname) + '</title>')
    [void]$sb.AppendLine('<style>')
    [void]$sb.AppendLine($css)
    [void]$sb.AppendLine('</style></head><body><div class="wrap">')

    # ---- Header ----
    $modelLine = ([string]$s.manufacturer + ' ' + [string]$s.model).Trim()
    if ($modelLine -eq '') { $modelLine = '未识别机型' }
    [void]$sb.Append('<header><h1>')
    [void]$sb.Append((Html-E $m.hostname))
    [void]$sb.Append('</h1><div class="sub">')
    [void]$sb.Append((Html-E $modelLine))
    if ([string]$s.chassisType -ne '') { [void]$sb.Append(' · ' + (Html-E $s.chassisType)) }
    [void]$sb.Append('</div><div class="chips">')
    [void]$sb.Append('<span class="chip">扫描时间 ' + (Html-E $m.scanTimeLocal) + '</span>')
    [void]$sb.Append('<span class="chip">' + (Html-E $o.caption) + '</span>')
    [void]$sb.Append('<span class="chip">管理员权限：' + $isAdminText + '</span>')
    [void]$sb.Append('<span class="chip">采集耗时 ' + (Html-E $m.durationSec) + ' 秒</span>')
    [void]$sb.Append('</div></header>')

    # ---- Nav ----
    [void]$sb.Append('<nav>')
    [void]$sb.Append('<a href="#overview">概览</a>')
    [void]$sb.Append('<a href="#system">系统</a>')
    [void]$sb.Append('<a href="#cpu">处理器</a>')
    [void]$sb.Append('<a href="#memory">内存</a>')
    [void]$sb.Append('<a href="#gpu">显卡</a>')
    [void]$sb.Append('<a href="#storage">存储</a>')
    [void]$sb.Append('<a href="#network">网络</a>')
    [void]$sb.Append('<a href="#security">安全</a>')
    [void]$sb.Append('<a href="#software">软件</a>')
    [void]$sb.Append('<a href="#ai">AI 软件</a>')
    [void]$sb.Append('<a href="#peripheral">外设</a>')
    [void]$sb.Append('<a href="#logs">日志</a>')
    [void]$sb.Append('</nav>')

    # ---- Overview ----
    $cpuTitle = '—'
    $cpuSub = ''
    if ($cpuArr.Count -gt 0) {
        $cpuTitle = [string]$cpuArr[0].name
        $cpuSub = ([string]$cpuArr[0].cores) + ' 核 / ' + ([string]$cpuArr[0].threads) + ' 线程'
    }
    $gpuTitle = '—'
    $gpuSub = ''
    if ($gpuArr.Count -gt 0) {
        $gpuTitle = [string]$gpuArr[0].name
        if ($null -ne $gpuArr[0].vramGB) { $gpuSub = [string]$gpuArr[0].vramGB + ' GB 显存' }
        if ($gpuArr.Count -gt 1) { $gpuSub = $gpuSub + '（共 ' + $gpuArr.Count + ' 块显卡）' }
    }
    $sysVolText = '—'
    $sysVolSub = ''
    foreach ($v in $volArr) {
        if ([string]$v.letter -eq [string]$o.systemDrive) {
            $sysVolText = ([string]$v.usedText) + ' / ' + ([string]$v.totalText)
            $sysVolSub = '使用率 ' + [string]$v.usedPercent + '%'
            break
        }
    }
    if ($sysVolText -eq '—') {
        foreach ($v in $volArr) {
            if ([int]$v.driveTypeCode -eq 3 -and [string]$v.totalText -ne '') {
                $sysVolText = ([string]$v.usedText) + ' / ' + ([string]$v.totalText)
                $sysVolSub = [string]$v.letter + ' 使用率 ' + [string]$v.usedPercent + '%'
                break
            }
        }
    }
    $diskTitle = '—'
    $diskSub = ''
    if ($pdArr.Count -gt 0) {
        $types = @()
        foreach ($d in $pdArr) { if ([string]$d.media -ne '') { $types += [string]$d.media } }
        $diskTitle = $pdArr.Count.ToString() + ' 块物理磁盘'
        $diskSub = ($types -join ' + ')
    }
    $avTitle = '未检测到'
    $avSub = ''
    $avArr0 = @($sec.antivirus)
    if ($avArr0.Count -gt 0) {
        $avNames = @()
        foreach ($a in $avArr0) { $avNames += [string]$a.name }
        $avTitle = ($avNames -join ' / ')
        $enabledCount = 0
        foreach ($a in $avArr0) { if ($a.enabled) { $enabledCount++ } }
        $avSub = $enabledCount.ToString() + ' / ' + $avArr0.Count.ToString() + ' 已启用'
    }
    $aiTitle = '未检测到'
    $aiSub = '启发式匹配'
    if ($aiArr.Count -gt 0) {
        $aiTitle = $aiArr.Count.ToString() + ' 项'
        $aiSub = '详见 AI 软件章节'
    }

    [void]$sb.Append('<section id="overview"><h2>概览</h2>')
    $cards = @(
        @{ k = '处理器'; v = (Html-E $cpuTitle); s = (Html-E $cpuSub) },
        @{ k = '内存'; v = ((Html-E $mem.totalGB) + ' GB'); s = ((Html-V $mem.moduleCount) + ' 条内存') },
        @{ k = '显卡'; v = (Html-E $gpuTitle); s = (Html-E $gpuSub) },
        @{ k = '系统盘'; v = (Html-E $sysVolText); s = (Html-E $sysVolSub) },
        @{ k = '物理磁盘'; v = (Html-E $diskTitle); s = (Html-E $diskSub) },
        @{ k = '杀毒软件'; v = (Html-E $avTitle); s = (Html-E $avSub) },
        @{ k = 'AI 软件'; v = (Html-E $aiTitle); s = (Html-E $aiSub) },
        @{ k = '操作系统'; v = (Html-E $o.caption); s = ('Build ' + (Html-E $o.build)) }
    )
    [void]$sb.Append((Html-Cards $cards))
    [void]$sb.Append('</section>')

    # ---- System ----
    [void]$sb.Append('<section id="system"><h2>系统与主板</h2>')
    $sysPairs = @(
        @('电脑厂商', (Html-V $s.manufacturer)),
        @('电脑型号', (Html-V $s.model)),
        @('产品家族', (Html-V $s.family)),
        @('SKU / 版本', (Html-V $s.sku)),
        @('序列号', (Html-V $s.serial)),
        @('UUID', ('<span class="mono">' + (Html-V $s.uuid) + '</span>')),
        @('机箱类型', (Html-V $s.chassisType)),
        @('BIOS 厂商', (Html-V $s.bios.vendor)),
        @('BIOS 版本', (Html-V $s.bios.version)),
        @('BIOS 日期', (Html-V $s.bios.releaseDate)),
        @('主板厂商', (Html-V $s.board.manufacturer)),
        @('主板型号', (Html-V $s.board.product)),
        @('主板序列号', (Html-V $s.board.serial))
    )
    [void]$sb.Append((Html-Kv $sysPairs))
    [void]$sb.Append('</section>')

    # ---- OS ----
    [void]$sb.Append('<section id="os"><h2>操作系统</h2>')
    $uptimeText = ''
    if ($null -ne $o.uptimeHours) { $uptimeText = [string]$o.uptimeHours + ' 小时' }
    $osPairs = @(
        @('系统名称', (Html-V $o.caption)),
        @('版本号', (Html-V $o.version)),
        @('内部版本', (Html-V $o.build)),
        @('系统架构', (Html-V $o.arch)),
        @('安装日期', (Html-V $o.installDate)),
        @('上次启动', (Html-V $o.lastBoot)),
        @('已运行', (Html-V $uptimeText)),
        @('系统语言', (Html-V $o.locale)),
        @('系统盘', (Html-V $o.systemDrive)),
        @('激活状态', (Html-V $o.activation)),
        @('补丁数量', ((Html-V $o.hotfixCount) + ' 个'))
    )
    [void]$sb.Append((Html-Kv $osPairs))
    if ($null -ne $o.hotfixes -and @($o.hotfixes).Count -gt 0) {
        [void]$sb.Append('<details><summary>最近安装的系统补丁</summary>')
        $hfRows = @()
        foreach ($h in @($o.hotfixes)) {
            $hfRows += ,@((Html-E $h.id), (Html-E $h.desc), (Html-E $h.date))
        }
        [void]$sb.Append((Html-Table @('补丁编号','说明','安装日期') $hfRows))
        [void]$sb.Append('</details>')
    }
    [void]$sb.Append('</section>')

    # ---- CPU ----
    [void]$sb.Append('<section id="cpu"><h2>处理器</h2>')
    $cpuRows = @()
    foreach ($c in $cpuArr) {
        $freq = ''
        if ($null -ne $c.maxClockMHz) { $freq = [string]$c.maxClockMHz + ' MHz' }
        $cache = ''
        if ($null -ne $c.l3KB -and [int]$c.l3KB -gt 0) { $cache = [string]$c.l3KB + ' KB (L3)' }
        elseif ($null -ne $c.l2KB -and [int]$c.l2KB -gt 0) { $cache = [string]$c.l2KB + ' KB (L2)' }
        $virt = ''
        if ($null -ne $c.virtualization) { if ($c.virtualization) { $virt = '支持' } else { $virt = '不支持 / 已关闭' } }
        $cpuRows += ,@(
            (Html-E $c.name), (Html-E $c.manufacturer), (Html-E $c.cores), (Html-E $c.threads),
            (Html-E $freq), (Html-V $c.socket), (Html-V $cache), (Html-V $c.arch), (Html-V $virt)
        )
    }
    [void]$sb.Append((Html-Table @('型号','厂商','核心','线程','最高主频','插槽','缓存','架构','虚拟化') $cpuRows))
    [void]$sb.Append('</section>')

    # ---- Memory ----
    [void]$sb.Append('<section id="memory"><h2>内存</h2>')
    [void]$sb.Append((Html-Kv @(
        @('总容量', ((Html-V $mem.totalGB) + ' GB')),
        @('内存条数', (Html-V $mem.moduleCount))
    )))
    $memRows = @()
    foreach ($mm in @($mem.modules)) {
        $freq = ''
        if ($null -ne $mm.configuredMHz) { $freq = [string]$mm.configuredMHz + ' MHz' }
        elseif ($null -ne $mm.speedMHz) { $freq = [string]$mm.speedMHz + ' MHz' }
        $memRows += ,@(
            (Html-V $mm.slot), (Html-V $mm.bank), ((Html-V $mm.sizeGB) + ' GB'),
            (Html-V $mm.type), (Html-V $freq), (Html-V $mm.formFactor),
            (Html-V $mm.manufacturer), (Html-V $mm.partNumber), (Html-V $mm.serial)
        )
    }
    [void]$sb.Append('<div style="margin-top:14px">')
    [void]$sb.Append((Html-Table @('插槽','Bank','容量','类型','频率','规格','厂商','料号','序列号') $memRows))
    [void]$sb.Append('</div></section>')

    # ---- GPU ----
    [void]$sb.Append('<section id="gpu"><h2>显卡</h2>')
    $gpuRows = @()
    foreach ($g in $gpuArr) {
        $vram = ''
        if ($null -ne $g.vramGB) {
            $vram = [string]$g.vramGB + ' GB'
            if ([string]$g.vramSource -ne '') { $vram = $vram + '<div class="s muted" style="font-size:11px;font-weight:400">' + (Html-E $g.vramSource) + '</div>' }
        }
        $gpuRows += ,@(
            (Html-E $g.name), (Html-V $g.vendor), $vram,
            (Html-V $g.driverVersion), (Html-V $g.driverDate),
            (Html-V $g.resolution), (Html-V $g.status)
        )
    }
    [void]$sb.Append((Html-Table @('型号','厂商','显存','驱动版本','驱动日期','当前分辨率','状态') $gpuRows))
    [void]$sb.Append('</section>')

    # ---- Storage ----
    [void]$sb.Append('<section id="storage"><h2>存储</h2>')
    $pdRows = @()
    foreach ($d in $pdArr) {
        $mediaKind = 'gray'
        $mediaText = [string]$d.media
        if ($mediaText -match 'SSD|SCM') { $mediaKind = 'ok' }
        elseif ($mediaText -match 'HDD') { $mediaKind = 'info' }
        elseif ($mediaText -match '未知') { $mediaKind = 'warn' }
        $letters = ''
        $larr = @($d.letters)
        if ($larr.Count -gt 0) { $letters = ($larr -join ' ') }
        $healthKind = 'gray'
        if ([string]$d.health -match '健康|OK') { $healthKind = 'ok' }
        elseif ([string]$d.health -match '警告|Warning') { $healthKind = 'warn' }
        elseif ([string]$d.health -match '异常|Unhealthy') { $healthKind = 'bad' }
        $pdRows += ,@(
            (Html-V $d.index), (Html-E $d.model),
            (Html-Badge $mediaText $mediaKind),
            (Html-V $d.bus), (Html-V $d.sizeText), (Html-V $letters),
            (Html-Badge ([string]$d.health) $healthKind),
            (Html-V $d.firmware), (Html-V $d.serial)
        )
    }
    [void]$sb.Append((Html-Table @('序号','型号','类型','总线','容量','盘符','健康','固件','序列号') $pdRows))
    [void]$sb.Append('<h2 style="margin-top:26px">分区与容量</h2>')
    $volRows = @()
    foreach ($v in $volArr) {
        $label = ''
        if ([string]$v.label -ne '') { $label = [string]$v.label }
        $volRows += ,@(
            ('<b>' + (Html-E $v.letter) + '</b>'), (Html-V $label),
            (Html-V $v.fs), (Html-V $v.driveType),
            (Html-V $v.totalText), (Html-V $v.usedText), (Html-V $v.freeText),
            (Html-Bar $v.usedPercent)
        )
    }
    [void]$sb.Append((Html-Table @('盘符','卷标','文件系统','类型','总容量','已用','可用','使用率') $volRows))
    $cdArr = @($st.optical)
    if ($cdArr.Count -gt 0) {
        [void]$sb.Append('<h2 style="margin-top:26px">光驱</h2>')
        $cdRows = @()
        foreach ($c in $cdArr) {
            $cdRows += ,@((Html-V $c.drive), (Html-V $c.name), (Html-V $c.media), (Html-V $c.status))
        }
        [void]$sb.Append((Html-Table @('盘符','名称','介质','状态') $cdRows))
    }
    [void]$sb.Append('</section>')

    # ---- Network ----
    [void]$sb.Append('<section id="network"><h2>网络</h2>')
    $netRows = @()
    foreach ($n in $netArr) {
        $ip4 = ''
        if (@($n.ipv4).Count -gt 0) { $ip4 = (@($n.ipv4) -join ', ') }
        $gw = ''
        if (@($n.gateway).Count -gt 0) { $gw = (@($n.gateway) -join ', ') }
        $dns = ''
        if (@($n.dns).Count -gt 0) { $dns = (@($n.dns) -join ', ') }
        $speed = ''
        if ($null -ne $n.speedMbps) { $speed = [string]$n.speedMbps + ' Mbps' }
        $dhcp = ''
        if ($null -ne $n.dhcp) { if ($n.dhcp) { $dhcp = '是' } else { $dhcp = '否' } }
        $netRows += ,@(
            (Html-E $n.name), (Html-V $n.type), ('<span class="mono">' + (Html-V $n.mac) + '</span>'),
            ('<span class="mono">' + (Html-V $ip4) + '</span>'), ('<span class="mono">' + (Html-V $gw) + '</span>'),
            ('<span class="mono">' + (Html-V $dns) + '</span>'), (Html-V $speed), (Html-V $dhcp)
        )
    }
    [void]$sb.Append((Html-Table @('连接名称','类型','MAC','IPv4','网关','DNS','速率','DHCP') $netRows))
    [void]$sb.Append('</section>')
    # ---- Security ----
    [void]$sb.Append('<section id="security"><h2>安全软件</h2>')
    $avArr = @($sec.antivirus)
    if ($avArr.Count -eq 0) {
        [void]$sb.Append('<div class="note">未能从系统安全中心读取到杀毒软件。可能原因：系统为 Server 版本、安全软件未注册到 SecurityCenter，或读取被权限 / 组策略拦截。</div>')
    } else {
        $avRows = @()
        foreach ($a in $avArr) {
            $en = '<span class="muted">—</span>'
            if ($null -ne $a.enabled) {
                if ($a.enabled) { $en = (Html-Badge '已启用' 'ok') } else { $en = (Html-Badge '未启用' 'bad') }
            }
            $up = '<span class="muted">—</span>'
            if ($null -ne $a.upToDate) {
                if ($a.upToDate) { $up = (Html-Badge '已更新' 'ok') } else { $up = (Html-Badge '需更新' 'warn') }
            }
            $avRows += ,@((Html-E $a.name), $en, $up, (Html-V $a.source), (Html-V $a.lastReport))
        }
        [void]$sb.Append((Html-Table @('名称','实时防护','病毒库','来源','最近上报') $avRows))
    }

    $def = $sec.defender
    if ($def.available) {
        $defOn = '否'
        if ($def.antivirusEnabled) { $defOn = '是' }
        $rtOn = '否'
        if ($def.realTimeProtection) { $rtOn = '是' }
        [void]$sb.Append('<h2 style="margin-top:26px">Microsoft Defender</h2>')
        if ([string]$def.note -ne '') { [void]$sb.Append('<div class="note">' + (Html-E $def.note) + '</div>') }
        [void]$sb.Append((Html-Kv @(
            @('防病毒已启用', (Html-V $defOn)),
            @('实时保护', (Html-V $rtOn)),
            @('病毒库版本', (Html-V $def.signatureVersion)),
            @('病毒库更新时间', (Html-V $def.signatureUpdated)),
            @('引擎版本', (Html-V $def.engineVersion)),
            @('篡改保护', (Html-V $def.tamperProtected))
        )))
    }

    [void]$sb.Append('<h2 style="margin-top:26px">系统安全状态</h2>')
    $fw = $sec.firewall
    $fwText = '不可用'
    if ($fw.available) {
        $d = '—'; $p = '—'; $u = '—'
        if ($null -ne $fw.domain) { if ($fw.domain) { $d = '已开启' } else { $d = '已关闭' } }
        if ($null -ne $fw.private) { if ($fw.private) { $p = '已开启' } else { $p = '已关闭' } }
        if ($null -ne $fw.public) { if ($fw.public) { $u = '已开启' } else { $u = '已关闭' } }
        $fwText = '域：' + $d + ' / 专用：' + $p + ' / 公用：' + $u
    }
    $tpmText = '未检测到'
    $tpm = $sec.tpm
    if ($tpm.present) {
        $tpmText = '已存在'
        if ([string]$tpm.version -ne '') { $tpmText = $tpmText + '（TPM ' + [string]$tpm.version + '）' }
        if ($null -ne $tpm.enabled) { if ($tpm.enabled) { $tpmText = $tpmText + ' 已启用' } else { $tpmText = $tpmText + ' 未启用' } }
    }
    $blArr = @($sec.bitlocker)
    $blText = '未读取（通常需要管理员权限）'
    if ($blArr.Count -gt 0) {
        $blParts = @()
        foreach ($b in $blArr) {
            $blParts += ([string]$b.mountPoint + ' ' + [string]$b.protection)
        }
        $blText = ($blParts -join ' / ')
    }
    $uac = $sec.uac
    $uacText = ''
    if ($null -ne $uac.enabled) {
        if ($uac.enabled) { $uacText = '已开启' } else { $uacText = '已关闭' }
        if ([string]$uac.levelText -ne '') { $uacText = $uacText + '（' + [string]$uac.levelText + '）' }
    }
    [void]$sb.Append((Html-Kv @(
        @('防火墙', (Html-V $fwText)),
        @('安全启动', (Html-V $sec.secureBoot)),
        @('TPM', (Html-V $tpmText)),
        @('BitLocker', (Html-V $blText)),
        @('UAC 用户账户控制', (Html-V $uacText))
    )))

    if ($blArr.Count -gt 0) {
        [void]$sb.Append('<div style="margin-top:14px">')
        $blRows = @()
        foreach ($b in $blArr) {
            $blRows += ,@((Html-V $b.mountPoint), (Html-V $b.status), (Html-V $b.protection), (Html-V $b.method))
        }
        [void]$sb.Append((Html-Table @('卷','状态','保护','加密方式') $blRows))
        [void]$sb.Append('</div>')
    }
    [void]$sb.Append('</section>')

    # ---- Software ----
    [void]$sb.Append('<section id="software"><h2>已安装软件</h2>')
    $rt = $sw.runtimes
    $coreText = (@($rt.dotnetCore) -join ', ')
    $vcArr = @($rt.vcRedist)
    [void]$sb.Append((Html-Kv @(
        @('已安装软件', ((Html-V $sw.total) + ' 个')),
        @('商店应用', ((Html-V $sw.storeAppCount) + ' 个')),
        @('.NET Framework', (Html-V $rt.dotnetFramework)),
        @('.NET Core / 5+', (Html-V $coreText)),
        @('DirectX', (Html-V $rt.directX)),
        @('VC++ 运行库', ($vcArr.Count.ToString() + ' 项'))
    )))

    $swArr = @($sw.items)
    [void]$sb.Append('<details><summary>查看全部 ' + $swArr.Count.ToString() + ' 个已安装软件（可按关键字过滤）</summary>')
    [void]$sb.Append('<input class="search" type="text" placeholder="输入关键字过滤，例如 Microsoft / Office / 驱动 / 浏览器" oninput="wscanFilter(''swTable'',this)">')
    $swRows = @()
    foreach ($x in $swArr) {
        $size = ''
        if ($null -ne $x.sizeMB) { $size = [string]$x.sizeMB + ' MB' }
        $swRows += ,@(
            (Html-E $x.name), (Html-V $x.version), (Html-V $x.publisher),
            (Html-V $x.installDate), (Html-V $size), (Html-V $x.scope)
        )
    }
    [void]$sb.Append('<div id="swTable">')
    [void]$sb.Append((Html-Table @('名称','版本','发布者','安装日期','大小','范围') $swRows))
    [void]$sb.Append('</div></details>')

    $storeArr = @($sw.storeApps)
    if ($storeArr.Count -gt 0) {
        [void]$sb.Append('<details><summary>查看 ' + $storeArr.Count.ToString() + ' 个 Microsoft Store 应用</summary>')
        $stRows = @()
        foreach ($x in $storeArr) {
            $stRows += ,@((Html-E $x.name), (Html-V $x.version), (Html-V $x.publisher))
        }
        [void]$sb.Append((Html-Table @('名称','版本','发布者') $stRows))
        [void]$sb.Append('</details>')
    }
    [void]$sb.Append('</section>')

    # ---- AI ----
    [void]$sb.Append('<section id="ai"><h2>AI 软件</h2>')
    [void]$sb.Append('<div class="note">AI 软件没有统一的系统登记项，以下结果由「已安装软件 / 运行进程 / 系统服务 / 典型目录 / 本地模型文件」多层关键词匹配得出，可能存在漏报或误报，置信度仅供参考。</div>')
    if ($aiArr.Count -eq 0) {
        [void]$sb.Append('<div class="note">未匹配到 AI 相关软件。若确已安装，可在 config.json 的 aiKeywords 中补充关键词后重新运行。</div>')
    } else {
        $aiRows = @()
        foreach ($a in $aiArr) {
            $conf = 0
            try { $conf = [int]$a.confidence } catch { $conf = 0 }
            $kind = 'warn'
            if ($conf -ge 85) { $kind = 'ok' }
            elseif ($conf -ge 60) { $kind = 'info' }
            $ev = ''
            $evArr = @($a.evidence)
            if ($evArr.Count -gt 0) {
                $evParts = @()
                foreach ($e in $evArr) { $evParts += (Html-E $e) }
                $ev = ($evParts -join '<br>')
            }
            $aiRows += ,@(
                ('<b>' + (Html-E $a.name) + '</b>'), (Html-V $a.category), (Html-V $a.version),
                (Html-Badge ($conf.ToString() + '%') $kind), $ev
            )
        }
        [void]$sb.Append((Html-Table @('名称','类别','版本','置信度','判断依据') $aiRows))
    }
    [void]$sb.Append('</section>')

    # ---- Peripherals ----
    [void]$sb.Append('<section id="peripheral"><h2>外设与健康</h2>')
    $monArr = @($per.monitors)
    if ($monArr.Count -gt 0) {
        $monRows = @()
        foreach ($x in $monArr) {
            $monRows += ,@((Html-V $x.manufacturer), (Html-V $x.name), (Html-V $x.serial), (Html-V $x.year))
        }
        [void]$sb.Append('<h2 style="margin-top:0">显示器</h2>')
        [void]$sb.Append((Html-Table @('厂商','型号','序列号','生产年份') $monRows))
    }

    $bat = $per.battery
    if ($bat.present) {
        $bsMap = @{ 1 = '放电中'; 2 = '交流供电'; 3 = '已充满'; 4 = '电量低'; 5 = '电量严重不足'; 6 = '充电中'; 7 = '充电中（高）'; 8 = '充电中（低）'; 9 = '充电中（严重不足）'; 10 = '未定义'; 11 = '部分充电' }
        $bsText = ''
        try {
            $bsCode = [int]$bat.status
            if ($bsMap.ContainsKey($bsCode)) { $bsText = $bsMap[$bsCode] }
        } catch { }
        [void]$sb.Append('<h2 style="margin-top:26px">电池</h2>')
        [void]$sb.Append((Html-Kv @(
            @('名称', (Html-V $bat.name)),
            @('当前电量', ((Html-V $bat.chargePercent) + ' %')),
            @('状态', (Html-V $bsText)),
            @('设计容量', (Html-V $bat.designCapacity)),
            @('满充容量', (Html-V $bat.fullCapacity)),
            @('电池健康度', ((Html-V $bat.healthPercent) + ' %'))
        )))
    }

    $probArr = @($per.problemDevices)
    [void]$sb.Append('<h2 style="margin-top:26px">异常设备检查</h2>')
    if ($probArr.Count -eq 0) {
        [void]$sb.Append('<div class="note">未发现带有错误码的设备。</div>')
    } else {
        $probRows = @()
        foreach ($x in $probArr) {
            $probRows += ,@((Html-V $x.name), (Html-V $x.class), (Html-V $x.code), (Html-V $x.desc))
        }
        [void]$sb.Append((Html-Table @('设备','类别','错误码','说明') $probRows))
    }

    $startArr = @($per.startup)
    if ($startArr.Count -gt 0) {
        [void]$sb.Append('<details><summary>查看 ' + $startArr.Count.ToString() + ' 个开机启动项</summary>')
        $suRows = @()
        foreach ($x in $startArr) {
            $suRows += ,@((Html-V $x.name), ('<span class="mono">' + (Html-V $x.command) + '</span>'), (Html-V $x.location), (Html-V $x.user))
        }
        [void]$sb.Append((Html-Table @('名称','命令','位置','用户') $suRows))
        [void]$sb.Append('</details>')
    }
    [void]$sb.Append('</section>')

    # ---- Logs ----
    [void]$sb.Append('<section id="logs"><h2>采集日志</h2>')
    $errArr = @($Report.errors)
    $warnArr = @($Report.warnings)
    if ($errArr.Count -eq 0 -and $warnArr.Count -eq 0) {
        [void]$sb.Append('<div class="note">本次采集未记录到错误或警告。部分字段为空表示系统未提供该项数据，并不代表不存在。</div>')
    } else {
        if ($errArr.Count -gt 0) {
            [void]$sb.Append('<h2 style="margin-top:0">错误（' + $errArr.Count.ToString() + '）</h2>')
            $eRows = @()
            foreach ($x in $errArr) { $eRows += ,@((Html-V $x.collector), ('<span class="err">' + (Html-E $x.message) + '</span>')) }
            [void]$sb.Append((Html-Table @('采集项','信息') $eRows))
        }
        if ($warnArr.Count -gt 0) {
            [void]$sb.Append('<h2 style="margin-top:26px">警告（' + $warnArr.Count.ToString() + '）</h2>')
            $wRows = @()
            foreach ($x in $warnArr) { $wRows += ,@((Html-V $x.collector), (Html-E $x.message)) }
            [void]$sb.Append((Html-Table @('采集项','信息') $wRows))
        }
    }
    [void]$sb.Append('</section>')

    $js = @'
function wscanFilter(id, inp) {
  var q = (inp.value || '').toLowerCase();
  var box = document.getElementById(id);
  if (!box) { return; }
  var rows = box.querySelectorAll('tbody tr');
  for (var i = 0; i < rows.length; i++) {
    var txt = rows[i].innerText || rows[i].textContent || '';
    rows[i].style.display = txt.toLowerCase().indexOf(q) > -1 ? '' : 'none';
  }
}
'@
    [void]$sb.Append('<footer>')
    [void]$sb.Append('本报告由 WinScan v' + (Html-E $m.toolVersion) + ' 于 ' + (Html-E $m.scanTimeLocal) + ' 在本机离线生成<br>')
    [void]$sb.Append('数据仅反映扫描时刻的状态；杀毒软件与 AI 软件识别为启发式结果，仅供参考。')
    [void]$sb.Append('</footer></div>')
    [void]$sb.Append('<script>')
    [void]$sb.AppendLine($js)
    [void]$sb.Append('</script></body></html>')

    [System.IO.File]::WriteAllText($Path, $sb.ToString(), (New-Object System.Text.UTF8Encoding($true)))
    return $Path
}
# ============================================================
#  主流程
# ============================================================
function Write-Banner {
    if ($script:Quiet) { return }
    Write-Host ''
    Write-Host '  ============================================================' -ForegroundColor DarkCyan
    Write-Host ('   WinScan v' + $script:ToolVersion + '   硬件 / 软件信息采集器') -ForegroundColor Cyan
    Write-Host '   离线运行 · 不联网 · 不驻留 · 结果写入本机或 U 盘' -ForegroundColor DarkGray
    Write-Host '  ============================================================' -ForegroundColor DarkCyan
}

function Invoke-Main {
    if ($PSVersionTable.PSVersion.Major -lt 3) {
        Write-Host ''
        Write-Host '  [错误] 当前 PowerShell 版本过低：' + $PSVersionTable.PSVersion.ToString() -ForegroundColor Red
        Write-Host '  Windows 7 请先安装 WMF 5.1（微软官方组件），或改用 Windows 10 / 11 运行本工具。' -ForegroundColor Yellow
        Write-Host ''
        return 2
    }

    $totalSw = [System.Diagnostics.Stopwatch]::StartNew()
    Write-Banner
    Initialize-Runtime
    $script:Config = Load-Config

    # 隐私开关：命令行 -Redact 优先，其次读 config.json
    $priv = Get-Cfg $script:Config 'privacy' $null
    $script:RedactNetwork = [bool]$Redact
    $script:RedactUser = [bool]$Redact
    if ([bool](Get-Cfg $priv 'redactSerial' $false)) { $script:Redacted = $true }
    if ([bool](Get-Cfg $priv 'redactNetwork' $false)) { $script:RedactNetwork = $true }
    if ([bool](Get-Cfg $priv 'redactUser' $false)) { $script:RedactUser = $true }

    $hostName = [string]$env:COMPUTERNAME
    if ($hostName -eq '') {
        try { $hostName = [Environment]::MachineName } catch { $hostName = 'UNKNOWN' }
    }

    $baseDir = Resolve-OutputDir $OutDir
    $reportDir = New-MachineFolder $baseDir $hostName

    Emit-Machine @{ type = 'start'; mode = $Mode; outDir = $reportDir; isAdmin = $script:IsAdmin; hostname = $hostName }
    Write-Log ''
    Write-Log ('  主机名     : ' + $hostName) 'White'
    Write-Log ('  当前用户   : ' + [string]$env:USERNAME) 'White'
    if ($script:IsAdmin) {
        Write-Log '  管理员权限 : 是' 'White'
    } else {
        Write-Log '  管理员权限 : 否（SMART / BitLocker 等信息可能缺失）' 'White'
    }
    Write-Log ('  采集模式   : ' + $Mode) 'White'
    Write-Log ('  输出目录   : ' + $reportDir) 'White'
    if (-not $script:Is64) {
        Write-Log '  提示       : 当前为 32 位进程，可能漏读 64 位软件，建议通过 run.bat 启动。' 'Yellow'
    }
    Write-Section '开始采集'

    $system   = Invoke-Step '系统与主板' { Get-SystemFacts }
    $os       = Invoke-Step '操作系统'   { Get-OsFacts }
    $cpu      = Invoke-Step '处理器'     { Get-CpuFacts }
    $memory   = Invoke-Step '内存'       { Get-MemoryFacts }
    $gpu      = Invoke-Step '显卡'       { Get-GpuFacts }
    $storage  = Invoke-Step '存储'       { Get-StorageFacts }
    $network  = Invoke-Step '网络'       { Get-NetworkFacts }
    $security = Invoke-Step '安全软件'   { Get-SecurityFacts }
    $software = Invoke-Step '已安装软件' { Get-SoftwareFacts }

    $swItems = @()
    $swStore = @()
    if ($null -ne $software) {
        $swItems = @($software.items)
        $swStore = @($software.storeApps)
    }
    $ai = Invoke-Step 'AI 软件' { Get-AiFacts -Software $swItems -StoreApps $swStore }

    $peripheral = Invoke-Step '外设与健康' { Get-PeripheralFacts }

    $totalSw.Stop()
    $report = Build-Report -System $system -Os $os -Cpu $cpu -Memory $memory -Gpu $gpu `
        -Storage $storage -Network $network -Security $security -Software $software `
        -Ai $ai -Peripheral $peripheral -Duration $totalSw.Elapsed.TotalSeconds

    $outCfg = Get-Cfg $script:Config 'output' $null
    $doHtml  = [bool](Get-Cfg $outCfg 'html' $true)
    $doJson  = [bool](Get-Cfg $outCfg 'json' $true)
    $doCsv   = [bool](Get-Cfg $outCfg 'csv' $true)
    $doAgent = [bool](Get-Cfg $outCfg 'agent' $true)
    if ($NoHtml)  { $doHtml = $false }
    if ($NoCsv)   { $doCsv = $false }
    if ($NoAgent) { $doAgent = $false }

    Write-Section '生成报告'
    $written = @()

    if ($doHtml) {
        try {
            $p = New-HtmlReport -Report $report -Path (Join-Path $reportDir 'report.html')
            $written += $p
            Write-Log ('  [OK] ' + $p) 'DarkGreen'
        } catch {
            Add-Err 'html' $_.Exception.Message
            Write-Log ('  [!!] HTML 报告生成失败：' + $_.Exception.Message) 'Yellow'
        }
    }

    if ($doCsv) {
        try {
            $p = Write-CsvInventory -Report $report -BaseDir $baseDir -ReportDir $reportDir
            if ($p -ne '') {
                $written += $p
                Write-Log ('  [OK] ' + $p) 'DarkGreen'
            }
        } catch {
            Add-Err 'csv' $_.Exception.Message
            Write-Log ('  [!!] CSV 汇总写入失败：' + $_.Exception.Message) 'Yellow'
        }
    }

    if ($doJson) {
        try {
            $p = Write-JsonReport -Report $report -Path (Join-Path $reportDir 'report.json')
            $written += $p
            Write-Log ('  [OK] ' + $p) 'DarkGreen'
        } catch {
            Add-Err 'json' $_.Exception.Message
            Write-Log ('  [!!] JSON 写入失败：' + $_.Exception.Message) 'Yellow'
        }
    }

    if ($doAgent) {
        try {
            $p = New-AgentReport -Report $report -Path (Join-Path $reportDir 'agent-report.md')
            $written += $p
            Write-Log ('  [OK] ' + $p) 'DarkGreen'
        } catch {
            Add-Err 'agent' $_.Exception.Message
            Write-Log ('  [!!] Agent 报告生成失败：' + $_.Exception.Message) 'Yellow'
        }
    }

    Emit-Machine @{ type = 'report'; dir = $reportDir; files = @($written) }
    Write-Section '完成'
    Write-Log ('  总耗时     : ' + [math]::Round($totalSw.Elapsed.TotalSeconds, 2) + ' 秒') 'White'
    Write-Log ('  错误 / 警告: ' + $script:Errors.Count.ToString() + ' / ' + $script:Warnings.Count.ToString()) 'White'
    Write-Log ('  报告目录   : ' + $reportDir) 'White'
    if ($script:Errors.Count -gt 0) {
        Write-Log '  提示       : 存在采集失败项，详见报告中的「采集日志」章节。' 'Yellow'
    }

    Emit-Machine @{ type = 'done'; ok = ($script:Errors.Count -eq 0); errors = $script:Errors.Count; warnings = $script:Warnings.Count; sec = [math]::Round($totalSw.Elapsed.TotalSeconds, 2); dir = $reportDir }

    if (-not $NoPause -and -not $Silent) {
        $interactive = $true
        try { if ([Console]::IsInputRedirected) { $interactive = $false } } catch { }
        if ($interactive) {
            Write-Host ''
            Write-Host '  按 Enter 键退出...' -ForegroundColor DarkGray
            try { Read-Host | Out-Null } catch { }
        }
    }
    return 0
}

if ($MyInvocation.InvocationName -ne '.') {
    $exitCode = 1
    try {
        $exitCode = Invoke-Main
    } catch {
        Emit-Machine @{ type = 'fatal'; message = $_.Exception.Message }
        if (-not $script:MachineReadable) {
            Write-Host ''
            Write-Host ('  [严重错误] ' + $_.Exception.Message) -ForegroundColor Red
        }
        try { Write-Host ($_.ScriptStackTrace) -ForegroundColor DarkGray } catch { }
        $exitCode = 1
        if (-not $NoPause -and -not $Silent) {
            try {
                if (-not [Console]::IsInputRedirected) { Read-Host '按 Enter 键退出' | Out-Null }
            } catch { }
        }
    }
    exit $exitCode
}
